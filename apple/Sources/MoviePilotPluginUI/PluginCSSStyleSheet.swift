import Foundation

/// 声明式插件样式节点上下文：记录标签、类名、行内样式及父/前序兄弟节点，供安全 CSS 选择器匹配。
public struct PluginCSSNodeContext: Sendable {
  public let tag: String
  public let classes: Set<String>
  public let inlineStyle: String?
  public let attributes: Set<String>
  public let ancestors: [PluginCSSAncestor]
  public let previousSibling: PluginCSSAncestor?

  public init(
    tag: String,
    classes: Set<String>,
    inlineStyle: String? = nil,
    attributes: Set<String> = [],
    ancestors: [PluginCSSAncestor] = [],
    previousSibling: PluginCSSAncestor? = nil
  ) {
    self.tag = tag.lowercased()
    self.classes = Set(classes.map { $0.lowercased() })
    self.inlineStyle = inlineStyle
    self.attributes = Set(attributes.map { $0.lowercased() })
    self.ancestors = ancestors
    self.previousSibling = previousSibling
  }

  public var asAncestor: PluginCSSAncestor {
    PluginCSSAncestor(tag: tag, classes: classes, attributes: attributes)
  }
}

/// 精简的祖先或前序兄弟节点快照，避免在匹配时持有完整 JSON 子树。
public struct PluginCSSAncestor: Sendable, Equatable {
  public let tag: String
  public let classes: Set<String>
  public let attributes: Set<String>

  public init(tag: String, classes: Set<String>, attributes: Set<String> = []) {
    self.tag = tag.lowercased()
    self.classes = Set(classes.map { $0.lowercased() })
    self.attributes = Set(attributes.map { $0.lowercased() })
  }
}

/// 受限 CSS 语义颜色值，由 UI 层按实时深浅色与主题色板解析。
public indirect enum PluginCSSColorValue: Sendable, Equatable {
  case srgb(r: Double, g: Double, b: Double, a: Double)
  case themePrimary(alpha: Double)
  case themeSuccess(alpha: Double)
  case themeWarning(alpha: Double)
  case themeError(alpha: Double)
  case themeInfo(alpha: Double)
  case themeSurface(alpha: Double)
  case themeOnSurface(alpha: Double)
  case clear
  case mix(first: PluginCSSColorValue, firstWeight: Double, second: PluginCSSColorValue)
}

/// CSS 逻辑四边尺寸（pt）。
public struct PluginCSSEdges: Sendable, Equatable {
  public var top: Double
  public var trailing: Double
  public var bottom: Double
  public var leading: Double

  public static let zero = PluginCSSEdges(top: 0, trailing: 0, bottom: 0, leading: 0)

  public init(top: Double = 0, trailing: Double = 0, bottom: Double = 0, leading: Double = 0) {
    self.top = top
    self.trailing = trailing
    self.bottom = bottom
    self.leading = leading
  }

  public var isZero: Bool {
    top == 0 && trailing == 0 && bottom == 0 && leading == 0
  }
}

/// 单边或全边框样式。
public struct PluginCSSBorder: Sendable, Equatable {
  public let width: Double
  public let color: PluginCSSColorValue?

  public init(width: Double, color: PluginCSSColorValue?) {
    self.width = width
    self.color = color
  }
}

/// 受限 CSS 行列间距。
public struct PluginCSSGap: Sendable, Equatable {
  public let row: Double
  public let column: Double

  public init(row: Double, column: Double) {
    self.row = row
    self.column = column
  }
}

/// 命中的 `::before` 装饰块样式（如标题左侧竖条）。
public struct PluginCSSPseudoBar: Sendable, Equatable {
  public let width: Double
  public let height: Double
  public let cornerRadius: Double
  public let background: PluginCSSColorValue?

  public init(
    width: Double,
    height: Double,
    cornerRadius: Double,
    background: PluginCSSColorValue?
  ) {
    self.width = width
    self.height = height
    self.cornerRadius = cornerRadius
    self.background = background
  }
}

/// 节点在给定容器宽度下解析出的受限计算样式。
public struct PluginCSSComputedStyle: Sendable {
  private let declarations: [String: String]
  public let beforePseudo: PluginCSSPseudoBar?

  public init(declarations: [String: String], beforePseudo: PluginCSSPseudoBar? = nil) {
    self.declarations = declarations
    self.beforePseudo = beforePseudo
  }

