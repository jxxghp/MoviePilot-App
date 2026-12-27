import { LengthMetrics } from '@kit.ArkUI';
import { MpRemoteImage } from '@moviepilot/core_rust_bridge';
import {
  HarmonyAppearanceStore,
  HarmonyThemeColors,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';
import {
  CssAncestor,
  CssComputedStyle,
  CssNodeContext,
  PluginCssStyleSheet,
  applyAlphaHex,
  resolveAppCardAccentHex
} from './PluginCssStyleSheet';
import { pluginDataChildren, pluginDataComponent, resolvePluginDataImageSource } from './PluginDataImages';

const INLINE_TEXT_TAGS: string[] = ['time', 'span', 'strong', 'b', 'em', 'i', 'small', 'code', 'u'];
const IGNORED_TAGS: string[] = ['style', 'script', 'link', 'meta', 'vdialogclosebtn'];

/** 预编译的样式节点模型，避免 ArkUI @Builder 内对动态 JSON 对象做弱类型索引。 */
export class StyledPluginNode {
  id: string;
  kind: string;
  tag: string;
  text: string;
  imageSrc: string;
  imageAlt: string;
  imageAspectRatio: number;
  imageCover: boolean;
  buttonVariant: string;
  buttonSize: string;
  buttonColor: string;
  buttonBlock: boolean;
  buttonHref: string;
  buttonHasRefreshIcon: boolean;
  isAppCardShell: boolean;
  isColorfulCard: boolean;
  cardAccentHex: string;
  bgHex: string;
  textHex: string;
  borderHex: string;
  borderWidth: number;
  borderTopHex: string;
  borderTopWidth: number;
  borderBottomHex: string;
  borderBottomWidth: number;
  radius: number;
  padTop: number;
  padEnd: number;
  padBottom: number;
  padStart: number;
  marginTop: number;
  marginEnd: number;
  marginBottom: number;
  marginStart: number;
  fontSize: number;
  fontWeight: number;
  minWidth: number;
  minHeight: number;
  opacity: number;
  textAlign: string;
  maxLines: number;
  gridColumns: number;
  gapRow: number;
  gapCol: number;
  isFlexColumn: boolean;
  isFlexRow: boolean;
  isFlexWrap: boolean;
  justifyContent: string;
  pseudoWidth: number;
  pseudoHeight: number;
  pseudoRadius: number;
  pseudoColorHex: string;
  detailsOpen: boolean;
  summaryText: string;
  summaryLines: string[];
  children: StyledPluginNode[];
  tableHeaders: string[];
  tableRows: string[][];

  constructor(id: string, tag: string) {
    this.id = id;
    this.kind = 'box';
    this.tag = tag;
    this.text = '';
    this.imageSrc = '';
    this.imageAlt = '';
    this.imageAspectRatio = 0;
    this.imageCover = true;
    this.buttonVariant = 'tonal';
    this.buttonSize = 'default';
    this.buttonColor = 'primary';
    this.buttonBlock = false;
    this.buttonHref = '';
    this.buttonHasRefreshIcon = false;
    this.isAppCardShell = false;
    this.isColorfulCard = false;
    this.cardAccentHex = '';
    this.bgHex = '';
    this.textHex = '';
    this.borderHex = '';
    this.borderWidth = 0;
    this.borderTopHex = '';
    this.borderTopWidth = 0;
    this.borderBottomHex = '';
    this.borderBottomWidth = 0;
    this.radius = 0;
    this.padTop = 0;
    this.padEnd = 0;
    this.padBottom = 0;
    this.padStart = 0;
    this.marginTop = 0;
    this.marginEnd = 0;
    this.marginBottom = 0;
    this.marginStart = 0;
    this.fontSize = 14;
    this.fontWeight = 400;
    this.minWidth = 0;
    this.minHeight = 0;
    this.opacity = 1;
    this.textAlign = 'start';
    this.maxLines = 0;
    this.gridColumns = 0;
    this.gapRow = 0;
    this.gapCol = 0;
    this.isFlexColumn = false;
    this.isFlexRow = false;
    this.isFlexWrap = false;
    this.justifyContent = 'start';
    this.pseudoWidth = 0;
    this.pseudoHeight = 0;
    this.pseudoRadius = 0;
    this.pseudoColorHex = '';
    this.detailsOpen = false;
    this.summaryText = '';
    this.summaryLines = [];
    this.children = [];
    this.tableHeaders = [];
    this.tableRows = [];
  }
}

/** 判断节点树中是否包含非空 `<style>` 声明。 */
export function hasEmbeddedPluginStyles(nodes: Object[]): boolean {
  for (let i = 0; i < nodes.length; i++) {
    const obj = asRecord(nodes[i]);
    if (obj === null) {
      continue;
    }
    const comp = pluginDataComponent(obj);
    if (comp === 'style') {
      const css = readStrProp(obj, 'text') || readStrProp(obj, 'html');
      if (css.trim().length > 0) {
        return true;
      }
    } else if (comp !== 'script') {
      const children = pluginDataChildren(obj);
      if (children.length > 0 && hasEmbeddedPluginStyles(children)) {
        return true;
      }
    }
  }
  return false;
}

/** 从插件 JSON 节点树提取 `<style>` 并编译为强类型渲染树。 */
export function compileStyledPluginTree(
  nodes: Object[],
  serverUrl: string,
  containerWidthVp: number,
  primaryHex: string,
  isDark: boolean
): StyledPluginNode[] {
  const styleBlocks: string[] = [];
  collectStyleBlocks(nodes, styleBlocks);
  const sheet = PluginCssStyleSheet.parse(styleBlocks);
  const out: StyledPluginNode[] = [];
  let seq = 0;
  let prevAnc: CssAncestor | null = null;
  for (let i = 0; i < nodes.length; i++) {
    const obj = asRecord(nodes[i]);
    if (obj === null) {
      continue;
    }
    const comp = pluginDataComponent(obj);
    if (IGNORED_TAGS.includes(comp)) {
      continue;
    }
    const compiled = compileSingleNode(
      obj,
      sheet,
      serverUrl,
      containerWidthVp,
      primaryHex,
      isDark,
      [],
      prevAnc,
      '',
      '',
      () => {
        seq++;
        return `sn_${seq}`;
      }
    );
    if (compiled !== null) {
      out.push(compiled);
    }
    prevAnc = buildNodeContext(obj, [], null).asAncestor();
  }
  return out;
}

function collectStyleBlocks(nodes: Object[], out: string[]): void {
  for (let i = 0; i < nodes.length; i++) {
    const obj = asRecord(nodes[i]);
    if (obj === null) {
      continue;
    }
    const comp = pluginDataComponent(obj);
    if (comp === 'style') {
      const css = readStrProp(obj, 'text') || readStrProp(obj, 'html');
      if (css.trim().length > 0) {
        out.push(css);
      }
    } else if (comp !== 'script') {
      const children = pluginDataChildren(obj);
      if (children.length > 0) {
        collectStyleBlocks(children, out);
      }
    }
  }
}

function compileSingleNode(
  obj: Record<string, Object>,
  sheet: PluginCssStyleSheet,
  serverUrl: string,
  containerWidthVp: number,
  primaryHex: string,
  isDark: boolean,
  ancestors: CssAncestor[],
  prevSibling: CssAncestor | null,
  inheritedAlign: string,
  inheritedTextHex: string,
  nextId: () => string
): StyledPluginNode | null {
  const comp = pluginDataComponent(obj);
  if (IGNORED_TAGS.includes(comp)) {
    return null;
  }
  const ctx = buildNodeContext(obj, ancestors, prevSibling);
  const style: CssComputedStyle = sheet.resolve(ctx, containerWidthVp);
  if (style.display === 'none') {
    return null;
  }

  const node = new StyledPluginNode(nextId(), comp);
  const props = asRecord(obj['props']);
  const effectiveAlign = style.textAlign || inheritedAlign || 'start';
  const ownColor = style.color !== null ? style.color.toHex(primaryHex, isDark) : '';
  const effectiveTextHex = ownColor.length > 0 ? ownColor : inheritedTextHex;

  node.isAppCardShell = ctx.classes.has('app-card-shell');
  node.isColorfulCard = ctx.classes.has('app-card-colorful');
  if (node.isAppCardShell || node.isColorfulCard) {
    node.cardAccentHex = resolveAppCardAccentHex(ctx.inlineStyle, primaryHex);
  }
  node.bgHex = style.backgroundColor !== null ? style.backgroundColor.toHex(primaryHex, isDark) : '';
  if (node.bgHex.length === 0 && (node.isAppCardShell || node.isColorfulCard)) {
    node.bgHex = isDark ? '#8F17181C' : '#B8FFFFFF';
  }
  node.textHex = effectiveTextHex;
  const border = style.border;
  if (border !== null && border.widthVp > 0) {
    node.borderWidth = border.widthVp;
    node.borderHex = border.color !== null
      ? border.color.toHex(primaryHex, isDark)
      : (isDark ? '#1FFFFFFF' : '#1A000000');
  } else if (node.isAppCardShell || node.isColorfulCard) {
    node.borderWidth = 0.75;
    node.borderHex = node.cardAccentHex.length > 0
      ? applyAlphaHex(node.cardAccentHex, isDark ? 0.28 : 0.20)
      : (isDark ? '#1CFFFFFF' : '#14000000');
  }
  const bTop = style.borderTop;
  if (bTop !== null && bTop.widthVp > 0) {
    node.borderTopWidth = bTop.widthVp;
    node.borderTopHex = bTop.color !== null ? bTop.color.toHex(primaryHex, isDark) : '#1FFFFFFF';
  }
  const bBot = style.borderBottom;
  if (bBot !== null && bBot.widthVp > 0) {
    node.borderBottomWidth = bBot.widthVp;
    node.borderBottomHex = bBot.color !== null ? bBot.color.toHex(primaryHex, isDark) : '#1FFFFFFF';
  }
  const cr = style.cornerRadius;
  node.radius = cr >= 0 ? cr : ((node.isAppCardShell || node.isColorfulCard) ? 12 : 0);

  const pad = style.padding;
  node.padTop = pad.top;
  node.padEnd = pad.end;
  node.padBottom = pad.bottom;
  node.padStart = pad.start;
  const mar = style.margin;
  node.marginTop = mar.top;
  node.marginEnd = mar.end;
  node.marginBottom = mar.bottom;
  node.marginStart = mar.start;
  node.fontSize = style.fontSize > 0 ? style.fontSize : (comp.startsWith('h') ? 17 : 14);
  node.fontWeight = style.fontWeight > 0 ? style.fontWeight : (comp.startsWith('h') ? 600 : 400);
  node.minWidth = style.minWidth > 0 ? style.minWidth : 0;
  node.minHeight = style.minHeight > 0 ? style.minHeight : 0;
  if ((style.display === 'inline-block' || style.display === 'inline-flex') && style.lineHeight > node.minHeight) {
    node.minHeight = style.lineHeight;
  }
  node.opacity = style.opacity;
  node.textAlign = effectiveAlign;
  node.maxLines = style.lineClamp > 0 ? style.lineClamp : (style.isNoWrap ? 1 : 0);
  const gap = style.gap;
  if (gap !== null) {
    node.gapRow = gap.rowVp;
    node.gapCol = gap.columnVp;
  }
  if (style.beforePseudo !== null) {
    node.pseudoWidth = style.beforePseudo.widthVp;
    node.pseudoHeight = style.beforePseudo.heightVp;
    node.pseudoRadius = style.beforePseudo.cornerRadiusVp;
    node.pseudoColorHex = style.beforePseudo.background !== null
      ? style.beforePseudo.background.toHex(primaryHex, isDark)
      : primaryHex;
  }

  const rawChildren = pluginDataChildren(obj);
  const nextAncestors: CssAncestor[] = ancestors.slice();
  nextAncestors.push(ctx.asAncestor());

  if (comp === 'details') {
    node.kind = 'details';
    node.detailsOpen = ctx.attributes.has('open');
    for (let i = 0; i < rawChildren.length; i++) {
      const ch = asRecord(rawChildren[i]);
      if (ch === null) {
        continue;
      }
      const chComp = pluginDataComponent(ch);
      if (chComp === 'summary') {
        node.summaryText = collectNodeText(ch);
      } else if (!IGNORED_TAGS.includes(chComp)) {
        const lines = collectVersionLines(ch);
        for (let j = 0; j < lines.length; j++) {
          node.summaryLines.push(lines[j]);
        }
      }
    }
    return node;
  }

  if (comp === 'vbtn') {
    node.kind = 'button';
    node.text = collectNodeText(obj) || readStrProp(props, 'text');
    node.buttonVariant = (readStrProp(props, 'variant') || 'tonal').toLowerCase();
    node.buttonSize = (readStrProp(props, 'size') || 'default').toLowerCase();
    node.buttonColor = (readStrProp(props, 'color') || 'primary').toLowerCase();
    node.buttonBlock = props !== null && props['block'] === true;
    node.buttonHref = readStrProp(props, 'href');
    const iconName = (readStrProp(props, 'prepend-icon') || readStrProp(props, 'prependIcon')).toLowerCase();
    node.buttonHasRefreshIcon = iconName.includes('refresh') || iconName.includes('reload');
    return node;
  }

  if (comp === 'vimg' || comp === 'img') {
    const rawSrc = readStrProp(props, 'src') || readStrProp(props, 'lazy-src');
    const resolved = resolvePluginDataImageSource(rawSrc, serverUrl);
    if (resolved.length === 0) {
      return null;
    }
    node.kind = 'image';
    node.imageSrc = resolved;
    node.imageAlt = readStrProp(props, 'alt');
    node.imageCover = props === null ? true : props['cover'] !== false;
    node.imageAspectRatio = parseAspectRatioValue(readStrProp(props, 'aspect-ratio') || readStrProp(props, 'aspectRatio'))
      || (style.aspectRatio > 0 ? style.aspectRatio : 0);
    return node;
  }

  if (comp === 'vicon') {
    node.kind = 'icon';
    node.text = readStrProp(props, 'icon') || readStrProp(obj, 'text');
    node.buttonColor = readStrProp(props, 'color');
    return node;
  }

  if (comp === 'vchip') {
    node.kind = 'chip';
    node.text = collectNodeText(obj) || readStrProp(props, 'text');
    node.buttonColor = readStrProp(props, 'color');
    return node;
  }

  if (comp === 'vtable' || comp === 'vdatatable' || comp === 'table') {
    node.kind = 'table';
    extractSimpleTable(obj, node);
    return node;
  }

  const visibleRaw: Record<string, Object>[] = [];
  for (let i = 0; i < rawChildren.length; i++) {
    const ch = asRecord(rawChildren[i]);
    if (ch !== null && !IGNORED_TAGS.includes(pluginDataComponent(ch))) {
      visibleRaw.push(ch);
    }
  }

  if (visibleRaw.length > 0
    && style.display !== 'grid'
    && style.display !== 'flex'
    && style.display !== 'inline-flex'
    && isPureInlineTree(visibleRaw)) {
    node.kind = 'text';
    node.text = collectNodeText(obj);
    return node;
  }

  if (visibleRaw.length === 0) {
    const ownText = readStrProp(obj, 'text');
    if (ownText.length > 0) {
      node.kind = 'text';
      node.text = ownText;
      return node;
    }
    return null;
  }

  if (style.display === 'grid' && style.gridColumnCount >= 1) {
    node.kind = 'grid';
    node.gridColumns = style.gridColumnCount;
    const cellW = Math.max(80, (containerWidthVp - node.gapCol * (node.gridColumns - 1)) / node.gridColumns);
    let childPrev: CssAncestor | null = null;
    for (let i = 0; i < visibleRaw.length; i++) {
      const ch = compileSingleNode(visibleRaw[i], sheet, serverUrl, cellW, primaryHex, isDark, nextAncestors, childPrev, effectiveAlign, effectiveTextHex, nextId);
      if (ch !== null) {
        node.children.push(ch);
      }
      childPrev = buildNodeContext(visibleRaw[i], nextAncestors, null).asAncestor();
    }
    return node;
  }

  if (style.display === 'flex' || style.display === 'inline-flex') {
    node.isFlexColumn = style.flexDirection === 'column' || style.flexDirection === 'column-reverse';
    node.isFlexRow = !node.isFlexColumn;
    node.isFlexWrap = style.flexWrap === 'wrap';
    node.justifyContent = style.justifyContent || 'start';
    node.kind = node.isFlexColumn ? 'column' : (node.isFlexWrap ? 'flex_wrap' : 'row');
  } else {
    node.kind = 'column';
  }

  const orderedChildren = style.flexDirection === 'column-reverse' ? visibleRaw.slice().reverse() : visibleRaw;
  let childPrev: CssAncestor | null = null;
  for (let i = 0; i < orderedChildren.length; i++) {
    const ch = compileSingleNode(
      orderedChildren[i],
      sheet,
      serverUrl,
      containerWidthVp,
      primaryHex,
      isDark,
      nextAncestors,
      childPrev,
      effectiveAlign,
      effectiveTextHex,
      nextId
    );
    if (ch !== null) {
      node.children.push(ch);
    }
    childPrev = buildNodeContext(orderedChildren[i], nextAncestors, null).asAncestor();
  }
  return node;
}

function isPureInlineTree(children: Record<string, Object>[]): boolean {
  for (let i = 0; i < children.length; i++) {
    const ch = children[i];
    if (!INLINE_TEXT_TAGS.includes(pluginDataComponent(ch))) {
      return false;
    }
    const sub = pluginDataChildren(ch);
    if (sub.length > 0) {
      const subObjs: Record<string, Object>[] = [];
      for (let j = 0; j < sub.length; j++) {
        const s = asRecord(sub[j]);
        if (s !== null) {
          subObjs.push(s);
        }
      }
      if (!isPureInlineTree(subObjs)) {
        return false;
      }
    }
  }
  return true;
}

function collectVersionLines(obj: Record<string, Object>): string[] {
  const out: string[] = [];
  const own = readStrProp(obj, 'text').trim();
  const children = pluginDataChildren(obj);
  if (own.length > 0 && children.length === 0) {
    out.push(own);
    return out;
  }
  for (let i = 0; i < children.length; i++) {
    const ch = asRecord(children[i]);
    if (ch !== null) {
      const sub = collectVersionLines(ch);
      for (let j = 0; j < sub.length; j++) {
        out.push(sub[j]);
      }
    }
  }
  if (out.length === 0 && own.length > 0) {
    out.push(own);
  }
  return out;
}

function extractSimpleTable(obj: Record<string, Object>, target: StyledPluginNode): void {
  const walk = (node: Record<string, Object>, inHead: boolean): void => {
    const comp = pluginDataComponent(node);
    const children = pluginDataChildren(node);
    if (comp === 'thead') {
      for (let i = 0; i < children.length; i++) {
        const ch = asRecord(children[i]);
        if (ch !== null) {
          walk(ch, true);
        }
      }
    } else if (comp === 'tbody') {
      for (let i = 0; i < children.length; i++) {
        const ch = asRecord(children[i]);
        if (ch !== null) {
          walk(ch, false);
        }
      }
    } else if (comp === 'tr') {
      const rowCells: string[] = [];
      let allTh = true;
      for (let i = 0; i < children.length; i++) {
        const ch = asRecord(children[i]);
        if (ch !== null) {
          if (pluginDataComponent(ch) !== 'th') {
            allTh = false;
          }
          rowCells.push(collectNodeText(ch));
        }
      }
      if (inHead || allTh) {
        if (target.tableHeaders.length === 0) {
          target.tableHeaders = rowCells;
        }
      } else if (rowCells.length > 0) {
        target.tableRows.push(rowCells);
      }
    } else {
      for (let i = 0; i < children.length; i++) {
        const ch = asRecord(children[i]);
        if (ch !== null) {
          walk(ch, inHead);
        }
      }
    }
  };
  walk(obj, false);
}

function buildNodeContext(obj: Record<string, Object>, ancestors: CssAncestor[], prevSibling: CssAncestor | null): CssNodeContext {
  const props = asRecord(obj['props']);
  const classRaw = readStrProp(props, 'class').toLowerCase();
  const classes = new Set<string>();
  const parts = classRaw.split(/\s+/);
  for (let i = 0; i < parts.length; i++) {
    if (parts[i].length > 0) {
      classes.add(parts[i]);
    }
  }
  const attrs = new Set<string>();
  if (props !== null && props['open'] !== undefined && String(props['open']).toLowerCase() !== 'false') {
    attrs.add('open');
  }
  return new CssNodeContext(
    pluginDataComponent(obj),
    classes,
    readStrProp(props, 'style'),
    attrs,
    ancestors,
    prevSibling
  );
}

function collectNodeText(obj: Record<string, Object>): string {
  if (pluginDataComponent(obj) === 'vicon') {
    return '';
  }
  const parts: string[] = [];
  const own = readStrProp(obj, 'text');
  if (own.length > 0) {
    parts.push(own);
  }
  const children = pluginDataChildren(obj);
  for (let i = 0; i < children.length; i++) {
    const ch = asRecord(children[i]);
    if (ch !== null && !IGNORED_TAGS.includes(pluginDataComponent(ch))) {
      const sub = collectNodeText(ch);
      if (sub.length > 0) {
        parts.push(sub);
      }
    }
  }
  return parts.join('');
}

function parseAspectRatioValue(raw: string): number {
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

function asRecord(value: Object | null | undefined): Record<string, Object> | null {
  return value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object> : null;
}

function readStrProp(obj: Record<string, Object> | null, key: string): string {
  if (obj === null) {
    return '';
  }
  const value = obj[key];
  return value === null || value === undefined ? '' : String(value);
}

function semanticTint(raw: string, primaryHex: string): string {
  const key = raw.trim().toLowerCase();
  if (key.startsWith('#')) {
    return key;
  }
  if (key === 'success' || key === 'green') {
    return '#2DC98A';
  }
  if (key === 'warning' || key === 'orange' || key === 'amber') {
    return '#FFB74D';
  }
  if (key === 'error' || key === 'red') {
    return '#EF5350';
  }
  if (key === 'deep-orange') {
    return '#FF7043';
  }
  if (key === 'indigo') {
    return '#6670F2';
  }
  if (key === 'teal') {
    return '#26B8A8';
  }
  if (key === 'cyan') {
    return '#26BFD9';
  }
  if (key === 'grey' || key === 'gray' || key === 'secondary') {
    return '#8E939E';
  }
  return primaryHex;
}

function mapFontWeight(weight: number): FontWeight {
  if (weight >= 700) {
    return FontWeight.Bold;
  }
  if (weight >= 600) {
    return FontWeight.Medium;
  }
  if (weight >= 500) {
    return FontWeight.Medium;
  }
  return FontWeight.Regular;
}

function mapTextAlign(align: string): TextAlign {
  if (align === 'center') {
    return TextAlign.Center;
  }
  if (align === 'end' || align === 'right') {
    return TextAlign.End;
  }
  return TextAlign.Start;
}

function mapHorizontalAlign(align: string): HorizontalAlign {
  if (align === 'center') {
    return HorizontalAlign.Center;
  }
  if (align === 'end' || align === 'right') {
    return HorizontalAlign.End;
  }
  return HorizontalAlign.Start;
}

function chunkNodes(items: StyledPluginNode[], columns: number): StyledPluginNode[][] {
  const out: StyledPluginNode[][] = [];
  const size = Math.max(1, columns);
  for (let i = 0; i < items.length; i += size) {
    out.push(items.slice(i, i + size));
  }
  return out;
}

/**
 * 鸿蒙原生的样式表驱动动态插件页面组件：支持响应式网格、语义标签、`details/summary` 折叠与 `.app-card-shell` 描边。
 */
@Component
export struct NativePluginStyledPageView {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @Prop nodes: StyledPluginNode[] = [];

  build() {
    Column({ space: 12 }) {
      ForEach(this.nodes, (node: StyledPluginNode) => {
        StyledPluginNodeView({ node: node, isDark: this.isDark, accentHex: this.accentHex })
      }, (node: StyledPluginNode) => node.id)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@Component
struct StyledPluginNodeView {
  @Prop node: StyledPluginNode = new StyledPluginNode('', '');
  @Prop isDark: boolean = true;
  @Prop accentHex: string = '#317AF7';
  @State private detailsExpanded: boolean = false;

  aboutToAppear(): void {
    this.detailsExpanded = this.node.detailsOpen;
  }

  private resolvedBg(): string | Color {
    return this.node.bgHex.length > 0 ? this.node.bgHex : Color.Transparent;
  }

  private resolvedTextColor(): string {
    return this.node.textHex.length > 0 ? this.node.textHex : mpPrimaryText(this.isDark);
  }

  build() {
    if (this.node.kind === 'details') {
      Column({ space: 4 }) {
        Row({ space: 4 }) {
          Text(this.node.summaryText || '展开详情')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.accentHex)
          SymbolGlyph(this.detailsExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(12)
            .fontColor([this.accentHex])
        }
        .width('100%')
        .constraintSize({ minHeight: 36 })
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.detailsExpanded = !this.detailsExpanded;
        })

        if (this.detailsExpanded && this.node.summaryLines.length > 0) {
          Column({ space: 5 }) {
            Divider().color(this.isDark ? '#1FFFFFFF' : '#1A000000')
            ForEach(this.node.summaryLines, (line: string, idx: number) => {
              Text(line)
                .fontSize(11.5)
                .lineHeight(18)
                .fontColor(mpSecondaryText(this.isDark))
                .width('100%')
                .textAlign(TextAlign.Start)
            }, (line: string, idx: number) => `${this.node.id}_ln_${idx}`)
          }
          .width('100%')
          .padding({ top: 4 })
        }
      }
      .width('100%')
    } else if (this.node.kind === 'image') {
      MpRemoteImage({
        src: this.node.imageSrc,
        imgWidth: '100%',
        imgHeight: this.node.imageAspectRatio > 0 ? 240 : 148,
        imgRadius: this.node.radius,
        fit: this.node.imageCover ? ImageFit.Cover : ImageFit.Contain,
        placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
      })
        .width('100%')
        .aspectRatio(this.node.imageAspectRatio > 0 ? this.node.imageAspectRatio : 0.6667)
        .clip(true)
        .borderRadius(this.node.radius)
        .accessibilityText(this.node.imageAlt)
    } else if (this.node.kind === 'button') {
      Row({ space: 5 }) {
        if (this.node.buttonHasRefreshIcon) {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(13)
            .fontColor([this.buttonTextColor()])
        }
        Text(this.node.text || '执行')
          .fontSize(this.node.buttonSize === 'small' ? 12.5 : 13.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.buttonTextColor())
          .maxLines(1)
      }
      .padding({
        left: this.node.buttonVariant === 'text' ? 6 : 14,
        right: this.node.buttonVariant === 'text' ? 6 : 14,
        top: this.node.buttonVariant === 'text' ? 6 : 7,
        bottom: this.node.buttonVariant === 'text' ? 6 : 7
      })
      .backgroundColor(this.buttonBgColor())
      .borderRadius(999)
      .border(this.node.buttonVariant === 'outlined'
        ? { width: 1, color: applyAlphaHex(semanticTint(this.node.buttonColor, this.accentHex), 0.5) }
        : { width: 0, color: Color.Transparent })
      .width(this.node.buttonBlock ? '100%' : 'auto')
      .justifyContent(FlexAlign.Center)
    } else if (this.node.kind === 'icon') {
      SymbolGlyph(this.node.text.toLowerCase().includes('check')
        ? $r('sys.symbol.checkmark_circle_fill')
        : $r('sys.symbol.dot_grid_1x2'))
        .fontSize(Math.max(12, Math.min(24, this.node.fontSize)))
        .fontColor([semanticTint(this.node.buttonColor, this.resolvedTextColor())])
    } else if (this.node.kind === 'chip') {
      Text(this.node.text)
        .fontSize(11.5)
        .fontWeight(FontWeight.Medium)
        .fontColor(semanticTint(this.node.buttonColor, this.accentHex))
        .padding({ left: 9, right: 9, top: 3, bottom: 3 })
        .backgroundColor(applyAlphaHex(semanticTint(this.node.buttonColor, this.accentHex), 0.16))
        .borderRadius(999)
        .maxLines(1)
    } else if (this.node.kind === 'table') {
      Scroll() {
        Column({ space: 0 }) {
          if (this.node.tableHeaders.length > 0) {
            Row({ space: 8 }) {
              ForEach(this.node.tableHeaders, (head: string, idx: number) => {
                Text(head)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width(idx === 0 ? 120 : 88)
                  .maxLines(1)
              }, (head: string, idx: number) => `${this.node.id}_th_${idx}`)
            }
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor(this.isDark ? '#14FFFFFF' : '#0A000000')
          }
          ForEach(this.node.tableRows, (row: string[], rIdx: number) => {
            Row({ space: 8 }) {
              ForEach(row, (cell: string, cIdx: number) => {
                Text(cell)
                  .fontSize(12)
                  .fontColor(mpPrimaryText(this.isDark))
                  .width(cIdx === 0 ? 120 : 88)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }, (cell: string, cIdx: number) => `${this.node.id}_td_${rIdx}_${cIdx}`)
            }
            .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            .border({ width: { top: 0.5 }, color: this.isDark ? '#1AFFFFFF' : '#12000000' })
          }, (row: string[], rIdx: number) => `${this.node.id}_tr_${rIdx}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .align(Alignment.Start)
      .scrollBar(BarState.Off)
      .width('100%')
      .borderRadius(10)
      .border({ width: 0.75, color: this.isDark ? '#1FFFFFFF' : '#14000000' })
    } else if (this.node.kind === 'text') {
      if (this.node.pseudoWidth > 0 && this.node.pseudoHeight > 0) {
        Row({ space: this.node.gapCol > 0 ? this.node.gapCol : 8 }) {
          Row()
            .width(this.node.pseudoWidth)
            .height(this.node.pseudoHeight)
            .borderRadius(this.node.pseudoRadius)
            .backgroundColor(this.node.pseudoColorHex || this.accentHex)
          Text(this.node.text)
            .fontSize(this.node.fontSize)
            .fontWeight(mapFontWeight(this.node.fontWeight))
            .fontColor(this.resolvedTextColor())
        }
        .width('100%')
        .margin({ top: this.node.marginTop, bottom: this.node.marginBottom })
        .alignItems(VerticalAlign.Center)
      } else {
        Text(this.node.text)
          .fontSize(this.node.fontSize)
          .fontWeight(mapFontWeight(this.node.fontWeight))
          .fontColor(this.resolvedTextColor())
          .textAlign(mapTextAlign(this.node.textAlign))
          .maxLines(this.node.maxLines > 0 ? this.node.maxLines : 100)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ top: this.node.padTop, bottom: this.node.padBottom, left: this.node.padStart, right: this.node.padEnd })
          .margin({ top: this.node.marginTop, bottom: this.node.marginBottom, left: this.node.marginStart, right: this.node.marginEnd })
          .constraintSize({ minWidth: this.node.minWidth, minHeight: this.node.minHeight })
          .backgroundColor(this.resolvedBg())
          .borderRadius(this.node.radius)
          .border(this.node.borderWidth > 0 ? { width: this.node.borderWidth, color: this.node.borderHex } : { width: 0, color: Color.Transparent })
          .opacity(this.node.opacity)
      }
    } else if (this.node.kind === 'grid') {
      Column({ space: this.node.gapRow > 0 ? this.node.gapRow : 12 }) {
        ForEach(chunkNodes(this.node.children, this.node.gridColumns), (rowItems: StyledPluginNode[], rIdx: number) => {
          Row({ space: this.node.gapCol > 0 ? this.node.gapCol : 12 }) {
            ForEach(rowItems, (cell: StyledPluginNode) => {
              StyledPluginNodeView({ node: cell, isDark: this.isDark, accentHex: this.accentHex })
                .layoutWeight(1)
            }, (cell: StyledPluginNode) => cell.id)
            if (rowItems.length < this.node.gridColumns) {
              Row().layoutWeight(this.node.gridColumns - rowItems.length)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }, (rowItems: StyledPluginNode[], rIdx: number) => `${this.node.id}_row_${rIdx}`)
      }
      .width('100%')
      .padding({ top: this.node.padTop, bottom: this.node.padBottom, left: this.node.padStart, right: this.node.padEnd })
      .margin({ top: this.node.marginTop, bottom: this.node.marginBottom, left: this.node.marginStart, right: this.node.marginEnd })
    } else if (this.node.kind === 'flex_wrap') {
      Flex({
        wrap: FlexWrap.Wrap,
        justifyContent: this.node.justifyContent === 'center'
          ? FlexAlign.Center
          : (this.node.justifyContent === 'flex-end' || this.node.justifyContent === 'end'
            ? FlexAlign.End
            : FlexAlign.Start),
        alignItems: ItemAlign.Center,
        space: { main: LengthMetricsVp(this.node.gapCol), cross: LengthMetricsVp(this.node.gapRow) }
      }) {
        ForEach(this.node.children, (child: StyledPluginNode) => {
          StyledPluginNodeView({ node: child, isDark: this.isDark, accentHex: this.accentHex })
        }, (child: StyledPluginNode) => child.id)
      }
      .width('100%')
      .padding({ top: this.node.padTop, bottom: this.node.padBottom, left: this.node.padStart, right: this.node.padEnd })
      .margin({ top: this.node.marginTop, bottom: this.node.marginBottom, left: this.node.marginStart, right: this.node.marginEnd })
    } else if (this.node.kind === 'row') {
      Row({ space: this.node.gapCol > 0 ? this.node.gapCol : 8 }) {
        ForEach(this.node.children, (child: StyledPluginNode) => {
          StyledPluginNodeView({ node: child, isDark: this.isDark, accentHex: this.accentHex })
        }, (child: StyledPluginNode) => child.id)
      }
      .width('100%')
      .justifyContent(this.node.justifyContent === 'space-between'
        ? FlexAlign.SpaceBetween
        : (this.node.justifyContent === 'center'
          ? FlexAlign.Center
          : (this.node.justifyContent === 'flex-end' || this.node.justifyContent === 'end'
            ? FlexAlign.End
            : FlexAlign.Start)))
      .alignItems(VerticalAlign.Center)
      .padding({ top: this.node.padTop, bottom: this.node.padBottom, left: this.node.padStart, right: this.node.padEnd })
      .margin({ top: this.node.marginTop, bottom: this.node.marginBottom, left: this.node.marginStart, right: this.node.marginEnd })
    } else {
      Column({ space: this.node.gapRow }) {
        ForEach(this.node.children, (child: StyledPluginNode) => {
          StyledPluginNodeView({ node: child, isDark: this.isDark, accentHex: this.accentHex })
        }, (child: StyledPluginNode) => child.id)
      }
      .width('100%')
      .alignItems(mapHorizontalAlign(this.node.textAlign))
      .padding({ top: this.node.padTop, bottom: this.node.padBottom, left: this.node.padStart, right: this.node.padEnd })
      .margin({ top: this.node.marginTop, bottom: this.node.marginBottom, left: this.node.marginStart, right: this.node.marginEnd })
      .backgroundColor(this.resolvedBg())
      .borderRadius(this.node.radius)
      .clip(this.node.radius > 0)
      .border({
        width: {
          top: Math.max(this.node.borderWidth, this.node.borderTopWidth),
          bottom: Math.max(this.node.borderWidth, this.node.borderBottomWidth),
          left: this.node.borderWidth,
          right: this.node.borderWidth
        },
        color: {
          top: this.node.borderTopWidth > 0 ? this.node.borderTopHex : this.node.borderHex,
          bottom: this.node.borderBottomWidth > 0 ? this.node.borderBottomHex : this.node.borderHex,
          left: this.node.borderHex,
          right: this.node.borderHex
        }
      })
      .opacity(this.node.opacity)
    }
  }

  private buttonTextColor(): string {
    if (this.node.buttonVariant === 'elevated' || this.node.buttonVariant === 'flat') {
      return '#FFFFFF';
    }
    return semanticTint(this.node.buttonColor, this.accentHex);
  }

  private buttonBgColor(): string | Color {
    if (this.node.buttonVariant === 'text' || this.node.buttonVariant === 'outlined') {
      return Color.Transparent;
    }
    const tint = semanticTint(this.node.buttonColor, this.accentHex);
    if (this.node.buttonVariant === 'elevated' || this.node.buttonVariant === 'flat') {
      return tint;
    }
    return applyAlphaHex(tint, this.isDark ? 0.20 : 0.14);
  }
}

function LengthMetricsVp(value: number): LengthMetrics {
  return LengthMetrics.vp(Math.max(0, value));
}
