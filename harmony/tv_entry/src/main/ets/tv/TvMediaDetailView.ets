import {
  MoviePilotRepository,
  MpMediaItem,
  MpMediaServerDetail,
  MpMediaServerEpisode,
  MpMediaServerPerson,
  MpMediaServerSource,
  MpRemoteImage
} from '@moviepilot/core_rust_bridge';
import { HarmonyAppearanceStore, harmonyText } from '@moviepilot/design_system';
import { HarmonyQueueItem, formatMediaDurationMs, markSeasonTail } from '@moviepilot/media_player';
import {
  TvColors,
  TvCircleIconButton,
  TvLandscapeCard,
  TvMetaChip,
  TvPillButton,
  TvPlayPillButton,
  TvPosterCard,
  isRemoteConfirmKey
} from './TvComponents';

/**
 * 鸿蒙智慧屏媒体详情页（严格对标 Apple TV 14-detail & 15-detail-season 三层结构）：
 * - 第一层：零模糊全出血高清背景 + 顶栏莹白返回与服务器徽章 + 极简点分元数据 + 36vp 影院标题 + 分季/曲目列表/演职员/你可能喜欢
 * - 第二层：单季详情页（面包屑 + 3 列 16:9 无边框完整分集网格）
 * - 第三层：拉起手机、平板和智慧屏共用的全屏音视频播放器
 */
@Component
export struct TvMediaDetailView {
  @Prop itemId: string = '';
  @Prop server: string = '';
  @Prop autoOpenFirstSeason: boolean = false;
  fallbackMedia: MpMediaItem | null = null;
  onBackdropChanged: (url: string) => void = () => {};
  onBack: () => void = () => {};
  onOpenServerItem: (itemId: string, server: string, title: string, poster: string) => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onPlayServerItem: (
    itemId: string,
    server: string,
    title: string,
    poster: string,
    queue?: HarmonyQueueItem[],
    queueIndex?: number,
    forceRestartFromZero?: boolean
  ) => void = () => {};
  onPlayAudioQueue: (queue: HarmonyQueueItem[], startIndex: number) => void = () => {};
  onSearchPerson: (personName: string) => void = () => {};
  onFavoriteChanged: (favorite: boolean) => void = () => {};

  @State private detail: MpMediaServerDetail | null = null;
  @State private seasons: MpMediaServerEpisode[] = [];
  @State private albumTracks: MpMediaServerEpisode[] = [];
  @State private boxsetItems: MpMediaItem[] = [];
  @State private similarItems: MpMediaItem[] = [];
  @Link selectedSeason: MpMediaServerEpisode | null;
  @State private focusedPerson: string = '';
  @State private focusedTrackId: string = '';
  @State private seasonEpisodes: MpMediaServerEpisode[] = [];
  @State private continueEpisode: MpMediaServerEpisode | null = null;
  @State private continueSeasonNumber: number = 0;
  @State private continueSeasonEpisodes: MpMediaServerEpisode[] = [];
  @State private loading: boolean = true;
  @State private loadingChildren: boolean = false;
  private loadSeq: number = 0;
  @State private loadingEpisodes: boolean = false;
  @State private isFavorite: boolean = false;
  @State private isPlayed: boolean = false;
  @State private isSubscribed: boolean = false;
  @State private libraryItemId: string = '';
  @State private libraryServer: string = '';
  @State private statusTip: string = '';

  /** 将内部保留名转换为智慧屏展示名称。 */
  private tvServerLabel(server: string): string {
    return server === 'MoviePilot Local' ? '本地' : server;
  }

  /** 判断当前详情是否为音乐专辑或音频合集条目。 */
  private isMusicAlbumDetail(loaded: MpMediaServerDetail): boolean {
    const it = (loaded.itemType || '').trim().toLowerCase();
    const mt = (loaded.mediaType || '').trim().toLowerCase();
    return it === 'musicalbum' || it === 'music_album' || mt === 'music_album' || mt === 'musicalbum' ||
      mt.includes('音乐') || mt.includes('专辑');
  }

  /** 优先选中正片首季，避免存在特别篇（第 0 季）时默认打开特别篇。 */
  private defaultSeason(): MpMediaServerEpisode {
    return this.seasons.find((s: MpMediaServerEpisode) => s.seasonNumber >= 1) ?? this.seasons[0];
  }

  /** 切换当前条目的已看状态并回写本地或外部媒体服务器。 */
  private async togglePlayed(): Promise<void> {
    if (!this.detail) { return; }
    const target = !this.isPlayed;
    this.isPlayed = target;
    const res = await MoviePilotRepository.shared().setMediaServerPlayed(this.detail.server, this.detail.itemId, target);
    if (res.success) {
      this.statusTip = target ? '已标记为已看' : '已标记为未看';
    } else {
      this.isPlayed = !target;
      this.statusTip = res.message || '观看状态更新失败';
    }
  }

  /** 两个起播入口共用同一集序，季末由播放器按需获取下一季。 */
  private seasonPlaybackQueue(
    parent: MpMediaServerDetail,
    episodes: MpMediaServerEpisode[] = this.seasonEpisodes,
    seasonNum: number = this.selectedSeason?.seasonNumber ?? 0
  ): HarmonyQueueItem[] {
    const queue = episodes.map((item: MpMediaServerEpisode): HarmonyQueueItem => ({
      itemId: item.itemId,
      title: parent.title + ' · ' + item.title,
      subtitle: item.title,
      server: item.server || parent.server,
      artworkUrl: item.thumbUrl || item.posterUrl || parent.backdropUrl,
      resumePositionMs: item.resumePositionMs,
      durationMs: item.durationMs
    }));
    markSeasonTail(queue, parent.itemId, seasonNum, this.seasons);
    return queue;
  }

