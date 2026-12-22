import { SubscribeAirTimeLine } from './SubscribeAirTimeLine';
import {
  RustCoreBridge,
  MoviePilotRepository,
  MpMediaItem,
  MpPopularSubscription,
  MpPopularSubscriptionFilters,
  MpSubscribeItem,
  MpSubscribeShareItem,
  MpCalendarEpisodeItem,
  MpRemoteImage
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
  HarmonyThemeColors,
  HarmonyAppearanceStore,
  HarmonyAdaptiveLayout,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyPosterGridSkeleton,
  HarmonyPosterRowCardGridSkeleton,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';

/**
 * 鸿蒙「订阅」中心：
 * - 一级页采用统一大胶囊切换「我的订阅 / 订阅广场 / 追剧日历」，支持二级独立模式直达「追剧日历」或「订阅广场」；
 * - 追剧日历真实消费 `GET /api/v1/subscribe/calendar` 展示剧集排期并支持直达详情；
 * - 我的订阅卡片点击后打开媒体详情，长按只提供暂停、恢复与取消订阅；
 * - 订阅广场支持点击热门海报或分享卡片查看详情，以及「复用订阅」（`POST /api/v1/subscribe/fork`）。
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
  @Prop showBack: boolean = false;
  @Prop initialTitle: string = '订阅';
  @Prop initialMode: string = 'mine'; // 'mine' | 'square' | 'calendar' | 'history'
  @Prop initialHistoryType: string = '电影';
  @State private mainTabIndex: number = 0;
  @State private squareModeIndex: number = 0; // 0: 热门电影, 1: 热门剧集, 2: 社区分享
  @State private filter: string = '全部';
  @State private loading: boolean = true;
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
  /** 手动刷新使旧排期失效并驱动可见卡片重载。 */
  @State private refreshing: boolean = false;
  @State private airRefreshToken: number = 0;
  @State private calendarItems: MpCalendarEpisodeItem[] = [];
  @State private popularMovies: MpMediaItem[] = [];
  @State private popularTvs: MpMediaItem[] = [];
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

  // 删除确认弹窗
  @State private confirmDeleteSub: MpSubscribeItem | null = null;
  @State private showDeleteConfirm: boolean = false;

  // 社区分享复用确认弹窗
  @State private pendingForkShare: MpSubscribeShareItem | null = null;
  @State private showForkConfirm: boolean = false;

  onBack: () => void = () => {};
  onOpenCalendar: () => void = () => {};
  onOpenSquare: () => void = () => {};
  onOpenHistory: (mtype: string) => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};

  /** 页面销毁后拒绝迟到的规则、文件转场与推荐结果。 */
  aboutToDisappear(): void {
    this.editorRequest += 1;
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

  /** 加载当前订阅列表，状态变更保留会话内整季排期缓存。 */
  private async loadSubscriptions(): Promise<void> {
    this.loading = true;
    try {
      this.items = await MoviePilotRepository.shared().fetchSubscriptions();
    } catch {
      this.items = [];
    }
    this.loading = false;
  }

  /** 下拉刷新同步更新列表和排期，旧回执不能回填。 */
  private async refreshSubscriptions(): Promise<void> {
    MoviePilotRepository.shared().invalidateSubscribeAirSchedules();
    this.airRefreshToken++;
    try { await this.loadSubscriptions(); } finally { this.refreshing = false; }
  }

  private async loadCalendar(): Promise<void> {
    this.loadingCalendar = true;
    try {
      this.calendarItems = await MoviePilotRepository.shared().fetchSubscribeCalendar();
    } catch (error) {
      this.feedbackMsg = (error as Error).message || '加载日历失败，请重试';
    }
    this.loadingCalendar = false;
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

  /** 从订阅记录构造媒体详情页面需要的稳定媒体身份。 */
  private buildSubMediaDetailItem(sub: MpSubscribeItem): MpMediaItem {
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
    return item;
  }

  /** 打开订阅记录对应的媒体详情。 */
  private openSubMediaDetail(sub: MpSubscribeItem): void {
    this.onOpenMedia(this.buildSubMediaDetailItem(sub));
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

  private countByType(t: string): number {
    if (t === '全部') { return this.items.length; }
    return this.items.filter((i: MpSubscribeItem) => i.type === t).length;
  }

  /** 根据当前媒体筛选与音乐可用状态展示订阅列表。 */
  private filteredItems(): MpSubscribeItem[] {
    if (this.filter === '全部') { return this.items.filter((item: MpSubscribeItem) => MoviePilotRepository.allowsMediaType(item.type)); }
    return this.items.filter((i: MpSubscribeItem) => i.type === this.filter);
  }

  private posterColumnsTemplate(): string {
    return HarmonyAdaptiveLayout.posterGridTemplate(this.windowWidthVp);
  }

  /** 构建订阅卡片长按菜单，仅保留暂停/恢复与取消操作。 */
  @Builder
  private subscribeCardMenuBuilder(sub: MpSubscribeItem) {
    Menu() {
      MenuItem({ content: sub.state === 'S' ? '恢复订阅' : '暂停订阅' })
        .onClick(async () => {
          await MoviePilotRepository.shared().toggleSubscribeState(sub);
          await this.loadSubscriptions();
        })
      MenuItem({ content: '取消订阅' })
        .contentFontColor('#E84855')
        .onClick(() => {
          this.confirmDeleteSub = sub;
          this.showDeleteConfirm = true;
        })
    }
  }

  /** 列表与快捷订阅、设置入口使用同一套规则控件。 */
  @Builder
  deleteConfirmSheetBuilder() {
    Scroll() {
      Column({ space: 16 }) {
        Text('确认取消订阅')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .width('100%')
        Text(`确定取消「${this.confirmDeleteSub?.name ?? ''}」的订阅吗？`)
          .fontSize(14)
          .fontColor(mpSecondaryText(this.isDark))
          .width('100%')
        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1).height(46).borderRadius(23)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .fontColor(mpPrimaryText(this.isDark))
            .onClick(() => { this.showDeleteConfirm = false; })
          Button('确认取消')
            .layoutWeight(1).height(46).borderRadius(23)
            .backgroundColor('#E84855')
            .fontColor(Color.White)
            .fontWeight(FontWeight.Bold)
            .onClick(async () => {
              const target = this.confirmDeleteSub;
              this.showDeleteConfirm = false;
              if (target) {
                const ok = await MoviePilotRepository.shared().deleteSubscribe(target.id);
                this.feedbackMsg = ok ? `已取消订阅「${target.name}」` : '取消失败';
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
            .fontColor(Color.White)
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
    .scrollable(ScrollDirection.Horizontal)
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
                  .fontSize(10.5)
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
            .columnStart(0).columnEnd(HarmonyAdaptiveLayout.posterGridColumns(this.windowWidthVp) - 1)
            .onVisibleAreaChange([0.5], (visible: boolean) => {
              if (visible && page === this.nextPopularPage) { this.loadPopularPage(false); }
            })
        }, (page: number): string => `popular-page-${page}`)
      }
    }
    .columnsTemplate(this.posterColumnsTemplate())
    .columnsGap(10)
    .rowsGap(14)
    .padding({ left: 16, right: 16, top: 6, bottom: this.showBack ? 40 : 128 })
    .scrollBar(BarState.Off)
    .height('100%')
    .onReachEnd(() => { this.loadPopularPage(false); })
  }

  /** 订阅入口与深链共享可翻周的日历，并沿用同一个媒体详情跳转。 */
  @Builder
  calendarListBuilder() {
    HarmonySubscribeCalendar({
      refreshRevision: this.calendarRefreshRevision,
      bottomPadding: this.showBack ? 44 : 128,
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
              Text('请检查网络连接或点击重试').fontSize(12.5).fontColor(mpSecondaryText(this.isDark))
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
              Text('完成的订阅会显示在这里').fontSize(12.5).fontColor(mpSecondaryText(this.isDark))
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
                          .fontSize(15.5)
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
                        .backgroundColor(HarmonyAppearanceStore.withAlpha('#FF453A', this.isDark ? '26' : '16'))
                        .accessibilityText(`删除订阅历史 ${sub.name}`)
                        .onClick(() => {
                          this.confirmDeleteHistorySub = sub;
                          this.showHistoryDeleteConfirm = true;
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
        .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
        .columnsGap(12)
        .rowsGap(12)
        .padding({ left: 16, right: 16, top: 4, bottom: 44 })
        .scrollBar(BarState.Off)
        .width('100%')
        .height('100%')
        .onReachEnd(() => {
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
    Column({ space: 10 }) {
      if (this.showBack) {
        NativeBackHeader({
          title: this.initialMode === 'calendar'
            ? '追剧日历'
            : (this.initialMode === 'square'
              ? '订阅广场'
              : (this.initialMode === 'history'
                ? '订阅历史'
                : (this.loading && this.items.length === 0 ? this.initialTitle : `${this.initialTitle} (${this.items.length})`))),
          onBack: () => this.onBack()
        })
      } else {
        HarmonyPageHeader({
          title: harmonyText(this.locale, this.getUIContext(), '订阅'),
          centerTitle: true,
          leadingPrimarySymbol: 'sys.symbol.calendar',
          leadingPrimaryAccessibility: '追剧日历',
          leadingSecondarySymbol: 'sys.symbol.flame',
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
                  title: (this.loading && this.items.length === 0) ? tab : `${tab} ${this.countByType(tab)}`,
                  selected: this.filter === tab,
                  onTap: () => { this.filter = tab; }
                })
              }, (tab: string) => `${tab}_${(this.loading && this.items.length === 0) ? 'ld' : this.countByType(tab)}`)
            }
            .padding({ left: 16, right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)

          if (this.loading && this.items.length === 0) {
            HarmonyPosterRowCardGridSkeleton({
              variant: 'subscribe',
              fillViewport: true,
              bottomPadding: this.showBack ? 40 : 128
            })
          } else if (this.filteredItems().length === 0) {
            Refresh({ refreshing: $$this.refreshing }) {
              Scroll() {
                Column({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.bookmark')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
                  Text('暂无匹配的订阅条目').fontSize(14).fontColor(mpSecondaryText(this.isDark))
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
            Grid() {
              ForEach(this.filteredItems(), (sub: MpSubscribeItem) => {
                GridItem() {
                  Column() {
                    CinematicPanel({ panelPadding: 13, cornerRadius: 18, interactive: true }) {
                      Row({ space: 12 }) {
                        Column() {
                          if (sub.posterUrl.length > 0) {
                            MpRemoteImage({
                              src: sub.posterUrl,
                              imgWidth: 72,
                              imgHeight: 106,
                              imgRadius: 12,
                              placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                            })
                          } else {
                            Column()
                              .width(72)
                              .height(106)
                              .borderRadius(12)
                              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                          }
                        }

                        Column({ space: 6 }) {
                          Row({ space: 8 }) {
                            Text(`${sub.name}${sub.season > 0 ? ' S' + String(sub.season).padStart(2, '0') : ''}`)
                              .fontSize(15.5)
                              .fontWeight(FontWeight.Bold)
                              .fontColor(mpPrimaryText(this.isDark))
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .layoutWeight(1)
                            NativeAdaptiveBadge({
                              text: sub.state === 'S' ? '已暂停' : '订阅中',
                              tintHex: sub.state === 'S' ? '#F29B38' : '#34C759'
                            })
                          }
                          .width('100%')

                        Row({ space: 6 }) {
                          Text(`${sub.year ? sub.year + ' · ' : ''}${sub.type}`)
                            .fontSize(12)
                            .fontColor(mpSecondaryText(this.isDark))
                          if (sub.vote > 0) {
                            Text(`★ ${sub.vote.toFixed(1)}`)
                              .fontSize(12)
                              .fontWeight(FontWeight.Medium)
                              .fontColor('#F2B830')
                          }
                          if (sub.downloader && sub.downloader.length > 0) {
                            HarmonyEntityLogo({
                              kind: 'downloader',
                              value: sub.downloader,
                              logoSize: 15,
                              cornerRadius: 4
                            })
                          }
                        }
                        .width('100%')

                        SubscribeAirTimeLine({ sub: sub, refreshToken: this.airRefreshToken })

                        if (sub.totalEpisode > 0) {
                          Text(`已更新 ${RustCoreBridge.computeSubscribeProgress(sub.totalEpisode, sub.lackEpisode).label}`)
                            .fontSize(11.5)
                            .fontColor(mpSecondaryText(this.isDark))
                            .width('100%')
                          Progress({
                            value: RustCoreBridge.computeSubscribeProgress(sub.totalEpisode, sub.lackEpisode).completed,
                            total: sub.totalEpisode,
                            type: ProgressType.Linear
                          })
                            .color(this.accentHex)
                            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                        }

                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)
                    }
                    .width('100%')
                  }
                  }
                  .width('100%')
                  .onClick(() => { this.openSubMediaDetail(sub); })
                  .bindContextMenu(this.subscribeCardMenuBuilder(sub), ResponseType.LongPress)
                }
              }, (sub: MpSubscribeItem) => `${sub.id}_${sub.state}_${sub.season}_${sub.hasSeason ? 1 : 0}_${sub.totalEpisode}_${sub.lackEpisode}_${sub.completedEpisode ?? -1}_${sub.startEpisode ?? 0}_${sub.bestVersion ? 1 : 0}_${sub.episodeGroup ?? ''}_${(sub.note ?? []).join(',')}`)
            }
            .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
            .columnsGap(12)
            .rowsGap(12)
            .padding({ left: 16, right: 16, top: 4, bottom: this.showBack ? 40 : 128 })
            .scrollBar(BarState.Off)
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
                              .fontSize(14.5)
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
                                .fontColor([Color.White])
                              Text(harmonyText(this.locale, this.getUIContext(), this.forkingShareId === sh.id ? '复用中…' : '复用订阅'))
                                .fontSize(12)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(Color.White)
                            }
                            .padding({ left: 10, right: 12, top: 5, bottom: 5 })
                            .borderRadius(14)
                            .backgroundColor(this.accentHex)
                            .opacity(this.forkingShareId === sh.id ? 0.6 : 1)
                            .onClick(() => {
                              if (this.forkingShareId === -1) {
                                this.pendingForkShare = sh;
                                this.showForkConfirm = true;
                              }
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
                    .columnStart(0).columnEnd(HarmonyAdaptiveLayout.cardGridColumns(this.windowWidthVp) - 1)
                    .onVisibleAreaChange([0.5], (visible: boolean) => {
                      if (visible && page === this.nextSharePage) { this.loadSharePage(false); }
                    })
                }, (page: number): string => `share-page-${page}`)
              }
            }
            .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
            .columnsGap(12)
            .rowsGap(10)
            .padding({ left: 16, right: 16, top: 6, bottom: this.showBack ? 40 : 128 })
            .scrollBar(BarState.Off)
            .width('100%')
            .height('100%')
            .onReachEnd(() => { this.loadSharePage(false); })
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

      Blank().width(0).height(0).bindSheet($$this.showDeleteConfirm, this.deleteConfirmSheetBuilder(), {
        detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
          ? [SheetSize.LARGE]
          : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showForkConfirm, this.forkConfirmSheetBuilder(), {
        detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
          ? [SheetSize.LARGE]
          : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showHistoryDeleteConfirm, this.historyDeleteConfirmSheetBuilder(), {
        detents: (this.windowHeightVp > 0 && this.windowHeightVp < 500)
          ? [SheetSize.LARGE]
          : [SheetSize.FIT_CONTENT, SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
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

  private badgeText(): string {
    if (this.isPaused()) { return '已暂停'; }
    if (this.sub.bestVersion) { return '洗版'; }
    return '订阅中';
  }

  private badgeTintHex(): string {
    if (this.isPaused()) { return '#CBD5E1'; }
    if (this.sub.bestVersion) { return '#FFD070'; }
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
              .fontSize(15.5)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F8FAFC')
              .textShadow({ radius: 4, color: '#8C000000', offsetX: 0, offsetY: 1 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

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
          .width('100%')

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
            if (this.sub.downloader && this.sub.downloader.length > 0) {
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
              .fontSize(11.5)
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
