import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 管理员的媒体分类草稿。分类、规则、预览和修订记录共享同一份编辑状态。
@MainActor
struct NativeClassificationPage: View {
  let session: NativeSession
  @EnvironmentObject private var userPolicy: NativeGlobalUserPolicyStore
  @State private var active: ClassificationPolicy?
  @State private var draft: ClassificationPolicy?
  @State private var catalog: PolicyCatalog?
  @State private var directories: [PolicyDirectory] = []
  @State private var sources: [DirectoryRow] = []
  @State private var review: PolicyReview?
  @State private var issues: [PolicyValidation.Issue] = []
  @State private var restoring: ClassificationPolicy?
  @State private var history: [ClassificationPolicy] = []
  @State private var category: PolicyCategory?
  @State private var rule: PolicyRule?
  @State private var type = "电影"
  @State private var tab = "分类"
  @State private var notice = ""
  @State private var operation: Operation? = .load
  @State private var confirmation: Confirmation?
  @State private var conflict: ClassificationPolicy?
  @State private var showHistory = false
  @State private var published = false

  /// 所有异步动作串行运行，随页面关闭取消。
  private enum Operation: Equatable { case load, template, history, check, publish }

  /// 提交或覆盖本地编辑前需要单独确认。
  private enum Confirmation: Identifiable {
    case publish, template, discard
    case restore(ClassificationPolicy)
    case rebase
    var id: String { title }
    var title: String {
      switch self {
      case .publish: "确认发布新版本？"
      case .template: "用默认模板替换整份草稿？"
      case .discard: "丢弃草稿并重新读取？"
      case .restore(let item): "用版本 \(item.revision) 替换整份草稿？"
      case .rebase: "在最新版本上保留整份本地草稿？再次发布将覆盖其他人的修改。"
      }
    }
  }

  private var service: ClassificationService { .init(session: session) }
  private var types: [String] { userPolicy.isMusicEnabled ? ["电影", "电视剧", "音乐"] : ["电影", "电视剧"] }
  private var changed: Bool { draft != active }
  private var busy: Bool { operation != nil }