  /** 将专辑曲目构建为音频播放队列。 */
  private albumPlaybackQueue(parent: MpMediaServerDetail): HarmonyQueueItem[] {
    return this.albumTracks.map((track: MpMediaServerEpisode): HarmonyQueueItem => ({
      itemId: track.itemId,
      server: track.server || parent.server,
      title: track.title,
      subtitle: track.subtitle || parent.title,
      album: parent.title,
      artworkUrl: track.posterUrl || parent.posterUrl || parent.backdropUrl,
      durationMs: track.durationMs
    }));
  }

  /** 构造在库剧集的订阅目标模型（保留在库连载剧集的追更订阅操作）。 */
  private subscribeTargetMedia(): MpMediaItem | null {
    if (this.fallbackMedia) {
      return this.fallbackMedia;
    }
    if (!this.detail) {
      return null;
    }
    const d = this.detail;
    const isSeries = d.itemType.toLowerCase() === 'series' || d.mediaType.includes('剧') || this.seasons.length > 0;
    if (!isSeries || (d.tmdbId.length === 0 && d.doubanId.length === 0)) {
      return null;
    }
    const src = d.tmdbId.length > 0 ? 'themoviedb' : 'douban';
    const rawId = d.tmdbId.length > 0 ? d.tmdbId : d.doubanId;
    return {
      id: d.itemId,
      mediaId: `${src === 'themoviedb' ? 'tmdb' : 'douban'}:${rawId}`,
      tmdbId: d.tmdbId,
      doubanId: d.doubanId,
      title: d.title,
      enTitle: '',
      year: d.year,
      type: '电视剧',
      overview: d.overview,
      vote: d.rating,
      posterUrl: d.posterUrl,
      backdropUrl: d.backdropUrl,
      logoUrl: '',
      source: src,
      inLibrary: true,
      subtitle: '',
      percent: d.playedPercentage,
      serverName: d.server,
      playUrl: d.playUrl
    };
  }

  /** 进入智慧屏详情后读取媒体和季信息。 */
  aboutToAppear(): void {
    this.loadDetail().catch(() => {});
  }

  /** 离开详情时让未完成的推荐、季集与合集查询失效。 */
  aboutToDisappear(): void {
    this.loadSeq++;
  }

  /** 首屏只等待媒体库详情；分季、曲目、合集和推荐在后台各自更新。 */
  private async loadDetail(): Promise<void> {
    const seq = ++this.loadSeq;
    this.loading = true;
    const repo = MoviePilotRepository.shared();
    const owner = repo.authLifecycleGeneration();
    try {
      if (this.itemId.length > 0) {
        const loaded = await repo.fetchMediaServerDetail(this.itemId, this.server);
        if (!this.isCurrentLoad(seq, owner)) { return; }
        this.detail = loaded;
        this.loading = false;
        if (!loaded) { return; }
        this.isFavorite = loaded.favorite === true;
        this.isPlayed = loaded.played === true;
        this.onBackdropChanged(loaded.backdropUrl || loaded.posterUrl || loaded.thumbUrl);
        await Promise.all([
          this.loadChildren(loaded, seq, owner),
          this.loadSimilar(loaded, seq, owner),
          this.loadInLibrarySubscribeState(loaded, seq, owner)
        ]);
      } else if (this.fallbackMedia) {
        const media = this.fallbackMedia;
        this.onBackdropChanged(media.backdropUrl || media.posterUrl);
        const status = await repo.fetchMediaStatus(media).catch(() => undefined);
        if (!this.isCurrentLoad(seq, owner) || media !== this.fallbackMedia) { return; }
        this.libraryItemId = status?.itemId.trim() || '';
        this.libraryServer = status?.server || '';
        if (status && status.ok === true) {
          this.isSubscribed = status.subscribed || status.seasons.length > 0;
        } else {
          const subscribed = status?.subscribed || await repo.checkMediaSubscribed(media);
          if (this.isCurrentLoad(seq, owner)) { this.isSubscribed = subscribed; }
        }
        this.loadFallbackSimilar(media, seq, owner).catch(() => {});
      }
    } finally {
      if (this.isCurrentLoad(seq, owner)) { this.loading = false; }
    }
  }

  /** 仅当前页面与账号可以接收本轮查询。 */
  private isCurrentLoad(seq: number, owner: number): boolean {
    return seq === this.loadSeq && owner === MoviePilotRepository.shared().authLifecycleGeneration();
  }

  /** 为在库剧集异步同步订阅状态，支持继续追更订阅。 */
  private async loadInLibrarySubscribeState(loaded: MpMediaServerDetail, seq: number, owner: number): Promise<void> {
    const isSeries = loaded.itemType.toLowerCase() === 'series' ||
      loaded.mediaType.includes('剧') || loaded.seasonCount > 0;
    if (!isSeries) { return; }
    const target = this.subscribeTargetMedia();
    if (!target) { return; }
    const repo = MoviePilotRepository.shared();
    const subscribed = await repo.checkMediaSubscribed(target).catch((): boolean => false);
    if (this.isCurrentLoad(seq, owner)) {
      this.isSubscribed = subscribed;
    }
  }

