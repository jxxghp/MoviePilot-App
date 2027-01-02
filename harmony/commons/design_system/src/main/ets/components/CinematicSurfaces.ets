import { GeneratedDesignTokens } from '../tokens/GeneratedTokens';
import { HarmonyAppearanceStore } from '../store/AppearanceStore';
import { harmonyText, HARMONY_LOCALE_OPTIONS, HarmonyLocaleOption } from '../store/HarmonyAppLanguage';
import { HarmonyAdaptiveLayout } from './AdaptiveBreakpoints';
import {
  HarmonyMotionTokens,
  HarmonySurfaceModifier,
  HarmonySurfaceRole,
  HarmonyThemeColors
} from './HarmonyDynamicLight';

/**
 * 鸿蒙原生 4 大主导航目标：
 * 发现 · 片库 · 订阅 · 我的（手机底部采用 4+1 分离式圆角悬浮动态光感胶囊栏，折叠屏/平板自动切换为左侧竖向侧栏）。
 */
export type HarmonyMainTab = 'discover' | 'library' | 'subscribe' | 'dashboard';

/** 手机和宽屏共用导航词条，保持面向辅助功能和可见标签的一致性。 */
function harmonyMainTabLabel(tab: HarmonyMainTab, locale: string, context: UIContext): string {
  if (tab === 'discover') { return harmonyText(locale, context, '发现'); }
  if (tab === 'library') { return harmonyText(locale, context, '片库'); }
  if (tab === 'subscribe') { return harmonyText(locale, context, '订阅'); }
  return harmonyText(locale, context, '我的');
}

/** 使用同一语种读出名称和选中状态。 */
function harmonyMainTabAccessibility(tab: HarmonyMainTab, selected: HarmonyMainTab, locale: string, context: UIContext): string {
  const title = harmonyMainTabLabel(tab, locale, context);
  return selected === tab ? harmonyText(locale, context, '%@，已选中', title) : title;
}

export function mpPrimaryText(isDark: boolean): string {
  return HarmonyThemeColors.primaryText(isDark);
}

export function mpSecondaryText(isDark: boolean): string {
  return HarmonyThemeColors.secondaryText(isDark);
}

export function mpMutedText(isDark: boolean): string {
  return HarmonyThemeColors.mutedText(isDark);
}

/** 计算给定 sRGB 十六进制颜色的相对亮度（0~1），解析失败返回 0。 */
function srgbRelativeLuminance(hex: string): number {
  const clean = hex.trim().replace(/^#/, '');
  const rgb = clean.length === 8 ? clean.substring(2) : clean;
  if (rgb.length !== 6) {
    return 0;
  }
  const rRaw = parseInt(rgb.substring(0, 2), 16);
  const gRaw = parseInt(rgb.substring(2, 4), 16);
  const bRaw = parseInt(rgb.substring(4, 6), 16);
  if (Number.isNaN(rRaw) || Number.isNaN(gRaw) || Number.isNaN(bRaw)) {
    return 0;
  }
  const toLinear = (channel: number): number => {
    const s = channel / 255.0;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * toLinear(rRaw) + 0.7152 * toLinear(gRaw) + 0.0722 * toLinear(bRaw);
}

/**
 * 计算强调色实底上的可读前景色：
 * 按 WCAG sRGB 相对亮度判定，高亮度强调色（relative luminance > 0.45）返回深炭色 `#0C1018`，否则返回纯白 `#FFFFFF`。
 */
export function mpOnAccentText(accentHex: string): string {
  return srgbRelativeLuminance(accentHex) > 0.45 ? '#0C1018' : '#FFFFFF';
}

/** 将浅色模式下亮度过高的柔色按比例压暗，确保在纯白底上满足 WCAG AA（>= 4.5:1）对比度。 */
function darkenHexForLightSurface(hex: string): string {
  const clean = hex.trim().replace(/^#/, '');
  const rgb = clean.length === 8 ? clean.substring(2) : clean;
  if (rgb.length !== 6) {
    return hex;
  }
  const r0 = parseInt(rgb.substring(0, 2), 16);
  const g0 = parseInt(rgb.substring(2, 4), 16);
  const b0 = parseInt(rgb.substring(4, 6), 16);
  if (Number.isNaN(r0) || Number.isNaN(g0) || Number.isNaN(b0)) {
    return hex;
  }
  // WCAG AA on #FFFFFF: (1 + 0.05) / (L + 0.05) >= 4.5 => L <= 0.1833
  if (srgbRelativeLuminance(hex) <= 0.18) {
    return `#${rgb.toUpperCase()}`;
  }
  const toHex = (v: number): string => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0').toUpperCase();
  let factor = 0.85;
  while (factor >= 0.25) {
    const candidate = `#${toHex(r0 * factor)}${toHex(g0 * factor)}${toHex(b0 * factor)}`;
    if (srgbRelativeLuminance(candidate) <= 0.175) {
      return candidate;
    }
    factor -= 0.08;
  }
  return `#${toHex(r0 * 0.25)}${toHex(g0 * 0.25)}${toHex(b0 * 0.25)}`;
}

/**
 * 鸿蒙原生画布背景（`CinematicAmbientGradient`）：
 * 采用鸿蒙专属色系的分层深/浅画布，开启「顶部光感微光」时呈现克制柔和的鸿蒙顶部氛围光。
 */
@Component
export struct CinematicAmbientGradient {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PALETTE_ID) paletteId: string = 'harmony_blue';
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_ANIMATE_BG) animateBg: boolean = true;

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(HarmonyThemeColors.canvas(this.isDark, this.paletteId, this.pureBlack))
        .expandSafeArea(
          [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
          [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END]
        )

      if (this.animateBg && !(this.isDark && this.pureBlack)) {
        Column()
          .width('100%')
          .height(340)
          .linearGradient({
            angle: 180,
            colors: this.isDark
              ? HarmonyAppearanceStore.paletteById(this.paletteId).glowStopsDark
              : HarmonyAppearanceStore.paletteById(this.paletteId).glowStopsLight
          })
          .opacity(this.isDark ? 0.55 : 0.72)
          .position({ top: 0, left: 0 })
          .expandSafeArea(
            [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
            [SafeAreaEdge.TOP, SafeAreaEdge.START, SafeAreaEdge.END]
          )
      }
    }
    .width('100%')
    .height('100%')
    .expandSafeArea(
      [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
      [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END]
    )
    .hitTestBehavior(HitTestMode.None)
  }
}

/** 只保留可见卡片的窗口坐标，同一帧的多个布局变化合并发送。 */
export class PetCardEdge implements AttributeModifier<CommonAttribute> {
  private static nextId: number = 0;
  private static rows: Map<number, number[]> = new Map<number, number[]>();
  private static timer: number = -1;
  static listener: (() => void) | null = null;
  private id: number = ++PetCardEdge.nextId;
  private visible: boolean = false;
  private row: number[] = [];

  /** 用于没有独立组件实例的横向媒体卡片。 */
  applyNormalAttribute(instance: CommonAttribute): void {
    instance.onAreaChange((_old: Area, area: Area) => { this.measure(area); });
    instance.onVisibleAreaChange([0], (visible: boolean) => { this.setVisible(visible); });
    instance.onDisAppear(() => { this.setVisible(false); });
  }

  static snapshot(): number[][] {
    return Array.from(PetCardEdge.rows.values());
  }

  measure(area: Area): void {
    this.row = [this.id, Number(area.globalPosition.x), Number(area.globalPosition.y), Number(area.width), Number(area.height)];
    this.publish();
  }

  setVisible(visible: boolean): void {
    this.visible = visible;
    this.publish();
  }

  private publish(): void {
    if (this.visible && this.row.length > 0) {
      PetCardEdge.rows.set(this.id, this.row);
    } else {
      PetCardEdge.rows.delete(this.id);
    }
    if (PetCardEdge.listener && PetCardEdge.timer === -1) {
      PetCardEdge.timer = setTimeout(() => {
        PetCardEdge.timer = -1;
        PetCardEdge.listener?.();
      }, 16);
    }
  }
}

/**
 * 鸿蒙原生分层卡片容器（`CinematicPanel`）：
 * 通过 `HarmonySurfaceModifier` 自动分级适配 HarmonyOS 7 动态光感、HarmonyOS 6 点光源与低版本分层表面。
 */
@Component
export struct CinematicPanel {
  private petEdge: PetCardEdge = new PetCardEdge();
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PALETTE_ID) paletteId: string = 'harmony_blue';
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @Prop panelPadding: number = GeneratedDesignTokens.PANEL_PADDING_VP;
  @Prop cornerRadius: number = 18;
  @Prop surfaceRole: HarmonySurfaceRole = 'card';
  @Prop interactive: boolean = false;
  @BuilderParam content: () => void = this.defaultBuilder;

  @Builder
  defaultBuilder() {}

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .padding(this.panelPadding)
    .onAreaChange((_old: Area, area: Area) => { this.petEdge.measure(area); })
    .onVisibleAreaChange([0], (visible: boolean) => { this.petEdge.setVisible(visible); })
    .onDisAppear(() => { this.petEdge.setVisible(false); })
    .borderRadius(this.cornerRadius)
    .attributeModifier(new HarmonySurfaceModifier(
      this.isDark,
      this.surfaceRole,
      this.cornerRadius,
      this.accentHex,
      this.interactive,
      this.dynamicLight,
      this.pureBlack
    ))
    .hoverEffect(this.interactive ? HoverEffect.Highlight : HoverEffect.None)
  }
}

/**
 * 鸿蒙原生顶部状态栏渐进模糊与柔光遮罩：
 * 随 `visibilityProgress`（如 `scrollOffsetY / 150`）平滑插值，向下自然衰减至完全透明，无生硬底边遮挡海报。
 */
