import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生「成员与授权」聚合页面：在导航栏顶部以系统分段控件统一切换「成员管理」与「渠道授权」，
/// 完整保留原有新增成员、编辑权限、渠道绑定码与批量审批能力，并支持深链定位到指定分段。
@MainActor
struct NativeMembersAndAuthPage: View {
  /// 成员与授权页面内的两个平级分段。
  enum Tab: String, CaseIterable, Identifiable, Hashable {
    case members = "成员管理"
    case channelAuth = "渠道授权"

    var id: String { rawValue }
  }

  let session: NativeSession
  let isSuperuser: Bool
  let currentLanguage: AppLanguage
  @State private var selectedTab: Tab

  /// 按入口意图（用户管理 / 渠道授权）初始化默认激活分段。
  init(
    session: NativeSession,
    isSuperuser: Bool,
    currentLanguage: AppLanguage = .current,
    initialTab: Tab = .members
  ) {
    self.session = session
    self.isSuperuser = isSuperuser
    self.currentLanguage = currentLanguage
    _selectedTab = State(initialValue: isSuperuser ? initialTab : .channelAuth)
  }

  private func t(_ key: String) -> String {
    L10n.text(key, language: currentLanguage)
  }

  var body: some View {
    Group {
      if isSuperuser {
        switch selectedTab {
        case .members:
          NativeUsersPage(session: session, showsNavigationTitle: false)
        case .channelAuth:
          NativeChannelAuthorizationPage(
            session: session, isSuperuser: true, showsNavigationTitle: false)
        }
      } else {
        NativeChannelAuthorizationPage(session: session, isSuperuser: false)
      }
    }
    .toolbar {
      if isSuperuser {
        ToolbarItem(placement: .principal) {
          Picker(t("成员与授权"), selection: $selectedTab) {
            ForEach(Tab.allCases) { item in
              Text(t(item.rawValue)).tag(item)
            }
          }
          .pickerStyle(.segmented)
          .frame(maxWidth: 230)
          .accessibilityIdentifier("native-members-auth-segment")
        }
      }
    }
  }
}