  /// 统一使用目录页的背景和原生导航。复核区域始终在编辑列表上方。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if busy { ProgressView().frame(maxWidth: .infinity) }
          if !notice.isEmpty {
            Text(notice).font(.subheadline).foregroundStyle(published ? Color.green : Color.primary)
              .accessibilityIdentifier("policy-notice")
          }
          if let draft, let catalog {
            if let conflict { comparison(conflict, draft) }
            overview(draft)
            if !issues.isEmpty || review != nil { analysis }
            Picker("媒体类型", selection: $type) { ForEach(types, id: \.self) { Text($0) } }
              .pickerStyle(.segmented)
            Picker("编辑内容", selection: $tab) { ForEach(["分类", "规则"], id: \.self) { Text($0) } }
              .pickerStyle(.segmented)
            if tab == "分类" { categories(draft) } else { rules(draft, catalog) }
          } else if !busy {
            Button("重新读取") { operation = .load }
          }
        }
        .frame(maxWidth: NativeDeviceLayout.isIPad ? 840 : 740, alignment: .leading)
        .padding(.horizontal, NativeDeviceLayout.isIPad ? 24 : CinematicStyle.margin)
        .padding(.top, 14)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity).disabled(busy)
      }
    }
    .navigationTitle("分类策略").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button("检查") { operation = .check }.disabled(busy || !changed || conflict != nil)
          .accessibilityIdentifier("policy-check")
      }
    }
    .task(id: operation) { [operation] in
      if let operation, !Task.isCancelled { await run(operation) }
    }
    .onChange(of: userPolicy.isMusicEnabled) { _ in
      if !types.contains(type) { type = "电影" }
      category = nil
      rule = nil
      review = nil
      confirmation = nil
    }
    .sheet(item: $category) { item in
      if let draft, let active {
        let links = draft.references(item.id, directories: directories)
        ClassificationCategoryEditor(
          item: item, references: links, existing: draft.categories.contains { $0.id == item.id }
        ) { value in
          var next = draft
          if let index = next.categories.firstIndex(where: { $0.id == item.id }) {
            if let value {
              next.categories[index] = value
            } else {
              next.categories.remove(at: index)
            }
          } else if let value {
            next.categories.append(value)
          }
          try next.checkReferences(active: active, directories: directories)
          if let catalog { try next.checkLimits(catalog.limits) }
          edit(next)
        }
      }
    }
    .sheet(item: $rule) { item in
      if let draft, let catalog {
        ClassificationRuleEditor(
          item: item, draft: draft, catalog: catalog, types: types, sources: visibleSources,
          commit: edit)
      }
    }
    .sheet(isPresented: $showHistory) { historySheet }
    .alert(item: $confirmation) { action in
      Alert(
        title: Text(action.title), primaryButton: .default(Text("确认")) { confirm(action) },
        secondaryButton: .cancel(Text("取消")))
    }
  }

  /// 按实例开关隐藏不可用的来源，同时保留草稿中已有的选择。
  private var visibleSources: [DirectoryRow] {
    sources.filter { userPolicy.policy.allowsMediaSource($0["media_source"]?.policyText ?? "") }
  }

  /// 标明修订号、变更状态和预览范围。
  private func overview(_ value: ClassificationPolicy) -> some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("版本 \(value.revision)").font(.headline).accessibilityIdentifier("policy-revision")
          if changed {
            Text(restoring.map { "待回滚到版本 \($0.revision)" } ?? "未发布").font(.caption).foregroundStyle(
              .secondary)
          }
          Spacer()
          Menu {
            Button("历史版本") { operation = .history }
            Button("载入默认模板") { confirmation = .template }
            Button("重新读取") { if changed { confirmation = .discard } else { operation = .load } }
          } label: {
            Image(systemName: "ellipsis.circle").padding(6)
          }.accessibilityLabel("版本管理").accessibilityIdentifier("policy-history-menu")
        }
        Toggle(
          "跨来源补充缺失字段",
          isOn: Binding(
            get: { value.enrichmentMode == "enrich_missing" },
            set: { enabled in
              var next = value
              next.enrichmentMode = enabled ? "enrich_missing" : "primary_only"
              edit(next)
            })
        ).accessibilityIdentifier("policy-enrichment")
        NavigationLink {
          NativeClassificationPreview(
            service: service, draft: value, active: active ?? value, sources: visibleSources,
            types: types, initialType: type)
        } label: {
          Label("媒体预览", systemImage: "play.rectangle")
        }.accessibilityIdentifier("policy-preview")
      }
    }
  }

  /// 只在会改变不可见的音乐配置时阻止整份替换。
  private func canApply(_ value: ClassificationPolicy, to base: ClassificationPolicy) -> Bool {
    userPolicy.isMusicEnabled || value.preservesMusic(of: base)
  }

  /// 分类按完整路径排序并缩进，父级路径可继续增加子分类。
  private func categories(_ value: ClassificationPolicy) -> some View {
    let rows = value.categories.filter { $0.mediaType == type }.sorted {
      $0.fullPath.localizedStandardCompare($1.fullPath) == .orderedAscending
    }
    return CinematicPanel {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("默认分类").accessibilityIdentifier("policy-fallback-title")
          Spacer()
          Picker(
            "默认分类",
            selection: Binding(
              get: { value.fallbacks[type] ?? "" },
              set: { id in
                var next = value
                next.fallbacks[type] = id.isEmpty ? nil : id
                edit(next)
              })
          ) {
            Text("无").tag("")
            ForEach(rows.filter(\.enabled)) { row in Text(row.fullPath).tag(row.id) }
          }.labelsHidden()
        }
        Button {
          category = PolicyCategory(type: type)
        } label: {
          Label("新增分类", systemImage: "plus")
        }.accessibilityIdentifier("policy-add-category")
        ForEach(rows) { row in
          Divider()
          HStack {
            Button {
              category = row
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                Text(row.name).strikethrough(!row.enabled)
                Text(row.fullPath).font(.caption).foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("policy-category-" + row.id)
            Button {
              category = PolicyCategory(type: type, parent: row.path)
            } label: {
              Image(systemName: "plus.circle").padding(8)
            }.accessibilityLabel("新增子分类")
          }.padding(.leading, CGFloat(min(5, max(0, row.path.count - 1))) * 12)
        }
      }
    }
  }

  /// 应用规则的顺序即优先级，按当前类型移动时保留其他类型的固定槽位。
  private func rules(_ value: ClassificationPolicy, _ catalog: PolicyCatalog) -> some View {
    let rows = value.rules.filter {
      $0.mediaTypes.contains(type) && (userPolicy.isMusicEnabled || !$0.mediaTypes.contains("音乐"))
    }
    return CinematicPanel {
      VStack(alignment: .leading, spacing: 12) {
        Button {
          rule = PolicyRule(
            type: type, condition: [:],
            category: value.categories.first { $0.mediaType == type && $0.enabled }?.id)
        } label: {
          Label("新增规则", systemImage: "plus")
        }.disabled(value.rules.count >= catalog.limits.maxRules).accessibilityIdentifier(
          "policy-add-rule")
        ForEach(rows) { row in
          Divider()
          HStack {
            Button {
              rule = row
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                Text(row.name).strikethrough(!row.enabled)
                Text(
                  value.categories.first { $0.id == row.target.categoryID }?.fullPath
                    ?? row.target.labels.joined(separator: "、")
                ).font(.caption).foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("policy-rule-" + row.id)
            Menu {
              ForEach([-1, 1], id: \.self) { step in
                Button(step == -1 ? "上移" : "下移") {
                  var next = value
                  next.moveRule(id: row.id, by: step, visible: rows.map(\.id))
                  edit(next)
                }.disabled(row.id == (step == -1 ? rows.first?.id : rows.last?.id))
              }
            } label: {
              Image(systemName: "arrow.up.arrow.down").padding(8)
            }.accessibilityLabel("移动规则")
          }
        }
      }
    }
  }

  /// 展示本次校验和历史样本的局限，任何编辑都会清除分析。
  private var analysis: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
          Text(issue.path.map(\.policyText).joined(separator: ".") + " · " + issue.message).font(
            .footnote)
        }
        if let impact = review?.impact {
          Text(
            impact.sampleCount == 0
              ? "没有可分析的历史样本" : "近期 \(impact.sampleCount) 条样本，预计变化 \(impact.changedCount) 条"
          ).font(.headline)
          Text(
            "跳过 \(impact.skippedCount) · 无法解析 \(impact.unresolvedCount) · 降级 \(impact.degradedCount)"
          ).font(.footnote)
          ForEach(Array(impact.warnings.enumerated()), id: \.offset) { _, message in
            Text(message).font(.footnote)
          }
          if !impact.changes.isEmpty {
            DisclosureGroup("变化明细") {
              ForEach(Array(impact.changes.enumerated()), id: \.offset) { _, item in
                Text(
                  (item.title ?? item.mediaType) + " · "
                    + item.changedFields.joined(separator: "、")
                ).font(.caption)
              }
            }
          }
          Button(restoring == nil ? "发布策略" : "确认回滚") { confirmation = .publish }.buttonStyle(
            .borderedProminent
          ).accessibilityIdentifier("policy-publish")
        }
      }
    }
  }

  /// 版本冲突时展示远端版本，并由管理员决定如何处置本地草稿。
  private func comparison(_ latest: ClassificationPolicy, _ local: ClassificationPolicy)
    -> some View
  {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 8) {
        Text("服务端已更新至版本 \(latest.revision)").font(.headline)
        Text(
          "服务端 \(latest.categories.count) 个分类、\(latest.rules.count) 条规则 · 本地 \(local.categories.count) 个分类、\(local.rules.count) 条规则"
        ).font(.footnote)
        Button("载入最新策略") { confirmation = .discard }
        Button("保留草稿并重新检查") { confirmation = .rebase }
          .disabled(!canApply(local, to: latest))
        if !canApply(local, to: latest) { Text("音乐配置已变化，请载入最新策略").font(.footnote) }
      }
    }
  }

  /// 选择历史快照后只替换本地草稿，另行检查、确认才回滚。
  private var historySheet: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        List {
          if history.isEmpty {
            Text("暂无历史版本").listRowBackground(NativeTheme.fieldFill)
          }
          ForEach(history, id: \.revision) { item in
            Button {
              showHistory = false
              confirmation = .restore(item)
            } label: {
              VStack(alignment: .leading) {
                Text("版本 \(item.revision) · \(item.categories.count) 个分类 · \(item.rules.count) 条规则")
                Text(item.updatedAt ?? "").font(.caption).foregroundStyle(.secondary)
              }
            }
            .disabled(active.map { !canApply(item, to: $0) } ?? true)
            .listRowBackground(NativeTheme.fieldFill)
          }
        }
        .scrollContentBackground(.hidden)
      }
      .navigationTitle("历史版本")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭") { showHistory = false }.tint(.primary)
        }
      }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  /// 任何本地修改都使之前的分析与回滚意图失效。
  private func edit(_ value: ClassificationPolicy) {
    draft = value
    review = nil
    issues = []
    restoring = nil
    notice = ""
    published = false
  }

  /// 执行用户明确确认的版本动作，恢复后如果继续编辑则作为普通草稿发布。
  private func confirm(_ action: Confirmation) {
    guard !busy, let active else { return }
    switch action {
    case .publish: operation = .publish
    case .template: operation = .template
    case .discard: operation = .load
    case .restore(let item):
      guard canApply(item, to: active) else { return }
      edit(item.based(on: active))
      restoring = item
    case .rebase:
      guard let conflict, let draft, canApply(draft, to: conflict) else { return }
      self.active = conflict
      edit(draft.based(on: conflict))
      self.conflict = nil
      operation = .check
    }
  }

  /// 只在全部读取成功后安装基线，冲突或失败保留草稿，提交失败不能复用先前确认。
  private func run(_ job: Operation) async {
    defer { if operation == job { operation = nil } }
    notice = ""
    published = false
    do {
      if job == .load {
        let value = try await service.policy()
        let fields = try await service.catalog()
        let refs = try await service.directories()
        let options = try await service.sources()
        active = value
        catalog = fields
        directories = refs
        sources = options
        conflict = nil
        edit(value)
        return
      }
      guard let active, let draft, let catalog else { return }
      switch job {
      case .load: break
      case .history:
        history = try await service.history(for: active)
        showHistory = true
      case .template:
        let template = try await service.policy(template: true)
        guard canApply(template, to: active) else {
          notice = "模板会改变已隐藏的音乐配置"
          return
        }
        edit(template.based(on: active))
      case .check:
        review = nil
        issues = []
        guard canApply(draft, to: active) else {
          notice = "草稿包含已隐藏的音乐修改，请重新读取"
          return
        }
        try draft.checkLimits(catalog.limits)
        directories = try await service.directories()
        try draft.checkReferences(active: active, directories: directories)
        let result = try await service.validate(draft)
        issues = result.issues
        guard result.passed else {
          notice = "请先修复校验问题"
          return
        }
        let checked = try await service.analyze(draft, validation: result)
        guard self.draft == draft else { throw ClassificationFailure.stale }
        review = checked
      case .publish:
        guard let review, conflict == nil else { throw ClassificationFailure.stale }
        self.review = nil
        let next = try await service.publish(
          review, active: active, current: draft, restoring: restoring,
          musicEnabled: { userPolicy.isMusicEnabled })
        self.active = next
        edit(next)
        published = true
        notice = "已发布版本 \(next.revision)"
      }
    } catch is CancellationError { return } catch ClassificationFailure.referenced(let name) {
      notice = "请先处理引用或目标分类 · " + name
    } catch ClassificationFailure.invalid { notice = "分类路径、条件或策略结构无效，请检查后重试" } catch {
      if (error as? APIError) == .httpStatus(409) || (error as? ClassificationFailure) == .stale
        || job == .publish
      {
        review = nil
        if let latest = try? await service.policy(), latest != active { conflict = latest }
        notice = conflict == nil ? "未确认发布结果，请重新读取核对。草稿已保留" : "版本有变化，草稿已保留"
      } else {
        notice = "操作未完成，请重试"
      }
    }
  }
}
