import {
  MpAdmissionRule,
  MpChannelConnectionInfo,
  MpChannelSettings,
  MpInteractionMatch,
  MpNotificationRule,
  MpNotificationSwitchItem
} from '@moviepilot/core_rust_bridge';

/** 共享渠道连接平台配置字段描述。 */
export interface ChannelProviderFieldSpec {
  key: string;
  label: string;
  placeholder: string;
  secret: boolean;
  isBoolean: boolean;
  isNumber: boolean;
}

/** 键值显示选项。 */
export interface ChannelLabeledOption {
  value: string;
  label: string;
}

/** V3 全部 9 类事件通知类型（含智能体）。 */
export const CHANNEL_MESSAGE_TYPES: string[] = [
  '资源下载',
  '整理入库',
  '订阅',
  '站点',
  '媒体服务器',
  '手动处理',
  '插件',
  '智能体',
  '其它'
];

/** 按实例公开能力筛选通知选项；只处理已知分类，保留扩展类型。 */
export function visibleChannelMessages(types: string[], resources: boolean, assistant: boolean): string[] {
  return types.filter((type: string) => (resources || (type !== '站点' && type !== '资源下载')) &&
    (assistant || type !== '智能体'));
}

/** 新建、批量审批和权限展示遵循相同范围；原有授权中的隐藏权限不做改写。 */
export function visibleChannelScopes(scopes: string[], resources: boolean): string[] {
  return scopes.filter((scope: string) => resources || (scope !== 'download' && scope !== 'search'));
}

/** 批量选择只影响当前可见的事件，保留扩展项和已隐藏的设置。 */
export function toggleVisibleMessages(selected: string[], available: string[]): string[] {
  if (available.every((item: string) => selected.includes(item))) {
    return selected.filter((item: string) => !available.includes(item));
  }
  return selected.concat(available.filter((item: string) => !selected.includes(item)));
}

/** 内置通知渠道类型及中文名称回退。 */
export const BUILTIN_CHANNEL_PROVIDERS: ChannelLabeledOption[] = [
  { value: 'wechat', label: '企业微信' },
  { value: 'wechatclawbot', label: '微信客服' },
  { value: 'telegram', label: 'Telegram' },
  { value: 'feishu', label: '飞书' },
  { value: 'slack', label: 'Slack' },
  { value: 'discord', label: 'Discord' },
  { value: 'synologychat', label: 'Synology Chat' },
  { value: 'dingtalk', label: '钉钉' },
  { value: 'vocechat', label: 'VoceChat' },
  { value: 'qqbot', label: 'QQ机器人' },
  { value: 'apppush', label: 'App 推送' },
  { value: 'webpush', label: '浏览器推送' }
];

/** 机器人交互与授权能力范围选项。 */
export const CHANNEL_SCOPE_OPTIONS: ChannelLabeledOption[] = [
  { value: 'search', label: '搜索' },
  { value: 'subscribe', label: '订阅' },
  { value: 'download', label: '下载' },
  { value: 'schedule', label: '定时任务' }
];

/** 机器人接入策略选项。 */
export const CHANNEL_ADMISSION_OPTIONS: ChannelLabeledOption[] = [
  { value: 'manual', label: '人工审批' },
  { value: 'manual_rules', label: '审批 + 规则' },
  { value: 'rules', label: '仅规则准入' },
  { value: 'open', label: '开放接入' }
];

/** 交互自动下载选项。 */
export const CHANNEL_AUTO_DOWNLOAD_OPTIONS: ChannelLabeledOption[] = [
  { value: 'off', label: '关闭' },
  { value: 'specified', label: '指定用户/群组' },
  { value: 'all', label: '全部允许' }
];

/** 全局通知范围选项（对应 `NotificationSwitchs.action`）。 */
export const GLOBAL_SWITCH_ACTION_OPTIONS: ChannelLabeledOption[] = [
  { value: 'user', label: '仅操作用户' },
  { value: 'admin', label: '仅管理员' },
  { value: 'user,admin', label: '用户与管理员' },
  { value: 'all', label: '所有用户' }
];

