import { promptAction } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { HarmonySubscribeEditorSheet } from './HarmonySubscribeEditorSheet';
import { HarmonySubscribeCalendar } from './HarmonySubscribeCalendar';
import { SubscribeAirTimeLine } from './SubscribeAirTimeLine';
import { SubscribeCardBackdropSpec, SubscribePosterTone } from './SubscribePosterTone';
import {
  RustCoreBridge,
  MoviePilotRepository,
  MpMediaItem,
  MpPopularSubscription,
  MpPopularSubscriptionFilters,
  MpSubscribeItem,
  MpSubscribeTypeCounts,
  MpSubscribeShareItem,
  MpSubscribeDownloadFile,
  MpSubscribeLibraryFile,
  MpSubscribeEpisodeFiles,
  MpSubscribeFilesInfo,
  MpStorageConfig,
  findStorage,
  MpRemoteImage,
  SubscribeSortOption,
  availableSubscribeSortOptions,
  normalizeSubscribeSortMode,
  subscribeServerSortBy,
  subscribeServerSortOrder,
  subscribeOrderConfigKey,
  mergeSubscribeOrderIds
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  PetCardEdge,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  NativeBackHeader,
  HarmonyPageHeader,
  HarmonyPillTabBar,
  HarmonySegmentedSwitch,
  HarmonySheetHeader,
  HarmonyEntityLogo,
  HarmonyFormSearchBar,
  HarmonyThemeColors,
  HarmonyAppearanceStore,
  HarmonyAdaptiveLayout,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyPosterGridSkeleton,
  HarmonyPosterRowCardGridSkeleton,
  HarmonySubscribeFilesSheetSkeleton,
  harmonyText,
  mpPrimaryText,
  mpSecondaryText,
  mpMutedText,
  mpOnAccentText,
  HarmonyDynamicLight,
  HarmonyBottomNavScrollBridge
} from '@moviepilot/design_system';

/** 从社区分享规则 JSON 中提炼最多 3 个可读规则徽章。 */
function extractShareRuleBadges(sh: MpSubscribeShareItem): string[] {
  const badges: string[] = [];
  if (!sh.rawJson || sh.rawJson.length < 2) { return badges; }
  try {
    const rec = JSON.parse(sh.rawJson) as Record<string, Object>;
    const pushUnique = (label: string): void => {
      const clean = label.trim();
      if (clean.length > 0 && badges.length < 3 && badges.indexOf(clean) < 0) {
        badges.push(clean);
      }
    };
    const rawRes = rec['resolution'] !== undefined && rec['resolution'] !== null ? String(rec['resolution']).trim() : '';
    if (rawRes.length > 0) {
      const lowRes = rawRes.toLowerCase();
      if (lowRes.includes('2160') || lowRes.includes('4k')) { pushUnique('4K'); }
      else if (lowRes.includes('1080')) { pushUnique('1080p'); }
      else if (lowRes.includes('720')) { pushUnique('720p'); }
      else { pushUnique(rawRes.length > 10 ? rawRes.substring(0, 10) : rawRes); }
    }
    const rawQual = rec['quality'] !== undefined && rec['quality'] !== null ? String(rec['quality']).trim() : '';
    if (rawQual.length > 0) {
      const lowQ = rawQual.toLowerCase();
      if (lowQ.includes('remux')) { pushUnique('Remux'); }
      else if (lowQ.includes('blu') && lowQ.includes('hevc')) { pushUnique('蓝光原盘'); }
      else if (lowQ.includes('blu')) { pushUnique('BluRay'); }
      else if (lowQ.includes('web')) { pushUnique('WEB-DL'); }
      else if (lowQ.includes('265') || lowQ.includes('hevc')) { pushUnique('H265'); }
      else if (lowQ.includes('264') || lowQ.includes('avc')) { pushUnique('H264'); }
      else { pushUnique(rawQual.length > 10 ? rawQual.substring(0, 10) : rawQual); }
    }
    const rawEffect = rec['effect'] !== undefined && rec['effect'] !== null ? String(rec['effect']).trim() : '';
    if (rawEffect.length > 0) {
      const lowE = rawEffect.toLowerCase();
      if (lowE.includes('vision') || lowE.includes('dovi')) { pushUnique('杜比视界'); }
      else if (lowE.includes('atmos')) { pushUnique('全景声'); }
      else if (lowE.includes('hdr')) { pushUnique('HDR'); }
      else if (lowE.includes('sdr')) { pushUnique('SDR'); }
      else { pushUnique(rawEffect.length > 10 ? rawEffect.substring(0, 10) : rawEffect); }
    }
    const bestVer = rec['best_version'];
    if (bestVer === true || bestVer === 1 || String(bestVer) === '1') {
      pushUnique('洗版');
    }
    const rawInclude = rec['include'] !== undefined && rec['include'] !== null ? String(rec['include']).trim() : '';
    if (rawInclude.length > 0) {
      const compactInc = rawInclude.length > 10 ? `${rawInclude.substring(0, 10)}…` : rawInclude;
      pushUnique(`含:${compactInc}`);
    }
    const rawSeason = rec['season'];
    if (rawSeason !== undefined && rawSeason !== null && sh.type === '电视剧') {
      const sNum = Number(rawSeason);
      if (Number.isFinite(sNum) && sNum >= 0) {
        pushUnique(`S${String(Math.trunc(sNum)).padStart(2, '0')}`);
      }
    }
  } catch {
    // ignore malformed share json
  }
  return badges;
}

/** 从路径中提取文件分辨率标签。 */
function inferPathResolutionTag(rawText: string): string {
  const s = (rawText ?? '').toLowerCase();
  if (!s) { return ''; }
  if (s.includes('2160p')) { return '2160P'; }
  if (s.includes('4k') || s.includes('uhd')) { return '4K'; }
  if (s.includes('1080p') || s.includes('fhd')) { return '1080P'; }
  if (s.includes('720p')) { return '720P'; }
  return '';
}

/** 热门榜单原生菜单使用后端筛选值与可读标题。 */
interface PopularSubscriptionOption {
  value: string;
  label: string;
}

const POPULAR_SORTS: PopularSubscriptionOption[] = [
  { value: 'count', label: '热度' }, { value: 'time', label: '最新' }, { value: 'rating', label: '评分' }
];

const POPULAR_MOVIE_GENRES: PopularSubscriptionOption[] = [
  { value: '0', label: '全部类型' }, { value: '28', label: '动作' }, { value: '12', label: '冒险' },
  { value: '16', label: '动画' }, { value: '35', label: '喜剧' }, { value: '80', label: '犯罪' },
  { value: '99', label: '纪录' }, { value: '18', label: '剧情' }, { value: '10751', label: '家庭' },
  { value: '14', label: '奇幻' }, { value: '36', label: '历史' }, { value: '27', label: '恐怖' },
  { value: '10402', label: '音乐' }, { value: '9648', label: '悬疑' }, { value: '10749', label: '爱情' },
  { value: '878', label: '科幻' }, { value: '10770', label: '电视电影' }, { value: '53', label: '惊悚' },
  { value: '10752', label: '战争' }, { value: '37', label: '西部' }
];

const POPULAR_TV_GENRES: PopularSubscriptionOption[] = [
  { value: '0', label: '全部类型' }, { value: '10759', label: '动作冒险' }, { value: '16', label: '动画' },
  { value: '35', label: '喜剧' }, { value: '80', label: '犯罪' }, { value: '99', label: '纪录' },
  { value: '18', label: '剧情' }, { value: '10751', label: '家庭' }, { value: '10762', label: '儿童' },
  { value: '9648', label: '悬疑' }, { value: '10763', label: '新闻' }, { value: '10764', label: '真人秀' },
  { value: '10765', label: '科幻奇幻' }, { value: '10766', label: '肥皂剧' }, { value: '10767', label: '脱口秀' },
  { value: '10768', label: '战争政治' }, { value: '37', label: '西部' }
];

const POPULAR_RATINGS: PopularSubscriptionOption[] = [
  { value: '0', label: '不限评分' }, { value: '1', label: '评分 ≥ 1' }, { value: '2', label: '评分 ≥ 2' },
  { value: '3', label: '评分 ≥ 3' }, { value: '4', label: '评分 ≥ 4' }, { value: '5', label: '评分 ≥ 5' },
  { value: '6', label: '评分 ≥ 6' }, { value: '7', label: '评分 ≥ 7' }, { value: '8', label: '评分 ≥ 8' },
  { value: '9', label: '评分 ≥ 9' }, { value: '10', label: '评分 ≥ 10' }
];

/** 电影和剧集的首个热门榜单都按热度排序并允许全部类型及评分。 */
function defaultPopularFilters(): MpPopularSubscriptionFilters {
  return { sort: 'count', genreId: 0, minRating: 0 };
}

/**
 * 鸿蒙「订阅」中心：
 * - 一级页采用统一大胶囊切换「我的订阅 / 订阅广场 / 追剧日历」，支持二级独立模式直达「追剧日历」或「订阅广场」；
 * - 追剧日历按可见周读取排期，可选择日期并直达媒体详情；
 * - 订阅广场支持点击热门海报或分享卡片查看详情，以及「复用订阅」（`POST /api/v1/subscribe/fork`）；
 * - 订阅编辑器全量搭载品牌图标（下载器与真实站点图标）并无损提交。
 */
@Component
export struct HarmonySubscriptionsPage {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageProp('mp_subscriptions_refresh_rev') @Watch('onSubscriptionsRefreshRevChanged') subscriptionsRefreshRev: number = 0;
  @StorageProp('mp_tab_scroll_top_nonce') @Watch('onTabScrollTopNonceChanged') tabScrollTopNonce: number = 0;
  @StorageProp(MoviePilotRepository.KEY_DASHBOARD_SESSION) @Watch('onPopularSessionChanged') popularSession: number = -1;
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  @Prop canCalendar: boolean = false;
  @Prop canShare: boolean = false;
  @Prop @Watch('onRulePermissionChanged') canAdmin: boolean = false;
  @Prop showBack: boolean = false;
  @Prop initialTitle: string = '订阅';
  @Prop initialMode: string = 'mine'; // 'mine' | 'square' | 'calendar' | 'history'
  @Prop initialHistoryType: string = '电影';
  @State private mainTabIndex: number = 0;
  @State private squareModeIndex: number = 0; // 0: 热门电影, 1: 热门剧集, 2: 社区分享
  @State private filter: string = '全部';
  @State private subscriptionQuery: string = '';
  @State private committedQuery: string = '';
  @State private statusFilter: string = 'all'; // 'all' | 'enabled' | 'paused' | 'best_version'
  @State private sortMode: string = 'date';
  @State private loading: boolean = true;
  @State private subPage: number = 1;
  @State private subHasMore: boolean = false;
  @State private subLoadingMore: boolean = false;
  @State private subLoadFailed: boolean = false;
  @State private subTotal: number = 0;
  @State private subTypeCounts: MpSubscribeTypeCounts = { all: 0, movie: 0, tv: 0, music: 0 };
  @State private isSortMode: boolean = false;
  @State private isSavingOrder: boolean = false;
  @State private isBatchMode: boolean = false;
  @State private selectedIds: number[] = [];
  @State private isBatchMutating: boolean = false;
  private customOrderIds: number[] = [];
  private subGeneration: number = 0;
  private searchDebounceTimer: number = -1;
  private static readonly SUBSCRIBE_PAGE_SIZE: number = 20;
  @State private popularItems: MpPopularSubscription[] = [];
  @State private popularMovieFilters: MpPopularSubscriptionFilters = defaultPopularFilters();
  @State private popularTvFilters: MpPopularSubscriptionFilters = defaultPopularFilters();
  @State private loadingPopular: boolean = false;
  @State private loadingMorePopular: boolean = false;
  @State private refreshingPopular: boolean = false;
  @State private popularHasMore: boolean = false;
  @State private failedPopularPage: number = 0;
  @State private nextPopularPage: number = 2;
  private repeatedPopularPages: Set<string> = new Set<string>();
  private popularGeneration: number = 0;
  private mineGridScroller: Scroller = new Scroller();
  private popularGridScroller: Scroller = new Scroller();
  @State private loadingShares: boolean = false;
  @State private loadingMoreShares: boolean = false;
  @State private sharesHaveMore: boolean = false;
  @State private failedSharePage: number = 0;
  @State private shareDraft: string = '';
  private shareLookup: string = '';
  @State private nextSharePage: number = 2;
  private repeatedSharePages: Set<string> = new Set<string>();
  private shareGridScroller: Scroller = new Scroller();
  private shareGeneration: number = 0;
  private shareAuth: number = -1;
  private sharesReady: boolean = false;
  private static readonly SHARE_PAGE_SIZE: number = 30;
  @State private calendarRefreshRevision: number = 0;
  @State private items: MpSubscribeItem[] = [];
  @State private shares: MpSubscribeShareItem[] = [];
  @State private forkingShareId: number = -1;
  @State private feedbackMsg: string = '';
  @State private refreshing: boolean = false;
  @State private refreshingFiles: boolean = false;
  @State private refreshingHistory: boolean = false;
  @State private refreshingShares: boolean = false;
  @State private airRefreshToken: number = 0;

  // 订阅历史状态（对齐 Web SubscribeHistoryDialog）
  @State private historyTypeIndex: number = 0; // 0: 电影, 1: 电视剧, 2: 音乐
  @State private historyItems: MpSubscribeItem[] = [];
  @State private historyPage: number = 1;
  @State private historyHasMore: boolean = false;
  @State private loadingHistory: boolean = false;
  @State private loadingMoreHistory: boolean = false;
  @State private historyLoadFailed: boolean = false;
  @State private historyGeneration: number = 0;
  @State private reSubscribingId: number = -1;
  @State private confirmDeleteHistorySub: MpSubscribeItem | null = null;
  @State private showHistoryDeleteConfirm: boolean = false;

  // 订阅页仅负责加载与转场，草稿、选项和保存统一交给共用编辑器。
  @State private showEditor: boolean = false;
  @State private editingSub: MpSubscribeItem | null = null;
  @State private editingDefault: boolean = false;
  @State private editorDirty: boolean = false;
  private editorRequest: number = 0;
  private pendingFiles: MpSubscribeItem | null = null;

  // 删除确认弹窗
  @State private confirmDeleteSub: MpSubscribeItem | null = null;
  @State private showDeleteConfirm: boolean = false;

  // 社区分享复用确认弹窗
  @State private pendingForkShare: MpSubscribeShareItem | null = null;
  @State private showForkConfirm: boolean = false;

  // 订阅文件详情弹窗（GET /api/v1/subscribe/files/{subscribe_id}）
  @State private showFilesSheet: boolean = false;
  @State private filesTargetSub: MpSubscribeItem | null = null;
  @State private filesInfo: MpSubscribeFilesInfo | null = null;
  @State private loadingFiles: boolean = false;
  @State private filesModeIdx: number = 0; // 0: 下载文件, 1: 媒体库文件
  @State private filesStatusFilter: string = '全部'; // '全部' | '已入库' | '已下载' | '待入库'
  @State private searchingSubId: number = -1;
  @State private fileStorages: MpStorageConfig[] = [];
  private filesGeneration: number = 0;

  onBack: () => void = () => {};
  onOpenCalendar: () => void = () => {};
  onOpenSquare: () => void = () => {};
  onOpenHistory: (mtype: string) => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onPlayServerItem: (itemId: string, server: string, title: string) => void = () => {};
  onPlayStorageFile: (storage: string, filePath: string, title: string) => void = () => {};
  onNavScrollOffset: (offsetY: number) => void = () => {};

  /** 页面销毁后拒绝迟到的规则、文件转场与推荐结果。 */
  aboutToDisappear(): void {
    this.editorRequest += 1;
    this.subGeneration += 1;
    if (this.searchDebounceTimer !== -1 && typeof clearTimeout === 'function') {
      clearTimeout(this.searchDebounceTimer);
      this.searchDebounceTimer = -1;
    }
    this.pendingFiles = null;
    this.invalidatePopularPage();
    this.shareGeneration += 1;
    this.loadingShares = false;
    this.loadingMoreShares = false;
  }

  /** 按路由初始化列表或独立的订阅子页面。 */
  aboutToAppear(): void {
    if (this.initialMode === 'square') {
      this.mainTabIndex = 1;
      this.loadSquareIfNeeded();
      return;
    }
    if (this.initialMode === 'calendar') {
      return;
    }
    if (this.initialMode === 'history') {
      if (this.initialHistoryType === '电视剧') {
        this.historyTypeIndex = 1;
      } else if (this.musicEnabled && this.initialHistoryType === '音乐') {
        this.historyTypeIndex = 2;
      } else {
        this.historyTypeIndex = 0;
      }
      this.reloadHistoryFirstPage();
      return;
    }
    this.loadSubscriptions();
  }

  /** 音乐关闭后清理分类、历史与正在编辑的音乐弹层。 */
  private onMusicPolicyChanged(): void {
    if (!this.musicEnabled) {
      this.editorRequest += 1;
      if (this.editingSub?.type === '音乐') { this.showEditor = false; }
      if (this.filter === '音乐') { this.filter = '全部'; }
      if (this.historyTypeIndex === 2) { this.historyTypeIndex = 0; this.reloadHistoryFirstPage(); }
      this.historyItems = this.historyItems.filter((item: MpSubscribeItem) => MoviePilotRepository.allowsMediaType(item.type));
    }
  }

