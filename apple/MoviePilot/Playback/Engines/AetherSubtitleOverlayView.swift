import AVFoundation
import AetherEngine
import CoreText
import MediaAccessibility
import MoviePilotCore
import UIKit

/// 系统辅助功能字幕外观快照（读取 `MediaAccessibility` 的字体、前景、背景与描边设置）。
struct SystemCaptionAppearanceSnapshot: Equatable {
  let foregroundColor: UIColor
  let backgroundColor: UIColor
  let windowColor: UIColor
  let textEdgeStyle: MACaptionAppearanceTextEdgeStyle
  let relativeScale: CGFloat
  let fontDescriptor: UIFontDescriptor?

  /// 从系统偏好即时采集当前字幕样式，供“跟随系统字幕样式”模式渲染。
  @MainActor
  static func current() -> Self {
    var behavior = MACaptionAppearanceBehavior.useValue
    let fgCG = MACaptionAppearanceCopyForegroundColor(.user, &behavior).takeRetainedValue()
    let fgAlpha = MACaptionAppearanceGetForegroundOpacity(.user, &behavior)
    let bgCG = MACaptionAppearanceCopyBackgroundColor(.user, &behavior).takeRetainedValue()
    let bgAlpha = MACaptionAppearanceGetBackgroundOpacity(.user, &behavior)
    let winCG = MACaptionAppearanceCopyWindowColor(.user, &behavior).takeRetainedValue()
    let winAlpha = MACaptionAppearanceGetWindowOpacity(.user, &behavior)
    let edge = MACaptionAppearanceGetTextEdgeStyle(.user, &behavior)
    let relSize = MACaptionAppearanceGetRelativeCharacterSize(.user, &behavior)
    let ctDesc = MACaptionAppearanceCopyFontDescriptorForStyle(.user, &behavior, .default)
      .takeRetainedValue()

    let fg = UIColor(cgColor: fgCG).withAlphaComponent(
      max(0.2, min(1.0, fgAlpha > 0 ? fgAlpha : 1)))
    let bg = UIColor(cgColor: bgCG).withAlphaComponent(max(0, min(1.0, bgAlpha)))
    let win = UIColor(cgColor: winCG).withAlphaComponent(max(0, min(1.0, winAlpha)))
    let clampedScale: CGFloat = relSize.isFinite && relSize > 0.3 ? min(2.2, relSize) : 1.0
    return Self(
      foregroundColor: fg,
      backgroundColor: bg,
      windowColor: win,
      textEdgeStyle: edge,
      relativeScale: clampedScale,
      fontDescriptor: ctDesc as UIFontDescriptor
    )
  }
}

/// 在视频可见区绘制引擎提供的文本、富文本和蓝光位图字幕。
/// 支持两种渲染风格：内封 ASS 富样式与动态字体（延迟到台词边界切换，杜绝句中闪烁），以及 Apple 系统辅助功能字幕样式。
@MainActor
final class AetherSubtitleOverlayView: UIView {
  private var cues: [SubtitleCue] = []
  private var pictureRect = CGRect.zero
  private var pictureSize = CGSize.zero
  private var fill = false
  private var renderedViews: [UIView] = []
  private var fonts: SubtitleFontLibrary.Playback?
  private var registeredFonts: [URL] = []
  private var embeddedFontDirectory: URL?
  private var registeredEmbeddedFontKeys: Set<String> = []
  private var registeredEmbeddedFontURLs: [URL] = []
  private var pendingFontRelayout = false
  private var fontSwapDeadlineTask: Task<Void, Never>?
  private var lastVoiceOverAnnouncement: String = ""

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

  /// 字幕渲染模式：内封富样式与系统样式可随时无感切换。
  var renderMode: PlaybackSubtitleRenderMode = PlaybackEnginePreferences.subtitleRenderMode {
    didSet {
      guard renderMode != oldValue else { return }
      setNeedsLayout()
    }
  }

  /// 仅显示强制位图字幕（如外语对白与路牌标识），用于 PGS / DVD 字幕轨。
  var forcedOnly: Bool = false {
    didSet {
      guard forcedOnly != oldValue else { return }
      setNeedsLayout()
    }
  }

  /// 底部安全避让高度（播放器控制栏展开时将字幕轻微抬高，不与进度条重叠）。
  var bottomClearance: CGFloat = 0 {
    didSet {
      guard abs(bottomClearance - oldValue) > 0.5 else { return }
      if !cues.isEmpty { setNeedsLayout() }
    }
  }