/** 全局无操作用户回退策略（对应 `NotificationSwitchs.missing_user`）。 */
export const GLOBAL_MISSING_USER_OPTIONS: ChannelLabeledOption[] = [
  { value: 'admin', label: '发给管理员' },
  { value: 'skip', label: '跳过发送' }
];

/** 格式化渠道绑定命令文本（对标 V3 `绑定账号 <code>`）。 */
export function formatBindingCommand(code: string): string {
  const clean = code.trim();
  return clean.length > 0 ? `绑定账号 ${clean}` : '';
}

/** 构造默认 9 项全局通知开关列表。 */
export function defaultGlobalNotificationSwitches(): MpNotificationSwitchItem[] {
  return [
    { type: '资源下载', action: 'all', missingUser: 'admin' },
    { type: '整理入库', action: 'all', missingUser: 'admin' },
    { type: '订阅', action: 'all', missingUser: 'admin' },
    { type: '站点', action: 'admin', missingUser: 'admin' },
    { type: '媒体服务器', action: 'admin', missingUser: 'admin' },
    { type: '手动处理', action: 'admin', missingUser: 'admin' },
    { type: '插件', action: 'admin', missingUser: 'admin' },
    { type: '智能体', action: 'admin', missingUser: 'admin' },
    { type: '其它', action: 'admin', missingUser: 'admin' }
  ];
}

/** 合并服务端已保存与默认 9 项全局通知开关，补齐新增事件类型。 */
export function mergeGlobalNotificationSwitches(saved: MpNotificationSwitchItem[]): MpNotificationSwitchItem[] {
  const defaults = defaultGlobalNotificationSwitches();
  if (saved.length === 0) {
    return defaults;
  }
  const out: MpNotificationSwitchItem[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < saved.length; i++) {
    const item = saved[i];
    out.push({
      type: item.type,
      action: item.action || 'admin',
      missingUser: item.missingUser || 'admin'
    });
    seen.add(item.type);
  }
  for (let i = 0; i < defaults.length; i++) {
    if (!seen.has(defaults[i].type)) {
      out.push(defaults[i]);
    }
  }
  return out;
}

/** 判断全局开关是否包含个人用户范围（控制 `missing_user` 可编辑状态）。 */
export function globalSwitchHasPersonalScope(action: string): boolean {
  const parts = action.split(',');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i].trim() === 'user') { return true; }
  }
  return false;
}

/** 解析渠道提供方的中文显示名称。 */
export function channelProviderDisplayName(provider: string, providers?: Record<string, string>): string {
  const key = (provider ?? '').trim();
  if (providers && providers[key] && providers[key].trim().length > 0) {
    return providers[key].trim();
  }
  for (let i = 0; i < BUILTIN_CHANNEL_PROVIDERS.length; i++) {
    if (BUILTIN_CHANNEL_PROVIDERS[i].value === key) {
      return BUILTIN_CHANNEL_PROVIDERS[i].label;
    }
  }
  return key.length > 0 ? key : '自定义渠道';
}

/** 合并服务端公布与内置提供方目录，用于新增连接选择。 */
export function availableChannelProviders(providers?: Record<string, string>): ChannelLabeledOption[] {
  const seen = new Set<string>();
  const out: ChannelLabeledOption[] = [];
  for (let i = 0; i < BUILTIN_CHANNEL_PROVIDERS.length; i++) {
    const item = BUILTIN_CHANNEL_PROVIDERS[i];
    seen.add(item.value);
    const label = providers && providers[item.value] ? providers[item.value] : item.label;
    out.push({ value: item.value, label: label });
  }
  if (providers) {
    const keys = Object.keys(providers);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      if (!seen.has(k) && k !== 'custom') {
        seen.add(k);
        out.push({ value: k, label: providers[k] || k });
      }
    }
  }
  return out;
}

