import {
  MoviePilotRepository,
  MpMediaItem,
  MpMediaServerDetail,
  MpMediaServerEpisode,
  MpMediaServerPerson,
  MpRemoteImage
} from '@moviepilot/core_rust_bridge';
import {
  TvColors,
  TvLandscapeCard,
  TvMetaChip,
  TvPillButton,
  TvPosterCard
} from './TvComponents';

/**
 * 鸿蒙智慧屏媒体详情页（与 Apple TV / Android TV 三层结构严格对齐）：
 * - 第一层：影片 / 剧集 / 合集详情（Hero 氛围背景 + 播放/收藏/订阅 + 分季 2:3 海报行 / 合集影片 + 演职人员 + 你可能喜欢）
 * - 第二层：单季详情页（面包屑 + 3 列 16:9 完整分集网格）
 * - 第三层：拉起全屏硬件解码 AVPlayer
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
  onPlayServerItem: (itemId: string, server: string, title: string, poster: string) => void = () => {};

  @State private detail: MpMediaServerDetail | null = null;
  @State private seasons: MpMediaServerEpisode[] = [];
  @State private boxsetItems: MpMediaItem[] = [];
  @State private similarItems: MpMediaItem[] = [];
  @State private selectedSeason: MpMediaServerEpisode | null = null;
  @State private seasonEpisodes: MpMediaServerEpisode[] = [];
  @State private loading: boolean = true;
  @State private loadingEpisodes: boolean = false;
  @State private isFavorite: boolean = false;
  @State private isSubscribed: boolean = false;
  @State private statusTip: string = '';

  aboutToAppear(): void {
    this.loadDetail().catch(() => {});
  }

  private async loadDetail(): Promise<void> {
    this.loading = true;
    const repo = MoviePilotRepository.shared();
    if (this.itemId.length > 0) {
      const loaded = await repo.fetchMediaServerDetail(this.itemId, this.server);
      this.detail = loaded;
      if (loaded) {
        this.isFavorite = loaded.favorite === true;
        this.onBackdropChanged(loaded.backdropUrl || loaded.posterUrl || loaded.thumbUrl);
        const isSeries = loaded.itemType.toLowerCase() === 'series' ||
          loaded.mediaType.includes('剧') || loaded.seasonCount > 0;
        const isBoxSet = loaded.itemType.toLowerCase() === 'boxset' ||
          loaded.itemType.toLowerCase() === 'collectionfolder';
        if (isSeries) {
          this.seasons = await repo.fetchMediaServerSeasons(loaded.itemId, loaded.server);
          if (this.autoOpenFirstSeason && this.seasons.length > 0) {
            await this.openSeason(this.seasons[0]);
          }
        }
        if (isBoxSet) {
          this.boxsetItems = await repo.browseMediaServerLibrary(loaded.server, loaded.itemId, 0, 48);
        }
        this.similarItems = await repo.fetchMediaServerSimilar(loaded);
      }
    } else if (this.fallbackMedia) {
      this.onBackdropChanged(this.fallbackMedia.backdropUrl || this.fallbackMedia.posterUrl);
      this.isSubscribed = await repo.checkMediaSubscribed(this.fallbackMedia);
    }
    this.loading = false;
  }

  private async openSeason(season: MpMediaServerEpisode): Promise<void> {
    if (!this.detail) { return; }
    this.selectedSeason = season;
    this.loadingEpisodes = true;
    this.seasonEpisodes = await MoviePilotRepository.shared().fetchMediaServerSeasonEpisodes(
      this.detail.itemId,
      this.detail.server,
      season.itemId,
      season.seasonNumber
    );
    this.loadingEpisodes = false;
  }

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

  build() {
    if (this.selectedSeason && this.detail) {
      // 第二层：单季分集页
      Column({ space: 18 }) {
        Row({ space: 16 }) {
          TvPillButton({ label: '返回剧集', onTap: () => { this.selectedSeason = null; } })
          Column({ space: 2 }) {
            Text(`${this.detail.title}  ›  ${this.selectedSeason.title || `第 ${this.selectedSeason.seasonNumber || 1} 季`}`)
              .fontSize(24).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(1)
            Text(`共 ${this.seasonEpisodes.length} 集 · 遥控器确认键立即播放`)
              .fontSize(13).fontColor(TvColors.TEXT_SECONDARY)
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
                  ep.thumbUrl || ep.posterUrl || parent.backdropUrl
                );
              }
            })
          }
        }.width('100%')

        if (this.loadingEpisodes) {
          Column() { LoadingProgress().width(42).height(42).color(TvColors.ACCENT) }
            .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          Grid() {
            ForEach(this.seasonEpisodes, (ep: MpMediaServerEpisode) => {
              GridItem() {
                TvLandscapeCard({
                  title: ep.episodeNumber > 0 ? `第 ${ep.episodeNumber} 集 · ${ep.title}` : ep.title,
                  subtitle: ep.durationMs > 0 ? `${Math.round(ep.durationMs / 60000)} 分钟` : ep.overview,
                  imageUrl: ep.thumbUrl || ep.backdropUrl || ep.posterUrl || (this.detail ? this.detail.backdropUrl : ''),
                  cardWidth: 0,
                  onCardFocus: () => { this.onBackdropChanged(ep.thumbUrl || ep.backdropUrl || ''); },
                  onTap: () => {
                    const parent = this.detail!;
                    this.onPlayServerItem(
                      ep.itemId,
                      ep.server || parent.server,
                      `${parent.title} · ${ep.title}`,
                      ep.thumbUrl || ep.backdropUrl || parent.backdropUrl
                    );
                  }
                })
              }
            }, (ep: MpMediaServerEpisode) => ep.itemId)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(20)
          .rowsGap(20)
          .width('100%')
          .layoutWeight(1)
        }
      }
      .width('100%').height('100%')
      .padding({ left: 48, right: 48, top: 20, bottom: 28 })
    } else if (this.loading) {
      Column() { LoadingProgress().width(44).height(44).color(TvColors.ACCENT) }
        .width('100%').height('100%').justifyContent(FlexAlign.Center)
    } else {
      Scroll() {
        Column({ space: 26 }) {
          Row({ space: 12 }) {
            TvPillButton({ label: '返回', onTap: () => { this.onBack(); } })
            if (this.statusTip.length > 0) {
              TvMetaChip({ text: this.statusTip, highlight: true })
            }
          }.width('100%')

          Row({ space: 30 }) {
            if ((this.detail?.posterUrl || this.fallbackMedia?.posterUrl || '').length > 0) {
              MpRemoteImage({
                src: this.detail?.posterUrl || this.fallbackMedia?.posterUrl || '',
                imgWidth: 162,
                imgHeight: 243,
                imgRadius: 16,
                fit: ImageFit.Cover,
                placeholderColor: TvColors.DEEP_SURFACE
              })
                .width(162).height(243).borderRadius(16).clip(true)
                .border({ width: 1, color: TvColors.SPECULAR_RIM })
            }
            Column({ space: 12 }) {
              Text(this.detail?.title || this.fallbackMedia?.title || '媒体详情')
                .fontSize(32).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(2)

              Row({ space: 10 }) {
                if ((this.detail?.year || this.fallbackMedia?.year || '').length > 0) {
                  TvMetaChip({ text: this.detail?.year || this.fallbackMedia?.year || '' })
                }
                if ((this.detail?.rating || this.fallbackMedia?.vote || 0) > 0) {
                  TvMetaChip({
                    text: `★ ${(this.detail?.rating || this.fallbackMedia?.vote || 0).toFixed(1)}`,
                    highlight: true
                  })
                }
                if (this.detail && this.detail.durationMs > 0) {
                  TvMetaChip({ text: `${Math.round(this.detail.durationMs / 60000)} 分钟` })
                }
              }

              if ((this.detail?.overview || this.fallbackMedia?.overview || '').length > 0) {
                Text(this.detail?.overview || this.fallbackMedia?.overview || '')
                  .fontSize(14).lineHeight(21).fontColor(TvColors.TEXT_SECONDARY)
                  .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
              }

              Row({ space: 14 }) {
                if (this.detail) {
                  if (this.seasons.length > 0) {
                    TvPillButton({
                      label: `浏览分季（${this.seasons.length} 季）`,
                      primary: true,
                      onTap: () => { this.openSeason(this.seasons[0]).catch(() => {}); }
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
                  } else {
                    TvPillButton({
                      label: '立即播放',
                      primary: true,
                      onTap: () => {
                        const d = this.detail!;
                        this.onPlayServerItem(d.itemId, d.server, d.title, d.backdropUrl || d.posterUrl);
                      }
                    })
                  }
                  TvPillButton({
                    label: this.isFavorite ? '已收藏' : '收藏',
                    onTap: () => { this.toggleFavorite().catch(() => {}); }
                  })
                } else if (this.fallbackMedia) {
                  TvPillButton({
                    label: this.isSubscribed ? '取消订阅' : '添加订阅',
                    primary: !this.isSubscribed,
                    destructive: this.isSubscribed,
                    onTap: () => { this.toggleSubscribe().catch(() => {}); }
                  })
                }
              }.margin({ top: 4 })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(VerticalAlign.Bottom)

          // 分季 2:3 海报行
          if (this.seasons.length > 0) {
            Column({ space: 12 }) {
              Text(`分季（共 ${this.seasons.length} 季）`)
                .fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
              List({ space: 18 }) {
                ForEach(this.seasons, (s: MpMediaServerEpisode) => {
                  ListItem() {
                    TvPosterCard({
                      title: s.title || `第 ${s.seasonNumber || 1} 季`,
                      subtitle: s.childCount > 0 ? `共 ${s.childCount} 集` : '',
                      imageUrl: s.posterUrl || (this.detail ? this.detail.posterUrl : ''),
                      onCardFocus: () => { this.onBackdropChanged(s.backdropUrl || s.posterUrl || ''); },
                      onTap: () => { this.openSeason(s).catch(() => {}); }
                    })
                  }
                }, (s: MpMediaServerEpisode) => s.itemId)
              }
              .listDirection(Axis.Horizontal)
              .width('100%')
              .height(276)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          // 合集影片
          if (this.boxsetItems.length > 0) {
            Column({ space: 12 }) {
              Text(`合集影片（${this.boxsetItems.length}）`)
                .fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
              List({ space: 18 }) {
                ForEach(this.boxsetItems, (child: MpMediaItem) => {
                  ListItem() {
                    TvPosterCard({
                      title: child.title,
                      subtitle: child.year,
                      imageUrl: child.posterUrl || child.backdropUrl,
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
              .height(276)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          // 演职人员
          if (this.detail && this.detail.people.length > 0) {
            Column({ space: 12 }) {
              Text('演职人员').fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
              List({ space: 16 }) {
                ForEach(this.detail.people.slice(0, 14), (p: MpMediaServerPerson) => {
                  ListItem() {
                    Column({ space: 6 }) {
                      if (p.imageUrl && p.imageUrl.length > 0) {
                        MpRemoteImage({
                          src: p.imageUrl,
                          imgWidth: 78,
                          imgHeight: 78,
                          imgRadius: 39,
                          fit: ImageFit.Cover,
                          placeholderColor: TvColors.DEEP_SURFACE
                        })
                          .width(78).height(78).borderRadius(39).clip(true)
                          .border({ width: 1, color: TvColors.SPECULAR_RIM })
                      } else {
                        Image($r('app.media.brandmark'))
                          .width(78).height(78).borderRadius(39).objectFit(ImageFit.Cover)
                          .border({ width: 1, color: TvColors.SPECULAR_RIM })
                      }
                      Text(p.name).fontSize(12.5).fontColor(TvColors.TEXT_PRIMARY).maxLines(1)
                      if (p.role.length > 0) {
                        Text(p.role).fontSize(11).fontColor(TvColors.TEXT_MUTED).maxLines(1)
                      }
                    }.width(98).alignItems(HorizontalAlign.Center)
                  }
                }, (p: MpMediaServerPerson) => `${p.id}_${p.name}`)
              }
              .listDirection(Axis.Horizontal)
              .width('100%')
              .height(126)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          // 你可能喜欢
          if (this.similarItems.length > 0) {
            Column({ space: 12 }) {
              Text('你可能喜欢').fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
              List({ space: 18 }) {
                ForEach(this.similarItems, (sim: MpMediaItem) => {
                  ListItem() {
                    TvPosterCard({
                      title: sim.title,
                      subtitle: sim.year || sim.type,
                      imageUrl: sim.posterUrl || sim.backdropUrl,
                      badge: sim.vote > 0 ? `★ ${sim.vote.toFixed(1)}` : '',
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
              .height(276)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }
        }
        .width('100%')
        .padding({ left: 48, right: 48, top: 18, bottom: 48 })
      }
      .width('100%')
      .height('100%')
    }
  }
}
