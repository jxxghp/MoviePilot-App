import { curves, uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hdsEffect } from '@kit.UIDesignKit';
import { HarmonyAppearanceStore } from '../store/AppearanceStore';

/**
 * 鸿蒙动态光感与系统材质运行层级：
 * - `harmonyos7_immersive`：HarmonyOS 7（API 26.0.0+），启用官方 `uiMaterial.ImmersiveMaterial` 动态光感与交互形变；
 * - `harmonyos6_hds_light`：HarmonyOS 6（API 20–25），自动回退至 `UIDesignKit` `hdsEffect.pointLight` 点光源受光；
 * - `legacy_fallback`：HarmonyOS 5 / OpenHarmony（API 12–19），自动回退至原生分层底色、`BlurStyle` 与 `lightUpEffect`。
 */
export type HarmonyLightTier = 'harmonyos7_immersive' | 'harmonyos6_hds_light' | 'legacy_fallback';

/** 表面语义角色，决定动态光感厚度与低版本回退材质。 */
export type HarmonySurfaceRole = 'card' | 'bar' | 'overlay' | 'pill';

/** 官方 5 档沉浸材质厚度语义标识（便于跨模块与纯单测校验）。 */
export type HarmonyImmersiveStyleName = 'ultra_thin' | 'thin' | 'regular' | 'thick' | 'ultra_thick';

/** 单一表面的沉浸材质解析结果（严格遵循 HarmonyOS 7 API 26 官方材质厚度与通透混色规范）。 */
export interface HarmonyImmersiveSpec {
  styleName: HarmonyImmersiveStyleName;
  materialColor: string;
  applyShadow: boolean;
  colorInvert: boolean;
  interactive: boolean;
}

/**
 * 纯函数：按系统 API 版本、设备沉浸材质支持度、应用级禁用状态与 HDS 点光源能力判定光感层级。
 */
export function resolveHarmonyLightTier(
  apiVersion: number,
  immersiveSupported: boolean,
  materialStateDisabled: boolean,
  hdsLightSupported: boolean
): HarmonyLightTier {
  if (apiVersion >= 26 && immersiveSupported && !materialStateDisabled) {
    return 'harmonyos7_immersive';
  }
  if (apiVersion >= 20 && hdsLightSupported) {
    return 'harmonyos6_hds_light';
  }
  return 'legacy_fallback';
}

/**
 * 纯函数：按表面语义角色生成 HarmonyOS 7 官方沉浸光感参数。
 * - `pill`（悬浮圆钮 / 剧照上浮控键）：`ULTRA_THIN` + 轻透混色，呈现通透折射与高光流光；
 * - `bar`（4+1 悬浮胶囊底栏 / 侧栏 / 迷你音乐条 / 输入栏）：`THIN` + 克制染色，不遮挡真实折射；
 * - `overlay`（半模态弹窗 / 悬停播控台 / 智慧屏操作浮层）：`THICK` + 光学雾化底色，兼顾可读与立体层次；
 * - `card`（常规内容卡片）：`REGULAR` + 通透分层微染，保留自然顶缘受光而不发闷。
 */
export function resolveImmersiveSpec(
  role: HarmonySurfaceRole,
  isDark: boolean,
  interactive: boolean
): HarmonyImmersiveSpec {
  if (role === 'pill') {
    return {
      styleName: 'ultra_thin',
      materialColor: isDark ? '#38121928' : '#42FFFFFF',
      applyShadow: true,
      colorInvert: false,
      interactive
    };
  }
  if (role === 'bar') {
    return {
      styleName: 'thin',
      materialColor: isDark ? '#30101726' : '#38FFFFFF',
      applyShadow: true,
      colorInvert: false,
      interactive
    };
  }
  if (role === 'overlay') {
    return {
      styleName: 'thick',
      materialColor: isDark ? '#54121826' : '#5CFFFFFF',
      applyShadow: true,
      colorInvert: false,
      interactive
    };
  }
  return {
    styleName: 'regular',
    materialColor: isDark ? '#5C161D2C' : '#6BFFFFFF',
    applyShadow: false,
    colorInvert: false,
    interactive
  };
}

/**
 * 纯函数：计算输入法沉浸模式枚举值（对应 `KeyboardAppearance`：0=NONE, 2=LIGHT_IMMERSIVE, 3=DARK_IMMERSIVE）。
 */
