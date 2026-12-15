import Foundation
import MoviePilotCore
import SwiftUI

/// 逗号不参与拆分，已有路径和标签中的标点按原样保留。
private func policyParts(_ string: String, separator: Character) -> [String] {
  string.split(separator: separator, omittingEmptySubsequences: false).map {
    $0.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// 分类编辑暂存在弹窗，取消操作不影响列表中的原始对象。
struct ClassificationCategoryEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State private var item: PolicyCategory
  @State private var path: String
  @State private var labels: String
  @State private var message = ""
  @State private var deleting = false
  let references: [String]
  let existing: Bool
  let commit: (PolicyCategory?) throws -> Void

  /// 新增子分类时显示父路径，名称和目录名可分别指定。
  init(
    item: PolicyCategory, references: [String], existing: Bool,
    commit: @escaping (PolicyCategory?) throws -> Void
  ) {
    _item = State(initialValue: item)
    _path = State(initialValue: item.fullPath + (!existing && !item.path.isEmpty ? "/" : ""))
    _labels = State(initialValue: item.labels.joined(separator: "\n"))
    self.references = references
    self.existing = existing
    self.commit = commit
  }

  /// 展示禁用、删除前必须解除的引用，并与其余设置弹层共用全局渐变与玻璃表单底面。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        Form {
          CinematicFormSection(item.mediaType) {
            CinematicFormRow {
              Text("分类名称").layoutPriority(1)
                .accessibilityIdentifier("policy-category-name-label")
              TextField("未设置", text: $item.name)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("分类名称")
                .accessibilityIdentifier("policy-category-name")
            }
            CinematicFormDivider()
            CinematicFormRow {
              Text("相对路径").layoutPriority(1)
              TextField("以 / 分层", text: $path)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .accessibilityLabel("相对路径")
                .accessibilityIdentifier("policy-category-path")
            }
            CinematicFormDivider()
            CinematicFormRow {
              Text("标签").layoutPriority(1)
              TextField("每行一个", text: $labels, axis: .vertical)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("标签")
            }
            CinematicFormDivider()
            CinematicFormRow {
              Toggle("启用", isOn: $item.enabled)
                .tint(NativeAppearanceStore.shared.accentColor)
                .disabled(!references.isEmpty && item.enabled)
            }
          }
          if !references.isEmpty {
            CinematicFormSection("已被引用") {
              ForEach(Array(references.enumerated()), id: \.offset) { index, ref in
                if index > 0 { CinematicFormDivider() }
                CinematicFormRow { Text(ref) }
              }
            }
          }
          if existing {
            CinematicFormSection {
              CinematicFormRow {
                Button("删除分类", role: .destructive) { deleting = true }
                  .disabled(!references.isEmpty)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }
          if !message.isEmpty {
            CinematicFormSection {
              CinematicFormRow { Text(message).foregroundStyle(NativeTheme.danger) }
            }
          }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
      }
      .navigationTitle(existing ? "编辑分类" : "新增分类").navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.tint(.primary) }
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") { save(false) }
            .tint(.primary)
            .accessibilityIdentifier("policy-category-save")
        }
      }.confirmationDialog("删除这个分类？", isPresented: $deleting, titleVisibility: .visible) {
        Button("删除", role: .destructive) { save(true) }
      }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  /// 新增时自动补齐末级名称，已有路径必须显式有效。
  private func save(_ delete: Bool) {
    do {
      var next = item
      next.name = next.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let suffix = !existing && (path.isEmpty || path.hasSuffix("/")) ? next.name : ""
      next.path = policyParts(path + suffix, separator: "/")
      if labels != item.labels.joined(separator: "\n") {
        next.labels = policyParts(labels, separator: "\n").filter { !$0.isEmpty }
      }
      guard delete || !next.name.isEmpty else { throw ClassificationFailure.invalid }
      try commit(delete ? nil : next)
      dismiss()
    } catch ClassificationFailure.referenced(let name) { message = "请先调整引用 · " + name } catch {
      message = "请检查分类名称、路径和层级"
    }
  }
}