  public static let empty = PluginCSSComputedStyle(declarations: [:])

  public subscript(_ property: String) -> String? {
    declarations[property.lowercased()]
  }

  public var isEmpty: Bool {
    declarations.isEmpty && beforePseudo == nil
  }

  public var display: String? {
    declarations["display"]?.lowercased()
  }

  public var position: String? {
    declarations["position"]?.lowercased()
  }

  public var flexDirection: String? {
    declarations["flex-direction"]?.lowercased()
  }

  public var flexWrap: String? {
    declarations["flex-wrap"]?.lowercased()
  }

  public var justifyContent: String? {
    declarations["justify-content"]?.lowercased()
  }

  public var alignItems: String? {
    declarations["align-items"]?.lowercased()
  }

  public var textAlign: String? {
    declarations["text-align"]?.lowercased()
  }

  public var overflowHidden: Bool {
    declarations["overflow"]?.lowercased() == "hidden"
  }

  public var isLineClamp: Int? {
    guard let raw = declarations["-webkit-line-clamp"] ?? declarations["line-clamp"],
      let value = Int(raw.trimmingCharacters(in: .whitespaces)), value > 0
    else { return nil }
    return value
  }

  public var isNoWrap: Bool {
    declarations["white-space"]?.lowercased() == "nowrap"
  }

  public var usesTabularDigits: Bool {
    declarations["font-variant-numeric"]?.lowercased().contains("tabular-nums") == true
  }

  public var gridColumnCount: Int? {
    guard let raw = declarations["grid-template-columns"]?.lowercased() else { return nil }
    guard let range = raw.range(of: #"repeat\(\s*(\d+)\s*,"#, options: .regularExpression) else {
      return nil
    }
    let matched = String(raw[range])
    let digits = matched.filter(\.isNumber)
    guard let count = Int(digits), count >= 1, count <= 12 else { return nil }
    return count
  }

  public var gap: PluginCSSGap? {
    guard let raw = declarations["gap"] else { return nil }
    let tokens = raw.split(whereSeparator: \.isWhitespace).compactMap { Self.parseLength(String($0)) }
    if tokens.count == 1 {
      return PluginCSSGap(row: tokens[0], column: tokens[0])
    } else if tokens.count >= 2 {
      return PluginCSSGap(row: tokens[0], column: tokens[1])
    }
    return nil
  }

  public var fontSize: Double? {
    Self.parseLength(declarations["font-size"])
  }

  public var fontWeight: Int? {
    guard let raw = declarations["font-weight"]?.lowercased() else { return nil }
    switch raw {
    case "bold": return 700
    case "normal": return 400
    default: return Int(raw)
    }
  }

  public var lineHeight: Double? {
    guard let raw = declarations["line-height"] else { return nil }
    if let px = Self.parseLength(raw, requireUnit: true) {
      return px
    }
    if let ratio = Double(raw), ratio > 0, ratio < 5 {
      return (fontSize ?? 14) * ratio
    }
    return nil
  }

  public var letterSpacing: Double? {
    Self.parseSignedLength(declarations["letter-spacing"])
  }

  public var width: Double? { Self.parseLength(declarations["width"]) }
  public var minWidth: Double? { Self.parseLength(declarations["min-width"]) }
  public var height: Double? { Self.parseLength(declarations["height"]) }
  public var minHeight: Double? { Self.parseLength(declarations["min-height"]) }
  public var cornerRadius: Double? { Self.parseLength(declarations["border-radius"]) }

  public var aspectRatio: Double? {
    guard let raw = declarations["aspect-ratio"] else { return nil }
    let parts = raw.split(separator: "/").compactMap {
      Double($0.trimmingCharacters(in: .whitespaces))
    }
    if parts.count == 2, parts[0] > 0, parts[1] > 0 {
      return parts[0] / parts[1]
    }
    if let single = Double(raw), single.isFinite, single > 0 {
      return single
    }
    return nil
  }

  public var color: PluginCSSColorValue? {
    Self.parseColor(declarations["color"])
  }

  public var backgroundColor: PluginCSSColorValue? {
    Self.parseColor(declarations["background-color"] ?? declarations["background"])
  }

