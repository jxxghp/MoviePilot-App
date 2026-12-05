import {
  RustCoreBridge,
  MoviePilotRepository,
  MpStorageFile,
  MpTransferHistoryItem,
  MpStorageConfig,
  MpStorageRecognizeResult,
  storageReference,
  findStorage,
  resolveStorage,
  storageAllowsLinks,
  storageFileRequestItem,
  stringifyStorageRequest,
  MpDirectoryConfig,
  MpMediaItem,
  MpManualTransferPreviewItem,
  MpRemoteImage,
  MpMessageItem,
  formatByteSize
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  NativeBackHeader,
  HarmonyPillTabBar,
  HarmonySegmentedSwitch,
  HarmonySheetHeader,
  HarmonyEntityLogo,
  HarmonyEntityLogoPill,
  HarmonyAdaptiveLayout,
  HarmonyThemeColors,
  HarmonyAppearanceStore,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyCardGridSkeleton,
  HarmonyPosterRowCardGridSkeleton,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';
import {
  HarmonyPlaybackRequest,
  resolveLocalStrmFile,
  buildPlaybackRequestFromStreamInfo
} from '@moviepilot/media_player';
import { picker, fileIo } from '@kit.CoreFileKit';

const TRANSFER_MODES: string[][] = [
  ['', '自动'],
  ['link', '硬链接'],
  ['softlink', '软链接'],
  ['copy', '复制'],
  ['move', '移动'],
  ['rclone_copy', 'Rclone 复制'],
  ['rclone_move', 'Rclone 移动']
];

const OVERWRITE_MODES: string[][] = [
  ['never', '从不覆盖'],
  ['size', '按大小覆盖'],
  ['always', '总是覆盖'],
  ['latest', '仅保留最新']
];

const MEDIA_TYPES: string[][] = [
  ['', '自动识别'],
  ['电影', '电影'],
  ['电视剧', '电视剧'],
  ['音乐', '音乐']
];

const MEDIA_SOURCES: string[][] = [
  ['', '默认数据源'],
  ['themoviedb', 'TheMovieDB'],
  ['douban', '豆瓣'],
  ['bangumi', 'Bangumi'],
  ['musicbrainz', 'MusicBrainz']
];

interface DeleteModeOption {
  label: string;
  desc: string;
  deleteSrc: boolean;
  deleteDest: boolean;
  danger: boolean;
}

const HISTORY_DELETE_MODES: DeleteModeOption[] = [
  { label: '仅删除历史记录', desc: '保留源文件与媒体库整理文件', deleteSrc: false, deleteDest: false, danger: false },
  { label: '删除历史记录及源文件', desc: '同时清理下载目录中的源文件', deleteSrc: true, deleteDest: false, danger: true },
  { label: '删除历史记录及媒体库文件', desc: '同时移除目标媒体库已整理文件', deleteSrc: false, deleteDest: true, danger: true },
  { label: '同时删除源文件与媒体库文件', desc: '彻底删除记录、源文件与媒体库文件', deleteSrc: true, deleteDest: true, danger: true }
];

interface FileSortOption {
  id: string;
  label: string;
  shortLabel: string;
}

const FILE_SORT_OPTIONS: FileSortOption[] = [
  { id: 'name_asc', label: '名称（A → Z）', shortLabel: '名称 ↑' },
  { id: 'name_desc', label: '名称（Z → A）', shortLabel: '名称 ↓' },
  { id: 'type_asc', label: '类型（按扩展名）', shortLabel: '类型' },
  { id: 'size_desc', label: '大小（从大到小）', shortLabel: '大小 ↓' },
  { id: 'size_asc', label: '大小（从小到大）', shortLabel: '大小 ↑' },
  { id: 'time_desc', label: '修改时间（最新优先）', shortLabel: '时间 ↓' },
  { id: 'time_asc', label: '修改时间（最早优先）', shortLabel: '时间 ↑' }
];

/** 文件夹扫描出的单个子目录分组展示数据（识别结果逐组回填）。 */
interface HarmonyRecognizeGroupView {
  directory: MpStorageFile;
  videos: MpStorageFile[];
  /** 识别用路径：BDMV/VIDEO_TS 结构或纯数字文件名时回退到目录路径。 */
  recognizePath: string;
  /** BDMV/VIDEO_TS 光盘结构：只展示识别名称，不解析集数。 */
  isDiscStructure: boolean;
  /** 该组是否已完成一次识别尝试；用于区分「识别中」与「未识别」。 */
  done: boolean;
  recognized: boolean;
  title: string;
  typeName: string;
  year: string;
  episodeCount: number;
  itemEpisode: string;
  posterUrl: string;
  mediaId: string;
  mediaSource: string;
  overview: string;
}

/** 同剧多目录（如 Season 1 + OVA）合并后的展示行。 */
interface HarmonyMergedRecognizeRow {
  key: string;
  directoryNames: string[];
  videos: MpStorageFile[];
  /** BDMV/VIDEO_TS 结构：只展示识别名称，不显示文件数与集数。 */
  isDiscStructure: boolean;
  done: boolean;
  recognized: boolean;
  title: string;
  typeName: string;
  year: string;
  episodeCount: number;
  itemEpisode: string;
  posterUrl: string;
  overview: string;
}

/** 从文件名解析出的季集号。 */
interface HarmonyEpisodeNumber {
  season: number;
  episode: number;
}

const HARMONY_SEASON_EPISODE_RE = /s(\d{1,2})\s*e(\d{1,4})/i;
const HARMONY_CN_EPISODE_RE = /第\s*(\d{1,4})\s*[集话話]/;
const HARMONY_BRACKET_EPISODE_RE = new RegExp('[\\[(【]\\s*(\\d{1,4})\\s*[\\])】]');
const HARMONY_E_EPISODE_RE = /(?:^|[^a-z])e(\d{1,4})(?:[^0-9]|$)/i;

/** 蓝光/DVD 光盘结构目录名，识别时不能使用其中的 STREAM 片段文件名。 */
const HARMONY_DISC_DIR_NAMES: string[] = ['BDMV', 'VIDEO_TS', 'CERTIFICATE', 'AUDIO_TS'];

/**
 * 计算分组识别路径：
 * - 视频位于 `BDMV`/`VIDEO_TS` 结构内时，取该结构上一级目录（即影片文件夹名）；
 * - 文件名是纯数字（如 `00001.m2ts`）时，回退到分组目录名；
 * - 其余情况使用代表文件路径。
 */
function harmonyRecognizePathForVideos(videos: MpStorageFile[], directory: MpStorageFile): string {
  if (videos.length === 0) { return directory.path; }
  const first = videos[0];
  const path = first.path.replace(/\\/g, '/');
  const upper = path.toUpperCase();
  const markers: string[] = ['/BDMV/', '/VIDEO_TS/'];
  let cut = -1;
  markers.forEach((marker: string) => {
    const index = upper.indexOf(marker);
    if (index > 0 && (cut < 0 || index < cut)) { cut = index; }
  });
  if (cut > 0) { return path.substring(0, cut); }
  const dotIndex = first.name.lastIndexOf('.');
  const stem = dotIndex > 0 ? first.name.substring(0, dotIndex) : first.name;
  if (stem.length > 0 && /^\d+$/.test(stem)) { return directory.path; }
  return first.path;
}

/** 判断视频是否位于 BDMV/VIDEO_TS 光盘结构内。 */
function harmonyVideosAreDiscStructure(videos: MpStorageFile[]): boolean {
  return videos.some((video: MpStorageFile) => {
    const path = video.path.replace(/\\/g, '/').toUpperCase();
    return path.indexOf('/BDMV/') >= 0 || path.indexOf('/VIDEO_TS/') >= 0;
  });
}

const HARMONY_DIR_SEASON_RE = new RegExp('(?:^|[\\s._\\-\\[(])s(?:eason)?\\s*(\\d{1,2})', 'i');
const HARMONY_CN_DIR_SEASON_RE = /第\s*(\d{1,2})\s*季/;
const HARMONY_SPECIAL_DIR_RE = /(^|[^a-z])(ova|sp|special|specials|特別|特别|映像特典)([^a-z]|$)/i;

/** 推断分组所属季度：优先用视频文件名，其次用目录名（OVA/SP 归为 S00）。 */
function harmonyGroupSeason(directory: MpStorageFile, videos: MpStorageFile[]): number | null {
  const seasons: number[] = [];
  videos.forEach((video: MpStorageFile) => {
    const parsed = parseHarmonyEpisode(video.name);
    if (parsed && seasons.indexOf(parsed.season) < 0) { seasons.push(parsed.season); }
  });
  if (seasons.length === 1) { return seasons[0]; }
  const directoryName = directory.name;
  const cnSeason = HARMONY_CN_DIR_SEASON_RE.exec(directoryName);
  if (cnSeason) { return Number(cnSeason[1]); }
  const enSeason = HARMONY_DIR_SEASON_RE.exec(directoryName);
  if (enSeason) { return Number(enSeason[1]); }
  if (HARMONY_SPECIAL_DIR_RE.exec(directoryName)) { return 0; }
  return null;
}

function harmonyPad2(value: number): string {
  const text = String(Math.round(value));
  return text.length >= 2 ? text : `0${text}`;
}

/** 从文件名解析季集号，无法解析时返回 null。 */
function parseHarmonyEpisode(name: string): HarmonyEpisodeNumber | null {
  const seasonEpisode = HARMONY_SEASON_EPISODE_RE.exec(name);
  if (seasonEpisode) {
    return { season: Number(seasonEpisode[1]), episode: Number(seasonEpisode[2]) };
  }
  const cnEpisode = HARMONY_CN_EPISODE_RE.exec(name);
  if (cnEpisode) { return { season: 1, episode: Number(cnEpisode[1]) }; }
  const bracketEpisode = HARMONY_BRACKET_EPISODE_RE.exec(name);
  if (bracketEpisode) { return { season: 1, episode: Number(bracketEpisode[1]) }; }
  const eEpisode = HARMONY_E_EPISODE_RE.exec(name);
  if (eEpisode) { return { season: 1, episode: Number(eEpisode[1]) }; }
  return null;
}

/** 把一组视频文件名压缩为季集范围文本，如 `S01E01-E12 · S00E01-E03`。 */
function formatHarmonyEpisodeRanges(videos: MpStorageFile[]): string {
  const seasons: Map<number, number[]> = new Map<number, number[]>();
  const seasonKeys: number[] = [];
  videos.forEach((video: MpStorageFile) => {
    const parsed = parseHarmonyEpisode(video.name);
    if (!parsed) { return; }
    const list = seasons.get(parsed.season);
    if (list) {
      if (list.indexOf(parsed.episode) < 0) { list.push(parsed.episode); }
    } else {
      seasons.set(parsed.season, [parsed.episode]);
      seasonKeys.push(parsed.season);
    }
  });
  if (seasonKeys.length === 0) { return ''; }
  seasonKeys.sort((a: number, b: number) => a - b);
  const parts: string[] = [];
  seasonKeys.forEach((season: number) => {
    const episodes = seasons.get(season);
    if (!episodes) { return; }
    episodes.sort((a: number, b: number) => a - b);
    const runs: number[][] = [];
    episodes.forEach((episode: number) => {
      const last = runs.length > 0 ? runs[runs.length - 1] : null;
      if (last && episode === last[1] + 1) {
        last[1] = episode;
      } else {
        runs.push([episode, episode]);
      }
    });
    const shownRuns = runs.slice(0, 4).map((run: number[]) => {
      return run[0] === run[1] ? `E${harmonyPad2(run[0])}` : `E${harmonyPad2(run[0])}-E${harmonyPad2(run[1])}`;
    });
    const suffix = runs.length > 4 ? ',…' : '';
    parts.push(`S${harmonyPad2(season)}${shownRuns.join(',')}${suffix}`);
  });
  return parts.join(' · ');
}

/**
 * 鸿蒙多存储文件管理、整理历史与 1:1 对齐 iOS 的全量「手动识别整理」页：
 * - 文件管理搭载真实存储品牌图标（115/阿里云盘/Rclone/SMB/本地），支持系统侧滑返回上级目录；
 * - 整理历史支持点击重整理，并配备 4 模式精准删除弹窗（`DELETE /api/v1/history/transfer`）；
 * - 手动整理完整覆盖数据源与存储品牌图标及「预览整理 / 立即整理」真实提交。
 */
@Component
export struct HarmonyLibraryPage {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageProp('mp_file_navigate_up_req') @Watch('onExternalNavUpReq') navUpReq: number = 0;
  @Prop @Watch('onInitialModeChanged') initialMode: string = 'files';
  @Prop @Watch('onInitialFileRequestChanged') initialFileRequest: string = '';
  @State private activeTabIdx: number = 0; // 0: 文件管理, 1: 整理历史
  @State private historyFilterIdx: number = 0; // 0: 全部, 1: 成功, 2: 失败
  @State private storages: MpStorageConfig[] = [{ name: '本地存储', type: 'local' }];
  @State private activeStorage: string = 'local';
  @State private storageOptionsReady: boolean = false;
  @State private currentPath: string = '/';
  @State private files: MpStorageFile[] = [];
  @State private fileSortId: string = 'name_asc';
  @State private fileFilterId: string = 'all';
  @State private history: MpTransferHistoryItem[] = [];
  @State private historyQuery: string = '';
  @State private loading: boolean = true;
  @State private notice: string = '';
  @State private playingStoragePath: string = '';

  // 文件管理多选、单文件操作与本地媒体
  @State private selectMode: boolean = false;
  @State private selectedKeys: string[] = [];
  @State private showNewFolderSheet: boolean = false;
  @State private newFolderName: string = '';
  @State private showRenameSheet: boolean = false;
  @State private renameFile: MpStorageFile | null = null;
  @State private renameName: string = '';
  @State private renameRecursive: boolean = false;
  @State private renameBusy: boolean = false;
  @State private renamePercent: number = 0;
  @State private renameProgressText: string = '';
  @State private renameFeedback: string = '';
  @State private showRecognizeSheet: boolean = false;
  @State private recognizeBusy: boolean = false;
  @State private hasRecognizeResult: boolean = false;
  @State private recognizeIsFolder: boolean = false;
  @State private recognizeScanning: boolean = false;
  @State private recognizeGroups: HarmonyRecognizeGroupView[] = [];
  @State private recognizeMergedRows: HarmonyMergedRecognizeRow[] = [];
  @State private recognizePosterUrl: string = '';
  @State private recognizeResult: MpStorageRecognizeResult = {
    title: '', originalTitle: '', type: '', year: '',
    seasonEpisode: '', mediaSource: '', mediaId: '', overview: '',
    posterPath: '', episodeCount: 0, seasonCount: 0, itemEpisode: ''
  };
  @State private showDeleteConfirm: boolean = false;
  @State private deleteFiles: MpStorageFile[] = [];
  @State private actionBusy: boolean = false;
  @State private actionProgressText: string = '';
  /** 等待服务端整理完成通知的轮询定时器。 */
  private transferWatchTimer: number = -1;

  // 整理历史 4 模式删除弹窗状态
  @State private showDeleteHistorySheet: boolean = false;
  @State private deletingHistoryItem: MpTransferHistoryItem | null = null;
  @State private deletingHistoryBusy: boolean = false;

  // 手动识别整理全量弹窗状态
  @State private showTransferSheet: boolean = false;
  @State private mtFile: MpStorageFile | null = null;
  @State private mtFiles: MpStorageFile[] = [];
  @State private mtLogId: number | null = null;
  @State private mtSrcStorage: string = 'local';
  @State private mtSrcTitle: string = '';
  @State private mtSrcPath: string = '';
  @State private mtDirectories: MpDirectoryConfig[] = [];
  @State private mtTargetStorage: string = 'local';
  @State private mtTargetPath: string = '';
  @State private mtMatchedPathHint: string = '';
  @State private mtMatchedHistoryCount: number = 0;
  @State private mtTransferType: string = '';
  @State private mtOverwriteMode: string = 'never';
  @State private mtMediaType: string = '';
  @State private mtMediaSource: string = '';
  @State private mtMediaId: string = '';
  @State private mtSelectedMediaTitle: string = '';
  @State private mtSeason: string = '';
  @State private mtEpDetail: string = '';
  @State private mtEpFormat: string = '';
  @State private mtEpOffset: string = '';
  @State private mtEpPart: string = '';
  @State private mtEpGroup: string = '';
  @State private mtMusicType: string = '';
  @State private mtMusicMatch: string = 'strict';
  @State private mtMinFilesize: string = '0';
  @State private mtScrape: number = 0; // 0: 自动, 1: 开启, 2: 关闭
  @State private mtTypeFolder: number = 0;
  @State private mtCatFolder: number = 0;
  @State private mtReorganize: boolean = false;
  @State private mtSkipSuccess: boolean = false;
  @State private mtFromHistory: boolean = false;
  @State private mtBackground: boolean = true;
  @State private mtShowAdvanced: boolean = false;
  @State private mtShowSearch: boolean = false;
  @State private mtSearchQuery: string = '';
  @State private mtSearchResults: MpMediaItem[] = [];
  @State private mtSearching: boolean = false;
  @State private mtPreviewItems: MpManualTransferPreviewItem[] = [];
  @State private mtPreviewing: boolean = false;
  @State private mtSubmitting: boolean = false;
  @State private mtFeedback: string = '';
  @State private mtFeedbackErr: boolean = false;
  @State private mtOptionsReady: boolean = false;
  private pageActive: boolean = false;
  private loadGeneration: number = 0;
  private metadataGeneration: number = 0;
  private transferGeneration: number = 0;
  private appliedFileRequest: string = '';
  private directoryItems: Map<string, MpStorageFile> = new Map<string, MpStorageFile>();

  onBack: () => void = () => {};
  onPlayMedia: (req: HarmonyPlaybackRequest) => void = () => {};

  /** 在播放入口固定实例，票据与 STRM 回退始终使用同一账号。 */
  private async playStorageFileItem(
    storage: string,
    filePath: string,
    fileName: string,
    sizeBytes: number
  ): Promise<void> {
    const generation = this.loadGeneration;
    const cleanPath = filePath.trim();
    let catalog = this.storages;
    if (!this.storageOptionsReady) { catalog = await MoviePilotRepository.shared().fetchStorages(); }
    if (!this.pageActive || generation !== this.loadGeneration) { return; }
    if (catalog.length === 0) { this.notice = '无法加载存储选项，请稍后重试'; return; }
    const cleanStorage = resolveStorage(catalog, (storage || 'local').trim());
    const displayName = fileName.trim() || cleanPath.substring(cleanPath.lastIndexOf('/') + 1) || '存储媒体';
    const kind = RustCoreBridge.detectPlayableMediaKind(displayName.includes('.') ? displayName : cleanPath);
    if (!cleanPath || !kind || this.playingStoragePath.length > 0) {
      return;
    }
    this.playingStoragePath = cleanPath;
    const subLabel = sizeBytes > 0 ? `${cleanStorage} · ${formatByteSize(sizeBytes)}` : cleanStorage;
    const repo = MoviePilotRepository.shared();

    try {
      const isStrm = RustCoreBridge.isStrmPath(displayName) || RustCoreBridge.isStrmPath(cleanPath);
      const shouldTryTicket = cleanStorage === 'local' || !isStrm;
      if (shouldTryTicket) {
        const ticketId = await repo.createStorageStreamTicket(cleanStorage, cleanPath, displayName, kind === 'audio' ? 'audio' : 'video');
        if (!this.pageActive || generation !== this.loadGeneration) { return; }
        if (ticketId.length > 0) {
          const stream = await repo.fetchVideoStreamInfo(ticketId, '');
          if (!this.pageActive || generation !== this.loadGeneration) { return; }
          if (stream && stream.contentUrl.length > 0) {
            this.playingStoragePath = '';
            this.notice = '';
            this.onPlayMedia(buildPlaybackRequestFromStreamInfo(stream, displayName, subLabel));
            return;
          }
        }
      }

      if (!this.pageActive || generation !== this.loadGeneration) { return; }

      if (!isStrm) {
        this.playingStoragePath = '';
        this.notice = '当前存储或后端版本暂不支持在线流式播放，请升级 MoviePilot 后端或检查存储配置';
        return;
      }

      const dotIdx = displayName.lastIndexOf('.');
      const ext = dotIdx >= 0 ? displayName.substring(dotIdx) : '';
      const hostCtx = this.getUIContext().getHostContext();
      const cacheDir = hostCtx ? hostCtx.cacheDir : '';
      if (!cacheDir) {
        this.playingStoragePath = '';
        this.notice = '无法获取应用缓存目录';
        return;
      }
      const cachedPath = await repo.downloadStorageFileToCache(
        cleanStorage,
        cleanPath,
        displayName,
        ext,
        cacheDir
      );
      if (!this.pageActive || generation !== this.loadGeneration) { return; }
      this.playingStoragePath = '';
      if (cachedPath.length > 0) {
        const strmSpec = resolveLocalStrmFile(cachedPath, true);
        if (!strmSpec) {
          this.notice = '无法解析 STRM 文件中的有效播放直链';
          return;
        }
        this.notice = '';
        const stem = displayName.replace(/\.strm$/i, '') || displayName;
        this.onPlayMedia({
          url: strmSpec.url,
          headers: strmSpec.headers,
          title: stem,
          subtitle: subLabel,
          isAudio: strmSpec.mediaKind === 'audio',
          isSessionBound: false
        });
      } else {
        this.notice = '读取 STRM 播放链接失败，请检查网络连接或存储配置';
      }
    } catch {
      if (!this.pageActive || generation !== this.loadGeneration) { return; }
      this.playingStoragePath = '';
      this.notice = '启动存储媒体播放失败';
    }
  }

  /** 初始化页面与深链参数，目录请求必须等待选项身份解析。 */
  aboutToAppear(): void {
    this.pageActive = true;
    this.activeTabIdx = this.initialMode === 'history' ? 1 : 0;
    this.applyInitialFileRequest();
    this.syncBackInterceptFlag();
    this.initAndLoad();
  }

  /** 离开后使列表、元数据和整理弹窗的全部在途回执失效。 */
  aboutToDisappear(): void {
    this.pageActive = false;
    this.loadGeneration += 1;
    this.metadataGeneration += 1;
    this.transferGeneration += 1;
    this.stopTransferWatch();
    AppStorage.setOrCreate('mp_file_can_navigate_up', false);
  }

  /** 将本页返回上级目录能力同步给原生容器。 */
  private syncBackInterceptFlag(): void {
    const canUp = this.activeTabIdx === 0 && this.currentPath !== '/';
    AppStorage.setOrCreate('mp_file_can_navigate_up', canUp);
  }

  /** 容器侧滑返回只在当前文件目录内生效。 */
  onExternalNavUpReq(): void {
    if (this.activeTabIdx === 0 && this.currentPath !== '/') {
      this.navigateUpDirectory();
    }
  }

  /** 返回父目录时保留同账号已保存的远端目录定位项。 */
  private navigateUpDirectory(): void {
    const trimmed = this.currentPath.replace(/[\\/]+$/, '');
    const slash = Math.max(trimmed.lastIndexOf('/'), trimmed.lastIndexOf('\\'));
    this.currentPath = slash >= 0 ? trimmed.substring(0, slash + 1) : '/';
    this.syncBackInterceptFlag();
    this.loadData();
  }

  /** 深链重入时重设入口状态，明确未知账号不回落本地。 */
  private applyInitialFileRequest(): void {
    if (!this.initialFileRequest || this.initialFileRequest === this.appliedFileRequest) { return; }
    try {
      const item = JSON.parse(this.initialFileRequest) as Record<string, Object>;
      this.activeStorage = typeof item['storage'] === 'string' ? String(item['storage']) : 'local';
      this.currentPath = typeof item['path'] === 'string' ? String(item['path']) : '/';
      this.appliedFileRequest = this.initialFileRequest;
      this.files = [];
      this.notice = '';
      this.playingStoragePath = '';
      this.storageOptionsReady = false;
      this.directoryItems.clear();
      this.loadGeneration += 1;
    } catch {
      this.notice = '文件入口参数无效';
    }
  }

  /** 同一原生页接收后续深链时也更新账号和路径。 */
  onInitialFileRequestChanged(): void {
    if (!this.pageActive) { return; }
    this.applyInitialFileRequest();
    this.initAndLoad();
  }

  /** 文件和历史共用组件时也响应容器路由变化。 */
  onInitialModeChanged(): void {
    if (!this.pageActive) { return; }
    this.activeTabIdx = this.initialMode === 'history' ? 1 : 0;
    this.loadData();
  }

  /** 公开选项加载成功后固定旧类型首项，失败不发送含糊的文件请求。 */
  private async initAndLoad(): Promise<void> {
    const generation = ++this.metadataGeneration;
    this.loading = true;
    try {
      const sts = await MoviePilotRepository.shared().fetchStorages();
      if (!this.pageActive || generation !== this.metadataGeneration) { return; }
      if (sts.length === 0) { throw new Error('无法加载存储选项'); }
      this.storages = sts;
      this.activeStorage = resolveStorage(sts, this.activeStorage);
      this.storageOptionsReady = true;
    } catch {
      if (!this.pageActive || generation !== this.metadataGeneration) { return; }
      this.notice = '无法加载存储选项，请刷新重试';
      this.loading = false;
      return;
    }
    await this.loadData();
  }

  /** 只将当前页、账号、路径和代次的结果写回，避免迟到列表串入兄弟账号。 */
  private async loadData(): Promise<void> {
    const generation = ++this.loadGeneration;
    this.playingStoragePath = '';
    const storage = this.activeStorage;
    const path = this.currentPath;
    const tab = this.activeTabIdx;
    this.loading = true;
    this.syncBackInterceptFlag();
    const repo = MoviePilotRepository.shared();
    try {
      if (tab === 0) {
        if (!this.storageOptionsReady) {
          this.loading = false;
          await this.initAndLoad();
          return;
        }
        this.files = [];
        const key = JSON.stringify([storage, path.replace(/[\\/]+$/, '')]);
        const files = await repo.fetchStorageFiles(storage, path, this.directoryItems.get(key));
        if (!this.acceptsFileResponse(generation, storage, path, tab)) { return; }
        this.files = files;
      } else {
        const history = await repo.fetchTransferHistory(1, 50);
        if (!this.acceptsFileResponse(generation, storage, path, tab)) { return; }
        this.history = history;
      }
    } catch {
      if (this.acceptsFileResponse(generation, storage, path, tab)) { this.notice = '加载目录或整理历史失败'; }
    } finally {
      if (this.acceptsFileResponse(generation, storage, path, tab)) { this.loading = false; }
    }
  }

  /** 同路径重复刷新也使用代次区分，离页和切换标签后旧结果不得回写。 */
  private acceptsFileResponse(generation: number, storage: string, path: string, tab: number): boolean {
    return this.pageActive && generation === this.loadGeneration && storage === this.activeStorage
      && path === this.currentPath && tab === this.activeTabIdx;
  }

  /** 选择相同根目录保持列表，真正切换时清除旧账号反馈后再加载。 */
  private switchStorage(reference: string): void {
    if (reference === this.activeStorage && this.currentPath === '/') { return; }
    this.activeStorage = reference;
    this.currentPath = '/';
    this.files = [];
    this.notice = '';
    this.playingStoragePath = '';
    this.syncBackInterceptFlag();
    this.loadData();
  }

  /** 保存目录原始 FileItem，子目录与返回上级均按账号读取其 fileid。 */
  private enterDirectory(file: MpStorageFile): void {
    this.directoryItems.set(JSON.stringify([this.activeStorage, file.path.replace(/[\\/]+$/, '')]), file);
    const separator = file.path.indexOf('\\') >= 0 && file.path.indexOf('/') < 0 ? '\\' : '/';
    this.currentPath = file.path.endsWith('/') || file.path.endsWith('\\') ? file.path : file.path + separator;
    this.syncBackInterceptFlag();
    this.loadData();
  }

  /** 实例名用于文字，未知引用保留原样。 */
  private storageTitle(reference: string): string {
    return findStorage(this.storages, reference)?.name || reference;
  }

  /** 品牌始终由提供方类型决定，不能把账号 ID 当作图标类型。 */
  private storageProvider(reference: string): string {
    return findStorage(this.storages, reference)?.type || reference;
  }

  private filteredHistory(): MpTransferHistoryItem[] {
    const q = this.historyQuery.trim().toLowerCase();
    return this.history.filter((h: MpTransferHistoryItem) => {
      if (this.historyFilterIdx === 1 && !h.status) { return false; }
      if (this.historyFilterIdx === 2 && h.status) { return false; }
      if (q.length > 0 && !(`${h.title} ${h.src} ${h.dest}`.toLowerCase().includes(q))) { return false; }
      return true;
    });
  }

  private resolveExtLower(f: MpStorageFile): string {
    const rawExt = (f.extension ?? '').trim().replace(/^\.+/, '');
    if (rawExt.length > 0) {
      return rawExt.toLowerCase();
    }
    const dotIdx = f.name.lastIndexOf('.');
    return dotIdx > 0 ? f.name.substring(dotIdx + 1).toLowerCase() : '';
  }

  private fileSelectionKey(f: MpStorageFile): string {
    return `${f.storage}|${f.fileId && f.fileId.length > 0 ? f.fileId : f.path}`;
  }

  /** 与服务端识别、刮削、整理支持的媒体范围保持一致的类型分组。 */
  private fileCategory(f: MpStorageFile): string {
    if (f.type === 'dir') { return 'dir'; }
    const ext = this.resolveExtLower(f);
    if (ext === 'lrc' || f.name.toLowerCase().endsWith('.lyricsfile.yaml')) { return 'lyrics'; }
    if (['srt', 'ass', 'ssa', 'sub', 'sup', 'vtt', 'smi', 'idx'].indexOf(ext) >= 0) { return 'subtitle'; }
    const kind = RustCoreBridge.detectPlayableMediaKind(f.name);
    if (kind === 'video') { return 'video'; }
    if (kind === 'audio') { return 'audio'; }
    return 'other';
  }

  private canRecognizeFile(f: MpStorageFile): boolean {
    const category = this.fileCategory(f);
    return category === 'video' || category === 'audio' || category === 'dir';
  }

  private canTransferFile(f: MpStorageFile): boolean {
    return this.fileCategory(f) !== 'other';
  }

  private selectedFiles(): MpStorageFile[] {
    return this.sortedFiles().filter((f: MpStorageFile) => {
      return this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0;
    });
  }

  private toggleFileSelection(f: MpStorageFile): void {
    const key = this.fileSelectionKey(f);
    if (this.selectedKeys.indexOf(key) >= 0) {
      this.selectedKeys = this.selectedKeys.filter((k: string) => k !== key);
    } else {
      this.selectedKeys = this.selectedKeys.concat([key]);
    }
  }

  private exitSelectionMode(): void {
    this.selectMode = false;
    this.selectedKeys = [];
  }

  /** 多选且仅选中一项时，行菜单操作作用于选中项而非当前 ⋮ 行。 */
  private actionTargetFor(f: MpStorageFile): MpStorageFile {
    if (this.selectMode) {
      const selected = this.selectedFiles();
      if (selected.length === 1) { return selected[0]; }
    }
    return f;
  }

  /** 批量操作前过滤不支持的项目，并提示被忽略数量。 */
  private supportedTargets(list: MpStorageFile[], recognizeOnly: boolean): MpStorageFile[] {
    const out: MpStorageFile[] = [];
    let ignored = 0;
    for (let i = 0; i < list.length; i++) {
      const supported = recognizeOnly ? this.canRecognizeFile(list[i]) : this.canTransferFile(list[i]);
      if (supported) {
        out.push(list[i]);
      } else {
        ignored += 1;
      }
    }
    if (ignored > 0) { this.notice = `已忽略 ${ignored} 个不支持的项目`; }
    return out;
  }

  /** 深度优先收集目录内全部视频文件（达到剧集层即停止下探），用于集数范围展示。 */
  private async collectStorageVideos(
    dir: MpStorageFile,
    depth: number,
    scannedDirectories: number[],
    out: MpStorageFile[]
  ): Promise<void> {
    if (scannedDirectories[0] >= 200 || depth > 4 || out.length >= 500) { return; }
    scannedDirectories[0] += 1;
    let children: MpStorageFile[] = [];
    try {
      children = await MoviePilotRepository.shared().fetchStorageFiles(this.activeStorage, dir.path, dir);
    } catch {
      children = [];
    }
    const videos: MpStorageFile[] = children.filter((c: MpStorageFile) => {
      return c.type !== 'dir' && this.fileCategory(c) === 'video';
    });
    if (videos.length > 0) {
      videos.forEach((video: MpStorageFile) => {
        if (out.length < 500) { out.push(video); }
      });
      return;
    }
    const subDirs: MpStorageFile[] = children.filter((c: MpStorageFile) => c.type === 'dir');
    for (let i = 0; i < subDirs.length; i++) {
      await this.collectStorageVideos(subDirs[i], depth + 1, scannedDirectories, out);
    }
  }

  /** 把文件夹拆成「每个直接子目录一个媒体分组」，用于多剧父目录的识别与逐个刮削。 */
  private async scanStorageFolderGroups(root: MpStorageFile): Promise<HarmonyRecognizeGroupView[]> {
    const scannedDirectories: number[] = [0];
    const groups: HarmonyRecognizeGroupView[] = [];
    let rootChildren: MpStorageFile[] = [];
    try {
      rootChildren = await MoviePilotRepository.shared().fetchStorageFiles(this.activeStorage, root.path, root);
    } catch {
      rootChildren = [];
    }
    const rootVideos: MpStorageFile[] = rootChildren.filter((c: MpStorageFile) => {
      return c.type !== 'dir' && this.fileCategory(c) === 'video';
    });
    const dirChildren: MpStorageFile[] = rootChildren.filter((c: MpStorageFile) => c.type === 'dir');
    // BDMV/VIDEO_TS 属于当前文件夹自身的光盘结构，应作为一个分组识别文件夹名。
    const discDirs: MpStorageFile[] = dirChildren.filter((c: MpStorageFile) => {
      return HARMONY_DISC_DIR_NAMES.indexOf(c.name.toUpperCase()) >= 0;
    });
    const otherDirs: MpStorageFile[] = dirChildren.filter((c: MpStorageFile) => {
      return HARMONY_DISC_DIR_NAMES.indexOf(c.name.toUpperCase()) < 0;
    });
    const rootGroupVideos: MpStorageFile[] = rootVideos.slice();
    if (rootGroupVideos.length === 0) {
      for (let i = 0; i < discDirs.length; i++) {
        await this.collectStorageVideos(discDirs[i], 1, scannedDirectories, rootGroupVideos);
      }
    }
    if (rootGroupVideos.length > 0) {
      const uniqueVideos: MpStorageFile[] = [];
      rootGroupVideos.forEach((video: MpStorageFile) => {
        if (!uniqueVideos.some((v: MpStorageFile) => v.path === video.path)) {
          uniqueVideos.push(video);
        }
      });
      const recognizePath = discDirs.length > 0 ? root.path : harmonyRecognizePathForVideos(uniqueVideos, root);
      const isDisc = discDirs.length > 0 || harmonyVideosAreDiscStructure(uniqueVideos);
      groups.push(this.buildRecognizeGroup(root, uniqueVideos, recognizePath, isDisc));
    }
    // 最多只检测 30 个文件夹（含根目录分组）。
    const probeDirs: MpStorageFile[] = otherDirs.slice(0, Math.max(0, 30 - groups.length));
    for (let i = 0; i < probeDirs.length; i++) {
      const collected: MpStorageFile[] = [];
      await this.collectStorageVideos(probeDirs[i], 1, scannedDirectories, collected);
      if (collected.length > 0) {
        groups.push(this.buildRecognizeGroup(
          probeDirs[i], collected, harmonyRecognizePathForVideos(collected, probeDirs[i]),
          harmonyVideosAreDiscStructure(collected)));
      }
    }
    return groups.slice(0, 30);
  }

  private buildRecognizeGroup(
    directory: MpStorageFile,
    videos: MpStorageFile[],
    recognizePath: string,
    isDiscStructure: boolean
  ): HarmonyRecognizeGroupView {
    return {
      directory: directory, videos: videos, recognizePath: recognizePath,
      isDiscStructure: isDiscStructure,
      done: false, recognized: false,
      title: '', typeName: '', year: '', episodeCount: 0, itemEpisode: '', posterUrl: '',
      mediaId: '', mediaSource: '', overview: ''
    };
  }

  /** 按识别出的媒体身份合并同一部剧的多个子目录；未识别的目录保持独立。 */
  private rebuildMergedRows(): void {
    const rows: HarmonyMergedRecognizeRow[] = [];
    const keys: string[] = [];
    this.recognizeGroups.forEach((group: HarmonyRecognizeGroupView) => {
      const mediaKey = group.mediaId.length > 0
        ? `media:${group.mediaSource}:${group.mediaId}` : '';
      const season = harmonyGroupSeason(group.directory, group.videos);
      // 同剧同季才合并；季不同或无法判断季时保持独立。
      const key = mediaKey.length > 0 && season !== null
        ? `${mediaKey}#s${season}` : `dir:${group.directory.path}`;
      const index = keys.indexOf(key);
      if (index >= 0) {
        const row = rows[index];
        row.directoryNames.push(group.directory.name);
        group.videos.forEach((video: MpStorageFile) => { row.videos.push(video); });
        row.done = row.done && group.done;
        row.isDiscStructure = row.isDiscStructure || group.isDiscStructure;
        if (!row.recognized && group.recognized) {
          row.recognized = true;
          row.title = group.title;
          row.typeName = group.typeName;
          row.year = group.year;
          row.episodeCount = group.episodeCount;
          row.itemEpisode = group.itemEpisode;
          row.posterUrl = group.posterUrl;
          row.overview = group.overview;
        }
      } else {
        keys.push(key);
        rows.push({
          key: key,
          directoryNames: [group.directory.name],
          videos: group.videos.slice(),
          isDiscStructure: group.isDiscStructure,
          done: group.done,
          recognized: group.recognized,
          title: group.title,
          typeName: group.typeName,
          year: group.year,
          episodeCount: group.episodeCount,
          itemEpisode: group.itemEpisode,
          posterUrl: group.posterUrl,
          overview: group.overview
        });
      }
    });
    this.recognizeMergedRows = rows;
  }

  /** 识别入口：单文件按路径识别；文件夹扫描分组后逐组识别并展示。 */
  private async recognizeFile(f: MpStorageFile): Promise<void> {
    if (this.recognizeBusy) { return; }
    if (f.type === 'dir') {
      await this.recognizeFolder(f);
      return;
    }
    this.recognizeBusy = true;
    this.hasRecognizeResult = false;
    this.recognizeIsFolder = false;
    this.recognizeScanning = false;
    this.recognizeGroups = [];
    this.recognizeMergedRows = [];
    this.recognizePosterUrl = '';
    this.showRecognizeSheet = true;
    try {
      const result = await MoviePilotRepository.shared().recognizeStoragePath(f.path);
      if (!result) {
        this.notice = '未识别到媒体信息，请检查文件命名或稍后重试';
      } else {
        this.recognizeResult = result;
        this.recognizePosterUrl = result.posterPath.length > 0
          ? MoviePilotRepository.shared().resolveImageUrl(result.posterPath) : '';
        this.hasRecognizeResult = true;
      }
    } catch {
      this.notice = '识别失败';
    } finally {
      this.recognizeBusy = false;
    }
  }

  /** 文件夹识别：先扫描分组，再逐组回填识别结果，弹窗内可滚动查看。 */
  private async recognizeFolder(f: MpStorageFile): Promise<void> {
    this.recognizeBusy = true;
    this.hasRecognizeResult = false;
    this.recognizeIsFolder = true;
    this.recognizeScanning = true;
    this.recognizeGroups = [];
    this.recognizeMergedRows = [];
    this.recognizePosterUrl = '';
    this.showRecognizeSheet = true;
    try {
      const groups = await this.scanStorageFolderGroups(f);
      this.recognizeScanning = false;
      if (groups.length === 0) {
        this.notice = '文件夹内未找到视频文件';
        return;
      }
      this.recognizeGroups = groups;
      this.rebuildMergedRows();
      this.recognizeBusy = false;
      const repo = MoviePilotRepository.shared();
      for (let i = 0; i < this.recognizeGroups.length; i++) {
        const result = await repo.recognizeStoragePath(this.recognizeGroups[i].recognizePath);
        const next: HarmonyRecognizeGroupView[] = this.recognizeGroups.map(
          (group: HarmonyRecognizeGroupView, idx: number): HarmonyRecognizeGroupView => {
            if (idx !== i) { return group; }
            if (!result) {
              return {
                directory: group.directory, videos: group.videos, recognizePath: group.recognizePath,
                isDiscStructure: group.isDiscStructure,
                done: true, recognized: false, title: '', typeName: '', year: '', episodeCount: 0,
                itemEpisode: '', posterUrl: '', mediaId: '', mediaSource: '', overview: ''
              };
            }
            return {
              directory: group.directory, videos: group.videos, recognizePath: group.recognizePath,
              isDiscStructure: group.isDiscStructure,
              done: true, recognized: true, title: result.title,
              typeName: result.type, year: result.year,
              episodeCount: result.episodeCount, itemEpisode: result.itemEpisode,
              posterUrl: result.posterPath.length > 0 ? repo.resolveImageUrl(result.posterPath) : '',
              mediaId: result.mediaId, mediaSource: result.mediaSource, overview: result.overview
            };
          });
        this.recognizeGroups = next;
        this.rebuildMergedRows();
      }
    } catch {
      this.notice = '识别失败';
    } finally {
      this.recognizeBusy = false;
      this.recognizeScanning = false;
    }
  }

  /** 识别弹窗的集数摘要：文件夹汇总全剧集数，单文件只显示本集。 */
  private recognizeEpisodeText(): string {
    const parts: string[] = [];
    if (this.recognizeIsFolder && this.recognizeResult.episodeCount > 0) {
      parts.push(this.recognizeResult.seasonCount > 1
        ? `共 ${this.recognizeResult.episodeCount} 集 · ${this.recognizeResult.seasonCount} 季`
        : `共 ${this.recognizeResult.episodeCount} 集`);
    }
    if (this.recognizeResult.itemEpisode.length > 0) {
      parts.push(`本集 ${this.recognizeResult.itemEpisode}`);
    }
    return parts.join('　');
  }

  /** 合并行的集数摘要：实际视频数 + 季集范围（无法解析时回退元数据总集数）。 */
  private recognizeRowEpisodes(row: HarmonyMergedRecognizeRow): string {
    const parts: string[] = [`${row.videos.length} 个视频文件`];
    const ranges = formatHarmonyEpisodeRanges(row.videos);
    if (ranges.length > 0) {
      parts.push(ranges);
    } else if (row.episodeCount > 0) {
      parts.push(`TMDB 共 ${row.episodeCount} 集`);
    } else if (row.videos.length === 1 && row.itemEpisode.length > 0) {
      parts.push(`本集 ${row.itemEpisode}`);
    }
    return parts.join(' · ');
  }

  private renameFilePath(): string {
    return this.renameFile ? this.renameFile.path : '';
  }

  private renameFileType(): string {
    return this.renameFile ? this.renameFile.type : 'file';
  }

  /** 停止等待整理完成通知的轮询。 */
  private stopTransferWatch(): void {
    if (this.transferWatchTimer >= 0) {
      clearInterval(this.transferWatchTimer);
      this.transferWatchTimer = -1;
    }
  }

  /** 提交后轮询消息中心，出现新的整理/入库消息即提示任务完成。 */
  private watchTransferCompletion(): void {
    this.stopTransferWatch();
    const seen: Set<string> = new Set<string>();
    let rounds = 0;
    MoviePilotRepository.shared().fetchMessages(1, 20).then((items: MpMessageItem[]) => {
      items.forEach((m: MpMessageItem) => { seen.add(m.id); });
      this.transferWatchTimer = setInterval(() => {
        rounds += 1;
        if (rounds > 240) {
          this.stopTransferWatch();
          return;
        }
        MoviePilotRepository.shared().fetchMessages(1, 20).then((list: MpMessageItem[]) => {
          for (let i = 0; i < list.length; i++) {
            const m = list[i];
            const hay = `${m.title} ${m.text}`;
            if (!seen.has(m.id) && m.action === 1 && /整理|入库/.test(hay)) {
              this.notice = `任务已完成：${m.title}`;
              this.stopTransferWatch();
              return;
            }
          }
        }).catch(() => {});
      }, 30000);
    }).catch(() => {});
  }

  private async scrapeFiles(list: MpStorageFile[]): Promise<void> {
    const supported = this.supportedTargets(list, true);
    if (supported.length === 0) { return; }
    this.notice = '已提交服务器';
    let failed = 0;
    let firstError = '';
    let emptyFolders = 0;
    try {
      // 父目录内包含多种剧时，按直接子目录逐个刮削；根目录自身含视频则交给后端递归。
      const expanded: MpStorageFile[] = [];
      for (let i = 0; i < supported.length; i++) {
        const target = supported[i];
        if (target.type !== 'dir') {
          expanded.push(target);
          continue;
        }
        const groups = await this.scanStorageFolderGroups(target);
        if (groups.length === 0) {
          emptyFolders += 1;
          continue;
        }
        const rootPath = target.path.replace(/[\\/]+$/, '');
        const containsRoot = groups.some((group: HarmonyRecognizeGroupView) => {
          return group.directory.path.replace(/[\\/]+$/, '') === rootPath;
        });
        if (containsRoot) {
          expanded.push(target);
        } else {
          groups.forEach((group: HarmonyRecognizeGroupView) => {
            if (group.recognizePath === group.directory.path) {
              expanded.push(group.directory);
            } else {
              // BDMV/VIDEO_TS 结构：刮削提交影片文件夹，而不是 STREAM 片段。
              const cleanPath = group.recognizePath.replace(/[\\/]+$/, '');
              expanded.push({
                name: cleanPath.substring(cleanPath.lastIndexOf('/') + 1),
                path: group.recognizePath,
                type: 'dir',
                sizeBytes: 0,
                extension: '',
                storage: this.activeStorage
              });
            }
          });
        }
      }
      if (expanded.length === 0) {
        this.notice = '所选文件夹内未找到视频文件';
        return;
      }
      failed = emptyFolders;
      if (emptyFolders > 0) { firstError = '文件夹内未找到视频文件'; }
      for (let i = 0; i < expanded.length; i++) {
        const result = await MoviePilotRepository.shared().scrapeStorageItem(expanded[i], this.activeStorage);
        if (!result.ok) {
          failed += 1;
          if (firstError.length === 0) { firstError = result.message; }
        }
      }
      const total = expanded.length + emptyFolders;
      this.notice = failed === 0
        ? `任务已完成：已完成刮削 ${expanded.length} 项`
        : `任务已完成：已刮削 ${total - failed} 项，失败 ${failed} 项${firstError.length > 0 ? '：' + firstError : ''}`;
      this.exitSelectionMode();
    } catch {
      this.notice = '刮削失败';
    }
  }

  private beginDelete(list: MpStorageFile[]): void {
    if (list.length === 0) { return; }
    this.deleteFiles = list;
    this.showDeleteConfirm = true;
  }

  private async confirmDelete(): Promise<void> {
    if (this.deleteFiles.length === 0) { return; }
    const targets = this.deleteFiles;
    this.showDeleteConfirm = false;
    let failed = 0;
    let firstError = '';
    try {
      for (let i = 0; i < targets.length; i++) {
        const result = await MoviePilotRepository.shared().deleteStorageItem(targets[i], this.activeStorage);
        if (!result.ok) {
          failed += 1;
          if (firstError.length === 0) { firstError = result.message; }
        }
      }
      this.notice = failed === 0
        ? `已删除 ${targets.length} 项`
        : `已删除 ${targets.length - failed} 项，失败 ${failed} 项${firstError.length > 0 ? '：' + firstError : ''}`;
      this.deleteFiles = [];
      this.exitSelectionMode();
      await this.loadData();
    } catch {
      this.notice = '删除失败';
    }
  }

  private openRenameSheet(f: MpStorageFile): void {
    this.renameFile = f;
    this.renameName = f.name;
    this.renameRecursive = false;
    this.renameBusy = false;
    this.renamePercent = 0;
    this.renameProgressText = '';
    this.renameFeedback = '';
    this.showRenameSheet = true;
  }

  private async submitRename(): Promise<void> {
    const target = this.renameFile;
    if (!target || this.renameBusy) { return; }
    const clean = this.renameName.trim();
    if (clean.length === 0) {
      this.renameFeedback = '新名称不能为空';
      return;
    }
    this.renameBusy = true;
    this.renameFeedback = '';
    const recursiveRename = this.renameRecursive && target.type === 'dir';
    if (recursiveRename) {
      this.renamePercent = 0;
      this.renameProgressText = '正在准备批量重命名…';
    }
    let cancelProgress: (() => void) | null = null;
    if (recursiveRename) {
      cancelProgress = MoviePilotRepository.shared().startSystemProgressStream('batchrename',
        (percent: number, text: string) => {
          this.renamePercent = Math.max(0, Math.min(100, percent));
          if (text.length > 0 && text !== 'null') { this.renameProgressText = text; }
        });
    }
    try {
      const result = await MoviePilotRepository.shared().renameStorageItem(
        target, clean, recursiveRename, this.activeStorage);
      if (cancelProgress) { cancelProgress(); cancelProgress = null; }
      if (result.ok) {
        this.showRenameSheet = false;
        this.renameFile = null;
        this.exitSelectionMode();
        this.notice = result.message;
        await this.loadData();
      } else {
        this.renameFeedback = result.message;
      }
    } catch {
      this.renameFeedback = '重命名失败';
    } finally {
      if (cancelProgress) { cancelProgress(); }
      this.renameBusy = false;
      this.renamePercent = 0;
      this.renameProgressText = '';
    }
  }

  private openNewFolderSheet(): void {
    this.newFolderName = '';
    this.showNewFolderSheet = true;
  }

  private async submitNewFolder(): Promise<void> {
    if (this.actionBusy) { return; }
    const clean = this.newFolderName.trim();
    if (clean.length === 0) { this.notice = '文件夹名称不能为空'; return; }
    this.actionBusy = true;
    try {
      const directory: MpStorageFile = {
        name: this.currentPath,
        path: this.currentPath,
        type: 'dir',
        sizeBytes: 0,
        extension: '',
        storage: this.activeStorage
      };
      const result = await MoviePilotRepository.shared().createStorageFolder(
        directory, clean, this.activeStorage);
      this.notice = result.message;
      if (result.ok) {
        this.showNewFolderSheet = false;
        this.newFolderName = '';
        await this.loadData();
      }
    } catch {
      this.notice = '创建文件夹失败';
    } finally {
      this.actionBusy = false;
    }
  }

  /** 本机媒体：系统文件选择器选取后复制到沙盒缓存并交给原生播放器。 */
  private async openLocalMediaPicker(): Promise<void> {
    try {
      const docPicker = new picker.DocumentViewPicker();
      const options: picker.DocumentSelectOptions = {
        maxSelectNumber: 1,
        fileSuffixFilters: [
          '视频|.mp4,.mkv,.avi,.mov,.ts,.m2ts,.webm,.flv',
          '音频|.mp3,.flac,.m4a,.wav,.aac,.ogg,.opus,.ape'
        ]
      };
      const uris = await docPicker.select(options);
      if (uris.length === 0) { return; }
      const uri = uris[0];
      const rawName = uri.substring(uri.lastIndexOf('/') + 1);
      const name = decodeURIComponent(rawName) || `local_${Date.now()}`;
      const kind = RustCoreBridge.detectPlayableMediaKind(name);
      if (kind.length === 0) {
        this.notice = '所选文件不是支持的音视频格式';
        return;
      }
      const hostCtx = this.getUIContext().getHostContext();
      const cacheDir = hostCtx ? hostCtx.cacheDir : '';
      const src = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      if (cacheDir.length === 0) {
        fileIo.closeSync(src);
        this.notice = '无法获取应用缓存目录';
        return;
      }
      const destPath = `${cacheDir}/mp_local_${Date.now()}_${name}`;
      const dest = fileIo.openSync(destPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      await fileIo.copyFile(src.fd, dest.fd);
      fileIo.closeSync(src);
      fileIo.closeSync(dest);
      this.onPlayMedia({
        url: destPath,
        title: name,
        subtitle: '本机媒体',
        isAudio: kind === 'audio',
        isSessionBound: false
      });
    } catch {
      this.notice = '未选择本地媒体或无读取权限';
    }
  }

  private currentFileSortShortLabel(): string {
    for (let i = 0; i < FILE_SORT_OPTIONS.length; i++) {
      if (FILE_SORT_OPTIONS[i].id === this.fileSortId) {
        return FILE_SORT_OPTIONS[i].shortLabel;
      }
    }
    return '名称 ↑';
  }

  private sortedFiles(): MpStorageFile[] {
    const filtered = this.files.filter((f: MpStorageFile) => {
      if (this.fileFilterId === 'dirs') { return f.type === 'dir'; }
      if (this.fileFilterId === 'files') { return f.type !== 'dir'; }
      return true;
    });
    const mode = this.fileSortId;
    return filtered.slice().sort((a: MpStorageFile, b: MpStorageFile) => {
      const aDir = a.type === 'dir';
      const bDir = b.type === 'dir';
      if (aDir !== bDir) {
        return aDir ? -1 : 1;
      }
      const nameCmp = a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' });
      if (mode === 'name_desc') {
        return -nameCmp;
      }
      if (mode === 'type_asc') {
        const extCmp = this.resolveExtLower(a).localeCompare(this.resolveExtLower(b), undefined, { numeric: true, sensitivity: 'base' });
        return extCmp !== 0 ? extCmp : nameCmp;
      }
      if (mode === 'size_desc') {
        return b.sizeBytes !== a.sizeBytes ? (b.sizeBytes - a.sizeBytes) : nameCmp;
      }
      if (mode === 'size_asc') {
        return a.sizeBytes !== b.sizeBytes ? (a.sizeBytes - b.sizeBytes) : nameCmp;
      }
      if (mode === 'time_desc') {
        const at = a.modifyTime ?? 0;
        const bt = b.modifyTime ?? 0;
        return bt !== at ? (bt - at) : nameCmp;
      }
      if (mode === 'time_asc') {
        const at = a.modifyTime ?? 0;
        const bt = b.modifyTime ?? 0;
        return at !== bt ? (at - bt) : nameCmp;
      }
      return nameCmp;
    });
  }

  private formatFileMeta(f: MpStorageFile): string {
    if (f.type === 'dir') { return '目录'; }
    const parts: string[] = [];
    if (f.sizeBytes > 0) {
      parts.push(formatByteSize(f.sizeBytes));
    }
    const ext = this.resolveExtLower(f).toUpperCase();
    if (ext.length > 0) {
      parts.push(ext);
    }
    return parts.length > 0 ? parts.join(' · ') : formatByteSize(f.sizeBytes);
  }

  @Builder
  fileSortMenuBuilder() {
    Menu() {
      MenuItemGroup({ header: '排列顺序' }) {
        ForEach(FILE_SORT_OPTIONS, (opt: FileSortOption) => {
          MenuItem({
            content: this.fileSortId === opt.id ? `✓ ${opt.label}` : opt.label
          })
            .onClick(() => {
              this.fileSortId = opt.id;
            })
        }, (opt: FileSortOption) => opt.id)
      }
      MenuItemGroup({ header: '筛选' }) {
        MenuItem({ content: this.fileFilterId === 'all' ? '✓ 全部项目' : '全部项目' })
          .onClick(() => { this.fileFilterId = 'all'; })
        MenuItem({ content: this.fileFilterId === 'dirs' ? '✓ 仅文件夹' : '仅文件夹' })
          .onClick(() => { this.fileFilterId = 'dirs'; })
        MenuItem({ content: this.fileFilterId === 'files' ? '✓ 仅文件' : '仅文件' })
          .onClick(() => { this.fileFilterId = 'files'; })
      }
    }
  }

  /** 存储下拉保持 `/storage/options` 原始名称：本地固定第一，本机媒体第二，其余随后。 */
  private localStorageOption(): MpStorageConfig | null {
    for (let i = 0; i < this.storages.length; i++) {
      if (this.storages[i].type === 'local' || storageReference(this.storages[i]) === 'local') {
        return this.storages[i];
      }
    }
    return this.storages.length > 0 ? this.storages[0] : null;
  }

  private primaryStorageOption(): MpStorageConfig {
    const local = this.localStorageOption();
    return local ? local : { name: '本地', type: 'local' };
  }

  private otherStorages(): MpStorageConfig[] {
    const primary = this.primaryStorageOption();
    const primaryRef = storageReference(primary);
    return this.storages.filter((st: MpStorageConfig) => storageReference(st) !== primaryRef);
  }

  private selectStorageFromMenu(st: MpStorageConfig): void {
    this.exitSelectionMode();
    this.switchStorage(storageReference(st));
  }

  @Builder
  storageMenuBuilder() {
    Menu() {
      MenuItem({
        content: this.activeStorage === storageReference(this.primaryStorageOption())
          ? `✓ ${this.primaryStorageOption().name}` : this.primaryStorageOption().name
      })
        .onClick(() => { this.selectStorageFromMenu(this.primaryStorageOption()); })
      MenuItem({ content: '本机媒体' })
        .onClick(() => { this.openLocalMediaPicker().catch(() => {}); })
      ForEach(this.otherStorages(), (st: MpStorageConfig) => {
        MenuItem({
          content: this.activeStorage === storageReference(st) ? `✓ ${st.name}` : st.name
        })
          .onClick(() => { this.selectStorageFromMenu(st); })
      }, (st: MpStorageConfig) => `fm_st_${storageReference(st)}`)
    }
  }

  @Builder
  fileActionMenuBuilder(f: MpStorageFile) {
    Menu() {
      if (this.selectMode && this.selectedFiles().length > 1) {
        MenuItem({ content: `刮削 (${this.selectedFiles().length})` })
          .onClick(() => { this.scrapeFiles(this.selectedFiles()).catch(() => {}); })
        MenuItem({ content: `整理 (${this.selectedFiles().length})` })
          .onClick(() => { this.openBatchManualTransfer(this.selectedFiles()).catch(() => {}); })
        MenuItem({ content: `删除 (${this.selectedFiles().length})` })
          .onClick(() => { this.beginDelete(this.selectedFiles()); })
      } else {
        if (this.canRecognizeFile(this.actionTargetFor(f))) {
          MenuItem({ content: '识别' })
            .onClick(() => { this.recognizeFile(this.actionTargetFor(f)).catch(() => {}); })
          MenuItem({ content: '刮削' })
            .onClick(() => { this.scrapeFiles([this.actionTargetFor(f)]).catch(() => {}); })
        }
        MenuItem({ content: '重命名' })
          .onClick(() => { this.openRenameSheet(this.actionTargetFor(f)); })
        if (this.canTransferFile(this.actionTargetFor(f))) {
          MenuItem({ content: '整理' })
            .onClick(() => {
              const target = this.actionTargetFor(f);
              this.openManualTransfer(target, null, this.activeStorage, target.name, target.path).catch(() => {});
            })
        }
        MenuItem({ content: '删除' })
          .onClick(() => { this.beginDelete([this.actionTargetFor(f)]); })
      }
    }
  }

  @Builder
  renameSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '重命名',
        cancelText: '关闭',
        onCancel: () => {
          if (!this.renameBusy) { this.showRenameSheet = false; }
        }
      })
      if (this.renameFile !== null) {
        Text(this.renameFilePath())
          .fontSize(11).fontColor(mpSecondaryText(this.isDark))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        TextInput({ placeholder: '新文件名或目录名', text: this.renameName })
          .fontColor(mpPrimaryText(this.isDark))
          .onChange((v: string) => {
            this.renameName = v;
            this.renameFeedback = '';
          })
        if (this.renameFileType() === 'dir') {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text('递归智能重命名目录内媒体')
                .fontSize(14).fontColor(mpPrimaryText(this.isDark))
              Text('按当前命名规则同步识别并重命名目录内音视频与字幕文件')
                .fontSize(11).fontColor(mpSecondaryText(this.isDark))
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.renameRecursive })
              .onChange((on: boolean) => { this.renameRecursive = on; })
          }.width('100%')
        }
        if (this.renameBusy && this.renameRecursive && this.renameFileType() === 'dir') {
          Column({ space: 4 }) {
            Progress({ value: this.renamePercent, total: 100, type: ProgressType.Linear })
              .width('100%')
            Text(this.renameProgressText.length > 0 ? this.renameProgressText : '正在准备批量重命名…')
              .fontSize(11).fontColor(mpSecondaryText(this.isDark)).maxLines(2).width('100%')
          }.width('100%')
        }
        if (this.renameFeedback.length > 0) {
          Text(this.renameFeedback).fontSize(12).fontColor('#E84855').width('100%')
        }
        Row({ space: 10 }) {
          Button('取消').layoutWeight(1)
            .onClick(() => { if (!this.renameBusy) { this.showRenameSheet = false; } })
          Button(this.renameBusy ? '提交中…' : '确认').layoutWeight(1)
            .enabled(!this.renameBusy && this.renameName.trim().length > 0)
            .onClick(() => { this.submitRename().catch(() => {}); })
        }.width('100%')
      }
    }.padding({ left: 16, right: 16, top: 12, bottom: 16 })
  }

  @Builder
  newFolderSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '添加文件夹',
        cancelText: '取消',
        onCancel: () => { this.showNewFolderSheet = false; }
      })
      Text(`将在 ${this.currentPath} 下创建新目录`)
        .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
      TextInput({ placeholder: '文件夹名称', text: this.newFolderName })
        .fontColor(mpPrimaryText(this.isDark))
        .onChange((v: string) => { this.newFolderName = v; })
      Row({ space: 10 }) {
        Button('取消').layoutWeight(1)
          .enabled(!this.actionBusy)
          .onClick(() => { this.showNewFolderSheet = false; })
        Button(this.actionBusy ? '创建中…' : '创建').layoutWeight(1)
          .enabled(!this.actionBusy && this.newFolderName.trim().length > 0)
          .onClick(() => { this.submitNewFolder().catch(() => {}); })
      }.width('100%')
    }.padding({ left: 16, right: 16, top: 12, bottom: 16 })
  }

  @Builder
  recognizeSheetBuilder() {
    Column({ space: 10 }) {
      HarmonySheetHeader({
        title: '识别媒体信息',
        cancelText: '关闭',
        onCancel: () => { this.showRecognizeSheet = false; }
      })
      if (this.recognizeScanning) {
        Row({ space: 10 }) {
          LoadingProgress().width(20).height(20).color(this.accentHex)
          Text('正在扫描文件夹并分组…').fontSize(13).fontColor(mpPrimaryText(this.isDark))
        }.width('100%')
      } else if (this.recognizeIsFolder && this.recognizeMergedRows.length > 0) {
        Scroll() {
          Column({ space: 12 }) {
            ForEach(this.recognizeMergedRows, (row: HarmonyMergedRecognizeRow) => {
              Row({ space: 10 }) {
                if (row.posterUrl.length > 0) {
                  MpRemoteImage({
                    src: row.posterUrl,
                    imgWidth: 52,
                    imgHeight: 74,
                    imgRadius: 8,
                    placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                  })
                }
                Column({ space: 3 }) {
                  Text(row.directoryNames.join('、'))
                    .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  Text(!row.done ? '识别中…'
                    : (row.recognized && row.title.length > 0 ? row.title : '未识别到媒体信息'))
                    .fontSize(14).fontWeight(FontWeight.Medium)
                    .fontColor(!row.done ? mpSecondaryText(this.isDark)
                      : (row.recognized && row.title.length > 0
                        ? mpPrimaryText(this.isDark) : '#E84855'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  if (row.recognized && (row.typeName.length > 0 || row.year.length > 0)) {
                    Text([row.typeName, row.year].filter((v: string) => v.length > 0).join(' · '))
                      .fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  }
                  if (row.overview.length > 0) {
                    Text(row.overview)
                      .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  }
                  if (!row.isDiscStructure) {
                    Text(this.recognizeRowEpisodes(row))
                      .fontSize(11.5).fontWeight(FontWeight.Medium).fontColor(this.accentHex).width('100%')
                  }
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              }.width('100%').alignItems(VerticalAlign.Top)
            }, (row: HarmonyMergedRecognizeRow) => `rg_${row.key}`)
          }.width('100%')
        }
        .width('100%')
        .height(420)
        .scrollBar(BarState.Auto)
        Text(`共 ${this.recognizeMergedRows.length} 个媒体 · 同剧多目录已合并 · 刮削按子目录逐个处理`)
          .fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')
      } else if (this.hasRecognizeResult) {
        Row({ space: 12 }) {
          if (this.recognizePosterUrl.length > 0) {
            MpRemoteImage({
              src: this.recognizePosterUrl,
              imgWidth: 82,
              imgHeight: 118,
              imgRadius: 10,
              placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
            })
          }
          Column({ space: 5 }) {
            Text(this.recognizeResult.title)
              .fontSize(17).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            if (this.recognizeResult.type.length > 0 || this.recognizeResult.year.length > 0) {
              Text([this.recognizeResult.type, this.recognizeResult.year]
                .filter((v: string) => v.length > 0).join(' · '))
                .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
            }
            if (this.recognizeEpisodeText().length > 0) {
              Text(this.recognizeEpisodeText())
                .fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(this.accentHex).width('100%')
            }
            if (this.recognizeResult.originalTitle.length > 0
              && this.recognizeResult.originalTitle !== this.recognizeResult.title) {
              Text(`原名：${this.recognizeResult.originalTitle}`)
                .fontSize(11).fontColor(mpSecondaryText(this.isDark)).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }
            if (this.recognizeResult.mediaSource.length > 0) {
              Text(`数据源 ${this.recognizeResult.mediaSource}`)
                .fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')
            }
            if (this.recognizeResult.mediaId.length > 0) {
              Text(`媒体 ID ${this.recognizeResult.mediaId}`)
                .fontSize(11).fontColor(mpSecondaryText(this.isDark)).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').alignItems(VerticalAlign.Top)
        if (this.recognizeResult.overview.length > 0) {
          Text(this.recognizeResult.overview)
            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(5)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
      } else if (this.recognizeIsFolder) {
        Text('文件夹内未找到视频文件')
          .fontSize(13).fontColor('#E84855').width('100%')
      } else {
        Text('未识别到媒体信息，请检查文件命名或稍后重试')
          .fontSize(13).fontColor('#E84855').width('100%')
      }
    }.padding({ left: 16, right: 16, top: 12, bottom: 16 })
  }

  @Builder
  deleteConfirmSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '删除项目',
        cancelText: '取消',
        onCancel: () => { this.showDeleteConfirm = false; }
      })
      Text(`确认删除选中的 ${this.deleteFiles.length} 个项目吗？此操作无法撤销。`)
        .fontSize(13).fontColor(mpPrimaryText(this.isDark)).width('100%')
      Row({ space: 10 }) {
        Button('取消').layoutWeight(1)
          .onClick(() => { this.showDeleteConfirm = false; })
        Button(`删除 ${this.deleteFiles.length} 项`).layoutWeight(1)
          .backgroundColor('#E84855')
          .onClick(() => { this.confirmDelete().catch(() => {}); })
      }.width('100%')
    }.padding({ left: 16, right: 16, top: 12, bottom: 16 })
  }

  @Builder
  actionProgressSheetBuilder() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        LoadingProgress().width(24).height(24).color(this.accentHex)
        Text(this.actionProgressText.length > 0 ? this.actionProgressText : '正在处理…')
          .fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1).maxLines(3)
      }.width('100%')
      Text('请保持页面打开，完成后会自动关闭')
        .fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')
    }.padding({ left: 20, right: 20, top: 20, bottom: 20 })
  }

  /** 完整传递原始文件项并固定两端 ID，提交前再次阻止跨账号链接。 */
  private buildManualPayload(preview: boolean, onlyMatch: boolean = false): string {
    const map: Record<string, Object> = {};
    if (this.mtFiles.length > 1) {
      const items: Record<string, Object>[] = [];
      for (let i = 0; i < this.mtFiles.length; i++) {
        items.push(storageFileRequestItem(this.mtFiles[i], this.mtSrcStorage));
      }
      map['fileitems'] = items;
    } else if (this.mtFile) {
      map['fileitem'] = storageFileRequestItem(this.mtFile, this.mtSrcStorage);
    }
    if (this.mtLogId !== null) { map['logid'] = this.mtLogId; }
    if (this.mtTargetStorage.length > 0) { map['target_storage'] = this.mtTargetStorage; }
    if (!onlyMatch && this.mtTargetPath.trim().length > 0) { map['target_path'] = this.mtTargetPath.trim(); }
    if (this.mtMediaSource.length > 0) { map['media_source'] = this.mtMediaSource; }
    if (this.mtMediaId.trim().length > 0) { map['media_id'] = this.mtMediaId.trim(); }
    if (this.mtMediaType.length > 0) { map['type_name'] = this.mtMediaType; }
    if (this.mtMediaType === '音乐' && this.mtMusicType.length > 0) { map['music_type'] = this.mtMusicType; }
    if (this.mtMediaType === '音乐' && this.mtMusicType === 'album') { map['music_track_match'] = this.mtMusicMatch; }
    const sn = Number(this.mtSeason);
    if (this.mtSeason.trim().length > 0 && Number.isFinite(sn)) { map['season'] = Math.round(sn); }
    if (this.mtTransferType.length > 0 && (['link', 'softlink', 'reflink'].indexOf(this.mtTransferType) < 0
      || storageAllowsLinks(this.storages, this.mtSrcStorage, this.mtTargetStorage))) { map['transfer_type'] = this.mtTransferType; }
    if (this.mtOverwriteMode.length > 0) { map['overwrite_mode'] = this.mtOverwriteMode; }
    if (this.mtEpFormat.trim().length > 0) { map['episode_format'] = this.mtEpFormat.trim(); }
    if (this.mtEpDetail.trim().length > 0) { map['episode_detail'] = this.mtEpDetail.trim(); }
    if (this.mtEpPart.trim().length > 0) { map['episode_part'] = this.mtEpPart.trim(); }
    if (this.mtEpOffset.trim().length > 0) { map['episode_offset'] = this.mtEpOffset.trim(); }
    if (this.mtEpGroup.trim().length > 0) { map['episode_group'] = this.mtEpGroup.trim(); }
    map['min_filesize'] = Math.max(0, Math.round(Number(this.mtMinFilesize) || 0));
    if (this.mtScrape !== 0) { map['scrape'] = this.mtScrape === 1; }
    if (this.mtTypeFolder !== 0) { map['library_type_folder'] = this.mtTypeFolder === 1; }
    if (this.mtCatFolder !== 0) { map['library_category_folder'] = this.mtCatFolder === 1; }
    map['from_history'] = this.mtFromHistory;
    map['preview'] = preview;
    map['reorganize'] = this.mtSkipSuccess ? false : this.mtReorganize;
    map['skip_success'] = this.mtSkipSuccess;
    return stringifyStorageRequest(map);
  }

  /** 打开整理会话时固定两端身份，关闭、重开或用户修改后的匹配回执不得覆盖新状态。 */
  private async openManualTransfer(
    file: MpStorageFile | null,
    logId: number | null,
    srcStorage: string,
    srcTitle: string,
    srcPath: string
  ): Promise<void> {
    const files: MpStorageFile[] = file ? [file] : [];
    await this.openManualTransferSession(file, files, logId, srcStorage, srcTitle, srcPath);
  }

  /** 批量整理入口：与单文件共用会话，仅把请求载荷切换为 `fileitems`。 */
  private async openBatchManualTransfer(files: MpStorageFile[]): Promise<void> {
    const supported = this.supportedTargets(files, false);
    if (supported.length === 0) { return; }
    if (supported.length === 1) {
      await this.openManualTransfer(supported[0], null, this.activeStorage, supported[0].name, supported[0].path);
      return;
    }
    await this.openManualTransferSession(
      null, supported, null, this.activeStorage,
      `已选 ${supported.length} 项`, `批量手动整理（${supported.length} 项）`
    );
  }

  /** 单项、批量与历史重新整理共用初始化流程，异步回执始终绑定本次会话代次。 */
  private async openManualTransferSession(
    file: MpStorageFile | null,
    files: MpStorageFile[],
    logId: number | null,
    srcStorage: string,
    srcTitle: string,
    srcPath: string
  ): Promise<void> {
    const generation = ++this.transferGeneration;
    this.mtOptionsReady = false;
    this.mtPreviewing = false;
    this.mtSubmitting = false;
    this.mtDirectories = [];
    this.mtFile = file;
    this.mtFiles = files;
    this.mtLogId = logId;
    this.mtSrcStorage = srcStorage || 'local';
    this.mtSrcTitle = srcTitle;
    this.mtSrcPath = srcPath;
    this.mtTargetStorage = srcStorage || 'local';
    this.mtTargetPath = '';
    this.mtMatchedPathHint = '';
    this.mtMatchedHistoryCount = 0;
    this.mtTransferType = '';
    this.mtOverwriteMode = 'never';
    this.mtMediaType = '';
    this.mtMediaSource = '';
    this.mtMediaId = '';
    this.mtSelectedMediaTitle = '';
    this.mtSeason = '';
    this.mtEpDetail = '';
    this.mtEpFormat = '';
    this.mtEpOffset = '';
    this.mtEpPart = '';
    this.mtEpGroup = '';
    this.mtMusicType = '';
    this.mtMusicMatch = 'strict';
    this.mtMinFilesize = '0';
    this.mtScrape = 0;
    this.mtTypeFolder = 0;
    this.mtCatFolder = 0;
    this.mtReorganize = false;
    this.mtSkipSuccess = false;
    this.mtFromHistory = logId !== null;
    this.mtBackground = true;
    this.mtShowAdvanced = false;
    this.mtShowSearch = false;
    this.mtSearchQuery = srcTitle.split('.')[0].substring(0, 24);
    this.mtSearchResults = [];
    this.mtPreviewItems = [];
    this.mtFeedback = '';
    this.mtFeedbackErr = false;
    this.showTransferSheet = true;

    const repo = MoviePilotRepository.shared();
    try {
      const catalog = this.storageOptionsReady ? this.storages : await repo.fetchStorages();
      if (!this.ownsTransfer(generation)) { return; }
      if (catalog.length === 0) { throw new Error('无法加载存储选项'); }
      this.storages = catalog;
      const primaryStorage = files.length > 0 ? files[0].storage : (file ? file.storage : '');
      this.mtSrcStorage = resolveStorage(catalog, primaryStorage || srcStorage || 'local');
      this.setTransferTarget(this.mtTargetStorage);
      const directories = await repo.fetchDirectories();
      if (!this.ownsTransfer(generation)) { return; }
      this.mtDirectories = directories;
      const target = this.mtTargetStorage;
      const path = this.mtTargetPath;
      const mode = this.mtTransferType;
      const overwrite = this.mtOverwriteMode;
      const matchPayload = this.buildManualPayload(false, true);
      this.mtOptionsReady = true;
      const res = await Promise.all([
        repo.matchManualTransferTargetPath(matchPayload),
        repo.matchManualTransferHistory(matchPayload)
      ]);
      if (!this.ownsTransfer(generation)) { return; }
      if (res[0] && matchPayload === this.buildManualPayload(false, true)
        && this.mtTargetStorage === target && this.mtTargetPath === path) {
        if (res[0].targetStorage.length > 0) { this.setTransferTarget(res[0].targetStorage); }
        if (res[0].targetPath.length > 0) {
          this.mtMatchedPathHint = res[0].targetPath;
          this.mtTargetPath = res[0].targetPath;
        }
        if (res[0].transferType.length > 0 && this.mtTransferType === mode
          && (['link', 'softlink', 'reflink'].indexOf(res[0].transferType) < 0
          || storageAllowsLinks(this.storages, this.mtSrcStorage, this.mtTargetStorage))) {
          this.mtTransferType = res[0].transferType;
        }
        if (res[0].overwriteMode.length > 0 && this.mtOverwriteMode === overwrite) {
          this.mtOverwriteMode = res[0].overwriteMode;
        }
      }
      if (res[1]) {
        this.mtMatchedHistoryCount = res[1].historyCount;
        if (res[1].reorganize) { this.mtReorganize = true; }
      }
    } catch {
      if (this.ownsTransfer(generation) && !this.mtOptionsReady) {
        this.mtFeedback = '无法加载整理选项，请关闭后重试';
        this.mtFeedbackErr = true;
      }
    }
  }

  /** 弹窗的异步回执仅归属于仍然打开的同一会话。 */
  private ownsTransfer(generation: number): boolean {
    return this.pageActive && this.showTransferSheet && generation === this.transferGeneration;
  }

  /** 关闭会话后使匹配、预览和提交的迟到反馈失效。 */
  private closeManualTransfer(): void {
    this.showTransferSheet = false;
    this.mtOptionsReady = false;
    this.transferGeneration += 1;
  }

  /** 改变目标账号时立即清除跨账号不可用的链接方式。 */
  private setTransferTarget(reference: string): void {
    this.mtTargetStorage = resolveStorage(this.storages, reference);
    if (!storageAllowsLinks(this.storages, this.mtSrcStorage, this.mtTargetStorage)
      && ['link', 'softlink', 'reflink'].indexOf(this.mtTransferType) >= 0) { this.mtTransferType = ''; }
  }

  /** 仅展示当前两端实例可用的整理方式。 */
  private availableTransferModes(): string[][] {
    return TRANSFER_MODES.filter((mode: string[]) => ['link', 'softlink', 'reflink'].indexOf(mode[0]) < 0
      || storageAllowsLinks(this.storages, this.mtSrcStorage, this.mtTargetStorage));
  }

  /** 整理目录候选按目标实例隔离，相同路径不会混选其他账号。 */
  private availableTransferDirectories(): MpDirectoryConfig[] {
    return this.mtDirectories.filter((directory: MpDirectoryConfig) => directory.libraryPath.length > 0
      && resolveStorage(this.storages, directory.libraryStorage || directory.storage || 'local') === this.mtTargetStorage);
  }

  /** 请求体在点击时生成，结果只回写当前会话，避免旧预览覆盖重开的弹窗。 */
  private async runManualTransfer(preview: boolean): Promise<void> {
    if (!this.mtOptionsReady || this.mtPreviewing || this.mtSubmitting || !this.ownsTransfer(this.transferGeneration)) { return; }
    const generation = this.transferGeneration;
    const payload = this.buildManualPayload(preview);
    const background = preview ? false : this.mtBackground;
    this.mtPreviewing = preview;
    this.mtSubmitting = !preview;
    this.mtFeedback = '';
    try {
      const response = await MoviePilotRepository.shared().executeManualTransfer(payload, background);
      if (!this.ownsTransfer(generation) || payload !== this.buildManualPayload(preview)) { return; }
      if (preview) {
        this.mtPreviewItems = response.previewItems;
        this.mtFeedback = response.previewItems.length > 0 ? `已生成 ${response.previewItems.length} 条目标路径预览` : response.message;
        this.mtFeedbackErr = !response.success;
      } else if (response.success) {
        this.closeManualTransfer();
        if (this.mtBackground) {
          this.notice = '已提交服务器';
          this.watchTransferCompletion();
        } else {
          this.notice = response.message || '整理完成';
        }
        if (this.activeTabIdx === 1) { await this.loadData(); }
      } else {
        this.mtFeedback = response.message;
        this.mtFeedbackErr = true;
      }
    } catch {
      if (this.ownsTransfer(generation)) { this.mtFeedback = '整理请求失败，请重试'; this.mtFeedbackErr = true; }
    } finally {
      if (this.ownsTransfer(generation)) { this.mtPreviewing = false; this.mtSubmitting = false; }
    }
  }

  private triStateLabel(state: number): string {
    if (state === 1) { return '开启'; }
    if (state === 2) { return '关闭'; }
    return '自动';
  }

  @Builder
  deleteHistorySheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '删除整理历史',
        cancelText: '取消',
        onCancel: () => { this.showDeleteHistorySheet = false; }
      })
      if (this.deletingHistoryItem) {
        Text(`「${this.deletingHistoryItem.title}」· 请选择删除范围：`)
          .fontSize(13)
          .fontColor(mpSecondaryText(this.isDark))
          .maxLines(2)
          .width('100%')
      }

      Scroll() {
        Column({ space: 10 }) {
          ForEach(HISTORY_DELETE_MODES, (opt: DeleteModeOption) => {
            Column() {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16, interactive: true }) {
                Row({ space: 10 }) {
                  SymbolGlyph($r('sys.symbol.trash'))
                    .fontSize(18)
                    .fontColor([opt.danger ? '#E84855' : this.accentHex])
                  Column({ space: 3 }) {
                    Text(opt.label)
                      .fontSize(14.5)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(opt.danger ? '#E84855' : mpPrimaryText(this.isDark))
                      .width('100%')
                    Text(opt.desc)
                      .fontSize(11.5)
                      .fontColor(mpSecondaryText(this.isDark))
                      .width('100%')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
              }
            }
            .width('100%')
            .opacity(this.deletingHistoryBusy ? 0.55 : 1)
            .onClick(async () => {
              const target = this.deletingHistoryItem;
              if (!target || this.deletingHistoryBusy) { return; }
              this.deletingHistoryBusy = true;
              const ok = await MoviePilotRepository.shared().deleteTransferHistory(target, opt.deleteSrc, opt.deleteDest);
              this.deletingHistoryBusy = false;
              this.showDeleteHistorySheet = false;
              this.notice = ok ? `已执行「${opt.label}」` : '删除整理记录失败';
              if (ok) {
                await this.loadData();
              }
            })
          }, (opt: DeleteModeOption) => opt.label)
        }
        .width('100%')
        .padding({ bottom: 20 })
      }
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  @Builder
  manualTransferSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '手动识别整理',
        cancelText: '关闭',
        onCancel: () => { this.closeManualTransfer(); }
      })

      Scroll() {
        Column({ space: 12 }) {
          CinematicPanel({ panelPadding: 13, cornerRadius: 16 }) {
            Column({ space: 4 }) {
              Text(this.mtSrcTitle).fontSize(14.5).fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark)).maxLines(2).width('100%')
              Row({ space: 6 }) {
                HarmonyEntityLogo({
                  kind: 'storage',
                  value: this.storageProvider(this.mtSrcStorage),
                  logoSize: 15,
                  cornerRadius: 4
                })
                Text(`${this.storageTitle(this.mtSrcStorage)} · ${this.mtSrcPath}`).fontSize(11.5)
                  .fontColor(mpSecondaryText(this.isDark)).maxLines(2).layoutWeight(1)
              }.width('100%')
              if (this.mtMatchedHistoryCount > 0) {
                NativeAdaptiveBadge({ text: `已匹配历史整理 ${this.mtMatchedHistoryCount} 条`, tintHex: '#F29B38' })
              }
            }.alignItems(HorizontalAlign.Start)
          }

          // 1. 目标存储与路径（搭载存储品牌图标）
          Text('目标存储').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            ForEach(this.storages, (st: MpStorageConfig) => {
              HarmonyEntityLogoPill({
                kind: 'storage',
                value: st.type,
                title: st.name || st.type,
                selected: this.mtTargetStorage === storageReference(st),
                onTap: () => { this.setTransferTarget(storageReference(st)); }
              })
            }, (st: MpStorageConfig) => `mt_st_${storageReference(st)}`)
          }.width('100%')

          if (this.mtDirectories.length > 0) {
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              ForEach(this.availableTransferDirectories(), (d: MpDirectoryConfig) => {
                if (d.libraryPath.length > 0) {
                  HarmonyEntityLogoPill({
                    kind: 'storage',
                    value: this.storageProvider(d.libraryStorage || d.storage || 'local'),
                    title: `${d.name} · ${this.storageTitle(d.libraryStorage || d.storage || 'local')}`,
                    selected: this.mtTargetPath === d.libraryPath,
                    onTap: () => {
                      this.setTransferTarget(d.libraryStorage || d.storage || 'local');
                      this.mtTargetPath = d.libraryPath;
                    }
                  })
                }
              }, (d: MpDirectoryConfig) => JSON.stringify([d.libraryStorage || d.storage || 'local', d.libraryPath, d.name]))
            }.width('100%')
          }

          Text(this.mtMatchedPathHint.length > 0 ? `目标路径（自动匹配：${this.mtMatchedPathHint}）` : '目标路径（留空自动匹配）')
            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
          TextInput({ placeholder: '/video/', text: this.mtTargetPath })
            .fontColor(mpPrimaryText(this.isDark)).placeholderColor(mpSecondaryText(this.isDark))
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(12)
            .onChange((v: string) => { this.mtTargetPath = v; })

          // 2. 整理方式 & 覆盖模式
          Text('整理方式').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
            ForEach(this.availableTransferModes(), (m: string[]) => {
              NativeAdaptivePill({
                title: m[1],
                selected: this.mtTransferType === m[0],
                onTap: () => { this.mtTransferType = m[0]; }
              })
            }, (m: string[]) => `tm_${m[0]}`)
          }.width('100%')

          Text('覆盖模式').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
            ForEach(OVERWRITE_MODES, (m: string[]) => {
              NativeAdaptivePill({
                title: m[1],
                selected: this.mtOverwriteMode === m[0],
                onTap: () => { this.mtOverwriteMode = m[0]; }
              })
            }, (m: string[]) => `om_${m[0]}`)
          }.width('100%')

          // 3. 媒体识别与数据源品牌图标
          Text('媒体识别').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
            ForEach(MEDIA_TYPES, (m: string[]) => {
              NativeAdaptivePill({
                title: m[1],
                selected: this.mtMediaType === m[0],
                onTap: () => { this.mtMediaType = m[0]; }
              })
            }, (m: string[]) => `mty_${m[0]}`)
          }.width('100%')

          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
            ForEach(MEDIA_SOURCES, (s: string[]) => {
              if (s[0].length === 0) {
                NativeAdaptivePill({
                  title: s[1],
                  selected: this.mtMediaSource === s[0],
                  onTap: () => { this.mtMediaSource = s[0]; }
                })
              } else {
                HarmonyEntityLogoPill({
                  kind: 'media_source',
                  value: s[0],
                  title: s[1],
                  selected: this.mtMediaSource === s[0],
                  onTap: () => { this.mtMediaSource = s[0]; }
                })
              }
            }, (s: string[]) => `msrc_${s[0]}`)
          }.width('100%')

          Row({ space: 8 }) {
            TextInput({ placeholder: '指定媒体 ID（留空自动识别）', text: this.mtMediaId })
              .layoutWeight(1)
              .fontColor(mpPrimaryText(this.isDark)).placeholderColor(mpSecondaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(12)
              .onChange((v: string) => { this.mtMediaId = v; })
            Button(this.mtShowSearch ? '收起搜索' : '在线搜片')
              .height(40).padding({ left: 12, right: 12 }).borderRadius(14).fontSize(12.5)
              .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2C' : '1A'))
              .fontColor(this.accentHex)
              .onClick(() => { this.mtShowSearch = !this.mtShowSearch; })
          }.width('100%')

          if (this.mtSelectedMediaTitle.length > 0) {
            Text(`已指定媒体：${this.mtSelectedMediaTitle} (${this.mtMediaId})`)
              .fontSize(12).fontColor('#34C759').width('100%')
          }

          if (this.mtShowSearch) {
            CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  TextInput({ placeholder: '输入片名检索 TMDB / 豆瓣 / Bangumi ID…', text: this.mtSearchQuery })
                    .layoutWeight(1)
                    .fontColor(mpPrimaryText(this.isDark)).placeholderColor(mpSecondaryText(this.isDark))
                    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(10)
                    .onChange((v: string) => { this.mtSearchQuery = v; })
                  Button(this.mtSearching ? '…' : '搜索')
                    .height(38).borderRadius(12).backgroundColor(this.accentHex).fontColor(Color.White).fontSize(12.5)
                    .onClick(async () => {
                      if (this.mtSearchQuery.trim().length === 0) { return; }
                      this.mtSearching = true;
                      this.mtSearchResults = (await MoviePilotRepository.shared().searchMedia(
                        this.mtSearchQuery,
                        this.mtMediaType === '音乐' ? 'music' : 'media',
                        this.mtMediaSource
                      )).slice(0, 6);
                      this.mtSearching = false;
                    })
                }.width('100%')

                if (this.mtSearching) {
                  HarmonySkeletonHost({ loadingLabel: '正在检索匹配媒体' }) {
                    Column({ space: 8 }) {
                      ForEach([0, 1, 2], (idx: number) => {
                        Row({ space: 10 }) {
                          HarmonySkeletonBlock({ blockWidth: 36, blockHeight: 52, cornerRadius: 6, shimmerSweep: true })
                          Column({ space: 5 }) {
                            HarmonySkeletonBlock({ blockWidth: '64%', blockHeight: 13, cornerRadius: 4 })
                            HarmonySkeletonBlock({ blockWidth: '46%', blockHeight: 11, cornerRadius: 4, tone: 'subtle' })
                          }
                          .layoutWeight(1)
                          .alignItems(HorizontalAlign.Start)
                          HarmonySkeletonBlock({ blockWidth: 32, blockHeight: 16, cornerRadius: 5, tone: 'subtle' })
                        }
                        .width('100%')
                        .padding({ top: 4, bottom: 4 })
                      }, (idx: number) => `mt_srch_sk_${idx}`)
                    }
                    .width('100%')
                  }
                } else {
                  ForEach(this.mtSearchResults, (m: MpMediaItem) => {
                    Row({ space: 10 }) {
                      if (m.posterUrl.length > 0) {
                        MpRemoteImage({
                          src: m.posterUrl,
                          imgWidth: 36,
                          imgHeight: 52,
                          imgRadius: 6,
                          placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                        })
                      }
                      Column({ space: 2 }) {
                        Text(m.title).fontSize(13).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).maxLines(1)
                        Text(`${m.type}${m.year ? ' · ' + m.year : ''} · ID: ${m.tmdbId || m.doubanId || m.mediaId || m.id}`)
                          .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                      Text('选用').fontSize(12).fontColor(this.accentHex).fontWeight(FontWeight.Bold)
                    }
                    .width('100%').padding({ top: 4, bottom: 4 })
                    .onClick(() => {
                      this.mtMediaId = m.tmdbId || m.doubanId || m.mediaId || m.id;
                      this.mtMediaSource = m.tmdbId ? 'themoviedb' : (m.doubanId ? 'douban' : (m.source || this.mtMediaSource));
                      if (m.type === '电影' || m.type === '电视剧' || m.type === '音乐') { this.mtMediaType = m.type; }
                      this.mtSelectedMediaTitle = m.title;
                      this.mtShowSearch = false;
                    })
                  }, (m: MpMediaItem) => `mts_${m.id}`)
                }
              }
            }
          }

          // 4. 剧集 / 音乐专属参数
          if (this.mtMediaType === '电视剧') {
            CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
              Column({ space: 8 }) {
                Text('剧集精细参数').fontSize(13).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
                Row({ space: 8 }) {
                  TextInput({ placeholder: '季数 (如 1)', text: this.mtSeason }).type(InputType.Number).layoutWeight(1)
                    .fontColor(mpPrimaryText(this.isDark)).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(10)
                    .onChange((v: string) => { this.mtSeason = v; })
                  TextInput({ placeholder: '指定集 (如 1,2-5)', text: this.mtEpDetail }).layoutWeight(1)
                    .fontColor(mpPrimaryText(this.isDark)).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(10)
                    .onChange((v: string) => { this.mtEpDetail = v; })
                }.width('100%')
                Row({ space: 8 }) {
                  TextInput({ placeholder: '集匹配格式 (如 {ep})', text: this.mtEpFormat }).layoutWeight(1)
                    .fontColor(mpPrimaryText(this.isDark)).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(10)
                    .onChange((v: string) => { this.mtEpFormat = v; })
                  TextInput({ placeholder: '集偏移 (如 EP+12)', text: this.mtEpOffset }).layoutWeight(1)
                    .fontColor(mpPrimaryText(this.isDark)).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(10)
                    .onChange((v: string) => { this.mtEpOffset = v; })
                }.width('100%')
                Row({ space: 8 }) {
                  TextInput({ placeholder: '分段 (如 part1)', text: this.mtEpPart }).layoutWeight(1)
                    .fontColor(mpPrimaryText(this.isDark)).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(10)
                    .onChange((v: string) => { this.mtEpPart = v; })
                  TextInput({ placeholder: '剧集组 ID', text: this.mtEpGroup }).layoutWeight(1)
                    .fontColor(mpPrimaryText(this.isDark)).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(10)
                    .onChange((v: string) => { this.mtEpGroup = v; })
                }.width('100%')
              }
            }
          } else if (this.mtMediaType === '音乐') {
            CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
              Column({ space: 8 }) {
                Text('音乐整理参数').fontSize(13).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
                Row({ space: 8 }) {
                  NativeAdaptivePill({ title: '自动', selected: this.mtMusicType === '', onTap: () => { this.mtMusicType = ''; } })
                  NativeAdaptivePill({ title: '专辑', selected: this.mtMusicType === 'album', onTap: () => { this.mtMusicType = 'album'; } })
                  NativeAdaptivePill({ title: '单曲', selected: this.mtMusicType === 'track', onTap: () => { this.mtMusicType = 'track'; } })
                }.width('100%')
                if (this.mtMusicType === 'album') {
                  Row({ space: 8 }) {
                    NativeAdaptivePill({ title: '严格曲目匹配', selected: this.mtMusicMatch === 'strict', onTap: () => { this.mtMusicMatch = 'strict'; } })
                    NativeAdaptivePill({ title: '宽松匹配', selected: this.mtMusicMatch === 'loose', onTap: () => { this.mtMusicMatch = 'loose'; } })
                  }.width('100%')
                }
              }
            }
          }

          // 5. 高级三态开关与策略折叠区
          Row() {
            Text('高级选项（刮削、分类目录、体积与重整理）')
              .fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(this.accentHex).layoutWeight(1)
            SymbolGlyph($r(this.mtShowAdvanced ? 'sys.symbol.chevron_up' : 'sys.symbol.chevron_down'))
              .fontSize(16).fontColor([this.accentHex])
          }
          .width('100%').padding({ top: 6, bottom: 4 })
          .onClick(() => { this.mtShowAdvanced = !this.mtShowAdvanced; })

          if (this.mtShowAdvanced) {
            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Column({ space: 10 }) {
                Row() {
                  Text('自动刮削元数据').fontSize(13.5).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  NativeAdaptivePill({
                    title: this.triStateLabel(this.mtScrape),
                    selected: this.mtScrape !== 0,
                    onTap: () => { this.mtScrape = (this.mtScrape + 1) % 3; }
                  })
                }.width('100%')
                Row() {
                  Text('按媒体类型分类目录').fontSize(13.5).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  NativeAdaptivePill({
                    title: this.triStateLabel(this.mtTypeFolder),
                    selected: this.mtTypeFolder !== 0,
                    onTap: () => { this.mtTypeFolder = (this.mtTypeFolder + 1) % 3; }
                  })
                }.width('100%')
                Row() {
                  Text('按二级分类创建目录').fontSize(13.5).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  NativeAdaptivePill({
                    title: this.triStateLabel(this.mtCatFolder),
                    selected: this.mtCatFolder !== 0,
                    onTap: () => { this.mtCatFolder = (this.mtCatFolder + 1) % 3; }
                  })
                }.width('100%')

                Divider().color(HarmonyThemeColors.divider(this.isDark))

                Row({ space: 8 }) {
                  Text('最小文件体积 (MB)').fontSize(13.5).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  TextInput({ placeholder: '0', text: this.mtMinFilesize })
                    .type(InputType.Number).width(92)
                    .fontColor(mpPrimaryText(this.isDark)).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(10)
                    .onChange((v: string) => { this.mtMinFilesize = v; })
                }.width('100%')

                Row() {
                  Text('跳过已成功整理文件').fontSize(13.5).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.mtSkipSuccess })
                    .selectedColor(this.accentHex).onChange((v: boolean) => { this.mtSkipSuccess = v; })
                }.width('100%')
                Row() {
                  Text('重新整理已有历史记录').fontSize(13.5).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.mtReorganize })
                    .selectedColor(this.accentHex).onChange((v: boolean) => { this.mtReorganize = v; })
                }.width('100%')
                Row() {
                  Text('提交至后台队列执行').fontSize(13.5).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.mtBackground })
                    .selectedColor(this.accentHex).onChange((v: boolean) => { this.mtBackground = v; })
                }.width('100%')
              }
            }
          }

          if (this.mtFeedback.length > 0) {
            Text(this.mtFeedback)
              .fontSize(12.5)
              .fontColor(this.mtFeedbackErr ? '#E84855' : '#34C759')
              .width('100%')
          }

          if (this.mtPreviewItems.length > 0) {
            CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
              Column({ space: 8 }) {
                Text(`整理路径预览 (${this.mtPreviewItems.length})`)
                  .fontSize(13.5).fontWeight(FontWeight.Bold).fontColor(this.accentHex).width('100%')
                ForEach(this.mtPreviewItems.slice(0, 12), (pv: MpManualTransferPreviewItem, idx: number) => {
                  Column({ space: 2 }) {
                    if (pv.title.length > 0) {
                      Text(pv.title).fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).width('100%')
                    }
                    Text(`→ ${pv.dest || pv.src}`).fontSize(11).fontColor('#34C759').maxLines(2).width('100%')
                  }.width('100%')
                }, (_pv: MpManualTransferPreviewItem, idx: number) => `pv_${idx}`)
              }
            }
          }
        }.padding({ bottom: 16 })
      }.scrollBar(BarState.Off).layoutWeight(1)

      Row({ space: 10 }) {
        Button(this.mtPreviewing ? '预览中…' : '预览整理')
          .layoutWeight(1).height(46).borderRadius(23)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .fontColor(mpPrimaryText(this.isDark)).fontWeight(FontWeight.Medium)
          .enabled(this.mtOptionsReady && !this.mtPreviewing && !this.mtSubmitting)
          .onClick(() => this.runManualTransfer(true))

        Button(this.mtSubmitting ? '提交中…' : '立即整理')
          .layoutWeight(1).height(46).borderRadius(23)
          .backgroundColor(this.accentHex)
          .fontColor(Color.White).fontWeight(FontWeight.Bold)
          .enabled(this.mtOptionsReady && !this.mtPreviewing && !this.mtSubmitting)
          .onClick(() => this.runManualTransfer(false))
      }.width('100%')
    }.padding(20).width('100%').height('100%')
  }

  build() {
    Column({ space: 10 }) {
      NativeBackHeader({
        title: this.activeTabIdx === 0
          ? (this.selectMode ? `已选 ${this.selectedKeys.length} 项`
            : (this.loading ? '文件管理' : `文件管理 (${this.files.length})`))
          : (this.loading ? '整理历史' : `整理历史 (${this.history.length})`),
        subtitle: this.activeTabIdx === 0
          ? (this.selectMode ? '点击项目切换选中' : this.storageTitle(this.activeStorage)) : '',
        secondarySymbol: this.activeTabIdx === 0
          ? (this.selectMode ? 'sys.symbol.checkmark' : 'sys.symbol.folder') : '',
        secondaryAccessibility: this.selectMode ? '全选' : '添加文件夹',
        trailingSymbol: this.activeTabIdx === 0
          ? (this.selectMode ? 'sys.symbol.xmark' : 'sys.symbol.checkmark_circle_fill')
          : 'sys.symbol.arrow_clockwise',
        trailingAccessibility: this.selectMode ? '退出多选' : '多选或刷新',
        onBack: () => {
          if (this.selectMode) {
            this.exitSelectionMode();
          } else if (this.activeTabIdx === 0 && this.currentPath !== '/') {
            this.navigateUpDirectory();
          } else {
            this.onBack();
          }
        },
        onSecondaryClick: () => {
          if (this.activeTabIdx !== 0) { return; }
          if (!this.selectMode) {
            this.openNewFolderSheet();
            return;
          }
          const all = this.sortedFiles();
          const allSelected = all.length > 0 && all.every((f: MpStorageFile) => {
            return this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0;
          });
          this.selectedKeys = allSelected
            ? [] : all.map((f: MpStorageFile) => this.fileSelectionKey(f));
        },
        onTrailingClick: () => {
          if (this.activeTabIdx !== 0) {
            this.loadData();
            return;
          }
          if (this.selectMode) {
            this.exitSelectionMode();
          } else {
            this.selectMode = true;
            this.selectedKeys = [];
          }
        }
      })

      HarmonyPillTabBar({
        tabs: ['文件管理', '整理历史'],
        selectedIndex: this.activeTabIdx,
        onSelect: (idx: number) => {
          this.activeTabIdx = idx;
          this.exitSelectionMode();
          this.syncBackInterceptFlag();
          this.loadData();
        }
      })

      if (this.notice.length > 0) {
        Text(this.notice).fontSize(12).fontColor('#34C759').padding({ left: 16, right: 16 }).width('100%')
      }

      if (this.activeTabIdx === 0) {
        // 固定第二行：存储下拉（原始名称） + 路径面包屑 + 排序 + 项目计数
        Row({ space: 8 }) {
          Row({ space: 5 }) {
            HarmonyEntityLogo({
              kind: 'storage',
              value: this.storageProvider(this.activeStorage),
              logoSize: 16,
              cornerRadius: 4
            })
            Text(this.storageTitle(this.activeStorage))
              .fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(12).fontColor([mpSecondaryText(this.isDark)])
          }
          .padding({ left: 9, right: 8, top: 6, bottom: 6 })
          .borderRadius(10)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .constraintSize({ maxWidth: 150 })
          .bindMenu(this.storageMenuBuilder())

          Text(this.currentPath)
            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .onClick(() => {
              if (this.currentPath !== '/') { this.navigateUpDirectory(); }
            })

          Row({ space: 4 }) {
            Text(this.currentFileSortShortLabel())
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(12)
              .fontColor([mpSecondaryText(this.isDark)])
          }
          .padding({ left: 10, right: 9, top: 5, bottom: 5 })
          .borderRadius(10)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .bindMenu(this.fileSortMenuBuilder())

          Text(`${this.sortedFiles().length} 项`)
            .fontSize(11).fontColor(mpSecondaryText(this.isDark)).maxLines(1)
        }.width('100%').padding({ left: 16, right: 16 })
      } else {
        Row() {
          TextInput({ placeholder: '搜索片名或路径…', text: this.historyQuery })
            .width('100%')
            .fontColor(mpPrimaryText(this.isDark)).placeholderColor(mpSecondaryText(this.isDark))
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).borderRadius(16)
            .onChange((v: string) => { this.historyQuery = v; })
        }.padding({ left: 16, right: 16 })

        Column() {
          HarmonySegmentedSwitch({
            options: ['全部', '成功', '失败'],
            selectedIndex: this.historyFilterIdx,
            onSelect: (idx: number) => { this.historyFilterIdx = idx; }
          })
        }.padding({ left: 16, right: 16 })
      }

      if (this.loading) {
        if (this.activeTabIdx === 0) {
          HarmonyCardGridSkeleton({
            variant: 'file',
            fillViewport: true,
            bottomPadding: 40
          })
        } else {
          HarmonyPosterRowCardGridSkeleton({
            variant: 'history',
            fillViewport: true,
            bottomPadding: 40
          })
        }
      } else if (this.activeTabIdx === 0 && this.sortedFiles().length === 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.folder')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
          Text('当前目录为空').fontSize(14).fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.activeTabIdx === 1 && this.filteredHistory().length === 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.clock')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
          Text('暂无匹配的整理历史记录').fontSize(14).fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          if (this.activeTabIdx === 0) {
            ForEach(this.sortedFiles(), (f: MpStorageFile) => {
              GridItem() {
                Row({ space: 6 }) {
                  Column() {
                    CinematicPanel({ panelPadding: 13, cornerRadius: 16, interactive: true }) {
                      Row({ space: 10 }) {
                        if (this.selectMode) {
                          Stack() {
                            Circle()
                              .width(22).height(22)
                              .fill(this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0
                                ? this.accentHex : Color.Transparent)
                              .stroke(this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0
                                ? this.accentHex : mpSecondaryText(this.isDark))
                              .strokeWidth(1.5)
                            if (this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0) {
                              SymbolGlyph($r('sys.symbol.checkmark'))
                                .fontSize(13).fontColor([Color.White])
                            }
                          }.width(24).height(24)
                        }
                        SymbolGlyph($r(f.type === 'dir' ? 'sys.symbol.folder_fill' : 'sys.symbol.doc_text'))
                          .fontSize(22)
                          .fontColor([f.type === 'dir' ? '#F29B38' : this.accentHex])
                        Column({ space: 3 }) {
                          Text(f.name)
                            .fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(this.formatFileMeta(f))
                            .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                        }.layoutWeight(1).alignItems(HorizontalAlign.Start)

                        if (!this.selectMode && f.type !== 'dir'
                          && RustCoreBridge.detectPlayableMediaKind(f.name).length > 0) {
                          NativeAdaptivePill({
                            title: this.playingStoragePath === f.path ? '缓冲中…' : '播放',
                            selected: this.playingStoragePath === f.path,
                            onTap: () => {
                              this.playStorageFileItem(
                                f.storage || this.activeStorage,
                                f.path,
                                f.name,
                                f.sizeBytes
                              ).catch(() => {});
                            }
                          })
                        }

                        if (!this.selectMode) {
                          NativeAdaptivePill({
                            title: '整理',
                            selected: false,
                            onTap: () => this.openManualTransfer(f, null, this.activeStorage, f.name, f.path)
                          })
                        }
                      }.width('100%')
                    }
                  }
                  .layoutWeight(1)
                  .borderRadius(16)
                  .border({
                    width: this.selectMode
                      && this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0 ? 1.2 : 0,
                    color: this.accentHex
                  })
                  .onClick(() => {
                    if (this.selectMode) {
                      this.toggleFileSelection(f);
                    } else if (f.type === 'dir') {
                      this.enterDirectory(f);
                    } else if (RustCoreBridge.detectPlayableMediaKind(f.name).length > 0) {
                      this.playStorageFileItem(
                        f.storage || this.activeStorage,
                        f.path,
                        f.name,
                        f.sizeBytes
                      ).catch(() => {});
                    } else {
                      this.openManualTransfer(f, null, this.activeStorage, f.name, f.path);
                    }
                  })
                  .gesture(LongPressGesture({ repeat: false }).onAction(() => {
                    if (!this.selectMode) { this.selectMode = true; }
                    this.toggleFileSelection(f);
                  }))

                  Text('⋮')
                    .fontSize(20)
                    .fontWeight(this.selectMode
                      && this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0
                      ? FontWeight.Bold : FontWeight.Normal)
                    .fontColor(this.selectMode
                      && this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0
                      ? this.accentHex : mpSecondaryText(this.isDark))
                    .width(30).height(44)
                    .textAlign(TextAlign.Center)
                    .borderRadius(15)
                    .backgroundColor(this.selectMode
                      && this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0
                      ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '30' : '1A')
                      : Color.Transparent)
                    .bindMenu(this.fileActionMenuBuilder(f))
                }.width('100%').alignItems(VerticalAlign.Center)
              }
            }, (f: MpStorageFile) => JSON.stringify([f.storage, f.path, f.fileId || '', f.name]))
          } else {
            ForEach(this.filteredHistory(), (h: MpTransferHistoryItem) => {
              GridItem() {
                CinematicPanel({ panelPadding: 13, cornerRadius: 18 }) {
                  Row({ space: 12 }) {
                    Column() {
                      if (h.posterUrl.length > 0) {
                        MpRemoteImage({
                          src: h.posterUrl,
                          imgWidth: 58,
                          imgHeight: 84,
                          imgRadius: 10,
                          placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                        })
                      } else {
                        Column()
                          .width(58)
                          .height(84)
                          .borderRadius(10)
                          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                      }
                    }
                    .onClick(() => this.openManualTransfer(null, h.id, h.srcStorage, h.title, h.src))

                    Column({ space: 5 }) {
                      Row({ space: 6 }) {
                        Text(`${h.title}${h.seasons ? ' ' + h.seasons : ''}${h.episodes ? h.episodes : ''}`)
                          .fontSize(14.5).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                          .onClick(() => this.openManualTransfer(null, h.id, h.srcStorage, h.title, h.src))
                        NativeAdaptiveBadge({
                          text: h.status ? '成功' : '失败',
                          tintHex: h.status ? '#34C759' : '#E84855'
                        })
                      }.width('100%')

                      Text(`${h.mode} · ${h.date}`).fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')

                      Row({ space: 5 }) {
                        HarmonyEntityLogo({ kind: 'storage', value: this.storageProvider(h.srcStorage), logoSize: 13, cornerRadius: 3 })
                        Text(`${this.storageTitle(h.srcStorage)}：${h.src}`)
                          .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                      }.width('100%')

                      Row({ space: 5 }) {
                        HarmonyEntityLogo({ kind: 'storage', value: this.storageProvider(h.destStorage), logoSize: 13, cornerRadius: 3 })
                        Text(`${this.storageTitle(h.destStorage)}：${h.dest}`)
                          .fontSize(11).fontColor(this.accentHex)
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                      }.width('100%')

                      Row({ space: 8 }) {
                        if (h.status && h.dest.length > 0 && RustCoreBridge.detectPlayableMediaKind(h.dest).length > 0) {
                          Row({ space: 4 }) {
                            SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
                            Text(this.playingStoragePath === h.dest ? '缓冲中…' : '播放')
                              .fontSize(12)
                              .fontWeight(FontWeight.Bold)
                              .fontColor(Color.White)
                          }
                          .padding({ left: 10, right: 11, top: 5, bottom: 5 })
                          .borderRadius(12)
                          .backgroundColor(this.accentHex)
                          .onClick(() => {
                            const slashIdx = h.dest.lastIndexOf('/');
                            const destName = slashIdx >= 0 ? h.dest.substring(slashIdx + 1) : h.title;
                            this.playStorageFileItem(
                              h.destStorage || 'local',
                              h.dest,
                              destName || h.title,
                              0
                            ).catch(() => {});
                          })
                        }

                        Row({ space: 4 }) {
                          SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(12).fontColor([this.accentHex])
                          Text('重新整理').fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accentHex)
                        }
                        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                        .borderRadius(12)
                        .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '24' : '16'))
                        .onClick(() => this.openManualTransfer(null, h.id, h.srcStorage, h.title, h.src))

                        Blank()

                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
                        }
                        .width(32)
                        .height(32)
                        .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                        .accessibilityText('删除整理记录')
                        .onClick(() => {
                          this.deletingHistoryItem = h;
                          this.showDeleteHistorySheet = true;
                        })
                      }.width('100%').margin({ top: 2 })
                    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  }.width('100%')
                }
              }
            }, (h: MpTransferHistoryItem) => String(h.id))
          }
        }
        .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(this.windowWidthVp))
        .columnsGap(10)
        .rowsGap(10)
        .padding({ left: 16, right: 16, bottom: 40 })
        .scrollBar(BarState.Off)
        .layoutWeight(1)
      }

      Blank().width(0).height(0).bindSheet($$this.showTransferSheet, this.manualTransferSheetBuilder(), {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showDeleteHistorySheet, this.deleteHistorySheetBuilder(), {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showRenameSheet, this.renameSheetBuilder(), {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showNewFolderSheet, this.newFolderSheetBuilder(), {
        detents: [SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showRecognizeSheet, this.recognizeSheetBuilder(), {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.showDeleteConfirm, this.deleteConfirmSheetBuilder(), {
        detents: [SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      })
      Blank().width(0).height(0).bindSheet($$this.actionBusy, this.actionProgressSheetBuilder(), {
        detents: [SheetSize.MEDIUM],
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
