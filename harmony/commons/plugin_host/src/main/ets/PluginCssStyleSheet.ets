/**
 * 供安全 CSS 选择器匹配的祖先或前序兄弟节点快照。
 */
export class CssAncestor {
  tag: string;
  classes: Set<string>;
  attributes: Set<string>;

  constructor(tag: string, classes: Set<string>, attributes: Set<string> = new Set<string>()) {
    this.tag = tag.toLowerCase();
    this.classes = classes;
    this.attributes = attributes;
  }
}

/**
 * 供安全 CSS 选择器匹配的当前节点上下文。
 */
export class CssNodeContext {
  tag: string;
  classes: Set<string>;
  inlineStyle: string;
  attributes: Set<string>;
  ancestors: CssAncestor[];
  previousSibling: CssAncestor | null;

  constructor(
    tag: string,
    classes: Set<string>,
    inlineStyle: string = '',
    attributes: Set<string> = new Set<string>(),
    ancestors: CssAncestor[] = [],
    previousSibling: CssAncestor | null = null
  ) {
    this.tag = tag.toLowerCase();
    this.classes = classes;
    this.inlineStyle = inlineStyle;
    this.attributes = attributes;
    this.ancestors = ancestors;
    this.previousSibling = previousSibling;
  }

  asAncestor(): CssAncestor {
    return new CssAncestor(this.tag, this.classes, this.attributes);
  }
}

/**
 * 受限 CSS 语义颜色（纯值对象，由 ArkUI 层按实时深浅色主题解析）。
 */
export class CssColorValue {
  kind: string;
  r: number;
  g: number;
  b: number;
  a: number;
  first: CssColorValue | null;
  firstWeight: number;
  second: CssColorValue | null;

  constructor(
    kind: string,
    r: number = 0,
    g: number = 0,
    b: number = 0,
    a: number = 1,
    first: CssColorValue | null = null,
    firstWeight: number = 0.5,
    second: CssColorValue | null = null
  ) {
    this.kind = kind;
    this.r = r;
    this.g = g;
    this.b = b;
    this.a = a;
    this.first = first;
    this.firstWeight = firstWeight;
    this.second = second;
  }

  /** 将语义颜色解析为 ArkUI 可用的 `#AARRGGBB` 字符串。 */
  toHex(primaryHex: string, isDark: boolean): string {
    if (this.kind === 'clear') {
      return '#00000000';
    }
    if (this.kind === 'srgb') {
      return rgbaToHex(this.r, this.g, this.b, this.a);
    }
    if (this.kind === 'primary') {
      return applyAlphaHex(primaryHex, this.a);
    }
    if (this.kind === 'success') {
      return applyAlphaHex('#2DC98A', this.a);
    }
    if (this.kind === 'warning') {
      return applyAlphaHex('#FFB74D', this.a);
    }
    if (this.kind === 'error') {
      return applyAlphaHex('#EF5350', this.a);
    }
    if (this.kind === 'info') {
      return applyAlphaHex('#42A5F5', this.a);
    }
    if (this.kind === 'surface') {
      return applyAlphaHex(isDark ? '#17181C' : '#FFFFFF', this.a);
    }
    if (this.kind === 'on-surface') {
      return applyAlphaHex(isDark ? '#F4F4F6' : '#18181B', this.a);
    }
    if (this.kind === 'mix' && this.first !== null && this.second !== null) {
      return this.first.toHex(primaryHex, isDark);
    }
    return '#00000000';
  }
}

/** 受限 CSS 四边尺寸（vp）。 */
export class CssEdges {
  top: number;
  end: number;
  bottom: number;
  start: number;

  constructor(top: number = 0, end: number = 0, bottom: number = 0, start: number = 0) {
    this.top = top;
    this.end = end;
    this.bottom = bottom;
    this.start = start;
  }
}

/** 受限 CSS 边框规格。 */
export class CssBorder {
  widthVp: number;
  color: CssColorValue | null;

  constructor(widthVp: number, color: CssColorValue | null) {
    this.widthVp = widthVp;
    this.color = color;
  }
}

/** 受限 CSS 行列间距。 */
export class CssGap {
  rowVp: number;
  columnVp: number;

  constructor(rowVp: number, columnVp: number) {
    this.rowVp = rowVp;
    this.columnVp = columnVp;
  }
}

/** 受限 CSS `::before` 竖条装饰。 */
export class CssPseudoBar {
  widthVp: number;
  heightVp: number;
  cornerRadiusVp: number;
  background: CssColorValue | null;

  constructor(widthVp: number, heightVp: number, cornerRadiusVp: number, background: CssColorValue | null) {
    this.widthVp = widthVp;
    this.heightVp = heightVp;
    this.cornerRadiusVp = cornerRadiusVp;
    this.background = background;
  }
}