  public var border: PluginCSSBorder? {
    guard let raw = declarations["border"] else { return nil }
    let parsed = Self.parseBorder(raw)
    if let overrideColor = Self.parseColor(declarations["border-color"]) {
      return PluginCSSBorder(width: parsed?.width ?? 1, color: overrideColor)
    }
    return parsed
  }

  public var borderTop: PluginCSSBorder? {
    guard let raw = declarations["border-top"] else { return nil }
    return Self.parseBorder(raw)
  }

  public var borderBottom: PluginCSSBorder? {
    guard let raw = declarations["border-bottom"] else { return nil }
    return Self.parseBorder(raw)
  }

  public var opacity: Double? {
    guard let raw = declarations["opacity"], let val = Double(raw), val.isFinite else { return nil }
    return min(max(val, 0), 1)
  }

  public var borderColorOnly: PluginCSSColorValue? {
    Self.parseColor(declarations["border-color"])
  }

  public var padding: PluginCSSEdges {
    var edges = Self.parseEdges(declarations["padding"])
    if let v = Self.parseLength(declarations["padding-top"]) { edges.top = v }
    if let v = Self.parseLength(declarations["padding-right"] ?? declarations["padding-inline-end"]) {
      edges.trailing = v
    }
    if let v = Self.parseLength(declarations["padding-bottom"]) { edges.bottom = v }
    if let v = Self.parseLength(declarations["padding-left"] ?? declarations["padding-inline-start"]) {
      edges.leading = v
    }
    return edges
  }

  public var margin: PluginCSSEdges {
    var edges = Self.parseEdges(declarations["margin"])
    if let v = Self.parseLength(declarations["margin-top"]) { edges.top = v }
    if let v = Self.parseLength(declarations["margin-right"] ?? declarations["margin-inline-end"]) {
      edges.trailing = v
    }
    if let v = Self.parseLength(declarations["margin-bottom"]) { edges.bottom = v }
    if let v = Self.parseLength(declarations["margin-left"] ?? declarations["margin-inline-start"]) {
      edges.leading = v
    }
    return edges
  }

  public var marginInlineStartAuto: Bool {
    declarations["margin-inline-start"]?.lowercased() == "auto"
      || declarations["margin-left"]?.lowercased() == "auto"
  }

  public var top: Double? { Self.parseLength(declarations["top"]) }
  public var left: Double? { Self.parseLength(declarations["left"]) }

  public var isRotationOpen: Bool {
    declarations["transform"]?.lowercased().contains("rotate(180deg)") == true
  }

  /// 解析 CSS 四边简写（1/2/3/4 个值）。
  static func parseEdges(_ raw: String?) -> PluginCSSEdges {
    guard let raw else { return .zero }
    let tokens = raw.split(whereSeparator: \.isWhitespace).compactMap { parseLength(String($0)) }
    switch tokens.count {
    case 1:
      return PluginCSSEdges(top: tokens[0], trailing: tokens[0], bottom: tokens[0], leading: tokens[0])
    case 2:
      return PluginCSSEdges(top: tokens[0], trailing: tokens[1], bottom: tokens[0], leading: tokens[1])
    case 3:
      return PluginCSSEdges(top: tokens[0], trailing: tokens[1], bottom: tokens[2], leading: tokens[1])
    case 4...:
      return PluginCSSEdges(top: tokens[0], trailing: tokens[1], bottom: tokens[2], leading: tokens[3])
    default:
      return .zero
    }
  }