@Component
export struct NativeTopStatusBarBlur {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PALETTE_ID) paletteId: string = 'harmony_blue';
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTopVp: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @Prop visibilityProgress: number = 1.0;
  @Prop veilHeight: number = 92;

  private clampedProgress(): number {
    return Math.max(0, Math.min(1, this.visibilityProgress));
  }

  private baseCanvasHex(): string {
    return HarmonyThemeColors.canvas(this.isDark, this.paletteId, this.pureBlack);
  }

  private effectiveVeilHeight(): number {
    const compact = this.windowHeightVp > 0 && this.windowHeightVp < 480;
    const dynamicHeight = Math.max(10, this.safeTopVp) + (compact ? 44 : 54);
    return Math.max(48, Math.min(this.veilHeight, dynamicHeight));
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column()
        .width('100%')
        .height(this.effectiveVeilHeight())
        .linearGradientBlur(26 * this.clampedProgress(), {
          fractionStops: [[1, 0], [0.68, 0.48], [0.22, 0.80], [0, 1]],
          direction: GradientDirection.Bottom
        })
        .expandSafeArea(
          [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
          [SafeAreaEdge.TOP, SafeAreaEdge.START, SafeAreaEdge.END]
        )

      Column()
        .width('100%')
        .height(this.effectiveVeilHeight())
        .linearGradient({
          angle: 180,
          colors: [
            [HarmonyAppearanceStore.withAlpha(this.baseCanvasHex(), 'DC'), 0.0],
            [HarmonyAppearanceStore.withAlpha(this.baseCanvasHex(), '9E'), 0.36],
            [HarmonyAppearanceStore.withAlpha(this.baseCanvasHex(), '42'), 0.72],
            ['#00000000', 1.0]
          ]
        })
        .opacity(this.clampedProgress())
        .expandSafeArea(
          [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
          [SafeAreaEdge.TOP, SafeAreaEdge.START, SafeAreaEdge.END]
        )
    }
    .width('100%')
    .height(this.effectiveVeilHeight())
    .hitTestBehavior(HitTestMode.None)
    .expandSafeArea(
      [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
      [SafeAreaEdge.TOP, SafeAreaEdge.START, SafeAreaEdge.END]
    )
  }
}

/**
 * 鸿蒙二级页面标题栏（类似 iOS 顶部左右侧悬浮圆钮布局：左侧圆形返回键 + 标题 + 右侧 1~2 个圆形操作键或主胶囊动作）。
 */
@Component
export struct NativeBackHeader {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTopVp: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @Prop title: string = '';
  @Prop showBack: boolean = true;
  @Prop backAccessibility: string = '返回上一级';
  @Prop subtitle: string = '';
  @Prop trailingText: string = '';
  @Prop trailingPrimary: boolean = false;
  @Prop trailingSymbol: string = '';
  @Prop trailingAccessibility: string = '操作';
  @Prop secondarySymbol: string = '';
  @Prop secondaryAccessibility: string = '更多操作';
  /** 宽屏下顶栏内容的最大宽度（vp，> 0 时与页面正文居中对齐）。 */
  @Prop contentMaxWidth: number = 0;
  @Prop hasCustomTrailing: boolean = false;
  @BuilderParam trailingBuilder: () => void = this.emptyTrailingBuilder;
  onBack: () => void = () => {};
  onTrailingClick: () => void = () => {};
  onSecondaryClick: () => void = () => {};

  @Builder
  emptyTrailingBuilder() {}

  private isCompact(): boolean {
    return this.windowHeightVp > 0 && this.windowHeightVp < 480;
  }

  build() {
    Column() {
      Row({ space: 10 }) {
      if (this.showBack) {
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.chevron_backward'))
          .fontSize(this.isCompact() ? 18 : 20)
          .fontColor([mpPrimaryText(this.isDark)])
      }
      .width(this.isCompact() ? 36 : 40)
      .height(this.isCompact() ? 36 : 40)
      .responseRegion(this.isCompact()
        ? { x: -6, y: -6, width: 48, height: 48 }
        : { x: -4, y: -4, width: 48, height: 48 })
      .backgroundColor(Color.Transparent)
      .attributeModifier(new HarmonySurfaceModifier(
        this.isDark,
        'pill',
        this.isCompact() ? 18 : 20,
        this.accentHex,
        true,
        this.dynamicLight
      ))
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityText(harmonyText(this.locale, this.getUIContext(), this.backAccessibility))
      .onClick(() => this.onBack())
      }

      Column({ space: 1 }) {
        Text(this.title)
          .fontSize(this.isCompact()
            ? GeneratedDesignTokens.FONT_SUBPAGE_TITLE_COMPACT_FP
            : GeneratedDesignTokens.FONT_SUBPAGE_TITLE_FP)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(GeneratedDesignTokens.FONT_CAPTION_FP)
            .fontColor(mpSecondaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.secondarySymbol.length > 0) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r(this.secondarySymbol))
            .fontSize(this.isCompact() ? 17 : 19)
            .fontColor([mpPrimaryText(this.isDark)])
        }
        .width(this.isCompact() ? 36 : 40)
        .height(this.isCompact() ? 36 : 40)
        .responseRegion(this.isCompact()
          ? { x: -6, y: -6, width: 48, height: 48 }
          : { x: -4, y: -4, width: 48, height: 48 })
        .backgroundColor(Color.Transparent)
        .attributeModifier(new HarmonySurfaceModifier(
          this.isDark,
          'pill',
          this.isCompact() ? 18 : 20,
          this.accentHex,
          true,
          this.dynamicLight
        ))
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText(harmonyText(this.locale, this.getUIContext(), this.secondaryAccessibility))
        .onClick(() => this.onSecondaryClick())
      }

      if (this.hasCustomTrailing) {
        this.trailingBuilder()
      } else if (this.trailingSymbol.length > 0) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r(this.trailingSymbol))
            .fontSize(this.isCompact() ? 17 : 19)
            .fontColor([mpPrimaryText(this.isDark)])
        }
        .width(this.isCompact() ? 36 : 40)
        .height(this.isCompact() ? 36 : 40)
        .responseRegion(this.isCompact()
          ? { x: -6, y: -6, width: 48, height: 48 }
          : { x: -4, y: -4, width: 48, height: 48 })
        .backgroundColor(Color.Transparent)
        .attributeModifier(new HarmonySurfaceModifier(
          this.isDark,
          'pill',
          this.isCompact() ? 18 : 20,
          this.accentHex,
          true,
          this.dynamicLight
        ))
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText(harmonyText(this.locale, this.getUIContext(), this.trailingAccessibility))
        .onClick(() => this.onTrailingClick())
      } else if (this.trailingText.length > 0) {
        Button(this.trailingText)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.trailingPrimary ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark))
          .constraintSize({ minHeight: this.isCompact() ? 34 : 38 })
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
          .borderRadius(this.isCompact() ? 17 : 19)
          .backgroundColor(this.trailingPrimary ? this.accentHex : Color.Transparent)
          .attributeModifier(this.trailingPrimary
            ? undefined
            : new HarmonySurfaceModifier(
              this.isDark,
              'pill',
              this.isCompact() ? 17 : 19,
              this.accentHex,
              true,
              this.dynamicLight
            ))
          .hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.onTrailingClick())
      }
      }
      .width('100%')
      .constraintSize(this.contentMaxWidth > 0 ? { maxWidth: this.contentMaxWidth } : {})
      .padding({
        left: 16,
        right: 16,
        top: Math.max(10, this.safeTopVp + 4),
        bottom: this.isCompact() ? 4 : 8
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}

/**
 * 鸿蒙一级主页面标题栏（类似 iOS 顶部大标题 + 右侧悬浮光感图标组，最多支持 3 个操作圆钮）。
 */
@Component
export struct HarmonyPageHeader {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTopVp: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop centerTitle: boolean = false;
  @Prop leadingPrimarySymbol: string = '';
  @Prop leadingPrimaryAccessibility: string = '左侧操作';
  @Prop leadingSecondarySymbol: string = '';
  @Prop leadingSecondaryAccessibility: string = '左侧快捷操作';
  @Prop primarySymbol: string = '';
  @Prop primaryAccessibility: string = '操作';
  @Prop secondarySymbol: string = '';
  @Prop secondaryAccessibility: string = '快捷操作';
  @Prop tertiarySymbol: string = '';
  @Prop tertiaryAccessibility: string = '通知';
  /** 宽屏下顶栏内容的最大宽度（vp，> 0 时与页面正文居中对齐）。 */
  @Prop contentMaxWidth: number = 0;
  @Prop hasCustomTrailing: boolean = false;
  @BuilderParam trailingBuilder: () => void = this.emptyTrailingBuilder;
  onLeadingPrimaryClick: () => void = () => {};
  onLeadingSecondaryClick: () => void = () => {};
  onPrimaryClick: () => void = () => {};
  onSecondaryClick: () => void = () => {};
  onTertiaryClick: () => void = () => {};

  @Builder
  emptyTrailingBuilder() {}

  /** 窗口高度较小时使用紧凑标题和操作按钮。 */
  private isCompact(): boolean {
    return this.windowHeightVp > 0 && this.windowHeightVp < 480;
  }

  /** 构建统一尺寸的圆形标题栏操作按钮。 */
  @Builder
  private circleActionBtn(symbolName: string, a11yText: string, onTap: () => void) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r(symbolName))
        .fontSize(this.isCompact() ? 17 : 19)
        .fontColor([mpPrimaryText(this.isDark)])
    }
    .width(this.isCompact() ? 36 : 40)
    .height(this.isCompact() ? 36 : 40)
    .responseRegion(this.isCompact()
      ? { x: -6, y: -6, width: 48, height: 48 }
      : { x: -4, y: -4, width: 48, height: 48 })
    .backgroundColor(Color.Transparent)
    .attributeModifier(new HarmonySurfaceModifier(
      this.isDark,
      'pill',
      this.isCompact() ? 18 : 20,
      this.accentHex,
      true,
      this.dynamicLight
    ))
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(harmonyText(this.locale, this.getUIContext(), a11yText))
    .onClick(() => onTap())
  }

  /** 将标题放在操作行中央或随操作行排列。 */
  build() {
    Column() {
      if (this.centerTitle) {
        Stack({ alignContent: Alignment.Center }) {
          Row({ space: 8 }) {
            if (this.leadingPrimarySymbol.length > 0) {
              this.circleActionBtn(this.leadingPrimarySymbol, this.leadingPrimaryAccessibility, () => this.onLeadingPrimaryClick())
            }
            if (this.leadingSecondarySymbol.length > 0) {
              this.circleActionBtn(this.leadingSecondarySymbol, this.leadingSecondaryAccessibility, () => this.onLeadingSecondaryClick())
            }
            Blank().layoutWeight(1)
            if (this.tertiarySymbol.length > 0) {
              this.circleActionBtn(this.tertiarySymbol, this.tertiaryAccessibility, () => this.onTertiaryClick())
            }
            if (this.secondarySymbol.length > 0) {
              this.circleActionBtn(this.secondarySymbol, this.secondaryAccessibility, () => this.onSecondaryClick())
            }
            if (this.hasCustomTrailing) {
              this.trailingBuilder()
            } else if (this.primarySymbol.length > 0) {
              this.circleActionBtn(this.primarySymbol, this.primaryAccessibility, () => this.onPrimaryClick())
            }
          }
          .width('100%')

          Column({ space: 2 }) {
            Text(this.title)
              .fontSize(this.isCompact()
                ? GeneratedDesignTokens.FONT_SUBPAGE_TITLE_COMPACT_FP
                : GeneratedDesignTokens.FONT_SUBPAGE_TITLE_FP)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.subtitle.length > 0 && !this.isCompact()) {
              Text(this.subtitle)
                .fontSize(GeneratedDesignTokens.FONT_CAPTION_FP)
                .fontColor(mpSecondaryText(this.isDark))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .padding({ left: 96, right: 96 })
          .alignItems(HorizontalAlign.Center)
          // 居中标题的留白会覆盖次要按钮，让点击继续交给下方的操作行。
          .hitTestBehavior(HitTestMode.None)
        }
        .width('100%')
        .constraintSize(this.contentMaxWidth > 0 ? { maxWidth: this.contentMaxWidth } : {})
        .padding({
          left: 16,
          right: 16,
          top: Math.max(10, this.safeTopVp + 4),
          bottom: this.isCompact() ? 4 : 8
        })
      } else {
        Row({ space: 8 }) {
          if (this.leadingPrimarySymbol.length > 0) {
            this.circleActionBtn(this.leadingPrimarySymbol, this.leadingPrimaryAccessibility, () => this.onLeadingPrimaryClick())
          }
          if (this.leadingSecondarySymbol.length > 0) {
            this.circleActionBtn(this.leadingSecondarySymbol, this.leadingSecondaryAccessibility, () => this.onLeadingSecondaryClick())
          }

          Column({ space: 2 }) {
            Text(this.title)
              .fontSize(this.isCompact()
                ? GeneratedDesignTokens.FONT_PAGE_TITLE_COMPACT_FP
                : GeneratedDesignTokens.FONT_PAGE_TITLE_FP)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.subtitle.length > 0) {
              Text(this.subtitle)
                .fontSize(GeneratedDesignTokens.FONT_CAPTION_FP)
                .fontColor(mpSecondaryText(this.isDark))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.tertiarySymbol.length > 0) {
            this.circleActionBtn(this.tertiarySymbol, this.tertiaryAccessibility, () => this.onTertiaryClick())
          }

          if (this.secondarySymbol.length > 0) {
            this.circleActionBtn(this.secondarySymbol, this.secondaryAccessibility, () => this.onSecondaryClick())
          }

          if (this.hasCustomTrailing) {
            this.trailingBuilder()
          } else if (this.primarySymbol.length > 0) {
            this.circleActionBtn(this.primarySymbol, this.primaryAccessibility, () => this.onPrimaryClick())
          }
        }
        .width('100%')
        .constraintSize(this.contentMaxWidth > 0 ? { maxWidth: this.contentMaxWidth } : {})
        .padding({
          left: 16,
          right: 16,
          top: Math.max(10, this.safeTopVp + 4),
          bottom: this.isCompact() ? 4 : 8
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}

/**
 * 统一大胶囊分页栏（用于媒体库、探索、全局搜索、订阅、插件中心/详情与词表等所有平级分页，视觉高度一致）：
 * - 选中项呈现品牌主色大胶囊 + 底部精致短指示条；
 * - 支持平分等宽与横向滚动（并在选中索引变化时自动滚入视野）。
 */
@Component
export struct HarmonyPillTabBar {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @Prop tabs: string[] = [];
  @Prop @Watch('onSelectedChanged') selectedIndex: number = 0;
  @Prop scrollable: boolean = false;
  onSelect: (index: number) => void = () => {};
  private tabScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    if (this.scrollable && this.selectedIndex > 0) {
      setTimeout(() => { this.onSelectedChanged(); }, 60);
    }
  }

  onSelectedChanged(): void {
    if (this.scrollable && this.selectedIndex >= 0) {
      try {
        const approxOffset = Math.max(0, this.selectedIndex * 106 - 48);
        this.tabScroller.scrollTo({ xOffset: approxOffset, yOffset: 0, animation: { duration: 220, curve: Curve.EaseOut } });
      } catch {
        // ignore if scroller not attached
      }
    }
  }

  @Builder
  pillButton(label: string, idx: number, equalWidth: boolean) {
    Column({ space: 5 }) {
      Row() {
        Text(label)
          .fontSize(GeneratedDesignTokens.PILL_TAB_FONT_FP)
          .fontWeight(this.selectedIndex === idx ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.selectedIndex === idx ? mpOnAccentText(this.accentHex) : mpSecondaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width(equalWidth ? '100%' : undefined)
      .constraintSize({ minHeight: GeneratedDesignTokens.PILL_TAB_MIN_HEIGHT_VP })
      .padding({
        left: equalWidth ? 8 : GeneratedDesignTokens.PILL_TAB_PAD_H_VP,
        right: equalWidth ? 8 : GeneratedDesignTokens.PILL_TAB_PAD_H_VP,
        top: GeneratedDesignTokens.PILL_TAB_PAD_V_VP,
        bottom: GeneratedDesignTokens.PILL_TAB_PAD_V_VP
      })
      .justifyContent(FlexAlign.Center)
      .borderRadius(GeneratedDesignTokens.PILL_TAB_RADIUS_VP)
      .backgroundColor(this.selectedIndex === idx ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
      .border({
        width: this.selectedIndex === idx ? 0 : 0.65,
        color: this.selectedIndex === idx ? Color.Transparent : HarmonyThemeColors.borderSubtle(this.isDark),
        radius: GeneratedDesignTokens.PILL_TAB_RADIUS_VP
      })
      .animation({ duration: HarmonyMotionTokens.DURATION_SHORT, curve: HarmonyMotionTokens.CURVE_STANDARD })
      .hoverEffect(HoverEffect.Highlight)
      .focusable(true)
      .stateStyles({
        normal: {
          .outline({ width: 0, color: Color.Transparent })
        },
        focused: {
          .outline({ width: 2, color: this.accentHex, radius: 21 })
        }
      })
      .accessibilitySelected(this.selectedIndex === idx)
      .accessibilityText(`${label}${this.selectedIndex === idx ? '，已选中' : ''}`)
      .onClick(() => this.onSelect(idx))
    }
    .layoutWeight(equalWidth ? 1 : 0)
    .alignItems(HorizontalAlign.Center)
  }

  /** 约束非滚动一级胶囊栏合理最大宽度，避免手机/平板宽屏将 2-3 个页签横向整行拉满。 */
  private compactBarMaxWidthVp(): number {
    const count = Math.max(1, this.tabs.length);
    return Math.min(520, Math.max(240, count * 124 + Math.max(0, count - 1) * 8));
  }

  build() {
    if (this.scrollable) {
      Scroll(this.tabScroller) {
        Row({ space: 10 }) {
          ForEach(this.tabs, (label: string, idx: number) => {
            this.pillButton(label, idx, false)
          }, (label: string, idx: number) => `${idx}_${label}`)
        }
        .padding({ left: 16, right: 16 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)
    } else {
      Row() {
        Row({ space: 8 }) {
          ForEach(this.tabs, (label: string, idx: number) => {
            this.pillButton(label, idx, true)
          }, (label: string, idx: number) => `${idx}_${label}`)
        }
        .width('100%')
        .constraintSize({ maxWidth: this.compactBarMaxWidthVp() })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ left: 16, right: 16 })
    }
  }
}

/**
 * 鸿蒙规范互斥模式分段控制器（对标 ArkUI `SegmentButton`）。
 */
@Component
export struct HarmonySegmentedSwitch {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @Prop options: string[] = [];
  @Prop selectedIndex: number = 0;
  onSelect: (index: number) => void = () => {};

  /** 分段控制器同样约束合理最大宽度，避免宽屏被整行拉满。 */
  private compactSegmentMaxWidthVp(): number {
    const count = Math.max(1, this.options.length);
    return Math.min(480, Math.max(240, count * 116));
  }

  build() {
    Row() {
      Row({ space: 2 }) {
        ForEach(this.options, (label: string, idx: number) => {
          Row() {
            Text(label)
              .fontSize(GeneratedDesignTokens.SEGMENTED_FONT_FP)
              .fontWeight(this.selectedIndex === idx ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(this.selectedIndex === idx ? mpOnAccentText(this.accentHex) : mpSecondaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .constraintSize({ minHeight: GeneratedDesignTokens.SEGMENTED_MIN_HEIGHT_VP })
          .padding({ left: 6, right: 6, top: 5, bottom: 5 })
          .justifyContent(FlexAlign.Center)
          .borderRadius(18)
          .backgroundColor(this.selectedIndex === idx ? this.accentHex : Color.Transparent)
          .animation({ duration: HarmonyMotionTokens.DURATION_SHORT, curve: HarmonyMotionTokens.CURVE_STANDARD })
          .hoverEffect(HoverEffect.Highlight)
          .focusable(true)
          .stateStyles({
            normal: {
              .outline({ width: 0, color: Color.Transparent })
            },
            focused: {
              .outline({ width: 2, color: this.accentHex, radius: 19 })
            }
          })
          .accessibilitySelected(this.selectedIndex === idx)
          .accessibilityText(`${label}${this.selectedIndex === idx ? '，已选中' : ''}`)
          .onClick(() => this.onSelect(idx))
        })
      }
      .width('100%')
      .constraintSize({ maxWidth: this.compactSegmentMaxWidthVp() })
      .padding(3)
      .borderRadius(22)
      .clip(true)
      .attributeModifier(new HarmonySurfaceModifier(this.isDark, 'pill', 22, this.accentHex, true, this.dynamicLight))
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }
}

/**
 * 类似 iOS 的底部弹层统一顶栏（左侧取消、居中标题、右侧品牌色确认/恢复胶囊）。
 */
@Component
export struct HarmonySheetHeader {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop title: string = '';
  @Prop cancelText: string = '取消';
  @Prop actionText: string = '';
  @Prop actionEnabled: boolean = true;
  @Prop actionSecondary: boolean = false;
  onCancel: () => void = () => {};
  onAction: () => void = () => {};

  build() {
    Row() {
      if (this.cancelText.length > 0) {
        Row() {
          Text(this.cancelText)
            .fontSize(14)
            .fontColor(mpSecondaryText(this.isDark))
        }
        .constraintSize({ minHeight: 40, minWidth: 48 })
        .padding({ top: 6, bottom: 6, right: 12 })
        .justifyContent(FlexAlign.Start)
        .alignItems(VerticalAlign.Center)
        .accessibilityText(this.cancelText)
        .onClick(() => this.onCancel())
      }
      Text(this.title)
        .fontSize(GeneratedDesignTokens.FONT_SHEET_TITLE_FP)
        .fontWeight(FontWeight.Bold)
        .fontColor(mpPrimaryText(this.isDark))
        .textAlign(this.cancelText.length > 0 ? TextAlign.Center : TextAlign.Start)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.actionText.length > 0) {
        Button(this.actionText)
          .constraintSize({ minHeight: 34 })
          .padding({ left: 14, right: 14, top: 6, bottom: 6 })
          .borderRadius(17)
          .fontSize(GeneratedDesignTokens.FONT_SUBHEAD_FP)
          .fontWeight(this.actionSecondary ? FontWeight.Medium : FontWeight.Bold)
          .fontColor(this.actionSecondary
            ? mpPrimaryText(this.isDark)
            : (this.actionEnabled ? mpOnAccentText(this.accentHex) : mpSecondaryText(this.isDark)))
          .backgroundColor(this.actionSecondary
            ? HarmonyThemeColors.chipFill(this.isDark)
            : (this.actionEnabled ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark)))
          .border(this.actionSecondary
            ? { width: 0.7, color: HarmonyThemeColors.borderSubtle(this.isDark), radius: 17 }
            : { width: 0, color: Color.Transparent })
          .enabled(this.actionEnabled)
          .onClick(() => this.onAction())
      } else if (this.cancelText.length > 0) {
        Blank().width(44)
      }
    }
    .width('100%')
    .padding({ bottom: 4 })
  }
}

/** 二级页面纵向滚动事件载荷，供主壳按当前活动路由精确隔离并驱动底栏折叠。 */
export interface HarmonyBottomNavScrollEvent {
  routeKey: string;
  deltaY: number;
  isUserDrag: boolean;
  isFling: boolean;
  offsetY?: number;
}

/** 二级页面滚动边界类型。 */
export type HarmonyBottomNavScrollBoundary = 'start' | 'end';

/** 主壳订阅二级页面滚动与边界事件的监听器契约。 */
export interface HarmonyBottomNavScrollListener {
  onScrollDelta: (event: HarmonyBottomNavScrollEvent) => void;
  onReachBoundary: (routeKey: string, boundary: HarmonyBottomNavScrollBoundary) => void;
}

/**
 * 二级页面底部导航滚动桥接通道：
 * 保留底栏的二级页面向主壳上报主列表的增量滚动与顶底边界，主壳严格校验 `routeKey === currentRoute()` 后才更新折叠态，
 * 避免后台保活页面或嵌套子列表串扰前台导航栏。
 */
export class HarmonyBottomNavScrollBridge {
  private static listener: HarmonyBottomNavScrollListener | null = null;

  /** 注册主壳滚动监听器。 */
  static register(listener: HarmonyBottomNavScrollListener): void {
    HarmonyBottomNavScrollBridge.listener = listener;
  }

  /** 注销主壳滚动监听器。 */
  static unregister(listener: HarmonyBottomNavScrollListener): void {
    if (HarmonyBottomNavScrollBridge.listener === listener) {
      HarmonyBottomNavScrollBridge.listener = null;
    }
  }

  /** 上报一次二级页面纵向增量滚动（向下浏览为正，向上回滚为负）。 */
  static reportScrollDelta(
    routeKey: string,
    deltaY: number,
    isUserDrag: boolean,
    isFling: boolean = false,
    offsetY?: number
  ): void {
    if (!HarmonyBottomNavScrollBridge.listener) {
      return;
    }
    HarmonyBottomNavScrollBridge.listener.onScrollDelta({
      routeKey: routeKey,
      deltaY: deltaY,
      isUserDrag: isUserDrag,
      isFling: isFling,
      offsetY: offsetY
    });
  }

  /** 上报二级页面到达滚动顶部或底部边界。 */
  static reportReachBoundary(routeKey: string, boundary: HarmonyBottomNavScrollBoundary): void {
    if (!HarmonyBottomNavScrollBridge.listener) {
      return;
    }
    HarmonyBottomNavScrollBridge.listener.onReachBoundary(routeKey, boundary);
  }
}

/**
 * 鸿蒙底部导航滚动折叠状态机（慢折叠、快展开、边界必展开）：
 * - 仅响应用户主动向下拖动（`isUserDrag = true`）且累计达到较高阈值（默认 56vp）才折叠，避免惯性下滑或弹簧回弹误折；
 * - 向上回滚（含松手后的惯性上滑）只需较小距离（默认 12vp）即快速展开；
 * - 抵达列表顶部（`offsetY <= 16` 或 `start` 边界）与底部（`end` 边界）时无条件展开；
 * - 手动点击展开后进入短暂防回吸冷却期，避免残余惯性再次收起。
 */
export class HarmonyBottomNavScrollTracker {
  private readonly collapseThresholdVp: number;
  private readonly expandThresholdVp: number;
  private readonly manualExpandCooldownMs: number;
  private lastOffsetY: number = 0;
  private hasBaseline: boolean = false;
  private accumulatedDelta: number = 0;
  private collapsed: boolean = false;
  private cooldownUntilMs: number = 0;

  constructor(
    collapseThresholdVp: number = 56,
    expandThresholdVp: number = 12,
    manualExpandCooldownMs: number = 350
  ) {
    this.collapseThresholdVp = collapseThresholdVp;
    this.expandThresholdVp = expandThresholdVp;
    this.manualExpandCooldownMs = manualExpandCooldownMs;
  }

  /** 重置累积位移与折叠状态；手动点击展开时可启用短暂冷却防止惯性回吸。 */
  reset(applyCooldown: boolean = false, nowMs: number = Date.now()): void {
    this.hasBaseline = false;
    this.lastOffsetY = 0;
    this.accumulatedDelta = 0;
    this.collapsed = false;
    this.cooldownUntilMs = applyCooldown ? nowMs + this.manualExpandCooldownMs : 0;
  }

  /** 抵达顶部或底部边界时立即展开底栏。 */
  onReachBoundary(_boundary: HarmonyBottomNavScrollBoundary): boolean {
    this.accumulatedDelta = 0;
    this.collapsed = false;
    return false;
  }

  /** 接收一帧增量滚动事件（向下浏览为正、向上回滚为负），返回更新后的折叠状态。 */
  onScrollDelta(
    deltaY: number,
    isUserDrag: boolean,
    isFling: boolean = false,
    offsetY?: number,
    nowMs: number = Date.now()
  ): boolean {
    if (offsetY !== undefined && offsetY <= 16) {
      this.accumulatedDelta = 0;
      this.collapsed = false;
      return false;
    }
    if (Math.abs(deltaY) < 0.5) {
      return this.collapsed;
    }
    if (deltaY < 0) {
      // 向上回滚（拖动或惯性上滑）快速展开；非拖动非惯性的弹簧回弹不强行改写展开态以外的状态
      if (!isUserDrag && !isFling) {
        return this.collapsed;
      }
      if (!this.collapsed) {
        this.accumulatedDelta = 0;
        return false;
      }
      if (this.accumulatedDelta > 0) {
        this.accumulatedDelta = 0;
      }
      this.accumulatedDelta += deltaY;
      if (this.accumulatedDelta <= -this.expandThresholdVp) {
        this.accumulatedDelta = 0;
        this.collapsed = false;
      }
      return this.collapsed;
    }
    // deltaY > 0：向下浏览，仅在主动拖拽且非冷却期才累计慢折叠
    if (this.collapsed) {
      this.accumulatedDelta = 0;
      return true;
    }
    if (!isUserDrag || nowMs < this.cooldownUntilMs) {
      this.accumulatedDelta = 0;
      return false;
    }
    if (this.accumulatedDelta < 0) {
      this.accumulatedDelta = 0;
    }
    this.accumulatedDelta += deltaY;
    if (this.accumulatedDelta >= this.collapseThresholdVp) {
      this.accumulatedDelta = 0;
      this.collapsed = true;
    }
    return this.collapsed;
  }

  /** 兼容绝对偏移量上报接口，内部复用慢折叠/快展开规则。 */
  onOffsetY(rawOffsetY: number, isUserDrag: boolean = true, nowMs: number = Date.now()): boolean {
    const offsetY = Math.max(0, rawOffsetY);
    if (offsetY <= 16) {
      this.lastOffsetY = offsetY;
      this.hasBaseline = true;
      this.accumulatedDelta = 0;
      this.collapsed = false;
      return false;
    }
    if (!this.hasBaseline) {
      this.lastOffsetY = offsetY;
      this.hasBaseline = true;
      return this.collapsed;
    }
    const delta = offsetY - this.lastOffsetY;
    this.lastOffsetY = offsetY;
    return this.onScrollDelta(delta, isUserDrag, !isUserDrag, offsetY, nowMs);
  }
}

/**
 * 鸿蒙底部 4+1 分离式圆角悬浮动态光感导航栏：
 * - 左侧圆角悬浮胶囊承载「发现 · 订阅 · 我的 · 更多」4 大主导航；
 * - 向下浏览滚动时左侧胶囊通过弹性动画收缩为左下角单一圆形按钮（显示当前页图标），回滚或轻点后恢复原状；
 * - 右侧独立悬浮圆形动态光感「搜索」按钮，与主胶囊共享一致材质与高度。
 */
@Component
export struct HarmonyBottomNavBar {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP) safeBottomVp: number = 16;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @Prop selectedTab: HarmonyMainTab = 'discover';
  @Prop searchSelected: boolean = false;
  @Prop @Watch('onCollapsedChanged') collapsed: boolean = false;
  @Prop userInitial: string = 'A';
  @Prop userAvatar: string = '';
  @Prop canDiscover: boolean = true;
  @Prop canLibrary: boolean = true;
  @Prop canSubscribe: boolean = true;
  @Prop canSearch: boolean = true;
  onTabClick: (tab: HarmonyMainTab) => void = () => {};
  onExpandClick: () => void = () => {};
  onSearchClick: () => void = () => {};

  @State private visualCollapsed: boolean = false;
  @State private containerWidthVp: number = 380;

  aboutToAppear(): void {
    this.visualCollapsed = this.collapsed;
  }

  private onCollapsedChanged(): void {
    if (this.visualCollapsed === this.collapsed) {
      return;
    }
    try {
      this.getUIContext().animateTo({
        curve: HarmonyMotionTokens.settleSpring()
      }, () => {
        this.visualCollapsed = this.collapsed;
      });
    } catch {
      this.visualCollapsed = this.collapsed;
    }
  }

  /** 按当前用户权限生成可见的主导航项目。 */
  private visibleTabs(): HarmonyMainTab[] {
    const tabs: HarmonyMainTab[] = [];
    if (this.canDiscover) { tabs.push('discover'); }
    if (this.canLibrary) { tabs.push('library'); }
    if (this.canSubscribe) { tabs.push('subscribe'); }
    tabs.push('dashboard');
    return tabs;
  }

  private tabSymbol(tab: HarmonyMainTab, active: boolean): string {
    if (tab === 'discover') { return active ? 'sys.symbol.TV_tv_fill' : 'sys.symbol.TV_tv'; }
    if (tab === 'library') { return 'sys.symbol.play_round_rectangle'; }
    if (tab === 'subscribe') { return active ? 'sys.symbol.bookmark_fill' : 'sys.symbol.bookmark'; }
    return 'sys.symbol.person_crop_circle';
  }

  private isCompact(): boolean {
    return (this.windowHeightVp > 0 && this.windowHeightVp < 480) ||
      HarmonyAdaptiveLayout.isCompactSquare(this.windowWidthVp, this.windowHeightVp);
  }

  private barHeightVp(): number {
    if (HarmonyAdaptiveLayout.isCompactSquare(this.windowWidthVp, this.windowHeightVp)) {
      return 50;
    }
    return this.isCompact() ? 54 : 60;
  }

  private gapVp(): number {
    return this.isCompact() ? 10 : 12;
  }

  private expandedCapsuleWidthVp(): number {
    const barH = this.barHeightVp();
    const searchReserve = this.canSearch ? barH + this.gapVp() : 0;
    return Math.max(barH, Math.min(460, this.containerWidthVp) - searchReserve);
  }

  private capsuleWidthVp(): number {
    return this.visualCollapsed ? this.barHeightVp() : this.expandedCapsuleWidthVp();
  }

  private isTabHighlighted(tab: HarmonyMainTab): boolean {
    return !this.searchSelected && this.selectedTab === tab;
  }

  @Builder
  private tabIconBuilder(tab: HarmonyMainTab, active: boolean) {
    if (tab === 'dashboard') {
      if (this.userAvatar.length > 0) {
        Image(this.userAvatar)
          .width(22)
          .height(22)
          .borderRadius(11)
          .objectFit(ImageFit.Cover)
          .border({
            width: active ? 1.8 : 0.8,
            color: active ? this.accentHex : HarmonyThemeColors.borderSubtle(this.isDark),
            radius: 11
          })
      } else {
        Text(this.userInitial)
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpOnAccentText(this.accentHex))
          .width(22)
          .height(22)
          .textAlign(TextAlign.Center)
          .borderRadius(11)
          .backgroundColor(this.accentHex)
      }
    } else {
      SymbolGlyph($r(this.tabSymbol(tab, active)))
        .fontSize(20)
        .fontColor([active ? this.accentHex : (this.isDark ? '#CCFFFFFF' : '#C4111827')])
    }
  }

  build() {
    Row() {
      Row() {
        Stack({ alignContent: Alignment.Center }) {
          Row({ space: 2 }) {
            ForEach(this.visibleTabs(), (tab: HarmonyMainTab) => {
              Column({ space: 2 }) {
                this.tabIconBuilder(tab, this.isTabHighlighted(tab))
                Text(harmonyMainTabLabel(tab, this.locale, this.getUIContext()))
                  .fontSize(GeneratedDesignTokens.NAV_LABEL_FONT_FP)
                  .fontWeight(this.isTabHighlighted(tab) ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.isTabHighlighted(tab) ? this.accentHex : (this.isDark ? '#CCFFFFFF' : '#C4111827'))
              }
              .layoutWeight(1)
              .constraintSize({ minHeight: this.isCompact() ? 44 : 50 })
              .justifyContent(FlexAlign.Center)
              .borderRadius(this.isCompact() ? 22 : 25)
              .backgroundColor(this.isTabHighlighted(tab)
                ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '3A' : '1E')
                : Color.Transparent)
              .border(this.isTabHighlighted(tab)
                ? {
                  width: 0.75,
                  color: HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '5A' : '32'),
                  radius: this.isCompact() ? 22 : 25
                }
                : { width: 0, color: Color.Transparent, radius: this.isCompact() ? 22 : 25 })
              .animation({ duration: HarmonyMotionTokens.DURATION_SHORT, curve: HarmonyMotionTokens.CURVE_STANDARD })
              .hoverEffect(HoverEffect.Highlight)
              .focusable(!this.visualCollapsed)
              .enabled(!this.visualCollapsed)
              .stateStyles({
                normal: {
                  .outline({ width: 0, color: Color.Transparent })
                },
                focused: {
                  .outline({ width: 2, color: this.accentHex, radius: this.isCompact() ? 22 : 25 })
                }
              })
              .accessibilitySelected(this.isTabHighlighted(tab))
              .accessibilityText(this.isTabHighlighted(tab)
                ? harmonyMainTabAccessibility(tab, this.selectedTab, this.locale, this.getUIContext())
                : harmonyMainTabLabel(tab, this.locale, this.getUIContext()))
              .onClick(() => this.onTabClick(tab))
            }, (tab: HarmonyMainTab) => tab)
          }
          .width('100%')
          .height('100%')
          .padding({ left: 5, right: 5 })
          .opacity(this.visualCollapsed ? 0 : 1)
          .scale({
            x: this.visualCollapsed ? 0.92 : 1,
            y: this.visualCollapsed ? 0.92 : 1
          })
          .hitTestBehavior(this.visualCollapsed ? HitTestMode.None : HitTestMode.Default)

          Stack({ alignContent: Alignment.Center }) {
            this.tabIconBuilder(this.selectedTab, !this.searchSelected)
          }
          .width(this.barHeightVp())
          .height(this.barHeightVp())
          .opacity(this.visualCollapsed ? 1 : 0)
          .scale({
            x: this.visualCollapsed ? 1 : 0.72,
            y: this.visualCollapsed ? 1 : 0.72
          })
          .hitTestBehavior(this.visualCollapsed ? HitTestMode.Default : HitTestMode.None)
          .focusable(this.visualCollapsed)
          .enabled(this.visualCollapsed)
          .accessibilityText(`${harmonyText(this.locale, this.getUIContext(), '展开导航栏')}：${harmonyMainTabLabel(this.selectedTab, this.locale, this.getUIContext())}`)
          .onClick(() => this.onExpandClick())
        }
        .width(this.capsuleWidthVp())
        .height(this.barHeightVp())
        .borderRadius(this.barHeightVp() / 2)
        .clip(true)
        .attributeModifier(new HarmonySurfaceModifier(
          this.isDark,
          'bar',
          this.barHeightVp() / 2,
          this.accentHex,
          true,
          this.dynamicLight
        ))

        Blank().layoutWeight(1)

        if (this.canSearch) {
          Stack({ alignContent: Alignment.Center }) {
            if (this.searchSelected) {
              Column()
                .width('100%')
                .height('100%')
                .borderRadius(this.barHeightVp() / 2)
                .backgroundColor(this.accentHex)
            }
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(this.isCompact() ? 19 : 22)
              .fontColor([this.searchSelected ? mpOnAccentText(this.accentHex) : (this.isDark ? '#F2FFFFFF' : '#E6111827')])
          }
          .width(this.barHeightVp())
          .height(this.barHeightVp())
          .borderRadius(this.barHeightVp() / 2)
          .clip(true)
          .attributeModifier(new HarmonySurfaceModifier(
            this.isDark,
            'bar',
            this.barHeightVp() / 2,
            this.accentHex,
            true,
            this.dynamicLight
          ))
          .hoverEffect(HoverEffect.Highlight)
          .focusable(true)
          .stateStyles({
            normal: {
              .outline({ width: 0, color: Color.Transparent })
            },
            focused: {
              .outline({ width: 2, color: this.accentHex, radius: this.barHeightVp() / 2 })
            }
          })
          .accessibilitySelected(this.searchSelected)
          .accessibilityText(harmonyText(this.locale, this.getUIContext(), '全局搜索'))
          .onClick(() => this.onSearchClick())
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 460 })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const measured = Number(newArea.width);
        if (measured > 0 && Math.abs(measured - this.containerWidthVp) >= 1) {
          this.containerWidthVp = measured;
        }
      })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 16, right: 16, bottom: Math.max(10, this.safeBottomVp + 2) })
  }
}

/**
 * 鸿蒙宽屏/折叠屏展开/平板侧边竖向导航栏（顶部独立搜索圆钮 + 发现 · 订阅 · 我的 · 更多）。
 */
@Component
export struct HarmonySideNavRail {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTopVp: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP) safeBottomVp: number = 16;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP) safeLeftVp: number = 0;
  @Prop selectedTab: HarmonyMainTab = 'discover';
  @Prop searchSelected: boolean = false;
  @Prop userInitial: string = 'A';
  @Prop userAvatar: string = '';
  @Prop canDiscover: boolean = true;
  @Prop canLibrary: boolean = true;
  @Prop canSubscribe: boolean = true;
  @Prop canSearch: boolean = true;
  onTabClick: (tab: HarmonyMainTab) => void = () => {};
  onSearchClick: () => void = () => {};

  /** 按当前用户权限生成可见的侧栏主导航项目。 */
  private visibleTabs(): HarmonyMainTab[] {
    const tabs: HarmonyMainTab[] = [];
    if (this.canDiscover) { tabs.push('discover'); }
    if (this.canLibrary) { tabs.push('library'); }
    if (this.canSubscribe) { tabs.push('subscribe'); }
    tabs.push('dashboard');
    return tabs;
  }

  private tabSymbol(tab: HarmonyMainTab, active: boolean): string {
    if (tab === 'discover') { return active ? 'sys.symbol.TV_tv_fill' : 'sys.symbol.TV_tv'; }
    if (tab === 'library') { return 'sys.symbol.play_round_rectangle'; }
    if (tab === 'subscribe') { return active ? 'sys.symbol.bookmark_fill' : 'sys.symbol.bookmark'; }
    return 'sys.symbol.person_crop_circle';
  }

  private isCompact(): boolean {
    return this.windowHeightVp > 0 && this.windowHeightVp < 520;
  }

  private isRailTabHighlighted(tab: HarmonyMainTab): boolean {
    return !this.searchSelected && this.selectedTab === tab;
  }

  build() {
    Column({ space: this.isCompact() ? 4 : 10 }) {
      if (this.canSearch) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(this.isCompact() ? 18 : 20)
            .fontColor([this.searchSelected ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark)])
        }
        .width(this.isCompact() ? 38 : 44)
        .height(this.isCompact() ? 38 : 44)
        .backgroundColor(this.searchSelected ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
        .border({
          width: this.searchSelected ? 0 : 0.75,
          color: this.searchSelected ? Color.Transparent : HarmonyThemeColors.borderSubtle(this.isDark),
          radius: this.isCompact() ? 19 : 22
        })
        .margin({
          top: this.isCompact() ? Math.max(10, this.safeTopVp) : Math.max(20, this.safeTopVp + 10),
          bottom: this.isCompact() ? 4 : 12
        })
        .accessibilitySelected(this.searchSelected)
        .accessibilityText(harmonyText(this.locale, this.getUIContext(), '全局搜索'))
        .hoverEffect(HoverEffect.Highlight)
        .onClick(() => this.onSearchClick())
      }

      Scroll() {
        Column({ space: this.isCompact() ? 4 : 10 }) {
          ForEach(this.visibleTabs(), (tab: HarmonyMainTab) => {
            Column({ space: this.isCompact() ? 2 : 4 }) {
              if (tab === 'dashboard') {
                if (this.userAvatar.length > 0) {
                  Image(this.userAvatar)
                    .width(this.isCompact() ? 20 : 24)
                    .height(this.isCompact() ? 20 : 24)
                    .borderRadius(this.isCompact() ? 10 : 12)
                    .objectFit(ImageFit.Cover)
                    .border({
                      width: this.isRailTabHighlighted(tab) ? 1.8 : 0.8,
                      color: this.isRailTabHighlighted(tab) ? this.accentHex : HarmonyThemeColors.borderSubtle(this.isDark),
                      radius: this.isCompact() ? 10 : 12
                    })
                } else {
                  Text(this.userInitial)
                    .fontSize(this.isCompact() ? 10 : 11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpOnAccentText(this.accentHex))
                    .width(this.isCompact() ? 20 : 24)
                    .height(this.isCompact() ? 20 : 24)
                    .textAlign(TextAlign.Center)
                    .borderRadius(this.isCompact() ? 10 : 12)
                    .backgroundColor(this.accentHex)
                }
              } else {
                SymbolGlyph($r(this.tabSymbol(tab, this.isRailTabHighlighted(tab))))
                  .fontSize(this.isCompact() ? 19 : 22)
                  .fontColor([this.isRailTabHighlighted(tab) ? this.accentHex : mpSecondaryText(this.isDark)])
              }
              Text(harmonyMainTabLabel(tab, this.locale, this.getUIContext()))
                .fontSize(this.isCompact() ? 10 : 11)
                .fontWeight(this.isRailTabHighlighted(tab) ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.isRailTabHighlighted(tab) ? this.accentHex : mpSecondaryText(this.isDark))
            }
            .width(this.isCompact() ? 60 : 64)
            .constraintSize({ minHeight: this.isCompact() ? 44 : 56 })
            .justifyContent(FlexAlign.Center)
            .borderRadius(this.isCompact() ? 14 : 18)
            .backgroundColor(this.isRailTabHighlighted(tab)
              ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '30' : '1E')
              : Color.Transparent)
            .border({
              width: this.isRailTabHighlighted(tab) ? 0.75 : 0,
              color: this.isRailTabHighlighted(tab)
                ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '66' : '44')
                : Color.Transparent,
              radius: this.isCompact() ? 14 : 18
            })
            .hoverEffect(HoverEffect.Highlight)
            .focusable(true)
            .stateStyles({
              normal: {
                .outline({ width: 0, color: Color.Transparent })
              },
              focused: {
                .outline({ width: 2, color: this.accentHex, radius: this.isCompact() ? 14 : 18 })
              }
            })
            .accessibilitySelected(this.isRailTabHighlighted(tab))
            .accessibilityText(this.isRailTabHighlighted(tab)
              ? harmonyMainTabAccessibility(tab, this.selectedTab, this.locale, this.getUIContext())
              : harmonyMainTabLabel(tab, this.locale, this.getUIContext()))
            .onClick(() => this.onTabClick(tab))
          }, (tab: HarmonyMainTab) => tab)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
      .layoutWeight(1)
      .width('100%')
    }
    .width(HarmonyAdaptiveLayout.SIDE_RAIL_BASE_WIDTH_VP + this.safeLeftVp)
    .height('100%')
    .padding({ left: this.safeLeftVp, bottom: Math.max(8, this.safeBottomVp) })
    .expandSafeArea(
      [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
      [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START]
    )
    .attributeModifier(new HarmonySurfaceModifier(this.isDark, 'bar', 0, this.accentHex, false, this.dynamicLight))
  }
}