/** 节点在给定容器宽度下的合并计算样式。 */
export class CssComputedStyle {
  declarations: Map<string, string>;
  beforePseudo: CssPseudoBar | null;

  constructor(declarations: Map<string, string> = new Map<string, string>(), beforePseudo: CssPseudoBar | null = null) {
    this.declarations = declarations;
    this.beforePseudo = beforePseudo;
  }

  private getProp(key: string): string {
    const val = this.declarations.get(key);
    return val === undefined ? '' : val;
  }

  get display(): string {
    return this.getProp('display').toLowerCase();
  }

  get position(): string {
    return this.getProp('position').toLowerCase();
  }

  get flexDirection(): string {
    return this.getProp('flex-direction').toLowerCase();
  }

  get flexWrap(): string {
    return this.getProp('flex-wrap').toLowerCase();
  }

  get justifyContent(): string {
    return this.getProp('justify-content').toLowerCase();
  }

  get textAlign(): string {
    return this.getProp('text-align').toLowerCase();
  }

  get isNoWrap(): boolean {
    return this.getProp('white-space').toLowerCase() === 'nowrap';
  }

  get lineClamp(): number {
    const raw = this.getProp('-webkit-line-clamp') || this.getProp('line-clamp');
    const parsed = Number.parseInt(raw.trim(), 10);
    return Number.isFinite(parsed) && parsed > 0 ? parsed : 0;
  }

  get gridColumnCount(): number {
    const raw = this.getProp('grid-template-columns').toLowerCase();
    const match = /repeat\(\s*(\d+)\s*,/.exec(raw);
    if (match === null) {
      return 0;
    }
    const parsed = Number.parseInt(match[1], 10);
    return Number.isFinite(parsed) && parsed >= 1 && parsed <= 12 ? parsed : 0;
  }

  get gap(): CssGap | null {
    const raw = this.getProp('gap');
    if (raw.length === 0) {
      return null;
    }
    const parts = raw.split(/\s+/);
    const nums: number[] = [];
    for (let i = 0; i < parts.length; i++) {
      const n = parseCssLength(parts[i], false);
      if (n >= 0) {
        nums.push(n);
      }
    }
    if (nums.length === 1) {
      return new CssGap(nums[0], nums[0]);
    }
    if (nums.length >= 2) {
      return new CssGap(nums[0], nums[1]);
    }
    return null;
  }

  get fontSize(): number {
    return parseCssLength(this.getProp('font-size'), false);
  }

  get fontWeight(): number {
    const raw = this.getProp('font-weight').toLowerCase();
    if (raw === 'bold') {
      return 700;
    }
    if (raw === 'normal') {
      return 400;
    }
    const parsed = Number.parseInt(raw, 10);
    return Number.isFinite(parsed) ? parsed : 0;
  }

  get lineHeight(): number {
    const raw = this.getProp('line-height');
    if (raw.length === 0) {
      return 0;
    }
    const px = parseCssLength(raw, true);
    if (px > 0) {
      return px;
    }
    const ratio = Number(raw);
    if (Number.isFinite(ratio) && ratio > 0 && ratio < 5) {
      return (this.fontSize > 0 ? this.fontSize : 14) * ratio;
    }
    return 0;
  }

  get minWidth(): number {
    return parseCssLength(this.getProp('min-width'), false);
  }

  get minHeight(): number {
    return parseCssLength(this.getProp('min-height'), false);
  }

  get cornerRadius(): number {
    return parseCssLength(this.getProp('border-radius'), false);
  }

  get opacity(): number {
    const raw = this.getProp('opacity');
    if (raw.length === 0) {
      return 1;
    }
    const val = Number(raw);
    if (!Number.isFinite(val)) {
      return 1;
    }
    return Math.min(1, Math.max(0, val));
  }

  get aspectRatio(): number {
    const raw = this.getProp('aspect-ratio');
    if (raw.length === 0) {
      return 0;
    }
    const parts = raw.split('/');
    if (parts.length === 2) {
      const w = Number(parts[0].trim());
      const h = Number(parts[1].trim());
      if (Number.isFinite(w) && Number.isFinite(h) && w > 0 && h > 0) {
        return w / h;
      }
    }
    const single = Number(raw.trim());
    return Number.isFinite(single) && single > 0 ? single : 0;
  }

  get color(): CssColorValue | null {
    return parseCssColor(this.getProp('color'));
  }

  get backgroundColor(): CssColorValue | null {
    const raw = this.getProp('background-color') || this.getProp('background');
    return parseCssColor(raw);
  }

  get border(): CssBorder | null {
    const raw = this.getProp('border');
    if (raw.length === 0) {
      return null;
    }
    const parsed = parseCssBorder(raw);
    const override = parseCssColor(this.getProp('border-color'));
    if (override !== null) {
      return new CssBorder(parsed !== null ? parsed.widthVp : 1, override);
    }
    return parsed;
  }

  get borderTop(): CssBorder | null {
    const raw = this.getProp('border-top');
    return raw.length > 0 ? parseCssBorder(raw) : null;
  }

  get borderBottom(): CssBorder | null {
    const raw = this.getProp('border-bottom');
    return raw.length > 0 ? parseCssBorder(raw) : null;
  }

  get padding(): CssEdges {
    const edges = parseCssEdges(this.getProp('padding'));
    const top = parseCssLength(this.getProp('padding-top'), false);
    const right = parseCssLength(this.getProp('padding-right') || this.getProp('padding-inline-end'), false);
    const bottom = parseCssLength(this.getProp('padding-bottom'), false);
    const left = parseCssLength(this.getProp('padding-left') || this.getProp('padding-inline-start'), false);
    if (top >= 0) {
      edges.top = top;
    }
    if (right >= 0) {
      edges.end = right;
    }
    if (bottom >= 0) {
      edges.bottom = bottom;
    }
    if (left >= 0) {
      edges.start = left;
    }
    return edges;
  }

  get margin(): CssEdges {
    const edges = parseCssEdges(this.getProp('margin'));
    const top = parseCssLength(this.getProp('margin-top'), false);
    const right = parseCssLength(this.getProp('margin-right') || this.getProp('margin-inline-end'), false);
    const bottom = parseCssLength(this.getProp('margin-bottom'), false);
    const left = parseCssLength(this.getProp('margin-left') || this.getProp('margin-inline-start'), false);
    if (top >= 0) {
      edges.top = top;
    }
    if (right >= 0) {
      edges.end = right;
    }
    if (bottom >= 0) {
      edges.bottom = bottom;
    }
    if (left >= 0) {
      edges.start = left;
    }
    return edges;
  }
}

class CssCompoundSelector {
  tag: string;
  classes: string[];
  attrs: string[];
  isBefore: boolean;
  specificity: number;

