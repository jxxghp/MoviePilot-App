import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 存储管理通用响应封包：允许在 `success == false` 时仍读取后端提示消息与附加数据。
struct NativeRawAPIEnvelope<Payload: Decodable & Sendable>: Decodable, Sendable {
  let success: Bool
  let message: String
  let data: Payload?

  private enum CodingKeys: String, CodingKey {
    case success, message, data
  }

  /// 宽松解码，避免 `data` 在失败响应中为空或结构差异导致整体解码崩溃。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    success = (try? c.decodeIfPresent(Bool.self, forKey: .success)) ?? false
    message = (try? c.decodeIfPresent(String.self, forKey: .message)) ?? ""
    data = try? c.decodeIfPresent(Payload.self, forKey: .data)
  }
}

/// 存储实例管理接口客户端：封装目录查询、元数据保存及统一管理动作。
enum NativeStorageManageAPI {
  /// 读取可选存储类型目录；旧服务端返回 404 时回退内置 7 种类型。
  @MainActor
  static func fetchCatalog(session: NativeSession) async -> [StorageCatalogItem] {
    do {
      let endpoint = try APIEndpoint(path: ["storage", "catalog"], responseContract: .payload)
      let items = try await session.request(
        endpoint,
        as: [StorageCatalogItem].self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      return items.isEmpty ? StorageCatalogItem.builtInFallback : items
    } catch {
      return StorageCatalogItem.builtInFallback
    }
  }

  /// 保存完整存储实例元数据（仅提交 `id` / `type` / `name`，绝不附带 `config`）。
  @MainActor
  static func saveInstances(
    _ storages: [StorageInstanceRecord],
    session: NativeSession
  ) async throws {
    let payloads = storages.map(\.metadataPayload)
    let body = try JSONEncoder().encode(payloads)
    let endpoint = try APIEndpoint(path: ["storage", "instances"], method: .post, body: body)
    try await session.perform(endpoint, requiring: PermissionRequirement(category: .admin))
  }

  /// 调用 `POST /api/v1/storage/manage` 执行单个存储实例的管理动作并保留业务提示文本。
  @MainActor
  static func manage<Payload: Decodable & Sendable>(
    target: String,
    action: String,
    params: [String: JSONValue] = [:],
    as type: Payload.Type = Payload.self,
    session: NativeSession
  ) async throws -> NativeRawAPIEnvelope<Payload> {
    let requestBody: [String: JSONValue] = [
      "target": .string(target),
      "action": .string(action),
      "params": .object(params),
    ]
    let body = try JSONEncoder().encode(requestBody)
    let endpoint = try APIEndpoint(
      path: ["storage", "manage"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    return try await session.request(
      endpoint,
      as: NativeRawAPIEnvelope<Payload>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value
  }

  /// 静默查询单个存储实例的容量信息；未配置或不支持时返回 nil。
  @MainActor
  static func fetchUsage(
    target: String,
    session: NativeSession
  ) async -> StorageUsageInfo? {
    guard
      let envelope = try? await manage(
        target: target,
        action: "usage",
        as: StorageUsageInfo.self,
        session: session
      ),
      envelope.success,
      let usage = envelope.data,
      usage.total > 0
    else {
      return nil
    }
    return usage
  }

  /// 格式化存储容量字节为可读文本。
  static func formatBytes(_ bytes: Double) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .binary
    formatter.allowedUnits = [.useTB, .useGB, .useMB, .useKB]
    return formatter.string(fromByteCount: Int64(max(0, bytes)))
  }
}

/// 通用二维码展示视图：自动识别图片地址（`data:image/...` 或图片 URL）与原始扫码文本（CoreImage 本地生成清晰点阵）。
@MainActor
struct NativeQRCodeDisplayView: View {
  let session: NativeSession
  let source: String
  var size: CGFloat = 200

  @State private var loadedImage: UIImage?
  @State private var isLoading = false

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(Color.white)
      if let loadedImage {
        Image(uiImage: loadedImage)
          .interpolation(.none)
          .resizable()
          .scaledToFit()
          .padding(14)
      } else if isLoading {
        ProgressView()
          .tint(.gray)
      } else {
        VStack(spacing: 8) {
          Image(systemName: "qrcode")
            .font(.system(size: 40))
            .foregroundStyle(.gray.opacity(0.6))
          Text("暂无二维码")
            .font(.caption)
            .foregroundStyle(.gray)
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
    .task(id: source) {
      await resolveQRCodeImage()
    }
  }

  /// 若源字符串为图片 URI 或图片直链则异步拉取，否则使用 CoreImage 生成无锯齿二维码位图。
  private func resolveQRCodeImage() async {
    let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      loadedImage = nil
      return
    }
    if Self.looksLikeImageSource(trimmed) {
      isLoading = true
      defer { isLoading = false }
      if let asset = await NativeEntityIconLoader.loadImage(
        reference: trimmed,
        session: session,
        maximumPixelSize: Int(size * 3)
      ) {
        guard !Task.isCancelled else { return }
        loadedImage = asset.firstFrame
        return
      }
    }
    loadedImage = Self.generateQRCode(from: trimmed)
  }

  /// 判断来源是直接可解码图片还是需要生成二维码的链接/文本。
  private static func looksLikeImageSource(_ value: String) -> Bool {
    let lowered = value.lowercased()
    if lowered.hasPrefix("data:image/") {
      return true
    }
    if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
      if lowered.range(of: #"\.(png|jpe?g|gif|webp)(\?|$)"#, options: .regularExpression) != nil {
        return true
      }
      if lowered.contains("qrcode") && lowered.contains("img") {
        return true
      }
    }
    return false
  }

  /// 通过 CoreImage 生成高对比度无插值二维码。
  private static func generateQRCode(from content: String) -> UIImage? {
    let context = CIContext()
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(content.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
    guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
    return UIImage(cgImage: cgImage)
  }
}

// MARK: - 新增存储弹窗

/// 新增存储实例弹窗：支持从后端目录快速添加内置/扩展存储，或自定义存储类型与名称。
@MainActor
struct NativeStorageAddSheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let catalog: [StorageCatalogItem]
  let existingStorages: [StorageInstanceRecord]
  let onCreate: (StorageInstanceRecord, Bool) async -> String?

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var showsCustomForm = false
  @State private var customType = ""
  @State private var customName = ""
  @State private var isSubmitting = false
  @State private var errorMessage: String?

  /// 过滤已添加的本地存储和 Lite 不提供的内置类型。
  private var availableItems: [StorageCatalogItem] {
    StorageManagementHelper.availableCatalogItems(catalog: catalog, existing: existingStorages)
      .filter { !policyStore.policy.isLite || $0.type != "rclone" }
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

            if showsCustomForm {
              customStorageFormSection
            } else {
              catalogSelectionSection
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
      }
      .navigationTitle(showsCustomForm ? "新增自定义存储" : "新增存储")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(showsCustomForm ? "返回" : "取消") {
            if showsCustomForm {
              errorMessage = nil
              showsCustomForm = false
            } else {
              dismiss()
            }
          }
          .tint(.primary)
          .disabled(isSubmitting)
        }
        if showsCustomForm {
          ToolbarItem(placement: .confirmationAction) {
            Button {
              Task { await submitCustomStorage() }
            } label: {
              if isSubmitting {
                ProgressView().controlSize(.small).tint(.primary)
              } else {
                Text("创建").fontWeight(.semibold)
              }
            }
            .tint(.primary)
            .disabled(
              isSubmitting
                || customType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
          }
        }
      }
    }
    .nativeGlassSheet()
  }

