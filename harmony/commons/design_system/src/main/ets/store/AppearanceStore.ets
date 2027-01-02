import { GeneratedDesignTokens, BackgroundPresetToken } from '../tokens/GeneratedTokens';

/** 外观模式：深色 / 浅色 / 跟随系统。 */
export type HarmonyAppearanceMode = 'dark' | 'light' | 'system';

/** 鸿蒙专属主题色板定义（结合 HarmonyOS 7 动态光感与冷静中性分层画布，不强行照搬 iOS 紫雾色系）。 */
export interface HarmonyPalettePreset {
  id: string;
  titleZh: string;
  subtitleZh: string;
  accentDark: string;
  accentLight: string;
  headerTintDark: string;
  headerTintLight: string;
  canvasDark: string;
  canvasLight: string;
  cardDark: string;
  cardLight: string;
  glowStopsDark: [ResourceColor, number][];
  glowStopsLight: [ResourceColor, number][];
}

export const HARMONY_PALETTES: HarmonyPalettePreset[] = [
  {
    id: 'harmony_blue',
    titleZh: '鸿蒙智蓝',
    subtitleZh: '星海深蓝',
    accentDark: '#317AF7',
    accentLight: '#0A59F7',
    headerTintDark: '#121D33',
    headerTintLight: '#E8F0FE',
    canvasDark: '#0B0E14',
    canvasLight: '#F1F3F5',
    cardDark: '#161B24',
    cardLight: '#FFFFFF',
    glowStopsDark: [['#2B4D96', 0.0], ['#162646', 0.45], ['#0B0E14', 1.0]],
    glowStopsLight: [['#C9DCFF', 0.0], ['#E6EFFC', 0.5], ['#F1F3F5', 1.0]]
  },
  {
    id: 'yachuan_teal',
    titleZh: '雅川青韵',
    subtitleZh: '松墨青翠',
    accentDark: '#26B8A8',
    accentLight: '#008A7B',
    headerTintDark: '#0E2424',
    headerTintLight: '#E5F5F2',
    canvasDark: '#0A1010',
    canvasLight: '#F0F4F3',
    cardDark: '#141E1E',
    cardLight: '#FFFFFF',
    glowStopsDark: [['#1B5E57', 0.0], ['#10302E', 0.45], ['#0A1010', 1.0]],
    glowStopsLight: [['#BFEBE5', 0.0], ['#E2F3F0', 0.5], ['#F0F4F3', 1.0]]
  },
  {
    id: 'danxia_amber',
    titleZh: '丹霞琥珀',
    subtitleZh: '暖金暮光',
    accentDark: '#F29B38',
    accentLight: '#C96A0A',
    headerTintDark: '#261A0E',
    headerTintLight: '#FCEFE0',
    canvasDark: '#100D0A',
    canvasLight: '#F5F2EE',
    cardDark: '#1D1813',
    cardLight: '#FFFFFF',
    glowStopsDark: [['#7A4918', 0.0], ['#382311', 0.45], ['#100D0A', 1.0]],
    glowStopsLight: [['#F8D9B5', 0.0], ['#F7EBDD', 0.5], ['#F5F2EE', 1.0]]
  },
  {
    id: 'obsidian_rose',
    titleZh: '曜石玫瑰',
    subtitleZh: '丝绒绯红',
    accentDark: '#EE6896',
    accentLight: '#C43267',
    headerTintDark: '#28131D',
    headerTintLight: '#FBEAF0',
    canvasDark: '#110C0F',
    canvasLight: '#F5F0F2',
    cardDark: '#1E151A',
    cardLight: '#FFFFFF',
    glowStopsDark: [['#7A2444', 0.0], ['#3A1624', 0.45], ['#110C0F', 1.0]],
    glowStopsLight: [['#F7C7D8', 0.0], ['#F6E5EB', 0.5], ['#F5F0F2', 1.0]]
  },
  {
    id: 'nebula_violet',
    titleZh: '星云紫罗',
    subtitleZh: '星夜靛紫',
    accentDark: '#9A78F5',
    accentLight: '#6B5CE7',
    headerTintDark: '#1C162E',
    headerTintLight: '#EFEBFD',
    canvasDark: '#0D0C14',
    canvasLight: '#F2F1F6',
    cardDark: '#181724',
    cardLight: '#FFFFFF',
    glowStopsDark: [['#4C388A', 0.0], ['#241B42', 0.45], ['#0D0C14', 1.0]],
    glowStopsLight: [['#D8CEFB', 0.0], ['#EAE6FA', 0.5], ['#F2F1F6', 1.0]]
  }
];

/** 模块自定义配置项（用于「发现」10 大内置模块 + 插件动态推荐榜单模块，以及「我的」8 模块的显隐与顺序编排）。 */
export interface CustomModulePref {
  id: string;
  title: string;
  enabled: boolean;
  apiPath?: string;
  subtitle?: string;
}

