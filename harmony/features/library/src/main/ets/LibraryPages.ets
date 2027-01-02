import {
  RustCoreBridge,
  MoviePilotRepository,
  MpStorageFile,
  MpTransferHistoryItem,
  MpTransferQueueItem,
  MpOperationOutcome,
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
  HarmonyFormDivider,
  HarmonyFormSectionHeader,
  HarmonyFormInputRow,
  HarmonyFormToggleRow,
  HarmonyFormValueRow,
  HarmonyFormSearchBar,
  mpPrimaryText,
  mpSecondaryText,
  mpMutedText,
  mpOnAccentText,
  harmonyText,
  HarmonyDynamicLight,
  HarmonyBottomNavScrollBridge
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

/** 历史删除的稳定选项，标签和说明在渲染时翻译。 */
interface DeleteModeOption {
  label: string;
  desc: string;
  deleteSrc: boolean;
  deleteDest: boolean;
  danger: boolean;
}

const HISTORY_DELETE_MODES: DeleteModeOption[] = [
  { label: '仅删除历史记录', desc: '保留源文件与媒体库整理文件', deleteSrc: false, deleteDest: false, danger: false },
  { label: '删除历史记录及源文件', desc: '同时清理原目录中的源文件', deleteSrc: true, deleteDest: false, danger: true },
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

/** 批量智能重命名的单行状态。 */
interface HarmonyBatchRenameItem {
  file: MpStorageFile;
  originalName: string;
  newName: string;
  /** 'idle' | 'recognizing' | 'success' | 'failure' */
  state: string;
}

const BATCH_RENAME_IDLE: string = 'idle';
const BATCH_RENAME_RECOGNIZING: string = 'recognizing';
const BATCH_RENAME_SUCCESS: string = 'success';
const BATCH_RENAME_FAILURE: string = 'failure';

/** 将已知的媒体类型归一到共享文案键。 */
function recognizeMediaTypeKey(raw: string): string {
  const value = raw.trim();
  if (value.length === 0) { return ''; }
  const lower = value.toLowerCase();
  if (lower === 'movie' || lower === 'film' || value === '电影') { return '电影'; }
  if (lower === 'tv' || lower === 'series' || value === '电视剧' || value === '剧集') { return '电视剧'; }
  if (lower === 'anime' || lower === 'animation' || value === '动漫' || value === '动画') { return '动漫'; }
  if (lower === 'music' || value === '音乐') { return '音乐'; }
  if (lower === 'variety' || value === '综艺') { return '综艺'; }
  if (lower === 'documentary' || value === '纪录片') { return '纪录片'; }
  return '';
}

/**
 * 鸿蒙多存储文件管理、整理历史与 1:1 对齐 iOS 的全量「手动识别整理」页：
 * - 文件管理搭载真实存储品牌图标（115/阿里云盘/Rclone/SMB/本地），支持系统侧滑返回上级目录；
 * - 整理历史支持点击重整理，并配备 4 模式精准删除弹窗（`DELETE /api/v1/history/transfer`）；
 * - 手动整理完整覆盖数据源与存储品牌图标及「预览整理 / 添加到整理队列」真实提交。
 */
@Component
export struct HarmonyLibraryPage {
  @StorageProp(MoviePilotRepository.KEY_LITE_EDITION) isLite: boolean = false;
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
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
  @State private fileReadErrorKey: string = '';
  @State private fileSortId: string = 'name_asc';
  @State private fileFilterId: string = 'all';
  @State private fileQuery: string = '';
  @State private history: MpTransferHistoryItem[] = [];
  @State private historyQuery: string = '';
  @State private historyTotal: number = 0;
  @State private historyHasMore: boolean = false;
  @State private historyLoadingMore: boolean = false;
  @State private historyReadError: boolean = false;
  @State private historyNextError: boolean = false;
  private historyNextPage: number = 1;
  private historyReadSequence: number = 0;
  private historySearchTimer: number = -1;
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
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
  @State private renameRecommending: boolean = false;
  @State private renameStatus: string = '';
  @State private renameStatusError: boolean = false;
  @State private showRecognizeSheet: boolean = false;
  @State private recognizeBusy: boolean = false;
  @State private hasRecognizeResult: boolean = false;
  @State private recognizeFileName: string = '';
  @State private recognizeOverviewExpanded: boolean = false;
  @State private recognizeResult: MpStorageRecognizeResult = {
    title: '', originalTitle: '', type: '', year: '',
    seasonEpisode: '', category: '', resolution: '', resourceType: '', resourceTeam: '',
    videoEncode: '', audioEncode: '', webSource: '',
    mediaSource: '', mediaId: '', overview: '',
    posterPath: '', episodeCount: 0, seasonCount: 0, itemEpisode: ''
  };
  // 批量智能重命名
  @State private showBatchRenameSheet: boolean = false;
  @State private batchRenameItems: HarmonyBatchRenameItem[] = [];
  @State private batchRenameBusy: boolean = false;
  @State private batchRenameError: string = '';
  @State private batchRenameStatus: string = '';
  @State private showDeleteConfirm: boolean = false;
  @State private deleteFiles: MpStorageFile[] = [];
  @State private actionBusy: boolean = false;
  @State private actionProgressText: string = '';

  // 整理历史 4 模式删除弹窗状态
  @State private showDeleteHistorySheet: boolean = false;
  @State private deletingHistoryItem: MpTransferHistoryItem | null = null;
  @State private deletingHistoryBusy: boolean = false;

  // 整理队列抽屉状态
  @State private showTransferQueueSheet: boolean = false;
  @State private transferQueueItems: MpTransferQueueItem[] = [];
  @State private loadingTransferQueue: boolean = false;
  @State private transferQueueBusyPath: string = '';
  @State private transferQueueNotice: string = '';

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
  onOpenDeviceSmb: () => void = () => {};
  onOpenBluRay: () => void = () => {};
  /** 回传当前入口所属的目录与父目录标识，供切换主 Tab 时恢复。 */
  onFileLocationChanged: (request: string, storage: string, path: string, directories: MpStorageFile[]) => void = () => {};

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
    if (catalog.length === 0) { this.notice = this.t('无法加载存储选项，请稍后重试'); return; }
    const cleanStorage = resolveStorage(catalog, (storage || 'local').trim());
    const displayName = fileName.trim() || cleanPath.substring(cleanPath.lastIndexOf('/') + 1) || this.t('存储媒体');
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
        this.notice = this.t('当前存储或后端版本暂不支持在线流式播放，请升级 MoviePilot 后端或检查存储配置');
        return;
      }

      const dotIdx = displayName.lastIndexOf('.');
      const ext = dotIdx >= 0 ? displayName.substring(dotIdx) : '';
      const hostCtx = this.getUIContext().getHostContext();
      const cacheDir = hostCtx ? hostCtx.cacheDir : '';
      if (!cacheDir) {
        this.playingStoragePath = '';
        this.notice = this.t('无法获取应用缓存目录');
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
          this.notice = this.t('无法解析 STRM 文件中的有效播放直链');
          return;
        }
        this.notice = '';
        const stem = displayName.replace(/\.strm$/i, '') || displayName;
        this.onPlayMedia({
          url: strmSpec.url,
          headers: strmSpec.headers,
          activeRouteKind: 'strm_direct',
          title: stem,
          subtitle: subLabel,
          isAudio: strmSpec.mediaKind === 'audio',
          isSessionBound: false
        });
      } else {
        this.notice = this.t('读取 STRM 播放链接失败，请检查网络连接或存储配置');
      }
    } catch {
      if (!this.pageActive || generation !== this.loadGeneration) { return; }
      this.playingStoragePath = '';
      this.notice = this.t('启动存储媒体播放失败');
    }
  }

  /** 关闭音乐后清除整理弹层中的音乐身份与在途搜索。 */
  private onMusicPolicyChanged(): void {
    if (!MoviePilotRepository.allowsMediaType(this.mtMediaType) || !MoviePilotRepository.allowsMediaSource(this.mtMediaSource)) {
      this.mtMediaType = '';
      this.mtMediaSource = '';
      this.mtMediaId = '';
      this.mtSelectedMediaTitle = '';
      this.mtSearchResults = [];
      this.transferGeneration += 1;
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
    this.historyReadSequence++;
    if (this.historySearchTimer >= 0) { clearTimeout(this.historySearchTimer); this.historySearchTimer = -1; }
    this.loadGeneration += 1;
    this.metadataGeneration += 1;
    this.transferGeneration += 1;
    AppStorage.setOrCreate('mp_file_can_navigate_up', false);
  }

  /** 将当前文件目录和目录内返回能力同步给原生容器。 */
  private syncBackInterceptFlag(): void {
    const canUp = this.activeTabIdx === 0 && this.currentPath !== '/';
    AppStorage.setOrCreate('mp_file_can_navigate_up', canUp);
    if (this.pageActive && this.activeTabIdx === 0) {
      this.onFileLocationChanged(this.initialFileRequest, this.activeStorage, this.currentPath, this.activeDirectoryChain());
    }
  }

  /** 只携带同实例的当前目录及父链，保留云盘后端使用的 fileid。 */
  private activeDirectoryChain(): MpStorageFile[] {
    const current = this.currentPath.replace(/\\/g, '/').replace(/\/+$/, '');
    return Array.from(this.directoryItems.values()).filter((directory: MpStorageFile): boolean => {
      const path = directory.path.replace(/\\/g, '/').replace(/\/+$/, '');
      return directory.storage === this.activeStorage && (current === path || current.startsWith(path + '/'));
    });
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
    this.fileQuery = '';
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
      this.fileQuery = '';
      this.appliedFileRequest = this.initialFileRequest;
      this.files = [];
      this.notice = '';
      this.playingStoragePath = '';
      this.storageOptionsReady = false;
      this.directoryItems.clear();
      const directories = item['directories'] as MpStorageFile[] | undefined;
      if (Array.isArray(directories)) {
        for (const directory of directories) {
          if (directory.storage !== this.activeStorage) { continue; }
          const key = JSON.stringify([directory.storage, directory.path.replace(/[\\/]+$/, '')]);
          this.directoryItems.set(key, directory);
        }
      }
      this.loadGeneration += 1;
    } catch {
      this.notice = this.t('文件入口参数无效');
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
    this.fileReadErrorKey = '';
    try {
      const sts = await MoviePilotRepository.shared().fetchStorages();
      if (!this.pageActive || generation !== this.metadataGeneration) { return; }
      if (sts.length === 0) { throw new Error('无法加载存储选项'); }
      this.storages = sts;
      this.activeStorage = resolveStorage(sts, this.activeStorage);
      this.storageOptionsReady = true;
    } catch {
      if (!this.pageActive || generation !== this.metadataGeneration) { return; }
      this.fileReadErrorKey = '无法加载存储选项，请刷新重试';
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
    this.fileReadErrorKey = '';
    this.syncBackInterceptFlag();
    if (tab === 1) {
      await this.loadHistoryPage(true);
      return;
    }
    const repo = MoviePilotRepository.shared();
    try {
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
    } catch {
      if (this.acceptsFileResponse(generation, storage, path, tab)) {
        this.fileReadErrorKey = '暂时无法读取目录列表';
      }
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
    this.fileQuery = '';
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
    this.fileQuery = '';
    this.currentPath = file.path.endsWith('/') || file.path.endsWith('\\') ? file.path : file.path + separator;
    this.syncBackInterceptFlag();
    this.loadData();
  }

  /** 实例名用于文字，未知引用保留原样。 */
  private storageTitle(reference: string): string {
    if (!this.storageOptionsReady && reference === 'local') { return this.t('本地存储'); }
    return findStorage(this.storages, reference)?.name || reference;
  }

  /** 根据当前窗口的实例语言读取共享文案。 */
  private t(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  /** 对于部分失败的批量操作，保留服务端原始错误。 */
  private withFileDetail(summary: string, detail: string): string {
    return detail.length > 0 ? this.t('%@：%@', summary, detail) : summary;
  }

  /** 品牌始终由提供方类型决定，不能把账号 ID 当作图标类型。 */
  private storageProvider(reference: string): string {
    return findStorage(this.storages, reference)?.type || reference;
  }

  /** 切换服务端查询立刻撤销旧页。键入时等待一次短暂防抖。 */
  private changeHistoryQuery(wait: boolean): void {
    if (this.historySearchTimer >= 0) { clearTimeout(this.historySearchTimer); this.historySearchTimer = -1; }
    this.historyReadSequence++;
    this.history = [];
    this.historyTotal = 0;
    this.historyHasMore = false;
    this.historyReadError = false;
    this.historyNextError = false;
    this.loading = true;
    if (wait) {
      this.historySearchTimer = setTimeout(() => this.loadHistoryPage(true), 250);
    } else {
      this.loadHistoryPage(true);
    }
  }

  /** 首批失败与更多页失败分别显示，重试保留已取得的同查询记录。 */
  private async loadHistoryPage(reset: boolean): Promise<void> {
    if (!this.pageActive || this.activeTabIdx !== 1 ||
      (!reset && (this.loading || this.historyLoadingMore || !this.historyHasMore))) { return; }
    if (reset) {
      if (this.historySearchTimer >= 0) { clearTimeout(this.historySearchTimer); this.historySearchTimer = -1; }
      this.historyReadSequence++;
      this.historyReadError = false;
      this.loading = true;
    }
    this.historyLoadingMore = !reset;
    this.historyNextError = false;
    const sequence = this.historyReadSequence;
    const page = reset ? 1 : this.historyNextPage;
    const query = this.historyQuery.trim();
    const filter = this.historyFilterIdx;
    const repo = MoviePilotRepository.shared();
    const auth = repo.settingsSessionGeneration();
    const current = (): boolean => this.pageActive && this.activeTabIdx === 1 && sequence === this.historyReadSequence &&
      this.historyQuery.trim() === query && this.historyFilterIdx === filter && auth === repo.settingsSessionGeneration();
    try {
      const result = await repo.fetchTransferHistoryPage(page, 30, query, filter === 0 ? undefined : filter === 1);
      if (!current()) { return; }
      const rows: MpTransferHistoryItem[] = reset ? [] : this.history.slice();
      const existing = new Set(rows.map((row: MpTransferHistoryItem) => row.id));
      result.list.forEach((row: MpTransferHistoryItem) => {
        if (!existing.has(row.id)) { existing.add(row.id); rows.push(row); }
      });
      this.history = rows;
      this.historyNextPage = page + 1;
      this.historyTotal = result.total;
      this.historyHasMore = result.list.length > 0 && page * 30 < result.total;
    } catch {
      if (current() && reset) { this.historyReadError = true; }
      if (current() && !reset) { this.historyNextError = true; }
    } finally {
      if (current()) {
        this.loading = false;
        this.historyLoadingMore = false;
      }
    }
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

  /** 识别只支持音视频单文件，文件夹不提供识别入口。 */
  private canRecognizeFile(f: MpStorageFile): boolean {
    const category = this.fileCategory(f);
    return category === 'video' || category === 'audio';
  }

  /** 刮削支持文件夹（后端递归）与音视频单文件。 */
  private canScrapeFile(f: MpStorageFile): boolean {
    const category = this.fileCategory(f);
    return category === 'dir' || category === 'video' || category === 'audio';
  }

  private canTransferFile(f: MpStorageFile): boolean {
    return this.fileCategory(f) !== 'other';
  }

  /** 批量智能重命名只对纯音视频文件开放。 */
  private canBatchRenameFiles(list: MpStorageFile[]): boolean {
    if (list.length === 0) { return false; }
    for (let i = 0; i < list.length; i++) {
      if (list[i].type === 'dir' || !this.canRecognizeFile(list[i])) { return false; }
    }
    return true;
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
  private supportedTargets(list: MpStorageFile[], forScrape: boolean): MpStorageFile[] {
    const out: MpStorageFile[] = [];
    let ignored = 0;
    for (let i = 0; i < list.length; i++) {
      const supported = forScrape ? this.canScrapeFile(list[i]) : this.canTransferFile(list[i]);
      if (supported) {
        out.push(list[i]);
      } else {
        ignored += 1;
      }
    }
    if (ignored > 0) { this.notice = this.t('已忽略 %d 个不支持的项目。', ignored); }
    return out;
  }

  /** 识别入口：只对音视频单文件按路径识别，文件夹不再提供识别。 */
  private async recognizeFile(f: MpStorageFile): Promise<void> {
    if (this.recognizeBusy || f.type === 'dir') { return; }
    this.recognizeBusy = true;
    this.hasRecognizeResult = false;
    this.recognizeFileName = f.name;
    this.recognizeOverviewExpanded = false;
    this.showRecognizeSheet = true;
    try {
      const result = await MoviePilotRepository.shared().recognizeStoragePath(f.path);
      if (!result) {
        this.notice = this.t('未识别到媒体信息，请检查文件命名或稍后重试');
      } else {
        this.recognizeResult = result;
        this.hasRecognizeResult = true;
      }
    } catch {
      this.notice = this.t('识别失败');
    } finally {
      this.recognizeBusy = false;
    }
  }

  /** 优先读取识别到的媒体类型，缺省时回退到分类。 */
  private recognizeRawType(): string {
    return this.recognizeResult.type.trim().length > 0
      ? this.recognizeResult.type : this.recognizeResult.category;
  }

  /** 识别结果同时显示媒体库分类和类型，重复标签只显示一次。 */
  private recognizeCategoryLabel(): string {
    const raw = this.recognizeRawType().trim();
    const typeKey = recognizeMediaTypeKey(raw);
    const typeLabel = typeKey.length > 0 ? this.t(typeKey) : raw;
    const rawCategory = this.recognizeResult.category.trim();
    const categoryKey = recognizeMediaTypeKey(rawCategory);
    const category = categoryKey.length > 0 ? this.t(categoryKey) : rawCategory;
    if (category.length > 0 && typeLabel.length > 0 && category !== typeLabel) {
      return `${category} · ${typeLabel}`;
    }
    return category.length > 0 ? category : typeLabel;
  }

  /** 电影不展示季集；其余类型仅在命中具体集号时展示当前集。 */
  private recognizeShowsEpisode(): boolean {
    if (this.recognizeResult.itemEpisode.length === 0) { return false; }
    return recognizeMediaTypeKey(this.recognizeRawType()) !== '电影';
  }

  /** 视频/音频编码合并展示。 */
  private recognizeEncodeText(): string {
    const parts: string[] = [];
    if (this.recognizeResult.videoEncode.length > 0) { parts.push(this.recognizeResult.videoEncode); }
    if (this.recognizeResult.audioEncode.length > 0) { parts.push(this.recognizeResult.audioEncode); }
    return parts.join(' / ');
  }

  /** 数据源与平台合并展示。 */
  private recognizeSourceText(): string {
    const parts: string[] = [];
    if (this.recognizeResult.mediaSource.length > 0) { parts.push(this.recognizeResult.mediaSource); }
    if (this.recognizeResult.webSource.length > 0) { parts.push(this.recognizeResult.webSource); }
    return parts.join(' · ');
  }

  /** 提交成功后统一用对话框告知，不在 App 内等待服务端任务完成。 */
  private showSubmitNotice(message: string): void {
    const submitted = message === '已提交服务器';
    AlertDialog.show({
      title: this.t(submitted ? '已提交服务器' : '提交结果'),
      message: submitted ? this.t('任务已提交到服务器，完成后由 MoviePilot 通知。') : message,
      confirm: {
        value: this.t('知道了'),
        action: () => {}
      }
    });
  }

  private renameFilePath(): string {
    return this.renameFile ? this.renameFile.path : '';
  }

  private renameFileType(): string {
    return this.renameFile ? this.renameFile.type : 'file';
  }

  /** 刮削提交给服务器后立即返回；文件夹由后端递归处理，不再做子目录识别分组。 */
  private async scrapeFiles(list: MpStorageFile[]): Promise<void> {
    const supported = this.supportedTargets(list, true);
    if (supported.length === 0) { return; }
    let failed = 0;
    let firstError = '';
    try {
      for (let i = 0; i < supported.length; i++) {
        const result = await MoviePilotRepository.shared().scrapeStorageItem(supported[i], this.activeStorage);
        if (!result.ok) {
          failed += 1;
          if (firstError.length === 0) { firstError = result.message; }
        }
      }
      this.exitSelectionMode();
      this.showSubmitNotice(failed === 0
        ? '已提交服务器'
        : this.withFileDetail(this.t('已提交 %d 项，失败 %d 项', supported.length - failed, failed), firstError));
    } catch {
      this.notice = this.t('刮削失败');
    }
  }

  /** 保存本次选择的删除对象，再打开确认窗口。 */
  private beginDelete(list: MpStorageFile[]): void {
    if (list.length === 0) { return; }
    this.deleteFiles = list;
    this.showDeleteConfirm = true;
  }

  /** 确认后逐项删除并刷新目录，保留首条失败详情。 */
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
        ? this.t('已删除 %d 项。', targets.length)
        : this.withFileDetail(this.t('已删除 %d 项，失败 %d 项', targets.length - failed, failed), firstError);
      this.deleteFiles = [];
      this.exitSelectionMode();
      await this.loadData();
    } catch {
      this.notice = this.t('删除失败');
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
    this.renameRecommending = false;
    this.renameStatus = '';
    this.renameStatusError = false;
    this.showRenameSheet = true;
  }

  /** 单个重命名：调用服务端推荐名称并回填输入框。 */
  private async recommendRenameName(): Promise<void> {
    const target = this.renameFile;
    if (!target || this.renameBusy || this.renameRecommending) { return; }
    this.renameRecommending = true;
    this.renameStatus = '';
    this.renameStatusError = false;
    try {
      const res = await MoviePilotRepository.shared()
        .recommendStorageName(target.path, target.type === 'dir');
      if (res.ok && res.name.length > 0) {
        this.renameName = res.name;
        this.renameStatus = res.message;
      } else {
        this.renameStatus = res.message;
        this.renameStatusError = true;
      }
    } catch {
      this.renameStatus = this.t('智能识别失败');
      this.renameStatusError = true;
    } finally {
      this.renameRecommending = false;
    }
  }

  /** 提交当前改名草稿，只有成功时才关闭弹窗并刷新。 */
  private async submitRename(): Promise<void> {
    const target = this.renameFile;
    if (!target || this.renameBusy) { return; }
    const clean = this.renameName.trim();
    if (clean.length === 0) {
      this.renameFeedback = this.t('新名称不能为空');
      return;
    }
    this.renameBusy = true;
    this.renameFeedback = '';
    const recursiveRename = this.renameRecursive && target.type === 'dir';
    if (recursiveRename) {
      this.renamePercent = 0;
      this.renameProgressText = this.t('正在准备批量重命名…');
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
        this.notice = this.t('已重命名为「%@」。', clean);
        await this.loadData();
      } else {
        this.renameFeedback = result.message;
      }
    } catch {
      this.renameFeedback = this.t('重命名失败');
    } finally {
      if (cancelProgress) { cancelProgress(); }
      this.renameBusy = false;
      this.renamePercent = 0;
      this.renameProgressText = '';
    }
  }

  /** 打开批量智能重命名：每行以原文件名预填，识别前状态为空闲。 */
  private openBatchRename(files: MpStorageFile[]): void {
    if (files.length === 0) { return; }
    const items: HarmonyBatchRenameItem[] = files.map((f: MpStorageFile): HarmonyBatchRenameItem => {
      return { file: f, originalName: f.name, newName: f.name, state: BATCH_RENAME_IDLE };
    });
    this.batchRenameItems = items;
    this.batchRenameBusy = false;
    this.batchRenameError = '';
    this.batchRenameStatus = '';
    this.showBatchRenameSheet = true;
  }

  /** 更新批量重命名单行的名称与状态（整体替换数组以触发刷新）。 */
  private updateBatchRenameItem(index: number, newName: string, state: string): void {
    const next: HarmonyBatchRenameItem[] = [];
    for (let i = 0; i < this.batchRenameItems.length; i++) {
      const cur = this.batchRenameItems[i];
      if (i === index) {
        next.push({ file: cur.file, originalName: cur.originalName, newName: newName, state: state });
      } else {
        next.push(cur);
      }
    }
    this.batchRenameItems = next;
  }

  private setBatchRenameName(index: number, newName: string): void {
    if (index < 0 || index >= this.batchRenameItems.length) { return; }
    const cur = this.batchRenameItems[index];
    this.updateBatchRenameItem(index, newName, cur.state);
  }

  private failedBatchRenameIndices(): number[] {
    const out: number[] = [];
    for (let i = 0; i < this.batchRenameItems.length; i++) {
      if (this.batchRenameItems[i].state === BATCH_RENAME_FAILURE) { out.push(i); }
    }
    return out;
  }

  /** 可提交行：非识别中、非失败且新名称不为空。 */
  private batchRenameSubmittableCount(): number {
    let count = 0;
    for (let i = 0; i < this.batchRenameItems.length; i++) {
      const item = this.batchRenameItems[i];
      if (item.state !== BATCH_RENAME_RECOGNIZING && item.state !== BATCH_RENAME_FAILURE
        && item.newName.trim().length > 0) {
        count += 1;
      }
    }
    return count;
  }

  /** 逐项智能识别推荐命名；成功项不会被重复识别。 */
  private async recognizeBatchRows(indices: number[]): Promise<void> {
    if (this.batchRenameBusy || indices.length === 0) { return; }
    this.batchRenameBusy = true;
    this.batchRenameError = '';
    this.batchRenameStatus = '';
    try {
      for (let k = 0; k < indices.length; k++) {
        const index = indices[k];
        if (index < 0 || index >= this.batchRenameItems.length) { continue; }
        const cur = this.batchRenameItems[index];
        this.updateBatchRenameItem(index, cur.newName, BATCH_RENAME_RECOGNIZING);
        const res = await MoviePilotRepository.shared().recommendStorageName(cur.file.path, false);
        if (res.ok && res.name.length > 0) {
          this.updateBatchRenameItem(index, res.name, BATCH_RENAME_SUCCESS);
        } else {
          this.updateBatchRenameItem(index, cur.newName, BATCH_RENAME_FAILURE);
          if (this.batchRenameStatus.length === 0) { this.batchRenameStatus = res.message; }
        }
      }
    } catch {
      this.batchRenameError = this.t('智能识别失败');
    } finally {
      this.batchRenameBusy = false;
    }
  }

  /** 确认时只提交非失败、非识别中的行，并汇总成功/失败数量。 */
  private async submitBatchRename(): Promise<void> {
    if (this.batchRenameBusy) { return; }
    const pending: HarmonyBatchRenameItem[] = this.batchRenameItems.filter((item: HarmonyBatchRenameItem) => {
      return item.state !== BATCH_RENAME_RECOGNIZING && item.state !== BATCH_RENAME_FAILURE
        && item.newName.trim().length > 0;
    });
    if (pending.length === 0) { return; }
    this.batchRenameBusy = true;
    this.batchRenameError = '';
    let failed = 0;
    let firstError = '';
    try {
      for (let i = 0; i < pending.length; i++) {
        const result = await MoviePilotRepository.shared().renameStorageItem(
          pending[i].file, pending[i].newName.trim(), false, this.activeStorage);
        if (!result.ok) {
          failed += 1;
          if (firstError.length === 0) { firstError = result.message; }
        }
      }
      const success = pending.length - failed;
      if (success > 0) {
        const summary = failed === 0
          ? this.t('已重命名 %d 项。', success)
          : this.withFileDetail(this.t('已重命名 %d 项，失败 %d 项', success, failed), firstError);
        this.showBatchRenameSheet = false;
        this.batchRenameItems = [];
        this.exitSelectionMode();
        this.notice = summary;
        await this.loadData();
      } else {
        this.batchRenameError = firstError.length > 0 ? firstError : this.t('重命名失败');
      }
    } catch {
      this.batchRenameError = this.t('重命名失败');
    } finally {
      this.batchRenameBusy = false;
    }
  }

  private openNewFolderSheet(): void {
    this.newFolderName = '';
    this.showNewFolderSheet = true;
  }

  /** 在当前目录创建子文件夹，成功后读取最新列表。 */
  private async submitNewFolder(): Promise<void> {
    if (this.actionBusy) { return; }
    const clean = this.newFolderName.trim();
    if (clean.length === 0) { this.notice = this.t('文件夹名称不能为空'); return; }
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
      this.notice = result.ok ? this.t('已创建文件夹「%@」。', clean) : result.message;
      if (result.ok) {
        this.showNewFolderSheet = false;
        this.newFolderName = '';
        await this.loadData();
      }
    } catch {
      this.notice = this.t('创建文件夹失败');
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
          this.t('视频') + '|.mp4,.mkv,.avi,.mov,.ts,.m2ts,.webm,.flv',
          this.t('音频') + '|.mp3,.flac,.m4a,.wav,.aac,.ogg,.opus,.ape'
        ]
      };
      const uris = await docPicker.select(options);
      if (uris.length === 0) { return; }
      const uri = uris[0];
      const rawName = uri.substring(uri.lastIndexOf('/') + 1);
      const name = decodeURIComponent(rawName) || `local_${Date.now()}`;
      const kind = RustCoreBridge.detectPlayableMediaKind(name);
      if (kind.length === 0) {
        this.notice = this.t('所选文件不是支持的音视频格式');
        return;
      }
      const hostCtx = this.getUIContext().getHostContext();
      const cacheDir = hostCtx ? hostCtx.cacheDir : '';
      const src = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      if (cacheDir.length === 0) {
        fileIo.closeSync(src);
        this.notice = this.t('无法获取应用缓存目录');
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
        subtitle: this.t('本机媒体'),
        isAudio: kind === 'audio',
        isSessionBound: false
      });
    } catch {
      this.notice = this.t('未选择本地媒体或无读取权限');
    }
  }

  /** 通过固定排序 ID 在地址栏显示当选的简短标签。 */
  private currentFileSortShortLabel(): string {
    for (let i = 0; i < FILE_SORT_OPTIONS.length; i++) {
      if (FILE_SORT_OPTIONS[i].id === this.fileSortId) {
        return this.t(FILE_SORT_OPTIONS[i].shortLabel);
      }
    }
    return this.t('名称 ↑');
  }

  /** 普通输入匹配名称子串，通配符匹配整名，只回退到最近一个星号。 */
  private matchesDirectoryName(name: string, query: string): boolean {
    if (query.length === 0) { return true; }
    const text = name.toLowerCase();
    if (!query.includes('*') && !query.includes('?')) { return text.includes(query); }
    let i = 0;
    let j = 0;
    let star = -1;
    let restart = 0;
    while (i < text.length) {
      if (query.charAt(j) === '*') {
        star = j++;
        restart = i;
      } else if (query.charAt(j) === '?' || query.charAt(j) === text.charAt(i)) {
        i++;
        j++;
      } else if (star >= 0) {
        i = ++restart;
        j = star + 1;
      } else {
        return false;
      }
    }
    while (query.charAt(j) === '*') { j++; }
    return j === query.length;
  }

  /** 在完整目录内叠加名称和条目类型条件，排序不改写原目录。 */
  private sortedFiles(): MpStorageFile[] {
    const query = this.fileQuery.toLowerCase();
    const filtered = this.files.filter((f: MpStorageFile) => {
      if (!this.matchesDirectoryName(f.name, query)) { return false; }
      if (this.fileFilterId === 'dirs') { return f.type === 'dir'; }
      if (this.fileFilterId === 'files') { return f.type !== 'dir'; }
      if (this.fileFilterId === 'video') {
        return f.type !== 'dir' && RustCoreBridge.detectPlayableMediaKind(f.name) === 'video';
      }
      if (this.fileFilterId === 'audio') {
        return f.type !== 'dir' && RustCoreBridge.detectPlayableMediaKind(f.name) === 'audio';
      }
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

  /** 根据条目类型展示扩展名、大小与修改时间。 */
  private formatFileMeta(f: MpStorageFile): string {
    if (f.type === 'dir') { return this.t('目录'); }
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

  /** 显示当前排序和类型筛选，不改变选项的稳定 ID。 */
  @Builder
  fileSortMenuBuilder() {
    Menu() {
      MenuItemGroup({ header: this.t('排列顺序') }) {
        ForEach(FILE_SORT_OPTIONS, (opt: FileSortOption) => {
          MenuItem({
            content: this.fileSortId === opt.id ? ('✓ ' + this.t(opt.label)) : this.t(opt.label)
          })
            .onClick(() => {
              this.fileSortId = opt.id;
            })
        }, (opt: FileSortOption) => opt.id)
      }
      MenuItemGroup({ header: this.t('筛选') }) {
        MenuItem({ content: (this.fileFilterId === 'all' ? '✓ ' : '') + this.t('全部项目') })
          .onClick(() => { this.fileFilterId = 'all'; })
        MenuItem({ content: (this.fileFilterId === 'dirs' ? '✓ ' : '') + this.t('仅文件夹') })
          .onClick(() => { this.fileFilterId = 'dirs'; })
        MenuItem({ content: (this.fileFilterId === 'files' ? '✓ ' : '') + this.t('仅文件') })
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

  /** 展示已配置存储与设备本机媒体入口。 */
  @Builder
  storageMenuBuilder() {
    Menu() {
      MenuItem({
        content: this.activeStorage === storageReference(this.primaryStorageOption())
          ? ('✓ ' + this.storageTitle(storageReference(this.primaryStorageOption())))
          : this.storageTitle(storageReference(this.primaryStorageOption()))
      })
        .onClick(() => { this.selectStorageFromMenu(this.primaryStorageOption()); })
      MenuItem({ content: this.t('本机媒体') })
        .onClick(() => { this.openLocalMediaPicker().catch(() => {}); })
      MenuItem({ content: this.t('设备 SMB') })
        .onClick(() => { this.onOpenDeviceSmb(); })
      MenuItem({ content: this.t('蓝光光盘') })
        .onClick(() => { this.onOpenBluRay(); })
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
        MenuItem({ content: this.t('刮削 (%d)', this.selectedFiles().length) })
          .onClick(() => { this.scrapeFiles(this.selectedFiles()).catch(() => {}); })
        MenuItem({ content: this.t('整理 (%d)', this.selectedFiles().length) })
          .onClick(() => { this.openBatchManualTransfer(this.selectedFiles()).catch(() => {}); })
        if (this.canBatchRenameFiles(this.selectedFiles())) {
          MenuItem({ content: this.t('智能重命名 (%d)', this.selectedFiles().length) })
            .onClick(() => { this.openBatchRename(this.selectedFiles()); })
        }
        MenuItem({ content: this.t('删除 (%d)', this.selectedFiles().length) })
          .onClick(() => { this.beginDelete(this.selectedFiles()); })
      } else {
        if (this.canRecognizeFile(this.actionTargetFor(f))) {
          MenuItem({ content: this.t('识别') })
            .onClick(() => { this.recognizeFile(this.actionTargetFor(f)).catch(() => {}); })
        }
        if (this.canScrapeFile(this.actionTargetFor(f))) {
          MenuItem({ content: this.t('刮削') })
            .onClick(() => { this.scrapeFiles([this.actionTargetFor(f)]).catch(() => {}); })
        }
        MenuItem({ content: this.t('重命名') })
          .onClick(() => { this.openRenameSheet(this.actionTargetFor(f)); })
        if (this.canTransferFile(this.actionTargetFor(f))) {
          MenuItem({ content: this.t('整理') })
            .onClick(() => {
              const target = this.actionTargetFor(f);
              this.openManualTransfer(target, null, this.activeStorage, target.name, target.path).catch(() => {});
            })
        }
        MenuItem({ content: this.t('删除') })
          .onClick(() => { this.beginDelete([this.actionTargetFor(f)]); })
      }
    }
  }

  @Builder
  renameSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.t('重命名'),
        cancelText: this.t('关闭'),
        onCancel: () => {
          if (!this.renameBusy) { this.showRenameSheet = false; }
        }
      })
      if (this.renameFile !== null) {
        Scroll() {
          Column({ space: 12 }) {
            Text(this.renameFilePath())
              .fontSize(12).fontColor(mpSecondaryText(this.isDark))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
              Column() {
                HarmonyFormInputRow({
                  label: this.renameFileType() === 'dir' ? this.t('新目录名') : this.t('新文件名'),
                  value: this.renameName,
                  placeholder: this.t('输入新名称'),
                  enabledInput: !this.renameBusy,
                  onChange: (v: string) => {
                    this.renameName = v;
                    this.renameFeedback = '';
                  }
                })
                if (this.renameFileType() === 'dir') {
                  HarmonyFormDivider()
                  HarmonyFormToggleRow({
                    label: this.t('递归智能重命名目录内媒体'),
                    subtitle: this.t('按当前命名规则同步识别并重命名目录内音视频与字幕文件'),
                    checked: this.renameRecursive,
                    onChange: (on: boolean) => { this.renameRecursive = on; }
                  })
                }
              }.width('100%')
            }
            Button(this.renameRecommending ? this.t('正在智能识别命名…') : this.t('智能识别推荐名称'))
              .width('100%').height(42).borderRadius(14)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .fontColor(this.accentHex).fontSize(14).fontWeight(FontWeight.Medium)
              .enabled(!this.renameBusy && !this.renameRecommending)
              .onClick(() => { this.recommendRenameName().catch(() => {}); })
            if (this.renameStatus.length > 0) {
              Text(this.renameStatus)
                .fontSize(12)
                .fontColor(this.renameStatusError ? '#E84855' : '#34C759')
                .width('100%')
            }
            if (this.renameBusy && this.renameRecursive && this.renameFileType() === 'dir') {
              Column({ space: 4 }) {
                Progress({ value: this.renamePercent, total: 100, type: ProgressType.Linear })
                  .width('100%')
                Text(this.renameProgressText.length > 0 ? this.renameProgressText : this.t('正在准备批量重命名…'))
                  .fontSize(11).fontColor(mpSecondaryText(this.isDark)).maxLines(2).width('100%')
              }.width('100%')
            }
            if (this.renameFeedback.length > 0) {
              Text(this.renameFeedback).fontSize(12).fontColor('#E84855').width('100%')
            }
            Row({ space: 10 }) {
              Button(this.t('取消')).layoutWeight(1).height(44).borderRadius(22)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .fontColor(mpPrimaryText(this.isDark))
                .onClick(() => { if (!this.renameBusy) { this.showRenameSheet = false; } })
              Button(this.renameBusy ? this.t('提交中…') : this.t('确认')).layoutWeight(1).height(44).borderRadius(22)
                .backgroundColor(this.accentHex).fontColor(Color.White).fontWeight(FontWeight.Bold)
                .enabled(!this.renameBusy && this.renameName.trim().length > 0)
                .onClick(() => { this.submitRename().catch(() => {}); })
            }.width('100%')
          }.width('100%').padding({ bottom: 16 })
        }
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')
      }
    }.padding({ left: 16, right: 16, top: 12, bottom: 16 }).width('100%').height('100%')
  }

  @Builder
  newFolderSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.t('添加文件夹'),
        cancelText: this.t('取消'),
        onCancel: () => { this.showNewFolderSheet = false; }
      })
      Scroll() {
        Column({ space: 12 }) {
          Text(this.t('将在 %@ 下创建新目录。', this.currentPath))
            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            HarmonyFormInputRow({
              label: this.t('文件夹名称'),
              value: this.newFolderName,
              placeholder: this.t('输入目录名'),
              enabledInput: !this.actionBusy,
              onChange: (v: string) => { this.newFolderName = v; }
            })
          }
          Row({ space: 10 }) {
            Button(this.t('取消')).layoutWeight(1).height(44).borderRadius(22)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .fontColor(mpPrimaryText(this.isDark))
              .enabled(!this.actionBusy)
              .onClick(() => { this.showNewFolderSheet = false; })
            Button(this.actionBusy ? this.t('创建中…') : this.t('创建')).layoutWeight(1).height(44).borderRadius(22)
              .backgroundColor(this.accentHex).fontColor(Color.White).fontWeight(FontWeight.Bold)
              .enabled(!this.actionBusy && this.newFolderName.trim().length > 0)
              .onClick(() => { this.submitNewFolder().catch(() => {}); })
          }.width('100%')
        }.width('100%').padding({ bottom: 16 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }.padding({ left: 16, right: 16, top: 12, bottom: 16 }).width('100%').height('100%')
  }

  /** 识别资料仅翻译字段名，结果文字由业务接口提供。 */
  @Builder
  recognizeInfoRow(label: string, value: string) {
    Row({ space: 8 }) {
      Text(this.t(label))
        .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width(88)
      Text(value)
        .fontSize(13).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
        .layoutWeight(1)
    }.width('100%').alignItems(VerticalAlign.Top)
  }

  @Builder
  recognizeSheetBuilder() {
    Column({ space: 10 }) {
      HarmonySheetHeader({
        title: this.t('识别媒体信息'),
        cancelText: this.t('关闭'),
        onCancel: () => { this.showRecognizeSheet = false; }
      })
      if (this.recognizeBusy) {
        Row({ space: 10 }) {
          LoadingProgress().width(20).height(20).color(this.accentHex)
          Text(this.t('正在识别「%@」…', this.recognizeFileName))
            .fontSize(13).fontColor(mpPrimaryText(this.isDark))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }.width('100%')
      } else if (this.hasRecognizeResult) {
        Scroll() {
          Column({ space: 10 }) {
            if (this.recognizeFileName.length > 0) {
              Text(this.recognizeFileName)
                .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }
            this.recognizeInfoRow('名称', this.recognizeResult.title)
            if (this.recognizeResult.originalTitle.length > 0
              && this.recognizeResult.originalTitle !== this.recognizeResult.title) {
              this.recognizeInfoRow('原名', this.recognizeResult.originalTitle)
            }
            if (this.recognizeCategoryLabel().length > 0) {
              this.recognizeInfoRow('类别', this.recognizeCategoryLabel())
            }
            if (this.recognizeResult.year.length > 0) {
              this.recognizeInfoRow('年份', this.recognizeResult.year)
            }
            if (this.recognizeShowsEpisode()) {
              this.recognizeInfoRow('当前季集', this.recognizeResult.itemEpisode)
            }
            if (this.recognizeResult.resolution.length > 0) {
              this.recognizeInfoRow('分辨率', this.recognizeResult.resolution)
            }
            if (this.recognizeResult.resourceTeam.length > 0) {
              this.recognizeInfoRow('制作组/字幕组', this.recognizeResult.resourceTeam)
            }
            if (this.recognizeEncodeText().length > 0) {
              this.recognizeInfoRow('视频/音频编码', this.recognizeEncodeText())
            }
            if (this.recognizeSourceText().length > 0) {
              this.recognizeInfoRow('数据源/平台', this.recognizeSourceText())
            }
            if (this.recognizeResult.overview.length > 0) {
              Row() {
                Text(this.t('简介')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                Blank()
                Text(this.recognizeOverviewExpanded ? this.t('收起') : this.t('展开'))
                  .fontSize(12).fontColor(this.accentHex)
                  .padding({ left: 6, right: 2, top: 2, bottom: 2 })
                  .onClick(() => {
                    this.recognizeOverviewExpanded = !this.recognizeOverviewExpanded;
                  })
              }.width('100%')
              if (this.recognizeOverviewExpanded) {
                Scroll() {
                  Text(this.recognizeResult.overview)
                    .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                }
                .align(Alignment.TopStart)
                .width('100%')
                .height(160)
                .padding(8)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .borderRadius(8)
                .scrollBar(BarState.Auto)
              } else {
                Text(this.recognizeResult.overview)
                  .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                  .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              }
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
        .align(Alignment.Top)
        .width('100%')
        .constraintSize({ maxHeight: this.windowHeightVp * 0.62 })
        .scrollBar(BarState.Auto)
      } else {
        Text(this.t('未识别到媒体信息，请检查文件命名或稍后重试'))
          .fontSize(13).fontColor('#E84855').width('100%')
      }
    }.padding({ left: 16, right: 16, top: 12, bottom: 16 })
  }

  @Builder
  batchRenameSheetBuilder() {
    Scroll() {
      Column({ space: 10 }) {
        HarmonySheetHeader({
          title: this.t('批量智能重命名'),
          cancelText: this.t('关闭'),
          onCancel: () => {
            if (!this.batchRenameBusy) { this.showBatchRenameSheet = false; }
          }
        })
        Text(this.t('已选 %d 个文件', this.batchRenameItems.length))
          .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
        ForEach(this.batchRenameItems, (item: HarmonyBatchRenameItem, index: number) => {
          Row({ space: 10 }) {
            Stack() {
              if (item.state === BATCH_RENAME_RECOGNIZING) {
                LoadingProgress().width(22).height(22).color(this.accentHex)
              } else if (item.state === BATCH_RENAME_SUCCESS) {
                SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                  .fontSize(22).fontColor(['#34C759'])
              } else if (item.state === BATCH_RENAME_FAILURE) {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(22).fontColor(['#E84855'])
                  .onClick(() => {
                    if (!this.batchRenameBusy) {
                      this.recognizeBatchRows([index]).catch(() => {});
                    }
                  })
              } else {
                Circle()
                  .width(20).height(20)
                  .fill(Color.Transparent)
                  .stroke(mpSecondaryText(this.isDark))
                  .strokeWidth(1.5)
              }
            }.width(30).height(30)
            Column({ space: 4 }) {
              Text(item.originalName)
                .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              CinematicPanel({ panelPadding: 0, cornerRadius: 14 }) {
                HarmonyFormInputRow({
                  label: this.t('新文件名'),
                  value: item.newName,
                  placeholder: this.t('输入新文件名'),
                  enabledInput: !this.batchRenameBusy && item.state !== BATCH_RENAME_RECOGNIZING,
                  onChange: (v: string) => {
                    this.setBatchRenameName(index, v);
                    this.batchRenameError = '';
                  }
                })
              }
              if (item.state === BATCH_RENAME_FAILURE) {
                Text(this.t('未识别到媒体信息 · 点击左侧叉重新识别'))
                  .fontSize(11).fontColor('#E84855').width('100%')
              }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          }.width('100%').alignItems(VerticalAlign.Top)
        }, (item: HarmonyBatchRenameItem, index: number) => `${item.file.storage}|${item.file.path}|${index}`)

        Button(this.batchRenameBusy ? this.t('正在智能识别…')
          : (this.failedBatchRenameIndices().length > 0
            ? this.t('重新智能识别（仅失败 %d 项）', this.failedBatchRenameIndices().length)
            : this.t('智能识别推荐命名')))
          .width('100%').height(42).borderRadius(12)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .fontColor(this.accentHex).fontSize(14)
          .enabled(!this.batchRenameBusy && this.batchRenameItems.length > 0)
          .onClick(() => {
            const failed = this.failedBatchRenameIndices();
            const indices: number[] = [];
            if (failed.length > 0) {
              for (let i = 0; i < failed.length; i++) { indices.push(failed[i]); }
            } else {
              for (let i = 0; i < this.batchRenameItems.length; i++) {
                if (this.batchRenameItems[i].state === BATCH_RENAME_IDLE) { indices.push(i); }
              }
            }
            this.recognizeBatchRows(indices).catch(() => {});
          })
        Text(this.t('点击失败项左侧的叉号可单独重试。'))
          .fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')
        if (this.batchRenameStatus.length > 0) {
          Text(this.batchRenameStatus)
            .fontSize(11).fontColor(mpSecondaryText(this.isDark)).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
        if (this.batchRenameError.length > 0) {
          Text(this.batchRenameError).fontSize(12).fontColor('#E84855').width('100%')
        }
        Row({ space: 10 }) {
          Button(this.t('取消')).layoutWeight(1)
            .enabled(!this.batchRenameBusy)
            .onClick(() => { this.showBatchRenameSheet = false; })
          Button(this.batchRenameBusy ? this.t('提交中…') : this.t('确认重命名 (%d)', this.batchRenameSubmittableCount()))
            .layoutWeight(1)
            .backgroundColor(this.accentHex)
            .fontColor(Color.White)
            .enabled(!this.batchRenameBusy && this.batchRenameSubmittableCount() > 0)
            .onClick(() => { this.submitBatchRename().catch(() => {}); })
        }.width('100%')
      }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 16 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Auto)
    .align(Alignment.Top)
  }

  @Builder
  deleteConfirmSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.t('删除项目'),
        cancelText: this.t('取消'),
        onCancel: () => { this.showDeleteConfirm = false; }
      })
      Text(this.t('确认删除选中的 %d 个项目吗？此操作无法撤销。', this.deleteFiles.length))
        .fontSize(13).fontColor(mpPrimaryText(this.isDark)).width('100%')
      Row({ space: 10 }) {
        Button(this.t('取消')).layoutWeight(1)
          .onClick(() => { this.showDeleteConfirm = false; })
        Button(this.t('确认删除 %d 项', this.deleteFiles.length)).layoutWeight(1)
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
        Text(this.actionProgressText.length > 0 ? this.actionProgressText : this.t('正在处理…'))
          .fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1).maxLines(3)
      }.width('100%')
      Text(this.t('请保持页面打开，完成后会自动关闭'))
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
    const identityAllowed = MoviePilotRepository.allowsMediaType(this.mtMediaType) && MoviePilotRepository.allowsMediaSource(this.mtMediaSource);
    if (identityAllowed && this.mtMediaSource.length > 0) { map['media_source'] = this.mtMediaSource; }
    if (identityAllowed && this.mtMediaId.trim().length > 0) { map['media_id'] = this.mtMediaId.trim(); }
    if (identityAllowed && this.mtMediaType.length > 0) { map['type_name'] = this.mtMediaType; }
    if (this.musicEnabled && this.mtMediaType === '音乐' && this.mtMusicType.length > 0) { map['music_type'] = this.mtMusicType; }
    if (this.musicEnabled && this.mtMediaType === '音乐' && this.mtMusicType === 'album') { map['music_track_match'] = this.mtMusicMatch; }
    const sn = Number(this.mtSeason);
    if (this.mtSeason.trim().length > 0 && Number.isFinite(sn)) { map['season'] = Math.round(sn); }
    if (this.mtTransferType.length > 0 && (['link', 'softlink', 'reflink'].indexOf(this.mtTransferType) < 0
      || storageAllowsLinks(this.storages, this.mtSrcStorage, this.mtTargetStorage))) { map['transfer_type'] = this.mtTransferType; }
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
      this.t('已选 %d 项', supported.length), this.t('批量手动整理（%d 项）', supported.length)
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
      }
      if (res[1]) {
        this.mtMatchedHistoryCount = res[1].historyCount;
        if (res[1].reorganize) { this.mtReorganize = true; }
      }
    } catch {
      if (this.ownsTransfer(generation) && !this.mtOptionsReady) {
        this.mtFeedback = this.t('存储选项加载失败，请关闭后重试。');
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
    return TRANSFER_MODES.filter((mode: string[]) => !this.isLite || !mode[0].startsWith('rclone_'))
      .filter((mode: string[]) => ['link', 'softlink', 'reflink'].indexOf(mode[0]) < 0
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
        this.mtFeedback = response.message;
        if (this.mtFeedback.length === 0 && (!response.success || response.previewItems.length === 0)) {
          this.mtFeedback = this.t(response.success ? '未生成可预览的整理项。' : '预览失败');
        }
        this.mtFeedbackErr = !response.success;
      } else if (response.success) {
        this.closeManualTransfer();
        this.showSubmitNotice(response.message || this.t('已提交服务器'));
        if (this.activeTabIdx === 1) { await this.loadData(); }
      } else {
        this.mtFeedback = response.message || this.t('整理请求失败，请重试');
        this.mtFeedbackErr = true;
      }
    } catch {
      if (this.ownsTransfer(generation)) { this.mtFeedback = this.t('整理请求失败，请重试'); this.mtFeedbackErr = true; }
    } finally {
      if (this.ownsTransfer(generation)) { this.mtPreviewing = false; this.mtSubmitting = false; }
    }
  }

  /** 显示跟随目录设置、强制开启或强制关闭。 */
  private triStateLabel(state: number): string {
    if (state === 1) { return this.t('开启'); }
    if (state === 2) { return this.t('关闭'); }
    return this.t('跟随目录设置');
  }

  /** 使用现有半模态显示四种可选删除范围。 */
  @Builder
  deleteHistorySheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.t('删除整理记录'),
        cancelText: this.t('取消'),
        onCancel: () => { this.showDeleteHistorySheet = false; }
      })
      if (this.deletingHistoryItem) {
        Text(this.t('「%@」· 请选择删除范围：', this.deletingHistoryItem.title))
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
                    Text(this.t(opt.label))
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(opt.danger ? '#E84855' : mpPrimaryText(this.isDark))
                      .width('100%')
                    Text(this.t(opt.desc))
                      .fontSize(12)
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
              this.notice = ok ? this.t('已执行「%@」', this.t(opt.label)) : this.t('删除整理记录失败');
              if (ok) {
                await this.loadData();
              }
            })
          }, (opt: DeleteModeOption) => opt.label)
        }
        .width('100%')
        .padding({ bottom: 20 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  /** 历史行只翻译已知整理方式，其他值照服务端原样显示。 */
  private historyTransferModeLabel(code: string): string {
    const value = code.toLowerCase();
    const known = TRANSFER_MODES.find((mode: string[]) => mode[0] === value);
    return known ? this.t(known[1]) : code;
  }

  /** 显示已知整理方式，保留服务端自定义方式。 */
  private transferModeDisplayLabel(code: string): string {
    const found = TRANSFER_MODES.find((m: string[]) => m[0] === code);
    return found ? this.t(found[1]) : (code.length > 0 ? code : this.t('自动'));
  }

  /** 翻译媒体类型标签，提交继续使用选项的协议值。 */
  private mediaTypeDisplayLabel(code: string): string {
    const found = MEDIA_TYPES.find((m: string[]) => m[0] === code);
    return found ? this.t(found[1]) : this.t('自动识别');
  }

  /** 翻译默认数据源及内置品牌名称。 */
  private mediaSourceDisplayLabel(code: string): string {
    const found = MEDIA_SOURCES.find((s: string[]) => s[0] === code);
    return found ? this.t(found[1]) : this.t('默认数据源');
  }

  /** 显示自动判断、专辑和单曲三种音乐实体选择。 */
  private musicTypeDisplayLabel(code: string): string {
    if (code === 'album') { return this.t('专辑'); }
    if (code === 'recording') { return this.t('单曲'); }
    return this.t('自动');
  }

  /** 按实例语言显示专辑曲目对齐方式。 */
  private musicMatchDisplayLabel(code: string): string {
    if (code === 'ignore_duration') { return this.t('忽略时长'); }
    if (code === 'sequential') { return this.t('按路径顺序'); }
    return this.t('严格校验');
  }

  private async refreshTargetMatchHint(): Promise<void> {
    const generation = this.transferGeneration;
    if (!this.ownsTransfer(generation)) { return; }
    try {
      const matchPayload = this.buildManualPayload(false, true);
      const hint = await MoviePilotRepository.shared().matchManualTransferTargetPath(matchPayload);
      if (!this.ownsTransfer(generation)) { return; }
      if (hint && hint.targetPath.length > 0) {
        this.mtMatchedPathHint = hint.targetPath;
      }
    } catch {
      // ignore background target match failure
    }
  }

  @Builder
  private mtTargetStorageMenuBuilder() {
    Menu() {
      ForEach(this.storages, (st: MpStorageConfig) => {
        MenuItem({ content: `${st.name || st.type}${this.mtTargetStorage === storageReference(st) ? ' ✓' : ''}` })
          .onClick(() => {
            this.setTransferTarget(storageReference(st));
            this.mtTargetPath = '';
            this.refreshTargetMatchHint().catch(() => {});
          })
      }, (st: MpStorageConfig) => `mt_menu_st_${storageReference(st)}`)
    }
  }

  @Builder
  private mtTargetDirMenuBuilder() {
    Menu() {
      MenuItem({ content: `${this.t('自动按目录规则匹配')}${this.mtTargetPath.length === 0 ? ' ✓' : ''}` })
        .onClick(() => { this.mtTargetPath = ''; })
      ForEach(this.availableTransferDirectories(), (d: MpDirectoryConfig) => {
        MenuItem({ content: `${d.name} (${d.libraryPath})${this.mtTargetPath === d.libraryPath ? ' ✓' : ''}` })
          .onClick(() => {
            this.setTransferTarget(d.libraryStorage || d.storage || 'local');
            this.mtTargetPath = d.libraryPath;
            if (d.transferType.length > 0 && (['link', 'softlink', 'reflink'].indexOf(d.transferType) < 0
              || storageAllowsLinks(this.storages, this.mtSrcStorage, this.mtTargetStorage))) {
              this.mtTransferType = d.transferType;
            }
          })
      }, (d: MpDirectoryConfig) => `mt_menu_dir_${d.name}_${d.libraryPath}`)
    }
  }

  @Builder
  private mtTransferModeMenuBuilder() {
    Menu() {
      ForEach(this.availableTransferModes(), (m: string[]) => {
        MenuItem({ content: `${this.t(m[1])}${this.mtTransferType === m[0] ? ' ✓' : ''}` })
          .onClick(() => { this.mtTransferType = m[0]; })
      }, (m: string[]) => `mt_menu_tm_${m[0]}`)
    }
  }

  @Builder
  private mtMediaTypeMenuBuilder() {
    Menu() {
      ForEach(MEDIA_TYPES.filter((item: string[]) => this.musicEnabled || MoviePilotRepository.allowsMediaType(item[0])), (m: string[]) => {
        MenuItem({ content: `${this.t(m[1])}${this.mtMediaType === m[0] ? ' ✓' : ''}` })
          .onClick(() => { this.mtMediaType = m[0]; })
      }, (m: string[]) => `mt_menu_mty_${m[0]}`)
    }
  }

  @Builder
  private mtMediaSourceMenuBuilder() {
    Menu() {
      ForEach(MEDIA_SOURCES.filter((item: string[]) => this.musicEnabled || MoviePilotRepository.allowsMediaSource(item[0])), (s: string[]) => {
        MenuItem({ content: `${this.t(s[1])}${this.mtMediaSource === s[0] ? ' ✓' : ''}` })
          .onClick(() => { this.mtMediaSource = s[0]; })
      }, (s: string[]) => `mt_menu_msrc_${s[0]}`)
    }
  }

  @Builder
  private mtMusicTypeMenuBuilder() {
    Menu() {
      MenuItem({ content: `${this.t('自动')}${this.mtMusicType === '' ? ' ✓' : ''}` }).onClick(() => { this.mtMusicType = ''; })
      MenuItem({ content: `${this.t('专辑')}${this.mtMusicType === 'album' ? ' ✓' : ''}` }).onClick(() => { this.mtMusicType = 'album'; })
      MenuItem({ content: `${this.t('单曲')}${this.mtMusicType === 'recording' ? ' ✓' : ''}` }).onClick(() => { this.mtMusicType = 'recording'; })
    }
  }

  @Builder
  private mtMusicMatchMenuBuilder() {
    Menu() {
      MenuItem({ content: `${this.t('严格校验')}${this.mtMusicMatch === 'strict' ? ' ✓' : ''}` }).onClick(() => { this.mtMusicMatch = 'strict'; })
      MenuItem({ content: `${this.t('忽略时长')}${this.mtMusicMatch === 'ignore_duration' ? ' ✓' : ''}` }).onClick(() => { this.mtMusicMatch = 'ignore_duration'; })
      MenuItem({ content: `${this.t('按路径顺序')}${this.mtMusicMatch === 'sequential' ? ' ✓' : ''}` }).onClick(() => { this.mtMusicMatch = 'sequential'; })
    }
  }

  @Builder
  private mtTriStateMenuBuilder(currentVal: number, onPick: (v: number) => void) {
    Menu() {
      MenuItem({ content: `${this.t('跟随目录设置')}${currentVal === 0 ? ' ✓' : ''}` }).onClick(() => onPick(0))
      MenuItem({ content: `${this.t('开启')}${currentVal === 1 ? ' ✓' : ''}` }).onClick(() => onPick(1))
      MenuItem({ content: `${this.t('关闭')}${currentVal === 2 ? ' ✓' : ''}` }).onClick(() => onPick(2))
    }
  }

  /** 用现有半模态表单承载手动整理的选项与预览。 */
  @Builder
  manualTransferSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.t(this.mtLogId !== null ? '重新整理' : '手动整理'),
        cancelText: this.t('关闭'),
        onCancel: () => { this.closeManualTransfer(); }
      })

      Scroll() {
        Column({ space: 14 }) {
          // 来源信息概览卡
          CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
            Column({ space: 6 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r(this.mtLogId !== null ? 'sys.symbol.arrow_clockwise' : 'sys.symbol.folder_fill'))
                  .fontSize(18).fontColor([this.accentHex])
                Text(this.mtSrcTitle)
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                  .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              }.width('100%').alignItems(VerticalAlign.Center)

              Row({ space: 6 }) {
                HarmonyEntityLogo({
                  kind: 'storage',
                  value: this.storageProvider(this.mtSrcStorage),
                  logoSize: 15,
                  cornerRadius: 4
                })
                Text(`${this.storageTitle(this.mtSrcStorage)} · ${this.mtSrcPath}`)
                  .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                  .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              }.width('100%')

              if (!this.mtOptionsReady) {
                Row({ space: 6 }) {
                  LoadingProgress().width(14).height(14).color(this.accentHex)
                  Text(this.t('正在匹配目标目录配置…')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.margin({ top: 2 })
              } else if (this.mtMatchedPathHint.length > 0) {
                Row({ space: 5 }) {
                  SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(13).fontColor(['#34C759'])
                  Text(this.t('已自动匹配目录：%@', this.mtMatchedPathHint))
                    .fontSize(12).fontColor('#34C759').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                }.width('100%').margin({ top: 2 })
              }
            }.alignItems(HorizontalAlign.Start)
          }

          // 历史整理命中提醒区（对齐 iOS：命中历史记录时直接前置展示跳过/重整理开关）
          if (this.mtMatchedHistoryCount > 0) {
            Column({ space: 6 }) {
              HarmonyFormSectionHeader({ title: this.t('检测到 %d 条已成功的整理历史', this.mtMatchedHistoryCount) })
              CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                Column() {
                  HarmonyFormToggleRow({
                    label: this.t('跳过已成功记录'),
                    subtitle: this.t('避免重复整理已经成功入库的文件'),
                    checked: this.mtSkipSuccess,
                    onChange: (v: boolean) => { this.mtSkipSuccess = v; }
                  })
                  if (!this.mtSkipSuccess) {
                    HarmonyFormDivider()
                    HarmonyFormToggleRow({
                      label: this.t('清理旧目标并重新整理'),
                      subtitle: this.t('覆盖历史记录对应的目标文件'),
                      checked: this.mtReorganize,
                      onChange: (v: boolean) => { this.mtReorganize = v; }
                    })
                  }
                }.width('100%')
              }
            }.width('100%')
          }

          // 1. 目标存储与方式（设置分组单行选择器 + 右对齐录入风格）
          Column({ space: 6 }) {
            HarmonyFormSectionHeader({ title: this.t('目标存储与方式') })
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                Row() {
                  HarmonyFormValueRow({
                    label: this.t('目标存储'),
                    value: this.storageTitle(this.mtTargetStorage),
                    isPicker: true
                  })
                }.width('100%').bindMenu(this.mtTargetStorageMenuBuilder())

                HarmonyFormDivider()

                Row() {
                  HarmonyFormValueRow({
                    label: this.t('目标目录'),
                    value: this.mtTargetPath.length > 0
                      ? this.mtTargetPath
                      : (this.mtMatchedPathHint.length > 0 ? this.t('自动 · %@', this.mtMatchedPathHint) : this.t('自动按目录规则匹配')),
                    isPicker: true,
                    showClear: this.mtTargetPath.length > 0,
                    onClear: () => { this.mtTargetPath = ''; }
                  })
                }.width('100%').bindMenu(this.mtTargetDirMenuBuilder())

                HarmonyFormDivider()

                HarmonyFormInputRow({
                  label: this.t('自定义路径'),
                  value: this.mtTargetPath,
                  placeholder: this.mtMatchedPathHint.length > 0 ? this.t('留空使用 %@', this.mtMatchedPathHint) : this.t('留空按目录规则自动匹配'),
                  onChange: (v: string) => { this.mtTargetPath = v; }
                })

                HarmonyFormDivider()

                Row() {
                  HarmonyFormValueRow({
                    label: this.t('整理方式'),
                    value: this.transferModeDisplayLabel(this.mtTransferType),
                    isPicker: true
                  })
                }.width('100%').bindMenu(this.mtTransferModeMenuBuilder())

              }.width('100%')
            }
          }.width('100%')

          // 2. 媒体识别与定位（可选）
          Column({ space: 6 }) {
            HarmonyFormSectionHeader({ title: this.t('媒体识别与定位（可选）') })
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                Row() {
                  HarmonyFormValueRow({
                    label: this.t('媒体类型'),
                    value: this.mediaTypeDisplayLabel(this.mtMediaType),
                    isPicker: true
                  })
                }.width('100%').bindMenu(this.mtMediaTypeMenuBuilder())

                HarmonyFormDivider()

                Row() {
                  HarmonyFormValueRow({
                    label: this.t('数据源'),
                    value: this.mediaSourceDisplayLabel(this.mtMediaSource),
                    isPicker: true
                  })
                }.width('100%').bindMenu(this.mtMediaSourceMenuBuilder())

                HarmonyFormDivider()

                HarmonyFormValueRow({
                  label: this.t('在线搜片指定'),
                  value: this.mtSelectedMediaTitle.length > 0 ? `${this.mtSelectedMediaTitle}` : this.t(this.mtShowSearch ? '收起搜索' : '点击搜索片名'),
                  valueColor: this.mtSelectedMediaTitle.length > 0 ? '#34C759' : this.accentHex,
                  showClear: this.mtSelectedMediaTitle.length > 0 || this.mtMediaId.length > 0,
                  onTap: () => { this.mtShowSearch = !this.mtShowSearch; },
                  onClear: () => {
                    this.mtSelectedMediaTitle = '';
                    this.mtMediaId = '';
                  }
                })

                HarmonyFormDivider()

                HarmonyFormInputRow({
                  label: this.t('指定媒体 ID'),
                  value: this.mtMediaId,
                  placeholder: this.t('TMDB / 豆瓣 / Bangumi / MusicBrainz ID'),
                  onChange: (v: string) => { this.mtMediaId = v; }
                })

                if (this.mtMediaType === '电视剧' || this.mtSeason.length > 0 || this.mtEpDetail.length > 0 || this.mtEpOffset.length > 0) {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: this.t('指定季号'),
                    value: this.mtSeason,
                    placeholder: this.t('如 1'),
                    inputType: InputType.Number,
                    onChange: (v: string) => { this.mtSeason = v; }
                  })
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: this.t('指定集数'),
                    value: this.mtEpDetail,
                    placeholder: this.t('如 1-12'),
                    onChange: (v: string) => { this.mtEpDetail = v; }
                  })
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: this.t('集数偏移'),
                    value: this.mtEpOffset,
                    placeholder: this.t('如 EP+12'),
                    onChange: (v: string) => { this.mtEpOffset = v; }
                  })
                } else if (this.musicEnabled && this.mtMediaType === '音乐') {
                  HarmonyFormDivider()
                  Row() {
                    HarmonyFormValueRow({
                      label: this.t('音乐整理模式'),
                      value: this.musicTypeDisplayLabel(this.mtMusicType),
                      isPicker: true
                    })
                  }.width('100%').bindMenu(this.mtMusicTypeMenuBuilder())
                  if (this.mtMusicType === 'album') {
                    HarmonyFormDivider()
                    Row() {
                      HarmonyFormValueRow({
                        label: this.t('音轨匹配策略'),
                        value: this.musicMatchDisplayLabel(this.mtMusicMatch),
                        isPicker: true
                      })
                    }.width('100%').bindMenu(this.mtMusicMatchMenuBuilder())
                  }
                }
              }.width('100%')
            }
          }.width('100%')

          if (this.mtShowSearch) {
            CinematicPanel({ panelPadding: 12, cornerRadius: 18 }) {
              Column({ space: 10 }) {
                Row({ space: 8 }) {
                  Row() {
                    HarmonyFormSearchBar({
                      value: this.mtSearchQuery,
                      placeholder: this.t('输入片名检索 TMDB / 豆瓣 / Bangumi ID…'),
                      onChange: (v: string) => { this.mtSearchQuery = v; },
                      onSubmit: async () => {
                        if (this.mtSearchQuery.trim().length === 0) { return; }
                        this.mtSearching = true;
                        this.mtSearchResults = (await MoviePilotRepository.shared().searchMedia(
                          this.mtSearchQuery,
                          this.mtMediaType === '音乐' ? 'music' : 'media',
                          this.mtMediaSource
                        )).slice(0, 10);
                        this.mtSearching = false;
                      }
                    })
                  }.layoutWeight(1)
                  Button(this.mtSearching ? '…' : this.t('搜索'))
                    .height(42).padding({ left: 14, right: 14 }).borderRadius(14)
                    .backgroundColor(this.accentHex).fontColor(Color.White).fontSize(13)
                    .onClick(async () => {
                      if (this.mtSearchQuery.trim().length === 0) { return; }
                      this.mtSearching = true;
                      this.mtSearchResults = (await MoviePilotRepository.shared().searchMedia(
                        this.mtSearchQuery,
                        this.mtMediaType === '音乐' ? 'music' : 'media',
                        this.mtMediaSource
                      )).slice(0, 10);
                      this.mtSearching = false;
                    })
                }.width('100%')

                if (this.mtSearching) {
                  HarmonySkeletonHost({ loadingLabel: this.t('正在检索匹配媒体') }) {
                    Column({ space: 8 }) {
                      ForEach([0, 1, 2], (idx: number) => {
                        Row({ space: 10 }) {
                          HarmonySkeletonBlock({ blockWidth: 36, blockHeight: 52, cornerRadius: 6, shimmerSweep: true })
                          Column({ space: 5 }) {
                            HarmonySkeletonBlock({ blockWidth: '64%', blockHeight: 13, cornerRadius: 4 })
                            HarmonySkeletonBlock({ blockWidth: '46%', blockHeight: 11, cornerRadius: 4, tone: 'subtle' })
                          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                        }.width('100%').padding({ top: 4, bottom: 4 })
                      }, (idx: number) => `mt_srch_sk_${idx}`)
                    }.width('100%')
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
                        Text(m.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).maxLines(1)
                        Text(`${m.type}${m.year ? ' · ' + m.year : ''} · ID: ${m.tmdbId || m.doubanId || m.mediaId || m.id}`)
                          .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                      Text(this.t('选用')).fontSize(12).fontColor(this.accentHex).fontWeight(FontWeight.Bold)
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

          // 3. 执行选项与高级参数
          Column({ space: 6 }) {
            HarmonyFormSectionHeader({ title: this.t('执行选项') })
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormToggleRow({
                  label: this.t('后台异步执行'),
                  subtitle: this.t('提交至服务端队列运行，无需等待完成'),
                  checked: this.mtBackground,
                  onChange: (v: boolean) => { this.mtBackground = v; }
                })

                if (this.mtLogId !== null) {
                  HarmonyFormDivider()
                  HarmonyFormToggleRow({
                    label: this.t('复用历史识别信息'),
                    checked: this.mtFromHistory,
                    onChange: (v: boolean) => { this.mtFromHistory = v; }
                  })
                }

                HarmonyFormDivider()

                Row() {
                  Text(this.t('更多高级参数'))
                    .fontSize(15).fontColor(this.accentHex).fontWeight(FontWeight.Medium).layoutWeight(1)
                  SymbolGlyph($r(this.mtShowAdvanced ? 'sys.symbol.chevron_up' : 'sys.symbol.chevron_down'))
                    .fontSize(14).fontColor([this.accentHex])
                }
                .width('100%').height(50).padding({ left: 16, right: 16 })
                .onClick(() => { this.mtShowAdvanced = !this.mtShowAdvanced; })

                if (this.mtShowAdvanced) {
                  HarmonyFormDivider()
                  Row() {
                    HarmonyFormValueRow({
                      label: this.t('自动刮削元数据'),
                      value: this.triStateLabel(this.mtScrape),
                      isPicker: true
                    })
                  }.width('100%').bindMenu(this.mtTriStateMenuBuilder(this.mtScrape, (v: number) => { this.mtScrape = v; }))

                  HarmonyFormDivider()
                  Row() {
                    HarmonyFormValueRow({
                      label: this.t('按类型分类子目录'),
                      value: this.triStateLabel(this.mtTypeFolder),
                      isPicker: true
                    })
                  }.width('100%').bindMenu(this.mtTriStateMenuBuilder(this.mtTypeFolder, (v: number) => { this.mtTypeFolder = v; }))

                  HarmonyFormDivider()
                  Row() {
                    HarmonyFormValueRow({
                      label: this.t('按二级分类子目录'),
                      value: this.triStateLabel(this.mtCatFolder),
                      isPicker: true
                    })
                  }.width('100%').bindMenu(this.mtTriStateMenuBuilder(this.mtCatFolder, (v: number) => { this.mtCatFolder = v; }))

                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: this.t('最低文件大小阈值 (MiB)'),
                    value: this.mtMinFilesize,
                    placeholder: this.t('0 表示不限制'),
                    inputType: InputType.Number,
                    onChange: (v: string) => { this.mtMinFilesize = v; }
                  })

                  if (this.mtMediaType !== '音乐') {
                    HarmonyFormDivider()
                    HarmonyFormInputRow({
                      label: this.t('自定义剧集格式'),
                      value: this.mtEpFormat,
                      placeholder: this.t('如 {ep}（可选）'),
                      onChange: (v: string) => { this.mtEpFormat = v; }
                    })
                    HarmonyFormDivider()
                    HarmonyFormInputRow({
                      label: this.t('指定 PART 分段'),
                      value: this.mtEpPart,
                      placeholder: this.t('如 part1（可选）'),
                      onChange: (v: string) => { this.mtEpPart = v; }
                    })
                    HarmonyFormDivider()
                    HarmonyFormInputRow({
                      label: this.t('剧集组 ID'),
                      value: this.mtEpGroup,
                      placeholder: this.t('TMDB 剧集组 ID（可选）'),
                      onChange: (v: string) => { this.mtEpGroup = v; }
                    })
                  }
                }
              }.width('100%')
            }
          }.width('100%')

          if (this.mtFeedback.length > 0) {
            Text(this.mtFeedback)
              .fontSize(12)
              .fontColor(this.mtFeedbackErr ? '#E84855' : '#34C759')
              .width('100%')
              .padding({ left: 4, right: 4 })
          }

          if (this.mtPreviewItems.length > 0) {
            Column({ space: 6 }) {
              HarmonyFormSectionHeader({ title: this.t('整理预览（%d 项）', this.mtPreviewItems.length) })
              CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                Column() {
                  ForEach(this.mtPreviewItems, (pv: MpManualTransferPreviewItem, idx: number) => {
                    Row({ space: 10 }) {
                      SymbolGlyph($r(pv.status === 'failed' || pv.status === 'error' ? 'sys.symbol.xmark' : 'sys.symbol.checkmark_circle_fill'))
                        .fontSize(16)
                        .fontColor([pv.status === 'failed' || pv.status === 'error' ? '#E84855' : '#34C759'])
                      Column({ space: 3 }) {
                        if (pv.title.length > 0) {
                          Text(pv.title).fontSize(13).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).width('100%')
                        }
                        if (pv.src.length > 0) {
                          Text(this.t('源：%@', pv.src)).fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')
                        }
                        if (pv.dest.length > 0) {
                          Text(this.t('至：%@', pv.dest)).fontSize(12).fontColor('#34C759').width('100%')
                        }
                        if (pv.status === 'failed' || pv.status === 'error' || pv.dest.length === 0) {
                          Text(pv.message || this.t('预览失败')).fontSize(12).fontColor('#E84855').width('100%')
                        }
                      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                    }
                    .width('100%')
                    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                    .alignItems(VerticalAlign.Top)

                    if (idx < this.mtPreviewItems.length - 1) {
                      HarmonyFormDivider({ indent: 14 })
                    }
                  }, (_pv: MpManualTransferPreviewItem, idx: number) => `pv_${idx}`)
                }.width('100%')
              }
            }.width('100%')
          }
        }.padding({ bottom: 16 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')

      Row({ space: 10 }) {
        Button() {
          Row({ space: 6 }) {
            if (this.mtPreviewing) {
              LoadingProgress().width(15).height(15).color(mpPrimaryText(this.isDark))
            } else {
              SymbolGlyph($r('sys.symbol.eye')).fontSize(15).fontColor([mpPrimaryText(this.isDark)])
            }
            Text(this.t(this.mtPreviewing ? '预览中…' : '预览整理'))
              .fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
          }
        }
        .layoutWeight(1).height(46).borderRadius(23)
        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
        .enabled(this.mtOptionsReady && !this.mtPreviewing && !this.mtSubmitting)
        .onClick(() => this.runManualTransfer(true))

        Button() {
          Row({ space: 6 }) {
            if (this.mtSubmitting) {
              LoadingProgress().width(15).height(15).color(Color.White)
            } else {
              SymbolGlyph($r('sys.symbol.folder')).fontSize(15).fontColor([Color.White])
            }
            Text(this.t(this.mtSubmitting ? '提交中…' : (this.mtBackground ? '添加到整理队列' : '开始整理')))
              .fontSize(14).fontWeight(FontWeight.Bold).fontColor(mpOnAccentText(this.accentHex))
          }
        }
        .layoutWeight(1).height(46).borderRadius(23)
        .backgroundColor(this.accentHex)
        .enabled(this.mtOptionsReady && !this.mtPreviewing && !this.mtSubmitting)
        .onClick(() => this.runManualTransfer(false))
      }.width('100%')
    }.padding(20).width('100%').height('100%')
  }

  /** 判断当前顶部提示文案是否属于错误反馈。 */
  private isNoticeErrorText(text: string): boolean {
    const s = text.trim();
    return s.includes('失败') || s.includes('无效') || s.includes('错误') || s.includes('无读取权限') || s.includes('未识别');
  }

  /** 提取失败整理记录的具体错误原因（优先结构化字段，兼容 rawJson）。 */
  private historyErrorMessage(h: MpTransferHistoryItem): string {
    if (h.errmsg && h.errmsg.trim().length > 0) { return h.errmsg.trim(); }
    if (h.rawJson && h.rawJson.length > 0) {
      try {
        const parsed = JSON.parse(h.rawJson) as Record<string, Object>;
        const msg = parsed['errmsg'];
        if (typeof msg === 'string' && msg.trim().length > 0) {
          return msg.trim();
        }
      } catch {
        // ignore
      }
    }
    return '';
  }

  /** 将当前路径拆分为可逐级跳转的面包屑段。 */
  private pathBreadcrumbs(): string[][] {
    const clean = (this.currentPath || '/').replace(/\/+$/, '');
    const crumbs: string[][] = [[this.t('根目录'), '/']];
    if (!clean || clean === '/') { return crumbs; }
    const parts = clean.split('/').filter((p: string) => p.length > 0);
    let acc = '';
    for (let i = 0; i < parts.length; i++) {
      acc = `${acc}/${parts[i]}`;
      crumbs.push([parts[i], acc]);
    }
    return crumbs;
  }

  /** 跳转到指定祖先目录并刷新列表。 */
  private navigateToBreadcrumb(targetPath: string): void {
    const normalized = targetPath.length > 0 ? targetPath : '/';
    if (normalized === this.currentPath) { return; }
    this.currentPath = normalized;
    this.exitSelectionMode();
    this.syncBackInterceptFlag();
    this.loadData();
  }

  /** 打开整理队列抽屉并拉取待整理/运行中任务。 */
  private async openTransferQueueSheet(): Promise<void> {
    this.showTransferQueueSheet = true;
    this.transferQueueNotice = '';
    await this.refreshTransferQueue();
  }

  private async refreshTransferQueue(): Promise<void> {
    this.loadingTransferQueue = true;
    try {
      this.transferQueueItems = await MoviePilotRepository.shared().fetchTransferQueue();
    } catch {
      this.transferQueueNotice = this.t('拉取整理队列失败');
    } finally {
      this.loadingTransferQueue = false;
    }
  }

  private async removeQueuedTransfer(item: MpTransferQueueItem): Promise<void> {
    if (this.transferQueueBusyPath.length > 0) { return; }
    this.transferQueueBusyPath = item.filePath || item.fileName;
    const outcome = await MoviePilotRepository.shared().removeTransferQueueItem(item);
    this.transferQueueBusyPath = '';
    this.transferQueueNotice = outcome.message;
    await this.refreshTransferQueue();
  }

  private confirmClearTransferQueue(): void {
    this.getUIContext().showAlertDialog({
      title: this.t('清空整理队列'),
      message: this.t('确定要取消所有排队中的整理任务并停止正在执行的传输吗？'),
      autoCancel: true,
      primaryButton: { value: this.t('取消'), action: () => {} },
      secondaryButton: {
        value: this.t('确认清空'),
        fontColor: '#E84855',
        action: () => {
          MoviePilotRepository.shared().clearTransferQueue().then((outcome: MpOperationOutcome) => {
            this.transferQueueNotice = outcome.message;
            this.refreshTransferQueue();
          });
        }
      }
    });
  }

  @Builder
  private historyActionMenuBuilder(h: MpTransferHistoryItem) {
    Menu() {
      MenuItem({ content: this.t('重新整理') })
        .onClick(() => { this.openManualTransfer(null, h.id, h.srcStorage, h.title, h.src); })
      MenuItem({ content: this.t('删除记录') })
        .contentFontColor('#E84855')
        .onClick(() => {
          this.deletingHistoryItem = h;
          this.showDeleteHistorySheet = true;
        })
    }
  }

  @Builder
  private transferQueueSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.t('整理队列 (%d)', this.transferQueueItems.length),
        cancelText: this.t('关闭'),
        actionText: this.transferQueueItems.length > 0 ? this.t('清空') : this.t('刷新'),
        onCancel: () => { this.showTransferQueueSheet = false; },
        onAction: () => {
          if (this.transferQueueItems.length > 0) {
            this.confirmClearTransferQueue();
          } else {
            this.refreshTransferQueue();
          }
        }
      })

      if (this.transferQueueNotice.length > 0) {
        Text(this.transferQueueNotice)
          .fontSize(12)
          .fontColor(this.isNoticeErrorText(this.transferQueueNotice) ? '#FF453A' : '#34C759')
          .width('100%')
      }

      if (this.loadingTransferQueue && this.transferQueueItems.length === 0) {
        Column() { LoadingProgress().width(28).height(28).color(this.accentHex) }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.transferQueueItems.length === 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.checkmark_circle')).fontSize(36).fontColor([mpSecondaryText(this.isDark)])
          Text(this.t('当前整理队列为空')).fontSize(14).fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 10 }) {
            ForEach(this.transferQueueItems, (item: MpTransferQueueItem, idx: number) => {
              CinematicPanel({ panelPadding: 13, cornerRadius: 16 }) {
                Row({ space: 10 }) {
                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text(item.mediaTitle)
                        .fontSize(14).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                      NativeAdaptiveBadge({
                        text: item.state === 'running' ? this.t('整理中') : this.t('排队中'),
                        tintHex: item.state === 'running' ? '#34C759' : this.accentHex
                      })
                    }.width('100%')
                    Text(item.filePath || item.fileName)
                      .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                    if (item.fileSize > 0) {
                      Text(`${this.storageTitle(item.storage)} · ${formatByteSize(item.fileSize)}`)
                        .fontSize(11).fontColor(mpMutedText(this.isDark))
                    }
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)

                  Button(this.transferQueueBusyPath === (item.filePath || item.fileName) ? '…' : this.t('取消'))
                    .height(34)
                    .padding({ left: 12, right: 12 })
                    .borderRadius(17)
                    .fontSize(12)
                    .fontColor('#FF453A')
                    .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                    .enabled(this.transferQueueBusyPath.length === 0)
                    .onClick(() => { this.removeQueuedTransfer(item); })
                }.width('100%').alignItems(VerticalAlign.Center)
              }
            }, (item: MpTransferQueueItem, idx: number) => `tq_${idx}_${item.filePath}`)
          }.padding({ bottom: 24 })
        }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
      }
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  /** 文件管理和历史标签共用顶栏，目录内容保持现有浏览布局。 */
  build() {
    Column({ space: 10 }) {
      NativeBackHeader({
        title: this.activeTabIdx === 0
          ? (this.selectMode ? this.t('已选 %d 项', this.selectedFiles().length)
            : (this.loading ? this.t('文件管理') : this.t('文件管理 (%d)', this.files.length)))
          : (this.loading ? this.t('整理历史') : this.t('整理历史 (%d)', this.historyTotal)),
        subtitle: this.activeTabIdx === 0
          ? (this.selectMode ? this.t('点击项目切换选中') : this.storageTitle(this.activeStorage)) : '',
        secondarySymbol: this.activeTabIdx === 0
          ? (this.selectMode ? 'sys.symbol.checkmark' : 'sys.symbol.folder') : '',
        secondaryAccessibility: this.t(this.selectMode ? '全选' : '添加文件夹'),
        trailingSymbol: this.activeTabIdx === 0
          ? (this.selectMode ? 'sys.symbol.xmark' : 'sys.symbol.checkmark_circle_fill')
          : 'sys.symbol.list_bullet',
        trailingAccessibility: this.t(this.activeTabIdx === 0 ? (this.selectMode ? '退出多选' : '多选') : '整理队列'),
        trailingText: this.activeTabIdx === 1 ? this.t('整理队列') : '',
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
          if (this.activeTabIdx === 1) {
            this.openTransferQueueSheet();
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
        tabs: [this.t('文件管理'), this.t('整理历史')],
        selectedIndex: this.activeTabIdx,
        onSelect: (idx: number) => {
          this.activeTabIdx = idx;
          this.exitSelectionMode();
          this.syncBackInterceptFlag();
          this.loadData();
        }
      })

      if (this.notice.length > 0) {
        Text(this.notice)
          .fontSize(12)
          .fontColor(this.isNoticeErrorText(this.notice) ? '#FF453A' : '#34C759')
          .padding({ left: 16, right: 16 })
          .width('100%')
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
              .fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(12).fontColor([mpSecondaryText(this.isDark)])
          }
          .padding({ left: 9, right: 8, top: 6, bottom: 6 })
          .borderRadius(10)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .constraintSize({ maxWidth: 150 })
          .bindMenu(this.storageMenuBuilder())

          Scroll() {
            Row({ space: 4 }) {
              ForEach(this.pathBreadcrumbs(), (crumb: string[], cIdx: number) => {
                if (cIdx > 0) {
                  SymbolGlyph($r('sys.symbol.chevron_forward'))
                    .fontSize(12)
                    .fontColor([mpMutedText(this.isDark)])
                }
                Text(crumb[0])
                  .fontSize(12)
                  .fontWeight(cIdx === this.pathBreadcrumbs().length - 1 ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(cIdx === this.pathBreadcrumbs().length - 1 ? mpPrimaryText(this.isDark) : this.accentHex)
                  .padding({ left: 4, right: 4, top: 4, bottom: 4 })
                  .onClick(() => { this.navigateToBreadcrumb(crumb[1]); })
              }, (crumb: string[], cIdx: number) => `bc_${cIdx}_${crumb[1]}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .layoutWeight(1)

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

          Text(this.t('%d 项', this.sortedFiles().length))
            .fontSize(11).fontColor(mpSecondaryText(this.isDark)).maxLines(1)
        }.width('100%').padding({ left: 16, right: 16 })

        Scroll() {
          Row({ space: 8 }) {
            NativeAdaptivePill({ title: this.t('全部'), selected: this.fileFilterId === 'all', onTap: () => { this.fileFilterId = 'all'; } })
            NativeAdaptivePill({ title: this.t('文件夹'), selected: this.fileFilterId === 'dirs', onTap: () => { this.fileFilterId = 'dirs'; } })
            NativeAdaptivePill({ title: this.t('文件'), selected: this.fileFilterId === 'files', onTap: () => { this.fileFilterId = 'files'; } })
            NativeAdaptivePill({ title: this.t('视频'), selected: this.fileFilterId === 'video', onTap: () => { this.fileFilterId = 'video'; } })
            NativeAdaptivePill({ title: this.t('音频'), selected: this.fileFilterId === 'audio', onTap: () => { this.fileFilterId = 'audio'; } })
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
        Row() {
          HarmonyFormSearchBar({
            value: this.fileQuery,
            placeholder: this.t('筛选当前目录（支持 * ?）'),
            onChange: (v: string) => { this.fileQuery = v; }
          })
        }.padding({ left: 16, right: 16 })
      } else {
        Row() {
          HarmonyFormSearchBar({
            value: this.historyQuery,
            placeholder: this.t('搜索片名或路径'),
            onChange: (v: string) => { this.historyQuery = v; this.changeHistoryQuery(true); }
          })
        }.padding({ left: 16, right: 16 })

        Column() {
          HarmonySegmentedSwitch({
            options: [this.t('全部'), this.t('成功'), this.t('失败')],
            selectedIndex: this.historyFilterIdx,
            onSelect: (idx: number) => {
              if (this.historyFilterIdx === idx) { return; }
              this.historyFilterIdx = idx;
              this.changeHistoryQuery(false);
            }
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
      } else if (this.activeTabIdx === 0 && this.fileReadErrorKey.length > 0) {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column({ space: 8 }) {
              Text(this.t(this.fileReadErrorKey)).fontSize(14).fontColor(mpSecondaryText(this.isDark))
              NativeAdaptivePill({ title: this.t('重试'), onTap: () => { this.loadData(); } })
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
          this.loadData().finally(() => {
            if (this.pageActive) { this.refreshing = false; }
          });
        })
        .layoutWeight(1)
      } else if (this.activeTabIdx === 0 && this.sortedFiles().length === 0) {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.folder')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              Text(this.t(this.files.length === 0 ? '当前目录为空' : '无符合筛选条件的项目')).fontSize(14).fontColor(mpSecondaryText(this.isDark))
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
          this.loadData().finally(() => {
            if (this.pageActive) { this.refreshing = false; }
          });
        })
        .layoutWeight(1)
      } else if (this.activeTabIdx === 1 && this.history.length === 0) {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.clock')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
              if (this.historyReadError) {
                NativeAdaptivePill({ title: this.t('读取失败，重试'), onTap: () => this.loadHistoryPage(true) })
              } else {
                Text(this.t('暂无匹配的整理记录')).fontSize(14).fontColor(mpSecondaryText(this.isDark))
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
          this.loadData().finally(() => {
            if (this.pageActive) { this.refreshing = false; }
          });
        })
        .layoutWeight(1)
      } else {
        Refresh({ refreshing: $$this.refreshing }) {
          Grid() {
          if (this.activeTabIdx === 0) {
            ForEach(this.sortedFiles(), (f: MpStorageFile) => {
              GridItem() {
                Column() {
                  CinematicPanel({ panelPadding: 12, cornerRadius: 16, interactive: true }) {
                    Row({ space: 8 }) {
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

                        if (!this.selectMode && f.type === 'dir') {
                          SymbolGlyph($r('sys.symbol.chevron_forward'))
                            .fontSize(13)
                            .fontColor([mpMutedText(this.isDark)])
                        } else if (!this.selectMode && f.type !== 'dir'
                          && MoviePilotRepository.shared().permissionState.permissions?.library === true && RustCoreBridge.detectPlayableMediaKind(f.name).length > 0) {
                          Stack() {
                            if (this.playingStoragePath === f.path) {
                              LoadingProgress().width(18).height(18).color(this.accentHex)
                            } else {
                              SymbolGlyph($r('sys.symbol.play_circle_fill'))
                                .fontSize(22)
                                .fontColor([this.accentHex])
                            }
                          }
                          .width(32)
                          .height(32)
                          .onClick(() => {
                            this.playStorageFileItem(
                              f.storage || this.activeStorage,
                              f.path,
                              f.name,
                              f.sizeBytes
                            ).catch(() => {});
                          })
                        }
                      }
                      .layoutWeight(1)
                      .alignItems(VerticalAlign.Center)
                      .onClick(() => {
                        if (this.selectMode) {
                          this.toggleFileSelection(f);
                        } else if (f.type === 'dir') {
                          this.enterDirectory(f);
                        } else if (MoviePilotRepository.shared().permissionState.permissions?.library === true && RustCoreBridge.detectPlayableMediaKind(f.name).length > 0) {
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

                      Stack() {
                        SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
                          .fontSize(17)
                          .fontColor([this.selectMode && this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0
                            ? this.accentHex : mpSecondaryText(this.isDark)])
                      }
                      .width(34)
                      .height(34)
                      .borderRadius(17)
                      .backgroundColor(this.selectMode && this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0
                        ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '30' : '1A')
                        : HarmonyThemeColors.chipFill(this.isDark))
                      .accessibilityText(this.t('更多操作'))
                      .bindMenu(this.fileActionMenuBuilder(f))
                    }.width('100%').alignItems(VerticalAlign.Center)
                  }
                }
                .width('100%')
                .borderRadius(16)
                .border({
                  width: this.selectMode
                    && this.selectedKeys.indexOf(this.fileSelectionKey(f)) >= 0 ? 1.2 : 0,
                  color: this.accentHex
                })
              }
            }, (f: MpStorageFile) => JSON.stringify([f.storage, f.path, f.fileId || '', f.name]))
          } else {
            ForEach(this.history, (h: MpTransferHistoryItem) => {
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
                          .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                          .onClick(() => this.openManualTransfer(null, h.id, h.srcStorage, h.title, h.src))
                        NativeAdaptiveBadge({
                          text: this.t(h.status ? '成功' : '失败'),
                          tintHex: h.status ? '#34C759' : '#E84855'
                        })
                      }.width('100%')

                      Text(`${this.historyTransferModeLabel(h.mode)} · ${h.date}`).fontSize(11).fontColor(mpSecondaryText(this.isDark)).width('100%')

                      Row({ space: 5 }) {
                        HarmonyEntityLogo({ kind: 'storage', value: this.storageProvider(h.srcStorage), logoSize: 13, cornerRadius: 3 })
                        Text(this.t('%@：%@', this.storageTitle(h.srcStorage), h.src))
                          .fontSize(11).fontColor(mpSecondaryText(this.isDark))
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                      }.width('100%')

                      Row({ space: 5 }) {
                        HarmonyEntityLogo({ kind: 'storage', value: this.storageProvider(h.destStorage), logoSize: 13, cornerRadius: 3 })
                        Text(this.t('%@：%@', this.storageTitle(h.destStorage), h.dest))
                          .fontSize(11).fontColor(this.accentHex)
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                      }.width('100%')

                      if (!h.status && this.historyErrorMessage(h).length > 0) {
                        Text(this.historyErrorMessage(h))
                          .fontSize(11)
                          .fontColor('#FF453A')
                          .lineHeight(16)
                          .maxLines(3)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                          .borderRadius(8)
                          .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                      }

                      Row({ space: 8 }) {
                        if (MoviePilotRepository.shared().permissionState.permissions?.library === true && h.status && h.dest.length > 0 && RustCoreBridge.detectPlayableMediaKind(h.dest).length > 0) {
                          Row({ space: 4 }) {
                            SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([mpOnAccentText(this.accentHex)])
                            Text(this.t(this.playingStoragePath === h.dest ? '缓冲中…' : '播放'))
                              .fontSize(12)
                              .fontWeight(FontWeight.Bold)
                              .fontColor(mpOnAccentText(this.accentHex))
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

                        Blank()

                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.dot_grid_2x2')).fontSize(16).fontColor([mpPrimaryText(this.isDark)])
                        }
                        .width(44)
                        .height(44)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                        .accessibilityText(this.t('更多记录操作'))
                        .bindMenu(this.historyActionMenuBuilder(h))

                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
                        }
                        .width(44)
                        .height(44)
                        .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                        .accessibilityText(this.t('删除整理记录'))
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
            if (this.historyHasMore || this.historyReadError) {
              GridItem() {
                Column() {
                  if (this.historyLoadingMore) { LoadingProgress().width(26).height(26) }
                  else if (!this.loading) {
                    NativeAdaptivePill({
                      title: this.t(this.historyReadError || this.historyNextError ? '读取失败，重试' : '加载更多'),
                      onTap: () => this.loadHistoryPage(this.historyReadError)
                    })
                  }
                }.width('100%').padding(4)
              }
            }
          }
        }
        .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
          const routeKey = this.activeTabIdx === 0 ? 'files' : 'history';
          HarmonyBottomNavScrollBridge.reportScrollDelta(
            routeKey,
            scrollOffset,
            scrollState === ScrollState.Scroll,
            scrollState === ScrollState.Fling
          );
        })
        .onReachStart(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary(this.activeTabIdx === 0 ? 'files' : 'history', 'start');
        })
        .onReachEnd(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary(this.activeTabIdx === 0 ? 'files' : 'history', 'end');
          if (!this.historyReadError && !this.historyNextError) { this.loadHistoryPage(false); }
        })
        .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
        .columnsGap(10)
        .rowsGap(10)
        .padding({ left: 16, right: 16, bottom: 112 })
        .scrollBar(BarState.Off)
        .width('100%')
        .height('100%')
        }
        .onRefreshing(() => {
          this.loadData().finally(() => {
            if (this.pageActive) { this.refreshing = false; }
          });
        })
        .layoutWeight(1)
      }

      if (this.activeTabIdx === 0 && this.selectMode && this.selectedFiles().length > 0) {
        Row({ space: 8 }) {
          Button(this.t('整理 (%d)', this.selectedFiles().length))
            .layoutWeight(1)
            .height(42)
            .borderRadius(21)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpOnAccentText(this.accentHex))
            .backgroundColor(this.accentHex)
            .onClick(() => { this.openBatchManualTransfer(this.selectedFiles()).catch(() => {}); })

          if (this.canBatchRenameFiles(this.selectedFiles())) {
            Button(this.t('重命名'))
              .height(42)
              .padding({ left: 14, right: 14 })
              .borderRadius(21)
              .fontSize(13)
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .onClick(() => { this.openBatchRename(this.selectedFiles()); })
          }

          Button(this.t('删除'))
            .height(42)
            .padding({ left: 14, right: 14 })
            .borderRadius(21)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FF453A')
            .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
            .onClick(() => { this.beginDelete(this.selectedFiles()); })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 16 })
        .backgroundColor(HarmonyThemeColors.overlayFallback(this.isDark))
        .border({ width: { top: 0.6 }, color: HarmonyThemeColors.borderSubtle(this.isDark) })
      }

      Blank().width(0).height(0).bindSheet($$this.showTransferQueueSheet, this.transferQueueSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))

      Blank().width(0).height(0).bindSheet($$this.showTransferSheet, this.manualTransferSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showDeleteHistorySheet, this.deleteHistorySheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showRenameSheet, this.renameSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showBatchRenameSheet, this.batchRenameSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showNewFolderSheet, this.newFolderSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showRecognizeSheet, this.recognizeSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showDeleteConfirm, this.deleteConfirmSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.actionBusy, this.actionProgressSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
    .height('100%')
  }
}
