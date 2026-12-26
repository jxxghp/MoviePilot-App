@preconcurrency import AVFoundation
import Foundation
import ImageIO
import MoviePilotCore
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// HTML 文件类型提示保留 MIME、扩展名和 capture，不能套用 SDK picker 的载荷上限。
struct PluginHTMLFilePanelOptions {
  /// capture 保留原始字符串，只有有效镜头偏好按 HTML 的 ASCII 大小写规则归一化。
  enum CaptureDirection: Equatable {
    case user, environment
  }

  let context: PluginHTMLFileInputContext
  let contentTypes: [UTType]
  let allowsImages: Bool
  let allowsMovies: Bool
  let hasUnknownAccept: Bool
  let captureDirection: CaptureDirection?

  /// accept 是系统选择提示；未知 token 保留可浏览入口而不是静默取消上传。
  init(context: PluginHTMLFileInputContext) {
    self.context = context
    captureDirection = context.capture.map { value in
      value.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }
        .elementsEqual("user".utf8) ? .user : .environment
    }
    let tokens = context.accept.split(separator: ",").map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }.filter { !$0.isEmpty }
    var types: [UTType] = []
    var unknown = false
    for token in tokens {
      let type: UTType?
      switch token {
      case "image/*": type = .image
      case "video/*": type = .movie
      // 系统图像 picker 不支持仅录音；WebKit 对 audio/* 同样使用电影表示。
      case "audio/*": type = .movie
      case "*/*": type = .item
      default:
        type =
          token.hasPrefix(".")
          ? UTType(filenameExtension: String(token.dropFirst()))
          : UTType(mimeType: token)
      }
      if let type {
        if !types.contains(type) { types.append(type) }
      } else {
        unknown = true
      }
    }
    hasUnknownAccept = unknown
    // 空或含未知类型时不能把文件范围悄悄收窄至已知子集。
    contentTypes = context.directory ? [.folder] : types.isEmpty || unknown ? [.item] : types
    allowsImages =
      tokens.isEmpty || unknown || types.contains { $0 == .item || $0.conforms(to: .image) }
    allowsMovies =
      tokens.isEmpty || unknown || types.contains { $0 == .item || $0.conforms(to: .movie) }
  }

  /// 精确音频等 capture 没有交集时仍使用相机实际支持的类型，不改写文档 accept 提示。
  func cameraMediaTypes(available: [String]) -> [String] {
    let matching = available.filter { identifier in
      guard let availableType = UTType(identifier) else { return false }
      return contentTypes.contains { $0.conforms(to: availableType) }
    }
    return matching.isEmpty ? available : matching
  }

  /// 镜头偏好不可用时采用另一实际镜头；没有 capture 的菜单相机默认使用后置。
  func cameraDevice(frontAvailable: Bool, rearAvailable: Bool)
    -> UIImagePickerController.CameraDevice?
  {
    if captureDirection == .user, frontAvailable { return .front }
    if rearAvailable { return .rear }
    return frontAvailable ? .front : nil
  }
}

/// provider 临时文件在回调内转存；文档 URL 的安全作用域保留到整个 WebView 所有者销毁。
/// 所有锁内状态只含 URL/布尔值，文件复制不使用整文件 Data 或 Base64。
final class PluginHTMLFileURLStore: @unchecked Sendable {
  private let lock = NSLock()
  private let root: URL
  private var securityScopes: [URL] = []