export interface ExtraDiscoverRecommendMeta {
  name: string;
  apiPath: string;
  type: string;
}

export const DEFAULT_DISCOVER_MODULES: CustomModulePref[] = [
  { id: 'movies', title: '热门电影', enabled: true },
  { id: 'tvs', title: '热门剧集', enabled: true },
  { id: 'trending', title: '本周趋势', enabled: true },
  { id: 'douban_music', title: '热门音乐', enabled: true },
  { id: 'douban_showing', title: '豆瓣热映', enabled: false },
  { id: 'douban_top250', title: '豆瓣 Top250', enabled: false },
  { id: 'categories', title: '分类浏览', enabled: true }
];

export const DEFAULT_DASHBOARD_MODULES: CustomModulePref[] = [
  { id: 'medals', title: '社区勋章', enabled: true },
  { id: 'media_stats', title: '媒体库统计', enabled: true },
  { id: 'diagnostics', title: '系统诊断', enabled: true },
  { id: 'storage', title: '存储空间', enabled: true },
  { id: 'downloader', title: '下载器', enabled: true },
  { id: 'memory', title: '内存占用', enabled: true },
  { id: 'recent', title: '近期入库', enabled: true },
  { id: 'transfer_trend', title: '整理趋势', enabled: true },
  { id: 'schedules', title: '定时任务概览', enabled: true }
];

/**
 * 鸿蒙全局外观与布局状态中心：
 * - 以鸿蒙智蓝（`#317AF7` / `#0A59F7`）为核心色系，内置 5 套鸿蒙特色深浅色板；
 * - 实时广播深浅/跟随系统模式、HarmonyOS 7 动态光感开关、强调色、微光开关与窗口断点；
 * - 统一管理「发现」与「我的」模块编排配置（支持显隐、上下排序与恢复默认）。
 */
export class HarmonyAppearanceStore {
  static readonly KEY_IS_DARK = 'mp_is_dark';
  static readonly KEY_SYSTEM_IS_DARK = 'mp_system_is_dark';
  static readonly KEY_MODE = 'mp_appearance_mode';
  static readonly KEY_PALETTE_ID = 'mp_harmony_palette_id';
  static readonly KEY_BG_PRESET = 'mp_bg_preset';
  static readonly KEY_ACCENT_HEX = 'mp_accent_hex';
  static readonly KEY_ANIMATE_BG = 'mp_animate_bg';
  static readonly KEY_DYNAMIC_LIGHT = 'mp_dynamic_light';
  static readonly KEY_PURE_BLACK = 'mp_pure_black';
  static readonly KEY_SHOW_AI_MASCOT = 'mp_show_ai_mascot';
  /** 是否开启二级页面向下滚动时自动折叠底部导航栏（主页面始终展开）。 */
  static readonly KEY_COLLAPSE_BOTTOM_NAV_SUBPAGE = 'mp_collapse_bottom_nav_subpage';
  /** 当前是否处于工作流节点画布等全屏沉浸态，用于在共享路由内同步隐藏底栏。 */
  static readonly KEY_IMMERSIVE_CANVAS_ACTIVE = 'mp_immersive_canvas_active';
  static readonly KEY_LOCALE = 'mp_locale';
  static readonly KEY_PENDING_LOCALE = 'mp_locale_pending';
  private static readonly KEY_SYSTEM_LOCALE = 'mp_locale_system';
  private static readonly KEY_INSTANCE_LOCALE = 'mp_locale_instance';
  private static readonly KEY_SAVED_LOCALES = 'mp_locale_saved';
  private static readonly KEY_LEGACY_LOCALE = 'mp_locale_legacy';
  static readonly KEY_ALLOW_SELF_SIGNED = 'mp_allow_self_signed';
  static readonly KEY_WINDOW_WIDTH_VP = 'mp_window_width_vp';
  static readonly KEY_WINDOW_HEIGHT_VP = 'mp_window_height_vp';
  static readonly KEY_BREAKPOINT = 'mp_breakpoint';
  static readonly KEY_SAFE_TOP_VP = 'mp_safe_top_vp';
  static readonly KEY_SAFE_BOTTOM_VP = 'mp_safe_bottom_vp';
  static readonly KEY_SAFE_LEFT_VP = 'mp_safe_left_vp';
  static readonly KEY_SAFE_RIGHT_VP = 'mp_safe_right_vp';
  static readonly KEY_IS_FOLDABLE = 'mp_is_foldable';
  static readonly KEY_FOLD_STATUS = 'mp_fold_status';
  static readonly KEY_FOLD_DISPLAY_MODE = 'mp_fold_display_mode';
  static readonly KEY_WINDOW_STATUS = 'mp_window_status';
  static readonly KEY_CREASE_ORIENTATION = 'mp_crease_orientation';
  static readonly KEY_CREASE_TOP_VP = 'mp_crease_top_vp';
  static readonly KEY_CREASE_BOTTOM_VP = 'mp_crease_bottom_vp';
  static readonly KEY_CREASE_LEFT_VP = 'mp_crease_left_vp';
  static readonly KEY_CREASE_RIGHT_VP = 'mp_crease_right_vp';
  static readonly KEY_DISCOVER_MODULES = 'mp_discover_modules_v2';
  static readonly KEY_DASHBOARD_MODULES = 'mp_dashboard_modules_v3';
  static readonly KEY_DASHBOARD_SCOPES = 'mp_dashboard_modules_scoped';
  /** 悬浮迷你音乐条当前是否可见，用于二级页面底部内边距动态避让。 */
  static readonly KEY_MINI_MUSIC_VISIBLE = 'mp_mini_music_visible';