  private var usesSystemCaptionStyle: Bool {
    renderMode == .system
  }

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
    scheduleFontRelayout()
  }

  #if !AETHER_ENGINE_LEGACY
    /// 动态注册容器内封字体附件（如 MKV 动画片源附带的 TTF/OTF/TTC 字体），支持首帧后增量到达。
    func installEmbeddedFontAttachments(_ attachments: [FontAttachment]) {
      guard !attachments.isEmpty else { return }
      let dir: URL
      if let existing = embeddedFontDirectory {
        dir = existing
      } else {
        guard
          let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return }
        let created = base.appendingPathComponent(
          "SubtitleEmbeddedFonts-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
        embeddedFontDirectory = created
        dir = created
      }

      var newlyRegistered = false
      for attachment in attachments {
        let key = "\(attachment.filename)#\(attachment.data.count)"
        guard !attachment.data.isEmpty, registeredEmbeddedFontKeys.insert(key).inserted else {
          continue
        }
        let safeName =
          attachment.filename
          .components(separatedBy: CharacterSet(charactersIn: "/\\:")).last ?? "font.ttf"
        let dest = dir.appendingPathComponent("\(registeredEmbeddedFontURLs.count)_\(safeName)")
        do {
          try attachment.data.write(to: dest, options: .atomic)
          if CTFontManagerRegisterFontsForURL(dest as CFURL, .process, nil) {
            registeredEmbeddedFontURLs.append(dest)
            newlyRegistered = true
          } else {
            try? FileManager.default.removeItem(at: dest)
          }
        } catch {
          continue
        }
      }

      if newlyRegistered {
        scheduleFontRelayout()
      }
    }
  #endif

  /// 延迟字体生效到下一句台词边界（最长等待 3 秒），防止动画首帧后字体刚到时当前字幕突然闪跳。
  private func scheduleFontRelayout() {
    if cues.isEmpty {
      pendingFontRelayout = false
      fontSwapDeadlineTask?.cancel()
      fontSwapDeadlineTask = nil
      return
    }
    pendingFontRelayout = true
    fontSwapDeadlineTask?.cancel()
    fontSwapDeadlineTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(3))
      guard let self, !Task.isCancelled, self.pendingFontRelayout else { return }
      self.pendingFontRelayout = false
      self.setNeedsLayout()
    }
  }

  /// 撤销本次会话注册的自定义及内封字体，并清理临时字体目录。
  func releaseFonts() {
    fontSwapDeadlineTask?.cancel()
    fontSwapDeadlineTask = nil
    pendingFontRelayout = false
    for url in registeredFonts {
      CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
    }
    registeredFonts.removeAll()
    for url in registeredEmbeddedFontURLs {
      CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
    }
    registeredEmbeddedFontURLs.removeAll()
    registeredEmbeddedFontKeys.removeAll()
    if let dir = embeddedFontDirectory {
      try? FileManager.default.removeItem(at: dir)
      embeddedFontDirectory = nil
    }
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

  /// 字幕集合变化时才重建视图，普通时钟刷新不触发布局；台词切换时一并生效待应用的嵌入式字体。
  func render(_ visible: [SubtitleCue]) {
    let filtered: [SubtitleCue]
    if forcedOnly {
      filtered = visible.filter { cue in
        #if !AETHER_ENGINE_LEGACY
          if case .image = cue.body { return cue.isForced }
        #endif
        return true
      }
    } else {
      filtered = visible
    }

    let changed =
      filtered.count != cues.count
      || zip(filtered, cues).contains(where: { cue, prior in
        cue.id != prior.id || cue.startTime != prior.startTime || cue.text != prior.text
      })
    guard changed || (pendingFontRelayout && filtered.isEmpty) else { return }
    if pendingFontRelayout {
      pendingFontRelayout = false
      fontSwapDeadlineTask?.cancel()
      fontSwapDeadlineTask = nil
    }
    cues = filtered
    announceForVoiceOverIfNeeded(filtered)
    setNeedsLayout()
  }

  /// 开启 VoiceOver 时朗读当前文本字幕或内核 OCR 识别出的位图字幕对白。
  private func announceForVoiceOverIfNeeded(_ visible: [SubtitleCue]) {
    guard UIAccessibility.isVoiceOverRunning else { return }
    var spokenParts: [String] = []
    for cue in visible {
      switch cue.body {
      case .text(let s):
        let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { spokenParts.append(clean) }
      case .richText(let runs):
        let clean = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { spokenParts.append(clean) }
      case .image(let image):
        #if !AETHER_ENGINE_LEGACY
          if let recognized = image.recognizedText, !recognized.lines.isEmpty {
            let lineText = recognized.lines.map(\.text).joined(separator: " ")
              .trimmingCharacters(in: .whitespacesAndNewlines)
            if !lineText.isEmpty { spokenParts.append(lineText) }
          }
        #endif
      }
    }
    let combined = spokenParts.joined(separator: " ")
    guard !combined.isEmpty, combined != lastVoiceOverAnnouncement else { return }
    lastVoiceOverAnnouncement = combined
    UIAccessibility.post(notification: .announcement, argument: combined)
  }

  /// 按源画面定位位图，文本的默认位置取当前可见画面底部。
  override func layoutSubviews() {
    super.layoutSubviews()
    for view in renderedViews { view.removeFromSuperview() }
    renderedViews.removeAll(keepingCapacity: true)
    let video = fittedVideoRect()
    let visible = bounds.intersection(video)
    guard !visible.isEmpty else { return }

    let systemStyle = usesSystemCaptionStyle ? SystemCaptionAppearanceSnapshot.current() : nil
    let baseBottomInset = max(12, visible.height * 0.06) + bottomClearance
    var lastTextBottom = visible.maxY - min(baseBottomInset, visible.height * 0.45)

    for cue in cues.reversed() {
      switch cue.body {
      case .image(let image):
        #if !AETHER_ENGINE_LEGACY
          if let systemStyle, let recognized = image.recognizedText, !recognized.lines.isEmpty {
            let ocrText = recognized.lines.map(\.text).joined(separator: "\n")
            let label = makeSystemStyledLabel(
              text: ocrText, height: visible.height, style: systemStyle)
            let maxWidth = visible.width * 0.90
            let size = label.sizeThatFits(
              CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
            label.frame =
              CGRect(
                x: visible.midX - size.width / 2,
                y: lastTextBottom - size.height,
                width: size.width,
                height: size.height
              ).integral
            lastTextBottom = label.frame.minY - 6
            addSubview(label)
            renderedViews.append(label)
            continue
          }
        #endif
        let imageView = UIImageView(image: UIImage(cgImage: image.cgImage))
        let canvasHeight =
          image.canvasSize.width > 0
          ? video.width * image.canvasSize.height / image.canvasSize.width
          : video.height
        var frame = CGRect(
          x: video.minX + video.width * image.position.minX,
          y: video.midY - canvasHeight / 2 + canvasHeight * image.position.minY,
          width: video.width * image.position.width, height: canvasHeight * image.position.height)
        if bottomClearance > 0, frame.maxY > visible.maxY - bottomClearance {
          frame.origin.y = max(visible.minY + 12, frame.origin.y - bottomClearance)
        }
        imageView.frame = frame
        addSubview(imageView)
        renderedViews.append(imageView)

      case .text, .richText:
        let label: UIView
        let maximumWidth = visible.width * 0.92
        if let systemStyle {
          label = makeSystemStyledLabel(
            text: cue.text ?? "", height: visible.height, style: systemStyle)
        } else {
          label = makeEmbeddedStyledLabel(for: cue, height: visible.height)
        }
        let size = label.sizeThatFits(CGSize(width: maximumWidth, height: .greatestFiniteMagnitude))
        let alignment = usesSystemCaptionStyle ? nil : cue.placement?.alignment
        let position = usesSystemCaptionStyle ? nil : cue.placement?.position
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
        if position == nil && anchorY == 1 { lastTextBottom = label.frame.minY - 4 }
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

  /// 按 Apple 系统「辅助功能 → 字幕与隐藏式字幕」设定绘制纯文本字幕。
  private func makeSystemStyledLabel(
    text: String, height: CGFloat, style: SystemCaptionAppearanceSnapshot
  ) -> UILabel {
    let label = OutlinedSubtitleLabel()
    label.numberOfLines = 0
    label.textAlignment = .center
    let baseSize = min(44, max(16, height * 0.052)) * fontScale * style.relativeScale
    let font: UIFont
    if let desc = style.fontDescriptor {
      font = UIFont(descriptor: desc, size: baseSize)
    } else {
      font = UIFont.systemFont(ofSize: baseSize, weight: .semibold)
    }

    var fillAttrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: style.foregroundColor,
    ]
    if style.backgroundColor.cgColor.alpha > 0.01 {
      fillAttrs[.backgroundColor] = style.backgroundColor
    }
    let fillText = NSAttributedString(string: text, attributes: fillAttrs)
    let strokeWidth: CGFloat
    switch style.textEdgeStyle {
    case .none: strokeWidth = 0
    case .uniform: strokeWidth = 9.0
    case .dropShadow, .raised, .depressed, .undefined: strokeWidth = 6.0
    @unknown default: strokeWidth = 6.0
    }
    let strokeText = NSAttributedString(
      string: text,
      attributes: [
        .font: font,
        .foregroundColor: UIColor.clear,
        .strokeColor: UIColor.black.withAlphaComponent(strokeWidth > 0 ? 0.92 : 0),
        .strokeWidth: strokeWidth,
      ])
    label.configure(
      fillText: fillText, strokeText: strokeText, maxFontSize: baseSize,
      strokeWidthOverride: strokeWidth)
    if style.windowColor.cgColor.alpha > 0.01 {
      label.backgroundColor = style.windowColor
      label.layer.cornerRadius = 10
      label.layer.masksToBounds = true
    }
    return label
  }

  /// 渲染解析后的 ASS 富文本属性并匹配容器内封或用户自定义字体。
  private func makeEmbeddedStyledLabel(for cue: SubtitleCue, height: CGFloat) -> UILabel {
    let label = OutlinedSubtitleLabel()
    label.numberOfLines = 0
    label.textAlignment = .center
    let size = min(44, max(16, height * 0.054)) * fontScale
    let fallback =
      fonts.flatMap { UIFont.fontNames(forFamilyName: $0.family).first }
      .flatMap { UIFont(name: $0, size: size) }
      ?? UIFont.systemFont(ofSize: size, weight: .semibold)
    let fillText = NSMutableAttributedString()
    let strokeText = NSMutableAttributedString()
    let runs: [SubtitleTextRun]
    if case .richText(let tagged) = cue.body {
      runs = tagged
    } else {
      runs = [SubtitleTextRun(text: cue.text ?? "", color: nil)]
    }
    var maxPointSize = size
    for run in runs {
      let pointSize = run.fontSize.map { size * max(0.6, min(2, CGFloat($0) / 24)) } ?? size
      maxPointSize = max(maxPointSize, pointSize)
      let base =
        run.fontName.flatMap { resolveFont(named: $0, size: pointSize) }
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

  /// 支持按 PostScript 名称或字体族名查找已注册的嵌入式字体。
  private func resolveFont(named rawName: String, size: CGFloat) -> UIFont? {
    let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if let direct = UIFont(name: trimmed, size: size) {
      return direct
    }
    if let familyFirst = UIFont.fontNames(forFamilyName: trimmed).first,
      let byFamily = UIFont(name: familyFirst, size: size)
    {
      return byFamily
    }
    return nil
  }
}

/// 先绘制圆角黑边与柔和阴影，再覆盖纯净字色填充，防止中文字形内部出现黑线污染。
@MainActor
private final class OutlinedSubtitleLabel: UILabel {
  static let outlineStrokeWidth: CGFloat = 8.0
  private static let shadowOffset = CGSize(width: 0, height: 1)
  private static let shadowBlur: CGFloat = 2.5
  private static let shadowColor = UIColor.black.withAlphaComponent(0.68)

  private let strokeLabel = UILabel()
  private var outlineInsets = UIEdgeInsets.zero
  private var drawsStroke = true

  /// 同步填充文本与描边文本，并根据最大字号预留外描边和阴影边距。
  func configure(
    fillText: NSAttributedString,
    strokeText: NSAttributedString,
    maxFontSize: CGFloat,
    strokeWidthOverride: CGFloat? = nil
  ) {
    let strokeW = strokeWidthOverride ?? Self.outlineStrokeWidth
    drawsStroke = strokeW > 0
    attributedText = fillText
    strokeLabel.numberOfLines = numberOfLines
    strokeLabel.textAlignment = textAlignment
    strokeLabel.lineBreakMode = lineBreakMode
    strokeLabel.attributedText = strokeText
    let horizontal = ceil(maxFontSize * strokeW / 200 + Self.shadowBlur + 4)
    let vertical = ceil(
      maxFontSize * strokeW / 200 + Self.shadowBlur + abs(Self.shadowOffset.height) + 2)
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
    if drawsStroke, let context = UIGraphicsGetCurrentContext() {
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