  /// 每个 WebView 有独立缓存目录，不能在一次 panel cleanup 时删除仍在上传的文件。
  init(root: URL? = nil) {
    self.root =
      root
      ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("mp-plugin-html-files", isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
  }

  /// store 的生命周期必须覆盖 WebView 及其在途消费；显式 cleanup 不清理已交付 URL。
  deinit {
    for url in securityScopes { url.stopAccessingSecurityScopedResource() }
    try? FileManager.default.removeItem(at: root)
  }

  /// 直接返回原文档 URL，并保持其访问授权，目录由 WebKit 自行展开。
  func retainDocument(_ url: URL) throws -> URL {
    guard url.isFileURL else { throw Failure.invalidURL }
    let accessed = url.startAccessingSecurityScopedResource()
    if accessed {
      lock.lock()
      securityScopes.append(url)
      lock.unlock()
    }
    return url
  }

  /// loadFileRepresentation 的 URL 仅在回调有效，必须在回调返回前完成磁盘复制。
  func copyProviderFile(_ url: URL, suggestedName: String? = nil) throws -> URL {
    guard url.isFileURL else { throw Failure.invalidURL }
    let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let candidate = suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? url.lastPathComponent
    var filename = URL(fileURLWithPath: candidate).lastPathComponent
    if filename.isEmpty || filename == "." || filename == ".." { filename = "file" }
    if URL(fileURLWithPath: filename).pathExtension.isEmpty, !url.pathExtension.isEmpty {
      filename += "." + url.pathExtension
    }
    let destination = directory.appendingPathComponent(filename)
    try FileManager.default.copyItem(at: url, to: destination)
    return destination
  }

  /// 相机照片直接编码到文件 URL，保留原 UIImage 的 EXIF 朝向。
  func writeCameraImage(_ image: UIImage) throws -> URL {
    guard let cgImage = image.cgImage else { throw Failure.missingRepresentation }
    let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("image.jpg")
    guard
      let output = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw Failure.missingRepresentation }
    CGImageDestinationAddImage(
      output, cgImage,
      [kCGImagePropertyOrientation: Self.orientation(image.imageOrientation)] as CFDictionary)
    guard CGImageDestinationFinalize(output) else { throw Failure.missingRepresentation }
    return url
  }

  /// UIImage 枚举与 EXIF 值不同，不能直接使用 rawValue。
  private static func orientation(_ value: UIImage.Orientation) -> Int {
    switch value {
    case .up: return 1
    case .upMirrored: return 2
    case .down: return 3
    case .downMirrored: return 4
    case .leftMirrored: return 5
    case .right: return 6
    case .rightMirrored: return 7
    case .left: return 8
    @unknown default: return 1
    }
  }

  /// 本地表示错误不降级为空文件或假成功。
  enum Failure: Error, LocalizedError, Equatable {
    case invalidURL, missingRepresentation, permissionDenied

    /// 权限失败有明确原生诊断，不冒充用户主动取消。
    var errorDescription: String? {
      switch self {
      case .invalidURL: return L10n.text("系统没有提供有效本地文件")
      case .missingRepresentation: return L10n.text("系统没有提供可读取的文件表示")
      case .permissionDenied: return L10n.text("未获得相机或麦克风权限")
      }
    }
  }
}

/// 系统 picker/provider 的原生边界；在 coordinator 关闭 ACK 之前持有全部交互资源。
@MainActor
final class PluginHTMLFilePanelDriver: NSObject {
  /// 来源菜单统一进入同一关闭接缝，不能在旧菜单转场尚未完成时启动第二个系统窗口。
  enum Source {
    case library, camera, documents
  }

  /// 相机和麦克风的系统权限边界，测试仅替换授权回调而非关闭状态机。
  @MainActor
  struct CameraAccess {
    let available: @MainActor () -> Bool
    let mediaTypes: @MainActor () -> [String]
    let authorizeCamera: @MainActor () async -> Bool
    let authorizeMicrophone: @MainActor () async -> Bool

    /// 允许可控权限等待回归，不启动真实相机或系统权限窗口。
    init(
      available: @escaping @MainActor () -> Bool,
      mediaTypes: @escaping @MainActor () -> [String],
      authorizeCamera: @escaping @MainActor () async -> Bool,
      authorizeMicrophone: @escaping @MainActor () async -> Bool
    ) {
      self.available = available
      self.mediaTypes = mediaTypes
      self.authorizeCamera = authorizeCamera
      self.authorizeMicrophone = authorizeMicrophone
    }

