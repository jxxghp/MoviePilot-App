import Foundation
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 每个场景单独打开，防止将上一个场景的草稿带到另一项。
@MainActor
struct NativeNoticeTemplates: View {
  let session: NativeSession
  @Environment(\.dismiss) private var dismiss

  /// 以全局流光弹窗承载场景列表及其原生导航。
  var body: some View {
    NavigationStack {
      List(NoticeScene.allCases, id: \.self) { scene in
        NavigationLink(scene.title) { NoticeEditor(session: session, scene: scene) }
          .accessibilityIdentifier("notice-scene-" + scene.rawValue)
      }
      .scrollContentBackground(.hidden)
      .background { CinematicBackground() }
      .navigationTitle("通知模板")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭") { dismiss() }
        }
      }
    }
    .nativeGlassSheet()
  }
}

/// 使用服务端的模板源码、真实记录与诊断，保留显式清空和未启用字段的草稿。
@MainActor
private struct NoticeEditor: View {
  let scene: NoticeScene
  @State private var service: NoticeService
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var userPolicy: NativeGlobalUserPolicyStore
  @State private var context: NoticeContext?
  @State private var draft = NoticeDraft([:])
  @State private var record: NoticeRecord?
  @State private var rich = false
  @State private var overrides = ""
  @State private var query = ""
  @State private var media = ""
  @State private var options: NoticeOptions?
  @State private var preview: NoticePreview?
  @State private var reviewed: NoticeInput?
  @State private var operation: Action? = .load
  @State private var confirmation: Confirmation?
  @State private var stale = false
  @State private var latest: NoticeContext?
  @State private var feedback = ""

  /// 锁定请求期间的输入，页面退出时取消在途任务。
  private enum Action: Equatable {
    case load, reload, save, preview, test
    case search(Int)
  }

  /// 只有用户确认后才试发或放弃本地修改。
  private enum Confirmation: String, Identifiable {
    case send = "向所有符合规则的已配置渠道试发当前草稿？"
    case restore = "恢复这个场景的默认模板？保存后生效。"
    case leave = "放弃当前修改？"
    case rebase = "保留本地草稿？下次保存会覆盖此场景的远端修改。"
    case discard = "用远端模板替换当前草稿？"
    var id: String { rawValue }
  }

  /// 一个编辑页面只使用当前实例和场景。
  init(session: NativeSession, scene: NoticeScene) {
    self.scene = scene
    _service = State(initialValue: NoticeService(session: session))
  }

  private var changed: Bool {
    draft.fields != (context?.configuration.value[scene.rawValue] ?? [:])
  }
  private var input: NoticeInput? {
    try? NoticeInput(
      scene: scene, draft: draft, record: record?.id, rich: rich, overrides: overrides)
  }