  /** 重复点击底部当前根 Tab 时滚回订阅列表顶部。 */
  private onTabScrollTopNonceChanged(): void {
    if (this.showBack) { return; }
    const target = AppStorage.get<string>('mp_tab_scroll_top_target') ?? '';
    if (target === 'subscribe') {
      try {
        this.mineGridScroller.scrollToIndex(0, true);
      } catch {
        // ignore scroller errors when inactive
      }
    }
  }

  /** 订阅发生变更时刷新当前订阅列表或日历周。 */
  private onSubscriptionsRefreshRevChanged(): void {
    if (this.initialMode === 'calendar' || this.mainTabIndex === 2) {
      this.calendarRefreshRevision += 1;
    } else if (this.initialMode === 'mine') {
      this.loadSubscriptions();
    }
  }

  private currentHistoryMediaType(): string {
    if (this.historyTypeIndex === 1) { return '电视剧'; }
    if (this.historyTypeIndex === 2) { return '音乐'; }
    return '电影';
  }

  private async reloadHistoryFirstPage(): Promise<void> {
    this.historyGeneration += 1;
    const gen = this.historyGeneration;
    const mtype = this.currentHistoryMediaType();
    this.loadingHistory = true;
    this.loadingMoreHistory = false;
    this.historyLoadFailed = false;
    this.historyPage = 1;
    try {
      const loaded = await MoviePilotRepository.shared().fetchSubscribeHistory(mtype, 1, 30);
      if (gen !== this.historyGeneration) { return; }
      this.historyItems = loaded;
      this.historyPage = 2;
      this.historyHasMore = loaded.length >= 30;
    } catch {
      if (gen !== this.historyGeneration) { return; }
      this.historyItems = [];
      this.historyHasMore = false;
      this.historyLoadFailed = true;
    }
    if (gen === this.historyGeneration) {
      this.loadingHistory = false;
    }
  }

  private async loadMoreHistoryIfNeeded(): Promise<void> {
    if (!this.historyHasMore || this.loadingHistory || this.loadingMoreHistory) {
      return;
    }
    const gen = this.historyGeneration;
    const mtype = this.currentHistoryMediaType();
    const targetPage = this.historyPage;
    this.loadingMoreHistory = true;
    try {
      const pageItems = await MoviePilotRepository.shared().fetchSubscribeHistory(mtype, targetPage, 30);
      if (gen !== this.historyGeneration) { return; }
      if (pageItems.length === 0) {
        this.historyHasMore = false;
      } else {
        const merged: MpSubscribeItem[] = [];
        const seenIds: number[] = [];
        for (let i = 0; i < this.historyItems.length; i++) {
          merged.push(this.historyItems[i]);
          seenIds.push(this.historyItems[i].id);
        }
        let added = 0;
        for (let j = 0; j < pageItems.length; j++) {
          if (seenIds.indexOf(pageItems[j].id) < 0) {
            merged.push(pageItems[j]);
            seenIds.push(pageItems[j].id);
            added += 1;
          }
        }
        this.historyItems = merged;
        this.historyPage = targetPage + 1;
        this.historyHasMore = pageItems.length >= 30 && added > 0;
      }
    } catch {
      // 保留已有分页记录，继续上滑或点击刷新可重试
    }
    if (gen === this.historyGeneration) {
      this.loadingMoreHistory = false;
    }
  }

  private async handleReSubscribeHistory(sub: MpSubscribeItem): Promise<void> {
    if (this.reSubscribingId !== -1) { return; }
    this.reSubscribingId = sub.id;
    const res = await MoviePilotRepository.shared().reSubscribeFromHistory(sub, this.currentHistoryMediaType());
    this.reSubscribingId = -1;
    this.feedbackMsg = res.message;
    if (res.ok) {
      const nextRev = (AppStorage.get<number>('mp_subscriptions_refresh_rev') ?? 0) + 1;
      AppStorage.setOrCreate('mp_subscriptions_refresh_rev', nextRev);
    }
  }

  private async confirmDeleteHistoryAction(): Promise<void> {
    const target = this.confirmDeleteHistorySub;
    this.showHistoryDeleteConfirm = false;
    this.confirmDeleteHistorySub = null;
    if (!target) { return; }
    const ok = await MoviePilotRepository.shared().deleteSubscribeHistory(target.id);
    if (ok) {
      this.historyItems = this.historyItems.filter((it: MpSubscribeItem) => it.id !== target.id);
      this.historyGeneration += 1;
      this.historyPage = Math.floor(this.historyItems.length / 30) + 1;
      this.feedbackMsg = `已删除「${target.name}」的订阅历史记录`;
    } else {
      this.feedbackMsg = '删除订阅历史失败，请稍后重试';
    }
  }

  /** 服务端分页加载第一页订阅，支持类型、状态、关键字与排序。 */
  private async loadSubscriptions(forceRefresh: boolean = false): Promise<void> {
    const gen = ++this.subGeneration;
    this.loading = true;
    this.subLoadingMore = false;
    this.subLoadFailed = false;
    this.subPage = 1;
    const mode = this.effectiveSortMode();
    try {
      const result = await MoviePilotRepository.shared().fetchSubscriptionsPage(
        1,
        HarmonySubscriptionsPage.SUBSCRIBE_PAGE_SIZE,
        this.filter === '全部' ? '' : this.filter,
        this.statusFilter,
        this.committedQuery,
        subscribeServerSortBy(mode),
        subscribeServerSortOrder(mode),
        forceRefresh
      );
      if (gen !== this.subGeneration) { return; }
      this.items = result.items;
      this.subTotal = result.total;
      this.subTypeCounts = result.typeCounts;
      this.subHasMore = result.hasMore;
      this.subPage = 2;
      this.pruneSelectedIdsToVisible();
    } catch {
      if (gen !== this.subGeneration) { return; }
      this.items = [];
      this.selectedIds = [];
      this.subTotal = 0;
      this.subHasMore = false;
      this.subLoadFailed = true;
    } finally {
      if (gen === this.subGeneration) {
        this.loading = false;
      }
    }
  }

  /** 触底或未满屏时串行加载下一页订阅并按 ID 去重追加。 */
  private async loadMoreSubscriptions(retry: boolean = false): Promise<void> {
    if (this.loading || this.subLoadingMore || !this.subHasMore || (this.subLoadFailed && !retry)) {
      return;
    }
    const gen = this.subGeneration;
    const targetPage = this.subPage;
    const mode = this.effectiveSortMode();
    this.subLoadingMore = true;
    this.subLoadFailed = false;
    try {
      const result = await MoviePilotRepository.shared().fetchSubscriptionsPage(
        targetPage,
        HarmonySubscriptionsPage.SUBSCRIBE_PAGE_SIZE,
        this.filter === '全部' ? '' : this.filter,
        this.statusFilter,
        this.committedQuery,
        subscribeServerSortBy(mode),
        subscribeServerSortOrder(mode),
        false
      );
      if (gen !== this.subGeneration) { return; }
      const merged: MpSubscribeItem[] = this.items.slice();
      const seen = new Set<number>(merged.map((it: MpSubscribeItem): number => it.id));
      for (let i = 0; i < result.items.length; i++) {
        const it = result.items[i];
        if (!seen.has(it.id)) {
          merged.push(it);
          seen.add(it.id);
        }
      }
      this.items = merged;
      this.subTotal = result.total;
      this.subTypeCounts = result.typeCounts;
      this.subHasMore = result.hasMore && result.items.length > 0;
      this.subPage = targetPage + 1;
    } catch {
      if (gen === this.subGeneration) {
        this.subLoadFailed = true;
      }
    } finally {
      if (gen === this.subGeneration) {
        this.subLoadingMore = false;
      }
    }
  }

  /** 关键字输入防抖后交由服务端全量检索。 */
  private onSubscriptionQueryChanged(value: string): void {
    this.subscriptionQuery = value;
    clearTimeout(this.searchDebounceTimer);
    this.searchDebounceTimer = setTimeout(() => {
      const next = this.subscriptionQuery.trim();
      if (next !== this.committedQuery) {
        this.committedQuery = next;
        this.selectedIds = [];
        if (next.length > 0 && this.isSortMode) { this.isSortMode = false; }
        this.loadSubscriptions();
      }
    }, 250);
  }

  /** 手动下拉刷新同时使排期失效，可见卡片重新懒加载。 */
  private async refreshSubscriptions(): Promise<void> {
    MoviePilotRepository.shared().invalidateSubscribeAirSchedules();
    this.airRefreshToken++;
    try { await this.loadSubscriptions(true); } finally { this.refreshing = false; }
  }

  /** 当前是否允许开启订阅自定义排序模式（仅单一类型且无搜索/状态过滤时）。 */
  private canEnterSortMode(): boolean {
    return subscribeOrderConfigKey(this.filter) !== null &&
      this.committedQuery.length === 0 &&
      this.statusFilter === 'all' &&
      !this.isBatchMode;
  }

  /** 切换排序模式；进入时读取历史排序并按自定义顺序重拉分页。 */
  private async toggleSortMode(): Promise<void> {
    if (this.isSortMode) {
      this.isSortMode = false;
      return;
    }
    const configKey = subscribeOrderConfigKey(this.filter);
    if (!configKey) {
      this.showShortToast('请先切换到电影、电视剧或音乐分类再进行排序');
      return;
    }
    this.isBatchMode = false;
    this.selectedIds = [];
    this.isSortMode = true;
    this.sortMode = 'custom';
    this.customOrderIds = await MoviePilotRepository.shared().fetchUserConfigOrder(configKey);
    await this.loadSubscriptions(true);
  }

  /** 将已加载列表中的指定订阅前移或后移一位，并与未加载页历史顺序合并写回服务端。 */
  private async moveSubscriptionInSortMode(index: number, delta: number): Promise<void> {
    if (this.isSavingOrder) { return; }
    const targetIndex = index + delta;
    if (index < 0 || index >= this.items.length || targetIndex < 0 || targetIndex >= this.items.length) {
      return;
    }
    const configKey = subscribeOrderConfigKey(this.filter);
    if (!configKey) { return; }
    const previous = this.items.slice();
    const reordered = this.items.slice();
    const moved = reordered.splice(index, 1)[0];
    reordered.splice(targetIndex, 0, moved);
    this.items = reordered;
    const mergedOrder = mergeSubscribeOrderIds(
      reordered.map((it: MpSubscribeItem): number => it.id),
      this.customOrderIds
    );
    this.isSavingOrder = true;
    try {
      const ok = await MoviePilotRepository.shared().saveUserConfigOrder(configKey, mergedOrder);
      if (ok) {
        this.customOrderIds = mergedOrder;
      } else {
        this.items = previous;
        this.showShortToast('保存订阅排序失败，已还原');
      }
    } catch {
      this.items = previous;
      this.showShortToast('保存订阅排序失败，已还原');
    } finally {
      this.isSavingOrder = false;
    }
  }

  /** 切换多选模式，跨翻页保留已勾选集合。 */
  private toggleBatchMode(): void {
    if (this.isBatchMode) {
      this.isBatchMode = false;
      this.selectedIds = [];
      return;
    }
    this.isSortMode = false;
    this.isBatchMode = true;
    this.selectedIds = [];
  }

  /** 将多选集合裁剪到当前可见列表内，确保筛除或隐藏项绝不会被误批量操作。 */
  private pruneSelectedIdsToVisible(): void {
    if (this.selectedIds.length === 0) { return; }
    const visibleSet = new Set<number>(this.items.map((it: MpSubscribeItem): number => it.id));
    const filtered = this.selectedIds.filter((id: number) => visibleSet.has(id));
    if (filtered.length !== this.selectedIds.length) {
      this.selectedIds = filtered;
    }
  }

  private isSubSelected(id: number): boolean {
    return this.selectedIds.indexOf(id) >= 0;
  }

  private toggleSelectSub(id: number): void {
    if (this.isSubSelected(id)) {
      this.selectedIds = this.selectedIds.filter((x: number) => x !== id);
    } else {
      this.selectedIds = this.selectedIds.concat([id]);
    }
  }

  private toggleSelectAllLoaded(): void {
    const loadedIds = this.items.map((it: MpSubscribeItem): number => it.id);
    const allSelected = loadedIds.length > 0 && loadedIds.every((id: number) => this.isSubSelected(id));
    if (allSelected) {
      this.selectedIds = [];
    } else {
      this.selectedIds = loadedIds.slice();
    }
  }

  /** 批量更新勾选订阅的运行状态（R 启用 / S 暂停），仅对当前可见已选项生效。 */
  private async batchUpdateSelectedState(state: string): Promise<void> {
    this.pruneSelectedIdsToVisible();
    if (this.isBatchMutating || this.selectedIds.length === 0) { return; }
    this.isBatchMutating = true;
    const ids = this.selectedIds.slice();
    let success = 0;
    try {
      const repo = MoviePilotRepository.shared();
      for (let i = 0; i < ids.length; i++) {
        if (await repo.updateSubscribeStatus(ids[i], state)) { success += 1; }
      }
      this.showShortToast(state === 'R' ? `已启用 ${success}/${ids.length} 项订阅` : `已暂停 ${success}/${ids.length} 项订阅`);
      this.selectedIds = [];
      await this.loadSubscriptions(true);
    } finally {
      this.isBatchMutating = false;
    }
  }

