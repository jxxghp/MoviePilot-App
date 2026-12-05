import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生高级系统设置页：对应原 Web 核心与高级系统参数（网络代理、元数据域名、性能缓存与更新日志），支持单次增量保存至 `POST /api/v1/system/env`。
@MainActor
struct NativeSystemSettingsPage: View {
  let session: NativeSession

  @State private var loaded = NativeSystemEnvSnapshot()
  @State private var draft = NativeSystemEnvSnapshot()
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var isSaving = false
  @State private var attempt = 0
  @State private var feedback: NativeSettingsFeedback?
  @State private var serverUpdateStatus: NativeSystemUpdateStatus?
  @State private var showServerUpdate = false
  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore

  /// 连续渐变背景、弱化层次分组玻璃卡（网络与代理、媒体与元数据、性能订阅、更新与日志）与原生保存按钮。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let feedback {
            feedbackBanner(feedback)
          }
          if isLoading && !loaded.isLoaded {
            systemSettingsSkeleton
              .transition(.opacity)
          } else if loadFailed && !loaded.isLoaded {
            failureCard
          } else {
            networkSection
            recognitionSection
            performanceAndSubscribeSection
            runtimeSection
          }
        }
        .frame(maxWidth: 820)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await load(forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-settings-scroll")
    }
    .navigationTitle("高级系统设置")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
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
        .disabled(!hasChanges || isSaving || !loaded.isLoaded)
        .accessibilityIdentifier("native-settings-save")
      }
    }
    .task(id: attempt) { await load(forceRefresh: attempt > 0) }
    .task { await loadServerUpdateStatus() }
    .onChange(of: scenePhase) { phase in
      if phase == .active {
        Task { await loadServerUpdateStatus() }
      }
    }
    .sheet(
      isPresented: $showServerUpdate,
      onDismiss: { Task { await loadServerUpdateStatus() } }
    ) {
      NativeServerUpdateSheet(session: session)
    }
  }

  /// 当前草稿相对已载入快照是否存在变更。
  private var hasChanges: Bool { draft != loaded }

  /// 高级系统设置加载期间与 4 大分组垂直输入框节奏 1:1 对齐的占位骨架。
  private var systemSettingsSkeleton: some View {
    let sections: [(title: String, fieldRows: Int, toggleRows: Int)] = [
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
                VStack(alignment: .leading, spacing: 6) {
                  NativeSkeletonBlock(width: 96, height: 13, cornerRadius: 4)
                  NativeSkeletonBlock(height: 36, cornerRadius: 10)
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

  /// 统一文本输入配置行（无内嵌边框，与设置页分组列表 1:1 对齐）。
  private func textSettingRow(
    title: String,
    placeholder: String,
    text: Binding<String>,
    isURL: Bool = true,
    id: String
  ) -> some View {
    HStack(spacing: 12) {
      Text(title)
        .font(.body)
        .foregroundStyle(.primary)
        .layoutPriority(1)
      Spacer(minLength: 8)
      TextField(
        placeholder,
        text: text,
        prompt: Text(placeholder).foregroundColor(.secondary.opacity(0.7))
      )
      .textFieldStyle(.plain)
      .font(.subheadline)
      .foregroundStyle(.primary)
      .multilineTextAlignment(.trailing)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .keyboardType(isURL ? .URL : .default)
      .accessibilityIdentifier(id)
    }
    .frame(minHeight: 30)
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

  /// 1. 网络与代理高级配置（对应原高级设置「网络」）。
  private var networkSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      mutedSectionHeader("网络与代理")
      CinematicPanel {
        VStack(spacing: 14) {
          textSettingRow(
            title: "网络代理服务器",
            placeholder: "http://127.0.0.1:7890",
            text: $draft.proxyHost,
            id: "native-settings-proxy-host"
          )
          rowDivider
          textSettingRow(
            title: "GitHub 加速代理",
            placeholder: "https://gh-proxy.com/",
            text: $draft.githubProxy,
            id: "native-settings-github-proxy"
          )
          rowDivider
          textSettingRow(
            title: "PIP 镜像源",
            placeholder: "https://pypi.tuna.tsinghua.edu.cn/simple",
            text: $draft.pipProxy,
            id: "native-settings-pip-proxy"
          )
          rowDivider
          textSettingRow(
            title: "外网访问域名",
            placeholder: "https://mp.example.com",
            text: $draft.appDomain,
            id: "native-settings-app-domain"
          )
          rowDivider
          toggleSettingRow("启用 DoH 域名解析", isOn: $draft.dohEnable, id: "native-settings-doh-enable")
          if draft.dohEnable {
            rowDivider
            textSettingRow(
              title: "DoH 解析服务器",
              placeholder: "1.0.0.1,1.1.1.1,9.9.9.9",
              text: $draft.dohResolvers,
              isURL: false,
              id: "native-settings-doh-resolvers"
            )
            rowDivider
            textSettingRow(
              title: "DoH 生效域名",
              placeholder: "api.themoviedb.org,api.github.com",
              text: $draft.dohDomains,
              isURL: false,
              id: "native-settings-doh-domains"
            )
          }
        }
      }
    }
  }

  /// 2. 媒体识别与元数据高级配置（对应原高级设置「媒体」）。
  private var recognitionSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      mutedSectionHeader("媒体与元数据")
      CinematicPanel {
        VStack(spacing: 14) {
          menuSettingRow(
            title: "主识别来源",
            value: draft.recognizeSource == "douban" ? "豆瓣" : "TheMovieDB",
            options: [("themoviedb", "TheMovieDB"), ("douban", "豆瓣")],
            selection: $draft.recognizeSource,
            id: "native-settings-recognize-source"
          )
          if policyStore.isResourceSearchEnabled {
            rowDivider
            menuSettingRow(
              title: "搜索数据源",
              value: draft.searchSource == "douban" ? "豆瓣" : "TheMovieDB",
              options: [("themoviedb", "TheMovieDB"), ("douban", "豆瓣")],
              selection: $draft.searchSource,
              id: "native-settings-search-source"
            )
          }
          rowDivider
          textSettingRow(
            title: "TheMovieDB API 域名",
            placeholder: "api.themoviedb.org",
            text: $draft.tmdbApiDomain,
            id: "native-settings-tmdb-api-domain"
          )
          rowDivider
          textSettingRow(
            title: "TheMovieDB 图片域名",
            placeholder: "image.tmdb.org",
            text: $draft.tmdbImageDomain,
            id: "native-settings-tmdb-image-domain"
          )
          rowDivider
          toggleSettingRow(
            "刮削跟随 TheMovieDB 语言",
            isOn: $draft.scrapFollowTmdb,
            id: "native-settings-scrap-follow-tmdb"
          )
          rowDivider
          toggleSettingRow(
            "优先使用识别插件",
            isOn: $draft.recognizePluginFirst,
            id: "native-settings-recognize-plugin-first"
          )
          rowDivider
          toggleSettingRow(
            "启用 Fanart 扩展图片",
            isOn: $draft.fanartEnable,
            id: "native-settings-fanart-enable"
          )
          rowDivider
          toggleSettingRow(
            "Bangumi 数据与图片代理",
            isOn: $draft.bangumiProxyEnable,
            id: "native-settings-bangumi-proxy"
          )
          rowDivider
          toggleSettingRow(
            "共享媒体识别缓存",
            isOn: $draft.mediaRecognizeShare,
            id: "native-settings-recognize-share"
          )
        }
      }
    }
  }

  /// 3. 性能、订阅与同步高级参数。
  private var performanceAndSubscribeSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      mutedSectionHeader("性能、订阅与同步")
      CinematicPanel {
        VStack(spacing: 14) {
          if policyStore.isResourceSearchEnabled {
            menuSettingRow(
              title: "订阅模式",
              value: draft.subscribeMode == "rss" ? "RSS 订阅" : "站点爬虫",
              options: [("spider", "站点爬虫"), ("rss", "RSS 订阅")],
              selection: $draft.subscribeMode,
              id: "native-settings-subscribe-mode"
            )
            rowDivider
          }
          Stepper(value: $draft.subscribeRssInterval, in: 5...720, step: 5) {
            HStack {
              Text("订阅刷新周期").font(.subheadline).foregroundStyle(.primary.opacity(0.84))
              Spacer()
              Text("\(draft.subscribeRssInterval) 分钟")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
          }
          rowDivider
          Stepper(value: $draft.mediaServerSyncInterval, in: 1...48) {
            HStack {
              Text("媒体库同步周期").font(.subheadline).foregroundStyle(.primary.opacity(0.84))
              Spacer()
              Text("每 \(draft.mediaServerSyncInterval) 小时")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
          }
          if policyStore.isResourceSearchEnabled {
            rowDivider
            HStack {
              Text("种子标签").font(.subheadline).foregroundStyle(.primary.opacity(0.84))
              Spacer()
              TextField(
                "MOVIEPILOT",
                text: $draft.torrentTag,
                prompt: Text("MOVIEPILOT").foregroundColor(.secondary)
              )
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.trailing)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .frame(maxWidth: 160)
              .accessibilityIdentifier("native-settings-torrent-tag")
            }
          }
          rowDivider
          Stepper(value: $draft.transferThreads, in: 1...16) {
            HStack {
              Text("文件整理并发线程").font(.subheadline).foregroundStyle(.primary.opacity(0.84))
              Spacer()
              Text("\(draft.transferThreads) 线程")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
          }
          rowDivider
          toggleSettingRow(
            "大内存模式",
            isOn: $draft.bigMemoryMode,
            id: "native-settings-big-memory"
          )
          rowDivider
          toggleSettingRow(
            "全局图片缓存",
            isOn: $draft.globalImageCache,
            id: "native-settings-image-cache"
          )
          rowDivider
          toggleSettingRow(
            "数据库 WAL 模式",
            isOn: $draft.dbWalEnable,
            id: "native-settings-db-wal"
          )
        }
      }
    }
  }

  /// 4. 更新、日志与服务端信息。
  private var runtimeSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      mutedSectionHeader("更新与日志")
      CinematicPanel {
        VStack(spacing: 14) {
          if policyStore.isResourceSearchEnabled {
            toggleSettingRow(
              "自动检查站点资源更新",
              isOn: $draft.autoUpdateResource,
              id: "native-settings-auto-update-resource"
            )
            rowDivider
          }
          toggleSettingRow(
            "自动检查主程序版本更新",
            isOn: $draft.moviePilotAutoUpdate,
            id: "native-settings-auto-update-app"
          )
          rowDivider
          Button {
            showServerUpdate = true
          } label: {
            HStack(spacing: 10) {
              Image(systemName: "arrow.down.circle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
              VStack(alignment: .leading, spacing: 2) {
                Text("服务器更新")
                  .font(.subheadline)
                  .foregroundStyle(.primary.opacity(0.84))
                Text(serverUpdateSubtitle)
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer(minLength: 0)
              Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-settings-server-update")
          rowDivider
          toggleSettingRow("调试模式", isOn: $draft.debug, id: "native-settings-debug")
          rowDivider
          menuSettingRow(
            title: "日志级别",
            value: draft.logLevel,
            options: ["DEBUG", "INFO", "WARNING", "ERROR"].map { ($0, $0) },
            selection: $draft.logLevel,
            id: "native-settings-log-level"
          )
          if !draft.timezone.isEmpty {
            rowDivider
            HStack {
              Text("服务端时区").font(.subheadline).foregroundStyle(.primary.opacity(0.84))
              Spacer()
              Text(draft.timezone).font(.caption).foregroundStyle(.secondary)
            }
          }
          if !draft.appVersion.isEmpty {
            rowDivider
            HStack {
              Text("后端版本").font(.subheadline).foregroundStyle(.primary.opacity(0.84))
              Spacer()
              Text(draft.appVersion)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
          }
        }
      }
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

  /// 从 `GET /api/v1/system/env` 读取受控白名单字段；命中页面缓存时静默复用，下拉刷新强制重拉。
  private func load(forceRefresh: Bool = false) async {
    let cacheKey = "systemSettings|env"
    if !forceRefresh,
      let cached: NativeSystemEnvSnapshot = NativePageDataCache.shared.get(
        cacheKey, session: session)
    {
      loaded = cached
      draft = cached
      isLoading = false
      loadFailed = false
      return
    }
    if !loaded.isLoaded { isLoading = true }
    loadFailed = false
    defer { isLoading = false }
    do {
      let endpoint = try APIEndpoint(path: ["system", "env"])
      let envelope = try await session.request(endpoint, as: NativeSystemEnvEnvelope.self).value
      try Task.checkCancellation()
      guard let raw = envelope.payload else {
        if !loaded.isLoaded { loadFailed = true }
        return
      }
      let snapshot = NativeSystemEnvSnapshot(raw: raw)
      loaded = snapshot
      draft = snapshot
      NativePageDataCache.shared.set(snapshot, for: cacheKey, session: session)
    } catch is CancellationError {
      return
    } catch {
      if !loaded.isLoaded { loadFailed = true }
    }
  }

  /// 服务器更新入口副标题，完全跟随服务端状态，不在客户端本地判断版本。
  private var serverUpdateSubtitle: String {
    serverUpdateStatus?.entrySummary ?? "检查服务端版本与更新"
  }

  /// 自动读取服务端后台检查结果；读取失败时保持静默，入口仍可打开查看原因。
  private func loadServerUpdateStatus() async {
    do {
      serverUpdateStatus = try await NativeSystemUpdateAPI.status(session: session)
    } catch is CancellationError {
      return
    } catch {
      return
    }
  }

  /// 仅将已修改的白名单字段单次提交到 `POST /api/v1/system/env`，不自动重试。
  private func save() async {
    guard hasChanges else { return }
    isSaving = true
    defer { isSaving = false }
    let delta = draft.changedPayload(relativeTo: loaded)
    guard !delta.isEmpty else { return }
    do {
      let body = try JSONSerialization.data(withJSONObject: delta)
      let endpoint = try APIEndpoint(path: ["system", "env"], method: .post, body: body)
      try await session.perform(endpoint)
      try Task.checkCancellation()
      loaded = draft
      NativePageDataCache.shared.set(draft, for: "systemSettings|env", session: session)
      NativeGlobalImageSettingsStore.shared.applySystemEnvUpdate(
        globalImageCache: draft.globalImageCache,
        tmdbImageDomain: draft.tmdbImageDomain,
        bangumiProxyEnable: draft.bangumiProxyEnable,
        for: session
      )
      feedback = NativeSettingsFeedback(isError: false, message: "系统设置已保存。")
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeSettingsFeedback(isError: true, message: "保存系统设置失败，请稍后重试。")
    }
  }
}

/// 设置保存反馈载体。
private struct NativeSettingsFeedback {
  let isError: Bool
  let message: String
}

/// `GET /api/v1/system/env` 响应包装，兼容 `{success, data}` 包装与已解包对象格式。
private struct NativeSystemEnvEnvelope: Decodable, Sendable {
  let payload: NativeSystemEnvRaw?

  /// 优先解码标准 `data` 负载，兼容历史扁平对象格式。
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if container.contains(.data) {
      payload = try container.decodeIfPresent(NativeSystemEnvRaw.self, forKey: .data)
    } else {
      payload = try NativeSystemEnvRaw(from: decoder)
    }
  }

  private enum CodingKeys: String, CodingKey {
    case data
  }
}

/// 兼容后端环境配置可能以布尔或字符串返回的宽容解码辅助。
private struct NativeFlexibleBool: Decodable, Sendable {
  let value: Bool

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let flag = try? container.decode(Bool.self) {
      value = flag
    } else if let text = try? container.decode(String.self) {
      value = ["true", "1", "yes", "on", "release", "dev"].contains(
        text.trimmingCharacters(in: .whitespaces).lowercased())
    } else if let number = try? container.decode(Int.self) {
      value = number != 0
    } else {
      value = false
    }
  }
}

/// 兼容后端环境配置可能以整数、浮点或数字字符串返回的宽容解码辅助。
private struct NativeFlexibleInt: Decodable, Sendable {
  let value: Int

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let number = try? container.decode(Int.self) {
      value = number
    } else if let double = try? container.decode(Double.self) {
      value = Int(double.rounded())
    } else if let text = try? container.decode(String.self),
      let parsed = Int(text.trimmingCharacters(in: .whitespaces))
    {
      value = parsed
    } else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "无法解析整型设置项")
    }
  }
}

