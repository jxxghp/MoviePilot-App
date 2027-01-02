import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { HarmonyPluginNativeCapabilities } from './runtime/HarmonyPluginNativeCapabilities';
import { HarmonyLocalPluginShellView } from './runtime/HarmonyLocalPluginShellView';
import { HarmonyPluginHeaderAction } from './runtime/HarmonyPluginHostBridgeV2';
import { MoviePilotRepository, RustCoreBridge, MpRemoteImage, harmonyPermissionAllows } from '@moviepilot/core_rust_bridge';
import { PluginDataImage, collectPluginDataImages, hasPluginDataImages, pluginDataChildren, pluginDataComponent, pluginDataCentersContent,
  resolvePluginDataImageSource } from './PluginDataImages';
import {
  NativePluginStyledPageView,
  StyledPluginNode,
  compileStyledPluginTree,
  hasEmbeddedPluginStyles
} from './PluginStyledPageView';
import {
  CinematicPanel,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyDynamicLight,
  harmonyText,
  HarmonySheetHeader,
  HarmonyThemeColors,
  HarmonyPluginSheetSkeleton,
  HarmonyFormDivider,
  HarmonyFormInputRow,
  HarmonyFormMultilineRow,
  HarmonyFormSearchBar,
  mpOnAccentText,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';

/** 插件选择字段的显示标题与提交值。 */
export interface PluginSelectOption {
  title: string;
  value: string;
}

/** 原生插件表单字段及其可见性和候选项。 */
export interface PluginFieldPlan {
  component: string;
  modelKey?: string;
  label: string;
  hint: string;
  visible: boolean;
  visibleExpr?: string;
  text: string;
  multiple?: boolean;
  items?: PluginSelectOption[];
  min?: number;
  max?: number;
  step?: number;
  actionName?: string;
}

/** 遗留 Vue 插件向原生标题栏公开的动作。 */
export interface VueChromeAction {
  id: string;
  title: string;
  icon: string;
  enabled: boolean;
}

/** 遗留 Vue 插件请求的原生确认框内容。 */
export interface VueChromeConfirmation {
  id: string;
  title: string;
  message: string;
  confirmText: string;
  cancelText: string;
  destructive: boolean;
}

/** 原生统计卡片内容及其内嵌进度条。 */
export interface PluginStatCell {
  label: string;
  value: string;
  sub: string;
  progressGroups?: PluginProgressGroup[];
}

/** 单条 Vuetify 线性进度条的值与显示属性。 */
export interface PluginProgressSpec {
  value: number;
  color: string;
  height: number;
  rounded: boolean;
  backgroundOpacity: number;
}

/** 一个普通进度条或叠放在同一轨道上的多条进度条。 */
export interface PluginProgressGroup {
  id: string;
  height: number;
  radius: number;
  bars: PluginProgressSpec[];
}

/** 插件图表的一条序列数据及可读标签。 */
interface PluginChartPoint {
  label: string;
  value: number;
}

/** 插件图表在原生数据页与仪表盘中共用的展示值。 */
interface PluginChartData {
  type: string;
  points: PluginChartPoint[];
}

/** 从插件 JSON 提取的原生展示块。 */
export interface PluginDataBlock {
  id: string;
  kind: string;
  title: string;
  subtitle?: string;
  body: string;
  tone: string;
  imageUrl?: string;
  images?: PluginDataImage[];
  cellImages?: PluginDataImage[][][];
  headerImages?: PluginDataImage[][];
  columnWidths?: number[];
  chips?: string[];
  headers?: string[];
  rows?: string[][];
  stats?: PluginStatCell[];
  progress?: PluginProgressSpec;
  progressGroup?: PluginProgressGroup;
  progressGroups?: PluginProgressGroup[];
  chart?: PluginChartData;
}

/**
 * 鸿蒙侧 Vue 模块联邦插件头部/返回控制句柄：
 * 让外部原生标题栏（`NativeBackHeader`）能直接触发 Web 内部 sheet 动作或优雅关闭弹窗。
 */
export class HarmonyVueChromeController {
  invokeActionHandler: ((actionId: string) => void) | null = null;
  requestCloseHandler: (() => boolean) | null = null;

  /** 将标题栏动作转交当前插件容器。 */
  invokeAction(actionId: string): void {
    if (this.invokeActionHandler) {
      this.invokeActionHandler(actionId);
    }
  }

  /** 尝试关闭当前插件内部弹层，返回是否已经处理。 */
  requestClose(): boolean {
    if (this.requestCloseHandler) {
      return this.requestCloseHandler();
    }
    return false;
  }
}

/** 为受控 Web 容器转发标题栏桥接消息。 */
class HarmonyChromeBridgeProxy {
  private handler: (rawJson: string) => void;

  /** 保存由宿主提供的消息处理器。 */
  constructor(handler: (rawJson: string) => void) {
    this.handler = handler;
  }

  /** 转发原始消息，由宿主执行协议校验。 */
  postMessage(rawJson: string): void {
    this.handler(rawJson);
  }
}

/** 只将非空且非数组的 JSON 对象转换为键值表。 */
function asObj(v: Object | null | undefined): Record<string, Object> | null {
  if (v !== null && v !== undefined && typeof v === 'object' && !Array.isArray(v)) {
    return v as Record<string, Object>;
  }
  return null;
}

/** 读取 JSON 数组，其余输入回退为空列表。 */
function asList(v: Object | null | undefined): Object[] {
  if (v !== null && v !== undefined && Array.isArray(v)) {
    return v as Object[];
  }
  return [];
}

/** 读取可显示字符串，避免将空值转换成文字 null。 */
function readStr(obj: Record<string, Object> | null, key: string, fallback: string = ''): string {
  if (!obj) { return fallback; }
  const v = obj[key];
  if (v === null || v === undefined) { return fallback; }
  const s = String(v);
  return s === 'null' ? fallback : s;
}

/** 兼容布尔值和字符串形式的插件属性。 */
function readBool(obj: Record<string, Object> | null, key: string, fallback: boolean = false): boolean {
  if (!obj) { return fallback; }
  const v = obj[key];
  if (v === null || v === undefined) { return fallback; }
  if (typeof v === 'boolean') { return v; }
  return String(v).toLowerCase() === 'true';
}

/** 将 Vuetify 线性进度数值夹取到 0..100 百分比范围。 */
function normalizeProgressPercent(value: number): number {
  return Math.max(0, Math.min(100, value));
}

/** 从内联 CSS 文本中读取一个样式属性。 */
function readStyleValue(style: string, property: string): string {
  const declarations = style.split(';');
  for (let i = 0; i < declarations.length; i++) {
    const parts = declarations[i].split(':');
    if (parts.length >= 2 && parts[0].trim().toLowerCase() === property.toLowerCase()) {
      return parts.slice(1).join(':').trim();
    }
  }
  return '';
}

/** 将 CSS 像素尺寸解析为有限的非负数字。 */
function readCssDimension(style: string, property: string, fallback: number): number {
  const raw = readStyleValue(style, property).toLowerCase().replace('px', '').trim();
  if (raw.length === 0) { return fallback; }
  const value = Number(raw);
  return Number.isFinite(value) && value >= 0 ? value : fallback;
}

/** 读取单条 VProgressLinear 节点的值、颜色、轨道高度和圆角属性。 */
function parseProgressSpec(node: Record<string, Object>): PluginProgressSpec {
  const props = asObj(node['props']);
  let rawValue = props ? props['model-value'] : undefined;
  if (rawValue === undefined && props) { rawValue = props['modelValue']; }
  if (rawValue === undefined && props) { rawValue = props['value']; }
  const parsedValue = Number(rawValue === undefined || rawValue === null ? 0 : String(rawValue));
  const rawHeight = Number(props && props['height'] !== undefined ? String(props['height']).replace('px', '') : '6');
  const roundedValue = props ? props['rounded'] : undefined;
  const rounded = roundedValue === undefined || String(roundedValue).toLowerCase() !== 'false' && String(roundedValue) !== '0';
  const rawOpacity = Number(readStr(props, 'bg-opacity', readStr(props, 'bgOpacity', '0.26')));
  return {
    value: normalizeProgressPercent(Number.isFinite(parsedValue) ? parsedValue : 0),
    color: readStr(props, 'color', 'primary'),
    height: Number.isFinite(rawHeight) && rawHeight > 0 ? rawHeight : 6,
    rounded: rounded,
    backgroundOpacity: Number.isFinite(rawOpacity) ? Math.max(0, Math.min(1, rawOpacity)) : 0.26
  };
}

/** 组合线性进度条节点，并按父级内联样式保留相对定位叠放尺寸。 */
function makeProgressGroup(nodes: Object[], id: string, style: string = ''): PluginProgressGroup | null {
  const bars: PluginProgressSpec[] = [];
  for (let i = 0; i < nodes.length; i++) {
    const node = asObj(nodes[i]);
    if (node && readStr(node, 'component').toLowerCase() === 'vprogresslinear') {
      bars.push(parseProgressSpec(node));
    }
  }
  if (bars.length === 0) { return null; }
  const defaultHeight = bars.reduce((height: number, bar: PluginProgressSpec) => Math.max(height, bar.height), 0);
  const height = readCssDimension(style, 'height', defaultHeight);
  return {
    id: id,
    height: height,
    radius: readCssDimension(style, 'border-radius', height / 2),
    bars: bars
  };
}

/** 递归查找节点树中的线性进度条和相对定位叠放组。 */
function collectProgressGroups(nodes: Object[], prefix: string): PluginProgressGroup[] {
  const groups: PluginProgressGroup[] = [];
  for (let i = 0; i < nodes.length; i++) {
    const node = asObj(nodes[i]);
    if (!node) { continue; }
    const component = readStr(node, 'component').toLowerCase();
    const children = asList(node['content']);
    const props = asObj(node['props']);
    const style = readStr(props, 'style') || readStr(node, 'style');
    if (component === 'vprogresslinear') {
      const group = makeProgressGroup([node], `${prefix}_${groups.length}`);
      if (group) { groups.push(group); }
      continue;
    }
    const allProgressChildren = children.length > 0 && children.every((child: Object) => {
      const childNode = asObj(child);
      return childNode !== null && readStr(childNode, 'component').toLowerCase() === 'vprogresslinear';
    });
    if (component === 'div' && readStyleValue(style, 'position').toLowerCase() === 'relative' && allProgressChildren) {
      const group = makeProgressGroup(children, `${prefix}_${groups.length}`, style);
      if (group) { groups.push(group); }
      continue;
    }
    const nested = collectProgressGroups(children, `${prefix}_${groups.length}`);
    for (let j = 0; j < nested.length; j++) { groups.push(nested[j]); }
  }
  return groups;
}

/** 将主题十六进制颜色的 alpha 通道按轨道透明度缩放。 */
function colorWithOpacity(color: string, opacity: number): string {
  if (!color.startsWith('#') || (color.length !== 7 && color.length !== 9)) { return color; }
  const hasAlpha = color.length === 9;
  const alpha = hasAlpha ? parseInt(color.slice(1, 3), 16) : 255;
  const scaled = Math.max(0, Math.min(255, Math.round(alpha * opacity))).toString(16).padStart(2, '0');
  return `#${scaled}${hasAlpha ? color.slice(3) : color.slice(1)}`;
}

/** 浅复制字段映射，避免表单草稿直接修改原始模板。 */
function copyRecord(src: Record<string, Object>): Record<string, Object> {
  const next: Record<string, Object> = {};
  const keys = Object.keys(src);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    next[k] = src[k];
  }
  return next;
}

/** 解开 V3 响应信封，并兼容直接返回模板的旧插件。 */
function unwrapV3Envelope(rawJson: string): Record<string, Object> | null {
  try {
    if (!rawJson || rawJson.trim().length === 0) { return null; }
    const parsed = asObj(JSON.parse(rawJson) as Object);
    if (!parsed) { return null; }
    if (parsed['conf'] === undefined && parsed['page'] === undefined) {
      const inner = asObj(parsed['data']);
      if (inner) { return inner; }
    }
    return parsed;
  } catch {
    return null;
  }
}

function parseSelectItems(rawItems: Object | null | undefined): PluginSelectOption[] {
  const arr = asList(rawItems);
  const out: PluginSelectOption[] = [];
  for (let i = 0; i < arr.length; i++) {
    const it = arr[i];
    const rec = asObj(it);
    if (rec) {
      const title = readStr(rec, 'title') || readStr(rec, 'text') || readStr(rec, 'label') || readStr(rec, 'value');
      const val = readStr(rec, 'value') || title;
      if (val.length > 0) {
        out.push({ title: title || val, value: val });
      }
    } else if (it !== null && it !== undefined) {
      const s = String(it);
      if (s.length > 0) {
        out.push({ title: s, value: s });
      }
    }
  }
  return out;
}

function isNonVisualPluginTag(comp: string): boolean {
  const lower = comp.trim().toLowerCase();
  return lower === 'style' || lower === 'script' || lower === 'link' || lower === 'meta' || lower === 'vdialogclosebtn';
}