export function resolveKeyboardAppearanceCode(
  apiVersion: number,
  isDark: boolean,
  dynamicLightEnabled: boolean
): number {
  if (!dynamicLightEnabled || apiVersion < 15) {
    return 0;
  }
  return isDark ? 3 : 2;
}

function toArkImmersiveStyle(styleName: HarmonyImmersiveStyleName): uiMaterial.ImmersiveStyle {
  if (styleName === 'ultra_thin') { return uiMaterial.ImmersiveStyle.ULTRA_THIN; }
  if (styleName === 'thin') { return uiMaterial.ImmersiveStyle.THIN; }
  if (styleName === 'thick') { return uiMaterial.ImmersiveStyle.THICK; }
  if (styleName === 'ultra_thick') { return uiMaterial.ImmersiveStyle.ULTRA_THICK; }
  return uiMaterial.ImmersiveStyle.REGULAR;
}

/**
 * 鸿蒙语义动效 Token（遵循 OpenHarmony UX 公开参考时长与曲线语义）。
 */
export class HarmonyMotionTokens {
  static readonly DURATION_INSTANT: number = 100;
  static readonly DURATION_SHORT: number = 150;
  static readonly DURATION_LOCAL: number = 200;
  static readonly DURATION_FULL: number = 300;

  static readonly CURVE_STANDARD: Curve = Curve.FastOutSlowIn;
  static readonly CURVE_DECELERATE: Curve = Curve.EaseOut;
  static readonly CURVE_ACCELERATE: Curve = Curve.EaseIn;

  static followSpring(): ICurve {
    return curves.responsiveSpringMotion();
  }

  static settleSpring(): ICurve {
    return curves.springMotion();
  }
}

/**
 * 鸿蒙语义色彩表（按当前鸿蒙色板动态解析，冷静清晰、层级分明，不强制照搬 iOS 紫雾色系）。
 */
export class HarmonyThemeColors {
  static canvas(isDark: boolean, paletteId: string = 'harmony_blue', pureBlack: boolean = false): string {
    if (isDark && pureBlack) {
      return '#FF000000';
    }
    const p = HarmonyAppearanceStore.paletteById(paletteId);
    return isDark ? p.canvasDark : p.canvasLight;
  }

  static headerTint(isDark: boolean, paletteId: string = 'harmony_blue'): string {
    const p = HarmonyAppearanceStore.paletteById(paletteId);
    return isDark ? p.headerTintDark : p.headerTintLight;
  }

  static card(isDark: boolean, paletteId: string = 'harmony_blue', pureBlack: boolean = false): string {
    if (isDark && pureBlack) {
      return '#FF08090C';
    }
    const p = HarmonyAppearanceStore.paletteById(paletteId);
    return isDark ? p.cardDark : p.cardLight;
  }

  static cardElevated(isDark: boolean, pureBlack: boolean = false): string {
    if (isDark && pureBlack) {
      return '#FF101319';
    }
    return isDark ? '#FF1F2633' : '#FFFFFFFF';
  }

  /** 兼容别名：返回抬升卡片背景色。 */
  static elevated(isDark: boolean, pureBlack: boolean = false): string {
    return HarmonyThemeColors.cardElevated(isDark, pureBlack);
  }

  static barFallback(isDark: boolean): string {
    return isDark ? '#8C0D121C' : '#B4FFFFFF';
  }

  static overlayFallback(isDark: boolean): string {
    return isDark ? '#F5151A24' : '#F8FFFFFF';
  }

  static pillFallback(isDark: boolean): string {
    return isDark ? '#CC1D2534' : '#E6FFFFFF';
  }

  static chipFill(isDark: boolean): string {
    return isDark ? '#FF1F2532' : '#FFE5E9F0';
  }

  static softDangerBg(isDark: boolean): string {
    return isDark ? '#2EE84855' : '#1CE84855';
  }

  static borderSubtle(isDark: boolean, pureBlack: boolean = false): string {
    if (isDark && pureBlack) {
      return '#10FFFFFF';
    }
    return isDark ? '#1FFFFFFF' : '#14000000';
  }

  /** 兼容别名：返回细描边色。 */
  static border(isDark: boolean, pureBlack: boolean = false): string {
    return HarmonyThemeColors.borderSubtle(isDark, pureBlack);
  }

  static divider(isDark: boolean): string {
    return isDark ? '#18FFFFFF' : '#12000000';
  }

  static primaryText(isDark: boolean): string {
    return isDark ? '#F2FFFFFF' : '#E6000000';
  }

