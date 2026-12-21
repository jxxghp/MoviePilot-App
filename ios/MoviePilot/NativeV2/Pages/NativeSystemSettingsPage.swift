import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生高级系统设置页：对应原 Web 核心与高级系统参数（网络代理、元数据域名、性能缓存与更新日志），支持单次增量保存至 `POST /api/v1/system/env`；智能助手与模型音频配置统一收口于「智能助手」设置页。
@MainActor
struct NativeSystemSettingsPage: View {
  let session: NativeSession

  /// 高级设置沿用系统环境表单。
  var body: some View {
    NativeSystemEnvSettingsView(session: session, scope: .advanced)
  }
}

/// 原生智能助手设置页：整合客户端悬浮智能助手开关与服务端智能助手、模型及音频配置。
@MainActor
struct NativeAssistantSettingsPage: View {
  let session: NativeSession

  /// 悬浮入口与服务器参数共用一个设置页。
  var body: some View {
    NativeSystemEnvSettingsView(session: session, scope: .assistant)
  }
}

/// 系统环境设置页作用域：区分高级系统设置与智能助手设置。
private enum NativeSystemSettingsScope: Equatable {
  case advanced
  case assistant

  /// 收口到「智能助手」设置页的服务端配置分组。
  static let assistantGroups: Set<String> = ["智能助手", "模型与音频"]

  /// 设置页标题与设置首页入口保持一致。
  var navigationTitle: String {
    switch self {
    case .advanced: "高级系统设置"
    case .assistant: "智能助手"
    }
  }

  /// 为两个入口保留独立的辅助功能标识。
  var scrollAccessibilityID: String {
    switch self {
    case .advanced: "native-system-settings-scroll"
    case .assistant: "native-assistant-settings-scroll"
    }
  }

  /// 模块开关只在高级系统设置中使用。
  var includesModulesCatalog: Bool {
    self == .advanced
  }

  /// 保存后显示当前设置页对应的反馈。
  var savedFeedbackMessage: String {
    switch self {
    case .advanced: "系统设置已保存"
    case .assistant: "智能助手设置已保存"
    }
  }

  /// 根据服务端同源表单定义划分设置页可见的分组。
  func includes(group: String) -> Bool {
    switch self {
    case .advanced: !Self.assistantGroups.contains(group)
    case .assistant: Self.assistantGroups.contains(group)
    }
  }
}

/// 共享系统环境变量编辑视图：按作用域承载高级系统设置或智能助手与模型音频设置。
@MainActor
private struct NativeSystemEnvSettingsView: View {
  let session: NativeSession
  let scope: NativeSystemSettingsScope

  @State private var loaded: SystemPolicy?
  @State private var draft: [String: String] = [:]
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var isSaving = false
  @State private var attempt = 0
  @State private var feedback: NativeSettingsFeedback?
  // 智能助手增强状态：供应商目录、模型目录、OAuth 授权、可用性测试与 MCP 服务器。
  @State private var llmProviders: [LlmProviderInfo] = []
  @State private var llmModels: [LlmModelInfo] = []
  @State private var loadingLlmProviders = false
  @State private var loadingLlmModels = false
  @State private var llmModelsError: String?
  @State private var llmModelRequestId = 0
  @State private var activeAuthSession: LlmProviderAuthSession?
  @State private var authActionBusy = false
  @State private var confirmDisconnectAuth = false
  @State private var showModelPicker = false
  @State private var testingLlm = false
  @State private var llmTestRequestId = 0
  @State private var llmTestFeedback: NativeSettingsFeedback?
  @State private var mcpServers: [AgentMcpServerConfig] = []
  @State private var loadingMcpServers = false
  @State private var showMcpSheet = false
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @AppStorage("nativeV2.showFloatingAssistant") private var showFloatingAssistant = true
  @ObservedObject private var petStore: NativeAgentPetStore

  /// 仅长文本或逗号分隔列表采用上下两行编辑，其余单行参数统一右对齐放置在行尾。
  private static let multilineFieldKeys: Set<String> = [
    "DOH_RESOLVERS",
    "DOH_DOMAINS",
    "AI_RECOMMEND_USER_PREFERENCE",
    "LLM_USER_AGENT",
    "LOG_FILE_FORMAT",
    "PLUGIN_LOCAL_REPO_PATHS",
  ]

  /// 复用当前登录会话的悬浮助手状态，开关修改即时同步到主界面。
  init(session: NativeSession, scope: NativeSystemSettingsScope) {
    self.session = session
    self.scope = scope
    _petStore = ObservedObject(wrappedValue: NativeAgentPetStore.shared(for: session))
  }

  /// 普通用户只管理本机悬浮入口。
  private var canEditServerSettings: Bool {
    session.user.isSuperuser
  }

