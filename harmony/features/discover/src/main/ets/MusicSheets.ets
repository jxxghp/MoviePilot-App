import {
  MoviePilotRepository,
  MpMusicAlbum,
  MpMusicTrackItem,
  MpMusicAlbumDetail,
  MpMusicArtistDetail,
  MpMediaItem,
  MpMediaServerEpisode,
  MpSubscribeItem,
  MpRemoteImage
} from '@moviepilot/core_rust_bridge';
import { HarmonySubscribeEditorSheet } from '@moviepilot/subscribe';
import {
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyThemeColors,
  harmonyText,
  NativeAdaptivePill,
  mpPrimaryText,
  mpSecondaryText,
  mpOnAccentText,
  HarmonyDynamicLight
} from '@moviepilot/design_system';
import {
  HarmonyPlaybackRequest,
  HarmonyQueueItem,
  formatMediaDurationMs,
  buildPlaybackRequestFromStreamInfo
} from '@moviepilot/media_player';

/** 将有效的曲目秒数转为播放器统一时长格式。 */
function formatTrackDurationSec(sec: number): string {
  if (!Number.isFinite(sec) || sec <= 0) {
    return '';
  }
  return formatMediaDurationMs(Math.round(sec * 1000));
}

/**
 * 音乐专辑详情与歌手详情一体化半模态宿主（`bindSheet`）：
 * - 展示专辑封面、发行年份、曲目列表、「播放全部」与「订阅专辑 / 取消订阅」；
 * - 点击歌手胶囊可无缝深入「歌手详情」查看生平简介与代表专辑，点击任一专辑再次切回专辑曲目单；
 * - 仅对已核实的库内曲目提供点播和连播，纯资料专辑不显示播放入口。
 */
@Component
export struct MusicAlbumArtistSheetHost {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @State private libraryTracks: Map<number, MpMediaItem> = new Map<number, MpMediaItem>();
  private albumGeneration: number = 0;
  private albumOwner: number = -1;
  @Link visible: boolean;
  @Prop @Watch('onSeedChanged') seedAlbum: MpMusicAlbum | null = null;
  @Prop @Watch('onTriggerChanged') openTrigger: number = 0;

  @State private mode: 'album' | 'artist' = 'album';
  @State private loadingAlbum: boolean = false;
  @State private loadingArtist: boolean = false;
  @State private albumDetail: MpMusicAlbumDetail | null = null;
  @State private artistDetail: MpMusicArtistDetail | null = null;
  @State private isSubscribed: boolean = false;
  @State private mutatingSubscribe: boolean = false;
  @State private resolvingTrackIdx: number = -1;
  @State private statusTip: string = '';
  @State private activeSubscribeEditor: MpSubscribeItem | null = null;
  @State private showSubscribeEditorSheet: boolean = false;

  onPlayMedia: (req: HarmonyPlaybackRequest) => void = () => {};

  /** 首次挂载时处理父页面已打开的专辑。 */
  aboutToAppear(): void {
    this.onSeedChanged();
  }

  /** 页面销毁后终止所有在途专辑核验。 */
  aboutToDisappear(): void {
    this.albumGeneration++;
  }

  /** 专辑身份变化时清空上一张专辑的可播放状态。 */
  onSeedChanged(): void {
    if (this.visible && this.seedAlbum) { this.loadAlbumFromSeed(this.seedAlbum); }
  }

  /** 同一张专辑重新打开时重新核验入库状态。 */
  onTriggerChanged(): void {
    this.onSeedChanged();
  }

  /** 只接受当前弹窗、当前实例账号且音乐策略仍有效的响应。 */
  private albumCurrent(generation: number): boolean {
    return this.visible && generation === this.albumGeneration && MoviePilotRepository.isMusicEnabled() &&
      this.albumOwner === MoviePilotRepository.shared().settingsSessionGeneration();
  }