  /** 弹出系统原生二次确认框后批量取消当前可见已选订阅。 */
  private confirmBatchDeleteSelected(): void {
    this.pruneSelectedIdsToVisible();
    if (this.isBatchMutating || this.selectedIds.length === 0) { return; }
    const count = this.selectedIds.length;
    this.getUIContext().showAlertDialog({
      title: `批量取消订阅（${count}）`,
      message: `确认取消选中的 ${count} 项订阅吗？已下载到媒体库的文件不会受影响。`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: () => {
          this.performBatchDeleteSelected();
        }
      }
    });
  }

  private async performBatchDeleteSelected(): Promise<void> {
    this.pruneSelectedIdsToVisible();
    if (this.isBatchMutating || this.selectedIds.length === 0) { return; }
    this.isBatchMutating = true;
    const ids = this.selectedIds.slice();
    let success = 0;
    try {
      const repo = MoviePilotRepository.shared();
      for (let i = 0; i < ids.length; i++) {
        if (await repo.deleteSubscribe(ids[i])) { success += 1; }
      }
      this.showShortToast(`已取消 ${success}/${ids.length} 项订阅`);
      this.selectedIds = [];
      this.isBatchMode = false;
      await this.loadSubscriptions(true);
    } finally {
      this.isBatchMutating = false;
    }
  }

  /** 使用系统原生弹窗确认取消单条订阅。 */
  private confirmDeleteSubscription(sub: MpSubscribeItem): void {
    this.getUIContext().showAlertDialog({
      title: '确认取消订阅',
      message: `确定要取消订阅「${sub.name}」吗？此操作无法撤销。`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '保留订阅',
        action: () => {}
      },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: async () => {
          const ok = await MoviePilotRepository.shared().deleteSubscribe(sub.id);
          this.showShortToast(ok ? `已删除订阅「${sub.name}」` : '删除失败');
          if (this.showFilesSheet && this.filesTargetSub?.id === sub.id) {
            this.showFilesSheet = false;
          }
          await this.loadSubscriptions();
        }
      }
    });
  }

  /** 使用系统原生弹窗确认删除订阅历史记录。 */
  private confirmDeleteHistoryItem(sub: MpSubscribeItem): void {
    this.getUIContext().showAlertDialog({
      title: '删除订阅历史',
      message: `确认删除「${sub.name}」的订阅历史记录吗？`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#FF453A',
        action: () => {
          this.confirmDeleteHistorySub = sub;
          this.confirmDeleteHistoryAction();
        }
      }
    });
  }

  /** 使用系统原生弹窗确认复用社区分享订阅。 */
  private confirmForkShareItem(sh: MpSubscribeShareItem): void {
    if (this.forkingShareId !== -1) { return; }
    const shareLabel = sh.shareTitle || sh.name;
    this.getUIContext().showAlertDialog({
      title: harmonyText(this.locale, this.getUIContext(), '复用订阅'),
      message: harmonyText(this.locale, this.getUIContext(), '将「%@」的过滤规则添加到我的订阅列表吗？', shareLabel),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: harmonyText(this.locale, this.getUIContext(), '取消'),
        action: () => {}
      },
      secondaryButton: {
        value: harmonyText(this.locale, this.getUIContext(), '确认复用'),
        fontColor: this.accentHex,
        action: () => {
          this.handleForkShare(sh);
        }
      }
    });
  }

  /** 下拉关闭规则编辑器时，若存在未保存修改先弹出原生确认框。 */
  private handleEditorWillDismiss(action: DismissSheetAction): void {
    if (!this.editorDirty) {
      action.dismiss();
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '放弃未保存的修改？',
      message: '当前订阅规则有未保存的改动，关闭后将会丢失。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '继续编辑',
        action: () => {}
      },
      secondaryButton: {
        value: '放弃修改',
        fontColor: '#E84855',
        action: () => {
          this.editorDirty = false;
          action.dismiss();
        }
      }
    });
  }

  private showShortToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: 2000 });
    } catch {
      this.feedbackMsg = message;
    }
  }

  /** 进入推荐分区后从第一页读取，分享目录保留自己的搜索条件和缓存。 */
  private loadSquareIfNeeded(): void {
    const repo = MoviePilotRepository.shared();
    if (this.squareModeIndex === 2) {
      this.invalidatePopularPage();
      if (!this.sharesReady || this.shareAuth !== repo.authLifecycleGeneration()) {
        this.loadSharePage(true);
      }
      return;
    }
    this.loadPopularPage(true, true);
  }

  /** 登录身份切换时丢弃原列表和筛选条件，迟到的结果由请求代次拦截。 */
  private onPopularSessionChanged(): void {
    this.invalidatePopularPage();
    this.shareGeneration += 1;
    this.loadingShares = false;
    this.loadingMoreShares = false;
    this.shares = [];
    this.sharesReady = false;
    this.sharesHaveMore = false;
    this.failedSharePage = 0;
    this.popularMovieFilters = defaultPopularFilters();
    this.popularTvFilters = defaultPopularFilters();
    if (this.mainTabIndex === 1 && MoviePilotRepository.shared().token.length > 0) {
      this.loadSquareIfNeeded();
    }
  }

  /** 离开榜单或切换会话时清除上一查询的内容和在途代次。 */
  private invalidatePopularPage(): void {
    this.popularGeneration += 1;
    this.popularItems = [];
    this.popularHasMore = false;
    this.failedPopularPage = 0;
    this.loadingPopular = false;
    this.loadingMorePopular = false;
    this.refreshingPopular = false;
  }

  /** 电影、剧集分区分别保持最近使用的筛选。 */
  private currentPopularFilters(): MpPopularSubscriptionFilters {
    return this.squareModeIndex === 0 ? this.popularMovieFilters : this.popularTvFilters;
  }

  /** 应用所选条件后清空旧内容，从匹配的新榜单第一页读取。 */
  private changePopularFilter(kind: string, value: string): void {
    const previous = this.currentPopularFilters();
    const next: MpPopularSubscriptionFilters = {
      sort: kind === 'sort' ? value : previous.sort,
      genreId: kind === 'genre' ? Number(value) : previous.genreId,
      minRating: kind === 'rating' ? Number(value) : previous.minRating
    };
    if (next.sort === previous.sort && next.genreId === previous.genreId && next.minRating === previous.minRating) {
      return;
    }
    if (this.squareModeIndex === 0) {
      this.popularMovieFilters = next;
    } else {
      this.popularTvFilters = next;
    }
    this.loadPopularPage(true, true);
  }

  /** 支持短页与重叠页，失败时保留当前内容并允许重试同一页。 */
  private async loadPopularPage(first: boolean, reset: boolean = false, retry: boolean = false): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const page = first ? 1 : this.nextPopularPage;
    if (first) {
      if (reset) { this.invalidatePopularPage(); }
      this.popularGeneration += 1;
      this.loadingPopular = true;
      this.loadingMorePopular = false;
      this.repeatedPopularPages.clear();
    } else {
      if (this.mainTabIndex !== 1 || this.squareModeIndex === 2 || this.loadingPopular || this.loadingMorePopular ||
        !this.popularHasMore || this.failedPopularPage === 1 || (this.failedPopularPage > 0 && !retry)) {
        return;
      }
      this.loadingMorePopular = true;
    }
    const generation = this.popularGeneration;
    const filters = this.currentPopularFilters();
    const type = this.squareModeIndex === 0 ? '电影' : '电视剧';
    this.failedPopularPage = 0;
    try {
      const batch = await repo.fetchSubscribePopular(type, page, filters);
      if (generation !== this.popularGeneration || owner !== repo.settingsSessionGeneration()) { return; }
      const shown: MpPopularSubscription[] = first ? [] : this.popularItems.slice();
      const previousCount = shown.length;
      const known = new Set<string>(shown.map((item: MpPopularSubscription): string => item.key));
      for (const item of batch.items) {
        if (!known.has(item.key)) {
          shown.push(item);
          known.add(item.key);
        }
      }
      if (first && this.popularItems.length > 0) { this.popularGridScroller.scrollToIndex(0, false); }
      this.popularItems = shown;
      this.nextPopularPage = page + 1;
      this.popularHasMore = batch.hasMore && this.hasNewCommunityPage(
        this.repeatedPopularPages, batch.items.map((item: MpPopularSubscription): string => item.key),
        shown.length > previousCount);
    } catch {
      if (generation === this.popularGeneration && owner === repo.settingsSessionGeneration()) {
        this.failedPopularPage = page;
      }
    } finally {
      if (generation === this.popularGeneration && owner === repo.settingsSessionGeneration()) {
        this.loadingPopular = false;
        this.loadingMorePopular = false;
        this.refreshingPopular = false;
      }
    }
  }

  /** 新关键词从第一页读取，续页采用最后一次提交给后端的关键词。 */
  private async loadSharePage(first: boolean, retry: boolean = false): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.authLifecycleGeneration();
    const page = first ? 1 : this.nextSharePage;
    if (first) {
      this.shareGeneration += 1;
      this.loadingShares = true;
      this.loadingMoreShares = false;
      this.repeatedSharePages.clear();
      if (this.shareAuth >= 0 && owner !== this.shareAuth) { this.shareDraft = ''; }
      const name = this.shareDraft.trim();
      if (name !== this.shareLookup || owner !== this.shareAuth) {
        this.shareLookup = name;
        this.shareAuth = owner;
        this.sharesReady = false;
        this.shares = [];
        this.sharesHaveMore = false;
      }
    } else {
      if (this.mainTabIndex !== 1 || this.squareModeIndex !== 2 || owner !== this.shareAuth || this.loadingShares ||
        this.loadingMoreShares || !this.sharesHaveMore || this.failedSharePage === 1 || (this.failedSharePage > 0 && !retry)) {
        return;
      }
      this.loadingMoreShares = true;
    }
    const generation = this.shareGeneration;
    this.failedSharePage = 0;
    try {
      const batch = await repo.fetchSubscribeShares(page, HarmonySubscriptionsPage.SHARE_PAGE_SIZE, this.shareLookup);
      if (generation !== this.shareGeneration || owner !== repo.authLifecycleGeneration()) { return; }
      const shown: MpSubscribeShareItem[] = first ? [] : this.shares.slice();
      const previousCount = shown.length;
      const known = new Set<number>(shown.map((item: MpSubscribeShareItem): number => item.id));
      for (const item of batch) {
        if (!known.has(item.id)) {
          shown.push(item);
          known.add(item.id);
        }
      }
      if (first && this.shares.length > 0) { this.shareGridScroller.scrollToIndex(0, false); }
      this.shares = shown;
      this.sharesReady = true;
      this.nextSharePage = page + 1;
      this.sharesHaveMore = batch.length >= HarmonySubscriptionsPage.SHARE_PAGE_SIZE && this.hasNewCommunityPage(
        this.repeatedSharePages, batch.map((item: MpSubscribeShareItem): string => String(item.id)),
        shown.length > previousCount);
    } catch {
      if (generation === this.shareGeneration && owner === repo.authLifecycleGeneration()) {
        this.failedSharePage = page;
      }
    } finally {
      if (generation === this.shareGeneration && owner === repo.authLifecycleGeneration()) {
        this.loadingShares = false;
        this.loadingMoreShares = false;
      }
    }
  }

  /** 单个重叠页仍可续读，同一批无新增内容再次出现时结束自动请求。 */
  private hasNewCommunityPage(seen: Set<string>, ids: string[], appended: boolean): boolean {
    if (appended) {
      seen.clear();
      return true;
    }
    const signature = JSON.stringify(Array.from(new Set<string>(ids)).sort());
    if (seen.has(signature)) { return false; }
    seen.add(signature);
    return true;
  }

  private openSubMediaDetail(sub: MpSubscribeItem): void {
    let tmdbId = '';
    let doubanId = '';
    let mediaId = '';
    let mediaSource = '';
    if (sub.rawJson && sub.rawJson.length > 2) {
      try {
        const rec = JSON.parse(sub.rawJson) as Record<string, Object>;
        if (rec['media_source'] !== undefined && rec['media_source'] !== null) {
          mediaSource = String(rec['media_source']).trim();
        }
        if (rec['media_id'] !== undefined && rec['media_id'] !== null) {
          const rawMid = String(rec['media_id']).trim();
          if (rawMid.length > 0 && rawMid !== '0') {
            if (mediaSource === 'themoviedb' || mediaSource === 'tmdb') {
              tmdbId = rawMid;
              mediaId = `tmdb:${rawMid}`;
            } else if (mediaSource === 'douban') {
              doubanId = rawMid;
              mediaId = `douban:${rawMid}`;
            } else if (mediaSource.length > 0) {
              mediaId = `${mediaSource}:${rawMid}`;
            } else {
              mediaId = rawMid;
            }
          }
        }
        if (!tmdbId && rec['tmdbid'] !== undefined && rec['tmdbid'] !== null) {
          tmdbId = String(rec['tmdbid']);
        }
        if (!doubanId && rec['doubanid'] !== undefined && rec['doubanid'] !== null) {
          doubanId = String(rec['doubanid']);
        }
        if (!mediaId && rec['mediaid'] !== undefined && rec['mediaid'] !== null) {
          mediaId = String(rec['mediaid']);
        }
      } catch {
        // ignore parse error
      }
    }
    const item: MpMediaItem = {
      id: tmdbId || doubanId || mediaId || String(sub.id),
      mediaId: mediaId || (tmdbId ? `tmdb:${tmdbId}` : (doubanId ? `douban:${doubanId}` : '')),
      tmdbId: tmdbId,
      doubanId: doubanId,
      title: sub.name,
      enTitle: '',
      year: sub.year,
      type: sub.type,
      overview: sub.description,
      vote: sub.vote,
      posterUrl: sub.posterUrl,
      backdropUrl: sub.backdropUrl,
      logoUrl: '',
      source: mediaSource.length > 0
        ? mediaSource
        : (doubanId.length > 0 && tmdbId.length === 0 ? 'douban' : 'themoviedb'),
      inLibrary: false,
      subtitle: '',
      percent: 0,
      serverName: '',
      playUrl: ''
    };
    this.onOpenMedia(item);
  }

  /** 每次打开重设文件会话，旧订阅回执不能写入新弹窗。 */
  private async openFilesSheet(sub: MpSubscribeItem): Promise<void> {
    this.filesTargetSub = sub;
    this.filesInfo = null;
    this.filesModeIdx = this.resourceSearchEnable ? 0 : 1;
    this.filesStatusFilter = '全部';
    this.loadingFiles = true;
    this.showFilesSheet = true;
    await this.reloadFilesSheet(sub.id);
  }

  /** 文件与公开实例名称一起加载，不读取管理员凭据设置。 */
  private async reloadFilesSheet(subscribeId: number): Promise<void> {
    const generation = ++this.filesGeneration;
    this.loadingFiles = true;
    try {
      const repo = MoviePilotRepository.shared();
      const results = await Promise.all([repo.fetchSubscribeFiles(subscribeId), repo.fetchStorages().catch(() => [])]);
      if (generation !== this.filesGeneration || !this.showFilesSheet || this.filesTargetSub?.id !== subscribeId) { return; }
      const info = results[0];
      this.fileStorages = results[1];
      this.filesInfo = info;
      if (info && info.episodes.length > 0) {
        const hasAnyDl = info.episodes.some((e: MpSubscribeEpisodeFiles) => e.downloads.length > 0);
        const hasAnyLib = info.episodes.some((e: MpSubscribeEpisodeFiles) => e.libraries.length > 0);
        if (!hasAnyDl && hasAnyLib) {
          this.filesModeIdx = 1;
        }
      }
    } catch {
      if (generation === this.filesGeneration && this.showFilesSheet && this.filesTargetSub?.id === subscribeId) { this.filesInfo = null; }
    }
    if (generation === this.filesGeneration) { this.loadingFiles = false; }
  }

  /** 库文件展示自定义账号名，未知引用原样保留。 */
  private fileStorageTitle(reference: string): string {
    return findStorage(this.fileStorages, reference)?.name || reference;
  }

  /** 库文件品牌来自提供方，不把实例 ID 交给品牌解析器。 */
  private fileStorageProvider(reference: string): string {
    return findStorage(this.fileStorages, reference)?.type || reference;
  }

  private copyPathToClipboard(filePath: string): void {
    const clean = (filePath ?? '').trim();
    if (!clean) { return; }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, clean);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        try {
          this.getUIContext().getPromptAction().showToast({ message: '已复制文件路径', duration: 1600 });
        } catch {
          // ignore toast error
        }
      }).catch(() => {});
    } catch {
      // ignore pasteboard error
    }
  }

  /** 只从当前可用的文件来源推导状态。 */
  private episodeFileStatus(ep: MpSubscribeEpisodeFiles): string {
    if (ep.libraries.length > 0) { return '已入库'; }
    if (this.resourceSearchEnable && ep.downloads.length > 0) { return '已下载'; }
    return '待入库';
  }

  /** 按当前文件状态选择标签颜色。 */
  private episodeFileStatusTint(statusLabel: string): string {
    if (statusLabel === '已入库') { return '#34C759'; }
    if (statusLabel === '已下载') { return '#317AF7'; }
    return '#F29B38';
  }

  /** 关停资源功能后不再按历史任务筛选媒体库。 */
  private episodeMatchesFileFilter(ep: MpSubscribeEpisodeFiles, filterLabel: string): boolean {
    if (filterLabel === '全部') { return true; }
    if (filterLabel === '已入库') { return ep.libraries.length > 0; }
    if (filterLabel === '已下载') { return !this.resourceSearchEnable || ep.downloads.length > 0; }
    return ep.libraries.length === 0;
  }

  /** 按可用文件来源计算筛选数量。 */
  private countEpisodesByFileStatus(filterLabel: string): number {
    if (!this.filesInfo) { return 0; }
    const all = this.filesInfo.episodes;
    if (filterLabel === '全部') { return all.length; }
    return all.filter((e: MpSubscribeEpisodeFiles) => this.episodeMatchesFileFilter(e, filterLabel)).length;
  }

  /** 根据当前文件筛选项返回匹配的剧集。 */
  private filteredFileEpisodes(): MpSubscribeEpisodeFiles[] {
    if (!this.filesInfo) { return []; }
    if (this.filesStatusFilter === '全部') {
      return this.filesInfo.episodes;
    }
    return this.filesInfo.episodes.filter(
      (e: MpSubscribeEpisodeFiles) => this.episodeMatchesFileFilter(e, this.filesStatusFilter)
    );
  }

  /** 计算订阅关联的任务文件总数。 */
  private totalDownloadFileCount(): number {
    if (!this.filesInfo) { return 0; }
    let sum = 0;
    for (let i = 0; i < this.filesInfo.episodes.length; i++) {
      sum += this.filesInfo.episodes[i].downloads.length;
    }
    return sum;
  }

  /** 统计媒体库中已关联的文件。 */
  private totalLibraryFileCount(): number {
    if (!this.filesInfo) { return 0; }
    let sum = 0;
    for (let i = 0; i < this.filesInfo.episodes.length; i++) {
      sum += this.filesInfo.episodes[i].libraries.length;
    }
    return sum;
  }

  private subscribeStateLabel(state: string): string {
    if (state === 'S') { return '已暂停'; }
    if (state === 'P') { return '待处理'; }
    if (state === 'N') { return '新订阅'; }
    return '订阅中';
  }

  private subscribeStateTint(state: string): string {
    if (state === 'S') { return '#F29B38'; }
    if (state === 'P') { return '#317AF7'; }
    if (state === 'N') { return '#9333EA'; }
    return '#34C759';
  }

  /** 文件详情弹窗当前订阅是否可进入影片详情页（音乐订阅没有影片详情）。 */
  private canOpenFilesMediaDetail(): boolean {
    return this.filesTargetSub !== null && this.filesTargetSub.type !== '音乐';
  }

  /** 从文件详情弹窗顶部摘要卡进入影片详情页：先收起弹窗，再走卡片菜单「查看媒体详情」同一路径。 */
  private openFilesMediaDetail(): void {
    const target = this.filesTargetSub;
    if (!target || !this.canOpenFilesMediaDetail()) { return; }
    this.showFilesSheet = false;
    setTimeout(() => {
      this.openSubMediaDetail(target);
    }, 120);
  }

  private openLibraryFileDetail(lib: MpSubscribeLibraryFile, fallbackSub: MpSubscribeItem | null): void {
    if (!lib.server || !lib.itemId) { return; }
    const targetItem: MpMediaItem = {
      id: lib.itemId,
      mediaId: '',
      tmdbId: '',
      doubanId: '',
      title: fallbackSub ? fallbackSub.name : '媒体库详情',
      enTitle: '',
      year: fallbackSub ? fallbackSub.year : '',
      type: fallbackSub ? fallbackSub.type : '电影',
      overview: fallbackSub ? fallbackSub.description : '',
      vote: fallbackSub ? fallbackSub.vote : 0,
      posterUrl: fallbackSub ? fallbackSub.posterUrl : '',
      backdropUrl: fallbackSub ? fallbackSub.backdropUrl : '',
      logoUrl: '',
      source: 'mediaserver',
      inLibrary: true,
      subtitle: '',
      percent: 0,
      serverName: lib.server,
      playUrl: '',
      serverItemId: lib.itemId
    };
    this.showFilesSheet = false;
    setTimeout(() => {
      this.onOpenMedia(targetItem);
    }, 120);
  }

  private openShareMediaDetail(sh: MpSubscribeShareItem): void {
    const tmdb = sh.tmdbId ?? '';
    const douban = sh.doubanId ?? '';
    const mid = sh.mediaId ?? '';
    const item: MpMediaItem = {
      id: tmdb || douban || mid || String(sh.id),
      mediaId: mid,
      tmdbId: tmdb,
      doubanId: douban,
      title: sh.name || sh.shareTitle,
      enTitle: '',
      year: sh.year,
      type: sh.type || '电视剧',
      overview: sh.shareComment,
      vote: sh.vote,
      posterUrl: sh.posterUrl,
      backdropUrl: '',
      logoUrl: '',
      source: douban.length > 0 && tmdb.length === 0 ? 'douban' : 'themoviedb',
      inLibrary: false,
      subtitle: '',
      percent: 0,
      serverName: '',
      playUrl: ''
    };
    this.onOpenMedia(item);
  }

  private async handleForkShare(sh: MpSubscribeShareItem): Promise<void> {
    if (this.forkingShareId === sh.id) { return; }
    this.forkingShareId = sh.id;
    const ok = await MoviePilotRepository.shared().forkSubscribeShare(sh);
    this.forkingShareId = -1;
    this.feedbackMsg = ok
      ? harmonyText(this.locale, this.getUIContext(), '已复用订阅「%@」', sh.shareTitle || sh.name)
      : harmonyText(this.locale, this.getUIContext(), '复用订阅失败，请稍后重试');
    if (ok) {
      const nextRev = (AppStorage.get<number>('mp_subscriptions_refresh_rev') ?? 0) + 1;
      AppStorage.setOrCreate('mp_subscriptions_refresh_rev', nextRev);
      await this.loadSubscriptions();
      if (this.mainTabIndex === 1 && this.squareModeIndex === 2) {
        await this.loadSharePage(true);
      } else {
        this.sharesReady = false;
      }
    }
  }

  /** 管理权限被撤回时丢弃尚未返回的默认规则，关闭全局编辑入口。 */
  private onRulePermissionChanged(): void {
    if (!this.canAdmin) {
      this.editorRequest += 1;
      if (this.editingDefault) { this.showEditor = false; }
    }
  }

  /** 管理员通过系统菜单选择类型，取消菜单不发起请求。 */
  private async chooseDefaultRule(): Promise<void> {
    if (!this.canAdmin || this.showEditor) { return; }
    const types = this.musicEnabled ? ['电影', '电视剧', '音乐'] : ['电影', '电视剧'];
    const generation = ++this.editorRequest;
    const auth = MoviePilotRepository.shared().authLifecycleGeneration();
    try {
      const movie: promptAction.Button = { text: '电影默认订阅规则', color: this.accentHex };
      const tv: promptAction.Button = { text: '电视剧默认订阅规则', color: this.accentHex };
      const music: promptAction.Button = { text: '音乐默认订阅规则', color: this.accentHex };
      const options: promptAction.ActionMenuOptions = {
        title: '默认订阅规则',
        buttons: this.musicEnabled ? [movie, tv, music] : [movie, tv]
      };
      const result = await this.getUIContext().getPromptAction().showActionMenu(options);
      if (generation !== this.editorRequest || auth !== MoviePilotRepository.shared().authLifecycleGeneration()) { return; }
      const type = types[result.index];
      if (type) { await this.openEditor(type); }
    } catch {
      // 系统取消菜单时返回拒绝，无需打开编辑器。
    }
  }

  /** 只允许最近一次请求的完整详情进入表单，空列表仍可编辑全局默认规则。 */
  private async openEditor(type: string, subId?: number): Promise<void> {
    const isDefault = subId === undefined;
    if (this.showEditor || (isDefault && !this.canAdmin) || (type === '音乐' && !this.musicEnabled)) { return; }
    const request = ++this.editorRequest;
    const repo = MoviePilotRepository.shared();
    const auth = repo.authLifecycleGeneration();
    this.feedbackMsg = '';
    let detail: MpSubscribeItem | null = null;
    try {
      detail = subId === undefined ? await repo.fetchDefaultSubscribeConfig(type) : await repo.fetchSubscriptionDetail(subId);
    } catch {
      detail = null;
    }
    if (request !== this.editorRequest || auth !== repo.authLifecycleGeneration() ||
      (isDefault && !this.canAdmin) || (type === '音乐' && !this.musicEnabled)) { return; }
    if (!detail || detail.id !== (subId ?? 0) || detail.type !== type) {
      this.feedbackMsg = '读取订阅规则失败，请稍后重试';
      return;
    }
    this.editingDefault = isDefault;
    this.editingSub = detail;
    this.editorDirty = false;
    this.showEditor = true;
  }

  /** 等待规则弹层实际关闭后再展开文件详情，避免同时请求两张系统弹层。 */
  private finishEditing(): void {
    const target = this.pendingFiles;
    this.pendingFiles = null;
    this.editingSub = null;
    this.editingDefault = false;
    this.editorDirty = false;
    if (target && MoviePilotRepository.allowsMediaType(target.type)) { this.openFilesSheet(target); }
  }

  /** 按当前媒体类型统计订阅数量（取自服务端分页响应的 type_counts）。 */
  private countByType(t: string): number {
    if (t === '全部') { return this.subTypeCounts.all; }
    if (t === '电影') { return this.subTypeCounts.movie; }
    if (t === '电视剧') { return this.subTypeCounts.tv; }
    if (t === '音乐') { return this.subTypeCounts.music; }
    return this.subTotal;
  }

  /** 当前分类是否允许按缺失集数排序（电影、音乐不适用，对齐 Web 规则）。 */
  private allowsLackEpisodeSort(): boolean {
    return this.filter === '全部' || this.filter === '电视剧';
  }

  /** 当前分类下实际生效的排序模式。 */
  private effectiveSortMode(): string {
    return normalizeSubscribeSortMode(this.sortMode, this.allowsLackEpisodeSort());
  }

  /** 状态筛选选项菜单。 */
  @Builder
  private subscribeStatusMenuBuilder() {
    Menu() {
      ForEach([
        { value: 'all', label: '全部状态' },
        { value: 'enabled', label: '仅启用' },
        { value: 'paused', label: '仅暂停' },
        { value: 'best_version', label: '仅洗版' }
      ], (opt: SubscribeSortOption) => {
        MenuItem({
          content: opt.value === this.statusFilter ? '✓ ' + opt.label : opt.label
        })
          .onClick(() => {
            if (this.statusFilter !== opt.value) {
              this.statusFilter = opt.value;
              this.selectedIds = [];
              if (opt.value !== 'all' && this.isSortMode) { this.isSortMode = false; }
              this.loadSubscriptions();
            }
          })
      }, (opt: SubscribeSortOption): string => opt.value)
    }
  }

  /** 订阅列表排序按钮的原生系统菜单。 */
  @Builder
  private subscribeSortMenuBuilder() {
    Menu() {
      ForEach(availableSubscribeSortOptions(this.allowsLackEpisodeSort()), (option: SubscribeSortOption) => {
        MenuItem({
          content: option.value === this.effectiveSortMode() ? '✓ ' + option.label : option.label
        })
          .onClick(() => {
            if (this.sortMode !== option.value) {
              this.sortMode = option.value;
              if (option.value !== 'custom' && this.isSortMode) { this.isSortMode = false; }
              this.loadSubscriptions();
            }
          })
      }, (option: SubscribeSortOption): string => option.value)
    }
  }

  private posterColumnsTemplate(): string {
    return HarmonyAdaptiveLayout.posterGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp));
  }

  private async triggerSubSearch(sub: MpSubscribeItem): Promise<void> {
    if (!this.resourceSearchEnable || this.searchingSubId !== -1) { return; }
    this.searchingSubId = sub.id;
    try {
      const res = await MoviePilotRepository.shared().searchSubscription(sub.id, sub.name);
      try {
        this.getUIContext().getPromptAction().showToast({ message: res.message, duration: 2000 });
      } catch {
        // ignore toast error when view detached
      }
      if (res.ok) {
        await this.loadSubscriptions();
      }
    } catch {
      try {
        this.getUIContext().getPromptAction().showToast({ message: '触发订阅搜索失败，请稍后重试', duration: 2000 });
      } catch {
        // ignore
      }
    } finally {
      if (this.searchingSubId === sub.id) {
        this.searchingSubId = -1;
      }
    }
  }

  /** 卡片全部操作统一收纳长按菜单，保留既有确认及搜索策略。 */
  @Builder
  private subscribeCardMenuBuilder(sub: MpSubscribeItem) {
    Menu() {
      if (this.resourceSearchEnable) {
        MenuItem({ content: '立即搜索' })
          .onClick(() => { this.triggerSubSearch(sub); })
      }
      if (sub.mediaSource && sub.mediaId && (sub.type === '电影' || sub.type === '电视剧')) {
        MenuItem({ content: '查看媒体详情' })
          .onClick(() => { this.openSubMediaDetail(sub); })
      }
      MenuItem({ content: '编辑订阅规则' })
        .onClick(() => { this.openEditor(sub.type, sub.id); })
      MenuItem({ content: sub.state === 'S' ? '恢复订阅' : '暂停订阅' })
        .onClick(async () => {
          await MoviePilotRepository.shared().toggleSubscribeState(sub);
          await this.loadSubscriptions();
        })
      MenuItem({ content: '取消订阅' })
        .contentFontColor('#E84855')
        .onClick(() => {
          this.confirmDeleteSubscription(sub);
        })
    }
  }

  /** 列表与快捷订阅、设置入口使用同一套规则控件。 */
  @Builder
  editorSheetBuilder() {
    if (this.editingSub) {
      HarmonySubscribeEditorSheet({
        item: this.editingSub,
        isDefaultRule: this.editingDefault,
        enableFiles: !this.editingDefault,
        onOpenFiles: (target: MpSubscribeItem) => {
          this.pendingFiles = target;
          this.editorDirty = false;
          this.showEditor = false;
        },
        onDirtyChange: (dirty: boolean) => {
          this.editorDirty = dirty;
        },
        onDismiss: () => {
          this.editorDirty = false;
          this.showEditor = false;
        },
        onSaved: (updated: MpSubscribeItem, message: string) => {
          this.feedbackMsg = message || '订阅规则已更新';
          if (updated.id > 0) { this.loadSubscriptions(); }
        },
        onDeleted: (deleted: MpSubscribeItem) => {
          this.feedbackMsg = '已取消订阅「' + deleted.name + '」';
          this.loadSubscriptions();
        }
      })
    }
  }

  /** 显示文件统计与入库进度。 */
  @Builder
  filesStatCardBuilder(label: string, valueText: string, tintHex: string, progressPct: number = -1) {
    Column({ space: 4 }) {
      Text(valueText)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(tintHex)
        .maxLines(1)
      Text(label)
        .fontSize(12)
        .fontColor(mpSecondaryText(this.isDark))
        .maxLines(1)
      if (progressPct >= 0) {
        Stack({ alignContent: Alignment.Start }) {
          Column()
            .width('100%')
            .height(3)
            .borderRadius(1.5)
            .backgroundColor(this.isDark ? '#24FFFFFF' : '#18000000')
          Column()
            .width(`${Math.max(0, Math.min(100, Math.round(progressPct)))}%`)
            .height(3)
            .borderRadius(1.5)
            .backgroundColor(tintHex)
        }
        .width('100%')
        .margin({ top: 2 })
      }
    }
    .layoutWeight(1)
    .padding({ top: 10, bottom: 10, left: 10, right: 10 })
    .borderRadius(14)
    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  downloadFileItemCardBuilder(dl: MpSubscribeDownloadFile) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        if (inferPathResolutionTag(dl.torrentTitle || dl.filePath).length > 0) {
          NativeAdaptiveBadge({
            text: inferPathResolutionTag(dl.torrentTitle || dl.filePath),
            tintHex: this.accentHex,
            filled: true
          })
        }
        if (dl.siteName.length > 0) {
          NativeAdaptiveBadge({ text: dl.siteName, tintHex: '#26B8A8' })
        }
        if (dl.downloader.length > 0) {
          Row({ space: 4 }) {
            HarmonyEntityLogo({
              kind: 'downloader',
              value: dl.downloader,
              logoSize: 15,
              cornerRadius: 4
            })
            Text(dl.downloader)
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
              .maxLines(1)
          }
        }
      }
      .width('100%')

      if (dl.torrentTitle.length > 0) {
        Text(dl.torrentTitle)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpPrimaryText(this.isDark))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }

      if (dl.hash.length > 0) {
        Text(`HASH · ${dl.hash}`)
          .fontSize(11)
          .fontColor(mpMutedText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }

      if (dl.filePath.length > 0) {
        Column({ space: 6 }) {
          Text(dl.filePath)
            .fontSize(12)
            .lineHeight(16)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')

          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
              .fontSize(12)
              .fontColor([this.accentHex])
            Text('复制路径')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.accentHex)
          }
          .padding({ left: 9, right: 10, top: 5, bottom: 5 })
          .borderRadius(12)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '24' : '16'))
          .onClick(() => this.copyPathToClipboard(dl.filePath))
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
    }
    .width('100%')
    .padding(11)
    .borderRadius(12)
    .backgroundColor(this.isDark ? '#18FFFFFF' : '#0A000000')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  libraryFileItemCardBuilder(lib: MpSubscribeLibraryFile, activeSub: MpSubscribeItem | null) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        if (inferPathResolutionTag(lib.filePath).length > 0) {
          NativeAdaptiveBadge({
            text: inferPathResolutionTag(lib.filePath),
            tintHex: '#34C759',
            filled: true
          })
        }
        Row({ space: 5 }) {
          HarmonyEntityLogo({
            kind: lib.server.length > 0 ? 'mediaserver' : 'storage',
            value: lib.server.length > 0 ? (lib.serverType || lib.server) : this.fileStorageProvider(lib.storage || 'local'),
            logoSize: 16,
            cornerRadius: 4
          })
          Text(lib.server.length > 0 ? `${lib.server} · ${this.fileStorageTitle(lib.storage || 'local')}` : this.fileStorageTitle(lib.storage || 'local'))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(mpPrimaryText(this.isDark))
            .maxLines(1)
        }
      }
      .width('100%')

      if (lib.filePath.length > 0) {
        Text(lib.filePath)
          .fontSize(12)
          .lineHeight(17)
          .fontColor(mpSecondaryText(this.isDark))
          .width('100%')
      }

      Row({ space: 8 }) {
        if (lib.filePath.length > 0) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
              .fontSize(12)
              .fontColor([mpPrimaryText(this.isDark)])
            Text('复制路径')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
          }
          .padding({ left: 9, right: 10, top: 5, bottom: 5 })
          .borderRadius(12)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .onClick(() => this.copyPathToClipboard(lib.filePath))
        }

        if (lib.server.length > 0 && lib.itemId.length > 0) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.play_fill'))
              .fontSize(12)
              .fontColor([mpOnAccentText(this.accentHex)])
            Text('立即播放')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpOnAccentText(this.accentHex))
          }
          .padding({ left: 10, right: 11, top: 5, bottom: 5 })
          .borderRadius(12)
          .backgroundColor(this.accentHex)
          .onClick(() => {
            this.showFilesSheet = false;
            this.onPlayServerItem(lib.itemId, lib.server, activeSub ? activeSub.name : '媒体库播放');
          })

          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.film'))
              .fontSize(12)
              .fontColor([this.accentHex])
            Text('媒体库详情')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.accentHex)
          }
          .padding({ left: 9, right: 10, top: 5, bottom: 5 })
          .borderRadius(12)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '24' : '16'))
          .onClick(() => this.openLibraryFileDetail(lib, activeSub))
        } else if (lib.filePath.length > 0 && RustCoreBridge.detectPlayableMediaKind(lib.filePath).length > 0) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.play_fill'))
              .fontSize(12)
              .fontColor([mpOnAccentText(this.accentHex)])
            Text('立即播放')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpOnAccentText(this.accentHex))
          }
          .padding({ left: 10, right: 11, top: 5, bottom: 5 })
          .borderRadius(12)
          .backgroundColor(this.accentHex)
          .onClick(() => {
            this.showFilesSheet = false;
            this.onPlayStorageFile(
              lib.storage || 'local',
              lib.filePath,
              activeSub ? activeSub.name : '订阅文件播放'
            );
          })
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(11)
    .borderRadius(12)
    .backgroundColor(this.isDark ? '#18FFFFFF' : '#0A000000')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  filesSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '订阅文件详情',
        cancelText: '关闭',
        actionText: '',
        onCancel: () => { this.showFilesSheet = false; }
      })

      Refresh({ refreshing: $$this.refreshingFiles }) {
      Scroll() {
        Column({ space: 14 }) {
          // 1. 顶部订阅摘要与三项统计卡片
          if (this.filesInfo?.subscribe || this.filesTargetSub) {
            CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
              Column({ space: 12 }) {
                Row({ space: 12 }) {
                  if (((this.filesInfo?.subscribe ?? this.filesTargetSub)?.posterUrl ?? '').length > 0) {
                    MpRemoteImage({
                      src: (this.filesInfo?.subscribe ?? this.filesTargetSub)!.posterUrl,
                      imgWidth: 60,
                      imgHeight: 88,
                      imgRadius: 10,
                      placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                    })
                  } else {
                    Column()
                      .width(60)
                      .height(88)
                      .borderRadius(10)
                      .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  }

                  Column({ space: 6 }) {
                    Text((this.filesInfo?.subscribe ?? this.filesTargetSub)!.name)
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')

                    Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                      if ((this.filesInfo?.subscribe ?? this.filesTargetSub)!.type === '电视剧' &&
                        (this.filesInfo?.subscribe ?? this.filesTargetSub)!.hasSeason !== false &&
                        (this.filesInfo?.subscribe ?? this.filesTargetSub)!.season >= 0) {
                        NativeAdaptiveBadge({
                          text: `S${String((this.filesInfo?.subscribe ?? this.filesTargetSub)!.season).padStart(2, '0')}`,
                          tintHex: this.accentHex,
                          filled: true
                        })
                      }
                      if ((this.filesInfo?.subscribe ?? this.filesTargetSub)!.year.length > 0) {
                        NativeAdaptiveBadge({ text: (this.filesInfo?.subscribe ?? this.filesTargetSub)!.year })
                      }
                      NativeAdaptiveBadge({
                        text: this.subscribeStateLabel((this.filesInfo?.subscribe ?? this.filesTargetSub)!.state),
                        tintHex: this.subscribeStateTint((this.filesInfo?.subscribe ?? this.filesTargetSub)!.state)
                      })
                      if (this.resourceSearchEnable && (this.filesInfo?.subscribe ?? this.filesTargetSub)!.bestVersion) {
                        NativeAdaptiveBadge({ text: '洗版', tintHex: '#9333EA' })
                      }
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.canOpenFilesMediaDetail()) {
                    SymbolGlyph($r('sys.symbol.chevron_forward'))
                      .fontSize(14)
                      .fontColor([mpSecondaryText(this.isDark)])
                  }
                }
                .width('100%')
                .onClick(() => { this.openFilesMediaDetail(); })

                if (this.filesInfo) {
                  Row({ space: 8 }) {
                    if (this.resourceSearchEnable) {
                      this.filesStatCardBuilder(
                        '已下载',
                        `${this.filesInfo.downloadedCount}/${this.filesInfo.totalCount}`,
                        this.accentHex,
                        this.filesInfo.totalCount > 0 ? (this.filesInfo.downloadedCount * 100) / this.filesInfo.totalCount : 0
                      )
                    }
                    this.filesStatCardBuilder(
                      '已入库',
                      `${this.filesInfo.libraryCount}/${this.filesInfo.totalCount}`,
                      '#34C759',
                      this.filesInfo.totalCount > 0 ? (this.filesInfo.libraryCount * 100) / this.filesInfo.totalCount : 0
                    )
                    this.filesStatCardBuilder(
                      '缺失',
                      `${this.filesInfo.missingCount}`,
                      '#F29B38',
                      this.filesInfo.totalCount > 0 ? (this.filesInfo.missingCount * 100) / this.filesInfo.totalCount : 0
                    )
                  }
                  .width('100%')
                } else if (this.loadingFiles) {
                  HarmonySkeletonHost({ loadingLabel: '正在加载订阅文件统计' }) {
                    Row({ space: 8 }) {
                      ForEach([0, 1, 2], (idx: number) => {
                        Column({ space: 6 }) {
                          HarmonySkeletonBlock({ blockWidth: 44, blockHeight: 16, cornerRadius: 5 })
                          HarmonySkeletonBlock({ blockWidth: 38, blockHeight: 11.5, cornerRadius: 4, tone: 'subtle' })
                        }
                        .layoutWeight(1)
                        .padding({ top: 10, bottom: 10, left: 8, right: 8 })
                        .borderRadius(14)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                        .alignItems(HorizontalAlign.Center)
                      }, (idx: number) => `sub_fstat_sk_${idx}`)
                    }
                    .width('100%')
                  }
                }

                // 快捷操作行：无需退回列表即可编辑规则、搜索、切换状态或取消订阅
                if (this.filesTargetSub) {
                  Scroll() {
                    Row({ space: 8 }) {
                      NativeAdaptivePill({
                        title: '编辑规则',
                        onTap: () => {
                          const target = this.filesTargetSub;
                          if (!target) { return; }
                          this.showFilesSheet = false;
                          setTimeout(() => {
                            this.openEditor(target.type, target.id);
                          }, 120);
                        }
                      })
                      if (this.resourceSearchEnable) {
                        NativeAdaptivePill({
                          title: this.searchingSubId === this.filesTargetSub.id ? '搜索中…' : '立即搜索',
                          onTap: () => {
                            if (this.filesTargetSub) {
                              this.triggerSubSearch(this.filesTargetSub);
                            }
                          }
                        })
                      }
                      NativeAdaptivePill({
                        title: (this.filesInfo?.subscribe ?? this.filesTargetSub)!.state === 'S' ? '恢复订阅' : '暂停订阅',
                        onTap: async () => {
                          const target = this.filesInfo?.subscribe ?? this.filesTargetSub;
                          if (!target) { return; }
                          await MoviePilotRepository.shared().toggleSubscribeState(target);
                          await Promise.all([this.reloadFilesSheet(target.id), this.loadSubscriptions()]);
                        }
                      })
                      NativeAdaptivePill({
                        title: '刷新文件',
                        onTap: () => {
                          if (this.filesTargetSub) {
                            this.reloadFilesSheet(this.filesTargetSub.id);
                          }
                        }
                      })
                    }
                  }
                  .scrollable(ScrollDirection.Horizontal)
                  .align(Alignment.Start)
                  .scrollBar(BarState.Off)
                  .width('100%')
                }
              }
              .width('100%')
            }
          }

          // 2. 模式切换（下载文件 / 媒体库文件）与状态筛选胶囊
          if (this.resourceSearchEnable) {
            HarmonySegmentedSwitch({
              options: this.filesInfo
                ? [`下载文件 (${this.totalDownloadFileCount()})`, `媒体库文件 (${this.totalLibraryFileCount()})`]
                : ['下载文件', '媒体库文件'],
              selectedIndex: this.filesModeIdx,
              onSelect: (idx: number) => { this.filesModeIdx = idx; }
            })
          }
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.resourceSearchEnable ? ['全部', '已入库', '已下载', '待入库'] : ['全部', '已入库', '待入库'], (st: string) => {
                NativeAdaptivePill({
                  title: (this.loadingFiles && !this.filesInfo) ? st : `${st} ${this.countEpisodesByFileStatus(st)}`,
                  selected: (!this.resourceSearchEnable && this.filesStatusFilter === '已下载' ? '全部' : this.filesStatusFilter) === st,
                  onTap: () => { this.filesStatusFilter = st; }
                })
              }, (st: string) => `file_st_${st}_${(this.loadingFiles && !this.filesInfo) ? 'ld' : this.countEpisodesByFileStatus(st)}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')

          // 3. 分集/正片文件明细卡片列表
          if (this.loadingFiles && !this.filesInfo) {
            HarmonySubscribeFilesSheetSkeleton({
              showStatTiles: false,
              episodeCount: 3
            })
          } else if (!this.filesInfo) {
            CinematicPanel({ panelPadding: 20, cornerRadius: 18 }) {
              Column({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.folder'))
                  .fontSize(34)
                  .fontColor([mpSecondaryText(this.isDark)])
                Text('暂时无法加载订阅关联文件')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
                Text('请检查网络连接或点击重试')
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
                NativeAdaptivePill({
                  title: '重新加载',
                  selected: true,
                  onTap: () => {
                    if (this.filesTargetSub) {
                      this.reloadFilesSheet(this.filesTargetSub.id);
                    }
                  }
                })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
            }
          } else if (this.filteredFileEpisodes().length === 0) {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(34)
                .fontColor([mpSecondaryText(this.isDark)])
              Text('暂无符合筛选条件的关联文件记录')
                .fontSize(14)
                .fontColor(mpSecondaryText(this.isDark))
            }
            .width('100%')
            .padding({ top: 28, bottom: 28 })
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.filteredFileEpisodes(), (ep: MpSubscribeEpisodeFiles) => {
              CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
                Column({ space: 10 }) {
                  Row({ space: 10 }) {
                    if (ep.backdropUrl.length > 0) {
                      MpRemoteImage({
                        src: ep.backdropUrl,
                        imgWidth: 72,
                        imgHeight: 42,
                        imgRadius: 8,
                        placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                      })
                    }
                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        NativeAdaptiveBadge({
                          text: ep.episodeKey === '0' ? '正片' : `E${String(ep.episodeNumber).padStart(2, '0')}`,
                          tintHex: this.accentHex,
                          filled: true
                        })
                        Text(ep.title || (ep.episodeKey === '0' ? '电影正片' : `第 ${ep.episodeNumber} 集`))
                          .fontSize(15)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(mpPrimaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        NativeAdaptiveBadge({
                          text: this.episodeFileStatus(ep),
                          tintHex: this.episodeFileStatusTint(this.episodeFileStatus(ep))
                        })
                      }
                      .width('100%')

                      if (ep.description.length > 0) {
                        Text(ep.description)
                          .fontSize(12)
                          .lineHeight(16)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)

                  if (this.resourceSearchEnable && this.filesModeIdx === 0) {
                    if (ep.downloads.length > 0) {
                      ForEach(ep.downloads, (dl: MpSubscribeDownloadFile, dIdx: number) => {
                        this.downloadFileItemCardBuilder(dl)
                      }, (dl: MpSubscribeDownloadFile, dIdx: number) => `${ep.episodeKey}_dl_${dIdx}_${dl.hash}_${dl.filePath}`)
                    } else {
                      Text(ep.libraries.length > 0 ? '该条目已入库媒体库，可切换至「媒体库文件」查看或播放' : '暂无下载任务或历史记录')
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                        .width('100%')
                    }
                  } else {
                    if (ep.libraries.length > 0) {
                      ForEach(ep.libraries, (lib: MpSubscribeLibraryFile, lIdx: number) => {
                        this.libraryFileItemCardBuilder(lib, this.filesInfo?.subscribe ?? this.filesTargetSub)
                      }, (lib: MpSubscribeLibraryFile, lIdx: number) => `${ep.episodeKey}_lib_${lIdx}_${lib.itemId}_${lib.filePath}`)
                    } else {
                      Text(this.resourceSearchEnable && ep.downloads.length > 0 ? '已有下载文件记录，等待整理入库' : '尚未入库媒体库')
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                        .width('100%')
                    }
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
            }, (ep: MpSubscribeEpisodeFiles) => `${ep.episodeKey}_${this.filesModeIdx}_${ep.downloads.length}_${ep.libraries.length}`)
          }
        }
        .padding({ bottom: 32 })
        .width('100%')
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .height('100%')
      .width('100%')
      }
      .onRefreshing(() => {
        if (this.filesTargetSub) {
          this.reloadFilesSheet(this.filesTargetSub.id).finally(() => {
            this.refreshingFiles = false;
          });
        } else {
          this.refreshingFiles = false;
        }
      })
      .layoutWeight(1)
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  @Builder
  deleteConfirmSheetBuilder() {
    Scroll() {
      Column({ space: 16 }) {
        Text('确认删除订阅')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .width('100%')
        Text(`确定要删除订阅「${this.confirmDeleteSub?.name ?? ''}」吗？此操作无法撤销。`)
          .fontSize(14)
          .fontColor(mpSecondaryText(this.isDark))
          .width('100%')
        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1).height(46).borderRadius(23)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .fontColor(mpPrimaryText(this.isDark))
            .onClick(() => { this.showDeleteConfirm = false; })
          Button('确认删除')
            .layoutWeight(1).height(46).borderRadius(23)
            .backgroundColor('#E84855')
            .fontColor(Color.White)
            .fontWeight(FontWeight.Bold)
            .onClick(async () => {
              const target = this.confirmDeleteSub;
              this.showDeleteConfirm = false;
              if (target) {
                const ok = await MoviePilotRepository.shared().deleteSubscribe(target.id);
                this.feedbackMsg = ok ? `已删除订阅「${target.name}」` : '删除失败';
                await this.loadSubscriptions();
              }
            })
        }.width('100%')
      }
      .padding(22)
      .width('100%')
    }
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  forkConfirmSheetBuilder() {
    Scroll() {
      Column({ space: 16 }) {
        Text(harmonyText(this.locale, this.getUIContext(), '复用订阅'))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .width('100%')
        Text(harmonyText(this.locale, this.getUIContext(), '将「%@」的过滤规则添加到我的订阅列表吗？', this.pendingForkShare ? (this.pendingForkShare.shareTitle || this.pendingForkShare.name) : ''))
          .fontSize(14)
          .fontColor(mpSecondaryText(this.isDark))
          .width('100%')
        Row({ space: 12 }) {
          Button(harmonyText(this.locale, this.getUIContext(), '取消'))
            .layoutWeight(1).height(46).borderRadius(23)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .fontColor(mpPrimaryText(this.isDark))
            .onClick(() => { this.showForkConfirm = false; })
          Button(harmonyText(this.locale, this.getUIContext(), '确认复用'))
            .layoutWeight(1).height(46).borderRadius(23)
            .backgroundColor(this.accentHex)
            .fontColor(mpOnAccentText(this.accentHex))
            .fontWeight(FontWeight.Bold)
            .onClick(() => {
              const target = this.pendingForkShare;
              this.showForkConfirm = false;
              if (target) {
                this.handleForkShare(target);
              }
            })
        }.width('100%')
      }
      .padding(22)
      .width('100%')
    }
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  /** 在既有订阅页面胶囊样式中展示当前排序、类型与评分。 */
  @Builder
  popularFiltersBar() {
    Scroll() {
      Row({ space: 8 }) {
        this.popularFilterPill('sort')
        this.popularFilterPill('genre')
        this.popularFilterPill('rating')
      }
      .padding({ left: 16, right: 16 })
    }
    .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
    .scrollBar(BarState.Off)
    .align(Alignment.Start)
    .width('100%')
    .height(38)
  }

  /** 从当前分区的响应式筛选值绘制胶囊，点击后使用原生菜单。 */
  @Builder
  popularFilterPill(kind: string) {
    Row({ space: 5 }) {
      Text(this.popularFilterTitle(kind, this.squareModeIndex === 1,
        this.squareModeIndex === 0 ? this.popularMovieFilters : this.popularTvFilters, this.locale))
        .fontSize(13).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
        .maxLines(1)
      SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(12).fontColor([mpSecondaryText(this.isDark)])
    }
    .padding({ left: 12, right: 10 })
    .height(34)
    .borderRadius(17)
    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
    .bindMenu(this.popularFilterMenu(kind))
  }

  /** 按筛选字段选择排序、媒体类型或评分菜单。 */
  private popularFilterOptions(kind: string, television: boolean): PopularSubscriptionOption[] {
    if (kind === 'sort') { return POPULAR_SORTS; }
    if (kind === 'genre') { return television ? POPULAR_TV_GENRES : POPULAR_MOVIE_GENRES; }
    return POPULAR_RATINGS;
  }

  /** 每个筛选值使用与菜单一致的字符串标识。 */
  private popularFilterValue(kind: string, filters: MpPopularSubscriptionFilters): string {
    if (kind === 'sort') { return filters.sort; }
    return String(kind === 'genre' ? filters.genreId : filters.minRating);
  }

  /** 根据当前分区和筛选取出与菜单一致的可读标题。 */
  private popularFilterTitle(kind: string, television: boolean, filters: MpPopularSubscriptionFilters,
    locale: string): string {
    const selection = this.popularFilterValue(kind, filters);
    const option = this.popularFilterOptions(kind, television)
      .find((candidate: PopularSubscriptionOption): boolean => candidate.value === selection);
    return option ? this.popularOptionTitle(kind, option, locale) : '';
  }

  /** 评分按数字格式化，其余选项保持协议值与固定文案分离。 */
  private popularOptionTitle(kind: string, option: PopularSubscriptionOption, locale: string): string {
    if (kind === 'rating' && option.value !== '0') {
      return harmonyText(locale, this.getUIContext(), '评分 ≥ %d', Number(option.value));
    }
    return harmonyText(locale, this.getUIContext(), option.label);
  }

  /** 原生系统菜单标记已选项目，选择后重新读取榜单。 */
  @Builder
  popularFilterMenu(kind: string) {
    Menu() {
      ForEach(this.popularFilterOptions(kind, this.squareModeIndex === 1), (option: PopularSubscriptionOption) => {
        MenuItem({
          content: option.value === this.popularFilterValue(kind,
            this.squareModeIndex === 0 ? this.popularMovieFilters : this.popularTvFilters)
            ? '✓ ' + this.popularOptionTitle(kind, option, this.locale) : this.popularOptionTitle(kind, option, this.locale)
        })
          .onClick(() => { this.changePopularFilter(kind, option.value); })
      }, (option: PopularSubscriptionOption): string => option.value)
    }
  }

  /** 显示海报、加载状态与原页重试，并让下拉刷新重新从第一页读取。 */
  @Builder
  popularRecommendations() {
    this.popularFiltersBar()
    if (this.loadingPopular && this.popularItems.length === 0) {
      HarmonyPosterGridSkeleton({ fillViewport: true, bottomPadding: this.showBack ? 40 : 128 })
    } else {
      if (this.popularItems.length > 0 || this.popularHasMore) {
        Refresh({ refreshing: $$this.refreshingPopular }) {
          this.popularGrid()
        }
        .onRefreshing(() => { this.loadPopularPage(true); })
        .layoutWeight(1)
      } else {
        Refresh({ refreshing: $$this.refreshingPopular }) {
          Scroll() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.flame')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              Text(harmonyText(this.locale, this.getUIContext(), this.failedPopularPage === 1 ? '暂时无法载入热门推荐' : '暂无热门推荐'))
                .fontSize(14).fontColor(mpSecondaryText(this.isDark))
              if (this.failedPopularPage === 1) {
                NativeAdaptivePill({ title: harmonyText(this.locale, this.getUIContext(), '重试'),
                  onTap: () => { this.loadPopularPage(true); } })
              }
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        }
        .onRefreshing(() => { this.loadPopularPage(true); })
        .layoutWeight(1)
      }
    }
  }

  /** 末尾只显示读取状态或失败后的手动重试。 */
  @Builder
  private communityPageFooter(popular: boolean) {
    Row() {
      if (popular ? this.loadingMorePopular : this.loadingMoreShares) {
        LoadingProgress().width(24).height(24).color(this.accentHex)
      } else if ((popular ? this.failedPopularPage : this.failedSharePage) > 0) {
        NativeAdaptivePill({
          title: harmonyText(this.locale, this.getUIContext(),
            (popular ? this.failedPopularPage : this.failedSharePage) === 1 ? '重试' : '读取失败，重试'),
          onTap: () => {
            if (popular) { this.loadPopularPage(this.failedPopularPage === 1, false, true); }
            else { this.loadSharePage(this.failedSharePage === 1, true); }
          }
        })
      } else {
        Blank().height(1)
      }
    }.width('100%').justifyContent(FlexAlign.Center)
  }

  /** 沿用热门海报网格和媒体详情跳转，使用后端热度与媒体季标识。 */
  @Builder
  popularGrid() {
    Grid(this.popularGridScroller) {
      ForEach(this.popularItems, (item: MpPopularSubscription) => {
        GridItem() {
          Column({ space: 6 }) {
            Stack({ alignContent: Alignment.TopEnd }) {
              if (item.media.posterUrl.length > 0) {
                MpRemoteImage({
                  src: item.media.posterUrl,
                  imgWidth: '100%',
                  imgAspectRatio: 0.67,
                  imgRadius: 12,
                  placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                })
              } else {
                Column()
                  .width('100%')
                  .aspectRatio(0.67)
                  .borderRadius(12)
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              }
              if (item.media.vote > 0) {
                Text(item.media.vote.toFixed(1))
                  .fontSize(10)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Color.White)
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(8)
                  .backgroundColor('#B810141E')
                  .margin(5)
              }
            }
            Text(item.media.title)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            if (item.media.year.length > 0 || item.popularity > 0) {
              Row({ space: 4 }) {
                Text(item.media.year).fontSize(11).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                if (item.popularity > 0) {
                  SymbolGlyph($r('sys.symbol.flame')).fontSize(12).fontColor(['#F29B38'])
                  Text(String(item.popularity)).fontSize(11).fontColor('#F29B38').maxLines(1)
                }
              }
              .width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start)
          .onClick(() => this.onOpenMedia(item.media))
        }
      }, (item: MpPopularSubscription): string => item.key)
      if (!this.loadingPopular && (this.popularHasMore || this.failedPopularPage > 0)) {
        ForEach([this.nextPopularPage], (page: number) => {
          GridItem() { this.communityPageFooter(true) }
            .columnStart(0).columnEnd(HarmonyAdaptiveLayout.posterGridColumns(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)) - 1)
            .onVisibleAreaChange([0.5], (visible: boolean) => {
              if (visible && page === this.nextPopularPage) { this.loadPopularPage(false); }
            })
        }, (page: number): string => `popular-page-${page}`)
      }
    }
    .columnsTemplate(this.posterColumnsTemplate())
    .columnsGap(10)
    .rowsGap(14)
    .padding({ left: 16, right: 16, top: 6, bottom: 120 })
    .scrollBar(BarState.Off)
    .height('100%')
    .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
      if (this.showBack) {
        HarmonyBottomNavScrollBridge.reportScrollDelta(
          'subscribe_square',
          scrollOffset,
          scrollState === ScrollState.Scroll,
          scrollState === ScrollState.Fling
        );
      }
    })
    .onReachStart(() => {
      if (this.showBack) {
        HarmonyBottomNavScrollBridge.reportReachBoundary('subscribe_square', 'start');
      }
    })
    .onReachEnd(() => {
      if (this.showBack) {
        HarmonyBottomNavScrollBridge.reportReachBoundary('subscribe_square', 'end');
      }
      this.loadPopularPage(false);
    })
  }

  /** 订阅入口与深链共享可翻周的日历，并沿用同一个媒体详情跳转。 */
  @Builder
  calendarListBuilder() {
    HarmonySubscribeCalendar({
      refreshRevision: this.calendarRefreshRevision,
      bottomPadding: 120,
      onOpenSubscription: (subscription: MpSubscribeItem) => this.openSubMediaDetail(subscription)
    })
    .layoutWeight(1)
  }

  @Builder
  subscribeHistoryBuilder() {
    Column({ space: 10 }) {
      Column() {
        HarmonySegmentedSwitch({
          options: ['电影', '电视剧', '音乐'].filter((type: string) => this.musicEnabled || MoviePilotRepository.allowsMediaType(type)),
          selectedIndex: this.historyTypeIndex,
          onSelect: (idx: number) => {
            if (this.historyTypeIndex !== idx) {
              this.historyTypeIndex = idx;
              this.reloadHistoryFirstPage();
            }
          }
        })
      }
      .padding({ left: 16, right: 16, top: 2 })

      if (this.loadingHistory && this.historyItems.length === 0) {
        HarmonyPosterRowCardGridSkeleton({
          variant: 'subscribe',
          fillViewport: true,
          bottomPadding: 44
        })
      } else if (this.historyLoadFailed && this.historyItems.length === 0) {
        Refresh({ refreshing: $$this.refreshingHistory }) {
          Scroll() {
            Column({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.clock')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              Text('暂时无法载入订阅历史').fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              Text('请检查网络连接或点击重试').fontSize(12).fontColor(mpSecondaryText(this.isDark))
              NativeAdaptivePill({
                title: '重试',
                selected: true,
                onTap: () => { this.reloadHistoryFirstPage(); }
              })
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        }
        .onRefreshing(() => {
          this.reloadHistoryFirstPage().finally(() => {
            this.refreshingHistory = false;
          });
        })
        .layoutWeight(1)
      } else if (this.historyItems.length === 0) {
        Refresh({ refreshing: $$this.refreshingHistory }) {
          Scroll() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.clock')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              Text('没有已完成的订阅').fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              Text('完成的订阅会显示在这里').fontSize(12).fontColor(mpSecondaryText(this.isDark))
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        }
        .onRefreshing(() => {
          this.reloadHistoryFirstPage().finally(() => {
            this.refreshingHistory = false;
          });
        })
        .layoutWeight(1)
      } else {
        Refresh({ refreshing: $$this.refreshingHistory }) {
          Grid() {
          ForEach(this.historyItems, (sub: MpSubscribeItem) => {
            GridItem() {
              Column() {
                CinematicPanel({ panelPadding: 13, cornerRadius: 18, interactive: true }) {
                  Row({ space: 12 }) {
                    Column() {
                      if (sub.posterUrl.length > 0) {
                        MpRemoteImage({
                          src: sub.posterUrl,
                          imgWidth: 68,
                          imgHeight: sub.type === '音乐' ? 68 : 102,
                          imgRadius: 11,
                          placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                        })
                      } else {
                        Column()
                          .width(68)
                          .height(sub.type === '音乐' ? 68 : 102)
                          .borderRadius(11)
                          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                      }
                    }

                    Column({ space: 6 }) {
                      Row({ space: 8 }) {
                        Text(sub.name)
                          .fontSize(16)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(mpPrimaryText(this.isDark))
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        if (sub.type === '电视剧' && sub.hasSeason !== false && sub.season >= 0) {
                          NativeAdaptiveBadge({
                            text: `第 ${sub.season} 季`,
                            tintHex: this.accentHex
                          })
                        }
                      }
                      .width('100%')

                      Row({ space: 6 }) {
                        Text(`${sub.date && sub.date.length > 0 ? sub.date : ''}${(sub.date && sub.date.length > 0 && sub.year.length > 0) ? ' · ' : ''}${sub.year}`)
                          .fontSize(12)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        if (sub.vote > 0) {
                          Text(`★ ${sub.vote.toFixed(1)}`)
                            .fontSize(12)
                            .fontWeight(FontWeight.Medium)
                            .fontColor('#F2B830')
                        }
                      }
                      .width('100%')

                      if (sub.description && sub.description.length > 0) {
                        Text(sub.description)
                          .fontSize(12)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                      }

                      Row({ space: 8 }) {
                        Row({ space: 5 }) {
                          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                            .fontSize(12)
                            .fontColor([this.accentHex])
                          Text(this.reSubscribingId === sub.id ? '重新订阅中…' : '重新订阅')
                            .fontSize(12)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(mpPrimaryText(this.isDark))
                        }
                        .padding({ left: 11, right: 12, top: 6, bottom: 6 })
                        .borderRadius(16)
                        .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '26' : '16'))
                        .opacity(this.reSubscribingId !== -1 ? 0.6 : 1)
                        .accessibilityText(`重新订阅 ${sub.name}`)
                        .onClick(() => {
                          this.handleReSubscribeHistory(sub);
                        })

                        Blank().layoutWeight(1)

                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.trash'))
                            .fontSize(15)
                            .fontColor(['#FF453A'])
                        }
                        .width(34)
                        .height(34)
                        .responseRegion({ x: -5, y: -5, width: 44, height: 44 })
                        .backgroundColor(HarmonyAppearanceStore.withAlpha('#FF453A', this.isDark ? '26' : '16'))
                        .accessibilityText(`删除订阅历史 ${sub.name}`)
                        .onClick(() => {
                          this.confirmDeleteHistoryItem(sub);
                        })
                      }
                      .width('100%')
                      .padding({ top: 2 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .onClick(() => {
                if (sub.type !== '音乐') {
                  this.openSubMediaDetail(sub);
                }
              })
            }
          }, (sub: MpSubscribeItem) => `hist_${this.historyTypeIndex}_${sub.id}`)
        }
        .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
        .columnsGap(12)
        .rowsGap(12)
        .padding({ left: 16, right: 16, top: 4, bottom: 112 })
        .scrollBar(BarState.Off)
        .width('100%')
        .height('100%')
        .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
          if (this.showBack) {
            HarmonyBottomNavScrollBridge.reportScrollDelta(
              'subscribe_history',
              scrollOffset,
              scrollState === ScrollState.Scroll,
              scrollState === ScrollState.Fling
            );
          }
        })
        .onReachStart(() => {
          if (this.showBack) {
            HarmonyBottomNavScrollBridge.reportReachBoundary('subscribe_history', 'start');
          }
        })
        .onReachEnd(() => {
          if (this.showBack) {
            HarmonyBottomNavScrollBridge.reportReachBoundary('subscribe_history', 'end');
          }
          this.loadMoreHistoryIfNeeded();
        })
        }
        .onRefreshing(() => {
          this.reloadHistoryFirstPage().finally(() => {
            this.refreshingHistory = false;
          });
        })
        .layoutWeight(1)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  historyDeleteConfirmSheetBuilder() {
    Column({ space: 16 }) {
      HarmonySheetHeader({
        title: '删除订阅历史',
        cancelText: '关闭',
        onCancel: () => {
          this.showHistoryDeleteConfirm = false;
          this.confirmDeleteHistorySub = null;
        }
      })

      Text(`确认删除「${this.confirmDeleteHistorySub ? this.confirmDeleteHistorySub.name : ''}」的订阅历史记录吗？`)
        .fontSize(14)
        .fontColor(mpSecondaryText(this.isDark))
        .width('100%')

      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .height(42)
          .fontSize(14)
          .fontColor(mpPrimaryText(this.isDark))
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .onClick(() => {
            this.showHistoryDeleteConfirm = false;
            this.confirmDeleteHistorySub = null;
          })

        Button('删除')
          .layoutWeight(1)
          .height(42)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .backgroundColor('#FF453A')
          .onClick(() => {
            this.confirmDeleteHistoryAction();
          })
      }
      .width('100%')
    }
    .padding({ left: 20, right: 20, top: 14, bottom: 28 })
    .width('100%')
  }

  /** 按入口组装订阅页面，并在广场分区间切换原生内容。 */
  build() {
    Stack({ alignContent: Alignment.Bottom }) {
    Column({ space: 10 }) {
      if (this.showBack) {
        NativeBackHeader({
          title: this.initialMode === 'calendar'
            ? '追剧日历'
            : (this.initialMode === 'square'
              ? '订阅广场'
              : (this.initialMode === 'history'
                ? '订阅历史'
                : (this.loading && this.items.length === 0 ? this.initialTitle : `${this.initialTitle} (${this.subTotal})`))),
          onBack: () => this.onBack()
        })
      } else {
        HarmonyPageHeader({
          title: harmonyText(this.locale, this.getUIContext(), '订阅'),
          centerTitle: true,
          leadingPrimarySymbol: this.canCalendar ? 'sys.symbol.calendar' : '',
          leadingPrimaryAccessibility: '追剧日历',
          leadingSecondarySymbol: this.canShare ? 'sys.symbol.flame' : '',
          leadingSecondaryAccessibility: '订阅广场',
          primarySymbol: 'sys.symbol.clock',
          primaryAccessibility: '订阅历史',
          onLeadingPrimaryClick: () => {
            this.onOpenCalendar();
          },
          onLeadingSecondaryClick: () => {
            this.onOpenSquare();
          },
          onPrimaryClick: () => {
            const ht = (this.filter === '电视剧' || this.filter === '音乐') ? this.filter : '电影';
            this.onOpenHistory(ht);
          }
        })
      }

      if (this.feedbackMsg.length > 0) {
        Text(this.feedbackMsg)
          .fontSize(12)
          .fontColor('#34C759')
          .padding({ left: 16, right: 16 })
          .width('100%')
      }

      if (this.initialMode === 'calendar') {
        this.calendarListBuilder()
      } else if (this.initialMode === 'history') {
        this.subscribeHistoryBuilder()
      } else {

        if (this.mainTabIndex === 0) {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(['全部', '电影', '电视剧', '音乐'].filter((type: string) => this.musicEnabled || MoviePilotRepository.allowsMediaType(type)), (tab: string) => {
                NativeAdaptivePill({
                  title: (this.loading && this.items.length === 0 && this.subTypeCounts.all === 0) ? tab : `${tab} ${this.countByType(tab)}`,
                  selected: this.filter === tab,
                  onTap: () => {
                    if (this.filter !== tab) {
                      this.filter = tab;
                      this.selectedIds = [];
                      if (this.isSortMode && subscribeOrderConfigKey(tab) === null) {
                        this.isSortMode = false;
                      }
                      this.loadSubscriptions();
                    }
                  }
                })
              }, (tab: string) => `${tab}_${(this.loading && this.items.length === 0 && this.subTypeCounts.all === 0) ? 'ld' : this.countByType(tab)}`)
            }
            .padding({ left: 16, right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')

          Row({ space: 8 }) {
            TextInput({ placeholder: '搜索我的订阅（服务端全量）', text: this.subscriptionQuery })
              .layoutWeight(1)
              .cancelButton({ style: CancelButtonStyle.INPUT })
              .onChange((value: string) => { this.onSubscriptionQueryChanged(value); })
            Button() {
              SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
                .fontSize(18)
                .fontColor([this.statusFilter !== 'all' ? this.accentHex : mpPrimaryText(this.isDark)])
            }
            .width(38)
            .height(38)
            .borderRadius(19)
            .backgroundColor(this.statusFilter !== 'all'
              ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '33' : '22')
              : HarmonyThemeColors.chipFill(this.isDark))
            .accessibilityText('状态筛选')
            .bindMenu(this.subscribeStatusMenuBuilder())

            Button() {
              SymbolGlyph($r('sys.symbol.sort'))
                .fontSize(18)
                .fontColor([this.effectiveSortMode() !== 'date'
                  ? this.accentHex
                  : mpPrimaryText(this.isDark)])
            }
            .width(38)
            .height(38)
            .borderRadius(19)
            .backgroundColor(this.effectiveSortMode() !== 'date'
              ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '33' : '22')
              : HarmonyThemeColors.chipFill(this.isDark))
            .accessibilityText('排序方式')
            .bindMenu(this.subscribeSortMenuBuilder())

            if (this.canEnterSortMode() || this.isSortMode) {
              Button() {
                SymbolGlyph($r('sys.symbol.arrow_up_circle'))
                  .fontSize(17)
                  .fontColor([this.isSortMode ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark)])
              }
              .width(38)
              .height(38)
              .borderRadius(19)
              .backgroundColor(this.isSortMode ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
              .accessibilityText(this.isSortMode ? '退出排序模式' : '排序模式')
              .onClick(() => { this.toggleSortMode(); })
            }

            Button() {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                .fontSize(18)
                .fontColor([this.isBatchMode ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark)])
            }
            .width(38)
            .height(38)
            .borderRadius(19)
            .backgroundColor(this.isBatchMode ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
            .accessibilityText(this.isBatchMode ? '退出多选模式' : '多选模式')
            .onClick(() => { this.toggleBatchMode(); })
          }
          .width('100%')
          .padding({ left: 16, right: 16 })
          .alignItems(VerticalAlign.Center)

          if (this.isSortMode) {
            Row({ space: 8 }) {
              Text('排序模式：点击上下箭头调整顺序，自动保存并保留未加载页顺序')
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
                .layoutWeight(1)
              NativeAdaptivePill({
                title: '完成',
                selected: true,
                onTap: () => { this.isSortMode = false; }
              })
            }
            .width('100%')
            .padding({ left: 16, right: 16 })
          }

          if (this.loading && this.items.length === 0) {
            HarmonyPosterRowCardGridSkeleton({
              variant: 'subscribe',
              fillViewport: true,
              bottomPadding: this.showBack ? 40 : 128
            })
          } else if (this.items.length === 0) {
            Refresh({ refreshing: $$this.refreshing }) {
              Scroll() {
                Column({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.bookmark')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
                  Text(this.subLoadFailed ? '订阅加载失败，请重试' : '暂无匹配的订阅条目')
                    .fontSize(14).fontColor(mpSecondaryText(this.isDark))
                  if (this.subLoadFailed) {
                    NativeAdaptivePill({
                      title: '重试',
                      onTap: () => { this.loadSubscriptions(true); }
                    })
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: '100%' })
                .justifyContent(FlexAlign.Center)
              }
              .width('100%')
              .height('100%')
              .scrollBar(BarState.Off)
            }
            .onRefreshing(() => { this.refreshSubscriptions(); })
            .layoutWeight(1)
          } else {
            Refresh({ refreshing: $$this.refreshing }) {
            Grid(this.mineGridScroller) {
              ForEach(this.items, (sub: MpSubscribeItem, index: number) => {
                GridItem() {
                  Stack({ alignContent: Alignment.TopEnd }) {
                    HarmonySubscribeRowCard({
                      sub: sub,
                      airRefreshToken: this.airRefreshToken,
                      hideStatusBadge: this.isBatchMode || this.isSortMode,
                      showMoreButton: !this.isBatchMode && !this.isSortMode
                    })
                    .width('100%')
                    .border({
                      width: this.isBatchMode && this.isSubSelected(sub.id) ? 2 : 0,
                      color: this.accentHex
                    })
                    .borderRadius(18)
                    .onClick(() => {
                      if (this.isBatchMode) {
                        this.toggleSelectSub(sub.id);
                      } else if (!this.isSortMode) {
                        this.openFilesSheet(sub);
                      }
                    })
                    .bindContextMenu(this.subscribeCardMenuBuilder(sub), ResponseType.LongPress)

                    if (this.isBatchMode) {
                      Row() {
                        SymbolGlyph($r(this.isSubSelected(sub.id) ? 'sys.symbol.checkmark_circle_fill' : 'sys.symbol.circle'))
                          .fontSize(22)
                          .fontColor([this.isSubSelected(sub.id) ? this.accentHex : '#CCFFFFFF'])
                      }
                      .padding(8)
                      .onClick(() => { this.toggleSelectSub(sub.id); })
                    } else if (this.isSortMode) {
                      Row({ space: 6 }) {
                        Text(`#${index + 1}`)
                          .fontSize(11)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(Color.White)
                          .padding({ left: 6, right: 6, top: 3, bottom: 3 })
                          .borderRadius(8)
                          .backgroundColor('#AA000000')
                        Button() {
                          SymbolGlyph($r('sys.symbol.chevron_up'))
                            .fontSize(16)
                            .fontColor([Color.White])
                        }
                        .width(44)
                        .height(44)
                        .borderRadius(22)
                        .backgroundColor('#AA000000')
                        .enabled(index > 0 && !this.isSavingOrder)
                        .opacity(index > 0 ? 1 : 0.4)
                        .accessibilityText('前移 ' + sub.name)
                        .onClick(() => { this.moveSubscriptionInSortMode(index, -1); })
                        Button() {
                          SymbolGlyph($r('sys.symbol.chevron_down'))
                            .fontSize(16)
                            .fontColor([Color.White])
                        }
                        .width(44)
                        .height(44)
                        .borderRadius(22)
                        .backgroundColor('#AA000000')
                        .enabled(index < this.items.length - 1 && !this.isSavingOrder)
                        .opacity(index < this.items.length - 1 ? 1 : 0.4)
                        .accessibilityText('后移 ' + sub.name)
                        .onClick(() => { this.moveSubscriptionInSortMode(index, 1); })
                      }
                      .padding(6)
                    } else {
                      Button({ type: ButtonType.Circle }) {
                        SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
                          .fontSize(14)
                          .fontColor(['#F8FAFC'])
                      }
                      .width(30)
                      .height(30)
                      .margin({ top: 10, right: 10 })
                      .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
                      .backgroundColor('#8F0A0F18')
                      .border({ width: 0.75, color: '#38FFFFFF' })
                      .accessibilityText('更多操作 ' + sub.name)
                      .bindMenu(this.subscribeCardMenuBuilder(sub))
                    }
                  }.width('100%')
                }
              }, (sub: MpSubscribeItem, index: number) => `${sub.id}_${this.isSortMode ? index : 0}_${this.isBatchMode && this.isSubSelected(sub.id) ? 1 : 0}_${sub.state}_${sub.season}_${sub.hasSeason ? 1 : 0}_${sub.totalEpisode}_${sub.lackEpisode}_${sub.completedEpisode ?? -1}_${sub.startEpisode ?? 0}_${sub.bestVersion ? 1 : 0}_${sub.episodeGroup ?? ''}_${sub.posterUrl}_${sub.backdropUrl}_${(sub.note ?? []).join(',')}`)

              if (!this.loading && (this.subHasMore || this.subLoadingMore || this.subLoadFailed)) {
                ForEach([this.subPage], (sentinelPage: number) => {
                  GridItem() {
                    Row() {
                      if (this.subLoadingMore) {
                        LoadingProgress().width(24).height(24).color(this.accentHex)
                      } else if (this.subLoadFailed) {
                        NativeAdaptivePill({
                          title: '加载失败，点击重试',
                          onTap: () => { this.loadMoreSubscriptions(true); }
                        })
                      } else {
                        Blank().height(1)
                      }
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.Center)
                    .padding({ top: 8, bottom: 8 })
                  }
                  .columnStart(0)
                  .columnEnd(HarmonyAdaptiveLayout.cardGridColumns(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)) - 1)
                  .onVisibleAreaChange([0.0, 0.5], (visible: boolean) => {
                    if (visible && sentinelPage === this.subPage && this.subHasMore && !this.subLoadingMore && !this.subLoadFailed) {
                      this.loadMoreSubscriptions();
                    }
                  })
                }, (sentinelPage: number): string => `sub-sentinel-${sentinelPage}`)
              }
            }
            .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
            .columnsGap(12)
            .rowsGap(12)
            .padding({ left: 16, right: 16, top: 4, bottom: this.isBatchMode ? (this.showBack ? 112 : 192) : (this.showBack ? 40 : 128) })
            .scrollBar(BarState.Off)
            .onDidScroll(() => {
              if (!this.showBack) {
                const off = this.mineGridScroller.currentOffset();
                this.onNavScrollOffset(off ? off.yOffset : 0);
              }
            })
            .onScrollIndex((_first: number, last: number) => {
              if (this.subHasMore && !this.loading && !this.subLoadingMore && !this.subLoadFailed &&
                this.items.length > 0 && last >= this.items.length - 4) {
                this.loadMoreSubscriptions();
              }
            })
            .onReachEnd(() => { this.loadMoreSubscriptions(); })
            .height('100%')
            }
            .onRefreshing(() => { this.refreshSubscriptions(); })
            .layoutWeight(1)
          }
        } else if (this.mainTabIndex === 1) {
          Column() {
            HarmonySegmentedSwitch({
              options: [
                harmonyText(this.locale, this.getUIContext(), '热门电影'),
                harmonyText(this.locale, this.getUIContext(), '热门剧集'),
                harmonyText(this.locale, this.getUIContext(), '社区分享')
              ],
              selectedIndex: this.squareModeIndex,
              onSelect: (idx: number) => {
                if (idx !== this.squareModeIndex) {
                  this.squareModeIndex = idx;
                  this.loadSquareIfNeeded();
                }
              }
            })
          }
          .padding({ left: 16, right: 16, top: 2 })

          if (this.squareModeIndex === 2) {
            Row({ space: 8 }) {
              HarmonyFormSearchBar({
                value: this.shareDraft,
                placeholder: harmonyText(this.locale, this.getUIContext(), '搜索社区分享'),
                onChange: (value: string) => {
                  this.shareDraft = value;
                  if (value.length === 0 && this.shareLookup.length > 0) { this.loadSharePage(true); }
                },
                onSubmit: () => { this.loadSharePage(true); }
              }).layoutWeight(1)
              if (this.shareDraft.trim().length > 0) {
                NativeAdaptivePill({
                  title: harmonyText(this.locale, this.getUIContext(), '搜索'),
                  onTap: () => { this.loadSharePage(true); }
                })
              }
            }.padding({ left: 16, right: 16, top: 6 }).width('100%')
          }

          if (this.squareModeIndex !== 2) {
            this.popularRecommendations()
          } else if (this.loadingShares && this.shares.length === 0) {
            HarmonyPosterRowCardGridSkeleton({
              variant: 'share',
              fillViewport: true,
              bottomPadding: this.showBack ? 40 : 128
            })
          } else if (this.shares.length === 0) {
            Refresh({ refreshing: $$this.refreshingShares }) {
              Scroll() {
                Column({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.flame')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
                  Text(harmonyText(this.locale, this.getUIContext(),
                    this.failedSharePage === 1 ? '暂时无法载入订阅分享' : '暂无匹配的订阅分享'))
                    .fontSize(14).fontColor(mpSecondaryText(this.isDark))
                  if (this.failedSharePage === 1) {
                    NativeAdaptivePill({ title: harmonyText(this.locale, this.getUIContext(), '重试'), onTap: () => { this.loadSharePage(true); } })
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: '100%' })
                .justifyContent(FlexAlign.Center)
              }
              .width('100%')
              .height('100%')
              .scrollBar(BarState.Off)
            }
            .onRefreshing(() => {
              this.loadSharePage(true).finally(() => { this.refreshingShares = false; });
            })
            .layoutWeight(1)
          } else {
            Refresh({ refreshing: $$this.refreshingShares }) {
            Grid(this.shareGridScroller) {
              ForEach(this.shares, (sh: MpSubscribeShareItem) => {
                GridItem() {
                  Column() {
                    CinematicPanel({ panelPadding: 13, cornerRadius: 18, interactive: true }) {
                      Row({ space: 12 }) {
                        Column() {
                          if (sh.posterUrl.length > 0) {
                            MpRemoteImage({
                              src: sh.posterUrl,
                              imgWidth: 58,
                              imgHeight: 86,
                              imgRadius: 10,
                              placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                            })
                          } else {
                            Column()
                              .width(58)
                              .height(86)
                              .borderRadius(10)
                              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                          }
                        }

                        Column({ space: 6 }) {
                          Row({ space: 6 }) {
                            Text(sh.shareTitle || sh.name)
                              .fontSize(15)
                              .fontWeight(FontWeight.Bold)
                              .fontColor(mpPrimaryText(this.isDark))
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .layoutWeight(1)
                            if (sh.count > 0) {
                              Row({ space: 3 }) {
                                SymbolGlyph($r('sys.symbol.flame'))
                                  .fontSize(12)
                                  .fontColor(['#F29B38'])
                                Text(`${sh.count}`)
                                  .fontSize(11)
                                  .fontWeight(FontWeight.Medium)
                                  .fontColor('#F29B38')
                              }
                              .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                              .borderRadius(10)
                              .backgroundColor(HarmonyAppearanceStore.withAlpha('#F29B38', this.isDark ? '26' : '16'))
                              .accessibilityText(harmonyText(this.locale, this.getUIContext(), '复用 %@ 次', String(sh.count)))
                            }
                          }.width('100%')

                          if (sh.shareComment.length > 0) {
                            Text(sh.shareComment)
                              .fontSize(12)
                              .fontColor(mpSecondaryText(this.isDark))
                              .maxLines(2)
                              .width('100%')
                          }

                          if (extractShareRuleBadges(sh).length > 0) {
                            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                              ForEach(extractShareRuleBadges(sh), (badge: string) => {
                                NativeAdaptiveBadge({
                                  text: badge,
                                  tintHex: badge === '洗版' ? '#9333EA' : this.accentHex
                                })
                              }, (badge: string) => `sh_rule_${sh.id}_${badge}`)
                            }
                            .width('100%')
                          }

                          Row({ space: 8 }) {
                            Text(harmonyText(this.locale, this.getUIContext(), '分享者：%@', sh.shareUser) +
                              ' · ' + harmonyText(this.locale, this.getUIContext(), sh.type) + (sh.year ? ' · ' + sh.year : ''))
                              .fontSize(11)
                              .fontColor(mpSecondaryText(this.isDark))
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .layoutWeight(1)

                            Row({ space: 4 }) {
                              SymbolGlyph($r('sys.symbol.plus'))
                                .fontSize(12)
                                .fontColor([mpOnAccentText(this.accentHex)])
                              Text(harmonyText(this.locale, this.getUIContext(), this.forkingShareId === sh.id ? '复用中…' : '复用订阅'))
                                .fontSize(12)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(mpOnAccentText(this.accentHex))
                            }
                            .padding({ left: 10, right: 12, top: 5, bottom: 5 })
                            .borderRadius(14)
                            .backgroundColor(this.accentHex)
                            .opacity(this.forkingShareId === sh.id ? 0.6 : 1)
                            .onClick(() => {
                              this.confirmForkShareItem(sh);
                            })
                          }
                          .width('100%')
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)
                      }.width('100%')
                    }
                  }
                  .width('100%')
                }
              }, (sh: MpSubscribeShareItem) => String(sh.id))
              if (!this.loadingShares && (this.sharesHaveMore || this.failedSharePage > 0)) {
                ForEach([this.nextSharePage], (page: number) => {
                  GridItem() { this.communityPageFooter(false) }
                    .columnStart(0).columnEnd(HarmonyAdaptiveLayout.cardGridColumns(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)) - 1)
                    .onVisibleAreaChange([0.5], (visible: boolean) => {
                      if (visible && page === this.nextSharePage) { this.loadSharePage(false); }
                    })
                }, (page: number): string => `share-page-${page}`)
              }
            }
            .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
            .columnsGap(12)
            .rowsGap(10)
            .padding({ left: 16, right: 16, top: 6, bottom: 120 })
            .scrollBar(BarState.Off)
            .width('100%')
            .height('100%')
            .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
              if (this.showBack) {
                HarmonyBottomNavScrollBridge.reportScrollDelta(
                  'subscribe_square',
                  scrollOffset,
                  scrollState === ScrollState.Scroll,
                  scrollState === ScrollState.Fling
                );
              }
            })
            .onReachStart(() => {
              if (this.showBack) {
                HarmonyBottomNavScrollBridge.reportReachBoundary('subscribe_square', 'start');
              }
            })
            .onReachEnd(() => {
              if (this.showBack) {
                HarmonyBottomNavScrollBridge.reportReachBoundary('subscribe_square', 'end');
              }
              this.loadSharePage(false);
            })
            }
            .onRefreshing(() => {
              this.loadSharePage(true).finally(() => { this.refreshingShares = false; });
            })
            .layoutWeight(1)
          }
        } else {
          this.calendarListBuilder()
        }
      }

      Column().width(0).height(0).bindSheet($$this.showFilesSheet, this.filesSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp, false),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showEditor, this.editorSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onWillDismiss: (action: DismissSheetAction) => { this.handleEditorWillDismiss(action); },
        onDisappear: () => { this.finishEditing(); },
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showDeleteConfirm, this.deleteConfirmSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
          ? [SheetSize.LARGE]
          : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showForkConfirm, this.forkConfirmSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
          ? [SheetSize.LARGE]
          : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showHistoryDeleteConfirm, this.historyDeleteConfirmSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
          ? [SheetSize.LARGE]
          : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
    .height('100%')

    if (this.initialMode === 'mine' && this.mainTabIndex === 0 && this.isBatchMode) {
      Column() {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(`已选 ${this.selectedIds.length} 项`)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
            Blank()
            Button('全选')
              .height(34)
              .fontSize(12)
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .borderRadius(17)
              .padding({ left: 12, right: 12 })
              .enabled(this.items.length > 0 && !this.isBatchMutating)
              .opacity(this.items.length > 0 && !this.isBatchMutating ? 1 : 0.4)
              .onClick(() => { this.toggleSelectAllLoaded(); })
            Button('完成')
              .height(34)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpOnAccentText(this.accentHex))
              .backgroundColor(this.accentHex)
              .borderRadius(17)
              .padding({ left: 12, right: 12 })
              .onClick(() => { this.toggleBatchMode(); })
          }
          .width('100%')

          Row({ space: 8 }) {
            Button('启用')
              .layoutWeight(1)
              .height(38)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .borderRadius(19)
              .enabled(this.selectedIds.length > 0 && !this.isBatchMutating)
              .opacity(this.selectedIds.length > 0 && !this.isBatchMutating ? 1 : 0.4)
              .onClick(() => { this.batchUpdateSelectedState('R'); })
            Button('暂停')
              .layoutWeight(1)
              .height(38)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .borderRadius(19)
              .enabled(this.selectedIds.length > 0 && !this.isBatchMutating)
              .opacity(this.selectedIds.length > 0 && !this.isBatchMutating ? 1 : 0.4)
              .onClick(() => { this.batchUpdateSelectedState('S'); })
            Button('取消订阅')
              .layoutWeight(1)
              .height(38)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
              .backgroundColor('#E84855')
              .borderRadius(19)
              .enabled(this.selectedIds.length > 0 && !this.isBatchMutating)
              .opacity(this.selectedIds.length > 0 && !this.isBatchMutating ? 1 : 0.4)
              .onClick(() => { this.confirmBatchDeleteSelected(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .borderRadius(20)
        .backgroundColor(HarmonyThemeColors.cardElevated(this.isDark))
        .border({ width: 0.75, color: HarmonyThemeColors.borderSubtle(this.isDark) })
        .shadow({ radius: 18, color: this.isDark ? '#80000000' : '#26000000', offsetX: 0, offsetY: 6 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: this.showBack ? 18 : 98 })
    }
    }
    .width('100%')
    .height('100%')
  }
}