function extractNodeConditionExpr(node: Record<string, Object>, props: Record<string, Object> | null): string {
  const parts: string[] = [];
  const candidates: string[] = [
    readStr(props, 'v-if'),
    readStr(props, 'v-show'),
    readStr(props, 'vIf'),
    readStr(props, 'vShow'),
    readStr(node, 'v-if'),
    readStr(node, 'v-show')
  ];
  for (let i = 0; i < candidates.length; i++) {
    const c = candidates[i].trim();
    if (c.length > 0 && !parts.includes(c)) {
      parts.push(`(${c})`);
    }
  }
  const directives = asList(node['directives']);
  for (let d = 0; d < directives.length; d++) {
    const dir = asObj(directives[d]);
    const name = readStr(dir, 'name').toLowerCase();
    const expr = readStr(dir, 'expression') || readStr(dir, 'value');
    if ((name === 'if' || name === 'v-if' || name === 'show' || name === 'v-show') && expr.trim().length > 0) {
      parts.push(`(${expr.trim()})`);
    }
  }
  return parts.join(' && ');
}

function combineExpr(parentExpr: string, selfExpr: string): string {
  if (parentExpr.length > 0 && selfExpr.length > 0) {
    return `${parentExpr} && ${selfExpr}`;
  }
  return parentExpr.length > 0 ? parentExpr : selfExpr;
}

function collectModelVisibilityExprs(nodes: Object[], inheritedExpr: string, outMap: Map<string, string>): void {
  for (let i = 0; i < nodes.length; i++) {
    const node = asObj(nodes[i]);
    if (!node) { continue; }
    const comp = readStr(node, 'component');
    if (isNonVisualPluginTag(comp)) { continue; }
    const props = asObj(node['props']);
    const merged = combineExpr(inheritedExpr, extractNodeConditionExpr(node, props));
    const modelKey = readStr(props, 'model') || readStr(props, 'v-model');
    if (modelKey.length > 0 && merged.length > 0) {
      outMap.set(modelKey, merged);
    }
    const content = asList(node['content']);
    if (content.length > 0) {
      collectModelVisibilityExprs(content, merged, outMap);
    }
  }
}

function extractFallbackFormFields(nodes: Object[], out: PluginFieldPlan[], inheritedExpr: string = ''): void {
  const fieldKinds: string[] = [
    'VSwitch', 'VCheckbox', 'VCronField', 'VSelect', 'VAutocomplete',
    'VCombobox', 'VSlider', 'VBtn', 'VTextField', 'VTextarea', 'VAceEditor', 'VAlert'
  ];
  for (let i = 0; i < nodes.length; i++) {
    const node = asObj(nodes[i]);
    if (!node) { continue; }
    const comp = readStr(node, 'component');
    if (isNonVisualPluginTag(comp)) { continue; }
    const props = asObj(node['props']);
    const mergedExpr = combineExpr(inheritedExpr, extractNodeConditionExpr(node, props));
    const text = typeof node['text'] === 'string' ? (node['text'] as string) : '';
    if (comp.length > 0 && fieldKinds.includes(comp)) {
      const modelKey = readStr(props, 'model') || readStr(props, 'v-model');
      const label = readStr(props, 'label') || readStr(props, 'title') || readStr(props, 'placeholder') || text || modelKey;
      const hint = readStr(props, 'hint');
      const items = parseSelectItems(props ? props['items'] : undefined);
      const rawMin = props && props['min'] !== undefined ? Number(props['min']) : NaN;
      const rawMax = props && props['max'] !== undefined ? Number(props['max']) : NaN;
      const rawStep = props && props['step'] !== undefined ? Number(props['step']) : NaN;
      const eventsObj = asObj(node['events']);
      const clickEv = asObj(eventsObj ? eventsObj['click'] : undefined);
      const actionName = readStr(clickEv, 'api') || readStr(props, 'href') || readStr(props, 'action');
      out.push({
        component: comp,
        modelKey: modelKey.length > 0 ? modelKey : undefined,
        label: label,
        hint: hint,
        visible: true,
        visibleExpr: mergedExpr.length > 0 ? mergedExpr : undefined,
        text: text || readStr(props, 'text'),
        multiple: readBool(props, 'multiple', false) || readBool(props, 'chips', false),
        items: items,
        min: Number.isFinite(rawMin) ? rawMin : undefined,
        max: Number.isFinite(rawMax) ? rawMax : undefined,
        step: Number.isFinite(rawStep) && rawStep > 0 ? rawStep : undefined,
        actionName: actionName.length > 0 ? actionName : undefined
      });
    }
    const content = asList(node['content']);
    if (content.length > 0) {
      extractFallbackFormFields(content, out, mergedExpr);
    }
  }
}

/** 聚合可读文字，图片按钮的 tooltip 不作为可见标签。 */
function collectPlainText(node: Record<string, Object> | null): string {
  if (!node) { return ''; }
  const comp = readStr(node, 'component');
  if (isNonVisualPluginTag(comp)) { return ''; }
  const parts: string[] = [];
  const direct = typeof node['text'] === 'string' ? (node['text'] as string).trim() : '';
  if (direct.length > 0 && !direct.startsWith('.') && !direct.includes('{display:')) {
    parts.push(direct);
  }
  const props = asObj(node['props']);
  const propTitle = readStr(props, 'title').trim();
  const propText = readStr(props, 'text').trim();
  const imageButton = pluginDataComponent(node) === 'vbtn' && hasPluginDataImages(node);
  if (!imageButton && propTitle.length > 0 && !parts.includes(propTitle)) { parts.push(propTitle); }
  if (propText.length > 0 && !parts.includes(propText)) { parts.push(propText); }
  const children = pluginDataChildren(node);
  for (let i = 0; i < children.length; i++) {
    const childText = collectPlainText(asObj(children[i]));
    if (childText.length > 0) {
      parts.push(childText);
    }
  }
  return parts.join(' ').trim();
}

/** 提取表格文字与图片，统一整列宽度以保持表头、文字行和图片行对齐。 */
function extractTableBlock(node: Record<string, Object>, id: string, serverUrl: string): PluginDataBlock | null {
  const headers: string[] = [];
  const rows: string[][] = [];
  const headerImages: PluginDataImage[][] = [];
  const cellImages: PluginDataImage[][][] = [];
  const columnWidths: number[] = [];

  const walkTable = (cur: Record<string, Object> | null, inHead: boolean): void => {
    if (!cur) { return; }
    const tag = readStr(cur, 'component').toLowerCase();
    if (tag === 'thead') {
      const ch = pluginDataChildren(cur);
      for (let i = 0; i < ch.length; i++) { walkTable(asObj(ch[i]), true); }
      return;
    }
    if (tag === 'tr') {
      const cells = pluginDataChildren(cur);
      const rowCells: string[] = [];
      const rowImages: PluginDataImage[][] = [];
      let isHeaderRow = inHead;
      for (let c = 0; c < cells.length; c++) {
        const cellObj = asObj(cells[c]);
        if (!cellObj) { continue; }
        const cTag = readStr(cellObj, 'component').toLowerCase();
        if (cTag === 'th') { isHeaderRow = true; }
        if (cTag === 'th' || cTag === 'td') {
          rowCells.push(collectPlainText(cellObj));
          const images = collectPluginDataImages(cellObj, serverUrl);
          rowImages.push(images);
          const index = rowCells.length - 1;
          columnWidths[index] = images.reduce((width: number, img: PluginDataImage): number =>
            Math.max(width, img.width ?? 120), columnWidths[index] ?? 108);
        }
      }
      if (rowCells.length > 0) {
        if (isHeaderRow && headers.length === 0) {
          for (let h = 0; h < rowCells.length; h++) { headers.push(rowCells[h]); }
          headerImages.push(...rowImages);
        } else {
          rows.push(rowCells);
          cellImages.push(rowImages);
        }
      }
      return;
    }
    const ch = pluginDataChildren(cur);
    for (let i = 0; i < ch.length; i++) { walkTable(asObj(ch[i]), inHead); }
  };

  walkTable(node, false);
  if (headers.length === 0 && rows.length === 0) { return null; }
  return {
    id: id,
    kind: 'table',
    title: '',
    body: '',
    tone: 'default',
    headers: headers,
    rows: rows,
    cellImages: cellImages,
    headerImages: headerImages,
    columnWidths: columnWidths
  };
}

/** 聚合原生卡片内容，同时保留文本摘要无法表达的进度组件。 */
function extractCardSummary(cardNode: Record<string, Object>, serverUrl: string, id: string): PluginDataBlock | null {
  const props = asObj(cardNode['props']);
  let title = readStr(props, 'title').trim();
  let subtitle = readStr(props, 'subtitle').trim();
  const bodyLines: string[] = [];
  const chips: string[] = [];
  let imageUrl = '';
  const images = collectPluginDataImages(cardNode, serverUrl);

  const walkCard = (cur: Record<string, Object> | null): void => {
    if (!cur) { return; }
    const comp = readStr(cur, 'component');
    if (isNonVisualPluginTag(comp)) { return; }
    const cProps = asObj(cur['props']);
    const lower = comp.toLowerCase();
    if (['vimg', 'img', 'vcarouselitem'].includes(pluginDataComponent(cur))) {
      const src = readStr(cProps, 'src') || readStr(cProps, 'lazy-src');
      if (src.length > 0 && imageUrl.length === 0) {
        imageUrl = resolvePluginDataImageSource(src, serverUrl);
      }
      return;
    }
    if (comp === 'VCardTitle' || lower === 'h1' || lower === 'h2' || lower === 'h3' || lower === 'h4') {
      const t = collectPlainText(cur);
      if (t.length > 0) {
        if (title.length === 0) { title = t; } else if (!bodyLines.includes(t)) { bodyLines.push(t); }
      }
      return;
    }
    if (comp === 'VCardSubtitle') {
      const s = collectPlainText(cur);
      if (s.length > 0 && subtitle.length === 0) { subtitle = s; }
      return;
    }
    if (comp === 'VChip') {
      const ch = collectPlainText(cur);
      if (ch.length > 0 && !chips.includes(ch)) { chips.push(ch); }
      return;
    }
    const direct = typeof cur['text'] === 'string' ? (cur['text'] as string).trim() : '';
    if (direct.length > 0 && !direct.startsWith('.') && !direct.includes('{display:') && !bodyLines.includes(direct)) {
      bodyLines.push(direct);
    }
    const ch = asList(cur['content']);
    for (let i = 0; i < ch.length; i++) {
      walkCard(asObj(ch[i]));
    }
  };

  const children = asList(cardNode['content']);
  const progressGroups = collectProgressGroups(children, `${id}_progress`);
  for (let i = 0; i < children.length; i++) {
    walkCard(asObj(children[i]));
  }

  if (title.length === 0 && subtitle.length === 0 && bodyLines.length === 0 && chips.length === 0 && imageUrl.length === 0 && progressGroups.length === 0) {
    return null;
  }
  return {
    id: id,
    kind: 'card',
    title: title,
    subtitle: subtitle,
    body: bodyLines.join('\n'),
    tone: readStr(props, 'color', 'default'),
    imageUrl: imageUrl.length > 0 ? imageUrl : undefined,
    images: images,
    chips: chips.length > 0 ? chips : undefined,
    progressGroups: progressGroups
  };
}

/** 识别统计网格，并为每个统计单元保留其进度条。 */
function tryExtractStatGridFromRow(rowNode: Record<string, Object>, id: string): PluginDataBlock | null {
  if (hasPluginDataImages(rowNode)) { return null; }
  const cols = asList(rowNode['content']);
  if (cols.length < 2) { return null; }
  const stats: PluginStatCell[] = [];
  for (let i = 0; i < cols.length; i++) {
    const col = asObj(cols[i]);
    if (!col) { return null; }
    const comp = readStr(col, 'component');
    if (comp !== 'VCol' && comp !== 'div') { return null; }
    const textSegs: string[] = [];
    const gather = (n: Record<string, Object> | null): void => {
      if (!n) { return; }
      const c = readStr(n, 'component');
      if (isNonVisualPluginTag(c)) { return; }
      if (c === 'VTable' || c === 'table' || c === 'VAlert') { return; }
      const p = asObj(n['props']);
      const pt = readStr(p, 'title').trim();
      const ps = readStr(p, 'subtitle').trim();
      const dt = typeof n['text'] === 'string' ? (n['text'] as string).trim() : '';
      if (pt.length > 0 && !textSegs.includes(pt)) { textSegs.push(pt); }
      if (ps.length > 0 && !textSegs.includes(ps)) { textSegs.push(ps); }
      if (dt.length > 0 && !dt.startsWith('.') && !textSegs.includes(dt)) { textSegs.push(dt); }
      const kids = asList(n['content']);
      for (let k = 0; k < kids.length; k++) { gather(asObj(kids[k])); }
    };
    gather(col);
    if (textSegs.length < 2 || textSegs.length > 4) { return null; }
    // KPI 指标卡通常包含简短标题与数值
    if (textSegs[0].length > 26 || textSegs[1].length > 32) { return null; }
    stats.push({
      label: textSegs[0],
      value: textSegs[1],
      sub: textSegs.length >= 3 ? textSegs.slice(2).join(' · ') : '',
      progressGroups: collectProgressGroups(asList(col['content']), `${id}_stat_${i}`)
    });
  }
  if (stats.length < 2) { return null; }
  return {
    id: id,
    kind: 'stat_grid',
    title: '',
    body: '',
    tone: 'default',
    stats: stats
  };
}

