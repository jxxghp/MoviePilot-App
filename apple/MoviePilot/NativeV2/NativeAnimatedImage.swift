import MoviePilotAPI
import SwiftUI
import UIKit

/// 缓存首帧与原始动画字节，供静态快照和可见区域内的逐帧播放共用。
final class NativeImageAsset: Sendable {
  let firstFrame: UIImage
  let frames: APIImageFrames?

  /// 包装已经渲染的静态图标，不改变导航栏等系统快照的行为。
  init(image: UIImage) {
    firstFrame = image
    frames = nil
  }

  /// 从受限字节生成首帧，动画帧延迟到显示时解码。
  init?(data: Data, limit: Int) {
    guard let frames = APIImageFrames(data: data, maximumPixelSize: limit),
      let first = frames.frame(at: 0)
    else { return nil }
    let image = UIImage(cgImage: first)
    firstFrame = image.preparingForDisplay() ?? image
    self.frames = frames
  }

  /// 计入压缩数据与首帧内存，避免动图绕过原有 L1 缓存预算。
  var cost: Int {
    (firstFrame.cgImage?.bytesPerRow ?? 0) * (firstFrame.cgImage?.height ?? 0)
      + (frames?.data.count ?? 0)
  }

  /// 静态布局使用首帧尺寸，保持现有图标宽高比判断。
  var size: CGSize { firstFrame.size }
}

/// 统一图片显示组件：静态图保持 SwiftUI 路径，动画仅在前台且进入屏幕时播放。
struct NativeImageView: View {
  let asset: NativeImageAsset
  var contentMode: ContentMode = .fill
  @State private var foreground = UIApplication.shared.applicationState == .active
  @State private var visible = false
  @State private var appeared = false

  /// 以首帧提供布局与占位，离屏或后台时暂停播放。
  var body: some View {
    let animated = (asset.frames?.frameCount ?? 1) > 1
    Image(uiImage: asset.firstFrame)
      .resizable()
      .aspectRatio(contentMode: contentMode)
      .opacity(animated ? 0 : 1)
      .overlay {
        if animated {
          NativeAnimatedImageView(
            asset: asset, contentMode: contentMode,
            playing: appeared && visible && foreground
          )
          // UIKit 容器不保证更新 SwiftUI scenePhase，沿用主壳的系统场景通知。
          .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) {
            _ in foreground = true
          }
          .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification))
          {
            _ in foreground = false
          }
        }
      }
      .onGeometryChange(for: Bool.self) { proxy in
        let rect = proxy.frame(in: .global)
        return !rect.isEmpty && rect.intersects(UIScreen.main.bounds)
      } action: {
        visible = $0
      }
      .onAppear {
        foreground = UIApplication.shared.applicationState == .active
        appeared = true
      }
      .onDisappear { appeared = false }
  }
}

/// SwiftUI 与原生逐帧播放器之间的生命周期适配层。
private struct NativeAnimatedImageView: UIViewRepresentable {
  let asset: NativeImageAsset
  let contentMode: ContentMode
  let playing: Bool

  /// 创建无固有尺寸的图片视图，布局仍由 SwiftUI 首帧决定。
  func makeUIView(context: Context) -> NativeAnimatedImagePlayer {
    NativeAnimatedImagePlayer()
  }

  /// 复用列表视图时替换帧源，同时更新可见性和裁剪方式。
  func updateUIView(_ view: NativeAnimatedImagePlayer, context: Context) {
    view.contentMode = contentMode == .fill ? .scaleAspectFill : .scaleAspectFit
    view.configure(asset: asset, playing: playing)
  }

  /// 页面离开后立即取消定时等待及后续解码。
  static func dismantleUIView(_ view: NativeAnimatedImagePlayer, coordinator: ()) {
    view.pause()
  }
}

/// 每个可见组件最多保留首帧和当前帧，后台解码完成后校验取消状态，防止复用串图。
private final class NativeAnimatedImagePlayer: UIImageView {
  private var asset: NativeImageAsset?
  private var playback: Task<Void, Never>?
  private var index = 0
  private var completedLoops = 0
  private var playing = false

  /// 禁止图片尺寸反向撑大 SwiftUI 列表单元。
  override var intrinsicContentSize: CGSize { CGSize(width: -1, height: -1) }

  /// 初始化透明裁剪容器，首帧在配置时同步显示。
  init() {
    super.init(frame: .zero)
    clipsToBounds = true
  }

  /// 该视图仅由原生代码创建。
  required init?(coder: NSCoder) { nil }

  /// 保留同一帧源的播放位置，图片变化时取消旧任务并恢复首帧。
  func configure(asset: NativeImageAsset, playing: Bool) {
    if self.asset !== asset {
      pause()
      self.asset = asset
      image = asset.firstFrame
      index = 0
      completedLoops = 0
    }
    self.playing = playing
    updatePlayback()
  }

  /// 视图移出窗口时取消播放，避免后台保留活跃解码循环。
  override func didMoveToWindow() {
    super.didMoveToWindow()
    updatePlayback()
  }

  /// 停止播放但保留当前帧，重新进入页面时可直接恢复。
  func pause() {
    playback?.cancel()
    playback = nil
  }

  /// 逐帧等待实际时长，串行后台解码；失败时保留已显示帧。
  private func updatePlayback() {
    guard playing, window != nil, let frames = asset?.frames, frames.frameCount > 1,
      frames.loopCount == 0 || completedLoops < frames.loopCount
    else {
      pause()
      return
    }
    guard playback == nil else { return }
    playback = Task { @MainActor [weak self] in
      while let self, !Task.isCancelled {
        do {
          try await Task.sleep(for: .seconds(frames.duration(at: self.index)))
        } catch { return }
        let next = (self.index + 1) % frames.frameCount
        if next == 0 {
          self.completedLoops += 1
          if frames.loopCount > 0 && self.completedLoops >= frames.loopCount { return }
        }
        let decoded = await Task.detached(priority: .utility) { frames.frame(at: next) }.value
        guard !Task.isCancelled, let decoded else { return }
        self.image = UIImage(cgImage: decoded)
        self.index = next
      }
    }
  }
}