  static secondaryText(isDark: boolean): string {
    return isDark ? '#99FFFFFF' : '#99000000';
  }

  static mutedText(isDark: boolean): string {
    return isDark ? '#A8FFFFFF' : '#9E000000';
  }

  /** 骨架屏容器表面底色（兼容深色色板、AMOLED 纯黑与浅色模式）。 */
  static skeletonSurface(isDark: boolean, paletteId: string = 'harmony_blue', pureBlack: boolean = false): string {
    if (isDark && pureBlack) {
      return '#FF0F131A';
    }
    return HarmonyThemeColors.card(isDark, paletteId);
  }

  /** 骨架屏主结构占位块底色（海报、主标题、头像与关键按钮）。 */
  static skeletonBlock(isDark: boolean, pureBlack: boolean = false): string {
    if (isDark) {
      return pureBlack ? '#22FFFFFF' : '#24FFFFFF';
    }
    return '#13000000';
  }

  /** 骨架屏次级占位块底色（副标题、元信息行与弱化底槽）。 */
  static skeletonSubtle(isDark: boolean, pureBlack: boolean = false): string {
    if (isDark) {
      return pureBlack ? '#13FFFFFF' : '#15FFFFFF';
    }
    return '#0A000000';
  }

  /** 骨架屏 GPU 平移扫光峰值高光色。 */
  static skeletonShimmerPeak(isDark: boolean, pureBlack: boolean = false): string {
    if (isDark) {
      return pureBlack ? '#24FFFFFF' : '#2CFFFFFF';
    }
    return '#70FFFFFF';
  }
}

/**
 * 鸿蒙运行时动态光感能力探测器：
 * 安全判断当前设备 OS 版本与算力档位，低版本系统零崩溃自动降级。
 */
export class HarmonyDynamicLight {
  private static cachedTier: HarmonyLightTier | null = null;
  private static cachedApi: number | null = null;

  static resetCache(): void {
    HarmonyDynamicLight.cachedTier = null;
    HarmonyDynamicLight.cachedApi = null;
  }

  static sdkApiVersion(): number {
    if (HarmonyDynamicLight.cachedApi !== null) {
      return HarmonyDynamicLight.cachedApi;
    }
    try {
      const api = deviceInfo.sdkApiVersion;
      HarmonyDynamicLight.cachedApi = typeof api === 'number' ? api : 12;
    } catch {
      HarmonyDynamicLight.cachedApi = 12;
    }
    return HarmonyDynamicLight.cachedApi;
  }

  static currentTier(): HarmonyLightTier {
    if (HarmonyDynamicLight.cachedTier !== null) {
      return HarmonyDynamicLight.cachedTier;
    }
    const api = HarmonyDynamicLight.sdkApiVersion();
    let immersiveSupported = false;
    let materialStateDisabled = false;
    if (api >= 26) {
      try {
        immersiveSupported = uiMaterial.isImmersiveMaterialSupported();
        const info = uiMaterial.getMaterialInfo();
        materialStateDisabled = info !== undefined && info.state === uiMaterial.MaterialState.DISABLE;
      } catch {
        immersiveSupported = false;
      }
    }
    let hdsLightSupported = false;
    if (api >= 20 && (!immersiveSupported || materialStateDisabled)) {
      try {
        const probe = new hdsEffect.HdsEffectBuilder();
        hdsLightSupported = probe !== undefined;
      } catch {
        hdsLightSupported = false;
      }
    }
    HarmonyDynamicLight.cachedTier = resolveHarmonyLightTier(
      api,
      immersiveSupported,
      materialStateDisabled,
      hdsLightSupported
    );
    return HarmonyDynamicLight.cachedTier;
  }