  /** 确保 AppStorage 中存在全部外观、窗口与安全避让区默认键值（已存在时不覆盖）。 */
  static ensureAppStorageDefaults(): void {
    const ensure = <T>(key: string, val: T): void => {
      if (!AppStorage.has(key)) {
        AppStorage.setOrCreate(key, val);
      }
    };
    ensure<boolean>(HarmonyAppearanceStore.KEY_IS_DARK, true);
    ensure<boolean>(HarmonyAppearanceStore.KEY_SYSTEM_IS_DARK, true);
    ensure<string>(HarmonyAppearanceStore.KEY_MODE, 'dark');
    ensure<string>(HarmonyAppearanceStore.KEY_PALETTE_ID, 'harmony_blue');
    ensure<string>(HarmonyAppearanceStore.KEY_BG_PRESET, GeneratedDesignTokens.DEFAULT_BACKGROUND_PRESET);
    ensure<string>(HarmonyAppearanceStore.KEY_ACCENT_HEX, '#317AF7');
    ensure<boolean>(HarmonyAppearanceStore.KEY_ANIMATE_BG, true);
    ensure<boolean>(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT, true);
    ensure<boolean>(HarmonyAppearanceStore.KEY_PURE_BLACK, false);
    ensure<boolean>(HarmonyAppearanceStore.KEY_SHOW_AI_MASCOT, true);
    ensure<boolean>(HarmonyAppearanceStore.KEY_COLLAPSE_BOTTOM_NAV_SUBPAGE, true);
    ensure<boolean>(HarmonyAppearanceStore.KEY_IMMERSIVE_CANVAS_ACTIVE, false);
    ensure<string>(HarmonyAppearanceStore.KEY_LOCALE, 'zh-CN');
    ensure<string>(HarmonyAppearanceStore.KEY_PENDING_LOCALE, '');
    ensure<string>(HarmonyAppearanceStore.KEY_SYSTEM_LOCALE, 'zh-CN');
    ensure<string>(HarmonyAppearanceStore.KEY_INSTANCE_LOCALE, '');
    ensure<string>(HarmonyAppearanceStore.KEY_SAVED_LOCALES, '{}');
    ensure<string>(HarmonyAppearanceStore.KEY_LEGACY_LOCALE, '');
    ensure<boolean>(HarmonyAppearanceStore.KEY_ALLOW_SELF_SIGNED, false);
    ensure<number>(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP, 412);
    ensure<number>(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP, 892);
    ensure<string>(HarmonyAppearanceStore.KEY_BREAKPOINT, 'sm');
    ensure<number>(HarmonyAppearanceStore.KEY_SAFE_TOP_VP, 38);
    ensure<number>(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP, 16);
    ensure<number>(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP, 0);
    ensure<number>(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP, 0);
    ensure<boolean>(HarmonyAppearanceStore.KEY_IS_FOLDABLE, false);
    ensure<string>(HarmonyAppearanceStore.KEY_FOLD_STATUS, 'unknown');
    ensure<string>(HarmonyAppearanceStore.KEY_FOLD_DISPLAY_MODE, 'unknown');
    ensure<string>(HarmonyAppearanceStore.KEY_WINDOW_STATUS, 'full_screen');
    ensure<string>(HarmonyAppearanceStore.KEY_CREASE_ORIENTATION, 'none');
    ensure<number>(HarmonyAppearanceStore.KEY_CREASE_TOP_VP, 0);
    ensure<number>(HarmonyAppearanceStore.KEY_CREASE_BOTTOM_VP, 0);
    ensure<number>(HarmonyAppearanceStore.KEY_CREASE_LEFT_VP, 0);
    ensure<number>(HarmonyAppearanceStore.KEY_CREASE_RIGHT_VP, 0);
    ensure<string>(HarmonyAppearanceStore.KEY_DISCOVER_MODULES, JSON.stringify(DEFAULT_DISCOVER_MODULES));
    ensure<string>(HarmonyAppearanceStore.KEY_DASHBOARD_MODULES, JSON.stringify(DEFAULT_DASHBOARD_MODULES));
    ensure<string>(HarmonyAppearanceStore.KEY_DASHBOARD_SCOPES, '{}');
    ensure<boolean>(HarmonyAppearanceStore.KEY_MINI_MUSIC_VISIBLE, false);
  }

