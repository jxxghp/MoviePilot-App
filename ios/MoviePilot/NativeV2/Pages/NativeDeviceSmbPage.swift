import Foundation
import MoviePilotCore
import Security
import SwiftUI

/// 只在本机保存的 NAS 地址；凭据与服务端登录使用不同的 Keychain 服务。
private struct DeviceSmbSource: Codable, Identifiable, Sendable {
  var id = UUID()
  var name = ""
  var host = ""
  var port = ""
  var share = ""
  var root = ""
  var domain = ""
  var username = ""
}

/// 以本机共享根为基准的只读目录条目。
private struct DeviceSmbEntry: Decodable, Identifiable, Sendable {
  let name: String
  let path: String
  let isDirectory: Bool
  let size: UInt64

  /// 同一共享下用相对路径定位目录条目。
  var id: String { path }
}

/// 原生库的单次回执；读取路径与播放资源使用同一错误合同。
private struct DeviceSmbReply: Decodable, Sendable {
  let status: String
  let entries: [DeviceSmbEntry]?
  let url: URL?
  let token: String?
  let code: String?
}

/// 设备共享后台操作及本机凭据。此逻辑无需 MoviePilot 会话。
private enum DeviceSmbClient {
  private static let storageService = "org.moviepilot.device-smb.v1"

  /// 从本机钥匙串读取源清单，区分无数据与设备锁定。
  static func load() throws -> [DeviceSmbCredential] {
    var query = record()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess, let data = item as? Data else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    return try JSONDecoder().decode([DeviceSmbCredential].self, from: data)
  }

  /// 以一个条目整体替换共享清单和密码；保存失败时原记录仍可读取。
  static func save(_ sources: [DeviceSmbCredential]) throws {
    let query = record()
    let attributes = [kSecValueData as String: try JSONEncoder().encode(sources)]
    let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if updated == errSecSuccess { return }
    guard updated == errSecItemNotFound else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(updated))
    }
    var item = query.merging(attributes) { _, new in new }
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let added = SecItemAdd(item as CFDictionary, nil)
    guard added == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(added))
    }
  }

  /// Rust 配置只在后台调用之间存活。
  static func request(
    _ operation: String, credential: DeviceSmbCredential? = nil, path: String = "",
    token: String = "", sourceID: UUID? = nil
  ) async -> DeviceSmbReply? {
    await Task.detached(priority: .userInitiated) {
      var json: [String: Any] = ["operation": operation]
      if let credential {
        let source = credential.source
        json["path"] = path
        json["source"] =
          [
            "id": source.id.uuidString, "host": source.host, "port": Int(source.port) ?? 0,
            "share": source.share, "root": source.root, "domain": source.domain,
            "username": source.username, "password": credential.password,
          ] as [String: Any]
      }
      if !token.isEmpty { json["token"] = token }
      if let sourceID { json["source_id"] = sourceID.uuidString }
      guard let data = try? JSONSerialization.data(withJSONObject: json),
        let input = String(data: data, encoding: .utf8)
      else { return nil }
      return input.withCString { pointer in
        guard let result = mp_device_smb_handle(pointer) else { return nil }
        defer { mp_device_smb_free(result) }
        return try? JSONDecoder().decode(
          DeviceSmbReply.self, from: Data(String(cString: result).utf8))
      }
    }.value
  }

  /// 返回不包含用户输入的存储查询。
  private static func record() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: storageService,
      kSecAttrAccount as String: "sources",
      kSecAttrSynchronizable as String: false,
    ]
  }
}

/// 同一 Keychain 条目中保存的共享和设备密码。
private struct DeviceSmbCredential: Identifiable, Codable, Sendable {
  var source: DeviceSmbSource
  var password = ""

  /// 编辑与删除都使用相同本机身份。
  var id: UUID { source.id }
}

/// 原生设备共享管理与浏览，保持与文件管理器相同的弹窗外观。
@MainActor
struct NativeDeviceSmbPage: View {
  @Environment(\.dismiss) private var dismiss
  @State private var sources: [DeviceSmbCredential] = []
  @State private var current: DeviceSmbCredential?
  @State private var editor: DeviceSmbCredential?
  @State private var removal: DeviceSmbCredential?
  @State private var path = ""
  @State private var entries: [DeviceSmbEntry] = []
  @State private var busy = false
  @State private var loaded = false
  @State private var error: String?
  @State private var generation = 0