  private var catalogSelectionSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("选择存储类型")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)

      let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
      LazyVGrid(columns: columns, spacing: 10) {
        ForEach(availableItems) { item in
          Button {
            Task { await createCatalogStorage(item) }
          } label: {
            CinematicPanel(padding: 14) {
              VStack(spacing: 10) {
                NativeBrandIcon(kind: .storage, type: item.type, size: 42, cornerRadius: 11)
                VStack(spacing: 3) {
                  Text(item.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                  Text(item.type)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
              }
              .frame(maxWidth: .infinity, minHeight: 88)
            }
          }
          .buttonStyle(.plain)
          .disabled(isSubmitting)
          .accessibilityIdentifier("native-storage-add-\(item.type)")
        }

        Button {
          customType = StorageManagementHelper.nextCustomType(
            existingTypes: existingStorages.map(\.type)
          )
          customName = StorageManagementHelper.uniqueName(
            base: "自定义存储",
            existingNames: existingStorages.map(\.name)
          )
          errorMessage = nil
          showsCustomForm = true
        } label: {
          CinematicPanel(padding: 14) {
            VStack(spacing: 10) {
              ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                  .fill(appearance.accentColor.opacity(0.16))
                Image(systemName: "plus.rectangle.on.folder")
                  .font(.system(size: 20, weight: .semibold))
                  .foregroundStyle(appearance.accentColor)
              }
              .frame(width: 42, height: 42)
              VStack(spacing: 3) {
                Text("自定义存储")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                Text("custom")
                  .font(.caption2.monospaced())
                  .foregroundStyle(.secondary)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 88)
          }
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
        .accessibilityIdentifier("native-storage-add-custom")
      }

      Text("添加远程存储后将立即保存实例并打开配置或授权界面。")
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
  }

  private var customStorageFormSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("自定义存储信息")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)

      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 6) {
            Text("存储类型标识（创建后不可修改）")
              .font(.footnote.weight(.medium))
              .foregroundStyle(.secondary)
            TextField("例如：custom1", text: $customType)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(.body.monospaced())
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)

          CinematicFormDivider()

          VStack(alignment: .leading, spacing: 6) {
            Text("显示名称")
              .font(.footnote.weight(.medium))
              .foregroundStyle(.secondary)
            TextField("例如：我的自定义存储", text: $customName)
              .font(.body)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }
      }
    }
  }

  /// 创建内置或目录存储实例，立即持久化并按需弹出配置页。
  private func createCatalogStorage(_ item: StorageCatalogItem) async {
    guard !isSubmitting else { return }
    isSubmitting = true
    errorMessage = nil
    defer { isSubmitting = false }
    let uniqueName = StorageManagementHelper.uniqueName(
      base: item.displayName,
      existingNames: existingStorages.map(\.name)
    )
    let id = StorageManagementHelper.makeInstanceID(for: item.type)
    let record = StorageInstanceRecord(id: id, type: item.type, name: uniqueName, config: [:])
    let shouldOpenConfig = item.type.lowercased() != "local"
    if let err = await onCreate(record, shouldOpenConfig) {
      errorMessage = err
    } else {
      dismiss()
    }
  }

  /// 创建自定义存储实例。
  private func submitCustomStorage() async {
    guard !isSubmitting else { return }
    let trimmedType = customType.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedType.isEmpty, !trimmedName.isEmpty else { return }
    isSubmitting = true
    errorMessage = nil
    defer { isSubmitting = false }
    let id = StorageManagementHelper.makeInstanceID(for: trimmedType)
    let record = StorageInstanceRecord(id: id, type: trimmedType, name: trimmedName, config: [:])
    if let err = await onCreate(record, false) {
      errorMessage = err
    } else {
      dismiss()
    }
  }
}