/** 按 `orders.notification` 对共享连接列表排序。 */
export function orderedChannelConnections(settings: MpChannelSettings | null): MpChannelConnectionInfo[] {
  if (!settings) { return []; }
  const order = settings.orders['notification'] ?? [];
  if (order.length === 0) {
    return settings.connections.slice();
  }
  const rankMap = new Map<string, number>();
  for (let i = 0; i < order.length; i++) {
    rankMap.set(order[i], i);
  }
  const copy = settings.connections.slice();
  copy.sort((a: MpChannelConnectionInfo, b: MpChannelConnectionInfo) => {
    const ra = rankMap.has(a.id) ? (rankMap.get(a.id) ?? order.length) : order.length;
    const rb = rankMap.has(b.id) ? (rankMap.get(b.id) ?? order.length) : order.length;
    return ra - rb;
  });
  return copy;
}

/** 返回指定渠道的连接专属配置字段列表（严格对齐 Web `connectionOnly` 表单）。 */
export function providerConnectionFields(provider: string, wechatMode: string = 'app'): ChannelProviderFieldSpec[] {
  if (provider === 'wechat') {
    if (wechatMode === 'bot') {
      return [
        { key: 'WECHAT_BOT_ID', label: '机器人 ID', placeholder: '企业微信智能机器人 ID', secret: false, isBoolean: false, isNumber: false },
        { key: 'WECHAT_BOT_SECRET', label: '机器人 Secret', placeholder: '企业微信智能机器人密钥', secret: true, isBoolean: false, isNumber: false },
        { key: 'WECHAT_BOT_WS_URL', label: 'WebSocket 地址', placeholder: 'wss://openws.work.weixin.qq.com', secret: false, isBoolean: false, isNumber: false }
      ];
    }
    return [
      { key: 'WECHAT_CORPID', label: '企业 ID (CorpID)', placeholder: 'wwxxxxxxxxxxxxxxxx', secret: false, isBoolean: false, isNumber: false },
      { key: 'WECHAT_APP_ID', label: '应用 AgentID', placeholder: '1000002', secret: false, isBoolean: false, isNumber: false },
      { key: 'WECHAT_APP_SECRET', label: '应用 Secret', placeholder: '应用密钥', secret: true, isBoolean: false, isNumber: false },
      { key: 'WECHAT_PROXY', label: '代理地址', placeholder: 'https://qyapi.weixin.qq.com', secret: false, isBoolean: false, isNumber: false },
      { key: 'WECHAT_TOKEN', label: '回调 Token', placeholder: '选填，交互回调 Token', secret: true, isBoolean: false, isNumber: false },
      { key: 'WECHAT_ENCODING_AESKEY', label: 'EncodingAESKey', placeholder: '选填，回调加密密钥', secret: true, isBoolean: false, isNumber: false }
    ];
  }
  if (provider === 'wechatclawbot') {
    return [
      { key: 'WECHATCLAWBOT_BASE_URL', label: '接口地址', placeholder: 'https://ilinkai.weixin.qq.com', secret: false, isBoolean: false, isNumber: false },
      { key: 'WECHATCLAWBOT_POLL_TIMEOUT', label: '轮询超时（秒）', placeholder: '25', secret: false, isBoolean: false, isNumber: true }
    ];
  }
  if (provider === 'feishu') {
    return [
      { key: 'FEISHU_APP_ID', label: 'App ID', placeholder: 'cli_xxxxxxxx', secret: false, isBoolean: false, isNumber: false },
      { key: 'FEISHU_APP_SECRET', label: 'App Secret', placeholder: '飞书应用密钥', secret: true, isBoolean: false, isNumber: false }
    ];
  }
  if (provider === 'telegram') {
    return [
      { key: 'TELEGRAM_TOKEN', label: 'Bot Token', placeholder: '123456:ABC-DEF...', secret: true, isBoolean: false, isNumber: false },
      { key: 'API_URL', label: '自定义 API 地址', placeholder: '选填，默认 https://api.telegram.org', secret: false, isBoolean: false, isNumber: false }
    ];
  }
  if (provider === 'slack') {
    return [
      { key: 'SLACK_OAUTH_TOKEN', label: 'Bot OAuth Token', placeholder: 'xoxb-...', secret: true, isBoolean: false, isNumber: false },
      { key: 'SLACK_APP_TOKEN', label: 'App-Level Token', placeholder: 'xapp-...', secret: true, isBoolean: false, isNumber: false }
    ];
  }
  if (provider === 'discord') {
    return [
      { key: 'DISCORD_BOT_TOKEN', label: 'Bot Token', placeholder: 'Discord 机器人令牌', secret: true, isBoolean: false, isNumber: false }
    ];
  }
  if (provider === 'synologychat') {
    return [
      { key: 'SYNOLOGYCHAT_WEBHOOK', label: 'Webhook URL', placeholder: 'https://nas/webapi/entry.cgi?...', secret: false, isBoolean: false, isNumber: false },
      { key: 'SYNOLOGYCHAT_TOKEN', label: '回调令牌', placeholder: '选填，交互验证令牌', secret: true, isBoolean: false, isNumber: false },
      { key: 'SYNOLOGYCHAT_DETAIL_LINK', label: '消息附带详情链接', placeholder: '', secret: false, isBoolean: true, isNumber: false }
    ];
  }
  if (provider === 'dingtalk') {
    return [
      { key: 'DINGTALK_WEBHOOK', label: 'Webhook URL', placeholder: 'https://oapi.dingtalk.com/robot/send?...', secret: false, isBoolean: false, isNumber: false },
      { key: 'DINGTALK_SECRET', label: '加签密钥', placeholder: 'SEC...', secret: true, isBoolean: false, isNumber: false }
    ];
  }
  if (provider === 'vocechat') {
    return [
      { key: 'VOCECHAT_HOST', label: '服务地址', placeholder: 'https://vocechat.example.com', secret: false, isBoolean: false, isNumber: false },
      { key: 'VOCECHAT_API_KEY', label: 'API Key', placeholder: '机器人 API Key', secret: true, isBoolean: false, isNumber: false }
    ];
  }
  if (provider === 'qqbot') {
    return [
      { key: 'QQ_APP_ID', label: 'AppID', placeholder: 'QQ 开放平台 AppID', secret: false, isBoolean: false, isNumber: false },
      { key: 'QQ_APP_SECRET', label: 'AppSecret', placeholder: 'QQ 开放平台密钥', secret: true, isBoolean: false, isNumber: false }
    ];
  }
  if (provider === 'apppush') {
    return [
      { key: 'PUSH_SERVER_URL', label: '推送中继服务地址', placeholder: '留空使用官方推送服务', secret: false, isBoolean: false, isNumber: false },
      { key: 'PUSH_RELAY_KEY', label: '手动中继密钥（选填）', placeholder: '自建推送中继时填写', secret: true, isBoolean: false, isNumber: false }
    ];
  }
  return [];
}

