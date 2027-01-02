import { pasteboard } from '@kit.BasicServicesKit';
import { DownloaderMonitor, DownloaderReadings } from './DownloaderMonitor';
import {
  MoviePilotRepository,
  NativeHuksStore,
  MpDashboardStats,
  MpEpisodeFormatRule,
  MpSystemMonitorMetrics,
  MpPluginDashboardMeta,
  MpCommunityState,
  MpCommunityMedal,
  MpMessageItem,
  MpSchedulerItem,
  MpTransferHistoryItem,
  MpMediaItem,
  MpMediaSearchSource,
  MpFilterRuleGroup,
  MpNetworkTestTarget,
  MpNetworkTestOutcome,
  MpSystemModuleItem,
  MpSystemModuleTestResult,
  MpRecognizeMetaField,
  MpRecognizeResult,
  MpRuleTestResult,
  MpSiteItem,
  MpRemoteImage,
  formatByteSize,
  formatSpeed
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  CustomModulePref,
  DEFAULT_DASHBOARD_MODULES,
  NativeAdaptiveBadge,
  NativeBackHeader,
  HarmonyPageHeader,
  HarmonyPillTabBar,
  HarmonySheetHeader,
  HarmonyAdaptiveLayout,
  HarmonyThemeColors,
  GeneratedDesignTokens,
  HarmonyAppearanceStore,
  harmonyText,
  HarmonyEntityLogo,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyBentoDashboardSkeleton,
  HarmonyCardGridSkeleton,
  HarmonyStructuredLogEntry,
  parseHarmonyStructuredLogs,
  harmonyLogLevelColor,
  HarmonyFormDivider,
  HarmonyFormSectionHeader,
  HarmonyFormInputRow,
  HarmonyFormMultilineRow,
  HarmonyFormToggleRow,
  HarmonyFormSearchBar,
  mpPrimaryText,
  mpSecondaryText,
  mpMutedText,
  mpOnAccentText,
  HarmonyDynamicLight,
  HarmonyBottomNavScrollBridge
} from '@moviepilot/design_system';
import {
  NativeCommunityMedalsWidget,
  CommunityMedal3DComponent,
  MedalRawfileImage,
  HarmonyMedalTierNameplate
} from '@moviepilot/medal_3d';

import {
  NativePluginDataBlocksView,
  PluginDataBlock,
  pluginDashboardBlocks
} from '@moviepilot/plugin_host';

/** 当前管理员会话中实际能展示的插件卡片。 */
interface DashboardPluginCard {
  id: string;
  name: string;
  title: string;
  subtitle: string;
  showBorder: boolean;
  blocks: PluginDataBlock[];
}

/** 未取得本次会话的汇总时使用无数据初值。 */
const EMPTY_DASHBOARD_STATS: MpDashboardStats = {
  movieCount: 0, tvCount: 0, episodeCount: 0, userCount: 0, musicCount: 0,
  storageUsedBytes: 0, storageTotalBytes: 0,
  downloadSpeed: 0, uploadSpeed: 0, downloadSize: 0, uploadSize: 0,
  memoryPercent: 0, memoryUsedBytes: 0, transferCounts: [], scheduleCount: 0
};

/** 会话未读取社区信息时的展示初值。 */
const EMPTY_DASHBOARD_COMMUNITY: MpCommunityState = { githubLogin: 'MoviePilot', earnedCount: 0, totalCount: 7, medals: [] };

interface WordCategoryDef {
  id: string;
  label: string;
  settingKey: string;
  title: string;
  description: string;
  placeholder: string;
  inlineHint: string;
  exampleTitle: string;
  examples: string;
  guideNote: string;
}

const WORD_CATEGORIES: WordCategoryDef[] = [
  {
    id: 'identifiers',
    label: '识别词',
    settingKey: 'CustomIdentifiers',
    title: '自定义识别词',
    description: '添加规则对文件名进行预处理，以校正媒体识别结果。',
    placeholder: '每行输入一组识别规则',
    inlineHint: '支持正则表达式，特殊字符需要 \\ 转义，一行为一组',
    exampleTitle: '支持的配置格式（注意空格）：',
    examples: '屏蔽词\n被替换词 => 替换词\n前定位词 <> 后定位词 >> 集偏移量（EP）\n被替换词 => 替换词 && 前定位词 <> 后定位词 >> 集偏移量（EP）',
    guideNote: '替换词支持 {[tmdbid/doubanid/bangumiid/anilistid=xxx;type=movie/tv;g=xxx;s=xxx;e=xxx]} 直接指定媒体 ID 识别。'
  },
  {
    id: 'release_groups',
    label: '制作组',
    settingKey: 'CustomReleaseGroups',
    title: '自定义制作组 / 字幕组',
    description: '添加系统无法自动识别的制作组或字幕组名称，方便过滤与重命名。',
    placeholder: '每行输入一个制作组或字幕组名称',
    inlineHint: '支持正则表达式，特殊字符需要 \\ 转义，一行代表一个制作组/字幕组',
    exampleTitle: '配置示例：',
    examples: 'ANi\nLoliHouse\nKitaujiSub\nNekomoe\\s*kissaten',
    guideNote: '匹配成功后将作为制作组字段写入元数据，并可用于优先级规则组过滤。'
  },
  {
    id: 'placeholders',
    label: '占位符',
    settingKey: 'Customization',
    title: '自定义占位符',
    description: '提取文件名中的特定关键词，整理重命名时通过 {{customization}} 引用。',
    placeholder: '每行输入一个待提取占位符关键词或正则',
    inlineHint: '多个规则换行分隔，匹配内容将按顺序拼接写入自定义占位符',
    exampleTitle: '配置示例：',
    examples: '简繁内封\n杜比视界\n60fps\n高码版',
    guideNote: '在媒体库重命名模板中使用 {{customization}} 即可自动输出命中的自定义标签。'
  },
  {
    id: 'block_words',
    label: '屏蔽词',
    settingKey: 'TransferExcludeWords',
    title: '整理屏蔽词',
    description: '命中以下关键词的目录或文件将在自动/手动整理时直接跳过，避免误入库。',
    placeholder: '每行输入一个屏蔽关键词或正则',
    inlineHint: '支持正则表达式，命中路径或文件名任意片段即跳过整理',
    exampleTitle: '配置示例：',
    examples: 'Sample\nTrailer\n花絮\n特典|SP\\d+',
    guideNote: '适合过滤预告片、样片、宣传片及无需刮削入库的附带特典文件。'
  },
  {
    id: 'episode_rules',
    label: '剧集规则',
    settingKey: 'EpisodeFormatRuleTable',
    title: '集数定位规则表',
    description: '针对非标准命名的剧集配置结构化集数定位规则（支持启用开关与最小文件体积过滤）。',
    placeholder: '例如：第(?P<ep>\\d{1,3})话',
    inlineHint: '支持正则表达式与最小文件体积（MiB）门槛，按顺序依次匹配',
    exampleTitle: '常用表达式示例：',
    examples: '第(?P<ep>\\d{1,3})话\n\\[(?P<ep>\\d{2,3})\\]\nVol\\.(?P<season>\\d+)\\s*#(?P<ep>\\d+)',
    guideNote: '对应后端系统设置 EpisodeFormatRuleTable，仅在常规 S01E01 解析无法定位集数时按顺序生效。'
  }
];

interface MinePipelineCardEntry {
  id: string;
  routeId: string;
  title: string;
  statusText: string;
  statusDotHex: string;
  symbolName: string;
  tintHex: string;
}

interface MineOpRowEntry {
  id: string;
  routeId: string;
  title: string;
  subtitle: string;
  symbolName: string;
}

interface SystemDiagToolItem {
  routeId: string;
  title: string;
  symbolName: string;
}

const HARMONY_DIAG_TOOL_TILES: SystemDiagToolItem[] = [
  { routeId: 'diag_check', title: '系统检查', symbolName: 'sys.symbol.checkmark_shield' },
  { routeId: 'diag_network', title: '网络测试', symbolName: 'sys.symbol.worldclock' },
  { routeId: 'diag_logs', title: '实时日志', symbolName: 'sys.symbol.doc_text' },
  { routeId: 'diag_schedulers', title: '定时服务', symbolName: 'sys.symbol.clock' }
];

/**
 * 鸿蒙「我的」个人与媒体流转枢纽 / 独立「系统监控与诊断」页：
 * - `mine` 模式：紧凑身份铭牌（勋章收进可点徽章）、片库摘要条、零缺口自适应「媒体流转」实时态卡片、
 *   「运营与扩展」分组列表、管理员「系统与排障」实时入口与低权限「常用偏好」补位；
 * - `system_monitor` 模式：6 项排障工具（手机 3×2 / 平板 6×1）与完整可编排主机监控仪表盘。
 */