function mixHexColor(baseHex: string, targetR: number, targetG: number, targetB: number, ratio: number): string {
  const clean = baseHex.replace('#', '');
  const full = clean.length === 8 ? clean.substring(2) : clean;
  const r = parseInt(full.substring(0, 2), 16) || 122;
  const g = parseInt(full.substring(2, 4), 16) || 87;
  const b = parseInt(full.substring(4, 6), 16) || 224;
  const t = Math.max(0, Math.min(1, ratio));
  const mr = Math.round(r * (1 - t) + targetR * t);
  const mg = Math.round(g * (1 - t) + targetG * t);
  const mb = Math.round(b * (1 - t) + targetB * t);
  const hex = (n: number): string => n.toString(16).padStart(2, '0');
  return `#${hex(mr)}${hex(mg)}${hex(mb)}`;
}

/**
 * Web `CssRobotRenderer.vue` 同款鸿蒙原生悬浮机器人（56×68vp）：
 * - 按主题强调色派生高光/主体/暗部与清晰 2vp 实线描边（绝不做半透明灰雾退化）；
 * - 靠近屏幕边缘闲置 4.2s 自动「贴边探头」：保持 100% 不透明，头歪 ±19° 露出一半，内侧手臂 78° 扒在最前层；
 * - 支持 5.8s 上半身轻呼吸、7.6s 双眨眼、全部 16 个 Web 动作与拖拽摇晃彩蛋（晃 3 次晕眩、6 次散架重组、久拖困惑、轻挪点头）。
 */
