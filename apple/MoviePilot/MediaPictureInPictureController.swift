import AVFoundation
import AVKit
import AetherEngine
import UIKit

/// 用 AetherEngine 的原生视频层或软解时钟接入系统画中画。
@MainActor
final class MediaPictureInPictureController: NSObject,
  @preconcurrency AVPictureInPictureControllerDelegate,
  @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate
{
  private weak var engine: AetherPlaybackEngine?
  private var softwareSource: SoftwarePiPSource?
  private var controller: AVPictureInPictureController?
  private var availability: NSKeyValueObservation?
  private var starting = false
  private var restored = false
  private var closed = false
  private let onStart: () -> Void
  private let onRestore: (@escaping (Bool) -> Void) -> Void
  private let onSetPlaying: (Bool) -> Void
  private let onStop: (_ restored: Bool) -> Void
  private let onAvailability: (Bool) -> Void
  private let onFailure: () -> Void

  /// 保存全屏播放器恢复界面与同步按钮状态的回调。
  init(
    onStart: @escaping () -> Void,
    onRestore: @escaping (@escaping (Bool) -> Void) -> Void,
    onSetPlaying: @escaping (Bool) -> Void,
    onStop: @escaping (Bool) -> Void,
    onAvailability: @escaping (Bool) -> Void,
    onFailure: @escaping () -> Void
  ) {
    self.onStart = onStart
    self.onRestore = onRestore
    self.onSetPlaying = onSetPlaying
    self.onStop = onStop
    self.onAvailability = onAvailability
    self.onFailure = onFailure
    super.init()
  }

  /// 换片源时解除旧视频层。普通画中画返回仍使用当前片源。
  func bind(engine: AetherPlaybackEngine?) {
    guard self.engine !== engine else { return }
    if keepsPlaybackAlive {
      self.engine?.setPictureInPictureActive(false)
      controller?.delegate = nil
      controller?.stopPictureInPicture()
      onRestore { _ in }
    }
    self.engine = engine
    installController(nil)
    refresh()
  }

  /// 系统窗口接管画面期间也保留当前输出，防止定时刷新中途替换控制器。
  var keepsPlaybackAlive: Bool {
    starting || controller?.isPictureInPictureActive == true
      || controller?.isPictureInPictureSuspended == true
  }

  /// 画面就绪后接入当前输出。软解播放范围使用引擎的源时间轴。
  func refresh() {
    guard !closed, AVPictureInPictureController.isPictureInPictureSupported(), let engine else {
      return
    }
    if !keepsPlaybackAlive {
      if let source = engine.softwarePiPSource {
        if softwareSource !== source {
          let content = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: source.layer, playbackDelegate: self)
          installController(AVPictureInPictureController(contentSource: content), software: source)
        }
      } else if let layer = engine.nativePlayerLayer {
        if controller?.playerLayer !== layer {
          installController(AVPictureInPictureController(playerLayer: layer))
        }
      } else if controller != nil {
        installController(nil)
      }
    }
    controller?.requiresLinearPlayback = !engine.isSeekable
    if softwareSource != nil { controller?.invalidatePlaybackState() }
  }

  /// 系统确认支持当前画面后发起小窗。
  func start() {
    guard !closed, !keepsPlaybackAlive else { return }
    refresh()
    guard let controller, controller.isPictureInPicturePossible else {
      onFailure()
      return
    }
    starting = true
    restored = false
    controller.startPictureInPicture()
  }

  /// 关闭播放器时停止系统窗口并使旧的恢复回调失效。
  func stop() {
    closed = true
    engine?.setPictureInPictureActive(false)
    controller?.delegate = nil
    controller?.stopPictureInPicture()
    engine = nil
    installController(nil)
  }

  /// 同一时间只观察当前画面对应的可用状态。
  private func installController(
    _ newController: AVPictureInPictureController?, software: SoftwarePiPSource? = nil
  ) {
    starting = false
    restored = false
    controller?.delegate = nil
    availability = nil
    controller = newController
    softwareSource = software
    guard let newController else {
      onAvailability(false)
      return
    }
    newController.delegate = self
    newController.canStartPictureInPictureAutomaticallyFromInline = true
    availability = newController.observe(
      \.isPictureInPicturePossible, options: [.initial, .new]
    ) { [weak self] _, _ in
      Task { @MainActor [weak self] in
        guard let self, !self.closed else { return }
        self.onAvailability(self.controller?.isPictureInPicturePossible == true)
      }
    }
  }

  /// 转场开始时保留后台视频输出。
  func pictureInPictureControllerWillStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    guard !closed, controller === pictureInPictureController else { return }
    starting = true
    engine?.setPictureInPictureActive(true)
  }

  /// 小窗呈现后最小化全屏控件。
  func pictureInPictureControllerDidStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    guard !closed, controller === pictureInPictureController else { return }
    starting = false
    restored = false
    onStart()
  }

  /// 等原视频层在全屏窗口完成布局后再让系统执行还原动画。
  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
      @escaping (Bool) -> Void
  ) {
    guard !closed, controller === pictureInPictureController else {
      completionHandler(false)
      return
    }
    onRestore { [weak self, weak pictureInPictureController] visible in
      guard let self, !self.closed, let pictureInPictureController,
        self.controller === pictureInPictureController
      else {
        completionHandler(false)
        return
      }
      self.restored = visible
      completionHandler(visible)
    }
  }

  /// 小窗结束后恢复内联渲染与字幕。
  func pictureInPictureControllerDidStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    guard !closed, controller === pictureInPictureController else { return }
    starting = false
    engine?.setPictureInPictureActive(false)
    onStop(restored)
    restored = false
  }

  /// 系统小窗初始化失败时仍可继续全屏播放。
  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: any Error
  ) {
    guard !closed, controller === pictureInPictureController else { return }
    starting = false
    engine?.setPictureInPictureActive(false)
    onFailure()
  }

  /// 只接收正在显示的小窗发出的播控，忽略全屏旋转和图层交接时的临时状态。
  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool
  ) {
    guard !closed, !starting, !restored, controller === pictureInPictureController,
      pictureInPictureController.isPictureInPictureActive
    else { return }
    onSetPlaying(playing)
    pictureInPictureController.invalidatePlaybackState()
  }

  /// 系统询问采样帧的时间范围时使用引擎的回答。
  func pictureInPictureControllerTimeRangeForPlayback(
    _ pictureInPictureController: AVPictureInPictureController
  ) -> CMTimeRange {
    softwareSource?.timeRange()
      ?? CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
  }

  /// 系统小窗读取当前真实的播放状态。
  func pictureInPictureControllerIsPlaybackPaused(
    _ pictureInPictureController: AVPictureInPictureController
  ) -> Bool {
    softwareSource?.isPaused ?? true
  }

  /// 视频尺寸由引擎更新，系统转场使用自己的渲染尺寸。
  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    didTransitionToRenderSize newRenderSize: CMVideoDimensions
  ) {}

  /// 小窗快进或快退完成后通知系统。
  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
    completion completionHandler: @escaping () -> Void
  ) {
    guard !closed, controller === pictureInPictureController, let engine else {
      completionHandler()
      return
    }
    engine.seekFromPictureInPicture(by: skipInterval.seconds, completion: completionHandler)
  }

  /// 允许系统保持小窗播放的后台音频。
  func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
    _ pictureInPictureController: AVPictureInPictureController
  ) -> Bool { false }
}
