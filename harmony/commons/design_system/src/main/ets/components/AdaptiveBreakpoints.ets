import { display } from '@kit.ArkUI';
import { GeneratedDesignTokens } from '../tokens/GeneratedTokens';

/** 鸿蒙「一次开发、多端部署」一多断点枚举。 */
export type HarmonyBreakpoint = 'sm' | 'md' | 'lg';

/** 折叠屏单/双轴折叠形态归一化语义（覆盖单轴折叠、阔折叠与三折叠双轴形态）。 */
export type HarmonyFoldStatus =
  | 'unknown'
  | 'expanded'
  | 'folded'
  | 'half_folded'
  | 'expanded_second_expanded'
  | 'expanded_second_half_folded'
  | 'folded_second_half_folded'
  | 'half_folded_second_half_folded'
  | 'folded_second_expanded';

/** 折叠屏显示模式归一化语义。 */
export type HarmonyFoldDisplayMode = 'unknown' | 'full' | 'main' | 'sub' | 'coordination';

/** 窗口形态归一化语义（全屏、最大化、最小化、浮窗、分屏）。 */
export type HarmonyWindowStatus =
  | 'undefined'
  | 'full_screen'
  | 'maximize'
  | 'minimize'
  | 'floating'
  | 'split_screen';

/** 折痕方向。 */
export type HarmonyCreaseOrientation = 'none' | 'horizontal' | 'vertical';

/** 像素级折痕矩形输入（与 `display.Rect` 字段对齐）。 */
export interface HarmonyPixelRect {
  left: number;
  top: number;
  width: number;
  height: number;
}

/** 窗口坐标系下换算后的折痕避让信息（vp）。 */
export interface HarmonyCreaseInfo {
  orientation: HarmonyCreaseOrientation;
  topVp: number;
  bottomVp: number;
  leftVp: number;
  rightVp: number;
}

/** 兼容 ArkUI `SheetOptions.detents` 元组签名的弹层档位类型。 */
export type HarmonySheetDetents = [(SheetSize | Length), (SheetSize | Length)?, (SheetSize | Length)?];

/**
 * 鸿蒙响应式多形态布局中心（对齐 `shared/design-tokens/layout.json`）：
 * 自动结合窗口宽高 vp、窗口形态与折叠屏姿态/折痕信息（`display.getFoldStatus()` / `getCurrentFoldCreaseRegion()`）
 * 驱动手机、矮横屏、阔折叠内外屏（Pura X / Pura X Max）、大折叠屏（Mate X）、三折叠（Mate XT）与平板（MatePad）自适应布局。
 */
export class HarmonyAdaptiveLayout {
  static readonly SIDE_RAIL_BASE_WIDTH_VP: number = 84;
  static readonly DASHBOARD_MAX_WIDTH_VP: number = 1080;
  static readonly HUB_MAX_WIDTH_VP: number = 960;
  static readonly DETAIL_BODY_MAX_WIDTH_VP: number = 960;

