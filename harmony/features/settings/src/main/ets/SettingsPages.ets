import { PlaybackInfoSheet } from './PlaybackInfoSheet';
import { PluginAboutSheet } from './PluginAboutSheet';
import { SubtitleFontsSheet } from './SubtitleFontsSheet';
import { WidgetBackgroundSheet } from './WidgetBackgroundSheet';
import { LengthMetrics } from '@kit.ArkUI';
import { NativePasskeySettingsSheet } from './NativePasskeySettingsSheet';
import { TvPairingSheet } from './TvPairingSheet';
import { StorageEditorSheet } from './StorageEditorSheet';
import { ChannelSettingsSheet } from './ChannelSettingsSheet';
import { ChannelAuthorizationSheet } from './ChannelAuthorizationSheet';
import { GitHubAuthorizationSheet } from './GitHubAuthorizationSheet';
import { AgentMcpSettingsSheet, LlmModelPickerSheet, LlmProviderAuthSheet } from './AssistantSettingsSheets';
import {
  buildStorageInstancesPayload,
  reorderStorageItems,
  storageTypeDisplayName
} from './StorageManagementHelper';
import { orderedChannelConnections, toggleVisibleMessages, visibleChannelMessages } from './ChannelSettingsHelper';
import {
  PLUGIN_MARKET_REFRESH_JOB_ID,
  PLUGIN_MARKET_REFRESH_TIMEOUT_MESSAGE,
  PluginMarketRefreshScheduleSnapshot,
  PluginMarketRefreshTracker
} from './PluginMarketRefreshState';
import {
  PluginMarketFacetOption,
  PluginMarketFacetSelection,
  PluginMarketFacetSnapshot,
  parseHarmonyPluginLabels as parseHarmonyPluginFacetLabels,
  pluginMarketFacetSelectionCount,
  pluginMarketRepositoryLabel,
  prunePluginMarketFacetSelection
} from './PluginMarketFacets';
import { common, Want } from '@kit.AbilityKit';
import {
  checkHarmonyClientRelease, HarmonyClientRelease, harmonyClientInstallation, harmonyClientReleasePage
} from './ClientRelease';
import { preferences } from '@kit.ArkData';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { mergeInstalledPluginOrder, replaceInstalledPluginSlots } from './InstalledPluginOrder';
import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import {
  RustCoreBridge,
  MoviePilotRepository,
  HarmonyBusinessNotifications,
  HarmonyBusinessNotificationStatus,
  ScrapingField,
  ScrapingPolicy,
  scrapingFields,
  SystemField,
  SystemPolicy,
  AgentMcpServerConfig,
  buildLlmSnapshot,
  canRefreshLlmModels,
  canTestLlmSnapshot,
  llmSnapshotKey,
  LlmModelInfo,
  LlmProviderAuthMethod,
  LlmProviderAuthSession,
  LlmProviderInfo,
  LlmProviderUrlPreset,
  matchingLlmPresetId,
  modelSupportsBuiltinWebSearch,
  MpAgentPetDeclaration,
  showsLlmApiProtocolField,
  NativeHuksStore,
  MpDashboardStats,
  MpSchedulerItem,
  MpSystemUpdateStatus,
  MpSystemUpdateItem,
  MpUserItem,
  userChannels, userCategories, userFeatures,
  MpUserSavePayload,
  MpSiteItem,
  MpMediaSearchSource,
  MpPluginMarketPage,
  MpPluginItem,
  MpCommunityState,
  MpCommunityMedal,
  MpSimpleSettingItem,
  MpLocalFolder, MpLocalLibraries, MpServiceConfig, MpMediaServerOptions, mediaServerOptions, validMediaServerOptions,
  downloaderOptions, validDownloaderMapping, MpDownloaderOptions, MpDownloaderMapping,
  MpDirectoryConfig,
  MpDirectoryCategory,
  resolveDirectoryCategory,
  MpStorageConfig,
  MpAdminStorageConfig,
  MpStorageCatalogOption,
  MpStorageUsage,
  MpChannelSettings,
  adminStorageReference,
  isStorageConfigured,
  storageReference,
  findStorage,
  resolveStorage,
  storageAllowsLinks,
  MpAuthorizationItem,
  MpMediaServerAccountBinding,
  MpDanmakuConfig,
  MpDanmakuConfigTestResult,
  MpDanmakuCacheClearResult,
  MpRemoteImage,
  MpSubscribeItem,
  formatByteSize
} from '@moviepilot/core_rust_bridge';
import { HarmonySubscribeEditorSheet } from '@moviepilot/subscribe';
import {
  HARMONY_PALETTES,
  HarmonyPalettePreset,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceMode,
  HarmonyAppearanceStore,
  HarmonyLanguageSelection,
  harmonyLocaleOption,
  harmonyText,
  HarmonyDynamicLight,
  HarmonyThemeColors,
  HarmonyPillTabBar,
  HarmonySegmentedSwitch,
  HarmonySheetHeader,
  HarmonyEntityLogo,
  HarmonyEntityLogoPill,
  NativeBackHeader,
  CinematicPanel,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyCardGridSkeleton,
  HarmonyPluginSheetSkeleton,
  PLAYBACK_SCALE_LABELS,
  PLAYBACK_SCALE_MODES,
  PLAYBACK_SPEED_LABELS,
  PLAYBACK_SPEED_VALUES,
  PLAYBACK_DECODE_IDS,
  PLAYBACK_DECODE_LABELS,
  PLAYBACK_BUFFER_IDS,
  PLAYBACK_BUFFER_LABELS,
  PLAYBACK_SUBTITLE_SCALE_VALUES,
  PLAYBACK_SUBTITLE_SCALE_LABELS,
  PlaybackPreferencesStore,
  PluginCardAccentColor,
  HarmonyFormDivider,
  HarmonyFormSectionHeader,
  HarmonyFormSectionFooter,
  HarmonyFormInputRow,
  HarmonyFormToggleRow,
  HarmonyFormValueRow,
  HarmonyFormMultilineRow,
  HarmonyFormSearchBar,
  mpPrimaryText,
  mpSecondaryText,
  mpMutedText,
  HarmonyBottomNavScrollBridge
} from '@moviepilot/design_system';
import {
  CommunityMedal3DComponent,
  MedalRawfileImage,
  HarmonyMedalTierNameplate
} from '@moviepilot/medal_3d';
import {
  HarmonyAgentPetManager,
  HarmonyVueChromeController,
  HarmonyPluginCapsuleManager,
  NativePluginDataPageView,
  NativePluginHostView,
  VueChromeAction
} from '@moviepilot/plugin_host';

const SYSTEM_MULTILINE_FIELD_KEYS: string[] = [
  'DOH_RESOLVERS',
  'DOH_DOMAINS',
  'AI_RECOMMEND_USER_PREFERENCE',
  'LLM_USER_AGENT',
  'LOG_FILE_FORMAT',
  'PLUGIN_LOCAL_REPO_PATHS'
];

const DOWNLOADER_TYPES: string[][] = [
  ['qbittorrent', 'qBittorrent'],
  ['transmission', 'Transmission'],
  ['rtorrent', 'rTorrent']
];

const MEDIASERVER_TYPES: string[][] = [
  ['emby', 'Emby'],
  ['jellyfin', 'Jellyfin'],
  ['plex', 'Plex'],
  ['trimemedia', '飞牛影视'],
  ['ugreen', '绿联影视'],
  ['zspace', '极空间'],
  ['navidrome', 'Navidrome'],
  ['mediavault', 'Vyo']
];

const USERPASS_MEDIASERVERS: string[] = ['trimemedia', 'ugreen', 'zspace', 'navidrome'];
const SERVER_MODES: string[][] = [['internal', 'NAS 内部接口'], ['media_service', '媒体库服务'], ['auto', '自动识别']];
const SERVER_SCANS: string[][] = [['new_and_modified', '新增与修改'], ['supplement_missing', '补充缺失'], ['full_override', '全部覆盖']];

interface NotifFieldSpec {
  key: string;
  label: string;
  placeholder: string;
  secret: boolean;
}

const NOTIFICATION_TYPES: string[][] = [
  ['wechat', '企业微信'],
  ['telegram', 'Telegram'],
  ['feishu', '飞书'],
  ['dingtalk', '钉钉'],
  ['slack', 'Slack'],
  ['discord', 'Discord'],
  ['qqbot', 'QQ 机器人'],
  ['synologychat', '群晖 Chat'],
  ['vocechat', 'VoceChat'],
  ['wechatclawbot', '微信 ClawBot'],
  ['apppush', 'AppPush'],
  ['webpush', 'WebPush']
];

const NOTIF_SCENARIOS: string[] = [
  '资源下载', '整理入库', '订阅', '站点', '媒体服务器', '手动处理', '插件', '智能体', '其它'
];

/** 根据渠道类型提供配置字段。 */
function notificationFieldsForType(channelType: string): NotifFieldSpec[] {
  const t = channelType.toLowerCase();
  if (t === 'wechat') {
    return [
      { key: 'WECHAT_MODE', label: '接入模式', placeholder: 'app 或 bot', secret: false },
      { key: 'WECHAT_CORPID', label: '企业 ID', placeholder: 'CorpID', secret: false },
      { key: 'WECHAT_APP_ID', label: '应用 AgentId', placeholder: 'AgentId', secret: false },
      { key: 'WECHAT_APP_SECRET', label: '应用 Secret', placeholder: 'Secret', secret: true },
      { key: 'WECHAT_PROXY', label: '代理地址', placeholder: 'https://qyapi.weixin.qq.com', secret: false },
      { key: 'WECHAT_TOKEN', label: '回调 Token', placeholder: '可选', secret: true },
      { key: 'WECHAT_ENCODING_AESKEY', label: 'EncodingAESKey', placeholder: '可选', secret: true }
    ];
  }
  if (t === 'telegram') {
    return [
      { key: 'TELEGRAM_TOKEN', label: 'Bot Token', placeholder: '123456:ABC...', secret: true },
      { key: 'TELEGRAM_CHAT_ID', label: 'Chat ID', placeholder: '用户或群组 ID', secret: false },
      { key: 'TELEGRAM_TOPIC_ID', label: 'Topic ID', placeholder: '话题 ID（可选）', secret: false },
      { key: 'API_URL', label: 'API 地址', placeholder: '默认官方接口（可选）', secret: false }
    ];
  }
  if (t === 'feishu') {
    return [
      { key: 'FEISHU_APP_ID', label: 'App ID', placeholder: 'cli_xxx', secret: false },
      { key: 'FEISHU_APP_SECRET', label: 'App Secret', placeholder: 'Secret', secret: true },
      { key: 'FEISHU_OPEN_ID', label: '接收用户 Open ID', placeholder: '可选', secret: false },
      { key: 'FEISHU_CHAT_ID', label: '接收群组 Chat ID', placeholder: '可选', secret: false }
    ];
  }
  if (t === 'dingtalk') {
    return [
      { key: 'DINGTALK_WEBHOOK', label: 'Webhook 地址', placeholder: 'https://oapi.dingtalk.com/...', secret: false },
      { key: 'DINGTALK_SECRET', label: '加签密钥', placeholder: 'SEC...（可选）', secret: true }
    ];
  }
  if (t === 'slack') {
    return [
      { key: 'SLACK_OAUTH_TOKEN', label: 'OAuth Token', placeholder: 'xoxb-...', secret: true },
      { key: 'SLACK_APP_TOKEN', label: 'App Token', placeholder: 'xapp-...', secret: true },
      { key: 'SLACK_CHANNEL', label: '频道名称', placeholder: '全体', secret: false }
    ];
  }
  if (t === 'discord') {
    return [
      { key: 'DISCORD_BOT_TOKEN', label: 'Bot Token', placeholder: 'Bot Token', secret: true },
      { key: 'DISCORD_GUILD_ID', label: '服务器 Guild ID', placeholder: '可选', secret: false },
      { key: 'DISCORD_CHANNEL_ID', label: '频道 Channel ID', placeholder: '可选', secret: false }
    ];
  }
  if (t === 'qqbot' || t === 'qq') {
    return [
      { key: 'QQ_APP_ID', label: 'App ID', placeholder: 'QQ 机器人 AppID', secret: false },
      { key: 'QQ_APP_SECRET', label: 'App Secret', placeholder: 'Secret', secret: true },
      { key: 'QQ_OPENID', label: '用户 OpenID', placeholder: '可选', secret: false },
      { key: 'QQ_GROUP_OPENID', label: '群组 OpenID', placeholder: '可选', secret: false }
    ];
  }
  if (t === 'synologychat') {
    return [
      { key: 'SYNOLOGYCHAT_WEBHOOK', label: 'Webhook 地址', placeholder: 'https://nas/webapi/...', secret: false },
      { key: 'SYNOLOGYCHAT_TOKEN', label: 'Token', placeholder: 'Token', secret: true }
    ];
  }
  if (t === 'vocechat') {
    return [
      { key: 'VOCECHAT_HOST', label: '服务地址', placeholder: 'https://vocechat.example.com', secret: false },
      { key: 'VOCECHAT_API_KEY', label: 'API Key', placeholder: 'API Key', secret: true },
      { key: 'VOCECHAT_CHANNEL_ID', label: '频道 ID', placeholder: 'Channel ID', secret: false }
    ];
  }
  if (t === 'wechatclawbot' || t === 'clawbot') {
    return [
      { key: 'WECHATCLAWBOT_BASE_URL', label: '服务地址', placeholder: 'https://...', secret: false },
      { key: 'WECHATCLAWBOT_DEFAULT_TARGET', label: '默认目标', placeholder: '群或好友 ID', secret: false },
      { key: 'WECHATCLAWBOT_POLL_TIMEOUT', label: '轮询超时(秒)', placeholder: '30', secret: false }
    ];
  }
  if (t === 'apppush') {
    return [
      { key: 'PUSH_SERVER_URL', label: '推送中继地址', placeholder: 'https://...', secret: false },
      { key: 'PUSH_RELAY_KEY', label: '中继密钥', placeholder: 'Relay Key', secret: true }
    ];
  }
  return [
    { key: 'WEBPUSH_USERNAME', label: '接收用户名', placeholder: '留空默认全部用户', secret: false }
  ];
}

/** 鸿蒙插件图标主色提取与有界缓存：复用已解码首帧 `PixelMap` 按 Web OKLCH 规格归一化。 */
class HarmonyPluginIconAccentCache {
  private static readonly MAX_ENTRIES: number = 256;
  private static readonly MAX_BUFFER_BYTES: number = 16 * 1024 * 1024;
  private static cache: Map<string, string> = new Map<string, string>();
  private static inflight: Map<string, Promise<string>> = new Map<string, Promise<string>>();

  private static makeKey(iconUrl: string): string {
    return `${MoviePilotRepository.shared().baseUrl}|${iconUrl.trim()}`;
  }

  /** 同步查询已缓存的归一化十六进制主色（未命中返回 `undefined`，负缓存返回空串）。 */
  static lookupCached(iconUrl: string): string | undefined {
    const clean = iconUrl.trim();
    if (!clean) {
      return '';
    }
    return HarmonyPluginIconAccentCache.cache.get(HarmonyPluginIconAccentCache.makeKey(clean));
  }

  /** 同步获取已命中的非空归一化主色。 */
  static getCachedHex(iconUrl: string): string {
    return HarmonyPluginIconAccentCache.lookupCached(iconUrl) ?? '';
  }

  private static remember(key: string, hex: string): void {
    if (!HarmonyPluginIconAccentCache.cache.has(key) &&
      HarmonyPluginIconAccentCache.cache.size >= HarmonyPluginIconAccentCache.MAX_ENTRIES) {
      const oldest = HarmonyPluginIconAccentCache.cache.keys().next().value as string | undefined;
      if (oldest !== undefined) {
        HarmonyPluginIconAccentCache.cache.delete(oldest);
      }
    }
    HarmonyPluginIconAccentCache.cache.set(key, hex);
  }

  /** 异步读取首帧 `PixelMap` 像素并提取 OKLCH 归一化品牌色，合并并发提取请求。 */
  static async resolveFromPixelMap(pixelMap: image.PixelMap | null, iconUrl: string): Promise<string> {
    const clean = iconUrl.trim();
    if (!clean || !pixelMap) {
      return '';
    }
    const key = HarmonyPluginIconAccentCache.makeKey(clean);
    const cached = HarmonyPluginIconAccentCache.cache.get(key);
    if (cached !== undefined) {
      return cached;
    }
    const pending = HarmonyPluginIconAccentCache.inflight.get(key);
    if (pending) {
      return pending;
    }
    const task = HarmonyPluginIconAccentCache.extractAsync(pixelMap, key);
    HarmonyPluginIconAccentCache.inflight.set(key, task);
    try {
      return await task;
    } finally {
      if (HarmonyPluginIconAccentCache.inflight.get(key) === task) {
        HarmonyPluginIconAccentCache.inflight.delete(key);
      }
    }
  }

  private static async extractAsync(pixelMap: image.PixelMap, key: string): Promise<string> {
    try {
      const info = await pixelMap.getImageInfo();
      const byteCount = pixelMap.getPixelBytesNumber();
      if (byteCount <= 0 || byteCount > HarmonyPluginIconAccentCache.MAX_BUFFER_BYTES) {
        HarmonyPluginIconAccentCache.remember(key, '');
        return '';
      }
      const buffer = new ArrayBuffer(byteCount);
      await pixelMap.readPixelsToBuffer(buffer);
      const stride = pixelMap.getBytesNumberPerRow();
      const extracted = PluginCardAccentColor.extractDominantAccentFromPixels(
        new Uint8Array(buffer),
        info.size.width,
        info.size.height,
        info.pixelFormat as number,
        stride
      );
      const hex = extracted ? extracted.hex : '';
      HarmonyPluginIconAccentCache.remember(key, hex);
      return hex;
    } catch {
      return '';
    }
  }
}

/** 对齐 Web `formatCardCount` 紧凑格式化插件下载量（`<1k` 整数、`<100k` 一位小数去零、`<1M` 整数 k、`>=1M` M）。 */
function formatHarmonyPluginInstallCount(count: number): string {
  if (count <= 0) {
    return '0';
  }
  if (count < 1000) {
    return `${Math.round(count)}`;
  }
  if (count < 99950) {
    return `${(count / 1000).toFixed(1).replace(/\.0$/, '')}k`;
  }
  if (count < 999500) {
    return `${Math.round(count / 1000)}k`;
  }
  return `${(count / 1000000).toFixed(1).replace(/\.0$/, '')}M`;
}

/** 对齐 Web `formatAuthorDisplay`：联合署名紧凑展示主作者与协作者数量，为下载量与评分留出空间。 */
function formatHarmonyPluginAuthor(raw: string): string {
  const parts = (raw ?? '').split(/[,，]/).map((s: string) => s.trim()).filter((s: string) => s.length > 0);
  if (parts.length === 0) {
    return 'MoviePilot';
  }
  return parts.length === 1 ? parts[0] : `${parts[0]} +${parts.length - 1}`;
}

/** 解析插件标签列表（兼容逗号、中文逗号与空格分隔）；卡片展示最多保留三项。 */
function parseHarmonyPluginLabels(rawLabel?: string): string[] {
  return parseHarmonyPluginFacetLabels(rawLabel).slice(0, 3);
}

/**
 * 插件卡片圆角图标：优先渲染远程插件图标，加载中或远程不可达时自动回退至 `logo_plugin.png`；
 * 支持在首帧解码完成后回调 OKLCH 归一化品牌色，并在深色下轻度压光以驯服白底图标。
 */
@Component
struct HarmonyPluginCardIcon {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @Prop iconUrl: string = '';
  @Prop pluginName: string = '';
  @Prop iconSize: number = 46;
  @Prop iconRadius: number = 12;
  @Prop inactive: boolean = false;
  onAccentResolved?: (hex: string) => void;
  private extractGeneration: number = 0;

  private handlePixelMapReady(pixelMap: image.PixelMap | null, src: string): void {
    if (!this.onAccentResolved) {
      return;
    }
    const generation = ++this.extractGeneration;
    if (!pixelMap || !src) {
      this.onAccentResolved('');
      return;
    }
    const cached = HarmonyPluginIconAccentCache.lookupCached(src);
    if (cached !== undefined) {
      this.onAccentResolved(cached);
      return;
    }
    HarmonyPluginIconAccentCache.resolveFromPixelMap(pixelMap, src).then((hex: string) => {
      if (this.extractGeneration === generation && this.onAccentResolved) {
        this.onAccentResolved(hex);
      }
    }).catch(() => {});
  }

  /** 仅限制圆角形状，不额外渲染背景块与边框（对齐 Web `.plugin-card__plugin-icon`）。 */
  build() {
    Stack() {
      MpRemoteImage({
        src: this.iconUrl,
        imgWidth: this.iconSize,
        imgHeight: this.iconSize,
        imgRadius: this.iconRadius,
        placeholderColor: Color.Transparent,
        onPixelMapReady: (pixelMap: image.PixelMap | null, src: string) => {
          this.handlePixelMapReady(pixelMap, src);
        }
      }) {
        HarmonyEntityLogo({
          kind: 'plugin',
          value: this.pluginName,
          logoSize: this.iconSize,
          cornerRadius: this.iconRadius
        })
      }
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .borderRadius(this.iconRadius)
    .clip(true)
    .opacity(this.inactive ? 0.72 : 1.0)
    .saturate(this.inactive ? 0.35 : 1.0)
  }
}

/**
 * 鸿蒙双区插件卡片（对标 Web `PluginCard.vue` / `PluginAppCard.vue`）：
 * - 上半区按图标提取的 OKLCH 归一化品牌色渲染背景渐变（深色 135° 柔光渐变 + 读字压暗遮罩 + 顶部镜面高光，浅色轻柔过渡 + 右侧图标径向光晕）；
 * - 下半区为创作者铭牌与快捷操作栏，展示作者、安装量、评分及状态/安装按钮。
 */
@Component
struct HarmonyPluginCard {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) themeAccentHex: string = '#317AF7';
  @Prop @Watch('onPluginChanged') plugin: MpPluginItem = {
    id: '',
    pluginName: '',
    pluginDesc: '',
    pluginVersion: '',
    pluginAuthor: '',
    installed: false,
    state: false,
    hasPage: false,
    iconUrl: '',
    renderMode: 'vuetify'
  };
  @Prop isInstalledContext: boolean = true;
  @Prop isInstalledInList: boolean = false;
  @Prop isInstalling: boolean = false;
  onCardTap: () => void = () => {};
  onCardLongPress: () => void = () => {};
  onInstallOrUpdate: () => void = () => {};
  onMoreTap: () => void = () => {};
  @State private extractedAccentHex: string = '';

  aboutToAppear(): void {
    this.extractedAccentHex = HarmonyPluginIconAccentCache.getCachedHex(this.plugin.iconUrl);
  }

  onPluginChanged(): void {
    this.extractedAccentHex = HarmonyPluginIconAccentCache.getCachedHex(this.plugin.iconUrl);
  }

  private resolvedAccentHex(): string {
    if (this.extractedAccentHex.length > 0) {
      return this.extractedAccentHex;
    }
    const cached = HarmonyPluginIconAccentCache.getCachedHex(this.plugin.iconUrl);
    if (cached.length > 0) {
      return cached;
    }
    const serverHex = PluginCardAccentColor.normalizeHex(this.plugin.pluginColor ?? '');
    if (serverHex) {
      return serverHex.hex;
    }
    return this.themeAccentHex;
  }

  private isCardInactive(): boolean {
    return this.isInstalledContext && !this.plugin.state;
  }

  private cardBorderColor(accent: string, inactive: boolean): string {
    if (this.isDark) {
      return PluginCardAccentColor.hexWithAlpha(accent, inactive ? 0.10 : 0.22);
    }
    return PluginCardAccentColor.hexWithAlpha(accent, inactive ? 0.08 : 0.18);
  }

  @Builder
  private bannerContent(accent: string, inactive: boolean) {
    Column({ space: 8 }) {
      // 标题行：运行状态点 + 插件名 + 版本胶囊 + 更新/安装状态角标
      Row({ space: 6 }) {
        if (this.isInstalledContext) {
          Column()
            .width(7)
            .height(7)
            .borderRadius(3.5)
            .backgroundColor(inactive ? (this.isDark ? '#66FFFFFF' : '#55000000') : '#34C759')
        }
        Text(this.plugin.pluginName)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(inactive ? mpSecondaryText(this.isDark) : mpPrimaryText(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '68%' })
        if (this.plugin.pluginVersion.length > 0) {
          Text(`v${this.plugin.pluginVersion}`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(mpSecondaryText(this.isDark))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(99)
            .backgroundColor(this.isDark ? '#14FFFFFF' : '#0D000000')
            .border({ width: 0.6, color: this.isDark ? '#24FFFFFF' : '#1A000000', radius: 99 })
            .maxLines(1)
        }
        Blank()
        if (this.plugin.hasUpdate) {
          NativeAdaptiveBadge({ text: '有更新', tintHex: '#F29B38' })
        } else if (!this.isInstalledContext && (this.plugin.installed || this.isInstalledInList)) {
          NativeAdaptiveBadge({ text: '已安装', tintHex: '#34C759' })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 正文行：左侧简介与主题色标签，右侧插件图标
      Row({ space: 12 }) {
        Column({ space: 6 }) {
          Text(this.plugin.pluginDesc || this.plugin.id)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(mpSecondaryText(this.isDark))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          if (parseHarmonyPluginLabels(this.plugin.pluginLabel).length > 0) {
            Row({ space: 5 }) {
              ForEach(parseHarmonyPluginLabels(this.plugin.pluginLabel), (lbl: string) => {
                Text(lbl)
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isDark ? '#E6FFFFFF' : '#D11C1C1E')
                  .padding({ left: 6.5, right: 6.5, top: 2, bottom: 2 })
                  .borderRadius(6)
                  .backgroundColor(this.isDark ? '#21FFFFFF' : '#0F000000')
                  .border({ width: 0.5, color: this.isDark ? '#33FFFFFF' : '#1A000000', radius: 6 })
                  .maxLines(1)
              }, (lbl: string) => lbl)
            }
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        HarmonyPluginCardIcon({
          iconUrl: this.plugin.iconUrl,
          pluginName: this.plugin.pluginName,
          iconSize: 46,
          iconRadius: 12,
          inactive: inactive,
          onAccentResolved: (hex: string) => {
            if (this.extractedAccentHex !== hex) {
              this.extractedAccentHex = hex;
            }
          }
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 13, bottom: 11 })
  }

  @Builder
  private cardInnerBody() {
    Column() {
      // 上半区：透光染色玻璃 Banner（深色轻量对角渐变 + 图标锚定径向柔光 + 细微顶部折光；浅色纯净底面 + 图标径向光晕）
      if (this.isDark) {
        Stack({ alignContent: Alignment.Top }) {
          Column()
            .width('100%')
            .height('100%')
            .linearGradient({
              angle: 180,
              colors: [
                ['#470E0F14', 0.0],
                ['#850E0F14', 1.0]
              ]
            })
            .hitTestBehavior(HitTestMode.None)
          Column() {
            this.bannerContent(this.resolvedAccentHex(), this.isCardInactive())
          }
          .width('100%')
          .radialGradient({
            center: ['86%', '50%'],
            radius: 140,
            colors: [
              [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.12 : 0.30), 0.0],
              [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.04 : 0.10), 0.50],
              ['#00000000', 1.0]
            ]
          })
          Row()
            .width('100%')
            .height(0.5)
            .linearGradient({
              angle: 90,
              colors: [
                [this.isCardInactive() ? '#0FFFFFFF' : '#24FFFFFF', 0.0],
                [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.05 : 0.16), 0.5],
                [this.isCardInactive() ? '#05FFFFFF' : '#0DFFFFFF', 1.0]
              ]
            })
            .hitTestBehavior(HitTestMode.None)
        }
        .width('100%')
        .linearGradient({
          angle: 135,
          colors: [
            [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.11 : 0.28), 0.0],
            [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.05 : 0.12), 0.52],
            [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.01 : 0.03), 1.0]
          ]
        })
        .animation({ duration: 220, curve: Curve.EaseInOut })
      } else {
        Column() {
          Column() {
            this.bannerContent(this.resolvedAccentHex(), this.isCardInactive())
          }
          .width('100%')
          .radialGradient({
            center: ['86%', '52%'],
            radius: 136,
            colors: [
              [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.07 : 0.18), 0.0],
              [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.02 : 0.055), 0.56],
              ['#00000000', 1.0]
            ]
          })
        }
        .width('100%')
        .linearGradient({
          angle: 135,
          colors: [
            [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.03 : 0.075), 0.0],
            [PluginCardAccentColor.hexWithAlpha(this.resolvedAccentHex(), this.isCardInactive() ? 0.008 : 0.018), 0.70],
            ['#00000000', 1.0]
          ]
        })
        .animation({ duration: 220, curve: Curve.EaseInOut })
      }

      Divider().color(this.isDark ? '#10FFFFFF' : HarmonyThemeColors.divider(false))

      // 下半区：创作者铭牌栏（左作者，右下载量 + 星级评分 + 安装/更新与更多操作，对齐 Web `PluginCard.vue`）
      Row({ space: 8 }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.person_fill'))
            .fontSize(15)
            .fontColor([mpSecondaryText(this.isDark)])
          Text(formatHarmonyPluginAuthor(this.plugin.pluginAuthor))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(mpSecondaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(VerticalAlign.Center)
        .layoutWeight(1)

        Row({ space: 8 }) {
          if ((this.plugin.installCount ?? 0) > 0) {
            Row({ space: 2.5 }) {
              SymbolGlyph($r('sys.symbol.arrow_down_circle'))
                .fontSize(13)
                .fontColor([mpSecondaryText(this.isDark)])
              Text(formatHarmonyPluginInstallCount(this.plugin.installCount ?? 0))
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(mpSecondaryText(this.isDark))
                .maxLines(1)
            }
          }
          if ((this.plugin.ratingCount ?? 0) > 0 || (this.plugin.averageRating ?? 0) > 0) {
            Row({ space: 2 }) {
              SymbolGlyph($r('sys.symbol.star_fill'))
                .fontSize(12.5)
                .fontColor(['#F29B38'])
              Text((this.plugin.averageRating ?? 0).toFixed(1))
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(mpPrimaryText(this.isDark))
                .maxLines(1)
            }
          }
          if (this.isInstalledContext) {
            if (this.plugin.hasUpdate) {
              Button(this.isInstalling ? '更新中…' : '更新')
                .height(28).padding({ left: 10, right: 10 }).borderRadius(14)
                .fontSize(12).fontWeight(FontWeight.Bold)
                .backgroundColor('#F29B38').fontColor(Color.White)
                .enabled(!this.isInstalling)
                .onClick(() => { this.onInstallOrUpdate(); })
            }
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
                .fontSize(15)
                .fontColor([mpSecondaryText(this.isDark)])
            }
            .width(30)
            .height(30)
            .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            .accessibilityText(`更多操作 ${this.plugin.pluginName}`)
            .onClick(() => { this.onMoreTap(); })
          } else if (this.plugin.hasUpdate) {
            Button(this.isInstalling ? '更新中…' : '更新')
              .height(28).padding({ left: 12, right: 12 }).borderRadius(14)
              .fontSize(12).fontWeight(FontWeight.Bold)
              .backgroundColor('#F29B38').fontColor(Color.White)
              .enabled(!this.isInstalling)
              .onClick(() => { this.onInstallOrUpdate(); })
          } else if (!(this.plugin.installed || this.isInstalledInList)) {
            Button(this.isInstalling ? '安装中…' : '安装')
              .height(28).padding({ left: 12, right: 12 }).borderRadius(14)
              .fontSize(12).fontWeight(FontWeight.Bold)
              .backgroundColor(this.themeAccentHex).fontColor(Color.White)
              .enabled(!this.isInstalling)
              .onClick(() => { this.onInstallOrUpdate(); })
          }
        }
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .backgroundColor(this.isDark ? '#12000000' : '#06000000')
    }
    .width('100%')
    .borderRadius(18)
    .clip(true)
    .border({
      width: 0.75,
      color: this.cardBorderColor(this.resolvedAccentHex(), this.isCardInactive()),
      radius: 18
    })
  }

  build() {
    Column() {
      if (this.isDark) {
        // 深色采用通透纯平面基底，无阴影与动态高光立体边
        Column() {
          this.cardInnerBody()
        }
        .width('100%')
        .borderRadius(18)
        .backgroundColor('#1CFFFFFF')
      } else {
        CinematicPanel({ panelPadding: 0, cornerRadius: 18, interactive: this.isInstalledContext }) {
          this.cardInnerBody()
        }
      }
    }
    .width('100%')
    .gesture(
      LongPressGesture({ repeat: false })
        .onAction(() => { this.onCardLongPress(); })
    )
    .onClick(() => { this.onCardTap(); })
  }
}

interface MpPluginMarketSortOption {
  id: string;
  label: string;
}

const PLUGIN_MARKET_SORT_OPTIONS: MpPluginMarketSortOption[] = [
  { id: 'default', label: '默认顺序' },
  { id: 'latest', label: '最新发布' },
  { id: 'installs', label: '安装量最高' },
  { id: 'rating', label: '评分最高' },
  { id: 'name', label: '名称排序' }
];

/**
 * 鸿蒙「插件中心」独立页面：
 * - 支持「已安装 / 插件市场」切换、最新发布/安装量/评分/名称排序、已安装更新提示与一键更新；
 * - 未配置远程图标时统一回退品牌图标 `logo_plugin.png`，并联动系统返回手势关闭详情。
 */
@Component
export struct HarmonyPluginsPage {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTopVp: number = 38;
  @StorageProp('mp_plugin_detail_close_req') @Watch('onExternalCloseDetailReq') closeDetailReq: number = 0;
  @StorageProp('mp_pending_open_plugin_id') @Watch('onPendingOpenPluginChanged') pendingOpenPluginSpec: string = '';
  @Prop @Watch('onPluginMarketSessionChanged') serverUrl: string = '';
  @Prop @Watch('onPluginMarketSessionChanged') userName: string = 'admin';
  @Prop userAvatar: string = '';
  @Prop isSuperuser: boolean = true;
  @State private activeTabIdx: number = 0; // 0: 已安装, 1: 插件市场
  @State private searchQuery: string = '';
  @State private marketSortMode: string = 'default';
  @State private selectedMarketAuthors: string[] = [];
  @State private selectedMarketLabels: string[] = [];
  @State private selectedMarketRepositories: string[] = [];
  @State private showMarketFacetSheet: boolean = false;
  @State private marketFacetKind: string = 'author';
  @State private installedPlugins: MpPluginItem[] = [];
  @State private installedOrder: string[] = [];
  @State private showInstalledOrderSheet: boolean = false;
  @State private orderDraft: MpPluginItem[] = [];
  @State private orderError: string = '';
  @State private savingOrder: boolean = false;
  private orderWrite: Promise<boolean> = Promise.resolve(true);
  private originalVisibleOrder: string[] = [];
  private draftAuth: number = -1;
  private installedReadSequence: number = 0;
  private pluginPageVisible: boolean = false;
  @State private marketPlugins: MpPluginItem[] = [];
  @State private marketLoadedOnce: boolean = false;
  @State private refreshingUpstreamMarket: boolean = false;
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private refreshingPluginLogs: boolean = false;
  @State private installingId: string = '';
  @State private listNotice: string = '';
  @State private listNoticeIsError: boolean = false;
  @State private activePlugin: MpPluginItem | null = null;
  @State private detailTabIndex: number = 0; // 0: 数据页, 1: 参数配置
  @State private forceWebView: boolean = false;
  @State private usingLegacyFallback: boolean = false;
  @State private activeFormDoc: string = '{}';
  @State private activePageDoc: string = '{}';
  @State private loadingDetail: boolean = false;
  @State private actionBusy: boolean = false;
  @State private chromeTitle: string = '';
  @State private chromeActions: VueChromeAction[] = [];
  @State private saveNotice: string = '';
  @State private showPluginActionSheet: boolean = false;
  @State private actionTargetPlugin: MpPluginItem | null = null;
  @State private showPluginAboutSheet: boolean = false;
  @State private aboutTargetPlugin: MpPluginItem | null = null;
  @State private aboutTargetOwner: number = -1;
  @State private showPluginLogSheet: boolean = false;
  @State private logTargetPlugin: MpPluginItem | null = null;
  @State private pluginLogLines: string[] = [];
  @State private loadingPluginLogs: boolean = false;
  @State private showMarketDetailSheet: boolean = false;
  @State private marketDetailTarget: MpPluginItem | null = null;
  @State private marketTotal: number = 0;
  @State private marketOptions: PluginMarketFacetSnapshot = { authors: [], labels: [], repositories: [] };
  private marketUpdates: MpPluginItem[] = [];
  private marketRevision: string = '';
  private marketPage: number = 0;
  private marketReadSequence: number = 0;
  private marketPending: boolean = false;
  private pendingMarketKey: string = '';
  private marketTimer: number = -1;
  private marketQueryKey: string = '';
  private marketSessionGeneration: number = 0;
  private vueChromeController: HarmonyVueChromeController = new HarmonyVueChromeController();
  onBack: () => void = () => {};

  /** 服务或账号切换时清除上一会话的市场筛选，避免跨实例复用旧值。 */
  onPluginMarketSessionChanged(): void {
    this.marketSessionGeneration++;
    clearTimeout(this.marketTimer);
    this.marketPending = false;
    this.installedReadSequence++;
    this.showInstalledOrderSheet = false;
    this.installedPlugins = [];
    this.installedOrder = [];
    this.showPluginAboutSheet = false;
    this.aboutTargetPlugin = null;
    this.clearAllMarketFacets();
    this.showMarketFacetSheet = false;
    this.marketPlugins = [];
    this.marketUpdates = [];
    this.marketOptions = { authors: [], labels: [], repositories: [] };
    this.marketTotal = 0;
    this.marketPage = 0;
    this.marketQueryKey = '';
    this.marketLoadedOnce = false;
    if (this.pluginPageVisible) {
      this.restoreInstalledOrder();
      this.loadInstalled();
      this.loadMarketForUpdatesSilently();
    }
  }

  /** 返回当前完整市场快照生成的三维选项。 */
  private currentMarketFacetSnapshot(): PluginMarketFacetSnapshot {
    return this.marketOptions;
  }

  /** 返回当前市场筛选选择的可序列化副本。 */
  private currentMarketFacetSelection(): PluginMarketFacetSelection {
    return {
      authors: this.selectedMarketAuthors.slice(),
      labels: this.selectedMarketLabels.slice(),
      repositories: this.selectedMarketRepositories.slice()
    };
  }

  /** 按当前选择层维度读取选项。 */
  private currentMarketFacetOptions(): PluginMarketFacetOption[] {
    const snapshot = this.currentMarketFacetSnapshot();
    if (this.marketFacetKind === 'label') {
      return snapshot.labels;
    }
    if (this.marketFacetKind === 'repository') {
      return snapshot.repositories;
    }
    return snapshot.authors;
  }

  /** 按当前选择层维度读取已选 key。 */
  private currentMarketFacetValues(): string[] {
    if (this.marketFacetKind === 'label') {
      return this.selectedMarketLabels;
    }
    if (this.marketFacetKind === 'repository') {
      return this.selectedMarketRepositories;
    }
    return this.selectedMarketAuthors;
  }

  /** 切换单个筛选项，维度内多选采用 OR。 */
  private toggleMarketFacetOption(key: string): void {
    const current = this.currentMarketFacetValues().slice();
    const index = current.indexOf(key);
    if (index >= 0) {
      current.splice(index, 1);
    } else {
      current.push(key);
    }
    if (this.marketFacetKind === 'label') {
      this.selectedMarketLabels = current;
    } else if (this.marketFacetKind === 'repository') {
      this.selectedMarketRepositories = current;
    } else {
      this.selectedMarketAuthors = current;
    }
    this.queueMarketQuery();
  }

  /** 清空当前维度筛选。 */
  private clearCurrentMarketFacet(): void {
    if (this.marketFacetKind === 'label') {
      this.selectedMarketLabels = [];
    } else if (this.marketFacetKind === 'repository') {
      this.selectedMarketRepositories = [];
    } else {
      this.selectedMarketAuthors = [];
    }
    this.queueMarketQuery();
  }

  /** 清空市场全部三维筛选。 */
  private clearAllMarketFacets(): void {
    this.selectedMarketAuthors = [];
    this.selectedMarketLabels = [];
    this.selectedMarketRepositories = [];
    this.queueMarketQuery();
  }

  /** 打开指定维度的原生 bindSheet 多选层。 */
  private openMarketFacetSheet(kind: string): void {
    this.marketFacetKind = kind;
    this.showMarketFacetSheet = true;
  }

  /** 当前维度的中文标题。 */
  private marketFacetTitle(): string {
    if (this.marketFacetKind === 'label') {
      return '标签';
    }
    if (this.marketFacetKind === 'repository') {
      return '仓库';
    }
    return '作者';
  }

  /** 当前维度已选数量。 */
  private marketFacetSelectedCount(kind: string): number {
    if (kind === 'label') {
      return this.selectedMarketLabels.length;
    }
    if (kind === 'repository') {
      return this.selectedMarketRepositories.length;
    }
    return this.selectedMarketAuthors.length;
  }

  /** 将刷新后的完整市场快照同步到筛选选择，剔除失效值并保留有效值。 */
  private reconcileMarketFacets(page: MpPluginMarketPage): void {
    const option = (key: string): PluginMarketFacetOption => { return { key: key, label: key }; };
    const snapshot: PluginMarketFacetSnapshot = {
      authors: page.authors.map(option), labels: page.labels.map(option),
      repositories: page.repos.map((key: string): PluginMarketFacetOption => {
        return { key: key, label: key === 'local://' ? '本地插件' : pluginMarketRepositoryLabel(key) };
      })
    };
    this.marketOptions = snapshot;
    const pruned = prunePluginMarketFacetSelection(this.currentMarketFacetSelection(), snapshot);
    this.selectedMarketAuthors = pruned.authors;
    this.selectedMarketLabels = pruned.labels;
    this.selectedMarketRepositories = pruned.repositories;
  }

  /** 加载当前账号保存的排序，再读取插件列表。 */
  aboutToAppear(): void {
    this.pluginPageVisible = true;
    this.restoreInstalledOrder();
    this.syncDetailBackFlag(false);
    this.loadInstalled();
    this.loadMarketForUpdatesSilently();
  }

  /** 离页后撤销待提交草稿和插件列表请求。 */
  aboutToDisappear(): void {
    this.pluginPageVisible = false;
    this.marketSessionGeneration++;
    clearTimeout(this.marketTimer);
    this.marketPending = false;
    this.installedReadSequence++;
    this.showInstalledOrderSheet = false;
    this.syncDetailBackFlag(false);
  }

  private syncDetailBackFlag(isOpen: boolean): void {
    AppStorage.setOrCreate('mp_plugin_detail_open', isOpen);
    AppStorage.setOrCreate(HarmonyAppearanceStore.KEY_IMMERSIVE_CANVAS_ACTIVE, isOpen);
  }

  onExternalCloseDetailReq(): void {
    if (this.activePlugin !== null) {
      this.closePluginDetail();
    }
  }

  private static canonicalPluginKey(item: MpPluginItem): string {
    const src = (item.sourcePluginId ?? '').trim();
    return (src.length > 0 ? src : item.id.trim()).toLowerCase();
  }

  private static clonePluginItemWithUpdate(
    cur: MpPluginItem,
    hasUpdate: boolean,
    installed?: boolean,
    repoUrl?: string
  ): MpPluginItem {
    return {
      id: cur.id,
      pluginName: cur.pluginName,
      pluginDesc: cur.pluginDesc,
      pluginVersion: cur.pluginVersion,
      pluginAuthor: cur.pluginAuthor,
      installed: installed !== undefined ? installed : cur.installed,
      state: cur.state,
      hasPage: cur.hasPage,
      iconUrl: cur.iconUrl,
      renderMode: cur.renderMode,
      repoUrl: (cur.repoUrl && cur.repoUrl.length > 0) ? cur.repoUrl : (repoUrl ?? cur.repoUrl),
      sourcePluginId: cur.sourcePluginId,
      hasUpdate: hasUpdate,
      installCount: cur.installCount,
      addTime: cur.addTime,
      averageRating: cur.averageRating,
      ratingCount: cur.ratingCount,
      pluginLabel: cur.pluginLabel,
      pluginColor: cur.pluginColor
    };
  }

  /** 安装完成时仅清除目标插件及对应来源的更新提示。 */
  private static markPluginUpdatedInList(
    items: MpPluginItem[],
    pluginId: string,
    sourcePluginId?: string
  ): MpPluginItem[] {
    const targetId = pluginId.trim().toLowerCase();
    const targetSrc = (sourcePluginId ?? '').trim().toLowerCase();
    if (targetId.length === 0 && targetSrc.length === 0) {
      return items;
    }
    const next: MpPluginItem[] = [];
    for (let i = 0; i < items.length; i++) {
      const cur = items[i];
      const curId = cur.id.trim().toLowerCase();
      const curCanon = HarmonyPluginsPage.canonicalPluginKey(cur);
      const matched = curId === targetId
        || curCanon === targetId
        || (targetSrc.length > 0 && (curId === targetSrc || curCanon === targetSrc));
      if (matched) {
        next.push(HarmonyPluginsPage.clonePluginItemWithUpdate(cur, false, true));
      } else {
        next.push(cur);
      }
    }
    return next;
  }

  /** 全局更新候选独立于市场筛选，空候选也要消除旧的更新提示。 */
  private mergeMarketUpdatesOntoInstalled(installed: MpPluginItem[], market: MpPluginItem[]): MpPluginItem[] {
    if (installed.length === 0) {
      return installed;
    }
    const updateById = new Map<string, MpPluginItem>();
    for (let i = 0; i < market.length; i++) {
      const mp = market[i];
      if (mp.hasUpdate) {
        updateById.set(mp.id.trim().toLowerCase(), mp);
        updateById.set(HarmonyPluginsPage.canonicalPluginKey(mp), mp);
      }
    }
    const merged: MpPluginItem[] = [];
    for (let i = 0; i < installed.length; i++) {
      const cur = installed[i];
      const marketMatch = updateById.get(HarmonyPluginsPage.canonicalPluginKey(cur))
        ?? updateById.get(cur.id.trim().toLowerCase());
      if (marketMatch) {
        merged.push(HarmonyPluginsPage.clonePluginItemWithUpdate(cur, true, cur.installed, marketMatch.repoUrl));
      } else if (cur.hasUpdate) {
        merged.push(HarmonyPluginsPage.clonePluginItemWithUpdate(cur, false));
      } else {
        merged.push(cur);
      }
    }
    return merged;
  }

  /** 首次进入插件页时读取首页的全局更新候选。 */
  private async loadMarketForUpdatesSilently(): Promise<void> {
    await this.loadMarketIfNeeded();
  }

  /** 根据实例地址及账号生成固定长度的偏好键。 */
  private installedOrderKey(): string {
    const md = cryptoFramework.createMd('SHA256');
    md.updateSync({ data: new util.TextEncoder().encodeInto(JSON.stringify([this.serverUrl, this.userName])) });
    return Array.from(md.digestSync().data).map((byte: number) => byte.toString(16).padStart(2, '0')).join('');
  }

  /** 失败或旧格式不会阻止使用后端顺序。 */
  private restoreInstalledOrder(): void {
    const host = this.getUIContext().getHostContext();
    if (!host || !this.serverUrl) { return; }
    try {
      const pref = preferences.getPreferencesSync(host, { name: 'moviepilot_installed_plugins' });
      const stored = pref.getSync(this.installedOrderKey(), '[]');
      if (typeof stored !== 'string') { return; }
      const parsed = JSON.parse(stored) as Object;
      if (!Array.isArray(parsed)) { return; }
      const values = parsed as Object[];
      this.installedOrder = mergeInstalledPluginOrder([], values.filter((id: Object) => typeof id === 'string')
        .map((id: Object) => id as string));
    } catch { /* 本机偏好不可读时仍可进入插件列表。 */ }
  }

  /** 串行刷盘并核对账号代次，兼容 API 12 的异步 Preferences。 */
  private persistInstalledOrder(ids: string[]): Promise<boolean> {
    const host = this.getUIContext().getHostContext();
    if (!host) { return Promise.resolve(false); }
    const repo = MoviePilotRepository.shared();
    const auth = repo.settingsSessionGeneration();
    const generation = this.marketSessionGeneration;
    const current = (): boolean => this.pluginPageVisible && repo.token.length > 0 && generation === this.marketSessionGeneration && auth === repo.settingsSessionGeneration() &&
      repo.baseUrl === this.serverUrl && repo.userName === this.userName;
    const write = this.orderWrite.then(async (): Promise<boolean> => {
      if (!current()) { return false; }
      try {
        const pref = preferences.getPreferencesSync(host, { name: 'moviepilot_installed_plugins' });
        pref.putSync(this.installedOrderKey(), JSON.stringify(ids));
        await pref.flush();
        return current();
      } catch { return false; }
    });
    this.orderWrite = write;
    return write;
  }

  /** 合并新出现的插件 ID，更新窗口遗漏旧记录时仍保留其槽位。 */
  private setInstalledPlugins(items: MpPluginItem[]): void {
    this.installedPlugins = items;
    const next = mergeInstalledPluginOrder(this.installedOrder, items.map((item: MpPluginItem) => item.id));
    if (next.length === this.installedOrder.length) { return; }
    this.installedOrder = next;
    if (!this.savingOrder) { this.persistInstalledOrder(next); }
  }

  /** 列表响应只属于读取时的页面和登录，较旧响应不能覆盖新刷新。 */
  private async loadInstalled(): Promise<boolean> {
    const generation = this.marketSessionGeneration;
    const sequence = ++this.installedReadSequence;
    const repo = MoviePilotRepository.shared();
    const auth = repo.settingsSessionGeneration();
    this.loading = true;
    const current = (): boolean => this.pluginPageVisible && generation === this.marketSessionGeneration &&
      sequence === this.installedReadSequence && auth === repo.settingsSessionGeneration();
    try {
      const loaded = await repo.fetchPluginsOrNull('installed');
      if (current() && loaded !== null) {
        this.setInstalledPlugins(this.marketLoadedOnce
          ? this.mergeMarketUpdatesOntoInstalled(loaded, this.marketUpdates) : loaded);
        return true;
      }
    } catch {
      // 暂时读取失败时保留当前展示和排序草稿。
    } finally {
      if (current()) {
        this.loading = false;
        this.consumePendingOpenPluginIfNeeded();
      }
    }
    return false;
  }

  /** 插件变更后的回读使用当前页和原认证，期间保留排序槽位。 */
  private async reloadAfterPluginMutation(mutatedPluginId: string, mutatedSourcePluginId?: string): Promise<void> {
    const generation = this.marketSessionGeneration;
    const sequence = ++this.installedReadSequence;
    const repo = MoviePilotRepository.shared();
    const auth = repo.settingsSessionGeneration();
    this.loading = false;
    const fallbackInstalled = HarmonyPluginsPage.markPluginUpdatedInList(
      this.installedPlugins, mutatedPluginId, mutatedSourcePluginId
    );
    this.marketUpdates = HarmonyPluginsPage.markPluginUpdatedInList(
      this.marketUpdates, mutatedPluginId, mutatedSourcePluginId
    );
    this.installedPlugins = fallbackInstalled;
    this.marketPlugins = HarmonyPluginsPage.markPluginUpdatedInList(
      this.marketPlugins, mutatedPluginId, mutatedSourcePluginId
    );
    try {
      const installed = repo.fetchPluginsOrNull('installed');
      await this.loadMarketIfNeeded(true);
      const freshInstalled = await installed;
      if (!this.pluginPageVisible || generation !== this.marketSessionGeneration ||
        sequence !== this.installedReadSequence || auth !== repo.settingsSessionGeneration()) { return; }
      this.setInstalledPlugins(this.mergeMarketUpdatesOntoInstalled(freshInstalled ?? fallbackInstalled, this.marketUpdates));
    } catch {
      // 保留已在本地消标的兜底快照，不覆盖其余插件的更新状态
    }
  }

  onPendingOpenPluginChanged(): void {
    this.consumePendingOpenPluginIfNeeded();
  }

  private consumePendingOpenPluginIfNeeded(): void {
    const raw = (AppStorage.get<string>('mp_pending_open_plugin_id') ?? '').trim();
    if (raw.length === 0 || this.installedPlugins.length === 0) {
      return;
    }
    const parts = raw.split('|');
    const targetId = (parts[0] ?? '').trim();
    const openConfigFirst = (parts[1] ?? '') === 'config';
    const matched = this.installedPlugins.find((p: MpPluginItem) => p.id.toLowerCase() === targetId.toLowerCase());
    AppStorage.setOrCreate('mp_pending_open_plugin_id', '');
    if (matched) {
      this.openPluginDetail(matched, openConfigFirst);
    }
  }

  /** 筛选变化立即废弃在途旧请求，连续输入只提交最后一次。 */
  private queueMarketQuery(): void {
    if (!this.pluginPageVisible || this.activeTabIdx !== 1) { return; }
    clearTimeout(this.marketTimer);
    this.marketReadSequence++;
    this.marketPending = false;
    this.loading = false;
    this.marketTimer = setTimeout(() => { this.loadMarketIfNeeded(); }, 180);
  }

  /** 全部筛选条件使用重复参数，保留仓库和作者原值。 */
  private marketQuery(): string[][] {
    const sorts: Record<string, string> = {
      'default': 'default', 'installs': 'count', 'name': 'plugin_name', 'latest': 'latest', 'rating': 'average_rating'
    };
    const query: string[][] = [['keyword', this.searchQuery.trim()], ['sort_by', sorts[this.marketSortMode]]];
    this.selectedMarketAuthors.forEach((value: string) => { query.push(['author', value]); });
    this.selectedMarketLabels.forEach((value: string) => { query.push(['label', value]); });
    this.selectedMarketRepositories.forEach((value: string) => { query.push(['repo', value]); });
    return query;
  }

  /** 触底和末项可见统一进入此处，短屏连续补页，同一查询只允许一个续页请求。 */
  private async loadMarketIfNeeded(force: boolean = false, append: boolean = false): Promise<boolean> {
    const query = this.marketQuery();
    const key = JSON.stringify(query);
    if (append && (this.activeTabIdx !== 1 || this.marketPending || this.marketQueryKey !== key ||
      this.marketPlugins.length >= this.marketTotal || this.marketPage * 20 >= this.marketTotal)) { return false; }
    if (!force && !append && this.marketPending && this.pendingMarketKey === key) { return false; }
    if (!force && !append && this.marketLoadedOnce && this.marketQueryKey === key) { return true; }
    const generation = this.marketSessionGeneration;
    const repo = MoviePilotRepository.shared();
    const auth = repo.settingsSessionGeneration();
    const sequence = ++this.marketReadSequence;
    const current = (): boolean => this.pluginPageVisible && generation === this.marketSessionGeneration &&
      sequence === this.marketReadSequence && auth === repo.settingsSessionGeneration();
    const page = append ? this.marketPage + 1 : 1;
    this.pendingMarketKey = key;
    this.marketPending = true;
    if (this.activeTabIdx === 1 && !append) { this.loading = true; }
    try {
      const loaded = await repo.fetchPluginMarketPage(query, page, force);
      if (!current()) { return false; }
      if (!loaded) { throw new Error('市场读取失败'); }
      if (append && this.marketRevision !== loaded.revision) {
        // 读取另一客户端刚发布的新首页，避免互相强刷导致快照版本不断变化。
        this.marketLoadedOnce = false;
        this.marketPending = false;
        return await this.loadMarketIfNeeded();
      }
      if (!append) {
        this.marketUpdates = loaded.updates;
        this.reconcileMarketFacets(loaded);
        if (JSON.stringify(this.marketQuery()) !== key) {
          // 刷新后选项被移除，使用仍然有效的筛选条件重新查询首页。
          this.marketLoadedOnce = false;
          return await this.loadMarketIfNeeded();
        }
        this.marketLoadedOnce = true;
        this.marketRevision = loaded.revision;
        this.marketQueryKey = key;
        this.installedPlugins = this.mergeMarketUpdatesOntoInstalled(this.installedPlugins, loaded.updates);
      }
      this.marketPage = page;
      this.marketTotal = loaded.total;
      this.marketPlugins = append ? this.marketPlugins.concat(loaded.items) : loaded.items;
      if (!loaded.stale) { return true; }
      this.listNotice = '仓库暂时不可用，正在显示上次的插件清单。';
      this.listNoticeIsError = true;
    } catch {
      if (current()) {
        this.listNoticeIsError = true;
        this.listNotice = '插件市场加载失败，请下拉重试。';
      }
    } finally {
      if (current()) {
        this.marketPending = false;
        if (!append && this.activeTabIdx === 1) { this.loading = false; }
      }
    }
    return false;
  }

  /** 将调度条目转换为状态机快照。 */
  private static toRefreshSnapshot(item: MpSchedulerItem): PluginMarketRefreshScheduleSnapshot {
    return {
      isRunning: item.isRunning === true || item.progressEnable === true,
      startedAt: item.progressStartedAt,
      finishedAt: item.progressFinishedAt,
      success: item.progressSuccess,
      progressStatus: item.progressStatus,
      errorMessage: item.progressError
    };
  }

  /** 触发服务端运行上游插件市场刷新任务，等待结束后仅读取后端缓存快照。 */
  private async refreshUpstreamPluginMarket(): Promise<void> {
    if (this.refreshingUpstreamMarket) { return; }
    const generation = this.marketSessionGeneration;
    const repo = MoviePilotRepository.shared();
    const auth = repo.settingsSessionGeneration();
    const isCurrent = (): boolean => this.pluginPageVisible && generation === this.marketSessionGeneration &&
      auth === repo.settingsSessionGeneration();
    this.refreshingUpstreamMarket = true;
    try {
      const baseline = await repo.fetchSchedulersOrNull();
      if (!isCurrent()) { return; }
      if (baseline === null) {
        throw new Error('无法读取刷新任务状态');
      }
      const baselineItem = baseline.find((item: MpSchedulerItem) => item.id === PLUGIN_MARKET_REFRESH_JOB_ID);
      const tracker = new PluginMarketRefreshTracker(
        baselineItem ? HarmonyPluginsPage.toRefreshSnapshot(baselineItem) : undefined
      );
      const trigger = await repo.runSchedulerResult(PLUGIN_MARKET_REFRESH_JOB_ID);
      if (!isCurrent()) { return; }
      if (!trigger.ok) {
        throw new Error(trigger.message || '无法启动上游插件仓库刷新');
      }
      let taskFinished = false;
      for (let attempt = 0; attempt < 300; attempt++) {
        await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 1000); });
        if (!isCurrent()) { return; }
        const schedulers = await repo.fetchSchedulersOrNull();
        if (!isCurrent()) { return; }
        if (schedulers === null) {
          throw new Error('读取刷新任务状态失败，请稍后重试');
        }
        const task = schedulers.find((item: MpSchedulerItem) => item.id === PLUGIN_MARKET_REFRESH_JOB_ID);
        const outcome = tracker.observe(task ? HarmonyPluginsPage.toRefreshSnapshot(task) : undefined);
        if (outcome.kind === 'failed') {
          throw new Error(outcome.message);
        }
        if (outcome.kind === 'succeeded') {
          taskFinished = true;
          break;
        }
      }
      if (!taskFinished) {
        throw new Error(PLUGIN_MARKET_REFRESH_TIMEOUT_MESSAGE);
      }
      if (!isCurrent()) { return; }
      const marketRefreshed = await this.loadMarketIfNeeded(true, false);
      if (!isCurrent()) { return; }
      if (!marketRefreshed) {
        throw new Error('插件市场列表刷新失败，请稍后重试');
      }
      const installedRefreshed = await this.loadInstalled();
      if (!isCurrent()) { return; }
      if (!installedRefreshed) {
        throw new Error('已安装插件列表刷新失败，请稍后重试');
      }
      this.listNoticeIsError = false;
      this.listNotice = '上游插件仓库已刷新，插件列表已更新';
    } catch (err) {
      if (isCurrent()) {
        const rawMessage = (err as Error).message;
        const message = typeof rawMessage === 'string' ? rawMessage.trim() : '';
        this.listNoticeIsError = true;
        this.listNotice = message.length > 0 ? message : '刷新插件仓库失败，请稍后重试';
      }
    } finally {
      this.refreshingUpstreamMarket = false;
    }
  }

  private isInstalledInList(pluginId: string): boolean {
    return this.installedPlugins.some((p: MpPluginItem) => p.id === pluginId);
  }

  /** 已安装列表保留本地排序，市场直接展示服务端筛选和排序后的分页结果。 */
  private filteredPlugins(): MpPluginItem[] {
    if (this.activeTabIdx === 1) { return this.marketPlugins; }
    const src = this.installedPlugins;
    const q = this.searchQuery.trim().toLowerCase();
    const searched: MpPluginItem[] = !q
      ? src.slice()
      : src.filter((p: MpPluginItem) =>
        `${p.pluginName} ${p.pluginDesc} ${p.pluginAuthor} ${p.pluginLabel ?? ''} ${p.id}`.toLowerCase().includes(q)
      );
    if (this.activeTabIdx === 0) {
      const matching = new Map<string, MpPluginItem>();
      searched.forEach((item: MpPluginItem) => {
        if (!matching.has(item.id)) { matching.set(item.id, item); }
      });
      const ordered: MpPluginItem[] = [];
      mergeInstalledPluginOrder(this.installedOrder, searched.map((item: MpPluginItem) => item.id))
        .forEach((id: string) => { const item = matching.get(id); if (item) { ordered.push(item); } });
      return ordered;
    }
    return searched;
  }

  /** 冻结搜索可见项和认证代次，其他插件的槽位不会进入拖动列表。 */
  private openInstalledOrder(): void {
    const items = this.filteredPlugins();
    if (this.activeTabIdx !== 0 || items.length < 2) { return; }
    this.orderDraft = items;
    this.orderError = '';
    this.originalVisibleOrder = items.map((item: MpPluginItem) => item.id);
    this.draftAuth = MoviePilotRepository.shared().settingsSessionGeneration();
    this.showInstalledOrderSheet = true;
  }

  /** 处理系统报告的最终索引，保持每行稳定插件 ID。 */
  private moveInstalledOrder(from: number, to: number): void {
    if (from < 0 || to < 0 || from >= this.orderDraft.length || to >= this.orderDraft.length || from === to) { return; }
    const moved = this.orderDraft.slice();
    moved.splice(to, 0, moved.splice(from, 1)[0]);
    this.orderDraft = moved;
  }

  /** 确认只更改当前筛选的槽位，写入失败时保留拖动草稿。 */
  private async saveInstalledOrder(): Promise<void> {
    if (this.savingOrder) { return; }
    const repo = MoviePilotRepository.shared();
    if (this.draftAuth !== repo.settingsSessionGeneration()) {
      this.showInstalledOrderSheet = false;
      return;
    }
    this.savingOrder = true;
    this.orderError = '';
    const generation = this.marketSessionGeneration;
    const auth = this.draftAuth;
    const order = mergeInstalledPluginOrder(this.installedOrder, this.installedPlugins.map((item: MpPluginItem) => item.id));
    const ids = replaceInstalledPluginSlots(order, this.originalVisibleOrder, this.orderDraft.map((item: MpPluginItem) => item.id));
    const saved = await this.persistInstalledOrder(ids);
    this.savingOrder = false;
    if (generation !== this.marketSessionGeneration || auth !== repo.settingsSessionGeneration()) { return; }
    if (!saved) { this.orderError = '保存插件顺序失败，请重试。'; return; }
    this.installedOrder = mergeInstalledPluginOrder(ids, this.installedOrder);
    if (this.installedOrder.length > ids.length) { this.persistInstalledOrder(this.installedOrder); }
    this.showInstalledOrderSheet = false;
  }

  /** 在系统半模态中使用原生 List 行拖动，避免与卡片长按菜单冲突。 */
  @Builder
  private installedOrderSheet() {
    Column({ space: 10 }) {
      HarmonySheetHeader({
        title: '调整插件顺序',
        cancelText: '取消',
        actionText: this.savingOrder ? '正在保存…' : '保存',
        onCancel: () => { if (!this.savingOrder) { this.showInstalledOrderSheet = false; } },
        onAction: () => this.saveInstalledOrder()
      })
      if (this.orderError.length > 0) {
        Text(this.orderError).fontSize(13).fontColor('#E84855').width('100%')
      }
      List({ space: 4 }) {
        ForEach(this.orderDraft, (item: MpPluginItem) => {
          ListItem() {
            Row({ space: 8 }) {
              Text(item.pluginName || item.id).fontSize(16).layoutWeight(1).maxLines(2)
                .fontColor(mpPrimaryText(this.isDark))
              SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(18)
                .fontColor([mpSecondaryText(this.isDark)])
            }.width('100%').padding(12)
          }
        }, (item: MpPluginItem) => item.id)
          .onMove((from: number, to: number) => this.moveInstalledOrder(from, to))
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').padding(16)
  }


  private async handleInstallPlugin(pl: MpPluginItem, force: boolean = false): Promise<void> {
    if (this.installingId.length > 0) { return; }
    const isUpdate = Boolean(pl.hasUpdate);
    this.installingId = pl.id;
    this.listNotice = '';
    this.listNoticeIsError = false;
    const ok = await MoviePilotRepository.shared().installPlugin(pl.id, pl.repoUrl ?? '', force);
    this.installingId = '';
    const verb = isUpdate ? '更新' : (force ? '重新安装' : '安装');
    this.listNoticeIsError = !ok;
    this.listNotice = ok ? `已${verb}插件「${pl.pluginName}」` : `${verb}插件「${pl.pluginName}」失败`;
    if (ok) {
      this.showMarketDetailSheet = false;
      this.marketDetailTarget = null;
      await this.reloadAfterPluginMutation(pl.id, pl.sourcePluginId);
    }
  }

  private async handleResetActivePlugin(): Promise<void> {
    const pl = this.activePlugin;
    if (!pl || this.actionBusy) { return; }
    this.actionBusy = true;
    const ok = await MoviePilotRepository.shared().resetPlugin(pl.id);
    this.actionBusy = false;
    this.saveNotice = ok ? `已重置插件「${pl.pluginName}」数据与配置` : '重置插件失败';
    if (ok) {
      await this.openPluginDetail(pl);
    }
  }

  private confirmResetPluginItem(pl: MpPluginItem): void {
    this.getUIContext().showAlertDialog({
      title: '重置插件',
      message: `确定要重置插件「${pl.pluginName}」的配置与缓存数据吗？此操作不可撤销。`,
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '确认重置',
        fontColor: '#F29B38',
        action: () => {
          MoviePilotRepository.shared().resetPlugin(pl.id).then((ok: boolean) => {
            this.listNoticeIsError = !ok;
            this.listNotice = ok ? `已重置插件「${pl.pluginName}」` : `重置插件「${pl.pluginName}」失败`;
          });
        }
      }
    });
  }

  private confirmUninstallPluginItem(pl: MpPluginItem): void {
    this.getUIContext().showAlertDialog({
      title: '卸载插件',
      message: `确定要卸载插件「${pl.pluginName}」吗？卸载后插件配置与运行任务将被移除。`,
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '确认卸载',
        fontColor: '#E84855',
        action: () => {
          this.executeUninstallPlugin(pl);
        }
      }
    });
  }

  private confirmUninstallActivePlugin(): void {
    const pl = this.activePlugin;
    if (!pl) { return; }
    this.confirmUninstallPluginItem(pl);
  }

  private async executeUninstallPlugin(pl: MpPluginItem): Promise<void> {
    this.actionBusy = true;
    const ok = await MoviePilotRepository.shared().uninstallPlugin(pl.id);
    this.actionBusy = false;
    if (ok) {
      this.activePlugin = null;
      this.syncDetailBackFlag(false);
      this.listNoticeIsError = false;
      this.listNotice = `已卸载插件「${pl.pluginName}」`;
      await Promise.all([this.loadInstalled(), this.loadMarketIfNeeded(true)]);
    } else {
      this.saveNotice = '卸载插件失败，请检查后端状态';
    }
  }

  private async openPluginDetail(pl: MpPluginItem, openConfigFirst: boolean = false): Promise<void> {
    const targetSurface = (pl.hasPage && !openConfigFirst) ? 'dataPage' : 'config';
    if (pl.renderMode.toLowerCase() === 'vue') {
      HarmonyPluginCapsuleManager.shared().openPlugin(
        pl.id,
        pl.pluginName,
        targetSurface,
        pl.hasPage,
        pl.iconUrl ?? ''
      );
      return;
    }
    this.activePlugin = pl;
    this.syncDetailBackFlag(true);
    this.chromeTitle = pl.pluginName;
    this.chromeActions = [];
    this.saveNotice = '';
    this.forceWebView = false;
    this.usingLegacyFallback = false;
    this.detailTabIndex = (pl.hasPage && !openConfigFirst) ? 0 : 1;
    this.loadingDetail = true;
    const repo = MoviePilotRepository.shared();
    try {
      const res = await Promise.all([
        repo.fetchPluginFormJson(pl.id),
        pl.hasPage ? repo.fetchPluginPageJson(pl.id) : Promise.resolve('{}')
      ]);
      this.activeFormDoc = res[0];
      this.activePageDoc = res[1];
    } catch {
      this.activeFormDoc = '{}';
      this.activePageDoc = '{}';
    }
    this.loadingDetail = false;
    if (this.isDetectedVuePlugin()) {
      this.activePlugin = null;
      this.syncDetailBackFlag(false);
      HarmonyPluginCapsuleManager.shared().openPlugin(
        pl.id,
        pl.pluginName,
        targetSurface,
        pl.hasPage,
        pl.iconUrl ?? ''
      );
    }
  }

  private isDetectedVuePlugin(): boolean {
    if (!this.activePlugin) { return false; }
    if (this.activePlugin.renderMode.toLowerCase() === 'vue') { return true; }
    return this.activeFormDoc.includes('"render_mode":"vue"') || this.activeFormDoc.includes('"render_mode": "vue"')
      || this.activePageDoc.includes('"render_mode":"vue"') || this.activePageDoc.includes('"render_mode": "vue"');
  }

  private isActivePluginVue(): boolean {
    return this.forceWebView || this.isDetectedVuePlugin();
  }

  private shouldHideAppTopBar(): boolean {
    return this.isDetectedVuePlugin() && !this.usingLegacyFallback;
  }

  private closePluginDetail(): void {
    if (this.isActivePluginVue() && this.vueChromeController.requestClose()) {
      return;
    }
    this.activePlugin = null;
    this.syncDetailBackFlag(false);
    this.chromeTitle = '';
    this.chromeActions = [];
    this.forceWebView = false;
    this.usingLegacyFallback = false;
  }

  private openActionSheetForPlugin(pl: MpPluginItem): void {
    this.actionTargetPlugin = pl;
    this.showPluginActionSheet = true;
  }

  private async handleReloadPluginItem(pl: MpPluginItem): Promise<void> {
    if (this.actionBusy) { return; }
    this.actionBusy = true;
    const res = await MoviePilotRepository.shared().reloadPlugin(pl.id);
    this.actionBusy = false;
    this.listNoticeIsError = !res.ok;
    this.listNotice = res.ok ? `已重新加载插件「${pl.pluginName}」` : res.message;
    if (res.ok) {
      await this.loadInstalled();
    }
  }

  /** 打开或刷新插件日志快照，并在请求结束或失败后释放加载状态。 */
  private async openLogsForPlugin(pl: MpPluginItem): Promise<void> {
    this.logTargetPlugin = pl;
    this.pluginLogLines = [];
    this.loadingPluginLogs = true;
    this.showPluginLogSheet = true;
    try {
      this.pluginLogLines = await MoviePilotRepository.shared().fetchPluginLogs(pl.id, 200);
    } finally {
      this.loadingPluginLogs = false;
    }
  }

  private async refreshPluginLogs(): Promise<void> {
    const pl = this.logTargetPlugin;
    if (!pl) {
      this.refreshingPluginLogs = false;
      return;
    }
    this.loadingPluginLogs = true;
    try {
      this.pluginLogLines = await MoviePilotRepository.shared().fetchPluginLogs(pl.id, 200);
    } finally {
      this.loadingPluginLogs = false;
      this.refreshingPluginLogs = false;
    }
  }

  /** 用日志级别区分正文颜色，保留原始文本内容。 */
  private logLineColor(line: string): ResourceColor {
    const upper = line.toUpperCase();
    if (upper.includes('ERROR') || upper.includes('CRITICAL')) { return '#E84855'; }
    if (upper.includes('WARN')) { return '#F29B38'; }
    if (upper.includes('DEBUG')) { return mpSecondaryText(this.isDark); }
    return mpPrimaryText(this.isDark);
  }

  @Builder
  private pluginActionSheetBuilder() {
    Column({ space: 12 }) {
      if (this.actionTargetPlugin) {
        HarmonySheetHeader({
          title: this.actionTargetPlugin.pluginName,
          cancelText: '关闭',
          onCancel: () => { this.showPluginActionSheet = false; }
        })

        Row({ space: 10 }) {
          HarmonyPluginCardIcon({
            iconUrl: this.actionTargetPlugin.iconUrl,
            pluginName: this.actionTargetPlugin.pluginName
          })
          Column({ space: 3 }) {
            Text(`v${this.actionTargetPlugin.pluginVersion || '1.0.0'} · 作者 ${this.actionTargetPlugin.pluginAuthor || 'MoviePilot'}`)
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
            if (this.actionTargetPlugin.pluginDesc.length > 0) {
              Text(this.actionTargetPlugin.pluginDesc)
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
                .maxLines(2)
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        CinematicPanel({ panelPadding: 6, cornerRadius: 18 }) {
          Column() {
            if (this.actionTargetPlugin.hasUpdate) {
              Row({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.arrow_up_circle')).fontSize(17).fontColor(['#F29B38'])
                Text('更新至最新版本').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#F29B38').layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 13, bottom: 13 })
              .onClick(() => {
                const target = this.actionTargetPlugin;
                this.showPluginActionSheet = false;
                if (target) { this.handleInstallPlugin(target, true); }
              })
              Divider().color(HarmonyThemeColors.divider(this.isDark))
            }

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.checkmark_shield')).fontSize(17).fontColor([mpPrimaryText(this.isDark)])
              Text('关于与来源绑定').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 13, bottom: 13 })
            .onClick(() => {
              const target = this.actionTargetPlugin;
              this.showPluginActionSheet = false;
              if (target) {
                this.aboutTargetPlugin = target;
                this.aboutTargetOwner = MoviePilotRepository.shared().settingsSessionGeneration();
                setTimeout(() => { this.showPluginAboutSheet = true; }, 140);
              }
            })
            Divider().color(HarmonyThemeColors.divider(this.isDark))

            if (this.actionTargetPlugin.hasPage) {
              Row({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.doc_plaintext')).fontSize(17).fontColor([this.accentHex])
                Text('打开数据页').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 13, bottom: 13 })
              .onClick(() => {
                const target = this.actionTargetPlugin;
                this.showPluginActionSheet = false;
                if (target) { this.openPluginDetail(target, false); }
              })
              Divider().color(HarmonyThemeColors.divider(this.isDark))
            }

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.slider_horizontal_2')).fontSize(17).fontColor([mpPrimaryText(this.isDark)])
              Text('参数配置').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 13, bottom: 13 })
            .onClick(() => {
              const target = this.actionTargetPlugin;
              this.showPluginActionSheet = false;
              if (target) { this.openPluginDetail(target, true); }
            })
            Divider().color(HarmonyThemeColors.divider(this.isDark))

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.doc_text')).fontSize(17).fontColor([mpPrimaryText(this.isDark)])
              Text('查看插件日志').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 13, bottom: 13 })
            .onClick(() => {
              const target = this.actionTargetPlugin;
              this.showPluginActionSheet = false;
              if (target) {
                setTimeout(() => { this.openLogsForPlugin(target); }, 140);
              }
            })
            Divider().color(HarmonyThemeColors.divider(this.isDark))

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(17).fontColor([mpPrimaryText(this.isDark)])
              Text('重新加载插件').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 13, bottom: 13 })
            .onClick(() => {
              const target = this.actionTargetPlugin;
              this.showPluginActionSheet = false;
              if (target) { this.handleReloadPluginItem(target); }
            })
            Divider().color(HarmonyThemeColors.divider(this.isDark))

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.arrow_counterclockwise')).fontSize(17).fontColor(['#F29B38'])
              Text('重置插件数据').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#F29B38').layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 13, bottom: 13 })
            .onClick(() => {
              const target = this.actionTargetPlugin;
              this.showPluginActionSheet = false;
              if (target) {
                setTimeout(() => { this.confirmResetPluginItem(target); }, 120);
              }
            })
            Divider().color(HarmonyThemeColors.divider(this.isDark))

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.trash')).fontSize(17).fontColor(['#E84855'])
              Text('卸载此插件').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#E84855').layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 13, bottom: 13 })
            .onClick(() => {
              const target = this.actionTargetPlugin;
              this.showPluginActionSheet = false;
              if (target) {
                setTimeout(() => { this.confirmUninstallPluginItem(target); }, 120);
              }
            })
          }
        }
      }
    }
    .padding({ left: 20, right: 20, top: 14, bottom: 28 })
    .width('100%')
  }

  @Builder
  private pluginAboutSheetBuilder() {
    if (this.aboutTargetPlugin) {
      PluginAboutSheet({
        isDark: this.isDark,
        accentHex: this.accentHex,
        owner: this.aboutTargetOwner,
        isSuperuser: this.isSuperuser,
        plugin: this.aboutTargetPlugin,
        onClose: () => { this.showPluginAboutSheet = false; },
        onChanged: () => { this.loadInstalled(); }
      })
    }
  }

  @Builder
  private pluginLogSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.logTargetPlugin ? `${this.logTargetPlugin.pluginName} · 日志` : '插件日志',
        cancelText: '关闭',
        actionText: '',
        onCancel: () => { this.showPluginLogSheet = false; }
      })

      if (this.loadingPluginLogs && this.pluginLogLines.length === 0) {
        Column({ space: 8 }) {
          LoadingProgress().width(28).height(28).color(this.accentHex)
          Text('正在读取插件日志…').fontSize(12).fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.pluginLogLines.length === 0) {
        Refresh({ refreshing: $$this.refreshingPluginLogs }) {
          Scroll() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.doc_plaintext')).fontSize(34).fontColor([mpSecondaryText(this.isDark)])
              Text('当前插件暂无输出日志记录').fontSize(14).fontColor(mpSecondaryText(this.isDark))
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        }
        .onRefreshing(() => { this.refreshPluginLogs(); })
        .layoutWeight(1)
      } else {
        Refresh({ refreshing: $$this.refreshingPluginLogs }) {
          Scroll() {
            Column({ space: 6 }) {
              ForEach(this.pluginLogLines, (ln: string, idx: number) => {
                Text(ln)
                  .fontSize(12)
                  .fontColor(this.logLineColor(ln))
                  .width('100%')
              }, (ln: string, idx: number) => `${idx}_${ln.length}`)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(12)
          }
          .align(Alignment.TopStart)
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .borderRadius(16)
          .width('100%')
          .height('100%')
        }
        .onRefreshing(() => { this.refreshPluginLogs(); })
        .layoutWeight(1)
      }
    }
    .padding({ left: 20, right: 20, top: 14, bottom: 24 })
    .width('100%')
    .height('100%')
  }

  @Builder
  private marketDetailSheetBuilder() {
    Column({ space: 14 }) {
      if (this.marketDetailTarget) {
        HarmonySheetHeader({
          title: '插件详情',
          cancelText: '关闭',
          onCancel: () => { this.showMarketDetailSheet = false; }
        })

        Scroll() {
          Column({ space: 14 }) {
        Row({ space: 12 }) {
          HarmonyPluginCardIcon({
            iconUrl: this.marketDetailTarget.iconUrl,
            pluginName: this.marketDetailTarget.pluginName
          })
          Column({ space: 4 }) {
            Row({ space: 6 }) {
              Text(this.marketDetailTarget.pluginName)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(mpPrimaryText(this.isDark))
                .maxLines(1)
                .layoutWeight(1)
              if (this.marketDetailTarget.pluginVersion.length > 0) {
                NativeAdaptiveBadge({ text: `v${this.marketDetailTarget.pluginVersion}`, tintHex: this.accentHex })
              }
            }.width('100%')
            Text(`作者：${this.marketDetailTarget.pluginAuthor || 'MoviePilot'}`)
              .fontSize(12)
              .fontColor(mpSecondaryText(this.isDark))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        if (this.marketDetailTarget.pluginDesc.length > 0) {
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Text(this.marketDetailTarget.pluginDesc)
              .fontSize(14)
              .lineHeight(20)
              .fontColor(mpPrimaryText(this.isDark))
              .width('100%')
          }
        }

        Column({ space: 10 }) {
          Button(
            this.installingId === this.marketDetailTarget.id
              ? (this.marketDetailTarget.hasUpdate ? '正在更新…' : '正在安装…')
              : (this.marketDetailTarget.hasUpdate
                ? '更新插件'
                : ((this.marketDetailTarget.installed || this.isInstalledInList(this.marketDetailTarget.id)) ? '重新安装' : '安装插件'))
          )
            .width('100%')
            .height(46)
            .borderRadius(23)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .backgroundColor(this.marketDetailTarget.hasUpdate ? '#F29B38' : this.accentHex)
            .enabled(this.installingId.length === 0)
            .onClick(() => {
              const target = this.marketDetailTarget;
              if (target) {
                const needForce = Boolean(target.hasUpdate || target.installed || this.isInstalledInList(target.id));
                this.handleInstallPlugin(target, needForce);
              }
            })

          if (this.isInstalledInList(this.marketDetailTarget.id)) {
            Button('打开插件配置')
              .width('100%')
              .height(42)
              .borderRadius(21)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .onClick(() => {
                const target = this.marketDetailTarget;
                this.showMarketDetailSheet = false;
                if (target) {
                  const installed = this.installedPlugins.find((x: MpPluginItem) => x.id === target.id);
                  if (installed) { this.openPluginDetail(installed); }
                }
              })
          }
        }
        .width('100%')
        .padding({ top: 4 })
          }.width('100%').padding({ bottom: 20 })
        }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      }
    }
    .padding({ left: 20, right: 20, top: 14, bottom: 28 })
    .width('100%')
    .height('100%')
  }

  @Builder
  private marketFacetOptionRow(option: PluginMarketFacetOption) {
    Row({ space: 10 }) {
      SymbolGlyph($r(this.currentMarketFacetValues().indexOf(option.key) >= 0
        ? 'sys.symbol.checkmark_circle_fill' : 'sys.symbol.circle'))
        .fontSize(21)
        .fontColor([this.currentMarketFacetValues().indexOf(option.key) >= 0
          ? this.accentHex : mpSecondaryText(this.isDark)])
      Text(option.label)
        .fontSize(14)
        .fontColor(mpPrimaryText(this.isDark))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 11, bottom: 11 })
    .borderRadius(14)
    .backgroundColor(this.currentMarketFacetValues().indexOf(option.key) >= 0
      ? HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '16')
      : HarmonyThemeColors.chipFill(this.isDark))
    .onClick(() => { this.toggleMarketFacetOption(option.key); })
  }

  @Builder
  private marketFacetSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: `${this.marketFacetTitle()}（多选）`,
        cancelText: '完成',
        actionText: '清空本维度',
        actionEnabled: this.marketFacetSelectedCount(this.marketFacetKind) > 0,
        onCancel: () => { this.showMarketFacetSheet = false; },
        onAction: () => { this.clearCurrentMarketFacet(); }
      })

      if (this.currentMarketFacetOptions().length === 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(30).fontColor([mpSecondaryText(this.isDark)])
          Text(`暂无可用${this.marketFacetTitle()}选项`)
            .fontSize(14)
            .fontColor(mpSecondaryText(this.isDark))
          Text('选项来自完整插件市场快照，刷新后会自动同步。')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.currentMarketFacetOptions(), (option: PluginMarketFacetOption) => {
              this.marketFacetOptionRow(option)
            }, (option: PluginMarketFacetOption) => option.key)
          }
          .width('100%')
          .padding({ left: 20, right: 20, bottom: 20 })
        }
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')
      }
    }
    .padding({ left: 20, right: 20, top: 14, bottom: 24 })
    .width('100%')
    .height('100%')
  }

  /** 筛选项保持单行横滑，清除图标固定在尾部，窄屏与大字号均不挤出可视区域。 */
  @Builder
  private marketFacetPillsBuilder() {
    Row({ space: 6 }) {
      Scroll() {
        Row({ space: 8 }) {
          NativeAdaptivePill({
            title: this.marketFacetSelectedCount('author') > 0
              ? `作者 ${this.marketFacetSelectedCount('author')}` : '作者',
            selected: this.marketFacetSelectedCount('author') > 0,
            trailingSymbol: 'sys.symbol.chevron_down',
            onTap: () => { this.openMarketFacetSheet('author'); }
          })
          NativeAdaptivePill({
            title: this.marketFacetSelectedCount('label') > 0
              ? `标签 ${this.marketFacetSelectedCount('label')}` : '标签',
            selected: this.marketFacetSelectedCount('label') > 0,
            trailingSymbol: 'sys.symbol.chevron_down',
            onTap: () => { this.openMarketFacetSheet('label'); }
          })
          NativeAdaptivePill({
            title: this.marketFacetSelectedCount('repository') > 0
              ? `仓库 ${this.marketFacetSelectedCount('repository')}` : '仓库',
            selected: this.marketFacetSelectedCount('repository') > 0,
            trailingSymbol: 'sys.symbol.chevron_down',
            onTap: () => { this.openMarketFacetSheet('repository'); }
          })
        }
        .constraintSize({ minHeight: 44 })
      }
      .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .layoutWeight(1)
      if (this.isSuperuser) {
        Button({ type: ButtonType.Circle }) {
          Stack() {
            if (this.refreshingUpstreamMarket) {
              LoadingProgress().width(18).height(18).color(this.accentHex)
            } else {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(18)
                .fontColor([this.accentHex])
            }
          }
          .width(34)
          .height(34)
          .borderRadius(17)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '16'))
        }
        .width(44)
        .height(44)
        .padding(5)
        .backgroundColor(Color.Transparent)
        .enabled(!this.refreshingUpstreamMarket)
        .accessibilityText(this.refreshingUpstreamMarket ? '正在刷新上游插件仓库' : '刷新上游插件仓库')
        .onClick(() => { this.refreshUpstreamPluginMarket(); })
      }
      if (pluginMarketFacetSelectionCount(this.currentMarketFacetSelection()) > 0) {
        Button({ type: ButtonType.Circle }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(14)
              .fontColor([this.accentHex])
          }
          .width(34)
          .height(34)
          .borderRadius(17)
          .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '16'))
        }
        .width(44)
        .height(44)
        .padding(5)
        .backgroundColor(Color.Transparent)
        .accessibilityText('清除全部市场筛选')
        .onClick(() => { this.clearAllMarketFacets(); })
      }
    }
    .padding({ left: 16, right: 16 })
    .width('100%')
  }

  @Builder
  private pluginListBodyBuilder(items: MpPluginItem[]) {
    if (items.length === 0) {
      Refresh({ refreshing: $$this.refreshing }) {
        Scroll() {
          Column({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.puzzle')).fontSize(38).fontColor([mpSecondaryText(this.isDark)])
            Text(this.activeTabIdx === 1 && pluginMarketFacetSelectionCount(this.currentMarketFacetSelection()) > 0
              ? '当前筛选条件下没有匹配的插件' : '暂无匹配的插件条目')
              .fontSize(14).fontColor(mpSecondaryText(this.isDark))
            if (this.activeTabIdx === 1 && pluginMarketFacetSelectionCount(this.currentMarketFacetSelection()) > 0) {
              Text('请调整作者、标签或仓库；搜索关键词会继续叠加筛选。')
                .fontSize(12).fontColor(mpSecondaryText(this.isDark))
              Button('清空全部筛选')
                .height(36)
                .fontColor(this.accentHex)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .onClick(() => { this.clearAllMarketFacets(); })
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
        const task = this.activeTabIdx === 0 ? this.loadInstalled() : this.loadMarketIfNeeded(true);
        task.finally(() => { this.refreshing = false; });
      })
      .layoutWeight(1)
    } else {
      Refresh({ refreshing: $$this.refreshing }) {
        Grid() {
        ForEach(items, (pl: MpPluginItem) => {
          GridItem() {
            HarmonyPluginCard({
              plugin: pl,
              isInstalledContext: this.activeTabIdx === 0,
              isInstalledInList: this.isInstalledInList(pl.id),
              isInstalling: this.installingId === pl.id,
              onCardTap: () => {
                if (this.activeTabIdx === 0) {
                  this.openPluginDetail(pl);
                } else {
                  this.marketDetailTarget = pl;
                  this.showMarketDetailSheet = true;
                }
              },
              onCardLongPress: () => {},
              onInstallOrUpdate: () => {
                this.handleInstallPlugin(pl, Boolean(this.activeTabIdx === 0 || pl.hasUpdate));
              },
              onMoreTap: () => {
                this.openActionSheetForPlugin(pl);
              }
            })
          }
          .onVisibleAreaChange([0.0, 0.5], (visible: boolean) => {
            if (visible && pl.id === this.marketPlugins[this.marketPlugins.length - 1]?.id) {
              this.loadMarketIfNeeded(false, true);
            }
          })
        }, (pl: MpPluginItem) => `${this.activeTabIdx}_${pl.id}_${this.isInstalledInList(pl.id)}_${Boolean(pl.hasUpdate)}_${this.installingId === pl.id}`)
      }
      .cachedCount(6)
      .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
      .columnsGap(10)
      .rowsGap(10)
      .padding({ left: 16, right: 16, top: 2, bottom: 112 })
      .scrollBar(BarState.Off)
      .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
        HarmonyBottomNavScrollBridge.reportScrollDelta(
          'plugins',
          scrollOffset,
          scrollState === ScrollState.Scroll,
          scrollState === ScrollState.Fling
        );
      })
      .onReachStart(() => {
        HarmonyBottomNavScrollBridge.reportReachBoundary('plugins', 'start');
      })
      .onReachEnd(() => {
        HarmonyBottomNavScrollBridge.reportReachBoundary('plugins', 'end');
        this.loadMarketIfNeeded(false, true);
      })
      .width('100%')
      .height('100%')
      }
      .onRefreshing(() => {
        const task = this.activeTabIdx === 0 ? this.loadInstalled() : this.loadMarketIfNeeded(true);
        task.finally(() => { this.refreshing = false; });
      })
      .layoutWeight(1)
    }
  }

  build() {
    if (this.activePlugin) {
      Column({ space: this.shouldHideAppTopBar() ? 0 : 8 }) {
        if (!this.shouldHideAppTopBar()) {
          NativeBackHeader({
            title: this.chromeTitle || this.activePlugin.pluginName,
            trailingText: this.chromeActions.length > 0 ? this.chromeActions[0].title : '',
            onBack: () => this.closePluginDetail(),
            onTrailingClick: () => {
              if (this.chromeActions.length > 0) {
                this.vueChromeController.invokeAction(this.chromeActions[0].id);
              }
            }
          })

          // 插件管理动作条（重置与卸载）
          Row({ space: 8 }) {
            if (this.activePlugin.pluginVersion.length > 0) {
              NativeAdaptiveBadge({ text: `v${this.activePlugin.pluginVersion}`, tintHex: this.accentHex })
            }
            Blank()
            NativeAdaptivePill({
              title: '重置插件',
              selected: false,
              onTap: () => { this.handleResetActivePlugin(); }
            })
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.trash')).fontSize(13).fontColor(['#E84855'])
              Text('卸载').fontSize(12).fontWeight(FontWeight.Medium).fontColor('#E84855')
            }
            .padding({ left: 10, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
            .onClick(() => this.confirmUninstallActivePlugin())
          }
          .width('100%')
          .padding({ left: 16, right: 16 })

          if (this.saveNotice.length > 0) {
            Text(this.saveNotice)
              .fontSize(12)
              .fontColor('#34C759')
              .padding({ left: 16, right: 16 })
              .width('100%')
          }
        }

        if (!this.isActivePluginVue() && this.activePlugin.hasPage) {
          HarmonyPillTabBar({
            tabs: ['数据页', '参数配置'],
            selectedIndex: this.detailTabIndex,
            onSelect: (idx: number) => { this.detailTabIndex = idx; }
          })
        }

        if (this.loadingDetail) {
          Scroll() {
            Column() {
              HarmonyPluginSheetSkeleton()
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
          }
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
          .width('100%')
          .layoutWeight(1)
        } else if (this.activePlugin.hasPage && this.detailTabIndex === 0) {
          NativePluginDataPageView({
            pluginId: this.activePlugin.id,
            documentJson: this.forceWebView ? '{"render_mode":"vue"}' : this.activePageDoc,
            serverUrl: this.serverUrl,
            authToken: MoviePilotRepository.shared().token,
            userName: this.userName,
            userAvatar: this.userAvatar,
            isSuperuser: this.isSuperuser,
            pluginHasPage: this.activePlugin.hasPage,
            chromeController: this.vueChromeController,
            onChromeTitleChange: (t: string) => { this.chromeTitle = t; },
            onChromeActionsChange: (acts: VueChromeAction[]) => { this.chromeActions = acts; },
            onLegacyFallbackChange: (legacy: boolean) => { this.usingLegacyFallback = legacy; },
            onRequestDismiss: () => {
              this.activePlugin = null;
              this.syncDetailBackFlag(false);
              this.usingLegacyFallback = false;
            }
          }).layoutWeight(1)
        } else {
          NativePluginHostView({
            pluginName: this.activePlugin.id,
            documentJson: this.forceWebView ? '{"render_mode":"vue"}' : this.activeFormDoc,
            serverUrl: this.serverUrl,
            authToken: MoviePilotRepository.shared().token,
            userName: this.userName,
            userAvatar: this.userAvatar,
            isSuperuser: this.isSuperuser,
            pluginHasPage: this.activePlugin.hasPage,
            chromeController: this.vueChromeController,
            onChromeTitleChange: (t: string) => { this.chromeTitle = t; },
            onChromeActionsChange: (acts: VueChromeAction[]) => { this.chromeActions = acts; },
            onLegacyFallbackChange: (legacy: boolean) => { this.usingLegacyFallback = legacy; },
            onRequestDismiss: () => {
              this.activePlugin = null;
              this.syncDetailBackFlag(false);
              this.usingLegacyFallback = false;
            },
            onSaveFullModel: async (fullJson: string) => {
              if (this.activePlugin) {
                const ok = await MoviePilotRepository.shared().savePluginFormModel(this.activePlugin.id, fullJson);
                this.saveNotice = ok ? '插件配置已保存至 MoviePilot' : '保存失败，请检查服务端状态';
              }
            }
          }).layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ top: this.shouldHideAppTopBar() ? Math.max(8, this.safeTopVp) : 0 })
    } else {
      Column({ space: 10 }) {
        NativeBackHeader({
          title: '插件中心',
          onBack: () => this.onBack()
        })

        HarmonyPillTabBar({
          tabs: [
            (this.loading && this.activeTabIdx === 0 && this.installedPlugins.length === 0)
              ? '已安装'
              : `已安装 (${this.installedPlugins.length})`,
            ((this.loading && this.activeTabIdx === 1 && this.marketPlugins.length === 0) || (!this.marketLoadedOnce && this.marketPlugins.length === 0))
              ? '插件市场'
              : `插件市场 (${this.marketTotal})`
          ],
          selectedIndex: this.activeTabIdx,
          onSelect: (idx: number) => {
            this.activeTabIdx = idx;
            if (idx === 1) { this.loadMarketIfNeeded(); }
          }
        })

        Row() {
          HarmonyFormSearchBar({
            value: this.searchQuery,
            placeholder: '搜索插件名称、作者或标签…',
            onChange: (v: string) => { this.searchQuery = v; this.queueMarketQuery(); }
          }).layoutWeight(1)
          if (this.activeTabIdx === 0 && this.filteredPlugins().length >= 2) {
            NativeAdaptivePill({ title: '排序', onTap: () => this.openInstalledOrder() })
          }
        }.padding({ left: 16, right: 16 })

        if (this.activeTabIdx === 1) {
          this.marketFacetPillsBuilder()
          Scroll() {
            Row({ space: 8 }) {
              ForEach(PLUGIN_MARKET_SORT_OPTIONS, (opt: MpPluginMarketSortOption) => {
                NativeAdaptivePill({
                  title: opt.label,
                  selected: this.marketSortMode === opt.id,
                  onTap: () => { this.marketSortMode = opt.id; this.queueMarketQuery(); }
                })
              }, (opt: MpPluginMarketSortOption) => opt.id)
            }
            .padding({ left: 16, right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (this.listNotice.length > 0) {
          Text(this.listNotice)
            .fontSize(12)
            .fontColor(this.listNoticeIsError ? (this.isDark ? '#FF453A' : '#D93025') : '#34C759')
            .padding({ left: 16, right: 16 })
            .width('100%')
        }

        if (this.loading && (this.activeTabIdx === 0 ? this.installedPlugins.length === 0 : this.marketPlugins.length === 0)) {
          HarmonyCardGridSkeleton({
            variant: 'plugin',
            fillViewport: true,
            bottomPadding: 44
          })
        } else {
          this.pluginListBodyBuilder(this.filteredPlugins())
        }

        Blank().width(0).height(0).bindSheet($$this.showInstalledOrderSheet, this.installedOrderSheet(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          blurStyle: BlurStyle.COMPONENT_THIN,
          dragBar: true,
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))

        Blank().width(0).height(0).bindSheet($$this.showMarketFacetSheet, this.marketFacetSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          blurStyle: BlurStyle.COMPONENT_THIN,
          dragBar: true,
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))

        Blank().width(0).height(0).bindSheet($$this.showPluginActionSheet, this.pluginActionSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: [SheetSize.LARGE],
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          blurStyle: BlurStyle.COMPONENT_THIN,
          dragBar: true,
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))

        Blank().width(0).height(0).bindSheet($$this.showPluginAboutSheet, this.pluginAboutSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: [SheetSize.LARGE],
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          blurStyle: BlurStyle.COMPONENT_THIN,
          dragBar: true,
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))

        Blank().width(0).height(0).bindSheet($$this.showPluginLogSheet, this.pluginLogSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: [SheetSize.LARGE],
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          blurStyle: BlurStyle.COMPONENT_THIN,
          dragBar: true,
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))

        Blank().width(0).height(0).bindSheet($$this.showMarketDetailSheet, this.marketDetailSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
          detents: [SheetSize.LARGE],
          preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
          blurStyle: BlurStyle.COMPONENT_THIN,
          dragBar: true,
          showClose: false,
          backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
        }))
      }
      .width('100%')
      .height('100%')
    }
  }
}

@Component
struct HarmonySettingsRow {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop title: string = '';
  @Prop sub: string = '';
  @Prop loadingSub: boolean = false;
  @Prop symbolName: string = '';
  @Prop symbolTint: string = '';
  @Prop logoKind: string = '';
  @Prop logoValue: string = '';
  onTap: () => void = () => {};

  build() {
    Row({ space: 12 }) {
      if (this.logoKind.length > 0) {
        HarmonyEntityLogo({
          kind: this.logoKind,
          value: this.logoValue,
          logoSize: 28,
          cornerRadius: 7
        })
      } else if (this.symbolName.length > 0) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r(this.symbolName))
            .fontSize(17)
            .fontColor([this.isDark ? '#E6EAF2' : '#1C1F26'])
        }
        .width(32)
        .height(32)
        .borderRadius(9)
        .backgroundColor(this.isDark ? '#1FFFFFFF' : '#0D000000')
      }

      Text(this.title).fontSize(15).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
      if (this.loadingSub) {
        HarmonySkeletonBlock({ blockWidth: 52, blockHeight: 13, cornerRadius: 4, tone: 'subtle' })
      } else {
        Text(this.sub).fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(1)
      }
      SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(14).fontColor([mpSecondaryText(this.isDark)])
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => this.onTap())
  }
}

/**
 * 鸿蒙「设置」主中心（全量对齐 iOS 功能、36 枚品牌图标与安全删除确认）：
 * - 顶部 3 枚磁贴：「站点管理 / 用户管理 / 渠道授权（含 5 分钟绑定码生成与审批撤销）」；
 * - 基础配置完整覆盖「媒体数据源」「订阅与搜索」「下载器」「媒体服务器」「整理与目录」「播放偏好」；
 * - 全部设置行配备前置图标，服务与目录删除统一经系统 `showAlertDialog` 二次确认；
 * - 外观中心支持「显示悬浮智能助手」开关并通过 `NativeHuksStore` 跨重启持久化。
 */
@Component
export struct HarmonySettingsHubPage {
  @Prop rootTab: boolean = false;
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_MODE) appearanceMode: string = 'dark';
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_PALETTE_ID) paletteId: string = 'harmony_blue';
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_PURE_BLACK) pureBlack: boolean = false;
  @StorageLink(HarmonyAppearanceStore.KEY_ANIMATE_BG) animateBg: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_SHOW_AI_MASCOT) showAiMascot: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_COLLAPSE_BOTTOM_NAV_SUBPAGE) collapseBottomNavOnSubpageScroll: boolean = true;
  @StorageProp(MoviePilotRepository.KEY_APP_AGENT_ENABLE) @Watch('onAppAgentPolicyChanged') appAgentEnabled: boolean = false;
  @StorageProp(HarmonyAgentPetManager.KEY_FLOATING_AVAILABLE) agentFloatingAvailable: boolean = false;
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) @Watch('onResourceSearchPolicyChanged') resourceSearchEnable: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @StorageLink(PlaybackPreferencesStore.KEY_SCALE_MODE) playbackScaleMode: string = 'fit';
  @StorageLink(PlaybackPreferencesStore.KEY_DEFAULT_SPEED) playbackDefaultSpeed: number = 1.0;
  @StorageLink(PlaybackPreferencesStore.KEY_PREFER_ZH_SUB) playbackPreferZhSub: boolean = true;
  @StorageLink(PlaybackPreferencesStore.KEY_AUTO_PIP) playbackAutoPip: boolean = true;
  @StorageLink(PlaybackPreferencesStore.KEY_CELLULAR_WARN) playbackCellularWarn: boolean = false;
  @StorageLink(PlaybackPreferencesStore.KEY_KEEP_MINI_BAR) playbackKeepMiniBar: boolean = true;
  @StorageLink(PlaybackPreferencesStore.KEY_STRM_DIRECT) playbackStrmDirect: boolean = true;
  @StorageLink(PlaybackPreferencesStore.KEY_DIRECT_PLAY) playbackDirectPlay: boolean = true;
  @StorageLink(PlaybackPreferencesStore.KEY_DECODE_MODE) playbackDecodeMode: string = 'hw_auto';
  @StorageLink(PlaybackPreferencesStore.KEY_BUFFER_PROFILE) playbackBufferProfile: string = 'standard';
  @StorageLink(PlaybackPreferencesStore.KEY_AUDIO_NIGHT_MODE) playbackAudioNightMode: boolean = false;
  @StorageLink(PlaybackPreferencesStore.KEY_IGNORE_ASS_STYLE) playbackIgnoreAssStyle: boolean = false;
  @StorageLink(PlaybackPreferencesStore.KEY_SUBTITLE_SCALE) playbackSubtitleScale: number = 1.0;
  @StorageLink(PlaybackPreferencesStore.KEY_DEFAULT_EXTERNAL_PLAYER) playbackDefaultExternal: boolean = false;
  @StorageProp('mp_open_settings_sheet') @Watch('onPendingSettingsSheetChanged') pendingSettingsSheet: string = '';
  @Prop serverUrl: string = '';
  @Prop userName: string = 'admin';
  @Prop isSuperuser: boolean = true;
  @State private showPasskeySettingsSheet: boolean = false;
  @State private showTvPairingSheet: boolean = false;
  @State private stats: MpDashboardStats = {
    movieCount: 0, tvCount: 0, episodeCount: 0, userCount: 0,
    storageUsedBytes: 0, storageTotalBytes: 0,
    downloadSpeed: 0, uploadSpeed: 0, downloadSize: 0, uploadSize: 0,
    memoryPercent: 0, memoryUsedBytes: 0, transferCounts: [], scheduleCount: 0
  };
  @State private siteCount: number = 0;
  @State private users: MpUserItem[] = [];
  @State private downloaders: MpServiceConfig[] = [];
  @State private mediaServers: MpServiceConfig[] = [];
  @State private mediaOwner: number = -1;
  @State private mediaFailed: boolean = false;
  @State private mediaError: string = '';
  @State private mediaOptions: MpMediaServerOptions = mediaServerOptions({});
  @State private libraryNotice: string = '';
  @State private libraryOptions: Map<string, string> = new Map<string, string>();
  private mediaOriginal: MpServiceConfig | null = null;
  private librarySequence: number = 0;
  private mediaSequence: number = 0;
  @State private directories: MpDirectoryConfig[] = [];
  @State private storages: MpStorageConfig[] = [];
  @State private adminStorages: MpAdminStorageConfig[] = [];
  @State private storageCatalog: MpStorageCatalogOption[] = [];
  @State private storageUsages: Record<string, MpStorageUsage> = {};
  @State private loadingAdminStorages: boolean = false;
  @State private storageNotice: string = '';
  @State private showStorageEditorSheet: boolean = false;
  @State private storageEditorMode: string = 'add';
  @State private storageEditorTarget: MpAdminStorageConfig | null = null;
  private adminStoragesLoadSeq: number = 0;
  @State private notifications: MpSimpleSettingItem[] = [];
  @State private channelSettings: MpChannelSettings | null = null;
  @State private channelCount: number = 0;
  @State private authorizations: MpAuthorizationItem[] = [];
  @State private community: MpCommunityState = { githubLogin: 'MoviePilot', earnedCount: 0, totalCount: 7, medals: [] };
  @State private loadingSummary: boolean = true;
  @State private hasLoadedSummaryOnce: boolean = false;
  @State private loadingAuth: boolean = false;
  @State private notice: string = '';

  // 弹层开关
  @State private showAppearanceSheet: boolean = false;
  @State private showLanguageSheet: boolean = false;
  @State private showWidgetBackgroundSheet: boolean = false;
  @State private showBusinessNotificationSheet: boolean = false;
  @State private businessNotificationStatus: HarmonyBusinessNotificationStatus = {
    available: false, authorized: false, enabled: false, registered: false
  };
  @State private businessNotificationBusy: boolean = false;
  @State private businessNotificationFeedback: string = '';
  private businessNotificationGeneration: number = 0;
  @State private showClientUpdateSheet: boolean = false;
  @State private clientUpdateBusy: boolean = false;
  @State private clientUpdateFailed: boolean = false;
  @State private clientReleaseOpenFailed: boolean = false;
  @State private clientRelease: HarmonyClientRelease | null = null;
  private clientUpdateGeneration: number = 0;
  private readonly clientInstallation = harmonyClientInstallation();
  @State private showUsersSheet: boolean = false;
  @State private showUserEditorSheet: boolean = false;
  @State private userSearchText: string = '';
  @State private userFeedback: string = '';
  @State private userFeedbackErr: boolean = false;
  @State private userEditorCreate: boolean = true;
  @State private userEditorId: number = 0;
  @State private userEditorOwner: number = -1;
  @State private userEditorSelf: boolean = false;
  @State private userEditorConfirmation: string = '';
  @State private userListFailed: boolean = false;
  private userEditorRevision: number = 0;
  @State private userEditorRawJson: string = '';
  @State private userEditorProfile: Record<string, string> = {};
  @State private userEditorFeatures: Record<string, boolean> = {};
  @State private userEditorName: string = '';
  @State private userEditorEmail: string = '';
  @State private userEditorPassword: string = '';
  @State private userEditorActive: boolean = true;
  @State private userEditorSuperuser: boolean = false;
  @State private userEditorPermDiscovery: boolean = true;
  @State private userEditorPermSearch: boolean = true;
  @State private userEditorPermSubscribe: boolean = true;
  @State private userEditorPermLibrary: boolean = false;
  @State private userEditorPermAgent: boolean = false;
  @State private userEditorPermManage: boolean = false;
  @State private userEditorSaving: boolean = false;
  @State private userEditorError: string = '';
  @State private showAuthorizationSheet: boolean = false;
  @State private showMediaSourcesSheet: boolean = false;
  @State private showSubscribeSearchSheet: boolean = false;
  @State private showDefaultSubscribeRuleSheet: boolean = false;
  @State private defaultSubscribeRuleDraft: MpSubscribeItem | null = null;
  private defaultRuleLoadSeq: number = 0;
  @State private showDownloadersSheet: boolean = false;
  @State private showMediaServersSheet: boolean = false;
  @State private showLocalSheet: boolean = false;
  @State private localSettings: MpLocalLibraries | undefined = undefined;
  @State private localDraft: MpLocalFolder | undefined = undefined;
  @State private localBusy: boolean = false;
  @State private localError: string = '';
  @State private localRatings: Record<string, string> = {};
  private localOwner: number = -1;
  @State private showDirectoriesSheet: boolean = false;
  @State private noticeOwner: number = -1;
  @State private noticeBusy: boolean = false;
  @State private noticeChanged: boolean = false;
  @State private showNotificationsSheet: boolean = false;
  @State private showNotifEditorSheet: boolean = false;
  @State private showPlaybackInfoSheet: boolean = false;
  @State private showSubtitleFontsSheet: boolean = false;
  @State private showPlaybackSheet: boolean = false;
  @State private showServerUpdateSheet: boolean = false;
  @State private serverUpdateStatus: MpSystemUpdateStatus | null = null;
  @State private serverUpdateLoading: boolean = false;
  @State private serverUpdateBusy: string = '';
  @State private serverUpdateError: string = '';
  @State private serverUpdateNotesExpanded: boolean = false;
  private serverUpdatePollTimer: number = -1;
  @State private showMediaServerBindingsSheet: boolean = false;
  @State private mediaServerBindings: MpMediaServerAccountBinding[] = [];
  @State private loadingBindings: boolean = false;
  @State private refreshingBindings: boolean = false;
  @State private bindingsNotice: string = '';
  @State private showAccountBindSheet: boolean = false;
  @State private bindTargetServer: string = '';
  @State private bindTargetServerType: string = '';
  @State private bindAuthMode: number = 0; // 0: 账号密码, 1: Plex Token
  @State private bindUsername: string = '';
  @State private bindPassword: string = '';
  @State private bindPlexToken: string = '';
  @State private bindSubmitting: boolean = false;
  @State private bindError: string = '';
  @State private showDanmakuAdminSheet: boolean = false;
  @State private danmakuConfigSummary: MpDanmakuConfig | null = null;
  @State private dmLoading: boolean = false;
  @State private dmLoaded: boolean = false;
  private dmLoadSeq: number = 0;
  @State private dmBusy: boolean = false;
  @State private dmFeedback: string = '';
  @State private dmFeedbackErr: boolean = false;
  @State private dmEnabled: boolean = false;
  @State private dmBaseUrl: string = '';
  @State private dmAuthMode: string = 'none';
  @State private dmAppId: string = '';
  @State private dmAppSecret: string = '';
  @State private dmHasAppSecret: boolean = false;
  @State private dmClearAppSecret: boolean = false;
  @State private dmTokenHeader: string = 'Authorization';
  @State private dmTokenPrefix: string = 'Bearer ';
  @State private dmTokenValue: string = '';
  @State private dmHasToken: boolean = false;
  @State private dmClearToken: boolean = false;
  @State private dmWithRelated: boolean = true;
  @State private dmChConvert: number = 1;
  @State private dmCacheTtl: string = '24';
  @State private dmCacheMaxMb: string = '512';
  @State private dmTimeoutSec: string = '10';
  @State private dmUseProxy: boolean = false;
  @State private dmVerifyTls: boolean = true;
  @State private dmCacheFiles: number = 0;
  @State private dmCacheBytes: number = 0;
  @State private dmCacheMaxStat: number = 512;
  @State private showMedalsSheet: boolean = false;
  @State private activeMedalIdx: number = 0;
  @State private medalBusy: boolean = false;
  @State private medalNotice: string = '';

  // 渠道授权状态
  @State private authCode: string = '';
  @State private authCodeHint: string = '';
  @State private authGenerating: boolean = false;

  // 媒体数据源 & 订阅与搜索系统设置状态
  @State private recognizeSource: string = 'themoviedb';
  @State private scrapSource: string = 'themoviedb';
  @State private mediaServerSync: boolean = true;
  @State private savingMediaSources: boolean = false;
  @State private loadingMediaSources: boolean = false;
  @State private mediaSourcesLoaded: boolean = false;
  private mediaSourcesLoadSeq: number = 0;
  @State private searchSource: string = 'themoviedb';
  @State private subscribeMode: string = 'spider';
  @State private timedSearch: boolean = false;
  @State private searchStrategy: string = 'smart';
  @State private rssMinutes: number = 30;
  @State private searchHours: number = 24;
  @State private localExistsSearch: boolean = true;
  @State private downloadSubtitle: boolean = true;
  @State private torrentTag: string = '';
  @State private subscribeBaseline: Record<string, string> = {};
  private subscriptionOwner: number = -1;
  @State private searchMultipleName: boolean = true;
  @State private savingSubSearch: boolean = false;
  @State private loadingSubRules: boolean = false;
  @State private subRulesLoaded: boolean = false;
  @State private rulePickerTarget: string = '';
  @State private allRuleGroups: string[] = [];
  @State private subscribeRuleGroups: string[] = [];
  @State private bestVersionRuleGroups: string[] = [];
  @State private searchRuleGroups: string[] = [];
  @State private subRulesNotice: string = '';
  @State private allSitesList: MpSiteItem[] = [];
  @State private rssSiteIds: number[] = [];
  @State private indexerSiteIds: number[] = [];
  @State private musicIndexerSiteIds: number[] = [];
  @State private musicRssSiteIds: number[] = [];
  @State private musicRssLoaded: boolean = false;
  @State private musicSiteOptions: MpSiteItem[] = [];
  @State private musicScopeLoaded: boolean = false;
  @State private mediaSourcesCatalog: MpMediaSearchSource[] = [];
  @State private searchSourcesList: string[] = ['themoviedb'];
  @State private mediaSourcesNotice: string = '';
  @State private showScrapingSheet: boolean = false;
  @State private scrapingDraft: Record<string, string> = {};
  @State private scrapingPolicy: ScrapingPolicy | null = null;
  @State private scrapingSaving: boolean = false;
  @State private scrapingLoading: boolean = false;
  @State private scrapingNotice: string = '';
  private scrapingLoadSeq: number = 0;
  private subRulesLoadSeq: number = 0;

  // 通知渠道编辑状态
  @State private notifCreate: boolean = true;
  @State private notifOrigName: string = '';
  @State private notifName: string = '';
  @State private notifType: string = 'wechat';
  @State private notifEnabled: boolean = true;
  @State private notifConfigMap: Record<string, string> = {};
  @State private notifSwitchs: string[] = [];
  @State private notifSaving: boolean = false;

  // 高级系统设置与智能助手设置（/api/v1/system/env）
  @State private showSystemEnvSheet: boolean = false;
  @State private showGitHubAuthorization: boolean = false;
  @State private gitHubAuthorizationOwner: number = -1;
  @State private sysEnvScope: 'advanced' | 'assistant' = 'advanced';
  @State private sysEnvLoading: boolean = false;
  @State private sysEnvSaving: boolean = false;
  @State private sysEnvLoaded: boolean = false;
  @State private sysEnvNotice: string = '';
  private sysEnvLoadSeq: number = 0;
  @State private sysPolicy: SystemPolicy | null = null;
  @State private sysDraft: Record<string, string> = {};
  // 智能助手增强状态：供应商目录、模型目录、OAuth 授权、可用性测试与 MCP 服务器。
  @State private llmProviders: LlmProviderInfo[] = [];
  @State private llmModels: LlmModelInfo[] = [];
  @State private loadingLlmProviders: boolean = false;
  @State private loadingLlmModels: boolean = false;
  @State private llmModelsError: string = '';
  private llmModelRequestId: number = 0;
  @State private activeLlmAuthSession: LlmProviderAuthSession | null = null;
  @State private showLlmAuthSheet: boolean = false;
  @State private llmAuthBusy: boolean = false;
  @State private showLlmModelPicker: boolean = false;
  @State private testingLlm: boolean = false;
  private llmTestRequestId: number = 0;
  @State private llmTestMessage: string = '';
  @State private llmTestIsError: boolean = false;
  @State private agentMcpServers: AgentMcpServerConfig[] = [];
  @State private loadingAgentMcp: boolean = false;
  @State private showAgentMcpSheet: boolean = false;
  @State private llmOwner: number = -1;

  // 服务/目录 CRUD 编辑态
  @State private showCrudEditor: boolean = false;
  @State private crudKind: string = 'downloader'; // 'downloader' | 'mediaserver' | 'directory'
  @State private crudCreate: boolean = true;
  @State private crudOrigName: string = '';
  @State private crudRawJson: string = '';
  @State private crudName: string = '';
  @State private crudType: string = 'qbittorrent';
  @State private crudHost: string = '';
  @State private crudUser: string = '';
  @State private crudPass: string = '';
  @State private crudApiKey: string = '';
  @State private crudPlayHost: string = '';
  @State private crudEnabled: boolean = true;
  @State private crudDefault: boolean = false;
  // 目录字段
  @State private dirPriority: string = '1';
  @State private dirStorage: string = 'local';
  @State private dirDlPath: string = '';
  @State private dirLibStorage: string = 'local';
  @State private dirLibPath: string = '';
  @State private dirTransferType: string = 'link';
  @State private dirTransfers: string[][] = [];
  @State private dirTransfersFailed: boolean = false;
  private dirTransferSequence: number = 0;
  @State private dirMonitorType: string = 'downloader';
  @State private dirMediaType: string = '';
  @State private dirCategoryId: string = '';
  @State private dirCategoryPath: string = '';
  @State private dirCategories: MpDirectoryCategory[] = [];
  @State private dirCategoriesLoading: boolean = false;
  @State private dirCategoriesFailed: boolean = false;
  @State private directoryError: string = '';
  @State private directoryReadFailed: boolean = false;
  @State private directoryOwner: number = -1;
  private dirCatalogSequence: number = 0;
  @State private dirMonitorMode: string = 'fast';
  @State private dirDlTypeFolder: boolean = false;
  @State private dirDlCatFolder: boolean = false;
  @State private dirOverwriteMode: string = 'size';
  @State private dirLibTypeFolder: boolean = true;
  @State private dirLibCatFolder: boolean = false;
  @State private dirRenaming: boolean = true;
  @State private dirScraping: boolean = true;
  @State private dirNotify: boolean = true;
  @State private crudSaving: boolean = false;
  @State private crudOwner: number = -1;
  @State private downloadersLoadFailed: boolean = false;
  @State private downloadersRevision: number = 0;
  @State private downloadersOwner: number = -1;
  @State private downloaderStorages: MpStorageConfig[] = [];
  @State private downloaderError: string = '';
  @State private mappingRevision: number = 0;
  private downloadersLoadSequence: number = 0;
  @State private downloaderOptions: MpDownloaderOptions = downloaderOptions({});

  onBack: () => void = () => {};
  onSwitchServer: () => void = () => {};
  onLogout: () => void = () => {};
  onWidgetBackgroundChange: (context: common.Context) => void = () => {};

  /** 恢复设置页的现有摘要、助手入口与待打开弹窗。 */
  aboutToAppear(): void {
    HarmonyAgentPetManager.shared().refresh(false).catch(() => {});
    this.loadSettingsSummary();
    this.consumePendingSettingsSheet();
    if (this.isSuperuser) {
      this.reloadServerUpdate(false);
    }
  }

  /** 离开设置页时释放高级配置。 */
  aboutToDisappear(): void {
    this.businessNotificationGeneration++;
    this.closeSystemEnvSheet();
    this.showGitHubAuthorization = false;
    this.closeScrapingSheet();
    this.stopServerUpdatePolling();
  }

  /** 消费设置深链分发的弹层请求。 */
  onPendingSettingsSheetChanged(): void {
    this.consumePendingSettingsSheet();
  }

  /** 服务端关闭 App 助手时同步撤销模型、授权和 MCP 子弹层以及在途读取。 */
  private onAppAgentPolicyChanged(): void {
    if (!this.appAgentEnabled && this.sysEnvScope === 'assistant') {
      this.closeSystemEnvSheet();
    }
  }

  /** 管理员只可在 App 允许助手时配置模型，普通用户还需要悬浮入口可用。 */
  private canOpenAssistantSettings(): boolean {
    return this.appAgentEnabled && (this.isSuperuser || this.agentFloatingAvailable);
  }

  /** 关闭音乐时退出默认音乐规则编辑，隐藏配置保留在原始草稿中。 */
  private onMusicPolicyChanged(): void {
    if (!this.musicEnabled) {
      this.showDefaultSubscribeRuleSheet = false;
      if (this.crudKind === 'mediaserver' && (this.crudType === 'navidrome' || this.mediaOriginal?.type === 'navidrome')) {
        this.librarySequence++;
        this.showCrudEditor = false;
      }
    }
  }

  /** 关闭资源搜索时撤销在途读取，清理失效的下载器列表。 */
  private onResourceSearchPolicyChanged(): void {
    if (!this.resourceSearchEnable) {
      this.downloadersLoadSequence++;
      this.downloadersOwner = -1;
      this.downloaders = [];
      this.downloadersLoadFailed = false;
      this.showSubscribeSearchSheet = false;
      this.showDownloadersSheet = false;
      if (this.showCrudEditor && this.crudKind === 'downloader') {
        this.showCrudEditor = false;
      }
    } else if (this.hasLoadedSummaryOnce && this.isSuperuser) {
      this.loadSettingsSummary();
    }
  }

  /** 只消费当前用户允许打开的设置入口。 */
  private consumePendingSettingsSheet(): void {
    const req = (AppStorage.get<string>('mp_open_settings_sheet') ?? '').trim();
    if (!req) {
      return;
    }
    AppStorage.setOrCreate('mp_open_settings_sheet', '');
    if (req === 'playback') {
      this.openPlaybackSettingsSheet();
    } else if (req === 'mediaserver_bindings') {
      this.openMediaServerBindingsSheet();
    } else if (req === 'appearance') {
      this.showAppearanceSheet = true;
    } else if (req === 'system' && this.isSuperuser) {
      this.openSystemEnvSheet();
    } else if (req === 'users' && this.isSuperuser) {
      this.showUsersSheet = true;
    } else if (req === 'authorizations') {
      this.showAuthorizationSheet = true;
    }
  }

  private persistAppearanceToDisk(): void {
    NativeHuksStore.shared().saveAppearanceJson(HarmonyAppearanceStore.exportSnapshot()).catch(() => {});
  }

  /** 按登录代次和读取序号更新下载器，错误保持重试状态。 */
  private async loadDownloaders(): Promise<void> {
    const sequence = ++this.downloadersLoadSequence;
    if (!this.resourceSearchEnable || !this.isSuperuser) { return; }
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    try {
      const values = await repo.fetchDownloaders();
      if (sequence !== this.downloadersLoadSequence || owner !== repo.settingsSessionGeneration()) { return; }
      this.downloadersRevision++;
      this.downloaders = values;
      this.downloadersOwner = owner;
      this.downloadersLoadFailed = false;
    } catch {
      if (sequence === this.downloadersLoadSequence && owner === repo.settingsSessionGeneration()) {
        this.downloadersLoadFailed = true;
        this.downloadersOwner = -1;
      }
    }
  }

  /** 列表读取失败时禁止新建，防止旧会话结果覆盖当前实例。 */
  private async loadMediaServers(): Promise<void> {
    const sequence = ++this.mediaSequence;
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    if (!this.isSuperuser) { return; }
    try {
      const rows = await repo.fetchMediaServers();
      if (sequence !== this.mediaSequence || owner !== repo.settingsSessionGeneration() || !this.isSuperuser) { return; }
      this.mediaServers = rows;
      this.mediaOwner = owner;
      this.mediaFailed = false;
    } catch {
      if (sequence === this.mediaSequence && owner === repo.settingsSessionGeneration()) {
        this.mediaFailed = true;
        this.mediaOwner = -1;
        this.mediaServers = [];
      }
    }
  }

  /** 保留未显示的音乐服务，概览和选择器只呈现当前策略可用的实例。 */
  private visibleServers(): MpServiceConfig[] {
    return this.mediaServers.filter((row: MpServiceConfig) => this.musicEnabled || row.type !== 'navidrome');
  }

  /** 只按打开时的已保存实例查询，迟到的回复不覆盖另一份编辑稿。 */
  private async loadServerLibraries(name: string, owner: number, sequence: number): Promise<void> {
    const repo = MoviePilotRepository.shared();
    let entries = new Map<string, string>();
    try { entries = await repo.mediaServerLibraryOptions(name, owner); } catch { }
    if (sequence !== this.librarySequence || owner !== repo.settingsSessionGeneration() ||
      !this.showCrudEditor || this.crudKind !== 'mediaserver' || this.crudOrigName !== name) { return; }
    this.libraryOptions = entries;
    this.libraryNotice = entries.size === 0 ? '未获取到媒体库，保留原选择' : '';
  }

  /** 类型切换时隔离旧凭据和库范围，切回初始服务时还原已保存的值。 */
  private changeServerType(type: string, opening: boolean = false): void {
    if (this.crudSaving || (!opening && type === this.crudType) || (type === 'navidrome' && !this.musicEnabled)) { return; }
    const sequence = ++this.librarySequence;
    const original = this.mediaOriginal;
    const item = original && type === original.type ? original : null;
    const options: MpMediaServerOptions = item?.media ? JSON.parse(JSON.stringify(item.media)) as MpMediaServerOptions : mediaServerOptions({});
    if (!opening) { options.interval = this.mediaOptions.interval; }
    this.crudType = type;
    this.crudUser = item?.username ?? '';
    this.crudPass = item?.password ?? '';
    this.crudApiKey = item?.apikey ?? '';
    this.mediaOptions = options;
    this.mediaError = '';
    this.libraryOptions = new Map<string, string>();
    this.libraryNotice = item ? '' : '保存后重新打开可选择媒体库';
    if (item) { this.loadServerLibraries(item.name, this.crudOwner, sequence); }
  }

  /** 未返回的旧库仍可查看、取消和保存。 */
  private serverLibraryIDs(): string[] {
    const ids: string[] = ['all'];
    this.libraryOptions.forEach((_label: string, id: string) => { if (!ids.includes(id)) { ids.push(id); } });
    for (const id of this.mediaOptions.libraries) { if (!ids.includes(id)) { ids.push(id); } }
    return ids;
  }

  /** 全部与具体库互斥，取消最后一项恢复全部。 */
  private toggleServerLibrary(id: string): void {
    const ids = this.mediaOptions.libraries.filter((value: string) => value !== 'all');
    const index = ids.indexOf(id);
    if (index >= 0) { ids.splice(index, 1); } else { ids.push(id); }
    this.mediaOptions.libraries = id === 'all' || !ids.length ? ['all'] : ids;
  }

  /** 表单按钮和保存方法共用字段、管理员和实例检查。 */
  private validServerDraft(): boolean {
    return this.isSuperuser && this.mediaOwner === this.crudOwner && !this.mediaFailed &&
      this.crudOwner === MoviePilotRepository.shared().settingsSessionGeneration() && this.crudHost.trim().length > 0 &&
      (this.musicEnabled || (this.crudType !== 'navidrome' && this.mediaOriginal?.type !== 'navidrome')) &&
      validMediaServerOptions(this.crudType, this.mediaOptions);
  }

  /** 概览仅更新展示数据，不在后台刷新中覆盖已打开的可写设置草稿。 */
  private async loadSettingsSummary(): Promise<void> {
    if (!this.hasLoadedSummaryOnce) {
      this.loadingSummary = true;
    }
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    try {
      if (this.isSuperuser) {
        const res = await Promise.all([
          repo.fetchDashboardStats(this.resourceSearchEnable),
          this.resourceSearchEnable ? repo.fetchSites() : Promise.resolve<MpSiteItem[]>([]),
          repo.fetchUsers().catch((): MpUserItem[] | null => null),
          repo.fetchCommunityMedals(),
          this.loadDownloaders(),
          this.loadMediaServers(),
          repo.fetchDirectories().catch((): MpDirectoryConfig[] | null => null),
          repo.fetchStorages(),
          repo.fetchChannelSettings().catch(() => this.channelSettings),
          repo.fetchAuthorizations().catch(() => this.authorizations),
          repo.fetchMediaServerAccountBindings().catch(() => this.mediaServerBindings)
        ]);
        if (!repo.canConfigureSystem(owner)) { return; }
        this.stats = res[0];
        this.allSitesList = res[1];
        this.siteCount = res[1].filter((s) => s.isActive).length;
        this.userListFailed = res[2] === null;
        this.users = res[2] ?? [];
        this.community = res[3];
        this.directoryReadFailed = res[6] === null;
        this.directories = res[6] ?? [];
        this.directoryOwner = owner;
        this.storages = res[7];
        this.channelSettings = res[8];
        this.channelCount = res[8] ? res[8].connections.length : 0;
        this.authorizations = res[9];
        this.mediaServerBindings = res[10];
        repo.fetchMediaSearchSources().then((srcs: MpMediaSearchSource[]) => {
          this.mediaSourcesCatalog = srcs;
        }).catch(() => {});
      } else {
        const res = await Promise.all([
          repo.fetchCommunityMedals(),
          repo.fetchMediaServerAccountBindings().catch(() => this.mediaServerBindings)
        ]);
        this.community = res[0];
        this.mediaServerBindings = res[1];
      }
    } catch {
      // ignore
    }
    this.hasLoadedSummaryOnce = true;
    this.loadingSummary = false;
  }

  private storagePct(): number {
    if (this.stats.storageTotalBytes <= 0) { return 0; }
    return Math.min(100, Math.round((this.stats.storageUsedBytes / this.stats.storageTotalBytes) * 100));
  }

  private modeIndex(): number {
    if (this.appearanceMode === 'light') { return 1; }
    if (this.appearanceMode === 'system') { return 2; }
    return 0;
  }

  private primaryDownloaderType(): string {
    if (this.downloaders.length > 0) {
      const def = this.downloaders.find((d: MpServiceConfig) => d.isDefault);
      return def ? (def.type || def.name) : (this.downloaders[0].type || this.downloaders[0].name);
    }
    return 'downloader';
  }

  /** 概览仅展示可见服务的图标。 */
  private primaryMediaServerType(): string {
    const rows = this.visibleServers();
    if (rows.length > 0) {
      return rows[0].type || rows[0].name;
    }
    return 'mediaserver';
  }

  /** 概览品牌由提供方类型决定，不将实例 ID 当作图标类型。 */
  private primaryStorageType(): string {
    if (this.directories.length > 0 && this.directories[0].storage.length > 0) {
      return this.storageProvider(this.directories[0].storage);
    }
    if (this.storages.length > 0) {
      return this.storages[0].type;
    }
    return 'local';
  }

  private primaryNotificationType(): string {
    const ordered = orderedChannelConnections(this.channelSettings);
    if (ordered.length > 0) {
      return ordered[0].provider || ordered[0].name;
    }
    if (this.notifications.length > 0) {
      return this.notifications[0].type || this.notifications[0].name;
    }
    return 'notification';
  }

  /** 读取管理员存储实例、存储目录与各实例容量使用情况（不干扰普通用户 `fetchStorages()`）。 */
  private async loadAdminStoragesAndUsages(): Promise<void> {
    if (!this.isSuperuser) { return; }
    const seq = ++this.adminStoragesLoadSeq;
    this.loadingAdminStorages = true;
    const repo = MoviePilotRepository.shared();
    try {
      const res = await Promise.all([
        repo.fetchAdminStorages(),
        repo.fetchStorageCatalog(),
        repo.fetchStorages().catch(() => this.storages)
      ]);
      if (seq !== this.adminStoragesLoadSeq) { return; }
      this.adminStorages = res[0];
      this.storageCatalog = res[1];
      this.storages = res[2];
      this.loadingAdminStorages = false;
      this.fetchUsagesForAdminStorages(seq, res[0]);
    } catch (error) {
      if (seq !== this.adminStoragesLoadSeq) { return; }
      this.loadingAdminStorages = false;
      this.storageNotice = (error as Error).message || '读取存储列表失败';
    }
  }

  /** 异步查询已配置存储实例的容量使用率，按序列号防乱序覆盖。 */
  private fetchUsagesForAdminStorages(seq: number, items: MpAdminStorageConfig[]): void {
    const repo = MoviePilotRepository.shared();
    for (let i = 0; i < items.length; i++) {
      const st = items[i];
      if (!isStorageConfigured(st)) { continue; }
      const ref = adminStorageReference(st);
      repo.fetchStorageUsage(ref).then((usage: MpStorageUsage | null) => {
        if (seq !== this.adminStoragesLoadSeq || usage === null) { return; }
        const next: Record<string, MpStorageUsage> = {};
        const keys = Object.keys(this.storageUsages);
        for (let k = 0; k < keys.length; k++) {
          next[keys[k]] = this.storageUsages[keys[k]];
        }
        next[ref] = usage;
        this.storageUsages = next;
      }).catch(() => {});
    }
  }

  /** 打开存储新增/重命名/配置半模态，先关闭父级目录半模态避免鸿蒙嵌套冲突。 */
  private openStorageEditor(mode: string, target: MpAdminStorageConfig | null): void {
    this.storageEditorMode = mode;
    this.storageEditorTarget = target;
    this.showDirectoriesSheet = false;
    this.showStorageEditorSheet = true;
  }

  /** 调整存储顺序并通过 `/api/v1/storage/instances` 持久化（仅发送 id/type/name）。 */
  private async moveAdminStorage(index: number, delta: number): Promise<void> {
    const next = reorderStorageItems(this.adminStorages, index, delta);
    try {
      await MoviePilotRepository.shared().saveStorageInstances(buildStorageInstancesPayload(next));
      this.adminStorages = next;
      this.storageNotice = '已更新存储顺序';
      await this.loadAdminStoragesAndUsages();
    } catch (error) {
      this.storageNotice = (error as Error).message || '调整存储顺序失败';
    }
  }

  /** 二次确认后重置远程存储配置（`reset_config`）。 */
  private confirmResetAdminStorage(item: MpAdminStorageConfig): void {
    const ref = adminStorageReference(item);
    this.getUIContext().showAlertDialog({
      title: '重置存储配置',
      message: `确定重置「${item.name}」的连接配置与登录状态吗？`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认重置',
        fontColor: '#E84855',
        action: () => {
          MoviePilotRepository.shared().manageStorage(ref, 'reset_config', {}).then(async (res) => {
            this.storageNotice = res.success ? `已重置「${item.name}」配置` : (res.message || '重置失败');
            await this.loadAdminStoragesAndUsages();
          }).catch((error: Error) => {
            this.storageNotice = error.message || '重置失败';
          });
        }
      }
    });
  }

  /** 二次确认后删除存储实例（调用 `/api/v1/storage/instances`，不携带 config）。 */
  private confirmDeleteAdminStorage(item: MpAdminStorageConfig): void {
    const ref = adminStorageReference(item);
    this.getUIContext().showAlertDialog({
      title: '删除存储',
      message: `确定删除存储「${item.name}」吗？相关目录映射若仍引用此存储需手动更新。`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: () => {
          const remaining = this.adminStorages.filter((s: MpAdminStorageConfig) => adminStorageReference(s) !== ref);
          MoviePilotRepository.shared().saveStorageInstances(buildStorageInstancesPayload(remaining)).then(async () => {
            this.storageNotice = `已删除存储「${item.name}」`;
            await this.loadAdminStoragesAndUsages();
            await this.loadSettingsSummary();
          }).catch((error: Error) => {
            this.storageNotice = error.message || '删除存储失败';
          });
        }
      }
    });
  }

  private storageUsagePercent(usage: MpStorageUsage): number {
    if (usage.total <= 0) { return 0; }
    const used = Math.max(0, usage.total - usage.available);
    return Math.min(100, Math.round((used / usage.total) * 100));
  }

  private storageUsageText(usage: MpStorageUsage): string {
    const used = Math.max(0, usage.total - usage.available);
    return `${formatByteSize(used)} / ${formatByteSize(usage.total)}`;
  }

  @Builder
  private storageEditorSheetBuilder() {
    StorageEditorSheet({
      initialMode: this.storageEditorMode,
      initialStorage: this.storageEditorTarget,
      existingStorages: this.adminStorages,
      catalog: this.storageCatalog,
      onClose: () => {
        this.showStorageEditorSheet = false;
        this.showDirectoriesSheet = true;
        this.loadAdminStoragesAndUsages();
      },
      onChanged: (msg: string) => {
        this.storageNotice = msg;
        this.notice = msg;
        this.loadAdminStoragesAndUsages();
        this.loadSettingsSummary();
      }
    })
  }

  /** 打开下载器设置半模态弹窗；后端禁用资源搜索时拦截入口。 */
  private openDownloadersSheet(): void {
    if (this.resourceSearchEnable === false) {
      return;
    }
    this.downloaderError = '';
    this.showDownloadersSheet = true;
  }

  /** 映射使用公开实例，目录补足未配置的提供方。 */
  private async loadDownloaderStorages(owner: number): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const catalog = await repo.fetchStorageCatalog();
    if (owner !== repo.settingsSessionGeneration() || !this.resourceSearchEnable) { return; }
    const options = this.storages.slice();
    for (const item of catalog) {
      if (!options.some((row: MpStorageConfig) => row.type === item.type || storageReference(row) === item.type)) {
        options.push({ type: item.type, name: item.nameI18n || item.name });
      }
    }
    this.downloaderStorages = options;
  }

  /** 只在显示时解析旧类型，未手动切换时保存原前缀。 */
  private mappingReference(row: MpDownloaderMapping): string {
    return resolveStorage(this.downloaderStorages, row.prefix.replace(/:$/, '') || 'local');
  }

  /** 保留目录中找不到的存储引用，供用户确认或显式修改。 */
  private mappingChoices(row: MpDownloaderMapping): MpStorageConfig[] {
    const value = this.mappingReference(row);
    const choices = this.downloaderStorages.slice();
    if (!choices.some((item: MpStorageConfig) => storageReference(item) === value)) {
      choices.push({ type: value, name: value === 'local' ? '本地存储' : value });
    }
    return choices;
  }

  /** 更新首层状态以触发校验和控件刷新，正文输入不重建整行。 */
  private updateMapping(index: number, row: MpDownloaderMapping): void {
    const rows = this.downloaderOptions.mappings.slice();
    rows[index] = row;
    this.downloaderOptions.mappings = rows;
  }

  /** 删除后重建已移位的行，避免相同前缀沿用旧输入和事件下标。 */
  private removeMapping(index: number): void {
    const rows = this.downloaderOptions.mappings.slice();
    rows.splice(index, 1);
    this.mappingRevision++;
    this.downloaderOptions.mappings = rows;
  }

  /** 校验与服务端以名称定位实例的规则一致。 */
  private duplicateDownloader(): boolean {
    return this.downloaders.some((row: MpServiceConfig) => row.name !== this.crudOrigName && row.name.trim() === this.crudName.trim());
  }

  /** 禁止未填完整的路径、重名或跨会话草稿提交。 */
  private validDownloaderDraft(): boolean {
    return this.resourceSearchEnable && this.isSuperuser && this.crudOwner === MoviePilotRepository.shared().settingsSessionGeneration() &&
      this.crudHost.trim().length > 0 && !this.duplicateDownloader() &&
      this.downloaderOptions.mappings.every((row: MpDownloaderMapping) => validDownloaderMapping(row));
  }

  /** 草稿绑定打开页面时的配置和登录代次，取消后不污染列表。 */
  private openServiceCrud(kind: string, item: MpServiceConfig | null): void {
    if (kind === 'downloader' && this.resourceSearchEnable === false) {
      return;
    }
    if (this.crudSaving) { return; }
    const owner = MoviePilotRepository.shared().settingsSessionGeneration();
    if (kind === 'downloader') {
      if (this.downloadersOwner !== owner || this.downloadersLoadFailed || !this.isSuperuser) { this.loadDownloaders(); return; }
      this.downloaderError = '';
      this.downloaderStorages = this.storages.slice();
      this.loadDownloaderStorages(owner);
    }
    if (kind === 'mediaserver' && (this.mediaOwner !== owner || this.mediaFailed || !this.isSuperuser ||
      (!this.musicEnabled && item?.type === 'navidrome'))) { this.loadMediaServers(); return; }
    this.crudKind = kind;
    this.crudCreate = item === null;
    this.crudOrigName = item ? item.name : '';
    this.crudRawJson = item ? item.rawJson : '';
    this.crudOwner = owner;
    if (kind === 'downloader') {
      this.downloaderOptions = item?.downloader ? JSON.parse(JSON.stringify(item.downloader)) as MpDownloaderOptions : downloaderOptions({});
    }
    this.crudName = item ? item.name : '';
    this.crudType = item ? item.type : (kind === 'downloader' ? 'qbittorrent' : 'emby');
    this.crudHost = item ? item.host : '';
    this.crudUser = item ? item.username : '';
    this.crudPass = item ? item.password : '';
    this.crudApiKey = item ? item.apikey : '';
    this.crudPlayHost = item ? item.playHost : '';
    this.crudEnabled = item ? item.enabled : true;
    this.crudDefault = item ? item.isDefault : (kind === 'downloader' && this.downloaders.length === 0);
    this.showCrudEditor = true;
    if (kind === 'mediaserver') {
      this.mediaOriginal = item;
      this.changeServerType(this.crudType, true);
    }
  }

  /** 只接收本次编辑所对应的活动分类目录，读取失败时允许重新加载。 */
  private async loadDirectoryCategories(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = this.crudOwner;
    const sequence = ++this.dirCatalogSequence;
    this.dirCategories = [];
    this.dirCategoriesLoading = true;
    this.dirCategoriesFailed = false;
    try {
      const rows = await repo.directoryCategories(owner);
      if (sequence !== this.dirCatalogSequence || !this.showCrudEditor || !repo.canConfigureSystem(owner)) { return; }
      this.dirCategories = rows;
    } catch {
      if (sequence === this.dirCatalogSequence) { this.dirCategoriesFailed = true; }
    } finally {
      if (sequence === this.dirCatalogSequence) { this.dirCategoriesLoading = false; }
    }
  }

  /** 仅允许启用且属于所选媒体类型的分类。 */
  private selectedDirectoryCategory(): MpDirectoryCategory | null {
    return resolveDirectoryCategory(this.dirCategories, this.dirMediaType, this.dirCategoryId, this.dirCategoryPath);
  }

  /** 切换类型时清除原有分类与不再适用的类型子目录开关。 */
  private chooseDirectoryType(type: string): void {
    if (this.dirMediaType === type) { return; }
    this.dirMediaType = type;
    this.dirCategoryId = '';
    this.dirCategoryPath = '';
    if (type) { this.dirDlTypeFolder = false; this.dirLibTypeFolder = false; }
    this.directoryError = '';
  }

  /** 主动绑定稳定分类时清除重复的分类子目录，自动匹配旧路径不修改开关。 */
  private chooseDirectoryCategory(id: string): void {
    if (id && this.selectedDirectoryCategory()?.id === id) { return; }
    this.dirCategoryId = id;
    this.dirCategoryPath = '';
    if (id) { this.dirDlCatFolder = false; this.dirLibCatFolder = false; }
    this.directoryError = '';
  }

  /** 无法确定旧引用或登录代次已变时保留草稿，禁止提交。 */
  private validDirectoryDraft(): boolean {
    return MoviePilotRepository.shared().canConfigureSystem(this.crudOwner) && this.dirTransfers.length > 0 &&
      this.dirPriority.trim().length > 0 && Number.isSafeInteger(Number(this.dirPriority)) && Number(this.dirPriority) >= 0 &&
      (this.musicEnabled || this.dirMediaType !== '音乐') &&
      ((!this.dirCategoryId && !this.dirCategoryPath) || this.selectedDirectoryCategory() !== null);
  }

  /** 打开副本时固定旧类型首项，未知引用保留；选项不可用时禁止创建含糊配置。 */
  private openDirectoryCrud(item: MpDirectoryConfig | null): void {
    if (this.storages.length === 0) { this.notice = '无法加载存储选项，请刷新后重试'; return; }
    if (this.crudSaving) { return; }
    const repo = MoviePilotRepository.shared();
    const owner = item?.owner ?? this.directoryOwner;
    if (!repo.canConfigureSystem(owner) || this.directoryReadFailed) { this.notice = '请刷新目录后重试'; return; }
    this.crudOwner = owner;
    this.directoryError = '';
    this.crudKind = 'directory';
    this.crudCreate = item === null;
    this.crudOrigName = item ? item.name : '';
    this.crudRawJson = item ? item.rawJson : '';
    this.crudName = item ? item.name : '';
    this.dirPriority = item ? String(item.priority) : String(this.directories.length + 1);
    const defaultSt = storageReference(this.storages[0]);
    this.dirStorage = resolveStorage(this.storages, item ? item.storage : defaultSt);
    this.dirDlPath = item ? item.downloadPath : '';
    this.dirLibStorage = resolveStorage(this.storages, item ? item.libraryStorage : defaultSt);
    this.dirLibPath = item ? item.libraryPath : '';
    this.dirTransferType = item ? item.transferType : 'link';
    this.dirMonitorType = item ? item.monitorType : (this.resourceSearchEnable ? 'downloader' : '');
    this.dirMediaType = item?.mediaType ?? '';
    this.dirCategoryId = item?.mediaCategoryId ?? '';
    this.dirCategoryPath = item?.mediaCategory ?? '';
    this.dirDlTypeFolder = item?.downloadTypeFolder ?? false;
    this.dirDlCatFolder = item?.downloadCategoryFolder ?? false;
    this.dirMonitorMode = item?.monitorMode ?? 'fast';
    this.dirOverwriteMode = item ? (item.overwriteMode ?? '') : 'size';
    this.dirLibTypeFolder = item?.libraryTypeFolder ?? false;
    this.dirLibCatFolder = item ? (item.libraryCategoryFolder === true) : false;
    this.dirRenaming = item ? item.renaming : true;
    this.dirScraping = item ? item.scraping : true;
    this.dirNotify = item ? item.notify : true;
    this.showCrudEditor = true;
    this.loadDirectoryTransfers();
    this.loadDirectoryCategories();
  }

  /** 实例名称只用于展示，失联或未知账号仍显示原始引用。 */
  private storageTitle(reference: string): string {
    return findStorage(this.storages, reference)?.name || reference;
  }

  /** 目录与概览图标继续使用存储提供方。 */
  private storageProvider(reference: string): string {
    return findStorage(this.storages, reference)?.type || reference;
  }

  /** 只采用最后一次选择的两个账号的回执。失败时不清空草稿中的整理方式。 */
  private async loadDirectoryTransfers(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = this.crudOwner;
    const sequence = ++this.dirTransferSequence;
    this.dirTransfers = [];
    this.dirTransfersFailed = false;
    try {
      const modes = await repo.directoryTransfers(owner, this.dirStorage, this.dirLibStorage);
      if (sequence !== this.dirTransferSequence || !this.showCrudEditor || !repo.canConfigureSystem(owner)) { return; }
      this.dirTransfers = modes;
      this.reconcileDirectoryTransferMode();
    } catch {
      if (sequence === this.dirTransferSequence) { this.dirTransfersFailed = true; }
    }
  }

  /** 先尝试双方都支持的复制，否则明确切换为不整理。 */
  private reconcileDirectoryTransferMode(): void {
    if (!this.dirTransfers.some((entry: string[]) => entry[0] === this.dirTransferType)) {
      this.dirTransferType = this.dirTransfers.some((entry: string[]) => entry[0] === 'copy') ? 'copy' : '';
    }
  }

  /** 禁止删除管理员和当前用户。 */
  private canDeleteUser(u: MpUserItem): boolean {
    return !u.isSuperuser && u.name.trim().toLowerCase() !== this.userName.trim().toLowerCase();
  }

  /** 筛选用户名和邮箱。 */
  private filteredUsers(): MpUserItem[] {
    const q = this.userSearchText.trim().toLowerCase();
    if (q.length === 0) {
      return this.users;
    }
    return this.users.filter((u: MpUserItem) => {
      return u.name.toLowerCase().includes(q) || u.email.toLowerCase().includes(q);
    });
  }

  /** 返回符合搜索条件的管理员。 */
  private filteredAdmins(): MpUserItem[] {
    return this.filteredUsers().filter((u: MpUserItem) => u.isSuperuser);
  }

  /** 返回符合搜索条件的普通成员。 */
  private filteredMembers(): MpUserItem[] {
    return this.filteredUsers().filter((u: MpUserItem) => !u.isSuperuser);
  }

  /** 按原始编号定位待删除成员。 */
  private currentEditingUser(): MpUserItem | null {
    if (this.userEditorCreate || this.userEditorId <= 0) {
      return null;
    }
    for (let i = 0; i < this.users.length; i++) {
      if (this.users[i].id === this.userEditorId) {
        return this.users[i];
      }
    }
    return null;
  }

  /** 按功能可用性展示权限摘要。 */
  private userPermissionSummary(u: MpUserItem): string {
    if (u.isSuperuser) {
      return '全部管理权限';
    }
    const labels: string[] = [];
    if (u.permDiscovery !== false) { labels.push('发现'); }
    if (this.resourceSearchEnable && u.permSearch !== false) { labels.push('搜索'); }
    if (u.permSubscribe !== false) { labels.push('订阅'); }
    if (u.permLibrary === true) { labels.push('媒体库'); }
    if (u.permAgent === true) { labels.push('智能助手'); }
    if (u.permManage === true) { labels.push('管理'); }
    return labels.length > 0 ? labels.join(' · ') : (u.isActive ? '账号已启用' : '账号已停用');
  }

  /** 读取用户快照字典，畸形旧数据按空对象处理。 */
  private userEditorOriginal(): Record<string, Object> {
    try {
      const value = JSON.parse(this.userEditorRawJson) as Record<string, Object>;
      return value && typeof value === 'object' ? value : {};
    } catch (_) {
      return {};
    }
  }

  /** 从服务端原始 JSON 读取用户设置对象，兼容缺失字段。 */
  private userEditorOriginalSettings(): Record<string, Object> {
    const settings = this.userEditorOriginal()['settings'];
    return settings !== null && settings !== undefined && typeof settings === 'object'
      ? settings as Record<string, Object> : {};
  }

  /** 子项缺省勾选，关闭分类时保留独立的选择。 */
  private userEditorOriginalFeature(key: string): boolean {
    const permissions = this.userEditorOriginal()['permissions'];
    const permissionMap: Record<string, Object> = permissions !== null && permissions !== undefined && typeof permissions === 'object'
      ? permissions as Record<string, Object> : {};
    const rawFeatures = permissionMap['features'];
    const features: Record<string, Object> = rawFeatures !== null && rawFeatures !== undefined && typeof rawFeatures === 'object'
      ? rawFeatures as Record<string, Object> : {};
    const value = features[key];
    if (typeof value === 'boolean') { return value; }
    return true;
  }

  /** 读取分类总开关，子项保留独立状态。 */
  private userCategoryEnabled(key: string): boolean {
    if (key === 'discovery') { return this.userEditorPermDiscovery; }
    if (key === 'search') { return this.userEditorPermSearch; }
    if (key === 'subscribe') { return this.userEditorPermSubscribe; }
    if (key === 'agent') { return this.userEditorPermAgent; }
    if (key === 'library') { return this.userEditorPermLibrary; }
    return this.userEditorPermManage;
  }

  /** 关闭分类仅折叠子项，不修改已有选择。 */
  private setUserCategory(key: string, value: boolean): void {
    if (key === 'discovery') { this.userEditorPermDiscovery = value; }
    if (key === 'search') { this.userEditorPermSearch = value; }
    if (key === 'subscribe') { this.userEditorPermSubscribe = value; }
    if (key === 'library') { this.userEditorPermLibrary = value; }
    if (key === 'agent') { this.userEditorPermAgent = value; }
    if (key === 'manage') { this.userEditorPermManage = value; }
  }

  /** 将全选与清空限制在当前可见项。 */
  private selectUserCategory(key: string, enabled: boolean): void {
    this.setUserFeatures(this.visibleUserFeatures(key).map((item: string[]) => item[0]), enabled);
  }

  /** 只批量修改当前分类中实例允许展示的子项。 */
  private setUserFeatures(keys: string[], enabled: boolean): void {
    const next: Record<string, boolean> = {};
    const all = Object.keys(this.userEditorFeatures);
    for (let i = 0; i < all.length; i++) { next[all[i]] = this.userEditorFeatures[all[i]]; }
    for (let i = 0; i < keys.length; i++) { next[keys[i]] = enabled; }
    this.userEditorFeatures = next;
  }

  /** 筛选当前分类下允许编辑的功能。 */
  private visibleUserFeatures(category: string): string[][] {
    return userFeatures.filter((feature: string[]) => feature[0].startsWith(category + '.') &&
      (feature[0] !== 'subscribe.music' || this.musicEnabled) &&
      (feature[0] !== 'search.resource' || this.resourceSearchEnable) &&
      (this.resourceSearchEnable || !['manage.site', 'manage.downloading'].includes(feature[0])));
  }

  /** 用户资料字段顺序与 Web 表单一致，渠道标识清单由共享文件生成。 */
  private userEditorProfileFields(): string[][] {
    return [['nickname', '昵称'], ...userChannels];
  }

  /** 从同一登录代次的用户快照初始化草稿。 */
  private openUserEditor(existing: MpUserItem | null): void {
    const owner = MoviePilotRepository.shared().settingsSessionGeneration();
    if (existing && existing.owner !== owner) { return; }
    this.userEditorOwner = owner;
    this.userEditorRevision++;
    this.userEditorSelf = existing !== null && existing.name.toLowerCase() === this.userName.toLowerCase();
    this.userEditorConfirmation = '';
    this.userEditorCreate = existing === null;
    this.userEditorId = existing ? existing.id : 0;
    this.userEditorRawJson = existing?.rawJson ?? '';
    const originalSettings: Record<string, Object> = existing ? this.userEditorOriginalSettings() : {};
    const profile: Record<string, string> = {};
    const profileFields = this.userEditorProfileFields();
    for (let i = 0; i < profileFields.length; i++) {
      const key = profileFields[i][0];
      const value = originalSettings[key];
      profile[key] = value === null || value === undefined ? '' : String(value);
    }
    this.userEditorProfile = profile;
    const features: Record<string, boolean> = {};
    for (let i = 0; i < userFeatures.length; i++) {
      const key = userFeatures[i][0];
      features[key] = existing ? this.userEditorOriginalFeature(key) : true;
    }
    this.userEditorFeatures = features;
    this.userEditorName = existing ? existing.name : '';
    this.userEditorEmail = existing ? existing.email : '';
    this.userEditorPassword = '';
    this.userEditorActive = existing ? existing.isActive : true;
    this.userEditorSuperuser = existing ? existing.isSuperuser : false;
    this.userEditorPermDiscovery = existing ? (existing.permDiscovery !== false) : true;
    this.userEditorPermSearch = existing ? (existing.permSearch !== false) : true;
    this.userEditorPermSubscribe = existing ? (existing.permSubscribe !== false) : true;
    this.userEditorPermLibrary = existing ? (existing.permLibrary === true) : false;
    this.userEditorPermAgent = existing ? (existing.permAgent === true) : false;
    this.userEditorPermManage = existing ? (existing.permManage === true) : false;
    this.userEditorError = '';
    this.userEditorSaving = false;
    this.showUsersSheet = false;
    this.showUserEditorSheet = true;
  }

  /** 校验必填项和两次密码输入。 */
  private canSubmitUserForm(): boolean {
    if (this.userEditorSaving) { return false; }
    if (this.userEditorName.trim().length === 0) { return false; }
    if (this.userEditorCreate && this.userEditorPassword.trim().length === 0) { return false; }
    if (this.userEditorPassword !== this.userEditorConfirmation) { return false; }
    return true;
  }

  /** 等待同一份草稿的保存回执并重新读取列表。 */
  private async saveUserForm(): Promise<void> {
    if (!this.canSubmitUserForm()) { return; }
    this.userEditorSaving = true;
    this.userEditorError = '';
    const revision = this.userEditorRevision;
    const repo = MoviePilotRepository.shared();
    const payload: MpUserSavePayload = {
      owner: this.userEditorOwner,
      id: this.userEditorCreate ? undefined : this.userEditorId,
      name: this.userEditorName.trim(),
      email: this.userEditorEmail.trim(),
      password: this.userEditorPassword,
      isActive: this.userEditorActive,
      isSuperuser: this.userEditorSuperuser,
      permDiscovery: this.userEditorPermDiscovery,
      permSearch: this.userEditorPermSearch,
      permSubscribe: this.userEditorPermSubscribe,
      permLibrary: this.userEditorPermLibrary,
      permAgent: this.userEditorPermAgent,
      permManage: this.userEditorPermManage,
      profile: this.userEditorProfile,
      featurePermissions: this.userEditorFeatures
    };
    const res = await repo.saveUser(payload, this.userEditorRawJson);
    if (revision !== this.userEditorRevision) { return; }
    this.userEditorSaving = false;
    this.userEditorPassword = '';
    this.userEditorConfirmation = '';
    if (payload.owner !== repo.settingsSessionGeneration()) { this.showUserEditorSheet = false; return; }
    if (!res.ok) {
      this.userEditorError = res.message;
      return;
    }
    this.showUserEditorSheet = false;
    this.userFeedback = res.message;
    this.userFeedbackErr = false;
    this.notice = res.message;
    await this.loadSettingsSummary();
    this.showUsersSheet = true;
  }

  /** 用户确认后按原始记录发起删除。 */
  private confirmDeleteUser(u: MpUserItem): void {
    if (!this.canDeleteUser(u)) { return; }
    this.getUIContext().showAlertDialog({
      title: '删除用户',
      message: `确认删除普通用户「${u.name}」吗？删除后该账号将立即失效。`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '删除用户',
        fontColor: '#E84855',
        action: () => {
          const repo = MoviePilotRepository.shared();
          const revision = this.userEditorRevision;
          repo.deleteUser(u).then(async (res) => {
            if (revision !== this.userEditorRevision || u.owner !== repo.settingsSessionGeneration()) { return; }
            this.showUserEditorSheet = false;
            this.userFeedbackErr = !res.ok;
            this.userFeedback = res.ok ? `已删除用户「${u.name}」` : res.message;
            this.notice = this.userFeedback;
            if (res.ok) {
              this.users = this.users.filter((item: MpUserItem) => item.id !== u.id);
              await this.loadSettingsSummary();
            }
            this.showUsersSheet = true;
          });
        }
      }
    });
  }

  private openNotifEditor(item: MpSimpleSettingItem | null): void {
    this.notifCreate = item === null;
    this.notifOrigName = item ? item.name : '';
    this.notifName = item ? item.name : '';
    const rawType = item && item.type.length > 0 ? item.type : 'wechat';
    this.notifType = rawType === 'qq' ? 'qqbot' : (rawType === 'clawbot' ? 'wechatclawbot' : (rawType === 'chrome' ? 'webpush' : rawType));
    this.notifEnabled = item ? item.enabled : true;
    const cfgCopy: Record<string, string> = {};
    if (item && item.config) {
      const ks = Object.keys(item.config);
      for (let i = 0; i < ks.length; i++) {
        cfgCopy[ks[i]] = item.config[ks[i]];
      }
    }
    this.notifConfigMap = cfgCopy;
    this.notifSwitchs = item && item.switchs ? item.switchs.slice() :
      visibleChannelMessages(['资源下载', '整理入库', '订阅'], this.resourceSearchEnable, this.appAgentEnabled);
    this.showNotifEditorSheet = true;
  }

  private setNotifConfigValue(key: string, val: string): void {
    const next: Record<string, string> = {};
    const ks = Object.keys(this.notifConfigMap);
    for (let i = 0; i < ks.length; i++) {
      next[ks[i]] = this.notifConfigMap[ks[i]];
    }
    next[key] = val;
    this.notifConfigMap = next;
  }

  private toggleNotifScenario(sc: string): void {
    if (this.notifSwitchs.includes(sc)) {
      this.notifSwitchs = this.notifSwitchs.filter((x: string) => x !== sc);
    } else {
      this.notifSwitchs = [...this.notifSwitchs, sc];
    }
  }

  /** 写前列表读取或提交失败时保留通知草稿，避免把失败隐藏为关闭编辑器。 */
  private async saveNotifChannel(): Promise<void> {
    if (this.notifSaving || this.notifName.trim().length === 0) { return; }
    this.notifSaving = true;
    let ok = false;
    try { ok = await MoviePilotRepository.shared().saveNotificationChannel(
      this.notifName.trim(),
      this.notifType,
      this.notifEnabled,
      this.notifCreate ? null : this.notifOrigName,
      this.notifConfigMap,
      this.notifSwitchs
    ); } catch { ok = false; } finally { this.notifSaving = false; }
    if (ok) { this.showNotifEditorSheet = false; }
    this.notice = ok ? `已保存通知渠道「${this.notifName.trim()}」` : '保存通知渠道失败';
    await this.loadSettingsSummary();
  }

  private confirmDeleteNotif(name: string): void {
    this.getUIContext().showAlertDialog({
      title: '删除通知渠道',
      message: `确定要删除通知渠道「${name}」吗？`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: () => {
          MoviePilotRepository.shared().deleteNotificationChannel(name).catch(() => false).then(async (ok: boolean) => {
            if (ok) { this.showNotifEditorSheet = false; }
            this.notice = ok ? `已删除通知渠道「${name}」` : '删除失败';
            await this.loadSettingsSummary();
          });
        }
      }
    });
  }

  private mediaSourceDisplayList(): string[][] {
    const out: string[][] = [];
    const seen = new Set<string>();
    const defaults: string[][] = [
      ['themoviedb', 'TheMovieDB'],
      ['douban', '豆瓣'],
      ['bangumi', 'Bangumi'],
      ['musicbrainz', 'MusicBrainz']
    ];
    for (let i = 0; i < this.mediaSourcesCatalog.length; i++) {
      const s = this.mediaSourcesCatalog[i];
      if (!this.musicEnabled && !MoviePilotRepository.allowsMediaSource(s.id)) { continue; }
      if (!seen.has(s.id)) {
        seen.add(s.id);
        out.push([s.id, s.displayName || s.name]);
      }
    }
    for (let i = 0; i < defaults.length; i++) {
      const d = defaults[i];
      if (!this.musicEnabled && !MoviePilotRepository.allowsMediaSource(d[0])) { continue; }
      if (!seen.has(d[0])) {
        seen.add(d[0]);
        out.push(d);
      }
    }
    return out;
  }

  /** 多选搜索来源，保留至少一个选项和未修改来源的顺序。 */
  private toggleSearchSourceItem(srcKey: string): void {
    if (this.searchSourcesList.includes(srcKey)) {
      if (this.searchSourcesList.length <= 1) { return; }
      this.searchSourcesList = this.searchSourcesList.filter((x: string) => x !== srcKey);
    } else {
      this.searchSourcesList = [...this.searchSourcesList, srcKey];
    }
    this.searchSource = this.searchSourcesList.join(',');
  }

  /** 交换相邻来源，保持其余来源不动。 */
  private moveSearchSourceItem(srcKey: string, delta: number): void {
    const idx = this.searchSourcesList.indexOf(srcKey);
    const target = idx + delta;
    if (idx < 0 || target < 0 || target >= this.searchSourcesList.length) { return; }
    const copy = this.searchSourcesList.slice();
    const tmp = copy[idx];
    copy[idx] = copy[target];
    copy[target] = tmp;
    this.searchSourcesList = copy;
    this.searchSource = copy.join(',');
  }

  /** 每次进入完整读取本弹层四个可写值，任何失败均不建立可保存的默认草稿。 */
  private async openMediaSourcesSettings(): Promise<void> {
    const sequence = ++this.mediaSourcesLoadSeq;
    this.showMediaSourcesSheet = true;
    this.loadingMediaSources = true;
    this.mediaSourcesLoaded = false;
    this.mediaSourcesNotice = '';
    const repo = MoviePilotRepository.shared();
    try {
      const values = await Promise.all([
        repo.fetchSystemSettingString('RECOGNIZE_SOURCE', 'themoviedb'),
        repo.fetchSystemSettingString('SCRAP_SOURCE', 'themoviedb'),
        repo.fetchSystemSettingString('SEARCH_SOURCE', 'themoviedb'),
        repo.fetchSystemSettingBool('MEDIASERVER_SYNC', true)
      ]);
      if (sequence !== this.mediaSourcesLoadSeq || !this.showMediaSourcesSheet) { return; }
      this.recognizeSource = values[0];
      this.scrapSource = values[1];
      this.searchSource = values[2];
      this.searchSourcesList = values[2].split(',').map((value: string) => value.trim()).filter((value: string) => value.length > 0);
      this.mediaServerSync = values[3];
      this.mediaSourcesLoaded = true;
    } catch {
      if (sequence === this.mediaSourcesLoadSeq) { this.mediaSourcesNotice = '加载媒体数据源失败，请重试'; }
    } finally {
      if (sequence === this.mediaSourcesLoadSeq) { this.loadingMediaSources = false; }
    }
  }

  /** 四项均提交成功才反馈完成；异常和部分失败保留当前草稿并允许重试。 */
  private async saveMediaSourcesSettings(): Promise<void> {
    if (this.savingMediaSources || this.loadingMediaSources || !this.mediaSourcesLoaded) { return; }
    this.savingMediaSources = true;
    this.mediaSourcesNotice = '';
    const repo = MoviePilotRepository.shared();
    const mergedSearch = this.searchSourcesList.join(',');
    this.searchSource = mergedSearch;
    try {
      const res = await Promise.all([
      repo.saveSystemSettingScalar('RECOGNIZE_SOURCE', JSON.stringify(this.recognizeSource)),
      repo.saveSystemSettingScalar('SCRAP_SOURCE', JSON.stringify(this.scrapSource)),
      repo.saveSystemSettingScalar('SEARCH_SOURCE', JSON.stringify(mergedSearch)),
      repo.saveSystemSettingScalar('MEDIASERVER_SYNC', this.mediaServerSync ? 'true' : 'false')
      ]);
      if (res.every((ok: boolean) => ok)) {
        this.showMediaSourcesSheet = false;
        this.notice = '已保存媒体数据源配置';
      } else { this.mediaSourcesNotice = '部分媒体数据源保存失败，请重试'; }
    } catch { this.mediaSourcesNotice = '保存媒体数据源失败，请稍后重试'; }
    finally { this.savingMediaSources = false; }
  }

  /** 每次按当前实例和管理员权限从目录进入，旧弹层的请求不能更新新草稿。 */
  private async loadScrapingSettings(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    if (!repo.canConfigureSystem(owner) || this.scrapingSaving) { return; }
    const sequence = ++this.scrapingLoadSeq;
    this.showDirectoriesSheet = false;
    this.showScrapingSheet = true;
    this.scrapingPolicy = null;
    this.scrapingDraft = {};
    this.scrapingLoading = true;
    this.scrapingNotice = '';
    try {
      const policy = await repo.readScrapingPolicy(owner);
      if (sequence !== this.scrapingLoadSeq || !this.showScrapingSheet || !repo.canConfigureSystem(owner)) { return; }
      this.scrapingPolicy = policy;
      this.scrapingDraft = policy.initial;
    } catch {
      if (sequence === this.scrapingLoadSeq) { this.scrapingNotice = '读取刮削策略失败，请重试'; }
    } finally {
      if (sequence === this.scrapingLoadSeq) { this.scrapingLoading = false; }
    }
  }

  /** 下滑关闭、手动关闭与离开设置页都使旧回执失效。 */
  private closeScrapingSheet(): void {
    this.scrapingLoadSeq++;
    this.showScrapingSheet = false;
    this.scrapingDraft = {};
    this.scrapingPolicy = null;
    this.scrapingSaving = false;
    this.scrapingLoading = false;
  }

  /** 保持共享表单的分组顺序，隐藏不可用的音乐组。 */
  private scrapingGroups(): string[] {
    const groups: string[] = [];
    for (const row of scrapingFields) {
      if (row.visible(this.musicEnabled) && !groups.includes(row.group)) { groups.push(row.group); }
    }
    return groups;
  }

  /** 过滤当前组内的可编辑项。 */
  private scrapingRows(group: string): ScrapingField[] {
    return scrapingFields.filter((row: ScrapingField) => row.group === group && row.visible(this.musicEnabled));
  }

  /** 仅复制成功读取的草稿，不直接改写原始策略。 */
  private setScrapingValue(row: ScrapingField, value: string): void {
    if (!this.scrapingPolicy || this.scrapingSaving || !row.visible(this.musicEnabled) || !row.options.includes(value)) { return; }
    const next: Record<string, string> = {};
    for (const key of Object.keys(this.scrapingDraft)) { next[key] = this.scrapingDraft[key]; }
    next[row.key] = value;
    this.scrapingDraft = next;
    this.scrapingNotice = '';
  }

  /** 保存按钮只在可见字段发生修改后可用。 */
  private scrapingChanged(): boolean {
    const policy = this.scrapingPolicy;
    if (!policy) { return false; }
    return scrapingFields.some((row: ScrapingField) => row.visible(this.musicEnabled) &&
      this.scrapingDraft[row.key] !== policy.initial[row.key]);
  }

  /** 保存并以回读结果更新基线，业务失败、冲突或未生效时保留用户输入。 */
  private async saveScrapingSettings(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const policy = this.scrapingPolicy;
    if (!policy || !this.showScrapingSheet || this.scrapingSaving || !this.scrapingChanged()) { return; }
    const sequence = this.scrapingLoadSeq;
    this.scrapingSaving = true;
    this.scrapingNotice = '';
    try {
      const saved = await repo.saveScrapingPolicy(policy, this.scrapingDraft);
      if (sequence !== this.scrapingLoadSeq || !this.showScrapingSheet || !repo.canConfigureSystem(policy.owner)) { return; }
      this.scrapingPolicy = saved;
      this.scrapingDraft = saved.initial;
      this.scrapingNotice = '刮削策略已保存';
    } catch {
      if (sequence === this.scrapingLoadSeq) { this.scrapingNotice = '保存失败，请核对服务端变化后重试'; }
    } finally {
      if (sequence === this.scrapingLoadSeq) { this.scrapingSaving = false; }
    }
  }

  /** 每次重新读取可编辑字段，旧请求不能恢复已关闭或已切换账号的表单。 */
  private async openSystemEnvSheet(): Promise<void> {
    await this.openScopedSystemEnvSheet('advanced');
  }

  /** 从设置首页打开当前超级管理员的独立 GitHub 授权组件。 */
  private openGitHubAuthorization(): void {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    if (!this.isSuperuser || !repo.canConfigureSystem(owner)) { return; }
    this.gitHubAuthorizationOwner = owner;
    this.showGitHubAuthorization = true;
  }

  /** 打开智能助手设置弹层，整合悬浮入口开关与管理员服务端智能助手/模型音频配置。 */
  private async openAssistantSettingsSheet(): Promise<void> {
    await this.openScopedSystemEnvSheet('assistant');
  }

  /** 按作用域打开高级系统设置或智能助手设置弹层。 */
  private async openScopedSystemEnvSheet(scope: 'advanced' | 'assistant'): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const canConfigure = repo.canConfigureSystem(owner);
    if (scope === 'assistant' && !this.canOpenAssistantSettings()) { return; }
    if (this.sysEnvSaving || (!canConfigure && (scope === 'advanced' || !this.agentFloatingAvailable))) { return; }
    const sequence = ++this.sysEnvLoadSeq;
    this.sysEnvScope = scope;
    this.showSystemEnvSheet = true;
    this.sysEnvLoaded = false;
    this.sysEnvNotice = '';
    this.sysPolicy = null;
    this.sysDraft = {};
    this.llmOwner = owner;
    this.llmProviders = [];
    this.llmModels = [];
    this.llmModelsError = '';
    this.llmTestMessage = '';
    this.agentMcpServers = [];
    if (scope === 'assistant') {
      HarmonyAgentPetManager.shared().refresh(false).catch(() => {});
    }
    if (!canConfigure) {
      this.sysEnvLoading = false;
      return;
    }
    this.sysEnvLoading = true;
    try {
      const snapshot = await repo.readSystemPolicy(owner);
      if (sequence !== this.sysEnvLoadSeq || !this.showSystemEnvSheet || !repo.canConfigureSystem(owner)) { return; }
      this.sysPolicy = snapshot;
      const draft: Record<string, string> = {};
      for (const key of Object.keys(snapshot.initial)) { draft[key] = snapshot.initial[key]; }
      this.sysDraft = draft;
      this.sysEnvLoaded = true;
      if (scope === 'assistant') {
        this.loadLlmProviders(owner, true);
        this.loadAgentMcpServers(owner);
      }
    } catch {
      if (sequence === this.sysEnvLoadSeq) {
        this.sysEnvNotice = scope === 'assistant' ? '加载智能助手设置失败，请重试' : '加载高级系统设置失败，请重试';
      }
    } finally {
      if (sequence === this.sysEnvLoadSeq) { this.sysEnvLoading = false; }
    }
  }

  /** 主动关闭和下滑退出均释放草稿与敏感配置。 */
  private closeSystemEnvSheet(): void {
    this.sysEnvLoadSeq++;
    this.llmModelRequestId++;
    this.llmTestRequestId++;
    this.showSystemEnvSheet = false;
    this.showLlmAuthSheet = false;
    this.showLlmModelPicker = false;
    this.showAgentMcpSheet = false;
    this.activeLlmAuthSession = null;
    this.sysEnvLoaded = false;
    this.sysEnvSaving = false;
    this.sysEnvLoading = false;
    this.testingLlm = false;
    this.loadingLlmModels = false;
    this.llmTestMessage = '';
    this.llmModelsError = '';
    this.sysPolicy = null;
    this.sysDraft = {};
  }

  private selectedLlmProvider(): LlmProviderInfo | null {
    const id = (this.sysDraft['LLM_PROVIDER'] ?? '').trim();
    for (let i = 0; i < this.llmProviders.length; i++) {
      if (this.llmProviders[i].id === id) { return this.llmProviders[i]; }
    }
    return null;
  }

  private selectedLlmModel(): LlmModelInfo | null {
    const id = (this.sysDraft['LLM_MODEL'] ?? '').trim();
    for (let i = 0; i < this.llmModels.length; i++) {
      if (this.llmModels[i].id === id) { return this.llmModels[i]; }
    }
    return null;
  }

  private showsLlmBaseUrl(): boolean {
    if (this.sysEnvScope !== 'assistant') { return true; }
    const p = this.selectedLlmProvider();
    return p === null || p.oauthMethods.length === 0;
  }

  private showsLlmApiKey(): boolean {
    if (this.sysEnvScope !== 'assistant') { return true; }
    const p = this.selectedLlmProvider();
    return p === null || p.supportsApiKey;
  }

  private showsLlmApiProtocol(): boolean {
    if (this.sysEnvScope !== 'assistant') { return true; }
    return showsLlmApiProtocolField(this.selectedLlmProvider(), this.selectedLlmModel());
  }

  private async loadLlmProviders(owner: number, preserveBaseUrl: boolean): Promise<void> {
    this.loadingLlmProviders = true;
    try {
      const providers = await MoviePilotRepository.shared().listLlmProviders(owner);
      if (owner !== this.llmOwner || !this.showSystemEnvSheet) { return; }
      this.llmProviders = providers;
      const p = this.selectedLlmProvider();
      if (p) {
        const next: Record<string, string> = {};
        for (const k of Object.keys(this.sysDraft)) { next[k] = this.sysDraft[k]; }
        const curUrl = (next['LLM_BASE_URL'] ?? '').trim();
        if ((!preserveBaseUrl || (!curUrl.length && p.defaultBaseUrl.length > 0)) && next['LLM_BASE_URL'] !== undefined) {
          next['LLM_BASE_URL'] = p.defaultBaseUrl;
        }
        if (next['LLM_BASE_URL_PRESET'] !== undefined && !(next['LLM_BASE_URL_PRESET'] ?? '').trim().length) {
          const matched = matchingLlmPresetId(p, next['LLM_BASE_URL'] ?? '');
          next['LLM_BASE_URL_PRESET'] = matched || (p.baseUrlPresets.length > 0 ? p.baseUrlPresets[0].id : '');
        }
        this.sysDraft = next;
      }
    } catch {
      // 目录不可用时保持普通表单编辑可用
    } finally {
      this.loadingLlmProviders = false;
    }
  }

  private async loadLlmModels(forceRefresh: boolean): Promise<void> {
    const p = this.selectedLlmProvider();
    if (!p) { return; }
    const reqId = ++this.llmModelRequestId;
    this.loadingLlmModels = true;
    this.llmModelsError = '';
    try {
      const payload = await MoviePilotRepository.shared().listLlmModels(this.llmOwner, p.id, this.sysDraft, forceRefresh);
      if (reqId !== this.llmModelRequestId || !this.showSystemEnvSheet) { return; }
      this.llmModels = payload.models;
      if (payload.authStatus) {
        const updated: LlmProviderInfo[] = [];
        for (let i = 0; i < this.llmProviders.length; i++) {
          const item = this.llmProviders[i];
          if (item.id === p.id) {
            updated.push({
              id: item.id, name: item.name, runtime: item.runtime, defaultBaseUrl: item.defaultBaseUrl,
              baseUrlPresets: item.baseUrlPresets, baseUrlEditable: item.baseUrlEditable,
              requiresBaseUrl: item.requiresBaseUrl, supportsApiKey: item.supportsApiKey,
              apiKeyLabel: item.apiKeyLabel, apiKeyHint: item.apiKeyHint,
              supportsModelRefresh: item.supportsModelRefresh, oauthMethods: item.oauthMethods,
              description: item.description, authStatus: payload.authStatus
            });
          } else { updated.push(item); }
        }
        this.llmProviders = updated;
      }
      const curModel = (this.sysDraft['LLM_MODEL'] ?? '').trim();
      let matched: LlmModelInfo | null = null;
      for (let i = 0; i < payload.models.length; i++) {
        if (payload.models[i].id === curModel) { matched = payload.models[i]; break; }
      }
      if (!matched && payload.models.length > 0) { matched = payload.models[0]; }
      if (matched) {
        const next: Record<string, string> = {};
        for (const k of Object.keys(this.sysDraft)) { next[k] = this.sysDraft[k]; }
        if (next['LLM_MODEL'] !== undefined) { next['LLM_MODEL'] = matched.id; }
        if (matched.contextTokensK !== null && next['LLM_MAX_CONTEXT_TOKENS'] !== undefined) {
          next['LLM_MAX_CONTEXT_TOKENS'] = String(matched.contextTokensK);
        }
        this.sysDraft = next;
      }
    } catch (err) {
      if (reqId === this.llmModelRequestId) {
        this.llmModelsError = err instanceof Error ? err.message : '获取模型列表失败';
      }
    } finally {
      if (reqId === this.llmModelRequestId) { this.loadingLlmModels = false; }
    }
  }

  private selectLlmProvider(p: LlmProviderInfo): void {
    const next: Record<string, string> = {};
    for (const k of Object.keys(this.sysDraft)) { next[k] = this.sysDraft[k]; }
    next['LLM_PROVIDER'] = p.id;
    if (next['LLM_BASE_URL'] !== undefined) { next['LLM_BASE_URL'] = p.defaultBaseUrl; }
    if (next['LLM_BASE_URL_PRESET'] !== undefined) {
      next['LLM_BASE_URL_PRESET'] = p.baseUrlPresets.length > 0 ? p.baseUrlPresets[0].id : '';
    }
    if (next['LLM_API_KEY'] !== undefined) { next['LLM_API_KEY'] = ''; }
    if (next['LLM_MODEL'] !== undefined) { next['LLM_MODEL'] = ''; }
    if (next['LLM_MAX_CONTEXT_TOKENS'] !== undefined) { next['LLM_MAX_CONTEXT_TOKENS'] = '128'; }
    if (next['LLM_API_PROTOCOL'] !== undefined) { next['LLM_API_PROTOCOL'] = 'auto'; }
    this.sysDraft = next;
    this.llmModelRequestId++;
    this.llmTestRequestId++;
    this.loadingLlmModels = false;
    this.testingLlm = false;
    this.llmModels = [];
    this.llmModelsError = '';
    this.llmTestMessage = '';
    if (canRefreshLlmModels(p, next)) {
      this.loadLlmModels(false);
    }
  }

  private async startLlmAuth(methodId: string): Promise<void> {
    const p = this.selectedLlmProvider();
    if (!p || this.llmAuthBusy) { return; }
    this.llmAuthBusy = true;
    try {
      const session = await MoviePilotRepository.shared().startLlmAuth(this.llmOwner, p.id, methodId);
      if (this.showSystemEnvSheet) {
        this.activeLlmAuthSession = session;
        this.showLlmAuthSheet = true;
      }
    } catch (err) {
      this.sysEnvNotice = err instanceof Error ? err.message : '发起授权失败';
    } finally {
      this.llmAuthBusy = false;
    }
  }

  private confirmDisconnectLlmAuth(): void {
    const p = this.selectedLlmProvider();
    if (!p || this.llmAuthBusy) { return; }
    this.getUIContext().showAlertDialog({
      title: '断开授权',
      message: `确认断开 ${p.name} 的 OAuth 授权？`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '断开授权',
        fontColor: '#E84855',
        action: async () => {
          this.llmAuthBusy = true;
          try {
            await MoviePilotRepository.shared().disconnectLlmAuth(this.llmOwner, p.id);
            await this.loadLlmProviders(this.llmOwner, true);
            this.sysEnvNotice = '已断开提供商授权';
          } catch (err) {
            this.sysEnvNotice = err instanceof Error ? err.message : '断开授权失败';
          } finally {
            this.llmAuthBusy = false;
          }
        }
      }
    });
  }

  private async testLlmConnection(): Promise<void> {
    const p = this.selectedLlmProvider();
    const snap = buildLlmSnapshot(this.sysDraft);
    if (!canTestLlmSnapshot(snap, p !== null && p.authStatus.connected) || this.testingLlm || this.sysEnvSaving) { return; }
    const snapKey = llmSnapshotKey(snap);
    const reqId = ++this.llmTestRequestId;
    this.testingLlm = true;
    this.llmTestMessage = '';
    try {
      const res = await MoviePilotRepository.shared().testLlmConnection(this.llmOwner, snap);
      if (reqId !== this.llmTestRequestId || llmSnapshotKey(buildLlmSnapshot(this.sysDraft)) !== snapKey) { return; }
      this.llmTestIsError = false;
      let msg = 'LLM 调用测试成功';
      if (res.durationMs !== null) { msg += `（${res.durationMs}ms）`; }
      if (res.replyPreview.trim().length > 0) { msg += `：${res.replyPreview.trim().slice(0, 40)}`; }
      this.llmTestMessage = msg;
    } catch (err) {
      if (reqId !== this.llmTestRequestId || llmSnapshotKey(buildLlmSnapshot(this.sysDraft)) !== snapKey) { return; }
      this.llmTestIsError = true;
      this.llmTestMessage = err instanceof Error ? err.message : 'LLM 调用测试失败';
    } finally {
      if (reqId === this.llmTestRequestId) { this.testingLlm = false; }
    }
  }

  private async loadAgentMcpServers(owner: number): Promise<void> {
    this.loadingAgentMcp = true;
    try {
      const servers = await MoviePilotRepository.shared().fetchAgentMcpServers(owner);
      if (owner === this.llmOwner && this.showSystemEnvSheet) {
        this.agentMcpServers = servers;
      }
    } catch {
      // MCP 列表失败不阻塞基础设置编辑
    } finally {
      this.loadingAgentMcp = false;
    }
  }

  private enabledMcpCount(): number {
    let count = 0;
    for (let i = 0; i < this.agentMcpServers.length; i++) {
      if (this.agentMcpServers[i].enabled) { count++; }
    }
    return count;
  }

  /** 判断服务端分组是否属于当前打开的设置页作用域（智能助手与模型音频收口至智能助手页）。 */
  private isSystemGroupInScope(group: string): boolean {
    const isAssistantGroup = group === '智能助手' || group === '模型与音频';
    return this.sysEnvScope === 'assistant' ? isAssistantGroup : !isAssistantGroup;
  }

  /** 只为后端返回且当前可用的字段创建控件。 */
  private systemRows(group: string): SystemField[] {
    if (!this.isSystemGroupInScope(group)) { return []; }
    return this.sysPolicy?.fields.filter((field: SystemField) => {
      if (field.group !== group || !field.visible(this.sysDraft, this.resourceSearchEnable)) { return false; }
      if (this.sysEnvScope === 'assistant') {
        if (field.key === 'LLM_BASE_URL_PRESET') { return false; }
        if (field.key === 'LLM_BASE_URL' || field.key === 'LLM_USER_AGENT') { return this.showsLlmBaseUrl(); }
        if (field.key === 'LLM_API_KEY') { return this.showsLlmApiKey(); }
        if (field.key === 'LLM_API_PROTOCOL') { return this.showsLlmApiProtocol(); }
        if (field.key === 'AI_AGENT_PET' && this.sysDraft['AI_AGENT_HIDE_ENTRY'] === 'true') { return false; }
      }
      return true;
    }) ?? [];
  }

  /** 依赖开关变化时自动隐藏不再包含控件的分组。 */
  private systemGroups(): string[] {
    const groups: string[] = [];
    for (const field of this.sysPolicy?.fields ?? []) {
      if (this.isSystemGroupInScope(field.group) && !groups.includes(field.group) &&
        field.visible(this.sysDraft, this.resourceSearchEnable)) {
        groups.push(field.group);
      }
    }
    return groups;
  }

  /** 仅逗号分隔列表与已知长文本使用上下两行多行输入，其余参数统一右对齐置于行尾。 */
  private isSystemMultilineField(row: SystemField): boolean {
    return row.kind === 'list' || SYSTEM_MULTILINE_FIELD_KEYS.includes(row.key);
  }

  /** 返回高级设置枚举项的当前展示文本，服务端返回未知原值时保留展示。 */
  private systemOptionLabel(row: SystemField): string {
    const current = this.sysDraft[row.key] ?? '';
    const idx = row.options.indexOf(current);
    if (idx >= 0 && idx < row.labels.length) {
      return row.labels[idx];
    }
    return current.length > 0 ? current : '默认';
  }

  /** 高级设置枚举项统一下拉菜单，保持右侧选择风格与其它两端一致。 */
  @Builder
  private systemOptionMenuBuilder(row: SystemField) {
    Menu() {
      if (!row.options.includes(this.sysDraft[row.key] ?? '')) {
        MenuItem({ content: `${(this.sysDraft[row.key] ?? '').length > 0 ? this.sysDraft[row.key] : '默认'} ✓` })
      }
      ForEach(row.options, (option: string, i: number) => {
        MenuItem({ content: `${row.labels[i]}${this.sysDraft[row.key] === option ? ' ✓' : ''}` })
          .onClick(() => { this.setSystemValue(row.key, option); })
      }, (option: string) => `${row.key}_${option}`)
    }
  }

  /** 单项编辑触发联动，不修改原始基线或未提供的字段。 */
  private setSystemValue(key: string, value: string): void {
    if (this.sysEnvSaving || this.sysDraft[key] === undefined) { return; }
    const field = this.sysPolicy?.fields.find((row: SystemField) => row.key === key);
    if (!field || !this.isSystemGroupInScope(field.group)) { return; }
    const next: Record<string, string> = {};
    for (const name of Object.keys(this.sysDraft)) { next[name] = name === key ? value : this.sysDraft[name]; }
    this.sysDraft = next;
    this.sysEnvNotice = '';
    if (key === 'LLM_PROVIDER' || key === 'LLM_API_KEY' || key === 'LLM_BASE_URL' ||
      key === 'LLM_BASE_URL_PRESET' || key === 'LLM_USE_PROXY' || key === 'LLM_USER_AGENT') {
      this.llmModelRequestId++;
      this.loadingLlmModels = false;
    }
    if (key.startsWith('LLM_') || key === 'AI_AGENT_ENABLE') {
      this.llmTestRequestId++;
      this.testingLlm = false;
      this.llmTestMessage = '';
    }
  }

  /** 仅有可见字段改变时允许提交；`LLM_BASE_URL_PRESET` 由基础地址预设联动写入。 */
  private systemChanged(): boolean {
    const policy = this.sysPolicy;
    if (!policy) { return false; }
    if (this.sysEnvScope === 'assistant' && this.sysDraft['LLM_BASE_URL_PRESET'] !== policy.initial['LLM_BASE_URL_PRESET']) {
      return true;
    }
    return policy.fields.some((field: SystemField) => this.isSystemGroupInScope(field.group) &&
      field.visible(this.sysDraft, this.resourceSearchEnable) &&
      this.sysDraft[field.key] !== policy.initial[field.key]);
  }

  /** 保留失败草稿，只有当前会话的保存回执可以关闭弹层。 */
  private async saveSystemEnvSettings(): Promise<void> {
    if (this.sysEnvScope === 'assistant' && !this.appAgentEnabled) { return; }
    const policy = this.sysPolicy;
    if (!policy || this.sysEnvSaving || this.sysEnvLoading || !this.sysEnvLoaded || !this.systemChanged()) { return; }
    const sequence = this.sysEnvLoadSeq;
    const savedScope = this.sysEnvScope;
    const repo = MoviePilotRepository.shared();
    this.sysEnvSaving = true;
    this.sysEnvNotice = '';
    try {
      await repo.saveSystemPolicy(policy, this.sysDraft);
      if (sequence !== this.sysEnvLoadSeq || !repo.canConfigureSystem(policy.owner)) { return; }
      if (savedScope === 'assistant') {
        HarmonyAgentPetManager.shared().refresh(false).catch(() => {});
      }
      this.closeSystemEnvSheet();
      this.notice = savedScope === 'assistant' ? '已保存智能助手设置' : '已保存高级系统设置';
    } catch {
      if (sequence === this.sysEnvLoadSeq) { this.sysEnvNotice = '未能保存全部设置，请检查输入和服务端变化后重试'; }
    } finally {
      if (sequence === this.sysEnvLoadSeq) { this.sysEnvSaving = false; }
    }
  }

  /** 每次进入重新读取已保存规则；取消只关闭草稿，不发起写请求。 */
  private async openSubscribeSearchSettings(): Promise<void> {
    if (this.resourceSearchEnable === false) { return; }
    const sequence = ++this.subRulesLoadSeq;
    this.showSubscribeSearchSheet = true;
    this.savingSubSearch = false;
    this.subscribeBaseline = {};
    this.loadingSubRules = true;
    this.subRulesLoaded = false;
    this.musicScopeLoaded = false;
    this.musicRssLoaded = false;
    this.subRulesNotice = '';
    this.rulePickerTarget = '';
    try {
      const repo = MoviePilotRepository.shared();
      this.subscriptionOwner = repo.settingsSessionGeneration();
      const loaded = await Promise.all([
        repo.fetchSubscribeRuleSettings(),
        repo.fetchSystemSettingNumberArray('RssSites'),
        repo.fetchSystemSettingNumberArray('IndexerSites'),
        repo.fetchSystemSettingString('SEARCH_SOURCE', 'themoviedb'),
        repo.fetchSubscriptionPolicy(),
        repo.fetchSystemSettingString('SubscribeSearchStrategy', 'smart'),
        this.musicEnabled ? repo.fetchMusicSiteIds().catch((): null => null) : Promise.resolve(null),
        this.musicEnabled ? repo.fetchSystemSettingNumberArray('MusicIndexerSites').catch((): null => null) : Promise.resolve(null),
        this.musicEnabled ? repo.fetchSystemSettingNumberArray('MusicRssSites').catch((): null => null) : Promise.resolve(null)
      ]);
      if (sequence !== this.subRulesLoadSeq || !this.showSubscribeSearchSheet) { return; }
      if (this.subscriptionOwner !== repo.settingsSessionGeneration() || !loaded[5]) { throw new Error('订阅配置失效'); }
      const rules = loaded[0];
      this.rssSiteIds = loaded[1];
      this.indexerSiteIds = loaded[2];
      this.searchSource = loaded[3];
      this.searchSourcesList = this.searchSource.split(',').map((value: string) => value.trim()).filter((value: string) => value.length > 0);
      const env = loaded[4];
      this.subscribeMode = env['SUBSCRIBE_MODE'] as string;
      this.timedSearch = env['SUBSCRIBE_SEARCH'] as boolean;
      this.searchMultipleName = env['SEARCH_MULTIPLE_NAME'] as boolean;
      this.localExistsSearch = env['LOCAL_EXISTS_SEARCH'] as boolean;
      this.downloadSubtitle = env['DOWNLOAD_SUBTITLE'] as boolean;
      this.rssMinutes = env['SUBSCRIBE_RSS_INTERVAL'] as number;
      this.searchHours = env['SUBSCRIBE_SEARCH_INTERVAL'] as number;
      this.torrentTag = env['TORRENT_TAG'] as string;
      this.searchStrategy = loaded[5];
      const music = loaded[6];
      if (this.musicEnabled && music !== null) {
        this.musicSiteOptions = this.allSitesList.filter((site: MpSiteItem) => site.isActive && music.includes(site.id));
        const search = loaded[7];
        const subscribe = loaded[8];
        if (search !== null) {
          this.musicIndexerSiteIds = search;
          this.musicScopeLoaded = true;
        }
        if (subscribe !== null) {
          this.musicRssSiteIds = subscribe;
          this.musicRssLoaded = true;
        }
      }
      if (rules) {
        this.allRuleGroups = rules.options;
        this.subscribeRuleGroups = rules.subscribeGroups;
        this.bestVersionRuleGroups = rules.bestVersionGroups;
        this.searchRuleGroups = rules.searchGroups;
        this.subscribeBaseline = this.subscriptionValues();
        this.subRulesLoaded = true;
      } else {
        this.subRulesNotice = '订阅与搜索设置加载失败，请重试';
      }
    } catch {
      if (sequence === this.subRulesLoadSeq) { this.subRulesNotice = '订阅与搜索设置加载失败，请重试'; }
    } finally {
      if (sequence === this.subRulesLoadSeq) { this.loadingSubRules = false; }
    }
  }

  /** 当前展开用途的独立选择，保留已选但暂未出现在列表中的规则名称。 */
  private selectedRuleGroups(target: string): string[] {
    if (target === 'subscribe') { return this.subscribeRuleGroups; }
    if (target === 'best') { return this.bestVersionRuleGroups; }
    return this.searchRuleGroups;
  }

  /** 默认清空当前用途；多选只修改本地草稿，保存按钮统一提交。 */
  private toggleRuleGroup(target: string, group: string): void {
    const current = this.selectedRuleGroups(target);
    const next = group.length === 0 ? [] : current.includes(group) ? current.filter((name: string) => name !== group) : [...current, group];
    if (target === 'subscribe') { this.subscribeRuleGroups = next; }
    else if (target === 'best') { this.bestVersionRuleGroups = next; }
    else { this.searchRuleGroups = next; }
  }

  /** 环境接口的布尔、数字和标签原样提交，关闭定时搜索不覆盖已配置的周期。 */
  private subscriptionEnvironment(): Record<string, Object> {
    const env: Record<string, Object> = {};
    env['SUBSCRIBE_MODE'] = this.subscribeMode;
    env['SUBSCRIBE_RSS_INTERVAL'] = this.rssMinutes;
    env['SUBSCRIBE_SEARCH'] = this.timedSearch;
    env['SUBSCRIBE_SEARCH_INTERVAL'] = this.searchHours;
    env['LOCAL_EXISTS_SEARCH'] = this.localExistsSearch;
    env['SEARCH_MULTIPLE_NAME'] = this.searchMultipleName;
    env['DOWNLOAD_SUBTITLE'] = this.downloadSubtitle;
    env['TORRENT_TAG'] = this.torrentTag;
    return env;
  }

  /** 记录当前草稿的 JSON 值，四个站点范围和三类规则组分别比较。 */
  private subscriptionValues(): Record<string, string> {
    const values: Record<string, string> = {};
    values['SEARCH_SOURCE'] = JSON.stringify(this.searchSource);
    values['SubscribeSearchStrategy'] = JSON.stringify(this.searchStrategy);
    values['RssSites'] = JSON.stringify(this.rssSiteIds);
    values['IndexerSites'] = JSON.stringify(this.indexerSiteIds);
    if (this.musicEnabled && this.musicScopeLoaded) { values['MusicIndexerSites'] = JSON.stringify(this.musicIndexerSiteIds); }
    if (this.musicEnabled && this.musicRssLoaded) { values['MusicRssSites'] = JSON.stringify(this.musicRssSiteIds); }
    values['SubscribeFilterRuleGroups'] = JSON.stringify(this.subscribeRuleGroups);
    values['BestVersionFilterRuleGroups'] = JSON.stringify(this.bestVersionRuleGroups);
    values['SearchFilterRuleGroups'] = JSON.stringify(this.searchRuleGroups);
    const env = this.subscriptionEnvironment();
    for (const key of Object.keys(env)) { values[key] = JSON.stringify(env[key]); }
    return values;
  }

  /** 未读取的字段、隐藏的周期和未改动值不生成请求。 */
  private pendingSubscriptionKeys(values: Record<string, string>): string[] {
    return Object.keys(values).filter((key: string) => this.subscribeBaseline[key] !== undefined &&
      this.subscribeBaseline[key] !== values[key] && (key !== 'SUBSCRIBE_SEARCH_INTERVAL' || this.timedSearch));
  }

  /** 逐项确认并推进基线，失败只重试未提交的项。关闭、重开或切换实例后不再写入。 */
  private async saveSubscribeSearchSettings(): Promise<void> {
    if (this.savingSubSearch || !this.subRulesLoaded || this.loadingSubRules || !this.showSubscribeSearchSheet) { return; }
    const repo = MoviePilotRepository.shared();
    const sequence = this.subRulesLoadSeq;
    const values = this.subscriptionValues();
    const keys = this.pendingSubscriptionKeys(values);
    if (!keys.length) { return; }
    const env = this.subscriptionEnvironment();
    this.savingSubSearch = true;
    try {
      for (const key of keys) {
        if (sequence !== this.subRulesLoadSeq || !this.showSubscribeSearchSheet || !this.resourceSearchEnable) { return; }
        if (this.subscriptionOwner !== repo.settingsSessionGeneration()) { this.showSubscribeSearchSheet = false; return; }
        if (!this.musicEnabled && (key === 'MusicRssSites' || key === 'MusicIndexerSites')) { continue; }
        let saved: boolean;
        if (env[key] !== undefined) {
          const patch: Record<string, Object> = {};
          patch[key] = env[key];
          saved = await repo.saveSystemEnv(patch);
        } else {
          saved = await repo.saveSystemSettingScalar(key, values[key]);
        }
        if (sequence !== this.subRulesLoadSeq || !this.showSubscribeSearchSheet) { return; }
        if (this.subscriptionOwner !== repo.settingsSessionGeneration()) { this.showSubscribeSearchSheet = false; return; }
        if (!saved) { this.subRulesNotice = '部分设置保存失败，请重试'; return; }
        this.subscribeBaseline[key] = values[key];
      }
      if (this.pendingSubscriptionKeys(this.subscriptionValues()).length === 0) {
        this.subRulesNotice = '';
        this.showSubscribeSearchSheet = false;
        this.notice = '已保存订阅与搜索设置';
      }
    } catch {
      if (sequence === this.subRulesLoadSeq) { this.subRulesNotice = '部分设置保存失败，请重试'; }
    } finally {
      if (sequence === this.subRulesLoadSeq) { this.savingSubSearch = false; }
    }
  }

  /** 保存当前配置副本，目录在提交边界再次执行跨实例链接限制。 */
  private async saveCrud(): Promise<void> {
    if (this.crudKind === 'directory' && !this.validDirectoryDraft()) { return; }
    if (this.crudKind === 'downloader' && !this.validDownloaderDraft()) { return; }
    if (this.crudKind === 'mediaserver' && !this.validServerDraft()) { return; }
    if (this.crudSaving || this.crudName.trim().length === 0) { return; }
    this.crudSaving = true;
    const repo = MoviePilotRepository.shared();
    let ok = false;
    try {
      if (this.crudKind === 'downloader') {
        ok = await repo.saveDownloader({
          name: this.crudName.trim(), type: this.crudType, host: this.crudHost.trim(),
          username: this.crudUser.trim(), password: this.crudPass, apikey: this.crudApiKey.trim(), playHost: '',
          enabled: this.crudEnabled, isDefault: this.crudDefault, rawJson: this.crudRawJson, downloader: this.downloaderOptions
        }, this.crudCreate ? null : this.crudOrigName, this.crudOwner);
      } else if (this.crudKind === 'mediaserver') {
        ok = await repo.saveMediaServer({
          name: this.crudName.trim(), type: this.crudType, host: this.crudHost.trim(), username: this.crudUser.trim(),
          password: this.crudPass, apikey: this.crudApiKey.trim(), playHost: this.crudPlayHost.trim(),
          enabled: this.crudEnabled, isDefault: false, rawJson: this.crudRawJson, media: this.mediaOptions
        }, this.crudCreate ? null : this.crudOrigName, this.crudOwner);
      } else {
        this.reconcileDirectoryTransferMode();
        const category = this.selectedDirectoryCategory();
        ok = await repo.saveDirectory({
          name: this.crudName.trim(), priority: Number(this.dirPriority),
          storage: this.dirStorage, downloadPath: this.dirDlPath.trim(),
          libraryStorage: this.dirLibStorage, libraryPath: this.dirLibPath.trim(),
          transferType: this.dirTransferType, monitorType: this.dirMonitorType,
          mediaType: this.dirMediaType, overwriteMode: this.dirOverwriteMode, monitorMode: this.dirMonitorMode,
          mediaCategoryId: category?.id ?? '', mediaCategory: category?.path ?? '',
          downloadTypeFolder: this.dirDlTypeFolder, downloadCategoryFolder: this.dirDlCatFolder,
          libraryTypeFolder: this.dirLibTypeFolder, libraryCategoryFolder: this.dirLibCatFolder,
          renaming: this.dirRenaming, scraping: this.dirScraping, notify: this.dirNotify,
          rawJson: this.crudRawJson
        }, this.crudCreate ? null : this.crudOrigName, this.crudOwner);
      }
    } catch {
      ok = false;
    }
    if (this.crudOwner !== repo.settingsSessionGeneration()) { this.crudSaving = false; this.showCrudEditor = false; return; }
    this.crudSaving = false;
    if (this.crudKind === 'directory' && !ok) { this.directoryError = '保存未确认，请核对目录和分类后重试'; return; }
    if (this.crudKind === 'mediaserver' && !ok) { this.mediaError = '保存失败，请检查配置或刷新后重试'; return; }
    if (this.crudKind === 'downloader' && !ok) {
      this.downloaderError = '保存失败，请检查配置或刷新后重试';
      return;
    }
    if (ok) { this.showCrudEditor = false; }
    this.notice = ok ? `已保存「${this.crudName.trim()}」` : '保存失败，请检查配置';
    await this.loadSettingsSummary();
  }

  /** 确认前固定用户看到的版本，列表按钮和编辑器按钮分别使用各自的原记录。 */
  private confirmDeleteItem(kind: string, name: string, snapshot: string = this.crudRawJson, owner: number = this.crudOwner): void {
    if (this.crudSaving) { return; }
    const kindLabel = kind === 'downloader' ? '下载器' : (kind === 'mediaserver' ? '媒体服务器' : '整理目录');
    this.getUIContext().showAlertDialog({
      title: `删除${kindLabel}`,
      message: `确定要删除${kindLabel}「${name}」吗？此操作无法撤销。`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: () => {
          this.executeDeleteItem(kind, name, snapshot, owner);
        }
      }
    });
  }

  /** 读取失败时保留现有配置，下载器删除不允许跨会话或替换确认目标。 */
  private async executeDeleteItem(kind: string, name: string, snapshot: string, owner: number): Promise<void> {
    if (this.crudSaving) { return; }
    const repo = MoviePilotRepository.shared();
    if (kind === 'downloader' && (!this.resourceSearchEnable || owner !== repo.settingsSessionGeneration())) { return; }
    this.crudSaving = true;
    let ok = false;
    try {
      if (kind === 'downloader') { ok = await repo.deleteDownloader(name, snapshot, owner); }
      else if (kind === 'mediaserver') { ok = await repo.deleteMediaServer(name, snapshot, owner); }
      else { ok = await repo.deleteDirectory(name, snapshot, owner); }
    } catch { ok = false; }
    this.crudSaving = false;
    if (owner !== repo.settingsSessionGeneration()) { return; }
    if (kind === 'mediaserver') { this.mediaError = ok ? '' : '删除失败，请刷新后重试'; }
    if (kind === 'downloader') { this.downloaderError = ok ? '' : '删除失败，请刷新后重试'; }
    if (ok) { this.showCrudEditor = false; }
    this.notice = ok ? `已删除「${name}」` : '删除失败';
    await this.loadSettingsSummary();
  }

  private copyTextToClipboard(text: string): void {
    try {
      const pbData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(pbData);
      this.authCodeHint = '已复制绑定码到系统剪贴板';
    } catch {
      this.authCodeHint = '复制失败，请手动记录上方绑定码';
    }
  }

  /** 授权请求失败时保留已加载列表并提示，不将失败显示为空成员；非超级管理员不请求管理员授权列表。 */
  private async reloadAuthorizations(): Promise<void> {
    if (!this.isSuperuser) {
      return;
    }
    this.loadingAuth = true;
    try {
      this.authorizations = await MoviePilotRepository.shared().fetchAuthorizations();
    } catch (error) {
      this.authCodeHint = (error as Error).message || '加载渠道授权失败';
    } finally {
      this.loadingAuth = false;
    }
  }

  /** 生成绑定码后刷新成员，网络错误也必须恢复按钮状态。 */
  private async generateBindingCode(): Promise<void> {
    this.authGenerating = true;
    try {
      const result = await MoviePilotRepository.shared().generateAuthorizationCode();
      this.authCode = result.code;
      this.authCodeHint = result.message;
      await this.reloadAuthorizations();
    } catch (error) {
      this.authCodeHint = (error as Error).message || '生成关联码失败';
    } finally {
      this.authGenerating = false;
    }
  }

  /** 当前账号的通行密钥管理半模态，不影响其它设置与管理员权限。 */
  @Builder
  private passkeySettingsSheetBuilder() {
    NativePasskeySettingsSheet({ isDark: this.isDark, onClose: () => { this.showPasskeySettingsSheet = false; } })
  }

  /** 扫一扫配对 Apple TV 免密授权半模态。 */
  @Builder
  private tvPairingSheetBuilder() {
    TvPairingSheet({
      isDark: this.isDark,
      serverUrl: this.serverUrl,
      userName: this.userName,
      onClose: () => { this.showTvPairingSheet = false; }
    })
  }

  @Builder
  authorizationSheetBuilder() {
    ChannelAuthorizationSheet({
      isSuperuser: this.isSuperuser,
      onClose: () => { this.showAuthorizationSheet = false; },
      onUpdated: (items: MpAuthorizationItem[]) => { this.authorizations = items; }
    })
  }

  /** 两个设置页共用来源多选与排序，改动其它字段时完整保留来源顺序。 */
  @Builder
  searchSourceOptions() {
    HarmonyFormSectionHeader({ title: '媒体搜索数据源与优先级（可多选排序）' })
    CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
      Column({ space: 12 }) {
        Text('启用媒体搜索数据源，排在前面的数据源优先返回结果：')
          .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
          ForEach(this.mediaSourceDisplayList(), (src: string[]) => {
            HarmonyEntityLogoPill({
              kind: 'media_source',
              value: src[0],
              title: src[1],
              selected: this.searchSourcesList.includes(src[0]),
              onTap: () => { this.toggleSearchSourceItem(src[0]); }
            })
          }, (src: string[]) => `ms_srch_${src[0]}`)
        }.width('100%')

        if (this.searchSourcesList.length > 1) {
          HarmonyFormDivider({ indent: 0 })
          Column({ space: 8 }) {
            Text('搜索优先级顺序').fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
            ForEach(this.searchSourcesList, (srcKey: string, idx: number) => {
              Row({ space: 8 }) {
                NativeAdaptiveBadge({ text: `#${idx + 1}`, tintHex: this.accentHex })
                HarmonyEntityLogo({ kind: 'media_source', value: srcKey, logoSize: 18, cornerRadius: 4 })
                Text(this.mediaSourceDisplayList().find((x: string[]) => x[0] === srcKey)?.[1] ?? srcKey)
                  .fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                if (idx > 0) {
                  Stack() {
                    SymbolGlyph($r('sys.symbol.chevron_up')).fontSize(14).fontColor([mpPrimaryText(this.isDark)])
                  }.width(28).height(28).borderRadius(14).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    .onClick(() => { this.moveSearchSourceItem(srcKey, -1); })
                }
                if (idx < this.searchSourcesList.length - 1) {
                  Stack() {
                    SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(14).fontColor([mpPrimaryText(this.isDark)])
                  }.width(28).height(28).borderRadius(14).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    .onClick(() => { this.moveSearchSourceItem(srcKey, 1); })
                }
              }.width('100%').alignItems(VerticalAlign.Center)
            }, (srcKey: string, idx: number) => `ms_ord_${idx}_${srcKey}`)
          }.width('100%')
        }
      }
    }
  }

  /** 数据源和同步选项复用同一张设置表单。 */
  @Builder
  mediaSourcesSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '媒体数据源',
        cancelText: '取消',
        actionText: this.savingMediaSources ? '保存中' : '保存',
        actionEnabled: !this.savingMediaSources && !this.loadingMediaSources && this.mediaSourcesLoaded,
        onCancel: () => { this.mediaSourcesLoadSeq++; this.showMediaSourcesSheet = false; },
        onAction: () => { this.saveMediaSourcesSettings(); }
      })

      if (this.mediaSourcesNotice.length > 0) {
        Text(this.mediaSourcesNotice).fontSize(12).fontColor('#E84855').width('100%')
      }
      if (this.loadingMediaSources) {
        Text('正在读取媒体数据源…').fontSize(13).fontColor(mpSecondaryText(this.isDark))
      } else if (!this.mediaSourcesLoaded) {
        NativeAdaptivePill({ title: '重新加载', onTap: () => { this.openMediaSourcesSettings(); } })
      }

      if (this.mediaSourcesLoaded) {
      Scroll() {
        Column({ space: 14 }) {
          this.searchSourceOptions()

          HarmonyFormSectionHeader({ title: '媒体识别数据源' })
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 10 }) {
              Text(this.resourceSearchEnable ? '下载与整理时优先用于解析片名与季集信息的数据源：' : '整理时优先用于解析片名与季集信息的数据源：')
                .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
              Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
                HarmonyEntityLogoPill({
                  kind: 'media_source', value: 'themoviedb', title: 'TheMovieDB',
                  selected: this.recognizeSource === 'themoviedb',
                  onTap: () => { this.recognizeSource = 'themoviedb'; }
                })
                HarmonyEntityLogoPill({
                  kind: 'media_source', value: 'douban', title: '豆瓣',
                  selected: this.recognizeSource === 'douban',
                  onTap: () => { this.recognizeSource = 'douban'; }
                })
              }.width('100%')
            }
          }

          HarmonyFormSectionHeader({ title: '元数据刮削数据源' })
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 10 }) {
              Text('生成本地 NFO 与海报背景图时优先采用的数据源：')
                .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
              Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
                HarmonyEntityLogoPill({
                  kind: 'media_source', value: 'themoviedb', title: 'TheMovieDB',
                  selected: this.scrapSource === 'themoviedb',
                  onTap: () => { this.scrapSource = 'themoviedb'; }
                })
                HarmonyEntityLogoPill({
                  kind: 'media_source', value: 'douban', title: '豆瓣',
                  selected: this.scrapSource === 'douban',
                  onTap: () => { this.scrapSource = 'douban'; }
                })
                HarmonyEntityLogoPill({
                  kind: 'media_source', value: 'bangumi', title: 'Bangumi',
                  selected: this.scrapSource === 'bangumi',
                  onTap: () => { this.scrapSource = 'bangumi'; }
                })
              }.width('100%')
            }
          }

          HarmonyFormSectionHeader({ title: '入库状态同步' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            HarmonyFormToggleRow({
              label: '同步媒体服务器入库状态',
              subtitle: '在发现与探索卡片上实时展示媒体库已入库标记',
              checked: this.mediaServerSync,
              onChange: (v: boolean) => { this.mediaServerSync = v; }
            })
          }
        }.width('100%').padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      }
    }.padding(20).width('100%').height('100%')
  }

  /** 原生展开式多选保持三类用途隔离，默认项可清空当前选择。 */
  @Builder
  subscribeRulePickerBuilder(title: string, target: string) {
    Column({ space: 10 }) {
      Row() {
        Text(title).fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
        Text(this.selectedRuleGroups(target).length === 0 ? '默认 ›' : `已选 ${this.selectedRuleGroups(target).length} 组 ›`)
          .fontSize(13).fontColor(this.accentHex)
      }.width('100%').onClick(() => { this.rulePickerTarget = this.rulePickerTarget === target ? '' : target; })
      if (this.rulePickerTarget === target && this.subRulesLoaded) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
          NativeAdaptivePill({ title: '默认', selected: this.selectedRuleGroups(target).length === 0,
            onTap: () => { this.toggleRuleGroup(target, ''); } })
          ForEach(Array.from(new Set([...this.allRuleGroups, ...this.selectedRuleGroups(target)])), (name: string) => {
            NativeAdaptivePill({ title: name, selected: this.selectedRuleGroups(target).includes(name),
              onTap: () => { this.toggleRuleGroup(target, name); } })
          }, (name: string) => `${target}_${name}`)
        }.width('100%')
      }
    }.width('100%')
  }

  /** 当前周期即使不在常用选项内也保留显示，只有明确点选才修改。 */
  @Builder
  subscriptionPeriod(title: string, current: number, unit: string, options: number[], choose: (value: number) => void) {
    Column({ space: 8 }) {
      Text(title + ' · ' + current + ' ' + unit).fontSize(14).fontColor(mpPrimaryText(this.isDark)).width('100%')
      Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
        ForEach(options, (value: number) => {
          NativeAdaptivePill({ title: String(value) + ' ' + unit, selected: current === value, onTap: () => { choose(value); } })
        }, (value: number) => title + String(value) + String(current === value))
      }.width('100%')
    }.padding(14)
  }

  /** 与 Web 对齐普通订阅的刷新、补全策略和定时搜索，洗版由后端固定全量。 */
  @Builder
  subscriptionPolicyOptions() {
    HarmonyFormSectionHeader({ title: '订阅与刷新' })
    CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
      Column() {
        Column({ space: 8 }) {
          Text('订阅模式').fontSize(14).fontColor(mpPrimaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            NativeAdaptivePill({ title: '自动', selected: this.subscribeMode === 'spider', onTap: () => { this.subscribeMode = 'spider'; } })
            NativeAdaptivePill({ title: 'RSS 订阅', selected: this.subscribeMode === 'rss', onTap: () => { this.subscribeMode = 'rss'; } })
            if (this.subscribeMode !== 'spider' && this.subscribeMode !== 'rss') {
              Text(this.subscribeMode).fontSize(13).fontColor(mpSecondaryText(this.isDark))
            }
          }
        }.padding(14)
        HarmonyFormDivider()
        this.subscriptionPeriod('刷新周期', this.rssMinutes, '分钟', [5, 10, 20, 30, 60, 720, 1440], (v: number) => { this.rssMinutes = v; })
        HarmonyFormDivider()
        Column({ space: 8 }) {
          Text('补全搜索策略').fontSize(14).fontColor(mpPrimaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            NativeAdaptivePill({ title: '智能', selected: this.searchStrategy === 'smart', onTap: () => { this.searchStrategy = 'smart'; } })
            NativeAdaptivePill({ title: '全量', selected: this.searchStrategy === 'full', onTap: () => { this.searchStrategy = 'full'; } })
            NativeAdaptivePill({ title: '单页', selected: this.searchStrategy === 'single_page', onTap: () => { this.searchStrategy = 'single_page'; } })
            if (!['smart', 'full', 'single_page'].includes(this.searchStrategy)) {
              Text(this.searchStrategy).fontSize(13).fontColor(mpSecondaryText(this.isDark))
            }
          }
          Text('洗版订阅始终使用全量搜索').fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
        }.padding(14)
        HarmonyFormDivider()
        HarmonyFormToggleRow({ label: '定时搜索', checked: this.timedSearch, onChange: (v: boolean) => { this.timedSearch = v; } })
        if (this.timedSearch) {
          HarmonyFormDivider()
          this.subscriptionPeriod('搜索周期', this.searchHours, '小时', [24, 72, 168], (v: number) => { this.searchHours = v; })
        }
        HarmonyFormDivider()
        HarmonyFormToggleRow({ label: '检查本地媒体库', checked: this.localExistsSearch, onChange: (v: boolean) => { this.localExistsSearch = v; } })
      }
    }
  }

  /** 订阅与搜索配置使用同一原生弹层，并在提交前展示加载和失败状态。 */
  @Builder
  subscribeSearchSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '订阅与搜索',
        cancelText: '取消',
        actionText: this.savingSubSearch ? '保存中' : '保存',
        actionEnabled: !this.savingSubSearch && this.subRulesLoaded && !this.loadingSubRules &&
          this.pendingSubscriptionKeys(this.subscriptionValues()).length > 0,
        onCancel: () => { this.subRulesLoadSeq++; this.showSubscribeSearchSheet = false; },
        onAction: () => { this.saveSubscribeSearchSettings(); }
      })

      Scroll() {
        Column({ space: 14 }) {
          if (this.subRulesLoaded) {
            this.searchSourceOptions()
          }

          Text('优先级规则组').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          if (this.loadingSubRules) {
            Text('正在加载规则组…').fontSize(13).fontColor(mpSecondaryText(this.isDark))
          } else if (this.subRulesNotice.length > 0) {
            Text(this.subRulesNotice).fontSize(13).fontColor('#E84855')
            if (!this.subRulesLoaded) {
              NativeAdaptivePill({ title: '重新加载', onTap: () => { this.openSubscribeSearchSettings(); } })
            }
          }
          if (this.subRulesLoaded) {
            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Column({ space: 14 }) {
                this.subscribeRulePickerBuilder('订阅优先级规则', 'subscribe')
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                this.subscribeRulePickerBuilder('洗版优先级规则', 'best')
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                this.subscribeRulePickerBuilder('搜索优先级规则', 'search')
              }
            }
          }

          if (this.subRulesLoaded) {
            this.subscriptionPolicyOptions()
            if (this.allSitesList.length > 0) {
              HarmonyFormSectionHeader({ title: `订阅站点范围（${this.rssSiteIds.length === 0 ? '全部站点' : `已选 ${this.rssSiteIds.length} 站`}）` })
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                  NativeAdaptivePill({
                    title: '全部站点',
                    selected: this.rssSiteIds.length === 0,
                    onTap: () => { this.rssSiteIds = []; }
                  })
                  ForEach(this.allSitesList, (site: MpSiteItem) => {
                    NativeAdaptivePill({
                      title: site.name,
                      selected: this.rssSiteIds.includes(site.id),
                      onTap: () => {
                        if (this.rssSiteIds.includes(site.id)) {
                          this.rssSiteIds = this.rssSiteIds.filter((id: number) => id !== site.id);
                        } else {
                          this.rssSiteIds = [...this.rssSiteIds, site.id];
                        }
                      }
                    })
                  }, (site: MpSiteItem) => `rss_site_${site.id}`)
                }.width('100%')
              }

              HarmonyFormSectionHeader({ title: `搜索站点范围（${this.indexerSiteIds.length === 0 ? '全部站点' : `已选 ${this.indexerSiteIds.length} 站`}）` })
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                  NativeAdaptivePill({
                    title: '全部站点',
                    selected: this.indexerSiteIds.length === 0,
                    onTap: () => { this.indexerSiteIds = []; }
                  })
                  ForEach(this.allSitesList, (site: MpSiteItem) => {
                    NativeAdaptivePill({
                      title: site.name,
                      selected: this.indexerSiteIds.includes(site.id),
                      onTap: () => {
                        if (this.indexerSiteIds.includes(site.id)) {
                          this.indexerSiteIds = this.indexerSiteIds.filter((id: number) => id !== site.id);
                        } else {
                          this.indexerSiteIds = [...this.indexerSiteIds, site.id];
                        }
                      }
                    })
                  }, (site: MpSiteItem) => `idx_site_${site.id}`)
                }.width('100%')
              }

              if (this.musicEnabled && this.musicScopeLoaded) {
                HarmonyFormSectionHeader({ title: '音乐搜索站点' })
                CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                  Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                    NativeAdaptivePill({
                      title: '全部音乐站点',
                      selected: this.musicIndexerSiteIds.length === 0,
                      onTap: () => { this.musicIndexerSiteIds = []; }
                    })
                    ForEach(this.musicSiteOptions, (site: MpSiteItem) => {
                      HarmonyEntityLogoPill({
                        kind: 'site',
                        value: site.name,
                        dataUri: site.iconDataUri,
                        title: site.name,
                        selected: this.musicIndexerSiteIds.includes(site.id),
                        onTap: () => {
                          this.musicIndexerSiteIds = this.musicIndexerSiteIds.includes(site.id)
                            ? this.musicIndexerSiteIds.filter((id: number) => id !== site.id)
                            : [...this.musicIndexerSiteIds, site.id];
                        }
                      })
                    }, (site: MpSiteItem) => `music_site_${site.id}`)
                  }.width('100%')
                }
              }
              if (this.musicEnabled && this.musicRssLoaded) {
                HarmonyFormSectionHeader({ title: '音乐订阅站点' })
                CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                  Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                    NativeAdaptivePill({
                      title: '全部音乐站点',
                      selected: this.musicRssSiteIds.length === 0,
                      onTap: () => { this.musicRssSiteIds = []; }
                    })
                    ForEach(this.musicSiteOptions, (site: MpSiteItem) => {
                      HarmonyEntityLogoPill({
                        kind: 'site',
                        value: site.name,
                        dataUri: site.iconDataUri,
                        title: site.name,
                        selected: this.musicRssSiteIds.includes(site.id),
                        onTap: () => {
                          this.musicRssSiteIds = this.musicRssSiteIds.includes(site.id)
                            ? this.musicRssSiteIds.filter((id: number) => id !== site.id)
                            : [...this.musicRssSiteIds, site.id];
                        }
                      })
                    }, (site: MpSiteItem) => `music_rss_site_${site.id}`)
                  }.width('100%')
                }
              }
            }

            HarmonyFormSectionHeader({ title: '搜索与下载' })
            CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
              Column() {
                HarmonyFormInputRow({ label: '下载标签', value: this.torrentTag, placeholder: 'MOVIEPILOT',
                  onChange: (v: string) => { this.torrentTag = v; } })
                HarmonyFormDivider()
                HarmonyFormToggleRow({ label: '多名称搜索', checked: this.searchMultipleName,
                  onChange: (v: boolean) => { this.searchMultipleName = v; } })
                HarmonyFormDivider()
                HarmonyFormToggleRow({ label: '下载站点字幕', checked: this.downloadSubtitle,
                  onChange: (v: boolean) => { this.downloadSubtitle = v; } })
              }
            }
          }

          Text('默认订阅规则').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 12 }) {
              Row() {
                Column({ space: 2 }) {
                  Text('电影默认订阅规则').fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('画质、洗版与订阅时弹出编辑框预设').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(14).fontColor([mpSecondaryText(this.isDark)])
              }
              .width('100%')
              .onClick(() => { this.openDefaultSubscribeRuleEditor('电影'); })

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('电视剧默认订阅规则').fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('画质、全集洗版与订阅时弹出编辑框预设').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(14).fontColor([mpSecondaryText(this.isDark)])
              }
              .width('100%')
              .onClick(() => { this.openDefaultSubscribeRuleEditor('电视剧'); })

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              if (this.musicEnabled) {
              Row() {
                Column({ space: 2 }) {
                  Text('音乐默认订阅规则').fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('音质与订阅时弹出编辑框预设').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(14).fontColor([mpSecondaryText(this.isDark)])
              }
              .width('100%')
              .onClick(() => { this.openDefaultSubscribeRuleEditor('音乐'); })
              }
            }
          }
        }.width('100%').enabled(!this.savingSubSearch).padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      Blank().width(0).height(0).bindSheet($$this.showLlmAuthSheet, this.llmAuthSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showLlmModelPicker, this.llmModelPickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAgentMcpSheet, this.agentMcpSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }.padding(20).width('100%').height('100%')
  }

  /** 只有成功读取默认规则才创建编辑器，失败留在当前入口并显示可重试错误。 */
  private async openDefaultSubscribeRuleEditor(mediaType: string): Promise<void> {
    const sequence = ++this.defaultRuleLoadSeq;
    try {
      const draft = await MoviePilotRepository.shared().fetchDefaultSubscribeConfig(mediaType);
      if (sequence !== this.defaultRuleLoadSeq || !this.showSubscribeSearchSheet) { return; }
      this.defaultSubscribeRuleDraft = draft;
      this.showDefaultSubscribeRuleSheet = true;
    } catch {
      if (sequence === this.defaultRuleLoadSeq) { this.subRulesNotice = '读取默认订阅规则失败，请重试'; }
    }
  }

  @Builder
  defaultSubscribeRuleSheetBuilder() {
    if (this.defaultSubscribeRuleDraft !== null) {
      HarmonySubscribeEditorSheet({
        item: this.defaultSubscribeRuleDraft,
        isDefaultRule: true,
        onDismiss: () => {
          this.showDefaultSubscribeRuleSheet = false;
          this.defaultSubscribeRuleDraft = null;
        },
        onSaved: (_updated: MpSubscribeItem, msg: string) => {
          this.notice = msg;
        }
      })
    }
  }

  /** 将设置页语言选择保存到当前实例，沿用连接页的选择弹窗。 */
  @Builder
  languageSheetBuilder() {
    HarmonyLanguageSelection({
      locale: this.locale,
      onCancel: () => { this.showLanguageSheet = false; },
      onSelect: (code: string) => {
        HarmonyAppearanceStore.selectLanguage(code, RustCoreBridge.normalizeServerAddress(this.serverUrl));
        this.persistAppearanceToDisk();
        this.showLanguageSheet = false;
      }
    })
  }

  @Builder
  appearanceSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '主题与外观',
        cancelText: '完成',
        actionText: '恢复默认',
        onCancel: () => {
          this.persistAppearanceToDisk();
          this.showAppearanceSheet = false;
        },
        onAction: () => {
          HarmonyAppearanceStore.resetDefaults();
          this.persistAppearanceToDisk();
        }
      })

      Scroll() {
        Column({ space: 14 }) {
          Text('显示模式').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          HarmonySegmentedSwitch({
            options: ['深色', '浅色', '跟随系统'],
            selectedIndex: this.modeIndex(),
            onSelect: (idx: number) => {
              const nextMode: HarmonyAppearanceMode = idx === 0 ? 'dark' : (idx === 1 ? 'light' : 'system');
              HarmonyAppearanceStore.applyMode(nextMode);
              this.persistAppearanceToDisk();
            }
          })

          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 12 }) {
              Row() {
                Column({ space: 2 }) {
                  Text('AMOLED 纯黑模式').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('深色画布切换纯黑 #000000，极致对比与省电').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.pureBlack })
                  .selectedColor(this.accentHex)
                  .onChange((v: boolean) => {
                    this.pureBlack = v;
                    this.persistAppearanceToDisk();
                  })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('沉浸动态光感').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text(HarmonyDynamicLight.tierLabel()).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.dynamicLight })
                  .selectedColor(this.accentHex)
                  .onChange((v: boolean) => {
                    this.dynamicLight = v;
                    this.persistAppearanceToDisk();
                  })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text(this.settingsText('二级页面滚动折叠底栏')).fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text(this.settingsText('主页面始终展开；开启后仅二级页面向下浏览时折叠导航栏')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.collapseBottomNavOnSubpageScroll })
                  .selectedColor(this.accentHex)
                  .onChange((v: boolean) => {
                    this.collapseBottomNavOnSubpageScroll = v;
                    this.persistAppearanceToDisk();
                  })
              }.width('100%')
            }
          }

          Text('鸿蒙主题色板').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Grid() {
            ForEach(HARMONY_PALETTES, (p: HarmonyPalettePreset) => {
              GridItem() {
                Row({ space: 10 }) {
                  Stack() {
                    if (this.paletteId === p.id) {
                      SymbolGlyph($r('sys.symbol.checkmark')).fontSize(15).fontColor([Color.White])
                    }
                  }
                  .width(32).height(32).borderRadius(16)
                  .backgroundColor(this.isDark ? p.accentDark : p.accentLight)

                  Column({ space: 2 }) {
                    Text(p.titleZh)
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(p.subtitleZh)
                      .fontSize(12)
                      .fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                }
                .width('100%')
                .padding(12)
                .borderRadius(16)
                .backgroundColor(this.paletteId === p.id
                  ? HarmonyAppearanceStore.withAlpha(this.isDark ? p.accentDark : p.accentLight, this.isDark ? '2B' : '1A')
                  : HarmonyThemeColors.card(this.isDark, this.paletteId))
                .border({
                  width: this.paletteId === p.id ? 1.5 : 0.6,
                  color: this.paletteId === p.id ? (this.isDark ? p.accentDark : p.accentLight) : HarmonyThemeColors.borderSubtle(this.isDark),
                  radius: 16
                })
                .onClick(() => {
                  HarmonyAppearanceStore.applyPalette(p.id, this.isDark);
                  this.persistAppearanceToDisk();
                })
              }
            }, (p: HarmonyPalettePreset) => p.id)
          }
          .columnsTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp) >= 680 ? '1fr 1fr 1fr' : '1fr 1fr')
          .columnsGap(10)
          .rowsGap(10)
          .width('100%')
        }.width('100%').padding({ bottom: 28 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      Blank().width(0).height(0).bindSheet($$this.showLlmAuthSheet, this.llmAuthSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showLlmModelPicker, this.llmModelPickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAgentMcpSheet, this.agentMcpSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }.padding(20).width('100%').height('100%')
  }

  /** 下载器读取失败时保留重试入口，禁止直接新建。 */
  @Builder
  downloadersSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: (this.loadingSummary && this.downloaders.length === 0)
          ? '下载器'
          : `下载器 (${this.downloaders.length})`,
        cancelText: '关闭',
        actionText: '新增',
        onCancel: () => { this.showDownloadersSheet = false; },
        actionEnabled: this.downloadersOwner >= 0 && !this.downloadersLoadFailed && !this.crudSaving && !this.loadingSummary,
        onAction: () => {
          this.showDownloadersSheet = false;
          this.openServiceCrud('downloader', null);
        }
      })
      Scroll() {
        Column({ space: 10 }) {
          if (this.downloaderError.length > 0) {
            Text(this.downloaderError).fontSize(13).fontColor('#E84855')
          }
          if (this.downloadersLoadFailed) {
            Text('读取下载器失败，点击重试').fontSize(13).fontColor('#E84855').onClick(() => this.loadDownloaders());
          } else if (this.loadingSummary && this.downloaders.length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'service',
              singleColumn: true,
              count: 3,
              horizontalPadding: 0,
              bottomPadding: 8
            })
          } else if (this.downloaders.length === 0) {
            Text('暂未配置下载器，点击右上角「新增」添加').fontSize(13).fontColor(mpSecondaryText(this.isDark)).margin({ top: 24 })
          } else {
            ForEach(this.downloaders, (dl: MpServiceConfig) => {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Row({ space: 10 }) {
                  HarmonyEntityLogo({
                    kind: 'downloader',
                    value: dl.type || dl.name,
                    logoSize: 34,
                    cornerRadius: 9
                  })
                  Column({ space: 3 }) {
                    Row({ space: 6 }) {
                      Text(dl.name).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                      if (dl.isDefault) { NativeAdaptiveBadge({ text: '默认', tintHex: this.accentHex }) }
                    }
                    Text(`${dl.type} · ${dl.host || '已配置'}`).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1).wordBreak(WordBreak.BREAK_ALL).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.showDownloadersSheet = false;
                    this.openServiceCrud('downloader', dl);
                  })

                  NativeAdaptiveBadge({ text: dl.enabled ? '已启用' : '已停用', tintHex: dl.enabled ? '#34C759' : '#F29B38' })

                  Button({ type: ButtonType.Circle }) {
                    SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
                  }
                  .width(40).height(40)
                  .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                  .accessibilityText('删除下载器')
                  .onClick(() => this.confirmDeleteItem('downloader', dl.name, dl.rawJson, this.downloadersOwner))
                }.width('100%')
              }
            }, (dl: MpServiceConfig) => this.downloadersRevision + '_' + dl.name)
          }
        }
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  /** 复制草稿时把分级白名单转成可编辑文本，保留空名单与无限制的区别。 */
  private editLocal(row?: MpLocalFolder): void {
    const draft: MpLocalFolder = row ? JSON.parse(JSON.stringify(row)) as MpLocalFolder :
      { id: '', name: '', root: '', merge_group: '', users: [], allowed_ratings: {}, convert: false };
    const values: Record<string, string> = {};
    Object.keys(draft.allowed_ratings).forEach((key: string) => { values[key] = draft.allowed_ratings[key].join(', '); });
    this.localRatings = values;
    this.localDraft = draft;
    this.localError = '';
  }

  /** 只读取系统选择器授权的图片，缩放并转换为 JPEG 后随分库草稿提交。 */
  private async pickLocalCover(): Promise<void> {
    if (!this.localDraft || this.localBusy) { return; }
    const owner = this.localOwner;
    const draft = this.localDraft;
    this.localBusy = true;
    this.localError = '';
    let file: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    let pixels: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      const photos = await new photoAccessHelper.PhotoViewPicker().select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1
      });
      if (!photos.photoUris.length || owner !== this.localOwner || this.localDraft !== draft) { return; }
      file = await fileIo.open(photos.photoUris[0], fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(file.fd);
      const size = (await source.getImageInfo()).size;
      const scale = Math.max(1, Math.max(size.width, size.height) / 1600);
      pixels = await source.createPixelMap({ desiredSize: {
        width: Math.max(1, Math.round(size.width / scale)), height: Math.max(1, Math.round(size.height / scale))
      } });
      packer = image.createImagePacker();
      const jpeg = await packer.packing(pixels, { format: 'image/jpeg', quality: 90 });
      if (!jpeg.byteLength || jpeg.byteLength > 5 * 1024 * 1024) { throw new Error('封面大小无效'); }
      if (owner === this.localOwner && this.localDraft === draft) {
        this.patchLocalDraft({ cover_data: new util.Base64Helper().encodeToStringSync(new Uint8Array(jpeg)) });
      }
    } catch {
      if (owner === this.localOwner && this.localDraft === draft) { this.localError = '无法读取封面，请选择其他图片。'; }
    } finally {
      if (owner === this.localOwner) { this.localBusy = false; }
      if (packer) { await packer.release(); }
      if (pixels) { await pixels.release(); }
      if (source) { await source.release(); }
      if (file) { await fileIo.close(file); }
    }
  }

  /** 选择新图后即时预览，显式清空时不再显示已保存的封面。 */
  private localCoverPreview(): string {
    const data = this.localDraft?.cover_data;
    if (data !== undefined) { return data ? 'data:image/jpeg;base64,' + data : ''; }
    if (this.localSettings?.enabled === false) { return ''; }
    return MoviePilotRepository.shared().resolveImageUrl(this.localDraft?.cover_url ?? '');
  }

  /** 以不可变替换更新本地库草稿，确保 ArkUI @State 立即触发重绘。 */
  private patchLocalDraft(patch: Partial<MpLocalFolder>): void {
    if (!this.localDraft) { return; }
    this.localDraft = {
      id: patch.id !== undefined ? patch.id : this.localDraft.id,
      cover_url: this.localDraft.cover_url,
      cover_data: patch.cover_data !== undefined ? patch.cover_data : this.localDraft.cover_data,
      name: patch.name !== undefined ? patch.name : this.localDraft.name,
      root: patch.root !== undefined ? patch.root : this.localDraft.root,
      storage: patch.storage !== undefined ? patch.storage : this.localDraft.storage,
      merge_group: patch.merge_group !== undefined ? patch.merge_group : this.localDraft.merge_group,
      users: patch.users !== undefined ? patch.users : this.localDraft.users.slice(),
      allowed_ratings: patch.allowed_ratings !== undefined ? patch.allowed_ratings : this.localDraft.allowed_ratings,
      convert: patch.convert !== undefined ? patch.convert : this.localDraft.convert
    };
  }

  /** 以不可变替换更新单成员分级文本，确保输入框与开关同步响应。 */
  private setLocalRating(key: string, value: string | undefined): void {
    const next: Record<string, string> = {};
    Object.keys(this.localRatings).forEach((k: string) => {
      if (k !== key) { next[k] = this.localRatings[k]; }
    });
    if (value !== undefined) { next[key] = value; }
    this.localRatings = next;
  }

  /** 只按服务器返回的精确编号选库，旧配置视作本地目录。 */
  private localStorageKeys(): string[] {
    const names = this.localSettings?.storages;
    return names ? ['local'].concat(Object.keys(names)) : ['local'];
  }

  /** 选择项和分库列表共用实例名，失效账号不会回退到同类型的首个实例。 */
  private localStorageName(key: string): string {
    if (key === 'local') { return '本地'; }
    return this.localSettings?.storages?.[key] ?? '存储不可用';
  }

  /** 切换存储必须重新选择目录，原有的用户和分级设置仍然保留。 */
  private selectLocalStorage(key: string): void {
    if (!this.localBusy && key !== (this.localDraft?.storage ?? 'local')) {
      this.patchLocalDraft({ storage: key, root: '', convert: false });
    }
  }

  /** 只有宿主机文件可交给本机转码器。 */
  private localPathDraft(): boolean {
    return (this.localDraft?.storage ?? 'local') === 'local';
  }

  /** 返回按数字编号升序排列的本地成员键列表。 */
  private sortedLocalMemberKeys(): string[] {
    if (!this.localSettings) { return []; }
    return Object.keys(this.localSettings.members).sort((a: string, b: string) => Number(a) - Number(b));
  }

  /** 只为当前勾选的成员提交分级限制，不原地修改草稿；过期回执不会覆盖其他实例。 */
  private async requestLocal(action: string = '', preserveDraft: boolean = false, enabled?: boolean): Promise<void> {
    if (this.localBusy) { return; }
    const owner = this.localOwner;
    let command: MpLocalFolder | undefined = undefined;
    if (action && this.localSettings) {
      const source: MpLocalFolder = this.localDraft ?? { id: '', name: '', root: '', merge_group: '', users: [], allowed_ratings: {}, convert: false };
      const users = source.users.filter((id: number) => this.localSettings?.members[String(id)] !== undefined);
      const values: Record<string, string[]> = {};
      users.forEach((id: number) => {
        const text = this.localRatings[String(id)];
        if (text !== undefined) {
          values[String(id)] = text.replace(/，/g, ',').split(',').map((s: string) => s.trim()).filter((s: string) => !!s);
        }
      });
      command = {
        id: source.id,
        name: source.name.trim(),
        root: source.root.trim(),
        storage: source.storage,
        merge_group: source.merge_group.trim(),
        cover_data: action === 'save' ? source.cover_data : undefined,
        users: users,
        allowed_ratings: values,
        convert: source.convert,
        enabled: action === 'set_enabled' ? enabled : undefined,
        action: action,
        revision: this.localSettings.revision
      };
    }
    this.localError = '';
    this.localBusy = true;
    try {
      const data = await MoviePilotRepository.shared().localLibraries(owner, command);
      if (owner === this.localOwner) {
        this.localSettings = data;
        if (!preserveDraft) { this.localDraft = undefined; }
        if (action === 'refresh' || action === 'save' || action === 'remove') {
          const msg = action === 'refresh' ? '已提交索引刷新请求' : (action === 'remove' ? '已移除媒体库配置' : '媒体库配置已保存');
          try { this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1800 }); } catch { /* ignore */ }
        }
      }
    } catch (err) {
      this.localError = (err as Error).message;
    } finally { this.localBusy = false; }
  }

  /** 用系统确认框移除索引配置，保留磁盘文件。 */
  private confirmRemoveLocal(): void {
    this.getUIContext().showAlertDialog({
      title: '移除媒体库', message: '只移除配置，保留视频和观看记录。', autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '移除', fontColor: '#E84855', action: () => { this.requestLocal('remove'); } }
    });
  }

  /** 目录授权与可选的分级限制分开选择，避免用空文本表示无限制。 */
  @Builder
  localMember(key: string) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Checkbox().select(this.localDraft?.users.includes(Number(key)) === true).onChange((active: boolean) => {
          if (this.localDraft) {
            const uid = Number(key);
            const nextUsers = active
              ? (this.localDraft.users.includes(uid) ? this.localDraft.users.slice() : this.localDraft.users.concat([uid]))
              : this.localDraft.users.filter((id: number) => id !== uid);
            this.patchLocalDraft({ users: nextUsers });
          }
        })
        Text(this.localSettings?.members[key] ?? key)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(mpPrimaryText(this.isDark))
          .layoutWeight(1)
        if (this.localDraft?.users.includes(Number(key))) {
          Text('限制分级')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
          Toggle({ type: ToggleType.Switch, isOn: this.localRatings[key] !== undefined })
            .onChange((active: boolean) => {
              this.setLocalRating(key, active ? (this.localRatings[key] ?? '') : undefined);
            })
        }
      }.width('100%')
      if (this.localDraft?.users.includes(Number(key)) && this.localRatings[key] !== undefined) {
        TextInput({ text: this.localRatings[key], placeholder: '允许的分级，例如 G, PG（留空隐藏全部）' })
          .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
          .fontColor(mpPrimaryText(this.isDark))
          .placeholderColor(mpSecondaryText(this.isDark))
          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
          .borderRadius(10)
          .padding({ left: 12, right: 12 })
          .onChange((value: string) => { this.setLocalRating(key, value); })
      }
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
  }

  /** 复用服务管理的原生半屏弹窗与当前实例的管理员身份。 */
  @Builder
  localSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.localDraft ? (this.localDraft.id ? '编辑媒体库' : '添加媒体库') : '本地媒体库',
        cancelText: this.localDraft ? '取消' : '关闭',
        actionText: this.localDraft ? '保存' : '新增',
        actionEnabled: !this.localBusy && !!this.localSettings &&
          (!this.localDraft || (this.localDraft.name.trim().length > 0 && this.localDraft.root.trim().length > 0 &&
            this.localStorageKeys().includes(this.localDraft.storage ?? 'local'))),
        onCancel: () => {
          if (this.localDraft) { this.localDraft = undefined; this.localError = ''; } else { this.showLocalSheet = false; }
        },
        onAction: () => { if (this.localDraft) { this.requestLocal('save'); } else { this.editLocal(); } }
      })
      Scroll() {
        Column({ space: 12 }) {
          if (this.localBusy) {
            Row({ space: 8 }) {
              LoadingProgress().width(22).height(22)
              Text('正在同步配置…').fontSize(13).fontColor(mpSecondaryText(this.isDark))
            }.width('100%')
          }
          if (this.localError) {
            CinematicPanel({ panelPadding: 12, cornerRadius: 14 }) {
              Row({ space: 8 }) {
                Text(this.localError)
                  .fontSize(13)
                  .fontColor('#E84855')
                  .layoutWeight(1)
                Text('重新读取')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.accentHex)
                  .onClick(() => { this.requestLocal('', this.localDraft !== undefined); })
              }.width('100%')
            }
          }
          if (this.localDraft) {
            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Column({ space: 10 }) {
                Text('基本信息').fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
                TextInput({ text: this.localDraft.name, placeholder: '库名称' })
                  .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
                  .fontColor(mpPrimaryText(this.isDark))
                  .placeholderColor(mpSecondaryText(this.isDark))
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .borderRadius(12)
                  .onChange((s: string) => { this.patchLocalDraft({ name: s }); })
                Row({ space: 8 }) {
                  if (this.localCoverPreview()) {
                    MpRemoteImage({ src: this.localCoverPreview(), imgWidth: 84, imgHeight: 56, imgRadius: 8 })
                  }
                  if (this.localDraft.cover_data ?? this.localDraft.cover_url) {
                    Button('更换封面').fontSize(14).onClick(() => { this.pickLocalCover(); })
                    Button('移除封面').fontSize(14).fontColor('#E84855').backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                      .onClick(() => { this.patchLocalDraft({ cover_data: '' }); })
                  } else {
                    Button('上传封面').fontSize(14).onClick(() => { this.pickLocalCover(); })
                  }
                }.width('100%')
                if (this.localStorageKeys().length > 1 || !this.localPathDraft()) {
                  Text('媒体库存储').fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                    ForEach(this.localStorageKeys(), (key: string) => {
                      HarmonyEntityLogoPill({
                        kind: 'storage', value: this.localSettings?.storage_types?.[key] ?? key,
                        title: this.localStorageName(key), selected: key === (this.localDraft?.storage ?? 'local'),
                        onTap: () => { this.selectLocalStorage(key); }
                      })
                    }, (key: string) => 'local_storage_' + key)
                  }.width('100%')
                }
                TextInput({ text: this.localDraft.root,
                  placeholder: this.localPathDraft() ? '服务器绝对路径（如 /media/movies）' : '存储目录（如 /Movies）' })
                  .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
                  .fontColor(mpPrimaryText(this.isDark))
                  .placeholderColor(mpSecondaryText(this.isDark))
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .borderRadius(12)
                  .onChange((s: string) => { this.patchLocalDraft({ root: s }); })
                Text(this.localPathDraft() ? '填写服务器可读的绝对路径，建议只读挂载。' :
                  (this.localStorageKeys().includes(this.localDraft.storage ?? 'local') ?
                    '填写存储内的子目录，播放时通过 MP 读取原文件。' : '存储不可用，请重新选择。'))
                  .fontSize(11)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width('100%')
              }.width('100%')
            }

            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Column({ space: 10 }) {
                Text(this.localPathDraft() ? '版本合并与转码' : '版本合并').fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
                TextInput({ text: this.localDraft.merge_group, placeholder: '合并组（可选）' })
                  .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
                  .fontColor(mpPrimaryText(this.isDark))
                  .placeholderColor(mpSecondaryText(this.isDark))
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .borderRadius(12)
                  .onChange((s: string) => { this.patchLocalDraft({ merge_group: s }); })
                if (this.localPathDraft()) {
                  Row({ space: 8 }) {
                    Column({ space: 2 }) {
                      Text('允许按需转码').fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                      Text('不支持原画格式时提供兼容流').fontSize(11).fontColor(mpSecondaryText(this.isDark))
                    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.localDraft.convert })
                      .onChange((v: boolean) => { this.patchLocalDraft({ convert: v }); })
                  }.width('100%')
                }
              }.width('100%')
            }

            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Column({ space: 10 }) {
                Text('授权成员 · 默认仅管理员可见')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width('100%')
                if (this.sortedLocalMemberKeys().length === 0) {
                  Text('当前暂无其他本地成员，此库仅管理员可见。')
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .width('100%')
                } else {
                  ForEach(this.sortedLocalMemberKeys(), (key: string) => {
                    this.localMember(key)
                  }, (key: string) => `local_member_${key}`)
                }
              }.width('100%')
            }

            if (this.localDraft.id) {
              Button('移除媒体库')
                .type(ButtonType.Capsule)
                .fontColor('#FFFFFF')
                .backgroundColor('#E84855')
                .width('100%')
                .height(44)
                .onClick(() => { this.confirmRemoveLocal(); })
            }
          } else if (this.localSettings) {
            if (this.localSettings.enabled !== undefined) {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Row({ space: 12 }) {
                  Column({ space: 4 }) {
                    Text('启用本地媒体库').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                    Text('开启并添加目录后，授权成员可见媒体库菜单。关闭后保留目录和观看记录。')
                      .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.localSettings.enabled === true })
                    .selectedColor(this.accentHex)
                    .onChange((value: boolean) => { this.requestLocal('set_enabled', false, value); })
                }.width('100%')
              }
            }
            if (this.localSettings.folders.length === 0) {
              CinematicPanel({ panelPadding: 18, cornerRadius: 16 }) {
                Column({ space: 6 }) {
                  Text('尚未配置本地媒体库')
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(mpPrimaryText(this.isDark))
                  Text('添加本机或已接入存储中的影视目录。')
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).width('100%')
              }
            } else {
              ForEach(this.localSettings.folders, (row: MpLocalFolder) => {
                Column() {
                  CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                    Row({ space: 12 }) {
                      HarmonyEntityLogo({ kind: 'mediaserver', value: 'local', logoSize: 36, cornerRadius: 10 })
                      Column({ space: 3 }) {
                        Text(row.name)
                          .fontSize(15)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(mpPrimaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(row.storage && row.storage !== 'local' ? this.localStorageName(row.storage) + ' · ' + row.root : row.root)
                          .fontSize(12)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(`${row.users.length === 0 ? '仅管理员' : `${row.users.length} 位成员`}${row.convert ? ' · 允许转码' : ''}${row.merge_group ? ' · 组 ' + row.merge_group : ''}`)
                          .fontSize(11)
                          .fontColor(mpSecondaryText(this.isDark))
                      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                      SymbolGlyph($r('sys.symbol.chevron_forward'))
                        .fontSize(14)
                        .fontColor([mpSecondaryText(this.isDark)])
                    }.width('100%')
                  }
                }
                .width('100%')
                .onClick(() => { if (!this.localBusy) { this.editLocal(row); } })
              }, (row: MpLocalFolder) => `local_folder_${row.id}`)

              if (this.localSettings.enabled !== false) {
                Button('刷新索引')
                  .type(ButtonType.Capsule)
                  .fontColor(mpPrimaryText(this.isDark))
                  .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                  .width('100%')
                  .height(42)
                  .onClick(() => { this.requestLocal('refresh'); })
              }
            }
          }
        }.enabled(!this.localBusy).width('100%')
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  @Builder
  mediaServersSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: (this.loadingSummary && this.visibleServers().length === 0)
          ? '媒体服务器'
          : `媒体服务器 (${this.visibleServers().length})`,
        cancelText: '关闭',
        actionText: this.mediaFailed ? '重试' : '新增',
        actionEnabled: !this.crudSaving && (this.mediaFailed || this.mediaOwner >= 0),
        onCancel: () => { this.showMediaServersSheet = false; },
        onAction: () => {
          if (this.mediaFailed) { this.loadMediaServers(); return; }
          this.showMediaServersSheet = false;
          this.openServiceCrud('mediaserver', null);
        }
      })
      Scroll() {
        Column({ space: 10 }) {
          Column() {
            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Row({ space: 12 }) {
                HarmonyEntityLogo({ kind: 'mediaserver', value: 'local', logoSize: 36, cornerRadius: 10 })
                Column({ space: 3 }) {
                  Text('本地媒体库')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpPrimaryText(this.isDark))
                  Text('直接浏览和播放已授权的服务器影视目录')
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(14)
                  .fontColor([mpSecondaryText(this.isDark)])
              }.width('100%')
            }
          }
          .width('100%')
          .onClick(() => {
            this.showMediaServersSheet = false;
            this.localOwner = MoviePilotRepository.shared().settingsSessionGeneration();
            this.localSettings = undefined;
            this.localDraft = undefined;
            this.showLocalSheet = true;
            this.requestLocal();
          })
          if (this.loadingSummary && this.visibleServers().length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'service',
              singleColumn: true,
              count: 3,
              horizontalPadding: 0,
              bottomPadding: 8
            })
          } else if (this.mediaFailed) {
            Text('读取媒体服务器失败，请重试').fontColor('#E84855')
          } else if (this.visibleServers().length === 0) {
            Text('暂未配置媒体服务器，点击右上角「新增」添加').fontSize(13).fontColor(mpSecondaryText(this.isDark)).margin({ top: 24 })
          } else {
            ForEach(this.visibleServers(), (ms: MpServiceConfig) => {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                Row({ space: 10 }) {
                  HarmonyEntityLogo({
                    kind: 'mediaserver',
                    value: ms.type || ms.name,
                    logoSize: 34,
                    cornerRadius: 9
                  })
                  Column({ space: 3 }) {
                    Text(ms.name).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                    Text(`${ms.type} · ${ms.host || '已配置'}`).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                      .maxLines(1).wordBreak(WordBreak.BREAK_ALL).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.showMediaServersSheet = false;
                    this.openServiceCrud('mediaserver', ms);
                  })

                  NativeAdaptiveBadge({ text: ms.enabled ? '已启用' : '已停用', tintHex: ms.enabled ? '#34C759' : '#F29B38' })

                  Button({ type: ButtonType.Circle }) {
                    SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
                  }
                  .width(40).height(40)
                  .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                  .accessibilityText('删除媒体服务器')
                  .onClick(() => this.confirmDeleteItem('mediaserver', ms.name, ms.rawJson, this.mediaOwner))
                }.width('100%')
              }
            }, (ms: MpServiceConfig) => String(this.mediaSequence) + `${ms.name}_${ms.host}_${ms.enabled}`)
          }
        }
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  /** 用原生半模态和统一设置选项块编辑策略，保存操作固定在标题栏。 */
  @Builder
  scrapingSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '刮削策略', cancelText: '关闭', actionText: this.scrapingSaving ? '保存中' : '保存',
        actionEnabled: !this.scrapingSaving && this.scrapingChanged(),
        onCancel: () => { this.closeScrapingSheet(); },
        onAction: () => { this.saveScrapingSettings(); }
      })
      if (this.scrapingNotice.length > 0) {
        Text(this.scrapingNotice).fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
      }
      if (this.scrapingLoading) {
        LoadingProgress().width(24).height(24).color(this.accentHex)
      } else if (!this.scrapingPolicy) {
        NativeAdaptivePill({ title: '重新加载', onTap: () => { this.loadScrapingSettings(); } })
      } else {
        Scroll() {
          Column({ space: 14 }) {
            ForEach(this.scrapingGroups(), (group: string) => {
              HarmonyFormSectionHeader({ title: group })
              CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                Column() {
                  ForEach(this.scrapingRows(group), (row: ScrapingField, index: number) => {
                    if (index > 0) { HarmonyFormDivider() }
                    Column({ space: 8 }) {
                      Text(row.title).width('100%').fontSize(16).fontColor(mpPrimaryText(this.isDark))
                      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                        ForEach(row.options, (option: string, i: number) => {
                          NativeAdaptivePill({ title: row.labels[i], selected: this.scrapingDraft[row.key] === option,
                            onTap: () => { this.setScrapingValue(row, option); } })
                        }, (option: string) => option)
                      }.width('100%')
                    }.width('100%').padding(14)
                  }, (row: ScrapingField) => row.key)
                }.width('100%').enabled(!this.scrapingSaving)
              }
            }, (group: string) => group)
          }.width('100%').padding({ bottom: 24 })
        }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      }
    }.padding(20).width('100%').height('100%')
  }

  /** 整理目录、刮削和存储实例的统一入口。 */
  @Builder
  directoriesSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: (this.loadingSummary && this.directories.length === 0)
          ? '整理与目录'
          : `整理与目录 (${this.directories.length})`,
        cancelText: '关闭',
        actionText: '新增',
        actionEnabled: !this.directoryReadFailed && this.directoryOwner >= 0 && this.storages.length > 0,
        onCancel: () => { this.showDirectoriesSheet = false; },
        onAction: () => {
          this.showDirectoriesSheet = false;
          this.openDirectoryCrud(null);
        }
      })
      Scroll() {
        Column({ space: 12 }) {
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            HarmonyFormValueRow({ label: '刮削策略', value: this.musicEnabled ? '元数据、图片和歌词' : '元数据与图片',
              onTap: () => { this.loadScrapingSettings(); } })
          }
          Text(this.resourceSearchEnable ? '下载与媒体库整理目录' : '媒体库整理目录').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          if (this.directoryReadFailed) {
            NativeAdaptivePill({ title: '目录读取失败，重试', onTap: () => { this.loadSettingsSummary(); } })
          } else if (this.loadingSummary && this.directories.length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'service',
              singleColumn: true,
              count: 3,
              horizontalPadding: 0,
              bottomPadding: 8
            })
          }
          ForEach(this.directories.filter((item: MpDirectoryConfig) => this.musicEnabled || MoviePilotRepository.allowsDirectory(item)), (d: MpDirectoryConfig) => {
            CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
              Column({ space: 6 }) {
                Row({ space: 8 }) {
                  HarmonyEntityLogo({
                    kind: 'storage',
                    value: this.storageProvider(d.libraryStorage || d.storage || 'local'),
                    logoSize: 22,
                    cornerRadius: 6
                  })
                  NativeAdaptiveBadge({ text: `#${d.priority}`, tintHex: this.accentHex })
                  Text(d.name).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                    .layoutWeight(1)
                    .onClick(() => {
                      this.showDirectoriesSheet = false;
                      this.openDirectoryCrud(d);
                    })
                  NativeAdaptiveBadge({ text: d.transferType, tintHex: '#34C759' })
                  Button({ type: ButtonType.Circle }) {
                    SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
                  }
                  .width(40).height(40)
                  .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                  .accessibilityText('删除目录')
                  .onClick(() => this.confirmDeleteItem('directory', d.name, d.rawJson, d.owner ?? -1))
                }.width('100%')

                Column({ space: 4 }) {
                  if (d.downloadPath.length > 0) {
                    Row({ space: 5 }) {
                      HarmonyEntityLogo({ kind: 'storage', value: this.storageProvider(d.storage), logoSize: 14, cornerRadius: 3 })
                      Text(`源 (${this.storageTitle(d.storage)})：${d.downloadPath}`).fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(1).layoutWeight(1)
                    }.width('100%')
                  }
                  if (d.libraryPath.length > 0) {
                    Row({ space: 5 }) {
                      HarmonyEntityLogo({ kind: 'storage', value: this.storageProvider(d.libraryStorage), logoSize: 14, cornerRadius: 3 })
                      Text(`库 (${this.storageTitle(d.libraryStorage)})：${d.libraryPath}`).fontSize(12).fontColor(this.accentHex).maxLines(1).layoutWeight(1)
                    }.width('100%')
                  }
                  Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                    if (d.mediaType && d.mediaType.length > 0) {
                      NativeAdaptiveBadge({ text: d.mediaType, tintHex: this.accentHex })
                    }
                    if (d.mediaCategory) { NativeAdaptiveBadge({ text: d.mediaCategory, tintHex: this.accentHex }) }
                    if (d.monitorType.length > 0 && (this.resourceSearchEnable || d.monitorType !== 'downloader')) {
                      NativeAdaptiveBadge({
                        text: d.monitorType === 'downloader' ? '下载器监控' : (d.monitorType === 'monitor' ? '目录监控' : d.monitorType),
                        tintHex: '#5AC8FA'
                      })
                    }
                    if (d.renaming) { NativeAdaptiveBadge({ text: '重命名', tintHex: '#34C759' }) }
                    if (d.scraping) { NativeAdaptiveBadge({ text: '刮削', tintHex: '#F29B38' }) }
                    if (d.notify) { NativeAdaptiveBadge({ text: '通知', tintHex: '#AF52DE' }) }
                  }.width('100%').margin({ top: 2 })
                }
                .width('100%')
                .onClick(() => {
                  this.showDirectoriesSheet = false;
                  this.openDirectoryCrud(d);
                })
              }
            }
          }, (d: MpDirectoryConfig) => `${d.name}_${d.priority}`)

          Row({ space: 8 }) {
            HarmonyFormSectionHeader({ title: `存储管理 (${this.adminStorages.length})` })
            Blank()
            Button('+ 新增存储')
              .height(30).padding({ left: 12, right: 12 }).borderRadius(15)
              .fontSize(12).fontWeight(FontWeight.Medium)
              .backgroundColor(this.accentHex).fontColor(Color.White)
              .onClick(() => { this.openStorageEditor('add', null); })
          }.width('100%').margin({ top: 4 })

          if (this.storageNotice.length > 0) {
            Text(this.storageNotice).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
          }

          if (this.loadingAdminStorages && this.adminStorages.length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'service',
              singleColumn: true,
              count: 2,
              horizontalPadding: 0,
              bottomPadding: 4
            })
          } else if (this.adminStorages.length === 0) {
            CinematicPanel({ panelPadding: 16, cornerRadius: 16 }) {
              Text('暂无已配置存储，点击右上角「+ 新增存储」添加本地或网盘存储')
                .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%').textAlign(TextAlign.Center)
            }
          } else {
            Column({ space: 10 }) {
              ForEach(this.adminStorages, (st: MpAdminStorageConfig, stIdx: number) => {
                CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
                  Column({ space: 8 }) {
                    Row({ space: 10 }) {
                      HarmonyEntityLogo({ kind: 'storage', value: st.type, logoSize: 28, cornerRadius: 7 })
                      Column({ space: 2 }) {
                        Row({ space: 6 }) {
                          Text(st.name).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).maxLines(1)
                          NativeAdaptiveBadge({
                            text: st.type === 'local' ? '本地' : (isStorageConfigured(st) ? '已配置' : '未配置'),
                            tintHex: st.type === 'local' ? '#5AC8FA' : (isStorageConfigured(st) ? '#34C759' : '#F29B38')
                          })
                        }
                        Text(storageTypeDisplayName(st.type, this.storageCatalog))
                          .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                      .onClick(() => { this.openStorageEditor('config', st); })

                      SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(14).fontColor([mpSecondaryText(this.isDark)])
                        .onClick(() => { this.openStorageEditor('config', st); })
                    }.width('100%')

                    if (this.storageUsages[adminStorageReference(st)] !== undefined) {
                      Column({ space: 4 }) {
                        Row() {
                          Text(this.storageUsageText(this.storageUsages[adminStorageReference(st)]))
                            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                          Text(`${this.storageUsagePercent(this.storageUsages[adminStorageReference(st)])}%`)
                            .fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
                        }.width('100%')
                        Progress({
                          value: this.storageUsagePercent(this.storageUsages[adminStorageReference(st)]),
                          total: 100,
                          type: ProgressType.Linear
                        })
                          .width('100%')
                          .height(5)
                          .color(this.storageUsagePercent(this.storageUsages[adminStorageReference(st)]) > 90
                            ? '#E84855'
                            : (this.storageUsagePercent(this.storageUsages[adminStorageReference(st)]) > 70 ? '#F29B38' : '#34C759'))
                          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                      }.width('100%')
                    }

                    Row({ space: 6 }) {
                      Button('配置')
                        .height(28).padding({ left: 10, right: 10 }).borderRadius(14).fontSize(12)
                        .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '18'))
                        .fontColor(this.accentHex)
                        .onClick(() => { this.openStorageEditor('config', st); })
                      Button('重命名')
                        .height(28).padding({ left: 10, right: 10 }).borderRadius(14).fontSize(12)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).fontColor(mpPrimaryText(this.isDark))
                        .onClick(() => { this.openStorageEditor('rename', st); })
                      if (st.type !== 'local' && isStorageConfigured(st)) {
                        Button('重置')
                          .height(28).padding({ left: 10, right: 10 }).borderRadius(14).fontSize(12)
                          .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).fontColor('#F29B38')
                          .onClick(() => { this.confirmResetAdminStorage(st); })
                      }
                      Blank()
                      if (stIdx > 0) {
                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.chevron_up')).fontSize(13).fontColor([mpPrimaryText(this.isDark)])
                        }
                        .width(40).height(40).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                        .accessibilityText('上移存储')
                        .onClick(() => { this.moveAdminStorage(stIdx, -1); })
                      }
                      if (stIdx < this.adminStorages.length - 1) {
                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(13).fontColor([mpPrimaryText(this.isDark)])
                        }
                        .width(40).height(40).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                        .accessibilityText('下移存储')
                        .onClick(() => { this.moveAdminStorage(stIdx, 1); })
                      }
                      Button({ type: ButtonType.Circle }) {
                        SymbolGlyph($r('sys.symbol.trash')).fontSize(13).fontColor(['#E84855'])
                      }
                      .width(40).height(40).backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                      .accessibilityText('删除存储')
                      .onClick(() => { this.confirmDeleteAdminStorage(st); })
                    }.width('100%')
                  }.width('100%')
                }
              }, (st: MpAdminStorageConfig, stIdx: number) => `adm_st_${stIdx}_${adminStorageReference(st)}_${st.name}_${st.rawConfigJson.length}`)
            }.width('100%')
          }
        }.padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  /** 展示存储实例身份及两侧绝对路径，切换实例只替换旧前缀。 */
  @Builder
  private downloaderMappingBuilder(mapping: MpDownloaderMapping, index: number): void {
    CinematicPanel({ panelPadding: 10, cornerRadius: 14 }) {
      Column({ space: 8 }) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
          ForEach(this.mappingChoices(mapping), (st: MpStorageConfig) => {
            HarmonyEntityLogoPill({
              kind: 'storage', value: st.type, title: st.name || st.type,
              selected: this.mappingReference(mapping) === storageReference(st),
              onTap: () => {
                mapping.prefix = storageReference(st) === 'local' ? '' : storageReference(st) + ':';
                this.updateMapping(index, mapping);
              }
            })
          }, (st: MpStorageConfig) => storageReference(st) + '_' + st.name)
        }.width('100%')
        HarmonyFormInputRow({ label: '存储路径', value: mapping.path, placeholder: '绝对路径',
          onChange: (v: string) => { mapping.path = v; this.updateMapping(index, mapping); } })
        HarmonyFormInputRow({ label: '下载器路径', value: mapping.destination, placeholder: '绝对路径',
          onChange: (v: string) => { mapping.destination = v; this.updateMapping(index, mapping); },
          errorText: validDownloaderMapping(mapping) ? '' : '请填写两侧绝对路径' })
        Button('移除映射').fontColor('#E84855').onClick(() => this.removeMapping(index))
      }.width('100%')
    }
  }

  /** 服务与目录共用原生设置半屏表单，保存期间锁定操作。 */
  @Builder
  crudEditorSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: `${this.crudCreate ? '新增' : '编辑'}${this.crudKind === 'downloader' ? '下载器' : (this.crudKind === 'mediaserver' ? '媒体服务器' : '整理目录')}`,
        cancelText: '取消',
        actionText: this.crudSaving ? '保存中' : '保存',
        actionEnabled: !this.crudSaving && this.crudName.trim().length > 0 &&
          (this.crudKind !== 'downloader' || this.validDownloaderDraft()) &&
          (this.crudKind !== 'mediaserver' || this.validServerDraft()) &&
          (this.crudKind !== 'directory' || this.validDirectoryDraft()),
        onCancel: () => { if (!this.crudSaving) { this.showCrudEditor = false; } },
        onAction: () => { this.saveCrud(); }
      })

      Scroll() {
        Column({ space: 14 }) {
          if (this.crudKind === 'downloader') {
            if (this.downloaderError.length > 0) {
              Text(this.downloaderError).fontSize(13).fontColor('#E84855')
            }
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
              ForEach(DOWNLOADER_TYPES, (opt: string[]) => {
                HarmonyEntityLogoPill({
                  kind: 'downloader',
                  value: opt[0],
                  title: opt[1],
                  selected: this.crudType === opt[0],
                  onTap: () => { this.crudType = opt[0]; }
                })
              }, (opt: string[]) => `dl_ty_${opt[0]}`)
            }.width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormInputRow({ label: '名称', value: this.crudName, placeholder: '例如：qBittorrent', errorText: this.duplicateDownloader() ? '名称已存在' : '', onChange: (v: string) => { this.crudName = v; } })
                HarmonyFormDivider()
                HarmonyFormInputRow({ label: '服务地址', value: this.crudHost, placeholder: 'http://127.0.0.1:8080', onChange: (v: string) => { this.crudHost = v; } })
                HarmonyFormDivider()
                if (this.crudType === 'qbittorrent') {
                  HarmonyFormInputRow({ label: 'API Key', value: this.crudApiKey, placeholder: '可选', isPassword: true, onChange: (v: string) => { this.crudApiKey = v; } })
                  HarmonyFormDivider()
                }
                HarmonyFormInputRow({ label: '用户名', value: this.crudUser, placeholder: '输入用户名', enabledInput: !(this.crudType === 'qbittorrent' && this.crudApiKey.trim().length > 0), onChange: (v: string) => { this.crudUser = v; } })
                HarmonyFormDivider()
                HarmonyFormInputRow({ label: '密码', value: this.crudPass, placeholder: '输入密码', isPassword: true, enabledInput: !(this.crudType === 'qbittorrent' && this.crudApiKey.trim().length > 0), onChange: (v: string) => { this.crudPass = v; } })
              }.width('100%')
            }
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormToggleRow({ label: '启用此下载器', checked: this.crudEnabled, onChange: (v: boolean) => { this.crudEnabled = v; if (!v) { this.crudDefault = false; } } })
                HarmonyFormDivider()
                HarmonyFormToggleRow({ label: '设为默认下载器', checked: this.crudDefault, enabledToggle: this.crudEnabled,
                  onChange: (v: boolean) => { this.crudDefault = v; } })
              }.width('100%')
            }
            if (this.crudType === 'qbittorrent' || this.crudType === 'transmission') {
              HarmonyFormSectionHeader({ title: '下载选项' })
              CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                Column() {
                  if (this.crudType === 'qbittorrent') {
                    HarmonyFormToggleRow({ label: '自动分类管理', checked: this.downloaderOptions.category, onChange: (v: boolean) => { this.downloaderOptions.category = v; } })
                    HarmonyFormDivider()
                    HarmonyFormToggleRow({ label: '顺序下载', checked: this.downloaderOptions.sequentail, onChange: (v: boolean) => { this.downloaderOptions.sequentail = v; } })
                    HarmonyFormDivider()
                    HarmonyFormToggleRow({ label: '强制启动', checked: this.downloaderOptions.forceResume, onChange: (v: boolean) => { this.downloaderOptions.forceResume = v; } })
                    HarmonyFormDivider()
                    HarmonyFormToggleRow({ label: '优先首尾分块', checked: this.downloaderOptions.firstLastPiece, onChange: (v: boolean) => { this.downloaderOptions.firstLastPiece = v; } })
                    HarmonyFormDivider()
                    HarmonyFormToggleRow({ label: '未完成文件添加 .!qB', checked: this.downloaderOptions.incompleteFilesExt, subtitle: '同步到下载器全局设置', onChange: (v: boolean) => { this.downloaderOptions.incompleteFilesExt = v; } })
                  } else {
                    HarmonyFormToggleRow({ label: '未完成文件添加 .part', checked: this.downloaderOptions.renamePartialFiles, subtitle: '同步到下载器全局设置', onChange: (v: boolean) => { this.downloaderOptions.renamePartialFiles = v; } })
                  }
                }.width('100%')
              }
            }
            HarmonyFormSectionHeader({ title: '路径映射' })
            ForEach(this.downloaderOptions.mappings, (mapping: MpDownloaderMapping, index: number) => {
              this.downloaderMappingBuilder(mapping, index)
            }, (mapping: MpDownloaderMapping, index: number) => 'dl_path_' + this.mappingRevision + '_' + index + '_' + mapping.prefix)
            Button('添加路径映射').onClick(() => {
              this.downloaderOptions.mappings = [...this.downloaderOptions.mappings, { prefix: '', path: '', destination: '' }];
            }).enabled(!this.crudSaving)
          } else if (this.crudKind === 'mediaserver') {
            if (this.mediaError) { Text(this.mediaError).fontSize(13).fontColor('#E84855') }
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
              ForEach(MEDIASERVER_TYPES.filter((opt: string[]) => this.musicEnabled || opt[0] !== 'navidrome'), (opt: string[]) => {
                HarmonyEntityLogoPill({ kind: 'mediaserver', value: opt[0], title: opt[1], selected: this.crudType === opt[0],
                  onTap: () => { this.changeServerType(opt[0]); } })
              }, (opt: string[]) => 'ms_ty_' + opt[0])
            }.width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormInputRow({ label: '名称', value: this.crudName, placeholder: '例如：Emby', onChange: (v: string) => { this.crudName = v; } })
                HarmonyFormDivider()
                HarmonyFormInputRow({ label: '服务器地址', value: this.crudHost, placeholder: 'http://127.0.0.1:8096', onChange: (v: string) => { this.crudHost = v; } })
                HarmonyFormDivider()
                HarmonyFormInputRow({ label: '外网播放地址', value: this.crudPlayHost, placeholder: '可选', onChange: (v: string) => { this.crudPlayHost = v; } })
                if (this.crudType === 'emby' || USERPASS_MEDIASERVERS.includes(this.crudType)) {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({ label: '用户名', value: this.crudUser, placeholder: '登录账号', onChange: (v: string) => { this.crudUser = v; } })
                }
                if (USERPASS_MEDIASERVERS.includes(this.crudType)) {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({ label: '密码', value: this.crudPass, placeholder: '登录密码', isPassword: true, onChange: (v: string) => { this.crudPass = v; } })
                } else {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({ label: this.crudType === 'plex' ? 'Token' : 'API Key', value: this.crudApiKey, placeholder: '输入访问令牌',
                    isPassword: true, onChange: (v: string) => { this.crudApiKey = v; } })
                }
                if (this.crudType === 'trimemedia') {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({ label: '访问码', value: this.mediaOptions.accessCode, placeholder: '可选', isPassword: true,
                    onChange: (v: string) => { this.mediaOptions.accessCode = v; } })
                }
                if (this.crudType === 'plex') {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({ label: '超时（秒）', value: this.mediaOptions.timeout, placeholder: '正整数',
                    onChange: (v: string) => { this.mediaOptions.timeout = v; } })
                }
                HarmonyFormDivider()
                HarmonyFormToggleRow({ label: '启用此服务器', checked: this.crudEnabled, onChange: (v: boolean) => { this.crudEnabled = v; } })
              }.width('100%')
            }
            if (this.crudType === 'ugreen') {
              Text('连接方式').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
              Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
                ForEach(SERVER_MODES, (opt: string[]) => {
                  NativeAdaptivePill({ title: opt[1], selected: this.mediaOptions.mode === opt[0], onTap: () => { this.mediaOptions.mode = opt[0]; } })
                }, (opt: string[]) => opt[0])
              }.width('100%')
              if (this.mediaOptions.mode !== 'media_service') {
                Text('扫描模式').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
                Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
                  ForEach(SERVER_SCANS, (opt: string[]) => {
                    NativeAdaptivePill({ title: opt[1], selected: this.mediaOptions.scan === opt[0], onTap: () => { this.mediaOptions.scan = opt[0]; } })
                  }, (opt: string[]) => opt[0])
                }.width('100%')
              }
              CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                HarmonyFormToggleRow({ label: '验证 SSL 证书', checked: this.mediaOptions.verifySSL, onChange: (v: boolean) => { this.mediaOptions.verifySSL = v; } })
              }
            }
            Text('媒体库同步').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormInputRow({ label: '间隔（小时）', value: this.mediaOptions.interval, placeholder: '留空继承，0 关闭',
                  onChange: (v: string) => { this.mediaOptions.interval = v; } })
                ForEach(this.serverLibraryIDs(), (id: string) => {
                  HarmonyFormDivider()
                  HarmonyFormToggleRow({ label: id === 'all' ? '全部媒体库' : this.libraryOptions.get(id) ?? id,
                    checked: this.mediaOptions.libraries.includes(id), onChange: (_checked: boolean) => { this.toggleServerLibrary(id); } })
                }, (id: string) => 'lib_' + id + '_' + this.mediaOptions.libraries.includes(id) + '_' + this.libraryOptions.get(id))
              }.width('100%')
            }
            if (this.libraryNotice.length > 0) { Text(this.libraryNotice).fontSize(13).fontColor(mpSecondaryText(this.isDark)) }
          } else {
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormInputRow({ label: '目录名称', value: this.crudName, placeholder: '例如：电影目录', onChange: (v: string) => { this.crudName = v; } })
                HarmonyFormDivider()
                HarmonyFormInputRow({ label: '优先级', value: this.dirPriority, placeholder: '1', inputType: InputType.Number, onChange: (v: string) => { this.dirPriority = v; } })
              }.width('100%')
            }

            HarmonyFormSectionHeader({ title: '媒体类型' })
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              ForEach([['', '全部'], ['电影', '电影'], ['电视剧', '电视剧'], ['音乐', '音乐']].filter((m: string[]) => this.musicEnabled || m[0] !== '音乐'), (m: string[]) => {
                NativeAdaptivePill({ title: m[1], selected: this.dirMediaType === m[0], onTap: () => { this.chooseDirectoryType(m[0]); } })
              }, (m: string[]) => `dm_ty_${m[0]}`)
            }.width('100%')

            if (this.directoryError) { Text(this.directoryError).fontSize(13).fontColor('#E84855') }
            if (this.dirMediaType || this.dirCategoryId || this.dirCategoryPath) {
              HarmonyFormSectionHeader({ title: '媒体分类' })
              if (this.dirCategoriesFailed) {
                NativeAdaptivePill({ title: '读取失败，重新加载', onTap: () => { this.loadDirectoryCategories(); } })
              } else if (this.dirCategoriesLoading) {
                LoadingProgress().width(24).height(24).color(this.accentHex)
              } else {
                if ((this.dirCategoryId || this.dirCategoryPath) && !this.selectedDirectoryCategory()) {
                  Text('分类已失效或不唯一，请重新选择').fontSize(13).fontColor('#E84855')
                }
                Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
                  NativeAdaptivePill({ title: '全部', selected: !this.dirCategoryId && !this.dirCategoryPath,
                    onTap: () => { this.chooseDirectoryCategory(''); } })
                  ForEach(this.dirCategories.filter((row: MpDirectoryCategory) => row.enabled && row.type === this.dirMediaType),
                    (row: MpDirectoryCategory) => {
                      NativeAdaptivePill({ title: row.path && row.name !== row.path ? row.name + ' · ' + row.path : row.name,
                        selected: row.id === this.selectedDirectoryCategory()?.id, onTap: () => { this.chooseDirectoryCategory(row.id); } })
                    }, (row: MpDirectoryCategory) => row.id)
                }.width('100%')
              }
            }

            HarmonyFormSectionHeader({ title: this.resourceSearchEnable ? '下载源存储' : '源存储' })
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              ForEach(this.storages, (st: MpStorageConfig) => {
                HarmonyEntityLogoPill({
                  kind: 'storage',
                  value: st.type,
                  title: st.name || st.type,
                  selected: this.dirStorage === storageReference(st),
                  onTap: () => { this.dirStorage = storageReference(st); this.loadDirectoryTransfers(); }
                })
              }, (st: MpStorageConfig) => `ds_${storageReference(st)}`)
            }.width('100%')

            HarmonyFormSectionHeader({ title: '目标媒体库存储' })
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              ForEach(this.storages, (st: MpStorageConfig) => {
                HarmonyEntityLogoPill({
                  kind: 'storage',
                  value: st.type,
                  title: st.name || st.type,
                  selected: this.dirLibStorage === storageReference(st),
                  onTap: () => { this.dirLibStorage = storageReference(st); this.loadDirectoryTransfers(); }
                })
              }, (st: MpStorageConfig) => `ls_${storageReference(st)}`)
            }.width('100%')

            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormInputRow({ label: this.resourceSearchEnable ? '下载目录路径' : '源目录路径', value: this.dirDlPath, placeholder: this.resourceSearchEnable ? '/downloads' : '/source', onChange: (v: string) => { this.dirDlPath = v; } })
                HarmonyFormDivider()
                HarmonyFormInputRow({ label: '媒体库路径', value: this.dirLibPath, placeholder: '/media', onChange: (v: string) => { this.dirLibPath = v; } })
              }.width('100%')
            }

            HarmonyFormSectionHeader({ title: '整理方式' })
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              if (this.dirTransfersFailed) {
                NativeAdaptivePill({ title: '读取失败，重试', onTap: () => { this.loadDirectoryTransfers(); } })
              } else if (this.dirTransfers.length === 0) {
                LoadingProgress().width(24).height(24).color(this.accentHex)
              }
              ForEach(this.dirTransfers, (t: string[]) => {
                NativeAdaptivePill({ title: t[1], selected: this.dirTransferType === t[0], onTap: () => { this.dirTransferType = t[0]; } })
              }, (t: string[]) => t[0])
            }.width('100%')

            HarmonyFormSectionHeader({ title: '监控方式' })
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              ForEach([['downloader', '下载器监控'], ['monitor', '目录监控'], ['', '不监控']].filter((item: string[]) => this.resourceSearchEnable || item[0] !== 'downloader'), (m: string[]) => {
                NativeAdaptivePill({ title: m[1], selected: this.dirMonitorType === m[0], onTap: () => { this.dirMonitorType = m[0]; } })
              }, (m: string[]) => `mon_${m[0]}`)
            }.width('100%')

            if (this.dirMonitorType === 'monitor') {
              HarmonyFormSectionHeader({ title: '监控模式' })
              Row({ space: 6 }) {
                NativeAdaptivePill({ title: '性能模式', selected: this.dirMonitorMode === 'fast', onTap: () => { this.dirMonitorMode = 'fast'; } })
                NativeAdaptivePill({ title: '兼容模式', selected: this.dirMonitorMode === 'compatibility', onTap: () => { this.dirMonitorMode = 'compatibility'; } })
              }.width('100%')
            }

            HarmonyFormSectionHeader({ title: '覆盖模式' })
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              ForEach([['', '默认'], ['never', '从不覆盖'], ['size', '按大小覆盖'], ['always', '总是覆盖'], ['latest', '仅保留最新']], (o: string[]) => {
                NativeAdaptivePill({ title: o[1], selected: this.dirOverwriteMode === o[0], onTap: () => { this.dirOverwriteMode = o[0]; } })
              }, (o: string[]) => `ovr_${o[0]}`)
            }.width('100%')

            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormToggleRow({ label: '智能重命名', checked: this.dirRenaming, onChange: (v: boolean) => { this.dirRenaming = v; } })
                HarmonyFormDivider()
                HarmonyFormToggleRow({ label: '自动刮削元数据', checked: this.dirScraping, onChange: (v: boolean) => { this.dirScraping = v; } })
                HarmonyFormDivider()
                HarmonyFormToggleRow({ label: '整理完成发送通知', checked: this.dirNotify, onChange: (v: boolean) => { this.dirNotify = v; } })
                HarmonyFormDivider()
                if (!this.dirMediaType) {
                  HarmonyFormToggleRow({ label: this.resourceSearchEnable ? '下载按类型建子目录' : '源目录按类型建子目录', checked: this.dirDlTypeFolder, onChange: (v: boolean) => { this.dirDlTypeFolder = v; } })
                  HarmonyFormDivider()
                  HarmonyFormToggleRow({ label: '媒体库按类型建子目录', checked: this.dirLibTypeFolder, onChange: (v: boolean) => { this.dirLibTypeFolder = v; } })
                }
                if (!this.dirCategoryId && !this.dirCategoryPath) {
                  HarmonyFormDivider()
                  HarmonyFormToggleRow({ label: this.resourceSearchEnable ? '下载按分类建子目录' : '源目录按分类建子目录', checked: this.dirDlCatFolder, onChange: (v: boolean) => { this.dirDlCatFolder = v; } })
                  HarmonyFormDivider()
                  HarmonyFormToggleRow({ label: '媒体库按分类建子目录', checked: this.dirLibCatFolder, onChange: (v: boolean) => { this.dirLibCatFolder = v; } })
                }
              }.width('100%')
            }
          }

          if (!this.crudCreate && this.crudOrigName.length > 0) {
            Button('删除此项配置')
              .width('100%').height(44).borderRadius(22)
              .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
              .fontColor('#E84855').fontWeight(FontWeight.Bold)
              .onClick(() => this.confirmDeleteItem(this.crudKind, this.crudOrigName))
          }
        }.width('100%').padding({ bottom: 24 }).enabled(!this.crudSaving)
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      Blank().width(0).height(0).bindSheet($$this.showLlmAuthSheet, this.llmAuthSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showLlmModelPicker, this.llmModelPickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAgentMcpSheet, this.agentMcpSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }.padding(20).width('100%').height('100%')
  }

  @Builder
  userRowBuilder(u: MpUserItem) {
    CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
      Row({ space: 12 }) {
        if (u.avatar.length > 0) {
          MpRemoteImage({
            src: u.avatar,
            imgWidth: 40,
            imgHeight: 40,
            imgRadius: 20,
            placeholderColor: HarmonyThemeColors.chipFill(this.isDark)
          })
        } else {
          HarmonyEntityLogo({
            kind: 'avatar',
            value: u.name,
            logoSize: 40,
            cornerRadius: 20
          })
        }
        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text(u.name)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (u.name.trim().toLowerCase() === this.userName.trim().toLowerCase()) {
              NativeAdaptiveBadge({ text: '当前', tintHex: '#317AF7' })
            }
            if (u.isOtp === true) {
              NativeAdaptiveBadge({ text: '2FA', tintHex: '#32ADE6' })
            }
          }
          Text(u.email.length > 0 ? u.email : this.userPermissionSummary(u))
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .onClick(() => this.openUserEditor(u))

        NativeAdaptiveBadge({
          text: u.isActive ? '正常' : '已停用',
          tintHex: u.isActive ? '#34C759' : '#F29B38'
        })
        if (this.canDeleteUser(u)) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
          }
          .width(40)
          .height(40)
          .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
          .accessibilityText('删除用户')
          .onClick(() => this.confirmDeleteUser(u))
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .onClick(() => this.openUserEditor(u))
    }
  }

  @Builder
  usersSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: (this.loadingSummary && this.users.length === 0)
          ? '用户管理'
          : `用户管理 (${this.users.length})`,
        cancelText: '关闭',
        actionText: '新增',
        onCancel: () => { this.showUsersSheet = false; },
        onAction: () => { this.openUserEditor(null); }
      })

      HarmonyFormSearchBar({
        value: this.userSearchText,
        placeholder: '按用户名或邮箱筛选',
        onChange: (v: string) => { this.userSearchText = v; }
      })

      if (this.userFeedback.length > 0) {
        CinematicPanel({ panelPadding: 11, cornerRadius: 12 }) {
          Row({ space: 8 }) {
            SymbolGlyph(this.userFeedbackErr
              ? $r('sys.symbol.xmark')
              : $r('sys.symbol.checkmark_circle_fill'))
              .fontSize(15)
              .fontColor([this.userFeedbackErr ? '#F59E0B' : '#34C759'])
            Text(this.userFeedback)
              .fontSize(12)
              .fontColor(mpPrimaryText(this.isDark))
              .layoutWeight(1)
          }.width('100%')
        }
      }

      Scroll() {
        Column({ space: 12 }) {
          if (this.loadingSummary && this.users.length === 0) {
            HarmonyCardGridSkeleton({
              variant: 'service',
              singleColumn: true,
              count: 3,
              horizontalPadding: 0,
              bottomPadding: 8
            })
          } else if (this.userListFailed) {
            Button('用户读取失败，重新加载').onClick(() => { this.loadSettingsSummary(); })
          } else if (this.filteredUsers().length === 0) {
            CinematicPanel({ panelPadding: 24, cornerRadius: 16 }) {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.person_2'))
                  .fontSize(32)
                  .fontColor([mpSecondaryText(this.isDark)])
                Text('暂无匹配的用户')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpSecondaryText(this.isDark))
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
            }
          } else {
            if (this.filteredAdmins().length > 0) {
              Text(`管理员 (${this.filteredAdmins().length})`)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(mpSecondaryText(this.isDark))
                .width('100%')
                .padding({ left: 4 })
              ForEach(this.filteredAdmins(), (u: MpUserItem) => {
                this.userRowBuilder(u)
              }, (u: MpUserItem) => `adm_${u.id}_${u.name}_${u.isActive}_${u.isSuperuser}`)
            }

            if (this.filteredMembers().length > 0) {
              Text(`普通成员 (${this.filteredMembers().length})`)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(mpSecondaryText(this.isDark))
                .width('100%')
                .padding({ left: 4, top: 4 })
              ForEach(this.filteredMembers(), (u: MpUserItem) => {
                this.userRowBuilder(u)
              }, (u: MpUserItem) => `mem_${u.id}_${u.name}_${u.isActive}_${u.isSuperuser}`)
            }
          }
        }.padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)
    }.padding(20).width('100%').height('100%')
  }

  /** 原生分组表单统一承载新增与编辑。 */
  @Builder
  userEditorSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.userEditorCreate ? '新增用户' : '编辑用户',
        cancelText: '取消',
        actionText: this.userEditorSaving ? '保存中' : '保存',
        actionEnabled: this.canSubmitUserForm(),
        onCancel: () => {
          if (this.userEditorSaving) { return; }
          this.showUserEditorSheet = false;
          this.showUsersSheet = true;
        },
        onAction: () => { this.saveUserForm(); }
      })

      Scroll() {
        Column({ space: 14 }) {
          if (this.userEditorError.length > 0) {
            CinematicPanel({ panelPadding: 11, cornerRadius: 12 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(15)
                  .fontColor(['#E84855'])
                Text(this.userEditorError)
                  .fontSize(12)
                  .fontColor('#E84855')
                  .layoutWeight(1)
              }.width('100%')
            }
          }

          HarmonyFormSectionHeader({ title: '账号资料' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              HarmonyFormInputRow({
                label: '用户名',
                value: this.userEditorName,
                placeholder: '必填',
                onChange: (v: string) => { this.userEditorName = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '邮箱',
                value: this.userEditorEmail,
                placeholder: '可选',
                inputType: InputType.Email,
                onChange: (v: string) => { this.userEditorEmail = v; }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: this.userEditorCreate ? '密码' : '重置密码',
                value: this.userEditorPassword,
                placeholder: this.userEditorCreate ? '输入初始密码' : '留空不修改',
                isPassword: true,
                onChange: (v: string) => { this.userEditorPassword = v; }
              })
              if (this.userEditorCreate || this.userEditorPassword.length > 0 || this.userEditorConfirmation.length > 0) {
                HarmonyFormDivider()
                HarmonyFormInputRow({ label: '确认密码', value: this.userEditorConfirmation,
                  placeholder: '再次输入密码', isPassword: true,
                  onChange: (value: string) => { this.userEditorConfirmation = value; } })
                if (this.userEditorConfirmation.length > 0 && this.userEditorPassword !== this.userEditorConfirmation) {
                  Text('两次密码不一致').fontSize(12).fontColor('#E84855')
                }
              }
            }.width('100%')
          }

          HarmonyFormSectionHeader({ title: '昵称与渠道标识' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              ForEach(this.userEditorProfileFields(), (field: string[], index: number) => {
                if (index > 0) { HarmonyFormDivider(); }
                HarmonyFormInputRow({
                  label: field[1],
                  value: this.userEditorProfile[field[0]] ?? '',
                  placeholder: '可选',
                  onChange: (value: string) => {
                    const next: Record<string, string> = {};
                    const keys = Object.keys(this.userEditorProfile);
                    for (let i = 0; i < keys.length; i++) { next[keys[i]] = this.userEditorProfile[keys[i]]; }
                    next[field[0]] = value;
                    this.userEditorProfile = next;
                  }
                })
              }, (field: string[]) => 'user_profile_' + field[0])
            }.width('100%')
          }

          if (!this.userEditorSelf) {
            HarmonyFormSectionHeader({ title: '状态与角色' })
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormToggleRow({ label: '启用账号', checked: this.userEditorActive,
                  onChange: (value: boolean) => { this.userEditorActive = value; } })
                HarmonyFormDivider()
                HarmonyFormToggleRow({ label: '超级管理员', checked: this.userEditorSuperuser,
                  onChange: (value: boolean) => { this.userEditorSuperuser = value; } })
              }.width('100%')
            }
            if (!this.userEditorSuperuser) {
              ForEach(userCategories.filter((item: string[]) => item[0] !== 'search' || this.resourceSearchEnable),
                (category: string[]) => {
                  HarmonyFormSectionHeader({ title: category[1] + '权限' })
                  CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                    Column() {
                      HarmonyFormToggleRow({ label: '启用' + category[1], checked: this.userCategoryEnabled(category[0]),
                        onChange: (value: boolean) => { this.setUserCategory(category[0], value); } })
                      if (this.userCategoryEnabled(category[0])) {
                        ForEach(this.visibleUserFeatures(category[0]), (feature: string[]) => {
                          HarmonyFormDivider()
                          HarmonyFormToggleRow({ label: feature[1], checked: this.userEditorFeatures[feature[0]] ?? true,
                            onChange: (value: boolean) => { this.setUserFeatures([feature[0]], value); } })
                        }, (feature: string[]) => 'user_feature_' + feature[0])
                        if (this.visibleUserFeatures(category[0]).length > 1) {
                          Row({ space: 12 }) {
                            Blank()
                            Button('全选').type(ButtonType.Normal).backgroundColor(Color.Transparent).fontColor(this.accentHex)
                              .onClick(() => { this.selectUserCategory(category[0], true); })
                            Button('清空').type(ButtonType.Normal).backgroundColor(Color.Transparent).fontColor(this.accentHex)
                              .onClick(() => { this.selectUserCategory(category[0], false); })
                          }.width('100%').padding({ right: 12 })
                        }
                      }
                    }.width('100%')
                  }
                }, (category: string[]) => 'user_category_' + category[0])
            }
          }

          if (!this.userEditorCreate && this.currentEditingUser() !== null && this.canDeleteUser(this.currentEditingUser()!)) {
            Button('删除此用户')
              .width('100%')
              .height(44)
              .borderRadius(22)
              .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
              .fontColor('#E84855')
              .fontWeight(FontWeight.Bold)
              .onClick(() => {
                const target = this.currentEditingUser();
                if (target) {
                  this.confirmDeleteUser(target);
                }
              })
          }
        }.padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).enabled(!this.userEditorSaving)
    }.padding(20).width('100%').height('100%')
  }

  /** 绑定打开渠道页时的实例，重置上次弹窗的关闭保护。 */
  private openNotifications(): void {
    const repo = MoviePilotRepository.shared();
    this.noticeOwner = repo.settingsSessionGeneration();
    if (!repo.canConfigureSystem(this.noticeOwner)) { return; }
    this.noticeBusy = false;
    this.noticeChanged = false;
    this.showNotificationsSheet = true;
  }

  /** 系统侧滑和下拉均保护未提交的通知草稿。 */
  private dismissNotifications(action: DismissSheetAction): void {
    if (this.noticeBusy) { return; }
    if (!this.noticeChanged) { action.dismiss(); return; }
    this.getUIContext().showAlertDialog({ title: '放弃当前修改？', message: '关闭后将失去本次修改。',
      primaryButton: { value: '继续编辑', action: () => {} },
      secondaryButton: { value: '放弃', action: () => { if (!this.noticeBusy) { action.dismiss(); } } } });
  }

  /** 所有渠道子页复用同一个系统弹层。 */
  @Builder
  notificationsSheetBuilder() {
    ChannelSettingsSheet({
      owner: this.noticeOwner, noticeBusy: $noticeBusy, noticeChanged: $noticeChanged,
      resourceSearchEnable: this.resourceSearchEnable,
      onClose: () => { this.showNotificationsSheet = false; },
      onChanged: (next: MpChannelSettings) => {
        this.channelSettings = next;
        this.channelCount = next.connections.length;
      }
    })
  }

  @Builder
  notifEditorSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.notifCreate ? '新增通知渠道' : '编辑通知渠道',
        cancelText: '取消',
        actionText: this.notifSaving ? '保存中' : '保存',
        actionEnabled: !this.notifSaving && this.notifName.trim().length > 0,
        onCancel: () => { this.showNotifEditorSheet = false; },
        onAction: () => { this.saveNotifChannel(); }
      })

      Scroll() {
        Column({ space: 14 }) {
          HarmonyFormSectionHeader({ title: '选择消息渠道类型' })
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            ForEach(NOTIFICATION_TYPES, (opt: string[]) => {
              HarmonyEntityLogoPill({
                kind: 'notification',
                value: opt[0],
                title: opt[1],
                selected: this.notifType === opt[0],
                onTap: () => {
                  this.notifType = opt[0];
                  if (this.notifCreate && this.notifName.trim().length === 0) {
                    this.notifName = opt[1];
                  }
                }
              })
            }, (opt: string[]) => `nf_ty_${opt[0]}`)
          }.width('100%')

          HarmonyFormSectionHeader({ title: '渠道配置' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              HarmonyFormInputRow({
                label: '渠道实例名称',
                value: this.notifName,
                placeholder: '例如：家庭通知群',
                onChange: (v: string) => { this.notifName = v; }
              })
              ForEach(notificationFieldsForType(this.notifType), (spec: NotifFieldSpec) => {
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: spec.label,
                  value: this.notifConfigMap[spec.key] ?? '',
                  placeholder: spec.placeholder,
                  isPassword: spec.secret,
                  onChange: (v: string) => { this.setNotifConfigValue(spec.key, v); }
                })
              }, (spec: NotifFieldSpec) => `nf_cfg_${this.notifType}_${spec.key}`)
            }.width('100%')
          }

          Row() {
            HarmonyFormSectionHeader({ title: `推送消息场景（已选 ${visibleChannelMessages(this.notifSwitchs, this.resourceSearchEnable, this.appAgentEnabled).length} 项）` })
            Text(visibleChannelMessages(NOTIF_SCENARIOS, this.resourceSearchEnable, this.appAgentEnabled)
              .every((item: string) => this.notifSwitchs.includes(item)) ? '清空' : '全选')
              .fontSize(12).fontColor(this.accentHex).fontWeight(FontWeight.Medium)
              .onClick(() => {
                const avail = visibleChannelMessages(NOTIF_SCENARIOS, this.resourceSearchEnable, this.appAgentEnabled);
                this.notifSwitchs = toggleVisibleMessages(this.notifSwitchs, avail);
              })
          }.width('100%').padding({ right: 6 })
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
              ForEach(visibleChannelMessages(NOTIF_SCENARIOS, this.resourceSearchEnable, this.appAgentEnabled), (sc: string) => {
                NativeAdaptivePill({
                  title: sc,
                  selected: this.notifSwitchs.includes(sc),
                  onTap: () => { this.toggleNotifScenario(sc); }
                })
              }, (sc: string) => `nf_sc_${sc}`)
            }.width('100%')
          }

          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            HarmonyFormToggleRow({
              label: '启用此通知渠道',
              checked: this.notifEnabled,
              onChange: (v: boolean) => { this.notifEnabled = v; }
            })
          }

          if (!this.notifCreate && this.notifOrigName.length > 0) {
            Button('删除此通知渠道')
              .width('100%').height(44).borderRadius(22)
              .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
              .fontColor('#E84855').fontWeight(FontWeight.Bold)
              .onClick(() => this.confirmDeleteNotif(this.notifOrigName))
          }
        }.width('100%').padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      Blank().width(0).height(0).bindSheet($$this.showLlmAuthSheet, this.llmAuthSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showLlmModelPicker, this.llmModelPickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAgentMcpSheet, this.agentMcpSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }.padding(20).width('100%').height('100%')
  }

  private isMedalShortLandscape(): boolean {
    return this.windowWidthVp > this.windowHeightVp && this.windowHeightVp > 0 && this.windowHeightVp < 520;
  }

  /** 检查当前安装渠道，关闭旧弹窗后丢弃该次响应。 */
  private async checkClientUpdate(): Promise<void> {
    const generation = ++this.clientUpdateGeneration;
    this.clientUpdateBusy = true;
    this.clientUpdateFailed = false;
    this.clientRelease = null;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const release = await checkHarmonyClientRelease(context, this.clientInstallation);
      if (generation === this.clientUpdateGeneration) { this.clientRelease = release; }
    } catch {
      if (generation === this.clientUpdateGeneration) { this.clientUpdateFailed = true; }
    } finally {
      if (generation === this.clientUpdateGeneration) { this.clientUpdateBusy = false; }
    }
  }

  /** 打开对应包名的应用市场或官方 GitHub 发行页。 */
  private async openClientRelease(): Promise<void> {
    const generation = this.clientUpdateGeneration;
    const page = this.clientRelease?.url ?? harmonyClientReleasePage(this.clientInstallation.appGallery);
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.clientReleaseOpenFailed = false;
    try {
      const want: Want = { action: 'ohos.want.action.viewData', uri: page };
      if (this.clientInstallation.appGallery) { want.bundleName = 'com.huawei.hmsapp.appgallery'; }
      await context.startAbility(want);
    } catch {
      if (generation === this.clientUpdateGeneration) { this.clientReleaseOpenFailed = true; }
    }
  }

  /** 在当前语言展示结果，商店没有返回版本名时只提示有可用更新。 */
  private clientUpdateStatus(locale: string, release: HarmonyClientRelease | null, failed: boolean): string {
    const context = this.getUIContext();
    if (failed) { return harmonyText(locale, context, '暂时无法检查客户端更新'); }
    if (!release) { return ''; }
    if (!release.available) { return harmonyText(locale, context, '当前版本已是最新'); }
    return release.version
      ? harmonyText(locale, context, '发现新版 v%@', release.version)
      : harmonyText(locale, context, '应用市场有可用更新');
  }

  /** 沿用设置的分组表单和右侧值布局。 */
  @Builder
  clientUpdateSheetBuilder() {
    Column({ space: 14 }) {
      HarmonySheetHeader({
        title: harmonyText(this.locale, this.getUIContext(), '客户端更新'),
        cancelText: harmonyText(this.locale, this.getUIContext(), '完成'),
        onCancel: () => { this.showClientUpdateSheet = false; }
      })
      CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
        Column() {
          HarmonyFormValueRow({
            label: harmonyText(this.locale, this.getUIContext(), '当前版本'),
            value: this.clientInstallation.version.length > 0 ? 'v' + this.clientInstallation.version : '—',
            showChevron: false
          })
          HarmonyFormDivider()
          HarmonyFormValueRow({
            label: harmonyText(this.locale, this.getUIContext(), '检查更新'),
            value: harmonyText(this.locale, this.getUIContext(), this.clientUpdateBusy ? '正在检查更新…' : '重新检查'),
            showChevron: !this.clientUpdateBusy,
            onTap: () => { if (!this.clientUpdateBusy) { this.checkClientUpdate(); } }
          })
          if (this.clientRelease || this.clientUpdateFailed) {
            Text(this.clientUpdateStatus(this.locale, this.clientRelease, this.clientUpdateFailed))
              .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%').padding(16)
          }
        }.width('100%')
      }
      HarmonyFormValueRow({
        label: harmonyText(this.locale, this.getUIContext(),
          this.clientInstallation.appGallery ? '打开应用市场' : '查看官方发布'),
        placeholder: '',
        onTap: () => { this.openClientRelease(); }
      })
      if (!this.clientInstallation.appGallery) {
        Text(harmonyText(this.locale, this.getUIContext(), 'GitHub 提供未签名 HAP，安装前需使用适用的证书签名。'))
          .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
      }
      if (this.clientReleaseOpenFailed) {
        Text(harmonyText(this.locale, this.getUIContext(), '无法打开安装来源，请稍后重试'))
          .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
      }
    }.padding(20).width('100%')
  }

  /** 每次打开业务通知设置都重新确认当前登录和系统权限。 */
  private openBusinessNotificationSheet(): void {
    this.businessNotificationFeedback = '';
    this.businessNotificationBusy = false;
    this.showBusinessNotificationSheet = true;
    this.updateBusinessNotifications('status');
  }

  /** 把本机开关、服务注册和系统授权映射为当前语言的设置状态。 */
  private businessPushStatusLabel(status: HarmonyBusinessNotificationStatus): string {
    if (!status.available) { return '当前设备不支持业务推送'; }
    if (!status.enabled) { return '未开启'; }
    return status.registered ? '已连接' : '尚未连接';
  }

  /** 执行明确的设置操作，忽略弹窗关闭或切换账号后的异步返回。 */
  private async updateBusinessNotifications(action: string, enabled: boolean = false): Promise<void> {
    if (this.businessNotificationBusy) { return; }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (!context) { return; }
    const service = HarmonyBusinessNotifications.shared();
    const generation = ++this.businessNotificationGeneration;
    this.businessNotificationBusy = true;
    this.businessNotificationFeedback = '';
    try {
      let ok = true;
      if (action === 'enable') {
        ok = await service.setEnabled(context, enabled);
      } else if (action === 'authorize') {
        ok = await HarmonyBusinessNotifications.requestAuthorization(context);
      } else if (action === 'test') {
        ok = await service.sendTest(context);
      }
      const status = await service.status(context);
      if (generation !== this.businessNotificationGeneration) { return; }
      this.businessNotificationStatus = status;
      if (!ok) {
        this.businessNotificationFeedback = status.authorized ? '操作失败，请重试' : '请在系统设置中允许 MoviePilot 发送通知';
      } else if (action === 'test') {
        this.businessNotificationFeedback = '已提交测试通知，请查看系统通知栏';
      }
    } catch (error) {
      const status = await service.status(context).catch(() => this.businessNotificationStatus);
      if (generation === this.businessNotificationGeneration) {
        this.businessNotificationStatus = status;
        this.businessNotificationFeedback = (error as Error).message || '操作失败，请重试';
      }
    } finally {
      if (generation === this.businessNotificationGeneration) { this.businessNotificationBusy = false; }
    }
  }

  /** 使用现有右侧开关和值行展示通知连接和系统授权。 */
  @Builder
  businessNotificationSheetBuilder() {
    Column({ space: 14 }) {
      HarmonySheetHeader({
        title: harmonyText(this.locale, this.getUIContext(), '业务通知'),
        cancelText: harmonyText(this.locale, this.getUIContext(), '完成'),
        onCancel: () => { this.showBusinessNotificationSheet = false; }
      })
      CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
        Column() {
          HarmonyFormToggleRow({
            label: harmonyText(this.locale, this.getUIContext(), '业务通知'),
            subtitle: harmonyText(this.locale, this.getUIContext(), this.businessPushStatusLabel(this.businessNotificationStatus)),
            checked: this.businessNotificationStatus.enabled,
            enabledToggle: this.businessNotificationStatus.available && !this.businessNotificationBusy,
            onChange: (enabled: boolean) => { this.updateBusinessNotifications('enable', enabled); }
          })
          HarmonyFormDivider()
          HarmonyFormValueRow({
            label: harmonyText(this.locale, this.getUIContext(), '通知权限'),
            value: harmonyText(this.locale, this.getUIContext(),
              this.businessNotificationStatus.authorized ? '已允许' : '去授权'),
            showChevron: this.businessNotificationStatus.available && !this.businessNotificationStatus.authorized,
            onTap: () => {
              if (this.businessNotificationStatus.available) { this.updateBusinessNotifications('authorize'); }
            }
          })
          if (this.businessNotificationStatus.enabled) {
            HarmonyFormDivider()
            HarmonyFormValueRow({
              label: harmonyText(this.locale, this.getUIContext(),
                this.businessNotificationStatus.registered ? '发送测试通知' : '重新连接'),
              placeholder: '',
              onTap: () => {
                if (this.businessNotificationStatus.registered) { this.updateBusinessNotifications('test'); }
                else { this.updateBusinessNotifications('enable', true); }
              }
            })
          }
        }
      }
      Text(harmonyText(this.locale, this.getUIContext(), '需在服务端启用 AppPush 渠道。'))
        .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
      if (this.businessNotificationFeedback.length > 0) {
        Text(harmonyText(this.locale, this.getUIContext(), this.businessNotificationFeedback))
          .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
      }
    }.padding(20).width('100%')
  }

  /** 打开当前账号的小组件后台授权面板。 */
  @Builder
  private widgetBackgroundSheetBuilder() {
    WidgetBackgroundSheet({
      onClose: () => { this.showWidgetBackgroundSheet = false; },
      onChange: (context: common.Context) => { this.onWidgetBackgroundChange(context); }
    })
  }

  /** 打开服务器更新半模态面板并读取服务端状态。 */
  private openServerUpdateSheet(): void {
    this.serverUpdateError = '';
    this.showServerUpdateSheet = true;
    this.reloadServerUpdate(this.serverUpdateStatus === null);
  }

  /** 读取服务端更新状态；失败时保留旧快照，避免刷新失败清空界面。 */
  private reloadServerUpdate(showLoading: boolean): void {
    if (showLoading) {
      this.serverUpdateLoading = true;
    }
    MoviePilotRepository.shared().fetchSystemUpdateStatus()
      .then((status: MpSystemUpdateStatus) => {
        this.serverUpdateStatus = status;
        this.serverUpdateError = '';
        this.serverUpdateLoading = false;
        this.syncServerUpdatePolling();
      })
      .catch((err: Error) => {
        if (this.serverUpdateStatus === null) {
          this.serverUpdateError = err.message.length > 0 ? err.message : '读取服务器更新状态失败';
        }
        this.serverUpdateLoading = false;
      });
  }

  /** 下载中才轮询，离开页面或下载结束后自动停止。 */
  private syncServerUpdatePolling(): void {
    const downloading = this.isServerUpdateDownloading();
    if (!downloading) {
      this.stopServerUpdatePolling();
      return;
    }
    if (this.serverUpdatePollTimer >= 0) {
      return;
    }
    this.serverUpdatePollTimer = setInterval(() => {
      this.reloadServerUpdate(false);
    }, 2000);
  }

  /** 停止更新状态轮询。 */
  private stopServerUpdatePolling(): void {
    if (this.serverUpdatePollTimer >= 0) {
      clearInterval(this.serverUpdatePollTimer);
      this.serverUpdatePollTimer = -1;
    }
  }

  /** 执行检查或下载动作，并把服务端返回的新状态写回界面。 */
  private runServerUpdateAction(label: string, action: () => Promise<MpSystemUpdateStatus>): void {
    if (this.serverUpdateBusy.length > 0) {
      return;
    }
    this.serverUpdateBusy = label;
    action()
      .then((status: MpSystemUpdateStatus) => {
        this.serverUpdateStatus = status;
        this.serverUpdateBusy = '';
        this.syncServerUpdatePolling();
      })
      .catch((err: Error) => {
        this.serverUpdateBusy = '';
        this.notice = err.message.length > 0 ? err.message : `${label}失败`;
      });
  }

  /** 安装会重启服务，先弹出确认。 */
  private confirmInstallServerUpdate(target: string): void {
    const message = target === 'all' && this.resourceSearchEnable
      ? '将重启服务并一次性安装主程序与站点资源更新，重启期间会短暂断连。'
      : (target === 'resources'
        ? '将重启服务并安装站点资源更新，重启期间会短暂断连。'
        : '将重启服务并安装主程序更新，重启期间会短暂断连。');
    this.getUIContext().showAlertDialog({
      title: '确认安装更新？',
      message: message,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '重启并安装',
        fontColor: '#E8463A',
        action: () => {
          if (this.serverUpdateBusy.length > 0) {
            return;
          }
          this.serverUpdateBusy = '安装更新';
          MoviePilotRepository.shared().installSystemUpdate(target)
            .then((resultMsg: string) => {
              this.serverUpdateBusy = '';
              this.notice = resultMsg;
            })
            .catch((err: Error) => {
              this.serverUpdateBusy = '';
              this.notice = err.message.length > 0 ? err.message : '安装失败';
            });
        }
      }
    });
  }

  /** 规范化服务端版本号前缀：已带 `v`/`V` 时不重复拼接，空值返回 `--`。 */
  private formatServerVersionLabel(raw: string): string {
    const trimmed = (raw || '').trim();
    if (trimmed.length === 0) {
      return '--';
    }
    if (trimmed.startsWith('v')) {
      return trimmed;
    }
    if (trimmed.startsWith('V')) {
      return `v${trimmed.slice(1)}`;
    }
    return `v${trimmed}`;
  }

  /** 按当前策略过滤可展示的服务器更新项（资源搜索关闭时隐藏站点资源包）。 */
  private visibleServerUpdatesOf(snapshot: MpSystemUpdateStatus): MpSystemUpdateItem[] {
    const app = this.applicationUpdateOf(snapshot);
    const res = this.resourceSearchEnable ? this.resourcesUpdateOf(snapshot) : null;
    const result: MpSystemUpdateItem[] = [];
    if (app !== null) {
      result.push(app);
    }
    if (res !== null) {
      result.push(res);
    }
    return result;
  }

  /** 单卡片统一聚合状态：installing > downloading > failed > available > ready > idle。 */
  private effectiveServerUpdateState(snapshot: MpSystemUpdateStatus): string {
    const visible = this.visibleServerUpdatesOf(snapshot);
    if (visible.length === 0) {
      return snapshot.state;
    }
    if (visible.some((item: MpSystemUpdateItem) => item.state === 'installing')) {
      return 'installing';
    }
    if (visible.some((item: MpSystemUpdateItem) => item.state === 'downloading')) {
      return 'downloading';
    }
    if (visible.some((item: MpSystemUpdateItem) => item.state === 'failed')) {
      return 'failed';
    }
    if (visible.some((item: MpSystemUpdateItem) => item.state === 'available')) {
      return 'available';
    }
    if (visible.some((item: MpSystemUpdateItem) => item.state === 'ready')) {
      return 'ready';
    }
    return 'idle';
  }

  /** 以实例语言显示服务端的版本与更新状态。 */
  private serverUpdateSummaryText(): string {
    const snapshot: MpSystemUpdateStatus | null = this.serverUpdateStatus;
    if (snapshot === null) {
      return this.settingsText('检查服务端版本与更新');
    }
    const effectiveState = this.effectiveServerUpdateState(snapshot);
    const currentVersion = this.serverUpdateCurrentVersion(snapshot);
    const targetVersion = this.serverUpdateTargetVersion(snapshot);
    const progress = this.serverUpdateProgressPercent();
    if (effectiveState === 'available') {
      return this.settingsText('%@ · 有可用更新', this.formatServerVersionLabel(currentVersion));
    }
    if (effectiveState === 'downloading') {
      return this.settingsText('正在下载更新 %@', String(progress) + '%');
    }
    if (effectiveState === 'ready') {
      return targetVersion.length > 0
        ? this.settingsText('待安装 · %@', this.formatServerVersionLabel(targetVersion))
        : this.settingsText('更新包已就绪 · 待安装');
    }
    if (effectiveState === 'installing') {
      return this.settingsText('正在安装更新…');
    }
    if (effectiveState === 'failed') {
      return this.settingsText('更新失败 · 点击查看');
    }
    return this.settingsText('%@ · 已是最新', this.formatServerVersionLabel(currentVersion));
  }

  /** 主程序当前版本号。 */
  private serverUpdateCurrentVersion(snapshot: MpSystemUpdateStatus): string {
    const app = this.applicationUpdateOf(snapshot);
    if (app !== null && app.currentVersion.length > 0) {
      return app.currentVersion;
    }
    return snapshot.currentVersion;
  }

  /** 待安装目标主程序版本号（仅站点资源待安装时返回空）。 */
  private serverUpdateTargetVersion(snapshot: MpSystemUpdateStatus): string {
    const app = this.applicationUpdateOf(snapshot);
    if (app !== null && app.version.length > 0) {
      return app.version;
    }
    const res = this.resourceSearchEnable ? this.resourcesUpdateOf(snapshot) : null;
    if (snapshot.version.length > 0 && (!this.resourceSearchEnable || res === null || res.state !== 'ready')) {
      return snapshot.version;
    }
    return '';
  }

  /** 主程序更新项。 */
  private applicationUpdateOf(snapshot: MpSystemUpdateStatus): MpSystemUpdateItem | null {
    return snapshot.updates.find((item: MpSystemUpdateItem) => item.type === 'application') ?? null;
  }

  /** 站点资源更新项。 */
  private resourcesUpdateOf(snapshot: MpSystemUpdateStatus): MpSystemUpdateItem | null {
    return snapshot.updates.find((item: MpSystemUpdateItem) => item.type === 'resources') ?? null;
  }

  /** 状态标签文案。 */
  private serverUpdateStateLabel(state: string): string {
    if (state === 'available') { return '有可用更新'; }
    if (state === 'downloading') { return '正在下载'; }
    if (state === 'ready') { return '待安装'; }
    if (state === 'installing') { return '正在安装'; }
    if (state === 'failed') { return '更新失败'; }
    return '已是最新';
  }

  /** 状态标签颜色，只表达服务端状态。 */
  private serverUpdateStateTint(state: string): string {
    if (state === 'available' || state === 'ready') { return '#F29B38'; }
    if (state === 'downloading' || state === 'installing') { return this.accentHex; }
    if (state === 'failed') { return '#E8463A'; }
    return '#34C759';
  }

  /** 判断目标版本相对当前版本是否存在升级。 */
  private serverUpdateHasUpgrade(current: string, target: string): boolean {
    const targetText = (target || '').trim();
    if (targetText.length === 0) {
      return false;
    }
    return targetText !== (current || '').trim();
  }

  /** 组合当前版本与目标版本。 */
  private serverUpdateVersionText(current: string, target: string): string {
    const currentText = current.length > 0 ? current : '--';
    return target.length > 0 && target !== currentText ? `${currentText} → ${target}` : currentText;
  }

  /** 服务端 ISO 时间转成短格式。 */
  private formatServerUpdateTime(raw: string): string {
    if (raw.length === 0) {
      return '--';
    }
    return raw.replace('T', ' ').substring(0, 16);
  }

  /** 计算统一更新下载目标：主程序与站点资源同时需要下载且服务端支持批量时使用 all。 */
  private serverUpdateDownloadTarget(snapshot: MpSystemUpdateStatus): string {
    const visible = this.visibleServerUpdatesOf(snapshot);
    if (visible.length === 0) {
      const state = snapshot.state;
      return (state === 'available' || state === 'failed') ? 'application' : '';
    }
    const needsDownload = visible.filter(
      (item: MpSystemUpdateItem) => item.state === 'available' || item.state === 'failed'
    );
    if (needsDownload.length >= 2) {
      return snapshot.supportsBatchUpdate ? 'all' : 'application';
    }
    return needsDownload.length === 1 ? needsDownload[0].type : '';
  }

  /** 计算统一重启安装目标：全部可见待更新项均就绪时合并一次重启安装。 */
  private serverUpdateInstallTarget(snapshot: MpSystemUpdateStatus): string {
    const visible = this.visibleServerUpdatesOf(snapshot);
    if (visible.length === 0) {
      return snapshot.state === 'ready' ? 'application' : '';
    }
    const needsDownload = visible.some(
      (item: MpSystemUpdateItem) => item.state === 'available' || item.state === 'failed'
    );
    if (needsDownload) {
      return '';
    }
    const readyItems = visible.filter((item: MpSystemUpdateItem) => item.state === 'ready');
    if (readyItems.length >= 2) {
      return snapshot.supportsBatchUpdate ? 'all' : 'application';
    }
    return readyItems.length === 1 ? readyItems[0].type : '';
  }

  /** 是否同时包含主程序与站点资源更新。 */
  private serverUpdateUpdatesBoth(snapshot: MpSystemUpdateStatus): boolean {
    if (!this.resourceSearchEnable || !snapshot.supportsBatchUpdate) {
      return false;
    }
    const activeCount = this.visibleServerUpdatesOf(snapshot)
      .filter((item: MpSystemUpdateItem) => item.state !== 'idle').length;
    return activeCount >= 2;
  }

  /** 统一更新下载按钮文案，有总量时附带字节大小。 */
  private serverUpdateUnifiedDownloadLabel(snapshot: MpSystemUpdateStatus): string {
    const visible = this.visibleServerUpdatesOf(snapshot);
    let total = 0;
    if (visible.length === 0) {
      total = snapshot.totalBytes > 0 ? snapshot.totalBytes : 0;
    } else {
      for (const item of visible) {
        if ((item.state === 'available' || item.state === 'failed') && item.totalBytes > 0) {
          total += item.totalBytes;
        }
      }
    }
    const base = this.serverUpdateUpdatesBoth(snapshot) ? '同时下载更新' : '下载更新';
    return total > 0 ? `${base} · ${formatByteSize(total)}` : base;
  }

  /** 合并可见更新项的更新日志。 */
  private serverUpdateMergedNotes(snapshot: MpSystemUpdateStatus): string {
    const app = this.applicationUpdateOf(snapshot);
    const res = this.resourceSearchEnable ? this.resourcesUpdateOf(snapshot) : null;
    const appNotes = (app !== null && app.releaseNotes.length > 0 ? app.releaseNotes : snapshot.releaseNotes).trim();
    const resNotes = res !== null ? res.releaseNotes.trim() : '';
    if (appNotes.length > 0 && resNotes.length > 0) {
      return `【主程序】\n${appNotes}\n\n【站点资源】\n${resNotes}`;
    }
    if (appNotes.length > 0) {
      return appNotes;
    }
    return resNotes;
  }

  /** 获取当前可见作用域内的错误信息。 */
  private serverUpdateEffectiveError(snapshot: MpSystemUpdateStatus): string {
    if (!this.resourceSearchEnable) {
      const app = this.applicationUpdateOf(snapshot);
      if (app !== null) {
        return app.error;
      }
      return snapshot.error;
    }
    const visible = this.visibleServerUpdatesOf(snapshot);
    for (const item of visible) {
      if (item.error.length > 0) {
        return item.error;
      }
    }
    return snapshot.error;
  }

  /** 触发统一更新下载（多类可用时自动合并下载）。 */
  private handleServerUpdateDownloadUnified(snapshot: MpSystemUpdateStatus, customLabel: string = ''): void {
    const target = this.serverUpdateDownloadTarget(snapshot);
    if (target.length === 0) {
      return;
    }
    const label = customLabel.length > 0 ? customLabel : this.serverUpdateUnifiedDownloadLabel(snapshot);
    this.runServerUpdateAction(label, () => MoviePilotRepository.shared().downloadSystemUpdate(target));
  }

  /** 触发统一重启安装。 */
  private handleServerUpdateInstallUnified(snapshot: MpSystemUpdateStatus): void {
    const target = this.serverUpdateInstallTarget(snapshot);
    if (target.length === 0) {
      return;
    }
    this.confirmInstallServerUpdate(target);
  }

  /** 手动触发服务端检测。 */
  private handleServerUpdateCheck(): void {
    if (this.serverUpdateStatus === null && this.serverUpdateError.length > 0) {
      this.reloadServerUpdate(true);
      return;
    }
    this.runServerUpdateAction('检测更新', () => MoviePilotRepository.shared().checkSystemUpdate());
  }

  /** 主程序或站点资源任一下载中时轮询（资源搜索关闭时仅统计主程序）。 */
  private isServerUpdateDownloading(): boolean {
    const snapshot: MpSystemUpdateStatus | null = this.serverUpdateStatus;
    if (snapshot === null) {
      return false;
    }
    return this.effectiveServerUpdateState(snapshot) === 'downloading';
  }

  /** 聚合下载百分比。 */
  private serverUpdateProgressPercent(): number {
    const snapshot: MpSystemUpdateStatus | null = this.serverUpdateStatus;
    if (snapshot === null) {
      return 0;
    }
    if (!this.resourceSearchEnable) {
      const app = this.applicationUpdateOf(snapshot);
      if (app !== null) {
        return app.progress;
      }
    }
    return snapshot.progress;
  }

  /** 聚合下载字节文案。 */
  private serverUpdateBytesText(): string {
    const snapshot: MpSystemUpdateStatus | null = this.serverUpdateStatus;
    if (snapshot === null) {
      return '';
    }
    if (!this.resourceSearchEnable) {
      const app = this.applicationUpdateOf(snapshot);
      if (app !== null) {
        return `${formatByteSize(app.downloadedBytes)} / ${formatByteSize(app.totalBytes)}`;
      }
    }
    return `${formatByteSize(snapshot.downloadedBytes)} / ${formatByteSize(snapshot.totalBytes)}`;
  }

  @Builder
  serverUpdateSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '服务器更新',
        cancelText: '完成',
        onCancel: () => {
          this.showServerUpdateSheet = false;
          this.stopServerUpdatePolling();
        }
      })
      Scroll() {
        Column({ space: 14 }) {
          this.serverUpdateUnifiedCard()
          Text('状态来自服务端检查结果；下载与安装均由服务端执行，安装会重启服务并短暂断连。')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')
        }
        .width('100%')
        .padding({ bottom: 24 })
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

  /** 唯一聚合更新卡片：服务器状态、版本号、组件明细、更新日志、总进度与统一操作按钮。 */
  @Builder
  serverUpdateUnifiedCard() {
    CinematicPanel({ panelPadding: 16, cornerRadius: 16 }) {
      if (this.serverUpdateLoading && this.serverUpdateStatus === null) {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            Circle().width(8).height(8).fill('#34C759')
            Text('MoviePilot 服务器')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .layoutWeight(1)
          }
          .width('100%')
          Row({ space: 8 }) {
            LoadingProgress().width(18).height(18).color(this.accentHex)
            Text('正在读取服务端更新状态…').fontSize(13).fontColor(mpSecondaryText(this.isDark))
          }
          .width('100%')
        }
        .width('100%')
      } else if (this.serverUpdateStatus === null && this.serverUpdateError.length > 0) {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            Circle().width(8).height(8).fill('#E8463A')
            Text('MoviePilot 服务器')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .layoutWeight(1)
            NativeAdaptiveBadge({ text: '更新失败', tintHex: '#E8463A' })
          }
          .width('100%')
          Text(this.serverUpdateError).fontSize(13).fontColor('#E8463A').width('100%')
          Button('检测更新')
            .width('100%')
            .backgroundColor(Color.Transparent)
            .fontColor(this.accentHex)
            .border({ width: 1, color: HarmonyThemeColors.divider(this.isDark) })
            .enabled(this.serverUpdateBusy.length === 0)
            .onClick(() => { this.handleServerUpdateCheck(); })
        }
        .width('100%')
      } else if (this.serverUpdateStatus !== null) {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            Circle()
              .width(8)
              .height(8)
              .fill(this.serverUpdateStateTint(this.effectiveServerUpdateState(this.serverUpdateStatus)))
            Text('MoviePilot 服务器')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(mpPrimaryText(this.isDark))
              .layoutWeight(1)
            NativeAdaptiveBadge({
              text: this.serverUpdateStateLabel(this.effectiveServerUpdateState(this.serverUpdateStatus)),
              tintHex: this.serverUpdateStateTint(this.effectiveServerUpdateState(this.serverUpdateStatus))
            })
          }
          .width('100%')

          Column({ space: 6 }) {
            Text(this.formatServerVersionLabel(this.serverUpdateCurrentVersion(this.serverUpdateStatus)))
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
              .width('100%')

            Row() {
              Text(`上次检查：${this.formatServerUpdateTime(this.serverUpdateStatus.checkedAt)}`)
                .fontSize(12)
                .fontColor(mpSecondaryText(this.isDark))
              Blank()
              Text(this.serverUpdateStatus.autoUpdate ? '自动检查已开启' : '自动检查未开启')
                .fontSize(12)
                .fontColor(this.serverUpdateStatus.autoUpdate ? this.accentHex : mpSecondaryText(this.isDark))
            }
            .width('100%')
          }
          .width('100%')

          Divider().color(HarmonyThemeColors.divider(this.isDark))

          Column({ space: 8 }) {
            this.serverUpdateVersionRow(
              '主程序后端',
              this.serverUpdateVersionText(
                this.serverUpdateCurrentVersion(this.serverUpdateStatus),
                this.applicationUpdateOf(this.serverUpdateStatus)?.version ?? ''
              ),
              this.serverUpdateHasUpgrade(
                this.serverUpdateCurrentVersion(this.serverUpdateStatus),
                this.applicationUpdateOf(this.serverUpdateStatus)?.version ?? ''
              )
            )
            this.serverUpdateVersionRow(
              '配套前端',
              (this.applicationUpdateOf(this.serverUpdateStatus)?.frontendVersion ?? '').length > 0
                ? (this.applicationUpdateOf(this.serverUpdateStatus)?.frontendVersion ?? '')
                : '随主程序',
              (this.applicationUpdateOf(this.serverUpdateStatus)?.frontendVersion ?? '').length > 0
            )
            if (this.resourceSearchEnable) {
              this.serverUpdateVersionRow(
                '认证资源',
                this.serverUpdateVersionText(
                  this.resourcesUpdateOf(this.serverUpdateStatus)?.currentAuthVersion ?? '',
                  this.resourcesUpdateOf(this.serverUpdateStatus)?.authVersion ?? ''
                ),
                this.serverUpdateHasUpgrade(
                  this.resourcesUpdateOf(this.serverUpdateStatus)?.currentAuthVersion ?? '',
                  this.resourcesUpdateOf(this.serverUpdateStatus)?.authVersion ?? ''
                )
              )
              this.serverUpdateVersionRow(
                '索引资源',
                this.serverUpdateVersionText(
                  this.resourcesUpdateOf(this.serverUpdateStatus)?.currentIndexerVersion ?? '',
                  this.resourcesUpdateOf(this.serverUpdateStatus)?.indexerVersion ?? ''
                ),
                this.serverUpdateHasUpgrade(
                  this.resourcesUpdateOf(this.serverUpdateStatus)?.currentIndexerVersion ?? '',
                  this.resourcesUpdateOf(this.serverUpdateStatus)?.indexerVersion ?? ''
                )
              )
            }
          }
          .width('100%')

          if (this.serverUpdateMergedNotes(this.serverUpdateStatus).length > 0) {
            Divider().color(HarmonyThemeColors.divider(this.isDark))
            Row({ space: 6 }) {
              Text('更新内容').fontSize(12).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
              SymbolGlyph($r(this.serverUpdateNotesExpanded ? 'sys.symbol.chevron_up' : 'sys.symbol.chevron_down'))
                .fontSize(12)
                .fontColor([mpSecondaryText(this.isDark)])
            }
            .width('100%')
            .padding({ top: 2, bottom: 2 })
            .onClick(() => { this.serverUpdateNotesExpanded = !this.serverUpdateNotesExpanded; })

            if (this.serverUpdateNotesExpanded) {
              Scroll() {
                Text(this.serverUpdateMergedNotes(this.serverUpdateStatus))
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
                  .width('100%')
                  .padding(10)
              }
              .align(Alignment.TopStart)
              .width('100%')
              .constraintSize({ maxHeight: 200 })
              .borderRadius(10)
              .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              .scrollBar(BarState.Auto)
            }
          }

          if (this.effectiveServerUpdateState(this.serverUpdateStatus) === 'downloading') {
            Column({ space: 6 }) {
              Progress({
                value: this.serverUpdateProgressPercent(),
                total: 100,
                type: ProgressType.Linear
              })
                .color(this.accentHex)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
              Row() {
                Text(this.serverUpdateBytesText())
                  .fontSize(12)
                  .fontColor(mpSecondaryText(this.isDark))
                Blank()
                Text(`${this.serverUpdateProgressPercent()}%`)
                  .fontSize(12)
                  .fontColor(this.accentHex)
              }
              .width('100%')
            }
            .width('100%')
          }

          if (this.serverUpdateEffectiveError(this.serverUpdateStatus).length > 0) {
            Text(this.serverUpdateEffectiveError(this.serverUpdateStatus))
              .fontSize(12)
              .fontColor('#E8463A')
              .width('100%')
          }

          Column({ space: 8 }) {
            if (this.effectiveServerUpdateState(this.serverUpdateStatus) === 'available' &&
              this.serverUpdateDownloadTarget(this.serverUpdateStatus).length > 0) {
              Button(this.serverUpdateUnifiedDownloadLabel(this.serverUpdateStatus))
                .width('100%')
                .backgroundColor(this.accentHex)
                .fontColor('#FFFFFF')
                .enabled(this.serverUpdateBusy.length === 0)
                .onClick(() => {
                  if (this.serverUpdateStatus !== null) {
                    this.handleServerUpdateDownloadUnified(this.serverUpdateStatus);
                  }
                })
              this.serverUpdateSecondaryRecheckButton()
            } else if (this.effectiveServerUpdateState(this.serverUpdateStatus) === 'downloading') {
              Button(`下载中 ${this.serverUpdateProgressPercent()}%`)
                .width('100%')
                .enabled(false)
            } else if (this.effectiveServerUpdateState(this.serverUpdateStatus) === 'ready' &&
              this.serverUpdateInstallTarget(this.serverUpdateStatus).length > 0) {
              Button('立即重启安装')
                .width('100%')
                .backgroundColor(this.accentHex)
                .fontColor('#FFFFFF')
                .enabled(this.serverUpdateBusy.length === 0)
                .onClick(() => {
                  if (this.serverUpdateStatus !== null) {
                    this.handleServerUpdateInstallUnified(this.serverUpdateStatus);
                  }
                })
              Text('重启期间服务会短暂中断，完成后自动恢复新版本。')
                .fontSize(12)
                .fontColor('#F29B38')
                .width('100%')
              this.serverUpdateSecondaryRecheckButton()
            } else if (this.effectiveServerUpdateState(this.serverUpdateStatus) === 'installing') {
              Button('正在安装…')
                .width('100%')
                .enabled(false)
            } else if (this.effectiveServerUpdateState(this.serverUpdateStatus) === 'failed' &&
              this.serverUpdateDownloadTarget(this.serverUpdateStatus).length > 0) {
              Button('重试下载')
                .width('100%')
                .backgroundColor(this.accentHex)
                .fontColor('#FFFFFF')
                .enabled(this.serverUpdateBusy.length === 0)
                .onClick(() => {
                  if (this.serverUpdateStatus !== null) {
                    this.handleServerUpdateDownloadUnified(this.serverUpdateStatus, '重试下载');
                  }
                })
              this.serverUpdateSecondaryRecheckButton()
            } else {
              Button(this.serverUpdateBusy === '检测更新' ? '正在检测…' : '检测更新')
                .width('100%')
                .backgroundColor(Color.Transparent)
                .fontColor(this.accentHex)
                .border({ width: 1, color: HarmonyThemeColors.divider(this.isDark) })
                .enabled(this.serverUpdateBusy.length === 0)
                .onClick(() => { this.handleServerUpdateCheck(); })
            }
          }
          .width('100%')
        }
        .width('100%')
      }
    }
  }

  /** 有更新或失败状态下提供的轻量重新检测文字按钮。 */
  @Builder
  serverUpdateSecondaryRecheckButton() {
    Text(this.serverUpdateBusy === '检测更新' ? '正在检测…' : '重新检测')
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor(mpSecondaryText(this.isDark))
      .padding({ top: 4, bottom: 4, left: 12, right: 12 })
      .opacity(this.serverUpdateBusy.length === 0 ? 1 : 0.45)
      .onClick(() => {
        if (this.serverUpdateBusy.length === 0) {
          this.handleServerUpdateCheck();
        }
      })
  }

  @Builder
  serverUpdateVersionRow(label: string, value: string, highlighted: boolean = false) {
    Row() {
      Text(label).fontSize(12).fontColor(mpSecondaryText(this.isDark))
      Blank()
      Text(value)
        .fontSize(12)
        .fontWeight(highlighted ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(highlighted ? this.accentHex : mpPrimaryText(this.isDark))
    }
    .width('100%')
  }

  /** 播放信息使用二级系统面板，关闭后保留播放偏好页的位置。 */
  @Builder
  playbackInfoSheetBuilder() {
    PlaybackInfoSheet({ onClose: () => { this.showPlaybackInfoSheet = false; } })
  }

  /** 字幕字体沿用播放偏好的二级系统面板。 */
  @Builder
  subtitleFontsSheetBuilder() {
    SubtitleFontsSheet({ onClose: () => { this.showSubtitleFontsSheet = false; } })
  }

  /** 播放偏好主面板。 */
  @Builder
  playbackSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '播放偏好',
        cancelText: '完成',
        onCancel: () => { this.showPlaybackSheet = false; }
      })
      Scroll() {
        Column({ space: 14 }) {
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            Column() {
              Row() {
                Text('播放信息面板').fontSize(15).fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(14).fontColor([mpSecondaryText(this.isDark)])
              }.padding(16).width('100%').onClick(() => { this.showPlaybackInfoSheet = true; })
                .bindSheet($$this.showPlaybackInfoSheet, this.playbackInfoSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
                  detents: [SheetSize.LARGE], showClose: false, dragBar: true,
                  preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
                  blurStyle: BlurStyle.COMPONENT_REGULAR, backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
                }))
              HarmonyFormDivider()
              HarmonyFormValueRow({
                label: harmonyText(this.locale, this.getUIContext(), '字幕字体'),
                placeholder: '',
                onTap: () => { this.showSubtitleFontsSheet = true; }
              })
              Blank().width(0).height(0).bindSheet($$this.showSubtitleFontsSheet, this.subtitleFontsSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
                detents: [SheetSize.LARGE], showClose: false, dragBar: true,
                preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
                blurStyle: BlurStyle.COMPONENT_REGULAR, backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
              }))
            }.width('100%')
          }
          Text('播放与解码').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 12 }) {
              Text('解码模式').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).width('100%')
              HarmonySegmentedSwitch({
                options: PLAYBACK_DECODE_LABELS,
                selectedIndex: this.playbackDecodeMode === 'sw_force' ? 1 : 0,
                onSelect: (idx: number) => {
                  const target = PLAYBACK_DECODE_IDS[idx === 1 ? 1 : 0];
                  PlaybackPreferencesStore.setDecodeMode(target);
                }
              })
              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Text('网络缓冲').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).width('100%')
              HarmonySegmentedSwitch({
                options: PLAYBACK_BUFFER_LABELS,
                selectedIndex: this.playbackBufferProfile === 'large' ? 1 : 0,
                onSelect: (idx: number) => {
                  const target = PLAYBACK_BUFFER_IDS[idx === 1 ? 1 : 0];
                  PlaybackPreferencesStore.setBufferProfile(target);
                }
              })

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Text('字幕字号').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).width('100%')
              HarmonySegmentedSwitch({
                options: PLAYBACK_SUBTITLE_SCALE_LABELS,
                selectedIndex: PlaybackPreferencesStore.subtitleScaleToIndex(this.playbackSubtitleScale),
                onSelect: (idx: number) => {
                  const target = PLAYBACK_SUBTITLE_SCALE_VALUES[Math.min(Math.max(0, idx), PLAYBACK_SUBTITLE_SCALE_VALUES.length - 1)];
                  PlaybackPreferencesStore.setSubtitleScale(target);
                }
              })

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('夜间模式 / 人声增强').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('增强人声对白清晰度，夜间观影更均衡').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackAudioNightMode }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setAudioNightMode(v); })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('忽略 ASS 字幕特效样式').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('剥离花字与定位特效，按统一清爽字体渲染').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackIgnoreAssStyle }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setIgnoreAssStyle(v); })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('默认调用外部播放器').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('播放无主凭据直链或本地文件时优先通过系统拉起外部应用').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackDefaultExternal }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setDefaultExternalPlayer(v); })
              }.width('100%')
            }
            .width('100%')
          }

          Text('默认画面比例').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
          HarmonySegmentedSwitch({
            options: PLAYBACK_SCALE_LABELS,
            selectedIndex: PlaybackPreferencesStore.scaleModeToIndex(this.playbackScaleMode),
            onSelect: (idx: number) => {
              const target = PLAYBACK_SCALE_MODES[Math.min(Math.max(0, idx), PLAYBACK_SCALE_MODES.length - 1)];
              PlaybackPreferencesStore.setScaleMode(target);
            }
          })

          Text('默认播放倍速（仅作用于视频，音频固定 1.0x 起播）')
            .fontSize(13)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')
          Scroll() {
            Row({ space: 8 }) {
              ForEach(PLAYBACK_SPEED_LABELS, (lbl: string, idx: number) => {
                NativeAdaptivePill({
                  title: lbl,
                  selected: PlaybackPreferencesStore.speedToIndex(this.playbackDefaultSpeed) === idx,
                  onTap: () => {
                    const targetSpeed = PLAYBACK_SPEED_VALUES[Math.min(Math.max(0, idx), PLAYBACK_SPEED_VALUES.length - 1)];
                    PlaybackPreferencesStore.setDefaultSpeed(targetSpeed);
                  }
                })
              }, (lbl: string, idx: number) => `sp_${idx}_${lbl}_${this.playbackDefaultSpeed}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')

          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 12 }) {
              Row() {
                Column({ space: 2 }) {
                  Text('STRM 直链播放').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('开启后遇到 .strm 条目直接连接源站 HTTP(S) 直链，不可达时自动回退代理').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackStrmDirect }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setStrmDirect(v); })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('媒体服务器直连优先').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('已绑定个人账号的 Emby / Jellyfin / Plex 在直连可达时优先直连播放，不可达或失败时自动回退后台中转').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackDirectPlay }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setDirectPlay(v); })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('优先选择中文字幕').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('起播时自动优先匹配简繁中文字幕轨道').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackPreferZhSub }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setPreferZhSub(v); })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('画中画浮窗自动续播').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('视频播放时退至后台自动切入系统小窗继续播放').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackAutoPip }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setAutoPip(v); })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              Row() {
                Column({ space: 2 }) {
                  Text('移动网络播放前提醒').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('使用蜂窝数据播放远端音视频流前弹窗确认').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackCellularWarn }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setCellularWarn(v); })
              }.width('100%')

              Divider().color(HarmonyThemeColors.divider(this.isDark))

              if (this.musicEnabled) {
              Row() {
                Column({ space: 2 }) {
                  Text('返回时收起为悬浮迷你播放条').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text('音频播放界面按返回键收起至底栏迷你条不断流').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.playbackKeepMiniBar }).selectedColor(this.accentHex)
                  .onChange((v: boolean) => { PlaybackPreferencesStore.setKeepMiniBar(v); })
              }.width('100%')
              }
            }
            .width('100%')
          }

          Row() {
            Text('媒体服务器进度同步')
              .fontSize(13)
              .fontColor(mpSecondaryText(this.isDark))
              .layoutWeight(1)
          }.width('100%')

          if (this.bindingsNotice.length > 0) {
            Text(this.bindingsNotice)
              .fontSize(12)
              .fontColor(this.accentHex)
              .width('100%')
          }

          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            if (this.loadingBindings && this.mediaServerBindings.length === 0) {
              Row({ space: 8 }) {
                LoadingProgress().width(18).height(18).color(this.accentHex)
                Text('正在加载媒体服务器同步状态…').fontSize(14).fontColor(mpSecondaryText(this.isDark))
              }.width('100%').padding(16)
            } else if (this.mediaServerBindings.length === 0) {
              Text('暂无已启用的媒体服务器')
                .fontSize(14)
                .fontColor(mpSecondaryText(this.isDark))
                .width('100%')
                .padding(16)
            } else {
              Column() {
                ForEach(this.mediaServerBindings.filter((item: MpMediaServerAccountBinding) => this.musicEnabled || item.serverType.toLowerCase() !== 'navidrome'), (binding: MpMediaServerAccountBinding, idx: number) => {
                  Column() {
                    if (idx > 0) {
                      Divider().color(HarmonyThemeColors.divider(this.isDark)).margin({ left: 16, right: 16 })
                    }
                    Row({ space: 10 }) {
                      HarmonyEntityLogo({
                        kind: 'mediaserver',
                        value: binding.serverType || binding.server,
                        logoSize: 34,
                        cornerRadius: 10
                      })
                      Column({ space: 4 }) {
                        Row({ space: 6 }) {
                          Text(binding.server)
                            .fontSize(15)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(mpPrimaryText(this.isDark))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          NativeAdaptiveBadge({
                            text: this.bindingStatusLabel(binding),
                            tintHex: this.bindingStatusTint(binding)
                          })
                        }.alignItems(VerticalAlign.Center)
                        Text(this.bindingSubtitle(binding))
                          .fontSize(12)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }.alignItems(HorizontalAlign.Start).layoutWeight(1)

                      if (binding.supportsBinding) {
                        Row({ space: 6 }) {
                          if (binding.bound) {
                            Text('解绑')
                              .fontSize(12)
                              .fontWeight(FontWeight.Medium)
                              .fontColor('#E84855')
                              .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                              .onClick(() => { this.confirmUnbindMediaServer(binding.server); })
                          }
                          Text((binding.bound || binding.status === 'invalid') ? '重绑' : '绑定')
                            .fontSize(12)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(this.accentHex)
                            .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                            .borderRadius(14)
                            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                            .onClick(() => { this.openMediaServerBindSheet(binding); })
                        }
                      }
                    }
                    .width('100%')
                    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                  }
                }, (b: MpMediaServerAccountBinding, idx: number) => `ms_bind_${idx}_${b.server}_${b.status}_${b.bound}_${b.remoteUsername}`)
              }.width('100%')
            }
          }

          Text('绑定 Emby、Jellyfin 或 Plex 个人账号后，播放进度将实时显示在媒体服务器「正在播放」仪表盘中；密码仅用于一次性换取加密令牌，绝不保存在本地。')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')

          if (MoviePilotRepository.shared().isSuperuser) {
            Text('弹幕服务（管理员）')
              .fontSize(13)
              .fontColor(mpSecondaryText(this.isDark))
              .width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
              Row({ space: 10 }) {
                Column({ space: 4 }) {
                  Row({ space: 8 }) {
                    Text('弹幕服务配置')
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(mpPrimaryText(this.isDark))
                    if (this.danmakuConfigSummary) {
                      NativeAdaptiveBadge({
                        text: this.danmakuConfigSummary.enabled ? '已启用' : '未启用',
                        tintHex: this.danmakuConfigSummary.enabled ? '#34C759' : '#8E98A8'
                      })
                    }
                  }.alignItems(VerticalAlign.Center)
                  Text(this.danmakuSummarySubtitle())
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(14)
                  .fontColor([mpSecondaryText(this.isDark)])
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 14 })
              .onClick(() => { this.openDanmakuAdminSheet(); })
            }
          }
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

  private danmakuSummarySubtitle(): string {
    const cfg = this.danmakuConfigSummary;
    if (!cfg) {
      return '配置兼容 DandanPlay 协议的第三方弹幕服务地址与缓存策略';
    }
    if (cfg.enabled && cfg.apiBaseUrl.length > 0) {
      return `已启用 · ${cfg.apiBaseUrl} · 缓存 ${cfg.cacheStats.fileCount} 集`;
    }
    if (cfg.enabled) {
      return '已启用（尚未填写上游地址）';
    }
    return '未启用 · 点击配置自定义弹幕服务与鉴权凭据';
  }

  /** 完整读取或保存成功后应用配置，单独刷新缓存统计不调用此方法以保留草稿。 */
  private applyDanmakuConfigToForm(cfg: MpDanmakuConfig): void {
    this.danmakuConfigSummary = cfg;
    this.dmEnabled = cfg.enabled;
    this.dmBaseUrl = cfg.apiBaseUrl;
    this.dmAuthMode = cfg.authMode || 'none';
    this.dmAppId = cfg.appId;
    this.dmAppSecret = '';
    this.dmHasAppSecret = cfg.hasAppSecret;
    this.dmClearAppSecret = false;
    this.dmTokenHeader = cfg.tokenHeader || 'Authorization';
    this.dmTokenPrefix = cfg.tokenPrefix;
    this.dmTokenValue = '';
    this.dmHasToken = cfg.hasToken;
    this.dmClearToken = false;
    this.dmWithRelated = cfg.withRelated;
    this.dmChConvert = cfg.chConvert;
    this.dmCacheTtl = String(cfg.cacheTtlHours);
    this.dmCacheMaxMb = String(cfg.cacheMaxMb);
    this.dmTimeoutSec = String(cfg.timeoutSeconds);
    this.dmUseProxy = cfg.useProxy;
    this.dmVerifyTls = cfg.verifyTls;
    this.dmCacheFiles = cfg.cacheStats.fileCount;
    this.dmCacheBytes = cfg.cacheStats.totalBytes;
    this.dmCacheMaxStat = cfg.cacheStats.maxMb;
  }

  private buildDanmakuConfigPayload(): string {
    const payload: Record<string, Object> = {};
    payload['enabled'] = this.dmEnabled;
    payload['api_base_url'] = this.dmBaseUrl.trim();
    payload['auth_mode'] = this.dmAuthMode;
    payload['app_id'] = this.dmAppId.trim();
    if (this.dmAppSecret.length > 0) {
      payload['app_secret'] = this.dmAppSecret;
    }
    if (this.dmClearAppSecret) {
      payload['clear_app_secret'] = true;
    }
    payload['token_header'] = this.dmTokenHeader.trim() || 'Authorization';
    payload['token_prefix'] = this.dmTokenPrefix;
    if (this.dmTokenValue.length > 0) {
      payload['token'] = this.dmTokenValue;
    }
    if (this.dmClearToken) {
      payload['clear_token'] = true;
    }
    payload['with_related'] = this.dmWithRelated;
    payload['ch_convert'] = this.dmChConvert;
    const ttl = Math.min(720, Math.max(1, parseInt(this.dmCacheTtl, 10) || 24));
    const maxMb = Math.min(4096, Math.max(32, parseInt(this.dmCacheMaxMb, 10) || 512));
    const timeout = Math.min(30, Math.max(3, parseInt(this.dmTimeoutSec, 10) || 10));
    payload['cache_ttl_hours'] = ttl;
    payload['cache_max_mb'] = maxMb;
    payload['timeout_seconds'] = timeout;
    payload['use_proxy'] = this.dmUseProxy;
    payload['verify_tls'] = this.dmVerifyTls;
    return JSON.stringify(payload);
  }

  /** 本次完整读取后才开放弹幕表单，错误或旧响应不能沿用以前的保存资格。 */
  private openDanmakuAdminSheet(): void {
    const sequence = ++this.dmLoadSeq;
    this.dmFeedback = '';
    this.dmFeedbackErr = false;
    this.dmLoading = true;
    this.dmLoaded = false;
    this.dmBusy = false;
    this.showDanmakuAdminSheet = true;
    MoviePilotRepository.shared().fetchDanmakuConfig().then((cfg: MpDanmakuConfig) => {
      if (sequence !== this.dmLoadSeq || !this.showDanmakuAdminSheet) { return; }
      this.applyDanmakuConfigToForm(cfg);
      this.dmLoaded = true;
      this.dmLoading = false;
    }).catch((err: Error) => {
      if (sequence !== this.dmLoadSeq || !this.showDanmakuAdminSheet) { return; }
      this.dmLoading = false;
      this.dmFeedbackErr = true;
      this.dmFeedback = err.message || '读取弹幕服务配置失败';
    });
  }

  /** 清空缓存后只更新缓存统计，保留未保存表单与密钥输入并忽略旧弹层的回读。 */
  private async clearDanmakuCacheNow(): Promise<void> {
    if (this.dmBusy || !this.dmLoaded || !this.showDanmakuAdminSheet) { return; }
    const sequence = this.dmLoadSeq;
    this.dmBusy = true;
    this.dmFeedback = '';
    try {
      const repo = MoviePilotRepository.shared();
      const result = await repo.clearDanmakuCache();
      if (sequence !== this.dmLoadSeq || !this.showDanmakuAdminSheet) { return; }
      this.dmCacheFiles = 0;
      this.dmCacheBytes = 0;
      this.dmFeedbackErr = false;
      this.dmFeedback = `已清理 ${result.removedFiles} 集缓存文件`;
      try {
        const current = await repo.fetchDanmakuConfig();
        if (sequence !== this.dmLoadSeq || !this.showDanmakuAdminSheet) { return; }
        this.danmakuConfigSummary = current;
        this.dmCacheFiles = current.cacheStats.fileCount;
        this.dmCacheBytes = current.cacheStats.totalBytes;
        this.dmCacheMaxStat = current.cacheStats.maxMb;
      } catch {
        // 缓存清理已确认成功，统计回读失败不覆盖用户草稿。
      }
    } catch (error) {
      if (sequence !== this.dmLoadSeq || !this.showDanmakuAdminSheet) { return; }
      this.dmFeedbackErr = true;
      this.dmFeedback = (error as Error).message || '清空缓存失败';
    } finally {
      if (sequence === this.dmLoadSeq) { this.dmBusy = false; }
    }
  }

  @Builder
  private danmakuAdminSheetBuilder() {
    Column({ space: 14 }) {
      HarmonySheetHeader({
        title: '弹幕服务配置',
        cancelText: '关闭',
        onCancel: () => { this.dmLoadSeq++; this.showDanmakuAdminSheet = false; }
      })
      Scroll() {
        Column({ space: 12 }) {
          Text('仅管理员可配置。MoviePilot 不内置默认弹幕接口，请填写您自建或经授权的 DandanPlay 协议兼容弹幕服务地址。')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')

          if (this.dmLoading) {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color(this.accentHex)
              Text('正在加载服务端弹幕配置…').fontSize(14).fontColor(mpSecondaryText(this.isDark))
            }.width('100%').padding({ top: 12, bottom: 12 })
          } else if (!this.dmLoaded) {
            Text(this.dmFeedback).fontSize(13).fontColor('#E84855')
            NativeAdaptivePill({ title: '重新加载', onTap: () => { this.openDanmakuAdminSheet(); } })
          } else {
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormToggleRow({
                  label: '启用弹幕服务',
                  subtitle: '关闭后播放器不显示弹幕按钮，也不发起上游请求',
                  checked: this.dmEnabled,
                  onChange: (v: boolean) => { this.dmEnabled = v; }
                })
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '弹幕服务地址',
                  value: this.dmBaseUrl,
                  placeholder: 'https://danmaku.example.com',
                  onChange: (v: string) => { this.dmBaseUrl = v; }
                })
                HarmonyFormDivider()
                Column({ space: 8 }) {
                  Text('鉴权方式').fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  HarmonySegmentedSwitch({
                    options: ['无鉴权', '弹弹play 签名', '请求头 Token'],
                    selectedIndex: this.dmAuthMode === 'dandanplay_v2' ? 1 : (this.dmAuthMode === 'header_token' ? 2 : 0),
                    onSelect: (idx: number) => {
                      this.dmAuthMode = idx === 1 ? 'dandanplay_v2' : (idx === 2 ? 'header_token' : 'none');
                    }
                  })
                }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 })

                if (this.dmAuthMode === 'dandanplay_v2') {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: 'AppId',
                    value: this.dmAppId,
                    placeholder: '输入 AppId',
                    onChange: (v: string) => { this.dmAppId = v; }
                  })
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: 'AppSecret',
                    value: this.dmAppSecret,
                    placeholder: this.dmHasAppSecret && !this.dmClearAppSecret ? '已加密保存，留空不变' : '输入 AppSecret',
                    isPassword: true,
                    onChange: (v: string) => {
                      this.dmAppSecret = v;
                      if (v.length > 0) { this.dmClearAppSecret = false; }
                    }
                  })
                  if (this.dmHasAppSecret) {
                    HarmonyFormDivider()
                    Row() {
                      Text(this.dmClearAppSecret ? '保存后将清除已存储密钥' : '服务端已加密保存 AppSecret')
                        .fontSize(12).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                      Text(this.dmClearAppSecret ? '撤销清除' : '清除密钥')
                        .fontSize(12).fontColor('#E84855')
                        .onClick(() => { this.dmClearAppSecret = !this.dmClearAppSecret; })
                    }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 10 })
                  }
                } else if (this.dmAuthMode === 'header_token') {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '请求头名称',
                    value: this.dmTokenHeader,
                    placeholder: 'Authorization',
                    onChange: (v: string) => { this.dmTokenHeader = v; }
                  })
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '前缀',
                    value: this.dmTokenPrefix,
                    placeholder: 'Bearer （可留空）',
                    onChange: (v: string) => { this.dmTokenPrefix = v; }
                  })
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: 'Token 密钥',
                    value: this.dmTokenValue,
                    placeholder: this.dmHasToken && !this.dmClearToken ? '已加密保存，留空不变' : '输入 Token 密钥',
                    isPassword: true,
                    onChange: (v: string) => {
                      this.dmTokenValue = v;
                      if (v.length > 0) { this.dmClearToken = false; }
                    }
                  })
                  if (this.dmHasToken) {
                    HarmonyFormDivider()
                    Row() {
                      Text(this.dmClearToken ? '保存后将清除已存储 Token' : '服务端已加密保存 Token')
                        .fontSize(12).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                      Text(this.dmClearToken ? '撤销清除' : '清除密钥')
                        .fontSize(12).fontColor('#E84855')
                        .onClick(() => { this.dmClearToken = !this.dmClearToken; })
                    }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 10 })
                  }
                }
              }.width('100%')
            }

            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                HarmonyFormToggleRow({
                  label: '聚合第三方关联弹幕',
                  subtitle: '拉取弹幕时附加 withRelated=true',
                  checked: this.dmWithRelated,
                  onChange: (v: boolean) => { this.dmWithRelated = v; }
                })
                HarmonyFormDivider()
                Column({ space: 8 }) {
                  Text('简繁转换').fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  HarmonySegmentedSwitch({
                    options: ['原文', '简体中文', '繁体中文'],
                    selectedIndex: this.dmChConvert === 0 ? 0 : (this.dmChConvert === 2 ? 2 : 1),
                    onSelect: (idx: number) => { this.dmChConvert = idx; }
                  })
                }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 })
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '缓存时长（小时）',
                  value: this.dmCacheTtl,
                  placeholder: '24',
                  inputType: InputType.Number,
                  onChange: (v: string) => { this.dmCacheTtl = v; }
                })
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '缓存上限（MB）',
                  value: this.dmCacheMaxMb,
                  placeholder: '200',
                  inputType: InputType.Number,
                  onChange: (v: string) => { this.dmCacheMaxMb = v; }
                })
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '请求超时（秒）',
                  value: this.dmTimeoutSec,
                  placeholder: '15',
                  inputType: InputType.Number,
                  onChange: (v: string) => { this.dmTimeoutSec = v; }
                })
                HarmonyFormDivider()
                HarmonyFormToggleRow({
                  label: '经系统代理访问上游',
                  checked: this.dmUseProxy,
                  onChange: (v: boolean) => { this.dmUseProxy = v; }
                })
                HarmonyFormDivider()
                HarmonyFormToggleRow({
                  label: '严格校验 TLS 证书',
                  checked: this.dmVerifyTls,
                  onChange: (v: boolean) => { this.dmVerifyTls = v; }
                })

                Divider().color(HarmonyThemeColors.divider(this.isDark))

                Row() {
                  Column({ space: 2 }) {
                    Text('服务端弹幕缓存').fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                    Text(`已缓存 ${this.dmCacheFiles} 集 · ${formatByteSize(this.dmCacheBytes)} / ${this.dmCacheMaxStat} MB`)
                      .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                  Text('清空缓存')
                    .fontSize(12).fontWeight(FontWeight.Bold).fontColor('#E84855')
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(12)
                    .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                    .onClick(() => {
                      this.clearDanmakuCacheNow();
                    })
                }.width('100%')
              }.width('100%')
            }

            if (this.dmFeedback.length > 0) {
              Text(this.dmFeedback)
                .fontSize(12)
                .fontColor(this.dmFeedbackErr ? '#E84855' : '#34C759')
                .width('100%')
            }

            Row({ space: 10 }) {
              Button('测试连接')
                .layoutWeight(1)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .fontColor(this.accentHex)
                .enabled(!this.dmBusy && this.dmBaseUrl.trim().length > 0)
                .onClick(() => {
                  if (this.dmBusy) { return; }
                  this.dmBusy = true;
                  this.dmFeedback = '';
                  MoviePilotRepository.shared().testDanmakuConfig(this.buildDanmakuConfigPayload())
                    .then((res: MpDanmakuConfigTestResult) => {
                      this.dmBusy = false;
                      this.dmFeedbackErr = !res.ok;
                      this.dmFeedback = res.ok ? `连接成功（${res.latencyMs}ms）` : (res.message || '连接测试失败');
                    }).catch((err: Error) => {
                      this.dmBusy = false;
                      this.dmFeedbackErr = true;
                      this.dmFeedback = err.message || '测试连接失败';
                    });
                })

              Button(this.dmBusy ? '处理中…' : '保存配置')
                .layoutWeight(1)
                .backgroundColor(this.accentHex)
                .fontColor(Color.White)
                .enabled(!this.dmBusy && this.dmLoaded)
                .onClick(() => {
                  if (this.dmBusy || !this.dmLoaded) { return; }
                  this.dmBusy = true;
                  this.dmFeedback = '';
                  MoviePilotRepository.shared().updateDanmakuConfig(this.buildDanmakuConfigPayload())
                    .then((saved: MpDanmakuConfig) => {
                      this.dmBusy = false;
                      this.applyDanmakuConfigToForm(saved);
                      this.dmFeedbackErr = false;
                      this.dmFeedback = '弹幕服务配置已保存';
                    }).catch((err: Error) => {
                      this.dmBusy = false;
                      this.dmFeedbackErr = true;
                      this.dmFeedback = err.message || '保存配置失败';
                    });
                })
            }.width('100%')
          }
        }
        .width('100%')
        .padding({ bottom: 24 })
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

  private openPlaybackSettingsSheet(): void {
    this.bindingsNotice = '';
    this.showPlaybackSheet = true;
    this.loadMediaServerBindings();
    if (this.isSuperuser) {
      MoviePilotRepository.shared().fetchDanmakuConfig().then((cfg: MpDanmakuConfig) => {
        this.danmakuConfigSummary = cfg;
      }).catch(() => {});
    }
  }

  /** 打开独立的个人媒体服务器账号绑定半模态面板（所有登录用户均可用）。 */
  private openMediaServerBindingsSheet(): void {
    this.bindingsNotice = '';
    this.showMediaServerBindingsSheet = true;
    this.loadMediaServerBindings();
  }

  private mediaServerBindingsSummaryText(): string {
    const boundCount = this.mediaServerBindings.filter((b: MpMediaServerAccountBinding) => b.bound).length;
    if (boundCount > 0) {
      return `已绑定 ${boundCount} 个账号`;
    }
    return 'Emby · Jellyfin · Plex 个人同步';
  }

  private loadMediaServerBindings(): void {
    this.loadingBindings = true;
    MoviePilotRepository.shared().fetchMediaServerAccountBindings().then((list: MpMediaServerAccountBinding[]) => {
      this.mediaServerBindings = list;
      this.loadingBindings = false;
      this.refreshingBindings = false;
    }).catch(() => {
      this.loadingBindings = false;
      this.refreshingBindings = false;
    });
  }

  private bindingStatusLabel(item: MpMediaServerAccountBinding): string {
    if (item.status === 'invalid') { return '凭据已失效'; }
    if (item.syncMode === 'session') { return '实时会话同步'; }
    if (item.syncMode === 'userdata') { return '仅进度同步'; }
    if (item.syncMode === 'scrobble') { return '音乐记录'; }
    return '暂不支持';
  }

  private bindingStatusTint(item: MpMediaServerAccountBinding): string {
    if (item.status === 'invalid') { return '#E84855'; }
    if (item.syncMode === 'session') { return '#34C759'; }
    if (item.syncMode === 'userdata') { return '#FF9500'; }
    if (item.syncMode === 'scrobble') { return this.accentHex; }
    return '#8E98A8';
  }

  private bindingSubtitle(item: MpMediaServerAccountBinding): string {
    const typeName = (item.serverType || '').toUpperCase();
    if (item.status === 'invalid') {
      return `${typeName} · 令牌已失效，请重新绑定以恢复实时播放会话`;
    }
    if (item.bound && item.remoteUsername.length > 0) {
      return `${typeName} · 已绑定账号 ${item.remoteUsername}`;
    }
    if (item.status === 'builtin') {
      return `${typeName} · 已内置启用同步，无需单独绑定`;
    }
    if (item.supportsBinding) {
      return item.syncMode === 'session'
        ? `${typeName} · 当前走服务端共享身份，绑定个人账号可归属本人`
        : `${typeName} · 绑定个人账号后升级为实时「正在播放」会话`;
    }
    return `${typeName} · 当前媒体服务器不支持播放进度回写`;
  }

  private openMediaServerBindSheet(item: MpMediaServerAccountBinding): void {
    this.bindTargetServer = item.server;
    this.bindTargetServerType = item.serverType;
    this.bindAuthMode = 0;
    this.bindUsername = item.remoteUsername || '';
    this.bindPassword = '';
    this.bindPlexToken = '';
    this.bindError = '';
    this.bindSubmitting = false;
    this.showAccountBindSheet = true;
  }

  private confirmUnbindMediaServer(server: string): void {
    this.getUIContext().showAlertDialog({
      title: `解除 ${server} 绑定？`,
      message: '解绑后将清除已保存的个人同步令牌，恢复为服务器默认进度同步模式。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '确认解绑',
        fontColor: '#E84855',
        action: () => {
          MoviePilotRepository.shared().unbindMediaServerAccount(server).then((res) => {
            this.bindingsNotice = res.message;
            this.loadMediaServerBindings();
          }).catch(() => {});
        }
      }
    });
  }

  private submitMediaServerBind(): void {
    if (this.bindSubmitting) { return; }
    const isPlex = this.bindTargetServerType.toLowerCase() === 'plex';
    const isPlexToken = isPlex && this.bindAuthMode === 1;
    const submittedUser = this.bindUsername.trim();
    const submittedPass = this.bindPassword;
    const submittedTok = this.bindPlexToken.trim();
    if (isPlexToken && submittedTok.length === 0) {
      this.bindError = '请粘贴您的 Plex 访问令牌（X-Plex-Token）';
      return;
    }
    if (!isPlexToken && submittedUser.length === 0) {
      this.bindError = '请填写媒体服务器用户名';
      return;
    }
    if (isPlex && !isPlexToken && submittedPass.length === 0) {
      this.bindError = '请填写媒体服务器用户名和密码';
      return;
    }
    this.bindSubmitting = true;
    this.bindError = '';
    MoviePilotRepository.shared().bindMediaServerAccount(
      this.bindTargetServer,
      isPlexToken ? '' : submittedUser,
      isPlexToken ? '' : submittedPass,
      isPlexToken ? submittedTok : ''
    ).then((res) => {
      this.bindPassword = '';
      this.bindPlexToken = '';
      this.bindSubmitting = false;
      if (res.success) {
        this.showAccountBindSheet = false;
        this.bindingsNotice = `已绑定 ${this.bindTargetServer}，实时会话同步已启用`;
        this.loadMediaServerBindings();
      } else {
        this.bindError = res.message || '绑定失败，请核对凭据';
      }
    }).catch(() => {
      this.bindPassword = '';
      this.bindPlexToken = '';
      this.bindSubmitting = false;
      this.bindError = '网络异常，请稍后重试';
    });
  }

  @Builder
  accountBindSheetBuilder() {
    Column({ space: 14 }) {
      HarmonySheetHeader({
        title: `绑定 ${this.bindTargetServer}`,
        cancelText: '取消',
        actionText: this.bindSubmitting ? '验证中' : '绑定',
        actionEnabled: !this.bindSubmitting,
        onCancel: () => {
          this.bindPassword = '';
          this.bindPlexToken = '';
          this.showAccountBindSheet = false;
        },
        onAction: () => { this.submitMediaServerBind(); }
      })
      Scroll() {
        Column({ space: 14 }) {
          if (this.bindTargetServerType.toLowerCase() === 'plex') {
            HarmonySegmentedSwitch({
              options: ['账号密码', 'Plex Token'],
              selectedIndex: this.bindAuthMode,
              onSelect: (idx: number) => {
                this.bindAuthMode = idx;
                this.bindError = '';
              }
            })
          }

          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              if (this.bindTargetServerType.toLowerCase() === 'plex' && this.bindAuthMode === 1) {
                HarmonyFormInputRow({
                  label: 'X-Plex-Token',
                  value: this.bindPlexToken,
                  placeholder: '粘贴个人 Plex 访问令牌',
                  isPassword: true,
                  onChange: (v: string) => { this.bindPlexToken = v; }
                })
              } else {
                HarmonyFormInputRow({
                  label: '服务器用户名',
                  value: this.bindUsername,
                  placeholder: '输入媒体服务器账号',
                  onChange: (v: string) => { this.bindUsername = v; }
                })
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '服务器密码',
                  value: this.bindPassword,
                  placeholder: '输入媒体服务器密码',
                  isPassword: true,
                  onChange: (v: string) => { this.bindPassword = v; }
                })
              }
            }.width('100%')
          }

          if (this.bindError.length > 0) {
            Text(this.bindError)
              .fontSize(12)
              .fontColor('#E84855')
              .width('100%')
          }

          Text(
            (this.bindTargetServerType.toLowerCase() === 'plex' && this.bindAuthMode === 1)
              ? '开启两步验证（2FA）的 Plex 账号请直接粘贴 X-Plex-Token 完成绑定。'
              : `账号密码仅提交给 MoviePilot 后台向 ${this.bindTargetServer} 一次性换取加密个人令牌，不会在设备或服务端明文保留密码。`
          )
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')
        }.width('100%').padding({ bottom: 20 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  @Builder
  mediaServerBindingsSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '绑定媒体服务器账号',
        cancelText: '关闭',
        actionText: '',
        onCancel: () => { this.showMediaServerBindingsSheet = false; }
      })

      Refresh({ refreshing: $$this.refreshingBindings }) {
      Scroll() {
        Column({ space: 12 }) {
          if (this.bindingsNotice.length > 0) {
            Text(this.bindingsNotice)
              .fontSize(12)
              .fontColor(this.accentHex)
              .width('100%')
          }

          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            if (this.loadingBindings && this.mediaServerBindings.length === 0) {
              Row({ space: 8 }) {
                LoadingProgress().width(18).height(18).color(this.accentHex)
                Text('正在加载媒体服务器同步状态…').fontSize(14).fontColor(mpSecondaryText(this.isDark))
              }.width('100%').padding(16)
            } else if (this.mediaServerBindings.length === 0) {
              Text('暂无已启用的媒体服务器')
                .fontSize(14)
                .fontColor(mpSecondaryText(this.isDark))
                .width('100%')
                .padding(16)
            } else {
              Column() {
                ForEach(this.mediaServerBindings.filter((item: MpMediaServerAccountBinding) => this.musicEnabled || item.serverType.toLowerCase() !== 'navidrome'), (binding: MpMediaServerAccountBinding, idx: number) => {
                  Column() {
                    if (idx > 0) {
                      Divider().color(HarmonyThemeColors.divider(this.isDark)).margin({ left: 16, right: 16 })
                    }
                    Row({ space: 10 }) {
                      HarmonyEntityLogo({
                        kind: 'mediaserver',
                        value: binding.serverType || binding.server,
                        logoSize: 34,
                        cornerRadius: 10
                      })
                      Column({ space: 4 }) {
                        Row({ space: 6 }) {
                          Text(binding.server)
                            .fontSize(15)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(mpPrimaryText(this.isDark))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          NativeAdaptiveBadge({
                            text: this.bindingStatusLabel(binding),
                            tintHex: this.bindingStatusTint(binding)
                          })
                        }.alignItems(VerticalAlign.Center)
                        Text(this.bindingSubtitle(binding))
                          .fontSize(12)
                          .fontColor(mpSecondaryText(this.isDark))
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }.alignItems(HorizontalAlign.Start).layoutWeight(1)

                      if (binding.supportsBinding) {
                        Row({ space: 6 }) {
                          if (binding.bound) {
                            Text('解绑')
                              .fontSize(12)
                              .fontWeight(FontWeight.Medium)
                              .fontColor('#E84855')
                              .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                              .onClick(() => { this.confirmUnbindMediaServer(binding.server); })
                          }
                          Text((binding.bound || binding.status === 'invalid') ? '重绑' : '绑定')
                            .fontSize(12)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(this.accentHex)
                            .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                            .borderRadius(14)
                            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                            .onClick(() => { this.openMediaServerBindSheet(binding); })
                        }
                      }
                    }
                    .width('100%')
                    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                  }
                }, (b: MpMediaServerAccountBinding, idx: number) => `ms_hub_bind_${idx}_${b.server}_${b.status}_${b.bound}_${b.remoteUsername}`)
              }.width('100%')
            }
          }

          Text('绑定 Emby、Jellyfin 或 Plex 个人账号后，播放进度将实时显示在媒体服务器「正在播放」仪表盘中；密码仅用于一次性换取加密令牌，绝不保存在本地。')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
            .width('100%')
        }.width('100%').padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).width('100%').height('100%')
      }
      .onRefreshing(() => { this.loadMediaServerBindings(); })
      .layoutWeight(1)
    }
    .padding(20)
    .width('100%')
    .height('100%')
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
        NativeAdaptiveBadge({ text: medal.category, tintHex: this.accentHex })
        NativeAdaptiveBadge({
          text: medal.earned ? '已解锁' : '待解锁',
          tintHex: medal.earned ? '#34C759' : '#9AA4B2'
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
                  Row().width('100%').height(6).borderRadius(3)
                    .backgroundColor((medal.earned && step <= medal.tier) ? '#F5C451' : HarmonyThemeColors.chipFill(this.isDark))
                  Text(`T${step}`).fontSize(10)
                    .fontWeight((medal.earned && step === medal.tier) ? FontWeight.Bold : FontWeight.Normal)
                    .fontColor((medal.earned && step <= medal.tier) ? '#F5C451' : mpSecondaryText(this.isDark))
                }.layoutWeight(1).alignItems(HorizontalAlign.Center)
              }, (step: number) => `st_tier_${step}`)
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
              Text(`• ${fact}`).fontSize(12).fontColor(this.accentHex).width('100%')
            }, (fact: string, fIdx: number) => `mf_${fIdx}_${fact}`)
          }
        }.alignItems(HorizontalAlign.Start)
      }

      Button((medal.worn || this.community.wornMedalId === medal.id) ? '取消佩戴' : '佩戴勋章')
        .width('100%').height(44).borderRadius(22)
        .backgroundColor((medal.worn || this.community.wornMedalId === medal.id) ? HarmonyThemeColors.chipFill(this.isDark) : this.accentHex)
        .fontColor((medal.worn || this.community.wornMedalId === medal.id) ? mpPrimaryText(this.isDark) : Color.White)
        .fontWeight(FontWeight.Bold)
        .enabled(!this.medalBusy && Boolean(medal.earned))
        .opacity(medal.earned ? 1 : 0.45)
        .onClick(async () => {
          const isWorn = medal.worn || this.community.wornMedalId === medal.id;
          this.medalBusy = true;
          const ok = await MoviePilotRepository.shared().wearCommunityMedal(isWorn ? '' : medal.id);
          if (ok) {
            this.community = await MoviePilotRepository.shared().fetchCommunityMedals();
            this.medalNotice = isWorn ? `已取消佩戴「${medal.title}」` : `已佩戴「${medal.title}」`;
          } else {
            this.medalNotice = '更新佩戴状态失败，请确认已绑定 GitHub 社区账号';
          }
          this.medalBusy = false;
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  private async refreshMedalsSheet(): Promise<void> {
    this.medalBusy = true;
    try {
      this.community = await MoviePilotRepository.shared().refreshCommunityMedals();
      this.medalNotice = '已同步最新社区勋章解锁状态';
    } finally {
      this.medalBusy = false;
    }
  }

  @Builder
  medalsSheetBuilder() {
    Column({ space: 10 }) {
      HarmonySheetHeader({
        title: (this.loadingSummary && this.community.medals.length === 0)
          ? '社区勋章'
          : `社区勋章 (${this.community.earnedCount}/${this.community.totalCount})`,
        cancelText: '关闭',
        actionText: '',
        onCancel: () => { this.showMedalsSheet = false; }
      })

      if (this.medalNotice.length > 0) {
        Text(this.medalNotice).fontSize(12).fontColor('#34C759').width('100%')
      }

      if (this.loadingSummary && this.community.medals.length === 0) {
        HarmonyCardGridSkeleton({
          variant: 'service',
          singleColumn: true,
          count: 3,
          horizontalPadding: 0,
          bottomPadding: 8
        })
      } else if (this.community.medals.length > 0) {
        if (this.isMedalShortLandscape()) {
          Row({ space: 18 }) {
            Scroll() {
              Column() {
                CommunityMedal3DComponent({
                  medalId: this.community.medals[this.activeMedalIdx].id,
                  frontAsset: this.community.medals[this.activeMedalIdx].frontAsset,
                  backAsset: this.community.medals[this.activeMedalIdx].backAsset,
                  title: this.community.medals[this.activeMedalIdx].title,
                  subtitle: this.community.medals[this.activeMedalIdx].subtitle,
                  ownerName: this.community.githubLogin,
                  earnedDate: this.community.medals[this.activeMedalIdx].earnedDate,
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
                Scroll() {
                  Row({ space: 8 }) {
                    ForEach(this.community.medals, (m: MpCommunityMedal, idx: number) => {
                      Row({ space: 6 }) {
                        MedalRawfileImage({ assetName: m.badgeAsset, imgSize: 20, imgOpacity: m.earned ? 1 : 0.35, showSoftDropShadow: false })
                        Text(m.title).fontSize(12)
                          .fontWeight(this.activeMedalIdx === idx ? FontWeight.Bold : FontWeight.Medium)
                          .fontColor(this.activeMedalIdx === idx ? Color.White : mpPrimaryText(this.isDark))
                      }
                      .padding({ left: 8, right: 12, top: 5, bottom: 5 })
                      .borderRadius(16)
                      .backgroundColor(this.activeMedalIdx === idx ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
                      .onClick(() => { this.activeMedalIdx = idx; this.medalNotice = ''; })
                    }, (m: MpCommunityMedal) => m.id)
                  }
                }
                .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
                .scrollBar(BarState.Off)
                .width('100%')

                this.medalDetailActionBodyBuilder(this.community.medals[this.activeMedalIdx])
              }
              .width('100%')
              .padding({ bottom: 20 })
            }
            .align(Alignment.Top)
            .scrollBar(BarState.Off)
            .width('100%')
            .height('100%')
            }
            .onRefreshing(() => { this.refreshMedalsSheet(); })
            .layoutWeight(1)
            .height('100%')
          }
          .width('100%')
          .layoutWeight(1)
        } else {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.community.medals, (m: MpCommunityMedal, idx: number) => {
                Row({ space: 6 }) {
                  MedalRawfileImage({ assetName: m.badgeAsset, imgSize: 20, imgOpacity: m.earned ? 1 : 0.35, showSoftDropShadow: false })
                  Text(m.title).fontSize(12)
                    .fontWeight(this.activeMedalIdx === idx ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.activeMedalIdx === idx ? Color.White : mpPrimaryText(this.isDark))
                }
                .padding({ left: 8, right: 12, top: 5, bottom: 5 })
                .borderRadius(16)
                .backgroundColor(this.activeMedalIdx === idx ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
                .onClick(() => { this.activeMedalIdx = idx; this.medalNotice = ''; })
              }, (m: MpCommunityMedal) => m.id)
            }
          }.scrollable(ScrollDirection.Horizontal).align(Alignment.Start).scrollBar(BarState.Off).width('100%')

          Refresh({ refreshing: $$this.medalBusy }) {
          Scroll() {
            Column({ space: 14 }) {
              CommunityMedal3DComponent({
                medalId: this.community.medals[this.activeMedalIdx].id,
                frontAsset: this.community.medals[this.activeMedalIdx].frontAsset,
                backAsset: this.community.medals[this.activeMedalIdx].backAsset,
                title: this.community.medals[this.activeMedalIdx].title,
                subtitle: this.community.medals[this.activeMedalIdx].subtitle,
                ownerName: this.community.githubLogin,
                earnedDate: this.community.medals[this.activeMedalIdx].earnedDate,
                medalSize: 240
              })

              this.medalDetailActionBodyBuilder(this.community.medals[this.activeMedalIdx])
            }
            .alignItems(HorizontalAlign.Center)
            .padding({ bottom: 24 })
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .width('100%')
          .height('100%')
          }
          .onRefreshing(() => { this.refreshMedalsSheet(); })
          .layoutWeight(1)
          .width('100%')
        }
      }
    }.padding(20).width('100%').height('100%').alignItems(HorizontalAlign.Center)
  }

  /** 使用现有设置半模态承载独立的 GitHub 授权。 */
  @Builder
  private gitHubAuthorizationSheetBuilder() {
    GitHubAuthorizationSheet({
      isDark: this.isDark,
      owner: this.gitHubAuthorizationOwner,
      onClose: () => { this.showGitHubAuthorization = false; }
    })
  }

  @Builder
  private llmProviderMenuBuilder() {
    Menu() {
      ForEach(this.llmProviders, (item: LlmProviderInfo) => {
        MenuItem({ content: `${item.authStatus.connected ? `${item.name} · 已连接` : item.name}${this.sysDraft['LLM_PROVIDER'] === item.id ? ' ✓' : ''}` })
          .onClick(() => { this.selectLlmProvider(item); })
      }, (item: LlmProviderInfo) => item.id)
    }
  }

  @Builder
  private llmBaseUrlPresetMenuBuilder() {
    Menu() {
      ForEach(this.selectedLlmProvider()?.baseUrlPresets ?? [], (preset: LlmProviderUrlPreset) => {
        MenuItem({ content: `${preset.label} · ${preset.value}${this.sysDraft['LLM_BASE_URL_PRESET'] === preset.id ? ' ✓' : ''}` })
          .onClick(() => {
            this.setSystemValue('LLM_BASE_URL_PRESET', preset.id);
            this.setSystemValue('LLM_BASE_URL', preset.value);
          })
      }, (preset: LlmProviderUrlPreset) => preset.id || preset.value)
    }
  }

  @Builder
  private llmWebSearchMenuBuilder(row: SystemField) {
    Menu() {
      ForEach(row.options, (option: string, i: number) => {
        MenuItem({
          content: `${row.labels[i]}${option === 'builtin' && !modelSupportsBuiltinWebSearch(this.selectedLlmModel()) ? '（当前模型不支持）' : ''}${this.sysDraft[row.key] === option ? ' ✓' : ''}`
        })
          .enabled(option !== 'builtin' || modelSupportsBuiltinWebSearch(this.selectedLlmModel()))
          .onClick(() => { this.setSystemValue(row.key, option); })
      }, (option: string) => `web_search_${option}`)
    }
  }

  @Builder
  private agentPetMenuBuilder() {
    Menu() {
      MenuItem({ content: `内置机器人${!(this.sysDraft['AI_AGENT_PET'] ?? '').length ? ' ✓' : ''}` })
        .onClick(() => { this.setSystemValue('AI_AGENT_PET', ''); })
      ForEach(HarmonyAgentPetManager.shared().getDeclarations(), (pet: MpAgentPetDeclaration) => {
        MenuItem({ content: `${pet.name}${this.sysDraft['AI_AGENT_PET'] === pet.id ? ' ✓' : ''}` })
          .onClick(() => { this.setSystemValue('AI_AGENT_PET', pet.id); })
      }, (pet: MpAgentPetDeclaration) => pet.id)
    }
  }

  private agentPetLabel(): string {
    const id = this.sysDraft['AI_AGENT_PET'] ?? '';
    if (!id.length) { return '内置机器人'; }
    const decls = HarmonyAgentPetManager.shared().getDeclarations();
    for (let i = 0; i < decls.length; i++) {
      if (decls[i].id === id) { return decls[i].name; }
    }
    return id;
  }

  @Builder
  private llmAuthSheetBuilder() {
    LlmProviderAuthSheet({
      isDark: this.isDark,
      accentHex: this.accentHex,
      owner: this.llmOwner,
      providerId: (this.sysDraft['LLM_PROVIDER'] ?? '').trim(),
      providerName: this.selectedLlmProvider()?.name ?? (this.sysDraft['LLM_PROVIDER'] ?? '').trim(),
      initialSession: this.activeLlmAuthSession,
      onFinished: (status: string) => {
        this.loadLlmProviders(this.llmOwner, true);
        if (status === 'authorized') {
          this.loadLlmModels(true);
          this.sysEnvNotice = '提供商授权成功';
        }
      },
      onClose: () => {
        this.showLlmAuthSheet = false;
        this.activeLlmAuthSession = null;
      }
    })
  }

  @Builder
  private llmModelPickerSheetBuilder() {
    LlmModelPickerSheet({
      isDark: this.isDark,
      accentHex: this.accentHex,
      models: this.llmModels,
      selectedId: this.sysDraft['LLM_MODEL'] ?? '',
      isLoading: this.loadingLlmModels,
      canRefresh: canRefreshLlmModels(this.selectedLlmProvider(), this.sysDraft),
      onRefresh: () => { this.loadLlmModels(true); },
      onSelect: (modelId: string, model: LlmModelInfo | null) => {
        this.setSystemValue('LLM_MODEL', modelId);
        if (model && model.contextTokensK !== null && this.sysDraft['LLM_MAX_CONTEXT_TOKENS'] !== undefined) {
          this.setSystemValue('LLM_MAX_CONTEXT_TOKENS', String(model.contextTokensK));
        }
      },
      onClose: () => { this.showLlmModelPicker = false; }
    })
  }

  @Builder
  private agentMcpSheetBuilder() {
    AgentMcpSettingsSheet({
      isDark: this.isDark,
      accentHex: this.accentHex,
      owner: this.llmOwner,
      initialServers: this.agentMcpServers,
      onSaved: (servers: AgentMcpServerConfig[]) => {
        this.agentMcpServers = servers;
        this.sysEnvNotice = 'MCP 配置已保存';
      },
      onClose: () => { this.showAgentMcpSheet = false; }
    })
  }

  /** 高级配置按共享目录分组，并在单独的系统弹层内编辑。 */
  @Builder
  systemEnvSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.sysEnvScope === 'assistant' ? '智能助手' : '高级系统设置',
        cancelText: '关闭',
        actionText: this.sysEnvScope === 'assistant' && !this.isSuperuser ? '' : (this.sysEnvSaving ? '保存中' : '保存'),
        actionEnabled: !this.sysEnvSaving && !this.sysEnvLoading && this.sysEnvLoaded && this.systemChanged(),
        onCancel: () => { this.closeSystemEnvSheet(); },
        onAction: () => { this.saveSystemEnvSettings(); }
      })

      if (this.sysEnvNotice.length > 0) {
        Text(this.sysEnvNotice).fontSize(12).fontColor('#E84855').width('100%')
      }
      if ((this.sysEnvScope === 'advanced' || this.isSuperuser) && !this.sysEnvLoading && !this.sysEnvLoaded) {
        NativeAdaptivePill({
          title: '重新加载',
          onTap: () => { this.openScopedSystemEnvSheet(this.sysEnvScope); }
        })
      }

      Scroll() {
        Column({ space: 14 }) {
          if (this.sysEnvScope === 'assistant') {
            if (this.agentFloatingAvailable) {
              HarmonyFormSectionHeader({ title: '悬浮入口' })
              CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
                Row() {
                  Column({ space: 2 }) {
                    Text('显示悬浮智能助手').fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                    Text('在主界面展示可自由拖拽的智能助手悬浮入口').fontSize(12).fontColor(mpSecondaryText(this.isDark))
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.showAiMascot })
                    .selectedColor(this.accentHex)
                    .onChange((v: boolean) => {
                      if (!this.agentFloatingAvailable) { return; }
                      this.showAiMascot = v;
                      this.persistAppearanceToDisk();
                    })
                }.width('100%')
              }
            } else if (!this.isSuperuser) {
              CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
                Text('服务端当前未开启悬浮智能助手入口。').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
              }
            }
          }
          if (this.sysEnvLoading) {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color(this.accentHex)
              Text(this.sysEnvScope === 'assistant' ? '正在读取智能助手配置…' : '正在读取系统环境配置…')
                .fontSize(13).fontColor(mpSecondaryText(this.isDark))
            }.width('100%').padding({ top: 12, bottom: 12 })
          } else if (this.sysEnvLoaded) {
            ForEach(this.systemGroups(), (group: string) => {
              HarmonyFormSectionHeader({ title: group })
              CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
                Column() {
                  ForEach(this.systemRows(group), (row: SystemField, index: number) => {
                    if (index > 0) { HarmonyFormDivider() }
                    if (this.sysEnvScope === 'assistant' && row.key === 'LLM_PROVIDER' && this.llmProviders.length > 0) {
                      Row() {
                        HarmonyFormValueRow({
                          label: row.title,
                          value: this.selectedLlmProvider()?.name ?? (this.sysDraft[row.key] || '未选择'),
                          isPicker: true
                        })
                      }.width('100%').bindMenu(this.llmProviderMenuBuilder())
                      if (this.selectedLlmProvider() && this.selectedLlmProvider()!.oauthMethods.length > 0) {
                        HarmonyFormDivider()
                        Column({ space: 8 }) {
                          Row() {
                            Text('提供商授权').fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                            Text(this.selectedLlmProvider()!.authStatus.connected ?
                              `已连接：${this.selectedLlmProvider()!.authStatus.label || this.selectedLlmProvider()!.name}` : '未授权')
                              .fontSize(12)
                              .fontColor(this.selectedLlmProvider()!.authStatus.connected ? '#34C759' : mpSecondaryText(this.isDark))
                          }.width('100%')
                          if (this.selectedLlmProvider()!.description.length > 0) {
                            Text(this.selectedLlmProvider()!.description).fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                          }
                          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(6) } }) {
                            ForEach(this.selectedLlmProvider()!.oauthMethods, (method: LlmProviderAuthMethod) => {
                              Button(method.label)
                                .fontSize(12)
                                .backgroundColor(this.accentHex)
                                .enabled(!this.llmAuthBusy)
                                .onClick(() => { this.startLlmAuth(method.id); })
                            }, (method: LlmProviderAuthMethod) => method.id)
                            if (this.selectedLlmProvider()!.authStatus.connected) {
                              Button('断开授权')
                                .fontSize(12)
                                .backgroundColor(this.isDark ? '#2C2C2E' : '#E5E5EA')
                                .fontColor('#E84855')
                                .enabled(!this.llmAuthBusy)
                                .onClick(() => { this.confirmDisconnectLlmAuth(); })
                            }
                          }.width('100%')
                        }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 })
                      }
                    } else if (this.sysEnvScope === 'assistant' && row.key === 'LLM_BASE_URL') {
                      Column({ space: 6 }) {
                        if (this.selectedLlmProvider() && this.selectedLlmProvider()!.baseUrlPresets.length > 0) {
                          Row() {
                            Text('预设地址').fontSize(12).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                            Button('选择预设')
                              .fontSize(12)
                              .backgroundColor(this.isDark ? '#2C2C2E' : '#E5E5EA')
                              .fontColor(mpPrimaryText(this.isDark))
                              .bindMenu(this.llmBaseUrlPresetMenuBuilder())
                          }.width('100%').padding({ left: 16, right: 16, top: 8 })
                        }
                        HarmonyFormInputRow({
                          label: row.title,
                          value: this.sysDraft[row.key],
                          placeholder: this.selectedLlmProvider()?.defaultBaseUrl || '请输入 LLM API 基础 URL',
                          enabledInput: !this.sysEnvSaving,
                          onChange: (value: string) => {
                            this.setSystemValue(row.key, value);
                            const matched = matchingLlmPresetId(this.selectedLlmProvider(), value);
                            if (this.sysDraft['LLM_BASE_URL_PRESET'] !== undefined) {
                              this.setSystemValue('LLM_BASE_URL_PRESET', matched);
                            }
                          }
                        })
                      }.width('100%')
                    } else if (this.sysEnvScope === 'assistant' && row.key === 'LLM_MODEL') {
                      Column({ space: 4 }) {
                        HarmonyFormInputRow({
                          label: row.title,
                          value: this.sysDraft[row.key],
                          placeholder: '请输入或选择模型',
                          enabledInput: !this.sysEnvSaving,
                          onChange: (value: string) => { this.setSystemValue(row.key, value); }
                        })
                        Row({ space: 8 }) {
                          Button('选择模型')
                            .fontSize(12)
                            .backgroundColor(this.isDark ? '#2C2C2E' : '#E5E5EA')
                            .fontColor(mpPrimaryText(this.isDark))
                            .onClick(() => {
                              this.showLlmModelPicker = true;
                              if (this.llmModels.length === 0 && canRefreshLlmModels(this.selectedLlmProvider(), this.sysDraft)) {
                                this.loadLlmModels(false);
                              }
                            })
                          Button(this.loadingLlmModels ? '刷新中…' : '刷新模型')
                            .fontSize(12)
                            .backgroundColor(this.isDark ? '#2C2C2E' : '#E5E5EA')
                            .fontColor(mpPrimaryText(this.isDark))
                            .enabled(canRefreshLlmModels(this.selectedLlmProvider(), this.sysDraft) && !this.loadingLlmModels && !this.sysEnvSaving)
                            .onClick(() => { this.loadLlmModels(true); })
                        }.width('100%').padding({ left: 16, right: 16, bottom: 6 })
                        if (this.selectedLlmModel() && this.selectedLlmModel()!.contextTokensK !== null) {
                          Text(`已根据模型目录自动回填最大上下文为 ${this.selectedLlmModel()!.contextTokensK}K，来源：${this.selectedLlmModel()!.source || 'models.dev'}`)
                            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).width('100%')
                            .padding({ left: 16, right: 16, bottom: 6 })
                        }
                        if (this.llmModelsError.length > 0) {
                          Text(this.llmModelsError).fontSize(12).fontColor('#E84855').width('100%')
                            .padding({ left: 16, right: 16, bottom: 6 })
                        }
                      }.width('100%')
                    } else if (this.sysEnvScope === 'assistant' && row.key === 'LLM_API_KEY') {
                      Column({ space: 4 }) {
                        HarmonyFormInputRow({
                          label: this.selectedLlmProvider()?.apiKeyLabel || row.title,
                          value: this.sysDraft[row.key],
                          isPassword: true,
                          placeholder: '未设置',
                          enabledInput: !this.sysEnvSaving,
                          onChange: (value: string) => { this.setSystemValue(row.key, value); }
                        })
                        if (this.selectedLlmProvider() && this.selectedLlmProvider()!.apiKeyHint.length > 0) {
                          Text(this.selectedLlmProvider()!.apiKeyHint).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                            .width('100%').padding({ left: 16, right: 16, bottom: 6 })
                        }
                      }.width('100%')
                    } else if (this.sysEnvScope === 'assistant' && row.key === 'AI_AGENT_PET') {
                      Row() {
                        HarmonyFormValueRow({ label: '默认助手形象', value: this.agentPetLabel(), isPicker: true })
                      }.width('100%').bindMenu(this.agentPetMenuBuilder())
                    } else if (this.sysEnvScope === 'assistant' && row.key === 'LLM_WEB_SEARCH_MODE' && row.options.length > 0) {
                      Row() {
                        HarmonyFormValueRow({ label: row.title, value: this.systemOptionLabel(row), isPicker: true })
                      }.width('100%').bindMenu(this.llmWebSearchMenuBuilder(row))
                    } else if (row.kind === 'toggle') {
                      HarmonyFormToggleRow({ label: row.title, checked: this.sysDraft[row.key] === 'true',
                        onChange: (value: boolean) => { this.setSystemValue(row.key, String(value)); } })
                    } else if (row.options.length > 0) {
                      Row() {
                        HarmonyFormValueRow({
                          label: row.title,
                          value: this.systemOptionLabel(row),
                          isPicker: true
                        })
                      }.width('100%').bindMenu(this.systemOptionMenuBuilder(row))
                    } else if (this.isSystemMultilineField(row)) {
                      HarmonyFormMultilineRow({
                        label: row.title,
                        value: this.sysDraft[row.key],
                        placeholder: '未设置',
                        enabledInput: !this.sysEnvSaving,
                        onChange: (value: string) => { this.setSystemValue(row.key, value); }
                      })
                    } else {
                      HarmonyFormInputRow({
                        label: row.title,
                        value: this.sysDraft[row.key],
                        isPassword: row.kind === 'secret',
                        placeholder: '未设置',
                        inputType: row.kind === 'integer' ? InputType.Number : InputType.Normal,
                        enabledInput: !this.sysEnvSaving,
                        onChange: (value: string) => { this.setSystemValue(row.key, value); }
                      })
                    }
                  }, (row: SystemField) => row.key)
                  if (this.sysEnvScope === 'assistant' && group === '模型与音频' && this.sysDraft['AI_AGENT_ENABLE'] === 'true') {
                    HarmonyFormDivider()
                    Column({ space: 6 }) {
                      Row() {
                        Text('模型可用性测试').fontSize(15).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                        Button(this.testingLlm ? '测试中…' : '测试调用')
                          .fontSize(12)
                          .backgroundColor(this.isDark ? '#2C2C2E' : '#E5E5EA')
                          .fontColor(mpPrimaryText(this.isDark))
                          .enabled(canTestLlmSnapshot(buildLlmSnapshot(this.sysDraft), this.selectedLlmProvider()?.authStatus.connected === true) && !this.testingLlm && !this.sysEnvSaving)
                          .onClick(() => { this.testLlmConnection(); })
                      }.width('100%')
                      if (this.llmTestMessage.length > 0) {
                        Text(this.llmTestMessage)
                          .fontSize(12)
                          .fontColor(this.llmTestIsError ? '#E84855' : '#34C759')
                          .width('100%')
                      }
                    }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 })
                  }
                  if (this.sysEnvScope === 'assistant' && group === '智能助手' && this.sysDraft['AI_AGENT_ENABLE'] === 'true') {
                    HarmonyFormDivider()
                    Row() {
                      HarmonyFormValueRow({
                        label: '外部 MCP 工具',
                        value: this.loadingAgentMcp ? '读取中…' : `已配置 ${this.agentMcpServers.length} 个，启用 ${this.enabledMcpCount()} 个`,
                        isPicker: true
                      })
                    }.width('100%').onClick(() => { this.showAgentMcpSheet = true; })
                  }
                }.width('100%').enabled(!this.sysEnvSaving)
              }
            }, (group: string) => group)
          }
        }.width('100%').padding({ bottom: 24 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1).width('100%')
      Blank().width(0).height(0).bindSheet($$this.showLlmAuthSheet, this.llmAuthSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showLlmModelPicker, this.llmModelPickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAgentMcpSheet, this.agentMcpSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }.padding(20).width('100%').height('100%')
  }

  /** 读取设置首页当前实例的共享文案，保留名称、版本和数量等动态值。 */
  private settingsText(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  /** 展示原生设置首页和各设置入口。 */
  build() {
    Column() {
      NativeBackHeader({
        contentMaxWidth: 820,
        showBack: !this.rootTab,
        title: this.settingsText('设置'),
        onBack: () => this.onBack()
      })

      if (this.notice.length > 0) {
        Text(this.notice).fontSize(12).fontColor('#34C759').padding({ left: 16, right: 16, bottom: 4 }).width('100%')
      }

      Scroll() {
        Column() {
          Column({ space: 18 }) {
            // 1. 媒体链路（仅管理员）
            if (this.isSuperuser) {
              Text(this.settingsText('媒体链路')).fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
              CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
                Column() {
                  if (this.resourceSearchEnable) {
                    HarmonySettingsRow({
                      title: this.settingsText('订阅与搜索'),
                      sub: this.settingsText(this.subscribeMode === 'rss' ? 'RSS 刷新' : (this.subscribeMode === 'auto' ? '智能自动' : '自动爬虫')),
                      loadingSub: this.loadingSummary,
                      symbolName: 'sys.symbol.magnifyingglass',
                      onTap: () => { this.openSubscribeSearchSettings(); }
                    })
                    Divider().color(HarmonyThemeColors.divider(this.isDark))
                  }
                  HarmonySettingsRow({
                    title: this.settingsText('媒体数据源'),
                    sub: this.recognizeSource === 'douban' ? '豆瓣' : 'TMDB',
                    loadingSub: this.loadingSummary,
                    symbolName: 'sys.symbol.worldclock',
                    onTap: () => { this.openMediaSourcesSettings(); }
                  })
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                  if (this.resourceSearchEnable) {
                    HarmonySettingsRow({
                      title: this.settingsText('下载器'),
                      sub: this.settingsText('%d 个', this.downloaders.length),
                      loadingSub: this.loadingSummary,
                      symbolName: 'sys.symbol.arrow_down_circle',
                      onTap: () => { this.openDownloadersSheet(); }
                    })
                    Divider().color(HarmonyThemeColors.divider(this.isDark))
                  }
                  HarmonySettingsRow({
                    title: this.settingsText('媒体服务器'),
                    sub: this.settingsText('%d 个', this.visibleServers().length),
                    loadingSub: this.loadingSummary,
                    symbolName: 'sys.symbol.play_round_rectangle',
                    onTap: () => { this.showMediaServersSheet = true; }
                  })
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                  HarmonySettingsRow({
                    title: this.settingsText('整理与目录'),
                    sub: this.settingsText('%d 组映射', this.directories.length),
                    loadingSub: this.loadingSummary,
                    symbolName: 'sys.symbol.folder',
                    onTap: () => {
                      this.showDirectoriesSheet = true;
                      this.loadAdminStoragesAndUsages();
                    }
                  })
                }
              }
            }

            // 2. 消息通知
            Text(this.settingsText('消息通知'))
              .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
              Column() {
                HarmonySettingsRow({
                  title: this.settingsText('业务通知'),
                  sub: '',
                  symbolName: 'sys.symbol.bell',
                  onTap: () => { this.openBusinessNotificationSheet(); }
                })
                if (this.isSuperuser) {
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                  HarmonySettingsRow({
                    title: this.settingsText('通知渠道'),
                    sub: this.settingsText('%d 个渠道', this.channelCount),
                    loadingSub: this.loadingSummary,
                    symbolName: 'sys.symbol.message',
                    onTap: () => { this.openNotifications(); }
                  })
                }
              }
            }

            // 3. 通用偏好
            Text(this.settingsText('通用偏好'))
              .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
              Column() {
                if (MoviePilotRepository.shared().permissionState.permissions?.library === true) {
                HarmonySettingsRow({
                  title: this.settingsText('播放偏好'),
                  sub: PlaybackPreferencesStore.formatSettingsSummary(
                    this.playbackScaleMode, this.playbackDefaultSpeed, this.playbackAutoPip,
                    (label: string): string => this.settingsText(label)
                  ),
                  symbolName: 'sys.symbol.play_fill',
                  onTap: () => { this.openPlaybackSettingsSheet(); }
                })
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                }
                HarmonySettingsRow({
                  title: this.settingsText('主题与外观'),
                  sub: this.settingsText('%@ · %@', this.settingsText(HarmonyAppearanceStore.paletteById(this.paletteId).titleZh),
                    this.settingsText(this.dynamicLight ? HarmonyDynamicLight.materialLevelLabel() : '标准')),
                  symbolName: 'sys.symbol.paintbrush',
                  onTap: () => { this.showAppearanceSheet = true; }
                })
                if (this.canOpenAssistantSettings()) {
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                  HarmonySettingsRow({
                    title: this.settingsText('智能助手'),
                    sub: this.settingsText(this.isSuperuser ? '悬浮开关、模型与音频' : (this.showAiMascot ? '悬浮助手已开启' : '悬浮助手已关闭')),
                    symbolName: 'sys.symbol.message',
                    onTap: () => { this.openAssistantSettingsSheet(); }
                  })
                }
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                HarmonySettingsRow({
                  title: this.settingsText('小组件'),
                  sub: '',
                  symbolName: 'sys.symbol.square_grid_2x2',
                  onTap: () => { this.showWidgetBackgroundSheet = true; }
                })
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                HarmonySettingsRow({
                  title: this.settingsText('语言'),
                  sub: harmonyLocaleOption(this.locale).label,
                  symbolName: 'sys.symbol.worldclock',
                  onTap: () => { this.showLanguageSheet = true; }
                })
              }
            }

            // 4. 系统维护
            Text(this.settingsText('系统维护'))
              .fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
              Column() {
                if (this.isSuperuser) {
                  HarmonySettingsRow({
                    title: this.settingsText('高级设置'),
                    sub: this.settingsText('代理 · 性能与日志'),
                    symbolName: 'sys.symbol.slider_horizontal_2',
                    symbolTint: '#AF52DE',
                    onTap: () => { this.openSystemEnvSheet(); }
                  })
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                  HarmonySettingsRow({
                    title: this.settingsText('服务器更新'),
                    sub: this.serverUpdateSummaryText(),
                    symbolName: 'sys.symbol.arrow_down_circle',
                    symbolTint: this.accentHex,
                    onTap: () => { this.openServerUpdateSheet(); }
                  })
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                }
                HarmonySettingsRow({
                  title: this.settingsText('客户端更新'),
                  sub: this.clientInstallation.version.length > 0 ? 'v' + this.clientInstallation.version : '—',
                  symbolName: 'sys.symbol.arrow_down_circle',
                  symbolTint: this.accentHex,
                  onTap: () => {
                    this.showClientUpdateSheet = true;
                    this.clientReleaseOpenFailed = false;
                    this.checkClientUpdate();
                  }
                })
              }
            }

            // 5. 账号安全
            Text(this.settingsText('账号安全')).fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
            CinematicPanel({ panelPadding: 0, cornerRadius: 22 }) {
              Column() {
                HarmonySettingsRow({
                  title: this.settingsText('连接电视端'),
                  sub: this.settingsText('扫一扫免密授权 Apple TV / Android TV / 鸿蒙智慧屏'),
                  symbolName: 'sys.symbol.qrcode',
                  symbolTint: this.accentHex,
                  onTap: () => { this.showTvPairingSheet = true; }
                })
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                HarmonySettingsRow({
                  title: this.settingsText('通行密钥'),
                  sub: this.settingsText('管理当前账号的登录密钥'),
                  symbolName: 'sys.symbol.key',
                  symbolTint: this.accentHex,
                  onTap: () => { this.showPasskeySettingsSheet = true; }
                })
                if (this.isSuperuser) {
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                  HarmonySettingsRow({
                    title: this.settingsText('GitHub 授权'),
                    symbolName: 'sys.symbol.key',
                    symbolTint: this.accentHex,
                    onTap: () => { this.openGitHubAuthorization(); }
                  })
                }
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                Row({ space: 12 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph($r('sys.symbol.arrow_left_arrow_right')).fontSize(16).fontColor([this.accentHex])
                  }
                  .width(28).height(28).borderRadius(8)
                  .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '26' : '18'))

                  Text(this.settingsText('切换服务')).fontSize(15).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Text(this.serverUrl.replace(/^https?:\/\//, '').split('/')[0] || this.settingsText('当前服务'))
                    .fontSize(12)
                    .fontColor(mpSecondaryText(this.isDark))
                    .maxLines(1)
                  SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(14).fontColor([mpSecondaryText(this.isDark)])
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 14, bottom: 14 })
                .hoverEffect(HoverEffect.Highlight)
                .accessibilityText(this.settingsText('切换 MoviePilot 服务实例'))
                .onClick(() => this.onSwitchServer())
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                Row({ space: 12 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph($r('sys.symbol.power')).fontSize(16).fontColor(['#E84855'])
                  }
                  .width(28).height(28).borderRadius(8)
                  .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))

                  Text(this.settingsText('退出登录（%@）', this.userName)).fontSize(15).fontWeight(FontWeight.Medium).fontColor('#E84855')
                }
                .width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 })
                .onClick(() => {
                  this.getUIContext().showAlertDialog({
                    title: this.settingsText('退出登录'),
                    message: this.settingsText('确定要退出当前账号「%@」吗？', this.userName),
                    autoCancel: true,
                    primaryButton: { value: this.settingsText('取消'), action: () => {} },
                    secondaryButton: {
                      value: this.settingsText('退出登录'),
                      fontColor: '#E84855',
                      action: () => { this.onLogout(); }
                    }
                  });
                })
              }
            }
          }
          .width('100%')
          .constraintSize({ maxWidth: 820 })
          .padding({ left: 16, right: 16, top: 6, bottom: 112 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .onDidScroll((_xOffset: number, yOffset: number, scrollState: ScrollState) => {
        HarmonyBottomNavScrollBridge.reportScrollDelta(
          'settings',
          yOffset,
          scrollState === ScrollState.Scroll,
          scrollState === ScrollState.Fling
        );
      })
      .onScrollEdge((side: Edge) => {
        if (side === Edge.Top) {
          HarmonyBottomNavScrollBridge.reportReachBoundary('settings', 'start');
        } else if (side === Edge.Bottom) {
          HarmonyBottomNavScrollBridge.reportReachBoundary('settings', 'end');
        }
      })
      .layoutWeight(1)
      .width('100%')

      Blank().width(0).height(0).bindSheet($$this.showBusinessNotificationSheet, this.businessNotificationSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onDisappear: () => { this.businessNotificationGeneration++; },
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showWidgetBackgroundSheet, this.widgetBackgroundSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showClientUpdateSheet, this.clientUpdateSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onDisappear: () => { this.clientUpdateGeneration++; },
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showLanguageSheet, this.languageSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAppearanceSheet, this.appearanceSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showUsersSheet, this.usersSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showUserEditorSheet, this.userEditorSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onDisappear: () => {
          this.userEditorPassword = '';
          this.userEditorConfirmation = '';
          this.userEditorRevision++;
        },
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAuthorizationSheet, this.authorizationSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showMediaSourcesSheet, this.mediaSourcesSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showSubscribeSearchSheet, this.subscribeSearchSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showDefaultSubscribeRuleSheet, this.defaultSubscribeRuleSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showDownloadersSheet, this.downloadersSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showLocalSheet, this.localSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showMediaServersSheet, this.mediaServersSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showScrapingSheet, this.scrapingSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        onDisappear: () => { this.closeScrapingSheet(); },
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showDirectoriesSheet, this.directoriesSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showStorageEditorSheet, this.storageEditorSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showNotificationsSheet, this.notificationsSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onWillDismiss: (action: DismissSheetAction) => { this.dismissNotifications(action); },
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showNotifEditorSheet, this.notifEditorSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showPlaybackSheet, this.playbackSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showServerUpdateSheet, this.serverUpdateSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showMediaServerBindingsSheet, this.mediaServerBindingsSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showPasskeySettingsSheet, this.passkeySettingsSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR, showClose: false, dragBar: true,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showTvPairingSheet, this.tvPairingSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR, showClose: false, dragBar: true,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showAccountBindSheet, this.accountBindSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showDanmakuAdminSheet, this.danmakuAdminSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showCrudEditor, this.crudEditorSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onWillDismiss: (action: DismissSheetAction) => { if (!this.crudSaving) { action.dismiss(); } },
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showMedalsSheet, this.medalsSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showSystemEnvSheet, this.systemEnvSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onDisappear: () => { this.closeSystemEnvSheet(); },
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showGitHubAuthorization, this.gitHubAuthorizationSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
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
  }
}