  /// 解析边框简写 `1px solid <color>`。
  static func parseBorder(_ raw: String) -> PluginCSSBorder? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.lowercased() == "none" || trimmed == "0" { return nil }
    let parts = splitTopLevelWhitespace(trimmed)
    var width: Double = 1
    var color: PluginCSSColorValue?
    for part in parts {
      let lower = part.lowercased()
      if ["solid", "dashed", "dotted", "double"].contains(lower) { continue }
      if let px = parseLength(part) {
        width = px
      } else if let c = parseColor(part) {
        color = c
      }
    }
    return width > 0 ? PluginCSSBorder(width: width, color: color) : nil
  }

  /// 解析正数长度值（支持 `px`、`rem`、`em` 与 `0`），拒绝百分比与危险表达式。
  static func parseLength(_ raw: String?, requireUnit: Bool = false) -> Double? {
    guard let value = parseSignedLength(raw, requireUnit: requireUnit), value >= 0 else { return nil }
    return value
  }

  /// 解析带符号长度值（用于 `letter-spacing` 等属性）。
  static func parseSignedLength(_ raw: String?, requireUnit: Bool = false) -> Double? {
    guard let raw else { return nil }
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if s.isEmpty || s == "auto" || s == "none" || s.contains("%") || s.contains("calc") {
      return nil
    }
    if s.hasSuffix("px"), let num = Double(s.dropLast(2)), num.isFinite {
      return num
    }
    if s.hasSuffix("rem"), let num = Double(s.dropLast(3)), num.isFinite {
      return num * 16.0
    }
    if s.hasSuffix("em"), let num = Double(s.dropLast(2)), num.isFinite {
      return num * 14.0
    }
    if !requireUnit, let num = Double(s), num.isFinite {
      return num
    }
    return nil
  }

  /// 解析受限 CSS 颜色，兼容十六进制、`rgba(var(--v-theme-*), a)`、`rgb(var(--v-theme-*))` 与 `color-mix`。
  public static func parseColor(_ raw: String?) -> PluginCSSColorValue? {
    guard let raw else { return nil }
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = s.lowercased()
    if lower.isEmpty || lower == "none" || lower == "inherit" { return nil }
    if lower == "transparent" { return .clear }

    if lower.hasPrefix("#") {
      let hex = String(lower.dropFirst())
      if hex.count == 3,
        let r = Int(String(repeating: hex[hex.startIndex], count: 2), radix: 16),
        let g = Int(String(repeating: hex[hex.index(hex.startIndex, offsetBy: 1)], count: 2), radix: 16),
        let b = Int(String(repeating: hex[hex.index(hex.startIndex, offsetBy: 2)], count: 2), radix: 16)
      {
        return .srgb(r: Double(r) / 255.0, g: Double(g) / 255.0, b: Double(b) / 255.0, a: 1.0)
      }
      if hex.count == 6, let val = UInt32(hex, radix: 16) {
        return .srgb(
          r: Double((val >> 16) & 0xFF) / 255.0,
          g: Double((val >> 8) & 0xFF) / 255.0,
          b: Double(val & 0xFF) / 255.0,
          a: 1.0
        )
      }
      if hex.count == 8, let val = UInt32(hex, radix: 16) {
        return .srgb(
          r: Double((val >> 24) & 0xFF) / 255.0,
          g: Double((val >> 16) & 0xFF) / 255.0,
          b: Double((val >> 8) & 0xFF) / 255.0,
          a: Double(val & 0xFF) / 255.0
        )
      }
      return nil
    }

    if lower.hasPrefix("color-mix("), lower.hasSuffix(")") {
      let inner = String(s.dropFirst(10).dropLast())
      let parts = splitTopLevelComma(inner)
      guard parts.count == 3 else { return nil }
      let firstSpec = splitTopLevelWhitespace(parts[1].trimmingCharacters(in: .whitespaces))
      guard let firstColorStr = firstSpec.first,
        let firstColor = parseColor(firstColorStr),
        let secondColor = parseColor(parts[2])
      else { return nil }
      var weight = 0.5
      if firstSpec.count >= 2, firstSpec[1].hasSuffix("%"),
        let pct = Double(firstSpec[1].dropLast()), pct.isFinite
      {
        weight = min(max(pct / 100.0, 0), 1)
      }
      return .mix(first: firstColor, firstWeight: weight, second: secondColor)
    }

    if lower.hasPrefix("rgba("), lower.hasSuffix(")") {
      let inner = String(s.dropFirst(5).dropLast())
      let parts = splitTopLevelComma(inner).map { $0.trimmingCharacters(in: .whitespaces) }
      if parts.count == 2 {
        let alphaStr = parts[1].lowercased()
        let alpha: Double?
        if let num = Double(alphaStr), num.isFinite {
          alpha = min(max(num, 0), 1)
        } else if alphaStr.contains("--v-medium-emphasis-opacity") {
          alpha = 0.68
        } else if alphaStr.contains("--v-high-emphasis-opacity") {
          alpha = 0.90
        } else if alphaStr.contains("--v-disabled-opacity") {
          alpha = 0.42
        } else {
          alpha = nil
        }
        if let alpha {
          return parseThemeVar(parts[0], alpha: alpha)
        }
      }
      if parts.count == 4,
        let r = Double(parts[0]), let g = Double(parts[1]),
        let b = Double(parts[2]), let a = Double(parts[3])
      {
        return .srgb(
          r: min(max(r / 255.0, 0), 1),
          g: min(max(g / 255.0, 0), 1),
          b: min(max(b / 255.0, 0), 1),
          a: min(max(a, 0), 1)
        )
      }
      return nil
    }

    if lower.hasPrefix("rgb("), lower.hasSuffix(")") {
      let inner = String(s.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
      if let themed = parseThemeVar(inner, alpha: 1.0) { return themed }
      let parts = splitTopLevelComma(inner).map { $0.trimmingCharacters(in: .whitespaces) }
      if parts.count == 3,
        let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2])
      {
        return .srgb(
          r: min(max(r / 255.0, 0), 1),
          g: min(max(g / 255.0, 0), 1),
          b: min(max(b / 255.0, 0), 1),
          a: 1.0
        )
      }
      return nil
    }

    return nil
  }

  private static func parseThemeVar(_ raw: String, alpha: Double) -> PluginCSSColorValue? {
    let lower = raw.trimmingCharacters(in: .whitespaces).lowercased()
    if lower.contains("--v-theme-primary") { return .themePrimary(alpha: alpha) }
    if lower.contains("--v-theme-success") { return .themeSuccess(alpha: alpha) }
    if lower.contains("--v-theme-warning") { return .themeWarning(alpha: alpha) }
    if lower.contains("--v-theme-error") { return .themeError(alpha: alpha) }
    if lower.contains("--v-theme-info") { return .themeInfo(alpha: alpha) }
    if lower.contains("--v-theme-on-surface") { return .themeOnSurface(alpha: alpha) }
    if lower.contains("--v-theme-surface") { return .themeSurface(alpha: alpha) }
    if lower.contains("--app-card-accent-rgb") { return .themePrimary(alpha: alpha) }
    return nil
  }

  private static func splitTopLevelComma(_ input: String) -> [String] {
    var result: [String] = []
    var depth = 0
    var current = ""
    for ch in input {
      if ch == "(" { depth += 1 }
      else if ch == ")" { depth = max(0, depth - 1) }
      if ch == ",", depth == 0 {
        result.append(current)
        current = ""
      } else {
        current.append(ch)
      }
    }
    if !current.isEmpty { result.append(current) }
    return result
  }

  private static func splitTopLevelWhitespace(_ input: String) -> [String] {
    var result: [String] = []
    var depth = 0
    var current = ""
    for ch in input {
      if ch == "(" { depth += 1 }
      else if ch == ")" { depth = max(0, depth - 1) }
      if ch.isWhitespace, depth == 0 {
        if !current.isEmpty {
          result.append(current)
          current = ""
        }
      } else {
        current.append(ch)
      }
    }
    if !current.isEmpty { result.append(current) }
    return result
  }
}

