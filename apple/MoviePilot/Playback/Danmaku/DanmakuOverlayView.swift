import MoviePilotCore
import QuartzCore
import UIKit

/// 独立透明原生弹幕叠加层：基于 `CADisplayLink`（支持 ProMotion 120Hz）与双通道描边图层复用池渲染，
/// `isUserInteractionEnabled = false` 绝不拦截播放器手势，且完全与底层视频解码内核解耦。
@MainActor
final class DanmakuOverlayView: UIView {
  let engine = DanmakuEngine()

  private var displayLink: CADisplayLink?
  private var lastTimestamp: CFTimeInterval = 0
  private var activeLayers: [UInt64: OutlinedDanmakuLayer] = [:]
  private var recycledLayers: [OutlinedDanmakuLayer] = []
  private var widthCache: [String: CGSize] = [:]
  private var isRenderingPausedForPiP = false
  private var isDanmakuVisible = true

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isOpaque = false
    isUserInteractionEnabled = false
    clipsToBounds = true
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    engine.updateViewport(size: bounds.size, topSafePadding: max(10, safeAreaInsets.top + 6))
  }

  /// 应用用户弹幕渲染偏好（不透明度、字号、速度、区域、上限）。
  func applyPreferences(_ prefs: DanmakuPreferencesStore) {
    isDanmakuVisible = prefs.enabled
    isHidden = !isDanmakuVisible || isRenderingPausedForPiP
    engine.opacity = prefs.opacity
    if abs(engine.fontScale - prefs.fontScale) > 0.001 {
      widthCache.removeAll(keepingCapacity: true)
    }
    engine.fontScale = prefs.fontScale
    engine.userSpeed = prefs.speed
    engine.areaRatio = prefs.areaRatio
    engine.maxOnScreen = prefs.maxOnScreen
    if !isDanmakuVisible {
      recycleAllActiveLayers()
      stopDisplayLink()
    } else if !isRenderingPausedForPiP && !engine.items.isEmpty {
      startDisplayLinkIfNeeded()
    }
  }

  /// 加载离线处理完成的弹幕时间线并启动帧调度。
  func load(timeline: PreparedDanmakuTimeline, currentPositionMs: Int) {
    recycleAllActiveLayers()
    engine.load(items: timeline.items, currentPositionMs: currentPositionMs)
    if isDanmakuVisible && !isRenderingPausedForPiP && !timeline.items.isEmpty {
      startDisplayLinkIfNeeded()
    } else {
      stopDisplayLink()
    }
  }

  /// 同步播放器时间轴、播放/暂停与倍速状态。
  func syncPlayback(positionMs: Int, isPlaying: Bool, playbackRate: Double) {
    engine.syncPlayerClock(positionMs: positionMs, isPlaying: isPlaying, playbackRate: playbackRate)
    if !isDanmakuVisible || isRenderingPausedForPiP || engine.items.isEmpty {
      stopDisplayLink()
      return
    }
    if isPlaying {
      startDisplayLinkIfNeeded()
    }
  }

  /// 画中画（PiP）期间暂停渲染并隐藏弹幕层降低功耗。
  func setPictureInPictureActive(_ active: Bool) {
    isRenderingPausedForPiP = active
    isHidden = !isDanmakuVisible || active
    if active {
      recycleAllActiveLayers()
      stopDisplayLink()
    } else if isDanmakuVisible && !engine.items.isEmpty {
      startDisplayLinkIfNeeded()
    }
  }

  /// 彻底清空并停止帧循环（用于切集或销毁播放器）。
  func stopAndClear() {
    stopDisplayLink()
    engine.clearAll()
    recycleAllActiveLayers()
    widthCache.removeAll()
  }

  private func startDisplayLinkIfNeeded() {
    guard displayLink == nil else { return }
    lastTimestamp = 0
    let link = CADisplayLink(target: self, selector: #selector(handleFrame(_:)))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
    link.add(to: .main, forMode: .common)
    displayLink = link
  }

  private func stopDisplayLink() {
    displayLink?.invalidate()
    displayLink = nil
    lastTimestamp = 0
  }

  @objc private func handleFrame(_ link: CADisplayLink) {
    guard !isHidden, isDanmakuVisible, !isRenderingPausedForPiP else { return }
    let dt: TimeInterval
    if lastTimestamp == 0 {
      dt = 1.0 / 60.0
    } else {
      dt = max(0, link.timestamp - lastTimestamp)
    }
    lastTimestamp = link.timestamp
    stepFrame(dt: dt)
  }

  /// 推进一帧弹幕布局并同步活动图层。
  func stepFrame(dt: TimeInterval) {
    engine.step(dt: dt) { [weak self] text, fontSize in
      self?.measureText(text, fontSize: fontSize) ?? CGSize(width: 80, height: fontSize * 1.3)
    }
    syncLayersWithActiveSlots()
  }

  private func measureText(_ text: String, fontSize: CGFloat) -> CGSize {
    let key = "\(Int(fontSize.rounded()))|\(text)"
    if let cached = widthCache[key] {
      return cached
    }
    let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
    let size = (text as NSString).size(withAttributes: [.font: font])
    if widthCache.count > 1024 {
      widthCache.removeAll(keepingCapacity: true)
    }
    widthCache[key] = size
    return size
  }

  private func syncLayersWithActiveSlots() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)

    let activeIDs = Set(engine.activeSlots.map(\.id))
    for (id, layer) in activeLayers where !activeIDs.contains(id) {
      layer.removeFromSuperlayer()
      activeLayers.removeValue(forKey: id)
      if recycledLayers.count < 80 {
        recycledLayers.append(layer)
      }
    }

    let fontSize = engine.effectiveFontSize
    let opacityFloat = Float(engine.opacity)
    for slot in engine.activeSlots {
      let textLayer: OutlinedDanmakuLayer
      if let existing = activeLayers[slot.id] {
        textLayer = existing
      } else {
        textLayer = dequeueTextLayer()
        textLayer.contentsScale = window?.screen.scale ?? 3.0
        textLayer.configure(
          slot.displayText, colorRgb: slot.item.colorRgb, fontSize: fontSize)
        layer.addSublayer(textLayer)
        activeLayers[slot.id] = textLayer
      }
      textLayer.opacity = opacityFloat
      let outset = textLayer.outlineOutset
      textLayer.frame = CGRect(
        x: slot.x - outset.x,
        y: slot.y - outset.y,
        width: slot.width + outset.x * 2,
        height: slot.height + outset.y * 2)
    }

    CATransaction.commit()
  }

  private func dequeueTextLayer() -> OutlinedDanmakuLayer {
    if let reused = recycledLayers.popLast() {
      return reused
    }
    let textLayer = OutlinedDanmakuLayer()
    textLayer.contentsScale = window?.screen.scale ?? 3.0
    textLayer.isOpaque = false
    textLayer.backgroundColor = UIColor.clear.cgColor
    textLayer.needsDisplayOnBoundsChange = false
    return textLayer
  }

  private func recycleAllActiveLayers() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (_, layer) in activeLayers {
      layer.removeFromSuperlayer()
      if recycledLayers.count < 80 {
        recycledLayers.append(layer)
      }
    }
    activeLayers.removeAll(keepingCapacity: true)
    CATransaction.commit()
  }
}