/** 解析仪表盘常见的 ApexCharts 序列，保留数值、分类与序列名称。 */
function readPluginChart(props: Record<string, Object> | null, id: string): PluginDataBlock {
  const options = asObj(props?.['options']);
  const axis = asObj(options?.['xaxis']);
  const labels = asList(options?.['labels'] ?? axis?.['categories']);
  const type = readStr(asObj(options?.['chart']), 'type', readStr(props, 'type', 'bar')).toLowerCase();
  const points: PluginChartPoint[] = [];
  const series = asList(props?.['series']);

  for (let i = 0; i < series.length && points.length < 32; i++) {
    const item = asObj(series[i]);
    const grouped = Array.isArray(item?.['data']);
    const data: Object[] = grouped ? asList(item?.['data']) : [series[i]];
    const name = readStr(item, 'name');
    for (let j = 0; j < data.length && points.length < 32; j++) {
      const value = data[j];
      const point = asObj(value);
      const pair = asList(value);
      const rawValue = point ? point['y'] : (pair.length >= 2 ? pair[1] : value);
      if (typeof rawValue !== 'number' || !Number.isFinite(rawValue)) { continue; }
      const index = grouped ? j : i;
      const labelValue = point?.['x'] ?? pair[0] ?? labels[index];
      const label = typeof labelValue === 'string' || typeof labelValue === 'number' ? String(labelValue) : String(index + 1);
      points.push({ label: name ? `${name} · ${label}` : label, value: rawValue });
    }
  }
  return {
    id: id, kind: 'chart', tone: 'default',
    title: readStr(asObj(options?.['title']), 'text'), body: readStr(asObj(options?.['noData']), 'text'),
    chart: { type: type, points: points }
  };
}

/** 将 Vuetify 数据页 JSON 节点提取为鸿蒙原生展示块。 */
function extractDataBlocks(nodes: Object[], out: PluginDataBlock[], serverUrl: string = '', inheritedCenter: boolean = false): void {
  for (let i = 0; i < nodes.length; i++) {
    const node = asObj(nodes[i]);
    if (!node) { continue; }
    const comp = readStr(node, 'component');
    if (isNonVisualPluginTag(comp)) { continue; }
    const lower = pluginDataComponent(node);
    const props = asObj(node['props']);
    const text = typeof node['text'] === 'string' ? (node['text'] as string) : '';
    const content = pluginDataChildren(node);
    const style = readStr(props, 'style') || readStr(node, 'style');
    const centered = inheritedCenter || pluginDataCentersContent(node);

    if (lower === 'div' && readStyleValue(style, 'position').toLowerCase() === 'relative' && content.length > 0) {
      const allProgressChildren = content.every((child: Object) => {
        const childNode = asObj(child);
        return childNode !== null && readStr(childNode, 'component').toLowerCase() === 'vprogresslinear';
      });
      if (allProgressChildren) {
        const group = makeProgressGroup(content, `b_${out.length}`, style);
        if (group) {
          out.push({
            id: `b_${out.length}`,
            kind: 'progress_group',
            title: '',
            body: '',
            tone: 'default',
            progressGroup: group
          });
          continue;
        }
      }
    }

    if (lower === 'vapexchart' || lower === 'vchart') {
      out.push(readPluginChart(props, `b_${out.length}`));
      continue;
    }

    if (lower === 'vprogresslinear') {
      const progress = parseProgressSpec(node);
      out.push({
        id: `b_${out.length}`,
        kind: 'progress',
        title: '',
        body: '',
        tone: progress.color,
        progress: progress
      });
      continue;
    }

    if (['vtable', 'vsimpletable', 'table'].includes(lower)) {
      const tbl = extractTableBlock(node, `b_${out.length}`, serverUrl);
      if (tbl) {
        out.push(tbl);
        continue;
      }
    }

    if (comp === 'VRow') {
      const statGrid = tryExtractStatGridFromRow(node, `b_${out.length}`);
      if (statGrid) {
        out.push(statGrid);
        continue;
      }
    }

    if (['vimg', 'img', 'vcarouselitem', 'vcarousel', 'vbtn', 'a'].includes(lower)) {
      const images = collectPluginDataImages(node, serverUrl, undefined, centered);
      if (images.length > 0) {
        out.push({
          id: `b_${out.length}`,
          kind: lower === 'vcarousel' ? 'carousel' : 'image',
          title: '',
          body: ['vbtn', 'a'].includes(lower) ? collectPlainText(node) : '',
          tone: 'default',
          images: images
        });
        continue;
      }
    }

    if (comp === 'VCard') {
      // 如果 VCard 内不含嵌套表格，则聚合为结构化原生卡片
      const rawCardJson = JSON.stringify(node);
      if (!/"(?:v-?table|table|vsimpletable)"/i.test(rawCardJson)) {
        const cardBlk = extractCardSummary(node, serverUrl, `b_${out.length}`);
        if (cardBlk) {
          out.push(cardBlk);
          continue;
        }
      }
    }

    if (comp === 'VAlert') {
      const body = text || readStr(props, 'text') || collectPlainText(node);
      const progressGroups = collectProgressGroups(content, `b_${out.length}_progress`);
      const title = readStr(props, 'title');
      if (body.length > 0 || title.length > 0 || progressGroups.length > 0) {
        out.push({
          id: `b_${out.length}`,
          kind: 'alert',
          title: title,
          body: body,
          tone: readStr(props, 'type', 'info'),
          progressGroups: progressGroups,
          images: collectPluginDataImages(node, serverUrl)
        });
        continue;
      }
    } else if (comp === 'VChip' || comp === 'VCardTitle' || comp === 'VCardSubtitle' || comp === 'VCardText'
      || lower === 'span' || lower === 'p' || lower === 'div'
      || lower === 'h1' || lower === 'h2' || lower === 'h3' || lower === 'h4') {
      const trimmed = text.trim();
      if (trimmed.length > 0 && !trimmed.startsWith('.') && !trimmed.includes('{display:') && !trimmed.includes('!important')) {
        out.push({
          id: `b_${out.length}`,
          kind: comp === 'VChip' ? 'chip' : ((comp === 'VCardTitle' || lower.startsWith('h')) ? 'heading' : 'text'),
          title: (comp === 'VCardTitle' || lower.startsWith('h')) ? trimmed : '',
          body: trimmed,
          tone: readStr(props, 'color', 'default')
        });
      }
    }

    if (content.length > 0) {
      extractDataBlocks(content, out, serverUrl, centered);
    }
  }
}

/** 解析已声明原生模式的仪表盘节点，避免渲染过深或过大的卡片。 */
export function pluginDashboardBlocks(nodes: Object[], serverUrl: string): PluginDataBlock[] {
  let level: Object[][] = [nodes];
  let count = 0;
  for (let depth = 0; level.length > 0; depth++) {
    if (depth > 20) { return []; }
    const next: Object[][] = [];
    for (const branch of level) {
      count += branch.length;
      if (count > 1200) { return []; }
      for (const value of branch) {
        const node = asObj(value);
        if (!node) { continue; }
        const children = pluginDataChildren(node);
        if (children.length > 0) { next.push(children); }
      }
    }
    level = next;
  }

  const parsed: PluginDataBlock[] = [];
  extractDataBlocks(nodes, parsed, serverUrl);
  return parsed;
}