/// 安全的、有界的嵌入式 `<style>` 样式表解析器与选择器匹配器。
/// 仅处理纯样式声明与响应式宽度条件，拒绝 `@import`/`url()`/脚本执行。
public struct PluginCSSStyleSheet: Sendable {
  public static let empty = PluginCSSStyleSheet(rules: [])

  private static let maxCSSLength = 65_536
  private static let maxRules = 512
  private static let maxDeclarationsPerRule = 64

  private enum Combinator: Sendable {
    case descendant
    case child
    case adjacentSibling
  }

  private struct CompoundSelector: Sendable {
    let tag: String?
    let classes: [String]
    let requiredAttributes: [String]
    let pseudoBefore: Bool

    var specificity: Int {
      (classes.count + requiredAttributes.count + (pseudoBefore ? 1 : 0)) * 10 + (tag != nil ? 1 : 0)
    }

    func matches(tag: String, classes: Set<String>, attributes: Set<String>) -> Bool {
      if let expectedTag = self.tag, expectedTag != "*", expectedTag != tag {
        return false
      }
      for cls in self.classes where !classes.contains(cls) {
        return false
      }
      for attr in requiredAttributes where !attributes.contains(attr) {
        return false
      }
      return true
    }
  }

  private struct ParsedSelector: Sendable {
    let segments: [CompoundSelector]
    let combinators: [Combinator]  // count == segments.count - 1
    let isBeforePseudo: Bool
    let specificity: Int