  constructor(tag: string, classes: string[], attrs: string[], isBefore: boolean) {
    this.tag = tag;
    this.classes = classes;
    this.attrs = attrs;
    this.isBefore = isBefore;
    this.specificity = (classes.length + attrs.length + (isBefore ? 1 : 0)) * 10 + (tag.length > 0 ? 1 : 0);
  }

  matches(tag: string, classes: Set<string>, attrs: Set<string>): boolean {
    if (this.tag.length > 0 && this.tag !== '*' && this.tag !== tag) {
      return false;
    }
    for (let i = 0; i < this.classes.length; i++) {
      if (!classes.has(this.classes[i])) {
        return false;
      }
    }
    for (let i = 0; i < this.attrs.length; i++) {
      if (!attrs.has(this.attrs[i])) {
        return false;
      }
    }
    return true;
  }
}

class CssParsedSelector {
  segments: CssCompoundSelector[];
  combinators: string[];
  isBeforePseudo: boolean;
  specificity: number;

  constructor(segments: CssCompoundSelector[], combinators: string[]) {
    this.segments = segments;
    this.combinators = combinators;
    this.isBeforePseudo = segments.length > 0 && segments[segments.length - 1].isBefore;
    let spec = 0;
    for (let i = 0; i < segments.length; i++) {
      spec += segments[i].specificity;
    }
    this.specificity = spec;
  }

  matches(node: CssNodeContext): boolean {
    if (this.segments.length === 0) {
      return false;
    }
    const last = this.segments[this.segments.length - 1];
    if (!last.matches(node.tag, node.classes, node.attributes)) {
      return false;
    }
    let segIdx = this.segments.length - 2;
    let ancIdx = node.ancestors.length - 1;
    let prev = node.previousSibling;
    while (segIdx >= 0) {
      const expected = this.segments[segIdx];
      const comb = this.combinators[segIdx];
      if (comb === '+') {
        if (prev === null || !expected.matches(prev.tag, prev.classes, prev.attributes)) {
          return false;
        }
        prev = null;
        segIdx--;
      } else if (comb === '>') {
        if (ancIdx < 0) {
          return false;
        }
        const anc = node.ancestors[ancIdx];
        if (!expected.matches(anc.tag, anc.classes, anc.attributes)) {
          return false;
        }
        ancIdx--;
        prev = null;
        segIdx--;
      } else {
        let hit = false;
        while (ancIdx >= 0) {
          const anc = node.ancestors[ancIdx];
          ancIdx--;
          if (expected.matches(anc.tag, anc.classes, anc.attributes)) {
            hit = true;
            break;
          }
        }
        if (!hit) {
          return false;
        }
        prev = null;
        segIdx--;
      }
    }
    return true;
  }
}

class CssWidthCondition {
  minWidth: number;
  maxWidth: number;