/** 转义受控桥接脚本中的单引号字符串。 */
function jsEscape(raw: string): string {
  return raw
    .replace(/\\/g, '\\\\')
    .replace(/'/g, "\\'")
    .replace(/\r/g, '')
    .replace(/\n/g, '\\n');
}

/**
 * 鸿蒙原生 Vuetify 插件数据页渲染器（消费 `/api/v1/plugin/page/{id}`）：
 * 支持结构化 KPI 指标网格、表格、图片、聚合卡片与告警块；若为 Vue 联邦插件则无缝切入隔离容器。
 */
@Component
export struct NativePluginDataPageView {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @Prop pluginId: string = '';
  @Prop documentJson: string = '{}';
  @Prop serverUrl: string = '';
  @Prop authToken: string = '';
  @Prop userName: string = 'admin';
  @Prop userAvatar: string = '';
  @Prop isSuperuser: boolean = true;
  @Prop pluginHasPage: boolean = true;
  chromeController: HarmonyVueChromeController | null = null;
  onChromeTitleChange: (title: string) => void = () => {};
  onChromeActionsChange: (actions: VueChromeAction[]) => void = () => {};
  onRequestDismiss: () => void = () => {};
  onLegacyFallbackChange: (legacy: boolean) => void = () => {};
  @State private renderMode: string = 'vuetify';
  @State private blocks: PluginDataBlock[] = [];
  @State private styledNodes: StyledPluginNode[] = [];

  /** 解析插件展示文档，内嵌 `<style>` 页面走原生样式树渲染，其余保留结构化数据块。 */
  aboutToAppear(): void {
    const unwrapped = unwrapV3Envelope(this.documentJson);
    const mode = readStr(unwrapped, 'render_mode', 'vuetify').toLowerCase();
    this.renderMode = mode;
    if (mode !== 'vue' && unwrapped) {
      const pageNodes = asList(unwrapped['page']);
      if (hasEmbeddedPluginStyles(pageNodes)) {
        const contentWidth = Math.max(200, Math.min(828, this.windowWidthVp - 32));
        this.styledNodes = compileStyledPluginTree(pageNodes, this.serverUrl, contentWidth, this.accentHex, this.isDark);
      }
      if (this.styledNodes.length === 0) {
        const parsed: PluginDataBlock[] = [];
        extractDataBlocks(pageNodes, parsed, this.serverUrl);
        this.blocks = parsed;
      }
    }
  }

  /** 构建原生插件数据页，或在页面使用 Vue 联邦模式时显示隔离容器。 */
  build() {
    if (this.renderMode === 'vue' || (this.styledNodes.length === 0 && this.blocks.length === 0)) {
      IsolatedVuePluginWebView({
        pluginId: this.pluginId,
        serverUrl: this.serverUrl,
        authToken: this.authToken,
        userName: this.userName,
        userAvatar: this.userAvatar,
        isSuperuser: this.isSuperuser,
        switchesToConfig: false,
        chromeController: this.chromeController,
        onChromeTitleChange: this.onChromeTitleChange,
        onChromeActionsChange: this.onChromeActionsChange,
        onRequestDismiss: this.onRequestDismiss,
        onLegacyFallbackChange: this.onLegacyFallbackChange
      })
    } else if (this.styledNodes.length > 0) {
      Scroll() {
        Column() {
          NativePluginStyledPageView({ nodes: this.styledNodes })
            .constraintSize({ maxWidth: 860 })
            .padding({ left: 16, right: 16, top: 8, bottom: 28 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
    } else {
      Scroll() {
        Column() {
          NativePluginDataBlocksView({ blocks: this.blocks })
            .constraintSize({ maxWidth: 860 })
            .padding({ left: 16, right: 16, top: 8, bottom: 28 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
    }
  }
}

/** 与插件数据页共用的原生展示组件，适配仪表盘外层滚动。 */
@Component
export struct NativePluginDataBlocksView {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @Prop blocks: PluginDataBlock[] = [];

  /** 将告警和进度条语义颜色映射为 Harmony 原生颜色。 */
  private alertTint(tone: string): string {
    const t = tone.toLowerCase();
    if (t.startsWith('#')) { return t; }
    if (t === 'error' || t === 'danger') { return '#E84855'; }
    if (t === 'warning' || t === 'warn') { return '#F29B38'; }
    if (t === 'success') { return '#34C759'; }
    return this.accentHex;
  }

  /** 返回站点统计网格随窗口宽度变化的列模板。 */
  private statColumnsTemplate(): string {
    if (this.windowWidthVp >= 840) { return '1fr 1fr 1fr 1fr'; }
    if (this.windowWidthVp >= 560) { return '1fr 1fr 1fr'; }
    return '1fr 1fr';
  }

  /** 所有图片分支共用正式加载器，并遵守节点尺寸、圆角、裁剪与居中意图。 */
  @Builder
  private pluginImage(img: PluginDataImage) {
    Row() {
      MpRemoteImage({
        src: img.src,
        imgWidth: img.width ?? '100%',
        imgHeight: img.height,
        imgRadius: img.radius,
        fit: img.cover ? ImageFit.Cover : ImageFit.Contain,
        placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
      })
        .accessibilityText(img.alt)
    }
    .width('100%')
    .justifyContent(img.centered ? FlexAlign.Center : FlexAlign.Start)
  }

  /** 表格每列统一尺寸，表头和所有数据行使用同一份规划结果。 */
  private tableColumnWidth(block: PluginDataBlock, index: number): number {
    return block.columnWidths && index < block.columnWidths.length ? block.columnWidths[index] : 108;
  }

  /** 返回当前单元格保留的图片，缺失或纯文字单元格为空列表。 */
  private tableImages(block: PluginDataBlock, row: number, column: number): PluginDataImage[] {
    if (row < 0) { return block.headerImages ? block.headerImages[column] ?? [] : []; }
    if (!block.cellImages || row >= block.cellImages.length) { return []; }
    return block.cellImages[row][column] ?? [];
  }

  /** 轮播容器包含最高的一项，避免指示器压到图片。 */
  private carouselHeight(images: PluginDataImage[]): number {
    return images.reduce((height: number, img: PluginDataImage): number => Math.max(height, img.height), 0) + 24;
  }

  /** 绘制按样式分组的单条或叠放线性进度条。 */
  @Builder
  private progressGroupView(group: PluginProgressGroup) {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach(group.bars, (bar: PluginProgressSpec, index: number) => {
        Progress({ value: bar.value, total: 100, type: ProgressType.Linear })
          .style({ strokeWidth: bar.height, strokeRadius: bar.rounded ? bar.height / 2 : 0 })
          .color(this.alertTint(bar.color))
          .backgroundColor(bar.backgroundOpacity === 0
            ? Color.Transparent
            : colorWithOpacity(HarmonyThemeColors.chipFill(this.isDark), bar.backgroundOpacity))
          .height(bar.height)
          .borderRadius(bar.rounded ? bar.height / 2 : 0)
          .width('100%')
      }, (bar: PluginProgressSpec, index: number) => `${group.id}_${index}_${bar.value}`)
    }
    .width('100%')
    .height(group.height)
    .clip(true)
    .borderRadius(group.radius)
  }

  /** 为图表与数值明细复用同一套可辨识颜色。 */
  private chartColor(index: number): string {
    const colors = ['#8A5CE6', '#DB6194', '#3DB88F', '#4799F0', '#E69E38', '#AD7AEB', '#549C9F', '#617BD4'];
    return colors[index % colors.length];
  }

  /** 计算右侧数值显示对应的占比，避免全零和极大值产生非法尺寸。 */
  private chartWidth(value: number, points: PluginChartPoint[]): string {
    const maximum = points.reduce((size: number, point: PluginChartPoint) => Math.max(size, Math.abs(point.value)), 0);
    return `${maximum > 0 ? Math.abs(value) / maximum * 100 : 0}%`;
  }

  /** 系统环形图最多接收九段，最后一段汇总明细中的其余正数。 */
  private circleValues(points: PluginChartPoint[]): number[] {
    const maximum = points.reduce((size: number, point: PluginChartPoint) => Math.max(size, point.value), 0);
    if (maximum <= 0) { return []; }
    const values = points.slice(0, 8).map((point: PluginChartPoint) => Math.max(point.value, 0) / maximum);
    if (points.length > 8) {
      values.push(points.slice(8).reduce((sum: number, point: PluginChartPoint) => sum + Math.max(point.value, 0) / maximum, 0));
    }
    return values;
  }

  /** 图表以 ArkUI 绘制，同时给出准确的读屏标签与数值。 */
  @Builder
  private chartView(block: PluginDataBlock, chart: PluginChartData) {
    CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
      Column({ space: 8 }) {
        if (block.title.length > 0) {
          Text(block.title).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
        }
        if (chart.points.length === 0) {
          Text(block.body || harmonyText(this.locale, this.getUIContext(), '暂无图表数据'))
            .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
        } else {
          if ((chart.type === 'donut' || chart.type === 'pie') && this.circleValues(chart.points).length > 0) {
            DataPanel({ values: this.circleValues(chart.points), max: 0, type: DataPanelType.Circle })
              .valueColors([this.chartColor(0), this.chartColor(1), this.chartColor(2), this.chartColor(3),
                this.chartColor(4), this.chartColor(5), this.chartColor(6), this.chartColor(7), '#8290A6'])
              .strokeWidth(12)
              .width(110)
              .height(110)
              .accessibilityLevel('no')
          }
          ForEach(chart.points, (point: PluginChartPoint, index: number) => {
            Column({ space: 4 }) {
              Row({ space: 8 }) {
                Circle({ width: 8, height: 8 })
                  .fill(index >= 8 && (chart.type === 'donut' || chart.type === 'pie') ? '#8290A6' : this.chartColor(index))
                Text(point.label).fontSize(13).fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                Text(String(point.value)).fontSize(13).fontColor(mpPrimaryText(this.isDark))
              }.width('100%')
              if (chart.type !== 'donut' && chart.type !== 'pie') {
                Stack({ alignContent: Alignment.Start }) {
                  Row().width('100%').height(5).borderRadius(2.5).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  Row().width(this.chartWidth(point.value, chart.points)).height(5).borderRadius(2.5)
                    .backgroundColor(this.chartColor(index))
                }.width('100%')
              }
            }.width('100%')
          }, (point: PluginChartPoint, index: number) => `${index}-${point.label}-${point.value}`)
        }
      }.width('100%')
    }
  }

  /** 直接渲染块内容，滚动和外框由调用页面提供。 */
  build() {
    Column({ space: 10 }) {
      ForEach(this.blocks, (blk: PluginDataBlock) => {
        if (blk.kind === 'chart' && blk.chart) {
          this.chartView(blk, blk.chart)
        } else if (blk.kind === 'stat_grid' && blk.stats && blk.stats.length > 0) {
          Grid() {
            ForEach(blk.stats, (st: PluginStatCell, sIdx: number) => {
              GridItem() {
                CinematicPanel({ panelPadding: 13, cornerRadius: 16 }) {
                  Column({ space: 4 }) {
                    Text(st.label)
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    Text(st.value)
                      .fontSize(18)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    if (st.sub.length > 0) {
                      Text(st.sub)
                        .fontSize(10)
                        .fontColor(this.accentHex)
                        .maxLines(1)
                        .width('100%')
                    }
                    if (st.progressGroups) {
                      ForEach(st.progressGroups, (group: PluginProgressGroup) => {
                        this.progressGroupView(group)
                      }, (group: PluginProgressGroup) => group.id)
                    }
                  }.alignItems(HorizontalAlign.Start).width('100%')
                }
              }
            }, (st: PluginStatCell, sIdx: number) => `${blk.id}_st_${sIdx}_${st.label}`)
          }
          .columnsTemplate(this.statColumnsTemplate())
          .columnsGap(10)
          .rowsGap(10)
          .width('100%')
        } else if (blk.kind === 'progress' && blk.progress) {
          this.progressGroupView({
            id: blk.id,
            height: blk.progress.height,
            radius: blk.progress.rounded ? blk.progress.height / 2 : 0,
            bars: [blk.progress]
          })
        } else if (blk.kind === 'progress_group' && blk.progressGroup) {
          this.progressGroupView(blk.progressGroup)
        } else if (blk.kind === 'table') {
          CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
            Scroll() {
              Column({ space: 6 }) {
                if (blk.headers && blk.headers.length > 0) {
                  Row({ space: 8 }) {
                    ForEach(blk.headers, (hd: string, hIdx: number) => {
                      Column({ space: 4 }) {
                        ForEach(this.tableImages(blk, -1, hIdx), (img: PluginDataImage) => {
                          this.pluginImage(img)
                        }, (img: PluginDataImage) => `${img.src}_${img.alt}`)
                        Text(hd)
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }.width(this.tableColumnWidth(blk, hIdx)).alignItems(HorizontalAlign.Start)
                    }, (hd: string, hIdx: number) => `${blk.id}_th_${hIdx}_${hd}`)
                  }
                  .padding({ top: 4, bottom: 6 })
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                }
                if (blk.rows) {
                  ForEach(blk.rows.slice(0, 40), (r: string[], rIdx: number) => {
                    Row({ space: 8 }) {
                      ForEach(r, (cell: string, cIdx: number) => {
                        Column({ space: 4 }) {
                          ForEach(this.tableImages(blk, rIdx, cIdx), (img: PluginDataImage) => {
                            this.pluginImage(img)
                          }, (img: PluginDataImage) => `${img.src}_${img.alt}`)
                          Text(cell)
                          .fontSize(12)
                          .fontColor(mpPrimaryText(this.isDark))
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        }.width(this.tableColumnWidth(blk, cIdx)).alignItems(HorizontalAlign.Start)
                      }, (_cell: string, cIdx: number) => `${blk.id}_td_${rIdx}_${cIdx}`)
                    }
                    .padding({ top: 5, bottom: 5 })
                    .borderRadius(8)
                    .backgroundColor(rIdx % 2 === 1 ? (this.isDark ? '#0DFFFFFF' : '#08000000') : Color.Transparent)
                  }, (_r: string[], rIdx: number) => `${blk.id}_tr_${rIdx}`)
                }
              }.alignItems(HorizontalAlign.Start)
            }
            .scrollable(ScrollDirection.Horizontal)
            .align(Alignment.Start)
            .scrollBar(BarState.Off)
            .width('100%')
          }
        } else if (blk.kind === 'carousel' && blk.images) {
          Swiper() {
            ForEach(blk.images, (img: PluginDataImage) => {
              this.pluginImage(img)
            }, (img: PluginDataImage, index: number) => `${blk.id}_${index}`)
          }.width('100%').height(this.carouselHeight(blk.images)).loop(false).indicator(true)
        } else if (blk.kind === 'image' && blk.images) {
          Column({ space: 6 }) {
            ForEach(blk.images, (img: PluginDataImage) => {
              this.pluginImage(img)
            }, (img: PluginDataImage, index: number) => `${blk.id}_${index}`)
            if (blk.body.length > 0) {
              Text(blk.body).fontSize(13).fontColor(mpPrimaryText(this.isDark))
            }
          }.width('100%')
        } else if (blk.kind === 'card') {
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 6 }) {
              if (blk.images) {
                ForEach(blk.images, (img: PluginDataImage) => {
                  this.pluginImage(img)
                }, (img: PluginDataImage, index: number) => `${blk.id}_${index}`)
              }
              if (blk.title.length > 0) {
                Text(blk.title)
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
              }
              if (blk.subtitle && blk.subtitle.length > 0) {
                Text(blk.subtitle)
                  .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
              }
              if (blk.chips && blk.chips.length > 0) {
                Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                  ForEach(blk.chips, (ch: string, cIdx: number) => {
                    NativeAdaptiveBadge({ text: ch, tintHex: this.accentHex })
                  }, (ch: string, cIdx: number) => `${blk.id}_ch_${cIdx}_${ch}`)
                }.width('100%')
              }
              if (blk.body.length > 0) {
                Text(blk.body)
                  .fontSize(13).fontColor(mpSecondaryText(this.isDark)).lineHeight(20).width('100%')
              }
              if (blk.progressGroups) {
                ForEach(blk.progressGroups, (group: PluginProgressGroup) => {
                  this.progressGroupView(group)
                }, (group: PluginProgressGroup) => group.id)
              }
            }.alignItems(HorizontalAlign.Start).width('100%')
          }
        } else if (blk.kind === 'alert') {
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 4 }) {
              if (blk.images) {
                ForEach(blk.images, (img: PluginDataImage) => {
                  this.pluginImage(img)
                }, (img: PluginDataImage, index: number) => `${blk.id}_${index}`)
              }
              if (blk.title.length > 0) {
                Text(blk.title).fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.alertTint(blk.tone))
              }
              if (blk.body.length > 0) {
                Text(blk.body).fontSize(13).fontColor(mpPrimaryText(this.isDark)).lineHeight(20)
              }
              if (blk.progressGroups) {
                ForEach(blk.progressGroups, (group: PluginProgressGroup) => {
                  this.progressGroupView(group)
                }, (group: PluginProgressGroup) => group.id)
              }
            }.alignItems(HorizontalAlign.Start).width('100%')
          }
        } else if (blk.kind === 'heading') {
          Text(blk.body)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .width('100%')
            .margin({ top: 4 })
        } else if (blk.kind === 'chip') {
          NativeAdaptiveBadge({ text: blk.body, tintHex: this.accentHex })
        } else {
          CinematicPanel({ panelPadding: 13, cornerRadius: 14 }) {
            Text(blk.body).fontSize(13).fontColor(mpSecondaryText(this.isDark)).lineHeight(20).width('100%')
          }
        }
      }, (blk: PluginDataBlock) => blk.id)
    }.width('100%')
  }
}