/// `GET /api/v1/system/env` 非敏感白名单解码结构体（覆盖网络代理、元数据、性能缓存与更新日志）。
private struct NativeSystemEnvRaw: Decodable, Sendable {
  // 网络与代理
  let proxyHost: String?
  let githubProxy: String?
  let pipProxy: String?
  let appDomain: String?
  let dohEnable: NativeFlexibleBool?
  let dohResolvers: String?
  let dohDomains: String?

  // 媒体与元数据
  let recognizeSource: String?
  let searchSource: String?
  let tmdbApiDomain: String?
  let tmdbImageDomain: String?
  let scrapFollowTmdb: NativeFlexibleBool?
  let recognizePluginFirst: NativeFlexibleBool?
  let fanartEnable: NativeFlexibleBool?
  let bangumiProxyEnable: NativeFlexibleBool?
  let mediaRecognizeShare: NativeFlexibleBool?

  // 性能、订阅与同步
  let subscribeMode: String?
  let subscribeRssInterval: NativeFlexibleInt?
  let torrentTag: String?
  let mediaServerSyncInterval: NativeFlexibleInt?
  let transferThreads: NativeFlexibleInt?
  let bigMemoryMode: NativeFlexibleBool?
  let globalImageCache: NativeFlexibleBool?
  let dbWalEnable: NativeFlexibleBool?