// MARK: - 重命名存储弹窗

/// 存储实例重命名弹窗（不触碰连接凭据与配置字典）。
@MainActor
struct NativeStorageRenameSheet: View {
  let storage: StorageInstanceRecord
  let onSaveName: (String) async -> String?

  @Environment(\.dismiss) private var dismiss
  @State private var draftName: String
  @State private var isSaving = false
  @State private var errorMessage: String?

  /// 初始化重命名草稿。
  init(storage: StorageInstanceRecord, onSaveName: @escaping (String) async -> String?) {
    self.storage = storage
    self.onSaveName = onSaveName
    _draftName = State(initialValue: storage.name)
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                  .font(.footnote)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                HStack {
                  Text("存储类型")
                    .font(.body)
                    .foregroundStyle(.secondary)
                  Spacer()
                  Text("\(storage.displayTypeLabel) (\(storage.type))")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 50)

                CinematicFormDivider()

                VStack(alignment: .leading, spacing: 6) {
                  Text("显示名称")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                  TextField("输入存储显示名称", text: $draftName)
                    .font(.body)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("重命名存储")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
            .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await commit() }
          } label: {
            if isSaving {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text("保存").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(isSaving || draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .nativeGlassSheet()
  }

  private func commit() async {
    let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    isSaving = true
    errorMessage = nil
    defer { isSaving = false }
    if let err = await onSaveName(trimmed) {
      errorMessage = err
    } else {
      dismiss()
    }
  }
}

// MARK: - 按类型分发的存储配置与授权弹窗

/// 存储配置与授权总弹窗：按提供方类型渲染本地/阿里云盘/115网盘/RClone/OpenList/AList/SMB/自定义表单。
@MainActor
struct NativeStorageConfigSheet: View {
  let session: NativeSession
  let storage: StorageInstanceRecord
  let onRename: (String) async -> String?
  let onCompleted: (String) -> Void

  var body: some View {
    switch storage.type.lowercased() {
    case "local":
      NativeLocalStorageInfoSheet(storage: storage, onRename: onRename)
    case "alipan":
      NativeAlipanAuthSheet(session: session, storage: storage, onCompleted: onCompleted)
    case "u115":
      NativeU115AuthSheet(session: session, storage: storage, onCompleted: onCompleted)
    case "rclone":
      NativeRcloneConfigSheet(session: session, storage: storage, onCompleted: onCompleted)
    case "alist", "alistgo":
      NativeAlistConfigSheet(session: session, storage: storage, onCompleted: onCompleted)
    case "smb":
      NativeSMBConfigSheet(session: session, storage: storage, onCompleted: onCompleted)
    default:
      NativeCustomStorageEditSheet(storage: storage, onRename: onRename)
    }
  }
}

/// 本地存储详情与重命名弹窗（本地存储无需连接参数）。
@MainActor
private struct NativeLocalStorageInfoSheet: View {
  let storage: StorageInstanceRecord
  let onRename: (String) async -> String?

  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  @State private var isSaving = false
  @State private var errorMessage: String?

  init(storage: StorageInstanceRecord, onRename: @escaping (String) async -> String?) {
    self.storage = storage
    self.onRename = onRename
    _name = State(initialValue: storage.name)
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                  .font(.footnote)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            CinematicPanel(padding: 14) {
              HStack(spacing: 12) {
                NativeBrandIcon(kind: .storage, type: "local", size: 40, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 4) {
                  Text("本地存储无需额外连接配置")
                    .font(.subheadline.weight(.semibold))
                  Text("直接使用 MoviePilot 宿主容器挂载的本地文件系统，可按需修改显示名称。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
            CinematicPanel(padding: 0) {
              VStack(alignment: .leading, spacing: 6) {
                Text("显示名称")
                  .font(.footnote.weight(.medium))
                  .foregroundStyle(.secondary)
                TextField("本地存储", text: $name)
                  .font(.body)
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 12)
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("本地存储")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭") { dismiss() }
            .tint(.primary)
            .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("保存") {
            Task {
              let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
              guard !trimmed.isEmpty else { return }
              isSaving = true
              errorMessage = nil
              defer { isSaving = false }
              if let err = await onRename(trimmed) {
                errorMessage = err
              } else {
                dismiss()
              }
            }
          }
          .fontWeight(.semibold)
          .tint(.primary)
          .disabled(
            isSaving
              || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || name.trimmingCharacters(in: .whitespacesAndNewlines) == storage.name
          )
        }
      }
    }
    .nativeGlassSheet()
  }
}

/// 自定义/第三方扩展存储编辑弹窗：类型只读，名称可编辑保存。
@MainActor
private struct NativeCustomStorageEditSheet: View {
  let storage: StorageInstanceRecord
  let onRename: (String) async -> String?

  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  @State private var isSaving = false
  @State private var errorMessage: String?

  init(storage: StorageInstanceRecord, onRename: @escaping (String) async -> String?) {
    self.storage = storage
    self.onRename = onRename
    _name = State(initialValue: storage.name)
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                  .font(.footnote)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                HStack {
                  Text("存储类型")
                    .font(.body)
                    .foregroundStyle(.secondary)
                  Spacer()
                  Text(storage.type)
                    .font(.body.monospaced())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                CinematicFormDivider()
                VStack(alignment: .leading, spacing: 6) {
                  Text("显示名称")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                  TextField("输入存储名称", text: $name)
                    .font(.body)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("自定义存储")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
            .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("保存") {
            Task {
              let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
              guard !trimmed.isEmpty else { return }
              isSaving = true
              errorMessage = nil
              defer { isSaving = false }
              if let err = await onRename(trimmed) {
                errorMessage = err
              } else {
                dismiss()
              }
            }
          }
          .fontWeight(.semibold)
          .tint(.primary)
          .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .nativeGlassSheet()
  }
}

/// 阿里云盘扫码授权弹窗：`generate_qrcode` + 每 3 秒轮询 `check_login` + `reset_config`。
@MainActor
private struct NativeAlipanAuthSheet: View {
  private struct QrPayload: Decodable, Sendable {
    let codeUrl: String?
    let codeContent: String?
  }

  private struct LoginStatusPayload: Decodable, Sendable {
    let status: String
    let tip: String

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      if let text = try? c.decode(String.self, forKey: .status) {
        status = text
      } else if let number = try? c.decode(Int.self, forKey: .status) {
        status = String(number)
      } else {
        status = ""
      }
      tip = (try? c.decodeIfPresent(String.self, forKey: .tip)) ?? ""
    }

    private enum CodingKeys: String, CodingKey { case status, tip }
  }

  let session: NativeSession
  let storage: StorageInstanceRecord
  let onCompleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var qrSource = ""
  @State private var statusTip = "正在获取阿里云盘登录二维码…"
  @State private var isError = false
  @State private var isSuccess = false
  @State private var isBusy = false
  @State private var authSessionToken = UUID()
  @State private var showsResetConfirm = false

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(spacing: 20) {
            NativeQRCodeDisplayView(session: session, source: qrSource, size: 220)
              .padding(.top, 8)

            CinematicPanel(padding: 14) {
              HStack(spacing: 10) {
                Image(
                  systemName: isSuccess
                    ? "checkmark.circle.fill"
                    : (isError ? "exclamationmark.triangle.fill" : "qrcode.viewfinder")
                )
                .foregroundStyle(
                  isSuccess
                    ? NativeTheme.success
                    : (isError ? NativeTheme.danger : appearance.accentColor)
                )
                Text(statusTip)
                  .font(.subheadline)
                  .foregroundStyle(.primary.opacity(0.9))
                Spacer(minLength: 0)
              }
            }

            HStack(spacing: 12) {
              Button {
                authSessionToken = UUID()
              } label: {
                Label("刷新二维码", systemImage: "arrow.clockwise")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.white)
                  .frame(maxWidth: .infinity, minHeight: 46)
                  .background(appearance.accentColor, in: RoundedRectangle(cornerRadius: 14))
              }
              .buttonStyle(.plain)
              .disabled(isBusy)

              Button(role: .destructive) {
                showsResetConfirm = true
              } label: {
                Label("重置配置", systemImage: "arrow.counterclockwise")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, minHeight: 46)
                  .background(
                    NativeTheme.danger.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 14)
                  )
              }
              .buttonStyle(.plain)
              .disabled(isBusy)
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("阿里云盘授权 · \(storage.name)")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("完成") { dismiss() }
            .tint(.primary)
        }
      }
      .alert("重置阿里云盘授权", isPresented: $showsResetConfirm) {
        Button("重置", role: .destructive) { Task { await resetConfig() } }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认清除「\(storage.name)」已保存的授权凭据吗？")
      }
      .task(id: authSessionToken) {
        await runQRCodeFlow()
      }
    }
    .nativeGlassSheet()
  }