    func matches(_ node: PluginCSSNodeContext) -> Bool {
      guard let last = segments.last else { return false }
      guard last.matches(tag: node.tag, classes: node.classes, attributes: node.attributes) else {
        return false
      }
      var segIndex = segments.count - 2
      var ancIndex = node.ancestors.count - 1
      var currentPrevious = node.previousSibling

      while segIndex >= 0 {
        let combinator = combinators[segIndex]
        let expected = segments[segIndex]
        switch combinator {
        case .adjacentSibling:
          guard let sib = currentPrevious,
            expected.matches(tag: sib.tag, classes: sib.classes, attributes: sib.attributes)
          else { return false }
          currentPrevious = nil
          segIndex -= 1
        case .child:
          guard ancIndex >= 0 else { return false }
          let anc = node.ancestors[ancIndex]
          guard expected.matches(tag: anc.tag, classes: anc.classes, attributes: anc.attributes) else {
            return false
          }
          ancIndex -= 1
          currentPrevious = nil
          segIndex -= 1
        case .descendant:
          var matched = false
          while ancIndex >= 0 {
            let anc = node.ancestors[ancIndex]
            ancIndex -= 1
            if expected.matches(tag: anc.tag, classes: anc.classes, attributes: anc.attributes) {
              matched = true
              break
            }
          }
          guard matched else { return false }
          currentPrevious = nil
          segIndex -= 1
        }
      }
      return true
    }
  }

  private struct WidthCondition: Sendable {
    let minWidth: Double?
    let maxWidth: Double?
    let coarsePointerOnly: Bool

    func isSatisfied(width: Double) -> Bool {
      if let minWidth, width < minWidth { return false }
      if let maxWidth, width > maxWidth { return false }
      return true
    }
  }

  private struct Declaration: Sendable {
    let property: String
    let value: String
    let important: Bool
  }

  private struct Rule: Sendable {
    let selector: ParsedSelector
    let declarations: [Declaration]
    let condition: WidthCondition?
    let order: Int
  }

  private let rules: [Rule]

  public var isEmpty: Bool { rules.isEmpty }

  private init(rules: [Rule]) {
    self.rules = rules
  }

  /// 解析多段 `<style>` 文本为单一安全样式表。
  public static func parse(blocks: [String]) -> PluginCSSStyleSheet {
    var rules: [Rule] = []
    var order = 0
    for block in blocks {
      guard !block.isEmpty else { continue }
      let cleaned = stripComments(String(block.prefix(maxCSSLength)))
      parseBlockList(cleaned, condition: nil, into: &rules, order: &order)
      if rules.count >= maxRules { break }
    }
    return PluginCSSStyleSheet(rules: rules)
  }

  /// 计算指定节点在给定容器宽度下的合并样式（包含命中的 `::before` 竖条）。
  public func resolve(for node: PluginCSSNodeContext, containerWidth: Double) -> PluginCSSComputedStyle {
    var matched: [(specificity: Int, order: Int, decl: Declaration)] = []
    var beforeMatched: [(specificity: Int, order: Int, decl: Declaration)] = []

    for rule in rules {
      if let condition = rule.condition, !condition.isSatisfied(width: containerWidth) {
        continue
      }
      guard rule.selector.matches(node) else { continue }
      for decl in rule.declarations {
        if rule.selector.isBeforePseudo {
          beforeMatched.append((rule.selector.specificity, rule.order, decl))
        } else {
          matched.append((rule.selector.specificity, rule.order, decl))
        }
      }
    }

    var values: [String: String] = [:]
    var importantKeys: Set<String> = []
    let sorted = matched.sorted { lhs, rhs in
      if lhs.decl.important != rhs.decl.important { return !lhs.decl.important }
      if lhs.specificity != rhs.specificity { return lhs.specificity < rhs.specificity }
      return lhs.order < rhs.order
    }
    for entry in sorted {
      values[entry.decl.property] = entry.decl.value
      if entry.decl.important { importantKeys.insert(entry.decl.property) }
    }

    // 行内 style 覆盖普通样式表规则，但不覆盖 !important。
    if let inline = node.inlineStyle, !inline.isEmpty {
      for decl in Self.parseDeclarations(inline) {
        if decl.important || !importantKeys.contains(decl.property) {
          values[decl.property] = decl.value
        }
      }
    }

    var beforeBar: PluginCSSPseudoBar?
    if !beforeMatched.isEmpty {
      var bv: [String: String] = [:]
      for entry in beforeMatched.sorted(by: {
        $0.specificity != $1.specificity ? $0.specificity < $1.specificity : $0.order < $1.order
      }) {
        bv[entry.decl.property] = entry.decl.value
      }
      if let w = PluginCSSComputedStyle.parseLength(bv["width"]),
        let h = PluginCSSComputedStyle.parseLength(bv["height"]),
        w > 0, h > 0
      {
        beforeBar = PluginCSSPseudoBar(
          width: w,
          height: h,
          cornerRadius: PluginCSSComputedStyle.parseLength(bv["border-radius"]) ?? 0,
          background: PluginCSSComputedStyle.parseColor(bv["background-color"] ?? bv["background"])
        )
      }
    }

    return PluginCSSComputedStyle(declarations: values, beforePseudo: beforeBar)
  }