  // 更新与日志
  let autoUpdateResource: NativeFlexibleBool?
  let moviePilotAutoUpdate: NativeFlexibleBool?
  let debug: NativeFlexibleBool?
  let logLevel: String?
  let timezone: String?
  let appVersion: String?

  /// 仅解码允许在移动端展示的非敏感环境键。
  private enum CodingKeys: String, CodingKey {
    case proxyHost = "PROXY_HOST"
    case githubProxy = "GITHUB_PROXY"
    case pipProxy = "PIP_PROXY"
    case appDomain = "APP_DOMAIN"
    case dohEnable = "DOH_ENABLE"
    case dohResolvers = "DOH_RESOLVERS"
    case dohDomains = "DOH_DOMAINS"

    case recognizeSource = "RECOGNIZE_SOURCE"
    case searchSource = "SEARCH_SOURCE"
    case tmdbApiDomain = "TMDB_API_DOMAIN"
    case tmdbImageDomain = "TMDB_IMAGE_DOMAIN"
    case scrapFollowTmdb = "SCRAP_FOLLOW_TMDB"
    case recognizePluginFirst = "RECOGNIZE_PLUGIN_FIRST"
    case fanartEnable = "FANART_ENABLE"
    case bangumiProxyEnable = "BANGUMI_PROXY_ENABLE"
    case mediaRecognizeShare = "MEDIA_RECOGNIZE_SHARE"