/// 规则主表单与递归条件编辑器独立提交，已有未知字段不会被普通改名重建。
struct ClassificationRuleEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State private var item: PolicyRule
  @State private var labels: String
  @State private var deleting = false
  @State private var failed = false
  let draft: ClassificationPolicy
  let catalog: PolicyCatalog
  let types: [String]
  let sources: [DirectoryRow]
  let commit: (ClassificationPolicy) -> Void

  /// 按稳定 ID 查找现有规则，不依赖界面排序。
  init(
    item: PolicyRule, draft: ClassificationPolicy, catalog: PolicyCatalog, types: [String],
    sources: [DirectoryRow], commit: @escaping (ClassificationPolicy) -> Void
  ) {
    _item = State(initialValue: item)
    _labels = State(initialValue: item.target.labels.joined(separator: "\n"))
    self.draft = draft
    self.catalog = catalog
    self.types = types
    self.sources = sources
    self.commit = commit
  }

  private var existing: Bool { draft.rules.contains { $0.id == item.id } }
  private var targets: [PolicyCategory] {
    draft.categories.filter { $0.enabled && item.mediaTypes == [$0.mediaType] }
  }

  /// 主分类只能指向同一媒体类型，标签规则允许多类型，与全局渐变背景与玻璃表单保持一致。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        Form {
          CinematicFormSection("规则") {
            CinematicFormRow {
              Text("规则名称").layoutPriority(1)
              TextField("未设置", text: $item.name)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("规则名称")
                .accessibilityIdentifier("policy-rule-name")
            }
            CinematicFormDivider()
            CinematicFormRow {
              Toggle("启用", isOn: $item.enabled)
                .tint(NativeAppearanceStore.shared.accentColor)
            }
            CinematicFormDivider()
            CinematicFormRow {
              HStack {
                Text("输出")
                Spacer(minLength: 8)
                Picker("输出", selection: $item.kind) {
                  Text("分类").tag("category")
                  Text("标签").tag("label")
                }
                .labelsHidden()
              }
            }
            if item.kind == "category" {
              CinematicFormDivider()
              CinematicFormRow {
                HStack {
                  Text("媒体类型")
                  Spacer(minLength: 8)
                  Picker(
                    "媒体类型",
                    selection: Binding(
                      get: { item.mediaTypes.first ?? "" },
                      set: {
                        item.mediaTypes = [$0]
                        item.target.categoryID = targets.first?.id
                      })
                  ) {
                    ForEach(types, id: \.self) { Text($0) }
                  }
                  .labelsHidden()
                }
              }
              CinematicFormDivider()
              CinematicFormRow {
                HStack {
                  Text("目标分类")
                  Spacer(minLength: 8)
                  Picker(
                    "目标分类",
                    selection: Binding(
                      get: { item.target.categoryID ?? "" }, set: { item.target.categoryID = $0 })
                  ) {
                    Text("请选择").tag("")
                    ForEach(targets) { Text($0.fullPath).tag($0.id) }
                  }
                  .labelsHidden()
                }
              }
            } else {
              ForEach(types, id: \.self) { type in
                CinematicFormDivider()
                CinematicFormRow {
                  Toggle(type, isOn: membership(type, in: $item.mediaTypes))
                    .tint(NativeAppearanceStore.shared.accentColor)
                }
              }
            }
            CinematicFormDivider()
            CinematicFormRow {
              Text("输出标签").layoutPriority(1)
              TextField("每行一个", text: $labels, axis: .vertical)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("输出标签")
            }
          }
          CinematicFormSection("匹配条件") {
            CinematicFormRow {
              NavigationLink {
                ClassificationConditionEditor(
                  row: item.when, catalog: catalog, types: item.mediaTypes, sources: item.sources,
                  depth: 1
                ) { item.when = $0 }
              } label: {
                HStack {
                  Text(conditionLabel(item.when, catalog)).foregroundStyle(.primary)
                  Spacer(minLength: 8)
                  Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary.opacity(0.55))
                }
                .contentShape(Rectangle())
              }.accessibilityIdentifier("policy-rule-condition")
            }
          }
          CinematicFormSection("数据来源 · 不选时匹配全部") {
            let knownSources = sources.compactMap { source -> (id: String, title: String)? in
              guard let id = source["media_source"]?.policyText, !id.isEmpty else { return nil }
              return (id: id, title: source["name"]?.policyText ?? id)
            }
            let unknownSources = item.sources.filter { selected in
              !knownSources.contains { $0.id == selected }
            }
            ForEach(Array(knownSources.enumerated()), id: \.offset) { index, source in
              if index > 0 { CinematicFormDivider() }
              CinematicFormRow {
                Toggle(source.title, isOn: membership(source.id, in: $item.sources))
                  .tint(NativeAppearanceStore.shared.accentColor)
              }
            }
            ForEach(Array(unknownSources.enumerated()), id: \.offset) { index, id in
              if index > 0 || !knownSources.isEmpty { CinematicFormDivider() }
              CinematicFormRow { Text(id).foregroundStyle(.secondary) }
            }
          }
          if existing {
            CinematicFormSection {
              CinematicFormRow {
                Button("删除规则", role: .destructive) { deleting = true }
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
      }
      .navigationTitle(existing ? "编辑规则" : "新增规则").navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.tint(.primary) }
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") { save(false) }.tint(.primary).accessibilityIdentifier("policy-rule-save")
        }
      }
      .confirmationDialog("删除这个规则？", isPresented: $deleting, titleVisibility: .visible) {
        Button("删除", role: .destructive) { save(true) }
      }
      .alert("请检查名称、类型、目标、条件与数量限制", isPresented: $failed) { Button("好") {} }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  /// 保留未显示的来源及原顺序。
  private func membership(_ value: String, in list: Binding<[String]>) -> Binding<Bool> {
    Binding(
      get: { list.wrappedValue.contains(value) },
      set: { enabled in
        if enabled && !list.wrappedValue.contains(value) {
          list.wrappedValue.append(value)
        } else if !enabled {
          list.wrappedValue.removeAll { $0 == value }
        }
      })
  }

  /// 只有结构完整的本地规则可合并，最终语义由实例校验。
  private func save(_ delete: Bool) {
    var next = draft
    var candidate = item
    candidate.name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
    if labels != item.target.labels.joined(separator: "\n") {
      candidate.target.labels = policyParts(labels, separator: "\n").filter { !$0.isEmpty }
    }
    if candidate.kind == "label" { candidate.target.categoryID = nil }
    let validTarget =
      candidate.kind == "label"
      ? !candidate.target.labels.isEmpty
      : targets.contains { $0.id == candidate.target.categoryID }
    guard delete || (!candidate.name.isEmpty && !candidate.mediaTypes.isEmpty && validTarget)
    else {
      failed = true
      return
    }
    if let index = next.rules.firstIndex(where: { $0.id == item.id }) {
      if delete {
        next.rules.remove(at: index)
        next.orderRules()
      } else {
        next.rules[index] = candidate
      }
    } else {
      next.rules.append(candidate)
      next.orderRules()
    }
    do {
      try next.checkLimits(catalog.limits)
      commit(next)
      dismiss()
    } catch { failed = true }
  }
}