  static isImmersiveActive(dynamicLightEnabled?: boolean): boolean {
    const enabled = dynamicLightEnabled ?? (AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) ?? true);
    return enabled && HarmonyDynamicLight.currentTier() === 'harmonyos7_immersive';
  }

  static materialLevelLabel(): string {
    if (HarmonyDynamicLight.currentTier() !== 'harmonyos7_immersive') {
      return '标准分层';
    }
    try {
      const lvl = uiMaterial.getGlobalMaterialLevel();
      if (lvl === uiMaterial.MaterialLevel.EXQUISITE) { return '旗舰光感'; }
      if (lvl === uiMaterial.MaterialLevel.GENTLE) { return '均衡光感'; }
      return '流畅光感';
    } catch {
      return '动态光感';
    }
  }

  static tierLabel(): string {
    const tier = HarmonyDynamicLight.currentTier();
    if (tier === 'harmonyos7_immersive') {
      return `HarmonyOS 7 沉浸光感 · ${HarmonyDynamicLight.materialLevelLabel()}`;
    }
    if (tier === 'harmonyos6_hds_light') {
      return 'HarmonyOS 6 点光源光感（自动适配）';
    }
    return `标准分层质感（API ${HarmonyDynamicLight.sdkApiVersion()} 自动回退）`;
  }

  /**
   * 输入法沉浸模式（API 15+ 支持 `DARK_IMMERSIVE` / `LIGHT_IMMERSIVE`，低版本或关闭光感时退回默认键盘）。
   */
  static keyboardAppearance(isDark: boolean, dynamicLightEnabled?: boolean): KeyboardAppearance {
    const enabled = dynamicLightEnabled ?? (AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) ?? true);
    const code = resolveKeyboardAppearanceCode(HarmonyDynamicLight.sdkApiVersion(), isDark, enabled);
    if (code === 3) {
      return KeyboardAppearance.DARK_IMMERSIVE;
    }
    if (code === 2) {
      return KeyboardAppearance.LIGHT_IMMERSIVE;
    }
    return KeyboardAppearance.NONE_IMMERSIVE;
  }

  /**
   * 构造半模态 `bindSheet` 专属沉浸材质（遵循 API 26 官方建议：`THICK` 厚度 + 轻透底色 + 系统阴影）。
   */
  static createSheetMaterial(
    isDark: boolean,
    style: uiMaterial.ImmersiveStyle = uiMaterial.ImmersiveStyle.THICK
  ): uiMaterial.ImmersiveMaterial {
    return new uiMaterial.ImmersiveMaterial({
      style,
      materialColor: isDark ? '#42111725' : '#4CFFFFFF',
      colorInvert: false,
      applyShadow: true,
      interactive: false,
      lightEffect: null
    });
  }

  /**
   * 统一增强 `bindSheet` 的 `SheetOptions`：
   * - HarmonyOS 7（API 26+）且开启沉浸光感：注入 `systemMaterial` + `radiusRenderStrategy: RenderStrategy.OFFSCREEN`，
   *   并显式移除 `backgroundColor` 与 `blurStyle`，防止实色/旧模糊覆盖沉浸光感滤镜；
   * - 低版本系统或关闭沉浸光感：保留 `blurStyle` 与 `overlayFallback` 底色，API 26 关闭态显式写入 `Material.empty`。
   */
  static sheetOptions(
    isDark: boolean,
    options: SheetOptions,
    dynamicLightEnabled?: boolean,
    style: uiMaterial.ImmersiveStyle = uiMaterial.ImmersiveStyle.THICK
  ): SheetOptions {
    const enabled = dynamicLightEnabled ?? (AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) ?? true);
    if (enabled && HarmonyDynamicLight.currentTier() === 'harmonyos7_immersive') {
      try {
        options.systemMaterial = HarmonyDynamicLight.createSheetMaterial(isDark, style);
        options.radiusRenderStrategy = RenderStrategy.OFFSCREEN;
        options.backgroundColor = undefined;
        options.blurStyle = undefined;
        return options;
      } catch {
        // 运行时构造异常时安全回退至传统半模态模糊
      }
    }
    if (HarmonyDynamicLight.sdkApiVersion() >= 26) {
      try {
        options.systemMaterial = uiMaterial.Material.empty;
      } catch {
        options.systemMaterial = undefined;
      }
    }
    if (options.blurStyle === undefined) {
      options.blurStyle = BlurStyle.COMPONENT_REGULAR;
    }
    if (options.backgroundColor === undefined) {
      options.backgroundColor = HarmonyThemeColors.overlayFallback(isDark);
    }
    return options;
  }
}

/**
 * 鸿蒙多代际自适应动态光感修饰器（`AttributeModifier`）：
 * - HarmonyOS 7（API 26+）：纯净启用官方 `uiMaterial.ImmersiveMaterial`（零 `backgroundBlurStyle`/`backgroundColor` 冲突，
 *   按角色区分 `ULTRA_THIN`/`THIN`/`REGULAR`/`THICK` 厚度、交互形变与触控光效反馈）；
 * - HarmonyOS 6（API 20–25）：自动回退为 `hdsEffect.HdsEffectBuilder().pointLight(...)` 动态边缘受光；
 * - HarmonyOS 5 / 低版本（API 12–19）或关闭沉浸光感：显式清除 `ImmersiveMaterial` 并回退为分层底色 + `BlurStyle` + 细描边。
 */
