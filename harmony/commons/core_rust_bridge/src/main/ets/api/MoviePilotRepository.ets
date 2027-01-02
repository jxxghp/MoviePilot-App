import { systemDateTime } from '@kit.BasicServicesKit';
import {
  PluginSourceInstallOutcome,
  PluginSourceOptions,
  isValidPluginSourceId,
  parsePluginSourceInstallResponse,
  parsePluginSourceOptionsResponse,
  safePluginSourceUrl
} from './PluginSourceBinding';
import { SitePolicy } from './SitePolicy';
import { userChannels, userCategories, userFeatures } from './UserFormOptions';
import { NativePasskeyAuthenticator } from './NativePasskeyAuthenticator';
import { NativePasskeyProtocol, NativePasskeyInfo, NativePasskeyAvailability } from './NativePasskeyProtocol';
import { image } from '@kit.ImageKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util, JSON as StorageJSON } from '@kit.ArkTS';
import { PlaybackRouteCandidate, RustCoreBridge } from '../bridge/RustCoreBridge';
import { NativeRcpTransport, NativeHttpResponse, SseEventChunk, NativeSsePostRequest, ByteRangeFetchResult } from '../network/NativeRcpTransport';
import { NativeHuksStore, PersistedAuthSession, SavedCredentialPair } from '../security/NativeHuksStore';
import { CloudflareAccessOAuthManager } from './CloudflareAccessOAuthManager';
import { PasskeyAuthManager } from './PasskeyAuthManager';
import { HarmonyPlaybackProgressReporter } from './HarmonyPlaybackProgressReporter';
import { HarmonyPlaybackRouteResolver } from './HarmonyPlaybackRouteResolver';
import { SubscribeAirScheduleCache, SubscribeAirSnapshot, SubscribeAirInput } from './SubscribeAirSchedule';
import { SiteEditor, SiteDraft } from './SiteEditor';
import { DownloadClient, DownloadTarget, DownloadTaskSettings, DownloadSourcePlan, editableDownload } from './DownloadTaskSettings';
import { HarmonyPermissionState, parseHarmonyPermissions, harmonyPermissionAllows } from './HarmonyPermissions';
import { AgentConversationCodec, AgentConversationHistory } from './AgentConversationModel';
import { AgentHistoryProtocol, AgentHistoryRejected } from './AgentHistoryProtocol';
import { AgentConversationCallbacks } from './AgentConversationCallbacks';
import { AgentConversationController } from './AgentConversationController';
import {
  ResourceSearchBusinessError,
  ResourceSearchStreamError,
  ResourceSearchStreamProgress,
  ResourceSearchStreamReducer
} from './ResourceSearchStream';

/** 创建权限尚未完成校验的状态，兼容脱离 ArkUI 的仓库测试夹具。 */
function newUnknownPermissionState(): HarmonyPermissionState {
  return { status: 'unknown' };
}

/** 创建正在等待用户资料响应的状态。 */
function newLoadingPermissionState(): HarmonyPermissionState {
  return { status: 'loading' };
}

/** 认证阶段身份结果；未提交前不代表活动会话。 */
export interface MpLoginResult {
  serverUrl?: string;
  authAttempt?: number;
  sessionGeneration?: number;
  success: boolean;
  requiresOtp: boolean;
  canceled?: boolean;
  token: string;
  userName: string;
  isSuperuser: boolean;
  avatar: string;
  userLevel?: number;
  permissionState?: HarmonyPermissionState;
  message: string;
}

export interface MpUsageReportingConfig {
  enabled: boolean;
  serverHost: string;
}

/** 媒体卡片保留服务端身份和可空的真实观看数据，库存不代表已看完。 */
export interface MpMediaItem {
  id: string;
  mediaId: string;
  tmdbId: string;
  doubanId: string;
  title: string;
  enTitle: string;
  year: string;
  type: string;
  overview: string;
  vote: number;
  posterUrl: string;
  backdropUrl: string;
  logoUrl: string;
  source: string;
  inLibrary: boolean;
  serverItemType?: string;
  played?: boolean;
  unplayedCount?: number;
  favorite?: boolean;
  subtitle: string;
  percent: number;
  serverName: string;
  playUrl: string;
  serverItemId?: string;
  imdbId?: string;
  tvdbId?: string;
  /** 合集标识（TMDB Collection ID 等）。 */
  collectionId?: string;
  /** 音乐条目子类型（如 `'album'` / `'artist'` / `'track'`）。 */
  musicType?: string;
  /** 音乐专辑标识。 */
  albumId?: string;
  /** 音乐条目对应的艺人名称。 */
  artistName?: string;
}

/** 热门订阅的排序与类型、最低评分由服务端处理。 */
export interface MpPopularSubscriptionFilters {
  sort: string;
  genreId: number;
  minRating: number;
}

/** 热门推荐卡保留榜单身份和订阅人数；详情仍使用统一媒体卡模型。 */
export interface MpPopularSubscription {
  key: string;
  media: MpMediaItem;
  popularity: number;
}

/** 服务端的空页表示读完；筛选后的短页仍可继续。 */
export interface MpPopularSubscriptionPage {
  items: MpPopularSubscription[];
  hasMore: boolean;
}

/** 只在整剧或单季展示其自身的非负未看集数，不从库存或进度推算。 */
export function mediaServerUnplayedEpisodeCount(item: MpMediaItem): number | undefined {
  const kind = (item.serverItemType ?? '').toLowerCase();
  const count = item.unplayedCount;
  if (kind !== 'series' && kind !== 'season') { return undefined; }
  return count !== undefined && Number.isInteger(count) && count >= 0 ? count : undefined;
}

/** 最新入库与媒体库共用观看语义：正数计数优先，明确看完后才显示勾选。 */
export function mediaServerShowsWatchedBadge(item: MpMediaItem): boolean {
  return item.played === true && (mediaServerUnplayedEpisodeCount(item) ?? 0) === 0;
}

export interface MpCastMember {
  id: string;
  name: string;
  character: string;
  profileUrl: string;
  /** 人物数据源标识（`'themoviedb'` / `'douban'` / `'bangumi'` / `'anilist'`）。 */
  source?: string;
}

export interface MpSeasonInfo {
  seasonNumber: number;
  name: string;
  episodeCount: number;
  airDate: string;
  posterUrl: string;
  overview: string;
}

export interface MpMediaDetailBundle {
  item: MpMediaItem;
  cast: MpCastMember[];
  seasons: MpSeasonInfo[];
}

/** 单类服务器更新状态（主程序或站点资源），由服务端后台检查维护。 */
export interface MpSystemUpdateItem {
  type: string;
  state: string;
  currentVersion: string;
  version: string;
  frontendVersion: string;
  currentAuthVersion: string;
  authVersion: string;
  currentIndexerVersion: string;
  indexerVersion: string;
  releaseName: string;
  releaseNotes: string;
  publishedAt: string;
  checkedAt: string;
  downloadedBytes: number;
  totalBytes: number;
  progress: number;
  error: string;
  canUpdate: boolean;
  canInstall: boolean;
}

/** 服务器更新动作的请求体。 */
interface MpSystemUpdateTargetPayload {
  target: string;
}

/** 服务器后台更新聚合状态，App 只读取服务端状态，不自行判断版本。 */
export interface MpSystemUpdateStatus {
  supportsBatchUpdate: boolean;
  autoUpdate: boolean;
  autoUpdateResource: boolean;
  state: string;
  currentVersion: string;
  version: string;
  frontendVersion: string;
  releaseName: string;
  releaseNotes: string;
  publishedAt: string;
  checkedAt: string;
  downloadedBytes: number;
  totalBytes: number;
  progress: number;
  error: string;
  canUpdate: boolean;
  canInstall: boolean;
  updates: MpSystemUpdateItem[];
}

/** 实时下载器采样。缺失、失败或无效的字段不与真实零值混用。 */
export interface MpDownloaderSample {
  down?: number;
  up?: number;
  downloaded?: number;
  uploaded?: number;
}

/** 仪表盘的汇总快照，实时卡片独立轮询。 */
export interface MpDashboardStats {
  movieCount: number;
  tvCount: number;
  episodeCount: number;
  userCount: number;
  musicCount?: number;
  movieMonthly?: number;
  tvMonthly?: number;
  episodeMonthly?: number;
  musicMonthly?: number;
  storageUsedBytes: number;
  storageTotalBytes: number;
  downloadSpeed: number;
  uploadSpeed: number;
  downloadSize: number;
  uploadSize: number;
  memoryPercent: number;
  memoryUsedBytes: number;
  transferCounts: number[];
  scheduleCount: number;
}

/** 一张插件仪表板卡片的目录项及稳定身份。 */
export interface MpPluginDashboardMeta {
  id: string;
  key: string;
  name: string;
}

/** 当前实例返回的可原生渲染仪表板卡片。 */
export interface MpPluginDashboardData {
  name: string;
  title: string;
  subtitle: string;
  showBorder: boolean;
  elements: Object[];
}

export interface MpCommunityMedal {
  id: string;
  title: string;
  subtitle: string;
  category: string;
  tier: number;
  earned: boolean;
  earnedDate: string;
  frontAsset: string;
  backAsset: string;
  badgeAsset: string;
  metricLabel: string;
  worn?: boolean;
  criteria?: string;
  facts?: string[];
}

export interface MpCommunityState {
  githubLogin: string;
  earnedCount: number;
  totalCount: number;
  wornMedalId?: string;
  medals: MpCommunityMedal[];
}

/** 展开的日历事件；保留订阅归属以复用正确来源的详情入口。 */
export interface MpCalendarEpisodeItem {
  id: string;
  subscription: MpSubscribeItem;
  episodeTitle: string;
  airDate: string;
  episodeNumber: number;
}

export interface MpWorkflowActionNode {
  id: string;
  name: string;
  type: string;
  description?: string;
  posX: number;
  posY: number;
  dataJson?: string;
  timeout?: number;
  failPolicy?: string;
}

export interface MpWorkflowFlowEdge {
  id: string;
  source: string;
  target: string;
  animated?: boolean;
  condition?: string;
}

export interface MpWorkflowActionDef {
  type: string;
  name: string;
  description: string;
  dataJson: string;
}

export interface MpWorkflowShareItem {
  id: number;
  name: string;
  shareTitle: string;
  shareComment: string;
  shareUser: string;
  count: number;
  rawJson: string;
}

/** 渠道授权成员记录（兼容旧摘要字段并补全 V3 角色、权限与版本时间戳）。 */
export interface MpAuthorizationItem {
  id: string;
  channel: string;
  name: string;
  status: string;
  createdAt: string;
  expiresAt: string;
  approved: boolean;
  notificationId?: string;
  source?: string;
  senderId?: string;
  displayName?: string;
  role?: string;
  scopes?: string[];
  linkedUsername?: string;
  origin?: string;
  updatedAt?: number;
  channelEnabled?: boolean;
}

/** 渠道授权可选通知实例摘要。 */
export interface MpAuthorizationChannel {
  id: string;
  name: string;
  channel: string;
  enabled: boolean;
}

/** 渠道授权完整快照（成员列表 + 可选通知实例）。 */
export interface MpAuthorizationSnapshot {
  members: MpAuthorizationItem[];
  channels: MpAuthorizationChannel[];
}

/** 批量渠道授权操作目标项。 */
export interface MpAuthorizationBatchTarget {
  id: string;
  expectedUpdatedAt: number;
}

/** 批量渠道授权操作结果。 */
export interface MpAuthorizationBatchResult {
  members: MpAuthorizationItem[];
  deletedIds: string[];
}

export interface MpAuthorizationCode {
  code: string;
  expiresIn: number;
  message: string;
}

/** 带 HTTP 状态码的接口请求错误，用于明确识别 409 版本冲突等服务端状态。 */
export class MpApiError extends Error {
  status: number;
  detail: string;

  constructor(message: string, status: number = 0, detail: string = '') {
    super(message);
    this.name = 'MpApiError';
    this.status = status;
    this.detail = detail;
  }
}

/** 判断错误是否为服务端 409 版本冲突。 */
export function isMpConflictError(error: Object | null | undefined): boolean {
  return error instanceof MpApiError && error.status === 409;
}

/** 管理员存储实例完整配置（含连接配置对象与原始 JSON）。 */
export interface MpAdminStorageConfig {
  id: string;
  type: string;
  name: string;
  config: Record<string, Object>;
  rawConfigJson: string;
}

/** 判断管理员存储实例是否已完成配置（本地存储默认视为已配置）。 */
export function isStorageConfigured(item: MpAdminStorageConfig): boolean {
  return item.type === 'local' || Object.keys(item.config).length > 0;
}

/** 获取管理员存储实例的稳定引用标识。 */
export function adminStorageReference(item: MpAdminStorageConfig): string {
  return item.id.length > 0 ? item.id : item.type;
}

/** 可新增存储类型目录项（对应 `/api/v1/storage/catalog`）。 */
export interface MpStorageCatalogOption {
  type: string;
  name: string;
  nameI18n: string;
  icon: string;
  remote: boolean;
}

/** 存储实例元数据保存载荷（仅允许 id、type、name，严禁携带 config）。 */
export interface MpStorageInstancePayload {
  id: string;
  type: string;
  name: string;
}

/** 存储统一管理响应（对应 `/api/v1/storage/manage`）。 */
export interface MpStorageManageResult {
  success: boolean;
  message: string;
  data: Record<string, Object> | null;
}

/** 存储空间容量统计。 */
export interface MpStorageUsage {
  total: number;
  available: number;
}

/** 共享渠道连接摘要（对应 V3 `/api/v1/notification/channels`）。 */
export interface MpChannelConnectionInfo {
  id: string;
  name: string;
  provider: string;
  mode: string;
  identityNamespace: string;
  enabled: boolean;
  revision: number;
  credentialStatus: string;
  inboundTokenConfigured: boolean;
  canRotateCredential: boolean;
}

/** 通知发送时间窗口（24 小时制 `HH:MM`）。 */
export interface MpNotificationSendTime {
  start: string;
  end: string;
}

/** 通知渠道单条投递规则。 */
export interface MpNotificationRule {
  name: string;
  sendTime: MpNotificationSendTime | null;
  messageTypes: string[];
  enabled: boolean;
  audience: string;
  audiences: string[];
  kind: string;
  target: string | null;
  threadId: string | null;
  fallbackOnly: boolean;
  legacyUsernames: string[];
  ownerIdentity: string | null;
}

/** 共享连接关联的通知投递路由。 */
export interface MpNotificationRoute {
  connectionId: string;
  identityNamespace: string;
  enabled: boolean;
  messageTypes: string[];
  rules: MpNotificationRule[] | null;
  revision: number;
}

/** 交互策略匹配规则（自动下载规则基类）。 */
export interface MpInteractionMatch {
  name: string;
  kind: string;
  target: string | null;
  enabled: boolean;
}

/** 机器人交互准入规则（含授予的业务权限范围）。 */
export interface MpAdmissionRule {
  name: string;
  kind: string;
  target: string | null;
  enabled: boolean;
  scopes: string[];
}

/** 共享连接关联的机器人交互策略。 */
export interface MpInteractionPolicy {
  connectionId: string;
  identityNamespace: string;
  enabled: boolean;
  platformOptions: Record<string, Object>;
  admission: string;
  admissionRules: MpAdmissionRule[];
  autoDownload: string;
  autoDownloadRules: MpInteractionMatch[];
  revision: number;
}

/** 渠道平台能力声明。 */
export interface MpChannelPlatformCapabilities {
  ruleKinds: string[];
  targetKinds: string[];
  accountTargets: boolean;
  legacyUsernames: boolean;
  threadId: boolean;
  ruleLabels: Record<string, string>;
  targetLabels: Record<string, string>;
  interactionForm: string | null;
  inboundToken: boolean;
  loginManagement: boolean;
  credentialLabel: string;
  credentialAction: string;
}

/** 新版通知与机器人交互渠道设置聚合视图。 */
export interface MpChannelSettings {
  connections: MpChannelConnectionInfo[];
  notifications: MpNotificationRoute[];
  interactions: MpInteractionPolicy[];
  notificationTargetKinds: Record<string, string[]>;
  admissionModes: Record<string, string[]>;
  ruleKinds: Record<string, string[]>;
  orders: Record<string, string[]>;
  providers: Record<string, string>;
  capabilities: Record<string, MpChannelPlatformCapabilities>;
  canEditProviderConfig: boolean;
  canDeleteConnections: boolean;
}

/** 投递规则可选本地账号项。 */
export interface MpNotificationRuleAccount {
  identity: string;
  name: string;
}

/** 连接表单读取快照（含版本、非敏感字段回显与可编辑字段白名单）。 */
export interface MpChannelConnectionForm {
  revision: number;
  values: Record<string, Object>;
  editableFields: string[];
}

/** 更新共享连接请求载荷。 */
export interface MpChannelConnectionEditPayload {
  name: string;
  enabled: boolean;
  providerConfig?: Record<string, Object>;
  inboundToken?: string;
  expectedRevision: number;
}

/** 删除共享连接前的关联成员与任务引用统计。 */
export interface MpChannelConnectionReferences {
  memberCount: number;
  taskCount: number;
}

/** 更新通知投递路由请求载荷。 */
export interface MpNotificationRouteEditPayload {
  enabled: boolean;
  messageTypes?: string[];
  rules?: MpNotificationRule[];
  expectedRevision: number;
}

/** 更新机器人交互策略请求载荷。 */
export interface MpInteractionPolicyEditPayload {
  enabled: boolean;
  platformOptions?: Record<string, Object>;
  admission?: string;
  admissionRules?: MpAdmissionRule[];
  autoDownload?: string;
  autoDownloadRules?: MpInteractionMatch[];
  expectedRevision: number;
}

/** 凭据核验与轮换结果。 */
export interface MpChannelCredentialRotateResult {
  success: boolean;
  message: string;
  connection: MpChannelConnectionInfo | null;
}

/** 通知渠道统一管理响应（用于微信客服登录态与 AppPush 轮换等）。 */
export interface MpChannelManageResult {
  success: boolean;
  message: string;
  data: Record<string, Object> | null;
}

/** 全局通知消息类型范围开关项（对应 `NotificationSwitchs`）。 */
export interface MpNotificationSwitchItem {
  type: string;
  action: string;
  missingUser: string;
}

/** 订阅表单候选值，保存原始标识而非界面标题。 */
export interface MpSubscribeOption {
  value: string;
  label: string;
}

/** 订阅列表及文件详情共用条目，保留媒体来源与逐集信息以定位首个缺集。 */
export interface MpSubscribeItem extends SubscribeAirInput {
  id: number;
  name: string;
  year: string;
  type: string;
  season: number;
  /** 后端是否明确返回季号，区分特别篇（`0`）与缺失季号（`null`）。 */
  hasSeason?: boolean;
  totalEpisode: number;
  lackEpisode: number;
  state: string;
  posterUrl: string;
  backdropUrl: string;
  vote: number;
  description: string;
  savePath: string;
  quality: string;
  resolution: string;
  effect?: string;
  audioQuality?: string;
  audioFormat?: string;
  minBitrate?: number;
  minBitDepth?: number;
  minSampleRate?: number;
  bestVersion?: boolean;
  bestVersionFull?: boolean;
  keyword?: string;
  mediaCategory?: string;
  startEpisode?: number;
  episodeGroup?: string;
  mediaSource?: string;
  mediaId?: string;
  completedEpisode?: number;
  note?: number[];
  currentPriority?: number;
  episodePriority?: Record<string, number>;
  downloader?: string;
  sites?: number[];
  filterGroups?: string[];
  include?: string;
  exclude?: string;
  customWords?: string;
  searchImdbid?: boolean;
  showEditDialog?: boolean;
  interval?: number;
  date?: string;
  lastUpdate?: string;
  rawJson?: string;
}

/** 各媒体类型订阅数量汇总（对应服务端 `SubscribeTypeCounts`）。 */
export interface MpSubscribeTypeCounts {
  all: number;
  movie: number;
  tv: number;
  music: number;
}

/** 分页订阅查询结果（对应服务端 `GET /api/v1/subscribe/page`）。 */
export interface MpSubscribePageResult {
  items: MpSubscribeItem[];
  total: number;
  page: number;
  count: number;
  hasMore: boolean;
  typeCounts: MpSubscribeTypeCounts;
}

export interface MpSiteItem {
  id: number;
  name: string;
  domain: string;
  url: string;
  isActive: boolean;
  uploadBytes: number;
  downloadBytes: number;
  ratio: number;
  seeding: number;
  seedingSizeBytes: number;
  bonus: number;
  iconDataUri: string;
  priority?: number;
  proxy?: boolean;
  render?: boolean;
}

/** 后端媒体搜索来源目录项（对应 `GET /api/v1/media/source`）。 */
export interface MpMediaSearchSource {
  id: string;
  name: string;
  displayName: string;
  mediaTypes: string[];
}

export interface MpResourceItem {
  title: string;
  description: string;
  siteName: string;
  sizeBytes: number;
  seeders: number;
  peers: number;
  resolution: string;
  resourceType: string;
  videoEncode: string;
  volumeFactor: string;
  enclosure: string;
  pageUrl: string;
  siteId?: number;
  pubdate?: string;
  edition?: string;
  audioEncode?: string;
  resourceTeam?: string;
  seasonEpisode?: string;
  labels?: string[];
  downloadVolumeFactor?: number;
  uploadVolumeFactor?: number;
  rawJson?: string;
}

/** 任务卡片的展示数据，操作另行绑定登录代次。 */
export interface MpDownloadTask {
  hash: string;
  title: string;
  name: string;
  state: string;
  progress: number;
  sizeBytes: number;
  dlspeed: string;
  upspeed: string;
  leftTime: string;
  downloader: string;
}

/** 文件浏览保留远端定位数据与完整 JSON，界面数量字段不用于重建请求。 */
export interface MpStorageFile {
  name: string;
  path: string;
  type: string;
  sizeBytes: number;
  modifyTime?: number;
  extension: string;
  storage: string;
  fileId?: string;
  parentFileId?: string;
  basename?: string;
  rawJson?: string;
}

/** 存储写操作结果。 */
export interface MpStorageActionResult {
  ok: boolean;
  message: string;
}

/** 文件路径媒体识别摘要（`/api/v1/media/recognize_file`）。 */
export interface MpStorageRecognizeResult {
  title: string;
  originalTitle: string;
  type: string;
  year: string;
  seasonEpisode: string;
  /** 媒体库分类，优先 `library_category`，其次 `category`。 */
  category: string;
  resolution: string;
  resourceType: string;
  resourceTeam: string;
  videoEncode: string;
  audioEncode: string;
  webSource: string;
  mediaSource: string;
  mediaId: string;
  overview: string;
  /** 海报相对路径，交由仓库统一解析。 */
  posterPath: string;
  /** 全剧总集数（TMDB 元数据），未知为 0。 */
  episodeCount: number;
  /** 全剧季数，未知为 0。 */
  seasonCount: number;
  /** 本次命中的具体季集，如 `S01E02`。 */
  itemEpisode: string;
}

/** 智能重命名推荐结果（`GET /api/v1/transfer/name`）。 */
export interface MpStorageNameRecommendation {
  ok: boolean;
  name: string;
  message: string;
}

export interface MpExploreFilterOptions {
  genreId?: string;
  language?: string;
  tags?: string;
  doubanSort?: string;
  bangumiSort?: string;
  bangumiCat?: string;
  bangumiYear?: string;
}

export interface MpTransferHistoryItem {
  id: number;
  title: string;
  year: string;
  type: string;
  seasons: string;
  episodes: string;
  src: string;
  srcStorage: string;
  dest: string;
  destStorage: string;
  mode: string;
  status: boolean;
  errmsg?: string;
  date: string;
  posterUrl: string;
  mediaSource?: string;
  mediaId?: string;
  rawJson?: string;
}

/** 正式整理历史接口的总数和指定页明细。 */
export interface MpTransferHistoryPage {
  total: number;
  list: MpTransferHistoryItem[];
}

export interface MpWorkflowItem {
  id: number;
  name: string;
  description: string;
  timer: string;
  triggerType?: string;
  eventType?: string;
  state: string;
  result?: string;
  runCount: number;
  actionCount: number;
  actions?: MpWorkflowActionNode[];
  flows?: MpWorkflowFlowEdge[];
  rawJson?: string;
  /** 后端定义版本；旧后端缺少该字段时为 -1，禁止降级成可保存的 0。 */
  definitionRevision?: number;
}

/** 市场首屏携带完整筛选项与独立的已安装更新列表。 */
export interface MpPluginMarketPage {
  items: MpPluginItem[];
  updates: MpPluginItem[];
  authors: string[];
  labels: string[];
  repos: string[];
  total: number;
  revision: string;
  stale: boolean;
}

export interface MpPluginItem {
  id: string;
  pluginName: string;
  pluginDesc: string;
  pluginVersion: string;
  pluginAuthor: string;
  installed: boolean;
  state: boolean;
  hasPage: boolean;
  iconUrl: string;
  renderMode: string;
  repoUrl?: string;
  sourcePluginId?: string;
  hasUpdate?: boolean;
  installCount?: number;
  addTime?: number;
  averageRating?: number;
  ratingCount?: number;
  pluginLabel?: string;
  pluginColor?: string;
}

/** 仅在服务端明确缺少分页市场接口（404/405）时回退旧清单接口，不掩盖鉴权或网络故障。 */
export function shouldFallbackLegacyPluginMarket(status: number): boolean {
  return status === 404 || status === 405;
}

/** 规范化旧版市场仓库键：本地仓库统一归并至 `local://`，其余地址去除多余尾斜杠。 */
export function normalizeLegacyPluginRepoKey(raw?: string): string {
  const trimmed = (raw ?? '').trim();
  if (trimmed.length === 0) { return ''; }
  if (trimmed.toLowerCase().startsWith('local://')) { return 'local://'; }
  return trimmed.replace(/\/+$/, '');
}

/** 按英文或中文逗号拆分插件作者并去重。 */
function splitLegacyPluginAuthors(raw?: string): string[] {
  const parts = (raw ?? '').split(/[,，]/);
  const out: string[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < parts.length; i++) {
    const cleaned = parts[i].trim();
    if (cleaned.length > 0 && !seen.has(cleaned)) {
      seen.add(cleaned);
      out.push(cleaned);
    }
  }
  return out;
}

/** 按逗号或空白拆分插件标签并去重。 */
function splitLegacyPluginLabels(raw?: string): string[] {
  const parts = (raw ?? '').split(/[,，\s]+/);
  const out: string[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < parts.length; i++) {
    const cleaned = parts[i].trim();
    if (cleaned.length > 0 && !seen.has(cleaned)) {
      seen.add(cleaned);
      out.push(cleaned);
    }
  }
  return out;
}

/** 旧版服务端没有分页市场接口，使用返回的完整市场清单在本地完成筛选、排序与首屏选项组装。 */
export function buildLegacyPluginMarketPage(queryPairs: string[][], all: MpPluginItem[]): MpPluginMarketPage {
  let keyword = '';
  let sortBy = 'default';
  let view = 'all';
  const selectedAuthors = new Set<string>();
  const selectedLabels = new Set<string>();
  const selectedRepos = new Set<string>();
  for (let i = 0; i < queryPairs.length; i++) {
    const pair = queryPairs[i];
    if (pair.length < 2) { continue; }
    const key = pair[0];
    const value = pair[1].trim();
    if (key === 'keyword') {
      keyword = value.toLowerCase();
    } else if (key === 'sort_by' && value.length > 0) {
      sortBy = value;
    } else if (key === 'view' && value.length > 0) {
      view = value;
    } else if (key === 'author' && value.length > 0) {
      selectedAuthors.add(value);
    } else if (key === 'label' && value.length > 0) {
      selectedLabels.add(value);
    } else if (key === 'repo' && value.length > 0) {
      const repoKey = normalizeLegacyPluginRepoKey(value);
      if (repoKey.length > 0) { selectedRepos.add(repoKey); }
    }
  }

  const authorSet = new Set<string>();
  const labelSet = new Set<string>();
  const repoSet = new Set<string>();
  const updates: MpPluginItem[] = [];
  const matchedIndices: number[] = [];
  let hash = 0x811c9dc5;

  for (let i = 0; i < all.length; i++) {
    const item = all[i];
    const sig = `${item.id}@${item.pluginVersion}@${item.installed ? '1' : '0'}@${item.hasUpdate === true ? '1' : '0'}|`;
    for (let c = 0; c < sig.length; c++) {
      hash ^= sig.charCodeAt(c);
      hash = Math.imul(hash, 0x01000193) >>> 0;
    }
    if (item.hasUpdate === true) {
      updates.push(item);
    }
    const itemAuthors = splitLegacyPluginAuthors(item.pluginAuthor);
    for (let j = 0; j < itemAuthors.length; j++) { authorSet.add(itemAuthors[j]); }
    const itemLabels = splitLegacyPluginLabels(item.pluginLabel);
    for (let j = 0; j < itemLabels.length; j++) { labelSet.add(itemLabels[j]); }
    const itemRepo = normalizeLegacyPluginRepoKey(item.repoUrl);
    if (itemRepo.length > 0) { repoSet.add(itemRepo); }

    if (view === 'updates' && item.hasUpdate !== true) { continue; }
    if (view === 'available' && item.installed) { continue; }
    if (selectedAuthors.size > 0 && !itemAuthors.some((a: string) => selectedAuthors.has(a))) { continue; }
    if (selectedLabels.size > 0 && !itemLabels.some((l: string) => selectedLabels.has(l))) { continue; }
    if (selectedRepos.size > 0 && !selectedRepos.has(itemRepo)) { continue; }
    if (keyword.length > 0) {
      const hitBasic = item.id.toLowerCase().includes(keyword)
        || item.pluginName.toLowerCase().includes(keyword)
        || item.pluginDesc.toLowerCase().includes(keyword)
        || item.pluginAuthor.toLowerCase().includes(keyword);
      const hitLabel = itemLabels.some((l: string) => l.toLowerCase().includes(keyword));
      if (!hitBasic && !hitLabel) { continue; }
    }
    matchedIndices.push(i);
  }

  if (sortBy === 'latest') {
    matchedIndices.sort((lhsIdx: number, rhsIdx: number): number => {
      const lhs = all[lhsIdx];
      const rhs = all[rhsIdx];
      const a = (lhs.addTime ?? 0) > 0 ? (lhs.addTime ?? 0) : 2147483647;
      const b = (rhs.addTime ?? 0) > 0 ? (rhs.addTime ?? 0) : 2147483647;
      if (a !== b) { return a - b; }
      const nameCmp = lhs.pluginName.toLowerCase().localeCompare(rhs.pluginName.toLowerCase());
      return nameCmp !== 0 ? nameCmp : lhsIdx - rhsIdx;
    });
  } else if (sortBy === 'count') {
    matchedIndices.sort((lhsIdx: number, rhsIdx: number): number => {
      const diff = (all[rhsIdx].installCount ?? 0) - (all[lhsIdx].installCount ?? 0);
      return diff !== 0 ? diff : lhsIdx - rhsIdx;
    });
  } else if (sortBy === 'average_rating') {
    matchedIndices.sort((lhsIdx: number, rhsIdx: number): number => {
      const diff = (all[rhsIdx].averageRating ?? 0) - (all[lhsIdx].averageRating ?? 0);
      return diff !== 0 ? diff : lhsIdx - rhsIdx;
    });
  } else if (sortBy === 'plugin_name') {
    matchedIndices.sort((lhsIdx: number, rhsIdx: number): number => {
      const cmp = all[lhsIdx].pluginName.toLowerCase().localeCompare(all[rhsIdx].pluginName.toLowerCase());
      return cmp !== 0 ? cmp : lhsIdx - rhsIdx;
    });
  }

  const items: MpPluginItem[] = [];
  for (let i = 0; i < matchedIndices.length; i++) {
    items.push(all[matchedIndices[i]]);
  }
  const authors = Array.from(authorSet).sort((a: string, b: string) => a.localeCompare(b));
  const labels = Array.from(labelSet).sort((a: string, b: string) => a.localeCompare(b));
  const repos = Array.from(repoSet).sort((a: string, b: string): number => {
    if (a === 'local://' && b !== 'local://') { return -1; }
    if (a !== 'local://' && b === 'local://') { return 1; }
    return a.localeCompare(b);
  });

  return {
    items: items,
    updates: updates,
    authors: authors,
    labels: labels,
    repos: repos,
    total: items.length,
    revision: `legacy:${all.length}:${hash.toString(16)}`,
    stale: false
  };
}

/** 携带登录代次的用户管理快照，仅供当前实例的编辑器使用。 */
export interface MpUserItem {
  owner: number;
  id: number;
  name: string;
  email: string;
  isActive: boolean;
  isSuperuser: boolean;
  avatar: string;
  isOtp?: boolean;
  permDiscovery?: boolean;
  permSearch?: boolean;
  permSubscribe?: boolean;
  permLibrary?: boolean;
  permAgent?: boolean;
  permManage?: boolean;
  rawJson?: string;
}

/** 用户编辑草稿，保留独立分类和子权限开关。 */
export interface MpUserSavePayload {
  owner: number;
  id?: number;
  name: string;
  email: string;
  password: string;
  isActive: boolean;
  isSuperuser: boolean;
  permDiscovery: boolean;
  permSearch: boolean;
  permSubscribe: boolean;
  permLibrary: boolean;
  permAgent: boolean;
  permManage: boolean;
  /** 昵称及渠道标识编辑值，仓储仅提交与原始设置不同的字段。 */
  profile?: Record<string, string>;
  /** 细粒度权限编辑值，仓储保留未变更及未知权限。 */
  featurePermissions?: Record<string, boolean>;
}

/** 消息中心时间线条目，分类来自后端通知类型。 */
export interface MpMessageItem {
  id: string;
  title: string;
  text: string;
  date: string;
  action: number;
  image: string;
  category: string;
}

/** 媒体库入口保留服务器、内容类型与可选计数，用于限定浏览范围。 */
export interface MpMediaServerLibrary {
  /** 电视端区分分库封面和自动选取的首张海报。 */
  hasLocalCover?: boolean;
  id: string;
  name: string;
  type: string;
  serverName: string;
  serverType?: string;
  imageUrl: string;
  itemCount?: number;
}

/** 媒体库分页结果；原始偏移不受无效条目过滤和海报去重影响。 */
export interface MpMediaServerBrowsePage {
  items: MpMediaItem[];
  totalCount: number;
  nextStartIndex: number;
  hasMore: boolean;
}

/** 当前整个媒体库查询中可跳转的字母与原始位置。 */
export interface MpMediaServerBrowseIndexEntry {
  letter: string;
  offset: number;
  itemId: string;
}

/** 媒体服务器媒体库支持的风格与年份筛选项。 */
export interface MpMediaServerFilterOptions {
  genres: string[];
  years: string[];
}

/** 集数定位规则表项（对应后端系统配置 `EpisodeFormatRuleTable`）。 */
export interface MpEpisodeFormatRule {
  name: string;
  enabled: boolean;
  order: number;
  pattern: string;
  minFileSizeMb: number;
}

/** 系统实时监控指标（CPU / 内存 / 网络上下行）。 */
export interface MpSystemMonitorMetrics {
  cpuPercent: number;
  memoryUsedBytes: number;
  memoryTotalBytes: number;
  memoryPercent: number;
  networkUpBytesPerSec: number;
  networkDownBytesPerSec: number;
}

/** 整理队列任务条目（对应 `GET /api/v1/transfer/queue`）。 */
export interface MpTransferQueueItem {
  mediaTitle: string;
  season: number;
  fileName: string;
  filePath: string;
  storage: string;
  fileType: string;
  fileSize: number;
  state: string;
  downloader: string;
  downloadHash: string;
  rawFileItemJson: string;
}

/** 插件版本更新历史条目。 */
export interface MpPluginVersionHistoryItem {
  version: string;
  description: string;
  date: string;
  prerelease: boolean;
}

/** 插件运行能力条目（命令 / 动作 / 定时服务）。 */
export interface MpPluginCapabilityEntry {
  kind: string;
  id: string;
  name: string;
  detail: string;
}

/** 插件持久化数据单键诊断摘要。 */
export interface MpPluginDataKeySummary {
  key: string;
  valueType: string;
  serializedChars: number;
  sensitive: boolean;
}

/** 插件持久化数据诊断摘要。 */
export interface MpPluginDataSummary {
  pluginId: string;
  pluginName: string;
  pluginVersion: string;
  state: boolean;
  count: number;
  totalChars: number;
  keys: MpPluginDataKeySummary[];
  keysTruncated: boolean;
}

/** 海报分页与名称索引共用的分库范围和筛选条件。 */
function mediaServerLibraryParams(
  serverName: string, libraryId: string, libraryType: string, keyword: string, genre: string
): Record<string, string> {
  const query: Record<string, string> = { 'item_type': mediaServerLibraryItemType(libraryType) };
  if (serverName.length > 0) { query['server'] = serverName; }
  if (libraryId.length > 0) { query['library_id'] = libraryId; }
  if (keyword.trim().length > 0) { query['keyword'] = keyword.trim(); }
  if (genre.length > 0) { query['genre'] = genre; }
  return query;
}

/** 普通分库排除合集，合集入口只返回 BoxSet，未知类型按混合媒体库查询。 */
export function mediaServerLibraryItemType(libraryType: string): string {
  switch (libraryType.trim().toLowerCase()) {
    case 'movie': case 'movies': case '电影': return 'Movie';
    case 'tv': case 'tvshows': case 'series': case 'show': case '电视剧': return 'Series';
    case 'music': case 'audio': case 'musicalbum': case '音乐': return 'MusicAlbum';
    case 'boxset': case 'boxsets': case 'collection': case 'collections': case '合集': case '系列': return 'BoxSet';
    default: return 'Movie,Series,MusicAlbum';
  }
}

/** 订阅、洗版与搜索各自的规则组草稿，以及服务端可选规则名称。 */
export interface MpSubscribeRuleSettings {
  options: string[];
  subscribeGroups: string[];
  bestVersionGroups: string[];
  searchGroups: string[];
}

/** 用户在提交前明确选择的订阅模式及常用过滤规则。 */
export interface MpSubscribeCreateOptions {
  bestVersion: boolean;
  bestVersionFull: boolean;
  quality: string;
  resolution: string;
  effect: string;
  keyword: string;
}

/** 当前缺失清单是完整性的权威来源；未知或失败不能被当作完整。 */
/** 将媒体类型映射到公开系统默认订阅配置键；无法识别时返回空字符串。 */
export function defaultSubscribeConfigKey(mediaType: string): string {
  const normalized = (mediaType ?? '').trim().toLowerCase();
  if (normalized === '电影' || normalized === 'movie' || normalized === 'movies') {
    return 'DefaultMovieSubscribeConfig';
  }
  if (normalized === '电视剧' || normalized === 'tv' || normalized === 'series' || normalized === 'show') {
    return 'DefaultTvSubscribeConfig';
  }
  if (normalized === '音乐' || normalized === 'music' || normalized === 'album' || normalized === 'recording') {
    return 'DefaultMusicSubscribeConfig';
  }
  return '';
}

/** 兼容布尔、数字 `1` 与字符串 `"1"`/`"true"` 三种形式的开关值判定。 */
export function isEnabledSubscribeFlag(raw: Object | null | undefined): boolean {
  if (raw === null || raw === undefined) {
    return false;
  }
  if (typeof raw === 'boolean') {
    return raw;
  }
  if (typeof raw === 'number') {
    return raw === 1;
  }
  if (typeof raw === 'string') {
    const trimmed = raw.trim().toLowerCase();
    return trimmed === '1' || trimmed === 'true';
  }
  return false;
}

/**
 * 解析 `GET /api/v1/system/setting/public/Default*SubscribeConfig` 响应中的 `show_edit_dialog` 开关。
 * 兼容 `{ success: true, data: { value: { show_edit_dialog: ... } } }` 与直接 `{ value: ... }` 包装。
 */
export function shouldShowEditDialogFromSettingPayload(parsed: Object | null | undefined): boolean {
  if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
    return false;
  }
  const root = parsed as Record<string, Object>;
  if (root['success'] === false) {
    return false;
  }
  let outer: Record<string, Object> = root;
  const dataField = root['data'];
  if (dataField !== null && dataField !== undefined && typeof dataField === 'object' && !Array.isArray(dataField)) {
    outer = dataField as Record<string, Object>;
  }
  let configObj: Record<string, Object> = outer;
  const valueField = outer['value'];
  if (valueField !== null && valueField !== undefined && typeof valueField === 'object' && !Array.isArray(valueField)) {
    configObj = valueField as Record<string, Object>;
  }
  return isEnabledSubscribeFlag(configObj['show_edit_dialog']);
}

export function mediaSubscriptionIsComplete(parsed: Object | null, season?: number): boolean | undefined {
  const root = asRec(parsed);
  if (root && root['success'] === false) { return undefined; }
  const rows = root && root['data'] !== undefined ? root['data'] : parsed;
  if (!Array.isArray(rows)) { return undefined; }
  for (let i = 0; i < rows.length; i++) {
    const row = asRec(rows[i]);
    if (!row) { return undefined; }
    if (season !== undefined && row['season'] !== undefined && row['season'] !== null && !Number.isFinite(Number(row['season']))) { return undefined; }
    if (season === undefined || row['season'] === undefined || row['season'] === null || Number(row['season']) === season) {
      return false;
    }
  }
  return true;
}

export interface MpSubscribeShareItem {
  id: number;
  name: string;
  shareTitle: string;
  shareComment: string;
  shareUser: string;
  year: string;
  type: string;
  posterUrl: string;
  count: number;
  vote: number;
  tmdbId?: string;
  doubanId?: string;
  mediaId?: string;
  rawJson?: string;
}

export interface MpPersonDetail {
  id: string;
  name: string;
  biography: string;
  birthday: string;
  placeOfBirth: string;
  department: string;
  profileUrl: string;
}

export interface MpSchedulerItem {
  id: string;
  name: string;
  provider: string;
  status: string;
  nextRun: string;
  nameI18n?: string;
  statusI18n?: string;
  nextRunI18n?: string;
  progress?: number;
  progressText?: string;
  progressTextI18n?: string;
  progressEnable?: boolean;
  isRunning?: boolean;
  /** 最近一次运行状态（waiting/running/success/failed）。 */
  progressStatus?: string;
  /** 最近一次运行开始时间。 */
  progressStartedAt?: string;
  /** 最近一次运行结束时间，用于识别快速完成的刷新任务。 */
  progressFinishedAt?: string;
  /** 最近一次运行是否成功；未知或运行中时保持 undefined。 */
  progressSuccess?: boolean;
  /** 最近一次运行的错误信息。 */
  progressError?: string;
}

export interface MpSimpleSettingItem {
  name: string;
  type: string;
  enabled: boolean;
  detail: string;
  config?: Record<string, string>;
  switchs?: string[];
  rawJson?: string;
}

export interface MpSiteUserDataRecord {
  domain: string;
  username: string;
  userLevel: string;
  joinAt: string;
  upload: number;
  download: number;
  ratio: number;
  seeding: number;
  seedingSize: number;
  bonus: number;
  messageUnread: number;
  updatedDay: string;
  updatedTime: string;
}

export interface MpMusicAlbum {
  id: string;
  title: string;
  artist: string;
  year: string;
  coverUrl: string;
  rating: number;
  source: string;
  mediaSource?: string;
  mediaId?: string;
  albumId?: string;
  releaseId?: string;
  artistId?: string;
}

/** 音乐单曲曲目条目（`/api/v1/music/album/{id}`）。 */
export interface MpMusicTrackItem {
  id: string;
  mediaSource: string;
  mediaId: string;
  title: string;
  artist: string;
  album: string;
  trackNumber: number;
  discNumber: number;
  durationSec: number;
  year: string;
  coverUrl: string;
}

/** 音乐专辑详情模型（`/api/v1/music/album/{id}`）。 */
export interface MpMusicAlbumDetail {
  id: string;
  mediaId: string;
  releaseId: string;
  title: string;
  artist: string;
  artistId: string;
  albumType: string;
  releaseDate: string;
  year: string;
  overview: string;
  coverUrl: string;
  mediaSource: string;
  totalTracks: number;
  tracks: MpMusicTrackItem[];
}

/** 音乐艺术家详情模型（`/api/v1/music/artist/{id}` & `/albums`）。 */
export interface MpMusicArtistDetail {
  id: string;
  name: string;
  country: string;
  lifeSpan: string;
  overview: string;
  imageUrl: string;
  mediaSource: string;
  albums: MpMusicAlbum[];
}

/** 路径主体与原始实例前缀分离，编辑本地盘符时不把盘符解析为远端实例。 */
export interface MpDownloaderMapping {
  prefix: string;
  path: string;
  destination: string;
}

/** 新增和编辑共用的类型专属开关。 */
export interface MpDownloaderOptions {
  category: boolean;
  sequentail: boolean;
  forceResume: boolean;
  firstLastPiece: boolean;
  incompleteFilesExt: boolean;
  renamePartialFiles: boolean;
  mappings: MpDownloaderMapping[];
}

/** 本地允许 Windows 绝对路径，远端必须为 POSIX 绝对路径。 */
export function validDownloaderMapping(row: MpDownloaderMapping): boolean {
  const drive = /^[A-Za-z]:[\\/]/;
  return (row.path.startsWith('/') || ((row.prefix === '' || row.prefix === 'local:') && drive.test(row.path))) &&
    (row.destination.startsWith('/') || drive.test(row.destination));
}

/** 从完整快照解码开关和映射，拒绝丢失损坏行后以缩短列表覆盖原值。 */
export function downloaderOptions(row: Record<string, Object>): MpDownloaderOptions {
  const cfg = asRec(row['config']);
  if (cfg) {
    for (const key of ['category', 'sequentail', 'force_resume', 'first_last_piece', 'incomplete_files_ext', 'rename_partial_files']) {
      if (cfg[key] !== undefined && typeof cfg[key] !== 'boolean') { throw new Error('下载选项格式无效'); }
    }
  }
  const paths = row['path_mapping'];
  if (paths !== undefined && paths !== null && !Array.isArray(paths)) { throw new Error('路径映射格式无效'); }
  const mappings: MpDownloaderMapping[] = [];
  for (const raw of asArr(paths)) {
    const pair = asArr(raw);
    if (pair.length !== 2 || typeof pair[0] !== 'string' || typeof pair[1] !== 'string') { throw new Error('路径映射行无效'); }
    const source = pair[0] as string;
    const match = /^[A-Za-z0-9][A-Za-z0-9_.-]*:/.exec(source);
    const prefix = match && !/^[A-Za-z]:/.test(source) ? match[0] : '';
    mappings.push({ prefix: prefix, path: source.slice(prefix.length), destination: pair[1] as string });
  }
  return {
    category: boolVal(cfg, 'category'), sequentail: boolVal(cfg, 'sequentail'),
    forceResume: boolVal(cfg, 'force_resume'), firstLastPiece: boolVal(cfg, 'first_last_piece'),
    incompleteFilesExt: boolVal(cfg, 'incomplete_files_ext', true), renamePartialFiles: boolVal(cfg, 'rename_partial_files', true),
    mappings: mappings
  };
}

/** 本地目录的配置快照，不传输服务器登录凭据。 */
export interface MpLocalFolder {
  /** 服务端预览地址只读，保存仅传新图片或表示移除的空串。 */
  cover_url?: string;
  cover_data?: string;
  id: string;
  enabled?: boolean;
  storage?: string;
  name: string;
  root: string;
  merge_group: string;
  convert: boolean;
  users: number[];
  allowed_ratings: Record<string, string[]>;
  revision?: string;
  action?: string;
}

/** 目录与成员只能在原会话及原修订号下保存。 */
export interface MpLocalLibraries {
  revision: string;
  enabled?: boolean;
  folders: MpLocalFolder[];
  storages?: Record<string, string>;
  storage_types?: Record<string, string>;
  members: Record<string, string>;
}

/** 媒体服务器的专有参数与实例级同步范围。 */
export interface MpMediaServerOptions {
  interval: string;
  libraries: string[];
  timeout: string;
  mode: string;
  scan: string;
  verifySSL: boolean;
  accessCode: string;
}

/** 识别旧版数字、别名及高优先级扫描覆盖项。 */
function mediaServerScan(cfg: Record<string, Object>): string {
  const priority = String(cfg['scan_type'] ?? '').trim();
  const value = ['1', '2', '3'].includes(priority) ? priority : String(cfg['scan_mode'] ?? '').trim().toLowerCase();
  if (['1', 'new_and_modified', 'new_modified', 'add', 'added', 'new', 'scan_new_modified'].includes(value)) { return 'new_and_modified'; }
  if (['3', 'full_override', 'override', 'cover', 'replace', 'scan_override'].includes(value)) { return 'full_override'; }
  return 'supplement_missing';
}

/** 仅已保存且未指定模式的绿联地址自动探测，新建配置默认 NAS 接口。 */
export function mediaServerOptions(row: Record<string, Object>): MpMediaServerOptions {
  const cfg: Record<string, Object> = asRec(row['config']) ?? {};
  const mode = strVal(cfg, 'mode').trim().toLowerCase();
  const idList = row['sync_libraries'];
  if (idList !== undefined && idList !== null && !Array.isArray(idList)) { throw new Error('媒体库列表格式错误'); }
  const ids: string[] = [];
  for (const id of asArr(idList)) {
    if (typeof id !== 'string' || !id.trim()) { throw new Error('媒体库标识无效'); }
    if (!ids.includes(id)) { ids.push(id); }
  }
  if (row['type'] === 'ugreen' && cfg['verify_ssl'] !== undefined && typeof cfg['verify_ssl'] !== 'boolean') {
    throw new Error('证书验证选项无效');
  }
  if (row['type'] === 'trimemedia' && cfg['access_code'] !== undefined && typeof cfg['access_code'] !== 'string') {
    throw new Error('访问码格式无效');
  }
  return {
    interval: String(row['sync_interval'] ?? '').trim(), libraries: ids.length === 0 || ids.includes('all') ? ['all'] : ids,
    accessCode: strVal(cfg, 'access_code'), timeout: String(cfg['timeout'] ?? '').trim() || '30', verifySSL: cfg['verify_ssl'] !== false,
    scan: mediaServerScan(cfg), mode: ['media_service', 'media_server', 'media-server', 'emby'].includes(mode) ? 'media_service' :
      (['internal', 'ugreen'].includes(mode) || (!mode && !cfg['host']) ? 'internal' : 'auto')
  };
}

/** 允许留空继承及零关闭，Plex 超时必须为正整数秒。 */
export function validMediaServerOptions(type: string, options: MpMediaServerOptions): boolean {
  const interval = options.interval.trim();
  const timeout = options.timeout.trim();
  if (interval && (!/^[0-9]+$/.test(interval) || Number(interval) > 2147483647)) { return false; }
  if (type === 'plex' && (!/^[0-9]+$/.test(timeout) || Number(timeout) < 1 || Number(timeout) > 2147483647)) { return false; }
  return ['emby', 'jellyfin', 'plex', 'trimemedia', 'zspace', 'ugreen', 'navidrome', 'mediavault'].includes(type) &&
    options.libraries.length > 0 && options.libraries.every((id: string) => id.trim().length > 0) &&
    (!options.libraries.includes('all') || options.libraries.length === 1);
}

/** 服务摘要与只读快照，下载器额外保留编辑所需选项。 */
export interface MpServiceConfig {
  downloader?: MpDownloaderOptions;
  media?: MpMediaServerOptions;
  name: string;
  type: string;
  host: string;
  username: string;
  password: string;
  apikey: string;
  playHost: string;
  enabled: boolean;
  isDefault: boolean;
  rawJson: string;
}

/** 活动策略中的稳定分类，完整路径只用于旧配置迁移与展示。 */
export interface MpDirectoryCategory {
  id: string;
  name: string;
  type: string;
  path: string;
  enabled: boolean;
}

/** 已有稳定 ID 不得按名称或旧路径猜测替代项。 */
export function resolveDirectoryCategory(rows: MpDirectoryCategory[], type: string, id: string, path: string): MpDirectoryCategory | null {
  const matches = rows.filter((row: MpDirectoryCategory) => row.enabled && row.type === type &&
    (id.length > 0 ? row.id === id : path.length > 0 && row.path === path));
  return matches.length === 1 ? matches[0] : null;
}

/** 目录表单使用原始记录保留扩展和大整数，编辑时单独记录所属会话。 */
export interface MpDirectoryConfig {
  owner?: number;
  mediaCategoryId?: string;
  name: string;
  priority: number;
  storage: string;
  downloadPath: string;
  libraryStorage: string;
  libraryPath: string;
  transferType: string;
  monitorType: string;
  renaming: boolean;
  scraping: boolean;
  notify: boolean;
  mediaType?: string;
  mediaCategory?: string;
  overwriteMode?: string;
  monitorMode?: string;
  downloadTypeFolder?: boolean;
  downloadCategoryFolder?: boolean;
  libraryTypeFolder?: boolean;
  libraryCategoryFolder?: boolean;
  rawJson: string;
}

/** 脱敏存储选项；id 缺省时兼容旧后端的 type 引用。 */
export interface MpStorageConfig {
  name: string;
  type: string;
  id?: string;
}

/** 实例引用保持大小写，名称与提供方类型不参与新身份生成。 */
export function storageReference(storage: MpStorageConfig): string {
  return storage.id && storage.id.length > 0 ? storage.id : storage.type;
}

/** 精确 ID 优先；旧类型只返回配置顺序中的首项，未知引用不回落其他账号。 */
export function findStorage(storages: MpStorageConfig[], reference: string): MpStorageConfig | undefined {
  return storages.find((storage: MpStorageConfig) => storageReference(storage) === reference)
    ?? storages.find((storage: MpStorageConfig) => storage.type === reference);
}

/** 在操作入口固定旧类型对应的实例，明确未知引用原样保留。 */
export function resolveStorage(storages: MpStorageConfig[], reference: string): string {
  const storage = findStorage(storages, reference);
  return storage ? storageReference(storage) : reference;
}

/** 跨实例禁止链接整理，不能仅比较相同的提供方类型。 */
export function storageAllowsLinks(storages: MpStorageConfig[], source: string, target: string): boolean {
  return resolveStorage(storages, source) === resolveStorage(storages, target);
}

/** 下载路径携带固定实例前缀；已限定的旧前缀在入口解析，Windows 盘符保持为路径。 */
export function storageDirectoryUri(storages: MpStorageConfig[], reference: string, path: string): string {
  const match = /^([A-Za-z0-9][A-Za-z0-9_.-]*):([\s\S]*)$/.exec(path);
  const qualified = match !== null && !/^[A-Za-z]$/.test(match[1]);
  const identity = resolveStorage(storages, qualified ? match![1] : reference);
  const value = qualified ? match![2] : path;
  return identity === 'local' ? value : `${identity}:${value}`;
}

/** 使用 API 12 的大整数 JSON 解析，防止远端标识及扩展字段被 Number 舍入。 */
function parseStorageJson(raw: string): Object | null {
  try {
    const options: StorageJSON.ParseOptions = { bigIntMode: StorageJSON.BigIntMode.PARSE_AS_BIGINT };
    return StorageJSON.parse(raw, undefined, options);
  } catch {
    return null;
  }
}

/** 完整复制原始文件项，仅替换已固定的账号引用；旧手工构造项使用已知字段兼容。 */
export function storageFileRequestItem(file: MpStorageFile, reference: string): Record<string, Object> {
  const original = asRec(parseStorageJson(file.rawJson ?? ''));
  let item: Record<string, Object> = {};
  if (original) { item = original; }
  if (!original) {
    item['storage'] = reference;
    item['type'] = file.type;
    item['path'] = file.path;
    item['name'] = file.name;
    item['extension'] = file.extension;
    item['size'] = file.sizeBytes;
    if (file.fileId !== undefined) { item['fileid'] = file.fileId; }
    if (file.parentFileId !== undefined) { item['parent_fileid'] = file.parentFileId; }
    if (file.basename !== undefined) { item['basename'] = file.basename; }
  }
  item['storage'] = reference;
  return item;
}

/** 序列化含原始文件项的浏览/整理请求，保留 JSON 大整数数值而不是转换为字符串。 */
export function stringifyStorageRequest(item: Record<string, Object>): string {
  return StorageJSON.stringify(item);
}

export interface MpFilterRuleGroup {
  name: string;
  ruleString: string;
}

/** 外挂或服务端代理字幕轨道模型（`/api/v1/mediaserver/stream-info`）。 */
export interface MpExternalSubtitle {
  index: number;
  subtitleId: string;
  label: string;
  language: string;
  format: string;
  isExternal: boolean;
  url: string;
}

/** 当前播放版本的章节起点，单位为毫秒。 */
export interface MpPlaybackChapter {
  startMs: number;
  title: string;
  /** true 为拖动采样点，缺失时由播放器兼容旧版时间轴。 */
  previewOnly?: boolean;
  /** 章节缩略图地址；旧后端不返回时为空，界面回退为纯文字行。 */
  imageUrl?: string;
}

/** 仅使用包含休眠的系统启动时间作为授权基准。 */
export function playbackNow(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
}

/** 清单签发时的身份及单调截止。 */
export interface PlaybackLease {
  session: string;
  owner: number;
  deadline: number;
  reason: string;
  state: string;
}

/** 媒体播放流与鉴权头清单（严禁在 `contentUrl` 拼接 `?token=`，统一经 `headers` 同源携带 `Cookie` + `Authorization`）。 */
export interface MpVideoStreamInfo {
  itemId: string;
  server: string;
  serverType?: string;
  title: string;
  contentUrl: string;
  strmUrl?: string;
  proxyFallbackUrl?: string;
  proxyFallbackHeaders?: Record<string, string>;
  activeRouteKind?: string;
  fallbackRoutes?: PlaybackRouteCandidate[];
  headers: Record<string, string>;
  mediaType: string;
  artist: string;
  album: string;
  artworkUrl: string;
  mediaSourceId: string;
  playSessionId?: string;
  playbackLease?: PlaybackLease;
  progressSyncMode?: string;
  resumePositionMs: number;
  durationMs: number;
  subtitles: MpExternalSubtitle[];
  chapters?: MpPlaybackChapter[];
  lyricsUrl: string;
  danmakuEnabled?: boolean;
  seriesName?: string;
  seasonNumber?: number;
  episodeNumber?: number;
  year?: number;
  tmdbId?: string;
  fileName?: string;
  fileSize?: number;
}

/** 弹幕本地磁盘缓存统计。 */
export interface MpDanmakuCacheStats {
  fileCount: number;
  totalBytes: number;
  maxMb: number;
}

/** 管理员弹幕服务脱敏配置快照。 */
export interface MpDanmakuConfig {
  enabled: boolean;
  apiBaseUrl: string;
  authMode: string;
  appId: string;
  hasAppSecret: boolean;
  tokenHeader: string;
  tokenPrefix: string;
  hasToken: boolean;
  withRelated: boolean;
  chConvert: number;
  cacheTtlHours: number;
  cacheMaxMb: number;
  timeoutSeconds: number;
  useProxy: boolean;
  verifyTls: boolean;
  cacheStats: MpDanmakuCacheStats;
}

/** 弹幕上游连通性测试回执。 */
export interface MpDanmakuConfigTestResult {
  ok: boolean;
  latencyMs: number;
  statusCode?: number;
  message: string;
}

/** 弹幕缓存清理回执。 */
export interface MpDanmakuCacheClearResult {
  removedFiles: number;
  freedBytes: number;
}

/** 单个弹幕分集候选条目。 */
export interface MpDanmakuEpisodeCandidate {
  episodeId: number;
  animeId?: number;
  animeTitle: string;
  episodeTitle: string;
  episodeNumber?: string;
  animeType?: string;
  shiftMs: number;
}

/** 弹幕自动匹配或手动绑定查询结果。 */
export interface MpDanmakuMatchResponse {
  matched: boolean;
  fromBinding: boolean;
  shiftMs: number;
  episode?: MpDanmakuEpisodeCandidate;
  candidates: MpDanmakuEpisodeCandidate[];
}

/** 手动搜剧返回的作品条目。 */
export interface MpDanmakuAnimeSearchItem {
  animeId: number;
  animeTitle: string;
  animeType?: string;
  episodeCount?: number;
  episodes: MpDanmakuEpisodeCandidate[];
}

/** 指定作品的完整分集目录。 */
export interface MpDanmakuBangumi {
  animeId: number;
  animeTitle: string;
  animeType?: string;
  episodes: MpDanmakuEpisodeCandidate[];
}

/** 拉取单集弹幕载荷的结果（含 ETag/304 复用标记）。 */
export interface MpDanmakuCommentsRaw {
  rawJson: string;
  etag?: string;
  fromCache: boolean;
}

/** 弹幕自动匹配请求参数。 */
export interface MpDanmakuMatchParams {
  itemId?: string;
  server?: string;
  title?: string;
  seriesName?: string;
  seasonNumber?: number;
  episodeNumber?: number;
  year?: number;
  tmdbId?: string;
  fileName?: string;
  fileSize?: number;
  durationMs?: number;
}

/** 持久化弹幕手动纠偏绑定请求参数。 */
export interface MpDanmakuSaveBindingParams {
  server?: string;
  itemId?: string;
  tmdbId?: string;
  seasonNumber?: number;
  episodeNumber?: number;
  episodeId: number;
  animeId?: number;
  animeTitle: string;
  episodeTitle: string;
  shiftMs: number;
}

/** 解除弹幕手动绑定请求参数。 */
export interface MpDanmakuDeleteBindingParams {
  server?: string;
  itemId?: string;
  tmdbId?: string;
  seasonNumber?: number;
  episodeNumber?: number;
}

interface MpDanmakuCachedEntry {
  etag: string;
  rawJson: string;
}

/** 播放进度与实时会话上报扩展参数。 */
export interface MpProgressReportOptions {
  eventName?: string;
  playSessionId?: string;
  clientId?: string;
  deviceName?: string;
  platform?: string;
  appVersion?: string;
  playMethod?: string;
  playbackTimeMs?: number;
  audioStreamIndex?: number;
  subtitleStreamIndex?: number;
  seq?: number;
}

/** 当前用户在单个媒体服务器上的脱敏账号绑定状态。 */
export interface MpMediaServerAccountBinding {
  server: string;
  serverType: string;
  syncMode: string;
  supportsBinding: boolean;
  bound: boolean;
  status: string;
  remoteUsername: string;
  source: string;
  updatedAt: number;
}

/** 手动已播放状态写入的确认结果。 */
export interface MpMediaServerPlayedResult {
  success: boolean;
  message: string;
}

/** 媒体服务器账号绑定或解绑请求结果。 */
export interface MpMediaServerAccountBindResult {
  success: boolean;
  message: string;
  binding?: MpMediaServerAccountBinding;
}

/** 设备授权后的浏览器只打开 GitHub 官方验证页。 */
export const GITHUB_DEVICE_VERIFICATION_PAGE: string = 'https://github.com/login/device';

/** 当前实例的 GitHub 授权状态，不含令牌。 */
export interface MpGitHubTokenStatus {
  configured: boolean;
  valid?: boolean;
  login: string;
  needsReauthorization: boolean;
}

/** 一次设备授权的公开用户码及轮询间隔。 */
export interface MpGitHubDeviceCode {
  sessionId: string;
  userCode: string;
  expiresIn: number;
  intervalSeconds: number;
}

/** 设备授权等待、完成与失败的公开协议值。 */
export type MpGitHubDevicePollState = 'pending' | 'slow_down' | 'authorized' | 'denied' | 'expired' | 'failed';

/** 后端设备授权状态及下一次轮询或完成所需的数据。 */
export interface MpGitHubDevicePoll {
  state: MpGitHubDevicePollState;
  message: string;
  retryAfter?: number;
  status?: MpGitHubTokenStatus;
}

/** 后端自动匹配的目标存储、路径和整理方式。 */
export interface MpManualTransferTargetHint {
  targetStorage: string;
  targetPath: string;
  transferType: string;
}

/** 已有整理记录的数量与重整建议。 */
export interface MpManualTransferHistoryHint {
  historyCount: number;
  reorganize: boolean;
}

/** 单个文件的预览路径和实际结果。 */
export interface MpManualTransferPreviewItem {
  src: string;
  dest: string;
  title: string;
  status: string;
  message: string;
}

/** 手动整理回执，缺少文案时由调用界面提供译文。 */
export interface MpManualTransferResult {
  success: boolean;
  message: string;
  previewItems: MpManualTransferPreviewItem[];
}

/** 正式命令目录经校验后提供给原生快捷命令列表的展示字段。 */
export interface MpAgentCommand {
  command: string;
  description: string;
}

/** 正式会话目录的展示投影，服务端会话身份不由数据库主键推断。 */
export interface MpAgentSessionSummary {
  sessionId: string;
  title: string;
  messageCount: number;
  updatedAt: string;
}

export interface MpAgentToolEntry {
  id: string;
  name: string;
  status: string;
  summary: string;
  detail: string;
}

export interface MpAgentAttachment {
  id: string;
  ref: string;
  name: string;
  kind: string;
  mimeType: string;
  url: string;
  downloadUrl: string;
  sizeBytes: number;
  sha256: string;
}

/** 三端 AI 附件统一上限；客户端超过此值必须在读取完整文件前拒绝。 */
export const AGENT_ATTACHMENT_MAX_BYTES: number = 32 * 1024 * 1024;

/** 插件通过 `ChainEventType.RecommendSource` 动态注册的推荐榜单来源（`GET /api/v1/recommend/source`）。 */
export interface MpRecommendSource {
  name: string;
  apiPath: string;
  type: string;
}

/** 通用布尔执行结果与提示消息。 */
export interface MpOperationOutcome {
  ok: boolean;
  message: string;
}

export interface MpAgentChoiceButton {
  label: string;
  value: string;
  callbackData: string;
}

export interface MpAgentChoiceCard {
  title: string;
  prompt: string;
  buttons: MpAgentChoiceButton[];
}

export interface MpAgentChatMessage {
  id: string;
  role: string;
  content: string;
  tools: MpAgentToolEntry[];
  attachments: MpAgentAttachment[];
  choices: MpAgentChoiceCard[];
  timestamp: string;
}

/** 描述后端提供的插件助手形象与其远程资源信息。 */
export interface MpAgentPetDeclaration {
  id: string;
  pluginId: string;
  sourcePluginId: string;
  pluginName: string;
  key: string;
  name: string;
  description: string;
  mode: string;
  component: string;
  apiVersion: number;
  previewUrl: string;
  avatarUrl: string;
  remoteUrl: string;
  pluginVersion: string;
  bubbles: string;
  randomActions: string[];
}

/** 描述后端 `/api/v1/system/global/user` 返回的 Agent 与 App 资源搜索策略。 */
export interface MpAgentGlobalPolicy {
  enabled: boolean;
  appAgentEnabled?: boolean;
  hideEntry: boolean;
  defaultPetId: string;
  resourceSearchEnable: boolean;
}

/** 描述当前用户在默认、内置与插件助手间的持久化选择。 */
export interface MpAgentPetSelection {
  kind: string; // 'default' | 'builtin' | 'plugin'
  pluginId: string;
  key: string;
}

export interface MpNetworkTestTarget {
  id: string;
  name: string;
  address: string;
  icon?: string;
}

export interface MpNetworkTestOutcome {
  targetId: string;
  ok: boolean;
  latencyMs: number;
  summary: string;
}

export interface MpNetworkCheckItem {
  name: string;
  ok: boolean;
  latencyMs: number;
  detail: string;
}

export interface MpSystemModuleItem {
  id: string;
  name: string;
}

export interface MpSystemModuleTestResult {
  state: string; // 'ok' | 'failed' | 'disabled'
  message: string;
}

export interface MpRecognizeMetaField {
  label: string;
  value: string;
}

export interface MpRecognizeResult {
  matched?: boolean;
  headline?: string;
  title: string;
  enTitle: string;
  year: string;
  type: string;
  mediaSource?: string;
  mediaId?: string;
  category?: string;
  voteAverage?: number;
  season: string;
  episode: string;
  resolution: string;
  videoEncode: string;
  releaseGroup: string;
  tmdbId: string;
  posterUrl: string;
  overview: string;
  metaFields?: MpRecognizeMetaField[];
  applyWords?: string[];
}

export interface MpRuleTestResult {
  matched: boolean;
  priority: number | null;
  subtitle: string;
  tags: string[];
  ruleDetail: string;
}

/** 规范化后的 V3 媒体数据源与无前缀原生 ID。 */
export interface MpResolvedMediaIdentity {
  mediaSource: string;
  rawMediaId: string;
}

/** V3 媒体入库与订阅批量状态结果（`/api/v1/media/status`）。 */
export interface MpMediaStatusResult {
  subscribed: boolean;
  seasons: number[];
  itemId: string;
  server: string;
  ok?: boolean;
}

/** V3 订阅创建/变更结果（`/api/v1/subscribe/`）。 */
export interface MpSubscribeMutationResult {
  ok: boolean;
  message: string;
  id: number;
}

/** 订阅关联下载文件信息（`/api/v1/subscribe/files/{id}`）。 */
export interface MpSubscribeDownloadFile {
  torrentTitle: string;
  siteName: string;
  downloader: string;
  hash: string;
  filePath: string;
}

/** 订阅关联媒体库文件信息（`/api/v1/subscribe/files/{id}`）。 */
export interface MpSubscribeLibraryFile {
  storage: string;
  filePath: string;
  server: string;
  serverType: string;
  itemId: string;
}

/** 订阅单集或正片关联文件集合。 */
export interface MpSubscribeEpisodeFiles {
  episodeKey: string;
  episodeNumber: number;
  title: string;
  description: string;
  backdropUrl: string;
  downloads: MpSubscribeDownloadFile[];
  libraries: MpSubscribeLibraryFile[];
}

/** 订阅文件详情完整响应模型（`/api/v1/subscribe/files/{id}`）。 */
export interface MpSubscribeFilesInfo {
  subscribe: MpSubscribeItem | null;
  episodes: MpSubscribeEpisodeFiles[];
  totalCount: number;
  downloadedCount: number;
  libraryCount: number;
  missingCount: number;
}

/** TMDB 单季分集模型（`/api/v1/tmdb/{tmdbid}/{season}`）。 */
export interface MpTmdbEpisodeItem {
  id: string;
  seasonNumber: number;
  episodeNumber: number;
  title: string;
  overview: string;
  airDate: string;
  runtimeMinutes: number;
  vote: number;
  stillUrl: string;
}

/** 媒体服务器音视频/字幕轨道模型（`/api/v1/mediaserver/detail`）。 */
export interface MpMediaServerStream {
  index: number;
  type: string;
  codec: string;
  language: string;
  title: string;
  displayTitle: string;
  isDefault: boolean;
  isForced: boolean;
  isExternal: boolean;
  subtitleId: string;
  channels: number;
  channelLayout: string;
  bitrate: number;
  width: number;
  height: number;
  videoRange: string;
  frameRate?: string;
  profile?: string;
  level?: string;
  aspectRatio?: string;
  isInterlaced?: boolean;
  colorPrimaries?: string;
  colorSpace?: string;
  bitDepth?: number;
  sampleRate?: number;
  inferredAspectRatio: string;
  formattedBitrate: string;
}

/** 播前音轨或字幕可选轨道项。 */
export interface MpMediaTrackOption {
  index: number;
  ordinal: number;
  type: string;
  label: string;
  language: string;
  codec: string;
  isDefault: boolean;
  isForced: boolean;
  isExternal: boolean;
  subtitleId: string;
}

/** 媒体服务器多版本媒体源模型（附带预解析的播前可选音轨与字幕清单）。 */
export interface MpMediaServerSource {
  id: string;
  name: string;
  container: string;
  sizeBytes: number;
  bitrate: number;
  durationMs: number;
  streams: MpMediaServerStream[];
  audioTracks: MpMediaTrackOption[];
  subtitleTracks: MpMediaTrackOption[];
}

/** 媒体服务器播前源选择与音轨/字幕轨道信息（`fetchMediaServerPlaybackInfo`）。 */
export interface MpPlaybackSource {
  id: string;
  name: string;
  container: string;
  sizeBytes: number;
  bitrate: number;
  durationMs: number;
  streams: MpMediaServerStream[];
  audioTracks: MpMediaTrackOption[];
  subtitleTracks: MpMediaTrackOption[];
}

/** 媒体服务器演职员模型。 */
export interface MpMediaServerPerson {
  id: string;
  name: string;
  role: string;
  type: string;
  imageUrl: string;
}

/** 媒体服务器季或单集卡片模型（`/api/v1/mediaserver/seasons` & `season-episodes`）。 */
export interface MpMediaServerEpisode {
  itemId: string;
  server: string;
  serverType: string;
  itemType: string;
  title: string;
  subtitle: string;
  overview: string;
  year: string;
  premiereDate: string;
  rating: number;
  durationMs: number;
  posterUrl: string;
  backdropUrl: string;
  thumbUrl: string;
  seriesId: string;
  seriesName: string;
  seasonId: string;
  seasonNumber: number;
  episodeNumber: number;
  childCount: number;
  played: boolean;
  playedKnown?: boolean;
  playedPercentage: number;
  resumePositionMs: number;
  artist?: string;
  album?: string;
  discNumber?: number;
  trackNumber?: number;
}

/** 单来源媒体评分微标展示模型（如 IMDb / TMDB / 烂番茄新鲜度 / 豆瓣 / Bangumi）。 */
export interface MpMediaRatingBadge {
  source: string;
  label: string;
}

/** 分卷作品中可独立起播的一段，顺序与后端返回一致。 */
export interface MpMediaServerPart {
  itemId: string;
  index: number;
  name: string;
  durationMs?: number;
  path?: string;
  mediaSourceId?: string;
}

/** 获取所选版本自己的详情条目标识，不把普通媒体源当作独立版本。 */
export function multipartDetailItemId(itemId: string, sourceId: string, serverType: string): string {
  return ['emby', 'jellyfin'].includes(serverType.toLowerCase()) && sourceId.trim().length > 0
    ? sourceId.trim() : itemId;
}

/** 仅有效的完整多段队列启用选段，不推测未返回的后续分卷。 */
export function playableMediaParts(parts?: MpMediaServerPart[]): MpMediaServerPart[] {
  const list = parts ?? [];
  const ids = new Set<string>();
  for (const part of list) {
    if (part.itemId.trim().length === 0 || ids.has(part.itemId)) { return []; }
    ids.add(part.itemId);
  }
  return list.length > 1 ? list : [];
}

/** 媒体服务器单个条目完整详情模型（`/api/v1/mediaserver/detail`）。 */
export interface MpMediaServerDetail {
  itemId: string;
  server: string;
  serverType: string;
  itemType: string;
  mediaType: string;
  title: string;
  originalTitle: string;
  subtitle: string;
  tagline: string;
  overview: string;
  year: string;
  premiereDate: string;
  rating: number;
  criticRating?: number;
  ratings?: MpMediaRatingBadge[];
  officialRating: string;
  durationMs: number;
  posterUrl: string;
  backdropUrl: string;
  thumbUrl: string;
  genres: string[];
  studios: string[];
  people: MpMediaServerPerson[];
  mediaSource: string;
  mediaId: string;
  imdbId: string;
  tmdbId: string;
  tvdbId: string;
  doubanId: string;
  parentId: string;
  seriesId: string;
  seriesName: string;
  seasonId: string;
  seasonName: string;
  seasonNumber: number;
  episodeNumber: number;
  seasonCount: number;
  episodeCount: number;
  childCount?: number;
  played: boolean;
  playedKnown?: boolean;
  playedPercentage: number;
  resumePositionMs: number;
  mediaSources: MpMediaServerSource[];
  partCount?: number;
  parts?: MpMediaServerPart[];
  playUrl: string;
  canPlay: boolean;
  favorite?: boolean;
  artist?: string;
  album?: string;
  discNumber?: number;
  trackNumber?: number;
}

/** Navidrome 专辑曲目优先走 `season-episodes`，本地与 Emby/Jellyfin 优先走 `browse?parent_id=...`。 */
export function prefersSeasonEpisodesForAlbumTracks(serverType: string): boolean {
  return (serverType ?? '').trim().toLowerCase() === 'navidrome';
}

/** 过滤去重专辑曲目；仅存在显式碟片/曲目序号时按 `(disc, track)` 稳定排序，否则保留服务端顺序。 */
export function filterAndSortAlbumTracks(items: MpMediaServerEpisode[]): MpMediaServerEpisode[] {
  const audioOnly: MpMediaServerEpisode[] = [];
  for (let i = 0; i < items.length; i++) {
    const it = items[i];
    const kind = (it.itemType ?? '').trim().toLowerCase();
    if (kind === 'audio' || kind === '') {
      audioOnly.push(it);
    }
  }
  const source: MpMediaServerEpisode[] = audioOnly.length > 0 ? audioOnly : items.filter((it: MpMediaServerEpisode) => {
    const kind = (it.itemType ?? '').trim().toLowerCase();
    return kind !== 'musicalbum' && kind !== 'music_album' && kind !== 'series' && kind !== 'season' && kind !== 'folder' && kind !== 'boxset';
  });
  const seen = new Set<string>();
  const deduped: MpMediaServerEpisode[] = [];
  for (let i = 0; i < source.length; i++) {
    const it = source[i];
    if (it.itemId.length > 0 && !seen.has(it.itemId)) {
      seen.add(it.itemId);
      deduped.push(it);
    }
  }
  const hasExplicitOrder = deduped.some((it: MpMediaServerEpisode) => {
    const trackNo = (it.trackNumber ?? 0) > 0 ? (it.trackNumber ?? 0) : it.episodeNumber;
    const discNo = (it.discNumber ?? 0) > 0 ? (it.discNumber ?? 0) : (it.seasonNumber > 0 ? it.seasonNumber : 0);
    return trackNo > 0 || discNo > 0;
  });
  if (!hasExplicitOrder) {
    return deduped;
  }
  const indexed: Array<[number, MpMediaServerEpisode]> = [];
  for (let i = 0; i < deduped.length; i++) {
    indexed.push([i, deduped[i]]);
  }
  indexed.sort((a: [number, MpMediaServerEpisode], b: [number, MpMediaServerEpisode]) => {
    const discA = (a[1].discNumber ?? 0) > 0 ? (a[1].discNumber ?? 1) : (a[1].seasonNumber > 0 ? a[1].seasonNumber : 1);
    const discB = (b[1].discNumber ?? 0) > 0 ? (b[1].discNumber ?? 1) : (b[1].seasonNumber > 0 ? b[1].seasonNumber : 1);
    if (discA !== discB) { return discA - discB; }
    const trackA = (a[1].trackNumber ?? 0) > 0 ? (a[1].trackNumber ?? 0) : (a[1].episodeNumber > 0 ? a[1].episodeNumber : Number.MAX_SAFE_INTEGER);
    const trackB = (b[1].trackNumber ?? 0) > 0 ? (b[1].trackNumber ?? 0) : (b[1].episodeNumber > 0 ? b[1].episodeNumber : Number.MAX_SAFE_INTEGER);
    if (trackA !== trackB) { return trackA - trackB; }
    return a[0] - b[0];
  });
  const sorted: MpMediaServerEpisode[] = [];
  for (let i = 0; i < indexed.length; i++) {
    sorted.push(indexed[i][1]);
  }
  return sorted;
}

function gcdPositive(a: number, b: number): number {
  let x = Math.abs(Math.round(a));
  let y = Math.abs(Math.round(b));
  while (y !== 0) {
    const t = x % y;
    x = y;
    y = t;
  }
  return x > 0 ? x : 1;
}

function inferStreamAspectRatio(width: number, height: number, explicitRatio: string): string {
  const clean = explicitRatio.trim();
  if (clean.length > 0) { return clean; }
  if (width > 0 && height > 0) {
    const g = gcdPositive(width, height);
    return `${Math.round(width / g)}:${Math.round(height / g)}`;
  }
  return '';
}

function formatStreamBitrate(bitrate: number, streamType: string): string {
  if (!Number.isFinite(bitrate) || bitrate <= 0) { return ''; }
  if (streamType === 'video' && bitrate >= 1000000) {
    return `${(bitrate / 1000000).toFixed(1)}mbps`;
  }
  if (bitrate >= 10000000) {
    return `${(bitrate / 1000000).toFixed(1)}mbps`;
  }
  if (bitrate >= 1000) {
    return `${Math.round(bitrate / 1000)}kbps`;
  }
  return `${Math.round(bitrate)}bps`;
}

function normalizeMediaSourceCode(raw: string): string {
  const s = (raw ?? '').trim().toLowerCase();
  if (!s) { return ''; }
  if (s === 'tmdb' || s === 'themoviedb' || s === 'tmdb_movies' || s === 'tmdb_tvs' || s === 'subscribe_popular') {
    return 'themoviedb';
  }
  if (s === 'douban' || s === 'douban_movies' || s === 'douban_tvs') {
    return 'douban';
  }
  if (s === 'bangumi' || s === 'bgm') {
    return 'bangumi';
  }
  if (s === 'anilist') {
    return 'anilist';
  }
  if (s === 'imdb') {
    return 'imdb';
  }
  if (s === 'tvdb') {
    return 'tvdb';
  }
  if (s === 'musicbrainz' || s === 'listenbrainz') {
    return 'musicbrainz';
  }
  if (s === 'doubanmusic' || s === 'douban_music') {
    return 'doubanmusic';
  }
  if (s === 'theaudiodb' || s === 'audio_db') {
    return 'theaudiodb';
  }
  return '';
}

function mediaPrefixForSource(sourceCode: string): string {
  const norm = normalizeMediaSourceCode(sourceCode);
  if (norm === 'themoviedb') { return 'tmdb'; }
  return norm || sourceCode.trim().toLowerCase();
}

function stripKnownMediaPrefix(rawVal: string): string {
  let clean = (rawVal ?? '').trim();
  if (!clean) { return ''; }
  const idx = clean.indexOf(':');
  if (idx > 0) {
    const left = clean.substring(0, idx).trim();
    if (/^[a-zA-Z_-]+$/.test(left)) {
      clean = clean.substring(idx + 1).trim();
    }
  }
  const lower = clean.toLowerCase();
  if (!clean || clean === '0' || lower === 'null' || lower === 'none' || lower === 'undefined') {
    return '';
  }
  return clean;
}

function normalizeMediaTypeForV3(rawType: string, hasSeasons: boolean = false): string {
  const lower = (rawType ?? '').trim().toLowerCase();
  if (
    hasSeasons ||
    lower === '电视剧' ||
    lower === 'tv' ||
    lower === 'series' ||
    lower === 'season' ||
    lower === 'episode' ||
    lower === '番剧'
  ) {
    return '电视剧';
  }
  if (lower === '音乐' || lower === 'music' || lower === 'audio' || lower === 'musicalbum' || lower === 'track') {
    return '音乐';
  }
  return '电影';
}

/** 安全的 JSON 字典访问工具（严格满足 ArkTS 静态类型约束，绝不抛出 null 异常）。 */
function asRec(v: Object | null | undefined): Record<string, Object> | null {
  if (v !== null && v !== undefined && typeof v === 'object' && !Array.isArray(v)) {
    return v as Record<string, Object>;
  }
  return null;
}

/** 只接纳数组值，避免对象响应进入列表消费。 */
function asArr(v: Object | null | undefined): Object[] {
  if (v !== null && v !== undefined && Array.isArray(v)) {
    return v as Object[];
  }
  return [];
}

/** 读取字符串字段并将缺失或空值转换为明确默认值。 */
function strVal(obj: Record<string, Object> | null, key: string, fallback: string = ''): string {
  if (!obj) { return fallback; }
  const v = obj[key];
  if (v === null || v === undefined) { return fallback; }
  return String(v);
}

/** 读取有限数值字段，畸形数字按调用方默认值处理。 */
function numVal(obj: Record<string, Object> | null, key: string, fallback: number = 0): number {
  if (!obj) { return fallback; }
  const v = obj[key];
  if (v === null || v === undefined) { return fallback; }
  const n = Number(v);
  return Number.isFinite(n) ? n : fallback;
}

/** 兼容布尔与字符串字段，缺失时保留明确默认状态。 */
function boolVal(obj: Record<string, Object> | null, key: string, fallback: boolean = false): boolean {
  if (!obj) { return fallback; }
  const v = obj[key];
  if (v === null || v === undefined) { return fallback; }
  if (typeof v === 'boolean') { return v; }
  if (typeof v === 'number') { return v !== 0; }
  return String(v).toLowerCase() === 'true';
}

/** 解析后端 `APP_RESOURCE_SEARCH_ENABLE` 全局开关；缺省、空值或旧后端默认返回 `true`，仅显式禁用值返回 `false`。 */
export function parseResourceSearchEnable(root: Record<string, Object> | null): boolean {
  return parseDefaultEnabledFeature(root, 'APP_RESOURCE_SEARCH_ENABLE');
}

/** 解析默认开启的音乐策略，旧后端不提供字段时保留原有行为。 */
export function parseMusicEnable(root: Record<string, Object> | null): boolean {
  return parseDefaultEnabledFeature(root, 'MUSIC_ENABLE');
}

/** 解析显式关闭值，避免缺失或无效配置误关业务。 */
function parseDefaultEnabledFeature(root: Record<string, Object> | null, key: string): boolean {
  if (!root) { return true; }
  const v = root[key];
  if (v === null || v === undefined) { return true; }
  if (typeof v === 'boolean') { return v; }
  if (typeof v === 'number') { return v !== 0; }
  if (typeof v === 'string') {
    const normalized = v.trim().toLowerCase();
    if (normalized.length === 0) { return true; }
    if (normalized === 'false' || normalized === '0' || normalized === 'no' || normalized === 'off') {
      return false;
    }
    return true;
  }
  return true;
}

/** 解析业务 JSON，畸形响应交由调用方按失败或空态处理。 */
function parseJsonSafe(raw: string): Object | null {
  try {
    if (!raw || raw.trim().length === 0) { return null; }
    return JSON.parse(raw) as Object;
  } catch {
    return null;
  }
}

/** 兼容裸数组、`{"data": [...]}`、`{"list": [...]}`、`{"items": [...]}` 等 MoviePilot V3 响应包。 */
function unwrapArray(parsed: Object | null): Object[] {
  if (!parsed) { return []; }
  if (Array.isArray(parsed)) { return parsed as Object[]; }
  const rec = asRec(parsed);
  if (!rec) { return []; }
  if (Array.isArray(rec['data'])) { return rec['data'] as Object[]; }
  const dataRec = asRec(rec['data']);
  if (dataRec) {
    if (Array.isArray(dataRec['list'])) { return dataRec['list'] as Object[]; }
    if (Array.isArray(dataRec['items'])) { return dataRec['items'] as Object[]; }
    if (Array.isArray(dataRec['results'])) { return dataRec['results'] as Object[]; }
  }
  if (Array.isArray(rec['list'])) { return rec['list'] as Object[]; }
  if (Array.isArray(rec['items'])) { return rec['items'] as Object[]; }
  if (Array.isArray(rec['results'])) { return rec['results'] as Object[]; }
  return [];
}

/** 确认列表响应确实包含数组，区分合法空列表与解析失败后的空值回退。 */
function hasArrayPayload(parsed: Object | null): boolean {
  if (Array.isArray(parsed)) { return true; }
  const rec = asRec(parsed);
  if (!rec) { return false; }
  if (Array.isArray(rec['data']) || Array.isArray(rec['list']) || Array.isArray(rec['items']) || Array.isArray(rec['results'])) {
    return true;
  }
  const dataRec = asRec(rec['data']);
  return dataRec !== null && (Array.isArray(dataRec['list']) || Array.isArray(dataRec['items']) || Array.isArray(dataRec['results']));
}

/** 小组件严格读取时要求成功 HTTP，避免把认证或网络错误伪装为新鲜空数据。 */
function requireWidgetResponse(response: NativeHttpResponse, label: string): void {
  if (response.status < 200 || response.status >= 300) {
    throw new Error(`${label}读取失败（HTTP ${response.status}）`);
  }
}

/** 解包对象型 data 信封，同时兼容后端直接对象响应。 */
function unwrapObject(parsed: Object | null): Record<string, Object> | null {
  const rec = asRec(parsed);
  if (!rec) { return null; }
  const inner = asRec(rec['data']);
  if (inner && rec['success'] !== undefined) {
    return inner;
  }
  return rec;
}

/** 工作流更新时不回写服务端维护的运行时字段，避免定义保存覆盖执行状态。 */
const WORKFLOW_RUNTIME_FIELDS: string[] = [
  'state', 'result', 'run_count', 'current_action', 'last_time', 'next_run_time',
  'status', 'running', 'is_running', 'execution_count', 'execution_state', 'last_error', 'error'
];

/** 判断字段是否属于工作流运行时状态。 */
function isWorkflowRuntimeField(key: string): boolean {
  return WORKFLOW_RUNTIME_FIELDS.indexOf(key) >= 0;
}

export function formatByteSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) { return '0 B'; }
  const units: string[] = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  let idx = 0;
  let val = bytes;
  while (val >= 1024 && idx < units.length - 1) {
    val /= 1024;
    idx++;
  }
  return `${val >= 100 ? val.toFixed(0) : (val >= 10 ? val.toFixed(1) : val.toFixed(2))} ${units[idx]}`;
}

export function formatSpeed(bytesPerSec: number): string {
  if (!Number.isFinite(bytesPerSec) || bytesPerSec <= 0) { return '0 B/s'; }
  return `${formatByteSize(bytesPerSec)}/s`;
}

/**
 * MoviePilot V3 鸿蒙端统一实时数据仓库（Singleton）。
 * 100% 消费真实 MoviePilot V3 REST API，严禁在运行时回退虚假演示数据。
 */
export class MoviePilotRepository {
  /** AppStorage 键：后端全局资源搜索开关（默认 `true`，兼容未下发该字段的旧后端）。 */
  static readonly KEY_APP_RESOURCE_SEARCH_ENABLE: string = 'mp_app_resource_search_enable';
  /** 助手入口与设置共用的客户端开关，独立于服务端模型是否启用。 */
  static readonly KEY_APP_AGENT_ENABLE: string = 'mp_app_agent_enable';
  /** 多窗口共享的前台标记，最后一个窗口离开时停止采样。 */
  static readonly KEY_DASHBOARD_FOREGROUND: string = 'mp_dashboard_foreground';
  /** 仅共享登录代次，切换身份时清空速率。 */
  static readonly KEY_DASHBOARD_SESSION: string = 'mp_dashboard_session';
  /** 仅服务端明确返回 Lite 时收起完整版专属功能。 */
  static readonly KEY_LITE_EDITION: string = 'mp_lite_edition';
  /** 当前实例音乐策略的响应式存储键，默认开启。 */
  static readonly KEY_LOCAL_LIBRARY_REVISION: string = 'mp_local_library_revision';
  static readonly KEY_MUSIC_ENABLE: string = 'mp_music_enable';
  private static instance: MoviePilotRepository | null = null;
  private storagePlaybackSequence: number = 0;
  readonly transport: NativeRcpTransport = new NativeRcpTransport();
  private multiRatingsCache: Map<string, MpMediaRatingBadge[]> = new Map<string, MpMediaRatingBadge[]>();
  private nativePasskeySessionGeneration: number = 0;
  private legacyMarketPluginsCache: MpPluginItem[] | null = null;
  private legacyMarketSessionGen: number = -1;
  private globalPolicyRequest: number = 0;
  private appliedGlobalPolicyRequest: number = 0;
  private appliedGlobalPolicy: MpAgentGlobalPolicy | null = null;
  private loginAttemptGeneration: number = 0;
  private cachedAgentConversation: AgentConversationController | null = null;
  private agentForegroundOwners: Set<Object> = new Set<Object>();
  baseUrl: string = '';
  token: string = '';
  userName: string = '';
  isSuperuser: boolean = false;
  userAvatar: string = '';
  userLevel: number = 1;
  /** 当前用户权限解析状态；未完成服务端校验前不向 UI 授予受保护入口。 */
  permissionState: HarmonyPermissionState = newUnknownPermissionState();

  /** 订阅设置读写使用同一登录代次，用户资料刷新无需销毁草稿。 */
  settingsSessionGeneration(): number {
    return this.nativePasskeySessionGeneration;
  }

  /** 用既有认证代次标识对话归属，不包含令牌、实例地址或用户资料。 */
  agentConversationScopeID(): string {
    return `harmony-agent:${this.nativePasskeySessionGeneration}`;
  }

  /** 按实际 Ability 实例汇总前台窗口资格；清理只通知既有控制器，不惰性创建会话。 */
  setAgentApplicationForeground(owner: Object, active: boolean): void {
    if (active) { this.agentForegroundOwners.add(owner); }
    else { this.agentForegroundOwners.delete(owner); }
    const visible = this.agentForegroundOwners.size > 0;
    this.cachedAgentConversation?.setApplicationForeground(visible);
    try { AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_DASHBOARD_FOREGROUND, visible); } catch { }
  }

  /** 同一认证代次复用唯一对话控制器，页面重入不创建第二套可写消息状态。 */
  getAgentConversationController(): AgentConversationController {
    const scope = this.agentConversationScopeID();
    if (this.cachedAgentConversation && this.cachedAgentConversation.scopeID === scope) {
      return this.cachedAgentConversation;
    }
    const previous = this.cachedAgentConversation;
    this.cachedAgentConversation = null;
    if (previous) { previous.dispose(); }
    const controller = new AgentConversationController(this);
    controller.setApplicationForeground(this.agentForegroundOwners.size > 0);
    this.cachedAgentConversation = controller;
    return controller;
  }

  /** 所有认证代次变更共用释放入口，先撤销旧归属再释放流、回调和订阅。 */
  private advanceNativeSessionGeneration(): void {
    const previous = this.cachedAgentConversation;
    this.cachedAgentConversation = null;
    this.nativePasskeySessionGeneration++;
    this.appliedGlobalPolicy = null;
    this.appliedGlobalPolicyAt = 0;
    this.appliedGlobalPolicyGen = -1;
    this.globalPolicyInflight = null;
    this.globalPolicyInflightGen = -1;
    this.cachedMediaSearchSources = null;
    this.cachedMediaSearchSourcesAt = 0;
    this.cachedMediaSearchSourcesGen = -1;
    this.mediaSearchSourcesInflight = null;
    this.mediaSearchSourcesInflightGen = -1;
    this.invalidateMediaServersCache();
    this.invalidateSubscriptionsCache();
    this.dashboardScheduleCache = null;
    this.dashboardScheduleCacheAt = 0;
    this.dashboardScheduleCacheGen = -1;
    this.dashboardScheduleInflight = null;
    this.dashboardScheduleInflightGen = -1;
    this.legacyMarketPluginsCache = null;
    this.legacyMarketSessionGen = -1;
    this.freshLoginUserResolvedGen = -1;
    this.freshLoginUserResolvedAt = 0;
    this.siteIconInflight.clear();
    MoviePilotRepository.setLiteEdition(false);
    MoviePilotRepository.setAppAgentEnabled(false);
    this.cachedMediaServers = new Map<string, string>();
    try { AppStorage.setOrCreate<number>(MoviePilotRepository.KEY_DASHBOARD_SESSION, this.nativePasskeySessionGeneration); } catch { }
    if (previous) { previous.dispose(); }
  }

  /** 只使用当前登录的账号编号判断会话归属，无法确定时不接续已标明所有者的记录。 */
  agentAccountID(): string {
    const claims = MoviePilotRepository.jwtClaims(this.token);
    const subject = claims ? strVal(claims, 'sub') : '';
    return /^[1-9][0-9]*$/.test(subject) ? subject : '';
  }

  /** 从不可变 sub 派生存储归属；无法确认账号时不使用共享桶。 */
  accountStorageScope(): string {
    const subject = this.agentAccountID();
    if (!subject) { return ''; }
    return encodeURIComponent(JSON.stringify([RustCoreBridge.normalizeServerAddress(this.baseUrl), subject]));
  }

  /** 解码已认证令牌的业务声明，仅用于展示和存储归属，不作为权限验证。 */
  private static jwtClaims(token: string): Record<string, Object> | null {
    const parts = token.split('.');
    if (parts.length !== 3) { return null; }
    try {
      let payload = parts[1].replace(/-/g, '+').replace(/_/g, '/');
      payload += '='.repeat((4 - payload.length % 4) % 4);
      const bytes = new util.Base64Helper().decodeSync(payload);
      const text = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
      return asRec(parseJsonSafe(text));
    } catch {
      return null;
    }
  }

  /** 读取签发等级供重启展示，缺失时使用调用方既有回退。 */
  static parseJwtLevel(token: string): number | null {
    const claims = MoviePilotRepository.jwtClaims(token);
    if (!claims || claims['level'] === undefined || claims['level'] === null) { return null; }
    const level = Number(claims['level']);
    return Number.isFinite(level) && level >= 0 ? Math.trunc(level) : null;
  }

  /** 同步资源搜索全局开关到 AppStorage（兼容无 ArkUI 全局对象的单测环境）。 */
  private static setAppStorageResourceSearchEnable(enabled: boolean): void {
    try {
      AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, enabled);
    } catch {
      // ignore in non-ArkUI unit test harness
    }
  }

  /** 切换实例或读取全局策略时同步版本标记。 */
  private static setLiteEdition(lite: boolean): void {
    try { AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_LITE_EDITION, lite); } catch { }
  }

  /** 旧服务和没有 ArkUI 存储的环境按完整版处理。 */
  static isLiteEdition(): boolean {
    try { return AppStorage.get<boolean>(MoviePilotRepository.KEY_LITE_EDITION) === true; } catch { return false; }
  }

  /** 登录或切换身份后暂不展示助手，收到有效策略再兼容未提供开关的旧服务。 */
  private static setAppAgentEnabled(enabled: boolean): void {
    try { AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_APP_AGENT_ENABLE, enabled); } catch { }
  }

  /** 更新实例音乐策略，兼容无 ArkUI 的测试环境。 */
  private static setMusicEnabled(enabled: boolean): void {
    try { AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_MUSIC_ENABLE, enabled); } catch { }
  }

  /** 读取当前实例音乐开关，缺省为开启。 */
  static isMusicEnabled(): boolean {
    try { return AppStorage.get<boolean>(MoviePilotRepository.KEY_MUSIC_ENABLE) !== false; } catch { return true; }
  }

  /** 读取当前生效的 `APP_RESOURCE_SEARCH_ENABLE` 状态（默认 `true`）。 */
  static isResourceSearchEnabled(): boolean {
    try {
      const enabled = AppStorage.get<boolean>(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE);
      return enabled !== false;
    } catch {
      return true;
    }
  }

  /** 音乐关闭时排除音频与音乐分类，影视及自动类型继续沿用原流程。 */
  static allowsMediaType(type: string): boolean {
    return MoviePilotRepository.isMusicEnabled() || !['音乐', '音频', 'music', 'audio', 'musicalbum'].includes(type.trim().toLowerCase());
  }

  /** 判断继续观看条目是否属于音乐或音频内容（继续观看栏目仅展示影视条目）。 */
  static isMusicContinueWatchingItem(type: string, itemType: string = '', serverType: string = ''): boolean {
    const musicTypes: string[] = ['音乐', '音频', 'music', 'audio', 'musicalbum', 'musicartist', 'track'];
    if (musicTypes.includes((type ?? '').trim().toLowerCase()) ||
      musicTypes.includes((itemType ?? '').trim().toLowerCase())) {
      return true;
    }
    return (serverType ?? '').trim().toLowerCase() === 'navidrome';
  }

  /** 纯音乐来源受开关约束，豆瓣等影视混合来源保留。 */
  static allowsMediaSource(source: string): boolean {
    return MoviePilotRepository.isMusicEnabled() || !['musicbrainz', 'theaudiodb', 'doubanmusic', 'douban_music', 'listenbrainz'].includes(source.trim().toLowerCase());
  }

  /** 使用原始目录媒体类型筛选，隐藏目录的持久配置不变。 */
  static allowsDirectory(directory: MpDirectoryConfig): boolean {
    const raw = parseJsonSafe(directory.rawJson) as Record<string, Object> | null;
    return MoviePilotRepository.allowsMediaType(raw ? strVal(raw, 'media_type') : '');
  }

  /** 宿主音乐接口统一门禁，覆盖保留弹层与关闭前已排队的操作。 */
  private musicRequestDisabled(segments: string[], query: Record<string, string> = {}): boolean {
    if (MoviePilotRepository.isMusicEnabled()) { return false; }
    if (segments[0] === 'music' || (segments[0] === 'mediaserver' && segments[1] === 'stream-info' && segments[2] === 'music')) { return true; }
    if (['discover', 'recommend'].includes(segments[0]) && (segments[1] ?? '').startsWith('music_')) { return true; }
    return ['type', 'mtype', 'type_name', 'media_type', 'item_type'].some((key: string) => !MoviePilotRepository.allowsMediaType(query[key] ?? '')) ||
      !MoviePilotRepository.allowsMediaSource(query['media_source'] ?? '');
  }

  /** 仅校验业务 JSON 的媒体身份，系统配置中的音乐偏好仍可原样保存。 */
  private musicPayloadDisabled(segments: string[], payload: string): boolean {
    if (MoviePilotRepository.isMusicEnabled() || !['media', 'subscribe', 'transfer'].includes(segments[0] ?? '')) { return false; }
    const parsed = parseJsonSafe(payload) as Record<string, Object> | null;
    if (!parsed) { return false; }
    return ['type', 'mtype', 'type_name', 'media_type'].some((key: string) => !MoviePilotRepository.allowsMediaType(strVal(parsed, key))) ||
      !MoviePilotRepository.allowsMediaSource(strVal(parsed, 'media_source'));
  }

  /** 返回会话仓库并初始化默认开启的实例功能策略。 */
  static shared(): MoviePilotRepository {
    if (!MoviePilotRepository.instance) {
      const repo = new MoviePilotRepository();
      repo.transport.cfAccessTokenProvider = (requestUrl: string): string => {
        return CloudflareAccessOAuthManager.shared().getAccessTokenForUrl(requestUrl);
      };
      try {
        if (AppStorage.get<boolean>(MoviePilotRepository.KEY_MUSIC_ENABLE) === undefined) {
          MoviePilotRepository.setMusicEnabled(true);
        }
        if (AppStorage.get<boolean>(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) === undefined) {
          AppStorage.setOrCreate<boolean>(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, true);
        }
      } catch {
        // ignore in non-ArkUI unit test harness
      }
      MoviePilotRepository.instance = repo;
    }
    return MoviePilotRepository.instance;
  }

  private siteIconCache: Map<number, string> = new Map<number, string>();
  private siteIconInflight: Map<number, Promise<string>> = new Map<number, Promise<string>>();
  private appliedGlobalPolicyAt: number = 0;
  private appliedGlobalPolicyGen: number = -1;
  private globalPolicyInflight: Promise<MpAgentGlobalPolicy | null> | null = null;
  private globalPolicyInflightGen: number = -1;
  private cachedMediaSearchSources: MpMediaSearchSource[] | null = null;
  private cachedMediaSearchSourcesAt: number = 0;
  private cachedMediaSearchSourcesGen: number = -1;
  private mediaSearchSourcesInflight: Promise<MpMediaSearchSource[]> | null = null;
  private mediaSearchSourcesInflightGen: number = -1;
  private cachedOrderedMediaServers: string[] | null = null;
  private cachedOrderedMediaServersAt: number = 0;
  private cachedOrderedMediaServersGen: number = -1;
  private orderedMediaServersInflight: Promise<string[]> | null = null;
  private orderedMediaServersInflightGen: number = -1;
  private dashboardScheduleCache: NativeHttpResponse | null = null;
  private dashboardScheduleCacheAt: number = 0;
  private dashboardScheduleCacheGen: number = -1;
  private dashboardScheduleInflight: Promise<NativeHttpResponse> | null = null;
  private dashboardScheduleInflightGen: number = -1;
  private freshLoginUserResolvedGen: number = -1;
  private freshLoginUserResolvedAt: number = 0;
  globalImageCache: boolean = false;
  tmdbImageDomain: string = 'image.tmdb.org';
  bangumiProxyEnable: boolean = false;
  bangumiImageDomain: string = '';
  private imageContextReadyOrigin: string = '';
  private imageContextInflight: Promise<void> | null = null;

  private imageConfigStorageKey(origin: string): string {
    return `mp_global_img_cfg_v1_${encodeURIComponent(origin)}`;
  }

  private resetImageConfigState(nextOrigin: string): void {
    this.globalImageCache = false;
    this.tmdbImageDomain = 'image.tmdb.org';
    this.bangumiProxyEnable = false;
    this.bangumiImageDomain = '';
    this.imageContextReadyOrigin = '';
    this.imageContextInflight = null;
    if (nextOrigin.length > 0) {
      this.restoreCachedImageConfig(nextOrigin).catch(() => {});
    }
  }

  /** 缓存补读绑定账号代次，同地址重登也不能应用旧恢复结果。 */
  private async restoreCachedImageConfig(origin: string): Promise<void> {
    const generation = this.nativePasskeySessionGeneration;
    if (!origin || origin !== this.baseUrl) { return; }
    try {
      const raw = await NativeHuksStore.shared().loadString(this.imageConfigStorageKey(origin));
      if (!raw || origin !== this.baseUrl || generation !== this.nativePasskeySessionGeneration) { return; }
      const rec = asRec(parseJsonSafe(raw));
      if (!rec) { return; }
      this.applyGlobalImageRecord(rec, false);
    } catch {
      // ignore cache load errors
    }
  }

  private applyGlobalImageRecord(rec: Record<string, Object>, persist: boolean): void {
    if (rec['GLOBAL_IMAGE_CACHE'] !== undefined && rec['GLOBAL_IMAGE_CACHE'] !== null) {
      this.globalImageCache = boolVal(rec, 'GLOBAL_IMAGE_CACHE', false);
    }
    const tmdbDom = strVal(rec, 'TMDB_IMAGE_DOMAIN').trim().replace(/^https?:\/\//i, '').replace(/\/+$/, '');
    if (tmdbDom.length > 0) {
      this.tmdbImageDomain = tmdbDom;
    } else if (rec['TMDB_IMAGE_DOMAIN'] !== undefined) {
      this.tmdbImageDomain = 'image.tmdb.org';
    }
    if (rec['BANGUMI_PROXY_ENABLE'] !== undefined && rec['BANGUMI_PROXY_ENABLE'] !== null) {
      this.bangumiProxyEnable = boolVal(rec, 'BANGUMI_PROXY_ENABLE', false);
    }
    if (rec['BANGUMI_IMAGE_DOMAIN'] !== undefined) {
      this.bangumiImageDomain = strVal(rec, 'BANGUMI_IMAGE_DOMAIN').trim().replace(/^https?:\/\//i, '').replace(/\/+$/, '');
    }
    if (persist && this.baseUrl.length > 0) {
      const snap: Record<string, Object> = {};
      snap['GLOBAL_IMAGE_CACHE'] = this.globalImageCache;
      snap['TMDB_IMAGE_DOMAIN'] = this.tmdbImageDomain;
      snap['BANGUMI_PROXY_ENABLE'] = this.bangumiProxyEnable;
      snap['BANGUMI_IMAGE_DOMAIN'] = this.bangumiImageDomain;
      NativeHuksStore.shared().saveString(this.imageConfigStorageKey(this.baseUrl), JSON.stringify(snap)).catch(() => {});
    }
  }

  /** 拉取后端全局图片缓存与自定义图片域名配置（对齐 Web 端 `/api/v1/system/global?token=moviepilot`）。 */
  async refreshGlobalImageSettings(): Promise<void> {
    const generation = this.nativePasskeySessionGeneration;
    const origin = this.baseUrl;
    if (!origin) { return; }
    try {
      const url = RustCoreBridge.buildV3EndpointUrl(origin, ['system', 'global'], { 'token': 'moviepilot' });
      const resp = await this.transport.execute(url, 'GET', '');
      if (origin !== this.baseUrl || generation !== this.nativePasskeySessionGeneration) { return; }
      if (resp.status === 200) {
        const root = unwrapObject(parseJsonSafe(resp.body));
        if (root) {
          this.applyGlobalImageRecord(root, true);
          return;
        }
      }
    } catch {
      // fallback below
    }
    if (generation === this.nativePasskeySessionGeneration && origin === this.baseUrl && this.token.length > 0 && this.isSuperuser) {
      try {
        const envResp = await this.get(['system', 'env']);
        if (generation === this.nativePasskeySessionGeneration && origin === this.baseUrl && envResp.status === 200) {
          const envObj = unwrapObject(parseJsonSafe(envResp.body));
          if (envObj) {
            this.applyGlobalImageRecord(envObj, true);
          }
        }
      } catch {
        // ignore fallback errors
      }
    }
  }

  /** 确保当前实例已同步全局图片缓存开关并持有同源 `MoviePilot` 资源 Cookie（并发去重）。 */
  async ensureImageContextReady(): Promise<void> {
    const origin = this.baseUrl;
    if (!origin) { return; }
    if (this.imageContextReadyOrigin === origin && (this.token.length === 0 || this.transport.hasCookie('MoviePilot'))) {
      return;
    }
    if (this.imageContextInflight) {
      await this.imageContextInflight;
      return;
    }
    const task = this.runImageContextBootstrap(origin);
    this.imageContextInflight = task;
    try {
      await task;
    } finally {
      if (this.imageContextInflight === task) {
        this.imageContextInflight = null;
      }
    }
  }

  /** 预热任务每次等待后核对原会话，旧任务不得为新账号启动补读。 */
  private async runImageContextBootstrap(origin: string): Promise<void> {
    const generation = this.nativePasskeySessionGeneration;
    await this.restoreCachedImageConfig(origin);
    if (generation !== this.nativePasskeySessionGeneration || origin !== this.baseUrl) { return; }
    const jobs: Promise<void>[] = [this.refreshGlobalImageSettings()];
    if (this.token.length > 0 && !this.transport.hasCookie('MoviePilot')) {
      jobs.push(this.get(['media', 'source']).then(() => {}).catch(() => {}));
    }
    await Promise.all(jobs);
    if (generation === this.nativePasskeySessionGeneration && origin === this.baseUrl) {
      this.imageContextReadyOrigin = origin;
    }
  }

  /** 以新代次激活实例账号，废弃所有旧原生认证与注册尝试。 */
  configure(baseUrl: string, token: string, userName: string, isSuperuser: boolean, avatar: string = '',
    permissionState: HarmonyPermissionState = newUnknownPermissionState()): void {
    this.cancelLoginAttempt();
    this.advanceNativeSessionGeneration();
    const normalizedBase = RustCoreBridge.normalizeServerAddress(baseUrl);
    const originChanged = normalizedBase !== this.baseUrl;
    this.baseUrl = normalizedBase;
    this.transport.setBaseUrl(this.baseUrl);
    if (originChanged) {
      this.token = '';
      this.transport.setSessionToken('');
      this.resetImageConfigState(this.baseUrl);
      MoviePilotRepository.setAppStorageResourceSearchEnable(true);
      MoviePilotRepository.setMusicEnabled(true);
    }
    CloudflareAccessOAuthManager.shared().hydrateOrigin(this.baseUrl).catch(() => {});
    this.warmClientDeviceIdentity();
    this.token = token;
    this.transport.setSessionToken(token);
    this.userName = userName;
    this.isSuperuser = isSuperuser;
    this.permissionState = permissionState;
    this.userLevel = MoviePilotRepository.parseJwtLevel(token) ?? 1;
    this.userAvatar = avatar;
    this.resumeLocalProgress();
  }

  /** 配置当前实例地址与自签名 HTTPS 证书策略。 */
  configureServer(baseUrl: string, allowSelfSigned: boolean = false): void {
    this.cancelLoginAttempt();
    this.advanceNativeSessionGeneration();
    const normalizedBase = RustCoreBridge.normalizeServerAddress(baseUrl);
    const originChanged = normalizedBase !== this.baseUrl;
    this.baseUrl = normalizedBase;
    this.transport.setBaseUrl(this.baseUrl);
    this.transport.setAllowSelfSigned(allowSelfSigned);
    if (originChanged) {
      this.token = '';
      this.transport.setSessionToken('');
      this.resetImageConfigState(this.baseUrl);
      MoviePilotRepository.setAppStorageResourceSearchEnable(true);
      MoviePilotRepository.setMusicEnabled(true);
    }
    CloudflareAccessOAuthManager.shared().hydrateOrigin(this.baseUrl).catch(() => {});
    this.warmClientDeviceIdentity();
  }

  /** 更新当前会话访问令牌。 */
  setAuthToken(token: string): void {
    this.cancelLoginAttempt();
    this.advanceNativeSessionGeneration();
    this.token = token;
    this.permissionState = newUnknownPermissionState();
    this.transport.setSessionToken(token);
    this.warmClientDeviceIdentity();
    this.resumeLocalProgress();
  }

  /** 在配置实例或激活会话时提前预热持久化设备标识，供同步请求头注入立即携带。 */
  private warmClientDeviceIdentity(): void {
    try {
      HarmonyPlaybackProgressReporter.shared().ensureClientId().catch((): void => {});
    } catch {
      // 脱离鸿蒙运行时的单测桩忽略预热
    }
  }

  /** 仅在确定实例与成员身份后恢复本地进度，网络切换时重新获取当前登录。 */
  private resumeLocalProgress(): void {
    if (!this.token || !this.agentAccountID()) { return; }
    const resume = (): void => {
      HarmonyPlaybackProgressReporter.shared().flushLocalProgress(this).catch((): void => {});
    };
    HarmonyPlaybackRouteResolver.shared().onNetworkAvailable = resume;
    resume();
  }

  /** 注册全局会话失效（HTTP 401 / 过期型 403）登出回调。 */
  setOnSessionExpired(cb: (() => void) | null): void {
    this.transport.onAuthExpired = cb;
  }

  /** 清除当前身份，并阻止旧系统认证结果重新激活会话。 */
  clearSession(): void {
    this.cancelLoginAttempt();
    this.advanceNativeSessionGeneration();
    this.token = '';
    this.transport.setSessionToken('');
    this.userName = ''; this.isSuperuser = false; this.userLevel = 1;
    this.permissionState = newUnknownPermissionState();
    this.userAvatar = '';
    this.cachedSubscriptions = null;
    this.invalidateSubscriptionsCache();
    this.invalidateMediaServersCache();
    this.subscribeAirSchedules?.invalidate();
    this.siteIconCache.clear();
    this.siteIconInflight.clear();
    this.danmakuCommentsCache.clear();
    this.imageContextReadyOrigin = '';
    this.imageContextInflight = null;
    this.transport.clearCookies();
    MoviePilotRepository.setAppStorageResourceSearchEnable(true);
    MoviePilotRepository.setMusicEnabled(true);
  }

  private normalizeExternalImageUrl(rawUrl: string): string {
    const tmdbHost = (this.tmdbImageDomain || 'image.tmdb.org').trim() || 'image.tmdb.org';
    let out = rawUrl
      .replace('https://image.tmdb.org/t/p/original/', `https://${tmdbHost}/t/p/w780/`)
      .replace('http://image.tmdb.org/t/p/original/', `https://${tmdbHost}/t/p/w780/`)
      .replace('https://image.tmdb.org/', `https://${tmdbHost}/`)
      .replace('http://image.tmdb.org/', `https://${tmdbHost}/`)
      .replace('/t/p/original/', '/t/p/w780/');
    if (this.bangumiImageDomain.length > 0 && out.includes('lain.bgm.tv')) {
      out = out
        .replace('https://lain.bgm.tv/', `https://${this.bangumiImageDomain}/`)
        .replace('http://lain.bgm.tv/', `https://${this.bangumiImageDomain}/`);
    }
    return out;
  }

  private static isDoubanImageUrl(url: string): boolean {
    return url.toLowerCase().includes('doubanio.com');
  }

  private static isBangumiDefaultImageUrl(url: string): boolean {
    return url.toLowerCase().includes('lain.bgm.tv');
  }

  private static isMediaServerOrPlainHttpImage(url: string): boolean {
    const lower = url.toLowerCase();
    if (lower.startsWith('http://')) {
      return !lower.includes('://127.0.0.1') && !lower.includes('://localhost');
    }
    return (lower.includes('/items/') && lower.includes('/images/')) || lower.includes('/photo/:/transcode');
  }

  /**
   * 将 TMDB/豆瓣/Bangumi/媒体服务器/本地相对路径解析为与 Web 端一致的图片 URL：
   * - 开启 `GLOBAL_IMAGE_CACHE` 时统一走 `/api/v1/system/cache/image?url=...` 复用后端代理与全局文件缓存；
   * - 关闭 `GLOBAL_IMAGE_CACHE` 时，豆瓣/媒体服务器/HTTP 走 `/system/img/0`，Bangumi 代理走 `/system/img/1`，其余公网 HTTPS 直连并在失败时由加载器自动回退 `/system/img/1`。
   */
  /** 将后端 AI 附件引用补全到真实 `/api/v1` 资源路径，避免把相对引用发到站点根目录。 */
  private resolveAgentAttachmentUrl(rawPath: string): string {
    const clean = (rawPath ?? '').trim();
    if (!clean || !this.baseUrl) { return clean; }
    if (this.transport.isSameOriginUrl(clean)) { return clean; }
    if (clean.startsWith('/api/')) { return `${this.baseUrl}${clean}`; }
    if (clean.startsWith('message/agent/file/')) { return `${this.baseUrl}/api/v1/${clean}`; }
    if (clean.startsWith('/message/agent/file/')) { return `${this.baseUrl}/api/v1${clean}`; }
    return this.resolveImageUrl(clean);
  }

  resolveImageUrl(rawPath: string, useCookies: boolean = false): string {
    const clean = (rawPath ?? '').trim();
    if (!clean || clean.toLowerCase() === 'null' || clean.toLowerCase() === 'none') { return ''; }
    if (clean.startsWith('data:image/')) { return clean; }
    if (!this.baseUrl) { return clean; }
    if (this.transport.isSameOriginUrl(clean)) { return clean; }
    if (clean.startsWith('/api/')) {
      return `${this.baseUrl}${clean}`;
    }
    const tmdbHost = (this.tmdbImageDomain || 'image.tmdb.org').trim() || 'image.tmdb.org';
    let normalized = clean;
    if (normalized.startsWith('/')) {
      normalized = `https://${tmdbHost}/t/p/w500${normalized}`;
    } else if (normalized.startsWith('http://') || normalized.startsWith('https://')) {
      normalized = this.normalizeExternalImageUrl(normalized);
    } else {
      return `${this.baseUrl}/${normalized}`;
    }

    if (normalized.includes('://127.0.0.1') || normalized.includes('://localhost')) {
      return normalized;
    }
    if (useCookies) {
      const cacheFlag = this.globalImageCache ? 'true' : 'false';
      return `${this.baseUrl}/api/v1/system/img/1?imgurl=${encodeURIComponent(normalized)}&cache=${cacheFlag}&use_cookies=true`;
    }
    if (this.globalImageCache) {
      return `${this.baseUrl}/api/v1/system/cache/image?url=${encodeURIComponent(normalized)}`;
    }
    if (MoviePilotRepository.isDoubanImageUrl(normalized) || MoviePilotRepository.isMediaServerOrPlainHttpImage(normalized)) {
      return `${this.baseUrl}/api/v1/system/img/0?imgurl=${encodeURIComponent(normalized)}&cache=false`;
    }
    if (this.bangumiProxyEnable && this.bangumiImageDomain.length === 0 && MoviePilotRepository.isBangumiDefaultImageUrl(normalized)) {
      return `${this.baseUrl}/api/v1/system/img/1?imgurl=${encodeURIComponent(normalized)}&cache=false`;
    }
    return normalized;
  }

  /** 在 `ensureImageContextReady` 完成后按最新 `GLOBAL_IMAGE_CACHE` / 域名配置修正待请求图片 URL。 */
  upgradeImageUrlForCurrentConfig(url: string): string {
    const clean = (url ?? '').trim();
    if (!clean || !this.baseUrl || clean.startsWith('data:image/')) { return clean; }
    if (this.transport.isSameOriginUrl(clean)) {
      if (this.globalImageCache && clean.includes('/api/v1/system/img/') && !clean.includes('use_cookies=true')) {
        const qIdx = clean.indexOf('?');
        if (qIdx > 0) {
          const pairs = clean.substring(qIdx + 1).split('&');
          for (let i = 0; i < pairs.length; i++) {
            if (pairs[i].startsWith('imgurl=')) {
              try {
                const rawTarget = decodeURIComponent(pairs[i].substring('imgurl='.length));
                if (rawTarget.startsWith('http://') || rawTarget.startsWith('https://')) {
                  return `${this.baseUrl}/api/v1/system/cache/image?url=${encodeURIComponent(this.normalizeExternalImageUrl(rawTarget))}`;
                }
              } catch {
                return clean;
              }
            }
          }
        }
      }
      return clean;
    }
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      return this.resolveImageUrl(clean, false);
    }
    return clean;
  }

  /** 当客户端直连外部图片失败（如无本地代理环境）时，回退至后端带代理图片接口 `/api/v1/system/img/1`。 */
  buildBackendProxyFallbackUrl(directUrl: string): string {
    const clean = (directUrl ?? '').trim();
    if (!clean || !this.baseUrl || this.transport.isSameOriginUrl(clean)) { return ''; }
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) { return ''; }
    const cacheFlag = this.globalImageCache ? 'true' : 'false';
    return `${this.baseUrl}/api/v1/system/img/1?imgurl=${encodeURIComponent(clean)}&cache=${cacheFlag}`;
  }

  /** 为锁屏播控中心生成始终同源的图片代理/缓存地址。 */
  private resolveSameOriginArtworkUrl(rawPath: string): string {
    const resolved = this.resolveImageUrl(rawPath, false);
    if (!resolved || !this.baseUrl) { return ''; }
    if (this.transport.isSameOriginUrl(resolved)) { return resolved; }
    if (resolved.startsWith('http://') || resolved.startsWith('https://')) {
      if (this.globalImageCache) {
        return `${this.baseUrl}/api/v1/system/cache/image?url=${encodeURIComponent(resolved)}`;
      }
      const routeSeg = MoviePilotRepository.isDoubanImageUrl(resolved) ? '0' : '1';
      return `${this.baseUrl}/api/v1/system/img/${routeSeg}?imgurl=${encodeURIComponent(resolved)}&cache=false`;
    }
    return '';
  }

  /** 解析插件图标 URL：兼容绝对地址、`data:image/` 与官方插件仓库相对文件名。 */
  resolvePluginIconUrl(rawIcon: string): string {
    const clean = rawIcon.trim();
    if (!clean || clean.toLowerCase() === 'null' || clean.toLowerCase() === 'none') {
      return '';
    }
    if (clean.startsWith('data:image/') || clean.startsWith('http://') || clean.startsWith('https://') || clean.startsWith('/api/')) {
      return this.resolveImageUrl(clean);
    }
    const stripped = clean.replace(/^\.?\/*/, '');
    const fileName = stripped.startsWith('plugin_icon/') ? stripped.substring('plugin_icon/'.length) : stripped;
    if (!fileName || fileName.includes('..')) {
      return '';
    }
    const officialUrl = `https://raw.githubusercontent.com/jxxghp/MoviePilot-Plugins/main/icons/${encodeURIComponent(fileName)}`;
    return this.resolveImageUrl(officialUrl);
  }

  private buildEndpointUrlSafe(segments: string[], query: Record<string, string> = {}, trailingSlash: boolean = false): string {
    const hasSpaceOrNonAscii = segments.some((s: string) => /[^\x21-\x7e]/.test(s));
    if (hasSpaceOrNonAscii) {
      const cleanBase = RustCoreBridge.normalizeServerAddress(this.baseUrl);
      const encodedPath = segments.map((s: string) => encodeURIComponent(s)).join('/');
      let url = `${cleanBase}/api/v1/${encodedPath}${trailingSlash ? '/' : ''}`;
      const keys = Object.keys(query);
      if (keys.length > 0) {
        const pairs: string[] = [];
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          pairs.push(`${encodeURIComponent(k)}=${encodeURIComponent(query[k])}`);
        }
        url += `?${pairs.join('&')}`;
      }
      return url;
    }
    return RustCoreBridge.buildV3EndpointUrl(this.baseUrl, segments, query, trailingSlash);
  }

  /** 全部已认证 API 请求统一同步附带客户端设备上下文头，不引入额外微任务且调用方显式同名头优先。 */
  private withAuthenticatedClientHeaders(
    extraHeaders?: Record<string, string>
  ): Record<string, string> | undefined {
    if (!this.token || this.token.length === 0) {
      return extraHeaders;
    }
    let clientHeaders: Record<string, string> | null = null;
    try {
      clientHeaders = HarmonyPlaybackProgressReporter.shared().getClientHeadersSync();
    } catch {
      return extraHeaders;
    }
    if (!clientHeaders) {
      return extraHeaders;
    }
    const merged: Record<string, string> = {};
    const clientKeys = Object.keys(clientHeaders);
    for (let i = 0; i < clientKeys.length; i++) {
      const k = clientKeys[i];
      merged[k] = clientHeaders[k];
    }
    if (extraHeaders) {
      const extraKeys = Object.keys(extraHeaders);
      for (let i = 0; i < extraKeys.length; i++) {
        const k = extraKeys[i];
        merged[k] = extraHeaders[k];
      }
    }
    return merged;
  }

  /** 使用当前实例的鉴权边界执行带查询参数的 GET 请求。 */
  async get(
    segments: string[],
    query: Record<string, string> = {},
    trailingSlash: boolean = false,
    extraHeaders?: Record<string, string>,
    readTimeoutMs?: number
  ): Promise<NativeHttpResponse> {
    if (this.musicRequestDisabled(segments, query)) { return { status: 403, body: '{"message":"音乐功能已关闭"}' }; }
    const url = this.buildEndpointUrlSafe(segments, query, trailingSlash);
    const headers = this.withAuthenticatedClientHeaders(extraHeaders);
    return this.transport.execute(url, 'GET', this.token, '', 'application/json', headers, readTimeoutMs);
  }

  /** 支持同名重复查询参数（如多个 `media_source` 或 `type`）的带鉴权 GET 请求。 */
  async getMultiQuery(
    segments: string[],
    queryPairs: string[][],
    trailingSlash: boolean = false,
    extraHeaders?: Record<string, string>,
    readTimeoutMs?: number
  ): Promise<NativeHttpResponse> {
    if (this.musicRequestDisabled(segments) || queryPairs.some((pair: string[]) => {
      const query: Record<string, string> = {};
      if (pair.length >= 2) { query[pair[0]] = pair[1]; }
      return this.musicRequestDisabled(segments, query);
    })) { return { status: 403, body: '{"message":"音乐功能已关闭"}' }; }
    const cleanBase = RustCoreBridge.normalizeServerAddress(this.baseUrl);
    const encodedPath = segments.map((s: string) => encodeURIComponent(s)).join('/');
    let url = `${cleanBase}/api/v1/${encodedPath}${trailingSlash ? '/' : ''}`;
    if (queryPairs.length > 0) {
      const encodedPairs: string[] = [];
      for (let i = 0; i < queryPairs.length; i++) {
        const kv = queryPairs[i];
        if (kv.length >= 2 && kv[0].length > 0) {
          encodedPairs.push(`${encodeURIComponent(kv[0])}=${encodeURIComponent(kv[1])}`);
        }
      }
      if (encodedPairs.length > 0) {
        url += `?${encodedPairs.join('&')}`;
      }
    }
    const headers = this.withAuthenticatedClientHeaders(extraHeaders);
    return this.transport.execute(url, 'GET', this.token, '', 'application/json', headers, readTimeoutMs);
  }

  /** 执行业务 JSON 请求前复核当前音乐策略。 */
  async postJson(
    segments: string[],
    payload: string,
    trailingSlash: boolean = false,
    extraHeaders?: Record<string, string>
  ): Promise<NativeHttpResponse> {
    if (this.musicRequestDisabled(segments) || this.musicPayloadDisabled(segments, payload)) { return { status: 403, body: '{"message":"音乐功能已关闭"}' }; }
    const url = this.buildEndpointUrlSafe(segments, {}, trailingSlash);
    const headers = this.withAuthenticatedClientHeaders(extraHeaders);
    return this.transport.execute(url, 'POST', this.token, payload, 'application/json', headers);
  }

  /** 将查询参数与 JSON 请求体分别编码，保留存储操作的原始文件定位信息。 */
  async postJsonQuery(segments: string[], query: Record<string, string>, payload: string, trailingSlash: boolean = false): Promise<NativeHttpResponse> {
    if (this.musicRequestDisabled(segments, query) || this.musicPayloadDisabled(segments, payload)) { return { status: 403, body: '{"message":"音乐功能已关闭"}' }; }
    const url = this.buildEndpointUrlSafe(segments, query, trailingSlash);
    const headers = this.withAuthenticatedClientHeaders();
    return this.transport.execute(url, 'POST', this.token, payload, 'application/json', headers);
  }

  /** 更新业务前复核策略；隐藏音乐配置仍可随系统配置原样保存。 */
  async putJson(segments: string[], payload: string, trailingSlash: boolean = false): Promise<NativeHttpResponse> {
    if (this.musicRequestDisabled(segments) || this.musicPayloadDisabled(segments, payload)) { return { status: 403, body: '{"message":"音乐功能已关闭"}' }; }
    const url = this.buildEndpointUrlSafe(segments, {}, trailingSlash);
    const headers = this.withAuthenticatedClientHeaders();
    return this.transport.execute(url, 'PUT', this.token, payload, 'application/json', headers);
  }

  async putJsonQuery(segments: string[], query: Record<string, string>, payload: string = '{}', trailingSlash: boolean = false): Promise<NativeHttpResponse> {
    const url = this.buildEndpointUrlSafe(segments, query, trailingSlash);
    const headers = this.withAuthenticatedClientHeaders();
    return this.transport.execute(url, 'PUT', this.token, payload, 'application/json', headers);
  }

  async deleteReq(segments: string[], query: Record<string, string> = {}, trailingSlash: boolean = false, body: string = ''): Promise<NativeHttpResponse> {
    const url = this.buildEndpointUrlSafe(segments, query, trailingSlash);
    const headers = this.withAuthenticatedClientHeaders();
    return this.transport.execute(url, 'DELETE', this.token, body, 'application/json', headers);
  }

  /** 新认证尝试同步撤销旧结果和落盘任务；密码、OTP 和两种通行密钥共用。 */
  private beginLoginAttempt(serverUrl: string): number {
    this.cancelLoginAttempt();
    this.advanceNativeSessionGeneration();
    const originChanged = this.baseUrl !== serverUrl;
    this.baseUrl = serverUrl;
    this.transport.setBaseUrl(serverUrl);
    this.transport.clearCookies();
    this.token = '';
    this.permissionState = newUnknownPermissionState();
    this.transport.setSessionToken('');
    this.userName = ''; this.userAvatar = ''; this.isSuperuser = false; this.userLevel = 1;
    if (originChanged) { this.resetImageConfigState(serverUrl); }
    return this.loginAttemptGeneration;
  }

  /** 页面离开、重试、换实例或注销时立即撤销尚未提交的认证。 */
  cancelLoginAttempt(): void {
    this.loginAttemptGeneration++;
    NativeHuksStore.shared().invalidateAuthWrites();
  }

  /** 核对认证结果的原始实例与尝试，不能使用可变表单关联旧结果。 */
  isLoginAttemptCurrent(result: MpLoginResult): boolean {
    return result.authAttempt === this.loginAttemptGeneration && result.serverUrl === this.baseUrl;
  }

  /** 失效尝试只返回取消，避免旧错误或 OTP 提示污染新的页面。 */
  private canceledLogin(username: string): MpLoginResult {
    return { success: false, requiresOtp: false, canceled: true, token: '', userName: username,
      isSuperuser: false, avatar: '', message: '' };
  }

  /** 将已验证的 `/user/current` 权限字段交给共享 Rust 内核，再由 Harmony 消费层严格解析。 */
  private permissionStateFromUser(user: Record<string, Object>, isSuperuser: boolean,
    responseValid: boolean): HarmonyPermissionState {
    if (!responseValid) {
      return { status: 'error', message: '当前用户权限读取失败，请登录后重试。' };
    }
    const rawPermissions = user['permissions'];
    if (rawPermissions !== undefined && rawPermissions !== null &&
      (typeof rawPermissions !== 'object' || Array.isArray(rawPermissions))) {
      return { status: 'error', message: '服务器返回的用户权限格式无效，请重试。' };
    }
    const permissionsJson = rawPermissions === undefined || rawPermissions === null
      ? '{}'
      : JSON.stringify(rawPermissions);
    let normalized = '';
    try {
      normalized = RustCoreBridge.evaluatePermissionsJson(permissionsJson, isSuperuser);
    } catch {
      normalized = '';
    }
    return parseHarmonyPermissions(normalized, isSuperuser, normalized.length > 0);
  }

  /** 临时身份补读仅构造结果，绝不提前修改共享仓库或全局策略。 */
  private async prepareLoginIdentity(result: MpLoginResult, serverUrl: string, attempt: number,
    isCurrentAttempt: () => boolean): Promise<MpLoginResult> {
    const valid = (): boolean => attempt === this.loginAttemptGeneration && isCurrentAttempt();
    if (!valid()) { return this.canceledLogin(result.userName); }
    try {
      const url = RustCoreBridge.buildV3EndpointUrl(serverUrl, ['user', 'current']);
      const response = await this.transport.execute(url, 'GET', result.token);
      if (!valid()) { return this.canceledLogin(result.userName); }
      const user = unwrapObject(parseJsonSafe(response.body));
      if (response.status === 200 && user) {
        result.userName = strVal(user, 'name', result.userName);
        result.isSuperuser = boolVal(user, 'is_superuser', result.isSuperuser);
        result.avatar = strVal(user, 'avatar', result.avatar);
        result.userLevel = numVal(user, 'level', result.userLevel ?? 1);
        result.permissionState = this.permissionStateFromUser(user, result.isSuperuser, true);
      } else {
        result.permissionState = {
          status: 'error', message: '当前用户权限读取失败，请登录后重试。'
        };
      }
    } catch {
      if (!valid()) { return this.canceledLogin(result.userName); }
      result.permissionState = { status: 'error', message: '当前用户权限读取失败，请登录后重试。' };
    }
    result.serverUrl = serverUrl;
    result.authAttempt = attempt;
    return result;
  }

  /** 先严格持久化认证，再同步激活；任何挂起点失效均不能导航到主界面。 */
  async commitLogin(result: MpLoginResult, keepLogin: boolean, allowSelfSigned: boolean,
    credentials: SavedCredentialPair | null, remember: boolean | null,
    isCurrentAttempt: () => boolean, onCommitted: () => void = () => {}): Promise<boolean> {
    const valid = (): boolean => result.success && this.isLoginAttemptCurrent(result) && isCurrentAttempt();
    if (!valid()) { return false; }
    const session: PersistedAuthSession = { serverUrl: result.serverUrl ?? '', token: result.token,
      userName: result.userName, isSuperuser: result.isSuperuser, userAvatar: result.avatar,
      keepLogin: keepLogin, allowSelfSigned: allowSelfSigned, userLevel: result.userLevel };
    return NativeHuksStore.shared().commitAuthSession(session, credentials, remember, valid, (): void => {
      this.configure(session.serverUrl, result.token, result.userName, result.isSuperuser, result.avatar,
        result.permissionState ?? newUnknownPermissionState());
      // 登录激活时尚未取得新实例策略，禁止在首帧或卡片后台提前请求下载任务。
      MoviePilotRepository.setAppStorageResourceSearchEnable(false);
      this.userLevel = result.userLevel ?? 1;
      result.sessionGeneration = this.nativePasskeySessionGeneration;
      if (this.permissionState.status === 'resolved') {
        this.freshLoginUserResolvedGen = this.nativePasskeySessionGeneration;
        this.freshLoginUserResolvedAt = Date.now();
      }
      // 根导航与最终激活共享同步提交点，离页事件只能发生在其前或其后。
      onCommitted();
    });
  }

  /** 冷启动或其他根级异步任务使用的非敏感认证生命周期代次。 */
  authLifecycleGeneration(): number { return this.loginAttemptGeneration; }

  /** 根页面仅接受已提交且仍属于原实例的活动身份。 */
  isCommittedLogin(result: MpLoginResult): boolean {
    return result.success && result.sessionGeneration === this.nativePasskeySessionGeneration
      && result.serverUrl === this.baseUrl && result.token === this.token && this.token.length > 0;
  }

  /** 登录并预热当前用户头像与服务端 Session Cookie。 */
  async login(serverUrl: string, username: string, password: string, otpCode: string = '', isCurrentAttempt: () => boolean = () => true): Promise<MpLoginResult> {
    const cleanUrl = RustCoreBridge.normalizeServerAddress(serverUrl);
    const attempt = this.beginLoginAttempt(cleanUrl);
    const valid = (): boolean => attempt === this.loginAttemptGeneration && isCurrentAttempt();
    await CloudflareAccessOAuthManager.shared().hydrateOrigin(cleanUrl);
    if (!valid()) { return this.canceledLogin(username); }
    await CloudflareAccessOAuthManager.shared().refreshIfNeeded(cleanUrl, this.transport.isAllowSelfSigned());
    if (!valid()) { return this.canceledLogin(username); }
    const url = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['login', 'access-token']);
    const form = `username=${encodeURIComponent(username.trim())}&password=${encodeURIComponent(password)}&otp_password=${encodeURIComponent(otpCode.trim())}`;
    const resp = await this.transport.execute(url, 'POST', '', form, 'application/x-www-form-urlencoded');
    if (!valid()) { return this.canceledLogin(username); }
    const cfChallenge = RustCoreBridge.detectCloudflareAccessChallenge(
      resp.status,
      resp.headers ?? {},
      resp.body,
      url
    );
    if (cfChallenge.isChallenge) {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '检测到 Cloudflare Access 网关拦截，请先点击下方「通过 Cloudflare Access 认证」'
      };
    }
    if (resp.status === 401) {
      const needOtp = resp.body.includes('mfa_methods') || resp.body.includes('otp');
      return {
        success: false, requiresOtp: needOtp, token: '', userName: username, isSuperuser: false, avatar: '',
        message: needOtp ? '请输入 6 位动态验证码 (OTP)' : '用户名、密码或验证码错误'
      };
    }
    if (resp.status < 200 || resp.status >= 300) {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: `登录失败（HTTP ${resp.status}）`
      };
    }
    const rec = asRec(parseJsonSafe(resp.body));
    const token = strVal(rec, 'access_token');
    const name = strVal(rec, 'user_name', username.trim());
    const su = boolVal(rec, 'super_user', false);
    const avatar = strVal(rec, 'avatar');
    const rawLevel = rec && rec['level'] !== undefined && rec['level'] !== null ? Number(rec['level']) : NaN;
    const jwtLevel = MoviePilotRepository.parseJwtLevel(token);
    const level = Number.isFinite(rawLevel) && rawLevel >= 0 ? Math.trunc(rawLevel) : (jwtLevel ?? 1);
    if (token.length === 0) {
      return {
        success: false, requiresOtp: false, token: '', userName: name, isSuperuser: su, avatar: '', userLevel: 1,
        message: '服务器未返回有效访问令牌'
      };
    }
    return this.prepareLoginIdentity({
      success: true, requiresOtp: false, token: token, userName: name,
      isSuperuser: su, avatar: avatar, userLevel: level, message: ''
    }, cleanUrl, attempt, isCurrentAttempt);
  }

  /** 探测当前实例是否已启用系统通行密钥（`GET /api/v1/auth/providers`）。 */
  async probePasskeyEnabled(serverUrl: string): Promise<boolean> {
    try {
      const cleanUrl = RustCoreBridge.normalizeServerAddress(serverUrl);
      await CloudflareAccessOAuthManager.shared().hydrateOrigin(cleanUrl);
      await CloudflareAccessOAuthManager.shared().refreshIfNeeded(cleanUrl, this.transport.isAllowSelfSigned());
      const url = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['auth', 'providers']);
      const resp = await this.transport.execute(url, 'GET', '');
      if (resp.status !== 200 || !resp.body) {
        return false;
      }
      return RustCoreBridge.parsePasskeyProviderEnabled(resp.body);
    } catch {
      return false;
    }
  }

  /** 探测当前实例固定 RP 的 HarmonyOS 原生能力，旧后端和无效响应只隐藏入口。 */
  async probeNativePasskeyEnabled(serverUrl: string): Promise<boolean> {
    try {
      const cleanUrl = RustCoreBridge.normalizeServerAddress(serverUrl);
      await CloudflareAccessOAuthManager.shared().hydrateOrigin(cleanUrl);
      await CloudflareAccessOAuthManager.shared().refreshIfNeeded(cleanUrl, this.transport.isAllowSelfSigned());
      const query: Record<string, string> = {};
      query['platform'] = 'harmony';
      query['instance_url'] = cleanUrl;
      const url = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['mfa', 'passkey', 'native', 'status'], query);
      const response = await this.transport.execute(url, 'GET', '');
      const root = asRec(parseJsonSafe(response.body));
      const data = asRec(root?.['data']);
      return response.status === 200 && boolVal(root, 'success') && boolVal(data, 'available') && boolVal(data, 'enabled');
    } catch {
      return false;
    }
  }

  /** 通过系统 FIDO2 断言完成固定 RP 登录，系统只接收公开选项，令牌始终送回发起实例。 */
  async loginWithNativePasskey(
    serverUrl: string,
    username: string,
    authenticate: (optionsJson: string) => Promise<string>,
    isCurrentAttempt: () => boolean
  ): Promise<MpLoginResult> {
    const cleanUrl = RustCoreBridge.normalizeServerAddress(serverUrl);
    const attempt = this.beginLoginAttempt(cleanUrl);
    const isActive = (): boolean => attempt === this.loginAttemptGeneration && isCurrentAttempt();
    const failure: MpLoginResult = {
      success: false, requiresOtp: false, token: '', userName: username,
      isSuperuser: false, avatar: '', message: '未能完成通行密钥验证，请重新尝试。'
    };
    const canceled: MpLoginResult = {
      success: false, requiresOtp: false, canceled: true, token: '', userName: username,
      isSuperuser: false, avatar: '', message: ''
    };
    await CloudflareAccessOAuthManager.shared().hydrateOrigin(cleanUrl);
    if (!isActive()) { return canceled; }
    await CloudflareAccessOAuthManager.shared().refreshIfNeeded(cleanUrl, this.transport.isAllowSelfSigned());
    if (!isActive()) { return canceled; }
    const startUrl = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['mfa', 'passkey', 'native', 'authenticate', 'start']);
    const startResponse = await this.transport.execute(startUrl, 'POST', '', JSON.stringify({
      username: username.trim(), platform: 'harmony', instance_url: cleanUrl
    }), 'application/json');
    if (!isActive()) { return canceled; }
    if (RustCoreBridge.detectCloudflareAccessChallenge(
      startResponse.status, startResponse.headers ?? {}, startResponse.body, startUrl
    ).isChallenge) {
      failure.message = '检测到 Cloudflare Access 网关拦截，请先完成 Cloudflare Access 认证。';
      return failure;
    }
    const root = asRec(parseJsonSafe(startResponse.body));
    const data = asRec(root?.['data']);
    const options = asRec(data?.['options']);
    const transactionToken = strVal(data, 'transaction_token');
    if (startResponse.status !== 200 || !boolVal(root, 'success') || !options || !transactionToken
      || strVal(options, 'rpId') !== 'movie-pilot.org') { return failure; }
    const nativeRequest = await NativePasskeyProtocol.parse(startResponse.body, cleanUrl);
    if (!isActive()) { return canceled; }
    let credentialJson = '';
    try {
      credentialJson = await authenticate(nativeRequest.optionsJson);
    } catch (error) {
      if ((error as Error).message === 'canceled' || !isActive()) { return canceled; }
      failure.message = NativePasskeyAuthenticator.errorMessage((error as Error).message);
      return failure;
    }
    if (!isActive()) { return canceled; }
    if (credentialJson.length > 65536) { return failure; }
    const credential = asRec(parseJsonSafe(credentialJson));
    if (!credential) { return failure; }
    const finishUrl = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['mfa', 'passkey', 'native', 'authenticate', 'finish']);
    const finishResponse = await this.transport.execute(finishUrl, 'POST', '', JSON.stringify({
      credential: credential, transaction_token: transactionToken
    }), 'application/json');
    if (!isActive()) { return canceled; }
    const tokenData = unwrapObject(parseJsonSafe(finishResponse.body));
    const token = strVal(tokenData, 'access_token');
    if (finishResponse.status !== 200 || !token) { return failure; }
    const meUrl = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['user', 'current']);
    const meResponse = await this.transport.execute(meUrl, 'GET', token);
    if (!isActive()) { return canceled; }
    const me = unwrapObject(parseJsonSafe(meResponse.body));
    if (meResponse.status !== 200 || !me || me['is_active'] !== true
      || numVal(me, 'id') <= 0 || strVal(me, 'name').trim().length === 0) { return failure; }
    const name = strVal(me, 'name');
    const superuser = boolVal(me, 'is_superuser');
    const avatar = strVal(me, 'avatar');
    return { success: true, requiresOtp: false, token: token, userName: name,
      isSuperuser: superuser, avatar: avatar,
      userLevel: numVal(me, 'level', MoviePilotRepository.parseJwtLevel(token) ?? 1), message: '',
      permissionState: this.permissionStateFromUser(me, superuser, true),
      serverUrl: cleanUrl, authAttempt: attempt };
  }

  /** 给管理弹窗绑定一次会话代次；该值不包含账号、令牌或认证资料。 */
  nativePasskeySession(): number {
    return this.token ? this.nativePasskeySessionGeneration : -1;
  }

  /** 查询当前实例和连接地址是否具备原生注册条件，并返回不可用原因。 */
  async nativePasskeyRegistrationStatus(expectedGeneration: number): Promise<NativePasskeyAvailability> {
    const generation = expectedGeneration;
    this.checkNativePasskeySession(generation);
    const query: Record<string, string> = {};
    query['platform'] = 'harmony';
    query['instance_url'] = this.baseUrl;
    const response = await this.get(['mfa', 'passkey', 'native', 'status'], query);
    if (generation !== this.nativePasskeySessionGeneration || !this.token) {
      return { available: false, reason: 'unknown' };
    }
    if (response.status === 404) {
      return { available: false, reason: 'backend_outdated' };
    }
    const root = asRec(parseJsonSafe(response.body));
    const data = asRec(root?.['data']);
    if (response.status === 200 && boolVal(root, 'success') && boolVal(data, 'available')) {
      return { available: true, reason: null };
    }
    const reason = strVal(data, 'reason');
    return { available: false, reason: reason ? reason : 'unknown' };
  }

  /** 管理员明确确认后启用当前地址，配置请求与响应均受原会话代次约束。 */
  async confirmNativePasskeyInstance(expectedGeneration: number): Promise<void> {
    this.checkNativePasskeySession(expectedGeneration);
    if (!this.isSuperuser) { throw new Error('forbidden'); }
    const response = await this.postJson(['mfa', 'passkey', 'native', 'instance'], JSON.stringify({
      platform: 'harmony', instance_url: this.baseUrl
    }));
    this.checkNativePasskeySession(expectedGeneration);
    this.checkedNativePasskeyResponse(response);
  }

  /** 注册允许以 available 为准，实例尚未添加第一把密钥时不能被登录 enabled 状态阻止。 */
  async nativePasskeyRegistrationAvailable(expectedGeneration: number): Promise<boolean> {
    return (await this.nativePasskeyRegistrationStatus(expectedGeneration)).available;
  }

  /** 读取当前账号的全部通行密钥，网页旧凭据继续保留明确的类别标记。 */
  async fetchPasskeys(expectedGeneration: number): Promise<NativePasskeyInfo[]> {
    const generation = expectedGeneration;
    this.checkNativePasskeySession(generation);
    const response = await this.get(['mfa', 'passkey', 'list']);
    this.checkNativePasskeySession(generation);
    const root = this.checkedNativePasskeyResponse(response);
    const rows = root['data'] as Object[];
    if (!Array.isArray(rows)) { throw new Error('invalid'); }
    return rows.map((value: Object): NativePasskeyInfo => {
      const item = asRec(value);
      return { id: numVal(item, 'id'), name: strVal(item, 'name', '通行密钥'), native: strVal(item, 'client') === 'native' };
    });
  }

  /** 用户明确发起注册；系统返回前后均检查原会话与弹窗生命周期，不能提交迟到结果。 */
  async registerNativePasskey(
    name: string,
    authenticate: (optionsJson: string) => Promise<string>,
    isCurrentAttempt: () => boolean,
    expectedGeneration: number
  ): Promise<void> {
    const generation = expectedGeneration;
    const origin = this.baseUrl;
    this.checkNativePasskeySession(generation);
    if (!isCurrentAttempt()) { throw new Error('canceled'); }
    const start = await this.postJson(['mfa', 'passkey', 'native', 'register', 'start'], JSON.stringify({
      platform: 'harmony', instance_url: origin, name: name.trim().slice(0, 100)
    }));
    this.checkNativePasskeySession(generation);
    if (!isCurrentAttempt() || start.status !== 200) { throw new Error('canceled'); }
    const request = await NativePasskeyProtocol.parse(start.body, origin, true);
    this.checkNativePasskeySession(generation);
    if (!isCurrentAttempt()) { throw new Error('canceled'); }
    const credentialJson = await authenticate(request.optionsJson);
    this.checkNativePasskeySession(generation);
    if (!isCurrentAttempt()) { throw new Error('canceled'); }
    if (credentialJson.length > 65536) { throw new Error('invalid'); }
    const credential = asRec(parseJsonSafe(credentialJson));
    if (!credential) { throw new Error('invalid'); }
    const finish = await this.postJson(['mfa', 'passkey', 'native', 'register', 'finish'], JSON.stringify({
      credential: credential, transaction_token: request.transactionToken
    }));
    this.checkNativePasskeySession(generation);
    this.checkedNativePasskeyResponse(finish);
  }

  /** 使用服务端既有密码确认机制删除当前用户的一条密钥记录。 */
  async deletePasskey(id: number, password: string, expectedGeneration: number): Promise<void> {
    const generation = expectedGeneration;
    this.checkNativePasskeySession(generation);
    const response = await this.postJson(['mfa', 'passkey', 'delete'], JSON.stringify({ passkey_id: id, password: password }));
    this.checkNativePasskeySession(generation);
    this.checkedNativePasskeyResponse(response);
  }

  /** 同实例重新登录也递增代次，不能把旧系统注册结果写入新的会话。 */
  private checkNativePasskeySession(generation: number): void {
    if (!this.token || generation !== this.nativePasskeySessionGeneration) { throw new Error('session_changed'); }
  }

  /** HTTP 与业务包装均须成功，不将 HTTP 200 的失败结果显示为操作完成。 */
  private checkedNativePasskeyResponse(response: NativeHttpResponse): Record<string, Object> {
    const root = asRec(parseJsonSafe(response.body));
    if (response.status !== 200 || !root || !boolVal(root, 'success')) { throw new Error('failed'); }
    return root;
  }

  /** 使用应用内认证页完成通行密钥登录；外部兼容模式须由用户明确选择。 */
  async loginWithPasskey(
    serverUrl: string,
    username: string,
    launchBrowser: (authorizeUrl: string) => void,
    externalBrowser: boolean = false,
    isCurrentAttempt: () => boolean = () => true
  ): Promise<MpLoginResult> {
    let cleanUrl = '';
    try {
      cleanUrl = RustCoreBridge.normalizeServerAddress(serverUrl);
    } catch {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '服务地址格式无效，请检查后重试。'
      };
    }
    if (!RustCoreBridge.isPasskeySecureOrigin(cleanUrl)) {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '当前连接或系统不支持通行密钥，请使用 HTTPS 地址和支持的系统。'
      };
    }
    const attempt = this.beginLoginAttempt(cleanUrl);
    const valid = (): boolean => attempt === this.loginAttemptGeneration && isCurrentAttempt();
    await CloudflareAccessOAuthManager.shared().hydrateOrigin(cleanUrl);
    if (!valid()) { return this.canceledLogin(username); }
    await CloudflareAccessOAuthManager.shared().refreshIfNeeded(cleanUrl, this.transport.isAllowSelfSigned());

    if (!valid()) { return this.canceledLogin(username); }
    const markerUrl = `${cleanUrl}/native-passkey.json`;
    const markerResp = await this.transport.execute(markerUrl, 'GET', '');
    if (!valid()) { return this.canceledLogin(username); }
    if (RustCoreBridge.detectCloudflareAccessChallenge(
      markerResp.status, markerResp.headers ?? {}, markerResp.body, markerUrl
    ).isChallenge) {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '检测到 Cloudflare Access 网关拦截，请先完成 Cloudflare Access 认证。'
      };
    }
    if (markerResp.status !== 200 || !RustCoreBridge.supportsPasskeyFrontendMarker(markerResp.body)) {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '请更新实例的前端资源后，再使用 App 通行密钥登录。'
      };
    }

    let stateHex = '';
    try {
      stateHex = PasskeyAuthManager.shared().generateStateHex32();
    } catch {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '未能完成通行密钥验证，请重新尝试。'
      };
    }

    const trimmedUser = (username ?? '').trim();
    const startPayload: Record<string, string> = {};
    if (trimmedUser.length > 0) {
      startPayload['username'] = trimmedUser;
    }
    const startUrl = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['mfa', 'passkey', 'authenticate', 'start']);
    const startResp = await this.transport.execute(
      startUrl,
      'POST',
      '',
      JSON.stringify(startPayload),
      'application/json'
    );
    if (!valid()) { return this.canceledLogin(username); }
    if (RustCoreBridge.detectCloudflareAccessChallenge(
      startResp.status, startResp.headers ?? {}, startResp.body, startUrl
    ).isChallenge) {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '检测到 Cloudflare Access 网关拦截，请先完成 Cloudflare Access 认证。'
      };
    }
    if (startResp.status < 200 || startResp.status >= 300) {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '未能完成通行密钥验证，请重新尝试。'
      };
    }

    let finishBodyJson = '';
    try {
      const prepared = RustCoreBridge.preparePasskeyRequest(startResp.body, cleanUrl, stateHex);
      const callbackUrl = await PasskeyAuthManager.shared().waitForCallback(
        prepared.authorizationUrl,
        prepared.timeoutSecs,
        launchBrowser,
        externalBrowser
      );
      if (!valid()) { return this.canceledLogin(username); }
      const verified = RustCoreBridge.verifyPasskeyCallback(
        callbackUrl,
        cleanUrl,
        prepared.state,
        prepared.challenge,
        prepared.transactionToken
      );
      if (!verified.ok || !verified.finishBodyJson) {
        if (verified.errorCode === 'canceled') {
          return {
            success: false, requiresOtp: false, canceled: true, token: '', userName: username,
            isSuperuser: false, avatar: '', message: ''
          };
        }
        return {
          success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
          message: verified.errorMessageZh || '未能完成通行密钥验证，请重新尝试。'
        };
      }
      finishBodyJson = verified.finishBodyJson;
    } catch (e) {
      if (!valid()) { return this.canceledLogin(username); }
      const code = ((e as Error).message ?? '').trim();
      if (code === 'canceled') {
        return {
          success: false, requiresOtp: false, canceled: true, token: '', userName: username,
          isSuperuser: false, avatar: '', message: ''
        };
      }
      const msg = code === 'expired'
        ? '通行密钥验证已过期，请重新尝试。'
        : (code === 'unsupported'
          ? '当前连接或系统不支持通行密钥，请使用 HTTPS 地址和支持的系统。'
          : (code === 'invalid'
            ? '通行密钥验证结果无效，请重新尝试。'
            : '未能完成通行密钥验证，请重新尝试。'));
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: msg
      };
    }

    if (!valid()) { return this.canceledLogin(username); }
    const finishUrl = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['mfa', 'passkey', 'authenticate', 'finish']);
    const finishResp = await this.transport.execute(
      finishUrl,
      'POST',
      '',
      finishBodyJson,
      'application/json'
    );
    if (!valid()) { return this.canceledLogin(username); }
    if (finishResp.status < 200 || finishResp.status >= 300) {
      return {
        success: false, requiresOtp: false, token: '', userName: username, isSuperuser: false, avatar: '',
        message: '未能完成通行密钥验证，请重新尝试。'
      };
    }
    const parsedFinish = parseJsonSafe(finishResp.body);
    const rec = unwrapObject(parsedFinish) ?? asRec(parsedFinish);
    const token = strVal(rec, 'access_token');
    const name = strVal(rec, 'user_name', trimmedUser);
    const su = boolVal(rec, 'super_user', false);
    const avatar = strVal(rec, 'avatar');
    const rawLevel = rec && rec['level'] !== undefined && rec['level'] !== null ? Number(rec['level']) : NaN;
    const jwtLevel = MoviePilotRepository.parseJwtLevel(token);
    const level = Number.isFinite(rawLevel) && rawLevel >= 0 ? Math.trunc(rawLevel) : (jwtLevel ?? 1);
    if (token.length === 0) {
      return {
        success: false, requiresOtp: false, token: '', userName: name, isSuperuser: su, avatar: '', userLevel: 1,
        message: '未能完成通行密钥验证，请重新尝试。'
      };
    }
    return this.prepareLoginIdentity({ success: true, requiresOtp: false, token: token,
      userName: name, isSuperuser: su, avatar: avatar, userLevel: level, message: ''
    }, cleanUrl, attempt, isCurrentAttempt);
  }

  /** 并发补读用户、数据源、全局图片配置与助手策略，只对发起时的同一会话生效；已刚完成交互登录可跳过重复 `/user/current`。 */
  async hydrateSession(skipUserFetch: boolean = false): Promise<void> {
    if (this.appliedGlobalPolicy === null) { MoviePilotRepository.setAppStorageResourceSearchEnable(false); }
    const generation = this.nativePasskeySessionGeneration;
    const origin = this.baseUrl;
    const token = this.token;
    const valid = (): boolean => generation === this.nativePasskeySessionGeneration && origin === this.baseUrl && token === this.token;
    const recentlyResolved = this.permissionState.status === 'resolved' &&
      this.freshLoginUserResolvedGen === generation &&
      (Date.now() - this.freshLoginUserResolvedAt) < 15_000;
    if (recentlyResolved) {
      this.freshLoginUserResolvedGen = -1;
    }
    const needUserFetch = !(skipUserFetch || recentlyResolved) || this.permissionState.status !== 'resolved';
    if (needUserFetch) {
      this.permissionState = newLoadingPermissionState();
    }

    const userTask: Promise<void> = needUserFetch
      ? this.get(['user', 'current']).then((uResp: NativeHttpResponse): void => {
        if (!valid()) { return; }
        if (uResp.status === 200) {
          const u = unwrapObject(parseJsonSafe(uResp.body));
          if (u) {
            const av = strVal(u, 'avatar');
            if (av.length > 0) { this.userAvatar = av; }
            const nm = strVal(u, 'name');
            if (nm.length > 0) { this.userName = nm; }
            this.isSuperuser = boolVal(u, 'is_superuser', this.isSuperuser);
            if (u['level'] !== undefined && u['level'] !== null) {
              const lv = Number(u['level']);
              if (Number.isFinite(lv) && lv >= 0) {
                this.userLevel = Math.trunc(lv);
              }
            } else {
              const jwtLevel = MoviePilotRepository.parseJwtLevel(this.token);
              if (jwtLevel !== null) {
                this.userLevel = jwtLevel;
              }
            }
            this.permissionState = this.permissionStateFromUser(u, this.isSuperuser, true);
          } else {
            this.permissionState = { status: 'error', message: '服务器未返回可验证的用户权限，请重试。' };
          }
        } else {
          this.permissionState = { status: 'error', message: '当前用户权限读取失败，请重试。' };
        }
      }).catch((): void => {
        if (valid()) {
          this.permissionState = { status: 'error', message: '当前用户权限读取失败，请重试。' };
        }
      })
      : Promise.resolve();

    const mediaSourceTask: Promise<void> = this.get(['media', 'source']).then((resp: NativeHttpResponse): void => {
      if (valid() && resp.status === 200) {
        const parsed = this.parseMediaSearchSourcesBody(resp.body);
        this.cachedMediaSearchSources = parsed;
        this.cachedMediaSearchSourcesAt = Date.now();
        this.cachedMediaSearchSourcesGen = generation;
      }
    }).catch((): void => {});

    try {
      await Promise.all([
        userTask,
        mediaSourceTask,
        this.refreshGlobalImageSettings().catch((): void => {}),
        this.fetchGlobalAgentPolicy(30_000).then((): void => {}).catch((): void => {})
      ]);
      if (valid() && origin.length > 0) {
        this.imageContextReadyOrigin = origin;
      }
    } catch {
      // ignore
    }
  }

  /** 统一解析卡片展示字段；缺失的用户状态保持 undefined，不从播放百分比推算。 */
  private parseMediaItem(raw: Object, fallbackSource: string = 'themoviedb'): MpMediaItem | null {
    const r = asRec(raw);
    if (!r) { return null; }
    const isPerson = fallbackSource === 'person' || strVal(r, 'media_type').toLowerCase() === 'person' || strVal(r, 'known_for_department').length > 0;
    const isMediaServerSrc = !isPerson && (
      fallbackSource === 'mediaserver' ||
      fallbackSource === 'library' ||
      strVal(r, 'item_type').length > 0 ||
      (strVal(r, 'server').length > 0 && strVal(r, 'item_id').length > 0)
    );
    const serverItemId = strVal(r, 'item_id') || (isMediaServerSrc ? strVal(r, 'id') : '');
    const rawId = isMediaServerSrc
      ? (serverItemId || strVal(r, 'id'))
      : (strVal(r, 'id') || strVal(r, 'item_id'));

    const rawMediaSource = strVal(r, 'media_source');
    const rawMediaIdVal = stripKnownMediaPrefix(strVal(r, 'media_id'));
    const normSource = normalizeMediaSourceCode(rawMediaSource);

    let tmdbId = stripKnownMediaPrefix(strVal(r, 'tmdb_id')) || (isPerson ? rawId : '');
    if (!tmdbId && normSource === 'themoviedb' && rawMediaIdVal.length > 0) {
      tmdbId = rawMediaIdVal;
    }
    let doubanId = stripKnownMediaPrefix(strVal(r, 'douban_id'));
    if (!doubanId && normSource === 'douban' && rawMediaIdVal.length > 0) {
      doubanId = rawMediaIdVal;
    }
    const bangumiId = stripKnownMediaPrefix(strVal(r, 'bangumi_id')) || (normSource === 'bangumi' ? rawMediaIdVal : '');
    const imdbId = stripKnownMediaPrefix(strVal(r, 'imdb_id')) || (normSource === 'imdb' ? rawMediaIdVal : '');
    const tvdbId = stripKnownMediaPrefix(strVal(r, 'tvdb_id')) || (normSource === 'tvdb' ? rawMediaIdVal : '');

    let mediaId = '';
    if (strVal(r, 'mediaid_prefix').length > 0 && rawMediaIdVal.length > 0) {
      mediaId = `${strVal(r, 'mediaid_prefix')}:${rawMediaIdVal}`;
    } else if (normSource.length > 0 && rawMediaIdVal.length > 0) {
      mediaId = `${mediaPrefixForSource(normSource)}:${rawMediaIdVal}`;
    } else if (tmdbId && !isPerson) {
      mediaId = `tmdb:${tmdbId}`;
    } else if (doubanId) {
      mediaId = `douban:${doubanId}`;
    } else if (bangumiId) {
      mediaId = `bangumi:${bangumiId}`;
    } else if (!isMediaServerSrc) {
      mediaId = rawId;
    }

    const posterRaw = strVal(r, 'poster_path') || strVal(r, 'profile_path') || strVal(r, 'avatar') ||
      strVal(r, 'cover_url') || strVal(r, 'image_url') || strVal(r, 'poster') || strVal(r, 'image') ||
      strVal(r, 'thumb') || strVal(r, 'backdrop_path');
    const backdropRaw = strVal(r, 'backdrop_path') || strVal(r, 'backdrop') || strVal(r, 'thumb') ||
      strVal(r, 'cover_url') || strVal(r, 'image_url') || strVal(r, 'image') || posterRaw;
    const useCookies = boolVal(r, 'use_cookies', false);
    const rawPercent = numVal(r, 'percent', numVal(r, 'played_percentage', 0));
    const collectionId = stripKnownMediaPrefix(strVal(r, 'collection_id')) ||
      (fallbackSource === 'collection' ? (tmdbId || rawId) : '');
    const musicType = strVal(r, 'music_type').toLowerCase();
    const albumId = strVal(r, 'album_id');
    let artistName = strVal(r, 'artist') || strVal(r, 'artist_name');
    if (!artistName) {
      const artistsRaw = asArr(r['artists']);
      const artistNames: string[] = [];
      for (let a = 0; a < artistsRaw.length; a++) {
        const aItem = artistsRaw[a];
        const aRec = asRec(aItem);
        const an = aRec ? strVal(aRec, 'name') : String(aItem ?? '').trim();
        if (an.length > 0 && !artistNames.includes(an)) {
          artistNames.push(an);
        }
      }
      if (artistNames.length > 0) {
        artistName = artistNames.join(' / ');
      }
    }

    let subText = strVal(r, 'subtitle');
    if (isPerson && !subText) {
      subText = strVal(r, 'known_for_department') || '演职员';
    } else if (!subText && artistName.length > 0) {
      subText = artistName;
    } else if (!subText) {
      const genresArr = asArr(r['genres']).length > 0 ? asArr(r['genres']) : asArr(r['genre_names']);
      const genreNames: string[] = [];
      for (let g = 0; g < Math.min(genresArr.length, 3); g++) {
        const gItem = genresArr[g];
        const gRec = asRec(gItem);
        const gn = gRec ? strVal(gRec, 'name') : String(gItem ?? '').trim();
        if (gn.length > 0) { genreNames.push(gn); }
      }
      const relDate = strVal(r, 'release_date') || strVal(r, 'first_air_date') || strVal(r, 'premiere_date');
      const metaParts: string[] = [];
      if (genreNames.length > 0) { metaParts.push(genreNames.join(' / ')); }
      if (relDate.length > 0) { metaParts.push(relDate); }
      subText = metaParts.join(' · ');
    }

    const rawLogo = strVal(r, 'logo_path') || strVal(r, 'clear_logo') || strVal(r, 'logo');
    const rawTypeCandidate = strVal(r, 'type') || strVal(r, 'media_type') || strVal(r, 'item_type');
    let inferredType = '电影';
    if (isPerson) {
      inferredType = '人物';
    } else if (fallbackSource === 'collection') {
      inferredType = '合集';
    } else if (rawTypeCandidate.length > 0) {
      inferredType = normalizeMediaTypeForV3(rawTypeCandidate, false);
    } else if (fallbackSource === 'music') {
      inferredType = '音乐';
    } else if (fallbackSource.includes('tv')) {
      inferredType = '电视剧';
    }

    const resolvedSource = isMediaServerSrc
      ? 'mediaserver'
      : (normSource || strVal(r, 'source', fallbackSource));

    return {
      id: rawId || mediaId || strVal(r, 'title') || strVal(r, 'name'),
      mediaId: mediaId,
      tmdbId: tmdbId,
      doubanId: doubanId,
      title: strVal(r, 'title') || strVal(r, 'name') || '未命名影片',
      enTitle: strVal(r, 'en_title') || strVal(r, 'original_title'),
      year: strVal(r, 'year'),
      type: inferredType,
      overview: strVal(r, 'overview'),
      vote: numVal(r, 'vote_average', numVal(r, 'rating', numVal(r, 'vote', 0))),
      posterUrl: this.resolveImageUrl(posterRaw, useCookies),
      backdropUrl: this.resolveImageUrl(backdropRaw, useCookies),
      logoUrl: this.resolveImageUrl(rawLogo, useCookies),
      source: resolvedSource,
      inLibrary: boolVal(r, 'in_library', false) || isMediaServerSrc,
      serverItemType: strVal(r, 'item_type') || strVal(r, 'type'),
      played: typeof r['played'] === 'boolean' ? r['played'] as boolean : undefined,
      unplayedCount: typeof r['unplayed_count'] === 'number' &&
        Number.isInteger(r['unplayed_count'] as number) && (r['unplayed_count'] as number) >= 0 ?
        r['unplayed_count'] as number : undefined,
      favorite: typeof r['favorite'] === 'boolean' ? r['favorite'] as boolean : undefined,
      subtitle: subText,
      percent: Math.round(rawPercent),
      serverName: strVal(r, 'server'),
      playUrl: strVal(r, 'link') || strVal(r, 'play_url'),
      serverItemId: serverItemId,
      imdbId: imdbId,
      tvdbId: tvdbId,
      collectionId: collectionId.length > 0 ? collectionId : undefined,
      musicType: musicType.length > 0 ? musicType : undefined,
      albumId: albumId.length > 0 ? albumId : undefined,
      artistName: artistName.length > 0 ? artistName : undefined
    };
  }

  /**
   * 解析标准 V3 `(mediaSource, rawMediaId)` 二元组（自动剥离 `tmdb:`/`douban:` 等前缀）。
   */
  resolveCanonicalMediaIdentity(item: MpMediaItem): MpResolvedMediaIdentity {
    const cleanMediaId = (item.mediaId ?? '').trim();
    const colonIdx = cleanMediaId.indexOf(':');
    if (colonIdx > 0) {
      const prefix = cleanMediaId.substring(0, colonIdx);
      const src = normalizeMediaSourceCode(prefix);
      const rawId = stripKnownMediaPrefix(cleanMediaId.substring(colonIdx + 1));
      if (src.length > 0 && rawId.length > 0) {
        return { mediaSource: src, rawMediaId: rawId };
      }
    }
    const cleanTmdb = stripKnownMediaPrefix(item.tmdbId);
    if (cleanTmdb.length > 0) {
      return { mediaSource: 'themoviedb', rawMediaId: cleanTmdb };
    }
    const cleanDouban = stripKnownMediaPrefix(item.doubanId);
    if (cleanDouban.length > 0) {
      return { mediaSource: 'douban', rawMediaId: cleanDouban };
    }
    const cleanImdb = stripKnownMediaPrefix(item.imdbId ?? '');
    if (cleanImdb.length > 0) {
      return { mediaSource: 'imdb', rawMediaId: cleanImdb };
    }
    if (item.source !== 'mediaserver' && item.source !== 'library') {
      const fallbackSrc = normalizeMediaSourceCode(item.source) || 'themoviedb';
      const fallbackId = stripKnownMediaPrefix(cleanMediaId || item.id);
      if (fallbackId.length > 0) {
        return { mediaSource: fallbackSrc, rawMediaId: fallbackId };
      }
    }
    return { mediaSource: '', rawMediaId: '' };
  }

  async fetchRecommend(path: string, page: number = 1): Promise<MpMediaItem[]> {
    const q: Record<string, string> = {};
    q['page'] = String(page);
    const resp = await this.get(['recommend', path], q);
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpMediaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it = this.parseMediaItem(arr[i], path.includes('douban') ? 'douban' : (path.includes('bangumi') ? 'bangumi' : 'themoviedb'));
      if (it) { out.push(it); }
    }
    return out;
  }

  private cachedMediaServers: Map<string, string> = new Map<string, string>();
  private cachedSubscriptions: MpSubscribeItem[] | null = null;
  private cachedSubscriptionsAt: number = 0;
  private cachedSubscriptionsGen: number = -1;
  private subscriptionsInflight: Promise<MpSubscribeItem[]> | null = null;
  private subscriptionsInflightGen: number = -1;

  /** 清空内存中的订阅列表缓存与在途去重占位。 */
  invalidateSubscriptionsCache(): void {
    this.cachedSubscriptions = null;
    this.cachedSubscriptionsAt = 0;
    this.cachedSubscriptionsGen = -1;
    this.subscriptionsInflight = null;
    this.subscriptionsInflightGen = -1;
  }

  /** 清空有序媒体服务器列表缓存与在途去重占位。 */
  invalidateMediaServersCache(): void {
    this.cachedOrderedMediaServers = null;
    this.cachedOrderedMediaServersAt = 0;
    this.cachedOrderedMediaServersGen = -1;
    this.orderedMediaServersInflight = null;
    this.orderedMediaServersInflightGen = -1;
  }

  /** 返回用于继续观看和最近入库查询的已启用服务器名称。 */
  async fetchMediaServerClients(): Promise<string[]> {
    return Array.from((await this.mediaServerClientTypes()).keys());
  }

  /** 读取当前会话已缓存的媒体服务器类型（本地媒体库固定返回 `local`）。 */
  cachedMediaServerType(serverName: string): string {
    if (serverName === 'MoviePilot Local') { return 'local'; }
    return this.cachedMediaServers.get(serverName) ?? serverName;
  }

  /** 从所有已登录账号可用的接口读取服务器类型，并按当前会话缓存。 */
  private async mediaServerClientTypes(): Promise<Map<string, string>> {
    const cached = this.cachedMediaServers;
    // 授权和目录可从其他设备变更，刷新发现页时必须重新确认可见服务器。
    const owner = this.settingsSessionGeneration();
    const resp = await this.get(['mediaserver', 'clients']);
    const out = new Map<string, string>();
    if (owner !== this.settingsSessionGeneration()) { return out; }
    if (resp.status === 200) {
      const arr = unwrapArray(parseJsonSafe(resp.body));
      for (let i = 0; i < arr.length; i++) {
        const r = asRec(arr[i]);
        const name = strVal(r, 'name');
        if (name.length > 0) { out.set(name, strVal(r, 'type') || name); }
      }
    }
    if (resp.status !== 200 && this.isSuperuser) {
      const cfg = await this.fetchMediaServers();
      if (owner !== this.settingsSessionGeneration()) { return out; }
      for (let i = 0; i < cfg.length; i++) {
        if (cfg[i].enabled && cfg[i].name.length > 0) {
          out.set(cfg[i].name, cfg[i].type || cfg[i].name);
        }
      }
    }
    if (this.cachedMediaServers === cached) { this.cachedMediaServers = out; }
    return out;
  }

  /** 并发查询媒体服务器列表与个人绑定关系，带 30 秒短 TTL 与在途请求合并，避免首屏重复请求。 */
  async orderedMediaServers(forceRefresh: boolean = false): Promise<string[]> {
    const owner = this.settingsSessionGeneration();
    if (
      !forceRefresh &&
      this.cachedOrderedMediaServers !== null &&
      this.cachedOrderedMediaServersGen === owner &&
      (Date.now() - this.cachedOrderedMediaServersAt) < 30_000
    ) {
      return [...this.cachedOrderedMediaServers];
    }
    if (!forceRefresh && this.orderedMediaServersInflight !== null && this.orderedMediaServersInflightGen === owner) {
      const shared = await this.orderedMediaServersInflight;
      return [...shared];
    }
    const task = (async (): Promise<string[]> => {
      const pair = await Promise.all([
        this.fetchMediaServerClients(),
        this.fetchMediaServerAccountBindings().catch((): MpMediaServerAccountBinding[] => [])
      ]);
      const rawServers = pair[0];
      const bindings = pair[1];
      if (rawServers.length === 0 || owner !== this.settingsSessionGeneration()) { return []; }
      const bound = new Set<string>();
      for (let i = 0; i < bindings.length; i++) {
        if (bindings[i].bound) { bound.add(bindings[i].server); }
      }
      const ordered = rawServers.filter((name: string) => bound.has(name))
        .concat(rawServers.filter((name: string) => !bound.has(name)));
      if (owner === this.settingsSessionGeneration()) {
        this.cachedOrderedMediaServers = ordered;
        this.cachedOrderedMediaServersAt = Date.now();
        this.cachedOrderedMediaServersGen = owner;
      }
      return ordered;
    })();
    this.orderedMediaServersInflight = task;
    this.orderedMediaServersInflightGen = owner;
    try {
      return [...(await task)];
    } finally {
      if (this.orderedMediaServersInflight === task) {
        this.orderedMediaServersInflight = null;
        this.orderedMediaServersInflightGen = -1;
      }
    }
  }

  /** 继续观看按排序后的服务器并发拉取并保持绑定服务器优先顺序，保留媒体条目归属和图片鉴权。 */
  async fetchContinueWatching(ordered?: string[]): Promise<MpMediaItem[]> {
    const servers = ordered ?? await this.orderedMediaServers();
    if (servers.length === 0) { return []; }
    const perServer = await Promise.all(servers.map(async (serverName: string): Promise<MpMediaItem[]> => {
      const q: Record<string, string> = {};
      q['server'] = serverName;
      const resp = await this.get(['mediaserver', 'playing'], q);
      if (resp.status !== 200) { return []; }
      const arr = unwrapArray(parseJsonSafe(resp.body));
      const items: MpMediaItem[] = [];
      for (let i = 0; i < arr.length; i++) {
        const rec = asRec(arr[i]);
        const itemServerType = (rec ? strVal(rec, 'server_type') : '') || (this.cachedMediaServers.get(serverName) ?? '');
        if (rec && MoviePilotRepository.isMusicContinueWatchingItem(
          strVal(rec, 'type') || strVal(rec, 'media_type'),
          strVal(rec, 'item_type'),
          itemServerType,
        )) {
          continue;
        }
        const it = this.parseMediaItem(arr[i], 'mediaserver');
        if (it && !MoviePilotRepository.isMusicContinueWatchingItem(it.type, it.serverItemType ?? '', itemServerType)) {
          it.inLibrary = true;
          if (!it.serverName) { it.serverName = serverName; }
          if (!it.serverItemId && it.id.length > 0) { it.serverItemId = it.id; }
          items.push(it);
        }
      }
      return items;
    }));
    const out: MpMediaItem[] = [];
    for (let s = 0; s < perServer.length; s++) {
      for (let i = 0; i < perServer[s].length; i++) {
        out.push(perServer[s][i]);
      }
    }
    return out;
  }

  /** 并发拉取各媒体服务器最新入库条目，保持已绑定服务器优先顺序并保留 `serverItemId` 与 `serverName`。 */
  async fetchMediaServerLatest(ordered?: string[]): Promise<MpMediaItem[]> {
    const servers = ordered ?? await this.orderedMediaServers();
    if (servers.length === 0) { return []; }
    const perServer = await Promise.all(servers.map(async (serverName: string): Promise<MpMediaItem[]> => {
      const q: Record<string, string> = {};
      q['server'] = serverName;
      const resp = await this.get(['mediaserver', 'latest'], q);
      if (resp.status !== 200) { return []; }
      const arr = unwrapArray(parseJsonSafe(resp.body));
      const items: MpMediaItem[] = [];
      for (let i = 0; i < arr.length; i++) {
        const it = this.parseMediaItem(arr[i], 'mediaserver');
        if (it) {
          it.inLibrary = true;
          if (!it.serverName) { it.serverName = serverName; }
          if (!it.serverItemId && it.id.length > 0) { it.serverItemId = it.id; }
          items.push(it);
        }
      }
      return items;
    }));
    const out: MpMediaItem[] = [];
    for (let s = 0; s < perServer.length; s++) {
      for (let i = 0; i < perServer[s].length; i++) {
        out.push(perServer[s][i]);
      }
    }
    return out;
  }

  /** 与继续观看和媒体库共用本轮读取的服务器顺序。 */
  async fetchRecentlyAdded(ordered?: string[]): Promise<MpMediaItem[]> {
    return this.fetchMediaServerLatest(ordered);
  }

  /**
   * 拉取当前用户收藏的媒体库条目列表（`GET /api/v1/mediaserver/favorites`），含剧集未看集数。
   */
  async fetchMediaServerFavorites(count: number = 20, page: number = 1): Promise<MpMediaItem[]> {
    const q: Record<string, string> = {};
    q['count'] = String(count);
    q['page'] = String(page);
    const resp = await this.get(['mediaserver', 'favorites'], q);
    const data = parseJsonSafe(resp.body);
    if (resp.status !== 200 || !hasArrayPayload(data)) { throw new Error('收藏列表读取失败'); }
    const arr = unwrapArray(data);
    const out: MpMediaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it = this.parseMediaItem(arr[i], 'mediaserver');
      if (it) {
        it.inLibrary = true;
        it.favorite = true;
        if (!it.serverItemId && it.id.length > 0) { it.serverItemId = it.id; }
        out.push(it);
      }
    }
    return out;
  }

  /**
   * 设置当前用户对指定媒体服务器条目的收藏状态（`POST /api/v1/mediaserver/favorite`）。
   */
  async setMediaServerFavorite(
    server: string,
    itemId: string,
    favorite: boolean,
    meta?: MpMediaServerDetail
  ): Promise<MpMediaServerPlayedResult> {
    const origin = this.baseUrl;
    const token = this.token;
    try {
      const payload: Record<string, Object> = {
        'server': server,
        'item_id': itemId,
        'favorite': favorite
      };
      if (meta) {
        if (meta.title.length > 0) { payload['title'] = meta.title; }
        if (meta.serverType.length > 0) { payload['server_type'] = meta.serverType; }
        if (meta.itemType.length > 0) { payload['item_type'] = meta.itemType; }
        if (meta.mediaType.length > 0) { payload['media_type'] = meta.mediaType; }
        if (meta.year.length > 0) { payload['year'] = meta.year; }
        if (meta.playUrl.length > 0) { payload['link'] = meta.playUrl; }
      }
      const resp = await this.postJson(['mediaserver', 'favorite'], JSON.stringify(payload));
      if (origin !== this.baseUrl || token !== this.token) {
        return { success: false, message: '请求所属会话已切换' };
      }
      const receipt = asRec(parseJsonSafe(resp.body));
      if (resp.status < 200 || resp.status >= 300 || !receipt || receipt['success'] !== true || receipt['data'] !== favorite) {
        return { success: false, message: this.extractErrorDetail(resp.body, '收藏操作失败') };
      }
      return { success: true, message: favorite ? '已收藏' : '已取消收藏' };
    } catch {
      return { success: false, message: '收藏操作失败，请检查网络后重试' };
    }
  }

  /**
   * 基于媒体卡片模型快捷设置当前用户收藏状态（`POST /api/v1/mediaserver/favorite`）。
   */
  async setMediaServerFavoriteForItem(
    item: MpMediaItem,
    server: string,
    favorite: boolean
  ): Promise<MpMediaServerPlayedResult> {
    const itemId = (item.serverItemId && item.serverItemId.length > 0) ? item.serverItemId : item.id;
    const origin = this.baseUrl;
    const token = this.token;
    try {
      const payload: Record<string, Object> = {
        'server': server,
        'item_id': itemId,
        'favorite': favorite
      };
      if (item.title.length > 0) { payload['title'] = item.title; }
      if (item.serverItemType && item.serverItemType.length > 0) { payload['item_type'] = item.serverItemType; }
      if (item.type.length > 0) { payload['media_type'] = item.type; }
      if (item.year.length > 0) { payload['year'] = item.year; }
      if (item.playUrl.length > 0) { payload['link'] = item.playUrl; }
      const resp = await this.postJson(['mediaserver', 'favorite'], JSON.stringify(payload));
      if (origin !== this.baseUrl || token !== this.token) {
        return { success: false, message: '请求所属会话已切换' };
      }
      const receipt = asRec(parseJsonSafe(resp.body));
      if (resp.status < 200 || resp.status >= 300 || !receipt || receipt['success'] !== true || receipt['data'] !== favorite) {
        return { success: false, message: this.extractErrorDetail(resp.body, '收藏操作失败') };
      }
      return { success: true, message: favorite ? '已收藏' : '已取消收藏' };
    } catch {
      return { success: false, message: '收藏操作失败，请检查网络后重试' };
    }
  }

  /**
   * 同步删除媒体服务器中的指定条目（`POST /api/v1/mediaserver/delete`），仅在服务端明确确认时返回成功。
   */
  async deleteMediaServerItem(server: string, itemId: string): Promise<MpMediaServerPlayedResult> {
    const origin = this.baseUrl;
    const token = this.token;
    try {
      const payload: Record<string, Object> = { 'server': server, 'item_id': itemId };
      const resp = await this.postJson(['mediaserver', 'delete'], JSON.stringify(payload));
      if (origin !== this.baseUrl || token !== this.token) {
        return { success: false, message: '请求所属会话已切换' };
      }
      const receipt = asRec(parseJsonSafe(resp.body));
      if (resp.status < 200 || resp.status >= 300 || !receipt || receipt['success'] !== true || receipt['data'] !== true) {
        return { success: false, message: this.extractErrorDetail(resp.body, '删除失败') };
      }
      return { success: true, message: '已从媒体服务器删除' };
    } catch {
      return { success: false, message: '删除失败，请检查网络与媒体服务器权限' };
    }
  }

  async fetchExplore(
    sourceKey: string,
    sortBy: string = 'popularity.desc',
    page: number = 1,
    filters?: MpExploreFilterOptions
  ): Promise<MpMediaItem[]> {
    const q: Record<string, string> = {};
    q['page'] = String(page);
    let segments: string[] = ['discover', 'tmdb_movies'];
    if (sourceKey === 'tmdb_movies') {
      segments = ['discover', 'tmdb_movies'];
      const movieSort = sortBy || 'popularity.desc';
      q['sort_by'] = movieSort;
      if (movieSort === 'vote_average.desc') {
        q['vote_count'] = '50';
      }
      if (filters && filters.genreId && filters.genreId.length > 0) {
        q['with_genres'] = filters.genreId;
      }
      if (filters && filters.language && filters.language.length > 0) {
        q['with_original_language'] = filters.language;
      }
    } else if (sourceKey === 'tmdb_tvs') {
      segments = ['discover', 'tmdb_tvs'];
      const tvSort = sortBy === 'release_date.desc' ? 'first_air_date.desc' : (sortBy || 'popularity.desc');
      q['sort_by'] = tvSort;
      if (tvSort === 'vote_average.desc') {
        q['vote_count'] = '50';
      }
      if (filters && filters.genreId && filters.genreId.length > 0) {
        q['with_genres'] = filters.genreId;
      }
      if (filters && filters.language && filters.language.length > 0) {
        q['with_original_language'] = filters.language;
      }
    } else if (sourceKey === 'douban_movies') {
      segments = ['discover', 'douban_movies'];
      q['sort'] = (filters && filters.doubanSort) ? filters.doubanSort : 'U';
      if (filters && filters.tags && filters.tags.length > 0) {
        q['tags'] = filters.tags;
      }
    } else if (sourceKey === 'douban_tvs') {
      segments = ['discover', 'douban_tvs'];
      q['sort'] = (filters && filters.doubanSort) ? filters.doubanSort : 'U';
      if (filters && filters.tags && filters.tags.length > 0) {
        q['tags'] = filters.tags;
      }
    } else if (sourceKey === 'bangumi') {
      segments = ['discover', 'bangumi'];
      q['type'] = '2';
      q['count'] = '30';
      q['sort'] = (filters && filters.bangumiSort === 'date') ? 'date' : 'rank';
      if (filters && filters.bangumiCat && filters.bangumiCat.length > 0) {
        q['cat'] = filters.bangumiCat;
      }
      if (filters && filters.bangumiYear && filters.bangumiYear.length > 0) {
        q['year'] = filters.bangumiYear;
      }
    } else if (sourceKey === 'music') {
      segments = ['recommend', 'listenbrainz_chart'];
    }
    let resp = await this.get(segments, q);
    if (sourceKey === 'music' && resp.status !== 200) {
      resp = await this.get(['recommend', 'douban_music_hot'], q);
    }
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpMediaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it = this.parseMediaItem(arr[i], sourceKey === 'music' ? 'musicbrainz' : sourceKey);
      if (it) { out.push(it); }
    }
    return out;
  }

  /** 解析 `/api/v1/media/source` 响应正文为排序后的搜索数据源目录。 */
  private parseMediaSearchSourcesBody(body: string): MpMediaSearchSource[] {
    const arr = unwrapArray(parseJsonSafe(body));
    const out: MpMediaSearchSource[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const src = strVal(r, 'media_source').trim();
      if (!src) { continue; }
      const rawName = strVal(r, 'name').trim() || src;
      const lowerName = rawName.toLowerCase();
      const displayName = (lowerName === 'tmdb' || lowerName === 'themoviedb') ? 'TheMovieDB' : rawName;
      const rawTypes = asArr(r['media_types']);
      const types: string[] = [];
      for (let k = 0; k < rawTypes.length; k++) {
        const t = String(rawTypes[k] ?? '').trim();
        if (t.length > 0 && t !== 'null') {
          types.push(t);
        }
      }
      out.push({
        id: src,
        name: rawName,
        displayName: displayName,
        mediaTypes: types.length > 0 ? types : ['电影', '电视剧']
      });
    }
    out.sort((a: MpMediaSearchSource, b: MpMediaSearchSource) => a.displayName.localeCompare(b.displayName));
    return out;
  }

  /** 拉取后端已启用的媒体搜索数据源目录（`GET /api/v1/media/source`），优先复用会话水合结果与 5 分钟缓存。 */
  async fetchMediaSearchSources(forceRefresh: boolean = false): Promise<MpMediaSearchSource[]> {
    const gen = this.nativePasskeySessionGeneration;
    if (
      !forceRefresh &&
      this.cachedMediaSearchSources !== null &&
      this.cachedMediaSearchSourcesGen === gen &&
      (Date.now() - this.cachedMediaSearchSourcesAt) < 300_000
    ) {
      return [...this.cachedMediaSearchSources];
    }
    if (!forceRefresh && this.mediaSearchSourcesInflight !== null && this.mediaSearchSourcesInflightGen === gen) {
      return [...(await this.mediaSearchSourcesInflight)];
    }
    const task = (async (): Promise<MpMediaSearchSource[]> => {
      const resp = await this.get(['media', 'source']);
      if (resp.status !== 200) { return []; }
      const out = this.parseMediaSearchSourcesBody(resp.body);
      if (gen === this.nativePasskeySessionGeneration) {
        this.cachedMediaSearchSources = out;
        this.cachedMediaSearchSourcesAt = Date.now();
        this.cachedMediaSearchSourcesGen = gen;
      }
      return out;
    })();
    this.mediaSearchSourcesInflight = task;
    this.mediaSearchSourcesInflightGen = gen;
    try {
      return [...(await task)];
    } finally {
      if (this.mediaSearchSourcesInflight === task) {
        this.mediaSearchSourcesInflight = null;
        this.mediaSearchSourcesInflightGen = -1;
      }
    }
  }

  /**
   * 全局多域检索（对齐 V3 多选来源与媒体库类型筛选契约）：
   * - `library`：`GET /api/v1/mediaserver/search?keyword=...&type=...`（搜索词截断至 120 字符）
   * - `media` / `person` / `collection` / `music`：`GET /api/v1/media/search?title=...&type=...&page=...&media_source=...`
   * - 非 200 状态码抛出异常以便上层展示错误态与重试入口。
   */
  async searchMedia(
    keyword: string,
    kind: string = 'media',
    mediaSource: string = '',
    mediaSources: string[] = [],
    libraryTypes: string[] = [],
    page: number = 1
  ): Promise<MpMediaItem[]> {
    const cleanKw = keyword.trim();
    if (!cleanKw) { return []; }
    const safePage = Math.max(1, Math.floor(page));
    let resp: NativeHttpResponse;
    if (kind === 'library') {
      const safeLibraryKw = cleanKw.length > 120 ? cleanKw.substring(0, 120) : cleanKw;
      const pairs: string[][] = [['keyword', safeLibraryKw], ['limit', '40']];
      for (let i = 0; i < libraryTypes.length; i++) {
        const t = libraryTypes[i].trim();
        if (t.length > 0) {
          pairs.push(['type', t]);
        }
      }
      resp = await this.getMultiQuery(['mediaserver', 'search'], pairs);
    } else {
      const pairs: string[][] = [
        ['title', cleanKw],
        ['type', kind || 'media'],
        ['page', `${safePage}`],
        ['count', '20']
      ];
      const mergedSources: string[] = [];
      for (let i = 0; i < mediaSources.length; i++) {
        const s = mediaSources[i].trim();
        if (s.length > 0 && !mergedSources.includes(s)) {
          mergedSources.push(s);
        }
      }
      if (mergedSources.length === 0 && mediaSource.trim().length > 0) {
        mergedSources.push(mediaSource.trim());
      }
      mergedSources.sort();
      for (let i = 0; i < mergedSources.length; i++) {
        pairs.push(['media_source', mergedSources[i]]);
      }
      resp = await this.getMultiQuery(['media', 'search'], pairs);
    }
    if (resp.status !== 200) {
      throw new Error(`检索失败（HTTP ${resp.status}）`);
    }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpMediaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it = this.parseMediaItem(arr[i], kind);
      if (it) {
        if (kind === 'library') {
          it.inLibrary = true;
          if (!it.serverItemId && it.id.length > 0) { it.serverItemId = it.id; }
        }
        out.push(it);
      }
    }
    return out;
  }

  /**
   * 获取 TMDB 合集详情内包含的全部影片列表（`GET /api/v1/tmdb/collection/{collection_id}`）。
   */
  async fetchTmdbCollection(collectionId: string, page: number = 1, count: number = 20): Promise<MpMediaItem[]> {
    const cleanId = stripKnownMediaPrefix(collectionId.trim());
    if (!cleanId) { return []; }
    const pairs: string[][] = [
      ['page', `${Math.max(1, Math.floor(page))}`],
      ['count', `${Math.max(1, Math.min(50, Math.floor(count)))}`]
    ];
    const resp = await this.getMultiQuery(['tmdb', 'collection', cleanId], pairs);
    if (resp.status !== 200) {
      throw new Error(`合集加载失败（HTTP ${resp.status}）`);
    }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpMediaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it = this.parseMediaItem(arr[i], 'themoviedb');
      if (it) { out.push(it); }
    }
    return out;
  }

  async fetchMediaCredits(tmdbId: string, mediaType: string): Promise<MpCastMember[]> {
    const cleanTmdb = stripKnownMediaPrefix(tmdbId);
    if (!cleanTmdb) { return []; }
    const resp = await this.get(['tmdb', 'credits', cleanTmdb, normalizeMediaTypeForV3(mediaType)]);
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpCastMember[] = [];
    for (let i = 0; i < Math.min(arr.length, 16); i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      out.push({
        id: strVal(r, 'id'),
        name: strVal(r, 'name'),
        character: strVal(r, 'character') || strVal(r, 'known_for_department'),
        profileUrl: this.resolveImageUrl(strVal(r, 'profile_path') || strVal(r, 'avatar'))
      });
    }
    return out;
  }

  async fetchMediaSeasons(tmdbId: string): Promise<MpSeasonInfo[]> {
    const cleanTmdb = stripKnownMediaPrefix(tmdbId);
    if (!cleanTmdb) { return []; }
    const resp = await this.get(['tmdb', 'seasons', cleanTmdb]);
    if (resp.status !== 200) { return []; }
    return this.parseSeasonInfoArray(unwrapArray(parseJsonSafe(resp.body)));
  }

  /** 按任意数据源身份拉取剧集全部季信息（优先 TMDB，回落 `/api/v1/media/seasons`）。 */
  async fetchMediaSeasonsForItem(item: MpMediaItem): Promise<MpSeasonInfo[]> {
    if (item.tmdbId && item.tmdbId.trim().length > 0) {
      const tmdbList = await this.fetchMediaSeasons(item.tmdbId);
      if (tmdbList.length > 0) { return tmdbList; }
    }
    const resolved = this.resolveCanonicalMediaIdentity(item);
    const q: Record<string, string> = {};
    if (resolved.mediaSource.length > 0 && resolved.rawMediaId.length > 0) {
      q['media_source'] = resolved.mediaSource;
      q['media_id'] = resolved.rawMediaId;
    } else if (item.title.trim().length > 0) {
      q['title'] = item.title.trim();
      if (item.year.trim().length > 0) {
        q['year'] = item.year.trim();
      }
    } else {
      return [];
    }
    const resp = await this.get(['media', 'seasons'], q);
    if (resp.status !== 200) { return []; }
    return this.parseSeasonInfoArray(unwrapArray(parseJsonSafe(resp.body)));
  }

  private parseSeasonInfoArray(arr: Object[]): MpSeasonInfo[] {
    const out: MpSeasonInfo[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const sn = Math.round(numVal(r, 'season_number', i + 1));
      if (sn < 0) { continue; }
      const fallbackName = sn === 0 ? '特别篇' : `第 ${sn} 季`;
      out.push({
        seasonNumber: sn,
        name: strVal(r, 'name', fallbackName) || fallbackName,
        episodeCount: Math.round(numVal(r, 'episode_count', 0)),
        airDate: strVal(r, 'air_date'),
        posterUrl: this.resolveImageUrl(strVal(r, 'poster_path')),
        overview: strVal(r, 'overview')
      });
    }
    out.sort((a: MpSeasonInfo, b: MpSeasonInfo) => {
      if (a.seasonNumber === 0 && b.seasonNumber !== 0) { return 1; }
      if (b.seasonNumber === 0 && a.seasonNumber !== 0) { return -1; }
      return a.seasonNumber - b.seasonNumber;
    });
    return out;
  }

  /**
   * 查询 TMDB 指定季全部单集剧照与简介（`GET /api/v1/tmdb/{tmdbid}/{season}`）。
   */
  async fetchTmdbSeasonEpisodes(tmdbId: string, seasonNumber: number, episodeGroup: string = ''): Promise<MpTmdbEpisodeItem[]> {
    const cleanTmdb = stripKnownMediaPrefix(tmdbId);
    if (!cleanTmdb) { return []; }
    const q: Record<string, string> = {};
    if (episodeGroup.trim().length > 0) {
      q['episode_group'] = episodeGroup.trim();
    }
    const resp = await this.get(['tmdb', cleanTmdb, String(Math.max(0, Math.round(seasonNumber)))], q);
    if (resp.status !== 200) { return []; }
    return this.parseEpisodeInfoArray(unwrapArray(parseJsonSafe(resp.body)), cleanTmdb, seasonNumber);
  }

  /** 智能拉取指定季分集元数据（优先 TMDB，回落已入库条目的 `/api/v1/mediaserver/episode-metadata`）。 */
  async fetchSeasonEpisodesSmart(
    item: MpMediaItem,
    seasonNumber: number,
    seriesItemId: string = '',
    server: string = ''
  ): Promise<MpTmdbEpisodeItem[]> {
    if (item.tmdbId && item.tmdbId.trim().length > 0) {
      const eps = await this.fetchTmdbSeasonEpisodes(item.tmdbId, seasonNumber);
      if (eps.length > 0) { return eps; }
    }
    const sid = seriesItemId.trim();
    if (sid.length > 0) {
      const q: Record<string, string> = {};
      q['itemid'] = sid;
      q['season'] = String(Math.max(0, Math.round(seasonNumber)));
      if (server.trim().length > 0) {
        q['server'] = server.trim();
      }
      const resp = await this.get(['mediaserver', 'episode-metadata'], q);
      if (resp.status === 200) {
        const parsed = this.parseEpisodeInfoArray(unwrapArray(parseJsonSafe(resp.body)), sid, seasonNumber);
        if (parsed.length > 0) { return parsed; }
      }
    }
    return [];
  }

  private parseEpisodeInfoArray(arr: Object[], keySeed: string, seasonNumber: number): MpTmdbEpisodeItem[] {
    const out: MpTmdbEpisodeItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const epNo = Math.round(numVal(r, 'episode_number', i + 1));
      out.push({
        id: strVal(r, 'id', `${keySeed}_${seasonNumber}_${epNo}`),
        seasonNumber: Math.round(numVal(r, 'season_number', seasonNumber)),
        episodeNumber: epNo,
        title: strVal(r, 'name', `第 ${epNo} 集`) || `第 ${epNo} 集`,
        overview: strVal(r, 'overview'),
        airDate: strVal(r, 'air_date'),
        runtimeMinutes: Math.round(numVal(r, 'runtime', 0)),
        vote: numVal(r, 'vote_average', 0),
        stillUrl: this.resolveImageUrl(strVal(r, 'still_path'))
      });
    }
    out.sort((a: MpTmdbEpisodeItem, b: MpTmdbEpisodeItem) => a.episodeNumber - b.episodeNumber);
    return out;
  }

  /** 查询已入库电视剧各季可播放单集映射（`GET /api/v1/mediaserver/episodes?itemid=...`）。 */
  async fetchPlayableSeriesEpisodes(seriesItemId: string, server: string = ''): Promise<Record<string, Record<string, string>>> {
    const sid = seriesItemId.trim();
    const out: Record<string, Record<string, string>> = {};
    if (!sid) { return out; }
    const q: Record<string, string> = {};
    q['itemid'] = sid;
    if (server.trim().length > 0) {
      q['server'] = server.trim();
    }
    const resp = await this.get(['mediaserver', 'episodes'], q);
    if (resp.status < 200 || resp.status >= 300) { return out; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    if (!root) { return out; }
    const seasonKeys = Object.keys(root);
    for (let i = 0; i < seasonKeys.length; i++) {
      const sKey = seasonKeys[i];
      const epRec = asRec(root[sKey]);
      if (!epRec) { continue; }
      const inner: Record<string, string> = {};
      const epKeys = Object.keys(epRec);
      let count = 0;
      for (let j = 0; j < epKeys.length; j++) {
        const eKey = epKeys[j];
        const epId = String(epRec[eKey] ?? '').trim();
        if (epId.length > 0 && epId !== 'null') {
          inner[eKey] = epId;
          count += 1;
        }
      }
      if (count > 0) {
        out[sKey] = inner;
      }
    }
    return out;
  }

  /** 查询指定季的可播放单集映射（`GET /api/v1/mediaserver/episodes/{itemid}/{season}`）。 */
  async fetchPlayableSeasonEpisodes(seriesItemId: string, seasonNumber: number, server: string = ''): Promise<Record<string, string>> {
    const sid = seriesItemId.trim();
    const out: Record<string, string> = {};
    if (!sid) { return out; }
    const q: Record<string, string> = {};
    if (server.trim().length > 0) {
      q['server'] = server.trim();
    }
    const resp = await this.get(['mediaserver', 'episodes', sid, String(Math.max(0, Math.round(seasonNumber)))], q);
    if (resp.status < 200 || resp.status >= 300) { return out; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    if (!root) { return out; }
    const epKeys = Object.keys(root);
    for (let i = 0; i < epKeys.length; i++) {
      const eKey = epKeys[i];
      const epId = String(root[eKey] ?? '').trim();
      if (epId.length > 0 && epId !== 'null') {
        out[eKey] = epId;
      }
    }
    return out;
  }

  /** 查询远程媒体服务器已入库的季集编号（`POST /api/v1/mediaserver/exists_remote`）。 */
  async fetchRemoteExistingEpisodes(item: MpMediaItem, seasonNumber?: number): Promise<Record<string, number[]>> {
    const out: Record<string, number[]> = {};
    const resolved = this.resolveCanonicalMediaIdentity(item);
    const payload: Record<string, Object> = {};
    payload['type'] = '电视剧';
    payload['title'] = item.title.trim();
    if (item.year.trim().length > 0) {
      payload['year'] = item.year.trim();
    }
    if (seasonNumber !== undefined && seasonNumber >= 0) {
      payload['season'] = Math.round(seasonNumber);
    }
    if (resolved.mediaSource.length > 0 && resolved.rawMediaId.length > 0) {
      payload['media_source'] = resolved.mediaSource;
      payload['media_id'] = resolved.rawMediaId;
    }
    const cleanTmdb = Number(stripKnownMediaPrefix(item.tmdbId));
    if (Number.isFinite(cleanTmdb) && cleanTmdb > 0) {
      payload['tmdbid'] = Math.round(cleanTmdb);
    }
    const resp = await this.postJson(['mediaserver', 'exists_remote'], JSON.stringify(payload));
    if (resp.status < 200 || resp.status >= 300) { return out; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    if (!root) { return out; }
    const sKeys = Object.keys(root);
    for (let i = 0; i < sKeys.length; i++) {
      const sKey = sKeys[i];
      const arr = asArr(root[sKey]);
      const nums: number[] = [];
      for (let j = 0; j < arr.length; j++) {
        const n = Number(arr[j]);
        if (Number.isFinite(n) && n > 0) {
          nums.push(Math.round(n));
        }
      }
      if (nums.length > 0) {
        out[sKey] = nums;
      }
    }
    return out;
  }

  /**
   * 查询完整媒体详情（`GET /api/v1/media/{rawMediaId}?media_source=...&type_name=...`）。
   */
  async fetchMediaDetailBundle(baseItem: MpMediaItem): Promise<MpMediaDetailBundle | null> {
    const resolved = this.resolveCanonicalMediaIdentity(baseItem);
    if (!resolved.mediaSource || !resolved.rawMediaId) { return null; }
    const q: Record<string, string> = {};
    q['media_source'] = resolved.mediaSource;
    q['type_name'] = normalizeMediaTypeForV3(baseItem.type);
    const resp = await this.get(['media', resolved.rawMediaId], q);
    if (resp.status !== 200) { return null; }
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }
    const parsed = this.parseMediaItem(r, resolved.mediaSource);
    const canonicalKey = `${mediaPrefixForSource(resolved.mediaSource)}:${resolved.rawMediaId}`;
    const mergedItem: MpMediaItem = parsed ? {
      id: parsed.id || baseItem.id,
      mediaId: parsed.mediaId || canonicalKey,
      tmdbId: parsed.tmdbId || baseItem.tmdbId,
      doubanId: parsed.doubanId || baseItem.doubanId,
      title: parsed.title || baseItem.title,
      enTitle: parsed.enTitle || baseItem.enTitle,
      year: parsed.year || baseItem.year,
      type: parsed.type || baseItem.type,
      overview: parsed.overview || baseItem.overview,
      vote: parsed.vote > 0 ? parsed.vote : baseItem.vote,
      posterUrl: parsed.posterUrl || baseItem.posterUrl,
      backdropUrl: parsed.backdropUrl || baseItem.backdropUrl,
      logoUrl: parsed.logoUrl || baseItem.logoUrl,
      source: parsed.source || resolved.mediaSource,
      inLibrary: parsed.inLibrary || baseItem.inLibrary,
      subtitle: parsed.subtitle || baseItem.subtitle,
      percent: baseItem.percent,
      serverName: baseItem.serverName || parsed.serverName,
      playUrl: baseItem.playUrl || parsed.playUrl,
      serverItemId: baseItem.serverItemId || parsed.serverItemId,
      imdbId: parsed.imdbId || baseItem.imdbId,
      tvdbId: parsed.tvdbId || baseItem.tvdbId
    } : baseItem;

    const cast: MpCastMember[] = [];
    const actorsRaw = asArr(r['actors']);
    for (let i = 0; i < Math.min(actorsRaw.length, 16); i++) {
      const a = asRec(actorsRaw[i]);
      if (!a) { continue; }
      const avatarObj = asRec(a['avatar']);
      const avatarRaw = strVal(a, 'profile_path') || (avatarObj ? (strVal(avatarObj, 'large') || strVal(avatarObj, 'normal')) : strVal(a, 'avatar'));
      cast.push({
        id: strVal(a, 'id', `actor_${i}`),
        name: strVal(a, 'name'),
        character: strVal(a, 'character') || strVal(a, 'role'),
        profileUrl: this.resolveImageUrl(avatarRaw)
      });
    }

    const seasons: MpSeasonInfo[] = [];
    const seasonsRaw = asArr(r['season_info']).length > 0 ? asArr(r['season_info']) : asArr(r['seasons']);
    for (let i = 0; i < seasonsRaw.length; i++) {
      const s = asRec(seasonsRaw[i]);
      if (!s) { continue; }
      seasons.push({
        seasonNumber: numVal(s, 'season_number', i + 1),
        name: strVal(s, 'name', `第 ${i + 1} 季`),
        episodeCount: numVal(s, 'episode_count', 0),
        airDate: strVal(s, 'air_date'),
        posterUrl: this.resolveImageUrl(strVal(s, 'poster_path')),
        overview: strVal(s, 'overview')
      });
    }
    return { item: mergedItem, cast: cast, seasons: seasons };
  }

  private normalizeRatingSourceKey(raw: string): string {
    const clean = (raw ?? '').trim().toLowerCase();
    if (clean === 'imdb') { return 'imdb'; }
    if (clean === 'themoviedb' || clean === 'tmdb') { return 'tmdb'; }
    if (clean === 'rottentomatoes' || clean === 'rotten_tomatoes' || clean === 'rt' || clean === 'critic') {
      return 'rottentomatoes';
    }
    if (clean === 'douban' || clean === 'douban_movie') { return 'douban'; }
    if (clean === 'bangumi' || clean === 'bgm') { return 'bangumi'; }
    if (clean === 'anilist') { return 'anilist'; }
    if (clean === 'community') { return 'community'; }
    return '';
  }

  private orderRatingBadges(scores: Map<string, string>): MpMediaRatingBadge[] {
    const order: string[] = ['imdb', 'tmdb', 'rottentomatoes', 'douban', 'bangumi', 'anilist'];
    const out: MpMediaRatingBadge[] = [];
    for (let i = 0; i < order.length; i++) {
      const k = order[i];
      const v = scores.get(k);
      if (v && v.length > 0) {
        out.push({ source: k, label: v });
      }
    }
    const hasNamedTenScale = out.some((b: MpMediaRatingBadge) => b.source !== 'rottentomatoes');
    if (!hasNamedTenScale) {
      const comm = scores.get('community');
      if (comm && comm.length > 0) {
        out.unshift({ source: 'community', label: comm });
      }
    }
    return out;
  }

  /** 基于手头已有的媒体或媒体库评分构造零延迟初始多元评分列表。 */
  seedRatingsForItem(
    item: MpMediaItem,
    criticRating: number = 0,
    serverRatings: MpMediaRatingBadge[] = []
  ): MpMediaRatingBadge[] {
    const scores: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < serverRatings.length; i++) {
      const norm = this.normalizeRatingSourceKey(serverRatings[i].source);
      if (norm.length > 0 && serverRatings[i].label.length > 0 && !scores.has(norm)) {
        scores.set(norm, serverRatings[i].label);
      }
    }
    if (!scores.has('rottentomatoes') && Number.isFinite(criticRating) && criticRating > 0) {
      scores.set('rottentomatoes', `${Math.max(1, Math.min(100, Math.round(criticRating)))}%`);
    }
    if (Number.isFinite(item.vote) && item.vote > 0) {
      const norm = this.normalizeRatingSourceKey(item.source) || 'community';
      if (!scores.has(norm)) {
        scores.set(norm, Math.min(10, item.vote).toFixed(1));
      }
    }
    return this.orderRatingBadges(scores);
  }

  private async recognizeRatingBySource(
    title: string,
    year: string,
    expectedType: string,
    mediaSource: string
  ): Promise<string> {
    const cleanTitle = title.trim();
    if (!cleanTitle) { return ''; }
    const queryTitle = year.trim().length >= 4 ? `${cleanTitle} ${year.trim().substring(0, 4)}` : cleanTitle;
    const q: Record<string, string> = {
      'title': queryTitle,
      'media_source': mediaSource
    };
    const resp = await this.get(['media', 'recognize'], q);
    if (resp.status !== 200) { return ''; }
    const env = unwrapObject(parseJsonSafe(resp.body));
    const media = env ? asRec(env['media_info']) : null;
    if (!media) { return ''; }
    const vote = numVal(media, 'vote_average', 0);
    if (vote <= 0) { return ''; }
    const rawType = strVal(media, 'type');
    if (rawType.length > 0 && normalizeMediaTypeForV3(rawType) !== expectedType) {
      return '';
    }
    if (year.trim().length >= 4) {
      const reqY = Number(year.trim().substring(0, 4));
      const gotYearStr = strVal(media, 'year');
      const gotY = gotYearStr.length >= 4 ? Number(gotYearStr.substring(0, 4)) : NaN;
      if (Number.isFinite(reqY) && Number.isFinite(gotY) && Math.abs(reqY - gotY) > 1) {
        return '';
      }
    }
    return Math.min(10, vote).toFixed(1);
  }

  /**
   * 异步并发聚合免配置多元评分（IMDb / TMDB / 烂番茄影评新鲜度 / 豆瓣 / Bangumi），带实例隔离内存缓存。
   */
  async fetchMultiSourceRatings(
    item: MpMediaItem,
    criticRating: number = 0,
    serverRatings: MpMediaRatingBadge[] = [],
    serverItemId: string = '',
    serverName: string = '',
    skipTmdbDetailLookup: boolean = false
  ): Promise<MpMediaRatingBadge[]> {
    const typeName = normalizeMediaTypeForV3(item.type);
    const idKey = item.tmdbId.trim().length > 0
      ? `tmdb:${item.tmdbId.trim()}`
      : ((item.imdbId && item.imdbId.trim().length > 0)
        ? `imdb:${item.imdbId.trim()}`
        : (item.doubanId.trim().length > 0 ? `douban:${item.doubanId.trim()}` : `${item.source}:${item.id}`));
    const cacheKey = `${this.baseUrl}|${typeName}|${idKey}`;
    const cached = this.multiRatingsCache.get(cacheKey);
    if (cached && cached.length > 0) {
      return cached;
    }

    const scores: Map<string, string> = new Map<string, string>();
    const seeded = this.seedRatingsForItem(item, criticRating, serverRatings);
    for (let i = 0; i < seeded.length; i++) {
      scores.set(seeded[i].source, seeded[i].label);
    }

    let tmdbId = stripKnownMediaPrefix(item.tmdbId);
    if (!tmdbId && normalizeMediaSourceCode(item.source) === 'themoviedb') {
      tmdbId = stripKnownMediaPrefix(item.mediaId || item.id);
    }
    let imdbId = stripKnownMediaPrefix(item.imdbId ?? '');
    let doubanId = stripKnownMediaPrefix(item.doubanId);
    if (!doubanId && normalizeMediaSourceCode(item.source) === 'douban') {
      doubanId = stripKnownMediaPrefix(item.mediaId || item.id);
    }
    const isBangumiSrc = normalizeMediaSourceCode(item.source) === 'bangumi';
    const bangumiId = isBangumiSrc ? stripKnownMediaPrefix(item.mediaId || item.id) : '';
    let title = item.title.trim();
    let year = item.year.trim();

    if (!skipTmdbDetailLookup && tmdbId.length > 0 && (!scores.has('tmdb') || imdbId.length === 0)) {
      try {
        const q: Record<string, string> = { 'media_source': 'themoviedb', 'type_name': typeName };
        const resp = await this.get(['media', tmdbId], q);
        if (resp.status === 200) {
          const r = unwrapObject(parseJsonSafe(resp.body));
          if (r) {
            const v = numVal(r, 'vote_average', 0);
            if (v > 0 && !scores.has('tmdb')) {
              scores.set('tmdb', Math.min(10, v).toFixed(1));
            }
            if (!imdbId) { imdbId = stripKnownMediaPrefix(strVal(r, 'imdb_id')); }
            if (!doubanId) { doubanId = stripKnownMediaPrefix(strVal(r, 'douban_id')); }
            if (!title) { title = strVal(r, 'title'); }
            if (!year) { year = strVal(r, 'year'); }
          }
        }
      } catch {
        // ignore tmdb enrichment failure
      }
    }

    const fetchById = async (src: string, rawId: string): Promise<string> => {
      if (!rawId || rawId === '0') { return ''; }
      try {
        const q: Record<string, string> = { 'media_source': src, 'type_name': typeName };
        const resp = await this.get(['media', rawId], q);
        if (resp.status !== 200) { return ''; }
        const r = unwrapObject(parseJsonSafe(resp.body));
        const v = r ? numVal(r, 'vote_average', 0) : 0;
        return v > 0 ? Math.min(10, v).toFixed(1) : '';
      } catch {
        return '';
      }
    };

    const tasks = await Promise.all([
      (!scores.has('imdb') && imdbId.toLowerCase().startsWith('tt'))
        ? fetchById('imdb', imdbId)
        : Promise.resolve(''),
      !scores.has('douban')
        ? (doubanId.length > 0 ? fetchById('douban', doubanId) : this.recognizeRatingBySource(title, year, typeName, 'douban'))
        : Promise.resolve(''),
      (!scores.has('bangumi') && bangumiId.length > 0)
        ? fetchById('bangumi', bangumiId)
        : Promise.resolve(''),
      (!scores.has('rottentomatoes') && serverItemId.trim().length > 0)
        ? this.fetchMediaServerDetail(serverItemId.trim(), serverName)
        : Promise.resolve(null as MpMediaServerDetail | null)
    ]);

    if (tasks[0].length > 0 && !scores.has('imdb')) { scores.set('imdb', tasks[0]); }
    if (tasks[1].length > 0 && !scores.has('douban')) { scores.set('douban', tasks[1]); }
    if (tasks[2].length > 0 && !scores.has('bangumi')) { scores.set('bangumi', tasks[2]); }
    const srvDetail = tasks[3];
    if (srvDetail) {
      const srvRatings = srvDetail.ratings ?? [];
      for (let i = 0; i < srvRatings.length; i++) {
        const norm = this.normalizeRatingSourceKey(srvRatings[i].source);
        if (norm.length > 0 && srvRatings[i].label.length > 0 && !scores.has(norm)) {
          scores.set(norm, srvRatings[i].label);
        }
      }
      if (!scores.has('rottentomatoes') && srvDetail.criticRating && srvDetail.criticRating > 0) {
        scores.set('rottentomatoes', `${Math.max(1, Math.min(100, Math.round(srvDetail.criticRating)))}%`);
      }
    }

    const ordered = this.orderRatingBadges(scores);
    if (ordered.length > 0) {
      this.multiRatingsCache.set(cacheKey, ordered);
    }
    return ordered;
  }

  /**
   * 批量查询本地入库与分季订阅状态（`POST /api/v1/media/status`）。
   */
  async fetchMediaStatus(item: MpMediaItem, season?: number): Promise<MpMediaStatusResult> {
    const empty: MpMediaStatusResult = {
      subscribed: false,
      seasons: [],
      itemId: '',
      server: '',
      ok: false
    };
    const resolved = this.resolveCanonicalMediaIdentity(item);
    const reqItem: Record<string, Object> = {};
    if (resolved.mediaSource.length > 0 && resolved.rawMediaId.length > 0) {
      reqItem['media_source'] = resolved.mediaSource;
      reqItem['media_id'] = resolved.rawMediaId;
    }
    const mtype = normalizeMediaTypeForV3(item.type, season !== undefined && season > 0);
    reqItem['mtype'] = mtype;
    if (item.title.trim().length > 0) {
      reqItem['title'] = item.title.trim();
    }
    if (item.year.trim().length > 0) {
      reqItem['year'] = String(item.year).trim();
    }
    if (season !== undefined && season >= 0) {
      reqItem['season'] = Math.round(season);
    }
    const resp = await this.postJson(['media', 'status'], JSON.stringify([reqItem]));
    if (resp.status !== 200) { return empty; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    if (arr.length === 0) { return empty; }
    const r = asRec(arr[0]);
    if (!r) { return empty; }
    const seasonsRec = asRec(r['seasons']);
    const seasonNums: number[] = [];
    if (seasonsRec) {
      const keys = Object.keys(seasonsRec);
      for (let i = 0; i < keys.length; i++) {
        const sn = Number(keys[i]);
        if (Number.isFinite(sn) && sn >= 0) {
          seasonNums.push(Math.round(sn));
        }
      }
      seasonNums.sort((a: number, b: number) => a - b);
    }
    let resolvedItemId = strVal(r, 'item_id');
    let resolvedServer = strVal(r, 'server');
    if (resolvedServer.length > 0 && resolvedServer.toLowerCase() !== 'moviepilot local') {
      const activeClients = await this.fetchActiveMediaServerClientsOrNull();
      if (activeClients !== null) {
        const lowerServer = resolvedServer.toLowerCase();
        const isEnabled = activeClients.some((c: string) => c.toLowerCase() === lowerServer);
        if (!isEnabled) {
          resolvedItemId = '';
          resolvedServer = '';
          const localServer = activeClients.find((c: string) => c === 'MoviePilot Local');
          if (localServer) {
            const hit = await this.resolveLocalLibraryFallbackMatch(item, mtype, localServer);
            if (hit) {
              resolvedItemId = hit.itemId;
              resolvedServer = hit.server;
            }
          }
        }
      }
    }
    return {
      subscribed: boolVal(r, 'subscribed', false) || seasonNums.length > 0,
      seasons: seasonNums,
      itemId: resolvedItemId,
      server: resolvedServer,
      ok: true
    };
  }

  private async fetchActiveMediaServerClientsOrNull(): Promise<string[] | null> {
    const owner = this.settingsSessionGeneration();
    if (
      this.cachedOrderedMediaServers !== null &&
      this.cachedOrderedMediaServersGen === owner &&
      (Date.now() - this.cachedOrderedMediaServersAt) < 20_000
    ) {
      return [...this.cachedOrderedMediaServers];
    }
    const resp = await this.get(['mediaserver', 'clients']);
    if (owner !== this.settingsSessionGeneration() || resp.status !== 200) {
      return null;
    }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const names: string[] = [];
    for (let i = 0; i < arr.length; i++) {
      const row = asRec(arr[i]);
      const name = strVal(row, 'name');
      if (name.length > 0 && !names.includes(name)) {
        names.push(name);
      }
    }
    this.cachedOrderedMediaServers = names;
    this.cachedOrderedMediaServersAt = Date.now();
    this.cachedOrderedMediaServersGen = owner;
    return [...names];
  }

  private normalizeLocalMatchTitle(value: string): string {
    return value.trim().toLowerCase().replace(/[\s·:：\-—_'"‘’“”.,!?！？()（）[\]【】]+/g, '');
  }

  private async resolveLocalLibraryFallbackMatch(
    item: MpMediaItem,
    mtype: string,
    localServerName: string
  ): Promise<MpMediaStatusResult | null> {
    const cleanTitle = item.title.trim();
    if (cleanTitle.length === 0) { return null; }
    const pairs: string[][] = [
      ['keyword', cleanTitle.length > 120 ? cleanTitle.substring(0, 120) : cleanTitle],
      ['server', localServerName],
      ['limit', '10']
    ];
    if (mtype === '电影' || mtype === '电视剧') {
      pairs.push(['type', mtype]);
    }
    const resp = await this.getMultiQuery(['mediaserver', 'search'], pairs);
    if (resp.status !== 200) { return null; }
    const targetTitles: string[] = [];
    const primaryNorm = this.normalizeLocalMatchTitle(item.title);
    if (primaryNorm.length > 0) { targetTitles.push(primaryNorm); }
    const enNorm = this.normalizeLocalMatchTitle(item.enTitle);
    if (enNorm.length > 0 && !targetTitles.includes(enNorm)) { targetTitles.push(enNorm); }
    const targetYear = item.year.trim();
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const hits: MpMediaStatusResult[] = [];
    for (let i = 0; i < arr.length; i++) {
      const row = asRec(arr[i]);
      if (!row) { continue; }
      const hitId = (strVal(row, 'item_id') || strVal(row, 'id')).trim();
      if (hitId.length === 0) { continue; }
      const candType = strVal(row, 'type').trim();
      if (candType.length > 0 && candType !== mtype) { continue; }
      const candTitle = this.normalizeLocalMatchTitle(strVal(row, 'title'));
      if (candTitle.length === 0 || !targetTitles.includes(candTitle)) { continue; }
      const candYear = strVal(row, 'year').trim();
      if (targetYear.length > 0 && candYear.length > 0 && candYear !== targetYear) { continue; }
      hits.push({
        subscribed: false,
        seasons: [],
        itemId: hitId,
        server: strVal(row, 'server') || localServerName,
        ok: true
      });
    }
    return hits.length === 1 ? hits[0] : null;
  }

  /**
   * 检查指定媒体是否已在订阅队列（严格遵循 V3 `GET /api/v1/subscribe/media/{rawMediaId}?media_source=...`）。
   */
  async checkMediaSubscribed(item: MpMediaItem, season?: number): Promise<boolean> {
    const resolved = this.resolveCanonicalMediaIdentity(item);
    if (!resolved.mediaSource || !resolved.rawMediaId) {
      const statusRes = await this.fetchMediaStatus(item, season);
      return statusRes.subscribed;
    }
    const q: Record<string, string> = {};
    q['media_source'] = resolved.mediaSource;
    q['mtype'] = normalizeMediaTypeForV3(item.type, season !== undefined && season > 0);
    if (season !== undefined && season >= 0) {
      q['season'] = String(Math.round(season));
    }
    if (item.title.trim().length > 0) {
      q['title'] = item.title.trim();
    }
    if (item.year.trim().length > 0) {
      q['year'] = String(item.year).trim();
    }
    const resp = await this.get(['subscribe', 'media', resolved.rawMediaId], q);
    if (resp.status !== 200) { return false; }
    const rec = unwrapObject(parseJsonSafe(resp.body));
    return rec !== null && numVal(rec, 'id', 0) > 0;
  }

  /**
   * 新增订阅并返回结构化状态消息（严格遵循 V3 `media_source` + `media_id` + `season` 契约并校验 `parsed.success === true`）。
   */
  async addSubscribeWithMessage(item: MpMediaItem, season?: number, options?: MpSubscribeCreateOptions): Promise<MpSubscribeMutationResult> {
    const resolved = this.resolveCanonicalMediaIdentity(item);
    if (options && (!resolved.mediaSource || !resolved.rawMediaId)) {
      return { ok: false, message: '缺少可用媒体标识，暂不能添加订阅', id: 0 };
    }
    const mtype = normalizeMediaTypeForV3(item.type, season !== undefined && season > 0);
    const payload: Record<string, Object> = {};
    payload['name'] = item.title.trim();
    payload['type'] = mtype;
    payload['year'] = item.year ? String(item.year).trim() : '';
    if (resolved.mediaSource.length > 0 && resolved.rawMediaId.length > 0) {
      payload['media_source'] = resolved.mediaSource;
      payload['media_id'] = resolved.rawMediaId;
    }
    if (mtype === '电视剧') {
      payload['season'] = (season !== undefined && season >= 0) ? Math.round(season) : 1;
    }
    if (options) {
      payload['best_version'] = options.bestVersion ? 1 : 0;
      payload['best_version_full'] = options.bestVersion && options.bestVersionFull && mtype === '电视剧' ? 1 : 0;
      if (options.quality.trim().length > 0) { payload['quality'] = MoviePilotRepository.normalizeSubscribeFilterOption('quality', options.quality); }
      if (options.resolution.trim().length > 0) { payload['resolution'] = MoviePilotRepository.normalizeSubscribeFilterOption('resolution', options.resolution); }
      if (options.effect.trim().length > 0) { payload['effect'] = MoviePilotRepository.normalizeSubscribeFilterOption('effect', options.effect); }
      if (options.keyword.trim().length > 0) { payload['keyword'] = options.keyword.trim(); }
    }
    const resp = await this.postJson(['subscribe'], JSON.stringify(payload), true);
    const parsed = asRec(parseJsonSafe(resp.body));
    const ok = this.settingsWriteSucceeded(resp);
    const dataRec = parsed ? asRec(parsed['data']) : null;
    const subId = ok ? numVal(dataRec, 'id', 0) : 0;
    const msg = strVal(parsed, 'message');
    if (ok) {
      this.invalidateSubscriptionsCache();
    }
    return {
      ok: ok,
      message: msg.length > 0 ? msg : (ok ? '已添加至 MoviePilot 订阅队列' : '订阅添加失败，请检查媒体标识或服务端状态'),
      id: subId
    };
  }

  /** 从当前媒体库缺失清单判断指定作品或季是否完整，查询失败返回未知。 */
  async fetchMediaLibraryComplete(item: MpMediaItem, season?: number): Promise<boolean | undefined> {
    const resolved = this.resolveCanonicalMediaIdentity(item);
    if (!resolved.mediaSource || !resolved.rawMediaId) { return undefined; }
    const payload: Record<string, Object> = {
      'title': item.title, 'year': item.year,
      'type': season !== undefined ? '电视剧' : '电影',
      'media_source': resolved.mediaSource, 'media_id': resolved.rawMediaId
    };
    if (season !== undefined) { payload['season'] = season; }
    const resp = await this.postJson(['mediaserver', 'notexists'], JSON.stringify(payload));
    if (resp.status < 200 || resp.status >= 300) { return undefined; }
    return mediaSubscriptionIsComplete(parseJsonSafe(resp.body), season);
  }

  /** 新增订阅（布尔简写封装）。 */
  async addSubscribe(item: MpMediaItem, season?: number): Promise<boolean> {
    const res = await this.addSubscribeWithMessage(item, season);
    return res.ok;
  }

  /**
   * 按媒体数据源身份取消/删除订阅（`DELETE /api/v1/subscribe/media/{rawMediaId}?media_source=...`）。
   */
  async deleteMediaSubscribe(item: MpMediaItem, season?: number): Promise<boolean> {
    const resolved = this.resolveCanonicalMediaIdentity(item);
    if (!resolved.mediaSource || !resolved.rawMediaId) {
      return false;
    }
    const q: Record<string, string> = {};
    q['media_source'] = resolved.mediaSource;
    if (season !== undefined && season >= 0) {
      q['season'] = String(Math.round(season));
    }
    const resp = await this.deleteReq(['subscribe', 'media', resolved.rawMediaId], q);
    if (resp.status < 200 || resp.status >= 300) {
      return false;
    }
    const parsed = asRec(parseJsonSafe(resp.body));
    const ok = parsed ? boolVal(parsed, 'success', true) : true;
    if (ok) {
      this.invalidateSubscriptionsCache();
    }
    return ok;
  }

  /** 仅接受接口中的非负有限数字，避免空串、布尔值或缺项被转换成零。 */
  private downloaderMetric(row: Record<string, Object>, field: string): number | undefined {
    const value = row[field];
    return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? value : undefined;
  }

  /** 按下载管理权限请求速率及累计量，拒绝过期会话、业务失败与非成功响应。 */
  async fetchDownloaderSample(): Promise<MpDownloaderSample | null> {
    const owner = this.settingsSessionGeneration();
    if (!this.token || !this.canManageDownload(owner)) { return null; }
    const generation = this.nativePasskeySessionGeneration;
    try {
      const response = await this.get(['dashboard', 'downloader']);
      if (generation !== this.nativePasskeySessionGeneration || response.status !== 200 ||
        !this.canManageDownload(owner)) { return null; }
      const raw = asRec(parseJsonSafe(response.body));
      if (!raw || (raw['success'] !== undefined && raw['success'] !== true)) { return null; }
      const row = raw['success'] === true ? asRec(raw['data']) : raw;
      if (!row) { return null; }
      return {
        down: this.downloaderMetric(row, 'download_speed'), up: this.downloaderMetric(row, 'upload_speed'),
        downloaded: this.downloaderMetric(row, 'download_size'), uploaded: this.downloaderMetric(row, 'upload_size')
      };
    } catch { return null; }
  }

  /** 合并并发及 5 秒短窗内的 `GET /api/v1/dashboard/schedule` 请求，消除仪表盘统计与定时任务列表的重复拉取。 */
  private fetchDashboardScheduleRaw(forceFresh: boolean = false): Promise<NativeHttpResponse> {
    const gen = this.nativePasskeySessionGeneration;
    if (
      !forceFresh &&
      this.dashboardScheduleCache !== null &&
      this.dashboardScheduleCacheGen === gen &&
      (Date.now() - this.dashboardScheduleCacheAt) < 5_000
    ) {
      return Promise.resolve(this.dashboardScheduleCache);
    }
    if (!forceFresh && this.dashboardScheduleInflight !== null && this.dashboardScheduleInflightGen === gen) {
      return this.dashboardScheduleInflight;
    }
    const task = this.get(['dashboard', 'schedule']).then((resp: NativeHttpResponse): NativeHttpResponse => {
      if (gen === this.nativePasskeySessionGeneration && resp.status === 200) {
        this.dashboardScheduleCache = resp;
        this.dashboardScheduleCacheAt = Date.now();
        this.dashboardScheduleCacheGen = gen;
      }
      return resp;
    });
    if (!forceFresh) {
      this.dashboardScheduleInflight = task;
      this.dashboardScheduleInflightGen = gen;
      task.finally((): void => {
        if (this.dashboardScheduleInflight === task) {
          this.dashboardScheduleInflight = null;
          this.dashboardScheduleInflightGen = -1;
        }
      });
    }
    return task;
  }

  /** 拉取仪表盘汇总统计；当资源搜索策略关闭或显式禁用时跳过 `dashboard/downloader` 请求。 */
  async fetchDashboardStats(includeDownloader?: boolean, strictWidget: boolean = false): Promise<MpDashboardStats> {
    const admin = strictWidget || harmonyPermissionAllows(this.permissionState, { category: 'admin' });
    const library = admin || harmonyPermissionAllows(this.permissionState, { category: 'library' });
    const history = admin || harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.history' });
    const download = admin || harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.downloading' });
    const shouldFetchDownloader = download && includeDownloader !== false && MoviePilotRepository.isResourceSearchEnabled();
    const stats: MpDashboardStats = {
      movieCount: 0, tvCount: 0, episodeCount: 0, userCount: 0, musicCount: 0,
      movieMonthly: 0, tvMonthly: 0, episodeMonthly: 0, musicMonthly: 0,
      storageUsedBytes: 0, storageTotalBytes: 0,
      downloadSpeed: 0, uploadSpeed: 0, downloadSize: 0, uploadSize: 0,
      memoryPercent: 0, memoryUsedBytes: 0, transferCounts: [], scheduleCount: 0
    };
    const emptyDownloaderResp: NativeHttpResponse = { status: 200, body: '{}' };
    const results = await Promise.all([
      library ? this.get(['dashboard', 'statistic']) : Promise.resolve<NativeHttpResponse>(emptyDownloaderResp),
      admin ? this.get(['dashboard', 'storage']) : Promise.resolve<NativeHttpResponse>(emptyDownloaderResp),
      shouldFetchDownloader ? this.get(['dashboard', 'downloader']) : Promise.resolve<NativeHttpResponse>(emptyDownloaderResp),
      admin ? this.get(['dashboard', 'memory']) : Promise.resolve<NativeHttpResponse>(emptyDownloaderResp),
      history ? this.get(['dashboard', 'transfer']) : Promise.resolve<NativeHttpResponse>(emptyDownloaderResp),
      admin ? this.fetchDashboardScheduleRaw(strictWidget) : Promise.resolve<NativeHttpResponse>(emptyDownloaderResp)
    ]);
    if (strictWidget) {
      const labels = ['仪表盘统计', '存储统计', '下载器统计', '内存统计', '流量统计', '计划任务统计'];
      for (let i = 0; i < results.length; i++) {
        requireWidgetResponse(results[i], labels[i]);
      }
      if (!unwrapObject(parseJsonSafe(results[0].body)) || !unwrapObject(parseJsonSafe(results[1].body)) ||
        (shouldFetchDownloader && !unwrapObject(parseJsonSafe(results[2].body)))) {
        throw new Error('仪表盘统计响应格式无效');
      }
      const memoryParsed = parseJsonSafe(results[3].body);
      const memoryArray = Array.isArray(memoryParsed) && (memoryParsed as Object[]).length >= 2;
      if (!memoryArray && !unwrapObject(memoryParsed)) { throw new Error('内存统计响应格式无效'); }
      if (!hasArrayPayload(parseJsonSafe(results[4].body)) || !hasArrayPayload(parseJsonSafe(results[5].body))) {
        throw new Error('流量或计划任务统计响应格式无效');
      }
    }
    const st = unwrapObject(parseJsonSafe(results[0].body));
    if (st) {
      stats.movieCount = numVal(st, 'movie_count');
      stats.tvCount = numVal(st, 'tv_count');
      stats.episodeCount = numVal(st, 'episode_count');
      stats.userCount = numVal(st, 'user_count');
      stats.musicCount = numVal(st, 'music_count', numVal(st, 'song_count', 0));
      // 月新增只取媒体库统计，旧版字段仅在新版值缺失时回退，零也是有效值。
      stats.movieMonthly = numVal(st, 'movie_count_month', numVal(st, 'movie_monthly', numVal(st, 'movie_add', 0)));
      stats.tvMonthly = numVal(st, 'tv_count_month', numVal(st, 'tv_monthly', numVal(st, 'tv_add', 0)));
      stats.episodeMonthly = numVal(st, 'episode_count_month', numVal(st, 'episode_monthly', numVal(st, 'episode_add', 0)));
      stats.musicMonthly = numVal(st, 'music_count_month', numVal(st, 'music_monthly', numVal(st, 'music_add', 0)));
    }
    const stor = unwrapObject(parseJsonSafe(results[1].body));
    if (stor) {
      stats.storageUsedBytes = numVal(stor, 'used_storage');
      stats.storageTotalBytes = numVal(stor, 'total_storage');
    }
    if (shouldFetchDownloader) {
      const dl = unwrapObject(parseJsonSafe(results[2].body));
      if (dl) {
        stats.downloadSpeed = numVal(dl, 'download_speed');
        stats.uploadSpeed = numVal(dl, 'upload_speed');
        stats.downloadSize = numVal(dl, 'download_size');
        stats.uploadSize = numVal(dl, 'upload_size');
      }
    }
    const memParsed = parseJsonSafe(results[3].body);
    if (Array.isArray(memParsed) && (memParsed as Object[]).length >= 2) {
      const mArr = memParsed as Object[];
      stats.memoryUsedBytes = Number(mArr[0]) || 0;
      stats.memoryPercent = Number(mArr[1]) || 0;
    } else {
      const memObj = unwrapObject(memParsed);
      if (memObj) {
        stats.memoryUsedBytes = numVal(memObj, 'used', numVal(memObj, 'memory_used', 0));
        const total = numVal(memObj, 'total', 0);
        const pct = numVal(memObj, 'usage', total > 0 ? (stats.memoryUsedBytes / total) * 100 : 0);
        stats.memoryPercent = pct;
      }
    }
    const tr = unwrapArray(parseJsonSafe(results[4].body));
    const counts: number[] = [];
    for (let i = 0; i < tr.length; i++) {
      counts.push(Number(tr[i]) || 0);
    }
    stats.transferCounts = counts;
    const sched = unwrapArray(parseJsonSafe(results[5].body));
    stats.scheduleCount = sched.length;

    return stats;
  }

  /** 拉取真实 `/api/v1/github/community` 社区勋章并映射解锁条件、贡献记录与佩戴状态。 */
  async fetchCommunityMedals(refresh: boolean = false): Promise<MpCommunityState> {
    const scope = this.accountStorageScope();
    const resp = await this.get(['github', 'community'], refresh ? { 'refresh': 'true' } : {});
    const out: MpCommunityState = {
      githubLogin: this.userName || 'MoviePilot',
      earnedCount: 0,
      totalCount: 7,
      wornMedalId: '',
      medals: []
    };
    if (resp.status !== 200) { return out; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    if (!root) { return out; }
    const userRec = asRec(root['user']);
    const topLogin = strVal(root, 'login');
    if (topLogin.length > 0) {
      out.githubLogin = topLogin;
    } else if (userRec) {
      out.githubLogin = strVal(userRec, 'login', out.githubLogin);
    }
    const globalWorn = scope.length > 0 ? await NativeHuksStore.shared().loadUsagePreference('mp_worn_medal_v2_' + scope) : '';
    if (globalWorn.length > 0) {
      out.wornMedalId = globalWorn;
    }

    const criteriaDefaults: Record<string, string> = {};
    criteriaDefaults['code'] = '向 MoviePilot 官方仓库提交并合入核心代码 PR，按累计合并贡献晋升 Tier 1–4。';
    criteriaDefaults['plugin'] = '开发并维护 MoviePilot 官方或社区高质量插件，按生态影响力晋升 Tier 1–4。';
    criteriaDefaults['maintainer'] = '长期参与代码评审、版本发布与仓库治理的核心维护成员。';
    criteriaDefaults['helper'] = '在 GitHub Issues / Discussions 积极协助社区用户排查问题与解答疑问。';
    criteriaDefaults['security'] = '负责任地报告安全漏洞或加固认证、网络与沙盒边界。';
    criteriaDefaults['tester'] = '深度参与新版本内测反馈、回归验证与跨平台兼容性测试。';
    criteriaDefaults['pioneer'] = '早期参与生态共建、文档完善或重要里程碑探索的社区先驱。';
    criteriaDefaults['creator'] = 'MoviePilot 创始与核心架构缔造者荣誉勋章。';

    const rawMedals = asArr(root['medals']);
    const medals: MpCommunityMedal[] = [];
    for (let i = 0; i < rawMedals.length; i++) {
      const m = asRec(rawMedals[i]);
      if (!m) { continue; }
      const id = strVal(m, 'key') || strVal(m, 'id') || strVal(m, 'code');
      if (!id) { continue; }
      const hasAt = strVal(m, 'at').length > 0 || strVal(m, 'earned_at').length > 0;
      const basis = strVal(m, 'basis');
      const earned = m['earned'] !== undefined
        ? boolVal(m, 'earned', false)
        : (hasAt || basis === 'reached' || basis === 'recognized');
      const tier = Math.max(1, Math.min(4, numVal(m, 'tier', 1)));
      const isTiered = id === 'code' || id === 'plugin';
      const frontAsset = isTiered ? `${id}-front-t${tier}.webp` : `${id}-front.webp`;
      const badgeAsset = isTiered ? `${id}-badge-t${tier}.webp` : `${id}-badge.webp`;
      const backAsset = `${id}-back.webp`;
      const titleMap: Record<string, string> = {};
      titleMap['code'] = '编剧';
      titleMap['plugin'] = '布景';
      titleMap['maintainer'] = '主创';
      titleMap['helper'] = '掌灯';
      titleMap['security'] = '守夜';
      titleMap['tester'] = '试映';
      titleMap['pioneer'] = '启幕';
      titleMap['creator'] = '布景';
      const title = strVal(m, 'name') || strVal(m, 'title') || (titleMap[id] ?? id);
      const sub = strVal(m, 'description') || strVal(m, 'tier_label') || (isTiered ? `Tier ${tier}` : '荣耀勋章');
      const dateStr = strVal(m, 'at') || strVal(m, 'earned_at') || strVal(m, 'date') || '2026-11';
      const isWorn = earned && globalWorn === id;
      if (isWorn && (!out.wornMedalId || out.wornMedalId.length === 0)) {
        out.wornMedalId = id;
      }
      const criteria = strVal(m, 'criteria') || strVal(m, 'rule') || strVal(m, 'condition') || (criteriaDefaults[id] ?? sub);
      const facts: string[] = [];
      const rawFactsVal = m['facts'];
      const rawFactsArr = asArr(rawFactsVal).length > 0 ? asArr(rawFactsVal) : asArr(m['highlights']);
      for (let f = 0; f < rawFactsArr.length; f++) {
        const ft = String(rawFactsArr[f] ?? '').trim();
        if (ft.length > 0 && ft !== '[object Object]') { facts.push(ft); }
      }
      const factsRec = asRec(rawFactsVal);
      if (factsRec) {
        const repos = asArr(factsRec['repositories']);
        for (let rIdx = 0; rIdx < repos.length; rIdx++) {
          const rr = asRec(repos[rIdx]);
          if (!rr) { continue; }
          const repoName = strVal(rr, 'repo') || strVal(rr, 'name');
          const prs = numVal(rr, 'prs', numVal(rr, 'merged_prs', 0));
          const commits = numVal(rr, 'commits', 0);
          if (repoName.length > 0) {
            const parts: string[] = [];
            if (prs > 0) { parts.push(`${prs} PR`); }
            if (commits > 0) { parts.push(`${commits} Commit`); }
            facts.push(parts.length > 0 ? `${repoName} · ${parts.join(' / ')}` : repoName);
          }
        }
        const plugins = asArr(factsRec['plugins']);
        for (let pIdx = 0; pIdx < plugins.length; pIdx++) {
          const pr = asRec(plugins[pIdx]);
          if (!pr) { continue; }
          const pName = strVal(pr, 'name') || strVal(pr, 'id');
          const installs = numVal(pr, 'installs', numVal(pr, 'count', 0));
          if (pName.length > 0) {
            facts.push(installs > 0 ? `${pName} · ${installs} 次安装` : pName);
          }
        }
      }
      const prog = strVal(m, 'progress_text') || strVal(m, 'value_text');
      if (prog.length > 0 && !facts.includes(prog)) { facts.push(`当前进度：${prog}`); }
      if (earned && dateStr.length > 0) { facts.push(`解锁时间：${dateStr.length >= 10 ? dateStr.substring(0, 10) : dateStr}`); }
      if (isTiered) { facts.push(`当前等级：Tier ${tier}`); }

      medals.push({
        id: id,
        title: title,
        subtitle: sub,
        category: strVal(m, 'category', 'community'),
        tier: tier,
        earned: earned,
        earnedDate: dateStr.length >= 10 ? dateStr.substring(0, 10) : dateStr,
        frontAsset: frontAsset,
        backAsset: backAsset,
        badgeAsset: badgeAsset,
        metricLabel: prog || (isTiered ? `T${tier}` : (earned ? '已获得' : '待解锁')),
        worn: isWorn,
        criteria: criteria,
        facts: facts
      });
      if (earned) { out.earnedCount++; }
    }
    out.totalCount = medals.length > 0 ? medals.length : 7;
    out.medals = medals;
    return out;
  }

  /** 按实例和本地账号隔离偏好，不调用不存在的服务端佩戴接口。 */
  async wearCommunityMedal(medalId: string): Promise<boolean> {
    if (this.token.length === 0 || this.userName.length === 0) { return false; }
    const scope = this.accountStorageScope();
    if (scope.length === 0) { return false; }
    const state = await this.fetchCommunityMedals();
    if (scope !== this.accountStorageScope()) { return false; }
    if (medalId.length > 0 && !state.medals.some((medal: MpCommunityMedal) => medal.id === medalId && medal.earned)) {
      return false;
    }
    await NativeHuksStore.shared().saveUsagePreference('mp_worn_medal_v2_' + scope, medalId);
    return true;
  }

  /** 当前真实后端通过 refresh 查询参数强制同步社区资料。 */
  async refreshCommunityMedals(): Promise<MpCommunityState> {
    return this.fetchCommunityMedals(true);
  }

  /** 保留订阅进度原始事实，缺省完成数继续由 total-lack 计算。 */
  private parseSubscribeRecord(r: Record<string, Object> | null): MpSubscribeItem | null {
    if (!r) { return null; }
    const rawSites = asArr(r['sites']);
    const siteIds: number[] = [];
    for (let j = 0; j < rawSites.length; j++) {
      const sid = Number(rawSites[j]);
      if (Number.isFinite(sid) && sid > 0) { siteIds.push(sid); }
    }
    const rawGroups = asArr(r['filter_groups']);
    const groups: string[] = [];
    for (let j = 0; j < rawGroups.length; j++) {
      const g = String(rawGroups[j] ?? '').trim();
      if (g.length > 0) { groups.push(g); }
    }
    const note = asArr(typeof r['note'] === 'string' ? parseJsonSafe(String(r['note'])) : r['note']);
    const priorities = asRec(r['episode_priority']);
    const episodePriority: Record<string, number> = {};
    if (priorities) {
      Object.keys(priorities).forEach((key: string) => {
        const value = Number(priorities[key]);
        if (Number.isFinite(value)) { episodePriority[key] = value; }
      });
    }
    return {
      id: numVal(r, 'id'),
      name: strVal(r, 'name'),
      year: strVal(r, 'year'),
      type: strVal(r, 'type', '电影'),
      season: numVal(r, 'season', 0),
      hasSeason: r['season'] !== undefined && r['season'] !== null && String(r['season']).trim().length > 0,
      totalEpisode: numVal(r, 'total_episode', 0),
      lackEpisode: numVal(r, 'lack_episode', 0),
      state: strVal(r, 'state', 'R'),
      posterUrl: this.resolveImageUrl(strVal(r, 'poster')),
      backdropUrl: this.resolveImageUrl(strVal(r, 'backdrop') || strVal(r, 'poster')),
      vote: numVal(r, 'vote', 0),
      description: strVal(r, 'description'),
      savePath: strVal(r, 'save_path'),
      quality: strVal(r, 'quality'),
      resolution: strVal(r, 'resolution'),
      effect: strVal(r, 'effect'),
      audioQuality: strVal(r, 'audio_quality'),
      audioFormat: strVal(r, 'audio_format'),
      minBitrate: numVal(r, 'min_bitrate', 0),
      minBitDepth: numVal(r, 'min_bit_depth', 0),
      minSampleRate: numVal(r, 'min_sample_rate', 0),
      bestVersion: boolVal(r, 'best_version', false),
      bestVersionFull: boolVal(r, 'best_version_full', false),
      keyword: strVal(r, 'keyword'),
      mediaCategory: strVal(r, 'media_category'),
      startEpisode: numVal(r, 'start_episode', 0),
      episodeGroup: strVal(r, 'episode_group'),
      mediaSource: strVal(r, 'media_source'),
      mediaId: strVal(r, 'media_id'),
      completedEpisode: r['completed_episode'] === undefined || r['completed_episode'] === null ? undefined : numVal(r, 'completed_episode'),
      note: note.map((value: Object) => Number(value)).filter((value: number) => Number.isInteger(value) && value > 0),
      currentPriority: numVal(r, 'current_priority', 0),
      episodePriority: episodePriority,
      downloader: strVal(r, 'downloader'),
      sites: siteIds,
      filterGroups: groups,
      include: strVal(r, 'include'),
      exclude: strVal(r, 'exclude'),
      customWords: strVal(r, 'custom_words'),
      searchImdbid: boolVal(r, 'search_imdbid', false),
      showEditDialog: isEnabledSubscribeFlag(r['show_edit_dialog']),
      interval: numVal(r, 'search_interval', numVal(r, 'interval', 0)),
      date: strVal(r, 'date'),
      lastUpdate: strVal(r, 'last_update'),
      rawJson: JSON.stringify(r)
    };
  }

  /** 读取当前媒体类别的有序选项，兼容按名称索引的旧对象。 */
  async fetchSubscriptionCategories(type: string): Promise<MpSubscribeOption[]> {
    const resp = await this.get(['media', 'category']);
    const root = asRec(parseJsonSafe(resp.body));
    if (resp.status !== 200 || !root || (root['success'] !== undefined && root['success'] !== true)) { return []; }
    const entries = (asRec(root['data']) ?? root)[normalizeMediaTypeForV3(type)];
    const legacy = asRec(entries);
    const values: Object[] = legacy ? Object.keys(legacy) : asArr(entries);
    const options: MpSubscribeOption[] = [];
    const seen = new Set<string>();
    for (const entry of values) {
      if (typeof entry !== 'string') { continue; }
      const name = entry.trim();
      if (!name || seen.has(name)) { continue; }
      seen.add(name);
      options.push({ value: name, label: name });
    }
    return options;
  }

  /** 仅 TMDB 剧集请求分组列表，忽略缺失标识及重复记录。 */
  async fetchSubscriptionEpisodeGroups(item: MpSubscribeItem): Promise<MpSubscribeOption[]> {
    const id = (item.mediaId ?? '').trim();
    if (item.type !== '电视剧' || normalizeMediaSourceCode(item.mediaSource ?? '') !== 'themoviedb' ||
      !/^[1-9][0-9]*$/.test(id)) { return []; }
    const resp = await this.get(['media', 'groups', id]);
    const parsed = parseJsonSafe(resp.body);
    const root = asRec(parsed);
    if (resp.status !== 200 || (root && root['success'] !== undefined && root['success'] !== true)) { return []; }
    const options: MpSubscribeOption[] = [];
    const seen = new Set<string>();
    for (const row of unwrapArray(parsed)) {
      const group = asRec(row);
      if (!group) { continue; }
      const key = group['id'];
      if (typeof key !== 'string' && (typeof key !== 'number' || !Number.isInteger(key))) { continue; }
      const value = String(key).trim();
      if (!value || seen.has(value)) { continue; }
      seen.add(value);
      const name = strVal(group, 'name').trim() || value;
      const seasons = numVal(group, 'group_count');
      const episodes = numVal(group, 'episode_count');
      options.push({ value: value, label: name + '（' + seasons + ' 季 · ' + episodes + ' 集）' });
    }
    return options;
  }

  /** 拉取订阅列表，带 30 秒短 TTL 内存缓存与并发合并（写入变更与登出时失效），供列表、日历及弹窗共用。 */
  async fetchSubscriptions(strictWidget: boolean = false, forceRefresh: boolean = false): Promise<MpSubscribeItem[]> {
    const owner = this.authLifecycleGeneration();
    if (!strictWidget && !forceRefresh) {
      if (
        this.cachedSubscriptions !== null &&
        this.cachedSubscriptions.length > 0 &&
        this.cachedSubscriptionsGen === owner &&
        (Date.now() - this.cachedSubscriptionsAt) < 30_000
      ) {
        return [...this.cachedSubscriptions];
      }
      if (this.subscriptionsInflight !== null && this.subscriptionsInflightGen === owner) {
        return [...(await this.subscriptionsInflight)];
      }
    }
    const task = (async (): Promise<MpSubscribeItem[]> => {
      const resp = await this.get(['subscribe'], {}, true);
      if (strictWidget) {
        requireWidgetResponse(resp, '订阅列表');
        if (!hasArrayPayload(parseJsonSafe(resp.body))) { throw new Error('订阅列表响应格式无效'); }
      } else if (resp.status !== 200) { return []; }
      const arr = unwrapArray(parseJsonSafe(resp.body));
      const out: MpSubscribeItem[] = [];
      for (let i = 0; i < arr.length; i++) {
        const parsed = this.parseSubscribeRecord(asRec(arr[i]));
        if (parsed) { out.push(parsed); }
      }
      if (owner === this.authLifecycleGeneration()) {
        this.cachedSubscriptions = out;
        this.cachedSubscriptionsAt = Date.now();
        this.cachedSubscriptionsGen = owner;
      }
      return out;
    })();
    if (!strictWidget) {
      this.subscriptionsInflight = task;
      this.subscriptionsInflightGen = owner;
    }
    try {
      return await task;
    } finally {
      if (this.subscriptionsInflight === task) {
        this.subscriptionsInflight = null;
        this.subscriptionsInflightGen = -1;
      }
    }
  }

  /** 分页查询订阅列表（服务端筛选、搜索与排序；旧后端返回 404/405/422 时回退至全量接口兼容）。 */
  async fetchSubscriptionsPage(
    page: number = 1,
    count: number = 20,
    mediaType: string = '',
    status: string = 'all',
    keyword: string = '',
    sortBy: string = 'date',
    sortOrder: string = 'desc',
    forceRefresh: boolean = false
  ): Promise<MpSubscribePageResult> {
    const safePage = Math.max(1, Math.floor(page));
    const safeCount = Math.max(1, Math.min(100, Math.floor(count)));
    const q: Record<string, string> = {
      'page': String(safePage),
      'count': String(safeCount),
      'sort_by': sortBy || 'date',
      'sort_order': sortOrder || 'desc'
    };
    const trimmedType = mediaType.trim();
    if (trimmedType.length > 0 && trimmedType !== '全部') {
      q['type'] = trimmedType;
    }
    const trimmedStatus = status.trim();
    if (trimmedStatus.length > 0 && trimmedStatus !== 'all') {
      q['status'] = trimmedStatus;
    }
    const trimmedKeyword = keyword.trim();
    if (trimmedKeyword.length > 0) {
      q['keyword'] = trimmedKeyword;
    }

    const resp = await this.get(['subscribe', 'page'], q, true);
    if (resp.status === 200) {
      const root = unwrapObject(parseJsonSafe(resp.body));
      if (root && Array.isArray(root['items'])) {
        const rawItems = asArr(root['items']);
        const parsedItems: MpSubscribeItem[] = [];
        for (let i = 0; i < rawItems.length; i++) {
          const parsed = this.parseSubscribeRecord(asRec(rawItems[i]));
          if (parsed && MoviePilotRepository.allowsMediaType(parsed.type)) {
            parsedItems.push(parsed);
          }
        }
        const total = Math.max(0, numVal(root, 'total', parsedItems.length));
        const hasMore = root['has_more'] === true || (safePage * safeCount < total);
        const countsRec = asRec(root['type_counts']);
        const typeCounts: MpSubscribeTypeCounts = {
          all: countsRec ? numVal(countsRec, 'all', total) : total,
          movie: countsRec ? numVal(countsRec, 'movie', 0) : 0,
          tv: countsRec ? numVal(countsRec, 'tv', 0) : 0,
          music: countsRec ? numVal(countsRec, 'music', 0) : 0
        };
        return {
          items: parsedItems,
          total: total,
          page: numVal(root, 'page', safePage),
          count: numVal(root, 'count', safeCount),
          hasMore: hasMore,
          typeCounts: typeCounts
        };
      }
    }

    if (resp.status === 404 || resp.status === 405 || resp.status === 422) {
      const all = (await this.fetchSubscriptions(false, forceRefresh || safePage === 1))
        .filter((item: MpSubscribeItem) => MoviePilotRepository.allowsMediaType(item.type));
      const typeCounts: MpSubscribeTypeCounts = {
        all: all.length,
        movie: all.filter((i: MpSubscribeItem) => i.type === '电影').length,
        tv: all.filter((i: MpSubscribeItem) => i.type === '电视剧').length,
        music: all.filter((i: MpSubscribeItem) => i.type === '音乐').length
      };
      const kw = trimmedKeyword.toLowerCase();
      let filtered = all.filter((item: MpSubscribeItem) => {
        if (trimmedType.length > 0 && trimmedType !== '全部' && item.type !== trimmedType) {
          return false;
        }
        if (trimmedStatus === 'enabled' && item.state === 'S') { return false; }
        if (trimmedStatus === 'paused' && item.state !== 'S') { return false; }
        if (trimmedStatus === 'best_version' && !item.bestVersion) { return false; }
        if (kw.length > 0) {
          const hay = `${item.name} ${item.keyword ?? ''} ${item.year} ${item.description}`.toLowerCase();
          if (!hay.includes(kw)) { return false; }
        }
        return true;
      });
      const clientMode = sortBy === 'name' ? 'title' : (sortBy || 'date');
      let customOrderIds: number[] = [];
      if (clientMode === 'custom') {
        const key = trimmedType === '电影' ? 'SubscribeMovieOrder'
          : (trimmedType === '电视剧' ? 'SubscribeTvOrder' : (trimmedType === '音乐' ? 'SubscribeMusicOrder' : ''));
        if (key.length > 0) {
          customOrderIds = await this.fetchUserConfigOrder(key).catch((): number[] => []);
        }
      }
      filtered = this.sortLegacySubscriptions(filtered, clientMode, customOrderIds);
      const start = (safePage - 1) * safeCount;
      const sliced = filtered.slice(start, start + safeCount);
      return {
        items: sliced,
        total: filtered.length,
        page: safePage,
        count: safeCount,
        hasMore: start + sliced.length < filtered.length,
        typeCounts: typeCounts
      };
    }

    throw new Error(`加载订阅列表失败（HTTP ${resp.status}）`);
  }

  /** 旧后端兼容兜底排序（与 SubscribeSort 规则一致，避免为仓库引入额外模块依赖）。 */
  private sortLegacySubscriptions(items: MpSubscribeItem[], mode: string, customOrderIds: number[]): MpSubscribeItem[] {
    const next = items.slice();
    if (next.length < 2) { return next; }
    const rank = new Map<number, number>();
    for (let i = 0; i < customOrderIds.length; i++) {
      if (!rank.has(customOrderIds[i])) { rank.set(customOrderIds[i], i); }
    }
    const ts = (raw?: string): number => {
      const s = (raw ?? '').trim();
      if (!s) { return 0; }
      const parsed = Date.parse(s.replace(' ', 'T'));
      return Number.isNaN(parsed) ? 0 : parsed;
    };
    const byDateDesc = (a: MpSubscribeItem, b: MpSubscribeItem): number => {
      const diff = ts(b.date) - ts(a.date);
      return diff !== 0 ? diff : b.id - a.id;
    };
    const progressOf = (it: MpSubscribeItem): number => {
      const total = Math.max(0, it.totalEpisode);
      if (total <= 0) { return 0; }
      const lack = Math.max(0, Math.min(total, it.lackEpisode));
      return (total - lack) / total;
    };
    next.sort((a: MpSubscribeItem, b: MpSubscribeItem): number => {
      if (mode === 'custom') {
        const ra = rank.has(a.id) ? rank.get(a.id)! : Number.MAX_SAFE_INTEGER;
        const rb = rank.has(b.id) ? rank.get(b.id)! : Number.MAX_SAFE_INTEGER;
        return ra !== rb ? ra - rb : byDateDesc(a, b);
      }
      if (mode === 'last_update') {
        const diff = ts(b.lastUpdate) - ts(a.lastUpdate);
        return diff !== 0 ? diff : byDateDesc(a, b);
      }
      if (mode === 'lack_episode') {
        const diff = Math.max(0, b.lackEpisode) - Math.max(0, a.lackEpisode);
        return diff !== 0 ? diff : byDateDesc(a, b);
      }
      if (mode === 'progress') {
        const diff = progressOf(b) - progressOf(a);
        return diff !== 0 ? diff : byDateDesc(a, b);
      }
      if (mode === 'title') {
        const cmp = a.name.localeCompare(b.name, 'zh-CN');
        return cmp !== 0 ? cmp : b.id - a.id;
      }
      return byDateDesc(a, b);
    });
    return next;
  }

  /** 读取当前用户的订阅自定义排序 ID 列表（`GET /api/v1/user/config/{key}`）。 */
  async fetchUserConfigOrder(configKey: string): Promise<number[]> {
    if (!configKey) { return []; }
    try {
      const resp = await this.get(['user', 'config', configKey], {}, true);
      if (resp.status < 200 || resp.status >= 300) { return []; }
      const root = parseJsonSafe(resp.body);
      const rootRec = asRec(root);
      const dataRec = rootRec ? asRec(rootRec['data']) : null;
      const rawValue: Object | null | undefined = dataRec && dataRec['value'] !== undefined
        ? dataRec['value']
        : (rootRec && rootRec['value'] !== undefined ? rootRec['value'] : root);
      const arr = asArr(rawValue);
      const ids: number[] = [];
      for (let i = 0; i < arr.length; i++) {
        const entry = arr[i];
        if (typeof entry === 'number' && Number.isFinite(entry)) {
          ids.push(Math.floor(entry));
        } else {
          const rec = asRec(entry);
          const id = rec ? numVal(rec, 'id', -1) : -1;
          if (id > 0) { ids.push(id); }
        }
      }
      return ids;
    } catch {
      return [];
    }
  }

  /** 保存当前用户的订阅自定义排序 ID 列表（`POST /api/v1/user/config/{key}`）。 */
  async saveUserConfigOrder(configKey: string, ids: number[]): Promise<boolean> {
    if (!configKey) { return false; }
    const payload: Record<string, number>[] = [];
    for (let i = 0; i < ids.length; i++) {
      payload.push({ 'id': ids[i] });
    }
    const resp = await this.postJson(['user', 'config', configKey], JSON.stringify(payload));
    if (resp.status >= 200 && resp.status < 300) {
      this.invalidateSubscriptionsCache();
      return true;
    }
    return false;
  }

  /** 按订阅 ID 拉取单条订阅完整规则（`GET /api/v1/subscribe/{id}`）。 */
  async fetchSubscriptionDetail(subId: number): Promise<MpSubscribeItem | null> {
    if (!Number.isInteger(subId) || subId <= 0) { return null; }
    try {
      const resp = await this.get(['subscribe', String(subId)]);
      if (resp.status < 200 || resp.status >= 300) { return null; }
      const root = asRec(parseJsonSafe(resp.body));
      if (!root || (root['success'] !== undefined && root['success'] !== true)) { return null; }
      const record = root['data'] === undefined ? root : asRec(root['data']);
      if (!record || record['id'] !== subId || typeof record['name'] !== 'string' ||
        typeof record['type'] !== 'string' || !strVal(record, 'type').trim() || !strVal(record, 'name').trim()) { return null; }
      return this.parseSubscribeRecord(record);
    } catch {
      // 订阅已经创建。详情暂不可用时保留创建结果，禁止用空规则回写。
      return null;
    }
  }

  /** 查询默认订阅配置中是否开启「订阅时弹出更多规则编辑框」（对齐 Web `show_edit_dialog`）。 */
  async shouldShowEditDialogOnSubscribe(mediaType: string): Promise<boolean> {
    const key = defaultSubscribeConfigKey(mediaType);
    if (key.length === 0) { return false; }
    try {
      const resp = await this.get(['system', 'setting', 'public', key]);
      if (resp.status < 200 || resp.status >= 300) { return false; }
      return shouldShowEditDialogFromSettingPayload(parseJsonSafe(resp.body));
    } catch {
      return false;
    }
  }

  /** 读取指定媒体类型（电影 / 电视剧 / 音乐）的全局默认订阅规则配置。 */
  async fetchDefaultSubscribeConfig(mediaType: string): Promise<MpSubscribeItem> {
    const canonical = normalizeMediaTypeForV3(mediaType);
    const key = defaultSubscribeConfigKey(canonical) || 'DefaultMovieSubscribeConfig';
    const resp = await this.get(['system', 'setting', 'public', key]);
    const dataRec = this.requireSettingsObject(resp, '读取默认订阅规则失败');
    if (dataRec['value'] === undefined) { throw new Error('默认订阅规则响应缺少配置值'); }
    const valRec: Record<string, Object> | null = dataRec['value'] === null ? {} : asRec(dataRec['value']);
    if (!valRec) { throw new Error('默认订阅规则配置格式无效'); }
    for (const field of ['sites', 'filter_groups']) {
      const value = valRec[field];
      if (value !== undefined && value !== null && !Array.isArray(value)) { throw new Error('默认订阅规则配置格式无效'); }
      for (const member of asArr(value)) {
        if (field === 'sites' ? (typeof member !== 'number' || !Number.isSafeInteger(member) || member <= 0) : typeof member !== 'string') {
          throw new Error('默认订阅规则配置格式无效');
        }
      }
    }
    for (const field of ['quality', 'resolution', 'effect', 'downloader', 'save_path', 'include', 'exclude', 'audio_quality', 'audio_format']) {
      if (valRec[field] !== undefined && valRec[field] !== null && typeof valRec[field] !== 'string') { throw new Error('默认订阅规则配置格式无效'); }
    }
    for (const field of ['best_version', 'best_version_full', 'search_imdbid', 'show_edit_dialog']) {
      const value = valRec[field];
      if (value === undefined || value === null || typeof value === 'boolean') { continue; }
      // 旧客户端既写整数也写字符串，未知值禁止降格成关闭后保存。
      if ((typeof value !== 'string' && typeof value !== 'number') ||
        !['0', '1', 'false', 'true'].includes(String(value).trim().toLowerCase())) {
        throw new Error('默认订阅规则配置格式无效');
      }
      valRec[field] = isEnabledSubscribeFlag(value);
    }
    for (const field of ['search_interval', 'min_bitrate', 'min_bit_depth', 'min_sample_rate']) {
      if (valRec[field] !== undefined && valRec[field] !== null && (typeof valRec[field] !== 'number' || !Number.isFinite(valRec[field] as number))) {
        throw new Error('默认订阅规则配置格式无效');
      }
    }
    const merged: Record<string, Object> = {};
    if (valRec) {
      const keys = Object.keys(valRec);
      for (let i = 0; i < keys.length; i++) {
        merged[keys[i]] = valRec[keys[i]];
      }
    }
    merged['name'] = canonical;
    merged['type'] = canonical;
    const parsed = this.parseSubscribeRecord(merged);
    if (parsed) {
      parsed.id = 0;
      parsed.name = canonical;
      parsed.type = canonical;
      parsed.rawJson = JSON.stringify(valRec);
      return parsed;
    }
    throw new Error('默认订阅规则配置格式无效');
  }

  /** 保存指定媒体类型（电影 / 电视剧 / 音乐）的全局默认订阅规则。 */
  async saveDefaultSubscribeConfig(mediaType: string, item: MpSubscribeItem): Promise<MpOperationOutcome> {
    const canonical = normalizeMediaTypeForV3(mediaType);
    const key = defaultSubscribeConfigKey(canonical);
    if (key.length === 0) {
      return { ok: false, message: '不支持的媒体类型' };
    }
    const payload: Record<string, Object | null> = {
      'type': canonical,
      'sites': item.sites ?? [],
      'filter_groups': item.filterGroups ?? [],
      'best_version': Boolean(item.bestVersion),
      'best_version_full': Boolean(item.bestVersion && item.bestVersionFull),
      'search_imdbid': Boolean(item.searchImdbid),
      'show_edit_dialog': Boolean(item.showEditDialog),
      'downloader': (item.downloader ?? '').trim(),
      'save_path': (item.savePath ?? '').trim().length > 0 ? (item.savePath ?? '').trim() : null,
      'search_interval': (item.interval ?? 0) > 0 ? (item.interval ?? 0) : null,
      'include': (item.include ?? '').trim(),
      'exclude': (item.exclude ?? '').trim()
    };
    const original = asRec(parseJsonSafe(item.rawJson ?? ''));
    if (original) {
      for (const field of Object.keys(original)) {
        if (payload[field] === undefined) { payload[field] = original[field]; }
      }
    }
    if (canonical === '音乐') {
      payload['audio_quality'] = (item.audioQuality ?? '').trim().length > 0 ? (item.audioQuality ?? '').trim() : null;
      payload['audio_format'] = (item.audioFormat ?? '').trim().length > 0 ? (item.audioFormat ?? '').trim() : null;
      payload['min_bitrate'] = (item.minBitrate ?? 0) > 0 ? (item.minBitrate ?? 0) : null;
      payload['min_bit_depth'] = (item.minBitDepth ?? 0) > 0 ? (item.minBitDepth ?? 0) : null;
      payload['min_sample_rate'] = (item.minSampleRate ?? 0) > 0 ? (item.minSampleRate ?? 0) : null;
    } else {
      payload['quality'] = MoviePilotRepository.normalizeSubscribeFilterOption('quality', item.quality ?? '');
      payload['resolution'] = MoviePilotRepository.normalizeSubscribeFilterOption('resolution', item.resolution ?? '');
      payload['effect'] = MoviePilotRepository.normalizeSubscribeFilterOption('effect', item.effect ?? '');
    }
    const resp = await this.postJson(['system', 'setting', key], JSON.stringify(payload));
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = this.settingsWriteSucceeded(resp);
    const msg = strVal(rec, 'message') || (ok ? `${canonical}默认订阅规则已保存` : `保存默认订阅规则失败（HTTP ${resp.status}）`);
    return { ok: ok, message: msg };
  }

  /** 会话内共享排期查询与并发槽。 */
  private subscribeAirSchedules: SubscribeAirScheduleCache | null = null;

  /** 首次需要排期时创建，避免其它业务初始化订阅专用状态。 */
  private airScheduleStore(): SubscribeAirScheduleCache {
    if (this.subscribeAirSchedules === null) { this.subscribeAirSchedules = new SubscribeAirScheduleCache(); }
    return this.subscribeAirSchedules;
  }

  /** 手动刷新时清空排期，旧回执不能再次填入缓存。 */
  invalidateSubscribeAirSchedules(): void { this.subscribeAirSchedules?.invalidate(); }

  /** 排期键按实例、认证代次与媒体身份隔离，不包含随进度变化的目标集。 */
  private subscribeAirScheduleKey(sub: MpSubscribeItem): string {
    return JSON.stringify([this.baseUrl, this.nativePasskeySessionGeneration, sub.mediaSource ?? '', sub.mediaId ?? '',
      sub.type, sub.season, sub.episodeGroup ?? '']);
  }

  /** 读取已有排期，不发请求。 */
  cachedSubscribeAirSchedule(sub: MpSubscribeItem): SubscribeAirSnapshot | null {
    return this.airScheduleStore().cached(this.subscribeAirScheduleKey(sub));
  }

  /** 电影查上映日期；其它来源的剧集先换取 TMDB 身份，再按季和剧集组读取分集日期。 */
  async fetchSubscribeAirSchedule(sub: MpSubscribeItem): Promise<SubscribeAirSnapshot | null> {
    if (!sub.mediaId || !sub.mediaSource || (sub.type !== '电影' && sub.type !== '电视剧')) { return null; }
    if (sub.type === '电视剧' && (sub.hasSeason === false || sub.season < 0)) { return null; }
    const key = this.subscribeAirScheduleKey(sub);
    return this.airScheduleStore().load(key, async (): Promise<SubscribeAirSnapshot | null> => {
      if (this.subscribeAirScheduleKey(sub) !== key) { return null; }
      let tmdbId = stripKnownMediaPrefix(sub.mediaId ?? '');
      const normalizedSource = (sub.mediaSource ?? '').trim().toLowerCase();
      if (sub.type === '电影' || (normalizedSource !== 'themoviedb' && normalizedSource !== 'tmdb')) {
        const response = await this.get(['media', sub.mediaId ?? ''], { 'media_source': sub.mediaSource ?? '', 'type_name': sub.type });
        if (response.status !== 200 || this.subscribeAirScheduleKey(sub) !== key) { return null; }
        const media = unwrapObject(parseJsonSafe(response.body));
        if (!media) { return null; }
        if (sub.type === '电影') { return { releaseDate: strVal(media, 'release_date'), episodeAirDates: {} }; }
        tmdbId = strVal(media, 'tmdb_id');
      }
      if (!tmdbId || this.subscribeAirScheduleKey(sub) !== key) { return null; }
      const query: Record<string, string> = {};
      if (sub.episodeGroup) { query['episode_group'] = sub.episodeGroup; }
      const response = await this.get(['tmdb', tmdbId, String(sub.season)], query);
      if (response.status !== 200 || this.subscribeAirScheduleKey(sub) !== key) { return null; }
      const episodes = unwrapArray(parseJsonSafe(response.body));
      const dates: Record<string, string> = {};
      for (let i = 0; i < episodes.length; i++) {
        const episode = asRec(episodes[i]);
        if (!episode) { continue; }
        const number = numVal(episode, 'episode_number');
        if (number > 0) { dates[String(number)] = strVal(episode, 'air_date'); }
      }
      return { episodeAirDates: dates };
    });
  }

  /**
   * 拉取订阅关联下载与媒体库文件详情（`GET /api/v1/subscribe/files/{subscribe_id}`）。
   */
  async fetchSubscribeFiles(subscribeId: number): Promise<MpSubscribeFilesInfo | null> {
    if (!Number.isFinite(subscribeId) || subscribeId <= 0) { return null; }
    const resp = await this.get(['subscribe', 'files', String(Math.round(subscribeId))]);
    if (resp.status !== 200) { return null; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    if (!root) { return null; }
    const sub = this.parseSubscribeRecord(asRec(root['subscribe']));
    const episodesDict = asRec(root['episodes']);
    const episodes: MpSubscribeEpisodeFiles[] = [];
    if (episodesDict) {
      const keys = Object.keys(episodesDict);
      keys.sort((a: string, b: string) => {
        const na = Number(a);
        const nb = Number(b);
        if (Number.isFinite(na) && Number.isFinite(nb)) { return na - nb; }
        return a.localeCompare(b);
      });
      for (let i = 0; i < keys.length; i++) {
        const key = keys[i];
        const epRec = asRec(episodesDict[key]);
        if (!epRec) { continue; }
        const epNum = Number.isFinite(Number(key)) ? Math.round(Number(key)) : i;
        const dlRaw: Object[] = MoviePilotRepository.isResourceSearchEnabled() ? asArr(epRec['download']) : [];
        const downloads: MpSubscribeDownloadFile[] = [];
        for (let d = 0; d < dlRaw.length; d++) {
          const dr = asRec(dlRaw[d]);
          if (!dr) { continue; }
          downloads.push({
            torrentTitle: strVal(dr, 'torrent_title'),
            siteName: strVal(dr, 'site_name'),
            downloader: strVal(dr, 'downloader'),
            hash: strVal(dr, 'hash'),
            filePath: strVal(dr, 'file_path')
          });
        }
        const libRaw = asArr(epRec['library']);
        const libraries: MpSubscribeLibraryFile[] = [];
        for (let l = 0; l < libRaw.length; l++) {
          const lr = asRec(libRaw[l]);
          if (!lr) { continue; }
          libraries.push({
            storage: strVal(lr, 'storage', 'local'),
            filePath: strVal(lr, 'file_path'),
            server: strVal(lr, 'server'),
            serverType: strVal(lr, 'server_type'),
            itemId: strVal(lr, 'itemid') || strVal(lr, 'item_id')
          });
        }
        episodes.push({
          episodeKey: key,
          episodeNumber: epNum,
          title: strVal(epRec, 'title', epNum === 0 ? (sub ? sub.name : '正片') : `第 ${epNum} 集`),
          description: strVal(epRec, 'description'),
          backdropUrl: this.resolveImageUrl(strVal(epRec, 'backdrop')),
          downloads: downloads,
          libraries: libraries
        });
      }
    }
    let downloadedCount = 0;
    let libraryCount = 0;
    for (let i = 0; i < episodes.length; i++) {
      const hasDl = episodes[i].downloads.length > 0;
      const hasLib = episodes[i].libraries.length > 0;
      if (hasDl || hasLib) { downloadedCount++; }
      if (hasLib) { libraryCount++; }
    }
    const totalCount = episodes.length > 0
      ? episodes.length
      : (sub && sub.totalEpisode > 0 ? sub.totalEpisode : (sub ? 1 : 0));
    let missingCount = Math.max(0, totalCount - libraryCount);
    if (episodes.length === 0 && totalCount > 0) {
      missingCount = sub && sub.lackEpisode > 0 ? sub.lackEpisode : totalCount;
    }
    return {
      subscribe: sub,
      episodes: episodes,
      totalCount: totalCount,
      downloadedCount: downloadedCount,
      libraryCount: libraryCount,
      missingCount: missingCount
    };
  }

  /** 将单条订阅更新为指定运行状态（`R` 启用 / `S` 暂停）。 */
  async updateSubscribeStatus(subId: number, state: string): Promise<boolean> {
    const q: Record<string, string> = {};
    q['state'] = state;
    const resp = await this.putJsonQuery(['subscribe', 'status', String(subId)], q, '{}');
    if (resp.status >= 200 && resp.status < 300) {
      this.invalidateSubscriptionsCache();
      return true;
    }
    return false;
  }

  /** 切换订阅启用/暂停状态（严格使用 V3 `PUT /api/v1/subscribe/status/{id}?state=R|S`）。 */
  async toggleSubscribeStatus(sub: MpSubscribeItem): Promise<boolean> {
    const next = sub.state === 'S' ? 'R' : 'S';
    return this.updateSubscribeStatus(sub.id, next);
  }

  async toggleSubscribeState(sub: MpSubscribeItem): Promise<boolean> {
    return this.toggleSubscribeStatus(sub);
  }

  /** 触发单条订阅立即搜索（对齐 Web `POST /api/v1/subscribe/search/{id}`）。 */
  async searchSubscription(subId: number, subName: string): Promise<MpSubscribeMutationResult> {
    if (!MoviePilotRepository.isResourceSearchEnabled()) { return { ok: false, message: '当前操作不可用', id: subId }; }
    const resp = await this.postJson(['subscribe', 'search', String(subId)], '{}');
    const root = parseJsonSafe(resp.body);
    const rec = asRec(root);
    if (resp.status < 200 || resp.status >= 300 || (rec && rec['success'] === false)) {
      const errMsg = rec ? (strVal(rec, 'message') || strVal(rec, 'detail')) : '';
      return {
        ok: false,
        message: errMsg.length > 0 ? errMsg : '触发订阅搜索失败，请稍后重试',
        id: subId
      };
    }
    const dataRec = rec ? asRec(rec['data']) : null;
    const queuedCount = dataRec && dataRec['queued_count'] !== undefined ? numVal(dataRec, 'queued_count', -1) : -1;
    const ongoingCount = dataRec ? numVal(dataRec, 'ongoing_count', 0) : 0;
    const alreadyRunning = queuedCount === 0 && ongoingCount > 0;
    const displayName = subName.trim().length > 0 ? subName.trim() : `订阅 #${subId}`;
    return {
      ok: true,
      message: alreadyRunning
        ? `${displayName} 已经在搜索中，请稍候`
        : `${displayName} 已安排搜索，很快开始`,
      id: subId
    };
  }

  /** 分页读取本地日期窗口 [start, end)，保留电影和分集，以及详情跳转所需的订阅身份。 */
  async fetchSubscribeCalendar(start: string, end: string): Promise<MpCalendarEpisodeItem[]> {
    const owner = this.authLifecycleGeneration();
    // 旧版日历摘要可能没有来源标识，使用同一账号的订阅列表补足。
    const subscriptions = await this.fetchSubscriptions().catch((): MpSubscribeItem[] => []);
    const byId = new Map<number, MpSubscribeItem>();
    subscriptions.forEach((subscription: MpSubscribeItem) => { byId.set(subscription.id, subscription); });
    const out: MpCalendarEpisodeItem[] = [];
    let page = 1;
    let consumed = 0;
    while (true) {
      if (owner !== this.authLifecycleGeneration()) { throw new Error('日历所属会话已变更'); }
      const query: Record<string, string> = {
        'start': start, 'end': end, 'page': String(page), 'count': '200'
      };
      const resp = await this.get(['subscribe', 'calendar'], query);
      if (owner !== this.authLifecycleGeneration()) { throw new Error('日历所属会话已变更'); }
      if (resp.status !== 200) { throw new Error(`加载日历失败（HTTP ${resp.status}）`); }
      const root = unwrapObject(parseJsonSafe(resp.body));
      const total = root?.['total'];
      if (!root || !Array.isArray(root['items']) || typeof total !== 'number' || !Number.isSafeInteger(total) || total < 0) {
        throw new Error('日历响应格式无效');
      }
      const events = asArr(root['items']);
      for (const value of events) {
        const event = asRec(value);
        const summary = this.parseSubscribeRecord(event ? asRec(event['subscribe']) : null);
        const date = strVal(event, 'date');
        if (!summary || date < start || date >= end) { continue; }
        const subscription = byId.get(summary.id) ?? summary;
        const episodes = event ? asArr(event['episodes']) : [];
        const count = Math.max(1, episodes.length);
        for (let j = 0; j < count; j++) {
          const ep = j < episodes.length ? asRec(episodes[j]) : null;
          const episodeNumber = numVal(ep, 'episode_number', 0);
          out.push({
            id: `${summary.id}_${date}_${episodeNumber}`, subscription,
            airDate: date, episodeNumber, episodeTitle: strVal(ep, 'name')
          });
        }
      }
      consumed += events.length;
      if (events.length === 0 || consumed >= total) { break; }
      page++;
    }
    return out;
  }

  /** 拉取单站点真实图标（`GET /api/v1/site/icon/{id}`，支持 base64 dataURI 或远程 URL），带并发去重与负结果缓存。 */
  async fetchSiteIcon(siteId: number): Promise<string> {
    if (siteId <= 0) { return ''; }
    const owner = this.settingsSessionGeneration();
    const cached = this.siteIconCache.get(siteId);
    if (cached !== undefined) { return cached; }
    const pending = this.siteIconInflight.get(siteId);
    if (pending) { return pending; }
    const task = (async (): Promise<string> => {
      try {
        const resp = await this.get(['site', 'icon', String(siteId)]);
        if (resp.status === 200) {
          const root = unwrapObject(parseJsonSafe(resp.body));
          const rawIcon = root ? strVal(root, 'icon') : '';
          let resolved = '';
          if (rawIcon.startsWith('data:image/')) {
            resolved = rawIcon;
          } else if (rawIcon.length > 0) {
            resolved = this.resolveImageUrl(rawIcon);
          }
          if (owner !== this.settingsSessionGeneration()) { return ''; }
          this.siteIconCache.set(siteId, resolved);
          return resolved;
        }
      } catch {
        // ignore icon fetch failure
      }
      if (owner === this.settingsSessionGeneration()) { this.siteIconCache.set(siteId, ''); }
      return '';
    })();
    this.siteIconInflight.set(siteId, task);
    try {
      return await task;
    } finally {
      if (this.siteIconInflight.get(siteId) === task) {
        this.siteIconInflight.delete(siteId);
      }
    }
  }

  /** 订阅音乐时按服务端返回的可用范围展示站点；非管理视图默认跳过 24 路图标预取，计数调用方可同步跳过用户流量查询。 */
  async fetchSites(
    musicSubscription: boolean = false,
    manager?: number,
    includeIcons: boolean = manager !== undefined,
    includeUserData: boolean = true
  ): Promise<MpSiteItem[]> {
    if (manager === undefined && !MoviePilotRepository.isResourceSearchEnabled()) { return []; }
    if (manager !== undefined && !this.canManageSites(manager)) { throw new Error('当前会话不可读取站点'); }
    const query: Record<string, string> = {};
    if (musicSubscription) { query['media_type'] = 'music'; }
    const emptyUserDataResp: NativeHttpResponse = { status: 200, body: '[]' };
    const resps = await Promise.all([
      this.get(musicSubscription ? ['site', 'rss'] : ['site'], query, !musicSubscription),
      includeUserData ? this.get(['site', 'userdata', 'latest']) : Promise.resolve<NativeHttpResponse>(emptyUserDataResp)
    ]);
    const list = parseJsonSafe(resps[0].body);
    const ok = asRec(list)?.['success'];
    if (manager !== undefined && (!this.canManageSites(manager) || resps[0].status !== 200 ||
      !hasArrayPayload(list) || (ok !== undefined && ok !== true))) { throw new Error('读取站点列表失败'); }
    const sitesArr = unwrapArray(list);
    if (manager !== undefined) {
      const ids = new Set<number>();
      for (const item of sitesArr) {
        const row = asRec(item);
        const id = row?.['id'];
        if (!row || typeof id !== 'number' || !Number.isSafeInteger(id) || id <= 0 || ids.has(id) || typeof row['name'] !== 'string') {
          throw new Error('站点列表包含无效或重复记录');
        }
        ids.add(id);
      }
    }
    const dataArr = includeUserData ? unwrapArray(parseJsonSafe(resps[1].body)) : [];
    const dataByDomain: Map<string, Record<string, Object>> = new Map<string, Record<string, Object>>();
    for (let i = 0; i < dataArr.length; i++) {
      const u = asRec(dataArr[i]);
      if (u) {
        const dom = strVal(u, 'domain').toLowerCase();
        if (dom.length > 0) { dataByDomain.set(dom, u); }
      }
    }
    const out: MpSiteItem[] = [];
    for (let i = 0; i < sitesArr.length; i++) {
      const r = asRec(sitesArr[i]);
      if (!r) { continue; }
      const sid = numVal(r, 'id');
      const domain = strVal(r, 'domain');
      const ud = dataByDomain.get(domain.toLowerCase()) ?? null;
      out.push({
        id: sid,
        name: strVal(r, 'name'),
        domain: domain,
        url: strVal(r, 'url'),
        isActive: boolVal(r, 'is_active', true),
        uploadBytes: numVal(ud, 'upload', 0),
        downloadBytes: numVal(ud, 'download', 0),
        ratio: numVal(ud, 'ratio', 0),
        seeding: numVal(ud, 'seeding', 0),
        seedingSizeBytes: numVal(ud, 'seeding_size', 0),
        bonus: numVal(ud, 'bonus', 0),
        iconDataUri: this.siteIconCache.get(sid) ?? '',
        priority: numVal(r, 'pri', 0),
        proxy: r['proxy'] === 1 || r['proxy'] === true,
        render: r['render'] === 1 || r['render'] === true
      });
    }
    if (includeIcons) {
      // 并发预取前 24 个站点的真实图标
      const iconTargets = out.slice(0, 24);
      await Promise.all(iconTargets.map(async (s: MpSiteItem) => {
        if (!s.iconDataUri && s.id > 0) {
          s.iconDataUri = await this.fetchSiteIcon(s.id);
        }
      }));
    }
    return out;
  }

  /** 解析单条站点资源上下文（完整保留 9 维元数据供 Rust 筛选与分组引擎消费）。 */
  private parseResourceRecord(r: Record<string, Object>): MpResourceItem {
    const ti = asRec(r['torrent_info']) ?? r;
    const mi = asRec(r['meta_info']);
    const rawLabels = asArr(ti['labels']);
    const labels: string[] = [];
    for (let k = 0; k < rawLabels.length; k++) {
      const lbl = String(rawLabels[k] ?? '').trim();
      if (lbl.length > 0 && lbl !== 'null') {
        labels.push(lbl);
      }
    }
    return {
      title: strVal(ti, 'title') || strVal(r, 'title'),
      description: strVal(ti, 'description'),
      siteName: strVal(ti, 'site_name', '未知站点'),
      sizeBytes: Math.round(numVal(ti, 'size', 0)),
      seeders: Math.round(numVal(ti, 'seeders', 0)),
      peers: Math.round(numVal(ti, 'peers', 0)),
      resolution: strVal(mi, 'resource_pix') || strVal(ti, 'resource_pix'),
      resourceType: strVal(mi, 'resource_type') || strVal(ti, 'resource_type'),
      videoEncode: strVal(mi, 'video_encode') || strVal(ti, 'video_encode'),
      volumeFactor: strVal(ti, 'volume_factor'),
      enclosure: strVal(ti, 'enclosure'),
      pageUrl: strVal(ti, 'page_url'),
      siteId: Math.round(numVal(ti, 'site', 0)),
      pubdate: strVal(ti, 'pubdate'),
      edition: strVal(mi, 'edition') || strVal(ti, 'edition'),
      audioEncode: strVal(mi, 'audio_encode') || strVal(ti, 'audio_encode'),
      resourceTeam: strVal(mi, 'resource_team') || strVal(ti, 'resource_team'),
      seasonEpisode: strVal(mi, 'season_episode'),
      labels: labels,
      downloadVolumeFactor: numVal(ti, 'downloadvolumefactor', -1),
      uploadVolumeFactor: numVal(ti, 'uploadvolumefactor', -1),
      rawJson: JSON.stringify(r)
    };
  }

  /** 仅对当前允许站点访问的会话读取历史结果。 */
  async fetchCachedResources(): Promise<MpResourceItem[]> {
    if (!MoviePilotRepository.isResourceSearchEnabled()) { return []; }
    const resp = await this.get(['search', 'last']);
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpResourceItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      out.push(this.parseResourceRecord(r));
    }
    return out;
  }

  /** 拉取下载任务；卡片严格模式区分真实空列表与 HTTP 或格式失败。 */
  async fetchDownloads(strictWidget: boolean = false): Promise<MpDownloadTask[]> {
    if (!MoviePilotRepository.isResourceSearchEnabled()) { return []; }
    const resp = await this.get(['download'], {}, true);
    if (strictWidget) {
      requireWidgetResponse(resp, '下载任务');
      if (!hasArrayPayload(parseJsonSafe(resp.body))) { throw new Error('下载任务响应格式无效'); }
    } else if (resp.status !== 200) { return []; }
    const arr = this.downloadRows(resp);
    const out: MpDownloadTask[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      out.push({
        hash: strVal(r, 'hash'),
        title: strVal(r, 'title') || strVal(r, 'name'),
        name: strVal(r, 'name'),
        state: strVal(r, 'state', 'downloading'),
        progress: numVal(r, 'progress', 0),
        sizeBytes: Math.round(numVal(r, 'size', 0)),
        dlspeed: strVal(r, 'dlspeed', '0 B/s'),
        upspeed: strVal(r, 'upspeed', '0 B/s'),
        leftTime: strVal(r, 'left_time'),
        downloader: strVal(r, 'downloader')
      });
    }
    return out;
  }

  /** 浏览指定存储目录，并将不可读取的响应与合法空目录区分。 */
  async fetchStorageFiles(storage: string = 'local', path: string = '/', directory?: MpStorageFile): Promise<MpStorageFile[]> {
    const reqObj: Record<string, string> = {};
    reqObj['storage'] = storage;
    reqObj['type'] = 'dir';
    reqObj['path'] = path;
    reqObj['name'] = '';
    const payload = directory ? stringifyStorageRequest(storageFileRequestItem(directory, storage)) : JSON.stringify(reqObj);
    const resp = await this.postJson(['storage', 'list'], payload);
    const parsed = parseStorageJson(resp.body);
    if (resp.status !== 200 || !hasArrayPayload(parsed) || asRec(parsed)?.['success'] === false) {
      throw new Error('读取目录失败');
    }
    const arr = unwrapArray(parsed);
    const out: MpStorageFile[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      out.push({
        name: strVal(r, 'name'),
        path: strVal(r, 'path'),
        type: strVal(r, 'type', 'file'),
        sizeBytes: Math.round(numVal(r, 'size', 0)),
        modifyTime: numVal(r, 'modify_time', 0),
        extension: strVal(r, 'extension'),
        storage: storage,
        fileId: strVal(r, 'fileid'),
        parentFileId: strVal(r, 'parent_fileid'),
        basename: strVal(r, 'basename'),
        rawJson: StorageJSON.stringify(r)
      });
    }
    return out;
  }

  /** 重命名存储文件或目录（`POST /api/v1/storage/rename`）。 */
  async renameStorageItem(
    file: MpStorageFile,
    newName: string,
    recursive: boolean = false,
    sourceStorage: string = ''
  ): Promise<MpStorageActionResult> {
    const clean = newName.trim();
    if (clean.length === 0) { return { ok: false, message: '新名称不能为空' }; }
    if (clean.indexOf('/') >= 0 || clean.indexOf('\\') >= 0) {
      return { ok: false, message: '名称不能包含路径分隔符' };
    }
    const reference = sourceStorage.length > 0 ? sourceStorage : (file.storage || 'local');
    const query: Record<string, string> = {};
    query['new_name'] = clean;
    if (recursive) { query['recursive'] = 'true'; }
    const payload = stringifyStorageRequest(storageFileRequestItem(file, reference));
    const resp = await this.postJsonQuery(['storage', 'rename'], query, payload);
    const root = asRec(parseJsonSafe(resp.body));
    const ok = root ? boolVal(root, 'success', resp.status >= 200 && resp.status < 300)
      : (resp.status >= 200 && resp.status < 300);
    const rawMsg = root ? strVal(root, 'message') : '';
    return {
      ok,
      message: rawMsg.length > 0 ? rawMsg : (ok ? `已重命名为「${clean}」` : `重命名失败（HTTP ${resp.status}）`)
    };
  }

  /** 在指定目录创建子文件夹（`POST /api/v1/storage/mkdir`）。 */
  async createStorageFolder(
    directory: MpStorageFile,
    name: string,
    sourceStorage: string = ''
  ): Promise<MpStorageActionResult> {
    const clean = name.trim();
    if (clean.length === 0) { return { ok: false, message: '文件夹名称不能为空' }; }
    if (clean.indexOf('/') >= 0 || clean.indexOf('\\') >= 0) {
      return { ok: false, message: '名称不能包含路径分隔符' };
    }
    const reference = sourceStorage.length > 0 ? sourceStorage : (directory.storage || 'local');
    const payload = stringifyStorageRequest(storageFileRequestItem(directory, reference));
    const query: Record<string, string> = {};
    query['name'] = clean;
    const resp = await this.postJsonQuery(['storage', 'mkdir'], query, payload);
    const root = asRec(parseJsonSafe(resp.body));
    const ok = root ? boolVal(root, 'success', resp.status >= 200 && resp.status < 300)
      : (resp.status >= 200 && resp.status < 300);
    const rawMsg = root ? strVal(root, 'message') : '';
    return {
      ok,
      message: rawMsg.length > 0 ? rawMsg : (ok ? `已创建文件夹「${clean}」` : `创建文件夹失败（HTTP ${resp.status}）`)
    };
  }

  /** 删除存储文件或目录（`POST /api/v1/storage/delete`）。 */
  async deleteStorageItem(
    file: MpStorageFile,
    sourceStorage: string = ''
  ): Promise<MpStorageActionResult> {
    const reference = sourceStorage.length > 0 ? sourceStorage : (file.storage || 'local');
    const payload = stringifyStorageRequest(storageFileRequestItem(file, reference));
    const resp = await this.postJson(['storage', 'delete'], payload);
    const root = asRec(parseJsonSafe(resp.body));
    const ok = root ? boolVal(root, 'success', resp.status >= 200 && resp.status < 300)
      : (resp.status >= 200 && resp.status < 300);
    const rawMsg = root ? strVal(root, 'message') : '';
    return {
      ok,
      message: rawMsg.length > 0 ? rawMsg : (ok ? `已删除「${file.name}」` : `删除失败（HTTP ${resp.status}）`)
    };
  }

  /** 识别存储路径对应的媒体身份（`GET /api/v1/media/recognize_file`）。 */
  async recognizeStoragePath(path: string): Promise<MpStorageRecognizeResult | null> {
    const cleaned = path.trim();
    if (cleaned.length === 0) { return null; }
    const query: Record<string, string> = {};
    query['path'] = cleaned;
    const resp = await this.get(['media', 'recognize_file'], query);
    if (resp.status < 200 || resp.status >= 300) { return null; }
    // 统一响应封装为 `{success, message, data}`，识别实体位于 `data` 内。
    const root = unwrapObject(parseJsonSafe(resp.body));
    if (!root) { return null; }
    const metaRaw: Object | undefined = root['meta_info'];
    const mediaRaw: Object | undefined = root['media_info'];
    const meta = asRec(metaRaw);
    const media = asRec(mediaRaw);
    const title = strVal(media, 'title') || strVal(media, 'name') || strVal(meta, 'name') || strVal(meta, 'title');
    if (title.length === 0) { return null; }

    /** 季集数字不足两位时补零，保持识别结果的规范显示。 */
    const pad2 = (value: number): string => {
      const text = String(Math.round(value));
      return text.length >= 2 ? text : `0${text}`;
    };
    const beginSeason = numVal(meta, 'begin_season', -1);
    const beginEpisode = numVal(meta, 'begin_episode', -1);
    const endEpisode = numVal(meta, 'end_episode', -1);
    let itemEpisode = '';
    if (beginSeason >= 0 && beginEpisode >= 0) {
      itemEpisode = `S${pad2(beginSeason)}E${pad2(beginEpisode)}`;
      if (endEpisode > beginEpisode) { itemEpisode += `-E${pad2(endEpisode)}`; }
    } else {
      itemEpisode = strVal(meta, 'season_episode');
    }

    const seasonsRec: Object | undefined = media ? media['seasons'] : undefined;
    const seasons = asRec(seasonsRec);
    let seasonsEpisodes = 0;
    let seasonsCount = 0;
    if (seasons) {
      const keys = Object.keys(seasons);
      seasonsCount = keys.length;
      for (let i = 0; i < keys.length; i++) {
        const list = seasons[keys[i]];
        if (Array.isArray(list)) { seasonsEpisodes += (list as Object[]).length; }
      }
    }
    const episodeCount = numVal(media, 'number_of_episodes', 0) > 0
      ? Math.round(numVal(media, 'number_of_episodes', 0)) : seasonsEpisodes;
    const seasonCount = numVal(media, 'number_of_seasons', 0) > 0
      ? Math.round(numVal(media, 'number_of_seasons', 0)) : seasonsCount;

    return {
      title,
      originalTitle: strVal(media, 'original_title') || strVal(media, 'en_title'),
      type: strVal(media, 'type') || strVal(meta, 'type'),
      year: strVal(media, 'year') || strVal(meta, 'year'),
      seasonEpisode: itemEpisode,
      category: strVal(media, 'library_category') || strVal(media, 'category') || strVal(meta, 'category'),
      resolution: strVal(meta, 'resource_pix'),
      resourceType: strVal(meta, 'resource_type'),
      resourceTeam: strVal(meta, 'resource_team'),
      videoEncode: strVal(meta, 'video_encode'),
      audioEncode: strVal(meta, 'audio_encode'),
      webSource: strVal(meta, 'web_source'),
      mediaSource: strVal(media, 'media_source') || strVal(meta, 'media_source'),
      mediaId: strVal(media, 'media_id') || strVal(meta, 'media_id'),
      overview: strVal(media, 'overview'),
      posterPath: strVal(media, 'poster_path'),
      episodeCount,
      seasonCount,
      itemEpisode
    };
  }

  /** 获取智能识别推荐的新名称（`GET /api/v1/transfer/name`）。 */
  async recommendStorageName(
    path: string,
    isDirectory: boolean = false
  ): Promise<MpStorageNameRecommendation> {
    const cleanPath = path.trim();
    if (cleanPath.length === 0) { return { ok: false, name: '', message: '文件路径为空' }; }
    const query: Record<string, string> = {};
    query['path'] = cleanPath;
    query['filetype'] = isDirectory ? 'dir' : 'file';
    const resp = await this.get(['transfer', 'name'], query);
    const root = asRec(parseJsonSafe(resp.body));
    const ok = root ? boolVal(root, 'success', resp.status >= 200 && resp.status < 300)
      : (resp.status >= 200 && resp.status < 300);
    const data = root ? asRec(root['data']) : null;
    const name = data ? strVal(data, 'name').trim() : '';
    const message = root ? strVal(root, 'message') : '';
    if (!ok || name.length === 0) {
      return { ok: false, name: '', message: message.length > 0 ? message : '未识别到可用推荐名称' };
    }
    return { ok: true, name, message: message.length > 0 ? message : '已填充智能识别名称' };
  }

  /** 按路径自动识别并刮削存储项目（`POST /api/v1/media/scrape/{storage}`）。 */
  async scrapeStorageItem(
    file: MpStorageFile,
    sourceStorage: string = ''
  ): Promise<MpStorageActionResult> {
    if (file.path.trim().length === 0) { return { ok: false, message: '刮削路径无效' }; }
    const reference = sourceStorage.length > 0 ? sourceStorage : (file.storage || 'local');
    const payload = stringifyStorageRequest(storageFileRequestItem(file, reference));
    const resp = await this.postJsonQuery(['media', 'scrape', reference], {}, payload);
    const root = asRec(parseJsonSafe(resp.body));
    const ok = root ? boolVal(root, 'success', resp.status >= 200 && resp.status < 300)
      : (resp.status >= 200 && resp.status < 300);
    const rawMsg = root ? strVal(root, 'message') : '';
    return {
      ok,
      message: rawMsg.length > 0 ? rawMsg : (ok ? `「${file.name}」刮削完成` : `刮削失败（HTTP ${resp.status}）`)
    };
  }

  /** 订阅系统处理进度 SSE；返回取消函数，操作结束后必须调用以释放连接。 */
  startSystemProgressStream(
    processType: string,
    onProgress: (percent: number, text: string) => void
  ): () => void {
    if (processType.length === 0) { return () => {}; }
    const url = this.buildEndpointUrlSafe(['system', 'progress', processType], {}, false);
    return this.transport.startSseGet(url, this.token, {}, (ev: SseEventChunk) => {
      const rec = asRec(parseJsonSafe(ev.data));
      if (!rec) { return; }
      onProgress(numVal(rec, 'value', 0), strVal(rec, 'text'));
    });
  }

  /** 卡片保留最近快照的调用语义。 */
  async fetchTransferHistory(page: number = 1, count: number = 30, statusOnly?: boolean,
    strictWidget: boolean = false): Promise<MpTransferHistoryItem[]> {
    const q = this.transferHistoryQuery(page, count, '', statusOnly === true ? true : undefined);
    const resp = await this.get(['history', 'transfer'], q);
    const parsed = parseJsonSafe(resp.body);
    if (strictWidget) {
      requireWidgetResponse(resp, '整理历史');
      if (!hasArrayPayload(parsed)) { throw new Error('整理历史响应格式无效'); }
    } else if (resp.status !== 200) { return []; }
    return this.decodeTransferHistory(parsed);
  }

  /** 整理历史列表使用后端状态、关键词和总数，失败由页面负责提供重试。 */
  async fetchTransferHistoryPage(page: number, count: number, title: string, status?: boolean):
    Promise<MpTransferHistoryPage> {
    const auth = this.settingsSessionGeneration();
    const response = await this.get(['history', 'transfer'], this.transferHistoryQuery(page, count, title, status));
    requireWidgetResponse(response, '整理历史');
    const payload = parseJsonSafe(response.body);
    const body = asRec(payload);
    const data = unwrapObject(payload);
    const total = data?.['total'];
    if (auth !== this.settingsSessionGeneration() || body?.['success'] !== true ||
      !Array.isArray(data?.['list']) || typeof total !== 'number' || !Number.isInteger(total) || total < 0) {
      throw new Error('整理历史响应格式无效或会话已切换');
    }
    return { total: total, list: this.decodeTransferHistory(payload) };
  }

  /** 同一 API 的筛选参数只在调用方已选择时发送。 */
  private transferHistoryQuery(page: number, count: number, title: string, status?: boolean): Record<string, string> {
    const q: Record<string, string> = { 'page': String(page), 'count': String(count) };
    if (title.trim().length > 0) { q['title'] = title.trim(); }
    if (status !== undefined) { q['status'] = String(status); }
    return q;
  }

  /** 保留历史源信息及完整删除快照，仪表板与列表消费相同投影。 */
  private decodeTransferHistory(parsed: Object | null): MpTransferHistoryItem[] {
    const arr = unwrapArray(parsed);
    const out: MpTransferHistoryItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const rawSource = strVal(r, 'media_source').trim();
      const rawMediaId = strVal(r, 'media_id').trim();
      const tmdbNum = numVal(r, 'tmdbid', 0);
      const doubanId = strVal(r, 'doubanid').trim();
      const bangumiNum = numVal(r, 'bangumiid', 0);
      let resolvedSource = rawSource;
      let resolvedMediaId = rawMediaId;
      if (resolvedMediaId.length === 0 || resolvedMediaId === '0') {
        if (tmdbNum > 0) {
          resolvedSource = resolvedSource.length > 0 ? resolvedSource : 'themoviedb';
          resolvedMediaId = String(tmdbNum);
        } else if (doubanId.length > 0 && doubanId !== '0') {
          resolvedSource = resolvedSource.length > 0 ? resolvedSource : 'douban';
          resolvedMediaId = doubanId;
        } else if (bangumiNum > 0) {
          resolvedSource = resolvedSource.length > 0 ? resolvedSource : 'bangumi';
          resolvedMediaId = String(bangumiNum);
        }
      }
      out.push({
        id: numVal(r, 'id'),
        title: strVal(r, 'title'),
        year: strVal(r, 'year'),
        type: strVal(r, 'type', '电影'),
        seasons: strVal(r, 'seasons'),
        episodes: strVal(r, 'episodes'),
        src: strVal(r, 'src'),
        srcStorage: strVal(r, 'src_storage', 'local'),
        dest: strVal(r, 'dest'),
        destStorage: strVal(r, 'dest_storage', 'local'),
        mode: strVal(r, 'mode', 'link'),
        status: boolVal(r, 'status', true),
        errmsg: strVal(r, 'errmsg'),
        date: strVal(r, 'date'),
        posterUrl: this.resolveImageUrl(strVal(r, 'image')),
        mediaSource: resolvedSource,
        mediaId: resolvedMediaId,
        rawJson: JSON.stringify(r)
      });
    }
    return out;
  }

  /** 整理历史 4 模式删除（`DELETE /api/v1/history/transfer?deletesrc=...&deletedest=...`）。 */
  async deleteTransferHistory(item: MpTransferHistoryItem, deleteSrc: boolean, deleteDest: boolean): Promise<boolean> {
    const q: Record<string, string> = {};
    q['deletesrc'] = deleteSrc ? 'true' : 'false';
    q['deletedest'] = deleteDest ? 'true' : 'false';
    let body = item.rawJson ?? '';
    if (body.length < 2) {
      const fallbackObj: Record<string, Object> = {};
      fallbackObj['id'] = item.id;
      fallbackObj['title'] = item.title;
      fallbackObj['type'] = item.type;
      fallbackObj['src'] = item.src;
      fallbackObj['src_storage'] = item.srcStorage;
      fallbackObj['dest'] = item.dest;
      fallbackObj['dest_storage'] = item.destStorage;
      fallbackObj['mode'] = item.mode;
      body = JSON.stringify(fallbackObj);
    }
    const resp = await this.deleteReq(['history', 'transfer'], q, false, body);
    return resp.status >= 200 && resp.status < 300;
  }

  /** 解析工作流显示与编辑模型，保留原始定义及严格的服务端定义版本。 */
  private parseWorkflowRecord(r: Record<string, Object>): MpWorkflowItem {
    const rawActions = asArr(r['actions']);
    const parsedActions: MpWorkflowActionNode[] = [];
    for (let a = 0; a < rawActions.length; a++) {
      const ar = asRec(rawActions[a]);
      if (!ar) { continue; }
      const dataRec = asRec(ar['data']);
      const posRec = asRec(ar['position']);
      const rawTimeout = ar['timeout'];
      const timeoutNum = typeof rawTimeout === 'number' ? rawTimeout : undefined;
      const failPol = strVal(ar, 'fail_policy');
      parsedActions.push({
        id: strVal(ar, 'id', `n_${a}`),
        name: strVal(ar, 'name') || (dataRec ? strVal(dataRec, 'label') || strVal(dataRec, 'name') : '') || `节点 ${a + 1}`,
        type: strVal(ar, 'type') || (dataRec ? strVal(dataRec, 'action') : 'Action'),
        description: strVal(ar, 'description'),
        posX: posRec ? numVal(posRec, 'x', 24 + (a % 2) * 220) : (24 + (a % 2) * 220),
        posY: posRec ? numVal(posRec, 'y', 32 + Math.floor(a / 2) * 116) : (32 + Math.floor(a / 2) * 116),
        dataJson: dataRec ? JSON.stringify(dataRec) : '{}',
        timeout: timeoutNum,
        failPolicy: failPol.length > 0 ? failPol : undefined
      });
    }
    const rawFlows = asArr(r['flows']);
    const parsedFlows: MpWorkflowFlowEdge[] = [];
    for (let f = 0; f < rawFlows.length; f++) {
      const fr = asRec(rawFlows[f]);
      if (!fr) { continue; }
      const srcId = strVal(fr, 'source');
      const dstId = strVal(fr, 'target');
      if (srcId.length > 0 && dstId.length > 0) {
        const cond = strVal(fr, 'condition');
        parsedFlows.push({
          id: strVal(fr, 'id', `e_${f}`),
          source: srcId,
          target: dstId,
          animated: boolVal(fr, 'animated', true),
          condition: cond.length > 0 ? cond : undefined
        });
      }
    }
    const eventType = strVal(r, 'event_type');
    const triggerType = strVal(r, 'trigger_type') || (eventType.length > 0 ? 'event' : 'timer');
    const rawRevision = r['definition_revision'];
    const definitionRevision = typeof rawRevision === 'number' && Number.isInteger(rawRevision) && rawRevision >= 0
      ? rawRevision : -1;
    return {
      id: numVal(r, 'id'),
      name: strVal(r, 'name'),
      description: strVal(r, 'description'),
      timer: strVal(r, 'timer'),
      triggerType,
      eventType,
      state: strVal(r, 'state', 'W'),
      result: strVal(r, 'result'),
      runCount: numVal(r, 'run_count', 0),
      actionCount: rawActions.length,
      actions: parsedActions,
      flows: parsedFlows,
      rawJson: JSON.stringify(r),
      definitionRevision
    };
  }

  /** 校验完整图定义，保留合法空数组值，拒绝缺失、重复身份或悬空连线被归一化后写回。 */
  private workflowDefinitionIsComplete(root: Record<string, Object>, workflowId: number): boolean {
    if (typeof root['id'] !== 'number' || root['id'] !== workflowId || typeof root['name'] !== 'string'
      || (root['actions'] !== null && !Array.isArray(root['actions']))
      || (root['flows'] !== null && !Array.isArray(root['flows']))) { return false; }
    for (const field of ['description', 'timer', 'trigger_type', 'event_type']) {
      const value = root[field];
      if (value !== undefined && value !== null && typeof value !== 'string') { return false; }
    }
    const nodeIds = new Set<string>();
    for (const value of asArr(root['actions'])) {
      const node = asRec(value);
      if (!node || typeof node['id'] !== 'string' || strVal(node, 'id').trim().length === 0) { return false; }
      const nodeId = strVal(node, 'id');
      if (nodeIds.has(nodeId)) { return false; }
      nodeIds.add(nodeId);
      for (const field of ['type', 'name', 'description', 'fail_policy']) {
        if (node[field] !== undefined && node[field] !== null && typeof node[field] !== 'string') { return false; }
      }
      if (node['data'] !== undefined && node['data'] !== null && !asRec(node['data'])) { return false; }
      if (node['position'] !== undefined && node['position'] !== null && !asRec(node['position'])) { return false; }
      const position = asRec(node['position']);
      if (position) {
        for (const field of ['x', 'y']) {
          if (position[field] !== undefined && position[field] !== null
            && (typeof position[field] !== 'number' || !Number.isFinite(position[field] as number))) { return false; }
        }
      }
      const timeout = node['timeout'];
      if (timeout !== undefined && timeout !== null && (typeof timeout !== 'number' || !Number.isInteger(timeout))) { return false; }
    }
    const edgeIds = new Set<string>();
    const flows = asArr(root['flows']);
    for (let index = 0; index < flows.length; index++) {
      const value = flows[index];
      const edge = asRec(value);
      if (!edge || typeof edge['source'] !== 'string' || typeof edge['target'] !== 'string'
        || !nodeIds.has(strVal(edge, 'source')) || !nodeIds.has(strVal(edge, 'target'))) { return false; }
      for (const field of ['id', 'condition']) {
        if (edge[field] !== undefined && edge[field] !== null && typeof edge[field] !== 'string') { return false; }
      }
      const edgeId = strVal(edge, 'id', `e_${index}`);
      if (edgeId.trim().length === 0 || edgeIds.has(edgeId)) { return false; }
      edgeIds.add(edgeId);
      if (edge['animated'] !== undefined && edge['animated'] !== null && typeof edge['animated'] !== 'boolean') { return false; }
    }
    return true;
  }

  /** 合并节点原始字典，只覆盖画布编辑的定义字段并保留服务端扩展字段。 */
  private mergeWorkflowNode(a: MpWorkflowActionNode, rawActions: Object[]): Record<string, Object> {
    let original: Record<string, Object> | null = null;
    let originalIndex: number = 0;
    for (let i = 0; i < rawActions.length; i++) {
      const candidate = asRec(rawActions[i]);
      if (candidate && strVal(candidate, 'id') === a.id) {
        original = candidate;
        originalIndex = i;
        break;
      }
    }
    const node: Record<string, Object> = {};
    if (original) {
      const keys = Object.keys(original);
      for (let i = 0; i < keys.length; i++) { node[keys[i]] = original[keys[i]]; }
    }
    const position: Record<string, Object> = {};
    const oldPosition = original ? asRec(original['position']) : null;
    if (oldPosition) {
      const keys = Object.keys(oldPosition);
      for (let i = 0; i < keys.length; i++) { position[keys[i]] = oldPosition[keys[i]]; }
    }
    const originalPosX = oldPosition ? numVal(oldPosition, 'x', 24 + (originalIndex % 2) * 220) : 24 + (originalIndex % 2) * 220;
    const originalPosY = oldPosition ? numVal(oldPosition, 'y', 32 + Math.floor(originalIndex / 2) * 116) : 32 + Math.floor(originalIndex / 2) * 116;
    const dataParsed = a.dataJson && a.dataJson.length > 0 ? asRec(parseJsonSafe(a.dataJson)) : null;
    const oldData = original ? asRec(original['data']) : null;
    const originalType = original ? strVal(original, 'type') || (oldData ? strVal(oldData, 'action') : 'Action') : '';
    const originalName = original ? strVal(original, 'name') || (oldData ? strVal(oldData, 'label') || strVal(oldData, 'name') : '') || `节点 ${originalIndex + 1}` : '';
    node['id'] = a.id;
    if (!original || a.type !== originalType) { node['type'] = a.type; }
    if (!original || a.name !== originalName) { node['name'] = a.name; }
    if (!original || (a.description ?? '') !== strVal(original, 'description')) { node['description'] = a.description ?? ''; }
    if (!original || a.posX !== originalPosX || a.posY !== originalPosY) {
      position['x'] = a.posX;
      position['y'] = a.posY;
      node['position'] = position;
    }
    const dataObj: Record<string, Object> = dataParsed ?? {};
    if (!original || JSON.stringify(dataObj) !== JSON.stringify(oldData ?? {})) { node['data'] = dataObj; }
    const oldTimeout = original && typeof original['timeout'] === 'number' ? original['timeout'] as number : undefined;
    if (!original || a.timeout !== oldTimeout) { node['timeout'] = a.timeout ?? 0; }
    const oldFailPolicy = original ? strVal(original, 'fail_policy') : '';
    if (!original || (a.failPolicy ?? '') !== oldFailPolicy) { node['fail_policy'] = a.failPolicy ?? ''; }
    return node;
  }

  /** 合并连线原始字典，界面生成的匿名身份不写回原定义，保留未编辑字段及服务端扩展。 */
  private mergeWorkflowEdge(edge: MpWorkflowFlowEdge, rawFlows: Object[]): Record<string, Object> {
    const edgeId = edge.id.length > 0 ? edge.id : `edge_${edge.source}_${edge.target}`;
    let original: Record<string, Object> | null = null;
    for (let i = 0; i < rawFlows.length; i++) {
      const candidate = asRec(rawFlows[i]);
      if (candidate && strVal(candidate, 'id', `e_${i}`) === edgeId) {
        original = candidate;
        break;
      }
    }
    const result: Record<string, Object> = {};
    if (original) {
      const keys = Object.keys(original);
      for (let i = 0; i < keys.length; i++) {
        const key = keys[i];
        result[key] = original[key];
      }
    }
    if (!original) { result['id'] = edgeId; }
    result['source'] = edge.source;
    result['target'] = edge.target;
    if (!original || (edge.animated !== false) !== boolVal(original, 'animated', true)) { result['animated'] = edge.animated !== false; }
    if (!original || (edge.condition ?? '') !== strVal(original, 'condition')) { result['condition'] = edge.condition ?? ''; }
    return result;
  }

  /** 序列化工作流定义时保留未编辑字段，并排除运行状态与旧版本字段。 */
  private serializeWorkflowPayload(wf: MpWorkflowItem): string {
    const actionsOut: Record<string, Object>[] = [];
    const actions = wf.actions ?? [];
    const originalRoot = wf.rawJson && wf.rawJson.length > 0 ? asRec(parseJsonSafe(wf.rawJson)) : null;
    const rawActions = originalRoot ? asArr(originalRoot['actions']) : [];
    for (let i = 0; i < actions.length; i++) {
      actionsOut.push(this.mergeWorkflowNode(actions[i], rawActions));
    }
    const flowsOut: Record<string, Object>[] = [];
    const flows = wf.flows ?? [];
    const rawFlows = originalRoot ? asArr(originalRoot['flows']) : [];
    for (let i = 0; i < flows.length; i++) {
      flowsOut.push(this.mergeWorkflowEdge(flows[i], rawFlows));
    }
    const root: Record<string, Object> = {};
    if (originalRoot) {
      const keys = Object.keys(originalRoot);
      for (let i = 0; i < keys.length; i++) {
        const key = keys[i];
        if (!isWorkflowRuntimeField(key) && key !== 'definition_revision' && key !== 'expected_definition_revision') {
          root[key] = originalRoot[key];
        }
      }
    }
    if (wf.id > 0) { root['id'] = wf.id; }
    const baseline = originalRoot ? this.parseWorkflowRecord(originalRoot) : null;
    if (!baseline || wf.name !== baseline.name) { root['name'] = wf.name; }
    if (!baseline || wf.description !== baseline.description) { root['description'] = wf.description; }
    if (!baseline || wf.triggerType !== baseline.triggerType) { root['trigger_type'] = wf.triggerType ?? 'timer'; }
    if (!baseline || wf.timer !== baseline.timer) { root['timer'] = wf.timer; }
    if (!baseline || wf.eventType !== baseline.eventType) { root['event_type'] = wf.eventType ?? ''; }
    // 模型中的空数组可来自合法 null；未修改图时继续沿用原始数组值及匿名身份。
    if (!baseline || JSON.stringify(actions) !== JSON.stringify(baseline.actions ?? [])) { root['actions'] = actionsOut; }
    if (!baseline || JSON.stringify(flows) !== JSON.stringify(baseline.flows ?? [])) { root['flows'] = flowsOut; }
    root['expected_definition_revision'] = wf.definitionRevision as number;
    return JSON.stringify(root);
  }

  /** 读取工作流列表；网络和响应结构错误不能伪装成空列表。 */
  async fetchWorkflows(): Promise<MpWorkflowItem[]> {
    const resp = await this.get(['workflow'], {}, true);
    if (resp.status !== 200) { throw new Error('工作流列表读取失败'); }
    const parsed = parseJsonSafe(resp.body);
    const root = asRec(parsed);
    const data = root ? asRec(root['data']) : null;
    const hasArray = Array.isArray(parsed) || (root !== null
      && ['data', 'list', 'items', 'results'].some((key: string) => Array.isArray(root[key])))
      || (data !== null && ['list', 'items', 'results'].some((key: string) => Array.isArray(data[key])));
    if (!hasArray || (root && root['success'] === false)) { throw new Error('工作流列表响应格式无效'); }
    const arr = unwrapArray(parsed);
    const out: MpWorkflowItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { throw new Error('工作流列表条目格式无效'); }
      out.push(this.parseWorkflowRecord(r));
    }
    return out;
  }

  /** 拉取单个工作流详情（`GET /api/v1/workflow/{id}`）。 */
  async fetchWorkflowDetail(workflowId: number): Promise<MpWorkflowItem | null> {
    const resp = await this.get(['workflow', String(workflowId)]);
    if (resp.status !== 200) { return null; }
    const root = asRec(parseJsonSafe(resp.body));
    if (!root) { return null; }
    if ((root['success'] !== undefined && root['success'] !== true)
      || (root['data'] !== undefined && root['success'] !== true)) { return null; }
    const inner = asRec(root['data']) ?? root;
    if (!this.workflowDefinitionIsComplete(inner, workflowId)) { return null; }
    const rawRevision = inner['definition_revision'];
    if (typeof rawRevision !== 'number' || !Number.isInteger(rawRevision) || rawRevision < 0) {
      const unavailable = this.parseWorkflowRecord(inner);
      unavailable.definitionRevision = -1;
      return unavailable;
    }
    return this.parseWorkflowRecord(inner);
  }

  /** 不提供已关闭功能的工作流动作，不修改既有工作流的完整定义。 */
  static allowsWorkflowAction(type: string, search: boolean): boolean {
    return search || !['AddDownloadAction', 'FetchDownloadsAction', 'FetchRssAction', 'FetchTorrentsAction',
      'FilterTorrentsAction'].includes(type);
  }

  /** 拉取工作流可用动作节点目录（`GET /api/v1/workflow/actions`）。 */
  async fetchWorkflowActionCatalog(): Promise<MpWorkflowActionDef[]> {
    const resp = await this.get(['workflow', 'actions']);
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpWorkflowActionDef[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const t = strVal(r, 'type');
      if (t.length === 0) { continue; }
      const d = asRec(r['data']);
      out.push({
        type: t,
        name: strVal(r, 'name') || t,
        description: strVal(r, 'description'),
        dataJson: d ? JSON.stringify(d) : '{}'
      });
    }
    return out;
  }

  /** 新增工作流（`POST /api/v1/workflow/`）。 */
  async createWorkflow(
    name: string,
    description: string,
    triggerType: string,
    timer: string,
    eventType: string
  ): Promise<MpOperationOutcome> {
    const root: Record<string, Object> = {};
    root['name'] = name.trim();
    root['description'] = description.trim();
    root['trigger_type'] = triggerType.length > 0 ? triggerType : 'timer';
    root['timer'] = triggerType === 'timer' ? timer.trim() : '';
    root['event_type'] = triggerType === 'event' ? eventType.trim() : '';
    root['state'] = 'W';
    root['actions'] = [];
    root['flows'] = [];
    const resp = await this.postJson(['workflow'], JSON.stringify(root), true);
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = resp.status >= 200 && resp.status < 300 && rec !== null && rec['success'] === true;
    return {
      ok,
      message: ok ? `已创建工作流「${name.trim()}」` : (strVal(rec, 'message') || '创建工作流失败')
    };
  }

  /** 更新工作流定义、节点与连线（`PUT /api/v1/workflow/{id}`）。 */
  async updateWorkflow(wf: MpWorkflowItem): Promise<MpOperationOutcome> {
    if (wf.definitionRevision === undefined || !Number.isInteger(wf.definitionRevision) || wf.definitionRevision < 0) {
      return { ok: false, message: '当前后端未提供工作流定义版本，请先升级 MoviePilot 后端' };
    }
    const original = wf.rawJson ? asRec(parseJsonSafe(wf.rawJson)) : null;
    if (!original || !this.workflowDefinitionIsComplete(original, wf.id) || !Array.isArray(wf.actions) || !Array.isArray(wf.flows)) {
      return { ok: false, message: '工作流详情未完整读取，请重新加载后再保存' };
    }
    for (const node of wf.actions) {
      if (node.dataJson && !asRec(parseJsonSafe(node.dataJson))) {
        return { ok: false, message: '工作流节点参数格式无效，草稿已保留' };
      }
    }
    const body = this.serializeWorkflowPayload(wf);
    const resp = await this.putJson(['workflow', String(wf.id)], body);
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = resp.status >= 200 && resp.status < 300 && rec !== null && rec['success'] === true;
    if (resp.status === 428) {
      return { ok: false, message: '当前后端未提供工作流版本校验，请先升级 MoviePilot 后端' };
    }
    if (resp.status === 409) {
      return { ok: false, message: '工作流已被其他操作修改，请重新加载详情后再保存' };
    }
    return {
      ok,
      message: ok ? `已保存工作流「${wf.name.trim()}」` : (strVal(rec, 'message') || '保存工作流失败')
    };
  }

  /** 手动立即执行工作流（`POST /api/v1/workflow/{id}/run?from_begin=...`）。 */
  async runWorkflow(workflowId: number, fromBegin: boolean = true): Promise<boolean> {
    const q: Record<string, string> = {};
    q['from_begin'] = fromBegin ? 'true' : 'false';
    const resp = await this.postJsonQuery(['workflow', String(workflowId), 'run'], q, '{}');
    return resp.status >= 200 && resp.status < 300;
  }

  /** 重置工作流状态（`POST /api/v1/workflow/{id}/reset`）。 */
  async resetWorkflow(workflowId: number): Promise<MpOperationOutcome> {
    const resp = await this.postJson(['workflow', String(workflowId), 'reset'], '{}');
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = resp.status >= 200 && resp.status < 300 && (rec ? boolVal(rec, 'success', true) : true);
    return {
      ok,
      message: ok ? '工作流状态已重置' : (strVal(rec, 'message') || '重置工作流失败')
    };
  }

  /** 分享工作流到社区（`POST /api/v1/workflow/share`）。 */
  async shareWorkflow(wf: MpWorkflowItem): Promise<MpOperationOutcome> {
    const body: Record<string, Object> = {};
    body['workflow_id'] = wf.id;
    body['share_title'] = wf.name;
    body['share_comment'] = wf.description;
    const resp = await this.postJson(['workflow', 'share'], JSON.stringify(body));
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = resp.status >= 200 && resp.status < 300 && (rec ? boolVal(rec, 'success', true) : true);
    return {
      ok,
      message: ok ? `已分享「${wf.name}」到社区` : (strVal(rec, 'message') || '分享失败')
    };
  }

  /** 启用工作流（`POST /api/v1/workflow/{id}/start`）。 */
  async startWorkflow(workflowId: number): Promise<boolean> {
    const resp = await this.postJson(['workflow', String(workflowId), 'start'], '{}');
    return resp.status >= 200 && resp.status < 300;
  }

  /** 暂停工作流（`POST /api/v1/workflow/{id}/pause`）。 */
  async pauseWorkflow(workflowId: number): Promise<boolean> {
    const resp = await this.postJson(['workflow', String(workflowId), 'pause'], '{}');
    return resp.status >= 200 && resp.status < 300;
  }

  /** 删除工作流（`DELETE /api/v1/workflow/{id}`）。 */
  async deleteWorkflow(workflowId: number): Promise<boolean> {
    const resp = await this.deleteReq(['workflow', String(workflowId)]);
    return resp.status >= 200 && resp.status < 300;
  }

  /** 按服务端名称和页码读取社区工作流，失败交给页面重试。 */
  async fetchWorkflowShares(page: number, count: number, name: string): Promise<MpWorkflowShareItem[]> {
    const q: Record<string, string> = {};
    q['page'] = String(page);
    q['count'] = String(count);
    if (name.trim().length > 0) { q['name'] = name.trim(); }
    const resp = await this.get(['workflow', 'shares'], q);
    const payload = parseJsonSafe(resp.body);
    if (resp.status !== 200 || !hasArrayPayload(payload) || asRec(payload)?.['success'] === false) {
      throw new Error('读取社区工作流失败');
    }
    const arr = unwrapArray(payload);
    const out: MpWorkflowShareItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { throw new Error('社区工作流条目格式错误'); }
      out.push({
        id: numVal(r, 'id', -((page - 1) * count + i + 2)),
        name: strVal(r, 'name'),
        shareTitle: strVal(r, 'share_title') || strVal(r, 'name', '社区工作流'),
        shareComment: strVal(r, 'share_comment') || strVal(r, 'description'),
        shareUser: strVal(r, 'share_user', '社区成员'),
        count: numVal(r, 'count', 0),
        rawJson: JSON.stringify(r)
      });
    }
    return out;
  }

  /** 复用社区分享工作流（`POST /api/v1/workflow/fork`）。 */
  async forkWorkflow(share: MpWorkflowShareItem): Promise<boolean> {
    const payload = share.rawJson.length > 2 ? share.rawJson : JSON.stringify({ id: share.id, name: share.name });
    const resp = await this.postJson(['workflow', 'fork'], payload);
    return resp.status >= 200 && resp.status < 300;
  }

  async fetchPlugins(state: string = 'installed'): Promise<MpPluginItem[]> {
    const res = await this.fetchPluginsOrNull(state);
    return res ?? [];
  }

  /** 查询插件列表；网络错误或非 200 时返回 `null`，避免调用方把拉取失败当作空市场覆盖更新状态。 */
  async fetchPluginsOrNull(state: string = 'installed', forceRefresh: boolean = false): Promise<MpPluginItem[] | null> {
    const q: Record<string, string> = {};
    q['state'] = state;
    if (forceRefresh) { q['force'] = 'true'; }
    const remotesPromise: Promise<Set<string>> = state === 'installed'
      ? this.get(['plugin', 'remotes'], { 'token': 'moviepilot' })
        .then((remResp) => {
          const ids = new Set<string>();
          if (remResp.status === 200) {
            const remArr = unwrapArray(parseJsonSafe(remResp.body));
            for (let j = 0; j < remArr.length; j++) {
              const remRec = asRec(remArr[j]);
              if (!remRec) { continue; }
              const rid = strVal(remRec, 'id').toLowerCase();
              const rsrc = strVal(remRec, 'source_plugin_id').toLowerCase();
              if (rid.length > 0) { ids.add(rid); }
              if (rsrc.length > 0) { ids.add(rsrc); }
            }
          }
          return ids;
        })
        .catch(() => new Set<string>())
      : Promise.resolve(new Set<string>());
    // 已安装与市场页统一拉取安装量统计与评分快照，对齐 Web `PluginCardListView.vue`。
    const statsPromise: Promise<Map<string, number>> = this.get(['plugin', 'statistic'])
      .then((stResp) => {
        const counts = new Map<string, number>();
        if (stResp.status === 200) {
          const stObj = unwrapObject(parseJsonSafe(stResp.body));
          if (stObj) {
            const keys = Object.keys(stObj);
            for (let j = 0; j < keys.length; j++) {
              const k = keys[j];
              const cnt = numVal(stObj, k, 0);
              if (cnt > 0) { counts.set(k.toLowerCase(), Math.round(cnt)); }
            }
          }
        }
        return counts;
      })
      .catch(() => new Map<string, number>());
    const ratingsPromise: Promise<Map<string, [number, number]>> = this.get(['plugin', 'rating'])
      .then((rtResp) => {
        const avgMap = new Map<string, [number, number]>();
        if (rtResp.status === 200) {
          const rtObj = unwrapObject(parseJsonSafe(rtResp.body));
          if (rtObj) {
            const keys = Object.keys(rtObj);
            for (let j = 0; j < keys.length; j++) {
              const k = keys[j];
              const entry = asRec(rtObj[k]);
              if (entry) {
                const avg = numVal(entry, 'average_rating', 0);
                const rCnt = Math.round(numVal(entry, 'rating_count', 0));
                if (avg > 0 || rCnt > 0) { avgMap.set(k.toLowerCase(), [avg, rCnt]); }
              }
            }
          }
        }
        return avgMap;
      })
      .catch(() => new Map<string, [number, number]>());

    const resp = await this.get(['plugin'], q, true, undefined, forceRefresh ? 300000 : undefined);
    const remoteVueIds = await remotesPromise;
    const statsMap = await statsPromise;
    const ratingsMap = await ratingsPromise;
    if (resp.status !== 200) { return null; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    return this.parsePluginRows(arr, state, remoteVueIds, statsMap, ratingsMap);
  }

  /** 复用会话鉴权和同名参数编码，拒绝异常信封和不完整的首屏；旧服务端返回 404/405 时回退旧市场清单并复用会话缓存。 */
  async fetchPluginMarketPage(
    query: string[][],
    page: number,
    refresh: boolean,
    force: boolean = false
  ): Promise<MpPluginMarketPage | null> {
    const sessionGen = this.nativePasskeySessionGeneration;
    if (
      page === 1 && !refresh && !force &&
      this.legacyMarketSessionGen === sessionGen &&
      this.legacyMarketPluginsCache !== null
    ) {
      return buildLegacyPluginMarketPage(query, this.legacyMarketPluginsCache);
    }
    const params = query.slice();
    params.push(['page', String(page)], ['count', '20'], ['view', 'all'], ['refresh', String(refresh)]);
    if (page === 1 && force) {
      params.push(['force', 'true']);
    }
    const response = await this.getMultiQuery(
      ['plugin', 'market', 'page'], params, false, undefined, (page === 1 && force) ? 300000 : undefined
    );
    if (page === 1 && shouldFallbackLegacyPluginMarket(response.status)) {
      if (sessionGen !== this.nativePasskeySessionGeneration) { return null; }
      if (!refresh && !force && this.legacyMarketSessionGen === sessionGen && this.legacyMarketPluginsCache !== null) {
        return buildLegacyPluginMarketPage(query, this.legacyMarketPluginsCache);
      }
      const legacy = await this.fetchPluginsOrNull('market', force);
      if (legacy === null || sessionGen !== this.nativePasskeySessionGeneration) { return null; }
      this.legacyMarketPluginsCache = legacy;
      this.legacyMarketSessionGen = sessionGen;
      return buildLegacyPluginMarketPage(query, legacy);
    }
    if (response.status !== 200) { return null; }
    if (this.legacyMarketSessionGen === sessionGen) {
      this.legacyMarketSessionGen = -1;
      this.legacyMarketPluginsCache = null;
    }
    const root = unwrapObject(parseJsonSafe(response.body));
    if (!root || !Array.isArray(root['items']) || !strVal(root, 'revision')) { return null; }
    const options = asRec(root['options']);
    if (!options && page === 1) { return null; }
    return {
      items: this.parsePluginRows(unwrapArray(root['items'])),
      updates: options ? this.parsePluginRows(unwrapArray(options['updates'])) : [],
      authors: options ? unwrapArray(options['authors']).map((value: Object) => String(value)) : [],
      labels: options ? unwrapArray(options['labels']).map((value: Object) => String(value)) : [],
      repos: options ? unwrapArray(options['repos']).map((value: Object) => String(value)) : [],
      total: numVal(root, 'total', 0), revision: strVal(root, 'revision'), stale: boolVal(root, 'stale', false)
    };
  }

  /** 已安装项和市场分页共用字段映射，市场卡片直接取本页随附的安装量与评分。 */
  private parsePluginRows(arr: Object[], state: string = 'market', remoteVueIds: Set<string> = new Set<string>(),
    statsMap: Map<string, number> = new Map<string, number>(),
    ratingsMap: Map<string, [number, number]> = new Map<string, [number, number]>()): MpPluginItem[] {
    const out: MpPluginItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const pid = strVal(r, 'id');
      if (!pid) { continue; }
      const lowerId = pid.toLowerCase();
      const candidateSrc = strVal(r, 'source_plugin_id').trim();
      const rawSrcId = (candidateSrc.length > 0 && candidateSrc.toLowerCase() !== 'none' && candidateSrc.toLowerCase() !== 'null')
        ? candidateSrc
        : '';
      const srcId = rawSrcId.toLowerCase();
      const rawMode = strVal(r, 'render_mode', 'vuetify');
      const resolvedMode = (rawMode.toLowerCase() === 'vue'
        || remoteVueIds.has(lowerId)
        || (srcId.length > 0 && remoteVueIds.has(srcId)))
        ? 'vue'
        : rawMode;
      const rawInstalls = Math.round(numVal(r, 'install_count', 0));
      const statInstalls = Math.max(statsMap.get(lowerId) ?? 0, srcId.length > 0 ? (statsMap.get(srcId) ?? 0) : 0);
      const rawRating = numVal(r, 'average_rating', 0);
      const rawRatingCount = Math.round(numVal(r, 'rating_count', 0));
      const ratingPair = ratingsMap.get(lowerId) ?? (srcId.length > 0 ? ratingsMap.get(srcId) : undefined);
      const mergedRating = rawRating > 0 ? rawRating : (ratingPair ? ratingPair[0] : 0);
      const mergedRatingCount = Math.max(rawRatingCount, ratingPair ? ratingPair[1] : 0);
      out.push({
        id: pid,
        pluginName: strVal(r, 'plugin_name') || pid,
        pluginDesc: strVal(r, 'plugin_desc'),
        pluginVersion: strVal(r, 'plugin_version'),
        pluginAuthor: strVal(r, 'plugin_author'),
        installed: boolVal(r, 'installed', state === 'installed'),
        state: boolVal(r, 'state', false),
        hasPage: boolVal(r, 'has_page', false),
        iconUrl: this.resolvePluginIconUrl(strVal(r, 'plugin_icon')),
        renderMode: resolvedMode,
        repoUrl: strVal(r, 'repo_url'),
        sourcePluginId: rawSrcId,
        hasUpdate: boolVal(r, 'has_update', false),
        installCount: Math.max(rawInstalls, statInstalls),
        addTime: Math.round(numVal(r, 'add_time', 0)),
        averageRating: mergedRating,
        ratingCount: mergedRatingCount,
        pluginLabel: strVal(r, 'plugin_label'),
        pluginColor: strVal(r, 'plugin_color')
      });
    }
    return out;
  }

  /** 从插件市场安装或更新/重装插件（`GET /api/v1/plugin/install/{pluginId}`）。 */
  async installPlugin(pluginId: string, repoUrl: string = '', force: boolean = false): Promise<boolean> {
    const q: Record<string, string> = {};
    if (repoUrl.length > 0) { q['repo_url'] = repoUrl; }
    q['force'] = force ? 'true' : 'false';
    const resp = await this.get(['plugin', 'install', pluginId], q);
    const ok = resp.status >= 200 && resp.status < 300;
    if (ok) { this.legacyMarketPluginsCache = null; }
    return ok;
  }

  /** 卸载已安装插件（`DELETE /api/v1/plugin/{pluginId}`）。 */
  async uninstallPlugin(pluginId: string): Promise<boolean> {
    const resp = await this.deleteReq(['plugin', pluginId]);
    const ok = resp.status >= 200 && resp.status < 300;
    if (ok) { this.legacyMarketPluginsCache = null; }
    return ok;
  }

  /** 重置插件配置与状态（`GET /api/v1/plugin/reset/{pluginId}`）。 */
  async resetPlugin(pluginId: string): Promise<boolean> {
    const resp = await this.get(['plugin', 'reset', pluginId]);
    return resp.status >= 200 && resp.status < 300;
  }

  /** 重新加载插件运行时（`POST /api/v1/plugin/reload/{pluginId}`）。 */
  async reloadPlugin(pluginId: string): Promise<MpOperationOutcome> {
    const resp = await this.postJson(['plugin', 'reload', pluginId], '{}');
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = rec && rec['success'] !== undefined
      ? boolVal(rec, 'success', false)
      : (resp.status >= 200 && resp.status < 300);
    const msg = strVal(rec, 'message') || (ok ? '插件已重新加载' : '重新加载插件失败，请查看插件日志');
    return { ok: ok, message: msg };
  }

  /** 查询物理源插件的可信身份与来源候选；仅管理员可调用且不从卡片地址推断绑定状态。 */
  async fetchPluginSourceOptions(
    pluginId: string,
    owner: number,
    force: boolean = false
  ): Promise<PluginSourceOptions> {
    if (!this.canConfigureSystem(owner)) {
      throw new Error('仅管理员可查看插件仓库绑定');
    }
    const cleanId = pluginId.trim();
    if (!isValidPluginSourceId(cleanId)) {
      throw new Error('插件或实例 ID 格式不正确');
    }
    const query: Record<string, string> = {};
    if (force) {
      query['force'] = 'true';
    }
    const resp = await this.get(['plugin', 'source', cleanId, 'options'], query);
    if (!this.canConfigureSystem(owner)) {
      throw new Error('请求所属会话已切换，请在当前实例重新打开插件菜单');
    }
    return parsePluginSourceOptionsResponse(resp.status, resp.body, cleanId);
  }

  /** 为未绑定插件明确选择在线仓库并安装其当前版本（不降级到旧安装接口）。 */
  async bindPluginSource(
    pluginId: string,
    repoUrl: string,
    owner: number
  ): Promise<PluginSourceInstallOutcome> {
    return this.executePluginSourceInstall(pluginId, repoUrl, null, owner);
  }

  /** 更换在线仓库并安装其当前版本；revision 必须来自用户确认时的来源快照（>= 1）。 */
  async changePluginSource(
    pluginId: string,
    repoUrl: string,
    expectedRevision: number,
    owner: number
  ): Promise<PluginSourceInstallOutcome> {
    return this.executePluginSourceInstall(pluginId, repoUrl, expectedRevision, owner);
  }

  /** 执行首次绑定或 CAS 换源安装事务，固定到调用时的管理员会话。 */
  private async executePluginSourceInstall(
    pluginId: string,
    repoUrl: string,
    expectedRevision: number | null,
    owner: number
  ): Promise<PluginSourceInstallOutcome> {
    if (!this.canConfigureSystem(owner)) {
      throw new Error('仅管理员可绑定或更换插件仓库');
    }
    const cleanId = pluginId.trim();
    if (!isValidPluginSourceId(cleanId)) {
      throw new Error('插件或实例 ID 格式不正确');
    }
    const safeRepo = safePluginSourceUrl(repoUrl);
    if (safeRepo === null) {
      throw new Error('请选择有效的在线仓库，本地来源不能用于在线绑定');
    }
    if (expectedRevision !== null && (!Number.isInteger(expectedRevision) || expectedRevision < 1)) {
      throw new Error('来源版本无效，请重新读取');
    }
    const body: Record<string, Object> = {};
    body['repo_url'] = safeRepo;
    if (expectedRevision !== null) {
      body['expected_revision'] = expectedRevision;
    } else {
      body['force'] = true;
    }
    const segments: string[] = expectedRevision === null
      ? ['plugin', 'source', cleanId, 'install']
      : ['plugin', 'source', cleanId];
    const resp = await this.postJson(segments, JSON.stringify(body));
    if (!this.canConfigureSystem(owner)) {
      throw new Error('请求所属会话已切换，请在当前实例重新打开插件菜单');
    }
    const outcome = parsePluginSourceInstallResponse(resp.status, resp.body);
    if (outcome.ok) { this.legacyMarketPluginsCache = null; }
    return outcome;
  }

  /** 读取有限插件日志快照；正数 length 会开启持续 SSE，使用 -1 后在本地截取最新行。 */
  async fetchPluginLogs(pluginId: string, length: number = 200): Promise<string[]> {
    const cleanId = (pluginId ?? '').trim().toLowerCase();
    if (!cleanId || cleanId.includes('..') || cleanId.includes('/')) {
      return [];
    }
    const q: Record<string, string> = {};
    q['length'] = '-1';
    q['logfile'] = `plugins/${cleanId}.log`;
    const resp = await this.get(['system', 'logging'], q);
    if (resp.status < 200 || resp.status >= 300) {
      return [];
    }
    const raw = (resp.body ?? '').trim();
    if (!raw) {
      return [];
    }
    let textContent = raw;
    const parsed = parseJsonSafe(raw);
    if (typeof parsed === 'string') {
      textContent = parsed;
    } else {
      const rec = asRec(parsed);
      if (rec && typeof rec['data'] === 'string') {
        textContent = rec['data'] as string;
      }
    }
    return textContent
      .split(/\r?\n/)
      .map((ln: string) => ln.trimEnd())
      .filter((ln: string) => ln.trim().length > 0)
      .slice(0, Math.max(20, Math.min(500, Math.trunc(length))));
  }

  /** 拉取插件动态注册的推荐榜单来源列表（`GET /api/v1/recommend/source`）。 */
  async fetchRecommendSources(): Promise<MpRecommendSource[]> {
    const resp = await this.get(['recommend', 'source']);
    if (resp.status < 200 || resp.status >= 300) {
      return [];
    }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const seen = new Set<string>();
    const out: MpRecommendSource[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const name = strVal(r, 'name').trim();
      const safePath = this.sanitizeRelativeRecommendApiPath(strVal(r, 'api_path'));
      if (!name || !safePath || seen.has(safePath)) { continue; }
      seen.add(safePath);
      out.push({
        name: name,
        apiPath: safePath,
        type: strVal(r, 'type').trim()
      });
    }
    return out;
  }

  /** 按受控相对 `api_path` 拉取插件推荐榜单媒体条目（严禁外部 URL 与 `..` 路径穿越）。 */
  async fetchRecommendByApiPath(apiPath: string, page: number = 1): Promise<MpMediaItem[]> {
    const safe = this.sanitizeRelativeRecommendApiPath(apiPath);
    if (!safe) { return []; }
    const qIdx = safe.indexOf('?');
    const pathPart = qIdx >= 0 ? safe.substring(0, qIdx) : safe;
    const queryPart = qIdx >= 0 ? safe.substring(qIdx + 1) : '';
    const segments: string[] = [];
    const rawSegs = pathPart.split('/');
    for (let i = 0; i < rawSegs.length; i++) {
      if (!rawSegs[i]) { continue; }
      let dec = rawSegs[i];
      try { dec = decodeURIComponent(rawSegs[i]); } catch { /* keep raw */ }
      if (!dec || dec === '.' || dec === '..' || dec.includes('/') || dec.includes('\\')) {
        return [];
      }
      segments.push(dec);
    }
    if (segments.length === 0) { return []; }
    const pairs: string[][] = [];
    if (queryPart.length > 0) {
      const rawPairs = queryPart.split('&');
      for (let i = 0; i < rawPairs.length; i++) {
        const kv = rawPairs[i];
        if (!kv) { continue; }
        const eqIdx = kv.indexOf('=');
        const kRaw = eqIdx >= 0 ? kv.substring(0, eqIdx) : kv;
        const vRaw = eqIdx >= 0 ? kv.substring(eqIdx + 1) : '';
        let k = kRaw;
        let v = vRaw;
        try { k = decodeURIComponent(kRaw); } catch { /* keep */ }
        try { v = decodeURIComponent(vRaw); } catch { /* keep */ }
        if (k.length > 0 && (page <= 1 || k !== 'page')) {
          pairs.push([k, v]);
        }
      }
    }
    if (page > 1) {
      pairs.push(['page', String(Math.trunc(page))]);
    }
    const resp = await this.getMultiQuery(segments, pairs);
    if (resp.status < 200 || resp.status >= 300) {
      return [];
    }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const lowerPath = pathPart.toLowerCase();
    const fallbackSrc = lowerPath.includes('douban')
      ? 'douban'
      : (lowerPath.includes('bangumi') ? 'bangumi' : (lowerPath.includes('imdb') ? 'imdb' : 'themoviedb'));
    const out: MpMediaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it = this.parseMediaItem(arr[i], fallbackSrc);
      if (it) { out.push(it); }
    }
    return out;
  }

  /** 从海报卡片快捷订阅影视/音乐条目（`POST /api/v1/subscribe/`），并返回新建订阅 ID。 */
  async quickSubscribeMediaWithId(item: MpMediaItem): Promise<MpSubscribeMutationResult> {
    const ident = this.resolveCanonicalMediaIdentity(item);
    const mtype = normalizeMediaTypeForV3(item.type);
    const payload: Record<string, Object> = {};
    payload['name'] = item.title;
    payload['type'] = mtype;
    if (item.year.trim().length > 0) {
      payload['year'] = item.year.trim();
    }
    if (ident.mediaSource.length > 0 && ident.rawMediaId.length > 0) {
      payload['media_source'] = ident.mediaSource;
      payload['media_id'] = ident.rawMediaId;
      if (ident.mediaSource === 'themoviedb') {
        const numId = Number(ident.rawMediaId);
        if (Number.isFinite(numId) && numId > 0) {
          payload['tmdbid'] = Math.trunc(numId);
        }
      } else if (ident.mediaSource === 'douban' || ident.mediaSource === 'doubanmusic') {
        payload['doubanid'] = ident.rawMediaId;
      }
    }
    if (mtype === '电视剧') {
      payload['season'] = 1;
    }
    const resp = await this.postJson(['subscribe'], JSON.stringify(payload), true);
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = this.settingsWriteSucceeded(resp);
    const dataRec = rec ? asRec(rec['data']) : null;
    const subId = ok ? numVal(dataRec, 'id', 0) : 0;
    if (ok) {
      this.invalidateSubscriptionsCache();
    }
    const msg = strVal(rec, 'message') || (ok ? `已添加订阅「${item.title}」` : `添加订阅失败（HTTP ${resp.status}）`);
    return { ok: ok, message: msg, id: subId };
  }

  /** 从海报卡片快捷订阅影视/音乐条目（`POST /api/v1/subscribe/`）。 */
  async quickSubscribeMedia(item: MpMediaItem): Promise<MpOperationOutcome> {
    const res = await this.quickSubscribeMediaWithId(item);
    return { ok: res.ok, message: res.message };
  }

  private sanitizeRelativeRecommendApiPath(raw: string): string {
    const trimmed = (raw ?? '').trim();
    if (!trimmed || trimmed.length > 4096) { return ''; }
    if (trimmed.includes('://') || trimmed.startsWith('//') || trimmed.includes('\\') || trimmed.includes('#')) {
      return '';
    }
    const qIdx = trimmed.indexOf('?');
    let pathPart = (qIdx >= 0 ? trimmed.substring(0, qIdx) : trimmed).replace(/^\/+/, '');
    if (pathPart.startsWith('api/v1/')) {
      pathPart = pathPart.substring('api/v1/'.length);
    }
    const queryPart = qIdx >= 0 ? trimmed.substring(qIdx + 1) : '';
    if (!pathPart || pathPart.includes('//')) { return ''; }
    const segs = pathPart.split('/').filter((s: string) => s.length > 0);
    if (segs.length === 0) { return ''; }
    for (let i = 0; i < segs.length; i++) {
      let dec = segs[i];
      try { dec = decodeURIComponent(segs[i]); } catch { /* keep */ }
      if (dec === '.' || dec === '..' || dec.includes('/') || dec.includes('\\')) {
        return '';
      }
    }
    return queryPart.length > 0 ? `${segs.join('/')}?${queryPart}` : segs.join('/');
  }

  /** 在当前管理员会话中读取插件仪表板目录，区分空目录与暂时失败。 */
  async fetchPluginDashboardMetadata(owner: number): Promise<MpPluginDashboardMeta[] | null> {
    if (!this.canConfigureSystem(owner)) { return []; }
    const reply = await this.get(['plugin', 'dashboard', 'meta'], {}, false, undefined, 10000);
    if (!this.canConfigureSystem(owner) || reply.status === 401 || reply.status === 403) { return []; }
    const parsed = parseJsonSafe(reply.body);
    if (reply.status !== 200 || asRec(parsed)?.['success'] === false || !hasArrayPayload(parsed)) { return null; }

    const cards: MpPluginDashboardMeta[] = [];
    const seen = new Set<string>();
    for (const value of unwrapArray(parsed)) {
      const row = asRec(value);
      const id = typeof row?.['id'] === 'string' ? row['id'] as string : '';
      const rawKey = row?.['key'];
      const key = typeof rawKey === 'string' ? rawKey : '';
      if (!id || !this.validPluginDashboardSegment(id) || !this.validPluginDashboardSegment(key) ||
        (rawKey !== undefined && rawKey !== null && typeof rawKey !== 'string')) { continue; }
      const identity = JSON.stringify([id, key]);
      if (seen.has(identity)) { continue; }
      seen.add(identity);
      cards.push({ id: id, key: key, name: strVal(row, 'name') || id });
    }
    return cards;
  }

  /** 读取插件卡片，兼容直接数据和 V3 信封，按目录身份验证收到的内容。 */
  async fetchPluginDashboardCard(owner: number, meta: MpPluginDashboardMeta): Promise<MpPluginDashboardData | null> {
    if (!this.canConfigureSystem(owner) || !meta.id || !this.validPluginDashboardSegment(meta.id) ||
      !this.validPluginDashboardSegment(meta.key)) { return null; }
    const path = ['plugin', 'dashboard', meta.id];
    if (meta.key) { path.push(meta.key); }
    const reply = await this.get(path, {}, false, undefined, 10000);
    if (!this.canConfigureSystem(owner) || reply.status === 401 || reply.status === 403 || reply.status === 404) { return null; }
    if (reply.status !== 200) { throw new Error('插件组件读取失败'); }
    const parsed = parseJsonSafe(reply.body);
    if (asRec(parsed)?.['success'] === false) { throw new Error('插件组件读取失败'); }
    const data = unwrapObject(parsed);
    if (!data || strVal(data, 'id', meta.id) !== meta.id || strVal(data, 'key') !== meta.key) { return null; }
    const mode = strVal(data, 'render_mode').trim().toLowerCase();
    if (mode && mode !== 'vuetify') { return null; }
    const elements = asArr(data['elements']);
    if (elements.length === 0) { return null; }
    const attrs = asRec(data['attrs']);
    return {
      name: strVal(data, 'name').trim() || meta.name,
      title: strVal(attrs, 'title').trim(),
      subtitle: strVal(attrs, 'subtitle').trim(),
      showBorder: boolVal(attrs, 'border', true),
      elements: elements
    };
  }

  /** 验证插件 ID 和卡片键只占 API URL 的一个路径段。 */
  private validPluginDashboardSegment(value: string): boolean {
    return value.length <= 160 && value !== '.' && value !== '..' && !/[\/\\%?#\u0000-\u001f\u007f]/.test(value);
  }

  /** 读取插件的原生或 Vue 配置文档。 */
  async fetchPluginFormJson(pluginId: string): Promise<string> {
    const resp = await this.get(['plugin', 'form', pluginId]);
    return resp.status === 200 ? resp.body : '{}';
  }

  async fetchPluginPageJson(pluginId: string): Promise<string> {
    const resp = await this.get(['plugin', 'page', pluginId]);
    return resp.status === 200 ? resp.body : '{}';
  }

  async savePluginFormModel(pluginId: string, fullModelJson: string): Promise<boolean> {
    const resp = await this.putJson(['plugin', pluginId], fullModelJson);
    return resp.status >= 200 && resp.status < 300;
  }

  /** 并发聚合同步范围内的媒体库封面，保持服务器优先顺序，兼容 image_list 并保留 Cookie 代理标记。 */
  async fetchMediaServerLibraries(ordered?: string[]): Promise<MpMediaServerLibrary[]> {
    const owner = this.settingsSessionGeneration();
    const servers = ordered ?? await this.orderedMediaServers();
    if (servers.length === 0 || owner !== this.settingsSessionGeneration()) { return []; }
    const typeByName = this.cachedMediaServers;
    const perServer = await Promise.all(servers.map(async (serverName: string): Promise<MpMediaServerLibrary[]> => {
      const q: Record<string, string> = {};
      q['server'] = serverName;
      q['hidden'] = 'true';
      const resp = await this.get(['mediaserver', 'library'], q);
      if (owner !== this.settingsSessionGeneration() || resp.status !== 200) { return []; }
      const arr = unwrapArray(parseJsonSafe(resp.body));
      const libs: MpMediaServerLibrary[] = [];
      for (let i = 0; i < arr.length; i++) {
        const r = asRec(arr[i]);
        if (!r) { continue; }
        const useCookies = boolVal(r, 'use_cookies', false);
        const imgList = asArr(r['image_list']);
        const firstImg = imgList.length > 0 ? String(imgList[0] ?? '') : '';
        const rawImg = strVal(r, 'image') || firstImg || strVal(r, 'poster') || strVal(r, 'thumb');
        const rawCount = r['item_count'] ?? r['count'] ?? r['total'];
        const parsedCount = rawCount !== undefined && rawCount !== null ? Number(rawCount) : -1;
        libs.push({
          id: strVal(r, 'item_id') || strVal(r, 'id', String(i)),
          name: strVal(r, 'name', '媒体库'),
          type: strVal(r, 'type', 'movie'),
          serverName: serverName,
          serverType: strVal(r, 'server_type') || typeByName.get(serverName) || serverName,
          imageUrl: this.resolveImageUrl(rawImg, useCookies),
          hasLocalCover: strVal(r, 'server_type') === 'local' && !!strVal(r, 'image'),
          itemCount: Number.isFinite(parsedCount) && parsedCount >= 0 ? Math.round(parsedCount) : undefined
        });
      }
      return libs;
    }));
    if (owner !== this.settingsSessionGeneration()) { return []; }
    const out: MpMediaServerLibrary[] = [];
    for (let s = 0; s < perServer.length; s++) {
      for (let i = 0; i < perServer[s].length; i++) {
        out.push(perServer[s][i]);
      }
    }
    return out;
  }

  /** 浏览媒体服务器条目（严格采用 V3 `start_index` 与 `limit` 分页参数，保留 `serverItemId` 与 `serverName`）。 */
  async browseMediaServerLibrary(serverName: string, libraryId: string, startIndex: number = 0, limit: number = 36): Promise<MpMediaItem[]> {
    try {
      return (await this.fetchMediaServerLibraryPage(serverName, libraryId, '', '', 'date_created', '', startIndex, limit)).items;
    } catch {
      return [];
    }
  }

  /** 兼容旧调用方的媒体库首屏入口，不复用其他分库的内容。 */
  async fetchMediaServerBrowse(serverName: string, libraryId: string): Promise<MpMediaItem[]> {
    return this.browseMediaServerLibrary(serverName, libraryId, 0, 36);
  }

  /** 兼容以一基页码调用的媒体库列表，底层统一换算为服务端原始偏移。 */
  async fetchMediaServerItems(serverName: string, libraryId: string, page: number = 1): Promise<MpMediaItem[]> {
    return this.fetchMediaServerBrowseFiltered(serverName, libraryId, '', 'DateCreated', '', page);
  }

  /** 在同一热门分区和筛选下读取指定页，失败由页面保留当前列表并重试。 */
  async fetchSubscribePopular(mediaType: string, page: number,
    filters: MpPopularSubscriptionFilters): Promise<MpPopularSubscriptionPage> {
    const q: Record<string, string> = {};
    q['stype'] = mediaType;
    q['page'] = String(page);
    q['count'] = '30';
    q['sort_type'] = filters.sort;
    if (filters.genreId > 0) { q['genre_id'] = String(filters.genreId); }
    if (filters.minRating > 0) { q['min_rating'] = String(filters.minRating); }
    const resp = await this.get(['subscribe', 'popular'], q);
    const parsed = parseJsonSafe(resp.body);
    if (resp.status !== 200 || !hasArrayPayload(parsed) || asRec(parsed)?.['success'] === false) {
      throw new Error('读取热门订阅失败');
    }
    const arr = unwrapArray(parsed);
    const out: MpPopularSubscription[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it = this.parseMediaItem(arr[i], 'subscribe_popular');
      const raw = asRec(arr[i]);
      if (it && raw) {
        const remoteId = it.mediaId || it.tmdbId || it.doubanId || strVal(raw, 'media_id');
        const key = JSON.stringify([
          it.source, remoteId || it.title, it.type, strVal(raw, 'season'), remoteId ? '' : it.year
        ]);
        out.push({ key, media: it, popularity: numVal(raw, 'popularity', 0) });
      }
    }
    return { items: out, hasMore: arr.length > 0 };
  }

  /** 使用后端关键词搜索和页码契约，传输或解码失败交给页面重试。 */
  async fetchSubscribeShares(page: number, count: number, name: string): Promise<MpSubscribeShareItem[]> {
    const q: Record<string, string> = {};
    q['page'] = String(page);
    q['count'] = String(count);
    if (name.trim().length > 0) { q['name'] = name.trim(); }
    const resp = await this.get(['subscribe', 'shares'], q);
    const parsed = parseJsonSafe(resp.body);
    if (resp.status !== 200 || !hasArrayPayload(parsed) || asRec(parsed)?.['success'] === false) {
      throw new Error('读取订阅分享失败');
    }
    const arr = unwrapArray(parsed);
    const out: MpSubscribeShareItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { throw new Error('订阅分享条目格式错误'); }
      const tmdbId = strVal(r, 'tmdbid') || strVal(r, 'tmdb_id');
      const doubanId = strVal(r, 'doubanid') || strVal(r, 'douban_id');
      out.push({
        id: numVal(r, 'id', -((page - 1) * count + i + 2)),
        name: strVal(r, 'name'),
        shareTitle: strVal(r, 'share_title') || strVal(r, 'name'),
        shareComment: strVal(r, 'share_comment') || strVal(r, 'description'),
        shareUser: strVal(r, 'share_user', '社区成员'),
        year: strVal(r, 'year'),
        type: strVal(r, 'type', '电影'),
        posterUrl: this.resolveImageUrl(strVal(r, 'poster') || strVal(r, 'backdrop')),
        count: numVal(r, 'count', 0),
        vote: numVal(r, 'vote', 0),
        tmdbId: tmdbId,
        doubanId: doubanId,
        mediaId: tmdbId ? `tmdb:${tmdbId}` : (doubanId ? `douban:${doubanId}` : ''),
        rawJson: JSON.stringify(r)
      });
    }
    return out;
  }

  /** 一键复用社区分享订阅（`POST /api/v1/subscribe/fork`）。 */
  async forkSubscribeShare(share: MpSubscribeShareItem): Promise<boolean> {
    const payload = share.rawJson && share.rawJson.length > 2
      ? share.rawJson
      : JSON.stringify({
        id: share.id,
        name: share.name,
        year: share.year,
        type: share.type,
        share_title: share.shareTitle,
        share_comment: share.shareComment,
        share_user: share.shareUser
      });
    const resp = await this.postJson(['subscribe', 'fork'], payload);
    return resp.status >= 200 && resp.status < 300;
  }

  /** 归一化人物详情端点前缀（支持 `tmdb` / `douban` / `bangumi` / `anilist`）。 */
  private personApiSegment(source: string): string {
    const clean = (source ?? '').trim().toLowerCase();
    if (clean === 'douban' || clean.includes('douban')) { return 'douban'; }
    if (clean === 'bangumi' || clean.includes('bangumi') || clean === 'bgm') { return 'bangumi'; }
    if (clean === 'anilist' || clean.includes('anilist')) { return 'anilist'; }
    return 'tmdb';
  }

  /** 获取多源演职员详情（自动路由至 `tmdb` / `douban` / `bangumi` / `anilist` 端点）。 */
  async fetchPersonDetail(personId: string, source: string = 'themoviedb'): Promise<MpPersonDetail | null> {
    const cleanId = stripKnownMediaPrefix(personId.trim());
    if (!cleanId) { return null; }
    const segment = this.personApiSegment(source);
    const resp = await this.get([segment, 'person', cleanId]);
    if (resp.status !== 200) { return null; }
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }
    const profileRaw = strVal(r, 'profile_path') || strVal(r, 'avatar') || strVal(r, 'image') || strVal(r, 'cover_url');
    return {
      id: strVal(r, 'id', cleanId),
      name: strVal(r, 'name') || strVal(r, 'title'),
      biography: strVal(r, 'biography') || strVal(r, 'overview') || strVal(r, 'summary'),
      birthday: strVal(r, 'birthday'),
      placeOfBirth: strVal(r, 'place_of_birth'),
      department: strVal(r, 'known_for_department') || strVal(r, 'career'),
      profileUrl: this.resolveImageUrl(profileRaw, boolVal(r, 'use_cookies', false))
    };
  }

  /** 获取多源演职员代表作品列表（自动路由至 `tmdb` / `douban` / `bangumi` / `anilist` 端点）。 */
  async fetchPersonCredits(personId: string, source: string = 'themoviedb'): Promise<MpMediaItem[]> {
    const cleanId = stripKnownMediaPrefix(personId.trim());
    if (!cleanId) { return []; }
    const segment = this.personApiSegment(source);
    const fallbackSrc = segment === 'tmdb' ? 'themoviedb' : segment;
    const resp = await this.get([segment, 'person', 'credits', cleanId]);
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpMediaItem[] = [];
    for (let i = 0; i < Math.min(arr.length, 24); i++) {
      const it = this.parseMediaItem(arr[i], fallbackSrc);
      if (it) { out.push(it); }
    }
    return out;
  }

  /** 只返回当前实例身份唯一且可无损写回的完整快照。 */
  async fetchUsers(): Promise<MpUserItem[]> {
    const owner = this.settingsSessionGeneration();
    const resp = await this.get(['user'], {}, true);
    const parsed = parseJsonSafe(resp.body);
    const wrapper = asRec(parsed);
    if (owner !== this.settingsSessionGeneration() || resp.status !== 200 ||
      (!Array.isArray(parsed) && !(wrapper && wrapper['success'] === true && Array.isArray(wrapper['data'])))) {
      throw new Error('用户列表读取失败');
    }
    const arr = unwrapArray(parsed);
    const out: MpUserItem[] = [];
    const ids = new Set<number>();
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r || typeof r['id'] !== 'number' || !Number.isSafeInteger(numVal(r, 'id')) || numVal(r, 'id') <= 0 ||
        ids.has(numVal(r, 'id')) || typeof r['name'] !== 'string' || !strVal(r, 'name').trim() ||
        typeof r['is_otp'] !== 'boolean' || typeof r['is_active'] !== 'boolean' || typeof r['is_superuser'] !== 'boolean' ||
        (r['settings'] !== null && !asRec(r['settings'])) || (r['permissions'] !== null && !asRec(r['permissions'])) ||
        (r['email'] !== null && typeof r['email'] !== 'string') || (r['avatar'] !== null && typeof r['avatar'] !== 'string')) {
        throw new Error('用户资料不完整');
      }
      ids.add(numVal(r, 'id'));
      const perms = asRec(r['permissions']);
      const features = perms ? asRec(perms['features']) : null;
      if (perms && ((perms['features'] !== undefined && !features) ||
        userCategories.some((item: string[]) => perms[item[0]] !== undefined && typeof perms[item[0]] !== 'boolean') ||
        (features && Object.keys(features).some((key: string) => typeof features[key] !== 'boolean')))) {
        throw new Error('用户权限格式错误');
      }
      const rawAvatar = strVal(r, 'avatar');
      out.push({
        id: numVal(r, 'id'),
        name: strVal(r, 'name'),
        email: strVal(r, 'email'),
        isActive: boolVal(r, 'is_active', true),
        isSuperuser: boolVal(r, 'is_superuser', false),
        avatar: rawAvatar.startsWith('data:') ? rawAvatar : this.resolveImageUrl(rawAvatar),
        isOtp: boolVal(r, 'is_otp', false),
        owner,
        permDiscovery: boolVal(perms, 'discovery', true),
        permSearch: boolVal(perms, 'search', true),
        permSubscribe: boolVal(perms, 'subscribe', true),
        permLibrary: boolVal(perms, 'library', false),
        permAgent: boolVal(perms, 'agent', false),
        permManage: boolVal(perms, 'manage', false),
        rawJson: JSON.stringify(r)
      });
    }
    return out;
  }

  /** 仅合并已编辑的字段，保持头像引用、数字渠道标识、二次验证与隐藏权限。 */
  private buildMergedUserPayload(payload: MpUserSavePayload, originalRawJson: string): string {
    const merged: Record<string, Object | null> = {};
    const orig = originalRawJson.length > 0 ? asRec(parseJsonSafe(originalRawJson)) : null;
    if (payload.owner !== this.settingsSessionGeneration() || !this.isSuperuser || !payload.name.trim() ||
      (payload.id === undefined ? (orig !== null || !payload.password.trim()) : (!orig || orig['id'] !== payload.id))) {
      throw new Error('请重新读取用户资料');
    }
    if (orig) {
      const keys = ['id', 'avatar', 'is_otp', 'settings', 'permissions'];
      for (let i = 0; i < keys.length; i++) { merged[keys[i]] = orig[keys[i]]; }
    }
    const current = orig !== null && strVal(orig, 'name').toLowerCase() === this.userName.toLowerCase();
    merged['name'] = payload.name.trim();
    merged['email'] = payload.email.trim() || null;
    merged['is_active'] = current ? boolVal(orig, 'is_active') : payload.isActive;
    merged['is_superuser'] = current ? boolVal(orig, 'is_superuser') : payload.isSuperuser;
    if (payload.password.length > 0) { merged['password'] = payload.password; }
    const profile: Record<string, string> = payload.profile ?? {};
    const settings: Record<string, Object | null> = asRec(merged['settings']) ?? {};
    const keys = ['nickname'].concat(userChannels.map((item: string[]) => item[0]));
    for (let i = 0; i < keys.length; i++) {
      const key = keys[i];
      if (profile[key] === undefined || profile[key] === String(settings[key] ?? '')) { continue; }
      const value = profile[key].trim();
      settings[key] = value.length > 0 || key === 'nickname' ? value : null;
      merged['settings'] = settings;
    }
    if (current || payload.isSuperuser) { return JSON.stringify(merged); }
    const perms: Record<string, Object> = asRec(merged['permissions']) ?? {};
    const features: Record<string, Object> = asRec(perms['features']) ?? {};
    const categories: Record<string, boolean> = {};
    categories['discovery'] = payload.permDiscovery;
    categories['search'] = payload.permSearch;
    categories['subscribe'] = payload.permSubscribe;
    categories['library'] = payload.permLibrary;
    categories['agent'] = payload.permAgent;
    categories['manage'] = payload.permManage;
    const search = MoviePilotRepository.isResourceSearchEnabled();
    const music = MoviePilotRepository.isMusicEnabled();
    for (let i = 0; i < userCategories.length; i++) {
      const key = userCategories[i][0];
      if (key === 'search' && !search) { continue; }
      // 与用户编辑页读入缺省值的口径一致，避免仅更新资料时改写未设置的权限。
      const defaultEnabled = key === 'discovery' || key === 'search' || key === 'subscribe';
      if (!orig || categories[key] !== boolVal(perms, key, defaultEnabled)) {
        perms[key] = categories[key];
        merged['permissions'] = perms;
      }
    }
    for (let i = 0; i < userFeatures.length; i++) {
      const key = userFeatures[i][0];
      if ((!search && (key.startsWith('search.') || key === 'manage.site' || key === 'manage.downloading')) ||
        (!music && key === 'subscribe.music')) { continue; }
      const value = payload.featurePermissions?.[key];
      if (orig && (value === undefined || value === boolVal(features, key, true))) { continue; }
      features[key] = value ?? true;
      perms['features'] = features;
      merged['permissions'] = perms;
    }
    return JSON.stringify(merged);
  }

  /** 过期回执和缺少明确业务成功标志的响应都不能关闭编辑器。 */
  private userWriteResult(owner: number, resp: NativeHttpResponse, message: string): MpOperationOutcome {
    const rec = asRec(parseJsonSafe(resp.body));
    if (owner !== this.settingsSessionGeneration()) { return { ok: false, message: '登录已切换' }; }
    const ok = resp.status >= 200 && resp.status < 300 && rec !== null && rec['success'] === true;
    return { ok, message: ok ? message : strVal(rec, 'message') || '用户操作失败，请稍后重试' };
  }

  /** 根据原始编号区分新增和更新，同一草稿只发送一次变更请求。 */
  async saveUser(payload: MpUserSavePayload, originalRawJson: string): Promise<MpOperationOutcome> {
    try {
      const body = this.buildMergedUserPayload(payload, originalRawJson);
      const create = payload.id === undefined;
      const resp = create ? await this.postJson(['user'], body, true) : await this.putJson(['user'], body, true);
      return this.userWriteResult(payload.owner, resp, create ? '已新增用户' : '已更新用户');
    } catch { return { ok: false, message: '保存失败，请检查登录状态和用户资料' }; }
  }

  /** 只能删除同一登录代次下的其他普通用户。 */
  async deleteUser(user: MpUserItem): Promise<MpOperationOutcome> {
    if (user.owner !== this.settingsSessionGeneration() || !this.isSuperuser || user.isSuperuser ||
      user.name.toLowerCase() === this.userName.toLowerCase() || user.id <= 0) {
      return { ok: false, message: '不能删除此用户' };
    }
    try {
      const resp = await this.deleteReq(['user', 'id', String(user.id)]);
      return this.userWriteResult(user.owner, resp, '已删除用户');
    } catch { return { ok: false, message: '删除用户失败，请稍后重试' }; }
  }

  /** 拉取消息时间线的一页。错误或切换会话返回 null，成功空页返回空列表。 */
  async fetchMessages(page: number, count: number): Promise<MpMessageItem[] | null> {
    const generation = this.nativePasskeySessionGeneration;
    if (!this.token) { return null; }
    const q: Record<string, string> = {};
    q['page'] = String(page);
    q['count'] = String(count);
    try {
      const resp = await this.get(['message', 'web'], q);
      if (resp.status !== 200 || generation !== this.nativePasskeySessionGeneration) { return null; }
      const parsed = parseJsonSafe(resp.body);
      if (!hasArrayPayload(parsed) || asRec(parsed)?.['success'] === false) { return null; }
      const out: MpMessageItem[] = [];
      for (const row of unwrapArray(parsed)) {
        const r = asRec(row);
        if (!r) { return null; }
        const title = strVal(r, 'title', strVal(r, 'role') === 'user' ? '我的消息' : '系统通知');
        const text = strVal(r, 'text') || strVal(r, 'content');
        const date = strVal(r, 'reg_time') || strVal(r, 'date');
        out.push({
          id: strVal(r, 'id') || JSON.stringify([date, title, text]),
          title: title,
          text: text,
          date: date,
          action: numVal(r, 'action', 0),
          image: this.resolveImageUrl(strVal(r, 'image') || strVal(r, 'poster')),
          category: strVal(r, 'mtype') || '系统'
        });
      }
      return out;
    } catch {
      return null;
    }
  }

  /** 在消息中心发送交互回复（`POST /api/v1/message/web`）。 */
  async sendWebMessage(text: string): Promise<boolean> {
    const clean = text.trim();
    if (!clean) { return false; }
    const q: Record<string, string> = {};
    q['text'] = clean;
    const bodyObj: Record<string, string> = {};
    bodyObj['text'] = clean;
    bodyObj['message'] = clean;
    const resp = await this.postJsonQuery(['message', 'web'], q, JSON.stringify(bodyObj));
    return resp.status >= 200 && resp.status < 300;
  }

  /** 获取可供管理的定时服务；网络错误或非 200 返回空数组以兼容既有调用方。 */
  async fetchSchedulers(): Promise<MpSchedulerItem[]> {
    return (await this.fetchSchedulersOrNull()) ?? [];
  }

  /** 关闭资源能力后不再提供对应定时任务，保留媒体库同步与元数据更新。 */
  private allowsScheduledJob(jobId: string): boolean {
    if (jobId === 'agent_heartbeat') { return this.appliedGlobalPolicy?.enabled === true; }
    return MoviePilotRepository.isResourceSearchEnabled() || !['cookiecloud', 'sitedata_refresh', 'subscribe_search',
      'new_subscribe_search', 'subscribe_search_queue', 'subscribe_refresh', 'transfer'].includes(jobId);
  }

  /** 获取可供管理的定时服务；兼容裸数组与 `{ success: true, data: [...] }` 包装，非 200 或失败回执返回 `null`。 */
  async fetchSchedulersOrNull(): Promise<MpSchedulerItem[] | null> {
    const resp = await this.fetchDashboardScheduleRaw(false);
    if (resp.status !== 200) { return null; }
    const parsed = parseJsonSafe(resp.body);
    let rows: Object[] | null = null;
    if (Array.isArray(parsed)) {
      rows = parsed as Object[];
    } else {
      const rec = asRec(parsed);
      if (rec && rec['success'] !== false && Array.isArray(rec['data'])) {
        rows = rec['data'] as Object[];
      }
    }
    if (!rows) { return null; }
    const out: MpSchedulerItem[] = [];
    for (let i = 0; i < rows.length; i++) {
      const r = asRec(rows[i]);
      if (!r) { continue; }
      if (!this.allowsScheduledJob(strVal(r, 'id'))) { continue; }
      const detail = asRec(r['progress_detail']);
      const rawStatus = strVal(r, 'status', '等待');
      const rawStatusI18n = strVal(r, 'status_i18n');
      const statusLower = rawStatus.toLowerCase();
      const statusI18nLower = rawStatusI18n.toLowerCase();
      const progressEnable = boolVal(r, 'progress_enable', false);
      const detailEnable = detail ? boolVal(detail, 'enable', false) : false;
      const detailStatus = strVal(detail, 'status');
      const running = statusLower.includes('running') || statusI18nLower.includes('running') ||
        rawStatus.includes('运行') || rawStatusI18n.includes('运行') ||
        progressEnable || detailEnable || detailStatus.toLowerCase() === 'running';
      const rawSuccess = detail ? detail['success'] : undefined;
      const progressSuccess: boolean | undefined = typeof rawSuccess === 'boolean' ? rawSuccess : undefined;
      const rawStartedAt = strVal(detail, 'started_at').trim();
      const rawFinishedAt = strVal(detail, 'finished_at').trim();
      const rawError = strVal(detail, 'error_i18n').trim() || strVal(detail, 'error').trim();
      out.push({
        id: strVal(r, 'id', String(i)),
        name: strVal(r, 'name'),
        provider: strVal(r, 'provider'),
        status: rawStatus,
        nextRun: strVal(r, 'next_run'),
        nameI18n: strVal(r, 'name_i18n'),
        statusI18n: rawStatusI18n,
        nextRunI18n: strVal(r, 'next_run_i18n'),
        progress: numVal(r, 'progress', 0),
        progressText: strVal(r, 'progress_text'),
        progressTextI18n: strVal(r, 'progress_text_i18n'),
        progressEnable: progressEnable,
        isRunning: running,
        progressStatus: detailStatus.length > 0 ? detailStatus : undefined,
        progressStartedAt: rawStartedAt.length > 0 ? rawStartedAt : undefined,
        progressFinishedAt: rawFinishedAt.length > 0 ? rawFinishedAt : undefined,
        progressSuccess: progressSuccess,
        progressError: rawError.length > 0 ? rawError : undefined
      });
    }
    return out;
  }

  /** 读取系统日志快照；后端已按新到旧返回，取最新 limit 行后按时间正序返回供结构化解析器归并多行日志。 */
  async fetchLiveLogs(limit: number = 400, logfile: string = 'moviepilot.log'): Promise<string[]> {
    const q: Record<string, string> = {};
    q['length'] = '-1';
    if (logfile.trim().length > 0) { q['logfile'] = logfile.trim(); }
    const resp = await this.get(['system', 'logging'], q);
    if (resp.status !== 200) { return []; }
    const lines = resp.body.split(/\r?\n/).filter((line: string) => line.trim().length > 0);
    return lines.slice(0, Math.max(1, limit)).reverse();
  }

  private static readonly RESOURCE_MODULE_IDS: string[] = [
    'indexermodule', 'subtitlemodule', 'filtermodule',
    'qbittorrentmodule', 'rtorrentmodule', 'transmissionmodule'
  ];

  /** 按后端稳定 ID 排除站点索引、站点字幕、资源过滤和下载器，避免依赖本地化名称。 */
  static allowsHealthModule(moduleId: string): boolean {
    return MoviePilotRepository.isResourceSearchEnabled() ||
      !MoviePilotRepository.RESOURCE_MODULE_IDS.includes(moduleId.trim().toLowerCase());
  }

  /** 拉取后端系统健康检查模块清单（`GET /api/v1/system/modulelist`）。 */
  async fetchSystemModuleList(): Promise<MpSystemModuleItem[]> {
    const resp = await this.get(['system', 'modulelist']);
    if (resp.status !== 200) { return []; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    const arr = root ? asArr(root['modules']) : [];
    const out: MpSystemModuleItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const id = strVal(r, 'id').trim();
      if (id.length === 0 || !MoviePilotRepository.allowsHealthModule(id)) { continue; }
      const nameI18n = strVal(r, 'name_i18n').trim();
      const name = strVal(r, 'name').trim();
      out.push({ id: id, name: nameI18n.length > 0 ? nameI18n : (name.length > 0 ? name : id) });
    }
    return out;
  }

  /** 对单个后端模块执行健康检查（`GET /api/v1/system/moduletest/{id}`），语义对齐 Web/iOS。 */
  async testSystemModule(moduleId: string): Promise<MpSystemModuleTestResult> {
    if (!MoviePilotRepository.allowsHealthModule(moduleId)) { return { state: 'disabled', message: '' }; }
    try {
      const resp = await this.get(['system', 'moduletest', moduleId]);
      if (resp.status < 200 || resp.status >= 300) {
        return { state: 'failed', message: `模块检测请求失败 (HTTP ${resp.status})` };
      }
      const raw = asRec(parseJsonSafe(resp.body));
      if (!raw) {
        return { state: 'failed', message: '模块检测响应解析失败' };
      }
      if (boolVal(raw, 'success', false)) {
        return { state: 'ok', message: '' };
      }
      const msg = strVal(raw, 'message').trim();
      if (msg.length > 0) {
        return { state: 'failed', message: msg };
      }
      return { state: 'disabled', message: '' };
    } catch {
      return { state: 'failed', message: '模块检测请求失败' };
    }
  }

  /** 严格读取通知等系统列表，嵌套扩展参数保留在原始对象中，不转换为可覆盖的字符串。 */
  async fetchSystemSettingList(key: string): Promise<MpSimpleSettingItem[]> {
    const valueArr = await this.fetchRawSettingArray(key);
    const out: MpSimpleSettingItem[] = [];
    for (let i = 0; i < valueArr.length; i++) {
      const r = valueArr[i];
      const cfg = asRec(r['config']);
      const cfgMap: Record<string, string> = {};
      if (cfg) {
        const cfgKeys = Object.keys(cfg);
        for (let k = 0; k < cfgKeys.length; k++) {
          const ck = cfgKeys[k];
          const cv = cfg[ck];
          if (typeof cv === 'string' || typeof cv === 'number' || typeof cv === 'boolean') {
            cfgMap[ck] = String(cv);
          }
        }
      }
      const rawSw = asArr(r['switchs']);
      const swList: string[] = [];
      for (let s = 0; s < rawSw.length; s++) {
        if (typeof rawSw[s] !== 'string') { throw new Error(`${key} 开关配置格式无效`); }
        const sv = String(rawSw[s] ?? '').trim();
        if (sv.length > 0) { swList.push(sv); }
      }
      out.push({
        name: strVal(r, 'name') || strVal(r, 'type') || `项 ${i + 1}`,
        type: strVal(r, 'type'),
        enabled: boolVal(r, 'enabled', true),
        detail: strVal(cfg, 'host') || strVal(r, 'download_path') || strVal(r, 'library_path') || (swList.length > 0 ? swList.join(' · ') : strVal(r, 'type')),
        config: cfgMap,
        switchs: swList,
        rawJson: JSON.stringify(r)
      });
    }
    return out;
  }

  /** 豆瓣正在热映与 Top250。 */
  async fetchDoubanShowing(page: number = 1): Promise<MpMediaItem[]> {
    return this.fetchRecommend('douban_showing', page);
  }

  async fetchDoubanTop250(page: number = 1): Promise<MpMediaItem[]> {
    return this.fetchRecommend('douban_movie_top250', page);
  }

  /**
   * 音乐榜单与专辑流（严格对齐 V3 真实端点与兜底路由）：
   * - `douban`：`/api/v1/recommend/music_douban`（回退 `douban_music_hot`）
   * - `weekly` / `listenbrainz`：`/api/v1/recommend/music_weekly`（回退 `listenbrainz_chart`）
   * - `hot` / `chart`：`/api/v1/music/explore?media_source=musicbrainz&mode=chart&entity=album&range_name=this_month`
   * - `new` / `fresh`：`/api/v1/music/explore?media_source=musicbrainz&mode=fresh&days=14`
   */
  async fetchMusicFeed(feed: string = 'douban', page: number = 1): Promise<MpMusicAlbum[]> {
    const q: Record<string, string> = {};
    q['page'] = String(page);
    let segs: string[] = ['recommend', 'music_douban'];
    let fallbackSegs: string[] = [];
    if (feed === 'douban') {
      fallbackSegs = ['recommend', 'douban_music_hot'];
    } else if (feed === 'weekly' || feed === 'listenbrainz') {
      segs = ['recommend', 'music_weekly'];
      fallbackSegs = ['recommend', 'listenbrainz_chart'];
    } else if (feed === 'hot' || feed === 'chart') {
      segs = ['music', 'explore'];
      q['media_source'] = 'musicbrainz';
      q['mode'] = 'chart';
      q['entity'] = 'album';
      q['range_name'] = 'this_month';
      q['count'] = '30';
    } else if (feed === 'new' || feed === 'fresh') {
      segs = ['music', 'explore'];
      q['media_source'] = 'musicbrainz';
      q['mode'] = 'fresh';
      q['days'] = '14';
      q['count'] = '30';
    }
    let resp = await this.get(segs, q);
    if (resp.status !== 200 && fallbackSegs.length > 0) {
      resp = await this.get(fallbackSegs, q);
    }
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    return this.parseMusicAlbumCards(arr, feed);
  }

  private parseMusicAlbumCards(arr: Object[], fallbackFeed: string): MpMusicAlbum[] {
    const out: MpMusicAlbum[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const title = strVal(r, 'title') || strVal(r, 'name');
      if (!title) { continue; }
      const artistsArr = asArr(r['artists']);
      let firstArtist = '';
      if (artistsArr.length > 0) {
        const aRec = asRec(artistsArr[0]);
        firstArtist = aRec ? strVal(aRec, 'name') : String(artistsArr[0] ?? '');
      }
      const artistIdsArr = asArr(r['artist_ids']);
      const firstArtistId = artistIdsArr.length > 0 ? String(artistIdsArr[0] ?? '').trim() : strVal(r, 'artist_id');
      const rawMediaSource = normalizeMediaSourceCode(strVal(r, 'media_source')) ||
        (fallbackFeed === 'douban' ? 'doubanmusic' : 'musicbrainz');
      const mediaId = stripKnownMediaPrefix(strVal(r, 'media_id') || strVal(r, 'douban_id') || strVal(r, 'id'));
      const albumId = stripKnownMediaPrefix(strVal(r, 'album_id')) || mediaId;
      const releaseId = strVal(r, 'musicbrainz_release_id').trim();
      const uniqueKey = `${rawMediaSource}|${albumId || mediaId || title}_${i}`;
      const dedupeKey = (albumId || mediaId).length > 0 ? `${rawMediaSource}|${albumId || mediaId}` : uniqueKey;
      if (seen.has(dedupeKey)) { continue; }
      seen.add(dedupeKey);
      out.push({
        id: albumId || mediaId || `music_${i}`,
        title: title,
        artist: strVal(r, 'artist') || firstArtist || strVal(r, 'singer') || strVal(r, 'subtitle'),
        year: strVal(r, 'year'),
        coverUrl: this.resolveImageUrl(
          strVal(r, 'cover_url') || strVal(r, 'poster_path') || strVal(r, 'cover') || strVal(r, 'image')
        ),
        rating: numVal(r, 'vote_average', numVal(r, 'rating', 0)),
        source: fallbackFeed,
        mediaSource: rawMediaSource,
        mediaId: mediaId,
        albumId: albumId,
        releaseId: releaseId,
        artistId: firstArtistId
      });
    }
    return out;
  }

  /** 查询音乐专辑详情与完整曲目列表（`GET /api/v1/music/album/{id}`）。 */
  async fetchMusicAlbumDetail(
    albumId: string,
    mediaSource: string = 'musicbrainz',
    releaseId: string = ''
  ): Promise<MpMusicAlbumDetail | null> {
    const cleanId = stripKnownMediaPrefix(albumId);
    if (!cleanId) { return null; }
    const normSrc = normalizeMediaSourceCode(mediaSource) || 'musicbrainz';
    const q: Record<string, string> = {
      'media_source': normSrc
    };
    const cleanRelease = releaseId.trim();
    if (
      normSrc === 'musicbrainz' &&
      /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(cleanRelease)
    ) {
      q['musicbrainz_release_id'] = cleanRelease;
    }
    const resp = await this.get(['music', 'album', cleanId], q);
    if (resp.status !== 200) { return null; }
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }

    const artistsArr = asArr(r['artists']);
    let firstArtist = '';
    if (artistsArr.length > 0) {
      const aRec = asRec(artistsArr[0]);
      firstArtist = aRec ? strVal(aRec, 'name') : String(artistsArr[0] ?? '');
    }
    const artistIdsArr = asArr(r['artist_ids']);
    const firstArtistId = artistIdsArr.length > 0 ? String(artistIdsArr[0] ?? '').trim() : strVal(r, 'artist_id');
    const resolvedArtist = strVal(r, 'artist') || firstArtist;
    const resolvedTitle = strVal(r, 'title') || strVal(r, 'name', '音乐专辑');
    const resolvedCover = this.resolveImageUrl(
      strVal(r, 'cover_url') || strVal(r, 'poster_path') || strVal(r, 'cover') || strVal(r, 'image')
    );
    const resolvedSrc = normalizeMediaSourceCode(strVal(r, 'media_source')) || normSrc;
    const resolvedMediaId = stripKnownMediaPrefix(strVal(r, 'media_id')) || cleanId;

    const tracksRaw = asArr(r['tracks']);
    const tracks: MpMusicTrackItem[] = [];
    for (let i = 0; i < tracksRaw.length; i++) {
      const tr = asRec(tracksRaw[i]);
      if (!tr) { continue; }
      const trArtists = asArr(tr['artists']);
      let trFirstArtist = '';
      if (trArtists.length > 0) {
        const taRec = asRec(trArtists[0]);
        trFirstArtist = taRec ? strVal(taRec, 'name') : String(trArtists[0] ?? '');
      }
      const trMediaSrc = normalizeMediaSourceCode(strVal(tr, 'media_source')) || resolvedSrc;
      const trMediaId = stripKnownMediaPrefix(strVal(tr, 'media_id') || strVal(tr, 'id'));
      tracks.push({
        id: trMediaId || `${cleanId}_track_${i + 1}`,
        mediaSource: trMediaSrc,
        mediaId: trMediaId,
        title: strVal(tr, 'title') || strVal(tr, 'name', `曲目 ${i + 1}`),
        artist: strVal(tr, 'artist') || trFirstArtist || resolvedArtist,
        album: resolvedTitle,
        trackNumber: Math.round(numVal(tr, 'track_number', i + 1)),
        discNumber: Math.round(numVal(tr, 'disc_number', 1)),
        durationSec: Math.round(numVal(tr, 'duration', 0)),
        year: strVal(tr, 'year') || strVal(r, 'year'),
        coverUrl: this.resolveImageUrl(strVal(tr, 'cover_url') || strVal(tr, 'poster_path')) || resolvedCover
      });
    }

    return {
      id: cleanId,
      mediaId: resolvedMediaId,
      releaseId: strVal(r, 'musicbrainz_release_id', cleanRelease),
      title: resolvedTitle,
      artist: resolvedArtist,
      artistId: firstArtistId,
      albumType: strVal(r, 'album_type'),
      releaseDate: strVal(r, 'release_date') || strVal(r, 'year'),
      year: strVal(r, 'year'),
      overview: strVal(r, 'overview'),
      coverUrl: resolvedCover,
      mediaSource: resolvedSrc,
      totalTracks: Math.round(numVal(r, 'total_tracks', tracks.length)),
      tracks: tracks
    };
  }

  /** 查询音乐艺术家详情与其代表专辑列表（`GET /api/v1/music/artist/{id}` & `/albums`）。 */
  async fetchMusicArtistDetail(
    artistId: string,
    mediaSource: string = 'musicbrainz'
  ): Promise<MpMusicArtistDetail | null> {
    const cleanId = stripKnownMediaPrefix(artistId);
    if (!cleanId) { return null; }
    const normSrc = normalizeMediaSourceCode(mediaSource) || 'musicbrainz';
    const q: Record<string, string> = { 'media_source': normSrc };
    const albumsQ: Record<string, string> = { 'media_source': normSrc, 'page': '1', 'count': '30' };
    const results = await Promise.all([
      this.get(['music', 'artist', cleanId], q),
      this.get(['music', 'artist', cleanId, 'albums'], albumsQ)
    ]);
    const infoResp = results[0];
    const albumsResp = results[1];
    const infoRec = infoResp.status === 200 ? unwrapObject(parseJsonSafe(infoResp.body)) : null;
    const albumsArr = albumsResp.status === 200 ? unwrapArray(parseJsonSafe(albumsResp.body)) : [];
    if (!infoRec && albumsArr.length === 0) {
      return null;
    }
    return {
      id: cleanId,
      name: strVal(infoRec, 'name') || strVal(infoRec, 'title', '艺术家'),
      country: strVal(infoRec, 'area') || strVal(infoRec, 'country'),
      lifeSpan: strVal(infoRec, 'life_span'),
      overview: strVal(infoRec, 'overview'),
      imageUrl: this.resolveImageUrl(
        strVal(infoRec, 'image_url') || strVal(infoRec, 'poster_path') || strVal(infoRec, 'avatar')
      ),
      mediaSource: normSrc,
      albums: this.parseMusicAlbumCards(albumsArr, normSrc)
    };
  }

  /** 以“至少收录一首”查询专辑；不传总曲数，避免部分入库被当成整张缺失。 */
  private async hasMusicAlbumTracks(album: MpMusicAlbumDetail): Promise<boolean> {
    const source = normalizeMediaSourceCode(album.mediaSource);
    const id = stripKnownMediaPrefix(album.mediaId || album.id);
    if (!source || !id || !album.title.trim()) { return false; }
    const item: Record<string, Object> = {
      'music_type': 'album', 'media_source': source, 'media_id': id, 'title': album.title,
      'album': album.title, 'artist': album.artist, 'artists': album.artist ? [album.artist] : []
    };
    const body: Record<string, Object> = { 'items': [item] };
    const response = await this.postJson(['music', 'library', 'status'], JSON.stringify(body));
    // 旧服务器没有批量接口时仍需逐曲查到实际条目，不能按专辑名直接播放。
    if (response.status === 404 || response.status === 405) { return true; }
    if (response.status !== 200) { return false; }
    const status = asRec(unwrapArray(parseJsonSafe(response.body))[0]);
    return status !== null && status['exists'] === true && strVal(status, 'media_id') === id &&
      normalizeMediaSourceCode(strVal(status, 'media_source')) === source;
  }

  /** 匹配库内单曲的标题、艺术家和专辑；只有条目 ID 与所属服务都明确时才允许播放。 */
  private async matchLibraryTrack(
    album: MpMusicAlbumDetail, track: MpMusicTrackItem, candidates: MpMediaItem[], current: () => boolean
  ): Promise<MpMediaItem | null> {
    const title = track.title.trim().toLowerCase();
    const artist = (track.artist || album.artist).trim().toLowerCase();
    const name = album.title.trim().toLowerCase();
    if (!title || !artist || !name) { return null; }
    const subtitle = artist + ' · ' + name;
    for (const item of candidates) {
      const id = (item.serverItemId ?? '').trim();
      if (!item.inLibrary || !id || !item.serverName.trim() || item.type !== '音乐' ||
        item.title.trim().toLowerCase() !== title) { continue; }
      const found = item.subtitle.trim().toLowerCase();
      if (found === subtitle) { return item; }
      // 部分音乐服务的搜索摘要只含歌手，须再从条目详情确认专辑，避免同名录音串库。
      if (found === artist && current()) {
        const detail = await this.fetchMediaServerDetail(id, item.serverName);
        if (detail && detail.itemType.toLowerCase() === 'audio' && detail.itemId === id &&
          detail.subtitle.trim().toLowerCase() === subtitle) { return item; }
      }
    }
    return null;
  }

  /** 只查库内条目，不提前创建播放会话；按原曲序返回已核实项，切换账号或专辑后停止查询。 */
  async fetchMusicAlbumMatches(album: MpMusicAlbumDetail, active: () => boolean): Promise<Map<number, MpMediaItem>> {
    const owner = this.settingsSessionGeneration();
    const current = (): boolean => active() && owner === this.settingsSessionGeneration() && MoviePilotRepository.isMusicEnabled();
    const matches = new Map<number, MpMediaItem>();
    if (!current() || album.tracks.length === 0 || (await this.fetchMediaServerClients()).length === 0 ||
      !current() || !(await this.hasMusicAlbumTracks(album)) || !current()) { return matches; }
    // 一次按专辑取回能匹配的歌曲；只对未命中的曲目补查，限制同时请求的数量。
    const grouped = await this.searchMedia(album.title, 'library', '', [], ['音乐']).catch((): MpMediaItem[] => []);
    const used = new Set<string>();
    for (let i = 0; i < album.tracks.length && current(); i += 3) {
      const tracks = album.tracks.slice(i, i + 3);
      const results = await Promise.all(tracks.map(async (track: MpMusicTrackItem): Promise<MpMediaItem | null> => {
        try {
          const hit = await this.matchLibraryTrack(album, track, grouped, current);
          if (hit || !current() || !track.title.trim()) { return hit; }
          const items = await this.searchMedia(track.title, 'library', '', [], ['音乐']);
          return await this.matchLibraryTrack(album, track, items, current);
        } catch { return null; }
      }));
      for (let j = 0; j < results.length; j++) {
        const item = results[j];
        if (!item) { continue; }
        const key = JSON.stringify([item.serverName, item.serverItemId]);
        if (used.has(key)) { continue; }
        used.add(key);
        matches.set(i + j, item);
      }
    }
    return current() ? matches : new Map<number, MpMediaItem>();
  }

  /** 查询指定音乐专辑是否已订阅（`POST /api/v1/media/status`）。 */
  async checkMusicAlbumSubscribed(mediaId: string, mediaSource: string = 'musicbrainz'): Promise<boolean> {
    const cleanId = stripKnownMediaPrefix(mediaId);
    if (!cleanId) { return false; }
    const normSrc = normalizeMediaSourceCode(mediaSource) || 'musicbrainz';
    const itemObj: Record<string, string> = {
      'media_source': normSrc,
      'media_id': cleanId,
      'mtype': '音乐'
    };
    const resp = await this.postJson(['media', 'status'], JSON.stringify([itemObj]));
    if (resp.status !== 200) { return false; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    if (arr.length === 0) { return false; }
    const first = asRec(arr[0]);
    return boolVal(first, 'subscribed', false);
  }

  /** 添加音乐专辑订阅（`POST /api/v1/subscribe/`），并返回新建订阅 ID。 */
  async subscribeMusicAlbumWithId(album: MpMusicAlbumDetail): Promise<MpSubscribeMutationResult> {
    const cleanId = stripKnownMediaPrefix(album.mediaId || album.id);
    if (!cleanId) { return { ok: false, message: '专辑缺少有效媒体标识', id: 0 }; }
    const payload: Record<string, Object> = {
      'name': album.title,
      'type': '音乐',
      'music_type': 'album',
      'media_source': normalizeMediaSourceCode(album.mediaSource) || 'musicbrainz',
      'media_id': cleanId
    };
    if (album.year.length > 0) {
      payload['year'] = album.year;
    }
    if (album.totalTracks > 0) {
      payload['total_tracks'] = album.totalTracks;
    }
    const resp = await this.postJson(['subscribe'], JSON.stringify(payload), true);
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = this.settingsWriteSucceeded(resp);
    const dataRec = rec ? asRec(rec['data']) : null;
    const subId = ok ? numVal(dataRec, 'id', 0) : 0;
    if (ok) {
      this.invalidateSubscriptionsCache();
    }
    const msg = strVal(rec, 'message') || (ok ? '已添加音乐专辑订阅' : '订阅专辑失败');
    return { ok: ok, message: msg, id: subId };
  }

  /** 添加音乐专辑订阅（`POST /api/v1/subscribe/`）。 */
  async subscribeMusicAlbum(album: MpMusicAlbumDetail): Promise<boolean> {
    const res = await this.subscribeMusicAlbumWithId(album);
    return res.ok;
  }

  /** 取消音乐专辑订阅（`DELETE /api/v1/subscribe/media/{id}`）。 */
  async unsubscribeMusicAlbum(mediaId: string, mediaSource: string = 'musicbrainz'): Promise<boolean> {
    const cleanId = stripKnownMediaPrefix(mediaId);
    if (!cleanId) { return false; }
    const q: Record<string, string> = {
      'media_source': normalizeMediaSourceCode(mediaSource) || 'musicbrainz',
      'mtype': '音乐'
    };
    const resp = await this.deleteReq(['subscribe', 'media', cleanId], q);
    if (resp.status >= 200 && resp.status < 300) {
      this.invalidateSubscriptionsCache();
      return true;
    }
    return false;
  }

  /** 媒体库精细浏览（严格使用 `start_index` 与 `limit` 参数，完整保留 `serverItemId` 与 `serverName`）。 */
  async fetchMediaServerBrowseFiltered(
    serverName: string,
    libraryId: string,
    keyword: string = '',
    sortBy: string = 'DateCreated',
    genre: string = '',
    page: number = 1
  ): Promise<MpMediaItem[]> {
    const limit = 48;
    try {
      return (await this.fetchMediaServerLibraryPage(
        serverName, libraryId, '', keyword, sortBy, genre, Math.max(0, (page - 1) * limit), limit
      )).items;
    } catch {
      return [];
    }
  }

  /**
   * 读取媒体库专辑下的全部音频曲目（与 Web 本地/Emby/Navidrome 契约对齐）：
   * - Navidrome 优先调用 `season-episodes`；
   * - 本地 / Emby / Jellyfin / Plex 分页调用 `browse?parent_id=...&item_type=Audio`；
   * - browse 为空时回退 `season-episodes` 兼容旧服务。
   */
  async fetchMediaServerAlbumTracks(
    server: string,
    albumId: string,
    serverType: string = ''
  ): Promise<MpMediaServerEpisode[]> {
    const cleanServer = server.trim();
    const cleanAlbumId = albumId.trim();
    if (!cleanServer || !cleanAlbumId) { return []; }

    if (prefersSeasonEpisodesForAlbumTracks(serverType)) {
      const direct = await this.fetchMediaServerSeasonEpisodes(cleanAlbumId, cleanServer);
      if (direct.length > 0) {
        return filterAndSortAlbumTracks(direct);
      }
    }

    const pageSize = 100;
    let startIndex = 0;
    const collected: MpMediaServerEpisode[] = [];
    for (let page = 0; page < 20; page++) {
      const response = await this.get(['mediaserver', 'browse'], {
        'server': cleanServer,
        'parent_id': cleanAlbumId,
        'item_type': 'Audio',
        'start_index': String(startIndex),
        'limit': String(pageSize)
      });
      if (response.status !== 200) { break; }
      const body = parseJsonSafe(response.body);
      const root = asRec(body);
      if (root && root['success'] === false) { break; }
      const data = (root ? asRec(root['data']) : null) ?? root;
      const rawItems = unwrapArray(body);
      if (rawItems.length === 0) { break; }
      for (let i = 0; i < rawItems.length; i++) {
        const track = this.parseMediaServerEpisodeCard(rawItems[i], cleanServer);
        if (track) {
          collected.push(track);
        }
      }
      const nextStartIndex = data ? numVal(data, 'next_start_index', startIndex + rawItems.length) : startIndex + rawItems.length;
      const total = data ? numVal(data, 'total_count', numVal(data, 'total', nextStartIndex)) : nextStartIndex;
      const explicitMore = data ? data['has_more'] : undefined;
      const hasMore = typeof explicitMore === 'boolean' ? explicitMore : nextStartIndex < total;
      if (!hasMore || nextStartIndex <= startIndex) { break; }
      startIndex = nextStartIndex;
    }

    const sorted = filterAndSortAlbumTracks(collected);
    if (sorted.length > 0) {
      return sorted;
    }

    if (!prefersSeasonEpisodesForAlbumTracks(serverType)) {
      const fallback = await this.fetchMediaServerSeasonEpisodes(cleanAlbumId, cleanServer);
      if (fallback.length > 0) {
        return filterAndSortAlbumTracks(fallback);
      }
    }
    return [];
  }

  /** 完整分页浏览媒体库，首屏与续页均显式传递库类型、排序、搜索、风格、观看状态、年份与排序方向。 */
  async fetchMediaServerLibraryPage(
    serverName: string,
    libraryId: string,
    libraryType: string = '',
    keyword: string = '',
    sortBy: string = 'date_created',
    genre: string = '',
    startIndex: number = 0,
    limit: number = 48,
    playedStateOrParentId: string = '',
    yearOrUnplayedOnly: string | boolean = '',
    sortOrder: string = ''
  ): Promise<MpMediaServerBrowsePage> {
    const start = Math.max(0, Math.floor(startIndex));
    const pageSize = Math.max(1, Math.min(100, Math.floor(limit)));
    const q = mediaServerLibraryParams(serverName, libraryId, libraryType, keyword, genre);
    const cleanNinth = playedStateOrParentId.trim();
    const lowerNinth = cleanNinth.toLowerCase();
    if (lowerNinth === 'played' || lowerNinth === 'watched') {
      q['played_filter'] = 'played';
    } else if (lowerNinth === 'unplayed' || lowerNinth === 'unwatched') {
      q['played_filter'] = 'unplayed';
    } else if (cleanNinth.length > 0 && lowerNinth !== 'all') {
      // 合集 ID 属于父条目，和媒体库 ID 分开传递。
      q['parent_id'] = cleanNinth;
    }
    if (typeof yearOrUnplayedOnly === 'boolean') {
      if (yearOrUnplayedOnly) { q['played_filter'] = 'unplayed'; }
    } else {
      const cleanYear = yearOrUnplayedOnly.trim();
      if (cleanYear.length > 0 && cleanYear.toLowerCase() !== 'all') {
        q['year'] = cleanYear;
      }
    }
    const sortAliases: Record<string, string> = {
      'datecreated': 'date_created', 'premieredate': 'premiere_date',
      'communityrating': 'rating', 'sortname': 'name'
    };
    const normalizedSort = sortBy.trim().toLowerCase();
    q['sort_by'] = sortAliases[normalizedSort] || normalizedSort || 'date_created';
    const normalizedOrder = sortOrder.trim().toLowerCase();
    if (normalizedOrder === 'asc' || normalizedOrder === 'ascending') {
      q['sort_order'] = 'asc';
    } else if (normalizedOrder === 'desc' || normalizedOrder === 'descending') {
      q['sort_order'] = 'desc';
    } else {
      q['sort_order'] = q['sort_by'] === 'name' ? 'asc' : 'desc';
    }
    q['start_index'] = String(start);
    q['limit'] = String(pageSize);
    const resp = await this.get(['mediaserver', 'browse'], q);
    if (resp.status !== 200) { throw new Error(`媒体库加载失败（HTTP ${resp.status}）`); }
    const parsed = parseJsonSafe(resp.body);
    const root = asRec(parsed);
    if (root && root['success'] === false) { throw new Error('媒体库请求未成功'); }
    const data = (root ? asRec(root['data']) : null) ?? root;
    const arr = unwrapArray(parsed);
    const out: MpMediaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it = this.parseMediaItem(arr[i], 'mediaserver');
      if (it) {
        it.inLibrary = true;
        if (!it.serverName) { it.serverName = serverName; }
        if (!it.serverItemId && it.id.length > 0) { it.serverItemId = it.id; }
        out.push(it);
      }
    }
    const nextStartIndex = data ? numVal(data, 'next_start_index', start + arr.length) : start + arr.length;
    const total = data ? numVal(data, 'total_count', numVal(data, 'total', nextStartIndex)) : nextStartIndex;
    const explicitMore = data ? data['has_more'] : undefined;
    return {
      items: out,
      totalCount: Math.max(0, total),
      nextStartIndex,
      hasMore: typeof explicitMore === 'boolean' ? explicitMore : nextStartIndex < total
    };
  }

  /** 读取后端全库字母位置。旧后端和不支持的分库继续使用普通分页。 */
  async fetchMediaServerBrowseIndex(
    library: MpMediaServerLibrary, keyword: string, genre: string, refresh: boolean = false
  ): Promise<MpMediaServerBrowseIndexEntry[]> {
    const q = mediaServerLibraryParams(library.serverName, library.id, library.type, keyword, genre);
    q['sort_order'] = 'asc';
    if (refresh) { q['refresh'] = 'true'; }
    const resp = await this.get(['mediaserver', 'browse', 'index'], q, false, undefined, 60000);
    if (resp.status !== 200) { return []; }
    const root = asRec(parseJsonSafe(resp.body));
    const data = root ? asRec(root['data']) : null;
    const rows = data ? asArr(data['entries']) : [];
    const result: MpMediaServerBrowseIndexEntry[] = [];
    for (let i = 0; i < rows.length; i++) {
      const row = asRec(rows[i]);
      const letter = strVal(row, 'letter');
      const itemId = strVal(row, 'item_id');
      const offset = numVal(row, 'offset', -1);
      if (/^[#A-Z]$/.test(letter) && itemId.length > 0 && Number.isInteger(offset) && offset >= 0) {
        result.push({ letter, offset, itemId });
      }
    }
    return result;
  }

  /** 拉取媒体服务器指定媒体库支持的风格与年份筛选项（`GET /api/v1/mediaserver/filters`）。 */
  async fetchMediaServerFilterOptions(serverName: string, libraryId: string): Promise<MpMediaServerFilterOptions> {
    const empty: MpMediaServerFilterOptions = { genres: [], years: [] };
    if (!serverName.trim()) { return empty; }
    try {
      const q: Record<string, string> = {};
      q['server'] = serverName.trim();
      if (libraryId.trim().length > 0) {
        q['library_id'] = libraryId.trim();
      }
      const resp = await this.get(['mediaserver', 'filters'], q);
      if (resp.status !== 200) { return empty; }
      const root = asRec(parseJsonSafe(resp.body));
      const data = (root ? asRec(root['data']) : null) ?? root;
      if (!data) { return empty; }
      const rawGenres = asArr(data['genres']);
      const rawYears = asArr(data['years']);
      const genres: string[] = [];
      for (let i = 0; i < rawGenres.length; i++) {
        const g = typeof rawGenres[i] === 'string' ? (rawGenres[i] as string).trim() : String(rawGenres[i] ?? '').trim();
        if (g.length > 0 && !genres.includes(g)) { genres.push(g); }
      }
      const years: string[] = [];
      for (let i = 0; i < rawYears.length; i++) {
        const y = typeof rawYears[i] === 'string' ? (rawYears[i] as string).trim() : String(rawYears[i] ?? '').trim();
        if (y.length > 0 && !years.includes(y)) { years.push(y); }
      }
      return { genres: genres, years: years };
    } catch {
      return empty;
    }
  }

  /** 将相对路径或反代协议失配的 `/api/v1/...` 绝对地址安全对齐至当前实例根地址，并执行严格同源守卫。 */
  private resolveTrustedSameOriginUrl(rawUrl: string): string {
    const trimmed = (rawUrl ?? '').trim();
    if (!trimmed || !this.baseUrl) {
      return '';
    }
    const rebased = RustCoreBridge.rebaseInstanceApiUrl(this.baseUrl, trimmed);
    const candidate = rebased.length > 0
      ? rebased
      : ((trimmed.startsWith('http://') || trimmed.startsWith('https://'))
        ? trimmed
        : `${this.baseUrl}${trimmed.startsWith('/') ? '' : '/'}${trimmed}`);
    if (!RustCoreBridge.serverAddressContains(this.baseUrl, candidate)) {
      return '';
    }
    return candidate;
  }

  /**
   * 构造供 `本机媒体代理` 使用的同源鉴权请求头（`Cookie` + `Authorization`）：
   * 仅当目标地址通过 `RustCoreBridge.serverAddressContains` 同源校验时附加凭据，绝不拼接 `?token=`。
   */
  buildPlaybackHeaders(targetUrl: string): Record<string, string> {
    const headers: Record<string, string> = {};
    if (!this.baseUrl || !targetUrl || !RustCoreBridge.serverAddressContains(this.baseUrl, targetUrl)) {
      return headers;
    }
    const cookieHeader = this.transport.getCookieHeaderForUrl(targetUrl);
    if (cookieHeader.length > 0) {
      headers['Cookie'] = cookieHeader;
    }
    if (this.token.length > 0) {
      headers['Authorization'] = `Bearer ${this.token}`;
    }
    return headers;
  }

  private inferSubtitleFormat(subtitleId: string, url: string): string {
    const probe = `${subtitleId} ${url.split('?')[0]}`.toLowerCase();
    if (probe.includes('.ass')) { return 'ass'; }
    if (probe.includes('.ssa')) { return 'ssa'; }
    if (probe.includes('.vtt')) { return 'vtt'; }
    return 'srt';
  }

  private async parseStreamManifestResponse(
    r: Record<string, Object>,
    fallbackItemId: string,
    fallbackServer: string,
    fallbackMediaSourceId: string,
    opened: number,
    owner: number
  ): Promise<MpVideoStreamInfo | null> {
    let rawUrl = strVal(r, 'content_url') || strVal(r, 'url') || strVal(r, 'stream_url') || strVal(r, 'direct_url');
    if (!rawUrl && this.baseUrl.length > 0) {
      const sq: Record<string, string> = {};
      const resolvedId = strVal(r, 'item_id', fallbackItemId);
      sq['itemid'] = resolvedId;
      if (fallbackServer.length > 0) { sq['server'] = fallbackServer; }
      if (fallbackMediaSourceId.length > 0) { sq['media_source_id'] = fallbackMediaSourceId; }
      rawUrl = RustCoreBridge.buildV3EndpointUrl(this.baseUrl, ['mediaserver', 'stream'], sq);
    }
    const fullUrl = this.resolveTrustedSameOriginUrl(rawUrl);
    if (!fullUrl) {
      return null;
    }
    const rawStrm = strVal(r, 'strm_url');
    const parsedStrm = rawStrm.length > 0 ? RustCoreBridge.parseStrmContent(rawStrm) : null;
    const strmUrl = parsedStrm ? parsedStrm.url : '';
    const strmDirectEnabled = AppStorage.get<boolean>('mp_playback_strm_direct') ?? true;
    const serverDirectEnabled = AppStorage.get<boolean>('mp_playback_direct_play') ?? true;
    const sameOriginHeaders = this.buildPlaybackHeaders(fullUrl);
    const resolvedServer = strVal(r, 'server', fallbackServer);

    const candidates: PlaybackRouteCandidate[] = [];
    const routesRaw = asArr(r['playback_routes']);
    for (let i = 0; i < routesRaw.length; i++) {
      const rr = asRec(routesRaw[i]);
      if (!rr) { continue; }
      const kind = strVal(rr, 'kind').trim();
      const rawRouteUrl = strVal(rr, 'url').trim();
      if (!kind || !rawRouteUrl) { continue; }
      let resolvedRouteUrl = rawRouteUrl;
      if (kind === 'mp_proxy') {
        const trusted = this.resolveTrustedSameOriginUrl(rawRouteUrl);
        if (!trusted) { continue; }
        resolvedRouteUrl = trusted;
      }
      const routeHeaders: Record<string, string> = {};
      if (kind === 'strm_direct' && parsedStrm && resolvedRouteUrl === parsedStrm.url) {
        const names = Object.keys(parsedStrm.headers);
        for (let j = 0; j < names.length; j++) {
          routeHeaders[names[j]] = parsedStrm.headers[names[j]];
        }
      }
      const hdrRec = asRec(rr['headers']);
      if (hdrRec) {
        const hKeys = Object.keys(hdrRec);
        for (let j = 0; j < hKeys.length; j++) {
          const hk = hKeys[j];
          const hv = strVal(hdrRec, hk).trim();
          if (hk.trim().length > 0 && hv.length > 0) {
            routeHeaders[hk] = hv;
          }
        }
      }
      const probeRaw = strVal(rr, 'probe_url').trim();
      candidates.push({
        kind: kind,
        url: resolvedRouteUrl,
        probe_url: probeRaw.length > 0 ? probeRaw : null,
        headers: routeHeaders,
        priority: Math.round(numVal(rr, 'priority', 100)),
        requires_same_origin_auth: boolVal(rr, 'requires_same_origin_auth', kind === 'mp_proxy')
      });
    }
    if (strmUrl.length > 0 && !candidates.some((c: PlaybackRouteCandidate) => c.kind === 'strm_direct')) {
      candidates.push({
        kind: 'strm_direct',
        url: strmUrl,
        probe_url: null,
        headers: parsedStrm ? parsedStrm.headers : {},
        priority: 10,
        requires_same_origin_auth: false
      });
    }
    if (!candidates.some((c: PlaybackRouteCandidate) => c.kind === 'mp_proxy')) {
      candidates.push({
        kind: 'mp_proxy',
        url: fullUrl,
        probe_url: null,
        headers: {},
        priority: 100,
        requires_same_origin_auth: true
      });
    }

    const plan = await HarmonyPlaybackRouteResolver.shared().resolve(
      resolvedServer,
      candidates,
      strmDirectEnabled,
      serverDirectEnabled
    );

    let activeUrl = fullUrl;
    let activeHeaders: Record<string, string> = sameOriginHeaders;
    let activeRouteKind = 'mp_proxy';
    let fallbackRoutes: PlaybackRouteCandidate[] = [];
    let proxyFallbackUrl: string | undefined = undefined;
    let proxyFallbackHeaders: Record<string, string> | undefined = undefined;

    if (plan) {
      activeUrl = plan.active.url;
      activeRouteKind = plan.active.kind;
      fallbackRoutes = plan.fallbacks;
      const isProxy = plan.active.kind === 'mp_proxy' ||
        (this.baseUrl.length > 0 && RustCoreBridge.serverAddressContains(this.baseUrl, activeUrl));
      activeHeaders = isProxy ? sameOriginHeaders : plan.active.headers;
      if (activeUrl !== fullUrl) {
        proxyFallbackUrl = fullUrl;
        proxyFallbackHeaders = sameOriginHeaders;
      }
    } else {
      const useStrmDirect = strmDirectEnabled && strmUrl.length > 0;
      activeUrl = useStrmDirect ? strmUrl : fullUrl;
      activeRouteKind = useStrmDirect ? 'strm_direct' : 'mp_proxy';
      activeHeaders = useStrmDirect && parsedStrm ? parsedStrm.headers : sameOriginHeaders;
      if (useStrmDirect && activeUrl !== fullUrl) {
        proxyFallbackUrl = fullUrl;
        proxyFallbackHeaders = sameOriginHeaders;
      }
    }

    const subtitles: MpExternalSubtitle[] = [];
    const subsRaw = asArr(r['subtitles']);
    for (let i = 0; i < subsRaw.length; i++) {
      const sr = asRec(subsRaw[i]);
      if (!sr) { continue; }
      const subUrl = this.resolveTrustedSameOriginUrl(strVal(sr, 'url'));
      if (!subUrl) { continue; }
      const subId = strVal(sr, 'subtitle_id') || strVal(sr, 'id', `ext_${i}`);
      const lang = strVal(sr, 'language');
      const lbl = strVal(sr, 'title') || strVal(sr, 'display_title') || lang || `外挂字幕 ${i + 1}`;
      subtitles.push({
        index: i,
        subtitleId: subId,
        label: lbl,
        language: lang,
        format: strVal(sr, 'format') || this.inferSubtitleFormat(subId, subUrl),
        isExternal: true,
        url: subUrl
      });
    }

    const chapters: MpPlaybackChapter[] = [];
    const rawChapters = asArr(r['chapters']);
    for (let i = 0; i < rawChapters.length; i++) {
      const chapter = asRec(rawChapters[i]);
      if (!chapter) { continue; }
      const start = numVal(chapter, 'start_ms', -1);
      if (!Number.isFinite(start) || start < 0 || chapters.some((value: MpPlaybackChapter) => value.startMs === start)) { continue; }
      const chapterImage = strVal(chapter, 'image_url');
      chapters.push({
        startMs: Math.floor(start),
        title: strVal(chapter, 'title'),
        previewOnly: typeof chapter['preview_only'] === 'boolean' ? chapter['preview_only'] as boolean : undefined,
        imageUrl: chapterImage.length > 0 ? this.resolveTrustedSameOriginUrl(chapterImage) : undefined
      });
    }
    chapters.sort((a: MpPlaybackChapter, b: MpPlaybackChapter) => a.startMs - b.startMs);
    const rawLyrics = strVal(r, 'lyrics_url');
    const lyricsUrl = rawLyrics.length > 0 ? this.resolveTrustedSameOriginUrl(rawLyrics) : '';
    const artworkRaw = strVal(r, 'poster') || strVal(r, 'thumb') || strVal(r, 'artwork_url') || strVal(r, 'image');

    const rawPlaySessionId = strVal(r, 'play_session_id');
    const rawSyncMode = strVal(r, 'progress_sync_mode');
    const rawServerType = strVal(r, 'server_type');

    return {
      itemId: strVal(r, 'item_id', fallbackItemId),
      server: resolvedServer,
      serverType: rawServerType.length > 0 ? rawServerType : undefined,
      title: strVal(r, 'title'),
      contentUrl: activeUrl,
      strmUrl: strmUrl || candidates.find((route: PlaybackRouteCandidate) => route.kind === 'strm_direct')?.url,
      proxyFallbackUrl: proxyFallbackUrl,
      proxyFallbackHeaders: proxyFallbackHeaders,
      activeRouteKind: activeRouteKind,
      fallbackRoutes: fallbackRoutes,
      headers: activeHeaders,
      mediaType: strVal(r, 'media_type', 'video'),
      artist: strVal(r, 'artist'),
      album: strVal(r, 'album'),
      artworkUrl: artworkRaw.length > 0 ? this.resolveImageUrl(artworkRaw) : '',
      mediaSourceId: strVal(r, 'media_source_id', fallbackMediaSourceId),
      playbackLease: r['playback_lease'] ? this.playbackReceipt(asRec(r['playback_lease']), rawPlaySessionId, owner, opened) : undefined,
      playSessionId: rawPlaySessionId.length > 0 ? rawPlaySessionId : undefined,
      progressSyncMode: rawSyncMode.length > 0 ? rawSyncMode : undefined,
      resumePositionMs: Math.max(0, Math.round(numVal(r, 'resume_position_ms', numVal(r, 'position_ms', 0)))),
      durationMs: Math.max(0, Math.round(numVal(r, 'duration_ms', 0))),
      subtitles: subtitles,
      chapters: chapters,
      lyricsUrl: lyricsUrl,
      danmakuEnabled: boolVal(r, 'danmaku_enabled', false),
      seriesName: strVal(r, 'series_name').trim() || undefined,
      seasonNumber: r['season_number'] !== undefined && r['season_number'] !== null ? Math.round(numVal(r, 'season_number', 0)) : undefined,
      episodeNumber: r['episode_number'] !== undefined && r['episode_number'] !== null ? Math.round(numVal(r, 'episode_number', 0)) : undefined,
      year: r['year'] !== undefined && r['year'] !== null ? Math.round(numVal(r, 'year', 0)) : undefined,
      tmdbId: strVal(r, 'tmdb_id').trim() || undefined,
      fileName: strVal(r, 'file_name').trim() || undefined,
      fileSize: r['file_size'] !== undefined && r['file_size'] !== null ? Math.max(0, Math.round(numVal(r, 'file_size', 0))) : undefined
    };
  }

  /** 非法时长或身份缺失时不允许继续播放。 */
  private playbackReceipt(record: Record<string, Object> | null, id: string, owner: number, opened: number): PlaybackLease {
    const duration = numVal(record, 'remaining_ms');
    const valid = id.length > 0 && Number.isInteger(duration) && duration > 0 && duration <= 15000;
    return { session: id, owner: owner, deadline: valid ? opened + duration : 0,
      reason: strVal(record, 'reason'), state: strVal(record, 'state', 'stopped') };
  }

  /** 仅由原账号发出控制请求，轮询仅用于检测终态。 */
  async playbackExchange(lease: PlaybackLease, action: string, sequence: number, position: number): Promise<PlaybackLease | null> {
    const sent = playbackNow();
    const owner = lease.owner;
    const id = lease.session;
    if (owner !== this.settingsSessionGeneration()) { return this.playbackReceipt(null, id, owner, sent); }
    const fields: Record<string, Object> = { 'action': action, 'sequence': sequence, 'position_ms': Math.max(0, Math.floor(position)) };
    const parts = ['mediaserver', 'playback', id];
    const response = action.length > 0 ? await this.postJson(parts, JSON.stringify(fields)) :
      await this.get(parts, {}, false, undefined, 13000);
    if (owner !== this.settingsSessionGeneration() || [401, 403, 404].includes(response.status)) {
      return this.playbackReceipt(null, id, owner, sent);
    }
    if (response.status !== 200) { return null; }
    return this.playbackReceipt(unwrapObject(parseJsonSafe(response.body)), id, owner, sent);
  }

  /**
   * 查询媒体播放流地址与外挂字幕（`GET /api/v1/mediaserver/stream-info`）：
   * - 捕获响应 `Set-Cookie` 中的 `resource_token`，不向 `contentUrl` 拼接 `?token=`；
   * - 对 `content_url`、`subtitles[].url` 与 `lyrics_url` 全部执行 `RustCoreBridge.serverAddressContains` 同源校验。
   */
  async fetchVideoStreamInfo(itemId: string, server: string = '', mediaSourceId: string = ''): Promise<MpVideoStreamInfo | null> {
    const cleanId = itemId.trim();
    if (!cleanId) { return null; }
    const q: Record<string, string> = {};
    q['itemid'] = cleanId;
    if (server.trim().length > 0) { q['server'] = server.trim(); }
    if (mediaSourceId.trim().length > 0) { q['media_source_id'] = mediaSourceId.trim(); }
    const owner = this.settingsSessionGeneration();
    const reporter = HarmonyPlaybackProgressReporter.shared();
    const clientHeaders = await reporter.getClientHeaders();
    if (owner !== this.settingsSessionGeneration()) { return null; }
    // stream-info 会分配新会话并使旧会话失效；在此之前优先补报同条目，慢网不能无限阻塞起播。
    if (server.trim() === 'MoviePilot Local' || !server.trim()) {
      await reporter.beforeLocalManifest(this, cleanId);
    }
    if (owner !== this.settingsSessionGeneration()) { return null; }
    const opened = playbackNow();
    q['playback_control'] = '1';
    const resp = await this.get(['mediaserver', 'stream-info'], q, false, clientHeaders);
    if (owner !== this.settingsSessionGeneration() || resp.status !== 200) { return null; }
    HarmonyPlaybackProgressReporter.shared().flushPendingStops(this);
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }
    return await this.parseStreamManifestResponse(r, cleanId, server.trim(), mediaSourceId.trim(), opened, owner);
  }

  /**
   * 匹配并获取媒体服务器中的音乐单曲音频流与 LRC 歌词（`POST /api/v1/mediaserver/stream-info/music`）。
   */
  async fetchMusicStreamInfo(
    title: string,
    artist: string = '',
    album: string = '',
    mediaSource: string = '',
    mediaId: string = '',
    trackNumber: number = 0
  ): Promise<MpVideoStreamInfo | null> {
    const cleanTitle = title.trim();
    if (!cleanTitle) { return null; }
    const normSrc = normalizeMediaSourceCode(mediaSource) || 'musicbrainz';
    const cleanMediaId = stripKnownMediaPrefix(mediaId) || cleanTitle;
    const payload: Record<string, Object> = {
      'title': cleanTitle,
      'media_source': normSrc,
      'media_id': cleanMediaId
    };
    if (artist.trim().length > 0) {
      payload['artist'] = artist.trim();
      payload['artists'] = [artist.trim()];
    }
    if (album.trim().length > 0) {
      payload['album'] = album.trim();
    }
    if (trackNumber > 0) {
      payload['track_number'] = Math.round(trackNumber);
    }
    const clientHeaders = await HarmonyPlaybackProgressReporter.shared().getClientHeaders();
    const opened = playbackNow();
    const leaseOwner = this.settingsSessionGeneration();
    clientHeaders['X-MP-Playback-Control'] = '1';
    let resp = await this.postJson(['mediaserver', 'stream-info', 'music'], JSON.stringify(payload), false, clientHeaders);
    if (resp.status === 422) {
      const legacyPayload: Record<string, string> = { 'title': cleanTitle };
      if (artist.trim().length > 0) { legacyPayload['artist'] = artist.trim(); }
      if (album.trim().length > 0) { legacyPayload['album'] = album.trim(); }
      resp = await this.postJson(['mediaserver', 'stream-info', 'music'], JSON.stringify(legacyPayload), false, clientHeaders);
    }
    if (resp.status !== 200) { return null; }
    HarmonyPlaybackProgressReporter.shared().flushPendingStops(this);
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }
    const parsed = await this.parseStreamManifestResponse(r, '', '', '', opened, leaseOwner);
    if (parsed) {
      parsed.mediaType = 'audio';
      if (!parsed.title) { parsed.title = cleanTitle; }
      if (!parsed.artist) { parsed.artist = artist.trim(); }
      if (!parsed.album) { parsed.album = album.trim(); }
    }
    return parsed;
  }

  /**
   * 异步回传当前播放进度、会话生命周期及轨道上下文至媒体服务器（`POST /api/v1/mediaserver/progress`）。
   * 返回 true 表示收到确认，false 表示需要稍后重试，null 表示旧会话或永久拒绝。
   * 自动跳过无 `server` 的外部直链、本机文件及 `file.` 短期流票据。
   */
  async reportMediaServerProgress(
    itemId: string,
    server: string,
    mediaSourceId: string,
    positionMs: number,
    durationMs: number,
    isPaused: boolean,
    state: string,
    options?: MpProgressReportOptions,
    requestBase: string = this.baseUrl,
    requestToken: string = this.token
  ): Promise<boolean | null> {
    // 串行队列等待期间若已切换会话，只保留原桶记录，不用新会话发起旧上报。
    if (requestBase !== this.baseUrl || requestToken !== this.token) { return false; }
    const cleanItem = itemId.trim();
    const cleanSrv = server.trim();
    if (
      !cleanItem ||
      !cleanSrv ||
      cleanItem.startsWith('file.') ||
      cleanItem.startsWith('file:') ||
      cleanItem.startsWith('local:') ||
      cleanItem.startsWith('external:')
    ) {
      return false;
    }
    const validState = state === 'started' || state === 'paused' || state === 'stopped' ? state : 'playing';
    const payload: Record<string, Object> = {
      'item_id': cleanItem,
      'server': cleanSrv,
      'position_ms': Math.max(0, Math.round(positionMs)),
      'is_paused': isPaused,
      'state': validState,
      'play_method': options?.playMethod ?? 'DirectPlay'
    };
    if (mediaSourceId.trim().length > 0) {
      payload['media_source_id'] = mediaSourceId.trim();
    }
    if (durationMs > 0) {
      payload['duration_ms'] = Math.round(durationMs);
    }
    if (options?.eventName && options.eventName.length > 0) {
      payload['event_name'] = options.eventName;
    }
    if (options?.playSessionId && options.playSessionId.length > 0) {
      payload['play_session_id'] = options.playSessionId;
    }
    if (options?.clientId && options.clientId.length > 0) {
      payload['client_id'] = options.clientId;
    }
    if (options?.deviceName && options.deviceName.length > 0) {
      payload['device_name'] = options.deviceName;
    }
    if (options?.platform && options.platform.length > 0) {
      payload['platform'] = options.platform;
    }
    if (options?.appVersion && options.appVersion.length > 0) {
      payload['app_version'] = options.appVersion;
    }
    if (options?.playbackTimeMs !== undefined && options.playbackTimeMs >= 0) {
      payload['playback_time_ms'] = Math.round(options.playbackTimeMs);
    }
    if (options?.audioStreamIndex !== undefined && options.audioStreamIndex >= 0) {
      payload['audio_stream_index'] = Math.round(options.audioStreamIndex);
    }
    if (options?.subtitleStreamIndex !== undefined) {
      payload['subtitle_stream_index'] = Math.round(options.subtitleStreamIndex);
    }
    if (options?.seq !== undefined && options.seq >= 0) {
      payload['seq'] = Math.round(options.seq);
    }
    try {
      const url = RustCoreBridge.buildV3EndpointUrl(requestBase, ['mediaserver', 'progress'], {});
      const resp = await this.transport.execute(url, 'POST', requestToken, JSON.stringify(payload), 'application/json');
      if (cleanSrv !== 'MoviePilot Local') { return resp.status >= 200 && resp.status < 300; }
      if (resp.status < 200 || resp.status >= 300) {
        return resp.status >= 400 && resp.status < 500 && ![401, 408, 429].includes(resp.status) ? null : false;
      }
      const receipt = asRec(parseJsonSafe(resp.body));
      const result = asRec(receipt?.['data']);
      if (result?.['reported'] === false) { return null; }
      return receipt?.['success'] === true && result?.['reported'] === true;
    } catch {
      return false;
    }
  }

  private parseAccountBindingRecord(o: Record<string, Object>): MpMediaServerAccountBinding | null {
    const srv = strVal(o, 'server');
    if (srv.length === 0) { return null; }
    return {
      server: srv,
      serverType: strVal(o, 'server_type'),
      syncMode: strVal(o, 'sync_mode', 'none'),
      supportsBinding: boolVal(o, 'supports_binding', false),
      bound: boolVal(o, 'bound', false),
      status: strVal(o, 'status', 'unsupported'),
      remoteUsername: strVal(o, 'remote_username'),
      source: strVal(o, 'source'),
      updatedAt: numVal(o, 'updated_at', 0)
    };
  }

  private extractErrorDetail(body: string, fallback: string): string {
    const root = asRec(parseJsonSafe(body));
    if (root) {
      const detail = strVal(root, 'detail');
      if (detail.length > 0) { return detail; }
      const msg = strVal(root, 'message');
      if (msg.length > 0) { return msg; }
    }
    return fallback;
  }

  /** 查询当前用户在全部已启用媒体服务器上的账号绑定状态与同步模式。 */
  async fetchMediaServerAccountBindings(): Promise<MpMediaServerAccountBinding[]> {
    const resp = await this.get(['mediaserver', 'account-bindings']);
    if (resp.status < 200 || resp.status >= 300) {
      return [];
    }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const result: MpMediaServerAccountBinding[] = [];
    for (let i = 0; i < arr.length; i++) {
      const rec = asRec(arr[i]);
      if (!rec) { continue; }
      const parsed = this.parseAccountBindingRecord(rec);
      if (parsed) { result.push(parsed); }
    }
    return result;
  }

  /** 使用账号密码或 Plex Token 为当前用户绑定媒体服务器以启用实时播放会话（密码绝不在本地落盘）。 */
  async bindMediaServerAccount(
    server: string,
    username: string = '',
    password: string = '',
    token: string = ''
  ): Promise<MpMediaServerAccountBindResult> {
    const payload: Record<string, string> = { 'server': server.trim() };
    if (token.trim().length > 0) {
      payload['token'] = token.trim();
    } else {
      if (username.trim().length > 0) { payload['username'] = username.trim(); }
      if (password.length > 0) { payload['password'] = password; }
    }
    try {
      const resp = await this.postJson(['mediaserver', 'account-bindings'], JSON.stringify(payload));
      if (resp.status < 200 || resp.status >= 300) {
        return {
          success: false,
          message: this.extractErrorDetail(resp.body, '媒体服务器账号验证失败，请检查凭据')
        };
      }
      const dataRec = unwrapObject(parseJsonSafe(resp.body));
      const parsed = dataRec ? this.parseAccountBindingRecord(dataRec) : null;
      if (parsed !== null) { this.invalidateMediaServersCache(); }
      return {
        success: parsed !== null,
        message: parsed ? '绑定成功' : '绑定响应格式异常',
        binding: parsed ?? undefined
      };
    } catch {
      return { success: false, message: '网络连接失败，请稍后重试' };
    }
  }

  /** 解除当前用户在指定媒体服务器上的个人令牌绑定。 */
  async unbindMediaServerAccount(server: string): Promise<MpMediaServerAccountBindResult> {
    const clean = server.trim();
    if (!clean || clean === '.' || clean === '..' || clean.includes('/') || clean.includes('\\')) {
      return { success: false, message: '媒体服务器名称无效' };
    }
    try {
      const resp = await this.deleteReq(['mediaserver', 'account-bindings', clean]);
      if (resp.status < 200 || resp.status >= 300) {
        return {
          success: false,
          message: this.extractErrorDetail(resp.body, '解绑媒体服务器账号失败')
        };
      }
      const root = asRec(parseJsonSafe(resp.body));
      this.invalidateMediaServersCache();
      return {
        success: true,
        message: root ? (strVal(root, 'message') || '已解除账号绑定') : '已解除账号绑定'
      };
    } catch {
      return { success: false, message: '网络连接失败，请稍后重试' };
    }
  }

  /**
   * 拉取同源外挂字幕（上限 64MB、超时 90 秒，兼容实时字体子集化大体积 ASS）或 LRC 歌词文本（上限 2MB），
   * 支持 UTF-8 BOM、UTF-16 LE/BE、严格 UTF-8 与 GB18030 / GBK 中文回退解码。
   */
  async fetchSubtitleOrLyricsText(url: string, isLyrics: boolean = false): Promise<string> {
    const trusted = this.resolveTrustedSameOriginUrl(url);
    if (!trusted) {
      return '';
    }
    const maxBytes = isLyrics ? (2 * 1024 * 1024) : (64 * 1024 * 1024);
    const readTimeoutMs = isLyrics ? 30000 : 90000;
    const buf = await this.transport.fetchBytesBounded(trusted, this.token, maxBytes, readTimeoutMs);
    if (!buf || buf.byteLength === 0) {
      return '';
    }
    const bytes = new Uint8Array(buf);
    if (bytes.byteLength >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) {
      try {
        return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
      } catch {
        // continue
      }
    }
    if (bytes.byteLength >= 2 && bytes[0] === 0xff && bytes[1] === 0xfe) {
      try {
        return util.TextDecoder.create('utf-16le', { ignoreBOM: true }).decodeToString(bytes);
      } catch {
        // continue
      }
    }
    if (bytes.byteLength >= 2 && bytes[0] === 0xfe && bytes[1] === 0xff) {
      try {
        return util.TextDecoder.create('utf-16be', { ignoreBOM: true }).decodeToString(bytes);
      } catch {
        // continue
      }
    }
    try {
      return util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes);
    } catch {
      // 非 UTF-8 字节流回退 GB18030 / GBK 中文编码解码
    }
    try {
      return util.TextDecoder.create('gb18030', { ignoreBOM: true }).decodeToString(bytes);
    } catch {
      // continue
    }
    try {
      return util.TextDecoder.create('gbk', { ignoreBOM: true }).decodeToString(bytes);
    } catch {
      // continue
    }
    try {
      return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
    } catch {
      return '';
    }
  }

  /**
   * 为本地或支持 Range 流式的远端存储（SMB / OpenList / 阿里云盘 / 115 等）音视频文件签发短期流票据（`POST /api/v1/mediaserver/stream-ticket`），实现边加载边播放。
   */
  async createStorageStreamTicket(
    storage: string,
    filePath: string,
    fileNameHint: string = '',
    mediaTypeHint: string = ''
  ): Promise<string> {
    const cleanStorage = storage.trim() || 'local';
    const cleanPath = filePath.trim();
    if (!cleanPath) {
      return '';
    }
    const slashIdx = cleanPath.lastIndexOf('/');
    const pathName = slashIdx >= 0 ? cleanPath.substring(slashIdx + 1) : cleanPath;
    const fileName = fileNameHint.trim().length > 0 ? fileNameHint.trim() : pathName;
    const dotIdx = fileName.lastIndexOf('.');
    const ext = dotIdx >= 0 ? fileName.substring(dotIdx + 1) : '';
    const mediaType = mediaTypeHint === 'audio' || mediaTypeHint === 'video'
      ? mediaTypeHint
      : (RustCoreBridge.detectPlayableMediaKind(fileName.includes('.') ? fileName : cleanPath, true) === 'audio' ? 'audio' : 'video');
    const fileItem: Record<string, string> = {
      'storage': cleanStorage,
      'type': 'file',
      'path': cleanPath,
      'name': fileName,
      'extension': ext
    };
    const payload: Record<string, Object> = {
      'path': cleanPath,
      'file': fileItem,
      'media_type': mediaType
    };
    try {
      const resp = await this.postJson(['mediaserver', 'stream-ticket'], JSON.stringify(payload));
      if (resp.status < 200 || resp.status >= 300) {
        return '';
      }
      const r = unwrapObject(parseJsonSafe(resp.body));
      return strVal(r, 'item_id');
    } catch {
      return '';
    }
  }

  /**
   * 兼容旧调用签名（本地存储流票据）。
   */
  async createLocalStreamTicket(
    filePath: string,
    fileNameHint: string = '',
    mediaTypeHint: string = ''
  ): Promise<string> {
    return this.createStorageStreamTicket('local', filePath, fileNameHint, mediaTypeHint);
  }

  /**
   * 通过 `POST /api/v1/storage/download` 下载本地或远端云盘（WebDAV/SMB/115/阿里云盘/Rclone）音视频至沙盒临时缓存。
   * 返回落盘绝对路径，供 `本地只读描述符` 本地打开并在关闭播放器时自动清理。
   */
  async downloadStorageFileToCache(
    storage: string,
    filePath: string,
    fileName: string,
    extension: string,
    cacheDir: string
  ): Promise<string> {
    const cleanPath = filePath.trim();
    const cleanDir = cacheDir.trim().replace(/\/+$/, '');
    if (!cleanPath || !cleanDir || !this.baseUrl) {
      return '';
    }
    const resolvedName = fileName.trim().length > 0
      ? fileName.trim()
      : (cleanPath.substring(cleanPath.lastIndexOf('/') + 1) || 'media');
    let cleanExt = extension.trim().replace(/^\.+/, '');
    if (!cleanExt) {
      const dotIdx = resolvedName.lastIndexOf('.');
      if (dotIdx > 0) {
        cleanExt = resolvedName.substring(dotIdx + 1);
      }
    }
    const safeExt = cleanExt.replace(/[^a-zA-Z0-9]/g, '').toLowerCase() ||
      (RustCoreBridge.detectPlayableMediaKind(resolvedName, false) === 'audio' ? 'mp3' : 'mp4');
    this.storagePlaybackSequence += 1;
    const destPath = `${cleanDir}/mp_play_${Date.now()}_${this.storagePlaybackSequence}.${safeExt}`;
    const payload: Record<string, string> = {
      'storage': storage.trim() || 'local',
      'type': 'file',
      'path': cleanPath,
      'name': resolvedName,
      'extension': cleanExt
    };
    const url = RustCoreBridge.buildV3EndpointUrl(this.baseUrl, ['storage', 'download']);
    const ok = await this.transport.downloadToFile(url, 'POST', this.token, JSON.stringify(payload), destPath);
    return ok ? destPath : '';
  }

  /** 按有界字节区间拉取音频头/尾片段，供内嵌封面与歌词解析使用。 */
  async fetchAudioByteRange(
    url: string,
    startByte: number,
    endInclusive: number,
    customHeaders?: Record<string, string>
  ): Promise<ByteRangeFetchResult | null> {
    return await this.transport.fetchByteRange(url, startByte, endInclusive, this.token, customHeaders);
  }

  /**
   * 通过当前实例受信任图片代理/全局缓存接口拉取并降采样解码 `<= 512px` 封面 `PixelMap`，供 `AVSession` 锁屏播控中心展示。
   */
  async fetchArtworkPixelMap(artworkUrl: string): Promise<image.PixelMap | null> {
    const raw = (artworkUrl ?? '').trim();
    if (!raw || !this.baseUrl) {
      return null;
    }
    await this.ensureImageContextReady();
    const proxied = this.resolveSameOriginArtworkUrl(raw);
    const trusted = this.resolveTrustedSameOriginUrl(proxied);
    if (!trusted) {
      return null;
    }
    const bytes = await this.transport.fetchBinary(trusted, this.token);
    if (!bytes || bytes.byteLength === 0) {
      return null;
    }
    try {
      const source = image.createImageSource(bytes);
      if (!source) {
        return null;
      }
      let decodeOpts: image.DecodingOptions = {
        desiredSize: { width: 512, height: 512 }
      };
      try {
        const info = await source.getImageInfo();
        if (info && info.size && info.size.width > 0 && info.size.height > 0) {
          const maxDim = Math.max(info.size.width, info.size.height);
          if (maxDim > 512) {
            const scale = 512 / maxDim;
            decodeOpts = {
              desiredSize: {
                width: Math.max(1, Math.round(info.size.width * scale)),
                height: Math.max(1, Math.round(info.size.height * scale))
              }
            };
          } else {
            decodeOpts = {
              desiredSize: { width: info.size.width, height: info.size.height }
            };
          }
        }
      } catch {
        // fallback to 512x512
      }
      const pm = await source.createPixelMap(decodeOpts);
      try {
        source.release();
      } catch {
        // ignore source release error
      }
      return pm;
    } catch {
      return null;
    }
  }

  private parseMediaServerStream(raw: Object): MpMediaServerStream | null {
    const r = asRec(raw);
    if (!r) { return null; }
    const streamType = strVal(r, 'type', 'unknown').toLowerCase();
    const width = Math.round(numVal(r, 'width', numVal(r, 'Width', 0)));
    const height = Math.round(numVal(r, 'height', numVal(r, 'Height', 0)));
    const bitrate = Math.round(numVal(r, 'bitrate', numVal(r, 'BitRate', 0)));
    const rawAspect = strVal(r, 'aspect_ratio') || strVal(r, 'AspectRatio');
    const rawFrameRate = strVal(r, 'frame_rate') || strVal(r, 'real_frame_rate') || strVal(r, 'average_frame_rate')
      || strVal(r, 'RealFrameRate') || strVal(r, 'AverageFrameRate');
    const rawProfile = strVal(r, 'profile') || strVal(r, 'Profile');
    const rawLevel = strVal(r, 'level') || strVal(r, 'Level');
    const rawPrimaries = strVal(r, 'color_primaries') || strVal(r, 'ColorPrimaries');
    const rawColorSpace = strVal(r, 'color_space') || strVal(r, 'ColorSpace');
    const rawBitDepth = Math.round(numVal(r, 'bit_depth', numVal(r, 'BitDepth', 0)));
    const rawSampleRate = Math.round(numVal(r, 'sample_rate', numVal(r, 'SampleRate', 0)));
    const hasInterlaceField = r['is_interlaced'] !== undefined || r['IsInterlaced'] !== undefined;
    const isInterlacedVal = hasInterlaceField
      ? (r['is_interlaced'] !== undefined ? boolVal(r, 'is_interlaced', false) : boolVal(r, 'IsInterlaced', false))
      : undefined;

    return {
      index: Math.round(numVal(r, 'index', 0)),
      type: streamType,
      codec: strVal(r, 'codec'),
      language: strVal(r, 'language'),
      title: strVal(r, 'title'),
      displayTitle: strVal(r, 'display_title'),
      isDefault: boolVal(r, 'is_default', false),
      isForced: boolVal(r, 'is_forced', false),
      isExternal: boolVal(r, 'is_external', false),
      subtitleId: strVal(r, 'subtitle_id'),
      channels: Math.round(numVal(r, 'channels', 0)),
      channelLayout: strVal(r, 'channel_layout'),
      bitrate: bitrate,
      width: width,
      height: height,
      videoRange: strVal(r, 'video_range'),
      frameRate: rawFrameRate.length > 0 && rawFrameRate !== '0' ? rawFrameRate : undefined,
      profile: rawProfile.length > 0 ? rawProfile : undefined,
      level: rawLevel.length > 0 && rawLevel !== '0' ? rawLevel : undefined,
      aspectRatio: rawAspect.length > 0 ? rawAspect : undefined,
      isInterlaced: isInterlacedVal,
      colorPrimaries: rawPrimaries.length > 0 ? rawPrimaries : undefined,
      colorSpace: rawColorSpace.length > 0 ? rawColorSpace : undefined,
      bitDepth: rawBitDepth > 0 ? rawBitDepth : undefined,
      sampleRate: rawSampleRate > 0 ? rawSampleRate : undefined,
      inferredAspectRatio: inferStreamAspectRatio(width, height, rawAspect),
      formattedBitrate: formatStreamBitrate(bitrate, streamType)
    };
  }

  private parseMediaServerEpisodeCard(raw: Object, fallbackServer: string = ''): MpMediaServerEpisode | null {
    const r = asRec(raw);
    if (!r) { return null; }
    const useCookies = boolVal(r, 'use_cookies', false);
    const itemId = strVal(r, 'item_id') || strVal(r, 'id');
    if (!itemId) { return null; }
    return {
      itemId: itemId,
      server: strVal(r, 'server', fallbackServer),
      serverType: strVal(r, 'server_type'),
      itemType: strVal(r, 'item_type', 'Episode'),
      title: strVal(r, 'title') || strVal(r, 'name', '未命名剧集'),
      subtitle: strVal(r, 'subtitle'),
      overview: strVal(r, 'overview'),
      year: strVal(r, 'year'),
      premiereDate: strVal(r, 'premiere_date'),
      rating: numVal(r, 'rating', 0),
      durationMs: Math.round(numVal(r, 'duration_ms', 0)),
      posterUrl: this.resolveImageUrl(strVal(r, 'poster') || strVal(r, 'image'), useCookies),
      backdropUrl: this.resolveImageUrl(strVal(r, 'backdrop'), useCookies),
      thumbUrl: this.resolveImageUrl(strVal(r, 'thumb'), useCookies),
      seriesId: strVal(r, 'series_id'),
      seriesName: strVal(r, 'series_name'),
      seasonId: strVal(r, 'season_id'),
      seasonNumber: Math.round(numVal(r, 'season_number', -1)),
      episodeNumber: Math.round(numVal(r, 'episode_number', 0)),
      childCount: Math.round(numVal(r, 'child_count', 0)),
      played: boolVal(r, 'played', false),
      playedKnown: typeof r['played'] === 'boolean',
      playedPercentage: numVal(r, 'played_percentage', 0),
      resumePositionMs: Math.round(numVal(r, 'resume_position_ms', 0)),
      artist: strVal(r, 'artist') || undefined,
      album: strVal(r, 'album') || undefined,
      discNumber: r['disc_number'] !== undefined && r['disc_number'] !== null ? Math.round(numVal(r, 'disc_number', 0)) : undefined,
      trackNumber: r['track_number'] !== undefined && r['track_number'] !== null ? Math.round(numVal(r, 'track_number', 0)) : undefined
    };
  }

  /** 仅在服务端明确确认目标状态后返回成功，取消时 data=false 也是有效回执。 */
  async setMediaServerPlayed(server: string, itemId: string, played: boolean): Promise<MpMediaServerPlayedResult> {
    const origin = this.baseUrl;
    const token = this.token;
    try {
      const payload: Record<string, Object> = { 'server': server, 'item_id': itemId, 'played': played };
      const resp = await this.postJson(['mediaserver', 'played'], JSON.stringify(payload));
      if (origin !== this.baseUrl || token !== this.token) {
        return { success: false, message: '请求所属会话已切换' };
      }
      const receipt = asRec(parseJsonSafe(resp.body));
      if (resp.status < 200 || resp.status >= 300 || !receipt || receipt['success'] !== true || receipt['data'] !== played) {
        return { success: false, message: this.extractErrorDetail(resp.body, '服务器未确认修改已播放状态') };
      }
      if (server === 'MoviePilot Local') {
        await HarmonyPlaybackProgressReporter.shared().discardLocalProgress(this.accountStorageScope(), itemId)
          .catch((): void => {});
      }
      return { success: true, message: played ? '已标记为已播放' : '已取消已播放' };
    } catch {
      return { success: false, message: '修改失败，请检查网络与媒体账号权限' };
    }
  }

  /**
   * 查询媒体服务器单个条目完整详情（`GET /api/v1/mediaserver/detail?itemid=...&server=...`）。
   */
  async fetchMediaServerDetail(itemId: string, server: string = ''): Promise<MpMediaServerDetail | null> {
    const cleanId = itemId.trim();
    if (!cleanId) { return null; }
    const q: Record<string, string> = {};
    q['itemid'] = cleanId;
    if (server.trim().length > 0) {
      q['server'] = server.trim();
    }
    const resp = await this.get(['mediaserver', 'detail'], q);
    if (resp.status !== 200) { return null; }
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }
    const useCookies = boolVal(r, 'use_cookies', false);

    const genres: string[] = [];
    const genresRaw = asArr(r['genres']);
    for (let i = 0; i < genresRaw.length; i++) {
      const gRec = asRec(genresRaw[i]);
      const gStr = gRec ? strVal(gRec, 'name') : String(genresRaw[i] ?? '').trim();
      if (gStr.length > 0) { genres.push(gStr); }
    }

    const studios: string[] = [];
    const studiosRaw = asArr(r['studios']);
    for (let i = 0; i < studiosRaw.length; i++) {
      const sStr = String(studiosRaw[i] ?? '').trim();
      if (sStr.length > 0) { studios.push(sStr); }
    }

    const people: MpMediaServerPerson[] = [];
    const peopleRaw = asArr(r['people']);
    for (let i = 0; i < Math.min(peopleRaw.length, 24); i++) {
      const pr = asRec(peopleRaw[i]);
      if (!pr) { continue; }
      const pName = strVal(pr, 'name');
      if (!pName) { continue; }
      people.push({
        id: strVal(pr, 'id', `ms_person_${i}`),
        name: pName,
        role: strVal(pr, 'role'),
        type: strVal(pr, 'type', 'Actor'),
        imageUrl: this.resolveImageUrl(strVal(pr, 'image'), useCookies)
      });
    }

    const mediaSources: MpMediaServerSource[] = [];
    const sourcesRaw = asArr(r['media_sources']);
    for (let i = 0; i < sourcesRaw.length; i++) {
      const sr = asRec(sourcesRaw[i]);
      if (!sr) { continue; }
      const streams: MpMediaServerStream[] = [];
      const streamsRaw = asArr(sr['streams']);
      for (let j = 0; j < streamsRaw.length; j++) {
        const parsedStream = this.parseMediaServerStream(streamsRaw[j]);
        if (parsedStream) { streams.push(parsedStream); }
      }
      const audioTracks: MpMediaTrackOption[] = [];
      const subtitleTracks: MpMediaTrackOption[] = [];
      let audioOrd = 0;
      let subOrd = 0;
      for (let k = 0; k < streams.length; k++) {
        const st = streams[k];
        if (st.type === 'audio') {
          const chTag = st.channelLayout || (st.channels > 0 ? `${st.channels}ch` : '');
          const parts: string[] = [];
          if (st.displayTitle.length > 0) {
            parts.push(st.displayTitle);
          } else {
            if (st.title.length > 0) { parts.push(st.title); }
            if (st.language.length > 0) { parts.push(st.language.toUpperCase()); }
            if (st.codec.length > 0) { parts.push(st.codec.toUpperCase()); }
            if (chTag.length > 0) { parts.push(chTag); }
          }
          audioTracks.push({
            index: st.index,
            ordinal: audioOrd++,
            type: 'audio',
            label: parts.length > 0 ? parts.join(' · ') : `音轨 ${audioOrd}`,
            language: st.language,
            codec: st.codec,
            isDefault: st.isDefault,
            isForced: st.isForced,
            isExternal: st.isExternal,
            subtitleId: ''
          });
        } else if (st.type === 'subtitle') {
          const subParts: string[] = [];
          if (st.displayTitle.length > 0) {
            subParts.push(st.displayTitle);
          } else {
            if (st.title.length > 0) { subParts.push(st.title); }
            if (st.language.length > 0) { subParts.push(st.language.toUpperCase()); }
            if (st.codec.length > 0) { subParts.push(st.codec.toUpperCase()); }
          }
          subtitleTracks.push({
            index: st.index,
            ordinal: subOrd++,
            type: 'subtitle',
            label: subParts.length > 0 ? subParts.join(' · ') : `字幕 ${subOrd}`,
            language: st.language,
            codec: st.codec,
            isDefault: st.isDefault,
            isForced: st.isForced,
            isExternal: st.isExternal || st.subtitleId.length > 0,
            subtitleId: st.subtitleId
          });
        }
      }
      mediaSources.push({
        id: strVal(sr, 'id', `src_${i}`),
        name: strVal(sr, 'name', `版本 ${i + 1}`),
        container: strVal(sr, 'container'),
        sizeBytes: Math.round(numVal(sr, 'size', 0)),
        bitrate: Math.round(numVal(sr, 'bitrate', 0)),
        durationMs: Math.round(numVal(sr, 'duration_ms', 0)),
        streams: streams,
        audioTracks: audioTracks,
        subtitleTracks: subtitleTracks
      });
    }

    const rawMediaSource = normalizeMediaSourceCode(strVal(r, 'media_source'));
    const rawMediaIdVal = stripKnownMediaPrefix(strVal(r, 'media_id'));
    let tmdbId = stripKnownMediaPrefix(strVal(r, 'tmdb_id'));
    if (!tmdbId && rawMediaSource === 'themoviedb' && rawMediaIdVal.length > 0) {
      tmdbId = rawMediaIdVal;
    }
    let doubanId = stripKnownMediaPrefix(strVal(r, 'douban_id'));
    if (!doubanId && rawMediaSource === 'douban' && rawMediaIdVal.length > 0) {
      doubanId = rawMediaIdVal;
    }

    const parsedRatings: MpMediaRatingBadge[] = [];
    const ratingsRaw = asArr(r['ratings']);
    for (let i = 0; i < ratingsRaw.length; i++) {
      const rr = asRec(ratingsRaw[i]);
      if (!rr) { continue; }
      const normSrc = this.normalizeRatingSourceKey(strVal(rr, 'source'));
      const val = numVal(rr, 'value', 0);
      if (!normSrc || val <= 0) { continue; }
      const scale = strVal(rr, 'scale', 'ten').toLowerCase();
      const label = scale === 'percent'
        ? `${Math.max(1, Math.min(100, Math.round(val)))}%`
        : Math.min(10, val).toFixed(1);
      parsedRatings.push({ source: normSrc, label: label });
    }

    const parts: MpMediaServerPart[] = [];
    for (const value of asArr(r['parts'])) {
      const part = asRec(value);
      if (!part) { continue; }
      parts.push({ itemId: strVal(part, 'item_id'), index: numVal(part, 'index', 1),
        name: strVal(part, 'name'), durationMs: numVal(part, 'duration_ms', 0),
        path: strVal(part, 'path'), mediaSourceId: strVal(part, 'media_source_id') });
    }

    return {
      itemId: strVal(r, 'item_id', cleanId),
      server: strVal(r, 'server', server),
      serverType: strVal(r, 'server_type'),
      itemType: strVal(r, 'item_type', 'Movie'),
      mediaType: strVal(r, 'media_type'),
      title: strVal(r, 'title', '未命名条目'),
      originalTitle: strVal(r, 'original_title'),
      subtitle: strVal(r, 'subtitle'),
      tagline: strVal(r, 'tagline'),
      overview: strVal(r, 'overview'),
      year: strVal(r, 'year'),
      premiereDate: strVal(r, 'premiere_date'),
      rating: numVal(r, 'rating', 0),
      criticRating: numVal(r, 'critic_rating', 0),
      ratings: parsedRatings,
      officialRating: strVal(r, 'official_rating'),
      durationMs: Math.round(numVal(r, 'duration_ms', 0)),
      posterUrl: this.resolveImageUrl(strVal(r, 'poster') || strVal(r, 'image'), useCookies),
      backdropUrl: this.resolveImageUrl(strVal(r, 'backdrop'), useCookies),
      thumbUrl: this.resolveImageUrl(strVal(r, 'thumb'), useCookies),
      genres: genres,
      studios: studios,
      people: people,
      mediaSource: rawMediaSource,
      mediaId: rawMediaIdVal,
      imdbId: stripKnownMediaPrefix(strVal(r, 'imdb_id')),
      tmdbId: tmdbId,
      tvdbId: stripKnownMediaPrefix(strVal(r, 'tvdb_id')),
      doubanId: doubanId,
      parentId: strVal(r, 'parent_id'),
      seriesId: strVal(r, 'series_id'),
      seriesName: strVal(r, 'series_name'),
      seasonId: strVal(r, 'season_id'),
      seasonName: strVal(r, 'season_name'),
      seasonNumber: Math.round(numVal(r, 'season_number', -1)),
      episodeNumber: Math.round(numVal(r, 'episode_number', 0)),
      seasonCount: Math.round(numVal(r, 'season_count', 0)),
      episodeCount: Math.round(numVal(r, 'episode_count', 0)),
      childCount: r['child_count'] !== undefined && r['child_count'] !== null ? Math.round(numVal(r, 'child_count', 0)) : undefined,
      played: boolVal(r, 'played', false),
      playedKnown: typeof r['played'] === 'boolean',
      playedPercentage: numVal(r, 'played_percentage', 0),
      resumePositionMs: Math.round(numVal(r, 'resume_position_ms', 0)),
      mediaSources: mediaSources,
      partCount: numVal(r, 'part_count', 0),
      parts: parts,
      playUrl: strVal(r, 'play_url') || strVal(r, 'link'),
      canPlay: boolVal(r, 'can_play', false),
      favorite: typeof r['favorite'] === 'boolean' ? Boolean(r['favorite']) : undefined,
      artist: strVal(r, 'artist') || undefined,
      album: strVal(r, 'album') || undefined,
      discNumber: r['disc_number'] !== undefined && r['disc_number'] !== null ? Math.round(numVal(r, 'disc_number', 0)) : undefined,
      trackNumber: r['track_number'] !== undefined && r['track_number'] !== null ? Math.round(numVal(r, 'track_number', 0)) : undefined
    };
  }

  /**
   * 查询媒体服务器条目的播前多版本媒体源、音轨与字幕轨道清单。
   */
  async fetchMediaServerPlaybackInfo(itemId: string, server: string = ''): Promise<MpPlaybackSource[]> {
    const detail = await this.fetchMediaServerDetail(itemId, server);
    if (!detail) {
      return [];
    }
    const sources: MpPlaybackSource[] = [];
    for (let i = 0; i < detail.mediaSources.length; i++) {
      const src = detail.mediaSources[i];
      sources.push({
        id: src.id,
        name: src.name,
        container: src.container,
        sizeBytes: src.sizeBytes,
        bitrate: src.bitrate,
        durationMs: src.durationMs,
        streams: src.streams,
        audioTracks: src.audioTracks,
        subtitleTracks: src.subtitleTracks
      });
    }
    return sources;
  }

  /**
   * 查询媒体服务器剧集全部季卡片列表（`GET /api/v1/mediaserver/seasons`）。
   */
  async fetchMediaServerSeasons(seriesId: string, server: string): Promise<MpMediaServerEpisode[]> {
    const cleanId = seriesId.trim();
    const cleanSrv = server.trim();
    if (!cleanId || !cleanSrv) { return []; }
    const q: Record<string, string> = {
      'itemid': cleanId,
      'server': cleanSrv
    };
    const resp = await this.get(['mediaserver', 'seasons'], q);
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpMediaServerEpisode[] = [];
    for (let i = 0; i < arr.length; i++) {
      const card = this.parseMediaServerEpisodeCard(arr[i], cleanSrv);
      if (card) { out.push(card); }
    }
    return out;
  }

  /**
   * 查询媒体服务器指定季全部单集详情卡片（`GET /api/v1/mediaserver/season-episodes`）。
   */
  async fetchMediaServerSeasonEpisodes(
    seriesId: string,
    server: string,
    seasonId: string = '',
    season?: number
  ): Promise<MpMediaServerEpisode[]> {
    const cleanId = seriesId.trim();
    const cleanSrv = server.trim();
    if (!cleanId || !cleanSrv) { return []; }
    const q: Record<string, string> = {
      'itemid': cleanId,
      'server': cleanSrv
    };
    if (seasonId.trim().length > 0) {
      q['season_id'] = seasonId.trim();
    }
    if (season !== undefined && season >= 0) {
      q['season'] = String(Math.round(season));
    }
    const resp = await this.get(['mediaserver', 'season-episodes'], q);
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpMediaServerEpisode[] = [];
    for (let i = 0; i < arr.length; i++) {
      const card = this.parseMediaServerEpisodeCard(arr[i], cleanSrv);
      if (card) { out.push(card); }
    }
    return out;
  }

  /**
   * 为媒体服务器详情补全外部编号（`doubanId` / `imdbId` / `tmdbId` / `tvdbId`），支持 Season/Episode 向上回溯父剧集与 `/api/v1/media/{id}` 补全。
   */
  async enrichMediaServerExternalIds(original: MpMediaServerDetail): Promise<MpMediaServerDetail> {
    const owner = this.authLifecycleGeneration();
    const detail: MpMediaServerDetail = {
      itemId: original.itemId,
      server: original.server,
      serverType: original.serverType,
      itemType: original.itemType,
      mediaType: original.mediaType,
      title: original.title,
      originalTitle: original.originalTitle,
      subtitle: original.subtitle,
      tagline: original.tagline,
      overview: original.overview,
      year: original.year,
      premiereDate: original.premiereDate,
      rating: original.rating,
      criticRating: original.criticRating,
      ratings: original.ratings,
      officialRating: original.officialRating,
      durationMs: original.durationMs,
      posterUrl: original.posterUrl,
      backdropUrl: original.backdropUrl,
      thumbUrl: original.thumbUrl,
      genres: original.genres,
      studios: original.studios,
      people: original.people,
      mediaSource: original.mediaSource,
      mediaId: original.mediaId,
      imdbId: original.imdbId,
      tmdbId: original.tmdbId,
      tvdbId: original.tvdbId,
      doubanId: original.doubanId,
      parentId: original.parentId,
      seriesId: original.seriesId,
      seriesName: original.seriesName,
      seasonId: original.seasonId,
      seasonName: original.seasonName,
      seasonNumber: original.seasonNumber,
      episodeNumber: original.episodeNumber,
      seasonCount: original.seasonCount,
      episodeCount: original.episodeCount,
      played: original.played,
      playedKnown: original.playedKnown,
      playedPercentage: original.playedPercentage,
      resumePositionMs: original.resumePositionMs,
      mediaSources: original.mediaSources,
      partCount: original.partCount,
      parts: original.parts,
      playUrl: original.playUrl,
      canPlay: original.canPlay,
      favorite: original.favorite,
    };
    const lowerItemType = detail.itemType.toLowerCase();
    if (
      (lowerItemType === 'season' || lowerItemType === 'episode') &&
      !detail.tmdbId && !detail.doubanId && !detail.imdbId
    ) {
      const parentLookupId = detail.seriesId || detail.parentId;
      if (parentLookupId.length > 0 && parentLookupId !== detail.itemId) {
        try {
          const parentDetail = await this.fetchMediaServerDetail(parentLookupId, detail.server);
          if (owner !== this.authLifecycleGeneration()) { return original; }
          if (parentDetail) {
            if (!detail.tmdbId && parentDetail.tmdbId) { detail.tmdbId = parentDetail.tmdbId; }
            if (!detail.doubanId && parentDetail.doubanId) { detail.doubanId = parentDetail.doubanId; }
            if (!detail.imdbId && parentDetail.imdbId) { detail.imdbId = parentDetail.imdbId; }
            if (!detail.tvdbId && parentDetail.tvdbId) { detail.tvdbId = parentDetail.tvdbId; }
            if (!detail.mediaSource && parentDetail.mediaSource) { detail.mediaSource = parentDetail.mediaSource; }
            if (!detail.mediaId && parentDetail.mediaId) { detail.mediaId = parentDetail.mediaId; }
            if (detail.genres.length === 0 && parentDetail.genres.length > 0) {
              detail.genres = parentDetail.genres;
            }
          }
        } catch {
          // ignore parent lookup failure
        }
      }
    }

    if (owner !== this.authLifecycleGeneration()) { return original; }
    const isTv = normalizeMediaTypeForV3(detail.mediaType || detail.itemType) === '电视剧';
    const lookupSrc = detail.tmdbId.length > 0
      ? 'themoviedb'
      : (detail.doubanId.length > 0 ? 'douban' : (detail.mediaSource || ''));
    const lookupId = detail.tmdbId.length > 0
      ? detail.tmdbId
      : (detail.doubanId.length > 0 ? detail.doubanId : detail.mediaId);

    if (lookupSrc.length > 0 && lookupId.length > 0 && (!detail.doubanId || !detail.imdbId || !detail.tmdbId)) {
      try {
        const q: Record<string, string> = {
          'media_source': lookupSrc,
          'type_name': isTv ? '电视剧' : '电影'
        };
        const resp = await this.get(['media', lookupId], q);
        if (resp.status === 200) {
          const r = unwrapObject(parseJsonSafe(resp.body));
          if (r) {
            const extraTmdb = stripKnownMediaPrefix(strVal(r, 'tmdb_id'));
            const extraDouban = stripKnownMediaPrefix(strVal(r, 'douban_id'));
            const extraImdb = stripKnownMediaPrefix(strVal(r, 'imdb_id'));
            const extraTvdb = stripKnownMediaPrefix(strVal(r, 'tvdb_id'));
            if (!detail.tmdbId && extraTmdb.length > 0) { detail.tmdbId = extraTmdb; }
            if (!detail.doubanId && extraDouban.length > 0) { detail.doubanId = extraDouban; }
            if (!detail.imdbId && extraImdb.length > 0) { detail.imdbId = extraImdb; }
            if (!detail.tvdbId && extraTvdb.length > 0) { detail.tvdbId = extraTvdb; }
          }
        }
      } catch {
        // ignore media enrichment failure
      }
    }
    return owner === this.authLifecycleGeneration() ? detail : original;
  }

  /**
   * 查询媒体服务器详情页「类似作品」（依次走 TMDB similar -> TMDB recommend -> 豆瓣 recommend -> 同类型库内回退）。
   */
  async fetchMediaServerSimilar(detail: MpMediaServerDetail): Promise<MpMediaItem[]> {
    const typeName = normalizeMediaTypeForV3(detail.mediaType || detail.itemType) === '电视剧' ? '电视剧' : '电影';
    const out: MpMediaItem[] = [];

    if (detail.tmdbId.length > 0) {
      try {
        const simResp = await this.get(['tmdb', 'similar', detail.tmdbId, typeName]);
        if (simResp.status === 200) {
          const arr = unwrapArray(parseJsonSafe(simResp.body));
          for (let i = 0; i < arr.length; i++) {
            const it = this.parseMediaItem(arr[i], 'themoviedb');
            if (it) { out.push(it); }
          }
        }
      } catch {
        // ignore similar error
      }
      if (out.length === 0) {
        try {
          const recResp = await this.get(['tmdb', 'recommend', detail.tmdbId, typeName]);
          if (recResp.status === 200) {
            const arr = unwrapArray(parseJsonSafe(recResp.body));
            for (let i = 0; i < arr.length; i++) {
              const it = this.parseMediaItem(arr[i], 'themoviedb');
              if (it) { out.push(it); }
            }
          }
        } catch {
          // ignore recommend error
        }
      }
    }

    if (out.length === 0 && detail.doubanId.length > 0) {
      try {
        const dbResp = await this.get(['douban', 'recommend', detail.doubanId, typeName]);
        if (dbResp.status === 200) {
          const arr = unwrapArray(parseJsonSafe(dbResp.body));
          for (let i = 0; i < arr.length; i++) {
            const it = this.parseMediaItem(arr[i], 'douban');
            if (it) { out.push(it); }
          }
        }
      } catch {
        // ignore douban recommend error
      }
    }

    if (out.length === 0 && detail.server.length > 0) {
      try {
        const q: Record<string, string> = {
          'server': detail.server,
          'start_index': '0',
          'limit': '18'
        };
        if (detail.genres.length > 0) {
          q['genre'] = detail.genres[0];
        }
        const brResp = await this.get(['mediaserver', 'browse'], q);
        if (brResp.status === 200) {
          const arr = unwrapArray(parseJsonSafe(brResp.body));
          for (let i = 0; i < arr.length; i++) {
            const it = this.parseMediaItem(arr[i], 'mediaserver');
            if (it && it.id !== detail.itemId && it.serverItemId !== detail.itemId) {
              it.inLibrary = true;
              if (!it.serverName) { it.serverName = detail.server; }
              if (!it.serverItemId && it.id.length > 0) { it.serverItemId = it.id; }
              out.push(it);
            }
          }
        }
      } catch {
        // ignore browse fallback error
      }
    }

    return out.slice(0, 18);
  }

  /** 将订阅质量、分辨率、特效的界面短标签展开为与 Web `constants.ts` 一致的正则，保留自定义正则。 */
  static normalizeSubscribeFilterOption(field: string, raw: string): string {
    const trimmed = (raw ?? '').trim();
    if (trimmed.length === 0) { return ''; }
    const lower = trimmed.toLowerCase();
    if (lower === '全部' || lower === 'all') { return ''; }
    if (field === 'quality') {
      if (lower === '蓝光原盘' || lower === '藍光原盤' || lower === 'blu-ray original' || lower === 'bluray original') {
        return 'Blu-?Ray.+VC-?1|Blu-?Ray.+AVC|UHD.+blu-?ray.+HEVC|MiniBD';
      }
      if (lower === 'remux') { return 'Remux'; }
      if (lower === 'bluray' || lower === 'blu-ray') { return 'Blu-?Ray'; }
      if (lower === 'uhd') { return 'UHD|UltraHD'; }
      if (lower === 'web-dl' || lower === 'webdl') { return 'WEB-?DL|WEB-?RIP'; }
      if (lower === 'hdtv') { return 'HDTV'; }
      if (lower === 'h265' || lower === 'h.265' || lower === 'hevc') { return '[Hx].?265|HEVC'; }
      if (lower === 'h264' || lower === 'h.264' || lower === 'avc') { return '[Hx].?264|AVC'; }
      return raw;
    }
    if (field === 'resolution') {
      if (lower === '4k') { return '4K|2160p|x2160'; }
      if (lower === '1080p') { return '1080[pi]|x1080'; }
      if (lower === '720p') { return '720[pi]|x720'; }
      return raw;
    }
    if (field === 'effect') {
      if (lower === '杜比视界' || lower === '杜比視界' || lower === 'dolby vision' || lower === 'dovi' || lower === 'dv') {
        return 'Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+';
      }
      if (lower === '杜比全景声' || lower === '杜比全景聲' || lower === 'dolby atmos' || lower === 'atmos') {
        return 'Dolby[\\s.]*\\+?Atmos|Atmos';
      }
      if (lower === 'hdr') { return '[\\s.]+HDR[\\s.]+|HDR10|HDR10\\+'; }
      if (lower === 'sdr') { return '[\\s.]+SDR[\\s.]+'; }
      return raw;
    }
    return raw;
  }

  /** 无损保存/更新订阅规则（保留未编辑服务端字段）。 */
  async saveSubscription(sub: MpSubscribeItem): Promise<boolean> {
    let payloadObj: Record<string, Object | null> = {};
    if (sub.rawJson && sub.rawJson.length > 2) {
      const parsed = asRec(parseJsonSafe(sub.rawJson));
      if (parsed) {
        // 旧稳定 ID 优先级高于路径。只在改选或清空时提交分类路径，让后端重新解析。
        for (const field of Object.keys(parsed)) {
          if (field !== 'media_category_id' && field !== 'media_category') { payloadObj[field] = parsed[field]; }
        }
        if (sub.mediaCategory !== undefined && sub.mediaCategory.trim() !== strVal(parsed, 'media_category').trim()) {
          payloadObj['media_category'] = sub.mediaCategory.trim() || null;
        }
      }
    } else if (sub.mediaCategory !== undefined) {
      payloadObj['media_category'] = sub.mediaCategory.trim() || null;
    }
    payloadObj['id'] = sub.id;
    payloadObj['name'] = sub.name;
    payloadObj['year'] = sub.year;
    payloadObj['type'] = sub.type;
    payloadObj['state'] = sub.state;
    payloadObj['quality'] = MoviePilotRepository.normalizeSubscribeFilterOption('quality', sub.quality);
    payloadObj['resolution'] = MoviePilotRepository.normalizeSubscribeFilterOption('resolution', sub.resolution);
    payloadObj['effect'] = MoviePilotRepository.normalizeSubscribeFilterOption('effect', sub.effect ?? '');
    payloadObj['best_version'] = sub.bestVersion ? 1 : 0;
    payloadObj['best_version_full'] = (sub.bestVersion && sub.bestVersionFull) ? 1 : 0;
    payloadObj['save_path'] = sub.savePath;
    if (sub.keyword !== undefined) { payloadObj['keyword'] = sub.keyword; }
    if (sub.type === '电视剧') {
      payloadObj['season'] = sub.hasSeason === false || sub.season < 0 ? null : sub.season;
      payloadObj['total_episode'] = Math.max(0, sub.totalEpisode);
      payloadObj['start_episode'] = Math.max(0, sub.startEpisode ?? 0);
    }
    if (sub.type === '音乐') {
      payloadObj['audio_quality'] = sub.audioQuality || null;
      payloadObj['audio_format'] = sub.audioFormat || null;
      payloadObj['min_bitrate'] = (sub.minBitrate ?? 0) > 0 ? (sub.minBitrate ?? 0) : null;
      payloadObj['min_bit_depth'] = (sub.minBitDepth ?? 0) > 0 ? (sub.minBitDepth ?? 0) : null;
      payloadObj['min_sample_rate'] = (sub.minSampleRate ?? 0) > 0 ? (sub.minSampleRate ?? 0) : null;
    }
    if (sub.episodeGroup !== undefined) { payloadObj['episode_group'] = sub.episodeGroup; }
    if (sub.downloader !== undefined) { payloadObj['downloader'] = sub.downloader; }
    if (sub.sites !== undefined) { payloadObj['sites'] = sub.sites; }
    if (sub.filterGroups !== undefined) { payloadObj['filter_groups'] = sub.filterGroups; }
    if (sub.include !== undefined) { payloadObj['include'] = sub.include; }
    if (sub.exclude !== undefined) { payloadObj['exclude'] = sub.exclude; }
    if (sub.customWords !== undefined) { payloadObj['custom_words'] = sub.customWords; }
    if (sub.searchImdbid !== undefined) { payloadObj['search_imdbid'] = sub.searchImdbid ? 1 : 0; }
    payloadObj['search_interval'] = (sub.interval ?? 0) > 0 ? (sub.interval ?? 0) : null;
    const resp = await this.putJson(['subscribe'], JSON.stringify(payloadObj), true);
    const ok = this.settingsWriteSucceeded(resp);
    if (ok) {
      this.invalidateSubscriptionsCache();
    }
    return ok;
  }

  /** 删除指定订阅。 */
  async deleteSubscribe(subId: number): Promise<boolean> {
    const resp = await this.deleteReq(['subscribe', String(subId)]);
    const ok = resp.status >= 200 && resp.status < 300;
    if (ok) {
      this.invalidateSubscriptionsCache();
    }
    return ok;
  }

  /** 分页拉取订阅历史记录（`GET /api/v1/subscribe/history/{mtype}?page=&count=`）。 */
  async fetchSubscribeHistory(mtype: string = '电影', page: number = 1, count: number = 30): Promise<MpSubscribeItem[]> {
    const normalizedType = mtype.trim().length > 0 ? mtype.trim() : '电影';
    const q: Record<string, string> = {};
    q['page'] = String(Math.max(1, Math.round(page)));
    q['count'] = String(Math.max(1, Math.round(count)));
    const resp = await this.get(['subscribe', 'history', normalizedType], q);
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(`HTTP ${resp.status}`);
    }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpSubscribeItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const parsed = this.parseSubscribeRecord(asRec(arr[i]));
      if (parsed) { out.push(parsed); }
    }
    return out;
  }

  /** 删除单条订阅历史记录（`DELETE /api/v1/subscribe/history/{history_id}`）。 */
  async deleteSubscribeHistory(historyId: number): Promise<boolean> {
    if (!Number.isFinite(historyId) || historyId <= 0) { return false; }
    const resp = await this.deleteReq(['subscribe', 'history', String(Math.round(historyId))]);
    if (resp.status < 200 || resp.status >= 300) { return false; }
    const parsed = asRec(parseJsonSafe(resp.body));
    if (parsed && parsed['success'] !== undefined) {
      return boolVal(parsed, 'success', true);
    }
    return true;
  }

  /** 从订阅历史记录重新发起订阅（`POST /api/v1/subscribe/`），剔除只读字段并保留原规则配置。 */
  async reSubscribeFromHistory(sub: MpSubscribeItem, fallbackType: string = '电影'): Promise<MpSubscribeMutationResult> {
    const excludedKeys: string[] = [
      'id', 'tmdbid', 'doubanid', 'bangumiid', 'mediaid',
      'poster', 'backdrop', 'vote', 'description', 'lack_episode',
      'completed_episode', 'completed_tracks', 'note', 'state', 'last_update',
      'username', 'current_priority', 'episode_priority', 'date',
      'current_audio_format', 'current_bitrate', 'current_bit_depth', 'current_sample_rate',
      'classification_rule_id', 'classification_policy_revision', 'classification_source',
      'execution_status', 'last_search'
    ];
    let rawRec: Record<string, Object> | null = null;
    if (sub.rawJson && sub.rawJson.length > 2) {
      rawRec = asRec(parseJsonSafe(sub.rawJson));
    }
    const cleanPayload: Record<string, Object> = {};
    if (rawRec) {
      const keys = Object.keys(rawRec);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (excludedKeys.indexOf(k) >= 0) { continue; }
        const val = rawRec[k];
        if (val === undefined || val === null) { continue; }
        if (k === 'search_interval' && Number(val) <= 0) { continue; }
        cleanPayload[k] = val;
      }
    }
    const resolvedType = (sub.type && sub.type.trim().length > 0) ? sub.type.trim() : fallbackType;
    cleanPayload['name'] = sub.name.trim();
    cleanPayload['type'] = resolvedType;
    if (sub.year && sub.year.trim().length > 0) {
      cleanPayload['year'] = sub.year.trim();
    }
    if (resolvedType === '电视剧' && sub.season > 0) {
      cleanPayload['season'] = Math.round(sub.season);
    }
    const existingSource = String(cleanPayload['media_source'] ?? '').trim();
    const existingMid = String(cleanPayload['media_id'] ?? '').trim();
    if (existingSource.length === 0 || existingMid.length === 0) {
      if (rawRec) {
        const tmdb = numVal(rawRec, 'tmdbid', 0);
        const douban = strVal(rawRec, 'doubanid').trim();
        const bangumi = numVal(rawRec, 'bangumiid', 0);
        if (tmdb > 0) {
          cleanPayload['media_source'] = 'themoviedb';
          cleanPayload['media_id'] = String(Math.round(tmdb));
        } else if (douban.length > 0) {
          cleanPayload['media_source'] = 'douban';
          cleanPayload['media_id'] = douban;
        } else if (bangumi > 0) {
          cleanPayload['media_source'] = 'bangumi';
          cleanPayload['media_id'] = String(Math.round(bangumi));
        }
      }
    }

    const resp = await this.postJson(['subscribe'], JSON.stringify(cleanPayload), true);
    const parsed = asRec(parseJsonSafe(resp.body));
    const ok = resp.status >= 200 && resp.status < 300 && parsed !== null && boolVal(parsed, 'success', false) === true;
    const dataRec = parsed ? asRec(parsed['data']) : null;
    const subId = numVal(dataRec, 'id', 0);
    const msg = strVal(parsed, 'message');
    if (ok) {
      this.invalidateSubscriptionsCache();
    }
    return {
      ok: ok,
      message: msg.length > 0 ? msg : (ok ? `已重新订阅「${sub.name}」` : '重新订阅失败，请稍后重试'),
      id: subId
    };
  }

  /** 读取可选规则及三个独立选择；失败返回未知，防止空草稿覆盖服务端。 */
  async fetchSubscribeRuleSettings(): Promise<MpSubscribeRuleSettings | null> {
    const query: Record<string, string> = {};
    query['include_usage'] = 'false';
    const responses = await Promise.all([
      this.get(['rule', 'groups'], query),
      this.get(['system', 'setting', 'SubscribeFilterRuleGroups']),
      this.get(['system', 'setting', 'BestVersionFilterRuleGroups']),
      this.get(['system', 'setting', 'SearchFilterRuleGroups'])
    ]);
    if (responses.some((response: NativeHttpResponse) => response.status < 200 || response.status >= 300)) { return null; }
    const envelopes = responses.map((response: NativeHttpResponse) => asRec(parseJsonSafe(response.body)));
    if (envelopes.some((root: Record<string, Object> | null) => !root || root['success'] !== true)) { return null; }
    const roots = responses.map((response: NativeHttpResponse) => unwrapObject(parseJsonSafe(response.body)));
    const groups = roots[0];
    if (!groups || !Array.isArray(groups['rule_groups'])) { return null; }
    const options: string[] = [];
    for (const value of asArr(groups['rule_groups'])) {
      const name = strVal(asRec(value), 'name');
      if (name.length > 0 && !options.includes(name)) { options.push(name); }
    }
    const selections: string[][] = [];
    for (let i = 1; i < roots.length; i++) {
      const record = roots[i];
      if (!record || record['value'] === undefined) { return null; }
      const value = record['value'];
      if (value === null) { selections.push([]); continue; }
      if (!Array.isArray(value)) { return null; }
      const selected: string[] = [];
      for (const item of asArr(value)) {
        if (typeof item !== 'string') { return null; }
        if (!selected.includes(item)) { selected.push(item); }
      }
      selections.push(selected);
    }
    return { options: options, subscribeGroups: selections[0], bestVersionGroups: selections[1], searchGroups: selections[2] };
  }

  /** 三种用途分别保存为名称数组，不覆盖用户自定义规则内容。 */
  async saveSubscribeRuleSettings(settings: MpSubscribeRuleSettings): Promise<boolean> {
    const results = await Promise.all([
      this.saveSystemSettingScalar('SubscribeFilterRuleGroups', JSON.stringify(settings.subscribeGroups)),
      this.saveSystemSettingScalar('BestVersionFilterRuleGroups', JSON.stringify(settings.bestVersionGroups)),
      this.saveSystemSettingScalar('SearchFilterRuleGroups', JSON.stringify(settings.searchGroups))
    ]);
    return results.every((ok: boolean) => ok);
  }

  /** 获取用户优先级规则组列表：优先走 V3 `GET /api/v1/rule/groups?include_usage=false`，兼容回退旧设置项。 */
  async fetchFilterRuleGroups(): Promise<MpFilterRuleGroup[]> {
    try {
      const v3Query: Record<string, string> = {};
      v3Query['include_usage'] = 'false';
      const v3Resp = await this.get(['rule', 'groups'], v3Query);
      if (v3Resp.status === 200) {
        const v3Root = unwrapObject(parseJsonSafe(v3Resp.body));
        const v3Arr = v3Root ? asArr(v3Root['rule_groups']) : [];
        const v3Out: MpFilterRuleGroup[] = [];
        for (let i = 0; i < v3Arr.length; i++) {
          const r = asRec(v3Arr[i]);
          if (!r) { continue; }
          const name = strVal(r, 'name').trim();
          if (name.length > 0) {
            v3Out.push({ name: name, ruleString: strVal(r, 'rule_string') });
          }
        }
        if (v3Out.length > 0) { return v3Out; }
      }
    } catch {
      // 回退到旧接口
    }
    const resp = await this.get(['system', 'setting', 'UserFilterRuleGroups']);
    if (resp.status !== 200) { return []; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    const arr = root ? asArr(root['value']) : [];
    const out: MpFilterRuleGroup[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const name = strVal(r, 'name').trim();
      if (name.length > 0) {
        out.push({ name: name, ruleString: strVal(r, 'rule_string') });
      }
    }
    return out;
  }

  /** 多站点资源搜索（支持关键词 + 多选站点 ID；留空返回最近搜索结果或站点浏览）。 */
  async searchSiteResources(keyword: string, siteIds: number[] = []): Promise<MpResourceItem[]> {
    if (!MoviePilotRepository.isResourceSearchEnabled()) { return []; }
    const q: Record<string, string> = {};
    const searching = keyword.trim().length > 0;
    if (searching) { q['keyword'] = keyword.trim(); }
    if (siteIds.length > 0) { q['sites'] = siteIds.join(','); }
    let resp: NativeHttpResponse;
    if (searching) {
      // 多名称搜索可能先在服务端完成多轮查询，再返回整批结果。
      resp = await this.get(['search', 'title'], q, false, undefined, 90000);
    } else if (siteIds.length === 1) {
      resp = await this.get(['site', 'resource', String(siteIds[0])]);
    } else {
      resp = await this.get(['search', 'last']);
    }
    const parsed = parseJsonSafe(resp.body);
    const envelope = asRec(parsed);
    // 模糊搜索的旧版空结果回执仍表示有效的空列表。
    if (searching && resp.status === 200 && envelope?.['success'] === false &&
      strVal(envelope, 'message') === '未搜索到任何资源') { return []; }
    if (searching && (resp.status !== 200 || !hasArrayPayload(parsed) || envelope?.['success'] === false)) {
      throw new Error('资源搜索失败');
    }
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parsed);
    const out: MpResourceItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const parsedItem = this.parseResourceRecord(r);
      const sid = parsedItem.siteId ?? 0;
      if (siteIds.length > 1 && sid > 0 && !siteIds.includes(sid)) { continue; }
      out.push(parsedItem);
    }
    return out;
  }

  /** 确保已持有后端同源短效资源 Cookie（`GET /api/v1/media/source`），支持 401 时强制续签。 */
  private async ensureResourceCookie(forceRefresh: boolean = false): Promise<void> {
    if (this.token.length === 0) { return; }
    if (!forceRefresh && this.transport.hasCookie('MoviePilot')) { return; }
    await this.get(['media', 'source']);
  }

  /**
   * 通过 SSE 流式接口（`GET /api/v1/search/title/stream`）执行站点资源搜索并实时回调阶段进度与增量结果；
   * 若服务端不支持流式、资源 Cookie 续签后仍 401 或发生传输/协议异常，自动回退至普通 REST 搜索接口；
   * 遇到明确业务错误事件（`type === 'error'`）时直接抛出 `ResourceSearchBusinessError` 且不回退。
   */
  async streamSearchSiteResources(
    keyword: string,
    siteIds: number[] = [],
    onProgress?: (snapshot: ResourceSearchStreamProgress<MpResourceItem>) => void,
    onRegisterCancel?: (cancel: () => void) => void
  ): Promise<MpResourceItem[]> {
    if (!MoviePilotRepository.isResourceSearchEnabled()) { return []; }
    const cleanKeyword = keyword.trim();
    if (cleanKeyword.length === 0) {
      const results = await this.searchSiteResources(keyword, siteIds);
      if (onProgress) {
        onProgress({
          items: results.slice(),
          progressText: '',
          progressValue: 100,
          stage: 'done',
          totalItems: results.length,
          candidateCount: 0,
          hasFilterRejections: false,
          finalResultApplied: true,
          isCompleted: true,
          businessError: '',
          filteredEmptyMessage: ''
        });
      }
      return results;
    }

    const owner = this.authLifecycleGeneration();
    const activeToken = this.token;
    const activeBase = this.baseUrl;
    const q: Record<string, string> = {};
    q['keyword'] = cleanKeyword;
    if (siteIds.length > 0) { q['sites'] = siteIds.join(','); }
    const streamUrl = RustCoreBridge.buildV3EndpointUrl(activeBase, ['search', 'title', 'stream'], q);

    let cancelled = false;
    let activeHandle: NativeSsePostRequest | null = null;
    const cancelStream = (): void => {
      cancelled = true;
      if (activeHandle) {
        activeHandle.cancel();
        activeHandle = null;
      }
    };
    if (onRegisterCancel) { onRegisterCancel(cancelStream); }

    const parseStreamItem = (rec: Record<string, Object>): MpResourceItem | null => {
      const parsedItem = this.parseResourceRecord(rec);
      const sid = parsedItem.siteId ?? 0;
      if (siteIds.length > 1 && sid > 0 && !siteIds.includes(sid)) { return null; }
      return parsedItem;
    };
    const keyOfItem = (item: MpResourceItem): string => {
      const enc = item.enclosure.trim();
      const page = item.pageUrl.trim();
      const identity = enc.length > 0 ? enc : (page.length > 0 ? page : item.title);
      return `${item.siteId ?? 0}|${item.siteName}|${identity}`;
    };

    try {
      await this.ensureResourceCookie(false);
      if (cancelled || owner !== this.authLifecycleGeneration()) {
        throw new Error('SSE_CANCELLED');
      }

      const reducer = new ResourceSearchStreamReducer<MpResourceItem>(parseStreamItem, keyOfItem);
      let receivedAnyFrame = false;

      const collectOnce = async (): Promise<void> => {
        let frameError: Object = new Error('SSE_FRAME_ERROR');
        let hasFrameError = false;
        const handle = this.transport.startResourceSseGet(
          streamUrl,
          activeToken,
          {},
          (ev: SseEventChunk) => {
            if (cancelled || hasFrameError || owner !== this.authLifecycleGeneration()) { return; }
            const rawData = ev.data.trim();
            if (rawData.length === 0 || rawData === '[DONE]') { return; }
            receivedAnyFrame = true;
            try {
              const snap = reducer.applyFrameJson(rawData);
              if (onProgress) { onProgress(snap); }
              if (snap.businessError.length > 0) {
                frameError = new ResourceSearchBusinessError(snap.businessError);
                hasFrameError = true;
                handle.cancel();
              }
            } catch (err) {
              frameError = err instanceof Error
                ? err
                : new ResourceSearchStreamError('INVALID_EVENT_JSON', '搜索流事件 JSON 格式无效');
              hasFrameError = true;
              handle.cancel();
            }
          }
        );
        activeHandle = handle;
        try {
          await handle.completion;
        } catch (completionErr) {
          if (hasFrameError) { throw frameError as Error; }
          if (cancelled) { throw new Error('SSE_CANCELLED'); }
          throw completionErr instanceof Error ? completionErr : new Error('SSE_NETWORK_ERROR');
        } finally {
          if (activeHandle === handle) { activeHandle = null; }
        }
        if (hasFrameError) { throw frameError as Error; }
      };

      try {
        await collectOnce();
      } catch (firstErr) {
        if (firstErr instanceof ResourceSearchBusinessError) { throw firstErr; }
        if (cancelled || owner !== this.authLifecycleGeneration()) {
          throw new Error('SSE_CANCELLED');
        }
        if (firstErr instanceof Error && firstErr.message === 'SSE_RESOURCE_UNAUTHORIZED' && !receivedAnyFrame) {
          await this.ensureResourceCookie(true);
          if (cancelled || owner !== this.authLifecycleGeneration()) {
            throw new Error('SSE_CANCELLED');
          }
          await collectOnce();
        } else {
          throw firstErr instanceof Error ? firstErr : new Error('SSE_NETWORK_ERROR');
        }
      }

      if (cancelled || owner !== this.authLifecycleGeneration()) {
        throw new Error('SSE_CANCELLED');
      }
      const completed = reducer.finish();
      if (onProgress) { onProgress(completed); }
      return completed.items;
    } catch (err) {
      if (err instanceof ResourceSearchBusinessError) { throw err; }
      if (
        cancelled ||
        owner !== this.authLifecycleGeneration() ||
        (err instanceof Error && err.message === 'SSE_CANCELLED')
      ) {
        throw err instanceof Error ? err : new Error('SSE_CANCELLED');
      }
      // 服务端不支持流式、Cookie 续签失败或传输异常时自动回退至普通 REST 搜索接口。
      const fallback = await this.searchSiteResources(keyword, siteIds);
      if (cancelled || owner !== this.authLifecycleGeneration()) {
        throw new Error('SSE_CANCELLED');
      }
      if (onProgress) {
        onProgress({
          items: fallback.slice(),
          progressText: '',
          progressValue: 100,
          stage: 'done',
          totalItems: fallback.length,
          candidateCount: 0,
          hasFilterRejections: false,
          finalResultApplied: true,
          isCompleted: true,
          businessError: '',
          filteredEmptyMessage: ''
        });
      }
      return fallback;
    }
  }

  /** 推送资源种子到指定下载器。 */
  async pushDownload(item: MpResourceItem, downloader: string = '', savePath: string = ''): Promise<boolean> {
    if (!MoviePilotRepository.isResourceSearchEnabled()) { return false; }
    const bodyObj: Record<string, Object> = {};
    if (item.rawJson && item.rawJson.length > 2) {
      const rawRec = asRec(parseJsonSafe(item.rawJson));
      if (rawRec) {
        bodyObj['torrent_in'] = rawRec['torrent_info'] ?? rawRec;
        if (rawRec['media_info']) { bodyObj['media_in'] = rawRec['media_info']; }
      }
    }
    if (!bodyObj['torrent_in']) {
      const tInfo: Record<string, Object> = {};
      tInfo['title'] = item.title;
      tInfo['enclosure'] = item.enclosure;
      tInfo['page_url'] = item.pageUrl;
      tInfo['size'] = item.sizeBytes;
      tInfo['site_name'] = item.siteName;
      bodyObj['torrent_in'] = tInfo;
    }
    if (downloader.length > 0) { bodyObj['downloader'] = downloader; }
    if (savePath.trim().length > 0) { bodyObj['save_path'] = savePath.trim(); }
    const resp = await this.postJson(['download', 'add'], JSON.stringify(bodyObj));
    return resp.status >= 200 && resp.status < 300;
  }

  /** 读写前后均复核当前账号、资源开关与下载管理子权限。 */
  canManageDownload(owner: number): boolean {
    return owner === this.settingsSessionGeneration() && MoviePilotRepository.isResourceSearchEnabled() &&
      harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.downloading' });
  }

  /** 公开下载器目录只包含已启用的名称和类型，普通账号无需读取系统配置。 */
  async downloadClients(): Promise<DownloadClient[]> {
    const rows = this.downloadRows(await this.get(['download', 'clients']));
    const clients: DownloadClient[] = [];
    for (const row of rows) {
      const item = asRec(row);
      if (!item || typeof item['name'] !== 'string' || typeof item['type'] !== 'string') {
        throw new Error('下载器信息不完整');
      }
      clients.push({ name: item['name'] as string, type: item['type'] as string });
    }
    return clients;
  }

  /** 识别列表加载失败和业务错误，禁止用失败响应构造可写空设置。 */
  private downloadRows(response: NativeHttpResponse): Object[] {
    const parsed = parseJsonSafe(response.body);
    const success = asRec(parsed)?.['success'];
    if (response.status !== 200 || (success !== undefined && success !== true) || !hasArrayPayload(parsed)) {
      throw new Error('下载信息读取失败');
    }
    return unwrapArray(parsed);
  }

  /** 校验长按动作和编辑器所持的原始任务身份。 */
  private checkDownload(target: DownloadTarget, editing: boolean = true): void {
    if (!this.canManageDownload(target.owner) || !target.downloader.trim() || !target.hash.trim() ||
      target.hash === '.' || target.hash === '..' || (editing && !editableDownload(target))) {
      throw new Error('下载任务已失效或无操作权限');
    }
  }

  /** 按实例重新读取任务，拒绝缓存中的展示值和重复身份。 */
  async downloadSettings(target: DownloadTarget): Promise<DownloadTaskSettings> {
    this.checkDownload(target);
    const query: Record<string, string> = {};
    query['name'] = target.downloader;
    const result = await Promise.all([this.downloadClients(), this.get(['download'], query, true)]);
    this.checkDownload(target);
    return new DownloadTaskSettings(target, result[0], this.downloadRows(result[1]));
  }

  /** HTTP 成功时继续核对部分失败回执，不能丢掉已执行的子操作。 */
  private downloadReceipt(target: DownloadTarget, response: NativeHttpResponse): Record<string, Object> {
    this.checkDownload(target);
    const row = asRec(parseJsonSafe(response.body));
    if (response.status !== 200 || !row) { throw new Error('未收到任务操作回执'); }
    return row;
  }

  /** 没有变更不发送 PATCH，返回未确认的操作组供用户重试。 */
  async saveDownloadSettings(editor: DownloadTaskSettings): Promise<string[] | undefined> {
    const target = editor.target;
    this.checkDownload(target);
    const request = editor.submission();
    if (!request) { return undefined; }
    const url = this.buildEndpointUrlSafe(['download', target.hash]);
    const headers = this.withAuthenticatedClientHeaders();
    const response = await this.transport.execute(url, 'PATCH', this.token, request.body, 'application/json', headers);
    return editor.accept(request, this.downloadReceipt(target, response));
  }

  /** 无用户确认的预览时只查询路径，每份预览只允许一次执行。 */
  async classifyDownload(editor: DownloadTaskSettings, category: string, rename: boolean,
    plan?: DownloadSourcePlan): Promise<DownloadSourcePlan> {
    const target = editor.target;
    this.checkDownload(target);
    const request = editor.sourceRequest(category, rename, plan);
    const response = await this.postJson(['download', target.hash, 'classify-source'], request.body);
    return editor.acceptSource(request, this.downloadReceipt(target, response), plan);
  }

  /** 旧任务也可按原始实例与哈希操作，业务失败不能视为成功。 */
  async changeDownload(target: DownloadTarget, action: 'start' | 'stop' | 'delete'): Promise<boolean> {
    this.checkDownload(target, false);
    const query: Record<string, string> = {};
    query['name'] = target.downloader;
    const response = action === 'delete' ? await this.deleteReq(['download', target.hash], query) :
      await this.get(['download', action, target.hash], query);
    this.checkDownload(target, false);
    return response.status === 200 && asRec(parseJsonSafe(response.body))?.['success'] === true;
  }

  /** 同时核验登录代次、搜索服务开关和站点管理权限。 */
  canManageSites(owner: number): boolean {
    return owner === this.settingsSessionGeneration() && MoviePilotRepository.isResourceSearchEnabled() &&
      harmonyPermissionAllows(this.permissionState, { category: 'manage', feature: 'manage.site' });
  }

  /** 只有当前实例管理员能读写系统配置。 */
  canConfigureSites(owner: number): boolean {
    return this.canManageSites(owner) && this.isSuperuser;
  }

  /** 仅向表单传递经过校验的站点字段。 */
  async readSitePolicy(owner: number): Promise<SitePolicy> {
    if (!this.canConfigureSites(owner)) { throw new Error('当前会话不可配置站点'); }
    const response = await this.get(['system', 'env']);
    if (!this.canConfigureSites(owner)) { throw new Error('当前会话已变化'); }
    return new SitePolicy(owner, this.requireSettingsObject(response, '读取站点设置失败'));
  }

  /** 校验最新值后仅写改动项，失败时保留表单与首次快照。 */
  async saveSitePolicy(policy: SitePolicy, draft: Record<string, string>): Promise<MpOperationOutcome> {
    const failure: MpOperationOutcome = { ok: false, message: '未能保存全部设置，请重试' };
    try {
      const latest = await this.readSitePolicy(policy.owner);
      const changes = policy.patch(draft, latest);
      if (!this.canConfigureSites(policy.owner)) { return failure; }
      if (Object.keys(changes).length) {
        const reply = await this.postJson(['system', 'env'], JSON.stringify(changes));
        if (!this.canConfigureSites(policy.owner) || !this.settingsWriteSucceeded(reply)) { return failure; }
      }
      return { ok: true, message: '站点设置已保存' };
    } catch (err) {
      if ((err as Error).message === '站点设置已变化，请重新打开') { return { ok: false, message: '站点设置已变化，请重新打开' }; }
      return failure;
    }
  }

  /** 仅在用户明确触发后启动同步或已确认的重置。 */
  async runSiteMaintenance(owner: number, reset: boolean): Promise<boolean> {
    if (!this.canConfigureSites(owner)) { return false; }
    try {
      const reply = await this.postJson(['site', reset ? 'reset' : 'cookiecloud'], '{}');
      if (!this.canConfigureSites(owner) || !this.settingsWriteSucceeded(reply)) { return false; }
      if (reset) { this.siteIconCache.clear(); }
      return true;
    } catch { return false; }
  }

  /** 读取站点完整详情，拒绝身份错配、裁剪数据或业务失败。 */
  async openSiteEditor(owner: number, id: number): Promise<SiteEditor> {
    if (!this.canManageSites(owner) || !Number.isSafeInteger(id) || id < 0) { throw new Error('当前会话不可编辑站点'); }
    if (id === 0) { return new SiteEditor(owner, 0, {}); }
    const response = await this.get(['site', String(id)]);
    if (!this.canManageSites(owner) || response.status !== 200) { throw new Error('读取站点详情失败'); }
    const root = asRec(parseStorageJson(response.body));
    if (!root || (root['success'] !== undefined && root['success'] !== true)) { throw new Error('站点详情不可用'); }
    const row = root['success'] === true ? asRec(root['data']) : root;
    if (!row) { throw new Error('站点详情不完整'); }
    return new SiteEditor(owner, id, row);
  }

  /** 保存前比对服务器完整快照，失败时继续保留原表单。 */
  async saveSite(editor: SiteEditor, draft: SiteDraft): Promise<MpOperationOutcome> {
    const failure: MpOperationOutcome = { ok: false, message: '站点保存失败，请检查配置后重试' };
    if (!this.canManageSites(editor.owner) || draft.error(editor.id === 0)) { return failure; }
    try {
      const body = editor.payload(draft, MoviePilotRepository.isLiteEdition());
      if (editor.id > 0 && !editor.matches(await this.openSiteEditor(editor.owner, editor.id))) {
        return { ok: false, message: '站点配置已变化，请重新打开' };
      }
      if (!this.canManageSites(editor.owner)) { return failure; }
      const resp = editor.id === 0 ? await this.postJson(['site'], body, true) : await this.putJson(['site'], body, true);
      if (this.canManageSites(editor.owner) && this.settingsWriteSucceeded(resp)) {
        return { ok: true, message: editor.id === 0 ? '已新增站点' : '已保存站点配置' };
      }
    } catch { return failure; }
    return failure;
  }

  /** 按原登录实例删除，业务拒绝不可视为成功。 */
  async deleteSite(siteId: number, owner: number): Promise<boolean> {
    if (!this.canManageSites(owner) || siteId <= 0) { return false; }
    try {
      const resp = await this.deleteReq(['site', String(siteId)]);
      return this.canManageSites(owner) && this.settingsWriteSucceeded(resp);
    } catch { return false; }
  }

  /** 连通性检测只处理当前实例内的明确成功回执。 */
  async testSiteConnectivity(siteId: number, owner: number): Promise<string> {
    if (!this.canManageSites(owner) || siteId <= 0) { return '当前会话不可操作站点'; }
    try {
      const resp = await this.get(['site', 'test', String(siteId)]);
      return this.canManageSites(owner) && this.settingsWriteSucceeded(resp) ? '连通正常' : '连接失败';
    } catch { return '连接失败'; }
  }

  /** 解码单次站点统计采样。 */
  private parseSiteUserDataRecord(r: Record<string, Object>): MpSiteUserDataRecord {
    return {
      domain: strVal(r, 'domain'),
      username: strVal(r, 'username'),
      userLevel: strVal(r, 'user_level'),
      joinAt: strVal(r, 'join_at'),
      upload: numVal(r, 'upload', 0),
      download: numVal(r, 'download', 0),
      ratio: numVal(r, 'ratio', 0),
      seeding: numVal(r, 'seeding', 0),
      seedingSize: numVal(r, 'seeding_size', 0),
      bonus: numVal(r, 'bonus', 0),
      messageUnread: numVal(r, 'message_unread', 0),
      updatedDay: strVal(r, 'updated_day'),
      updatedTime: strVal(r, 'updated_time')
    };
  }

  /** 拉取指定站点近 90 天历史用户统计数据（`GET /api/v1/site/userdata/{id}`）。 */
  async fetchSiteUserDataHistory(siteId: number, owner: number, refreshed: boolean = false): Promise<MpSiteUserDataRecord[]> {
    if (!this.canManageSites(owner) || siteId <= 0) { throw new Error('当前会话不可操作站点'); }
    const query: Record<string, string> = {};
    query['page'] = '1';
    query['count'] = '90';
    query['latest_seeding_only'] = 'true';
    const resp = await this.get(['site', 'userdata', String(siteId)], query);
    if (!this.canManageSites(owner) || resp.status !== 200) { throw new Error('读取站点统计失败'); }
    const root = asRec(parseJsonSafe(resp.body));
    if (!root || !Array.isArray(root['data']) || typeof root['success'] !== 'boolean') { throw new Error('站点统计格式异常'); }
    const arr = root['data'] as Object[];
    if (root['success'] !== true && (arr.length > 0 || refreshed)) { throw new Error('站点统计无效'); }
    const out: MpSiteUserDataRecord[] = [];
    for (const item of arr) {
      const r = asRec(item);
      if (!r) { throw new Error('站点统计记录异常'); }
      out.push(this.parseSiteUserDataRecord(r));
    }
    return out.sort((a: MpSiteUserDataRecord, b: MpSiteUserDataRecord) =>
      (a.updatedDay + a.updatedTime).localeCompare(b.updatedDay + b.updatedTime));
  }

  /** 触发实时更新，拒绝无业务回执或过期会话。 */
  async refreshSiteUserData(siteId: number, owner: number): Promise<MpOperationOutcome> {
    const failure: MpOperationOutcome = { ok: false, message: '刷新站点数据失败' };
    if (!this.canManageSites(owner) || siteId <= 0) { return failure; }
    try {
      const resp = await this.postJson(['site', 'userdata', String(siteId)], '{}');
      if (this.canManageSites(owner) && this.settingsWriteSucceeded(resp)) { return { ok: true, message: '已刷新站点数据' }; }
    } catch { return failure; }
    return failure;
  }

  /** 读取并无损维护系统数组；任何读取失败或损坏成员均阻止之后的整数组写回。 */
  private async fetchRawSettingArray(key: string, preserveIntegers: boolean = false): Promise<Record<string, Object>[]> {
    const resp = await this.get(['system', 'setting', key]);
    const root = this.requireSettingsObject(resp, `无法读取 ${key} 配置`, preserveIntegers);
    if (root['value'] === undefined) { throw new Error(`${key} 配置缺少值`); }
    if (root['value'] === null) { return []; }
    if (!Array.isArray(root['value'])) { throw new Error(`${key} 配置格式无效`); }
    const arr = asArr(root['value']);
    const out: Record<string, Object>[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { throw new Error(`${key} 配置包含无效成员`); }
      const name = r['name'];
      const type = r['type'];
      const enabled = r['enabled'];
      const defaultValue = r['default'];
      if (name !== undefined && typeof name !== 'string') { throw new Error(`${key} 配置名称格式无效`); }
      if (type !== undefined && typeof type !== 'string') { throw new Error(`${key} 配置类型格式无效`); }
      if (enabled !== undefined && typeof enabled !== 'boolean') { throw new Error(`${key} 配置启用状态格式无效`); }
      if (defaultValue !== undefined && typeof defaultValue !== 'boolean') { throw new Error(`${key} 配置默认状态格式无效`); }
      if ((key === 'Downloaders' || key === 'MediaServers' || key === 'Notifications')
        && r['config'] !== undefined && asRec(r['config']) === null) {
        throw new Error(`${key} 配置参数格式无效`);
      }
      if (key === 'Downloaders' || key === 'MediaServers') {
        const config = asRec(r['config']);
        if (config) {
          for (const field of ['host', 'username', 'password', 'apikey', 'token', 'play_host']) {
            if (config[field] !== undefined && typeof config[field] !== 'string') { throw new Error(`${key} 配置参数格式无效`); }
          }
        }
      }
      if (key === 'Notifications' && r['switchs'] !== undefined
        && (!Array.isArray(r['switchs']) || asArr(r['switchs']).some((value: Object) => typeof value !== 'string'))) {
        throw new Error(`${key} 开关配置格式无效`);
      }
      out.push(r);
    }
    return out;
  }

  /** 目录和下载器写回使用原生大整数 JSON，其他既有设置保持原序列化契约。 */
  private async saveRawSettingArray(key: string, items: Record<string, Object>[], preserveIntegers: boolean = false): Promise<boolean> {
    const payload = preserveIntegers ? StorageJSON.stringify(items) : JSON.stringify(items);
    const resp = await this.postJson(['system', 'setting', key], payload);
    return this.settingsWriteSucceeded(resp);
  }

  /** 严格解析列表后才允许编辑，身份不能重复或缺失。 */
  async fetchDownloaders(): Promise<MpServiceConfig[]> {
    const owner = this.settingsSessionGeneration();
    const raw = await this.fetchRawSettingArray('Downloaders', true);
    if (owner !== this.settingsSessionGeneration()) { throw new Error('登录已切换'); }
    const names = new Set<string>();
    return raw.map((r: Record<string, Object>): MpServiceConfig => {
      const cfg = asRec(r['config']);
      const name = strVal(r, 'name');
      const type = strVal(r, 'type');
      if (!name.trim() || !type.trim() || names.has(name.trim())) { throw new Error('下载器名称或类型冲突'); }
      names.add(name.trim());
      return {
        name: name, type: type, host: strVal(cfg, 'host'), username: strVal(cfg, 'username'), password: strVal(cfg, 'password'),
        apikey: strVal(cfg, 'apikey'), playHost: '', enabled: boolVal(r, 'enabled'), isDefault: boolVal(r, 'default'),
        rawJson: StorageJSON.stringify(r), downloader: downloaderOptions(r)
      };
    });
  }

  /** 重建完整目标行，禁止解析失败时用空对象覆盖扩展字段。 */
  private serviceSnapshot(row: MpServiceConfig): Record<string, Object> {
    const obj = asRec(parseStorageJson(row.rawJson));
    if (!obj) { throw new Error('服务快照损坏'); }
    return obj;
  }

  /** 写前检查登录和功能开关，失效草稿也不能向新实例发起读取。 */
  private canWriteDownloader(owner: number): boolean {
    return owner === this.settingsSessionGeneration() && this.isSuperuser && MoviePilotRepository.isResourceSearchEnabled();
  }

  /** 新增与编辑统一写入，目标消失或被修改时禁止降格为新增。 */
  async saveDownloader(item: MpServiceConfig, originalName: string | null, owner: number): Promise<boolean> {
    if (!this.canWriteDownloader(owner)) { return false; }
    const list = await this.fetchDownloaders();
    if (owner !== this.settingsSessionGeneration() || !item.name.trim() || !item.host.trim() || !item.type.trim()) { return false; }
    const index = list.findIndex((row: MpServiceConfig) => row.name === originalName);
    if (originalName !== null && (index < 0 || item.rawJson !== list[index].rawJson)) { return false; }
    if (list.some((row: MpServiceConfig, i: number) => i !== index && row.name.trim() === item.name.trim())) { return false; }
    const options = item.downloader;
    if (!options || !options.mappings.every((row: MpDownloaderMapping) => validDownloaderMapping(row))) { return false; }
    const obj: Record<string, Object> = index < 0 ? {} : this.serviceSnapshot(list[index]);
    const source: Record<string, Object> = asRec(obj['config']) ?? {};
    const cfg: Record<string, Object> = {};
    const previous = strVal(obj, 'type');
    const removed: string[] = previous === 'qbittorrent'
      ? ['apikey', 'category', 'sequentail', 'force_resume', 'first_last_piece', 'incomplete_files_ext']
      : previous === 'transmission' ? ['rename_partial_files'] : [];
    for (const key of Object.keys(source)) {
      if (previous === item.type || !removed.includes(key)) { cfg[key] = source[key]; }
    }
    if (item.type === 'qbittorrent') {
      cfg['apikey'] = item.apikey.trim();
      cfg['category'] = options.category;
      cfg['sequentail'] = options.sequentail;
      cfg['force_resume'] = options.forceResume;
      cfg['first_last_piece'] = options.firstLastPiece;
      cfg['incomplete_files_ext'] = options.incompleteFilesExt;
    } else if (item.type === 'transmission') { cfg['rename_partial_files'] = options.renamePartialFiles; }
    cfg['host'] = item.host.trim();
    cfg['username'] = item.username.trim();
    cfg['password'] = item.password;
    obj['name'] = item.name.trim();
    obj['type'] = item.type;
    obj['enabled'] = item.enabled;
    obj['default'] = item.enabled && item.isDefault;
    obj['config'] = cfg;
    obj['path_mapping'] = options.mappings.map((row: MpDownloaderMapping): string[] => [row.prefix + row.path, row.destination]);
    const next = list.map((row: MpServiceConfig): Record<string, Object> => this.serviceSnapshot(row));
    if (index < 0) { next.push(obj); } else { next[index] = obj; }
    return this.writeDownloaders(next, item.enabled && item.isDefault ? next.indexOf(obj) : -1, owner);
  }

  /** 删除只针对用户看到的原记录，其他实例即使有新变更也完整保留。 */
  async deleteDownloader(name: string, original: string, owner: number): Promise<boolean> {
    if (!this.canWriteDownloader(owner)) { return false; }
    const list = await this.fetchDownloaders();
    const index = list.findIndex((row: MpServiceConfig) => row.name === name && row.rawJson === original);
    if (index < 0) { return false; }
    list.splice(index, 1);
    return this.writeDownloaders(list.map((row: MpServiceConfig): Record<string, Object> => this.serviceSnapshot(row)), -1, owner);
  }

  /** 从启用实例选出唯一默认项，提交前和返回后都核实登录归属。 */
  private async writeDownloaders(rows: Record<string, Object>[], selected: number, owner: number): Promise<boolean> {
    if (!this.canWriteDownloader(owner)) { return false; }
    let index = selected;
    if (index < 0) { index = rows.findIndex((row: Record<string, Object>) => boolVal(row, 'enabled') && boolVal(row, 'default')); }
    if (index < 0) { index = rows.findIndex((row: Record<string, Object>) => boolVal(row, 'enabled')); }
    for (let i = 0; i < rows.length; i++) {
      if (boolVal(rows[i], 'default') !== (i === index)) { rows[i]['default'] = i === index; }
    }
    const saved = await this.saveRawSettingArray('Downloaders', rows, true);
    return saved && owner === this.settingsSessionGeneration();
  }

  /** 只允许当前管理员使用原配置版本提交单个目录。 */
  async localLibraries(owner: number, change?: MpLocalFolder): Promise<MpLocalLibraries> {
    if (!this.canWriteMediaServer(owner)) { throw new Error('登录已切换'); }
    const path = ['mediaserver', 'local-libraries'];
    const response = change ? await this.postJson(path, JSON.stringify(change)) : await this.get(path);
    if (!this.canWriteMediaServer(owner)) { throw new Error('登录已切换'); }
    const data = asRec(parseJsonSafe(response.body));
    const detail = data ? (strVal(data, 'detail') || strVal(data, 'message')) : '';
    if (response.status === 409) { throw new Error(detail || '配置已更改，请重新读取'); }
    if (response.status !== 200 || !data || data['success'] !== true) { throw new Error(detail || '请检查后端版本、目录和成员设置'); }
    const value = data['data'] as MpLocalLibraries;
    if (!value || !value.revision || !value.members || !Array.isArray(value.folders)) { throw new Error('配置格式无效'); }
    this.cachedMediaServers = new Map<string, string>();
    this.invalidateMediaServersCache();
    if (change && change.action !== 'refresh') {
      AppStorage.setOrCreate<string>(MoviePilotRepository.KEY_LOCAL_LIBRARY_REVISION, value.revision);
    }
    return value;
  }

  /** 完整读取媒体服务器，保留未知类型、大整数和隐藏实例。 */
  async fetchMediaServers(): Promise<MpServiceConfig[]> {
    const owner = this.settingsSessionGeneration();
    const raw = await this.fetchRawSettingArray('MediaServers', true);
    if (owner !== this.settingsSessionGeneration()) { throw new Error('登录已切换'); }
    const names = new Set<string>();
    return raw.map((r: Record<string, Object>): MpServiceConfig => {
      const name = strVal(r, 'name');
      const type = strVal(r, 'type').toLowerCase();
      if (!name.trim() || !type.trim() || names.has(name.trim())) { throw new Error('媒体服务器名称或类型冲突'); }
      names.add(name.trim());
      const cfg = asRec(r['config']);
      return {
        name: name, type: type, host: strVal(cfg, 'host'), username: strVal(cfg, 'username'), password: strVal(cfg, 'password'),
        apikey: strVal(cfg, type === 'plex' ? 'token' : 'apikey'), playHost: strVal(cfg, 'play_host'),
        enabled: boolVal(r, 'enabled'), isDefault: false, media: mediaServerOptions(r), rawJson: StorageJSON.stringify(r)
      };
    });
  }

  /** Web 同步配置优先使用库记录 id，浏览页的项目 item_id 仅作旧接口回退。 */
  async mediaServerLibraryOptions(server: string, owner: number): Promise<Map<string, string>> {
    const choices = new Map<string, string>();
    if (!server || !this.canWriteMediaServer(owner)) { return choices; }
    const query: Record<string, string> = { 'server': server };
    const response = await this.get(['mediaserver', 'library'], query);
    if (!this.canWriteMediaServer(owner) || response.status !== 200) { return choices; }
    const parsed = parseStorageJson(response.body);
    const root = asRec(parsed);
    if (root && root['success'] !== true) { return choices; }
    for (const value of unwrapArray(parsed)) {
      const row = asRec(value);
      if (!row) { continue; }
      const id = row['id'] ?? row['item_id'];
      if ((typeof id === 'number' || typeof id === 'string' || typeof id === 'bigint') && String(id).trim()) {
        choices.set(String(id), strVal(row, 'name') || String(id));
      }
    }
    return choices;
  }

  /** 提交和回执都绑定当前管理员代次，关闭音乐时不能改写原有音乐服务。 */
  private canWriteMediaServer(owner: number, type: string = ''): boolean {
    return this.isSuperuser && owner === this.settingsSessionGeneration() && (type !== 'navidrome' || MoviePilotRepository.isMusicEnabled());
  }

  /** 写前重新读取原记录，禁止同名、并发修改或失效的编辑变成新增。 */
  async saveMediaServer(item: MpServiceConfig, originalName: string | null, owner: number): Promise<boolean> {
    if (!this.canWriteMediaServer(owner, item.type)) { return false; }
    const list = await this.fetchMediaServers();
    const index = list.findIndex((row: MpServiceConfig) => row.name === originalName);
    if (originalName !== null && (index < 0 || !item.rawJson || item.rawJson !== list[index].rawJson)) { return false; }
    const previous = index < 0 ? '' : list[index].type;
    const options = item.media;
    if (!this.canWriteMediaServer(owner, previous) || !item.name.trim() || !item.host.trim() || !options ||
      !validMediaServerOptions(item.type, options) || list.some((row: MpServiceConfig, i: number) => i !== index && row.name.trim() === item.name.trim())) { return false; }
    const rows = list.map((row: MpServiceConfig): Record<string, Object> => this.serviceSnapshot(row));
    const raw: Record<string, Object> = index < 0 ? {} : rows[index];
    const source: Record<string, Object> = asRec(raw['config']) ?? {};
    const obj: Record<string, Object> = {};
    const cfg: Record<string, Object> = {};
    const changed = previous !== item.type;
    const old = index < 0 ? undefined : list[index].media;
    const scanChanged = item.type === 'ugreen' && options.mode !== 'media_service' && old?.scan !== options.scan;
    const known = ['username', 'password', 'apikey', 'token', 'timeout', 'access_code', 'mode', 'scan_mode', 'scan_type', 'verify_ssl'];
    for (const key of Object.keys(raw)) { if (key !== 'sync_interval') { obj[key] = raw[key]; } }
    for (const key of Object.keys(source)) {
      if ((changed && known.includes(key)) || (scanChanged && key === 'scan_type')) { continue; }
      cfg[key] = source[key];
    }
    cfg['host'] = item.host.trim();
    cfg['play_host'] = item.playHost.trim();
    if (['emby', 'jellyfin', 'mediavault'].includes(item.type)) { cfg['apikey'] = item.apikey.trim(); }
    if (item.type === 'emby') { cfg['username'] = item.username.trim(); }
    if (['trimemedia', 'ugreen', 'zspace', 'navidrome'].includes(item.type)) {
      cfg['username'] = item.username.trim();
      cfg['password'] = item.password;
    }
    if (item.type === 'trimemedia') { cfg['access_code'] = options.accessCode; }
    if (item.type === 'plex') { cfg['token'] = item.apikey.trim(); cfg['timeout'] = Number(options.timeout); }
    if (item.type === 'ugreen') {
      if (changed || old?.mode !== options.mode || !cfg['mode']) { cfg['mode'] = options.mode; }
      if (scanChanged || (options.mode !== 'media_service' && !cfg['scan_mode'])) { cfg['scan_mode'] = options.scan; }
      cfg['verify_ssl'] = options.verifySSL;
    }
    obj['name'] = item.name.trim();
    obj['type'] = item.type;
    obj['enabled'] = item.enabled;
    obj['config'] = cfg;
    if (options.interval.trim()) { obj['sync_interval'] = Number(options.interval); }
    if (changed || JSON.stringify(old?.libraries) !== JSON.stringify(options.libraries)) { obj['sync_libraries'] = options.libraries; }
    if (index < 0) { rows.push(obj); } else { rows[index] = obj; }
    if (!this.canWriteMediaServer(owner, item.type)) { return false; }
    const saved = await this.saveRawSettingArray('MediaServers', rows, true);
    if (!this.canWriteMediaServer(owner, item.type)) { return false; }
    if (saved) {
      this.cachedMediaServers = new Map<string, string>();
      this.invalidateMediaServersCache();
    }
    return saved;
  }

  /** 删除目标必须仍属于同一会话并完全匹配确认时的快照。 */
  async deleteMediaServer(name: string, snapshot: string, owner: number): Promise<boolean> {
    if (!this.canWriteMediaServer(owner)) { return false; }
    const rows = await this.fetchMediaServers();
    const index = rows.findIndex((row: MpServiceConfig) => row.name === name && row.rawJson === snapshot);
    if (index < 0 || !this.canWriteMediaServer(owner, rows[index].type)) { return false; }
    rows.splice(index, 1);
    const saved = await this.saveRawSettingArray('MediaServers', rows.map((row: MpServiceConfig): Record<string, Object> => this.serviceSnapshot(row)), true);
    if (!this.canWriteMediaServer(owner)) { return false; }
    if (saved) {
      this.cachedMediaServers = new Map<string, string>();
      this.invalidateMediaServersCache();
    }
    return saved;
  }

  /** 一次查询精确的存储实例，只接受服务端确认的整理方式。 */
  private async directoryTransferCatalog(owner: number, target: string): Promise<Record<string, Object>> {
    if (!this.canConfigureSystem(owner) || !target.trim()) { throw new Error('存储不可用'); }
    const response = await this.manageStorage(target, 'support_transtype');
    const types = asRec(response.data?.['transtype']);
    if (!this.canConfigureSystem(owner) || !response.success || !types) { throw new Error('整理方式读取失败'); }
    for (const key of Object.keys(types)) {
      if (!key.trim() || typeof types[key] !== 'string' || !String(types[key]).trim()) { throw new Error('整理方式无效'); }
    }
    return types;
  }

  /** 整理方式只取两端共同声明的项，不同账号间一律不提供链接。 */
  async directoryTransfers(owner: number, source: string, target: string): Promise<string[][]> {
    const origin = await this.directoryTransferCatalog(owner, source);
    const destination = source === target ? origin : await this.directoryTransferCatalog(owner, target);
    const result: string[][] = [['', '不整理']];
    for (const key of Object.keys(origin)) {
      if (typeof destination[key] === 'string' && (source === target || !['link', 'softlink', 'reflink'].includes(key))) {
        result.push([key, String(origin[key])]);
      }
    }
    return result;
  }

  /** 只使用完整的活动分类目录，拒绝重复 ID 或字段缺失的记录。 */
  async directoryCategories(owner: number): Promise<MpDirectoryCategory[]> {
    if (!this.canConfigureSystem(owner)) { throw new Error('需要管理员权限'); }
    const response = await this.get(['media', 'classification', 'policy']);
    const policy = this.requireSettingsObject(response, '读取分类失败');
    if (!this.canConfigureSystem(owner) || policy['schema_version'] !== 2 || !Array.isArray(policy['categories'])) {
      throw new Error('分类策略无效');
    }
    const seen = new Set<string>();
    const result: MpDirectoryCategory[] = [];
    for (const entry of asArr(policy['categories'])) {
      const row = asRec(entry);
      if (!row || typeof row['enabled'] !== 'boolean' || !Array.isArray(row['path'])) { throw new Error('分类无效'); }
      for (const key of ['id', 'name', 'media_type']) {
        if (typeof row[key] !== 'string' || !strVal(row, key).trim()) { throw new Error('分类字段无效'); }
      }
      const id = strVal(row, 'id');
      const path = asArr(row['path']);
      if (seen.has(id) || !path.length || path.some((part: Object) => typeof part !== 'string' || !String(part).trim())) {
        throw new Error('分类身份或路径无效');
      }
      seen.add(id);
      result.push({ id: id, name: strVal(row, 'name'), type: strVal(row, 'media_type'),
        path: path.join('/'), enabled: row['enabled'] === true });
    }
    return result;
  }

  /** 管理员读写时拒绝缺失、重复的目录名称及过期会话。 */
  private async readDirectoryRows(owner: number): Promise<Record<string, Object>[]> {
    if (!this.canConfigureSystem(owner)) { throw new Error('需要管理员权限'); }
    const rows = await this.fetchRawSettingArray('Directories', true);
    if (!this.canConfigureSystem(owner)) { throw new Error('登录已切换'); }
    const names = new Set<string>();
    for (const row of rows) {
      const name = strVal(row, 'name').trim();
      if (!name || names.has(name)) { throw new Error('目录名称为空或重复'); }
      names.add(name);
    }
    return rows;
  }

  /** 读取目录保留旧引用和扩展字段，身份转换仅发生在编辑副本。 */
  async fetchDirectories(): Promise<MpDirectoryConfig[]> {
    const owner = this.settingsSessionGeneration();
    const raw = this.isSuperuser ? await this.readDirectoryRows(owner) : await this.fetchRawSettingArray('Directories', true);
    if (owner !== this.settingsSessionGeneration()) { throw new Error('登录已切换'); }
    return raw.map((r: Record<string, Object>, i: number): MpDirectoryConfig => ({
      owner: owner,
      mediaCategoryId: strVal(r, 'media_category_id'),
      name: strVal(r, 'name', `目录 ${i + 1}`),
      priority: Math.round(numVal(r, 'priority', 0)),
      storage: strVal(r, 'storage', 'local'),
      downloadPath: strVal(r, 'download_path'),
      libraryStorage: strVal(r, 'library_storage', 'local'),
      libraryPath: strVal(r, 'library_path'),
      transferType: strVal(r, 'transfer_type'),
      monitorType: strVal(r, 'monitor_type'),
      renaming: boolVal(r, 'renaming', false),
      scraping: boolVal(r, 'scraping', false),
      notify: boolVal(r, 'notify', true),
      mediaType: strVal(r, 'media_type'),
      mediaCategory: strVal(r, 'media_category'),
      overwriteMode: strVal(r, 'overwrite_mode'),
      monitorMode: strVal(r, 'monitor_mode', 'fast'),
      downloadTypeFolder: boolVal(r, 'download_type_folder', false),
      downloadCategoryFolder: boolVal(r, 'download_category_folder', false),
      libraryTypeFolder: boolVal(r, 'library_type_folder', false),
      libraryCategoryFolder: boolVal(r, 'library_category_folder', false),
      rawJson: StorageJSON.stringify(r)
    }));
  }

  /** 只比较目录编辑器管理的字段，允许其他端独立更新扩展元数据。 */
  private sameDirectoryFields(left: Record<string, Object>, right: Record<string, Object>): boolean {
    for (const field of ['name', 'priority', 'storage', 'download_path', 'library_storage', 'library_path',
      'transfer_type', 'monitor_type', 'renaming', 'scraping', 'notify', 'media_type', 'media_category',
      'media_category_id', 'overwrite_mode', 'monitor_mode', 'download_type_folder', 'download_category_folder',
      'library_type_folder', 'library_category_folder']) {
      if ((left[field] ?? '') !== (right[field] ?? '')) { return false; }
    }
    return true;
  }

  /** 写前检查分类引用及目录快照，写后确认服务端实际采用的稳定 ID 与路径。 */
  async saveDirectory(item: MpDirectoryConfig, originalName: string | null, owner: number): Promise<boolean> {
    if (!this.canConfigureSystem(owner) || !item.name.trim() || !MoviePilotRepository.allowsMediaType(item.mediaType ?? '')) { return false; }
    if (item.storage !== item.libraryStorage && ['link', 'softlink', 'reflink'].includes(item.transferType)) { return false; }
    let selected: MpDirectoryCategory | null = null;
    if (item.mediaCategoryId || item.mediaCategory) {
      selected = resolveDirectoryCategory(await this.directoryCategories(owner), item.mediaType ?? '',
        item.mediaCategoryId ?? '', item.mediaCategory ?? '');
      if (!selected) { return false; }
    }
    const list = await this.readDirectoryRows(owner);
    const index = list.findIndex((row: Record<string, Object>) => row['name'] === originalName);
    if (originalName !== null && index < 0) { return false; }
    if (list.some((row: Record<string, Object>, i: number) => i !== index && strVal(row, 'name').trim() === item.name.trim())) { return false; }
    const obj: Record<string, Object> = {};
    if (index >= 0) {
      for (const field of Object.keys(list[index])) { obj[field] = list[index][field]; }
    }
    obj['name'] = item.name.trim();
    obj['priority'] = item.priority;
    obj['storage'] = item.storage;
    obj['download_path'] = item.downloadPath.trim();
    obj['library_storage'] = item.libraryStorage;
    obj['library_path'] = item.libraryPath.trim();
    obj['transfer_type'] = item.transferType;
    obj['monitor_type'] = item.monitorType;
    obj['renaming'] = item.renaming;
    obj['scraping'] = item.scraping;
    obj['notify'] = item.notify;
    if (item.mediaType !== undefined) { obj['media_type'] = item.mediaType; }
    obj['media_category_id'] = selected?.id ?? '';
    obj['media_category'] = selected?.path ?? '';
    if (item.overwriteMode !== undefined) { obj['overwrite_mode'] = item.overwriteMode; }
    if (item.monitorMode !== undefined) { obj['monitor_mode'] = item.monitorMode; }
    if (item.downloadTypeFolder !== undefined) { obj['download_type_folder'] = item.downloadTypeFolder; }
    if (item.downloadCategoryFolder !== undefined) { obj['download_category_folder'] = item.downloadCategoryFolder; }
    if (item.libraryTypeFolder !== undefined) { obj['library_type_folder'] = item.libraryTypeFolder; }
    if (item.libraryCategoryFolder !== undefined) { obj['library_category_folder'] = item.libraryCategoryFolder; }

    if (index >= 0) {
      if (this.sameDirectoryFields(list[index], obj)) { return true; }
      const before = asRec(parseStorageJson(item.rawJson));
      if (!before || !this.sameDirectoryFields(list[index], before)) { return false; }
      list[index] = obj;
    } else { list.push(obj); }
    if (!this.canConfigureSystem(owner) || !await this.saveRawSettingArray('Directories', list, true)) { return false; }
    const saved = (await this.readDirectoryRows(owner)).find((row: Record<string, Object>) => row['name'] === obj['name']);
    return saved !== undefined && this.sameDirectoryFields(obj, saved);
  }

  /** 删除确认绑定原始记录和管理员会话，回读确认对应名称已消失。 */
  async deleteDirectory(name: string, snapshot: string, owner: number): Promise<boolean> {
    const list = await this.readDirectoryRows(owner);
    const index = list.findIndex((row: Record<string, Object>) => row['name'] === name);
    if (index < 0 || StorageJSON.stringify(list[index]) !== snapshot || !this.canConfigureSystem(owner)) { return false; }
    list.splice(index, 1);
    if (!await this.saveRawSettingArray('Directories', list, true)) { return false; }
    return !(await this.readDirectoryRows(owner)).some((row: Record<string, Object>) => row['name'] === name);
  }

  /** 读取普通用户可用的公开脱敏选项，保留实例顺序且不读取存储凭据设置。 */
  async fetchStorages(): Promise<MpStorageConfig[]> {
    const response = await this.get(['storage', 'options']);
    if (response.status !== 200) { return []; }
    const raw = unwrapArray(parseJsonSafe(response.body));
    const out: MpStorageConfig[] = [];
    for (let i = 0; i < raw.length; i++) {
      const item = asRec(raw[i]);
      const t = strVal(item, 'type');
      const n = strVal(item, 'name') || t;
      if (t.length > 0) { out.push({ name: n, type: t, id: strVal(item, 'id') || undefined }); }
    }
    return out;
  }

  /** 词表类系统设置读写（兼容字符串数组与多行文本）。 */
  async fetchSystemSettingText(key: string): Promise<string> {
    const resp = await this.get(['system', 'setting', key]);
    if (resp.status !== 200) { return ''; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    const val = root ? root['value'] : undefined;
    if (Array.isArray(val)) {
      return (val as Object[]).map((v: Object) => String(v ?? '')).filter((s: string) => s.length > 0).join('\n');
    }
    if (typeof val === 'string') { return val; }
    return '';
  }

  async saveSystemSettingText(key: string, multiLineText: string, asArray: boolean = true): Promise<boolean> {
    const lines = multiLineText.split('\n').map((s: string) => s.trim()).filter((s: string) => s.length > 0);
    const payload = asArray ? JSON.stringify(lines) : JSON.stringify(multiLineText);
    const resp = await this.postJson(['system', 'setting', key], payload);
    return resp.status >= 200 && resp.status < 300;
  }

  /** 手动触发定时任务。 */
  async runScheduler(jobId: string): Promise<boolean> {
    return (await this.runSchedulerResult(jobId)).ok;
  }

  /** 触发指定调度任务，并校验 HTTP 状态与响应体 `success` 字段。 */
  async runSchedulerResult(jobId: string): Promise<MpOperationOutcome> {
    const q: Record<string, string> = {};
    if (!this.allowsScheduledJob(jobId)) { return { ok: false, message: '当前任务不可用' }; }
    q['jobid'] = jobId;
    const resp = await this.get(['system', 'runscheduler'], q);
    if (resp.status < 200 || resp.status >= 300) {
      return { ok: false, message: `无法启动上游插件仓库刷新（HTTP ${resp.status}）` };
    }
    const obj = asRec(parseJsonSafe(resp.body));
    if (obj && obj['success'] === false) {
      const msg = strVal(obj, 'message').trim();
      return { ok: false, message: msg.length > 0 ? msg : '无法启动上游插件仓库刷新' };
    }
    return { ok: true, message: '' };
  }

  /** 在线识别种子/文件名（对标 Web `NameTestView.vue` / iOS：支持指定数据源与临时自定义识别词及完整元信息链路）。 */
  async recognizeTitle(
    title: string,
    subtitle: string = '',
    mediaSource: string = '',
    customWords: string = ''
  ): Promise<MpRecognizeResult | null> {
    const q: Record<string, string> = {};
    q['title'] = title.trim();
    if (subtitle.trim().length > 0) { q['subtitle'] = subtitle.trim(); }
    if (mediaSource.trim().length > 0) { q['media_source'] = mediaSource.trim(); }
    if (customWords.trim().length > 0) { q['custom_words'] = customWords.trim(); }
    const resp = await this.get(['media', 'recognize'], q);
    if (resp.status !== 200) { return null; }
    const root = unwrapObject(parseJsonSafe(resp.body));
    if (!root) { return null; }
    const meta = asRec(root['meta_info']);
    const media = asRec(root['media_info']);
    const mediaTitle = strVal(media, 'title').trim();
    const mediaTitleYear = strVal(media, 'title_year').trim();
    const matched = media !== null && (mediaTitle.length > 0 || mediaTitleYear.length > 0);
    const headline = mediaTitleYear || mediaTitle || strVal(meta, 'name').trim()
      || strVal(meta, 'cn_name').trim() || strVal(meta, 'en_name').trim() || '未识别到匹配媒体';
    const metaFields: MpRecognizeMetaField[] = [];
    const addField = (label: string, val: string): void => {
      const clean = val.trim();
      if (clean.length > 0 && clean.toLowerCase() !== 'none' && clean.toLowerCase() !== 'null') {
        metaFields.push({ label: label, value: clean });
      }
    };
    addField('提取名称', strVal(meta, 'name'));
    addField('中文名', strVal(meta, 'cn_name'));
    addField('英文名', strVal(meta, 'en_name'));
    addField('年份', strVal(meta, 'year'));
    addField('季 / 集', strVal(meta, 'season_episode'));
    addField('分辨率', strVal(meta, 'resource_pix'));
    addField('质量版本', strVal(meta, 'edition') || strVal(meta, 'resource_type'));
    addField('视频编码', strVal(meta, 'video_encode'));
    addField('音频编码', strVal(meta, 'audio_encode'));
    addField('制作组', strVal(meta, 'resource_team'));

    const rawWords = meta ? asArr(meta['apply_words']) : [];
    const applyWords: string[] = [];
    for (let i = 0; i < rawWords.length; i++) {
      const w = String(rawWords[i] ?? '').trim();
      if (w.length > 0) { applyWords.push(w); }
    }
    const rawMediaId = strVal(media, 'media_id').trim() || strVal(media, 'tmdb_id').trim();
    return {
      matched: matched,
      headline: headline,
      title: mediaTitle || strVal(meta, 'cn_name') || strVal(meta, 'name'),
      enTitle: strVal(media, 'en_title') || strVal(meta, 'en_name'),
      year: strVal(media, 'year') || strVal(meta, 'year'),
      type: strVal(media, 'type') || strVal(meta, 'type', '未知'),
      mediaSource: strVal(media, 'media_source').trim(),
      mediaId: rawMediaId,
      category: strVal(media, 'category').trim(),
      voteAverage: numVal(media, 'vote_average', 0),
      season: strVal(meta, 'season'),
      episode: strVal(meta, 'episode'),
      resolution: strVal(meta, 'resource_pix'),
      videoEncode: strVal(meta, 'video_encode'),
      releaseGroup: strVal(meta, 'resource_team'),
      tmdbId: strVal(media, 'tmdb_id'),
      posterUrl: this.resolveImageUrl(strVal(media, 'poster_path')),
      overview: strVal(media, 'overview'),
      metaFields: metaFields,
      applyWords: applyWords
    };
  }

  /** 执行优先级过滤规则测试（`GET /api/v1/system/ruletest`），对标 Web `RuleTestView.vue` / iOS。 */
  async testFilterRule(title: string, ruleGroupName: string, subtitle: string = ''): Promise<MpRuleTestResult | null> {
    const q: Record<string, string> = {};
    q['title'] = title.trim();
    q['rulegroup_name'] = ruleGroupName.trim();
    if (subtitle.trim().length > 0) { q['subtitle'] = subtitle.trim(); }
    const resp = await this.get(['system', 'ruletest'], q);
    if (resp.status < 200 || resp.status >= 300) { return null; }
    const raw = asRec(parseJsonSafe(resp.body));
    if (!raw) { return null; }
    const data = asRec(raw['data']);
    const isMatched = boolVal(raw, 'success', false) && boolVal(data, 'matched', false);
    const meta = asRec(data ? data['meta_info'] : undefined);
    const media = asRec(data ? data['media_info'] : undefined);
    const ruleGroup = asRec(data ? data['rulegroup'] : undefined);
    const tags: string[] = [];
    const rgName = strVal(data, 'rulegroup_name').trim();
    if (rgName.length > 0) { tags.push(`规则组：${rgName}`); }
    const metaType = strVal(meta, 'type').trim();
    if (metaType.length > 0) { tags.push(metaType); }
    const se = strVal(meta, 'season_episode').trim();
    if (se.length > 0) { tags.push(se); }
    const pix = strVal(meta, 'resource_pix').trim();
    if (pix.length > 0) { tags.push(pix); }
    const edition = strVal(meta, 'edition').trim();
    if (edition.length > 0) { tags.push(edition); }
    const team = strVal(meta, 'resource_team').trim();
    if (team.length > 0) { tags.push(team); }
    const rawPriority = data ? data['priority'] : undefined;
    const priorityNum = (rawPriority !== null && rawPriority !== undefined && Number.isFinite(Number(rawPriority)))
      ? Math.round(Number(rawPriority))
      : null;
    const msg = strVal(raw, 'message').trim();
    const matchedSubtitle = strVal(media, 'title_year').trim()
      || strVal(media, 'title').trim()
      || strVal(meta, 'name').trim()
      || title.trim();
    return {
      matched: isMatched,
      priority: priorityNum,
      subtitle: isMatched ? matchedSubtitle : (msg.length > 0 ? msg : '当前标题未通过所选优先级规则组'),
      tags: tags,
      ruleDetail: strVal(ruleGroup, 'rule_string').trim()
    };
  }

  /** 拉取服务端预置网络测试目标清单（`GET /api/v1/system/nettest/targets`），对齐 Web/iOS。 */
  async fetchNetworkTestTargets(): Promise<MpNetworkTestTarget[]> {
    const resp = await this.get(['system', 'nettest', 'targets']);
    if (resp.status !== 200) { return []; }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpNetworkTestTarget[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const id = strVal(r, 'id').trim();
      if (id.length === 0) { continue; }
      const name = strVal(r, 'name').trim() || id;
      out.push({
        id: id,
        name: name,
        address: strVal(r, 'address').trim(),
        icon: strVal(r, 'icon').trim()
      });
    }
    return out;
  }

  /** 按 `target_id` 执行单个服务端网络连通测速（`GET /api/v1/system/nettest?target_id=...`），对齐 iOS `runNetTest`。 */
  async runNetworkTestTarget(targetId: string): Promise<MpNetworkTestOutcome> {
    const q: Record<string, string> = {};
    q['target_id'] = targetId;
    const start = Date.now();
    try {
      const resp = await this.get(['system', 'nettest'], q);
      if (resp.status < 200 || resp.status >= 300) {
        return { targetId: targetId, ok: false, latencyMs: 0, summary: '连接失败或超时' };
      }
      const root = asRec(parseJsonSafe(resp.body));
      const ok = boolVal(root, 'success', true);
      const dataRec = asRec(root ? root['data'] : undefined) ?? root;
      const ms = Math.max(0, Math.round(numVal(dataRec, 'time', Date.now() - start)));
      const msg = strVal(root, 'message').trim();
      return {
        targetId: targetId,
        ok: ok,
        latencyMs: ok ? ms : 0,
        summary: ok ? `连通正常 · ${ms} ms` : (msg.length > 0 ? msg : '连接失败或超时')
      };
    } catch {
      return { targetId: targetId, ok: false, latencyMs: 0, summary: '连接失败或超时' };
    }
  }

  /** 网络连通性检测（复用服务端 `/system/nettest/targets` 与 `target_id` 协议）。 */
  async testNetworkConnectivity(): Promise<MpNetworkCheckItem[]> {
    const targets = await this.fetchNetworkTestTargets();
    const results: MpNetworkCheckItem[] = [];
    for (let i = 0; i < targets.length; i++) {
      const t = targets[i];
      const outcome = await this.runNetworkTestTarget(t.id);
      results.push({ name: t.name, ok: outcome.ok, latencyMs: outcome.latencyMs, detail: outcome.summary });
    }
    return results;
  }

  /** 手动识别整理：自动匹配目标路径。 */
  async matchManualTransferTargetPath(payloadJson: string): Promise<MpManualTransferTargetHint | null> {
    const resp = await this.postJson(['transfer', 'manual', 'target-path'], payloadJson);
    if (resp.status !== 200) { return null; }
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }
    return {
      targetStorage: strVal(r, 'target_storage'),
      targetPath: strVal(r, 'target_path'),
      transferType: strVal(r, 'transfer_type')
    };
  }

  /** 手动识别整理：匹配历史整理记录。 */
  async matchManualTransferHistory(payloadJson: string): Promise<MpManualTransferHistoryHint | null> {
    const resp = await this.postJson(['transfer', 'manual', 'history'], payloadJson);
    if (resp.status !== 200) { return null; }
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }
    return {
      historyCount: Math.round(numVal(r, 'history_count', numVal(r, 'count', 0))),
      reorganize: boolVal(r, 'reorganize', false)
    };
  }

  /** 手动识别整理：执行预览或提交整理。 */
  async executeManualTransfer(payloadJson: string, background: boolean = true): Promise<MpManualTransferResult> {
    const q: Record<string, string> = {};
    q['background'] = background ? 'true' : 'false';
    const resp = await this.postJsonQuery(['transfer', 'manual'], q, payloadJson);
    const root = asRec(parseJsonSafe(resp.body));
    const ok = resp.status >= 200 && resp.status < 300 && root !== null && boolVal(root, 'success', true);
    const previewItems: MpManualTransferPreviewItem[] = [];
    const dataNode = root ? root['data'] : undefined;
    const dataRec = asRec(dataNode);
    const msg = strVal(root, 'message') || strVal(dataRec, 'message');
    const rawList = Array.isArray(dataNode)
      ? (dataNode as Object[])
      : (dataRec ? (asArr(dataRec['items']).length > 0 ? asArr(dataRec['items']) : asArr(dataRec['preview'])) : []);
    for (let i = 0; i < rawList.length; i++) {
      const it = asRec(rawList[i]);
      if (!it) { continue; }
      previewItems.push({
        src: strVal(it, 'src') || strVal(it, 'source'),
        dest: strVal(it, 'dest') || strVal(it, 'target'),
        title: strVal(it, 'title') || strVal(it, 'name'),
        status: strVal(it, 'status') || (boolVal(it, 'success', true) ? '' : 'failed'),
        message: strVal(it, 'message') || strVal(it, 'errmsg')
      });
    }
    return { success: ok, message: msg, previewItems: previewItems };
  }

  /** 严格读取正式命令目录，HTTP、业务或格式失败不能伪装成成功空列表。 */
  async fetchAgentCommands(): Promise<MpAgentCommand[]> {
    const resp = await this.get(['message', 'agent', 'commands']);
    const rows = this.agentDirectoryRows(resp, '命令目录');
    const out: MpAgentCommand[] = [];
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      const command = this.agentDirectoryText(row, 'command', true) as string;
      const description = this.agentDirectoryText(row, 'description') ?? '';
      this.agentDirectoryText(row, 'category');
      this.agentDirectoryText(row, 'type');
      const pluginID = row['pid'];
      if (pluginID !== undefined && pluginID !== null && typeof pluginID !== 'string' &&
        (typeof pluginID !== 'number' || !Number.isInteger(pluginID))) {
        throw new Error('Agent 命令目录的 pid 格式错误');
      }
      out.push({ command: command.startsWith('/') ? command : `/${command}`, description: description });
    }
    return out;
  }

  /** 严格读取指定页历史目录，保留合法可空元信息，并拒绝旧认证响应。 */
  async fetchAgentSessions(page: number = 1, count: number = 30): Promise<MpAgentSessionSummary[]> {
    const generation = this.nativePasskeySessionGeneration;
    const query: Record<string, string> = {};
    query['page'] = String(page);
    query['count'] = String(count);
    const resp = await this.get(['message', 'agent', 'sessions'], query);
    if (generation !== this.nativePasskeySessionGeneration) { throw new Error('session_changed'); }
    const rows = this.agentDirectoryRows(resp, '会话目录');
    const out: MpAgentSessionSummary[] = [];
    const optionalTextFields: string[] = ['client_session_id', 'channel', 'source', 'user_id',
      'username', 'original_chat_id', 'created_at'];
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      const sessionID = this.agentDirectoryText(row, 'session_id', true) as string;
      const title = this.agentDirectoryText(row, 'title', false, true);
      const updatedAt = this.agentDirectoryText(row, 'updated_at', false, true);
      this.agentDirectoryInteger(row, 'id', true);
      const messageCount = this.agentDirectoryInteger(row, 'message_count') ?? 0;
      for (let field = 0; field < optionalTextFields.length; field++) {
        this.agentDirectoryText(row, optionalTextFields[field], false, true);
      }
      out.push({ sessionId: sessionID, title: title || '新对话', messageCount: messageCount, updatedAt: updatedAt ?? '' });
    }
    return out;
  }

  /** 目录只接受正式成功信封中的数组；坏条目原子拒绝，不影响其他业务的兼容解包器。 */
  private agentDirectoryRows(response: NativeHttpResponse, label: string): Record<string, Object>[] {
    const envelope = this.agentResponseEnvelope(response);
    if (envelope['success'] !== true) {
      throw new Error((envelope['message'] as string) || `${label}读取失败`);
    }
    const data = envelope['data'];
    if (!Array.isArray(data)) { throw new Error(`Agent ${label}需要数组`); }
    return (data as Object[]).map((item: Object): Record<string, Object> => AgentConversationCodec.object(item));
  }

  /** 已知文本字段不做类型转换；合法缺省和可空元信息仍允许，未来元信息不影响展示投影。 */
  private agentDirectoryText(row: Record<string, Object>, key: string, required: boolean = false,
    nullable: boolean = false): string | undefined {
    const value = row[key];
    if (value === undefined && !required) { return undefined; }
    if (value === null && nullable) { return undefined; }
    if (typeof value !== 'string' || (required && value.trim().length === 0)) {
      throw new Error(`Agent 目录的 ${key} 格式错误`);
    }
    return value as string;
  }

  /** 整数字段不接受数字字符串、小数或非法null，避免静默归零及四舍五入。 */
  private agentDirectoryInteger(row: Record<string, Object>, key: string, nullable: boolean = false): number | undefined {
    const value = row[key];
    if (value === undefined || (value === null && nullable)) { return undefined; }
    if (typeof value !== 'number' || !Number.isInteger(value)) {
      throw new Error(`Agent 目录的 ${key} 格式错误`);
    }
    return value as number;
  }

  /** 缺少能力接口的服务继续使用旧协议，其余失败不允许降级发送。 */
  async supportsAgentHistory(): Promise<boolean> {
    const response = await this.get(['message', 'agent', 'history-capabilities']);
    if (response.status === 404) return false;
    AgentHistoryProtocol.checkVersionTokens(response.body);
    const envelope = this.agentResponseEnvelope(response);
    if (envelope['success'] !== true) throw new Error('无法读取会话能力');
    return AgentHistoryProtocol.supports(envelope['data']);
  }

  /** JSON 请求需要服务端明确确认版本，头名称不区分大小写。 */
  private verifyAgentHistory(response: NativeHttpResponse): void {
    const headers: Record<string, string> = response.headers ?? {};
    const keys = Object.keys(headers).filter((key: string): boolean => key.toLowerCase() === 'x-moviepilot-agent-history');
    if (keys.length !== 1 || headers[keys[0]] !== '2') throw new Error('服务未确认会话版本');
    AgentHistoryProtocol.checkVersionTokens(response.body);
  }

  /** 仅新会话或显式接续准备新实例，已有会话只查询同名重复参数。 */
  async readAgentHistory(id: string, ids: string[], prepare: boolean = false,
    source?: Record<string, string>): Promise<AgentConversationHistory> {
    AgentHistoryProtocol.checkQuery(ids);
    if (!id.trim() || (prepare && ids.length > 0)) throw new Error('会话查询无效');
    const headers: Record<string, string> = { 'X-MoviePilot-Agent-History': '2' };
    const payload: Record<string, Object> = { 'session_id': id };
    if (source) payload['continue_from'] = source;
    const response = prepare ? await this.postJson(['message', 'agent', 'sessions', 'prepare'], JSON.stringify(payload), false, headers) :
      await this.getMultiQuery(['message', 'agent', 'sessions', id], ids.map((key: string): string[] => ['client_turn_id', key]), false, headers);
    AgentHistoryRejected.check(response.status);
    this.verifyAgentHistory(response);
    const envelope = this.agentResponseEnvelope(response);
    if (envelope['success'] !== true) throw new Error('无法读取会话记录');
    const history = AgentConversationCodec.history(envelope['data'], ids);
    const fields: Record<string, string> = response.headers ?? {};
    const keys = Object.keys(fields).filter((key: string): boolean => key.toLowerCase() === 'x-moviepilot-agent-continue');
    history.allowsChannelContinuation = !prepare && keys.length === 1 && fields[keys[0]] === '1';
    return history;
  }

  /** 严格读取正式详情信封及完整规范历史，失败不能伪装成合法空消息。 */
  async fetchAgentSessionDetail(sessionId: string): Promise<AgentConversationHistory> {
    const resp = await this.get(['message', 'agent', 'sessions', sessionId]);
    AgentHistoryRejected.check(resp.status);
    const envelope = this.agentResponseEnvelope(resp);
    if (envelope['success'] !== true) {
      throw new Error((envelope['message'] as string) || '读取会话记录失败');
    }
    return AgentConversationCodec.history(envelope['data']);
  }

  /** 显式删除指定服务端会话，同时校验 HTTP 与正式业务信封结果。 */
  async deleteAgentSession(sessionId: string): Promise<boolean> {
    const resp = await this.deleteReq(['message', 'agent', 'sessions', sessionId]);
    const envelope = this.agentResponseEnvelope(resp);
    return envelope['success'] as boolean;
  }

  /** 返回服务端是否实际停止活动任务；合法 stopped=false 表示当前没有活动任务。 */
  async stopAgentSession(sessionId: string): Promise<boolean> {
    const resp = await this.postJson(['message', 'agent', 'sessions', sessionId, 'stop'], '{}');
    const envelope = this.agentResponseEnvelope(resp);
    if (envelope['success'] !== true) {
      throw new Error((envelope['message'] as string) || '停止会话任务失败');
    }
    const data = AgentConversationCodec.object(envelope['data']);
    if (Object.keys(data).some((key: string): boolean => key !== 'stopped') || typeof data['stopped'] !== 'boolean') {
      throw new Error('停止会话任务回执格式错误');
    }
    return data['stopped'] as boolean;
  }

  /** 仅供显式保存展示快照使用，规范控制器不会在开始或结束流时自动整段回写。 */
  async saveAgentSessionDisplay(sessionId: string, payloadJson: string): Promise<boolean> {
    const resp = await this.putJson(['message', 'agent', 'sessions', sessionId, 'display'], payloadJson);
    return resp.status >= 200 && resp.status < 300;
  }

  /** 上传完整 AI 附件；调用方须先完成文件元数据检查，服务端回执大小必须与本地一致。 */
  async uploadAgentAttachment(bytes: Uint8Array, fileName: string, mimeType: string, sessionId: string = ''): Promise<MpAgentAttachment | null> {
    if (bytes.length <= 0 || bytes.length > AGENT_ATTACHMENT_MAX_BYTES) { return null; }
    const url = RustCoreBridge.buildV3EndpointUrl(this.baseUrl, ['message', 'agent', 'upload']);
    const formFields: Record<string, string> = {};
    if (sessionId.trim().length > 0) { formFields['session_id'] = sessionId; }
    const resp = await this.transport.uploadMultipart(url, this.token, 'file', fileName, mimeType, bytes, formFields);
    if (resp.status < 200 || resp.status >= 300) { return null; }
    const r = unwrapObject(parseJsonSafe(resp.body));
    if (!r) { return null; }
    const serverSize = Math.round(numVal(r, 'size', 0));
    if (serverSize !== bytes.length) { return null; }
    const kind = mimeType.startsWith('image/') ? 'image' : (mimeType.startsWith('audio/') ? 'audio' : 'file');
    const rawUrl = strVal(r, 'url') || strVal(r, 'path') || strVal(r, 'ref');
    const rawDownloadUrl = strVal(r, 'download_url') || rawUrl;
    return {
      id: strVal(r, 'id') || strVal(r, 'file_id', `up_${Date.now()}`),
      ref: strVal(r, 'ref') || rawUrl,
      name: strVal(r, 'name') || strVal(r, 'filename', fileName),
      kind: kind,
      mimeType: mimeType,
      url: this.resolveAgentAttachmentUrl(rawUrl),
      downloadUrl: this.resolveAgentAttachmentUrl(rawDownloadUrl),
      sizeBytes: serverSize,
      sha256: strVal(r, 'sha256')
    };
  }

  /** 使用当前会话凭据完整取回 AI 附件；超过合同上限或短读均返回空值。 */
  async fetchAgentAttachmentBytes(attachment: MpAgentAttachment, declaredSize: number | null = attachment.sizeBytes):
    Promise<ArrayBuffer | null> {
    const scope = this.agentConversationScopeID();
    const raw = (attachment.downloadUrl || attachment.url || attachment.ref).trim();
    const route = '/api/v1/message/agent/file/';
    const candidate = raw.startsWith('api/v1/') ? this.baseUrl + '/' + raw : this.resolveAgentAttachmentUrl(raw);
    const filePrefix = this.baseUrl + route;
    const fileID = candidate.startsWith(filePrefix) ? candidate.slice(filePrefix.length) : '';
    if (!/^[a-zA-Z0-9_-]+$/.test(fileID) || !this.transport.isSameOriginUrl(candidate) ||
      (declaredSize !== null && (declaredSize <= 0 || declaredSize > AGENT_ATTACHMENT_MAX_BYTES))) { return null; }
    // 资源接口只消费 Cookie。刷新过期的资源 Cookie 时由普通 API 负责处理主会话状态。
    let data = await this.transport.fetchBytesBounded(candidate, '', AGENT_ATTACHMENT_MAX_BYTES, 60000);
    if (!data && scope === this.agentConversationScopeID()) {
      const refreshed = await this.get(['media', 'source']);
      if (scope !== this.agentConversationScopeID() || refreshed.status !== 200) { return null; }
      data = await this.transport.fetchBytesBounded(candidate, '', AGENT_ATTACHMENT_MAX_BYTES, 60000);
    }
    if (!data || data.byteLength === 0 || data.byteLength > AGENT_ATTACHMENT_MAX_BYTES ||
      (declaredSize !== null && data.byteLength !== declaredSize)) { return null; }
    const expected = attachment.sha256.trim().toLowerCase();
    if (expected.length > 0) {
      try {
        const digest = cryptoFramework.createMd('SHA256');
        await digest.update({ data: new Uint8Array(data) });
        const result = await digest.digest();
        const actual = Array.from(result.data).map((b: number) => b.toString(16).padStart(2, '0')).join('');
        if (actual !== expected) { return null; }
      } catch { return null; }
    }
    return scope === this.agentConversationScopeID() ? data : null;
  }

  /** 返回完整且严格预检的选择信封，业务失败由规范回调事务展示且不触发续流。 */
  async triggerAgentCallback(payloadJson: string, versioned: boolean = false): Promise<Object> {
    const headers: Record<string, string> = {};
    if (versioned) headers['X-MoviePilot-Agent-History'] = '2';
    const resp = await this.postJson(['message', 'agent', 'callback'], payloadJson, false, headers);
    if (versioned) this.verifyAgentHistory(resp);
    const envelope = this.agentResponseEnvelope(resp);
    if (!versioned) AgentConversationCallbacks.decodeEnvelope(envelope);
    return envelope;
  }

  /** 正式 Agent HTTP 接口只接受明确的业务信封，不把坏 JSON、数组或裸详情宽松解包。 */
  private agentResponseEnvelope(response: NativeHttpResponse): Record<string, Object> {
    if (response.status < 200 || response.status >= 300) {
      throw new Error(`Agent 请求失败（HTTP ${response.status}）`);
    }
    let raw: Object;
    try { raw = JSON.parse(response.body) as Object; } catch { throw new Error('Agent 回执不是有效 JSON'); }
    const envelope = AgentConversationCodec.object(raw);
    const keys = Object.keys(envelope);
    if (keys.some((key: string): boolean => !['success', 'message', 'data'].includes(key)) ||
      typeof envelope['success'] !== 'boolean' || typeof envelope['message'] !== 'string' || !keys.includes('data')) {
      throw new Error('Agent 回执业务信封格式错误');
    }
    if (envelope['success'] === false && envelope['data'] !== null) {
      throw new Error('Agent 失败回执不能包含成功数据');
    }
    return envelope;
  }

  /** 兼容现有页面调用，完整请求句柄由 startAgentChatPayload 提供。 */
  async streamAgentChatPayload(payloadJson: string, onEvent: (ev: SseEventChunk) => void): Promise<number> {
    return this.startAgentChatPayload(payloadJson, onEvent).completion;
  }

  /** 发起可显式取消的 Agent POST 流，业务归约由调用方消费保真事件完成。 */
  startAgentChatPayload(payloadJson: string, onEvent: (ev: SseEventChunk) => void, versioned: boolean = false): NativeSsePostRequest {
    const headers: Record<string, string> = { 'X-MoviePilot-Agent-Interaction': '1' };
    if (versioned) headers['X-MoviePilot-Agent-History'] = '2';
    const url = RustCoreBridge.buildV3EndpointUrl(this.baseUrl, ['message', 'agent', 'stream']);
    return this.transport.startSsePost(
      url,
      this.token,
      payloadJson,
      headers,
      onEvent
    );
  }

  /** 拉取全部已启用插件声明的 Agent 助手形象（`GET /api/v1/plugin/agent_pets`）。 */
  async fetchAgentPets(): Promise<MpAgentPetDeclaration[]> {
    const resp = await this.get(['plugin', 'agent_pets']);
    if (resp.status < 200 || resp.status >= 300) {
      return [];
    }
    const items = unwrapArray(parseJsonSafe(resp.body));
    const out: MpAgentPetDeclaration[] = [];
    for (let i = 0; i < items.length; i++) {
      const rec = items[i] as Record<string, Object>;
      if (!rec) { continue; }
      const pid = strVal(rec, 'plugin_id');
      const key = strVal(rec, 'key');
      const mode = strVal(rec, 'mode');
      const apiVer = numVal(rec, 'api_version', 1);
      if (!pid || !key || (mode !== 'stage' && mode !== 'renderer') || apiVer !== 1) {
        continue;
      }
      const rawComp = strVal(rec, 'component', 'AgentPet').trim();
      const comp = rawComp.startsWith('./') ? rawComp.substring(2) : (rawComp.length > 0 ? rawComp : 'AgentPet');
      const rawPreview = strVal(rec, 'preview_url');
      const rawAvatar = strVal(rec, 'avatar_url');
      const rawRandom = rec['random_actions'];
      const randomActions: string[] = [];
      if (Array.isArray(rawRandom)) {
        for (let j = 0; j < rawRandom.length; j++) {
          const s = String(rawRandom[j] ?? '').trim();
          if (s.length > 0) { randomActions.push(s); }
        }
      }
      out.push({
        id: `${pid}:${key}`,
        pluginId: pid,
        sourcePluginId: strVal(rec, 'source_plugin_id') || pid,
        pluginName: strVal(rec, 'plugin_name') || pid,
        key: key,
        name: strVal(rec, 'name') || key,
        description: strVal(rec, 'description'),
        mode: mode,
        component: comp,
        apiVersion: apiVer,
        previewUrl: rawPreview.length > 0 ? this.resolveImageUrl(rawPreview) : '',
        avatarUrl: rawAvatar.length > 0 ? this.resolveImageUrl(rawAvatar) : '',
        remoteUrl: strVal(rec, 'remote_url'),
        pluginVersion: strVal(rec, 'plugin_version'),
        bubbles: strVal(rec, 'bubbles', 'host'),
        randomActions: randomActions
      });
    }
    return out;
  }

  /** 读取当前用户在 `user/config/AgentPet` 中保存的助手形象选择。 */
  async fetchAgentPetSelection(): Promise<MpAgentPetSelection> {
    const resp = await this.get(['user', 'config', 'AgentPet']);
    if (resp.status < 200 || resp.status >= 300) {
      return { kind: 'default', pluginId: '', key: '' };
    }
    const root = unwrapObject(parseJsonSafe(resp.body));
    const val = root ? root['value'] : undefined;
    if (typeof val === 'string' && val === 'builtin') {
      return { kind: 'builtin', pluginId: '', key: '' };
    }
    if (val && typeof val === 'object') {
      const rec = val as Record<string, Object>;
      const pid = strVal(rec, 'plugin_id');
      const key = strVal(rec, 'key');
      if (pid.length > 0 && key.length > 0) {
        return { kind: 'plugin', pluginId: pid, key: key };
      }
    }
    return { kind: 'default', pluginId: '', key: '' };
  }

  /** 保存用户助手形象选择至 `user/config/AgentPet`（与 Web/iOS/Android 互通）。 */
  async saveAgentPetSelection(sel: MpAgentPetSelection): Promise<boolean> {
    let body = 'null';
    if (sel.kind === 'builtin') {
      body = '"builtin"';
    } else if (sel.kind === 'plugin' && sel.pluginId.length > 0 && sel.key.length > 0) {
      body = JSON.stringify({ 'plugin_id': sel.pluginId, 'key': sel.key });
    }
    const resp = await this.postJson(['user', 'config', 'AgentPet'], body);
    return resp.status >= 200 && resp.status < 300;
  }

  /** 读取智能助手、资源搜索和音乐策略，仅向仍活跃的原会话同步状态；传入 `maxAgeMs > 0` 时启用短 TTL 与并发合并。 */
  async fetchGlobalAgentPolicy(maxAgeMs: number = 0): Promise<MpAgentGlobalPolicy | null> {
    const requestGeneration = this.nativePasskeySessionGeneration;
    const requestOrigin = this.baseUrl;
    const requestToken = this.token;
    if (maxAgeMs > 0) {
      if (
        this.appliedGlobalPolicy !== null &&
        this.appliedGlobalPolicyGen === requestGeneration &&
        (Date.now() - this.appliedGlobalPolicyAt) < maxAgeMs
      ) {
        return this.appliedGlobalPolicy;
      }
      if (this.globalPolicyInflight !== null && this.globalPolicyInflightGen === requestGeneration) {
        return await this.globalPolicyInflight;
      }
    }
    const request = ++this.globalPolicyRequest;
    const task = (async (): Promise<MpAgentGlobalPolicy | null> => {
      const resp = await this.get(['system', 'global', 'user']);
      if (
        requestGeneration !== this.nativePasskeySessionGeneration ||
        requestOrigin !== this.baseUrl ||
        requestToken !== this.token
      ) {
        return null;
      }
      if (resp.status < 200 || resp.status >= 300) {
        return null;
      }
      // 首屏、发现页和助手管理器可能同时刷新；较早的请求应复用同一会话最新有效策略。
      if (request < this.appliedGlobalPolicyRequest) { return this.appliedGlobalPolicy; }
      const envelope = asRec(parseJsonSafe(resp.body));
      if (!envelope || (envelope['success'] !== undefined && envelope['success'] !== true)) { return null; }
      const root = envelope['success'] === true ? asRec(envelope['data']) : envelope;
      if (!root) { return null; }
      this.appliedGlobalPolicyRequest = request;
      const lite = strVal(root, 'APP_EDITION') === 'lite';
      const appAgentEnabled = this.permissionState.status === 'resolved' && this.permissionState.permissions?.agent === true && !lite && parseDefaultEnabledFeature(root, 'APP_AGENT_ENABLE');
      MoviePilotRepository.setAppAgentEnabled(appAgentEnabled);
      const resourceSearchEnable = parseResourceSearchEnable(root);
      MoviePilotRepository.setAppStorageResourceSearchEnable(resourceSearchEnable);
      MoviePilotRepository.setLiteEdition(lite);
      MoviePilotRepository.setMusicEnabled(parseMusicEnable(root));
      this.appliedGlobalPolicy = {
        enabled: appAgentEnabled && boolVal(root, 'AI_AGENT_ENABLE', false),
        appAgentEnabled: appAgentEnabled,
        hideEntry: boolVal(root, 'AI_AGENT_HIDE_ENTRY', false),
        defaultPetId: strVal(root, 'AI_AGENT_PET').trim(),
        resourceSearchEnable: resourceSearchEnable
      };
      this.appliedGlobalPolicyAt = Date.now();
      this.appliedGlobalPolicyGen = requestGeneration;
      return this.appliedGlobalPolicy;
    })();
    if (maxAgeMs > 0) {
      this.globalPolicyInflight = task;
      this.globalPolicyInflightGen = requestGeneration;
    }
    try {
      return await task;
    } finally {
      if (this.globalPolicyInflight === task) {
        this.globalPolicyInflight = null;
        this.globalPolicyInflightGen = -1;
      }
    }
  }

  /** 读取全局默认助手形象配置 `AI_AGENT_PET`。 */
  async fetchGlobalAgentPetDefault(): Promise<string> {
    const policy = await this.fetchGlobalAgentPolicy();
    return policy ? policy.defaultPetId : '';
  }

  /** 可写设置必须保留读取失败；先核验外层业务状态，再解包，不能把未知响应当作空配置。 */
  private requireSettingsObject(resp: NativeHttpResponse, message: string, preserveIntegers: boolean = false): Record<string, Object> {
    if (resp.status < 200 || resp.status >= 300) { throw new Error(`${message}（HTTP ${resp.status}）`); }
    const parsed = preserveIntegers ? parseStorageJson(resp.body) : parseJsonSafe(resp.body);
    const envelope = asRec(parsed);
    if (!envelope || envelope['success'] !== true) { throw new Error(message); }
    const root = unwrapObject(parsed);
    if (!root) { throw new Error(message); }
    return root;
  }

  /** 设置写入同时核对 HTTP、JSON 和业务结果，拒绝把非 JSON 错误页报告为成功。 */
  private settingsWriteSucceeded(resp: NativeHttpResponse): boolean {
    const root = asRec(parseJsonSafe(resp.body));
    return resp.status >= 200 && resp.status < 300 && root !== null && root['success'] === true;
  }

  /** 仅显式未设置的 null 使用默认值；网络、业务或类型错误保持失败，禁止默认草稿覆盖。 */
  private async fetchSystemSettingValue(key: string): Promise<Object | null> {
    const resp = await this.get(['system', 'setting', key]);
    const root = this.requireSettingsObject(resp, `读取 ${key} 配置失败`);
    if (root['value'] === undefined) { throw new Error(`${key} 配置缺少值`); }
    return root['value'];
  }

  /** 严格读取字符串设置，只有已成功读取的未设置值才使用兼容默认值。 */
  async fetchSystemSettingString(key: string, fallback: string = ''): Promise<string> {
    const value = await this.fetchSystemSettingValue(key);
    if (value === null) { return fallback; }
    if (typeof value !== 'string') { throw new Error(`${key} 配置不是字符串`); }
    return value.trim();
  }

  /** 读取布尔型系统设置（如 `MEDIASERVER_SYNC`）。 */
  async fetchSystemSettingBool(key: string, fallback: boolean = false): Promise<boolean> {
    const value = await this.fetchSystemSettingValue(key);
    if (value === null) { return fallback; }
    if (typeof value === 'boolean') { return value; }
    if (value === 'true' || value === 1) { return true; }
    if (value === 'false' || value === 0) { return false; }
    throw new Error(`${key} 配置不是布尔值`);
  }

  /** 保存单值系统设置（自动序列化字符串或布尔值）。 */
  async saveSystemSettingScalar(key: string, rawJsonLiteral: string): Promise<boolean> {
    const resp = await this.postJson(['system', 'setting', key], rawJsonLiteral);
    const ok = this.settingsWriteSucceeded(resp);
    if (
      ok && (
        key === 'GLOBAL_IMAGE_CACHE' ||
        key === 'TMDB_IMAGE_DOMAIN' ||
        key === 'BANGUMI_PROXY_ENABLE' ||
        key === 'BANGUMI_IMAGE_DOMAIN'
      )
    ) {
      await this.refreshGlobalImageSettings();
    }
    return ok;
  }

  /** 新增或编辑通知渠道配置（无损维护 `Notifications` 系统数组，含通道参数 `config` 与推送场景 `switchs`）。 */
  async saveNotificationChannel(
    name: string,
    channelType: string,
    enabled: boolean,
    originalName: string | null,
    config?: Record<string, string>,
    switchs?: string[]
  ): Promise<boolean> {
    const list = await this.fetchRawSettingArray('Notifications');
    const next: Record<string, Object>[] = [];
    let replaced = false;
    for (let i = 0; i < list.length; i++) {
      const cur = list[i];
      if (originalName !== null && strVal(cur, 'name') === originalName) {
        cur['name'] = name.trim();
        cur['type'] = channelType;
        cur['enabled'] = enabled;
        const mergedCfg: Record<string, Object> = asRec(cur['config']) ?? {};
        if (config) {
          const keys = Object.keys(config);
          for (let k = 0; k < keys.length; k++) {
            const previous = mergedCfg[keys[k]];
            if (previous === undefined || typeof previous === 'string' || String(previous) !== config[keys[k]]) {
              mergedCfg[keys[k]] = config[keys[k]];
            }
          }
        }
        cur['config'] = mergedCfg;
        if (switchs !== undefined) {
          cur['switchs'] = switchs;
        }
        next.push(cur);
        replaced = true;
      } else {
        next.push(cur);
      }
    }
    if (!replaced) {
      const obj: Record<string, Object> = {};
      const newCfg: Record<string, Object> = {};
      if (config) {
        const keys = Object.keys(config);
        for (let k = 0; k < keys.length; k++) {
          newCfg[keys[k]] = config[keys[k]];
        }
      }
      obj['name'] = name.trim();
      obj['type'] = channelType;
      obj['enabled'] = enabled;
      obj['config'] = newCfg;
      obj['switchs'] = switchs ?? [];
      next.push(obj);
    }
    return this.saveRawSettingArray('Notifications', next);
  }

  /** 只读取音乐能力目录中的启用站点，失败时不为设置页提供空的可写基线。 */
  async fetchMusicSiteIds(): Promise<number[]> {
    const resp = await this.get(['site', 'media', 'music']);
    const payload = parseJsonSafe(resp.body);
    const root = asRec(payload);
    if (resp.status < 200 || resp.status >= 300 ||
      (!Array.isArray(payload) && (!root || root['success'] !== true || !Array.isArray(root['data'])))) {
      throw new Error('音乐站点读取失败');
    }
    const ids: number[] = [];
    for (const item of unwrapArray(payload)) {
      const site = asRec(item);
      if (!site) { throw new Error('音乐站点信息无效'); }
      const id = numVal(site, 'id');
      if (!Number.isSafeInteger(id) || id <= 0) { throw new Error('音乐站点编号无效'); }
      if (boolVal(site, 'is_active', true)) { ids.push(id); }
    }
    return ids;
  }

  /** 读取整数数组型系统设置（如 `RssSites`、`IndexerSites`）。 */
  async fetchSystemSettingNumberArray(key: string): Promise<number[]> {
    const value = await this.fetchSystemSettingValue(key);
    if (value === null) { return []; }
    if (!Array.isArray(value)) { throw new Error(`${key} 配置不是数组`); }
    const arr = asArr(value);
    const out: number[] = [];
    for (let i = 0; i < arr.length; i++) {
      const n = arr[i];
      if (typeof n !== 'number' || !Number.isSafeInteger(n) || n <= 0) { throw new Error(`${key} 包含无效站点编号`); }
      out.push(n);
    }
    return out;
  }

  /** 保存整数数组型系统设置（如 `RssSites`、`IndexerSites`）。 */
  async saveSystemSettingNumberArray(key: string, ids: number[]): Promise<boolean> {
    const resp = await this.postJson(['system', 'setting', key], JSON.stringify(ids));
    return this.settingsWriteSucceeded(resp);
  }

  /** 只返回订阅与搜索页需要的环境设置，拒绝缺字段、错误类型和无效周期。 */
  async fetchSubscriptionPolicy(): Promise<Record<string, Object>> {
    const response = await this.get(['system', 'env']);
    const env = this.requireSettingsObject(response, '读取订阅环境配置失败');
    const result: Record<string, Object> = {};
    for (const key of ['SUBSCRIBE_MODE', 'TORRENT_TAG']) {
      const value = env[key];
      if (typeof value !== 'string' || (key === 'SUBSCRIBE_MODE' && !value.trim())) { throw new Error('订阅配置格式无效'); }
      result[key] = value;
    }
    for (const key of ['SUBSCRIBE_SEARCH', 'LOCAL_EXISTS_SEARCH', 'SEARCH_MULTIPLE_NAME', 'DOWNLOAD_SUBTITLE']) {
      const value = env[key];
      if (typeof value !== 'boolean') { throw new Error('订阅开关格式无效'); }
      result[key] = value;
    }
    for (const key of ['SUBSCRIBE_RSS_INTERVAL', 'SUBSCRIBE_SEARCH_INTERVAL']) {
      const value = env[key];
      if (typeof value !== 'number' || !Number.isSafeInteger(value) || value <= 0) { throw new Error('订阅周期格式无效'); }
      result[key] = value;
    }
    return result;
  }

  /** 管理员和登录代次必须同时匹配，不受资源搜索开关影响。 */
  canConfigureSystem(owner: number): boolean {
    return this.isSuperuser && this.settingsSessionGeneration() === owner;
  }

  /** 读取当前管理员实例的 GitHub 脱敏状态。 */
  async gitHubTokenStatus(owner: number): Promise<MpGitHubTokenStatus> {
    const response = await this.gitHubAuthorizationRequest(owner, 'status');
    return this.decodeGitHubTokenStatus(asRec(response['data']));
  }

  /** 请求设备码，仅接受官方验证地址和有效时限。 */
  async startGitHubDeviceAuthorization(owner: number): Promise<MpGitHubDeviceCode> {
    const response = await this.gitHubAuthorizationRequest(owner, 'start', 'POST');
    const data = asRec(response['data']);
    const sessionId = data?.['session_id'];
    const userCode = data?.['user_code'];
    const expiresIn = data?.['expires_in'];
    const intervalSeconds = data?.['interval_seconds'];
    if (!data || data['verification_uri'] !== GITHUB_DEVICE_VERIFICATION_PAGE ||
        typeof sessionId !== 'string' || !sessionId.trim() || sessionId.length > 128 ||
        typeof userCode !== 'string' || !userCode.trim() ||
        typeof expiresIn !== 'number' || !Number.isSafeInteger(expiresIn) || expiresIn <= 0 ||
        typeof intervalSeconds !== 'number' || !Number.isSafeInteger(intervalSeconds) || intervalSeconds <= 0) {
      throw new Error('无效的 GitHub 设备授权信息');
    }
    return { sessionId: sessionId, userCode: userCode, expiresIn: expiresIn, intervalSeconds: intervalSeconds };
  }

  /** 复核本次设备码，获取是否继续轮询的结果或脱敏状态。 */
  async pollGitHubDeviceAuthorization(owner: number, sessionId: string): Promise<MpGitHubDevicePoll> {
    if (!sessionId.trim() || sessionId.length > 128) { throw new Error('无效的 GitHub 授权会话'); }
    const response = await this.gitHubAuthorizationRequest(owner, 'poll', 'POST', JSON.stringify({ session_id: sessionId }));
    const data = asRec(response['data']);
    const state = strVal(data, 'state');
    if (state !== 'pending' && state !== 'slow_down' && state !== 'authorized' &&
        state !== 'denied' && state !== 'expired' && state !== 'failed') {
      throw new Error('无效的 GitHub 授权回执');
    }
    const retryAfter = data?.['retry_after'];
    const status = asRec(data?.['status']);
    return {
      state: state as MpGitHubDevicePollState, message: strVal(data, 'message'),
      retryAfter: typeof retryAfter === 'number' && Number.isSafeInteger(retryAfter) && retryAfter > 0 ? retryAfter : undefined,
      status: status ? this.decodeGitHubTokenStatus(status) : undefined
    };
  }

  /** 手动令牌只发送给当前实例的专用保存接口。 */
  async saveGitHubToken(owner: number, token: string): Promise<MpGitHubTokenStatus> {
    const value = token.trim();
    if (!value || value.length > 512) { throw new Error('无效的 GitHub 令牌长度'); }
    const response = await this.gitHubAuthorizationRequest(owner, 'manual', 'POST', JSON.stringify({ token: value }));
    return this.decodeGitHubTokenStatus(asRec(response['data']));
  }

  /** 撤销服务端当前保存的 GitHub 授权。 */
  async disconnectGitHubAuthorization(owner: number): Promise<void> {
    await this.gitHubAuthorizationRequest(owner, 'token', 'DELETE');
  }

  /** 设置代次和管理员权限在请求前后均有效时才接收回执。 */
  private async gitHubAuthorizationRequest(
    owner: number, endpoint: string, method: 'GET' | 'POST' | 'DELETE' = 'GET', body: string = ''
  ): Promise<Record<string, Object>> {
    if (!this.canConfigureSystem(owner)) { throw new Error('需要管理员权限'); }
    const path = ['github', 'auth', endpoint];
    let response: NativeHttpResponse;
    switch (method) {
      case 'POST': response = await this.postJson(path, body); break;
      case 'DELETE': response = await this.deleteReq(path); break;
      default: response = await this.get(path);
    }
    const envelope = asRec(parseJsonSafe(response.body));
    if (!this.canConfigureSystem(owner) || response.status < 200 || response.status >= 300 ||
        !envelope || envelope['success'] !== true) {
      throw new Error('GitHub 授权请求失败');
    }
    return envelope;
  }

  /** 只接收脱敏状态，未知字段与令牌原文不进入界面状态。 */
  private decodeGitHubTokenStatus(data: Record<string, Object> | null): MpGitHubTokenStatus {
    const configured = data?.['configured'];
    const valid = data?.['valid'];
    const login = data?.['login'];
    if (!data || typeof configured !== 'boolean') { throw new Error('无效的 GitHub 授权状态'); }
    return {
      configured: configured,
      valid: typeof valid === 'boolean' ? valid : undefined,
      login: typeof login === 'string' ? login : '',
      needsReauthorization: data['needs_reauthorization'] === true
    };
  }

  /** 读取系统环境变量配置（`GET /api/v1/system/env`）。 */
  async fetchSystemEnv(): Promise<Record<string, Object>> {
    const resp = await this.get(['system', 'env']);
    const root = this.requireSettingsObject(resp, '读取系统环境配置失败');
    if (Object.keys(root).length === 0 || root['VERSION'] === undefined) { throw new Error('系统环境配置格式无效'); }
    const strings: string[] = ['PROXY_HOST', 'GITHUB_PROXY', 'PIP_PROXY', 'APP_DOMAIN', 'TMDB_API_DOMAIN', 'TMDB_IMAGE_DOMAIN',
      'LOG_LEVEL', 'VERSION', 'TZ'];
    const booleans: string[] = ['DOH_ENABLE', 'AUTO_UPDATE_RESOURCE', 'BIG_MEMORY_MODE', 'GLOBAL_IMAGE_CACHE', 'DEBUG'];
    const numbers: string[] = ['SUBSCRIBE_RSS_INTERVAL', 'MEDIASERVER_SYNC_INTERVAL', 'TRANSFER_THREADS'];
    for (const key of strings) {
      if (root[key] !== undefined && root[key] !== null && typeof root[key] !== 'string') { throw new Error(`${key} 配置格式无效`); }
    }
    for (const key of booleans) {
      const value = root[key];
      if (value !== undefined && value !== null && typeof value !== 'boolean' && value !== 'true' && value !== 'false' && value !== '1' && value !== '0') {
        throw new Error(`${key} 配置格式无效`);
      }
    }
    for (const key of numbers) {
      const value = root[key];
      if (value !== undefined && value !== null && ((typeof value !== 'number' && typeof value !== 'string') || !Number.isFinite(Number(value)))) {
        throw new Error(`${key} 配置格式无效`);
      }
    }
    return root;
  }

  /** 提交系统环境变量补丁（`POST /api/v1/system/env`）。 */
  async saveSystemEnv(patch: Record<string, Object>): Promise<boolean> {
    const resp = await this.postJson(['system', 'env'], JSON.stringify(patch));
    return this.settingsWriteSucceeded(resp);
  }

  /** 删除指定通知渠道。 */
  async deleteNotificationChannel(name: string): Promise<boolean> {
    const list = await this.fetchRawSettingArray('Notifications');
    const next = list.filter((r: Record<string, Object>) => strVal(r, 'name') !== name);
    return this.saveRawSettingArray('Notifications', next);
  }

  /** 读取当前后端完整授权数据（成员与可选通知实例），尾斜杠避免认证请求重定向。 */
  async fetchAuthorizationSnapshot(): Promise<MpAuthorizationSnapshot> {
    const resp = await this.get(['authorization'], {}, true);
    if (resp.status !== 200) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `加载渠道授权失败（HTTP ${resp.status}）`), resp.status);
    }
    const root = unwrapObject(parseJsonSafe(resp.body));
    const rawMembers = root ? asArr(root['members']) : [];
    const rawChannels = root ? asArr(root['channels']) : [];
    const members: MpAuthorizationItem[] = [];
    for (let i = 0; i < rawMembers.length; i++) {
      const r = asRec(rawMembers[i]);
      if (r) { members.push(this.parseAuthorizationMember(r)); }
    }
    const channels: MpAuthorizationChannel[] = [];
    for (let i = 0; i < rawChannels.length; i++) {
      const c = asRec(rawChannels[i]);
      if (!c) { continue; }
      const id = strVal(c, 'id');
      if (id.length === 0) { continue; }
      channels.push({
        id: id,
        name: strVal(c, 'name') || id,
        channel: strVal(c, 'channel'),
        enabled: boolVal(c, 'enabled', false)
      });
    }
    return { members: members, channels: channels };
  }

  /** 将后端 `ChannelMember` 字典解析为统一的授权成员结构。 */
  private parseAuthorizationMember(r: Record<string, Object>): MpAuthorizationItem {
    const st = strVal(r, 'status');
    const createdTs = numVal(r, 'created_at', 0);
    const updatedTs = numVal(r, 'updated_at', createdTs);
    const rawScopes = asArr(r['scopes']);
    const scopes: string[] = [];
    for (let i = 0; i < rawScopes.length; i++) {
      if (typeof rawScopes[i] === 'string') { scopes.push(rawScopes[i] as string); }
    }
    const displayName = strVal(r, 'display_name');
    const senderId = strVal(r, 'sender_id');
    return {
      id: strVal(r, 'id'),
      channel: strVal(r, 'channel'),
      name: displayName || senderId,
      status: st,
      createdAt: createdTs > 0 ? new Date(createdTs * 1000).toISOString() : '',
      expiresAt: '',
      approved: st === 'approved',
      notificationId: strVal(r, 'notification_id'),
      source: strVal(r, 'source'),
      senderId: senderId,
      displayName: displayName,
      role: strVal(r, 'role', 'member'),
      scopes: scopes,
      linkedUsername: strVal(r, 'linked_username'),
      origin: strVal(r, 'origin'),
      updatedAt: updatedTs,
      channelEnabled: boolVal(r, 'channel_enabled', true)
    };
  }

  /** 读取当前后端 `data.members`，尾斜杠避免认证请求重定向。 */
  private async authorizationMembers(): Promise<Object[]> {
    const resp = await this.get(['authorization'], {}, true);
    if (resp.status !== 200) { throw new Error(`加载渠道授权失败（HTTP ${resp.status}）`); }
    const root = unwrapObject(parseJsonSafe(resp.body));
    return root ? asArr(root['members']) : [];
  }

  /** 展示渠道真实发送者和审批状态，不将拒绝或停用记录归为已授权。 */
  async fetchAuthorizations(): Promise<MpAuthorizationItem[]> {
    const snapshot = await this.fetchAuthorizationSnapshot();
    return snapshot.members;
  }

  /** 从一次性关联码接口读取绝对到期时间，保留失败状态供界面展示。 */
  async generateAuthorizationCode(): Promise<MpAuthorizationCode> {
    const resp = await this.postJson(['authorization', 'binding'], '{}');
    const root = unwrapObject(parseJsonSafe(resp.body));
    const code = strVal(root, 'code');
    if (resp.status < 200 || resp.status >= 300 || code.length === 0) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `生成渠道关联码失败（HTTP ${resp.status}）`), resp.status);
    }
    return {
      code: code,
      expiresIn: Math.max(0, Math.floor(numVal(root, 'expires_at') - Date.now() / 1000)),
      message: '请在本人渠道私聊中发送：绑定账号 ' + code
    };
  }

  /** 直接创建并授权指定渠道成员（`POST /api/v1/authorization/`）。 */
  async createAuthorization(
    notificationId: string,
    senderId: string,
    displayName: string,
    status: string,
    role: string,
    scopes: string[]
  ): Promise<MpAuthorizationItem> {
    const payload: Record<string, Object> = {};
    payload['notification_id'] = notificationId.trim();
    payload['sender_id'] = senderId.trim();
    payload['display_name'] = displayName.trim();
    payload['status'] = status;
    payload['role'] = role;
    payload['scopes'] = scopes.slice();
    const resp = await this.postJson(['authorization'], JSON.stringify(payload), true);
    const data = this.requireApiDataObject(resp, '添加渠道授权失败');
    return this.parseAuthorizationMember(data);
  }

  /** 更新指定渠道成员的审批状态、角色与能力范围（`PUT /api/v1/authorization/{id}`）。 */
  async updateAuthorization(
    memberId: string,
    status: string,
    role: string,
    scopes: string[]
  ): Promise<MpAuthorizationItem> {
    const payload: Record<string, Object> = {};
    payload['status'] = status;
    payload['role'] = role;
    payload['scopes'] = scopes.slice();
    const resp = await this.putJson(['authorization', memberId], JSON.stringify(payload));
    const data = this.requireApiDataObject(resp, '更新渠道授权失败');
    return this.parseAuthorizationMember(data);
  }

  /** 物理删除渠道申请或授权记录（`DELETE /api/v1/authorization/{id}`，携带版本时间戳与二次确认标志）。 */
  async hardDeleteAuthorization(
    memberId: string,
    expectedUpdatedAt: number,
    confirmApproved: boolean = false
  ): Promise<boolean> {
    const payload: Record<string, Object> = {};
    payload['expected_updated_at'] = expectedUpdatedAt;
    payload['confirm_approved'] = confirmApproved;
    const resp = await this.deleteReq(['authorization', memberId], {}, false, JSON.stringify(payload));
    if (resp.status === 409) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, '授权状态已变更，请刷新后重试'), 409);
    }
    const root = asRec(parseJsonSafe(resp.body));
    if (resp.status < 200 || resp.status >= 300 || !root || root['success'] !== true) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `删除渠道授权失败（HTTP ${resp.status}）`), resp.status);
    }
    return true;
  }

  /** 批量审批、拒绝、停用或删除渠道授权记录（`POST /api/v1/authorization/batch`）。 */
  async batchAuthorizations(
    action: string,
    members: MpAuthorizationBatchTarget[],
    scopes?: string[],
    confirmApproved: boolean = false
  ): Promise<MpAuthorizationBatchResult> {
    const targetList: Record<string, Object>[] = [];
    for (let i = 0; i < members.length; i++) {
      const entry: Record<string, Object> = {};
      entry['id'] = members[i].id;
      entry['expected_updated_at'] = members[i].expectedUpdatedAt;
      targetList.push(entry);
    }
    const payload: Record<string, Object> = {};
    payload['action'] = action;
    payload['members'] = targetList;
    if (scopes && scopes.length > 0) {
      payload['scopes'] = scopes.slice();
    }
    payload['confirm_approved'] = confirmApproved;
    const resp = await this.postJson(['authorization', 'batch'], JSON.stringify(payload));
    const data = this.requireApiDataObject(resp, '批量处理渠道授权失败');
    const updatedRaw = asArr(data['members']);
    const updated: MpAuthorizationItem[] = [];
    for (let i = 0; i < updatedRaw.length; i++) {
      const r = asRec(updatedRaw[i]);
      if (r) { updated.push(this.parseAuthorizationMember(r)); }
    }
    const deletedRaw = asArr(data['deleted_ids']);
    const deletedIds: string[] = [];
    for (let i = 0; i < deletedRaw.length; i++) {
      if (typeof deletedRaw[i] === 'string') { deletedIds.push(deletedRaw[i] as string); }
    }
    return { members: updated, deletedIds: deletedIds };
  }

  /** 仅更新成员状态，保留原角色与能力，避免审批或停用时重置授权。 */
  private async updateAuthorizationStatus(id: string, status: string): Promise<boolean> {
    const requestBase = this.baseUrl;
    const requestToken = this.token;
    const members = await this.authorizationMembers();
    if (requestBase !== this.baseUrl || requestToken !== this.token) { return false; }
    for (let i = 0; i < members.length; i++) {
      const member = asRec(members[i]);
      if (member && strVal(member, 'id') === id) {
        const payload: Record<string, Object> = {};
        payload['status'] = status;
        payload['role'] = member['role'];
        payload['scopes'] = member['scopes'];
        const resp = await this.putJson(['authorization', id], JSON.stringify(payload));
        const root = asRec(parseJsonSafe(resp.body));
        return resp.status >= 200 && resp.status < 300 && boolVal(root, 'success', false);
      }
    }
    return false;
  }

  /** 通过当前成员状态更新契约批准申请。 */
  async approveAuthorization(idOrCode: string): Promise<boolean> {
    return this.updateAuthorizationStatus(idOrCode, 'approved');
  }

  /** 读取服务端后台更新状态；状态由服务端自动检查维护，客户端只做展示。 */
  async fetchSystemUpdateStatus(): Promise<MpSystemUpdateStatus> {
    const resp = await this.get(['system', 'update', 'status']);
    const data = unwrapObject(parseJsonSafe(resp.body));
    if (resp.status < 200 || resp.status >= 300 || !data) {
      throw new Error(`读取更新状态失败（HTTP ${resp.status}）`);
    }
    return this.parseSystemUpdateStatus(data);
  }

  /** 请求服务端立即检查更新，客户端不直接访问 GitHub。 */
  async checkSystemUpdate(): Promise<MpSystemUpdateStatus> {
    const resp = await this.postJson(['system', 'update', 'check'], '{}');
    const data = unwrapObject(parseJsonSafe(resp.body));
    if (resp.status < 200 || resp.status >= 300 || !data) {
      throw new Error(`检查更新失败（HTTP ${resp.status}）`);
    }
    return this.parseSystemUpdateStatus(data);
  }

  /** 请求服务端后台下载指定类型更新，返回最新状态快照。 */
  async downloadSystemUpdate(target: string = 'application'): Promise<MpSystemUpdateStatus> {
    const payload: MpSystemUpdateTargetPayload = { target: target };
    const resp = await this.postJson(
      ['system', 'update', 'download'],
      JSON.stringify(payload)
    );
    const data = unwrapObject(parseJsonSafe(resp.body));
    if (resp.status < 200 || resp.status >= 300 || !data) {
      const message = strVal(data, 'message', '');
      throw new Error(message.length > 0 ? message : `启动下载失败（HTTP ${resp.status}）`);
    }
    return this.parseSystemUpdateStatus(data);
  }

  /** 确认安装并触发服务端重启；返回服务端提示文案。 */
  async installSystemUpdate(target: string = 'application'): Promise<string> {
    const payload: MpSystemUpdateTargetPayload = { target: target };
    const resp = await this.postJson(
      ['system', 'update', 'install'],
      JSON.stringify(payload)
    );
    const data = unwrapObject(parseJsonSafe(resp.body));
    const ok = resp.status >= 200 && resp.status < 300 && boolVal(data, 'success', true);
    const message = strVal(data, 'message', '');
    if (!ok) {
      throw new Error(message.length > 0 ? message : `安装失败（HTTP ${resp.status}）`);
    }
    return message.length > 0 ? message : '已触发重启安装';
  }

  /** 宽松解析服务端更新聚合状态，字段缺失时保留安全默认值。 */
  private parseSystemUpdateStatus(data: Record<string, Object>): MpSystemUpdateStatus {
    const rawItems = asArr(data['updates']);
    const updates: MpSystemUpdateItem[] = [];
    for (let i = 0; i < rawItems.length; i++) {
      const item = asRec(rawItems[i]);
      if (item) {
        updates.push(this.parseSystemUpdateItem(item));
      }
    }
    return {
      supportsBatchUpdate: boolVal(data, 'supports_batch_update', false),
      autoUpdate: boolVal(data, 'auto_update', false),
      autoUpdateResource: boolVal(data, 'auto_update_resource', true),
      state: strVal(data, 'state', 'idle'),
      currentVersion: strVal(data, 'current_version', ''),
      version: strVal(data, 'version', ''),
      frontendVersion: strVal(data, 'frontend_version', ''),
      releaseName: strVal(data, 'release_name', ''),
      releaseNotes: strVal(data, 'release_notes', ''),
      publishedAt: strVal(data, 'published_at', ''),
      checkedAt: strVal(data, 'checked_at', ''),
      downloadedBytes: numVal(data, 'downloaded_bytes', 0),
      totalBytes: numVal(data, 'total_bytes', 0),
      progress: numVal(data, 'progress', 0),
      error: strVal(data, 'error', ''),
      canUpdate: boolVal(data, 'can_update', false),
      canInstall: boolVal(data, 'can_install', false),
      updates: updates
    };
  }

  /** 解析单类更新项，保留服务端版本与进度。 */
  private parseSystemUpdateItem(data: Record<string, Object>): MpSystemUpdateItem {
    return {
      type: strVal(data, 'type', ''),
      state: strVal(data, 'state', 'idle'),
      currentVersion: strVal(data, 'current_version', ''),
      version: strVal(data, 'version', ''),
      frontendVersion: strVal(data, 'frontend_version', ''),
      currentAuthVersion: strVal(data, 'current_auth_version', ''),
      authVersion: strVal(data, 'auth_version', ''),
      currentIndexerVersion: strVal(data, 'current_indexer_version', ''),
      indexerVersion: strVal(data, 'indexer_version', ''),
      releaseName: strVal(data, 'release_name', ''),
      releaseNotes: strVal(data, 'release_notes', ''),
      publishedAt: strVal(data, 'published_at', ''),
      checkedAt: strVal(data, 'checked_at', ''),
      downloadedBytes: numVal(data, 'downloaded_bytes', 0),
      totalBytes: numVal(data, 'total_bytes', 0),
      progress: numVal(data, 'progress', 0),
      error: strVal(data, 'error', ''),
      canUpdate: boolVal(data, 'can_update', false),
      canInstall: boolVal(data, 'can_install', false)
    };
  }

  /** 读取当前实例的匿名版本统计开关与统计服务地址（`GET /api/v1/system/env`）。 */
  async fetchUsageReportingConfig(): Promise<MpUsageReportingConfig | null> {
    try {
      const resp = await this.get(['system', 'env']);
      if (resp.status !== 200) { return null; }
      const root = unwrapObject(parseJsonSafe(resp.body));
      if (!root) { return null; }
      const rawShare = root['USAGE_STATISTIC_SHARE'];
      let enabled = false;
      if (typeof rawShare === 'boolean') {
        enabled = rawShare;
      } else if (typeof rawShare === 'string') {
        enabled = rawShare.trim().toLowerCase() === 'true';
      } else if (typeof rawShare === 'number') {
        enabled = rawShare !== 0;
      }
      const host = strVal(root, 'MP_SERVER_HOST').trim();
      return {
        enabled: enabled,
        serverHost: host.length > 0 ? host : 'https://movie-pilot.org'
      };
    } catch {
      return null;
    }
  }

  /** 撤销对应停用不可变成员记录，后端不提供 DELETE。 */
  async revokeAuthorization(sessionId: string): Promise<boolean> {
    return this.updateAuthorizationStatus(sessionId, 'disabled');
  }

  private danmakuCommentsCache: Map<number, MpDanmakuCachedEntry> = new Map<number, MpDanmakuCachedEntry>();

  private extractDanmakuError(body: string, fallback: string): string {
    const obj = asRec(parseJsonSafe(body));
    const detail = strVal(obj, 'detail').trim();
    if (detail.length > 0) { return detail; }
    const msg = strVal(obj, 'message').trim();
    if (msg.length > 0) { return msg; }
    return fallback;
  }

  private parseDanmakuCandidate(r: Record<string, Object>): MpDanmakuEpisodeCandidate {
    const rawAnimeId = r['anime_id'];
    const epNum = strVal(r, 'episode_number').trim();
    const animeType = strVal(r, 'anime_type').trim();
    return {
      episodeId: Math.round(numVal(r, 'episode_id', 0)),
      animeId: rawAnimeId !== undefined && rawAnimeId !== null ? Math.round(numVal(r, 'anime_id', 0)) : undefined,
      animeTitle: strVal(r, 'anime_title'),
      episodeTitle: strVal(r, 'episode_title'),
      episodeNumber: epNum.length > 0 ? epNum : undefined,
      animeType: animeType.length > 0 ? animeType : undefined,
      shiftMs: Math.round(numVal(r, 'shift_ms', 0))
    };
  }

  /** 可编辑弹幕配置必须包含全部可写字段，拒绝成功状态包裹的不完整默认草稿。 */
  private validateDanmakuSettings(r: Record<string, Object>): void {
    const booleanFields: string[] = ['enabled', 'has_app_secret', 'has_token', 'with_related', 'use_proxy', 'verify_tls'];
    const stringFields: string[] = ['api_base_url', 'auth_mode', 'app_id', 'token_header', 'token_prefix'];
    const numberFields: string[] = ['ch_convert', 'cache_ttl_hours', 'cache_max_mb', 'timeout_seconds'];
    if (booleanFields.some((key: string) => typeof r[key] !== 'boolean') ||
      stringFields.some((key: string) => typeof r[key] !== 'string') ||
      numberFields.some((key: string) => typeof r[key] !== 'number' || !Number.isFinite(r[key] as number))) {
      throw new Error('弹幕配置响应不完整');
    }
  }

  /** 将已校验配置转换为原生表单模型，缓存统计使用非破坏性展示回退。 */
  private parseDanmakuConfigObj(r: Record<string, Object>): MpDanmakuConfig {
    const statsObj = asRec(r['cache_stats']);
    return {
      enabled: boolVal(r, 'enabled', false),
      apiBaseUrl: strVal(r, 'api_base_url'),
      authMode: strVal(r, 'auth_mode', 'none'),
      appId: strVal(r, 'app_id'),
      hasAppSecret: boolVal(r, 'has_app_secret', false),
      tokenHeader: strVal(r, 'token_header', 'Authorization'),
      tokenPrefix: strVal(r, 'token_prefix', 'Bearer '),
      hasToken: boolVal(r, 'has_token', false),
      withRelated: boolVal(r, 'with_related', true),
      chConvert: Math.round(numVal(r, 'ch_convert', 1)),
      cacheTtlHours: Math.round(numVal(r, 'cache_ttl_hours', 24)),
      cacheMaxMb: Math.round(numVal(r, 'cache_max_mb', 512)),
      timeoutSeconds: Math.round(numVal(r, 'timeout_seconds', 10)),
      useProxy: boolVal(r, 'use_proxy', false),
      verifyTls: boolVal(r, 'verify_tls', true),
      cacheStats: {
        fileCount: Math.round(numVal(statsObj, 'file_count', 0)),
        totalBytes: Math.max(0, Math.round(numVal(statsObj, 'total_bytes', 0))),
        maxMb: Math.round(numVal(statsObj, 'max_mb', 512))
      }
    };
  }

  /** 查询当前实例弹幕服务启用状态（所有登录用户可用）。 */
  async fetchDanmakuStatus(): Promise<boolean> {
    const resp = await this.get(['danmaku', 'status']);
    if (resp.status < 200 || resp.status >= 300) { return false; }
    const obj = unwrapObject(parseJsonSafe(resp.body));
    return boolVal(obj, 'enabled', false);
  }

  /** 管理员读取弹幕服务脱敏配置与磁盘缓存统计。 */
  async fetchDanmakuConfig(): Promise<MpDanmakuConfig> {
    const resp = await this.get(['danmaku', 'config']);
    if (resp.status === 404) {
      throw new Error('当前后端版本暂不支持弹幕服务，请先升级 MoviePilot 后端');
    }
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '读取弹幕服务配置失败'));
    }
    const obj = this.requireSettingsObject(resp, '弹幕配置响应格式异常');
    this.validateDanmakuSettings(obj);
    return this.parseDanmakuConfigObj(obj);
  }

  /** 管理员加密更新弹幕服务配置。 */
  async updateDanmakuConfig(payloadJson: string): Promise<MpDanmakuConfig> {
    const resp = await this.putJson(['danmaku', 'config'], payloadJson);
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '保存弹幕服务配置失败'));
    }
    const obj = this.requireSettingsObject(resp, '弹幕配置响应格式异常');
    this.validateDanmakuSettings(obj);
    return this.parseDanmakuConfigObj(obj);
  }

  /** 管理员测试弹幕上游连通性与鉴权。 */
  async testDanmakuConfig(payloadJson: string): Promise<MpDanmakuConfigTestResult> {
    const resp = await this.postJson(['danmaku', 'config', 'test'], payloadJson);
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '测试弹幕服务连接失败'));
    }
    const obj = unwrapObject(parseJsonSafe(resp.body));
    if (!obj) {
      return { ok: false, latencyMs: 0, message: '测试响应格式异常' };
    }
    const rawCode = obj['status_code'];
    return {
      ok: boolVal(obj, 'ok', false),
      latencyMs: Math.round(numVal(obj, 'latency_ms', 0)),
      statusCode: rawCode !== undefined && rawCode !== null ? Math.round(numVal(obj, 'status_code', 0)) : undefined,
      message: strVal(obj, 'message')
    };
  }

  /** 管理员清空服务端弹幕元数据与磁盘缓存。 */
  async clearDanmakuCache(): Promise<MpDanmakuCacheClearResult> {
    const resp = await this.deleteReq(['danmaku', 'cache']);
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '清空弹幕缓存失败'));
    }
    const obj = this.requireSettingsObject(resp, '清空弹幕缓存回执格式异常');
    const removedFiles = obj['removed_files'];
    const freedBytes = obj['freed_bytes'];
    if (typeof removedFiles !== 'number' || !Number.isSafeInteger(removedFiles) || removedFiles < 0
      || typeof freedBytes !== 'number' || !Number.isSafeInteger(freedBytes) || freedBytes < 0) {
      throw new Error('清空弹幕缓存回执格式异常');
    }
    this.danmakuCommentsCache.clear();
    return {
      removedFiles,
      freedBytes
    };
  }

  /** 匹配当前播放媒体对应的弹幕分集（优先手动绑定，再自动匹配与剧名兜底）。 */
  async matchDanmaku(params: MpDanmakuMatchParams): Promise<MpDanmakuMatchResponse> {
    const payload: Record<string, Object> = {};
    if (params.itemId && params.itemId.trim().length > 0) { payload['item_id'] = params.itemId.trim(); }
    if (params.server && params.server.trim().length > 0) { payload['server'] = params.server.trim(); }
    if (params.title && params.title.trim().length > 0) { payload['title'] = params.title.trim(); }
    if (params.seriesName && params.seriesName.trim().length > 0) { payload['series_name'] = params.seriesName.trim(); }
    if (params.seasonNumber !== undefined) { payload['season_number'] = params.seasonNumber; }
    if (params.episodeNumber !== undefined) { payload['episode_number'] = params.episodeNumber; }
    if (params.year !== undefined && params.year > 0) { payload['year'] = params.year; }
    if (params.tmdbId && params.tmdbId.trim().length > 0) { payload['tmdb_id'] = params.tmdbId.trim(); }
    if (params.fileName && params.fileName.trim().length > 0) { payload['file_name'] = params.fileName.trim(); }
    if (params.fileSize !== undefined && params.fileSize > 0) { payload['file_size'] = params.fileSize; }
    if (params.durationMs !== undefined && params.durationMs > 0) { payload['duration_ms'] = params.durationMs; }

    const resp = await this.postJson(['danmaku', 'match'], JSON.stringify(payload));
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '匹配弹幕失败'));
    }
    const obj = unwrapObject(parseJsonSafe(resp.body));
    if (!obj) {
      return { matched: false, fromBinding: false, shiftMs: 0, candidates: [] };
    }
    const epObj = asRec(obj['episode']);
    const candsRaw = asArr(obj['candidates']);
    const candidates: MpDanmakuEpisodeCandidate[] = [];
    for (let i = 0; i < candsRaw.length; i++) {
      const cr = asRec(candsRaw[i]);
      if (cr) { candidates.push(this.parseDanmakuCandidate(cr)); }
    }
    return {
      matched: boolVal(obj, 'matched', false),
      fromBinding: boolVal(obj, 'from_binding', false),
      shiftMs: Math.round(numVal(obj, 'shift_ms', 0)),
      episode: epObj ? this.parseDanmakuCandidate(epObj) : undefined,
      candidates: candidates
    };
  }

  /** 手动搜剧查询弹幕候选作品与分集列表。 */
  async searchDanmaku(keyword: string, episode: string = ''): Promise<MpDanmakuAnimeSearchItem[]> {
    const q: Record<string, string> = {};
    q['keyword'] = keyword.trim();
    if (episode.trim().length > 0) { q['episode'] = episode.trim(); }
    const resp = await this.get(['danmaku', 'search'], q);
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '搜索弹幕剧集失败'));
    }
    const arr = unwrapArray(parseJsonSafe(resp.body));
    const out: MpDanmakuAnimeSearchItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const r = asRec(arr[i]);
      if (!r) { continue; }
      const epsRaw = asArr(r['episodes']);
      const eps: MpDanmakuEpisodeCandidate[] = [];
      for (let j = 0; j < epsRaw.length; j++) {
        const er = asRec(epsRaw[j]);
        if (er) { eps.push(this.parseDanmakuCandidate(er)); }
      }
      const animeType = strVal(r, 'anime_type').trim();
      const rawCount = r['episode_count'];
      out.push({
        animeId: Math.round(numVal(r, 'anime_id', 0)),
        animeTitle: strVal(r, 'anime_title'),
        animeType: animeType.length > 0 ? animeType : undefined,
        episodeCount: rawCount !== undefined && rawCount !== null ? Math.round(numVal(r, 'episode_count', 0)) : undefined,
        episodes: eps
      });
    }
    return out;
  }

  /** 查询指定作品的完整弹幕分集目录。 */
  async fetchDanmakuBangumi(animeId: number): Promise<MpDanmakuBangumi> {
    const resp = await this.get(['danmaku', 'bangumi', String(Math.round(animeId))]);
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '获取分集列表失败'));
    }
    const obj = unwrapObject(parseJsonSafe(resp.body));
    if (!obj) { throw new Error('分集目录响应异常'); }
    const epsRaw = asArr(obj['episodes']);
    const eps: MpDanmakuEpisodeCandidate[] = [];
    for (let i = 0; i < epsRaw.length; i++) {
      const er = asRec(epsRaw[i]);
      if (er) { eps.push(this.parseDanmakuCandidate(er)); }
    }
    const animeType = strVal(obj, 'anime_type').trim();
    return {
      animeId: Math.round(numVal(obj, 'anime_id', animeId)),
      animeTitle: strVal(obj, 'anime_title'),
      animeType: animeType.length > 0 ? animeType : undefined,
      episodes: eps
    };
  }

  /** 拉取单集归一化紧凑弹幕载荷，自动携带 `If-None-Match` 协商 304 缓存命中。 */
  async fetchDanmakuComments(episodeId: number, forceRefresh: boolean = false): Promise<MpDanmakuCommentsRaw> {
    const epKey = Math.round(episodeId);
    const cached = forceRefresh ? undefined : this.danmakuCommentsCache.get(epKey);
    const q: Record<string, string> = {};
    if (forceRefresh) { q['force_refresh'] = 'true'; }
    let extraHeaders: Record<string, string> | undefined = undefined;
    if (cached && cached.etag.length > 0) {
      extraHeaders = {};
      extraHeaders['If-None-Match'] = cached.etag;
    }
    const resp = await this.get(['danmaku', 'comments', String(epKey)], q, false, extraHeaders);
    if (resp.status === 304 && cached) {
      return { rawJson: cached.rawJson, etag: cached.etag, fromCache: true };
    }
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '拉取弹幕失败'));
    }
    if (resp.etag && resp.etag.length > 0) {
      if (this.danmakuCommentsCache.size >= 12) {
        this.danmakuCommentsCache.clear();
      }
      this.danmakuCommentsCache.set(epKey, { etag: resp.etag, rawJson: resp.body });
    }
    return { rawJson: resp.body, etag: resp.etag, fromCache: false };
  }

  /** 持久化保存手动纠偏绑定与时间偏移至服务端，一端纠偏全端共享。 */
  async saveDanmakuBinding(params: MpDanmakuSaveBindingParams): Promise<MpDanmakuEpisodeCandidate> {
    const payload: Record<string, Object> = {};
    if (params.server && params.server.trim().length > 0) { payload['server'] = params.server.trim(); }
    if (params.itemId && params.itemId.trim().length > 0) { payload['item_id'] = params.itemId.trim(); }
    if (params.tmdbId && params.tmdbId.trim().length > 0) { payload['tmdb_id'] = params.tmdbId.trim(); }
    if (params.seasonNumber !== undefined) { payload['season_number'] = params.seasonNumber; }
    if (params.episodeNumber !== undefined) { payload['episode_number'] = params.episodeNumber; }
    payload['episode_id'] = Math.round(params.episodeId);
    if (params.animeId !== undefined) { payload['anime_id'] = Math.round(params.animeId); }
    payload['anime_title'] = params.animeTitle;
    payload['episode_title'] = params.episodeTitle;
    payload['shift_ms'] = Math.round(params.shiftMs);

    const resp = await this.putJson(['danmaku', 'bindings'], JSON.stringify(payload));
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '保存弹幕绑定失败'));
    }
    const obj = unwrapObject(parseJsonSafe(resp.body));
    if (obj) { return this.parseDanmakuCandidate(obj); }
    return {
      episodeId: params.episodeId,
      animeId: params.animeId,
      animeTitle: params.animeTitle,
      episodeTitle: params.episodeTitle,
      shiftMs: params.shiftMs
    };
  }

  /** 删除媒体条目的手动弹幕绑定，恢复自动匹配。 */
  async deleteDanmakuBinding(params: MpDanmakuDeleteBindingParams): Promise<boolean> {
    const q: Record<string, string> = {};
    if (params.server && params.server.trim().length > 0) { q['server'] = params.server.trim(); }
    if (params.itemId && params.itemId.trim().length > 0) { q['item_id'] = params.itemId.trim(); }
    if (params.tmdbId && params.tmdbId.trim().length > 0) { q['tmdb_id'] = params.tmdbId.trim(); }
    if (params.seasonNumber !== undefined) { q['season_number'] = String(params.seasonNumber); }
    if (params.episodeNumber !== undefined) { q['episode_number'] = String(params.episodeNumber); }
    const resp = await this.deleteReq(['danmaku', 'bindings'], q);
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(this.extractDanmakuError(resp.body, '解除弹幕绑定失败'));
    }
    return true;
  }

  // ==================== 管理员存储配置与统一管理（V3） ====================

  /** 提取后端错误提示（优先 `detail`，次选 `message`）。 */
  private extractApiErrorMessage(body: string, fallback: string): string {
    const obj = asRec(parseJsonSafe(body));
    if (obj) {
      const detail = obj['detail'];
      if (typeof detail === 'string' && detail.trim().length > 0) { return detail.trim(); }
      const msg = obj['message'];
      if (typeof msg === 'string' && msg.trim().length > 0) { return msg.trim(); }
    }
    return fallback;
  }

  /** 校验 V3 响应封套并提取 `data` 对象，409 冲突与其他非 2xx 均抛出 `MpApiError`。 */
  private requireApiDataObject(resp: NativeHttpResponse, fallback: string): Record<string, Object> {
    if (resp.status === 409) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, '配置已被其他端修改，请刷新后重试'), 409);
    }
    if (resp.status < 200 || resp.status >= 300) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `${fallback}（HTTP ${resp.status}）`), resp.status);
    }
    const parsed = parseJsonSafe(resp.body);
    const envelope = asRec(parsed);
    if (!envelope || envelope['success'] !== true) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, fallback), resp.status);
    }
    const data = asRec(envelope['data']);
    if (!data) {
      throw new MpApiError(fallback, resp.status);
    }
    return data;
  }

  /** 管理员读取完整存储配置列表（`GET /api/v1/system/setting/Storages`），与普通用户 `fetchStorages()` 隔离。 */
  async fetchAdminStorages(): Promise<MpAdminStorageConfig[]> {
    const raw = await this.fetchRawSettingArray('Storages');
    const out: MpAdminStorageConfig[] = [];
    for (let i = 0; i < raw.length; i++) {
      const r = raw[i];
      const t = strVal(r, 'type');
      if (t.length === 0) { continue; }
      const id = strVal(r, 'id') || t;
      const name = strVal(r, 'name') || t;
      const cfgRec = asRec(r['config']) ?? {};
      out.push({
        id: id,
        type: t,
        name: name,
        config: cfgRec,
        rawConfigJson: JSON.stringify(cfgRec)
      });
    }
    return out;
  }

  /** 读取可新增存储类型目录（`GET /api/v1/storage/catalog`），接口不可用时回退内置 7 类目录。 */
  async fetchStorageCatalog(): Promise<MpStorageCatalogOption[]> {
    const fallback: MpStorageCatalogOption[] = [
      { type: 'local', name: '本地', nameI18n: '本地存储', icon: 'mdi-folder-multiple-outline', remote: false },
      { type: 'alipan', name: '阿里云盘', nameI18n: '阿里云盘', icon: 'mdi-cloud-outline', remote: true },
      { type: 'u115', name: '115网盘', nameI18n: '115网盘', icon: 'mdi-cloud-outline', remote: true },
      { type: 'rclone', name: 'RClone', nameI18n: 'RClone', icon: 'mdi-server-network-outline', remote: true },
      { type: 'alist', name: 'OpenList', nameI18n: 'OpenList', icon: 'mdi-server-network-outline', remote: true },
      { type: 'alistgo', name: 'AList', nameI18n: 'AList', icon: 'mdi-server-network-outline', remote: true },
      { type: 'smb', name: 'SMB网络共享', nameI18n: 'SMB网络共享', icon: 'mdi-folder-network-outline', remote: true }
    ];
    try {
      const resp = await this.get(['storage', 'catalog']);
      if (resp.status !== 200) { return fallback; }
      const arr = unwrapArray(parseJsonSafe(resp.body));
      const out: MpStorageCatalogOption[] = [];
      for (let i = 0; i < arr.length; i++) {
        const rec = asRec(arr[i]);
        const t = strVal(rec, 'type');
        if (t.length === 0) { continue; }
        const name = strVal(rec, 'name') || t;
        out.push({
          type: t,
          name: name,
          nameI18n: strVal(rec, 'name_i18n') || name,
          icon: strVal(rec, 'icon', 'mdi-cloud-outline'),
          remote: boolVal(rec, 'remote', t !== 'local')
        });
      }
      return out.length > 0 ? out : fallback;
    } catch {
      return fallback;
    }
  }

  /** 原子保存存储实例元数据（`POST /api/v1/storage/instances`），严格只序列化 `id`、`type`、`name`，严禁发送 `config`。 */
  async saveStorageInstances(items: MpStorageInstancePayload[]): Promise<MpStorageConfig[]> {
    const cleanItems: Record<string, Object>[] = [];
    for (let i = 0; i < items.length; i++) {
      const entry: Record<string, Object> = {};
      entry['id'] = items[i].id.trim();
      entry['type'] = items[i].type.trim();
      entry['name'] = items[i].name.trim();
      cleanItems.push(entry);
    }
    const resp = await this.postJson(['storage', 'instances'], JSON.stringify(cleanItems));
    if (resp.status < 200 || resp.status >= 300) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `保存存储列表失败（HTTP ${resp.status}）`), resp.status);
    }
    const parsed = parseJsonSafe(resp.body);
    const envelope = asRec(parsed);
    if (!envelope || envelope['success'] !== true) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, '保存存储列表失败'), resp.status);
    }
    const raw = asArr(envelope['data']);
    const out: MpStorageConfig[] = [];
    for (let i = 0; i < raw.length; i++) {
      const rec = asRec(raw[i]);
      const t = strVal(rec, 'type');
      if (t.length === 0) { continue; }
      out.push({
        id: strVal(rec, 'id') || undefined,
        type: t,
        name: strVal(rec, 'name') || t
      });
    }
    return out;
  }

  /** 调用网盘存储统一管理入口（`POST /api/v1/storage/manage`）。 */
  async manageStorage(
    target: string,
    action: string,
    params?: Record<string, Object>
  ): Promise<MpStorageManageResult> {
    const emptyParams: Record<string, Object> = {};
    const bodyObj: Record<string, Object> = {};
    bodyObj['target'] = target;
    bodyObj['action'] = action;
    bodyObj['params'] = params ?? emptyParams;
    const resp = await this.postJson(['storage', 'manage'], JSON.stringify(bodyObj));
    if (resp.status < 200 || resp.status >= 300) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `存储操作失败（HTTP ${resp.status}）`), resp.status);
    }
    const root = asRec(parseJsonSafe(resp.body));
    if (!root) {
      throw new MpApiError('存储操作响应格式无效', resp.status);
    }
    return {
      success: root['success'] === true,
      message: strVal(root, 'message'),
      data: asRec(root['data'])
    };
  }

  /** 查询单个存储实例的容量使用情况。 */
  async fetchStorageUsage(target: string): Promise<MpStorageUsage | null> {
    try {
      const res = await this.manageStorage(target, 'usage');
      if (!res.success || !res.data) { return null; }
      const total = numVal(res.data, 'total', 0);
      const available = numVal(res.data, 'available', 0);
      if (total <= 0) { return null; }
      return { total: total, available: Math.max(0, available) };
    } catch {
      return null;
    }
  }

  // ==================== 新版通知渠道、交互策略与全局通知设置（V3） ====================

  /** 提取能力列表中的字符串。 */
  private parseStringList(v: Object | null | undefined): string[] {
    const arr = asArr(v);
    const out: string[] = [];
    for (let i = 0; i < arr.length; i++) {
      if (typeof arr[i] === 'string') { out.push(arr[i] as string); }
    }
    return out;
  }

  /** 保留平台和规则名称映射。 */
  private parseStringRecord(v: Object | null | undefined): Record<string, string> {
    const rec = asRec(v);
    const out: Record<string, string> = {};
    if (!rec) { return out; }
    const keys = Object.keys(rec);
    for (let i = 0; i < keys.length; i++) {
      const val = rec[keys[i]];
      if (val !== undefined && val !== null) {
        out[keys[i]] = String(val);
      }
    }
    return out;
  }

  /** 按连接分组读取选项列表。 */
  private parseStringListRecord(v: Object | null | undefined): Record<string, string[]> {
    const rec = asRec(v);
    const out: Record<string, string[]> = {};
    if (!rec) { return out; }
    const keys = Object.keys(rec);
    for (let i = 0; i < keys.length; i++) {
      out[keys[i]] = this.parseStringList(rec[keys[i]]);
    }
    return out;
  }

  /** 渠道修订号不得由默认值代替，也不能四舍五入。 */
  private channelRevision(row: Record<string, Object>): number {
    const value = row['revision'];
    if (typeof value !== 'number' || !Number.isSafeInteger(value) || Number(value) < 1) {
      throw new Error('渠道修订号无效');
    }
    return Number(value);
  }

  /** 校验连接身份和开关，避免空值覆盖当前连接。 */
  private requireChannelIdentity(row: Record<string, Object>, connection: boolean): void {
    const fields = connection ? ['id', 'name', 'provider', 'identity_namespace'] : ['connection_id', 'identity_namespace'];
    if (fields.some((key: string) => typeof row[key] !== 'string' || !String(row[key]).trim()) ||
      typeof row['enabled'] !== 'boolean') { throw new Error('渠道标识或状态无效'); }
  }

  /** 每条规则都须可解析，禁止过滤损坏的行后回写。 */
  private channelRows(value: Object, optional: boolean = false): Record<string, Object>[] {
    if (optional && value === undefined) { return []; }
    if (!Array.isArray(value)) { throw new Error('渠道设置列表无效'); }
    const result: Record<string, Object>[] = [];
    for (const item of value as Object[]) {
      const row = asRec(item);
      if (!row) { throw new Error('渠道设置项无效'); }
      result.push(row);
    }
    return result;
  }

  /** 读取共享连接的版本及平台标识。 */
  private parseChannelConnectionInfo(r: Record<string, Object>): MpChannelConnectionInfo {
    this.requireChannelIdentity(r, true);
    return {
      id: strVal(r, 'id'),
      name: strVal(r, 'name'),
      provider: strVal(r, 'provider'),
      mode: strVal(r, 'mode', 'standard'),
      identityNamespace: strVal(r, 'identity_namespace'),
      enabled: boolVal(r, 'enabled', false),
      revision: this.channelRevision(r),
      credentialStatus: strVal(r, 'credential_status', 'ready'),
      inboundTokenConfigured: boolVal(r, 'inbound_token_configured', false),
      canRotateCredential: boolVal(r, 'can_rotate_credential', false)
    };
  }

  /** 可编辑字段不能通过过滤非字符串元素进行修复。 */
  private channelStrings(value: Object, optional: boolean = false): string[] {
    if (optional && value === undefined) { return []; }
    if (!Array.isArray(value) || (value as Object[]).some((item: Object) => typeof item !== 'string')) {
      throw new Error('渠道选项格式无效');
    }
    return (value as string[]).slice();
  }

  /** 防止损坏的目标在保存时变为默认收件人。 */
  private channelKind(row: Record<string, Object>): string {
    if (typeof row['kind'] !== 'string' || !String(row['kind']).trim()) { throw new Error('渠道规则类型无效'); }
    return String(row['kind']);
  }

  /** 还原投递规则中的多选范围和旧版单选值。 */
  private parseNotificationRule(r: Record<string, Object>): MpNotificationRule {
    const window = r['send_time'];
    const sendTime = window === undefined || window === null ? null : this.checkedWindow(window);
    if (sendTime && (sendTime.start.length !== 5 || sendTime.end.length !== 5)) { throw new Error('投递时段无效'); }
    const rawAud = r['audiences'];
    const audience = strVal(r, 'audience', 'any');
    let audiences: string[] = [];
    if (rawAud !== undefined && rawAud !== null) {
      audiences = this.channelStrings(rawAud);
    } else if (audience !== 'any' && audience.length > 0) {
      audiences = [audience];
    }
    const targetStr = strVal(r, 'target');
    const threadStr = strVal(r, 'thread_id');
    const ownerStr = strVal(r, 'owner_identity');
    return {
      name: strVal(r, 'name'),
      sendTime: sendTime,
      messageTypes: this.channelStrings(r['message_types']),
      enabled: boolVal(r, 'enabled', true),
      audience: audience,
      audiences: audiences,
      kind: this.channelKind(r),
      target: targetStr.length > 0 ? targetStr : null,
      threadId: threadStr.length > 0 ? threadStr : null,
      fallbackOnly: boolVal(r, 'fallback_only', false),
      legacyUsernames: this.channelStrings(r['legacy_usernames'], true),
      ownerIdentity: ownerStr.length > 0 ? ownerStr : null
    };
  }

  /** 提交当前投递目标和完整可选字段。 */
  private serializeNotificationRule(rule: MpNotificationRule): Record<string, Object | null> {
    const out: Record<string, Object | null> = {};
    out['name'] = rule.name.trim();
    if (rule.sendTime !== null) {
      const st: Record<string, Object> = {};
      st['start'] = rule.sendTime.start;
      st['end'] = rule.sendTime.end;
      out['send_time'] = st;
    } else {
      out['send_time'] = null;
    }
    out['message_types'] = rule.messageTypes.slice();
    out['enabled'] = rule.enabled;
    const audiences = rule.audiences.slice();
    out['audiences'] = audiences;
    out['audience'] = audiences.length === 1 ? audiences[0] : 'any';
    out['kind'] = rule.kind;
    out['target'] = rule.target !== null && rule.target.trim().length > 0 ? rule.target.trim() : null;
    out['thread_id'] = rule.threadId !== null && rule.threadId.trim().length > 0 ? rule.threadId.trim() : null;
    out['fallback_only'] = rule.fallbackOnly;
    out['legacy_usernames'] = rule.legacyUsernames.slice();
    out['owner_identity'] = rule.ownerIdentity !== null && rule.ownerIdentity.trim().length > 0 ? rule.ownerIdentity.trim() : null;
    return out;
  }

  /** 区分未启用独立规则与空规则列表。 */
  private parseNotificationRoute(r: Record<string, Object>): MpNotificationRoute {
    this.requireChannelIdentity(r, false);
    const rules = r['rules'] === undefined || r['rules'] === null ? null : this.channelRows(r['rules'])
      .map((row: Record<string, Object>) => this.parseNotificationRule(row));
    return {
      connectionId: strVal(r, 'connection_id'),
      identityNamespace: strVal(r, 'identity_namespace'),
      enabled: boolVal(r, 'enabled', false),
      messageTypes: this.channelStrings(r['message_types'], true),
      rules: rules,
      revision: this.channelRevision(r)
    };
  }

  /** 解析自动下载匹配条件。 */
  private parseInteractionMatch(r: Record<string, Object>): MpInteractionMatch {
    const targetStr = strVal(r, 'target');
    return {
      name: strVal(r, 'name'),
      kind: this.channelKind(r),
      target: targetStr.length > 0 ? targetStr : null,
      enabled: boolVal(r, 'enabled', true)
    };
  }

  /** 读取准入规则与授权范围。 */
  private parseAdmissionRule(r: Record<string, Object>): MpAdmissionRule {
    const targetStr = strVal(r, 'target');
    return {
      name: strVal(r, 'name'),
      kind: this.channelKind(r),
      target: targetStr.length > 0 ? targetStr : null,
      enabled: boolVal(r, 'enabled', true),
      scopes: this.channelStrings(r['scopes'])
    };
  }

  /** 校验交互配置及其所属连接。 */
  private parseInteractionPolicy(r: Record<string, Object>): MpInteractionPolicy {
    this.requireChannelIdentity(r, false);
    const admissionRules = this.channelRows(r['admission_rules'], true)
      .map((row: Record<string, Object>) => this.parseAdmissionRule(row));
    const autoDownloadRules = this.channelRows(r['auto_download_rules'], true)
      .map((row: Record<string, Object>) => this.parseInteractionMatch(row));
    return {
      connectionId: strVal(r, 'connection_id'),
      identityNamespace: strVal(r, 'identity_namespace'),
      enabled: boolVal(r, 'enabled', false),
      platformOptions: asRec(r['platform_options']) ?? {},
      admission: strVal(r, 'admission', 'manual'),
      admissionRules: admissionRules,
      autoDownload: strVal(r, 'auto_download', 'off'),
      autoDownloadRules: autoDownloadRules,
      revision: this.channelRevision(r)
    };
  }

  /** 读取平台向编辑器声明的能力。 */
  private parseChannelCapabilities(r: Record<string, Object>): MpChannelPlatformCapabilities {
    const form = strVal(r, 'interaction_form');
    return {
      ruleKinds: this.parseStringList(r['rule_kinds']),
      targetKinds: this.parseStringList(r['target_kinds']),
      accountTargets: boolVal(r, 'account_targets', false),
      legacyUsernames: boolVal(r, 'legacy_usernames', false),
      threadId: boolVal(r, 'thread_id', false),
      ruleLabels: this.parseStringRecord(r['rule_labels']),
      targetLabels: this.parseStringRecord(r['target_labels']),
      interactionForm: form.length > 0 ? form : null,
      inboundToken: boolVal(r, 'inbound_token', false),
      loginManagement: boolVal(r, 'login_management', false),
      credentialLabel: strVal(r, 'credential_label', 'channelSettings.newCredential'),
      credentialAction: strVal(r, 'credential_action', 'channelSettings.rotateCredential')
    };
  }

  /** 读取新版通知与机器人交互渠道设置聚合视图（`GET /api/v1/notification/channels`）。 */
  async fetchChannelSettings(): Promise<MpChannelSettings> {
    const resp = await this.get(['notification', 'channels']);
    const data = this.requireApiDataObject(resp, '读取通知渠道设置失败');
    const connections = this.channelRows(data['connections'])
      .map((row: Record<string, Object>) => this.parseChannelConnectionInfo(row));
    const notifications = this.channelRows(data['notifications'])
      .map((row: Record<string, Object>) => this.parseNotificationRoute(row));
    const interactions = this.channelRows(data['interactions'])
      .map((row: Record<string, Object>) => this.parseInteractionPolicy(row));
    const owners = new Map<string, string>();
    for (const item of connections) { owners.set(item.id, item.identityNamespace); }
    if (owners.size !== connections.length ||
      new Set(notifications.map((item: MpNotificationRoute) => item.connectionId)).size !== notifications.length ||
      new Set(interactions.map((item: MpInteractionPolicy) => item.connectionId)).size !== interactions.length ||
      notifications.some((item: MpNotificationRoute) => owners.get(item.connectionId) !== item.identityNamespace) ||
      interactions.some((item: MpInteractionPolicy) => owners.get(item.connectionId) !== item.identityNamespace)) {
      throw new Error('渠道标识重复或与连接不匹配');
    }
    const capRec = asRec(data['capabilities']) ?? {};
    const capabilities: Record<string, MpChannelPlatformCapabilities> = {};
    const capKeys = Object.keys(capRec);
    for (let i = 0; i < capKeys.length; i++) {
      const item = asRec(capRec[capKeys[i]]);
      if (item) { capabilities[capKeys[i]] = this.parseChannelCapabilities(item); }
    }
    return {
      connections: connections,
      notifications: notifications,
      interactions: interactions,
      notificationTargetKinds: this.parseStringListRecord(data['notification_target_kinds']),
      admissionModes: this.parseStringListRecord(data['admission_modes']),
      ruleKinds: this.parseStringListRecord(data['rule_kinds']),
      orders: this.parseStringListRecord(data['orders']),
      providers: this.parseStringRecord(data['providers']),
      capabilities: capabilities,
      canEditProviderConfig: boolVal(data, 'can_edit_provider_config', true),
      canDeleteConnections: boolVal(data, 'can_delete_connections', true)
    };
  }

  /** 读取投递规则可选本地账号列表（`GET /api/v1/notification/channels/notification-accounts`）。 */
  async fetchNotificationRuleAccounts(): Promise<MpNotificationRuleAccount[]> {
    const resp = await this.get(['notification', 'channels', 'notification-accounts']);
    if (resp.status < 200 || resp.status >= 300) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `读取可选账号失败（HTTP ${resp.status}）`), resp.status);
    }
    const parsed = parseJsonSafe(resp.body);
    const envelope = asRec(parsed);
    const raw = envelope && Array.isArray(envelope['data']) ? asArr(envelope['data']) : unwrapArray(parsed);
    const out: MpNotificationRuleAccount[] = [];
    for (let i = 0; i < raw.length; i++) {
      const rec = asRec(raw[i]);
      if (!rec) { continue; }
      const identity = strVal(rec, 'identity');
      if (identity.length === 0) { continue; }
      out.push({ identity: identity, name: strVal(rec, 'name') || identity });
    }
    return out;
  }

  /** 创建新的共享渠道连接（`POST /api/v1/notification/channels/connections`）。 */
  async createChannelConnection(
    name: string,
    provider: string,
    providerConfig: Record<string, Object>
  ): Promise<MpChannelConnectionInfo> {
    const payload: Record<string, Object> = {};
    payload['name'] = name.trim();
    payload['provider'] = provider.trim();
    payload['provider_config'] = providerConfig;
    const resp = await this.postJson(['notification', 'channels', 'connections'], JSON.stringify(payload));
    const data = this.requireApiDataObject(resp, '创建通知渠道连接失败');
    return this.parseChannelConnectionInfo(data);
  }

  /** 读取已有连接的非敏感表单值与可编辑字段白名单（`GET /api/v1/notification/channels/{id}/connection`）。 */
  async fetchChannelConnectionForm(connectionId: string): Promise<MpChannelConnectionForm> {
    const resp = await this.get(['notification', 'channels', connectionId, 'connection']);
    const data = this.requireApiDataObject(resp, '读取连接配置表单失败');
    const values = asRec(data['values']);
    const editable = this.parseStringList(data['editable_fields']);
    if (!values || !Array.isArray(data['editable_fields']) || editable.length !== asArr(data['editable_fields']).length) {
      throw new Error('渠道可编辑字段无效');
    }
    return {
      revision: this.channelRevision(data),
      values: values,
      editableFields: editable
    };
  }

  /** 更新共享渠道连接名称、总开关及允许修改的平台配置（`PUT /api/v1/notification/channels/{id}/connection`）。 */
  async updateChannelConnection(
    connectionId: string,
    payload: MpChannelConnectionEditPayload
  ): Promise<MpChannelConnectionInfo> {
    const body: Record<string, Object> = {};
    body['name'] = payload.name.trim();
    body['enabled'] = payload.enabled;
    body['expected_revision'] = payload.expectedRevision;
    if (payload.providerConfig !== undefined) {
      body['provider_config'] = payload.providerConfig;
    }
    if (payload.inboundToken !== undefined && payload.inboundToken.trim().length > 0) {
      body['inbound_token'] = payload.inboundToken.trim();
    }
    const resp = await this.putJson(['notification', 'channels', connectionId, 'connection'], JSON.stringify(body));
    const data = this.requireApiDataObject(resp, '更新连接配置失败');
    return this.parseChannelConnectionInfo(data);
  }

  /** 核验并轮换共享连接凭据（`PUT /api/v1/notification/channels/{id}/credential`），保留 `verification_required` 状态。 */
  async rotateChannelCredential(
    connectionId: string,
    secret: string,
    expectedRevision: number
  ): Promise<MpChannelCredentialRotateResult> {
    const body: Record<string, Object> = {};
    body['secret'] = secret.trim();
    body['expected_revision'] = expectedRevision;
    const resp = await this.putJson(['notification', 'channels', connectionId, 'credential'], JSON.stringify(body));
    if (resp.status === 409) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, '连接配置已被修改，请刷新后重试'), 409);
    }
    if (resp.status < 200 || resp.status >= 300) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `凭据轮换失败（HTTP ${resp.status}）`), resp.status);
    }
    const root = asRec(parseJsonSafe(resp.body));
    if (!root) {
      throw new MpApiError('凭据轮换响应格式无效', resp.status);
    }
    const dataRec = asRec(root['data']);
    return {
      success: root['success'] === true,
      message: strVal(root, 'message'),
      connection: dataRec ? this.parseChannelConnectionInfo(dataRec) : null
    };
  }

  /** 读取删除共享连接前的成员与任务引用数量（`GET /api/v1/notification/channels/{id}/references`）。 */
  async fetchChannelConnectionReferences(connectionId: string): Promise<MpChannelConnectionReferences> {
    const resp = await this.get(['notification', 'channels', connectionId, 'references']);
    const data = this.requireApiDataObject(resp, '读取连接引用信息失败');
    return {
      memberCount: Math.max(0, Math.round(numVal(data, 'member_count', 0))),
      taskCount: Math.max(0, Math.round(numVal(data, 'task_count', 0)))
    };
  }

  /** 按三资源版本删除共享连接（`DELETE /api/v1/notification/channels/{id}/connection`）。 */
  async deleteChannelConnection(
    connectionId: string,
    expectedRevision: number,
    notificationRevision: number | null,
    interactionRevision: number | null
  ): Promise<MpChannelConnectionInfo | null> {
    const body: Record<string, Object | null> = {};
    body['expected_revision'] = expectedRevision;
    body['notification_revision'] = notificationRevision;
    body['interaction_revision'] = interactionRevision;
    const resp = await this.deleteReq(['notification', 'channels', connectionId, 'connection'], {}, false, JSON.stringify(body));
    const data = this.requireApiDataObject(resp, '删除通知渠道连接失败');
    return this.parseChannelConnectionInfo(data);
  }

  /** 更新通知投递路由设置（`PUT /api/v1/notification/channels/{id}/notification`）。 */
  async updateNotificationRoute(
    connectionId: string,
    payload: MpNotificationRouteEditPayload
  ): Promise<MpNotificationRoute> {
    const body: Record<string, Object> = {};
    body['enabled'] = payload.enabled;
    body['expected_revision'] = payload.expectedRevision;
    if (payload.rules !== undefined) {
      const serialized: Record<string, Object | null>[] = [];
      for (let i = 0; i < payload.rules.length; i++) {
        serialized.push(this.serializeNotificationRule(payload.rules[i]));
      }
      body['rules'] = serialized;
    } else if (payload.messageTypes !== undefined) {
      body['message_types'] = payload.messageTypes.slice();
    }
    const resp = await this.putJson(['notification', 'channels', connectionId, 'notification'], JSON.stringify(body));
    const data = this.requireApiDataObject(resp, '保存通知投递设置失败');
    return this.parseNotificationRoute(data);
  }

  /** 更新机器人交互策略设置（`PUT /api/v1/notification/channels/{id}/interaction`）。 */
  async updateInteractionPolicy(
    connectionId: string,
    payload: MpInteractionPolicyEditPayload
  ): Promise<MpInteractionPolicy> {
    const body: Record<string, Object> = {};
    body['enabled'] = payload.enabled;
    body['expected_revision'] = payload.expectedRevision;
    if (payload.platformOptions !== undefined) {
      body['platform_options'] = payload.platformOptions;
    }
    if (payload.admission !== undefined) {
      body['admission'] = payload.admission;
    }
    if (payload.admissionRules !== undefined) {
      const serializedAdm: Record<string, Object | null>[] = [];
      for (let i = 0; i < payload.admissionRules.length; i++) {
        const r = payload.admissionRules[i];
        const entry: Record<string, Object | null> = {};
        entry['name'] = r.name.trim();
        entry['kind'] = r.kind;
        entry['target'] = r.kind === 'private' ? null : (r.target !== null && r.target.trim().length > 0 ? r.target.trim() : null);
        entry['enabled'] = r.enabled;
        entry['scopes'] = r.scopes.slice();
        serializedAdm.push(entry);
      }
      body['admission_rules'] = serializedAdm;
    }
    if (payload.autoDownload !== undefined) {
      body['auto_download'] = payload.autoDownload;
    }
    if (payload.autoDownloadRules !== undefined) {
      const serializedDl: Record<string, Object | null>[] = [];
      for (let i = 0; i < payload.autoDownloadRules.length; i++) {
        const r = payload.autoDownloadRules[i];
        const entry: Record<string, Object | null> = {};
        entry['name'] = r.name.trim();
        entry['kind'] = r.kind;
        entry['target'] = r.kind === 'private' ? null : (r.target !== null && r.target.trim().length > 0 ? r.target.trim() : null);
        entry['enabled'] = r.enabled;
        serializedDl.push(entry);
      }
      body['auto_download_rules'] = serializedDl;
    }
    const resp = await this.putJson(['notification', 'channels', connectionId, 'interaction'], JSON.stringify(body));
    const data = this.requireApiDataObject(resp, '保存交互管理设置失败');
    return this.parseInteractionPolicy(data);
  }

  /** 保存渠道卡片排序（`PUT /api/v1/notification/channels/order/{feature}`）。 */
  async reorderChannelCards(feature: string, order: string[], expectedOrder: string[]): Promise<string[]> {
    const body: Record<string, Object> = {};
    body['order'] = order.slice();
    body['expected_order'] = expectedOrder.slice();
    const resp = await this.putJson(['notification', 'channels', 'order', feature], JSON.stringify(body));
    if (resp.status === 409) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, '排序已被其他端修改，请刷新后重试'), 409);
    }
    if (resp.status < 200 || resp.status >= 300) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `保存排序失败（HTTP ${resp.status}）`), resp.status);
    }
    const parsed = parseJsonSafe(resp.body);
    const envelope = asRec(parsed);
    if (!envelope || envelope['success'] !== true) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, '保存排序失败'), resp.status);
    }
    return this.parseStringList(envelope['data']);
  }

  /** 调用通知渠道统一管理入口（`POST /api/v1/notification/manage`，如微信客服二维码登录管理）。 */
  async manageNotificationChannel(
    target: string,
    action: string,
    params?: Record<string, Object>
  ): Promise<MpChannelManageResult> {
    const emptyParams: Record<string, Object> = {};
    const body: Record<string, Object> = {};
    body['target'] = target;
    body['action'] = action;
    body['params'] = params ?? emptyParams;
    const resp = await this.postJson(['notification', 'manage'], JSON.stringify(body));
    if (resp.status < 200 || resp.status >= 300) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `渠道管理操作失败（HTTP ${resp.status}）`), resp.status);
    }
    const root = asRec(parseJsonSafe(resp.body));
    if (!root) {
      throw new MpApiError('渠道管理响应格式无效', resp.status);
    }
    return {
      success: root['success'] === true,
      message: strVal(root, 'message'),
      data: asRec(root['data'])
    };
  }

  /** 轮换 AppPush 通知实例凭据（`POST /api/v1/notification/app/instance`）。 */
  async rotateAppPushInstance(source: string): Promise<MpChannelManageResult> {
    const body: Record<string, Object> = {};
    body['source'] = source;
    const resp = await this.postJson(['notification', 'app', 'instance'], JSON.stringify(body));
    if (resp.status < 200 || resp.status >= 300) {
      throw new MpApiError(this.extractApiErrorMessage(resp.body, `轮换实例凭据失败（HTTP ${resp.status}）`), resp.status);
    }
    const root = asRec(parseJsonSafe(resp.body));
    if (!root) {
      throw new MpApiError('轮换实例凭据响应格式无效', resp.status);
    }
    return {
      success: root['success'] === true,
      message: strVal(root, 'message'),
      data: asRec(root['data'])
    };
  }

  /** 读取全局通知消息范围开关（`GET /api/v1/system/setting/NotificationSwitchs`）。 */
  async fetchNotificationSwitches(): Promise<MpNotificationSwitchItem[]> {
    const value = await this.fetchSystemSettingValue('NotificationSwitchs');
    if (value === null) { return []; }
    if (!Array.isArray(value)) { throw new Error('NotificationSwitchs 配置不是数组'); }
    const out: MpNotificationSwitchItem[] = [];
    const seen = new Set<string>();
    for (const item of value as Object[]) {
      const rec = asRec(item);
      if (!rec || typeof rec['type'] !== 'string' || !String(rec['type']).trim() || seen.has(String(rec['type'])) ||
        (rec['action'] !== undefined && rec['action'] !== null && typeof rec['action'] !== 'string') ||
        (rec['missing_user'] !== undefined && rec['missing_user'] !== 'skip' && rec['missing_user'] !== 'admin')) {
        throw new Error('通知范围配置无效');
      }
      const type = String(rec['type']);
      seen.add(type);
      out.push({ type: type, action: rec['action'] === undefined ? 'all' : String(rec['action'] ?? '') || 'admin',
        missingUser: String(rec['missing_user'] ?? 'admin') });
    }
    return out;
  }

  /** 保存全局通知消息范围开关（`POST /api/v1/system/setting/NotificationSwitchs`）。 */
  async saveNotificationSwitches(items: MpNotificationSwitchItem[]): Promise<boolean> {
    const payload: Record<string, Object>[] = [];
    for (let i = 0; i < items.length; i++) {
      const entry: Record<string, Object> = {};
      entry['type'] = items[i].type;
      entry['action'] = items[i].action;
      entry['missing_user'] = items[i].missingUser || 'admin';
      payload.push(entry);
    }
    const resp = await this.postJson(['system', 'setting', 'NotificationSwitchs'], JSON.stringify(payload));
    return this.settingsWriteSucceeded(resp);
  }

  /** 验证完整时段，不截断旧数据中的秒值。 */
  private checkedWindow(value: Object): MpNotificationSendTime {
    const rec = asRec(value);
    const valid = /^(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?$/;
    if (!rec || typeof rec['start'] !== 'string' || typeof rec['end'] !== 'string' ||
      !valid.test(String(rec['start'])) || !valid.test(String(rec['end']))) { throw new Error('发送时间配置无效'); }
    return { start: String(rec['start']), end: String(rec['end']) };
  }

  /** 读取单个或多个时段，未设置和空列表表示全天。 */
  async fetchNotificationSchedule(): Promise<MpNotificationSendTime[]> {
    const value = await this.fetchSystemSettingValue('NotificationSendTime');
    if (value === null || (Array.isArray(value) && value.length === 0)) { return [{ start: '00:00', end: '23:59' }]; }
    const windows: Object[] = Array.isArray(value) ? value as Object[] : [value];
    return windows.map((item: Object) => this.checkedWindow(item));
  }

  /** 读取当前实例地址（只读）。 */
  currentServerUrl(): string {
    return this.baseUrl;
  }

  /** 读取当前登录用户名（只读）。 */
  currentUserName(): string {
    return this.userName;
  }

  /** 读取当前登录用户数值 ID（来源 JWT `sub`，缺失返回 0）。 */
  currentUserId(): number {
    const raw = this.agentAccountID();
    if (!raw) { return 0; }
    const parsed = Number(raw);
    return Number.isFinite(parsed) && parsed > 0 ? Math.trunc(parsed) : 0;
  }

  /** 读取当前登录用户等级（只读）。 */
  currentUserLevel(): number {
    return this.userLevel;
  }

  /** 读取当前登录用户是否为管理员（只读）。 */
  currentIsSuperuser(): boolean {
    return this.isSuperuser;
  }

  /** 读取当前登录用户权限状态快照（只读）。 */
  currentPermissionState(): HarmonyPermissionState {
    return this.permissionState;
  }

  /** 读取结构化集数定位规则表（系统配置 `EpisodeFormatRuleTable`）。 */
  async fetchEpisodeFormatRules(): Promise<MpEpisodeFormatRule[]> {
    try {
      const rows = await this.fetchRawSettingArray('EpisodeFormatRuleTable');
      const out: MpEpisodeFormatRule[] = [];
      for (let i = 0; i < rows.length; i++) {
        const r = rows[i];
        const name = strVal(r, 'name').trim();
        const pattern = strVal(r, 'pattern').trim();
        if (name.length === 0 && pattern.length === 0) { continue; }
        const minMb = numVal(r, 'min_file_size_mb', numVal(r, 'minFileSizeMb', 0));
        out.push({
          name: name || `规则 ${i + 1}`,
          enabled: boolVal(r, 'enabled', true),
          order: numVal(r, 'order', i),
          pattern: pattern,
          minFileSizeMb: Math.max(0, Math.trunc(minMb))
        });
      }
      out.sort((a: MpEpisodeFormatRule, b: MpEpisodeFormatRule) => a.order - b.order);
      return out;
    } catch {
      return [];
    }
  }

  /** 保存结构化集数定位规则表（系统配置 `EpisodeFormatRuleTable`）。 */
  async saveEpisodeFormatRules(rules: MpEpisodeFormatRule[]): Promise<boolean> {
    const payload: Record<string, Object>[] = [];
    for (let i = 0; i < rules.length; i++) {
      const rule = rules[i];
      const item: Record<string, Object> = {};
      item['name'] = rule.name.trim();
      item['enabled'] = rule.enabled;
      item['order'] = i;
      item['pattern'] = rule.pattern.trim();
      item['min_file_size_mb'] = Math.max(0, Math.trunc(rule.minFileSizeMb));
      payload.push(item);
    }
    return this.saveRawSettingArray('EpisodeFormatRuleTable', payload);
  }

  /** 拉取实时系统运行监控指标（CPU / 内存 / 网络上下行）。 */
  async fetchSystemMonitorMetrics(): Promise<MpSystemMonitorMetrics> {
    const out: MpSystemMonitorMetrics = {
      cpuPercent: 0,
      memoryUsedBytes: 0,
      memoryTotalBytes: 0,
      memoryPercent: 0,
      networkUpBytesPerSec: 0,
      networkDownBytesPerSec: 0
    };
    const results = await Promise.all([
      this.get(['dashboard', 'cpu']),
      this.get(['dashboard', 'memory']),
      this.get(['dashboard', 'network'])
    ]);
    if (results[0].status === 200) {
      const cpuVal = parseJsonSafe(results[0].body);
      if (typeof cpuVal === 'number' && Number.isFinite(cpuVal)) {
        out.cpuPercent = Math.max(0, Math.min(100, cpuVal));
      } else {
        const cpuRec = unwrapObject(cpuVal);
        if (cpuRec) {
          out.cpuPercent = Math.max(0, Math.min(100, numVal(cpuRec, 'usage', numVal(cpuRec, 'cpu', 0))));
        } else {
          const parsedCpu = Number((results[0].body ?? '').trim());
          if (Number.isFinite(parsedCpu)) {
            out.cpuPercent = Math.max(0, Math.min(100, parsedCpu));
          }
        }
      }
    }
    if (results[1].status === 200) {
      const memParsed = parseJsonSafe(results[1].body);
      if (Array.isArray(memParsed) && (memParsed as Object[]).length >= 2) {
        const mArr = memParsed as Object[];
        out.memoryUsedBytes = Number(mArr[0]) || 0;
        out.memoryPercent = Number(mArr[1]) || 0;
      } else {
        const memObj = unwrapObject(memParsed);
        if (memObj) {
          out.memoryUsedBytes = numVal(memObj, 'used', numVal(memObj, 'memory_used', 0));
          out.memoryTotalBytes = numVal(memObj, 'total', numVal(memObj, 'memory_total', 0));
          out.memoryPercent = numVal(
            memObj,
            'usage',
            out.memoryTotalBytes > 0 ? (out.memoryUsedBytes / out.memoryTotalBytes) * 100 : 0
          );
        }
      }
    }
    if (results[2].status === 200) {
      const netParsed = parseJsonSafe(results[2].body);
      const netArr = Array.isArray(netParsed) ? (netParsed as Object[]) : unwrapArray(netParsed);
      if (netArr.length >= 2) {
        out.networkUpBytesPerSec = Math.max(0, Number(netArr[0]) || 0);
        out.networkDownBytesPerSec = Math.max(0, Number(netArr[1]) || 0);
      }
    }
    return out;
  }

  /** 拉取待执行与运行中的整理队列任务列表（`GET /api/v1/transfer/queue`）。 */
  async fetchTransferQueue(): Promise<MpTransferQueueItem[]> {
    const resp = await this.get(['transfer', 'queue']);
    if (resp.status !== 200) { return []; }
    const jobs = unwrapArray(parseJsonSafe(resp.body));
    const out: MpTransferQueueItem[] = [];
    for (let i = 0; i < jobs.length; i++) {
      const job = asRec(jobs[i]);
      if (!job) { continue; }
      const media = asRec(job['media']);
      const mediaTitle = media ? (strVal(media, 'title') || strVal(media, 'cn_name') || strVal(media, 'en_name')) : '';
      const season = numVal(job, 'season', -1);
      const tasks = asArr(job['tasks']);
      for (let j = 0; j < tasks.length; j++) {
        const task = asRec(tasks[j]);
        if (!task) { continue; }
        const fileItem = asRec(task['fileitem']);
        const filePath = fileItem ? strVal(fileItem, 'path') : '';
        const fileName = fileItem ? (strVal(fileItem, 'name') || filePath.split('/').pop() || '') : '';
        const storage = fileItem ? (strVal(fileItem, 'storage') || 'local') : 'local';
        const fileType = fileItem ? (strVal(fileItem, 'type') || 'file') : 'file';
        const fileSize = fileItem ? numVal(fileItem, 'size', 0) : 0;
        let rawJson = '';
        if (fileItem) {
          try { rawJson = JSON.stringify(fileItem); } catch { rawJson = ''; }
        }
        out.push({
          mediaTitle: mediaTitle || fileName || '待整理任务',
          season: season,
          fileName: fileName || filePath,
          filePath: filePath,
          storage: storage,
          fileType: fileType,
          fileSize: fileSize,
          state: strVal(task, 'state') || 'waiting',
          downloader: strVal(task, 'downloader'),
          downloadHash: strVal(task, 'download_hash'),
          rawFileItemJson: rawJson
        });
      }
    }
    return out;
  }

  /** 从整理队列移除指定任务（`DELETE /api/v1/transfer/queue`）。 */
  async removeTransferQueueItem(item: MpTransferQueueItem): Promise<MpOperationOutcome> {
    let body = item.rawFileItemJson;
    if (!body) {
      const payload: Record<string, Object> = {};
      payload['storage'] = item.storage || 'local';
      payload['type'] = item.fileType || 'file';
      payload['name'] = item.fileName;
      payload['path'] = item.filePath;
      if (item.fileSize > 0) { payload['size'] = item.fileSize; }
      body = JSON.stringify(payload);
    }
    const resp = await this.deleteReq(['transfer', 'queue'], {}, false, body);
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = rec && rec['success'] !== undefined
      ? boolVal(rec, 'success', false)
      : (resp.status >= 200 && resp.status < 300);
    return {
      ok: ok,
      message: strVal(rec, 'message') || (ok ? '已从整理队列移除' : '移除队列任务失败')
    };
  }

  /** 清空全部待执行整理队列任务（`DELETE /api/v1/transfer/queue/all`）。 */
  async clearTransferQueue(): Promise<MpOperationOutcome> {
    const resp = await this.deleteReq(['transfer', 'queue', 'all']);
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = rec && rec['success'] !== undefined
      ? boolVal(rec, 'success', false)
      : (resp.status >= 200 && resp.status < 300);
    return {
      ok: ok,
      message: strVal(rec, 'message') || (ok ? '已清空整理队列' : '清空整理队列失败')
    };
  }

  /** 创建插件分身（`POST /api/v1/plugin/clone/{pluginId}`）。 */
  async clonePlugin(
    pluginId: string,
    suffix: string = '',
    name: string = '',
    description: string = ''
  ): Promise<MpOperationOutcome> {
    const cleanId = pluginId.trim();
    if (!cleanId) { return { ok: false, message: '插件标识为空' }; }
    const payload: Record<string, Object> = {};
    if (suffix.trim().length > 0) { payload['suffix'] = suffix.trim(); }
    if (name.trim().length > 0) { payload['name'] = name.trim(); }
    if (description.trim().length > 0) { payload['description'] = description.trim(); }
    const resp = await this.postJson(['plugin', 'clone', cleanId], JSON.stringify(payload));
    const rec = asRec(parseJsonSafe(resp.body));
    const ok = rec && rec['success'] !== undefined
      ? boolVal(rec, 'success', false)
      : (resp.status >= 200 && resp.status < 300);
    const dataRec = rec ? asRec(rec['data']) : null;
    const instanceId = dataRec ? strVal(dataRec, 'instance_id') : '';
    const msg = strVal(rec, 'message') || (ok ? (instanceId ? `已创建分身 ${instanceId}` : '插件分身创建成功') : '创建插件分身失败');
    return { ok: ok, message: msg };
  }

  /** 拉取插件更新说明与历史版本（`GET /api/v1/plugin/history/{pluginId}` 与 `releases/{pluginId}`）。 */
  async fetchPluginVersionHistory(pluginId: string, repoUrl: string = ''): Promise<MpPluginVersionHistoryItem[]> {
    const cleanId = pluginId.trim();
    if (!cleanId) { return []; }
    const out: MpPluginVersionHistoryItem[] = [];
    const seen = new Set<string>();
    try {
      const q: Record<string, string> = {};
      if (repoUrl.trim().length > 0) { q['repo_url'] = repoUrl.trim(); }
      const pair = await Promise.all([
        this.get(['plugin', 'history', cleanId], { 'force': 'false' }),
        this.get(['plugin', 'releases', cleanId], q)
      ]);
      const histResp = pair[0];
      const relResp = pair[1];
      if (relResp.status === 200) {
        const relRoot = unwrapObject(parseJsonSafe(relResp.body));
        const items = relRoot ? asArr(relRoot['items']) : [];
        for (let i = 0; i < items.length; i++) {
          const r = asRec(items[i]);
          if (!r) { continue; }
          const ver = strVal(r, 'version') || strVal(r, 'tag_name');
          if (!ver || seen.has(ver)) { continue; }
          seen.add(ver);
          out.push({
            version: ver,
            description: strVal(r, 'body') || strVal(r, 'description') || strVal(r, 'name'),
            date: strVal(r, 'published_at') || strVal(r, 'created_at'),
            prerelease: boolVal(r, 'prerelease', false)
          });
        }
      }
      if (histResp.status === 200) {
        const histRoot = unwrapObject(parseJsonSafe(histResp.body));
        const histMap = histRoot ? asRec(histRoot['history']) : null;
        if (histMap) {
          const versions = Object.keys(histMap);
          for (let i = 0; i < versions.length; i++) {
            const ver = versions[i];
            if (!ver || seen.has(ver)) { continue; }
            seen.add(ver);
            out.push({
              version: ver,
              description: String(histMap[ver] ?? ''),
              date: '',
              prerelease: false
            });
          }
        }
      }
    } catch {
      // ignore network failure
    }
    return out;
  }

  /** 拉取插件注册的运行能力（命令 / 动作 / 定时服务，对应 `GET /api/v1/plugin/runtime/capabilities`）。 */
  async fetchPluginCapabilities(pluginId: string): Promise<MpPluginCapabilityEntry[]> {
    const cleanId = pluginId.trim();
    if (!cleanId) { return []; }
    const out: MpPluginCapabilityEntry[] = [];
    try {
      const resp = await this.get(['plugin', 'runtime', 'capabilities'], { 'plugin_id': cleanId });
      if (resp.status !== 200) { return []; }
      const root = asRec(parseJsonSafe(resp.body));
      const data = (root ? asRec(root['data']) : null) ?? root;
      if (!data) { return []; }
      const commands = asArr(data['commands']);
      for (let i = 0; i < commands.length; i++) {
        const c = asRec(commands[i]);
        if (!c) { continue; }
        out.push({
          kind: 'command',
          id: strVal(c, 'cmd'),
          name: strVal(c, 'cmd'),
          detail: strVal(c, 'desc')
        });
      }
      const actionGroups = asArr(data['actions']);
      for (let i = 0; i < actionGroups.length; i++) {
        const g = asRec(actionGroups[i]);
        const acts = g ? asArr(g['actions']) : [];
        for (let j = 0; j < acts.length; j++) {
          const a = asRec(acts[j]);
          if (!a) { continue; }
          out.push({
            kind: 'action',
            id: strVal(a, 'id'),
            name: strVal(a, 'name') || strVal(a, 'id'),
            detail: strVal(a, 'id')
          });
        }
      }
      const services = asArr(data['services']);
      for (let i = 0; i < services.length; i++) {
        const s = asRec(services[i]);
        if (!s) { continue; }
        out.push({
          kind: 'service',
          id: strVal(s, 'id'),
          name: strVal(s, 'name') || strVal(s, 'id'),
          detail: strVal(s, 'trigger')
        });
      }
    } catch {
      // ignore
    }
    return out;
  }

  /** 拉取插件持久化数据诊断摘要（`GET /api/v1/plugin/runtime/{pluginId}/data/summary`）。 */
  async fetchPluginDataSummary(pluginId: string): Promise<MpPluginDataSummary | null> {
    const cleanId = pluginId.trim();
    if (!cleanId) { return null; }
    try {
      const resp = await this.get(['plugin', 'runtime', cleanId, 'data', 'summary']);
      if (resp.status !== 200) { return null; }
      const root = asRec(parseJsonSafe(resp.body));
      const data = (root ? asRec(root['data']) : null) ?? root;
      if (!data) { return null; }
      const rawKeys = asArr(data['keys']);
      const keys: MpPluginDataKeySummary[] = [];
      for (let i = 0; i < rawKeys.length; i++) {
        const k = asRec(rawKeys[i]);
        if (!k) { continue; }
        keys.push({
          key: strVal(k, 'key'),
          valueType: strVal(k, 'value_type') || 'unknown',
          serializedChars: numVal(k, 'serialized_chars', 0),
          sensitive: boolVal(k, 'sensitive', false)
        });
      }
      return {
        pluginId: strVal(data, 'plugin_id') || cleanId,
        pluginName: strVal(data, 'plugin_name'),
        pluginVersion: strVal(data, 'plugin_version'),
        state: boolVal(data, 'state', false),
        count: numVal(data, 'count', keys.length),
        totalChars: numVal(data, 'total_chars', 0),
        keys: keys,
        keysTruncated: boolVal(data, 'keys_truncated', false)
      };
    } catch {
      return null;
    }
  }

  /** 当前是否存在有效的内存登录态。 */
  hasActiveSession(): boolean {
    return this.baseUrl.length > 0 && this.token.length > 0;
  }

  /** 将当前登录态通过受控回调传递给局域网电视免密授权提交器，避免向 UI 直接暴露令牌。 */
  async runWithTvPairingCredentials(
    submit: (serverUrl: string, accessToken: string) => Promise<void>
  ): Promise<void> {
    await submit(this.baseUrl, this.token);
  }

  /** 智慧屏扫码配对：使用手机端下发的实例地址与访问令牌校验身份并提交登录态。 */
  async loginWithPairedToken(serverUrl: string, accessToken: string): Promise<MpLoginResult> {
    const cleanUrl = RustCoreBridge.normalizeServerAddress(serverUrl);
    const cleanToken = accessToken.trim();
    if (!cleanUrl || !cleanToken) {
      return {
        success: false, requiresOtp: false, token: '', userName: '', isSuperuser: false, avatar: '',
        message: '配对地址或访问令牌为空'
      };
    }
    const attempt = this.beginLoginAttempt(cleanUrl);
    const meUrl: string = RustCoreBridge.buildV3EndpointUrl(cleanUrl, ['user', 'current']);
    const resp: NativeHttpResponse = await this.transport.execute(meUrl, 'GET', cleanToken);
    if (resp.status < 200 || resp.status >= 300) {
      return {
        success: false, requiresOtp: false, token: '', userName: '', isSuperuser: false, avatar: '',
        message: `配对令牌无效或已过期（HTTP ${resp.status}）`
      };
    }
    const obj = asRec(parseJsonSafe(resp.body));
    const claims = MoviePilotRepository.jwtClaims(cleanToken);
    const claimName: string = strVal(claims, 'user_name');
    const claimSu: boolean = boolVal(claims, 'super_user', false);
    const userName: string = strVal(obj, 'name', claimName || 'MoviePilot');
    const isSu: boolean = boolVal(obj, 'is_superuser', claimSu);
    const avatar: string = strVal(obj, 'avatar');
    const rawLevel = obj && obj['level'] !== undefined && obj['level'] !== null ? Number(obj['level']) : NaN;
    const level: number = Number.isFinite(rawLevel) && rawLevel >= 0 ? Math.trunc(rawLevel) : 1;
    const result: MpLoginResult = {
      serverUrl: cleanUrl,
      authAttempt: attempt,
      success: true,
      requiresOtp: false,
      token: cleanToken,
      userName: userName,
      isSuperuser: isSu,
      avatar: avatar,
      userLevel: level,
      message: '配对成功'
    };
    const committed = await this.commitLogin(result, true, true, null, false, (): boolean => true);
    if (!committed) {
      return {
        success: false, requiresOtp: false, token: '', userName: '', isSuperuser: false, avatar: '',
        message: '保存配对登录态失败'
      };
    }
    return result;
  }

  /** 单时段按旧对象格式保存，多时段按展示顺序写入。 */
  async saveNotificationSchedule(times: MpNotificationSendTime[]): Promise<boolean> {
    if (!times.length) { throw new Error('请至少保留一个时段'); }
    const payload = times.map((item: MpNotificationSendTime) => this.checkedWindow(item));
    const body = payload.length === 1 ? JSON.stringify(payload[0]) : JSON.stringify(payload);
    const resp = await this.postJson(['system', 'setting', 'NotificationSendTime'], body);
    return this.settingsWriteSucceeded(resp);
  }
}
