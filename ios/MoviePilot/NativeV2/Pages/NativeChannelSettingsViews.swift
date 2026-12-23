import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 新版通知渠道设置接口客户端（完全对齐 `/api/v1/notification/channels*` 契约）。
enum NativeChannelSettingsAPI {
  /// 读取渠道设置总快照。
  @MainActor
  static func fetchSettings(session: NativeSession) async throws -> ChannelSettingsSnapshot {
    let ep = try APIEndpoint(path: ["notification", "channels"])
    return try await session.request(
      ep,
      as: ChannelSettingsSnapshot.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 读取投递规则可选本地账号列表。
  @MainActor
  static func fetchNotificationAccounts(session: NativeSession) async throws
    -> [ChannelNotificationAccount]
  {
    let ep = try APIEndpoint(path: ["notification", "channels", "notification-accounts"])
    return try await session.request(
      ep,
      as: [ChannelNotificationAccount].self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 创建新的共享渠道连接。
  @MainActor
  static func createConnection(
    _ payload: ChannelConnectionCreatePayload,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<ChannelConnectionInfoRecord> {
    let body = try JSONEncoder().encode(payload)
    let ep = try APIEndpoint(
      path: ["notification", "channels", "connections"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      ep,
      as: NativeRawAPIEnvelope<ChannelConnectionInfoRecord>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 读取单个连接的可编辑表单值与字段权限。
  @MainActor
  static func fetchConnectionForm(
    connectionID: String,
    session: NativeSession
  ) async throws -> ChannelConnectionFormSnapshot {
    let ep = try APIEndpoint(path: ["notification", "channels", connectionID, "connection"])
    return try await session.request(
      ep,
      as: ChannelConnectionFormSnapshot.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 更新共享连接基础配置。
  @MainActor
  static func updateConnection(
    connectionID: String,
    payload: ChannelConnectionEditPayload,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<ChannelConnectionInfoRecord> {
    let body = try JSONEncoder().encode(payload)
    let ep = try APIEndpoint(
      path: ["notification", "channels", connectionID, "connection"],
      method: .put,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      ep,
      as: NativeRawAPIEnvelope<ChannelConnectionInfoRecord>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 核验并轮换平台凭据（保留 `success == false` 时的 `verification_required` 状态与提示）。
  @MainActor
  static func rotateCredential(
    connectionID: String,
    payload: ChannelCredentialRotationPayload,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<ChannelConnectionInfoRecord> {
    let body = try JSONEncoder().encode(payload)
    let ep = try APIEndpoint(
      path: ["notification", "channels", connectionID, "credential"],
      method: .put,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      ep,
      as: NativeRawAPIEnvelope<ChannelConnectionInfoRecord>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 查询删除连接前受影响的成员与定时任务引用数量。
  @MainActor
  static func fetchReferences(
    connectionID: String,
    session: NativeSession
  ) async throws -> ChannelConnectionReferencesSnapshot {
    let ep = try APIEndpoint(path: ["notification", "channels", connectionID, "references"])
    return try await session.request(
      ep,
      as: ChannelConnectionReferencesSnapshot.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 按三个资源版本号删除共享连接。
  @MainActor
  static func deleteConnection(
    connectionID: String,
    payload: ChannelConnectionDeletePayload,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<ChannelConnectionInfoRecord> {
    let body = try JSONEncoder().encode(payload)
    let ep = try APIEndpoint(
      path: ["notification", "channels", connectionID, "connection"],
      method: .delete,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      ep,
      as: NativeRawAPIEnvelope<ChannelConnectionInfoRecord>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 更新指定连接的通知投递路由。
  @MainActor
  static func updateNotificationRoute(
    connectionID: String,
    payload: ChannelNotificationRouteEditPayload,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<ChannelNotificationRoute> {
    let body = try JSONEncoder().encode(payload)
    let ep = try APIEndpoint(
      path: ["notification", "channels", connectionID, "notification"],
      method: .put,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      ep,
      as: NativeRawAPIEnvelope<ChannelNotificationRoute>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 更新指定连接的机器人交互策略。
  @MainActor
  static func updateInteractionPolicy(
    connectionID: String,
    payload: ChannelInteractionPolicyEditPayload,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<ChannelInteractionPolicy> {
    let body = try JSONEncoder().encode(payload)
    let ep = try APIEndpoint(
      path: ["notification", "channels", connectionID, "interaction"],
      method: .put,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      ep,
      as: NativeRawAPIEnvelope<ChannelInteractionPolicy>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 保存通知页面连接卡片顺序。
  @MainActor
  static func reorderNotifications(
    payload: ChannelCardOrderPayload,
    session: NativeSession
  ) async throws {
    let body = try JSONEncoder().encode(payload)
    let ep = try APIEndpoint(
      path: ["notification", "channels", "order", "notification"],
      method: .put,
      body: body
    )
    try await session.perform(ep, requiring: PermissionRequirement(category: .admin))
  }

  /// 调用 `POST /api/v1/notification/manage`（如 WechatClawBot 扫码状态、刷新二维码、退出登录）。
  @MainActor
  static func manageChannel<Payload: Decodable & Sendable>(
    target: String,
    action: String,
    params: [String: JSONValue],
    as type: Payload.Type = Payload.self,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<Payload> {
    let req: [String: JSONValue] = [
      "target": .string(target),
      "action": .string(action),
      "params": .object(params),
    ]
    let body = try JSONEncoder().encode(req)
    let ep = try APIEndpoint(
      path: ["notification", "manage"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      ep,
      as: NativeRawAPIEnvelope<Payload>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 轮换 AppPush 中继实例凭据（`POST /api/v1/notification/app/instance`）。
  @MainActor
  static func rotateAppPushInstance(
    sourceName: String,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<JSONValue> {
    let body = try JSONEncoder().encode(["source": sourceName])
    let ep = try APIEndpoint(
      path: ["notification", "app", "instance"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      ep,
      as: NativeRawAPIEnvelope<JSONValue>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 判断错误是否为并发版本冲突（HTTP 409）。
  static func isConflict(_ error: any Error) -> Bool {
    (error as? APIError) == .httpStatus(409)
  }
}

/// 单个平台连接配置字段描述（严格对齐新版后端连接专用字段）。
struct NativeChannelFieldSpec: Identifiable, Sendable {
  let key: String
  let label: String
  let placeholder: String
  var isSecret: Bool = false
  var isNumber: Bool = false
  var id: String { key }

  /// 返回指定渠道类型及接入模式下的连接配置字段集合。
  static func fields(for provider: String, wechatMode: String) -> [NativeChannelFieldSpec] {
    switch provider.lowercased() {
    case "wechat":
      if wechatMode == "bot" {
        return [
          .init(key: "WECHAT_BOT_ID", label: "机器人 ID", placeholder: "WECHAT_BOT_ID"),
          .init(
            key: "WECHAT_BOT_SECRET", label: "机器人密钥", placeholder: "WECHAT_BOT_SECRET",
            isSecret: true),
          .init(
            key: "WECHAT_BOT_WS_URL", label: "WebSocket 地址",
            placeholder: "wss://openws.work.weixin.qq.com"),
        ]
      }
      return [
        .init(key: "WECHAT_CORPID", label: "企业 ID", placeholder: "WECHAT_CORPID"),
        .init(key: "WECHAT_APP_ID", label: "应用 AgentId", placeholder: "WECHAT_APP_ID"),
        .init(
          key: "WECHAT_APP_SECRET", label: "应用 Secret", placeholder: "WECHAT_APP_SECRET",
          isSecret: true),
        .init(
          key: "WECHAT_PROXY", label: "代理地址", placeholder: "默认 https://qyapi.weixin.qq.com"),
        .init(key: "WECHAT_TOKEN", label: "回调 Token", placeholder: "可选"),
        .init(
          key: "WECHAT_ENCODING_AESKEY", label: "EncodingAESKey", placeholder: "可选",
          isSecret: true),
      ]
    case "wechatclawbot":
      return [
        .init(
          key: "WECHATCLAWBOT_BASE_URL", label: "服务地址",
          placeholder: "https://ilinkai.weixin.qq.com"),
        .init(
          key: "WECHATCLAWBOT_POLL_TIMEOUT", label: "轮询超时 (秒)", placeholder: "25",
          isNumber: true),
      ]
    case "feishu":
      return [
        .init(key: "FEISHU_APP_ID", label: "App ID", placeholder: "cli_xxx"),
        .init(
          key: "FEISHU_APP_SECRET", label: "App Secret", placeholder: "应用密钥", isSecret: true),
      ]
    case "telegram":
      return [
        .init(
          key: "TELEGRAM_TOKEN", label: "Bot Token", placeholder: "123456:ABC-DEF...",
          isSecret: true),
        .init(
          key: "API_URL", label: "自定义 API 地址", placeholder: "默认 https://api.telegram.org"),
      ]
    case "slack":
      return [
        .init(
          key: "SLACK_OAUTH_TOKEN", label: "Bot OAuth Token", placeholder: "xoxb-...",
          isSecret: true),
        .init(
          key: "SLACK_APP_TOKEN", label: "App-Level Token", placeholder: "xapp-...",
          isSecret: true),
      ]
    case "discord":
      return [
        .init(
          key: "DISCORD_BOT_TOKEN", label: "Bot Token", placeholder: "Discord 机器人令牌",
          isSecret: true)
      ]
    case "synologychat":
      return [
        .init(
          key: "SYNOLOGYCHAT_WEBHOOK", label: "Webhook 地址",
          placeholder: "群晖 Chat Incoming Webhook"),
        .init(key: "SYNOLOGYCHAT_TOKEN", label: "Token", placeholder: "可选", isSecret: true),
        .init(
          key: "SYNOLOGYCHAT_DETAIL_LINK", label: "详情链接前缀", placeholder: "可选，消息点击跳转地址"),
      ]
    case "dingtalk":
      return [
        .init(
          key: "DINGTALK_WEBHOOK", label: "Webhook 地址",
          placeholder: "https://oapi.dingtalk.com/robot/send?..."),
        .init(key: "DINGTALK_SECRET", label: "加签密钥", placeholder: "SEC...", isSecret: true),
      ]
    case "vocechat":
      return [
        .init(key: "VOCECHAT_HOST", label: "服务器地址", placeholder: "https://chat.example.com"),
        .init(key: "VOCECHAT_API_KEY", label: "API Key", placeholder: "机器人密钥", isSecret: true),
      ]
    case "qqbot":
      return [
        .init(key: "QQ_APP_ID", label: "App ID", placeholder: "QQ 开放平台 AppID"),
        .init(
          key: "QQ_APP_SECRET", label: "App Secret", placeholder: "QQ 开放平台密钥", isSecret: true),
      ]
    case "apppush":
      return [
        .init(key: "PUSH_SERVER_URL", label: "推送中继地址", placeholder: "留空使用官方中继"),
        .init(key: "PUSH_RELAY_KEY", label: "中继密钥", placeholder: "留空自动管理", isSecret: true),
      ]
    case "webpush":
      return []
    default:
      return []
    }
  }
}

// MARK: - 1. 新建共享渠道连接弹窗

/// 新建共享渠道连接弹窗（`POST /api/v1/notification/channels/connections`）。
@MainActor
struct NativeChannelCreateSheet: View {
  let session: NativeSession
  let serverProviders: [String: String]
  let onCreated: (ChannelConnectionInfoRecord) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var provider = "wechat"
  @State private var name = "企业微信"
  @State private var wechatMode = "app"
  @State private var fieldValues: [String: String] = [:]
  @State private var isSubmitting = false
  @State private var errorMessage: String?

  private var providerChoices: [NativeBrandChoiceItem] {
    ChannelSettingsHelper.mergedProviders(serverProviders: serverProviders).map {
      NativeBrandChoiceItem(id: $0.id, title: $0.name, iconType: $0.id)
    }
  }

  private var activeFields: [NativeChannelFieldSpec] {
    NativeChannelFieldSpec.fields(for: provider, wechatMode: wechatMode)
  }

  private var canSubmit: Bool {
    !isSubmitting && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !provider.isEmpty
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
                  .font(.footnote)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            VStack(alignment: .leading, spacing: 10) {
              Text("渠道平台")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
              NativeBrandOptionGrid(
                kind: .notification,
                items: providerChoices,
                selection: $provider,
                columns: 3
              )
              .onChange(of: provider) { next in
                let oldDefault = ChannelSettingsHelper.displayProviderName(
                  provider, serverProviders: serverProviders)
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty
                  || ChannelSettingsHelper.mergedProviders(serverProviders: serverProviders)
                    .contains(where: { $0.name == trimmed })
                  || trimmed == oldDefault
                {
                  name = ChannelSettingsHelper.displayProviderName(
                    next, serverProviders: serverProviders)
                }
                applyProviderDefaults(for: next)
              }
            }

            VStack(alignment: .leading, spacing: 8) {
              Text("基本设置")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
              CinematicPanel(padding: 0) {
                HStack(spacing: 12) {
                  Text("连接名称")
                    .font(.body)
                  TextField("例如：家庭 Telegram", text: $name)
                    .multilineTextAlignment(.trailing)
                    .font(.body)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
              }
            }

            VStack(alignment: .leading, spacing: 8) {
              Text("连接配置")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  if provider.lowercased() == "wechat" {
                    HStack {
                      Text("接入方式").font(.body)
                      Spacer()
                      Picker("接入方式", selection: $wechatMode) {
                        Text("自建应用").tag("app")
                        Text("智能机器人").tag("bot")
                      }
                      .pickerStyle(.segmented)
                      .frame(maxWidth: 190)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 54)
                    .onChange(of: wechatMode) { nextMode in
                      if nextMode == "bot"
                        && (fieldValues["WECHAT_BOT_WS_URL"] ?? "").isEmpty
                      {
                        fieldValues["WECHAT_BOT_WS_URL"] = "wss://openws.work.weixin.qq.com"
                      }
                    }
                    CinematicFormDivider()
                  }

                  if activeFields.isEmpty {
                    Text("该平台无需额外连接参数，创建后可在通知与交互管理中细化投递规则。")
                      .font(.footnote)
                      .foregroundStyle(.secondary)
                      .frame(maxWidth: .infinity, alignment: .leading)
                      .padding(16)
                  } else {
                    ForEach(Array(activeFields.enumerated()), id: \.element.id) { idx, spec in
                      if idx > 0 { CinematicFormDivider() }
                      VStack(alignment: .leading, spacing: 6) {
                        Text(spec.label)
                          .font(.footnote.weight(.medium))
                          .foregroundStyle(.secondary)
                        if spec.isSecret {
                          SecureField(
                            spec.placeholder,
                            text: Binding(
                              get: { fieldValues[spec.key] ?? "" },
                              set: { fieldValues[spec.key] = $0 }
                            )
                          )
                          .textInputAutocapitalization(.never)
                          .autocorrectionDisabled()
                          .font(.body)
                        } else {
                          TextField(
                            spec.placeholder,
                            text: Binding(
                              get: { fieldValues[spec.key] ?? "" },
                              set: { fieldValues[spec.key] = $0 }
                            )
                          )
                          .textInputAutocapitalization(.never)
                          .autocorrectionDisabled()
                          .keyboardType(spec.isNumber ? .numberPad : .default)
                          .font(.body)
                        }
                      }
                      .padding(.horizontal, 16)
                      .padding(.vertical, 12)
                    }
                  }
                }
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
      }
      .navigationTitle("新建渠道连接")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
            .disabled(isSubmitting)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await submit() }
          } label: {
            if isSubmitting {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text("创建").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(!canSubmit)
        }
      }
      .onAppear { applyProviderDefaults(for: provider) }
    }
    .nativeGlassSheet()
  }

  /// 切换新连接类型时填充适用默认值。
  private func applyProviderDefaults(for targetProvider: String) {
    switch targetProvider.lowercased() {
    case "wechat":
      if wechatMode == "bot" && (fieldValues["WECHAT_BOT_WS_URL"] ?? "").isEmpty {
        fieldValues["WECHAT_BOT_WS_URL"] = "wss://openws.work.weixin.qq.com"
      }
    case "wechatclawbot":
      if (fieldValues["WECHATCLAWBOT_BASE_URL"] ?? "").isEmpty {
        fieldValues["WECHATCLAWBOT_BASE_URL"] = "https://ilinkai.weixin.qq.com"
      }
      if (fieldValues["WECHATCLAWBOT_POLL_TIMEOUT"] ?? "").isEmpty {
        fieldValues["WECHATCLAWBOT_POLL_TIMEOUT"] = "25"
      }
    default:
      break
    }
  }

  /// 校验后创建新连接。
  private func submit() async {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else { return }
    isSubmitting = true
    errorMessage = nil
    defer { isSubmitting = false }

    var providerConfig: [String: JSONValue] = [:]
    if provider.lowercased() == "wechat" {
      providerConfig["WECHAT_MODE"] = .string(wechatMode)
    }
    for spec in activeFields {
      let raw = (fieldValues[spec.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !raw.isEmpty else { continue }
      if spec.isNumber, let num = Double(raw) {
        providerConfig[spec.key] = .number(num)
      } else {
        providerConfig[spec.key] = .string(raw)
      }
    }

    let payload = ChannelConnectionCreatePayload(
      name: trimmedName,
      provider: provider,
      providerConfig: providerConfig
    )
    do {
      let envelope = try await NativeChannelSettingsAPI.createConnection(payload, session: session)
      if envelope.success, let created = envelope.data {
        onCreated(created)
        dismiss()
      } else {
        errorMessage = envelope.message.isEmpty ? "创建渠道连接失败，请核对名称与参数。" : envelope.message
      }
    } catch {
      if case APIError.httpStatus(422) = error {
        errorMessage = "连接名称重复或平台配置无效，请检查后重试。"
      } else {
        errorMessage = "创建渠道连接失败，请稍后重试。"
      }
    }
  }
}

// MARK: - 2. 统一渠道编辑弹窗（连接配置 / 通知管理 / 交互管理）

/// 统一渠道编辑弹窗的三个分段。
enum NativeChannelEditorTab: String, Identifiable {
  case connection = "连接配置"
  case notification = "通知管理"
  case interaction = "交互管理"

  /// 稳定标识。
  var id: String { rawValue }
}

/// 统一渠道编辑弹窗：在一个弹窗内通过顶部分段切换连接配置、通知管理与交互管理，各分区维护独立草稿与版本号。
@MainActor
struct NativeChannelEditorSheet: View {
  let session: NativeSession
  let connectionID: String
  let initialSnapshot: ChannelSettingsSnapshot
  let initialTab: NativeChannelEditorTab
  let onSnapshotMutated: (String?, Bool) -> Void

  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var snapshot: ChannelSettingsSnapshot
  @State private var activeTab: NativeChannelEditorTab
  @State private var banner: (isError: Bool, text: String)?

  // Tab 1: 连接配置草稿
  @State private var connectionFormLoaded = false
  @State private var connectionFormLoading = false
  @State private var connectionRevision: Int
  @State private var draftName: String
  @State private var draftEnabled: Bool
  @State private var draftProviderValues: [String: String] = [:]
  @State private var draftOriginalValues: [String: JSONValue] = [:]
  @State private var editableFields: [String] = []
  @State private var inboundTokenInput = ""
  @State private var newCredentialSecret = ""
  private var editingLocked: Bool {
    isSavingConnection || isSavingNotification || isSavingInteraction || isDeletingConnection
      || isRotatingCredential || isRotatingAppPush
  }

  @State private var isSavingConnection = false
  @State private var isRotatingCredential = false
  @State private var isRotatingAppPush = false

  // WechatClawBot 登录管理状态
  @State private var clawBotLoading = false
  @State private var clawBotActionBusy = false
  @State private var clawBotConnected = false
  @State private var clawBotAccountID: String?
  @State private var clawBotQRSource = ""
  @State private var clawBotQRStatus: String?
  @State private var clawBotPollToken = UUID()

  // 删除确认状态
  @State private var pendingDeleteRefs: ChannelConnectionReferencesSnapshot?
  @State private var isLoadingDeleteRefs = false
  @State private var showsDeleteConfirm = false
  @State private var isDeletingConnection = false

  // Tab 2: 通知管理草稿
  @State private var draftNotifyEnabled: Bool
  @State private var draftNotifyMessageTypes: Set<String>
  @State private var draftNotifyRules: [ChannelNotificationRule]
  @State private var notifyRevision: Int
  @State private var notificationAccounts: [ChannelNotificationAccount] = []
  @State private var isSavingNotification = false
  @State private var editingNotificationRule: ChannelNotificationRule?
  @State private var showsNewNotificationRule = false

  // Tab 3: 交互管理草稿
  @State private var draftInteractEnabled: Bool
  @State private var draftCommandGuildID: String
  @State private var draftPlatformOptions: [String: JSONValue]
  @State private var draftAdmission: String
  @State private var draftAdmissionRules: [ChannelAdmissionRule]
  @State private var draftAutoDownload: String
  @State private var draftAutoDownloadRules: [ChannelInteractionMatch]
  @State private var interactRevision: Int
  @State private var isSavingInteraction = false
  @State private var editingAdmissionRule: ChannelAdmissionRule?
  @State private var showsNewAdmissionRule = false
  @State private var editingDownloadRule: ChannelInteractionMatch?
  @State private var showsNewDownloadRule = false
  @State private var showsClearRulesConfirm = false
  @State private var pendingClearedRulesCount = 0

  /// 初始化统一渠道编辑弹窗。
  init(
    session: NativeSession,
    connectionID: String,
    initialSnapshot: ChannelSettingsSnapshot,
    initialTab: NativeChannelEditorTab = .connection,
    onSnapshotMutated: @escaping (String?, Bool) -> Void
  ) {
    self.session = session
    self.connectionID = connectionID
    self.initialSnapshot = initialSnapshot
    self.initialTab = initialTab
    self.onSnapshotMutated = onSnapshotMutated

    let conn = initialSnapshot.connections.first(where: { $0.id == connectionID })
    let route = initialSnapshot.notificationRoute(for: connectionID)
    let policy = initialSnapshot.interactionPolicy(for: connectionID)

    _snapshot = State(initialValue: initialSnapshot)
    let resolvedTab: NativeChannelEditorTab =
      (initialTab == .interaction && policy == nil) ? .connection : initialTab
    _activeTab = State(initialValue: resolvedTab)

    _connectionRevision = State(initialValue: conn?.revision ?? 0)
    _draftName = State(initialValue: conn?.name ?? "")
    _draftEnabled = State(initialValue: conn?.enabled ?? true)

    _draftNotifyEnabled = State(initialValue: route?.enabled ?? true)
    _draftNotifyMessageTypes = State(
      initialValue: Set(route?.messageTypes ?? ChannelSettingsHelper.allMessageTypes)
    )
    _draftNotifyRules = State(initialValue: route?.rules ?? [])
    _notifyRevision = State(initialValue: route?.revision ?? 0)

    _draftInteractEnabled = State(initialValue: policy?.enabled ?? false)
    let rawGuild: String = {
      if case .string(let s) = policy?.platformOptions["command_guild_id"] { return s }
      return ""
    }()
    _draftCommandGuildID = State(initialValue: rawGuild)
    _draftPlatformOptions = State(initialValue: policy?.platformOptions ?? [:])
    _draftAdmission = State(initialValue: policy?.admission ?? "manual")
    _draftAdmissionRules = State(initialValue: policy?.admissionRules ?? [])
    _draftAutoDownload = State(initialValue: policy?.autoDownload ?? "off")
    _draftAutoDownloadRules = State(initialValue: policy?.autoDownloadRules ?? [])
    _interactRevision = State(initialValue: policy?.revision ?? 0)
  }

  private var connection: ChannelConnectionInfoRecord? {
    snapshot.connections.first(where: { $0.id == connectionID })
  }

  private var notificationRoute: ChannelNotificationRoute? {
    snapshot.notificationRoute(for: connectionID)
  }

  private var interactionPolicy: ChannelInteractionPolicy? {
    snapshot.interactionPolicy(for: connectionID)
  }

  private var capabilities: ChannelPlatformCapabilitiesRecord {
    snapshot.capability(for: connectionID)
  }

  private var availableTabs: [NativeChannelEditorTab] {
    var tabs: [NativeChannelEditorTab] = [.connection, .notification]
    if interactionPolicy != nil {
      tabs.append(.interaction)
    }
    return tabs
  }

  private var notificationTargetKinds: [String] {
    snapshot.notificationTargetKinds[connectionID] ?? capabilities.targetKinds
  }

  private var allowedAdmissionModes: [String] {
    let modes = snapshot.admissionModes[connectionID] ?? []
    return modes.isEmpty ? ["manual", "manual_rules", "rules", "open"] : modes
  }

  private var allowedRuleKinds: [String] {
    let kinds = snapshot.ruleKinds[connectionID] ?? capabilities.ruleKinds
    return kinds.isEmpty ? ["user", "group", "private"] : kinds
  }

  private var wechatMode: String {
    if let conn = connection, conn.mode == "bot" { return "bot" }
    if (draftProviderValues["WECHAT_MODE"] ?? "").lowercased() == "bot" { return "bot" }
    return "app"
  }

  /// 隐藏精简版不提供的通知场景，保留旧规则中未编辑的选项。
  private var visibleMessageTypes: [String] {
    ChannelSettingsHelper.allMessageTypes.filter { !policyStore.policy.isLite || $0 != "智能体" }
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            if availableTabs.count > 1 {
              Picker("管理分区", selection: $activeTab) {
                ForEach(availableTabs) { tab in
                  Text(tab.rawValue).tag(tab)
                }
              }
              .pickerStyle(.segmented)
              .accessibilityIdentifier("native-channel-editor-tabs")
            }

            if let banner {
              CinematicPanel(padding: 12) {
                HStack(spacing: 8) {
                  Image(
                    systemName: banner.isError
                      ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                  )
                  .foregroundStyle(banner.isError ? NativeTheme.warning : NativeTheme.success)
                  Text(banner.text)
                    .font(.footnote)
                    .foregroundStyle(.primary.opacity(0.9))
                  Spacer(minLength: 0)
                }
              }
            }

            switch activeTab {
            case .connection:
              connectionTabContent
            case .notification:
              notificationTabContent
            case .interaction:
              interactionTabContent
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
      }
      .disabled(editingLocked)
      .interactiveDismissDisabled(editingLocked)
      .navigationTitle(connection?.name ?? "渠道设置")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭") { dismiss() }.disabled(editingLocked)
            .tint(.primary)
        }
        ToolbarItem(placement: .confirmationAction) {
          saveToolbarButton.disabled(editingLocked).accessibilityIdentifier("native-channel-save")
        }
      }
      .task(id: connectionID) {
        await loadConnectionForm()
        if capabilities.accountTargets {
          await loadNotificationAccounts()
        }
      }
      .task(id: clawBotPollToken) {
        guard capabilities.loginManagement else { return }
        await pollClawBotStatusLoop()
      }
      .sheet(isPresented: $showsNewNotificationRule) {
        NativeNotificationRuleEditorSheet(
          initial: nil,
          targetKinds: notificationTargetKinds,
          capabilities: capabilities,
          accounts: notificationAccounts
        ) { newRule in
          draftNotifyRules.append(newRule)
        }
      }
      .sheet(item: $editingNotificationRule) { rule in
        NativeNotificationRuleEditorSheet(
          initial: rule,
          targetKinds: notificationTargetKinds,
          capabilities: capabilities,
          accounts: notificationAccounts,
          onDelete: {
            draftNotifyRules.removeAll { $0.id == rule.id }
          }
        ) { updated in
          if let idx = draftNotifyRules.firstIndex(where: { $0.id == rule.id }) {
            draftNotifyRules[idx] = updated
          }
        }
      }
      .sheet(isPresented: $showsNewAdmissionRule) {
        NativeAdmissionRuleEditorSheet(
          initial: nil,
          ruleKinds: allowedRuleKinds,
          capabilities: capabilities,
          resourceSearchEnabled: policyStore.isResourceSearchEnabled
        ) { created in
          draftAdmissionRules.append(created)
        }
      }
      .sheet(item: $editingAdmissionRule) { rule in
        NativeAdmissionRuleEditorSheet(
          initial: rule,
          ruleKinds: allowedRuleKinds,
          capabilities: capabilities,
          resourceSearchEnabled: policyStore.isResourceSearchEnabled,
          onDelete: {
            draftAdmissionRules.removeAll { $0.id == rule.id }
          }
        ) { updated in
          if let idx = draftAdmissionRules.firstIndex(where: { $0.id == rule.id }) {
            draftAdmissionRules[idx] = updated
          }
        }
      }
      .sheet(isPresented: $showsNewDownloadRule) {
        NativeAutoDownloadRuleEditorSheet(
          initial: nil,
          ruleKinds: allowedRuleKinds,
          capabilities: capabilities
        ) { created in
          draftAutoDownloadRules.append(created)
        }
      }
      .sheet(item: $editingDownloadRule) { rule in
        NativeAutoDownloadRuleEditorSheet(
          initial: rule,
          ruleKinds: allowedRuleKinds,
          capabilities: capabilities,
          onDelete: {
            draftAutoDownloadRules.removeAll { $0.id == rule.id }
          }
        ) { updated in
          if let idx = draftAutoDownloadRules.firstIndex(where: { $0.id == rule.id }) {
            draftAutoDownloadRules[idx] = updated
          }
        }
      }
      .alert("移除共享连接", isPresented: $showsDeleteConfirm) {
        Button("移除", role: .destructive) { Task { await performDeleteConnection() } }
        Button("取消", role: .cancel) {}
      } message: {
        let name = connection?.name ?? connectionID
        if let refs = pendingDeleteRefs {
          Text(
            "移除「\(name)」会同时删除连接、通知路由和交互策略。此连接关联 \(refs.memberCount) 条授权成员记录和 \(refs.taskCount) 个定时任务（历史记录将保留但停止生效）。"
          )
        } else {
          Text("移除「\(name)」会同时删除连接、通知路由和交互策略，且无法撤销。")
        }
      }
      .alert("清空不适用规则并保存？", isPresented: $showsClearRulesConfirm) {
        Button("清空并保存", role: .destructive) {
          Task { await saveInteractionPolicy(confirmedClearRules: true) }
        }
        Button("取消", role: .cancel) {}
      } message: {
        Text("当前模式不适用已有的 \(pendingClearedRulesCount) 条规则，保存后将清空这些规则且无法直接恢复。")
      }
    }
    .nativeGlassSheet()
  }

  @ViewBuilder
  private var saveToolbarButton: some View {
    switch activeTab {
    case .connection:
      Button {
        Task { await saveConnection() }
      } label: {
        if isSavingConnection {
          ProgressView().controlSize(.small).tint(.primary)
        } else {
          Text("保存").fontWeight(.semibold)
        }
      }
      .tint(.primary)
      .disabled(
        isSavingConnection
          || draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          || !connectionFormLoaded
      )
    case .notification:
      Button {
        Task { await saveNotificationRoute() }
      } label: {
        if isSavingNotification {
          ProgressView().controlSize(.small).tint(.primary)
        } else {
          Text("保存").fontWeight(.semibold)
        }
      }
      .tint(.primary)
      .disabled(isSavingNotification || notificationRoute == nil)
    case .interaction:
      Button {
        attemptSaveInteraction()
      } label: {
        if isSavingInteraction {
          ProgressView().controlSize(.small).tint(.primary)
        } else {
          Text("保存").fontWeight(.semibold)
        }
      }
      .tint(.primary)
      .disabled(isSavingInteraction || interactionPolicy == nil)
    }
  }

  // MARK: - Tab 1: 连接配置

  private var connectionTabContent: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let conn = connection, conn.requiresVerification {
        warningPanel("平台身份待核验，连接已暂停收发。请在下方重新核验凭据以恢复。")
      }

      if let conn = connection {
        CinematicPanel(padding: 14) {
          HStack(spacing: 12) {
            NativeBrandIcon(kind: .notification, type: conn.provider, size: 42, cornerRadius: 11)
            VStack(alignment: .leading, spacing: 3) {
              Text(
                ChannelSettingsHelper.displayProviderName(
                  conn.provider, serverProviders: snapshot.providers)
              )
              .font(.subheadline.weight(.semibold))
              Text("连接 ID：\(conn.id) · 版本 v\(connectionRevision)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
          }
        }
      }

      VStack(alignment: .leading, spacing: 8) {
        sectionCaption("基础连接设置")
        CinematicPanel(padding: 0) {
          VStack(spacing: 0) {
            HStack(spacing: 12) {
              Text("连接名称").font(.body)
              TextField("连接显示名称", text: $draftName)
                .accessibilityIdentifier("native-channel-name")
                .multilineTextAlignment(.trailing)
                .font(.body)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            CinematicFormDivider()
            Toggle("启用连接（影响通知与交互）", isOn: $draftEnabled)
              .font(.body)
              .tint(appearance.accentColor)
              .padding(.horizontal, 16)
              .frame(minHeight: 54)
          }
        }
      }

      if connectionFormLoading && !connectionFormLoaded {
        CinematicPanel(padding: 16) {
          HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在读取平台配置…").font(.subheadline).foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        providerConfigFieldsSection
      }

      if capabilities.inboundToken {
        inboundTokenSection
      }

      if connection?.canRotateCredential == true {
        credentialRotationSection
      }

      if capabilities.loginManagement {
        clawBotLoginSection
      }

      if connection?.provider.lowercased() == "apppush" {
        appPushRelaySection
      }

      if snapshot.canDeleteConnections {
        Button(role: .destructive) {
          Task { await prepareDeleteConnection() }
        } label: {
          HStack(spacing: 8) {
            if isLoadingDeleteRefs || isDeletingConnection {
              ProgressView().controlSize(.small).tint(NativeTheme.danger)
            } else {
              Image(systemName: "trash")
            }
            Text("移除该共享连接")
              .font(.body.weight(.semibold))
          }
          .foregroundStyle(NativeTheme.danger)
          .frame(maxWidth: .infinity, minHeight: 50)
          .background(
            NativeTheme.danger.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
          )
        }
        .buttonStyle(.plain)
        .disabled(isLoadingDeleteRefs || isDeletingConnection)
      }
    }
  }

  private var resolvedConnectionFields: [NativeChannelFieldSpec] {
    let provider = connection?.provider ?? ""
    var specs = NativeChannelFieldSpec.fields(for: provider, wechatMode: wechatMode)
    let knownKeys = Set(specs.map(\.key))
    let extraKeys = Set(draftProviderValues.keys).union(editableFields)
      .subtracting(knownKeys)
      .subtracting(["WECHAT_MODE"])
      .sorted()
    for key in extraKeys {
      specs.append(NativeChannelFieldSpec(key: key, label: key, placeholder: key))
    }
    return specs
  }

  @ViewBuilder
  private var providerConfigFieldsSection: some View {
    let fields = resolvedConnectionFields
    if !fields.isEmpty {
      let editableSet = Set(editableFields)
      let hasLocked = fields.contains { !editableSet.contains($0.key) }
      VStack(alignment: .leading, spacing: 8) {
        sectionCaption("平台连接参数")
        if hasLocked {
          Text("锁定字段受连接身份保护，如需更换请新建连接。")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
        }
        CinematicPanel(padding: 0) {
          VStack(spacing: 0) {
            ForEach(Array(fields.enumerated()), id: \.element.id) { idx, spec in
              if idx > 0 { CinematicFormDivider() }
              let isEditable = snapshot.canEditProviderConfig && editableSet.contains(spec.key)
              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                  Text(spec.label)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                  if !isEditable {
                    Image(systemName: "lock.fill")
                      .font(.caption2)
                      .foregroundStyle(.secondary.opacity(0.75))
                  }
                }
                if isEditable {
                  if spec.isSecret {
                    SecureField(
                      spec.placeholder,
                      text: Binding(
                        get: { draftProviderValues[spec.key] ?? "" },
                        set: { draftProviderValues[spec.key] = $0 }
                      )
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body)
                  } else {
                    TextField(
                      spec.placeholder,
                      text: Binding(
                        get: { draftProviderValues[spec.key] ?? "" },
                        set: { draftProviderValues[spec.key] = $0 }
                      )
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(spec.isNumber ? .numberPad : .default)
                    .font(.body)
                  }
                } else {
                  let val = draftProviderValues[spec.key] ?? ""
                  Text(val.isEmpty ? "（已受保护 / 未回显）" : val)
                    .font(.body.monospaced())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 12)
              .opacity(isEditable ? 1.0 : 0.72)
            }
          }
        }
      }
    }
  }

  private var inboundTokenSection: some View {
    let tokenError = ChannelSettingsHelper.validateInboundToken(inboundTokenInput)
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        sectionCaption("回调验证令牌")
        Spacer()
        if connection?.inboundTokenConfigured == true {
          Text("已配置")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(NativeTheme.success)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(NativeTheme.success.opacity(0.14), in: Capsule())
        }
      }
      CinematicPanel(padding: 0) {
        VStack(alignment: .leading, spacing: 6) {
          SecureField(
            connection?.inboundTokenConfigured == true
              ? "留空保留现有令牌（32-256 字符）" : "输入 32 至 256 字符回调令牌",
            text: $inboundTokenInput
          )
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(.body)
          if let tokenError {
            Text(tokenError)
              .font(.caption)
              .foregroundStyle(NativeTheme.danger)
          } else {
            Text("留空将保留现有令牌；设置后需在平台回调地址附带 channel_token 参数。")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
      }
    }
  }

  private var credentialRotationSection: some View {
    let label = ChannelSettingsHelper.localizedCapabilityLabel(
      key: capabilities.credentialLabel, fallback: "新的平台凭据")
    let actionTitle = ChannelSettingsHelper.localizedCapabilityLabel(
      key: capabilities.credentialAction, fallback: "核验并轮换凭据")
    return VStack(alignment: .leading, spacing: 8) {
      sectionCaption("凭据核验与轮换")
      CinematicPanel(padding: 14) {
        VStack(alignment: .leading, spacing: 12) {
          VStack(alignment: .leading, spacing: 6) {
            Text(label)
              .font(.footnote.weight(.medium))
              .foregroundStyle(.secondary)
            SecureField("输入待核验的新凭据或密钥", text: $newCredentialSecret)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(.body)
              .padding(.horizontal, 12)
              .padding(.vertical, 10)
              .background(
                NativeTheme.chipFill,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
              )
          }
          Text("留空保留现有凭据；提交后服务端会核验新凭据是否仍属于同一平台账号，不丢失原授权记录。")
            .font(.caption)
            .foregroundStyle(.secondary)
          Button {
            Task { await rotateCredential() }
          } label: {
            HStack(spacing: 6) {
              if isRotatingCredential {
                ProgressView().controlSize(.small).tint(.white)
              } else {
                Image(systemName: "key.radiowaves.forward")
              }
              Text(actionTitle)
                .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(appearance.accentColor, in: RoundedRectangle(cornerRadius: 12))
          }
          .buttonStyle(.plain)
          .disabled(
            isRotatingCredential
              || newCredentialSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          )
        }
      }
    }
  }

  private var clawBotLoginSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionCaption("微信扫码登录管理")
      CinematicPanel(padding: 14) {
        VStack(spacing: 14) {
          HStack(spacing: 10) {
            Circle()
              .fill(clawBotConnected ? NativeTheme.success : NativeTheme.warning)
              .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
              Text(clawBotConnected ? "已连接微信客服账号" : "未连接，请扫码登录")
                .font(.subheadline.weight(.semibold))
              if let accountID = clawBotAccountID, !accountID.isEmpty {
                Text("账号 ID：\(accountID)")
                  .font(.caption.monospaced())
                  .foregroundStyle(.secondary)
              } else if let status = clawBotQRStatus, !status.isEmpty {
                Text("状态：\(status)")
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            }
            Spacer()
            if clawBotLoading {
              ProgressView().controlSize(.small)
            }
          }

          if !clawBotConnected && !clawBotQRSource.isEmpty {
            NativeQRCodeDisplayView(session: session, source: clawBotQRSource, size: 196)
          }

          HStack(spacing: 10) {
            Button {
              Task { await refreshClawBotQRCode() }
            } label: {
              Label("刷新二维码", systemImage: "qrcode")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(appearance.accentColor, in: RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            .disabled(clawBotActionBusy)

            if clawBotConnected {
              Button(role: .destructive) {
                Task { await logoutClawBot() }
              } label: {
                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                  .font(.footnote.weight(.semibold))
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, minHeight: 40)
                  .background(
                    NativeTheme.danger.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 11)
                  )
              }
              .buttonStyle(.plain)
              .disabled(clawBotActionBusy)
            }
          }
        }
      }
    }
  }

  private var appPushRelaySection: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionCaption("AppPush 中继实例")
      CinematicPanel(padding: 14) {
        VStack(alignment: .leading, spacing: 10) {
          Text("仅当使用自动管理中继且未手工填写中继密钥时，可轮换整个实例的推送中继凭据。")
            .font(.caption)
            .foregroundStyle(.secondary)
          Button {
            Task { await rotateAppPush() }
          } label: {
            HStack(spacing: 6) {
              if isRotatingAppPush {
                ProgressView().controlSize(.small).tint(appearance.accentColor)
              } else {
                Image(systemName: "arrow.triangle.2.circlepath")
              }
              Text("轮换 AppPush 中继实例凭据")
                .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(appearance.accentColor)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(
              appearance.accentColor.opacity(0.14),
              in: RoundedRectangle(cornerRadius: 12)
            )
          }
          .buttonStyle(.plain)
          .disabled(isRotatingAppPush || connection?.enabled != true)
        }
      }
    }
  }

  // MARK: - Tab 2: 通知管理

  private var notificationTabContent: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let conn = connection {
        if conn.requiresVerification {
          warningPanel("平台身份待核验，连接已暂停。通知配置可正常保存，核验恢复后生效。")
        } else if !conn.enabled {
          warningPanel("连接总开关已关闭。可先保存通知设置，连接启用后自动生效。")
        }
      }

      CinematicPanel(padding: 0) {
        Toggle("启用主动通知", isOn: $draftNotifyEnabled)
          .accessibilityIdentifier("native-channel-notify")
          .font(.body)
          .tint(appearance.accentColor)
          .padding(.horizontal, 16)
          .frame(minHeight: 54)
      }

      if notificationRoute?.rules != nil {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            sectionCaption("投递规则（\(draftNotifyRules.count) 条）")
            Spacer()
            Button {
              showsNewNotificationRule = true
            } label: {
              Label("添加规则", systemImage: "plus.circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(appearance.accentColor)
            }
            .buttonStyle(.plain)
          }

          if draftNotifyRules.isEmpty {
            CinematicPanel(padding: 16) {
              Text("暂无投递规则，点击右上角「添加规则」配置接收对象与消息类型。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
            }
          } else {
            ForEach(draftNotifyRules) { rule in
              notificationRuleRow(rule)
            }
          }
        }
      } else {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            sectionCaption("消息类型")
            Spacer()
            Button(
              draftNotifyMessageTypes.isSuperset(of: visibleMessageTypes)
                ? "清空" : "全选"
            ) {
              if draftNotifyMessageTypes.isSuperset(of: visibleMessageTypes) {
                draftNotifyMessageTypes.subtract(visibleMessageTypes)
              } else {
                draftNotifyMessageTypes.formUnion(visibleMessageTypes)
              }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(appearance.accentColor)
          }

          CinematicPanel(padding: 14) {
            let cols = [GridItem(.adaptive(minimum: 92), spacing: 8)]
            LazyVGrid(columns: cols, spacing: 8) {
              ForEach(visibleMessageTypes, id: \.self) { scene in
                let active = draftNotifyMessageTypes.contains(scene)
                Button {
                  if active {
                    draftNotifyMessageTypes.remove(scene)
                  } else {
                    draftNotifyMessageTypes.insert(scene)
                  }
                } label: {
                  Text(scene)
                    .font(.footnote.weight(active ? .semibold : .regular))
                    .foregroundStyle(active ? appearance.accentColor : .secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .padding(.horizontal, 8)
                    .background {
                      RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? appearance.accentColor.opacity(0.15) : NativeTheme.chipFill)
                        .overlay {
                          RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                              active ? appearance.accentColor.opacity(0.6) : NativeTheme.chipBorder,
                              lineWidth: active ? 1.1 : 0.6
                            )
                        }
                    }
                }
                .buttonStyle(.plain)
              }
            }
          }
        }
      }
    }
  }

  /// 展示单条投递规则及可用操作。
  private func notificationRuleRow(_ rule: ChannelNotificationRule) -> some View {
    let kindText = ChannelSettingsHelper.targetKindLabel(rule.kind, capabilities: capabilities)
    let targetDisplay: String? = {
      guard let raw = rule.target, !raw.isEmpty else { return nil }
      if rule.kind == "account" {
        return notificationAccounts.first(where: { $0.identity == raw })?.name ?? raw
      }
      return raw
    }()
    let title =
      rule.name.isEmpty ? (targetDisplay.map { "\(kindText) · \($0)" } ?? kindText) : rule.name
    let audiencesText: String = {
      let matched = rule.matchedAudiences
      if matched.isEmpty { return "沿用全局范围" }
      return matched.map(ChannelSettingsHelper.audienceLabel).joined(separator: "、")
    }()
    return Button {
      editingNotificationRule = rule
    } label: {
      CinematicPanel(padding: 13) {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            Text(title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
            Spacer()
            Text(rule.enabled ? "已启用" : "已停用")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(rule.enabled ? NativeTheme.success : .secondary)
              .padding(.horizontal, 7)
              .padding(.vertical, 2)
              .background(.primary.opacity(0.07), in: Capsule())
            Image(systemName: "chevron.right")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.secondary.opacity(0.55))
          }
          Text(
            [kindText, targetDisplay, audiencesText].compactMap { $0 }.joined(separator: " · ")
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(2)

          if let window = rule.sendTime {
            Label("时段 \(window.start) - \(window.end)", systemImage: "clock")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }

          if !rule.messageTypes.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 5) {
                ForEach(rule.messageTypes, id: \.self) { type in
                  Text(type)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(NativeTheme.brand)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(.primary.opacity(0.08), in: Capsule())
                }
              }
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .buttonStyle(.plain)
  }

  // MARK: - Tab 3: 交互管理

  private var interactionTabContent: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let conn = connection {
        if conn.requiresVerification {
          warningPanel("平台身份待核验，连接已暂停。交互策略可先保存，核验恢复后生效。")
        } else if !conn.enabled {
          warningPanel("连接总开关已关闭。可先保存交互策略，连接启用后自动生效。")
        }
      }

      CinematicPanel(padding: 0) {
        Toggle("启用机器人交互", isOn: $draftInteractEnabled)
          .font(.body)
          .tint(appearance.accentColor)
          .padding(.horizontal, 16)
          .frame(minHeight: 54)
      }

      if capabilities.interactionForm == "discord-command" {
        VStack(alignment: .leading, spacing: 8) {
          sectionCaption("Discord 命令同步")
          CinematicPanel(padding: 0) {
            VStack(alignment: .leading, spacing: 6) {
              Text("命令同步服务器 ID（Guild ID）")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
              TextField("留空按 Discord 默认全局范围注册", text: $draftCommandGuildID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
          }
        }
      }

      VStack(alignment: .leading, spacing: 10) {
        sectionCaption("首次使用接入策略")
        CinematicPanel(padding: 0) {
          Menu {
            ForEach(allowedAdmissionModes, id: \.self) { mode in
              Button {
                draftAdmission = mode
              } label: {
                if draftAdmission == mode {
                  Label(ChannelSettingsHelper.admissionModeLabel(mode), systemImage: "checkmark")
                } else {
                  Text(ChannelSettingsHelper.admissionModeLabel(mode))
                }
              }
            }
          } label: {
            HStack {
              Text("接入策略").font(.body).foregroundStyle(.primary)
              Spacer()
              Text(ChannelSettingsHelper.admissionModeLabel(draftAdmission))
                .font(.subheadline)
                .foregroundStyle(.secondary)
              Image(systemName: "chevron.up.chevron.down")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary.opacity(0.65))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }

        if draftAdmission == "open" {
          warningPanel(
            "能向机器人发消息的用户可以搜索、添加订阅和下载。启用智能助手后，还可进行公共 AI 对话。公开群成员也可能触发下载，请确认使用范围。"
          )
        }

        if draftAdmission == "manual_rules" || draftAdmission == "rules" {
          HStack {
            sectionCaption("免审 / 准入规则（\(draftAdmissionRules.count) 条）")
            Spacer()
            Button {
              showsNewAdmissionRule = true
            } label: {
              Label("添加规则", systemImage: "plus.circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(appearance.accentColor)
            }
            .buttonStyle(.plain)
          }

          if draftAdmissionRules.isEmpty {
            CinematicPanel(padding: 14) {
              Text("请至少添加一条有效的准入规则。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          } else {
            ForEach(draftAdmissionRules) { rule in
              Button {
                editingAdmissionRule = rule
              } label: {
                CinematicPanel(padding: 13) {
                  VStack(alignment: .leading, spacing: 6) {
                    HStack {
                      Text(
                        rule.name.isEmpty
                          ? "\(ChannelSettingsHelper.ruleKindLabel(rule.kind, capabilities: capabilities)) \(rule.target ?? "")"
                          : rule.name
                      )
                      .font(.subheadline.weight(.semibold))
                      .foregroundStyle(.primary)
                      Spacer()
                      Text(rule.enabled ? "已启用" : "已停用")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(rule.enabled ? NativeTheme.success : .secondary)
                    }
                    Text(
                      "\(ChannelSettingsHelper.ruleKindLabel(rule.kind, capabilities: capabilities))"
                        + (rule.target.map { " · \($0)" } ?? "")
                    )
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    Text(
                      rule.scopes.map(NativeChannelAuthorizationPage.scopeTitle).joined(
                        separator: " · ")
                    )
                    .font(.caption2)
                    .foregroundStyle(NativeTheme.brand)
                  }
                  .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
              .buttonStyle(.plain)
            }
          }
        }
      }

      VStack(alignment: .leading, spacing: 10) {
        sectionCaption("搜索命中自动下载")
        CinematicPanel(padding: 0) {
          Menu {
            ForEach(["off", "specified", "all"], id: \.self) { mode in
              Button {
                draftAutoDownload = mode
              } label: {
                if draftAutoDownload == mode {
                  Label(ChannelSettingsHelper.autoDownloadModeLabel(mode), systemImage: "checkmark")
                } else {
                  Text(ChannelSettingsHelper.autoDownloadModeLabel(mode))
                }
              }
            }
          } label: {
            HStack {
              Text("自动下载模式").font(.body).foregroundStyle(.primary)
              Spacer()
              Text(ChannelSettingsHelper.autoDownloadModeLabel(draftAutoDownload))
                .font(.subheadline)
                .foregroundStyle(.secondary)
              Image(systemName: "chevron.up.chevron.down")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary.opacity(0.65))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }

        if draftAutoDownload == "specified" {
          HStack {
            sectionCaption("自动下载匹配规则（\(draftAutoDownloadRules.count) 条）")
            Spacer()
            Button {
              showsNewDownloadRule = true
            } label: {
              Label("添加规则", systemImage: "plus.circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(appearance.accentColor)
            }
            .buttonStyle(.plain)
          }

          if draftAutoDownloadRules.isEmpty {
            CinematicPanel(padding: 14) {
              Text("指定模式下请添加至少一条匹配规则。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          } else {
            ForEach(draftAutoDownloadRules) { rule in
              Button {
                editingDownloadRule = rule
              } label: {
                CinematicPanel(padding: 13) {
                  HStack {
                    VStack(alignment: .leading, spacing: 4) {
                      Text(
                        rule.name.isEmpty
                          ? "\(ChannelSettingsHelper.ruleKindLabel(rule.kind, capabilities: capabilities)) \(rule.target ?? "")"
                          : rule.name
                      )
                      .font(.subheadline.weight(.semibold))
                      .foregroundStyle(.primary)
                      Text(
                        "\(ChannelSettingsHelper.ruleKindLabel(rule.kind, capabilities: capabilities))"
                          + (rule.target.map { " · \($0)" } ?? "")
                      )
                      .font(.caption.monospaced())
                      .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(rule.enabled ? "已启用" : "已停用")
                      .font(.caption2.weight(.medium))
                      .foregroundStyle(rule.enabled ? NativeTheme.success : .secondary)
                  }
                }
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }
  }

  /// 显示渠道配置分组标题。
  private func sectionCaption(_ text: String) -> some View {
    Text(text)
      .font(.footnote.weight(.medium))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 4)
  }

  /// 以内联面板提示可能丢失的配置。
  private func warningPanel(_ text: String) -> some View {
    CinematicPanel(padding: 12) {
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "exclamationmark.triangle.fill")
          .foregroundStyle(NativeTheme.warning)
        Text(text)
          .font(.caption)
          .foregroundStyle(.primary.opacity(0.88))
        Spacer(minLength: 0)
      }
    }
  }

  // MARK: - 网络动作与冲突刷新

  /// 核对连接修订后再开放表单字段。
  private func loadConnectionForm() async {
    connectionFormLoading = true
    connectionFormLoaded = false
    defer { connectionFormLoading = false }
    do {
      let form = try await NativeChannelSettingsAPI.fetchConnectionForm(
        connectionID: connectionID, session: session)
      guard !Task.isCancelled else { return }
      guard form.revision == connectionRevision else {
        banner = (true, "连接已变化，请重新打开核对。")
        return
      }
      editableFields = form.editableFields
      draftOriginalValues = form.values
      var textMap: [String: String] = [:]
      for (key, value) in form.values {
        switch value {
        case .string(let s): textMap[key] = s
        case .number(let n):
          textMap[key] = n.rounded() == n ? String(Int64(n)) : String(n)
        case .bool(let b): textMap[key] = b ? "true" : "false"
        default: break
        }
      }
      draftProviderValues = textMap
      connectionFormLoaded = true
    } catch is CancellationError {
      return
    } catch {
      banner = (true, "读取连接详细配置失败，请重试。")
    }
  }

  /// 按需拉取允许选择的本地账号。
  private func loadNotificationAccounts() async {
    if let accounts = try? await NativeChannelSettingsAPI.fetchNotificationAccounts(
      session: session)
    {
      notificationAccounts = accounts
    }
  }

  /// 仅提交成功的标签采用最新数据，冲突或其他标签的草稿保留原修订，避免覆盖并发修改。
  private func reloadAllAfterConflictOrMutation(
    message: String, isError: Bool, saved: NativeChannelEditorTab? = nil,
    confirmedRevision: Int? = nil
  ) async {
    do {
      let latest = try await NativeChannelSettingsAPI.fetchSettings(session: session)
      guard let conn = latest.connections.first(where: { $0.id == connectionID }),
        conn.identityNamespace == connection?.identityNamespace
      else {
        onSnapshotMutated("连接已发生变化，请重新打开。", false)
        dismiss()
        return
      }
      if let saved {
        let readback: Int?
        switch saved {
        case .connection: readback = conn.revision
        case .notification: readback = latest.notificationRoute(for: connectionID)?.revision
        case .interaction: readback = latest.interactionPolicy(for: connectionID)?.revision
        }
        guard let confirmedRevision, readback == confirmedRevision else {
          banner = (true, "回读版本已变化，草稿已保留，请重新打开核对。")
          return
        }
      }
      snapshot = latest
      if saved == .connection {
        connectionRevision = conn.revision
        draftName = conn.name
        draftEnabled = conn.enabled
      }
      if saved == .notification, let route = latest.notificationRoute(for: connectionID) {
        notifyRevision = route.revision
        draftNotifyEnabled = route.enabled
        draftNotifyMessageTypes = Set(route.messageTypes)
        draftNotifyRules = route.rules ?? []
      }
      if saved == .interaction, let policy = latest.interactionPolicy(for: connectionID) {
        interactRevision = policy.revision
        draftInteractEnabled = policy.enabled
        draftPlatformOptions = policy.platformOptions
        if case .string(let guild) = policy.platformOptions["command_guild_id"] {
          draftCommandGuildID = guild
        } else {
          draftCommandGuildID = ""
        }
        draftAdmission = policy.admission
        draftAdmissionRules = policy.admissionRules
        draftAutoDownload = policy.autoDownload
        draftAutoDownloadRules = policy.autoDownloadRules
      }
      if saved == .connection {
        await loadConnectionForm()
        if !connectionFormLoaded { return }
      }
      banner = (isError, message)
      onSnapshotMutated(nil, false)
    } catch {
      banner = (true, isError ? message : "提交后读取失败，请重新打开核对。")
    }
  }

  /// 仅提交连接白名单字段和当前修订号。
  private func saveConnection() async {
    guard !editingLocked, connectionFormLoaded else { return }
    let trimmedName = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else { return }
    if capabilities.inboundToken,
      let tokenErr = ChannelSettingsHelper.validateInboundToken(inboundTokenInput)
    {
      banner = (true, tokenErr)
      return
    }
    isSavingConnection = true
    banner = nil
    defer { isSavingConnection = false }

    var candidateConfig: [String: JSONValue] = [:]
    let fieldSpecs = Dictionary(
      uniqueKeysWithValues: resolvedConnectionFields.map { ($0.key, $0) }
    )
    for key in editableFields {
      let raw = (draftProviderValues[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if raw.isEmpty {
        candidateConfig[key] = .string("")
      } else if fieldSpecs[key]?.isNumber == true, let num = Double(raw) {
        candidateConfig[key] = .number(num)
      } else {
        candidateConfig[key] = .string(raw)
      }
    }
    let filteredConfig = ChannelSettingsHelper.filterEditableProviderConfig(
      candidateConfig, editableFields: editableFields)
    let trimmedInbound = inboundTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
    let payload = ChannelConnectionEditPayload(
      name: trimmedName,
      enabled: draftEnabled,
      providerConfig: snapshot.canEditProviderConfig ? filteredConfig : nil,
      inboundToken: capabilities.inboundToken && !trimmedInbound.isEmpty ? trimmedInbound : nil,
      expectedRevision: connectionRevision
    )

    do {
      let res = try await NativeChannelSettingsAPI.updateConnection(
        connectionID: connectionID, payload: payload, session: session)
      if res.success {
        guard let receipt = res.data, receipt.id == connectionID,
          receipt.identityNamespace == connection?.identityNamespace,
          receipt.revision >= connectionRevision
        else {
          banner = (true, "回执与当前连接不符，草稿已保留。")
          return
        }
        inboundTokenInput = ""
        await reloadAllAfterConflictOrMutation(
          message: "连接配置已保存。", isError: false, saved: .connection,
          confirmedRevision: res.data?.revision)
      } else {
        banner = (true, res.message.isEmpty ? "保存连接配置失败。" : res.message)
      }
    } catch {
      if NativeChannelSettingsAPI.isConflict(error) {
        await reloadAllAfterConflictOrMutation(
          message: "其他页面已更新此连接，草稿已保留，请返回后重新打开核对。", isError: true)
      } else {
        banner = (true, "保存连接配置失败，请检查名称或参数后重试。")
      }
    }
  }

  /// 核验同一平台身份的凭据轮换结果。
  private func rotateCredential() async {
    let secret = newCredentialSecret.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !editingLocked, connectionFormLoaded, !secret.isEmpty else { return }
    isRotatingCredential = true
    banner = nil
    defer { isRotatingCredential = false }
    let payload = ChannelCredentialRotationPayload(
      secret: secret, expectedRevision: connectionRevision)
    do {
      let res = try await NativeChannelSettingsAPI.rotateCredential(
        connectionID: connectionID, payload: payload, session: session)
      newCredentialSecret = ""
      if res.success || res.data?.requiresVerification == true {
        guard let receipt = res.data, receipt.id == connectionID,
          receipt.identityNamespace == connection?.identityNamespace,
          receipt.revision >= connectionRevision
        else {
          banner = (true, "回执与当前连接不符，草稿已保留。")
          return
        }
      }
      if res.success {
        await reloadAllAfterConflictOrMutation(
          message: "凭据核验通过并已完成轮换。", isError: false, saved: .connection,
          confirmedRevision: res.data?.revision)
      } else if res.data?.requiresVerification == true {
        let msg =
          res.message.isEmpty ? "平台身份待核验，连接已暂停。已刷新设置，请核对后重新核验。" : res.message
        await reloadAllAfterConflictOrMutation(
          message: msg, isError: true, saved: .connection, confirmedRevision: res.data?.revision)
      } else {
        banner = (true, res.message.isEmpty ? "凭据核验失败，请检查密钥是否正确。" : res.message)
      }
    } catch {
      if NativeChannelSettingsAPI.isConflict(error) {
        await reloadAllAfterConflictOrMutation(
          message: "连接版本已变化，草稿已保留，请返回后重新打开核对。", isError: true)
      } else {
        banner = (true, "凭据轮换失败，请稍后重试。")
      }
    }
  }

  /// 为当前连接轮换推送凭据。
  private func rotateAppPush() async {
    guard let name = connection?.name, !name.isEmpty else { return }
    isRotatingAppPush = true
    banner = nil
    defer { isRotatingAppPush = false }
    do {
      let res = try await NativeChannelSettingsAPI.rotateAppPushInstance(
        sourceName: name, session: session)
      if res.success {
        banner = (false, res.message.isEmpty ? "AppPush 中继实例凭据已轮换。" : res.message)
      } else {
        banner = (true, res.message.isEmpty ? "轮换 AppPush 中继实例失败。" : res.message)
      }
    } catch {
      banner = (true, "轮换 AppPush 中继实例失败，请稍后重试。")
    }
  }

  /// 读取删除连接涉及的引用。
  private func prepareDeleteConnection() async {
    isLoadingDeleteRefs = true
    defer { isLoadingDeleteRefs = false }
    pendingDeleteRefs = try? await NativeChannelSettingsAPI.fetchReferences(
      connectionID: connectionID, session: session)
    showsDeleteConfirm = true
  }

  /// 提交已确认的连接和规则版本。
  private func performDeleteConnection() async {
    isDeletingConnection = true
    defer { isDeletingConnection = false }
    let payload = ChannelConnectionDeletePayload(
      expectedRevision: connectionRevision,
      notificationRevision: notificationRoute?.revision,
      interactionRevision: interactionPolicy?.revision
    )
    do {
      let res = try await NativeChannelSettingsAPI.deleteConnection(
        connectionID: connectionID, payload: payload, session: session)
      if res.success {
        onSnapshotMutated("已移除渠道连接「\(connection?.name ?? connectionID)」。", true)
        dismiss()
      } else {
        banner = (true, res.message.isEmpty ? "移除连接失败。" : res.message)
      }
    } catch {
      if NativeChannelSettingsAPI.isConflict(error) {
        await reloadAllAfterConflictOrMutation(
          message: "连接配置已在别处变更，已重新读取，请再次确认后再移除。", isError: true)
      } else {
        banner = (true, "移除连接失败，请稍后重试。")
      }
    }
  }

  /// 保存投递规则，不改变其他标签的编辑。
  private func saveNotificationRoute() async {
    guard !editingLocked, notifyRevision > 0, let route = notificationRoute,
      route.identityNamespace == connection?.identityNamespace
    else { return }
    if notificationRoute?.rules != nil {
      for rule in draftNotifyRules {
        if let err = rule.validationError(
          allowedKinds: notificationTargetKinds, capabilities: capabilities)
        {
          banner = (true, err)
          return
        }
      }
    }
    isSavingNotification = true
    banner = nil
    defer { isSavingNotification = false }

    let payload: ChannelNotificationRouteEditPayload
    if notificationRoute?.rules != nil {
      payload = ChannelNotificationRouteEditPayload(
        enabled: draftNotifyEnabled,
        rules: draftNotifyRules.map { $0.normalizedForSubmit() },
        expectedRevision: notifyRevision
      )
    } else {
      let orderedTypes = ChannelSettingsHelper.selectedTypes(draftNotifyMessageTypes)
      payload = ChannelNotificationRouteEditPayload(
        enabled: draftNotifyEnabled,
        messageTypes: orderedTypes,
        expectedRevision: notifyRevision
      )
    }

    do {
      let res = try await NativeChannelSettingsAPI.updateNotificationRoute(
        connectionID: connectionID, payload: payload, session: session)
      if res.success {
        guard let receipt = res.data, receipt.connectionId == connectionID,
          receipt.identityNamespace == connection?.identityNamespace,
          receipt.revision >= notifyRevision
        else {
          banner = (true, "回执与当前连接不符，草稿已保留。")
          return
        }
        await reloadAllAfterConflictOrMutation(
          message: "通知管理配置已保存。", isError: false, saved: .notification,
          confirmedRevision: res.data?.revision)
      } else {
        banner = (true, res.message.isEmpty ? "保存通知管理配置失败。" : res.message)
      }
    } catch {
      if NativeChannelSettingsAPI.isConflict(error) {
        await reloadAllAfterConflictOrMutation(
          message: "其他页面已更新通知路由，草稿已保留，请返回后重新打开核对。", isError: true)
      } else {
        banner = (true, "保存通知管理配置失败，请检查规则后重试。")
      }
    }
  }

  /// 清空已配置规则前要求确认。
  private func attemptSaveInteraction() {
    let admissionClearsRules =
      (draftAdmission == "manual" || draftAdmission == "open") && !draftAdmissionRules.isEmpty
    let downloadClearsRules =
      draftAutoDownload != "specified" && !draftAutoDownloadRules.isEmpty
    let clearCount =
      (admissionClearsRules ? draftAdmissionRules.count : 0)
      + (downloadClearsRules ? draftAutoDownloadRules.count : 0)
    if clearCount > 0 {
      pendingClearedRulesCount = clearCount
      showsClearRulesConfirm = true
    } else {
      Task { await saveInteractionPolicy(confirmedClearRules: false) }
    }
  }

  /// 只提交当前模式支持的交互配置。
  private func saveInteractionPolicy(confirmedClearRules: Bool) async {
    guard !editingLocked, interactRevision > 0, let policy = interactionPolicy,
      policy.identityNamespace == connection?.identityNamespace
    else { return }
    let effectiveAdmissionRules =
      (draftAdmission == "manual_rules" || draftAdmission == "rules") ? draftAdmissionRules : []
    let effectiveDownloadRules =
      draftAutoDownload == "specified" ? draftAutoDownloadRules : []

    guard
      confirmedClearRules
        || (effectiveAdmissionRules.count == draftAdmissionRules.count
          && effectiveDownloadRules.count == draftAutoDownloadRules.count)
    else { return }
    for rule in effectiveAdmissionRules {
      if let err = rule.validationError {
        banner = (true, err)
        return
      }
    }
    for rule in effectiveDownloadRules {
      if let err = rule.validationError {
        banner = (true, err)
        return
      }
    }

    isSavingInteraction = true
    banner = nil
    defer { isSavingInteraction = false }

    var nextOptions = draftPlatformOptions
    if capabilities.interactionForm == "discord-command" {
      let trimmedGuild = draftCommandGuildID.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmedGuild.isEmpty {
        nextOptions.removeValue(forKey: "command_guild_id")
      } else {
        nextOptions["command_guild_id"] = .string(trimmedGuild)
      }
    }

    let payload = ChannelInteractionPolicyEditPayload(
      enabled: draftInteractEnabled,
      platformOptions: capabilities.interactionForm == "discord-command" ? nextOptions : nil,
      admission: draftAdmission,
      admissionRules: effectiveAdmissionRules,
      autoDownload: draftAutoDownload,
      autoDownloadRules: effectiveDownloadRules,
      expectedRevision: interactRevision
    )

    do {
      let res = try await NativeChannelSettingsAPI.updateInteractionPolicy(
        connectionID: connectionID, payload: payload, session: session)
      if res.success {
        guard let receipt = res.data, receipt.connectionId == connectionID,
          receipt.identityNamespace == connection?.identityNamespace,
          receipt.revision >= interactRevision
        else {
          banner = (true, "回执与当前连接不符，草稿已保留。")
          return
        }
        await reloadAllAfterConflictOrMutation(
          message: "交互管理配置已保存。", isError: false, saved: .interaction,
          confirmedRevision: res.data?.revision)
      } else {
        banner = (true, res.message.isEmpty ? "保存交互管理配置失败。" : res.message)
      }
    } catch {
      if NativeChannelSettingsAPI.isConflict(error) {
        await reloadAllAfterConflictOrMutation(
          message: "其他页面已更新交互策略，草稿已保留，请返回后重新打开核对。", isError: true)
      } else {
        banner = (true, "保存交互管理配置失败，请检查规则后重试。")
      }
    }
  }

  // MARK: - WechatClawBot 登录状态与轮询

  private struct ClawBotStatusData: Decodable, Sendable {
    let connected: Bool?
    let accountId: String?
    let qrcode: String?
    let qrcodeUrl: String?
    let qrcodeStatus: String?

    private enum CodingKeys: String, CodingKey {
      case connected, qrcode
      case accountId = "account_id"
      case qrcodeUrl = "qrcode_url"
      case qrcodeStatus = "qrcode_status"
    }
  }

  /// 同步二维码与登录状态。
  private func applyClawBotStatus(_ data: ClawBotStatusData) {
    clawBotConnected = data.connected ?? false
    clawBotAccountID = data.accountId
    clawBotQRStatus = data.qrcodeStatus
    let direct = data.qrcodeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !direct.isEmpty {
      clawBotQRSource = direct
    } else if let code = data.qrcode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty
    {
      let encoded =
        code.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? code
      clawBotQRSource = "https://liteapp.weixin.qq.com/q/7GiQu1?qrcode=\(encoded)&bot_type=3"
    } else {
      clawBotQRSource = ""
    }
  }

  /// 轮询当前连接的机器人状态。
  private func pollClawBotStatusLoop() async {
    await fetchClawBotStatus(autoGenerate: true)
    while !Task.isCancelled && !clawBotConnected {
      do {
        try await Task.sleep(nanoseconds: 3_000_000_000)
        try Task.checkCancellation()
        await fetchClawBotStatus(autoGenerate: false)
      } catch {
        return
      }
    }
  }

  /// 读取扫码登录进度。
  private func fetchClawBotStatus(autoGenerate: Bool) async {
    clawBotLoading = true
    defer { clawBotLoading = false }
    var params: [String: JSONValue] = [
      "source": .string(connectionID),
      "saved_connection": .bool(true),
    ]
    if autoGenerate {
      params["auto_generate_qrcode"] = .bool(true)
    }
    if let res = try? await NativeChannelSettingsAPI.manageChannel(
      target: "WechatClawBot",
      action: "status",
      params: params,
      as: ClawBotStatusData.self,
      session: session
    ), res.success, let data = res.data {
      applyClawBotStatus(data)
    }
  }

  /// 请求新的二维码。
  private func refreshClawBotQRCode() async {
    clawBotActionBusy = true
    defer { clawBotActionBusy = false }
    let params: [String: JSONValue] = [
      "source": .string(connectionID),
      "saved_connection": .bool(true),
    ]
    do {
      let res = try await NativeChannelSettingsAPI.manageChannel(
        target: "WechatClawBot",
        action: "refresh_qrcode",
        params: params,
        as: ClawBotStatusData.self,
        session: session
      )
      if res.success, let data = res.data {
        applyClawBotStatus(data)
        clawBotPollToken = UUID()
      } else {
        banner = (true, res.message.isEmpty ? "刷新微信登录二维码失败。" : res.message)
      }
    } catch {
      banner = (true, "刷新微信登录二维码失败，请稍后重试。")
    }
  }

  /// 解除当前连接的机器人登录。
  private func logoutClawBot() async {
    clawBotActionBusy = true
    defer { clawBotActionBusy = false }
    let params: [String: JSONValue] = [
      "source": .string(connectionID),
      "saved_connection": .bool(true),
    ]
    do {
      let res = try await NativeChannelSettingsAPI.manageChannel(
        target: "WechatClawBot",
        action: "logout",
        params: params,
        as: ClawBotStatusData.self,
        session: session
      )
      if res.success {
        clawBotConnected = false
        clawBotAccountID = nil
        clawBotQRSource = ""
        banner = (false, "已退出微信客服登录。")
        clawBotPollToken = UUID()
      } else {
        banner = (true, res.message.isEmpty ? "退出登录失败。" : res.message)
      }
    } catch {
      banner = (true, "退出登录失败，请稍后重试。")
    }
  }
}

// MARK: - 3. 通知投递规则编辑器

/// 单条通知投递规则编辑弹窗（支持目标类型、账号/ID、多选消息类型、多选受众、时间窗口、回退与旧用户名兼容）。
@MainActor
private struct NativeNotificationRuleEditorSheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let initial: ChannelNotificationRule?
  let targetKinds: [String]
  let capabilities: ChannelPlatformCapabilitiesRecord
  let accounts: [ChannelNotificationAccount]
  var onDelete: (() -> Void)? = nil
  let onSave: (ChannelNotificationRule) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var name: String
  @State private var enabled: Bool
  @State private var kind: String
  @State private var target: String
  @State private var threadId: String
  @State private var selectedMessageTypes: Set<String>
  @State private var selectedAudiences: Set<String>
  @State private var useSendTime: Bool
  @State private var startTime: String
  @State private var endTime: String
  @State private var fallbackOnly: Bool
  @State private var legacyUsernamesText: String

  init(
    initial: ChannelNotificationRule?,
    targetKinds: [String],
    capabilities: ChannelPlatformCapabilitiesRecord,
    accounts: [ChannelNotificationAccount],
    onDelete: (() -> Void)? = nil,
    onSave: @escaping (ChannelNotificationRule) -> Void
  ) {
    self.initial = initial
    self.targetKinds = targetKinds
    self.capabilities = capabilities
    self.accounts = accounts
    self.onDelete = onDelete
    self.onSave = onSave

    let defaultKind = initial?.kind ?? targetKinds.first ?? "bound"
    _name = State(initialValue: initial?.name ?? "")
    _enabled = State(initialValue: initial?.enabled ?? true)
    _kind = State(initialValue: defaultKind)
    _target = State(initialValue: initial?.target ?? "")
    _threadId = State(initialValue: initial?.threadId ?? "")
    _selectedMessageTypes = State(
      initialValue: Set(initial?.messageTypes ?? ChannelSettingsHelper.allMessageTypes)
    )
    let initialAudiences: Set<String> =
      defaultKind == "all" ? ["all"] : Set(initial?.matchedAudiences ?? [])
    _selectedAudiences = State(initialValue: initialAudiences)
    _useSendTime = State(initialValue: initial?.sendTime != nil)
    _startTime = State(initialValue: initial?.sendTime?.start ?? "00:00")
    _endTime = State(initialValue: initial?.sendTime?.end ?? "23:59")
    _fallbackOnly = State(initialValue: initial?.fallbackOnly ?? false)
    _legacyUsernamesText = State(
      initialValue: (initial?.legacyUsernames ?? []).joined(separator: ", ")
    )
  }

  private var allowedAudiences: [String] {
    ChannelSettingsHelper.allowedAudiences(for: kind)
  }

  private var builtDraft: ChannelNotificationRule {
    let orderedTypes = ChannelSettingsHelper.allMessageTypes.filter {
      selectedMessageTypes.contains($0)
    }
    let orderedAudiences = allowedAudiences.filter { selectedAudiences.contains($0) }
    let usernames =
      legacyUsernamesText
      .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" })
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    return ChannelNotificationRule(
      localID: initial?.localID ?? UUID(),
      name: name,
      sendTime: useSendTime ? ChannelNotificationSendTime(start: startTime, end: endTime) : nil,
      messageTypes: orderedTypes,
      enabled: enabled,
      audience: orderedAudiences.count == 1 ? orderedAudiences[0] : "any",
      audiences: orderedAudiences,
      kind: kind,
      target: target,
      threadId: threadId,
      fallbackOnly: fallbackOnly,
      legacyUsernames: usernames,
      ownerIdentity: initial?.ownerIdentity
    ).normalizedForSubmit()
  }

  private var validationError: String? {
    builtDraft.validationError(allowedKinds: targetKinds, capabilities: capabilities)
  }

  /// 隐藏精简版不提供的通知场景，保留旧规则中未编辑的选项。
  private var visibleMessageTypes: [String] {
    ChannelSettingsHelper.allMessageTypes.filter { !policyStore.policy.isLite || $0 != "智能体" }
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let validationError {
              CinematicPanel(padding: 12) {
                Label(validationError, systemImage: "exclamationmark.triangle.fill")
                  .font(.caption)
                  .foregroundStyle(NativeTheme.warning)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                HStack {
                  Text("规则名称").font(.body)
                  TextField("例如：管理员告警", text: $name)
                    .multilineTextAlignment(.trailing)
                    .font(.body)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                CinematicFormDivider()
                Toggle("启用规则", isOn: $enabled)
                  .font(.body)
                  .tint(appearance.accentColor)
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)
              }
            }

            // 接收对象
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                Menu {
                  ForEach(targetKinds, id: \.self) { item in
                    Button {
                      kind = item
                      reconcileAudiences(for: item)
                    } label: {
                      let title = ChannelSettingsHelper.targetKindLabel(
                        item, capabilities: capabilities)
                      if kind == item {
                        Label(title, systemImage: "checkmark")
                      } else {
                        Text(title)
                      }
                    }
                  }
                } label: {
                  HStack {
                    Text("接收对象").font(.body).foregroundStyle(.primary)
                    Spacer()
                    Text(ChannelSettingsHelper.targetKindLabel(kind, capabilities: capabilities))
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                      .font(.caption.weight(.medium))
                      .foregroundStyle(.secondary.opacity(0.65))
                  }
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if kind == "account" && capabilities.accountTargets && !accounts.isEmpty {
                  CinematicFormDivider()
                  Menu {
                    ForEach(accounts) { account in
                      Button {
                        target = account.identity
                      } label: {
                        if target == account.identity {
                          Label(account.name, systemImage: "checkmark")
                        } else {
                          Text(account.name)
                        }
                      }
                    }
                  } label: {
                    HStack {
                      Text("目标账号").font(.body).foregroundStyle(.primary)
                      Spacer()
                      Text(
                        accounts.first(where: { $0.identity == target })?.name
                          ?? (target.isEmpty ? "请选择账号" : target)
                      )
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                      Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary.opacity(0.65))
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                } else if ["account", "user", "conversation", "webhook"].contains(kind) {
                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text(kind == "webhook" ? "Webhook 地址（可选）" : "接收对象 ID")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    TextField("输入目标 ID 或地址", text: $target)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .font(.body.monospaced())
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                }

                if kind == "conversation" && capabilities.threadId {
                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text("话题 / 线程 ID（可选）")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    TextField("Topic / Thread ID", text: $threadId)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .font(.body.monospaced())
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                }
              }
            }

            // 消息类型
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text("消息类型")
                  .font(.footnote.weight(.medium))
                  .foregroundStyle(.secondary)
                Spacer()
                Button(
                  selectedMessageTypes.isSuperset(of: visibleMessageTypes)
                    ? "清空" : "全选"
                ) {
                  if selectedMessageTypes.isSuperset(of: visibleMessageTypes) {
                    selectedMessageTypes.subtract(visibleMessageTypes)
                  } else {
                    selectedMessageTypes.formUnion(visibleMessageTypes)
                  }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(appearance.accentColor)
              }
              .padding(.horizontal, 4)

              CinematicPanel(padding: 12) {
                let cols = [GridItem(.adaptive(minimum: 88), spacing: 8)]
                LazyVGrid(columns: cols, spacing: 8) {
                  ForEach(visibleMessageTypes, id: \.self) { type in
                    let active = selectedMessageTypes.contains(type)
                    Button {
                      if active {
                        selectedMessageTypes.remove(type)
                      } else {
                        selectedMessageTypes.insert(type)
                      }
                    } label: {
                      Text(type)
                        .font(.caption.weight(active ? .semibold : .regular))
                        .foregroundStyle(active ? appearance.accentColor : .secondary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                          RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                              active ? appearance.accentColor.opacity(0.15) : NativeTheme.chipFill)
                        }
                    }
                    .buttonStyle(.plain)
                  }
                }
              }
            }

            // 通知范围（受众）
            VStack(alignment: .leading, spacing: 8) {
              Text("通知范围（不勾选时沿用全局范围）")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  ForEach(Array(allowedAudiences.enumerated()), id: \.element) { idx, scope in
                    if idx > 0 { CinematicFormDivider() }
                    Toggle(
                      ChannelSettingsHelper.audienceLabel(scope),
                      isOn: Binding(
                        get: { selectedAudiences.contains(scope) },
                        set: { checked in
                          if kind == "all" {
                            selectedAudiences = ["all"]
                          } else if checked {
                            selectedAudiences.insert(scope)
                          } else {
                            selectedAudiences.remove(scope)
                          }
                        }
                      )
                    )
                    .font(.subheadline)
                    .tint(appearance.accentColor)
                    .disabled(kind == "all")
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                  }
                }
              }
            }

            // 发送时段与高级选项
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                Toggle("限定通知发送时间", isOn: $useSendTime)
                  .font(.body)
                  .tint(appearance.accentColor)
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)
                if useSendTime {
                  CinematicFormDivider()
                  HStack(spacing: 12) {
                    Text("开始时间 (HH:MM)").font(.subheadline)
                    TextField("00:00", text: $startTime)
                      .multilineTextAlignment(.trailing)
                      .font(.subheadline.monospaced())
                      .keyboardType(.numbersAndPunctuation)
                  }
                  .padding(.horizontal, 16)
                  .frame(minHeight: 48)
                  CinematicFormDivider()
                  HStack(spacing: 12) {
                    Text("结束时间 (HH:MM)").font(.subheadline)
                    TextField("23:59", text: $endTime)
                      .multilineTextAlignment(.trailing)
                      .font(.subheadline.monospaced())
                      .keyboardType(.numbersAndPunctuation)
                  }
                  .padding(.horizontal, 16)
                  .frame(minHeight: 48)
                }
                CinematicFormDivider()
                Toggle("仅在消息无已绑定地址时生效", isOn: $fallbackOnly)
                  .font(.subheadline)
                  .tint(appearance.accentColor)
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)
                if capabilities.legacyUsernames {
                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text("兼容旧用户名过滤（逗号分隔）")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    TextField("可选，多个用户名用逗号分隔", text: $legacyUsernamesText)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .font(.subheadline)
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                }
              }
            }

            if let onDelete {
              Button(role: .destructive) {
                onDelete()
                dismiss()
              } label: {
                Label("删除该规则", systemImage: "trash")
                  .font(.body.weight(.semibold))
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, minHeight: 48)
                  .background(
                    NativeTheme.danger.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                  )
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle(initial == nil ? "新增投递规则" : "编辑投递规则")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("应用") {
            onSave(builtDraft)
            dismiss()
          }
          .fontWeight(.semibold)
          .tint(.primary)
          .disabled(validationError != nil)
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 保留与投递目标匹配的受众。
  private func reconcileAudiences(for nextKind: String) {
    if nextKind == "all" {
      selectedAudiences = ["all"]
    } else {
      let valid = Set(ChannelSettingsHelper.allowedAudiences(for: nextKind))
      selectedAudiences = selectedAudiences.intersection(valid)
    }
  }
}

// MARK: - 4. 准入规则与自动下载规则编辑器

/// 首次使用准入规则编辑弹窗（匹配条件 + 目标 ID + 权限范围）。
@MainActor
private struct NativeAdmissionRuleEditorSheet: View {
  let initial: ChannelAdmissionRule?
  let ruleKinds: [String]
  let capabilities: ChannelPlatformCapabilitiesRecord
  let resourceSearchEnabled: Bool
  var onDelete: (() -> Void)? = nil
  let onSave: (ChannelAdmissionRule) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var name: String
  @State private var kind: String
  @State private var target: String
  @State private var enabled: Bool
  @State private var scopes: Set<String>

  init(
    initial: ChannelAdmissionRule?,
    ruleKinds: [String],
    capabilities: ChannelPlatformCapabilitiesRecord,
    resourceSearchEnabled: Bool,
    onDelete: (() -> Void)? = nil,
    onSave: @escaping (ChannelAdmissionRule) -> Void
  ) {
    self.initial = initial
    self.ruleKinds = ruleKinds
    self.capabilities = capabilities
    self.resourceSearchEnabled = resourceSearchEnabled
    self.onDelete = onDelete
    self.onSave = onSave
    _name = State(initialValue: initial?.name ?? "")
    _kind = State(initialValue: initial?.kind ?? ruleKinds.first ?? "user")
    _target = State(initialValue: initial?.target ?? "")
    _enabled = State(initialValue: initial?.enabled ?? true)
    let defaultScopes =
      resourceSearchEnabled
      ? ["search", "subscribe", "download"]
      : ["subscribe", "download"]
    _scopes = State(initialValue: Set(initial?.scopes ?? defaultScopes))
  }

  private var visibleScopes: [String] {
    resourceSearchEnabled
      ? ChannelSettingsHelper.allInteractionScopes
      : ChannelSettingsHelper.allInteractionScopes.filter { $0 != "search" }
  }

  private var builtRule: ChannelAdmissionRule {
    let orderedScopes = ChannelSettingsHelper.allInteractionScopes.filter { scopes.contains($0) }
    return ChannelAdmissionRule(
      localID: initial?.localID ?? UUID(),
      name: name,
      kind: kind,
      target: kind == "private" ? nil : target,
      enabled: enabled,
      scopes: orderedScopes
    )
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let err = builtRule.validationError {
              CinematicPanel(padding: 12) {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                  .font(.caption)
                  .foregroundStyle(NativeTheme.warning)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                HStack {
                  Text("规则名称").font(.body)
                  TextField("可选备注", text: $name)
                    .multilineTextAlignment(.trailing)
                    .font(.body)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                CinematicFormDivider()
                Menu {
                  ForEach(ruleKinds, id: \.self) { item in
                    Button {
                      kind = item
                    } label: {
                      let title = ChannelSettingsHelper.ruleKindLabel(
                        item, capabilities: capabilities)
                      if kind == item {
                        Label(title, systemImage: "checkmark")
                      } else {
                        Text(title)
                      }
                    }
                  }
                } label: {
                  HStack {
                    Text("匹配条件").font(.body).foregroundStyle(.primary)
                    Spacer()
                    Text(ChannelSettingsHelper.ruleKindLabel(kind, capabilities: capabilities))
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                      .font(.caption.weight(.medium))
                      .foregroundStyle(.secondary.opacity(0.65))
                  }
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if kind != "private" {
                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text(kind == "user" ? "平台用户 ID" : "群组或频道 ID")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    TextField("输入平台原始 ID", text: $target)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .font(.body.monospaced())
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                }

                CinematicFormDivider()
                Toggle("启用规则", isOn: $enabled)
                  .font(.body)
                  .tint(appearance.accentColor)
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)
              }
            }

            VStack(alignment: .leading, spacing: 8) {
              Text("允许的操作权限（至少选 1 项）")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  ForEach(Array(visibleScopes.enumerated()), id: \.element) { idx, scope in
                    if idx > 0 { CinematicFormDivider() }
                    Toggle(
                      NativeChannelAuthorizationPage.scopeTitle(scope),
                      isOn: Binding(
                        get: { scopes.contains(scope) },
                        set: { checked in
                          if checked {
                            scopes.insert(scope)
                          } else {
                            scopes.remove(scope)
                          }
                        }
                      )
                    )
                    .font(.subheadline)
                    .tint(appearance.accentColor)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                  }
                }
              }
            }

            if let onDelete {
              Button(role: .destructive) {
                onDelete()
                dismiss()
              } label: {
                Label("删除该规则", systemImage: "trash")
                  .font(.body.weight(.semibold))
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, minHeight: 48)
                  .background(
                    NativeTheme.danger.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                  )
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle(initial == nil ? "新增准入规则" : "编辑准入规则")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("应用") {
            onSave(builtRule)
            dismiss()
          }
          .fontWeight(.semibold)
          .tint(.primary)
          .disabled(builtRule.validationError != nil)
        }
      }
    }
    .nativeGlassSheet()
  }
}

/// 自动下载匹配规则编辑弹窗。
@MainActor
private struct NativeAutoDownloadRuleEditorSheet: View {
  let initial: ChannelInteractionMatch?
  let ruleKinds: [String]
  let capabilities: ChannelPlatformCapabilitiesRecord
  var onDelete: (() -> Void)? = nil
  let onSave: (ChannelInteractionMatch) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var name: String
  @State private var kind: String
  @State private var target: String
  @State private var enabled: Bool

  init(
    initial: ChannelInteractionMatch?,
    ruleKinds: [String],
    capabilities: ChannelPlatformCapabilitiesRecord,
    onDelete: (() -> Void)? = nil,
    onSave: @escaping (ChannelInteractionMatch) -> Void
  ) {
    self.initial = initial
    self.ruleKinds = ruleKinds
    self.capabilities = capabilities
    self.onDelete = onDelete
    self.onSave = onSave
    _name = State(initialValue: initial?.name ?? "")
    _kind = State(initialValue: initial?.kind ?? ruleKinds.first ?? "user")
    _target = State(initialValue: initial?.target ?? "")
    _enabled = State(initialValue: initial?.enabled ?? true)
  }

  private var builtRule: ChannelInteractionMatch {
    ChannelInteractionMatch(
      localID: initial?.localID ?? UUID(),
      name: name,
      kind: kind,
      target: kind == "private" ? nil : target,
      enabled: enabled
    )
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let err = builtRule.validationError {
              CinematicPanel(padding: 12) {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                  .font(.caption)
                  .foregroundStyle(NativeTheme.warning)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                HStack {
                  Text("规则名称").font(.body)
                  TextField("可选备注", text: $name)
                    .multilineTextAlignment(.trailing)
                    .font(.body)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                CinematicFormDivider()
                Menu {
                  ForEach(ruleKinds, id: \.self) { item in
                    Button {
                      kind = item
                    } label: {
                      let title = ChannelSettingsHelper.ruleKindLabel(
                        item, capabilities: capabilities)
                      if kind == item {
                        Label(title, systemImage: "checkmark")
                      } else {
                        Text(title)
                      }
                    }
                  }
                } label: {
                  HStack {
                    Text("匹配条件").font(.body).foregroundStyle(.primary)
                    Spacer()
                    Text(ChannelSettingsHelper.ruleKindLabel(kind, capabilities: capabilities))
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                      .font(.caption.weight(.medium))
                      .foregroundStyle(.secondary.opacity(0.65))
                  }
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if kind != "private" {
                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text(kind == "user" ? "平台用户 ID" : "群组或频道 ID")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    TextField("输入平台原始 ID", text: $target)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .font(.body.monospaced())
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                }

                CinematicFormDivider()
                Toggle("启用规则", isOn: $enabled)
                  .font(.body)
                  .tint(appearance.accentColor)
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)
              }
            }

            if let onDelete {
              Button(role: .destructive) {
                onDelete()
                dismiss()
              } label: {
                Label("删除该规则", systemImage: "trash")
                  .font(.body.weight(.semibold))
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, minHeight: 48)
                  .background(
                    NativeTheme.danger.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                  )
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle(initial == nil ? "新增自动下载规则" : "编辑自动下载规则")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("应用") {
            onSave(builtRule)
            dismiss()
          }
          .fontWeight(.semibold)
          .tint(.primary)
          .disabled(builtRule.validationError != nil)
        }
      }
    }
    .nativeGlassSheet()
  }
}

// MARK: - 5. 全局通知设置弹窗（NotificationSwitchs + NotificationSendTime）

/// 全局通知设置弹窗：配置 9 类消息的通知范围与缺失操作用户回退策略，以及全局通知发送时段。
@MainActor
struct NativeGlobalNotificationSettingsSheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @State private var baseline: NoticeSettings?
  @State private var confirmDiscard = false

  private var changed: Bool {
    guard let baseline else { return false }
    return switches != baseline.switches || schedule != baseline.time
  }

  let session: NativeSession
  let onSaved: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var switches: [GlobalNotificationSwitchRecord] =
    GlobalNotificationSwitchRecord.defaults
  @State private var schedule = NoticeSchedule()
  @State private var isLoading = true
  @State private var isSaving = false
  @State private var feedback: (isError: Bool, text: String)?

  private static let actionOptions: [(value: String, label: String)] = [
    ("all", "所有用户"),
    ("admin", "仅管理员"),
    ("user", "仅操作用户"),
    ("user,admin", "操作用户与管理员"),
  ]

  private static let missingUserOptions: [(value: String, label: String)] = [
    ("admin", "回退通知管理员"),
    ("skip", "跳过不发送"),
  ]

  private var timeValid: Bool {
    schedule.valid
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            if let feedback {
              CinematicPanel(padding: 12) {
                HStack(spacing: 8) {
                  Image(
                    systemName: feedback.isError
                      ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                  )
                  .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
                  Text(feedback.text).font(.footnote)
                  Spacer(minLength: 0)
                }
              }
            }

            if isLoading {
              NativeCardListSkeletonView(count: 4, style: .formPanel)
            } else if baseline == nil {
              Button("重试") { Task { await loadAll() } }
                .accessibilityIdentifier("global-notice-retry")
            } else {
              VStack(alignment: .leading, spacing: 8) {
                Text("全局通知发送时间（系统时区）")
                  .font(.footnote.weight(.medium))
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 4)
                ForEach(schedule.windows.indices, id: \.self) { index in
                  timePanel(index)
                }
                Button("添加时段") {
                  schedule.windows.append(.init(start: "08:00", end: "18:00"))
                }.accessibilityIdentifier("global-notice-add")
                if !timeValid {
                  Text("请填写有效的 HH:MM 24 小时制时间（如 08:00 至 23:00）。")
                    .font(.caption)
                    .foregroundStyle(NativeTheme.danger)
                    .padding(.horizontal, 4)
                }
              }

              VStack(alignment: .leading, spacing: 8) {
                Text("消息类型全局通知范围")
                  .font(.footnote.weight(.medium))
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 4)
                CinematicPanel(padding: 0) {
                  VStack(spacing: 0) {
                    ForEach(
                      switches.indices.filter {
                        (!policyStore.policy.isLite || switches[$0].type != "智能体")
                          && (policyStore.isResourceSearchEnabled || switches[$0].type != "站点")
                      }, id: \.self
                    ) { idx in
                      if idx > 0 { CinematicFormDivider() }
                      VStack(alignment: .leading, spacing: 8) {
                        HStack {
                          Text(switches[idx].type)
                            .font(.body.weight(.medium))
                          Spacer()
                          Menu {
                            ForEach(Self.actionOptions, id: \.value) { opt in
                              Button {
                                switches[idx].action = opt.value
                              } label: {
                                if normalizedScope(switches[idx].action) == opt.value {
                                  Label(opt.label, systemImage: "checkmark")
                                } else {
                                  Text(opt.label)
                                }
                              }
                            }
                          } label: {
                            HStack(spacing: 4) {
                              Text(actionLabel(switches[idx].action))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                              Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.secondary.opacity(0.65))
                            }
                          }
                          .buttonStyle(.plain)
                          .accessibilityIdentifier("global-notice-scope-\(idx)")
                        }

                        if switches[idx].includesPersonalScope {
                          HStack {
                            Text("无操作用户时")
                              .font(.caption)
                              .foregroundStyle(.secondary)
                            Spacer()
                            Menu {
                              ForEach(Self.missingUserOptions, id: \.value) { opt in
                                Button {
                                  switches[idx].missingUser = opt.value
                                } label: {
                                  if switches[idx].missingUser == opt.value {
                                    Label(opt.label, systemImage: "checkmark")
                                  } else {
                                    Text(opt.label)
                                  }
                                }
                              }
                            } label: {
                              HStack(spacing: 4) {
                                Text(
                                  switches[idx].missingUser == "skip"
                                    ? "跳过不发送" : "回退通知管理员"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                Image(systemName: "chevron.up.chevron.down")
                                  .font(.caption2)
                                  .foregroundStyle(.secondary.opacity(0.65))
                              }
                            }
                            .buttonStyle(.plain)
                          }
                        }
                      }
                      .padding(.horizontal, 16)
                      .padding(.vertical, 12)
                    }
                  }
                }
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
        .disabled(isSaving)
      }
      .navigationTitle("全局通知设置")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭") { if changed { confirmDiscard = true } else { dismiss() } }
            .tint(.primary)
            .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await saveAll() }
          } label: {
            if isSaving {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text("保存").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(isLoading || isSaving || !timeValid || !changed)
          .accessibilityIdentifier("global-notice-save")
        }
      }
      .interactiveDismissDisabled(isSaving || changed)
      .alert("放弃当前修改？", isPresented: $confirmDiscard) {
        Button("取消", role: .cancel) {}
        Button("放弃", role: .destructive) { dismiss() }
      }
      .task { await loadAll() }
    }
    .nativeGlassSheet()
  }

  /// 时段沿用输入行样式，移除单项不会影响其他窗口。
  private func timePanel(_ index: Int) -> some View {
    CinematicPanel(padding: 0) {
      VStack(spacing: 0) {
        ForEach([true, false], id: \.self) { start in
          let key = start ? "start" : "end"
          let suffix = index == 0 ? "" : "-\(index)"
          if !start { CinematicFormDivider() }
          HStack {
            Text(start ? "开始时间" : "结束时间").font(.body)
            Spacer()
            TextField(start ? "00:00" : "23:59", text: clockBinding(index, start: start))
              .accessibilityIdentifier("global-notice-\(key)\(suffix)")
              .multilineTextAlignment(.trailing)
              .font(.body.monospaced())
              .keyboardType(.numbersAndPunctuation)
              .frame(width: 112)
          }.padding(.horizontal, 16).frame(minHeight: 52)
        }
        if schedule.windows.count > 1 {
          CinematicFormDivider()
          Button("移除时段", role: .destructive) {
            if schedule.windows.indices.contains(index) { schedule.windows.remove(at: index) }
          }.frame(minHeight: 44).accessibilityIdentifier("global-notice-remove-\(index)")
        }
      }
    }
  }

  /// 输入法在移除行后仍可能访问此前的绑定。
  private func clockBinding(_ index: Int, start: Bool) -> Binding<String> {
    Binding(
      get: {
        guard schedule.windows.indices.contains(index) else { return "" }
        return start ? schedule.windows[index].start : schedule.windows[index].end
      },
      set: { value in
        guard schedule.windows.indices.contains(index) else { return }
        if start {
          schedule.windows[index].start = value
        } else {
          schedule.windows[index].end = value
        }
      })
  }

  /// 旧版允许相反顺序的双选值，展示为同一选项，未编辑时保留原值。
  private func normalizedScope(_ value: String) -> String {
    value == "admin,user" ? "user,admin" : value
  }

  /// 未知范围仍显示原值供核对。
  private func actionLabel(_ value: String) -> String {
    if value == "none" { return "不通知（旧配置）" }
    return Self.actionOptions.first(where: { $0.value == normalizedScope(value) })?.label ?? value
  }

  /// 两项配置完整读取后再开放编辑，失败时只提供重试。
  private func loadAll() async {
    isLoading = true
    feedback = nil
    defer { isLoading = false }
    do {
      let latest = try await GlobalNoticeService(session: session).load()
      baseline = latest
      switches = latest.switches
      schedule = latest.time
    } catch is CancellationError {
      return
    } catch {
      feedback = (true, "读取全局通知设置失败，请稍后重试。")
    }
  }

  /// 每项独立回读确认，部分成功时保留输入，再次保存只提交未确认项。
  private func saveAll() async {
    guard let original = baseline, timeValid, changed, !isSaving, !isLoading else { return }
    isSaving = true
    feedback = nil
    defer { isSaving = false }
    do {
      let draft = try NoticeSettings(
        switches: switches, time: schedule)
      try await GlobalNoticeService(session: session).save(base: original, draft: draft) {
        baseline = $0
      }
      onSaved("全局通知设置已保存。")
      dismiss()
    } catch {
      if baseline != original {
        feedback = (true, "通知范围已保存，发送时段未确认，请核对后重试。")
      } else if case NoticeFailure.stale = error {
        feedback = (true, "远端设置已变化，草稿已保留，请重新打开核对。")
      } else {
        feedback = (true, "保存未确认，草稿已保留，请核对后重试。")
      }
    }
  }
}
