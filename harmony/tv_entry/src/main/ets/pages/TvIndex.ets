import { HarmonyDynamicLight } from '@moviepilot/design_system';
import { LocalSearchHistory, MpMediaServerSource } from '@moviepilot/core_rust_bridge';
import {
  MoviePilotRepository,
  MpCalendarEpisodeItem,
  MpImageLoader,
  MpMediaItem,
  MpMediaServerLibrary,
  MpMediaServerEpisode,
  MpMusicTrackItem,
  MpMusicAlbum,
  MpRemoteImage,
  MpSubscribeItem,
  MpSubscribeTypeCounts,
  SubscribeSortOption,
  availableSubscribeSortOptions,
  normalizeSubscribeSortMode,
  subscribeServerSortBy,
  subscribeServerSortOrder,
  subscribeOrderConfigKey,
  mergeSubscribeOrderIds
} from '@moviepilot/core_rust_bridge';
import {
  editionSignature, recommendedEdition, playbackEditionLabel, supportsHdr,
  HarmonyAudioSession,
  HarmonyPlaybackRequest,
  HarmonyQueueItem,
  NativeMediaPlayerView,
  buildPlaybackRequestFromStreamInfo
} from '@moviepilot/media_player';
import {
  isRemoteConfirmKey,
  isTvMusicLibrary,
  TvActionSheetOverlay,
  TvCinematicBackdrop,
  TvColors,
  TvLandscapeCard,
  TvLibraryTileCard,
  TvMoreActionCard,
  TvPillButton,
  TvPosterCard
} from '../tv/TvComponents';
import { TvConnectView, TvProfileView } from '../tv/TvConnectAndProfileViews';
import { TvMediaDetailView } from '../tv/TvMediaDetailView';

/** 起播意图只对应当前选中的电影或分集，切换条目时全部失效。 */
interface TvVideoIntent {
  itemId: string;
  server: string;
  title: string;
  poster: string;
  queue?: HarmonyQueueItem[];
  index: number;
  epoch: number;
  owner: number;
}

/** 电视详情页目标。 */
interface TvDetailRoute {
  itemId: string;
  server: string;
  fallbackMedia: MpMediaItem | null;
  autoOpenFirstSeason?: boolean;
}

interface TvWeekDaySlot {
  iso: string;
  weekday: string;
  dayNum: string;
  count: number;
}

/** 分库最新入库货架模型。 */
interface TvLibraryLatestShelf {
  library: MpMediaServerLibrary;
  items: MpMediaItem[];
  isMusic: boolean;
}

/**
 * MoviePilot 鸿蒙智慧屏主页面（严格对标 Apple TV 光学液态玻璃大屏设计）：
 * - 顶部悬浮毛玻璃导航胶囊（首页 / 媒体库 / 订阅 / 日历 / 音乐）+ 右侧一体化工具胶囊（搜索 / 设置 / 成员头像）
 * - 首页与详情使用零模糊全出血高清剧照 + 平滑羽化，浏览页使用柔和暗夜光晕与真正无边框海报墙
 * - 订阅页支持一体化分段胶囊、底部紫色进度条与宽幅带海报玻璃操作浮层
 * - 日历页采用 7 天一体化光学玻璃周历条 + 2 列横版玻璃排期卡片
 */
@Entry
@Component
struct TvIndex {
  @State private authenticated: boolean = false;
  @State private showConnect: boolean = false;
  @State private userName: string = 'admin';
  @State private serverUrl: string = '';

  @State private activeTab: string = 'library'; // library | discover | subscribe | calendar | music | search
  @State private hasMediaServer: boolean = true;
  @State private hasCheckedMediaServers: boolean = false;
  @State private librarySubView: string = ''; // '' | 'browser' | 'favorites' | 'collections'
  @State private backdropUrl: string = '';
  @State private showProfile: boolean = false;
  @State private detailRoute: TvDetailRoute | null = null;
  @State private detailStack: TvDetailRoute[] = [];
  private playbackEpoch: number = 0;
  private pendingVideo?: TvVideoIntent;
  private playerBack?: () => boolean;
  @State private versionOptions: MpMediaServerSource[] = [];
  @State private showVersionPicker: boolean = false;
  @State private bestVersion: number = 0;
  @State private playerRequest: HarmonyPlaybackRequest | null = null;
  @State private pendingSubModal: MpSubscribeItem | null = null;

  // 片库中枢数据（按服务器切换）
  @State private loadingHome: boolean = true;
  @State private hubActiveServer: string = '';
  @State private hubServers: string[] = [];
  @State private heroMedia: MpMediaItem | null = null;
  @State private continueWatching: MpMediaItem[] = [];
  @State private latestItems: MpMediaItem[] = [];
  @State private favoriteItems: MpMediaItem[] = [];
  @State private hubCollections: MpMediaItem[] = [];
  @State private hubPerLibraryShelves: TvLibraryLatestShelf[] = [];
  @State private favSubFilter: string = '全部';
  @State private subscriptions: MpSubscribeItem[] = [];

  // 发现页数据（纯线上影视与音乐榜单，彻底移出媒体库内容）
  @State private loadingDiscover: boolean = false;
  @State private discoverHero: MpMediaItem | null = null;
  @State private discoverTrending: MpMediaItem[] = [];
  @State private discoverMovies: MpMediaItem[] = [];
  @State private discoverTvs: MpMediaItem[] = [];
  @State private discoverDoubanShowing: MpMediaItem[] = [];
  @State private discoverDoubanTop250: MpMediaItem[] = [];
  @State private discoverHotMusic: MpMusicAlbum[] = [];
  private loadedDiscoverTab: boolean = false;
  private hubShelvesGeneration: number = 0;

  // 媒体库二级浏览墙
  @State private libraries: MpMediaServerLibrary[] = [];
  @State private selectedLibId: string = '';
  @State private selectedLibServer: string = '';
  @State private libraryItems: MpMediaItem[] = [];
  @State private libraryTotalCount: number = -1;
  @State private loadingLib: boolean = false;
  @State private loadingMoreLib: boolean = false;
  @State private libraryHasMore: boolean = false;
  @State private libraryLoadMoreFailed: boolean = false;

  // 订阅筛选、分页、排序与多选 & 日历
  @State private subFilter: string = '全部';
  @State private subQuery: string = '';
  @State private subCommittedQuery: string = '';
  @State private subSortMode: string = 'date';
  @State private subPage: number = 1;
  @State private subHasMore: boolean = false;
  @State private loadingSubs: boolean = false;
  @State private loadingMoreSubs: boolean = false;
  @State private subLoadFailed: boolean = false;
  @State private subTotal: number = 0;
  @State private subTypeCounts: MpSubscribeTypeCounts = { all: 0, movie: 0, tv: 0, music: 0 };
  @State private subIsSortMode: boolean = false;
  @State private subSavingOrder: boolean = false;
  @State private subIsBatchMode: boolean = false;
  @State private subSelectedIds: number[] = [];
  @State private subBatchMutating: boolean = false;
  private subCustomOrderIds: number[] = [];
  private subGeneration: number = 0;
  private subSearchTimer: number = -1;
  private static readonly LIBRARY_PAGE_SIZE: number = 24;
  private static readonly SUBSCRIBE_PAGE_SIZE: number = 24;
  @State private calendarItems: MpCalendarEpisodeItem[] = [];
  @State private selectedCalDate: string = '';
  @State private calWeekOffset: number = 0;

  // 音乐 & 搜索
  @State private musicMode: string = 'discover';
  @State private musicLibraryItems: MpMediaItem[] = [];
  @State private musicAlbums: MpMusicAlbum[] = [];
  @State private searchQuery: string = '';
  @State private searchResults: MpMediaItem[] = [];
  @State private searching: boolean = false;
  @State private searchFailed: boolean = false;
  @State private searched: boolean = false;
  @State private searchKind: string = '媒体库';
  @State private history: string[] = [];
  @State private selectedSeason: MpMediaServerEpisode | null = null;
  @State private focused: string = '';
  @State private unplayedOnly: boolean = false;
  @State private libraryOffset: number = 0;
  @State private nextOffset: number = 0;
  @State private sortBy: string = 'date_created';
  private searchGeneration: number = 0;
  private libraryGeneration: number = 0;
  private calendarGeneration: number = 0;
  private allMediaServerLibraries: MpMediaServerLibrary[] = [];
  private loadedLibrariesCatalog: boolean = false;
  private loadedLibraryTab: boolean = false;
  private loadedMusicTab: boolean = false;
  private loadedCalendarTab: boolean = false;
  private loadingLibraryTab: boolean = false;
  private loadingMusicTab: boolean = false;
  private loadingCalendarTab: boolean = false;
  private recentSearch: LocalSearchHistory = new LocalSearchHistory();

  private readonly navTabs: string[] = ['library', 'discover', 'subscribe', 'calendar', 'music'];
  private readonly navLabels: Record<string, string> = {
    'library': '片库',
    'discover': '发现',
    'subscribe': '订阅',
    'calendar': '日历',
    'music': '音乐'
  };

  /** 本地与外部服务共享片库入口，无可见媒体服务器时自动隐藏片库并由发现页承接。 */
  private visibleNavTabs(): string[] {
    if (!this.hasCheckedMediaServers || this.hasMediaServer) {
      return this.navTabs;
    }
    return this.navTabs.filter((tab: string): boolean => tab !== 'library');
  }

  /** 初始化当前实例和智慧屏资料。 */
  aboutToAppear(): void {
    this.bootstrap().catch(() => {});
  }

  /** 电视没有后台音乐入口，返回时立即停止队列并释放音频会话，并局部刷新继续观看。 */
  private closePlayer(): void {
    this.playbackEpoch++;
    this.playerBack = undefined;
    const wasAudio = this.playerRequest?.isAudio === true;
    if (wasAudio) { HarmonyAudioSession.shared().stopIfSessionBound(); }
    this.playerRequest = null;
    if (!wasAudio && this.authenticated) {
      this.refreshContinueWatchingOnly().catch(() => {});
    }
  }

  /** 优先关闭播放器，再返回片库二级页、详情或主导航。 */
  onBackPress(): boolean {
    if (this.showVersionPicker) { this.showVersionPicker = false; this.pendingVideo = undefined; return true; }
    if (this.playerRequest) {
      if (this.playerBack && this.playerBack()) { return true; }
      this.closePlayer();
      return true;
    }
    this.playbackEpoch++;
    if (this.pendingSubModal) {
      this.pendingSubModal = null;
      return true;
    }
    if (this.selectedSeason) { this.selectedSeason = null; return true; }
    if (this.detailRoute) {
      this.popDetailRoute();
      return true;
    }
    if (this.showProfile) {
      this.showProfile = false;
      return true;
    }
    if (this.showConnect && this.authenticated) {
      this.showConnect = false;
      return true;
    }
    if (this.activeTab === 'library' && this.librarySubView.length > 0) {
      this.librarySubView = '';
      this.syncLibraryHubBackdrop();
      return true;
    }
    return false;
  }

  /** 将当前详情压入历史栈并切换至关联影片或合集项，确保返回键逐层回退。 */
  private pushDetailRoute(next: TvDetailRoute): void {
    if (this.detailRoute) {
      this.detailStack = this.detailStack.concat([this.detailRoute]);
    }
    this.selectedSeason = null;
    this.detailRoute = next;
  }

  /** 优先回退至上一详情页，栈空时退出详情回到主导航。 */
  private popDetailRoute(): void {
    this.selectedSeason = null;
    if (this.detailStack.length > 0) {
      const prev = this.detailStack[this.detailStack.length - 1];
      this.detailStack = this.detailStack.slice(0, this.detailStack.length - 1);
      this.detailRoute = prev;
      return;
    }
    this.detailRoute = null;
  }

  private formatIso(d: Date): string {
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  }

  private async bootstrap(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const launchServer = AppStorage.get<string>('tv_launch_server') || '';
    const launchUser = AppStorage.get<string>('tv_launch_user') || '';
    const launchPass = AppStorage.get<string>('tv_launch_pass') || '';
    const launchTab = AppStorage.get<string>('tv_launch_tab') || '';
    const launchConnect = AppStorage.get<boolean>('tv_launch_connect') === true;
    const launchProfile = AppStorage.get<boolean>('tv_launch_profile') === true;
    const launchSearchQuery = AppStorage.get<string>('tv_launch_search_query') || '';
    const launchFirstDetail = AppStorage.get<boolean>('tv_launch_first_detail') === true;
    const launchFirstSeason = AppStorage.get<boolean>('tv_launch_first_season') === true;
    const launchFirstSubSheet = AppStorage.get<boolean>('tv_launch_first_sub_sheet') === true;

    if (launchTab === 'discover' || launchTab === '发现') {
      this.activeTab = 'discover';
    } else if (launchTab === 'collections') {
      this.activeTab = 'library';
      this.librarySubView = 'collections';
    } else if (launchTab === 'favorites') {
      this.activeTab = 'library';
      this.librarySubView = 'favorites';
    } else if (launchTab === 'library-browser') {
      this.activeTab = 'library';
      this.librarySubView = 'browser';
    } else if (launchTab.length > 0 && (this.navTabs.includes(launchTab) || launchTab === 'search')) {
      this.activeTab = launchTab;
    }
    if (launchServer.length > 0 && launchUser.length > 0 && launchPass.length > 0) {
      const res = await repo.login(launchServer, launchUser, launchPass);
      if (res.success) {
        await repo.commitLogin(res, true, true, null, false, (): boolean => true);
      }
    }
    if (repo.hasActiveSession()) {
      this.authenticated = true;
      this.showConnect = launchConnect;
      this.showProfile = launchProfile;
      this.userName = repo.currentUserName() || 'admin';
      this.serverUrl = repo.currentServerUrl();
      await repo.hydrateSession();
      await this.loadAllContent();
      if (launchSearchQuery.length > 0) {
        this.activeTab = 'search';
        await this.runSearch(launchSearchQuery);
      }
      if (this.activeTab === 'discover') {
        await this.ensureDiscoverTabLoaded();
      } else if (launchFirstDetail || launchFirstSeason || (this.activeTab === 'library' && this.librarySubView === 'browser')) {
        await this.ensureLibraryTabLoaded();
      } else if (this.activeTab === 'music') {
        await this.ensureMusicTabLoaded();
      } else if (this.activeTab === 'calendar') {
        await this.ensureCalendarTabLoaded();
      }
      if ((launchFirstDetail || launchFirstSeason) && this.libraryItems.length > 0) {
        const first = this.libraryItems[0];
        this.detailRoute = {
          itemId: first.id,
          server: first.serverName,
          fallbackMedia: first,
          autoOpenFirstSeason: launchFirstSeason
        };
      } else if (launchFirstSubSheet && this.subscriptions.length > 0) {
        this.activeTab = 'subscribe';
        this.pendingSubModal = this.subscriptions[0];
      }
    } else {
      this.authenticated = false;
      this.showConnect = true;
    }
  }

