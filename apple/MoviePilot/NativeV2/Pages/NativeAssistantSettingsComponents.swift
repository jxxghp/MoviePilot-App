import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 智能助手与 LLM 提供商管理 API 辅助封装。
enum NativeLlmManageAPI {
  private static let adminRequirement = PermissionRequirement(category: .admin)

  /// 调用 `POST /api/v1/llm/manage`，透传 `target` / `action` / `params`。
  static func manage<Payload: Decodable & Sendable>(
    target: String,
    action: String,
    params: [String: JSONValue] = [:],
    as type: Payload.Type = Payload.self,
    session: NativeSession
  ) async throws -> LlmManageEnvelope<Payload> {
    let requestBody: [String: JSONValue] = [
      "target": .string(target),
      "action": .string(action),
      "params": .object(params),
    ]
    let body = try JSONEncoder().encode(requestBody)
    let endpoint = try APIEndpoint(
      path: ["llm", "manage"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      endpoint,
      as: LlmManageEnvelope<Payload>.self,
      requiring: adminRequirement
    ).value
  }

  /// 查询全部 LLM 提供商目录与当前授权状态。
  static func listProviders(session: NativeSession) async throws -> [LlmProviderInfo] {
    let envelope = try await manage(
      target: "",
      action: "list_providers",
      as: [LlmProviderInfo].self,
      session: session
    )
    guard envelope.success else {
      throw NativeAssistantAPIError(message: envelope.message ?? "读取模型供应商失败")
    }
    return envelope.data ?? []
  }

  /// 按当前草稿查询指定供应商的可用模型目录。
  static func listModels(
    providerId: String,
    draft: [String: String],
    forceRefresh: Bool,
    session: NativeSession
  ) async throws -> LlmModelCatalogData {
    var params: [String: JSONValue] = [
      "force_refresh": .bool(forceRefresh),
      "use_proxy": .bool(draft["LLM_USE_PROXY"] == "true"),
    ]
    for (key, paramKey) in [
      ("LLM_API_KEY", "api_key"),
      ("LLM_BASE_URL", "base_url"),
      ("LLM_BASE_URL_PRESET", "base_url_preset"),
      ("LLM_USER_AGENT", "user_agent"),
    ] {
      let trimmed = (draft[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { params[paramKey] = .string(trimmed) }
    }
    let envelope = try await manage(
      target: providerId,
      action: "list_models",
      params: params,
      as: LlmModelCatalogData.self,
      session: session
    )
    guard envelope.success, let data = envelope.data else {
      throw NativeAssistantAPIError(message: envelope.message ?? "获取模型列表失败")
    }
    return data
  }

  /// 启动指定供应商的交互式授权会话（浏览器 OAuth 或设备码）。
  static func startAuth(
    providerId: String,
    methodId: String,
    session: NativeSession
  ) async throws -> LlmProviderAuthSession {
    let envelope = try await manage(
      target: providerId,
      action: "start_auth",
      params: ["method": .string(methodId)],
      as: LlmProviderAuthSession.self,
      session: session
    )
    guard envelope.success, let data = envelope.data else {
      throw NativeAssistantAPIError(message: envelope.message ?? "发起授权失败")
    }
    return data
  }

  /// 查询或轮询授权会话进度；浏览器 OAuth 使用只读 `auth_status`。
  static func checkAuth(
    providerId: String,
    authSession: LlmProviderAuthSession,
    session: NativeSession
  ) async throws -> LlmProviderAuthSession {
    let envelope = try await manage(
      target: providerId,
      action: authSession.pollActionName,
      params: ["session_id": .string(authSession.sessionId)],
      as: LlmProviderAuthSession.self,
      session: session
    )
    guard envelope.success, let data = envelope.data else {
      throw NativeAssistantAPIError(message: envelope.message ?? "检查授权状态失败")
    }
    return authSession.merging(data)
  }

  /// 断开指定供应商的已保存 OAuth 授权。
  static func disconnect(providerId: String, session: NativeSession) async throws {
    let envelope = try await manage(
      target: providerId,
      action: "disconnect",
      as: JSONValue.self,
      session: session
    )
    guard envelope.success else {
      throw NativeAssistantAPIError(message: envelope.message ?? "断开授权失败")
    }
  }

  /// 使用当前配置快照执行一次最小 LLM 可用性测试。
  static func testConnection(
    snapshot: LlmSettingsSnapshot,
    session: NativeSession
  ) async throws -> LlmTestResult? {
    let envelope = try await manage(
      target: snapshot.provider,
      action: "test",
      params: snapshot.testParams(),
      as: LlmTestResult.self,
      session: session
    )
    guard envelope.success else {
      throw NativeAssistantAPIError(message: envelope.message ?? "LLM 调用测试失败")
    }
    return envelope.data
  }

  /// 读取已配置的外部 MCP 服务器列表。
  static func fetchMcpServers(session: NativeSession) async throws -> [AgentMcpServerConfig] {
    let endpoint = try APIEndpoint(
      path: ["message", "agent", "mcp", "servers"],
      responseContract: .payload
    )
    let envelope = try await session.request(
      endpoint,
      as: LlmManageEnvelope<AgentMcpServerListData>.self,
      requiring: adminRequirement
    ).value
    guard envelope.success else {
      throw NativeAssistantAPIError(message: envelope.message ?? "读取 MCP 服务器失败")
    }
    return envelope.data?.servers ?? []
  }

  /// 保存外部 MCP 服务器列表。
  static func saveMcpServers(
    _ servers: [AgentMcpServerConfig],
    session: NativeSession
  ) async throws {
    let body = try JSONEncoder().encode(["servers": servers])
    let endpoint = try APIEndpoint(
      path: ["message", "agent", "mcp", "servers"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    let envelope = try await session.request(
      endpoint,
      as: LlmManageEnvelope<JSONValue>.self,
      requiring: adminRequirement
    ).value
    guard envelope.success else {
      throw NativeAssistantAPIError(message: envelope.message ?? "MCP 配置保存失败")
    }
  }

  /// 测试单个 MCP 服务器连接并返回发现的工具清单。
  static func testMcpServer(
    _ server: AgentMcpServerConfig,
    session: NativeSession
  ) async throws -> AgentMcpTestResult {
    let body = try JSONEncoder().encode(["server": server])
    let endpoint = try APIEndpoint(
      path: ["message", "agent", "mcp", "servers", "test"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    let envelope = try await session.request(
      endpoint,
      as: LlmManageEnvelope<AgentMcpTestResult>.self,
      requiring: adminRequirement
    ).value
    guard envelope.success else {
      throw NativeAssistantAPIError(message: envelope.message ?? "MCP 连接测试失败")
    }
    return envelope.data ?? AgentMcpTestResult()
  }
}

/// 面向用户展示的服务端管理错误。
struct NativeAssistantAPIError: LocalizedError, Sendable {
  let message: String
  var errorDescription: String? { message }
}

/// LLM 提供商交互授权弹窗（支持浏览器 OAuth 与设备码轮询）。
@MainActor
struct NativeLlmProviderAuthSheet: View {
  let session: NativeSession
  let providerName: String
  let providerId: String
  @State var authSession: LlmProviderAuthSession
  let onFinished: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var polling = false
  @State private var openFailed = false
  @State private var pollTask: Task<Void, Never>?
  @State private var statusError: String?

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if let instructions = authSession.instructions, !instructions.isEmpty {
              CinematicPanel(padding: 14) {
                Label(instructions, systemImage: "info.circle")
                  .font(.subheadline)
                  .foregroundStyle(.primary)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            if openFailed {
              CinematicPanel(padding: 14) {
                Label("无法自动打开授权页面，请手动点击下方按钮重试。", systemImage: "exclamationmark.triangle")
                  .font(.subheadline)
                  .foregroundStyle(.orange)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            if let code = authSession.userCode, !code.isEmpty {
              CinematicPanel(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                  Text("设备码")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                  HStack {
                    Text(code)
                      .font(.title2.bold().monospaced())
                      .textSelection(.enabled)
                    Spacer()
                    Button {
                      UIPasteboard.general.string = code
                    } label: {
                      Label("复制", systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                  }
                }
              }
            }
            if let msg = statusError ?? authSession.message, !msg.isEmpty {
              CinematicPanel(padding: 14) {
                Label(
                  msg,
                  systemImage: authSession.status == "authorized"
                    ? "checkmark.circle.fill"
                    : (authSession.status == "failed" || statusError != nil
                      ? "xmark.octagon.fill" : "clock")
                )
                .font(.subheadline)
                .foregroundStyle(
                  authSession.status == "authorized"
                    ? NativeTheme.success
                    : (authSession.status == "failed" || statusError != nil ? .orange : .secondary)
                )
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                if authSession.targetAuthURL != nil {
                  Button {
                    openAuthPage()
                  } label: {
                    HStack {
                      Label("打开授权页面", systemImage: "arrow.up.right.square")
                      Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("native-llm-auth-open-page")
                  CinematicFormDivider()
                }
                Button {
                  Task { await checkOnce() }
                } label: {
                  HStack {
                    Label("检查授权状态", systemImage: "arrow.clockwise")
                    Spacer()
                    if polling { ProgressView().controlSize(.small) }
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 13)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(polling || authSession.status == "authorized")
                .accessibilityIdentifier("native-llm-auth-check")
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
          .frame(maxWidth: 620)
          .frame(maxWidth: .infinity)
        }
      }
      .navigationTitle("\(providerName) 授权")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("关闭") { dismiss() }
            .tint(.primary)
            .accessibilityIdentifier("native-llm-auth-close")
        }
      }
    }
    .nativeGlassSheet()
    .onAppear {
      openAuthPage()
      startAutoPolling()
    }
    .onDisappear {
      pollTask?.cancel()
      pollTask = nil
    }
  }

  /// 调用系统浏览器打开已校验的 `https://` 授权地址。
  private func openAuthPage() {
    guard let url = authSession.targetAuthURL else { return }
    openFailed = false
    openURL(url) { accepted in
      if !accepted { openFailed = true }
    }
  }

  /// 启动周期性轮询，直到授权完成、失败或弹窗关闭。
  private func startAutoPolling() {
    pollTask?.cancel()
    pollTask = Task {
      try? await Task.sleep(for: .milliseconds(1200))
      while !Task.isCancelled && authSession.status == "pending" {
        let shouldContinue = await checkOnce()
        if !shouldContinue || Task.isCancelled { break }
        let interval = max(authSession.intervalSeconds ?? 5, 1)
        try? await Task.sleep(for: .seconds(interval))
      }
    }
  }

  /// 执行一次状态检查；返回是否仍需继续轮询。
  @discardableResult
  private func checkOnce() async -> Bool {
    guard !polling else { return authSession.status == "pending" }
    polling = true
    statusError = nil
    defer { polling = false }
    do {
      let next = try await NativeLlmManageAPI.checkAuth(
        providerId: providerId,
        authSession: authSession,
        session: session
      )
      guard !Task.isCancelled else { return false }
      authSession = next
      if let status = next.status, status != "pending" {
        onFinished(status)
        if status == "authorized" {
          try? await Task.sleep(for: .milliseconds(450))
          if !Task.isCancelled { dismiss() }
        }
        return false
      }
      return true
    } catch is CancellationError {
      return false
    } catch {
      statusError = error.localizedDescription
      return false
    }
  }
}

/// 可搜索的模型选择弹窗，支持直接输入自定义模型 ID。
@MainActor
struct NativeLlmModelPickerSheet: View {
  let models: [LlmModelInfo]
  let selectedId: String
  let isLoading: Bool
  let canRefresh: Bool
  let onRefresh: () async -> Void
  let onSelect: (String, LlmModelInfo?) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var query = ""

  private var filtered: [LlmModelInfo] {
    let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !keyword.isEmpty else { return models }
    return models.filter {
      $0.id.lowercased().contains(keyword) || $0.name.lowercased().contains(keyword)
    }
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        List {
          let custom = query.trimmingCharacters(in: .whitespacesAndNewlines)
          if !custom.isEmpty && !models.contains(where: { $0.id == custom }) {
            Section {
              Button {
                onSelect(custom, nil)
                dismiss()
              } label: {
                Label("使用自定义模型：\(custom)", systemImage: "plus.circle")
              }
            }
          }
          Section(filtered.isEmpty ? "暂无可用模型" : "可选模型（\(filtered.count)）") {
            ForEach(filtered) { item in
              Button {
                onSelect(item.id, item)
                dismiss()
              } label: {
                HStack(spacing: 10) {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                      .font(.body)
                      .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                      Text(item.id)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                      if let ctx = item.contextTokensK {
                        Text("· \(ctx)K")
                          .font(.caption)
                          .foregroundStyle(.secondary)
                      }
                    }
                  }
                  Spacer()
                  if item.id == selectedId {
                    Image(systemName: "checkmark")
                      .foregroundStyle(NativeAppearanceStore.shared.accentColor)
                      .fontWeight(.semibold)
                  }
                }
              }
            }
          }
        }
        .scrollContentBackground(.hidden)
      }
      .searchable(text: $query, prompt: "搜索或输入模型 ID")
      .navigationTitle("选择模型")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("关闭") { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await onRefresh() }
          } label: {
            if isLoading {
              ProgressView().controlSize(.small)
            } else {
              Image(systemName: "arrow.clockwise")
            }
          }
          .disabled(!canRefresh || isLoading)
        }
      }
    }
    .nativeGlassSheet()
  }
}

/// 外部 MCP 服务器编辑器弹窗（对齐 Web `AgentMcpSettingsDialog.vue`）。
@MainActor
struct NativeAgentMcpSettingsSheet: View {
  let session: NativeSession
  let initialServers: [AgentMcpServerConfig]
  let onSaved: ([AgentMcpServerConfig]) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var servers: [EditableMcpServer]
  @State private var testStates: [String: McpTestFeedback] = [:]
  @State private var saving = false
  @State private var errorMessage: String?

  struct EditableMcpServer: Identifiable {
    var config: AgentMcpServerConfig
    var argsText: String
    var envText: String
    var headersText: String
    var id: String { config.id }

    init(_ server: AgentMcpServerConfig) {
      self.config = server
      self.argsText = server.args.joined(separator: "\n")
      self.envText = AgentMcpServerConfig.dictToLines(server.env)
      self.headersText = AgentMcpServerConfig.dictToLines(server.headers)
    }

    func toPayload() -> AgentMcpServerConfig {
      var copy = config
      let trimmedName = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
      copy.name = trimmedName.isEmpty ? "未命名服务器" : trimmedName
      copy.args = argsText.split(whereSeparator: \.isNewline).map {
        $0.trimmingCharacters(in: .whitespaces)
      }.filter { !$0.isEmpty }
      copy.env = AgentMcpServerConfig.linesToDict(envText)
      copy.headers = AgentMcpServerConfig.linesToDict(headersText)
      copy.timeout = max(1, copy.timeout)
      copy.command = Self.nilIfBlank(copy.command)
      copy.url = Self.nilIfBlank(copy.url)
      copy.description = Self.nilIfBlank(copy.description)
      copy.toolPrefix = Self.nilIfBlank(copy.toolPrefix)
      return copy
    }

    private static func nilIfBlank(_ value: String?) -> String? {
      let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
  }

  struct McpTestFeedback {
    var loading = false
    var success = false
    var message = ""
    var tools: [AgentMcpToolInfo] = []
  }

  init(
    session: NativeSession,
    initialServers: [AgentMcpServerConfig],
    onSaved: @escaping ([AgentMcpServerConfig]) -> Void
  ) {
    self.session = session
    self.initialServers = initialServers
    self.onSaved = onSaved
    _servers = State(initialValue: initialServers.map(EditableMcpServer.init))
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                  .font(.subheadline)
                  .foregroundStyle(.orange)
              }
            }
            HStack {
              Text("配置外部 MCP 服务器，并测试提供给智能助手的工具。")
                .font(.footnote)
                .foregroundStyle(.secondary)
              Spacer()
              Button {
                servers.append(EditableMcpServer(AgentMcpServerConfig()))
              } label: {
                Label("添加服务器", systemImage: "plus")
                  .font(.subheadline.weight(.medium))
              }
              .buttonStyle(.borderedProminent)
              .controlSize(.small)
            }
            if servers.isEmpty {
              CinematicPanel(padding: 18) {
                Text("尚未配置 MCP 服务器。")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, alignment: .center)
              }
            } else {
              ForEach($servers) { $entry in
                serverCard($entry)
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
          .frame(maxWidth: 720)
          .frame(maxWidth: .infinity)
        }
      }
      .navigationTitle("外部 MCP 工具")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await save() }
          } label: {
            if saving { ProgressView().controlSize(.small) } else { Text("保存").fontWeight(.semibold) }
          }
          .disabled(saving)
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 单个 MCP 服务器配置卡片。
  private func serverCard(_ entry: Binding<EditableMcpServer>) -> some View {
    let serverId = entry.wrappedValue.id
    let testState = testStates[serverId]
    return CinematicPanel {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Image(
            systemName: entry.wrappedValue.config.enabled
              ? "network" : "network.slash"
          )
          .foregroundStyle(entry.wrappedValue.config.enabled ? NativeTheme.success : .secondary)
          Text(entry.wrappedValue.config.name.isEmpty ? "未命名服务器" : entry.wrappedValue.config.name)
            .font(.headline)
          Spacer()
          Text(entry.wrappedValue.config.transport.uppercased())
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }
        Divider().overlay(.primary.opacity(0.08))
        fieldRow("服务器名称", text: entry.config.name, placeholder: "新的 MCP 服务器")
        Menu {
          ForEach([("stdio", "stdio"), ("sse", "SSE"), ("http", "HTTP")], id: \.0) { value, label in
            Button(label) { entry.wrappedValue.config.transport = value }
          }
        } label: {
          HStack {
            Text("传输协议")
            Spacer()
            Text(entry.wrappedValue.config.transport.uppercased()).foregroundStyle(.secondary)
            Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
          }
        }
        .buttonStyle(.plain)
        Toggle("启用服务器", isOn: entry.config.enabled)
          .tint(NativeAppearanceStore.shared.accentColor)
        Toggle("仅管理员可调用", isOn: entry.config.requireAdmin)
          .tint(NativeAppearanceStore.shared.accentColor)
        HStack {
          Text("超时时间（秒）")
          Spacer()
          TextField(
            "30",
            text: Binding(
              get: { String(entry.wrappedValue.config.timeout) },
              set: { entry.wrappedValue.config.timeout = max(1, Int($0) ?? 30) }
            )
          )
          .keyboardType(.numberPad)
          .multilineTextAlignment(.trailing)
          .frame(width: 80)
        }
        fieldRow(
          "工具名前缀",
          text: Binding(
            get: { entry.wrappedValue.config.toolPrefix ?? "" },
            set: { entry.wrappedValue.config.toolPrefix = $0 }
          ),
          placeholder: "可选"
        )
        fieldRow(
          "说明",
          text: Binding(
            get: { entry.wrappedValue.config.description ?? "" },
            set: { entry.wrappedValue.config.description = $0 }
          ),
          placeholder: "可选"
        )
        if entry.wrappedValue.config.transport == "stdio" {
          fieldRow(
            "启动命令",
            text: Binding(
              get: { entry.wrappedValue.config.command ?? "" },
              set: { entry.wrappedValue.config.command = $0 }
            ),
            placeholder: "npx"
          )
          multilineRow("启动参数（每行一个）", text: entry.argsText)
          multilineRow("环境变量（KEY=VALUE）", text: entry.envText)
        } else {
          fieldRow(
            "服务地址",
            text: Binding(
              get: { entry.wrappedValue.config.url ?? "" },
              set: { entry.wrappedValue.config.url = $0 }
            ),
            placeholder: "http://127.0.0.1:3001/api/v1/mcp"
          )
          multilineRow("请求头（KEY=VALUE）", text: entry.headersText)
        }
        if let testState, !testState.message.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            Label(
              testState.message,
              systemImage: testState.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
            )
            .font(.caption)
            .foregroundStyle(testState.success ? NativeTheme.success : .orange)
            if !testState.tools.isEmpty {
              Text("工具：" + testState.tools.map(\.agentToolName).joined(separator: "、"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
          }
        }
        HStack {
          Button {
            Task { await test(entry.wrappedValue) }
          } label: {
            if testState?.loading == true {
              ProgressView().controlSize(.small)
            } else {
              Label("测试连接", systemImage: "bolt.horizontal")
            }
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .disabled(testState?.loading == true)
          Spacer()
          Button(role: .destructive) {
            servers.removeAll { $0.id == serverId }
            testStates.removeValue(forKey: serverId)
          } label: {
            Label("删除", systemImage: "trash")
          }
          .buttonStyle(.borderless)
          .controlSize(.small)
        }
      }
    }
  }

  private func fieldRow(_ label: String, text: Binding<String>, placeholder: String) -> some View {
    HStack(spacing: 10) {
      Text(label).layoutPriority(1)
      TextField(placeholder, text: text)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .multilineTextAlignment(.trailing)
        .font(.subheadline)
    }
  }

  private func multilineRow(_ label: String, text: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      TextField("", text: text, axis: .vertical)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .font(.footnote.monospaced())
        .lineLimit(2...5)
    }
  }

  private func test(_ entry: EditableMcpServer) async {
    let payload = entry.toPayload()
    testStates[payload.id] = McpTestFeedback(loading: true)
    do {
      let result = try await NativeLlmManageAPI.testMcpServer(payload, session: session)
      testStates[payload.id] = McpTestFeedback(
        loading: false,
        success: true,
        message: result.message?.isEmpty == false ? result.message! : "连接成功，发现 \(result.tools.count) 个工具",
        tools: result.tools
      )
    } catch {
      testStates[payload.id] = McpTestFeedback(
        loading: false,
        success: false,
        message: error.localizedDescription
      )
    }
  }

  private func save() async {
    saving = true
    errorMessage = nil
    defer { saving = false }
    do {
      let payloads = servers.map { $0.toPayload() }
      try await NativeLlmManageAPI.saveMcpServers(payloads, session: session)
      onSaved(payloads)
      dismiss()
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
