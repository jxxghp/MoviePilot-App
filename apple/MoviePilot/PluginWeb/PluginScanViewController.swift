@preconcurrency import AVFoundation
import MoviePilotCore
import UIKit

/// 自有扫码界面只负责预览、提示和明确取消，阻塞捕获工作交给 serial driver。
@MainActor
final class PluginScanViewController: UIViewController {
  let token: UUID
  private let prompt: String
  private let driver: PluginScanCameraDriver
  private let onOutcome: (PluginDeviceScanOutcome) -> Void
  private let onFormats: ([PluginDeviceScanFormat]) -> Void
  private let preview = AVCaptureVideoPreviewLayer()
  private var closing = false
  private var closed = false
  private var captureStopped = false
  private var presentationStarted = false
  private var presentationPending = false
  private var dismissalPending = false
  private var closeCallbacks: [() -> Void] = []
  private weak var originatingScene: UIWindowScene?
  private var backgroundObserver: NSObjectProtocol?

  /// 每个控制器只绑定一个请求，旧界面不能结算后续扫码。
  init(
    token: UUID, prompt: String, driver: PluginScanCameraDriver,
    onOutcome: @escaping (PluginDeviceScanOutcome) -> Void,
    onFormats: @escaping ([PluginDeviceScanFormat]) -> Void = { _ in }
  ) {
    self.token = token
    self.prompt = prompt
    self.driver = driver
    self.onOutcome = onOutcome
    self.onFormats = onFormats
    super.init(nibName: nil, bundle: nil)
  }

  /// 扫码界面只能以带归属的正式初始化器创建。
  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  /// 先登记真实呈现的等待状态，present 返回尚未建立 UIKit 关联时 close 也不能提前确认。
  func present(from presenter: UIViewController) throws {
    guard !closing, !presentationStarted,
      presenter.viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive,
      presenter.presentedViewController == nil, !presenter.isBeingPresented,
      !presenter.isBeingDismissed
    else { throw PluginDeviceScanFailure("SCAN_BUSY", 409, "当前宿主无法呈现扫码器") }
    var ancestor = presenter.parent
    while let current = ancestor {
      guard !current.isBeingPresented, !current.isBeingDismissed else {
        throw PluginDeviceScanFailure("SCAN_BUSY", 409, "当前宿主正在切换界面")
      }
      if let modal = current.presentedViewController {
        var descendant: UIViewController? = presenter
        while descendant != nil, descendant !== modal { descendant = descendant?.parent }
        guard descendant != nil else {
          throw PluginDeviceScanFailure("SCAN_BUSY", 409, "当前宿主存在系统弹窗")
        }
      }
      ancestor = current.parent
    }
    presentationStarted = true
    presentationPending = true
    originatingScene = presenter.view.window?.windowScene
    modalPresentationStyle = .fullScreen
    presenter.present(self, animated: true) { [self] in
      presentationPending = false
      advanceClose()
    }
  }

  /// 先建立可取消界面，再异步配置相机；任何失败都会明确回传处理器。
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    preview.videoGravity = .resizeAspectFill
    view.layer.addSublayer(preview)
    view.accessibilityIdentifier = "plugin-scan-preview"
    let cancel = UIButton(type: .system)
    cancel.setTitle(L10n.text("取消"), for: .normal)
    cancel.setTitleColor(.white, for: .normal)
    cancel.backgroundColor = .black.withAlphaComponent(0.6)
    cancel.layer.cornerRadius = 18
    cancel.accessibilityIdentifier = "plugin-scan-cancel"
    cancel.translatesAutoresizingMaskIntoConstraints = false
    cancel.addTarget(self, action: #selector(cancelScan), for: .touchUpInside)
    view.addSubview(cancel)
    let label = UILabel()
    label.text = prompt
    label.textColor = .white
    label.numberOfLines = 0
    label.font = .preferredFont(forTextStyle: .body)
    label.adjustsFontForContentSizeCategory = true
    label.textAlignment = .center
    label.accessibilityIdentifier = "plugin-scan-prompt"
    label.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(label)
    NSLayoutConstraint.activate([
      cancel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
      cancel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      cancel.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
      cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
      label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -32),
      label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
      label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
    ])
    driver.prepare(
      ready: { [weak self] source, formats in
        guard let self, !self.closing else { return }
        self.onFormats(formats)
        source.attach(to: self.preview)
        self.driver.start()
      },
      event: { [weak self] outcome in
        Task { @MainActor in
          guard let self, !self.closing else { return }
          self.onOutcome(outcome)
        }
      })
    backgroundObserver = NotificationCenter.default.addObserver(
      forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] notification in
      let scene = notification.object as? UIScene
      MainActor.assumeIsolated {
        guard let self, scene === (self.originatingScene ?? self.view.window?.windowScene),
          !self.closing
        else { return }
        self.onOutcome(.failure(.init("SCAN_INTERRUPTED", 409, "扫码因应用进入后台而结束")))
      }
    }
  }

  /// 系统布局只调整预览层，不改变相机会话配置。
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    preview.frame = view.bounds
  }

  /// 外部关闭不能伪装为用户点击取消，正式 close 路径有 closing 保护。
  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    if closing {
      // UIKit 可能在 didDisappear 后才拆除 presenting 关联；下一轮只检查实际状态，不按时间解锁。
      continueCloseAfterTransition()
    } else {
      onOutcome(.failure(.init("SCAN_INTERRUPTED", 409, "扫码界面已中断")))
    }
  }

  /// 只有自有按钮明确产生用户取消。
  @objc private func cancelScan() {
    guard !closing else { return }
    onOutcome(.result(.cancelled))
  }

  /// serial stop 确认后才拆预览和关闭界面，completion 表示租约可以释放。
  func close(completion: @escaping () -> Void) {
    guard !closed else {
      completion()
      return
    }
    closeCallbacks.append(completion)
    guard !closing else { return }
    closing = true
    if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
    backgroundObserver = nil
    driver.close { [self] in
      preview.session = nil
      captureStopped = true
      advanceClose()
    }
  }

  /// 捕获停止与真实呈现都已确认后，才发起一次物理关闭；正在消失则加入原转场。
  private func advanceClose() {
    guard closing, !closed, captureStopped, !presentationPending, !dismissalPending else { return }
    if isBeingDismissed {
      guard let transition = transitionCoordinator else { return }
      dismissalPending = true
      transition.animate(alongsideTransition: nil) { [self] _ in
        dismissalPending = false
        continueCloseAfterTransition()
      }
      return
    }
    if presentingViewController != nil {
      dismissalPending = true
      dismiss(animated: false) { [self] in
        dismissalPending = false
        advanceClose()
      }
      return
    }
    guard viewIfLoaded?.window == nil, !isBeingPresented else { return }
    closed = true
    let pending = closeCallbacks
    closeCallbacks.removeAll()
    for completion in pending { completion() }
  }

  /// 下一轮执行器重新核对 UIKit 关联，取消的系统转场也会重新发起所属窗口关闭。
  private func continueCloseAfterTransition() {
    Task { @MainActor [self] in
      await Task.yield()
      advanceClose()
    }
  }
}