@Component
export struct FloatingAiMascotButton {
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) @Watch('onViewportChanged') windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) @Watch('onViewportChanged') windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_BREAKPOINT) breakpoint: string = 'sm';
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) @Watch('onViewportChanged') safeTopVp: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP) @Watch('onViewportChanged') safeLeftVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP) @Watch('onViewportChanged') safeRightVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#7A57E0';
  @Prop miniMusicVisible: boolean = false;
  @Prop baseRight: number = 14;
  @Prop baseBottom: number = 94;
  @Prop thinking: boolean = false;
  @Prop motionActive: boolean = true;
  @State private dragDx: number = 0;
  @State private dragDy: number = 0;
  @State private isIdleDocked: boolean = false;
  @State private isDragging: boolean = false;
  private idleTimerId: number = -1;
  private animIntervalId: number = -1;
  private randomActionTimerId: number = -1;
  private activeAction: string = '';
  private actionStartMs: number = 0;
  private actionDurationMs: number = 0;
  private lastRandomAction: string = '';
  private dragStartDx: number = 0;
  private dragStartDy: number = 0;
  private dragStartMs: number = 0;
  private shakePivotX: number = 0;
  private shakeDir: number = 0;
  private shakeTurns: number = 0;
  private lastShakeTurnMs: number = 0;
  private canvasReady: boolean = false;
  private mascotSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private mascotCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.mascotSettings);
  onTap: () => void = () => {};

  aboutToAppear(): void {
    this.scheduleIdleDock();
    this.startAnimLoop();
    this.scheduleNextRandomAction();
  }

  aboutToDisappear(): void {
    this.clearIdleTimer();
    this.stopAnimLoop();
    if (this.randomActionTimerId !== -1) {
      clearTimeout(this.randomActionTimerId);
      this.randomActionTimerId = -1;
    }
  }

  private clearIdleTimer(): void {
    if (this.idleTimerId !== -1) {
      clearTimeout(this.idleTimerId);
      this.idleTimerId = -1;
    }
  }

  private startAnimLoop(): void {
    this.stopAnimLoop();
    this.animIntervalId = setInterval(() => {
      if (this.canvasReady && this.motionActive) {
        this.drawMascot();
      }
    }, 40);
  }

  private stopAnimLoop(): void {
    if (this.animIntervalId !== -1) {
      clearInterval(this.animIntervalId);
      this.animIntervalId = -1;
    }
  }

  private actionDuration(act: string): number {
    if (act === 'nod') { return 1500; }
    if (act === 'wake') { return 1800; }
    if (act === 'wave' || act === 'peek') { return 2800; }
    if (act === 'sit') { return 4200; }
    if (act === 'eye-roll') { return 1900; }
    if (act === 'faint' || act === 'charge') { return 4800; }
    if (act === 'disassemble') { return 6200; }
    if (act === 'happy-jump') { return 2600; }
    if (act === 'sleep') { return 6800; }
    if (act === 'stretch') { return 5200; }
    if (act === 'scan') { return 3200; }
    if (act === 'spin-cheer') { return 3600; }
    if (act === 'shy') { return 3000; }
    if (act === 'confused') { return 3400; }
    return 2400;
  }

  private playAction(act: string): void {
    this.activeAction = act;
    this.actionStartMs = Date.now();
    this.actionDurationMs = this.actionDuration(act);
    if (this.canvasReady) {
      this.drawMascot();
    }
  }

  private scheduleNextRandomAction(): void {
    if (this.randomActionTimerId !== -1) {
      clearTimeout(this.randomActionTimerId);
    }
    const waitMs = 12000 + Math.floor(Math.random() * 12000);
    this.randomActionTimerId = setTimeout(() => {
      this.randomActionTimerId = -1;
      if (this.motionActive && !this.isDragging && !this.effectiveDocked() && !this.thinking && this.activeAction.length === 0) {
        const pool = ['sleep', 'sleep', 'sleep', 'stretch', 'stretch', 'sit', 'sit', 'wave', 'peek', 'shy', 'confused'];
        const filtered = pool.filter((item: string) => item !== this.lastRandomAction);
        const picked = filtered[Math.floor(Math.random() * filtered.length)] || 'sleep';
        this.lastRandomAction = picked;
        this.playAction(picked);
      }
      this.scheduleNextRandomAction();
    }, waitMs);
  }

  private scheduleIdleDock(): void {
    this.clearIdleTimer();
    this.isIdleDocked = false;
    this.idleTimerId = setTimeout(() => {
      if (!this.isDragging && !this.thinking) {
        this.isIdleDocked = true;
      }
    }, 4200);
  }

  private dockBounds(): [number, number] {
    const railWidth = HarmonyAdaptiveLayout.shouldUseSideNavRail(this.windowWidthVp, this.windowHeightVp)
      ? (HarmonyAdaptiveLayout.SIDE_RAIL_BASE_WIDTH_VP + this.safeLeftVp)
      : this.safeLeftVp;
    const availW = Math.max(200, this.windowWidthVp - railWidth - this.safeRightVp);
    const minDx = Math.min(0, -(availW - 56 - this.baseRight - 8));
    const maxDx = Math.max(0, this.baseRight - 6);
    return [minDx, maxDx];
  }

  private dockOnLeft(): boolean {
    const bounds = this.dockBounds();
    const clamped = this.clampDx(this.dragDx);
    return Math.abs(clamped - bounds[0]) < Math.abs(bounds[1] - clamped);
  }

  private nearScreenEdge(): boolean {
    const bounds = this.dockBounds();
    const clamped = this.clampDx(this.dragDx);
    return Math.abs(clamped - bounds[0]) <= 88 || Math.abs(bounds[1] - clamped) <= 88;
  }

  private effectiveDocked(): boolean {
    return this.isIdleDocked && !this.isDragging && !this.thinking && this.nearScreenEdge();
  }

  /** 左右贴边时保持对称将半身收至屏幕外，保留探头与紧贴屏边的扒边手臂。 */
  private effectiveTranslateX(): number {
    const clamped = this.clampDx(this.dragDx);
    if (!this.effectiveDocked()) {
      return clamped;
    }
    const bounds = this.dockBounds();
    return this.dockOnLeft() ? (bounds[0] - 36) : (this.baseRight + 28);
  }

  onViewportChanged(): void {
    this.dragDx = this.clampDx(this.dragDx);
    this.dragDy = this.clampDy(this.dragDy);
  }

  private roundRectPath(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number): void {
    const rad = Math.min(r, w / 2, h / 2);
    ctx.beginPath();
    ctx.moveTo(x + rad, y);
    ctx.arcTo(x + w, y, x + w, y + h, rad);
    ctx.arcTo(x + w, y + h, x, y + h, rad);
    ctx.arcTo(x, y + h, x, y, rad);
    ctx.arcTo(x, y, x + w, y, rad);
    ctx.closePath();
  }

  private drawArm(
    ctx: CanvasRenderingContext2D,
    ax: number,
    ay: number,
    aw: number,
    ah: number,
    deg: number,
    shellMid: string,
    outlineSoft: string,
    outline: string,
    strokeW: number
  ): void {
    ctx.save();
    ctx.translate(ax, ay);
    ctx.rotate((deg * Math.PI) / 180);
    const grad = ctx.createLinearGradient(0, -ah * 0.5, 0, ah * 0.5);
    grad.addColorStop(0, shellMid);
    grad.addColorStop(1, outlineSoft);
    ctx.fillStyle = grad;
    this.roundRectPath(ctx, -aw * 0.5, -ah * 0.5, aw, ah, aw * 0.5);
    ctx.fill();
    ctx.strokeStyle = outline;
    ctx.lineWidth = strokeW;
    ctx.stroke();
    ctx.restore();
  }

  private drawRobotEye(
    ctx: CanvasRenderingContext2D,
    ecx: number,
    ecy: number,
    ew: number,
    eh: number,
    happy: boolean,
    color: string
  ): void {
    const rx = ew * 0.5;
    const outerRy = Math.max(eh, 1.0);
    const innerRy = outerRy * 0.52;
    const dir = happy ? -1 : 1;
    const baseY = happy ? (ecy + outerRy * 0.45) : (ecy - outerRy * 0.35);
    const steps = 14;
    ctx.beginPath();
    for (let i = 0; i <= steps; i++) {
      const theta = (i / steps) * Math.PI;
      const x = ecx - rx * Math.cos(theta);
      const y = baseY + dir * outerRy * Math.sin(theta);
      if (i === 0) { ctx.moveTo(x, y); } else { ctx.lineTo(x, y); }
    }
    for (let i = steps; i >= 0; i--) {
      const theta = (i / steps) * Math.PI;
      const x = ecx - rx * Math.cos(theta);
      const y = baseY + dir * innerRy * Math.sin(theta);
      ctx.lineTo(x, y);
    }
    ctx.closePath();
    ctx.fillStyle = color;
    ctx.fill();
  }

  private drawMascot(): void {
    const ctx = this.mascotCtx;
    const w = 56;
    const h = 68;
    const sx = w / 58;
    const sy = h / 70;
    const cx = w * 0.5;
    const cy = h * 0.5;
    ctx.clearRect(0, 0, w, h);

    const nowMs = Date.now();
    if (this.activeAction.length > 0 && nowMs - this.actionStartMs >= this.actionDurationMs) {
      this.activeAction = '';
    }
    const docked = this.effectiveDocked();
    const dockLeft = this.dockOnLeft();
    const act = docked ? '' : this.activeAction;
    const p = act.length > 0 ? Math.max(0, Math.min(1, (nowMs - this.actionStartMs) / Math.max(100, this.actionDurationMs))) : 0;
    const timeSec = (nowMs % 3600000) / 1000;

    const breath = (this.motionActive && act.length === 0 && !docked && !this.isDragging)
      ? Math.max(0, Math.sin((timeSec / 5.8) * Math.PI * 2))
      : 0;
    const blinkPhase = (timeSec % 7.6) / 7.6;
    const blinkClosed = this.motionActive && ((blinkPhase > 0.33 && blinkPhase < 0.365) || (blinkPhase > 0.77 && blinkPhase < 0.805));

    const outline = mixHexColor(this.accentHex, 9, 5, 16, 0.68);
    const outlineSoft = mixHexColor(this.accentHex, 9, 5, 16, 0.46);
    const shellStart = mixHexColor(this.accentHex, 255, 255, 255, 0.54);
    const shellMid = mixHexColor(this.accentHex, 255, 255, 255, 0.16);
    const shellEnd = mixHexColor(this.accentHex, 9, 5, 16, 0.18);
    const eyeGlow = '#72FFF0';
    const eyeColor = '#F5F2FF';

    let rootOx = 0;
    let rootOy = 0;
    let rootRot = 0;
    let headOx = 0;
    let headOy = -1.3 * breath * sy;
    let headRot = -3;
    let bodyOy = 0;
    let bodyScaleX = 1 + 0.02 * breath;
    let bodyScaleY = 1 + 0.036 * breath;
    let leftArmDeg = 17;
    let rightArmDeg = -17;
    let leftArmOx = 0;
    let leftArmOy = 0;
    let rightArmOx = 0;
    let rightArmOy = 0;
    let leftLegOx = 0;
    let leftLegOy = 0;
    let rightLegOx = 0;
    let rightLegOy = 0;
    let eyeOx = 0;
    let eyeOy = 0;
    let eyeScaleY = blinkClosed ? 0.14 : 1.0;
    let antennaDeg = 22;
    let showBlush = false;
    let showScan = this.thinking;
    let happyEyes = false;

    if (act === 'nod') {
      headOy += Math.sin(p * Math.PI * 4) * 2.2 * sy;
      headRot += Math.sin(p * Math.PI * 4) * 6;
    } else if (act === 'wake') {
      const hop = Math.sin(Math.min(p * 2.2, 1) * Math.PI);
      rootOy -= hop * 6 * sy;
      antennaDeg -= hop * 18;
    } else if (act === 'wave') {
      const env = Math.sin(Math.min(p * 3, 1) * Math.PI * 0.5) * Math.sin(Math.min((1 - p) * 3, 1) * Math.PI * 0.5);
      rightArmDeg = -17 - env * (128 + Math.sin(p * Math.PI * 10) * 20);
      headRot += env * 7;
      eyeOx += env * 1.4 * sx;
    } else if (act === 'sit') {
      const env = Math.sin(Math.min(p * 3.5, 1) * Math.PI * 0.5) * Math.sin(Math.min((1 - p) * 3.5, 1) * Math.PI * 0.5);
      bodyOy += env * 4.5 * sy;
      headOy += env * 5.2 * sy;
      leftLegOx = -2.2 * sx * env;
      leftLegOy = -2.5 * sy * env;
      rightLegOx = 2.2 * sx * env;
      rightLegOy = -2.5 * sy * env;
    } else if (act === 'eye-roll') {
      eyeOx = Math.cos(p * Math.PI * 2) * 2.4 * sx;
      eyeOy = -Math.abs(Math.sin(p * Math.PI * 2)) * 2.6 * sy;
    } else if (act === 'faint') {
      const env = Math.sin(Math.min(p * 4, 1) * Math.PI * 0.5) * Math.sin(Math.min((1 - p) * 4, 1) * Math.PI * 0.5);
      rootRot = env * (24 + Math.sin(p * Math.PI * 6) * 5);
      rootOy += env * 4 * sy;
      eyeScaleY = 0.24;
    } else if (act === 'disassemble') {
      const burst = Math.sin(Math.max(0, Math.min(1, (p - 0.08) / 0.72)) * Math.PI);
      headOy -= burst * 9.5 * sy;
      headRot += burst * 18;
      leftArmOx = -7.5 * sx * burst;
      leftArmOy = -3 * sy * burst;
      rightArmOx = 7.5 * sx * burst;
      rightArmOy = -3 * sy * burst;
      leftArmDeg += burst * 42;
      rightArmDeg -= burst * 42;
      leftLegOx = -4 * sx * burst;
      leftLegOy = 4 * sy * burst;
      rightLegOx = 4 * sx * burst;
      rightLegOy = 4 * sy * burst;
      bodyOy += burst * 2.5 * sy;
    } else if (act === 'happy-jump') {
      const bounce = Math.abs(Math.sin(p * Math.PI * 3));
      rootOy -= bounce * 11 * sy;
      leftArmDeg = 17 + bounce * 118;
      rightArmDeg = -17 - bounce * 118;
      happyEyes = true;
    } else if (act === 'sleep') {
      const env = Math.sin(Math.min(p * 4, 1) * Math.PI * 0.5) * Math.sin(Math.min((1 - p) * 4, 1) * Math.PI * 0.5);
      headOy += env * 2.6 * sy + Math.sin(p * Math.PI * 6) * 0.8 * sy;
      headRot -= env * 9;
      eyeScaleY = Math.max(0.14, 1 - env * 0.86);
    } else if (act === 'stretch') {
      const env = Math.sin(Math.min(p * 3, 1) * Math.PI * 0.5) * Math.sin(Math.min((1 - p) * 3, 1) * Math.PI * 0.5);
      bodyScaleY = 1 + env * 0.14;
      bodyScaleX = 1 - env * 0.06;
      headOy -= env * 3.6 * sy;
      leftArmDeg = 17 + env * 130;
      rightArmDeg = -17 - env * 130;
    } else if (act === 'peek') {
      const look = Math.sin(p * Math.PI * 2);
      headOx += look * 4.2 * sx;
      headRot += look * 9;
      eyeOx += look * 2.6 * sx;
    } else if (act === 'scan') {
      showScan = true;
      eyeOx = Math.sin(p * Math.PI * 4) * 2.2 * sx;
    } else if (act === 'charge') {
      const env = Math.min(1, p * 1.4);
      rootOx += Math.sin(p * Math.PI * 28) * 1.3 * sx * env;
      bodyScaleX = 1 + env * 0.06;
      bodyScaleY = 1 - env * 0.05;
      leftArmDeg = 17 + env * 36;
      rightArmDeg = -17 - env * 36;
    } else if (act === 'spin-cheer') {
      rootRot = p < 0.65 ? (p / 0.65) * 360 : 0;
      const lift = Math.sin(p * Math.PI);
      rootOy -= lift * 9 * sy;
      leftArmDeg = 17 + lift * 132;
      rightArmDeg = -17 - lift * 132;
      happyEyes = true;
    } else if (act === 'shy') {
      const env = Math.sin(Math.min(p * 3.5, 1) * Math.PI * 0.5) * Math.sin(Math.min((1 - p) * 3.5, 1) * Math.PI * 0.5);
      showBlush = env > 0.2;
      headRot += Math.sin(p * Math.PI * 2) * 7 * env;
      leftArmDeg = 17 - env * 28;
      rightArmDeg = -17 + env * 28;
    } else if (act === 'confused') {
      const env = Math.sin(Math.min(p * 3.5, 1) * Math.PI * 0.5) * Math.sin(Math.min((1 - p) * 3.5, 1) * Math.PI * 0.5);
      headRot += env * 18;
      eyeOx += env * 1.2 * sx;
    }

    if (docked) {
      rootRot = dockLeft ? 19 : -19;
      rootOy = -2 * sy;
      antennaDeg = dockLeft ? -12 : 12;
      eyeOx = (dockLeft ? 2.2 : -2.2) * sx;
    }

    const strokeW = Math.max(1.6, 1.9 * sx);
    const bodyVisible = !docked;

    // 柔和接地阴影
    if (bodyVisible) {
      const shadow = ctx.createRadialGradient(cx + rootOx, cy + 28 * sy, 2, cx + rootOx, cy + 28 * sy, 18 * sx);
      shadow.addColorStop(0, '#44090510');
      shadow.addColorStop(1, '#00090510');
      ctx.fillStyle = shadow;
      ctx.beginPath();
      ctx.ellipse(cx + rootOx, cy + 28 * sy, 17 * sx, 4.2 * sy, 0, 0, Math.PI * 2);
      ctx.fill();
    }

    ctx.save();
    ctx.translate(cx + rootOx, cy + rootOy);
    ctx.rotate((rootRot * Math.PI) / 180);
    ctx.translate(-cx, -cy);

    if (bodyVisible) {
      // 1. 双腿
      const sides = [-1, 1];
      for (let i = 0; i < sides.length; i++) {
        const side = sides[i];
        const legW = 8.4 * sx;
        const legH = 9 * sy;
        const lx = cx + side * 7.6 * sx - legW * 0.5 + (side < 0 ? leftLegOx : rightLegOx);
        const ly = cy + 25 * sy - legH * 0.5 + (side < 0 ? leftLegOy : rightLegOy);
        const lg = ctx.createLinearGradient(0, ly, 0, ly + legH);
        lg.addColorStop(0, shellMid);
        lg.addColorStop(1, outlineSoft);
        ctx.fillStyle = lg;
        this.roundRectPath(ctx, lx, ly, legW, legH, 4 * sx);
        ctx.fill();
        ctx.strokeStyle = outline;
        ctx.lineWidth = strokeW;
        ctx.stroke();
      }

      // 2. 双手臂
      this.drawArm(ctx, cx - 15.8 * sx + leftArmOx, cy + 13.5 * sy + leftArmOy, 7.4 * sx, 13.4 * sy, leftArmDeg, shellMid, outlineSoft, outline, strokeW);
      this.drawArm(ctx, cx + 15.8 * sx + rightArmOx, cy + 13.5 * sy + rightArmOy, 7.4 * sx, 13.4 * sy, rightArmDeg, shellMid, outlineSoft, outline, strokeW);

      // 3. 躯干 + 胸口播放三角
      const bodyW = 26.8 * sx * bodyScaleX;
      const bodyH = 19.8 * sy * bodyScaleY;
      const bx = cx - bodyW * 0.5;
      const by = cy + 13.8 * sy + bodyOy - bodyH * 0.5;
      const bg = ctx.createLinearGradient(bx, by, bx + bodyW, by + bodyH);
      bg.addColorStop(0, shellMid);
      bg.addColorStop(1, shellEnd);
      ctx.fillStyle = bg;
      this.roundRectPath(ctx, bx, by, bodyW, bodyH, 9.2 * sx);
      ctx.fill();
      ctx.fillStyle = '#3DFFFFFF';
      this.roundRectPath(ctx, bx + 2.5 * sx, by + 1.4 * sy, bodyW - 5 * sx, 3.8 * sy, 3 * sx);
      ctx.fill();
      ctx.fillStyle = '#3D090510';
      this.roundRectPath(ctx, bx + 1.5 * sx, by + bodyH - 3.6 * sy, bodyW - 3 * sx, 2.8 * sy, 3 * sx);
      ctx.fill();
      ctx.strokeStyle = outline;
      ctx.lineWidth = strokeW;
      this.roundRectPath(ctx, bx, by, bodyW, bodyH, 9.2 * sx);
      ctx.stroke();

      const playCx = cx + 0.9 * sx;
      const playCy = cy + 13.8 * sy + bodyOy;
      ctx.fillStyle = this.thinking ? eyeGlow : '#FFFFFF';
      ctx.beginPath();
      ctx.moveTo(playCx - 3.4 * sx, playCy - 4.4 * sy);
      ctx.lineTo(playCx + 4.4 * sx, playCy);
      ctx.lineTo(playCx - 3.4 * sx, playCy + 4.4 * sy);
      ctx.closePath();
      ctx.fill();
    }

    // 4. 头部 + 天线 + 深色玻璃面罩 + 弯月眼睛
    const headX = cx + headOx;
    const headY = cy - 7.5 * sy + headOy;
    ctx.save();
    ctx.translate(headX, headY);
    ctx.rotate((headRot * Math.PI) / 180);
    ctx.translate(-headX, -headY);

    // 倾斜天线
    const antX = headX + 2.2 * sx;
    const antY = headY - 14.5 * sy;
    ctx.save();
    ctx.translate(antX, antY);
    ctx.rotate((antennaDeg * Math.PI) / 180);
    ctx.strokeStyle = outline;
    ctx.lineWidth = 2.6 * sx;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.lineTo(0, -8.5 * sy);
    ctx.stroke();
    ctx.fillStyle = shellStart;
    ctx.beginPath();
    ctx.arc(0, -10.5 * sy, 3.4 * sx, 0, Math.PI * 2);
    ctx.fill();
    ctx.strokeStyle = outline;
    ctx.lineWidth = strokeW * 0.92;
    ctx.stroke();
    ctx.restore();

    // 头壳 45×31
    const headW = 45 * sx;
    const headH = 31 * sy;
    const hx = headX - headW * 0.5;
    const hy = headY - headH * 0.5;
    const hg = ctx.createLinearGradient(hx, hy, hx + headW, hy + headH);
    hg.addColorStop(0, shellStart);
    hg.addColorStop(0.5, shellMid);
    hg.addColorStop(1, shellEnd);
    ctx.fillStyle = hg;
    this.roundRectPath(ctx, hx, hy, headW, headH, 10.8 * sx);
    ctx.fill();
    ctx.fillStyle = '#47FFFFFF';
    this.roundRectPath(ctx, hx + 3 * sx, hy + 1.5 * sy, headW - 6 * sx, 4.5 * sy, 3.5 * sx);
    ctx.fill();
    ctx.fillStyle = '#3D090510';
    this.roundRectPath(ctx, hx + 2 * sx, hy + headH - 3.8 * sy, headW - 4 * sx, 3 * sy, 3 * sx);
    ctx.fill();
    ctx.strokeStyle = outline;
    ctx.lineWidth = strokeW;
    this.roundRectPath(ctx, hx, hy, headW, headH, 10.8 * sx);
    ctx.stroke();

    // 深色护目镜面罩
    const faceW = 34 * sx;
    const faceH = 19.8 * sy;
    const fx = headX - 1.5 * sx - faceW * 0.5;
    const fy = headY + 0.6 * sy - faceH * 0.5;
    const fg = ctx.createLinearGradient(0, fy, 0, fy + faceH);
    fg.addColorStop(0, '#221B3A');
    fg.addColorStop(1, '#0C0F1E');
    ctx.fillStyle = fg;
    this.roundRectPath(ctx, fx, fy, faceW, faceH, 7.2 * sx);
    ctx.fill();
    ctx.strokeStyle = (this.thinking || showScan) ? eyeGlow : outlineSoft;
    ctx.lineWidth = 1.6 * sx;
    ctx.stroke();

    if (showScan) {
      const sweep = (Math.sin(timeSec * 4.2) + 1) * 0.5;
      const bxScan = fx + 3 * sx + sweep * (faceW - 6 * sx);
      ctx.fillStyle = '#4D72FFF0';
      ctx.fillRect(bxScan - 2 * sx, fy + 1.5 * sy, 4 * sx, faceH - 3 * sy);
    }

    if (showBlush) {
      ctx.fillStyle = '#8CFF73A8';
      ctx.beginPath();
      ctx.ellipse(fx + 5.7 * sx, fy + faceH * 0.68, 2.8 * sx, 1.5 * sy, 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.beginPath();
      ctx.ellipse(fx + faceW - 5.7 * sx, fy + faceH * 0.68, 2.8 * sx, 1.5 * sy, 0, 0, Math.PI * 2);
      ctx.fill();
    }

    const eyeBaseX = fx + faceW * 0.5 + eyeOx;
    const eyeBaseY = fy + faceH * 0.5 - 1.2 * sy + eyeOy;
    const activeEyeColor = (this.thinking || showScan) ? eyeGlow : eyeColor;
    this.drawRobotEye(ctx, eyeBaseX - 7.3 * sx, eyeBaseY, 7.6 * sx, 5.2 * sy * eyeScaleY, happyEyes, activeEyeColor);
    this.drawRobotEye(ctx, eyeBaseX + 7.3 * sx, eyeBaseY + 0.5 * sy, 7.6 * sx, 5.2 * sy * eyeScaleY, happyEyes, activeEyeColor);
    ctx.restore();

    // 5. 贴边探头专属：内侧小手移至最前层 ±78° 扒住屏幕边缘
    if (docked) {
      this.drawArm(
        ctx,
        dockLeft ? (cx + 4.5 * sx) : (cx - 4.5 * sx),
        cy + 12.5 * sy,
        6.4 * sx,
        13.8 * sy,
        dockLeft ? -78 : 78,
        shellMid,
        outlineSoft,
        outline,
        strokeW
      );
    }

    ctx.restore();
  }

  private effectiveBottomVp(): number {
    return this.baseBottom + (this.miniMusicVisible ? 68 : 0);
  }

  private clampDx(rawDx: number): number {
    const bounds = this.dockBounds();
    return Math.max(bounds[0], Math.min(bounds[1], rawDx));
  }

  private clampDy(rawDy: number): number {
    const availH = Math.max(220, this.windowHeightVp);
    const topReserve = Math.max(12, this.safeTopVp + 10);
    const minDy = Math.min(0, -(availH - 68 - this.effectiveBottomVp() - topReserve));
    return Math.max(minDy, Math.min(0, rawDy));
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Canvas(this.mascotCtx)
        .width(56)
        .height(68)
        .onReady(() => {
          this.canvasReady = true;
          this.drawMascot();
        })
    }
    .width(56)
    .height(68)
    .position({
      right: this.baseRight,
      bottom: this.effectiveBottomVp()
    })
    .translate({
      x: this.effectiveTranslateX(),
      y: this.clampDy(this.dragDy)
    })
    .scale({
      x: this.isDragging ? 1.06 : 1.0,
      y: this.isDragging ? 1.06 : 1.0
    })
    .opacity(1.0)
    .animation({ duration: HarmonyMotionTokens.DURATION_LOCAL, curve: HarmonyMotionTokens.CURVE_STANDARD })
    .hoverEffect(HoverEffect.Scale)
    .accessibilityText('打开 MoviePilot 智能助手（支持按住自由拖拽）')
    .onClick(() => {
      if (this.effectiveDocked()) {
        this.isIdleDocked = false;
        this.playAction('wake');
      }
      this.scheduleIdleDock();
      this.onTap();
    })
    .gesture(
      PanGesture({ distance: 8 })
        .onActionStart(() => {
          this.clearIdleTimer();
          this.isDragging = true;
          this.isIdleDocked = false;
          this.activeAction = '';
          this.dragStartDx = this.clampDx(this.dragDx);
          this.dragStartDy = this.clampDy(this.dragDy);
          this.dragStartMs = Date.now();
          this.shakePivotX = this.dragStartDx;
          this.shakeDir = 0;
          this.shakeTurns = 0;
          this.lastShakeTurnMs = 0;
        })
        .onActionUpdate((ev: GestureEvent) => {
          const nextDx = this.clampDx(this.dragStartDx + ev.offsetX);
          this.dragDx = nextDx;
          this.dragDy = this.clampDy(this.dragStartDy + ev.offsetY);
          const delta = nextDx - this.shakePivotX;
          if (Math.abs(delta) >= 18) {
            const dir = delta > 0 ? 1 : -1;
            const now = Date.now();
            if (now - this.lastShakeTurnMs > 550) {
              this.shakeTurns = 0;
            }
            if (this.shakeDir !== 0 && dir !== this.shakeDir) {
              this.shakeTurns += 1;
            }
            this.shakeDir = dir;
            this.shakePivotX = nextDx;
            this.lastShakeTurnMs = now;
          }
        })
        .onActionEnd(() => {
          this.isDragging = false;
          this.scheduleIdleDock();
          const now = Date.now();
          const recentTurns = (now - this.lastShakeTurnMs <= 550) ? this.shakeTurns : 0;
          const elapsed = now - this.dragStartMs;
          const reaction = recentTurns >= 6
            ? 'disassemble'
            : (recentTurns >= 3 ? 'faint' : (elapsed > 4000 ? 'confused' : 'nod'));
          this.playAction(reaction);
        })
        .onActionCancel(() => {
          this.isDragging = false;
          this.scheduleIdleDock();
        })
    )
  }
}

