@preconcurrency import AVFoundation
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 手机端「扫一扫配对电视端」免密授权半模态：
/// 复用 `PluginScanCameraDriver` 扫描电视端局域网配对二维码，核对地址与 6 位配对码后，
/// 经用户明确确认通过 `NativeSession.authorizeTVPairing` 一键免密授权。
@MainActor
struct NativeTVPairingSheet: View {
  let session: NativeSession
  let snapshot: NativeSessionSnapshot

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  private enum Stage: Equatable {
    case requestingPermission
    case scanning
    case permissionDenied
    case cameraUnavailable(String)
    case confirm(TVPairingTarget)
    case submitting(TVPairingTarget)
    case succeeded(TVPairingTarget)
  }

  @State private var stage: Stage = .requestingPermission
  @State private var scanErrorMessage: String?
  @State private var manualLinkInput: String = ""
  @State private var showManualInput: Bool = false
  @State private var submitErrorMessage: String?

  private var serverDisplayHost: String {
    snapshot.instance.address.url.host ?? snapshot.instance.address.url.absoluteString
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()

        ScrollView {
          VStack(spacing: 22) {
            switch stage {
            case .requestingPermission:
              VStack(spacing: 14) {
                ProgressView()
                Text(L10n.text("正在准备相机…"))
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
              }
              .frame(maxWidth: .infinity, minHeight: 280)

            case .scanning:
              scannerStageView

            case .permissionDenied:
              cameraFallbackCard(
                icon: "camera.fill",
                title: L10n.text("未获得相机权限"),
                message: L10n.text("请在系统设置中允许 MoviePilot 访问相机，或粘贴电视配对链接完成授权。")
              )

            case .cameraUnavailable(let reason):
              cameraFallbackCard(
                icon: "tv.fill",
                title: L10n.text("当前设备无可用相机"),
                message: reason
              )

            case .confirm(let target):
              confirmationCard(target: target, isSubmitting: false)

            case .submitting(let target):
              confirmationCard(target: target, isSubmitting: true)

            case .succeeded(let target):
              successCard(target: target)
            }
          }
          .padding(.horizontal, 20)
          .padding(.vertical, 18)
        }
      }
      .navigationTitle(L10n.text("连接电视端"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L10n.text("关闭")) { dismiss() }
        }
      }
    }
    .task {
      await prepareCameraPermission()
    }
  }

  // MARK: - 1. 扫码阶段

  private var scannerStageView: some View {
    VStack(spacing: 18) {
      ZStack {
        TVPairingCameraPreview { rawCode in
          handleScannedPayload(rawCode)
        } onFailure: { reason in
          stage = .cameraUnavailable(reason)
        }
        .frame(height: 320)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        }

        // 中心取景框
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .strokeBorder(appearance.accentColor.opacity(0.92), lineWidth: 2.5)
          .frame(width: 200, height: 200)
          .allowsHitTesting(false)
      }

      VStack(spacing: 6) {
        Text(L10n.text("对准电视端屏幕上的配对二维码"))
          .font(.headline)
        Text(L10n.text("扫码后将弹窗确认，不会在未确认前发送任何登录信息。"))
          .font(.footnote)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }

      if let scanErrorMessage {
        Label(scanErrorMessage, systemImage: "exclamationmark.triangle.fill")
          .font(.footnote.weight(.medium))
          .foregroundStyle(NativeTheme.danger)
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            NativeTheme.danger.opacity(0.14),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      }

      manualEntryDisclosure
    }
  }

  private func cameraFallbackCard(icon: String, title: String, message: String) -> some View {
    VStack(spacing: 18) {
      VStack(spacing: 12) {
        Image(systemName: icon)
          .font(.system(size: 40, weight: .light))
          .foregroundStyle(appearance.accentColor)
        Text(title)
          .font(.headline)
        Text(message)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      .padding(24)
      .frame(maxWidth: .infinity)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

      if case .permissionDenied = stage {
        Button(L10n.text("前往系统设置开启相机")) {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
          }
        }
        .buttonStyle(.borderedProminent)
        .tint(appearance.accentColor)
      }

      manualEntrySection
    }
  }

  private var manualEntryDisclosure: some View {
    VStack(spacing: 12) {
      Button {
        withAnimation(.easeInOut(duration: 0.2)) { showManualInput.toggle() }
      } label: {
        Label(
          showManualInput ? L10n.text("收起手动粘贴链接") : L10n.text("无法扫码？手动粘贴配对链接"),
          systemImage: "link"
        )
        .font(.subheadline.weight(.medium))
        .foregroundStyle(appearance.accentColor)
      }
      if showManualInput {
        manualEntrySection
      }
    }
  }

  private var manualEntrySection: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField("http://192.168.1.x:端口/pair?t=...", text: $manualLinkInput)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(.URL)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

      Button {
        handleScannedPayload(manualLinkInput)
      } label: {
        Text(L10n.text("识别配对链接"))
          .font(.subheadline.weight(.semibold))
          .frame(maxWidth: .infinity)
          .padding(.vertical, 12)
      }
      .buttonStyle(.borderedProminent)
      .tint(appearance.accentColor)
      .disabled(manualLinkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
  }

  // MARK: - 2. 确认授权卡片

  private func confirmationCard(target: TVPairingTarget, isSubmitting: Bool) -> some View {
    VStack(spacing: 22) {
      VStack(spacing: 12) {
        ZStack {
          Circle()
            .fill(appearance.accentColor.opacity(0.18))
            .frame(width: 72, height: 72)
          Image(systemName: "tv.fill")
            .font(.system(size: 32, weight: .semibold))
            .foregroundStyle(appearance.accentColor)
        }
        Text(L10n.text("授权登录电视端"))
          .font(.title3.weight(.bold))
        Text(L10n.text("请核对以下信息与电视屏幕一致，确认后将使用当前登录凭据为电视端免密登录。"))
          .font(.footnote)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }

      VStack(spacing: 0) {
        infoRow(title: L10n.text("电视端地址"), value: target.displayEndpoint, monospaced: true)
        if let code = target.displayCode {
          Divider().padding(.leading, 16)
          infoRow(title: L10n.text("屏幕配对码"), value: code, monospaced: true, highlighted: true)
        }
        Divider().padding(.leading, 16)
        infoRow(title: L10n.text("授权服务"), value: serverDisplayHost)
        Divider().padding(.leading, 16)
        infoRow(title: L10n.text("登录账号"), value: snapshot.user.name)
      }
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

      if let submitErrorMessage {
        Label(submitErrorMessage, systemImage: "exclamationmark.triangle.fill")
          .font(.footnote.weight(.medium))
          .foregroundStyle(NativeTheme.danger)
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            NativeTheme.danger.opacity(0.14),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      }

      VStack(spacing: 12) {
        Button {
          Task { await submitAuthorization(target) }
        } label: {
          HStack(spacing: 8) {
            if isSubmitting {
              ProgressView().tint(.white)
            }
            Text(isSubmitting ? L10n.text("正在授权电视端…") : L10n.text("确认免密授权"))
              .font(.headline)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 14)
        }
        .buttonStyle(.borderedProminent)
        .tint(appearance.accentColor)
        .disabled(isSubmitting)

        Button(L10n.text("重新扫描")) {
          submitErrorMessage = nil
          scanErrorMessage = nil
          Task { await prepareCameraPermission() }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .disabled(isSubmitting)
      }
    }
  }

  // MARK: - 3. 成功卡片

  private func successCard(target: TVPairingTarget) -> some View {
    VStack(spacing: 22) {
      ZStack {
        Circle()
          .fill(NativeTheme.success.opacity(0.18))
          .frame(width: 82, height: 82)
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 46))
          .foregroundStyle(NativeTheme.success)
      }
      .padding(.top, 20)

      VStack(spacing: 8) {
        Text(L10n.text("已授权电视端登录"))
          .font(.title3.weight(.bold))
        Text(
          String(
            format: L10n.text("电视端（%@）将在数秒内自动进入影院首页。"),
            target.displayEndpoint
          )
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      }

      Button {
        dismiss()
      } label: {
        Text(L10n.text("完成"))
          .font(.headline)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 14)
      }
      .buttonStyle(.borderedProminent)
      .tint(appearance.accentColor)
      .padding(.top, 8)
    }
    .padding(20)
  }

  private func infoRow(
    title: String, value: String, monospaced: Bool = false, highlighted: Bool = false
  ) -> some View {
    HStack {
      Text(title)
        .font(.subheadline)
        .foregroundStyle(.secondary)
      Spacer(minLength: 16)
      Text(value)
        .font(
          highlighted
            ? .headline.monospaced()
            : (monospaced
              ? .subheadline.monospaced().weight(.semibold) : .subheadline.weight(.semibold))
        )
        .foregroundStyle(highlighted ? appearance.accentColor : .primary)
        .lineLimit(1)
        .truncationMode(.middle)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
  }

  // MARK: - Actions

  private func prepareCameraPermission() async {
    #if targetEnvironment(simulator)
      stage = .cameraUnavailable(L10n.text("模拟器不含物理摄像头，请粘贴电视端配对链接进行测试。"))
      return
    #else
      switch AVCaptureDevice.authorizationStatus(for: .video) {
      case .authorized:
        stage = .scanning
      case .notDetermined:
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        stage = granted ? .scanning : .permissionDenied
      case .denied, .restricted:
        stage = .permissionDenied
      @unknown default:
        stage = .permissionDenied
      }
    #endif
  }

  private func handleScannedPayload(_ raw: String) {
    guard let target = TVPairingTarget.parse(raw) else {
      scanErrorMessage = L10n.text("未识别为有效的局域网电视端配对二维码，请对准电视端二维码重试。")
      return
    }
    scanErrorMessage = nil
    submitErrorMessage = nil
    UINotificationFeedbackGenerator().notificationOccurred(.success)
    withAnimation(.easeInOut(duration: 0.2)) {
      stage = .confirm(target)
    }
  }

  private func submitAuthorization(_ target: TVPairingTarget) async {
    submitErrorMessage = nil
    stage = .submitting(target)
    do {
      try await session.authorizeTVPairing(target)
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      withAnimation(.easeInOut(duration: 0.2)) {
        stage = .succeeded(target)
      }
    } catch {
      UINotificationFeedbackGenerator().notificationOccurred(.error)
      submitErrorMessage = error.localizedDescription
      stage = .confirm(target)
    }
  }
}