/** 进程内订阅海报主色缓存：直接复用首帧 PixelMap 抽样，列表滚动零重复解码与网络请求。 */
class HarmonySubscribePosterToneCache {
  private static readonly MAX_ENTRIES: number = 256;
  private static readonly MAX_BUFFER_BYTES: number = 4 * 1024 * 1024;
  private static cache: Map<string, SubscribePosterTone | null> = new Map<string, SubscribePosterTone | null>();
  private static inflight: Map<string, Promise<SubscribePosterTone | null>> = new Map<string, Promise<SubscribePosterTone | null>>();

  /** 同步命中主色缓存。 */
  static getCached(key: string): SubscribePosterTone | null | undefined {
    return HarmonySubscribePosterToneCache.cache.get(key);
  }

  /** 异步从已解码 PixelMap 采样主色并写入有界缓存。 */
  static async resolveFromPixelMap(key: string, pixelMap: image.PixelMap | null): Promise<SubscribePosterTone | null> {
    if (!key || !pixelMap) {
      return null;
    }
    const cached = HarmonySubscribePosterToneCache.cache.get(key);
    if (cached !== undefined) {
      return cached;
    }
    const pending = HarmonySubscribePosterToneCache.inflight.get(key);
    if (pending) {
      return pending;
    }
    const task = HarmonySubscribePosterToneCache.extractAsync(key, pixelMap);
    HarmonySubscribePosterToneCache.inflight.set(key, task);
    try {
      return await task;
    } finally {
      if (HarmonySubscribePosterToneCache.inflight.get(key) === task) {
        HarmonySubscribePosterToneCache.inflight.delete(key);
      }
    }
  }