/**
 * 鸿蒙受控隔离 Vue 模块联邦 ArkWeb 容器（1:1 实现 `moviepilot.chrome` v1 + `sheets.v1` + `confirmations.v1`）：
 * - 免二次点击直接进入，免登录自动注入 Pinia `auth`/`user`/`theme`/`MP_LOCALE`；
 * - 使用系统级 `UIContext.showAlertDialog` 响应 `confirmations.v1` 确认对话，零自定义 `Stack` 遮罩；
 * - 严格使用 `RustCoreBridge.serverAddressContains` 锁定同源导航并在销毁时清空 Cookie。
 */
@Component
export struct IsolatedVuePluginWebView {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) @Watch('onHostWindowResize') windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) @Watch('onHostWindowResize') windowHeightVp: number = 892;
  @Prop pluginId: string = '';
  @Prop serverUrl: string = '';
  @Prop authToken: string = '';
  @Prop userName: string = 'admin';
  @Prop userAvatar: string = '';
  @Prop isSuperuser: boolean = true;
  @Prop switchesToConfig: boolean = false;
  chromeController: HarmonyVueChromeController | null = null;
  onChromeTitleChange: (title: string) => void = () => {};
  onChromeActionsChange: (actions: VueChromeAction[]) => void = () => {};
  onRequestDismiss: () => void = () => {};
  onLegacyFallbackChange: (legacy: boolean) => void = () => {};

  @State private isReady: boolean = false;
  @State private fallbackToLegacy: boolean = false;
  private activeConfirmationId: string = '';
  private uploadCapabilities: HarmonyPluginNativeCapabilities | null = null;
  private webController: webview.WebviewController = new webview.WebviewController();
  private phase: string = 'idle'; // idle | configured | preparing | active | released
  private sessionId: string = '';
  private routeRevision: number = 0;
  private stateRevision: number = 0;
  private layoutRevision: number = 0;
  private webWidthVp: number = 0;
  private webHeightVp: number = 0;
  private seq: number = 0;
  private currentSheetId: string = '';
  private currentSheetCanDismiss: boolean = false;
  private attachedSheetId: string = '';
  private hasPresentedSheet: boolean = false;
  private closeRequested: boolean = false;
  private configSwitchDone: boolean = false;
  private configSwitchAttempts: number = 0;
  private latestSnapshot: Record<string, Object> | null = null;
  private fallbackTimer: number = -1;
  private dismissTimer: number = -1;
  private proxyObj: HarmonyChromeBridgeProxy = new HarmonyChromeBridgeProxy((raw: string) => {
    this.handleChromeMessage(raw);
  });

  /** 返回当前实例地址，保留部署子路径。 */
  private allowedOrigin(): string {
    return this.serverUrl.replace(/\/+$/, '');
  }

  /** 构造当前插件的隔离页面入口。 */
  private targetUrl(): string {
    return `${this.allowedOrigin()}/#/plugins?id=${encodeURIComponent(this.pluginId)}&tab=installed`;
  }

  /** 绑定原生标题栏动作并设置遗留容器启动回退。 */
  aboutToAppear(): void {
    this.uploadCapabilities = new HarmonyPluginNativeCapabilities(
      (): common.UIAbilityContext | null => this.getUIContext().getHostContext() as common.UIAbilityContext,
      (): string => this.serverUrl, (): string => this.authToken,
      (): void => {}, (): void => {}, (): void => {});

    if (this.chromeController) {
      this.chromeController.invokeActionHandler = (actionId: string) => {
        this.invokeSheetAction(actionId);
      };
      this.chromeController.requestCloseHandler = () => {
        return this.requestCloseCurrentSheet();
      };
    }
    this.fallbackTimer = setTimeout(() => {
      if (!this.isReady) {
        this.releaseToWebContent();
      }
    }, 10000);
  }

  /** 释放回退计时器与标题栏桥接句柄。 */
  aboutToDisappear(): void {
    this.uploadCapabilities?.cleanup();
    this.uploadCapabilities = null;
    if (this.fallbackTimer !== -1) {
      clearTimeout(this.fallbackTimer);
      this.fallbackTimer = -1;
    }
    if (this.dismissTimer !== -1) {
      clearTimeout(this.dismissTimer);
      this.dismissTimer = -1;
    }
    if (this.chromeController) {
      this.chromeController.invokeActionHandler = null;
      this.chromeController.requestCloseHandler = null;
    }
    try {
      webview.WebCookieManager.clearAllCookiesSync();
    } catch {
      // 清理受控隔离宿主残留 Cookie
    }
  }

  private buildDocumentStartScript(): string {
    const themeName = this.isDark ? 'dark' : 'light';
    const repo = MoviePilotRepository.shared();
    const permState = repo.currentPermissionState();
    const isSu = repo.currentIsSuperuser() || this.isSuperuser;
    const realUserId = repo.currentUserId();
    const realLevel = repo.currentUserLevel();
    const realLocale = this.locale || 'zh-CN';
    const permsPayload: Record<string, Object> = {};
    permsPayload['discovery'] = isSu || harmonyPermissionAllows(permState, { category: 'discovery' });
    permsPayload['search'] = isSu || harmonyPermissionAllows(permState, { category: 'search' });
    permsPayload['subscribe'] = isSu || harmonyPermissionAllows(permState, { category: 'subscribe' });
    permsPayload['manage'] = isSu || harmonyPermissionAllows(permState, { category: 'manage' });
    permsPayload['library'] = isSu || harmonyPermissionAllows(permState, { category: 'library' });
    permsPayload['agent'] = isSu || harmonyPermissionAllows(permState, { category: 'agent' });
    permsPayload['admin'] = isSu;
    permsPayload['features'] = {} as Record<string, Object>;
    const userPayload: Record<string, Object> = {};
    userPayload['superUser'] = isSu;
    userPayload['userID'] = realUserId;
    userPayload['userName'] = this.userName || repo.currentUserName();
    userPayload['avatar'] = this.userAvatar;
    userPayload['level'] = realLevel;
    userPayload['permissions'] = permsPayload;
    const authJson = `{"token":"${jsEscape(this.authToken)}","remember":true,"originalPath":null}`;
    const userJson = JSON.stringify(userPayload);
    const customizerJson = `{"theme":"${themeName}","primaryColor":"${jsEscape(this.accentHex)}"}`;
    return `(function(){
if(window.top!==window)return;
try{
  var needsReload=!window.localStorage.getItem('auth');
  window.localStorage.setItem('auth','${jsEscape(authJson)}');
  window.localStorage.setItem('user','${jsEscape(userJson)}');
  window.localStorage.setItem('MP_LOCALE','${jsEscape(realLocale)}');
  window.localStorage.setItem('theme','${themeName}');
  window.localStorage.setItem('materio-initial-resolved-theme','${themeName}');
  window.localStorage.setItem('materio-initial-loader-color','${jsEscape(this.accentHex)}');
  window.localStorage.setItem('moviepilot-theme-customizer','${jsEscape(customizerJson)}');
  if(needsReload&&!window.__mpNativeReloaded){
    window.__mpNativeReloaded=true;
    window.location.reload();
    return;
  }
}catch(e){}
function applyStyle(){
  try{
    if(document.getElementById('mp-native-vue-plugin-style'))return;
    var s=document.createElement('style');
    s.id='mp-native-vue-plugin-style';
    s.textContent=[
      '.layout-navbar,.layout-vertical-nav,.layout-overlay,.layout-footer,.footer-content-container,',
      '.mobile-dock,.v-bottom-navigation,.app-customizer-toggler,.agent-pet-container,',
      '.agent-pet-stage-layer,.agent-assistant-fab,.floating-agent-btn,',
      '[data-native-page-title],[data-native-page-heading],[data-native-page-actions]{display:none!important;}',
      'html,body,#app,.v-application,.v-application__wrap{background:transparent!important;background-image:none!important;}',
      'html[data-native-chrome="active"][data-native-sheet] [data-native-sheet-current]>.v-overlay__content>*,',
      'html[data-native-chrome="active"][data-native-sheet] [data-native-sheet-current]>.v-overlay__content>.v-card,',
      'html[data-native-chrome="active"][data-native-sheet] [data-native-sheet-current] [class*="dialog-card"],',
      'html[data-native-chrome="active"][data-native-sheet] [data-native-sheet-current] [class*="plugin-config"],',
      'html[data-native-chrome="active"][data-native-sheet] [data-native-sheet-current] [class*="plugin-page"]{',
      'background:transparent!important;background-color:transparent!important;background-image:none!important;',
      'backdrop-filter:none!important;-webkit-backdrop-filter:none!important;',
      'border:0!important;border-radius:0!important;box-shadow:none!important;}',
      'html[data-native-chrome="active"][data-native-sheet] [data-native-sheet-current]>.v-overlay__content>*::before,',
      'html[data-native-chrome="active"][data-native-sheet] [data-native-sheet-current]>.v-overlay__content>*::after{display:none!important;}'
    ].join('\\n');
    (document.head||document.documentElement).appendChild(s);
  }catch(e){}
}
applyStyle();
document.addEventListener('DOMContentLoaded',applyStyle,{once:true});
if(!window.MoviePilotNative&&window.__mpHarmonyChromeHost){
  Object.defineProperty(window,'MoviePilotNative',{
    value:Object.freeze({
      transportVersion:1,
      sheetsVersion:1,
      confirmationsVersion:1,
      postMessage:function(msg){try{window.__mpHarmonyChromeHost.postMessage(JSON.stringify(msg));}catch(e){}},
      authenticationRequired:function(){try{window.__mpHarmonyChromeHost.postMessage(JSON.stringify({kind:'authentication.required'}));}catch(e){}}
    }),
    configurable:false,
    writable:false
  });
  function extractMdi(el){
    var ic=el.querySelector('[class*="mdi-"]')||(el.className&&String(el.className).indexOf('mdi-')>=0?el:null);
    if(ic){var m=String(ic.className||'').match(/mdi-[a-z0-9-]+/i);if(m)return m[0].toLowerCase();}
    var vi=el.querySelector('.v-icon');
    if(vi){var t=(vi.textContent||'').trim().toLowerCase();if(t.indexOf('mdi-')===0)return t;}
    return '';
  }
  function isCloseLike(btn,icon,rawText,aria){
    var cls=String(btn.className||'').toLowerCase();
    return btn.classList.contains('v-dialog-close-btn')||cls.indexOf('close')>=0
      ||icon==='mdi-close'||icon==='mdi-close-circle'||icon==='mdi-close-circle-outline'
      ||rawText==='关闭'||rawText==='Close'||rawText==='×'||rawText==='✕'
      ||aria==='关闭'||aria==='Close';
  }
  function normalizeHeaders(){
    var dialogs=document.querySelectorAll('.v-overlay--active.v-dialog');
    for(var d=0;d<dialogs.length;d++){
      var root=dialogs[d];
      var header=root.querySelector('[data-native-dialog-header]')
        ||root.querySelector(':scope > .v-overlay__content > .v-card > .v-card-item, :scope > .v-overlay__content > .v-card > .v-toolbar, :scope > .v-overlay__content > .v-card > .v-card-title')
        ||root.querySelector('.v-card-item, .v-toolbar');
      if(!header||header.closest('[data-native-dialog-content]'))continue;
      if(!header.hasAttribute('data-native-dialog-header')&&!header.matches('.v-card-item,.v-toolbar,.v-card-title')){
        header.setAttribute('data-native-dialog-header','');
      }
      if(!root.querySelector('[data-native-dialog-title]')){
        var hd=header.querySelector('.v-card-title,.v-toolbar-title,h1,h2,h3,[class*="title"]');
        if(hd&&!hd.querySelector('button'))hd.setAttribute('data-native-dialog-title','');
      }
      var hasClose=Boolean(root.querySelector('[data-native-dialog-close]'));
      var btns=header.querySelectorAll('button');
      for(var i=0;i<btns.length;i++){
        var btn=btns[i];
        if(btn.getClientRects().length===0)continue;
        if(btn.hasAttribute('data-native-dialog-close'))continue;
        var icon=extractMdi(btn);
        var txt=(btn.textContent||'').replace(/mdi-[a-z0-9-]+/gi,'').trim();
        var aria=(btn.getAttribute('aria-label')||'').trim();
        if(isCloseLike(btn,icon,txt,aria)){
          if(!hasClose){btn.setAttribute('data-native-dialog-close','');hasClose=true;}
          else{btn.setAttribute('aria-hidden','true');}
          continue;
        }
        if(icon&&!btn.hasAttribute('data-native-sheet-action')&&!header.hasAttribute('data-native-sheet-actions')){
          btn.setAttribute('data-native-sheet-action',icon);
        }
      }
    }
  }
  function bootObserver(){
    if(!document.body)return;
    normalizeHeaders();
    new MutationObserver(function(){normalizeHeaders();}).observe(document.body,{childList:true,subtree:true});
  }
  if(document.body)bootObserver();else document.addEventListener('DOMContentLoaded',bootObserver,{once:true});
  window.__mpNativeSwitchToConfig=function(){
    var dialogs=Array.prototype.slice.call(document.querySelectorAll('.v-overlay--active.v-dialog'));
    if(!dialogs.length)return false;
    var btns=dialogs[dialogs.length-1].querySelectorAll('button,.v-btn');
    for(var i=0;i<btns.length;i++){
      var b=btns[i];var ic=extractMdi(b);
      var tx=(b.textContent||'').replace(/mdi-[a-z0-9-]+/gi,'').trim();
      var lb=(b.getAttribute('aria-label')||'').trim();
      if(ic==='mdi-cog'||ic==='mdi-cog-outline'||ic==='mdi-tune'||tx==='设置'||tx==='配置'||tx.indexOf('前往配置')>=0||lb==='设置'||lb==='Settings'){
        b.click();return true;
      }
    }
    return false;
  };
}
})();`;
  }

  private sendChromeEnvelope(msgType: string, payloadJson: string, sessionOverride: string = ''): void {
    this.seq += 1;
    const reqId = `harmony-msg-${this.seq}`;
    const activeSession = sessionOverride.length > 0 ? sessionOverride : this.sessionId;
    const sessionPart = activeSession.length > 0
      ? `,"sessionId":"${activeSession}","routeRevision":${this.routeRevision},"stateRevision":${this.stateRevision}`
      : '';
    const envelope = `{"protocol":"moviepilot.chrome","major":1,"type":"${msgType}","requestId":"${reqId}","payload":${payloadJson}${sessionPart}}`;
    try {
      this.webController.runJavaScript(`window.dispatchEvent(new CustomEvent('moviepilot:native-message',{detail:${envelope}}));`);
    } catch {
      // ignore if webview not yet attached
    }
  }

  private effectiveWebWidthVp(): number {
    return Math.max(240, Math.round(this.webWidthVp > 0 ? this.webWidthVp : this.windowWidthVp));
  }

  private effectiveWebHeightVp(): number {
    return Math.max(180, Math.round(this.webHeightVp > 0 ? this.webHeightVp : this.windowHeightVp));
  }

  onHostWindowResize(): void {
    if (this.phase === 'active' && this.webWidthVp <= 0) {
      this.sendChromeEnvelope('host.layout', this.layoutPayloadJson());
    }
  }

  private layoutPayloadJson(): string {
    this.layoutRevision += 1;
    const zero = '{"top":0,"left":0,"bottom":0,"right":0}';
    const w = this.effectiveWebWidthVp();
    const h = this.effectiveWebHeightVp();
    return `{"layoutRevision":${this.layoutRevision},"viewportPoints":{"width":${w},"height":${h}},"contentInsets":${zero},"systemSafeArea":${zero},"chromeOcclusion":${zero},"keyboardOcclusion":0,"consumedByNativeFrame":true}`;
  }

  private handleChromeMessage(rawJson: string): void {
    let body: Record<string, Object> | null = null;
    try {
      body = asObj(JSON.parse(rawJson) as Object);
    } catch {
      return;
    }
    if (!body) { return; }
    if (readStr(body, 'kind') === 'authentication.required') {
      this.reveal();
      return;
    }
    if (readStr(body, 'protocol') !== 'moviepilot.chrome') { return; }
    const msgType = readStr(body, 'type');
    const payload = asObj(body['payload']) ?? {};
    if (msgType !== 'web.ready' && readStr(body, 'sessionId') !== this.sessionId) { return; }
    const rr = Number(body['routeRevision']);
    if (Number.isFinite(rr) && rr >= 0) { this.routeRevision = rr; }
    const sr = Number(body['stateRevision']);
    if (Number.isFinite(sr) && sr >= 0) { this.stateRevision = sr; }

    if (msgType === 'web.ready') {
      const id = `harmony-${Date.now()}-${this.seq + 1}`;
      this.sessionId = id;
      this.phase = 'configured';
      this.currentSheetId = '';
      this.attachedSheetId = '';
      this.sendChromeEnvelope('host.configure',
        `{"sessionId":"${id}","major":1,"capabilities":["actions.v1","layout.v1","menu.v1","navigation.v1"]}`);
    } else if (msgType === 'navigation.state') {
      this.latestSnapshot = payload;
      if (this.phase === 'configured') {
        this.phase = 'preparing';
        this.sendChromeEnvelope('chrome.prepare', this.layoutPayloadJson());
      } else if (this.phase === 'active') {
        this.applySnapshot(payload);
      }
    } else if (msgType === 'chrome.accepted') {
      if (this.phase !== 'preparing') { return; }
      this.phase = 'active';
      if (this.latestSnapshot) {
        this.applySnapshot(this.latestSnapshot);
      }
    } else if (msgType === 'session.state') {
      if (this.phase !== 'active' || this.sessionId.length === 0) { return; }
      const prev = this.sessionId;
      const next = `harmony-${Date.now()}-${this.seq + 1}`;
      this.sendChromeEnvelope('host.rekey', `{"sessionId":"${next}"}`, prev);
      this.sessionId = next;
    } else if (msgType === 'chrome.failed') {
      this.releaseToWebContent();
    }
  }

  private presentSystemConfirmation(conf: VueChromeConfirmation): void {
    if (this.activeConfirmationId === conf.id) { return; }
    this.activeConfirmationId = conf.id;
    this.getUIContext().showAlertDialog({
      title: conf.title,
      message: conf.message.length > 0 ? conf.message : '请确认是否继续此操作？',
      autoCancel: true,
      primaryButton: {
        value: conf.cancelText,
        action: () => {
          this.respondConfirmation(conf.id, false);
        }
      },
      secondaryButton: {
        value: conf.confirmText,
        fontColor: conf.destructive ? '#FF5C6C' : this.accentHex,
        action: () => {
          this.respondConfirmation(conf.id, true);
        }
      },
      cancel: () => {
        this.respondConfirmation(conf.id, false);
      }
    });
  }

  private applySnapshot(snapshot: Record<string, Object>): void {
    const presentation = asObj(snapshot['presentation']);
    const conf = presentation ? asObj(presentation['confirmation']) : null;
    if (conf && readStr(conf, 'id').length > 0) {
      this.presentSystemConfirmation({
        id: readStr(conf, 'id'),
        title: readStr(conf, 'title', '操作确认'),
        message: readStr(conf, 'message'),
        confirmText: readStr(conf, 'confirmText', '确认'),
        cancelText: readStr(conf, 'cancelText', '取消'),
        destructive: readBool(conf, 'destructive', false)
      });
    } else {
      this.activeConfirmationId = '';
    }

    const sheet = presentation ? asObj(presentation['sheet']) : null;
    const sheetId = readStr(sheet, 'id');
    if (!sheet || sheetId.length === 0) {
      this.currentSheetId = '';
      this.currentSheetCanDismiss = false;
      if (this.closeRequested) {
        this.onRequestDismiss();
      } else if (this.hasPresentedSheet) {
        if (this.dismissTimer !== -1) { clearTimeout(this.dismissTimer); }
        this.dismissTimer = setTimeout(() => {
          if (this.currentSheetId.length === 0 && this.hasPresentedSheet) {
            this.onRequestDismiss();
          }
        }, 1200);
      }
      return;
    }
    if (this.dismissTimer !== -1) {
      clearTimeout(this.dismissTimer);
      this.dismissTimer = -1;
    }
    if (sheetId !== this.currentSheetId) {
      this.closeRequested = false;
    }
    this.currentSheetId = sheetId;
    this.currentSheetCanDismiss = readBool(sheet, 'canDismiss', true);

    const routeObj = asObj(snapshot['route']);
    const pageTitle = readStr(routeObj, 'title');
    const sheetTitle = readStr(sheet, 'title');
    if (sheetTitle.length > 0 && sheetTitle !== 'MoviePilot' && sheetTitle !== pageTitle) {
      this.onChromeTitleChange(sheetTitle);
    }

    const rawActions = asList(sheet['actions']);
    const nextActions: VueChromeAction[] = [];
    for (let i = 0; i < rawActions.length; i++) {
      const a = asObj(rawActions[i]);
      if (!a) { continue; }
      const id = readStr(a, 'id');
      const title = readStr(a, 'title');
      if (id.length > 0 && title.length > 0) {
        nextActions.push({
          id: id,
          title: title,
          icon: readStr(a, 'icon'),
          enabled: readBool(a, 'enabled', true)
        });
      }
    }
    this.onChromeActionsChange(nextActions);

    if (sheetId === this.attachedSheetId) { return; }
    if (this.switchesToConfig && !this.configSwitchDone) {
      this.attemptSwitchToConfig(sheetId);
      return;
    }
    this.attachSheet(sheetId);
  }

  private attachSheet(sheetId: string): void {
    this.attachedSheetId = sheetId;
    this.hasPresentedSheet = true;
    this.sendChromeEnvelope('presentation.attach', `{"id":"${jsEscape(sheetId)}"}`);
    this.reveal();
  }

  private attemptSwitchToConfig(sheetId: string): void {
    this.configSwitchAttempts += 1;
    try {
      this.webController.runJavaScript('window.__mpNativeSwitchToConfig?window.__mpNativeSwitchToConfig():false;', (_err, res) => {
        const switched = (res ?? '').trim() === 'true';
        if (switched || this.configSwitchAttempts >= 8) {
          this.configSwitchDone = true;
          if (!switched) {
            this.attachSheet(sheetId);
          }
          return;
        }
        setTimeout(() => {
          if (this.phase === 'active' && this.latestSnapshot) {
            this.applySnapshot(this.latestSnapshot);
          }
        }, 250);
      });
    } catch {
      this.configSwitchDone = true;
      this.attachSheet(sheetId);
    }
  }

  private invokeSheetAction(actionId: string): void {
    if (this.phase !== 'active' || this.currentSheetId.length === 0) { return; }
    this.sendChromeEnvelope('presentation.action', `{"id":"${jsEscape(this.currentSheetId)}","actionId":"${jsEscape(actionId)}"}`);
  }

  private requestCloseCurrentSheet(): boolean {
    if (this.phase !== 'active' || this.currentSheetId.length === 0 || !this.currentSheetCanDismiss) {
      return false;
    }
    this.closeRequested = true;
    this.sendChromeEnvelope('presentation.dismiss', `{"id":"${jsEscape(this.currentSheetId)}"}`);
    setTimeout(() => {
      if (this.closeRequested) {
        this.onRequestDismiss();
      }
    }, 900);
    return true;
  }

  private respondConfirmation(confId: string, confirmed: boolean): void {
    if (this.activeConfirmationId === confId) {
      this.activeConfirmationId = '';
    }
    if (confId.length === 0 || this.phase !== 'active') { return; }
    this.sendChromeEnvelope('confirmation.respond', `{"id":"${jsEscape(confId)}","confirmed":${confirmed}}`);
  }

  private reveal(): void {
    if (this.fallbackTimer !== -1) {
      clearTimeout(this.fallbackTimer);
      this.fallbackTimer = -1;
    }
    this.isReady = true;
  }

  private releaseToWebContent(): void {
    if (this.phase === 'released') { return; }
    if (this.sessionId.length > 0 && (this.phase === 'active' || this.phase === 'preparing')) {
      this.sendChromeEnvelope('chrome.release', '{}');
    }
    this.phase = 'released';
    this.reveal();
  }

  build() {
    if (!this.fallbackToLegacy) {
      HarmonyLocalPluginShellView({
        pluginId: this.pluginId,
        pluginName: this.pluginId,
        serverUrl: this.serverUrl,
        authToken: this.authToken,
        userName: this.userName,
        userAvatar: this.userAvatar,
        isSuperuser: this.isSuperuser,
        surface: this.switchesToConfig ? 'config' : 'dataPage',
        pluginHasPage: !this.switchesToConfig,
        onHeaderUpdate: (title: string, actions: HarmonyPluginHeaderAction[]) => {
          if (title.length > 0) {
            this.onChromeTitleChange(title);
          }
          const mapped: VueChromeAction[] = [];
          for (let i = 0; i < actions.length; i++) {
            mapped.push({
              id: actions[i].id,
              title: actions[i].title,
              icon: actions[i].icon,
              enabled: actions[i].enabled
            });
          }
          this.onChromeActionsChange(mapped);
        },
        onRequestDismiss: () => {
          this.onRequestDismiss();
        },
        onFallbackToLegacy: () => {
          this.fallbackToLegacy = true;
          this.onLegacyFallbackChange(true);
        },
        onRegisterActions: (invoke: (actionId: string) => void, close: () => boolean) => {
          if (this.chromeController) {
            this.chromeController.invokeActionHandler = invoke;
            this.chromeController.requestCloseHandler = close;
          }
        }
      })
        .width('100%')
        .height('100%')
    } else {
    Stack({ alignContent: Alignment.Center }) {
      Web({ src: this.targetUrl(), controller: this.webController })
        .onShowFileSelector((event) => {
          if (!event) { return true; }
          if (!this.uploadCapabilities) { event.result.handleFileList([]); return true; }
          return this.uploadCapabilities.handleHtmlFileSelector(event.fileSelector, event.result,
            (message: string): void => { this.getUIContext().getPromptAction().showToast({ message }); });
        })
        .onRenderExited(() => { this.uploadCapabilities?.cleanup(); })
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .backgroundColor(HarmonyThemeColors.canvas(this.isDark))
        .javaScriptProxy({
          object: this.proxyObj,
          name: '__mpHarmonyChromeHost',
          methodList: ['postMessage'],
          controller: this.webController
        })
        .javaScriptOnDocumentStart([
          { script: this.buildDocumentStartScript(), scriptRules: ['*'] }
        ])
        .onLoadIntercept((ev) => {
          const target = ev.data.getRequestUrl();
          return !RustCoreBridge.serverAddressContains(this.serverUrl, target);
        })
        .opacity(this.isReady ? 1 : 0.01)
        .width('100%')
        .height('100%')

      if (!this.isReady) {
        Scroll() {
          Column() {
            HarmonyPluginSheetSkeleton()
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
        }
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .width('100%')
        .height('100%')
        .backgroundColor(HarmonyThemeColors.canvas(this.isDark))
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const nextW = Math.round(Number(newArea.width));
      const nextH = Math.round(Number(newArea.height));
      if (Number.isFinite(nextW) && nextW > 0 && Number.isFinite(nextH) && nextH > 0) {
        const changed = Math.abs(nextW - this.webWidthVp) >= 1 || Math.abs(nextH - this.webHeightVp) >= 1;
        this.webWidthVp = nextW;
        this.webHeightVp = nextH;
        if (changed && this.phase === 'active') {
          this.sendChromeEnvelope('host.layout', this.layoutPayloadJson());
        }
      }
    })
    }
  }
}