  /** 初始化外观与窗口的默认值，随后由持久化快照和系统配置恢复。 */
  static initDefaults(): void {
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IS_DARK, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SYSTEM_IS_DARK, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_MODE, 'dark');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_PALETTE_ID, 'harmony_blue');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_BG_PRESET, GeneratedDesignTokens.DEFAULT_BACKGROUND_PRESET);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_ACCENT_HEX, '#317AF7');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_ANIMATE_BG, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_PURE_BLACK, false);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SHOW_AI_MASCOT, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_COLLAPSE_BOTTOM_NAV_SUBPAGE, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IMMERSIVE_CANVAS_ACTIVE, false);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_ALLOW_SELF_SIGNED, false);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP, 412);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP, 892);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_BREAKPOINT, 'sm');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAFE_TOP_VP, 38);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP, 16);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP, 0);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP, 0);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IS_FOLDABLE, false);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_FOLD_STATUS, 'unknown');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_FOLD_DISPLAY_MODE, 'unknown');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_WINDOW_STATUS, 'full_screen');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_ORIENTATION, 'none');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_TOP_VP, 0);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_BOTTOM_VP, 0);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_LEFT_VP, 0);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_CREASE_RIGHT_VP, 0);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DISCOVER_MODULES, JSON.stringify(DEFAULT_DISCOVER_MODULES));
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DASHBOARD_MODULES, JSON.stringify(DEFAULT_DASHBOARD_MODULES));
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DASHBOARD_SCOPES, '{}');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_MINI_MUSIC_VISIBLE, false);
  }

  /** 根据系统首选语言顺序解析支持的语言，保留繁体地区和脚本。 */
  static preferredLanguage(tags: string[]): string {
    for (const tag of tags) {
      const parts = tag.toLowerCase().replace(/_/g, '-').split('-');
      if (parts[0] === 'en') { return 'en-US'; }
      if (parts[0] !== 'zh') { continue; }
      if (parts.includes('hant')) { return 'zh-TW'; }
      if (parts.includes('hans')) { return 'zh-CN'; }
      return parts.includes('tw') || parts.includes('hk') || parts.includes('mo') ? 'zh-TW' : 'zh-CN';
    }
    return 'zh-CN';
  }

  /** 系统语言变化仅更新未设置显式偏好的实例。 */
  static syncSystemLanguage(tags: string[]): void {
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SYSTEM_LOCALE, HarmonyAppearanceStore.preferredLanguage(tags));
    HarmonyAppearanceStore.refreshLanguage();
  }

  /** 地址页只保留预览值，当前实例的设置直接覆盖该实例偏好。 */
  static selectLanguage(language: string, instance: string = ''): void {
    if (!HarmonyAppearanceStore.isAppLanguage(language)) { return; }
    if (instance.length === 0) {
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_PENDING_LOCALE, language);
      return;
    }
    const saved = HarmonyAppearanceStore.savedLanguages();
    saved[instance] = language;
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAVED_LOCALES, JSON.stringify(saved));
    HarmonyAppearanceStore.refreshLanguage();
  }

  /** 选择服务时绑定地址页偏好，重启时只恢复当前实例并接收旧版语言值。 */
  static activateLanguage(instance: string, consumePending: boolean): void {
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_INSTANCE_LOCALE, instance);
    const pending = AppStorage.get<string>(HarmonyAppearanceStore.KEY_PENDING_LOCALE) ?? '';
    const legacy = AppStorage.get<string>(HarmonyAppearanceStore.KEY_LEGACY_LOCALE) ?? '';
    const language = consumePending && pending.length > 0 ? pending : legacy;
    if (instance.length > 0 && language.length > 0) {
      const saved = HarmonyAppearanceStore.savedLanguages();
      if (!saved[instance] || consumePending && pending.length > 0) {
        HarmonyAppearanceStore.selectLanguage(language, instance);
      }
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_LEGACY_LOCALE, '');
    }
    if (consumePending) { HarmonyAppearanceStore.cancelPendingLanguage(); }
    HarmonyAppearanceStore.refreshLanguage();
  }

  /** 退出切换服务页时销毁地址预览语言。 */
  static cancelPendingLanguage(): void {
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_PENDING_LOCALE, '');
  }

  /** 删除实例偏好并重新解析当前语言，已登录且继续使用的实例由调用方保留。 */
  static forgetLanguage(instance: string): void {
    const saved = HarmonyAppearanceStore.savedLanguages();
    const remaining: Record<string, string> = {};
    for (const key of Object.keys(saved)) {
      if (key !== instance) { remaining[key] = saved[key]; }
    }
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAVED_LOCALES, JSON.stringify(remaining));
    HarmonyAppearanceStore.refreshLanguage();
  }

  /** 读取受支持的显式偏好，损坏或未来版本的偏好回退到系统语言。 */
  private static savedLanguages(): Record<string, string> {
    const raw = AppStorage.get<string>(HarmonyAppearanceStore.KEY_SAVED_LOCALES) ?? '{}';
    try {
      const saved = JSON.parse(raw) as Record<string, string>;
      if (saved && !Array.isArray(saved) && typeof saved === 'object') { return saved; }
    } catch {
      // 忽略损坏的偏好快照。
    }
    return {};
  }

  /** 持久化与资源覆盖只接受受支持的三种语言。 */
  private static isAppLanguage(tag: string): boolean {
    return tag === 'zh-CN' || tag === 'zh-TW' || tag === 'en-US';
  }

  /** 向界面与插件广播当前已绑定实例的有效语言。 */
  private static refreshLanguage(): void {
    const instance = AppStorage.get<string>(HarmonyAppearanceStore.KEY_INSTANCE_LOCALE) ?? '';
    const stored = HarmonyAppearanceStore.savedLanguages()[instance];
    const system = AppStorage.get<string>(HarmonyAppearanceStore.KEY_SYSTEM_LOCALE) ?? 'zh-CN';
    const legacy = AppStorage.get<string>(HarmonyAppearanceStore.KEY_LEGACY_LOCALE) ?? '';
    const language = HarmonyAppearanceStore.isAppLanguage(stored)
      ? stored : (HarmonyAppearanceStore.isAppLanguage(legacy) ? legacy : system);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_LOCALE, language);
  }

  static paletteById(id: string): HarmonyPalettePreset {
    for (let i = 0; i < HARMONY_PALETTES.length; i++) {
      if (HARMONY_PALETTES[i].id === id) {
        return HARMONY_PALETTES[i];
      }
    }
    return HARMONY_PALETTES[0];
  }

  /** 将任意持久化或外部传入的外观模式规范化为合法枚举值。 */
  static normalizeMode(rawMode: string | undefined): HarmonyAppearanceMode {
    if (rawMode === 'light') {
      return 'light';
    }
    if (rawMode === 'system') {
      return 'system';
    }
    return 'dark';
  }

  /** 根据外观模式与当前系统深浅状态解析实际深浅布尔值。 */
  static resolveIsDark(mode: string | undefined, systemIsDark: boolean): boolean {
    const normalized = HarmonyAppearanceStore.normalizeMode(mode);
    if (normalized === 'light') {
      return false;
    }
    if (normalized === 'system') {
      return systemIsDark;
    }
    return true;
  }

  /** 切换外观模式并立即同步 `KEY_IS_DARK` 与当前色板的深浅强调色。 */
  static applyMode(mode: HarmonyAppearanceMode, systemIsDark?: boolean): boolean {
    const normalized = HarmonyAppearanceStore.normalizeMode(mode);
    const resolvedSystemDark = systemIsDark !== undefined
      ? systemIsDark
      : (AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_SYSTEM_IS_DARK) ?? true);
    const nextIsDark = HarmonyAppearanceStore.resolveIsDark(normalized, resolvedSystemDark);
    const paletteId = AppStorage.get<string>(HarmonyAppearanceStore.KEY_PALETTE_ID) ?? 'harmony_blue';
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_MODE, normalized);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IS_DARK, nextIsDark);
    HarmonyAppearanceStore.applyPalette(paletteId, nextIsDark);
    return nextIsDark;
  }

  /**
   * 记录系统最新真实深浅状态；若当前模式为 `system`，同步刷新界面深浅状态与主题强调色。
   * 仅应在应用未显式覆盖系统颜色模式时由系统配置回调调用。
   */
  static syncSystemDark(systemIsDark: boolean): boolean {
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SYSTEM_IS_DARK, systemIsDark);
    const mode = HarmonyAppearanceStore.normalizeMode(AppStorage.get<string>(HarmonyAppearanceStore.KEY_MODE));
    if (mode === 'system') {
      const paletteId = AppStorage.get<string>(HarmonyAppearanceStore.KEY_PALETTE_ID) ?? 'harmony_blue';
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IS_DARK, systemIsDark);
      HarmonyAppearanceStore.applyPalette(paletteId, systemIsDark);
      return systemIsDark;
    }
    return AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? (mode !== 'light');
  }

  static applyPalette(id: string, isDark: boolean): void {
    const p = HarmonyAppearanceStore.paletteById(id);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_PALETTE_ID, p.id);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_ACCENT_HEX, isDark ? p.accentDark : p.accentLight);
  }

  static resetDefaults(): void {
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_MODE, 'dark');
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IS_DARK, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_PURE_BLACK, false);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_ANIMATE_BG, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SHOW_AI_MASCOT, true);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_COLLAPSE_BOTTOM_NAV_SUBPAGE, true);
    HarmonyAppearanceStore.applyPalette('harmony_blue', true);
  }

  /** 导出当前外观与模块编排快照 JSON，供安全持久化跨重启恢复。 */
  static exportSnapshot(): string {
    const snap: Record<string, Object> = {};
    snap['mode'] = AppStorage.get<string>(HarmonyAppearanceStore.KEY_MODE) ?? 'dark';
    snap['isDark'] = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? true;
    snap['paletteId'] = AppStorage.get<string>(HarmonyAppearanceStore.KEY_PALETTE_ID) ?? 'harmony_blue';
    snap['accentHex'] = AppStorage.get<string>(HarmonyAppearanceStore.KEY_ACCENT_HEX) ?? '#317AF7';
    snap['pureBlack'] = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_PURE_BLACK) ?? false;
    snap['dynamicLight'] = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) ?? true;
    snap['animateBg'] = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_ANIMATE_BG) ?? true;
    snap['showAiMascot'] = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_SHOW_AI_MASCOT) ?? true;
    snap['collapseBottomNavOnSubpageScroll'] =
      AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_COLLAPSE_BOTTOM_NAV_SUBPAGE) ?? true;
    snap['instanceLocales'] = AppStorage.get<string>(HarmonyAppearanceStore.KEY_SAVED_LOCALES) ?? '{}';
    const pendingLocale = AppStorage.get<string>(HarmonyAppearanceStore.KEY_PENDING_LOCALE) ?? '';
    if (pendingLocale.length > 0) { snap['pendingLocale'] = pendingLocale; }
    const legacyLocale = AppStorage.get<string>(HarmonyAppearanceStore.KEY_LEGACY_LOCALE) ?? '';
    if (legacyLocale.length > 0) { snap['locale'] = legacyLocale; }
    snap['discoverModules'] = AppStorage.get<string>(HarmonyAppearanceStore.KEY_DISCOVER_MODULES) ?? '';
    snap['dashboardModulesV3'] = AppStorage.get<string>(HarmonyAppearanceStore.KEY_DASHBOARD_MODULES) ?? '';
    snap['dashboardModuleScopes'] = AppStorage.get<string>(HarmonyAppearanceStore.KEY_DASHBOARD_SCOPES) ?? '{}';
    return JSON.stringify(snap);
  }

  /** 将最新「发现」页模块编排同步写入 AppStorage，并返回可供落盘的完整快照 JSON。 */
  static saveDiscoverModules(modules: CustomModulePref[]): string {
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DISCOVER_MODULES, JSON.stringify(modules));
    return HarmonyAppearanceStore.exportSnapshot();
  }

  /** 按登录身份保存排序和显隐，原有全局设置继续作为旧版本偏好的来源。 */
  static saveDashboardModules(modules: CustomModulePref[], scope: string = ''): string {
    if (scope) {
      const saved = HarmonyAppearanceStore.dashboardScopes(
        AppStorage.get<string>(HarmonyAppearanceStore.KEY_DASHBOARD_SCOPES) ?? '{}');
      saved[scope] = JSON.stringify(modules.map((module: CustomModulePref): CustomModulePref => ({
        id: module.id, title: '', enabled: module.enabled
      })));
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DASHBOARD_SCOPES, JSON.stringify(saved));
    } else {
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DASHBOARD_MODULES, JSON.stringify(modules));
    }
    return HarmonyAppearanceStore.exportSnapshot();
  }

  /** 读取已登录用户的偏好，暂时失效的插件保留原位置与显隐。 */
  static dashboardModules(scope: string, scopedJSON: string, legacyJSON: string,
    plugins: CustomModulePref[]): CustomModulePref[] {
    const raw = HarmonyAppearanceStore.dashboardScopes(scopedJSON)[scope] ?? legacyJSON;
    return HarmonyAppearanceStore.parseModules(raw, DEFAULT_DASHBOARD_MODULES.concat(plugins), true);
  }

  /** 读取外观快照中的账号偏好表，忽略坏 JSON 与未知值。 */
  private static dashboardScopes(raw: string): Record<string, string> {
    try {
      const parsed = JSON.parse(raw) as Record<string, string>;
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) { return parsed; }
    } catch {
      return {};
    }
    return {};
  }

  /** 从持久化 JSON 恢复外观与模块配置；`system` 模式下以当前系统真实深浅状态为准而非陈旧快照。 */
  static importSnapshot(rawJson: string): void {
    if (!rawJson || rawJson.trim().length === 0) {
      return;
    }
    try {
      const rec = JSON.parse(rawJson) as Record<string, Object>;
      if (!rec || typeof rec !== 'object') { return; }
      const mode = HarmonyAppearanceStore.normalizeMode(
        typeof rec['mode'] === 'string' ? (rec['mode'] as string) : undefined
      );
      const systemIsDark = AppStorage.has(HarmonyAppearanceStore.KEY_SYSTEM_IS_DARK)
        ? (AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_SYSTEM_IS_DARK) ?? true)
        : (typeof rec['isDark'] === 'boolean' ? (rec['isDark'] as boolean) : true);
      const isDark = HarmonyAppearanceStore.resolveIsDark(mode, systemIsDark);
      const paletteId = typeof rec['paletteId'] === 'string' ? (rec['paletteId'] as string) : 'harmony_blue';
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_MODE, mode);
      AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IS_DARK, isDark);
      HarmonyAppearanceStore.applyPalette(paletteId, isDark);
      if (typeof rec['pureBlack'] === 'boolean') {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_PURE_BLACK, rec['pureBlack'] as boolean);
      }
      if (typeof rec['dynamicLight'] === 'boolean') {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT, rec['dynamicLight'] as boolean);
      }
      if (typeof rec['animateBg'] === 'boolean') {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_ANIMATE_BG, rec['animateBg'] as boolean);
      }
      if (typeof rec['showAiMascot'] === 'boolean') {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SHOW_AI_MASCOT, rec['showAiMascot'] as boolean);
      }
      if (typeof rec['collapseBottomNavOnSubpageScroll'] === 'boolean') {
        AppStorage.setOrCreate(
          HarmonyAppearanceStore.KEY_COLLAPSE_BOTTOM_NAV_SUBPAGE,
          rec['collapseBottomNavOnSubpageScroll'] as boolean
        );
      }
      if (typeof rec['instanceLocales'] === 'string') {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_SAVED_LOCALES, rec['instanceLocales'] as string);
      }
      if (typeof rec['locale'] === 'string' && HarmonyAppearanceStore.isAppLanguage(rec['locale'] as string)) {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_LEGACY_LOCALE, rec['locale'] as string);
      }
      if (typeof rec['pendingLocale'] === 'string' && HarmonyAppearanceStore.isAppLanguage(rec['pendingLocale'] as string)) {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_PENDING_LOCALE, rec['pendingLocale'] as string);
      }
      HarmonyAppearanceStore.refreshLanguage();
      if (typeof rec['discoverModules'] === 'string' && (rec['discoverModules'] as string).length > 2) {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DISCOVER_MODULES, rec['discoverModules'] as string);
      }
      if (typeof rec['dashboardModulesV3'] === 'string' && (rec['dashboardModulesV3'] as string).length > 2) {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DASHBOARD_MODULES, rec['dashboardModulesV3'] as string);
      }
      if (typeof rec['dashboardModuleScopes'] === 'string') {
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_DASHBOARD_SCOPES, rec['dashboardModuleScopes'] as string);
      }
    } catch {
      // ignore malformed snapshot
    }
  }

  /** 将 `#RRGGBB` 或 `#AARRGGBB` 转为带指定 2 位十六进制透明度的 `#AARRGGBB`。 */
  static withAlpha(hex: string, alphaHex: string): string {
    const clean = hex.trim().replace(/^#/, '');
    const rgb = clean.length === 8 ? clean.substring(2) : (clean.length === 6 ? clean : '317AF7');
    return `#${alphaHex}${rgb}`;
  }

  /** 维护已知模块顺序并追加新增项，可为仪表盘保留临时缺席的插件位置。 */
  static parseModules(rawJson: string, fallback: CustomModulePref[], dashboard: boolean = false): CustomModulePref[] {
    try {
      const parsed = JSON.parse(rawJson) as Object[];
      if (!Array.isArray(parsed) || parsed.length === 0) {
        return fallback.map((m: CustomModulePref): CustomModulePref => ({ id: m.id, title: m.title, enabled: m.enabled }));
      }
      const out: CustomModulePref[] = [];
      const seen = new Set<string>();
      for (let i = 0; i < parsed.length; i++) {
        const rec = parsed[i] as Record<string, Object>;
        if (!rec || typeof rec !== 'object' || Array.isArray(rec)) { continue; }
        const id = String(rec['id'] ?? '');
        const def = fallback.find((d: CustomModulePref) => d.id === id);
        if (def && !seen.has(id)) {
          seen.add(id);
          out.push({ id: def.id, title: def.title, enabled: Boolean(rec['enabled']) });
        } else if (dashboard && id.startsWith('plugin_dashboard:') && !seen.has(id)) {
          seen.add(id);
          out.push({ id: id, title: '', enabled: Boolean(rec['enabled']) });
        } else if (!dashboard && id.startsWith('plugin_recommend:') && !seen.has(id)) {
          seen.add(id);
          const apiPath = id.substring('plugin_recommend:'.length);
          out.push({
            id: id,
            title: String(rec['title'] ?? apiPath),
            enabled: Boolean(rec['enabled']),
            apiPath: apiPath,
            subtitle: typeof rec['subtitle'] === 'string' ? (rec['subtitle'] as string) : ''
          });
        }
      }
      for (let i = 0; i < fallback.length; i++) {
        if (!seen.has(fallback[i].id)) {
          const added: CustomModulePref = {
            id: fallback[i].id,
            title: fallback[i].title,
            enabled: fallback[i].enabled
          };
          if (dashboard && added.id === 'diagnostics') {
            const storageIdx = out.findIndex((m: CustomModulePref) => m.id === 'storage');
            if (storageIdx >= 0) {
              out.splice(storageIdx, 0, added);
            } else {
              out.push(added);
            }
          } else {
            out.push(added);
          }
        }
      }
      return out;
    } catch {
      return fallback.map((m: CustomModulePref): CustomModulePref => ({ id: m.id, title: m.title, enabled: m.enabled }));
    }
  }

  /** 合并已保存的发现模块与插件榜单；关闭音乐时保留被服务端暂时隐藏的音乐偏好。 */
  static mergeDiscoverModules(
    rawJson: string,
    extraSources: ExtraDiscoverRecommendMeta[],
    resetDefaults: boolean = false,
    musicEnabled: boolean = true
  ): CustomModulePref[] {
    const base = resetDefaults
      ? DEFAULT_DISCOVER_MODULES.map((m: CustomModulePref): CustomModulePref => ({ id: m.id, title: m.title, enabled: m.enabled }))
      : HarmonyAppearanceStore.parseModules(rawJson, DEFAULT_DISCOVER_MODULES);
    const extraById = new Map<string, ExtraDiscoverRecommendMeta>();
    for (let i = 0; i < extraSources.length; i++) {
      extraById.set(`plugin_recommend:${extraSources[i].apiPath}`, extraSources[i]);
    }
    const seen = new Set<string>();
    const out: CustomModulePref[] = [];
    for (let i = 0; i < base.length; i++) {
      const item = base[i];
      if (item.id.startsWith('plugin_recommend:')) {
        const matched = extraById.get(item.id);
        if (!matched) {
          if (!musicEnabled && ['音乐', 'music', '音频', 'audio'].includes((item.subtitle ?? '').toLowerCase())) {
            out.push(item);
          }
          continue;
        }
        seen.add(item.id);
        out.push({
          id: item.id,
          title: matched.name,
          enabled: item.enabled,
          apiPath: matched.apiPath,
          subtitle: matched.type
        });
      } else if (!seen.has(item.id)) {
        seen.add(item.id);
        out.push({ id: item.id, title: item.title, enabled: item.enabled });
      }
    }
    for (let i = 0; i < extraSources.length; i++) {
      const src = extraSources[i];
      const modId = `plugin_recommend:${src.apiPath}`;
      if (!seen.has(modId)) {
        seen.add(modId);
        const created: CustomModulePref = {
          id: modId,
          title: src.name,
          enabled: true,
          apiPath: src.apiPath,
          subtitle: src.type
        };
        const anchorIdx = out.findIndex((m: CustomModulePref) => m.id === 'libraries' || m.id === 'categories');
        if (anchorIdx >= 0) {
          out.splice(anchorIdx, 0, created);
        } else {
          out.push(created);
        }
      }
    }
    return out;
  }

  static getStops(presetId: string, isDark: boolean): string[] {
    const found: BackgroundPresetToken | undefined =
      GeneratedDesignTokens.BACKGROUND_PRESETS.find((p) => p.id === presetId);
    const preset = found ?? GeneratedDesignTokens.BACKGROUND_PRESETS[0];
    return isDark ? preset.darkStops : preset.lightStops;
  }

  static getGradientStops(presetId: string, isDark: boolean): [ResourceColor, number][] {
    const stops = HarmonyAppearanceStore.getStops(presetId, isDark);
    return [
      [stops[0], 0.0],
      [stops[1], 0.33],
      [stops[2], 0.70],
      [stops[3], 1.0]
    ];
  }
}