  private static remember(key: string, tone: SubscribePosterTone | null): void {
    if (HarmonySubscribePosterToneCache.cache.has(key)) {
      HarmonySubscribePosterToneCache.cache.delete(key);
    }
    while (HarmonySubscribePosterToneCache.cache.size >= HarmonySubscribePosterToneCache.MAX_ENTRIES) {
      const oldest = HarmonySubscribePosterToneCache.cache.keys().next().value as string | undefined;
      if (!oldest) { break; }
      HarmonySubscribePosterToneCache.cache.delete(oldest);
    }
    HarmonySubscribePosterToneCache.cache.set(key, tone);
  }

  private static async extractAsync(key: string, pixelMap: image.PixelMap): Promise<SubscribePosterTone | null> {
    try {
      const info = await pixelMap.getImageInfo();
      const byteCount = pixelMap.getPixelBytesNumber();
      if (byteCount <= 0 || byteCount > HarmonySubscribePosterToneCache.MAX_BUFFER_BYTES) {
        HarmonySubscribePosterToneCache.remember(key, null);
        return null;
      }
      const buffer = new ArrayBuffer(byteCount);
      await pixelMap.readPixelsToBuffer(buffer);
      const stride = pixelMap.getBytesNumberPerRow();
      const extracted = SubscribeCardBackdropSpec.extractPosterToneFromPixels(
        new Uint8Array(buffer),
        info.size.width,
        info.size.height,
        info.pixelFormat as number,
        stride
      );
      HarmonySubscribePosterToneCache.remember(key, extracted);
      return extracted;
    } catch {
      return null;
    }
  }
}