    /// 真实权限申请由 driver 显式等待，UIKit 不再额外弹出未被归属跟踪的麦克风授权。
    static var system: Self {
      .init(
        available: { UIImagePickerController.isSourceTypeAvailable(.camera) },
        mediaTypes: { UIImagePickerController.availableMediaTypes(for: .camera) ?? [] },
        authorizeCamera: {
          switch AVCaptureDevice.authorizationStatus(for: .video) {
          case .authorized: return true
          case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
          default: return false
          }
        },
        authorizeMicrophone: {
          if #available(iOS 17.0, *) { return await AVAudioApplication.requestRecordPermission() }
          return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
              continuation.resume(returning: granted)
            }
          }
        })
    }
  }

  private let presentationSource: () -> UIViewController?
  private let cameraAccess: CameraAccess
  let fileStore: PluginHTMLFileURLStore
  private var options: PluginHTMLFilePanelOptions?
  private var callback: ((PluginHTMLFilePanelCoordinator.Outcome) -> Void)?
  private var controller: UIViewController?
  private var permissionTask: Task<Void, Never>?
  private var permissionPending = false
  private var closing = false
  private var closeCallbacks: [() -> Void] = []
  private var dismissed = true
  private var presentationPending = false
  private var dismissalPending = false
  private var operationAfterMenuDismissal: (() -> Void)?
  private var generation = UUID()

  /// store 应由 WebView 槽位强持有，才能覆盖 panel 完成后仍在使用的 FileList。
  init(
    fileStore: PluginHTMLFileURLStore = PluginHTMLFileURLStore(),
    cameraAccess: CameraAccess = .system,
    presentationSource: @escaping () -> UIViewController?
  ) {
    self.fileStore = fileStore
    self.cameraAccess = cameraAccess
    self.presentationSource = presentationSource
    super.init()
  }

  /// 正式 coordinator 与真实 WK 测试共用相同边界签名。
  var environment: PluginHTMLFilePanelCoordinator.Environment {
    .init(
      present: { [self] context, outcome in present(context, outcome: outcome) },
      close: { [self] in close(completion: $0) })
  }

  /// 目录直接交文档 picker；存在 capture 且相机可用时，沿 WebKit 语义优先实际相机。
  func present(
    _ context: PluginHTMLFileInputContext,
    outcome: @escaping (PluginHTMLFilePanelCoordinator.Outcome) -> Void
  ) {
    guard callback == nil, let presenter = availablePresenter() else {
      outcome(.failed(PluginHTMLFileURLStore.Failure.missingRepresentation))
      return
    }
    generation = UUID()
    closing = false
    callback = outcome
    let options = PluginHTMLFilePanelOptions(context: context)
    self.options = options
    if context.directory {
      presentDocuments(options)
    } else if options.captureDirection != nil, cameraAccess.available() {
      requestCamera(options)
    } else if options.allowsImages || options.allowsMovies {
      let menu = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
      menu.addAction(
        UIAlertAction(title: L10n.text("照片图库"), style: .default) { [weak self] _ in
          self?.selectSource(.library)
        })
      if cameraAccess.available() {
        menu.addAction(
          UIAlertAction(title: L10n.text("拍照或录像"), style: .default) { [weak self] _ in
            self?.selectSource(.camera)
          })
      }
      menu.addAction(
        UIAlertAction(title: L10n.text("选取文件"), style: .default) { [weak self] _ in
          self?.selectSource(.documents)
        })
      menu.addAction(
        UIAlertAction(title: L10n.text("取消"), style: .cancel) { [weak self] _ in
          self?.emit(.cancelled)
        })
      menu.popoverPresentationController?.sourceView = presenter.view
      menu.popoverPresentationController?.sourceRect = presenter.view.bounds
      presentController(menu)
    } else {
      presentDocuments(options)
    }
  }

  /// 取消不等于权限窗口消失；关闭 ACK 等待实际授权 callback 和系统 dismissal。
  func close(completion: @escaping () -> Void) {
    closeCallbacks.append(completion)
    closing = true
    callback = nil
    operationAfterMenuDismissal = nil
    permissionTask?.cancel()
    permissionTask = nil
    dismissOwnedController()
  }

  /// UIKit 可在 present 返回后才建立关联，先等待真实呈现完成，避免提前 ACK 后又出现窗口。
  private func dismissOwnedController() {
    guard !presentationPending, !dismissalPending else { return }
    guard let controller else {
      dismissed = true
      acknowledgeClose()
      return
    }
    dismissalPending = true
    if controller.isBeingDismissed {
      // UIAlertAction 可能已启动 UIKit 自动关闭；加入原转场，不用重复 dismiss 推断其结束。
      guard let transition = controller.transitionCoordinator else { return }
      transition.animate(alongsideTransition: nil) { [self] context in
        if context.isCancelled {
          dismissalPending = false
          Task { @MainActor [self] in dismissOwnedController() }
        } else {
          completeOwnedDismissal(controller)
        }
      }
    } else if controller.presentingViewController != nil {
      controller.dismiss(animated: !closing) { [self] in
        completeOwnedDismissal(controller)
      }
    } else {
      completeOwnedDismissal(controller)
    }
  }

  /// 原呈现/消失回调是唯一关闭证明，迟到或重复回调不能清理后来的控制器。
  private func completeOwnedDismissal(_ prior: UIViewController) {
    guard controller === prior else { return }
    controller = nil
    presentationPending = false
    dismissalPending = false
    dismissed = true
    let operation = operationAfterMenuDismissal
    operationAfterMenuDismissal = nil
    if closing { acknowledgeClose() } else { operation?() }
  }

  /// 原始文档 URI 不读取为 Data；目录和多选由系统提供，交回原 WebKit panel。
  private func presentDocuments(_ options: PluginHTMLFilePanelOptions) {
    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: options.contentTypes, asCopy: false)
    picker.allowsMultipleSelection = options.context.multiple
    picker.delegate = self
    presentController(picker)
  }

  /// 照片库提供原表示，媒体 provider 的临时 URL 会在回调内复制到稳定文件。
  private func presentLibrary(_ options: PluginHTMLFilePanelOptions) {
    var configuration = PHPickerConfiguration(photoLibrary: .shared())
    configuration.selectionLimit = options.context.multiple ? 0 : 1
    configuration.selection = .ordered
    configuration.preferredAssetRepresentationMode = .current
    if options.allowsImages && options.allowsMovies {
      configuration.filter = .any(of: [.images, .videos])
    } else {
      configuration.filter = options.allowsMovies ? .videos : .images
    }
    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = self
    presentController(picker)
  }

  /// 系统权限等待期间仍属旧代次，cleanup 后迟到授权不能呈现相机。
  private func requestCamera(_ options: PluginHTMLFilePanelOptions) {
    let mediaTypes = options.cameraMediaTypes(available: cameraAccess.mediaTypes())
    let recordsVideo = mediaTypes.contains { UTType($0)?.conforms(to: .movie) == true }
    guard !mediaTypes.isEmpty,
      Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") is String,
      !recordsVideo
        || Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") is String
    else {
      emit(.failed(PluginHTMLFileURLStore.Failure.missingRepresentation))
      return
    }
    permissionPending = true
    let current = generation
    permissionTask = Task { @MainActor [self] in
      guard !closing, generation == current, !Task.isCancelled else {
        permissionPending = false
        acknowledgeClose()
        return
      }
      let cameraAllowed = await cameraAccess.authorizeCamera()
      if closing || generation != current || Task.isCancelled {
        permissionPending = false
        acknowledgeClose()
        return
      }
      // 只有已允许视频录制的类型才申请麦克风；两次系统回调共用同一物理交互占用。
      let microphoneAllowed =
        cameraAllowed && recordsVideo
        ? await cameraAccess.authorizeMicrophone() : true
      permissionPending = false
      if closing {
        acknowledgeClose()
        return
      }
      guard generation == current, !Task.isCancelled else { return }
      guard cameraAllowed, microphoneAllowed else {
        emit(.failed(PluginHTMLFileURLStore.Failure.permissionDenied))
        return
      }
      let picker = UIImagePickerController()
      picker.sourceType = .camera
      picker.mediaTypes = mediaTypes
      if let device = options.cameraDevice(
        frontAvailable: UIImagePickerController.isCameraDeviceAvailable(.front),
        rearAvailable: UIImagePickerController.isCameraDeviceAvailable(.rear))
      {
        picker.cameraDevice = device
      }
      picker.delegate = self
      presentController(picker)
    }
  }

  /// 系统 action 与其他来源触发共用分派；close 可撤销尚未完成的菜单后续动作。
  func selectSource(_ source: Source) {
    guard !closing, controller is UIAlertController, let options,
      operationAfterMenuDismissal == nil
    else { return }
    operationAfterMenuDismissal = { [weak self] in
      guard let self, !closing else { return }
      switch source {
      case .library: presentLibrary(options)
      case .camera: requestCamera(options)
      case .documents: presentDocuments(options)
      }
    }
    dismissOwnedController()
  }

  /// 所有系统 UI 只能从来源 WebView 所属的前台控制器呈现。
  private func availablePresenter() -> UIViewController? {
    guard let presenter = presentationSource(), presenter.viewIfLoaded?.window != nil,
      presenter.view.window?.windowScene?.activationState == .foregroundActive,
      presenter.presentedViewController == nil, !presenter.isBeingDismissed,
      !presenter.isBeingPresented
    else { return nil }
    var ancestor = presenter.parent
    while let current = ancestor {
      guard !current.isBeingPresented, !current.isBeingDismissed else { return nil }
      if let modal = current.presentedViewController {
        var descendant: UIViewController? = presenter
        while descendant != nil, descendant !== modal { descendant = descendant?.parent }
        if descendant == nil { return nil }
      }
      ancestor = current.parent
    }
    return presenter
  }

  /// 保存正在关闭的控制器，不能把 present 调用成功当 dismissal 确认。
  private func presentController(_ next: UIViewController) {
    guard !closing, let presenter = availablePresenter() else {
      emit(.failed(PluginHTMLFileURLStore.Failure.missingRepresentation))
      return
    }
    controller = next
    dismissed = false
    presentationPending = true
    presenter.present(next, animated: true) { [self] in
      guard controller === next else { return }
      presentationPending = false
      if closing || operationAfterMenuDismissal != nil { dismissOwnedController() }
    }
    next.presentationController?.delegate = self
  }

  /// 一次请求只有一个结果；物理关闭由 coordinator 单独发起。
  private func emit(_ outcome: PluginHTMLFilePanelCoordinator.Outcome) {
    guard !closing, let callback else { return }
    self.callback = nil
    callback(outcome)
  }

  /// 相机 UI dismissal 与权限 callback 均已确认，才归还共享资源。
  private func acknowledgeClose() {
    guard closing, dismissed, !permissionPending, !presentationPending, !dismissalPending else {
      return
    }
    let pending = closeCallbacks
    closeCallbacks.removeAll()
    for completion in pending { completion() }
  }
}