  /// 源清单与当前目录使用统一导航和状态反馈。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        List {
          if let error {
            CinematicPanel(padding: 14, style: .subtle, showsShadow: false) {
              VStack(alignment: .leading, spacing: 10) {
                Text(error).font(.footnote).foregroundStyle(NativeTheme.warning)
                Button(L10n.text("重试")) { retry() }
                  .buttonStyle(.bordered)
                  .tint(NativeTheme.brand)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
          }
          if busy {
            CinematicPanel(padding: 14, style: .subtle, showsShadow: false) {
              ProgressView()
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
          }
          if let current {
            if !path.isEmpty {
              CinematicPanel(padding: 0, showsShadow: false) {
                Button {
                  browse(
                    current,
                    relativePath: path.split(separator: "/").dropLast().joined(separator: "/"))
                } label: {
                  Label(L10n.text("返回上级目录"), systemImage: "arrow.turn.up.left")
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(14)
              }
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
            }
            if entries.isEmpty, !busy, error == nil {
              CinematicPanel(padding: 14, style: .subtle, showsShadow: false) {
                Text(L10n.text("目录为空"))
                  .foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
            ForEach(entries) { entry in
              CinematicPanel(padding: 0, showsShadow: false) {
                Button {
                  if entry.isDirectory {
                    browse(current, relativePath: entry.path)
                  } else {
                    play(entry, from: current)
                  }
                } label: {
                  Label(entry.name, systemImage: entry.isDirectory ? "folder" : "play.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(14)
              }
              .accessibilityIdentifier("device-smb-entry-\(entry.name)")
              .disabled(busy || (!entry.isDirectory && !canPlay(entry.name)))
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
          } else {
            if sources.isEmpty, loaded {
              CinematicPanel(padding: 14, style: .subtle, showsShadow: false) {
                Text(L10n.text("尚未添加设备 SMB"))
                  .foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
            }
            ForEach(sources) { source in
              CinematicPanel(padding: 0, showsShadow: false) {
                Button {
                  browse(source, relativePath: "")
                } label: {
                  Label(source.source.name, systemImage: "externaldrive.connected.to.line.below")
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(14)
              }
              .swipeActions {
                Button(L10n.text("删除"), role: .destructive) { removal = source }
                Button(L10n.text("编辑")) { editor = source }.tint(NativeTheme.brand)
              }
              .contextMenu {
                Button(L10n.text("编辑")) { editor = source }
                Button(L10n.text("删除"), role: .destructive) { removal = source }
              }
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
              .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
          }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
      }
      .navigationTitle(current?.source.name ?? L10n.text("设备 SMB"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          if current == nil {
            Button(L10n.text("完成")) { dismiss() }
          } else {
            Button(L10n.text("共享")) { returnToSources() }
          }
        }
        ToolbarItem(placement: .primaryAction) {
          if current == nil, loaded {
            Button {
              editor = DeviceSmbCredential(source: DeviceSmbSource())
            } label: {
              Label(L10n.text("添加共享"), systemImage: "plus")
            }
            .accessibilityIdentifier("device-smb-add")
          }
        }
      }
      .sheet(item: $editor) { value in
        NativeDeviceSmbEditor(value: value, save: save)
      }
      .confirmationDialog(
        L10n.text("删除共享？"),
        isPresented: Binding(
          get: { removal != nil }, set: { if !$0 { removal = nil } }),
        titleVisibility: .visible, presenting: removal
      ) { source in
        Button(L10n.text("删除"), role: .destructive) { delete(source) }
      }
    }
    .nativeGlassSheet()
    .onAppear { if !loaded { load() } }
    .onDisappear { generation += 1 }
  }

  /// 读取设备存储，失败时保留可重试状态。
  private func load() {
    do {
      sources = try DeviceSmbClient.load()
      error = nil
      loaded = true
    } catch {
      self.error = L10n.text("无法读取设备共享")
    }
  }

  /// 只在 Keychain 保存成功后更新页面清单，并关闭旧参数关联的播放器。
  private func save(_ source: DeviceSmbCredential) throws {
    var next = try DeviceSmbClient.load()
    if let index = next.firstIndex(where: { $0.id == source.id }) {
      next[index] = source
    } else {
      next.append(source)
    }
    try DeviceSmbClient.save(next)
    sources = next
    Task { _ = await DeviceSmbClient.request("close_source", sourceID: source.id) }
  }

  /// 删除设备记录，已连接播放器和正在连接的请求会停止。
  private func delete(_ source: DeviceSmbCredential) {
    do {
      let next = try DeviceSmbClient.load().filter { $0.id != source.id }
      try DeviceSmbClient.save(next)
      sources = next
      error = nil
      Task { _ = await DeviceSmbClient.request("close_source", sourceID: source.id) }
    } catch {
      self.error = L10n.text("无法保存设备共享")
    }
  }

  /// 切回源清单，忽略以前导航产生的晚到响应。
  private func returnToSources() {
    generation += 1
    busy = false
    current = nil
    path = ""
    entries = []
    error = nil
  }

  /// 重试当前目录或读取本机共享清单。
  private func retry() {
    if let current { browse(current, relativePath: path) } else { load() }
  }

  /// 异步读取源和当前目录，快速切换时仅发布最后请求的结果。
  private func browse(_ source: DeviceSmbCredential, relativePath: String) {
    generation += 1
    let request = generation
    current = source
    path = relativePath
    entries = []
    busy = true
    error = nil
    Task {
      let response = await DeviceSmbClient.request("list", credential: source, path: relativePath)
      guard request == generation else { return }
      busy = false
      if let entries = response?.entries {
        self.entries = entries
      } else {
        error = message(for: response?.code)
      }
    }
  }

  /// 交给现有播放器并在播放关闭时回收这次连接。
  private func play(_ entry: DeviceSmbEntry, from source: DeviceSmbCredential) {
    guard !busy, canPlay(entry.name) else { return }
    generation += 1
    let request = generation
    busy = true
    error = nil
    Task {
      let response = await DeviceSmbClient.request("play", credential: source, path: entry.path)
      guard let url = response?.url, let token = response?.token else {
        guard request == generation else { return }
        busy = false
        error = message(for: response?.code)
        return
      }
      let stop: @MainActor () -> Void = {
        Task { _ = await DeviceSmbClient.request("close", token: token) }
      }
      guard request == generation else {
        stop()
        return
      }
      busy = false
      let kind: PlayableMediaKind =
        NativeMediaPlaybackLauncher.isAudioExtension((entry.name as NSString).pathExtension)
        ? .audio : .video
      if let result = NativeMediaPlaybackLauncher.shared.playDeviceSmb(
        url: url, fileName: entry.name, kind: kind,
        itemID: "local:smb:\(source.id.uuidString):\(entry.path)", onClose: stop)
      {
        stop()
        error = result
      }
    }
  }

  /// 仅打开原生播放器明确识别的音视频文件。
  private func canPlay(_ name: String) -> Bool {
    NativeMediaPlaybackLauncher.isPlayableMediaExtension((name as NSString).pathExtension)
      && (name as NSString).pathExtension.lowercased() != "strm"
  }

  /// 根据稳定的底层状态显示可操作的中文提示。
  private func message(for code: String?) -> String {
    switch code {
    case "authentication": L10n.text("无法登录共享，请检查账号、密码及共享权限。")
    case "not_found": L10n.text("共享名称或目录不存在。")
    case "invalid_path", "invalid_source": L10n.text("请检查主机、端口、共享名和目录。")
    default: L10n.text("无法读取设备共享，请检查网络连接后重试。")
    }
  }
}

/// 新增或编辑设备共享。短输入均位于对应标签右侧。
@MainActor
private struct NativeDeviceSmbEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State var value: DeviceSmbCredential
  @State private var message: String?
  let save: (DeviceSmbCredential) throws -> Void

  /// 复用文件页的玻璃弹窗、表单分组和右侧输入。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        Form {
          CinematicFormSection {
            textRow("名称", text: $value.source.name)
            CinematicFormDivider()
            textRow("主机", text: $value.source.host)
            CinematicFormDivider()
            textRow("端口", text: $value.source.port, placeholder: "445", keyboard: .numberPad)
            CinematicFormDivider()
            textRow("共享名称", text: $value.source.share)
            CinematicFormDivider()
            textRow("起始目录", text: $value.source.root)
          }
          CinematicFormSection {
            textRow("域", text: $value.source.domain)
            CinematicFormDivider()
            textRow("用户名", text: $value.source.username)
            CinematicFormDivider()
            CinematicFormRow {
              Text(L10n.text("密码"))
              Spacer()
              SecureField(L10n.text("选填"), text: $value.password)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(L10n.text("密码"))
                .accessibilityIdentifier("device-smb-password")
            }
          }
          if let message { Text(message).foregroundStyle(NativeTheme.warning) }
        }
        .scrollContentBackground(.hidden)
      }
      .navigationTitle(L10n.text("设备 SMB"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.text("取消")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(L10n.text("保存")) { submit() }
            .accessibilityIdentifier("device-smb-save")
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 输入框与标签同一行，并给辅助技术提供真实字段名称。
  private func textRow(
    _ title: String, text: Binding<String>, placeholder: String? = nil,
    keyboard: UIKeyboardType = .default
  ) -> some View {
    CinematicFormRow {
      Text(L10n.text(title))
      Spacer()
      TextField(placeholder ?? L10n.text(title), text: text)
        .keyboardType(keyboard)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .multilineTextAlignment(.trailing)
        .accessibilityLabel(L10n.text(title))
        .accessibilityIdentifier("device-smb-field-\(title)")
    }
  }

  /// 基本表单校验后原子保存，失败时保留输入便于重试。
  private func submit() {
    value.source.host = value.source.host.trimmingCharacters(in: .whitespacesAndNewlines)
    value.source.share = value.source.share.trimmingCharacters(in: .whitespacesAndNewlines)
    value.source.name = value.source.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let portText = value.source.port.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.source.host.isEmpty, !value.source.share.isEmpty,
      let port = UInt16(portText.isEmpty ? "445" : portText), port > 0
    else {
      message = L10n.text("请输入主机、有效端口和共享名称。")
      return
    }
    value.source.port = String(port)
    if value.source.name.isEmpty { value.source.name = value.source.share }
    do {
      try save(value)
      dismiss()
    } catch {
      message = L10n.text("无法保存设备共享")
    }
  }
}