/**
 * 鸿蒙原生订阅影院暗卡：深浅主题均采用海报主色深底 + 右侧 82% 增强可读性横版画窗，
 * 无独立横图回退竖版海报时自动柔焦氛围化防套娃，并配压图高对比状态胶囊与上线时间条。
 */
@Component
struct HarmonySubscribeRowCard {
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  private petEdge: PetCardEdge = new PetCardEdge();
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop @Watch('onSubUpdated') sub: MpSubscribeItem = {
    id: 0,
    name: '',
    year: '',
    type: '电影',
    season: 0,
    totalEpisode: 0,
    lackEpisode: 0,
    state: 'R',
    posterUrl: '',
    backdropUrl: '',
    vote: 0,
    description: '',
    savePath: '',
    quality: '',
    resolution: ''
  };
  @Prop airRefreshToken: number = 0;
  @Prop hideStatusBadge: boolean = false;
  @Prop showMoreButton: boolean = false;
  @State private posterTone: SubscribePosterTone | null = null;
  @State private backdropReady: boolean = false;
  @State private cardHeightVp: number = 134;

  aboutToAppear(): void {
    this.syncCachedTone();
  }

  private onSubUpdated(): void {
    this.syncCachedTone();
  }

  private syncCachedTone(): void {
    const key = SubscribeCardBackdropSpec.preferredToneUrl(this.sub.backdropUrl, this.sub.posterUrl);
    if (!key) {
      this.posterTone = null;
      return;
    }
    const hit = HarmonySubscribePosterToneCache.getCached(key);
    if (hit !== undefined) {
      this.posterTone = hit;
    }
  }