  constructor(minWidth: number, maxWidth: number) {
    this.minWidth = minWidth;
    this.maxWidth = maxWidth;
  }

  satisfied(width: number): boolean {
    if (this.minWidth >= 0 && width < this.minWidth) {
      return false;
    }
    if (this.maxWidth >= 0 && width > this.maxWidth) {
      return false;
    }
    return true;
  }
}

class CssDeclaration {
  property: string;
  value: string;
  important: boolean;

  constructor(property: string, value: string, important: boolean) {
    this.property = property;
    this.value = value;
    this.important = important;
  }
}

class CssRule {
  selector: CssParsedSelector;
  declarations: CssDeclaration[];
  condition: CssWidthCondition | null;
  order: number;

  constructor(
    selector: CssParsedSelector,
    declarations: CssDeclaration[],
    condition: CssWidthCondition | null,
    order: number
  ) {
    this.selector = selector;
    this.declarations = declarations;
    this.condition = condition;
    this.order = order;
  }
}

class CssMatchedEntry {
  specificity: number;
  order: number;
  decl: CssDeclaration;

  constructor(specificity: number, order: number, decl: CssDeclaration) {
    this.specificity = specificity;
    this.order = order;
    this.decl = decl;
  }
}

/**
 * 安全的有界 `<style>` 样式表解析器：支持选择器级联、`::before` 竖条与 `@container`/`@media` 断点。
 * 拒绝 `@import`、`url()`、`expression()` 与脚本执行。
 */
export class PluginCssStyleSheet {
  private rules: CssRule[];
  private static readonly MAX_CSS_LENGTH: number = 65536;
  private static readonly MAX_RULES: number = 512;
  private static readonly MAX_DECLS_PER_RULE: number = 64;

  constructor(rules: CssRule[]) {
    this.rules = rules;
  }

  get isEmpty(): boolean {
    return this.rules.length === 0;
  }

  /** 解析多段 `<style>` CSS 文本块。 */
  static parse(blocks: string[]): PluginCssStyleSheet {
    const rules: CssRule[] = [];
    let order = 0;
    for (let i = 0; i < blocks.length; i++) {
      const raw = blocks[i];
      if (raw.length === 0) {
        continue;
      }
      const cleaned = stripCssComments(raw.slice(0, PluginCssStyleSheet.MAX_CSS_LENGTH));
      order = parseBlockList(cleaned, null, rules, order, PluginCssStyleSheet.MAX_RULES, PluginCssStyleSheet.MAX_DECLS_PER_RULE);
      if (rules.length >= PluginCssStyleSheet.MAX_RULES) {
        break;
      }
    }
    return new PluginCssStyleSheet(rules);
  }