export class HarmonySurfaceModifier implements AttributeModifier<CommonAttribute> {
  isDark: boolean;
  role: HarmonySurfaceRole;
  cornerRadius: number;
  accentHex: string;
  interactive: boolean;
  dynamicLightEnabled: boolean;
  pureBlack: boolean;

  constructor(
    isDark: boolean,
    role: HarmonySurfaceRole = 'card',
    cornerRadius: number = 16,
    accentHex: string = '#317AF7',
    interactive: boolean = false,
    dynamicLightEnabled: boolean = true,
    pureBlack?: boolean
  ) {
    this.isDark = isDark;
    this.role = role;
    this.cornerRadius = cornerRadius;
    this.accentHex = accentHex;
    this.interactive = interactive;
    this.dynamicLightEnabled = dynamicLightEnabled;
    this.pureBlack = pureBlack !== undefined
      ? pureBlack
      : (AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_PURE_BLACK) ?? false);
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    const tier = this.dynamicLightEnabled ? HarmonyDynamicLight.currentTier() : 'legacy_fallback';
    const useOpticalGlass = this.dynamicLightEnabled && (tier === 'harmonyos7_immersive' || tier === 'harmonyos6_hds_light');

    // 说明：HarmonyOS 7（API 26）ACE 引擎对 CommonMethod.systemMaterial() 存在严格作用域限制
    // （仅 Navigation 标题栏、Tabs TabBar、bindSheet、Dialog、Menu 等系统作用域容器生效，
    // 普通 Stack/Column/Button 调用会被运行时拒绝为 "Material inactive: out of scope"）。
    // 因此半模态弹窗与系统控件通过 module.json5 + SheetOptions.systemMaterial 启用官方 ImmersiveMaterial，
    // 自定义悬浮栏/胶囊/卡片则使用硬件加速光学 backgroundEffect + UIDesignKit hdsEffect.pointLight 实时受光，
    // 在 HarmonyOS 6/7 真机与模拟器上均零告警、零透明丢失、呈现真实通透折射与触控光感。
    if (useOpticalGlass) {
      this.applyOpticalSurface(instance);
    } else {
      this.applyFallbackSurface(instance);
    }