  private isPaused(): boolean {
    return this.sub.state === 'S';
  }

  private resolvedToneHex(): string {
    if (!this.backdropReady) {
      return SubscribeCardBackdropSpec.FALLBACK_TONE_HEX;
    }
    return SubscribeCardBackdropSpec.toneToHex(this.posterTone, this.isPaused());
  }

  /** 按运行状态和可用功能生成订阅徽标。 */
  private badgeText(): string {
    if (this.isPaused()) { return '已暂停'; }
    if (this.resourceSearchEnable && this.sub.bestVersion) { return '洗版'; }
    return '订阅中';
  }

  /** 根据订阅徽标的状态选取颜色。 */
  private badgeTintHex(): string {
    if (this.isPaused()) { return '#CBD5E1'; }
    if (this.resourceSearchEnable && this.sub.bestVersion) { return '#FFD070'; }
    return '#6EE7A8';
  }

  private shadeGradientColors(toneHex: string): Array<[ResourceColor, number]> {
    const result: Array<[ResourceColor, number]> = [];
    const stops = SubscribeCardBackdropSpec.ROW_WINDOW_SHADE_STOPS;
    for (let i = 0; i < stops.length; i++) {
      result.push([SubscribeCardBackdropSpec.hexWithAlpha(toneHex, stops[i].alpha), stops[i].position]);
    }
    return result;
  }

