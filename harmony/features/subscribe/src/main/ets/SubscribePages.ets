import {
  RustCoreBridge,
  MoviePilotRepository,
  MpMediaItem,
  MpSubscribeItem,
  MpSubscribeShareItem,
  MpCalendarEpisodeItem,
  MpRemoteImage
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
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
  @State private loadingSquare: boolean = false;
  @State private loadingCalendar: boolean = false;
  @State private items: MpSubscribeItem[] = [];
  @State private nextScheduleById: Map<string, string> = new Map<string, string>();
  @State private scheduleLoadedIds: number[] = [];
  @State private calendarItems: MpCalendarEpisodeItem[] = [];
  @State private popularMovies: MpMediaItem[] = [];
  @State private popularTvs: MpMediaItem[] = [];
  @State private shares: MpSubscribeShareItem[] = [];
  @State private forkingShareId: number = -1;
  @State private feedbackMsg: string = '';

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

  aboutToAppear(): void {
    if (this.initialMode === 'square') {
      this.mainTabIndex = 1;
      this.loadSquareIfNeeded();
      return;
    }
    if (this.initialMode === 'calendar') {
      this.loadCalendar();
      this.loadSubscriptions();
      return;
    }
    if (this.initialMode === 'history') {
      if (this.initialHistoryType === '电视剧') {
        this.historyTypeIndex = 1;
      } else if (this.initialHistoryType === '音乐') {
        this.historyTypeIndex = 2;
      } else {
        this.historyTypeIndex = 0;
      }
      this.reloadHistoryFirstPage();
      return;
    }
    this.loadSubscriptions();
  }

  private onSubscriptionsRefreshRevChanged(): void {
    if (this.initialMode === 'mine') {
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

  /** 刷新当前订阅列表并清空与旧订阅对应的排期缓存。 */
  private async loadSubscriptions(): Promise<void> {
    this.loading = true;
    this.nextScheduleById = new Map<string, string>();
    this.scheduleLoadedIds = [];
    try {
      this.items = await MoviePilotRepository.shared().fetchSubscriptions();
    } catch {
      this.items = [];
    }
    this.loading = false;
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

  private async loadSquareIfNeeded(): Promise<void> {
    if (this.squareModeIndex === 0 && this.popularMovies.length > 0) { return; }
    if (this.squareModeIndex === 1 && this.popularTvs.length > 0) { return; }
    if (this.squareModeIndex === 2 && this.shares.length > 0) { return; }
    this.loadingSquare = true;
    const repo = MoviePilotRepository.shared();
    try {
      if (this.squareModeIndex === 0) {
        this.popularMovies = await repo.fetchSubscribePopular('电影');
      } else if (this.squareModeIndex === 1) {
        this.popularTvs = await repo.fetchSubscribePopular('电视剧');
      } else {
        this.shares = await repo.fetchSubscribeShares();
      }
    } catch {
      // keep existing state
    }
    this.loadingSquare = false;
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

  /** 读取电影上映日期或剧集当前季的下一集上线日期并缓存结果。 */
  private async loadNextSchedule(sub: MpSubscribeItem): Promise<void> {
    if (sub.type === '音乐' || this.scheduleLoadedIds.includes(sub.id)) { return; }
    this.scheduleLoadedIds = [...this.scheduleLoadedIds, sub.id];
    const repository = MoviePilotRepository.shared();
    try {
      const detail = await repository.fetchMediaDetailBundle(this.buildSubMediaDetailItem(sub));
      if (!detail) { return; }
      let schedule = '';
      if (sub.type === '电影') {
        schedule = detail.item.releaseDate?.substring(0, 10) ?? '';
      } else {
        const seasonNumber = sub.season > 0 ? sub.season : 1;
        const episodes = await repository.fetchSeasonEpisodesSmart(detail.item, seasonNumber);
        const now = new Date();
        const today = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
        const nextDates = episodes
          .map((episode) => episode.airDate.substring(0, 10))
          .filter((date) => /^\d{4}-\d{2}-\d{2}$/.test(date) && date >= today)
          .sort();
        schedule = nextDates.length > 0 ? nextDates[0] : '';
      }
      if (/^\d{4}-\d{2}-\d{2}$/.test(schedule)) {
        const next = new Map<string, string>(this.nextScheduleById);
        next.set(String(sub.id), schedule);
        this.nextScheduleById = next;
      }
    } catch {
      // 日期不可用时保留订阅卡片其他信息。
    }
  }

  /** 优先复用订阅的完整来源身份，避免把豆瓣或 Bangumi 订阅误认为 TMDB。 */
  private openCalendarMediaDetail(ep: MpCalendarEpisodeItem): void {
    const subscription = this.items.find((item: MpSubscribeItem) => item.id === ep.subscribeId);
    if (subscription) {
      this.openSubMediaDetail(subscription);
      return;
    }
    const item: MpMediaItem = {
      id: ep.tmdbId || ep.id,
      mediaId: ep.tmdbId ? `tmdb:${ep.tmdbId}` : '',
      tmdbId: ep.tmdbId,
      doubanId: '',
      title: ep.title,
      enTitle: '',
      year: ep.airDate.length >= 4 ? ep.airDate.substring(0, 4) : '',
      type: '电视剧',
      overview: ep.overview,
      vote: 0,
      posterUrl: ep.posterUrl,
      backdropUrl: '',
      logoUrl: '',
      source: 'themoviedb',
      inLibrary: false,
      subtitle: '',
      percent: 0,
      serverName: '',
      playUrl: ''
    };
    this.onOpenMedia(item);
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
    this.feedbackMsg = ok ? `已复用订阅「${sh.shareTitle || sh.name}」` : '复用订阅失败，请稍后重试';
    if (ok) {
      const nextRev = (AppStorage.get<number>('mp_subscriptions_refresh_rev') ?? 0) + 1;
      AppStorage.setOrCreate('mp_subscriptions_refresh_rev', nextRev);
      await this.loadSubscriptions();
      this.shares = await MoviePilotRepository.shared().fetchSubscribeShares();
    }
  }

  private countByType(t: string): number {
    if (t === '全部') { return this.items.length; }
    return this.items.filter((i: MpSubscribeItem) => i.type === t).length;
  }

  private calendarFallbackTvItems(): MpSubscribeItem[] {
    return this.items.filter((i: MpSubscribeItem) => i.type === '电视剧');
  }

  private filteredItems(): MpSubscribeItem[] {
    if (this.initialMode === 'calendar') {
      return this.calendarFallbackTvItems();
    }
    if (this.filter === '全部') { return this.items; }
    return this.items.filter((i: MpSubscribeItem) => i.type === this.filter);
  }

  private episodeTag(ep: MpCalendarEpisodeItem): string {
    const s = ep.seasonNumber > 0 ? `S${String(ep.seasonNumber).padStart(2, '0')}` : 'S01';
    const e = ep.episodeNumber > 0 ? `E${String(ep.episodeNumber).padStart(2, '0')}` : '';
    return `${s}${e}`;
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
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  forkConfirmSheetBuilder() {
    Scroll() {
      Column({ space: 16 }) {
        Text('复用订阅')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .width('100%')
        Text(`将「${this.pendingForkShare ? (this.pendingForkShare.shareTitle || this.pendingForkShare.name) : ''}」的过滤规则添加到我的订阅列表吗？`)
          .fontSize(14)
          .fontColor(mpSecondaryText(this.isDark))
          .width('100%')
        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1).height(46).borderRadius(23)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .fontColor(mpPrimaryText(this.isDark))
            .onClick(() => { this.showForkConfirm = false; })
          Button('确认复用')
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
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  popularGrid(list: MpMediaItem[]) {
    Grid() {
      ForEach(list, (it: MpMediaItem) => {
        GridItem() {
          Column({ space: 6 }) {
            Stack({ alignContent: Alignment.TopEnd }) {
              if (it.posterUrl.length > 0) {
                MpRemoteImage({
                  src: it.posterUrl,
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
              if (it.vote > 0) {
                Text(it.vote.toFixed(1))
                  .fontSize(10.5)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Color.White)
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(8)
                  .backgroundColor('#B810141E')
                  .margin(5)
              }
            }
            Text(it.title)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            if (it.year.length > 0) {
              Text(it.year).fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start)
          .onClick(() => this.onOpenMedia(it))
        }
      }, (it: MpMediaItem) => it.id)
    }
    .columnsTemplate(this.posterColumnsTemplate())
    .columnsGap(10)
    .rowsGap(14)
    .padding({ left: 16, right: 16, top: 6, bottom: this.showBack ? 40 : 128 })
    .layoutWeight(1)
  }

  @Builder
  calendarListBuilder() {
    if (this.loadingCalendar || (this.loading && this.calendarItems.length === 0 && this.items.length === 0)) {
      HarmonyPosterRowCardGridSkeleton({
        variant: 'calendar',
        fillViewport: true,
        bottomPadding: this.showBack ? 44 : 128
      })
    } else if (this.calendarItems.length > 0) {
      Grid() {
        ForEach(this.calendarItems, (ep: MpCalendarEpisodeItem) => {
          GridItem() {
            Column() {
              CinematicPanel({ panelPadding: 13, cornerRadius: 18, interactive: true }) {
                Row({ space: 12 }) {
                  if (ep.posterUrl.length > 0) {
                    MpRemoteImage({
                      src: ep.posterUrl,
                      imgWidth: 64,
                      imgHeight: 94,
                      imgRadius: 10,
                      placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                    })
                  } else {
                    Column()
                      .width(64)
                      .height(94)
                      .borderRadius(10)
                      .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  }

                  Column({ space: 6 }) {
                    Row({ space: 8 }) {
                      NativeAdaptiveBadge({
                        text: ep.airDate.length > 0 ? ep.airDate : '近期播出',
                        tintHex: this.accentHex,
                        filled: true
                      })
                      NativeAdaptiveBadge({
                        text: this.episodeTag(ep),
                        tintHex: '#34C759'
                      })
                    }.width('100%')

                    Text(ep.title)
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')

                    if (ep.episodeTitle.length > 0) {
                      Text(ep.episodeTitle)
                        .fontSize(12.5)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(mpPrimaryText(this.isDark))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }

                    if (ep.overview.length > 0) {
                      Text(ep.overview)
                        .fontSize(11.5)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
              }
            }
            .width('100%')
            .onClick(() => this.openCalendarMediaDetail(ep))
          }
        }, (ep: MpCalendarEpisodeItem) => ep.id)
      }
      .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
      .columnsGap(12)
      .rowsGap(12)
      .padding({ left: 16, right: 16, top: 4, bottom: this.showBack ? 44 : 128 })
      .scrollBar(BarState.Off)
      .layoutWeight(1)
    } else if (this.calendarFallbackTvItems().length > 0) {
      // 若服务端暂未生成剧集排期，回退展示在追剧集进度列表
      Scroll() {
        Column({ space: 12 }) {
          Text('暂无未来单集排期，以下为当前订阅剧集：')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')
          Grid() {
            ForEach(this.calendarFallbackTvItems(), (sub: MpSubscribeItem) => {
              GridItem() {
                Column() {
                  CinematicPanel({ panelPadding: 13, cornerRadius: 18, interactive: true }) {
                    Row({ space: 12 }) {
                      if (sub.posterUrl.length > 0) {
                        MpRemoteImage({
                          src: sub.posterUrl,
                          imgWidth: 58,
                          imgHeight: 86,
                          imgRadius: 10,
                          placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                        })
                      }
                      Column({ space: 5 }) {
                        Text(`${sub.name}${sub.season > 0 ? ' S' + String(sub.season).padStart(2, '0') : ''}`)
                          .fontSize(14.5).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).maxLines(1).width('100%')
                        if (sub.totalEpisode > 0) {
                          Text(`已更新 ${RustCoreBridge.computeSubscribeProgress(sub.totalEpisode, sub.lackEpisode).label}`)
                            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                        }
                      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                    }.width('100%')
                  }
                }
                .width('100%')
                .onClick(() => this.openSubMediaDetail(sub))
              }
            }, (sub: MpSubscribeItem) => `cal_fallback_${sub.id}`)
          }
          .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
          .columnsGap(12)
          .rowsGap(12)
          .width('100%')
        }
        .padding({ left: 16, right: 16, top: 4, bottom: this.showBack ? 44 : 128 })
      }
      .scrollBar(BarState.Off)
      .layoutWeight(1)
    } else {
      Column({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.calendar')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
        Text('暂无近期追剧日历排期').fontSize(14).fontColor(mpSecondaryText(this.isDark))
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    }
  }

  @Builder
  subscribeHistoryBuilder() {
    Column({ space: 10 }) {
      Column() {
        HarmonySegmentedSwitch({
          options: ['电影', '电视剧', '音乐'],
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
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.historyItems.length === 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.clock')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
          Text('没有已完成的订阅').fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
          Text('完成的订阅会显示在这里').fontSize(12.5).fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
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
                        if (sub.type === '电视剧' && sub.season > 0) {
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
        .layoutWeight(1)
        .onReachEnd(() => {
          this.loadMoreHistoryIfNeeded();
        })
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

  build() {
    Column({ space: 10 }) {
      if (this.showBack) {
        NativeBackHeader({
          title: this.initialMode === 'calendar'
            ? ((this.loadingCalendar || (this.loading && this.calendarItems.length === 0))
              ? '追剧日历'
              : `追剧日历 (${this.calendarItems.length > 0 ? this.calendarItems.length : this.calendarFallbackTvItems().length})`)
            : (this.initialMode === 'square'
              ? '订阅广场'
              : (this.initialMode === 'history'
                ? '订阅历史'
                : (this.loading && this.items.length === 0 ? this.initialTitle : `${this.initialTitle} (${this.items.length})`))),
          trailingSymbol: (this.initialMode === 'calendar' || this.initialMode === 'history') ? 'sys.symbol.arrow_clockwise' : '',
          trailingAccessibility: this.initialMode === 'calendar'
            ? '刷新日历'
            : (this.initialMode === 'history' ? '刷新订阅历史' : ''),
          onBack: () => this.onBack(),
          onTrailingClick: () => {
            if (this.initialMode === 'calendar') {
              this.loadCalendar();
            } else if (this.initialMode === 'history') {
              this.reloadHistoryFirstPage();
            }
          }
        })
      } else {
        HarmonyPageHeader({
          title: '订阅',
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
              ForEach(['全部', '电影', '电视剧', '音乐'], (tab: string) => {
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
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.bookmark')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              Text('暂无匹配的订阅条目').fontSize(14).fontColor(mpSecondaryText(this.isDark))
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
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

                        if (this.nextScheduleById.has(String(sub.id))) {
                          Text(`${sub.type === '电影' ? '上映日期' : '下一集上线'} · ${this.nextScheduleById.get(String(sub.id)) ?? ''}`)
                            .fontSize(11.5)
                            .fontColor(mpSecondaryText(this.isDark))
                            .width('100%')
                        }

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
                  .onAppear(() => { this.loadNextSchedule(sub); })
                  .bindContextMenu(this.subscribeCardMenuBuilder(sub), ResponseType.LongPress)
                }
              }, (sub: MpSubscribeItem) => `${sub.id}_${sub.state}_${sub.lackEpisode}`)
            }
            .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
            .columnsGap(12)
            .rowsGap(12)
            .padding({ left: 16, right: 16, top: 4, bottom: this.showBack ? 40 : 128 })
            .scrollBar(BarState.Off)
            .layoutWeight(1)
          }
        } else if (this.mainTabIndex === 1) {
          Column() {
            HarmonySegmentedSwitch({
              options: ['热门电影', '热门剧集', '社区分享'],
              selectedIndex: this.squareModeIndex,
              onSelect: (idx: number) => {
                this.squareModeIndex = idx;
                this.loadSquareIfNeeded();
              }
            })
          }
          .padding({ left: 16, right: 16, top: 2 })

          if (this.loadingSquare) {
            if (this.squareModeIndex === 2) {
              HarmonyPosterRowCardGridSkeleton({
                variant: 'share',
                fillViewport: true,
                bottomPadding: this.showBack ? 40 : 128
              })
            } else {
              HarmonyPosterGridSkeleton({
                fillViewport: true,
                bottomPadding: this.showBack ? 40 : 128
              })
            }
          } else if (this.squareModeIndex === 0) {
            this.popularGrid(this.popularMovies)
          } else if (this.squareModeIndex === 1) {
            this.popularGrid(this.popularTvs)
          } else if (this.shares.length === 0) {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.flame')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              Text('暂无社区分享订阅').fontSize(14).fontColor(mpSecondaryText(this.isDark))
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            Grid() {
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
                              .accessibilityText(`复用 ${sh.count} 次`)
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
                            Text(`分享者：${sh.shareUser} · ${sh.type}${sh.year ? ' · ' + sh.year : ''}`)
                              .fontSize(11)
                              .fontColor(mpSecondaryText(this.isDark))
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .layoutWeight(1)

                            Row({ space: 4 }) {
                              SymbolGlyph($r('sys.symbol.plus'))
                                .fontSize(12)
                                .fontColor([Color.White])
                              Text(this.forkingShareId === sh.id ? '复用中…' : '复用订阅')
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
                  .onClick(() => {
                    if (this.forkingShareId === -1) {
                      this.pendingForkShare = sh;
                      this.showForkConfirm = true;
                    }
                  })
                }
              }, (sh: MpSubscribeShareItem) => `${sh.id}_${sh.count}`)
            }
            .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
            .columnsGap(12)
            .rowsGap(10)
            .padding({ left: 16, right: 16, top: 6, bottom: this.showBack ? 40 : 128 })
            .scrollBar(BarState.Off)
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