extension PluginHTMLFilePanelDriver: UIDocumentPickerDelegate {
  /// 文档多选顺序和原 URI 保留，不读取整个文件或强制改扩展名。
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
  {
    guard self.controller === controller, !closing else { return }
    do { emit(.selected(try urls.map(fileStore.retainDocument))) } catch { emit(.failed(error)) }
  }

  /// 用户取消结束当前 HTML panel，不清空原 input 已有 FileList。
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard self.controller === controller else { return }
    emit(.cancelled)
  }
}

extension PluginHTMLFilePanelDriver: PHPickerViewControllerDelegate {
  /// provider 回调内复制到稳定 URL，批次完成后按系统顺序交付。
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    guard controller === picker, !closing else { return }
    guard !results.isEmpty else {
      emit(.cancelled)
      return
    }
    let current = generation
    let accumulator = PluginHTMLProviderURLAccumulator(count: results.count)
    let group = DispatchGroup()
    for (index, result) in results.enumerated() {
      let provider = result.itemProvider
      guard
        let identifier = provider.registeredTypeIdentifiers.first(where: {
          guard let type = UTType($0) else { return false }
          return type.conforms(to: .image) || type.conforms(to: .movie)
        })
      else {
        accumulator.store(.failure(PluginHTMLFileURLStore.Failure.missingRepresentation), at: index)
        continue
      }
      let name = provider.suggestedName
      let store = fileStore
      group.enter()
      provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
        defer { group.leave() }
        do {
          guard let url else { throw error ?? PluginHTMLFileURLStore.Failure.missingRepresentation }
          accumulator.store(
            .success(try store.copyProviderFile(url, suggestedName: name)), at: index)
        } catch { accumulator.store(.failure(error), at: index) }
      }
    }
    group.notify(queue: .main) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, !self.closing, self.generation == current else { return }
        do { self.emit(.selected(try accumulator.urls())) } catch { self.emit(.failed(error)) }
      }
    }
  }
}