    if (useOpticalGlass &&
      (this.interactive || this.role === 'bar' || this.role === 'overlay' || this.role === 'pill')) {
      try {
        const fx = new hdsEffect.HdsEffectBuilder()
          .pointLight({
            sourceType: hdsEffect.PointLightSourceType.SOFT,
            illuminatedType: this.role === 'bar' || this.role === 'overlay'
              ? hdsEffect.PointLightIlluminatedType.DEFAULT_FEATHERING_BORDER
              : hdsEffect.PointLightIlluminatedType.BORDER_CONTENT
          })
          .buildEffect();
        instance.visualEffect(fx);
      } catch {
        // 运行时不支持 UIDesignKit 点光源时保留上方光学毛玻璃材质
      }
    }
  }

  applyPressedAttribute(instance: CommonAttribute): void {
    if (this.interactive) {
      instance.opacity(0.92);
      instance.lightUpEffect(1.0);
    }
  }

  private applyOpticalSurface(instance: CommonAttribute): void {
    if (this.role === 'bar') {
      instance.backgroundColor(Color.Transparent);
      instance.backgroundEffect({
        radius: 36,
        saturation: this.isDark ? 1.38 : 1.16,
        brightness: this.isDark ? 1.06 : 1.02,
        color: this.isDark ? '#88111827' : '#B8FFFFFF',
        adaptiveColor: AdaptiveColor.DEFAULT
      });
      instance.border({
        width: 0.85,
        color: this.isDark ? '#42FFFFFF' : '#D8FFFFFF',
        radius: this.cornerRadius
      });
      instance.shadow({
        radius: this.isDark ? 26 : 20,
        color: this.isDark ? '#6E000000' : '#240F172A',
        offsetY: 8
      });
      return;
    }
    if (this.role === 'overlay') {
      instance.backgroundColor(Color.Transparent);
      instance.backgroundEffect({
        radius: 44,
        saturation: this.isDark ? 1.30 : 1.12,
        brightness: this.isDark ? 1.04 : 1.0,
        color: this.isDark ? '#CC131926' : '#E0FFFFFF',
        adaptiveColor: AdaptiveColor.DEFAULT
      });
      instance.border({
        width: 0.8,
        color: this.isDark ? '#32FFFFFF' : '#24000000',
        radius: this.cornerRadius
      });
      instance.shadow({
        radius: this.isDark ? 30 : 22,
        color: this.isDark ? '#78000000' : '#260F172A',
        offsetY: 10
      });
      return;
    }
    if (this.role === 'pill') {
      instance.backgroundColor(Color.Transparent);
      instance.backgroundEffect({
        radius: 28,
        saturation: this.isDark ? 1.32 : 1.14,
        brightness: this.isDark ? 1.08 : 1.02,
        color: this.isDark ? '#9E182132' : '#CCFFFFFF',
        adaptiveColor: AdaptiveColor.DEFAULT
      });
      instance.border({
        width: 0.75,
        color: this.isDark ? '#38FFFFFF' : '#26000000',
        radius: this.cornerRadius
      });
      instance.shadow({
        radius: this.isDark ? 12 : 8,
        color: this.isDark ? '#3C000000' : '#16000000',
        offsetY: 3
      });
      return;
    }
    const paletteId = AppStorage.get<string>(HarmonyAppearanceStore.KEY_PALETTE_ID) ?? 'harmony_blue';
    instance.backgroundColor(HarmonyThemeColors.card(this.isDark, paletteId, this.pureBlack));
    instance.border({
      width: 0.65,
      color: this.isDark && this.pureBlack ? '#10FFFFFF' : (this.isDark ? '#24FFFFFF' : '#16000000'),
      radius: this.cornerRadius
    });
    instance.shadow({
      radius: this.isDark ? 10 : 6,
      color: this.isDark ? '#24000000' : '#10000000',
      offsetY: 2
    });
  }

  private applyFallbackSurface(instance: CommonAttribute): void {
    if (this.role === 'bar') {
      instance.backgroundColor(HarmonyThemeColors.barFallback(this.isDark));
      instance.backgroundBlurStyle(BlurStyle.COMPONENT_REGULAR, {
        colorMode: this.isDark ? ThemeColorMode.DARK : ThemeColorMode.LIGHT,
        adaptiveColor: AdaptiveColor.DEFAULT
      });
      instance.border({
        width: 0.9,
        color: this.isDark ? '#38FFFFFF' : '#CCFFFFFF',
        radius: this.cornerRadius
      });
      instance.shadow({
        radius: this.isDark ? 24 : 18,
        color: this.isDark ? '#66000000' : '#200F172A',
        offsetY: 8
      });
      return;
    }
    if (this.role === 'overlay') {
      instance.backgroundColor(HarmonyThemeColors.overlayFallback(this.isDark));
      instance.backgroundBlurStyle(BlurStyle.COMPONENT_THICK, {
        colorMode: this.isDark ? ThemeColorMode.DARK : ThemeColorMode.LIGHT,
        adaptiveColor: AdaptiveColor.DEFAULT
      });
      instance.border({
        width: 0.7,
        color: this.isDark ? '#24FFFFFF' : '#18000000',
        radius: this.cornerRadius
      });
      return;
    }
    if (this.role === 'pill') {
      instance.backgroundColor(HarmonyThemeColors.pillFallback(this.isDark));
      instance.backgroundBlurStyle(BlurStyle.COMPONENT_THICK, {
        colorMode: this.isDark ? ThemeColorMode.DARK : ThemeColorMode.LIGHT,
        adaptiveColor: AdaptiveColor.DEFAULT
      });
      instance.border({
        width: 0.7,
        color: this.isDark ? '#28FFFFFF' : '#1A000000',
        radius: this.cornerRadius
      });
      instance.shadow({
        radius: this.isDark ? 10 : 8,
        color: this.isDark ? '#32000000' : '#14000000',
        offsetY: 3
      });
      return;
    }
    const paletteId = AppStorage.get<string>(HarmonyAppearanceStore.KEY_PALETTE_ID) ?? 'harmony_blue';
    instance.backgroundColor(HarmonyThemeColors.card(this.isDark, paletteId, this.pureBlack));
    instance.border({
      width: 0.6,
      color: HarmonyThemeColors.borderSubtle(this.isDark, this.pureBlack),
      radius: this.cornerRadius
    });
    instance.shadow({
      radius: this.isDark ? 8 : 6,
      color: this.isDark ? '#20000000' : '#0E000000',
      offsetY: 2
    });
  }
}