  /// 生成二维码并每 3 秒轮询登录状态；视图消失或刷新时自动取消旧轮询任务。
  private func runQRCodeFlow() async {
    qrSource = ""
    statusTip = "正在获取阿里云盘登录二维码…"
    isError = false
    isSuccess = false
    do {
      let result = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "generate_qrcode",
        as: QrPayload.self,
        session: session
      )
      try Task.checkCancellation()
      guard result.success, let data = result.data else {
        isError = true
        statusTip = result.message.isEmpty ? "获取二维码失败，请重试。" : result.message
        return
      }
      let url = (data.codeUrl ?? data.codeContent ?? "").trimmingCharacters(
        in: .whitespacesAndNewlines)
      guard !url.isEmpty else {
        isError = true
        statusTip = "服务端未返回有效二维码地址。"
        return
      }
      qrSource = url
      statusTip = "请使用阿里云盘 App 扫描二维码完成授权。"

      while !Task.isCancelled {
        try await Task.sleep(nanoseconds: 3_000_000_000)
        try Task.checkCancellation()
        let check = try await NativeStorageManageAPI.manage(
          target: storage.reference,
          action: "check_login",
          as: LoginStatusPayload.self,
          session: session
        )
        try Task.checkCancellation()
        guard check.success, let payload = check.data else {
          isError = true
          statusTip = check.message.isEmpty ? "检查扫码状态失败。" : check.message
          return
        }
        if !payload.tip.isEmpty {
          statusTip = payload.tip
        }
        if payload.status == "LoginSuccess" {
          isSuccess = true
          isError = false
          onCompleted("阿里云盘「\(storage.name)」授权成功。")
          dismiss()
          return
        } else if payload.status == "WaitLogin" || payload.status == "ScanSuccess" {
          isError = false
          continue
        } else {
          isError = true
          if statusTip.isEmpty {
            statusTip = "二维码已过期，请点击刷新重试。"
          }
          return
        }
      }
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled else { return }
      isError = true
      statusTip = "请求阿里云盘授权服务失败，请稍后重试。"
    }
  }

  private func resetConfig() async {
    isBusy = true
    defer { isBusy = false }
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "reset_config",
        as: JSONValue.self,
        session: session
      )
      if res.success {
        onCompleted("已重置「\(storage.name)」配置。")
        dismiss()
      } else {
        isError = true
        statusTip = res.message.isEmpty ? "重置配置失败。" : res.message
      }
    } catch {
      isError = true
      statusTip = "重置配置失败，请稍后重试。"
    }
  }
}

