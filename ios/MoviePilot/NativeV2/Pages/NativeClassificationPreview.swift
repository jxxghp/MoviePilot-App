import Foundation
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 从媒体搜索结果直接预览活动策略或未发布草稿，改变输入立即清空旧解释。
struct NativeClassificationPreview: View {
  let service: ClassificationService
  let draft: ClassificationPolicy
  let active: ClassificationPolicy
  let sources: [DirectoryRow]
  let types: [String]
  @State private var type: String
  @FocusState private var searching: Bool
  @State private var selectedSources: Set<String> = []
  @State private var keyword = ""
  @State private var useDraft = true
  @State private var items: [DirectoryRow] = []
  @State private var selection: Int?
  @State private var evaluation: PolicyEvaluation?
  @State private var request: UUID?
  @State private var message = ""

  /// 使用打开预览时的媒体类型及两份不可变策略快照。
  init(
    service: ClassificationService, draft: ClassificationPolicy, active: ClassificationPolicy,
    sources: [DirectoryRow], types: [String], initialType: String
  ) {
    self.service = service
    self.draft = draft
    self.active = active
    self.sources = sources
    self.types = types
    _type = State(initialValue: initialType)
  }

  /// 搜索按媒体类型透传来源，兼容未声明支持范围的扩展。
  private var sourceIDs: [String] {
    let allowed = type == "音乐" ? ["音乐", "music"] : ["电影", "电视剧", "movie", "tv", "media"]
    return Set(
      sources.compactMap { row -> String? in
        if case .array(let values) = row["media_types"], !values.isEmpty,
          !values.contains(where: { allowed.contains($0.policyText.lowercased()) })
        {
          return nil
        }
        return row["media_source"]?.policyText
      }
    ).filter { !$0.isEmpty }.sorted()
  }