  /** 计算指定节点在给定容器宽度下的合并样式。 */
  resolve(node: CssNodeContext, containerWidthVp: number): CssComputedStyle {
    const matched: CssMatchedEntry[] = [];
    const beforeMatched: CssMatchedEntry[] = [];
    for (let i = 0; i < this.rules.length; i++) {
      const rule = this.rules[i];
      if (rule.condition !== null && !rule.condition.satisfied(containerWidthVp)) {
        continue;
      }
      if (!rule.selector.matches(node)) {
        continue;
      }
      for (let j = 0; j < rule.declarations.length; j++) {
        const entry = new CssMatchedEntry(rule.selector.specificity, rule.order, rule.declarations[j]);
        if (rule.selector.isBeforePseudo) {
          beforeMatched.push(entry);
        } else {
          matched.push(entry);
        }
      }
    }

    matched.sort((a: CssMatchedEntry, b: CssMatchedEntry): number => {
      if (a.decl.important !== b.decl.important) {
        return a.decl.important ? 1 : -1;
      }
      if (a.specificity !== b.specificity) {
        return a.specificity - b.specificity;
      }
      return a.order - b.order;
    });

    const map = new Map<string, string>();
    const importantKeys = new Set<string>();
    for (let i = 0; i < matched.length; i++) {
      const d = matched[i].decl;
      map.set(d.property, d.value);
      if (d.important) {
        importantKeys.add(d.property);
      }
    }

    if (node.inlineStyle.length > 0) {
      const inlineDecls = parseCssDeclarations(node.inlineStyle, PluginCssStyleSheet.MAX_DECLS_PER_RULE);
      for (let i = 0; i < inlineDecls.length; i++) {
        const d = inlineDecls[i];
        if (d.important || !importantKeys.has(d.property)) {
          map.set(d.property, d.value);
        }
      }
    }

    let pseudoBar: CssPseudoBar | null = null;
    if (beforeMatched.length > 0) {
      beforeMatched.sort((a: CssMatchedEntry, b: CssMatchedEntry): number => {
        if (a.specificity !== b.specificity) {
          return a.specificity - b.specificity;
        }
        return a.order - b.order;
      });
      const bv = new Map<string, string>();
      for (let i = 0; i < beforeMatched.length; i++) {
        const d = beforeMatched[i].decl;
        bv.set(d.property, d.value);
      }
      const w = parseCssLength(bv.get('width') ?? '', false);
      const h = parseCssLength(bv.get('height') ?? '', false);
      if (w > 0 && h > 0) {
        const r = parseCssLength(bv.get('border-radius') ?? '', false);
        const bgRaw = bv.get('background-color') ?? bv.get('background') ?? '';
        pseudoBar = new CssPseudoBar(w, h, r >= 0 ? r : 0, parseCssColor(bgRaw));
      }
    }

    return new CssComputedStyle(map, pseudoBar);
  }
}

/** 读取 CSS 长度（px / rem / em / 0），无效返回 -1。 */
export function parseCssLength(raw: string, requireUnit: boolean): number {
  const s = raw.trim().toLowerCase();
  if (s.length === 0 || s === 'auto' || s === 'none' || s.includes('%') || s.includes('calc')) {
    return -1;
  }
  if (s.endsWith('px')) {
    const n = Number(s.slice(0, s.length - 2));
    return Number.isFinite(n) && n >= 0 ? n : -1;
  }
  if (s.endsWith('rem')) {
    const n = Number(s.slice(0, s.length - 3));
    return Number.isFinite(n) && n >= 0 ? n * 16 : -1;
  }
  if (s.endsWith('em')) {
    const n = Number(s.slice(0, s.length - 2));
    return Number.isFinite(n) && n >= 0 ? n * 14 : -1;
  }
  if (!requireUnit) {
    const n = Number(s);
    return Number.isFinite(n) && n >= 0 ? n : -1;
  }
  return -1;
}

/** 解析受限 CSS 颜色。 */
export function parseCssColor(raw: string): CssColorValue | null {
  const s = raw.trim();
  const lower = s.toLowerCase();
  if (lower.length === 0 || lower === 'none' || lower === 'inherit') {
    return null;
  }
  if (lower === 'transparent') {
    return new CssColorValue('clear');
  }
  if (lower.startsWith('#')) {
    const hex = lower.slice(1);
    if (hex.length === 3 && /^[0-9a-f]{3}$/.test(hex)) {
      const r = Number.parseInt(hex[0] + hex[0], 16);
      const g = Number.parseInt(hex[1] + hex[1], 16);
      const b = Number.parseInt(hex[2] + hex[2], 16);
      return new CssColorValue('srgb', r, g, b, 1);
    }
    if (hex.length === 6 && /^[0-9a-f]{6}$/.test(hex)) {
      const r = Number.parseInt(hex.slice(0, 2), 16);
      const g = Number.parseInt(hex.slice(2, 4), 16);
      const b = Number.parseInt(hex.slice(4, 6), 16);
      return new CssColorValue('srgb', r, g, b, 1);
    }
    if (hex.length === 8 && /^[0-9a-f]{8}$/.test(hex)) {
      const r = Number.parseInt(hex.slice(0, 2), 16);
      const g = Number.parseInt(hex.slice(2, 4), 16);
      const b = Number.parseInt(hex.slice(4, 6), 16);
      const a = Number.parseInt(hex.slice(6, 8), 16) / 255;
      return new CssColorValue('srgb', r, g, b, a);
    }
    return null;
  }
  if (lower.startsWith('color-mix(') && lower.endsWith(')')) {
    const inner = s.slice(10, s.length - 1);
    const parts = splitTopLevelComma(inner);
    if (parts.length !== 3) {
      return null;
    }
    const firstSpec = splitTopLevelWhitespace(parts[1].trim());
    if (firstSpec.length === 0) {
      return null;
    }
    const firstColor = parseCssColor(firstSpec[0]);
    const secondColor = parseCssColor(parts[2]);
    if (firstColor === null || secondColor === null) {
      return null;
    }
    let weight = 0.5;
    if (firstSpec.length >= 2 && firstSpec[1].endsWith('%')) {
      const pct = Number(firstSpec[1].slice(0, firstSpec[1].length - 1));
      if (Number.isFinite(pct)) {
        weight = Math.min(1, Math.max(0, pct / 100));
      }
    }
    return new CssColorValue('mix', 0, 0, 0, 1, firstColor, weight, secondColor);
  }
  if (lower.startsWith('rgba(') && lower.endsWith(')')) {
    const parts = splitTopLevelComma(s.slice(5, s.length - 1));
    if (parts.length === 2) {
      const alphaStr = parts[1].trim().toLowerCase();
      let alpha = Number(alphaStr);
      if (!Number.isFinite(alpha)) {
        if (alphaStr.includes('--v-medium-emphasis-opacity')) {
          alpha = 0.68;
        } else if (alphaStr.includes('--v-high-emphasis-opacity')) {
          alpha = 0.90;
        } else if (alphaStr.includes('--v-disabled-opacity')) {
          alpha = 0.42;
        } else {
          return null;
        }
      }
      return parseThemeVar(parts[0], Math.min(1, Math.max(0, alpha)));
    }
    if (parts.length === 4) {
      const r = Number(parts[0].trim());
      const g = Number(parts[1].trim());
      const b = Number(parts[2].trim());
      const a = Number(parts[3].trim());
      if (Number.isFinite(r) && Number.isFinite(g) && Number.isFinite(b) && Number.isFinite(a)) {
        return new CssColorValue('srgb', r, g, b, Math.min(1, Math.max(0, a)));
      }
    }
    return null;
  }
  if (lower.startsWith('rgb(') && lower.endsWith(')')) {
    const inner = s.slice(4, s.length - 1).trim();
    const themed = parseThemeVar(inner, 1);
    if (themed !== null) {
      return themed;
    }
    const parts = splitTopLevelComma(inner);
    if (parts.length === 3) {
      const r = Number(parts[0].trim());
      const g = Number(parts[1].trim());
      const b = Number(parts[2].trim());
      if (Number.isFinite(r) && Number.isFinite(g) && Number.isFinite(b)) {
        return new CssColorValue('srgb', r, g, b, 1);
      }
    }
  }
  return null;
}

/** 读取 `--app-card-accent-rgb` 等行内变量对应的主题色十六进制。 */
export function resolveAppCardAccentHex(inlineStyle: string, primaryHex: string): string {
  const match = /--app-card-accent-rgb\s*:\s*([^;]+)/i.exec(inlineStyle);
  if (match === null) {
    return '';
  }
  const value = match[1].trim().toLowerCase();
  if (value.includes('--v-theme-warning')) {
    return '#FFB74D';
  }
  if (value.includes('--v-theme-success')) {
    return '#2DC98A';
  }
  if (value.includes('--v-theme-error')) {
    return '#EF5350';
  }
  if (value.includes('--v-theme-info')) {
    return '#42A5F5';
  }
  if (value.includes('--v-theme-primary')) {
    return primaryHex;
  }
  const parsed = parseCssColor(value);
  return parsed !== null ? parsed.toHex(primaryHex, true) : '';
}

/** 将 `#RRGGBB` 附加不透明度并输出 `#AARRGGBB`。 */
export function applyAlphaHex(hex: string, alpha: number): string {
  const clean = hex.trim().replace(/^#/, '');
  const rgb = clean.length === 8 ? clean.slice(2) : clean;
  if (rgb.length !== 6) {
    return '#00000000';
  }
  const a = Math.min(255, Math.max(0, Math.round(alpha * 255))).toString(16).padStart(2, '0');
  return `#${a}${rgb}`;
}

function rgbaToHex(r: number, g: number, b: number, a: number): string {
  const cr = Math.min(255, Math.max(0, Math.round(r))).toString(16).padStart(2, '0');
  const cg = Math.min(255, Math.max(0, Math.round(g))).toString(16).padStart(2, '0');
  const cb = Math.min(255, Math.max(0, Math.round(b))).toString(16).padStart(2, '0');
  const ca = Math.min(255, Math.max(0, Math.round(a * 255))).toString(16).padStart(2, '0');
  return `#${ca}${cr}${cg}${cb}`;
}

function parseThemeVar(raw: string, alpha: number): CssColorValue | null {
  const lower = raw.trim().toLowerCase();
  if (lower.includes('--v-theme-primary') || lower.includes('--app-card-accent-rgb')) {
    return new CssColorValue('primary', 0, 0, 0, alpha);
  }
  if (lower.includes('--v-theme-success')) {
    return new CssColorValue('success', 0, 0, 0, alpha);
  }
  if (lower.includes('--v-theme-warning')) {
    return new CssColorValue('warning', 0, 0, 0, alpha);
  }
  if (lower.includes('--v-theme-error')) {
    return new CssColorValue('error', 0, 0, 0, alpha);
  }
  if (lower.includes('--v-theme-info')) {
    return new CssColorValue('info', 0, 0, 0, alpha);
  }
  if (lower.includes('--v-theme-on-surface')) {
    return new CssColorValue('on-surface', 0, 0, 0, alpha);
  }
  if (lower.includes('--v-theme-surface')) {
    return new CssColorValue('surface', 0, 0, 0, alpha);
  }
  return null;
}

function parseCssEdges(raw: string): CssEdges {
  if (raw.length === 0) {
    return new CssEdges();
  }
  const parts = raw.split(/\s+/);
  const nums: number[] = [];
  for (let i = 0; i < parts.length; i++) {
    const n = parseCssLength(parts[i], false);
    if (n >= 0) {
      nums.push(n);
    }
  }
  if (nums.length === 1) {
    return new CssEdges(nums[0], nums[0], nums[0], nums[0]);
  }
  if (nums.length === 2) {
    return new CssEdges(nums[0], nums[1], nums[0], nums[1]);
  }
  if (nums.length === 3) {
    return new CssEdges(nums[0], nums[1], nums[2], nums[1]);
  }
  if (nums.length >= 4) {
    return new CssEdges(nums[0], nums[1], nums[2], nums[3]);
  }
  return new CssEdges();
}

function parseCssBorder(raw: string): CssBorder | null {
  const trimmed = raw.trim();
  if (trimmed.toLowerCase() === 'none' || trimmed === '0') {
    return null;
  }
  const parts = splitTopLevelWhitespace(trimmed);
  let width = 1;
  let color: CssColorValue | null = null;
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i];
    const lower = part.toLowerCase();
    if (lower === 'solid' || lower === 'dashed' || lower === 'dotted' || lower === 'double') {
      continue;
    }
    const px = parseCssLength(part, false);
    if (px >= 0) {
      width = px;
    } else {
      const c = parseCssColor(part);
      if (c !== null) {
        color = c;
      }
    }
  }
  return width > 0 ? new CssBorder(width, color) : null;
}