/// 115 网盘 OAuth 授权弹窗：`generate_auth_url` + 跳转系统浏览器 + 每 2 秒轮询 `check_login` + `reset_config`。
@MainActor
private struct NativeU115AuthSheet: View {
  private struct AuthURLPayload: Decodable, Sendable {
    let authUrl: String
    let state: String?
  }

  private struct CheckLoginPayload: Decodable, Sendable {
    let status: Int
    let tip: String?

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      if let num = try? c.decode(Int.self, forKey: .status) {
        status = num
      } else if let str = try? c.decode(String.self, forKey: .status), let parsed = Int(str) {
        status = parsed
      } else {
        status = 0
      }
      tip = try? c.decodeIfPresent(String.self, forKey: .tip)
    }

    private enum CodingKeys: String, CodingKey { case status, tip }
  }

  let session: NativeSession
  let storage: StorageInstanceRecord
  let onCompleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var authURL: URL?
  @State private var statusTip = "正在获取 115 网盘授权链接…"
  @State private var isError = false
  @State private var isPolling = false
  @State private var isBusy = false
  @State private var pollToken: UUID?
  @State private var showsResetConfirm = false

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(spacing: 18) {
            CinematicPanel(padding: 16) {
              VStack(spacing: 12) {
                NativeBrandIcon(kind: .storage, type: "u115", size: 54, cornerRadius: 14)
                Text("115 网盘 OAuth 授权")
                  .font(.headline)
                Text("点击下方按钮跳转浏览器完成 115 账号授权，返回 App 后将自动同步授权结果。")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .multilineTextAlignment(.center)
              }
              .frame(maxWidth: .infinity)
            }

            CinematicPanel(padding: 14) {
              HStack(spacing: 10) {
                if isPolling {
                  ProgressView().controlSize(.small).tint(appearance.accentColor)
                } else {
                  Image(
                    systemName: isError
                      ? "exclamationmark.triangle.fill" : "link.circle.fill"
                  )
                  .foregroundStyle(isError ? NativeTheme.danger : appearance.accentColor)
                }
                Text(statusTip)
                  .font(.subheadline)
                  .foregroundStyle(.primary.opacity(0.9))
                Spacer(minLength: 0)
              }
            }

            VStack(spacing: 10) {
              Button {
                startOAuthAuthorization()
              } label: {
                Label("前往 115 授权登录", systemImage: "safari")
                  .font(.body.weight(.semibold))
                  .foregroundStyle(.white)
                  .frame(maxWidth: .infinity, minHeight: 50)
                  .background(appearance.accentColor, in: RoundedRectangle(cornerRadius: 15))
              }
              .buttonStyle(.plain)
              .disabled(authURL == nil || isBusy)

              HStack(spacing: 10) {
                Button {
                  Task { await fetchAuthURL() }
                } label: {
                  Label("重新获取链接", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(NativeTheme.chipFill, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)

                Button(role: .destructive) {
                  showsResetConfirm = true
                } label: {
                  Label("重置配置", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NativeTheme.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(
                      NativeTheme.danger.opacity(0.14),
                      in: RoundedRectangle(cornerRadius: 14)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("115 网盘授权 · \(storage.name)")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("完成") { dismiss() }
            .tint(.primary)
        }
      }
      .alert("重置 115 网盘授权", isPresented: $showsResetConfirm) {
        Button("重置", role: .destructive) { Task { await resetConfig() } }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认清除「\(storage.name)」已保存的授权凭据吗？")
      }
      .task {
        await fetchAuthURL()
      }
      .task(id: pollToken) {
        guard pollToken != nil else { return }
        await pollLoginStatus()
      }
    }
    .nativeGlassSheet()
  }

  private func fetchAuthURL() async {
    pollToken = nil
    isPolling = false
    isError = false
    statusTip = "正在获取 115 网盘授权链接…"
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "generate_auth_url",
        as: AuthURLPayload.self,
        session: session
      )
      guard !Task.isCancelled else { return }
      guard res.success, let raw = res.data?.authUrl, let url = URL(string: raw) else {
        isError = true
        statusTip = res.message.isEmpty ? "获取 115 授权链接失败。" : res.message
        return
      }
      authURL = url
      statusTip = "已准备就绪，请点击下方按钮打开 115 授权页面。"
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled else { return }
      isError = true
      statusTip = "获取 115 授权链接失败，请稍后重试。"
    }
  }

  private func startOAuthAuthorization() {
    guard let authURL else { return }
    isError = false
    statusTip = "等待 115 授权确认中…"
    openURL(authURL)
    pollToken = UUID()
  }

  /// 每 2 秒轮询 115 授权状态：`2` 成功，`-1` 失败/过期，`0`/`1` 等待。
  private func pollLoginStatus() async {
    isPolling = true
    defer { isPolling = false }
    while !Task.isCancelled {
      do {
        try await Task.sleep(nanoseconds: 2_000_000_000)
        try Task.checkCancellation()
        let res = try await NativeStorageManageAPI.manage(
          target: storage.reference,
          action: "check_login",
          as: CheckLoginPayload.self,
          session: session
        )
        try Task.checkCancellation()
        guard res.success, let data = res.data else { continue }
        if data.status == 2 {
          onCompleted("115 网盘「\(storage.name)」授权成功。")
          dismiss()
          return
        } else if data.status == -1 {
          isError = true
          statusTip = data.tip?.isEmpty == false ? data.tip! : "授权失败或已过期，请重新获取链接。"
          pollToken = nil
          return
        } else if let tip = data.tip, !tip.isEmpty {
          statusTip = tip
        }
      } catch is CancellationError {
        return
      } catch {
        continue
      }
    }
  }

  private func resetConfig() async {
    pollToken = nil
    isBusy = true
    defer { isBusy = false }
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "reset_config",
        as: JSONValue.self,
        session: session
      )
      if res.success {
        onCompleted("已重置「\(storage.name)」配置。")
        dismiss()
      } else {
        isError = true
        statusTip = res.message.isEmpty ? "重置配置失败。" : res.message
      }
    } catch {
      isError = true
      statusTip = "重置配置失败，请稍后重试。"
    }
  }
}