  /// 明确区分搜索命中与分类结果，选择条目才执行预览。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          Picker("策略", selection: $useDraft) {
            Text("当前草稿").tag(true)
            Text("已发布").tag(false)
          }.pickerStyle(.segmented)
          Picker("类型", selection: $type) { ForEach(types, id: \.self) { Text($0) } }.pickerStyle(
            .segmented)
          HStack {
            if !sourceIDs.isEmpty {
              Menu {
                Button("全部来源") { selectedSources.removeAll() }
                ForEach(sourceIDs, id: \.self) { id in
                  Button {
                    if !selectedSources.insert(id).inserted { selectedSources.remove(id) }
                  } label: {
                    if selectedSources.contains(id) {
                      Label(id, systemImage: "checkmark")
                    } else {
                      Text(id)
                    }
                  }
                }
              } label: {
                Image(
                  systemName: selectedSources.isEmpty
                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
                )
              }.accessibilityLabel("媒体来源").accessibilityIdentifier("policy-preview-sources")
            }
            TextField("搜索媒体", text: $keyword).textFieldStyle(.roundedBorder).focused($searching)
              .submitLabel(.search).onSubmit(search)
              .accessibilityIdentifier("policy-preview-keyword")
            Button("搜索", action: search).disabled(
              request != nil || keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ).accessibilityIdentifier("policy-preview-search")
          }
          if request != nil { ProgressView() }
          if !message.isEmpty { Text(message).font(.footnote) }
          if let evaluation { result(evaluation) }
          ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            Button {
              selection = index
              evaluation = nil
              message = ""
              request = UUID()
            } label: {
              CinematicPanel {
                HStack {
                  VStack(alignment: .leading) {
                    Text(
                      item["title"]?.policyText ?? item["name"]?.policyText ?? item["media_id"]?
                        .policyText ?? "")
                    Text(item["media_source"]?.policyText ?? "").font(.caption).foregroundStyle(
                      .secondary)
                  }
                  Spacer()
                  Image(systemName: selection == index ? "checkmark.circle.fill" : "play.circle")
                }
              }
            }.buttonStyle(.plain).accessibilityIdentifier("policy-preview-item-\(index)")
          }
        }
        .frame(maxWidth: NativeDeviceLayout.isIPad ? 840 : 740, alignment: .leading)
        .padding(.horizontal, NativeDeviceLayout.isIPad ? 24 : CinematicStyle.margin)
        .padding(.top, 14)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity)
      }
    }.navigationTitle("媒体预览").navigationBarTitleDisplayMode(.inline)
      .onChange(of: keyword) { _ in reset() }.onChange(of: type) { _ in
        selectedSources.removeAll()
        reset()
      }
      .onChange(of: selectedSources) { _ in reset() }
      .onChange(of: useDraft) { _ in
        evaluation = nil
        message = ""
        request = selection == nil ? nil : UUID()
      }
      .task(id: request) { [request] in
        if let request, !Task.isCancelled { await execute(request) }
      }
  }

  /// 结果包含路径、实际生效值、附加标签、退化原因与逐项命中解释。
  private func result(_ value: PolicyEvaluation) -> some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Text(
          [
            "complete": "已完成", "partial": "部分事实缺失", "invalid_policy": "策略无效",
            "not_evaluated": "未求值",
          ][value.result.state] ?? value.result.state
        ).font(.headline)
        Text("推荐 · " + path(value.result.recommended)).accessibilityIdentifier(
          "policy-preview-recommended")
        Text("生效 · " + path(value.result.effective))
        if !value.result.labels.isEmpty { Text(value.result.labels.joined(separator: "、")) }
        ForEach(Array(value.warnings.enumerated()), id: \.offset) { _, warning in
          Text(warning["message"]?.policyText ?? "").font(.footnote)
        }
        ForEach(Array(value.trace.enumerated()), id: \.offset) { _, trace in
          DisclosureGroup((trace.matched ? "命中 · " : "未命中 · ") + ruleName(trace.ruleID)) {
            ForEach(Array(trace.conditions.enumerated()), id: \.offset) { _, row in
              Text(explanation(row)).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 以预览模式查找实际规则名称。
  private func ruleName(_ id: String) -> String {
    (useDraft ? draft : active).rules.first { $0.id == id }?.name ?? id
  }

  /// 路径为空时明确展示未分类。
  private func path(_ item: PolicyEvaluation.Selection?) -> String {
    guard let item, !item.categoryPath.isEmpty else { return "未分类" }
    return item.categoryPath.joined(separator: "/")
      + (item.ruleID.map { " · " + ruleName($0) } ?? "")
  }

  /// 拼接期望值和实际值用于定位条件不命中原因。
  private func explanation(_ row: DirectoryRow) -> String {
    let op = row["operator"]?.policyText ?? ""
    return [
      row["matched"] == .flag(true) ? "✓" : "×", row["field"]?.policyText ?? "",
      PolicyCondition.titles[op] ?? op, row["expected"]?.policyText ?? "", "实际值",
      row["actual"]?.policyText ?? "",
    ].joined(separator: " ")
  }

  /// 输入变化使迟到的搜索和预览全部失效。
  private func reset() {
    request = nil
    items = []
    selection = nil
    evaluation = nil
    message = ""
  }

  /// 开始新的搜索并清除旧选择。
  private func search() {
    guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    searching = false
    reset()
    request = UUID()
  }

  /// 只接受同一次请求的结果。
  private func execute(_ token: UUID) async {
    defer { if token == request { request = nil } }
    do {
      if let selection, items.indices.contains(selection) {
        let value = try await service.preview(
          PolicyPreview(media: items[selection], type: type, policy: useDraft ? draft : nil))
        guard token == request else { return }
        evaluation = value
      } else {
        let values = try await service.search(
          title: keyword.trimmingCharacters(in: .whitespacesAndNewlines), type: type,
          sources: selectedSources.isEmpty ? sourceIDs : selectedSources.sorted())
        guard token == request else { return }
        items = values
        if values.isEmpty { message = "未找到匹配媒体" }
      }
    } catch { if token == request { message = "未能完成请求，请检查条件后重试" } }
  }
}
