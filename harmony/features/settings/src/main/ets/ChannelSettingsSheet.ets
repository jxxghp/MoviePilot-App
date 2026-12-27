import { NoticeSettings } from './NoticeSettings';
import {
  MoviePilotRepository,
  MpAdmissionRule,
  MpChannelConnectionInfo,
  MpChannelPlatformCapabilities,
  MpChannelSettings,
  MpInteractionMatch,
  MpInteractionPolicy,
  MpNotificationRoute,
  MpNotificationRule,
  MpNotificationRuleAccount,
  MpNotificationSendTime,
  MpNotificationSwitchItem,
  isMpConflictError
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  HarmonyAppearanceStore,
  HarmonyCardGridSkeleton,
  HarmonyEntityLogo,
  HarmonyEntityLogoPill,
  HarmonyFormDivider,
  HarmonyFormInputRow,
  HarmonyFormSectionHeader,
  HarmonyFormToggleRow,
  HarmonySegmentedSwitch,
  HarmonySheetHeader,
  HarmonyThemeColors,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  mpPrimaryText,
  mpSecondaryText,
  HarmonyDynamicLight
} from '@moviepilot/design_system';
import {
  CHANNEL_ADMISSION_OPTIONS,
  visibleChannelMessages,
  visibleChannelScopes,
  CHANNEL_AUTO_DOWNLOAD_OPTIONS,
  CHANNEL_MESSAGE_TYPES,
  CHANNEL_SCOPE_OPTIONS,
  ChannelLabeledOption,
  ChannelProviderFieldSpec,
  GLOBAL_MISSING_USER_OPTIONS,
  GLOBAL_SWITCH_ACTION_OPTIONS,
  admissionModeLabel,
  allowedAudiencesForTargetKind,
  applyProviderConfigDefaults,
  autoDownloadModeLabel,
  availableChannelProviders,
  buildEditableProviderConfig,
  channelProviderDisplayName,
  countDiscardedInteractionRules,
  defaultGlobalNotificationSwitches,
  globalSwitchHasPersonalScope,
  toggleVisibleMessages,
  interactionRuleKindLabel,
  isDirectQrImageSource,
  isNotificationRuleValid,
  notificationAudienceLabel,
  notificationTargetKindLabel,
  notificationTargetNeedsAddress,
  orderedChannelConnections,
  providerConnectionFields,
  resolveClawBotQrContent,
  scopeDisplayLabel
} from './ChannelSettingsHelper';

/**
 * 新版 V3 通知渠道设置半模态（单 Sheet 多视图切换，避免鸿蒙嵌套 `bindSheet` 冲突）：
 * - `list`：按 `orders.notification` 排序展示共享连接、排序、删除引用提示与全局通知设置；
 * - `create`：创建新的共享连接（严格仅提交连接配置字段）；
 * - `editor`：三段式切换（连接配置 / 通知管理 / 交互管理），保留各自草稿与乐观锁版本号，发生冲突时保留原草稿；
 * - `global`：全局通知消息范围（9 类含智能体）与发送时间窗口（`NotificationSendTime`）。
 */
@Component
export struct ChannelSettingsSheet {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop owner: number = -1;
  @Link noticeBusy: boolean;
  @Link noticeChanged: boolean;
  @Prop resourceSearchEnable: boolean = true;
  @StorageProp(MoviePilotRepository.KEY_APP_AGENT_ENABLE) appAgentEnabled: boolean = false;
  onClose: () => void = () => {};
  onChanged: (settings: MpChannelSettings) => void = () => {};

  // 顶层视图状态 'list' | 'create' | 'editor' | 'global'
  @State private viewMode: string = 'list';
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private feedback: string = '';
  @State private feedbackErr: boolean = false;
  @State private settings: MpChannelSettings | null = null;

  // 新建连接草稿
  @State private createProvider: string = 'wechat';
  @State private createCustomProvider: string = '';
  @State private createName: string = '';
  @State private createWechatMode: string = 'app';
  @State private createConfigDraft: Record<string, Object> = {};

  // 编辑器当前连接与 Tab（0: 连接配置, 1: 通知管理, 2: 交互管理）
  @State private selectedId: string = '';
  @State private editorTab: number = 0;

  // 连接配置草稿
  @State private connLoading: boolean = false;
  @State private connRevision: number = 1;
  @State private connName: string = '';
  @State private connEnabled: boolean = true;
  @State private connWechatMode: string = 'app';
  @State private connValues: Record<string, Object> = {};
  @State private connEditableFields: string[] = [];
  @State private connInboundToken: string = '';
  @State private connRotateSecret: string = '';
  @State private connRotating: boolean = false;

  // 微信客服扫码登录状态
  @State private clawConnected: boolean = false;
  @State private clawAccountId: string = '';
  @State private clawQrContent: string = '';
  @State private clawQrStatus: string = '';
  @State private clawLoading: boolean = false;
  private clawPollTimer: number = -1;
  private clawGen: number = 0;

  // 通知管理草稿
  @State private notifEnabled: boolean = false;
  @State private notifRevision: number = 0;
  @State private notifMessageTypes: string[] = [];
  @State private notifUsesRules: boolean = false;
  @State private notifRules: MpNotificationRule[] = [];
  @State private ruleAccounts: MpNotificationRuleAccount[] = [];
  // 单条投递规则编辑子状态（-1: 未打开, -2: 新增, >=0: 编辑索引）
  @State private notifRuleEditIdx: number = -1;
  @State private draftRuleName: string = '';
  @State private draftRuleEnabled: boolean = true;
  @State private draftRuleKind: string = 'bound';
  @State private draftRuleTarget: string = '';
  @State private draftRuleThreadId: string = '';
  @State private draftRuleAudiences: string[] = [];
  @State private draftRuleMsgTypes: string[] = [];
  @State private draftRuleFallbackOnly: boolean = false;
  @State private draftRuleUseSendTime: boolean = false;
  @State private draftRuleStartTime: string = '00:00';
  @State private draftRuleEndTime: string = '23:59';

  // 交互管理草稿
  @State private interEnabled: boolean = false;
  @State private interRevision: number = 0;
  @State private interPlatformOptions: Record<string, Object> = {};
  @State private interGuildId: string = '';
  @State private interAdmission: string = 'manual';
  @State private interAdmissionRules: MpAdmissionRule[] = [];
  @State private interAutoDownload: string = 'off';
  @State private interAutoDownloadRules: MpInteractionMatch[] = [];
  // 单条交互规则编辑子状态（'' | 'admission' | 'download'）
  @State private interRuleEditorMode: string = '';
  @State private interRuleEditIdx: number = -1;
  @State private draftInterName: string = '';
  @State private draftInterKind: string = 'user';
  @State private draftInterTarget: string = '';
  @State private draftInterEnabled: boolean = true;
  @State private draftInterScopes: string[] = ['search', 'subscribe', 'download'];

  // 全局通知设置草稿
  @State private globalLoading: boolean = false;
  @State private globalSaving: boolean = false;
  @State private globalSwitches: MpNotificationSwitchItem[] = defaultGlobalNotificationSwitches();
  @State private globalWindows: MpNotificationSendTime[] = [];

  private globalSession: NoticeSettings | null = null;
  @State private globalReady: boolean = false;
  @State private connReady: boolean = false;
  private formGeneration: number = 0;
  private identity: string = '';
  private disposed: boolean = false;

  /** 打开弹层后加载共享渠道。 */
  aboutToAppear(): void {
    this.disposed = false;
    this.reloadSettings(true);
  }

  /** 离开后撤销表单读取、通知请求和轮询。 */
  aboutToDisappear(): void {
    this.disposed = true;
    this.formGeneration++;
    this.globalSession?.close();
    this.stopClawBotPolling();
  }

  /** 撤销当前的二维码轮询。 */
  private stopClawBotPolling(): void {
    this.clawGen += 1;
    if (this.clawPollTimer >= 0) {
      clearTimeout(this.clawPollTimer);
      this.clawPollTimer = -1;
    }
  }

  /** 按稳定标识读取当前共享连接。 */
  private currentConnection(): MpChannelConnectionInfo | null {
    if (!this.settings || this.selectedId.length === 0) { return null; }
    for (let i = 0; i < this.settings.connections.length; i++) {
      if (this.settings.connections[i].id === this.selectedId) {
        return this.settings.connections[i];
      }
    }
    return null;
  }

  /** 全选和清空沿用相同的可见范围。 */
  private allMessagesSelected(): boolean {
    return visibleChannelMessages(CHANNEL_MESSAGE_TYPES, this.resourceSearchEnable, this.appAgentEnabled)
      .every((item: string) => this.notifMessageTypes.includes(item));
  }

  /** 读取当前连接的投递路由。 */
  private currentNotificationRoute(): MpNotificationRoute | null {
    if (!this.settings || this.selectedId.length === 0) { return null; }
    for (let i = 0; i < this.settings.notifications.length; i++) {
      if (this.settings.notifications[i].connectionId === this.selectedId) {
        return this.settings.notifications[i];
      }
    }
    return null;
  }

  /** 读取当前连接的交互策略。 */
  private currentInteractionPolicy(): MpInteractionPolicy | null {
    if (!this.settings || this.selectedId.length === 0) { return null; }
    for (let i = 0; i < this.settings.interactions.length; i++) {
      if (this.settings.interactions[i].connectionId === this.selectedId) {
        return this.settings.interactions[i];
      }
    }
    return null;
  }

  /** 读取当前连接的渠道能力。 */
  private currentCapabilities(): MpChannelPlatformCapabilities | null {
    if (!this.settings || this.selectedId.length === 0) { return null; }
    return this.settings.capabilities[this.selectedId] ?? null;
  }

  /** 按渠道标识查找通知路由。 */
  private routeForId(id: string): MpNotificationRoute | null {
    if (!this.settings) { return null; }
    for (let i = 0; i < this.settings.notifications.length; i++) {
      if (this.settings.notifications[i].connectionId === id) { return this.settings.notifications[i]; }
    }
    return null;
  }

  /** 按渠道标识查找机器人策略。 */
  private interactionForId(id: string): MpInteractionPolicy | null {
    if (!this.settings) { return null; }
    for (let i = 0; i < this.settings.interactions.length; i++) {
      if (this.settings.interactions[i].connectionId === id) { return this.settings.interactions[i]; }
    }
    return null;
  }

  /** 绑定打开时的实例和用户，不把旧配置发送给切换后的账号。 */
  private active(): boolean { return !this.disposed && MoviePilotRepository.shared().canConfigureSystem(this.owner); }

