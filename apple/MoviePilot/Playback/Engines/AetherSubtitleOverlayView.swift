import AVFoundation
import AetherEngine
import CoreText
import MoviePilotCore
import UIKit

/// 在视频可见区绘制引擎提供的文本、富文本和蓝光位图字幕。
@MainActor
final class AetherSubtitleOverlayView: UIView {
  private var cues: [SubtitleCue] = []
  private var pictureRect = CGRect.zero
  private var pictureSize = CGSize.zero
  private var fill = false
  private var renderedViews: [UIView] = []
  private var fonts: SubtitleFontLibrary.Playback?
  private var registeredFonts: [URL] = []
  /// 字幕字号缩放倍率，支持在播放过程中动态调整并即时重排。
  var fontScale: CGFloat = CGFloat(PlaybackEnginePreferences.subtitleScale) {
    didSet {
      let clamped = max(0.5, min(2.0, fontScale))
      if fontScale != clamped {
        fontScale = clamped
        return
      }
      guard abs(fontScale - oldValue) > 0.001 else { return }
      if !cues.isEmpty { setNeedsLayout() }
    }
  }
  private let plainText = PlaybackEnginePreferences.ignoreAssStyle

  /// 字幕不拦截点击、拖动与播放器控件。
  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    clipsToBounds = true
  }

  /// 播放器只通过代码创建字幕层。
  required init?(coder: NSCoder) { nil }

  /// 在当前会话内注册已验证的自定义字体。目录快照保留到播放结束。
  func installFonts(_ fonts: SubtitleFontLibrary.Playback) {
    self.fonts = fonts
    let urls =
      (try? FileManager.default.contentsOfDirectory(
        at: fonts.directory, includingPropertiesForKeys: nil)) ?? []
    registeredFonts = urls.filter { CTFontManagerRegisterFontsForURL($0 as CFURL, .process, nil) }
    setNeedsLayout()
  }

  /// 撤销本次会话注册的字体。
  func releaseFonts() {
    for url in registeredFonts {
      CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
    }
    registeredFonts.removeAll()
    fonts = nil
  }

  /// 与原生视频层或软解画面的宽高比同步。
  func updateVideoRect(_ rect: CGRect, pictureSize: CGSize, fill: Bool) {
    guard rect != pictureRect || pictureSize != self.pictureSize || fill != self.fill else {
      return
    }
    pictureRect = rect
    self.pictureSize = pictureSize
    self.fill = fill
    if !cues.isEmpty { setNeedsLayout() }
  }

  /// 字幕集合变化时才重建视图，普通时钟刷新不触发布局。
  func render(_ visible: [SubtitleCue]) {
    guard
      visible.count != cues.count
        || zip(visible, cues).contains(where: { cue, prior in
          cue.id != prior.id || cue.startTime != prior.startTime || cue.text != prior.text
        })
    else { return }
    cues = visible
    setNeedsLayout()
  }

  /// 按源画面定位位图，文本的默认位置取当前可见画面底部。
  override func layoutSubviews() {
    super.layoutSubviews()
    for view in renderedViews { view.removeFromSuperview() }
    renderedViews.removeAll(keepingCapacity: true)
    let video = fittedVideoRect()
    let visible = bounds.intersection(video)
    guard !visible.isEmpty else { return }
    var lastTextBottom = visible.maxY - max(12, visible.height * 0.06)
    for cue in cues.reversed() {
      switch cue.body {
      case .image(let image):
        let imageView = UIImageView(image: UIImage(cgImage: image.cgImage))
        let canvasHeight =
          image.canvasSize.width > 0
          ? video.width * image.canvasSize.height / image.canvasSize.width
          : video.height
        imageView.frame = CGRect(
          x: video.minX + video.width * image.position.minX,
          y: video.midY - canvasHeight / 2 + canvasHeight * image.position.minY,
          width: video.width * image.position.width, height: canvasHeight * image.position.height)
        addSubview(imageView)
        renderedViews.append(imageView)
      case .text, .richText:
        let label = makeLabel(for: cue, height: visible.height)
        let maximumWidth = visible.width * 0.92
        let size = label.sizeThatFits(CGSize(width: maximumWidth, height: .greatestFiniteMagnitude))
        let alignment = plainText ? nil : cue.placement?.alignment
        let position = plainText ? nil : cue.placement?.position
        let anchorX = CGFloat(((alignment ?? 2) - 1) % 3) / 2
        let anchorY = 1 - CGFloat(((alignment ?? 2) - 1) / 3) / 2
        let x =
          position.map { video.minX + $0.x * video.width }
          ?? (visible.minX + visible.width * (0.04 + anchorX * 0.92))
        let y =
          position.map { video.minY + $0.y * video.height }
          ?? (anchorY == 1
            ? lastTextBottom : visible.minY + visible.height * (0.06 + anchorY * 0.88))
        label.frame =
          CGRect(
            x: x - size.width * anchorX, y: y - size.height * anchorY,
            width: size.width, height: size.height
          ).integral
        if position == nil && anchorY == 1 { lastTextBottom = label.frame.minY - 3 }
        addSubview(label)
        renderedViews.append(label)
      }
    }
  }

  /// 计算字幕画布与视频的实际交集，保留画面裁切前的定位坐标。
  private func fittedVideoRect() -> CGRect {
    if !pictureRect.isEmpty { return pictureRect }
    guard pictureSize.width > 0, pictureSize.height > 0 else { return bounds }
    if !fill { return AVMakeRect(aspectRatio: pictureSize, insideRect: bounds) }
    let factor = max(bounds.width / pictureSize.width, bounds.height / pictureSize.height)
    let width = pictureSize.width * factor
    let height = pictureSize.height * factor
    return CGRect(
      x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
  }

  /// 渲染解析后的 ASS 属性，简化模式和普通文本采用同一字号与字色。
  private func makeLabel(for cue: SubtitleCue, height: CGFloat) -> UILabel {
    let label = OutlinedSubtitleLabel()
    label.numberOfLines = 0
    label.textAlignment = .center
    let size = min(38, max(15, height * 0.054)) * fontScale
    let fallback =
      fonts.flatMap { UIFont.fontNames(forFamilyName: $0.family).first }
      .flatMap { UIFont(name: $0, size: size) }
      ?? UIFont.systemFont(ofSize: size, weight: .semibold)
    let fillText = NSMutableAttributedString()
    let strokeText = NSMutableAttributedString()
    let runs: [SubtitleTextRun]
    if !plainText, case .richText(let tagged) = cue.body {
      runs = tagged
    } else {
      runs = [SubtitleTextRun(text: cue.text ?? "", color: nil)]
    }
    var maxPointSize = size
    for run in runs {
      let pointSize = run.fontSize.map { size * max(0.6, min(2, CGFloat($0) / 24)) } ?? size
      maxPointSize = max(maxPointSize, pointSize)
      let base =
        run.fontName.flatMap { UIFont(name: $0, size: pointSize) }
        ?? fallback.withSize(pointSize)
      var traits = base.fontDescriptor.symbolicTraits
      if run.isBold { traits.insert(.traitBold) }
      if run.isItalic { traits.insert(.traitItalic) }
      let font =
        base.fontDescriptor.withSymbolicTraits(traits).map {
          UIFont(descriptor: $0, size: pointSize)
        } ?? base
      let color =
        run.color.map {
          UIColor(
            red: CGFloat($0.r) / 255, green: CGFloat($0.g) / 255,
            blue: CGFloat($0.b) / 255, alpha: 1)
        } ?? .white
      fillText.append(
        NSAttributedString(
          string: run.text,
          attributes: [
            .font: font, .foregroundColor: color,
            .underlineStyle: run.isUnderlined ? NSUnderlineStyle.single.rawValue : 0,
            .strikethroughStyle: run.isStruckThrough ? NSUnderlineStyle.single.rawValue : 0,
          ]))
      // 仅描边层使用正 strokeWidth，避免 PingFang SC 重叠字形轮廓被负描边盖在纯白填充上。
      strokeText.append(
        NSAttributedString(
          string: run.text,
          attributes: [
            .font: font, .foregroundColor: UIColor.clear, .strokeColor: UIColor.black,
            .strokeWidth: OutlinedSubtitleLabel.outlineStrokeWidth,
          ]))
    }
    label.configure(fillText: fillText, strokeText: strokeText, maxFontSize: maxPointSize)
    return label
  }
}