/**
 * 鸿蒙原生动态插件表单宿主（100% 消费 Rust `planPluginFormJson` + `evaluatePluginExpression` + `applyPluginFormPatch` + `analyzeCron`）：
 * - 每次修改字段均生成全新 `draftModel` 引用以触发 ArkUI 响应式刷新，并实时重算 `v-if`/`v-show` 条件可见性；
 * - 若插件声明 `render_mode == 'vue'` 或无可映射原生字段，零提示直接无缝切入受控隔离 ArkWeb 联邦容器。
 */
@Component
export struct NativePluginHostView {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @Prop pluginName: string = '';
  @Prop documentJson: string = '{}';
  @Prop serverUrl: string = '';
  @Prop authToken: string = '';
  @Prop userName: string = 'admin';
  @Prop userAvatar: string = '';
  @Prop isSuperuser: boolean = true;
  @Prop pluginHasPage: boolean = false;
  chromeController: HarmonyVueChromeController | null = null;
  onChromeTitleChange: (title: string) => void = () => {};
  onChromeActionsChange: (actions: VueChromeAction[]) => void = () => {};
  onRequestDismiss: () => void = () => {};
  onLegacyFallbackChange: (legacy: boolean) => void = () => {};
  onSaveFullModel: (fullJson: string) => void | Promise<void> = () => {};
  onDirtyChange: (dirty: boolean) => void = () => {};