/** 为新建或加载的连接草稿补齐平台默认值。 */
export function applyProviderConfigDefaults(provider: string, source: Record<string, Object>): Record<string, Object> {
  const out: Record<string, Object> = {};
  const keys = Object.keys(source);
  for (let i = 0; i < keys.length; i++) {
    out[keys[i]] = source[keys[i]];
  }
  if (provider === 'wechat') {
    if (!out['WECHAT_MODE']) { out['WECHAT_MODE'] = 'app'; }
    if (!out['WECHAT_BOT_WS_URL']) { out['WECHAT_BOT_WS_URL'] = 'wss://openws.work.weixin.qq.com'; }
  } else if (provider === 'wechatclawbot') {
    if (!out['WECHATCLAWBOT_BASE_URL']) { out['WECHATCLAWBOT_BASE_URL'] = 'https://ilinkai.weixin.qq.com'; }
    if (out['WECHATCLAWBOT_POLL_TIMEOUT'] === undefined || out['WECHATCLAWBOT_POLL_TIMEOUT'] === '') {
      out['WECHATCLAWBOT_POLL_TIMEOUT'] = 25;
    }
  } else if (provider === 'synologychat') {
    if (out['SYNOLOGYCHAT_DETAIL_LINK'] === undefined) {
      out['SYNOLOGYCHAT_DETAIL_LINK'] = false;
    }
  }
  return out;
}

