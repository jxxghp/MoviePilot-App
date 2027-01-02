import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 原生用户管理页（五.3）：采用 iOS 原生分组列表风格，展示成员权限概览，并支持新增、编辑与删除非管理员用户（保护当前账号与管理员）。
@MainActor
struct NativeUsersPage: View {
  let session: NativeSession
  var showsNavigationTitle: Bool = true

  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @State private var users: [NativeUserRecord] = []
  @State private var searchText = ""
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var attempt = 0
  @State private var showsCreateSheet = false
  @State private var editingUser: NativeUserRecord?
  @State private var pendingDeleteUser: NativeUserRecord?
  @State private var feedback: (isError: Bool, text: String)?

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let feedback {
            CinematicPanel(padding: 11) {
              HStack(spacing: 8) {
                Image(
                  systemName: feedback.isError
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
                Text(feedback.text).font(.caption.weight(.medium))
                Spacer(minLength: 0)
              }
            }
            .accessibilityIdentifier("native-users-feedback")
          }
          if isLoading && users.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
              VStack(alignment: .leading, spacing: 7) {
                Text("管理员")
                  .font(.footnote.weight(.medium))
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 6)
                NativeCardListSkeletonView(count: 1, style: .groupedIconList)
              }
              VStack(alignment: .leading, spacing: 7) {
                Text("普通成员")
                  .font(.footnote.weight(.medium))
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 6)
                NativeCardListSkeletonView(count: 3, style: .groupedIconList)
              }
            }
            .transition(.opacity)
          } else if loadFailed && users.isEmpty {
            failureCard
          } else if filteredUsers.isEmpty {
            emptyCard
          } else {
            let admins = filteredUsers.filter(\.isSuperuser)
            let members = filteredUsers.filter { !$0.isSuperuser }

            if !admins.isEmpty {
              userGroupSection(title: "管理员 (\(admins.count))", list: admins)
            }
            if !members.isEmpty {
              userGroupSection(title: "普通成员 (\(members.count))", list: members)
            }
          }
        }
        .frame(maxWidth: 740, alignment: .leading)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await load(forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-users-scroll")
    }
    .navigationTitle(
      showsNavigationTitle ? (users.isEmpty ? "用户管理" : "用户管理 (\(users.count))") : ""
    )
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .searchable(text: $searchText, prompt: "按用户名或邮箱筛选")
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          showsCreateSheet = true
        } label: {
          Image(systemName: "person.badge.plus")
        }
        .tint(.primary)
        .accessibilityLabel("新增用户")
        .accessibilityIdentifier("native-users-add")
      }
    }
    .sheet(isPresented: $showsCreateSheet) {
      NativeUserEditorSheet(session: session, existing: nil, canDelete: false) { message in
        feedback = (false, message)
        NativePageDataCache.shared.remove("users|all", session: session)
        NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
        attempt += 1
      }
    }
    .sheet(item: $editingUser) { target in
      let allowDelete = canDeleteUser(target)
      NativeUserEditorSheet(
        session: session,
        existing: target,
        canDelete: allowDelete,
        onDelete: {
          editingUser = nil
          pendingDeleteUser = target
        }
      ) { message in
        feedback = (false, message)
        NativePageDataCache.shared.remove("users|all", session: session)
        NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
        attempt += 1
      }
    }
    .alert(
      "删除用户",
      isPresented: Binding(
        get: { pendingDeleteUser != nil },
        set: { if !$0 { pendingDeleteUser = nil } }),
      presenting: pendingDeleteUser
    ) { target in
      Button("删除用户", role: .destructive) {
        Task { await deleteUser(target) }
      }
      Button("取消", role: .cancel) {}
    } message: { target in
      Text("确认删除普通用户「\(target.name)」吗？删除后该账号将立即失效。")
    }
    .task(id: attempt) { await load(forceRefresh: attempt > 0) }
  }

  /// 仅允许删除非管理员且非当前登录账号的用户。
  private func canDeleteUser(_ user: NativeUserRecord) -> Bool {
    !user.isSuperuser && user.id != session.user.id
  }

  private var filteredUsers: [NativeUserRecord] {
    let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return users }
    return users.filter { user in
      user.name.lowercased().contains(trimmed)
        || (user.email ?? "").lowercased().contains(trimmed)
        || user.nickname.lowercased().contains(trimmed)
    }
  }

  /// 按角色分组，保持各行以用户编号标识。
  private func userGroupSection(title: String, list: [NativeUserRecord]) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(title)
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          ForEach(Array(list.enumerated()), id: \.element.id) { idx, user in
            if idx > 0 { CinematicFormDivider() }
            userRow(user)
          }
        }
      }
    }
  }

  /// 打开用户编辑器并直观呈现角色状态与已开放权限标签。
  private func userRow(_ user: NativeUserRecord) -> some View {
    let isCurrent = user.id == session.user.id
    let permissionBadges = user.permissionBadgeItems(
      includeSearch: policyStore.isResourceSearchEnabled)
    let subtitleParts = [user.nickname, user.email ?? ""]
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    return Button {
      editingUser = user
    } label: {
      HStack(alignment: .top, spacing: 12) {
        NativeUserAvatarView(
          session: session,
          avatar: user.avatar,
          name: user.name,
          isSuperuser: user.isSuperuser,
          size: 40
        )
        .padding(.top, 2)
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            Text(user.name)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            if isCurrent {
              NativeAdaptiveBadge("当前", tint: NativeTheme.info)
            }
            if user.isOTP {
              NativeAdaptiveBadge("2FA", tint: NativeTheme.cyan)
            }
          }
          if !subtitleParts.isEmpty {
            Text(subtitleParts.joined(separator: " · "))
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          permissionTagStrip(items: permissionBadges, isSuperuser: user.isSuperuser)
        }
        Spacer(minLength: 6)
        VStack(alignment: .trailing, spacing: 8) {
          NativeAdaptiveBadge(
            user.isActive ? "正常" : "已停用",
            tint: user.isActive ? NativeTheme.success : NativeTheme.warning)
          Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary.opacity(0.55))
        }
        .padding(.top, 2)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contextMenu {
      if canDeleteUser(user) {
        Button(role: .destructive) {
          pendingDeleteUser = user
        } label: {
          Label("删除用户", systemImage: "trash")
        }
      }
    }
    .accessibilityIdentifier("native-user-card-\(user.id)")
  }

  /// 在用户列表行下方展示紧凑权限标签，便于管理员快速核对各成员能力范围。
  @ViewBuilder
  private func permissionTagStrip(
    items: [(title: String, tint: Color)],
    isSuperuser: Bool
  ) -> some View {
    if isSuperuser {
      HStack(spacing: 4) {
        Image(systemName: "checkmark.shield.fill")
          .font(.caption2)
          .foregroundStyle(NativeTheme.brand)
        Text("全部管理权限")
          .font(.caption2.weight(.medium))
          .foregroundStyle(.secondary)
      }
    } else if items.isEmpty {
      Text("未开放功能权限")
        .font(.caption2.weight(.medium))
        .foregroundStyle(NativeTheme.warning)
    } else {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 5) {
          ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            Text(item.title)
              .font(.caption2.weight(.medium))
              .foregroundStyle(item.tint)
              .padding(.horizontal, 7)
              .padding(.vertical, 2.5)
              .background(
                Capsule()
                  .fill(item.tint.opacity(0.12))
              )
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private var emptyCard: some View {
    CinematicPanel {
      VStack(spacing: 10) {
        Image(systemName: "person.2")
          .font(.largeTitle)
          .foregroundStyle(.secondary)
        Text("暂无匹配的用户").font(.headline)
      }
      .frame(maxWidth: .infinity, minHeight: 150)
    }
  }

  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label("暂时无法载入用户列表", systemImage: "exclamationmark.triangle").font(.headline)
        Button("重试") { attempt += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-users-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 只缓存能完整解码且身份唯一的用户列表。
  private func load(forceRefresh: Bool = false) async {
    let cacheKey = "users|all"
    if !forceRefresh,
      let cached: [NativeUserRecord] = NativePageDataCache.shared.get(cacheKey, session: session)
    {
      users = cached
      isLoading = false
      loadFailed = false
      return
    }
    if users.isEmpty { isLoading = true }
    loadFailed = false
    defer { isLoading = false }
    do {
      let endpoint = try APIEndpoint(path: ["user"], trailingSlash: true)
      let loaded = try await session.request(endpoint, as: [NativeUserRecord].self).value
      try Task.checkCancellation()
      guard Set(loaded.map(\.id)).count == loaded.count else { throw APIError.invalidResponse }
      users = loaded
      NativePageDataCache.shared.set(loaded, for: cacheKey, session: session)
    } catch is CancellationError {
      return
    } catch {
      users = []
      NativePageDataCache.shared.remove(cacheKey, session: session)
      loadFailed = true
    }
  }

  /// 再次检查删除资格并等待业务回执后移除缓存。
  private func deleteUser(_ user: NativeUserRecord) async {
    guard canDeleteUser(user) else { return }
    do {
      let ep = try APIEndpoint(path: ["user", "id", String(user.id)], method: .delete)
      _ = try await session.request(ep, as: JSONValue.self, requiring: .init(category: .admin))
      users.removeAll { $0.id == user.id }
      NativePageDataCache.shared.remove("users|all", session: session)
      NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
      feedback = (false, "已删除用户「\(user.name)」。")
    } catch {
      feedback = (true, "删除用户失败，请稍后重试。")
    }
  }
}

/// 将共享权限目录的配色角色映射为 iOS 自适应语义色。
private func nativePermissionTint(for role: UserPermissionTintRole) -> Color {
  switch role {
  case .info: NativeTheme.info
  case .cyan: NativeTheme.cyan
  case .brand: NativeTheme.brand
  case .warning: NativeTheme.warning
  case .success: NativeTheme.success
  case .pink: NativeTheme.pink
  }
}

/// 保留服务端完整可写快照，编辑分类权限时不丢失未展示的用户字段。
private struct NativeUserRecord: Decodable, Sendable, Identifiable {
  /// 用户管理表单展示的分类权限；完整权限仍由原始快照保存。
  struct Permissions: Decodable, Sendable {
    let discovery: Bool?
    let search: Bool?
    let subscribe: Bool?
    let manage: Bool?
    let library: Bool?
    let agent: Bool?
    let features: [String: Bool]?
  }

  let id: Int
  let name: String
  let email: String?
  let avatar: String?
  let isActive: Bool
  let isSuperuser: Bool
  let isOTP: Bool
  let permissions: Permissions?
  let originalPayload: [String: JSONValue]

  /// 从原始 `settings` 提取昵称文本。
  var nickname: String {
    guard case .object(let settings) = originalPayload["settings"],
      case .string(let value) = settings["nickname"]
    else { return "" }
    return value.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 按资源搜索开关返回已启用的分类权限标签与语义色。
  func permissionBadgeItems(includeSearch: Bool) -> [(title: String, tint: Color)] {
    if isSuperuser { return [("全部管理权限", NativeTheme.brand)] }
    var items: [(String, Color)] = []
    for meta in UserPermissionCatalog.visibleCategories(searchEnabled: includeSearch) {
      let enabled: Bool =
        switch meta.key {
        case "discovery": permissions?.discovery ?? true
        case "search": permissions?.search ?? true
        case "subscribe": permissions?.subscribe ?? true
        case "library": permissions?.library == true
        case "agent": permissions?.agent == true
        default: permissions?.manage ?? false
        }
      if enabled {
        items.append((meta.title, nativePermissionTint(for: meta.tintRole)))
      }
    }
    return items
  }

  /// 同时解码展示字段和完整 JSON，兼容后端增加的细粒度权限。
  init(from decoder: Decoder) throws {
    originalPayload = try decoder.singleValueContainer().decode([String: JSONValue].self)
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(Int.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    email = try container.decodeIfPresent(String.self, forKey: .email)
    avatar = try container.decodeIfPresent(String.self, forKey: .avatar)
    guard id > 0, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw APIError.invalidResponse
    }
    isActive = try container.decode(Bool.self, forKey: .isActive)
    isSuperuser = try container.decode(Bool.self, forKey: .isSuperuser)
    isOTP = try container.decode(Bool.self, forKey: .isOTP)
    permissions = try container.decodeIfPresent(Permissions.self, forKey: .permissions)
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, email, avatar, permissions
    case isActive = "is_active"
    case isSuperuser = "is_superuser"
    case isOTP = "is_otp"
  }
}

/// 原生用户新增/编辑弹层：突出角色与模块化权限配置，支持快捷权限预设、实时计数与折叠式渠道绑定。
@MainActor
private struct NativeUserEditorSheet: View {
  let session: NativeSession
  let existing: NativeUserRecord?
  let canDelete: Bool
  var onDelete: (() -> Void)? = nil
  let onSaved: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var name = ""
  @State private var email = ""
  @State private var password = ""
  @State private var confirmation = ""
  @State private var isActive = true
  @State private var isSuperuser = false
  @State private var permDiscovery = true
  @State private var permSearch = true
  @State private var permSubscribe = true
  @State private var permLibrary = false
  @State private var permAgent = false
  @State private var permManage = false
  @State private var profileValues: [String: String] = [:]
  @State private var featurePermissions: [String: Bool] = [:]
  @State private var showsChannelBindings = false
  @State private var isSubmitting = false
  @State private var errorMessage: String?

  private var isCreate: Bool { existing == nil }

  private var isCurrent: Bool { existing?.id == session.user.id }

  private var canSubmit: Bool {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty, !isSubmitting else { return false }
    guard password == confirmation else { return false }
    if isCreate { return !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    return true
  }

  private var currentCategoryMap: [String: Bool] {
    [
      "discovery": permDiscovery,
      "search": permSearch,
      "subscribe": permSubscribe,
      "manage": permManage,
      "library": permLibrary,
      "agent": permAgent,
    ]
  }

  private var permissionSummary: UserPermissionSummary {
    UserPermissionCatalog.summaryCounts(
      categories: currentCategoryMap,
      featureState: effectiveFeatureValue(for:),
      musicEnabled: policyStore.isMusicEnabled,
      searchEnabled: policyStore.isResourceSearchEnabled)
  }

  private var activePreset: UserPermissionPreset? {
    UserPermissionCatalog.matchingPreset(
      categories: currentCategoryMap,
      featureState: effectiveFeatureValue(for:),
      musicEnabled: policyStore.isMusicEnabled,
      searchEnabled: policyStore.isResourceSearchEnabled)
  }

  private var boundChannelCount: Int {
    UserFormOptions.channels.filter { channel in
      !currentProfileValue(channel.key).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }.count
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                  .font(.caption.weight(.medium))
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            if !isCreate || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              userIdentitySummaryCard
            }

            accountProfileSection

            if !isCurrent {
              roleAndStatusSection

              if isSuperuser {
                superuserPermissionNotice
              } else {
                permissionsMatrixSection
              }
            }

            collapsibleChannelsSection

            if canDelete, let onDelete {
              CinematicPanel(padding: 0) {
                Button(role: .destructive, action: onDelete) {
                  Text("删除此用户")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NativeTheme.danger)
                    .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("native-user-editor-delete")
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .accessibilityIdentifier("native-user-editor-scroll")
        .disabled(isSubmitting)
      }
      .interactiveDismissDisabled(isSubmitting)
      .navigationTitle(isCreate ? "新增用户" : "编辑用户")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }
            .tint(.primary)
            .disabled(isSubmitting)
            .accessibilityIdentifier("native-user-editor-cancel")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await submit() }
          } label: {
            if isSubmitting {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text("保存").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(!canSubmit)
          .accessibilityIdentifier("native-user-editor-save")
        }
      }
      .onAppear {
        profileValues = [:]
        featurePermissions = [:]
        showsChannelBindings = false
        if let existing {
          name = existing.name
          email = existing.email ?? ""
          isActive = existing.isActive
          isSuperuser = existing.isSuperuser
          permDiscovery = existing.permissions?.discovery ?? true
          permSearch = existing.permissions?.search ?? true
          permSubscribe = existing.permissions?.subscribe ?? true
          permLibrary = existing.permissions?.library == true
          permAgent = existing.permissions?.agent == true
          permManage = existing.permissions?.manage ?? false
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 顶部紧凑身份与权限概览卡，实时反映角色与开放权限范围。
  private var userIdentitySummaryCard: some View {
    let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let summary = permissionSummary
    return CinematicPanel(padding: 14) {
      HStack(spacing: 12) {
        NativeUserAvatarView(
          session: session,
          avatar: existing?.avatar,
          name: displayName.isEmpty ? "新用户" : displayName,
          isSuperuser: isSuperuser,
          size: 44
        )
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text(displayName.isEmpty ? "新用户" : displayName)
              .font(.headline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            NativeAdaptiveBadge(
              isSuperuser ? "超级管理员" : "普通成员",
              tint: isSuperuser ? NativeTheme.brand : appearance.accentColor)
            if !isCurrent {
              NativeAdaptiveBadge(
                isActive ? "正常" : "已停用",
                tint: isActive ? NativeTheme.success : NativeTheme.warning)
            }
          }
          if isSuperuser {
            Text("拥有全部系统配置与管理权限")
              .font(.caption)
              .foregroundStyle(.secondary)
          } else {
            Text(
              "已开放 \(summary.enabledCategories)/\(summary.totalCategories) 个模块 · "
                + "\(summary.enabledFeatures)/\(summary.totalFeatures) 项细分功能"
            )
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
          }
        }
        Spacer(minLength: 0)
      }
    }
  }

  /// 账号核心资料分组（将常用昵称直接并入资料区，减少滚动查找）。
  private var accountProfileSection: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("账号资料")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          HStack(spacing: 12) {
            Text("用户名").font(.subheadline).frame(width: 78, alignment: .leading)
            TextField("必填", text: $name)
              .font(.subheadline)
              .multilineTextAlignment(.trailing)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .accessibilityIdentifier("native-user-editor-name")
          }
          .padding(.horizontal, 15).padding(.vertical, 12)
          CinematicFormDivider()
          userProfileField(title: "昵称", key: "nickname")
          CinematicFormDivider()
          HStack(spacing: 12) {
            Text("邮箱").font(.subheadline).frame(width: 78, alignment: .leading)
            TextField("可选", text: $email)
              .font(.subheadline)
              .multilineTextAlignment(.trailing)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .keyboardType(.emailAddress)
              .accessibilityIdentifier("native-user-editor-email")
          }
          .padding(.horizontal, 15).padding(.vertical, 12)
          CinematicFormDivider()
          HStack(spacing: 12) {
            Text(isCreate ? "密码" : "重置密码").font(.subheadline)
              .frame(width: 78, alignment: .leading)
            SecureField(isCreate ? "输入初始密码" : "留空不修改", text: $password)
              .font(.subheadline)
              .multilineTextAlignment(.trailing)
              .accessibilityIdentifier("native-user-editor-password")
          }
          .padding(.horizontal, 15).padding(.vertical, 12)
          if isCreate || !password.isEmpty || !confirmation.isEmpty {
            CinematicFormDivider()
            HStack(spacing: 12) {
              Text("确认密码").font(.subheadline).frame(width: 78, alignment: .leading)
              SecureField("再次输入密码", text: $confirmation)
                .font(.subheadline).multilineTextAlignment(.trailing)
                .accessibilityIdentifier("native-user-editor-confirmation")
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
            if !confirmation.isEmpty && confirmation != password {
              Text("两次密码不一致")
                .font(.caption)
                .foregroundStyle(NativeTheme.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15)
                .padding(.bottom, 10)
            }
          }
        }
      }
    }
  }

  /// 账号启用状态与超级管理员切换，附带清晰说明。
  private var roleAndStatusSection: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("状态与角色")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          Toggle(isOn: $isActive) {
            VStack(alignment: .leading, spacing: 2) {
              Text("启用账号").font(.subheadline.weight(.medium))
              Text("停用后该账号将无法登录与访问接口")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          .tint(appearance.accentColor)
          .padding(.horizontal, 15).padding(.vertical, 11)
          .accessibilityIdentifier("native-user-editor-active")
          CinematicFormDivider()
          Toggle(isOn: $isSuperuser) {
            VStack(alignment: .leading, spacing: 2) {
              Text("超级管理员").font(.subheadline.weight(.medium))
              Text("拥有全部后台管理权限，覆盖下方分项配置")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          .tint(appearance.accentColor)
          .padding(.horizontal, 15).padding(.vertical, 11)
          .accessibilityIdentifier("native-user-editor-superuser")
        }
      }
    }
  }

  /// 开启超级管理员时的说明卡，避免下方权限区突然空白造成疑惑。
  private var superuserPermissionNotice: some View {
    CinematicPanel(padding: 14) {
      HStack(alignment: .top, spacing: 11) {
        Image(systemName: "checkmark.shield.fill")
          .font(.title3)
          .foregroundStyle(NativeTheme.brand)
          .padding(.top, 1)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text("已拥有全部权限")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
          Text("超级管理员默认可访问所有功能模块、接口与系统设置，无需逐项勾选。")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
      }
    }
  }

  /// 模块化功能权限配置区：顶部计数 + 一键快捷预设 + 层次分明的模块权限卡片。
  private var permissionsMatrixSection: some View {
    let summary = permissionSummary
    let visibleCategories = UserPermissionCatalog.visibleCategories(
      searchEnabled: policyStore.isResourceSearchEnabled)
    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 8) {
        Text("功能权限")
          .font(.footnote.weight(.medium))
          .foregroundStyle(.secondary)
        Spacer(minLength: 0)
        NativeAdaptiveBadge(
          "已启用 \(summary.enabledCategories)/\(summary.totalCategories) 类 · "
            + "\(summary.enabledFeatures) 项",
          tint: summary.enabledCategories > 0 ? appearance.accentColor : nil)
      }
      .padding(.horizontal, 6)

      presetSelectorRow

      VStack(spacing: 11) {
        ForEach(visibleCategories) { meta in
          permissionModuleCard(meta: meta)
        }
      }
    }
  }

  /// 一键套用常用成员方案（仅媒体库 / 标准成员 / 全部常用），支持动态字号横向滚动。
  private var presetSelectorRow: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(UserPermissionPreset.allCases) { preset in
          let isSelected = activePreset == preset
          Button {
            applyPreset(preset)
          } label: {
            HStack(spacing: 6) {
              Image(systemName: preset.symbol)
                .font(.caption.weight(.semibold))
              Text(preset.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            }
            .foregroundStyle(
              isSelected
                ? NativeTheme.onAccentForeground(
                  for: appearance.accentColor, colorScheme: colorScheme)
                : NativeTheme.chipText
            )
            .padding(.horizontal, 13)
            .frame(minHeight: 36)
            .background {
              if isSelected {
                Capsule().fill(appearance.accentColor)
              } else {
                Capsule()
                  .fill(NativeTheme.chipFill)
                  .overlay {
                    Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
                  }
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .frame(minHeight: 44)
          .accessibilityLabel("快捷权限方案：\(preset.title)，\(preset.summary)")
          .accessibilityAddTraits(isSelected ? .isSelected : [])
          .accessibilityIdentifier("native-user-preset-\(preset.rawValue)")
        }
      }
      .padding(.horizontal, 2)
    }
  }

  /// 单个权限模块卡片：顶行控制大类开关与实时计数，内嵌柔和凹槽展示细分功能。
  private func permissionModuleCard(meta: UserPermissionCategoryMeta) -> some View {
    let category = categoryBinding(for: meta.key)
    let isOn = category.wrappedValue
    let tint = nativePermissionTint(for: meta.tintRole)
    let features = UserPermissionCatalog.visibleFeatures(
      for: meta.key,
      musicEnabled: policyStore.isMusicEnabled,
      searchEnabled: policyStore.isResourceSearchEnabled)
    let enabledFeatureCount = features.filter { effectiveFeatureValue(for: $0.key) }.count
    let trayFill =
      colorScheme == .light
      ? Color.black.opacity(0.032) : Color.white.opacity(0.044)

    return CinematicPanel(padding: 0) {
      VStack(spacing: 0) {
        Toggle(isOn: category) {
          HStack(spacing: 11) {
            ZStack {
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isOn ? tint.opacity(0.15) : NativeTheme.chipFill)
              Image(systemName: meta.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? tint : .secondary)
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2.5) {
              HStack(spacing: 6) {
                Text(meta.title)
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary)
                if isOn && !features.isEmpty {
                  let countTint: Color =
                    enabledFeatureCount == features.count
                    ? tint
                    : (enabledFeatureCount == 0 ? NativeTheme.danger : NativeTheme.warning)
                  NativeAdaptiveBadge("\(enabledFeatureCount)/\(features.count)", tint: countTint)
                } else {
                  NativeAdaptiveBadge(
                    isOn ? "已启用" : "未启用",
                    tint: isOn ? tint : nil)
                }
              }
              Text(meta.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .tint(tint)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityIdentifier("native-user-category-" + meta.key)

        if isOn && !features.isEmpty {
          VStack(spacing: 0) {
            if features.count > 1 {
              HStack(spacing: 8) {
                Text("细分功能")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("全选") {
                  for option in features { featurePermissions[option.key] = true }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(
                  enabledFeatureCount == features.count ? Color.secondary.opacity(0.5) : tint
                )
                .disabled(enabledFeatureCount == features.count)
                .frame(minWidth: 40, minHeight: 32)
                .buttonStyle(.plain)

                Text("·")
                  .font(.caption)
                  .foregroundStyle(.secondary.opacity(0.5))
                  .accessibilityHidden(true)

                Button("清空") {
                  for option in features { featurePermissions[option.key] = false }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(
                  enabledFeatureCount == 0 ? Color.secondary.opacity(0.5) : .secondary
                )
                .disabled(enabledFeatureCount == 0)
                .frame(minWidth: 40, minHeight: 32)
                .buttonStyle(.plain)
              }
              .padding(.horizontal, 12)
              .padding(.top, 6)
              .padding(.bottom, 2)
            }

            ForEach(Array(features.enumerated()), id: \.element.id) { index, option in
              if index > 0 || features.count > 1 {
                Rectangle()
                  .fill(NativeTheme.divider)
                  .frame(height: 0.5)
                  .padding(.horizontal, 12)
                  .accessibilityHidden(true)
              }
              let featureOn = effectiveFeatureValue(for: option.key)
              Toggle(isOn: featureBinding(for: option.key)) {
                HStack(spacing: 10) {
                  Image(systemName: option.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(featureOn ? tint : .secondary.opacity(0.75))
                    .frame(width: 18)
                    .accessibilityHidden(true)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                      .font(.subheadline.weight(.medium))
                      .foregroundStyle(featureOn ? .primary : .secondary)
                    Text(option.summary)
                      .font(.caption2)
                      .foregroundStyle(.secondary)
                      .fixedSize(horizontal: false, vertical: true)
                  }
                }
              }
              .tint(tint)
              .padding(.horizontal, 12)
              .padding(.vertical, 9)
              .accessibilityIdentifier("native-user-feature-" + option.key)
            }

            if enabledFeatureCount == 0 {
              HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                  .font(.caption2)
                  .foregroundStyle(NativeTheme.warning)
                Text("已开启大类但未勾选任何细分项，该模块入口将不可见。")
                  .font(.caption2)
                  .foregroundStyle(NativeTheme.warning)
                Spacer(minLength: 0)
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
            }
          }
          .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(trayFill)
              .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(NativeTheme.divider, lineWidth: 0.5)
              }
          )
          .padding(.horizontal, 10)
          .padding(.bottom, 10)
        }
      }
    }
    .overlay {
      if isOn {
        RoundedRectangle(cornerRadius: CinematicStyle.radius, style: .continuous)
          .strokeBorder(tint.opacity(colorScheme == .light ? 0.30 : 0.38), lineWidth: 1)
          .allowsHitTesting(false)
      }
    }
  }

  /// 折叠式渠道用户标识区：默认收起以优先呈现权限矩阵，展示已绑定渠道摘要。
  private var collapsibleChannelsSection: some View {
    let summaryText = UserPermissionCatalog.boundChannelSummary(valueForKey: currentProfileValue)
    return VStack(alignment: .leading, spacing: 7) {
      Text("消息渠道绑定")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          Button {
            if reduceMotion {
              showsChannelBindings.toggle()
            } else {
              withAnimation(.easeInOut(duration: 0.2)) {
                showsChannelBindings.toggle()
              }
            }
          } label: {
            HStack(spacing: 11) {
              ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                  .fill(
                    boundChannelCount > 0
                      ? appearance.accentColor.opacity(0.14) : NativeTheme.chipFill)
                Image(systemName: "bubble.left.and.bubble.right")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(boundChannelCount > 0 ? appearance.accentColor : .secondary)
              }
              .frame(width: 34, height: 34)
              .accessibilityHidden(true)

              VStack(alignment: .leading, spacing: 2) {
                Text("渠道用户标识")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary)
                Text(summaryText)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              Spacer(minLength: 8)
              if boundChannelCount > 0 {
                NativeAdaptiveBadge("\(boundChannelCount)", tint: appearance.accentColor)
              }
              Image(systemName: showsChannelBindings ? "chevron.up" : "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-user-channels-toggle")

          if showsChannelBindings {
            ForEach(UserFormOptions.channels.indices, id: \.self) { index in
              CinematicFormDivider()
              userProfileField(
                title: UserFormOptions.channels[index].title,
                key: UserFormOptions.channels[index].key)
            }
          }
        }
      }
    }
  }

  /// 套用快捷权限方案并同步开启对应大类下全部可见细分功能。
  private func applyPreset(_ preset: UserPermissionPreset) {
    let applyChanges = {
      let categories = UserPermissionCatalog.presetCategories(
        for: preset, searchEnabled: policyStore.isResourceSearchEnabled)
      for (key, enabled) in categories {
        setCategory(key, enabled: enabled)
      }
      let features = UserPermissionCatalog.presetFeatureValues(
        for: preset,
        musicEnabled: policyStore.isMusicEnabled,
        searchEnabled: policyStore.isResourceSearchEnabled)
      for (key, enabled) in features {
        featurePermissions[key] = enabled
      }
    }
    if reduceMotion {
      applyChanges()
    } else {
      withAnimation(.easeInOut(duration: 0.18)) {
        applyChanges()
      }
    }
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
  }

  /// 将分类键映射为对应的状态绑定，支持切换时平滑过渡。
  private func categoryBinding(for key: String) -> Binding<Bool> {
    Binding(
      get: {
        switch key {
        case "discovery": permDiscovery
        case "search": permSearch
        case "subscribe": permSubscribe
        case "agent": permAgent
        case "library": permLibrary
        default: permManage
        }
      },
      set: { newValue in
        if reduceMotion {
          setCategory(key, enabled: newValue)
        } else {
          withAnimation(.easeInOut(duration: 0.18)) {
            setCategory(key, enabled: newValue)
          }
        }
      })
  }

  /// 更新单个分类的本地开关状态。
  private func setCategory(_ key: String, enabled: Bool) {
    switch key {
    case "discovery": permDiscovery = enabled
    case "search": permSearch = enabled
    case "subscribe": permSubscribe = enabled
    case "agent": permAgent = enabled
    case "library": permLibrary = enabled
    default: permManage = enabled
    }
  }

  /// 保留未编辑的原始渠道值，只有显式变更才写入用户设置。
  private func userProfileField(title: String, key: String) -> some View {
    HStack(spacing: 12) {
      Text(title).font(.subheadline).frame(minWidth: 96, alignment: .leading).layoutPriority(1)
      TextField(
        "可选",
        text: Binding(
          get: { currentProfileValue(key) },
          set: { profileValues[key] = $0 })
      )
      .font(.subheadline)
      .multilineTextAlignment(.trailing)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .accessibilityIdentifier("native-user-profile-" + key)
    }
    .padding(.horizontal, 15).padding(.vertical, 12)
  }

  /// 返回指定资料或渠道字段的当前展示文本（优先草稿值，否则读取原始快照）。
  private func currentProfileValue(_ key: String) -> String {
    profileValues[key] ?? originalProfileValue(key)
  }

  /// 将字符串或旧数字型渠道标识转换为展示文本，原 JSON 类型仍以基线保存。
  private func originalProfileValue(_ key: String) -> String {
    guard case .object(let settings) = existing?.originalPayload["settings"],
      let value = settings[key]
    else { return "" }
    switch value {
    case .string(let text): return text
    case .number(let number):
      return Int(exactly: number).map { String($0) } ?? String(number)
    default: return ""
    }
  }

  /// 读取单项细粒度功能的当前生效布尔值（缺省按启用处理）。
  private func effectiveFeatureValue(for key: String) -> Bool {
    featurePermissions[key] ?? existing?.permissions?.features?[key] ?? true
  }

  /// 仅缓存用户显式切换的功能权限，邮件等无关编辑不会物化缺省权限。
  private func featureBinding(for key: String) -> Binding<Bool> {
    Binding(
      get: { effectiveFeatureValue(for: key) },
      set: { featurePermissions[key] = $0 })
  }

  /// 合并用户快照后提交完整更新，避免后端默认值覆盖表单未编辑的安全字段。
  private func submit() async {
    guard canSubmit else { return }
    isSubmitting = true
    errorMessage = nil
    defer {
      isSubmitting = false
      password = ""
      confirmation = ""
    }
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
    var payload: [String: JSONValue] = [
      "name": .string(trimmedName),
      "email": trimmedEmail.isEmpty ? .null : .string(trimmedEmail),
      "is_active": .bool(isCurrent ? existing?.isActive ?? isActive : isActive),
      "is_superuser": .bool(isCurrent ? existing?.isSuperuser ?? isSuperuser : isSuperuser),
    ]
    if !password.isEmpty {
      payload["password"] = .string(password)
    }
    var profileEdits: [String: JSONValue] = [:]
    for (key, value) in profileValues {
      let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
      if text != originalProfileValue(key) {
        profileEdits[key] = key == "nickname" || !text.isEmpty ? .string(text) : .null
      }
    }
    if !profileEdits.isEmpty { payload["settings"] = .object(profileEdits) }
    if !isCurrent && !isSuperuser {
      payload["permissions"] = UserManagementPayload.permissionChanges(
        original: existing?.originalPayload,
        categories: [
          "discovery": permDiscovery, "search": permSearch,
          "agent": permAgent, "library": permLibrary,
          "subscribe": permSubscribe, "manage": permManage,
        ], features: featurePermissions, music: policyStore.isMusicEnabled,
        search: policyStore.isResourceSearchEnabled)
    }
    payload = UserManagementPayload.merging(
      original: existing?.originalPayload ?? [:], edits: payload)
    do {
      let body = try JSONEncoder().encode(payload)
      let endpoint = try APIEndpoint(
        path: ["user"],
        method: isCreate ? .post : .put,
        body: body,
        trailingSlash: true)
      _ = try await session.request(
        endpoint, as: JSONValue.self, requiring: PermissionRequirement(category: .admin))
      try Task.checkCancellation()
      onSaved(isCreate ? "已新增用户「\(trimmedName)」。" : "已更新用户「\(trimmedName)」。")
      dismiss()
    } catch is CancellationError {
      return
    } catch {
      errorMessage = "保存用户失败，请检查用户名是否重复后重试。"
    }
  }
}