  private bottomGradientColors(): Array<[ResourceColor, number]> {
    const result: Array<[ResourceColor, number]> = [];
    const stops = SubscribeCardBackdropSpec.ROW_WINDOW_BOTTOM_STOPS;
    for (let i = 0; i < stops.length; i++) {
      result.push([SubscribeCardBackdropSpec.hexWithAlpha('#000000', stops[i].alpha), stops[i].position]);
    }
    return result;
  }

  private handleTonePixelMap(pixelMap: image.PixelMap | null, src: string): void {
    const targetKey = SubscribeCardBackdropSpec.preferredToneUrl(this.sub.backdropUrl, this.sub.posterUrl);
    if (!pixelMap || !targetKey || src !== targetKey) {
      return;
    }
    HarmonySubscribePosterToneCache.resolveFromPixelMap(targetKey, pixelMap).then((tone: SubscribePosterTone | null) => {
      if (SubscribeCardBackdropSpec.preferredToneUrl(this.sub.backdropUrl, this.sub.posterUrl) === targetKey && tone) {
        this.posterTone = tone;
      }
    }).catch(() => {});
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底层影院暗卡与右侧 82% 横版画窗，高度跟随前景 Row 实测尺寸。
      Stack({ alignContent: Alignment.TopEnd }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.resolvedToneHex())
          .animation({ duration: 280, curve: Curve.EaseOut })

        if (SubscribeCardBackdropSpec.preferredBackdropUrl(this.sub.backdropUrl, this.sub.posterUrl).length > 0) {
          Stack() {
            MpRemoteImage({
              src: SubscribeCardBackdropSpec.preferredBackdropUrl(this.sub.backdropUrl, this.sub.posterUrl),
              imgWidth: '100%',
              imgHeight: '100%',
              fit: ImageFit.Cover,
              placeholderColor: Color.Transparent,
              onPixelMapReady: (pixelMap: image.PixelMap | null, src: string) => {
                this.backdropReady = pixelMap !== null;
                if (SubscribeCardBackdropSpec.normalizedArtworkUrl(this.sub.posterUrl).length === 0) {
                  this.handleTonePixelMap(pixelMap, src);
                }
              }
            })
              .saturate(this.isPaused() ? SubscribeCardBackdropSpec.ROW_PAUSED_SATURATION : SubscribeCardBackdropSpec.ROW_IMAGE_SATURATION)
              .brightness(this.isPaused() ? SubscribeCardBackdropSpec.ROW_PAUSED_BRIGHTNESS : SubscribeCardBackdropSpec.ROW_IMAGE_BRIGHTNESS)
              .scale(SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(this.sub.backdropUrl, this.sub.posterUrl)
                ? { x: SubscribeCardBackdropSpec.ROW_FALLBACK_SCALE, y: SubscribeCardBackdropSpec.ROW_FALLBACK_SCALE }
                : { x: 1, y: 1 })
              .blur(SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(this.sub.backdropUrl, this.sub.posterUrl)
                ? SubscribeCardBackdropSpec.ROW_FALLBACK_BLUR
                : 0)

            if (SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(this.sub.backdropUrl, this.sub.posterUrl)) {
              Column()
                .width('100%')
                .height('100%')
                .backgroundColor(SubscribeCardBackdropSpec.hexWithAlpha(
                  this.resolvedToneHex(),
                  SubscribeCardBackdropSpec.ROW_FALLBACK_EXTRA_SHADE_ALPHA
                ))
            }

            Column()
              .width('100%')
              .height('100%')
              .linearGradient({
                angle: 90,
                colors: this.shadeGradientColors(this.resolvedToneHex())
              })
          }
          .width('82%')
          .height('100%')
          .clip(true)
          .opacity(this.backdropReady ? 1 : 0)
          .animation({ duration: 280, curve: Curve.EaseOut })

          // 底部暗渐变托住进度条与上线时间条
          Column()
            .width('100%')
            .height('100%')
            .linearGradient({
              angle: 180,
              colors: this.bottomGradientColors()
            })
            .opacity(this.backdropReady ? 1 : 0)

          // 右上角柔光暗角护住状态胶囊
          Column()
            .width('100%')
            .height('100%')
            .radialGradient({
              center: ['100%', '0%'],
              radius: 108,
              colors: [['#8F000000', 0.0], ['#00000000', 1.0]]
            })
            .opacity(this.backdropReady ? 1 : 0)
        } else {
          Column()
            .width('100%')
            .height('100%')
            .linearGradient({
              angle: 180,
              colors: [['#A61F2937', 0.0], ['#FF17181C', 1.0]]
            })
        }
      }
      .width('100%')
      .height(this.cardHeightVp)
      .hitTestBehavior(HitTestMode.None)

      // 前景内容：固定压图高对比浅色字体系，深浅模式均保持清晰锐利。
      Row({ space: 12 }) {
        Column() {
          if (this.sub.posterUrl.length > 0) {
            MpRemoteImage({
              src: this.sub.posterUrl,
              imgWidth: 72,
              imgHeight: 106,
              imgRadius: 12,
              placeholderColor: '#26FFFFFF',
              onPixelMapReady: (pixelMap: image.PixelMap | null, src: string) => {
                this.handleTonePixelMap(pixelMap, src);
              }
            })
          } else {
            Column()
              .width(72)
              .height(106)
              .borderRadius(12)
              .backgroundColor('#26FFFFFF')
          }
        }
        .borderRadius(12)
        .border({ width: 0.75, color: '#2EFFFFFF' })
        .shadow({ radius: 10, color: '#73000000', offsetX: 0, offsetY: 4 })

        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text(`${this.sub.name}${this.sub.type === '电视剧' && this.sub.hasSeason !== false && this.sub.season >= 0 ? ' S' + String(this.sub.season).padStart(2, '0') : ''}`)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F8FAFC')
              .textShadow({ radius: 4, color: '#8C000000', offsetX: 0, offsetY: 1 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (!this.hideStatusBadge) {
              Text(this.badgeText())
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.badgeTintHex())
                .padding({ left: 8.5, right: 8.5, top: 3.5, bottom: 3.5 })
                .borderRadius(999)
                .backgroundColor('#9E0A0F18')
                .border({
                  width: 0.75,
                  color: SubscribeCardBackdropSpec.hexWithAlpha(this.badgeTintHex(), 0.48)
                })
            }
          }
          .width('100%')
          .padding({ right: this.showMoreButton && !this.hideStatusBadge ? 34 : 0 })

          Row({ space: 6 }) {
            Text(`${this.sub.year ? this.sub.year + ' · ' : ''}${this.sub.type}`)
              .fontSize(12)
              .fontColor('#CCF8FAFC')
              .textShadow({ radius: 3, color: '#73000000', offsetX: 0, offsetY: 1 })
            if (this.sub.vote > 0) {
              Text(`★ ${this.sub.vote.toFixed(1)}`)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFD166')
            }
            if (this.resourceSearchEnable && this.sub.downloader && this.sub.downloader.length > 0) {
              HarmonyEntityLogo({
                kind: 'downloader',
                value: this.sub.downloader,
                logoSize: 15,
                cornerRadius: 4
              })
            }
          }
          .width('100%')

          if (this.sub.totalEpisode > 0) {
            Text(`已更新 ${RustCoreBridge.computeSubscribeProgress(this.sub.totalEpisode, this.sub.lackEpisode).label}`)
              .fontSize(12)
              .fontColor('#DBF8FAFC')
              .textShadow({ radius: 3, color: '#73000000', offsetX: 0, offsetY: 1 })
              .width('100%')
            Progress({
              value: RustCoreBridge.computeSubscribeProgress(this.sub.totalEpisode, this.sub.lackEpisode).completed,
              total: this.sub.totalEpisode,
              type: ProgressType.Linear
            })
              .color(this.isPaused() ? '#75FFFFFF' : SubscribeCardBackdropSpec.luminousAccentHex(this.accentHex))
              .backgroundColor('#38FFFFFF')
              .style({ strokeWidth: 4 })
          }

          SubscribeAirTimeLine({
            sub: this.sub,
            refreshToken: this.airRefreshToken,
            onDarkMedia: true
          })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding(13)
      .alignItems(VerticalAlign.Center)
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        this.petEdge.measure(newArea);
        const measured = Number(newArea.height);
        if (measured > 0 && Math.abs(measured - this.cardHeightVp) > 0.5) {
          this.cardHeightVp = measured;
        }
      })
    }
    .width('100%')
    .onVisibleAreaChange([0], (visible: boolean) => { this.petEdge.setVisible(visible); })
    .onDisAppear(() => { this.petEdge.setVisible(false); })
    .borderRadius(18)
    .clip(true)
    .border({
      width: 0.75,
      color: this.isDark ? '#1CFFFFFF' : '#24000000'
    })
    .shadow(this.isDark
      ? { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 }
      : { radius: 12, color: '#24000000', offsetX: 0, offsetY: 4 })
    .hoverEffect(HoverEffect.Highlight)
  }
}