/// 条件摘要优先使用服务端显示名，退役字段保留原始标识。
private func conditionLabel(_ row: DirectoryRow, _ catalog: PolicyCatalog) -> String {
  let kind = PolicyCondition.kind(row)
  if let title = PolicyCondition.titles[kind] {
    return title + " · " + String((try? PolicyCondition.children(row).count) ?? 0)
  }
  guard let id = row["field"]?.policyText else { return "添加条件" }
  let field = (catalog.fields + (catalog.retiredFields ?? [])).first { $0.id == id }
  let operation = row["operator"]?.policyText ?? ""
  return [
    field?.label ?? id, PolicyCondition.titles[operation] ?? operation,
    row["value"]?.policyText ?? "",
  ].joined(separator: " ")
}

/// 每层条件采用独立导航页，支持嵌套、取反、组合和类型化选值。
private struct ClassificationConditionEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State private var kind: String
  @State private var children: [DirectoryRow]
  @State private var fieldID: String
  @State private var operation: String
  @State private var entries: [String]
  @State private var failure = false
  let catalog: PolicyCatalog
  let types: [String]
  let sources: [String]
  let depth: Int
  let commit: (DirectoryRow) -> Void

  /// 识别旧字段和条件分组，只有用户确认后才向父节点返回。
  init(
    row: DirectoryRow, catalog: PolicyCatalog, types: [String], sources: [String], depth: Int,
    commit: @escaping (DirectoryRow) -> Void
  ) {
    self.catalog = catalog
    self.types = types
    self.sources = sources
    self.depth = depth
    self.commit = commit
    _kind = State(initialValue: PolicyCondition.kind(row))
    _children = State(initialValue: (try? PolicyCondition.children(row)) ?? [])
    let field = row["field"]?.policyText ?? catalog.choices(for: types).first?.id ?? ""
    _fieldID = State(initialValue: field)
    _operation = State(
      initialValue: row["operator"]?.policyText ?? catalog.fields.first { $0.id == field }?
        .operators.first ?? "")
    if case .array(let values) = row["value"] {
      _entries = State(initialValue: values.map(\.policyText))
    } else {
      _entries = State(initialValue: [row["value"]?.policyText ?? ""])
    }
  }

  private var fields: [PolicyField] { catalog.choices(for: types) }
  private var field: PolicyField? { fields.first { $0.id == fieldID } }

  /// 结构限制在新增时生效。禁止通过切换组合方式隐式丢失多个子项。
  var body: some View {
    ZStack {
      CinematicBackground()
      Form {
        Picker("匹配方式", selection: $kind) {
          if children.isEmpty { Text("单个条件").tag("field") }
          if depth <= catalog.limits.maxConditionDepth {
            Text("全部满足").tag("all")
            Text("任一满足").tag("any")
            if children.count <= 1 { Text("取反").tag("not") }
          }
        }
        .listRowBackground(NativeTheme.fieldFill)
        if kind == "field" { leaf } else { group }
      }
      .scrollContentBackground(.hidden)
      .scrollDismissesKeyboard(.interactively)
    }
    .navigationTitle("匹配条件").navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("应用") { save() }.tint(.primary).accessibilityIdentifier("policy-condition-save")
      }
    }
    .alert("请检查条件值、区间和分组", isPresented: $failure) { Button("好") {} }
  }

  /// 逐层编辑，保留兄弟节点和顺序。
  private var group: some View {
    Section("子条件") {
      ForEach(Array(children.enumerated()), id: \.offset) { index, child in
        NavigationLink {
          ClassificationConditionEditor(
            row: child, catalog: catalog, types: types, sources: sources, depth: depth + 1
          ) { if children.indices.contains(index) { children[index] = $0 } }
        } label: {
          Text(conditionLabel(child, catalog))
        }
        .listRowBackground(NativeTheme.fieldFill)
      }.onDelete { children.remove(atOffsets: $0) }.onMove {
        children.move(fromOffsets: $0, toOffset: $1)
      }
      if kind != "not" || children.isEmpty {
        NavigationLink("添加条件") {
          ClassificationConditionEditor(
            row: [:], catalog: catalog, types: types, sources: sources, depth: depth + 1
          ) { children.append($0) }
        }
        .listRowBackground(NativeTheme.fieldFill)
      }
    }
  }

  /// 退役字段只展示，明确改选后才能创建新值。
  @ViewBuilder private var leaf: some View {
    Picker(
      "字段",
      selection: Binding(
        get: { fieldID },
        set: { id in
          fieldID = id
          operation = fields.first { $0.id == id }?.operators.first ?? ""
          entries = [""]
        })
    ) {
      if field == nil { Text(fieldID.isEmpty ? "无可选字段" : fieldID).tag(fieldID) }
      ForEach(fields) { item in Text(item.group + " · " + item.label).tag(item.id) }
    }
    .accessibilityIdentifier("policy-condition-field")
    .listRowBackground(NativeTheme.fieldFill)
    if let field {
      Picker(
        "运算符",
        selection: Binding(
          get: { operation },
          set: { op in
            operation = op
            entries = op == "between" ? ["", ""] : [""]
          })
      ) {
        ForEach(field.operators, id: \.self) { op in Text(PolicyCondition.titles[op] ?? op).tag(op)
        }
      }
      .listRowBackground(NativeTheme.fieldFill)
      if !PolicyCondition.unary.contains(operation) { inputs(field) }
    } else {
      Text("字段已停用或不适用于所选类型，返回可保留原条件。")
        .listRowBackground(NativeTheme.fieldFill)
    }
  }

  /// 用独立输入框保存每个值，避免用逗号拆坏实际内容。
  private func inputs(_ field: PolicyField) -> some View {
    let options = field.options(for: sources)
    let many = PolicyCondition.multiple.contains(operation)
    return Section("条件值") {
      ForEach(0..<(operation == "between" ? 2 : entries.count), id: \.self) { index in
        let binding = Binding<String>(
          get: { entries.indices.contains(index) ? entries[index] : "" },
          set: { value in
            while entries.count <= index { entries.append("") }
            entries[index] = value
          })
        HStack {
          if field.valueType == "boolean" {
            Picker("值", selection: binding) {
              Text("请选择").tag("")
              Text("是").tag("true")
              Text("否").tag("false")
            }
          } else {
            let label = operation == "between" ? (index == 0 ? "起点" : "终点") : "值"
            Text(label).layoutPriority(1)
            if (field.allowCustomValues && field.valueType != "enum") || options.isEmpty {
              TextField("未设置", text: binding)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .accessibilityLabel(label)
                .accessibilityIdentifier("policy-condition-value-\(index)")
            } else {
              Spacer(minLength: 8)
            }
            if !options.isEmpty {
              Menu(
                options.first { $0.value.policyText == binding.wrappedValue }?.label
                  ?? (binding.wrappedValue.isEmpty ? "选择" : binding.wrappedValue)
              ) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                  Button(option.label) { binding.wrappedValue = option.value.policyText }
                }
              }
            }
          }
          if many && operation != "between" && entries.count > 1 {
            Button("移除") { entries.remove(at: index) }
          }
        }
        .listRowBackground(NativeTheme.fieldFill)
      }
      if many && operation != "between" {
        Button("添加值") { entries.append("") }
          .listRowBackground(NativeTheme.fieldFill)
      }
    }
  }

  /// 字段输入和完整递归结构都有效时才更新父级。
  private func save() {
    do {
      let result: DirectoryRow
      if kind == "field" {
        guard let field else { throw ClassificationFailure.invalid }
        result = try field.condition(operation: operation, entries: entries, sources: sources)
      } else {
        result = try PolicyCondition.group(kind, children)
      }
      guard
        try PolicyCondition.count(result, depth: depth, limit: catalog.limits.maxConditionDepth)
          <= catalog.limits.maxConditionsPerRule
      else { throw ClassificationFailure.invalid }
      commit(result)
      dismiss()
    } catch { failure = true }
  }
}
