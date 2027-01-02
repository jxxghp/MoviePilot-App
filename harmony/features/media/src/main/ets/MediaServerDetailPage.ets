import { common, Want } from '@kit.AbilityKit';
import {
  MoviePilotRepository,
  MpMediaItem,
  MpSubscribeCreateOptions,
  MpMediaRatingBadge,
  MpCastMember,
  MpMediaServerDetail,
  MpMediaServerPart,
  multipartDetailItemId,
  playableMediaParts,
  MpMediaServerEpisode,
  MpMediaServerPerson,
  MpMediaServerSource,
  MpMediaServerStream,
  MpMediaTrackOption,
  MpRemoteImage,
  PLAYBACK_SYNC_REVISION_KEY,
  FAVORITES_SYNC_REVISION_KEY,
  formatByteSize
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  PetCardEdge,
  HarmonySheetHeader,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  NativeTopStatusBarBlur,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonySurfaceModifier,
  HarmonyThemeColors,
  HarmonyEntityLogo,
  HarmonyMultiRatingsRow,
  HarmonyHeroMotion,
  HarmonyMediaZoomStore,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyEpisodeStripSkeleton,
  HarmonyMediaDetailBodySkeleton,
  HarmonyFormDivider,
  HarmonyFormSectionHeader,
  HarmonyFormInputRow,
  PlaybackPreferencesStore,
  mpPrimaryText,
  mpSecondaryText,
  mpMutedText,
  mpOnAccentText,
  HarmonyDynamicLight
} from '@moviepilot/design_system';
import {
  markSeasonTail, editionSignature, playbackEditionLabel, recommendedEdition, supportsHdr,
  HarmonyPlaybackRequest,
  HarmonyQueueItem,
  formatMediaDurationMs,
  buildPlaybackRequestFromStreamInfo
} from '@moviepilot/media_player';
import { HarmonyMediaServerPrePlayState } from './MediaServerPrePlayState';

interface ExternalLinkChipItem {
  id: string;
  label: string;
  url: string;
}

interface StreamFieldRow {
  label: string;
  value: string;
}

function formatRuntimeMinutes(durationMs: number): string {
  if (!Number.isFinite(durationMs) || durationMs <= 0) { return ''; }
  const mins = Math.max(1, Math.round(durationMs / 60000));
  if (mins >= 60) {
    const h = Math.floor(mins / 60);
    const m = mins % 60;
    return m > 0 ? `${h} 小时 ${m} 分钟` : `${h} 小时`;
  }
  return `${mins} 分钟`;
}

/**
 * 鸿蒙媒体服务器（Emby / Jellyfin / Plex / 飞牛 / 绿联 / 极空间）专属详情页：
 * - 响应式沉浸主视觉、媒体服务器品牌标识、一键直连/断点续播与多版本切换；
 * - 剧集采用 16:9 横版剧照卡片横向滚动（优先单集 `thumb`），支持切换分季与点击播放；
 * - 完整呈现「类似作品」（2:3 海报 + 右下角暗色半透明评分角标）、「链接」（豆瓣 / IMDb / TheMovieDb / Trakt 胶囊跳系统浏览器）及「媒体信息」（视频 / 音频 / 字幕纵向参数卡片横滑）。
 */