@Component
export struct HarmonyDashboardPage {
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageProp(HarmonyAppearanceStore.KEY_DASHBOARD_MODULES) @Watch('onModulesRawChanged') modulesRaw: string = '';
  @StorageProp(HarmonyAppearanceStore.KEY_DASHBOARD_SCOPES) @Watch('onModulesRawChanged') modulesScoped: string = '{}';
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP) safeLeftVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP) safeRightVp: number = 0;
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) @Watch('onResourceSearchPolicyChanged') resourceSearchEnable: boolean = true;
  @StorageProp(MoviePilotRepository.KEY_APP_AGENT_ENABLE) appAgentEnabled: boolean = false;
  @StorageProp('mp_open_messages_revision') @Watch('onOpenMessagesRevisionChanged') openMessagesRevision: number = 0;
  private static lastConsumedMessagesRevision: number = 0;
  @Prop presentationMode: string = 'mine'; // 'mine' | 'system_monitor'
  @Prop userName: string = 'admin';
  @Prop userAvatar: string = '';
  @Prop @Watch('onDashboardPermissionsChanged') isSuperuser: boolean = false;
  @Prop @Watch('onDashboardPermissionsChanged') canLibrary: boolean = false;
  @Prop @Watch('onDashboardPermissionsChanged') canManage: boolean = false;
  @Prop @Watch('onDashboardPermissionsChanged') canHistory: boolean = false;
  @Prop @Watch('onDashboardPermissionsChanged') canDownload: boolean = false;
  @Prop canFiles: boolean = false;
  @Prop canWorkflows: boolean = false;
  @Prop canSearchResources: boolean = false;
  @State private activeSitesCount: number = 0;
  @State private usersCount: number = 0;
  @State private pendingAuthCount: number = 0;
  private hubOverviewSeq: number = 0;
  @StorageProp(MoviePilotRepository.KEY_DASHBOARD_FOREGROUND) @Watch('syncRates') appForeground: boolean = false;
  @StorageProp(MoviePilotRepository.KEY_DASHBOARD_SESSION) @Watch('onLoginGenerationChanged') loginGeneration: number = -1;
  @State private rates: DownloaderReadings = new DownloaderReadings();
  private rateMonitor: DownloaderMonitor = new DownloaderMonitor();
  private dashboardVisible: boolean = false;
  @Prop userLevel: number = 1;
  @Prop serverUrl: string = '';
  @State private stats: MpDashboardStats = EMPTY_DASHBOARD_STATS;
  @State private sysMetrics: MpSystemMonitorMetrics = {
    cpuPercent: 0, memoryUsedBytes: 0, memoryTotalBytes: 0, memoryPercent: 0,
    networkUpBytesPerSec: 0, networkDownBytesPerSec: 0
  };
  @State private sysVersion: string = '';
  @State private sysTimezone: string = '';
  private monitorPollTimer: number = -1;
  @State private community: MpCommunityState = EMPTY_DASHBOARD_COMMUNITY;
  @State private messages: MpMessageItem[] = [];
  @State private recentItems: MpMediaItem[] = [];
  @State private recentImports: MpTransferHistoryItem[] = [];
  @State private schedulers: MpSchedulerItem[] = [];
  @State private schedulersExpanded: boolean = false;
  @State private modules: CustomModulePref[] = DEFAULT_DASHBOARD_MODULES;
  @State private loading: boolean = true;
  @State private hasLoadedOnce: boolean = false;
  @State private refreshing: boolean = false;
  @State private pluginCards: DashboardPluginCard[] = [];
  @State private pluginContentRevision: number = 0;
  @State private pluginRefreshFailed: boolean = false;
  private dashboardMounted: boolean = false;
  private dashboardRequest: number = 0;
  private pluginRequest: number = 0;
  @State private loadingMessages: boolean = false;
  @State private refreshingMessages: boolean = false;
  @State private loadingMoreMessages: boolean = false;
  @State private messagesHaveMore: boolean = false;
  @State private failedMessagePage: number = 0;
  @State private messageTabIndex: number = 0;
  private messageNextPage: number = 2;
  private messageGeneration: number = 0;
  private static readonly MESSAGE_PAGE_SIZE: number = 20;
  @State private showMessagesSheet: boolean = false;
  @State private showModulesSheet: boolean = false;
  @State private showMedalSheet: boolean = false;
  @State private selectedMedal: MpCommunityMedal | null = null;
  @State private medalBusy: boolean = false;
  @State private medalFeedback: string = '';
  @State private replyText: string = '';
  @State private sendingReply: boolean = false;
  @State private msgFeedback: string = '';

  private mainScroller: Scroller = new Scroller();
  onBack: () => void = () => {};
  onOpenLibraryTab: () => void = () => {};
  onOpenShortcutRoute: (routeId: string) => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};
  onNavScrollOffset: (offsetY: number) => void = () => {};

  /** 恢复模块及首次汇总，实时速率等待页面可见。 */
  aboutToAppear(): void {
    this.dashboardMounted = true;
    this.onModulesRawChanged();
    this.refreshDashboard();
    if (this.presentationMode === 'mine') {
      this.loadHubOverview();
    }
    if (this.openMessagesRevision > HarmonyDashboardPage.lastConsumedMessagesRevision) {
      HarmonyDashboardPage.lastConsumedMessagesRevision = this.openMessagesRevision;
      setTimeout(() => {
        this.presentMessagesFromSystemIntent();
      }, 40);
    }
  }

  /** 读取站点启用数、成员数与待审批数用于「运营与扩展」副标题展示。 */
  private async loadHubOverview(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const canSites = this.resourceSearchEnable && (this.isSuperuser || repo.canManageSites(owner));
    if (!this.isSuperuser && !canSites) { return; }
    const seq = ++this.hubOverviewSeq;
    try {
      const sitesTask = canSites ? repo.fetchSites(false, undefined, false, false).catch((): MpSiteItem[] | null => null) : Promise.resolve<MpSiteItem[] | null>(null);
      const usersTask = this.isSuperuser ? repo.fetchUsers().catch(() => null) : Promise.resolve(null);
      const authTask = this.isSuperuser ? repo.fetchAuthorizationSnapshot().catch(() => null) : Promise.resolve(null);
      const sites = await sitesTask;
      const users = await usersTask;
      const authSnap = await authTask;
      if (seq !== this.hubOverviewSeq || owner !== repo.settingsSessionGeneration()) { return; }
      if (sites) { this.activeSitesCount = sites.filter((s: MpSiteItem) => s.isActive).length; }
      if (users) { this.usersCount = users.length; }
      if (authSnap) { this.pendingAuthCount = authSnap.members.filter((m) => m.status === 'pending').length; }
    } catch { /* ignore */ }
  }

  /** 页面销毁时停止轮询并撤销在途回写。 */
  aboutToDisappear(): void {
    this.dashboardMounted = false;
    this.dashboardVisible = false;
    this.dashboardRequest += 1;
    this.pluginRequest += 1;
    this.messageGeneration += 1;
    this.stopMonitorPolling();
    this.syncRates();
  }

  /** 组件隐藏或权限关闭时不拉取速率，后台和非当前标签只标记旧值。 */
  private syncRates(): void {
    const enabled = this.modules.some((m: CustomModulePref): boolean => m.id === 'downloader' && m.enabled);
    this.rateMonitor.update(this.dashboardVisible && this.appForeground, this.resourceSearchEnable && this.canDownload && enabled,
      (value: DownloaderReadings): void => { this.rates = value; });
    if (this.presentationMode === 'system_monitor' && this.dashboardVisible && this.appForeground && this.isSuperuser) {
      this.startMonitorPolling();
    } else {
      this.stopMonitorPolling();
    }
  }

  /** 系统监控页可见时定期轮询 CPU / 内存 / 网络实时遥测。 */
  private startMonitorPolling(): void {
    if (this.monitorPollTimer >= 0) { return; }
    this.pollSystemMonitorMetrics();
    this.monitorPollTimer = setInterval(() => {
      if (!this.dashboardMounted || !this.dashboardVisible || !this.appForeground || !this.isSuperuser) {
        this.stopMonitorPolling();
        return;
      }
      this.pollSystemMonitorMetrics();
    }, 5000);
  }

  private stopMonitorPolling(): void {
    if (this.monitorPollTimer >= 0) {
      clearInterval(this.monitorPollTimer);
      this.monitorPollTimer = -1;
    }
  }

  private async pollSystemMonitorMetrics(): Promise<void> {
    try {
      const m = await MoviePilotRepository.shared().fetchSystemMonitorMetrics();
      if (!this.dashboardMounted) { return; }
      this.sysMetrics = m;
      if (m.memoryUsedBytes > 0 || m.memoryPercent > 0) {
        this.stats = {
          movieCount: this.stats.movieCount,
          tvCount: this.stats.tvCount,
          episodeCount: this.stats.episodeCount,
          userCount: this.stats.userCount,
          musicCount: this.stats.musicCount,
          movieMonthly: this.stats.movieMonthly,
          tvMonthly: this.stats.tvMonthly,
          episodeMonthly: this.stats.episodeMonthly,
          musicMonthly: this.stats.musicMonthly,
          storageUsedBytes: this.stats.storageUsedBytes,
          storageTotalBytes: this.stats.storageTotalBytes,
          downloadSpeed: this.stats.downloadSpeed,
          uploadSpeed: this.stats.uploadSpeed,
          downloadSize: this.stats.downloadSize,
          uploadSize: this.stats.uploadSize,
          memoryPercent: m.memoryPercent,
          memoryUsedBytes: m.memoryUsedBytes,
          transferCounts: this.stats.transferCounts,
          scheduleCount: this.stats.scheduleCount
        };
      }
    } catch {
      // ignore transient telemetry failure
    }
  }

  /** 仅处理新产生的系统消息入口。 */
  onOpenMessagesRevisionChanged(): void {
    if (this.openMessagesRevision > HarmonyDashboardPage.lastConsumedMessagesRevision) {
      HarmonyDashboardPage.lastConsumedMessagesRevision = this.openMessagesRevision;
      this.presentMessagesFromSystemIntent();
    }
  }

  /** 策略改变时立即开始或停止独立请求。 */
  private onResourceSearchPolicyChanged(): void {
    if (!this.resourceSearchEnable && this.messageTabIndex >= this.messageTabs().length) {
      this.messageTabIndex = 0;
    }
    this.syncRates();
  }

  /** 换实例或重新登录时释放消息、草稿与在途请求的界面归属。 */
  private onLoginGenerationChanged(): void {
    this.messageGeneration += 1;
    this.showMessagesSheet = false;
    this.messages = [];
    this.loadingMessages = false;
    this.loadingMoreMessages = false;
    this.messagesHaveMore = false;
    this.failedMessagePage = 0;
    this.messageTabIndex = 0;
    this.replyText = '';
    this.sendingReply = false;
    this.msgFeedback = '';
    this.pluginRequest += 1;
    this.pluginCards = [];
    this.pluginRefreshFailed = false;
    this.refreshing = false;
    this.hasLoadedOnce = false;
    this.loading = true;
    this.stats = EMPTY_DASHBOARD_STATS;
    this.community = EMPTY_DASHBOARD_COMMUNITY;
    this.recentImports = [];
    this.schedulers = [];
    this.schedulersExpanded = false;
    this.showModulesSheet = false;
    const request = ++this.dashboardRequest;
    this.onModulesRawChanged();
    // 登录代次先变更，仓库在同一同步调用内随后装入新凭据。
    Promise.resolve().then(() => {
      if (request !== this.dashboardRequest || !this.dashboardMounted) { return; }
      this.onModulesRawChanged();
      if (MoviePilotRepository.shared().token) { this.refreshDashboard(); }
    });
  }

  /** 权限变化即时刷新插件列表，失去管理员权限时撤销在途更新。 */
  private onDashboardPermissionsChanged(): void {
    this.syncRates();
    if (!this.isSuperuser) {
      this.pluginRequest += 1;
      this.pluginCards = [];
      this.pluginRefreshFailed = false;
      this.onModulesRawChanged();
    } else if (this.dashboardVisible && this.presentationMode === 'mine') {
      this.refreshPluginCards();
    }
  }

  /** 判断指定仪表盘模块在当前页面形态与策略下是否可见（隐藏模块时保留持久化配置）。 */
  private isDashboardModuleVisible(modId: string): boolean {
    if (this.presentationMode === 'mine') {
      return modId.startsWith('plugin_dashboard:') && this.isSuperuser &&
        this.pluginCards.some((card: DashboardPluginCard): boolean => card.id === modId);
    }
    if (modId.startsWith('plugin_dashboard:') ||
      (this.presentationMode === 'system_monitor' &&
        (modId === 'medals' || modId === 'media_stats' || modId === 'recent' || modId === 'transfer_trend'))) {
      return false;
    }
    if (modId === 'media_stats') { return this.canLibrary; }
    if (modId === 'recent' || modId === 'transfer_trend') { return this.canHistory; }
    if (modId === 'downloader') { return this.resourceSearchEnable && this.canDownload; }
    return this.isSuperuser;
  }

  /** 返回当前策略下可见的仪表盘模块列表，完整保持原有排序。 */
  private visibleDashboardModules(): CustomModulePref[] {
    return this.modules.filter((m: CustomModulePref): boolean => this.isDashboardModuleVisible(m.id));
  }

  /** 收起其他面板并打开系统请求的消息页。 */
  private presentMessagesFromSystemIntent(): void {
    this.showModulesSheet = false;
    this.showMedalSheet = false;
    this.messageTabIndex = 0;
    this.openMessagesSheet();
  }

  /** 打开原生消息中心并独立刷新时间线。 */
  private openMessagesSheet(): void {
    this.showMessagesSheet = true;
    this.loadMessages(true);
  }

  /** 站点和下载分类随全局资源策略显隐。 */
  private messageTabs(): string[] {
    return this.resourceSearchEnable ? ['全部', '订阅', '整理', '下载', '站点'] : ['全部', '订阅', '整理'];
  }

  /** 分类切换在已读取的时间线上即时生效。 */
  private filteredMessages(): MpMessageItem[] {
    const category = this.messageTabs()[this.messageTabIndex];
    return this.messages.filter((message: MpMessageItem): boolean => {
      // 旧服务把站点认证结果归入“手动处理”，不能按整类过滤其他需要用户处理的异常。
      const siteAuth = (message.title === 'MoviePilot用户认证' || message.title === 'MoviePilot用户认证成功') &&
        message.text.includes('站点');
      if (!this.resourceSearchEnable && (siteAuth || message.category.includes('站点') || message.category.includes('下载'))) {
        return false;
      }
      if (!this.appAgentEnabled && message.category === '智能体') { return false; }
      return !category || category === '全部' || message.category.includes(category);
    });
  }

  /** 后端页长决定后续游标，分类和去重只影响展示。 */
  private async loadMessages(first: boolean): Promise<void> {
    if (!this.showMessagesSheet) { return; }
    const page = first ? 1 : this.messageNextPage;
    if (first) {
      this.messageGeneration += 1;
      this.loadingMessages = true;
      this.loadingMoreMessages = false;
    } else {
      if (this.loadingMessages || this.loadingMoreMessages || !this.messagesHaveMore || this.failedMessagePage === 1) {
        return;
      }
      this.loadingMoreMessages = true;
    }
    this.failedMessagePage = 0;
    const generation = this.messageGeneration;
    const owner = this.loginGeneration;
    const received = await MoviePilotRepository.shared().fetchMessages(page, HarmonyDashboardPage.MESSAGE_PAGE_SIZE);
    if (generation !== this.messageGeneration || owner !== this.loginGeneration || !this.showMessagesSheet) { return; }
    this.loadingMessages = false;
    this.loadingMoreMessages = false;
    if (received === null) {
      this.failedMessagePage = page;
      return;
    }
    const rows: MpMessageItem[] = first ? [] : this.messages.slice();
    const seen = new Set<string>(rows.map((row: MpMessageItem): string => row.id));
    for (const message of received) {
      if (!seen.has(message.id)) {
        rows.push(message);
        seen.add(message.id);
      }
    }
    this.messages = rows;
    this.messageNextPage = page + 1;
    this.messagesHaveMore = received.length >= HarmonyDashboardPage.MESSAGE_PAGE_SIZE;
  }

  /** 获取当前实例与用户的持久化偏好键。 */
  private dashboardScope(): string {
    const repo = MoviePilotRepository.shared();
    if (!repo.token || !repo.baseUrl || !repo.userName) { return ''; }
    return repo.accountStorageScope() || JSON.stringify([repo.baseUrl, repo.userName]);
  }

  /** 将当前能渲染的插件加入「我的」模块，保留本地显隐与排序。 */
  private onModulesRawChanged(): void {
    const plugins = this.pluginCards.map((card: DashboardPluginCard): CustomModulePref => ({
      id: card.id, title: card.name, enabled: true
    }));
    this.modules = HarmonyAppearanceStore.dashboardModules(this.dashboardScope(), this.modulesScoped, this.modulesRaw, plugins);
    this.syncRates();
  }

  /** 将排序和显隐写入当前身份的加密外观快照。 */
  private flushModulesToDisk(): void {
    const scope = this.dashboardScope();
    if (!scope) { return; }
    const snapshot = HarmonyAppearanceStore.saveDashboardModules(this.modules, scope);
    NativeHuksStore.shared().saveAppearanceJson(snapshot).catch(() => {});
  }

  /** 保存顺序和显隐配置，同时更新速率订阅。 */
  private persistModules(next: CustomModulePref[]): void {
    this.modules = next;
    this.syncRates();
    this.flushModulesToDisk();
  }

  /** 仅重置当前视图负责的模块（我的主页面重置插件卡片，监控页重置主机监控模块），互不覆盖偏好。 */
  private resetDashboardModules(): void {
    if (this.presentationMode === 'mine') {
      const nonPlugins = this.modules.filter((m: CustomModulePref): boolean => !m.id.startsWith('plugin_dashboard:'));
      const defaultPlugins = this.pluginCards.map((card: DashboardPluginCard): CustomModulePref => ({
        id: card.id, title: card.name, enabled: true
      }));
      this.persistModules(nonPlugins.concat(defaultPlugins));
    } else {
      const preservedPlugins = this.modules.filter((m: CustomModulePref): boolean => m.id.startsWith('plugin_dashboard:'));
      this.persistModules(DEFAULT_DASHBOARD_MODULES.concat(preservedPlugins));
    }
  }

  /** 按模块 ID 在可见模块间上下移动，同时保留被策略隐藏模块的持久化位置与开关。 */
  private moveVisibleModule(modId: string, delta: number): void {
    const visible = this.visibleDashboardModules();
    const visibleIdx = visible.findIndex((m: CustomModulePref): boolean => m.id === modId);
    const targetVisibleIdx = visibleIdx + delta;
    if (visibleIdx < 0 || targetVisibleIdx < 0 || targetVisibleIdx >= visible.length) {
      return;
    }
    const targetModId = visible[targetVisibleIdx].id;
    const fromIdx = this.modules.findIndex((m: CustomModulePref): boolean => m.id === modId);
    const toIdx = this.modules.findIndex((m: CustomModulePref): boolean => m.id === targetModId);
    if (fromIdx < 0 || toIdx < 0) {
      return;
    }
    const copy: CustomModulePref[] = this.modules.map((m: CustomModulePref): CustomModulePref => ({
      id: m.id, title: m.title, enabled: m.enabled
    }));
    const tmp = copy[fromIdx];
    copy[fromIdx] = copy[toIdx];
    copy[toIdx] = tmp;
    this.persistModules(copy);
  }

  /** 按模块 ID 切换显隐状态，不影响被策略隐藏模块的持久化配置。 */
  private toggleModuleById(modId: string, enabled: boolean): void {
    const current = this.modules.find((m: CustomModulePref): boolean => m.id === modId);
    if (!current || current.enabled === enabled) {
      return;
    }
    const copy: CustomModulePref[] = this.modules.map((m: CustomModulePref): CustomModulePref => ({
      id: m.id, title: m.title, enabled: m.id === modId ? enabled : m.enabled
    }));
    this.persistModules(copy);
  }

  /** 汇总数据和插件分别提交，下拉刷新可重试插件请求。 */
  private async refreshDashboard(): Promise<void> {
    const operation = ++this.dashboardRequest;
    this.loading = true;
    const repo = MoviePilotRepository.shared();
    const pluginLoad = this.presentationMode === 'mine' ? this.refreshPluginCards() : Promise.resolve();
    try {
      const res = await Promise.all([
        repo.fetchDashboardStats(false),
        this.isSuperuser ? repo.fetchCommunityMedals() : Promise.resolve(this.community),
        this.canHistory ? repo.fetchTransferHistory(1, 8, true) : Promise.resolve([]),
        this.isSuperuser ? repo.fetchSchedulers() : Promise.resolve([])
      ]);
      if (operation === this.dashboardRequest) {
        this.stats = res[0];
        this.community = res[1];
        this.recentImports = res[2].slice(0, 6);
        this.schedulers = res[3];
      }
      if (this.presentationMode === 'system_monitor' && this.isSuperuser) {
        this.pollSystemMonitorMetrics();
        repo.fetchSystemEnv().then((envRec: Record<string, Object>) => {
          if (operation !== this.dashboardRequest || !this.dashboardMounted) { return; }
          this.sysVersion = typeof envRec['VERSION'] === 'string' ? (envRec['VERSION'] as string) : '';
          this.sysTimezone = typeof envRec['TZ'] === 'string' ? (envRec['TZ'] as string) : '';
        }).catch(() => {});
      }
    } catch {
      // 保留当前仪表盘汇总数据。
    } finally {
      if (operation === this.dashboardRequest) {
        this.hasLoadedOnce = true;
        this.loading = false;
      }
    }
    await pluginLoad;
    if (operation === this.dashboardRequest) { this.refreshing = false; }
  }

  /** 读取一张原生卡片。临时读取失败时保留当前账号已有的内容。 */
  private async readPluginCard(repo: MoviePilotRepository, owner: number, meta: MpPluginDashboardMeta): Promise<DashboardPluginCard | null> {
    const id = 'plugin_dashboard:' + JSON.stringify([meta.id, meta.key]);
    try {
      const data = await repo.fetchPluginDashboardCard(owner, meta);
      if (!data) { return null; }
      const blocks = pluginDashboardBlocks(data.elements, repo.baseUrl);
      if (blocks.length === 0) { return null; }
      return { id: id, name: data.name, title: data.title, subtitle: data.subtitle, showBorder: data.showBorder, blocks: blocks };
    } catch {
      return this.pluginCards.find((card: DashboardPluginCard): boolean => card.id === id) ?? null;
    }
  }

  /** 按当前登录代次读取插件卡片，分批保留目录顺序并过滤空卡片。 */
  private async refreshPluginCards(): Promise<void> {
    const request = ++this.pluginRequest;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    if (!repo.token || !this.isSuperuser || !repo.canConfigureSystem(owner)) { return; }
    this.pluginRefreshFailed = false;
    try {
      const metadata = await repo.fetchPluginDashboardMetadata(owner);
      if (this.pluginRequest !== request || !repo.canConfigureSystem(owner)) { return; }
      if (!metadata) {
        this.pluginRefreshFailed = true;
        return;
      }

      const cards: DashboardPluginCard[] = [];
      for (let i = 0; i < metadata.length && cards.length < 16; i += 4) {
        const batch = await Promise.all(metadata.slice(i, i + 4).map((item: MpPluginDashboardMeta) => this.readPluginCard(repo, owner, item)));
        if (this.pluginRequest !== request || !repo.canConfigureSystem(owner)) { return; }
        for (const card of batch) {
          if (card && cards.length < 16) { cards.push(card); }
        }
      }
      this.pluginContentRevision += 1;
      this.pluginCards = cards;
      this.onModulesRawChanged();
    } catch {
      if (this.pluginRequest === request && repo.canConfigureSystem(owner)) { this.pluginRefreshFailed = true; }
    }
  }

  /** 发送指令后重新读取第一页，保留当前分类和同一登录下的回复状态。 */
  private async handleSendReply(): Promise<void> {
    const trimmed = this.replyText.trim();
    if (trimmed.length === 0 || this.sendingReply) { return; }
    this.sendingReply = true;
    this.msgFeedback = '';
    const owner = this.loginGeneration;
    const ok = await MoviePilotRepository.shared().sendWebMessage(trimmed).catch((): boolean => false);
    if (owner !== this.loginGeneration) { return; }
    this.sendingReply = false;
    if (ok) {
      this.replyText = '';
      this.msgFeedback = '已发送交互消息';
      await this.loadMessages(true);
    } else {
      this.msgFeedback = '发送消息失败，请稍后重试';
    }
  }

  private storageRatioPercent(): number {
    if (this.stats.storageTotalBytes <= 0) { return 0; }
    return Math.min(100, Math.max(0, (this.stats.storageUsedBytes / this.stats.storageTotalBytes) * 100));
  }

  private maxTransfer(): number {
    let m = 1;
    for (let i = 0; i < this.stats.transferCounts.length; i++) {
      if (this.stats.transferCounts[i] > m) { m = this.stats.transferCounts[i]; }
    }
    return m;
  }

  private transferModeLabel(mode: string): string {
    switch (mode) {
      case 'link': return '硬链接';
      case 'softlink': return '软链接';
      case 'copy': return '复制';
      case 'move': return '移动';
      case 'rclone_copy': return 'Rclone 复制';
      case 'rclone_move': return 'Rclone 移动';
      case 'reflink': return 'Reflink';
      default: return mode;
    }
  }

  private recentImportCanOpenDetail(item: MpTransferHistoryItem): boolean {
    const mid = (item.mediaId ?? '').trim();
    const msrc = (item.mediaSource ?? '').trim();
    return mid.length > 0 && mid !== '0' && msrc.length > 0 && (item.type === '电影' || item.type === '电视剧');
  }

  private openRecentImportMedia(item: MpTransferHistoryItem): void {
    if (!this.recentImportCanOpenDetail(item)) { return; }
    const msrc = (item.mediaSource ?? 'themoviedb').trim();
    const mid = (item.mediaId ?? '').trim();
    const media: MpMediaItem = {
      id: `${msrc}:${mid}`,
      mediaId: `${msrc}:${mid}`,
      tmdbId: msrc === 'themoviedb' ? mid : '',
      doubanId: msrc === 'douban' ? mid : '',
      title: item.title,
      enTitle: '',
      year: item.year,
      type: item.type,
      overview: '',
      vote: 0,
      posterUrl: item.posterUrl,
      backdropUrl: '',
      logoUrl: '',
      source: msrc,
      inLibrary: true,
      subtitle: '',
      percent: 0,
      serverName: '',
      playUrl: ''
    };
    this.onOpenMedia(media);
  }

  private sortedSchedulers(): MpSchedulerItem[] {
    const running: MpSchedulerItem[] = [];
    const idle: MpSchedulerItem[] = [];
    for (let i = 0; i < this.schedulers.length; i++) {
      if (this.schedulers[i].isRunning) {
        running.push(this.schedulers[i]);
      } else {
        idle.push(this.schedulers[i]);
      }
    }
    return running.concat(idle);
  }

  /** 剥离服务端 `[系统]` 等方括号包装，保持与 iOS `NativeSchedulerVisualResolver` 一致的徽标文案。 */
  private schedulerProviderBadge(item: MpSchedulerItem): string {
    const raw = (item.provider || '').trim();
    if (raw.length === 0 || raw.includes('系统')) { return '系统'; }
    const lower = raw.toLowerCase();
    if (lower.includes('agent') || raw.includes('助手')) { return 'Agent'; }
    if (raw.includes('工作流') || lower.includes('workflow')) { return '工作流'; }
    return raw.replace(/\[/g, '').replace(/\]/g, '').trim();
  }

  private schedulerCategoryTint(item: MpSchedulerItem): string {
    if (item.isRunning) { return '#34C759'; }
    const key = `${(item.id || '').toLowerCase()} ${(item.name || '').toLowerCase()}`;
    if (key.includes('cookiecloud') || key.includes('cookie')) { return '#38BDF8'; }
    if (key.includes('mediaserver') || key.includes('媒体服务器') || key.includes('媒体库')) { return this.accentHex; }
    if (key.includes('subscribe_calendar') || key.includes('日历')) { return '#EC4899'; }
    if (key.includes('subscribe_search') || key.includes('订阅搜索')) { return '#38BDF8'; }
    if (key.includes('subscribe') || key.includes('订阅')) { return '#F59E0B'; }
    if (key.includes('transfer') || key.includes('整理')) { return '#34C759'; }
    if (key.includes('wallpager') || key.includes('wallpaper') || key.includes('壁纸')) { return '#EC4899'; }
    if (key.includes('clear_cache') || key.includes('cleanup') || key.includes('清理') || key.includes('gc')) { return '#26B8A8'; }
    if (key.includes('sitedata') || key.includes('站点')) { return '#38BDF8'; }
    if (key.includes('recommend') || key.includes('推荐')) { return '#F59E0B'; }
    if (key.includes('plugin') || key.includes('插件')) { return this.accentHex; }
    const p = (item.provider || '').toLowerCase();
    if (p.includes('agent') || p.includes('智能') || p.includes('助手')) { return '#AF52DE'; }
    if (p.includes('workflow') || p.includes('工作流')) { return '#FF9500'; }
    if (p.includes('系统') || p === 'system' || p.length === 0) { return this.accentHex; }
    return '#32ADE6';
  }

  private schedulerCategorySymbol(item: MpSchedulerItem): Resource {
    if (item.isRunning) { return $r('sys.symbol.arrow_clockwise'); }
    const key = `${(item.id || '').toLowerCase()} ${(item.name || '').toLowerCase()}`;
    if (key.includes('subscribe_calendar') || key.includes('日历')) { return $r('sys.symbol.calendar'); }
    if (key.includes('subscribe_search') || key.includes('订阅搜索')) { return $r('sys.symbol.magnifyingglass'); }
    if (key.includes('subscribe') || key.includes('订阅')) { return $r('sys.symbol.bookmark_fill'); }
    if (key.includes('transfer') || key.includes('整理')) { return $r('sys.symbol.folder_fill'); }
    if (key.includes('wallpager') || key.includes('wallpaper') || key.includes('壁纸')) { return $r('sys.symbol.picture'); }
    if (key.includes('clear_cache') || key.includes('cleanup') || key.includes('清理') || key.includes('gc')) { return $r('sys.symbol.trash'); }
    if (key.includes('sitedata') || key.includes('站点')) { return $r('sys.symbol.worldclock'); }
    if (key.includes('recommend') || key.includes('推荐')) { return $r('sys.symbol.flame'); }
    if (key.includes('plugin') || key.includes('插件')) { return $r('sys.symbol.puzzle'); }
    if (key.includes('mediaserver') || key.includes('媒体服务器') || key.includes('媒体库')) { return $r('sys.symbol.play_round_rectangle'); }
    const p = (item.provider || '').toLowerCase();
    if (p.includes('agent') || p.includes('智能') || p.includes('助手')) { return $r('sys.symbol.ai_edit'); }
    if (p.includes('workflow') || p.includes('工作流')) { return $r('sys.symbol.bolt'); }
    if (p.includes('系统') || p === 'system' || p.length === 0) { return $r('sys.symbol.clock'); }
    return $r('sys.symbol.puzzle');
  }

  private visibleRecentImports(): MpTransferHistoryItem[] {
    return this.recentImports.filter((item: MpTransferHistoryItem) =>
      this.musicEnabled || MoviePilotRepository.allowsMediaType(item.type)
    );
  }

  /** 显示真实的入库月增量；零新增时不把订阅或整理状态当作统计值。 */
  private monthlyBadgeText(delta: number | undefined): string {
    return harmonyText(this.locale, this.getUIContext(), '本月 +%@', this.formatCount(delta));
  }

  /** 给媒体库总数及月增数字分组，避免使用缩写造成读数差异。 */
  private formatCount(value: number | undefined): string {
    const num = Math.max(0, Math.round(value ?? 0));
    return num.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  }

  private isMedalShortLandscape(): boolean {
    return this.windowWidthVp > this.windowHeightVp && this.windowHeightVp > 0 && this.windowHeightVp < 520;
  }

  private resolvedUserAvatarUrl(): string {
    const trimmed = this.userAvatar.trim();
    if (trimmed.length === 0) {
      return '';
    }
    return MoviePilotRepository.shared().resolveImageUrl(trimmed);
  }

  private formattedServerHost(): string {
    const cleaned = this.serverUrl.trim().replace(/^https?:\/\//i, '').replace(/\/+$/, '');
    return cleaned.length > 0 ? cleaned : '未连接服务器';
  }

  @Builder
  userProfileCardBuilder() {
    CinematicPanel({ panelPadding: 16, cornerRadius: 20 }) {
      Row({ space: 14 }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          Stack({ alignContent: Alignment.Center }) {
            if (this.resolvedUserAvatarUrl().length > 0) {
              MpRemoteImage({
                src: this.resolvedUserAvatarUrl(),
                imgWidth: 58,
                imgHeight: 58,
                imgRadius: 29,
                placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
              })
            } else {
              HarmonyEntityLogo({
                kind: 'avatar',
                value: this.userName,
                logoSize: 58,
                cornerRadius: 29
              })
            }
          }
          .width(62)
          .height(62)
          .borderRadius(31)
          .border({
            width: 1.5,
            color: HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '72' : '48'),
            radius: 31
          })

          Column()
            .width(13)
            .height(13)
            .borderRadius(6.5)
            .backgroundColor('#34C759')
            .border({
              width: 2,
              color: HarmonyThemeColors.card(this.isDark),
              radius: 6.5
            })
            .margin({ right: 1, bottom: 1 })
        }

        Column({ space: 6 }) {
          Text(this.userName || 'admin')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(mpPrimaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
            NativeAdaptiveBadge({
              text: this.isSuperuser ? '超级管理员' : '普通成员',
              tintHex: this.isSuperuser ? this.accentHex : '#32ADE6'
            })
            if (this.resourceSearchEnable) {
              NativeAdaptiveBadge({
                text: this.userLevel >= 2 ? '已认证' : '未认证',
                tintHex: this.userLevel >= 2 ? '#34C759' : '#F29B38'
              })
            }
            if (this.community.earnedCount > 0) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.star_circle'))
                  .fontSize(12)
                  .fontColor([this.isDark ? '#E8C678' : '#9E701F'])
                Text(`${this.community.earnedCount} 枚勋章`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isDark ? '#E8C678' : '#9E701F')
                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(12)
                  .fontColor([this.isDark ? '#E8C678' : '#9E701F'])
              }
              .padding({ left: 8, right: 7, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor(HarmonyAppearanceStore.withAlpha('#E8C678', this.isDark ? '24' : '1E'))
              .border({
                width: 0.6,
                color: HarmonyAppearanceStore.withAlpha(this.isDark ? '#E8C678' : '#9E701F', this.isDark ? '44' : '38'),
                radius: 10
              })
              .onClick(() => {
                const earned = this.community.medals.find((m: MpCommunityMedal) => m.earned) ?? this.community.medals[0];
                if (earned) {
                  this.selectedMedal = earned;
                  this.medalFeedback = '';
                  this.showMedalSheet = true;
                }
              })
            }
          }
          .width('100%')

          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.worldclock'))
              .fontSize(13)
              .fontColor([mpSecondaryText(this.isDark)])
            Text(this.formattedServerHost())
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
              .maxLines(1)
              .wordBreak(WordBreak.BREAK_ALL)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
    }
  }

  /** 沿用现有半屏编辑器排列可见模块。 */
  @Builder
  modulesSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: harmonyText(this.locale, this.getUIContext(), this.presentationMode === 'mine' ? '自定义插件卡片' : '自定义监控模块'),
        cancelText: harmonyText(this.locale, this.getUIContext(), '完成'),
        actionText: harmonyText(this.locale, this.getUIContext(), '恢复默认'),
        onCancel: () => { this.showModulesSheet = false; },
        onAction: () => { this.resetDashboardModules(); }
      })
      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.visibleDashboardModules(), (mod: CustomModulePref, idx: number) => {
            CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
              Row({ space: 8 }) {
                Text(mod.id.startsWith('plugin_dashboard:') ? mod.title : harmonyText(this.locale, this.getUIContext(), mod.title))
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
                  .layoutWeight(1)

                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.arrow_up'))
                    .fontSize(15)
                    .fontColor([idx > 0 ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark)])
                }
                .width(40).height(40)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .enabled(idx > 0)
                .opacity(idx > 0 ? 1 : 0.35)
                .accessibilityText('上移模块')
                .onClick(() => this.moveVisibleModule(mod.id, -1))

                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.arrow_down'))
                    .fontSize(15)
                    .fontColor([idx < this.visibleDashboardModules().length - 1 ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark)])
                }
                .width(40).height(40)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .enabled(idx < this.visibleDashboardModules().length - 1)
                .opacity(idx < this.visibleDashboardModules().length - 1 ? 1 : 0.35)
                .accessibilityText('下移模块')
                .onClick(() => this.moveVisibleModule(mod.id, 1))

                Toggle({ type: ToggleType.Switch, isOn: mod.enabled })
                  .selectedColor(this.accentHex)
                  .onChange((v: boolean) => this.toggleModuleById(mod.id, v))
              }.width('100%')
            }
          }, (mod: CustomModulePref, idx: number) => `${idx}_${mod.id}_${mod.title}_${mod.enabled}_${this.resourceSearchEnable}`)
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

  /** 复用原生半屏与胶囊分类，让空分类也能查看更早的原始消息。 */
  @Builder
  messagesSheetBuilder() {
    Column({ space: 10 }) {
      HarmonySheetHeader({
        title: '消息中心',
        cancelText: '关闭',
        actionText: '',
        onCancel: () => { this.showMessagesSheet = false; }
      })

      HarmonyPillTabBar({
        tabs: this.messageTabs(),
        selectedIndex: this.messageTabIndex,
        scrollable: true,
        onSelect: (index: number) => { this.messageTabIndex = index; }
      })

      if (this.msgFeedback.length > 0) {
        Text(this.msgFeedback).fontSize(12).fontColor('#34C759').width('100%')
      }

      Refresh({ refreshing: $$this.refreshingMessages }) {
      Scroll() {
        Column({ space: 10 }) {
          if (this.loadingMessages && this.messages.length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'service',
              singleColumn: true,
              count: 4,
              horizontalPadding: 0,
              bottomPadding: 8
            })
          } else if (this.filteredMessages().length === 0) {
            Text(this.failedMessagePage === 1 ? '暂时无法载入消息中心' :
              this.messagesHaveMore ? '已载入的消息中暂无匹配' : '暂无通知消息')
              .fontSize(13).fontColor(mpSecondaryText(this.isDark)).margin({ top: 24 })
          } else {
            ForEach(this.filteredMessages(), (msg: MpMessageItem) => {
              CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
                Row({ space: 12 }) {
                  if (msg.image.length > 0) {
                    MpRemoteImage({
                      src: msg.image,
                      imgWidth: 54,
                      imgHeight: 76,
                      imgRadius: 10,
                      placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                    })
                  }
                  Column({ space: 4 }) {
                    Row() {
                      Text(msg.title).fontSize(14).fontWeight(FontWeight.Bold)
                        .fontColor(mpPrimaryText(this.isDark)).maxLines(1).layoutWeight(1)
                      if (msg.date.length > 0) {
                        Text(msg.date.substring(0, 16)).fontSize(10).fontColor(mpSecondaryText(this.isDark))
                      }
                    }.width('100%')
                    Text(msg.text).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                      .maxLines(4).lineHeight(18).width('100%')
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                }.width('100%')
              }
            }, (msg: MpMessageItem) => msg.id)
          }
          if (this.loadingMoreMessages) {
            LoadingProgress().width(24).height(24).color(this.accentHex)
          } else if (!this.loadingMessages && (this.messagesHaveMore || this.failedMessagePage > 0)) {
            Button(this.failedMessagePage === 1 ? '刷新失败，重试' :
              this.failedMessagePage > 1 ? '读取失败，重试' : '查看更早消息')
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .fontColor(mpPrimaryText(this.isDark))
              .onClick(() => { this.loadMessages(this.failedMessagePage === 1); })
          }
        }.padding({ bottom: 8 })
      }.align(Alignment.Top).scrollBar(BarState.Off).width('100%').height('100%')
      }
      .onRefreshing(() => {
        this.loadMessages(true).finally(() => {
          if (this.dashboardMounted) { this.refreshingMessages = false; }
        });
      })
      .layoutWeight(1)

      // 交互式回复输入栏（POST /api/v1/message/web）
      Row({ space: 8 }) {
        TextInput({ placeholder: '输入消息或命令（如 /help）…', text: this.replyText })
          .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
          .layoutWeight(1)
          .height(42)
          .fontSize(14)
          .fontColor(mpPrimaryText(this.isDark))
          .placeholderColor(mpSecondaryText(this.isDark))
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .borderRadius(21)
          .onChange((v: string) => { this.replyText = v; })
          .onSubmit(() => { this.handleSendReply(); })

        Button(this.sendingReply ? '发送中' : '发送')
          .height(42)
          .padding({ left: 16, right: 16 })
          .borderRadius(21)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .backgroundColor(this.accentHex)
          .fontColor(Color.White)
          .enabled(!this.sendingReply && this.replyText.trim().length > 0)
          .onClick(() => { this.handleSendReply(); })
      }.width('100%')
    }.padding(20).width('100%').height('100%')
  }

  /** 将勋章英文分类标识映射为本地化中文文案。 */
  private medalCategoryLabel(raw: string): string {
    const key = raw.trim().toLowerCase();
    if (key === 'community') { return '社区'; }
    if (key === 'core') { return '核心'; }
    if (key === 'honor') { return '荣誉'; }
    if (key === 'beta') { return '测试'; }
    if (key === 'event') { return '活动'; }
    return raw;
  }

  @Builder
  medalDetailActionBodyBuilder(medal: MpCommunityMedal) {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        HarmonyMedalTierNameplate({
          tier: medal.tier,
          isTiered: medal.id === 'code' || medal.id === 'plugin',
          compact: false
        })
        NativeAdaptiveBadge({ text: this.medalCategoryLabel(medal.category), tintHex: this.accentHex })
        NativeAdaptiveBadge({
          text: medal.earned ? '已解锁' : '未解锁',
          tintHex: medal.earned ? '#75E6A3' : '#9AA4B2'
        })
        if (medal.worn || this.community.wornMedalId === medal.id) {
          NativeAdaptiveBadge({ text: '当前佩戴', tintHex: this.accentHex, filled: true })
        }
      }.width('100%')

      if (medal.id === 'code' || medal.id === 'plugin') {
        CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
          Column({ space: 10 }) {
            Row() {
              Text('晋升里程碑').fontSize(14).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              Blank()
              Text(medal.earned ? `已达 Tier ${medal.tier}` : '待解锁').fontSize(12).fontColor('#F5C451').fontWeight(FontWeight.Medium)
            }.width('100%')

            Row({ space: 6 }) {
              ForEach([1, 2, 3, 4], (step: number) => {
                Column({ space: 4 }) {
                  Row()
                    .width('100%')
                    .height(6)
                    .borderRadius(3)
                    .backgroundColor((medal.earned && step <= medal.tier) ? '#F5C451' : HarmonyThemeColors.chipFill(this.isDark))
                  Text(`T${step}`)
                    .fontSize(10)
                    .fontWeight((medal.earned && step === medal.tier) ? FontWeight.Bold : FontWeight.Normal)
                    .fontColor((medal.earned && step <= medal.tier) ? '#F5C451' : mpSecondaryText(this.isDark))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Center)
              }, (step: number) => `tier_step_${step}`)
            }.width('100%')
          }.width('100%')
        }
      }

      CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
        Column({ space: 6 }) {
          Text('解锁条件与贡献记录')
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
          Text(medal.criteria || medal.subtitle)
            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).lineHeight(18).width('100%')
          if ((medal.facts ?? []).length > 0) {
            ForEach(medal.facts ?? [], (fact: string, fIdx: number) => {
              Text(`• ${fact}`).fontSize(12).fontColor(mpPrimaryText(this.isDark)).width('100%')
            }, (fact: string, fIdx: number) => `dmf_${fIdx}_${fact}`)
          }
        }.alignItems(HorizontalAlign.Start)
      }

      Button((medal.worn || this.community.wornMedalId === medal.id) ? '取消佩戴' : '佩戴勋章')
        .width('100%').height(44).borderRadius(22)
        .backgroundColor((medal.worn || this.community.wornMedalId === medal.id) ? HarmonyThemeColors.chipFill(this.isDark) : this.accentHex)
        .fontColor((medal.worn || this.community.wornMedalId === medal.id) ? mpPrimaryText(this.isDark) : Color.White)
        .fontWeight(FontWeight.Bold)
        .enabled(!this.medalBusy && medal.earned)
        .opacity(medal.earned ? 1 : 0.45)
        .onClick(async () => {
          if (!this.selectedMedal) { return; }
          const cur = this.selectedMedal;
          const isCurrentlyWorn = cur.worn || this.community.wornMedalId === cur.id;
          const nextWearId = isCurrentlyWorn ? '' : cur.id;
          this.medalBusy = true;
          const ok = await MoviePilotRepository.shared().wearCommunityMedal(nextWearId);
          if (ok) {
            const nextState = await MoviePilotRepository.shared().fetchCommunityMedals();
            this.community = nextState;
            const updated = nextState.medals.find((x: MpCommunityMedal) => x.id === cur.id);
            if (updated) { this.selectedMedal = updated; }
            this.medalFeedback = isCurrentlyWorn ? `已取消佩戴「${cur.title}」` : `已佩戴「${cur.title}」`;
          } else {
            this.medalFeedback = '更新佩戴状态失败，请确认已关联 GitHub 账号';
          }
          this.medalBusy = false;
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  private async refreshSelectedMedalData(): Promise<void> {
    this.medalBusy = true;
    try {
      const nextState = await MoviePilotRepository.shared().refreshCommunityMedals();
      if (!this.dashboardMounted) { return; }
      this.community = nextState;
      const curId = this.selectedMedal ? this.selectedMedal.id : '';
      const refreshed = nextState.medals.find((x: MpCommunityMedal) => x.id === curId);
      if (refreshed) { this.selectedMedal = refreshed; }
      this.medalFeedback = '已同步最新社区勋章数据';
    } finally {
      if (this.dashboardMounted) { this.medalBusy = false; }
    }
  }

  @Builder
  medalShowcaseSheetBuilder() {
    Column({ space: 12 }) {
      if (this.selectedMedal) {
        HarmonySheetHeader({
          title: this.selectedMedal.title,
          cancelText: '关闭',
          actionText: '',
          onCancel: () => { this.showMedalSheet = false; }
        })

        if (this.community.medals.length > 1) {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.community.medals, (m: MpCommunityMedal) => {
                Row({ space: 6 }) {
                  MedalRawfileImage({
                    assetName: m.badgeAsset,
                    imgSize: 22,
                    imgOpacity: m.earned ? 1.0 : 0.35,
                    showSoftDropShadow: false
                  })
                  Text(m.title)
                    .fontSize(12)
                    .fontWeight(this.selectedMedal?.id === m.id ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.selectedMedal?.id === m.id ? Color.White : mpPrimaryText(this.isDark))
                }
                .padding({ left: 8, right: 12, top: 5, bottom: 5 })
                .borderRadius(16)
                .backgroundColor(this.selectedMedal?.id === m.id ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
                .onClick(() => {
                  this.selectedMedal = m;
                  this.medalFeedback = '';
                })
              }, (m: MpCommunityMedal) => `sw_${m.id}_${m.tier}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (this.medalFeedback.length > 0) {
          Text(this.medalFeedback).fontSize(12).fontColor('#34C759').width('100%')
        }

        if (this.isMedalShortLandscape()) {
          Row({ space: 18 }) {
            Scroll() {
              Column() {
                CommunityMedal3DComponent({
                  medalId: this.selectedMedal.id,
                  frontAsset: this.selectedMedal.frontAsset,
                  backAsset: this.selectedMedal.backAsset,
                  title: this.selectedMedal.title,
                  subtitle: this.selectedMedal.subtitle,
                  ownerName: this.community.githubLogin,
                  earnedDate: this.selectedMedal.earnedDate,
                  medalSize: 164
                })
              }
              .padding({ bottom: 12 })
            }
            .align(Alignment.Top)
            .scrollBar(BarState.Off)
            .width(204)
            .height('100%')

            Refresh({ refreshing: $$this.medalBusy }) {
            Scroll() {
              Column({ space: 12 }) {
                this.medalDetailActionBodyBuilder(this.selectedMedal)
              }
              .width('100%')
              .padding({ bottom: 20 })
            }
            .align(Alignment.Top)
            .scrollBar(BarState.Off)
            .width('100%')
            .height('100%')
            }
            .onRefreshing(() => { this.refreshSelectedMedalData(); })
            .layoutWeight(1)
            .height('100%')
          }
          .width('100%')
          .layoutWeight(1)
        } else {
          Refresh({ refreshing: $$this.medalBusy }) {
          Scroll() {
            Column({ space: 14 }) {
              CommunityMedal3DComponent({
                medalId: this.selectedMedal.id,
                frontAsset: this.selectedMedal.frontAsset,
                backAsset: this.selectedMedal.backAsset,
                title: this.selectedMedal.title,
                subtitle: this.selectedMedal.subtitle,
                ownerName: this.community.githubLogin,
                earnedDate: this.selectedMedal.earnedDate,
                medalSize: 240
              })

              this.medalDetailActionBodyBuilder(this.selectedMedal)
            }
            .alignItems(HorizontalAlign.Center)
            .padding({ bottom: 24 })
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .width('100%')
          .height('100%')
          }
          .onRefreshing(() => { this.refreshSelectedMedalData(); })
          .layoutWeight(1)
          .width('100%')
        }
      }
    }
    .padding(20)
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
  }

  /** 单方向保留最近有效值，只有失败或陈旧时才显示说明。 */
  @Builder
  rateTile(label: string, arrow: string, value: number | undefined, status: string, color: string) {
    Column({ space: 4 }) {
      Text(arrow + (value === undefined ? '—' : formatSpeed(value)))
        .fontSize(15).fontWeight(FontWeight.Bold).fontColor(color).maxLines(1).minFontSize(11).maxFontSize(15)
      Text(label).fontSize(11).fontColor(mpSecondaryText(this.isDark))
      if (status.length > 0) { Text(status).fontSize(10).fontColor('#F29B38') }
    }
    .layoutWeight(1).padding(12).borderRadius(14).backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).alignItems(HorizontalAlign.Start)
  }

  /** 在当前策略和权限范围内绘制已启用模块。 */
  @Builder
  renderDashboardModule(modId: string) {
    if (modId === 'diagnostics') {
      Column({ space: 10 }) {
        Text(this.t('系统诊断'))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(mpPrimaryText(this.isDark))
          .width('100%')

        Grid() {
          ForEach(HARMONY_DIAG_TOOL_TILES, (tool: SystemDiagToolItem) => {
            GridItem() {
              Column() {
                CinematicPanel({ panelPadding: 10, cornerRadius: 18, interactive: true }) {
                  Column({ space: 8 }) {
                    SymbolGlyph($r(tool.symbolName))
                      .fontSize(22)
                      .fontColor([mpPrimaryText(this.isDark)])
                    Text(this.t(tool.title))
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .width('100%')
                  .height(62)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(HorizontalAlign.Center)
                }
              }
              .width('100%')
              .onClick(() => this.onOpenShortcutRoute(tool.routeId))
            }
          }, (tool: SystemDiagToolItem) => tool.routeId)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr')
        .columnsGap(10)
        .rowsGap(10)
        .width('100%')
      }.width('100%')
    } else if (modId === 'media_stats') {
      Column({ space: 12 }) {
        Text(harmonyText(this.locale, this.getUIContext(), '媒体库统计')).fontSize(18).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
        Grid() {
          GridItem() {
            CinematicPanel({ panelPadding: 15, cornerRadius: 18 }) {
              Column({ space: 6 }) {
                Row() {
                  Text(this.formatCount(this.stats.movieCount))
                    .fontSize(26).minFontSize(15).maxFontSize(26).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    .fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph($r('sys.symbol.film')).fontSize(16).fontColor(['#F29B38'])
                  }
                  .width(30).height(30).borderRadius(10)
                  .backgroundColor(HarmonyAppearanceStore.withAlpha('#F29B38', this.isDark ? '26' : '18'))
                }.width('100%')
                Text(harmonyText(this.locale, this.getUIContext(), '电影')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                NativeAdaptiveBadge({ text: this.monthlyBadgeText(this.stats.movieMonthly), tintHex: '#F29B38' })
              }.alignItems(HorizontalAlign.Start)
            }
          }
          GridItem() {
            CinematicPanel({ panelPadding: 15, cornerRadius: 18 }) {
              Column({ space: 6 }) {
                Row() {
                  Text(this.formatCount(this.stats.tvCount))
                    .fontSize(26).minFontSize(15).maxFontSize(26).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    .fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph($r('sys.symbol.play_circle_fill')).fontSize(16).fontColor([this.accentHex])
                  }
                  .width(30).height(30).borderRadius(10)
                  .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '26' : '18'))
                }.width('100%')
                Text(harmonyText(this.locale, this.getUIContext(), '电视剧')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                NativeAdaptiveBadge({ text: this.monthlyBadgeText(this.stats.tvMonthly), tintHex: this.accentHex })
              }.alignItems(HorizontalAlign.Start)
            }
          }
          GridItem() {
            CinematicPanel({ panelPadding: 15, cornerRadius: 18 }) {
              Column({ space: 6 }) {
                Row() {
                  Text(this.formatCount(this.stats.episodeCount))
                    .fontSize(26).minFontSize(15).maxFontSize(26).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    .fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph($r('sys.symbol.bookmark')).fontSize(16).fontColor(['#26B8A8'])
                  }
                  .width(30).height(30).borderRadius(10)
                  .backgroundColor(HarmonyAppearanceStore.withAlpha('#26B8A8', this.isDark ? '26' : '18'))
                }.width('100%')
                Text(harmonyText(this.locale, this.getUIContext(), '剧集单集')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                NativeAdaptiveBadge({ text: this.monthlyBadgeText(this.stats.episodeMonthly), tintHex: '#26B8A8' })
              }.alignItems(HorizontalAlign.Start)
            }
          }
          if (this.musicEnabled) {
            GridItem() {
              CinematicPanel({ panelPadding: 15, cornerRadius: 18 }) {
                Column({ space: 6 }) {
                  Row() {
                    Text(this.formatCount(this.stats.musicCount))
                      .fontSize(26).minFontSize(15).maxFontSize(26).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      .fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph($r('sys.symbol.music_fill')).fontSize(16).fontColor(['#EE6896'])
                    }
                    .width(30).height(30).borderRadius(10)
                    .backgroundColor(HarmonyAppearanceStore.withAlpha('#EE6896', this.isDark ? '26' : '18'))
                  }.width('100%')
                  Text(harmonyText(this.locale, this.getUIContext(), '音乐')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                  NativeAdaptiveBadge({ text: this.monthlyBadgeText(this.stats.musicMonthly), tintHex: '#EE6896' })
                }.alignItems(HorizontalAlign.Start)
              }
            }
          }
        }
        .columnsTemplate(
          HarmonyAdaptiveLayout.contentWidthVp(
            this.windowWidthVp,
            0,
            0,
            HarmonyAdaptiveLayout.shouldUseSideNavRail(this.windowWidthVp, this.windowHeightVp)
          ) >= 680 ? '1fr 1fr 1fr 1fr' : '1fr 1fr'
        )
        .columnsGap(12)
        .rowsGap(12)
        .width('100%')
      }
    } else if (modId === 'storage') {
      Column({ space: 10 }) {
        Text('存储空间').fontSize(18).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
        CinematicPanel({ panelPadding: 16, cornerRadius: 18 }) {
          Row({ space: 18 }) {
            Stack() {
              Progress({ value: this.storageRatioPercent(), total: 100, type: ProgressType.Ring })
                .width(86).height(86).color(this.accentHex).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .style({ strokeWidth: 9 })
              Text(`${this.storageRatioPercent().toFixed(1)}%`).fontSize(14).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
            }
            Column({ space: 4 }) {
              Text(`${formatByteSize(this.stats.storageUsedBytes)} / ${formatByteSize(this.stats.storageTotalBytes)}`)
                .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              Text('已用 / 总容量').fontSize(12).fontColor(mpSecondaryText(this.isDark))
              Text(`剩余 ${formatByteSize(Math.max(0, this.stats.storageTotalBytes - this.stats.storageUsedBytes))}`)
                .fontSize(13).fontColor(GeneratedDesignTokens.semanticColor('success', this.isDark))
            }.alignItems(HorizontalAlign.Start)
          }.width('100%')
        }
      }
    } else if (modId === 'downloader' && this.resourceSearchEnable && this.canDownload) {
      Column({ space: 10 }) {
        Text('下载器').fontSize(18).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
        CinematicPanel({ panelPadding: 16, cornerRadius: 18 }) {
          Column({ space: 10 }) {
            Row({ space: 12 }) {
              this.rateTile('实时下载', '↓ ', this.rates.down, this.rates.downStatus, '#34C759')
              this.rateTile('实时上传', '↑ ', this.rates.up, this.rates.upStatus, this.accentHex)
            }
            if (this.rates.downloaded !== undefined || this.rates.uploaded !== undefined) {
              Text('累计下载 ' + (this.rates.downloaded === undefined ? '—' : formatByteSize(this.rates.downloaded)) +
                ' · 累计上传 ' + (this.rates.uploaded === undefined ? '—' : formatByteSize(this.rates.uploaded)))
                .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
            }
          }
        }
      }
    } else if (modId === 'medals' && this.community.medals.length > 0) {
      NativeCommunityMedalsWidget({
        githubLogin: this.community.githubLogin,
        earnedCount: this.community.earnedCount,
        totalCount: this.community.totalCount,
        wornMedalId: this.community.wornMedalId ?? '',
        medals: this.community.medals,
        onSelectMedal: (m: MpCommunityMedal) => {
          this.selectedMedal = m;
          this.medalFeedback = '';
          this.showMedalSheet = true;
        }
      })
    } else if (modId === 'memory') {
      Column({ space: 10 }) {
        Text('内存占用').fontSize(18).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
        CinematicPanel({ panelPadding: 16, cornerRadius: 18 }) {
          Column({ space: 8 }) {
            Row() {
              Text('服务端内存').fontSize(14).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
              Text(`${formatByteSize(this.stats.memoryUsedBytes)} · ${this.stats.memoryPercent.toFixed(1)}%`)
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
            }.width('100%')
            Progress({ value: Math.min(100, Math.max(0, this.stats.memoryPercent)), total: 100, type: ProgressType.Linear })
              .color(this.accentHex)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          }
        }
      }
    } else if (modId === 'recent') {
      Column({ space: 10 }) {
        Row() {
          Text('最近入库').fontSize(18).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
          Blank()
          Text(this.visibleRecentImports().length === 0 ? '暂无记录' : `${this.visibleRecentImports().length} 条`)
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
        }.width('100%')

        if (this.visibleRecentImports().length === 0) {
          CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.folder')).fontSize(16).fontColor([mpSecondaryText(this.isDark)])
              Text('近期暂无整理入库记录').fontSize(13).fontColor(mpSecondaryText(this.isDark))
            }.width('100%')
          }
        } else {
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              ForEach(this.visibleRecentImports(), (it: MpTransferHistoryItem, idx: number) => {
                Row({ space: 12 }) {
                  MpRemoteImage({
                    src: it.posterUrl,
                    imgWidth: 36,
                    imgHeight: 50,
                    imgRadius: 7,
                    placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
                  })

                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text(it.year.length > 0 ? `${it.title} (${it.year})` : it.title)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(mpPrimaryText(this.isDark))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                    }.width('100%')

                    Row({ space: 6 }) {
                      if ((it.seasons + it.episodes).trim().length > 0) {
                        NativeAdaptiveBadge({
                          text: `${it.seasons}${it.seasons && it.episodes ? ' ' : ''}${it.episodes}`.trim(),
                          tintHex: this.accentHex
                        })
                      }
                      if (it.mode.length > 0) {
                        Text(this.transferModeLabel(it.mode))
                          .fontSize(11)
                          .fontWeight(FontWeight.Medium)
                          .fontColor('#32ADE6')
                      }
                      if (it.date.length > 0) {
                        Text(it.date)
                          .fontSize(11)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  NativeAdaptiveBadge({
                    text: it.status ? '已入库' : '失败',
                    tintHex: it.status ? '#34C759' : '#FF453A'
                  })

                  if (this.recentImportCanOpenDetail(it)) {
                    SymbolGlyph($r('sys.symbol.chevron_forward'))
                      .fontSize(13)
                      .fontColor([mpMutedText(this.isDark)])
                  }
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .alignItems(VerticalAlign.Center)
                .onClick(() => {
                  if (this.recentImportCanOpenDetail(it)) {
                    this.openRecentImportMedia(it);
                  }
                })

                if (idx < this.visibleRecentImports().length - 1) {
                  HarmonyFormDivider({ indent: 14 })
                }
              }, (it: MpTransferHistoryItem) => `dash_rec_${it.id}_${it.date}`)
            }.width('100%')
          }
        }
      }
    } else if (modId === 'transfer_trend' && this.stats.transferCounts.length > 0) {
      Column({ space: 10 }) {
        Text('整理趋势').fontSize(18).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
        CinematicPanel({ panelPadding: 16, cornerRadius: 18 }) {
          Row({ space: 8 }) {
            ForEach(this.stats.transferCounts, (count: number, idx: number) => {
              Column({ space: 4 }) {
                Text(`${count}`).fontSize(10).fontColor(mpSecondaryText(this.isDark))
                Column()
                  .width(20)
                  .height(Math.max(8, Math.round((count / this.maxTransfer()) * 84)))
                  .borderRadius(6)
                  .linearGradient({ angle: 180, colors: [[this.accentHex, 0], [HarmonyAppearanceStore.withAlpha(this.accentHex, '55'), 1]] })
                Text(`D${idx + 1}`).fontSize(10).fontColor(mpSecondaryText(this.isDark))
              }
              .layoutWeight(1)
              .justifyContent(FlexAlign.End)
              .height(120)
            })
          }.width('100%')
        }
      }
    } else if (modId === 'schedules') {
      Column({ space: 10 }) {
        Row() {
          Text('后台服务').fontSize(18).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
          Blank()
          Text(`${this.schedulers.length > 0 ? this.schedulers.length : this.stats.scheduleCount} 项`)
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
        }.width('100%')

        if (this.schedulers.length === 0) {
          Column() {
            CinematicPanel({ panelPadding: 14, cornerRadius: 18, interactive: true }) {
              Row({ space: 10 }) {
                SymbolGlyph(this.stats.scheduleCount > 0 ? $r('sys.symbol.clock') : $r('sys.symbol.checkmark_circle'))
                  .fontSize(18)
                  .fontColor([this.stats.scheduleCount > 0 ? this.accentHex : mpSecondaryText(this.isDark)])
                Text(this.stats.scheduleCount > 0 ? `当前共有 ${this.stats.scheduleCount} 项后台定时服务` : '暂时没有后台服务')
                  .fontSize(14).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(13).fontColor([mpMutedText(this.isDark)])
              }.width('100%')
            }
          }
          .width('100%')
          .onClick(() => this.onOpenShortcutRoute('diag_schedulers'))
        } else {
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              ForEach(
                this.schedulersExpanded ? this.sortedSchedulers() : this.sortedSchedulers().slice(0, 4),
                (svc: MpSchedulerItem, idx: number) => {
                  Row({ space: 12 }) {
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph(this.schedulerCategorySymbol(svc))
                        .fontSize(18)
                        .fontColor([this.schedulerCategoryTint(svc)])
                    }
                    .width(26)
                    .height(26)

                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text((svc.nameI18n && svc.nameI18n.length > 0) ? svc.nameI18n : (svc.name || '后台服务'))
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(mpPrimaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .constraintSize({ maxWidth: '72%' })
                        if (this.schedulerProviderBadge(svc).length > 0) {
                          NativeAdaptiveBadge({
                            text: this.schedulerProviderBadge(svc),
                            tintHex: this.schedulerCategoryTint(svc)
                          })
                        }
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      Text(
                        svc.isRunning
                          ? (svc.progressTextI18n || svc.progressText || svc.statusI18n || svc.status || '正在运行')
                          : (svc.nextRunI18n || svc.nextRun || svc.statusI18n || svc.status || '等待下次运行')
                      )
                        .fontSize(12)
                        .fontColor(svc.isRunning ? '#34C759' : mpSecondaryText(this.isDark))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })

                      if (svc.isRunning && svc.progressEnable && (svc.progress ?? 0) > 0) {
                        Stack({ alignContent: Alignment.Start }) {
                          Row().width('100%').height(3).borderRadius(1.5).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                          Row().width(`${Math.min(100, Math.max(0, svc.progress ?? 0))}%`).height(3).borderRadius(1.5).backgroundColor(this.accentHex)
                        }.width('100%').height(3).margin({ top: 2 })
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                  .alignItems(VerticalAlign.Center)
                  .onClick(() => this.onOpenShortcutRoute('diag_schedulers'))

                  if (idx < (this.schedulersExpanded ? this.sortedSchedulers().length : Math.min(4, this.sortedSchedulers().length)) - 1) {
                    HarmonyFormDivider({ indent: 14 })
                  }
                },
                (svc: MpSchedulerItem) => `dash_svc_${svc.id}_${svc.name}_${svc.isRunning}_${svc.nextRun}`
              )

              if (this.schedulers.length > 4) {
                HarmonyFormDivider({ indent: 14 })
                Row({ space: 6 }) {
                  Text(this.schedulersExpanded ? '收起' : `展开全部 ${this.schedulers.length} 项`)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.accentHex)
                  SymbolGlyph(this.schedulersExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                    .fontSize(12)
                    .fontColor([this.accentHex])
                }
                .width('100%')
                .height(44)
                .justifyContent(FlexAlign.Center)
                .onClick(() => {
                  this.schedulersExpanded = !this.schedulersExpanded;
                })
              }
            }.width('100%')
          }
        }
      }
    }
  }

  /** 在「我的」主页面展示插件卡片：分组标题与页面内其他功能组完全一致，无冗余角标。 */
  @Builder
  private pluginCardView(card: DashboardPluginCard) {
    if (card.showBorder) {
      Column({ space: 8 }) {
        Text(card.title || card.name)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpSecondaryText(this.isDark))
          .padding({ left: 6 })
          .width('100%')
        CinematicPanel({ panelPadding: 14, cornerRadius: 22 }) {
          Column({ space: 8 }) {
            if (card.subtitle.length > 0) {
              Text(card.subtitle).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
            }
            NativePluginDataBlocksView({ blocks: card.blocks })
          }.width('100%')
        }
      }.width('100%')
    } else {
      NativePluginDataBlocksView({ blocks: card.blocks })
    }
  }

  private t(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  private contentWidthVp(): number {
    return HarmonyAdaptiveLayout.contentWidthVp(
      this.windowWidthVp,
      this.safeLeftVp,
      this.safeRightVp,
      HarmonyAdaptiveLayout.shouldUseSideNavRail(this.windowWidthVp, this.windowHeightVp)
    );
  }

  private minePipelineEntries(): MinePipelineCardEntry[] {
    const items: MinePipelineCardEntry[] = [];
    const neutralDot = this.isDark ? '#78FFFFFF' : '#783C3C43';
    if (this.canDownload && this.resourceSearchEnable) {
      const dl: number = this.rates.down ?? this.stats.downloadSpeed;
      const ul: number = this.rates.up ?? this.stats.uploadSpeed;
      const hasRate = dl > 0 || ul > 0;
      const statusText = dl > 0 ? `↓ ${formatSpeed(dl)}` : (ul > 0 ? `↑ ${formatSpeed(ul)}` : this.t('空闲'));
      items.push({
        id: 'downloads',
        routeId: 'downloads',
        title: this.t('下载管理'),
        statusText,
        statusDotHex: hasRate ? '#34C759' : neutralDot,
        symbolName: 'sys.symbol.arrow_down_circle',
        tintHex: '#38BDF8'
      });
    }
    if (this.canHistory) {
      let sum = 0;
      for (let i = 0; i < this.stats.transferCounts.length; i++) { sum += this.stats.transferCounts[i]; }
      const statusText = sum > 0 ? this.t('近 7 天 %d 项', sum) : this.t('暂无记录');
      items.push({
        id: 'history',
        routeId: 'history',
        title: this.t('整理历史'),
        statusText,
        statusDotHex: sum > 0 ? '#34C759' : neutralDot,
        symbolName: 'sys.symbol.clock',
        tintHex: '#34D399'
      });
    }
    if (this.canFiles || this.canManage) {
      const hasStorage = this.stats.storageTotalBytes > 0;
      const pct = hasStorage
        ? Math.min(100, Math.max(0, Math.round((this.stats.storageUsedBytes / this.stats.storageTotalBytes) * 100)))
        : -1;
      const freeText = hasStorage
        ? formatByteSize(Math.max(0, this.stats.storageTotalBytes - this.stats.storageUsedBytes))
        : '';
      const statusText = hasStorage ? this.t('剩 %@', freeText) : this.t('浏览存储');
      const statusDotHex = !hasStorage ? neutralDot : (pct >= 90 ? '#FF9F0A' : '#34C759');
      items.push({
        id: 'files',
        routeId: 'files',
        title: this.t('文件管理'),
        statusText,
        statusDotHex,
        symbolName: 'sys.symbol.folder_fill',
        tintHex: '#F59E0B'
      });
    }
    if (this.canSearchResources && this.resourceSearchEnable) {
      const hasSites = this.activeSitesCount > 0;
      const statusText = hasSites ? this.t('%d 站可用', this.activeSitesCount) : this.t('多站检索');
      items.push({
        id: 'resources',
        routeId: 'resources',
        title: this.t('站点资源'),
        statusText,
        statusDotHex: hasSites ? '#34C759' : neutralDot,
        symbolName: 'sys.symbol.magnifyingglass',
        tintHex: '#A855F7'
      });
    }
    return items;
  }

  private mineOperationEntries(): MineOpRowEntry[] {
    const items: MineOpRowEntry[] = [];
    const repo = MoviePilotRepository.shared();
    const canSites = this.resourceSearchEnable && (this.isSuperuser || repo.canManageSites(repo.settingsSessionGeneration()));
    if (canSites) {
      const sub = this.activeSitesCount > 0 ? this.t('%d 启用', this.activeSitesCount) : this.t('索引与流量');
      items.push({ id: 'sites', routeId: 'sites', title: this.t('站点管理'), subtitle: sub, symbolName: 'sys.symbol.worldclock' });
    }
    if (this.isSuperuser) {
      items.push({ id: 'plugins', routeId: 'plugins', title: this.t('插件中心'), subtitle: this.t('已安装 · 市场'), symbolName: 'sys.symbol.puzzle' });
    }
    if (this.canWorkflows || this.canManage) {
      items.push({ id: 'workflows', routeId: 'workflows', title: this.t('工作流'), subtitle: this.t('节点自动化'), symbolName: 'sys.symbol.share' });
    }
    if (this.isSuperuser) {
      items.push({
        id: 'words_rules',
        routeId: 'diag_words',
        title: this.t('词表与识别'),
        subtitle: this.t('词表 · 规则验证'),
        symbolName: 'sys.symbol.bookmark'
      });
      const sub = this.pendingAuthCount > 0
        ? this.t('%d 待审批', this.pendingAuthCount)
        : (this.usersCount > 0 ? this.t('%d 位成员', this.usersCount) : this.t('账号与渠道授权'));
      items.push({ id: 'members', routeId: 'members_auth', title: this.t('成员与授权'), subtitle: sub, symbolName: 'sys.symbol.person_2' });
    } else {
      items.push({
        id: 'members',
        routeId: 'members_auth',
        title: this.t('渠道授权'),
        subtitle: this.t('通知与互动通道'),
        symbolName: 'sys.symbol.person_2'
      });
    }
    return items;
  }

  private mineMonitorSummarySubtitle(): string {
    const parts: string[] = [];
    if (this.stats.memoryPercent > 0) {
      parts.push(`${this.t('内存')} ${Math.round(this.stats.memoryPercent)}%`);
    }
    const svcCount = this.schedulers.length > 0 ? this.schedulers.length : this.stats.scheduleCount;
    if (svcCount > 0) {
      parts.push(this.t('%d 项服务', svcCount));
    }
    return parts.length > 0 ? parts.join(' · ') : this.t('主机遥测与排障工具');
  }

  private canSplitMineOpsAndMonitor(): boolean {
    return HarmonyAdaptiveLayout.isWideTwoPane(this.contentWidthVp(), this.windowHeightVp) &&
      this.mineOperationEntries().length > 0 &&
      this.isSuperuser;
  }

  @Builder
  private mineLibrarySummaryStripBuilder() {
    if (this.canLibrary) {
      Column() {
        CinematicPanel({ panelPadding: 14, cornerRadius: 20, interactive: true }) {
          Row() {
            Column({ space: 2 }) {
              Text(this.formatCount(this.stats.movieCount)).fontSize(16).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              Row({ space: 3 }) {
                Text(this.t('电影')).fontSize(11).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                if ((this.stats.movieMonthly ?? 0) > 0) {
                  Text(`+${this.formatCount(this.stats.movieMonthly ?? 0)}`).fontSize(11).fontWeight(FontWeight.Medium).fontColor('#F29B38')
                }
              }
            }.layoutWeight(1)

            Column().width(0.7).height(26).backgroundColor(HarmonyThemeColors.divider(this.isDark))

            Column({ space: 2 }) {
              Text(this.formatCount(this.stats.tvCount)).fontSize(16).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              Row({ space: 3 }) {
                Text(this.t('剧集')).fontSize(11).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                if ((this.stats.tvMonthly ?? 0) > 0) {
                  Text(`+${this.formatCount(this.stats.tvMonthly ?? 0)}`).fontSize(11).fontWeight(FontWeight.Medium).fontColor(this.accentHex)
                }
              }
            }.layoutWeight(1)

            Column().width(0.7).height(26).backgroundColor(HarmonyThemeColors.divider(this.isDark))

            Column({ space: 2 }) {
              Text(this.formatCount(this.stats.episodeCount)).fontSize(16).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              Row({ space: 3 }) {
                Text(this.t('单集')).fontSize(11).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                if ((this.stats.episodeMonthly ?? 0) > 0) {
                  Text(`+${this.formatCount(this.stats.episodeMonthly ?? 0)}`).fontSize(11).fontWeight(FontWeight.Medium).fontColor('#26B8A8')
                }
              }
            }.layoutWeight(1)

            if (this.musicEnabled) {
              Column().width(0.7).height(26).backgroundColor(HarmonyThemeColors.divider(this.isDark))
              Column({ space: 2 }) {
                Text(this.formatCount(this.stats.musicCount ?? 0)).fontSize(16).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                Row({ space: 3 }) {
                  Text(this.t('音乐')).fontSize(11).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                  if ((this.stats.musicMonthly ?? 0) > 0) {
                    Text(`+${this.formatCount(this.stats.musicMonthly ?? 0)}`).fontSize(11).fontWeight(FontWeight.Medium).fontColor('#EE6896')
                  }
                }
              }.layoutWeight(1)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .onClick(() => this.onOpenLibraryTab())
    }
  }

  /** 紧凑横版 Bento 状态卡片：无冗余框体与右箭头，成形图标配粗标题与圆点单行状态。 */
  @Builder
  private minePipelineHorizontalCardBuilder(entry: MinePipelineCardEntry) {
    Column() {
      CinematicPanel({ panelPadding: 14, cornerRadius: 20, interactive: true }) {
        Row({ space: 12 }) {
          SymbolGlyph($r(entry.symbolName))
            .fontSize(26)
            .fontColor([entry.tintHex])

          Column({ space: 4 }) {
            Text(entry.title)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
            Row({ space: 6 }) {
              Circle()
                .width(8)
                .height(8)
                .fill(entry.statusDotHex)
              Text(entry.statusText)
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .constraintSize({ minHeight: 44 })
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    .onClick(() => this.onOpenShortcutRoute(entry.routeId))
  }

  /** 紧凑精炼的 Bento 状态磁贴：左上成形图标 + 紧凑间距 + 左下粗标题与圆点单行状态。 */
  @Builder
  private minePipelineCompactCardBuilder(entry: MinePipelineCardEntry) {
    Column() {
      CinematicPanel({ panelPadding: 14, cornerRadius: 20, interactive: true }) {
        Column({ space: 10 }) {
          SymbolGlyph($r(entry.symbolName))
            .fontSize(26)
            .fontColor([entry.tintHex])
          Column({ space: 4 }) {
            Text(entry.title)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
            Row({ space: 6 }) {
              Circle()
                .width(8)
                .height(8)
                .fill(entry.statusDotHex)
              Text(entry.statusText)
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
        }
        .width('100%')
        .constraintSize({ minHeight: 74 })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .layoutWeight(1)
    .onClick(() => this.onOpenShortcutRoute(entry.routeId))
  }

  private minePipelineSlice(start: number, end: number): MinePipelineCardEntry[] {
    return this.minePipelineEntries().slice(start, end);
  }

  private minePipelineCardKey(entry: MinePipelineCardEntry): string {
    return `pipe_${entry.id}_${entry.statusText}_${entry.statusDotHex}`;
  }

  @Builder
  private minePipelineSectionBuilder() {
    if (this.minePipelineEntries().length > 0) {
      Column({ space: 8 }) {
        Text(this.t('资源整理'))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpSecondaryText(this.isDark))
          .padding({ left: 6 })
          .width('100%')

        if (this.minePipelineEntries().length === 1) {
          ForEach(this.minePipelineSlice(0, 1), (entry: MinePipelineCardEntry) => {
            this.minePipelineHorizontalCardBuilder(entry)
          }, (entry: MinePipelineCardEntry) => this.minePipelineCardKey(entry))
        } else if (this.minePipelineEntries().length === 2) {
          Row({ space: 10 }) {
            ForEach(this.minePipelineSlice(0, 2), (entry: MinePipelineCardEntry) => {
              this.minePipelineCompactCardBuilder(entry)
            }, (entry: MinePipelineCardEntry) => this.minePipelineCardKey(entry))
          }.width('100%')
        } else if (this.minePipelineEntries().length === 3) {
          if (this.contentWidthVp() >= 660) {
            Row({ space: 10 }) {
              ForEach(this.minePipelineSlice(0, 3), (entry: MinePipelineCardEntry) => {
                this.minePipelineCompactCardBuilder(entry)
              }, (entry: MinePipelineCardEntry) => this.minePipelineCardKey(entry))
            }.width('100%')
          } else {
            Column({ space: 10 }) {
              ForEach(this.minePipelineSlice(0, 1), (entry: MinePipelineCardEntry) => {
                this.minePipelineHorizontalCardBuilder(entry)
              }, (entry: MinePipelineCardEntry) => this.minePipelineCardKey(entry))
              Row({ space: 10 }) {
                ForEach(this.minePipelineSlice(1, 3), (entry: MinePipelineCardEntry) => {
                  this.minePipelineCompactCardBuilder(entry)
                }, (entry: MinePipelineCardEntry) => this.minePipelineCardKey(entry))
              }.width('100%')
            }.width('100%')
          }
        } else {
          if (this.contentWidthVp() >= 820) {
            Row({ space: 10 }) {
              ForEach(this.minePipelineSlice(0, 4), (entry: MinePipelineCardEntry) => {
                this.minePipelineCompactCardBuilder(entry)
              }, (entry: MinePipelineCardEntry) => this.minePipelineCardKey(entry))
            }.width('100%')
          } else {
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                ForEach(this.minePipelineSlice(0, 2), (entry: MinePipelineCardEntry) => {
                  this.minePipelineCompactCardBuilder(entry)
                }, (entry: MinePipelineCardEntry) => this.minePipelineCardKey(entry))
              }.width('100%')
              Row({ space: 10 }) {
                ForEach(this.minePipelineSlice(2, 4), (entry: MinePipelineCardEntry) => {
                  this.minePipelineCompactCardBuilder(entry)
                }, (entry: MinePipelineCardEntry) => this.minePipelineCardKey(entry))
              }.width('100%')
            }.width('100%')
          }
        }
      }.width('100%')
    }
  }

  /** 无参读取最新状态列表，避免 ArkUI 值传递 @Builder 冻结初始占位副标题。 */
  @Builder
  private mineOperationSectionBuilder() {
    if (this.mineOperationEntries().length > 0) {
      Column({ space: 8 }) {
        Text(this.t('管理与扩展'))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpSecondaryText(this.isDark))
          .padding({ left: 6 })
          .width('100%')

        CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
          Column() {
            ForEach(this.mineOperationEntries(), (item: MineOpRowEntry, idx: number) => {
              if (idx > 0) {
                HarmonyFormDivider({ indent: 52 })
              }
              Row({ space: 14 }) {
                SymbolGlyph($r(item.symbolName))
                  .fontSize(19)
                  .fontColor([mpPrimaryText(this.isDark)])
                  .width(22)
                Text(item.title)
                  .fontSize(15)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1)
                  .layoutWeight(1)
                if (item.subtitle.length > 0) {
                  if (item.id === 'members' && this.pendingAuthCount > 0) {
                    NativeAdaptiveBadge({ text: item.subtitle, tintHex: '#FF9500' })
                  } else {
                    Text(item.subtitle)
                      .fontSize(13)
                      .fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1)
                  }
                }
                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(13)
                  .fontColor([mpMutedText(this.isDark)])
              }
              .width('100%')
              .height(54)
              .padding({ left: 16, right: 16 })
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                if (item.routeId === '__messages__') {
                  this.openMessagesSheet();
                } else {
                  this.onOpenShortcutRoute(item.routeId);
                }
              })
            }, (item: MineOpRowEntry) => `mop_${item.id}_${item.subtitle}_${this.pendingAuthCount}`)
          }.width('100%')
        }
      }.width('100%')
    }
  }

  @Builder
  private mineSystemMonitorCardBuilder() {
    Column({ space: 8 }) {
      Text(this.t('系统监控'))
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(mpSecondaryText(this.isDark))
        .padding({ left: 6 })
        .width('100%')

      Column() {
        CinematicPanel({ panelPadding: 16, cornerRadius: 22, interactive: true }) {
          Row({ space: 12 }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.checkmark_shield')).fontSize(20).fontColor([this.accentHex])
            }
            .width(40)
            .height(40)
            .borderRadius(12)
            .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2E' : '1E'))

            Column({ space: 2 }) {
              Text(this.t('系统监控与诊断')).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).maxLines(1)
              Text(this.mineMonitorSummarySubtitle()).fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(14).fontColor([mpMutedText(this.isDark)])
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .onClick(() => this.onOpenShortcutRoute('system_monitor'))
    }.width('100%')
  }

  @Builder
  private systemHostTelemetryCardsBuilder() {
    Column({ space: 10 }) {
      Text(this.t('主机实时遥测'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(mpPrimaryText(this.isDark))
        .width('100%')

      Row({ space: 10 }) {
        Column() {
          CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
            Column({ space: 8 }) {
              Row() {
                Text('CPU').fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                Text(`${this.sysMetrics.cpuPercent.toFixed(1)}%`)
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              }.width('100%')
              Progress({ value: Math.min(100, Math.max(0, this.sysMetrics.cpuPercent)), total: 100, type: ProgressType.Linear })
                .color(this.sysMetrics.cpuPercent >= 85 ? '#FF453A' : this.accentHex)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            }.width('100%')
          }
        }
        .layoutWeight(1)

        Column() {
          CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
            Column({ space: 6 }) {
              Text(this.t('实时网络')).fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
              Row({ space: 8 }) {
                Text(`↓ ${formatSpeed(this.sysMetrics.networkDownBytesPerSec)}`)
                  .fontSize(12).fontWeight(FontWeight.Bold).fontColor('#34C759').maxLines(1)
                Text(`↑ ${formatSpeed(this.sysMetrics.networkUpBytesPerSec)}`)
                  .fontSize(12).fontWeight(FontWeight.Bold).fontColor(this.accentHex).maxLines(1)
              }.width('100%')
            }.width('100%')
          }
        }
        .layoutWeight(1)
      }.width('100%')

      CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
        Row({ space: 12 }) {
          Column({ space: 3 }) {
            Text(this.t('系统信息')).fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
            Text(this.sysVersion.length > 0 ? `MoviePilot ${this.sysVersion}` : 'MoviePilot Server')
              .fontSize(14).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)

          if (this.sysTimezone.length > 0) {
            NativeAdaptiveBadge({ text: this.sysTimezone, tintHex: this.accentHex })
          }
        }.width('100%').alignItems(VerticalAlign.Center)
      }
    }.width('100%')
  }

  /** 组合「我的」精简枢纽或独立「系统监控与诊断」页面。 */
  build() {
    Column() {
      if (this.presentationMode === 'mine') {
        HarmonyPageHeader({
          contentMaxWidth: HarmonyAdaptiveLayout.DASHBOARD_MAX_WIDTH_VP,
          title: this.t('我的'),
          secondarySymbol: 'sys.symbol.bell',
          secondaryAccessibility: this.t('消息中心'),
          onSecondaryClick: () => { this.openMessagesSheet(); },
          primarySymbol: 'sys.symbol.gearshape',
          primaryAccessibility: this.t('设置'),
          onPrimaryClick: () => { this.onOpenShortcutRoute('settings'); }
        })
      } else {
        HarmonyPageHeader({
          contentMaxWidth: HarmonyAdaptiveLayout.DASHBOARD_MAX_WIDTH_VP,
          title: this.t('系统监控与诊断'),
          leadingPrimarySymbol: 'sys.symbol.chevron_backward',
          leadingPrimaryAccessibility: this.t('返回'),
          onLeadingPrimaryClick: () => { this.onBack(); }
        })
      }

      Refresh({ refreshing: $$this.refreshing }) {
        Scroll(this.mainScroller) {
          Column() {
            Column({ space: 18 }) {
              if (this.presentationMode === 'mine') {
                this.userProfileCardBuilder()
                this.mineLibrarySummaryStripBuilder()
                this.minePipelineSectionBuilder()

                if (this.canSplitMineOpsAndMonitor()) {
                  Row({ space: 16 }) {
                    Column() {
                      this.mineOperationSectionBuilder()
                    }.layoutWeight(1)
                    Column() {
                      this.mineSystemMonitorCardBuilder()
                    }.layoutWeight(1)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)
                } else {
                  this.mineOperationSectionBuilder()
                  if (this.isSuperuser) {
                    this.mineSystemMonitorCardBuilder()
                  }
                }

                // 插件自动注册的仪表板组件统一呈现于「我的」主页面，不在监控子页重复加载或渲染。
                ForEach(
                  this.visibleDashboardModules().filter((m: CustomModulePref) => m.enabled && m.id.startsWith('plugin_dashboard:')),
                  (mod: CustomModulePref) => {
                    ForEach(this.pluginCards.filter((card: DashboardPluginCard): boolean => card.id === mod.id),
                      (card: DashboardPluginCard) => { this.pluginCardView(card) },
                      (card: DashboardPluginCard) => card.id)
                  },
                  (mod: CustomModulePref) => `mine_pm_${mod.id}_${this.pluginContentRevision}`
                )

                if (this.pluginRefreshFailed) {
                  Button(this.t('重试加载插件卡片'))
                    .buttonStyle(ButtonStyleMode.TEXTUAL)
                    .onClick(() => { this.refreshPluginCards(); })
                }

                // 只要存在已注册的插件仪表盘卡片，即在「我的」底部保留显隐与排序入口，隐藏全部后仍可重新开启。
                if (this.isSuperuser && this.pluginCards.length > 0) {
                  Row({ space: 8 }) {
                    SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
                      .fontSize(16)
                      .fontColor([mpPrimaryText(this.isDark)])
                    Text(this.t('自定义插件卡片'))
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
              } else if (this.loading && !this.hasLoadedOnce) {
                if (this.visibleDashboardModules().some((m: CustomModulePref) => m.id === 'diagnostics' && m.enabled)) {
                  this.renderDashboardModule('diagnostics')
                }
                HarmonyBentoDashboardSkeleton()
              } else {
                // 系统监控与诊断模式：可编排「系统诊断」与主机监控模块（排除社区勋章/片库统计/最近入库/整理趋势/插件卡片）
                if (this.isSuperuser) {
                  this.systemHostTelemetryCardsBuilder()
                }
                ForEach(
                  this.visibleDashboardModules().filter((m: CustomModulePref) =>
                    m.id !== 'medals' && m.id !== 'media_stats' && m.id !== 'recent' &&
                    m.id !== 'transfer_trend' && !m.id.startsWith('plugin_dashboard:')
                  ),
                  (mod: CustomModulePref) => {
                    if (mod.enabled) {
                      this.renderDashboardModule(mod.id)
                    }
                  },
                  (mod: CustomModulePref) => `dm_${mod.id}_${mod.enabled}_${this.resourceSearchEnable}`
                )

                Row({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
                    .fontSize(16)
                    .fontColor([mpPrimaryText(this.isDark)])
                  Text(this.t('自定义监控模块'))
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
            }
            .width('100%')
            .constraintSize({ maxWidth: HarmonyAdaptiveLayout.DASHBOARD_MAX_WIDTH_VP })
            .padding({ left: 16, right: 16, top: 6, bottom: 128 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
        }
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .onDidScroll(() => {
          const off = this.mainScroller.currentOffset();
          this.onNavScrollOffset(off ? off.yOffset : 0);
        })
      }
      .onRefreshing(() => {
        this.refreshDashboard();
        if (this.presentationMode === 'mine') {
          this.loadHubOverview();
        }
      })
      .layoutWeight(1)

      Blank().width(0).height(0).bindSheet($$this.showMessagesSheet, this.messagesSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showModulesSheet, this.modulesSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showMedalSheet, this.medalShowcaseSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
    .height('100%')
    .onVisibleAreaChange([0], (visible: boolean) => {
      this.dashboardVisible = visible;
      this.syncRates();
    })
  }
}

interface HarmonyHealthModuleRow {
  id: string;
  displayName: string;
  state: string; // 'pending' | 'ok' | 'failed' | 'disabled'
  errorMessage: string;
  isTesting: boolean;
}

interface HarmonyNetTestRow {
  id: string;
  name: string;
  address: string;
  tested: boolean;
  ok: boolean;
  summary: string;
  isTesting: boolean;
}

const LOG_LEVEL_FILTERS: string[] = ['全部', 'ERROR', 'WARNING', 'INFO', 'DEBUG'];
const HEALTH_STATUS_FILTERS: string[] = ['全部', '异常', '正常', '未启用'];

/** 实时日志虚拟列表数据源，避免 400 条日志在 3.5s 轮询时整树重建。 */
class HarmonyLiveLogDataSource implements IDataSource {
  private items: HarmonyStructuredLogEntry[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): HarmonyStructuredLogEntry {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  replaceAll(next: HarmonyStructuredLogEntry[]): void {
    this.items = next;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }
}

/**
 * 独立单用途系统诊断与捷径页（全面对齐 iOS `NativeDiagnosticsToolsPage`）：
 * - `check`：系统模块逐项自检（进度条 + 4 宫格统计 + 状态筛选 + 单模块重测）
 * - `schedulers`：定时服务（支持一键手动触发）
 * - `logs`：实时日志（4 类正则结构化解析 + 关键词搜索 + 级别筛选 + 跟随/暂停轮询）
 * - `words`：词表管理（5 类大胶囊切换 + 真实保存）
 * - `recognize`：识别和规则（名称识别 + 过滤规则测试双模式、数据源/临时识别词/规则组与解析明细卡）
 * - `network`：网络测试（多节点实时延迟测试）
 */
@Component
export struct HarmonyDiagnosticsPage {
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) @Watch('onHealthPolicyChanged') resourceSearchEnable: boolean = true;
  private healthGeneration: number = 0;
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @Prop initialSection: string = 'schedulers'; // 'check' | 'schedulers' | 'logs' | 'words' | 'recognize' | 'network'
  @State private loading: boolean = true;
  @State private refreshingSection: boolean = false;
  @State private notice: string = '';
  @State private noticeIsError: boolean = false;

  // 1. 定时服务
  @State private schedulers: MpSchedulerItem[] = [];
  @State private runningSchedulerIds: string[] = [];

  // 2. 系统检查（逐模块自检）
  @State private healthModules: HarmonyHealthModuleRow[] = [];
  @State private isCheckingHealth: boolean = false;
  @State private healthProgress: number = 0;
  @State private healthFilterIdx: number = 0; // 0:全部 1:异常 2:正常 3:未启用

  // 3. 实时日志（结构化解析 + 级别筛选 + 跟随轮询 + LazyForEach）
  @State private logEntries: HarmonyStructuredLogEntry[] = [];
  @State private logFilteredCount: number = 0;
  @State private logFilter: string = '';
  @State private logLevelIdx: number = 0; // 0:全部 1:ERROR 2:WARNING 3:INFO 4:DEBUG
  @State private logFollowing: boolean = true;
  private logPollTimer: number = -1;
  private logDataSource: HarmonyLiveLogDataSource = new HarmonyLiveLogDataSource();
  private logListScroller: Scroller = new Scroller();

  // 4. 词表管理与识别规则一体化工作台
  @State private activeSection: string = '';
  @State private wordTabIdx: number = 0;
  @State private wordContent: string = '';
  @State private wordGuideExpanded: boolean = false;
  @State private savingWords: boolean = false;
  @State private episodeRules: MpEpisodeFormatRule[] = [];
  @State private showEpisodeRuleSheet: boolean = false;
  @State private editingEpisodeRuleIdx: number = -1;
  @State private ruleDraftName: string = '';
  @State private ruleDraftPattern: string = '';
  @State private ruleDraftMinSizeMb: string = '0';
  @State private ruleDraftEnabled: boolean = true;
  private wordDrafts: Map<string, string> = new Map<string, string>();
  private originalIdentifiers: string = '';

  // 5. 识别和规则（名称识别 / 过滤规则测试双模式）
  @State private testModeIdx: number = 0; // 0: 名称识别, 1: 过滤规则测试
  @State private recTitle: string = '';
  @State private recSubtitle: string = '';
  @State private recCustomWords: string = '';
  @State private showCustomWords: boolean = false;
  @State private mediaSources: MpMediaSearchSource[] = [];
  @State private selectedMediaSource: string = '';
  @State private ruleGroups: MpFilterRuleGroup[] = [];
  @State private selectedRuleGroup: string = '';
  @State private recResult: MpRecognizeResult | null = null;
  @State private ruleTestResult: MpRuleTestResult | null = null;
  @State private testErrorMessage: string = '';
  @State private recognizing: boolean = false;

  // 6. 网络测试（对齐 iOS：拉取服务端目标清单并支持自动全量/单项测速）
  @State private netRows: HarmonyNetTestRow[] = [];
  @State private testingNetId: string = '';
  @State private isTestingAllNet: boolean = false;

  private disposed: boolean = false;

  onBack: () => void = () => {};
  onOpenMedia: (item: MpMediaItem) => void = () => {};

  private isWordsWorkspace(): boolean {
    return this.initialSection === 'words' || this.initialSection === 'recognize';
  }

  private currentSection(): string {
    return this.activeSection.length > 0 ? this.activeSection : this.initialSection;
  }

  private openQuickVerificationFromWords(): void {
    this.testModeIdx = 0;
    this.testErrorMessage = '';
    if (this.activeWordCategory().id === 'identifiers') {
      const trimmed = this.wordContent.split('\n').map((s: string) => s.trim()).filter((s: string) => s.length > 0).join('\n');
      if (trimmed.length > 0 && trimmed !== this.originalIdentifiers) {
        this.recCustomWords = trimmed;
        this.showCustomWords = true;
        this.notice = '已带入当前识别词草稿，可直接验证效果';
        this.noticeIsError = false;
      }
    }
    this.activeSection = 'recognize';
    this.loadRecognizeOptions();
  }

  private switchWordsWorkspaceTab(target: string): void {
    if (this.currentSection() === target) { return; }
    this.activeSection = target;
    this.notice = '';
    this.noticeIsError = false;
    if (target === 'words') {
      const key = this.activeWordCategory().settingKey;
      const cached = this.wordDrafts.get(key);
      if (cached !== undefined) {
        this.wordContent = cached;
        this.loading = false;
      } else {
        this.loadCurrentSection();
      }
    } else if (target === 'recognize') {
      this.loading = false;
      this.loadRecognizeOptions();
    }
  }

  /** 根据入口启动相应诊断，日志页额外开启轮询。 */
  aboutToAppear(): void {
    this.disposed = false;
    this.activeSection = this.initialSection;
    this.loadCurrentSection();
    if (this.currentSection() === 'logs') {
      this.startLogPolling();
    }
  }

  /** 退出诊断时令旧批次的检查结果失效。 */
  aboutToDisappear(): void {
    this.disposed = true;
    this.healthGeneration++;
    this.isCheckingHealth = false;
    this.stopLogPolling();
  }

  private startLogPolling(): void {
    this.stopLogPolling();
    this.logPollTimer = setInterval(() => {
      if (this.disposed || !this.logFollowing || this.initialSection !== 'logs') {
        return;
      }
      this.fetchStructuredLogs(true);
    }, 3500);
  }

  private stopLogPolling(): void {
    if (this.logPollTimer >= 0) {
      clearInterval(this.logPollTimer);
      this.logPollTimer = -1;
    }
  }

  private pageTitle(): string {
    if (this.isWordsWorkspace()) { return '词表与识别'; }
    const sec = this.currentSection();
    if (sec === 'check') { return '系统检查'; }
    if (sec === 'logs') { return '实时日志'; }
    if (sec === 'words') { return '词表'; }
    if (sec === 'recognize') { return '识别和规则'; }
    if (sec === 'network') { return '网络测试'; }
    return (this.loading && this.schedulers.length === 0) ? '定时服务' : `定时服务 (${this.schedulers.length})`;
  }

  private activeWordCategory(): WordCategoryDef {
    return WORD_CATEGORIES[Math.min(Math.max(0, this.wordTabIdx), WORD_CATEGORIES.length - 1)];
  }

  private wordLineCount(): number {
    if (this.activeWordCategory().settingKey === 'EpisodeFormatRuleTable') {
      return this.episodeRules.length;
    }
    return this.wordContent.split('\n').filter((s: string) => s.trim().length > 0).length;
  }

  private async loadCurrentSection(): Promise<void> {
    this.notice = '';
    this.noticeIsError = false;
    const sec = this.currentSection();
    const repo = MoviePilotRepository.shared();
    if (sec === 'check') {
      await this.runHealthCheck();
      return;
    }
    if (sec === 'logs') {
      await this.fetchStructuredLogs(false);
      return;
    }
    if (sec === 'recognize') {
      this.loading = false;
      this.loadRecognizeOptions();
      return;
    }
    if (sec === 'network') {
      await this.loadAndRunNetTests();
      return;
    }
    this.loading = true;
    try {
      if (sec === 'words') {
        const category = this.activeWordCategory();
        if (category.settingKey === 'EpisodeFormatRuleTable') {
          this.episodeRules = await repo.fetchEpisodeFormatRules();
        } else {
          const text = await repo.fetchSystemSettingText(category.settingKey);
          this.wordContent = text;
          this.wordDrafts.set(category.settingKey, text);
          if (category.id === 'identifiers') {
            this.originalIdentifiers = text.split('\n').map((s: string) => s.trim()).filter((s: string) => s.length > 0).join('\n');
          }
        }
      } else if (sec === 'schedulers') {
        this.schedulers = await repo.fetchSchedulers();
      }
    } catch {
      this.notice = '加载数据失败，请检查服务端连接';
      this.noticeIsError = true;
    }
    this.loading = false;
  }

  private async loadAndRunNetTests(): Promise<void> {
    if (this.isTestingAllNet) { return; }
    this.notice = '';
    this.noticeIsError = false;
    const repo = MoviePilotRepository.shared();
    if (this.netRows.length === 0) {
      this.loading = true;
      try {
        const targets: MpNetworkTestTarget[] = await repo.fetchNetworkTestTargets();
        if (this.disposed) { return; }
        this.netRows = targets.map((t: MpNetworkTestTarget): HarmonyNetTestRow => ({
          id: t.id,
          name: t.name,
          address: t.address,
          tested: false,
          ok: false,
          summary: '',
          isTesting: false
        }));
      } catch {
        this.notice = '暂时无法载入网络测试目标';
        this.noticeIsError = true;
      }
      this.loading = false;
    }
    if (this.netRows.length > 0) {
      await this.runAllNetTests();
    }
  }

  private updateNetRow(
    targetId: string,
    tested: boolean,
    ok: boolean,
    summary: string,
    isTesting: boolean
  ): void {
    this.netRows = this.netRows.map((row: HarmonyNetTestRow): HarmonyNetTestRow => {
      if (row.id !== targetId) { return row; }
      return {
        id: row.id,
        name: row.name,
        address: row.address,
        tested: tested,
        ok: ok,
        summary: summary,
        isTesting: isTesting
      };
    });
  }

  private async runSingleNetTest(targetId: string): Promise<void> {
    if (this.testingNetId.length > 0 && this.testingNetId !== targetId) { return; }
    this.testingNetId = targetId;
    this.updateNetRow(targetId, false, false, '', true);
    const outcome: MpNetworkTestOutcome = await MoviePilotRepository.shared().runNetworkTestTarget(targetId);
    if (this.disposed) { return; }
    this.updateNetRow(targetId, true, outcome.ok, outcome.summary, false);
    if (this.testingNetId === targetId) {
      this.testingNetId = '';
    }
  }

  private async runAllNetTests(): Promise<void> {
    if (this.isTestingAllNet || this.netRows.length === 0) { return; }
    this.isTestingAllNet = true;
    this.netRows = this.netRows.map((row: HarmonyNetTestRow): HarmonyNetTestRow => ({
      id: row.id,
      name: row.name,
      address: row.address,
      tested: false,
      ok: false,
      summary: '',
      isTesting: false
    }));
    const ids = this.netRows.map((row: HarmonyNetTestRow) => row.id);
    for (let i = 0; i < ids.length; i++) {
      if (this.disposed) { break; }
      await this.runSingleNetTest(ids[i]);
    }
    this.testingNetId = '';
    this.isTestingAllNet = false;
  }

  private async loadRecognizeOptions(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    try {
      const res = await Promise.all([
        repo.fetchMediaSearchSources(),
        this.resourceSearchEnable ? repo.fetchFilterRuleGroups() : Promise.resolve<MpFilterRuleGroup[]>([])
      ]);
      if (this.disposed) { return; }
      this.mediaSources = res[0];
      this.ruleGroups = res[1];
      if (this.selectedRuleGroup.length === 0 && this.ruleGroups.length > 0) {
        this.selectedRuleGroup = this.ruleGroups[0].name;
      }
    } catch {
      // 保留现有状态
    }
  }

  /** 关闭站点能力立即移除相关行，重新开启时获取当前实例的完整清单。 */
  private onHealthPolicyChanged(): void {
    if (this.disposed) { return; }
    const section = this.activeSection || this.initialSection;
    if (section === 'recognize' || this.initialSection === 'words' || this.initialSection === 'recognize') {
      this.testModeIdx = 0;
      this.ruleTestResult = null;
      if (this.resourceSearchEnable) { this.loadRecognizeOptions(); }
    }
    if (section !== 'check') { return; }
    if (!this.resourceSearchEnable) {
      this.healthModules = this.healthModules.filter((row: HarmonyHealthModuleRow) => MoviePilotRepository.allowsHealthModule(row.id));
      this.updateHealthProgress();
    } else {
      this.isCheckingHealth = false;
      this.runHealthCheck();
    }
  }

  /** 只用当前可见的模块计算进度，避免运行中隐藏模块后跳项或超出 100%。 */
  private updateHealthProgress(): void {
    const count = this.healthModules.length;
    this.healthProgress = count === 0 ? 1 : (count - this.healthCountByState('pending')) / count;
  }

  /** 固定本批清单顺序；每次发送前重新检查实例开关，任意旧批次不得回写。 */
  private async runHealthCheck(): Promise<void> {
    if (this.isCheckingHealth) { return; }
    const generation = ++this.healthGeneration;
    this.isCheckingHealth = true;
    this.loading = true;
    this.healthProgress = 0;
    this.healthFilterIdx = 0;
    this.notice = '';
    this.noticeIsError = false;
    const repo = MoviePilotRepository.shared();
    try {
      const list: MpSystemModuleItem[] = await repo.fetchSystemModuleList();
      if (this.disposed || generation !== this.healthGeneration) { return; }
      this.healthModules = list.map((item: MpSystemModuleItem): HarmonyHealthModuleRow => ({
        id: item.id,
        displayName: item.name,
        state: 'pending',
        errorMessage: '',
        isTesting: false
      }));
      this.loading = false;
      if (this.healthModules.length === 0) {
        this.healthProgress = 1;
        this.isCheckingHealth = false;
        return;
      }
      for (let i = 0; i < list.length; i++) {
        if (this.disposed || generation !== this.healthGeneration) { return; }
        const targetId = list[i].id;
        if (!MoviePilotRepository.allowsHealthModule(targetId)) { continue; }
        this.updateHealthRow(targetId, 'pending', '', true);
        const result: MpSystemModuleTestResult = await repo.testSystemModule(targetId);
        if (this.disposed || generation !== this.healthGeneration) { return; }
        this.updateHealthRow(targetId, result.state, result.message, false);
        this.updateHealthProgress();
      }
    } catch {
      if (this.disposed || generation !== this.healthGeneration) { return; }
      this.loading = false;
      this.notice = '无法获取系统模块清单，请确认管理员权限与服务状态';
      this.noticeIsError = true;
    }
    this.isCheckingHealth = false;
  }

  /** 对当前仍允许的模块单独重测，不接受已切换批次的结果。 */
  private async retestSingleModule(moduleId: string): Promise<void> {
    if (this.isCheckingHealth || !MoviePilotRepository.allowsHealthModule(moduleId)) { return; }
    const generation = this.healthGeneration;
    this.updateHealthRow(moduleId, 'pending', '', true);
    const result = await MoviePilotRepository.shared().testSystemModule(moduleId);
    if (this.disposed || generation !== this.healthGeneration) { return; }
    this.updateHealthRow(moduleId, result.state, result.message, false);
    this.updateHealthProgress();
  }

  /** 仅更新列表中仍存在的行，移除的模块不会被迟到的检测结果重新插入。 */
  private updateHealthRow(moduleId: string, state: string, errorMessage: string, isTesting: boolean): void {
    this.healthModules = this.healthModules.map((row: HarmonyHealthModuleRow): HarmonyHealthModuleRow => {
      if (row.id !== moduleId) { return row; }
      return {
        id: row.id,
        displayName: row.displayName,
        state: state,
        errorMessage: errorMessage,
        isTesting: isTesting
      };
    });
  }

  /** 统计当前清单中命中指定检测状态的模块数量。 */
  private healthCountByState(state: string): number {
    let count = 0;
    for (let i = 0; i < this.healthModules.length; i++) {
      if (this.healthModules[i].state === state) { count++; }
    }
    return count;
  }

  /** 按当前选中的状态筛选已通过实例策略过滤的模块。 */
  private filteredHealthModules(): HarmonyHealthModuleRow[] {
    if (this.healthFilterIdx === 1) {
      return this.healthModules.filter((r: HarmonyHealthModuleRow) => r.state === 'failed');
    }
    if (this.healthFilterIdx === 2) {
      return this.healthModules.filter((r: HarmonyHealthModuleRow) => r.state === 'ok');
    }
    if (this.healthFilterIdx === 3) {
      return this.healthModules.filter((r: HarmonyHealthModuleRow) => r.state === 'disabled');
    }
    return this.healthModules;
  }

  private async fetchStructuredLogs(silent: boolean): Promise<void> {
    if (!silent) {
      this.loading = true;
      this.notice = '';
      this.noticeIsError = false;
    }
    try {
      const chronologicalLines = await MoviePilotRepository.shared().fetchLiveLogs(400, 'moviepilot.log');
      if (this.disposed) { return; }
      this.logEntries = parseHarmonyStructuredLogs(chronologicalLines).reverse();
      this.syncFilteredLogs();
    } catch {
      if (!silent) {
        this.notice = '无法读取实时日志，请确认管理员权限与日志文件状态';
        this.noticeIsError = true;
      }
    }
    if (!silent) {
      this.loading = false;
    }
  }

  private syncFilteredLogs(): void {
    const filtered = this.filteredLogEntries();
    this.logFilteredCount = filtered.length;
    this.logDataSource.replaceAll(filtered);
  }

  private async copyFilteredLogsToClipboard(): Promise<void> {
    const entries = this.filteredLogEntries();
    if (entries.length === 0) {
      this.noticeIsError = true;
      this.notice = '当前没有可复制的日志';
      return;
    }
    const text = entries
      .map((e: HarmonyStructuredLogEntry) => {
        const prefix = [e.timestamp, e.level, e.source].filter((p: string) => p.length > 0).join(' ');
        return prefix.length > 0 ? `[${prefix}] ${e.message}` : e.message;
      })
      .join('\n');
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      this.noticeIsError = false;
      this.notice = `已复制 ${entries.length} 条筛选日志到剪贴板`;
    } catch {
      this.noticeIsError = true;
      this.notice = '复制到剪贴板失败';
    }
  }

  private filteredLogEntries(): HarmonyStructuredLogEntry[] {
    const selectedLevel = LOG_LEVEL_FILTERS[this.logLevelIdx] ?? '全部';
    const q = this.logFilter.trim().toLowerCase();
    return this.logEntries.filter((entry: HarmonyStructuredLogEntry) => {
      if (selectedLevel !== '全部') {
        if (selectedLevel === 'ERROR') {
          if (entry.level !== 'ERROR' && entry.level !== 'CRITICAL') { return false; }
        } else if (selectedLevel === 'DEBUG') {
          if (entry.level !== 'DEBUG' && entry.level !== 'TRACE') { return false; }
        } else if (entry.level !== selectedLevel) {
          return false;
        }
      }
      if (q.length > 0 && !entry.searchableText.includes(q)) {
        return false;
      }
      return true;
    });
  }

  private selectedRuleGroupString(): string {
    for (let i = 0; i < this.ruleGroups.length; i++) {
      if (this.ruleGroups[i].name === this.selectedRuleGroup) {
        return this.ruleGroups[i].ruleString;
      }
    }
    return '';
  }

  private async executeRecognitionOrRuleTest(): Promise<void> {
    const title = this.recTitle.trim();
    const subtitle = this.recSubtitle.trim();
    if (title.length === 0 || this.recognizing) { return; }
    if (this.testModeIdx === 1 && this.selectedRuleGroup.trim().length === 0) {
      this.testErrorMessage = '请先选择一个优先级规则组';
      return;
    }
    this.recognizing = true;
    this.testErrorMessage = '';
    const repo = MoviePilotRepository.shared();
    try {
      if (this.testModeIdx === 0) {
        const res = await repo.recognizeTitle(title, subtitle, MoviePilotRepository.allowsMediaSource(this.selectedMediaSource) ? this.selectedMediaSource : '', this.recCustomWords.trim());
        if (this.disposed) { return; }
        if (res) {
          this.recResult = res;
        } else {
          this.testErrorMessage = '名称识别请求失败，请检查标题与服务连接状态';
        }
      } else {
        const ruleRes = await repo.testFilterRule(title, this.selectedRuleGroup, subtitle);
        if (this.disposed) { return; }
        if (ruleRes) {
          this.ruleTestResult = ruleRes;
        } else {
          this.testErrorMessage = '过滤规则测试请求失败，请检查规则组与服务连接状态';
        }
      }
    } catch {
      this.testErrorMessage = '测试请求失败或超时，请检查标题与服务连接状态';
    }
    this.recognizing = false;
  }

  private openRecognizedMediaDetail(rec: MpRecognizeResult): void {
    const mediaId = (rec.mediaId ?? rec.tmdbId ?? '').trim();
    if (mediaId.length === 0 || rec.type === '音乐') { return; }
    const source = (rec.mediaSource ?? '').trim() || (rec.tmdbId ? 'themoviedb' : 'douban');
    this.onOpenMedia({
      id: mediaId,
      mediaId: mediaId,
      tmdbId: rec.tmdbId,
      doubanId: source === 'douban' ? mediaId : '',
      title: rec.title || rec.headline || '',
      enTitle: rec.enTitle,
      year: rec.year,
      type: rec.type || '电影',
      overview: rec.overview,
      vote: rec.voteAverage ?? 0,
      posterUrl: rec.posterUrl,
      backdropUrl: '',
      logoUrl: '',
      source: source,
      inLibrary: false,
      subtitle: '',
      percent: 0,
      serverName: '',
      playUrl: ''
    });
  }

  private openEpisodeRuleEditor(index: number): void {
    this.editingEpisodeRuleIdx = index;
    if (index >= 0 && index < this.episodeRules.length) {
      const r = this.episodeRules[index];
      this.ruleDraftName = r.name;
      this.ruleDraftPattern = r.pattern;
      this.ruleDraftMinSizeMb = String(r.minFileSizeMb);
      this.ruleDraftEnabled = r.enabled;
    } else {
      this.ruleDraftName = '';
      this.ruleDraftPattern = '';
      this.ruleDraftMinSizeMb = '0';
      this.ruleDraftEnabled = true;
    }
    this.showEpisodeRuleSheet = true;
  }

  private commitEpisodeRuleDraft(): void {
    const name = this.ruleDraftName.trim();
    const pattern = this.ruleDraftPattern.trim();
    if (pattern.length === 0) {
      this.noticeIsError = true;
      this.notice = '请输入剧集匹配表达式';
      return;
    }
    const parsedMin = Math.max(0, Math.trunc(Number(this.ruleDraftMinSizeMb) || 0));
    const copy: MpEpisodeFormatRule[] = this.episodeRules.map((r: MpEpisodeFormatRule): MpEpisodeFormatRule => ({
      name: r.name, enabled: r.enabled, order: r.order, pattern: r.pattern, minFileSizeMb: r.minFileSizeMb
    }));
    const nextRule: MpEpisodeFormatRule = {
      name: name || `规则 ${copy.length + 1}`,
      enabled: this.ruleDraftEnabled,
      order: this.editingEpisodeRuleIdx >= 0 ? this.editingEpisodeRuleIdx : copy.length,
      pattern: pattern,
      minFileSizeMb: parsedMin
    };
    if (this.editingEpisodeRuleIdx >= 0 && this.editingEpisodeRuleIdx < copy.length) {
      copy[this.editingEpisodeRuleIdx] = nextRule;
    } else {
      copy.push(nextRule);
    }
    this.episodeRules = copy;
    this.showEpisodeRuleSheet = false;
    this.noticeIsError = false;
    this.notice = '已更新规则草稿，请点击右上角「保存」同步至服务端';
  }

  private toggleEpisodeRuleEnabled(index: number, enabled: boolean): void {
    if (index < 0 || index >= this.episodeRules.length) { return; }
    this.episodeRules = this.episodeRules.map((r: MpEpisodeFormatRule, idx: number): MpEpisodeFormatRule => ({
      name: r.name,
      enabled: idx === index ? enabled : r.enabled,
      order: idx,
      pattern: r.pattern,
      minFileSizeMb: r.minFileSizeMb
    }));
  }

  private removeEpisodeRule(index: number): void {
    if (index < 0 || index >= this.episodeRules.length) { return; }
    this.episodeRules = this.episodeRules
      .filter((_r: MpEpisodeFormatRule, idx: number) => idx !== index)
      .map((r: MpEpisodeFormatRule, idx: number): MpEpisodeFormatRule => ({
        name: r.name, enabled: r.enabled, order: idx, pattern: r.pattern, minFileSizeMb: r.minFileSizeMb
      }));
  }

  private async saveWords(): Promise<void> {
    if (this.savingWords) { return; }
    this.savingWords = true;
    const cat = this.activeWordCategory();
    let ok = false;
    if (cat.settingKey === 'EpisodeFormatRuleTable') {
      ok = await MoviePilotRepository.shared().saveEpisodeFormatRules(this.episodeRules);
    } else {
      ok = await MoviePilotRepository.shared().saveSystemSettingText(cat.settingKey, this.wordContent, true);
      if (ok) {
        this.wordDrafts.set(cat.settingKey, this.wordContent);
        if (cat.id === 'identifiers') {
          this.originalIdentifiers = this.wordContent
            .split('\n')
            .map((s: string) => s.trim())
            .filter((s: string) => s.length > 0)
            .join('\n');
        }
      }
    }
    this.savingWords = false;
    this.noticeIsError = !ok;
    this.notice = ok ? `已保存「${cat.label}」（共 ${this.wordLineCount()} 条）` : '保存失败，请检查后端状态';
  }

  @Builder
  private episodeRuleEditorSheetBuilder() {
    Column({ space: 14 }) {
      HarmonySheetHeader({
        title: this.editingEpisodeRuleIdx >= 0 ? '编辑集数定位规则' : '新增集数定位规则',
        cancelText: '取消',
        actionText: '确定',
        onCancel: () => { this.showEpisodeRuleSheet = false; },
        onAction: () => { this.commitEpisodeRuleDraft(); }
      })
      Scroll() {
        Column({ space: 12 }) {
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              HarmonyFormInputRow({
                label: '规则名称',
                value: this.ruleDraftName,
                placeholder: '例如：动漫中括号集数',
                onChange: (v: string) => { this.ruleDraftName = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '匹配表达式',
                value: this.ruleDraftPattern,
                placeholder: '例如：\\[(?P<ep>\\d{2,3})\\]',
                onChange: (v: string) => { this.ruleDraftPattern = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '最小文件 (MiB)',
                value: this.ruleDraftMinSizeMb,
                placeholder: '0 表示不限制',
                onChange: (v: string) => { this.ruleDraftMinSizeMb = v; }
              })
              HarmonyFormDivider()
              HarmonyFormToggleRow({
                label: '启用此规则',
                checked: this.ruleDraftEnabled,
                onChange: (checked: boolean) => { this.ruleDraftEnabled = checked; }
              })
            }.width('100%')
          }
        }
        .padding({ left: 16, right: 16, bottom: 28 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .padding({ top: 14 })
    .width('100%')
    .height('100%')
  }

  @Builder
  healthCheckSectionBuilder() {
    Refresh({ refreshing: $$this.refreshingSection }) {
    Scroll() {
      Column() {
        Column({ space: 12 }) {
          CinematicPanel({ panelPadding: 15, cornerRadius: 20 }) {
            Column({ space: 12 }) {
              Row({ space: 10 }) {
                Stack() {
                  SymbolGlyph($r('sys.symbol.checkmark_shield'))
                    .fontSize(20)
                    .fontColor([this.healthCountByState('failed') > 0 ? '#E84855' : '#34C759'])
                }
                .width(38).height(38).borderRadius(12)
                .backgroundColor(HarmonyAppearanceStore.withAlpha(
                  this.healthCountByState('failed') > 0 ? '#E84855' : '#34C759',
                  this.isDark ? '24' : '16'
                ))

                Column({ space: 2 }) {
                  Text('系统模块健康自检')
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpPrimaryText(this.isDark))
                  Text(
                    this.isCheckingHealth
                      ? `正在逐项检测模块 (${Math.round(this.healthProgress * 100)}%)…`
                      : (this.healthModules.length > 0
                        ? `已完成 ${this.healthModules.length} 个核心模块检测`
                        : '点击检测全部核心运行模块')
                  )
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Button(this.isCheckingHealth ? '检测中' : '重新检测')
                  .height(32)
                  .padding({ left: 12, right: 12 })
                  .borderRadius(16)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2C' : '1A'))
                  .fontColor(this.accentHex)
                  .enabled(!this.isCheckingHealth)
                  .onClick(() => { this.runHealthCheck(); })
              }
              .width('100%')

              Progress({ value: Math.round(this.healthProgress * 100), total: 100, type: ProgressType.Linear })
                .width('100%')
                .height(6)
                .color(this.healthCountByState('failed') > 0 ? '#F29B38' : '#34C759')
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))

              Row({ space: 8 }) {
                // 直接绑定 @State 衍生值，避免 ArkUI @Builder 原始值参数不触发增量刷新。
                Column({ space: 3 }) {
                  Text(`${this.healthModules.length}`)
                    .fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.accentHex)
                  Text('总计').fontSize(11).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                }
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10, left: 6, right: 6 })
                .borderRadius(14)
                .backgroundColor(
                  this.healthFilterIdx === 0
                    ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '18')
                    : HarmonyThemeColors.chipFill(this.isDark)
                )
                .border({
                  width: this.healthFilterIdx === 0 ? 1 : 0.5,
                  color: this.healthFilterIdx === 0
                    ? HarmonyAppearanceStore.withAlpha(this.accentHex, '88')
                    : HarmonyThemeColors.borderSubtle(this.isDark),
                  radius: 14
                })
                .onClick(() => { this.healthFilterIdx = 0; })

                Column({ space: 3 }) {
                  Text(`${this.healthCountByState('ok')}`)
                    .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#34C759')
                  Text('正常').fontSize(11).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                }
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10, left: 6, right: 6 })
                .borderRadius(14)
                .backgroundColor(
                  this.healthFilterIdx === 2
                    ? HarmonyAppearanceStore.withAlpha('#34C759', this.isDark ? '28' : '18')
                    : HarmonyThemeColors.chipFill(this.isDark)
                )
                .border({
                  width: this.healthFilterIdx === 2 ? 1 : 0.5,
                  color: this.healthFilterIdx === 2
                    ? HarmonyAppearanceStore.withAlpha('#34C759', '88')
                    : HarmonyThemeColors.borderSubtle(this.isDark),
                  radius: 14
                })
                .onClick(() => { this.healthFilterIdx = 2; })

                Column({ space: 3 }) {
                  Text(`${this.healthCountByState('failed')}`)
                    .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#E84855')
                  Text('异常').fontSize(11).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                }
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10, left: 6, right: 6 })
                .borderRadius(14)
                .backgroundColor(
                  this.healthFilterIdx === 1
                    ? HarmonyAppearanceStore.withAlpha('#E84855', this.isDark ? '28' : '18')
                    : HarmonyThemeColors.chipFill(this.isDark)
                )
                .border({
                  width: this.healthFilterIdx === 1 ? 1 : 0.5,
                  color: this.healthFilterIdx === 1
                    ? HarmonyAppearanceStore.withAlpha('#E84855', '88')
                    : HarmonyThemeColors.borderSubtle(this.isDark),
                  radius: 14
                })
                .onClick(() => { this.healthFilterIdx = 1; })

                Column({ space: 3 }) {
                  Text(`${this.healthCountByState('disabled')}`)
                    .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#8E99A8')
                  Text('未启用').fontSize(11).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                }
                .layoutWeight(1)
                .padding({ top: 10, bottom: 10, left: 6, right: 6 })
                .borderRadius(14)
                .backgroundColor(
                  this.healthFilterIdx === 3
                    ? HarmonyAppearanceStore.withAlpha('#8E99A8', this.isDark ? '28' : '18')
                    : HarmonyThemeColors.chipFill(this.isDark)
                )
                .border({
                  width: this.healthFilterIdx === 3 ? 1 : 0.5,
                  color: this.healthFilterIdx === 3
                    ? HarmonyAppearanceStore.withAlpha('#8E99A8', '88')
                    : HarmonyThemeColors.borderSubtle(this.isDark),
                  radius: 14
                })
                .onClick(() => { this.healthFilterIdx = 3; })
              }
              .width('100%')
            }
          }

          HarmonyPillTabBar({
            tabs: [
              `全部 (${this.healthModules.length})`,
              `异常 (${this.healthCountByState('failed')})`,
              `正常 (${this.healthCountByState('ok')})`,
              `未启用 (${this.healthCountByState('disabled')})`
            ],
            selectedIndex: this.healthFilterIdx,
            scrollable: true,
            onSelect: (idx: number) => { this.healthFilterIdx = idx; }
          })

          if (this.loading && this.healthModules.length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'scheduler',
              singleColumn: true,
              count: 6,
              horizontalPadding: 0,
              bottomPadding: 8
            })
          } else if (this.filteredHealthModules().length === 0) {
            CinematicPanel({ panelPadding: 20, cornerRadius: 18 }) {
              Text(
                this.healthModules.length === 0
                  ? '暂无可检测的系统模块'
                  : `当前「${HEALTH_STATUS_FILTERS[this.healthFilterIdx] ?? '全部'}」分类下暂无模块`
              )
                .fontSize(14)
                .fontColor(mpSecondaryText(this.isDark))
                .textAlign(TextAlign.Center)
                .width('100%')
            }
          } else {
            Column({ space: 9 }) {
              ForEach(this.filteredHealthModules(), (row: HarmonyHealthModuleRow) => {
                CinematicPanel({ panelPadding: 13, cornerRadius: 16 }) {
                  Column({ space: 8 }) {
                    Row({ space: 10 }) {
                      Stack() {
                        if (row.isTesting) {
                          LoadingProgress()
                            .width(18)
                            .height(18)
                            .color(this.accentHex)
                        } else if (row.state === 'ok') {
                          SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                            .fontSize(19)
                            .fontColor(['#34C759'])
                        } else if (row.state === 'failed') {
                          SymbolGlyph($r('sys.symbol.xmark'))
                            .fontSize(14)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(['#E84855'])
                        } else {
                          Column()
                            .width(9)
                            .height(9)
                            .borderRadius(4.5)
                            .backgroundColor(mpSecondaryText(this.isDark))
                            .opacity(0.6)
                        }
                      }
                      .width(30).height(30).borderRadius(15)
                      .backgroundColor(
                        row.state === 'ok'
                          ? HarmonyAppearanceStore.withAlpha('#34C759', this.isDark ? '22' : '14')
                          : (row.state === 'failed'
                            ? HarmonyAppearanceStore.withAlpha('#E84855', this.isDark ? '24' : '16')
                            : HarmonyThemeColors.chipFill(this.isDark))
                      )

                      Column({ space: 2 }) {
                        Text(row.displayName)
                          .fontSize(15)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(mpPrimaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(row.id)
                          .fontSize(11)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)

                      NativeAdaptiveBadge({
                        text: row.isTesting
                          ? '检测中'
                          : (row.state === 'ok' ? '正常' : (row.state === 'failed' ? '异常' : (row.state === 'disabled' ? '未启用' : '待测'))),
                        tintHex: row.isTesting
                          ? this.accentHex
                          : (row.state === 'ok' ? '#34C759' : (row.state === 'failed' ? '#E84855' : '#8E99A8'))
                      })

                      if (!this.isCheckingHealth && !row.isTesting) {
                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                            .fontSize(13)
                            .fontColor([mpSecondaryText(this.isDark)])
                        }
                        .width(40)
                        .height(40)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                        .accessibilityText('重新检测模块')
                        .onClick(() => { this.retestSingleModule(row.id); })
                      }
                    }
                    .width('100%')

                    if (row.errorMessage.length > 0) {
                      Text(row.errorMessage)
                        .fontSize(12)
                        .fontColor('#E84855')
                        .lineHeight(17)
                        .width('100%')
                        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                        .borderRadius(10)
                        .backgroundColor(HarmonyAppearanceStore.withAlpha('#E84855', this.isDark ? '1C' : '10'))
                    }
                  }
                }
              }, (row: HarmonyHealthModuleRow) => `${row.id}_${row.state}_${row.isTesting}_${row.errorMessage.length}`)
            }
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 820 })
        .padding({ left: 16, right: 16, bottom: 44 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    }
    .onRefreshing(() => {
      this.loadCurrentSection().finally(() => {
        if (!this.disposed) { this.refreshingSection = false; }
      });
    })
    .layoutWeight(1)
  }

  @Builder
  liveLogsSectionBuilder() {
    Column({ space: 10 }) {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Column() {
            HarmonyFormSearchBar({
              value: this.logFilter,
              placeholder: '搜索模块、关键词或错误栈…',
              onChange: (v: string) => {
                this.logFilter = v;
                this.syncFilteredLogs();
              }
            })
          }.layoutWeight(1)

          Row({ space: 5 }) {
            Column()
              .width(7)
              .height(7)
              .borderRadius(3.5)
              .backgroundColor(this.logFollowing ? '#34C759' : mpSecondaryText(this.isDark))
            Text(this.logFollowing ? '跟随中' : '已暂停')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.logFollowing ? '#34C759' : mpSecondaryText(this.isDark))
          }
          .height(40)
          .padding({ left: 12, right: 12 })
          .borderRadius(14)
          .backgroundColor(
            this.logFollowing
              ? HarmonyAppearanceStore.withAlpha('#34C759', this.isDark ? '24' : '16')
              : HarmonyThemeColors.chipFill(this.isDark)
          )
          .border({
            width: 0.6,
            color: this.logFollowing
              ? HarmonyAppearanceStore.withAlpha('#34C759', '66')
              : HarmonyThemeColors.borderSubtle(this.isDark),
            radius: 14
          })
          .onClick(() => {
            this.logFollowing = !this.logFollowing;
            if (this.logFollowing) {
              try { this.logListScroller.scrollToIndex(0, true); } catch { /* ignore */ }
              this.fetchStructuredLogs(true);
            }
          })
        }
        .width('100%')

        Row({ space: 8 }) {
          Scroll() {
            Row({ space: 6 }) {
              ForEach(LOG_LEVEL_FILTERS, (lvl: string, idx: number) => {
                Text(lvl)
                  .fontSize(12)
                  .fontWeight(this.logLevelIdx === idx ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(
                    this.logLevelIdx === idx
                      ? (idx === 0 ? mpOnAccentText(this.accentHex) : Color.White)
                      : (idx === 0 ? mpPrimaryText(this.isDark) : harmonyLogLevelColor(lvl))
                  )
                  .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .backgroundColor(
                    this.logLevelIdx === idx
                      ? (idx === 0 ? this.accentHex : harmonyLogLevelColor(lvl))
                      : HarmonyThemeColors.chipFill(this.isDark)
                  )
                  .onClick(() => {
                    this.logLevelIdx = idx;
                    this.syncFilteredLogs();
                  })
              }, (lvl: string, idx: number) => `lvl_${idx}_${lvl}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .layoutWeight(1)

          Text(`${this.logFilteredCount} 条`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
      }
      .padding({ left: 16, right: 16 })

      Refresh({ refreshing: $$this.refreshingSection }) {
        if (this.loading && this.logEntries.length === 0) {
          Scroll() {
            Column({ space: 8 }) {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                HarmonySkeletonHost({ loadingLabel: '正在读取实时运行日志' }) {
                  Column({ space: 9 }) {
                    ForEach([92, 76, 88, 64, 94, 72, 84, 58], (pct: number, idx: number) => {
                      HarmonySkeletonBlock({
                        blockWidth: `${pct}%`,
                        blockHeight: 11.5,
                        cornerRadius: 4,
                        tone: idx % 3 === 0 ? 'block' : 'subtle'
                      })
                    }, (_pct: number, idx: number) => `log_sk_${idx}`)
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }
              }
            }
            .padding({ left: 16, right: 16, bottom: 44 })
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .width('100%')
          .height('100%')
        } else if (this.logFilteredCount === 0) {
          Scroll() {
            Column({ space: 8 }) {
              CinematicPanel({ panelPadding: 22, cornerRadius: 16 }) {
                Text('暂无匹配的实时日志输出')
                  .fontSize(13)
                  .fontColor(mpSecondaryText(this.isDark))
                  .textAlign(TextAlign.Center)
                  .width('100%')
              }
            }
            .padding({ left: 16, right: 16, bottom: 44 })
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .width('100%')
          .height('100%')
        } else {
          List({ space: 8, scroller: this.logListScroller }) {
            LazyForEach(this.logDataSource, (entry: HarmonyStructuredLogEntry) => {
              ListItem() {
                CinematicPanel({ panelPadding: 11, cornerRadius: 14 }) {
                  Column({ space: 5 }) {
                    Row({ space: 6 }) {
                      Text(entry.level)
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(harmonyLogLevelColor(entry.level))
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(6)
                        .backgroundColor(HarmonyAppearanceStore.withAlpha(
                          harmonyLogLevelColor(entry.level),
                          this.isDark ? '28' : '18'
                        ))

                      if (entry.source.length > 0) {
                        Text(entry.source)
                          .fontSize(11)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                      } else {
                        Blank().layoutWeight(1)
                      }

                      if (entry.timestamp.length > 0) {
                        Text(entry.timestamp)
                          .fontSize(10)
                          .fontColor(mpSecondaryText(this.isDark))
                      }
                    }
                    .width('100%')

                    Text(entry.message)
                      .fontSize(12)
                      .fontColor(
                        entry.level === 'ERROR' || entry.level === 'CRITICAL'
                          ? '#E84855'
                          : mpPrimaryText(this.isDark)
                      )
                      .lineHeight(18)
                      .width('100%')
                      .copyOption(CopyOptions.LocalDevice)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .width('100%')
                }
              }
            }, (entry: HarmonyStructuredLogEntry) => `slog_${entry.id}_${entry.level}`)
          }
          .cachedCount(12)
          .padding({ left: 16, right: 16, bottom: 44 })
          .scrollBar(BarState.Off)
          .width('100%')
          .height('100%')
          .onScrollIndex((start: number) => {
            if (start > 0 && this.logFollowing) {
              this.logFollowing = false;
            }
          })
        }
      }
      .onRefreshing(() => {
        this.loadCurrentSection().finally(() => {
          if (!this.disposed) { this.refreshingSection = false; }
        });
      })
      .layoutWeight(1)
    }
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  recognizeAndRuleSectionBuilder() {
    Scroll() {
      Column() {
        Column({ space: 14 }) {
          if (this.resourceSearchEnable) {
            HarmonyPillTabBar({
              tabs: ['名称识别', '过滤规则测试'],
              selectedIndex: this.testModeIdx,
              scrollable: false,
              onSelect: (idx: number) => {
                this.testModeIdx = idx;
                this.testErrorMessage = '';
              }
            })
          }
          HarmonyFormSectionHeader({ title: '输入待测信息' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 20 }) {
            Column() {
              HarmonyFormInputRow({
                label: this.resourceSearchEnable ? '标题 / 种子名' : '标题 / 文件名',
                value: this.recTitle,
                placeholder: '如 Dune.Part.Two.2024.2160p',
                onChange: (v: string) => { this.recTitle = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '副标题',
                value: this.recSubtitle,
                placeholder: '可选',
                onChange: (v: string) => { this.recSubtitle = v; }
              })

              if (this.testModeIdx === 0) {
                if (this.mediaSources.length > 0) {
                  HarmonyFormDivider()
                  Column({ space: 6 }) {
                    Text('识别数据源')
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                      .width('100%')
                    Scroll() {
                      Row({ space: 6 }) {
                        Text('自动')
                          .fontSize(12)
                          .fontWeight(this.selectedMediaSource.length === 0 ? FontWeight.Bold : FontWeight.Medium)
                          .fontColor(this.selectedMediaSource.length === 0 ? Color.White : mpPrimaryText(this.isDark))
                          .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                          .borderRadius(14)
                          .backgroundColor(this.selectedMediaSource.length === 0 ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
                          .onClick(() => { this.selectedMediaSource = ''; })

                        ForEach(this.mediaSources.filter((src: MpMediaSearchSource) => this.musicEnabled || MoviePilotRepository.allowsMediaSource(src.id)), (src: MpMediaSearchSource) => {
                          Text(src.displayName)
                            .fontSize(12)
                            .fontWeight(this.selectedMediaSource === src.id ? FontWeight.Bold : FontWeight.Medium)
                            .fontColor(this.selectedMediaSource === src.id ? Color.White : mpPrimaryText(this.isDark))
                            .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                            .borderRadius(14)
                            .backgroundColor(this.selectedMediaSource === src.id ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
                            .onClick(() => { this.selectedMediaSource = src.id; })
                        }, (src: MpMediaSearchSource) => `msrc_${src.id}`)
                      }
                    }
                    .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
                    .scrollBar(BarState.Off)
                    .width('100%')
                  }
                  .width('100%')
                  .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                }

                HarmonyFormDivider()

                Row() {
                  Text('临时自定义识别词（仅本次测试生效）')
                    .fontSize(14)
                    .fontColor(mpPrimaryText(this.isDark))
                    .layoutWeight(1)
                  SymbolGlyph($r(this.showCustomWords ? 'sys.symbol.chevron_up' : 'sys.symbol.chevron_down'))
                    .fontSize(13)
                    .fontColor([mpSecondaryText(this.isDark)])
                }
                .width('100%')
                .constraintSize({ minHeight: 48 })
                .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                .onClick(() => { this.showCustomWords = !this.showCustomWords; })

                if (this.showCustomWords) {
                  HarmonyFormDivider()
                  HarmonyFormMultilineRow({
                    label: '自定义规则',
                    value: this.recCustomWords,
                    placeholder: '每行一条，支持 屏蔽词 / A => B / 前 <> 后 >> EP',
                    minAreaHeight: 82,
                    onChange: (v: string) => { this.recCustomWords = v; }
                  })
                }
              } else {
                HarmonyFormDivider()
                Column({ space: 8 }) {
                  Text('优先级规则组')
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .width('100%')

                  if (this.ruleGroups.length === 0) {
                    Text('尚未配置优先级规则组，请先在服务端设置中创建')
                      .fontSize(12)
                      .fontColor('#F29B38')
                      .width('100%')
                  } else {
                    Scroll() {
                      Row({ space: 6 }) {
                        ForEach(this.ruleGroups, (group: MpFilterRuleGroup) => {
                          Text(group.name)
                            .fontSize(12)
                            .fontWeight(this.selectedRuleGroup === group.name ? FontWeight.Bold : FontWeight.Medium)
                            .fontColor(this.selectedRuleGroup === group.name ? Color.White : mpPrimaryText(this.isDark))
                            .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                            .borderRadius(14)
                            .backgroundColor(this.selectedRuleGroup === group.name ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
                            .onClick(() => { this.selectedRuleGroup = group.name; })
                        }, (group: MpFilterRuleGroup) => `rg_${group.name}`)
                      }
                    }
                    .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
                    .scrollBar(BarState.Off)
                    .width('100%')

                    if (this.selectedRuleGroupString().length > 0) {
                      Text(this.selectedRuleGroupString())
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(3)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                        .padding(10)
                        .borderRadius(10)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    }
                  }
                }
                .padding({ left: 16, right: 16, top: 10, bottom: 12 })
                .width('100%')
              }
            }.width('100%')
          }

          Button(this.recognizing
            ? (this.testModeIdx === 0 ? '识别中…' : '测试中…')
            : (this.testModeIdx === 0 ? '开始名称识别' : '开始规则测试'))
            .width('100%')
            .height(44)
            .borderRadius(22)
            .backgroundColor(this.accentHex)
            .fontColor(Color.White)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .enabled(
              !this.recognizing
              && this.recTitle.trim().length > 0
              && (this.testModeIdx === 0 || this.selectedRuleGroup.trim().length > 0)
            )
            .onClick(() => { this.executeRecognitionOrRuleTest(); })

          if (this.testErrorMessage.length > 0) {
            CinematicPanel({ panelPadding: 13, cornerRadius: 16 }) {
              Text(this.testErrorMessage)
                .fontSize(13)
                .fontColor('#E84855')
                .width('100%')
            }
          }

          if (this.recognizing) {
            HarmonySkeletonHost({ loadingLabel: '正在执行在线识别与解析' }) {
              CinematicPanel({ panelPadding: 16, cornerRadius: 20 }) {
                Row({ space: 12 }) {
                  HarmonySkeletonBlock({ blockWidth: 78, blockHeight: 112, cornerRadius: 11, shimmerSweep: true })
                  Column({ space: 8 }) {
                    HarmonySkeletonBlock({ blockWidth: '68%', blockHeight: 16, cornerRadius: 5 })
                    HarmonySkeletonBlock({ blockWidth: '52%', blockHeight: 12, cornerRadius: 4, tone: 'subtle' })
                    HarmonySkeletonBlock({ blockWidth: '80%', blockHeight: 12, cornerRadius: 4, tone: 'subtle' })
                    HarmonySkeletonBlock({ blockWidth: '58%', blockHeight: 12, cornerRadius: 4, tone: 'subtle' })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
              }
            }
          } else if (this.testModeIdx === 0 && this.recResult) {
            this.recognizeResultCardBuilder(this.recResult)
          } else if (this.testModeIdx === 1 && this.ruleTestResult) {
            this.ruleResultCardBuilder(this.ruleTestResult)
          }

          if (this.isWordsWorkspace() &&
            (this.testErrorMessage.length > 0 || this.recResult !== null || this.ruleTestResult !== null)) {
            Column() {
              CinematicPanel({ panelPadding: 13, cornerRadius: 16, interactive: true }) {
                Row({ space: 10 }) {
                  SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
                    .fontSize(17)
                    .fontColor([this.accentHex])
                  Text('去调整识别词')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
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
            .onClick(() => {
              this.wordTabIdx = 0;
              this.switchWordsWorkspaceTab('words');
            })
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 820 })
        .padding({ left: 16, right: 16, bottom: 44 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  recognizeResultCardBuilder(result: MpRecognizeResult) {
    CinematicPanel({ panelPadding: 15, cornerRadius: 20 }) {
      Column({ space: 12 }) {
        Row({ space: 12 }) {
          if (result.posterUrl.length > 0) {
            MpRemoteImage({
              src: result.posterUrl,
              imgWidth: 78,
              imgHeight: 112,
              imgRadius: 11,
              placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
            })
          }
          Column({ space: 6 }) {
            Row({ space: 6 }) {
              SymbolGlyph($r(result.matched ? 'sys.symbol.checkmark_circle_fill' : 'sys.symbol.magnifyingglass'))
                .fontSize(17)
                .fontColor([result.matched ? '#34C759' : '#F29B38'])
              Text(result.headline || result.title || '未识别到匹配媒体')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              if (result.type.length > 0) {
                NativeAdaptiveBadge({ text: result.type, tintHex: this.accentHex, filled: true })
              }
              if ((result.mediaSource ?? '').length > 0) {
                NativeAdaptiveBadge({ text: result.mediaSource ?? '', tintHex: '#5AC8FA' })
              }
              if ((result.voteAverage ?? 0) > 0) {
                NativeAdaptiveBadge({ text: `★ ${(result.voteAverage ?? 0).toFixed(1)}`, tintHex: '#F29B38' })
              }
              if ((result.category ?? '').length > 0) {
                NativeAdaptiveBadge({ text: result.category ?? '', tintHex: '#8E7BFF' })
              }
            }

            if (result.overview.length > 0) {
              Text(result.overview)
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
                .maxLines(3)
                .lineHeight(17)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }

            if (((result.mediaId ?? result.tmdbId ?? '').trim().length > 0) && result.type !== '音乐') {
              Row({ space: 4 }) {
                Text('查看媒体详情')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.accentHex)
                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(12)
                  .fontColor([this.accentHex])
              }
              .padding({ top: 2 })
              .onClick(() => { this.openRecognizedMediaDetail(result); })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .alignItems(VerticalAlign.Top)
        .width('100%')

        if ((result.metaFields ?? []).length > 0) {
          Divider().color(HarmonyThemeColors.divider(this.isDark))
          Text('元信息解析链路')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')

          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
            ForEach(result.metaFields ?? [], (field: MpRecognizeMetaField) => {
              Column({ space: 2 }) {
                Text(field.label)
                  .fontSize(11)
                  .fontColor(mpSecondaryText(this.isDark))
                Text(field.value)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .width('48.5%')
              .margin({ bottom: 8 })
              .padding(9)
              .borderRadius(10)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            }, (field: MpRecognizeMetaField) => `mf_${field.label}_${field.value}`)
          }
          .width('100%')
        }

        if ((result.applyWords ?? []).length > 0) {
          Divider().color(HarmonyThemeColors.divider(this.isDark))
          Column({ space: 6 }) {
            Text(`已命中识别词（${(result.applyWords ?? []).length}）`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpSecondaryText(this.isDark))
              .width('100%')
            ForEach(result.applyWords ?? [], (word: string, idx: number) => {
              Text(word)
                .fontSize(12)
                .fontColor('#8E7BFF')
                .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                .width('100%')
                .borderRadius(8)
                .backgroundColor(HarmonyAppearanceStore.withAlpha('#8E7BFF', this.isDark ? '20' : '12'))
            }, (word: string, idx: number) => `aw_${idx}_${word}`)
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  ruleResultCardBuilder(result: MpRuleTestResult) {
    CinematicPanel({ panelPadding: 15, cornerRadius: 20 }) {
      Column({ space: 11 }) {
        Row({ space: 10 }) {
          Stack() {
            SymbolGlyph($r(result.matched ? 'sys.symbol.checkmark_circle_fill' : 'sys.symbol.xmark'))
              .fontSize(result.matched ? 22 : 16)
              .fontColor([result.matched ? '#34C759' : '#E84855'])
          }
          .width(36).height(36).borderRadius(18)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(
            result.matched ? '#34C759' : '#E84855',
            this.isDark ? '24' : '16'
          ))

          Column({ space: 2 }) {
            Text(result.matched ? '命中优先级过滤规则' : '未命中过滤规则')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
            Text(result.subtitle)
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (result.matched && result.priority !== null) {
            NativeAdaptiveBadge({ text: `优先级 P${result.priority}`, tintHex: '#34C759', filled: true })
          }
        }
        .width('100%')

        if (result.tags.length > 0) {
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
            ForEach(result.tags, (tag: string, idx: number) => {
              NativeAdaptiveBadge({ text: tag, tintHex: '#8E7BFF' })
            }, (tag: string, idx: number) => `rt_${idx}_${tag}`)
          }
        }

        if (result.ruleDetail.length > 0) {
          Text(result.ruleDetail)
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')
            .padding(10)
            .borderRadius(10)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .copyOption(CopyOptions.LocalDevice)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
    }
  }

  build() {
    Column({ space: 10 }) {
      if (this.currentSection() === 'words') {
        NativeBackHeader({
          contentMaxWidth: 820,
          title: this.pageTitle(),
          trailingText: this.savingWords ? '保存中' : '保存',
          trailingPrimary: true,
          onBack: () => this.onBack(),
          onTrailingClick: () => this.saveWords()
        })
      } else if (this.currentSection() === 'logs') {
        NativeBackHeader({
          contentMaxWidth: 820,
          title: this.pageTitle(),
          trailingText: '复制',
          trailingPrimary: false,
          onBack: () => this.onBack(),
          onTrailingClick: () => { this.copyFilteredLogsToClipboard(); }
        })
      } else if (this.currentSection() === 'recognize' &&
        (this.recTitle.length > 0 || this.recSubtitle.length > 0 || this.recResult !== null || this.ruleTestResult !== null)) {
        NativeBackHeader({
          contentMaxWidth: 820,
          title: this.pageTitle(),
          trailingText: '清空',
          trailingPrimary: false,
          onBack: () => this.onBack(),
          onTrailingClick: () => {
            this.recTitle = '';
            this.recSubtitle = '';
            this.recCustomWords = '';
            this.showCustomWords = false;
            this.recResult = null;
            this.ruleTestResult = null;
            this.testErrorMessage = '';
          }
        })
      } else {
        NativeBackHeader({
          contentMaxWidth: 820,
          title: this.pageTitle(),
          onBack: () => this.onBack()
        })
      }

      if (this.isWordsWorkspace()) {
        HarmonyPillTabBar({
          tabs: ['词表规则', '识别测试'],
          selectedIndex: this.currentSection() === 'recognize' ? 1 : 0,
          scrollable: false,
          onSelect: (idx: number) => {
            this.switchWordsWorkspaceTab(idx === 1 ? 'recognize' : 'words');
          }
        })
      }

      if (this.notice.length > 0) {
        Text(this.notice)
          .fontSize(12)
          .fontColor(this.noticeIsError ? '#E84855' : '#34C759')
          .padding({ left: 16, right: 16 })
          .width('100%')
      }

      if (this.currentSection() === 'words') {
        HarmonyPillTabBar({
          tabs: WORD_CATEGORIES.map((c: WordCategoryDef) => c.label),
          selectedIndex: this.wordTabIdx,
          scrollable: true,
          onSelect: (idx: number) => {
            this.wordTabIdx = idx;
            this.wordGuideExpanded = false;
            const key = this.activeWordCategory().settingKey;
            const cached = this.wordDrafts.get(key);
            if (cached !== undefined) {
              this.wordContent = cached;
              this.loading = false;
            } else {
              this.loadCurrentSection();
            }
          }
        })

        Scroll() {
          Column() {
            Column({ space: 14 }) {
              CinematicPanel({ panelPadding: 0, cornerRadius: 20 }) {
                Column() {
                  Column({ space: 8 }) {
                    Row({ space: 8 }) {
                      Text(this.activeWordCategory().title)
                        .fontSize(16)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(mpPrimaryText(this.isDark))
                        .layoutWeight(1)
                      if (this.loading) {
                        HarmonySkeletonHost({ loadingLabel: '正在读取词表条数' }) {
                          HarmonySkeletonBlock({ blockWidth: 46, blockHeight: 20, cornerRadius: 10, tone: 'subtle' })
                        }
                      } else {
                        NativeAdaptiveBadge({ text: `${this.wordLineCount()} 条`, tintHex: this.accentHex })
                      }
                      if (this.isWordsWorkspace()) {
                        Row({ space: 4 }) {
                          SymbolGlyph($r('sys.symbol.magnifyingglass'))
                            .fontSize(13)
                            .fontColor([this.accentHex])
                          Text('去验证')
                            .fontSize(12)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(this.accentHex)
                        }
                        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                        .borderRadius(14)
                        .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '24' : '16'))
                        .onClick(() => { this.openQuickVerificationFromWords(); })
                      }
                    }.width('100%')

                    Text(this.activeWordCategory().description)
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                      .lineHeight(18)
                      .width('100%')
                  }
                  .width('100%')
                  .padding({ left: 16, right: 16, top: 14, bottom: 12 })

                  HarmonyFormDivider()

                  if (this.loading) {
                    HarmonySkeletonHost({ loadingLabel: '正在加载词表规则内容' }) {
                      Column({ space: 10 }) {
                        HarmonySkeletonBlock({ blockWidth: '72%', blockHeight: 13, cornerRadius: 4 })
                        HarmonySkeletonBlock({ blockWidth: '54%', blockHeight: 13, cornerRadius: 4, tone: 'subtle' })
                        HarmonySkeletonBlock({ blockWidth: '84%', blockHeight: 13, cornerRadius: 4, tone: 'subtle' })
                        HarmonySkeletonBlock({ blockWidth: '42%', blockHeight: 13, cornerRadius: 4, tone: 'subtle' })
                      }
                      .width('100%')
                      .height(170)
                      .padding(16)
                      .alignItems(HorizontalAlign.Start)
                    }
                  } else if (this.activeWordCategory().settingKey === 'EpisodeFormatRuleTable') {
                    Column({ space: 10 }) {
                      if (this.episodeRules.length === 0) {
                        Text('暂无集数定位规则，点击下方按钮新增。')
                          .fontSize(13)
                          .fontColor(mpSecondaryText(this.isDark))
                          .width('100%')
                          .textAlign(TextAlign.Center)
                          .padding({ top: 18, bottom: 10 })
                      } else {
                        ForEach(this.episodeRules, (rule: MpEpisodeFormatRule, idx: number) => {
                          if (idx > 0) {
                            HarmonyFormDivider()
                          }
                          Row({ space: 10 }) {
                            Column({ space: 4 }) {
                              Row({ space: 6 }) {
                                Text(rule.name || `规则 ${idx + 1}`)
                                  .fontSize(14)
                                  .fontWeight(FontWeight.Medium)
                                  .fontColor(mpPrimaryText(this.isDark))
                                  .maxLines(1)
                                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                                if (rule.minFileSizeMb > 0) {
                                  NativeAdaptiveBadge({ text: `>= ${rule.minFileSizeMb} MiB`, tintHex: this.accentHex })
                                }
                              }
                              Text(rule.pattern)
                                .fontSize(12)
                                .fontColor(mpSecondaryText(this.isDark))
                                .maxLines(2)
                                .textOverflow({ overflow: TextOverflow.Ellipsis })
                            }
                            .alignItems(HorizontalAlign.Start)
                            .layoutWeight(1)
                            .onClick(() => { this.openEpisodeRuleEditor(idx); })

                            Toggle({ type: ToggleType.Switch, isOn: rule.enabled })
                              .selectedColor(this.accentHex)
                              .onChange((checked: boolean) => { this.toggleEpisodeRuleEnabled(idx, checked); })

                            Button() {
                              SymbolGlyph($r('sys.symbol.trash')).fontSize(16).fontColor(['#FF453A'])
                            }
                            .width(40)
                            .height(40)
                            .borderRadius(12)
                            .backgroundColor(HarmonyAppearanceStore.withAlpha('#FF453A', this.isDark ? '22' : '14'))
                            .accessibilityText(`删除规则 ${rule.name}`)
                            .onClick(() => { this.removeEpisodeRule(idx); })
                          }
                          .width('100%')
                          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                          .alignItems(VerticalAlign.Center)
                        }, (rule: MpEpisodeFormatRule, idx: number) => `eprule_${idx}_${rule.name}_${rule.pattern}_${rule.enabled}_${rule.minFileSizeMb}`)
                      }

                      Row() {
                        Button('+ 新增集数定位规则')
                          .width('100%')
                          .height(42)
                          .borderRadius(14)
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(mpOnAccentText(this.accentHex))
                          .backgroundColor(this.accentHex)
                          .onClick(() => { this.openEpisodeRuleEditor(-1); })
                      }
                      .width('100%')
                      .padding({ left: 16, right: 16, top: 4, bottom: 14 })
                    }
                    .width('100%')
                  } else {
                    HarmonyFormMultilineRow({
                      label: '词表内容',
                      subtitle: this.activeWordCategory().inlineHint,
                      value: this.wordContent,
                      placeholder: this.activeWordCategory().placeholder,
                      minAreaHeight: 160,
                      onChange: (v: string) => {
                        this.wordContent = v;
                        this.wordDrafts.set(this.activeWordCategory().settingKey, v);
                      }
                    })
                  }
                }.width('100%')
              }

              Column() {
                CinematicPanel({ panelPadding: 14, cornerRadius: 18, interactive: true }) {
                  Column({ space: 10 }) {
                    Row() {
                      Text(`ⓘ ${this.activeWordCategory().exampleTitle}`)
                        .fontSize(14)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(mpPrimaryText(this.isDark))
                        .layoutWeight(1)
                      Text(this.wordGuideExpanded ? '收起' : '展开')
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.accentHex)
                    }
                    .width('100%')
                    .onClick(() => { this.wordGuideExpanded = !this.wordGuideExpanded; })

                    if (this.wordGuideExpanded) {
                      Text(this.activeWordCategory().examples)
                        .fontSize(12)
                        .fontColor(mpPrimaryText(this.isDark))
                        .lineHeight(21)
                        .width('100%')
                        .padding(12)
                        .borderRadius(12)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))

                      Text(this.activeWordCategory().guideNote)
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                        .lineHeight(18)
                        .width('100%')
                    }
                  }
                }
              }.width('100%')
            }
            .width('100%')
            .constraintSize({ maxWidth: 820 })
            .padding({ left: 16, right: 16, bottom: 44 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
        }
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')
      } else if (this.currentSection() === 'recognize') {
        this.recognizeAndRuleSectionBuilder()
      } else if (this.currentSection() === 'network') {
        if (this.loading && this.netRows.length === 0) {
          HarmonyCardGridSkeleton({
            variant: 'scheduler',
            fillViewport: true,
            bottomPadding: 44
          })
        } else if (this.netRows.length === 0) {
          Refresh({ refreshing: $$this.refreshingSection }) {
            Scroll() {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.worldclock')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
                Text('暂无网络测试目标').fontSize(14).fontColor(mpSecondaryText(this.isDark))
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
            this.loadCurrentSection().finally(() => {
              if (!this.disposed) { this.refreshingSection = false; }
            });
          })
          .layoutWeight(1)
        } else {
          Refresh({ refreshing: $$this.refreshingSection }) {
            Grid() {
            ForEach(this.netRows, (row: HarmonyNetTestRow) => {
              GridItem() {
                CinematicPanel({ panelPadding: 13, cornerRadius: 16 }) {
                  Row({ space: 12 }) {
                    Column({ space: 4 }) {
                      Text(row.name)
                        .fontSize(15)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(mpPrimaryText(this.isDark))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (row.address.length > 0) {
                        Text(row.address)
                          .fontSize(12)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      if (row.tested && row.summary.length > 0) {
                        Text(row.summary)
                          .fontSize(12)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(row.ok ? '#34C759' : '#E84855')
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    Row({ space: 5 }) {
                      if (row.isTesting) {
                        LoadingProgress()
                          .width(14)
                          .height(14)
                          .color(mpPrimaryText(this.isDark))
                      } else {
                        SymbolGlyph($r('sys.symbol.bolt'))
                          .fontSize(12)
                          .fontColor([mpPrimaryText(this.isDark)])
                      }
                      Text('测速')
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(mpPrimaryText(this.isDark))
                    }
                    .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                    .borderRadius(16)
                    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    .border({ width: 0.6, color: HarmonyThemeColors.borderSubtle(this.isDark), radius: 16 })
                    .opacity((this.testingNetId.length > 0 || this.isTestingAllNet) && !row.isTesting ? 0.5 : 1.0)
                    .enabled(this.testingNetId.length === 0 && !this.isTestingAllNet)
                    .onClick(() => {
                      if (this.testingNetId.length === 0 && !this.isTestingAllNet) {
                        this.runSingleNetTest(row.id);
                      }
                    })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
              }
            }, (row: HarmonyNetTestRow) => `${row.id}_${row.tested}_${row.ok}_${row.isTesting}_${row.summary}`)
          }
          .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
          .columnsGap(10)
          .rowsGap(10)
          .padding({ left: 16, right: 16, bottom: 112 })
          .scrollBar(BarState.Off)
          .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
            HarmonyBottomNavScrollBridge.reportScrollDelta(
              'diagnostics',
              scrollOffset,
              scrollState === ScrollState.Scroll,
              scrollState === ScrollState.Fling
            );
          })
          .onReachStart(() => {
            HarmonyBottomNavScrollBridge.reportReachBoundary('diagnostics', 'start');
          })
          .onReachEnd(() => {
            HarmonyBottomNavScrollBridge.reportReachBoundary('diagnostics', 'end');
          })
          .width('100%')
          .height('100%')
          }
          .onRefreshing(() => {
            this.loadCurrentSection().finally(() => {
              if (!this.disposed) { this.refreshingSection = false; }
            });
          })
          .layoutWeight(1)
        }
      } else if (this.initialSection === 'check') {
        this.healthCheckSectionBuilder()
      } else if (this.initialSection === 'logs') {
        this.liveLogsSectionBuilder()
      } else {
        if (this.loading && this.schedulers.length === 0) {
          HarmonyCardGridSkeleton({
            variant: 'scheduler',
            fillViewport: true,
            bottomPadding: 44
          })
        } else if (this.schedulers.length === 0) {
          Refresh({ refreshing: $$this.refreshingSection }) {
            Scroll() {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.clock')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
                Text('暂无后台定时服务记录').fontSize(14).fontColor(mpSecondaryText(this.isDark))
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
            this.loadCurrentSection().finally(() => {
              if (!this.disposed) { this.refreshingSection = false; }
            });
          })
          .layoutWeight(1)
        } else {
          Refresh({ refreshing: $$this.refreshingSection }) {
            Grid() {
            ForEach(this.schedulers, (s: MpSchedulerItem) => {
              GridItem() {
                CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                  Row({ space: 10 }) {
                    Column({ space: 3 }) {
                      Text(s.name).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                      Text(`${s.provider} · 下次 ${s.nextRun || '等待调度'}`).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                    Button(this.runningSchedulerIds.includes(s.id) ? '运行中…' : '运行')
                      .height(34).padding({ left: 12, right: 12 }).borderRadius(17)
                      .fontSize(12).fontWeight(FontWeight.Medium)
                      .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2C' : '1A'))
                      .fontColor(this.accentHex)
                      .enabled(!this.runningSchedulerIds.includes(s.id))
                      .opacity(this.runningSchedulerIds.includes(s.id) ? 0.6 : 1.0)
                      .onClick(async () => {
                        if (this.runningSchedulerIds.includes(s.id)) { return; }
                        this.runningSchedulerIds = this.runningSchedulerIds.concat([s.id]);
                        try {
                          const ok = await MoviePilotRepository.shared().runScheduler(s.id);
                          if (!this.disposed) {
                            this.noticeIsError = !ok;
                            this.notice = ok ? `已触发定时任务「${s.name}」` : '触发失败';
                          }
                        } catch {
                          if (!this.disposed) {
                            this.noticeIsError = true;
                            this.notice = '触发失败';
                          }
                        } finally {
                          this.runningSchedulerIds = this.runningSchedulerIds.filter((id: string) => id !== s.id);
                        }
                      })
                  }.width('100%')
                }
              }
            }, (s: MpSchedulerItem) => s.id)
          }
          .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
          .columnsGap(10)
          .rowsGap(10)
          .padding({ left: 16, right: 16, bottom: 112 })
          .scrollBar(BarState.Off)
          .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
            HarmonyBottomNavScrollBridge.reportScrollDelta(
              'diagnostics',
              scrollOffset,
              scrollState === ScrollState.Scroll,
              scrollState === ScrollState.Fling
            );
          })
          .onReachStart(() => {
            HarmonyBottomNavScrollBridge.reportReachBoundary('diagnostics', 'start');
          })
          .onReachEnd(() => {
            HarmonyBottomNavScrollBridge.reportReachBoundary('diagnostics', 'end');
          })
          .width('100%')
          .height('100%')
          }
          .onRefreshing(() => {
            this.loadCurrentSection().finally(() => {
              if (!this.disposed) { this.refreshingSection = false; }
            });
          })
          .layoutWeight(1)
        }
      }

      Blank().width(0).height(0).bindSheet($$this.showEpisodeRuleSheet, this.episodeRuleEditorSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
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
  }
}