    case subscribeMode = "SUBSCRIBE_MODE"
    case subscribeRssInterval = "SUBSCRIBE_RSS_INTERVAL"
    case torrentTag = "TORRENT_TAG"
    case mediaServerSyncInterval = "MEDIASERVER_SYNC_INTERVAL"
    case transferThreads = "TRANSFER_THREADS"
    case bigMemoryMode = "BIG_MEMORY_MODE"
    case globalImageCache = "GLOBAL_IMAGE_CACHE"
    case dbWalEnable = "DB_WAL_ENABLE"

    case autoUpdateResource = "AUTO_UPDATE_RESOURCE"
    case moviePilotAutoUpdate = "MOVIEPILOT_AUTO_UPDATE"
    case debug = "DEBUG"
    case logLevel = "LOG_LEVEL"
    case timezone = "TZ"
    case appVersion = "VERSION"
  }
}

/// 可对比差异的设置草稿快照。
private struct NativeSystemEnvSnapshot: Equatable {
  var isLoaded = false

  // 网络与代理
  var proxyHost = ""
  var githubProxy = ""
  var pipProxy = ""
  var appDomain = ""
  var dohEnable = false
  var dohResolvers = ""
  var dohDomains = ""

  // 媒体与元数据
  var recognizeSource = "themoviedb"
  var searchSource = "themoviedb"
  var tmdbApiDomain = "api.themoviedb.org"
  var tmdbImageDomain = "image.tmdb.org"
  var scrapFollowTmdb = true
  var recognizePluginFirst = false
  var fanartEnable = false
  var bangumiProxyEnable = false
  var mediaRecognizeShare = true