@Component
export struct HarmonyMediaServerDetailPage {
  @Prop canSubscribe: boolean = false;
  @Prop canSearch: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_PALETTE_ID) paletteId: string = 'harmony_blue';
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTopVp: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP) safeBottomVp: number = 16;
  @StorageProp(PLAYBACK_SYNC_REVISION_KEY) @Watch('onPlaybackSyncRevisionChanged') playbackSyncRevision: number = 0;
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;
  @Prop @Watch('onItemChanged') item: MpMediaItem = {
    id: '', mediaId: '', tmdbId: '', doubanId: '', title: '', enTitle: '', year: '', type: '电影',
    overview: '', vote: 0, posterUrl: '', backdropUrl: '', logoUrl: '', source: 'mediaserver',
    inLibrary: true, subtitle: '', percent: 0, serverName: '', playUrl: '', serverItemId: ''
  };

  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private detail: MpMediaServerDetail | null = null;
  @State private partDetail: MpMediaServerDetail | null = null;
  private partDetailSeq: number = 0;
  @State private multiRatings: MpMediaRatingBadge[] = [];
  @State private seasons: MpMediaServerEpisode[] = [];
  @State private activeSeasonIdx: number = 0;
  @State private episodes: MpMediaServerEpisode[] = [];
  @State private loadingEpisodes: boolean = false;
  @State private updatingPlayedItemId: string = '';
  @State private togglingPlayed: boolean = false;
  @State private isFavorited: boolean = false;
  @State private mutatingFavorite: boolean = false;
  @State private selectedEpisodeId: string = '';
  @State private fallbackEpisodeSources: MpMediaServerSource[] = [];
  @State private selectedSourceIdx: number = 0;
  @State private selectedAudioOrd: number = 0;
  @State private selectedSubKey: string = 'auto';
  @State private showVersionPickerSheet: boolean = false;
  @State private pendingVersionSources: MpMediaServerSource[] = [];
  @State private pendingVersionTitle: string = '';
  private prePlayState: HarmonyMediaServerPrePlayState = new HarmonyMediaServerPrePlayState();
  private playRequestSeq: number = 0;
  private pendingPlayItemId: string = '';
  private pendingPlayTitle: string = '';
  private pendingPlaySub: string = '';
  @State private similarItems: MpMediaItem[] = [];
  @State private collectionItems: MpMediaItem[] = [];
  @State private loadingCollection: boolean = false;
  @State private resolvingCastName: string = '';
  @State private overviewExpanded: boolean = false;
  @State private scrollOffsetY: number = 0;

  // V3 订阅联动状态
  @State private subscribed: boolean = false;
  @State private subscribedSeasons: number[] = [];
  @State private mutatingSubscribe: boolean = false;
  @State private libraryComplete: boolean | undefined = undefined;
  @State private showSubscribeOptions: boolean = false;
  @State private subscribeMode: number = 0;
  @State private subscribeQuality: string = '';
  @State private subscribeResolution: string = '';
  @State private subscribeEffect: string = '';
  @State private subscribeKeyword: string = '';
  private coverageSeq: number = 0;
  private subscribeTarget: MpMediaItem | null = null;
  private subscribeSeason: number | undefined = undefined;
  @State private statusMsg: string = '';
  @State private statusIsError: boolean = false;
  private userMutatedSubscribe: boolean = false;
  private loadSeq: number = 0;
  private episodeLoadSeq: number = 0;
  private selfTriggeredPlaybackRevision: number = 0;
  private deferPartDetailReload: boolean = false;
  private episodeDetailCache: Map<string, MpMediaServerDetail> = new Map<string, MpMediaServerDetail>();
  private episodeDetailInflight: Map<string, Promise<MpMediaServerDetail | null>> = new Map<string, Promise<MpMediaServerDetail | null>>();
  private scroller: Scroller = new Scroller();

  onBack: () => void = () => {};
  onPlayMedia: (req: HarmonyPlaybackRequest) => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onOpenPerson: (person: MpCastMember) => void = () => {};
  onSearchResource: (kw: string) => void = () => {};

  /** 进入详情后读取当前库内条目与订阅状态。 */
  aboutToAppear(): void {
    this.loadAll();
  }

  /** 切换作品时重置草稿与完整性判断，忽略前一作品的响应。 */
  onItemChanged(): void {
    this.partDetailSeq++;
    this.partDetail = null;
    this.detail = null;
    this.libraryComplete = undefined;
    this.coverageSeq++;
    this.showSubscribeOptions = false;
    this.multiRatings = [];
    this.seasons = [];
    this.activeSeasonIdx = 0;
    this.episodes = [];
    this.loadingEpisodes = false;
    this.selectedEpisodeId = '';
    this.prePlayState.reset();
    this.playRequestSeq++;
    this.showVersionPickerSheet = false;
    this.pendingVersionSources = [];
    this.pendingVersionTitle = '';
    this.pendingPlayItemId = '';
    this.pendingPlayTitle = '';
    this.pendingPlaySub = '';
    this.fallbackEpisodeSources = [];
    this.selectedSourceIdx = 0;
    this.selectedAudioOrd = 0;
    this.selectedSubKey = 'auto';
    this.similarItems = [];
    this.collectionItems = [];
    this.loadingCollection = false;
    this.resolvingCastName = '';
    this.overviewExpanded = false;
    this.isFavorited = false;
    this.mutatingFavorite = false;
    this.togglingPlayed = false;
    this.subscribed = false;
    this.subscribedSeasons = [];
    this.mutatingSubscribe = false;
    this.userMutatedSubscribe = false;
    this.statusMsg = '';
    this.statusIsError = false;
    this.loadAll();
  }

  private targetItemId(): string {
    if (this.item.serverItemId && this.item.serverItemId.length > 0) {
      return this.item.serverItemId;
    }
    return this.item.id;
  }

  private targetServer(): string {
    return this.detail ? this.detail.server : this.item.serverName;
  }

  private isShortLandscape(): boolean {
    return HarmonyAdaptiveLayout.isShortLandscape(this.windowWidthVp, this.windowHeightVp);
  }

  private heroHeightVp(): number {
    return HarmonyAdaptiveLayout.detailHeroHeightVp(this.windowWidthVp, this.windowHeightVp);
  }

  private showToastSafe(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1800 });
    } catch {
      // ignore toast error
    }
  }

  private isSeriesOrSeason(d: MpMediaServerDetail | null): boolean {
    if (!d) {
      return this.item.type === '电视剧';
    }
    const it = d.itemType.toLowerCase();
    return it === 'series' || it === 'season' || d.mediaType === '电视剧';
  }

  private isMusicAlbum(d: MpMediaServerDetail | null): boolean {
    if (!d) {
      const serverKind = (this.item.serverItemType ?? '').trim().toLowerCase();
      if (serverKind === 'musicalbum' || serverKind === 'music_album') { return true; }
      const t = this.item.type.toLowerCase();
      return t === 'musicalbum' || t === '音乐专辑';
    }
    const it = d.itemType.toLowerCase();
    const mt = d.mediaType.toLowerCase();
    return it === 'musicalbum' || it === 'music_album' || mt === '音乐专辑' || (it === 'folder' && mt === '音乐');
  }

  private isAudioItem(d: MpMediaServerDetail | null): boolean {
    if (!d) {
      const serverKind = (this.item.serverItemType ?? '').trim().toLowerCase();
      return serverKind === 'audio' || this.item.type.toLowerCase() === '音频';
    }
    const it = d.itemType.toLowerCase();
    const mt = d.mediaType.toLowerCase();
    return it === 'audio' || mt === 'audio' || mt === '音频';
  }

  private isMusicDetail(d: MpMediaServerDetail | null): boolean {
    return this.isMusicAlbum(d) || this.isAudioItem(d);
  }

  private isBoxSet(d: MpMediaServerDetail | null): boolean {
    if (!d) {
      const serverKind = (this.item.serverItemType ?? '').trim().toLowerCase();
      return serverKind === 'boxset' || serverKind === 'collection';
    }
    const it = d.itemType.trim().toLowerCase();
    return it === 'boxset' || it === 'collection';
  }

  /** 打开演职员详情：对媒体库非数字 ID 自动按姓名检索 TMDB 人物编号，避免空详情页。 */
  private async handleOpenCastPerson(p: MpMediaServerPerson): Promise<void> {
    if (this.resolvingCastName.length > 0) { return; }
    const rawId = (p.id ?? '').trim();
    if (/^\d+$/.test(rawId)) {
      this.onOpenPerson({
        id: rawId,
        name: p.name,
        character: p.role,
        profileUrl: p.imageUrl,
        source: 'themoviedb'
      });
      return;
    }
    const cleanName = (p.name ?? '').trim();
    if (cleanName.length === 0) { return; }
    this.resolvingCastName = cleanName;
    try {
      const hits = await MoviePilotRepository.shared().searchMedia(cleanName, 'person', '', [], [], 1);
      const exact = hits.find((h: MpMediaItem) => h.title.trim().toLowerCase() === cleanName.toLowerCase()) ?? hits[0];
      if (exact) {
        this.onOpenPerson({
          id: exact.tmdbId || exact.mediaId || exact.id,
          name: exact.title || cleanName,
          character: p.role || exact.subtitle,
          profileUrl: p.imageUrl || exact.posterUrl,
          source: exact.source || 'themoviedb'
        });
        return;
      }
    } catch {
      // fallback below
    } finally {
      this.resolvingCastName = '';
    }
    if (rawId.length > 0) {
      this.onOpenPerson({
        id: rawId,
        name: cleanName,
        character: p.role,
        profileUrl: p.imageUrl,
        source: 'themoviedb'
      });
    } else {
      this.showToastSafe(`未找到「${cleanName}」的演职员档案`);
    }
  }

  private resolvedMusicArtist(d: MpMediaServerDetail | null): string {
    if (!d) { return this.item.artistName || this.item.subtitle; }
    return (d.artist && d.artist.trim().length > 0) ? d.artist.trim() : d.subtitle.trim();
  }

  /** 单集或分季详情页的剧集上下文标题（如「雷霆公诉 · 第 1 季」），避免仅显示「第 xx 集」。 */
  private heroSeriesEyebrow(): string {
    const d = this.detail;
    if (!d) { return ''; }
    const it = d.itemType.toLowerCase();
    if (it !== 'episode' && it !== 'season') { return ''; }
    const seriesName = d.seriesName.trim();
    if (seriesName.length === 0) { return ''; }
    if (it === 'episode') {
      const named = d.seasonName.trim();
      if (named.length > 0 && named !== seriesName) {
        return `${seriesName} · ${named}`;
      }
      if (d.seasonNumber >= 0) {
        return `${seriesName} · ${d.seasonNumber === 0 ? '特别篇' : `第 ${d.seasonNumber} 季`}`;
      }
    }
    return seriesName;
  }

  private buildSubscribeProxyItem(d: MpMediaServerDetail | null): MpMediaItem {
    if (!d) { return this.item; }
    const isTv = this.isSeriesOrSeason(d) || d.itemType.toLowerCase() === 'episode';
    let mediaId = '';
    let src = 'themoviedb';
    if (d.tmdbId.length > 0) {
      mediaId = `tmdb:${d.tmdbId}`;
      src = 'themoviedb';
    } else if (d.doubanId.length > 0) {
      mediaId = `douban:${d.doubanId}`;
      src = 'douban';
    } else if (d.mediaSource.length > 0 && d.mediaId.length > 0) {
      mediaId = `${d.mediaSource}:${d.mediaId}`;
      src = d.mediaSource;
    }
    return {
      id: d.itemId,
      mediaId: mediaId || this.item.mediaId,
      tmdbId: d.tmdbId || this.item.tmdbId,
      doubanId: d.doubanId || this.item.doubanId,
      title: d.seriesName.length > 0 && d.itemType.toLowerCase() === 'episode' ? d.seriesName : d.title,
      enTitle: d.originalTitle,
      year: d.year || this.item.year,
      type: isTv ? '电视剧' : (d.mediaType || this.item.type || '电影'),
      overview: d.overview,
      vote: d.rating,
      posterUrl: d.posterUrl || this.item.posterUrl,
      backdropUrl: d.backdropUrl || this.item.backdropUrl,
      logoUrl: this.item.logoUrl,
      source: src,
      inLibrary: true,
      subtitle: d.subtitle,
      percent: Math.round(d.playedPercentage),
      serverName: d.server,
      playUrl: d.playUrl,
      serverItemId: d.itemId,
      imdbId: d.imdbId,
      tvdbId: d.tvdbId
    };
  }

  private currentSeasonNumber(): number | undefined {
    if (this.seasons.length > 0 && this.activeSeasonIdx < this.seasons.length) {
      const sn = this.seasons[this.activeSeasonIdx].seasonNumber;
      if (sn >= 0) { return sn; }
    }
    if (this.detail && this.detail.seasonNumber >= 0) {
      return this.detail.seasonNumber;
    }
    return this.isSeriesOrSeason(this.detail) ? 1 : undefined;
  }

  private isPrimarySubscribed(): boolean {
    const sn = this.currentSeasonNumber();
    if (sn !== undefined) {
      return this.subscribedSeasons.includes(sn) || (this.subscribed && this.subscribedSeasons.length === 0);
    }
    return this.subscribed || this.subscribedSeasons.length > 0;
  }

  private onPlaybackSyncRevisionChanged(): void {
    if (this.playbackSyncRevision > 0 && this.playbackSyncRevision === this.selfTriggeredPlaybackRevision) {
      return;
    }
    if (this.playbackSyncRevision > 0 && !this.loading) {
      this.loadAll();
    }
  }

  /** 切换当前条目的用户收藏状态（写入后端独立收藏表），失败时回滚心形图标。 */
  private async toggleFavorite(): Promise<void> {
    if (this.mutatingFavorite || !this.detail) { return; }
    const srv = this.targetServer();
    if (!srv) { return; }
    const previous = this.isFavorited;
    const target = !previous;
    this.isFavorited = target;
    this.mutatingFavorite = true;
    const result = await MoviePilotRepository.shared().setMediaServerFavorite(
      srv,
      this.detail.itemId,
      target,
      this.detail
    );
    this.mutatingFavorite = false;
    if (result.success) {
      this.isFavorited = target;
      this.statusMsg = result.message;
      this.statusIsError = false;
      const rev = AppStorage.get<number>(FAVORITES_SYNC_REVISION_KEY) ?? 0;
      AppStorage.setOrCreate<number>(FAVORITES_SYNC_REVISION_KEY, rev + 1);
    } else {
      this.isFavorited = previous;
      this.statusMsg = result.message;
      this.statusIsError = true;
    }
    this.showToastSafe(this.statusMsg);
  }

  /** 写入确认后就地更新当前分集状态并广播同步其他页面，避免整页重跑 5 阶段瀑布加载。 */
  private async setEpisodePlayed(ep: MpMediaServerEpisode): Promise<void> {
    if (this.updatingPlayedItemId.length > 0) { return; }
    this.updatingPlayedItemId = ep.itemId;
    const nextPlayed = !ep.played;
    const result = await MoviePilotRepository.shared().setMediaServerPlayed(ep.server || this.targetServer(), ep.itemId, nextPlayed);
    this.statusMsg = result.message;
    this.statusIsError = !result.success;
    this.updatingPlayedItemId = '';
    if (result.success) {
      this.episodes = this.episodes.map((item: MpMediaServerEpisode): MpMediaServerEpisode => {
        if (item.itemId !== ep.itemId) { return item; }
        const updated: MpMediaServerEpisode = {
          itemId: item.itemId,
          server: item.server,
          serverType: item.serverType,
          itemType: item.itemType,
          title: item.title,
          subtitle: item.subtitle,
          overview: item.overview,
          year: item.year,
          premiereDate: item.premiereDate,
          rating: item.rating,
          durationMs: item.durationMs,
          posterUrl: item.posterUrl,
          backdropUrl: item.backdropUrl,
          thumbUrl: item.thumbUrl,
          seriesId: item.seriesId,
          seriesName: item.seriesName,
          seasonId: item.seasonId,
          seasonNumber: item.seasonNumber,
          episodeNumber: item.episodeNumber,
          childCount: item.childCount,
          played: nextPlayed,
          playedKnown: true,
          playedPercentage: nextPlayed ? 100 : 0,
          resumePositionMs: 0
        };
        return updated;
      });
      const revision = (AppStorage.get<number>(PLAYBACK_SYNC_REVISION_KEY) ?? 0) + 1;
      this.selfTriggeredPlaybackRevision = revision;
      AppStorage.setOrCreate<number>(PLAYBACK_SYNC_REVISION_KEY, revision);
    }
  }

  /** 对同一 `detailId` 合并并发与重复的 `fetchMediaServerDetail` 请求，消除分集预取 3 倍重复拉取。 */
  private async fetchDetailDeduped(detailId: string, server: string): Promise<MpMediaServerDetail | null> {
    const cleanId = (detailId ?? '').trim();
    if (!cleanId) { return null; }
    if (this.detail && cleanId === this.detail.itemId) {
      return this.detail;
    }
    const cached = this.episodeDetailCache.get(cleanId);
    if (cached) {
      return cached;
    }
    const inflight = this.episodeDetailInflight.get(cleanId);
    if (inflight) {
      return await inflight;
    }
    const task = MoviePilotRepository.shared().fetchMediaServerDetail(cleanId, server).then(
      (res: MpMediaServerDetail | null): MpMediaServerDetail | null => {
        if (res) {
          this.episodeDetailCache.set(cleanId, res);
        }
        return res;
      }
    );
    this.episodeDetailInflight.set(cleanId, task);
    try {
      return await task;
    } finally {
      if (this.episodeDetailInflight.get(cleanId) === task) {
        this.episodeDetailInflight.delete(cleanId);
      }
    }
  }

  /** 先展示媒体库资料，独立加载季集与外部资料。 */
  private async loadAll(): Promise<void> {
    const seq = ++this.loadSeq;
    this.episodeDetailCache.clear();
    this.episodeDetailInflight.clear();
    const itemId = this.targetItemId();
    this.loading = itemId.length > 0;
    if (!itemId) { return; }
    const repo = MoviePilotRepository.shared();
    const owner = repo.authLifecycleGeneration();
    try {
      const fetched = await repo.fetchMediaServerDetail(itemId, this.item.serverName);
      if (!this.isCurrentDetailLoad(seq, owner)) { return; }
      this.loading = false;
      if (!fetched) { return; }
      this.detail = fetched;
      if (typeof fetched.favorite === 'boolean') {
        this.isFavorited = fetched.favorite;
      }
      this.prePlayState.applyDetail(fetched.itemId, fetched.mediaSources, PlaybackPreferencesStore.getPreferZhSub(),
        recommendedEdition(fetched.mediaSources, '', supportsHdr()));
      this.syncPrePlayUiState();
      if (!this.isMusicAlbum(fetched)) {
        this.multiRatings = repo.seedRatingsForItem(
          this.buildSubscribeProxyItem(fetched), fetched.criticRating ?? 0, fetched.ratings ?? []);
      }
      await Promise.all([
        this.loadHierarchyChildren(fetched, seq, owner),
        this.loadExternalMetadata(fetched, seq, owner)
      ]);
    } catch { /* 保留已展示的详情。 */ } finally {
      if (this.isCurrentDetailLoad(seq, owner)) { this.loading = false; }
    }
  }

  /** 当前页面和当前认证代次才能接收详情响应。 */
  private isCurrentDetailLoad(seq: number, owner: number): boolean {
    return seq === this.loadSeq && owner === MoviePilotRepository.shared().authLifecycleGeneration();
  }

  /** 根据媒体库原始条目加载季集或专辑子曲目，无需等待外部资料。 */
  private async loadHierarchyChildren(fetched: MpMediaServerDetail, seq: number, owner: number): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const lowerType = fetched.itemType.toLowerCase();
    if (lowerType === 'series') {
      const loadedSeasons = await repo.fetchMediaServerSeasons(fetched.itemId, fetched.server);
      if (!this.isCurrentDetailLoad(seq, owner)) { return; }
      const previousSeason = this.currentSeasonNumber();
      this.seasons = loadedSeasons;
      if (loadedSeasons.length > 0) {
        let defaultIdx = loadedSeasons.findIndex((s: MpMediaServerEpisode) => s.seasonNumber > 0);
        if (defaultIdx < 0) { defaultIdx = 0; }
        this.activeSeasonIdx = defaultIdx;
        if (this.detail !== fetched && this.currentSeasonNumber() !== previousSeason) {
          this.refreshLibraryCoverage();
        }
        const firstSeason = loadedSeasons[defaultIdx];
        await this.loadSeasonEpisodes(
          fetched.itemId,
          fetched.server,
          firstSeason.itemId,
          firstSeason.seasonNumber >= 0 ? firstSeason.seasonNumber : undefined,
          seq
        );
      } else {
        await this.loadSeasonEpisodes(fetched.itemId, fetched.server, '', 1, seq);
      }
    } else if (lowerType === 'season') {
      const seriesKey = fetched.seriesId || fetched.parentId || fetched.itemId;
      await this.loadSeasonEpisodes(
        seriesKey,
        fetched.server,
        fetched.itemId,
        fetched.seasonNumber >= 0 ? fetched.seasonNumber : undefined,
        seq
      );
    } else if (this.isMusicAlbum(fetched)) {
      await this.loadAlbumTracks(fetched.itemId, fetched.server, fetched.serverType, seq);
    } else if (lowerType === 'boxset' || lowerType === 'collection') {
      this.loadingCollection = true;
      try {
        const page = await repo.fetchMediaServerLibraryPage(
          fetched.server,
          fetched.itemId,
          '',
          '',
          'PremiereDate',
          '',
          0,
          100
        );
        if (this.isCurrentDetailLoad(seq, owner)) {
          this.collectionItems = page.items;
        }
      } catch {
        if (this.isCurrentDetailLoad(seq, owner)) {
          this.collectionItems = [];
        }
      } finally {
        if (this.isCurrentDetailLoad(seq, owner)) {
          this.loadingCollection = false;
        }
      }
    }
  }

  /** 补全可选外部编号后读取评分、订阅与推荐，不重置播前选轨。 */
  private async loadExternalMetadata(fetched: MpMediaServerDetail, seq: number, owner: number): Promise<void> {
    if (this.isMusicDetail(fetched)) { return; }
    const repo = MoviePilotRepository.shared();
    const enriched = await repo.enrichMediaServerExternalIds(fetched);
    if (!this.isCurrentDetailLoad(seq, owner)) { return; }
    this.detail = enriched;
    this.refreshLibraryCoverage();
    const subProxy = this.buildSubscribeProxyItem(enriched);
    if (!this.isMusicAlbum(enriched)) {
      repo.fetchMultiSourceRatings(subProxy, enriched.criticRating ?? 0, enriched.ratings ?? [])
        .then((badges: MpMediaRatingBadge[]) => {
          if (this.isCurrentDetailLoad(seq, owner) && badges.length > 0) { this.multiRatings = badges; }
        }).catch(() => {});
    }
    const tailRes = await Promise.all([
      repo.fetchMediaStatus(subProxy),
      repo.fetchMediaServerSimilar(enriched)
    ]);
    if (!this.isCurrentDetailLoad(seq, owner)) { return; }
    if (!this.userMutatedSubscribe) {
      this.subscribed = tailRes[0].subscribed || tailRes[0].seasons.length > 0;
      this.subscribedSeasons = tailRes[0].seasons;
    }
    this.similarItems = tailRes[1];
  }

  /** 切换季集后只接收当前详情的分集和播放轨道。 */
  private async loadSeasonEpisodes(
    seriesId: string,
    server: string,
    seasonId: string,
    seasonNum: number | undefined,
    expectedSeq: number
  ): Promise<void> {
    const owner = MoviePilotRepository.shared().authLifecycleGeneration();
    const request = ++this.episodeLoadSeq;
    this.loadingEpisodes = true;
    try {
      const eps = await MoviePilotRepository.shared().fetchMediaServerSeasonEpisodes(
        seriesId,
        server,
        seasonId,
        seasonNum
      );
      if (request !== this.episodeLoadSeq || !this.isCurrentDetailLoad(expectedSeq, owner)) { return; }
      this.episodes = eps;
      if (eps.length > 0) {
        const nextIdx = this.nextPlayableEpisodeIndex();
        const preferredEp = eps[nextIdx];
        this.selectedEpisodeId = preferredEp.itemId;
        if (!this.detail || this.detail.mediaSources.length === 0) {
          this.prePlayState.setPreviewedEpisodeId(preferredEp.itemId);
          this.deferPartDetailReload = true;
          this.syncPrePlayUiState();
          this.deferPartDetailReload = false;
          this.ensureEpisodeSourcesLoaded(preferredEp.itemId, server, expectedSeq, true, false);
        }
      }
    } catch {
      if (request === this.episodeLoadSeq && this.isCurrentDetailLoad(expectedSeq, owner)) { this.episodes = []; }
    } finally {
      if (request === this.episodeLoadSeq && this.isCurrentDetailLoad(expectedSeq, owner)) { this.loadingEpisodes = false; }
    }
  }

  /** 按服务端契约分页加载专辑音频曲目，避免本地/Emby 调用剧集接口返回空表。 */
  private async loadAlbumTracks(
    albumId: string,
    server: string,
    serverType: string,
    expectedSeq: number
  ): Promise<void> {
    const owner = MoviePilotRepository.shared().authLifecycleGeneration();
    const request = ++this.episodeLoadSeq;
    this.loadingEpisodes = true;
    try {
      const tracks = await MoviePilotRepository.shared().fetchMediaServerAlbumTracks(
        server,
        albumId,
        serverType
      );
      if (request !== this.episodeLoadSeq || !this.isCurrentDetailLoad(expectedSeq, owner)) { return; }
      this.episodes = tracks;
      if (tracks.length > 0) {
        const resumeIdx = tracks.findIndex((t: MpMediaServerEpisode) => t.resumePositionMs >= 1000 || t.playedPercentage > 1);
        const preferred = tracks[resumeIdx >= 0 ? resumeIdx : 0];
        this.selectedEpisodeId = preferred.itemId;
      }
    } catch {
      if (request === this.episodeLoadSeq && this.isCurrentDetailLoad(expectedSeq, owner)) { this.episodes = []; }
    } finally {
      if (request === this.episodeLoadSeq && this.isCurrentDetailLoad(expectedSeq, owner)) { this.loadingEpisodes = false; }
    }
  }

  /** 将 `prePlayState` 中当前活跃条目的版本与轨道选择镜像到 `@State` 字段，触发 UI 刷新。 */
  private syncPrePlayUiState(): void {
    const activeSources = this.prePlayState.activeSources();
    this.fallbackEpisodeSources = (this.detail && this.detail.mediaSources.length > 0)
      ? []
      : activeSources;
    this.selectedSourceIdx = this.prePlayState.activeSourceIndex();
    const sel = this.prePlayState.activeSelection();
    if (sel) {
      this.selectedAudioOrd = sel.audioOrdinal;
      this.selectedSubKey = sel.subKey;
    } else {
      this.selectedAudioOrd = 0;
      this.selectedSubKey = 'auto';
    }
    if (!this.deferPartDetailReload) {
      this.loadSelectedPartDetail().catch(() => {});
    }
  }

  /** 随分集与所选版本更新分卷，复用去重缓存，迟到响应不覆盖新版本。 */
  private async loadSelectedPartDetail(): Promise<void> {
    const seq = ++this.partDetailSeq;
    this.partDetail = null;
    const detail = this.detail;
    if (!detail) { return; }
    const ownerId = this.prePlayState.activeOwnerItemId() || detail.itemId;
    const source = this.activeSource();
    const detailId = multipartDetailItemId(ownerId, source ? source.id : '', detail.serverType);
    let selected: MpMediaServerDetail | null = null;
    if (detailId === detail.itemId) {
      selected = detail;
    } else if (this.episodeDetailCache && this.episodeDetailCache.has(detailId)) {
      selected = this.episodeDetailCache.get(detailId) ?? null;
    } else if (this.episodeDetailInflight && this.episodeDetailInflight.has(detailId)) {
      selected = await this.episodeDetailInflight.get(detailId)!;
    } else {
      const task = MoviePilotRepository.shared().fetchMediaServerDetail(detailId, this.targetServer());
      if (this.episodeDetailInflight) { this.episodeDetailInflight.set(detailId, task); }
      try {
        selected = await task;
        if (selected && this.episodeDetailCache) { this.episodeDetailCache.set(detailId, selected); }
      } finally {
        if (this.episodeDetailInflight && this.episodeDetailInflight.get(detailId) === task) {
          this.episodeDetailInflight.delete(detailId);
        }
      }
    }
    if (seq === this.partDetailSeq) { this.partDetail = selected; }
  }

  /** 保留后端顺序，仅展示可独立起播的完整多段作品。 */
  private selectedParts(): MpMediaServerPart[] {
    return playableMediaParts(this.partDetail?.parts);
  }

  /** 拉取并缓存指定分集的完整媒体源列表；已有缓存且非强制刷新时直接复用，不覆盖已选版本。 */
  private async ensureEpisodeSourcesLoaded(
    epItemId: string,
    server: string,
    expectedSeq: number,
    activate: boolean,
    forceRefresh: boolean = false
  ): Promise<MpMediaServerSource[]> {
    const owner = MoviePilotRepository.shared().authLifecycleGeneration();
    if (!epItemId) { return []; }
    if (!forceRefresh) {
      const cached = this.prePlayState.cachedSources(epItemId);
      if (cached && cached.length > 0) {
        if (activate) {
          this.prePlayState.setPreviewedEpisodeId(epItemId);
          this.syncPrePlayUiState();
        }
        return cached;
      }
    }
    try {
      const epDetail = await this.fetchDetailDeduped(epItemId, server);
      if (!this.isCurrentDetailLoad(expectedSeq, owner)) { return []; }
      if (epDetail && epDetail.mediaSources.length > 0) {
        this.prePlayState.applyEpisodeSources(
          epItemId,
          epDetail.mediaSources,
          activate && this.selectedEpisodeId === epItemId,
          PlaybackPreferencesStore.getPreferZhSub(),
          recommendedEdition(epDetail.mediaSources, '', supportsHdr())
        );
        this.syncPrePlayUiState();
        return epDetail.mediaSources;
      }
    } catch {
      // ignore episode stream preview failure
    }
    return [];
  }

  /** 点击分集卡片时先等待并缓存该集媒体源，多版本未确认时弹出原生半模态选版后再起播。 */
  private async handleEpisodeCardTap(ep: MpMediaServerEpisode): Promise<void> {
    const reqSeq = ++this.playRequestSeq;
    const expectedLoadSeq = this.loadSeq;
    const wasActivePreview = this.prePlayState.activeOwnerItemId() === ep.itemId;
    const shouldActivate = !this.detail || this.detail.mediaSources.length === 0;
    this.selectedEpisodeId = ep.itemId;
    if (shouldActivate) {
      this.prePlayState.setPreviewedEpisodeId(ep.itemId);
      this.syncPrePlayUiState();
    }
    const epTitle = this.detail
      ? `${this.detail.title} · ${ep.episodeNumber > 0 ? 'E' + String(ep.episodeNumber).padStart(2, '0') + ' ' : ''}${ep.title}`
      : ep.title;
    const epSub = ep.premiereDate || this.targetServer();
    const sources = await this.ensureEpisodeSourcesLoaded(
      ep.itemId,
      ep.server || this.targetServer(),
      expectedLoadSeq,
      shouldActivate,
      false
    );
    if (reqSeq !== this.playRequestSeq || expectedLoadSeq !== this.loadSeq) {
      return;
    }
    if (this.prePlayState.shouldPromptVersionPicker(ep.itemId, wasActivePreview) && sources.length > 1) {
      this.pendingPlayItemId = ep.itemId;
      this.pendingPlayTitle = epTitle;
      this.pendingPlaySub = epSub;
      this.pendingVersionTitle = epTitle;
      this.pendingVersionSources = sources;
      this.showVersionPickerSheet = true;
      return;
    }
    await this.playTargetItem(ep.itemId, epTitle, epSub);
  }

  private nextPlayableEpisodeIndex(): number {
    if (this.episodes.length === 0) {
      return 0;
    }
    const resumableIdx = this.episodes.findIndex(
      (e: MpMediaServerEpisode) => !e.played && e.resumePositionMs > 30000
    );
    if (resumableIdx >= 0) {
      return resumableIdx;
    }
    const unplayedIdx = this.episodes.findIndex((e: MpMediaServerEpisode) => !e.played);
    return unplayedIdx >= 0 ? unplayedIdx : 0;
  }

  /** 将毫秒位置格式化为影院标准 `HH:MM:SS` 时间码（例如 `00:15:15`）。 */
  private formatCinemaTimecode(ms: number): string {
    if (!Number.isFinite(ms) || ms <= 0) { return '00:00:00'; }
    const totalSec = Math.floor(ms / 1000);
    const hrs = Math.floor(totalSec / 3600);
    const mins = Math.floor((totalSec % 3600) / 60);
    const secs = totalSec % 60;
    const pad = (n: number): string => String(n).padStart(2, '0');
    return `${pad(hrs)}:${pad(mins)}:${pad(secs)}`;
  }

  /** 解析当前主播放按钮对应的目标分集或专辑曲目（若当前为单部影片/单曲则返回 null）。 */
  private activePlayableEpisode(): MpMediaServerEpisode | null {
    if (!this.detail || this.episodes.length === 0) { return null; }
    if (this.isMusicAlbum(this.detail)) {
      return this.episodes.find((e: MpMediaServerEpisode) => e.itemId === this.selectedEpisodeId)
        ?? this.episodes.find((e: MpMediaServerEpisode) => !e.played && e.resumePositionMs > 0)
        ?? this.episodes[0];
    }
    if (this.isSeriesOrSeason(this.detail)) {
      return this.episodes.find((e: MpMediaServerEpisode) => e.itemId === this.selectedEpisodeId)
        ?? this.episodes[this.nextPlayableEpisodeIndex()];
    }
    return null;
  }

  /** 获取当前活跃可播目标的未看断点（毫秒）；已观看时归零。 */
  private activeResumePositionMs(): number {
    const ep = this.activePlayableEpisode();
    if (ep) {
      return ep.played ? 0 : Math.max(0, ep.resumePositionMs);
    }
    if (this.detail) {
      return this.detail.played ? 0 : Math.max(0, this.detail.resumePositionMs);
    }
    return 0;
  }

  /** 获取当前活跃可播目标的总时长（毫秒）。 */
  private activeDurationMs(): number {
    const ep = this.activePlayableEpisode();
    if (ep && ep.durationMs > 0) { return ep.durationMs; }
    if (this.detail && this.detail.durationMs > 0) { return this.detail.durationMs; }
    const src = this.activeSource();
    if (src && src.durationMs > 0) { return src.durationMs; }
    return 0;
  }

  /** 获取当前活跃可播目标的已播放百分比（0..100）。 */
  private activePlayedPercentage(): number {
    const ep = this.activePlayableEpisode();
    if (ep) {
      return ep.played ? 0 : Math.max(0, ep.playedPercentage);
    }
    if (this.detail) {
      return this.detail.played ? 0 : Math.max(0, this.detail.playedPercentage);
    }
    return 0;
  }

  /** 判断当前活跃可播目标是否已标记为已观看。 */
  private activeIsPlayed(): boolean {
    const ep = this.activePlayableEpisode();
    if (ep && !this.isMusicAlbum(this.detail)) {
      return ep.played === true;
    }
    return this.detail ? this.detail.played === true : false;
  }

  /** 计算主播放胶囊内嵌水平进度填充比例（存在未看断点时钳制到 8%..95% 以确保清晰可见）。 */
  private playProgressPercent(): number {
    if (this.isBoxSet(this.detail)) { return 0; }
    const resumeMs = this.activeResumePositionMs();
    if (this.activeIsPlayed() || resumeMs <= 0) { return 0; }
    const durationMs = this.activeDurationMs();
    const raw = durationMs > 0 ? (resumeMs / durationMs) * 100 : this.activePlayedPercentage();
    return Math.min(95, Math.max(8, Math.round(raw)));
  }

  /** 判断当前条目是否应展示「从头播放」辅助圆钮。 */
  private canRestartFromBeginning(): boolean {
    return !this.isBoxSet(this.detail) && this.activeResumePositionMs() > 0 && !this.activeIsPlayed();
  }

  /** 判断当前条目是否支持已观看状态切换。 */
  private canToggleWatched(): boolean {
    return this.detail !== null && !this.isMusicDetail(this.detail) && !this.isBoxSet(this.detail) && this.targetServer().length > 0;
  }

  /** 主播放胶囊的简洁主标题（如「播放」「播放 E03」「播放全部」）。 */
  private primaryPlayTitle(): string {
    if (this.isMusicAlbum(this.detail)) {
      const resumeMs = this.activeResumePositionMs();
      return (resumeMs > 0 && !this.activeIsPlayed()) ? '播放' : '播放全部';
    }
    if (this.detail && this.isSeriesOrSeason(this.detail) && this.episodes.length > 0) {
      const ep = this.activePlayableEpisode();
      const epTag = ep && ep.episodeNumber > 0 ? ` E${String(ep.episodeNumber).padStart(2, '0')}` : '';
      return `播放${epTag}`;
    }
    return '播放';
  }

  /** 主播放胶囊右侧伴随时间码（仅存在未看断点时展示）。 */
  private primaryPlayTimecode(): string {
    const resumeMs = this.activeResumePositionMs();
    if (resumeMs <= 0 || this.activeIsPlayed()) { return ''; }
    const tc = this.formatCinemaTimecode(resumeMs);
    if (this.detail && this.isSeriesOrSeason(this.detail) && this.episodes.length > 0) {
      return `· ${tc}`;
    }
    return tc;
  }

  /** 切换当前主条目（或剧集活跃分集）的已观看状态并同步本地 UI 与全局修订号。 */
  private async toggleActivePlayed(): Promise<void> {
    if (this.togglingPlayed || this.updatingPlayedItemId.length > 0 || !this.detail) { return; }
    if (this.isSeriesOrSeason(this.detail) && this.episodes.length > 0) {
      const ep = this.activePlayableEpisode();
      if (ep) {
        await this.setEpisodePlayed(ep);
        if (this.statusMsg.length > 0) {
          this.showToastSafe(this.statusMsg);
        }
        return;
      }
    }
    const d = this.detail;
    const srv = this.targetServer();
    if (!srv) { return; }
    const nextPlayed = !d.played;
    this.togglingPlayed = true;
    try {
      const res = await MoviePilotRepository.shared().setMediaServerPlayed(srv, d.itemId, nextPlayed);
      this.statusMsg = res.message || (nextPlayed ? '已标记为已观看' : '已取消已观看');
      this.statusIsError = !res.success;
      if (res.success) {
        const updated: MpMediaServerDetail = {
          itemId: d.itemId,
          server: d.server,
          serverType: d.serverType,
          itemType: d.itemType,
          mediaType: d.mediaType,
          title: d.title,
          originalTitle: d.originalTitle,
          subtitle: d.subtitle,
          tagline: d.tagline,
          overview: d.overview,
          year: d.year,
          premiereDate: d.premiereDate,
          rating: d.rating,
          criticRating: d.criticRating,
          ratings: d.ratings,
          officialRating: d.officialRating,
          durationMs: d.durationMs,
          posterUrl: d.posterUrl,
          backdropUrl: d.backdropUrl,
          thumbUrl: d.thumbUrl,
          genres: d.genres,
          studios: d.studios,
          people: d.people,
          mediaSource: d.mediaSource,
          mediaId: d.mediaId,
          imdbId: d.imdbId,
          tmdbId: d.tmdbId,
          tvdbId: d.tvdbId,
          doubanId: d.doubanId,
          parentId: d.parentId,
          seriesId: d.seriesId,
          seriesName: d.seriesName,
          seasonId: d.seasonId,
          seasonName: d.seasonName,
          seasonNumber: d.seasonNumber,
          episodeNumber: d.episodeNumber,
          seasonCount: d.seasonCount,
          episodeCount: d.episodeCount,
          childCount: d.childCount,
          played: nextPlayed,
          playedKnown: true,
          playedPercentage: nextPlayed ? 100 : 0,
          resumePositionMs: 0,
          mediaSources: d.mediaSources,
          partCount: d.partCount,
          parts: d.parts,
          playUrl: d.playUrl,
          canPlay: d.canPlay,
          favorite: d.favorite,
          artist: d.artist,
          album: d.album,
          discNumber: d.discNumber,
          trackNumber: d.trackNumber
        };
        this.detail = updated;
        const revision = (AppStorage.get<number>(PLAYBACK_SYNC_REVISION_KEY) ?? 0) + 1;
        this.selfTriggeredPlaybackRevision = revision;
        AppStorage.setOrCreate<number>(PLAYBACK_SYNC_REVISION_KEY, revision);
      }
      this.showToastSafe(this.statusMsg);
    } finally {
      this.togglingPlayed = false;
    }
  }

  /** 从 00:00 重新开始播放当前条目（显式跳过服务端与本地断点）。 */
  private restartFromBeginning(): void {
    this.playTargetItem(undefined, undefined, undefined, undefined, true);
  }

  /** 将 `YYYY-MM-DD` 格式化为中文上映日期（如 `2026年12月16日`）。 */
  private formatPremiereDateDisplay(raw: string): string {
    const clean = (raw ?? '').trim();
    const match = /^(\d{4})-(\d{1,2})-(\d{1,2})/.exec(clean);
    if (match) {
      return `${match[1]}年${Number(match[2])}月${Number(match[3])}日`;
    }
    return clean;
  }

  /** 从视频轨道推断分辨率简标（4K / 1080P / 720P）。 */
  private videoResolutionTag(video: MpMediaServerStream): string {
    if (video.width >= 3800 || video.height >= 2000) { return '4K'; }
    if (video.width >= 1900 || video.height >= 1000) { return '1080P'; }
    if (video.width >= 1200 || video.height >= 700) { return '720P'; }
    return video.height > 0 ? `${video.height}P` : '';
  }

  /** 格式化视频帧率简标（如 `24FPS`）。 */
  private videoFpsTag(raw?: string): string {
    const clean = (raw ?? '').trim();
    if (!clean) { return ''; }
    const val = parseFloat(clean);
    if (!Number.isFinite(val) || val <= 0) { return ''; }
    return `${Math.round(val)}FPS`;
  }

  /** 汇总 Hero 居中纯文字元数据行（时长 / 日期 / 分辨率 / 动态范围 / 帧率 / 文件大小）。 */
  private heroMetadataLine(): string {
    const parts: string[] = [];
    const d = this.detail;
    if (this.isMusicAlbum(d)) {
      const count = this.episodes.length > 0 ? this.episodes.length : (d?.childCount ?? 0);
      if (count > 0) { parts.push(`共 ${count} 首`); }
    } else if (this.isAudioItem(d)) {
      if (d && d.durationMs > 0) { parts.push(formatMediaDurationMs(d.durationMs)); }
    } else if (d && d.durationMs > 0) {
      const rt = formatRuntimeMinutes(d.durationMs);
      if (rt.length > 0) { parts.push(rt); }
    }
    const dateLabel = d && d.premiereDate.length > 0
      ? this.formatPremiereDateDisplay(d.premiereDate)
      : (d ? d.year : this.item.year);
    if (dateLabel.length > 0) { parts.push(dateLabel); }
    const src = this.activeSource();
    if (src) {
      const video = src.streams.find((st: MpMediaServerStream) => st.type === 'video');
      if (video) {
        const res = this.videoResolutionTag(video);
        if (res.length > 0) { parts.push(res); }
        const vRange = (video.videoRange ?? '').trim();
        if (vRange.length > 0) { parts.push(vRange); }
        const fps = this.videoFpsTag(video.frameRate);
        if (fps.length > 0) { parts.push(fps); }
      }
      if (src.sizeBytes > 0) {
        parts.push(formatByteSize(src.sizeBytes));
      } else if (!video && src.container.length > 0) {
        parts.push(src.container.toUpperCase());
      }
    }
    return parts.join('  ');
  }

  /** 汇总 Hero 居中纯文字类型行（如 `科幻 · 动作 · 冒险`）。 */
  private heroGenresLine(): string {
    if (!this.detail || this.detail.genres.length === 0) { return ''; }
    return this.detail.genres.slice(0, 5).join(' · ');
  }

  /** 根据第二层图标按钮数量动态收窄间距，避免窄屏溢出。 */
  private secondaryActionSpacing(): number {
    let count = 0;
    if (this.canRestartFromBeginning()) { count++; }
    if (this.canToggleWatched()) { count++; }
    if (this.detail !== null && this.targetServer().length > 0) { count++; }
    if (!this.isMusicDetail(this.detail) && this.canSubscribe) { count++; }
    if (this.canSearch && this.resourceSearchEnable) { count++; }
    return count >= 5 ? 12 : 18;
  }

  private primaryPlayButtonLabel(): string {
    const tc = this.primaryPlayTimecode();
    return tc.length > 0 ? `${this.primaryPlayTitle()} ${tc}` : this.primaryPlayTitle();
  }

  private activeMediaSources(): MpMediaServerSource[] {
    if (this.detail && this.detail.mediaSources.length > 0) {
      return this.detail.mediaSources;
    }
    return this.fallbackEpisodeSources;
  }

  /** 按已同步的版本下标读取当前媒体源。 */
  private activeSource(): MpMediaServerSource | null {
    const list = this.activeMediaSources();
    if (list.length === 0) { return null; }
    const idx = Math.min(Math.max(0, this.selectedSourceIdx), list.length - 1);
    return list[idx];
  }

  /** 从所选分集、版本或分段起播，分卷由播放器统一展开；支持显式从 00:00 重播。 */
  private async playTargetItem(
    overrideItemId?: string,
    overrideTitle?: string,
    overrideSubtitle?: string,
    partItemId?: string,
    forceRestartFromZero: boolean = false
  ): Promise<void> {
    const epoch = ++this.playRequestSeq;
    const account = MoviePilotRepository.shared().settingsSessionGeneration();
    const srv = this.targetServer();
    const isAlbum = this.isMusicAlbum(this.detail);
    const isTv = this.isSeriesOrSeason(this.detail);
    let playId = overrideItemId ?? '';
    let playTitle = overrideTitle ?? (this.detail ? this.detail.title : this.item.title);
    let playSub = overrideSubtitle ?? (this.detail ? (this.detail.year || this.detail.server) : this.item.year);
    let queueIndex = 0;

    if (!playId) {
      if (this.detail && (isTv || isAlbum) && this.episodes.length > 0) {
        const matchedIdx = this.episodes.findIndex((e: MpMediaServerEpisode) => e.itemId === this.selectedEpisodeId);
        queueIndex = matchedIdx >= 0 ? matchedIdx : (isAlbum ? 0 : this.nextPlayableEpisodeIndex());
        const chosen = this.episodes[queueIndex];
        playId = chosen.itemId;
        if (isAlbum) {
          playTitle = chosen.title;
          playSub = this.detail.subtitle || this.detail.title;
        } else {
          playTitle = `${this.detail.title} · E${String(chosen.episodeNumber).padStart(2, '0')} ${chosen.title}`;
        }
      } else {
        playId = this.targetItemId();
      }
    } else if (this.episodes.length > 0) {
      const idx = this.episodes.findIndex((e: MpMediaServerEpisode) => e.itemId === playId);
      if (idx >= 0) {
        queueIndex = idx;
      }
    }
    if (!playId) { return; }

    const resolved = isAlbum
      ? null
      : this.prePlayState.resolvePlayback(playId, PlaybackPreferencesStore.getPreferZhSub());
    const mediaSourceId = resolved ? resolved.mediaSourceId : '';
    const preferredAudioIndex: number | undefined = resolved ? resolved.preferredAudioIndex : undefined;
    const preferredAudioLang: string | undefined = resolved ? resolved.preferredAudioLang : undefined;
    const preferredSubLang: string | undefined = resolved ? resolved.preferredSubLang : undefined;
    const selectedSubIdHint: string = resolved ? resolved.selectedSubIdHint : '';
    const disableSubtitles: boolean = resolved ? resolved.disableSubtitles : false;

    const queue: HarmonyQueueItem[] = [];
    if ((isTv || isAlbum) && this.episodes.length > 0) {
      for (let i = 0; i < this.episodes.length; i++) {
        const ep = this.episodes[i];
        const epNumPrefix = (!isAlbum && ep.episodeNumber > 0)
          ? `E${String(ep.episodeNumber).padStart(2, '0')} · `
          : '';
        queue.push({
          itemId: ep.itemId,
          title: `${epNumPrefix}${ep.title}`,
          subtitle: this.detail ? this.detail.title : srv,
          server: ep.server || srv,
          artworkUrl: ep.thumbUrl || ep.posterUrl || (this.detail ? this.detail.posterUrl : ''),
          artist: isAlbum && this.detail ? (ep.artist || ep.subtitle || this.resolvedMusicArtist(this.detail)) : undefined,
          album: isAlbum && this.detail ? this.detail.title : undefined,
          trackNumber: (ep.trackNumber ?? 0) > 0 ? (ep.trackNumber ?? 1) : (ep.episodeNumber > 0 ? ep.episodeNumber : (i + 1)),
          durationMs: ep.durationMs,
          resumePositionMs: (forceRestartFromZero && i === queueIndex) ? 0 : ep.resumePositionMs
        });
      }
    }

    if (isTv && this.detail && queue.length > 0) {
      markSeasonTail(queue, this.detail.itemId, this.currentSeasonNumber() ?? 0, this.seasons);
    }
    const includeQueue = queue.length > 1 || (queue.length === 1 && !!queue[0].remainingSeasons);
    try {
      const streamInfo = await MoviePilotRepository.shared().fetchVideoStreamInfo(playId, srv, mediaSourceId);
      if (epoch !== this.playRequestSeq || account !== MoviePilotRepository.shared().settingsSessionGeneration()) { return; }
      if (streamInfo && streamInfo.contentUrl.length > 0 &&
        (!mediaSourceId || !streamInfo.mediaSourceId || mediaSourceId === streamInfo.mediaSourceId)) {
        let preferredExternalSubUrl: string | undefined = undefined;
        if (selectedSubIdHint.length > 0 && streamInfo.subtitles.length > 0) {
          const hitExt = streamInfo.subtitles.find((s) => s.subtitleId === selectedSubIdHint);
          if (hitExt) {
            preferredExternalSubUrl = hitExt.url;
          }
        }
        const chosenEp = (this.episodes.length > queueIndex && this.episodes[queueIndex].itemId === playId)
          ? this.episodes[queueIndex]
          : undefined;
        const resumeOverride = chosenEp && chosenEp.resumePositionMs > 0
          ? chosenEp.resumePositionMs
          : (this.detail && !overrideItemId ? this.detail.resumePositionMs : 0);
        const artworkOverride = (chosenEp && (chosenEp.thumbUrl || chosenEp.posterUrl))
          ? (chosenEp.thumbUrl || chosenEp.posterUrl)
          : (this.detail ? (this.detail.posterUrl || this.detail.backdropUrl) : this.item.posterUrl);

        const request = buildPlaybackRequestFromStreamInfo(
          streamInfo,
          playTitle,
          playSub,
          {
            preferredAudioIndex: preferredAudioIndex,
            preferredAudioLang: preferredAudioLang,
            preferredSubLang: preferredSubLang,
            preferredExternalSubUrl: preferredExternalSubUrl,
            disableSubtitles: disableSubtitles,
            queue: includeQueue ? queue : undefined,
            queueIndex: includeQueue ? queueIndex : undefined,
            overrideResumeMs: forceRestartFromZero ? 0 : (streamInfo.resumePositionMs > 0 ? streamInfo.resumePositionMs : resumeOverride),
            forceRestartFromZero: forceRestartFromZero,
            overrideArtworkUrl: artworkOverride
          }
        );
        request.requestedPartItemId = partItemId;
        if (resolved) {
          request.editionProfile = editionSignature(resolved.source);
          request.editionLabel = playbackEditionLabel(resolved.source);
          request.sourceContainer = resolved.source.container;
          request.manualAudio = resolved.manualAudio;
          request.manualSubtitle = resolved.manualSubtitle;
          request.preferredEmbeddedSubIndex = resolved.preferredEmbeddedSubIndex;
          if (this.detail?.itemId === playId) { request.editionDetail = this.detail; }
        }
        this.onPlayMedia(request);
        return;
      }
    } catch {
      // fallback below
    }
    if (epoch !== this.playRequestSeq || account !== MoviePilotRepository.shared().settingsSessionGeneration()) { return; }
    const fallbackPlayUrl = this.detail ? this.detail.playUrl : this.item.playUrl;
    if (!mediaSourceId && fallbackPlayUrl.length > 0) {
      this.onPlayMedia({
        url: fallbackPlayUrl,
        title: playTitle,
        subtitle: playSub,
        isAudio: isAlbum
      });
    } else {
      this.statusIsError = true;
      this.statusMsg = '当前条目暂无法获取直连媒体流地址';
      this.showToastSafe(this.statusMsg);
    }
  }

  /** 查询当前季的完整性；切季、离页或换片后的旧响应不更新按钮。 */
  private async refreshLibraryCoverage(): Promise<void> {
    const generation = ++this.coverageSeq;
    this.libraryComplete = undefined;
    const detail = this.detail;
    if (!detail) { return; }
    try {
      const complete = await MoviePilotRepository.shared().fetchMediaLibraryComplete(
        this.buildSubscribeProxyItem(detail), this.currentSeasonNumber());
      if (generation === this.coverageSeq) { this.libraryComplete = complete; }
    } catch { /* 保持未知，不推断洗版。 */ }
  }

  /** 离页时废弃完整性查询与尚未提交的表单。 */
  aboutToDisappear(): void {
    this.coverageSeq++;
    this.loadSeq++;
    this.showSubscribeOptions = false;
  }

  /** 已订阅保留取消确认；未订阅只打开草稿，不直接发送创建请求。 */
  private async handleToggleSubscribe(): Promise<void> {
    if (this.mutatingSubscribe) { return; }
    const proxy = this.buildSubscribeProxyItem(this.detail);
    const sn = this.currentSeasonNumber();

    if (this.isPrimarySubscribed()) {
      this.getUIContext().showAlertDialog({
        title: '取消订阅',
        message: `确定要取消订阅「${proxy.title}${sn !== undefined && this.seasons.length > 0 ? ' · 第 ' + sn + ' 季' : ''}」吗？`,
        autoCancel: true,
        primaryButton: { value: '保留订阅', action: () => {} },
        secondaryButton: {
          value: '取消订阅',
          fontColor: '#E84855',
          action: async () => {
            this.mutatingSubscribe = true;
            this.userMutatedSubscribe = true;
            const ok = await MoviePilotRepository.shared().deleteMediaSubscribe(proxy, sn);
            this.mutatingSubscribe = false;
            if (ok) {
              if (sn !== undefined) {
                this.subscribedSeasons = this.subscribedSeasons.filter((x: number) => x !== sn);
                this.subscribed = this.subscribedSeasons.length > 0;
              } else {
                this.subscribed = false;
                this.subscribedSeasons = [];
              }
              this.statusIsError = false;
              this.statusMsg = '已取消订阅';
              this.showToastSafe(this.statusMsg);
            } else {
              this.statusIsError = true;
              this.statusMsg = '取消订阅失败';
            }
          }
        }
      });
      return;
    }

    this.subscribeTarget = proxy;
    this.subscribeSeason = sn;
    this.subscribeMode = this.resourceSearchEnable && this.libraryComplete === true ? (sn !== undefined ? 2 : 1) : 0;
    this.subscribeQuality = '';
    this.subscribeResolution = '';
    this.subscribeEffect = '';
    this.subscribeKeyword = '';
    this.showSubscribeOptions = true;
  }

  /** 用户确认后才提交固定作品与季号；失败保留所选模式以便重试。 */
  private async confirmSubscribe(): Promise<void> {
    const proxy = this.subscribeTarget;
    const sn = this.subscribeSeason;
    if (!proxy || this.mutatingSubscribe) { return; }
    const seq = this.loadSeq;
    this.mutatingSubscribe = true;
    this.userMutatedSubscribe = true;
    const options: MpSubscribeCreateOptions = {
      bestVersion: this.resourceSearchEnable && this.subscribeMode > 0, bestVersionFull: this.resourceSearchEnable && this.subscribeMode === 2,
      quality: this.subscribeQuality, resolution: this.subscribeResolution,
      effect: this.subscribeEffect, keyword: this.resourceSearchEnable ? this.subscribeKeyword : ''
    };
    try {
      const res = await MoviePilotRepository.shared().addSubscribeWithMessage(proxy, sn, options);
      if (seq !== this.loadSeq) { return; }
      if (res.ok) {
        this.showSubscribeOptions = false;
        this.subscribed = true;
        if (sn !== undefined && !this.subscribedSeasons.includes(sn)) {
          const next = [...this.subscribedSeasons, sn];
          next.sort((a: number, b: number) => a - b);
          this.subscribedSeasons = next;
        }
        this.statusIsError = false;
        this.statusMsg = res.message || '已添加至订阅队列';
        this.showToastSafe(this.statusMsg);
      } else {
        this.statusIsError = true;
        this.statusMsg = res.message || '添加订阅失败';
        this.showToastSafe(this.statusMsg);
      }
    } catch {
      if (seq === this.loadSeq) {
        this.statusIsError = true;
        this.statusMsg = '订阅添加失败，请稍后重试';
      }
    } finally {
      if (seq === this.loadSeq) { this.mutatingSubscribe = false; }
    }
  }

  private externalLinks(): ExternalLinkChipItem[] {
    const d = this.detail;
    if (!d) { return []; }
    const isTv = this.isSeriesOrSeason(d) || d.itemType.toLowerCase() === 'episode';
    const links: ExternalLinkChipItem[] = [];
    if (d.doubanId.length > 0) {
      links.push({
        id: 'douban',
        label: '豆瓣',
        url: `https://movie.douban.com/subject/${encodeURIComponent(d.doubanId)}/`
      });
    }
    if (d.imdbId.length > 0) {
      links.push({
        id: 'imdb',
        label: 'IMDb',
        url: `https://www.imdb.com/title/${encodeURIComponent(d.imdbId)}/`
      });
    }
    if (d.tmdbId.length > 0) {
      links.push({
        id: 'tmdb',
        label: 'TheMovieDb',
        url: `https://www.themoviedb.org/${isTv ? 'tv' : 'movie'}/${encodeURIComponent(d.tmdbId)}`
      });
    }
    if (d.imdbId.length > 0) {
      links.push({
        id: 'trakt',
        label: 'Trakt',
        url: `https://trakt.tv/${isTv ? 'shows' : 'movies'}/${encodeURIComponent(d.imdbId)}`
      });
    } else if (d.tmdbId.length > 0) {
      links.push({
        id: 'trakt',
        label: 'Trakt',
        url: `https://trakt.tv/search/tmdb/${encodeURIComponent(d.tmdbId)}?id_type=${isTv ? 'show' : 'movie'}`
      });
    }
    if (d.tvdbId.length > 0 && isTv) {
      links.push({
        id: 'tvdb',
        label: 'TheTVDB',
        url: `https://thetvdb.com/dereferrer/series/${encodeURIComponent(d.tvdbId)}`
      });
    }
    return links;
  }

  private openExternalUrl(url: string): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      };
      ctx.startAbility(want).catch(() => {
        this.showToastSafe('当前设备无法打开外部浏览器');
      });
    } catch {
      this.showToastSafe('当前设备无法打开外部浏览器');
    }
  }

  private buildStreamFieldRows(st: MpMediaServerStream): StreamFieldRow[] {
    const rows: StreamFieldRow[] = [];
    const pushIf = (label: string, val: string): void => {
      const clean = (val ?? '').trim();
      if (clean.length > 0) {
        rows.push({ label: label, value: clean });
      }
    };

    if (st.type === 'video') {
      pushIf('标题', st.displayTitle || st.title);
      pushIf('内嵌标题', st.title);
      pushIf('编码', st.codec);
      if (st.width > 0 && st.height > 0) {
        pushIf('分辨率', `${st.width}x${st.height}`);
      }
      if (st.frameRate !== undefined) {
        pushIf('帧率', st.frameRate);
      }
      pushIf('比特率', st.formattedBitrate);
      pushIf('动态范围', st.videoRange);
      if (st.profile !== undefined) {
        pushIf('配置', st.profile);
      }
      if (st.level !== undefined) {
        pushIf('等级', st.level);
      }
      pushIf('长宽比', st.inferredAspectRatio);
      if (st.isInterlaced !== undefined) {
        pushIf('交错', st.isInterlaced ? '是' : '否');
      }
      if (st.colorPrimaries !== undefined) {
        pushIf('基色', st.colorPrimaries);
      }
      if (st.colorSpace !== undefined) {
        pushIf('色域', st.colorSpace);
      }
      if (st.bitDepth !== undefined && st.bitDepth > 0) {
        pushIf('位深', String(st.bitDepth));
      }
      return rows;
    }

    if (st.type === 'audio') {
      pushIf('标题', st.displayTitle || st.title);
      pushIf('内嵌标题', st.title);
      pushIf('语言', st.language);
      pushIf('布局', st.channelLayout);
      if (st.channels > 0) {
        pushIf('声道', String(st.channels));
      }
      pushIf('编码', st.codec);
      pushIf('比特率', st.formattedBitrate);
      if (st.sampleRate !== undefined && st.sampleRate > 0) {
        pushIf('采样率', `${st.sampleRate}Hz`);
      }
      pushIf('外部', st.isExternal ? '是' : '否');
      pushIf('默认', st.isDefault ? '是' : '否');
      return rows;
    }

    pushIf('标题', st.displayTitle || st.title);
    pushIf('内嵌标题', st.title);
    pushIf('语言', st.language);
    pushIf('编码', st.codec);
    pushIf('强制', st.isForced ? '是' : '否');
    pushIf('外部', st.isExternal ? '是' : '否');
    pushIf('默认', st.isDefault ? '是' : '否');
    return rows;
  }

  private episodeStillUrl(ep: MpMediaServerEpisode): string {
    if (ep.thumbUrl.length > 0) { return ep.thumbUrl; }
    if (ep.backdropUrl.length > 0) { return ep.backdropUrl; }
    if (this.detail && this.detail.backdropUrl.length > 0) { return this.detail.backdropUrl; }
    if (ep.posterUrl.length > 0) { return ep.posterUrl; }
    return this.detail ? this.detail.posterUrl : this.item.backdropUrl;
  }

  /** 多版本分集点击起播前展示的原生版本选择半模态。 */
  @Builder
  versionPickerSheetBuilder() {
    Column({ space: 14 }) {
      HarmonySheetHeader({
        title: '选择播放版本',
        actionText: '',
        actionEnabled: false,
        onCancel: () => {
          this.showVersionPickerSheet = false;
          this.pendingVersionSources = [];
        },
        onAction: () => {}
      })
      if (this.pendingVersionTitle.length > 0) {
        Text(this.pendingVersionTitle)
          .fontSize(13)
          .fontColor(mpSecondaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding({ left: 16, right: 16 })
      }
      Scroll() {
        Column({ space: 10 }) {
          ForEach(this.pendingVersionSources, (src: MpMediaServerSource, idx: number) => {
            Row({ space: 10 }) {
              Text(`${src.name || ('版本 ' + (idx + 1))}${src.sizeBytes > 0 ? ' · ' + formatByteSize(src.sizeBytes) : ''}`)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(mpPrimaryText(this.isDark))
                .layoutWeight(1)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              SymbolGlyph($r('sys.symbol.play_fill'))
                .fontSize(15)
                .fontColor([this.accentHex])
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
            .borderRadius(14)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .onClick(() => {
              const targetId = this.pendingPlayItemId;
              const targetTitle = this.pendingPlayTitle;
              const targetSub = this.pendingPlaySub;
              this.prePlayState.selectSource(src.id, PlaybackPreferencesStore.getPreferZhSub(), targetId);
              this.syncPrePlayUiState();
              this.showVersionPickerSheet = false;
              this.pendingVersionSources = [];
              this.playTargetItem(targetId, targetTitle, targetSub);
            })
          }, (src: MpMediaServerSource, idx: number) => `vp_${src.id}_${idx}`)
        }
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .align(Alignment.Top)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: 12 })
  }

  /** 复用原生半模态表单选择订阅模式及常用过滤规则。 */
  @Builder
  subscribeOptionsBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.resourceSearchEnable && this.subscribeMode > 0 ? '洗版订阅' : '添加订阅',
        cancelText: '取消',
        actionText: this.mutatingSubscribe ? '提交中…' : '确认添加',
        actionEnabled: !this.mutatingSubscribe,
        onCancel: () => { if (!this.mutatingSubscribe) { this.showSubscribeOptions = false; } },
        onAction: () => { this.confirmSubscribe(); }
      })
      Scroll() {
        Column({ space: 14 }) {
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 10 }) {
              Text(this.subscribeTarget?.title ?? '')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark))
                .width('100%')
              if (this.subscribeSeason !== undefined) {
                Text(`第 ${this.subscribeSeason} 季`)
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width('100%')
              }
              if (this.canSearch && this.resourceSearchEnable) {
                Row({ space: 8 }) {
                  NativeAdaptivePill({ title: '普通订阅', selected: this.subscribeMode === 0, onTap: () => { this.subscribeMode = 0; } })
                  NativeAdaptivePill({ title: '自动洗版', selected: this.subscribeMode === 1, onTap: () => { this.subscribeMode = 1; } })
                  if (this.subscribeSeason !== undefined) {
                    NativeAdaptivePill({ title: '全集洗版', selected: this.subscribeMode === 2, onTap: () => { this.subscribeMode = 2; } })
                  }
                }.width('100%')
                Text('洗版会重新寻找更高优先级资源；全集洗版只接受完整季合集。')
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width('100%')
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
          }

          HarmonyFormSectionHeader({ title: '过滤规则（可选）' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            Column() {
              if (this.canSearch && this.resourceSearchEnable) {
                HarmonyFormInputRow({
                  label: '搜索关键词',
                  value: this.subscribeKeyword,
                  placeholder: '留空跟随默认规则',
                  onChange: (value: string) => { this.subscribeKeyword = value; }
                })
                HarmonyFormDivider()
              }
              HarmonyFormInputRow({
                label: '质量',
                value: this.subscribeQuality,
                placeholder: '如 WEB-DL、Remux 或正则',
                onChange: (value: string) => { this.subscribeQuality = value; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '分辨率',
                value: this.subscribeResolution,
                placeholder: '如 4K、1080p 或正则',
                onChange: (value: string) => { this.subscribeResolution = value; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '特效',
                value: this.subscribeEffect,
                placeholder: '如 HDR、杜比视界或正则',
                onChange: (value: string) => { this.subscribeEffect = value; }
              })
            }.width('100%')
          }

          if (this.statusIsError && this.statusMsg.length > 0) {
            Text(this.statusMsg).fontSize(13).fontColor('#E84855').width('100%')
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 24 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  @Builder
  musicAlbumTracksSectionBuilder() {
    if (this.isMusicAlbum(this.detail) && (this.episodes.length > 0 || this.loadingEpisodes)) {
      Column({ space: 10 }) {
        Row() {
          Text('专辑曲目')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          if (this.episodes.length > 0) {
            Text(`共 ${this.episodes.length} 首`)
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        Column({ space: 8 }) {
          if (this.loadingEpisodes && this.episodes.length === 0) {
            ForEach([0, 1, 2, 3], (placeholderIdx: number) => {
              Row({ space: 12 }) {
                HarmonySkeletonBlock({ blockWidth: 22, blockHeight: 14, cornerRadius: 4 })
                HarmonySkeletonBlock({ blockWidth: '65%', blockHeight: 15, cornerRadius: 6 })
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 14, bottom: 14 })
              .borderRadius(14)
              .backgroundColor(HarmonyThemeColors.card(this.isDark, this.paletteId))
            }, (placeholderIdx: number) => `ms_trk_sk_${placeholderIdx}`)
          } else {
            ForEach(this.episodes, (tr: MpMediaServerEpisode, idx: number) => {
              Row({ space: 12 }) {
                Text(String((tr.trackNumber ?? 0) > 0 ? tr.trackNumber : (tr.episodeNumber > 0 ? tr.episodeNumber : (idx + 1))))
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.selectedEpisodeId === tr.itemId ? this.accentHex : mpSecondaryText(this.isDark))
                  .width(24)
                  .textAlign(TextAlign.Center)

                Column({ space: 2 }) {
                  Text(tr.title)
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if ((tr.artist || tr.subtitle).length > 0 &&
                    (tr.artist || tr.subtitle).toLowerCase() !== this.resolvedMusicArtist(this.detail).toLowerCase()) {
                    Text(tr.artist || tr.subtitle)
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (tr.durationMs > 0) {
                  Text(formatMediaDurationMs(tr.durationMs))
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                }

                SymbolGlyph($r('sys.symbol.play_circle'))
                  .fontSize(20)
                  .fontColor([this.accentHex])
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(14)
              .backgroundColor(HarmonyThemeColors.card(this.isDark, this.paletteId))
              .onClick(() => {
                this.selectedEpisodeId = tr.itemId;
                this.playTargetItem(tr.itemId, tr.title, tr.artist || tr.subtitle || this.resolvedMusicArtist(this.detail) || (this.detail ? this.detail.title : this.targetServer()));
              })
            }, (tr: MpMediaServerEpisode, idx: number) => `ms_trk_${idx}_${tr.itemId}`)
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
      }
      .width('100%')
    }
  }

  @Builder
  episodesHorizontalSectionBuilder() {
    if (!this.isMusicAlbum(this.detail) && (this.seasons.length > 0 || this.episodes.length > 0 || this.loadingEpisodes)) {
      Column({ space: 12 }) {
        Row() {
          Text('剧集')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          if (!this.loadingEpisodes && this.episodes.length > 0) {
            Text(`共 ${this.episodes.length} 集`)
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        if (this.seasons.length > 1) {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.seasons, (s: MpMediaServerEpisode, idx: number) => {
                NativeAdaptivePill({
                  title: s.title || (s.seasonNumber >= 0 ? `第 ${s.seasonNumber} 季` : `季 ${idx + 1}`),
                  selected: this.activeSeasonIdx === idx,
                  onTap: () => {
                    if (this.activeSeasonIdx === idx) { return; }
                    this.activeSeasonIdx = idx;
                    this.refreshLibraryCoverage();
                    if (this.detail) {
                      this.loadSeasonEpisodes(
                        this.detail.itemId,
                        this.detail.server,
                        s.itemId,
                        s.seasonNumber >= 0 ? s.seasonNumber : undefined,
                        this.loadSeq
                      );
                    }
                  }
                })
              }, (s: MpMediaServerEpisode, idx: number) => `${s.itemId}_${idx}_${this.activeSeasonIdx === idx}`)
            }
            .padding({ left: 16, right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (this.loadingEpisodes) {
          HarmonySkeletonHost({ loadingLabel: '正在加载分集列表' }) {
            HarmonyEpisodeStripSkeleton({
              showHeader: false,
              showSeasonPills: false,
              itemCount: 3
            })
          }
        } else if (this.episodes.length > 0) {
          Scroll() {
            Row({ space: 12 }) {
              ForEach(this.episodes, (ep: MpMediaServerEpisode) => {
                Column({ space: 6 }) {
                  Stack({ alignContent: Alignment.BottomStart }) {
                    if (this.episodeStillUrl(ep).length > 0) {
                      MpRemoteImage({
                        src: this.episodeStillUrl(ep),
                        imgWidth: 228,
                        imgHeight: 128,
                        imgRadius: 14,
                        placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                      })
                    } else {
                      Column()
                        .width(228)
                        .height(128)
                        .borderRadius(14)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    }

                    Column()
                      .width(228)
                      .height(54)
                      .borderRadius({ bottomLeft: 14, bottomRight: 14 })
                      .linearGradient({ angle: 180, colors: [['#00000000', 0], ['#C8000000', 1]] })

                    Stack() {
                      SymbolGlyph($r('sys.symbol.play_fill'))
                        .fontSize(16)
                        .fontColor([Color.White])
                    }
                    .width(30)
                    .height(30)
                    .borderRadius(15)
                    .backgroundColor('#80000000')
                    .position({ right: 8, bottom: 8 })
                    .accessibilityText(ep.played ? '已播放，再次播放' : '播放')

                    Column({ space: 5 }) {
                      Row() {
                        Text(ep.episodeNumber > 0 ? `E${String(ep.episodeNumber).padStart(2, '0')}` : '单集')
                          .fontSize(10)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(Color.White)
                          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                          .borderRadius(8)
                          .backgroundColor('#B810141E')
                        Blank()
                        if (ep.durationMs > 0) {
                          Text(formatRuntimeMinutes(ep.durationMs))
                            .fontSize(10)
                            .fontColor('#E6FFFFFF')
                            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                            .borderRadius(8)
                            .backgroundColor('#8C000000')
                        }
                      }
                      .width('100%')

                      if (ep.playedPercentage > 0 && !ep.played) {
                        Progress({
                          value: Math.min(100, Math.max(0, ep.playedPercentage)),
                          total: 100,
                          type: ProgressType.Linear
                        })
                          .color(this.accentHex)
                          .backgroundColor('#44FFFFFF')
                          .width('100%')
                      }
                    }
                    .width(228)
                    .padding({ left: 8, right: 44, bottom: 8 })

                    if (this.selectedEpisodeId === ep.itemId) {
                      Column()
                        .width(228)
                        .height(128)
                        .borderRadius(14)
                        .border({ width: 1.8, color: this.accentHex, radius: 14 })
                        .hitTestBehavior(HitTestMode.None)
                    }
                  }
                  .shadow({ radius: 10, color: this.isDark ? '#32000000' : '#14000000', offsetY: 4 })

                  Text(ep.title.length > 0 ? ep.title : (ep.episodeNumber > 0 ? `第 ${ep.episodeNumber} 集` : '单集'))
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width(228)

                  Button(this.updatingPlayedItemId === ep.itemId ? '正在保存…' : ep.played ? '已播放 · 取消' : ep.playedKnown === false ? '状态未知 · 标记已播放' : '未播放 · 标记已播放')
                    .fontSize(11)
                    .fontColor(ep.played ? '#34C759' : mpSecondaryText(this.isDark))
                    .backgroundColor(Color.Transparent)
                    .padding(0)
                    .height(28)
                    .enabled(this.updatingPlayedItemId.length === 0)
                    .onClick(() => this.setEpisodePlayed(ep))

                  if (ep.overview.length > 0 || ep.premiereDate.length > 0) {
                    Text(ep.overview.length > 0 ? ep.overview : ep.premiereDate)
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                      .lineHeight(16.5)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width(228)
                  }
                }
                .width(228)
                .alignItems(HorizontalAlign.Start)
                .hoverEffect(HoverEffect.Highlight)
                .onClick(() => {
                  this.handleEpisodeCardTap(ep);
                })
              }, (ep: MpMediaServerEpisode) => `${ep.itemId}_${this.selectedEpisodeId === ep.itemId}_${ep.played}`)
            }
            .alignItems(VerticalAlign.Top)
            .padding({ left: 16, right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  similarSectionBuilder() {
    if (this.similarItems.length > 0) {
      Column({ space: 12 }) {
        Text('类似作品')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .width('100%')
          .padding({ left: 16, right: 16 })

        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.similarItems, (sim: MpMediaItem) => {
              Column({ space: 6 }) {
                Stack({ alignContent: Alignment.BottomEnd }) {
                  if (sim.posterUrl.length > 0) {
                    MpRemoteImage({
                      src: sim.posterUrl,
                      imgWidth: 118,
                      imgHeight: 177,
                      imgRadius: 13,
                      placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                    })
                  } else {
                    Column()
                      .width(118)
                      .height(177)
                      .borderRadius(13)
                      .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  }

                  if (sim.vote > 0) {
                    Text(sim.vote.toFixed(1))
                      .fontSize(11)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(Color.White)
                      .padding({ left: 7, right: 7, top: 2.5, bottom: 2.5 })
                      .borderRadius(8)
                      .backgroundColor('#CC10131A')
                      .margin(6)
                  }
                }
                .id(`mp_zoom_sim_${sim.id}_${sim.mediaId}`)
                .attributeModifier(new PetCardEdge())
                .shadow({ radius: 10, color: this.isDark ? '#34000000' : '#14000000', offsetY: 4 })

                Text(sim.title)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(118)

                if (sim.year.length > 0) {
                  Text(sim.year)
                    .fontSize(12)
                    .fontColor(mpMutedText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width(118)
                }
              }
              .width(118)
              .alignItems(HorizontalAlign.Start)
              .hoverEffect(HoverEffect.Highlight)
              .onClick(() => {
                HarmonyMediaZoomStore.captureById(this.getUIContext(), `mp_zoom_sim_${sim.id}_${sim.mediaId}`, 13);
                this.onOpenMedia(sim);
              })
            }, (sim: MpMediaItem) => `sim_${sim.id}_${sim.mediaId}`)
          }
          .alignItems(VerticalAlign.Top)
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  linksSectionBuilder() {
    if (this.externalLinks().length > 0) {
      Column({ space: 12 }) {
        Text('链接')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .width('100%')
          .padding({ left: 16, right: 16 })

        Scroll() {
          Row({ space: 10 }) {
            ForEach(this.externalLinks(), (lnk: ExternalLinkChipItem) => {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.link'))
                  .fontSize(14)
                  .fontColor([mpSecondaryText(this.isDark)])
                Text(lnk.label)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
              }
              .height(36)
              .padding({ left: 14, right: 16 })
              .borderRadius(18)
              .backgroundColor(this.isDark ? '#14FFFFFF' : HarmonyThemeColors.chipFill(false))
              .border({
                width: 0.8,
                color: this.isDark ? '#26FFFFFF' : HarmonyThemeColors.borderSubtle(false),
                radius: 18
              })
              .hoverEffect(HoverEffect.Highlight)
              .accessibilityText(`打开 ${lnk.label} 外部链接`)
              .onClick(() => this.openExternalUrl(lnk.url))
            }, (lnk: ExternalLinkChipItem) => lnk.id)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  streamCardHeaderBuilder(st: MpMediaServerStream) {
    Row({ space: 8 }) {
      if (st.type === 'video') {
        SymbolGlyph($r('sys.symbol.video'))
          .fontSize(17)
          .fontColor([mpPrimaryText(this.isDark)])
        Text('视频')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
      } else if (st.type === 'audio') {
        SymbolGlyph($r('sys.symbol.speaker_wave_2'))
          .fontSize(17)
          .fontColor([mpPrimaryText(this.isDark)])
        Text('音频')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
        if (st.isDefault) {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(15)
            .fontColor([mpPrimaryText(this.isDark)])
        }
      } else {
        SymbolGlyph($r('sys.symbol.AI_subtitles'))
          .fontSize(17)
          .fontColor([mpPrimaryText(this.isDark)])
        Text('字幕')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
        if (st.isDefault) {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(15)
            .fontColor([mpPrimaryText(this.isDark)])
        }
      }
    }
    .width('100%')
    .margin({ bottom: 4 })
  }

  @Builder
  mediaInfoSectionBuilder() {
    if (this.activeSource() && this.activeSource()!.streams.length > 0) {
      Column({ space: 12 }) {
        Row() {
          Text('媒体信息')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          if (this.activeSource()!.sizeBytes > 0) {
            Text(`${this.activeSource()!.container ? this.activeSource()!.container.toUpperCase() + ' · ' : ''}${formatByteSize(this.activeSource()!.sizeBytes)}`)
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.activeSource()!.streams, (st: MpMediaServerStream, sIdx: number) => {
              if (st.type === 'video' || st.type === 'audio' || st.type === 'subtitle') {
                Column({ space: 8 }) {
                  this.streamCardHeaderBuilder(st)

                  ForEach(this.buildStreamFieldRows(st), (row: StreamFieldRow) => {
                    Row({ space: 8 }) {
                      Text(row.label)
                        .fontSize(12)
                        .fontColor(mpMutedText(this.isDark))
                      Text(row.value)
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                    }
                    .width('100%')
                  }, (row: StreamFieldRow) => `${row.label}_${row.value}`)
                }
                .width(232)
                .padding(16)
                .alignItems(HorizontalAlign.Start)
                .borderRadius(16)
                .backgroundColor(this.isDark ? '#14171F' : HarmonyThemeColors.card(false, this.paletteId))
                .border({
                  width: 0.8,
                  color: this.isDark ? '#24FFFFFF' : HarmonyThemeColors.borderSubtle(false),
                  radius: 16
                })
              }
            }, (st: MpMediaServerStream, sIdx: number) => `${this.selectedSourceIdx}_${sIdx}_${st.index}_${st.type}`)
          }
          .alignItems(VerticalAlign.Top)
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
    }
  }

  /** 将低频操作收拢至顶部右上角圆形更多按钮菜单，保持操作区极简清爽。 */
  @Builder
  private detailActionMenu() {
    Menu() {
      if (this.canToggleWatched()) {
        MenuItem({ content: this.activeIsPlayed() ? '取消已观看' : '标记为已观看' })
          .onClick(() => {
            this.toggleActivePlayed().catch(() => {});
          })
      }
      if (this.canSearch && this.resourceSearchEnable) {
        MenuItem(this.searchResourceMenuRow())
          .onClick(() => {
            this.onSearchResource(this.detail ? this.detail.title : this.item.title);
          })
      }
      if (this.detail && !this.isMusicDetail(this.detail)) {
        MenuItem({ content: '查看刮削元数据详情' })
          .onClick(() => {
            if (this.detail) {
              this.onOpenMedia(this.buildSubscribeProxyItem(this.detail));
            }
          })
      }
      if (this.detail && this.detail.playUrl.length > 0) {
        MenuItem({ content: '在外部媒体服务器打开' })
          .onClick(() => {
            if (this.detail) {
              this.openExternalUrl(this.detail.playUrl);
            }
          })
      }
    }
  }

  /** 顶栏更多菜单中的「搜索资源」定制行。 */
  @Builder
  private searchResourceMenuRow() {
    if (this.canSearch && this.resourceSearchEnable) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(16)
          .fontColor([mpPrimaryText(this.isDark)])
        Text('搜索资源')
          .fontSize(15)
          .fontColor(mpPrimaryText(this.isDark))
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Refresh({ refreshing: $$this.refreshing }) {
      Scroll(this.scroller) {
        Column({ space: this.isShortLandscape() ? 14 : 20 }) {
          // 1. 顶部响应式 Hero 背景
          Stack({ alignContent: Alignment.BottomStart }) {
            Stack() {
              if ((this.detail && (this.detail.backdropUrl || this.detail.posterUrl)) || this.item.backdropUrl || this.item.posterUrl) {
                MpRemoteImage({
                  src: (this.detail ? (this.detail.backdropUrl || this.detail.posterUrl) : '') || this.item.backdropUrl || this.item.posterUrl,
                  imgWidth: '100%',
                  imgHeight: this.heroHeightVp(),
                  maxDecodePx: 1280,
                  placeholderColor: HarmonyThemeColors.card(this.isDark, this.paletteId)
                })
              } else {
                Column()
                  .width('100%')
                  .height(this.heroHeightVp())
                  .backgroundColor(HarmonyThemeColors.card(this.isDark, this.paletteId))
              }
            }
            .width('100%')
            .height(this.heroHeightVp())
            .scale({
              x: HarmonyHeroMotion.scrollUpScale(this.scrollOffsetY, this.heroHeightVp()),
              y: HarmonyHeroMotion.scrollUpScale(this.scrollOffsetY, this.heroHeightVp()),
              centerX: '50%',
              centerY: '38%'
            })

            Column()
              .width('100%')
              .height(this.heroHeightVp())
              .linearGradient({
                angle: 180,
                colors: this.isDark
                  ? [
                    ['#48000000', 0],
                    ['#12000000', 0.34],
                    [HarmonyAppearanceStore.withAlpha(HarmonyThemeColors.canvas(true, this.paletteId, this.pureBlack), 'CC'), 0.72],
                    [HarmonyThemeColors.canvas(true, this.paletteId, this.pureBlack), 1]
                  ]
                  : [
                    ['#2E000000', 0],
                    ['#08000000', 0.32],
                    [HarmonyAppearanceStore.withAlpha(HarmonyThemeColors.canvas(false, this.paletteId, this.pureBlack), 'CC'), 0.68],
                    [HarmonyThemeColors.canvas(false, this.paletteId, this.pureBlack), 1]
                  ]
              })

            Column({ space: this.isShortLandscape() ? 5 : 8 }) {
              if (this.isMusicDetail(this.detail)) {
                Stack({ alignContent: Alignment.Center }) {
                  if ((this.detail && (this.detail.posterUrl || this.detail.thumbUrl)) || this.item.posterUrl) {
                    MpRemoteImage({
                      src: (this.detail ? (this.detail.posterUrl || this.detail.thumbUrl) : '') || this.item.posterUrl,
                      imgWidth: this.isShortLandscape() ? 92 : 148,
                      imgHeight: this.isShortLandscape() ? 92 : 148,
                      imgRadius: 16,
                      placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                    })
                  } else {
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph($r('sys.symbol.music'))
                        .fontSize(this.isShortLandscape() ? 32 : 48)
                        .fontColor([mpMutedText(this.isDark)])
                    }
                    .width(this.isShortLandscape() ? 92 : 148)
                    .height(this.isShortLandscape() ? 92 : 148)
                    .borderRadius(16)
                    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  }
                }
                .margin({ bottom: 4 })
              }

              if (this.heroSeriesEyebrow().length > 0) {
                Text(this.heroSeriesEyebrow())
                  .fontSize(this.isShortLandscape() ? 12 : 13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isDark ? '#E6FFFFFF' : mpPrimaryText(false))
                  .textAlign(TextAlign.Center)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .padding({ left: 10, right: 10, top: 3, bottom: 3 })
                  .borderRadius(999)
                  .backgroundColor(this.isDark ? '#44000000' : '#14000000')
              }

              if (this.item.logoUrl.length > 0 && !this.isMusicDetail(this.detail)) {
                MpRemoteImage({
                  src: this.item.logoUrl,
                  imgWidth: this.isShortLandscape() ? 164 : 220,
                  imgHeight: this.isShortLandscape() ? 48 : 68,
                  fit: ImageFit.Contain,
                  placeholderColor: Color.Transparent
                })
                  .shadow(this.isDark ? { radius: 8, color: '#40000000', offsetY: 2 } : { radius: 10, color: '#26000000', offsetY: 2 })
              } else {
                Text(this.detail ? this.detail.title : this.item.title)
                  .fontSize(this.isShortLandscape() ? 20 : 26)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.isDark ? Color.White : mpPrimaryText(false))
                  .textAlign(TextAlign.Center)
                  .maxLines(this.isShortLandscape() ? 1 : 2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (this.detail && this.detail.officialRating.length > 0) {
                Text(this.detail.officialRating)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isDark ? '#E6FFFFFF' : mpPrimaryText(false))
                  .padding({ left: 7, right: 7, top: 1.5, bottom: 1.5 })
                  .borderRadius(4)
                  .border({
                    width: 0.8,
                    color: this.isDark ? '#55FFFFFF' : '#40000000',
                    radius: 4
                  })
              }

              if (this.heroMetadataLine().length > 0) {
                Text(this.heroMetadataLine())
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isDark ? '#E6FFFFFF' : mpPrimaryText(false))
                  .textAlign(TextAlign.Center)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (this.isMusicDetail(this.detail) && this.resolvedMusicArtist(this.detail).length > 0) {
                Text(this.resolvedMusicArtist(this.detail))
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isDark ? '#CCFFFFFF' : mpSecondaryText(false))
                  .textAlign(TextAlign.Center)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              } else if (this.heroGenresLine().length > 0) {
                Text(this.heroGenresLine())
                  .fontSize(12)
                  .fontColor(this.isDark ? '#B8FFFFFF' : mpSecondaryText(false))
                  .textAlign(TextAlign.Center)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              } else if (this.detail && this.detail.tagline.length > 0 && !this.isShortLandscape()) {
                Text(this.detail.tagline)
                  .fontSize(12)
                  .fontColor(this.isDark ? '#B8FFFFFF' : mpSecondaryText(false))
                  .textAlign(TextAlign.Center)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              if (this.multiRatings.length > 0 || (this.detail ? this.detail.rating : this.item.vote) > 0) {
                Row({ space: 8 }) {
                  if (this.multiRatings.length > 0) {
                    HarmonyMultiRatingsRow({
                      badges: this.multiRatings,
                      forceLightText: false,
                      compact: this.isShortLandscape()
                    })
                  } else if ((this.detail ? this.detail.rating : this.item.vote) > 0) {
                    Text(`★ ${(this.detail ? this.detail.rating : this.item.vote).toFixed(1)}`)
                      .fontSize(13)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.isDark ? '#FFCC6B' : '#B87800')
                  }
                }
                .justifyContent(FlexAlign.Center)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({
              left: this.isShortLandscape() ? 16 : 20,
              right: this.isShortLandscape() ? 16 : 20,
              top: this.isShortLandscape() ? 12 : 16,
              bottom: this.isShortLandscape() ? 10 : 12
            })
          }
          .clip(true)

          // 2. 第一层白色全宽播放胶囊（内嵌进度填充 + HH:MM:SS 时间码）与第二层居中极简图标动作行
          Column({ space: 10 }) {
            if (!this.isBoxSet(this.detail)) {
              Stack({ alignContent: Alignment.Start }) {
                if (this.playProgressPercent() > 0) {
                  Row()
                    .width(`${this.playProgressPercent()}%`)
                    .height('100%')
                    .backgroundColor(this.isDark ? '#1C000000' : '#13000000')
                }

                Row({ space: 7 }) {
                  SymbolGlyph($r('sys.symbol.play_fill'))
                    .fontSize(17)
                    .fontColor(['#18181F'])
                  Text(this.primaryPlayTitle())
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#18181F')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.primaryPlayTimecode().length > 0) {
                    Text(this.primaryPlayTimecode())
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#C218181F')
                      .maxLines(1)
                  }
                }
                .width('100%')
                .height('100%')
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .padding({ left: 18, right: 18 })
              }
              .width('100%')
              .constraintSize({ maxWidth: 460 })
              .height(this.isShortLandscape() ? 44 : 50)
              .borderRadius(this.isShortLandscape() ? 22 : 25)
              .clip(true)
              .backgroundColor('#FFFFFF')
              .border({
                width: 0.6,
                color: this.isDark ? '#2EFFFFFF' : '#12000000',
                radius: this.isShortLandscape() ? 22 : 25
              })
              .shadow({
                radius: 14,
                color: this.isDark ? '#24000000' : '#14000000',
                offsetY: 4
              })
              .enabled(!this.isMusicAlbum(this.detail) || this.episodes.length > 0)
              .opacity((!this.isMusicAlbum(this.detail) || this.episodes.length > 0) ? 1 : 0.5)
              .accessibilityText(this.primaryPlayButtonLabel())
              .hoverEffect(HoverEffect.Scale)
              .onClick(() => { this.playTargetItem(); })
            }

            // 第二层：居中极简无边框图标行（从头播放 / 已观看 / 收藏 / 订阅 / 搜索资源）
            Row({ space: this.secondaryActionSpacing() }) {
              if (this.canRestartFromBeginning()) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.arrow_counterclockwise'))
                    .fontSize(21)
                    .fontColor([mpSecondaryText(this.isDark)])
                }
                .width(44)
                .height(44)
                .backgroundColor(Color.Transparent)
                .accessibilityText('从头播放')
                .onClick(() => { this.restartFromBeginning(); })
              }

              if (this.canToggleWatched()) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph(this.activeIsPlayed() ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.checkmark_circle'))
                    .fontSize(21)
                    .fontColor([this.activeIsPlayed() ? '#34C759' : mpSecondaryText(this.isDark)])
                }
                .width(44)
                .height(44)
                .backgroundColor(Color.Transparent)
                .enabled(!this.togglingPlayed && this.updatingPlayedItemId.length === 0)
                .accessibilityText(this.activeIsPlayed() ? '取消已观看' : '标记为已观看')
                .onClick(() => { this.toggleActivePlayed().catch(() => {}); })
              }

              if (this.detail !== null && this.targetServer().length > 0) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph(this.isFavorited ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart'))
                    .fontSize(21)
                    .fontColor([this.isFavorited ? '#FF3B30' : mpSecondaryText(this.isDark)])
                }
                .width(44)
                .height(44)
                .backgroundColor(Color.Transparent)
                .enabled(!this.mutatingFavorite)
                .accessibilityText(this.isFavorited ? '取消收藏' : '收藏')
                .onClick(() => { this.toggleFavorite(); })
              }

              if (!this.isMusicDetail(this.detail) && this.canSubscribe) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph(this.isPrimarySubscribed() ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'))
                    .fontSize(21)
                    .fontColor([this.isPrimarySubscribed() ? '#34C759' : mpSecondaryText(this.isDark)])
                }
                .width(44)
                .height(44)
                .backgroundColor(Color.Transparent)
                .enabled(!this.mutatingSubscribe)
                .accessibilityText(this.isPrimarySubscribed() ? '已订阅，点击取消订阅' : (this.resourceSearchEnable && this.libraryComplete === true ? '洗版' : '添加订阅'))
                .onClick(() => { this.handleToggleSubscribe(); })
              }

              if (this.canSearch && this.resourceSearchEnable) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.magnifyingglass'))
                    .fontSize(21)
                    .fontColor([mpSecondaryText(this.isDark)])
                }
                .width(44)
                .height(44)
                .backgroundColor(Color.Transparent)
                .accessibilityText('搜索资源')
                .onClick(() => this.onSearchResource(this.detail ? this.detail.title : this.item.title))
              }
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)

            if (this.selectedParts().length > 1) {
              Column({ space: 8 }) {
                Text(`选段 · ${this.partDetail?.partCount || this.selectedParts().length} 段`)
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                ForEach(this.selectedParts(), (part: MpMediaServerPart, index: number) => {
                  Button() {
                    Row({ space: 8 }) {
                      Text(`第 ${index + 1} 段 · ${part.name}`)
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if ((part.durationMs ?? 0) > 0) { Text(formatMediaDurationMs(part.durationMs ?? 0)).fontSize(12) }
                    }
                  }
                  .width('100%').backgroundColor(Color.Transparent).fontColor(this.accentHex)
                  .onClick(() => { this.playTargetItem(this.prePlayState.activeOwnerItemId() || undefined, undefined, undefined, part.itemId); })
                }, (part: MpMediaServerPart) => part.itemId)
              }.width('100%').alignItems(HorizontalAlign.Start)
            }

            if (this.activeMediaSources().length > 1) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.activeMediaSources(), (src: MpMediaServerSource, idx: number) => {
                    NativeAdaptivePill({
                      title: `${src.name || ('版本 ' + (idx + 1))}${src.sizeBytes > 0 ? ' · ' + formatByteSize(src.sizeBytes) : ''}`,
                      selected: this.selectedSourceIdx === idx,
                      onTap: () => {
                        this.prePlayState.selectSource(src.id, PlaybackPreferencesStore.getPreferZhSub());
                        this.syncPrePlayUiState();
                      }
                    })
                  }, (src: MpMediaServerSource, idx: number) => `${src.id}_${idx}_${this.selectedSourceIdx === idx}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            if (this.activeSource() && this.activeSource()!.audioTracks.length > 1) {
              Scroll() {
                Row({ space: 8 }) {
                  Text('音轨')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpSecondaryText(this.isDark))
                  ForEach(this.activeSource()!.audioTracks, (aud: MpMediaTrackOption, aIdx: number) => {
                    NativeAdaptivePill({
                      title: aud.label,
                      selected: this.selectedAudioOrd === aIdx,
                      onTap: () => {
                        this.prePlayState.selectAudio(aIdx, PlaybackPreferencesStore.getPreferZhSub());
                        this.syncPrePlayUiState();
                      }
                    })
                  }, (aud: MpMediaTrackOption, aIdx: number) => `aud_opt_${aIdx}_${aud.index}_${this.selectedAudioOrd === aIdx}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            if (this.activeSource() && this.activeSource()!.subtitleTracks.length > 0) {
              Scroll() {
                Row({ space: 8 }) {
                  Text('字幕')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpSecondaryText(this.isDark))
                  NativeAdaptivePill({
                    title: '关闭字幕',
                    selected: this.selectedSubKey === 'off',
                    onTap: () => {
                      this.prePlayState.selectSubKey('off', PlaybackPreferencesStore.getPreferZhSub());
                      this.syncPrePlayUiState();
                    }
                  })
                  ForEach(this.activeSource()!.subtitleTracks, (sub: MpMediaTrackOption, sIdx: number) => {
                    NativeAdaptivePill({
                      title: sub.label,
                      selected: this.selectedSubKey === `sub_${sub.ordinal}`,
                      onTap: () => {
                        this.prePlayState.selectSubKey(`sub_${sub.ordinal}`, PlaybackPreferencesStore.getPreferZhSub());
                        this.syncPrePlayUiState();
                      }
                    })
                  }, (sub: MpMediaTrackOption, sIdx: number) => `sub_opt_${sIdx}_${sub.index}_${this.selectedSubKey}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
              .scrollBar(BarState.Off)
              .width('100%')
            }
          }
          .width('100%')
          .constraintSize({ maxWidth: HarmonyAdaptiveLayout.DETAIL_BODY_MAX_WIDTH_VP })
          .padding({ left: 16, right: 16 })
          .alignItems(HorizontalAlign.Center)

          if (this.statusMsg.length > 0) {
            Text(this.statusMsg)
              .fontSize(12)
              .fontColor(this.statusIsError ? '#E84855' : '#34C759')
              .padding({ left: 16, right: 16 })
              .width('100%')
          }

          if (this.loading && !this.detail) {
            HarmonyMediaDetailBodySkeleton({
              showSeasons: this.isSeriesOrSeason(null),
              showSimilar: true,
              showLinks: true,
              showStreamCards: true
            })
          } else {
            // 3. 剧情简介（与影视详情页保持裸排样式，类型已收拢至 Hero 居中纯文字行）
            if ((this.detail && this.detail.overview.length > 0) || this.item.overview.length > 0) {
              Column({ space: 8 }) {
                Row() {
                  Text('剧情简介')
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpPrimaryText(this.isDark))
                    .layoutWeight(1)
                  if (((this.detail ? this.detail.overview : this.item.overview) || '').length > 68) {
                    Text(this.overviewExpanded ? '收起' : '展开全部')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.accentHex)
                      .onClick(() => { this.overviewExpanded = !this.overviewExpanded; })
                  }
                }
                .width('100%')

                Text(this.detail ? this.detail.overview : this.item.overview)
                  .fontSize(14)
                  .fontColor(mpSecondaryText(this.isDark))
                  .lineHeight(22)
                  .maxLines(this.overviewExpanded ? 99 : 4)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .onClick(() => {
                    if (((this.detail ? this.detail.overview : this.item.overview) || '').length > 68) {
                      this.overviewExpanded = !this.overviewExpanded;
                    }
                  })
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding({ left: 18, right: 18, top: 2, bottom: 2 })
            }

            // 4. 合集子影片 / 剧集列表（16:9 横版剧照横滑）或音乐专辑曲目单
            if (this.isBoxSet(this.detail)) {
              Column({ space: 12 }) {
                Text(this.loadingCollection ? '合集影片' : `合集影片 (${this.collectionItems.length})`)
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(mpPrimaryText(this.isDark))
                  .width('100%')
                  .padding({ left: 16, right: 16 })

                if (this.loadingCollection) {
                  Row() {
                    LoadingProgress().width(26).height(26).color(this.accentHex)
                  }
                  .width('100%')
                  .justifyContent(FlexAlign.Center)
                  .padding({ top: 12, bottom: 12 })
                } else if (this.collectionItems.length === 0) {
                  Text('暂无合集子影片')
                    .fontSize(13)
                    .fontColor(mpSecondaryText(this.isDark))
                    .padding({ left: 16, right: 16 })
                } else {
                  Grid() {
                    ForEach(this.collectionItems, (child: MpMediaItem) => {
                      GridItem() {
                        Column({ space: 5 }) {
                          Stack({ alignContent: Alignment.BottomEnd }) {
                            if (child.posterUrl.length > 0) {
                              MpRemoteImage({
                                src: child.posterUrl,
                                imgWidth: '100%',
                                imgAspectRatio: 0.67,
                                imgRadius: 12,
                                placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                              })
                            } else {
                              Stack({ alignContent: Alignment.Center }) {
                                SymbolGlyph($r('sys.symbol.film'))
                                  .fontSize(26)
                                  .fontColor([mpSecondaryText(this.isDark)])
                              }
                              .width('100%')
                              .aspectRatio(0.67)
                              .borderRadius(12)
                              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                            }
                            if (child.vote > 0) {
                              Text(`★ ${child.vote.toFixed(1)}`)
                                .fontSize(10)
                                .fontWeight(FontWeight.Bold)
                                .fontColor('#FFCC6B')
                                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                                .borderRadius(7)
                                .backgroundColor('#B010141E')
                                .margin(5)
                            }
                          }
                          .width('100%')
                          .borderRadius(12)
                          .clip(true)

                          Text(child.title)
                            .fontSize(12)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(mpPrimaryText(this.isDark))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .width('100%')
                          if (child.year.length > 0) {
                            Text(child.year)
                              .fontSize(10)
                              .fontColor(mpSecondaryText(this.isDark))
                              .maxLines(1)
                              .width('100%')
                          }
                        }
                        .alignItems(HorizontalAlign.Start)
                        .onClick(() => {
                          const targetChild: MpMediaItem = {
                            id: child.id,
                            mediaId: child.mediaId,
                            tmdbId: child.tmdbId,
                            doubanId: child.doubanId,
                            title: child.title,
                            enTitle: child.enTitle,
                            year: child.year,
                            type: child.type,
                            overview: child.overview,
                            vote: child.vote,
                            posterUrl: child.posterUrl,
                            backdropUrl: child.backdropUrl,
                            logoUrl: child.logoUrl,
                            source: 'mediaserver',
                            inLibrary: true,
                            serverItemType: child.serverItemType,
                            played: child.played,
                            unplayedCount: child.unplayedCount,
                            subtitle: child.subtitle,
                            percent: child.percent,
                            serverName: child.serverName || this.targetServer(),
                            playUrl: child.playUrl,
                            serverItemId: child.serverItemId || child.id,
                            imdbId: child.imdbId,
                            tvdbId: child.tvdbId
                          };
                          this.onOpenMedia(targetChild);
                        })
                      }
                    }, (child: MpMediaItem) => `box_${child.serverItemId || child.id}`)
                  }
                  .columnsTemplate(HarmonyAdaptiveLayout.posterGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
                  .columnsGap(10)
                  .rowsGap(14)
                  .padding({ left: 16, right: 16 })
                  .width('100%')
                }
              }
              .width('100%')
            }

            this.musicAlbumTracksSectionBuilder()
            this.episodesHorizontalSectionBuilder()

            // 5. 演职员表
            if (this.detail && this.detail.people.length > 0) {
              Column({ space: 10 }) {
                Text('演职员')
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(mpPrimaryText(this.isDark))
                  .width('100%')
                  .padding({ left: 16, right: 16 })

                Scroll() {
                  Row({ space: 14 }) {
                    ForEach(this.detail.people, (p: MpMediaServerPerson) => {
                      Column({ space: 5 }) {
                        if (p.imageUrl.length > 0) {
                          MpRemoteImage({
                            src: p.imageUrl,
                            imgWidth: 66,
                            imgHeight: 66,
                            imgRadius: 33,
                            placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                          })
                        } else {
                          Text((p.name || '演').substring(0, 1))
                            .width(66)
                            .height(66)
                            .borderRadius(33)
                            .textAlign(TextAlign.Center)
                            .fontColor(mpOnAccentText(this.accentHex))
                            .backgroundColor(this.accentHex)
                        }
                        Text(p.name)
                          .fontSize(12)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(mpPrimaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width(74)
                          .textAlign(TextAlign.Center)
                        if (p.role.length > 0) {
                          Text(p.role)
                            .fontSize(10)
                            .fontColor(mpSecondaryText(this.isDark))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .width(74)
                            .textAlign(TextAlign.Center)
                        }
                      }
                      .alignItems(HorizontalAlign.Center)
                      .hoverEffect(HoverEffect.Highlight)
                      .accessibilityText(`查看演职员 ${p.name}`)
                      .onClick(() => {
                        this.handleOpenCastPerson(p).catch(() => {});
                      })
                    }, (p: MpMediaServerPerson) => `${p.id}_${p.name}`)
                  }
                  .padding({ left: 16, right: 16 })
                }
                .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
                .scrollBar(BarState.Off)
                .width('100%')
              }
            }

            // 6. 类似作品（对齐图2）
            this.similarSectionBuilder()

            // 7. 外部链接（对齐图2）
            this.linksSectionBuilder()

            // 8. 媒体信息（对齐图2：视频 / 音频 / 字幕轨道纵向参数卡片）
            this.mediaInfoSectionBuilder()
          }
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ bottom: Math.max(52, this.safeBottomVp + 32) })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .onDidScroll(() => {
        const off = this.scroller.currentOffset();
        this.scrollOffsetY = off ? off.yOffset : 0;
        HarmonyMediaZoomStore.setDetailAtTop(this.scrollOffsetY <= 1);
      })
      .width('100%')
      .height('100%')
      }
      .onRefreshing(() => {
        this.loadAll().finally(() => { this.refreshing = false; });
      })
      .width('100%')
      .height('100%')

      NativeTopStatusBarBlur({ visibilityProgress: Math.min(1, Math.max(0, this.scrollOffsetY / 150)) })

      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.chevron_backward')).fontSize(this.isShortLandscape() ? 18 : 20).fontColor([Color.White])
      }
      .width(this.isShortLandscape() ? 36 : 40)
      .height(this.isShortLandscape() ? 36 : 40)
      .backgroundColor(Color.Transparent)
      .attributeModifier(new HarmonySurfaceModifier(
        true,
        'pill',
        this.isShortLandscape() ? 18 : 20,
        this.accentHex,
        true,
        this.dynamicLight
      ))
      .accessibilityText('返回上一级')
      .position({ left: 16, top: Math.max(10, this.safeTopVp + 4) })
      .onClick(() => this.onBack())

      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.dot_grid_1x2')).fontSize(this.isShortLandscape() ? 18 : 20).fontColor([Color.White])
      }
      .width(this.isShortLandscape() ? 36 : 40)
      .height(this.isShortLandscape() ? 36 : 40)
      .backgroundColor(Color.Transparent)
      .attributeModifier(new HarmonySurfaceModifier(
        true,
        'pill',
        this.isShortLandscape() ? 18 : 20,
        this.accentHex,
        true,
        this.dynamicLight
      ))
      .accessibilityText('更多选项')
      .position({ right: 16, top: Math.max(10, this.safeTopVp + 4) })
      .bindMenu(this.detailActionMenu())

      Row().width(0).height(0).bindSheet($$this.showVersionPickerSheet, this.versionPickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showSubscribeOptions, this.subscribeOptionsBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
      detents: [SheetSize.LARGE],
      preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
      blurStyle: BlurStyle.COMPONENT_REGULAR,
      dragBar: true,
      showClose: false,
      backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
    }))
  }
}