/// 先绘制圆角黑边与柔和阴影，再覆盖纯净字色填充，防止中文字形内部出现黑线污染。
@MainActor
private final class OutlinedSubtitleLabel: UILabel {
  static let outlineStrokeWidth: CGFloat = 8.0
  private static let shadowOffset = CGSize(width: 0, height: 1)
  private static let shadowBlur: CGFloat = 2.0
  private static let shadowColor = UIColor.black.withAlphaComponent(0.6)

  private let strokeLabel = UILabel()
  private var outlineInsets = UIEdgeInsets.zero

  /// 同步填充文本与描边文本，并根据最大字号预留外描边和阴影边距。
  func configure(
    fillText: NSAttributedString, strokeText: NSAttributedString, maxFontSize: CGFloat
  ) {
    attributedText = fillText
    strokeLabel.numberOfLines = numberOfLines
    strokeLabel.textAlignment = textAlignment
    strokeLabel.lineBreakMode = lineBreakMode
    strokeLabel.attributedText = strokeText
    let horizontal = ceil(maxFontSize * Self.outlineStrokeWidth / 200 + Self.shadowBlur + 1)
    let vertical = ceil(
      maxFontSize * Self.outlineStrokeWidth / 200 + Self.shadowBlur + abs(Self.shadowOffset.height)
        + 1)
    outlineInsets = UIEdgeInsets(
      top: vertical, left: horizontal, bottom: vertical, right: horizontal)
  }

  /// 为外描边和阴影扩展测量区域，避免首尾笔画和底边被裁剪。
  override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int)
    -> CGRect
  {
    let inner = super.textRect(
      forBounds: bounds.inset(by: outlineInsets), limitedToNumberOfLines: numberOfLines)
    return inner.inset(
      by: UIEdgeInsets(
        top: -outlineInsets.top, left: -outlineInsets.left,
        bottom: -outlineInsets.bottom, right: -outlineInsets.right))
  }

  /// 以相同的内缩区域和行布局先后绘制描边层与纯色填充层。
  override func drawText(in rect: CGRect) {
    let insetRect = rect.inset(by: outlineInsets)
    if let context = UIGraphicsGetCurrentContext() {
      strokeLabel.bounds = bounds
      strokeLabel.numberOfLines = numberOfLines
      strokeLabel.textAlignment = textAlignment
      strokeLabel.lineBreakMode = lineBreakMode
      context.saveGState()
      context.setLineJoin(.round)
      context.setLineCap(.round)
      context.setShadow(
        offset: Self.shadowOffset, blur: Self.shadowBlur, color: Self.shadowColor.cgColor)
      strokeLabel.drawText(in: insetRect)
      context.restoreGState()
    }
    super.drawText(in: insetRect)
  }
}