/** 通用自适应状态角标（底色随标签色调自动派生）。 */
@Component
export struct NativeAdaptiveBadge {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop text: string = '';
  @Prop tintHex: string = '';
  @Prop filled: boolean = false;

  private resolvedTint(): string {
    return this.tintHex.length > 0 ? this.tintHex : this.accentHex;
  }

  /** 为非填充柔底徽标提供符合 WCAG AA 的可读文字色，暗色提亮、浅色压暗高亮度粉彩色。 */
  private resolvedSoftTextColor(): string {
    const tint = this.resolvedTint().toUpperCase();
    if (!this.isDark) {
      if (tint === '#75E6A3' || tint === '#34C759' || tint === '#3DC78F') { return '#0E733B'; }
      if (tint === '#75C7FF' || tint === '#64A2FF' || tint === '#47A3FA') { return '#1560BD'; }
      if (tint === '#FFCC6B' || tint === '#F2A33D' || tint === '#F29B38' || tint === '#F5C451') { return '#9A5200'; }
      if (tint === '#FF8A94' || tint === '#EB6B9E') { return '#C4202B'; }
      if (tint === '#D6BDFF' || tint === '#9E7AF5') { return '#6638C7'; }
      if (tint === '#75D6E6') { return '#0A6C86'; }
      if (tint === '#F58FBD') { return '#BA266D'; }
      return darkenHexForLightSurface(tint);
    }
    if (tint === '#317AF7' || tint === '#64A2FF') { return '#8FD3FF'; }
    if (tint === '#34C759' || tint === '#3DC78F') { return '#8CF0B4'; }
    if (tint === '#F2A33D' || tint === '#F29B38' || tint === '#F5C451') { return '#FFD98A'; }
    if (tint === '#E84855' || tint === '#FF453A') { return '#FFA3AB'; }
    if (tint === '#8E7BFF' || tint === '#9E7AF5') { return '#C8B8FF'; }
    return this.resolvedTint();
  }

