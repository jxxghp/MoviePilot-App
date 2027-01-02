import { LocalSearchHistory } from '@moviepilot/core_rust_bridge';
import { promptAction } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import {
  MoviePilotRepository,
  NativeHuksStore,
  MpMediaItem,
  MpMediaDetailBundle,
  MpExploreFilterOptions,
  mediaServerUnplayedEpisodeCount,
  mediaServerShowsWatchedBadge,
  MpMediaRatingBadge,
  MpMediaSearchSource,
  MpCastMember,
  MpMediaServerLibrary,
  MpMediaServerFilterOptions,
  MpMediaServerBrowsePage,
  MpMediaServerBrowseIndexEntry,
  MpMediaServerDetail,
  MpMediaServerEpisode,
  MpVideoStreamInfo,
  MpMusicAlbum,
  MpRecommendSource,
  MpSubscribeItem,
  MpRemoteImage,
  PLAYBACK_SYNC_REVISION_KEY,
  FAVORITES_SYNC_REVISION_KEY
} from '@moviepilot/core_rust_bridge';
import { HarmonySubscribeEditorSheet } from '@moviepilot/subscribe';
import {
  CinematicPanel,
  PetCardEdge,
  CustomModulePref,
  DEFAULT_DISCOVER_MODULES,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  NativeBackHeader,
  NativeTopStatusBarBlur,
  HarmonyPillTabBar,
  HarmonyPageHeader,
  HarmonySheetHeader,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyThemeColors,
  HarmonyEntityLogo,
  HarmonyEntityLogoPill,
  HarmonyMultiRatingsRow,
  HarmonyHeroMotion,
  HarmonyMediaZoomStore,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyDiscoverSkeleton,
  HarmonyPosterGridSkeleton,
  HarmonyAlbumGridSkeleton,
  harmonyText,
  mpPrimaryText,
  mpSecondaryText,
  mpMutedText,
  mpOnAccentText,
  HarmonyDynamicLight,
  HarmonyBottomNavScrollBridge
} from '@moviepilot/design_system';
import {
  HarmonyPlaybackRequest,
  HarmonyQueueItem,
  buildPlaybackRequestFromStreamInfo
} from '@moviepilot/media_player';
import {
  MusicAlbumArtistSheetHost,
  LibrarySeriesEpisodeSheetHost
} from './MusicSheets';

import { MediaServerLibraryPreferenceStore } from './MediaServerLibraryPreferences';

interface ExploreSourceDef {
  key: string;
  label: string;
}

interface ExploreFilterOption {
  value: string;
  label: string;
}

const TMDB_MOVIE_SORTS: ExploreFilterOption[] = [
  { value: 'popularity.desc', label: '热门' },
  { value: 'release_date.desc', label: '最新' },
  { value: 'vote_average.desc', label: '高分' }
];

const TMDB_TV_SORTS: ExploreFilterOption[] = [
  { value: 'popularity.desc', label: '热门' },
  { value: 'first_air_date.desc', label: '最新' },
  { value: 'vote_average.desc', label: '高分' }
];

const TMDB_MOVIE_GENRES: ExploreFilterOption[] = [
  { value: '', label: '全部类型' },
  { value: '28', label: '动作' },
  { value: '878', label: '科幻' },
  { value: '16', label: '动画' },
  { value: '35', label: '喜剧' },
  { value: '18', label: '剧情' },
  { value: '9648', label: '悬疑' },
  { value: '80', label: '犯罪' },
  { value: '14', label: '奇幻' }
];

const TMDB_TV_GENRES: ExploreFilterOption[] = [
  { value: '', label: '全部类型' },
  { value: '10759', label: '动作冒险' },
  { value: '10765', label: '科幻奇幻' },
  { value: '16', label: '动画' },
  { value: '35', label: '喜剧' },
  { value: '18', label: '剧情' },
  { value: '9648', label: '悬疑' },
  { value: '80', label: '犯罪' }
];

const TMDB_LANGUAGES: ExploreFilterOption[] = [
  { value: '', label: '全部语言' },
  { value: 'zh', label: '华语' },
  { value: 'en', label: '英语' },
  { value: 'ja', label: '日语' },
  { value: 'ko', label: '韩语' }
];

const DOUBAN_SORTS: ExploreFilterOption[] = [
  { value: 'U', label: '综合' },
  { value: 'T', label: '近期热门' },
  { value: 'S', label: '高分' },
  { value: 'R', label: '最新上线' }
];

const DOUBAN_TAGS: ExploreFilterOption[] = [
  { value: '', label: '全部标签' },
  { value: '华语', label: '华语' },
  { value: '欧美', label: '欧美' },
  { value: '日本', label: '日本' },
  { value: '韩国', label: '韩国' },
  { value: '喜剧', label: '喜剧' },
  { value: '动作', label: '动作' },
  { value: '科幻', label: '科幻' },
  { value: '动画', label: '动画' },
  { value: '悬疑', label: '悬疑' }
];

const BANGUMI_SORTS: ExploreFilterOption[] = [
  { value: 'rank', label: '评分排行' },
  { value: 'date', label: '放送日期' }
];

const BANGUMI_CATS: ExploreFilterOption[] = [
  { value: '', label: '全部分类' },
  { value: '1', label: 'TV' },
  { value: '3', label: '剧场版' },
  { value: '2', label: 'OVA' },
  { value: '5', label: 'WEB' },
  { value: '0', label: '其他' }
];

function buildBangumiYears(): ExploreFilterOption[] {
  const out: ExploreFilterOption[] = [{ value: '', label: '全部年份' }];
  const current = new Date().getFullYear();
  const minYear = Math.max(current - 9, 2010);
  for (let y = current; y >= minYear; y--) {
    out.push({ value: String(y), label: `${y} 年` });
  }
  return out;
}

interface CategoryEntryDef {
  title: string;
  subtitle: string;
  sourceKey: string;
  posterUrl: string;
}

/** 跨服务器合并媒体时，以服务器和原始条目编号标识卡片，避免同号内容串台。 */
function discoverMediaKey(item: MpMediaItem): string {
  const server = item.serverName ?? '';
  if (server.length === 0) { return item.id; }
  return String(server.length) + ':' + server + ':' + (item.serverItemId || item.id);
}

/** ArkUI 对稳定键复用旧子树，观看角标改变时也应更新对应海报。 */
function discoverPosterKey(item: MpMediaItem): string {
  return discoverMediaKey(item) + ':' + String(item.played) + ':' + String(item.unplayedCount);
}

/** 为「继续观看」条目构建播放请求；若为剧集单集则自动拉取同季分集队列实现连播。 */
async function buildContinuePlaybackRequest(entry: MpMediaItem): Promise<HarmonyPlaybackRequest | null> {
  const repo = MoviePilotRepository.shared();
  const targetId = entry.serverItemId && entry.serverItemId.length > 0 ? entry.serverItemId : entry.id;
  const manifestPromise: Promise<MpVideoStreamInfo | null> = repo.fetchVideoStreamInfo(targetId, entry.serverName);
  const detailPromise: Promise<MpMediaServerDetail | null> = repo.fetchMediaServerDetail(targetId, entry.serverName)
    .catch((): MpMediaServerDetail | null => null);
  const manifest = await manifestPromise;
  const detail = await detailPromise;
  if (!manifest || manifest.contentUrl.length === 0) {
    return null;
  }
  let queue: HarmonyQueueItem[] | undefined = undefined;
  let queueIndex: number | undefined = undefined;
  if (
    manifest.mediaType !== 'audio' &&
    detail &&
    detail.itemType.toLowerCase() === 'episode' &&
    detail.seriesId.length > 0
  ) {
    const activeSrv = detail.server || manifest.server || entry.serverName;
    const siblingEps: MpMediaServerEpisode[] = await repo.fetchMediaServerSeasonEpisodes(
      detail.seriesId,
      activeSrv,
      detail.seasonId,
      detail.seasonNumber >= 0 ? detail.seasonNumber : undefined
    ).catch((): MpMediaServerEpisode[] => []);
    const currentId = detail.itemId || manifest.itemId || targetId;
    const matchedIdx = siblingEps.findIndex(
      (ep: MpMediaServerEpisode) => ep.itemId === currentId || ep.itemId === targetId
    );
    if (siblingEps.length > 1 && matchedIdx >= 0) {
      const builtQueue: HarmonyQueueItem[] = [];
      for (let i = 0; i < siblingEps.length; i++) {
        const ep = siblingEps[i];
        const epNumPrefix = ep.episodeNumber > 0
          ? `E${String(ep.episodeNumber).padStart(2, '0')} · `
          : '';
        builtQueue.push({
          itemId: ep.itemId,
          title: `${epNumPrefix}${ep.title}`,
          subtitle: detail.seriesName || entry.title || activeSrv,
          server: ep.server || activeSrv,
          artworkUrl: ep.thumbUrl || ep.posterUrl || detail.posterUrl || entry.posterUrl || entry.backdropUrl,
          trackNumber: ep.episodeNumber > 0 ? ep.episodeNumber : (i + 1),
          durationMs: ep.durationMs,
          resumePositionMs: ep.resumePositionMs
        });
      }
      queue = builtQueue;
      queueIndex = matchedIdx;
    }
  }
  return buildPlaybackRequestFromStreamInfo(
    manifest,
    entry.title,
    entry.subtitle || entry.serverName,
    {
      overrideArtworkUrl: entry.backdropUrl || entry.posterUrl,
      queue: queue,
      queueIndex: queueIndex
    }
  );
}

/**
 * 发现页独立海报横滑模块（使用独立 `@Component` + `@Prop`，确保异步数据加载后 100% 响应式刷新）。
 */
@Component
struct DiscoverMediaShelf {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @Prop title: string = '';
  @Prop seeAll: string = '全部';
  @Prop showSeeAllText: boolean = false;
  @Prop items: MpMediaItem[] = [];
  @Prop exploreKey: string = '';
  @Prop showWatchState: boolean = false;
  @Prop favoriteKeys: string[] = [];
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onOpenExplore: (src: string) => void = () => {};
  onQuickEditSub: (sub: MpSubscribeItem) => void = () => {};
  onMediaServerFavoriteChanged: (itemId: string, server: string, favorited: boolean) => void = () => {};
  onMediaServerPlayedChanged: (itemId: string, server: string, played: boolean) => void = () => {};
  onMediaServerDeleted: (itemId: string, server: string) => void = () => {};

  /** 结合外部收藏键集合解析单张卡片的收藏覆盖值。 */
  private favoriteOverrideFor(it: MpMediaItem): number {
    const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
    const key = `${it.serverName}::${sid}`;
    if (this.favoriteKeys.includes(key)) {
      return 1;
    }
    return 0;
  }

  /** 海报架按模块传递角标语义，最新入库不复用已入库勾选。 */
  build() {
    if (this.items.length > 0) {
      Column({ space: 12 }) {
        Row() {
          Text(this.title)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          if (this.exploreKey.length > 0) {
            Row({ space: 2 }) {
              if (this.showSeeAllText) {
                Text(this.seeAll)
                  .fontSize(13)
                  .fontColor(mpSecondaryText(this.isDark))
                  .fontWeight(FontWeight.Medium)
              }
              SymbolGlyph($r('sys.symbol.chevron_forward'))
                .fontSize(this.showSeeAllText ? 13 : 15)
                .fontColor([mpSecondaryText(this.isDark)])
            }
            .onClick(() => this.onOpenExplore(this.exploreKey))
          }
        }
        .width('100%')
        .padding({
          left: HarmonyAdaptiveLayout.horizontalMargin(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)),
          right: HarmonyAdaptiveLayout.horizontalMargin(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp))
        })

        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.items, (it: MpMediaItem) => {
              PosterCard({
                item: it,
                cardWidth: HarmonyAdaptiveLayout.discoverPosterWidthVp(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)),
                showWatchState: this.showWatchState,
                isFavoritedOverride: this.favoriteOverrideFor(it),
                onTap: () => this.onOpenMedia(it),
                onQuickEditSub: (sub: MpSubscribeItem) => this.onQuickEditSub(sub),
                onMediaServerFavoriteChanged: (itemId: string, server: string, favorited: boolean) => {
                  this.onMediaServerFavoriteChanged(itemId, server, favorited);
                },
                onMediaServerPlayedChanged: (itemId: string, server: string, played: boolean) => {
                  this.onMediaServerPlayedChanged(itemId, server, played);
                },
                onMediaServerDeleted: (itemId: string, server: string) => {
                  this.onMediaServerDeleted(itemId, server);
                }
              })
            }, (it: MpMediaItem) => discoverPosterKey(it))
          }
          .padding({
            left: HarmonyAdaptiveLayout.horizontalMargin(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)),
            right: HarmonyAdaptiveLayout.horizontalMargin(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp))
          })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }
}

const EXPLORE_SOURCES: ExploreSourceDef[] = [
  { key: 'tmdb_movies', label: 'TMDB 电影' },
  { key: 'tmdb_tvs', label: 'TMDB 剧集' },
  { key: 'douban_movies', label: '豆瓣 电影' },
  { key: 'douban_tvs', label: '豆瓣 剧集' },
  { key: 'bangumi', label: 'Bangumi' },
  { key: 'music', label: '音乐' }
];

const HOT_SEARCH_KEYWORDS: string[] = [
  '奥德赛', '钢铁侠', '超感神探', '庆余年', '星际穿越', '沙丘', '三体'
];

const SEARCH_SCOPES: string[] = ['媒体', '媒体库', '人物', '音乐', '合集'];
const SEARCH_SCOPE_KEYS: string[] = ['media', 'library', 'person', 'music', 'collection'];

function formatCommaInt(n: number): string {
  const s = String(Math.max(0, Math.round(n)));
  let out = '';
  let cnt = 0;
  for (let i = s.length - 1; i >= 0; i--) {
    out = s[i] + out;
    cnt++;
    if (cnt % 3 === 0 && i > 0) {
      out = ',' + out;
    }
  }
  return out;
}

/** 通用 2:3 海报，最新入库的观看角标与普通推荐的库存标记相互独立。 */
@Component
struct PosterCard {
  private petEdge: PetCardEdge = new PetCardEdge();
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @Prop item: MpMediaItem = {
    id: '', mediaId: '', tmdbId: '', doubanId: '', title: '', enTitle: '', year: '', type: '电影',
    overview: '', vote: 0, posterUrl: '', backdropUrl: '', logoUrl: '', source: 'themoviedb',
    inLibrary: false, subtitle: '', percent: 0, serverName: '', playUrl: ''
  };
  @Prop cardWidth: number = 116;
  @Prop fillWidth: boolean = false;
  @Prop showPlayBadge: boolean = false;
  @Prop showWatchState: boolean = false;
  @Prop defaultServerName: string = '';
  @Prop isFavoritedOverride: number = 0;
  onTap: () => void = () => {};
  onQuickEditSub: (sub: MpSubscribeItem) => void = () => {};
  onMediaServerFavoriteChanged: (itemId: string, server: string, favorited: boolean) => void = () => {};
  onMediaServerPlayedChanged: (itemId: string, server: string, played: boolean) => void = () => {};
  onMediaServerDeleted: (itemId: string, server: string) => void = () => {};
  private readonly zoomAnchorId: string = HarmonyMediaZoomStore.nextAnchorId('poster');

  /** 解析当前媒体服务器条目标识。 */
  private resolvedServerItemId(): string {
    return (this.item.serverItemId && this.item.serverItemId.length > 0) ? this.item.serverItemId : this.item.id;
  }

  /** 解析当前媒体服务器配置名。 */
  private resolvedServerName(): string {
    return this.item.serverName.length > 0 ? this.item.serverName : this.defaultServerName;
  }

  /** 判断当前卡片是否属于音乐条目（专辑、单曲或艺人）。 */
  private isMusicCard(): boolean {
    const serverKind = (this.item.serverItemType ?? '').trim().toLowerCase();
    if (serverKind === 'musicalbum' || serverKind === 'music_album' || serverKind === 'audio' || serverKind === 'musicartist') {
      return true;
    }
    const typeLabel = this.item.type.trim().toLowerCase();
    return typeLabel === '音乐' || typeLabel === '音乐专辑' || typeLabel === '音频' || typeLabel === 'music' || typeLabel === 'audio';
  }

  /** 判断当前卡片是否属于媒体服务器资源卡片。 */
  private isMediaServerCard(): boolean {
    return (this.item.source === 'mediaserver' || this.item.source === 'library') &&
      this.resolvedServerItemId().length > 0 && this.resolvedServerName().length > 0;
  }

  /** 判断当前卡片是否已被用户收藏。 */
  private isFavorited(): boolean {
    if (this.isFavoritedOverride > 0) { return true; }
    if (this.isFavoritedOverride < 0) { return false; }
    return this.item.favorite === true;
  }

  /** 递增全局收藏或观看状态同步版本，通知其他页面静默刷新。 */
  private bumpSyncRevision(key: string): void {
    const current = AppStorage.get<number>(key) ?? 0;
    AppStorage.setOrCreate<number>(key, current + 1);
  }

  /** 弹出系统原生删除确认弹窗，确认后同步删除媒体服务器条目。 */
  private confirmDeleteMediaServerItem(): void {
    const srv = this.resolvedServerName();
    const sid = this.resolvedServerItemId();
    if (srv.length === 0 || sid.length === 0) { return; }
    const msg = this.label(
      '确定要从媒体服务器删除「%@」吗？此操作会同步删除媒体服务器中的对应条目及媒体文件，且无法恢复。',
      this.item.title
    );
    try {
      this.getUIContext().showAlertDialog({
        title: this.label('删除媒体'),
        message: msg,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: this.label('取消'),
          action: () => {}
        },
        secondaryButton: {
          value: this.label('确认删除'),
          fontColor: '#FF3B30',
          action: () => {
            this.executeDeleteMediaServerItem(srv, sid);
          }
        }
      });
    } catch { /* 页面已离开 */ }
  }

  /** 执行媒体服务器删除请求并通知宿主页面即时移除卡片。 */
  private async executeDeleteMediaServerItem(srv: string, sid: string): Promise<void> {
    const res = await MoviePilotRepository.shared().deleteMediaServerItem(srv, sid);
    try { promptAction.showToast({ message: res.message, duration: 2200 }); } catch { /* ignore */ }
    if (res.success) {
      this.onMediaServerDeleted(sid, srv);
      this.bumpSyncRevision(PLAYBACK_SYNC_REVISION_KEY);
      this.bumpSyncRevision(FAVORITES_SYNC_REVISION_KEY);
    }
  }

  /** 只在整部剧或季上显示已有未看集数；未支持的数据保持未知。 */
  private unplayedEpisodeCount(): number | undefined {
    return mediaServerUnplayedEpisodeCount(this.item);
  }

  /** 有未看数字时优先显示数字，明确看完后才显示勾选。 */
  private showsWatchedBadge(): boolean {
    return mediaServerShowsWatchedBadge(this.item);
  }

  /** 读取当前语言的海报操作与无障碍文案。 */
  private label(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  /** 海报长按上下文菜单：媒体服务器卡片提供收藏/观看状态/删除，推荐卡片提供快捷添加订阅。 */
  @Builder
  private posterContextMenuBuilder() {
    Menu() {
      if (this.isMediaServerCard()) {
        MenuItem({ content: this.label(this.isFavorited() ? '取消收藏' : '添加收藏') })
          .onClick(async () => {
            const srv = this.resolvedServerName();
            const sid = this.resolvedServerItemId();
            const targetFav = !this.isFavorited();
            const res = await MoviePilotRepository.shared().setMediaServerFavoriteForItem(this.item, srv, targetFav);
            try {
              promptAction.showToast({
                message: res.success ? this.label(targetFav ? '已收藏' : '已取消收藏') : res.message,
                duration: 2000
              });
            } catch { /* ignore */ }
            if (res.success) {
              this.onMediaServerFavoriteChanged(sid, srv, targetFav);
              this.bumpSyncRevision(FAVORITES_SYNC_REVISION_KEY);
            }
          })
        if (!this.isMusicCard()) {
          MenuItem({ content: this.label((this.showsWatchedBadge() || this.item.played === true) ? '标记为未观看' : '标记为已观看') })
            .onClick(async () => {
              const srv = this.resolvedServerName();
              const sid = this.resolvedServerItemId();
              const targetPlayed = !(this.showsWatchedBadge() || this.item.played === true);
              const res = await MoviePilotRepository.shared().setMediaServerPlayed(srv, sid, targetPlayed);
              try {
                promptAction.showToast({
                  message: res.success ? this.label(targetPlayed ? '已标记为已观看' : '已标记为未观看') : res.message,
                  duration: 2200
                });
              } catch { /* ignore */ }
              if (res.success) {
                this.onMediaServerPlayedChanged(sid, srv, targetPlayed);
                this.bumpSyncRevision(PLAYBACK_SYNC_REVISION_KEY);
              }
            })
        }
        if (this.resolvedServerName() !== 'MoviePilot Local') {
          MenuItem({ content: this.label('删除') })
            .contentFontColor('#FF3B30')
            .onClick(() => {
              this.confirmDeleteMediaServerItem();
            })
        }
      } else if (!this.item.inLibrary && this.item.source !== 'mediaserver' && this.item.source !== 'library') {
        MenuItem({ content: this.label('快捷添加订阅') })
          .onClick(async () => {
            const repo = MoviePilotRepository.shared();
            const res = await repo.quickSubscribeMediaWithId(this.item);
            try { promptAction.showToast({ message: res.message, duration: 2000 }); } catch { /* ignore */ }
            if (res.ok && res.id > 0 && await repo.shouldShowEditDialogOnSubscribe(this.item.type)) {
              const loadedSub = await repo.fetchSubscriptionDetail(res.id);
              if (loadedSub !== null) {
                this.onQuickEditSub(loadedSub);
              } else {
                try { promptAction.showToast({ message: this.label('已订阅，规则读取失败，请到我的订阅中编辑'), duration: 2500 }); } catch { /* 页面已离开 */ }
              }
            }
          })
      }
    }
  }

  /** 保留海报布局，只替换最新入库右上角的状态来源。 */
  build() {
    Column({ space: 6 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        if (this.item.posterUrl.length > 0) {
          if (this.fillWidth) {
            MpRemoteImage({
              src: this.item.posterUrl,
              imgWidth: '100%',
              imgAspectRatio: this.isMusicCard() ? 1 : 0.67,
              imgRadius: 13,
              placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
            })
          } else {
            MpRemoteImage({
              src: this.item.posterUrl,
              imgWidth: this.cardWidth,
              imgHeight: this.isMusicCard() ? this.cardWidth : Math.round(this.cardWidth * 1.48),
              imgRadius: 13,
              placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
            })
          }
        } else {
          if (this.fillWidth) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph(this.isMusicCard() ? $r('sys.symbol.music') : $r('sys.symbol.film'))
                .fontSize(28)
                .fontColor([mpMutedText(this.isDark)])
            }
            .width('100%')
            .aspectRatio(this.isMusicCard() ? 1 : 0.67)
            .borderRadius(13)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          } else {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph(this.isMusicCard() ? $r('sys.symbol.music') : $r('sys.symbol.film'))
                .fontSize(26)
                .fontColor([mpMutedText(this.isDark)])
            }
            .width(this.cardWidth)
            .height(this.isMusicCard() ? this.cardWidth : Math.round(this.cardWidth * 1.48))
            .borderRadius(13)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          }
        }

        if (this.showPlayBadge) {
          Stack() {
            SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
          }
          .width(26)
          .height(26)
          .borderRadius(13)
          .backgroundColor('#99000000')
          .position({ right: 6, bottom: 6 })
        }
        if (!this.isMusicCard() && this.showWatchState && (this.unplayedEpisodeCount() ?? 0) > 0) {
          Text(String(this.unplayedEpisodeCount()))
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .constraintSize({ minWidth: 22, minHeight: 22 })
            .padding({ left: 5, right: 5 })
            .borderRadius(11)
            .backgroundColor('#E034C759')
            .border({ width: 1.2, color: Color.White, radius: 11 })
            .margin(6)
            .accessibilityText(this.label('还有 %d 集未看', this.unplayedEpisodeCount() ?? 0))
        } else if (!this.isMusicCard() && (this.showWatchState ? this.showsWatchedBadge() : this.item.inLibrary)) {
          Stack() {
            SymbolGlyph($r('sys.symbol.checkmark')).fontSize(12).fontColor([Color.White])
          }
          .width(22)
          .height(22)
          .borderRadius(11)
          .backgroundColor('#E034C759')
          .border({ width: 1.2, color: Color.White, radius: 11 })
          .margin(6)
          .accessibilityText(this.label(this.showWatchState ? '已看完' : '已入库'))
        }
      }
      .id(this.zoomAnchorId)
      .borderRadius(13)
      .border({ width: 0.6, color: this.isDark ? '#1FFFFFFF' : '#14000000', radius: 13 })
      .onAreaChange((_old: Area, area: Area) => { this.petEdge.measure(area); })
      .onVisibleAreaChange([0], (visible: boolean) => { this.petEdge.setVisible(visible); })
      .onDisAppear(() => { this.petEdge.setVisible(false); })

      Text(this.item.title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(mpPrimaryText(this.isDark))
        .maxLines(1)
        .textAlign(TextAlign.Center)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.fillWidth ? '100%' : this.cardWidth)

      if (this.item.year.length > 0 || this.item.subtitle.length > 0) {
        Text(this.item.year || this.item.subtitle)
          .fontSize(11)
          .fontColor(mpSecondaryText(this.isDark))
          .maxLines(1)
          .textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width(this.fillWidth ? '100%' : this.cardWidth)
      }
    }
    .alignItems(HorizontalAlign.Center)
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => {
      HarmonyMediaZoomStore.captureById(this.getUIContext(), this.zoomAnchorId, 13);
      this.onTap();
    })
    .bindContextMenu(this.posterContextMenuBuilder(), ResponseType.LongPress)
  }
}

/** 单实例托管海报快捷订阅规则编辑半屏弹窗，避免每张海报各自挂载隐藏 bindSheet。 */
@Component
struct QuickSubscribeEditorSheetHost {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @Link visible: boolean;
  @Prop item: MpSubscribeItem | null = null;

  build() {
    Blank().width(0).height(0).bindSheet($$this.visible, this.sheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
      detents: [SheetSize.LARGE],
      preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
      showClose: false,
      backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
    }))
  }

  @Builder
  private sheetBuilder() {
    if (this.item !== null) {
      HarmonySubscribeEditorSheet({
        item: this.item,
        isDefaultRule: false,
        onDismiss: () => {
          this.visible = false;
        },
        onSaved: (_updated: MpSubscribeItem, msg: string) => {
          try { promptAction.showToast({ message: msg, duration: 2000 }); } catch { /* ignore */ }
        },
        onDeleted: (deleted: MpSubscribeItem) => {
          try { promptAction.showToast({ message: `已取消订阅「${deleted.name}」`, duration: 2000 }); } catch { /* ignore */ }
        }
      })
    }
  }
}

/**
 * 鸿蒙「发现」首页（10 大模块 + 顶部固定 Hero 锚点 + 媒体库封面无遮挡 + 自定义开关与顺序）：
 * - 继续观看 / 热门电影 / 热门剧集 / 本周趋势 (16:9) / 热门音乐 (1:1) / 豆瓣热映 / 豆瓣 Top250 / 最新入库 / 我的媒体库 / 分类浏览；
 * - 「我的媒体库」封面不叠标题文字、不盖底部黑罩，仅在右上角精巧显示条目数量角标，点击进入独立全屏媒体库页。
 */