  static resolveBreakpoint(widthVp: number): HarmonyBreakpoint {
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_TABLET_SPLIT_VP) {
      return 'lg';
    }
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP) {
      return 'md';
    }
    return 'sm';
  }

  /** 将 `display.FoldStatus` 枚举值归一化为稳定字符串（覆盖单轴与双轴三折叠）。 */
  static resolveFoldStatusName(raw: number): HarmonyFoldStatus {
    switch (raw) {
      case 1: return 'expanded';
      case 2: return 'folded';
      case 3: return 'half_folded';
      case 11: return 'expanded_second_expanded';
      case 12: return 'folded_second_expanded';
      case 21: return 'expanded_second_half_folded';
      case 22: return 'folded_second_half_folded';
      case 23: return 'half_folded_second_half_folded';
      default: return 'unknown';
    }
  }

  /** 将 `display.FoldDisplayMode` 枚举值归一化为稳定字符串。 */
  static resolveFoldDisplayModeName(raw: number): HarmonyFoldDisplayMode {
    switch (raw) {
      case 1: return 'full';
      case 2: return 'main';
      case 3: return 'sub';
      case 4: return 'coordination';
      default: return 'unknown';
    }
  }

  /** 将 `window.WindowStatusType` 枚举值归一化为稳定字符串。 */
  static resolveWindowStatusName(raw: number): HarmonyWindowStatus {
    switch (raw) {
      case 1: return 'full_screen';
      case 2: return 'maximize';
      case 3: return 'minimize';
      case 4: return 'floating';
      case 5: return 'split_screen';
      default: return 'undefined';
    }
  }

  /** 判断折叠状态是否处于任意大屏展开形态（含三折叠双屏/三屏展开）。 */
  static isFoldExpandedStatus(status: string): boolean {
    return status === 'expanded' ||
      status === 'expanded_second_expanded' ||
      status === 'expanded_second_half_folded' ||
      status === 'folded_second_expanded';
  }

  /** 判断折叠状态是否处于任意半折叠/悬停姿态（含三折叠任一折轴半折）。 */
  static isFoldHalfFoldedStatus(status: string): boolean {
    return status === 'half_folded' ||
      status === 'expanded_second_half_folded' ||
      status === 'folded_second_half_folded' ||
      status === 'half_folded_second_half_folded';
  }

  /**
   * 解析与当前窗口相交的主折痕矩形并转换为窗口相对 vp 坐标。
   * 对横向折痕（width > height）标记 `'horizontal'` 以支持悬停上下分屏，对纵向折痕标记 `'vertical'`。
   */
  static parseCreaseRect(
    rects: HarmonyPixelRect[],
    pxToVp: (px: number) => number,
    windowWidthVp: number,
    windowHeightVp: number,
    windowOriginLeftPx: number = 0,
    windowOriginTopPx: number = 0
  ): HarmonyCreaseInfo {
    const empty: HarmonyCreaseInfo = {
      orientation: 'none',
      topVp: 0,
      bottomVp: 0,
      leftVp: 0,
      rightVp: 0
    };
    if (!rects || rects.length === 0 || windowWidthVp <= 0 || windowHeightVp <= 0) {
      return empty;
    }
    // 使用带符号换算，避免分屏右侧/下侧窗口出现负偏移时被无符号 pxToVp 截断为 0 而误判折痕相交。
    const signedPxToVp = (px: number): number => {
      if (!Number.isFinite(px) || px === 0) {
        return 0;
      }
      return px < 0 ? -pxToVp(-px) : pxToVp(px);
    };
    let best: HarmonyCreaseInfo | null = null;
    let bestSpan = 0;
    for (let i = 0; i < rects.length; i++) {
      const r = rects[i];
      if (!r || r.width <= 0 || r.height <= 0) {
        continue;
      }
      const relLeftVp = signedPxToVp(r.left - windowOriginLeftPx);
      const relTopVp = signedPxToVp(r.top - windowOriginTopPx);
      const wVp = pxToVp(r.width);
      const hVp = pxToVp(r.height);
      const rawLeft = Math.max(0, relLeftVp);
      const rawTop = Math.max(0, relTopVp);
      const rawRight = Math.min(windowWidthVp, relLeftVp + wVp);
      const rawBottom = Math.min(windowHeightVp, relTopVp + hVp);
      if (rawRight <= rawLeft || rawBottom <= rawTop) {
        continue;
      }
      const isHorizontal = wVp > hVp;
      const span = isHorizontal ? (rawRight - rawLeft) : (rawBottom - rawTop);
      if (span > bestSpan) {
        bestSpan = span;
        best = {
          orientation: isHorizontal ? 'horizontal' : 'vertical',
          topVp: Math.round(rawTop),
          bottomVp: Math.round(rawBottom),
          leftVp: Math.round(rawLeft),
          rightVp: Math.round(rawRight)
        };
      }
    }
    return best ?? empty;
  }

  /**
   * 判断当前是否应启用折叠屏悬停上下分屏（上屏观影/封面，下屏控台/歌词，中间物理折痕零遮挡）。
   * 仅在半折叠姿态且存在有效横向折痕、上下两半屏均有充足交互高度（>= 120vp）时激活。
   */
  static shouldUseHoverSplit(
    foldStatus: string,
    creaseOrientation: string,
    creaseTopVp: number,
    creaseBottomVp: number,
    windowHeightVp: number
  ): boolean {
    if (!HarmonyAdaptiveLayout.isFoldHalfFoldedStatus(foldStatus)) {
      return false;
    }
    if (creaseOrientation !== 'horizontal') {
      return false;
    }
    if (windowHeightVp < 320 || creaseTopVp < 120 || creaseBottomVp <= creaseTopVp) {
      return false;
    }
    return (windowHeightVp - creaseBottomVp) >= 120;
  }

  /** 判断当前是否应采用侧边导航栏（兼容大折叠展开、阔折叠横屏、三折叠双/三屏、平板与窄窗分屏/浮窗自动退回底栏）。 */
  static shouldUseSideNavRail(widthVp: number, heightVp: number, _windowStatus: string = 'full_screen'): boolean {
    if (widthVp <= 0) {
      return false;
    }
    // 浮窗、分屏、窄外屏或小方屏均统一按实际窗口宽度自动切换：>= 680vp 展开侧栏，否则退回底部胶囊栏。
    return widthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP && (heightVp <= 0 || heightVp >= 340);
  }

  /** 计算侧边导航栏总宽度（含左侧安全区/挖孔避让）。 */
  static sideRailWidthVp(windowWidthVp: number, safeLeftVp: number = 0, windowHeightVp: number = 892): number {
    if (!HarmonyAdaptiveLayout.shouldUseSideNavRail(windowWidthVp, windowHeightVp)) {
      return 0;
    }
    return HarmonyAdaptiveLayout.SIDE_RAIL_BASE_WIDTH_VP + Math.max(0, safeLeftVp);
  }

  /** 计算主内容区域真实可用宽度（扣除侧边栏与两侧安全区），避免大折叠展开时列数过密。 */
  static contentWidthVp(
    windowWidthVp: number,
    safeLeftVp: number = 0,
    safeRightVp: number = 0,
    usesSideRail?: boolean
  ): number {
    const railOn = usesSideRail !== undefined
      ? usesSideRail
      : windowWidthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP;
    const railReserve = railOn
      ? (HarmonyAdaptiveLayout.SIDE_RAIL_BASE_WIDTH_VP + Math.max(0, safeLeftVp))
      : Math.max(0, safeLeftVp);
    return Math.max(240, windowWidthVp - railReserve - Math.max(0, safeRightVp));
  }

  /** 计算主内容区域真实可用宽度（自动结合侧边栏开关与两侧安全区）。 */
  static effectiveContentWidth(
    windowWidthVp: number,
    windowHeightVp: number = 892,
    safeLeftVp: number = 0,
    safeRightVp: number = 0,
    windowStatus: string = 'full_screen'
  ): number {
    return HarmonyAdaptiveLayout.contentWidthVp(
      windowWidthVp,
      safeLeftVp,
      safeRightVp,
      HarmonyAdaptiveLayout.shouldUseSideNavRail(windowWidthVp, windowHeightVp, windowStatus)
    );
  }

  /** 判断当前窗口是否处于横屏（宽大于高）。 */
  static isLandscape(widthVp: number, heightVp: number): boolean {
    return widthVp > heightVp;
  }

  /** 判断当前窗口是否为手机/分屏矮横屏（宽大于高且高度小于 480vp）。 */
  static isShortLandscape(widthVp: number, heightVp: number): boolean {
    return widthVp > heightVp && heightVp > 0 && heightVp < 480;
  }

  /** 判断当前窗口是否为阔折叠外屏等紧凑方屏（如 Pura X 外屏 326×326vp）。 */
  static isCompactSquare(widthVp: number, heightVp: number): boolean {
    return widthVp > 0 && heightVp > 0 && widthVp < 480 && heightVp < 420;
  }

  /** 判断当前窗口是否为折叠屏内屏/双屏展开等近方形宽屏（如 Mate X 内屏或 Mate XT 双屏）。 */
  static isFoldInnerSquare(widthVp: number, heightVp: number): boolean {
    if (widthVp < 600 || heightVp < 560) {
      return false;
    }
    const ratio = widthVp / heightVp;
    return ratio >= 0.72 && ratio <= 1.32;
  }

  /** 判断当前窗口是否适合宽屏双栏舞台（平板横屏、阔折叠大屏展开、三折叠全开）。 */
  static isWideTwoPane(contentWidthVp: number, windowHeightVp: number): boolean {
    return contentWidthVp >= 760 && windowHeightVp >= 440;
  }

  /** 判断当前窗口是否适合双列音乐舞台（封面左 + 实时歌词右）。 */
  static isWideMusicStage(widthVp: number, heightVp: number): boolean {
    return widthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP && widthVp > heightVp && heightVp >= 460;
  }

  static isFoldUnfolded(): boolean {
    try {
      const status = display.getFoldStatus();
      return HarmonyAdaptiveLayout.isFoldExpandedStatus(HarmonyAdaptiveLayout.resolveFoldStatusName(status)) ||
        HarmonyAdaptiveLayout.isFoldHalfFoldedStatus(HarmonyAdaptiveLayout.resolveFoldStatusName(status));
    } catch {
      return false;
    }
  }

  static horizontalMargin(widthVp: number): number {
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_EXPANDED_VP) {
      return GeneratedDesignTokens.MARGIN_EXPANDED_VP;
    }
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP) {
      return GeneratedDesignTokens.MARGIN_WIDE_VP;
    }
    return GeneratedDesignTokens.MARGIN_COMPACT_VP;
  }

  static posterGridColumns(widthVp: number, fontScale: number = 1.0): number {
    let cols = 3;
    if (widthVp >= 1040) { cols = 6; }
    else if (widthVp >= 780) { cols = 5; }
    else if (widthVp >= 540) { cols = 4; }
    if (fontScale >= 1.35) {
      cols = Math.max(2, cols - 1);
    }
    return cols;
  }

  /** 2:3 影视海报网格列模板字符串（响应式 2~6 列，支持大字体缩放降列，确保骨架与真实网格 1:1 对齐）。 */
  static posterGridTemplate(widthVp: number, fontScale: number = 1.0): string {
    const cols = HarmonyAdaptiveLayout.posterGridColumns(widthVp, fontScale);
    const parts: string[] = [];
    for (let i = 0; i < cols; i++) {
      parts.push('1fr');
    }
    return parts.join(' ');
  }

  /** 发现页分类入口网格列模板字符串（基于真实内容宽度 2/3/4/6 列，适配平板与折叠屏）。 */
  static discoverCategoriesTemplate(contentWidthVp: number): string {
    if (contentWidthVp >= 1080) {
      return '1fr 1fr 1fr 1fr 1fr 1fr';
    }
    if (contentWidthVp >= 820) {
      return '1fr 1fr 1fr 1fr';
    }
    if (contentWidthVp >= 580) {
      return '1fr 1fr 1fr';
    }
    return '1fr 1fr';
  }

  /** 发现页横向 16:9 封面卡统一宽度（继续观看、本周趋势、我的媒体库及骨架共用，随窗口宽度自适应）。 */
  static discoverLandscapeCardWidthVp(widthVp: number): number {
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_EXPANDED_VP) {
      return GeneratedDesignTokens.DISCOVER_CARD_WIDTH_EXPANDED_VP;
    }
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP) {
      return GeneratedDesignTokens.DISCOVER_CARD_WIDTH_WIDE_VP;
    }
    return GeneratedDesignTokens.DISCOVER_CARD_WIDTH_COMPACT_VP;
  }

  /** 发现页横向 16:9 封面卡统一高度（按统一宽度严格推导 16:9 比例）。 */
  static discoverLandscapeCardHeightVp(widthVp: number): number {
    return Math.round(HarmonyAdaptiveLayout.discoverLandscapeCardWidthVp(widthVp) * 9 / 16);
  }

  /** 片库「我的收藏」紧凑型 16:9 横向卡片宽度（较继续观看更轻巧，手机端一屏可露出两张余）。 */
  static discoverCompactLandscapeCardWidthVp(widthVp: number): number {
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_EXPANDED_VP) {
      return GeneratedDesignTokens.COMPACT_COLLECTION_WIDTH_EXPANDED_VP;
    }
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP) {
      return GeneratedDesignTokens.COMPACT_COLLECTION_WIDTH_WIDE_VP;
    }
    return GeneratedDesignTokens.COMPACT_COLLECTION_WIDTH_COMPACT_VP;
  }

  /** 片库「我的收藏」紧凑型 16:9 横向卡片高度。 */
  static discoverCompactLandscapeCardHeightVp(widthVp: number): number {
    return Math.round(HarmonyAdaptiveLayout.discoverCompactLandscapeCardWidthVp(widthVp) * 9 / 16);
  }

  /** 发现与片库 2:3 竖版海报横滑卡片宽度（与 iOS 112/136/148pt 同步）。 */
  static discoverPosterWidthVp(widthVp: number): number {
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_EXPANDED_VP) {
      return GeneratedDesignTokens.DISCOVER_POSTER_WIDTH_EXPANDED_VP;
    }
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP) {
      return GeneratedDesignTokens.DISCOVER_POSTER_WIDTH_WIDE_VP;
    }
    return GeneratedDesignTokens.DISCOVER_POSTER_WIDTH_COMPACT_VP;
  }

  /** 发现页顶部沉浸 Hero 响应式高度（兼容外屏方屏、手机竖屏/矮横屏、折叠内屏与平板大屏）。 */
  static discoverHeroHeightVp(widthVp: number, heightVp: number): number {
    if (HarmonyAdaptiveLayout.isCompactSquare(widthVp, heightVp)) {
      return Math.max(196, Math.min(248, Math.round(heightVp * 0.68)));
    }
    if (HarmonyAdaptiveLayout.isShortLandscape(widthVp, heightVp)) {
      return Math.max(204, Math.min(244, Math.round(heightVp * 0.58)));
    }
    if (HarmonyAdaptiveLayout.isFoldInnerSquare(widthVp, heightVp)) {
      return Math.max(340, Math.min(400, Math.round(heightVp * 0.48)));
    }
    if (widthVp >= 1080 && heightVp >= 640) {
      return Math.max(400, Math.min(472, Math.round(heightVp * 0.52)));
    }
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_TABLET_SPLIT_VP && heightVp >= 480) {
      return Math.max(360, Math.min(420, Math.round(heightVp * 0.54)));
    }
    return Math.max(468, Math.min(580, Math.round(heightVp * 0.63)));
  }

  /** 影视/媒体库详情页顶部沉浸 Hero 响应式高度（兼容外屏方屏、手机竖屏/矮横屏、折叠内屏与平板大屏）。 */
  static detailHeroHeightVp(widthVp: number, heightVp: number): number {
    if (HarmonyAdaptiveLayout.isCompactSquare(widthVp, heightVp)) {
      return Math.max(176, Math.min(220, Math.round(heightVp * 0.62)));
    }
    if (HarmonyAdaptiveLayout.isShortLandscape(widthVp, heightVp)) {
      return Math.max(188, Math.round(heightVp * 0.50));
    }
    if (HarmonyAdaptiveLayout.isFoldInnerSquare(widthVp, heightVp)) {
      return Math.max(380, Math.min(440, Math.round(heightVp * 0.50)));
    }
    if (widthVp >= 1080 && heightVp >= 640) {
      return Math.max(420, Math.min(430, Math.round(heightVp * 0.48)));
    }
    if (widthVp >= GeneratedDesignTokens.BREAKPOINT_TABLET_SPLIT_VP && heightVp >= 480) {
      return Math.max(420, Math.min(460, Math.round(heightVp * 0.52)));
    }
    return Math.max(420, Math.min(480, Math.round(heightVp * 0.52)));
  }

  /** 1:1 音乐方形专辑网格列模板（`>=1040` 6 列、`>=780` 5 列、`>=660` 4 列、`>=480` 3 列、其余 2 列，支持大字体降列）。 */
  static albumGridColumns(widthVp: number, fontScale: number = 1.0): string {
    let cols = 2;
    if (widthVp >= 1040) {
      cols = 6;
    } else if (widthVp >= 780) {
      cols = 5;
    } else if (widthVp >= 660) {
      cols = 4;
    } else if (widthVp >= 480) {
      cols = 3;
    }
    if (fontScale >= 1.35) {
      cols = Math.max(2, cols - 1);
    }
    const parts: string[] = [];
    for (let i = 0; i < cols; i++) {
      parts.push('1fr');
    }
    return parts.join(' ');
  }

  /** 卡片网格列数（基于扣除侧栏后的真实内容宽度：>= 600vp 且非超大字体时展开双列，其余单列）。 */
  static cardGridColumns(widthVp: number, fontScale: number = 1.0): number {
    if (fontScale >= 1.35) {
      return 1;
    }
    return widthVp >= GeneratedDesignTokens.BREAKPOINT_COMPACT_MAX_VP ? 2 : 1;
  }

  /** 卡片网格列模板字符串（宽屏 2 列，窄屏或大字体 1 列）。 */
  static cardGridTemplate(widthVp: number, fontScale: number = 1.0): string {
    return HarmonyAdaptiveLayout.cardGridColumns(widthVp, fontScale) >= 2 ? '1fr 1fr' : '1fr';
  }

  /**
   * 自适应半屏弹窗高度档位：
   * 矮横屏或外屏方屏（`heightVp < 500`）直接展开 `SheetSize.LARGE`，避免 `MEDIUM` 仅剩狭缝。
   */
  static adaptiveSheetDetents(heightVp: number, allowMedium: boolean = true): HarmonySheetDetents {
    if (!allowMedium || (heightVp > 0 && heightVp < 500)) {
      return [SheetSize.LARGE];
    }
    return [SheetSize.MEDIUM, SheetSize.LARGE];
  }

  /** 宽屏（`>=680vp`）弹层优先采用居中模态 `SheetType.CENTER`，避免依附于 `0x0` 锚点的跟手气泡错位。 */
  static sheetPreferType(widthVp: number): SheetType {
    return widthVp >= GeneratedDesignTokens.BREAKPOINT_WIDE_VP ? SheetType.CENTER : SheetType.BOTTOM;
  }
}