  /** 为分季、音乐专辑曲目和合集单独保留加载态，避免列表未到时播放容器条目。 */
  private async loadChildren(loaded: MpMediaServerDetail, seq: number, owner: number): Promise<void> {
    const isMusicAlbum = this.isMusicAlbumDetail(loaded);
    const isSeries = !isMusicAlbum && (loaded.itemType.toLowerCase() === 'series' ||
      loaded.mediaType.includes('剧') || loaded.seasonCount > 0);
    const isBoxSet = loaded.itemType.toLowerCase() === 'boxset' ||
      loaded.itemType.toLowerCase() === 'collectionfolder';
    if (!isSeries && !isBoxSet && !isMusicAlbum) { return; }
    const repo = MoviePilotRepository.shared();
    this.loadingChildren = true;
    try {
      if (isMusicAlbum) {
        const tracks = await repo.fetchMediaServerAlbumTracks(loaded.server, loaded.itemId, loaded.serverType)
          .catch((): MpMediaServerEpisode[] => []);
        if (this.isCurrentLoad(seq, owner)) {
          this.albumTracks = tracks;
        }
      }
      if (isSeries) {
        const seasons = await repo.fetchMediaServerSeasons(loaded.itemId, loaded.server);
        if (!this.isCurrentLoad(seq, owner)) { return; }
        this.seasons = seasons;
        if (this.autoOpenFirstSeason && seasons.length > 0) {
          await this.openSeason(this.defaultSeason());
        } else if (seasons.length > 0) {
          this.resolveSmartContinueEpisode(loaded, seasons, seq, owner).catch(() => {});
        }
      }
      if (isBoxSet) {
        const page = await repo.fetchMediaServerLibraryPage(
          loaded.server, '', '', '', 'name', '', 0, 100, loaded.itemId);
        if (this.isCurrentLoad(seq, owner)) { this.boxsetItems = page.items; }
      }
    } finally {
      if (this.isCurrentLoad(seq, owner)) { this.loadingChildren = false; }
    }
  }

  /** 智能识别剧集「继续播放 第 X 集」目标（优先未看完断点集，其次首集未看）。 */
  private async resolveSmartContinueEpisode(
    loaded: MpMediaServerDetail,
    seasons: MpMediaServerEpisode[],
    seq: number,
    owner: number
  ): Promise<void> {
    const preferred = this.defaultSeason();
    if (!preferred) { return; }
    const episodes = await MoviePilotRepository.shared().fetchMediaServerSeasonEpisodes(
      loaded.itemId,
      loaded.server,
      preferred.itemId,
      preferred.seasonNumber
    ).catch((): MpMediaServerEpisode[] => []);
    if (!this.isCurrentLoad(seq, owner) || episodes.length === 0) { return; }
    let picked: MpMediaServerEpisode | null = null;
    for (let i = 0; i < episodes.length; i++) {
      if (episodes[i].playedPercentage > 0 && !episodes[i].played) {
        picked = episodes[i];
        break;
      }
    }
    if (!picked) {
      let seenPlayed = false;
      for (let i = 0; i < episodes.length; i++) {
        if (episodes[i].played) {
          seenPlayed = true;
        } else if (seenPlayed) {
          picked = episodes[i];
          break;
        }
      }
    }
    if (!picked) {
      picked = episodes[0];
    }
    this.continueEpisode = picked;
    this.continueSeasonNumber = preferred.seasonNumber;
    this.continueSeasonEpisodes = episodes;
  }

  /** 推荐失败时保留首屏；旧条目不得回填当前页面。 */
  private async loadSimilar(loaded: MpMediaServerDetail, seq: number, owner: number): Promise<void> {
    const items = await MoviePilotRepository.shared().fetchMediaServerSimilar(loaded)
      .catch((): MpMediaItem[] => []);
    if (this.isCurrentLoad(seq, owner)) { this.similarItems = items; }
  }

