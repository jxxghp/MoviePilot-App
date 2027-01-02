import {
  UIAbility,
  Want,
  AbilityConstant,
  Configuration,
  ConfigurationConstant,
  EnvironmentCallback,
  common
} from '@kit.AbilityKit';
import type { rpc } from '@kit.IPCKit';
import { display, window, KeyboardAvoidMode } from '@kit.ArkUI';
import { pushService } from '@kit.PushKit';
import {
  HarmonyAdaptiveLayout, HarmonyAppearanceStore, PlaybackPreferencesStore, harmonySystemLanguages
} from '@moviepilot/design_system';
import {
  RustCoreBridge,
  MoviePilotRepository,
  MpImageLoader,
  HarmonyBusinessNotifications,
  NativeHuksStore,
  CloudflareAccessOAuthManager,
  PasskeyAuthManager
} from '@moviepilot/core_rust_bridge';
import { HarmonyWidgetSyncService } from '../widget/HarmonyWidgetSyncService';

/** FormKit 后台 call 回调空返回值占位（无需引入运行时 IPCKit 模块）。 */
class WidgetCalleeEmptyResult implements rpc.Parcelable {
  marshalling(_dataOut: rpc.MessageSequence): boolean {
    return true;
  }

  unmarshalling(_dataIn: rpc.MessageSequence): boolean {
    return true;
  }
}

/**
 * MoviePilot HarmonyOS NEXT / HarmonyOS 7 主 EntryAbility：
 * - 初始化 `NativeHuksStore` 安全凭据与持久化存储，开启 `KeyboardAvoidMode.RESIZE` 软键盘避让；
 * - 实时追踪窗口宽高（vp）与多端自适应断点（`sm / md / lg`）；
 * - 拦截并分发 `moviepilot://` 深度链接、桌面卡片路由参数与音视频文件直放请求。
 */
export default class EntryAbility extends UIAbility {
  private static mainWin: window.Window | null = null;
  static mainWindow: window.Window | null = null;
  private static activeAbility: EntryAbility | null = null;
  private static appCtx: common.UIAbilityContext | null = null;
  private static windowLoaded: boolean = false;
  private static appearanceHydrated: boolean = false;
  private static lastAppliedColorMode: ConfigurationConstant.ColorMode | null = null;
  static storeInitPromise: Promise<void> | null = null;
  private envCallbackId: number = -1;
  private agentForeground: boolean = false;
  private agentWindowStageAvailable: boolean = false;
  private pushRefresh: ((token: string) => void) | null = null;
  private foldStatusListener: ((status: display.FoldStatus) => void) | null = null;
  private foldDisplayModeListener: ((mode: display.FoldDisplayMode) => void) | null = null;
  private displayChangeListener: ((displayId: number) => void) | null = null;
  private windowSizeListener: ((size: window.Size) => void) | null = null;
  private avoidAreaListener: ((opts: window.AvoidAreaOptions) => void) | null = null;
  private windowStatusListener: ((status: window.WindowStatusType) => void) | null = null;