  build() {
    Text(this.text)
      .fontSize(GeneratedDesignTokens.BADGE_FONT_FP)
      .lineHeight(GeneratedDesignTokens.BADGE_LINE_HEIGHT_FP)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.filled ? mpOnAccentText(this.resolvedTint()) : this.resolvedSoftTextColor())
      .padding({
        left: GeneratedDesignTokens.BADGE_PAD_H_VP,
        right: GeneratedDesignTokens.BADGE_PAD_H_VP,
        top: GeneratedDesignTokens.BADGE_PAD_V_VP,
        bottom: GeneratedDesignTokens.BADGE_PAD_V_VP
      })
      .borderRadius(GeneratedDesignTokens.BADGE_RADIUS_VP)
      .backgroundColor(this.filled
        ? this.resolvedTint()
        : HarmonyAppearanceStore.withAlpha(this.resolvedTint(), this.isDark ? '29' : '18'))
      .border(this.filled
        ? { width: 0, color: Color.Transparent }
        : {
          width: 0.6,
          color: HarmonyAppearanceStore.withAlpha(this.resolvedTint(), this.isDark ? '42' : '28'),
          radius: GeneratedDesignTokens.BADGE_RADIUS_VP
        })
  }
}

/**
 * 鸿蒙多维筛选芯片（对齐 shared/design-tokens/typography.json 统一紧凑筛选胶囊尺寸，支持按压反馈、键鼠悬停与无障碍语义）。
 */
