import {
  MoviePilotRepository,
  MpCalendarEpisodeItem,
  MpMediaItem,
  MpMediaServerLibrary,
  MpMusicAlbum,
  MpSubscribeItem
} from '@moviepilot/core_rust_bridge';
import {
  TvActionSheetOverlay,
  TvCinematicBackdrop,
  TvColors,
  TvLandscapeCard,
  TvMetaChip,
  TvPillButton,
  TvPosterCard,
  TvSheetActionItem
} from '../tv/TvComponents';
import { TvConnectView, TvProfileView } from '../tv/TvConnectAndProfileViews';
import { TvMediaDetailView } from '../tv/TvMediaDetailView';
import { TvPlaybackSpec, TvPlayerView } from '../tv/TvPlayerView';

interface TvDetailRoute {
  itemId: string;
  server: string;
  fallbackMedia: MpMediaItem | null;
  autoOpenFirstSeason?: boolean;
}

/**
 * MoviePilot 鸿蒙智慧屏主页面（对标 Apple TV TVMainShellView & Android TV TvMainShell）：
 * 顶部悬浮毛玻璃胶囊导航（首页 / 媒体库 / 订阅 / 日历 / 音乐 / 搜索）+ 全屏实时羽化海报背景 + 三层媒体详情 + 4K 硬件解码与全屏音乐歌词。
 */
@Entry
@Component
struct TvIndex {
  @State private authenticated: boolean = false;
  @State private showConnect: boolean = false;
  @State private userName: string = 'admin';
  @State private serverUrl: string = '';

  @State private activeTab: string = 'home'; // home | library | subscribe | calendar | music | search
  @State private backdropUrl: string = '';
  @State private showProfile: boolean = false;
  @State private detailRoute: TvDetailRoute | null = null;
  @State private playerSpec: TvPlaybackSpec | null = null;
  @State private pendingSubModal: MpSubscribeItem | null = null;

  // 首页数据
  @State private loadingHome: boolean = true;
  @State private heroMedia: MpMediaItem | null = null;
  @State private continueWatching: MpMediaItem[] = [];
  @State private latestItems: MpMediaItem[] = [];
  @State private favoriteItems: MpMediaItem[] = [];
  @State private subscriptions: MpSubscribeItem[] = [];

  // 媒体库
  @State private libraries: MpMediaServerLibrary[] = [];
  @State private selectedLibId: string = '';
  @State private selectedLibServer: string = '';
  @State private libraryItems: MpMediaItem[] = [];
  @State private loadingLib: boolean = false;

  // 订阅筛选 & 日历
  @State private subFilter: string = '全部';
  @State private calendarItems: MpCalendarEpisodeItem[] = [];
  @State private calendarDates: string[] = [];
  @State private selectedCalDate: string = '';

  // 音乐 & 搜索
  @State private musicMode: string = 'discover';
  @State private musicLibraryItems: MpMediaItem[] = [];
  @State private musicAlbums: MpMusicAlbum[] = [];
  @State private searchQuery: string = '';
  @State private searchResults: MpMediaItem[] = [];
  @State private searching: boolean = false;

  private readonly navTabs: string[] = ['home', 'library', 'subscribe', 'calendar', 'music', 'search'];
  private readonly navLabels: Record<string, string> = {
    'home': '首页',
    'library': '媒体库',
    'subscribe': '订阅',
    'calendar': '日历',
    'music': '音乐',
    'search': '搜索'
  };

  aboutToAppear(): void {
    this.bootstrap().catch(() => {});
  }