  /** 重新读取新版渠道设置并同步通知父组件更新概览计数。 */
  private async reloadSettings(showLoader: boolean = false): Promise<boolean> {
    if (!this.active()) { return false; }
    if (showLoader) { this.loading = true; }
    try {
      const next = await MoviePilotRepository.shared().fetchChannelSettings();
      if (!this.active()) { return false; }
      this.settings = next;
      this.onChanged(next);
      if (this.viewMode === 'editor' && this.selectedId.length > 0) {
        if (this.currentConnection()?.identityNamespace !== this.identity) {
          this.stopClawBotPolling();
          this.viewMode = 'list';
          this.feedbackErr = true;
          this.feedback = '连接已变化，请重新打开';
          return false;
        }
      }
      return true;
    } catch (error) {
      if (!this.disposed) {
        this.feedbackErr = true;
        this.feedback = (error as Error).message || '加载通知渠道设置失败';
      }
      return false;
    } finally {
      if (!this.disposed) { this.loading = false; }
    }
  }

  /** 冲突时保留表单原值和修订号，避免无提示地覆盖其他管理员的修改。 */
  private async handleMutationError(error: Object, fallback: string): Promise<void> {
    if (!this.active()) { return; }
    this.feedbackErr = true;
    const msg = (error as Error).message || fallback;
    if (isMpConflictError(error)) {
      this.feedback = this.viewMode === 'editor' ? '配置已变化，草稿已保留，请返回后重新打开核对' : msg;
      await this.reloadSettings(false);
    } else { this.feedback = msg; }
  }

  /** 建立空白连接草稿。 */
  private openCreateView(): void {
    this.stopClawBotPolling();
    this.feedback = '';
    this.feedbackErr = false;
    this.createProvider = 'wechat';
    this.createCustomProvider = '';
    this.createName = '';
    this.createWechatMode = 'app';
    this.createConfigDraft = applyProviderConfigDefaults('wechat', {});
    this.viewMode = 'create';
  }

  /** 切换新连接类型并载入相关默认项。 */
  private selectCreateProvider(provider: string): void {
    this.createProvider = provider;
    this.createWechatMode = 'app';
    this.createConfigDraft = applyProviderConfigDefaults(provider, {});
    if (this.createName.trim().length === 0 && provider !== 'custom') {
      this.createName = channelProviderDisplayName(provider, this.settings?.providers);
    }
  }

  /** 创建只替换单字段的表单副本。 */
  private setDraftMapValue(source: Record<string, Object>, key: string, value: Object): Record<string, Object> {
    const next: Record<string, Object> = {};
    const keys = Object.keys(source);
    for (let i = 0; i < keys.length; i++) {
      next[keys[i]] = source[keys[i]];
    }
    next[key] = value;
    return next;
  }

  /** 读取动态表单的文本值。 */
  private readMapString(source: Record<string, Object>, key: string): string {
    const v = source[key];
    if (v === undefined || v === null) { return ''; }
    return String(v);
  }

  /** 读取动态表单的布尔值。 */
  private readMapBool(source: Record<string, Object>, key: string): boolean {
    const v = source[key];
    return v === true || v === 'true';
  }

