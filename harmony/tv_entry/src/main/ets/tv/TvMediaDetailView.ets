import {
  MoviePilotRepository,
  MpMediaItem,
  MpMediaServerDetail,
  MpMediaServerEpisode,
  MpMediaServerPerson,
  MpRemoteImage
} from '@moviepilot/core_rust_bridge';
import { HarmonyQueueItem, markSeasonTail } from '@moviepilot/media_player';
import {
  TvColors,
  TvLandscapeCard,
  TvMetaChip,
  TvPillButton,
  TvPosterCard
} from './TvComponents';

/**
 * 鸿蒙智慧屏媒体详情页（严格对标 Apple TV 14-detail & 15-detail-season 三层结构）：
 * - 第一层：零模糊全出血高清背景 + 顶栏莹白返回与服务器徽章 + 极简点分元数据 + 36vp 影院标题 + 分季/演职员/你可能喜欢
 * - 第二层：单季详情页（面包屑 + 3 列 16:9 无边框完整分集网格）
 * - 第三层：拉起手机、平板和智慧屏共用的全屏播放器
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
  onPlayServerItem: (itemId: string, server: string, title: string, poster: string, queue?: HarmonyQueueItem[], queueIndex?: number) => void = () => {};

  @State private detail: MpMediaServerDetail | null = null;
  @State private seasons: MpMediaServerEpisode[] = [];
  @State private boxsetItems: MpMediaItem[] = [];
  @State private similarItems: MpMediaItem[] = [];
  @Link selectedSeason: MpMediaServerEpisode | null;
  @State private focusedPerson: string = '';
  @State private seasonEpisodes: MpMediaServerEpisode[] = [];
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
  private seasonPlaybackQueue(parent: MpMediaServerDetail): HarmonyQueueItem[] {
    const queue = this.seasonEpisodes.map((item: MpMediaServerEpisode): HarmonyQueueItem => ({
      itemId: item.itemId,
      title: parent.title + ' · ' + item.title,
      subtitle: item.title,
      server: item.server || parent.server,
      artworkUrl: item.thumbUrl || item.posterUrl || parent.backdropUrl,
      resumePositionMs: item.resumePositionMs,
      durationMs: item.durationMs
    }));
    markSeasonTail(queue, parent.itemId, this.selectedSeason?.seasonNumber ?? 0, this.seasons);
    return queue;
  }

  /** 进入智慧屏详情后读取媒体和季信息。 */
  aboutToAppear(): void {
    this.loadDetail().catch(() => {});
  }

  /** 离开详情时让未完成的推荐、季集与合集查询失效。 */
  aboutToDisappear(): void {
    this.loadSeq++;
  }

  /** 首屏只等待媒体库详情；分季、合集和推荐在后台各自更新。 */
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
          this.loadSimilar(loaded, seq, owner)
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
      }
    } finally {
      if (this.isCurrentLoad(seq, owner)) { this.loading = false; }
    }
  }

  /** 仅当前页面与账号可以接收本轮查询。 */
  private isCurrentLoad(seq: number, owner: number): boolean {
    return seq === this.loadSeq && owner === MoviePilotRepository.shared().authLifecycleGeneration();
  }

  /** 为分季和合集单独保留加载态，避免列表未到时播放容器条目。 */
  private async loadChildren(loaded: MpMediaServerDetail, seq: number, owner: number): Promise<void> {
    const isSeries = loaded.itemType.toLowerCase() === 'series' ||
      loaded.mediaType.includes('剧') || loaded.seasonCount > 0;
    const isBoxSet = loaded.itemType.toLowerCase() === 'boxset' ||
      loaded.itemType.toLowerCase() === 'collectionfolder';
    if (!isSeries && !isBoxSet) { return; }
    const repo = MoviePilotRepository.shared();
    this.loadingChildren = true;
    try {
      if (isSeries) {
        const seasons = await repo.fetchMediaServerSeasons(loaded.itemId, loaded.server);
        if (!this.isCurrentLoad(seq, owner)) { return; }
        this.seasons = seasons;
        if (this.autoOpenFirstSeason && seasons.length > 0) {
          await this.openSeason(this.defaultSeason());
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

  /** 推荐失败时保留首屏；旧条目不得回填当前页面。 */
  private async loadSimilar(loaded: MpMediaServerDetail, seq: number, owner: number): Promise<void> {
    const items = await MoviePilotRepository.shared().fetchMediaServerSimilar(loaded)
      .catch((): MpMediaItem[] => []);
    if (this.isCurrentLoad(seq, owner)) { this.similarItems = items; }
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

  /** 保存当前媒体库条目的收藏状态，失败时恢复。 */
  private async toggleFavorite(): Promise<void> {
    if (!this.detail) { return; }
    const next = !this.isFavorite;
    this.isFavorite = next;
    const res = await MoviePilotRepository.shared().setMediaServerFavorite(this.detail.server, this.detail.itemId, next);
    if (res.success) {
      this.statusTip = next ? '已加入我的收藏' : '已取消收藏';
    } else {
      this.isFavorite = !next;
    }
  }

  /** 使用发现作品的原始身份订阅或取消。 */
  private async toggleSubscribe(): Promise<void> {
    if (!this.fallbackMedia) { return; }
    const repo = MoviePilotRepository.shared();
    if (this.isSubscribed) {
      const ok = await repo.deleteMediaSubscribe(this.fallbackMedia);
      if (ok) { this.isSubscribed = false; }
      this.statusTip = ok ? '已取消订阅' : '取消订阅失败';
    } else {
      const ok = await repo.addSubscribe(this.fallbackMedia);
      if (ok) { this.isSubscribed = true; }
      this.statusTip = ok ? '已添加订阅' : '添加订阅失败';
    }
  }

  /** 汇总年份、季数和播放时长。 */
  private metaLineText(): string {
    const parts: string[] = [];
    const yr = this.detail?.year || this.fallbackMedia?.year || '';
    if (yr.length > 0) { parts.push(yr); }
    if (this.seasons.length > 0) { parts.push(`共 ${this.seasons.length} 季`); }
    if (this.detail && this.detail.durationMs > 0) { parts.push(`${Math.round(this.detail.durationMs / 60000)} 分钟`); }
    return parts.join('  ·  ');
  }

  /** 按作品层级展示订阅、媒体库入口和播放操作。 */
  build() {
    if (this.selectedSeason && this.detail) {
      // 第二层：单季分集页
      Column({ space: 16 }) {
        Row({ space: 14 }) {
          TvPillButton({ label: '‹ 返回剧集', onTap: () => { this.selectedSeason = null; } })
          Column({ space: 2 }) {
            Text(`${this.detail.title}  ›  ${this.selectedSeason.title || `第 ${this.selectedSeason.seasonNumber || 1} 季`}`)
              .fontSize(22).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(1)
            Text(`共 ${this.seasonEpisodes.length} 集 · 遥控器确认键立即播放`)
              .fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (this.seasonEpisodes.length > 0) {
            TvPillButton({
              label: `从第 ${this.seasonEpisodes[0].episodeNumber || 1} 集播放`,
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
            TvPillButton({ label: '‹ 返回', onTap: () => { this.onBack(); } })
            if (this.statusTip.length > 0) {
              TvMetaChip({ text: this.statusTip, highlight: true })
            }
            Blank()
            if ((this.detail?.server || this.server).length > 0) {
              Row({ space: 6 }) {
                Column().width(6).height(6).borderRadius(3).backgroundColor(TvColors.SUCCESS)
                Text(this.tvServerLabel(this.detail?.server || this.server))
                  .fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(TvColors.TEXT_PRIMARY)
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
                  .fontSize(13).fontWeight(FontWeight.Medium).fontColor(TvColors.GOLD)
              }
              if (this.metaLineText().length > 0) {
                if ((this.detail?.rating || this.fallbackMedia?.vote || 0) > 0) {
                  Text('·').fontSize(13).fontColor(TvColors.TEXT_MUTED)
                }
                Text(this.metaLineText()).fontSize(13).fontColor(TvColors.TEXT_SECONDARY)
              }
            }

            Text(this.detail?.title || this.fallbackMedia?.title || '媒体详情')
              .fontSize(36).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(2)
              .constraintSize({ maxWidth: 660 })

            if ((this.detail?.overview || this.fallbackMedia?.overview || '').length > 0) {
              Text(this.detail?.overview || this.fallbackMedia?.overview || '')
                .fontSize(13.5).lineHeight(20).fontColor(TvColors.TEXT_SECONDARY)
                .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 600 })
            }

            Row({ space: 12 }) {
              if (this.detail) {
                if (this.seasons.length > 0) {
                  TvPillButton({
                    label: `浏览分季（${this.seasons.length} 季）`,
                    primary: true,
                    onTap: () => { this.openSeason(this.defaultSeason()).catch(() => {}); }
                  })
                } else if (this.boxsetItems.length > 0) {
                  TvPillButton({
                    label: '播放首部影片',
                    primary: true,
                    onTap: () => {
                      const first = this.boxsetItems[0];
                      this.onPlayServerItem(first.id, first.serverName || this.detail!.server, first.title, first.posterUrl);
                    }
                  })
                } else if (this.loadingChildren) {
                  Text('正在载入片单…').fontSize(13).fontColor(TvColors.TEXT_SECONDARY)
                } else {
                  TvPillButton({
                    label: (this.detail.playedPercentage > 0 && !this.isPlayed) ? '继续播放' : '立即播放',
                    primary: true,
                    onTap: () => {
                      const d = this.detail!;
                      this.onPlayServerItem(d.itemId, d.server, d.title, d.backdropUrl || d.posterUrl);
                    }
                  })
                }
                TvPillButton({
                  label: this.isPlayed ? '已看' : '标为已看',
                  onTap: () => { this.togglePlayed().catch(() => {}); }
                })
                TvPillButton({
                  label: this.isFavorite ? '已收藏' : '收藏',
                  onTap: () => { this.toggleFavorite().catch(() => {}); }
                })
              } else if (this.fallbackMedia) {
                if (this.libraryItemId.length > 0 && this.libraryServer.trim().length > 0) {
                  TvPillButton({
                    label: '打开媒体库',
                    primary: true,
                    onTap: () => {
                      this.onOpenServerItem(this.libraryItemId, this.libraryServer,
                        this.fallbackMedia!.title, this.fallbackMedia!.posterUrl);
                    }
                  })
                }
                TvPillButton({
                  label: this.isSubscribed ? '取消订阅' : '添加订阅',
                  primary: !this.isSubscribed && !(this.libraryItemId.length > 0 && this.libraryServer.trim().length > 0),
                  destructive: this.isSubscribed,
                  onTap: () => { this.toggleSubscribe().catch(() => {}); }
                })
              }
            }.margin({ top: 4 })
          }
          .width('100%')
          .padding({ top: 18 })
          .alignItems(HorizontalAlign.Start)

          // 分季 2:3 无边框海报行
          if (this.seasons.length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('分季').fontSize(18).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                Blank()
                Text(`共 ${this.seasons.length} 季 · 点击查看本季全集`).fontSize(12).fontColor(TvColors.TEXT_MUTED)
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
              .height(248)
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
              .height(248)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          // 演职人员
          if (this.detail && this.detail.people.length > 0) {
            Column({ space: 10 }) {
              Text('演职人员').fontSize(18).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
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
                      Text(p.name).fontSize(12).fontColor(TvColors.TEXT_PRIMARY).maxLines(1)
                      if (p.role.length > 0) {
                        Text(p.role).fontSize(10.5).fontColor(TvColors.TEXT_MUTED).maxLines(1)
                      }
                    }.width(98).alignItems(HorizontalAlign.Center)
                    .border({ width: 2, color: this.focusedPerson === p.name ? '#FFFFFF' : Color.Transparent })
                    .borderRadius(12).focusable(true)
                    .onFocus(() => { this.focusedPerson = p.name; })
                    .onBlur(() => { this.focusedPerson = ''; })
                  }
                }, (p: MpMediaServerPerson) => `${p.id}_${p.name}`)
              }
              .listDirection(Axis.Horizontal)
              .width('100%')
              .height(118)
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
              .height(248)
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