  /** 重置按需懒加载的标签页缓存，供注销或切换服务器后重新初始化。 */
  private resetTabCaches(): void {
    this.allMediaServerLibraries = [];
    this.loadedLibrariesCatalog = false;
    this.loadedLibraryTab = false;
    this.loadedDiscoverTab = false;
    this.loadedMusicTab = false;
    this.loadedCalendarTab = false;
    this.loadingLibraryTab = false;
    this.loadingDiscover = false;
    this.loadingMusicTab = false;
    this.loadingCalendarTab = false;
    this.librarySubView = '';
    this.hubServers = [];
    this.hubActiveServer = '';
    this.hubCollections = [];
    this.hubPerLibraryShelves = [];
    this.discoverHero = null;
    this.discoverTrending = [];
    this.discoverMovies = [];
    this.discoverTvs = [];
    this.discoverDoubanShowing = [];
    this.discoverDoubanTop250 = [];
    this.discoverHotMusic = [];
    this.libraries = [];
    this.libraryItems = [];
    this.libraryHasMore = false;
    this.loadingMoreLib = false;
    this.libraryLoadMoreFailed = false;
    this.subscriptions = [];
    this.subPage = 1;
    this.subHasMore = false;
    this.subTotal = 0;
    this.subTypeCounts = { all: 0, movie: 0, tv: 0, music: 0 };
    this.subIsSortMode = false;
    this.subIsBatchMode = false;
    this.subSelectedIds = [];
    this.musicLibraryItems = [];
    this.musicAlbums = [];
    this.calendarItems = [];
  }

  /** 首屏仅拉取默认片库中枢必需数据（共享单次 `orderedMediaServers()`），发现、音乐与日历在首次访问对应标签页时按需懒加载。 */
  private async loadAllContent(): Promise<void> {
    const preservedSubView = this.librarySubView;
    this.loadingHome = true;
    this.resetTabCaches();
    this.librarySubView = preservedSubView;
    const repo = MoviePilotRepository.shared();
    const ordered = await repo.orderedMediaServers().catch((): string[] => []);
    this.hasCheckedMediaServers = true;
    this.hasMediaServer = ordered.length > 0;
    this.hubServers = ordered;
    this.hubActiveServer = ordered.length > 0 ? ordered[0] : '';

    if (!this.hasMediaServer) {
      if (this.activeTab === 'library') {
        this.activeTab = 'discover';
      }
      this.loadingHome = false;
      await this.ensureDiscoverTabLoaded();
      this.restoreSearch();
      this.selectedCalDate = this.formatIso(new Date());
      return;
    }

    const results = await Promise.all([
      repo.fetchContinueWatching(ordered).catch((): MpMediaItem[] => []),
      repo.fetchMediaServerLatest(ordered).catch((): MpMediaItem[] => []),
      repo.fetchMediaServerFavorites(40, 1).catch((): MpMediaItem[] => [])
    ]);
    this.continueWatching = results[0];
    this.latestItems = results[1];
    this.favoriteItems = results[2];
    this.syncLibraryHubHeroAndBackdrop();
    this.restoreSearch();
    this.selectedCalDate = this.formatIso(new Date());
    this.loadingHome = false;

    // 异步回填分库封面与各分库最新入库货架，不阻塞首屏继续观看与 Hero 渲染
    this.loadHubCatalogAndShelves().catch(() => {});
  }

  /** 播放结束后仅局部刷新继续观看队列，避免整页重拉。 */
  private async refreshContinueWatchingOnly(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const servers = this.hubServers.length > 0 ? this.hubServers : await repo.orderedMediaServers().catch((): string[] => []);
    if (servers.length === 0) { return; }
    this.continueWatching = await repo.fetchContinueWatching(servers).catch((): MpMediaItem[] => this.continueWatching);
    this.syncLibraryHubHeroAndBackdrop();
  }

  /** 异步加载片库目录、当前服务器合集及最多 4 个分库的最新入库货架。 */
  private async loadHubCatalogAndShelves(): Promise<void> {
    await this.ensureLibrariesCatalogLoaded();
    const names = this.libraryServerNames();
    if (names.length > 0) {
      const merged: string[] = this.hubServers.slice();
      names.forEach((n: string) => {
        if (!merged.includes(n)) { merged.push(n); }
      });
      this.hubServers = merged;
      if (this.hubActiveServer.length === 0) {
        this.hubActiveServer = merged[0];
      }
    }
    await this.loadActiveServerShelves(this.hubActiveServer);
  }

  /** 并发拉取指定服务器的系列合集与各分库最新 12 项。 */
  private async loadActiveServerShelves(serverName: string): Promise<void> {
    if (serverName.length === 0) { return; }
    const gen = ++this.hubShelvesGeneration;
    const repo = MoviePilotRepository.shared();
    const scopedLibs = this.scopedHubLibraries(serverName);
    const isLocal = serverName === 'MoviePilot Local';
    const boxPromise: Promise<MpMediaItem[]> = isLocal
      ? Promise.resolve([])
      : repo.fetchMediaServerLibraryPage(serverName, '', 'BoxSet', '', 'date_created', '', 0, 20, '', false)
        .then((p) => p.items)
        .catch((): MpMediaItem[] => []);
    const shelfTargets = scopedLibs.slice(0, 4);
    const shelfPromises: Promise<TvLibraryLatestShelf | null>[] = shelfTargets.map((lib: MpMediaServerLibrary) => {
      const isMusic = isTvMusicLibrary(lib);
      return repo.fetchMediaServerLibraryPage(
        serverName,
        lib.id,
        isMusic ? 'MusicAlbum' : '',
        '',
        'date_created',
        '',
        0,
        12,
        '',
        false
      ).then((page): TvLibraryLatestShelf | null => {
        if (page.items.length === 0) { return null; }
        return { library: lib, items: page.items, isMusic: isMusic };
      }).catch((): TvLibraryLatestShelf | null => null);
    });
    const boxSets = await boxPromise;
    const rawShelves = await Promise.all(shelfPromises);
    if (gen !== this.hubShelvesGeneration) { return; }
    this.hubCollections = boxSets;
    const validShelves: TvLibraryLatestShelf[] = [];
    rawShelves.forEach((s: TvLibraryLatestShelf | null) => {
      if (s !== null) { validShelves.push(s); }
    });
    this.hubPerLibraryShelves = validShelves;
    this.syncLibraryHubHeroAndBackdrop();
  }

  /** 首次进入发现页时并发加载多源线上榜单（与片库完全解耦）。 */
  private async ensureDiscoverTabLoaded(): Promise<void> {
    if (this.loadedDiscoverTab || this.loadingDiscover) { return; }
    this.loadingDiscover = true;
    const repo = MoviePilotRepository.shared();
    try {
      const results = await Promise.all([
        repo.fetchRecommend('tmdb_trending', 1).catch((): MpMediaItem[] => []),
        repo.fetchExplore('tmdb_movies', 'popularity.desc', 1).catch((): MpMediaItem[] => []),
        repo.fetchExplore('tmdb_tvs', 'popularity.desc', 1).catch((): MpMediaItem[] => []),
        repo.fetchDoubanShowing(1).catch((): MpMediaItem[] => []),
        repo.fetchDoubanTop250(1).catch((): MpMediaItem[] => []),
        repo.fetchMusicFeed('douban', 1).catch((): MpMusicAlbum[] => [])
      ]);
      this.discoverTrending = results[0];
      this.discoverMovies = results[1];
      this.discoverTvs = results[2];
      this.discoverDoubanShowing = results[3];
      this.discoverDoubanTop250 = results[4];
      this.discoverHotMusic = results[5];
      const firstHero = this.discoverTrending[0] || this.discoverMovies[0] || this.discoverTvs[0] || this.discoverDoubanShowing[0] || null;
      this.discoverHero = firstHero;
      if (this.activeTab === 'discover' && firstHero) {
        this.backdropUrl = firstHero.backdropUrl || firstHero.posterUrl;
      }
      this.loadedDiscoverTab = true;
    } finally {
      this.loadingDiscover = false;
    }
  }

  /** 共享拉取全部媒体库目录（含音乐分库，片库页与音乐页复用，避免重复请求 `/mediaserver/library`）。 */
  private async ensureLibrariesCatalogLoaded(): Promise<MpMediaServerLibrary[]> {
    if (this.loadedLibrariesCatalog) {
      return this.allMediaServerLibraries;
    }
    const repo = MoviePilotRepository.shared();
    const allLibs = await repo.fetchMediaServerLibraries().catch((): MpMediaServerLibrary[] => []);
    this.allMediaServerLibraries = allLibs;
    this.libraries = allLibs;
    this.loadedLibrariesCatalog = true;
    return allLibs;
  }

  /** 首次进入分库全屏浏览页时按需加载并缓存在内存中。 */
  private async ensureLibraryTabLoaded(initialLib?: MpMediaServerLibrary): Promise<void> {
    if (this.loadingLibraryTab) { return; }
    this.loadingLibraryTab = true;
    try {
      await this.ensureLibrariesCatalogLoaded();
      if (initialLib) {
        await this.selectLibrary(initialLib);
      } else if (!this.loadedLibraryTab || this.libraryItems.length === 0) {
        const targetServer = this.hubActiveServer || this.selectedLibServer;
        const scoped = targetServer.length > 0
          ? this.libraries.filter((l: MpMediaServerLibrary): boolean => l.serverName === targetServer)
          : this.libraries;
        const first = scoped.length > 0 ? scoped[0] : this.libraries[0];
        if (first) {
          await this.selectLibrary(first);
        }
      }
      this.loadedLibraryTab = true;
    } finally {
      this.loadingLibraryTab = false;
    }
  }

  /** 首次进入音乐标签页时并发加载推荐歌单与媒体库音乐，切走后保留内存状态。 */
  private async ensureMusicTabLoaded(): Promise<void> {
    if (this.loadedMusicTab || this.loadingMusicTab) { return; }
    this.loadingMusicTab = true;
    const repo = MoviePilotRepository.shared();
    try {
      const pair = await Promise.all([
        repo.fetchMusicFeed('douban', 1).catch((): MpMusicAlbum[] => []),
        this.ensureLibrariesCatalogLoaded()
      ]);
      this.musicAlbums = pair[0];
      const allLibs = pair[1];
      const musicLib = allLibs.find((l: MpMediaServerLibrary) => ['music', '音乐'].includes(l.type.toLowerCase()));
      if (musicLib) {
        this.musicLibraryItems = await repo.browseMediaServerLibrary(musicLib.serverName, musicLib.id, 0, 36)
          .catch((): MpMediaItem[] => []);
        if (this.musicLibraryItems.length > 0) {
          this.musicMode = 'library';
        }
      }
      this.loadedMusicTab = true;
    } finally {
      this.loadingMusicTab = false;
    }
  }

  /** 首次进入追剧日历标签页时按需拉取日期窗口并保留内存缓存。 */
  private async ensureCalendarTabLoaded(): Promise<void> {
    if (this.loadedCalendarTab || this.loadingCalendarTab) { return; }
    this.loadingCalendarTab = true;
    const repo = MoviePilotRepository.shared();
    try {
      const now = new Date();
      const start = new Date(now.getTime() - 6 * 86400 * 1000);
      const end = new Date(now.getTime() + 30 * 86400 * 1000);
      this.calendarItems = await repo.fetchSubscribeCalendar(this.formatIso(start), this.formatIso(end))
        .catch((): MpCalendarEpisodeItem[] => []);
      this.selectedCalDate = this.formatIso(now);
      this.loadedCalendarTab = true;
    } finally {
      this.loadingCalendarTab = false;
    }
  }

  /** 顶部导航切换入口：按需懒加载目标标签页并保留既有缓存。 */
  private switchTab(tab: string): void {
    if (this.activeTab === tab) {
      if (tab === 'library' && this.librarySubView.length > 0) {
        this.librarySubView = '';
        this.syncLibraryHubBackdrop();
      }
      return;
    }
    this.activeTab = tab;
    if (tab === 'library') {
      this.librarySubView = '';
      this.syncLibraryHubBackdrop();
    } else if (tab === 'discover') {
      this.ensureDiscoverTabLoaded().catch(() => {});
      if (this.discoverHero) {
        this.backdropUrl = this.discoverHero.backdropUrl || this.discoverHero.posterUrl;
      }
    } else if (tab === 'subscribe') {
      if (this.subscriptions.length === 0 && !this.loadingSubs) {
        this.loadSubscriptionsPage(true, true).catch(() => {});
      }
    } else if (tab === 'music') {
      this.ensureMusicTabLoaded().catch(() => {});
    } else if (tab === 'calendar') {
      this.ensureCalendarTabLoaded().catch(() => {});
    }
  }

  /** 在片库中枢切换当前服务器，刷新各货架与默认 Hero。 */
  private selectHubServer(serverName: string): void {
    if (serverName === this.hubActiveServer) { return; }
    this.hubActiveServer = serverName;
    this.heroMedia = null;
    this.hubCollections = [];
    this.hubPerLibraryShelves = [];
    this.syncLibraryHubHeroAndBackdrop();
    this.loadActiveServerShelves(serverName).catch(() => {});
  }

  private scopedHubLibraries(serverName: string = this.hubActiveServer): MpMediaServerLibrary[] {
    if (serverName.length === 0) { return this.libraries; }
    return this.libraries.filter((l: MpMediaServerLibrary): boolean => l.serverName === serverName);
  }

  private isHeroDirectlyPlayable(hero: MpMediaItem): boolean {
    if (hero.id.length === 0) { return false; }
    const isContinueItem = this.continueWatching.some((c: MpMediaItem): boolean => c.id === hero.id);
    if (isContinueItem) { return true; }
    return hero.type !== '电视剧' && !hero.type.includes('音乐');
  }

  private scopedHubContinue(): MpMediaItem[] {
    if (this.hubActiveServer.length === 0) { return this.continueWatching; }
    return this.continueWatching.filter((it: MpMediaItem): boolean => it.serverName === this.hubActiveServer);
  }