extension PluginHTMLFilePanelDriver: UIImagePickerControllerDelegate, UINavigationControllerDelegate
{
  /// 自有相机的明确取消，不把 provider 或权限失败混为取消。
  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    guard controller === picker else { return }
    emit(.cancelled)
  }

  /// 视频保留实际 MOV/MP4，照片以文件 URL 交给 WebKit 建立真实 File 对象。
  func imagePickerController(
    _ picker: UIImagePickerController,
    didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
  ) {
    guard controller === picker, !closing else { return }
    let mediaURL = info[.mediaURL] as? URL
    let image = info[.originalImage] as? UIImage
    let store = fileStore
    let current = generation
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result<URL, any Error> {
        if let mediaURL { return try store.copyProviderFile(mediaURL) }
        if let image { return try store.writeCameraImage(image) }
        throw PluginHTMLFileURLStore.Failure.missingRepresentation
      }
      Task { @MainActor in
        guard let self, !self.closing, self.generation == current else { return }
        switch result {
        case .success(let url): self.emit(.selected([url]))
        case .failure(let error): self.emit(.failed(error))
        }
      }
    }
  }
}

extension PluginHTMLFilePanelDriver: UIAdaptivePresentationControllerDelegate {
  /// 系统手势关闭仍然需要 coordinator 执行正式 close 与权限确认。
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    guard controller === presentationController.presentedViewController else { return }
    if dismissalPending {
      completeOwnedDismissal(presentationController.presentedViewController)
      return
    }
    dismissed = true
    emit(.cancelled)
  }
}

/// provider 线程只写入带锁索引结果，不把 UIKit 对象跨执行器。
private final class PluginHTMLProviderURLAccumulator: @unchecked Sendable {
  private let lock = NSLock()
  private var results: [Result<URL, any Error>?]

  /// 固定数量保留用户选择顺序。
  init(count: Int) { results = Array(repeating: nil, count: count) }

  /// 独立 provider 回调可以并发完成。
  func store(_ result: Result<URL, any Error>, at index: Int) {
    lock.lock()
    defer { lock.unlock() }
    results[index] = result
  }

  /// 任何项缺失或失败都不能假装为一份完整 FileList。
  func urls() throws -> [URL] {
    lock.lock()
    defer { lock.unlock() }
    return try results.map {
      guard let result = $0 else { throw PluginHTMLFileURLStore.Failure.missingRepresentation }
      return try result.get()
    }
  }
}