  /** 资料优先展示；订阅状态与真实入库状态独立获取，任何一项失败均不推断能播放。 */
  private async loadAlbumFromSeed(seed: MpMusicAlbum): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const generation = ++this.albumGeneration;
    this.albumOwner = repo.settingsSessionGeneration();
    this.mode = 'album';
    this.statusTip = '';
    this.resolvingTrackIdx = -1;
    this.albumDetail = null;
    this.libraryTracks = new Map<number, MpMediaItem>();
    this.isSubscribed = false;
    this.loadingAlbum = true;
    const albumId = (seed.albumId || seed.releaseId || seed.mediaId || seed.id).trim();
    const mediaSource = (seed.mediaSource || 'musicbrainz').trim();
    const current = (): boolean => this.albumCurrent(generation);
    try {
      const fetched = await repo.fetchMusicAlbumDetail(albumId, mediaSource);
      if (!current()) { return; }
      const detail: MpMusicAlbumDetail = fetched ?? {
        id: albumId, mediaId: seed.mediaId || albumId, releaseId: seed.releaseId || '',
        title: seed.title, artist: seed.artist, artistId: seed.artistId || '', albumType: 'Album',
        releaseDate: seed.year, year: seed.year, overview: '', coverUrl: seed.coverUrl,
        mediaSource: mediaSource, totalTracks: 0, tracks: []
      };
      if (!detail.coverUrl && seed.coverUrl) { detail.coverUrl = seed.coverUrl; }
      if (!detail.artist && seed.artist) { detail.artist = seed.artist; }
      this.albumDetail = detail;
      const matches = repo.fetchMusicAlbumMatches(detail, current).catch((): Map<number, MpMediaItem> => new Map<number, MpMediaItem>());
      const subscribed = await repo.checkMusicAlbumSubscribed(detail.mediaId || detail.id, detail.mediaSource || mediaSource)
        .catch((): boolean => false);
      if (!current()) { return; }
      this.isSubscribed = subscribed;
      this.loadingAlbum = false;
      const tracks = await matches;
      if (current()) { this.libraryTracks = tracks; }
    } catch {
      if (current()) { this.statusTip = '专辑详情加载失败，请稍后重试'; }
    } finally {
      if (current()) { this.loadingAlbum = false; }
    }
  }

  /** 打开关联歌手的资料和代表专辑。 */
  private async openArtistView(artistId: string, artistName: string, mediaSource: string): Promise<void> {
    const cleanId = artistId.trim();
    if (!cleanId) {
      this.statusTip = '当前专辑未关联歌手标识';
      return;
    }
    this.mode = 'artist';
    this.loadingArtist = true;
    this.statusTip = '';
    try {
      const detail = await MoviePilotRepository.shared().fetchMusicArtistDetail(cleanId, mediaSource || 'musicbrainz');
      if (detail) {
        this.artistDetail = detail;
      } else {
        this.artistDetail = {
          id: cleanId,
          name: artistName,
          country: '',
          lifeSpan: '',
          overview: '',
          imageUrl: '',
          mediaSource: mediaSource || 'musicbrainz',
          albums: []
        };
      }
    } catch {
      this.statusTip = '歌手详情加载失败';
    }
    this.loadingArtist = false;
  }

  /** 以专辑身份订阅或取消，规则读取失败仍保留订阅状态。 */
  private async handleToggleSubscribe(): Promise<void> {
    const detail = this.albumDetail;
    if (!detail || this.mutatingSubscribe) {
      return;
    }
    this.mutatingSubscribe = true;
    this.statusTip = '';
    const repo = MoviePilotRepository.shared();
    const targetId = detail.mediaId || detail.id;
    const src = detail.mediaSource || 'musicbrainz';
    try {
      if (this.isSubscribed) {
        const ok = await repo.unsubscribeMusicAlbum(targetId, src);
        if (ok) {
          this.isSubscribed = false;
          this.statusTip = '已取消专辑订阅';
        } else {
          this.statusTip = '取消订阅失败';
        }
      } else {
        const res = await repo.subscribeMusicAlbumWithId(detail);
        if (res.ok) {
          this.isSubscribed = true;
          this.statusTip = res.message || '已添加音乐专辑订阅';
          if (res.id > 0 && await repo.shouldShowEditDialogOnSubscribe('音乐')) {
            const loadedSub = await repo.fetchSubscriptionDetail(res.id);
            if (loadedSub !== null) {
              this.activeSubscribeEditor = loadedSub;
              this.showSubscribeEditorSheet = true;
            } else {
              this.statusTip = '已订阅，规则读取失败，请到我的订阅中编辑';
            }
          }
        } else {
          this.statusTip = res.message || '订阅专辑失败';
        }
      }
    } catch {
      this.statusTip = '订阅操作异常';
    }
    this.mutatingSubscribe = false;
  }

  /** 仅将已确认的库内条目按专辑曲序加入队列，保留实际服务器和条目 ID。 */
  private buildAlbumQueue(detail: MpMusicAlbumDetail): HarmonyQueueItem[] {
    const queue: HarmonyQueueItem[] = [];
    for (let i = 0; i < detail.tracks.length; i++) {
      const hit = this.libraryTracks.get(i);
      if (!hit || !hit.serverItemId) { continue; }
      const tr = detail.tracks[i];
      const artist = tr.artist || detail.artist;
      queue.push({
        itemId: hit.serverItemId, server: hit.serverName, title: tr.title,
        subtitle: hit.subtitle, artworkUrl: tr.coverUrl || detail.coverUrl,
        artist: artist, album: detail.title, mediaSource: tr.mediaSource || detail.mediaSource,
        mediaId: tr.mediaId || tr.id, trackNumber: tr.trackNumber > 0 ? tr.trackNumber : i + 1,
        durationMs: tr.durationSec > 0 ? Math.round(tr.durationSec * 1000) : 0
      });
    }
    return queue;
  }

  /** 点击订阅按钮时，已订阅态先弹出系统确认对话框防止误取消。 */
  private onSubscribeButtonTap(): void {
    const detail = this.albumDetail;
    if (!detail || this.mutatingSubscribe) {
      return;
    }
    if (!this.isSubscribed) {
      this.handleToggleSubscribe().catch(() => {});
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: harmonyText(this.locale, this.getUIContext(), '取消订阅专辑'),
        message: harmonyText(this.locale, this.getUIContext(), '确定取消订阅「%@」吗？取消后将不再自动追踪该专辑更新。', detail.title),
        autoCancel: true,
        primaryButton: {
          value: harmonyText(this.locale, this.getUIContext(), '保留'),
          action: () => {}
        },
        secondaryButton: {
          value: harmonyText(this.locale, this.getUIContext(), '取消订阅'),
          fontColor: '#E84855',
          action: () => {
            this.handleToggleSubscribe().catch(() => {});
          }
        }
      });
    } catch {
      this.handleToggleSubscribe().catch(() => {});
    }
  }

  /** 曲目清单完整且每首均在库中时返回 true（完整专辑匹配契约）。 */
  private canPlayAlbum(): boolean {
    const album = this.albumDetail;
    return album !== null && album.tracks.length > 0 && album.tracks.length >= album.totalTracks &&
      this.libraryTracks.size === album.tracks.length;
  }

  /** 只要专辑内至少匹配到一首库内曲目即可按序连播全部已匹配曲目。 */
  private canPlayMatchedTracks(): boolean {
    return this.albumDetail !== null && this.albumDetail.tracks.length > 0 && this.libraryTracks.size > 0;
  }

  /** 返回当前专辑中第一首已入库曲目的下标，无匹配返回 -1。 */
  private firstPlayableTrackIndex(): number {
    const album = this.albumDetail;
    if (!album) { return -1; }
    for (let i = 0; i < album.tracks.length; i++) {
      if (this.libraryTracks.has(i)) {
        return i;
      }
    }
    return -1;
  }

  /** 只在实际点击时按库内身份申请音频流；切换专辑、账号或关闭详情后丢弃旧回执。 */
  private async playAlbumTrackAt(index: number): Promise<void> {
    const detail = this.albumDetail;
    const hit = this.libraryTracks.get(index);
    const repo = MoviePilotRepository.shared();
    const generation = this.albumGeneration;
    if (!detail || !hit || !hit.serverItemId || this.resolvingTrackIdx !== -1 ||
      this.mode !== 'album' || !this.albumCurrent(generation)) { return; }
    const queue = this.buildAlbumQueue(detail);
    const position = queue.findIndex((item: HarmonyQueueItem) =>
      item.server === hit.serverName && item.itemId === hit.serverItemId);
    if (position < 0) { return; }
    this.resolvingTrackIdx = index;
    this.statusTip = '';
    try {
      const stream = await repo.fetchVideoStreamInfo(hit.serverItemId, hit.serverName);
      if (!this.albumCurrent(generation) || this.mode !== 'album') { return; }
      if (!stream || !stream.contentUrl || stream.mediaType !== 'audio') {
        this.statusTip = harmonyText(this.locale, this.getUIContext(), '播放暂不可用');
        return;
      }
      const item = queue[position];
      const request = buildPlaybackRequestFromStreamInfo(stream, item.title, item.subtitle ?? '', {
        queue: queue, queueIndex: position, overrideArtworkUrl: item.artworkUrl
      });
      this.visible = false;
      this.onPlayMedia(request);
    } catch {
      if (this.albumCurrent(generation)) { this.statusTip = harmonyText(this.locale, this.getUIContext(), '播放暂不可用'); }
    } finally {
      if (generation === this.albumGeneration) { this.resolvingTrackIdx = -1; }
    }
  }

  /** 资料与订阅入口始终可见，按实际库内匹配决定播放控件。 */
  @Builder
  private albumViewBuilder() {
    if (this.loadingAlbum) {
      Column({ space: 10 }) {
        LoadingProgress()
          .width(34)
          .height(34)
          .color(this.accentHex)
        Text('正在加载专辑曲目…')
          .fontSize(13)
          .fontColor(mpSecondaryText(this.isDark))
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.albumDetail) {
      Column({ space: 14 }) {
        // 专辑头部信息卡
        Row({ space: 14 }) {
          if (this.albumDetail.coverUrl.length > 0) {
            MpRemoteImage({
              src: this.albumDetail.coverUrl,
              imgWidth: 104,
              imgHeight: 104,
              imgRadius: 18,
              placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
            })
          } else {
            Stack() {
              SymbolGlyph($r('sys.symbol.music'))
                .fontSize(34)
                .fontColor([this.accentHex])
            }
            .width(104)
            .height(104)
            .borderRadius(18)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          }

          Column({ space: 7 }) {
            Text(this.albumDetail.title)
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            // 可点击进入歌手详情的歌手胶囊
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.person_fill'))
                .fontSize(13)
                .fontColor([this.accentHex])
              Text(this.albumDetail.artist || '未知歌手')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.accentHex)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.albumDetail.artistId.length > 0) {
                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(12)
                  .fontColor([this.accentHex])
              }
            }
            .padding({ left: 9, right: 9, top: 4, bottom: 4 })
            .borderRadius(12)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .onClick(() => {
              this.openArtistView(
                this.albumDetail?.artistId ?? '',
                this.albumDetail?.artist ?? '',
                this.albumDetail?.mediaSource ?? 'musicbrainz'
              );
            })

            Text(
              `${this.albumDetail.releaseDate || this.albumDetail.year || '音乐专辑'}` +
              `${this.albumDetail.tracks.length > 0 ? ' · ' + harmonyText(this.locale, this.getUIContext(), '共 %d 首', this.albumDetail.tracks.length) : ''}`
            )
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
              .maxLines(1)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding({ left: 18, right: 18 })

        // 主操作行：播放全部（支持部分入库按序连播） + 订阅切换
        Row({ space: 10 }) {
          if (this.canPlayMatchedTracks()) {
            Row({ space: 6 }) {
              if (this.resolvingTrackIdx !== -1 && this.resolvingTrackIdx === this.firstPlayableTrackIndex()) {
                LoadingProgress()
                  .width(16)
                  .height(16)
                  .color(mpOnAccentText(this.accentHex))
              } else {
                SymbolGlyph($r('sys.symbol.play_fill'))
                  .fontSize(16)
                  .fontColor([mpOnAccentText(this.accentHex)])
              }
              Text(this.canPlayAlbum()
                ? harmonyText(this.locale, this.getUIContext(), '播放全部')
                : harmonyText(this.locale, this.getUIContext(), '播放已入库 (%d)', this.libraryTracks.size))
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpOnAccentText(this.accentHex))
            }
            .layoutWeight(1)
            .height(42)
            .justifyContent(FlexAlign.Center)
            .borderRadius(21)
            .backgroundColor(this.accentHex)
            .accessibilityText(harmonyText(this.locale, this.getUIContext(), '播放全部已匹配曲目'))
            .onClick(() => {
              const firstIdx = this.firstPlayableTrackIndex();
              if (firstIdx >= 0) {
                this.playAlbumTrackAt(firstIdx).catch(() => {});
              }
            })
          }

          Row({ space: 6 }) {
            SymbolGlyph($r(this.isSubscribed ? 'sys.symbol.checkmark_circle_fill' : 'sys.symbol.plus_circle_fill'))
              .fontSize(16)
              .fontColor([this.isSubscribed ? '#34C759' : mpPrimaryText(this.isDark)])
            Text(harmonyText(this.locale, this.getUIContext(), this.isSubscribed ? '已订阅' : '订阅专辑'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isSubscribed ? '#34C759' : mpPrimaryText(this.isDark))
          }
          .padding({ left: 16, right: 16 })
          .height(42)
          .borderRadius(21)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .accessibilityText(harmonyText(this.locale, this.getUIContext(), this.isSubscribed ? '取消订阅专辑' : '订阅专辑'))
          .onClick(() => {
            this.onSubscribeButtonTap();
          })
        }
        .width('100%')
        .padding({ left: 18, right: 18 })

        if (this.statusTip.length > 0) {
          Text(this.statusTip)
            .fontSize(12)
            .fontColor(this.accentHex)
            .width('100%')
            .padding({ left: 18, right: 18 })
        }

        // 曲目列表
        if (this.albumDetail.tracks.length === 0) {
          Column({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.music'))
              .fontSize(30)
              .fontColor([mpSecondaryText(this.isDark)])
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 6 }) {
            ForEach(this.albumDetail.tracks, (tr: MpMusicTrackItem, idx: number) => {
              ListItem() {
                Row({ space: 12 }) {
                  Text(String(tr.trackNumber > 0 ? tr.trackNumber : (idx + 1)).padStart(2, '0'))
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpSecondaryText(this.isDark))
                    .width(26)

                  Column({ space: 2 }) {
                    Text(tr.title)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (tr.artist.length > 0) {
                      Text(tr.artist)
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  if (tr.durationSec > 0) {
                    Text(formatTrackDurationSec(tr.durationSec))
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                  }

                  if (this.resolvingTrackIdx === idx) {
                    LoadingProgress()
                      .width(18)
                      .height(18)
                      .color(this.accentHex)
                  } else if (this.libraryTracks.has(idx)) {
                    SymbolGlyph($r('sys.symbol.play_circle'))
                      .fontSize(20)
                      .fontColor([this.accentHex])
                  }
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .borderRadius(14)
                .backgroundColor(HarmonyThemeColors.card(this.isDark))
                .enabled(this.libraryTracks.has(idx))
                .accessibilityText(this.libraryTracks.has(idx) ? `播放曲目 ${tr.title}` : `曲目 ${tr.title}（未入库）`)
                .onClick(() => {
                  this.playAlbumTrackAt(idx).catch(() => {});
                })
              }
            }, (tr: MpMusicTrackItem, idx: number) => `trk_${idx}_${tr.id}_${tr.title}`)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16, bottom: 24 })
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  /** 展示歌手简介及可切换的专辑。 */
  @Builder
  private artistViewBuilder() {
    if (this.loadingArtist) {
      Column({ space: 10 }) {
        LoadingProgress()
          .width(34)
          .height(34)
          .color(this.accentHex)
        Text('正在加载歌手作品集…')
          .fontSize(13)
          .fontColor(mpSecondaryText(this.isDark))
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.artistDetail) {
      Scroll() {
        Column({ space: 16 }) {
          Row({ space: 14 }) {
            if (this.artistDetail.imageUrl.length > 0) {
              MpRemoteImage({
                src: this.artistDetail.imageUrl,
                imgWidth: 84,
                imgHeight: 84,
                imgRadius: 42,
                placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
              })
            } else {
              Stack() {
                SymbolGlyph($r('sys.symbol.person_fill'))
                  .fontSize(32)
                  .fontColor([this.accentHex])
              }
              .width(84)
              .height(84)
              .borderRadius(42)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            }

            Column({ space: 5 }) {
              Text(this.artistDetail.name)
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark))
              if (this.artistDetail.country.length > 0 || this.artistDetail.lifeSpan.length > 0) {
                Text(
                  `${this.artistDetail.country}${this.artistDetail.country && this.artistDetail.lifeSpan ? ' · ' : ''}${this.artistDetail.lifeSpan}`
                )
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
              }
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')

          if (this.artistDetail.overview.length > 0) {
            Text(this.artistDetail.overview)
              .fontSize(13)
              .lineHeight(19)
              .fontColor(mpSecondaryText(this.isDark))
              .width('100%')
          }

          Text('代表专辑')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .width('100%')

          if (this.artistDetail.albums.length === 0) {
            Text('暂无更多专辑记录')
              .fontSize(13)
              .fontColor(mpSecondaryText(this.isDark))
              .padding({ top: 12, bottom: 12 })
          } else {
            Grid() {
              ForEach(this.artistDetail.albums, (al: MpMusicAlbum) => {
                GridItem() {
                  Column({ space: 6 }) {
                    if (al.coverUrl.length > 0) {
                      MpRemoteImage({
                        src: al.coverUrl,
                        imgWidth: '100%',
                        imgAspectRatio: 1,
                        imgRadius: 14,
                        placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                      })
                    } else {
                      Stack() {
                        SymbolGlyph($r('sys.symbol.music'))
                          .fontSize(28)
                          .fontColor([this.accentHex])
                      }
                      .width('100%')
                      .aspectRatio(1)
                      .borderRadius(14)
                      .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    }
                    Text(al.title)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    if (al.year.length > 0) {
                      Text(al.year)
                        .fontSize(11)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(1)
                        .width('100%')
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    this.loadAlbumFromSeed(al).catch(() => {});
                  })
                }
              }, (al: MpMusicAlbum) => `art_al_${al.id}`)
            }
            .columnsTemplate('1fr 1fr 1fr')
            .columnsGap(10)
            .rowsGap(14)
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 18, right: 18, bottom: 28 })
      }
      .align(Alignment.Top)
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
  }

  /** 组合专辑和歌手资料，保持系统半模态导航。 */
  @Builder
  private sheetContentBuilder() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        if (this.mode === 'artist') {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.chevron_backward'))
              .fontSize(16)
              .fontColor([this.accentHex])
            Text('专辑')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.accentHex)
          }
          .padding({ left: 8, right: 10, top: 5, bottom: 5 })
          .borderRadius(14)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .onClick(() => {
            this.mode = 'album';
          })
        } else {
          Text(harmonyText(this.locale, this.getUIContext(), '音乐专辑'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
        }

        Blank()

        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(15)
            .fontColor([mpSecondaryText(this.isDark)])
        }
        .width(30)
        .height(30)
        .responseRegion({ x: -9, y: -9, width: 48, height: 48 })
        .borderRadius(15)
        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
        .accessibilityText('关闭')
        .onClick(() => {
          this.visible = false;
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 16, bottom: 4 })

      if (this.mode === 'artist') {
        this.artistViewBuilder()
      } else {
        this.albumViewBuilder()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(HarmonyThemeColors.overlayFallback(this.isDark))
  }

  /** 编辑当前专辑的订阅信息。 */
  @Builder
  private subscribeEditorSheetBuilder() {
    if (this.activeSubscribeEditor !== null) {
      HarmonySubscribeEditorSheet({
        item: this.activeSubscribeEditor,
        isDefaultRule: false,
        onDismiss: () => {
          this.showSubscribeEditorSheet = false;
          this.activeSubscribeEditor = null;
        },
        onSaved: (_updated: MpSubscribeItem, msg: string) => {
          this.statusTip = msg;
        },
        onDeleted: () => {
          this.isSubscribed = false;
          this.statusTip = '已取消专辑订阅';
        }
      })
    }
  }

  /** 挂载专辑资料和订阅编辑弹窗。 */
  build() {
    Column() {
      Blank()
        .width(0)
        .height(0)
        .bindSheet($$this.visible, this.sheetContentBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          showClose: false,
          onDisappear: () => { if (!this.visible) { this.albumGeneration++; } },
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))
      Blank()
        .width(0)
        .height(0)
        .bindSheet($$this.showSubscribeEditorSheet, this.subscribeEditorSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: [SheetSize.LARGE],
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))
    }
    .width(0)
    .height(0)
  }
}

/**
 * 全局搜索已入库剧集快捷选集播放半模态（`bindSheet`）：
 * - 拉取剧集各季与分集列表，点击任意单集直接起播并自动装载本季全集连播队列。
 */
@Component
export struct LibrarySeriesEpisodeSheetHost {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @Link visible: boolean;
  @Prop @Watch('onTargetChanged') seriesItem: MpMediaItem | null = null;
  @Prop @Watch('onTriggerChanged') openTrigger: number = 0;

  @State private loading: boolean = false;
  @State private seasons: MpMediaServerEpisode[] = [];
  @State private selectedSeasonIdx: number = 0;
  @State private episodes: MpMediaServerEpisode[] = [];
  @State private playingEpId: string = '';

  onPlayMedia: (req: HarmonyPlaybackRequest) => void = () => {};
  onOpenDetail: (item: MpMediaItem) => void = () => {};

  onTargetChanged(): void {
    if (this.visible && this.seriesItem) {
      this.loadSeasons(this.seriesItem);
    }
  }

  onTriggerChanged(): void {
    if (this.visible && this.seriesItem) {
      this.loadSeasons(this.seriesItem);
    }
  }

  private async loadSeasons(series: MpMediaItem): Promise<void> {
    const seriesId = (series.serverItemId || series.id).trim();
    const server = series.serverName.trim();
    if (!seriesId || !server) {
      return;
    }
    this.loading = true;
    this.seasons = [];
    this.episodes = [];
    this.selectedSeasonIdx = 0;
    const repo = MoviePilotRepository.shared();
    try {
      const sList = await repo.fetchMediaServerSeasons(seriesId, server);
      this.seasons = sList;
      if (sList.length > 0) {
        await this.loadSeasonEpisodes(seriesId, server, sList[0]);
      } else {
        this.episodes = await repo.fetchMediaServerSeasonEpisodes(seriesId, server, '', 1);
      }
    } catch {
      this.episodes = [];
    }
    this.loading = false;
  }

  private async loadSeasonEpisodes(seriesId: string, server: string, season: MpMediaServerEpisode): Promise<void> {
    this.loading = true;
    try {
      this.episodes = await MoviePilotRepository.shared().fetchMediaServerSeasonEpisodes(
        seriesId,
        server,
        season.itemId,
        season.seasonNumber >= 0 ? season.seasonNumber : -1
      );
    } catch {
      this.episodes = [];
    }
    this.loading = false;
  }

  private async playEpisodeAt(idx: number): Promise<void> {
    if (idx < 0 || idx >= this.episodes.length || this.playingEpId.length > 0) {
      return;
    }
    const ep = this.episodes[idx];
    const srv = ep.server || (this.seriesItem?.serverName ?? '');
    this.playingEpId = ep.itemId;
    const stream = await MoviePilotRepository.shared().fetchVideoStreamInfo(ep.itemId, srv);
    this.playingEpId = '';
    if (!stream || stream.contentUrl.length === 0) {
      return;
    }
    const queue: HarmonyQueueItem[] = [];
    for (let i = 0; i < this.episodes.length; i++) {
      const e = this.episodes[i];
      const epTag = e.episodeNumber > 0 ? `E${String(e.episodeNumber).padStart(2, '0')} · ` : '';
      queue.push({
        itemId: e.itemId,
        title: `${epTag}${e.title}`,
        subtitle: this.seriesItem?.title ?? e.seriesName,
        server: e.server || srv,
        artworkUrl: e.thumbUrl || e.posterUrl,
        durationMs: e.durationMs,
        resumePositionMs: e.resumePositionMs
      });
    }
    const epPrefix = ep.episodeNumber > 0 ? `E${String(ep.episodeNumber).padStart(2, '0')} · ` : '';
    this.visible = false;
    this.onPlayMedia(buildPlaybackRequestFromStreamInfo(
      stream,
      `${epPrefix}${ep.title}`,
      this.seriesItem?.title ?? srv,
      {
        queue: queue,
        queueIndex: idx,
        overrideResumeMs: ep.resumePositionMs,
        overrideArtworkUrl: ep.thumbUrl || ep.posterUrl
      }
    ));
  }

  @Builder
  private sheetContentBuilder() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.seriesItem?.title ?? '选集播放')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('选择单集直接进入影院连播')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.seriesItem) {
          Text('完整详情')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.accentHex)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(12)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .onClick(() => {
              const target = this.seriesItem;
              this.visible = false;
              if (target) {
                this.onOpenDetail(target);
              }
            })
        }

        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(15)
            .fontColor([mpSecondaryText(this.isDark)])
        }
        .width(30)
        .height(30)
        .responseRegion({ x: -9, y: -9, width: 48, height: 48 })
        .borderRadius(15)
        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
        .accessibilityText('关闭')
        .onClick(() => {
          this.visible = false;
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 16 })

      if (this.seasons.length > 1) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.seasons, (s: MpMediaServerEpisode, idx: number) => {
              NativeAdaptivePill({
                title: s.title || `第 ${s.seasonNumber} 季`,
                selected: this.selectedSeasonIdx === idx,
                onTap: () => {
                  this.selectedSeasonIdx = idx;
                  if (this.seriesItem) {
                    this.loadSeasonEpisodes(
                      this.seriesItem.serverItemId || this.seriesItem.id,
                      this.seriesItem.serverName,
                      s
                    ).catch(() => {});
                  }
                }
              })
            }, (s: MpMediaServerEpisode) => `sea_${s.itemId}`)
          }
          .padding({ left: 18, right: 18 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      if (this.loading) {
        Column({ space: 8 }) {
          LoadingProgress()
            .width(32)
            .height(32)
            .color(this.accentHex)
          Text('正在读取剧集列表…')
            .fontSize(13)
            .fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.episodes.length === 0) {
        Column({ space: 8 }) {
          Text('未查询到可播放单集')
            .fontSize(14)
            .fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 8 }) {
          ForEach(this.episodes, (ep: MpMediaServerEpisode, idx: number) => {
            ListItem() {
              Row({ space: 12 }) {
                Text(ep.episodeNumber > 0 ? `E${String(ep.episodeNumber).padStart(2, '0')}` : String(idx + 1))
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.accentHex)
                  .width(34)

                Column({ space: 2 }) {
                  Text(ep.title)
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (ep.durationMs > 0 || ep.resumePositionMs > 30000) {
                    Text(
                      `${ep.durationMs > 0 ? formatMediaDurationMs(ep.durationMs) : ''}` +
                      `${ep.resumePositionMs > 30000 ? ' · 已看至 ' + formatMediaDurationMs(ep.resumePositionMs) : ''}`
                    )
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (this.playingEpId === ep.itemId) {
                  LoadingProgress()
                    .width(18)
                    .height(18)
                    .color(this.accentHex)
                } else {
                  SymbolGlyph($r('sys.symbol.play_circle_fill'))
                    .fontSize(22)
                    .fontColor([this.accentHex])
                }
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 11, bottom: 11 })
              .borderRadius(14)
              .backgroundColor(HarmonyThemeColors.card(this.isDark))
              .accessibilityText(`播放第 ${ep.episodeNumber > 0 ? ep.episodeNumber : (idx + 1)} 集 ${ep.title}`)
              .onClick(() => {
                this.playEpisodeAt(idx).catch(() => {});
              })
            }
          }, (ep: MpMediaServerEpisode) => `ep_${ep.itemId}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 24 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(HarmonyThemeColors.overlayFallback(this.isDark))
  }

  build() {
    Stack()
      .width(0)
      .height(0)
      .bindSheet($$this.visible, this.sheetContentBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
  }
}