/** 构造提交到后端的 `provider_config`：编辑时严格仅提交 `editableFields` 白名单内的字段。 */
export function buildEditableProviderConfig(
  provider: string,
  draft: Record<string, Object>,
  editableFields: string[] | null,
  wechatMode: string = 'app'
): Record<string, Object> {
  const specs = providerConnectionFields(provider, wechatMode);
  const specMap = new Map<string, ChannelProviderFieldSpec>();
  for (let i = 0; i < specs.length; i++) {
    specMap.set(specs[i].key, specs[i]);
  }
  const out: Record<string, Object> = {};
  if (editableFields !== null) {
    for (let i = 0; i < editableFields.length; i++) {
      const key = editableFields[i];
      if (draft[key] === undefined) { continue; }
      const spec = specMap.get(key);
      if (spec && spec.isBoolean) {
        out[key] = draft[key] === true || draft[key] === 'true';
      } else if (spec && spec.isNumber) {
        const parsed = Number(draft[key]);
        out[key] = Number.isFinite(parsed) && parsed > 0 ? Math.round(parsed) : 25;
      } else {
        out[key] = typeof draft[key] === 'string' ? (draft[key] as string).trim() : draft[key];
      }
    }
    return out;
  }
  // 创建模式：按当前平台字段序列化
  if (provider === 'wechat') {
    out['WECHAT_MODE'] = wechatMode === 'bot' ? 'bot' : 'app';
  }
  for (let i = 0; i < specs.length; i++) {
    const spec = specs[i];
    const val = draft[spec.key];
    if (spec.isBoolean) {
      out[spec.key] = val === true || val === 'true';
    } else if (spec.isNumber) {
      const parsed = Number(val);
      out[spec.key] = Number.isFinite(parsed) && parsed > 0 ? Math.round(parsed) : 25;
    } else {
      const strVal = val !== undefined && val !== null ? String(val).trim() : '';
      if (strVal.length > 0) {
        out[spec.key] = strVal;
      }
    }
  }
  return out;
}

/** 投递目标类型的中文标签。 */
export function notificationTargetKindLabel(kind: string): string {
  if (kind === 'bound') { return '已绑定成员'; }
  if (kind === 'account') { return '指定账号'; }
  if (kind === 'user') { return '指定用户'; }
  if (kind === 'conversation') { return '指定群组/会话'; }
  if (kind === 'webhook') { return 'Webhook 默认'; }
  if (kind === 'all') { return '全体成员'; }
  if (kind === 'review') { return '待确认'; }
  return kind;
}

/** 投递规则通知范围中文标签。 */
export function notificationAudienceLabel(audience: string): string {
  if (audience === 'admin') { return '仅管理员'; }
  if (audience === 'user') { return '操作用户'; }
  if (audience === 'all') { return '所有用户'; }
  return '跟随全局';
}

/** 按投递目标类型返回允许勾选的通知范围（与后端 `NotificationRule.validate_destination` 一致）。 */
export function allowedAudiencesForTargetKind(kind: string): string[] {
  if (kind === 'all') { return ['all']; }
  if (kind === 'bound' || kind === 'account') { return ['admin', 'user', 'all']; }
  return ['admin', 'all'];
}

/** 判断投递目标类型是否需要填写目标地址/账号 ID。 */
export function notificationTargetNeedsAddress(kind: string): boolean {
  return kind === 'account' || kind === 'user' || kind === 'conversation';
}