  onBackPress(): boolean {
    if (this.playerSpec) {
      this.playerSpec = null;
      return true;
    }
    if (this.pendingSubModal) {
      this.pendingSubModal = null;
      return true;
    }
    if (this.detailRoute) {
      this.detailRoute = null;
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
    return false;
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

    if (launchTab.length > 0 && this.navTabs.includes(launchTab)) {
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

  private async loadAllContent(): Promise<void> {
    this.loadingHome = true;
    const repo = MoviePilotRepository.shared();
    const results = await Promise.all([
      repo.fetchContinueWatching().catch((): MpMediaItem[] => []),
      repo.fetchMediaServerLatest().catch((): MpMediaItem[] => []),
      repo.fetchMediaServerFavorites(20, 1).catch((): MpMediaItem[] => []),
      repo.fetchSubscriptions().catch((): MpSubscribeItem[] => []),
      repo.fetchMediaServerLibraries().catch((): MpMediaServerLibrary[] => []),
      repo.fetchMusicFeed('douban', 1).catch((): MpMusicAlbum[] => [])
    ]);
    this.continueWatching = results[0];
    this.latestItems = results[1];
    this.favoriteItems = results[2];
    this.subscriptions = results[3];
    const allLibs = results[4];
    this.libraries = allLibs.filter((l: MpMediaServerLibrary) => l.type.toLowerCase() !== 'music');
    this.musicAlbums = results[5];

    const firstHero = this.latestItems.length > 0 ? this.latestItems[0]
      : (this.favoriteItems.length > 0 ? this.favoriteItems[0] : null);
    this.heroMedia = firstHero;
    if (firstHero) {
      this.backdropUrl = firstHero.backdropUrl || firstHero.posterUrl;
    } else if (this.continueWatching.length > 0) {
      this.backdropUrl = this.continueWatching[0].backdropUrl || this.continueWatching[0].posterUrl;
    }

    if (this.libraries.length > 0) {
      this.selectedLibId = this.libraries[0].id;
      this.selectedLibServer = this.libraries[0].serverName;
      await this.loadLibraryPage(this.libraries[0].serverName, this.libraries[0].id);
    }

    const musicLib = allLibs.find((l: MpMediaServerLibrary) => l.type.toLowerCase() === 'music');
    if (musicLib) {
      this.musicLibraryItems = await repo.browseMediaServerLibrary(musicLib.serverName, musicLib.id, 0, 36)
        .catch((): MpMediaItem[] => []);
      if (this.musicLibraryItems.length > 0) {
        this.musicMode = 'library';
      }
    }

    // 加载未来 30 天追剧日历
    const now = new Date();
    const end = new Date(now.getTime() + 30 * 86400 * 1000);
    const fmt = (d: Date): string => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    this.calendarItems = await repo.fetchSubscribeCalendar(fmt(now), fmt(end)).catch((): MpCalendarEpisodeItem[] => []);
    const dateSet: string[] = [];
    for (let i = 0; i < this.calendarItems.length; i++) {
      const dt = this.calendarItems[i].airDate;
      if (dt.length > 0 && !dateSet.includes(dt)) { dateSet.push(dt); }
    }
    dateSet.sort();
    this.calendarDates = dateSet;
    this.selectedCalDate = dateSet.length > 0 ? dateSet[0] : '';

    this.loadingHome = false;
  }

  private async loadLibraryPage(serverName: string, libId: string): Promise<void> {
    this.loadingLib = true;
    this.libraryItems = await MoviePilotRepository.shared()
      .browseMediaServerLibrary(serverName, libId, 0, 48)
      .catch((): MpMediaItem[] => []);
    if (this.libraryItems.length > 0 && this.activeTab === 'library') {
      this.backdropUrl = this.libraryItems[0].backdropUrl || this.libraryItems[0].posterUrl;
    }
    this.loadingLib = false;
  }

  private async playServerVideo(itemId: string, server: string, title: string, poster: string): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const detail = await repo.fetchMediaServerDetail(itemId, server);
    const url = detail && detail.playUrl.length > 0 ? detail.playUrl : '';
    if (url.length === 0) { return; }
    this.playerSpec = {
      url: url,
      title: detail ? (detail.title || title) : title,
      subtitle: detail ? detail.seriesName : '',
      artworkUrl: poster,
      isAudio: false,
      lyricsLrc: '',
      headers: {},
      itemId: itemId,
      server: server,
      resumePositionMs: detail ? detail.resumePositionMs : 0
    };
  }

  private async playMusic(title: string, artist: string, album: string, cover: string): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const stream = await repo.fetchMusicStreamInfo(title, artist, album);
    if (!stream || !stream.contentUrl) { return; }
    let lrc = '';
    if (stream.lyricsUrl && stream.lyricsUrl.length > 0) {
      lrc = await repo.fetchSubtitleOrLyricsText(stream.lyricsUrl, true).catch((): string => '');
    }
    this.playerSpec = {
      url: stream.contentUrl,
      title: title,
      subtitle: artist,
      artworkUrl: cover,
      isAudio: true,
      lyricsLrc: lrc,
      headers: {},
      itemId: '',
      server: '',
      resumePositionMs: 0
    };
  }

  private async runSearch(keyword: string): Promise<void> {
    const clean = keyword.trim();
    if (clean.length === 0) { return; }
    this.searchQuery = clean;
    this.searching = true;
    this.searchResults = await MoviePilotRepository.shared().searchMedia(clean).catch((): MpMediaItem[] => []);
    if (this.searchResults.length > 0) {
      this.backdropUrl = this.searchResults[0].backdropUrl || this.searchResults[0].posterUrl;
    }
    this.searching = false;
  }

  private filteredSubscriptions(): MpSubscribeItem[] {
    if (this.subFilter === '电影') {
      return this.subscriptions.filter((s: MpSubscribeItem) => s.type === '电影');
    }
    if (this.subFilter === '电视剧') {
      return this.subscriptions.filter((s: MpSubscribeItem) => s.type !== '电影');
    }
    return this.subscriptions;
  }

  private activeCalendarItems(): MpCalendarEpisodeItem[] {
    if (this.selectedCalDate.length === 0) { return this.calendarItems; }
    return this.calendarItems.filter((c: MpCalendarEpisodeItem) => c.airDate === this.selectedCalDate);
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

  @Builder
  private topNavigationBar() {
    Row() {
      Row({ space: 10 }) {
        Image($r('app.media.brandmark')).width(32).height(32).borderRadius(8)
        Text('MoviePilot')
          .fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
      }

      Blank()

      Row({ space: 4 }) {
        ForEach(this.navTabs, (tab: string) => {
          TvPillButton({
            label: this.navLabels[tab] || tab,
            selected: this.activeTab === tab,
            ghost: true,
            onTap: () => { this.activeTab = tab; }
          })
        }, (tab: string) => tab)
      }
      .padding({ left: 6, right: 6, top: 4, bottom: 4 })
      .borderRadius(999)
      .backgroundColor(TvColors.GLASS_CAPSULE)
      .border({ width: 1, color: TvColors.SPECULAR_RIM })

      Blank()

      TvPillButton({
        label: this.userName || '成员',
        onTap: () => { this.showProfile = true; }
      })
    }
    .width('100%')
    .padding({ left: 44, right: 44, top: 18, bottom: 14 })
  }

  @Builder
  private homeContent() {
    if (this.loadingHome && this.latestItems.length === 0 && this.continueWatching.length === 0) {
      Column() { LoadingProgress().width(44).height(44).color(TvColors.ACCENT) }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else {
      Scroll() {
        Column({ space: 26 }) {
          if (this.heroMedia) {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                if (this.heroMedia.type.length > 0) { TvMetaChip({ text: this.heroMedia.type }) }
                if (this.heroMedia.year.length > 0) { TvMetaChip({ text: this.heroMedia.year }) }
                if (this.heroMedia.vote > 0) { TvMetaChip({ text: `★ ${this.heroMedia.vote.toFixed(1)}`, highlight: true }) }
                if (this.heroMedia.serverName.length > 0) { TvMetaChip({ text: this.heroMedia.serverName }) }
              }
              Text(this.heroMedia.title)
                .fontSize(34).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(2)
                .constraintSize({ maxWidth: 680 })
              if (this.heroMedia.overview.length > 0) {
                Text(this.heroMedia.overview)
                  .fontSize(14).lineHeight(20).fontColor(TvColors.TEXT_SECONDARY)
                  .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 620 })
              }
              Row({ space: 12 }) {
                if (this.heroMedia.id.length > 0 && this.heroMedia.inLibrary) {
                  TvPillButton({
                    label: '立即播放',
                    primary: true,
                    onTap: () => {
                      const h = this.heroMedia!;
                      this.playServerVideo(h.id, h.serverName, h.title, h.posterUrl || h.backdropUrl).catch(() => {});
                    }
                  })
                }
                TvPillButton({
                  label: '查看详情',
                  onTap: () => {
                    const h = this.heroMedia!;
                    this.detailRoute = {
                      itemId: h.inLibrary ? h.id : '',
                      server: h.serverName,
                      fallbackMedia: h
                    };
                  }
                })
              }.margin({ top: 4 })
            }
            .width('100%')
            .padding({ left: 48, right: 48, top: 8, bottom: 4 })
            .alignItems(HorizontalAlign.Start)
          }

          if (this.continueWatching.length > 0) {
            Column({ space: 12 }) {
              Text('继续观看').fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                .padding({ left: 48 })
              List({ space: 18 }) {
                ForEach(this.continueWatching, (cw: MpMediaItem) => {
                  ListItem() {
                    TvLandscapeCard({
                      title: cw.title,
                      subtitle: cw.subtitle || cw.serverName,
                      imageUrl: cw.backdropUrl || cw.posterUrl,
                      badge: cw.percent > 0 && cw.percent < 100 ? `${cw.percent}%` : '',
                      progress: cw.percent,
                      onCardFocus: () => { this.backdropUrl = cw.backdropUrl || cw.posterUrl; },
                      onTap: () => {
                        this.detailRoute = { itemId: cw.id, server: cw.serverName, fallbackMedia: cw };
                      }
                    })
                  }
                }, (cw: MpMediaItem) => `${cw.serverName}_${cw.id}`)
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .width('100%')
              .height(212)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          if (this.latestItems.length > 0) {
            Column({ space: 12 }) {
              Text('最近入库').fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                .padding({ left: 48 })
              List({ space: 18 }) {
                ForEach(this.latestItems, (item: MpMediaItem) => {
                  ListItem() {
                    TvPosterCard({
                      title: item.title,
                      subtitle: item.year || item.serverName,
                      imageUrl: item.posterUrl || item.backdropUrl,
                      badge: item.vote > 0 ? `★ ${item.vote.toFixed(1)}` : '',
                      onCardFocus: () => {
                        this.heroMedia = item;
                        this.backdropUrl = item.backdropUrl || item.posterUrl;
                      },
                      onTap: () => {
                        this.detailRoute = { itemId: item.id, server: item.serverName, fallbackMedia: item };
                      }
                    })
                  }
                }, (item: MpMediaItem) => `latest_${item.id}_${item.title}`)
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .width('100%')
              .height(276)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          if (this.favoriteItems.length > 0) {
            Column({ space: 12 }) {
              Text('我的收藏').fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                .padding({ left: 48 })
              List({ space: 18 }) {
                ForEach(this.favoriteItems, (item: MpMediaItem) => {
                  ListItem() {
                    TvPosterCard({
                      title: item.title,
                      subtitle: item.year || item.type,
                      imageUrl: item.posterUrl || item.backdropUrl,
                      onCardFocus: () => {
                        this.heroMedia = item;
                        this.backdropUrl = item.backdropUrl || item.posterUrl;
                      },
                      onTap: () => {
                        this.detailRoute = { itemId: item.id, server: item.serverName, fallbackMedia: item };
                      }
                    })
                  }
                }, (item: MpMediaItem) => `fav_${item.id}_${item.title}`)
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .width('100%')
              .height(276)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }

          if (this.subscriptions.length > 0) {
            Column({ space: 12 }) {
              Text('正在追剧').fontSize(19).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
                .padding({ left: 48 })
              List({ space: 18 }) {
                ForEach(this.subscriptions.slice(0, 18), (sub: MpSubscribeItem) => {
                  ListItem() {
                    TvPosterCard({
                      title: sub.name,
                      subtitle: sub.year || sub.type,
                      imageUrl: sub.posterUrl || sub.backdropUrl,
                      badge: sub.totalEpisode > 0 ? `${Math.max(0, sub.totalEpisode - sub.lackEpisode)}/${sub.totalEpisode}` : sub.type,
                      onCardFocus: () => { this.backdropUrl = sub.backdropUrl || sub.posterUrl; },
                      onTap: () => { this.pendingSubModal = sub; }
                    })
                  }
                }, (sub: MpSubscribeItem) => `sub_${sub.id}`)
              }
              .listDirection(Axis.Horizontal)
              .contentStartOffset(48)
              .contentEndOffset(48)
              .width('100%')
              .height(276)
            }.alignItems(HorizontalAlign.Start).width('100%')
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
  private libraryContent() {
    Column({ space: 14 }) {
      if (this.libraries.length > 0) {
        List({ space: 10 }) {
          ForEach(this.libraries, (lib: MpMediaServerLibrary) => {
            ListItem() {
              TvPillButton({
                label: lib.itemCount && lib.itemCount > 0 ? `${lib.name} (${lib.itemCount})` : lib.name,
                selected: this.selectedLibId === lib.id && this.selectedLibServer === lib.serverName,
                onTap: () => {
                  this.selectedLibId = lib.id;
                  this.selectedLibServer = lib.serverName;
                  this.loadLibraryPage(lib.serverName, lib.id).catch(() => {});
                }
              })
            }
          }, (lib: MpMediaServerLibrary) => `${lib.serverName}_${lib.id}`)
        }
        .listDirection(Axis.Horizontal)
        .contentStartOffset(48)
        .contentEndOffset(48)
        .width('100%')
        .height(48)
      }

      if (this.loadingLib && this.libraryItems.length === 0) {
        Column() { LoadingProgress().width(42).height(42).color(TvColors.ACCENT) }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          ForEach(this.libraryItems, (item: MpMediaItem) => {
            GridItem() {
              TvPosterCard({
                title: item.title,
                subtitle: item.year || item.type,
                imageUrl: item.posterUrl || item.backdropUrl,
                cardWidth: 0,
                onCardFocus: () => { this.backdropUrl = item.backdropUrl || item.posterUrl; },
                onTap: () => {
                  this.detailRoute = { itemId: item.id, server: item.serverName || this.selectedLibServer, fallbackMedia: item };
                }
              })
            }
          }, (item: MpMediaItem) => `lib_${item.id}_${item.title}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
        .columnsGap(18)
        .rowsGap(24)
        .padding({ left: 48, right: 48, bottom: 36 })
        .width('100%')
        .layoutWeight(1)
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private subscribeContent() {
    Column({ space: 14 }) {
      Row({ space: 10 }) {
        ForEach(['全部', '电影', '电视剧'], (f: string) => {
          TvPillButton({
            label: f,
            selected: this.subFilter === f,
            onTap: () => { this.subFilter = f; }
          })
        }, (f: string) => f)
      }.width('100%').padding({ left: 48, right: 48 })

      Grid() {
        ForEach(this.filteredSubscriptions(), (sub: MpSubscribeItem) => {
          GridItem() {
            TvPosterCard({
              title: sub.name,
              subtitle: sub.year || sub.type,
              imageUrl: sub.posterUrl || sub.backdropUrl,
              badge: sub.totalEpisode > 0 ? `${Math.max(0, sub.totalEpisode - sub.lackEpisode)}/${sub.totalEpisode}` : sub.type,
              cardWidth: 0,
              onCardFocus: () => { this.backdropUrl = sub.backdropUrl || sub.posterUrl; },
              onTap: () => { this.pendingSubModal = sub; }
            })
          }
        }, (sub: MpSubscribeItem) => `subgrid_${sub.id}`)
      }
      .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
      .columnsGap(18)
      .rowsGap(24)
      .padding({ left: 48, right: 48, bottom: 36 })
      .width('100%')
      .layoutWeight(1)
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private calendarContent() {
    Column({ space: 14 }) {
      if (this.calendarDates.length > 0) {
        List({ space: 10 }) {
          ListItem() {
            TvPillButton({
              label: `全部 (${this.calendarItems.length})`,
              selected: this.selectedCalDate === '',
              onTap: () => { this.selectedCalDate = ''; }
            })
          }
          ForEach(this.calendarDates, (dt: string) => {
            ListItem() {
              TvPillButton({
                label: dt,
                selected: this.selectedCalDate === dt,
                onTap: () => { this.selectedCalDate = dt; }
              })
            }
          }, (dt: string) => dt)
        }
        .listDirection(Axis.Horizontal)
        .contentStartOffset(48)
        .contentEndOffset(48)
        .width('100%')
        .height(48)
      }

      Grid() {
        ForEach(this.activeCalendarItems(), (entry: MpCalendarEpisodeItem) => {
          GridItem() {
            TvPosterCard({
              title: entry.subscription.name,
              subtitle: entry.episodeTitle || entry.airDate,
              imageUrl: entry.subscription.posterUrl || entry.subscription.backdropUrl,
              badge: entry.episodeNumber > 0 ? `E${entry.episodeNumber}` : entry.airDate.substring(5),
              cardWidth: 0,
              onCardFocus: () => { this.backdropUrl = entry.subscription.backdropUrl || entry.subscription.posterUrl; },
              onTap: () => {
                this.detailRoute = { itemId: '', server: '', fallbackMedia: this.subToMediaItem(entry.subscription) };
              }
            })
          }
        }, (entry: MpCalendarEpisodeItem) => entry.id)
      }
      .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
      .columnsGap(18)
      .rowsGap(24)
      .padding({ left: 48, right: 48, bottom: 36 })
      .width('100%')
      .layoutWeight(1)
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private musicContent() {
    Column({ space: 14 }) {
      Row({ space: 10 }) {
        TvPillButton({
          label: `媒体库音乐 (${this.musicLibraryItems.length})`,
          selected: this.musicMode === 'library',
          onTap: () => { this.musicMode = 'library'; }
        })
        TvPillButton({
          label: `热门专辑 (${this.musicAlbums.length})`,
          selected: this.musicMode === 'discover',
          onTap: () => { this.musicMode = 'discover'; }
        })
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
                onTap: () => { this.playMusic(item.title, item.subtitle, item.title, item.posterUrl).catch(() => {}); }
              })
            }
          }, (item: MpMediaItem) => `mlib_${item.id}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
        .columnsGap(18)
        .rowsGap(24)
        .padding({ left: 48, right: 48, bottom: 36 })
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
                badge: album.rating > 0 ? `★ ${album.rating.toFixed(1)}` : '',
                cardWidth: 0,
                aspectRatioVal: 1.0,
                onCardFocus: () => { this.backdropUrl = album.coverUrl; },
                onTap: () => { this.playMusic(album.title, album.artist, album.title, album.coverUrl).catch(() => {}); }
              })
            }
          }, (album: MpMusicAlbum) => `malb_${album.id}_${album.title}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
        .columnsGap(18)
        .rowsGap(24)
        .padding({ left: 48, right: 48, bottom: 36 })
        .width('100%')
        .layoutWeight(1)
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private searchContent() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        TextInput({ placeholder: '输入片名、剧集名或关键字…', text: this.searchQuery })
          .layoutWeight(1).height(46).fontColor('#FFFFFF').placeholderColor(TvColors.TEXT_MUTED)
          .backgroundColor(TvColors.GLASS_FILL).borderRadius(14)
          .onChange((v: string) => { this.searchQuery = v; })
          .onSubmit(() => { this.runSearch(this.searchQuery).catch(() => {}); })
        TvPillButton({
          label: this.searching ? '搜索中…' : '搜索',
          primary: true,
          onTap: () => { this.runSearch(this.searchQuery).catch(() => {}); }
        })
      }.width('100%').padding({ left: 48, right: 48 })

      Row({ space: 10 }) {
        ForEach(['科幻', '悬疑', '动画', '纪录片', '高分电影', '热门剧集'], (kw: string) => {
          TvPillButton({ label: kw, onTap: () => { this.runSearch(kw).catch(() => {}); } })
        }, (kw: string) => kw)
      }.width('100%').padding({ left: 48, right: 48 })

      if (this.searching) {
        Column() { LoadingProgress().width(42).height(42).color(TvColors.ACCENT) }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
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
                  this.detailRoute = { itemId: item.inLibrary ? item.id : '', server: item.serverName, fallbackMedia: item };
                }
              })
            }
          }, (item: MpMediaItem) => `srch_${item.source}_${item.id}_${item.title}`)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
        .columnsGap(18)
        .rowsGap(24)
        .padding({ left: 48, right: 48, bottom: 36 })
        .width('100%')
        .layoutWeight(1)
      }
    }.width('100%').layoutWeight(1)
  }

  build() {
    Stack() {
      TvCinematicBackdrop({ imageUrl: this.backdropUrl })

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
        TvMediaDetailView({
          itemId: this.detailRoute.itemId,
          server: this.detailRoute.server,
          autoOpenFirstSeason: this.detailRoute.autoOpenFirstSeason === true,
          fallbackMedia: this.detailRoute.fallbackMedia,
          onBackdropChanged: (url: string) => { this.backdropUrl = url; },
          onBack: () => { this.detailRoute = null; },
          onOpenServerItem: (id: string, srv: string, title: string, poster: string) => {
            this.detailRoute = { itemId: id, server: srv, fallbackMedia: null };
            if (poster.length > 0) { this.backdropUrl = poster; }
          },
          onOpenMedia: (m: MpMediaItem) => {
            this.detailRoute = { itemId: m.inLibrary ? m.id : '', server: m.serverName, fallbackMedia: m };
          },
          onPlayServerItem: (id: string, srv: string, title: string, poster: string) => {
            this.playServerVideo(id, srv, title, poster).catch(() => {});
          }
        })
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
            MoviePilotRepository.shared().clearSession();
          }
        })
      } else {
        Column() {
          this.topNavigationBar()
          if (this.activeTab === 'home') {
            this.homeContent()
          } else if (this.activeTab === 'library') {
            this.libraryContent()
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

      // 订阅卡片遥控器操作弹窗（保持卡片零按钮）
      if (this.pendingSubModal) {
        TvActionSheetOverlay({
          title: this.pendingSubModal.name,
          subtitle: `${this.pendingSubModal.type} · ${this.pendingSubModal.year}`,
          actions: [
            {
              label: '查看详情',
              primary: true,
              destructive: false,
              onTap: () => {
                if (this.pendingSubModal) {
                  this.detailRoute = { itemId: '', server: '', fallbackMedia: this.subToMediaItem(this.pendingSubModal) };
                }
              }
            },
            {
              label: '取消订阅',
              primary: false,
              destructive: true,
              onTap: () => {
                if (this.pendingSubModal) {
                  const item = this.subToMediaItem(this.pendingSubModal);
                  MoviePilotRepository.shared().deleteMediaSubscribe(item).then(() => {
                    this.loadAllContent().catch(() => {});
                  }).catch(() => {});
                }
              }
            }
          ],
          onDismiss: () => { this.pendingSubModal = null; }
        })
      }

      if (this.playerSpec) {
        TvPlayerView({
          spec: this.playerSpec,
          onClose: () => { this.playerSpec = null; }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(TvColors.CANVAS)
  }
}