  private scopedHubFavorites(): MpMediaItem[] {
    if (this.hubActiveServer.length === 0) { return this.favoriteItems; }
    return this.favoriteItems.filter((it: MpMediaItem): boolean => it.serverName === this.hubActiveServer);
  }

  private scopedHubLatest(): MpMediaItem[] {
    if (this.hubActiveServer.length === 0) { return this.latestItems; }
    return this.latestItems.filter((it: MpMediaItem): boolean => it.serverName === this.hubActiveServer);
  }

  private syncLibraryHubHeroAndBackdrop(): void {
    const cw = this.scopedHubContinue();
    const nonMusicShelf = this.hubPerLibraryShelves.find((s: TvLibraryLatestShelf): boolean => !s.isMusic && s.items.length > 0);
    const lat = this.scopedHubLatest();
    const fav = this.scopedHubFavorites();
    const fallbackHero = cw[0] || nonMusicShelf?.items[0] || lat[0] || fav[0] || null;
    if (!this.heroMedia || (this.hubActiveServer.length > 0 && this.heroMedia.serverName !== this.hubActiveServer)) {
      this.heroMedia = fallbackHero;
    }
    this.syncLibraryHubBackdrop();
  }

  private syncLibraryHubBackdrop(): void {
    if (this.activeTab === 'library' && this.librarySubView.length === 0 && this.heroMedia) {
      this.backdropUrl = this.heroMedia.backdropUrl || this.heroMedia.posterUrl;
    }
  }

  private openLibraryBrowser(lib?: MpMediaServerLibrary): void {
    this.librarySubView = 'browser';
    this.ensureLibraryTabLoaded(lib).catch(() => {});
  }

  private currentSelectedLibrary(): MpMediaServerLibrary | null {
    for (let i = 0; i < this.libraries.length; i++) {
      if (this.libraries[i].id === this.selectedLibId && this.libraries[i].serverName === this.selectedLibServer) {
        return this.libraries[i];
      }
    }
    return null;
  }

  private isCurrentBrowserMusic(): boolean {
    const cur = this.currentSelectedLibrary();
    return cur !== null && isTvMusicLibrary(cur);
  }

  private filteredSubFavorites(): MpMediaItem[] {
    const list = this.scopedHubFavorites();
    if (this.favSubFilter === '电影') {
      return list.filter((it: MpMediaItem): boolean => it.type.includes('电影') || it.type.toLowerCase() === 'movie');
    }
    if (this.favSubFilter === '剧集') {
      return list.filter((it: MpMediaItem): boolean => {
        const t = it.type.toLowerCase();
        return t.includes('剧') || t.includes('tv') || t.includes('series');
      });
    }
    if (this.favSubFilter === '音乐') {
      return list.filter((it: MpMediaItem): boolean => {
        const t = it.type.toLowerCase();
        return t.includes('音乐') || t.includes('music') || t.includes('audio');
      });
    }
    return list;
  }

  /** 将内部保留名转换为智慧屏展示名称。 */
  private tvServerLabel(server: string): string {
    return server === 'MoviePilot Local' ? '本地' : server;
  }

  /** 提取当前媒体库中包含的所有不重复服务器名称。 */
  private libraryServerNames(): string[] {
    const seen = new Set<string>();
    const names: string[] = [];
    this.libraries.forEach((lib: MpMediaServerLibrary) => {
      if (lib.serverName.length > 0 && !seen.has(lib.serverName)) {
        seen.add(lib.serverName);
        names.push(lib.serverName);
      }
    });
    return names;
  }

  /** 合集按服务器聚合（跳过不支持合集的本地库）；媒体库按当前选中服务器过滤分库。 */
  private visibleLibraries(): MpMediaServerLibrary[] {
    if (this.activeTab === 'collections') {
      const seen = new Set<string>();
      const servers: MpMediaServerLibrary[] = [];
      this.libraries.forEach((lib: MpMediaServerLibrary) => {
        if (lib.serverName === 'MoviePilot Local' || lib.serverType === 'local' || seen.has(lib.serverName)) { return; }
        seen.add(lib.serverName);
        servers.push({ id: '', type: 'BoxSet', serverName: lib.serverName, name: this.tvServerLabel(lib.serverName), imageUrl: '' });
      });
      return servers;
    }
    if (this.selectedLibServer.length > 0) {
      const filtered = this.libraries.filter((lib: MpMediaServerLibrary) => lib.serverName === this.selectedLibServer);
      if (filtered.length > 0) { return filtered; }
    }
    return this.libraries;
  }

  /** 在多服务器模式下切换活动服务器，并自动选中该服务器的首个分库。 */
  private selectLibraryServer(serverName: string): void {
    if (serverName === this.selectedLibServer) { return; }
    const first = this.libraries.find((lib: MpMediaServerLibrary) => lib.serverName === serverName);
    if (first) {
      this.selectLibrary(first).catch(() => {});
    }
  }

  /** 切换库时立即清空旧候选，避免加载失败后从其他库发起播放。 */
  private async selectLibrary(lib: MpMediaServerLibrary): Promise<void> {
    this.selectedLibId = lib.id;
    this.selectedLibServer = lib.serverName;
    this.libraryItems = [];
    this.libraryOffset = 0;
    this.nextOffset = 0;
    this.libraryHasMore = false;
    this.libraryLoadMoreFailed = false;
    await this.loadLibraryPage(lib.serverName, lib.id, false);
  }

  /** 连续分页加载媒体库海报，支持首屏自动填满与滚底自动续页。 */
  private async loadLibraryPage(serverName: string, libId: string, append: boolean = false, retry: boolean = false): Promise<void> {
    if (append && (this.loadingLib || this.loadingMoreLib || !this.libraryHasMore || (this.libraryLoadMoreFailed && !retry))) {
      return;
    }
    const epoch = append ? this.libraryGeneration : ++this.libraryGeneration;
    const offset = append ? this.nextOffset : 0;
    if (append) {
      this.loadingMoreLib = true;
      this.libraryLoadMoreFailed = false;
    } else {
      this.loadingLib = true;
      this.loadingMoreLib = false;
      this.libraryLoadMoreFailed = false;
      this.libraryHasMore = false;
      this.nextOffset = 0;
    }
    try {
      const musicMode = this.isCurrentBrowserMusic();
      const page = await MoviePilotRepository.shared().fetchMediaServerLibraryPage(
        serverName,
        libId,
        musicMode ? 'MusicAlbum' : (libId ? '' : 'BoxSet'),
        '',
        this.sortBy,
        '',
        offset,
        TvIndex.LIBRARY_PAGE_SIZE,
        '',
        musicMode ? false : this.unplayedOnly
      );
      if (epoch !== this.libraryGeneration) { return; }
      this.libraryOffset = offset;
      this.nextOffset = page.hasMore && page.nextStartIndex > offset ? page.nextStartIndex : 0;
      this.libraryHasMore = page.hasMore && page.nextStartIndex > offset;
      this.libraryTotalCount = page.totalCount;
      if (append) {
        const merged = this.libraryItems.slice();
        const seen = new Set<string>(merged.map((it: MpMediaItem): string => it.id));
        for (let i = 0; i < page.items.length; i++) {
          if (!seen.has(page.items[i].id)) {
            merged.push(page.items[i]);
            seen.add(page.items[i].id);
          }
        }
        this.libraryItems = merged;
      } else {
        this.libraryItems = page.items;
      }
      if (this.activeTab === 'library' && !append) {
        const folder = this.libraries.find((lib: MpMediaServerLibrary) => lib.serverName === serverName && lib.id === libId);
        this.backdropUrl = folder?.hasLocalCover ? folder.imageUrl :
          (this.libraryItems[0]?.backdropUrl || this.libraryItems[0]?.posterUrl || '');
      }
    } catch {
      if (epoch === this.libraryGeneration) {
        if (append) {
          this.libraryLoadMoreFailed = true;
        } else {
          this.getUIContext().getPromptAction().showToast({ message: '媒体库加载失败，请重试' });
        }
      }
    } finally {
      if (epoch === this.libraryGeneration) {
        this.loadingLib = false;
        this.loadingMoreLib = false;
      }
    }
  }

  private loadNextLibraryPage(retry: boolean = false): void {
    if (this.selectedLibServer.length === 0) { return; }
    this.loadLibraryPage(this.selectedLibServer, this.selectedLibId, true, retry).catch(() => {});
  }

  /** 当前订阅分类是否允许缺失集数排序。 */
  private allowsSubLackEpisodeSort(): boolean {
    return this.subFilter === '全部' || this.subFilter === '电视剧';
  }

  private effectiveSubSortMode(): string {
    return normalizeSubscribeSortMode(this.subSortMode, this.allowsSubLackEpisodeSort());
  }

  private subSortLabel(): string {
    const mode = this.effectiveSubSortMode();
    const opt = availableSubscribeSortOptions(this.allowsSubLackEpisodeSort())
      .find((item: SubscribeSortOption): boolean => item.value === mode);
    return opt ? opt.label : '添加时间';
  }

  private canEnterSubSortMode(): boolean {
    return subscribeOrderConfigKey(this.subFilter) !== null &&
      this.subCommittedQuery.length === 0 &&
      !this.subIsBatchMode;
  }

