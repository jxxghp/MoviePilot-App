import SwiftUI

/// MoviePilot Apple TV (tvOS) 原生入口。
@main
struct MoviePilotTVApp: App {
  @Environment(\.scenePhase) private var scenePhase
  @StateObject private var session = TVSessionManager.shared
  @StateObject private var prefs = TVPreferencesStore.shared

  var body: some Scene {
    WindowGroup {
      Group {
        if session.isShowingProfileSwitcher {
          TVProfileView()
        } else if session.isAuthenticated {
          TVMainShellView()
        } else {
          TVConnectView()
        }
      }
      .environmentObject(session)
      .environmentObject(prefs)
      .preferredColorScheme(.dark)
      .task(id: session.activeAccount?.id) {
        await TVMediaAPI.restoreLocalProgress()
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { Task { await TVMediaAPI.restoreLocalProgress() } }
      }
      .onReceive(NotificationCenter.default.publisher(for: .playbackNetworkRestored)) { _ in
        Task { await TVMediaAPI.restoreLocalProgress() }
      }
      .task {
        if ProcessInfo.processInfo.environment["MP_TV_FORCE_CONNECT"] == "1"
          || !session.isAuthenticated
        {
          await session.attemptEnvironmentAutoLoginIfRequested()
        }
      }
    }
  }
}