@Component
export struct NativeAdaptivePill {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop title: string = '';
  @Prop selected: boolean = false;
  @Prop leadingSymbol: string = '';
  @Prop trailingSymbol: string = '';
  onTap: () => void = () => {};

  build() {
    Row({ space: 5 }) {
      if (this.leadingSymbol.length > 0) {
        SymbolGlyph($r(this.leadingSymbol))
          .fontSize(14)
          .fontColor([this.selected ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark)])
      }
      Text(this.title)
        .fontSize(GeneratedDesignTokens.FILTER_CHIP_FONT_FP)
        .lineHeight(GeneratedDesignTokens.FILTER_CHIP_LINE_HEIGHT_FP)
        .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.selected ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.trailingSymbol.length > 0) {
        SymbolGlyph($r(this.trailingSymbol))
          .fontSize(12)
          .fontColor([this.selected ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark)])
      }
    }
      .constraintSize({ minHeight: GeneratedDesignTokens.FILTER_CHIP_MIN_HEIGHT_VP })
      .padding({
        left: GeneratedDesignTokens.FILTER_CHIP_PAD_H_VP,
        right: GeneratedDesignTokens.FILTER_CHIP_PAD_H_VP,
        top: GeneratedDesignTokens.FILTER_CHIP_PAD_V_VP,
        bottom: GeneratedDesignTokens.FILTER_CHIP_PAD_V_VP
      })
      .borderRadius(GeneratedDesignTokens.FILTER_CHIP_RADIUS_VP)
      .backgroundColor(this.selected ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
      .animation({ duration: HarmonyMotionTokens.DURATION_INSTANT, curve: HarmonyMotionTokens.CURVE_STANDARD })
      .hoverEffect(HoverEffect.Highlight)
      .focusable(true)
      .stateStyles({
        normal: {
          .outline({ width: 0, color: Color.Transparent })
        },
        focused: {
          .outline({ width: 2, color: this.accentHex, radius: GeneratedDesignTokens.FILTER_CHIP_RADIUS_VP })
        }
      })
      .accessibilitySelected(this.selected)
      .accessibilityText(`${this.title}${this.selected ? '，已选中' : ''}`)
      .onClick(() => this.onTap())
  }
}