/// RClone 配置弹窗：配置文件路径 + 多行 INI 内容编辑器 + 重置/保存。
@MainActor
private struct NativeRcloneConfigSheet: View {
  let session: NativeSession
  let storage: StorageInstanceRecord
  let onCompleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var filepath: String
  @State private var content: String
  @State private var isSaving = false
  @State private var errorMessage: String?
  @State private var showsResetConfirm = false

  init(
    session: NativeSession,
    storage: StorageInstanceRecord,
    onCompleted: @escaping (String) -> Void
  ) {
    self.session = session
    self.storage = storage
    self.onCompleted = onCompleted
    let existingPath = storage.configString("filepath")
    _filepath = State(
      initialValue: existingPath.isEmpty
        ? StorageManagementHelper.defaultRcloneFilePath(for: storage.reference) : existingPath
    )
    _content = State(initialValue: storage.configString("content"))
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                  .font(.footnote)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(alignment: .leading, spacing: 6) {
                Text("配置文件路径")
                  .font(.footnote.weight(.medium))
                  .foregroundStyle(.secondary)
                TextField("/moviepilot/.config/rclone/rclone.conf", text: $filepath)
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
                  .font(.body.monospaced())
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 12)
            }

            VStack(alignment: .leading, spacing: 8) {
              Text("RClone INI 配置内容")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
              CinematicPanel(padding: 10) {
                TextEditor(text: $content)
                  .font(.footnote.monospaced())
                  .scrollContentBackground(.hidden)
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
                  .frame(minHeight: 260)
              }
            }

