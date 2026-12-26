import SwiftUI

/// MoviePilot Apple TV (tvOS) 原生入口。
@main
struct MoviePilotTVApp: App {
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
