import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// GitHub 授权页只消费当前实例返回的脱敏状态和一次性设备码。
@MainActor
struct NativeGitHubAuthorizationSheet: View {
  let session: NativeSession
  let language: AppLanguage
  private static let superuser = PermissionRequirement(category: .admin)
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var status: NativeGitHubTokenStatus?
  @State private var challenge: NativeGitHubDeviceCode?
  @State private var busy = false
  @State private var error: String?
  @State private var manual = false
  @State private var token = ""
  @State private var confirmDisconnect = false
  @State private var operation: Task<Void, Never>?

  /// 在系统设置弹窗内复用全局渐变及单行设置控件。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            if let error {
              Text(error).font(.subheadline).foregroundStyle(NativeTheme.warning)
            }
            if let status {
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  row(t("授权状态"), statusText(status))
                  if let challenge {
                    CinematicFormDivider()
                    row(t("设备授权码"), challenge.userCode)
                    CinematicFormDivider()
                    action(t("复制授权码")) { UIPasteboard.general.string = challenge.userCode }
                    CinematicFormDivider()
                    action(t("打开 GitHub")) {
                      openURL(NativeGitHubDeviceCode.verificationPage) { accepted in
                        if !accepted, self.challenge?.sessionID == challenge.sessionID {
                          error = t("无法打开 GitHub")
                        }
                      }
                    }
                    CinematicFormDivider()
                    action(t("取消授权")) {
                      self.challenge = nil
                      error = nil
                    }
                  } else {
                    CinematicFormDivider()
                    action(t("开始 GitHub 授权")) { run { try await start() } }
                    CinematicFormDivider()
                    action(t("手动输入令牌")) {
                      manual.toggle()
                      token = ""
                    }
                    if manual {
                      CinematicFormDivider()
                      HStack(spacing: 12) {
                        Text(t("GitHub 令牌")).layoutPriority(1)
                        Spacer(minLength: 8)
                        SecureField(t("输入令牌"), text: $token)
                          .textInputAutocapitalization(.never)
                          .autocorrectionDisabled()
                          .multilineTextAlignment(.trailing)
                          .accessibilityIdentifier("native-github-token")
                      }
                      .padding(.horizontal, 16)
                      .padding(.vertical, 13)
                      CinematicFormDivider()
                      action(t("保存令牌")) { run { try await saveToken() } }
                        .disabled(cleanToken.isEmpty || cleanToken.count > 512)
                    }
                    if status.configured {
                      CinematicFormDivider()
                      action(t("断开授权"), role: .destructive) { confirmDisconnect = true }
                        .accessibilityIdentifier("native-github-disconnect")
                    }
                  }
                }
              }
              .disabled(busy)
            } else if !busy {
              CinematicPanel(padding: 0) {
                action(t("重试")) { run { try await reload() } }
              }
            }
            if busy { ProgressView().frame(maxWidth: .infinity) }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
          .frame(maxWidth: 620)
          .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("native-github-auth-scroll")
      }
      .navigationTitle(t("GitHub 授权"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button(t("关闭")) { dismiss() }.tint(.primary)
        }
      }
      .confirmationDialog(t("断开当前 GitHub 授权？"), isPresented: $confirmDisconnect,
        titleVisibility: .visible)
      {
        Button(t("断开授权"), role: .destructive) { run { try await disconnect() } }
          .accessibilityIdentifier("native-github-disconnect-confirm")
        Button(t("取消"), role: .cancel) {}
      }
    }
    .nativeGlassSheet()
    .task { run { try await reload() } }
    .task(id: challenge?.sessionID) {
      if let challenge { await poll(challenge) }
    }
    .onDisappear {
      operation?.cancel()
      challenge = nil
      token = ""
    }
  }

  /// 读取当前实例语言中的授权词条。
  private func t(_ key: String) -> String { L10n.text(key, language: language) }

  /// 清除令牌输入中的复制粘贴空白。
  private var cleanToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// 优先显示重新授权状态，其次显示 GitHub 登录名。
  private func statusText(_ value: NativeGitHubTokenStatus) -> String {
    if value.needsReauthorization || value.valid == false && value.configured {
      return t("需要重新授权")
    }
    guard value.configured else { return t("未授权") }
    return value.login.flatMap { $0.isEmpty ? nil : $0 } ?? t("已授权")
  }

  /// 使用标准设置行，标签与状态各保持同侧对齐。
  private func row(_ label: String, _ value: String) -> some View {
    HStack(spacing: 8) {
      Text(label)
      Spacer(minLength: 8)
      Text(value).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 13)
  }

  /// 单行操作沿用表单内按钮，确认后才执行撤销。
  private func action(_ title: String, role: ButtonRole? = nil, run: @escaping () -> Void)
    -> some View
  {
    Button(role: role, action: run) {
      Text(title)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .foregroundStyle(role == .destructive ? NativeTheme.danger : Color.primary)
  }

  /// 串行处理设置动作，弹窗关闭后撤销读取资格并清除敏感草稿。
  private func run(_ action: @escaping @MainActor () async throws -> Void) {
    guard !busy else { return }
    busy = true
    error = nil
    operation = Task { @MainActor in
      defer { busy = false }
      do {
        try await action()
      } catch {
        if !Task.isCancelled { self.error = t("GitHub 授权请求失败，请重试") }
      }
    }
  }

  /// 构造当前实例的专用后台 API 请求。
  private func endpoint(
    _ path: String, method: APIMethod = .get, body: Data? = nil
  ) throws -> APIEndpoint {
    return try APIEndpoint(path: ["github", "auth", path], method: method, body: body)
  }

  /// 读取当前实例的脱敏授权，保留已有快照以供读取失败后重试。
  private func reload() async throws {
    status = try await session.request(
      endpoint("status"), as: NativeGitHubTokenStatus.self, requiring: Self.superuser).value
  }

  /// 仅在用户开始授权后申请设备码，验证服务端返回的官方入口。
  private func start() async throws {
    let result = try await session.request(
      endpoint("start", method: .post), as: NativeGitHubDeviceCode.self, requiring: Self.superuser).value
    guard result.verificationURI == NativeGitHubDeviceCode.verificationPage.absoluteString,
      !result.sessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      result.sessionID.count <= 128,
      !result.userCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      result.expiresIn > 0, result.intervalSeconds > 0
    else { throw APIError.invalidResponse }
    token = ""
    manual = false
    challenge = result
  }

  /// 固定当前设备码，按服务端给出的间隔轮询，关闭或更换时丢弃旧回执。
  private func poll(_ code: NativeGitHubDeviceCode) async {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(code.expiresIn))
    var interval = code.intervalSeconds
    do {
      while challenge?.sessionID == code.sessionID {
        let remaining = clock.now.duration(to: deadline)
        guard remaining > .zero else {
          error = t("设备授权码已过期")
          break
        }
        try await clock.sleep(for: min(.seconds(interval), remaining))
        guard challenge?.sessionID == code.sessionID else { return }
        if clock.now >= deadline {
          error = t("设备授权码已过期")
          break
        }
        let body = try JSONEncoder().encode(["session_id": code.sessionID])
        let result = try await session.request(
          endpoint("poll", method: .post, body: body), as: NativeGitHubPollResult.self,
          requiring: Self.superuser).value
        guard challenge?.sessionID == code.sessionID else { return }
        switch result.state {
        case .pending, .slow_down:
          interval = max(code.intervalSeconds, result.retryAfter ?? interval)
          continue
        case .authorized:
          if let updated = result.status { status = updated } else { try await reload() }
        case .denied, .expired, .failed:
          error = result.message.isEmpty ? t(result.state.errorKey) : result.message
        }
        break
      }
    } catch {
      if !Task.isCancelled, challenge?.sessionID == code.sessionID {
        self.error = t("GitHub 授权请求失败，请重试")
      }
    }
    if !Task.isCancelled, challenge?.sessionID == code.sessionID { challenge = nil }
  }

  /// 只向本实例提交令牌，成功回执后立即释空输入。
  private func saveToken() async throws {
    let value = cleanToken
    guard !value.isEmpty, value.count <= 512 else { return }
    let body = try JSONEncoder().encode(["token": value])
    status = try await session.request(
      endpoint("manual", method: .post, body: body), as: NativeGitHubTokenStatus.self,
      requiring: Self.superuser).value
    token = ""
    manual = false
  }

  /// 撤销成功后从同一实例回读结果。
  private func disconnect() async throws {
    try await session.perform(endpoint("token", method: .delete), requiring: Self.superuser)
    status = nil
    token = ""
    manual = false
    try await reload()
  }
}

