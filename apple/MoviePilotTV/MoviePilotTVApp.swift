import SwiftUI

/// MoviePilot Apple TV (tvOS) 原生入口。
@main
struct MoviePilotTVApp: App {
  @Environment(\.scenePhase) private var scenePhase
  @StateObject private var session = TVSessionManager.shared
  @StateObject private var prefs = TVPreferencesStore.shared
  @State private var isBootstrappingAutoLogin = false

  var body: some Scene {
    WindowGroup {
      Group {
        if session.isShowingProfileSwitcher {
          TVProfileView()
        } else if session.isAuthenticated {
          TVMainShellView()
        } else if isBootstrappingAutoLogin {
          TVStartupWaitView(message: "正在连接 MoviePilot 实例…")
        } else {
          TVConnectView()
        }
      }
      .environmentObject(session)
      .environmentObject(prefs)
      .preferredColorScheme(.dark)
      .task(id: session.activeAccount?.id) {
        TVPlaybackLogStore.shared.ensureEngineLoggingInstalled()
        TVPlaybackLogStore.shared.clearSecrets()
        TVPlaybackLogStore.shared.registerSecret(session.activeToken)
        if let address = session.activeServerAddress {
          TVPlaybackLogStore.shared.registerSecret(
            session.activeCloudflareAccessToken(for: address.url))
        }
        await TVMediaAPI.restoreLocalProgress()
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { Task { await TVMediaAPI.restoreLocalProgress() } }
      }
      .onReceive(NotificationCenter.default.publisher(for: .playbackNetworkRestored)) { _ in
        Task { await TVMediaAPI.restoreLocalProgress() }
      }
      .task {
        TVPlaybackLogStore.shared.ensureEngineLoggingInstalled()
        let env = ProcessInfo.processInfo.environment
        let envServer = TVSessionManager.normalizeServerURL(env["MP_TV_SERVER"] ?? "")
        let hasEnvCreds = !envServer.isEmpty && !(env["MP_TV_USER"] ?? "").isEmpty
        let needsEnvLogin =
          hasEnvCreds && (!session.isAuthenticated || session.activeAccount?.serverURL != envServer)
        if env["MP_TV_FORCE_CONNECT"] == "1" || needsEnvLogin {
          isBootstrappingAutoLogin = true
          await session.attemptEnvironmentAutoLoginIfRequested()
          isBootstrappingAutoLogin = false
        }
      }
    }
  }
}