function splitTopLevelComma(input: string): string[] {
  const out: string[] = [];
  let depth = 0;
  let start = 0;
  for (let i = 0; i < input.length; i++) {
    const ch = input[i];
    if (ch === '(') {
      depth++;
    } else if (ch === ')') {
      depth = Math.max(0, depth - 1);
    } else if (ch === ',' && depth === 0) {
      out.push(input.slice(start, i));
      start = i + 1;
    }
  }
  if (start < input.length) {
    out.push(input.slice(start));
  }
  return out;
}

function splitTopLevelWhitespace(input: string): string[] {
  const out: string[] = [];
  let depth = 0;
  let cur = '';
  for (let i = 0; i < input.length; i++) {
    const ch = input[i];
    if (ch === '(') {
      depth++;
    } else if (ch === ')') {
      depth = Math.max(0, depth - 1);
    }
    if (depth === 0 && (ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r')) {
      if (cur.length > 0) {
        out.push(cur);
        cur = '';
      }
    } else {
      cur += ch;
    }
  }
  if (cur.length > 0) {
    out.push(cur);
  }
  return out;
}

function stripCssComments(input: string): string {
  let out = '';
  let i = 0;
  while (i < input.length) {
    if (i + 1 < input.length && input[i] === '/' && input[i + 1] === '*') {
      const end = input.indexOf('*/', i + 2);
      if (end < 0) {
        break;
      }
      i = end + 2;
    } else {
      out += input[i];
      i++;
    }
  }
  return out;
}

function findMatchingBrace(text: string, openIndex: number): number {
  let depth = 0;
  for (let i = openIndex; i < text.length; i++) {
    if (text[i] === '{') {
      depth++;
    } else if (text[i] === '}') {
      depth--;
      if (depth === 0) {
        return i;
      }
    }
  }
  return -1;
}

function parseWidthCondition(prelude: string): CssWidthCondition | null {
  const minMatch = /min-width\s*:\s*([0-9.]+)px/.exec(prelude);
  const maxMatch = /max-width\s*:\s*([0-9.]+)px/.exec(prelude);
  const minW = minMatch !== null ? Number(minMatch[1]) : -1;
  const maxW = maxMatch !== null ? Number(maxMatch[1]) : -1;
  const coarse = prelude.includes('pointer: coarse') || prelude.includes('pointer:coarse');
  if (minW < 0 && maxW < 0 && !coarse) {
    return null;
  }
  return new CssWidthCondition(minW, maxW);
}

function parseCssDeclarations(raw: string, maxDecls: number): CssDeclaration[] {
  const out: CssDeclaration[] = [];
  const pieces = raw.split(';');
  for (let i = 0; i < pieces.length; i++) {
    if (out.length >= maxDecls) {
      break;
    }
    const piece = pieces[i];
    const colon = piece.indexOf(':');
    if (colon <= 0) {
      continue;
    }
    const prop = piece.slice(0, colon).trim().toLowerCase();
    let value = piece.slice(colon + 1).trim();
    if (prop.length === 0 || value.length === 0) {
      continue;
    }
    const lower = value.toLowerCase();
    if (lower.includes('url(') || lower.includes('expression(') || lower.includes('javascript:')) {
      continue;
    }
    const important = lower.endsWith('!important');
    if (important) {
      value = value.slice(0, value.length - 10).trim();
    }
    out.push(new CssDeclaration(prop, value, important));
  }
  return out;
}

function parseCssSelector(raw: string): CssParsedSelector | null {
  const trimmed = raw.trim().toLowerCase();
  if (trimmed.length === 0 || trimmed.includes('::-')) {
    return null;
  }
  const tokens: string[] = [];
  let cur = '';
  let inBracket = false;
  for (let i = 0; i < trimmed.length; i++) {
    const ch = trimmed[i];
    if (ch === '[') {
      inBracket = true;
    } else if (ch === ']') {
      inBracket = false;
    }
    if (!inBracket && (ch === '>' || ch === '+')) {
      if (cur.trim().length > 0) {
        tokens.push(cur.trim());
      }
      tokens.push(ch);
      cur = '';
    } else if (!inBracket && (ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r')) {
      if (cur.trim().length > 0) {
        tokens.push(cur.trim());
      }
      cur = '';
    } else {
      cur += ch;
    }
  }
  if (cur.trim().length > 0) {
    tokens.push(cur.trim());
  }
  if (tokens.length === 0) {
    return null;
  }
  const segs: CssCompoundSelector[] = [];
  const combs: string[] = [];
  let pending = ' ';
  for (let i = 0; i < tokens.length; i++) {
    const tok = tokens[i];
    if (tok === '>' || tok === '+') {
      pending = tok;
    } else {
      const comp = parseCompound(tok);
      if (comp === null) {
        return null;
      }
      if (segs.length > 0) {
        combs.push(pending);
      }
      segs.push(comp);
      pending = ' ';
    }
  }
  return segs.length > 0 ? new CssParsedSelector(segs, combs) : null;
}

function parseCompound(raw: string): CssCompoundSelector | null {
  let work = raw;
  let isBefore = false;
  if (work.endsWith('::before')) {
    isBefore = true;
    work = work.slice(0, work.length - 8);
  } else if (work.endsWith(':before')) {
    isBefore = true;
    work = work.slice(0, work.length - 7);
  }
  if (work.includes('::') || work.includes(':')) {
    return null;
  }
  const attrs: string[] = [];
  while (true) {
    const o = work.indexOf('[');
    const c = work.indexOf(']', o + 1);
    if (o < 0 || c < 0) {
      break;
    }
    const attrName = work.slice(o + 1, c).trim();
    if (attrName.length > 0) {
      attrs.push(attrName);
    }
    work = work.slice(0, o) + work.slice(c + 1);
  }
  const parts = work.split('.');
  const tag = parts.length > 0 ? parts[0] : '';
  const classes: string[] = [];
  for (let i = 1; i < parts.length; i++) {
    if (parts[i].length > 0) {
      classes.push(parts[i]);
    }
  }
  if (tag.length === 0 && classes.length === 0 && attrs.length === 0 && !isBefore) {
    return null;
  }
  return new CssCompoundSelector(tag, classes, attrs, isBefore);
}

function parseBlockList(
  css: string,
  condition: CssWidthCondition | null,
  rules: CssRule[],
  startOrder: number,
  maxRules: number,
  maxDecls: number
): number {
  let order = startOrder;
  let idx = 0;
  while (idx < css.length && rules.length < maxRules) {
    while (idx < css.length && (css[idx] === ' ' || css[idx] === '\t' || css[idx] === '\n' || css[idx] === '\r')) {
      idx++;
    }
    if (idx >= css.length) {
      break;
    }
    if (css[idx] === '@') {
      const semi = css.indexOf(';', idx);
      const brace = css.indexOf('{', idx);
      if (semi >= 0 && (brace < 0 || semi < brace)) {
        idx = semi + 1;
        continue;
      }
    }
    const open = css.indexOf('{', idx);
    if (open < 0) {
      break;
    }
    const prelude = css.slice(idx, open).trim();
    const close = findMatchingBrace(css, open);
    if (close < 0) {
      break;
    }
    const body = css.slice(open + 1, close);
    idx = close + 1;
    if (prelude.length === 0) {
      continue;
    }
    const lower = prelude.toLowerCase();
    if (lower.startsWith('@container') || lower.startsWith('@media')) {
      order = parseBlockList(body, parseWidthCondition(lower), rules, order, maxRules, maxDecls);
    } else if (lower.startsWith('@')) {
      continue;
    } else {
      const decls = parseCssDeclarations(body, maxDecls);
      if (decls.length > 0) {
        const selectors = prelude.split(',');
        for (let i = 0; i < selectors.length; i++) {
          const parsed = parseCssSelector(selectors[i]);
          if (parsed === null) {
            continue;
          }
          rules.push(new CssRule(parsed, decls, condition, order));
          order++;
          if (rules.length >= maxRules) {
            break;
          }
        }
      }
    }
  }
  return order;
}