  @State private renderMode: string = 'vuetify';
  @State private fields: PluginFieldPlan[] = [];
  @State private draftModel: Record<string, Object> = {};
  @State private draftVersion: number = 0;
  @State private saving: boolean = false;
  @State private isDirty: boolean = false;
  @State private actionStatusMsg: string = '';
  @State private comboboxInputMap: Record<string, string> = {};
  @State private showOptionPickerSheet: boolean = false;
  @State private pickerField: PluginFieldPlan | null = null;
  @State private pickerSearchQuery: string = '';
  private originalModelJson: string = '{}';
  private unwrappedTemplate: Record<string, Object> | null = null;

  /** 解析插件表单模板、可见性表达式和初始草稿。 */
  aboutToAppear(): void {
    const unwrapped = unwrapV3Envelope(this.documentJson);
    this.unwrappedTemplate = unwrapped;
    const unwrappedJson = unwrapped ? JSON.stringify(unwrapped) : this.documentJson;
    const rawRenderMode = readStr(unwrapped, 'render_mode', '').toLowerCase();

    const exprMap = new Map<string, string>();
    if (unwrapped) {
      collectModelVisibilityExprs(asList(unwrapped['conf']), '', exprMap);
    }

    try {
      const planned = asObj(JSON.parse(RustCoreBridge.planPluginFormJson(unwrappedJson)) as Object);
      const rustMode = readStr(planned, 'renderMode', 'vuetify').toLowerCase();
      this.renderMode = rawRenderMode.length > 0 ? rawRenderMode : rustMode;
      const rustFields = planned ? asList(planned['fields']) : [];
      const mapped: PluginFieldPlan[] = [];
      for (let i = 0; i < rustFields.length; i++) {
        const f = asObj(rustFields[i]);
        if (!f) { continue; }
        const mk = readStr(f, 'modelKey');
        const expr = readStr(f, 'visibleExpr') || readStr(f, 'vIf') || (mk.length > 0 ? (exprMap.get(mk) ?? '') : '');
        const rawMin = f['min'] !== undefined ? Number(f['min']) : NaN;
        const rawMax = f['max'] !== undefined ? Number(f['max']) : NaN;
        const rawStep = f['step'] !== undefined ? Number(f['step']) : NaN;
        mapped.push({
          component: readStr(f, 'component'),
          modelKey: mk.length > 0 ? mk : undefined,
          label: readStr(f, 'label'),
          hint: readStr(f, 'hint'),
          visible: readBool(f, 'visible', true),
          visibleExpr: expr.length > 0 ? expr : undefined,
          text: readStr(f, 'text'),
          multiple: readBool(f, 'multiple', false),
          items: parseSelectItems(f['items']),
          min: Number.isFinite(rawMin) ? rawMin : undefined,
          max: Number.isFinite(rawMax) ? rawMax : undefined,
          step: Number.isFinite(rawStep) && rawStep > 0 ? rawStep : undefined,
          actionName: readStr(f, 'actionName') || readStr(f, 'action') || undefined
        });
      }
      const rustModel = planned ? asObj(planned['model']) : null;
      const rawModel = unwrapped ? asObj(unwrapped['model']) : null;
      const modelObj: Record<string, Object> = copyRecord((rustModel && Object.keys(rustModel).length > 0)
        ? rustModel
        : (rawModel ?? {}));
      this.originalModelJson = JSON.stringify(modelObj);
      this.draftModel = modelObj;

      if (mapped.length > 0) {
        this.fields = this.recomputeFieldVisibility(mapped, modelObj);
      } else if (unwrapped) {
        const fallbackFields: PluginFieldPlan[] = [];
        const confNodes = asList(unwrapped['conf']);
        extractFallbackFormFields(confNodes.length > 0 ? confNodes : asList(unwrapped['page']), fallbackFields);
        this.fields = this.recomputeFieldVisibility(fallbackFields, modelObj);
      }
    } catch {
      this.renderMode = rawRenderMode.length > 0 ? rawRenderMode : 'vuetify';
      const fallbackFields: PluginFieldPlan[] = [];
      let modelObj: Record<string, Object> = {};
      if (unwrapped) {
        extractFallbackFormFields(asList(unwrapped['conf']), fallbackFields);
        modelObj = copyRecord(asObj(unwrapped['model']) ?? {});
        this.originalModelJson = JSON.stringify(modelObj);
        this.draftModel = modelObj;
      }
      this.fields = this.recomputeFieldVisibility(fallbackFields, modelObj);
    }
  }

  private recomputeFieldVisibility(sourceFields: PluginFieldPlan[], nextModel: Record<string, Object>): PluginFieldPlan[] {
    const modelJson = JSON.stringify(nextModel);
    // 同步尝试委托 Rust `planPluginFormJson` 重算含匿名条件块在内的可见性
    let rustVisibleByIndex: Map<number, boolean> | null = null;
    if (this.unwrappedTemplate && RustCoreBridge.isNativeLoaded()) {
      try {
        const nextDoc = copyRecord(this.unwrappedTemplate);
        nextDoc['model'] = nextModel;
        const rePlanned = asObj(JSON.parse(RustCoreBridge.planPluginFormJson(JSON.stringify(nextDoc))) as Object);
        const reFields = rePlanned ? asList(rePlanned['fields']) : [];
        if (reFields.length === sourceFields.length) {
          rustVisibleByIndex = new Map<number, boolean>();
          for (let i = 0; i < reFields.length; i++) {
            const rf = asObj(reFields[i]);
            rustVisibleByIndex.set(i, readBool(rf, 'visible', true));
          }
        }
      } catch {
        rustVisibleByIndex = null;
      }
    }

    const updated: PluginFieldPlan[] = [];
    for (let i = 0; i < sourceFields.length; i++) {
      const f = sourceFields[i];
      let nextVisible = f.visible;
      if (f.visibleExpr && f.visibleExpr.length > 0) {
        nextVisible = RustCoreBridge.evaluatePluginExpression(f.visibleExpr, modelJson);
      } else if (rustVisibleByIndex && rustVisibleByIndex.has(i)) {
        nextVisible = rustVisibleByIndex.get(i) ?? true;
      }
      updated.push({
        component: f.component,
        modelKey: f.modelKey,
        label: f.label,
        hint: f.hint,
        visible: nextVisible,
        visibleExpr: f.visibleExpr,
        text: f.text,
        multiple: f.multiple,
        items: f.items,
        min: f.min,
        max: f.max,
        step: f.step,
        actionName: f.actionName
      });
    }
    return updated;
  }

  private setDraftValue(key: string | undefined, value: Object): void {
    if (!key) { return; }
    const nextModel = copyRecord(this.draftModel);
    nextModel[key] = value;
    this.draftModel = nextModel;
    this.fields = this.recomputeFieldVisibility(this.fields, nextModel);
    this.draftVersion += 1;
    const dirtyNow = JSON.stringify(nextModel) !== this.originalModelJson;
    if (dirtyNow !== this.isDirty) {
      this.isDirty = dirtyNow;
      this.onDirtyChange(dirtyNow);
    }
  }

  private addCustomComboboxValue(field: PluginFieldPlan): void {
    const key = field.modelKey ?? '';
    const custom = (this.comboboxInputMap[key] ?? '').trim();
    if (!key || custom.length === 0) { return; }
    if (field.multiple) {
      if (!this.isOptionSelected(key, custom, true)) {
        this.toggleOption(key, custom, true);
      }
    } else {
      this.setDraftValue(key, custom);
    }
    const nextMap: Record<string, string> = {};
    const ks = Object.keys(this.comboboxInputMap);
    for (let i = 0; i < ks.length; i++) { nextMap[ks[i]] = this.comboboxInputMap[ks[i]]; }
    nextMap[key] = '';
    this.comboboxInputMap = nextMap;
  }

  private selectedSummaryLabel(field: PluginFieldPlan): string {
    const key = field.modelKey ?? '';
    if (!key) { return '请选择'; }
    const cur = this.draftModel[key];
    const items = field.items ?? [];
    if (field.multiple && Array.isArray(cur)) {
      const arr = cur as Object[];
      if (arr.length === 0) { return '未选择'; }
      const names: string[] = [];
      for (let i = 0; i < Math.min(3, arr.length); i++) {
        const val = String(arr[i]);
        const found = items.find((o: PluginSelectOption) => o.value === val);
        names.push(found ? found.title : val);
      }
      return arr.length > 3 ? `${names.join('、')} 等 ${arr.length} 项` : names.join('、');
    }
    const s = String(cur ?? '');
    if (s.length === 0) { return '未选择'; }
    const found = items.find((o: PluginSelectOption) => o.value === s);
    return found ? found.title : s;
  }

  private filteredPickerOptions(): PluginSelectOption[] {
    const items = this.pickerField?.items ?? [];
    const q = this.pickerSearchQuery.trim().toLowerCase();
    if (!q) { return items; }
    return items.filter((o: PluginSelectOption) =>
      o.title.toLowerCase().includes(q) || o.value.toLowerCase().includes(q)
    );
  }

  private numericSliderValue(field: PluginFieldPlan): number {
    const minVal = field.min ?? 0;
    const maxVal = field.max ?? 100;
    const raw = field.modelKey ? Number(this.draftModel[field.modelKey]) : NaN;
    if (!Number.isFinite(raw)) { return minVal; }
    return Math.max(minVal, Math.min(maxVal, raw));
  }

  private async triggerPluginButtonField(field: PluginFieldPlan): Promise<void> {
    const label = field.text || field.label || '操作';
    if (field.modelKey) {
      const cur = Boolean(this.draftModel[field.modelKey]);
      this.setDraftValue(field.modelKey, !cur);
      this.actionStatusMsg = `已触发「${label}」`;
      return;
    }
    const api = (field.actionName ?? '').trim();
    if (api.length > 0 && api.startsWith('plugin/')) {
      const segs = api.split('/').filter((s: string) => s.length > 0);
      try {
        const resp = await MoviePilotRepository.shared().get(segs);
        this.actionStatusMsg = resp.status >= 200 && resp.status < 300
          ? `已执行「${label}」`
          : `执行「${label}」失败（HTTP ${resp.status}）`;
      } catch {
        this.actionStatusMsg = `执行「${label}」失败`;
      }
      return;
    }
    this.actionStatusMsg = `已触发「${label}」`;
  }