  // 性能、订阅与同步
  var subscribeMode = "spider"
  var subscribeRssInterval = 30
  var torrentTag = "MOVIEPILOT"
  var mediaServerSyncInterval = 6
  var transferThreads = 1
  var bigMemoryMode = false
  var globalImageCache = true
  var dbWalEnable = false

  // 更新与日志
  var autoUpdateResource = true
  var moviePilotAutoUpdate = false
  var debug = false
  var logLevel = "INFO"
  var timezone = ""
  var appVersion = ""

  /// 默认空草稿。
  init() {}

  /// 从后端非敏感字段构造已载入快照。
  init(raw: NativeSystemEnvRaw) {
    isLoaded = true

    proxyHost = raw.proxyHost ?? ""
    githubProxy = raw.githubProxy ?? ""
    pipProxy = raw.pipProxy ?? ""
    appDomain = raw.appDomain ?? ""
    dohEnable = raw.dohEnable?.value ?? false
    dohResolvers = raw.dohResolvers ?? ""
    dohDomains = raw.dohDomains ?? ""

    recognizeSource = raw.recognizeSource ?? "themoviedb"
    searchSource = raw.searchSource ?? "themoviedb"
    tmdbApiDomain = raw.tmdbApiDomain ?? "api.themoviedb.org"
    tmdbImageDomain = raw.tmdbImageDomain ?? "image.tmdb.org"
    scrapFollowTmdb = raw.scrapFollowTmdb?.value ?? true
    recognizePluginFirst = raw.recognizePluginFirst?.value ?? false
    fanartEnable = raw.fanartEnable?.value ?? false
    bangumiProxyEnable = raw.bangumiProxyEnable?.value ?? false
    mediaRecognizeShare = raw.mediaRecognizeShare?.value ?? true

    subscribeMode = raw.subscribeMode ?? "spider"
    subscribeRssInterval = min(max(raw.subscribeRssInterval?.value ?? 30, 5), 720)
    torrentTag = raw.torrentTag ?? "MOVIEPILOT"
    mediaServerSyncInterval = min(max(raw.mediaServerSyncInterval?.value ?? 6, 1), 48)
    transferThreads = min(max(raw.transferThreads?.value ?? 1, 1), 16)
    bigMemoryMode = raw.bigMemoryMode?.value ?? false
    globalImageCache = raw.globalImageCache?.value ?? true
    dbWalEnable = raw.dbWalEnable?.value ?? false

    autoUpdateResource = raw.autoUpdateResource?.value ?? true
    moviePilotAutoUpdate = raw.moviePilotAutoUpdate?.value ?? false
    debug = raw.debug?.value ?? false
    logLevel = (raw.logLevel ?? "INFO").uppercased()
    timezone = raw.timezone ?? ""
    appVersion = raw.appVersion ?? ""
  }