  /// 保留同一弹窗背景和原生表单焦点，长模板正文仍可多行编辑。
  var body: some View {
    Form {
      if operation != nil { ProgressView() }
      if !feedback.isEmpty { Text(feedback).accessibilityIdentifier("notice-feedback") }
      if stale { conflict }
      if let context {
        ForEach(NoticeField.allCases, id: \.self) { field in editor(field, context) }
        Section {
          Button("恢复默认") { confirmation = .restore }
          DisclosureGroup("可用变量") { source(context.variables.joined(separator: "\n")) }
        }
        records(context)
        rendering
      } else if operation == nil {
        Button("重试") { operation = .load }
      }
    }
    .scrollContentBackground(.hidden)
    .background { CinematicBackground() }
    .scrollDismissesKeyboard(.interactively)
    .disabled(operation != nil)
    .navigationTitle(scene.title)
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .navigationBarBackButtonHidden(changed || operation != nil)
    .interactiveDismissDisabled(changed || operation != nil)
    .toolbar {
      if changed {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { confirmation = .leave }.disabled(operation != nil)
        }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("保存") { operation = .save }
          .disabled(
            !changed || stale || operation != nil || !NoticeConfiguration.valid(draft.fields)
          )
          .accessibilityIdentifier("notice-save")
      }
    }
    .alert(item: $confirmation) { action in
      Alert(
        title: Text(action.rawValue), primaryButton: .default(Text("确认")) { confirm(action) },
        secondaryButton: .cancel(Text("取消")))
    }
    .onChange(of: draft) { _ in invalidate() }
    .onChange(of: rich) { _ in invalidate() }
    .onChange(of: overrides) { _ in invalidate() }
    .onChange(of: record) { _ in invalidate() }
    .onChange(of: query) { _ in options = nil }
    .onChange(of: media) { _ in options = nil }
    .task(id: operation) { if let operation { await perform(operation) } }
  }

  /// 保留换行和源码，避免富文本在内嵌浏览器中执行。
  private func source(_ text: String) -> some View {
    Text(verbatim: text).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
  }

  /// 打开自定义时复制默认内容作为首次输入，重新打开恢复此前输入。
  private func editor(_ field: NoticeField, _ value: NoticeContext) -> some View {
    let key = field.rawValue
    return Section(field.label) {
      Toggle(
        "自定义",
        isOn: Binding(
          get: { draft.custom.contains(key) },
          set: { enabled in
            if enabled {
              if draft.values[key] == nil { draft.values[key] = value.defaults[key] ?? "" }
              draft.custom.insert(key)
            } else {
              draft.custom.remove(key)
            }
          })
      ).accessibilityIdentifier("notice-toggle-" + key)
      if draft.custom.contains(key) {
        let input = TextEditor(
          text: Binding(get: { draft.values[key] ?? "" }, set: { draft.values[key] = $0 })
        )
        .font(.system(.body, design: .monospaced))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("notice-editor-" + key)
        if field == .title {
          HStack(spacing: 12) {
            Text("内容").layoutPriority(1)
              .accessibilityIdentifier("notice-editor-title-label")
            input.multilineTextAlignment(.trailing).frame(minHeight: 44)
              .accessibilityLabel("标题内容")
          }
        } else {
          input.frame(minHeight: 128)
        }
        if (draft.values[key] ?? "").isEmpty { Text("保存后清空此项").font(.caption) }
        if (draft.values[key] ?? "").unicodeScalars.count > 32768 {
          Text("最多 32768 个字符").foregroundStyle(.red)
        }
      }
      if let original = value.defaults[key] { DisclosureGroup("系统默认") { source(original) } }
    }
  }

  /// 记录检索与当前选择相互独立，允许无记录时只使用公开变量预览。
  private func records(_ value: NoticeContext) -> some View {
    Section(value.source_label) {
      Text(record?.label ?? "未选择记录").accessibilityIdentifier("notice-record")
      if record != nil { Button("清除选择") { record = nil } }
      DisclosureGroup("选择记录") {
        LabeledContent("关键词") {
          TextField("标题或种子名", text: $query)
            .multilineTextAlignment(.trailing)
        }
        Picker("媒体类型", selection: $media) {
          Text("全部").tag("")
          Text("电影").tag("电影")
          Text("电视剧").tag("电视剧")
          if userPolicy.isMusicEnabled { Text("音乐").tag("音乐") }
        }
        Button("查询") { operation = .search(1) }.disabled(query.unicodeScalars.count > 100)
          .accessibilityIdentifier("notice-search")
        if let options {
          if options.items.isEmpty { Text("没有匹配的记录") }
          ForEach(options.items) { row in
            Button(row.label) {
              record = row
              self.options = nil
            }.accessibilityIdentifier("notice-select-" + row.id)
          }
          if options.page > 1 { Button("上一页") { operation = .search(options.page - 1) } }
          if options.page <= (max(1, options.total) - 1) / options.count {
            Button("下一页") { operation = .search(options.page + 1) }
          }
        }
      }
      DisclosureGroup("临时变量（JSON）") {
        TextEditor(text: $overrides).font(.system(.body, design: .monospaced)).frame(minHeight: 84)
          .autocorrectionDisabled().textInputAutocapitalization(.never).scrollContentBackground(
            .hidden)
        if input == nil && !overrides.isEmpty { Text("请检查变量格式及字段长度").font(.caption) }
      }
    }
  }

  private var rendering: some View {
    Section("Telegram 预览") {
      Picker("格式", selection: $rich) {
        Text("普通").tag(false)
        Text("富文本").tag(true)
      }.pickerStyle(.segmented)
      if record == nil && overrides.isEmpty { Text("选择记录或填写临时变量即可预览").font(.caption) }
      Button("预览") { operation = .preview }.disabled(input == nil).accessibilityIdentifier(
        "notice-preview")
      if let preview {
        ForEach(preview.errors.indices, id: \.self) { index in
          let item = preview.errors[index]
          Text(
            [
              NoticeField(rawValue: item.field)?.label, item.line.map { "第\($0)行" },
              item.column.map { "第\($0)列" }, item.message,
            ].compactMap { $0 }.joined(separator: " ")
          ).foregroundStyle(.red)
        }
        if let reason = preview.fallback_reason { Text(reason).foregroundStyle(.secondary) }
        if let message = preview.message {
          if let title = message.title { Text(verbatim: title).bold() }
          if let text = message.text { Text(verbatim: text) }
          if let fallback = message.fallback_text { Text(verbatim: fallback) }
          if let html = message.html { DisclosureGroup("HTML 源码") { source(html) } }
          if let image = message.image { DisclosureGroup("图片地址") { source(image) } }
        }
        if let values = preview.variable_values, !values.isEmpty {
          DisclosureGroup("变量值") { source(json(values)) }
        }
        if let chunks = preview.encoded_chunks, !chunks.isEmpty {
          DisclosureGroup("消息分段") { source(json(chunks)) }
        }
      }
      Button("试发") { confirmation = .send }.disabled(reviewed == nil || reviewed != input)
        .accessibilityIdentifier("notice-test")
    }
  }

  /// 仅呈现服务端返回的公开快照。
  private func json<T: Encodable>(_ values: T) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return (try? String(decoding: encoder.encode(values), as: UTF8.self)) ?? ""
  }

  private var conflict: some View {
    Section("核对远端修改") {
      if let latest {
        ForEach(NoticeField.allCases, id: \.self) { field in
          DisclosureGroup(field.label) {
            source(
              latest.configuration.value[scene.rawValue]?[field.rawValue].map {
                $0.isEmpty ? "已清空" : $0
              } ?? "继承默认")
          }
        }
        Button("保留本地草稿") { confirmation = .rebase }
        Button("采用远端模板") { confirmation = .discard }
      } else {
        Button("读取最新版本") { operation = .reload }
      }
    }
  }

  /// 草稿及上下文变化后旧预览同时失效。
  private func invalidate() {
    preview = nil
    reviewed = nil
    if !stale { feedback = "" }
  }

  /// 保留草稿只更新修订基线，不自动写回。
  private func confirm(_ action: Confirmation) {
    switch action {
    case .leave: dismiss()
    case .send: if reviewed != nil && reviewed == input { operation = .test }
    case .restore: draft.custom.removeAll()
    case .discard, .rebase:
      guard let latest else { return }
      context = latest
      if action == .discard {
        draft = NoticeDraft(latest.configuration.value[scene.rawValue] ?? [:])
      }
      self.latest = nil
      stale = false
      invalidate()
    }
  }

  /// 写入失败或无法核对回执时不重发，重新读取后由用户选择合并方式。
  private func perform(_ action: Action) async {
    defer { operation = nil }
    feedback = ""
    do {
      switch action {
      case .load:
        let value = try await service.load(scene)
        context = value
        draft = NoticeDraft(value.configuration.value[scene.rawValue] ?? [:])
        record = value.default_record
      case .reload: latest = try await service.load(scene)
      case .save:
        guard let context, !stale else { return }
        invalidate()
        self.context = try await service.save(scene, draft: draft, base: context.configuration)
        feedback = "通知模板已保存"
      case .search(let page):
        options = try await service.options(scene, query: query, media: media, page: page)
      case .preview:
        invalidate()
        guard let input else { return }
        let result = try await service.preview(input)
        preview = result
        if result.valid { reviewed = input }
      case .test:
        guard let input, input == reviewed else { return }
        reviewed = nil
        let result = try await service.test(input)
        preview = result.preview
        feedback = result.accepted ? "试发已受理" : "试发未受理"
      }
    } catch {
      switch action {
      case .save:
        stale = true
        feedback = (error as? NoticeFailure) == .stale ? "远端模板已更改，草稿已保留" : "保存未确认，请核对远端模板"
      case .test: feedback = "试发结果未知，请先核对渠道"
      case .preview: feedback = "预览失败，请检查模板和变量"
      default: feedback = "读取失败，请重试"
      }
    }
  }
}