  @Builder
  private optionPickerSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.pickerField?.label || this.pickerField?.modelKey || '选择选项',
        cancelText: '完成',
        onCancel: () => { this.showOptionPickerSheet = false; }
      })
      HarmonyFormSearchBar({
        value: this.pickerSearchQuery,
        placeholder: '搜索选项名称或值…',
        onChange: (v: string) => { this.pickerSearchQuery = v; }
      })
      Scroll() {
        Column({ space: 6 }) {
          ForEach(this.filteredPickerOptions(), (opt: PluginSelectOption) => {
            Row({ space: 10 }) {
              SymbolGlyph($r(
                this.draftVersion >= 0 && this.isOptionSelected(this.pickerField?.modelKey, opt.value, Boolean(this.pickerField?.multiple))
                  ? 'sys.symbol.checkmark_circle_fill'
                  : 'sys.symbol.circle'
              ))
                .fontSize(20)
                .fontColor([
                  this.draftVersion >= 0 && this.isOptionSelected(this.pickerField?.modelKey, opt.value, Boolean(this.pickerField?.multiple))
                    ? this.accentHex
                    : mpSecondaryText(this.isDark)
                ])
              Text(opt.title)
                .fontSize(14)
                .fontColor(mpPrimaryText(this.isDark))
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 11, bottom: 11 })
            .borderRadius(12)
            .backgroundColor(
              this.draftVersion >= 0 && this.isOptionSelected(this.pickerField?.modelKey, opt.value, Boolean(this.pickerField?.multiple))
                ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '16')
                : HarmonyThemeColors.chipFill(this.isDark)
            )
            .onClick(() => {
              if (!this.pickerField) { return; }
              this.toggleOption(this.pickerField.modelKey, opt.value, Boolean(this.pickerField.multiple));
              if (!this.pickerField.multiple) {
                this.showOptionPickerSheet = false;
              }
            })
          }, (opt: PluginSelectOption) => `pk_${opt.value}_${this.draftVersion}`)
        }
        .padding({ bottom: 24 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  private isOptionSelected(key: string | undefined, value: string, multiple: boolean): boolean {
    if (!key) { return false; }
    const cur = this.draftModel[key];
    if (multiple && Array.isArray(cur)) {
      const arr = cur as Object[];
      for (let i = 0; i < arr.length; i++) {
        if (String(arr[i]) === value) { return true; }
      }
      return false;
    }
    return String(cur ?? '') === value;
  }

  private toggleOption(key: string | undefined, value: string, multiple: boolean): void {
    if (!key) { return; }
    if (!multiple) {
      this.setDraftValue(key, value);
      return;
    }
    const cur = this.draftModel[key];
    const next: string[] = [];
    let removed = false;
    if (Array.isArray(cur)) {
      const arr = cur as Object[];
      for (let i = 0; i < arr.length; i++) {
        const s = String(arr[i]);
        if (s === value) {
          removed = true;
        } else {
          next.push(s);
        }
      }
    }
    if (!removed) {
      next.push(value);
    }
    this.setDraftValue(key, next);
  }

  build() {
    if (this.renderMode === 'vue' || this.fields.length === 0) {
      IsolatedVuePluginWebView({
        pluginId: this.pluginName,
        serverUrl: this.serverUrl,
        authToken: this.authToken,
        userName: this.userName,
        userAvatar: this.userAvatar,
        isSuperuser: this.isSuperuser,
        switchesToConfig: this.pluginHasPage,
        chromeController: this.chromeController,
        onChromeTitleChange: this.onChromeTitleChange,
        onChromeActionsChange: this.onChromeActionsChange,
        onRequestDismiss: this.onRequestDismiss,
        onLegacyFallbackChange: this.onLegacyFallbackChange
      })
    } else {
      Scroll() {
        Column() {
          Column({ space: 12 }) {
            ForEach(this.fields.filter((f: PluginFieldPlan) => f.visible), (field: PluginFieldPlan, idx: number) => {
            if (field.component === 'VSwitch' || field.component === 'VCheckbox') {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Row({ space: 10 }) {
                  Column({ space: 3 }) {
                    Text(field.label || field.modelKey || '开关')
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                    if (field.hint.length > 0) {
                      Text(field.hint).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                    }
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)

                  Toggle({ type: ToggleType.Switch, isOn: Boolean(this.draftModel[field.modelKey ?? '']) })
                    .selectedColor(this.accentHex)
                    .onChange((v: boolean) => {
                      const cur = Boolean(this.draftModel[field.modelKey ?? '']);
                      if (cur !== v) {
                        this.setDraftValue(field.modelKey, v);
                      }
                    })
                }.width('100%')
              }
            } else if (field.component === 'VCronField') {
              CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
                Column() {
                  HarmonyFormInputRow({
                    label: field.label || '定时周期 (Cron)',
                    subtitle: RustCoreBridge.analyzeCron(String(this.draftModel[field.modelKey ?? ''] ?? '')).descriptionZh,
                    value: String(this.draftModel[field.modelKey ?? ''] ?? '*/15 * * * *'),
                    placeholder: '*/15 * * * *',
                    onChange: (val: string) => {
                      if (String(this.draftModel[field.modelKey ?? ''] ?? '') !== val) {
                        this.setDraftValue(field.modelKey, val);
                      }
                    }
                  })
                  HarmonyFormDivider()
                  Row({ space: 8 }) {
                    NativeAdaptivePill({
                      title: '每15分',
                      selected: String(this.draftModel[field.modelKey ?? ''] ?? '') === '*/15 * * * *',
                      onTap: () => this.setDraftValue(field.modelKey, '*/15 * * * *')
                    })
                    NativeAdaptivePill({
                      title: '每小时',
                      selected: String(this.draftModel[field.modelKey ?? ''] ?? '') === '0 * * * *',
                      onTap: () => this.setDraftValue(field.modelKey, '0 * * * *')
                    })
                    NativeAdaptivePill({
                      title: '每天9点',
                      selected: String(this.draftModel[field.modelKey ?? ''] ?? '') === '0 9 * * *',
                      onTap: () => this.setDraftValue(field.modelKey, '0 9 * * *')
                    })
                  }
                  .width('100%')
                  .padding({ left: 16, right: 16, top: 10, bottom: 12 })
                }.width('100%')
              }
            } else if (field.component === 'VBtn') {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Column({ space: 8 }) {
                  Button(field.text || field.label || '执行动作')
                    .width('100%')
                    .height(42)
                    .borderRadius(21)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpOnAccentText(this.accentHex))
                    .backgroundColor(this.accentHex)
                    .onClick(() => { this.triggerPluginButtonField(field); })
                  if (field.hint.length > 0) {
                    Text(field.hint).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  }
                }.width('100%')
              }
            } else if (field.component === 'VSlider') {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Column({ space: 8 }) {
                  Row() {
                    Text(field.label || field.modelKey || '滑块')
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                      .layoutWeight(1)
                    Text(`${this.numericSliderValue(field)}`)
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.accentHex)
                  }.width('100%')
                  Slider({
                    value: this.numericSliderValue(field),
                    min: field.min ?? 0,
                    max: field.max ?? 100,
                    step: field.step ?? 1
                  })
                    .selectedColor(this.accentHex)
                    .width('100%')
                    .onChange((val: number) => {
                      this.setDraftValue(field.modelKey, val);
                    })
                  if (field.hint.length > 0) {
                    Text(field.hint).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  }
                }.width('100%')
              }
            } else if ((field.component === 'VSelect' || field.component === 'VAutocomplete' || field.component === 'VCombobox')
              && field.items && field.items.length > 0) {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Column({ space: 8 }) {
                  Text(field.label || field.modelKey || '选项')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                    .width('100%')
                  if (field.hint.length > 0) {
                    Text(field.hint).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  }
                  if ((field.component === 'VSelect' || field.component === 'VAutocomplete') && field.items.length > 12) {
                    Row({ space: 8 }) {
                      Text(this.draftVersion >= 0 ? this.selectedSummaryLabel(field) : '')
                        .fontSize(14)
                        .fontColor(mpPrimaryText(this.isDark))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      NativeAdaptiveBadge({ text: `共 ${field.items.length} 项`, tintHex: this.accentHex })
                      SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(13).fontColor([mpSecondaryText(this.isDark)])
                    }
                    .width('100%')
                    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                    .borderRadius(12)
                    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    .onClick(() => {
                      this.pickerField = field;
                      this.pickerSearchQuery = '';
                      this.showOptionPickerSheet = true;
                    })
                  } else {
                    Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
                      ForEach(field.items, (opt: PluginSelectOption) => {
                        NativeAdaptivePill({
                          title: opt.title,
                          selected: this.draftVersion >= 0 && this.isOptionSelected(field.modelKey, opt.value, Boolean(field.multiple)),
                          onTap: () => this.toggleOption(field.modelKey, opt.value, Boolean(field.multiple))
                        })
                      }, (opt: PluginSelectOption) => `${field.modelKey ?? idx}_opt_${opt.value}_${this.draftVersion}`)
                    }
                  }
                  if (field.component === 'VCombobox') {
                    Row({ space: 8 }) {
                      TextInput({
                        text: this.comboboxInputMap[field.modelKey ?? ''] ?? '',
                        placeholder: '输入自定义值后添加'
                      })
                        .layoutWeight(1)
                        .height(38)
                        .fontSize(13)
                        .fontColor(mpPrimaryText(this.isDark))
                        .placeholderColor(mpSecondaryText(this.isDark))
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                        .borderRadius(10)
                        .onChange((val: string) => {
                          const key = field.modelKey ?? '';
                          const nextMap: Record<string, string> = {};
                          const ks = Object.keys(this.comboboxInputMap);
                          for (let i = 0; i < ks.length; i++) { nextMap[ks[i]] = this.comboboxInputMap[ks[i]]; }
                          nextMap[key] = val;
                          this.comboboxInputMap = nextMap;
                        })
                      Button('添加')
                        .height(38)
                        .borderRadius(10)
                        .fontSize(13)
                        .fontColor(mpOnAccentText(this.accentHex))
                        .backgroundColor(this.accentHex)
                        .onClick(() => { this.addCustomComboboxValue(field); })
                    }.width('100%')
                  }
                }.width('100%').alignItems(HorizontalAlign.Start)
              }
            } else if (field.component === 'VAlert') {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Text(field.text || field.label)
                  .fontSize(13)
                  .fontColor('#6EA8FE')
                  .lineHeight(20)
                  .width('100%')
              }
            } else if (field.component === 'VTextarea' || field.component === 'VAceEditor') {
              CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
                HarmonyFormMultilineRow({
                  label: field.label || field.modelKey || field.component,
                  subtitle: field.hint,
                  value: String(this.draftModel[field.modelKey ?? ''] ?? ''),
                  placeholder: field.hint || '请输入内容',
                  minAreaHeight: 88,
                  onChange: (val: string) => {
                    if (String(this.draftModel[field.modelKey ?? ''] ?? '') !== val) {
                      this.setDraftValue(field.modelKey, val);
                    }
                  }
                })
              }
            } else {
              CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
                HarmonyFormInputRow({
                  label: field.label || field.modelKey || field.component,
                  subtitle: field.hint,
                  value: String(this.draftModel[field.modelKey ?? ''] ?? ''),
                  placeholder: field.hint || '请输入',
                  onChange: (val: string) => {
                    if (String(this.draftModel[field.modelKey ?? ''] ?? '') !== val) {
                      this.setDraftValue(field.modelKey, val);
                    }
                  }
                })
              }
            }
          }, (field: PluginFieldPlan, idx: number) => `${field.component}_${field.modelKey ?? idx}`)

          if (this.actionStatusMsg.length > 0) {
            Text(this.actionStatusMsg)
              .fontSize(12)
              .fontColor(this.accentHex)
              .width('100%')
          }

          Button(this.saving ? '正在保存…' : '保存插件配置')
            .width('100%')
            .height(48)
            .borderRadius(24)
            .backgroundColor(this.accentHex)
            .fontColor(mpOnAccentText(this.accentHex))
            .fontWeight(FontWeight.Medium)
            .enabled(!this.saving)
            .onClick(async () => {
              if (this.saving) { return; }
              this.saving = true;
              try {
                const merged = RustCoreBridge.applyPluginFormPatch(this.originalModelJson, JSON.stringify(this.draftModel));
                await Promise.resolve(this.onSaveFullModel(merged));
                this.originalModelJson = JSON.stringify(this.draftModel);
                this.isDirty = false;
                this.onDirtyChange(false);
              } finally {
                this.saving = false;
              }
            })
          }
          .width('100%')
          .constraintSize({ maxWidth: 760 })
          .padding({ left: 16, right: 16, top: 10, bottom: 28 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
      .bindSheet($$this.showOptionPickerSheet, this.optionPickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
  }
}