  /// 连续渐变背景、弱化层次分组玻璃卡与原生保存按钮。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let feedback {
            feedbackBanner(feedback)
          }
          if scope == .assistant {
            floatingAssistantSection
          }
          if canEditServerSettings {
            if isLoading && loaded == nil {
              systemSettingsSkeleton
                .transition(.opacity)
            } else if loadFailed && loaded == nil {
              failureCard
            } else {
              ForEach(groups, id: \.self) { group in
                fieldSection(group)
              }
              .disabled(isSaving || isLoading)
            }
          }
        }
        .frame(maxWidth: 820)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable {
        if scope == .assistant {
          _ = await policyStore.fetchLatestPolicy()
          petStore.refresh()
        }
        if canEditServerSettings {
          await load()
        }
      }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier(scope.scrollAccessibilityID)
    }
    .navigationTitle(scope.navigationTitle)
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      if canEditServerSettings {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await save() }
          } label: {
            if isSaving {
              ProgressView().tint(.primary)
            } else {
              Text("保存").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(!hasChanges || isSaving || isLoading || loaded == nil)
          .accessibilityIdentifier("native-settings-save")
        }
      }
    }
    .task(id: attempt) {
      if scope == .assistant {
        petStore.refresh()
      }
      if canEditServerSettings {
        await load()
      } else {
        isLoading = false
      }
    }
    .sheet(
      isPresented: Binding(
        get: { activeAuthSession != nil },
        set: { if !$0 { activeAuthSession = nil } }
      )
    ) {
      if let authSession = activeAuthSession {
        NativeLlmProviderAuthSheet(
          session: session,
          providerName: selectedLlmProvider?.name ?? (draft["LLM_PROVIDER"] ?? ""),
          providerId: draft["LLM_PROVIDER"] ?? "",
          authSession: authSession
        ) { status in
          Task {
            await loadLlmProviders(preserveBaseUrl: true)
            if status == "authorized" {
              await loadLlmModels(forceRefresh: true)
              feedback = NativeSettingsFeedback(isError: false, message: "提供商授权成功")
            }
          }
        }
      }
    }
    .sheet(isPresented: $showModelPicker) {
      NativeLlmModelPickerSheet(
        models: llmModels,
        selectedId: draft["LLM_MODEL"] ?? "",
        isLoading: loadingLlmModels,
        canRefresh: canRefreshLlmModels,
        onRefresh: { await loadLlmModels(forceRefresh: true) },
        onSelect: { modelId, modelInfo in
          updateDraft("LLM_MODEL", value: modelId)
          applyModelMetadata(modelInfo)
        }
      )
    }
    .sheet(isPresented: $showMcpSheet) {
      NativeAgentMcpSettingsSheet(
        session: session,
        initialServers: mcpServers,
        onSaved: { saved in
          mcpServers = saved
          feedback = NativeSettingsFeedback(isError: false, message: "MCP 配置已保存")
        }
      )
    }
    .confirmationDialog(
      "断开当前提供商授权？",
      isPresented: $confirmDisconnectAuth,
      titleVisibility: .visible
    ) {
      Button("断开授权", role: .destructive) {
        Task { await disconnectLlmAuth() }
      }
      Button("取消", role: .cancel) {}
    }
    .onDisappear {
      llmTestRequestId += 1
      llmModelRequestId += 1
      testingLlm = false
    }
  }

  /// 当前草稿匹配的 LLM 供应商定义。
  private var selectedLlmProvider: LlmProviderInfo? {
    let target = (draft["LLM_PROVIDER"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return llmProviders.first { $0.id == target }
  }

  /// 当前草稿匹配的 LLM 模型目录项。
  private var selectedLlmModel: LlmModelInfo? {
    let target = (draft["LLM_MODEL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return llmModels.first { $0.id == target }
  }

  /// 对齐 Web：存在 OAuth 授权方式时隐藏 Base URL 与 User-Agent。
  private var showsLlmBaseUrlField: Bool {
    guard scope == .assistant, let provider = selectedLlmProvider else { return true }
    return provider.showsBaseUrlField
  }

  /// 对齐 Web：`supports_api_key == false` 时隐藏密钥输入。
  private var showsLlmApiKeyField: Bool {
    guard scope == .assistant, let provider = selectedLlmProvider else { return true }
    return provider.supportsApiKey
  }

  /// 对齐 Web：仅 OpenAI 兼容入口或要求 Responses 的服务端工具显示协议选择。
  private var showsLlmApiProtocolField: Bool {
    guard scope == .assistant else { return true }
    return LlmSettingsSnapshot.showsApiProtocolField(
      provider: selectedLlmProvider,
      selectedModel: selectedLlmModel
    )
  }

  private var supportsBuiltinWebSearch: Bool {
    selectedLlmModel?.builtinWebSearchCapability != nil
  }

  private var canRefreshLlmModels: Bool {
    LlmSettingsSnapshot.canRefreshModels(provider: selectedLlmProvider, draft: draft)
  }

  private var canTestLlm: Bool {
    let snapshot = LlmSettingsSnapshot(draft: draft)
    return snapshot.canTest(providerConnected: selectedLlmProvider?.authStatus.connected == true)
      && !isSaving && !testingLlm
  }

  /// 更新单项草稿并在配置变化时使在途的模型刷新与测试结果失效。
  private func updateDraft(_ key: String, value: String) {
    draft[key] = value
    feedback = nil
    if [
      "LLM_PROVIDER", "LLM_API_KEY", "LLM_BASE_URL", "LLM_BASE_URL_PRESET",
      "LLM_USE_PROXY", "LLM_USER_AGENT",
    ].contains(key) {
      llmModelRequestId += 1
      loadingLlmModels = false
    }
    if key.hasPrefix("LLM_") || key == "AI_AGENT_ENABLE" {
      llmTestRequestId += 1
      testingLlm = false
      llmTestFeedback = nil
    }
  }

  /// 根据当前作用域、草稿和资源开关动态决定可见项与保存范围。
  private var visibleFields: [SystemField] {
    (loaded?.fields ?? []).filter { field in
      guard scope.includes(group: field.group)
        && field.visible(in: draft, search: policyStore.isResourceSearchEnabled)
      else { return false }
      if scope == .assistant {
        if field.key == "LLM_BASE_URL_PRESET" { return false }
        if field.key == "LLM_BASE_URL" || field.key == "LLM_USER_AGENT" {
          return showsLlmBaseUrlField
        }
        if field.key == "LLM_API_KEY" { return showsLlmApiKeyField }
        if field.key == "LLM_API_PROTOCOL" { return showsLlmApiProtocolField }
        if field.key == "AI_AGENT_PET" && draft["AI_AGENT_HIDE_ENTRY"] == "true" { return false }
      }
      return true
    }
  }

  /// 动态模块排在共享表的固定分组之后。
  private var groups: [String] {
    var seen = Set<String>()
    return visibleFields.map(\.group).filter { seen.insert($0).inserted }
  }

  /// 隐藏值不会单独触发提交；`LLM_BASE_URL_PRESET` 由基础地址预设联动写入。
  private var hasChanges: Bool {
    if visibleFields.contains(where: { draft[$0.key] != loaded?.initial[$0.key] }) { return true }
    if scope == .assistant, draft["LLM_BASE_URL_PRESET"] != loaded?.initial["LLM_BASE_URL_PRESET"] {
      return true
    }
    return false
  }

  /// 客户端悬浮智能助手入口开关；仅当后端启用了 Agent 且未隐藏入口时展示，变更即时生效。
  @ViewBuilder
  private var floatingAssistantSection: some View {
    if petStore.canShowFloatingAssistant {
      VStack(alignment: .leading, spacing: 8) {
        mutedSectionHeader("悬浮入口")
        CinematicPanel {
          toggleSettingRow(
            L10n.text("悬浮智能助手"),
            isOn: Binding(
              get: { petStore.canShowFloatingAssistant && showFloatingAssistant },
              set: { next in
                guard petStore.canShowFloatingAssistant else { return }
                showFloatingAssistant = next
              }
            ),
            id: "native-settings-hub-floating-assistant"
          )
        }
      }
    } else if !canEditServerSettings {
      CinematicPanel {
        Text("服务端当前未开启悬浮智能助手入口。")
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  /// 首次读取使用与表单同宽的骨架。
  private var systemSettingsSkeleton: some View {
    let sections: [(title: String, fieldRows: Int, toggleRows: Int)] =
      scope == .assistant
      ? [
        ("智能助手", 2, 4),
        ("模型与音频", 4, 2),
      ]
      : [
        ("网络与代理", 4, 1),
        ("媒体与元数据", 3, 1),
        ("性能与订阅", 2, 2),
        ("更新与日志", 2, 2),
      ]
    return VStack(alignment: .leading, spacing: 20) {
      ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
        VStack(alignment: .leading, spacing: 8) {
          mutedSectionHeader(section.title)
          CinematicPanel {
            VStack(spacing: 14) {
              ForEach(0..<section.fieldRows, id: \.self) { idx in
                if idx > 0 { rowDivider }
                HStack {
                  NativeSkeletonBlock(width: 96, height: 15, cornerRadius: 5)
                  Spacer()
                  NativeSkeletonBlock(width: 120, height: 15, cornerRadius: 5)
                }
              }
              ForEach(0..<section.toggleRows, id: \.self) { _ in
                rowDivider
                HStack {
                  NativeSkeletonBlock(width: 136, height: 15, cornerRadius: 5)
                  Spacer()
                  NativeSkeletonBlock(width: 48, height: 28, cornerRadius: 14)
                }
              }
            }
          }
        }
      }
    }
    .nativeSkeletonShimmer()
  }

  /// 弱化后的统一设置分区标题。
  private func mutedSectionHeader(_ title: String) -> some View {
    Text(title)
      .font(.footnote.weight(.medium))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 4)
      .accessibilityAddTraits(.isHeader)
  }

  /// 弱化行内分隔线。
  private var rowDivider: some View {
    Divider().overlay(.primary.opacity(0.08))
  }

  /// 统一下拉菜单配置行（无边框，带 `.buttonStyle(.plain)` 保持高清晰文字对比度）。
  private func menuSettingRow(
    title: String,
    value: String,
    options: [(value: String, label: String)],
    selection: Binding<String>,
    id: String
  ) -> some View {
    Menu {
      ForEach(options, id: \.value) { item in
        Button {
          selection.wrappedValue = item.value
        } label: {
          if selection.wrappedValue == item.value {
            Label(item.label, systemImage: "checkmark")
          } else {
            Text(item.label)
          }
        }
      }
    } label: {
      HStack(spacing: 10) {
        Text(title)
          .font(.body)
          .foregroundStyle(.primary)
        Spacer(minLength: 8)
        Text(value)
          .font(.subheadline)
          .foregroundStyle(.secondary)
        Image(systemName: "chevron.up.chevron.down")
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary.opacity(0.65))
      }
      .frame(minHeight: 30)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  /// 统一切换开关行。
  private func toggleSettingRow(
    _ title: String,
    isOn: Binding<Bool>,
    id: String
  ) -> some View {
    Toggle(title, isOn: isOn)
      .font(.body)
      .foregroundStyle(.primary)
      .tint(NativeAppearanceStore.shared.accentColor)
      .accessibilityIdentifier(id)
  }

  /// 使用设置页既有分隔行和卡片，并在智能助手页挂载 OAuth 授权、可用性测试与 MCP 入口。
  private func fieldSection(_ group: String) -> some View {
    let rows = visibleFields.filter { $0.group == group }
    return VStack(alignment: .leading, spacing: 8) {
      mutedSectionHeader(group)
      CinematicPanel {
        VStack(spacing: 14) {
          ForEach(rows, id: \.key) { field in
            if field.key != rows.first?.key { rowDivider }
            settingRow(field)
            if scope == .assistant && field.key == "LLM_PROVIDER",
              let provider = selectedLlmProvider, !provider.oauthMethods.isEmpty
            {
              rowDivider
              providerAuthInlineCard(provider)
            }
          }
          if scope == .assistant && group == "模型与音频" && draft["AI_AGENT_ENABLE"] == "true" {
            rowDivider
            llmTestActionRow
          }
          if scope == .assistant && group == "智能助手" && draft["AI_AGENT_ENABLE"] == "true" {
            rowDivider
            mcpSummaryRow
          }
        }
      }
    }
  }

  /// 提供商 OAuth / 设备码授权区域。
  private func providerAuthInlineCard(_ provider: LlmProviderInfo) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Label("提供商授权", systemImage: "person.badge.key")
          .font(.subheadline.weight(.semibold))
        Spacer()
        if provider.authStatus.connected {
          Text(provider.authStatus.label ?? provider.name)
            .font(.caption.weight(.medium))
            .foregroundStyle(NativeTheme.success)
        } else {
          Text("未授权")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      if let desc = provider.description, !desc.isEmpty {
        Text(desc)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      if provider.authStatus.connected {
        Text("当前已连接：\(provider.authStatus.label ?? provider.name)")
          .font(.caption)
          .foregroundStyle(NativeTheme.success)
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(provider.oauthMethods) { method in
            Button {
              Task { await startLlmAuth(methodId: method.id) }
            } label: {
              if authActionBusy {
                ProgressView().controlSize(.small)
              } else {
                Text(method.label)
                  .font(.subheadline.weight(.medium))
              }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(authActionBusy)
          }
          if provider.authStatus.connected {
            Button(role: .destructive) {
              confirmDisconnectAuth = true
            } label: {
              Text("断开授权")
                .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(authActionBusy)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// LLM 可用性测试按钮与结果反馈。
  private var llmTestActionRow: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("模型可用性测试")
          .font(.body)
          .foregroundStyle(.primary)
        Spacer()
        Button {
          Task { await testLlmConnection() }
        } label: {
          if testingLlm {
            ProgressView().controlSize(.small)
          } else {
            Label("测试调用", systemImage: "bolt.horizontal")
              .font(.subheadline.weight(.medium))
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!canTestLlm)
        .accessibilityIdentifier("native-llm-test-button")
      }
      if let llmTestFeedback {
        Label(
          llmTestFeedback.message,
          systemImage: llmTestFeedback.isError
            ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .font(.caption)
        .foregroundStyle(llmTestFeedback.isError ? .orange : NativeTheme.success)
        .accessibilityIdentifier("native-llm-test-feedback")
      }
    }
  }

  /// 外部 MCP 服务器摘要与配置入口。
  private var mcpSummaryRow: some View {
    let enabledCount = mcpServers.filter(\.enabled).count
    return Button {
      showMcpSheet = true
    } label: {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text("外部 MCP 工具")
            .font(.body)
            .foregroundStyle(.primary)
          Text(
            loadingMcpServers
              ? "正在读取 MCP 配置…"
              : "已配置 \(mcpServers.count) 个服务器，启用 \(enabledCount) 个"
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName: "chevron.right")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary.opacity(0.65))
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("native-agent-mcp-entry")
  }

  /// 判断字段是否属于需要独立多行编辑区的长文本或逗号分隔列表。
  private func usesMultilineLayout(_ field: SystemField) -> Bool {
    field.kind == "list" || Self.multilineFieldKeys.contains(field.key)
  }

  /// 按字段类型返回对应的原生键盘，避免数字与小数配置弹出无关按键。
  private func keyboardType(for kind: String) -> UIKeyboardType {
    switch kind {
    case "integer": return .numberPad
    case "decimal": return .decimalPad
    default: return .default
    }
  }

  /// 旧自动化标识保持兼容。密钥使用安全输入，未知枚举展示原值，非长文本参数优先右对齐放置在行尾。
  @ViewBuilder private func settingRow(_ field: SystemField) -> some View {
    let key = field.key
    let id =
      "native-settings-"
      + ([
        "GLOBAL_IMAGE_CACHE": "image-cache", "MOVIEPILOT_AUTO_UPDATE": "auto-update-app",
        "AUTO_UPDATE_RESOURCE": "auto-update-resource",
      ][key] ?? key.lowercased().replacingOccurrences(of: "_", with: "-"))
    let value = Binding<String>(
      get: { draft[key] ?? "" },
      set: { updateDraft(key, value: $0) })
    if scope == .assistant && key == "LLM_PROVIDER" && !llmProviders.isEmpty {
      llmProviderPickerRow(field: field, id: id)
    } else if scope == .assistant && key == "LLM_BASE_URL" {
      llmBaseUrlRow(field: field, value: value, id: id)
    } else if scope == .assistant && key == "LLM_MODEL" {
      llmModelRow(field: field, value: value, id: id)
    } else if scope == .assistant && key == "LLM_API_KEY" {
      let label = selectedLlmProvider?.apiKeyLabel ?? field.title
      let hint = selectedLlmProvider?.apiKeyHint
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 12) {
          Text(label).font(.body).foregroundStyle(.primary).layoutPriority(1)
          SecureField("未设置", text: value)
            .accessibilityIdentifier(id)
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.subheadline)
            .frame(minWidth: 72, maxWidth: .infinity, alignment: .trailing)
        }
        .frame(minHeight: 30)
        if let hint, !hint.isEmpty {
          Text(hint).font(.caption2).foregroundStyle(.secondary)
        }
      }
    } else if scope == .assistant && key == "AI_AGENT_PET" {
      let options: [(value: String, label: String)] =
        [("", "内置机器人")]
        + petStore.declarations.map { (value: $0.id, label: $0.name) }
      let selectedLabel =
        options.first(where: { $0.value == value.wrappedValue })?.label
        ?? (value.wrappedValue.isEmpty ? "内置机器人" : value.wrappedValue)
      menuSettingRow(
        title: "默认助手形象",
        value: selectedLabel,
        options: options,
        selection: value,
        id: id
      )
    } else if scope == .assistant && key == "LLM_WEB_SEARCH_MODE" && !field.options.isEmpty {
      webSearchModeRow(field: field, selection: value, id: id)
    } else if field.kind == "toggle" {
      toggleSettingRow(
        field.title,
        isOn: Binding(
          get: { value.wrappedValue == "true" }, set: { value.wrappedValue = String($0) }), id: id)
    } else if !field.options.isEmpty {
      let selected = field.options.firstIndex(of: value.wrappedValue).map { field.labels[$0] }
      menuSettingRow(
        title: field.title, value: selected ?? value.wrappedValue,
        options: Array(zip(field.options, field.labels)), selection: value, id: id)
    } else if usesMultilineLayout(field) {
      VStack(alignment: .leading, spacing: 6) {
        Text(field.title)
          .font(.body)
          .foregroundStyle(.primary)
        TextField("未设置", text: value, axis: .vertical)
          .accessibilityIdentifier(id)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(.subheadline)
          .lineLimit(1...4)
      }
    } else {
      HStack(spacing: 12) {
        Text(field.title)
          .font(.body)
          .foregroundStyle(.primary)
          .layoutPriority(1)
        Group {
          if field.kind == "secret" {
            SecureField("未设置", text: value)
          } else {
            TextField("未设置", text: value)
          }
        }
        .accessibilityIdentifier(id)
        .multilineTextAlignment(.trailing)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .font(.subheadline)
        .keyboardType(keyboardType(for: field.kind))
        .frame(minWidth: 72, maxWidth: .infinity, alignment: .trailing)
      }
      .frame(minHeight: 30)
    }
  }

  /// 操作反馈提示条。
  private func feedbackBanner(_ feedback: NativeSettingsFeedback) -> some View {
    CinematicPanel(padding: 11) {
      HStack(spacing: 10) {
        Image(
          systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .foregroundStyle(feedback.isError ? .orange : NativeTheme.success)
        Text(feedback.message).font(.subheadline).foregroundStyle(.primary.opacity(0.92))
        Spacer(minLength: 0)
        Button {
          self.feedback = nil
        } label: {
          Image(systemName: "xmark").font(.caption.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.65)).frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.plain)
      }
    }
    .accessibilityIdentifier("native-settings-feedback")
  }

  /// 载入失败重试卡。
  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label("暂时无法读取系统设置", systemImage: "exclamationmark.triangle").font(.headline)
        Button("重试") { attempt += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-settings-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 模块目录只作为展示和允许编辑的依据，原始未知模块随差量保留。
  private struct ModuleCatalog: Decodable, Sendable {
    let modules: [SystemModuleOption]
  }

  /// 仅在当前管理员会话内组装基线，不缓存完整环境变量。
  private func read() async throws -> SystemPolicy {
    guard session.user.isSuperuser else { throw SystemPolicy.Failure.invalid }
    let env = try await session.request(
      APIEndpoint(path: ["system", "env"]),
      as: [String: JSONValue].self, requiring: .init(category: .admin)
    ).value
    var modules: [SystemModuleOption] = []
    if scope.includesModulesCatalog, env["MODULE_ENABLE"] != nil {
      modules = try await session.request(
        APIEndpoint(path: ["system", "module-settings"]),
        as: ModuleCatalog.self, requiring: .init(category: .admin)
      ).value.modules
    }
    return try SystemPolicy(environment: env, catalog: modules)
  }

  /// LLM 供应商下拉菜单，切换时重置默认地址/预设/协议/上下文并按需拉取模型。
  private func llmProviderPickerRow(field: SystemField, id: String) -> some View {
    let current = draft["LLM_PROVIDER"] ?? ""
    let selectedLabel =
      llmProviders.first(where: { $0.id == current })?.name
      ?? (current.isEmpty ? "未选择" : current)
    return Menu {
      ForEach(llmProviders) { item in
        Button {
          selectLlmProvider(item)
        } label: {
          let label = item.authStatus.connected ? "\(item.name) · 已连接" : item.name
          if item.id == current {
            Label(label, systemImage: "checkmark")
          } else {
            Text(label)
          }
        }
      }
    } label: {
      HStack(spacing: 10) {
        Text(field.title).font(.body).foregroundStyle(.primary)
        Spacer(minLength: 8)
        if loadingLlmProviders {
          ProgressView().controlSize(.small)
        }
        Text(selectedLabel).font(.subheadline).foregroundStyle(.secondary)
        Image(systemName: "chevron.up.chevron.down")
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary.opacity(0.65))
      }
      .frame(minHeight: 30)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  /// LLM 基础地址编辑行，支持供应商预设菜单快捷切换。
  private func llmBaseUrlRow(field: SystemField, value: Binding<String>, id: String) -> some View {
    let presets = selectedLlmProvider?.baseUrlPresets ?? []
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(field.title).font(.body).foregroundStyle(.primary).layoutPriority(1)
        Spacer(minLength: 8)
        if !presets.isEmpty {
          Menu {
            ForEach(presets) { preset in
              Button {
                updateDraft("LLM_BASE_URL_PRESET", value: preset.id)
                updateDraft("LLM_BASE_URL", value: preset.value)
              } label: {
                if draft["LLM_BASE_URL_PRESET"] == preset.id {
                  Label("\(preset.label) · \(preset.value)", systemImage: "checkmark")
                } else {
                  Text("\(preset.label) · \(preset.value)")
                }
              }
            }
          } label: {
            Label("预设", systemImage: "list.bullet")
              .font(.caption.weight(.medium))
          }
          .buttonStyle(.bordered)
          .controlSize(.mini)
        }
      }
      TextField(
        selectedLlmProvider?.defaultBaseUrl.isEmpty == false
          ? selectedLlmProvider!.defaultBaseUrl : "请输入 LLM API 基础 URL",
        text: Binding(
          get: { value.wrappedValue },
          set: { next in
            updateDraft("LLM_BASE_URL", value: next)
            let matchedId = LlmSettingsSnapshot.matchingPresetId(
              in: selectedLlmProvider, baseUrl: next)
            draft["LLM_BASE_URL_PRESET"] = matchedId
          }
        )
      )
      .accessibilityIdentifier(id)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .keyboardType(.URL)
      .font(.subheadline)
    }
  }

  /// LLM 模型编辑行，支持手动输入、刷新与打开可搜索模型选择器。
  private func llmModelRow(field: SystemField, value: Binding<String>, id: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(field.title).font(.body).foregroundStyle(.primary).layoutPriority(1)
        TextField("请输入或选择模型", text: value)
          .accessibilityIdentifier(id)
          .multilineTextAlignment(.trailing)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .font(.subheadline)
          .frame(minWidth: 72, maxWidth: .infinity, alignment: .trailing)
        Button {
          showModelPicker = true
          if llmModels.isEmpty && canRefreshLlmModels {
            Task { await loadLlmModels(forceRefresh: false) }
          }
        } label: {
          Image(systemName: "chevron.up.chevron.down")
            .font(.caption.weight(.semibold))
            .frame(minWidth: 28, minHeight: 28)
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .accessibilityIdentifier("native-llm-model-picker")
        Button {
          Task { await loadLlmModels(forceRefresh: true) }
        } label: {
          if loadingLlmModels {
            ProgressView().controlSize(.mini)
          } else {
            Image(systemName: "arrow.clockwise")
              .font(.caption.weight(.semibold))
              .frame(minWidth: 28, minHeight: 28)
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .disabled(!canRefreshLlmModels || loadingLlmModels)
        .accessibilityIdentifier("native-llm-model-refresh")
      }
      if let ctx = selectedLlmModel?.contextTokensK {
        Text("已根据模型目录自动回填最大上下文为 \(ctx)K，来源：\(selectedLlmModel?.source ?? "models.dev")")
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
      if let llmModelsError, !llmModelsError.isEmpty {
        Text(llmModelsError)
          .font(.caption2)
          .foregroundStyle(.orange)
      }
    }
  }

  /// 联网搜索模式下拉菜单，模型不支持服务端搜索时禁用 `builtin` 选项。
  private func webSearchModeRow(
    field: SystemField, selection: Binding<String>, id: String
  ) -> some View {
    let options = Array(zip(field.options, field.labels))
    let selectedLabel =
      field.options.firstIndex(of: selection.wrappedValue).map { field.labels[$0] }
      ?? selection.wrappedValue
    return Menu {
      ForEach(options, id: \.0) { optionValue, optionLabel in
        let disabled = optionValue == "builtin" && !supportsBuiltinWebSearch
        Button {
          selection.wrappedValue = optionValue
        } label: {
          if selection.wrappedValue == optionValue {
            Label(optionLabel, systemImage: "checkmark")
          } else {
            Text(disabled ? "\(optionLabel)（当前模型不支持）" : optionLabel)
          }
        }
        .disabled(disabled)
      }
    } label: {
      HStack(spacing: 10) {
        Text(field.title).font(.body).foregroundStyle(.primary)
        Spacer(minLength: 8)
        Text(selectedLabel).font(.subheadline).foregroundStyle(.secondary)
        Image(systemName: "chevron.up.chevron.down")
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary.opacity(0.65))
      }
      .frame(minHeight: 30)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  /// 选择供应商后重置默认地址、预设、密钥、上下文与协议，并在有凭据时自动拉取模型。
  private func selectLlmProvider(_ provider: LlmProviderInfo) {
    updateDraft("LLM_PROVIDER", value: provider.id)
    draft["LLM_BASE_URL"] = provider.defaultBaseUrl
    draft["LLM_BASE_URL_PRESET"] = provider.baseUrlPresets.first?.id ?? ""
    draft["LLM_API_KEY"] = ""
    draft["LLM_MODEL"] = ""
    if draft["LLM_MAX_CONTEXT_TOKENS"] != nil { draft["LLM_MAX_CONTEXT_TOKENS"] = "128" }
    if draft["LLM_API_PROTOCOL"] != nil { draft["LLM_API_PROTOCOL"] = "auto" }
    llmModels = []
    llmModelsError = nil
    if LlmSettingsSnapshot.canRefreshModels(provider: provider, draft: draft) {
      Task { await loadLlmModels(forceRefresh: false) }
    }
  }

  /// 回填模型目录返回的精确上下文窗口（K）。
  private func applyModelMetadata(_ model: LlmModelInfo?) {
    if let ctx = model?.contextTokensK, draft["LLM_MAX_CONTEXT_TOKENS"] != nil {
      draft["LLM_MAX_CONTEXT_TOKENS"] = String(ctx)
    }
  }

  /// 加载 LLM 供应商目录，并在首次加载时自动匹配基础地址预设。
  private func loadLlmProviders(preserveBaseUrl: Bool) async {
    loadingLlmProviders = true
    defer { loadingLlmProviders = false }
    do {
      let providers = try await NativeLlmManageAPI.listProviders(session: session)
      llmProviders = providers
      if let provider = selectedLlmProvider {
        let currentBaseUrl = (draft["LLM_BASE_URL"] ?? "").trimmingCharacters(
          in: .whitespacesAndNewlines)
        if !preserveBaseUrl || (currentBaseUrl.isEmpty && !provider.defaultBaseUrl.isEmpty) {
          draft["LLM_BASE_URL"] = provider.defaultBaseUrl
        }
        if (draft["LLM_BASE_URL_PRESET"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
          .isEmpty
        {
          let matched = LlmSettingsSnapshot.matchingPresetId(
            in: provider, baseUrl: draft["LLM_BASE_URL"] ?? "")
          draft["LLM_BASE_URL_PRESET"] =
            matched.isEmpty ? (provider.baseUrlPresets.first?.id ?? "") : matched
        }
      }
    } catch is CancellationError {
      return
    } catch {
      // 供应商目录不可用时保持普通表单编辑可用。
    }
  }

  /// 拉取指定供应商模型目录并丢弃过期响应。
  private func loadLlmModels(forceRefresh: Bool) async {
    guard let provider = selectedLlmProvider else { return }
    llmModelRequestId += 1
    let requestId = llmModelRequestId
    loadingLlmModels = true
    llmModelsError = nil
    defer { if requestId == llmModelRequestId { loadingLlmModels = false } }
    do {
      let payload = try await NativeLlmManageAPI.listModels(
        providerId: provider.id,
        draft: draft,
        forceRefresh: forceRefresh,
        session: session
      )
      guard requestId == llmModelRequestId else { return }
      llmModels = payload.models
      if let authStatus = payload.authStatus,
        let index = llmProviders.firstIndex(where: { $0.id == provider.id })
      {
        llmProviders[index].authStatus = authStatus
      }
      let currentModel = (draft["LLM_MODEL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if let matched = payload.models.first(where: { $0.id == currentModel }) {
        applyModelMetadata(matched)
      } else if let first = payload.models.first {
        draft["LLM_MODEL"] = first.id
        applyModelMetadata(first)
      }
    } catch is CancellationError {
      return
    } catch {
      guard requestId == llmModelRequestId else { return }
      llmModelsError = error.localizedDescription
    }
  }

  /// 发起提供商 OAuth 或设备码授权会话。
  private func startLlmAuth(methodId: String) async {
    guard let provider = selectedLlmProvider, !authActionBusy else { return }
    authActionBusy = true
    defer { authActionBusy = false }
    do {
      let sessionResult = try await NativeLlmManageAPI.startAuth(
        providerId: provider.id,
        methodId: methodId,
        session: session
      )
      activeAuthSession = sessionResult
    } catch {
      feedback = NativeSettingsFeedback(isError: true, message: error.localizedDescription)
    }
  }

  /// 断开当前提供商授权并刷新目录状态。
  private func disconnectLlmAuth() async {
    guard let provider = selectedLlmProvider, !authActionBusy else { return }
    authActionBusy = true
    defer { authActionBusy = false }
    do {
      try await NativeLlmManageAPI.disconnect(providerId: provider.id, session: session)
      await loadLlmProviders(preserveBaseUrl: true)
      feedback = NativeSettingsFeedback(isError: false, message: "已断开提供商授权")
    } catch {
      feedback = NativeSettingsFeedback(isError: true, message: error.localizedDescription)
    }
  }

  /// 使用冻结配置快照测试 LLM 连通性，忽略已过期结果。
  private func testLlmConnection() async {
    guard canTestLlm else { return }
    let snapshot = LlmSettingsSnapshot(draft: draft)
    llmTestRequestId += 1
    let requestId = llmTestRequestId
    testingLlm = true
    llmTestFeedback = nil
    defer { if requestId == llmTestRequestId { testingLlm = false } }
    do {
      let result = try await NativeLlmManageAPI.testConnection(snapshot: snapshot, session: session)
      guard requestId == llmTestRequestId, LlmSettingsSnapshot(draft: draft) == snapshot else {
        return
      }
      var detail = "LLM 调用测试成功"
      if let duration = result?.durationMs { detail += "（\(duration)ms）" }
      if let preview = result?.replyPreview?.trimmingCharacters(in: .whitespacesAndNewlines),
        !preview.isEmpty
      {
        detail += "：\(preview.prefix(40))"
      }
      llmTestFeedback = NativeSettingsFeedback(isError: false, message: detail)
    } catch is CancellationError {
      return
    } catch {
      guard requestId == llmTestRequestId, LlmSettingsSnapshot(draft: draft) == snapshot else {
        return
      }
      llmTestFeedback = NativeSettingsFeedback(isError: true, message: error.localizedDescription)
    }
  }

  /// 静默加载外部 MCP 服务器列表。
  private func loadMcpServers() async {
    loadingMcpServers = true
    defer { loadingMcpServers = false }
    do {
      mcpServers = try await NativeLlmManageAPI.fetchMcpServers(session: session)
    } catch {
      // MCP 列表失败不阻塞基础智能助手设置编辑。
    }
  }

  /// 首次加载或没有草稿时刷新，避免下拉刷新覆盖输入。
  private func load() async {
    guard !isSaving, !hasChanges else { return }
    isLoading = true
    defer { isLoading = false }
    do {
      let snapshot = try await read()
      loaded = snapshot
      draft = snapshot.initial
      loadFailed = false
      feedback = nil
      if scope == .assistant {
        async let providersTask: Void = loadLlmProviders(preserveBaseUrl: true)
        async let mcpTask: Void = loadMcpServers()
        _ = await (providersTask, mcpTask)
      }
    } catch is CancellationError { return } catch {
      loadFailed = true
      if loaded != nil { feedback = NativeSettingsFeedback(isError: true, message: "刷新设置失败") }
    }
  }

  /// 单次差量写入并回读确认，失败保留原基线和编辑内容。
  private func save() async {
    guard let loaded, hasChanges, !isSaving, !isLoading else { return }
    isSaving = true
    defer { isSaving = false }
    do {
      var saved = try await read()
      let delta = try loaded.patch(
        draft, latest: saved, search: policyStore.isResourceSearchEnabled)
      if !delta.isEmpty {
        let endpoint = try APIEndpoint(
          path: ["system", "env"], method: .post, body: JSONEncoder().encode(delta))
        try await session.perform(endpoint, requiring: .init(category: .admin))
        saved = try await read()
        guard
          try loaded.patch(draft, latest: saved, search: policyStore.isResourceSearchEnabled)
            .isEmpty
        else {
          throw SystemPolicy.Failure.invalid
        }
      }
      self.loaded = saved
      draft = saved.initial
      if scope == .assistant {
        _ = await policyStore.fetchLatestPolicy()
        petStore.refresh()
      } else {
        let images = NativeGlobalImageSettingsStore.shared
        let current = images.currentSettings(for: session)
        images.applySystemEnvUpdate(
          globalImageCache: draft["GLOBAL_IMAGE_CACHE"].flatMap(Bool.init)
            ?? current.globalImageCache,
          tmdbImageDomain: draft["TMDB_IMAGE_DOMAIN"] ?? current.tmdbImageDomain,
          bangumiProxyEnable: draft["BANGUMI_PROXY_ENABLE"].flatMap(Bool.init)
            ?? current.bangumiProxyEnable,
          for: session)
      }
      feedback = NativeSettingsFeedback(isError: false, message: scope.savedFeedbackMessage)
    } catch is CancellationError { return } catch SystemPolicy.Failure.conflict {
      feedback = NativeSettingsFeedback(isError: true, message: "设置已在其他位置修改，请重新打开核对")
    } catch {
      feedback = NativeSettingsFeedback(isError: true, message: "未能保存全部设置，请检查输入后重试")
    }
  }
}

/// 设置保存反馈载体。
private struct NativeSettingsFeedback {
  let isError: Bool
  let message: String
}

/// 服务端单类更新状态（主程序或站点资源），由服务端后台检查维护。
struct NativeSystemUpdateItem: Decodable, Sendable {
  let type: String
  let state: String
  let currentVersion: String?
  let version: String?
  let frontendVersion: String?
  let currentAuthVersion: String?
  let authVersion: String?
  let currentIndexerVersion: String?
  let indexerVersion: String?
  let releaseName: String?
  let releaseNotes: String?
  let publishedAt: String?
  let checkedAt: String?
  let downloadedBytes: Int?
  let totalBytes: Int?
  let progress: Int?
  let error: String?
  let canUpdate: Bool?
  let canInstall: Bool?

  enum CodingKeys: String, CodingKey {
    case type, state, version, progress, error
    case currentVersion = "current_version"
    case frontendVersion = "frontend_version"
    case currentAuthVersion = "current_auth_version"
    case authVersion = "auth_version"
    case currentIndexerVersion = "current_indexer_version"
    case indexerVersion = "indexer_version"
    case releaseName = "release_name"
    case releaseNotes = "release_notes"
    case publishedAt = "published_at"
    case checkedAt = "checked_at"
    case downloadedBytes = "downloaded_bytes"
    case totalBytes = "total_bytes"
    case canUpdate = "can_update"
    case canInstall = "can_install"
  }
}

/// 服务器后台更新聚合状态，App 只读取服务端状态，不自行判断版本。
struct NativeSystemUpdateStatus: Decodable, Sendable {
  let supportsBatchUpdate: Bool?
  let autoUpdate: Bool?
  let autoUpdateResource: Bool?
  let state: String
  let currentVersion: String
  let version: String?
  let frontendVersion: String?
  let releaseName: String?
  let releaseNotes: String?
  let publishedAt: String?
  let checkedAt: String?
  let downloadedBytes: Int?
  let totalBytes: Int?
  let progress: Int?
  let error: String?
  let canUpdate: Bool?
  let canInstall: Bool?
  let updates: [NativeSystemUpdateItem]?

  enum CodingKeys: String, CodingKey {
    case state, version, progress, error, updates
    case supportsBatchUpdate = "supports_batch_update"
    case autoUpdate = "auto_update"
    case autoUpdateResource = "auto_update_resource"
    case currentVersion = "current_version"
    case frontendVersion = "frontend_version"
    case releaseName = "release_name"
    case releaseNotes = "release_notes"
    case publishedAt = "published_at"
    case checkedAt = "checked_at"
    case downloadedBytes = "downloaded_bytes"
    case totalBytes = "total_bytes"
    case canUpdate = "can_update"
    case canInstall = "can_install"
  }

  /// 主程序更新项。
  var applicationUpdate: NativeSystemUpdateItem? {
    (updates ?? []).first { $0.type == "application" }
  }

  /// 站点资源更新项。
  var resourcesUpdate: NativeSystemUpdateItem? {
    (updates ?? []).first { $0.type == "resources" }
  }

  /// 规范化服务端版本号前缀：已带 `v`/`V` 时不再重复拼接，空值返回 `--`。
  static func formattedVersion(_ raw: String?) -> String {
    let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "--" }
    if trimmed.hasPrefix("v") { return trimmed }
    if trimmed.hasPrefix("V") { return "v" + trimmed.dropFirst() }
    return "v\(trimmed)"
  }

  /// 设置入口统一展示的状态摘要，完全依据服务端返回的聚合状态生成。
  var entrySummary: String {
    entrySummary(resourceSearchEnabled: true)
  }

  /// 按站点资源策略过滤后的设置入口状态摘要，避免关闭资源搜索时泄露站点资源状态。
  func entrySummary(resourceSearchEnabled: Bool, language: AppLanguage = .current) -> String {
    let plan = NativeServerUpdatePlan.resolve(
      status: self,
      resourceSearchEnabled: resourceSearchEnabled
    )
    let ver = Self.formattedVersion(plan.currentVersion)
    switch plan.state {
    case "available":
      return "\(ver) · \(L10n.text("有可用更新", language: language))"
    case "downloading":
      return "\(L10n.text("正在下载更新", language: language)) \(plan.progress)%"
    case "ready":
      if let targetVersion = plan.targetVersion, !targetVersion.isEmpty {
        return "\(L10n.text("待安装", language: language)) · \(Self.formattedVersion(targetVersion))"
      }
      return L10n.text("更新包已就绪 · 待安装", language: language)
    case "installing":
      return L10n.text("正在安装更新…", language: language)
    case "failed":
      return L10n.text("更新失败 · 点击查看", language: language)
    default:
      return "\(ver) · \(L10n.text("已是最新", language: language))"
    }
  }
}

/// 单卡片服务器更新聚合视图模型：合并主程序与站点资源状态，并在多类均有更新时走合并目标同时更新。
struct NativeServerUpdatePlan: Sendable {
  let state: String
  let currentVersion: String
  let targetVersion: String?
  let progress: Int
  let downloadedBytes: Int
  let totalBytes: Int
  let downloadSizeBytes: Int
  let downloadTarget: String?
  let installTarget: String?
  let updatesBoth: Bool
  let error: String?
  let releaseNotes: String?

  /// 根据服务端状态快照与资源搜索策略计算单卡片的统一展示与操作目标。
  static func resolve(
    status: NativeSystemUpdateStatus,
    resourceSearchEnabled: Bool
  ) -> NativeServerUpdatePlan {
    let app = status.applicationUpdate
    let resources = resourceSearchEnabled ? status.resourcesUpdate : nil
    let visibleItems: [NativeSystemUpdateItem] = [app, resources].compactMap { $0 }
    let supportsBatch = status.supportsBatchUpdate == true
    let currentVersion =
      !(app?.currentVersion ?? "").isEmpty
      ? (app?.currentVersion ?? status.currentVersion)
      : status.currentVersion

    let state: String
    if visibleItems.isEmpty {
      state = status.state
    } else if visibleItems.contains(where: { $0.state == "installing" }) {
      state = "installing"
    } else if visibleItems.contains(where: { $0.state == "downloading" }) {
      state = "downloading"
    } else if visibleItems.contains(where: { $0.state == "failed" }) {
      state = "failed"
    } else if visibleItems.contains(where: { $0.state == "available" }) {
      state = "available"
    } else if visibleItems.contains(where: { $0.state == "ready" }) {
      state = "ready"
    } else {
      state = "idle"
    }

    let needsDownload = visibleItems.filter { $0.state == "available" || $0.state == "failed" }
    let readyItems = visibleItems.filter { $0.state == "ready" }

    let downloadTarget: String?
    if visibleItems.isEmpty {
      downloadTarget = (state == "available" || state == "failed") ? "application" : nil
    } else if needsDownload.count >= 2 {
      downloadTarget = supportsBatch ? "all" : "application"
    } else {
      downloadTarget = needsDownload.first?.type
    }

    let installTarget: String?
    if visibleItems.isEmpty {
      installTarget = state == "ready" ? "application" : nil
    } else if !needsDownload.isEmpty {
      installTarget = nil
    } else if readyItems.count >= 2 {
      installTarget = supportsBatch ? "all" : "application"
    } else {
      installTarget = readyItems.first?.type
    }

    let activeCount = visibleItems.filter { $0.state != "idle" }.count
    let updatesBoth = resourceSearchEnabled && supportsBatch && activeCount >= 2

    let downloadedBytes: Int
    let totalBytes: Int
    let progress: Int
    if !resourceSearchEnabled, let app {
      downloadedBytes = app.downloadedBytes ?? status.downloadedBytes ?? 0
      totalBytes = app.totalBytes ?? status.totalBytes ?? 0
      progress = app.progress ?? status.progress ?? 0
    } else {
      downloadedBytes = status.downloadedBytes ?? 0
      totalBytes = status.totalBytes ?? 0
      progress = status.progress ?? 0
    }

    let downloadSizeBytes: Int
    if visibleItems.isEmpty {
      downloadSizeBytes = max(0, status.totalBytes ?? 0)
    } else {
      downloadSizeBytes = needsDownload.reduce(0) { $0 + max(0, $1.totalBytes ?? 0) }
    }

    let error: String?
    if !resourceSearchEnabled {
      error =
        (app?.error?.isEmpty == false ? app?.error : nil)
        ?? (visibleItems.isEmpty && status.error?.isEmpty == false ? status.error : nil)
    } else {
      error =
        visibleItems.first(where: { $0.error?.isEmpty == false })?.error
        ?? (status.error?.isEmpty == false ? status.error : nil)
    }

    let appNotes = (app?.releaseNotes ?? status.releaseNotes ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let resNotes = (resources?.releaseNotes ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let releaseNotes: String?
    if !appNotes.isEmpty && !resNotes.isEmpty {
      releaseNotes = "【主程序】\n\(appNotes)\n\n【站点资源】\n\(resNotes)"
    } else if !appNotes.isEmpty {
      releaseNotes = appNotes
    } else if !resNotes.isEmpty {
      releaseNotes = resNotes
    } else {
      releaseNotes = nil
    }

    let targetVersion: String?
    if let appVer = app?.version, !appVer.isEmpty {
      targetVersion = appVer
    } else if let topVer = status.version, !topVer.isEmpty,
      !resourceSearchEnabled || resources?.state != "ready"
    {
      targetVersion = topVer
    } else {
      targetVersion = nil
    }

    return NativeServerUpdatePlan(
      state: state,
      currentVersion: currentVersion,
      targetVersion: targetVersion,
      progress: progress,
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes,
      downloadSizeBytes: downloadSizeBytes,
      downloadTarget: downloadTarget,
      installTarget: installTarget,
      updatesBoth: updatesBoth,
      error: error,
      releaseNotes: releaseNotes
    )
  }
}

/// 服务端统一响应包装，更新动作需要保留顶层 message。
private struct NativeSystemUpdateEnvelope: Decodable, Sendable {
  let success: Bool
  let message: String?
  let data: NativeSystemUpdateStatus?
}

/// 更新接口错误，直接展示服务端返回的提示。
private enum NativeSystemUpdateError: LocalizedError {
  case failed(String)

  var errorDescription: String? {
    switch self {
    case .failed(let message):
      return message
    }
  }
}

/// 服务器更新接口：检查、下载与安装全部由服务端执行，客户端不直接访问 GitHub。
enum NativeSystemUpdateAPI {
  static func status(session: NativeSession) async throws -> NativeSystemUpdateStatus {
    try await request(
      session: session,
      path: ["system", "update", "status"],
      method: .get,
      target: nil
    )
  }

  static func check(session: NativeSession) async throws -> NativeSystemUpdateStatus {
    try await request(
      session: session,
      path: ["system", "update", "check"],
      method: .post,
      target: nil
    )
  }

  static func download(target: String, session: NativeSession) async throws
    -> NativeSystemUpdateStatus
  {
    try await request(
      session: session,
      path: ["system", "update", "download"],
      method: .post,
      target: target
    )
  }

  static func install(target: String, session: NativeSession) async throws -> String {
    let body = try JSONSerialization.data(withJSONObject: ["target": target])
    let endpoint = try APIEndpoint(
      path: ["system", "update", "install"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    let envelope = try await session.request(endpoint, as: NativeSystemUpdateEnvelope.self).value
    guard envelope.success else {
      throw NativeSystemUpdateError.failed(envelope.message ?? "安装失败")
    }
    if let message = envelope.message, !message.isEmpty {
      return message
    }
    return "已触发重启安装"
  }

  private static func request(
    session: NativeSession,
    path: [String],
    method: APIMethod,
    target: String?
  ) async throws -> NativeSystemUpdateStatus {
    let body: Data?
    if let target {
      body = try JSONSerialization.data(withJSONObject: ["target": target])
    } else if method == .post {
      body = try JSONSerialization.data(withJSONObject: [String: Any]())
    } else {
      body = nil
    }
    let endpoint = try APIEndpoint(
      path: path,
      method: method,
      body: body,
      responseContract: .payload
    )
    let envelope = try await session.request(endpoint, as: NativeSystemUpdateEnvelope.self).value
    guard envelope.success, let status = envelope.data else {
      throw NativeSystemUpdateError.failed(envelope.message ?? "服务器更新操作失败")
    }
    return status
  }
}

/// 服务器更新半屏面板：单卡片聚合展示主程序与站点资源版本，统一检测与同时更新，所有操作转交服务端。
@MainActor
struct NativeServerUpdateSheet: View {
  let session: NativeSession

  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @State private var status: NativeSystemUpdateStatus?
  @State private var isLoading = true
  @State private var errorMessage: String?
  @State private var busyLabel: String?
  @State private var toast: String?
  @State private var confirmTarget: String?
  @State private var pollTask: Task<Void, Never>?
  @State private var notesExpanded = false

  /// 复用全局流光玻璃弹窗底面与透明导航栏，与设置中心其余原生弹窗视觉一致。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if let toast {
              banner(toast, isError: false)
            }
            unifiedCard
            Text("状态来自服务端检查结果；下载与安装均由服务端执行，安装会重启服务并短暂断连。")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .padding(.horizontal, 4)
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
          .frame(maxWidth: 820)
          .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
      }
      .navigationTitle("服务器更新")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("完成") { dismiss() }
            .tint(.primary)
        }
      }
      .task { await reload(showLoading: true) }
      .onChange(of: policyStore.isResourceSearchEnabled) { enabled in
        if !enabled && (confirmTarget == "resources" || confirmTarget == "all") {
          confirmTarget = nil
        }
      }
      .onDisappear { pollTask?.cancel() }
      .alert("确认安装更新？", isPresented: installAlertBinding) {
        Button("取消", role: .cancel) { confirmTarget = nil }
        Button("重启并安装", role: .destructive) {
          if let target = confirmTarget {
            Task { await install(target) }
          }
        }
      } message: {
        Text(installConfirmMessage)
      }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  private var installAlertBinding: Binding<Bool> {
    Binding(
      get: { confirmTarget != nil },
      set: { if !$0 { confirmTarget = nil } }
    )
  }

  private var installConfirmMessage: String {
    if confirmTarget == "all" && policyStore.isResourceSearchEnabled {
      return "将重启服务并一次性安装主程序与站点资源更新，重启期间会短暂断连。"
    }
    if confirmTarget == "resources" {
      return "将重启服务并安装站点资源更新，重启期间会短暂断连。"
    }
    return "将重启服务并安装主程序更新，重启期间会短暂断连。"
  }

  /// 唯一聚合更新卡片：顶部状态、版本号、各组件明细、更新日志、进度条与统一主操作按钮。
  @ViewBuilder
  private var unifiedCard: some View {
    CinematicPanel {
      if isLoading && status == nil {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            Circle().fill(NativeTheme.success).frame(width: 8, height: 8)
            Text("MoviePilot 服务器").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
          }
          HStack(spacing: 8) {
            ProgressView()
            Text("正在读取服务端更新状态…").font(.footnote).foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else if let status {
        let plan = NativeServerUpdatePlan.resolve(
          status: status,
          resourceSearchEnabled: policyStore.isResourceSearchEnabled
        )
        let app = status.applicationUpdate
        let resources = policyStore.isResourceSearchEnabled ? status.resourcesUpdate : nil
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 8) {
            Circle().fill(stateColor(plan.state)).frame(width: 8, height: 8)
            Text("MoviePilot 服务器").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            statusBadge(plan.state)
          }

          VStack(alignment: .leading, spacing: 6) {
            Text(NativeSystemUpdateStatus.formattedVersion(plan.currentVersion))
              .font(.title2.weight(.bold))
              .monospacedDigit()
            HStack(spacing: 8) {
              Text("上次检查：\(formatTime(status.checkedAt))")
                .font(.caption)
                .foregroundStyle(.secondary)
              Spacer(minLength: 0)
              Text(status.autoUpdate == true ? "自动检查已开启" : "自动检查未开启")
                .font(.caption)
                .foregroundStyle(status.autoUpdate == true ? Color.accentColor : .secondary)
            }
          }

          Divider().opacity(0.45)

          VStack(spacing: 8) {
            let appCurrent =
              (app?.currentVersion?.isEmpty == false)
              ? app?.currentVersion : status.currentVersion
            versionRow(
              "主程序后端",
              versionText(current: appCurrent, target: app?.version),
              highlighted: hasVersionUpgrade(current: appCurrent, target: app?.version)
            )
            versionRow(
              "配套前端",
              frontendText(app),
              highlighted: !(app?.frontendVersion ?? "").isEmpty
            )
            if policyStore.isResourceSearchEnabled {
              versionRow(
                "认证资源",
                versionText(current: resources?.currentAuthVersion, target: resources?.authVersion),
                highlighted: hasVersionUpgrade(
                  current: resources?.currentAuthVersion, target: resources?.authVersion
                )
              )
              versionRow(
                "索引资源",
                versionText(
                  current: resources?.currentIndexerVersion, target: resources?.indexerVersion
                ),
                highlighted: hasVersionUpgrade(
                  current: resources?.currentIndexerVersion, target: resources?.indexerVersion
                )
              )
            }
          }

          if let notes = plan.releaseNotes, !notes.isEmpty {
            Divider().opacity(0.45)
            Button {
              notesExpanded.toggle()
            } label: {
              HStack {
                Text("更新内容").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: notesExpanded ? "chevron.up" : "chevron.down")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(.secondary)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-server-update-notes")
            if notesExpanded {
              ScrollView {
                Text(notes)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(10)
              }
              .frame(maxHeight: 200)
              .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            }
          }

          if plan.state == "downloading" {
            VStack(alignment: .leading, spacing: 6) {
              ProgressView(value: Double(plan.progress), total: 100)
              HStack {
                Text("\(byteText(plan.downloadedBytes)) / \(byteText(plan.totalBytes))")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("\(plan.progress)%")
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(Color.accentColor)
              }
            }
          }

          if let displayError = errorMessage ?? plan.error, !displayError.isEmpty {
            Text(displayError).font(.caption).foregroundStyle(NativeTheme.danger)
          }

          actionSection(plan)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else if let errorMessage {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            Circle().fill(NativeTheme.danger).frame(width: 8, height: 8)
            Text("MoviePilot 服务器").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            statusBadge("failed")
          }
          Text(errorMessage).font(.caption).foregroundStyle(NativeTheme.danger)
          Button {
            Task { await reload(showLoading: true) }
          } label: {
            Text("检测更新").frame(maxWidth: .infinity)
          }
          .buttonStyle(.bordered)
          .disabled(busyLabel != nil)
          .accessibilityIdentifier("native-server-update-check")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  /// 卡片底部唯一操作区：无更新时仅展示检测按钮；有更新时一键同时下载/安装并保留轻量重新检测。
  @ViewBuilder
  private func actionSection(_ plan: NativeServerUpdatePlan) -> some View {
    VStack(spacing: 8) {
      if plan.state == "available", let target = plan.downloadTarget {
        Button {
          Task { await download(target: target, label: downloadLabel(plan)) }
        } label: {
          Text(downloadLabel(plan)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(busyLabel != nil)
        .accessibilityIdentifier("native-server-update-action")
        secondaryRecheckButton
      } else if plan.state == "downloading" {
        Button("下载中 \(plan.progress)%") {}
          .buttonStyle(.bordered)
          .disabled(true)
          .frame(maxWidth: .infinity)
      } else if plan.state == "ready", let target = plan.installTarget {
        Button {
          confirmTarget = target
        } label: {
          Text("立即重启安装").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(busyLabel != nil)
        .accessibilityIdentifier("native-server-update-action")
        Text("重启期间服务会短暂中断，完成后自动恢复新版本。")
          .font(.caption2)
          .foregroundStyle(NativeTheme.warning)
          .frame(maxWidth: .infinity, alignment: .leading)
        secondaryRecheckButton
      } else if plan.state == "installing" {
        Button("正在安装…") {}
          .buttonStyle(.bordered)
          .disabled(true)
          .frame(maxWidth: .infinity)
      } else if plan.state == "failed", let target = plan.downloadTarget {
        Button {
          Task { await download(target: target, label: "重试下载") }
        } label: {
          Text("重试下载").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(busyLabel != nil)
        .accessibilityIdentifier("native-server-update-action")
        secondaryRecheckButton
      } else {
        Button {
          Task { await check() }
        } label: {
          Text(busyLabel == "检测更新" ? "正在检测…" : "检测更新")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(busyLabel != nil)
        .accessibilityIdentifier("native-server-update-check")
      }
    }
  }

  private var secondaryRecheckButton: some View {
    Button {
      Task { await check() }
    } label: {
      Text(busyLabel == "检测更新" ? "正在检测…" : "重新检测")
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
    }
    .buttonStyle(.plain)
    .disabled(busyLabel != nil)
    .accessibilityIdentifier("native-server-update-check")
  }

  private func statusBadge(_ state: String) -> some View {
    Text(stateLabel(state))
      .font(.caption.weight(.medium))
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(stateColor(state).opacity(0.16), in: Capsule())
      .foregroundStyle(stateColor(state))
  }

  private func versionRow(
    _ label: String, _ value: String, highlighted: Bool = false
  ) -> some View {
    HStack {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Spacer(minLength: 0)
      Text(value)
        .font(.caption.monospacedDigit().weight(highlighted ? .medium : .regular))
        .foregroundStyle(highlighted ? Color.accentColor : .primary)
    }
  }

  private func banner(_ message: String, isError: Bool) -> some View {
    HStack(spacing: 8) {
      Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
        .foregroundStyle(isError ? NativeTheme.danger : NativeTheme.success)
      Text(message).font(.caption).foregroundStyle(.primary.opacity(0.9))
      Spacer(minLength: 0)
    }
    .padding(10)
    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
  }

  private func reload(showLoading: Bool) async {
    if showLoading { isLoading = true }
    do {
      status = try await NativeSystemUpdateAPI.status(session: session)
      errorMessage = nil
    } catch is CancellationError {
      return
    } catch {
      if status == nil { errorMessage = error.localizedDescription }
    }
    isLoading = false
    startPollingIfNeeded()
  }

  private func check() async {
    await run("检测更新") { try await NativeSystemUpdateAPI.check(session: session) }
  }

  private func download(target: String, label: String) async {
    await run(label) {
      try await NativeSystemUpdateAPI.download(target: target, session: session)
    }
  }

  private func install(_ target: String) async {
    guard busyLabel == nil else { return }
    busyLabel = "安装更新"
    defer { busyLabel = nil }
    do {
      toast = try await NativeSystemUpdateAPI.install(target: target, session: session)
      errorMessage = nil
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func run(
    _ label: String,
    _ operation: @escaping () async throws -> NativeSystemUpdateStatus
  ) async {
    guard busyLabel == nil else { return }
    busyLabel = label
    defer { busyLabel = nil }
    do {
      status = try await operation()
      errorMessage = nil
      startPollingIfNeeded()
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// 下载中每 2 秒刷新一次服务端状态，结束或离开页面即停止。
  private func startPollingIfNeeded() {
    pollTask?.cancel()
    guard let status, isDownloading(status) else { return }
    pollTask = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(2))
        if Task.isCancelled { return }
        guard let next = try? await NativeSystemUpdateAPI.status(session: session) else { continue }
        self.status = next
        if !isDownloading(next) { return }
      }
    }
  }

  private func isDownloading(_ status: NativeSystemUpdateStatus) -> Bool {
    NativeServerUpdatePlan.resolve(
      status: status,
      resourceSearchEnabled: policyStore.isResourceSearchEnabled
    ).state == "downloading"
  }

  private func downloadLabel(_ plan: NativeServerUpdatePlan) -> String {
    let base = plan.updatesBoth ? "同时下载更新" : "下载更新"
    if plan.downloadSizeBytes > 0 {
      return "\(base) · \(byteText(plan.downloadSizeBytes))"
    }
    return base
  }

  private func frontendText(_ item: NativeSystemUpdateItem?) -> String {
    let frontend = item?.frontendVersion ?? ""
    return frontend.isEmpty ? "随主程序" : frontend
  }

  private func hasVersionUpgrade(current: String?, target: String?) -> Bool {
    let targetText = (target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !targetText.isEmpty else { return false }
    let currentText = (current ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return targetText != currentText
  }

  private func versionText(current: String?, target: String?) -> String {
    let currentValue = current ?? ""
    let currentText = currentValue.isEmpty ? "--" : currentValue
    let targetText = target ?? ""
    return targetText.isEmpty || targetText == currentText
      ? currentText : "\(currentText) → \(targetText)"
  }

  private func formatTime(_ raw: String?) -> String {
    guard let raw, !raw.isEmpty else { return "--" }
    return String(raw.replacingOccurrences(of: "T", with: " ").prefix(16))
  }

  private func byteText(_ bytes: Int?) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(max(0, bytes ?? 0)), countStyle: .file)
  }

  private func stateLabel(_ state: String) -> String {
    switch state {
    case "available": return "有可用更新"
    case "downloading": return "正在下载"
    case "ready": return "待安装"
    case "installing": return "正在安装"
    case "failed": return "更新失败"
    default: return "已是最新"
    }
  }

  private func stateColor(_ state: String) -> Color {
    switch state {
    case "available", "ready": return NativeTheme.warning
    case "downloading", "installing": return Color.accentColor
    case "failed": return NativeTheme.danger
    default: return NativeTheme.success
    }
  }
}