  /** 为非媒体库（在线发现/订阅）作品加载「你可能喜欢」相似推荐。 */
  private async loadFallbackSimilar(media: MpMediaItem, seq: number, owner: number): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const resolved = repo.resolveCanonicalMediaIdentity(media);
    const tmdbId = media.tmdbId || (resolved.mediaSource === 'themoviedb' ? resolved.rawMediaId : '');
    const doubanId = media.doubanId || (resolved.mediaSource === 'douban' ? resolved.rawMediaId : '');
    if (!tmdbId && !doubanId) { return; }
    const synthetic: MpMediaServerDetail = {
      itemId: '',
      server: '',
      serverType: '',
      itemType: media.type === '电视剧' ? 'Series' : 'Movie',
      mediaType: media.type || '电影',
      title: media.title,
      originalTitle: media.enTitle || media.title,
      subtitle: media.subtitle || '',
      tagline: '',
      overview: media.overview,
      year: media.year,
      premiereDate: '',
      rating: media.vote,
      officialRating: '',
      durationMs: 0,
      posterUrl: media.posterUrl,
      backdropUrl: media.backdropUrl,
      thumbUrl: '',
      genres: [] as string[],
      studios: [] as string[],
      people: [] as MpMediaServerPerson[],
      mediaSource: media.source || '',
      mediaId: media.mediaId || '',
      imdbId: media.imdbId || '',
      tmdbId: tmdbId,
      tvdbId: media.tvdbId || '',
      doubanId: doubanId,
      parentId: '',
      seriesId: '',
      seriesName: '',
      seasonId: '',
      seasonName: '',
      seasonNumber: 0,
      episodeNumber: 0,
      seasonCount: 0,
      episodeCount: 0,
      played: false,
      playedPercentage: 0,
      resumePositionMs: 0,
      mediaSources: [] as MpMediaServerSource[],
      playUrl: '',
      canPlay: false,
      favorite: false
    };
    if (typeof repo.fetchMediaServerSimilar === 'function') {
      const items = await repo.fetchMediaServerSimilar(synthetic).catch((): MpMediaItem[] => []);
      if (this.isCurrentLoad(seq, owner)) { this.similarItems = items; }
    }
  }

  /** 单季的选中状态和系统返回键共享，过期请求不覆盖下一季。 */
  private async openSeason(season: MpMediaServerEpisode): Promise<void> {
    if (!this.detail) { return; }
    const seq = this.loadSeq;
    const owner = MoviePilotRepository.shared().authLifecycleGeneration();
    this.selectedSeason = season;
    this.loadingEpisodes = true;
    this.seasonEpisodes = [];
    const episodes = await MoviePilotRepository.shared().fetchMediaServerSeasonEpisodes(
      this.detail.itemId,
      this.detail.server,
      season.itemId,
      season.seasonNumber
    ).catch((): MpMediaServerEpisode[] => []);
    if (!this.isCurrentLoad(seq, owner) || this.selectedSeason?.itemId !== season.itemId) { return; }
    this.seasonEpisodes = episodes;
    this.loadingEpisodes = false;
  }

  /** 保存当前媒体库条目的收藏状态，失败时恢复，成功时通知主页同步收藏列表。 */
  private async toggleFavorite(): Promise<void> {
    if (!this.detail) { return; }
    const next = !this.isFavorite;
    this.isFavorite = next;
    const res = await MoviePilotRepository.shared().setMediaServerFavorite(this.detail.server, this.detail.itemId, next);
    if (res.success) {
      this.statusTip = next ? '已加入我的收藏' : '已取消收藏';
      this.onFavoriteChanged(next);
    } else {
      this.isFavorite = !next;
    }
  }

  /** 执行订阅新增或删除。 */
  private async performToggleSubscribe(target: MpMediaItem): Promise<void> {
    const repo = MoviePilotRepository.shared();
    if (this.isSubscribed) {
      const ok = await repo.deleteMediaSubscribe(target);
      if (ok) { this.isSubscribed = false; }
      this.statusTip = ok ? '已取消订阅' : '取消订阅失败';
    } else {
      const ok = await repo.addSubscribe(target);
      if (ok) { this.isSubscribed = true; }
      this.statusTip = ok ? '已添加订阅' : '添加订阅失败';
    }
  }

  /** 取消订阅前弹出系统二次确认，添加订阅立即生效。 */
  private toggleSubscribe(): void {
    const target = this.subscribeTargetMedia();
    if (!target) { return; }
    if (!this.isSubscribed) {
      this.performToggleSubscribe(target).catch(() => {});
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '确认取消订阅',
      message: `确定要取消订阅「${target.title}」吗？已入库的本地媒体文件不会受影响。`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: { value: '保留订阅', action: () => {} },
      secondaryButton: {
        value: '取消订阅',
        fontColor: '#E84855',
        action: () => {
          this.performToggleSubscribe(target).catch(() => {});
        }
      }
    });
  }

  /** 汇总年份、季数、曲目数和播放时长。 */
  private metaLineText(): string {
    const parts: string[] = [];
    const yr = this.detail?.year || this.fallbackMedia?.year || '';
    if (yr.length > 0) { parts.push(yr); }
    if (this.seasons.length > 0) { parts.push(`共 ${this.seasons.length} 季`); }
    if (this.albumTracks.length > 0) { parts.push(`共 ${this.albumTracks.length} 首`); }
    if (this.detail && this.detail.durationMs > 0) { parts.push(`${Math.round(this.detail.durationMs / 60000)} 分钟`); }
    return parts.join('  ·  ');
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

  /** 获取当前智慧屏主播放目标的未看断点（毫秒）；已观看时归零。 */
  private activePlayResumeMs(): number {
    if (this.seasons.length > 0 && this.continueEpisode) {
      return !this.continueEpisode.played ? Math.max(0, this.continueEpisode.resumePositionMs) : 0;
    }
    if (this.detail && !this.isPlayed) {
      return Math.max(0, this.detail.resumePositionMs);
    }
    return 0;
  }

  /** 计算智慧屏主播放胶囊内嵌水平进度填充比例（8%..95%）。 */
  private activePlayProgressPercent(): number {
    if (this.seasons.length > 0 && this.continueEpisode) {
      if (this.continueEpisode.played || this.continueEpisode.resumePositionMs <= 0) { return 0; }
      const raw = this.continueEpisode.durationMs > 0
        ? (this.continueEpisode.resumePositionMs / this.continueEpisode.durationMs) * 100
        : this.continueEpisode.playedPercentage;
      return Math.min(95, Math.max(8, Math.round(raw)));
    }
    if (this.detail && !this.isPlayed && this.detail.resumePositionMs > 0) {
      const raw = this.detail.durationMs > 0
        ? (this.detail.resumePositionMs / this.detail.durationMs) * 100
        : this.detail.playedPercentage;
      return Math.min(95, Math.max(8, Math.round(raw)));
    }
    return 0;
  }

  /** 判断当前智慧屏主播放目标是否应展示「从头播放」圆形按钮。 */
  private canRestartFromZero(): boolean {
    return this.detail !== null && !this.isMusicAlbumDetail(this.detail) && this.boxsetItems.length === 0 && this.activePlayResumeMs() > 0;
  }

  /** 发起智慧屏主播放或显式从 00:00 重播。 */
  private playPrimaryHeroTarget(forceRestartFromZero: boolean): void {
    const parent = this.detail;
    if (!parent) { return; }
    if (this.seasons.length > 0 && this.continueEpisode) {
      const ep = this.continueEpisode;
      const queue = this.seasonPlaybackQueue(parent, this.continueSeasonEpisodes, this.continueSeasonNumber);
      const idx = this.continueSeasonEpisodes.findIndex((it: MpMediaServerEpisode) => it.itemId === ep.itemId);
      const resolvedIdx = idx >= 0 ? idx : 0;
      if (forceRestartFromZero && queue.length > resolvedIdx) {
        queue[resolvedIdx].resumePositionMs = 0;
      }
      this.onPlayServerItem(
        ep.itemId,
        ep.server || parent.server,
        `${parent.title} · ${ep.title}`,
        ep.thumbUrl || ep.backdropUrl || parent.backdropUrl,
        queue,
        resolvedIdx,
        forceRestartFromZero
      );
      return;
    }
    this.onPlayServerItem(
      parent.itemId,
      parent.server,
      parent.title,
      parent.backdropUrl || parent.posterUrl,
      undefined,
      0,
      forceRestartFromZero
    );
  }

  /** 按作品层级展示订阅、媒体库入口和播放操作。 */
  build() {
    if (this.selectedSeason && this.detail) {
      // 第二层：单季分集页
      Column({ space: 16 }) {
        Row({ space: 14 }) {
          TvPillButton({
            label: '返回剧集',
            leadingSymbol: $r('sys.symbol.chevron_backward'),
            onTap: () => { this.selectedSeason = null; }
          })
          Column({ space: 2 }) {
            Text(`${this.detail.title}  ›  ${this.selectedSeason.title || `第 ${this.selectedSeason.seasonNumber || 1} 季`}`)
              .fontSize(22).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(1)
            Text(`共 ${this.seasonEpisodes.length} 集 · 遥控器确认键立即播放`)
              .fontSize(13).fontColor(TvColors.TEXT_SECONDARY)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (this.seasonEpisodes.length > 0) {
            TvPillButton({
              label: `从第 ${this.seasonEpisodes[0].episodeNumber || 1} 集播放`,
              leadingSymbol: $r('sys.symbol.play_fill'),
              primary: true,
              onTap: () => {
                const ep = this.seasonEpisodes[0];
                const parent = this.detail!;
                this.onPlayServerItem(
                  ep.itemId,
                  ep.server || parent.server,
                  `${parent.title} · ${ep.title}`,
                  ep.thumbUrl || ep.posterUrl || parent.backdropUrl,
                  this.seasonPlaybackQueue(parent),
                  0
                );
              }
            })
          }
        }.width('100%')

        if (this.loadingEpisodes) {
          Column() { LoadingProgress().width(42).height(42).color(TvColors.PRIMARY_FILL) }
            .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          Grid() {
            ForEach(this.seasonEpisodes, (ep: MpMediaServerEpisode) => {
              GridItem() {
                TvLandscapeCard({
                  title: ep.episodeNumber > 0 ? `第 ${ep.episodeNumber} 集 · ${ep.title}` : ep.title,
                  subtitle: ep.durationMs > 0 ? `${Math.round(ep.durationMs / 60000)} 分钟` : ep.overview,
                  imageUrl: ep.thumbUrl || ep.backdropUrl || ep.posterUrl || (this.detail ? this.detail.backdropUrl : ''),
                  badge: ep.played ? '已看' : '',
                  progress: ep.playedPercentage,
                  cardWidth: 0,
                  onCardFocus: () => { this.onBackdropChanged(ep.thumbUrl || ep.backdropUrl || ''); },
                  onTap: () => {
                    const parent = this.detail!;
                    this.onPlayServerItem(
                      ep.itemId,
                      ep.server || parent.server,
                      `${parent.title} · ${ep.title}`,
                      ep.thumbUrl || ep.backdropUrl || parent.backdropUrl,
                      this.seasonPlaybackQueue(parent),
                      this.seasonEpisodes.findIndex((item: MpMediaServerEpisode) => item.itemId === ep.itemId)
                    );
                  }
                })
              }
            }, (ep: MpMediaServerEpisode) => ep.itemId)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(18)
          .rowsGap(18)
          .width('100%')
          .layoutWeight(1)
        }
      }
      .width('100%').height('100%')
      .padding({ left: 48, right: 48, top: 18, bottom: 26 })
    } else if (this.loading) {
      Column() { LoadingProgress().width(44).height(44).color(TvColors.PRIMARY_FILL) }
        .width('100%').height('100%').justifyContent(FlexAlign.Center)
    } else {
      Scroll() {
        Column({ space: 22 }) {
          // 顶栏：左莹白返回按钮，右 ● Emby 服务器状态胶囊
          Row({ space: 12 }) {
            TvPillButton({
              label: harmonyText(AppStorage.get<string>(HarmonyAppearanceStore.KEY_LOCALE) ?? 'zh-CN', this.getUIContext(), '返回'),
              leadingSymbol: $r('sys.symbol.chevron_backward'),
              onTap: () => { this.onBack(); }
            })
            if (this.statusTip.length > 0) {
              TvMetaChip({ text: this.statusTip, highlight: true })
            }
            Blank()
            if ((this.detail?.server || this.server).length > 0) {
              Row({ space: 6 }) {
                Column().width(6).height(6).borderRadius(3).backgroundColor(TvColors.SUCCESS)
                Text(this.tvServerLabel(this.detail?.server || this.server))
                  .fontSize(13).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY)
              }
              .padding({ left: 13, right: 13, top: 6, bottom: 6 })
              .borderRadius(999)
              .backgroundColor(TvColors.GLASS_CAPSULE)
              .border({ width: 0.8, color: TvColors.HAIRLINE })
            }
          }.width('100%')

          // 沉浸文字 Hero 区（无笨重左侧海报框，让高清背景完整呼吸）
          Column({ space: 9 }) {
            Row({ space: 8 }) {
              if ((this.detail?.rating || this.fallbackMedia?.vote || 0) > 0) {
                Text(`★ ${(this.detail?.rating || this.fallbackMedia?.vote || 0).toFixed(1)}`)
                  .fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(TvColors.GOLD)
              }
              if (this.metaLineText().length > 0) {
                if ((this.detail?.rating || this.fallbackMedia?.vote || 0) > 0) {
                  Text('·').fontSize(13.5).fontColor(TvColors.TEXT_MUTED)
                }
                Text(this.metaLineText()).fontSize(13.5).fontColor(TvColors.TEXT_SECONDARY)
              }
            }

            Text(this.detail?.title || this.fallbackMedia?.title || '媒体详情')
              .fontSize(36).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(2)
              .constraintSize({ maxWidth: 660 })

            if ((this.detail?.overview || this.fallbackMedia?.overview || '').length > 0) {
              Text(this.detail?.overview || this.fallbackMedia?.overview || '')
                .fontSize(14).lineHeight(21).fontColor(TvColors.TEXT_SECONDARY)
                .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 620 })
            }

            Row({ space: 12 }) {
              if (this.detail) {
                if (this.isMusicAlbumDetail(this.detail)) {
                  if (this.albumTracks.length > 0) {
                    TvPlayPillButton({
                      label: '播放全部',
                      onTap: () => {
                        const d = this.detail!;
                        this.onPlayAudioQueue(this.albumPlaybackQueue(d), 0);
                      }
                    })
                  } else if (this.loadingChildren) {
                    Text('正在载入曲目…').fontSize(13.5).fontColor(TvColors.TEXT_SECONDARY)
                  }
                } else if (this.seasons.length > 0) {
                  if (this.continueEpisode) {
                    TvPlayPillButton({
                      label: `播放 E${String(this.continueEpisode.episodeNumber || 1).padStart(2, '0')}`,
                      timecode: this.activePlayResumeMs() > 0 ? `· ${this.formatCinemaTimecode(this.activePlayResumeMs())}` : '',
                      progressPercent: this.activePlayProgressPercent(),
                      onTap: () => { this.playPrimaryHeroTarget(false); }
                    })
                  }
                  if (this.canRestartFromZero()) {
                    TvCircleIconButton({
                      symbol: $r('sys.symbol.arrow_counterclockwise'),
                      accessibilityLabel: '从头播放',
                      onTap: () => { this.playPrimaryHeroTarget(true); }
                    })
                  }
                  TvPillButton({
                    label: `浏览分季（${this.seasons.length} 季）`,
                    leadingSymbol: $r('sys.symbol.list_bullet'),
                    primary: this.continueEpisode === null,
                    onTap: () => { this.openSeason(this.defaultSeason()).catch(() => {}); }
                  })
                } else if (this.boxsetItems.length > 0) {
                  TvPlayPillButton({
                    label: '播放首部影片',
                    onTap: () => {
                      const first = this.boxsetItems[0];
                      this.onPlayServerItem(first.id, first.serverName || this.detail!.server, first.title, first.posterUrl);
                    }
                  })
                } else if (this.loadingChildren) {
                  Text('正在载入片单…').fontSize(13.5).fontColor(TvColors.TEXT_SECONDARY)
                } else {
                  TvPlayPillButton({
                    label: '播放',
                    timecode: this.activePlayResumeMs() > 0 ? this.formatCinemaTimecode(this.activePlayResumeMs()) : '',
                    progressPercent: this.activePlayProgressPercent(),
                    onTap: () => { this.playPrimaryHeroTarget(false); }
                  })
                  if (this.canRestartFromZero()) {
                    TvCircleIconButton({
                      symbol: $r('sys.symbol.arrow_counterclockwise'),
                      accessibilityLabel: '从头播放',
                      onTap: () => { this.playPrimaryHeroTarget(true); }
                    })
                  }
                }
                if (!this.isMusicAlbumDetail(this.detail)) {
                  TvCircleIconButton({
                    symbol: this.isPlayed ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.checkmark_circle'),
                    active: this.isPlayed,
                    activeTint: '#34C759',
                    accessibilityLabel: this.isPlayed ? '取消已观看' : '标记为已观看',
                    onTap: () => { this.togglePlayed().catch(() => {}); }
                  })
                }
                TvCircleIconButton({
                  symbol: this.isFavorite ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart'),
                  active: this.isFavorite,
                  activeTint: '#FF3B30',
                  accessibilityLabel: this.isFavorite ? '取消收藏' : '收藏',
                  onTap: () => { this.toggleFavorite().catch(() => {}); }
                })
                if (this.subscribeTargetMedia() !== null) {
                  TvPillButton({
                    label: this.isSubscribed ? '取消订阅' : '添加订阅',
                    leadingSymbol: $r(this.isSubscribed ? 'sys.symbol.trash' : 'sys.symbol.plus'),
                    destructive: this.isSubscribed,
                    onTap: () => { this.toggleSubscribe(); }
                  })
                }
              } else if (this.fallbackMedia) {
                if (this.libraryItemId.length > 0 && this.libraryServer.trim().length > 0) {
                  TvPillButton({
                    label: '打开媒体库',
                    leadingSymbol: $r('sys.symbol.play_fill'),
                    primary: true,
                    onTap: () => {
                      this.onOpenServerItem(this.libraryItemId, this.libraryServer,
                        this.fallbackMedia!.title, this.fallbackMedia!.posterUrl);
                    }
                  })
                }
                TvPillButton({
                  label: this.isSubscribed ? '取消订阅' : '添加订阅',
                  leadingSymbol: $r(this.isSubscribed ? 'sys.symbol.trash' : 'sys.symbol.plus'),
                  primary: !this.isSubscribed && !(this.libraryItemId.length > 0 && this.libraryServer.trim().length > 0),
                  destructive: this.isSubscribed,
                  onTap: () => { this.toggleSubscribe(); }
                })
              }
            }.margin({ top: 4 })
          }
          .width('100%')
          .padding({ top: 18 })
          .alignItems(HorizontalAlign.Start)

          // 音乐专辑曲目列表
          if (this.detail && this.albumTracks.length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('曲目列表').fontSize(18).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text(`共 ${this.albumTracks.length} 首 · 遥控器确认键播放`).fontSize(13).fontColor(TvColors.TEXT_MUTED)
              }.width('100%')

              Column({ space: 8 }) {
                ForEach(this.albumTracks, (track: MpMediaServerEpisode, index: number) => {
                  Row({ space: 14 }) {
                    Text(String(track.episodeNumber > 0 ? track.episodeNumber : (index + 1)).padStart(2, '0'))
                      .fontSize(13.5).fontWeight(FontWeight.Bold)
                      .fontColor(this.focusedTrackId === track.itemId ? TvColors.PRIMARY_INK : TvColors.TEXT_MUTED)
                      .width(28)
                    Column({ space: 2 }) {
                      Text(track.title)
                        .fontSize(14.5).fontWeight(FontWeight.Medium)
                        .fontColor(this.focusedTrackId === track.itemId ? TvColors.PRIMARY_INK : '#FFFFFF')
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (track.subtitle.length > 0) {
                        Text(track.subtitle)
                          .fontSize(12.5)
                          .fontColor(this.focusedTrackId === track.itemId ? '#B80A0C12' : TvColors.TEXT_SECONDARY)
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                    if (track.durationMs > 0) {
                      Text(formatMediaDurationMs(track.durationMs))
                        .fontSize(13)
                        .fontColor(this.focusedTrackId === track.itemId ? '#B80A0C12' : TvColors.TEXT_MUTED)
                    }
                    SymbolGlyph($r('sys.symbol.play_fill'))
                      .fontSize(15)
                      .fontColor([this.focusedTrackId === track.itemId ? TvColors.PRIMARY_INK : TvColors.TEXT_PRIMARY])
                  }
                  .width('100%')
                  .padding({ left: 16, right: 16, top: 12, bottom: 12 })
                  .borderRadius(14)
                  .backgroundColor(this.focusedTrackId === track.itemId ? '#FFFFFFFF' : '#18FFFFFF')
                  .border({ width: 2, color: this.focusedTrackId === track.itemId ? '#FFFFFF' : TvColors.HAIRLINE })
                  .scale({ x: this.focusedTrackId === track.itemId ? 1.02 : 1.0, y: this.focusedTrackId === track.itemId ? 1.02 : 1.0 })
                  .animation({ duration: 160, curve: Curve.EaseOut })
                  .accessibilityText(`播放曲目 ${track.title}`)
                  .focusable(true)
                  .onFocus(() => { this.focusedTrackId = track.itemId; })
                  .onBlur(() => { if (this.focusedTrackId === track.itemId) { this.focusedTrackId = ''; } })
                  .onKeyEvent((e: KeyEvent) => {
                    if (isRemoteConfirmKey(e)) {
                      e.stopPropagation();
                      this.onPlayAudioQueue(this.albumPlaybackQueue(this.detail!), index);
                    }
                  })
                  .onClick(() => {
                    this.onPlayAudioQueue(this.albumPlaybackQueue(this.detail!), index);
                  })
                }, (track: MpMediaServerEpisode, index: number) => `trk_${index}_${track.itemId}`)
              }.width('100%')
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          // 分季 2:3 无边框海报行
          if (this.seasons.length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('分季').fontSize(18).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text(`共 ${this.seasons.length} 季 · 点击查看本季全集`).fontSize(13).fontColor(TvColors.TEXT_MUTED)
              }.width('100%')
              List({ space: 16 }) {
                ForEach(this.seasons, (s: MpMediaServerEpisode) => {
                  ListItem() {
                    TvPosterCard({
                      title: s.title || `第 ${s.seasonNumber || 1} 季`,
                      subtitle: s.childCount > 0 ? `共 ${s.childCount} 集` : '',
                      imageUrl: s.posterUrl || (this.detail ? this.detail.posterUrl : ''),
                      cardWidth: 132,
                      onCardFocus: () => { this.onBackdropChanged(s.backdropUrl || s.posterUrl || ''); },
                      onTap: () => { this.openSeason(s).catch(() => {}); }
                    })
                  }
                }, (s: MpMediaServerEpisode) => s.itemId)
              }
              .listDirection(Axis.Horizontal)
              .width('100%')
              .height(254)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          // 合集影片
          if (this.boxsetItems.length > 0) {
            Column({ space: 10 }) {
              Text(`合集影片（${this.boxsetItems.length}）`)
                .fontSize(18).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
              List({ space: 16 }) {
                ForEach(this.boxsetItems, (child: MpMediaItem) => {
                  ListItem() {
                    TvPosterCard({
                      title: child.title,
                      subtitle: child.year,
                      imageUrl: child.posterUrl || child.backdropUrl,
                      cardWidth: 132,
                      onCardFocus: () => { this.onBackdropChanged(child.backdropUrl || child.posterUrl); },
                      onTap: () => {
                        this.onOpenServerItem(child.id, child.serverName || (this.detail ? this.detail.server : ''), child.title, child.posterUrl);
                      }
                    })
                  }
                }, (child: MpMediaItem) => child.id)
              }
              .listDirection(Axis.Horizontal)
              .width('100%')
              .height(254)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          // 演职人员（支持点击跳转搜索该演员相关作品）
          if (this.detail && this.detail.people.length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('演职人员').fontSize(18).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text('点击按演职员搜索作品').fontSize(12.5).fontColor(TvColors.TEXT_MUTED)
              }.width('100%')
              List({ space: 16 }) {
                ForEach(this.detail.people.slice(0, 14), (p: MpMediaServerPerson) => {
                  ListItem() {
                    Column({ space: 6 }) {
                      if (p.imageUrl && p.imageUrl.length > 0) {
                        MpRemoteImage({
                          src: p.imageUrl,
                          imgWidth: 72,
                          imgHeight: 72,
                          imgRadius: 36,
                          fit: ImageFit.Cover,
                          placeholderColor: TvColors.DEEP_SURFACE
                        })
                          .width(72).height(72).borderRadius(36).clip(true)
                      } else {
                        Text(p.name.substring(0, 1)).fontSize(24).fontColor(TvColors.TEXT_PRIMARY)
                          .width(72).height(72).borderRadius(36).backgroundColor(TvColors.DEEP_SURFACE).textAlign(TextAlign.Center)
                      }
                      Text(p.name)
                        .fontSize(13).fontWeight(this.focusedPerson === p.name ? FontWeight.Bold : FontWeight.Medium)
                        .fontColor(this.focusedPerson === p.name ? TvColors.PRIMARY_INK : TvColors.TEXT_PRIMARY)
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (p.role.length > 0) {
                        Text(p.role)
                          .fontSize(12.5)
                          .fontColor(this.focusedPerson === p.name ? '#B80A0C12' : TvColors.TEXT_MUTED)
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }
                    .width(106).padding({ left: 6, right: 6, top: 8, bottom: 8 })
                    .alignItems(HorizontalAlign.Center)
                    .backgroundColor(this.focusedPerson === p.name ? '#FFFFFFFF' : Color.Transparent)
                    .border({ width: 2, color: this.focusedPerson === p.name ? '#FFFFFF' : Color.Transparent })
                    .borderRadius(14)
                    .scale({ x: this.focusedPerson === p.name ? 1.05 : 1.0, y: this.focusedPerson === p.name ? 1.05 : 1.0 })
                    .animation({ duration: 160, curve: Curve.EaseOut })
                    .accessibilityText(`搜索演职员 ${p.name}`)
                    .focusable(true)
                    .onFocus(() => { this.focusedPerson = p.name; })
                    .onBlur(() => { if (this.focusedPerson === p.name) { this.focusedPerson = ''; } })
                    .onKeyEvent((e: KeyEvent) => {
                      if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.onSearchPerson(p.name); }
                    })
                    .onClick(() => { this.onSearchPerson(p.name); })
                  }
                }, (p: MpMediaServerPerson) => `${p.id}_${p.name}`)
              }
              .listDirection(Axis.Horizontal)
              .width('100%')
              .height(142)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          // 你可能喜欢
          if (this.similarItems.length > 0) {
            Column({ space: 10 }) {
              Text('你可能喜欢').fontSize(18).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
              List({ space: 16 }) {
                ForEach(this.similarItems, (sim: MpMediaItem) => {
                  ListItem() {
                    TvPosterCard({
                      title: sim.title,
                      subtitle: sim.year || sim.type,
                      imageUrl: sim.posterUrl || sim.backdropUrl,
                      badge: sim.vote > 0 ? `★ ${sim.vote.toFixed(1)}` : '',
                      cardWidth: 132,
                      onCardFocus: () => { this.onBackdropChanged(sim.backdropUrl || sim.posterUrl); },
                      onTap: () => {
                        if (sim.inLibrary && sim.id.length > 0) {
                          this.onOpenServerItem(sim.id, sim.serverName, sim.title, sim.posterUrl);
                        } else {
                          this.onOpenMedia(sim);
                        }
                      }
                    })
                  }
                }, (sim: MpMediaItem) => `${sim.id}_${sim.title}`)
              }
              .listDirection(Axis.Horizontal)
              .width('100%')
              .height(254)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }
        }
        .width('100%')
        .padding({ left: 48, right: 48, top: 18, bottom: 44 })
      }
      .width('100%')
      .height('100%')
    }
  }
}