/** 校验单条通知投递规则草稿合法性。 */
export function isNotificationRuleValid(
  rule: MpNotificationRule,
  allowedKinds: string[],
  supportsThreadId: boolean
): boolean {
  const cleanName = rule.name.trim();
  if (cleanName.length === 0 || cleanName.length > 80) { return false; }
  if (allowedKinds.length > 0 && !allowedKinds.includes(rule.kind)) { return false; }
  if (rule.messageTypes.length === 0) { return false; }
  if (rule.kind === 'review' && rule.enabled) { return false; }
  const allowedAud = allowedAudiencesForTargetKind(rule.kind);
  if (rule.kind === 'all' && (rule.audiences.length !== 1 || rule.audiences[0] !== 'all')) { return false; }
  for (let i = 0; i < rule.audiences.length; i++) {
    if (!allowedAud.includes(rule.audiences[i])) { return false; }
  }
  const needsAddr = notificationTargetNeedsAddress(rule.kind);
  if (needsAddr && (!rule.target || rule.target.trim().length === 0)) { return false; }
  if (rule.threadId && rule.threadId.trim().length > 0 && (!supportsThreadId || rule.kind !== 'conversation')) {
    return false;
  }
  if (rule.sendTime !== null) {
    const clockRe = /^(?:[01][0-9]|2[0-3]):[0-5][0-9]$/;
    if (!clockRe.test(rule.sendTime.start) || !clockRe.test(rule.sendTime.end)) {
      return false;
    }
  }
  return true;
}

/** 交互匹配条件类型中文标签。 */
export function interactionRuleKindLabel(kind: string): string {
  if (kind === 'user') { return '指定用户'; }
  if (kind === 'group') { return '指定群组'; }
  if (kind === 'private') { return '私聊'; }
  return kind;
}

/** 接入策略中文标签。 */
export function admissionModeLabel(mode: string): string {
  for (let i = 0; i < CHANNEL_ADMISSION_OPTIONS.length; i++) {
    if (CHANNEL_ADMISSION_OPTIONS[i].value === mode) { return CHANNEL_ADMISSION_OPTIONS[i].label; }
  }
  return mode;
}

/** 自动下载模式中文标签。 */
export function autoDownloadModeLabel(mode: string): string {
  for (let i = 0; i < CHANNEL_AUTO_DOWNLOAD_OPTIONS.length; i++) {
    if (CHANNEL_AUTO_DOWNLOAD_OPTIONS[i].value === mode) { return CHANNEL_AUTO_DOWNLOAD_OPTIONS[i].label; }
  }
  return mode;
}

/** 权限范围中文标签。 */
export function scopeDisplayLabel(scope: string): string {
  for (let i = 0; i < CHANNEL_SCOPE_OPTIONS.length; i++) {
    if (CHANNEL_SCOPE_OPTIONS[i].value === scope) { return CHANNEL_SCOPE_OPTIONS[i].label; }
  }
  return scope;
}

/** 计算切换接入或自动下载模式时将会被丢弃的已有规则数量。 */
export function countDiscardedInteractionRules(
  admission: string,
  admissionRules: MpAdmissionRule[],
  autoDownload: string,
  autoDownloadRules: MpInteractionMatch[]
): number {
  const keepsAdmission = admission === 'manual_rules' || admission === 'rules';
  const keepsDownload = autoDownload === 'specified';
  return (keepsAdmission ? 0 : admissionRules.length) + (keepsDownload ? 0 : autoDownloadRules.length);
}

/** 判断二维码字符串是否可直接作为图片 URL 展示。 */
export function isDirectQrImageSource(value: string): boolean {
  const raw = value.trim();
  if (raw.length === 0) { return false; }
  if (raw.toLowerCase().startsWith('data:image/')) { return true; }
  return /\.(png|jpe?g|gif|webp|svg)(\?|$)/i.test(raw);
}

/** 从微信客服管理状态响应中解析二维码展示内容（直出图片 URL 或可由原生 `QRCode` 渲染的文本）。 */
export function resolveClawBotQrContent(data: Record<string, Object> | null): string {
  if (!data) { return ''; }
  const direct = data['qrcode_url'];
  if (typeof direct === 'string' && direct.trim().length > 0) {
    return direct.trim();
  }
  const qrcode = data['qrcode'];
  if (typeof qrcode === 'string' && qrcode.trim().length > 0) {
    return `https://liteapp.weixin.qq.com/q/7GiQu1?qrcode=${encodeURIComponent(qrcode.trim())}&bot_type=3`;
  }
  return '';
}