  /** 提交新建共享渠道连接，并在成功后直接进入三标签编辑器。 */
  private async submitCreateConnection(): Promise<void> {
    if (this.busy) { return; }
    const provider = this.createProvider === 'custom' ? this.createCustomProvider.trim() : this.createProvider;
    const name = this.createName.trim();
    if (provider.length === 0 || name.length === 0) {
      this.feedbackErr = true;
      this.feedback = '请填写连接名称与渠道类型';
      return;
    }
    this.busy = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      const cfg = buildEditableProviderConfig(provider, this.createConfigDraft, null, this.createWechatMode);
      const created = await MoviePilotRepository.shared().createChannelConnection(name, provider, cfg);
      await this.reloadSettings(false);
      if (this.disposed) { return; }
      this.feedbackErr = false;
      this.feedback = `已创建连接「${created.name}」`;
      this.openConnectionEditor(created);
    } catch (error) {
      await this.handleMutationError(error as Object, '创建连接失败');
    } finally {
      this.busy = false;
    }
  }

  /** 打开指定共享连接的三标签编辑器并加载非敏感表单与可选账号。 */
  private openConnectionEditor(conn: MpChannelConnectionInfo): void {
    this.stopClawBotPolling();
    this.selectedId = conn.id;
    this.identity = conn.identityNamespace;
    this.ruleAccounts = [];
    this.connReady = false;
    this.editorTab = 0;
    this.notifRuleEditIdx = -1;
    this.interRuleEditorMode = '';
    this.connName = conn.name;
    this.connEnabled = conn.enabled;
    this.connRevision = conn.revision;
    this.connWechatMode = conn.mode === 'bot' ? 'bot' : 'app';
    this.connValues = applyProviderConfigDefaults(conn.provider, {});
    this.connEditableFields = [];
    this.connInboundToken = '';
    this.connRotateSecret = '';
    this.clawConnected = false;
    this.clawAccountId = '';
    this.clawQrContent = '';
    this.clawQrStatus = '';
    this.hydrateRouteAndInteractionDrafts();
    this.viewMode = 'editor';
    this.loadConnectionForm(conn.id);
    const caps = this.settings?.capabilities[conn.id];
    if (caps && caps.accountTargets) {
      MoviePilotRepository.shared().fetchNotificationRuleAccounts().then((items: MpNotificationRuleAccount[]) => {
        if (this.active() && this.selectedId === conn.id) { this.ruleAccounts = items; }
      }).catch(() => {});
    }
    if (conn.provider === 'wechatclawbot' || (caps && caps.loginManagement)) {
      this.fetchClawBotStatus(conn.id, true);
    }
  }

  /** 依据当前设置快照刷新通知管理与交互管理草稿。 */
  private hydrateRouteAndInteractionDrafts(): void {
    const route = this.currentNotificationRoute();
    if (route) {
      this.notifEnabled = route.enabled;
      this.notifRevision = route.revision;
      this.notifMessageTypes = route.messageTypes.slice();
      this.notifUsesRules = route.rules !== null;
      this.notifRules = route.rules ? route.rules.slice() : [];
    } else {
      this.notifEnabled = false;
      this.notifRevision = 0;
      this.notifMessageTypes = [];
      this.notifUsesRules = false;
      this.notifRules = [];
    }
    const policy = this.currentInteractionPolicy();
    this.interRevision = 0;
    if (policy) {
      this.interEnabled = policy.enabled;
      this.interRevision = policy.revision;
      this.interPlatformOptions = this.cloneObj(policy.platformOptions);
      this.interGuildId = this.readMapString(policy.platformOptions, 'command_guild_id');
      this.interAdmission = policy.admission;
      this.interAdmissionRules = policy.admissionRules.slice();
      this.interAutoDownload = policy.autoDownload;
      this.interAutoDownloadRules = policy.autoDownloadRules.slice();
    }
  }

  /** 复制平台字段，保留未知配置。 */
  private cloneObj(src: Record<string, Object>): Record<string, Object> {
    const out: Record<string, Object> = {};
    const keys = Object.keys(src);
    for (let i = 0; i < keys.length; i++) {
      out[keys[i]] = src[keys[i]];
    }
    return out;
  }

  /** 加载连接非敏感配置与可编辑字段白名单。 */
  private async loadConnectionForm(connectionId: string): Promise<void> {
    const conn = this.currentConnection();
    if (!conn) { return; }
    if (!this.active()) { return; }
    const generation = ++this.formGeneration;
    this.connReady = false;
    this.connLoading = true;
    try {
      const form = await MoviePilotRepository.shared().fetchChannelConnectionForm(connectionId);
      if (!this.active() || this.selectedId !== connectionId || generation !== this.formGeneration) { return; }
      if (form.revision !== conn.revision) { throw new Error('连接已变化，请返回后重试'); }
      this.connReady = true;
      this.connRevision = form.revision;
      this.connEditableFields = form.editableFields.slice();
      this.connValues = applyProviderConfigDefaults(conn.provider, form.values);
      if (conn.provider === 'wechat') {
        const modeVal = this.readMapString(this.connValues, 'WECHAT_MODE');
        this.connWechatMode = modeVal === 'bot' ? 'bot' : (conn.mode === 'bot' ? 'bot' : 'app');
      }
    } catch (error) {
      if (this.active() && generation === this.formGeneration) {
        this.feedbackErr = true;
        this.feedback = (error as Error).message || '读取连接表单失败';
      }
    } finally {
      if (!this.disposed && generation === this.formGeneration) { this.connLoading = false; }
    }
  }

  /** 保存连接配置（严格仅提交 `editableFields` 白名单内允许编辑的字段）。 */
  private async saveConnectionTab(): Promise<void> {
    const conn = this.currentConnection();
    if (!this.active() || !this.connReady || this.busy || this.connRotating || !conn || conn.identityNamespace !== this.identity || this.connName.trim().length === 0) { return; }
    this.busy = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      const canEdit = this.settings ? this.settings.canEditProviderConfig : true;
      let providerCfg: Record<string, Object> | undefined = undefined;
      if (canEdit && this.connEditableFields.length > 0) {
        providerCfg = buildEditableProviderConfig(
          conn.provider,
          this.connValues,
          this.connEditableFields,
          this.connWechatMode
        );
      }
      const updated = await MoviePilotRepository.shared().updateChannelConnection(conn.id, {
        name: this.connName.trim(),
        enabled: this.connEnabled,
        providerConfig: providerCfg,
        inboundToken: this.connInboundToken.trim().length > 0 ? this.connInboundToken.trim() : undefined,
        expectedRevision: this.connRevision
      });
      if (!this.active() || updated.id !== conn.id || updated.identityNamespace !== this.identity || updated.revision < this.connRevision) { throw new Error('连接身份已变化'); }
      this.connRevision = updated.revision;
      this.connInboundToken = '';
      if (!await this.reloadSettings(false)) { return; }
      if (this.viewMode !== 'editor' || this.selectedId !== conn.id) { return; }
      await this.loadConnectionForm(conn.id);
      if (!this.connReady) { return; }
      if (!this.disposed) {
        this.feedbackErr = false;
        this.feedback = `已保存连接「${updated.name}」`;
      }
    } catch (error) {
      await this.handleMutationError(error as Object, '保存连接配置失败');
    } finally {
      this.busy = false;
    }
  }

  /** 提交同身份凭据核验与轮换，若返回 `verification_required` 则提示并刷新状态。 */
  private async submitRotateCredential(): Promise<void> {
    const conn = this.currentConnection();
    if (!this.active() || !this.connReady || this.busy || this.connRotating || !conn || conn.identityNamespace !== this.identity || this.connRotateSecret.trim().length === 0) { return; }
    this.connRotating = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      const res = await MoviePilotRepository.shared().rotateChannelCredential(
        conn.id,
        this.connRotateSecret.trim(),
        this.connRevision
      );
      if (!this.active() || !res.connection || res.connection.id !== conn.id ||
        res.connection.identityNamespace !== this.identity || res.connection.revision < this.connRevision) {
        throw new Error('连接身份已变化，请核对后重试');
      }
      this.connRotateSecret = '';
      if (!await this.reloadSettings(false)) { return; }
      if (this.viewMode !== 'editor' || this.selectedId !== conn.id) { return; }
      await this.loadConnectionForm(conn.id);
      if (!this.connReady) { return; }
      if (!this.disposed) {
        if (!res.success || (res.connection && res.connection.credentialStatus === 'verification_required')) {
          this.feedbackErr = true;
          this.feedback = res.message || '平台身份待核验，连接已暂停，请核对新凭据后重试';
        } else {
          this.feedbackErr = false;
          this.feedback = res.message || '凭据核验并轮换成功';
        }
      }
    } catch (error) {
      await this.handleMutationError(error as Object, '凭据轮换失败');
    } finally {
      this.connRotating = false;
    }
  }

  /** 轮换 AppPush 实例发送凭据。 */
  private async submitRotateAppPush(): Promise<void> {
    const conn = this.currentConnection();
    if (!this.active() || this.busy || !conn || conn.identityNamespace !== this.identity) { return; }
    this.busy = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      const res = await MoviePilotRepository.shared().rotateAppPushInstance(conn.name);
      this.feedbackErr = !res.success;
      this.feedback = res.message || (res.success ? '已轮换 App 推送实例凭据' : '轮换实例凭据失败');
    } catch (error) {
      this.feedbackErr = true;
      this.feedback = (error as Error).message || '轮换实例凭据失败';
    } finally {
      this.busy = false;
    }
  }

  /** 读取微信客服登录态与二维码，等待扫码时每 3 秒轮询一次。 */
  private async fetchClawBotStatus(connectionId: string, autoGenerateQr: boolean): Promise<void> {
    this.stopClawBotPolling();
    const gen = this.clawGen;
    this.clawLoading = true;
    try {
      const params: Record<string, Object> = {};
      params['source'] = connectionId;
      params['saved_connection'] = true;
      if (autoGenerateQr) { params['auto_generate_qrcode'] = true; }
      const res = await MoviePilotRepository.shared().manageNotificationChannel('WechatClawBot', 'status', params);
      if (this.disposed || gen !== this.clawGen || this.selectedId !== connectionId) { return; }
      this.applyClawBotData(res.data);
      const st = this.clawQrStatus.toLowerCase();
      if (!this.clawConnected && (st === 'waiting' || st === 'scanned' || this.clawQrContent.length > 0)) {
        this.clawPollTimer = setTimeout(() => { this.pollClawBotStatus(gen, connectionId); }, 3000);
      }
    } catch (error) {
      if (!this.disposed && gen === this.clawGen) {
        this.feedbackErr = true;
        this.feedback = (error as Error).message || '查询微信客服登录状态失败';
      }
    } finally {
      if (!this.disposed && gen === this.clawGen) { this.clawLoading = false; }
    }
  }

  /** 轮询当前连接的扫码进度。 */
  private async pollClawBotStatus(gen: number, connectionId: string): Promise<void> {
    if (this.disposed || gen !== this.clawGen || this.selectedId !== connectionId) { return; }
    try {
      const params: Record<string, Object> = {};
      params['source'] = connectionId;
      params['saved_connection'] = true;
      const res = await MoviePilotRepository.shared().manageNotificationChannel('WechatClawBot', 'status', params);
      if (this.disposed || gen !== this.clawGen || this.selectedId !== connectionId) { return; }
      this.applyClawBotData(res.data);
      const st = this.clawQrStatus.toLowerCase();
      if (this.clawConnected) {
        this.feedbackErr = false;
        this.feedback = '微信客服已成功连接';
        this.stopClawBotPolling();
      } else if (st === 'waiting' || st === 'scanned') {
        this.clawPollTimer = setTimeout(() => { this.pollClawBotStatus(gen, connectionId); }, 3000);
      }
    } catch {
      // 忽略单次轮询网络波动
    }
  }

  /** 同步渠道扫码状态。 */
  private applyClawBotData(data: Record<string, Object> | null): void {
    if (!data) { return; }
    this.clawConnected = data['connected'] === true;
    const acc = data['account_id'];
    this.clawAccountId = acc !== undefined && acc !== null ? String(acc) : '';
    const qs = data['qrcode_status'];
    this.clawQrStatus = qs !== undefined && qs !== null ? String(qs) : '';
    this.clawQrContent = resolveClawBotQrContent(data);
  }

  private async runClawBotAction(action: string): Promise<void> {
    const conn = this.currentConnection();
    if (!conn || this.clawLoading) { return; }
    this.stopClawBotPolling();
    const gen = this.clawGen;
    this.clawLoading = true;
    try {
      const params: Record<string, Object> = {};
      params['source'] = conn.id;
      params['saved_connection'] = true;
      const res = await MoviePilotRepository.shared().manageNotificationChannel('WechatClawBot', action, params);
      if (this.disposed || gen !== this.clawGen) { return; }
      this.applyClawBotData(res.data);
      this.feedbackErr = !res.success;
      this.feedback = res.message || (action === 'logout' ? '已退出微信客服登录' : '已刷新登录二维码');
      if (!this.clawConnected && this.clawQrContent.length > 0) {
        this.clawPollTimer = setTimeout(() => { this.pollClawBotStatus(gen, conn.id); }, 3000);
      }
    } catch (error) {
      this.feedbackErr = true;
      this.feedback = (error as Error).message || '操作失败';
    } finally {
      this.clawLoading = false;
    }
  }

  /** 调整卡片顺序并持久化（`PUT /api/v1/notification/channels/order/notification`）。 */
  private async moveConnectionOrder(index: number, delta: number): Promise<void> {
    if (this.busy || !this.settings) { return; }
    const ordered = orderedChannelConnections(this.settings);
    const target = index + delta;
    if (index < 0 || index >= ordered.length || target < 0 || target >= ordered.length) { return; }
    const expectedOrder = ordered.map((c: MpChannelConnectionInfo) => c.id);
    const nextOrder = expectedOrder.slice();
    const moved = nextOrder[index];
    nextOrder[index] = nextOrder[target];
    nextOrder[target] = moved;
    this.busy = true;
    try {
      await MoviePilotRepository.shared().reorderChannelCards('notification', nextOrder, expectedOrder);
      await this.reloadSettings(false);
    } catch (error) {
      await this.handleMutationError(error as Object, '调整排序失败');
    } finally {
      this.busy = false;
    }
  }

  /** 删除前先查询关联成员与任务引用数量，再通过原生 `showAlertDialog` 确认。 */
  private async confirmDeleteConnection(conn: MpChannelConnectionInfo): Promise<void> {
    if (this.busy) { return; }
    this.busy = true;
    let refText = '';
    try {
      const refs = await MoviePilotRepository.shared().fetchChannelConnectionReferences(conn.id);
      if (refs.memberCount > 0 || refs.taskCount > 0) {
        refText = `\n关联记录：${refs.memberCount} 个渠道成员，${refs.taskCount} 条历史任务（历史记录将保留，但此连接将停止收发）。`;
      }
    } catch (error) {
      this.busy = false;
      this.feedbackErr = true;
      this.feedback = (error as Error).message || '读取连接引用信息失败';
      return;
    }
    this.busy = false;
    const route = this.routeForId(conn.id);
    const inter = this.interactionForId(conn.id);
    this.getUIContext().showAlertDialog({
      title: '删除渠道连接',
      message: `确定删除通知渠道连接「${conn.name}」吗？${refText}`,
      autoCancel: true,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '确认删除',
        fontColor: '#E84855',
        action: () => {
          this.busy = true;
          MoviePilotRepository.shared().deleteChannelConnection(
            conn.id,
            conn.revision,
            route ? route.revision : null,
            inter ? inter.revision : null
          ).then(async () => {
            this.stopClawBotPolling();
            this.viewMode = 'list';
            this.selectedId = '';
            this.feedbackErr = false;
            this.feedback = `已删除连接「${conn.name}」`;
            await this.reloadSettings(false);
          }).catch(async (error: Error) => {
            await this.handleMutationError(error, '删除连接失败');
          }).finally(() => {
            this.busy = false;
          });
        }
      }
    });
  }

  // ==================== 通知管理 Tab 与投递规则 CRUD ====================

  /** 获取当前连接允许的投递目标。 */
  private allowedTargetKinds(): string[] {
    if (!this.settings || this.selectedId.length === 0) { return []; }
    return this.settings.notificationTargetKinds[this.selectedId] ?? [];
  }

  /** 初始化一条新增或既有的投递规则。 */
  private openNotifRuleEditor(idx: number): void {
    const kinds = this.allowedTargetKinds();
    this.notifRuleEditIdx = idx;
    if (idx >= 0 && idx < this.notifRules.length) {
      const r = this.notifRules[idx];
      this.draftRuleName = r.name || `规则 ${idx + 1}`;
      this.draftRuleEnabled = r.enabled;
      this.draftRuleKind = r.kind;
      this.draftRuleTarget = r.target ?? '';
      this.draftRuleThreadId = r.threadId ?? '';
      this.draftRuleAudiences = r.audiences.slice();
      this.draftRuleMsgTypes = r.messageTypes.slice();
      this.draftRuleFallbackOnly = r.fallbackOnly;
      this.draftRuleUseSendTime = r.sendTime !== null;
      this.draftRuleStartTime = r.sendTime ? r.sendTime.start : '00:00';
      this.draftRuleEndTime = r.sendTime ? r.sendTime.end : '23:59';
    } else {
      const defaultKind = kinds.length > 0 ? kinds[0] : 'bound';
      this.draftRuleName = `规则 ${this.notifRules.length + 1}`;
      this.draftRuleEnabled = true;
      this.draftRuleKind = defaultKind;
      this.draftRuleTarget = '';
      this.draftRuleThreadId = '';
      this.draftRuleAudiences = defaultKind === 'all' ? ['all'] : [];
      this.draftRuleMsgTypes = visibleChannelMessages(['资源下载', '整理入库', '订阅'], this.resourceSearchEnable, this.appAgentEnabled);
      this.draftRuleFallbackOnly = false;
      this.draftRuleUseSendTime = false;
      this.draftRuleStartTime = '00:00';
      this.draftRuleEndTime = '23:59';
    }
  }

  /** 转换本地投递草稿为接口模型。 */
  private buildDraftNotificationRule(): MpNotificationRule {
    const needsAddr = notificationTargetNeedsAddress(this.draftRuleKind);
    const caps = this.currentCapabilities();
    const supportsThread = caps !== null && caps.threadId;
    const sendTime: MpNotificationSendTime | null = this.draftRuleUseSendTime
      ? { start: this.draftRuleStartTime.trim() || '00:00', end: this.draftRuleEndTime.trim() || '23:59' }
      : null;
    const auds = this.draftRuleAudiences.slice();
    return {
      name: this.draftRuleName.trim(),
      sendTime: sendTime,
      messageTypes: this.draftRuleMsgTypes.slice(),
      enabled: this.draftRuleEnabled,
      audience: auds.length === 1 ? auds[0] : 'any',
      audiences: auds,
      kind: this.draftRuleKind,
      target: needsAddr && this.draftRuleTarget.trim().length > 0 ? this.draftRuleTarget.trim() : null,
      threadId: supportsThread && this.draftRuleKind === 'conversation' && this.draftRuleThreadId.trim().length > 0
        ? this.draftRuleThreadId.trim() : null,
      fallbackOnly: this.draftRuleFallbackOnly,
      legacyUsernames: [],
      ownerIdentity: null
    };
  }

  /** 校验并暂存单条投递规则。 */
  private commitDraftNotifRule(): void {
    const rule = this.buildDraftNotificationRule();
    const caps = this.currentCapabilities();
    if (!isNotificationRuleValid(rule, this.allowedTargetKinds(), caps !== null && caps.threadId)) {
      this.feedbackErr = true;
      this.feedback = '请完善规则名称、消息类型、目标地址与有效时间格式（HH:MM）';
      return;
    }
    const next = this.notifRules.slice();
    if (this.notifRuleEditIdx >= 0 && this.notifRuleEditIdx < next.length) {
      next[this.notifRuleEditIdx] = rule;
    } else {
      next.push(rule);
    }
    this.notifRules = next;
    this.notifRuleEditIdx = -1;
    this.feedback = '';
  }

  /** 提交投递规则并保留其他标签草稿。 */
  private async saveNotificationTab(): Promise<void> {
    const conn = this.currentConnection();
    if (!this.active() || this.busy || !conn || conn.identityNamespace !== this.identity) { return; }
    if (!this.currentNotificationRoute() || this.notifRevision < 1) { return; }
    this.busy = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      const updated = await MoviePilotRepository.shared().updateNotificationRoute(conn.id, {
        enabled: this.notifEnabled,
        rules: this.notifUsesRules ? this.notifRules : undefined,
        messageTypes: this.notifUsesRules ? undefined : this.notifMessageTypes,
        expectedRevision: this.notifRevision
      });
      if (!this.active() || updated.connectionId !== conn.id || updated.identityNamespace !== this.identity ||
        updated.revision < this.notifRevision) { throw new Error('投递规则身份已变化'); }
      this.notifRevision = updated.revision;
      this.notifRules = updated.rules?.slice() ?? [];
      this.notifUsesRules = updated.rules !== null;
      this.notifMessageTypes = updated.messageTypes.slice();
      if (!await this.reloadSettings(false) || !this.active() || this.selectedId !== conn.id || this.viewMode !== 'editor') { return; }
      if (this.currentNotificationRoute()?.revision !== updated.revision) { throw new Error('渠道已变化，请重新打开核对'); }
      if (!this.disposed) {
        this.feedbackErr = false;
        this.feedback = '已保存通知投递设置';
      }
    } catch (error) {
      await this.handleMutationError(error as Object, '保存通知投递设置失败');
    } finally {
      this.busy = false;
    }
  }

  // ==================== 交互管理 Tab 与准入/自动下载规则 CRUD ====================

  /** 读取接入模式选项。 */
  private allowedAdmissionModes(): string[] {
    if (!this.settings || this.selectedId.length === 0) { return ['manual']; }
    return this.settings.admissionModes[this.selectedId] ?? ['manual'];
  }

  /** 读取允许的交互匹配方式。 */
  private allowedInteractionRuleKinds(): string[] {
    if (!this.settings || this.selectedId.length === 0) { return []; }
    return this.settings.ruleKinds[this.selectedId] ?? [];
  }

  /** 一次只编辑一项交互规则。 */
  private openInterRuleEditor(mode: string, idx: number): void {
    if (this.interRuleEditorMode.length > 0) { return; }
    const kinds = this.allowedInteractionRuleKinds();
    this.interRuleEditorMode = mode;
    this.interRuleEditIdx = idx;
    if (mode === 'admission' && idx >= 0 && idx < this.interAdmissionRules.length) {
      const r = this.interAdmissionRules[idx];
      this.draftInterName = r.name;
      this.draftInterKind = r.kind;
      this.draftInterTarget = r.target ?? '';
      this.draftInterEnabled = r.enabled;
      this.draftInterScopes = r.scopes.slice();
    } else if (mode === 'download' && idx >= 0 && idx < this.interAutoDownloadRules.length) {
      const r = this.interAutoDownloadRules[idx];
      this.draftInterName = r.name;
      this.draftInterKind = r.kind;
      this.draftInterTarget = r.target ?? '';
      this.draftInterEnabled = r.enabled;
      this.draftInterScopes = [];
    } else {
      this.draftInterName = '';
      this.draftInterKind = kinds.length > 0 ? kinds[0] : 'user';
      this.draftInterTarget = '';
      this.draftInterEnabled = true;
      this.draftInterScopes = visibleChannelScopes(['search', 'subscribe', 'download'], this.resourceSearchEnable);
    }
  }

  /** 应用单条准入或下载规则。 */
  private commitDraftInterRule(): void {
    const isPrivate = this.draftInterKind === 'private';
    if (!isPrivate && this.draftInterTarget.trim().length === 0) {
      this.feedbackErr = true;
      this.feedback = '用户或群组规则必须填写平台 ID';
      return;
    }
    if (this.interRuleEditorMode === 'admission') {
      const scopes = this.interRuleEditIdx >= 0 ? this.draftInterScopes.slice() :
        visibleChannelScopes(this.draftInterScopes, this.resourceSearchEnable);
      if (scopes.length === 0) {
        this.feedbackErr = true;
        this.feedback = '请至少选择一项授权能力范围';
        return;
      }
      const item: MpAdmissionRule = {
        name: this.draftInterName.trim(),
        kind: this.draftInterKind,
        target: isPrivate ? null : this.draftInterTarget.trim(),
        enabled: this.draftInterEnabled,
        scopes: scopes
      };
      const next = this.interAdmissionRules.slice();
      if (this.interRuleEditIdx >= 0 && this.interRuleEditIdx < next.length) {
        next[this.interRuleEditIdx] = item;
      } else {
        next.push(item);
      }
      this.interAdmissionRules = next;
    } else {
      const item: MpInteractionMatch = {
        name: this.draftInterName.trim(),
        kind: this.draftInterKind,
        target: isPrivate ? null : this.draftInterTarget.trim(),
        enabled: this.draftInterEnabled
      };
      const next = this.interAutoDownloadRules.slice();
      if (this.interRuleEditIdx >= 0 && this.interRuleEditIdx < next.length) {
        next[this.interRuleEditIdx] = item;
      } else {
        next.push(item);
      }
      this.interAutoDownloadRules = next;
    }
    this.interRuleEditorMode = '';
    this.interRuleEditIdx = -1;
    this.feedback = '';
  }

  /** 保存交互策略：若当前模式会丢弃已配置的准入或自动下载规则，先通过 `showAlertDialog` 确认。 */
  private requestSaveInteractionTab(): void {
    const discarded = countDiscardedInteractionRules(
      this.interAdmission,
      this.interAdmissionRules,
      this.interAutoDownload,
      this.resourceSearchEnable ? this.interAutoDownloadRules : []
    );
    if (discarded > 0) {
      this.getUIContext().showAlertDialog({
        title: '确认清空未使用规则',
        message: `当前模式将清空 ${discarded} 条已配置规则，确定继续保存吗？`,
        autoCancel: true,
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: {
          value: '确认保存',
          fontColor: '#E84855',
          action: () => { this.executeSaveInteractionTab(); }
        }
      });
    } else {
      this.executeSaveInteractionTab();
    }
  }

  /** 提交已确认的交互策略。 */
  private async executeSaveInteractionTab(): Promise<void> {
    const conn = this.currentConnection();
    if (!this.active() || this.busy || !conn || conn.identityNamespace !== this.identity) { return; }
    if (!this.currentInteractionPolicy() || this.interRevision < 1) { return; }
    this.busy = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      const keepsAdm = this.interAdmission === 'manual_rules' || this.interAdmission === 'rules';
      const keepsDl = !this.resourceSearchEnable || this.interAutoDownload === 'specified';
      const caps = this.currentCapabilities();
      let platOpts: Record<string, Object> | undefined = undefined;
      if (caps && caps.interactionForm === 'discord-command') {
        platOpts = this.cloneObj(this.interPlatformOptions);
        platOpts['command_guild_id'] = this.interGuildId.trim();
      }
      const updated = await MoviePilotRepository.shared().updateInteractionPolicy(conn.id, {
        enabled: this.interEnabled,
        platformOptions: platOpts,
        admission: this.interAdmission,
        admissionRules: keepsAdm ? this.interAdmissionRules : [],
        autoDownload: this.interAutoDownload,
        autoDownloadRules: keepsDl ? this.interAutoDownloadRules : [],
        expectedRevision: this.interRevision
      });
      if (!this.active() || updated.connectionId !== conn.id || updated.identityNamespace !== this.identity ||
        updated.revision < this.interRevision) { throw new Error('交互规则身份已变化'); }
      this.interRevision = updated.revision;
      this.interAdmissionRules = updated.admissionRules.slice();
      this.interAutoDownloadRules = updated.autoDownloadRules.slice();
      if (!await this.reloadSettings(false) || !this.active() || this.selectedId !== conn.id || this.viewMode !== 'editor') { return; }
      if (this.currentInteractionPolicy()?.revision !== updated.revision) { throw new Error('渠道已变化，请重新打开核对'); }
      if (!this.disposed) {
        this.feedbackErr = false;
        this.feedback = '已保存交互管理设置';
      }
    } catch (error) {
      await this.handleMutationError(error as Object, '保存交互管理设置失败');
    } finally {
      this.busy = false;
    }
  }

  // ==================== 全局通知设置视图 ====================

  /** 任一配置读取失败都保留重试入口，不开放默认值写入。 */
  private async openGlobalView(): Promise<void> {
    if (!this.active() || this.globalLoading || this.globalSaving) { return; }
    this.stopClawBotPolling();
    this.globalSession?.close();
    const service = new NoticeSettings(MoviePilotRepository.shared(), this.owner);
    this.globalSession = service;
    this.feedback = '';
    this.feedbackErr = false;
    this.viewMode = 'global';
    this.globalReady = false;
    this.globalLoading = true;
    try {
      await service.load();
      if (this.disposed || service !== this.globalSession) { return; }
      this.globalSwitches = service.switches();
      this.globalWindows = service.time();
      this.globalReady = true;
      this.trackGlobal();
    } catch {
      if (this.disposed || service !== this.globalSession) { return; }
      this.feedbackErr = true;
      this.feedback = '读取全局通知设置失败';
    } finally {
      if (service === this.globalSession) { this.globalLoading = false; }
    }
  }

  /** 对比独立基线，供保存按钮和手势关闭判断。 */
  private trackGlobal(): void {
    this.noticeChanged = this.globalSession?.changed(this.globalSwitches, this.globalWindows) ?? false;
  }

  /** 仅明确放弃时退出已修改的全局设置。 */
  private leaveGlobal(): void {
    if (this.globalSaving) { return; }
    const close = (): void => {
      this.globalSession?.close();
      this.globalSession = null;
      this.globalLoading = false;
      this.noticeChanged = false;
      this.feedback = '';
      this.viewMode = 'list';
    };
    if (!this.noticeChanged) { close(); return; }
    this.getUIContext().showAlertDialog({ title: '放弃当前修改？', message: '未保存的通知设置将丢失。',
      primaryButton: { value: '继续编辑', action: () => {} }, secondaryButton: { value: '放弃', action: close } });
  }

  /** 只替换正在编辑的时段，避免连带改动已保存的基线。 */
  private updateWindow(index: number, start: boolean, value: string): void {
    if (this.globalSaving || index >= this.globalWindows.length) { return; }
    const windows = this.globalWindows.slice();
    const old = windows[index];
    windows[index] = { start: start ? value : old.start, end: start ? old.end : value };
    this.globalWindows = windows;
    this.trackGlobal();
  }

  /** 兼容双选值的旧排列，保留未修改的原始字符串。 */
  private displayScope(value: string): string {
    return value === 'admin,user' ? 'user,admin' : value;
  }

  /** 修改指定事件的通知范围。 */
  private updateGlobalSwitchAction(idx: number, action: string): void {
    const next = this.globalSwitches.slice();
    const cur = next[idx];
    next[idx] = { type: cur.type, action: action, missingUser: cur.missingUser };
    this.globalSwitches = next;
    this.trackGlobal();
  }

  /** 修改无操作用户时的投递策略。 */
  private updateGlobalSwitchMissingUser(idx: number, missingUser: string): void {
    const next = this.globalSwitches.slice();
    const cur = next[idx];
    next[idx] = { type: cur.type, action: cur.action, missingUser: missingUser };
    this.globalSwitches = next;
    this.trackGlobal();
  }

  /** 分别保存已改动的配置，失败后保留草稿和已经成功的基线。 */
  private async saveGlobalNotificationSettings(): Promise<void> {
    const service = this.globalSession;
    if (!service || !this.globalReady || this.globalSaving || !this.noticeChanged) { return; }
    this.globalSaving = true;
    this.noticeBusy = true;
    this.feedback = '';
    this.feedbackErr = false;
    try {
      await service.save(this.globalSwitches, this.globalWindows);
      if (!this.active() || service !== this.globalSession) { return; }
      this.globalWindows = service.time();
      this.feedback = '已保存全局通知设置';
    } catch (error) {
      this.feedbackErr = true;
      this.feedback = (error as Error).message || '保存全局通知设置失败';
    } finally {
      if (!this.disposed) {
        this.globalSaving = false;
        this.noticeBusy = false;
        this.trackGlobal();
      }
    }
  }

  /** 切换多选项并保留顺序。 */
  private toggleStringInList(list: string[], val: string): string[] {
    if (list.includes(val)) {
      return list.filter((x: string) => x !== val);
    }
    const next = list.slice();
    next.push(val);
    return next;
  }

  /** 生成当前子页标题。 */
  private headerTitle(): string {
    if (this.viewMode === 'create') { return '新增通知渠道连接'; }
    if (this.viewMode === 'global') { return '全局通知设置'; }
    if (this.viewMode === 'editor') {
      const conn = this.currentConnection();
      return conn ? conn.name : '编辑渠道';
    }
    const count = this.settings ? this.settings.connections.length : 0;
    return count > 0 ? `通知渠道 (${count})` : '通知渠道';
  }

  /** 显示当前子页操作名称。 */
  private headerActionText(): string {
    if (this.viewMode === 'list') { return '新增连接'; }
    if (this.viewMode === 'create') { return this.busy ? '创建中' : '创建'; }
    if (this.viewMode === 'global') { return this.globalSaving ? '保存中' : '保存'; }
    return this.busy ? '保存中' : '保存';
  }

  /** 阻止加载中、未应用规则或空表单的保存。 */
  private headerActionEnabled(): boolean {
    if (this.viewMode === 'list') { return !this.busy; }
    if (this.viewMode === 'create') {
      return !this.busy && this.createName.trim().length > 0 &&
        (this.createProvider !== 'custom' || this.createCustomProvider.trim().length > 0);
    }
    if (this.viewMode === 'global') { return this.globalReady && !this.globalSaving && this.noticeChanged; }
    if (this.connRotating || (this.editorTab === 1 && (!this.currentNotificationRoute() || this.notifRevision < 1)) ||
      (this.editorTab === 2 && (!this.currentInteractionPolicy() || this.interRevision < 1))) { return false; }
    if (this.editorTab === 1 && this.notifRuleEditIdx !== -1) { return false; }
    if (this.editorTab === 2 && this.interRuleEditorMode.length > 0) { return false; }
    if (this.editorTab === 0) { return this.connReady && !this.busy && !this.connLoading && this.connName.trim().length > 0; }
    return !this.busy;
  }

  /** 按连接能力返回可用标签。 */
  private editorTabLabels(): string[] {
    return this.currentInteractionPolicy() !== null
      ? ['连接配置', '通知管理', '交互管理']
      : ['连接配置', '通知管理'];
  }

  /** 渠道与全局设置标题栏保持固定，标签独立保存。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.headerTitle(),
        cancelText: this.viewMode === 'list' ? '关闭' : '返回',
        actionText: this.headerActionText(),
        actionEnabled: this.headerActionEnabled(),
        onCancel: () => {
          if (this.busy || this.connRotating) { return; }
          if (this.viewMode === 'global') { this.leaveGlobal(); return; }
          if (this.viewMode === 'list') {
            this.stopClawBotPolling();
            this.onClose();
          } else {
            this.stopClawBotPolling();
            this.feedback = '';
            this.notifRuleEditIdx = -1;
            this.interRuleEditorMode = '';
            this.viewMode = 'list';
          }
        },
        onAction: () => {
          if (!this.active() || !this.headerActionEnabled()) { return; }
          if (this.viewMode === 'list') {
            this.openCreateView();
          } else if (this.viewMode === 'create') {
            this.submitCreateConnection();
          } else if (this.viewMode === 'global') {
            this.saveGlobalNotificationSettings();
          } else if (this.editorTab === 0) {
            this.saveConnectionTab();
          } else if (this.editorTab === 1) {
            this.saveNotificationTab();
          } else {
            this.requestSaveInteractionTab();
          }
        }
      })

      if (this.feedback.length > 0) {
        Text(this.feedback)
          .fontSize(12.5)
          .fontColor(this.feedbackErr ? '#E84855' : '#34C759')
          .width('100%')
      }

      if (this.viewMode === 'editor') {
        HarmonySegmentedSwitch({
          options: this.editorTabLabels(),
          selectedIndex: this.editorTab,
          onSelect: (idx: number) => {
            if (!this.busy) { this.editorTab = idx; }
          }
        })
      }

      Scroll() {
        Column({ space: 12 }) {
          if (this.viewMode === 'list') {
            this.buildListView()
          } else if (this.viewMode === 'create') {
            this.buildCreateView()
          } else if (this.viewMode === 'global') {
            this.buildGlobalView()
          } else if (this.viewMode === 'editor') {
            if (this.editorTab === 0) {
              this.buildConnectionTab()
            } else if (this.editorTab === 1) {
              this.buildNotificationTab()
            } else {
              this.buildInteractionTab()
            }
          }
        }
        .width('100%')
        .padding({ bottom: 24 })
      }
      .enabled(!this.globalSaving && !this.busy)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  /** 展示全局通知设置和共享连接。 */
  @Builder
  private buildListView() {
    Button('全局通知设置')
      .width('100%').height(38).borderRadius(19)
      .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '28' : '18'))
      .fontColor(this.accentHex).fontSize(13).fontWeight(FontWeight.Medium)
      .onClick(() => { this.openGlobalView(); })

    if (this.loading && this.settings === null) {
      HarmonyCardGridSkeleton({
        variant: 'service',
        singleColumn: true,
        count: 3,
        horizontalPadding: 0,
        bottomPadding: 8
      })
    } else if (!this.settings || this.settings.connections.length === 0) {
      CinematicPanel({ panelPadding: 20, cornerRadius: 16 }) {
        Column({ space: 8 }) {
          Text('暂未配置共享渠道连接').fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
          Text('点击右上角「新增连接」添加微信、Telegram、飞书、Discord 等渠道。')
            .fontSize(12).fontColor(mpSecondaryText(this.isDark)).textAlign(TextAlign.Center)
        }.width('100%').alignItems(HorizontalAlign.Center)
      }
    } else {
      ForEach(orderedChannelConnections(this.settings), (conn: MpChannelConnectionInfo, idx: number) => {
        CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
          Column({ space: 8 }) {
            Row({ space: 10 }) {
              HarmonyEntityLogo({
                kind: 'notification',
                value: conn.provider,
                logoSize: 32,
                cornerRadius: 8
              })
              Column({ space: 3 }) {
                Row({ space: 6 }) {
                  Text(conn.name).fontSize(15).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).maxLines(1)
                  NativeAdaptiveBadge({
                    text: conn.credentialStatus === 'verification_required'
                      ? '待核验'
                      : (conn.enabled ? '已启用' : '已停用'),
                    tintHex: conn.credentialStatus === 'verification_required'
                      ? '#E84855'
                      : (conn.enabled ? '#34C759' : '#8E8E93')
                  })
                }
                Text(channelProviderDisplayName(conn.provider, this.settings?.providers))
                  .fontSize(12).fontColor(mpSecondaryText(this.isDark))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .onClick(() => { this.openConnectionEditor(conn); })

              if (idx > 0) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.chevron_up')).fontSize(14).fontColor([mpPrimaryText(this.isDark)])
                }
                .width(40).height(40).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .accessibilityText('上移连接')
                .onClick(() => { this.moveConnectionOrder(idx, -1); })
              }
              if (this.settings && idx < this.settings.connections.length - 1) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(14).fontColor([mpPrimaryText(this.isDark)])
                }
                .width(40).height(40).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                .accessibilityText('下移连接')
                .onClick(() => { this.moveConnectionOrder(idx, 1); })
              }
              if (!this.settings || this.settings.canDeleteConnections) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
                }
                .width(40).height(40).backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                .accessibilityText('删除连接')
                .onClick(() => { this.confirmDeleteConnection(conn); })
              }
            }.width('100%')

            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
              if (this.routeForId(conn.id) !== null) {
                NativeAdaptiveBadge({
                  text: this.routeForId(conn.id)!.enabled
                    ? (this.routeForId(conn.id)!.rules !== null
                      ? `通知开 · ${this.routeForId(conn.id)!.rules!.length} 条规则`
                      : `通知开 · ${visibleChannelMessages(this.routeForId(conn.id)!.messageTypes, this.resourceSearchEnable, this.appAgentEnabled).length} 类`)
                    : '通知关闭',
                  tintHex: this.routeForId(conn.id)!.enabled ? '#34C759' : '#8E8E93'
                })
              }
              if (this.interactionForId(conn.id) !== null) {
                NativeAdaptiveBadge({
                  text: this.interactionForId(conn.id)!.enabled
                    ? `交互开 · ${admissionModeLabel(this.interactionForId(conn.id)!.admission)}`
                    : '交互关闭',
                  tintHex: this.interactionForId(conn.id)!.enabled ? '#5AC8FA' : '#8E8E93'
                })
              }
              if (conn.credentialStatus === 'verification_required') {
                NativeAdaptiveBadge({ text: '需重新核验凭据', tintHex: '#E84855' })
              }
            }
            .width('100%')
            .onClick(() => { this.openConnectionEditor(conn); })
          }
        }
      }, (conn: MpChannelConnectionInfo, idx: number) => `ch_conn_${idx}_${conn.id}_${conn.revision}_${conn.enabled}_${conn.credentialStatus}`)
    }
  }

  /** 展示新连接表单。 */
  @Builder
  private buildCreateView() {
    HarmonyFormSectionHeader({ title: '选择渠道类型' })
    Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
      ForEach(availableChannelProviders(this.settings?.providers), (opt: ChannelLabeledOption) => {
        HarmonyEntityLogoPill({
          kind: 'notification',
          value: opt.value,
          title: opt.label,
          selected: this.createProvider === opt.value,
          onTap: () => { this.selectCreateProvider(opt.value); }
        })
      }, (opt: ChannelLabeledOption) => `ch_prov_${opt.value}`)
      NativeAdaptivePill({
        title: '自定义',
        selected: this.createProvider === 'custom',
        onTap: () => { this.selectCreateProvider('custom'); }
      })
    }.width('100%')

    if (this.createProvider === 'wechat') {
      HarmonyFormSectionHeader({ title: '企业微信接入模式' })
      Row({ space: 8 }) {
        NativeAdaptivePill({
          title: '自建应用 (App)',
          selected: this.createWechatMode === 'app',
          onTap: () => {
            this.createWechatMode = 'app';
            this.createConfigDraft = this.setDraftMapValue(this.createConfigDraft, 'WECHAT_MODE', 'app');
          }
        })
        NativeAdaptivePill({
          title: '智能机器人 (Bot)',
          selected: this.createWechatMode === 'bot',
          onTap: () => {
            this.createWechatMode = 'bot';
            this.createConfigDraft = this.setDraftMapValue(this.createConfigDraft, 'WECHAT_MODE', 'bot');
          }
        })
      }.width('100%')
    }

    HarmonyFormSectionHeader({ title: '连接基础与认证参数' })
    CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
      Column() {
        HarmonyFormInputRow({
          label: '连接名称',
          value: this.createName,
          placeholder: '例如：家庭通知机器人',
          onChange: (v: string) => { this.createName = v; }
        })
        if (this.createProvider === 'custom') {
          HarmonyFormDivider()
          HarmonyFormInputRow({
            label: '自定义类型',
            value: this.createCustomProvider,
            placeholder: '插件渠道标识',
            onChange: (v: string) => { this.createCustomProvider = v; }
          })
        }
        ForEach(providerConnectionFields(this.createProvider, this.createWechatMode), (spec: ChannelProviderFieldSpec) => {
          HarmonyFormDivider()
          if (spec.isBoolean) {
            HarmonyFormToggleRow({
              label: spec.label,
              checked: this.readMapBool(this.createConfigDraft, spec.key),
              onChange: (v: boolean) => {
                this.createConfigDraft = this.setDraftMapValue(this.createConfigDraft, spec.key, v);
              }
            })
          } else {
            HarmonyFormInputRow({
              label: spec.label,
              value: this.readMapString(this.createConfigDraft, spec.key),
              placeholder: spec.placeholder,
              isPassword: spec.secret,
              onChange: (v: string) => {
                this.createConfigDraft = this.setDraftMapValue(this.createConfigDraft, spec.key, v);
              }
            })
          }
        }, (spec: ChannelProviderFieldSpec) => `cr_fld_${this.createProvider}_${this.createWechatMode}_${spec.key}`)
      }.width('100%')
    }
  }

  /** 展示身份固定的连接配置。 */
  @Builder
  private buildConnectionTab() {
    if (this.currentConnection() !== null) {
      if (this.currentConnection()!.credentialStatus === 'verification_required') {
        CinematicPanel({ panelPadding: 12, cornerRadius: 14 }) {
          Text('警告：平台凭据身份待核验，该连接已暂停实际收发。请使用下方「凭据核验与轮换」重新提交有效凭据。')
            .fontSize(12.5).fontColor('#E84855').lineHeight(18).width('100%')
        }
      }

      CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
        Column() {
          HarmonyFormInputRow({
            label: '连接名称',
            value: this.connName,
            placeholder: '连接显示名称',
            onChange: (v: string) => { this.connName = v; }
          })
          HarmonyFormDivider()
          HarmonyFormToggleRow({
            label: '启用此共享连接',
            checked: this.connEnabled,
            onChange: (v: boolean) => { this.connEnabled = v; }
          })
        }.width('100%')
      }

      if (this.connLoading) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color(this.accentHex)
          Text('正在读取平台连接配置…').fontSize(12.5).fontColor(mpSecondaryText(this.isDark))
        }.width('100%')
      } else {
        if (providerConnectionFields(this.currentConnection()!.provider, this.connWechatMode).length > 0) {
          HarmonyFormSectionHeader({ title: '平台连接参数（受保护身份字段已锁定）' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              ForEach(providerConnectionFields(this.currentConnection()!.provider, this.connWechatMode), (spec: ChannelProviderFieldSpec, fIdx: number) => {
                if (fIdx > 0) { HarmonyFormDivider() }
                if (!this.connEditableFields.includes(spec.key) || (this.settings !== null && !this.settings.canEditProviderConfig)) {
                  Row({ space: 8 }) {
                    Text(spec.label).fontSize(14).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                    Text(spec.secret
                      ? '已锁定（通过凭据轮换修改）'
                      : (this.readMapString(this.connValues, spec.key) || '已锁定'))
                      .fontSize(13).fontColor(mpSecondaryText(this.isDark)).maxLines(1)
                  }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 })
                } else if (spec.isBoolean) {
                  HarmonyFormToggleRow({
                    label: spec.label,
                    checked: this.readMapBool(this.connValues, spec.key),
                    onChange: (v: boolean) => {
                      this.connValues = this.setDraftMapValue(this.connValues, spec.key, v);
                    }
                  })
                } else {
                  HarmonyFormInputRow({
                    label: spec.label,
                    value: this.readMapString(this.connValues, spec.key),
                    placeholder: spec.placeholder,
                    isPassword: spec.secret,
                    onChange: (v: string) => {
                      this.connValues = this.setDraftMapValue(this.connValues, spec.key, v);
                    }
                  })
                }
              }, (spec: ChannelProviderFieldSpec) => `ed_fld_${this.selectedId}_${spec.key}`)
            }.width('100%')
          }
        }

        if (this.currentCapabilities() !== null && this.currentCapabilities()!.inboundToken) {
          HarmonyFormSectionHeader({ title: '专用回调令牌（Inbound Token）' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            HarmonyFormInputRow({
              label: this.currentConnection()!.inboundTokenConfigured ? '更新回调令牌' : '设置回调令牌',
              value: this.connInboundToken,
              placeholder: '32-256 位随机密钥（留空保留现有配置）',
              isPassword: true,
              onChange: (v: string) => { this.connInboundToken = v; }
            })
          }
        }

        if (this.currentConnection()!.canRotateCredential) {
          HarmonyFormSectionHeader({ title: '同身份凭据核验与轮换' })
          CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
            Column({ space: 10 }) {
              HarmonyFormInputRow({
                label: '新凭据密钥',
                value: this.connRotateSecret,
                placeholder: '输入新的 Bot Token / App Secret',
                isPassword: true,
                onChange: (v: string) => { this.connRotateSecret = v; }
              })
              Button(this.connRotating ? '核验轮换中…' : '核验并轮换凭据')
                .width('100%').height(40).borderRadius(20)
                .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2C' : '18'))
                .fontColor(this.accentHex).fontWeight(FontWeight.Bold)
                .enabled(this.connReady && !this.connRotating && this.connRotateSecret.trim().length > 0)
                .onClick(() => { this.submitRotateCredential(); })
            }.width('100%')
          }
        }

        if (this.currentConnection()!.provider === 'apppush' && this.currentConnection()!.enabled &&
          this.readMapString(this.connValues, 'PUSH_RELAY_KEY').trim().length === 0) {
          Button('轮换 App 推送实例凭据')
            .width('100%').height(42).borderRadius(21)
            .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2C' : '18'))
            .fontColor(this.accentHex).fontWeight(FontWeight.Bold)
            .enabled(!this.busy)
            .onClick(() => { this.submitRotateAppPush(); })
        }

        if (this.currentConnection()!.provider === 'wechatclawbot' ||
          (this.currentCapabilities() !== null && this.currentCapabilities()!.loginManagement)) {
          HarmonyFormSectionHeader({ title: '微信客服扫码登录管理' })
          CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Text('连接状态').fontSize(14).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                NativeAdaptiveBadge({
                  text: this.clawConnected ? `已连接${this.clawAccountId ? ' · ' + this.clawAccountId : ''}` : (this.clawQrStatus || '未登录'),
                  tintHex: this.clawConnected ? '#34C759' : '#F29B38'
                })
              }.width('100%')

              if (!this.clawConnected && this.clawQrContent.length > 0) {
                if (isDirectQrImageSource(this.clawQrContent)) {
                  Image(this.clawQrContent).width(196).height(196).borderRadius(12).backgroundColor(Color.White).padding(8)
                } else {
                  QRCode(this.clawQrContent).width(196).height(196).backgroundColor(Color.White).padding(8).borderRadius(12)
                }
                Text('请使用微信扫码确认登录，状态将每 3 秒自动刷新')
                  .fontSize(12).fontColor(mpSecondaryText(this.isDark)).textAlign(TextAlign.Center)
              }

              Row({ space: 10 }) {
                Button(this.clawLoading ? '处理中…' : '刷新二维码')
                  .layoutWeight(1).height(38).borderRadius(19)
                  .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '2C' : '18'))
                  .fontColor(this.accentHex).fontSize(13).fontWeight(FontWeight.Medium)
                  .enabled(!this.clawLoading)
                  .onClick(() => { this.runClawBotAction('refresh_qrcode'); })
                Button('退出登录')
                  .layoutWeight(1).height(38).borderRadius(19)
                  .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                  .fontColor('#E84855').fontSize(13).fontWeight(FontWeight.Medium)
                  .enabled(!this.clawLoading)
                  .onClick(() => { this.runClawBotAction('logout'); })
              }.width('100%')
            }.alignItems(HorizontalAlign.Center).width('100%')
          }
        }
      }
    }
  }

  /** 展示通知范围和规则。 */
  @Builder
  private buildNotificationTab() {
    CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
      HarmonyFormToggleRow({
        label: '启用事件通知投递',
        checked: this.notifEnabled,
        onChange: (v: boolean) => { this.notifEnabled = v; }
      })
    }

    if (this.notifUsesRules) {
      Row() {
        HarmonyFormSectionHeader({ title: `投递规则 (${this.notifRules.length})` })
        Blank()
        if (this.notifRuleEditIdx === -1) {
          Button('+ 新增规则')
            .height(30).padding({ left: 12, right: 12 }).borderRadius(15)
            .fontSize(12).fontWeight(FontWeight.Medium)
            .backgroundColor(this.accentHex).fontColor(Color.White)
            .onClick(() => { this.openNotifRuleEditor(-2); })
        }
      }.width('100%')

      if (this.notifRuleEditIdx !== -1) {
        this.buildNotifRuleForm()
      } else if (this.notifRules.length === 0) {
        CinematicPanel({ panelPadding: 16, cornerRadius: 16 }) {
          Text('暂无投递规则，点击右上角「+ 新增规则」添加。')
            .fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).width('100%').textAlign(TextAlign.Center)
        }
      } else {
        ForEach(this.notifRules, (rule: MpNotificationRule, rIdx: number) => {
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Row({ space: 8 }) {
              Column({ space: 4 }) {
                Row({ space: 6 }) {
                  Text(rule.name || `规则 ${rIdx + 1}`)
                    .fontSize(14.5).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                  NativeAdaptiveBadge({
                    text: rule.enabled ? notificationTargetKindLabel(rule.kind) : '已停用',
                    tintHex: rule.enabled ? '#34C759' : '#8E8E93'
                  })
                }
                Text(`${rule.target ? rule.target + ' · ' : ''}${visibleChannelMessages(rule.messageTypes, this.resourceSearchEnable, this.appAgentEnabled).join('、') || '未选类型'}`)
                  .fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(2)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .onClick(() => { this.openNotifRuleEditor(rIdx); })

              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
              }
              .width(40).height(40).backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
              .accessibilityText('删除通知规则')
              .onClick(() => {
                this.notifRules = this.notifRules.filter((_item: MpNotificationRule, i: number) => i !== rIdx);
              })
            }.width('100%')
          }
        }, (rule: MpNotificationRule, rIdx: number) => `nrule_${rIdx}_${rule.name}_${rule.enabled}_${rule.kind}`)
      }
    } else {
      Row() {
        HarmonyFormSectionHeader({ title: `启用消息类型（已选 ${visibleChannelMessages(this.notifMessageTypes, this.resourceSearchEnable, this.appAgentEnabled).length} 项）` })
        Blank()
        Text(this.allMessagesSelected() ? '清空' : '全选')
          .fontSize(12.5).fontColor(this.accentHex)
          .onClick(() => {
            const avail = visibleChannelMessages(CHANNEL_MESSAGE_TYPES, this.resourceSearchEnable, this.appAgentEnabled);
            this.notifMessageTypes = toggleVisibleMessages(this.notifMessageTypes, avail);
          })
      }.width('100%')
      CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
          ForEach(visibleChannelMessages(CHANNEL_MESSAGE_TYPES, this.resourceSearchEnable, this.appAgentEnabled), (mt: string) => {
            NativeAdaptivePill({
              title: mt,
              selected: this.notifMessageTypes.includes(mt),
              onTap: () => { this.notifMessageTypes = this.toggleStringInList(this.notifMessageTypes, mt); }
            })
          }, (mt: string) => `nmt_${mt}`)
        }.width('100%')
      }
    }
  }

  /** 编辑单条投递规则。 */
  @Builder
  private buildNotifRuleForm() {
    CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
      Column({ space: 12 }) {
        Text(this.notifRuleEditIdx >= 0 ? '编辑投递规则' : '新增投递规则')
          .fontSize(14.5).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
        HarmonyFormInputRow({
          label: '规则名称',
          value: this.draftRuleName,
          placeholder: '例如：入库通知',
          onChange: (v: string) => { this.draftRuleName = v; }
        })
        HarmonyFormToggleRow({
          label: '启用此规则',
          checked: this.draftRuleEnabled,
          onChange: (v: boolean) => { this.draftRuleEnabled = v; }
        })

        Text('接收对象类型').fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).width('100%')
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
          ForEach(this.allowedTargetKinds(), (kind: string) => {
            NativeAdaptivePill({
              title: notificationTargetKindLabel(kind),
              selected: this.draftRuleKind === kind,
              onTap: () => {
                this.draftRuleKind = kind;
                this.draftRuleTarget = '';
                this.draftRuleThreadId = '';
                this.draftRuleAudiences = kind === 'all' ? ['all'] : [];
              }
            })
          }, (kind: string) => `rk_${kind}`)
        }.width('100%')

        if (notificationTargetNeedsAddress(this.draftRuleKind)) {
          if (this.draftRuleKind === 'account' && this.ruleAccounts.length > 0) {
            Text('选择目标账号').fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).width('100%')
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
              ForEach(this.ruleAccounts, (acc: MpNotificationRuleAccount) => {
                NativeAdaptivePill({
                  title: acc.name,
                  selected: this.draftRuleTarget === acc.identity,
                  onTap: () => { this.draftRuleTarget = acc.identity; }
                })
              }, (acc: MpNotificationRuleAccount) => `racc_${acc.identity}`)
            }.width('100%')
          } else {
            HarmonyFormInputRow({
              label: this.draftRuleKind === 'conversation' ? '群组/会话 ID' : '目标用户/账号 ID',
              value: this.draftRuleTarget,
              placeholder: '输入精确平台 ID',
              onChange: (v: string) => { this.draftRuleTarget = v; }
            })
          }
        }

        if (this.currentCapabilities() !== null && this.currentCapabilities()!.threadId && this.draftRuleKind === 'conversation') {
          HarmonyFormInputRow({
            label: '话题/线程 ID（选填）',
            value: this.draftRuleThreadId,
            placeholder: 'Topic / Thread ID',
            onChange: (v: string) => { this.draftRuleThreadId = v; }
          })
        }

        Text('通知范围（空选表示跟随全局范围）').fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).width('100%')
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
          ForEach(allowedAudiencesForTargetKind(this.draftRuleKind), (aud: string) => {
            NativeAdaptivePill({
              title: notificationAudienceLabel(aud),
              selected: this.draftRuleAudiences.includes(aud),
              onTap: () => {
                this.draftRuleAudiences = this.toggleStringInList(this.draftRuleAudiences, aud);
              }
            })
          }, (aud: string) => `raud_${this.draftRuleKind}_${aud}`)
        }.width('100%')

        Text('消息类型（至少选 1 项）').fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).width('100%')
        Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
          ForEach(visibleChannelMessages(CHANNEL_MESSAGE_TYPES, this.resourceSearchEnable, this.appAgentEnabled), (mt: string) => {
            NativeAdaptivePill({
              title: mt,
              selected: this.draftRuleMsgTypes.includes(mt),
              onTap: () => { this.draftRuleMsgTypes = this.toggleStringInList(this.draftRuleMsgTypes, mt); }
            })
          }, (mt: string) => `rmt_${mt}`)
        }.width('100%')

        HarmonyFormToggleRow({
          label: '限定发送时间窗口',
          checked: this.draftRuleUseSendTime,
          onChange: (v: boolean) => { this.draftRuleUseSendTime = v; }
        })
        if (this.draftRuleUseSendTime) {
          Row({ space: 10 }) {
            TextInput({ text: this.draftRuleStartTime, placeholder: '08:00' })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
              .layoutWeight(1).height(38).borderRadius(10)
              .onChange((v: string) => { this.draftRuleStartTime = v; })
            Text('至').fontSize(13).fontColor(mpSecondaryText(this.isDark))
            TextInput({ text: this.draftRuleEndTime, placeholder: '22:00' })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
              .layoutWeight(1).height(38).borderRadius(10)
              .onChange((v: string) => { this.draftRuleEndTime = v; })
          }.width('100%')
        }

        HarmonyFormToggleRow({
          label: '仅无已绑定目标时兜底生效',
          checked: this.draftRuleFallbackOnly,
          onChange: (v: boolean) => { this.draftRuleFallbackOnly = v; }
        })

        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1).height(38).borderRadius(19)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).fontColor(mpPrimaryText(this.isDark))
            .onClick(() => { this.notifRuleEditIdx = -1; })
          Button('应用规则')
            .layoutWeight(1).height(38).borderRadius(19)
            .backgroundColor(this.accentHex).fontColor(Color.White).fontWeight(FontWeight.Bold)
            .onClick(() => { this.commitDraftNotifRule(); })
        }.width('100%')
      }.width('100%')
    }
  }

  /** 展示接入和自动下载策略。 */
  @Builder
  private buildInteractionTab() {
    CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
      HarmonyFormToggleRow({
        label: '启用机器人交互',
        checked: this.interEnabled,
        onChange: (v: boolean) => { this.interEnabled = v; }
      })
    }

    if (this.currentCapabilities() !== null && this.currentCapabilities()!.interactionForm === 'discord-command') {
      HarmonyFormSectionHeader({ title: 'Discord 命令注册作用域' })
      CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
        HarmonyFormInputRow({
          label: '服务器 Guild ID',
          value: this.interGuildId,
          placeholder: '留空注册全局命令，填写则仅指定服务器即时生效',
          onChange: (v: string) => { this.interGuildId = v; }
        })
      }
    }

    HarmonyFormSectionHeader({ title: '机器人接入策略' })
    Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
      ForEach(CHANNEL_ADMISSION_OPTIONS.filter((opt: ChannelLabeledOption) => this.allowedAdmissionModes().includes(opt.value)), (opt: ChannelLabeledOption) => {
        NativeAdaptivePill({
          title: opt.label,
          selected: this.interAdmission === opt.value,
          onTap: () => { this.interAdmission = opt.value; }
        })
      }, (opt: ChannelLabeledOption) => `iadm_${opt.value}`)
    }.width('100%')

    if (this.interAdmission === 'manual_rules' || this.interAdmission === 'rules') {
      Row() {
        HarmonyFormSectionHeader({ title: `准入规则 (${this.interAdmissionRules.length})` })
        Blank()
        if (this.interRuleEditorMode.length === 0) {
          Button('+ 新增准入')
            .height(28).padding({ left: 10, right: 10 }).borderRadius(14).fontSize(12)
            .backgroundColor(this.accentHex).fontColor(Color.White)
            .onClick(() => { this.openInterRuleEditor('admission', -2); })
        }
      }.width('100%')

      if (this.interRuleEditorMode === 'admission') {
        this.buildInterRuleForm()
      } else {
        ForEach(this.interAdmissionRules, (r: MpAdmissionRule, idx: number) => {
          CinematicPanel({ panelPadding: 12, cornerRadius: 14 }) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text(`${r.name || interactionRuleKindLabel(r.kind)}${r.target ? ' · ' + r.target : ''}`)
                  .fontSize(14).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                Text(`权限：${visibleChannelScopes(r.scopes, this.resourceSearchEnable).map((s: string) => scopeDisplayLabel(s)).join('、')}`)
                  .fontSize(12).fontColor(mpSecondaryText(this.isDark))
              }.alignItems(HorizontalAlign.Start).layoutWeight(1).onClick(() => { this.openInterRuleEditor('admission', idx); })
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
              }
              .width(40).height(40).backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
              .accessibilityText('删除交互准入规则')
              .onClick(() => {
                this.interAdmissionRules = this.interAdmissionRules.filter((_item: MpAdmissionRule, i: number) => i !== idx);
              })
            }.width('100%')
          }
        }, (r: MpAdmissionRule, idx: number) => `adm_r_${idx}_${r.kind}_${r.target ?? ''}`)
      }
    }

    if (this.resourceSearchEnable) {
      HarmonyFormSectionHeader({ title: '搜索自动择优下载' })
      Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
        ForEach(CHANNEL_AUTO_DOWNLOAD_OPTIONS.filter((opt: ChannelLabeledOption) => opt.value !== 'specified' || this.allowedInteractionRuleKinds().length > 0), (opt: ChannelLabeledOption) => {
          NativeAdaptivePill({
            title: opt.label,
            selected: this.interAutoDownload === opt.value,
            onTap: () => { this.interAutoDownload = opt.value; }
          })
        }, (opt: ChannelLabeledOption) => `iadl_${opt.value}`)
      }.width('100%')

      if (this.interAutoDownload === 'specified') {
        Row() {
          HarmonyFormSectionHeader({ title: `自动下载匹配规则 (${this.interAutoDownloadRules.length})` })
          Blank()
          if (this.interRuleEditorMode.length === 0) {
            Button('+ 新增规则')
              .height(28).padding({ left: 10, right: 10 }).borderRadius(14).fontSize(12)
              .backgroundColor(this.accentHex).fontColor(Color.White)
              .onClick(() => { this.openInterRuleEditor('download', -2); })
          }
        }.width('100%')

        if (this.interRuleEditorMode === 'download') {
          this.buildInterRuleForm()
        } else {
          ForEach(this.interAutoDownloadRules, (r: MpInteractionMatch, idx: number) => {
            CinematicPanel({ panelPadding: 12, cornerRadius: 14 }) {
              Row({ space: 8 }) {
                Text(`${r.name || interactionRuleKindLabel(r.kind)}${r.target ? ' · ' + r.target : ''}`)
                  .fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  .onClick(() => { this.openInterRuleEditor('download', idx); })
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#E84855'])
                }
                .width(40).height(40).backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
                .accessibilityText('删除自动下载规则')
                .onClick(() => {
                  this.interAutoDownloadRules = this.interAutoDownloadRules.filter((_item: MpInteractionMatch, i: number) => i !== idx);
                })
              }.width('100%')
            }
          }, (r: MpInteractionMatch, idx: number) => `dl_r_${idx}_${r.kind}_${r.target ?? ''}`)
        }
      }
    }
  }

  /** 编辑准入或下载规则。 */
  @Builder
  private buildInterRuleForm() {
    CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
      Column({ space: 10 }) {
        HarmonyFormInputRow({
          label: '规则备注',
          value: this.draftInterName,
          placeholder: '选填',
          onChange: (v: string) => { this.draftInterName = v; }
        })
        Text('匹配条件类型').fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).width('100%')
        Row({ space: 8 }) {
          ForEach(this.allowedInteractionRuleKinds(), (k: string) => {
            NativeAdaptivePill({
              title: interactionRuleKindLabel(k),
              selected: this.draftInterKind === k,
              onTap: () => {
                this.draftInterKind = k;
                if (k === 'private') { this.draftInterTarget = ''; }
              }
            })
          }, (k: string) => `irk_${k}`)
        }.width('100%')
        if (this.draftInterKind !== 'private') {
          HarmonyFormInputRow({
            label: this.draftInterKind === 'group' ? '群组 ID' : '用户 ID',
            value: this.draftInterTarget,
            placeholder: '输入精确平台 ID',
            onChange: (v: string) => { this.draftInterTarget = v; }
          })
        }
        if (this.interRuleEditorMode === 'admission') {
          Text('授予能力范围').fontSize(12.5).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            ForEach(CHANNEL_SCOPE_OPTIONS.filter((opt: ChannelLabeledOption) => visibleChannelScopes([opt.value], this.resourceSearchEnable).length > 0), (sc: ChannelLabeledOption) => {
              NativeAdaptivePill({
                title: sc.label,
                selected: this.draftInterScopes.includes(sc.value),
                onTap: () => { this.draftInterScopes = this.toggleStringInList(this.draftInterScopes, sc.value); }
              })
            }, (sc: ChannelLabeledOption) => `irsc_${sc.value}`)
          }.width('100%')
        }
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1).height(36).borderRadius(18)
            .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).fontColor(mpPrimaryText(this.isDark))
            .onClick(() => { this.interRuleEditorMode = ''; })
          Button('应用')
            .layoutWeight(1).height(36).borderRadius(18)
            .backgroundColor(this.accentHex).fontColor(Color.White).fontWeight(FontWeight.Bold)
            .onClick(() => { this.commitDraftInterRule(); })
        }.width('100%')
      }.width('100%')
    }
  }

  /** 完整读取后展示全局通知设置。 */
  @Builder
  private buildGlobalView() {
    if (this.globalLoading) {
      Row({ space: 8 }) {
        LoadingProgress().width(20).height(20).color(this.accentHex)
        Text('正在加载全局通知设置…').fontSize(13).fontColor(mpSecondaryText(this.isDark))
      }.width('100%')
    } else if (!this.globalReady) {
      Button('重试').onClick(() => { this.openGlobalView(); })
    } else {
      HarmonyFormSectionHeader({ title: '全局发送时段（系统时区）' })
      ForEach(this.globalWindows, (item: MpNotificationSendTime, index: number) => {
        CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
          Column() {
            HarmonyFormInputRow({
              label: '开始时间', value: this.globalWindows[index]?.start ?? '', placeholder: '00:00',
              onChange: (v: string) => { this.updateWindow(index, true, v); }
            })
            HarmonyFormDivider()
            HarmonyFormInputRow({
              label: '结束时间', value: this.globalWindows[index]?.end ?? '', placeholder: '23:59',
              onChange: (v: string) => { this.updateWindow(index, false, v); }
            })
            if (this.globalWindows.length > 1) {
              Button('移除时段').type(ButtonType.Normal).backgroundColor(Color.Transparent)
                .fontColor(Color.Red).onClick(() => {
                  this.globalWindows = this.globalWindows.filter((entry: MpNotificationSendTime, i: number) => i !== index);
                  this.trackGlobal();
                })
            }
          }.width('100%')
        }
      }, (item: MpNotificationSendTime, index: number) => index.toString())
      Button('添加时段').onClick(() => {
        const windows = this.globalWindows.slice();
        windows.push({ start: '08:00', end: '18:00' });
        this.globalWindows = windows;
        this.trackGlobal();
      })

      HarmonyFormSectionHeader({ title: '消息类型通知范围与无用户回退策略' })
      Column({ space: 10 }) {
        ForEach(this.globalSwitches, (sw: MpNotificationSwitchItem, sIdx: number) => {
          if (visibleChannelMessages([sw.type], this.resourceSearchEnable, this.appAgentEnabled).length > 0) {
          CinematicPanel({ panelPadding: 14, cornerRadius: 16 }) {
            Column({ space: 8 }) {
              Text(sw.type).fontSize(14.5).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark)).width('100%')
              Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                ForEach(GLOBAL_SWITCH_ACTION_OPTIONS, (opt: ChannelLabeledOption) => {
                  NativeAdaptivePill({
                    title: opt.label,
                    selected: this.displayScope(sw.action) === opt.value,
                    onTap: () => { this.updateGlobalSwitchAction(sIdx, opt.value); }
                  })
                }, (opt: ChannelLabeledOption) => `gact_${sw.type}_${opt.value}`)
              }.width('100%')

              if (!['all', 'user', 'admin', 'user,admin'].includes(this.displayScope(sw.action))) {
                Text('原有范围 ' + sw.action).fontSize(12).fontColor(mpSecondaryText(this.isDark))
              }
              if (globalSwitchHasPersonalScope(sw.action)) {
                Row({ space: 8 }) {
                  Text('无操作用户时').fontSize(12).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
                  ForEach(GLOBAL_MISSING_USER_OPTIONS, (mo: ChannelLabeledOption) => {
                    NativeAdaptivePill({
                      title: mo.label,
                      selected: sw.missingUser === mo.value,
                      onTap: () => { this.updateGlobalSwitchMissingUser(sIdx, mo.value); }
                    })
                  }, (mo: ChannelLabeledOption) => `gmu_${sw.type}_${mo.value}`)
                }.width('100%')
              }
            }.width('100%')
          }
          }
        }, (sw: MpNotificationSwitchItem) => `gsw_${sw.type}_${sw.action}_${sw.missingUser}`)
      }.width('100%')
    }
  }
}