/// 管理员的授权状态只包含公开身份和有效性。
private struct NativeGitHubTokenStatus: Decodable, Sendable {
  let configured: Bool
  let valid: Bool?
  let login: String?
  let needsReauthorization: Bool
  private enum CodingKeys: String, CodingKey {
    case configured, valid, login
    case needsReauthorization = "needs_reauthorization"
  }
}

/// 从后端获取的设备授权码。外部浏览器只打开官方验证页面。
private struct NativeGitHubDeviceCode: Decodable, Sendable {
  static let verificationPage = URL(string: "https://github.com/login/device")!
  let sessionID: String
  let verificationURI: String
  let userCode: String
  let expiresIn: Int
  let intervalSeconds: Int
  private enum CodingKeys: String, CodingKey {
    case sessionID = "session_id"
    case verificationURI = "verification_uri"
    case userCode = "user_code"
    case expiresIn = "expires_in"
    case intervalSeconds = "interval_seconds"
  }
}

/// 后端一次设备轮询的结果及重试间隔。
private struct NativeGitHubPollResult: Decodable, Sendable {
  /// 明确区分继续等待、授权完成和终止结果。
  enum State: String, Decodable, Sendable {
    case pending, authorized, slow_down, denied, expired, failed

    /// 后端未带文案时提供本地的终止提示。
    var errorKey: String {
      switch self {
      case .denied: "GitHub 授权被拒绝"
      case .expired: "设备授权码已过期"
      default: "GitHub 授权请求失败，请重试"
      }
    }
  }

  let state: State
  let message: String
  let retryAfter: Int?
  let status: NativeGitHubTokenStatus?
  private enum CodingKeys: String, CodingKey {
    case state, message, status
    case retryAfter = "retry_after"
  }
}