  private static func parseBlockList(
    _ css: String,
    condition: WidthCondition?,
    into rules: inout [Rule],
    order: inout Int
  ) {
    var index = css.startIndex
    while index < css.endIndex, rules.count < maxRules {
      while index < css.endIndex, css[index].isWhitespace {
        index = css.index(after: index)
      }
      if index >= css.endIndex { break }
      // Skip statement at-rules like `@import ...;` or `@charset "...";` before the next block.
      if css[index] == "@" {
        let nextSemi = css[index...].firstIndex(of: ";")
        let nextBrace = css[index...].firstIndex(of: "{")
        if let semi = nextSemi, nextBrace == nil || semi < nextBrace! {
          index = css.index(after: semi)
          continue
        }
      }
      guard let openBrace = css[index...].firstIndex(of: "{") else { break }
      let prelude = css[index..<openBrace].trimmingCharacters(in: .whitespacesAndNewlines)
      guard let closeBrace = findMatchingBrace(in: css, openIndex: openBrace) else { break }
      let bodyStart = css.index(after: openBrace)
      let body = String(css[bodyStart..<closeBrace])
      index = css.index(after: closeBrace)

      guard !prelude.isEmpty else { continue }
      let lowerPrelude = prelude.lowercased()
      if lowerPrelude.hasPrefix("@container") || lowerPrelude.hasPrefix("@media") {
        let parsedCond = parseWidthCondition(lowerPrelude)
        parseBlockList(body, condition: parsedCond, into: &rules, order: &order)
      } else if lowerPrelude.hasPrefix("@") {
        continue
      } else {
        let decls = parseDeclarations(body)
        guard !decls.isEmpty else { continue }
        for rawSelector in prelude.split(separator: ",") {
          guard let parsed = parseSelector(String(rawSelector)) else { continue }
          rules.append(Rule(selector: parsed, declarations: decls, condition: condition, order: order))
          order += 1
          if rules.count >= maxRules { break }
        }
      }
    }
  }

  private static func findMatchingBrace(in text: String, openIndex: String.Index) -> String.Index? {
    var depth = 0
    var idx = openIndex
    while idx < text.endIndex {
      let ch = text[idx]
      if ch == "{" { depth += 1 }
      else if ch == "}" {
        depth -= 1
        if depth == 0 { return idx }
      }
      idx = text.index(after: idx)
    }
    return nil
  }

  private static func parseWidthCondition(_ prelude: String) -> WidthCondition? {
    var minW: Double?
    var maxW: Double?
    if let range = prelude.range(of: #"min-width\s*:\s*([0-9.]+)px"#, options: .regularExpression) {
      let numStr = prelude[range].split(separator: ":").last?.replacingOccurrences(of: "px", with: "")
        .trimmingCharacters(in: .whitespaces)
      minW = numStr.flatMap(Double.init)
    }
    if let range = prelude.range(of: #"max-width\s*:\s*([0-9.]+)px"#, options: .regularExpression) {
      let numStr = prelude[range].split(separator: ":").last?.replacingOccurrences(of: "px", with: "")
        .trimmingCharacters(in: .whitespaces)
      maxW = numStr.flatMap(Double.init)
    }
    let coarse = prelude.contains("pointer: coarse") || prelude.contains("pointer:coarse")
    if minW == nil && maxW == nil && !coarse { return nil }
    return WidthCondition(minWidth: minW, maxWidth: maxW, coarsePointerOnly: coarse)
  }

