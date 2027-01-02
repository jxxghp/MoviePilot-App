import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { connection } from '@kit.NetworkKit';
import {
  CinematicAmbientGradient,
  HarmonyBottomNavBar,
  HarmonyBottomNavScrollTracker,
  HarmonyBottomNavScrollBridge,
  HarmonyBottomNavScrollEvent,
  HarmonyBottomNavScrollBoundary,
  HarmonyBottomNavScrollListener,
  HarmonySideNavRail,
  HarmonyAppearanceStore,
  HarmonyThemeColors,
  HarmonyAdaptiveLayout,
  HarmonyMainTab,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyMediaZoomOverlay,
  HarmonyMediaZoomStore,
  PlaybackPreferencesStore,
  mpPrimaryText,
  clearEntityLogoCache,
  HarmonyDynamicLight
} from '@moviepilot/design_system';
import {
  AudioStateListener,
  FloatingMiniMusicBar,
  HarmonyAudioSession,
  HarmonyPlaybackRequest,
  NativeMediaPlayerView,
  resolveLocalStrmFile,
  buildPlaybackRequestFromStreamInfo
} from '@moviepilot/media_player';
import {
  RustCoreBridge,
  NativeHuksStore,
  SavedServerEntry,
  MpLoginResult,
  MpImageLoader,
  MpMediaItem,
  MpCastMember,
  MpSeasonInfo,
  MpStorageFile,
  MoviePilotRepository,
  HarmonyBusinessNotifications,
  HarmonyBusinessNotificationIntent,
  HarmonyPermissionState,
  harmonyPermissionsUnknown,
  harmonyRouteDeniedReason,
  harmonyPermissionAllows,
  resolveStorage,
  findStorage,
  HarmonyUsageReporter
} from '@moviepilot/core_rust_bridge';
import { HarmonyServerConnectionPage, HarmonyLoginPage } from '@moviepilot/auth';
import {
  HarmonyDiscoverPage,
  HarmonyLibraryHomePage,
  HarmonyMediaServerLibraryPage,
  HarmonyExplorePage,
  HarmonyGlobalSearchPage
} from '@moviepilot/discover';
import {
  HarmonyMediaDetailPage,
  HarmonyMediaSeasonDetailPage,
  HarmonyMediaServerDetailPage,
  HarmonyPersonDetailPage
} from '@moviepilot/media';
import { HarmonySubscriptionsPage } from '@moviepilot/subscribe';
import { HarmonyResourceSearchPage, HarmonyDownloadsPage } from '@moviepilot/download';
import { HarmonyBluRaySheet, HarmonyDeviceSmbSheet, HarmonyLibraryPage } from '@moviepilot/library';
import { HarmonyDashboardPage, HarmonyDiagnosticsPage } from '@moviepilot/dashboard';
import { HarmonyWorkflowCanvasPage, HarmonySitesPage } from '@moviepilot/automation';
import { HarmonyAgentChatPage } from '@moviepilot/agent';
import { HarmonySettingsHubPage, HarmonyPluginsPage, HarmonyMembersAndAuthPage } from '@moviepilot/settings';
import {
  HarmonyAgentPetManager,
  HarmonyAgentPetOverlayHost,
  HarmonyAgentPetPickerSheet,
  HarmonyGlobalVuePluginOverlay,
  HarmonyPluginCapsuleManager,
  HarmonyPluginFloatingCapsule,
  HarmonyPluginScannerOverlay,
  HarmonyPluginScanManager
} from '@moviepilot/plugin_host';

import EntryAbility from '../entryability/EntryAbility';
import { HarmonyWidgetSyncService } from '../widget/HarmonyWidgetSyncService';

const MAIN_TAB_ORDER: HarmonyMainTab[] = ['discover', 'library', 'subscribe', 'dashboard'];
const DIAGNOSTIC_SECTIONS: string[] = ['check', 'schedulers', 'logs', 'words', 'recognize', 'network'];

/** 尚未显示的主 Tab 保留路由、转场标识和当前页面的入口参数。 */
interface HarmonyTabRouteState {
  routes: string[];
  zoomKeys: string[];
  fileRequest: string;
  exploreSource: string;
  libraryId: string;
  libraryServer: string;
  searchKeyword: string;
  subscribeHistoryType: string;
  media: MpMediaItem | null;
  seasonSeries: MpMediaItem | null;
  season: MpSeasonInfo;
  seasonSeriesItemId: string;
  seasonServer: string;
  person: MpCastMember | null;
}

/**
 * MoviePilot HarmonyOS NEXT / HarmonyOS 7 主入口页面：
 * - 启动时自动恢复 HUKS 安全凭据会话、已保存服务器与主题外观快照，401/令牌失效自动全局登出；
 * - 4 大主导航（发现 · 片库 · 订阅 · 我的）常驻挂载于隐藏标签栏的 `Tabs` 容器，搭配独立悬浮搜索圆钮，二级页面叠加于上方并保留滚动位置；
 * - 联动 `HarmonyAudioSession` 迷你音乐条无缝续播、可拖拽紫色机器人吉祥物避让及深度链接分发。
 */