  /** 服务端分页加载订阅（支持筛选、全量搜索、服务端排序与翻页追加）。 */
  private async loadSubscriptionsPage(reset: boolean, forceRefresh: boolean = false, retry: boolean = false): Promise<void> {
    if (!reset && (this.loadingSubs || this.loadingMoreSubs || !this.subHasMore || (this.subLoadFailed && !retry))) {
      return;
    }
    const gen = reset ? ++this.subGeneration : this.subGeneration;
    const targetPage = reset ? 1 : this.subPage;
    if (reset) {
      this.loadingSubs = true;
      this.loadingMoreSubs = false;
      this.subLoadFailed = false;
      this.subPage = 1;
      this.subHasMore = false;
    } else {
      this.loadingMoreSubs = true;
      this.subLoadFailed = false;
    }
    const mode = this.effectiveSubSortMode();
    try {
      const result = await MoviePilotRepository.shared().fetchSubscriptionsPage(
        targetPage,
        TvIndex.SUBSCRIBE_PAGE_SIZE,
        this.subFilter === '全部' ? '' : this.subFilter,
        'all',
        this.subCommittedQuery,
        subscribeServerSortBy(mode),
        subscribeServerSortOrder(mode),
        forceRefresh
      );
      if (gen !== this.subGeneration) { return; }
      if (reset) {
        this.subscriptions = result.items;
      } else {
        const merged = this.subscriptions.slice();
        const seen = new Set<number>(merged.map((s: MpSubscribeItem): number => s.id));
        for (let i = 0; i < result.items.length; i++) {
          if (!seen.has(result.items[i].id)) {
            merged.push(result.items[i]);
            seen.add(result.items[i].id);
          }
        }
        this.subscriptions = merged;
      }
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
        this.loadingSubs = false;
        this.loadingMoreSubs = false;
      }
    }
  }

  private onTvSubQueryChanged(value: string): void {
    this.subQuery = value;
    clearTimeout(this.subSearchTimer);
    this.subSearchTimer = setTimeout(() => {
      const next = this.subQuery.trim();
      if (next !== this.subCommittedQuery) {
        this.subCommittedQuery = next;
        if (next.length > 0 && this.subIsSortMode) { this.subIsSortMode = false; }
        this.loadSubscriptionsPage(true).catch(() => {});
      }
    }, 250);
  }

  private cycleTvSubSort(): void {
    const options = availableSubscribeSortOptions(this.allowsSubLackEpisodeSort());
    const current = this.effectiveSubSortMode();
    const idx = options.findIndex((opt: SubscribeSortOption): boolean => opt.value === current);
    const next = options[(idx + 1) % options.length];
    this.subSortMode = next.value;
    if (next.value !== 'custom' && this.subIsSortMode) { this.subIsSortMode = false; }
    this.loadSubscriptionsPage(true).catch(() => {});
  }

  private async toggleTvSubSortMode(): Promise<void> {
    if (this.subIsSortMode) {
      this.subIsSortMode = false;
      return;
    }
    const key = subscribeOrderConfigKey(this.subFilter);
    if (!key) { return; }
    this.subIsBatchMode = false;
    this.subSelectedIds = [];
    this.subIsSortMode = true;
    this.subSortMode = 'custom';
    this.subCustomOrderIds = await MoviePilotRepository.shared().fetchUserConfigOrder(key);
    await this.loadSubscriptionsPage(true, true);
  }

  private async moveTvSubscription(subId: number, delta: number): Promise<void> {
    if (this.subSavingOrder) { return; }
    const idx = this.subscriptions.findIndex((s: MpSubscribeItem): boolean => s.id === subId);
    const target = idx + delta;
    if (idx < 0 || target < 0 || target >= this.subscriptions.length) { return; }
    const key = subscribeOrderConfigKey(this.subFilter);
    if (!key) { return; }
    const prev = this.subscriptions.slice();
    const next = this.subscriptions.slice();
    const moved = next.splice(idx, 1)[0];
    next.splice(target, 0, moved);
    this.subscriptions = next;
    const merged = mergeSubscribeOrderIds(next.map((s: MpSubscribeItem): number => s.id), this.subCustomOrderIds);
    this.subSavingOrder = true;
    try {
      const ok = await MoviePilotRepository.shared().saveUserConfigOrder(key, merged);
      if (ok) {
        this.subCustomOrderIds = merged;
      } else {
        this.subscriptions = prev;
        this.getUIContext().getPromptAction().showToast({ message: '保存排序失败，已还原' });
      }
    } catch {
      this.subscriptions = prev;
      this.getUIContext().getPromptAction().showToast({ message: '保存排序失败，已还原' });
    } finally {
      this.subSavingOrder = false;
    }
  }

  private toggleTvSubBatchMode(): void {
    if (this.subIsBatchMode) {
      this.subIsBatchMode = false;
      this.subSelectedIds = [];
      return;
    }
    this.subIsSortMode = false;
    this.subIsBatchMode = true;
    this.subSelectedIds = [];
  }

  private isTvSubSelected(id: number): boolean {
    return this.subSelectedIds.indexOf(id) >= 0;
  }

  private toggleTvSubSelect(id: number): void {
    if (this.isTvSubSelected(id)) {
      this.subSelectedIds = this.subSelectedIds.filter((x: number) => x !== id);
    } else {
      this.subSelectedIds = this.subSelectedIds.concat([id]);
    }
  }

  private toggleTvSubSelectAll(): void {
    const loaded = this.subscriptions.map((s: MpSubscribeItem): number => s.id);
    const allSelected = loaded.length > 0 && loaded.every((id: number) => this.isTvSubSelected(id));
    if (allSelected) {
      this.subSelectedIds = [];
    } else {
      const next = this.subSelectedIds.slice();
      for (let i = 0; i < loaded.length; i++) {
        if (next.indexOf(loaded[i]) < 0) { next.push(loaded[i]); }
      }
      this.subSelectedIds = next;
    }
  }

  private async batchTvUpdateSubState(state: string): Promise<void> {
    if (this.subBatchMutating || this.subSelectedIds.length === 0) { return; }
    this.subBatchMutating = true;
    const ids = this.subSelectedIds.slice();
    let okCount = 0;
    try {
      const repo = MoviePilotRepository.shared();
      for (let i = 0; i < ids.length; i++) {
        if (await repo.updateSubscribeStatus(ids[i], state)) { okCount += 1; }
      }
      this.getUIContext().getPromptAction().showToast({
        message: state === 'R' ? `已启用 ${okCount}/${ids.length} 项订阅` : `已暂停 ${okCount}/${ids.length} 项订阅`
      });
      this.subSelectedIds = [];
      await this.loadSubscriptionsPage(true, true);
    } finally {
      this.subBatchMutating = false;
    }
  }

  private confirmTvBatchDeleteSubs(): void {
    if (this.subBatchMutating || this.subSelectedIds.length === 0) { return; }
    const count = this.subSelectedIds.length;
    this.getUIContext().showAlertDialog({
      title: `批量取消订阅（${count}）`,
      message: `确认取消选中的 ${count} 项订阅吗？已下载到媒体库的文件不会受影响。`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: () => {
          this.performTvBatchDeleteSubs().catch(() => {});
        }
      }
    });
  }

  private async performTvBatchDeleteSubs(): Promise<void> {
    if (this.subBatchMutating || this.subSelectedIds.length === 0) { return; }
    this.subBatchMutating = true;
    const ids = this.subSelectedIds.slice();
    let okCount = 0;
    try {
      const repo = MoviePilotRepository.shared();
      for (let i = 0; i < ids.length; i++) {
        if (await repo.deleteSubscribe(ids[i])) { okCount += 1; }
      }
      this.getUIContext().getPromptAction().showToast({ message: `已取消 ${okCount}/${ids.length} 项订阅` });
      this.subSelectedIds = [];
      this.subIsBatchMode = false;
      this.loadedCalendarTab = false;
      await this.loadSubscriptionsPage(true, true);
    } finally {
      this.subBatchMutating = false;
    }
  }

  private tvSubTypeCount(tab: string): number {
    if (tab === '全部') { return this.subTypeCounts.all; }
    if (tab === '电影') { return this.subTypeCounts.movie; }
    if (tab === '电视剧') { return this.subTypeCounts.tv; }
    if (tab === '音乐') { return this.subTypeCounts.music; }
    return this.subTotal;
  }

  /** 按当前周发起请求，不把旧周响应写入新周。 */
  private async refreshCalendar(): Promise<void> {
    const epoch = ++this.calendarGeneration;
    const slots = this.weekSlots();
    const items = await MoviePilotRepository.shared().fetchSubscribeCalendar(slots[0].iso, slots[6].iso)
      .catch((): MpCalendarEpisodeItem[] => []);
    if (epoch === this.calendarGeneration) { this.calendarItems = items; }
  }

  /** 获取视频播放清单并保留剧集队列，失败时提示用户检查连接后重试。 */
  private async playServerVideo(
    itemId: string, server: string, title: string, poster: string,
    queue?: HarmonyQueueItem[], queueIndex: number = 0
  ): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const intent: TvVideoIntent = {
      itemId: itemId, server: server, title: title, poster: poster, queue: queue, index: queueIndex,
      epoch: ++this.playbackEpoch, owner: repo.settingsSessionGeneration()
    };
    const detail = await repo.fetchMediaServerDetail(itemId, server).catch(() => null);
    if (!this.isCurrentVideo(intent)) { return; }
    const options = (detail?.mediaSources ?? []).filter((src: MpMediaServerSource) => src.id.length > 0);
    if (options.length > 1) {
      this.pendingVideo = intent;
      this.versionOptions = options;
      this.bestVersion = recommendedEdition(options, '', supportsHdr());
      this.showVersionPicker = true;
      return;
    }
    await this.startSelectedVideo(intent, options[0]);
  }

  /** 请求返回时验证本次起播仍属于原始账号与原始点击。 */
  private isCurrentVideo(intent: TvVideoIntent): boolean {
    return intent.epoch === this.playbackEpoch && intent.owner === MoviePilotRepository.shared().settingsSessionGeneration();
  }

  /** 所选媒体源绑定在当前请求上，换集只保留版本特征。 */
  private async startSelectedVideo(intent: TvVideoIntent, source?: MpMediaServerSource): Promise<void> {
    if (!this.isCurrentVideo(intent)) { return; }
    const repo = MoviePilotRepository.shared();
    const stream = await repo.fetchVideoStreamInfo(intent.itemId, intent.server, source?.id ?? '').catch(() => null);
    if (!this.isCurrentVideo(intent)) { return; }
    if (!stream || !stream.contentUrl || (source && stream.mediaSourceId && source.id !== stream.mediaSourceId)) {
      this.getUIContext().getPromptAction().showToast({ message: '当前版本不可用，请重新选择' });
      return;
    }
    const request = buildPlaybackRequestFromStreamInfo(stream, intent.title, '', {
      overrideArtworkUrl: intent.poster, queue: intent.queue, queueIndex: intent.index
    });
    if (source) {
      request.sourceContainer = source.container;
      request.editionProfile = editionSignature(source);
      request.editionLabel = playbackEditionLabel(source);
    }
    this.playerRequest = request;
  }

  /** 遥控器可选择所有版本，优先聚焦当前显示设备适合的版本。 */
  @Builder
  private versionPicker() {
    Column({ space: 12 }) {
      Text('选择播放版本').fontSize(22).fontColor(Color.White)
      List({ space: 10 }) {
        ForEach(this.versionOptions, (source: MpMediaServerSource, index: number) => {
          ListItem() {
            Button((this.bestVersion === index ? '推荐 · ' : '') + (source.name || ('版本 ' + (index + 1).toString())) +
              '  ' + playbackEditionLabel(source))
              .fontSize(16).width('100%').height(52).defaultFocus(index === this.bestVersion)
              .onClick(() => {
                const intent = this.pendingVideo;
                this.pendingVideo = undefined;
                this.showVersionPicker = false;
                if (intent) { this.startSelectedVideo(intent, source).catch(() => {}); }
              })
          }
        }, (source: MpMediaServerSource) => source.id)
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').padding(28)
  }

  /** 从媒体库专辑取单曲；推荐专辑沿用手机端的真实入库曲目匹配。 */
  private async playMusicAlbum(local: MpMediaItem | null, album?: MpMusicAlbum): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const current = (): boolean => owner === repo.settingsSessionGeneration() && this.activeTab === 'music';
    let queue: HarmonyQueueItem[] = [];
    try {
      if (local) {
        const tracks = await repo.fetchMediaServerAlbumTracks(local.serverName, local.serverItemId || local.id);
        queue = tracks.filter((track: MpMediaServerEpisode): boolean => track.itemType.toLowerCase() === 'audio')
          .map((track: MpMediaServerEpisode): HarmonyQueueItem => ({
            itemId: track.itemId, server: track.server || local.serverName, title: track.title,
            subtitle: track.subtitle, album: local.title, artworkUrl: track.posterUrl || local.posterUrl
          }));
      } else if (album) {
        const detail = await repo.fetchMusicAlbumDetail(album.albumId || album.mediaId || album.id,
          album.mediaSource || album.source, album.releaseId ?? '');
        if (detail && current()) {
          const matches = await repo.fetchMusicAlbumMatches(detail, current);
          detail.tracks.forEach((track: MpMusicTrackItem, index: number) => {
            const item = matches.get(index);
            if (item && item.serverItemId) {
              const queued: HarmonyQueueItem = {
                itemId: item.serverItemId, server: item.serverName, title: track.title,
                artist: track.artist, album: detail.title, artworkUrl: album.coverUrl
              };
              queue.push(queued);
            }
          });
        }
      }
      if (!current()) { return; }
      const first = queue[0];
      const stream = first ? await repo.fetchVideoStreamInfo(first.itemId, first.server ?? '') : null;
      if (!current()) { return; }
      if (!stream || stream.mediaType !== 'audio' || stream.contentUrl.length === 0) {
        this.getUIContext().getPromptAction().showToast({ message: '该专辑没有可播放的音源' });
        return;
      }
      this.playerRequest = buildPlaybackRequestFromStreamInfo(stream, first.title, first.subtitle ?? '', {
        overrideArtworkUrl: first.artworkUrl, queue: queue, queueIndex: 0
      });
    } catch {
      if (current()) { this.getUIContext().getPromptAction().showToast({ message: '音频加载失败，请重试' }); }
    }
  }

  /** 搜索记录随实例与账号切换，不共享成员的检索内容。 */
  private restoreSearch(): void {
    this.resetSearch('');
    this.history = this.recentSearch.restore(this.getUIContext().getHostContext(), this.serverUrl, this.userName);
  }

  /** 输入变化以及清空操作均使在途响应失效。 */
  private resetSearch(keyword: string): void {
    this.searchGeneration++;
    this.searchQuery = keyword;
    this.searchResults = [];
    this.searching = false;
    this.searchFailed = false;
    this.searched = false;
  }

  /** 区分已入库影视、在线影视和音乐三类检索。 */
  private async runSearch(keyword: string): Promise<void> {
    const clean = keyword.trim();
    this.resetSearch(clean);
    if (!clean) { return; }
    const generation = this.searchGeneration;
    this.history = this.recentSearch.save(this.history, clean);
    this.searching = true;
    try {
      const kind = this.searchKind === '媒体库' ? 'library' : (this.searchKind === '音乐' ? 'music' : 'media');
      const items = await MoviePilotRepository.shared().searchMedia(clean, kind);
      if (generation !== this.searchGeneration) { return; }
      this.searchResults = items;
      if (items.length > 0) { this.backdropUrl = items[0].backdropUrl || items[0].posterUrl; }
    } catch {
      if (generation === this.searchGeneration) { this.searchFailed = true; }
    } finally {
      if (generation === this.searchGeneration) { this.searching = false; this.searched = true; }
    }
  }

  private filteredSubscriptions(): MpSubscribeItem[] {
    return this.subscriptions;
  }

  private totalSubEpisodes(): number {
    let total = 0;
    for (let i = 0; i < this.subscriptions.length; i++) {
      total += Math.max(0, this.subscriptions[i].totalEpisode);
    }
    return total;
  }

  private doneSubEpisodes(): number {
    let done = 0;
    for (let i = 0; i < this.subscriptions.length; i++) {
      done += Math.max(0, this.subscriptions[i].totalEpisode - this.subscriptions[i].lackEpisode);
    }
    return done;
  }

  private weekSlots(): TvWeekDaySlot[] {
    const weekdays = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
    const base = new Date();
    const startMs = base.getTime() + this.calWeekOffset * 7 * 86400 * 1000;
    const slots: TvWeekDaySlot[] = [];
    for (let i = 0; i < 7; i++) {
      const d = new Date(startMs + i * 86400 * 1000);
      const iso = this.formatIso(d);
      let cnt = 0;
      for (let j = 0; j < this.calendarItems.length; j++) {
        if (this.calendarItems[j].airDate === iso) { cnt += 1; }
      }
      slots.push({
        iso: iso,
        weekday: weekdays[d.getDay()],
        dayNum: String(d.getDate()),
        count: cnt
      });
    }
    return slots;
  }

  private activeCalendarItems(): MpCalendarEpisodeItem[] {
    if (this.selectedCalDate.length === 0) { return this.calendarItems; }
    return this.calendarItems.filter((c: MpCalendarEpisodeItem) => c.airDate === this.selectedCalDate);
  }

  private selectedCalHeading(): string {
    const parts = this.selectedCalDate.split('-');
    if (parts.length === 3) {
      return `${Number(parts[1])} 月 ${Number(parts[2])} 日更新`;
    }
    return '今日更新';
  }

  private selectedCalMonthHeading(): string {
    const parts = this.selectedCalDate.split('-');
    if (parts.length === 3) {
      return `${parts[0]} 年 ${Number(parts[1])} 月`;
    }
    const now = new Date();
    return `${now.getFullYear()} 年 ${now.getMonth() + 1} 月`;
  }

  private currentLibCountText(): string {
    if (this.libraryTotalCount >= 0) {
      return `${this.libraryTotalCount} 项`;
    }
    for (let i = 0; i < this.libraries.length; i++) {
      if (this.libraries[i].id === this.selectedLibId && this.libraries[i].serverName === this.selectedLibServer) {
        const cnt = this.libraries[i].itemCount || this.libraryItems.length;
        return `${cnt} 项`;
      }
    }
    return `${this.libraryItems.length} 项`;
  }

  private subToMediaItem(sub: MpSubscribeItem): MpMediaItem {
    const src: string = sub.mediaSource || 'themoviedb';
    const mid: string = sub.mediaId || '';
    return {
      id: String(sub.id),
      mediaId: mid,
      tmdbId: src === 'themoviedb' ? mid : '',
      doubanId: src === 'douban' ? mid : '',
      title: sub.name,
      enTitle: '',
      year: sub.year,
      type: sub.type,
      overview: sub.description,
      vote: sub.vote,
      posterUrl: sub.posterUrl,
      backdropUrl: sub.backdropUrl,
      logoUrl: '',
      source: src,
      inLibrary: false,
      subtitle: '',
      percent: 0,
      serverName: '',
      playUrl: ''
    };
  }

  private isSharpHeroActive(): boolean {
    if (!this.authenticated || this.showConnect || this.showProfile) { return false; }
    if (this.detailRoute !== null) { return true; }
    return this.activeTab === 'discover' || (this.activeTab === 'library' && this.librarySubView.length === 0);
  }

  @Builder
  private topNavigationBar() {
    Row() {
      // 左侧官方 BrandMark
      Row({ space: 9 }) {
        Image($r('app.media.brandmark')).width(28).height(28).borderRadius(7)
        Text('MoviePilot')
          .fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
      }

      Blank()

      // 中央精简 5 Tab 光学玻璃导航胶囊（片库 / 发现 / 订阅 / 日历 / 音乐）
      Row({ space: 2 }) {
        ForEach(this.visibleNavTabs(), (tab: string) => {
          TvPillButton({
            label: this.navLabels[tab] || tab,
            selected: this.activeTab === tab,
            ghost: true,
            onTap: () => {
              this.switchTab(tab);
            }
          })
        }, (tab: string) => tab)
      }
      .padding({ left: 5, right: 5, top: 3, bottom: 3 })
      .borderRadius(999)
      .backgroundColor(TvColors.GLASS_CAPSULE)
      .border({ width: 0.8, color: TvColors.HAIRLINE })

      Blank()

      // 右侧一体化工具玻璃胶囊（搜索 · 设置 · 成员紫色徽章）
      Row({ space: 4 }) {
        TvPillButton({
          label: '搜索',
          selected: this.activeTab === 'search',
          ghost: true,
          onTap: () => { this.activeTab = 'search'; }
        })
        Row({ space: 6 }) {
          Row() {
            Text((this.userName || 'A').substring(0, 1).toUpperCase())
              .fontSize(11).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          }
          .width(22).height(22).borderRadius(11).backgroundColor(TvColors.ACCENT)
          .justifyContent(FlexAlign.Center)
          Text(this.userName || '成员')
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY)
        }
        .padding({ left: 6, right: 12, top: 4, bottom: 4 })
        .borderRadius(999)
        .focusable(true)
        .border({ width: 2, color: this.focused === 'profile' ? '#FFFFFF' : Color.Transparent })
        .onFocus(() => { this.focused = 'profile'; })
        .onBlur(() => { this.focused = ''; })
        .onKeyEvent((e: KeyEvent) => { if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.showProfile = true; } })
        .onClick(() => { this.showProfile = true; })
      }
      .padding({ left: 5, right: 4, top: 3, bottom: 3 })
      .borderRadius(999)
      .backgroundColor(TvColors.GLASS_CAPSULE)
      .border({ width: 0.8, color: TvColors.HAIRLINE })
    }
    .width('100%')
    .padding({ left: 48, right: 48, top: 26, bottom: 10 })
  }

  /** TV 发现页：纯线上影视与音乐榜单，与媒体库彻底解耦。 */
  @Builder
  private discoverContent() {
    if (this.loadingDiscover && this.discoverTrending.length === 0 && this.discoverMovies.length === 0) {
      Column() { LoadingProgress().width(44).height(44).color(TvColors.PRIMARY_FILL) }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else if (this.discoverTrending.length === 0 && this.discoverMovies.length === 0 && this.discoverTvs.length === 0 &&
      this.discoverDoubanShowing.length === 0 && this.discoverDoubanTop250.length === 0 && this.discoverHotMusic.length === 0) {
      Column({ space: 12 }) {
        Text('当前未能加载发现榜单').fontSize(16).fontColor(TvColors.TEXT_SECONDARY)
        TvPillButton({
          label: '重试',
          primary: true,
          onTap: () => {
            this.loadedDiscoverTab = false;
            this.ensureDiscoverTabLoaded().catch(() => {});
          }
        })
      }
      .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else {
      Scroll() {
        Column({ space: 22 }) {
          if (this.discoverHero) {
            Column({ space: 8 }) {
              Row({ space: 7 }) {
                if (this.discoverHero.type.length > 0) {
                  Text(this.discoverHero.type).fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY)
                }
                if (this.discoverHero.year.length > 0) {
                  Text('·').fontSize(12.5).fontColor(TvColors.TEXT_MUTED)
                  Text(this.discoverHero.year).fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY)
                }
                if (this.discoverHero.vote > 0) {
                  Text('·').fontSize(12.5).fontColor(TvColors.TEXT_MUTED)
                  Text(`★ ${this.discoverHero.vote.toFixed(1)}`).fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(TvColors.GOLD)
                }
              }
              Text(this.discoverHero.title)
                .fontSize(36).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(2)
                .constraintSize({ maxWidth: 640 })
              Row({ space: 10 }) {
                TvPillButton({
                  label: '查看详情与订阅',
                  primary: true,
                  onTap: () => {
                    const h = this.discoverHero!;
                    this.detailRoute = { itemId: '', server: '', fallbackMedia: h };
                  }
                })
              }.margin({ top: 4 })
            }
            .width('100%')
            .padding({ left: 48, right: 48, top: 28, bottom: 4 })
            .alignItems(HorizontalAlign.Start)
          }

          if (this.discoverTrending.length > 0) {
            this.discoverPosterShelf('本周趋势', 'TMDB 热度榜', this.discoverTrending, 'tr')
          }
          if (this.discoverMovies.length > 0) {
            this.discoverPosterShelf('热门电影', `${this.discoverMovies.length} 部`, this.discoverMovies, 'mv')
          }
          if (this.discoverTvs.length > 0) {
            this.discoverPosterShelf('热门剧集', `${this.discoverTvs.length} 部`, this.discoverTvs, 'tv')
          }
          if (this.discoverDoubanShowing.length > 0) {
            this.discoverPosterShelf('豆瓣热映', '正在热映', this.discoverDoubanShowing, 'dbshow')
          }
          if (this.discoverDoubanTop250.length > 0) {
            this.discoverPosterShelf('豆瓣 Top250', '高分经典', this.discoverDoubanTop250, 'dbtop')
          }
          if (this.discoverHotMusic.length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('热门音乐').fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text('豆瓣新碟').fontSize(11.5).fontColor(TvColors.TEXT_MUTED)
              }.width('100%').padding({ left: 48, right: 48 })
              List({ space: 16 }) {
                ForEach(this.discoverHotMusic.slice(0, 16), (album: MpMusicAlbum) => {
                  ListItem() {
                    TvPosterCard({
                      title: album.title,
                      subtitle: album.artist || album.year,
                      imageUrl: album.coverUrl,
                      cardWidth: 138,
                      aspectRatioVal: 1,
                      isMusicPlaceholder: true,
                      onCardFocus: () => { if (album.coverUrl.length > 0) { this.backdropUrl = album.coverUrl; } },
                      onTap: () => { this.switchTab('music'); }
                    })
                  }
                }, (album: MpMusicAlbum) => `disc_mu_${album.id}_${album.title}`)
                ListItem() {
                  TvMoreActionCard({
                    title: '音乐厅',
                    subtitle: '全部榜单',
                    cardWidth: 134,
                    cardHeight: 138,
                    onTap: () => { this.switchTab('music'); }
                  })
                }
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .padding({ top: 10, bottom: 10 })
              .width('100%')
              .height(216)
            }.alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({ bottom: 44 })
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  @Builder
  private discoverPosterShelf(title: string, trailing: string, list: MpMediaItem[], keyPrefix: string) {
    Column({ space: 10 }) {
      Row() {
        Text(title).fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
        Blank()
        if (trailing.length > 0) {
          Text(trailing).fontSize(11.5).fontColor(TvColors.TEXT_MUTED)
        }
      }.width('100%').padding({ left: 48, right: 48 })
      List({ space: 16 }) {
        ForEach(list, (item: MpMediaItem) => {
          ListItem() {
            TvPosterCard({
              title: item.title,
              subtitle: item.year || item.type,
              imageUrl: item.posterUrl || item.backdropUrl,
              badge: item.vote > 0 ? `★ ${item.vote.toFixed(1)}` : '',
              cardWidth: 132,
              onCardFocus: () => {
                this.discoverHero = item;
                this.backdropUrl = item.backdropUrl || item.posterUrl;
              },
              onTap: () => { this.detailRoute = { itemId: '', server: '', fallbackMedia: item }; }
            })
          }
        }, (item: MpMediaItem) => `${keyPrefix}_${item.id}_${item.title}`)
      }
      .listDirection(Axis.Horizontal)
      .contentStartOffset(48)
      .contentEndOffset(48)
      .padding({ top: 10, bottom: 10 })
      .width('100%')
      .height(268)
    }.alignItems(HorizontalAlign.Start)
  }

  /** TV 独立片库中枢（Layer 1）：内联服务器切换 + 动态 Hero + 继续观看 → 我的收藏紧凑横卡 → 我的媒体库 → 系列合集 → 最新 · 各分库。 */
  @Builder
  private libraryHubContent() {
    if (this.loadingHome && this.latestItems.length === 0 && this.continueWatching.length === 0 && this.allMediaServerLibraries.length === 0) {
      Column() { LoadingProgress().width(44).height(44).color(TvColors.PRIMARY_FILL) }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else {
      Scroll() {
        Column({ space: 22 }) {
          // 顶部服务器切换胶囊 + 焦点 Hero 舞台
          Column({ space: 9 }) {
            if (this.hubServers.length > 1) {
              Row({ space: 2 }) {
                ForEach(this.hubServers, (srv: string) => {
                  TvPillButton({
                    label: this.tvServerLabel(srv),
                    selected: this.hubActiveServer === srv,
                    selectedWhite: true,
                    ghost: true,
                    onTap: () => { this.selectHubServer(srv); }
                  })
                }, (srv: string) => `hub_srv_${srv}`)
              }
              .padding({ left: 4, right: 4, top: 3, bottom: 3 })
              .borderRadius(999)
              .backgroundColor(TvColors.GLASS_CAPSULE)
              .border({ width: 0.8, color: TvColors.HAIRLINE })
            } else if (this.hubActiveServer.length > 0) {
              Row({ space: 6 }) {
                Column().width(6).height(6).borderRadius(3).backgroundColor(TvColors.SUCCESS)
                Text(this.tvServerLabel(this.hubActiveServer)).fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY)
              }
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(999)
              .backgroundColor(TvColors.GLASS_CAPSULE)
              .border({ width: 0.8, color: TvColors.HAIRLINE })
            }

            if (this.heroMedia) {
              Row({ space: 7 }) {
                if (this.heroMedia.percent > 0 && this.heroMedia.percent < 100) {
                  Column().width(6).height(6).borderRadius(3).backgroundColor(TvColors.SUCCESS)
                  Text(`已看 ${this.heroMedia.percent}%`).fontSize(12.5).fontColor(TvColors.TEXT_PRIMARY)
                } else if (this.heroMedia.vote > 0) {
                  Text(`★ ${this.heroMedia.vote.toFixed(1)}`).fontSize(12.5).fontColor(TvColors.GOLD)
                }
                if (this.heroMedia.year.length > 0) {
                  if ((this.heroMedia.percent > 0 && this.heroMedia.percent < 100) || this.heroMedia.vote > 0) {
                    Text('·').fontSize(12.5).fontColor(TvColors.TEXT_MUTED)
                  }
                  Text(this.heroMedia.year).fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY)
                }
                if (this.heroMedia.type.length > 0) {
                  if ((this.heroMedia.percent > 0 && this.heroMedia.percent < 100) || this.heroMedia.vote > 0 || this.heroMedia.year.length > 0) {
                    Text('·').fontSize(12.5).fontColor(TvColors.TEXT_MUTED)
                  }
                  Text(this.heroMedia.type).fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY)
                }
              }
              Text(this.heroMedia.title)
                .fontSize(36).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(2)
                .constraintSize({ maxWidth: 640 })
              Row({ space: 10 }) {
                if (this.isHeroDirectlyPlayable(this.heroMedia)) {
                  TvPillButton({
                    label: this.continueWatching.some((c: MpMediaItem): boolean => c.id === this.heroMedia!.id) ? '继续播放' : '立即播放',
                    primary: true,
                    onTap: () => {
                      const h = this.heroMedia!;
                      this.playServerVideo(h.id, h.serverName || this.hubActiveServer, h.title, h.posterUrl || h.backdropUrl).catch(() => {});
                    }
                  })
                  TvPillButton({
                    label: '详情',
                    onTap: () => {
                      const h = this.heroMedia!;
                      this.detailRoute = { itemId: h.id, server: h.serverName || this.hubActiveServer, fallbackMedia: h };
                    }
                  })
                } else {
                  TvPillButton({
                    label: '查看详情',
                    primary: true,
                    onTap: () => {
                      const h = this.heroMedia!;
                      this.detailRoute = { itemId: h.id, server: h.serverName || this.hubActiveServer, fallbackMedia: h };
                    }
                  })
                }
                if (this.scopedHubLibraries().length > 0) {
                  TvPillButton({
                    label: '浏览片库',
                    onTap: () => { this.openLibraryBrowser(this.scopedHubLibraries()[0]); }
                  })
                }
                if (this.hubCollections.length > 0) {
                  TvPillButton({
                    label: '合集',
                    onTap: () => { this.librarySubView = 'collections'; }
                  })
                }
                if (this.scopedHubFavorites().length > 0) {
                  TvPillButton({
                    label: '收藏',
                    onTap: () => { this.librarySubView = 'favorites'; }
                  })
                }
              }.margin({ top: 4 })
            }
          }
          .width('100%')
          .padding({ left: 48, right: 48, top: 18, bottom: 4 })
          .alignItems(HorizontalAlign.Start)

          // 1. 继续观看（16:9 宽卡，点击直达续播）
          if (this.scopedHubContinue().length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('继续观看').fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text('按播放进度同步').fontSize(11.5).fontColor(TvColors.TEXT_MUTED)
              }.width('100%').padding({ left: 48, right: 48 })
              List({ space: 16 }) {
                ForEach(this.scopedHubContinue(), (cw: MpMediaItem) => {
                  ListItem() {
                    TvLandscapeCard({
                      title: cw.title,
                      subtitle: cw.subtitle || this.tvServerLabel(cw.serverName),
                      imageUrl: cw.backdropUrl || cw.posterUrl,
                      badge: cw.percent > 0 && cw.percent < 100 ? `看到 ${cw.percent}%` : '',
                      progress: cw.percent,
                      cardWidth: 218,
                      onCardFocus: () => {
                        this.heroMedia = cw;
                        this.backdropUrl = cw.backdropUrl || cw.posterUrl;
                      },
                      onTap: () => {
                        this.playServerVideo(cw.id, cw.serverName || this.hubActiveServer, cw.title, cw.backdropUrl || cw.posterUrl).catch(() => {});
                      }
                    })
                  }
                }, (cw: MpMediaItem) => `cw_${cw.serverName}_${cw.id}`)
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .padding({ top: 10, bottom: 10 })
              .width('100%')
              .height(198)
            }.alignItems(HorizontalAlign.Start)
          }

          // 2. 我的收藏（16:9 紧凑横卡 + 尾部「全部收藏」入口）
          if (this.scopedHubFavorites().length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('我的收藏').fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text(`${this.scopedHubFavorites().length} 项`).fontSize(11.5).fontColor(TvColors.TEXT_MUTED)
              }.width('100%').padding({ left: 48, right: 48 })
              List({ space: 15 }) {
                ForEach(this.scopedHubFavorites().slice(0, 16), (item: MpMediaItem) => {
                  ListItem() {
                    TvLandscapeCard({
                      title: item.title,
                      subtitle: item.year ? `${item.year} · ${item.type}` : item.type,
                      imageUrl: item.backdropUrl || item.posterUrl,
                      cardWidth: 192,
                      onCardFocus: () => {
                        this.heroMedia = item;
                        this.backdropUrl = item.backdropUrl || item.posterUrl;
                      },
                      onTap: () => { this.detailRoute = { itemId: item.id, server: item.serverName || this.hubActiveServer, fallbackMedia: item }; }
                    })
                  }
                }, (item: MpMediaItem) => `fav_${item.serverName}_${item.id}_${item.title}`)
                ListItem() {
                  TvMoreActionCard({
                    title: '全部收藏',
                    subtitle: '按类型筛选',
                    cardWidth: 136,
                    cardHeight: 108,
                    onTap: () => { this.librarySubView = 'favorites'; }
                  })
                }
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .padding({ top: 10, bottom: 10 })
              .width('100%')
              .height(182)
            }.alignItems(HorizontalAlign.Start)
          }

          // 3. 我的媒体库（16:9 暗色渐变大图标/封面分库卡，含音乐分库）
          if (this.scopedHubLibraries().length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('我的媒体库').fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text(this.tvServerLabel(this.hubActiveServer)).fontSize(11.5).fontColor(TvColors.TEXT_MUTED)
              }.width('100%').padding({ left: 48, right: 48 })
              List({ space: 15 }) {
                ForEach(this.scopedHubLibraries(), (lib: MpMediaServerLibrary) => {
                  ListItem() {
                    TvLibraryTileCard({
                      library: lib,
                      cardWidth: 204,
                      onCardFocus: () => {
                        if (lib.imageUrl && lib.imageUrl.length > 0) { this.backdropUrl = lib.imageUrl; }
                      },
                      onTap: () => { this.openLibraryBrowser(lib); }
                    })
                  }
                }, (lib: MpMediaServerLibrary) => `mylib_${lib.serverName}_${lib.id}_${lib.name}`)
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .padding({ top: 10, bottom: 10 })
              .width('100%')
              .height(144)
            }.alignItems(HorizontalAlign.Start)
          }

          // 4. 系列合集（收纳进片库，仅非空时展示）
          if (this.hubCollections.length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('系列合集').fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text(`${this.hubCollections.length} 个合集`).fontSize(11.5).fontColor(TvColors.TEXT_MUTED)
              }.width('100%').padding({ left: 48, right: 48 })
              List({ space: 15 }) {
                ForEach(this.hubCollections.slice(0, 12), (col: MpMediaItem) => {
                  ListItem() {
                    TvLandscapeCard({
                      title: col.title,
                      subtitle: col.subtitle || '系列合集',
                      imageUrl: col.backdropUrl || col.posterUrl,
                      cardWidth: 204,
                      onCardFocus: () => { this.backdropUrl = col.backdropUrl || col.posterUrl; },
                      onTap: () => { this.detailRoute = { itemId: col.id, server: col.serverName || this.hubActiveServer, fallbackMedia: col }; }
                    })
                  }
                }, (col: MpMediaItem) => `col_${col.serverName}_${col.id}`)
                ListItem() {
                  TvMoreActionCard({
                    title: '全部合集',
                    subtitle: `${this.hubCollections.length} 个`,
                    cardWidth: 136,
                    cardHeight: 115,
                    onTap: () => { this.librarySubView = 'collections'; }
                  })
                }
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .padding({ top: 10, bottom: 10 })
              .width('100%')
              .height(190)
            }.alignItems(HorizontalAlign.Start)
          }

          // 5. 最新 · 各分库（音乐 1:1 专辑方卡，影视 2:3 海报卡，末项带进入分库卡）
          if (this.hubPerLibraryShelves.length > 0) {
            ForEach(this.hubPerLibraryShelves, (shelf: TvLibraryLatestShelf) => {
              Column({ space: 10 }) {
                Row() {
                  Text(`最新 · ${shelf.library.name}`).fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                  Blank()
                  if (shelf.library.itemCount !== undefined && shelf.library.itemCount !== null) {
                    Text(`共 ${shelf.library.itemCount} 项`).fontSize(11.5).fontColor(TvColors.TEXT_MUTED)
                  }
                }.width('100%').padding({ left: 48, right: 48 })
                List({ space: 16 }) {
                  ForEach(shelf.items, (item: MpMediaItem) => {
                    ListItem() {
                      TvPosterCard({
                        title: item.title,
                        subtitle: item.year || item.subtitle || item.type,
                        imageUrl: item.posterUrl || item.backdropUrl,
                        badge: !shelf.isMusic && item.played ? '已看' : (item.vote > 0 ? `★ ${item.vote.toFixed(1)}` : ''),
                        cardWidth: shelf.isMusic ? 138 : 132,
                        aspectRatioVal: shelf.isMusic ? 1 : (2 / 3),
                        isMusicPlaceholder: shelf.isMusic,
                        onCardFocus: () => {
                          this.heroMedia = item;
                          this.backdropUrl = item.backdropUrl || item.posterUrl;
                        },
                        onTap: () => {
                          this.detailRoute = { itemId: item.id, server: item.serverName || shelf.library.serverName, fallbackMedia: item };
                        }
                      })
                    }
                  }, (item: MpMediaItem) => `sh_${shelf.library.id}_${item.id}_${item.title}`)
                  ListItem() {
                    TvMoreActionCard({
                      title: '进入分库',
                      subtitle: shelf.library.name,
                      cardWidth: 134,
                      cardHeight: shelf.isMusic ? 138 : 198,
                      onTap: () => { this.openLibraryBrowser(shelf.library); }
                    })
                  }
                }
                .listDirection(Axis.Horizontal)
                .contentStartOffset(48)
                .contentEndOffset(48)
                .padding({ top: 10, bottom: 10 })
                .width('100%')
                .height(shelf.isMusic ? 216 : 268)
              }.alignItems(HorizontalAlign.Start)
            }, (shelf: TvLibraryLatestShelf) => `shelf_${shelf.library.serverName}_${shelf.library.id}`)
          } else if (this.scopedHubLatest().length > 0) {
            Column({ space: 10 }) {
              Text('最近入库').fontSize(17.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                .padding({ left: 48 })
              List({ space: 16 }) {
                ForEach(this.scopedHubLatest(), (item: MpMediaItem) => {
                  ListItem() {
                    TvPosterCard({
                      title: item.title,
                      subtitle: item.year || item.type,
                      imageUrl: item.posterUrl || item.backdropUrl,
                      badge: item.vote > 0 ? `★ ${item.vote.toFixed(1)}` : '',
                      cardWidth: 132,
                      onCardFocus: () => {
                        this.heroMedia = item;
                        this.backdropUrl = item.backdropUrl || item.posterUrl;
                      },
                      onTap: () => { this.detailRoute = { itemId: item.id, server: item.serverName || this.hubActiveServer, fallbackMedia: item }; }
                    })
                  }
                }, (item: MpMediaItem) => `lat_${item.id}_${item.title}`)
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .padding({ top: 10, bottom: 10 })
              .width('100%')
              .height(268)
            }.alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({ bottom: 44 })
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  /** 片库二级页：全部收藏网格（支持按电影/剧集/音乐筛选）。 */
  @Builder
  private libraryFavoritesContent() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        TvPillButton({
          label: '‹ 片库',
          onTap: () => { this.librarySubView = ''; this.syncLibraryHubBackdrop(); }
        })
        Text('我的收藏').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
        if (this.hubActiveServer.length > 0) {
          Text(this.tvServerLabel(this.hubActiveServer))
            .fontSize(12).fontColor(TvColors.TEXT_SECONDARY)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(999).backgroundColor(TvColors.GLASS_CAPSULE)
        }
        Blank()
        Row({ space: 2 }) {
          ForEach(['全部', '电影', '剧集', '音乐'], (filter: string) => {
            TvPillButton({
              label: filter,
              selected: this.favSubFilter === filter,
              selectedWhite: true,
              ghost: true,
              onTap: () => { this.favSubFilter = filter; }
            })
          }, (filter: string) => `fav_f_${filter}`)
        }
        .padding({ left: 4, right: 4, top: 3, bottom: 3 })
        .borderRadius(999).backgroundColor(TvColors.GLASS_CAPSULE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })
        Text(`${this.filteredSubFavorites().length} 项`).fontSize(12.5).fontColor(TvColors.TEXT_MUTED)
      }
      .width('100%')
      .padding({ left: 48, right: 48, top: 26 })

      if (this.filteredSubFavorites().length === 0) {
        Column() {
          Text(`暂无${this.favSubFilter === '全部' ? '' : this.favSubFilter}收藏`)
            .fontSize(15).fontColor(TvColors.TEXT_SECONDARY)
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          ForEach(this.filteredSubFavorites(), (item: MpMediaItem) => {
            GridItem() {
              TvPosterCard({
                title: item.title,
                subtitle: item.year || item.type,
                imageUrl: item.posterUrl || item.backdropUrl,
                cardWidth: 0,
                aspectRatioVal: (item.type.includes('音乐') || item.type.toLowerCase() === 'music') ? 1 : (2 / 3),
                isMusicPlaceholder: item.type.includes('音乐') || item.type.toLowerCase() === 'music',
                onCardFocus: () => { this.backdropUrl = item.backdropUrl || item.posterUrl; },
                onTap: () => { this.detailRoute = { itemId: item.id, server: item.serverName || this.hubActiveServer, fallbackMedia: item }; }
              })
            }
          }, (item: MpMediaItem) => `allfav_${item.serverName}_${item.id}_${item.title}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
        .columnsGap(14)
        .rowsGap(20)
        .padding({ left: 48, right: 48, top: 12, bottom: 32 })
        .width('100%')
        .layoutWeight(1)
      }
    }.width('100%').layoutWeight(1)
  }

  /** 片库二级页：系列合集 4 列横版网格。 */
  @Builder
  private libraryCollectionsContent() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        TvPillButton({
          label: '‹ 片库',
          onTap: () => { this.librarySubView = ''; this.syncLibraryHubBackdrop(); }
        })
        Text('系列合集').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
        if (this.hubActiveServer.length > 0) {
          Text(this.tvServerLabel(this.hubActiveServer))
            .fontSize(12).fontColor(TvColors.TEXT_SECONDARY)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(999).backgroundColor(TvColors.GLASS_CAPSULE)
        }
        Blank()
        Text(`${this.hubCollections.length} 个合集`).fontSize(12.5).fontColor(TvColors.TEXT_MUTED)
      }
      .width('100%')
      .padding({ left: 48, right: 48, top: 26 })

      if (this.hubCollections.length === 0) {
        Column() {
          Text('当前服务器暂无系列合集').fontSize(15).fontColor(TvColors.TEXT_SECONDARY)
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          ForEach(this.hubCollections, (col: MpMediaItem) => {
            GridItem() {
              TvLandscapeCard({
                title: col.title,
                subtitle: col.subtitle || '系列合集',
                imageUrl: col.backdropUrl || col.posterUrl,
                cardWidth: 0,
                onCardFocus: () => { this.backdropUrl = col.backdropUrl || col.posterUrl; },
                onTap: () => { this.detailRoute = { itemId: col.id, server: col.serverName || this.hubActiveServer, fallbackMedia: col }; }
              })
            }
          }, (col: MpMediaItem) => `allcol_${col.serverName}_${col.id}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr')
        .columnsGap(16)
        .rowsGap(22)
        .padding({ left: 48, right: 48, top: 12, bottom: 32 })
        .width('100%')
        .layoutWeight(1)
      }
    }.width('100%').layoutWeight(1)
  }

  /** 片库二级页：分库全屏 6 列/5 列海报墙（支持音乐 1:1 专辑墙、排序/已看筛选与无限分页）。 */
  @Builder
  private libraryContent() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        TvPillButton({
          label: '‹ 片库',
          onTap: () => { this.librarySubView = ''; this.syncLibraryHubBackdrop(); }
        })
        if (this.libraries.length > 0) {
          if (this.libraryServerNames().length > 1) {
            Row({ space: 2 }) {
              ForEach(this.libraryServerNames(), (srv: string) => {
                TvPillButton({
                  label: this.tvServerLabel(srv),
                  selected: this.selectedLibServer === srv,
                  selectedWhite: true,
                  ghost: true,
                  onTap: () => { this.selectLibraryServer(srv); }
                })
              }, (srv: string) => `srv_${srv}`)
            }
            .padding({ left: 4, right: 4, top: 3, bottom: 3 })
            .borderRadius(999)
            .backgroundColor(TvColors.GLASS_CAPSULE)
            .border({ width: 0.8, color: TvColors.HAIRLINE })
          } else if (this.selectedLibServer.length > 0) {
            Row({ space: 6 }) {
              Column().width(6).height(6).borderRadius(3).backgroundColor(TvColors.SUCCESS)
              Text(this.tvServerLabel(this.selectedLibServer)).fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY)
            }
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(999)
            .backgroundColor(TvColors.GLASS_CAPSULE)
            .border({ width: 0.8, color: TvColors.HAIRLINE })
          }

          Scroll() {
            Row({ space: 2 }) {
              ForEach(this.visibleLibraries(), (lib: MpMediaServerLibrary) => {
                TvPillButton({
                  label: lib.name,
                  selected: this.selectedLibId === lib.id && this.selectedLibServer === lib.serverName,
                  selectedWhite: true,
                  ghost: true,
                  onTap: () => {
                    this.selectLibrary(lib).catch(() => {});
                  }
                })
              }, (lib: MpMediaServerLibrary) => `${lib.serverName.length}:${lib.serverName}|${lib.id}`)
            }
            .padding({ left: 4, right: 4, top: 3, bottom: 3 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .borderRadius(999)
          .backgroundColor(TvColors.GLASS_CAPSULE)
          .border({ width: 0.8, color: TvColors.HAIRLINE })
          .layoutWeight(1)

          TvPillButton({
            label: this.sortBy === 'name' ? '名称' : (this.sortBy === 'rating' ? '评分' : '最新'),
            onTap: () => {
              this.sortBy = this.sortBy === 'date_created' ? 'rating' : (this.sortBy === 'rating' ? 'name' : 'date_created');
              this.loadLibraryPage(this.selectedLibServer, this.selectedLibId, false).catch(() => {});
            }
          })
          if (!this.isCurrentBrowserMusic()) {
            TvPillButton({
              label: this.unplayedOnly ? '未看' : '全部',
              onTap: () => {
                this.unplayedOnly = !this.unplayedOnly;
                this.loadLibraryPage(this.selectedLibServer, this.selectedLibId, false).catch(() => {});
              }
            })
          }
          Text(this.currentLibCountText()).fontSize(12.5).fontColor(TvColors.TEXT_MUTED)
        }
      }
      .width('100%')
      .padding({ left: 48, right: 48, top: 26 })

      if (this.loadingLib && this.libraryItems.length === 0) {
        Column() { LoadingProgress().width(42).height(42).color(TvColors.PRIMARY_FILL) }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.libraryItems.length === 0) {
        Column({ space: 8 }) {
          Text('当前媒体库暂无可展示内容')
            .fontSize(15).fontColor(TvColors.TEXT_SECONDARY)
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          ForEach(this.libraryItems, (item: MpMediaItem) => {
            GridItem() {
              TvPosterCard({
                title: item.title,
                subtitle: item.year || item.subtitle || item.type,
                imageUrl: item.posterUrl || item.backdropUrl,
                badge: !this.isCurrentBrowserMusic() && item.played ? '已看' : (item.vote > 0 ? `★ ${item.vote.toFixed(1)}` : ''),
                cardWidth: 0,
                aspectRatioVal: this.isCurrentBrowserMusic() ? 1 : (2 / 3),
                isMusicPlaceholder: this.isCurrentBrowserMusic(),
                onCardFocus: () => { this.backdropUrl = item.backdropUrl || item.posterUrl; },
                onTap: () => {
                  this.detailRoute = { itemId: item.id, server: item.serverName || this.selectedLibServer, fallbackMedia: item };
                }
              })
            }
          }, (item: MpMediaItem) => `lib_${item.id}_${item.title}`)
          if (!this.loadingLib && (this.libraryHasMore || this.loadingMoreLib || this.libraryLoadMoreFailed)) {
            ForEach([this.nextOffset], (sentinelOffset: number) => {
              GridItem() {
                Row() {
                  if (this.loadingMoreLib) {
                    LoadingProgress().width(26).height(26).color(TvColors.PRIMARY_FILL)
                  } else if (this.libraryLoadMoreFailed) {
                    TvPillButton({ label: '加载失败，点击重试', onTap: () => { this.loadNextLibraryPage(true); } })
                  } else {
                    Blank().height(1)
                  }
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding({ top: 8, bottom: 8 })
              }
              .columnStart(0)
              .columnEnd(this.isCurrentBrowserMusic() ? 4 : 5)
              .onVisibleAreaChange([0.0, 0.5], (visible: boolean) => {
                if (visible && sentinelOffset === this.nextOffset && this.libraryHasMore && !this.loadingMoreLib && !this.libraryLoadMoreFailed) {
                  this.loadNextLibraryPage();
                }
              })
            }, (sentinelOffset: number) => `tvlib_sentinel_${sentinelOffset}`)
          }
        }
        .columnsTemplate(this.isCurrentBrowserMusic() ? '1fr 1fr 1fr 1fr 1fr' : '1fr 1fr 1fr 1fr 1fr 1fr')
        .columnsGap(14)
        .rowsGap(20)
        .padding({ left: 48, right: 48, top: 14, bottom: 32 })
        .width('100%')
        .layoutWeight(1)
        .onScrollIndex((_first: number, last: number) => {
          if (this.libraryHasMore && !this.loadingLib && !this.loadingMoreLib && !this.libraryLoadMoreFailed &&
            this.libraryItems.length > 0 && last >= this.libraryItems.length - 12) {
            this.loadNextLibraryPage();
          }
        })
        .onReachEnd(() => { this.loadNextLibraryPage(); })
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private subscribeContent() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Row({ space: 2 }) {
          ForEach(['全部', '电视剧', '电影', '音乐'], (f: string) => {
            TvPillButton({
              label: `${f} ${this.tvSubTypeCount(f)}`,
              selected: this.subFilter === f,
              selectedWhite: true,
              ghost: true,
              onTap: () => {
                if (this.subFilter !== f) {
                  this.subFilter = f;
                  if (this.subIsSortMode && subscribeOrderConfigKey(f) === null) {
                    this.subIsSortMode = false;
                  }
                  this.loadSubscriptionsPage(true).catch(() => {});
                }
              }
            })
          }, (f: string) => `${f}_${this.tvSubTypeCount(f)}`)
        }
        .padding({ left: 4, right: 4, top: 3, bottom: 3 })
        .borderRadius(999)
        .backgroundColor(TvColors.GLASS_CAPSULE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })

        TextInput({ placeholder: '服务端搜索订阅', text: this.subQuery })
          .width(200)
          .height(34)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .placeholderColor(TvColors.TEXT_MUTED)
          .backgroundColor(TvColors.GLASS_CAPSULE)
          .borderRadius(17)
          .padding({ left: 12, right: 12 })
          .onChange((val: string) => { this.onTvSubQueryChanged(val); })

        TvPillButton({
          label: `排序: ${this.subSortLabel()}`,
          onTap: () => { this.cycleTvSubSort(); }
        })

        if (this.canEnterSubSortMode() || this.subIsSortMode) {
          TvPillButton({
            label: this.subIsSortMode ? '完成排序' : '排序模式',
            selected: this.subIsSortMode,
            selectedWhite: true,
            onTap: () => { this.toggleTvSubSortMode().catch(() => {}); }
          })
        }

        TvPillButton({
          label: this.subIsBatchMode ? `退出多选 (${this.subSelectedIds.length})` : '多选',
          selected: this.subIsBatchMode,
          selectedWhite: true,
          onTap: () => { this.toggleTvSubBatchMode(); }
        })

        TvPillButton({ label: '＋ 发现订阅', onTap: () => {
          this.searchKind = '影视';
          this.resetSearch('');
          this.activeTab = 'search';
        } })
        Blank()

        Row({ space: 6 }) {
          Text(`${this.subTotal}`).fontSize(13.5).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          Text('项订阅').fontSize(12).fontColor(TvColors.TEXT_MUTED)
        }
      }.width('100%').padding({ left: 48, right: 48 })

      if (this.subIsBatchMode) {
        Row({ space: 10 }) {
          Text(`多选模式：已选 ${this.subSelectedIds.length} 项`).fontSize(13).fontColor('#FFFFFF')
          TvPillButton({ label: '全选', onTap: () => { this.toggleTvSubSelectAll(); } })
          TvPillButton({ label: '批量启用', onTap: () => { this.batchTvUpdateSubState('R').catch(() => {}); } })
          TvPillButton({ label: '批量暂停', onTap: () => { this.batchTvUpdateSubState('S').catch(() => {}); } })
          TvPillButton({ label: '批量取消订阅', onTap: () => { this.confirmTvBatchDeleteSubs(); } })
        }.width('100%').padding({ left: 48, right: 48 })
      }

      if (this.loadingSubs && this.subscriptions.length === 0) {
        Column() { LoadingProgress().width(42).height(42).color(TvColors.PRIMARY_FILL) }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.subscriptions.length === 0) {
        Column({ space: 10 }) {
          Text(this.subLoadFailed ? '订阅加载失败，请重试' : '暂无匹配的订阅')
            .fontSize(15).fontColor(TvColors.TEXT_SECONDARY)
          if (this.subLoadFailed) {
            TvPillButton({ label: '重试', onTap: () => { this.loadSubscriptionsPage(true, true).catch(() => {}); } })
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          ForEach(this.filteredSubscriptions(), (sub: MpSubscribeItem, index: number) => {
            GridItem() {
              TvPosterCard({
                title: sub.name,
                subtitle: sub.totalEpisode > 0
                  ? `${sub.year || ''} · ${Math.max(0, sub.totalEpisode - sub.lackEpisode)}/${sub.totalEpisode} 集`
                  : `${sub.year || ''} · ${sub.type}`,
                imageUrl: sub.posterUrl || sub.backdropUrl,
                badge: this.subIsBatchMode
                  ? (this.isTvSubSelected(sub.id) ? '✓ 已选' : '选择')
                  : (this.subIsSortMode ? `#${index + 1}` : (sub.vote > 0 ? `★ ${sub.vote.toFixed(1)}` : '')),
                bottomProgress: sub.totalEpisode > 0 ? Math.round(Math.max(0, sub.totalEpisode - sub.lackEpisode) * 100 / sub.totalEpisode) : 0,
                cardWidth: 0,
                onCardFocus: () => { this.backdropUrl = sub.backdropUrl || sub.posterUrl; },
                onTap: () => {
                  if (this.subIsBatchMode) {
                    this.toggleTvSubSelect(sub.id);
                  } else {
                    this.pendingSubModal = sub;
                  }
                }
              })
            }
          }, (sub: MpSubscribeItem, index: number) => `subgrid_${sub.id}_${this.subIsSortMode ? index : 0}_${this.subIsBatchMode && this.isTvSubSelected(sub.id) ? 1 : 0}_${sub.state}`)
          if (!this.loadingSubs && (this.subHasMore || this.loadingMoreSubs || this.subLoadFailed)) {
            ForEach([this.subPage], (sentinelPage: number) => {
              GridItem() {
                Row() {
                  if (this.loadingMoreSubs) {
                    LoadingProgress().width(26).height(26).color(TvColors.PRIMARY_FILL)
                  } else if (this.subLoadFailed) {
                    TvPillButton({ label: '加载失败，点击重试', onTap: () => { this.loadSubscriptionsPage(false, false, true).catch(() => {}); } })
                  } else {
                    Blank().height(1)
                  }
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding({ top: 8, bottom: 8 })
              }
              .columnStart(0)
              .columnEnd(5)
              .onVisibleAreaChange([0.0, 0.5], (visible: boolean) => {
                if (visible && sentinelPage === this.subPage && this.subHasMore && !this.loadingMoreSubs && !this.subLoadFailed) {
                  this.loadSubscriptionsPage(false).catch(() => {});
                }
              })
            }, (sentinelPage: number) => `tvsub_sentinel_${sentinelPage}`)
          }
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
        .columnsGap(14)
        .rowsGap(20)
        .padding({ left: 48, right: 48, top: 14, bottom: 32 })
        .width('100%')
        .layoutWeight(1)
        .onScrollIndex((_first: number, last: number) => {
          if (this.subHasMore && !this.loadingSubs && !this.loadingMoreSubs && !this.subLoadFailed &&
            this.subscriptions.length > 0 && last >= this.subscriptions.length - 12) {
            this.loadSubscriptionsPage(false).catch(() => {});
          }
        })
        .onReachEnd(() => { this.loadSubscriptionsPage(false).catch(() => {}); })
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private calendarContent() {
    Column({ space: 14 }) {
      // 顶部月份标题 + 周切换胶囊（严格对标 Apple TV 07-calendar）
      Row() {
        Row({ space: 12 }) {
          Text(this.selectedCalMonthHeading())
            .fontSize(22).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          Text(`共 ${this.calendarItems.length} 条播出排期`)
            .fontSize(12).fontColor(TvColors.TEXT_MUTED)
        }.alignItems(VerticalAlign.Bottom)

        Blank()

        Row({ space: 2 }) {
          TvPillButton({
            label: '‹ 上一周',
            ghost: true,
            onTap: () => {
              this.calWeekOffset -= 1;
              this.refreshCalendar().catch(() => {});
              const slots = this.weekSlots();
              if (slots.length > 0) { this.selectedCalDate = slots[0].iso; }
            }
          })
          TvPillButton({
            label: '回到今天',
            selected: this.calWeekOffset === 0,
            ghost: true,
            onTap: () => {
              this.calWeekOffset = 0;
              this.refreshCalendar().catch(() => {});
              this.selectedCalDate = this.formatIso(new Date());
            }
          })
          TvPillButton({
            label: '下一周 ›',
            ghost: true,
            onTap: () => {
              this.calWeekOffset += 1;
              this.refreshCalendar().catch(() => {});
              const slots = this.weekSlots();
              if (slots.length > 0) { this.selectedCalDate = slots[0].iso; }
            }
          })
        }
        .padding({ left: 4, right: 4, top: 3, bottom: 3 })
        .borderRadius(999)
        .backgroundColor(TvColors.GLASS_CAPSULE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })
      }.width('100%').padding({ left: 48, right: 48 })

      // 7 天一体化光学玻璃周历条
      Row({ space: 8 }) {
        ForEach(this.weekSlots(), (slot: TvWeekDaySlot) => {
          Column({ space: 3 }) {
            Text(slot.weekday)
              .fontSize(10.5)
              .fontColor(this.selectedCalDate === slot.iso ? '#990A0C12' : TvColors.TEXT_MUTED)
            Text(slot.dayNum)
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.selectedCalDate === slot.iso ? TvColors.PRIMARY_INK : '#FFFFFF')
            Row({ space: 4 }) {
              if (slot.count > 0) {
                Column().width(5).height(5).borderRadius(3).backgroundColor(TvColors.ACCENT)
                Text(`${slot.count} 项`)
                  .fontSize(10)
                  .fontColor(this.selectedCalDate === slot.iso ? '#B80A0C12' : TvColors.TEXT_MUTED)
              } else {
                Text('—')
                  .fontSize(10)
                  .fontColor(this.selectedCalDate === slot.iso ? '#660A0C12' : '#55FFFFFF')
              }
            }
          }
          .layoutWeight(1)
          .padding({ top: 9, bottom: 9 })
          .borderRadius(14)
          .backgroundColor(this.selectedCalDate === slot.iso ? TvColors.PRIMARY_FILL : '#14FFFFFF')
          .border({ width: 2, color: this.focused === slot.iso ? '#79C6FF' : '#14FFFFFF' })
          .onFocus(() => { this.focused = slot.iso; })
          .onBlur(() => { this.focused = ''; })
          .onKeyEvent((e: KeyEvent) => { if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.selectedCalDate = slot.iso; } })
          .alignItems(HorizontalAlign.Center)
          .focusable(true)
          .onClick(() => { this.selectedCalDate = slot.iso; })
        }, (slot: TvWeekDaySlot) => `${slot.iso}_${slot.count}_${this.selectedCalDate === slot.iso ? 1 : 0}`)
      }
      .width('100%')
      .padding(7)
      .borderRadius(20)
      .backgroundColor('#52181A22')
      .border({ width: 0.8, color: TvColors.HAIRLINE })
      .margin({ left: 48, right: 48 })

      Text(this.selectedCalHeading())
        .fontSize(15.5).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
        .width('100%').padding({ left: 48, right: 48 })

      // 2 列横版玻璃排期卡片（对标 Apple TV）
      Grid() {
        ForEach(this.activeCalendarItems(), (entry: MpCalendarEpisodeItem) => {
          GridItem() {
            Row({ space: 14 }) {
              MpRemoteImage({
                src: entry.subscription.posterUrl || entry.subscription.backdropUrl,
                imgWidth: 50,
                imgHeight: 75,
                imgRadius: 9,
                fit: ImageFit.Cover,
                placeholderColor: TvColors.DEEP_SURFACE
              })
                .width(50).height(75).borderRadius(9).clip(true)

              Column({ space: 3 }) {
                Text(`${entry.airDate} · ${entry.subscription.type}`)
                  .fontSize(10.5).fontColor(TvColors.TEXT_MUTED)
                Text(entry.subscription.name)
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(entry.episodeNumber > 0 ? `第 ${entry.episodeNumber} 集 · ${entry.episodeTitle}` : entry.episodeTitle)
                  .fontSize(11.5).fontColor(TvColors.TEXT_SECONDARY)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding(12)
            .borderRadius(16)
            .backgroundColor('#9913151E')
            .border({ width: 2, color: this.focused === entry.id ? '#FFFFFF' : TvColors.HAIRLINE })
            .focusable(true)
            .onBlur(() => { this.focused = ''; })
            .onKeyEvent((e: KeyEvent) => {
              if (isRemoteConfirmKey(e)) {
                e.stopPropagation();
                this.detailRoute = { itemId: '', server: '', fallbackMedia: this.subToMediaItem(entry.subscription) };
              }
            })
            .onFocus(() => { this.focused = entry.id; this.backdropUrl = entry.subscription.backdropUrl || entry.subscription.posterUrl; })
            .onClick(() => {
              this.detailRoute = { itemId: '', server: '', fallbackMedia: this.subToMediaItem(entry.subscription) };
            })
          }
        }, (entry: MpCalendarEpisodeItem) => entry.id)
      }
      .columnsTemplate('1fr 1fr')
      .columnsGap(14)
      .rowsGap(12)
      .padding({ left: 48, right: 48, top: 14, bottom: 28 })
      .width('100%')
      .layoutWeight(1)
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private musicContent() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Row({ space: 2 }) {
          TvPillButton({
            label: '豆瓣音乐',
            selected: this.musicMode === 'discover',
            selectedWhite: true,
            ghost: true,
            onTap: () => { this.musicMode = 'discover'; }
          })
          TvPillButton({
            label: '媒体库音乐',
            selected: this.musicMode === 'library',
            selectedWhite: true,
            ghost: true,
            onTap: () => { this.musicMode = 'library'; }
          })
        }
        .padding({ left: 4, right: 4, top: 3, bottom: 3 })
        .borderRadius(999)
        .backgroundColor(TvColors.GLASS_CAPSULE)
        .border({ width: 0.8, color: TvColors.HAIRLINE })
      }.width('100%').padding({ left: 48, right: 48 })

      if (this.musicMode === 'library') {
        Grid() {
          ForEach(this.musicLibraryItems, (item: MpMediaItem) => {
            GridItem() {
              TvPosterCard({
                title: item.title,
                subtitle: item.subtitle || item.year,
                imageUrl: item.posterUrl || item.backdropUrl,
                cardWidth: 0,
                aspectRatioVal: 1.0,
                onCardFocus: () => { this.backdropUrl = item.posterUrl || item.backdropUrl; },
                onTap: () => { this.playMusicAlbum(item); }
              })
            }
          }, (item: MpMediaItem) => `mlib_${item.id}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr')
        .columnsGap(18)
        .rowsGap(22)
        .padding({ left: 48, right: 48, top: 14, bottom: 32 })
        .width('100%')
        .layoutWeight(1)
      } else {
        Grid() {
          ForEach(this.musicAlbums, (album: MpMusicAlbum) => {
            GridItem() {
              TvPosterCard({
                title: album.title,
                subtitle: album.artist || album.year,
                imageUrl: album.coverUrl,
                cardWidth: 0,
                aspectRatioVal: 1.0,
                onCardFocus: () => { this.backdropUrl = album.coverUrl; },
                onTap: () => { this.playMusicAlbum(null, album); }
              })
            }
          }, (album: MpMusicAlbum) => `malb_${album.id}_${album.title}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr')
        .columnsGap(18)
        .rowsGap(22)
        .padding({ left: 48, right: 48, top: 14, bottom: 32 })
        .width('100%')
        .layoutWeight(1)
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private searchContent() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        TextInput({ placeholder: '输入片名、剧集名或关键字…', text: this.searchQuery })
          .layoutWeight(1).height(44).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
          .backgroundColor(TvColors.GLASS_CAPSULE).borderRadius(14)
          .onChange((v: string) => { if (v !== this.searchQuery) { this.resetSearch(v); } })
          .onSubmit(() => { this.runSearch(this.searchQuery).catch(() => {}); })
        TvPillButton({
          label: this.searching ? '搜索中…' : '搜索',
          primary: true,
          onTap: () => { this.runSearch(this.searchQuery).catch(() => {}); }
        })
      }.width('100%').padding({ left: 48, right: 48 })

      Scroll() {
        Row({ space: 8 }) {
          ForEach(['媒体库', '影视', '音乐'], (label: string) => {
            TvPillButton({
              label: label, selected: this.searchKind === label,
              onTap: () => { this.searchKind = label; this.runSearch(this.searchQuery).catch(() => {}); }
            })
          }, (label: string) => label)
          if (this.searchQuery.length > 0) {
            TvPillButton({ label: '清空', onTap: () => { this.resetSearch(''); } })
          }
          if (this.history.length > 0) {
            TvPillButton({ label: '清除历史', onTap: () => { this.history = this.recentSearch.save([], ''); } })
            ForEach(this.history, (kw: string) => {
              TvPillButton({ label: kw.substring(0, 16), onTap: () => { this.runSearch(kw).catch(() => {}); } })
            }, (kw: string) => kw)
          }
        }.padding({ left: 48, right: 48, top: 8, bottom: 8 })
      }.scrollable(ScrollDirection.Horizontal).align(Alignment.Start).width('100%')

      if (this.searching) {
        Column() { LoadingProgress().width(42).height(42).color(TvColors.PRIMARY_FILL) }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.searchFailed) {
        TvPillButton({ label: '搜索失败，重试', onTap: () => { this.runSearch(this.searchQuery).catch(() => {}); } })
      } else if (this.searched && this.searchResults.length === 0) {
        Text('未找到相关内容').fontSize(16).fontColor(TvColors.TEXT_SECONDARY)
      } else {
        Grid() {
          ForEach(this.searchResults, (item: MpMediaItem) => {
            GridItem() {
              TvPosterCard({
                title: item.title,
                subtitle: item.year || item.type,
                imageUrl: item.posterUrl || item.backdropUrl,
                badge: item.vote > 0 ? `★ ${item.vote.toFixed(1)}` : '',
                cardWidth: 0,
                onCardFocus: () => { this.backdropUrl = item.backdropUrl || item.posterUrl; },
                onTap: () => {
                  this.detailRoute = { itemId: item.inLibrary ? (item.serverItemId || item.id) : '', server: item.serverName, fallbackMedia: item };
                }
              })
            }
          }, (item: MpMediaItem) => `srch_${item.serverName}_${item.source}_${item.id}_${item.title}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
        .columnsGap(14)
        .rowsGap(20)
        .padding({ left: 48, right: 48, top: 14, bottom: 32 })
        .width('100%')
        .layoutWeight(1)
      }
    }.width('100%').layoutWeight(1)
  }

  build() {
    Stack() {
      TvCinematicBackdrop({ imageUrl: this.backdropUrl, sharpHero: this.isSharpHeroActive() })

      if (!this.authenticated || this.showConnect) {
        TvConnectView({
          onConnected: () => {
            const repo = MoviePilotRepository.shared();
            this.authenticated = true;
            this.showConnect = false;
            this.userName = repo.currentUserName() || 'admin';
            this.serverUrl = repo.currentServerUrl();
            this.loadAllContent().catch(() => {});
          }
        })
      } else if (this.detailRoute) {
        ForEach([this.detailRoute], (route: TvDetailRoute) => {
          TvMediaDetailView({
            selectedSeason: $selectedSeason,
            itemId: route.itemId,
            server: route.server,
            autoOpenFirstSeason: route.autoOpenFirstSeason === true,
            fallbackMedia: route.fallbackMedia,
            onBackdropChanged: (url: string) => { this.backdropUrl = url; },
            onBack: () => { this.popDetailRoute(); },
            onOpenServerItem: (id: string, srv: string, title: string, poster: string) => {
              this.pushDetailRoute({ itemId: id, server: srv, fallbackMedia: null });
              if (poster.length > 0) { this.backdropUrl = poster; }
            },
            onOpenMedia: (m: MpMediaItem) => {
              this.pushDetailRoute({ itemId: m.inLibrary ? m.id : '', server: m.serverName, fallbackMedia: m });
            },
            onPlayServerItem: (
              id: string, srv: string, title: string, poster: string, queue?: HarmonyQueueItem[], queueIndex?: number
            ) => {
              this.playServerVideo(id, srv, title, poster, queue, queueIndex ?? 0).catch(() => {});
            }
          })
        }, (route: TvDetailRoute) => `${this.detailStack.length}_${route.itemId}_${route.server}_${route.fallbackMedia?.id ?? route.fallbackMedia?.title ?? ''}`)
      } else if (this.showProfile) {
        TvProfileView({
          userName: this.userName,
          serverUrl: this.serverUrl,
          onBack: () => { this.showProfile = false; },
          onSwitchAccount: () => {
            this.showProfile = false;
            this.showConnect = true;
          },
          onSignOut: () => {
            this.showProfile = false;
            this.authenticated = false;
            this.showConnect = true;
            this.resetTabCaches();
            MpImageLoader.clearCache();
            MoviePilotRepository.shared().clearSession();
          }
        })
      } else {
        Column() {
          if (!(this.activeTab === 'library' && this.librarySubView.length > 0)) {
            this.topNavigationBar()
          }
          if (this.activeTab === 'library') {
            if (this.librarySubView === 'browser') {
              this.libraryContent()
            } else if (this.librarySubView === 'favorites') {
              this.libraryFavoritesContent()
            } else if (this.librarySubView === 'collections') {
              this.libraryCollectionsContent()
            } else {
              this.libraryHubContent()
            }
          } else if (this.activeTab === 'discover') {
            this.discoverContent()
          } else if (this.activeTab === 'subscribe') {
            this.subscribeContent()
          } else if (this.activeTab === 'calendar') {
            this.calendarContent()
          } else if (this.activeTab === 'music') {
            this.musicContent()
          } else {
            this.searchContent()
          }
        }
        .width('100%')
        .height('100%')
      }

      // 宽幅带海报遥控器操作弹窗（对标 Apple TV 05-subscribe-sheet；排序模式下提供前移/后移操作）
      if (this.pendingSubModal) {
        TvActionSheetOverlay({
          title: this.pendingSubModal.name,
          subtitle: `${this.pendingSubModal.type} · ${this.pendingSubModal.year}`,
          posterUrl: this.pendingSubModal.posterUrl || this.pendingSubModal.backdropUrl,
          actions: this.subIsSortMode ? [
            {
              label: '前移一位',
              primary: true,
              destructive: false,
              onTap: () => {
                if (this.pendingSubModal) {
                  this.moveTvSubscription(this.pendingSubModal.id, -1).catch(() => {});
                }
              }
            },
            {
              label: '后移一位',
              primary: false,
              destructive: false,
              onTap: () => {
                if (this.pendingSubModal) {
                  this.moveTvSubscription(this.pendingSubModal.id, 1).catch(() => {});
                }
              }
            },
            {
              label: '查看影片详情',
              primary: false,
              destructive: false,
              onTap: () => {
                if (this.pendingSubModal) {
                  this.detailRoute = { itemId: '', server: '', fallbackMedia: this.subToMediaItem(this.pendingSubModal) };
                }
              }
            }
          ] : [
            {
              label: '查看影片详情',
              primary: true,
              destructive: false,
              onTap: () => {
                if (this.pendingSubModal) {
                  this.detailRoute = { itemId: '', server: '', fallbackMedia: this.subToMediaItem(this.pendingSubModal) };
                }
              }
            },
            {
              label: this.pendingSubModal.state === 'S' ? '恢复订阅' : '暂停订阅',
              primary: false,
              destructive: false,
              onTap: () => {
                if (this.pendingSubModal) {
                  const target = this.pendingSubModal;
                  MoviePilotRepository.shared().toggleSubscribeStatus(target).then(() => {
                    this.loadSubscriptionsPage(true, true).catch(() => {});
                  }).catch(() => {});
                }
              }
            },
            {
              label: '取消订阅',
              primary: false,
              destructive: true,
              onTap: () => {
                if (this.pendingSubModal) {
                  const target = this.pendingSubModal;
                  const item = this.subToMediaItem(target);
                  MoviePilotRepository.shared().deleteMediaSubscribe(item).then(() => {
                    this.subscriptions = this.subscriptions.filter((s: MpSubscribeItem) => s.id !== target.id);
                    this.loadedCalendarTab = false;
                    this.loadSubscriptionsPage(true, true).catch(() => {});
                  }).catch(() => {});
                }
              }
            }
          ],
          onDismiss: () => { this.pendingSubModal = null; }
        })
      }

      if (this.playerRequest) {
        // TV 仅复用增强播放器的必要能力，交互仍由遥控器可达的全屏播放界面承载。
        NativeMediaPlayerView({
          request: this.playerRequest,
          television: true,
          registerBack: (handle: () => boolean) => { this.playerBack = handle; },
          isLandscape: true,
          onClose: () => { this.closePlayer(); },
          onMinimizeToMiniBar: () => { this.closePlayer(); }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showVersionPicker, this.versionPicker(), HarmonyDynamicLight.sheetOptions(true, {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE], showClose: true, backgroundColor: '#FA151721',
      onDisappear: () => { this.pendingVideo = undefined; }
    }, true))
    .backgroundColor(TvColors.CANVAS)
  }
}