  /** 将应用外观模式映射为 HarmonyOS ApplicationContext.setColorMode 枚举，确保 system 释放覆盖以跟随系统。 */
  static resolveApplicationColorMode(mode: string | undefined): ConfigurationConstant.ColorMode {
    const normalized = HarmonyAppearanceStore.normalizeMode(mode);
    if (normalized === 'light') {
      return ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    }
    if (normalized === 'system') {
      return ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    }
    return ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  /** 解析明确的系统深浅色配置，忽略 `COLOR_MODE_NOT_SET` 与未定义值避免误判为浅色。 */
  static parseExplicitSystemDark(colorMode: ConfigurationConstant.ColorMode | undefined): boolean | null {
    if (colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
      return true;
    }
    if (colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT) {
      return false;
    }
    return null;
  }

  /** 从当前上下文刷新系统深浅色；仅在跟随系统或外观尚未水合时采信，避免把强制覆盖值误当系统值。 */
  private static refreshSystemColorModeFromContext(): void {
    const ctx = EntryAbility.appCtx;
    if (!ctx) {
      return;
    }
    const mode = HarmonyAppearanceStore.normalizeMode(AppStorage.get<string>(HarmonyAppearanceStore.KEY_MODE));
    if (EntryAbility.appearanceHydrated && mode !== 'system') {
      return;
    }
    const explicitDark = EntryAbility.parseExplicitSystemDark(ctx.config.colorMode);
    if (explicitDark !== null) {
      HarmonyAppearanceStore.syncSystemDark(explicitDark);
    }
  }

  /** 外观快照恢复完成后调用，解除冷启动延迟并向系统下发真实应用级颜色模式。 */
  static markAppearanceHydratedAndSync(): void {
    EntryAbility.appearanceHydrated = true;
    const mode = HarmonyAppearanceStore.normalizeMode(AppStorage.get<string>(HarmonyAppearanceStore.KEY_MODE));
    if (mode === 'system') {
      EntryAbility.refreshSystemColorModeFromContext();
    }
    const isDark = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? (mode !== 'light');
    EntryAbility.syncWindowAppearance(isDark, mode);
  }

  /** 用户在设置页切换外观模式后同步应用级 colorMode 与窗口状态栏配色。 */
  static syncAppearanceMode(modeOverride?: string): void {
    EntryAbility.appearanceHydrated = true;
    const mode = HarmonyAppearanceStore.normalizeMode(
      modeOverride ?? AppStorage.get<string>(HarmonyAppearanceStore.KEY_MODE)
    );
    const isDark = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? (mode !== 'light');
    EntryAbility.syncWindowAppearance(isDark, mode);
  }

  /**
   * 同步窗口底色、状态栏/导航栏图标配色及应用级颜色模式：
   * - 遵守 HarmonyOS 约束，仅在 `loadContent` 完成且外观配置水合后再调用 `ApplicationContext.setColorMode`；
   * - `system` 模式必须下发 `COLOR_MODE_NOT_SET`，避免覆盖锁定导致系统深浅色切换回调失效。
   */
  static syncWindowAppearance(isDark: boolean, modeOverride?: string): void {
    try {
      const mode = HarmonyAppearanceStore.normalizeMode(
        modeOverride ?? AppStorage.get<string>(HarmonyAppearanceStore.KEY_MODE)
      );
      let effectiveDark = isDark;
      if (EntryAbility.appCtx && EntryAbility.windowLoaded && EntryAbility.appearanceHydrated) {
        const targetColorMode = EntryAbility.resolveApplicationColorMode(mode);
        if (EntryAbility.lastAppliedColorMode !== targetColorMode) {
          const prevColorMode = EntryAbility.lastAppliedColorMode;
          EntryAbility.lastAppliedColorMode = targetColorMode;
          try {
            EntryAbility.appCtx.getApplicationContext().setColorMode(targetColorMode);
          } catch {
            EntryAbility.lastAppliedColorMode = prevColorMode;
          }
          if (targetColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET) {
            EntryAbility.refreshSystemColorModeFromContext();
            effectiveDark = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? effectiveDark;
          }
        }
      }
      const win = EntryAbility.mainWindow ?? EntryAbility.mainWin;
      if (win) {
        try {
          win.setWindowBackgroundColor(effectiveDark ? '#000000' : '#F4F6FA');
        } catch {
          // ignore window background color sync error on unsupported targets
        }
        const contentColor = effectiveDark ? '#FFFFFF' : '#182431';
        win.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          statusBarContentColor: contentColor,
          navigationBarColor: '#00000000',
          navigationBarContentColor: contentColor
        });
      }
    } catch {
      // ignore system bar sync error on unsupported targets
    }
  }

  /** 初始化存储与外观，认证和首批卡片同步等待根页面完成恢复后再执行。 */
  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    HarmonyAppearanceStore.initDefaults();
    HarmonyAppearanceStore.ensureAppStorageDefaults();
    HarmonyAppearanceStore.syncSystemLanguage(harmonySystemLanguages(this.context.config.language));
    PlaybackPreferencesStore.ensureAppStorageDefaults();
    EntryAbility.appCtx = this.context;
    EntryAbility.windowLoaded = false;
    EntryAbility.appearanceHydrated = false;
    EntryAbility.lastAppliedColorMode = null;

    // 在调用任何 setColorMode 覆盖前，先捕获系统最原始的真实深浅色状态
    this.syncSystemColorMode(this.context.config.colorMode);
    this.registerEnvironmentColorModeListener();
    this.listenForPushToken();
    if (typeof this.registerWidgetCallee === 'function') {
      this.registerWidgetCallee();
    }

    EntryAbility.storeInitPromise = Promise.all([
      NativeHuksStore.shared().init(this.context).then(async () => {
        try {
          const appearanceJson = await NativeHuksStore.shared().loadAppearanceJson();
          if (appearanceJson.length > 2) {
            HarmonyAppearanceStore.importSnapshot(appearanceJson);
          }
        } catch {
          // ignore appearance snapshot hydration failure
        }
        EntryAbility.markAppearanceHydratedAndSync();
      }),
      PlaybackPreferencesStore.init(this.context)
    ]).then(() => {});
    this.handleIncomingWant(want);
  }

  /** 撤销本实例秘密展示资格并释放环境监听，不影响仍前台的另一 Ability 实例。 */
  onDestroy(): void {
    this.agentForeground = false;
    this.agentWindowStageAvailable = false;
    this.syncAgentPresentation();
    if (typeof this.unregisterWidgetCallee === 'function') {
      this.unregisterWidgetCallee();
    }
    if (this.pushRefresh) {
      try { pushService.off('tokenUpdate', this.pushRefresh); } catch {}
      this.pushRefresh = null;
    }
    if (this.envCallbackId >= 0) {
      try {
        this.context.getApplicationContext().off('environment', this.envCallbackId).catch(() => {});
      } catch {
        // ignore unregister failure
      }
      this.envCallbackId = -1;
    }
  }

  /** 前台恢复仅刷新已经激活的内存会话，不抢先恢复持久认证或清除待恢复缓存。 */
  onForeground(): void {
    this.agentForeground = true;
    this.syncAgentPresentation();
    PasskeyAuthManager.shared().notifyAppForegrounded();
    if (EntryAbility.appearanceHydrated) {
      const mode = HarmonyAppearanceStore.normalizeMode(AppStorage.get<string>(HarmonyAppearanceStore.KEY_MODE));
      if (mode === 'system') {
        this.syncSystemColorMode(this.context.config.colorMode);
      }
    }
    // 冷启动认证由根页面恢复；恢复前不把内存中的暂时空会话当作注销清理。
    if (MoviePilotRepository.shared().token.length > 0) {
      HarmonyWidgetSyncService.shared().syncAll(this.context).catch(() => {});
      HarmonyBusinessNotifications.shared().resume(this.context);
    }
  }

  /** 应用完全不可见时立即清秘密；普通消息、选择回调和系统选择器归属继续保留。 */
  onBackground(): void {
    this.agentForeground = false;
    this.syncAgentPresentation();
  }

  /** 通过实际前台窗口管理当前 Ability 的助手展示。 */
  private syncAgentPresentation(): void {
    const visible = this.agentForeground && this.agentWindowStageAvailable;
    MoviePilotRepository.shared().setAgentApplicationForeground(this, visible);
  }

  /** 在支持令牌更新回调的系统上复用账号绑定，不把旧通知投递给新登录账号。 */
  private listenForPushToken(): void {
    if (!canIUse('SystemCapability.Push.PushService')) { return; }
    const listener = (token: string): void => { HarmonyBusinessNotifications.shared().resume(this.context, token); };
    try {
      pushService.on('tokenUpdate', this, listener);
      this.pushRefresh = listener;
    } catch {
      // 较早系统由回前台时的显式令牌读取覆盖更新。
    }
  }

  /** 接收新的系统入口并分发深链、卡片动作和媒体文件。 */
  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.handleIncomingWant(want);
  }

  /** 系统配置变化时同步深浅色和未设置偏好的界面语言。 */
  onConfigurationUpdate(newConfig: Configuration): void {
    this.syncSystemColorMode(newConfig.colorMode);
    HarmonyAppearanceStore.syncSystemLanguage(harmonySystemLanguages(newConfig.language));
  }

  /** 注册应用级环境监听，与 UIAbility.onConfigurationUpdate 双保险响应系统深浅色切换。 */
  private registerEnvironmentColorModeListener(): void {
    try {
      const envCallback: EnvironmentCallback = {
        onConfigurationUpdated: (config: Configuration): void => {
          this.syncSystemColorMode(config.colorMode);
        },
        onMemoryLevel: (_level: AbilityConstant.MemoryLevel): void => {
          // no-op
        }
      };
      this.envCallbackId = this.context.getApplicationContext().on('environment', envCallback);
    } catch {
      this.envCallbackId = -1;
    }
  }

  /** 记录明确的系统深浅色，并在跟随系统时更新当前窗口外观。 */
  private syncSystemColorMode(colorMode: ConfigurationConstant.ColorMode | undefined): void {
    const explicitDark = EntryAbility.parseExplicitSystemDark(colorMode);
    if (explicitDark === null) {
      return;
    }
    const mode = HarmonyAppearanceStore.normalizeMode(AppStorage.get<string>(HarmonyAppearanceStore.KEY_MODE));
    if (EntryAbility.appearanceHydrated && mode !== 'system') {
      return;
    }
    const nextIsDark = HarmonyAppearanceStore.syncSystemDark(explicitDark);
    if (EntryAbility.appearanceHydrated && mode === 'system') {
      EntryAbility.syncWindowAppearance(nextIsDark, 'system');
    }
  }

  /** 将有效像素尺寸换算为 vp，窗口上下文不可用时按屏幕密度回退。 */
  private pxToVp(px: number, win?: window.Window | null): number {
    if (!Number.isFinite(px) || px <= 0) {
      return 0;
    }
    if (win) {
      try {
        const vpVal = win.getUIContext().px2vp(px);
        if (Number.isFinite(vpVal) && vpVal > 0) {
          return Math.round(vpVal);
        }
      } catch {
        // UIContext 尚未就绪时回退至屏幕像素密度换算
      }
    }
    try {
      const disp = display.getDefaultDisplaySync();
      const density = disp.densityPixels > 0 ? disp.densityPixels : 3;
      return Math.round(px / density);
    } catch {
      return Math.round(px / 3);
    }
  }

  /** 更新窗口尺寸与响应式断点，忽略尚未初始化的零尺寸。 */
  private updateWindowMetricsFromPx(widthPx: number, heightPx: number = 0, win?: window.Window | null): void {
    try {
      const widthVp = this.pxToVp(widthPx, win);
      if (widthVp > 0) {
        const bp = HarmonyAdaptiveLayout.resolveBreakpoint(widthVp);
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP, widthVp);
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_BREAKPOINT, bp);
      }
      if (heightPx > 0) {
        const heightVp = this.pxToVp(heightPx, win);
        if (heightVp > 0) {
          AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP, heightVp);
        }
      }
    } catch {
      // ignore display query failure
    }
  }

  /** 汇总系统栏、刘海与导航指示区，更新四边安全区。 */
  private updateAvoidAreas(win: window.Window): void {
    try {
      const types: window.AvoidAreaType[] = [
        window.AvoidAreaType.TYPE_SYSTEM,
        window.AvoidAreaType.TYPE_CUTOUT,
        window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR
      ];
      let topPx = 0;
      let bottomPx = 0;
      let leftPx = 0;
      let rightPx = 0;
      for (let i = 0; i < types.length; i++) {
        try {
          const area = win.getWindowAvoidArea(types[i]);
          if (area) {
            topPx = Math.max(topPx, area.topRect ? area.topRect.height : 0);
            bottomPx = Math.max(bottomPx, area.bottomRect ? area.bottomRect.height : 0);
            leftPx = Math.max(leftPx, area.leftRect ? area.leftRect.width : 0);
            rightPx = Math.max(rightPx, area.rightRect ? area.rightRect.width : 0);
          }
        } catch {
          // ignore unsupported avoid area type on older runtimes
        }
      }
      AppStorage.setOrCreate('mp_top_avoid_px', topPx);
      AppStorage.setOrCreate('mp_bottom_avoid_px', bottomPx);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAFE_TOP_VP, this.pxToVp(topPx, win));
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP, this.pxToVp(bottomPx, win));
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP, this.pxToVp(leftPx, win));
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP, this.pxToVp(rightPx, win));
    } catch {
      // ignore avoid area query failure
    }
  }

  /** 更新窗口形态（全屏 / 分屏 / 浮窗 / 最大化）。 */
  private updateWindowStatus(rawStatus: window.WindowStatusType): void {
    const statusName = HarmonyAdaptiveLayout.resolveWindowStatusName(rawStatus);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_WINDOW_STATUS, statusName);
  }

  /**
   * 同步折叠屏硬件能力、当前折叠姿态（含双轴三折叠）、显示模式与折痕避让矩形（窗口相对 vp）。
   * 折叠屏开合、悬停切换与旋转后均会触发本方法，驱动页面零丢状态实时重排。
   */
  private updateFoldableState(win?: window.Window | null): void {
    let foldable = false;
    try {
      foldable = display.isFoldable();
    } catch {
      foldable = false;
    }
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IS_FOLDABLE, foldable);
    if (!foldable) {
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_FOLD_STATUS, 'unknown');
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_FOLD_DISPLAY_MODE, 'unknown');
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_ORIENTATION, 'none');
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_TOP_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_BOTTOM_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_LEFT_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_RIGHT_VP, 0);
      return;
    }
    let statusName = 'unknown';
    try {
      statusName = HarmonyAdaptiveLayout.resolveFoldStatusName(display.getFoldStatus());
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_FOLD_STATUS, statusName);
    } catch {
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_FOLD_STATUS, 'unknown');
    }
    let modeName = 'unknown';
    try {
      modeName = HarmonyAdaptiveLayout.resolveFoldDisplayModeName(display.getFoldDisplayMode());
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_FOLD_DISPLAY_MODE, modeName);
    } catch {
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_FOLD_DISPLAY_MODE, 'unknown');
    }
    // 折叠态外屏或单外屏显示模式下强制清空折痕区，避免部分机型仍返回内屏折痕坐标。
    if (statusName === 'folded' || modeName === 'sub') {
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_ORIENTATION, 'none');
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_TOP_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_BOTTOM_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_LEFT_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_RIGHT_VP, 0);
      return;
    }
    try {
      const region = display.getCurrentFoldCreaseRegion();
      const targetWin = win ?? EntryAbility.mainWindow ?? EntryAbility.mainWin;
      const winProps = targetWin ? targetWin.getWindowProperties() : null;
      const originLeftPx = winProps && winProps.windowRect ? winProps.windowRect.left : 0;
      const originTopPx = winProps && winProps.windowRect ? winProps.windowRect.top : 0;
      const widthVp = AppStorage.get<number>(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) ?? 412;
      const heightVp = AppStorage.get<number>(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) ?? 892;
      const rects = region && Array.isArray(region.creaseRects) ? region.creaseRects : [];
      const crease = HarmonyAdaptiveLayout.parseCreaseRect(
        rects,
        (px: number) => this.pxToVp(px, targetWin),
        widthVp,
        heightVp,
        originLeftPx,
        originTopPx
      );
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_ORIENTATION, crease.orientation);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_TOP_VP, crease.topVp);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_BOTTOM_VP, crease.bottomVp);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_LEFT_VP, crease.leftVp);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_RIGHT_VP, crease.rightVp);
    } catch {
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_ORIENTATION, 'none');
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_TOP_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_BOTTOM_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_LEFT_VP, 0);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_RIGHT_VP, 0);
    }
  }

  /** 供根页面在布局尺寸变化（如折叠屏开合、旋转、分屏）时同步刷新安全区与折叠姿态。 */
  static refreshFormFactorState(): void {
    const inst = EntryAbility.activeAbility;
    const win = EntryAbility.mainWindow ?? EntryAbility.mainWin;
    if (!inst) {
      return;
    }
    if (win) {
      inst.updateAvoidAreas(win);
      inst.updateFoldableState(win);
    }
  }

  /** 注册折叠屏姿态、显示模式、屏幕切换与窗口状态监听；重复注册前先解绑防止泄露。 */
  private registerFormFactorListeners(win: window.Window): void {
    this.unregisterFormFactorListeners(win);
    const refreshFromWindow = (): void => {
      try {
        const props = win.getWindowProperties();
        if (props && props.windowRect && props.windowRect.width > 0) {
          this.updateWindowMetricsFromPx(props.windowRect.width, props.windowRect.height, win);
        }
      } catch {
        // ignore transient window property error
      }
      this.updateAvoidAreas(win);
      this.updateFoldableState(win);
    };
    const refreshWithPostLayoutCheck = (): void => {
      refreshFromWindow();
      setTimeout(() => {
        if (EntryAbility.activeAbility === this) {
          refreshFromWindow();
        }
      }, 180);
    };

    try {
      const sizeListener = (size: window.Size): void => {
        if (size && size.width > 0) {
          this.updateWindowMetricsFromPx(size.width, size.height, win);
          this.updateAvoidAreas(win);
          this.updateFoldableState(win);
        }
      };
      win.on('windowSizeChange', sizeListener);
      this.windowSizeListener = sizeListener;
    } catch {
      // ignore listener registration failure
    }
    try {
      const avoidListener = (_opts: window.AvoidAreaOptions): void => {
        this.updateAvoidAreas(win);
      };
      win.on('avoidAreaChange', avoidListener);
      this.avoidAreaListener = avoidListener;
    } catch {
      // ignore listener registration failure
    }
    try {
      const statusListener = (status: window.WindowStatusType): void => {
        this.updateWindowStatus(status);
        refreshWithPostLayoutCheck();
      };
      win.on('windowStatusChange', statusListener);
      this.windowStatusListener = statusListener;
    } catch {
      // ignore windowStatusChange registration on older runtimes
    }
    try {
      const foldListener = (_status: display.FoldStatus): void => {
        refreshWithPostLayoutCheck();
      };
      display.on('foldStatusChange', foldListener);
      this.foldStatusListener = foldListener;
    } catch {
      // ignore on non-foldable or restricted runtimes
    }
    try {
      const modeListener = (_mode: display.FoldDisplayMode): void => {
        refreshWithPostLayoutCheck();
      };
      display.on('foldDisplayModeChange', modeListener);
      this.foldDisplayModeListener = modeListener;
    } catch {
      // ignore on non-foldable or restricted runtimes
    }
    try {
      const dispListener = (_displayId: number): void => {
        refreshWithPostLayoutCheck();
      };
      display.on('change', dispListener);
      this.displayChangeListener = dispListener;
    } catch {
      // ignore display change listener failure
    }
  }

  /** 解绑窗口尺寸、安全区、窗口形态与折叠屏姿态监听。 */
  private unregisterFormFactorListeners(win?: window.Window | null): void {
    const targetWin = win ?? EntryAbility.mainWindow ?? EntryAbility.mainWin;
    if (targetWin) {
      if (this.windowSizeListener) {
        try { targetWin.off('windowSizeChange', this.windowSizeListener); } catch {}
        this.windowSizeListener = null;
      }
      if (this.avoidAreaListener) {
        try { targetWin.off('avoidAreaChange', this.avoidAreaListener); } catch {}
        this.avoidAreaListener = null;
      }
      if (this.windowStatusListener) {
        try { targetWin.off('windowStatusChange', this.windowStatusListener); } catch {}
        this.windowStatusListener = null;
      }
    }
    if (this.foldStatusListener) {
      try { display.off('foldStatusChange', this.foldStatusListener); } catch {}
      this.foldStatusListener = null;
    }
    if (this.foldDisplayModeListener) {
      try { display.off('foldDisplayModeChange', this.foldDisplayModeListener); } catch {}
      this.foldDisplayModeListener = null;
    }
    if (this.displayChangeListener) {
      try { display.off('change', this.displayChangeListener); } catch {}
      this.displayChangeListener = null;
    }
  }

  /** 初始化主窗口、全屏与键盘避让，并监听尺寸、安全区、窗口形态与折叠屏变化。 */
  onWindowStageCreate(windowStage: window.WindowStage): void {
    EntryAbility.activeAbility = this;
    if (this.context && typeof this.context.cacheDir === 'string' && this.context.cacheDir.length > 0) {
      MpImageLoader.configureDiskCache(this.context.cacheDir);
    }
    this.agentWindowStageAvailable = true;
    this.syncAgentPresentation();
    try {
      const syncWin = windowStage.getMainWindowSync();
      if (syncWin) {
        EntryAbility.mainWin = syncWin;
        EntryAbility.mainWindow = syncWin;
        const isDarkInit = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? true;
        try {
          syncWin.setWindowBackgroundColor(isDarkInit ? '#000000' : '#F4F6FA');
        } catch {
          // ignore window background color error
        }
        syncWin.setWindowLayoutFullScreen(true).catch(() => {});
        EntryAbility.syncWindowAppearance(isDarkInit);
        const syncProps = syncWin.getWindowProperties();
        if (syncProps && syncProps.windowRect && syncProps.windowRect.width > 0) {
          this.updateWindowMetricsFromPx(syncProps.windowRect.width, syncProps.windowRect.height, syncWin);
        }
        this.updateAvoidAreas(syncWin);
        try {
          this.updateWindowStatus(syncWin.getWindowStatus());
        } catch {
          // ignore on older runtimes
        }
        this.updateFoldableState(syncWin);
      }
    } catch {
      // fallback to async main window
    }
    windowStage.loadContent('pages/Index', () => {
      EntryAbility.windowLoaded = true;
      EntryAbility.syncWindowAppearance(AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? true);
      windowStage.getMainWindow((err, win) => {
        if (!err && win) {
          EntryAbility.mainWin = win;
          EntryAbility.mainWindow = win;
          try {
            win.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
          } catch {
            // ignore keyboard avoid mode error on older runtimes
          }
          try {
            win.setWindowLayoutFullScreen(true).then(() => {
              EntryAbility.syncWindowAppearance(AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? true);
              this.updateAvoidAreas(win);
              this.updateFoldableState(win);
            }).catch(() => {});
            EntryAbility.syncWindowAppearance(AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? true);
            const props = win.getWindowProperties();
            if (props && props.windowRect && props.windowRect.width > 0) {
              this.updateWindowMetricsFromPx(props.windowRect.width, props.windowRect.height, win);
            }
            this.updateAvoidAreas(win);
            try {
              this.updateWindowStatus(win.getWindowStatus());
            } catch {
              // ignore on older runtimes
            }
            this.updateFoldableState(win);
            this.registerFormFactorListeners(win);
          } catch {
            // ignore avoid area or listener setup failure
          }
        }
      });
    });
  }

  /** 窗口销毁先撤销本实例秘密展示资格，再清理监听、加载标记和外观基线。 */
  onWindowStageDestroy(): void {
    this.agentWindowStageAvailable = false;
    this.syncAgentPresentation();
    this.unregisterFormFactorListeners();
    if (EntryAbility.activeAbility === this) {
      EntryAbility.activeAbility = null;
    }
    EntryAbility.windowLoaded = false;
    EntryAbility.lastAppliedColorMode = null;
  }

  /** 注册 FormKit 后台 `call` 通道，响应正在播放卡片的静音/切歌指令而不强制拉起前台界面。 */
  private registerWidgetCallee(): void {
    try {
      if (!this.callee || typeof this.callee.on !== 'function') {
        return;
      }
      this.callee.on('audioCmd', (data: rpc.MessageSequence): rpc.Parcelable => {
        try {
          const raw = data.readString();
          if (raw && raw.length > 0) {
            const parsed = JSON.parse(raw) as Record<string, Object>;
            const audioCmd = parsed['audioCmd'] !== undefined ? String(parsed['audioCmd']).trim() : '';
            const pluginId = parsed['pluginId'] !== undefined ? String(parsed['pluginId']).trim() : '';
            if (audioCmd.length > 0) {
              this.dispatchWidgetAudioEvent(audioCmd, '', pluginId, '');
            }
          }
        } catch {
          // ignore malformed callee payload
        }
        return new WidgetCalleeEmptyResult();
      });
    } catch {
      // ignore callee registration failure on unsupported runtimes
    }
  }

  /** 注销 FormKit 后台 `call` 通道监听。 */
  private unregisterWidgetCallee(): void {
    try {
      if (this.callee && typeof this.callee.off === 'function') {
        this.callee.off('audioCmd');
      }
    } catch {
      // ignore callee unregister failure
    }
  }

  /** 统一派发桌面卡片音频播控或插件动作事件，并同步刷新卡片乐观状态。 */
  private dispatchWidgetAudioEvent(audioCmd: string, widgetAction: string, pluginId: string, widgetKey: string): void {
    const eventPayload: Record<string, Object> = {
      'kind': audioCmd.length > 0 ? 'audio' : 'widget',
      'type': audioCmd.length > 0 ? 'nowPlaying' : 'pluginAction',
      'command': audioCmd.length > 0 ? audioCmd : widgetAction,
      'actionId': widgetAction.length > 0 ? widgetAction : audioCmd,
      'pluginId': pluginId,
      'widgetKey': widgetKey,
      'timestamp': Date.now()
    };
    AppStorage.setOrCreate('mp_pending_widget_plugin_event', JSON.stringify(eventPayload));
    if (audioCmd.length > 0) {
      HarmonyWidgetSyncService.shared().applyNowPlayingCommand(this.context, audioCmd, pluginId).catch(() => {});
    }
  }

  /** 解析系统入口参数，将卡片播控、插件动作与媒体路由交给主页面消费。 */
  private handleIncomingWant(want: Want): void {
    const notification = HarmonyBusinessNotifications.intentFromWant(want);
    if (notification) {
      AppStorage.setOrCreate(HarmonyBusinessNotifications.PENDING_INTENT, JSON.stringify(notification));
      return;
    }
    const params = want.parameters;
    if (params) {
      const audioCmd = params['audioCmd'] !== undefined ? String(params['audioCmd']).trim() : '';
      const widgetAction = params['widgetAction'] !== undefined ? String(params['widgetAction']).trim() : '';
      const pluginId = params['pluginId'] !== undefined ? String(params['pluginId']).trim() : '';
      const widgetKey = params['widgetKey'] !== undefined ? String(params['widgetKey']).trim() : '';
      if (audioCmd.length > 0 || widgetAction.length > 0) {
        this.dispatchWidgetAudioEvent(audioCmd, widgetAction, pluginId, widgetKey);
      }
    }

    let rawTarget = want.uri ?? '';
    if (rawTarget.length === 0 && params) {
      if (params['uri'] !== undefined) {
        rawTarget = String(params['uri']);
      } else if (params['route'] !== undefined) {
        rawTarget = String(params['route']);
      } else if (params['pluginId'] !== undefined && String(params['pluginId']).trim().length > 0
        && params['audioCmd'] === undefined) {
        const pid = encodeURIComponent(String(params['pluginId']).trim());
        const surf = params['surface'] !== undefined && String(params['surface']).trim() === 'config'
          ? 'config'
          : 'data';
        rawTarget = `moviepilot://plugin/${pid}?surface=${surf}`;
      }
    }
    if (!rawTarget) { return; }
    if (rawTarget.toLowerCase().startsWith('moviepilot://oauth/')) {
      CloudflareAccessOAuthManager.shared().handleCallbackUrl(rawTarget);
      return;
    }
    if (rawTarget.toLowerCase().startsWith('moviepilot://passkey/')) {
      PasskeyAuthManager.shared().handleCallbackUrl(rawTarget);
      return;
    }
    if (rawTarget.startsWith('moviepilot-app://notification')) {
      const originMatch = /[?&]origin=([^&]+)/i.exec(rawTarget);
      const decodedOrigin = originMatch ? decodeURIComponent(originMatch[1]) : '';
      AppStorage.setOrCreate('mp_pending_deeplink_origin', decodedOrigin);
      AppStorage.setOrCreate('mp_pending_deeplink', RustCoreBridge.parseDeepLinkJson(rawTarget));
    } else if (rawTarget.startsWith('moviepilot://') || rawTarget.startsWith('/')) {
      const originParam = want.parameters && want.parameters['origin'] !== undefined
        ? String(want.parameters['origin'])
        : '';
      AppStorage.setOrCreate('mp_pending_deeplink_origin', originParam);
      AppStorage.setOrCreate('mp_pending_deeplink', RustCoreBridge.parseDeepLinkJson(rawTarget));
    } else if (RustCoreBridge.detectPlayableMediaKind(rawTarget, true).length > 0) {
      AppStorage.setOrCreate('mp_pending_media_uri', rawTarget);
    }
  }
}