  private static func parseDeclarations(_ raw: String) -> [Declaration] {
    var result: [Declaration] = []
    for piece in raw.split(separator: ";") {
      if result.count >= maxDeclarationsPerRule { break }
      let parts = piece.split(separator: ":", maxSplits: 1)
      guard parts.count == 2 else { continue }
      let prop = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      var val = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
      guard !prop.isEmpty, !val.isEmpty else { continue }
      let lowerVal = val.lowercased()
      if lowerVal.contains("url(") || lowerVal.contains("expression(") || lowerVal.contains("javascript:") {
        continue
      }
      var important = false
      if lowerVal.hasSuffix("!important") {
        important = true
        val = String(val.dropLast(10)).trimmingCharacters(in: .whitespacesAndNewlines)
      }
      result.append(Declaration(property: prop, value: val, important: important))
    }
    return result
  }

  private static func parseSelector(_ raw: String) -> ParsedSelector? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty, !trimmed.contains("::-") else { return nil }
    // Tokenize keeping `>` and `+` as combinators.
    var tokens: [String] = []
    var current = ""
    var inBracket = false
    for ch in trimmed {
      if ch == "[" { inBracket = true }
      else if ch == "]" { inBracket = false }
      if !inBracket && (ch == ">" || ch == "+") {
        let seg = current.trimmingCharacters(in: .whitespaces)
        if !seg.isEmpty { tokens.append(seg) }
        tokens.append(String(ch))
        current = ""
      } else if !inBracket && ch.isWhitespace {
        let seg = current.trimmingCharacters(in: .whitespaces)
        if !seg.isEmpty { tokens.append(seg) }
        current = ""
      } else {
        current.append(ch)
      }
    }
    let tail = current.trimmingCharacters(in: .whitespaces)
    if !tail.isEmpty { tokens.append(tail) }
    guard !tokens.isEmpty else { return nil }

    var segments: [CompoundSelector] = []
    var combinators: [Combinator] = []
    var pending: Combinator?
    for tok in tokens {
      if tok == ">" {
        pending = .child
      } else if tok == "+" {
        pending = .adjacentSibling
      } else {
        guard let comp = parseCompound(tok) else { return nil }
        if !segments.isEmpty {
          combinators.append(pending ?? .descendant)
        }
        segments.append(comp)
        pending = nil
      }
    }
    guard let last = segments.last else { return nil }
    let specificity = segments.reduce(0) { $0 + $1.specificity }
    return ParsedSelector(
      segments: segments,
      combinators: combinators,
      isBeforePseudo: last.pseudoBefore,
      specificity: specificity
    )
  }

  private static func parseCompound(_ raw: String) -> CompoundSelector? {
    var work = raw
    var isBefore = false
    if work.hasSuffix("::before") {
      isBefore = true
      work = String(work.dropLast(8))
    } else if work.hasSuffix(":before") {
      isBefore = true
      work = String(work.dropLast(7))
    }
    if work.contains("::") || work.contains(":") {
      // Skip unsupported pseudo-classes/elements other than ::before.
      return nil
    }

    var attrs: [String] = []
    while let open = work.firstIndex(of: "["), let close = work[open...].firstIndex(of: "]") {
      let name = String(work[work.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
      if !name.isEmpty { attrs.append(name) }
      work.removeSubrange(open...close)
    }

    var tag: String?
    var classes: [String] = []
    let parts = work.split(separator: ".", omittingEmptySubsequences: false)
    if let first = parts.first, !first.isEmpty {
      tag = String(first)
    }
    for cls in parts.dropFirst() where !cls.isEmpty {
      classes.append(String(cls))
    }
    if tag == nil && classes.isEmpty && attrs.isEmpty && !isBefore { return nil }
    return CompoundSelector(
      tag: tag,
      classes: classes,
      requiredAttributes: attrs,
      pseudoBefore: isBefore
    )
  }

  private static func stripComments(_ input: String) -> String {
    var output = ""
    var idx = input.startIndex
    while idx < input.endIndex {
      if input[idx] == "/", input.index(after: idx) < input.endIndex,
        input[input.index(after: idx)] == "*"
      {
        if let end = input.range(of: "*/", range: input.index(idx, offsetBy: 2)..<input.endIndex) {
          idx = end.upperBound
          continue
        }
        break
      }
      output.append(input[idx])
      idx = input.index(after: idx)
    }
    return output
  }
}