/// 先绘制圆角外描边与柔和阴影，再整体覆盖纯色填充，避免 PingFang SC 重叠轮廓被黑线污染，
/// 并确保调整图层透明度时黑边不会从半透明文字内部透出。
private final class OutlinedDanmakuLayer: CALayer {
  private static let outlineStrokeWidth: CGFloat = 6.0
  private static let shadowOffset = CGSize(width: 0, height: 1)
  private static let shadowBlur: CGFloat = 2.0
  private static var outlineColor: UIColor { UIColor.black.withAlphaComponent(0.82) }
  private static var shadowColor: UIColor { UIColor.black.withAlphaComponent(0.72) }

  private var fillText: NSAttributedString?
  private var strokeText: NSAttributedString?
  private var textSize = CGSize.zero
  private(set) var outlineOutset = CGPoint.zero

  /// 更新单条弹幕的填充/描边属性并标记一次重绘，滚动期间仅平移 `frame` 复用位图缓存。
  func configure(_ text: String, colorRgb: UInt32, fontSize: CGFloat) {
    let r = CGFloat((colorRgb >> 16) & 0xFF) / 255.0
    let g = CGFloat((colorRgb >> 8) & 0xFF) / 255.0
    let b = CGFloat(colorRgb & 0xFF) / 255.0
    let fillColor = UIColor(red: r, green: g, blue: b, alpha: 1.0)
    let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
    let fill = NSAttributedString(
      string: text,
      attributes: [
        .font: font,
        .foregroundColor: fillColor,
      ])
    // 仅描边层使用正 strokeWidth，避免 PingFang SC 重叠字形轮廓被负描边盖在纯色填充上。
    let stroke = NSAttributedString(
      string: text,
      attributes: [
        .font: font,
        .foregroundColor: UIColor.clear,
        .strokeColor: Self.outlineColor,
        .strokeWidth: Self.outlineStrokeWidth,
      ])
    fillText = fill
    strokeText = stroke
    textSize = fill.size()
    let horizontal = ceil(fontSize * Self.outlineStrokeWidth / 200 + Self.shadowBlur + 1)
    let vertical = ceil(
      fontSize * Self.outlineStrokeWidth / 200 + Self.shadowBlur + abs(Self.shadowOffset.height)
        + 1)
    outlineOutset = CGPoint(x: horizontal, y: vertical)
    setNeedsDisplay()
  }

  /// 在同一原点依次绘制圆角外描边层与纯色填充层，使用 `draw(at:)` 防止浮点误差导致意外换行。
  override func draw(in ctx: CGContext) {
    guard let fillText, let strokeText else { return }
    let origin = CGPoint(x: outlineOutset.x, y: (bounds.height - textSize.height) / 2)
    UIGraphicsPushContext(ctx)
    defer { UIGraphicsPopContext() }
    ctx.saveGState()
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.setShadow(
      offset: Self.shadowOffset, blur: Self.shadowBlur, color: Self.shadowColor.cgColor)
    strokeText.draw(at: origin)
    ctx.restoreGState()
    fillText.draw(at: origin)
  }
}