            Button(role: .destructive) {
              showsResetConfirm = true
            } label: {
              Label("重置配置", systemImage: "arrow.counterclockwise")
                .font(.body.weight(.semibold))
                .foregroundStyle(NativeTheme.danger)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                  NativeTheme.danger.opacity(0.12),
                  in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("RClone 配置 · \(storage.name)")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
            .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await saveConfig() }
          } label: {
            if isSaving {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text("保存").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(isSaving)
        }
      }
      .alert("重置 RClone 配置", isPresented: $showsResetConfirm) {
        Button("重置", role: .destructive) { Task { await resetConfig() } }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认清空「\(storage.name)」已保存的 RClone 配置吗？")
      }
    }
    .nativeGlassSheet()
  }

  private func saveConfig() async {
    isSaving = true
    errorMessage = nil
    defer { isSaving = false }
    let merged = StorageManagementHelper.buildRcloneConfig(
      base: storage.config,
      reference: storage.reference,
      filepath: filepath,
      content: content
    )
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "save_config",
        params: ["conf": .object(merged)],
        as: JSONValue.self,
        session: session
      )
      if res.success {
        onCompleted("已保存 RClone「\(storage.name)」配置。")
        dismiss()
      } else {
        errorMessage = res.message.isEmpty ? "保存 RClone 配置失败。" : res.message
      }
    } catch {
      errorMessage = "保存 RClone 配置失败，请稍后重试。"
    }
  }

  private func resetConfig() async {
    isSaving = true
    errorMessage = nil
    defer { isSaving = false }
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "reset_config",
        as: JSONValue.self,
        session: session
      )
      if res.success {
        onCompleted("已重置「\(storage.name)」配置。")
        dismiss()
      } else {
        errorMessage = res.message.isEmpty ? "重置配置失败。" : res.message
      }
    } catch {
      errorMessage = "重置配置失败，请稍后重试。"
    }
  }
}

/// OpenList (`alist`) 与 AList (`alistgo`) 配置弹窗：服务器地址 + 用户名/Token/访客认证切换。
@MainActor
private struct NativeAlistConfigSheet: View {
  let session: NativeSession
  let storage: StorageInstanceRecord
  let onCompleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var url: String
  @State private var loginMode: AlistLoginMode
  @State private var username: String
  @State private var password: String
  @State private var token: String
  @State private var isSaving = false
  @State private var errorMessage: String?
  @State private var showsResetConfirm = false

  init(
    session: NativeSession,
    storage: StorageInstanceRecord,
    onCompleted: @escaping (String) -> Void
  ) {
    self.session = session
    self.storage = storage
    self.onCompleted = onCompleted
    _url = State(initialValue: storage.configString("url"))
    _loginMode = State(initialValue: AlistLoginMode.infer(from: storage.config))
    _username = State(initialValue: storage.configString("username"))
    _password = State(initialValue: storage.configString("password"))
    _token = State(initialValue: storage.configString("token"))
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                  .font(.footnote)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                  Text("服务器地址")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                  TextField("http://127.0.0.1:5244", text: $url)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.body)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                CinematicFormDivider()

                VStack(alignment: .leading, spacing: 10) {
                  Text("登录方式")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                  Picker("登录方式", selection: $loginMode) {
                    ForEach(AlistLoginMode.allCases) { mode in
                      Text(mode.title).tag(mode)
                    }
                  }
                  .pickerStyle(.segmented)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if loginMode == .username {
                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text("用户名")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    TextField("admin", text: $username)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .font(.body)
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)

                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text("密码")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    SecureField("输入密码", text: $password)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .font(.body)
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                } else if loginMode == .token {
                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text("访问令牌 Token")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    SecureField("输入令牌", text: $token)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .font(.body)
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                }
              }
            }

            Button(role: .destructive) {
              showsResetConfirm = true
            } label: {
              Label("重置配置", systemImage: "arrow.counterclockwise")
                .font(.body.weight(.semibold))
                .foregroundStyle(NativeTheme.danger)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                  NativeTheme.danger.opacity(0.12),
                  in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("\(storage.displayTypeLabel) 配置 · \(storage.name)")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
            .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await saveConfig() }
          } label: {
            if isSaving {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text("保存").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(isSaving)
        }
      }
      .alert("重置 \(storage.displayTypeLabel) 配置", isPresented: $showsResetConfirm) {
        Button("重置", role: .destructive) { Task { await resetConfig() } }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认清空「\(storage.name)」已保存的连接凭据吗？")
      }
    }
    .nativeGlassSheet()
  }

  private func saveConfig() async {
    isSaving = true
    errorMessage = nil
    defer { isSaving = false }
    let merged = StorageManagementHelper.buildAlistConfig(
      base: storage.config,
      url: url,
      loginMode: loginMode,
      username: username,
      password: password,
      token: token
    )
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "save_config",
        params: ["conf": .object(merged)],
        as: JSONValue.self,
        session: session
      )
      if res.success {
        onCompleted("已保存「\(storage.name)」配置。")
        dismiss()
      } else {
        errorMessage = res.message.isEmpty ? "保存配置失败。" : res.message
      }
    } catch {
      errorMessage = "保存配置失败，请稍后重试。"
    }
  }

  private func resetConfig() async {
    isSaving = true
    errorMessage = nil
    defer { isSaving = false }
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "reset_config",
        as: JSONValue.self,
        session: session
      )
      if res.success {
        onCompleted("已重置「\(storage.name)」配置。")
        dismiss()
      } else {
        errorMessage = res.message.isEmpty ? "重置配置失败。" : res.message
      }
    } catch {
      errorMessage = "重置配置失败，请稍后重试。"
    }
  }
}

/// SMB 网络共享配置弹窗：主机、可选端口、单共享/多共享切换校验、账号密码与工作组域。
@MainActor
private struct NativeSMBConfigSheet: View {
  let session: NativeSession
  let storage: StorageInstanceRecord
  let onCompleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var host: String
  @State private var port: String
  @State private var multiShare: Bool
  @State private var share: String
  @State private var sharesText: String
  @State private var username: String
  @State private var password: String
  @State private var domain: String
  @State private var isSaving = false
  @State private var errorMessage: String?
  @State private var showsResetConfirm = false