/** 固定在现有 Sheet 内显示语言自称，连接、登录和设置页共享选项与选中样式。 */
@Component
export struct HarmonyLanguageSelection {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop locale: string = 'zh-CN';
  onCancel: () => void = () => {};
  onSelect: (code: string) => void = () => {};

  /** 使用既有弹窗标题和选项面板，允许矮屏滚动。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: harmonyText(this.locale, this.getUIContext(), '选择界面语言'),
        cancelText: harmonyText(this.locale, this.getUIContext(), '关闭'),
        onCancel: this.onCancel
      })
      Scroll() {
        Column({ space: 10 }) {
          ForEach(HARMONY_LOCALE_OPTIONS, (option: HarmonyLocaleOption) => {
            Column() {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16, interactive: true }) {
                Row() {
                  Text(option.label)
                    .fontSize(15)
                    .fontWeight(this.locale === option.code ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.locale === option.code ? this.accentHex : mpPrimaryText(this.isDark))
                    .layoutWeight(1)
                  if (this.locale === option.code) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([this.accentHex])
                  }
                }.width('100%')
              }
            }
            .width('100%')
            .onClick(() => { this.onSelect(option.code); })
          }, (option: HarmonyLocaleOption) => option.code)
        }.width('100%')
      }.align(Alignment.Top).scrollBar(BarState.Off).width('100%')
    }.padding(20).width('100%')
  }
}