@Component
export struct HarmonyDiscoverPage {
  @Prop canBrowse: boolean = false;
  @StorageProp(MoviePilotRepository.KEY_LOCAL_LIBRARY_REVISION) @Watch('onLocalLibraryChanged') localLibraryRevision: string = '';
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PALETTE_ID) paletteId: string = 'harmony_blue';
  @StorageProp(PLAYBACK_SYNC_REVISION_KEY) @Watch('onPlaybackSyncRevisionChanged') playbackSyncRevision: number = 0;
  @StorageProp(FAVORITES_SYNC_REVISION_KEY) @Watch('onFavoritesSyncRevisionChanged') favoritesSyncRevision: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DISCOVER_MODULES) @Watch('onModulesRawChanged') modulesRaw: string = '';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private scrollOffsetY: number = 0;
  @State private heroItems: MpMediaItem[] = [];
  @State private heroRatings: Record<string, MpMediaRatingBadge[]> = {};
  @State private heroLogos: Record<string, string> = {};
  @State private heroLogoReadyIds: string[] = [];
  @State private activeHeroIndex: number = 0;
  @State private heroSwipeOffsetVp: number = 0;
  private enrichedHeroIds: Set<string> = new Set<string>();
  private heroRatingTimerId: number = -1;
  @State private trendingItems: MpMediaItem[] = [];
  @State private continueItems: MpMediaItem[] = [];
  @State private libraries: MpMediaServerLibrary[] = [];
  @State private librarySource: string = '';
  @State private recentItems: MpMediaItem[] = [];
  @State private favoriteItems: MpMediaItem[] = [];
  private mediaRevision: number = 0;
  private libraryRevision: number = 0;
  private favoriteRevision: number = 0;
  private discoveryRevision: number = 0;
  @State private popularMovies: MpMediaItem[] = [];
  @State private popularTvs: MpMediaItem[] = [];
  @State private doubanShowing: MpMediaItem[] = [];
  @State private doubanTop250: MpMediaItem[] = [];
  @State private musicAlbums: MpMusicAlbum[] = [];
  @State private extraRecommendSources: MpRecommendSource[] = [];
  @State private pluginRails: Record<string, MpMediaItem[]> = {};
  @State private modules: CustomModulePref[] = DEFAULT_DISCOVER_MODULES;
  @State private showModulesSheet: boolean = false;
  @State private showMusicAlbumSheet: boolean = false;
  @State private selectedMusicAlbum: MpMusicAlbum | null = null;
  @State private musicSheetTrigger: number = 0;
  @State private showQuickEditorSheet: boolean = false;
  @State private activeQuickEditor: MpSubscribeItem | null = null;
  @StorageProp('mp_tab_scroll_top_nonce') @Watch('onScrollTopNonceChanged') tabScrollTopNonce: number = 0;
  private hasLoadedRecommendSources: boolean = false;
  private scroller: Scroller = new Scroller();
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onOpenExplore: (src: string) => void = () => {};
  onQuickEditSub: (sub: MpSubscribeItem) => void = () => {};
  onOpenLibrary: (libraryId: string, serverName: string) => void = () => {};
  onPlayMedia: (req: HarmonyPlaybackRequest) => void = () => {};
  onNavScrollOffset: (offsetY: number) => void = () => {};

  /** 响应音乐总开关，撤销保留页面中的音乐内容与操作。 */
  private onMusicPolicyChanged(): void {
    if (!this.musicEnabled) {
      this.musicAlbums = [];
      this.showMusicAlbumSheet = false;
      this.selectedMusicAlbum = null;
      this.continueItems = this.continueItems.filter((item: MpMediaItem) => MoviePilotRepository.allowsMediaType(item.type));
      this.recentItems = this.recentItems.filter((item: MpMediaItem) => MoviePilotRepository.allowsMediaType(item.type));
      this.favoriteItems = this.favoriteItems.filter((item: MpMediaItem) => MoviePilotRepository.allowsMediaType(item.type));
      this.libraries = this.libraries.filter((lib: MpMediaServerLibrary) => MoviePilotRepository.allowsMediaType(lib.type) && lib.serverType !== 'navidrome');
    }
    this.loadData();
  }

  aboutToAppear(): void {
    this.librarySource = MediaServerLibraryPreferenceStore.selection(this.getUIContext().getHostContext(),
      MoviePilotRepository.shared().accountStorageScope(), '');
    this.modules = HarmonyAppearanceStore.parseModules(this.modulesRaw, DEFAULT_DISCOVER_MODULES);
    this.loadData();
  }

  aboutToDisappear(): void {
    this.cancelPendingHeroRatingTimer();
  }

  private onScrollTopNonceChanged(): void {
    const target = AppStorage.get<string>('mp_tab_scroll_top_target') ?? '';
    if (target === 'discover') {
      try { this.scroller.scrollEdge(Edge.Top); } catch { /* ignore */ }
    }
  }

  /** 返回当前有效内容宽度下发现页横向 16:9 封面卡统一宽度。 */
  private landscapeCardWidth(): number {
    return HarmonyAdaptiveLayout.discoverLandscapeCardWidthVp(
      HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp, this.windowHeightVp)
    );
  }

  /** 返回当前有效内容宽度下发现页横向 16:9 封面卡统一高度。 */
  private landscapeCardHeight(): number {
    return HarmonyAdaptiveLayout.discoverLandscapeCardHeightVp(
      HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp, this.windowHeightVp)
    );
  }

  /** 媒体库栏目已独立承载于片库页，发现页不再重复发起冗余的媒体服务器预拉取。 */
  private onLocalLibraryChanged(): void {
    // no-op: media server shelves live on HarmonyLibraryHomePage
  }

  /** 媒体库观看状态同步由片库页负责，发现页跳过冗余媒体服务器拉取。 */
  private onPlaybackSyncRevisionChanged(): void {
    // no-op: media server playback rows live on HarmonyLibraryHomePage
  }

  /** 收藏同步由片库页负责，发现页跳过冗余收藏预拉取。 */
  private onFavoritesSyncRevisionChanged(): void {
    // no-op: media server favorites live on HarmonyLibraryHomePage
  }

  /** 老请求迟到时保留最新的增删结果，失败时继续显示上一次成功的内容。 */
  private async refreshFavorites(): Promise<void> {
    if (!this.canBrowse) { return; }
    const revision = ++this.favoriteRevision;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    try {
      const items = await repo.fetchMediaServerFavorites();
      if (revision !== this.favoriteRevision || owner !== repo.settingsSessionGeneration()) { return; }
      this.favoriteItems = items.filter((item: MpMediaItem) => MoviePilotRepository.allowsMediaType(item.type));
    } catch { /* 收藏列表暂不可用时不影响其他模块。 */ }
  }

  /** 一次加载只取一份服务器顺序。播放事件只替换观看数据，不打断尚在加载的媒体库。 */
  private async refreshMediaRows(discovery?: number): Promise<void> {
    if (!this.canBrowse) { return; }
    const revision = ++this.mediaRevision;
    const libraryRequest = discovery !== undefined ? ++this.libraryRevision : 0;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    try {
      const servers = await repo.orderedMediaServers();
      if (owner !== repo.settingsSessionGeneration()) { return; }
      const rows = await Promise.all([
        repo.fetchContinueWatching(servers), repo.fetchRecentlyAdded(servers),
        discovery !== undefined ? repo.fetchMediaServerLibraries(servers) : Promise.resolve<MpMediaServerLibrary[]>([])
      ]);
      if (owner !== repo.settingsSessionGeneration()) { return; }
      if (revision === this.mediaRevision) {
        this.continueItems = rows[0].filter((item: MpMediaItem) => MoviePilotRepository.allowsMediaType(item.type));
        this.recentItems = rows[1].filter((item: MpMediaItem) => MoviePilotRepository.allowsMediaType(item.type)).slice(0, 14);
      }
      if (discovery === this.discoveryRevision && libraryRequest === this.libraryRevision) {
        this.libraries = rows[2].filter((lib: MpMediaServerLibrary) =>
          MoviePilotRepository.allowsMediaType(lib.type) && (this.musicEnabled || lib.serverType !== 'navidrome'));
      }
    } catch { /* 保留最近一次成功载入的媒体。 */ }
  }

  /** 当启动水合或外部同步更新发现页模块配置时，及时刷新本地模块列表。 */
  private onModulesRawChanged(): void {
    if (this.modulesRaw.length === 0 || JSON.stringify(this.modules) === this.modulesRaw) {
      return;
    }
    this.modules = this.hasLoadedRecommendSources
      ? HarmonyAppearanceStore.mergeDiscoverModules(this.modulesRaw, this.extraRecommendSources, false, this.musicEnabled)
      : HarmonyAppearanceStore.parseModules(this.modulesRaw, DEFAULT_DISCOVER_MODULES);
  }

  /** 将当前发现页模块显隐与排序写入 AppStorage 并异步落盘，防止重启恢复默认。 */
  private flushModulesToDisk(): void {
    const snapshot = HarmonyAppearanceStore.saveDiscoverModules(this.modules);
    NativeHuksStore.shared().saveAppearanceJson(snapshot).catch(() => {});
  }

  private persistModules(next: CustomModulePref[]): void {
    const serialized = JSON.stringify(next);
    this.modules = next;
    if (this.modulesRaw !== serialized) {
      this.modulesRaw = serialized;
    }
    this.flushModulesToDisk();
    this.loadOptionalModulesIfNeeded();
  }

  /** 并发读取发现内容并异步合并全局策略，避免首屏被策略请求串行阻塞。 */
  private async loadData(): Promise<void> {
    const discovery = ++this.discoveryRevision;
    this.cancelPendingHeroRatingTimer();
    this.enrichedHeroIds.clear();
    this.loading = true;
    const repo = MoviePilotRepository.shared();
    try {
      const res = await Promise.all([
        repo.fetchRecommend('tmdb_trending'),
        repo.fetchRecommend('tmdb_movies'),
        repo.fetchRecommend('tmdb_tvs'),
        this.musicEnabled ? repo.fetchMusicFeed('douban', 1) : Promise.resolve<MpMusicAlbum[]>([]),
        repo.fetchRecommendSources(),
        repo.fetchGlobalAgentPolicy(30_000).catch((): null => null)
      ]);
      if (discovery !== this.discoveryRevision) { return; }
      this.trendingItems = res[0].slice(0, 14);
      this.popularMovies = res[1].slice(0, 14);
      this.popularTvs = res[2].slice(0, 14);
      this.heroItems = this.buildDiscoverHeroItems(res[0], this.popularMovies, this.popularTvs, this.doubanShowing);
      if (this.activeHeroIndex >= this.heroItems.length) {
        this.activeHeroIndex = 0;
        this.heroSwipeOffsetVp = 0;
      }
      this.musicAlbums = res[3].slice(0, 14);
      this.extraRecommendSources = res[4];
      this.hasLoadedRecommendSources = true;
      this.modules = HarmonyAppearanceStore.mergeDiscoverModules(this.modulesRaw, res[4], false, this.musicEnabled);
    } catch {
      // keep existing state
    }
    if (discovery !== this.discoveryRevision) { return; }
    this.loading = false;
    this.scheduleCurrentHeroRatingEnrichment(discovery);
    await this.loadOptionalModulesIfNeeded();
  }

  /** 取消尚未触发的延迟 Hero 多源评分补全任务。 */
  private cancelPendingHeroRatingTimer(): void {
    if (this.heroRatingTimerId >= 0) {
      clearTimeout(this.heroRatingTimerId);
      this.heroRatingTimerId = -1;
    }
  }

  /** 延迟 250ms 仅为当前可见 Hero 幻灯片补全多源评分，其余幻灯片在轮播切换时按需补全。 */
  private scheduleCurrentHeroRatingEnrichment(expectedRevision: number): void {
    this.cancelPendingHeroRatingTimer();
    if (this.heroItems.length === 0) { return; }
    const targetIndex = this.activeHeroIndex >= 0 && this.activeHeroIndex < this.heroItems.length ? this.activeHeroIndex : 0;
    this.heroRatingTimerId = setTimeout(() => {
      this.heroRatingTimerId = -1;
      if (expectedRevision === this.discoveryRevision) {
        this.enrichHeroRatingAt(targetIndex, expectedRevision);
      }
    }, 250);
  }

  /** 与 iOS/Android 对齐的 Hero 兜底链路：趋势为空时依次回退热门电影(4)+剧集(2)去重与豆瓣热映。 */
  private buildDiscoverHeroItems(
    trending: MpMediaItem[],
    movies: MpMediaItem[],
    tvs: MpMediaItem[],
    showing: MpMediaItem[]
  ): MpMediaItem[] {
    let candidates: MpMediaItem[] = trending;
    if (candidates.length === 0) {
      candidates = movies.slice(0, 4).concat(tvs.slice(0, 2));
    }
    if (candidates.length === 0) {
      candidates = showing;
    }
    const deduped: MpMediaItem[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < candidates.length && deduped.length < 6; i++) {
      const item = candidates[i];
      const key = item.id || `${item.source}:${item.mediaId || item.title}`;
      if (!seen.has(key)) {
        seen.add(key);
        deduped.push(item);
      }
    }
    return deduped;
  }

  /** 按需为单张 Hero 幻灯片同时补全透明片名 Logo 与多源评分，避免冷启动齐发请求。 */
  private enrichHeroRatingAt(index: number, expectedRevision: number = this.discoveryRevision): void {
    if (index < 0 || index >= this.heroItems.length) { return; }
    const h = this.heroItems[index];
    if (!h || !h.id || this.enrichedHeroIds.has(h.id)) { return; }
    this.enrichedHeroIds.add(h.id);
    const repo = MoviePilotRepository.shared();
    const needLogo = h.logoUrl.length === 0 && !(this.heroLogos[h.id] && this.heroLogos[h.id].length > 0);
    const detailTask: Promise<MpMediaItem | null> = needLogo
      ? repo.fetchMediaDetailBundle(h).then((bundle: MpMediaDetailBundle | null): MpMediaItem | null => bundle ? bundle.item : null).catch((): null => null)
      : Promise.resolve<MpMediaItem | null>(null);
    detailTask.then((detail: MpMediaItem | null) => {
      if (expectedRevision !== this.discoveryRevision) { return; }
      const resolvedLogo = detail && detail.logoUrl.length > 0 ? detail.logoUrl : h.logoUrl;
      if (resolvedLogo.length > 0) {
        const nextLogos: Record<string, string> = {};
        const logoKeys = Object.keys(this.heroLogos);
        for (let i = 0; i < logoKeys.length; i++) {
          nextLogos[logoKeys[i]] = this.heroLogos[logoKeys[i]];
        }
        nextLogos[h.id] = resolvedLogo;
        this.heroLogos = nextLogos;
      }
      if (!this.heroRatings[h.id]) {
        repo.fetchMultiSourceRatings(detail ?? h).then((badges: MpMediaRatingBadge[]) => {
          if (expectedRevision !== this.discoveryRevision) { return; }
          if (badges.length > 0) {
            const nextMap: Record<string, MpMediaRatingBadge[]> = {};
            const keys = Object.keys(this.heroRatings);
            for (let k = 0; k < keys.length; k++) {
              nextMap[keys[k]] = this.heroRatings[keys[k]];
            }
            nextMap[h.id] = badges;
            this.heroRatings = nextMap;
          }
        }).catch(() => {});
      }
    }).catch(() => {});
  }

  /** 并发拉取豆瓣正在热映、豆瓣 Top250 与全部已启用插件推荐模块，消除串行瀑布等待。 */
  private async loadOptionalModulesIfNeeded(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const showShowing = this.modules.some((m: CustomModulePref) => m.id === 'douban_showing' && m.enabled);
    const showTop250 = this.modules.some((m: CustomModulePref) => m.id === 'douban_top250' && m.enabled);
    const enabledPluginMods = this.modules.filter((m: CustomModulePref) =>
      m.enabled && MoviePilotRepository.allowsMediaType(m.subtitle ?? '') && m.id.startsWith('plugin_recommend:') && Boolean(m.apiPath && m.apiPath.length > 0)
    );

    const tasks: Promise<void>[] = [];
    if (showShowing && this.doubanShowing.length === 0) {
      tasks.push(
        repo.fetchDoubanShowing(1).then((items: MpMediaItem[]): void => {
          this.doubanShowing = items.slice(0, 14);
          if (this.heroItems.length === 0 && this.doubanShowing.length > 0) {
            this.heroItems = this.buildDiscoverHeroItems(
              this.trendingItems,
              this.popularMovies,
              this.popularTvs,
              this.doubanShowing
            );
            this.scheduleCurrentHeroRatingEnrichment(this.discoveryRevision);
          }
        }).catch((): void => {})
      );
    }
    if (showTop250 && this.doubanTop250.length === 0) {
      tasks.push(
        repo.fetchDoubanTop250(1).then((items: MpMediaItem[]): void => {
          this.doubanTop250 = items.slice(0, 14);
        }).catch((): void => {})
      );
    }
    if (enabledPluginMods.length > 0) {
      const nextMap: Record<string, MpMediaItem[]> = {};
      const existingKeys = Object.keys(this.pluginRails);
      for (let k = 0; k < existingKeys.length; k++) {
        nextMap[existingKeys[k]] = this.pluginRails[existingKeys[k]];
      }
      let changed = false;
      for (let i = 0; i < enabledPluginMods.length; i++) {
        const mod = enabledPluginMods[i];
        if (!nextMap[mod.id] || nextMap[mod.id].length === 0) {
          tasks.push(
            repo.fetchRecommendByApiPath(mod.apiPath ?? '', 1).then((items: MpMediaItem[]): void => {
              const list = items.slice(0, 16);
              if (list.length > 0) {
                nextMap[mod.id] = list;
                changed = true;
              }
            }).catch((): void => {})
          );
        }
      }
      if (tasks.length > 0) {
        await Promise.all(tasks);
        if (changed) {
          this.pluginRails = nextMap;
        }
        return;
      }
    }
    if (tasks.length > 0) {
      await Promise.all(tasks);
    }
  }

  private cloneModulePref(m: CustomModulePref, enabledOverride?: boolean): CustomModulePref {
    return {
      id: m.id,
      title: m.title,
      enabled: enabledOverride !== undefined ? enabledOverride : m.enabled,
      apiPath: m.apiPath,
      subtitle: m.subtitle
    };
  }

  private moveModule(idx: number, delta: number): void {
    const target = idx + delta;
    if (target < 0 || target >= this.modules.length) { return; }
    const copy: CustomModulePref[] = this.modules.map((m: CustomModulePref): CustomModulePref => this.cloneModulePref(m));
    const tmp = copy[idx];
    copy[idx] = copy[target];
    copy[target] = tmp;
    this.persistModules(copy);
  }

  private toggleModule(idx: number, enabled: boolean): void {
    if (idx < 0 || idx >= this.modules.length || this.modules[idx].enabled === enabled) {
      return;
    }
    const copy: CustomModulePref[] = this.modules.map((m: CustomModulePref, i: number): CustomModulePref =>
      this.cloneModulePref(m, i === idx ? enabled : m.enabled)
    );
    this.persistModules(copy);
  }

  private async playContinueItem(entry: MpMediaItem): Promise<void> {
    try {
      const req = await buildContinuePlaybackRequest(entry);
      if (req) {
        this.onPlayMedia(req);
        return;
      }
    } catch {
      // fall through to detail page
    }
    this.onOpenMedia(entry);
  }

  private isShortLandscape(): boolean {
    return HarmonyAdaptiveLayout.isShortLandscape(this.windowWidthVp, this.windowHeightVp);
  }

  private heroHeightVp(): number {
    return HarmonyAdaptiveLayout.discoverHeroHeightVp(this.windowWidthVp, this.windowHeightVp);
  }

  /** 当前有效内容宽度，用于计算跟手背景条的水平位移。 */
  private effectiveHeroWidthVp(): number {
    return Math.max(
      280,
      HarmonyAdaptiveLayout.contentWidthVp(
        this.windowWidthVp,
        0,
        0,
        HarmonyAdaptiveLayout.shouldUseSideNavRail(this.windowWidthVp, this.windowHeightVp)
      )
    );
  }

  /** 与 iOS/Android 同步的上滚 smoothstep 缓动进度（0→1）。 */
  private heroScrollEased(): number {
    const heroH = Math.max(1, this.heroHeightVp());
    const p = Math.min(1, Math.max(0, this.scrollOffsetY / (heroH * 0.62)));
    return p * p * (3 - 2 * p);
  }

  /** 环形轮播下计算某张背景图相对当前中心页的最近步距（支持首尾循环跟手）。 */
  private heroSlideDelta(idx: number): number {
    const n = this.heroItems.length;
    let delta = idx - this.activeHeroIndex;
    if (n > 2 && delta > n / 2) { delta -= n; }
    if (n > 2 && delta < -n / 2) { delta += n; }
    return delta;
  }

  private categoriesColumnsTemplate(): string {
    const contentW = HarmonyAdaptiveLayout.contentWidthVp(
      this.windowWidthVp,
      0,
      0,
      HarmonyAdaptiveLayout.shouldUseSideNavRail(this.windowWidthVp, this.windowHeightVp)
    );
    return HarmonyAdaptiveLayout.discoverCategoriesTemplate(contentW);
  }

  private categoryEntries(): CategoryEntryDef[] {
    const entries: CategoryEntryDef[] = [
      {
        title: 'TheMovieDB',
        subtitle: '电影',
        sourceKey: 'tmdb_movies',
        posterUrl: this.popularMovies.length > 0 ? this.popularMovies[0].posterUrl : ''
      },
      {
        title: 'TheMovieDB',
        subtitle: '剧集',
        sourceKey: 'tmdb_tvs',
        posterUrl: this.popularTvs.length > 0 ? this.popularTvs[0].posterUrl : ''
      },
      {
        title: '豆瓣电影',
        subtitle: '',
        sourceKey: 'douban_movies',
        posterUrl: this.doubanShowing.length > 0
          ? this.doubanShowing[0].posterUrl
          : (this.popularMovies.length > 1 ? this.popularMovies[1].posterUrl : '')
      },
      {
        title: '豆瓣剧集',
        subtitle: '',
        sourceKey: 'douban_tvs',
        posterUrl: this.popularTvs.length > 1 ? this.popularTvs[1].posterUrl : ''
      },
      {
        title: 'Bangumi 番剧',
        subtitle: '',
        sourceKey: 'bangumi',
        posterUrl: this.popularTvs.length > 2
          ? this.popularTvs[2].posterUrl
          : (this.popularTvs.length > 0 ? this.popularTvs[0].posterUrl : '')
      },
      {
        title: '音乐探索',
        subtitle: '',
        sourceKey: 'music',
        posterUrl: this.musicAlbums.length > 0 ? this.musicAlbums[0].coverUrl : ''
      }
    ];
    return entries.filter((item: CategoryEntryDef) => this.musicEnabled || item.sourceKey !== 'music');
  }

  /** 将内置模块文案按账号语言投影，保留资料原始内容。 */
  private label(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  /** 旧分库可能不提供服务器类型，此时按来源名称显示菜单图标。 */
  private librarySourceType(server: string): string {
    const matched = this.libraries.find((lib: MpMediaServerLibrary) => lib.serverName === server);
    return matched?.serverType || server;
  }

  /** 显示模块名称并保留独立拖动顺序。 */
  @Builder
  modulesSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.label('编辑发现模块'),
        cancelText: this.label('完成'),
        actionText: this.label('恢复默认'),
        onCancel: () => {
          this.flushModulesToDisk();
          this.showModulesSheet = false;
        },
        onAction: () => {
          this.persistModules(
            HarmonyAppearanceStore.mergeDiscoverModules('', this.extraRecommendSources, true, this.musicEnabled)
          );
        }
      })
      Text(this.label('开关显隐并调整发现页内置与插件推荐模块的展示顺序'))
        .fontSize(12)
        .fontColor(mpSecondaryText(this.isDark))
        .width('100%')

      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.modules, (mod: CustomModulePref, idx: number) => {
            if (this.musicEnabled || (mod.id !== 'douban_music' && MoviePilotRepository.allowsMediaType(mod.subtitle ?? ''))) {
              CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(mod.id.startsWith('plugin_recommend:') ? mod.title : this.label(mod.title))
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (mod.id.startsWith('plugin_recommend:')) {
                      Text(mod.subtitle && mod.subtitle.length > 0
                        ? this.label('插件推荐 · %@', this.label(mod.subtitle)) : this.label('插件推荐榜单'))
                        .fontSize(11)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(1)
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Button({ type: ButtonType.Circle }) {
                    SymbolGlyph($r('sys.symbol.arrow_up'))
                      .fontSize(15)
                      .fontColor([idx > 0 ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark)])
                  }
                  .width(32).height(32)
                  .responseRegion({ x: -6, y: -6, width: 44, height: 44 })
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .enabled(idx > 0)
                  .opacity(idx > 0 ? 1 : 0.35)
                  .accessibilityText(this.label('上移'))
                  .onClick(() => this.moveModule(idx, -1))

                  Button({ type: ButtonType.Circle }) {
                    SymbolGlyph($r('sys.symbol.arrow_down'))
                      .fontSize(15)
                      .fontColor([idx < this.modules.length - 1 ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark)])
                  }
                  .width(32).height(32)
                  .responseRegion({ x: -6, y: -6, width: 44, height: 44 })
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .enabled(idx < this.modules.length - 1)
                  .opacity(idx < this.modules.length - 1 ? 1 : 0.35)
                  .accessibilityText(this.label('下移'))
                  .onClick(() => this.moveModule(idx, 1))

                  Toggle({ type: ToggleType.Switch, isOn: mod.enabled })
                    .selectedColor(this.accentHex)
                    .accessibilityText(mod.id.startsWith('plugin_recommend:') ? mod.title : this.label(mod.title))
                    .onChange((v: boolean) => this.toggleModule(idx, v))
                }
                .width('100%')
              }
            }
          }, (mod: CustomModulePref, idx: number) => `${idx}_${mod.id}_${mod.enabled}`)
        }
        .padding({ bottom: 24 })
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
  mediaShelf(title: string, items: MpMediaItem[], exploreKey: string) {
    if (items.length > 0) {
      Column({ space: 12 }) {
        Row() {
          Text(title)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          if (exploreKey.length > 0) {
            SymbolGlyph($r('sys.symbol.chevron_forward'))
              .fontSize(15)
              .fontColor([mpSecondaryText(this.isDark)])
              .onClick(() => this.onOpenExplore(exploreKey))
          }
        }
        .width('100%')
        .padding({
          left: HarmonyAdaptiveLayout.horizontalMargin(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp, this.windowHeightVp)),
          right: HarmonyAdaptiveLayout.horizontalMargin(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp, this.windowHeightVp))
        })

        Scroll() {
          Row({ space: 12 }) {
            ForEach(items, (it: MpMediaItem) => {
              PosterCard({
                item: it,
                cardWidth: HarmonyAdaptiveLayout.discoverPosterWidthVp(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp, this.windowHeightVp)),
                onTap: () => this.onOpenMedia(it),
                onQuickEditSub: (sub: MpSubscribeItem) => {
                  this.activeQuickEditor = sub;
                  this.showQuickEditorSheet = true;
                }
              })
            }, (it: MpMediaItem) => it.id)
          }
          .padding({
            left: HarmonyAdaptiveLayout.horizontalMargin(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp, this.windowHeightVp)),
            right: HarmonyAdaptiveLayout.horizontalMargin(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp, this.windowHeightVp))
          })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  trendingBackdropShelf() {
    if (this.trendingItems.length > 0) {
      Column({ space: 12 }) {
        Row() {
          Text(this.label('本周趋势'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_forward'))
            .fontSize(15)
            .fontColor([mpSecondaryText(this.isDark)])
            .onClick(() => this.onOpenExplore('tmdb_movies'))
        }
        .width('100%')
        .padding({
          left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
          right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
        })

        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.trendingItems, (it: MpMediaItem) => {
              Column({ space: 6 }) {
                Stack() {
                  MpRemoteImage({
                    src: it.backdropUrl || it.posterUrl,
                    imgWidth: this.landscapeCardWidth(),
                    imgHeight: this.landscapeCardHeight(),
                    imgRadius: 15,
                    placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                  })
                }
                .borderRadius(15)
                .border({ width: 0.6, color: this.isDark ? '#1FFFFFFF' : '#14000000', radius: 15 })
                .id(`mp_zoom_tr_${it.id}`)
                .attributeModifier(new PetCardEdge())
                Text(it.title)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(this.landscapeCardWidth())
                Text(`${it.year ? it.year + ' · ' : ''}${it.type}`)
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width(this.landscapeCardWidth())
              }
              .alignItems(HorizontalAlign.Start)
              .onClick(() => {
                HarmonyMediaZoomStore.captureById(this.getUIContext(), `mp_zoom_tr_${it.id}`, 15);
                this.onOpenMedia(it);
              })
            }, (it: MpMediaItem) => `tr_${it.id}`)
          }
          .padding({
            left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
            right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
          })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  musicShelf() {
    if (this.musicEnabled && this.musicAlbums.length > 0) {
      Column({ space: 12 }) {
        Row() {
          Text(this.label('热门音乐'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_forward'))
            .fontSize(15)
            .fontColor([mpSecondaryText(this.isDark)])
            .onClick(() => this.onOpenExplore('music'))
        }
        .width('100%')
        .padding({
          left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
          right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
        })

        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.musicAlbums, (al: MpMusicAlbum) => {
              Column({ space: 6 }) {
                Stack() {
                  if (al.coverUrl.length > 0) {
                    MpRemoteImage({
                      src: al.coverUrl,
                      imgWidth: 126,
                      imgHeight: 126,
                      imgRadius: 14,
                      placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                    })
                  } else {
                    Stack() {
                      SymbolGlyph($r('sys.symbol.music')).fontSize(32).fontColor([this.accentHex])
                    }
                    .width(126).height(126).borderRadius(14).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  }
                }
                .borderRadius(14)
                .border({ width: 0.6, color: this.isDark ? '#1FFFFFFF' : '#14000000', radius: 14 })
                Text(al.title)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(126)
                Text(`${al.artist || this.label('音乐专辑')}${al.year ? ' · ' + al.year : ''}`)
                  .fontSize(11)
                  .fontColor(mpSecondaryText(this.isDark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(126)
              }
              .alignItems(HorizontalAlign.Start)
              .onClick(() => {
                this.selectedMusicAlbum = al;
                this.musicSheetTrigger += 1;
                this.showMusicAlbumSheet = true;
              })
            }, (al: MpMusicAlbum) => `mu_${al.id}`)
          }
          .padding({
            left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
            right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
          })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  /** 有可见库的服务器才参与发现页筛选，保留服务端顺序。 */
  private librarySources(): string[] {
    return librarySources(this.libraries);
  }

  /** 已取消授权的来源回退到全部，且不影响保存记录。 */
  private visibleLibraries(): MpMediaServerLibrary[] {
    if (!this.librarySources().includes(this.librarySource)) { return this.libraries; }
    return this.libraries.filter((lib: MpMediaServerLibrary) => lib.serverName === this.librarySource);
  }

  /** 保存发现页来源，并保留每个库点击时所需的原始服务器标识。 */
  private selectLibrarySource(server: string): void {
    this.librarySource = server;
    MediaServerLibraryPreferenceStore.saveSelection(this.getUIContext().getHostContext(),
      MoviePilotRepository.shared().accountStorageScope(), '', server);
  }

  /** 发现页媒体库右上角下拉切换服务器菜单。 */
  @Builder
  private librarySourceMenu() {
    Menu() {
      MenuItem({
        content: (!this.librarySources().includes(this.librarySource) ? '✓ ' : '') + this.label('全部')
      })
        .onClick(() => this.selectLibrarySource(''))
      ForEach(this.librarySources(), (server: string) => {
        MenuItem({
          content: (this.librarySource === server ? '✓ ' : '') + libraryServerLabel(server, this.label('本地'))
        })
          .onClick(() => this.selectLibrarySource(server))
      }, (server: string) => server)
    }
  }

  @Builder
  librariesShelf() {
    if (this.libraries.length > 0) {
      Column({ space: 12 }) {
        Row() {
          Text(this.label('我的媒体库'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          if (this.librarySources().length > 1) {
            Row({ space: 6 }) {
              if (this.librarySources().includes(this.librarySource)) {
                HarmonyEntityLogo({
                  kind: 'mediaserver',
                  value: this.librarySourceType(this.librarySource),
                  logoSize: 16,
                  cornerRadius: 4
                })
              }
              Text(
                this.librarySources().includes(this.librarySource)
                  ? libraryServerLabel(this.librarySource, this.label('本地'))
                  : this.label('全部')
              )
                .fontSize(13)
                .fontColor(mpPrimaryText(this.isDark))
                .fontWeight(FontWeight.Medium)
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(12)
                .fontColor([mpSecondaryText(this.isDark)])
            }
            .padding({ left: 11, right: 10, top: 6, bottom: 6 })
            .borderRadius(999)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .accessibilityText(this.label('切换媒体服务器'))
            .bindMenu(this.librarySourceMenu())
          } else {
            Row({ space: 5 }) {
              HarmonyEntityLogo({
                kind: 'mediaserver',
                value: this.visibleLibraries()[0].serverType || this.visibleLibraries()[0].serverName,
                logoSize: 18,
                cornerRadius: 5
              })
              Text(
                this.visibleLibraries()[0].serverName.length > 0
                  ? libraryServerLabel(this.visibleLibraries()[0].serverName, this.label('本地'))
                  : this.label('全部')
              )
                .fontSize(13)
                .fontColor(this.accentHex)
                .fontWeight(FontWeight.Medium)
              SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(13).fontColor([this.accentHex])
            }
            .onClick(() => this.onOpenLibrary(this.visibleLibraries()[0].id, this.visibleLibraries()[0].serverName))
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        // 本地库无内嵌文字封面时底部叠加轻透名称栏；左上角精巧标记媒体服务器品牌、右上角显示条目数
        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.visibleLibraries(), (lib: MpMediaServerLibrary) => {
              Stack({ alignContent: Alignment.TopEnd }) {
                if (lib.imageUrl.length > 0) {
                  MpRemoteImage({
                    src: lib.imageUrl,
                    imgWidth: this.landscapeCardWidth(),
                    imgHeight: this.landscapeCardHeight(),
                    imgRadius: 16,
                    placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                  })
                  if (lib.serverType === 'local' || lib.serverName === 'MoviePilot Local') {
                    Column() {
                      Blank()
                      Text(lib.name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color.White)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                        .padding({ left: 12, right: 12, top: 14, bottom: 9 })
                        .linearGradient({
                          direction: GradientDirection.Bottom,
                          colors: [['#00000000', 0.0], ['#C8000000', 1.0]]
                        })
                    }
                    .width(this.landscapeCardWidth())
                    .height(this.landscapeCardHeight())
                    .borderRadius(16)
                    .clip(true)
                  }
                } else {
                  Stack({ alignContent: Alignment.Center }) {
                    Column()
                      .width('100%')
                      .height('100%')
                      .linearGradient({
                        angle: 135,
                        colors: this.isDark
                          ? [['#1E2434', 0.0], ['#121520', 0.52], ['#191F2E', 1.0]]
                          : [['#E8EDF5', 0.0], ['#DCE3EE', 0.55], ['#E4E9F2', 1.0]]
                      })
                    SymbolGlyph(libraryFallbackSymbol(lib))
                      .fontSize(42)
                      .fontColor([this.isDark ? '#42FFFFFF' : '#47182431'])
                    Column() {
                      Blank()
                      Text(lib.name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color.White)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                        .padding({ left: 12, right: 12, top: 16, bottom: 9 })
                        .linearGradient({
                          direction: GradientDirection.Bottom,
                          colors: [['#00000000', 0.0], ['#B8000000', 1.0]]
                        })
                    }
                    .width('100%')
                    .height('100%')
                  }
                  .width(this.landscapeCardWidth())
                  .height(this.landscapeCardHeight())
                  .borderRadius(16)
                  .clip(true)
                }

                Stack() {
                  HarmonyEntityLogo({
                    kind: 'mediaserver',
                    value: lib.serverType || lib.serverName,
                    logoSize: 18,
                    cornerRadius: 5
                  })
                }
                .width(26)
                .height(26)
                .borderRadius(8)
                .backgroundColor('#92000000')
                .position({ left: 8, top: 8 })

                if (lib.itemCount !== undefined && lib.itemCount >= 0) {
                  Text(formatCommaInt(lib.itemCount))
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color.White)
                    .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                    .borderRadius(12)
                    .backgroundColor('#99000000')
                    .border({ width: 0.6, color: '#38FFFFFF', radius: 12 })
                    .margin(8)
                }
              }
              .shadow({ radius: 10, color: this.isDark ? '#30000000' : '#14000000', offsetY: 4 })
              .onClick(() => this.onOpenLibrary(lib.id, lib.serverName))
            }, (lib: MpMediaServerLibrary) => `${lib.serverName.length}:${lib.serverName}|${lib.id}`)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
    }
  }

  @Builder
  categoriesShelf() {
    Column({ space: 12 }) {
      Row() {
        Text(this.label('分类浏览'))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_forward'))
          .fontSize(15)
          .fontColor([mpSecondaryText(this.isDark)])
          .accessibilityText(this.label('查看全部分类探索'))
          .onClick(() => this.onOpenExplore('tmdb_movies'))
      }
      .width('100%')

      Grid() {
        ForEach(this.categoryEntries(), (cat: CategoryEntryDef) => {
          GridItem() {
            Column() {
              CinematicPanel({ panelPadding: 12, cornerRadius: 18, interactive: true }) {
                Row({ space: 12 }) {
                  if (cat.posterUrl.length > 0) {
                    MpRemoteImage({
                      src: cat.posterUrl,
                      imgWidth: 42,
                      imgHeight: 62,
                      imgRadius: 9,
                      placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                    })
                  } else {
                    Stack({ alignContent: Alignment.Center }) {
                      HarmonyEntityLogo({
                        kind: 'media_source',
                        value: cat.sourceKey,
                        logoSize: 28,
                        cornerRadius: 8
                      })
                    }
                    .width(42)
                    .height(62)
                    .borderRadius(9)
                    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  }
                  Column({ space: 3 }) {
                    Text(cat.title === 'TheMovieDB' ? cat.title : this.label(cat.title))
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (cat.subtitle.length > 0) {
                      Text(this.label(cat.subtitle))
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(1)
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  SymbolGlyph($r('sys.symbol.chevron_forward'))
                    .fontSize(13)
                    .fontColor([mpMutedText(this.isDark)])
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }
            }
            .width('100%')
            .onClick(() => this.onOpenExplore(cat.sourceKey))
          }
        }, (cat: CategoryEntryDef) => `${cat.sourceKey}_${cat.posterUrl}`)
      }
      .columnsTemplate(this.categoriesColumnsTemplate())
      .columnsGap(12)
      .rowsGap(12)
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({
      left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
      right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
    })
  }

  /** 汇总发现页已知收藏键，供最新入库与继续观看卡片判断收藏状态。 */
  private discoverFavoriteKeys(): string[] {
    const keys: string[] = [];
    for (let i = 0; i < this.favoriteItems.length; i++) {
      const it = this.favoriteItems[i];
      const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
      if (it.serverName.length > 0 && sid.length > 0) {
        keys.push(`${it.serverName}::${sid}`);
      }
    }
    return keys;
  }

  /** 判断继续观看条目是否已被收藏。 */
  private isContinueFavorited(entry: MpMediaItem): boolean {
    const sid = (entry.serverItemId && entry.serverItemId.length > 0) ? entry.serverItemId : entry.id;
    if (this.discoverFavoriteKeys().includes(`${entry.serverName}::${sid}`)) {
      return true;
    }
    return entry.favorite === true;
  }

  /** 从发现页的继续观看、最新入库和我的收藏栏目中即时移除已删除条目。 */
  private removeDeletedFromDiscover(itemId: string, server: string): void {
    const keep = (it: MpMediaItem): boolean => {
      const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
      return !(sid === itemId && (server.length === 0 || it.serverName === server));
    };
    this.continueItems = this.continueItems.filter(keep);
    this.recentItems = this.recentItems.filter(keep);
    this.favoriteItems = this.favoriteItems.filter(keep);
  }

  /** 递增发现页关联的全局同步版本号。 */
  private bumpDiscoverSyncRevision(key: string): void {
    const current = AppStorage.get<number>(key) ?? 0;
    AppStorage.setOrCreate<number>(key, current + 1);
  }

  /** 弹出原生确认框，确认后同步删除继续观看卡片对应的媒体服务器条目。 */
  private confirmDeleteContinueItem(entry: MpMediaItem): void {
    const srv = entry.serverName;
    const sid = (entry.serverItemId && entry.serverItemId.length > 0) ? entry.serverItemId : entry.id;
    if (srv.length === 0 || sid.length === 0) { return; }
    try {
      this.getUIContext().showAlertDialog({
        title: this.label('删除媒体'),
        message: this.label(
          '确定要从媒体服务器删除「%@」吗？此操作会同步删除媒体服务器中的对应条目及媒体文件，且无法恢复。',
          entry.title
        ),
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: this.label('取消'),
          action: () => {}
        },
        secondaryButton: {
          value: this.label('确认删除'),
          fontColor: '#FF3B30',
          action: () => {
            this.executeDeleteContinueItem(srv, sid);
          }
        }
      });
    } catch { /* 页面已离开 */ }
  }

  /** 执行继续观看条目的媒体服务器删除操作。 */
  private async executeDeleteContinueItem(srv: string, sid: string): Promise<void> {
    const res = await MoviePilotRepository.shared().deleteMediaServerItem(srv, sid);
    try { promptAction.showToast({ message: res.message, duration: 2200 }); } catch { /* ignore */ }
    if (res.success) {
      this.removeDeletedFromDiscover(sid, srv);
      this.bumpDiscoverSyncRevision(PLAYBACK_SYNC_REVISION_KEY);
      this.bumpDiscoverSyncRevision(FAVORITES_SYNC_REVISION_KEY);
    }
  }

  /** 继续观看卡片长按上下文菜单：查看详情、添加/取消收藏、标记已观看/未观看与同步删除。 */
  @Builder
  private continueCardMenuBuilder(entry: MpMediaItem) {
    Menu() {
      MenuItem({ content: this.label('查看详情') })
        .onClick(() => {
          this.onOpenMedia(entry);
        })
      MenuItem({ content: this.label(this.isContinueFavorited(entry) ? '取消收藏' : '添加收藏') })
        .onClick(async () => {
          const srv = entry.serverName;
          if (srv.length === 0) { return; }
          const targetFav = !this.isContinueFavorited(entry);
          const res = await MoviePilotRepository.shared().setMediaServerFavoriteForItem(entry, srv, targetFav);
          try {
            promptAction.showToast({
              message: res.success ? this.label(targetFav ? '已收藏' : '已取消收藏') : res.message,
              duration: 2000
            });
          } catch { /* ignore */ }
          if (res.success) {
            this.bumpDiscoverSyncRevision(FAVORITES_SYNC_REVISION_KEY);
          }
        })
      MenuItem({ content: this.label(entry.played === true ? '标记为未观看' : '标记为已观看') })
        .onClick(async () => {
          const srv = entry.serverName;
          const sid = (entry.serverItemId && entry.serverItemId.length > 0) ? entry.serverItemId : entry.id;
          if (srv.length === 0 || sid.length === 0) { return; }
          const targetPlayed = entry.played !== true;
          const res = await MoviePilotRepository.shared().setMediaServerPlayed(srv, sid, targetPlayed);
          try {
            promptAction.showToast({
              message: res.success ? this.label(targetPlayed ? '已标记为已观看' : '已标记为未观看') : res.message,
              duration: 2200
            });
          } catch { /* ignore */ }
          if (res.success) {
            this.bumpDiscoverSyncRevision(PLAYBACK_SYNC_REVISION_KEY);
          }
        })
      if (entry.serverName !== 'MoviePilot Local') {
        MenuItem({ content: this.label('删除') })
          .contentFontColor('#FF3B30')
          .onClick(() => {
            this.confirmDeleteContinueItem(entry);
          })
      }
    }
  }

  /** 按稳定模块标识渲染当前语言对应的公网发现栏目（媒体库模块已独立至「片库」主页）。 */
  @Builder
  renderModuleById(modId: string) {
    if (modId === 'movies') {
      DiscoverMediaShelf({
        title: this.label('热门电影'),
        seeAll: this.label('全部'),
        items: this.popularMovies,
        exploreKey: 'tmdb_movies',
        onOpenMedia: (it: MpMediaItem) => this.onOpenMedia(it),
        onOpenExplore: (src: string) => this.onOpenExplore(src),
        onQuickEditSub: (sub: MpSubscribeItem) => { this.activeQuickEditor = sub; this.showQuickEditorSheet = true; }
      })
    } else if (modId === 'tvs') {
      DiscoverMediaShelf({
        title: this.label('热门剧集'),
        seeAll: this.label('全部'),
        items: this.popularTvs,
        exploreKey: 'tmdb_tvs',
        onOpenMedia: (it: MpMediaItem) => this.onOpenMedia(it),
        onOpenExplore: (src: string) => this.onOpenExplore(src),
        onQuickEditSub: (sub: MpSubscribeItem) => { this.activeQuickEditor = sub; this.showQuickEditorSheet = true; }
      })
    } else if (modId === 'trending') {
      this.trendingBackdropShelf()
    } else if (modId === 'douban_music') {
      this.musicShelf()
    } else if (modId === 'douban_showing') {
      DiscoverMediaShelf({
        title: this.label('豆瓣热映'),
        seeAll: this.label('全部'),
        items: this.doubanShowing,
        exploreKey: 'douban_movies',
        onOpenMedia: (it: MpMediaItem) => this.onOpenMedia(it),
        onOpenExplore: (src: string) => this.onOpenExplore(src),
        onQuickEditSub: (sub: MpSubscribeItem) => { this.activeQuickEditor = sub; this.showQuickEditorSheet = true; }
      })
    } else if (modId === 'douban_top250') {
      DiscoverMediaShelf({
        title: this.label('豆瓣 Top250'),
        seeAll: this.label('全部'),
        items: this.doubanTop250,
        exploreKey: 'douban_movies',
        onOpenMedia: (it: MpMediaItem) => this.onOpenMedia(it),
        onOpenExplore: (src: string) => this.onOpenExplore(src),
        onQuickEditSub: (sub: MpSubscribeItem) => { this.activeQuickEditor = sub; this.showQuickEditorSheet = true; }
      })
    } else if (modId === 'categories') {
      this.categoriesShelf()
    } else if (modId.startsWith('plugin_recommend:')) {
      DiscoverMediaShelf({
        title: this.modules.find((m: CustomModulePref) => m.id === modId)?.title ?? this.label('推荐榜单'),
        seeAll: this.label('全部'),
        items: this.pluginRails[modId] ?? [],
        exploreKey: `${modId}|${this.modules.find((m: CustomModulePref) => m.id === modId)?.title ?? '推荐榜单'}`,
        onOpenMedia: (it: MpMediaItem) => this.onOpenMedia(it),
        onOpenExplore: (src: string) => this.onOpenExplore(src),
        onQuickEditSub: (sub: MpSubscribeItem) => { this.activeQuickEditor = sub; this.showQuickEditorSheet = true; }
      })
    }
  }

  @Builder
  private cinemaHeroBackdropLayer() {
    if (this.heroItems.length > 0 && this.scrollOffsetY < this.heroHeightVp() * 0.85) {
      Stack({ alignContent: Alignment.Top }) {
        // 1:1 复刻 iOS `NativeDiscoverHeroBackdropStrip`：
        // 仅挂载当前页及左右相邻 1 张背景，横滑跟手 1:1 平移，上滚 0.07x 视差 + 1.0→1.09 呼吸缩放 + 渐进模糊 + 平滑溶解。
        Stack() {
          ForEach(this.heroItems, (hero: MpMediaItem, idx: number) => {
            if (Math.abs(this.heroSlideDelta(idx)) <= 1) {
              Stack() {
                if ((hero.backdropUrl.length > 0 ? hero.backdropUrl : hero.posterUrl).length > 0) {
                  MpRemoteImage({
                    src: hero.backdropUrl.length > 0 ? hero.backdropUrl : hero.posterUrl,
                    imgWidth: '100%',
                    imgHeight: Math.round(this.heroHeightVp() * 1.08),
                    maxDecodePx: 1280,
                    placeholderColor: HarmonyThemeColors.card(this.isDark, this.paletteId)
                  })
                } else {
                  Column()
                    .width('100%')
                    .height(Math.round(this.heroHeightVp() * 1.08))
                    .linearGradient({
                      angle: 180,
                      colors: this.isDark
                        ? [['#4B3D6B', 0], ['#2F2342', 0.55], ['#241D34', 1]]
                        : [['#DCE6F8', 0], ['#EAF0FA', 0.55], [HarmonyThemeColors.canvas(false, this.paletteId), 1]]
                    })
                }
              }
              .width('100%')
              .height('100%')
              .translate({
                x: this.heroSlideDelta(idx) * this.effectiveHeroWidthVp() + this.heroSwipeOffsetVp
              })
            }
          }, (hero: MpMediaItem) => `bg_${hero.id}`)
        }
        .width('100%')
        .height(Math.round(this.heroHeightVp() * 1.08))
        .clip(true)
        .scale({
          x: HarmonyHeroMotion.scrollUpScale(this.scrollOffsetY, this.heroHeightVp()),
          y: HarmonyHeroMotion.scrollUpScale(this.scrollOffsetY, this.heroHeightVp()),
          centerX: '50%',
          centerY: '38%'
        })
        .blur(Math.round(this.heroScrollEased() * 18))

        // 顶部状态栏保护暗角（避免亮背景吞噬状态栏图标）
        Column()
          .width('100%')
          .height(96)
          .linearGradient({
            angle: 180,
            colors: this.isDark
              ? [['#70000000', 0], ['#2E000000', 0.58], ['#00000000', 1]]
              : [['#4D000000', 0], ['#1F000000', 0.58], ['#00000000', 1]]
          })

        // 底部多段平滑融底至画布色
        Column()
          .width('100%')
          .height(Math.round(this.heroHeightVp() * 1.08))
          .linearGradient({
            angle: 180,
            colors: this.isDark
              ? [
                ['#00000000', 0],
                ['#00000000', 0.36],
                [HarmonyAppearanceStore.withAlpha(HarmonyThemeColors.canvas(true, this.paletteId), '73'), 0.64],
                [HarmonyAppearanceStore.withAlpha(HarmonyThemeColors.canvas(true, this.paletteId), 'DB'), 0.86],
                [HarmonyThemeColors.canvas(true, this.paletteId), 1]
              ]
              : [
                ['#00000000', 0],
                [HarmonyAppearanceStore.withAlpha(HarmonyThemeColors.canvas(false, this.paletteId), '00'), 0.34],
                [HarmonyAppearanceStore.withAlpha(HarmonyThemeColors.canvas(false, this.paletteId), '99'), 0.60],
                [HarmonyAppearanceStore.withAlpha(HarmonyThemeColors.canvas(false, this.paletteId), 'EB'), 0.82],
                [HarmonyThemeColors.canvas(false, this.paletteId), 1]
              ]
          })
      }
      .width('100%')
      .height(Math.round(this.heroHeightVp() * 1.08))
      .translate({ y: -Math.min(this.scrollOffsetY, this.heroHeightVp()) * 0.07 })
      .opacity(Math.max(0, 1 - this.heroScrollEased() * 0.94))
      .hitTestBehavior(HitTestMode.None)
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      // 1. 底层固定影院级沉浸 Hero 背景（与滚动正文分离）
      this.cinemaHeroBackdropLayer()

      // 2. 前景滚动内容层（支持系统下拉刷新）
      Refresh({ refreshing: $$this.refreshing }) {
      Scroll(this.scroller) {
        Column({ space: this.isShortLandscape() ? 16 : 22 }) {
          if (this.loading && this.heroItems.length === 0) {
            HarmonyDiscoverSkeleton()
          } else {
            // 1. 前景透明主视觉轮播（文字/Logo 随列表 1.0x 正常上滚，底层背景以 0.07x 视差溶解）
            if (this.heroItems.length > 0) {
              Swiper() {
                ForEach(this.heroItems, (hero: MpMediaItem) => {
                  Stack({ alignContent: Alignment.Bottom }) {
                    Column({ space: this.isShortLandscape() ? 4 : 8 }) {
                      Stack({ alignContent: Alignment.Center }) {
                        if (!this.heroLogoReadyIds.includes(hero.id)) {
                          Text(hero.title.trim())
                            .fontSize(this.isShortLandscape() ? 20 : (hero.title.trim().length <= 8 ? 32 : 26))
                            .fontWeight(FontWeight.Bolder)
                            .fontColor(this.isDark ? Color.White : mpPrimaryText(false))
                            .letterSpacing(hero.title.trim().length <= 6 ? 1.5 : 0.4)
                            .textAlign(TextAlign.Center)
                            .maxLines(this.isShortLandscape() ? 1 : 2)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .textShadow(this.isDark ? { radius: 12, color: '#94000000', offsetX: 0, offsetY: 3 } : undefined)
                        }
                        if ((this.heroLogos[hero.id] ?? hero.logoUrl).length > 0) {
                          MpRemoteImage({
                            src: this.heroLogos[hero.id] ?? hero.logoUrl,
                            imgWidth: this.isShortLandscape() ? 180 : 278,
                            imgHeight: this.isShortLandscape() ? 50 : 76,
                            fit: ImageFit.Contain,
                            placeholderColor: Color.Transparent,
                            onPixelMapReady: (pm: image.PixelMap | null) => {
                              if (pm !== null && !this.heroLogoReadyIds.includes(hero.id)) {
                                const next = this.heroLogoReadyIds.slice();
                                next.push(hero.id);
                                this.heroLogoReadyIds = next;
                              }
                            }
                          })
                            .opacity(this.heroLogoReadyIds.includes(hero.id) ? 1 : 0)
                            .shadow(this.heroLogoReadyIds.includes(hero.id)
                              ? { radius: this.isDark ? 10 : 16, color: this.isDark ? '#66000000' : '#A6000000', offsetX: 0, offsetY: this.isDark ? 2 : 3 }
                              : { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 })
                        }
                      }
                      .width('100%')
                      Text([
                        hero.type,
                        (hero.year.length > 0 && hero.subtitle.includes(hero.year)) ? '' : hero.year,
                        hero.subtitle
                      ].filter((s: string) => s.length > 0).join(' · '))
                        .fontSize(this.isShortLandscape() ? 12 : 13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.isDark ? '#E6FFFFFF' : mpPrimaryText(false))
                        .opacity(this.isDark ? 1 : 0.85)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (hero.overview.length > 0) {
                        Text(hero.overview)
                          .fontSize(12)
                          .fontColor(this.isDark ? '#CCFFFFFF' : mpSecondaryText(false))
                          .maxLines(this.isShortLandscape() ? 1 : 2)
                          .textAlign(TextAlign.Center)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .constraintSize({ maxWidth: 640 })
                      }
                      Row({ space: 6 }) {
                        if ((this.heroRatings[hero.id] ?? MoviePilotRepository.shared().seedRatingsForItem(hero)).length > 0) {
                          HarmonyMultiRatingsRow({
                            badges: this.heroRatings[hero.id] ?? MoviePilotRepository.shared().seedRatingsForItem(hero),
                            forceLightText: this.isDark,
                            compact: this.isShortLandscape()
                          })
                        } else {
                          SymbolGlyph($r('sys.symbol.star_fill'))
                            .fontSize(13)
                            .fontColor(['#F5C518'])
                          Text(this.label('查看详情'))
                            .fontSize(13)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(this.isDark ? Color.White : mpPrimaryText(false))
                        }
                      }
                      .alignItems(VerticalAlign.Center)
                      .margin({ top: this.isShortLandscape() ? 2 : 4 })
                    }
                    .padding({
                      left: 22,
                      right: 22,
                      bottom: this.isShortLandscape() ? 16 : 30
                    })
                    .alignItems(HorizontalAlign.Center)
                  }
                  .width('100%')
                  .height(this.heroHeightVp())
                  .id(`mp_zoom_hero_${hero.id}`)
                  .onClick(() => {
                    HarmonyMediaZoomStore.captureById(this.getUIContext(), `mp_zoom_hero_${hero.id}`, 0);
                    this.onOpenMedia(hero);
                  })
                }, (hero: MpMediaItem) => hero.id)
              }
              .height(this.heroHeightVp())
              .width('100%')
              .autoPlay(true)
              .interval(5500)
              .indicator(
                Indicator.dot()
                  .itemWidth(6)
                  .itemHeight(6)
                  .selectedItemWidth(6)
                  .selectedItemHeight(6)
                  .selectedColor(this.isDark ? Color.White : mpPrimaryText(false))
                  .color(this.isDark ? '#55FFFFFF' : '#3D000000')
              )
              .onGestureSwipe((index: number, extraInfo: SwiperAnimationEvent) => {
                this.activeHeroIndex = index;
                this.heroSwipeOffsetVp = extraInfo.currentOffset;
              })
              .onAnimationStart((_index: number, targetIndex: number, _extraInfo: SwiperAnimationEvent) => {
                this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseOut }, () => {
                  this.activeHeroIndex = targetIndex;
                  this.heroSwipeOffsetVp = 0;
                });
              })
              .onChange((index: number) => {
                this.activeHeroIndex = index;
                this.heroSwipeOffsetVp = 0;
                this.enrichHeroRatingAt(index);
              })
            } else {
              Column({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.TV_tv')).fontSize(32).fontColor([mpSecondaryText(this.isDark)])
                Text(this.label('暂无推荐内容'))
                  .fontSize(13)
                  .fontColor(mpSecondaryText(this.isDark))
              }
              .width('100%')
              .height(this.heroHeightVp())
              .justifyContent(FlexAlign.Center)
            }

            // 2. 按用户自定义顺序与显隐渲染全部 10 大发现模块
            ForEach(this.modules, (mod: CustomModulePref) => {
              if (mod.enabled && (this.musicEnabled || mod.id !== 'douban_music') && MoviePilotRepository.allowsMediaType(mod.subtitle ?? '')) {
                this.renderModuleById(mod.id)
              }
            }, (mod: CustomModulePref) => `${mod.id}_${mod.enabled}`)

            // 3. 底部管理发现模块入口胶囊（独立居中行，避免受正文左对齐影响）
            Row() {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
                  .fontSize(16)
                  .fontColor([mpPrimaryText(this.isDark)])
                Text(this.label('管理发现模块'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
              }
              .height(42)
              .padding({ left: 20, right: 20 })
              .borderRadius(21)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .border({ width: 0.6, color: HarmonyThemeColors.borderSubtle(this.isDark), radius: 21 })
              .onClick(() => { this.showModulesSheet = true; })
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
          }

          Blank().width(0).height(0).bindSheet($$this.showModulesSheet, this.modulesSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
            detents: [SheetSize.LARGE],
            preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
            blurStyle: BlurStyle.COMPONENT_THIN,
            dragBar: true,
            showClose: false,
            backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
          }))

          MusicAlbumArtistSheetHost({
            visible: $showMusicAlbumSheet,
            seedAlbum: this.selectedMusicAlbum,
            openTrigger: this.musicSheetTrigger,
            onPlayMedia: (req: HarmonyPlaybackRequest) => this.onPlayMedia(req)
          })

          QuickSubscribeEditorSheetHost({
            visible: $showQuickEditorSheet,
            item: this.activeQuickEditor
          })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ bottom: this.isShortLandscape() ? 84 : 128 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .onDidScroll(() => {
        const off = this.scroller.currentOffset();
        const rawY = off ? off.yOffset : 0;
        this.onNavScrollOffset(rawY);
        const clamped = Math.min(480, Math.max(0, rawY));
        if (
          Math.abs(clamped - this.scrollOffsetY) >= 2
          || (clamped === 0 && this.scrollOffsetY !== 0)
          || (clamped === 480 && this.scrollOffsetY !== 480)
        ) {
          this.scrollOffsetY = clamped;
        }
      })
      .width('100%')
      .height('100%')
      }
      .onRefreshing(() => {
        this.loadData().finally(() => { this.refreshing = false; });
      })
      .width('100%')
      .height('100%')

      // 顶部渐进式模糊/柔光面纱（随 scrollOffsetY / 150 平滑插值并向下衰减至透明，无任何生硬底栏遮挡海报）
      NativeTopStatusBarBlur({
        visibilityProgress: Math.min(1, Math.max(0, this.scrollOffsetY / 150)),
        veilHeight: 92
      })
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
  }
}

/** 统一显示本地名称，服务器字段继续用于请求和深度链接。 */
function libraryServerLabel(server: string, local: string): string {
  return server === 'MoviePilot Local' ? local : server;
}

/** 按媒体库类型与名称语义返回大图标占位符号，与 iOS/Android 保持一致，避免用紫色服务器徽标充当封面。 */
function libraryFallbackSymbol(lib: MpMediaServerLibrary): Resource {
  const rawType = (lib.type || '').trim().toLowerCase();
  const rawName = (lib.name || '').trim().toLowerCase();
  const combined = `${rawType} ${rawName}`;
  if (
    rawType === 'music' || rawType === 'audio' || rawType === 'musicvideos' || rawType === 'songs' || rawType === 'albums' ||
    combined.includes('music') || combined.includes('audio') ||
    combined.includes('音乐') || combined.includes('音频') || combined.includes('歌曲') || combined.includes('专辑')
  ) {
    return $r('sys.symbol.music');
  }
  if (
    rawType === 'movie' || rawType === 'movies' || rawType === 'film' ||
    combined.includes('movie') || combined.includes('电影') || combined.includes('影片') || combined.includes('院线')
  ) {
    return $r('sys.symbol.film');
  }
  if (
    rawType === 'tv' || rawType === 'tvshows' || rawType === 'series' || rawType === 'show' || rawType === 'shows' ||
    rawType === 'episode' || rawType === 'anime' || rawType === 'animation' ||
    combined.includes('tvshow') || combined.includes('series') ||
    combined.includes('电视剧') || combined.includes('剧集') || combined.includes('动漫') ||
    combined.includes('动画') || combined.includes('番剧') || combined.includes('综艺') ||
    combined.includes('纪录片') || rawName.endsWith('剧')
  ) {
    return $r('sys.symbol.TV_tv');
  }
  if (
    rawType === 'photo' || rawType === 'photos' || rawType === 'homevideos' || rawType === 'picture' ||
    combined.includes('photo') || combined.includes('照片') || combined.includes('相册') || combined.includes('摄影')
  ) {
    return $r('sys.symbol.picture');
  }
  if (
    rawType === 'book' || rawType === 'books' || rawType === 'audiobook' || rawType === 'audiobooks' ||
    combined.includes('book') || combined.includes('电子书') || combined.includes('图书') || combined.includes('有声书')
  ) {
    return $r('sys.symbol.bookmark');
  }
  return $r('sys.symbol.play_round_rectangle');
}

/** 按首次出现顺序返回有可浏览库的服务器实例。 */
function librarySources(libraries: MpMediaServerLibrary[]): string[] {
  const sources: string[] = [];
  libraries.forEach((lib: MpMediaServerLibrary) => {
    if (lib.serverName.length > 0 && !sources.includes(lib.serverName)) { sources.push(lib.serverName); }
  });
  return sources;
}

/** 单个媒体分库的最新入库横栏结构。 */
interface HarmonyLibraryLatestShelf {
  id: string;
  library: MpMediaServerLibrary;
  items: MpMediaItem[];
  isMusic: boolean;
}

/**
 * 鸿蒙原生「片库」影院主页（1:1 对齐 iOS `NativeLibraryHomePage` 与 Android `LibraryHomeScreen`）：
 * - 顶部提供多服务器切换（单服务器保持极简）与本机 SMB 快捷入口；
 * - 按「继续观看 → 我的收藏（紧凑横向卡）→ 我的媒体库 → 各分库最新入库（无分库返回时自动回退聚合最新入库）」排布；
 * - 支持手机竖屏、折叠屏与平板自适应宽度与卡片比例。
 */
@Component
export struct HarmonyLibraryHomePage {
  @StorageProp(MoviePilotRepository.KEY_LOCAL_LIBRARY_REVISION) @Watch('onExternalSyncChanged') localLibraryRevision: string = '';
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageProp(PLAYBACK_SYNC_REVISION_KEY) @Watch('onExternalSyncChanged') playbackSyncRevision: number = 0;
  @StorageProp(FAVORITES_SYNC_REVISION_KEY) @Watch('onFavoritesSyncChanged') favoritesSyncRevision: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_PALETTE_ID) paletteId: string = 'harmony_blue';
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @Prop isSuperuser: boolean = false;
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onOpenLibrary: (libraryId: string, serverName: string) => void = () => {};
  onOpenFavoritesAll: () => void = () => {};
  onOpenSettings: () => void = () => {};
  onPlayMedia: (req: HarmonyPlaybackRequest) => void = () => {};
  onNavScrollOffset: (offsetY: number) => void = () => {};

  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private loadingShelves: boolean = false;
  @State private mediaServers: string[] = [];
  @State private continueItems: MpMediaItem[] = [];
  @State private libraries: MpMediaServerLibrary[] = [];
  @State private libraryShelves: HarmonyLibraryLatestShelf[] = [];
  @State private fallbackRecentItems: MpMediaItem[] = [];
  @State private favoriteItems: MpMediaItem[] = [];
  @State private librarySource: string = '';
  @StorageProp('mp_tab_scroll_top_nonce') @Watch('onLibraryScrollTopNonceChanged') tabScrollTopNonce: number = 0;
  private loadSeq: number = 0;
  private shelfSeq: number = 0;
  private scroller: Scroller = new Scroller();

  private onLibraryScrollTopNonceChanged(): void {
    const target = AppStorage.get<string>('mp_tab_scroll_top_target') ?? '';
    if (target === 'library') {
      try { this.scroller.scrollEdge(Edge.Top); } catch { /* ignore */ }
    }
  }

  private label(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  private isUntypedOrMixedLibraryType(rawType: string): boolean {
    const t = rawType.trim().toLowerCase();
    return t.length === 0 || t === 'mixed' || t === '未知' || t === 'unknown' || t === 'other' || t === 'folder';
  }

  private isMusicLibrary(lib: MpMediaServerLibrary): boolean {
    const t = lib.type.trim().toLowerCase();
    if (t === 'music' || t === '音乐' || t === 'audio' || t === 'musicalbum' ||
      t === 'music_album' || t === 'musicvideos' || t === '音频' || t === '音乐专辑' ||
      (lib.serverType ?? '').toLowerCase() === 'navidrome') {
      return true;
    }
    if (this.isUntypedOrMixedLibraryType(lib.type)) {
      const lowerName = lib.name.trim().toLowerCase();
      const keywords = ['音乐', 'music', '无损', '歌曲', '唱片', '专辑', 'flac', 'hi-res', 'hires', 'audio', 'ost'];
      return keywords.some((kw: string) => lowerName.includes(kw));
    }
    return false;
  }

  /** 判断单条媒体库条目是否属于音乐专辑、曲目或艺人，防止未知类型音乐分库误用影视竖卡。 */
  private isMusicMediaItem(it: MpMediaItem): boolean {
    const kind = (it.serverItemType ?? '').trim().toLowerCase();
    if (kind === 'musicalbum' || kind === 'music_album' || kind === 'album' ||
      kind === 'audio' || kind === 'track' || kind === 'song' ||
      kind === 'musicartist' || kind === 'artist' || kind === 'musicvideo' || kind === 'playlist') {
      return true;
    }
    const t = it.type.trim().toLowerCase();
    return t === '音乐' || t === 'music' || t === 'audio' || t === '音频' || t === '音乐专辑';
  }

  /** 判断条目是否明确属于电影或剧集，避免混合名称影视库被误识别为音乐库。 */
  private isVideoMediaItem(it: MpMediaItem): boolean {
    const kind = (it.serverItemType ?? '').trim().toLowerCase();
    const t = it.type.trim().toLowerCase();
    return kind === 'movie' || kind === 'series' || kind === 'season' || kind === 'episode' ||
      t === '电影' || t === '电视剧' || t === 'movie' || t === 'series';
  }

  /** 合并音乐专辑副标题与年份并自动去重，避免年份重复出现。 */
  private musicShelfCaption(it: MpMediaItem): string {
    const parts: string[] = [];
    const sub = it.subtitle.trim();
    const yr = it.year.trim();
    if (sub.length > 0) { parts.push(sub); }
    if (yr.length > 0 && !parts.includes(yr)) { parts.push(yr); }
    return parts.join(' · ');
  }

  private effectiveWidth(): number {
    return HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp, this.windowHeightVp);
  }

  private landscapeCardWidth(): number {
    return HarmonyAdaptiveLayout.discoverLandscapeCardWidthVp(this.effectiveWidth());
  }

  private landscapeCardHeight(): number {
    return HarmonyAdaptiveLayout.discoverLandscapeCardHeightVp(this.effectiveWidth());
  }

  private compactCardWidth(): number {
    return HarmonyAdaptiveLayout.discoverCompactLandscapeCardWidthVp(this.effectiveWidth());
  }

  private compactCardHeight(): number {
    return HarmonyAdaptiveLayout.discoverCompactLandscapeCardHeightVp(this.effectiveWidth());
  }

  private musicCardSize(): number {
    return Math.max(120, HarmonyAdaptiveLayout.discoverPosterWidthVp(this.effectiveWidth()));
  }

  /** 拼接紧凑收藏横卡底部副标（如「2026 · 剧情 / 家庭」或「2026 · 电视剧」）。 */
  private favoriteCardCaption(it: MpMediaItem): string {
    const yr = it.year.trim();
    const sub = it.subtitle.trim();
    const kind = (it.serverItemType ?? '').trim().toLowerCase();
    let fallbackType = '';
    if (kind === 'series' || kind === 'tv' || it.type === '电视剧') {
      fallbackType = this.label('电视剧');
    } else if (kind === 'movie' || it.type === '电影') {
      fallbackType = this.label('电影');
    } else if (this.isMusicMediaItem(it)) {
      fallbackType = this.label('音乐');
    }
    const second = sub.length > 0 && sub !== yr ? sub : fallbackType;
    const parts: string[] = [];
    if (yr.length > 0) { parts.push(yr); }
    if (second.length > 0) { parts.push(second); }
    return parts.join(' · ');
  }

  /** 汇总所有可切换媒体服务器（优先后端有序列表含本地媒体库，补齐分库与在看来源）。 */
  private availableServers(): string[] {
    const out: string[] = [];
    const seen = new Set<string>();
    const repo = MoviePilotRepository.shared();
    for (let i = 0; i < this.mediaServers.length; i++) {
      const name = this.mediaServers[i];
      if (name.length === 0 || seen.has(name)) { continue; }
      const srvType = repo.cachedMediaServerType(name).toLowerCase();
      if (!this.musicEnabled && srvType === 'navidrome') { continue; }
      seen.add(name);
      out.push(name);
    }
    const libSrvs = librarySources(this.libraries);
    for (let i = 0; i < libSrvs.length; i++) {
      const name = libSrvs[i];
      if (name.length > 0 && !seen.has(name)) {
        seen.add(name);
        out.push(name);
      }
    }
    return out;
  }

  private activeLibrarySource(): string {
    const servers = this.availableServers();
    if (servers.length === 0) { return ''; }
    return servers.includes(this.librarySource) ? this.librarySource : servers[0];
  }

  private sourceServerType(server: string): string {
    if (server === 'MoviePilot Local') { return 'local'; }
    const hit = this.libraries.find((lib: MpMediaServerLibrary) => lib.serverName === server);
    if (hit && hit.serverType && hit.serverType.length > 0) { return hit.serverType; }
    return MoviePilotRepository.shared().cachedMediaServerType(server);
  }

  private visibleLibraries(): MpMediaServerLibrary[] {
    const active = this.activeLibrarySource();
    return this.libraries.filter((lib: MpMediaServerLibrary) =>
      MoviePilotRepository.allowsMediaType(lib.type) &&
      (this.musicEnabled || !this.isMusicLibrary(lib)) &&
      (active.length === 0 || lib.serverName === active)
    );
  }

  private visibleContinueItems(): MpMediaItem[] {
    const active = this.activeLibrarySource();
    return this.continueItems.filter((it: MpMediaItem) =>
      MoviePilotRepository.allowsMediaType(it.type) &&
      (active.length === 0 || it.serverName === active)
    );
  }

  private visibleFallbackRecent(): MpMediaItem[] {
    const active = this.activeLibrarySource();
    return this.fallbackRecentItems.filter((it: MpMediaItem) =>
      MoviePilotRepository.allowsMediaType(it.type) &&
      (active.length === 0 || it.serverName === active)
    );
  }

  private visibleFavoriteItems(): MpMediaItem[] {
    const active = this.activeLibrarySource();
    return this.favoriteItems.filter((it: MpMediaItem) =>
      MoviePilotRepository.allowsMediaType(it.type) &&
      (active.length === 0 || it.serverName === active)
    );
  }

  /** 为最新入库分库横栏生成包含观看与未看集数状态的渲染键，确保下拉刷新后 ArkUI 立即更新角标。 */
  private libraryShelfRenderKey(shelf: HarmonyLibraryLatestShelf): string {
    return `lhs_${shelf.id}_${shelf.items.map((it: MpMediaItem) => discoverPosterKey(it)).join('|')}`;
  }

  private visiblePerLibraryShelves(): HarmonyLibraryLatestShelf[] {
    const active = this.activeLibrarySource();
    return this.libraryShelves.filter((shelf: HarmonyLibraryLatestShelf) =>
      shelf.items.length > 0 &&
      (this.musicEnabled || !shelf.isMusic) &&
      (active.length === 0 || shelf.library.serverName === active)
    );
  }

  private favoriteKeys(): string[] {
    const keys: string[] = [];
    for (let i = 0; i < this.favoriteItems.length; i++) {
      const it = this.favoriteItems[i];
      const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
      if (it.serverName.length > 0 && sid.length > 0) {
        keys.push(`${it.serverName}::${sid}`);
      }
    }
    return keys;
  }

  aboutToAppear(): void {
    this.librarySource = MediaServerLibraryPreferenceStore.selection(
      this.getUIContext().getHostContext(),
      MoviePilotRepository.shared().accountStorageScope(),
      ''
    );
    this.loadAll();
  }

  private onMusicPolicyChanged(): void {
    if (!this.musicEnabled) {
      this.libraries = this.libraries.filter((lib: MpMediaServerLibrary) => MoviePilotRepository.allowsMediaType(lib.type) && !this.isMusicLibrary(lib));
      this.libraryShelves = this.libraryShelves.filter((s: HarmonyLibraryLatestShelf) => !s.isMusic);
    }
    this.loadAll();
  }

  private onExternalSyncChanged(): void {
    this.loadAll();
  }

  private onFavoritesSyncChanged(): void {
    this.refreshFavoritesOnly();
  }

  private async refreshFavoritesOnly(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    try {
      const favs = await repo.fetchMediaServerFavorites();
      if (owner !== repo.settingsSessionGeneration()) { return; }
      this.favoriteItems = favs.filter((it: MpMediaItem) => MoviePilotRepository.allowsMediaType(it.type));
    } catch { /* ignore */ }
  }

  private selectLibrarySource(server: string): void {
    this.librarySource = server;
    MediaServerLibraryPreferenceStore.saveSelection(
      this.getUIContext().getHostContext(),
      MoviePilotRepository.shared().accountStorageScope(),
      '',
      server
    );
    this.loadPerLibraryLatest(this.visibleLibraries());
  }

  private async loadPerLibraryLatest(targets: MpMediaServerLibrary[]): Promise<void> {
    const seq = ++this.shelfSeq;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const picked = targets.filter((lib: MpMediaServerLibrary) => lib.serverName.length > 0 && lib.id.length > 0).slice(0, 4);
    if (picked.length === 0) {
      this.libraryShelves = [];
      return;
    }
    this.loadingShelves = true;
    try {
      const results = await Promise.all(picked.map(async (lib: MpMediaServerLibrary): Promise<HarmonyLibraryLatestShelf | null> => {
        try {
          const page = await repo.fetchMediaServerLibraryPage(lib.serverName, lib.id, lib.type, '', 'date_created', '', 0, 12);
          const filtered = page.items.filter((it: MpMediaItem) => MoviePilotRepository.allowsMediaType(it.type));
          if (filtered.length === 0) { return null; }
          const musicCount = filtered.filter((it: MpMediaItem) => this.isMusicMediaItem(it)).length;
          const hasVideo = filtered.some((it: MpMediaItem) => this.isVideoMediaItem(it));
          return {
            id: `${lib.serverName}|${lib.id}`,
            library: lib,
            items: filtered,
            isMusic: (this.isMusicLibrary(lib) && (!this.isUntypedOrMixedLibraryType(lib.type) || !hasVideo)) ||
              (musicCount * 2 >= filtered.length)
          };
        } catch {
          return null;
        }
      }));
      if (seq !== this.shelfSeq || owner !== repo.settingsSessionGeneration()) { return; }
      this.libraryShelves = results.filter((s: HarmonyLibraryLatestShelf | null): boolean => s !== null) as HarmonyLibraryLatestShelf[];
    } finally {
      if (seq === this.shelfSeq) {
        this.loadingShelves = false;
      }
    }
  }

  private async loadAll(): Promise<void> {
    const seq = ++this.loadSeq;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    try {
      const servers = await repo.orderedMediaServers();
      if (seq !== this.loadSeq || owner !== repo.settingsSessionGeneration()) { return; }
      this.mediaServers = servers.filter((name: string) =>
        this.musicEnabled || repo.cachedMediaServerType(name).toLowerCase() !== 'navidrome'
      );
      const rows = await Promise.all([
        repo.fetchContinueWatching(servers).catch((): MpMediaItem[] => []),
        repo.fetchMediaServerLibraries(servers).catch((): MpMediaServerLibrary[] => []),
        repo.fetchRecentlyAdded(servers).catch((): MpMediaItem[] => []),
        repo.fetchMediaServerFavorites().catch((): MpMediaItem[] => [])
      ]);
      if (seq !== this.loadSeq || owner !== repo.settingsSessionGeneration()) { return; }
      this.continueItems = rows[0].filter((it: MpMediaItem) => MoviePilotRepository.allowsMediaType(it.type));
      this.libraries = rows[1].filter((lib: MpMediaServerLibrary) =>
        MoviePilotRepository.allowsMediaType(lib.type) && (this.musicEnabled || !this.isMusicLibrary(lib))
      );
      this.fallbackRecentItems = rows[2].filter((it: MpMediaItem) => MoviePilotRepository.allowsMediaType(it.type)).slice(0, 14);
      this.favoriteItems = rows[3].filter((it: MpMediaItem) => MoviePilotRepository.allowsMediaType(it.type));
      this.loading = false;
      await this.loadPerLibraryLatest(this.visibleLibraries());
      if (seq === this.loadSeq) {
        this.refreshing = false;
      }
    } catch {
      if (seq === this.loadSeq) {
        this.loading = false;
        this.refreshing = false;
      }
    }
  }

  private removeDeletedItem(itemId: string, server: string): void {
    const keep = (it: MpMediaItem): boolean => {
      const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
      return !(sid === itemId && (server.length === 0 || it.serverName === server));
    };
    this.continueItems = this.continueItems.filter(keep);
    this.fallbackRecentItems = this.fallbackRecentItems.filter(keep);
    this.favoriteItems = this.favoriteItems.filter(keep);
    this.libraryShelves = this.libraryShelves
      .map((s: HarmonyLibraryLatestShelf): HarmonyLibraryLatestShelf => ({
        id: s.id,
        library: s.library,
        items: s.items.filter(keep),
        isMusic: s.isMusic
      }))
      .filter((s: HarmonyLibraryLatestShelf) => s.items.length > 0);
  }

  private async playContinueItem(entry: MpMediaItem): Promise<void> {
    try {
      const req = await buildContinuePlaybackRequest(entry);
      if (req) {
        this.onPlayMedia(req);
        return;
      }
    } catch { /* fallback to detail */ }
    this.onOpenMedia(entry);
  }

  /** 右上角当前媒体服务器切换菜单（含本地媒体库）。 */
  @Builder
  private librarySourceMenu() {
    Menu() {
      ForEach(this.availableServers(), (server: string) => {
        MenuItem({ content: (this.activeLibrarySource() === server ? '✓ ' : '') + libraryServerLabel(server, this.label('本地')) })
          .onClick(() => {
            if (server !== this.activeLibrarySource()) {
              this.selectLibrarySource(server);
            }
          })
      }, (server: string) => server)
    }
  }

  /** 顶栏右上角当前媒体服务器图标按钮。 */
  @Builder
  private libraryServerSwitchButton() {
    Button({ type: ButtonType.Circle }) {
      HarmonyEntityLogo({
        kind: 'mediaserver',
        value: this.sourceServerType(this.activeLibrarySource()),
        logoSize: 22,
        cornerRadius: 6
      })
    }
    .width(40)
    .height(40)
    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(this.label('切换媒体服务器'))
    .bindMenu(this.librarySourceMenu())
  }

  private isContinueFavorited(entry: MpMediaItem): boolean {
    const sid = (entry.serverItemId && entry.serverItemId.length > 0) ? entry.serverItemId : entry.id;
    if (this.favoriteKeys().includes(`${entry.serverName}::${sid}`)) {
      return true;
    }
    return entry.favorite === true;
  }

  private confirmDeleteLibraryItem(entry: MpMediaItem): void {
    const srv = entry.serverName;
    const sid = (entry.serverItemId && entry.serverItemId.length > 0) ? entry.serverItemId : entry.id;
    if (srv.length === 0 || sid.length === 0 || srv === 'MoviePilot Local') { return; }
    try {
      this.getUIContext().showAlertDialog({
        title: this.label('删除媒体'),
        message: this.label(
          '确定要从媒体服务器删除「%@」吗？此操作会同步删除媒体服务器中的对应条目及媒体文件，且无法恢复。',
          entry.title
        ),
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: { value: this.label('取消'), action: () => {} },
        secondaryButton: {
          value: this.label('确认删除'),
          fontColor: '#FF3B30',
          action: () => {
            MoviePilotRepository.shared().deleteMediaServerItem(srv, sid).then((res) => {
              try { promptAction.showToast({ message: res.message, duration: 2200 }); } catch { /* ignore */ }
              if (res.success) {
                this.removeDeletedItem(sid, srv);
                const pb = AppStorage.get<number>(PLAYBACK_SYNC_REVISION_KEY) ?? 0;
                AppStorage.setOrCreate<number>(PLAYBACK_SYNC_REVISION_KEY, pb + 1);
                const fv = AppStorage.get<number>(FAVORITES_SYNC_REVISION_KEY) ?? 0;
                AppStorage.setOrCreate<number>(FAVORITES_SYNC_REVISION_KEY, fv + 1);
              }
            }).catch(() => {});
          }
        }
      });
    } catch { /* 页面已离开 */ }
  }

  @Builder
  private continueCardContextMenu(entry: MpMediaItem) {
    Menu() {
      MenuItem({ content: this.label('查看详情') })
        .onClick(() => this.onOpenMedia(entry))
      MenuItem({ content: this.label(this.isContinueFavorited(entry) ? '取消收藏' : '添加收藏') })
        .onClick(async () => {
          const srv = entry.serverName;
          if (srv.length === 0) { return; }
          const targetFav = !this.isContinueFavorited(entry);
          const res = await MoviePilotRepository.shared().setMediaServerFavoriteForItem(entry, srv, targetFav);
          try {
            promptAction.showToast({
              message: res.success ? this.label(targetFav ? '已收藏' : '已取消收藏') : res.message,
              duration: 2000
            });
          } catch { /* ignore */ }
          if (res.success) {
            const cur = AppStorage.get<number>(FAVORITES_SYNC_REVISION_KEY) ?? 0;
            AppStorage.setOrCreate<number>(FAVORITES_SYNC_REVISION_KEY, cur + 1);
          }
        })
      MenuItem({ content: this.label(entry.played === true ? '标记为未观看' : '标记为已观看') })
        .onClick(async () => {
          const srv = entry.serverName;
          const sid = (entry.serverItemId && entry.serverItemId.length > 0) ? entry.serverItemId : entry.id;
          if (srv.length === 0 || sid.length === 0) { return; }
          const targetPlayed = entry.played !== true;
          const res = await MoviePilotRepository.shared().setMediaServerPlayed(srv, sid, targetPlayed);
          try {
            promptAction.showToast({
              message: res.success ? this.label(targetPlayed ? '已标记为已观看' : '已标记为未观看') : res.message,
              duration: 2200
            });
          } catch { /* ignore */ }
          if (res.success) {
            const cur = AppStorage.get<number>(PLAYBACK_SYNC_REVISION_KEY) ?? 0;
            AppStorage.setOrCreate<number>(PLAYBACK_SYNC_REVISION_KEY, cur + 1);
          }
        })
      if (entry.serverName.length > 0 && entry.serverName !== 'MoviePilot Local') {
        MenuItem({ content: this.label('删除') })
          .contentFontColor('#FF3B30')
          .onClick(() => this.confirmDeleteLibraryItem(entry))
      }
    }
  }

  @Builder
  private continueSection() {
    if (this.visibleContinueItems().length > 0) {
      Column({ space: 12 }) {
        Text(this.label('继续观看'))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .width('100%')
          .padding({
            left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
            right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
          })

        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.visibleContinueItems(), (entry: MpMediaItem) => {
              Column({ space: 6 }) {
                Stack({ alignContent: Alignment.BottomStart }) {
                  MpRemoteImage({
                    src: entry.backdropUrl || entry.posterUrl,
                    imgWidth: this.landscapeCardWidth(),
                    imgHeight: this.landscapeCardHeight(),
                    imgRadius: 15,
                    placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                  })
                  Column()
                    .width('100%')
                    .height(54)
                    .linearGradient({ angle: 180, colors: [['#00000000', 0], ['#C8000000', 1]] })
                  Column({ space: 6 }) {
                    Row() {
                      Text(entry.percent > 0
                        ? this.label('看到 %d%%', Math.round(entry.percent))
                        : (entry.subtitle || this.label('继续观看')))
                        .fontSize(11)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color.White)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Stack() {
                        SymbolGlyph($r('sys.symbol.play_fill'))
                          .fontSize(12)
                          .fontColor([Color.White])
                      }
                      .width(24)
                      .height(24)
                      .borderRadius(12)
                      .backgroundColor('#55000000')
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    Stack({ alignContent: Alignment.Start }) {
                      Row().width('100%').height(3).borderRadius(1.5).backgroundColor('#44FFFFFF')
                      Row().width(`${Math.min(100, Math.max(0, entry.percent))}%`).height(3).borderRadius(1.5).backgroundColor(Color.White)
                    }
                    .width('100%')
                    .height(3)
                    .clip(true)
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10, bottom: 10 })
                }
                .width(this.landscapeCardWidth())
                .height(this.landscapeCardHeight())
                .borderRadius(15)
                .clip(true)
                .border({ width: 0.6, color: this.isDark ? '#22FFFFFF' : '#14000000', radius: 15 })

                Text(entry.title)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                if (entry.subtitle.length > 0) {
                  Text(entry.subtitle)
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
              }
              .width(this.landscapeCardWidth())
              .alignItems(HorizontalAlign.Start)
              .onClick(() => this.playContinueItem(entry))
              .bindContextMenu(this.continueCardContextMenu(entry), ResponseType.LongPress)
            }, (entry: MpMediaItem) => `libcw_${discoverMediaKey(entry)}_${Math.round(entry.percent)}`)
          }
          .alignItems(VerticalAlign.Top)
          .padding({
            left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
            right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
          })
        }
        .scrollable(ScrollDirection.Horizontal)
        .align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private favoriteCardContextMenu(it: MpMediaItem) {
    Menu() {
      MenuItem({ content: this.label('取消收藏') })
        .onClick(async () => {
          const srv = it.serverName;
          const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
          const res = await MoviePilotRepository.shared().setMediaServerFavoriteForItem(it, srv, false);
          try {
            promptAction.showToast({
              message: res.success ? this.label('已取消收藏') : res.message,
              duration: 2000
            });
          } catch { /* ignore */ }
          if (res.success) {
            this.favoriteItems = this.favoriteItems.filter((row: MpMediaItem) => {
              const rowId = (row.serverItemId && row.serverItemId.length > 0) ? row.serverItemId : row.id;
              return !(rowId === sid && (srv.length === 0 || row.serverName === srv));
            });
            const cur = AppStorage.get<number>(FAVORITES_SYNC_REVISION_KEY) ?? 0;
            AppStorage.setOrCreate<number>(FAVORITES_SYNC_REVISION_KEY, cur + 1);
          }
        })
      if (!this.isMusicMediaItem(it)) {
        MenuItem({ content: this.label((mediaServerShowsWatchedBadge(it) || it.played === true) ? '标记为未观看' : '标记为已观看') })
          .onClick(async () => {
            const srv = it.serverName;
            const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
            const targetPlayed = !(mediaServerShowsWatchedBadge(it) || it.played === true);
            const res = await MoviePilotRepository.shared().setMediaServerPlayed(srv, sid, targetPlayed);
            try {
              promptAction.showToast({
                message: res.success ? this.label(targetPlayed ? '已标记为已观看' : '已标记为未观看') : res.message,
                duration: 2200
              });
            } catch { /* ignore */ }
            if (res.success) {
              const cur = AppStorage.get<number>(PLAYBACK_SYNC_REVISION_KEY) ?? 0;
              AppStorage.setOrCreate<number>(PLAYBACK_SYNC_REVISION_KEY, cur + 1);
            }
          })
      }
      if (it.serverName.length > 0 && it.serverName !== 'MoviePilot Local') {
        MenuItem({ content: this.label('删除') })
          .contentFontColor('#FF3B30')
          .onClick(() => this.confirmDeleteLibraryItem(it))
      }
    }
  }

  /** 我的收藏：紧凑型 16:9 横向卡片，与继续观看形成清晰的层级轻重对比。 */
  @Builder
  private favoritesSection() {
    if (this.visibleFavoriteItems().length > 0) {
      Column({ space: 12 }) {
        Row() {
          Text(this.label('我的收藏'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          Row({ space: 2 }) {
            Text(this.label('全部')).fontSize(13).fontColor(mpSecondaryText(this.isDark)).fontWeight(FontWeight.Medium)
            SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(13).fontColor([mpSecondaryText(this.isDark)])
          }
          .onClick(() => this.onOpenFavoritesAll())
        }
        .width('100%')
        .padding({
          left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
          right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
        })

        Scroll() {
          Row({ space: 11 }) {
            ForEach(this.visibleFavoriteItems(), (it: MpMediaItem) => {
              Column({ space: 6 }) {
                Stack({ alignContent: Alignment.TopEnd }) {
                  Stack({ alignContent: Alignment.Center }) {
                    if ((it.backdropUrl || it.posterUrl).length > 0) {
                      MpRemoteImage({
                        src: it.backdropUrl || it.posterUrl,
                        imgWidth: this.compactCardWidth(),
                        imgHeight: this.compactCardHeight(),
                        imgRadius: 12,
                        placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                      })
                    } else {
                      SymbolGlyph(this.isMusicMediaItem(it) ? $r('sys.symbol.music') : $r('sys.symbol.film'))
                        .fontSize(24)
                        .fontColor([mpSecondaryText(this.isDark)])
                    }
                  }
                  .width('100%')
                  .height('100%')

                  if (!this.isMusicMediaItem(it) && mediaServerShowsWatchedBadge(it)) {
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph($r('sys.symbol.checkmark'))
                        .fontSize(12)
                        .fontColor([Color.White])
                    }
                    .width(20)
                    .height(20)
                    .borderRadius(10)
                    .backgroundColor('#D922C55E')
                    .margin(6)
                  } else if (!this.isMusicMediaItem(it) && (mediaServerUnplayedEpisodeCount(it) ?? 0) > 0) {
                    Text(`${mediaServerUnplayedEpisodeCount(it) ?? 0}`)
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpOnAccentText(this.accentHex))
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(9)
                      .backgroundColor(this.accentHex)
                      .margin(6)
                  }
                }
                .width(this.compactCardWidth())
                .height(this.compactCardHeight())
                .borderRadius(12)
                .clip(true)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .border({ width: 0.6, color: this.isDark ? '#1FFFFFFF' : '#14000000', radius: 12 })

                Column({ space: 2 }) {
                  Text(it.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  if (this.favoriteCardCaption(it).length > 0) {
                    Text(this.favoriteCardCaption(it))
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                  }
                }
                .width(this.compactCardWidth())
                .alignItems(HorizontalAlign.Start)
              }
              .width(this.compactCardWidth())
              .alignItems(HorizontalAlign.Start)
              .onClick(() => this.onOpenMedia(it))
              .bindContextMenu(this.favoriteCardContextMenu(it), ResponseType.LongPress)
            }, (it: MpMediaItem) => `lhfav_${discoverPosterKey(it)}`)
          }
          .alignItems(VerticalAlign.Top)
          .padding({
            left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
            right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
          })
        }
        .scrollable(ScrollDirection.Horizontal)
        .align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private librariesSection() {
    if (this.visibleLibraries().length > 0) {
      Column({ space: 12 }) {
        Row() {
          Text(this.label('我的媒体库'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          Row({ space: 2 }) {
            Text(this.label('全部')).fontSize(13).fontColor(mpSecondaryText(this.isDark)).fontWeight(FontWeight.Medium)
            SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(13).fontColor([mpSecondaryText(this.isDark)])
          }
          .onClick(() => this.onOpenLibrary(this.visibleLibraries()[0].id, this.visibleLibraries()[0].serverName))
        }
        .width('100%')
        .padding({
          left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
          right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
        })

        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.visibleLibraries(), (lib: MpMediaServerLibrary) => {
              Column({ space: 6 }) {
                Stack({ alignContent: Alignment.TopEnd }) {
                  if (lib.imageUrl.length > 0) {
                    Stack({ alignContent: Alignment.Center }) {
                      Column()
                        .width('100%')
                        .height('100%')
                        .linearGradient({
                          angle: 135,
                          colors: this.isDark
                            ? [['#1E2434', 0.0], ['#121520', 0.52], ['#191F2E', 1.0]]
                            : [['#E8EDF5', 0.0], ['#DCE3EE', 0.55], ['#E4E9F2', 1.0]]
                        })
                      SymbolGlyph(libraryFallbackSymbol(lib))
                        .fontSize(42)
                        .fontColor([this.isDark ? '#42FFFFFF' : '#47182431'])
                      MpRemoteImage({
                        src: lib.imageUrl,
                        imgWidth: this.landscapeCardWidth(),
                        imgHeight: this.landscapeCardHeight(),
                        imgRadius: 15,
                        placeholderColor: Color.Transparent
                      })
                    }
                    .width(this.landscapeCardWidth())
                    .height(this.landscapeCardHeight())
                    .borderRadius(15)
                    .clip(true)
                    if (lib.serverType === 'local' || lib.serverName === 'MoviePilot Local') {
                      Column() {
                        Blank()
                        Text(lib.name)
                          .fontSize(14)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(Color.White)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                          .padding({ left: 12, right: 12, top: 14, bottom: 9 })
                          .linearGradient({ direction: GradientDirection.Bottom, colors: [['#00000000', 0.0], ['#C8000000', 1.0]] })
                      }
                      .width(this.landscapeCardWidth())
                      .height(this.landscapeCardHeight())
                      .borderRadius(15)
                      .clip(true)
                    }
                  } else {
                    Stack({ alignContent: Alignment.Center }) {
                      Column()
                        .width('100%')
                        .height('100%')
                        .linearGradient({
                          angle: 135,
                          colors: this.isDark
                            ? [['#1E2434', 0.0], ['#121520', 0.52], ['#191F2E', 1.0]]
                            : [['#E8EDF5', 0.0], ['#DCE3EE', 0.55], ['#E4E9F2', 1.0]]
                        })
                      SymbolGlyph(libraryFallbackSymbol(lib))
                        .fontSize(42)
                        .fontColor([this.isDark ? '#42FFFFFF' : '#47182431'])
                      Column() {
                        Blank()
                        Text(lib.name)
                          .fontSize(14)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(Color.White)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                          .padding({ left: 12, right: 12, top: 16, bottom: 9 })
                          .linearGradient({ direction: GradientDirection.Bottom, colors: [['#00000000', 0.0], ['#B8000000', 1.0]] })
                      }
                      .width('100%')
                      .height('100%')
                    }
                    .width(this.landscapeCardWidth())
                    .height(this.landscapeCardHeight())
                    .borderRadius(15)
                    .clip(true)
                  }

                  if (lib.itemCount !== undefined && lib.itemCount >= 0) {
                    Text(formatCommaInt(lib.itemCount))
                      .fontSize(11)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(Color.White)
                      .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                      .borderRadius(12)
                      .backgroundColor('#99000000')
                      .border({ width: 0.6, color: '#38FFFFFF', radius: 12 })
                      .margin(8)
                  }
                }
                .width(this.landscapeCardWidth())
                .height(this.landscapeCardHeight())
                .borderRadius(15)
                .clip(true)
                .border({ width: 0.6, color: this.isDark ? '#1FFFFFFF' : '#14000000', radius: 15 })

                if (lib.imageUrl.length > 0 && lib.serverType !== 'local' && lib.serverName !== 'MoviePilot Local') {
                  Text(lib.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width(this.landscapeCardWidth())
                }
              }
              .width(this.landscapeCardWidth())
              .alignItems(HorizontalAlign.Start)
              .onClick(() => this.onOpenLibrary(lib.id, lib.serverName))
            }, (lib: MpMediaServerLibrary) => `lh_${lib.serverName}_${lib.id}`)
          }
          .alignItems(VerticalAlign.Top)
          .padding({
            left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
            right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
          })
        }
        .scrollable(ScrollDirection.Horizontal)
        .align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private musicShelfSection(shelf: HarmonyLibraryLatestShelf) {
    Column({ space: 12 }) {
      Row() {
        Text(this.label('最新 · %@', shelf.library.name))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .layoutWeight(1)
        Row({ space: 2 }) {
          Text(this.label('全部')).fontSize(13).fontColor(mpSecondaryText(this.isDark)).fontWeight(FontWeight.Medium)
          SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(13).fontColor([mpSecondaryText(this.isDark)])
        }
        .onClick(() => this.onOpenLibrary(shelf.library.id, shelf.library.serverName))
      }
      .width('100%')
      .padding({
        left: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp),
        right: HarmonyAdaptiveLayout.horizontalMargin(this.windowWidthVp)
      })

      Scroll() {
        Row({ space: 12 }) {
          ForEach(shelf.items, (it: MpMediaItem) => {
            Column({ space: 6 }) {
              Stack() {
                if (it.posterUrl.length > 0) {
                  MpRemoteImage({
                    src: it.posterUrl,
                    imgWidth: this.musicCardSize(),
                    imgHeight: this.musicCardSize(),
                    imgRadius: 14,
                    placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                  })
                } else {
                  Stack() {
                    SymbolGlyph($r('sys.symbol.music')).fontSize(32).fontColor([this.accentHex])
                  }
                  .width(this.musicCardSize()).height(this.musicCardSize()).borderRadius(14).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                }
              }
              .borderRadius(14)
              .border({ width: 0.6, color: this.isDark ? '#1FFFFFFF' : '#14000000', radius: 14 })
              Text(it.title)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(mpPrimaryText(this.isDark))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width(this.musicCardSize())
              if (this.musicShelfCaption(it).length > 0) {
                Text(this.musicShelfCaption(it))
                  .fontSize(11)
                  .fontColor(mpSecondaryText(this.isDark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(this.musicCardSize())
              }
            }
            .alignItems(HorizontalAlign.Start)
            .onClick(() => this.onOpenMedia(it))
            .bindContextMenu(this.favoriteCardContextMenu(it), ResponseType.LongPress)
          }, (it: MpMediaItem) => `lhm_${shelf.id}_${it.id}`)
        }
        .padding({
          left: HarmonyAdaptiveLayout.horizontalMargin(this.effectiveWidth()),
          right: HarmonyAdaptiveLayout.horizontalMargin(this.effectiveWidth())
        })
      }
      .scrollable(ScrollDirection.Horizontal)
      .align(Alignment.Start)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  private hasAnyContent(): boolean {
    return this.visibleContinueItems().length > 0 ||
      this.visibleLibraries().length > 0 ||
      this.visiblePerLibraryShelves().length > 0 ||
      this.visibleFallbackRecent().length > 0 ||
      this.visibleFavoriteItems().length > 0;
  }

  build() {
    Column() {
      HarmonyPageHeader({
        title: this.label('片库'),
        hasCustomTrailing: this.availableServers().length > 1
      }) {
        this.libraryServerSwitchButton()
      }

      Refresh({ refreshing: $$this.refreshing }) {
        Scroll(this.scroller) {
          Column({ space: 22 }) {
            if (this.loading && !this.hasAnyContent()) {
              HarmonyPosterGridSkeleton({ fillViewport: false, bottomPadding: 24 })
            } else if (!this.hasAnyContent()) {
              Column({ space: 12 }) {
                CinematicPanel({ panelPadding: 24, cornerRadius: 22 }) {
                  Column({ space: 12 }) {
                    SymbolGlyph($r('sys.symbol.play_round_rectangle'))
                      .fontSize(36)
                      .fontColor([this.accentHex])
                    Text(this.label('暂无可用媒体库'))
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                    Text(this.label('请确认已连接媒体服务器并完成片库同步，或下拉重试。'))
                      .fontSize(13)
                      .fontColor(mpSecondaryText(this.isDark))
                      .textAlign(TextAlign.Center)
                    Row({ space: 10 }) {
                      Button(this.label('重新加载'))
                        .height(38)
                        .borderRadius(19)
                        .backgroundColor(this.accentHex)
                        .fontColor(mpOnAccentText(this.accentHex))
                        .fontSize(13)
                        .onClick(() => {
                          this.refreshing = true;
                          this.loadAll();
                        })
                      if (this.isSuperuser) {
                        Button(this.label('媒体服务器'))
                          .height(38)
                          .borderRadius(19)
                          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                          .fontColor(mpPrimaryText(this.isDark))
                          .fontSize(13)
                          .onClick(() => this.onOpenSettings())
                      }
                    }
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Center)
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 32 })
            } else {
              this.continueSection()
              this.favoritesSection()
              this.librariesSection()

              if (this.visiblePerLibraryShelves().length > 0) {
                ForEach(this.visiblePerLibraryShelves(), (shelf: HarmonyLibraryLatestShelf) => {
                  if (shelf.isMusic) {
                    this.musicShelfSection(shelf)
                  } else {
                    DiscoverMediaShelf({
                      title: this.label('最新 · %@', shelf.library.name),
                      seeAll: this.label('全部'),
                      showSeeAllText: true,
                      items: shelf.items,
                      showWatchState: true,
                      favoriteKeys: this.favoriteKeys(),
                      exploreKey: `lib:${shelf.library.serverName}|${shelf.library.id}`,
                      onOpenMedia: (it: MpMediaItem) => this.onOpenMedia(it),
                      onOpenExplore: (_src: string) => this.onOpenLibrary(shelf.library.id, shelf.library.serverName),
                      onMediaServerDeleted: (itemId: string, server: string) => this.removeDeletedItem(itemId, server)
                    })
                  }
                }, (shelf: HarmonyLibraryLatestShelf) => this.libraryShelfRenderKey(shelf))
              } else if (!this.loadingShelves && this.visibleFallbackRecent().length > 0) {
                DiscoverMediaShelf({
                  title: this.label('最新入库'),
                  seeAll: this.label('全部'),
                  showSeeAllText: true,
                  items: this.visibleFallbackRecent(),
                  showWatchState: true,
                  favoriteKeys: this.favoriteKeys(),
                  exploreKey: '',
                  onOpenMedia: (it: MpMediaItem) => this.onOpenMedia(it),
                  onOpenExplore: (_src: string) => {},
                  onMediaServerDeleted: (itemId: string, server: string) => this.removeDeletedItem(itemId, server)
                })
              }
            }
          }
          .width('100%')
          .padding({ top: 8, bottom: 128 })
        }
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .onDidScroll(() => {
          const off = this.scroller.currentOffset();
          this.onNavScrollOffset(off ? off.yOffset : 0);
        })
      }
      .onRefreshing(() => {
        this.loadAll();
      })
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}

/**
 * 鸿蒙独立全屏媒体库浏览页（对齐 iOS + 顶部大胶囊媒体库分页 + 实时搜索/排序/类型筛选 + 3 列海报网格）。
 */
@Component
export struct HarmonyMediaServerLibraryPage {
  @Prop rootTab: boolean = false;
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @Prop initialLibraryId: string = '';
  @Prop initialServerName: string = '';
  @State private allLibraries: MpMediaServerLibrary[] = [];
  @State private libraries: MpMediaServerLibrary[] = [];
  @State private activeServer: string = '';
  @State private activeIdx: number = 0;
  @State private keyword: string = '';
  @State private activeSort: string = 'DateCreated';
  @State private activeSortOrder: string = 'Descending';
  @State private activeGenre: string = '';
  @State private activeYear: string = '';
  @State private activePlayedState: string = '';
  @State private genreOptions: string[] = [''];
  @State private yearOptions: string[] = [''];
  private searchDebounceTimer: number = -1;
  private filterOptionsSeq: number = 0;
  @State private alphabet: MpMediaServerBrowseIndexEntry[] = [];
  @State private selectedLetter: number = -1;
  /** 仅在字母栏出现时通知宿主避开右侧的悬浮助手热区。 */
  onIndexVisibilityChange: (visible: boolean) => void = () => {};
  @State private indexStatus: string = '';
  @State private gridAreaHeight: number = 0;
  private readonly pageSize: number = 20;
  private readonly alphabetLabels: string[] = '#ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('');
  private readonly scroller: Scroller = new Scroller();
  private jumpRevision: number = 0;
  private jumpTimer: number = -1;
  @State private items: MpMediaItem[] = [];
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private totalCount: number = 0;
  @State private hasMore: boolean = false;
  @State private loadingMore: boolean = false;
  @State private loadMoreFailed: boolean = false;
  @State private firstStartIndex: number = 0;
  @State private nextStartIndex: number = 0;
  private queryGeneration: number = 0;
  private hasLoadedLibraries: boolean = false;
  private committedKeyword: string = '';
  @StorageProp(PLAYBACK_SYNC_REVISION_KEY) @Watch('onPlaybackRevisionChanged') playbackSyncRevision: number = 0;
  @StorageProp(FAVORITES_SYNC_REVISION_KEY) @Watch('onFavoritesRevisionChanged') favoritesSyncRevision: number = 0;
  @State private favoriteKeys: string[] = [];
  onBack: () => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onOpenPerson: (person: MpCastMember) => void = () => {};

  private readonly sortOptions: string[][] = [
    ['DateCreated', '最近入库'],
    ['PremiereDate', '发行日期'],
    ['CommunityRating', '评分最高'],
    ['SortName', '名称排序']
  ];

  private readonly playedStateOptions: string[][] = [
    ['', '全部状态'],
    ['unplayed', '未看'],
    ['played', '已看']
  ];

  private hasActiveFilters(): boolean {
    return this.activeGenre.length > 0 ||
      this.activeYear.length > 0 ||
      this.activePlayedState.length > 0 ||
      this.activeSort !== 'DateCreated' ||
      this.activeSortOrder !== 'Descending' ||
      this.keyword.trim().length > 0;
  }

  private resetLibraryFilters(): void {
    clearTimeout(this.searchDebounceTimer);
    this.searchDebounceTimer = -1;
    this.keyword = '';
    this.committedKeyword = '';
    this.activeSort = 'DateCreated';
    this.activeSortOrder = 'Descending';
    this.activeGenre = '';
    this.activeYear = '';
    this.activePlayedState = '';
    this.savePreferences();
  }

  private scheduleKeywordSearch(): void {
    clearTimeout(this.searchDebounceTimer);
    this.searchDebounceTimer = setTimeout(() => {
      this.searchDebounceTimer = -1;
      this.loadActiveLibrary();
    }, 350);
  }

  private async loadFilterOptionsForLibrary(lib: MpMediaServerLibrary): Promise<void> {
    const seq = ++this.filterOptionsSeq;
    this.genreOptions = [''];
    this.yearOptions = [''];
    try {
      const repo = MoviePilotRepository.shared();
      if (typeof repo.fetchMediaServerFilterOptions !== 'function') { return; }
      const opts: MpMediaServerFilterOptions = await repo.fetchMediaServerFilterOptions(lib.serverName, lib.id);
      if (seq !== this.filterOptionsSeq) { return; }
      const genres: string[] = [''];
      if (opts && Array.isArray(opts.genres)) {
        for (let i = 0; i < opts.genres.length; i++) {
          const g = (opts.genres[i] ?? '').trim();
          if (g.length > 0 && !genres.includes(g)) { genres.push(g); }
        }
      }
      const years: string[] = [''];
      if (opts && Array.isArray(opts.years)) {
        for (let i = 0; i < opts.years.length; i++) {
          const y = (opts.years[i] ?? '').trim();
          if (y.length > 0 && !years.includes(y)) { years.push(y); }
        }
      }
      this.genreOptions = genres;
      this.yearOptions = years;
      if (this.activeGenre.length > 0 && !genres.includes(this.activeGenre)) {
        this.activeGenre = '';
      }
      if (this.activeYear.length > 0 && !years.includes(this.activeYear)) {
        this.activeYear = '';
      }
    } catch {
      // keep default empty option when server does not expose filter facets
    }
  }

  /** 响应音乐总开关，撤销保留页面中的音乐内容与操作。 */
  private onMusicPolicyChanged(): void {
    this.initLibraries();
  }

  /** 进入媒体库时读取当前账号的分库与保存的偏好，并在首屏就绪后异步拉取筛选维度。 */
  aboutToAppear(): void {
    this.initLibraries().then(() => {
      const lib = this.activeLib();
      if (lib) {
        this.loadFilterOptionsForLibrary(lib).catch(() => {});
      }
    }).catch(() => {});
    this.loadFavoriteKeys();
  }

  /** 收藏变更后刷新本页收藏键集合，确保长按菜单文案实时同步。 */
  private onFavoritesRevisionChanged(): void {
    this.loadFavoriteKeys();
  }

  /** 读取当前用户的收藏条目键集合，作为旧后端接口的收藏状态兜底。 */
  private async loadFavoriteKeys(): Promise<void> {
    try {
      const favs = await MoviePilotRepository.shared().fetchMediaServerFavorites(100, 1);
      const keys: string[] = [];
      for (let i = 0; i < favs.length; i++) {
        const sid = (favs[i].serverItemId && favs[i].serverItemId!.length > 0) ? favs[i].serverItemId! : favs[i].id;
        if (favs[i].serverName.length > 0 && sid.length > 0) {
          keys.push(`${favs[i].serverName}::${sid}`);
        }
      }
      this.favoriteKeys = keys;
    } catch { /* ignore */ }
  }

  /** 返回指定媒体库条目的收藏状态覆盖值。 */
  private favoriteOverrideFor(it: MpMediaItem): number {
    const srv = it.serverName || this.activeLib()?.serverName || this.initialServerName;
    const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
    if (this.favoriteKeys.includes(`${srv}::${sid}`)) { return 1; }
    if (it.favorite === true) { return 1; }
    if (it.favorite === false) { return -1; }
    return 0;
  }

  /** 原地更新单个卡片的收藏键集合。 */
  private applyLocalFavoriteChange(itemId: string, server: string, favorited: boolean): void {
    const key = `${server}::${itemId}`;
    const next = this.favoriteKeys.filter((k: string) => k !== key);
    if (favorited) { next.push(key); }
    this.favoriteKeys = next;
  }

  /** 原地更新单个卡片的观看状态投影。 */
  private applyLocalPlayedChange(itemId: string, played: boolean): void {
    const next: MpMediaItem[] = [];
    for (let i = 0; i < this.items.length; i++) {
      const cur = this.items[i];
      const sid = (cur.serverItemId && cur.serverItemId.length > 0) ? cur.serverItemId : cur.id;
      if (sid === itemId) {
        const updated: MpMediaItem = {
          id: cur.id,
          mediaId: cur.mediaId,
          tmdbId: cur.tmdbId,
          doubanId: cur.doubanId,
          title: cur.title,
          enTitle: cur.enTitle,
          year: cur.year,
          type: cur.type,
          overview: cur.overview,
          vote: cur.vote,
          posterUrl: cur.posterUrl,
          backdropUrl: cur.backdropUrl,
          logoUrl: cur.logoUrl,
          source: cur.source,
          inLibrary: cur.inLibrary,
          serverItemType: cur.serverItemType,
          played: played,
          unplayedCount: played ? 0 : cur.unplayedCount,
          favorite: cur.favorite,
          subtitle: cur.subtitle,
          percent: played ? 100 : 0,
          serverName: cur.serverName,
          playUrl: cur.playUrl,
          serverItemId: cur.serverItemId,
          imdbId: cur.imdbId,
          tvdbId: cur.tvdbId
        };
        next.push(updated);
      } else {
        next.push(cur);
      }
    }
    this.items = next;
  }

  /** 从当前媒体库网格即时移除已删除条目并扣减总数。 */
  private applyLocalDeleted(itemId: string, server: string): void {
    const before = this.items.length;
    this.items = this.items.filter((cur: MpMediaItem) => {
      const sid = (cur.serverItemId && cur.serverItemId.length > 0) ? cur.serverItemId : cur.id;
      const srv = cur.serverName || this.activeLib()?.serverName || this.initialServerName;
      return !(sid === itemId && (server.length === 0 || srv === server));
    });
    const removed = before - this.items.length;
    if (removed > 0 && this.totalCount > 0) {
      this.totalCount = Math.max(0, this.totalCount - removed);
    }
    this.applyLocalFavoriteChange(itemId, server, false);
  }

  /** 页面离开后忽略仍在返回的旧请求，不恢复其他页面或分库的数据。 */
  aboutToDisappear(): void {
    this.queryGeneration++;
    this.jumpRevision++;
    this.filterOptionsSeq++;
    clearTimeout(this.jumpTimer);
    clearTimeout(this.searchDebounceTimer);
  }

  /** 读取可见媒体库并恢复当前选择，不复用其他库的观看数据。 */
  private async initLibraries(): Promise<void> {
    const generation = ++this.queryGeneration;
    const previous = this.hasLoadedLibraries ? this.activeLib() : null;
    this.alphabet = [];
    this.loading = true;
    try {
      const libs = await MoviePilotRepository.shared().fetchMediaServerLibraries();
      if (generation !== this.queryGeneration) { return; }
      this.allLibraries = libs.filter((lib: MpMediaServerLibrary) => MoviePilotRepository.allowsMediaType(lib.type) && (this.musicEnabled || lib.serverType !== 'navidrome'));
      const previousServer = previous?.serverName ?? this.initialServerName;
      const sources = librarySources(this.allLibraries);
      const server = sources.includes(previousServer) ? previousServer : (sources[0] ?? '');
      this.hasLoadedLibraries = true;
      await this.selectServer(server, server === previousServer ? previous?.id ?? this.initialLibraryId : '');
    } catch {
      if (generation === this.queryGeneration) { this.loading = false; }
    }
  }

  /** 切换服务器后只显示其分库，显式入口优先于本机记录。 */
  private async selectServer(server: string, libraryId: string = ''): Promise<void> {
    this.activeServer = server;
    this.libraries = this.allLibraries.filter((lib: MpMediaServerLibrary) => lib.serverName === server);
    const saved = libraryId || MediaServerLibraryPreferenceStore.selection(this.getUIContext().getHostContext(),
      MoviePilotRepository.shared().accountStorageScope(), server);
    const index = this.libraries.findIndex((lib: MpMediaServerLibrary) => lib.id === saved);
    await this.selectLibrary(index < 0 ? 0 : index);
  }

  /** 保存分库选择、清除搜索词并取消过期的分页。 */
  private async selectLibrary(index: number): Promise<void> {
    this.activeIdx = index;
    clearTimeout(this.searchDebounceTimer);
    this.searchDebounceTimer = -1;
    this.keyword = '';
    this.committedKeyword = '';
    this.activePlayedState = '';
    this.activeYear = '';
    this.activeSortOrder = 'Descending';
    this.filterOptionsSeq++;
    this.genreOptions = [''];
    this.yearOptions = [''];
    const lib = this.activeLib();
    if (lib) {
      MediaServerLibraryPreferenceStore.saveSelection(this.getUIContext().getHostContext(),
        MoviePilotRepository.shared().accountStorageScope(), this.activeServer, lib.id);
    }
    this.restorePreferences();
    await this.loadActiveLibrary();
  }

  /** 读取目标媒体库的排序和类型，搜索词只跟随当前页面。 */
  private restorePreferences(): void {
    const lib = this.activeLib();
    if (!lib) { return; }
    const saved = MediaServerLibraryPreferenceStore.restore(
      this.getUIContext().getHostContext(), MoviePilotRepository.shared().accountStorageScope(), lib
    );
    this.activeSort = saved.sort;
    this.activeGenre = saved.genre;
  }

  /** 保存本次选择后重新请求海报，保留当前搜索词。 */
  private savePreferences(): void {
    const lib = this.activeLib();
    if (lib) {
      MediaServerLibraryPreferenceStore.save(
        this.getUIContext().getHostContext(), MoviePilotRepository.shared().accountStorageScope(), lib,
        { sort: this.activeSort, genre: this.activeGenre }
      );
    }
    this.loadActiveLibrary();
  }

  /** 重新加载当前条目快照，名称索引独立请求。 */
  private async loadActiveLibrary(refreshIndex: boolean = false): Promise<void> {
    const generation = ++this.queryGeneration;
    this.jumpRevision++;
    clearTimeout(this.jumpTimer);
    this.loadingMore = false;
    this.alphabet = [];
    this.selectedLetter = -1;
    this.indexStatus = '';
    this.loadMoreFailed = false;
    this.hasMore = false;
    this.nextStartIndex = 0;
    this.firstStartIndex = 0;
    this.totalCount = 0;
    this.items = [];
    this.committedKeyword = this.keyword.trim();
    if (this.libraries.length === 0) {
      this.loading = false;
      this.refreshing = false;
      return;
    }
    const lib = this.libraries[Math.min(this.activeIdx, this.libraries.length - 1)];
    this.loading = true;
    this.scroller.scrollToIndex(0, false, ScrollAlign.START);
    this.loadAlphabet(lib, generation, refreshIndex);
    try {
      const page = await this.fetchBrowsePage(lib, 0);
      if (generation !== this.queryGeneration) { return; }
      this.applyBrowsePage(page, 0, false);
    } catch {
      if (generation === this.queryGeneration) { this.items = []; }
    } finally {
      if (generation === this.queryGeneration) {
        this.loading = false;
        this.refreshing = false;
      }
    }
  }

  /** 网格触底后串行加载续页，切换分库、筛选或刷新后丢弃旧响应。 */
  private async loadNextPage(retry: boolean = false): Promise<void> {
    if (this.loading || this.loadingMore || !this.hasMore || (this.loadMoreFailed && !retry)) { return; }
    const lib = this.activeLib();
    if (!lib) { return; }
    const generation = this.queryGeneration;
    const start = this.nextStartIndex;
    this.loadingMore = true;
    this.loadMoreFailed = false;
    try {
      const page = await this.fetchBrowsePage(lib, start);
      if (generation !== this.queryGeneration) { return; }
      this.applyBrowsePage(page, start, true);
    } catch {
      if (generation === this.queryGeneration) { this.loadMoreFailed = true; }
    } finally {
      if (generation === this.queryGeneration) { this.loadingMore = false; }
    }
  }

  /** 使用当前筛选和排序查询指定起点的一页海报。 */
  private fetchBrowsePage(lib: MpMediaServerLibrary, start: number): Promise<MpMediaServerBrowsePage> {
    return MoviePilotRepository.shared().fetchMediaServerLibraryPage(
      lib.serverName,
      lib.id,
      lib.type,
      this.committedKeyword,
      this.activeSort,
      this.activeGenre,
      start,
      this.pageSize,
      this.activePlayedState,
      this.activeYear,
      this.activeSortOrder
    );
  }

  /** 名称排序时请求全库字母位置，旧后端继续滚动浏览。 */
  private async loadAlphabet(lib: MpMediaServerLibrary, generation: number, refresh: boolean,
    revision: number = this.jumpRevision): Promise<void> {
    if (this.activeSort !== 'SortName') { return; }
    try {
      const index = await MoviePilotRepository.shared().fetchMediaServerBrowseIndex(
        lib, this.committedKeyword, this.activeGenre, refresh
      );
      if (generation === this.queryGeneration && revision === this.jumpRevision) { this.alphabet = index; }
    } catch { /* 保留现有海报列表。 */ }
  }

  /** 本地库点按立即定位，远端库继续合并划动期间的请求。 */
  private selectLetter(index: number): void {
    const letter = this.alphabetLabels[index];
    const entry = this.alphabet.find((row: MpMediaServerBrowseIndexEntry) => row.letter === letter);
    const lib = this.activeLib();
    if (!entry || !lib) { return; }
    this.indexStatus = '';
    const revision = ++this.jumpRevision;
    clearTimeout(this.jumpTimer);
    this.selectedLetter = index;
    if (lib.serverName === 'MoviePilot Local') {
      this.jumpToLetter(letter, revision);
      return;
    }
    const visible = this.items.findIndex((item: MpMediaItem) => (item.serverItemId || item.id) === entry.itemId);
    if (visible >= 0) {
      this.scrollToItem(visible);
      return;
    }
    this.jumpTimer = setTimeout(() => { this.jumpToLetter(letter, revision); }, 100);
  }

  /** 按全库偏移加载目标页，位置过期时刷新一次并重新校验目标。 */
  private async jumpToLetter(letter: string, revision: number): Promise<void> {
    const lib = this.activeLib();
    if (!lib) { return; }
    const local = lib.serverName === 'MoviePilot Local';
    const generation = this.queryGeneration;
    try {
      for (let attempt = 0; attempt < 2; attempt++) {
        if (generation !== this.queryGeneration || revision !== this.jumpRevision) { return; }
        const entry = this.alphabet.find((row: MpMediaServerBrowseIndexEntry) => row.letter === letter);
        if (!entry) { break; }
        const cachedIndex = entry.offset - this.firstStartIndex;
        const cached = this.items[cachedIndex];
        if (local && !this.loading && cached && (cached.serverItemId || cached.id) === entry.itemId) {
          // 保留已加载的后续条目和续页游标，目标位于网格第一列。
          this.items = this.items.slice(cachedIndex);
          this.firstStartIndex = entry.offset;
        } else {
          const start = local ? entry.offset : Math.floor(entry.offset / this.pageSize) * this.pageSize;
          const page = await this.fetchBrowsePage(lib, start);
          if (generation !== this.queryGeneration || revision !== this.jumpRevision) { return; }
          const position = page.items.findIndex((item: MpMediaItem) =>
            (item.serverItemId || item.id) === entry.itemId && MoviePilotRepository.allowsMediaType(item.type));
          if (position < 0 || (local && position !== 0)) {
            if (attempt === 0) { await this.loadAlphabet(lib, generation, true, revision); }
            continue;
          }
          this.applyBrowsePage(page, start, false);
        }
        this.positionIndex(entry.itemId, revision);
        return;
      }
    } catch { /* 当前海报仍可继续浏览。 */ }
    if (generation === this.queryGeneration && revision === this.jumpRevision) {
      this.indexStatus = harmonyText(this.locale, this.getUIContext(), '无法定位到此字母');
      this.jumpTimer = setTimeout(() => { this.indexStatus = ''; }, 2000);
    }
  }

  /** 废弃旧窗口的首屏与续页响应，等网格应用新数据和表头后再滚动。 */
  private positionIndex(itemId: string, revision: number): void {
    const generation = ++this.queryGeneration;
    this.loading = false;
    this.refreshing = false;
    this.loadingMore = false;
    this.loadMoreFailed = false;
    this.getUIContext().postFrameCallback({
      onFrame: (_timestamp: number) => {
        if (generation !== this.queryGeneration || revision !== this.jumpRevision) { return; }
        const position = this.items.findIndex((item: MpMediaItem) => (item.serverItemId || item.id) === itemId);
        if (position >= 0) { this.scrollToItem(position); }
      },
      onIdle: (_timeLeft: number) => {}
    });
  }

  /** 本地库的字母定位直接形成新起点，向下滚动沿用自动续载。 */
  private showPreviousPage(): boolean {
    return this.firstStartIndex > 0 && this.activeLib()?.serverName !== 'MoviePilot Local';
  }

  /** 在网格中定位海报，同时计入搜索表头和可能存在的上一页入口。 */
  private scrollToItem(position: number): void {
    const headerCount = this.showPreviousPage() ? 2 : 1;
    this.scroller.scrollToIndex(position + headerCount, false, ScrollAlign.START);
  }

  /** 将上一页拼接到跳转窗口前，保留其后的分页位置。 */
  private async loadPreviousPage(): Promise<void> {
    const lib = this.activeLib();
    if (!lib || this.firstStartIndex === 0 || this.loadingMore) { return; }
    const generation = this.queryGeneration;
    const start = Math.max(0, this.firstStartIndex - this.pageSize);
    this.loadingMore = true;
    try {
      const page = await this.fetchBrowsePage(lib, start);
      if (generation !== this.queryGeneration) { return; }
      const anchor = this.items[0]?.id;
      const existing = new Set<string>(this.items.map((item: MpMediaItem) => item.id));
      const preceding: MpMediaItem[] = [];
      for (const item of page.items) {
        if (!existing.has(item.id) && MoviePilotRepository.allowsMediaType(item.type)) {
          preceding.push(item);
          existing.add(item.id);
        }
      }
      this.items = preceding.concat(this.items);
      this.firstStartIndex = start;
      const position = this.items.findIndex((item: MpMediaItem) => item.id === anchor);
      if (position >= 0) { this.scrollToItem(position); }
    } catch {
      if (generation === this.queryGeneration) { this.indexStatus = this.label('加载失败，点击重试'); }
    } finally {
      if (generation === this.queryGeneration) { this.loadingMore = false; }
    }
  }

  /** 本页操作和索引状态使用实例的界面语言。 */
  private label(key: string): string {
    return harmonyText(this.locale, this.getUIContext(), key);
  }

  /** 海报按条目编号去重，但总数和续页偏移仍取服务端原始分页数据。 */
  private applyBrowsePage(page: MpMediaServerBrowsePage, start: number, append: boolean): void {
    const keepPrevious = append;
    const merged: MpMediaItem[] = keepPrevious ? this.items.slice() : [];
    const seen = new Set<string>(merged.map((item: MpMediaItem) => item.id));
    for (let i = 0; i < page.items.length; i++) {
      const item = page.items[i];
      if (!seen.has(item.id) && MoviePilotRepository.allowsMediaType(item.type)) {
        merged.push(item);
        seen.add(item.id);
      }
    }
    this.items = merged;
    if (!keepPrevious) { this.firstStartIndex = start; }
    this.totalCount = page.totalCount;
    this.nextStartIndex = page.nextStartIndex;
    this.hasMore = page.hasMore && page.nextStartIndex > start;
  }

  /** 播放状态写回后重新查询库内海报，使计数随当前用户的观看变化更新。 */
  private onPlaybackRevisionChanged(): void {
    if (this.playbackSyncRevision > 0) { this.loadActiveLibrary(); }
  }

  /** 返回当前媒体库，用于限定查询服务器和库标识。 */
  private activeLib(): MpMediaServerLibrary | null {
    if (this.libraries.length === 0) { return null; }
    return this.libraries[Math.min(this.activeIdx, this.libraries.length - 1)];
  }

  /** 按当前窗口宽度计算海报网格列数。 */
  private posterColsCount(): number {
    return HarmonyAdaptiveLayout.posterGridColumns(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp));
  }

  /** 使用统一布局规则生成网格模板。 */
  private gridColumnsTemplate(): string {
    return HarmonyAdaptiveLayout.posterGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp));
  }

  /** 优先显示当前分库的服务器图标，加载中或缺少类型时按来源查找并回退到名称。 */
  private resolvedActiveServerType(): string {
    const active = this.activeLib();
    const activeType = active?.serverType;
    if (activeType) { return activeType; }
    const target = this.activeServer || active?.serverName || this.initialServerName;
    const matched = this.allLibraries.find((lib: MpMediaServerLibrary) => lib.serverName === target);
    return matched?.serverType || target;
  }

  /** 右上角当前服务器图标菜单：支持直接切换媒体服务器。 */
  @Builder
  private serverSwitchMenu() {
    Menu() {
      if (librarySources(this.allLibraries).length === 0) {
        MenuItem({
          content: '✓ ' + libraryServerLabel(this.activeServer || this.initialServerName, harmonyText(this.locale, this.getUIContext(), '本地'))
        })
      } else {
        ForEach(librarySources(this.allLibraries), (server: string) => {
          MenuItem({
            content: (server === this.activeServer ? '✓ ' : '') + libraryServerLabel(server, harmonyText(this.locale, this.getUIContext(), '本地'))
          })
            .onClick(() => {
              if (server !== this.activeServer) {
                this.selectServer(server).then(() => {
                  const lib = this.activeLib();
                  if (lib) { this.loadFilterOptionsForLibrary(lib).catch(() => {}); }
                }).catch(() => {});
              }
            })
        }, (server: string) => server)
      }
    }
  }

  /** 顶栏右上角当前媒体服务器图标按钮。 */
  @Builder
  private serverSwitchButton() {
    Button({ type: ButtonType.Circle }) {
      HarmonyEntityLogo({
        kind: 'mediaserver',
        value: this.resolvedActiveServerType(),
        logoSize: 22,
        cornerRadius: 6
      })
    }
    .width(40)
    .height(40)
    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(harmonyText(this.locale, this.getUIContext(), '切换媒体服务器'))
    .bindMenu(this.serverSwitchMenu())
  }

  /** 渲染原生媒体库网格，并由触底事件继续加载完整分页。 */
  build() {
    Column({ space: 8 }) {
      NativeBackHeader({
        showBack: !this.rootTab,
        title: this.activeLib()?.name ?? '媒体库',
        subtitle: libraryServerLabel(this.activeLib()?.serverName ?? this.initialServerName, harmonyText(this.locale, this.getUIContext(), '本地')),
        hasCustomTrailing: true,
        onBack: () => this.onBack()
      }) {
        this.serverSwitchButton()
      }

      if (this.libraries.length > 1) {
        HarmonyPillTabBar({
          tabs: this.libraries.map((l: MpMediaServerLibrary) => l.name),
          selectedIndex: this.activeIdx,
          scrollable: true,
          onSelect: (idx: number) => {
            if (idx !== this.activeIdx) {
              this.selectLibrary(idx).then(() => {
                const lib = this.activeLib();
                if (lib) { this.loadFilterOptionsForLibrary(lib).catch(() => {}); }
              }).catch(() => {});
            }
          }
        })
      } else if (this.loading) {
        HarmonySkeletonHost({ loadingLabel: '正在加载媒体库分类' }) {
          Row({ space: 10 }) {
            HarmonySkeletonBlock({ blockWidth: 88, blockHeight: 42, cornerRadius: 21, shimmerSweep: true })
            HarmonySkeletonBlock({ blockWidth: 88, blockHeight: 42, cornerRadius: 21, tone: 'subtle' })
            HarmonySkeletonBlock({ blockWidth: 96, blockHeight: 42, cornerRadius: 21, tone: 'subtle' })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 4 })
        }
      }

      Stack({ alignContent: Alignment.End }) {
      Refresh({ refreshing: $$this.refreshing }) {
        Grid(this.scroller) {
          // 全跨度表头 GridItem：搜索框 + 排序/类型胶囊 + 条目计数随列表自然上滚，解放矮横屏海报可视区
          GridItem() {
            Column({ space: 8 }) {
              CinematicPanel({ panelPadding: 6, cornerRadius: 18 }) {
                Row({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.magnifyingglass'))
                    .fontSize(17)
                    .fontColor([mpSecondaryText(this.isDark)])
                    .margin({ left: 8 })
                  TextInput({ placeholder: `搜索「${this.activeLib()?.name ?? '媒体库'}」…`, text: this.keyword })
                    .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
                    .layoutWeight(1)
                    .fontColor(mpPrimaryText(this.isDark))
                    .placeholderColor(mpSecondaryText(this.isDark))
                    .backgroundColor(Color.Transparent)
                    .onChange((v: string) => {
                      this.keyword = v;
                      this.scheduleKeywordSearch();
                    })
                    .onSubmit(() => {
                      clearTimeout(this.searchDebounceTimer);
                      this.searchDebounceTimer = -1;
                      try { this.getUIContext().getFocusController().clearFocus(); } catch { /* ignore */ }
                      this.loadActiveLibrary();
                    })
                  if (this.keyword.length > 0) {
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph($r('sys.symbol.xmark'))
                        .fontSize(12)
                        .fontColor([mpSecondaryText(this.isDark)])
                    }
                    .width(22)
                    .height(22)
                    .margin({ right: 6 })
                    .borderRadius(11)
                    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    .responseRegion({ x: -13, y: -13, width: 48, height: 48 })
                    .accessibilityText('清除搜索')
                    .onClick(() => {
                      clearTimeout(this.searchDebounceTimer);
                      this.searchDebounceTimer = -1;
                      this.keyword = '';
                      this.loadActiveLibrary();
                    })
                  }
                }
                .width('100%')
              }

              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.sortOptions, (opt: string[]) => {
                    NativeAdaptivePill({
                      title: opt[1],
                      selected: this.activeSort === opt[0],
                      trailingSymbol: this.activeSort === opt[0]
                        ? (this.activeSortOrder === 'Ascending' ? 'sys.symbol.arrow_up' : 'sys.symbol.arrow_down')
                        : '',
                      onTap: () => {
                        if (this.activeSort === opt[0]) {
                          this.activeSortOrder = this.activeSortOrder === 'Descending' ? 'Ascending' : 'Descending';
                        } else {
                          this.activeSort = opt[0];
                        }
                        this.savePreferences();
                      }
                    })
                  }, (opt: string[]) => `${opt[0]}_${this.activeSort === opt[0] ? this.activeSortOrder : ''}`)

                  NativeAdaptivePill({
                    title: this.activeSortOrder === 'Ascending' ? '升序' : '降序',
                    leadingSymbol: this.activeSortOrder === 'Ascending' ? 'sys.symbol.arrow_up' : 'sys.symbol.arrow_down',
                    selected: this.activeSortOrder === 'Ascending',
                    onTap: () => {
                      this.activeSortOrder = this.activeSortOrder === 'Descending' ? 'Ascending' : 'Descending';
                      this.loadActiveLibrary();
                    }
                  })

                  if (this.hasActiveFilters()) {
                    NativeAdaptivePill({
                      title: '重置',
                      leadingSymbol: 'sys.symbol.arrow_clockwise',
                      selected: false,
                      onTap: () => this.resetLibraryFilters()
                    })
                  }
                }
              }
              .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
              .scrollBar(BarState.Off)
              .width('100%')

              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.playedStateOptions, (st: string[]) => {
                    NativeAdaptivePill({
                      title: st[1],
                      selected: this.activePlayedState === st[0],
                      onTap: () => {
                        if (this.activePlayedState !== st[0]) {
                          this.activePlayedState = st[0];
                          this.loadActiveLibrary();
                        }
                      }
                    })
                  }, (st: string[]) => `ps_${st[0]}`)

                  if (this.genreOptions.length > 1) {
                    ForEach(this.genreOptions, (g: string) => {
                      NativeAdaptivePill({
                        title: g.length === 0 ? '全部类型' : g,
                        selected: this.activeGenre === g,
                        onTap: () => {
                          this.activeGenre = g;
                          this.savePreferences();
                        }
                      })
                    }, (g: string) => `g_${g}`)
                  }
                }
              }
              .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
              .scrollBar(BarState.Off)
              .width('100%')

              if (this.yearOptions.length > 1) {
                Scroll() {
                  Row({ space: 8 }) {
                    ForEach(this.yearOptions, (y: string) => {
                      NativeAdaptivePill({
                        title: y.length === 0 ? '全部年份' : y,
                        selected: this.activeYear === y,
                        onTap: () => {
                          if (this.activeYear !== y) {
                            this.activeYear = y;
                            this.loadActiveLibrary();
                          }
                        }
                      })
                    }, (y: string) => `y_${y}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
                .scrollBar(BarState.Off)
                .width('100%')
              }

              Row({ space: 6 }) {
                HarmonyEntityLogo({
                  kind: 'mediaserver',
                  value: this.activeLib()?.serverType || this.activeLib()?.serverName || this.initialServerName || 'emby',
                  logoSize: 16,
                  cornerRadius: 4
                })
                if (this.loading) {
                  Column() {
                    HarmonySkeletonHost({ loadingLabel: '正在统计媒体库条目数' }) {
                      HarmonySkeletonBlock({ blockWidth: 108, blockHeight: 13, cornerRadius: 4, tone: 'subtle' })
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                } else {
                  Text(`共 ${this.totalCount} 项${this.activeLib()?.serverName ? ' · ' + libraryServerLabel(this.activeLib()!.serverName, harmonyText(this.locale, this.getUIContext(), '本地')) : ''}`)
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .layoutWeight(1)
                }
              }
              .width('100%')
            }
            .width('100%')
            .padding({ bottom: 2 })
          }
          .columnStart(0)
          .columnEnd(this.posterColsCount() - 1)

          if (this.showPreviousPage()) {
            GridItem() {
              NativeAdaptivePill({
                title: this.label('加载上一页'),
                onTap: () => { this.loadPreviousPage(); }
              })
            }
            .columnStart(0)
            .columnEnd(this.posterColsCount() - 1)
          }
          if (this.loading) {
            GridItem() {
              HarmonyPosterGridSkeleton({
                horizontalPadding: 0,
                bottomPadding: 12
              })
            }
            .columnStart(0)
            .columnEnd(this.posterColsCount() - 1)
          } else if (this.items.length === 0) {
            GridItem() {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.film')).fontSize(36).fontColor([mpSecondaryText(this.isDark)])
                Text('暂无符合条件的媒体条目').fontSize(14).fontColor(mpSecondaryText(this.isDark))
              }
              .width('100%')
              .padding({ top: 36, bottom: 36 })
              .alignItems(HorizontalAlign.Center)
            }
            .columnStart(0)
            .columnEnd(this.posterColsCount() - 1)
          } else {
            ForEach(this.items, (it: MpMediaItem) => {
              GridItem() {
                PosterCard({
                  item: it,
                  fillWidth: true,
                  showPlayBadge: true,
                  showWatchState: true,
                  defaultServerName: this.activeLib()?.serverName || this.initialServerName,
                  isFavoritedOverride: this.favoriteOverrideFor(it),
                  onMediaServerFavoriteChanged: (itemId: string, server: string, favorited: boolean) => {
                    this.applyLocalFavoriteChange(itemId, server, favorited);
                  },
                  onMediaServerPlayedChanged: (itemId: string, _server: string, played: boolean) => {
                    this.applyLocalPlayedChange(itemId, played);
                  },
                  onMediaServerDeleted: (itemId: string, server: string) => {
                    this.applyLocalDeleted(itemId, server);
                  },
                  onTap: () => {
                    const srv = it.serverName || this.activeLib()?.serverName || this.initialServerName;
                    const sid = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
                    const targetItem: MpMediaItem = {
                      id: it.id,
                      mediaId: it.mediaId,
                      tmdbId: it.tmdbId,
                      doubanId: it.doubanId,
                      title: it.title,
                      enTitle: it.enTitle,
                      year: it.year,
                      type: it.type,
                      overview: it.overview,
                      vote: it.vote,
                      posterUrl: it.posterUrl,
                      backdropUrl: it.backdropUrl,
                      logoUrl: it.logoUrl,
                      source: 'mediaserver',
                      inLibrary: true,
                      serverItemType: it.serverItemType,
                      played: it.played,
                      unplayedCount: it.unplayedCount,
                      subtitle: it.subtitle,
                      percent: it.percent,
                      serverName: srv,
                      playUrl: it.playUrl,
                      serverItemId: sid,
                      imdbId: it.imdbId,
                      tvdbId: it.tvdbId
                    };
                    this.onOpenMedia(targetItem);
                  }
                })
              }
            }, (it: MpMediaItem) => it.id)
          }
          if (!this.loading && (this.hasMore || this.loadingMore || this.loadMoreFailed)) {
            ForEach([this.nextStartIndex], (sentinelOffset: number) => {
              GridItem() {
                Row() {
                  if (this.loadingMore) {
                    LoadingProgress().width(24).height(24).color(this.accentHex)
                  } else if (this.loadMoreFailed) {
                    Text('加载失败，点击重试')
                      .fontSize(13)
                      .fontColor(this.accentHex)
                      .onClick(() => { this.loadNextPage(true); })
                  } else {
                    Blank().height(1)
                  }
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding({ top: 8, bottom: 8 })
              }
              .columnStart(0)
              .columnEnd(this.posterColsCount() - 1)
              .onVisibleAreaChange([0.0, 0.5], (visible: boolean) => {
                if (visible && sentinelOffset === this.nextStartIndex && this.hasMore && !this.loadingMore && !this.loadMoreFailed) {
                  this.loadNextPage();
                }
              })
            }, (sentinelOffset: number): string => `lib-sentinel-${sentinelOffset}`)
          }
        }
        .columnsTemplate(this.gridColumnsTemplate())
        .columnsGap(10)
        .rowsGap(14)
        .padding({ left: 16, right: 16, bottom: 112 })
        .scrollBar(BarState.Off)
        .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
          HarmonyBottomNavScrollBridge.reportScrollDelta(
            'media_library',
            scrollOffset,
            scrollState === ScrollState.Scroll,
            scrollState === ScrollState.Fling
          );
        })
        .onReachStart(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary('media_library', 'start');
        })
        .onScrollIndex((_first: number, last: number) => {
          if (this.items.length > 0 && last >= this.items.length - 1) {
            HarmonyBottomNavScrollBridge.reportReachBoundary('media_library', 'end');
          }
          const prefetchThreshold = Math.max(4, this.posterColsCount() * 2);
          if (this.hasMore && !this.loading && !this.loadingMore && !this.loadMoreFailed &&
            this.items.length > 0 && last >= this.items.length - prefetchThreshold) {
            this.loadNextPage();
          }
        })
        .onReachEnd(() => { this.loadNextPage(); })
      }
      .width('100%')
      .height('100%')
      .onRefreshing(() => { this.loadActiveLibrary(true); })
      if (this.alphabet.length > 0 && this.gridAreaHeight > 0) {
        AlphabetIndexer({ arrayValue: this.alphabetLabels, selected: Math.max(0, this.selectedLetter) })
          .autoCollapse(false)
          .itemSize(Math.min(13, this.gridAreaHeight / this.alphabetLabels.length))
          .font({ size: 9 })
          .selectedFont({ size: 9, weight: FontWeight.Bold })
          .color(mpPrimaryText(this.isDark))
          .selectedColor(this.selectedLetter >= 0 ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark))
          .selectedBackgroundColor(this.selectedLetter >= 0 ? this.accentHex : Color.Transparent)
          .usingPopup(true)
          .backgroundColor(Color.Transparent)
          .width(18)
          .padding(0)
          .margin({ right: 1 })
          .accessibilityText(harmonyText(this.locale, this.getUIContext(), '媒体库首字母索引'))
          .id('media-library-index')
          .onAppear(() => { this.onIndexVisibilityChange(true); })
          .onDisAppear(() => { this.onIndexVisibilityChange(false); })
          .onSelect((index: number) => { this.selectLetter(index); })
      }
      }
      .width('100%')
      .layoutWeight(1)
      .onAreaChange((_old: Area, area: Area) => { this.gridAreaHeight = Number(area.height); })
      if (this.indexStatus.length > 0) {
        Text(this.indexStatus).fontSize(12).fontColor(mpSecondaryText(this.isDark)).margin({ bottom: 8 })
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** 鸿蒙「分类探索」二级片库页（统一大胶囊自动滚动页签 + 多维筛选 + 音乐专辑视图）。 */
@Component
export struct HarmonyExplorePage {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageProp(FAVORITES_SYNC_REVISION_KEY) @Watch('onFavoriteUpdate') favoriteRevision: number = 0;
  @StorageProp(PLAYBACK_SYNC_REVISION_KEY) @Watch('onFavoriteUpdate') watchRevision: number = 0;
  @State private retryFavoritePage: number = 0;
  private favoriteGeneration: number = 0;
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @Prop @Watch('onInitialSourceChanged') initialSource: string = 'tmdb_movies';
  @State private activeSource: string = 'tmdb_movies';
  @State private activeSort: string = 'popularity.desc';
  @State private activeGenre: string = '';
  @State private activeLanguage: string = '';
  @State private activeDoubanSort: string = 'U';
  @State private activeDoubanTag: string = '';
  @State private activeBangumiSort: string = 'rank';
  @State private activeBangumiCat: string = '';
  @State private activeBangumiYear: string = '';
  @State private activeMusicFeed: string = 'douban';
  @State private currentPage: number = 1;
  @State private hasMore: boolean = true;
  @State private loadingMore: boolean = false;
  @State private items: MpMediaItem[] = [];
  @State private albums: MpMusicAlbum[] = [];
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private showMusicAlbumSheet: boolean = false;
  @State private selectedMusicAlbum: MpMusicAlbum | null = null;
  @State private musicSheetTrigger: number = 0;
  @State private showQuickEditorSheet: boolean = false;
  @State private activeQuickEditor: MpSubscribeItem | null = null;
  private readonly bangumiYears: ExploreFilterOption[] = buildBangumiYears();
  onBack: () => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onPlayMedia: (req: HarmonyPlaybackRequest) => void = () => {};

  /** 响应音乐总开关，撤销保留页面中的音乐内容与操作。 */
  private onMusicPolicyChanged(): void {
    if (!this.musicEnabled) {
      if (this.activeSource === 'music') { this.activeSource = 'tmdb_movies'; }
      this.albums = [];
      this.showMusicAlbumSheet = false;
      this.fetchCurrent();
    }
  }

  aboutToAppear(): void {
    if (this.initialSource.length > 0) {
      this.activeSource = this.initialSource;
    }
    this.resetSortForSource(this.activeSource);
    this.fetchCurrent();
  }

  onInitialSourceChanged(): void {
    if (this.initialSource.length > 0 && this.initialSource !== this.activeSource) {
      this.items = [];
      this.activeSource = this.initialSource;
      this.resetFiltersForSource(this.activeSource);
      this.fetchCurrent();
    }
  }

  private resetSortForSource(src: string): void {
    if (src === 'tmdb_tvs' && this.activeSort === 'release_date.desc') {
      this.activeSort = 'first_air_date.desc';
    } else if (src === 'tmdb_movies' && this.activeSort === 'first_air_date.desc') {
      this.activeSort = 'release_date.desc';
    }
  }

  private resetFiltersForSource(src: string): void {
    this.activeGenre = '';
    this.activeLanguage = '';
    this.activeDoubanTag = '';
    this.activeBangumiCat = '';
    this.activeBangumiYear = '';
    if (src === 'tmdb_tvs') {
      this.activeSort = 'popularity.desc';
    } else if (src === 'tmdb_movies') {
      this.activeSort = 'popularity.desc';
    } else if (src === 'douban_movies' || src === 'douban_tvs') {
      this.activeDoubanSort = 'U';
    } else if (src === 'bangumi') {
      this.activeBangumiSort = 'rank';
    }
  }

  private buildExploreFilters(): MpExploreFilterOptions {
    return {
      genreId: this.activeGenre,
      language: this.activeLanguage,
      tags: this.activeDoubanTag,
      doubanSort: this.activeDoubanSort,
      bangumiSort: this.activeBangumiSort,
      bangumiCat: this.activeBangumiCat,
      bangumiYear: this.activeBangumiYear
    };
  }

  private activeSourceIndex(): number {
    const idx = EXPLORE_SOURCES.findIndex((s: ExploreSourceDef) => s.key === this.activeSource);
    return idx >= 0 ? idx : 0;
  }

  private isPluginRecommendMode(): boolean {
    return this.activeSource.startsWith('plugin_recommend:');
  }

  private pluginRecommendApiPath(): string {
    if (!this.isPluginRecommendMode()) { return ''; }
    const raw = this.activeSource.substring('plugin_recommend:'.length);
    const barIdx = raw.indexOf('|');
    return barIdx >= 0 ? raw.substring(0, barIdx) : raw;
  }

  private pluginRecommendTitle(): string {
    if (!this.isPluginRecommendMode()) { return '分类探索'; }
    const barIdx = this.activeSource.indexOf('|');
    if (barIdx >= 0) {
      const t = this.activeSource.substring(barIdx + 1).trim();
      if (t.length > 0) { return t; }
    }
    return '推荐榜单';
  }

  /** 详情页取消收藏或标记观看后重新读取首页，撤销在途旧分页。 */
  private onFavoriteUpdate(): void {
    if (this.activeSource === 'favorites') { this.fetchCurrent(); }
  }

  /** 每次只发一个下一页请求。失败保留原页，已过滤的整页继续向后读，重复整页终止。 */
  private async loadFavorites(page: number): Promise<void> {
    const generation = ++this.favoriteGeneration;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const count = 20;
    const merged: MpMediaItem[] = page === 1 ? [] : this.items.slice();
    const seen = new Set<string>(merged.map((item: MpMediaItem) => discoverMediaKey(item)));
    this.retryFavoritePage = 0;
    this.loading = page === 1 && this.items.length === 0;
    this.loadingMore = true;
    let next = page;
    try {
      while (true) {
        const rows = await repo.fetchMediaServerFavorites(count, next);
        if (generation !== this.favoriteGeneration || owner !== repo.settingsSessionGeneration()) { return; }
        const before = merged.length;
        const known = seen.size;
        for (let i = 0; i < rows.length; i++) {
          const key = discoverMediaKey(rows[i]);
          if (seen.has(key)) { continue; }
          seen.add(key);
          if (MoviePilotRepository.allowsMediaType(rows[i].type)) { merged.push(rows[i]); }
        }
        const more = rows.length === count && seen.size > known;
        if (!more || merged.length > before) {
          this.items = merged;
          this.currentPage = next;
          this.hasMore = more;
          break;
        }
        next++;
      }
    } catch {
      if (generation === this.favoriteGeneration) { this.retryFavoritePage = page; }
    } finally {
      if (generation === this.favoriteGeneration) {
        this.loading = false;
        this.loadingMore = false;
      }
    }
  }

  /** 切换来源或下拉刷新时从第一页开始，收藏不请求榜单或筛选数据。 */
  private async fetchCurrent(): Promise<void> {
    if (this.activeSource === 'favorites') {
      await this.loadFavorites(1);
      return;
    }
    this.favoriteGeneration++;
    this.retryFavoritePage = 0;
    this.loadingMore = false;
    this.loading = true;
    this.currentPage = 1;
    this.hasMore = true;
    const repo = MoviePilotRepository.shared();
    if (!this.musicEnabled && this.activeSource === 'music') { this.activeSource = 'tmdb_movies'; }
    try {
      if (this.isPluginRecommendMode()) {
        this.items = await repo.fetchRecommendByApiPath(this.pluginRecommendApiPath(), 1);
      } else if (this.musicEnabled && this.activeSource === 'music') {
        this.albums = await repo.fetchMusicFeed(this.activeMusicFeed, 1);
      } else {
        this.items = await repo.fetchExplore(this.activeSource, this.activeSort, 1, this.buildExploreFilters());
      }
      this.hasMore = this.activeSource === 'music' ? this.albums.length >= 10 : this.items.length >= 10;
    } catch {
      this.items = [];
      this.albums = [];
      this.hasMore = false;
    }
    this.loading = false;
  }

  /** 触底时仅在当前页成功且还有后续内容时请求下一页。 */
  private async loadNextPage(): Promise<void> {
    if (this.loading || this.loadingMore || !this.hasMore || this.retryFavoritePage > 0) { return; }
    if (this.activeSource === 'favorites') {
      await this.loadFavorites(this.currentPage + 1);
      return;
    }
    this.loadingMore = true;
    const nextPage = this.currentPage + 1;
    const repo = MoviePilotRepository.shared();
    try {
      if (this.isPluginRecommendMode()) {
        const more = await repo.fetchRecommendByApiPath(this.pluginRecommendApiPath(), nextPage);
        this.appendDedupMedia(more, nextPage);
      } else if (this.musicEnabled && this.activeSource === 'music') {
        const moreAlbums = await repo.fetchMusicFeed(this.activeMusicFeed, nextPage);
        if (moreAlbums.length === 0) {
          this.hasMore = false;
        } else {
          const seen = new Set<string>(this.albums.map((a: MpMusicAlbum) => a.id));
          const merged: MpMusicAlbum[] = this.albums.slice();
          for (let i = 0; i < moreAlbums.length; i++) {
            if (!seen.has(moreAlbums[i].id)) {
              seen.add(moreAlbums[i].id);
              merged.push(moreAlbums[i]);
            }
          }
          this.albums = merged;
          this.currentPage = nextPage;
          this.hasMore = moreAlbums.length >= 10;
        }
      } else {
        const more = await repo.fetchExplore(this.activeSource, this.activeSort, nextPage, this.buildExploreFilters());
        this.appendDedupMedia(more, nextPage);
      }
    } catch {
      this.hasMore = false;
    }
    this.loadingMore = false;
  }

  private appendDedupMedia(more: MpMediaItem[], nextPage: number): void {
    if (more.length === 0) {
      this.hasMore = false;
      return;
    }
    const seen = new Set<string>(this.items.map((it: MpMediaItem) => it.id));
    const merged: MpMediaItem[] = this.items.slice();
    let added = 0;
    for (let i = 0; i < more.length; i++) {
      if (!seen.has(more[i].id)) {
        seen.add(more[i].id);
        merged.push(more[i]);
        added += 1;
      }
    }
    this.items = merged;
    this.currentPage = nextPage;
    this.hasMore = added > 0 && more.length >= 10;
  }

  private gridColumnsTemplate(): string {
    return HarmonyAdaptiveLayout.posterGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp));
  }

  @Builder
  private filterStripBuilder(options: ExploreFilterOption[], selectedValue: string, onSelect: (v: string) => void) {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(options, (opt: ExploreFilterOption) => {
          NativeAdaptivePill({
            title: opt.label,
            selected: selectedValue === opt.value,
            onTap: () => {
              if (selectedValue !== opt.value) {
                onSelect(opt.value);
                this.fetchCurrent();
              }
            }
          })
        }, (opt: ExploreFilterOption) => `${opt.value}_${opt.label}`)
      }
      .padding({ left: 16, right: 16 })
    }
    .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  build() {
    Column({ space: 8 }) {
      NativeBackHeader({
        title: this.activeSource === 'favorites' ? harmonyText(this.locale, this.getUIContext(), '我的收藏') :
          (this.isPluginRecommendMode() ? this.pluginRecommendTitle() : '分类探索'),
        onBack: () => this.onBack()
      })

      if (this.activeSource !== 'favorites' && !this.isPluginRecommendMode()) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(EXPLORE_SOURCES.filter((s: ExploreSourceDef) => this.musicEnabled || s.key !== 'music'), (s: ExploreSourceDef) => {
              HarmonyEntityLogoPill({
                kind: 'media_source',
                value: s.key === 'music' ? 'musicbrainz' : s.key,
                title: s.label,
                selected: this.activeSource === s.key,
                logoSize: 16,
                onTap: () => {
                  if (this.activeSource !== s.key) {
                    this.activeSource = s.key;
                    this.resetFiltersForSource(s.key);
                    this.fetchCurrent();
                  }
                }
              })
            }, (s: ExploreSourceDef) => s.key)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      if (this.activeSource === 'music') {
        Scroll() {
          Row({ space: 8 }) {
            ForEach([['douban', '豆瓣音乐热榜'], ['listenbrainz', 'ListenBrainz 榜单'], ['chart', 'MusicBrainz 热门'], ['fresh', '近期新发']], (f: string[]) => {
              NativeAdaptivePill({
                title: f[1],
                selected: this.activeMusicFeed === f[0],
                onTap: () => {
                  this.activeMusicFeed = f[0];
                  this.fetchCurrent();
                }
              })
            }, (f: string[]) => f[0])
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      } else if (this.activeSource === 'tmdb_movies') {
        Column({ space: 8 }) {
          this.filterStripBuilder(TMDB_MOVIE_SORTS, this.activeSort, (v: string) => { this.activeSort = v; })
          this.filterStripBuilder(TMDB_MOVIE_GENRES, this.activeGenre, (v: string) => { this.activeGenre = v; })
          this.filterStripBuilder(TMDB_LANGUAGES, this.activeLanguage, (v: string) => { this.activeLanguage = v; })
        }.width('100%')
      } else if (this.activeSource === 'tmdb_tvs') {
        Column({ space: 8 }) {
          this.filterStripBuilder(TMDB_TV_SORTS, this.activeSort, (v: string) => { this.activeSort = v; })
          this.filterStripBuilder(TMDB_TV_GENRES, this.activeGenre, (v: string) => { this.activeGenre = v; })
          this.filterStripBuilder(TMDB_LANGUAGES, this.activeLanguage, (v: string) => { this.activeLanguage = v; })
        }.width('100%')
      } else if (this.activeSource === 'douban_movies' || this.activeSource === 'douban_tvs') {
        Column({ space: 8 }) {
          this.filterStripBuilder(DOUBAN_SORTS, this.activeDoubanSort, (v: string) => { this.activeDoubanSort = v; })
          this.filterStripBuilder(DOUBAN_TAGS, this.activeDoubanTag, (v: string) => { this.activeDoubanTag = v; })
        }.width('100%')
      } else if (this.activeSource === 'bangumi') {
        Column({ space: 8 }) {
          this.filterStripBuilder(BANGUMI_SORTS, this.activeBangumiSort, (v: string) => { this.activeBangumiSort = v; })
          this.filterStripBuilder(BANGUMI_CATS, this.activeBangumiCat, (v: string) => { this.activeBangumiCat = v; })
          this.filterStripBuilder(this.bangumiYears, this.activeBangumiYear, (v: string) => { this.activeBangumiYear = v; })
        }.width('100%')
      }

      if (this.loading) {
        if (this.activeSource === 'music') {
          HarmonyAlbumGridSkeleton({
            fillViewport: true,
            bottomPadding: 44
          })
        } else {
          HarmonyPosterGridSkeleton({
            fillViewport: true,
            bottomPadding: 44
          })
        }
      } else if (this.musicEnabled && this.activeSource === 'music' && this.albums.length === 0) {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.music')).fontSize(36).fontColor([mpSecondaryText(this.isDark)])
              Text('当前榜单暂无音乐专辑').fontSize(14).fontColor(mpSecondaryText(this.isDark))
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
          this.fetchCurrent().finally(() => { this.refreshing = false; });
        })
        .layoutWeight(1)
      } else if (this.musicEnabled && this.activeSource === 'music') {
        Refresh({ refreshing: $$this.refreshing }) {
          Grid() {
            ForEach(this.albums, (al: MpMusicAlbum) => {
              GridItem() {
                Column({ space: 6 }) {
                  if (al.coverUrl.length > 0) {
                    MpRemoteImage({
                      src: al.coverUrl,
                      imgWidth: '100%',
                      imgAspectRatio: 1,
                      imgRadius: 16,
                      placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                    })
                  } else {
                    Stack() {
                      SymbolGlyph($r('sys.symbol.music')).fontSize(32).fontColor([this.accentHex])
                    }
                    .width('100%').aspectRatio(1).borderRadius(16).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  }
                  Text(al.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Text(`${al.artist || '音乐专辑'}${al.year ? ' · ' + al.year : ''}`)
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(1)
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .onClick(() => {
                  this.selectedMusicAlbum = al;
                  this.musicSheetTrigger += 1;
                  this.showMusicAlbumSheet = true;
                })
              }
            }, (al: MpMusicAlbum) => al.id)
          }
          .columnsTemplate(HarmonyAdaptiveLayout.albumGridColumns(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
          .columnsGap(12)
          .rowsGap(16)
          .padding({ left: 16, right: 16, bottom: 112 })
          .scrollBar(BarState.Off)
          .width('100%')
          .height('100%')
          .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
            HarmonyBottomNavScrollBridge.reportScrollDelta(
              'explore',
              scrollOffset,
              scrollState === ScrollState.Scroll,
              scrollState === ScrollState.Fling
            );
          })
          .onReachStart(() => {
            HarmonyBottomNavScrollBridge.reportReachBoundary('explore', 'start');
          })
          .onReachEnd(() => {
            HarmonyBottomNavScrollBridge.reportReachBoundary('explore', 'end');
            this.loadNextPage();
          })
        }
        .onRefreshing(() => {
          this.fetchCurrent().finally(() => { this.refreshing = false; });
        })
        .layoutWeight(1)
      } else if (this.items.length === 0) {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.compass')).fontSize(36).fontColor([mpSecondaryText(this.isDark)])
              if (this.retryFavoritePage === 0) {
                Text(this.activeSource === 'favorites' ? harmonyText(this.locale, this.getUIContext(), '暂无收藏') : '暂无探索条目')
                  .fontSize(14).fontColor(mpSecondaryText(this.isDark))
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
          this.fetchCurrent().finally(() => { this.refreshing = false; });
        })
        .layoutWeight(1)
      } else {
        Refresh({ refreshing: $$this.refreshing }) {
          Grid() {
          ForEach(this.items, (it: MpMediaItem) => {
            GridItem() {
              PosterCard({
                item: it,
                showWatchState: this.activeSource === 'favorites',
                fillWidth: true,
                onTap: () => this.onOpenMedia(it),
                onQuickEditSub: (sub: MpSubscribeItem) => {
                  this.activeQuickEditor = sub;
                  this.showQuickEditorSheet = true;
                }
              })
            }
          }, (it: MpMediaItem) => discoverPosterKey(it))
        }
        .columnsTemplate(this.gridColumnsTemplate())
        .columnsGap(10)
        .rowsGap(14)
        .padding({ left: 16, right: 16, bottom: 112 })
        .scrollBar(BarState.Off)
        .width('100%')
        .height('100%')
        .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
          HarmonyBottomNavScrollBridge.reportScrollDelta(
            'explore',
            scrollOffset,
            scrollState === ScrollState.Scroll,
            scrollState === ScrollState.Fling
          );
        })
        .onReachStart(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary('explore', 'start');
        })
        .onReachEnd(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary('explore', 'end');
          this.loadNextPage();
        })
        }
        .onRefreshing(() => {
          this.fetchCurrent().finally(() => { this.refreshing = false; });
        })
        .layoutWeight(1)
      }

      if (this.activeSource === 'favorites' && this.retryFavoritePage > 0) {
        Button(harmonyText(this.locale, this.getUIContext(), '重试'))
          .onClick(() => { this.loadFavorites(this.retryFavoritePage); })
      }

      MusicAlbumArtistSheetHost({
        visible: $showMusicAlbumSheet,
        seedAlbum: this.selectedMusicAlbum,
        openTrigger: this.musicSheetTrigger,
        onPlayMedia: (req: HarmonyPlaybackRequest) => this.onPlayMedia(req)
      })

      QuickSubscribeEditorSheetHost({
        visible: $showQuickEditorSheet,
        item: this.activeQuickEditor
      })
    }
    .width('100%')
    .height('100%')
  }
}

/**
 * 鸿蒙「全局搜索」页：
 * - 顶部统一大胶囊切换 5 大搜索域（媒体 / 媒体库 / 人物 / 音乐 / 合集）；
 * - 热门搜索建议关键词紧贴搜索框正下方顶对齐展示，点击即刻触发检索。
 */
@Component
export struct HarmonyGlobalSearchPage {
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @State private query: string = '';
  @State private scopeIndex: number = 0;
  @State private results: MpMediaItem[] = [];
  @State private searching: boolean = false;
  @State private loadingMore: boolean = false;
  @State private searchFailed: boolean = false;
  @State private page: number = 1;
  @State private hasNext: boolean = false;
  @State private collectionId: string = '';
  @State private collectionTitle: string = '';
  @State private history: string[] = [];
  private recentSearch: LocalSearchHistory = new LocalSearchHistory();
  private searchGeneration: number = 0;
  private searchDebounceTimer: number = -1;
  @State private hasSearched: boolean = false;
  @State private showMusicAlbumSheet: boolean = false;
  @State private selectedMusicAlbum: MpMusicAlbum | null = null;
  @State private musicSheetTrigger: number = 0;
  @State private showEpisodePickerSheet: boolean = false;
  @State private showQuickEditorSheet: boolean = false;
  @State private activeQuickEditor: MpSubscribeItem | null = null;
  @State private selectedSeriesItem: MpMediaItem | null = null;
  @State private episodeSheetTrigger: number = 0;
  @State private mediaSources: MpMediaSearchSource[] = [];
  @State private loadingSources: boolean = false;
  @State private selectedSourcesByKind: Record<string, string[]> = {};
  @State private libraryTypeFilter: string = '全部';
  @State private showSourcePopup: boolean = false;
  @State private showLibraryTypePopup: boolean = false;
  @Prop canSearchResources: boolean = false;
  onBack: () => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onOpenPerson: (person: MpCastMember) => void = () => {};
  onPlayMedia: (req: HarmonyPlaybackRequest) => void = () => {};
  onOpenResourceSearch: (keyword: string) => void = () => {};

  /** 响应音乐总开关，撤销保留页面中的音乐内容与操作。 */
  private onMusicPolicyChanged(): void {
    if (!this.musicEnabled) {
      if (this.scopeIndex === 3) { this.scopeIndex = 0; }
      if (this.libraryTypeFilter === '音乐') { this.libraryTypeFilter = '全部'; }
      this.results = this.results.filter((item: MpMediaItem) => MoviePilotRepository.allowsMediaType(item.type));
      this.showMusicAlbumSheet = false;
    }
  }

  /** 页面切换时按当前账号恢复搜索历史。 */
  aboutToAppear(): void {
    const repo = MoviePilotRepository.shared();
    this.history = this.recentSearch.restore(this.getUIContext().getHostContext(), repo.currentServerUrl(), repo.currentUserName());
    this.loadSearchSources();
  }

  aboutToDisappear(): void {
    clearTimeout(this.searchDebounceTimer);
    this.searchDebounceTimer = -1;
  }

  private dismissSearchKeyboard(): void {
    try {
      this.getUIContext().getFocusController().clearFocus();
    } catch {
      // ignore if focus controller is unavailable
    }
  }

  private removeHistoryItem(word: string): void {
    const remaining = this.history.filter((h: string) => h !== word);
    this.history = this.recentSearch.save(remaining, '');
  }

  private async loadSearchSources(): Promise<void> {
    this.loadingSources = true;
    try {
      this.mediaSources = await MoviePilotRepository.shared().fetchMediaSearchSources();
    } catch {
      this.mediaSources = [];
    }
    this.loadingSources = false;
  }

  /** 分类胶囊保留后端原始下标，隐藏媒体库不改变人物、音乐或合集的请求类型。 */
  private visibleScopes(): string[] {
    const canBrowse = MoviePilotRepository.shared().permissionState.permissions?.library === true;
    return SEARCH_SCOPES.filter((t: string) => (this.musicEnabled || t !== '音乐') && (canBrowse || t !== '媒体库'));
  }

  private currentKindKey(): string {
    return SEARCH_SCOPE_KEYS[Math.min(this.scopeIndex, SEARCH_SCOPE_KEYS.length - 1)];
  }

  private sourceSupportsKind(src: MpMediaSearchSource, kind: string): boolean {
    const lowerId = src.id.toLowerCase();
    if (kind === 'collection') { return lowerId === 'themoviedb'; }
    if (kind === 'person') {
      return lowerId === 'themoviedb' || lowerId === 'douban' || lowerId === 'musicbrainz';
    }
    const types = (src.mediaTypes.length > 0 ? src.mediaTypes : ['电影', '电视剧'])
      .map((t: string) => t.toLowerCase());
    if (kind === 'music') {
      return types.includes('音乐') || types.includes('music');
    }
    return types.includes('电影') || types.includes('电视剧') || types.includes('movie') || types.includes('tv');
  }

  private availableSourcesForCurrentKind(): MpMediaSearchSource[] {
    const kind = this.currentKindKey();
    return this.mediaSources.filter((s: MpMediaSearchSource) => this.sourceSupportsKind(s, kind) && MoviePilotRepository.allowsMediaSource(s.id));
  }

  private selectedSourcesForCurrentKind(): string[] {
    const kind = this.currentKindKey();
    const raw = this.selectedSourcesByKind[kind] ?? [];
    const avail = this.availableSourcesForCurrentKind();
    if (avail.length === 0) { return raw; }
    const validIds = avail.map((s: MpMediaSearchSource) => s.id);
    return raw.filter((id: string) => validIds.includes(id));
  }

  private setSelectedSourcesForKind(kind: string, nextList: string[]): void {
    const updated: Record<string, string[]> = {};
    const keys = Object.keys(this.selectedSourcesByKind);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      if (k !== kind) {
        updated[k] = this.selectedSourcesByKind[k];
      }
    }
    if (nextList.length > 0) {
      updated[kind] = nextList;
    }
    this.selectedSourcesByKind = updated;
  }

  private toggleSourceForCurrentKind(sourceId: string): void {
    const kind = this.currentKindKey();
    const current = this.selectedSourcesForCurrentKind();
    const next = current.includes(sourceId)
      ? current.filter((x: string) => x !== sourceId)
      : [...current, sourceId];
    this.setSelectedSourcesForKind(kind, next);
    if (this.query.trim().length > 0) {
      this.runSearch();
    }
  }

  private clearSourcesForCurrentKindAndDismiss(): void {
    this.setSelectedSourcesForKind(this.currentKindKey(), []);
    this.showSourcePopup = false;
    if (this.query.trim().length > 0) {
      this.runSearch();
    }
  }

  @Builder
  private libraryTypePopupBuilder() {
    Column({ space: 2 }) {
      ForEach(['全部', '电影', '电视剧', '音乐'].filter((t: string) => this.musicEnabled || MoviePilotRepository.allowsMediaType(t)), (opt: string) => {
        Row({ space: 8 }) {
          Text(opt)
            .fontSize(14)
            .fontWeight(this.libraryTypeFilter === opt ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(mpPrimaryText(this.isDark))
            .layoutWeight(1)
          if (this.libraryTypeFilter === opt) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(14)
              .fontColor([this.accentHex])
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        .borderRadius(10)
        .onClick(() => {
          this.libraryTypeFilter = opt;
          this.showLibraryTypePopup = false;
          if (this.query.trim().length > 0) {
            this.runSearch();
          }
        })
      }, (opt: string) => `lib_type_${opt}`)
    }
    .width(168)
    .padding(6)
  }

  @Builder
  private sourcePopupBuilder() {
    Column({ space: 2 }) {
      // 互斥默认项：点击重置系统默认并收起菜单
      Row({ space: 8 }) {
        Text('默认（系统设置）')
          .fontSize(14)
          .fontWeight(this.selectedSourcesForCurrentKind().length === 0 ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(mpPrimaryText(this.isDark))
          .layoutWeight(1)
        if (this.selectedSourcesForCurrentKind().length === 0) {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(14)
            .fontColor([this.accentHex])
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .borderRadius(10)
      .onClick(() => {
        this.clearSourcesForCurrentKindAndDismiss();
      })

      if (this.availableSourcesForCurrentKind().length === 0) {
        Text(this.loadingSources ? '正在加载来源…' : '暂无可用来源')
          .fontSize(12)
          .fontColor(mpSecondaryText(this.isDark))
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      } else {
        Divider().color(HarmonyThemeColors.chipFill(this.isDark)).margin({ top: 2, bottom: 2 })
        Scroll() {
          Column({ space: 2 }) {
            ForEach(this.availableSourcesForCurrentKind(), (src: MpMediaSearchSource) => {
              Row({ space: 8 }) {
                HarmonyEntityLogo({
                  kind: 'media_source',
                  value: src.id,
                  logoSize: 18,
                  cornerRadius: 4
                })
                Text(src.displayName)
                  .fontSize(14)
                  .fontWeight(this.selectedSourcesForCurrentKind().includes(src.id) ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1)
                  .layoutWeight(1)
                if (this.selectedSourcesForCurrentKind().includes(src.id)) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(14)
                    .fontColor([this.accentHex])
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(10)
              .onClick(() => {
                // 保持弹窗展开以支持连续多选（对齐 #67）
                this.toggleSourceForCurrentKind(src.id);
              })
            }, (src: MpMediaSearchSource) => `src_opt_${src.id}`)
          }
        }
        .constraintSize({ maxHeight: 260 })
        .align(Alignment.Top)
        .scrollBar(BarState.Off)

        if (this.selectedSourcesForCurrentKind().length > 0) {
          Divider().color(HarmonyThemeColors.chipFill(this.isDark)).margin({ top: 2, bottom: 2 })
          Row() {
            Text('清除来源筛选')
              .fontSize(13)
              .fontColor('#E84855')
              .fontWeight(FontWeight.Medium)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .borderRadius(10)
          .onClick(() => {
            this.clearSourcesForCurrentKindAndDismiss();
          })
        }
      }
    }
    .width(220)
    .padding(6)
  }

  private isSeriesMediaItem(it: MpMediaItem): boolean {
    const t = it.type.trim().toLowerCase();
    return t === '电视剧' || t === 'series' || t === 'tv' || t === '剧集';
  }

  private isAudioMediaItem(it: MpMediaItem): boolean {
    const t = it.type.trim().toLowerCase();
    return t === '音频' || t === '音乐' || t === 'audio' || t === 'music';
  }

  private async handleQuickPlayLibraryItem(it: MpMediaItem): Promise<void> {
    if (this.isSeriesMediaItem(it)) {
      this.selectedSeriesItem = it;
      this.episodeSheetTrigger += 1;
      this.showEpisodePickerSheet = true;
      return;
    }
    const targetId = (it.serverItemId && it.serverItemId.length > 0) ? it.serverItemId : it.id;
    if (!targetId) {
      this.onOpenMedia(it);
      return;
    }
    const stream = await MoviePilotRepository.shared().fetchVideoStreamInfo(targetId, it.serverName);
    if (!stream || stream.contentUrl.length === 0) {
      this.onOpenMedia(it);
      return;
    }
    if (stream.mediaType === 'audio' || this.isAudioMediaItem(it)) {
      const audioResults = this.results.filter(
        (x: MpMediaItem) => x.inLibrary && (this.isAudioMediaItem(x) || this.scopeIndex === 3)
      );
      const queue: HarmonyQueueItem[] = [];
      let qIdx = 0;
      for (let i = 0; i < audioResults.length; i++) {
        const a = audioResults[i];
        const aid = (a.serverItemId && a.serverItemId.length > 0) ? a.serverItemId : a.id;
        if (aid === targetId) {
          qIdx = queue.length;
        }
        queue.push({
          itemId: aid,
          title: a.title,
          subtitle: a.subtitle || a.serverName,
          server: a.serverName,
          artworkUrl: a.posterUrl
        });
      }
      this.onPlayMedia(buildPlaybackRequestFromStreamInfo(
        stream,
        it.title,
        it.subtitle || it.serverName,
        {
          queue: queue.length > 1 ? queue : undefined,
          queueIndex: queue.length > 1 ? qIdx : undefined,
          overrideArtworkUrl: it.posterUrl
        }
      ));
      return;
    }
    this.onPlayMedia(buildPlaybackRequestFromStreamInfo(
      stream,
      it.title,
      it.subtitle || it.serverName,
      { overrideArtworkUrl: it.posterUrl || it.backdropUrl }
    ));
  }

  /** 只有真实媒体库条目才展示播放角标和快捷操作，音乐资料本身不是音源。 */
  private hasLibraryPlayback(it: MpMediaItem): boolean {
    return this.scopeIndex !== 2 && it.inLibrary && it.serverName.trim().length > 0 &&
      (it.serverItemId ?? '').trim().length > 0;
  }

  /** 点按音乐资料时进入专辑详情；已入库的音轨才直接交给播放器。 */
  private handleMusicScopeTap(it: MpMediaItem): void {
    if (this.hasLibraryPlayback(it) && this.isAudioMediaItem(it)) {
      this.handleQuickPlayLibraryItem(it).catch(() => {});
      return;
    }
    const rawId = it.mediaId || it.id;
    this.selectedMusicAlbum = {
      id: rawId,
      title: it.title,
      artist: it.subtitle,
      year: it.year,
      coverUrl: it.posterUrl,
      rating: it.vote,
      source: it.source || 'musicbrainz',
      mediaSource: it.source || 'musicbrainz',
      mediaId: rawId,
      albumId: rawId
    };
    this.musicSheetTrigger += 1;
    this.showMusicAlbumSheet = true;
  }

  /** 实时输入保留已有结果并做 350ms 防抖；仅清空关键字时回到搜索首页。 */
  private editQuery(value: string): void {
    clearTimeout(this.searchDebounceTimer);
    this.searchDebounceTimer = -1;
    this.query = value;
    const trimmed = value.trim();
    if (trimmed.length === 0) {
      this.searchGeneration++;
      this.searching = false;
      this.loadingMore = false;
      this.hasSearched = false;
      this.searchFailed = false;
      this.collectionId = '';
      this.results = [];
      return;
    }
    this.searchDebounceTimer = setTimeout(() => {
      this.searchDebounceTimer = -1;
      if (this.query.trim() === trimmed) {
        this.runSearch(trimmed, 1, undefined, false, false).catch(() => {});
      }
    }, 350);
  }

  /** 搜索结果页与合集内容页共用分页及重试逻辑，支持无限滚动追加分页。 */
  private async runSearch(
    overrideKeyword?: string,
    page: number = 1,
    collection?: MpMediaItem,
    keepCollection: boolean = false,
    dismissKeyboard: boolean = true,
    append: boolean = false
  ): Promise<void> {
    clearTimeout(this.searchDebounceTimer);
    this.searchDebounceTimer = -1;
    const q = (overrideKeyword ?? this.query).trim();
    if (!q) { this.editQuery(''); return; }
    if (dismissKeyboard) { this.dismissSearchKeyboard(); }
    if (append && (this.searching || this.loadingMore || !this.hasNext)) { return; }
    const generation = append ? this.searchGeneration : ++this.searchGeneration;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    this.query = q;
    if (append) {
      this.loadingMore = true;
    } else {
      this.searching = true;
      this.loadingMore = false;
      this.hasSearched = true;
      this.searchFailed = false;
    }
    if (collection) {
      this.collectionId = collection.collectionId || collection.mediaId || collection.id;
      this.collectionTitle = collection.title;
    } else if (!keepCollection) {
      this.collectionId = '';
    }
    try {
      const kind = this.currentKindKey();
      const sources = kind === 'library' ? [] : this.selectedSourcesForCurrentKind();
      if (!this.musicEnabled && kind === 'music') { this.scopeIndex = 0; this.results = []; return; }
      const libTypes: string[] = kind === 'library' ? (this.libraryTypeFilter !== '全部' ? [this.libraryTypeFilter] : (this.musicEnabled ? [] : ['电影', '电视剧'])) : [];
      const found = this.collectionId.length > 0 ? await repo.fetchTmdbCollection(this.collectionId, page, 20) :
        await repo.searchMedia(q, kind, '', sources, libTypes, page);
      if (generation !== this.searchGeneration || owner !== repo.settingsSessionGeneration()) { return; }
      if (!append) {
        this.history = this.recentSearch.save(this.history, q);
      }
      const allowed = found.filter((it: MpMediaItem) => MoviePilotRepository.allowsMediaType(it.type));
      if (append) {
        const seen = new Set<string>(this.results.map((r: MpMediaItem) => r.serverName + '|' + r.source + '|' + r.id));
        const merged = this.results.slice();
        let added = 0;
        for (let i = 0; i < allowed.length; i++) {
          const key = allowed[i].serverName + '|' + allowed[i].source + '|' + allowed[i].id;
          if (!seen.has(key)) {
            seen.add(key);
            merged.push(allowed[i]);
            added++;
          }
        }
        this.results = merged;
        this.page = page;
        this.hasNext = kind !== 'library' && added > 0 && found.length >= 20;
      } else {
        this.results = allowed;
        this.page = page;
        this.hasNext = kind !== 'library' && found.length >= 20;
      }
    } catch {
      if (generation === this.searchGeneration) {
        if (!append) {
          this.results = [];
          this.searchFailed = true;
        }
      }
    } finally {
      if (generation === this.searchGeneration) {
        this.searching = false;
        this.loadingMore = false;
      }
    }
  }

  /** 分页和重试时保留当前合集标识。 */
  private reloadPage(page: number): void {
    this.runSearch(undefined, page, undefined, true).catch(() => {});
  }

  private loadNextSearchPage(): void {
    if (!this.searching && !this.loadingMore && this.hasNext && this.hasSearched) {
      this.runSearch(undefined, this.page + 1, undefined, true, false, true).catch(() => {});
    }
  }

  private gridColumnsTemplate(): string {
    const contentW = HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp);
    if (this.scopeIndex === 3) {
      return HarmonyAdaptiveLayout.albumGridColumns(contentW);
    }
    return HarmonyAdaptiveLayout.posterGridTemplate(contentW);
  }

  private searchGridColsCount(): number {
    return this.gridColumnsTemplate().split(' ').length;
  }

  build() {
    Column({ space: 12 }) {
      NativeBackHeader({ title: '全局搜索', onBack: () => this.onBack() })

      Row({ space: 8 }) {
        Column() {
          HarmonyPillTabBar({
            tabs: this.visibleScopes(),
            selectedIndex: this.visibleScopes().indexOf(SEARCH_SCOPES[this.scopeIndex]),
            scrollable: true,
            onSelect: (idx: number) => {
              this.scopeIndex = SEARCH_SCOPES.indexOf(this.visibleScopes()[idx]);
              if (this.query.trim().length > 0) {
                this.runSearch();
              }
            }
          })
        }
        .layoutWeight(1)

        if (this.canSearchResources) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(13)
              .fontColor([this.accentHex])
            Text('站点资源')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.accentHex)
          }
          .height(34)
          .padding({ left: 11, right: 11 })
          .margin({ right: 16 })
          .borderRadius(17)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '16'))
          .border({ width: 0.6, color: HarmonyAppearanceStore.withAlpha(this.accentHex, '55'), radius: 17 })
          .onClick(() => this.onOpenResourceSearch(this.query.trim()))
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        Column() {
          CinematicPanel({ panelPadding: 6, cornerRadius: 20 }) {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(18)
                .fontColor([mpSecondaryText(this.isDark)])
                .margin({ left: 8 })
              TextInput({ placeholder: '搜索媒体、媒体库、人物或合集…', text: this.query })
                .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
                .layoutWeight(1)
                .fontColor(mpPrimaryText(this.isDark))
                .placeholderColor(mpSecondaryText(this.isDark))
                .backgroundColor(Color.Transparent)
                .onChange((v: string) => {
                  if (v !== this.query) { this.editQuery(v); }
                })
                .cancelButton({ style: CancelButtonStyle.INPUT })
                .onSubmit(() => this.runSearch())

              if (this.scopeIndex === 1) {
                Row({ space: 3 }) {
                  Text(this.libraryTypeFilter === '全部' ? '类型' : this.libraryTypeFilter)
                    .fontSize(12)
                    .fontWeight(this.libraryTypeFilter === '全部' ? FontWeight.Medium : FontWeight.Bold)
                    .fontColor(this.libraryTypeFilter === '全部' ? mpPrimaryText(this.isDark) : mpOnAccentText(this.accentHex))
                  Text('▾')
                    .fontSize(10)
                    .fontColor(this.libraryTypeFilter === '全部' ? mpSecondaryText(this.isDark) : mpOnAccentText(this.accentHex))
                }
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(14)
                .backgroundColor(this.libraryTypeFilter === '全部' ? HarmonyThemeColors.chipFill(this.isDark) : this.accentHex)
                .margin({ right: 4 })
                .onClick(() => { this.showLibraryTypePopup = !this.showLibraryTypePopup; })
                .bindPopup(this.showLibraryTypePopup, {
                  builder: () => { this.libraryTypePopupBuilder(); },
                  placement: Placement.BottomRight,
                  popupColor: HarmonyThemeColors.overlayFallback(this.isDark),
                  enableArrow: false,
                  autoCancel: true,
                  onStateChange: (e) => {
                    if (!e.isVisible) {
                      this.showLibraryTypePopup = false;
                    }
                  }
                })
              } else {
                Row({ space: 3 }) {
                  Text(this.selectedSourcesForCurrentKind().length === 0
                    ? '来源'
                    : `来源 ${this.selectedSourcesForCurrentKind().length}`)
                    .fontSize(12)
                    .fontWeight(this.selectedSourcesForCurrentKind().length === 0 ? FontWeight.Medium : FontWeight.Bold)
                    .fontColor(this.selectedSourcesForCurrentKind().length === 0 ? mpPrimaryText(this.isDark) : mpOnAccentText(this.accentHex))
                  Text('▾')
                    .fontSize(10)
                    .fontColor(this.selectedSourcesForCurrentKind().length === 0 ? mpSecondaryText(this.isDark) : mpOnAccentText(this.accentHex))
                }
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(14)
                .backgroundColor(this.selectedSourcesForCurrentKind().length === 0
                  ? HarmonyThemeColors.chipFill(this.isDark)
                  : this.accentHex)
                .margin({ right: 4 })
                .onClick(() => { this.showSourcePopup = !this.showSourcePopup; })
                .bindPopup(this.showSourcePopup, {
                  builder: () => { this.sourcePopupBuilder(); },
                  placement: Placement.BottomRight,
                  popupColor: HarmonyThemeColors.overlayFallback(this.isDark),
                  enableArrow: false,
                  autoCancel: true,
                  onStateChange: (e) => {
                    if (!e.isVisible) {
                      this.showSourcePopup = false;
                    }
                  }
                })
              }
            }
            .width('100%')
          }
        }
        .layoutWeight(1)

        Button('搜索')
          .height(44)
          .borderRadius(22)
          .backgroundColor(this.accentHex)
          .fontColor(mpOnAccentText(this.accentHex))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .onClick(() => this.runSearch())
      }
      .padding({ left: 16, right: 16 })

      if (!this.searching && this.collectionId) {
        Row() {
          NativeAdaptivePill({
            title: '返回合集列表 · ' + this.collectionTitle,
            leadingSymbol: 'sys.symbol.chevron_backward',
            selected: false,
            onTap: () => { this.runSearch(); }
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
      }
      if (this.searching) {
        HarmonyPosterGridSkeleton({
          fillViewport: true,
          bottomPadding: 40
        })
      } else if (this.searchFailed) {
        Button('搜索失败，重试').onClick(() => { this.reloadPage(this.page); })
      } else if (this.results.length > 0) {
        Grid() {
          ForEach(this.results, (it: MpMediaItem) => {
            GridItem() {
              if (this.scopeIndex === 2 || it.type === '人物') {
                Column({ space: 6 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    if (it.posterUrl.length > 0) {
                      MpRemoteImage({
                        src: it.posterUrl,
                        imgWidth: '100%',
                        imgAspectRatio: 1,
                        imgRadius: 999,
                        placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                      })
                    } else {
                      SymbolGlyph($r('sys.symbol.person_fill'))
                        .fontSize(28)
                        .fontColor([mpSecondaryText(this.isDark)])
                    }
                  }
                  .width('100%')
                  .aspectRatio(1)
                  .borderRadius(999)
                  .clip(true)
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .border({ width: 0.6, color: HarmonyThemeColors.borderSubtle(this.isDark), radius: 999 })

                  Text(it.title)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .textAlign(TextAlign.Center)
                    .width('100%')
                  if (it.subtitle.length > 0) {
                    Text(it.subtitle)
                      .fontSize(11)
                      .fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .textAlign(TextAlign.Center)
                      .width('100%')
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Center)
                .onClick(() => {
                  this.onOpenPerson({
                    id: it.tmdbId || it.mediaId || it.id,
                    name: it.title,
                    character: it.subtitle,
                    profileUrl: it.posterUrl,
                    source: it.source
                  });
                })
              } else if (this.scopeIndex === 3) {
                Column({ space: 6 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    if (it.posterUrl.length > 0) {
                      MpRemoteImage({
                        src: it.posterUrl,
                        imgWidth: '100%',
                        imgAspectRatio: 1,
                        imgRadius: 14,
                        placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                      })
                    } else {
                      SymbolGlyph($r('sys.symbol.music'))
                        .fontSize(30)
                        .fontColor([this.accentHex])
                    }
                  }
                  .width('100%')
                  .aspectRatio(1)
                  .borderRadius(14)
                  .clip(true)
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .border({ width: 0.6, color: HarmonyThemeColors.borderSubtle(this.isDark), radius: 14 })

                  Text(it.title)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Text([it.subtitle, it.year].filter((s: string) => s.length > 0).join(' · ') || '音乐专辑')
                    .fontSize(11)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')

                  if (this.hasLibraryPlayback(it)) {
                    Row({ space: 4 }) {
                      SymbolGlyph($r('sys.symbol.play_fill'))
                        .fontSize(12)
                        .fontColor([mpOnAccentText(this.accentHex)])
                      Text('立即播放')
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(mpOnAccentText(this.accentHex))
                    }
                    .width('100%')
                    .height(26)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(8)
                    .backgroundColor(this.accentHex)
                    .onClick(() => {
                      this.handleQuickPlayLibraryItem(it).catch(() => {});
                    })
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .onClick(() => this.handleMusicScopeTap(it))
              } else {
                Column({ space: 6 }) {
                  PosterCard({
                    item: it,
                    fillWidth: true,
                    showPlayBadge: this.hasLibraryPlayback(it),
                    onTap: () => {
                      if (this.currentKindKey() === 'collection' && !this.collectionId) {
                        this.runSearch(undefined, 1, it);
                      } else {
                        this.onOpenMedia(it);
                      }
                    },
                    onQuickEditSub: (sub: MpSubscribeItem) => {
                      this.activeQuickEditor = sub;
                      this.showQuickEditorSheet = true;
                    }
                  })

                  if (this.hasLibraryPlayback(it)) {
                    Row({ space: 4 }) {
                      SymbolGlyph($r('sys.symbol.play_fill'))
                        .fontSize(12)
                        .fontColor([mpOnAccentText(this.accentHex)])
                      Text(this.isSeriesMediaItem(it) ? '选集播放' : '立即播放')
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(mpOnAccentText(this.accentHex))
                    }
                    .width('100%')
                    .height(26)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(8)
                    .backgroundColor(this.accentHex)
                    .onClick(() => {
                      this.handleQuickPlayLibraryItem(it).catch(() => {});
                    })
                  }
                }
              }
            }
          }, (it: MpMediaItem) => it.serverName + '|' + it.source + '|' + it.id)

          if (this.loadingMore) {
            GridItem() {
              Row() {
                LoadingProgress().width(24).height(24).color(this.accentHex)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding({ top: 10, bottom: 10 })
            }
            .columnStart(0)
            .columnEnd(Math.max(0, this.searchGridColsCount() - 1))
          }
        }
        .columnsTemplate(this.gridColumnsTemplate())
        .columnsGap(10)
        .rowsGap(14)
        .padding({ left: 16, right: 16, bottom: 112 })
        .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
          if (scrollState === ScrollState.Scroll && Math.abs(scrollOffset) > 4) {
            this.dismissSearchKeyboard();
          }
          HarmonyBottomNavScrollBridge.reportScrollDelta(
            'search',
            scrollOffset,
            scrollState === ScrollState.Scroll,
            scrollState === ScrollState.Fling
          );
        })
        .onReachStart(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary('search', 'start');
        })
        .onReachEnd(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary('search', 'end');
          this.loadNextSearchPage();
        })
        .layoutWeight(1)
      } else if (!this.hasSearched) {
        if (this.history.length > 0) {
          Scroll() {
            Row({ space: 8 }) {
              NativeAdaptivePill({
                title: '清除历史',
                leadingSymbol: 'sys.symbol.trash',
                selected: false,
                onTap: () => { this.history = this.recentSearch.save([], ''); }
              })
              ForEach(this.history, (word: string) => {
                Row({ space: 4 }) {
                  Text(word)
                    .fontSize(12)
                    .fontColor(mpPrimaryText(this.isDark))
                    .maxLines(1)
                    .onClick(() => this.runSearch(word))
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph($r('sys.symbol.xmark'))
                      .fontSize(12)
                      .fontColor([mpSecondaryText(this.isDark)])
                  }
                  .width(18)
                  .height(18)
                  .responseRegion({ x: -12, y: -12, width: 42, height: 42 })
                  .accessibilityText(`删除搜索历史 ${word}`)
                  .onClick(() => this.removeHistoryItem(word))
                }
                .constraintSize({ minHeight: 32 })
                .padding({ left: 11, right: 8, top: 5, bottom: 5 })
                .borderRadius(16)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              }, (word: string) => word)
            }.padding({ left: 16, right: 16 })
          }.scrollable(ScrollDirection.Horizontal).align(Alignment.Start).scrollBar(BarState.Off).width('100%')
        }
        Column({ space: 12 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.flame')).fontSize(16).fontColor([this.accentHex])
            Text('热门搜索')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
          }
          .width('100%')

          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 10, unit: 1 }, cross: { value: 10, unit: 1 } } }) {
            ForEach(HOT_SEARCH_KEYWORDS, (kw: string) => {
              NativeAdaptivePill({
                title: kw,
                selected: false,
                onTap: () => this.runSearch(kw)
              })
            }, (kw: string) => kw)
          }
          .width('100%')

          Text('切换上方分类胶囊可精准检索各类内容')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')
            .margin({ top: 6 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4 })
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      } else {
        Column({ space: 12 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(36).fontColor([mpSecondaryText(this.isDark)])
          Text(`未找到与「${this.query}」相关的内容`)
            .fontSize(14)
            .fontColor(mpSecondaryText(this.isDark))
          if (this.canSearchResources) {
            Button('去站点搜资源')
              .height(38)
              .borderRadius(19)
              .backgroundColor(this.accentHex)
              .fontColor(mpOnAccentText(this.accentHex))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .onClick(() => this.onOpenResourceSearch(this.query.trim()))
          }
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }

      MusicAlbumArtistSheetHost({
        visible: $showMusicAlbumSheet,
        seedAlbum: this.selectedMusicAlbum,
        openTrigger: this.musicSheetTrigger,
        onPlayMedia: (req: HarmonyPlaybackRequest) => this.onPlayMedia(req)
      })

      LibrarySeriesEpisodeSheetHost({
        visible: $showEpisodePickerSheet,
        seriesItem: this.selectedSeriesItem,
        openTrigger: this.episodeSheetTrigger,
        onPlayMedia: (req: HarmonyPlaybackRequest) => this.onPlayMedia(req),
        onOpenDetail: (item: MpMediaItem) => this.onOpenMedia(item)
      })

      QuickSubscribeEditorSheetHost({
        visible: $showQuickEditorSheet,
        item: this.activeQuickEditor
      })
    }
    .width('100%')
    .height('100%')
  }
}