  /// 生成仅含用户本次变更键的增量 JSON 字典。
  func changedPayload(relativeTo baseline: Self) -> [String: Any] {
    var payload: [String: Any] = [:]

    if proxyHost != baseline.proxyHost {
      payload["PROXY_HOST"] = proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if githubProxy != baseline.githubProxy {
      payload["GITHUB_PROXY"] = githubProxy.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if pipProxy != baseline.pipProxy {
      payload["PIP_PROXY"] = pipProxy.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if appDomain != baseline.appDomain {
      payload["APP_DOMAIN"] = appDomain.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if dohEnable != baseline.dohEnable { payload["DOH_ENABLE"] = dohEnable }
    if dohResolvers != baseline.dohResolvers {
      payload["DOH_RESOLVERS"] = dohResolvers.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if dohDomains != baseline.dohDomains {
      payload["DOH_DOMAINS"] = dohDomains.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    if recognizeSource != baseline.recognizeSource { payload["RECOGNIZE_SOURCE"] = recognizeSource }
    if searchSource != baseline.searchSource { payload["SEARCH_SOURCE"] = searchSource }
    if tmdbApiDomain != baseline.tmdbApiDomain {
      payload["TMDB_API_DOMAIN"] = tmdbApiDomain.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if tmdbImageDomain != baseline.tmdbImageDomain {
      payload["TMDB_IMAGE_DOMAIN"] = tmdbImageDomain.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if scrapFollowTmdb != baseline.scrapFollowTmdb {
      payload["SCRAP_FOLLOW_TMDB"] = scrapFollowTmdb
    }
    if recognizePluginFirst != baseline.recognizePluginFirst {
      payload["RECOGNIZE_PLUGIN_FIRST"] = recognizePluginFirst
    }
    if fanartEnable != baseline.fanartEnable { payload["FANART_ENABLE"] = fanartEnable }
    if bangumiProxyEnable != baseline.bangumiProxyEnable {
      payload["BANGUMI_PROXY_ENABLE"] = bangumiProxyEnable
    }
    if mediaRecognizeShare != baseline.mediaRecognizeShare {
      payload["MEDIA_RECOGNIZE_SHARE"] = mediaRecognizeShare
    }

    if subscribeMode != baseline.subscribeMode { payload["SUBSCRIBE_MODE"] = subscribeMode }
    if subscribeRssInterval != baseline.subscribeRssInterval {
      payload["SUBSCRIBE_RSS_INTERVAL"] = subscribeRssInterval
    }
    if torrentTag != baseline.torrentTag {
      payload["TORRENT_TAG"] = torrentTag.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if mediaServerSyncInterval != baseline.mediaServerSyncInterval {
      payload["MEDIASERVER_SYNC_INTERVAL"] = mediaServerSyncInterval
    }
    if transferThreads != baseline.transferThreads {
      payload["TRANSFER_THREADS"] = transferThreads
    }
    if bigMemoryMode != baseline.bigMemoryMode { payload["BIG_MEMORY_MODE"] = bigMemoryMode }
    if globalImageCache != baseline.globalImageCache {
      payload["GLOBAL_IMAGE_CACHE"] = globalImageCache
    }
    if dbWalEnable != baseline.dbWalEnable { payload["DB_WAL_ENABLE"] = dbWalEnable }

    if autoUpdateResource != baseline.autoUpdateResource {
      payload["AUTO_UPDATE_RESOURCE"] = autoUpdateResource
    }
    if moviePilotAutoUpdate != baseline.moviePilotAutoUpdate {
      payload["MOVIEPILOT_AUTO_UPDATE"] = moviePilotAutoUpdate
    }
    if debug != baseline.debug { payload["DEBUG"] = debug }
    if logLevel != baseline.logLevel { payload["LOG_LEVEL"] = logLevel }
    return payload
  }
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
    let ver = Self.formattedVersion(currentVersion)
    switch state {
    case "available":
      return "\(ver) · 有可用更新"
    case "downloading":
      return "正在下载更新 \(progress ?? 0)%"
    case "ready":
      return "待安装 · \(Self.formattedVersion(version))"
    case "installing":
      return "正在安装更新…"
    case "failed":
      return "更新失败 · 点击查看"
    default:
      return "\(ver) · 已是最新"
    }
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

/// 服务器更新半屏面板：主程序（后端 + 前端）与站点资源两张卡，操作全部转交服务端。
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
  @State private var expandedNotes: Set<String> = []

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let toast {
            banner(toast, isError: false)
          }
          if isLoading && status == nil {
            HStack(spacing: 8) {
              ProgressView()
              Text("正在读取服务端更新状态…").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          } else if let status {
            summaryCard(status)
            packageCard(
              title: "主程序",
              subtitle: "后端与配套前端",
              item: status.applicationUpdate,
              fallbackState: status.state
            )
            if policyStore.isResourceSearchEnabled {
              packageCard(
                title: "站点资源",
                subtitle: "认证资源与索引资源",
                item: status.resourcesUpdate,
                fallbackState: "idle"
              )
            }
            if status.supportsBatchUpdate == true, batchVisible(status) {
              VStack(spacing: 6) {
                Button {
                  handleBatch(status)
                } label: {
                  Text(batchReady(status) ? "立即重启安装" : "全部下载")
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(busyLabel != nil)
                if batchReady(status) {
                  Text("重启期间服务会短暂中断，完成后自动恢复新版本。")
                    .font(.caption2)
                    .foregroundStyle(NativeTheme.warning)
                }
              }
            }
            if isDownloading(status) {
              CinematicPanel {
                VStack(alignment: .leading, spacing: 8) {
                  HStack {
                    Text("总进度").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("\(status.progress ?? 0)%")
                      .font(.caption)
                      .foregroundStyle(Color.accentColor)
                  }
                  ProgressView(value: Double(status.progress ?? 0), total: 100)
                  Text("\(byteText(status.downloadedBytes)) / \(byteText(status.totalBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                  Button("下载中 \(status.progress ?? 0)%") {}
                    .buttonStyle(.bordered)
                    .disabled(true)
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            Text("状态来自服务端检查结果；下载与安装均由服务端执行，安装会重启服务并短暂断连。")
              .font(.caption2)
              .foregroundStyle(.secondary)
          } else if let errorMessage {
            VStack(alignment: .leading, spacing: 8) {
              banner(errorMessage, isError: true)
              Button("重试") {
                Task { await reload(showLoading: true) }
              }
              .buttonStyle(.bordered)
            }
          }
        }
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 16)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .navigationTitle("服务器更新")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("完成") { dismiss() }
        }
      }
      .task { await reload(showLoading: true) }
      .onDisappear { pollTask?.cancel() }
      .alert("确认安装更新？", isPresented: installAlertBinding) {
        Button("取消", role: .cancel) { confirmTarget = nil }
        Button("重启并安装", role: .destructive) {
          if let target = confirmTarget {
            Task { await install(target) }
          }
        }
      } message: {
        Text(
          confirmTarget == "all" && policyStore.isResourceSearchEnabled
            ? "将重启服务并一次性安装主程序与站点资源更新，重启期间会短暂断连。"
            : "将重启服务并安装所选更新，重启期间会短暂断连。"
        )
      }
    }
  }

  private var installAlertBinding: Binding<Bool> {
    Binding(
      get: { confirmTarget != nil },
      set: { if !$0 { confirmTarget = nil } }
    )
  }

  /// 顶部服务端状态卡：当前版本、上次检查时间与服务端自动检查开关。
  private func summaryCard(_ status: NativeSystemUpdateStatus) -> some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Circle().fill(NativeTheme.success).frame(width: 8, height: 8)
          Text("MoviePilot 服务器").font(.subheadline.weight(.medium))
          Spacer(minLength: 0)
          statusBadge(status.state)
          Button {
            Task { await check() }
          } label: {
            Image(systemName: "arrow.clockwise")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
              .frame(minWidth: 32, minHeight: 32)
          }
          .buttonStyle(.plain)
          .disabled(busyLabel != nil)
          .accessibilityIdentifier("native-server-update-refresh")
        }
        Text(NativeSystemUpdateStatus.formattedVersion(status.currentVersion))
          .font(.title2.weight(.bold))
          .monospacedDigit()
        HStack {
          Text("上次检查：\(formatTime(status.checkedAt))")
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
          Text(status.autoUpdate == true ? "服务端自动检查已开启" : "服务端自动检查未开启")
            .font(.caption)
            .foregroundStyle(status.autoUpdate == true ? Color.accentColor : .secondary)
        }
        if let error = status.error, !error.isEmpty {
          Text(error).font(.caption).foregroundStyle(NativeTheme.danger)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 单类更新卡：版本行、下载进度与按服务端状态切换的操作按钮。
  private func packageCard(
    title: String,
    subtitle: String,
    item: NativeSystemUpdateItem?,
    fallbackState: String
  ) -> some View {
    let state = itemState(item, fallback: fallbackState)
    return CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.medium))
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
          statusBadge(state)
        }
        VStack(spacing: 6) {
          if item?.type == "resources" {
            versionRow(
              "认证资源",
              versionText(current: item?.currentAuthVersion, target: item?.authVersion)
            )
            versionRow(
              "索引资源",
              versionText(current: item?.currentIndexerVersion, target: item?.indexerVersion)
            )
          } else {
            versionRow("后端", versionText(current: item?.currentVersion, target: item?.version))
            versionRow("配套前端", frontendText(item))
          }
        }
        if let notes = item?.releaseNotes, !notes.isEmpty {
          Button {
            toggleNotes(item?.type ?? "application")
          } label: {
            HStack {
              Text("更新内容").font(.caption).foregroundStyle(.secondary)
              Spacer(minLength: 0)
              Image(
                systemName: notesExpanded(item?.type ?? "application")
                  ? "chevron.up" : "chevron.down"
              )
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-server-update-notes-\(item?.type ?? "application")")
          if notesExpanded(item?.type ?? "application") {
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
        if state == "downloading" {
          ProgressView(value: Double(item?.progress ?? 0), total: 100)
          Text(
            "\(byteText(item?.downloadedBytes)) / \(byteText(item?.totalBytes)) · \(item?.progress ?? 0)%"
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        if state == "failed", let message = item?.error, !message.isEmpty {
          Text(message).font(.caption).foregroundStyle(NativeTheme.danger)
        }
        actionButton(state: state, item: item)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 按状态渲染唯一主操作，按钮文案与服务端状态保持一致。
  @ViewBuilder
  private func actionButton(state: String, item: NativeSystemUpdateItem?) -> some View {
    if state == "available" {
      Button {
        Task { await download(target: targetOf(item), label: downloadLabel(item)) }
      } label: {
        Text(downloadLabel(item)).frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      .disabled(busyLabel != nil)
    } else if state == "downloading" {
      Button("下载中 \(item?.progress ?? 0)%") {}
        .buttonStyle(.bordered)
        .disabled(true)
    } else if state == "ready" {
      Button("安装（需重启）") { confirmTarget = targetOf(item) }
        .buttonStyle(.borderedProminent)
        .disabled(busyLabel != nil)
    } else if state == "installing" {
      Button("正在安装…") {}
        .buttonStyle(.bordered)
        .disabled(true)
    } else if state == "failed" {
      Button {
        Task { await download(target: targetOf(item), label: "重试下载") }
      } label: {
        Text("重试下载").frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      .disabled(busyLabel != nil)
    } else {
      Button {
        Task { await check() }
      } label: {
        Text("检查更新").frame(maxWidth: .infinity)
      }
      .buttonStyle(.bordered)
      .disabled(busyLabel != nil)
    }
  }

  private func itemState(_ item: NativeSystemUpdateItem?, fallback: String) -> String {
    item?.state ?? fallback
  }

  private func notesExpanded(_ type: String) -> Bool {
    expandedNotes.contains(type)
  }

  private func toggleNotes(_ type: String) {
    if expandedNotes.contains(type) {
      expandedNotes.remove(type)
    } else {
      expandedNotes.insert(type)
    }
  }

  private func statusBadge(_ state: String) -> some View {
    Text(stateLabel(state))
      .font(.caption.weight(.medium))
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(stateColor(state).opacity(0.16), in: Capsule())
      .foregroundStyle(stateColor(state))
  }

  private func versionRow(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Spacer(minLength: 0)
      Text(value).font(.caption.monospacedDigit())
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
    await run("检查更新") { try await NativeSystemUpdateAPI.check(session: session) }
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
    if !policyStore.isResourceSearchEnabled {
      return status.applicationUpdate?.state == "downloading"
    }
    return status.state == "downloading"
      || (status.updates ?? []).contains { $0.state == "downloading" }
  }

  private func batchReady(_ status: NativeSystemUpdateStatus) -> Bool {
    guard policyStore.isResourceSearchEnabled else { return false }
    let items = status.updates ?? []
    return !items.isEmpty && items.allSatisfy { $0.state == "ready" }
  }

  private func batchVisible(_ status: NativeSystemUpdateStatus) -> Bool {
    guard policyStore.isResourceSearchEnabled else { return false }
    let items = status.updates ?? []
    guard items.count >= 2 else { return false }
    return batchReady(status) || items.allSatisfy { $0.state == "available" }
  }

  private func handleBatch(_ status: NativeSystemUpdateStatus) {
    if batchReady(status) {
      confirmTarget = "all"
    } else {
      Task { await download(target: "all", label: "全部下载") }
    }
  }

  private func targetOf(_ item: NativeSystemUpdateItem?) -> String {
    item?.type == "resources" ? "resources" : "application"
  }

  private func downloadLabel(_ item: NativeSystemUpdateItem?) -> String {
    if let bytes = item?.totalBytes, bytes > 0 {
      return "下载更新 · \(byteText(bytes))"
    }
    return "下载更新"
  }

  private func frontendText(_ item: NativeSystemUpdateItem?) -> String {
    let frontend = item?.frontendVersion ?? ""
    return frontend.isEmpty ? "随主程序" : frontend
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
