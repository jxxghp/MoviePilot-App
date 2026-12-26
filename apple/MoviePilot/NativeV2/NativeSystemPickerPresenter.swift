import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 经由系统相册选择器读取并压缩后的待上传图片载荷。
struct NativePickedPhoto: Sendable {
  let data: Data
  let fileName: String
  let mimeType: String
}

/// 统一原生系统选择器读取错误。
enum NativeSystemPickerError: Error {
  case missingImageRepresentation
}

/// 以 UIKit 原生控制器在任意页面或玻璃弹窗内串行呈现系统相册与文件选择器：
/// - 先收起键盘并按需等待来源 `Menu` 退场完成，避免菜单转场与跨进程系统选择器发生模态呈现冲突；
/// - 统一绕开嵌套 `.sheet` + `.nativeGlassSheet()` 上叠加 SwiftUI `.photosPicker` / `.fileImporter` 的响应死锁风险；
/// - 在取消、完成或下拉关闭全部路径中显式收口控制器所有权。
@MainActor
final class NativeSystemPickerPresenter: NSObject, ObservableObject,
  PHPickerViewControllerDelegate, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate
{
  private weak var activePicker: UIViewController?
  private var presentationTask: Task<Void, Never>?
  private var onPhotoSelectionStarted: (() -> Void)?
  private var onPhotoPicked: ((Result<NativePickedPhoto, Error>) -> Void)?
  private var onFilesPicked: (([URL]) -> Void)?

  /// 延迟等待来源菜单收起后呈现单张图片选择器。
  func presentPhotoPicker(
    waitForMenuDismissal: Bool = true,
    onSelectionStarted: @escaping () -> Void,
    completion: @escaping (Result<NativePickedPhoto, Error>) -> Void
  ) {
    guard activePicker == nil, presentationTask == nil else { return }
    onPhotoSelectionStarted = onSelectionStarted
    onPhotoPicked = completion
    prepareAndPresent(waitForMenuDismissal: waitForMenuDismissal) { [weak self] in
      guard let self else { return nil }
      var config = PHPickerConfiguration(photoLibrary: .shared())
      config.selectionLimit = 1
      config.filter = .images
      config.preferredAssetRepresentationMode = .current
      let picker = PHPickerViewController(configuration: config)
      picker.delegate = self
      return picker
    }
  }

  /// 呈现系统文件选择器；大图/本地视频/蓝光原盘应传 `asCopy: false` 避免整文件拷贝，小附件可传 `asCopy: true`。
  func presentFilePicker(
    contentTypes: [UTType],
    allowsMultipleSelection: Bool = false,
    asCopy: Bool,
    waitForMenuDismissal: Bool = false,
    completion: @escaping ([URL]) -> Void
  ) {
    guard activePicker == nil, presentationTask == nil else { return }
    onFilesPicked = completion
    prepareAndPresent(waitForMenuDismissal: waitForMenuDismissal) { [weak self] in
      guard let self else { return nil }
      let picker = UIDocumentPickerViewController(
        forOpeningContentTypes: contentTypes, asCopy: asCopy)
      picker.allowsMultipleSelection = allowsMultipleSelection
      picker.delegate = self
      return picker
    }
  }

  /// 宿主视图退场时取消尚未开始的延迟呈现任务，不影响已弹出的系统选择器。
  func cancelPendingPresentation() {
    presentationTask?.cancel()
    presentationTask = nil
    if activePicker == nil {
      clearCallbacks()
    }
  }

  /// 先收起输入法并等待来源菜单与当前转场彻底空闲，再由顶层控制器呈现系统选择器。
  private func prepareAndPresent(
    waitForMenuDismissal: Bool,
    build: @escaping () -> UIViewController?
  ) {
    UIApplication.shared.sendAction(
      #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    presentationTask = Task { @MainActor [weak self] in
      defer { self?.presentationTask = nil }
      // 菜单来源需留出完整的退场动画周期，避免与系统选择器同时占用呈现栈；普通按钮仍做一拍让出。
      let initialDelay: Duration = waitForMenuDismissal ? .milliseconds(200) : .milliseconds(40)
      try? await Task.sleep(for: initialDelay)
      guard !Task.isCancelled, let self else { return }

      var readyPresenter: UIViewController?
      for _ in 0..<25 {
        if let presenter = Self.topPresentingViewController(),
          presenter.viewIfLoaded?.window != nil,
          !presenter.isBeingPresented,
          !presenter.isBeingDismissed,
          presenter.transitionCoordinator == nil,
          presenter.presentedViewController == nil
        {
          readyPresenter = presenter
          break
        }
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return }
      }

      guard let presenter = readyPresenter, let picker = build() else {
        clearCallbacks()
        return
      }
      picker.presentationController?.delegate = self
      activePicker = picker
      presenter.present(picker, animated: true)
    }
  }

  /// 查找当前活跃场景中真正承载页面或弹窗的顶层控制器，跳过助手穿透悬浮窗。
  private static func topPresentingViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene =
      scenes.first { $0.activationState == .foregroundActive }
      ?? scenes.first { $0.activationState == .foregroundInactive }
      ?? scenes.first
    guard
      let window = activeScene?.windows.first(where: {
        $0.isKeyWindow && !($0 is NativeAgentPetPassthroughWindow)
      })
        ?? activeScene?.windows.first(where: {
          !$0.isHidden && !($0 is NativeAgentPetPassthroughWindow)
        })
    else { return nil }
    var current = window.rootViewController
    while let presented = current?.presentedViewController {
      current = presented
    }
    return current
  }

  /// 清理本次选择器所有权与回调引用。
  private func clearState() {
    activePicker = nil
    clearCallbacks()
  }

  /// 仅清理回调闭包，供等待超时或页面退场时复用。
  private func clearCallbacks() {
    onPhotoSelectionStarted = nil
    onPhotoPicked = nil
    onFilesPicked = nil
  }

  /// 在后台线程读取系统提供的临时图片副本并压缩为 JPEG，避免大图解码阻塞主线程。
  nonisolated private static func readPickedPhoto(from url: URL)
    -> Result<NativePickedPhoto, Error>
  {
    do {
      let values = try url.resourceValues(forKeys: [.isRegularFileKey])
      guard values.isRegularFile == true else {
        return .failure(NativeSystemPickerError.missingImageRepresentation)
      }
      let data = try Data(contentsOf: url)
      guard !data.isEmpty else {
        return .failure(NativeSystemPickerError.missingImageRepresentation)
      }
      let compressed = UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data
      return .success(
        NativePickedPhoto(
          data: compressed,
          fileName: "photo_\(Int(Date().timeIntervalSince1970)).jpg",
          mimeType: "image/jpeg"
        ))
    } catch {
      return .failure(error)
    }
  }

  /// 无论用户取消（空结果）还是选中图片，均由宿主立即收起 `PHPickerViewController`，防止界面滞留。
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    guard activePicker === picker else { return }
    let started = onPhotoSelectionStarted
    let callback = onPhotoPicked
    clearState()
    picker.dismiss(animated: true)
    guard let result = results.first else { return }
    started?()
    let provider = result.itemProvider
    guard
      let typeIdentifier = provider.registeredTypeIdentifiers.first(where: {
        UTType($0)?.conforms(to: .image) == true
      })
    else {
      callback?(.failure(NativeSystemPickerError.missingImageRepresentation))
      return
    }
    Task { @MainActor in
      let outcome = await Self.loadPickedPhoto(from: provider, typeIdentifier: typeIdentifier)
      callback?(outcome)
    }
  }

  /// 通过 `withCheckedContinuation` 桥接 `NSItemProvider` 文件回调，避免跨隔离域捕获主线程闭包。
  private static func loadPickedPhoto(
    from provider: NSItemProvider, typeIdentifier: String
  ) async -> Result<NativePickedPhoto, Error> {
    await withCheckedContinuation { continuation in
      provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
        let outcome: Result<NativePickedPhoto, Error>
        if let error {
          outcome = .failure(error)
        } else if let url {
          outcome = Self.readPickedPhoto(from: url)
        } else {
          outcome = .failure(NativeSystemPickerError.missingImageRepresentation)
        }
        continuation.resume(returning: outcome)
      }
    }
  }

  /// 文件选择完成后释放状态并回传全部选中 URL。
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
  {
    guard activePicker === controller else { return }
    let callback = onFilesPicked
    clearState()
    guard !urls.isEmpty else { return }
    callback?(urls)
  }

  /// 用户取消文件选择时立即清理状态，保证后续可再次打开选择器。
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard activePicker === controller else { return }
    clearState()
  }

  /// 用户通过下拉手势关闭系统选择器时同步释放所有权。
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    guard activePicker === presentationController.presentedViewController else { return }
    clearState()
  }
}