@Entry
@Component
struct Index {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) @Watch('onDarkChanged') isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) @Watch('onLanguageChanged') locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_MODE) @Watch('onAppearanceModeChanged') appearanceMode: string = 'dark';
  @StorageLink(HarmonyAppearanceStore.KEY_PALETTE_ID) paletteId: string = 'harmony_blue';
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_BREAKPOINT) breakpoint: string = 'sm';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP) safeBottomVp: number = 16;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP) safeLeftVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP) safeRightVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_STATUS) windowStatus: string = 'full_screen';
  @StorageLink(HarmonyAppearanceStore.KEY_FOLD_STATUS) foldStatus: string = 'unknown';
  @StorageLink(HarmonyAppearanceStore.KEY_CREASE_ORIENTATION) creaseOrientation: string = 'none';
  @StorageLink(HarmonyAppearanceStore.KEY_CREASE_TOP_VP) creaseTopVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_CREASE_BOTTOM_VP) creaseBottomVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_SHOW_AI_MASCOT) showAiMascot: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_COLLAPSE_BOTTOM_NAV_SUBPAGE) @Watch('onCollapseBottomNavPrefChanged') collapseBottomNavOnSubpageScroll: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IMMERSIVE_CANVAS_ACTIVE) @Watch('onImmersiveCanvasChanged') immersiveCanvasActive: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_ALLOW_SELF_SIGNED) allowSelfSigned: boolean = false;
  @StorageProp(MoviePilotRepository.KEY_APP_AGENT_ENABLE) @Watch('onAgentPolicyChanged') appAgentEnabled: boolean = false;
  @StorageProp(HarmonyAgentPetManager.KEY_ENABLED) @Watch('onAgentPolicyChanged') agentEnabled: boolean = false;
  @StorageProp(HarmonyAgentPetManager.KEY_FLOATING_AVAILABLE) @Watch('onAgentPolicyChanged') agentFloatingAvailable: boolean = false;
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) @Watch('onResourceSearchPolicyChanged') resourceSearchEnable: boolean = true;
  @StorageProp('mp_pending_deeplink') @Watch('onPendingDeepLinkChanged') pendingDeepLink: string = '';
  @StorageProp(HarmonyBusinessNotifications.PENDING_INTENT) @Watch('consumeBusinessNotification') pendingBusinessNotification: string = '';
  @StorageProp('mp_pending_media_uri') @Watch('onPendingMediaUriChanged') pendingMediaUri: string = '';
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageProp('mp_audio_is_playing') audioIsPlaying: boolean = false;

  @State private hydratingSession: boolean = true;
  @State private authStage: string = 'connect'; // 'connect' | 'login' | 'main'
  @State private showAgentPetPicker: boolean = false;
  @State private libraryIndexVisible: boolean = false;
  @State private serverSwitchReturnStage: string = ''; // '' | 'main' | 'login'
  @State private serverUrl: string = '';
  @State private userName: string = 'admin';
  @State private userAvatar: string = '';
  @State private isSuperuser: boolean = false;
  @State private permissionState: HarmonyPermissionState = harmonyPermissionsUnknown();
  @State private userLevel: number = 1;
  @State private savedServers: SavedServerEntry[] = [];
  @State private selectedTab: HarmonyMainTab = 'discover';
  @State private scrollToTopNonce: number = 0;
  @State private bottomNavCollapsed: boolean = false;
  private bottomNavScrollTracker: HarmonyBottomNavScrollTracker = new HarmonyBottomNavScrollTracker();
  private readonly subpageScrollListener: HarmonyBottomNavScrollListener = {
    onScrollDelta: (event: HarmonyBottomNavScrollEvent): void => {
      this.handleSubpageScrollDelta(event);
    },
    onReachBoundary: (routeKey: string, boundary: HarmonyBottomNavScrollBoundary): void => {
      this.handleSubpageScrollBoundary(routeKey, boundary);
    }
  };
  @State private routeStack: string[] = [];
  private tabRouteStates: Map<HarmonyMainTab, HarmonyTabRouteState> = new Map();
  @State private fileOpenRequest: string = '';
  private fileResumeRequest: string = '';
  private fileOpenSequence: number = 0;
  @State private routeZoomKeys: string[] = [];
  private mediaZoomSeq: number = 0;
  @State private exploreSource: string = 'tmdb_movies';
  @State private activeLibraryId: string = '';
  @State private activeLibraryServer: string = '';
  @State private membersAuthInitialTab: number = 0;
  @State private resourceSearchKeyword: string = '';
  @State private subscribeHistoryType: string = '电影';
  @State private selectedMedia: MpMediaItem | null = null;
  @State private selectedSeasonSeries: MpMediaItem | null = null;
  @State private selectedSeasonInfo: MpSeasonInfo = {
    seasonNumber: 1, name: '第 1 季', episodeCount: 0, airDate: '', posterUrl: '', overview: ''
  };
  @State private selectedSeasonSeriesItemId: string = '';
  @State private selectedSeasonServer: string = '';
  @State private selectedPerson: MpCastMember | null = null;
  @State private activePlayer: HarmonyPlaybackRequest | null = null;
  @State private showDeviceSmb: boolean = false;
  @State private showBluRay: boolean = false;
  @State private miniMusic: HarmonyPlaybackRequest | null = null;
  private tabsController: TabsController = new TabsController();
  private lastUsageLookupMs: number = 0;
  private audioSyncListener: AudioStateListener = () => {
    const sess = HarmonyAudioSession.shared();
    const cur = sess.currentRequest();
    if (cur && this.miniMusic) {
      this.miniMusic = cur;
    } else if (!cur && this.miniMusic && !this.activePlayer) {
      this.miniMusic = null;
    }
  };

  /** 应用资源语言变化后，用同一标识请求后端的固定提示。 */
  private onLanguageChanged(): void {
    const language = AppStorage.get<string>(HarmonyAppearanceStore.KEY_LOCALE) ?? this.locale;
    MoviePilotRepository.shared().transport.setRequestLanguage(language);
  }

  /** 深浅切换后同步窗口外观。 */
  private onDarkChanged(): void {
    EntryAbility.syncWindowAppearance(this.isDark);
  }

  private onAppearanceModeChanged(): void {
    EntryAbility.syncAppearanceMode(this.appearanceMode);
  }

  /** 清除前一会话的小组件私有快照并即时刷新为登录提示，保留用户的卡片布局偏好。 */
  private clearWidgetSnapshotsForCurrentSession(): void {
    const hostCtx = this.getUIContext().getHostContext();
    if (hostCtx) {
      HarmonyWidgetSyncService.shared().clearWidgetPrivateSnapshots(hostCtx as common.Context).catch(() => {
        this.getUIContext().showAlertDialog({
          title: '卡片隐私状态清理失败',
          message: '卡片隐私状态清理未全部确认。请重试退出；持续失败时请移除桌面卡片并清除应用数据。',
          primaryButton: { value: '知道了', action: () => {} }
        });
      });
    }
  }

  /** 认证恢复或新登录完成后仅在存在桌面卡片绑定时采集快照，避免无卡片用户在冷启动触发 15~30 路后台请求。 */
  private refreshWidgetSnapshotsForCurrentSession(): void {
    const hostCtx = this.getUIContext().getHostContext();
    if (hostCtx) { HarmonyWidgetSyncService.shared().syncAll(hostCtx as common.Context, true, true).catch(() => {}); }
  }

  /** 通知服务在根页面提交已恢复或新登录的会话后切换归属。 */
  private updateBusinessNotificationSession(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context) { HarmonyBusinessNotifications.shared().sessionDidChange(context); }
  }

  /** 清除主会话前立即撤销现有业务通知与尚未消费的点击。 */
  private endBusinessNotificationSession(): void {
    AppStorage.setOrCreate(HarmonyBusinessNotifications.PENDING_INTENT, '');
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context) { HarmonyBusinessNotifications.shared().sessionWillEnd(context); }
  }

  aboutToAppear(): void {
    if (AppStorage.get<boolean>(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) === undefined) {
      AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, true);
    }
    HarmonyAgentPetManager.shared();
    HarmonyBottomNavScrollBridge.register(this.subpageScrollListener);
    HarmonyAudioSession.shared().subscribe(this.audioSyncListener);
    MoviePilotRepository.shared().setOnSessionExpired(() => {
      this.handleLogout(true);
    });
    this.bootstrapSessionAndAppearance();
  }

  aboutToDisappear(): void {
    HarmonyPluginScanManager.shared().interrupt('主窗口已关闭');
    HarmonyBottomNavScrollBridge.unregister(this.subpageScrollListener);
    HarmonyAudioSession.shared().unsubscribe(this.audioSyncListener);
  }

  onPageShow(): void {
    if (this.authStage === 'main') {
      HarmonyAgentPetManager.shared().refresh(false).catch(() => {});
      if (this.isSuperuser) {
        this.triggerUsageReportIfAdmin(false);
      }
    }
  }

  /** 全局策略从任意页面刷新时立即撤下不可用的助手入口与当前会话页。 */
  private onAgentPolicyChanged(): void {
    if (!this.appAgentEnabled || !this.agentFloatingAvailable) {
      this.showAgentPetPicker = false;
    }
    if ((!this.appAgentEnabled || !this.agentEnabled) && this.currentRoute() === 'agent') {
      this.popRoute();
    }
  }

  /** 关闭音乐后退出当前音乐探索并停止服务绑定的音乐播放。 */
  private onMusicPolicyChanged(): void {
    if (this.musicEnabled) { return; }
    if (this.exploreSource === 'music') { this.exploreSource = 'tmdb_movies'; }
    if (this.subscribeHistoryType === '音乐') { this.subscribeHistoryType = '电影'; }
    if (HarmonyAudioSession.shared().isSessionBound()) {
      HarmonyAudioSession.shared().stopAndRelease();
      this.miniMusic = null;
    }
    if (this.activePlayer?.isAudio && this.activePlayer.isSessionBound !== false) { this.activePlayer = null; }
  }

  private isResourceSearchRoute(route: string): boolean {
    return route === 'resources' || route === 'sites' || route === 'downloads';
  }

  private onResourceSearchPolicyChanged(): void {
    if (!this.resourceSearchEnable) {
      const nextRoutes: string[] = [];
      const nextZoomKeys: string[] = [];
      const hasAlignedZoomKeys = this.routeZoomKeys.length === this.routeStack.length;
      let changed = false;
      for (let i = 0; i < this.routeStack.length; i++) {
        const route = this.routeStack[i];
        if (this.isResourceSearchRoute(route)) {
          changed = true;
          if (hasAlignedZoomKeys && this.routeZoomKeys[i].length > 0) {
            HarmonyMediaZoomStore.releaseRoute(this.routeZoomKeys[i]);
          }
          continue;
        }
        nextRoutes.push(route);
        if (hasAlignedZoomKeys) {
          nextZoomKeys.push(this.routeZoomKeys[i]);
        }
      }
      if (changed) {
        this.routeStack = nextRoutes;
        this.routeZoomKeys = hasAlignedZoomKeys ? nextZoomKeys : [];
      }
    }
  }

  /** 冷启动恢复绑定开始时的认证代次，不能覆盖已由交互切换的会话。 */
  private async bootstrapSessionAndAppearance(): Promise<void> {
    const repoAtStart = MoviePilotRepository.shared();
    const generation = repoAtStart.authLifecycleGeneration();
    const store = NativeHuksStore.shared();
    try {
      if (EntryAbility.storeInitPromise) {
        await EntryAbility.storeInitPromise;
      } else {
        const hostCtx = this.getUIContext().getHostContext();
        if (hostCtx) {
          await store.init(hostCtx as common.Context);
        }
        const appearanceJson = await store.loadAppearanceJson();
        if (appearanceJson.length > 2) {
          HarmonyAppearanceStore.importSnapshot(appearanceJson);
        }
        EntryAbility.markAppearanceHydratedAndSync();
      }

      const savedServers = await store.loadServersList();
      const activeSess = await store.loadActiveSession();
      if (generation !== repoAtStart.authLifecycleGeneration()) { this.hydratingSession = false; return; }
      this.savedServers = savedServers;
      if (activeSess && activeSess.serverUrl.length > 0 && activeSess.token.length > 0 && activeSess.keepLogin) {
        this.serverUrl = activeSess.serverUrl;
        this.userName = activeSess.userName || 'admin';
        // 持久化快照只用于恢复连接，不作为当前权限授权来源；等待 /user/current。
        this.isSuperuser = false;
        this.permissionState = harmonyPermissionsUnknown();
        this.userAvatar = activeSess.userAvatar || '';
        this.userLevel = activeSess.userLevel ?? MoviePilotRepository.parseJwtLevel(activeSess.token) ?? 1;
        this.allowSelfSigned = activeSess.allowSelfSigned;
        const repo = MoviePilotRepository.shared();
        const beforeLanguageRestore = HarmonyAppearanceStore.exportSnapshot();
        HarmonyAppearanceStore.activateLanguage(RustCoreBridge.normalizeServerAddress(activeSess.serverUrl), false);
        this.onLanguageChanged();
        const languageSnapshot = HarmonyAppearanceStore.exportSnapshot();
        if (languageSnapshot !== beforeLanguageRestore) { store.saveAppearanceJson(languageSnapshot).catch(() => {}); }
        repo.configureServer(activeSess.serverUrl, activeSess.allowSelfSigned);
        repo.setAuthToken(activeSess.token);
        repo.userLevel = this.userLevel;
        await repo.hydrateSession();
        this.permissionState = repo.permissionState;
        this.userName = repo.userName || this.userName;
        this.userAvatar = repo.userAvatar;
        this.isSuperuser = repo.isSuperuser;
        this.userLevel = repo.userLevel;
        this.normalizeNavigationForPermissions();
        this.authStage = 'main';
        this.updateBusinessNotificationSession();
        this.refreshWidgetSnapshotsForCurrentSession();
        HarmonyAgentPetManager.shared().ensureLoaded(`${this.serverUrl}|${this.userName}`).catch(() => {});
        this.triggerUsageReportIfAdmin();
        this.consumePendingIntents();
      } else {
        this.updateBusinessNotificationSession();
        this.clearWidgetSnapshotsForCurrentSession();
        if (this.savedServers.length > 0) {
          this.serverUrl = this.savedServers[0].url;
          this.allowSelfSigned = Boolean(this.savedServers[0].allowSelfSigned);
        }
      }
    } catch (error) {
      if (generation === repoAtStart.authLifecycleGeneration()) {
        this.updateBusinessNotificationSession();
        this.clearWidgetSnapshotsForCurrentSession();
      }
      if (((error as Error).message || '').includes('存储')) { this.showAuthCleanupFailure(); }
    }
    this.hydratingSession = false;
    this.consumePendingIntents();
  }

  /** 仅在超级管理员会话下检查实例统计开关，若开启则异步执行 24 小时节流匿名版本上报；回前台时自动重试此前失败的上报。 */
  private triggerUsageReportIfAdmin(forceLookup: boolean = true): void {
    if (!this.isSuperuser) { return; }
    const nowMs = Date.now();
    if (!forceLookup && nowMs - this.lastUsageLookupMs < 60_000) { return; }
    this.lastUsageLookupMs = nowMs;
    MoviePilotRepository.shared().fetchUsageReportingConfig().then((cfg) => {
      if (cfg && cfg.enabled) {
        HarmonyUsageReporter.shared().report(true, cfg.serverHost).catch(() => {});
      }
    }).catch(() => {});
  }

  onPendingDeepLinkChanged(): void {
    HarmonyPluginScanManager.shared().interrupt('外部导航已接管当前页面');
    this.consumePendingIntents();
  }

  onPendingMediaUriChanged(): void {
    HarmonyPluginScanManager.shared().interrupt('外部媒体已接管当前页面');
    this.consumePendingIntents();
  }

  private static normalizeServerOrigin(rawUrl: string): string {
    const trimmed = rawUrl.trim().replace(/\/+$/, '');
    if (trimmed.length === 0) { return ''; }
    return trimmed
      .replace(/^HTTPS:\/\//i, 'https://')
      .replace(/^HTTP:\/\//i, 'http://')
      .replace(/^(https:\/\/[^/:]+):443(?=\/|$)/i, '$1')
      .replace(/^(http:\/\/[^/:]+):80(?=\/|$)/i, '$1')
      .toLowerCase();
  }

  private consumePendingIntents(): void {
    this.consumeBusinessNotification();
    // 1. 外部文件关联（want.uri）无需登录会话即可直接本地播放
    const rawMedia = AppStorage.get<string>('mp_pending_media_uri') ?? '';
    if (rawMedia.length > 0) {
      AppStorage.setOrCreate('mp_pending_media_uri', '');
      const kind = RustCoreBridge.detectPlayableMediaKind(rawMedia, true);
      const rawName = rawMedia.substring(rawMedia.lastIndexOf('/') + 1);
      let title = '本地媒体';
      try {
        title = decodeURIComponent(rawName) || '本地媒体';
      } catch {
        title = rawName || '本地媒体';
      }
      const isLocalUri = rawMedia.startsWith('file://') || rawMedia.startsWith('/');
      this.playMedia({
        url: rawMedia,
        fdPath: isLocalUri ? rawMedia : undefined,
        title: title,
        subtitle: isLocalUri ? '本地媒体文件' : '外部直链媒体',
        isAudio: kind === 'audio',
        isSessionBound: false
      });
    }

    const rawDl = AppStorage.get<string>('mp_pending_deeplink') ?? '';
    if (rawDl.length === 0) {
      return;
    }

    // 2. 公开直链播放（moviepilot://play?url=...）不依赖实例登录态
    try {
      const peek = JSON.parse(rawDl) as Record<string, Object>;
      if (String(peek['kind'] ?? '') === 'playDirect') {
        AppStorage.setOrCreate('mp_pending_deeplink', '');
        AppStorage.setOrCreate('mp_pending_deeplink_origin', '');
        MoviePilotRepository.shared().fetchGlobalAgentPolicy(30_000).finally(() => { this.applyDeepLinkJson(rawDl); });
        return;
      }
    } catch {
      // fall through
    }

    if (this.authStage !== 'main') {
      return;
    }

    const rawOrigin = AppStorage.get<string>('mp_pending_deeplink_origin') ?? '';
    AppStorage.setOrCreate('mp_pending_deeplink', '');
    AppStorage.setOrCreate('mp_pending_deeplink_origin', '');
    if (rawOrigin.length > 0) {
      const expected = Index.normalizeServerOrigin(rawOrigin);
      const current = Index.normalizeServerOrigin(this.serverUrl);
      if (expected.length === 0 || expected !== current) {
        return;
      }
    }
    if (this.serverSwitchReturnStage === 'main') {
      this.serverSwitchReturnStage = '';
    }
    MoviePilotRepository.shared().fetchGlobalAgentPolicy(30_000).finally(() => { this.applyDeepLinkJson(rawDl); });
  }

  /** 冷启动先等认证恢复，再校验通知所属账号，用现有权限规则打开消息落点。 */
  private consumeBusinessNotification(): void {
    if (this.hydratingSession || this.authStage !== 'main') { return; }
    const raw = AppStorage.get<string>(HarmonyBusinessNotifications.PENDING_INTENT) ?? '';
    if (raw.length === 0) { return; }
    AppStorage.setOrCreate(HarmonyBusinessNotifications.PENDING_INTENT, '');
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
      if (!context) { return; }
      const intent = JSON.parse(raw) as HarmonyBusinessNotificationIntent;
      const service = HarmonyBusinessNotifications.shared();
      const route = service.routeForCurrentAccount(context, intent);
      if (route.length > 0) { this.applyDeepLinkJson(route); }
    } catch {
      // Ignore stale or malformed system entries.
    }
  }

  /** 原生深链保留文件实例与路径，并通过代次支持相同入口重复打开。 */
  private applyDeepLinkJson(rawJson: string): void {
    try {
      const obj = JSON.parse(rawJson) as Record<string, Object>;
      const target = String(obj['kind'] ?? 'discover');
      const kind = target === 'settings' && obj['sub'] === 'system' ? 'systemSettings' : target;
      const denied = this.deepLinkDeniedReason(kind, String(obj['source'] ?? ''));
      if (denied.length > 0) {
        this.showPermissionToast(denied);
        return;
      }
      if (kind === 'discover') {
        this.switchTab('discover', true);
      } else if (kind === 'library' || kind === 'mediaLibrary') {
        this.switchTab('library', true);
      } else if (kind === 'explore') {
        const src = String(obj['source'] ?? '');
        if (src.length > 0) {
          this.exploreSource = src;
        }
        this.pushRoute('explore');
      } else if (kind === 'subscriptions') {
        this.switchTab('subscribe', true);
      } else if (kind === 'subscribeCommunity') {
        this.pushRoute('subscribe_square');
      } else if (kind === 'calendar') {
        this.pushRoute('calendar');
      } else if (kind === 'dashboard' || kind === 'more' || kind === 'workspace') {
        this.switchTab('dashboard', true);
      } else if (kind === 'systemMonitor' || kind === 'system_monitor') {
        this.pushRoute('system_monitor');
      } else if (kind === 'authorizations') {
        this.membersAuthInitialTab = 1;
        this.pushRoute('members_auth');
      } else if (kind === 'messages') {
        this.switchTab('dashboard', true);
        const nextRev = (AppStorage.get<number>('mp_open_messages_revision') ?? 0) + 1;
        AppStorage.setOrCreate('mp_open_messages_revision', nextRev);
      } else if (kind === 'search') {
        this.pushRoute('search');
      } else if (kind === 'resources') {
        if (this.resourceSearchEnable) {
          this.resourceSearchKeyword = String(obj['keyword'] ?? obj['query'] ?? '');
          this.pushRoute('resources');
        }
      } else if (kind === 'downloads') {
        if (this.resourceSearchEnable) {
          this.pushRoute('downloads');
        }
      } else if (kind === 'files') {
        this.pushRoute('files');
        this.fileOpenRequest = JSON.stringify({
          storage: typeof obj['storage'] === 'string' ? String(obj['storage']) : 'local',
          path: typeof obj['path'] === 'string' ? String(obj['path']) : '/',
          revision: ++this.fileOpenSequence
        });
      } else if (kind === 'history') {
        this.pushRoute('history');
      } else if (kind === 'workflows') {
        this.pushRoute('workflows');
      } else if (kind === 'sites') {
        if (this.resourceSearchEnable) {
          this.pushRoute('sites');
        }
      } else if (kind === 'plugins') {
        this.pushRoute('plugins');
      } else if (kind === 'pluginDetail') {
        const pid = String(obj['plugin_id'] ?? '').trim();
        const surf = String(obj['surface'] ?? '').toLowerCase() === 'config' ? 'config' : 'dataPage';
        if (pid.length > 0) {
          this.pushRoute('plugins');
          MoviePilotRepository.shared().fetchPlugins('installed').then((list) => {
            const found = list.find((p) => p.id.toLowerCase() === pid.toLowerCase());
            if (found && found.renderMode.toLowerCase() === 'vue') {
              HarmonyPluginCapsuleManager.shared().openPlugin(found.id, found.pluginName, surf, found.hasPage, found.iconUrl ?? '');
            } else {
              AppStorage.setOrCreate('mp_pending_open_plugin_id', `${pid}|${surf}`);
            }
          }).catch(() => {
            AppStorage.setOrCreate('mp_pending_open_plugin_id', `${pid}|${surf}`);
          });
        }
      } else if (kind === 'agent') {
        if (this.appAgentEnabled && (this.agentEnabled || HarmonyAgentPetManager.shared().isAgentEnabled())) {
          this.pushRoute('agent');
        }
      } else if (kind === 'music' && this.musicEnabled) {
        this.exploreSource = 'music';
        this.pushRoute('music');
      } else if (kind === 'playbackSettings') {
        AppStorage.setOrCreate('mp_open_settings_sheet', 'playback');
        this.discardCurrentTabRoutes();
        this.pushRoute('settings');
      } else if (kind === 'appearance') {
        AppStorage.setOrCreate('mp_open_settings_sheet', 'appearance');
        this.discardCurrentTabRoutes();
        this.pushRoute('settings');
      } else if (kind === 'users') {
        AppStorage.setOrCreate('mp_open_settings_sheet', 'users');
        this.discardCurrentTabRoutes();
        this.pushRoute('users');
      } else if (kind === 'settings' || kind === 'systemSettings') {
        this.discardCurrentTabRoutes();
        AppStorage.setOrCreate('mp_open_settings_sheet', '');
        this.pushRoute('settings');
      } else if (kind === 'playDirect') {
        const directUrl = String(obj['direct_url'] ?? '').trim();
        if (directUrl.length > 0) {
          const rawTitle = obj['title'] !== null && obj['title'] !== undefined ? String(obj['title']).trim() : '';
          const mediaKind = String(obj['media_kind'] ?? 'video');
          this.playMedia({
            url: directUrl,
            title: rawTitle.length > 0 ? rawTitle : '外部直链媒体',
            subtitle: '外部直链媒体',
            isAudio: mediaKind === 'audio',
            isSessionBound: false
          });
        }
      } else if (kind === 'playMediaServerItem') {
        const itemId = String(obj['item_id'] ?? '').trim();
        const server = obj['server'] !== null && obj['server'] !== undefined ? String(obj['server']).trim() : '';
        if (itemId.length > 0) {
          this.playServerItemById(itemId, server, '媒体库播放');
        }
      } else if (kind === 'playStorageFile') {
        const storage = String(obj['storage'] ?? 'local').trim() || 'local';
        const filePath = String(obj['path'] ?? '').trim();
        if (filePath.length > 0) {
          this.playStorageFileByPath(storage, filePath, '');
        }
      } else if (kind === 'diagnostics') {
        const sec = this.normalizedDiagnosticSection(String(obj['section'] ?? 'check'));
        if (sec.length === 0) {
          this.showPermissionToast('系统诊断入口无效');
          return;
        }
        this.pushRoute(`diag_${sec}`);
      } else if (kind === 'mediaDetail') {
        const mediaId = String(obj['media_id'] ?? obj['id'] ?? '');
        if (mediaId.length > 0) {
          this.selectedMedia = {
            id: mediaId,
            mediaId: mediaId,
            tmdbId: /^\d+$/.test(mediaId) ? mediaId : '',
            doubanId: '',
            title: String(obj['title'] ?? '媒体详情'),
            enTitle: '',
            year: String(obj['year'] ?? ''),
            type: String(obj['media_type'] ?? '电影'),
            overview: '',
            vote: 0,
            posterUrl: '',
            backdropUrl: '',
            logoUrl: '',
            source: 'themoviedb',
            inLibrary: false,
            subtitle: '',
            percent: 0,
            serverName: '',
            playUrl: ''
          };
          this.pushRoute('detail');
        }
      }
    } catch {
      // ignore malformed deeplink
    }
  }

  private currentRoute(): string {
    return this.routeStack.length > 0 ? this.routeStack[this.routeStack.length - 1] : 'tab';
  }

  /** 将深链动作映射到同一套路由权限门禁，拒绝时不修改导航栈。 */
  private deepLinkDeniedReason(kind: string, source: string = ''): string {
    if (kind === 'explore' && source.trim().toLowerCase() === 'music' && !this.musicEnabled) {
      return '当前服务器已关闭音乐功能';
    }
    const routeByKind: Map<string, string> = new Map<string, string>();
    routeByKind.set('agent', 'agent');
    routeByKind.set('library', 'media_library');
    routeByKind.set('mediaLibrary', 'media_library');
    routeByKind.set('explore', 'explore');
    routeByKind.set('subscriptions', 'subscriptions');
    routeByKind.set('subscribeCommunity', 'subscribe_square');
    routeByKind.set('calendar', 'calendar');
    routeByKind.set('search', 'search');
    routeByKind.set('resources', 'resources');
    routeByKind.set('downloads', 'downloads');
    routeByKind.set('files', 'files');
    routeByKind.set('history', 'history');
    routeByKind.set('workflows', 'workflows');
    routeByKind.set('sites', 'sites');
    routeByKind.set('plugins', 'plugins');
    routeByKind.set('pluginDetail', 'pluginDetail');
    routeByKind.set('users', 'users');
    routeByKind.set('authorizations', 'authorizations');
    routeByKind.set('systemMonitor', 'system_monitor');
    routeByKind.set('system_monitor', 'system_monitor');
    routeByKind.set('systemSettings', 'systemSettings');
    routeByKind.set('diagnostics', 'diag_check');
    routeByKind.set('mediaDetail', 'detail');
    routeByKind.set('playMediaServerItem', 'mediaserver_detail');
    routeByKind.set('playStorageFile', 'files');
    routeByKind.set('music', 'music');
    const route = routeByKind.get(kind) ?? '';
    return route ? harmonyRouteDeniedReason(route, this.permissionState, this.resourceSearchEnable, this.musicEnabled) : '';
  }

  /** 只接受诊断页面已注册的分区，未知值按无效深链拒绝。 */
  private normalizedDiagnosticSection(raw: string): string {
    const section = raw.trim().toLowerCase();
    return DIAGNOSTIC_SECTIONS.indexOf(section) >= 0 ? section : '';
  }

  /** 使用鸿蒙原生提示明确告知被权限或实例策略拦截的动作。 */
  private showPermissionToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: 2200 });
    } catch {
      // 页面退出时无法显示提示，不改变拒绝结果。
    }
  }

  private activeMainTabIndex(): number {
    const idx = MAIN_TAB_ORDER.indexOf(this.selectedTab);
    return idx >= 0 ? idx : 0;
  }

  /** 只有权限已解析且分类明确为 true 时，才允许挂载会主动请求数据的主页面。 */
  private canUsePermissionCategory(category: string): boolean {
    if (this.permissionState.status !== 'resolved' || !this.permissionState.permissions) {
      return false;
    }
    if (category === 'discovery') { return this.permissionState.permissions.discovery === true; }
    if (category === 'search') { return this.permissionState.permissions.search === true; }
    if (category === 'subscribe') { return this.permissionState.permissions.subscribe === true; }
    if (category === 'library') { return this.permissionState.permissions.library === true; }
    if (category === 'agent') { return this.permissionState.permissions.agent === true; }
    if (category === 'manage') { return this.permissionState.permissions.manage === true; }
    if (category === 'admin') { return this.permissionState.permissions.admin === true; }
    return false;
  }

  /** 发现、片库或站点资源任一可用时展示悬浮搜索圆钮。 */
  private canUseSearchEntry(): boolean {
    const canResourceSearch = this.resourceSearchEnable && this.canUsePermissionCategory('search') &&
      this.permissionState.permissions?.features['search.resource'] !== false;
    return this.canUsePermissionCategory('discovery') || this.canUsePermissionCategory('library') || canResourceSearch;
  }

  /** 默认首页为发现；无发现权限时按片库、订阅、我的顺序自动回退。 */
  private firstAllowedMainTab(): HarmonyMainTab {
    if (this.canUsePermissionCategory('discovery')) { return 'discover'; }
    if (this.canUsePermissionCategory('library')) { return 'library'; }
    if (this.canUsePermissionCategory('subscribe')) { return 'subscribe'; }
    return 'dashboard';
  }

  /** 根页面沿用设置页导航和退出、切换服务器回调。 */
  @Builder
  private settingsPage(rootTab: boolean) {
        HarmonySettingsHubPage({
          rootTab: rootTab,
          serverUrl: this.serverUrl,
          userName: this.userName,
          isSuperuser: this.isSuperuser,
          onBack: () => this.popRoute(),
          onSwitchServer: () => {
            this.serverSwitchReturnStage = 'main';
          },
          onWidgetBackgroundChange: (context: common.Context) => {
            HarmonyWidgetSyncService.shared().refreshAllActiveForms(context).catch(() => {});
          },
          onLogout: () => this.handleLogout(false)
        })
  }

  /** 按路由所属 Tab 的内容源判断探索页是否需要音乐或媒体库权限。 */
  private permissionRouteName(route: string, source: string = this.exploreSource): string {
    if (route === 'explore') {
      const lower = source.trim().toLowerCase();
      if (lower === 'music') { return 'music'; }
      if (lower === 'favorites') { return 'media_library'; }
    }
    return route;
  }

  /** 权限解析完成后将默认发现页回退到仍可用的安全主 Tab。 */
  private normalizeNavigationForPermissions(): void {
    const discoveryAllowed = this.canUsePermissionCategory('discovery');
    const libraryAllowed = this.canUsePermissionCategory('library');
    const subscribeAllowed = this.canUsePermissionCategory('subscribe');
    if ((this.selectedTab === 'discover' && !discoveryAllowed) ||
      (this.selectedTab === 'library' && !libraryAllowed) ||
      (this.selectedTab === 'subscribe' && !subscribeAllowed)) {
      const fallbackTab = this.firstAllowedMainTab();
      this.discardCurrentTabRoutes();
      this.selectedTab = fallbackTab;
      this.restoreSavedTabRoutes(fallbackTab, false);
      this.tabsController.changeIndex(MAIN_TAB_ORDER.indexOf(fallbackTab));
    }
    for (const route of this.routeStack) {
      const denied = harmonyRouteDeniedReason(this.permissionRouteName(route), this.permissionState,
        this.resourceSearchEnable, this.musicEnabled);
      if (denied.length > 0) {
        this.discardCurrentTabRoutes();
        this.showPermissionToast(denied);
        break;
      }
    }
  }

  /** 将仓库最新的已验证权限与身份回写根页面，供登录后的导航和入口立即使用。 */
  private syncRootSessionFromRepository(result: MpLoginResult): void {
    const repo = MoviePilotRepository.shared();
    if (this.authStage !== 'main' || !repo.isCommittedLogin(result)) { return; }
    this.permissionState = repo.permissionState;
    this.userName = repo.userName || this.userName;
    this.userAvatar = repo.userAvatar;
    this.isSuperuser = repo.isSuperuser;
    this.userLevel = repo.userLevel;
    this.normalizeNavigationForPermissions();
  }

  /** 无权主页面显示明确反馈，并避免挂载会发起受保护请求的页面。 */
  @Builder
  permissionBlockedTabBuilder(message: string) {
    Column({ space: 12 }) {
      Text(message)
        .fontSize(16)
        .fontColor(HarmonyThemeColors.primaryText(this.isDark))
      Text('请联系实例管理员调整账号权限。')
        .fontSize(13)
        .fontColor(HarmonyThemeColors.secondaryText(this.isDark))
    }
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .height('100%')
    .padding(24)
  }

  private currentZoomKey(): string {
    if (this.routeZoomKeys.length === this.routeStack.length && this.routeZoomKeys.length > 0) {
      return this.routeZoomKeys[this.routeZoomKeys.length - 1];
    }
    return '';
  }

  private onCollapseBottomNavPrefChanged(): void {
    if (!this.collapseBottomNavOnSubpageScroll) {
      this.bottomNavCollapsed = false;
      if (this.bottomNavScrollTracker) {
        this.bottomNavScrollTracker.reset();
      }
    }
  }

  private onImmersiveCanvasChanged(): void {
    if (this.immersiveCanvasActive) {
      this.bottomNavCollapsed = false;
      if (this.bottomNavScrollTracker) {
        this.bottomNavScrollTracker.reset();
      }
    }
  }

  /** 仅沉浸、详情、画布与对话类二级页面隐藏底部导航栏；主页面与常规二级浏览/工具页保留底栏。 */
  private shouldHideBottomNavForRoute(route: string): boolean {
    if (route === 'detail' || route === 'season_detail' || route === 'mediaserver_detail'
      || route === 'person' || route === 'agent') {
      return true;
    }
    if ((route === 'workflows' || route === 'plugins') && this.immersiveCanvasActive) {
      return true;
    }
    return false;
  }

  /** 当前窄屏页面是否应显示底部导航栏。 */
  private shouldShowBottomNav(): boolean {
    return !this.isWideLayout() && !this.shouldHideBottomNavForRoute(this.currentRoute());
  }

  /** 主页面永不折叠；仅在保留底栏的二级页面且用户开启开关时允许滚动折叠。 */
  private canCollapseBottomNav(): boolean {
    return this.shouldShowBottomNav() && this.routeStack.length > 0 && this.collapseBottomNavOnSubpageScroll;
  }

  private resetBottomNavCollapse(applyCooldown: boolean = false): void {
    this.bottomNavScrollTracker.reset(applyCooldown);
    this.bottomNavCollapsed = false;
  }

  /** 主页面保持底栏常驻展开，不响应一级标签页滚动折叠。 */
  private handleMainTabScrollOffset(_offsetY: number): void {
    if (this.bottomNavCollapsed) {
      this.bottomNavScrollTracker.reset();
      this.bottomNavCollapsed = false;
    }
  }

  /** 仅响应当前活动二级页面的纵向滚动增量，驱动慢折叠、快展开与边界展开。 */
  private handleSubpageScrollDelta(event: HarmonyBottomNavScrollEvent): void {
    if (!this.canCollapseBottomNav()) {
      return;
    }
    const activeRoute = this.currentRoute();
    if (!this.matchesScrollRouteKey(event.routeKey, activeRoute)) {
      return;
    }
    const next = this.bottomNavScrollTracker.onScrollDelta(
      event.deltaY,
      event.isUserDrag,
      event.isFling,
      event.offsetY
    );
    if (next !== this.bottomNavCollapsed) {
      this.bottomNavCollapsed = next;
    }
  }

  /** 活动二级页面触及顶部或底部边界时无条件展开底栏。 */
  private handleSubpageScrollBoundary(routeKey: string, boundary: HarmonyBottomNavScrollBoundary): void {
    if (!this.canCollapseBottomNav()) {
      return;
    }
    if (!this.matchesScrollRouteKey(routeKey, this.currentRoute())) {
      return;
    }
    const next = this.bottomNavScrollTracker.onReachBoundary(boundary);
    if (next !== this.bottomNavCollapsed) {
      this.bottomNavCollapsed = next;
    }
  }

  /** 校验上报滚动的二级页面键是否对应当前前台路由，避免后台路由串扰。 */
  private matchesScrollRouteKey(routeKey: string, activeRoute: string): boolean {
    if (routeKey === activeRoute) {
      return true;
    }
    if (routeKey === 'diagnostics' && activeRoute.startsWith('diag_')) {
      return true;
    }
    if (routeKey === 'settings' && (activeRoute === 'settings' || activeRoute === 'systemSettings'
      || activeRoute === 'users' || activeRoute === 'authorizations' || activeRoute === 'appearance')) {
      return true;
    }
    return false;
  }

  /** 普通页面入口恢复默认文件位置，不复用上一次深链的账号路径。 */
  private pushRoute(route: string): void {
    const policyRoute = this.permissionRouteName(route);
    const denied = harmonyRouteDeniedReason(policyRoute, this.permissionState, this.resourceSearchEnable, this.musicEnabled);
    if (denied.length > 0) {
      this.showPermissionToast(denied);
      return;
    }
    this.bottomNavCollapsed = false;
    if (this.bottomNavScrollTracker) {
      this.bottomNavScrollTracker.reset();
    }
    if (route === 'files') {
      this.fileOpenRequest = JSON.stringify({ storage: 'local', path: '/', revision: ++this.fileOpenSequence });
      this.fileResumeRequest = '';
    }
    const key = `zoom_${++this.mediaZoomSeq}`;
    if (route === 'detail' || route === 'mediaserver_detail') {
      HarmonyMediaZoomStore.bindPendingToRoute(key);
    }
    const baseKeys = this.routeZoomKeys.length === this.routeStack.length
      ? this.routeZoomKeys
      : this.routeStack.map(() => '');
    this.routeZoomKeys = [...baseKeys, key];
    this.routeStack = [...this.routeStack, route];
  }

  private popRoute(): void {
    this.bottomNavCollapsed = false;
    if (this.bottomNavScrollTracker) {
      this.bottomNavScrollTracker.reset();
    }
    if (this.routeStack.length > 0) {
      if (this.routeZoomKeys.length === this.routeStack.length) {
        const poppedKey = this.routeZoomKeys[this.routeZoomKeys.length - 1];
        if (poppedKey.length > 0) {
          HarmonyMediaZoomStore.releaseRoute(poppedKey);
        }
        this.routeZoomKeys = this.routeZoomKeys.slice(0, this.routeZoomKeys.length - 1);
      } else {
        this.routeZoomKeys = [];
      }
      this.routeStack = this.routeStack.slice(0, this.routeStack.length - 1);
    }
  }

  /** 将当前二级路由和入口参数保存在其所属 Tab。 */
  private snapshotTabRoutes(): HarmonyTabRouteState {
    return {
      routes: this.routeStack,
      zoomKeys: this.routeZoomKeys,
      fileRequest: this.fileResumeRequest || this.fileOpenRequest,
      exploreSource: this.exploreSource,
      libraryId: this.activeLibraryId,
      libraryServer: this.activeLibraryServer,
      searchKeyword: this.resourceSearchKeyword,
      subscribeHistoryType: this.subscribeHistoryType,
      media: this.selectedMedia,
      seasonSeries: this.selectedSeasonSeries,
      season: this.selectedSeasonInfo,
      seasonSeriesItemId: this.selectedSeasonSeriesItemId,
      seasonServer: this.selectedSeasonServer,
      person: this.selectedPerson
    };
  }

  /** 同时恢复路由和入口参数；首次进入时将二级页面清空。 */
  private restoreTabRoutes(state?: HarmonyTabRouteState): void {
    this.routeStack = state?.routes ?? [];
    this.routeZoomKeys = state?.zoomKeys ?? [];
    this.fileOpenRequest = state?.fileRequest ?? '';
    this.fileResumeRequest = '';
    this.exploreSource = state?.exploreSource ?? 'tmdb_movies';
    this.activeLibraryId = state?.libraryId ?? '';
    this.activeLibraryServer = state?.libraryServer ?? '';
    this.resourceSearchKeyword = state?.searchKeyword ?? '';
    const historyType = state?.subscribeHistoryType ?? '电影';
    this.subscribeHistoryType = historyType === '音乐' && !this.musicEnabled ? '电影' : historyType;
    this.selectedMedia = state?.media ?? null;
    this.selectedSeasonSeries = state?.seasonSeries ?? null;
    this.selectedSeasonInfo = state?.season ?? {
      seasonNumber: 1, name: '第 1 季', episodeCount: 0, airDate: '', posterUrl: '', overview: ''
    };
    this.selectedSeasonSeriesItemId = state?.seasonSeriesItemId ?? '';
    this.selectedSeasonServer = state?.seasonServer ?? '';
    this.selectedPerson = state?.person ?? null;
  }

  /** 返回被停用的 Tab 时重新验证其每个页面的权限和当前功能开关。 */
  private deniedSavedRoute(state: HarmonyTabRouteState): string {
    for (const route of state.routes) {
      if (route === 'agent' && (!this.appAgentEnabled || !this.agentEnabled)) { return '智能助手已停用'; }
      const denied = harmonyRouteDeniedReason(this.permissionRouteName(route, state.exploreSource),
        this.permissionState, this.resourceSearchEnable, this.musicEnabled);
      if (denied.length > 0) { return denied; }
    }
    return '';
  }

  /** 记录当前文件目录及其远端标识，保持恢复请求独立于正在工作的文件页。 */
  private rememberFileLocation(request: string, storage: string, path: string, directories: MpStorageFile[]): void {
    if (this.currentRoute() !== 'files' || request !== this.fileOpenRequest) { return; }
    this.fileResumeRequest = JSON.stringify({ storage, path, directories, revision: ++this.fileOpenSequence });
  }

  /** 根路由操作回到当前栏目的一级页并释放其二级转场。 */
  private discardCurrentTabRoutes(): void {
    this.routeZoomKeys.forEach((key: string) => HarmonyMediaZoomStore.releaseRoute(key));
    this.restoreTabRoutes();
    HarmonyMediaZoomStore.resetActiveInteraction();
  }

  /** 回到暂存栏目时重新检查权限；指向一级页的深链只清除目标栏目的历史。 */
  private restoreSavedTabRoutes(tab: HarmonyMainTab, reset: boolean): void {
    const saved = this.tabRouteStates.get(tab);
    this.tabRouteStates.delete(tab);
    if (saved && (reset || this.deniedSavedRoute(saved).length > 0)) {
      saved.zoomKeys.forEach((key: string) => HarmonyMediaZoomStore.releaseRoute(key));
      this.restoreTabRoutes();
      return;
    }
    this.restoreTabRoutes(saved);
  }

  /** 身份变更时清空当前及所有停用中的 Tab 页面和转场数据。 */
  private clearSessionNavigation(): void {
    this.tabRouteStates.clear();
    this.restoreTabRoutes();
    HarmonyMediaZoomStore.clear();
  }

  /** 切换时恢复目标 Tab 自己的二级栈，再点当前 Tab 保留返回一级页或一键回顶的入口。 */
  private switchTab(tab: HarmonyMainTab, reset: boolean = false): void {
    const tabRoute = tab === 'discover'
      ? 'explore'
      : (tab === 'library' ? 'media_library' : (tab === 'subscribe' ? 'subscriptions' : ''));
    if (tabRoute.length > 0) {
      const denied = harmonyRouteDeniedReason(tabRoute, this.permissionState, this.resourceSearchEnable, this.musicEnabled);
      if (denied.length > 0) {
        this.showPermissionToast(denied);
        return;
      }
    }
    this.bottomNavCollapsed = false;
    if (this.bottomNavScrollTracker) {
      this.bottomNavScrollTracker.reset();
    }
    if (tab === this.selectedTab) {
      if (this.routeStack.length === 0) {
        const nextNonce = (this.scrollToTopNonce || 0) + 1;
        this.scrollToTopNonce = nextNonce;
        try {
          AppStorage.setOrCreate('mp_tab_scroll_top_target', tab);
          AppStorage.setOrCreate('mp_tab_scroll_top_nonce', nextNonce);
        } catch {
          // ignore in headless route unit tests without AppStorage
        }
      } else {
        this.discardCurrentTabRoutes();
      }
    } else {
      if (this.currentRoute() === 'search') {
        this.popRoute();
      }
      if (this.routeStack.length > 0) {
        this.tabRouteStates.set(this.selectedTab, this.snapshotTabRoutes());
      }
      this.selectedTab = tab;
      this.restoreSavedTabRoutes(tab, reset);
      HarmonyMediaZoomStore.resetActiveInteraction();
    }
    const idx = MAIN_TAB_ORDER.indexOf(tab);
    if (idx >= 0) {
      this.tabsController.changeIndex(idx);
    }
  }

  private isOnCellularNetwork(): boolean {
    try {
      const net = connection.getDefaultNetSync();
      const caps = connection.getNetCapabilitiesSync(net);
      if (caps && Array.isArray(caps.bearerTypes)) {
        const hasCellular = caps.bearerTypes.includes(connection.NetBearType.BEARER_CELLULAR);
        const hasWifiOrEth = caps.bearerTypes.includes(connection.NetBearType.BEARER_WIFI) ||
          caps.bearerTypes.includes(connection.NetBearType.BEARER_ETHERNET);
        return hasCellular && !hasWifiOrEth;
      }
    } catch {
      // ignore when network capability query is restricted
    }
    return false;
  }

  private commitPlayMedia(req: HarmonyPlaybackRequest): void {
    this.activePlayer = req;
    if (req.isAudio) {
      this.miniMusic = req;
    }
  }

  /** 仅远程播放按偏好弹出移动网络确认，本机媒体流直接起播。 */
  private playMedia(req: HarmonyPlaybackRequest): void {
    if (this.authStage === 'main' && !req.localStreamToken && !req.fdPath && !this.canUsePermissionCategory('library')) { return; }
    const isRemoteHttp = !req.localStreamToken && (req.fdPath ?? '').trim().length === 0 && /^https?:\/\//i.test(req.url.trim());
    if (isRemoteHttp && PlaybackPreferencesStore.getCellularWarn() && this.isOnCellularNetwork()) {
      try {
        this.getUIContext().showAlertDialog({
          title: '移动网络播放提醒',
          message: '当前正使用移动数据网络，在线播放音视频可能消耗较多流量，是否继续播放？',
          autoCancel: true,
          primaryButton: {
            value: '取消',
            action: () => {}
          },
          secondaryButton: {
            value: '继续播放',
            fontColor: this.accentHex,
            action: () => {
              this.commitPlayMedia(req);
            }
          }
        });
        return;
      } catch {
        // fallback directly if dialog context unavailable
      }
    }
    this.commitPlayMedia(req);
  }

  private openMediaSmart(it: MpMediaItem): void {
    this.selectedMedia = it;
    const isMediaServerCard = it.source === 'mediaserver' || it.source === 'library' ||
      (Boolean(it.serverItemId && it.serverItemId.length > 0) && it.serverName.length > 0 && it.mediaId.length === 0);
    this.pushRoute(isMediaServerCard ? 'mediaserver_detail' : 'detail');
  }

  private async playServerItemById(itemId: string, server: string, fallbackTitle: string): Promise<void> {
    if (!this.canUsePermissionCategory('library')) { return; }
    try {
      const info = await MoviePilotRepository.shared().fetchVideoStreamInfo(itemId, server);
      if (info && info.contentUrl.length > 0) {
        this.playMedia(buildPlaybackRequestFromStreamInfo(
          info,
          fallbackTitle,
          server || '媒体库播放'
        ));
      }
    } catch {
      // ignore stream lookup error
    }
  }

  /** 原生播放在请求入口固定旧类型首项，票据与 STRM 下载复用同一实例。 */
  private async playStorageFileByPath(storage: string, filePath: string, fallbackTitle: string): Promise<void> {
    if (!this.canUsePermissionCategory('library')) { return; }
    const cleanPath = filePath.trim();
    if (!cleanPath) {
      return;
    }
    const fileName = cleanPath.substring(cleanPath.lastIndexOf('/') + 1) || fallbackTitle || '存储媒体';
    const displayTitle = fallbackTitle.trim().length > 0 ? fallbackTitle : fileName;
    const kind = RustCoreBridge.detectPlayableMediaKind(fileName.includes('.') ? fileName : cleanPath) || 'video';
    const repo = MoviePilotRepository.shared();

    try {
      const catalog = await repo.fetchStorages();
      if (catalog.length === 0) { return; }
      const cleanStorage = resolveStorage(catalog, (storage || 'local').trim());
      const storageTitle = findStorage(catalog, cleanStorage)?.name || cleanStorage;
      const isStrm = RustCoreBridge.isStrmPath(fileName) || RustCoreBridge.isStrmPath(cleanPath);
      const shouldTryTicket = cleanStorage === 'local' || !isStrm;
      if (shouldTryTicket) {
        const ticketId = await repo.createStorageStreamTicket(cleanStorage, cleanPath, fileName, kind === 'audio' ? 'audio' : 'video');
        if (ticketId.length > 0) {
          const stream = await repo.fetchVideoStreamInfo(ticketId, '');
          if (stream && stream.contentUrl.length > 0) {
            this.playMedia(buildPlaybackRequestFromStreamInfo(stream, displayTitle, storageTitle));
            return;
          }
        }
      }

      // 严禁对真实音视频文件回退 storage/download 整文件下载，仅允许远端轻量 .strm 指针文件解析直链
      if (!isStrm) {
        return;
      }

      const dotIdx = fileName.lastIndexOf('.');
      const ext = dotIdx >= 0 ? fileName.substring(dotIdx) : '';
      const hostCtx = this.getUIContext().getHostContext();
      const cacheDir = hostCtx ? hostCtx.cacheDir : '';
      if (!cacheDir) {
        return;
      }
      const cachedPath = await repo.downloadStorageFileToCache(cleanStorage, cleanPath, fileName, ext, cacheDir);
      if (cachedPath.length > 0) {
        const strmSpec = resolveLocalStrmFile(cachedPath, true);
        if (strmSpec) {
          this.playMedia({
            url: strmSpec.url,
            headers: strmSpec.headers,
            activeRouteKind: 'strm_direct',
            title: displayTitle.replace(/\.strm$/i, '') || displayTitle,
            subtitle: storageTitle,
            isAudio: strmSpec.mediaKind === 'audio',
            isSessionBound: false
          });
        }
      }
    } catch {
      // ignore storage playback lookup error
    }
  }

  /** 只接受同一实例已落盘的会话证明，根页不再重新关联可变地址或异步保存令牌。 */
  private acceptCommittedLogin(result: MpLoginResult): void {
    const repo = MoviePilotRepository.shared();
    if (this.authStage !== 'login' || result.serverUrl !== this.serverUrl || !repo.isCommittedLogin(result)) { return; }
    const serverUrl = result.serverUrl ?? '';
    this.userName = result.userName; this.isSuperuser = result.isSuperuser; this.userAvatar = result.avatar;
    this.permissionState = result.permissionState ?? harmonyPermissionsUnknown();
    this.userLevel = result.userLevel ?? MoviePilotRepository.parseJwtLevel(result.token) ?? 1;
    const updatedServers = this.savedServers.map((s: SavedServerEntry): SavedServerEntry => {
      if (s.url === serverUrl) {
        return {
          id: s.id,
          name: s.name,
          url: s.url,
          username: result.userName,
          lastUsedMs: Date.now(),
          allowSelfSigned: this.allowSelfSigned
        };
      }
      return s;
    });
    this.savedServers = updatedServers;
    NativeHuksStore.shared().saveServersList(updatedServers).catch(() => {});
    this.serverSwitchReturnStage = '';
    this.authStage = 'main';
    this.updateBusinessNotificationSession();
    this.refreshWidgetSnapshotsForCurrentSession();
    this.normalizeNavigationForPermissions();
    HarmonyAgentPetManager.shared().ensureLoaded(`${serverUrl}|${this.userName}`).catch(() => {});
    this.triggerUsageReportIfAdmin();
    this.consumePendingIntents();
    repo.hydrateSession().then(() => {
      this.syncRootSessionFromRepository(result);
      this.consumeBusinessNotification();
    }).catch(() => {
      this.syncRootSessionFromRepository(result);
    });
  }

  /** 从地址选择返回时保留既有页面阶段。 */
  private restoreFromServerSwitch(): void {
    HarmonyAppearanceStore.cancelPendingLanguage();
    NativeHuksStore.shared().saveAppearanceJson(HarmonyAppearanceStore.exportSnapshot()).catch(() => {});
    const prev = this.serverSwitchReturnStage;
    this.serverSwitchReturnStage = '';
    if (prev === 'login') {
      this.authStage = 'login';
    } else if (prev === 'main') {
      this.authStage = 'main';
    }
  }

  /** 地址连接先撤销旧认证，确保迟到结果不能重新切回旧地址。 */
  private commitConnectedServer(url: string, selfSigned: boolean): void {
    HarmonyPluginScanManager.shared().interrupt('实例连接已变更');
    HarmonyAppearanceStore.activateLanguage(RustCoreBridge.normalizeServerAddress(url), true);
    this.onLanguageChanged();
    NativeHuksStore.shared().saveAppearanceJson(HarmonyAppearanceStore.exportSnapshot()).catch(() => {});
    const returningFromMain = this.serverSwitchReturnStage === 'main';
    const sameAuthenticatedServer = returningFromMain &&
      url === this.serverUrl &&
      MoviePilotRepository.shared().token.length > 0;

    if (sameAuthenticatedServer) {
      this.allowSelfSigned = selfSigned;
      MoviePilotRepository.shared().configureServer(url, selfSigned);
      this.updateBusinessNotificationSession();
      this.serverSwitchReturnStage = '';
      this.authStage = 'main';
      return;
    }

    if (returningFromMain && url !== this.serverUrl) {
      HarmonyAgentPetManager.shared().reset();
      HarmonyPluginCapsuleManager.shared().closeAndDestroy();
      if (HarmonyAudioSession.shared().stopIfSessionBound()) {
        this.miniMusic = null;
      }
      if (this.activePlayer && this.activePlayer.isSessionBound !== false) {
        this.activePlayer = null;
      }
      this.endBusinessNotificationSession();
      MoviePilotRepository.shared().clearSession();
      this.clearWidgetSnapshotsForCurrentSession();
      this.clearPersistedLogin();
      MpImageLoader.clearCache();
      clearEntityLogoCache();
      try {
        webview.WebCookieManager.clearAllCookiesSync();
      } catch {
        // ignore cookie cleanup error
      }
      try {
        webview.WebStorage.deleteAllData();
      } catch {
        // ignore web domStorage cleanup error
      }
      this.clearSessionNavigation();
      this.selectedTab = 'discover';
    }

    AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, true);
    this.serverUrl = url;
    this.allowSelfSigned = selfSigned;
    MoviePilotRepository.shared().configureServer(url, selfSigned);
    this.serverSwitchReturnStage = '';
    this.authStage = 'login';
  }

  /** 内存立即注销；磁盘清理失败明确提示并提供重试，不承诺重启即可解决。 */
  private clearPersistedLogin(retry: boolean = false): void {
    const repo = MoviePilotRepository.shared();
    if (retry) {
      // 旧提示的按钮不得清除用户后来已经建立的新会话。
      if (repo.token.length > 0 || this.authStage === 'main') { return; }
      repo.cancelLoginAttempt();
    }
    const store = NativeHuksStore.shared();
    const task = retry ? store.retryAuthCleanup() : store.clearActiveSession();
    task.catch(() => { this.showAuthCleanupFailure(); });
  }

  /** 清理或冷启动恢复失败时给出准确后果及用户可执行的恢复动作。 */
  private showAuthCleanupFailure(): void {
    const repo = MoviePilotRepository.shared();
    if (repo.token.length > 0 || this.authStage === 'main') { return; }
    this.getUIContext().showAlertDialog({
      title: '登录信息清理失败',
      message: '当前界面已退出登录，但设备上的登录信息尚未确认清除。请重试清理；如果持续失败，请先清除应用数据，避免重新打开时恢复旧登录。',
      autoCancel: false,
      primaryButton: { value: '稍后处理', action: () => {} },
      secondaryButton: { value: '重试清理', action: () => { this.clearPersistedLogin(true); } }
    });
  }

  /** 同步撤销内存身份和旧提交，再排队清理持久化会话。 */
  private handleLogout(_fromSessionExpired: boolean = false): void {
    HarmonyPluginScanManager.shared().interrupt('认证会话已结束');
    if (this.authStage !== 'main' && _fromSessionExpired) {
      return;
    }
    this.serverSwitchReturnStage = '';
    HarmonyAgentPetManager.shared().reset();
    HarmonyPluginCapsuleManager.shared().closeAndDestroy();
    if (HarmonyAudioSession.shared().stopIfSessionBound()) {
      this.miniMusic = null;
    }
    if (this.activePlayer && this.activePlayer.isSessionBound !== false) {
      this.activePlayer = null;
    }
    AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, true);
    this.endBusinessNotificationSession();
    MoviePilotRepository.shared().clearSession();
    this.clearWidgetSnapshotsForCurrentSession();
    this.clearPersistedLogin();
    MpImageLoader.clearCache();
    clearEntityLogoCache();
    try {
      webview.WebCookieManager.clearAllCookiesSync();
    } catch {
      // ignore cookie cleanup error
    }
    try {
      webview.WebStorage.deleteAllData();
    } catch {
      // ignore web domStorage cleanup error
    }
    this.clearSessionNavigation();
    this.selectedTab = 'discover';
    this.authStage = this.serverUrl.length > 0 ? 'login' : 'connect';
  }

  private dismissAudioPlayerRespectingPreference(): void {
    if (PlaybackPreferencesStore.getKeepMiniBar()) {
      this.miniMusic = HarmonyAudioSession.shared().currentRequest() ?? this.activePlayer;
    } else {
      HarmonyAudioSession.shared().stopAndRelease();
      this.miniMusic = null;
    }
    this.activePlayer = null;
  }

  /** 先退出当前半模态或播放器，再处理应用导航。 */
  onBackPress(): boolean {
    if (HarmonyPluginScanManager.shared().consumeBack()) { return true; }
    if (this.activePlayer) {
      if (this.activePlayer.isAudio) {
        this.dismissAudioPlayerRespectingPreference();
      } else {
        this.activePlayer = null;
      }
      return true;
    }
    if (this.showDeviceSmb) {
      this.showDeviceSmb = false;
      return true;
    }
    if (this.showBluRay) {
      this.showBluRay = false;
      return true;
    }
    if (this.authStage === 'main' && HarmonyPluginCapsuleManager.shared().handleSystemBackPress()) {
      return true;
    }
    if (this.serverSwitchReturnStage.length > 0) {
      this.restoreFromServerSwitch();
      return true;
    }
    if (this.authStage === 'login') {
      this.authStage = 'connect';
      return true;
    }
    if (this.authStage === 'main') {
      if (this.currentRoute() === 'plugins' && (AppStorage.get<boolean>('mp_plugin_detail_open') ?? false)) {
        const curReq = AppStorage.get<number>('mp_plugin_detail_close_req') ?? 0;
        AppStorage.setOrCreate('mp_plugin_detail_close_req', curReq + 1);
        return true;
      }
      if (this.currentRoute() === 'files' && (AppStorage.get<boolean>('mp_file_can_navigate_up') ?? false)) {
        const curNav = AppStorage.get<number>('mp_file_navigate_up_req') ?? 0;
        AppStorage.setOrCreate('mp_file_navigate_up_req', curNav + 1);
        return true;
      }
      if (
        (this.currentRoute() === 'detail' || this.currentRoute() === 'mediaserver_detail')
        && HarmonyMediaZoomStore.triggerActiveDismiss()
      ) {
        return true;
      }
      if (this.routeStack.length > 0) {
        this.popRoute();
        return true;
      }
      const homeTab = this.firstAllowedMainTab();
      if (this.selectedTab !== homeTab) {
        this.switchTab(homeTab, false);
        return true;
      }
    }
    return false;
  }

  private isWideLayout(): boolean {
    return HarmonyAdaptiveLayout.shouldUseSideNavRail(this.windowWidthVp, this.windowHeightVp, this.windowStatus);
  }

  private diagSectionFromRoute(route: string): string {
    if (route === 'diag_check') { return 'check'; }
    if (route === 'diag_logs') { return 'logs'; }
    if (route === 'diag_words') { return 'words'; }
    if (route === 'diag_recognize') { return 'recognize'; }
    if (route === 'diag_network') { return 'network'; }
    return 'schedulers';
  }

  @Builder
  preservedTabsBuilder() {
    Tabs({ index: this.activeMainTabIndex(), controller: this.tabsController }) {
      TabContent() {
        if (this.canUsePermissionCategory('discovery')) {
          HarmonyDiscoverPage({
            canBrowse: this.canUsePermissionCategory('library'),
            onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
            onOpenExplore: (src: string) => {
              this.exploreSource = src;
              this.pushRoute('explore');
            },
            onOpenLibrary: (libId: string, srv: string) => {
              this.activeLibraryId = libId;
              this.activeLibraryServer = srv;
              this.pushRoute('media_library');
            },
            onPlayMedia: (req: HarmonyPlaybackRequest) => this.playMedia(req),
            onNavScrollOffset: (y: number) => this.handleMainTabScrollOffset(y)
          })
        } else {
          this.permissionBlockedTabBuilder(this.permissionState.status === 'error'
            ? (this.permissionState.message ?? '当前用户权限读取失败，请稍后重试。')
            : '当前账号无探索与发现权限')
        }
      }

      TabContent() {
        if (this.canUsePermissionCategory('library')) {
          HarmonyLibraryHomePage({
            isSuperuser: this.isSuperuser,
            onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
            onOpenLibrary: (libId: string, srv: string) => {
              this.activeLibraryId = libId;
              this.activeLibraryServer = srv;
              this.pushRoute('media_library');
            },
            onOpenFavoritesAll: () => {
              this.exploreSource = 'favorites';
              this.pushRoute('explore');
            },
            onOpenSettings: () => this.pushRoute('settings'),
            onPlayMedia: (req: HarmonyPlaybackRequest) => this.playMedia(req),
            onNavScrollOffset: (y: number) => this.handleMainTabScrollOffset(y)
          })
        } else {
          this.permissionBlockedTabBuilder(this.permissionState.status === 'error'
            ? (this.permissionState.message ?? '当前用户权限读取失败，请稍后重试。')
            : '当前账号无媒体库权限')
        }
      }

      TabContent() {
        if (this.canUsePermissionCategory('subscribe')) {
          HarmonySubscriptionsPage({
            showBack: false,
            canAdmin: this.canUsePermissionCategory('admin'),
            canShare: harmonyPermissionAllows(this.permissionState, { category: 'subscribe', feature: 'subscribe.share' }),
            canCalendar: harmonyPermissionAllows(this.permissionState, { category: 'subscribe', feature: 'subscribe.calendar' }),
            initialMode: 'mine',
            onOpenCalendar: () => {
              this.pushRoute('calendar');
            },
            onOpenSquare: () => {
              this.pushRoute('subscribe_square');
            },
            onOpenHistory: (mtype: string) => {
              this.subscribeHistoryType = mtype;
              this.pushRoute('subscribe_history');
            },
            onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
            onPlayServerItem: (itemId: string, server: string, title: string) => {
              this.playServerItemById(itemId, server, title);
            },
            onPlayStorageFile: (storage: string, filePath: string, title: string) => {
              this.playStorageFileByPath(storage, filePath, title);
            },
            onNavScrollOffset: (y: number) => this.handleMainTabScrollOffset(y)
          })
        } else {
          this.permissionBlockedTabBuilder(this.permissionState.status === 'error'
            ? (this.permissionState.message ?? '当前用户权限读取失败，请稍后重试。')
            : '当前账号无订阅管理权限')
        }
      }

      TabContent() {
        HarmonyDashboardPage({
          presentationMode: 'mine',
          canLibrary: this.canUsePermissionCategory('library'),
          canManage: this.canUsePermissionCategory('manage'),
          canHistory: harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.history' }),
          canDownload: harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.downloading' }),
          canFiles: harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.files' }),
          canWorkflows: harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.workflows' }),
          canSearchResources: harmonyPermissionAllows(this.permissionState, { category: 'search', feature: 'search.resource' }),
          userName: this.userName,
          userAvatar: this.userAvatar,
          isSuperuser: this.isSuperuser,
          userLevel: this.userLevel,
          serverUrl: this.serverUrl,
          onOpenLibraryTab: () => this.switchTab('library', false),
          onOpenShortcutRoute: (routeId: string) => {
            if (routeId === 'resources') {
              this.resourceSearchKeyword = '';
              this.pushRoute('resources');
            } else if (routeId === 'playback_settings' || routeId === 'playbackSettings') {
              AppStorage.setOrCreate('mp_open_settings_sheet', 'playback');
              this.pushRoute('settings');
            } else if (routeId === 'appearance_settings' || routeId === 'appearance') {
              AppStorage.setOrCreate('mp_open_settings_sheet', 'appearance');
              this.pushRoute('settings');
            } else if (routeId === 'members_auth') {
              this.membersAuthInitialTab = 0;
              this.pushRoute('members_auth');
            } else if (routeId === 'authorizations') {
              this.membersAuthInitialTab = 1;
              this.pushRoute('members_auth');
            } else {
              this.pushRoute(routeId);
            }
          },
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
          onNavScrollOffset: (y: number) => this.handleMainTabScrollOffset(y)
        })
      }
    }
    .barHeight(0)
    .scrollable(false)
    .animationDuration(0)
    .width('100%')
    .height('100%')
  }

  /** 搜索仍在子路由栈中时复用同一页面实例，避免详情返回后丢失关键词和结果。 */
  private shouldKeepGlobalSearchMounted(): boolean {
    return this.routeStack.indexOf('search') >= 0;
  }

  /** 高频列表子页在详情页压栈期间继续保持挂载，返回时瞬间恢复滚动位置与已加载分页。 */
  private shouldKeepRetainedRouteMounted(route: string): boolean {
    return this.routeStack.indexOf(route) >= 0;
  }

  /** 判断当前活动子路由是否由覆盖栈保活层直接承接。 */
  private isRetainedSubRoute(route: string): boolean {
    return route === 'search' || route === 'media_library' || route === 'explore' ||
      route === 'calendar' || route === 'plugins';
  }

  /** 将搜索及高频列表子页留在覆盖层底部，详情可覆盖显示并在返回时恢复原页面状态。 */
  @Builder
  subRouteOverlayBuilder() {
    Stack() {
      if (this.shouldKeepGlobalSearchMounted()) {
        HarmonyGlobalSearchPage({
          canSearchResources: this.resourceSearchEnable && harmonyPermissionAllows(this.permissionState, { category: 'search', feature: 'search.resource' }),
          onBack: () => this.popRoute(),
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
          onOpenPerson: (person: MpCastMember) => {
            this.selectedPerson = person;
            this.pushRoute('person');
          },
          onPlayMedia: (req: HarmonyPlaybackRequest) => this.playMedia(req),
          onOpenResourceSearch: (kw: string) => {
            this.resourceSearchKeyword = kw;
            this.pushRoute('resources');
          }
        })
          .width('100%')
          .height('100%')
          .visibility(this.currentRoute() === 'search' ? Visibility.Visible : Visibility.Hidden)
      }

      if (this.shouldKeepRetainedRouteMounted('media_library')) {
        HarmonyMediaServerLibraryPage({
          initialLibraryId: this.activeLibraryId,
          initialServerName: this.activeLibraryServer,
          onIndexVisibilityChange: (visible: boolean) => { this.libraryIndexVisible = visible; },
          onBack: () => this.popRoute(),
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
          onOpenPerson: (person: MpCastMember) => {
            this.selectedPerson = person;
            this.pushRoute('person');
          }
        })
          .width('100%')
          .height('100%')
          .visibility(this.currentRoute() === 'media_library' ? Visibility.Visible : Visibility.Hidden)
      }

      if (this.shouldKeepRetainedRouteMounted('explore')) {
        HarmonyExplorePage({
          initialSource: this.exploreSource,
          onBack: () => this.popRoute(),
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
          onPlayMedia: (req: HarmonyPlaybackRequest) => this.playMedia(req)
        })
          .width('100%')
          .height('100%')
          .visibility(this.currentRoute() === 'explore' ? Visibility.Visible : Visibility.Hidden)
      }

      if (this.shouldKeepRetainedRouteMounted('calendar')) {
        HarmonySubscriptionsPage({
          showBack: true,
          initialTitle: '追剧日历',
          initialMode: 'calendar',
          initialHistoryType: this.subscribeHistoryType,
          onBack: () => this.popRoute(),
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
          onPlayServerItem: (itemId: string, server: string, title: string) => {
            this.playServerItemById(itemId, server, title);
          },
          onPlayStorageFile: (storage: string, filePath: string, title: string) => {
            this.playStorageFileByPath(storage, filePath, title);
          }
        })
          .width('100%')
          .height('100%')
          .visibility(this.currentRoute() === 'calendar' ? Visibility.Visible : Visibility.Hidden)
      }

      if (this.shouldKeepRetainedRouteMounted('plugins')) {
        HarmonyPluginsPage({
          serverUrl: this.serverUrl,
          userName: this.userName,
          userAvatar: this.userAvatar,
          isSuperuser: this.isSuperuser,
          onBack: () => this.popRoute()
        })
          .width('100%')
          .height('100%')
          .visibility(this.currentRoute() === 'plugins' ? Visibility.Visible : Visibility.Hidden)
      }

      if (this.currentRoute() !== 'search') {
        this.activeSubRouteBuilder()
      }
    }
      .width('100%')
      .height('100%')
      .backgroundColor(
        this.isRetainedSubRoute(this.currentRoute())
          ? HarmonyThemeColors.canvas(this.isDark, this.paletteId, this.pureBlack)
          : Color.Transparent
      )
  }

  /** 绘制当前活动的子页面，搜索及高频列表根页由覆盖栈单独保留。 */
  @Builder
  activeSubRouteBuilder() {
    if (!this.isRetainedSubRoute(this.currentRoute())) {
    Column() {
      if (this.currentRoute() === 'mediaserver_detail' && this.selectedMedia) {
        HarmonyMediaZoomOverlay({
          routeKey: this.currentZoomKey(),
          containerBgColor: HarmonyThemeColors.canvas(this.isDark, this.paletteId, this.pureBlack),
          onDismiss: () => this.popRoute()
        }) {
          HarmonyMediaServerDetailPage({
            canSubscribe: this.canUsePermissionCategory('subscribe'),
            canSearch: harmonyPermissionAllows(this.permissionState, { category: 'search', feature: 'search.resource' }),
            item: this.selectedMedia!,
            onBack: () => {
              if (!HarmonyMediaZoomStore.triggerActiveDismiss()) {
                this.popRoute();
              }
            },
            onPlayMedia: (req: HarmonyPlaybackRequest) => this.playMedia(req),
            onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
            onOpenPerson: (person: MpCastMember) => {
              this.selectedPerson = person;
              this.pushRoute('person');
            },
            onSearchResource: (kw: string) => {
              this.resourceSearchKeyword = kw;
              this.pushRoute('resources');
            }
          })
        }
      } else if (this.currentRoute() === 'detail' && this.selectedMedia) {
        HarmonyMediaZoomOverlay({
          routeKey: this.currentZoomKey(),
          containerBgColor: HarmonyThemeColors.canvas(this.isDark, this.paletteId, this.pureBlack),
          onDismiss: () => this.popRoute()
        }) {
          HarmonyMediaDetailPage({
            canBrowse: this.canUsePermissionCategory('library'),
            canSubscribe: this.canUsePermissionCategory('subscribe'),
            canSearch: harmonyPermissionAllows(this.permissionState, { category: 'search', feature: 'search.resource' }),
            item: this.selectedMedia!,
            onBack: () => {
              if (!HarmonyMediaZoomStore.triggerActiveDismiss()) {
                this.popRoute();
              }
            },
            onSearchResource: (kw: string) => {
              this.resourceSearchKeyword = kw;
              this.pushRoute('resources');
            },
            onOpenPerson: (person: MpCastMember) => {
              this.selectedPerson = person;
              this.pushRoute('person');
            },
            onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
            onOpenSeasonDetail: (series: MpMediaItem, season: MpSeasonInfo, seriesItemId: string, srv: string) => {
              this.selectedSeasonSeries = series;
              this.selectedSeasonInfo = season;
              this.selectedSeasonSeriesItemId = seriesItemId;
              this.selectedSeasonServer = srv;
              this.pushRoute('season_detail');
            },
            onPlayMedia: (req: HarmonyPlaybackRequest) => this.playMedia(req)
          })
        }
      } else if (this.currentRoute() === 'season_detail' && this.selectedSeasonSeries) {
        HarmonyMediaSeasonDetailPage({
            canBrowse: this.canUsePermissionCategory('library'),
            canSubscribe: this.canUsePermissionCategory('subscribe'),
            canSearch: harmonyPermissionAllows(this.permissionState, { category: 'search', feature: 'search.resource' }),
          seriesItem: this.selectedSeasonSeries,
          initialSeason: this.selectedSeasonInfo,
          initialSeriesItemId: this.selectedSeasonSeriesItemId,
          initialServer: this.selectedSeasonServer,
          onBack: () => this.popRoute(),
          onSearchResource: (kw: string) => {
            this.resourceSearchKeyword = kw;
            this.pushRoute('resources');
          },
          onPlayMedia: (req: HarmonyPlaybackRequest) => this.playMedia(req)
        })
      } else if (this.currentRoute() === 'person' && this.selectedPerson) {
        HarmonyPersonDetailPage({
          person: this.selectedPerson,
          onBack: () => this.popRoute(),
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it)
        })
      } else if (
        this.currentRoute() === 'subscribe_square' ||
        this.currentRoute() === 'subscribe_history'
      ) {
        HarmonySubscriptionsPage({
          showBack: true,
          initialTitle: this.currentRoute() === 'subscribe_square' ? '订阅广场' : '订阅历史',
          initialMode: this.currentRoute() === 'subscribe_square' ? 'square' : 'history',
          initialHistoryType: this.subscribeHistoryType,
          onBack: () => this.popRoute(),
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it),
          onPlayServerItem: (itemId: string, server: string, title: string) => {
            this.playServerItemById(itemId, server, title);
          },
          onPlayStorageFile: (storage: string, filePath: string, title: string) => {
            this.playStorageFileByPath(storage, filePath, title);
          }
        })
      } else if (this.currentRoute() === 'resources') {
        if (this.resourceSearchEnable) {
          HarmonyResourceSearchPage({
            initialKeyword: this.resourceSearchKeyword,
            onBack: () => this.popRoute()
          })
        }
      } else if (this.currentRoute() === 'downloads') {
        if (this.resourceSearchEnable) {
          HarmonyDownloadsPage({ onBack: () => this.popRoute() })
        }
      } else if (this.currentRoute() === 'files' || this.currentRoute() === 'history') {
        HarmonyLibraryPage({
          initialMode: this.currentRoute(),
          initialFileRequest: this.fileOpenRequest,
          onFileLocationChanged: (request: string, storage: string, path: string, directories: MpStorageFile[]) => {
            this.rememberFileLocation(request, storage, path, directories);
          },
          onBack: () => this.popRoute(),
          onOpenDeviceSmb: () => { this.showDeviceSmb = true; },
          onOpenBluRay: () => { this.showBluRay = true; },
          onPlayMedia: (req: HarmonyPlaybackRequest) => this.playMedia(req)
        })
      } else if (this.currentRoute() === 'workflows') {
        HarmonyWorkflowCanvasPage({ onBack: () => this.popRoute() })
      } else if (this.currentRoute() === 'sites') {
        if (this.resourceSearchEnable) {
          HarmonySitesPage({ onBack: () => this.popRoute() })
        }
      } else if (this.currentRoute() === 'system_monitor') {
        HarmonyDashboardPage({
          presentationMode: 'system_monitor',
          canLibrary: this.canUsePermissionCategory('library'),
          canManage: this.canUsePermissionCategory('manage'),
          canHistory: harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.history' }),
          canDownload: harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.downloading' }),
          canFiles: harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.files' }),
          canWorkflows: harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.workflows' }),
          canSearchResources: harmonyPermissionAllows(this.permissionState, { category: 'search', feature: 'search.resource' }),
          userName: this.userName,
          userAvatar: this.userAvatar,
          isSuperuser: this.isSuperuser,
          userLevel: this.userLevel,
          serverUrl: this.serverUrl,
          onBack: () => this.popRoute(),
          onOpenShortcutRoute: (routeId: string) => this.pushRoute(routeId),
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it)
        })
      } else if (this.currentRoute() === 'members_auth') {
        HarmonyMembersAndAuthPage({
          isSuperuser: this.isSuperuser,
          initialTab: this.membersAuthInitialTab,
          onBack: () => this.popRoute(),
          onOpenUserManagerSheet: () => {
            AppStorage.setOrCreate('mp_open_settings_sheet', 'users');
            this.pushRoute('users');
          }
        })
      } else if (this.currentRoute().startsWith('diag_') || this.currentRoute() === 'diagnostics') {
        HarmonyDiagnosticsPage({
          initialSection: this.diagSectionFromRoute(this.currentRoute()),
          onBack: () => this.popRoute(),
          onOpenMedia: (it: MpMediaItem) => this.openMediaSmart(it)
        })
      } else if (this.currentRoute() === 'agent' && this.appAgentEnabled) {
        HarmonyAgentChatPage({
          canOpenPetPicker: this.agentFloatingAvailable,
          onBack: () => this.popRoute(),
          onOpenPetPicker: () => {
            if (this.agentFloatingAvailable) {
              this.showAgentPetPicker = true;
            }
          }
        })
      } else {
        this.settingsPage(false)
      }
    }
      .width('100%')
      .height('100%')
      .backgroundColor(
        (this.currentRoute() === 'detail' || this.currentRoute() === 'mediaserver_detail')
          ? Color.Transparent
          : HarmonyThemeColors.canvas(this.isDark, this.paletteId, this.pureBlack)
      )
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      CinematicAmbientGradient()

      if (this.hydratingSession) {
        HarmonySkeletonHost({ loadingLabel: '正在恢复 MoviePilot 会话', fillHeight: true }) {
          Column({ space: 14 }) {
            Stack({ alignContent: Alignment.Center }) {
              Column()
                .width(68)
                .height(68)
                .borderRadius(20)
                .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '32' : '1E'))
                .border({
                  width: 1,
                  color: HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '66' : '40'),
                  radius: 20
                })
                .shadow({
                  radius: 20,
                  color: HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '44' : '22'),
                  offsetY: 6
                })
              SymbolGlyph($r('sys.symbol.TV_tv_fill'))
                .fontSize(30)
                .fontColor([this.accentHex])
            }

            Text('MoviePilot')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))

            Column({ space: 7 }) {
              HarmonySkeletonBlock({
                blockWidth: 136,
                blockHeight: 10,
                cornerRadius: 5,
                shimmerSweep: true
              })
              HarmonySkeletonBlock({
                blockWidth: 88,
                blockHeight: 8,
                cornerRadius: 4,
                tone: 'subtle'
              })
            }
            .alignItems(HorizontalAlign.Center)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }
      } else if (this.authStage === 'connect' || this.serverSwitchReturnStage === 'main') {
        HarmonyServerConnectionPage({
          savedServers: this.savedServers,
          currentServerUrl: this.serverUrl,
          canGoBack: this.serverSwitchReturnStage.length > 0,
          onBack: () => this.restoreFromServerSwitch(),
          onConnectSuccess: (url: string, selfSigned: boolean) => {
            const existing = this.savedServers.find((s: SavedServerEntry) => s.url === url);
            const entry: SavedServerEntry = {
              id: url,
              name: url.replace(/^https?:\/\//, '').split('/')[0],
              url: url,
              username: existing ? existing.username : '',
              lastUsedMs: Date.now(),
              allowSelfSigned: selfSigned
            };
            const nextList = [entry, ...this.savedServers.filter((s: SavedServerEntry) => s.url !== url)];
            this.savedServers = nextList;
            NativeHuksStore.shared().saveServersList(nextList).catch(() => {});
            this.commitConnectedServer(url, selfSigned);
          },
          onSelectSaved: (entry: SavedServerEntry) => {
            this.commitConnectedServer(entry.url, Boolean(entry.allowSelfSigned));
          },
          onDeleteSaved: (entry: SavedServerEntry) => {
            this.savedServers = this.savedServers.filter((s: SavedServerEntry) => s.url !== entry.url);
            NativeHuksStore.shared().removeSavedServer(entry.url).then(() => {
              HarmonyAppearanceStore.forgetLanguage(RustCoreBridge.normalizeServerAddress(entry.url));
              return NativeHuksStore.shared().saveAppearanceJson(HarmonyAppearanceStore.exportSnapshot());
            }).catch(() => {});
          }
        })
      } else if (this.authStage === 'login') {
        HarmonyLoginPage({
          serverUrl: this.serverUrl,
          onSwitchServer: () => {
            this.serverSwitchReturnStage = 'login';
            this.authStage = 'connect';
          },
          onLoginSuccess: (result: MpLoginResult) => {
            this.acceptCommittedLogin(result);
          }
        })
      } else {
        // 保持单一常驻 Row 宿主，确保折叠屏开合、旋转与分屏切换侧栏/底栏时不销毁 Tabs 与二级子路由状态。
        Row() {
          if (this.isWideLayout()) {
            HarmonySideNavRail({
              selectedTab: this.selectedTab,
              searchSelected: this.currentRoute() === 'search',
              userInitial: this.userName.substring(0, 1).toUpperCase(),
              userAvatar: this.safeNavAvatarUrl(),
              canDiscover: this.canUsePermissionCategory('discovery'),
              canLibrary: this.canUsePermissionCategory('library'),
              canSubscribe: this.canUsePermissionCategory('subscribe'),
              canSearch: this.canUseSearchEntry(),
              onTabClick: (tab: HarmonyMainTab) => this.switchTab(tab),
              onSearchClick: () => {
                if (this.currentRoute() !== 'search') {
                  this.pushRoute('search');
                }
              }
            })
              .transition(TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.START))
                .animation({ duration: 220, curve: Curve.EaseOut }))
          }

          Stack({ alignContent: Alignment.Bottom }) {
            this.preservedTabsBuilder()

            if (this.routeStack.length > 0) {
              this.subRouteOverlayBuilder()
            }

            if (this.shouldShowBottomNav()) {
              Column({ space: 8 }) {
                if (this.miniMusic && this.currentRoute() !== 'agent') {
                  FloatingMiniMusicBar({
                    request: this.miniMusic,
                    isPlaying: this.audioIsPlaying,
                    onTogglePlay: () => { HarmonyAudioSession.shared().togglePlayPause(); },
                    onExpand: () => { this.activePlayer = HarmonyAudioSession.shared().currentRequest() ?? this.miniMusic; },
                    onClose: () => {
                      HarmonyAudioSession.shared().stopAndRelease();
                      this.miniMusic = null;
                    }
                  })
                }
                HarmonyBottomNavBar({
                  selectedTab: this.selectedTab,
                  searchSelected: this.currentRoute() === 'search',
                  collapsed: this.bottomNavCollapsed && this.canCollapseBottomNav(),
                  userInitial: this.userName.substring(0, 1).toUpperCase(),
                  userAvatar: this.safeNavAvatarUrl(),
                  canDiscover: this.canUsePermissionCategory('discovery'),
                  canLibrary: this.canUsePermissionCategory('library'),
                  canSubscribe: this.canUsePermissionCategory('subscribe'),
                  canSearch: this.canUseSearchEntry(),
                  onTabClick: (tab: HarmonyMainTab) => this.switchTab(tab),
                  onExpandClick: () => this.resetBottomNavCollapse(true),
                  onSearchClick: () => {
                    if (this.currentRoute() !== 'search') {
                      this.pushRoute('search');
                    }
                  }
                })
              }
              .transition(
                TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.BOTTOM))
                  .animation({ duration: 240, curve: Curve.EaseOut })
              )
            } else if (this.miniMusic && this.currentRoute() !== 'agent') {
              FloatingMiniMusicBar({
                request: this.miniMusic,
                isPlaying: this.audioIsPlaying,
                onTogglePlay: () => { HarmonyAudioSession.shared().togglePlayPause(); },
                onExpand: () => { this.activePlayer = HarmonyAudioSession.shared().currentRequest() ?? this.miniMusic; },
                onClose: () => {
                  HarmonyAudioSession.shared().stopAndRelease();
                  this.miniMusic = null;
                }
              })
                .margin({ bottom: Math.max(12, this.safeBottomVp + (this.isWideLayout() ? 4 : 6)) })
            }
          }
          .layoutWeight(1)
          .height('100%')
          .padding({ left: this.isWideLayout() ? 0 : this.safeLeftVp, right: this.safeRightVp })
          .expandSafeArea(
            [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
            [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]
          )
        }
        .width('100%')
        .height('100%')
        .expandSafeArea(
          [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
          [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END]
        )
      }

      if (!this.hydratingSession && this.authStage !== 'main' && this.miniMusic && !this.activePlayer) {
        FloatingMiniMusicBar({
          request: this.miniMusic,
          isPlaying: this.audioIsPlaying,
          onTogglePlay: () => { HarmonyAudioSession.shared().togglePlayPause(); },
          onExpand: () => { this.activePlayer = HarmonyAudioSession.shared().currentRequest() ?? this.miniMusic; },
          onClose: () => {
            HarmonyAudioSession.shared().stopAndRelease();
            this.miniMusic = null;
          }
        })
          .margin({ bottom: Math.max(16, this.safeBottomVp + 8) })
      }

      if (!this.hydratingSession && this.authStage === 'main' && !this.activePlayer) {
        if (this.appAgentEnabled && this.agentFloatingAvailable && this.showAiMascot) {
          HarmonyAgentPetOverlayHost({
            serverUrl: this.serverUrl,
            authToken: MoviePilotRepository.shared().token,
            userName: this.userName,
            userAvatar: this.userAvatar,
            isSuperuser: this.isSuperuser,
            isVisible: !this.showAgentPetPicker &&
              !(this.currentRoute() === 'media_library' && this.libraryIndexVisible) &&
              this.currentRoute() !== 'workflows' &&
              this.currentRoute() !== 'plugins',
            panelOpen: this.currentRoute() === 'agent',
            dockVisible: this.shouldShowBottomNav() && !this.bottomNavCollapsed,
            isWideLayout: this.isWideLayout(),
            miniMusicVisible: this.miniMusic !== null,
            onOpenAgent: (_draft: string) => {
              if (this.appAgentEnabled && this.agentEnabled && this.currentRoute() !== 'agent') {
                this.pushRoute('agent');
              }
            },
            onCloseAgent: () => {
              if (this.currentRoute() === 'agent') {
                this.popRoute();
              }
            }
          })
        }

        HarmonyPluginFloatingCapsule({
          bottomClearanceVp: (this.shouldShowBottomNav() && !this.bottomNavCollapsed ? 94 : 24) + (this.miniMusic ? 68 : 0)
        })

        HarmonyGlobalVuePluginOverlay({
          serverUrl: this.serverUrl,
          authToken: MoviePilotRepository.shared().token,
          userName: this.userName,
          userAvatar: this.userAvatar,
          isSuperuser: this.isSuperuser,
          onFallbackToLegacy: (_pid: string, _surf: string) => {
            this.pushRoute('plugins');
          }
        })
      }
      if (this.authStage === 'main' && this.appAgentEnabled && this.agentFloatingAvailable) {
        Row().width(0).height(0).bindSheet($$this.showAgentPetPicker, this.agentPetPickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: [SheetSize.LARGE],
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          blurStyle: BlurStyle.COMPONENT_REGULAR,
          dragBar: true,
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))
      }

      if (this.activePlayer) {
        NativeMediaPlayerView({
          request: this.activePlayer,
          isLandscape: this.windowWidthVp > this.windowHeightVp,
          onClose: () => { this.activePlayer = null; },
          onMinimizeToMiniBar: () => {
            this.dismissAudioPlayerRespectingPreference();
          }
        })
      }
      Row().width(0).height(0).bindSheet($$this.showDeviceSmb, this.deviceSmbSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Row().width(0).height(0).bindSheet($$this.showBluRay, this.bluRaySheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      HarmonyPluginScannerOverlay()
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const nextW = Math.round(Number(newArea.width));
      const nextH = Math.round(Number(newArea.height));
      if (nextW > 0 && nextH > 0 && (Math.abs(nextW - this.windowWidthVp) >= 2 || Math.abs(nextH - this.windowHeightVp) >= 2)) {
        const nextBp = HarmonyAdaptiveLayout.resolveBreakpoint(nextW);
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP, nextW);
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP, nextH);
        AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_BREAKPOINT, nextBp);
        EntryAbility.refreshFormFactorState();
      }
    })
    .expandSafeArea(
      [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
      [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END]
    )
  }

  /** 设备共享入口对登录页和文件管理器复用同一系统弹层。 */
  private safeNavAvatarUrl(): string {
    const resolved = MoviePilotRepository.shared().resolveImageUrl(this.userAvatar);
    if (resolved.length === 0) {
      return '';
    }
    if (resolved.startsWith('data:') || resolved.startsWith('file:')) {
      return resolved;
    }
    return RustCoreBridge.serverAddressContains(this.serverUrl, resolved) ? resolved : '';
  }

  @Builder
  private agentPetPickerSheetBuilder() {
    HarmonyAgentPetPickerSheet({
      onClose: () => { this.showAgentPetPicker = false; }
    })
  }

  @Builder
  private deviceSmbSheetBuilder() {
    HarmonyDeviceSmbSheet({
      onCancel: () => { this.showDeviceSmb = false; },
      onPlay: (req: HarmonyPlaybackRequest) => { this.playMedia(req); }
    })
  }

  /** 从文件管理弹出原生光盘列表，播放交给现有播放器。 */
  @Builder
  private bluRaySheetBuilder() {
    HarmonyBluRaySheet({
      onCancel: () => { this.showBluRay = false; },
      onPlay: (req: HarmonyPlaybackRequest) => { this.playMedia(req); }
    })
  }
}