  init(
    session: NativeSession,
    storage: StorageInstanceRecord,
    onCompleted: @escaping (String) -> Void
  ) {
    self.session = session
    self.storage = storage
    self.onCompleted = onCompleted
    _host = State(initialValue: storage.configString("host"))
    _port = State(initialValue: storage.configString("port"))
    let existingShares = storage.configStringArray("shares")
    _multiShare = State(initialValue: existingShares != nil)
    let fallbackShare = storage.configString("share")
    _share = State(
      initialValue: fallbackShare.isEmpty ? (existingShares?.first ?? "") : fallbackShare)
    _sharesText = State(
      initialValue: (existingShares ?? (fallbackShare.isEmpty ? [] : [fallbackShare])).joined(
        separator: "\n"
      )
    )
    _username = State(initialValue: storage.configString("username"))
    _password = State(initialValue: storage.configString("password"))
    _domain = State(initialValue: storage.configString("domain"))
  }

  private var sharesValidationError: String? {
    guard multiShare else { return nil }
    return StorageManagementHelper.parseAndValidateSMBShares(sharesText).error
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                  .font(.footnote)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                labeledField("服务器地址", placeholder: "192.168.1.100", text: $host)
                CinematicFormDivider()
                labeledField("端口（可选）", placeholder: "默认 445", text: $port, keyboard: .numberPad)
                CinematicFormDivider()
                Toggle("多共享模式", isOn: $multiShare)
                  .font(.body)
                  .tint(appearance.accentColor)
                  .padding(.horizontal, 16)
                  .frame(minHeight: 52)

                if multiShare {
                  CinematicFormDivider()
                  VStack(alignment: .leading, spacing: 6) {
                    Text("共享列表（每行一个共享名称）")
                      .font(.footnote.weight(.medium))
                      .foregroundStyle(.secondary)
                    TextEditor(text: $sharesText)
                      .font(.body.monospaced())
                      .scrollContentBackground(.hidden)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .frame(minHeight: 96)
                      .padding(8)
                      .background(
                        NativeTheme.chipFill,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                      )
                    if let sharesValidationError {
                      Text(sharesValidationError)
                        .font(.caption)
                        .foregroundStyle(NativeTheme.danger)
                    } else {
                      Text("多共享模式下根目录将按 /<共享名>/... 访问。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                } else {
                  CinematicFormDivider()
                  labeledField("共享名称", placeholder: "shared_folder", text: $share)
                }
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                labeledField("用户名", placeholder: "your_username", text: $username)
                CinematicFormDivider()
                VStack(alignment: .leading, spacing: 6) {
                  Text("密码")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                  SecureField("your_password", text: $password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                CinematicFormDivider()
                labeledField("工作组 / 域", placeholder: "WORKGROUP", text: $domain)
              }
            }

            Button(role: .destructive) {
              showsResetConfirm = true
            } label: {
              Label("重置配置", systemImage: "arrow.counterclockwise")
                .font(.body.weight(.semibold))
                .foregroundStyle(NativeTheme.danger)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                  NativeTheme.danger.opacity(0.12),
                  in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("SMB 配置 · \(storage.name)")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
            .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await saveConfig() }
          } label: {
            if isSaving {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text("保存").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(isSaving || sharesValidationError != nil)
        }
      }
      .alert("重置 SMB 配置", isPresented: $showsResetConfirm) {
        Button("重置", role: .destructive) { Task { await resetConfig() } }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认清空「\(storage.name)」已保存的 SMB 连接配置吗？")
      }
    }
    .nativeGlassSheet()
  }

  private func labeledField(
    _ label: String,
    placeholder: String,
    text: Binding<String>,
    keyboard: UIKeyboardType = .default
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label)
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
      TextField(placeholder, text: text)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(keyboard)
        .font(.body)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }

  private func saveConfig() async {
    guard sharesValidationError == nil else { return }
    isSaving = true
    errorMessage = nil
    defer { isSaving = false }
    let merged = StorageManagementHelper.buildSMBConfig(
      base: storage.config,
      host: host,
      port: port,
      multiShare: multiShare,
      share: share,
      sharesText: sharesText,
      username: username,
      password: password,
      domain: domain
    )
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "save_config",
        params: ["conf": .object(merged)],
        as: JSONValue.self,
        session: session
      )
      if res.success {
        onCompleted("已保存 SMB「\(storage.name)」配置。")
        dismiss()
      } else {
        errorMessage = res.message.isEmpty ? "保存 SMB 配置失败。" : res.message
      }
    } catch {
      errorMessage = "保存 SMB 配置失败，请稍后重试。"
    }
  }

  private func resetConfig() async {
    isSaving = true
    errorMessage = nil
    defer { isSaving = false }
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: storage.reference,
        action: "reset_config",
        as: JSONValue.self,
        session: session
      )
      if res.success {
        onCompleted("已重置「\(storage.name)」配置。")
        dismiss()
      } else {
        errorMessage = res.message.isEmpty ? "重置配置失败。" : res.message
      }
    } catch {
      errorMessage = "重置配置失败，请稍后重试。"
    }
  }
}