/// 复用 `PluginScanCameraDriver` 的 SwiftUI 实时扫码预览视图。
private struct TVPairingCameraPreview: UIViewRepresentable {
  let onScanned: @MainActor (String) -> Void
  let onFailure: @MainActor (String) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(onScanned: onScanned, onFailure: onFailure)
  }

  func makeUIView(context: Context) -> PreviewHostView {
    let view = PreviewHostView()
    context.coordinator.start(in: view)
    return view
  }

  func updateUIView(_ uiView: PreviewHostView, context: Context) {}

  static func dismantleUIView(_ uiView: PreviewHostView, coordinator: Coordinator) {
    coordinator.stop()
  }

  final class PreviewHostView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    override init(frame: CGRect) {
      super.init(frame: frame)
      backgroundColor = .black
      previewLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  }

  @MainActor
  final class Coordinator {
    private let onScanned: @MainActor (String) -> Void
    private let onFailure: @MainActor (String) -> Void
    private var driver: PluginScanCameraDriver?
    private var finished = false

    init(
      onScanned: @escaping @MainActor (String) -> Void,
      onFailure: @escaping @MainActor (String) -> Void
    ) {
      self.onScanned = onScanned
      self.onFailure = onFailure
    }

    func start(in view: PreviewHostView) {
      let driver = PluginScanCameraDriver()
      self.driver = driver
      driver.prepare(
        ready: { [weak view, weak driver] source, _ in
          guard let view, let driver else { return }
          source.attach(to: view.previewLayer)
          driver.start()
        },
        event: { [weak self] outcome in
          Task { @MainActor in
            guard let self, !self.finished else { return }
            switch outcome {
            case .result(.scanned(let value, _)):
              self.finished = true
              self.driver?.close {}
              self.onScanned(value)
            case .result(.cancelled):
              self.finished = true
              self.driver?.close {}
            case .failure(let failure):
              self.finished = true
              self.driver?.close {}
              self.onFailure(failure.message)
            }
          }
        }
      )
    }

    func stop() {
      finished = true
      driver?.close {}
      driver = nil
    }
  }
}
