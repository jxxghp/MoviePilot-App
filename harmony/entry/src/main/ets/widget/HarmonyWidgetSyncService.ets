import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { formBindingData, formProvider } from '@kit.FormKit';
import {
  MoviePilotRepository,
  NativeWidgetBackground,
  NativeWidgetReadGuard,
  NativeWidgetReadStatus,
  MpTransferHistoryItem,
  MpDownloadTask,
  formatByteSize,
  formatSpeed,
  nativeWidgetSampleTime,
  nativeWidgetScopeForIdentity,
  nativeWidgetSessionEnvelope
} from '@moviepilot/core_rust_bridge';

/** 已放置卡片的用户布局偏好与系统表单绑定。 */
interface ActiveFormBinding {
  formId: string;
  formName: string;
  dimension: string;
  content: string;
  showMediaNames: boolean;
  pluginIndex: number;
  pluginKey: string;
}

/** 卡片读取层返回的作用域快照与用户可见状态。 */
interface WidgetSnapshotReadResult {
  snapshot: Record<string, Object> | null;
  state: string;
}

const SECURE_PREF_NAME: string = 'mp_harmony_secure_store';
const KEY_ACTIVE_BINDINGS: string = 'mp_active_form_bindings_v1';
const KEY_ACTIVE_WIDGET_SCOPE: string = 'mp_active_widget_scope_v1';
const KEY_ACTIVE_WIDGET_GENERATION: string = 'mp_active_widget_generation_v1';
const KEY_MAIN_SNAPSHOT: string = 'mp_widget_snapshot_v1';
const KEY_NOW_PLAYING: string = 'mp_now_playing_widget_v1';
const KEY_PLUGIN_SNAPSHOTS: string = 'mp_plugin_widgets_snapshots_v1';
const KEY_PLUGIN_RUNTIME_MAP: string = 'mp_plugin_runtime_widgets_v1';
const KEY_WIDGET_READ_BLOCK: string = 'mp_widget_read_block_v1';

/** 仅接纳普通对象，拒绝数组和空值进入卡片字段读取。 */
function asRec(val: Object | null | undefined): Record<string, Object> | null {
  if (val !== null && val !== undefined && typeof val === 'object' && !Array.isArray(val)) {
    return val as Record<string, Object>;
  }
  return null;
}

/** 读取字符串字段，并将缺失值与空值统一为调用方默认值。 */
function strVal(obj: Record<string, Object> | null, key: string, fallback: string = ''): string {
  if (!obj || obj[key] === undefined || obj[key] === null) {
    return fallback;
  }
  const s = String(obj[key]);
  return s === 'null' ? fallback : s;
}

/** 读取有限数值，拒绝无效数字污染卡片统计。 */
function numVal(obj: Record<string, Object> | null, key: string, fallback: number = 0): number {
  if (!obj || obj[key] === undefined || obj[key] === null) {
    return fallback;
  }
  const n = Number(obj[key]);
  return Number.isFinite(n) ? n : fallback;
}

/** 兼容布尔值与字符串表示，缺失字段使用显式默认值。 */
function boolVal(obj: Record<string, Object> | null, key: string, fallback: boolean = false): boolean {
  if (!obj || obj[key] === undefined || obj[key] === null) {
    return fallback;
  }
  if (typeof obj[key] === 'boolean') {
    return obj[key] as boolean;
  }
  return String(obj[key]).toLowerCase() === 'true';
}

/** 安全解析持久化快照，损坏数据返回不可用而不抛向表单投影。 */
function parseJson(raw: string): Object | null {
  try {
    if (!raw || raw.trim().length === 0) { return null; }
    return JSON.parse(raw) as Object;
  } catch {
    return null;
  }
}

/** 解包经过形状校验的直接、data、list 或 items 数组，不能把有效列表误投影为空。 */
function unwrapArray(parsed: Object | null): Object[] {
  if (!parsed) { return []; }
  if (Array.isArray(parsed)) { return parsed as Object[]; }
  const rec = asRec(parsed);
  if (!rec) { return []; }
  if (Array.isArray(rec['data'])) { return rec['data'] as Object[]; }
  if (Array.isArray(rec['list'])) { return rec['list'] as Object[]; }
  if (Array.isArray(rec['items'])) { return rec['items'] as Object[]; }
  const data = asRec(rec['data']);
  if (data && Array.isArray(data['list'])) { return data['list'] as Object[]; }
  if (data && Array.isArray(data['items'])) { return data['items'] as Object[]; }
  return [];
}

/** 验证列表响应确实包含数组，保留空列表与请求或格式失败之间的区别。 */
function hasArrayPayload(parsed: Object | null): boolean {
  if (Array.isArray(parsed)) { return true; }
  const rec = asRec(parsed);
  if (!rec) { return false; }
  if (Array.isArray(rec['data']) || Array.isArray(rec['list']) || Array.isArray(rec['items'])) { return true; }
  const data = asRec(rec['data']);
  return data !== null && (Array.isArray(data['list']) || Array.isArray(data['items']));
}

/** 解包接口对象信封，保留直接对象响应的兼容路径。 */
function unwrapObject(parsed: Object | null): Record<string, Object> | null {
  const rec = asRec(parsed);
  if (!rec) { return null; }
  const inner = asRec(rec['data']);
  return inner ?? rec;
}

/** 生成当前本地时间，仅用于卡片展示，不作为期限判断依据。 */
function currentHhMm(): string {
  const now = new Date();
  const hh = `${now.getHours()}`.padStart(2, '0');
  const mm = `${now.getMinutes()}`.padStart(2, '0');
  return `${hh}:${mm}`;
}

/** 构造主体卡片统一统计字段及强调色。 */
function makeMainMetric(id: string, title: string, value: string, tone: string = 'default'): Record<string, Object> {
  const m: Record<string, Object> = {};
  m['id'] = id;
  m['title'] = title;
  m['value'] = value;
  m['tone'] = tone;
  return m;
}

/** 构造插件卡片统一统计字段及强调色。 */
function makePluginMetric(id: string, label: string, value: string, tone: string = 'default'): Record<string, Object> {
  const m: Record<string, Object> = {};
  m['id'] = id;
  m['label'] = label;
  m['value'] = value;
  m['tone'] = tone;
  return m;
}

/**
 * 鸿蒙主应用侧桌面服务卡片全量同步服务：
 * - 在主应用启动、回到前台或收到播控指令时，静默拉取主体 4 类快照（`overview`/`downloads`/`imports`/`subscriptions`）
 *   与已启用插件小组件快照（融合运行态缓存与 `/api/v1/plugin/widgets/...` + 旧版仪表盘回退）；
 * - 写入 `mp_harmony_secure_store` 并通过 `formProvider.updateForm` 即时刷新全部已放置桌面卡片。
 */
export class HarmonyWidgetSyncService {
  private static instance: HarmonyWidgetSyncService | null = null;
  private syncing: boolean = false;
  private lastSyncEpochMs: number = 0;
  private resyncRequested: boolean = false;
  private cleanupFlush: Promise<void> = Promise.resolve();

  /** 获取桌面卡片同步服务全局单例。 */
  static shared(): HarmonyWidgetSyncService {
    if (!HarmonyWidgetSyncService.instance) {
      HarmonyWidgetSyncService.instance = new HarmonyWidgetSyncService();
    }
    return HarmonyWidgetSyncService.instance;
  }

  /** 注销、切实例或认证失效时清掉全部私有快照，只保留卡片布局和已放置登记。 */
  async clearWidgetPrivateSnapshots(context: common.Context): Promise<void> {
    // 独立标记先同步撤销；Preferences 删除或 flush 失败不能恢复旧会话读取。
    let revokeFailed = false;
    try { NativeWidgetReadGuard.revoke(context); } catch { revokeFailed = true; }
    const background = NativeWidgetBackground.disable(context).catch(() => { revokeFailed = true; });
    try {
      const pref = preferences.getPreferencesSync(context, { name: SECURE_PREF_NAME });
      pref.putSync(KEY_WIDGET_READ_BLOCK, 'logged_out');
      for (const key of [KEY_ACTIVE_WIDGET_SCOPE, KEY_ACTIVE_WIDGET_GENERATION, KEY_MAIN_SNAPSHOT,
        KEY_NOW_PLAYING, KEY_PLUGIN_SNAPSHOTS, KEY_PLUGIN_RUNTIME_MAP]) {
        try { pref.deleteSync(key); } catch { /* 独立撤销标记仍拒绝读取；继续删除其他键。 */ }
      }
      // 新会话提交必须等待全部旧清理落盘，不能让较晚完成的旧 flush 覆盖新快照。
      const flush = pref.flush().catch((): void => {});
      this.cleanupFlush = Promise.all([this.cleanupFlush, flush]).then((): void => {});
    } catch { /* 独立耐久撤销标记仍拒绝私有读取，下次启动继续尽力清理。 */ }
    await this.cleanupFlush;
    await this.refreshAllActiveForms(context);
    await background;
    if (revokeFailed) { throw new Error('卡片隐私状态未能持久化，请重试退出或清除应用数据'); }
  }

  /** 检查当前是否存在已放置的桌面卡片绑定，并解析主体/插件两类卡片域需求。 */
  private readActiveBindingKinds(pref: preferences.Preferences): [number, boolean, boolean] {
    const rawBindings = String(pref.getSync(KEY_ACTIVE_BINDINGS, '') ?? '');
    if (rawBindings.length < 2) { return [0, false, false]; }
    const mapObj = asRec(parseJson(rawBindings));
    if (!mapObj) { return [0, false, false]; }
    const keys = Object.keys(mapObj);
    let activeCount = 0;
    let hasMain = false;
    let hasPlugin = false;
    for (let i = 0; i < keys.length; i++) {
      const rec = asRec(mapObj[keys[i]]);
      if (!rec) { continue; }
      activeCount += 1;
      const formName = strVal(rec, 'formName', 'MoviePilotWidget');
      if (formName === 'MoviePilotPluginWidget') {
        hasPlugin = true;
      } else if (formName !== 'MoviePilotNowPlayingWidget') {
        hasMain = true;
      }
    }
    return [activeCount, hasMain, hasPlugin];
  }

  /** 在主应用已登录态下执行节流静默全量同步并刷新全部桌面卡片；无已放置卡片且按需触发时直接跳过网络拉取。 */
  async syncAll(context: common.Context, force: boolean = false, onlyIfActiveBindings: boolean = !force): Promise<void> {
    // 认证恢复仅由根页面负责；后台同步不能在注销清理期间读回旧持久令牌。
    const repo = MoviePilotRepository.shared();
    const generation = repo.nativePasskeySession();
    if (repo.token.length === 0 || repo.baseUrl.length === 0 || generation < 0) {
      await this.clearWidgetPrivateSnapshots(context);
      return;
    }
    if (this.syncing) { this.resyncRequested = true; return; }
    const nowMs = Date.now();
    if (!force && nowMs - this.lastSyncEpochMs < 20000) {
      await this.refreshAllActiveForms(context);
      return;
    }
    const pref = await preferences.getPreferences(context, SECURE_PREF_NAME);
    const bindingInfo = this.readActiveBindingKinds(pref);
    const activeCount = bindingInfo[0];
    const hasMainBinding = bindingInfo[1];
    const hasPluginBinding = bindingInfo[2];
    if (onlyIfActiveBindings && activeCount === 0) {
      return;
    }
    const needMain = !onlyIfActiveBindings || hasMainBinding;
    const needPlugin = !onlyIfActiveBindings || hasPluginBinding;
    if (!needMain && !needPlugin) {
      await this.refreshAllActiveForms(context);
      return;
    }
    this.syncing = true;
    let sessionGenerationForSync: number = -1;
    let expectedScopeForSync: string = '';
    try {
      sessionGenerationForSync = generation;
      const sessionToken = repo.token;
      const sessionServer = repo.baseUrl;
      const sessionUser = repo.userName;

      const scope = await nativeWidgetScopeForIdentity(repo.baseUrl, repo.userName);
      expectedScopeForSync = scope;
      if (!this.isCurrentWidgetSession(repo, sessionGenerationForSync, sessionToken, sessionServer, sessionUser)) {
        return;
      }
      const snapshotResults = await Promise.all([
        needMain
          ? this.syncMainSnapshot(repo, scope, sessionGenerationForSync, sessionToken, sessionServer, sessionUser)
          : Promise.resolve<Record<string, Object> | null>(null),
        needPlugin
          ? this.syncPluginSnapshots(repo, pref, scope, sessionGenerationForSync, sessionToken, sessionServer, sessionUser)
          : Promise.resolve<Record<string, Object> | null>(null)
      ]);
      const mainSnapshot = snapshotResults[0];
      const pluginSnapshot = snapshotResults[1];
      await this.cleanupFlush;
      if (!this.isCurrentWidgetSession(repo, sessionGenerationForSync, sessionToken, sessionServer, sessionUser)) {
        return;
      }
      // 同步批次内没有 await，注销和换账号不能在身份检查与写入之间插入。
      pref.putSync(KEY_ACTIVE_WIDGET_SCOPE, scope);
      pref.putSync(KEY_ACTIVE_WIDGET_GENERATION, sessionGenerationForSync);
      if (mainSnapshot) {
        pref.putSync(KEY_MAIN_SNAPSHOT, JSON.stringify(mainSnapshot));
      }
      if (pluginSnapshot) {
        pref.putSync(KEY_PLUGIN_SNAPSHOTS, JSON.stringify(pluginSnapshot));
      }
      pref.deleteSync(KEY_WIDGET_READ_BLOCK);
      await pref.flush();
      if (!this.isCurrentWidgetSession(repo, sessionGenerationForSync, sessionToken, sessionServer, sessionUser)) { return; }
      const expiresAt = mainSnapshot
        ? Number(mainSnapshot['expiresAt'])
        : (pluginSnapshot ? Number(pluginSnapshot['expiresAt']) : nativeWidgetSessionEnvelope(scope, sessionGenerationForSync, Date.now(), sessionToken).expiresAt);
      NativeWidgetReadGuard.activate(context, scope, sessionGenerationForSync, expiresAt);
      this.lastSyncEpochMs = Date.now();
      await this.refreshAllActiveForms(context);
    } catch {
      // 保留最后有效快照但标记 stale，卡片读取层会显示明确的过期/失败状态。
      const currentRepo = MoviePilotRepository.shared();
      if (expectedScopeForSync.length > 0 && sessionGenerationForSync >= 0 &&
        currentRepo.nativePasskeySession() === sessionGenerationForSync) {
        await this.markSnapshotsStale(context, expectedScopeForSync, sessionGenerationForSync);
        await this.refreshAllActiveForms(context);
      }
    } finally {
      this.syncing = false;
      if (this.resyncRequested) {
        this.resyncRequested = false;
        this.syncAll(context, true, onlyIfActiveBindings).catch(() => {});
      }
    }
  }

  /** 只允许初始捕获的地址、账号、令牌与认证代次继续提交快照。 */
  private isCurrentWidgetSession(
    repo: MoviePilotRepository,
    generation: number,
    token: string,
    server: string,
    user: string
  ): boolean {
    return token.length > 0 && repo.nativePasskeySession() === generation &&
      repo.token === token && repo.baseUrl === server && repo.userName === user;
  }

  /** 网络刷新失败时保留旧数据并写入 stale 状态，禁止把失败伪装成新鲜快照。 */
  private async markSnapshotsStale(context: common.Context, expectedScope: string, expectedGeneration: number): Promise<void> {
    try {
      const pref = await preferences.getPreferences(context, SECURE_PREF_NAME);
      if (String(pref.getSync(KEY_ACTIVE_WIDGET_SCOPE, '') ?? '') !== expectedScope ||
        Number(pref.getSync(KEY_ACTIVE_WIDGET_GENERATION, -1)) !== expectedGeneration ||
        !NativeWidgetReadGuard.allows(context, expectedScope, expectedGeneration)) { return; }
      for (const key of [KEY_MAIN_SNAPSHOT, KEY_NOW_PLAYING]) {
        const raw = String(pref.getSync(key, '') ?? '');
        const obj = asRec(parseJson(raw));
        if (obj && strVal(obj, 'scope', '') === expectedScope) {
          obj['state'] = 'stale';
          pref.putSync(key, JSON.stringify(obj));
        }
      }
      const pluginRaw = String(pref.getSync(KEY_PLUGIN_SNAPSHOTS, '') ?? '');
      const pluginObj = asRec(parseJson(pluginRaw));
      if (pluginObj && strVal(pluginObj, 'scope', '') === expectedScope) {
        pluginObj['state'] = 'stale';
        pref.putSync(KEY_PLUGIN_SNAPSHOTS, JSON.stringify(pluginObj));
      }
      await pref.flush();
    } catch {
      // 保留旧数据，卡片读取层仍会按作用域和期限拒绝无效内容。
    }
  }

  /** 乐观翻转正在播放卡片状态并立即刷新桌面卡片。 */
  async applyNowPlayingCommand(context: common.Context, audioCmd: string, pluginId: string = ''): Promise<void> {
    try {
      const pref = await preferences.getPreferences(context, SECURE_PREF_NAME);
      const scope = String(await pref.get(KEY_ACTIVE_WIDGET_SCOPE, '') ?? '');
      const generation = Number(await pref.get(KEY_ACTIVE_WIDGET_GENERATION, -1));
      if (!NativeWidgetReadGuard.allows(context, scope, generation)) { return; }
      const raw = String(await pref.get(KEY_NOW_PLAYING, '') ?? '');
      if (raw.length > 2) {
        const obj = this.readWidgetSnapshot(raw, scope, generation).snapshot;
        if (obj && boolVal(obj, 'active', false)) {
          const curPid = strVal(obj, 'pluginId', strVal(obj, 'plugin_id', ''));
          if (pluginId.length === 0 || curPid.length === 0 || curPid === pluginId) {
            if (audioCmd === 'togglePlayPause') {
              obj['isPlaying'] = !boolVal(obj, 'isPlaying', boolVal(obj, 'is_playing', false));
            } else if (audioCmd === 'toggleLike' && boolVal(obj, 'hasLike', boolVal(obj, 'has_like', false))) {
              obj['liked'] = !boolVal(obj, 'liked', false);
            }
            obj['updatedAt'] = Date.now();
            if (!NativeWidgetReadGuard.allows(context, scope, generation)) { return; }
            pref.putSync(KEY_NOW_PLAYING, JSON.stringify(obj));
            await pref.flush();
          }
        }
      }
      await this.refreshAllActiveForms(context);
    } catch {
      // ignore optimistic sync failure
    }
  }

  /** 遍历 `'mp_active_form_bindings_v1'` 中记录的全部桌面卡片并触发 `formProvider.updateForm`。 */
  async refreshAllActiveForms(context: common.Context): Promise<void> {
    try {
      const pref = await preferences.getPreferences(context, SECURE_PREF_NAME);
      // 获取句柄后在同一同步批次读取，避免注销插入到字段读取和授权检查之间。
      const rawBindings = String(pref.getSync(KEY_ACTIVE_BINDINGS, '') ?? '');
      if (rawBindings.length < 2) { return; }
      const mapObj = asRec(parseJson(rawBindings));
      if (!mapObj) { return; }
      const mainRaw = String(pref.getSync(KEY_MAIN_SNAPSHOT, '') ?? '');
      const npRaw = String(pref.getSync(KEY_NOW_PLAYING, '') ?? '');
      const pluginRaw = String(pref.getSync(KEY_PLUGIN_SNAPSHOTS, '') ?? '');
      const activeScope = String(pref.getSync(KEY_ACTIVE_WIDGET_SCOPE, '') ?? '');
      const activeGeneration = Number(pref.getSync(KEY_ACTIVE_WIDGET_GENERATION, -1));
      const readStatus = this.widgetReadStatus(context, pref, activeScope, activeGeneration);

      const formIds = Object.keys(mapObj);
      for (let i = 0; i < formIds.length; i++) {
        const fid = formIds[i];
        const rec = asRec(mapObj[fid]);
        if (!rec) { continue; }
        const binding: ActiveFormBinding = {
          formId: fid,
          formName: strVal(rec, 'formName', 'MoviePilotWidget'),
          dimension: strVal(rec, 'dimension', '2*4'),
          content: strVal(rec, 'content', 'overview'),
          showMediaNames: boolVal(rec, 'showMediaNames', true),
          pluginIndex: Math.max(0, Math.trunc(numVal(rec, 'pluginIndex', 0))),
          pluginKey: strVal(rec, 'pluginKey', '')
        };
        let payload = this.buildPayloadForBinding(binding, mainRaw, npRaw, pluginRaw,
          activeScope, activeGeneration, readStatus);
        // 推送前复核撤销与期限，跳过已有更新版本的过期投影。
        if (readStatus !== 'logged_out') {
          const latestStatus = this.widgetReadStatus(context, pref, activeScope, activeGeneration);
          if (readStatus === 'expired' && latestStatus === 'allowed') { continue; }
          if (latestStatus !== readStatus) {
            payload = this.buildPayloadForBinding(binding, '', '', '', '', -1, latestStatus);
          }
        }
        formProvider.updateForm(fid, formBindingData.createFormBindingData(payload)).catch(() => {});
      }
    } catch {
      // ignore form refresh failure
    }
  }

  /** 同步复核卡片读取作用域与耐久撤销状态，调用方不得在检查与推送之间等待异步操作。 */
  private widgetReadStatus(
    context: common.Context,
    pref: preferences.Preferences,
    scope: string,
    generation: number
  ): NativeWidgetReadStatus {
    if (scope.length === 0 || String(pref.getSync(KEY_ACTIVE_WIDGET_SCOPE, '') ?? '') !== scope ||
      Number(pref.getSync(KEY_ACTIVE_WIDGET_GENERATION, -1)) !== generation ||
      String(pref.getSync(KEY_WIDGET_READ_BLOCK, '') ?? '') === 'logged_out') {
      return 'logged_out';
    }
    return NativeWidgetReadGuard.status(context, scope, generation);
  }

  /** 验证卡片快照的账号作用域和有效期，区分登出、过期与刷新失败状态。 */
  private readWidgetSnapshot(raw: string, activeScope: string, activeGeneration: number,
    readStatus: NativeWidgetReadStatus = 'allowed'): WidgetSnapshotReadResult {
    if (readStatus !== 'allowed') { return { snapshot: null, state: readStatus }; }
    const envelope = asRec(parseJson(raw));
    if (activeScope.length === 0) { return { snapshot: null, state: 'logged_out' }; }
    if (!envelope || strVal(envelope, 'scope', '') !== activeScope || numVal(envelope, 'generation', -1) !== activeGeneration) {
      return { snapshot: null, state: 'unavailable' };
    }
    if (numVal(envelope, 'expiresAt', 0) <= Date.now()) { return { snapshot: null, state: 'expired' }; }
    const state = strVal(envelope, 'state', 'ready');
    if (state !== 'ready' && state !== 'stale') { return { snapshot: null, state: 'expired' }; }
    return { snapshot: envelope, state: state };
  }

  /** 完整采集主体四类卡片数据，全部关键接口成功后才交给同步入口统一提交。 */
  private async syncMainSnapshot(
    repo: MoviePilotRepository,
    scope: string,
    generation: number,
    token: string,
    server: string,
    user: string
  ): Promise<Record<string, Object>> {
    const resources = MoviePilotRepository.isResourceSearchEnabled();
    const pair = await Promise.all([
      repo.fetchDashboardStats(resources, true),
      repo.get(['dashboard', 'cpu']),
      resources ? repo.fetchDownloads(true) : Promise.resolve<MpDownloadTask[]>([]),
      repo.fetchTransferHistory(1, 20, undefined, true),
      repo.fetchSubscriptions(true)
    ]);

    const stats = pair[0];
    if (pair[1].status < 200 || pair[1].status >= 300) { throw new Error(`CPU 统计读取失败（HTTP ${pair[1].status}）`); }
    const cpuRoot = parseJson(pair[1].body);
    const cpuRec = asRec(cpuRoot);
    const cpuValue = typeof cpuRoot === 'number' ? cpuRoot : Number(cpuRec?.['data']);
    if (!Number.isFinite(cpuValue)) {
      throw new Error('CPU 统计响应格式无效');
    }
    const cpuPercent = cpuValue;
    const downloads = pair[2];
    const history = pair[3];
    const subscriptions = pair[4];

    const nowTime = currentHhMm();
    const serverName = repo.baseUrl.replace(/^https?:\/\//, '').split('/')[0] || 'MoviePilot';
    const freeBytes = Math.max(0, stats.storageTotalBytes - stats.storageUsedBytes);

    const overview: Record<string, Object> = {};
    overview['title'] = '系统概览';
    overview['updatedAt'] = nowTime;
    const overviewMetrics: Record<string, Object>[] = [
      makeMainMetric('cpu', 'CPU 占用', `${cpuPercent.toFixed(1)}%`, cpuPercent >= 85 ? 'warning' : 'accent'),
      makeMainMetric('memory', '内存占用', `${stats.memoryPercent.toFixed(1)}%`, stats.memoryPercent >= 85 ? 'warning' : 'default'),
      makeMainMetric('dl', '下载速度', formatSpeed(stats.downloadSpeed), 'success'),
      makeMainMetric('ul', '上传速度', formatSpeed(stats.uploadSpeed), 'default'),
      makeMainMetric('used', '已用存储', formatByteSize(stats.storageUsedBytes), 'default'),
      makeMainMetric('free', '剩余空间', stats.storageTotalBytes > 0 ? formatByteSize(freeBytes) : '—', 'default')
    ];
    const emptyItems: Record<string, Object>[] = [];
    const showDownloads = resources && MoviePilotRepository.isResourceSearchEnabled();
    overview['metrics'] = showDownloads ? overviewMetrics : overviewMetrics.filter((metric: Record<string, Object>) =>
      metric['id'] !== 'dl' && metric['id'] !== 'ul');
    overview['items'] = emptyItems;

    const dlItems: Record<string, Object>[] = [];
    for (let i = 0; i < Math.min(6, downloads.length); i++) {
      const t = downloads[i];
      const normProg = Math.max(0, Math.min(1, t.progress > 1 ? t.progress / 100 : t.progress));
      const subParts: string[] = [];
      if (t.dlspeed.length > 0) { subParts.push(t.dlspeed); }
      if (t.leftTime.length > 0) { subParts.push(`剩余 ${t.leftTime}`); }
      dlItems.push({
        'id': t.hash || `dl-${i}`,
        'title': t.name || t.title,
        'subtitle': subParts.join(' · '),
        'progress': normProg
      });
    }
    const downloadsSec: Record<string, Object> = {};
    downloadsSec['title'] = '下载状态';
    downloadsSec['updatedAt'] = nowTime;
    const dlMetrics: Record<string, Object>[] = [
      makeMainMetric('dlSpeed', '下载速度', formatSpeed(stats.downloadSpeed), 'success'),
      makeMainMetric('ulSpeed', '上传速度', formatSpeed(stats.uploadSpeed), 'default'),
      makeMainMetric('freeSpace', '剩余空间', stats.storageTotalBytes > 0 ? formatByteSize(freeBytes) : '—', 'default'),
      makeMainMetric('count', '活跃任务', `${downloads.length}`, 'accent')
    ];
    downloadsSec['metrics'] = dlMetrics;
    downloadsSec['items'] = dlItems;

    const okHistory = history.filter((h: MpTransferHistoryItem) => h.status);
    const importItems: Record<string, Object>[] = [];
    for (let i = 0; i < Math.min(6, okHistory.length); i++) {
      const h = okHistory[i];
      const parts: string[] = [];
      if (h.year.length > 0) { parts.push(h.year); }
      if (h.type.length > 0) { parts.push(h.type); }
      const se = `${h.seasons} ${h.episodes}`.trim();
      if (se.length > 0) { parts.push(se); }
      if (h.date.length > 0) { parts.push(h.date); }
      importItems.push({
        'id': `imp-${h.id}-${i}`,
        'title': h.title,
        'subtitle': parts.join(' · ')
      });
    }
    const totalMedia = stats.movieCount + stats.tvCount + (stats.musicCount ?? 0);
    const importsSec: Record<string, Object> = {};
    importsSec['title'] = '近期入库';
    importsSec['updatedAt'] = nowTime;
    const importMetrics: Record<string, Object>[] = [
      makeMainMetric('count', '总入库', `${totalMedia}`, 'accent'),
      makeMainMetric('movie', '电影', `${stats.movieCount}`, 'default'),
      makeMainMetric('tv', '电视剧', `${stats.tvCount}`, 'default'),
      makeMainMetric('music', '音乐', `${stats.musicCount ?? 0}`, 'default')
    ];
    importsSec['metrics'] = importMetrics;
    importsSec['items'] = importItems;

    let movieSubs = 0;
    let tvSubs = 0;
    for (let i = 0; i < subscriptions.length; i++) {
      const s = subscriptions[i];
      const lower = s.type.toLowerCase();
      if (lower.includes('电视') || lower === 'tv' || lower === 'series') {
        tvSubs++;
      } else {
        movieSubs++;
      }
    }
    const subItems: Record<string, Object>[] = [];
    for (let i = 0; i < Math.min(6, subscriptions.length); i++) {
      const s = subscriptions[i];
      const done = Math.max(0, s.totalEpisode - s.lackEpisode);
      const row: Record<string, Object> = {};
      row['id'] = `sub-${s.id}-${i}`;
      row['title'] = s.name;
      row['subtitle'] = s.totalEpisode > 0 ? `${s.type || '剧集'} · ${done}/${s.totalEpisode} 集` : (s.type || '电影');
      if (s.totalEpisode > 0) {
        row['progress'] = Math.max(0, Math.min(1, done / s.totalEpisode));
      }
      subItems.push(row);
    }
    const subscriptionsSec: Record<string, Object> = {};
    subscriptionsSec['title'] = '订阅';
    subscriptionsSec['updatedAt'] = nowTime;
    const subMetrics: Record<string, Object>[] = [
      makeMainMetric('count', '总订阅', `${subscriptions.length}`, 'accent'),
      makeMainMetric('movie', '电影', `${movieSubs}`, 'default'),
      makeMainMetric('tv', '电视剧', `${tvSubs}`, 'default')
    ];
    subscriptionsSec['metrics'] = subMetrics;
    subscriptionsSec['items'] = subItems;

    const fullSnap: Record<string, Object> = {};
    fullSnap['server'] = serverName;
    fullSnap['movies'] = stats.movieCount;
    fullSnap['tvs'] = stats.tvCount;
    fullSnap['music'] = stats.musicCount ?? 0;
    if (showDownloads) { fullSnap['speed'] = formatSpeed(stats.downloadSpeed); }
    fullSnap['updatedAt'] = nowTime;
    fullSnap['scope'] = scope;
    fullSnap['state'] = 'ready';
    const sessionEnvelope = nativeWidgetSessionEnvelope(scope, generation, Date.now(), token);
    fullSnap['generation'] = sessionEnvelope.generation;
    fullSnap['generatedAt'] = sessionEnvelope.generatedAt;
    fullSnap['expiresAt'] = sessionEnvelope.expiresAt;
    fullSnap['overview'] = overview;
    if (showDownloads) { fullSnap['downloads'] = downloadsSec; }
    fullSnap['imports'] = importsSec;
    fullSnap['subscriptions'] = subscriptionsSec;

    if (!this.isCurrentWidgetSession(repo, generation, token, server, user)) { throw new Error('小组件会话已切换'); }
    return fullSnap;
  }

  /** 合并当前账号未过期运行态与后端卡片，拒绝旧格式及错会话缓存。 */
  private async syncPluginSnapshots(
    repo: MoviePilotRepository,
    pref: preferences.Preferences,
    scope: string,
    generation: number,
    token: string,
    server: string,
    user: string
  ): Promise<Record<string, Object>> {
    const nowTime = currentHhMm();
    const syncEnvelope = nativeWidgetSessionEnvelope(scope, generation, Date.now(), token);
    const runtimeRaw = String(await pref.get(KEY_PLUGIN_RUNTIME_MAP, '') ?? '');
    const runtimeEnvelope = asRec(parseJson(runtimeRaw));
    const runtimeScope = runtimeEnvelope ? strVal(runtimeEnvelope, 'scope', '') : '';
    const runtimeGeneration = runtimeEnvelope ? numVal(runtimeEnvelope, 'generation', -1) : -1;
    const runtimeExpires = runtimeEnvelope ? numVal(runtimeEnvelope, 'expiresAt', 0) : 0;
    const rawRuntimeEntries = runtimeEnvelope && runtimeScope === scope && runtimeGeneration === generation &&
      runtimeExpires > Date.now() && (strVal(runtimeEnvelope, 'state', '') === 'ready' || strVal(runtimeEnvelope, 'state', '') === 'stale')
      ? asRec(runtimeEnvelope['entries']) : null;
    const runtimeMap: Record<string, Object> = {};
    if (rawRuntimeEntries) {
      const runtimeKeys = Object.keys(rawRuntimeEntries);
      for (let i = 0; i < runtimeKeys.length; i++) {
        const item = asRec(rawRuntimeEntries[runtimeKeys[i]]);
        if (item && strVal(item, 'scope', '') === scope && numVal(item, 'generation', -1) === generation &&
          numVal(item, 'expiresAt', 0) > Date.now() && strVal(item, 'state', '') === 'ready') {
          runtimeMap[runtimeKeys[i]] = item;
        }
      }
    }

    let metaList: Object[] = [];
    let metaResp = await repo.get(['plugin', 'widgets', 'meta']);
    if (metaResp.status === 404) {
      metaResp = await repo.get(['plugin', 'dashboard', 'meta']);
    }
    if (metaResp.status < 200 || metaResp.status >= 300) {
      throw new Error(`插件卡片目录读取失败（HTTP ${metaResp.status}）`);
    }
    const parsedMeta = parseJson(metaResp.body);
    if (!hasArrayPayload(parsedMeta)) {
      throw new Error('插件卡片目录响应格式无效');
    }
    metaList = unwrapArray(parsedMeta);

    const entries: Record<string, Object>[] = [];
    const seenKeys = new Set<string>();

    // 先合并运行态推送的小组件快照
    if (Object.keys(runtimeMap).length > 0) {
      const rtKeys = Object.keys(runtimeMap);
      for (let i = 0; i < rtKeys.length; i++) {
        const compKey = rtKeys[i];
        const snapRec = asRec(runtimeMap[compKey]);
        if (!snapRec) { continue; }
        const normalized = this.normalizePluginSnapshotEntry(compKey, snapRec, nowTime, scope, generation, runtimeExpires);
        if (normalized) {
          seenKeys.add(compKey);
          entries.push(normalized);
        }
      }
    }

    // 分批并发（每批 4 路）拉取后端前 8 个已启用插件小组件快照，避免最多 16 次串行等待
    const cap = Math.min(8, metaList.length);
    const pendingMetas: Record<string, Object>[] = [];
    for (let i = 0; i < cap; i++) {
      const meta = asRec(metaList[i]);
      if (!meta) { continue; }
      const pid = strVal(meta, 'plugin_id', strVal(meta, 'pluginId', strVal(meta, 'id', '')));
      if (pid.length === 0) { continue; }
      const wkey = strVal(meta, 'key', strVal(meta, 'widgetKey', ''));
      const compKey = `${pid}::${wkey}`;
      if (seenKeys.has(compKey)) { continue; }
      seenKeys.add(compKey);
      pendingMetas.push(meta);
    }
    const BATCH_SIZE = 4;
    for (let start = 0; start < pendingMetas.length; start += BATCH_SIZE) {
      const slice = pendingMetas.slice(start, start + BATCH_SIZE);
      const batchResults = await Promise.all(slice.map(async (meta: Record<string, Object>): Promise<Record<string, Object> | null> => {
        const pid = strVal(meta, 'plugin_id', strVal(meta, 'pluginId', strVal(meta, 'id', '')));
        const pname = strVal(meta, 'plugin_name', strVal(meta, 'pluginName', pid));
        const wkey = strVal(meta, 'key', strVal(meta, 'widgetKey', ''));
        const compKey = `${pid}::${wkey}`;
        const q: Record<string, string> = {};
        if (wkey.length > 0) { q['key'] = wkey; }
        let snapObj: Record<string, Object> | null = null;
        const widgetResp = await repo.get(['plugin', 'widgets', pid], q);
        if (widgetResp.status >= 200 && widgetResp.status < 300) {
          snapObj = unwrapObject(parseJson(widgetResp.body));
          if (!snapObj) { throw new Error('插件卡片响应格式无效'); }
        } else if (widgetResp.status !== 404) {
          throw new Error(`插件卡片读取失败（HTTP ${widgetResp.status}）`);
        }
        if (!snapObj) {
          const dashSegs = wkey.length > 0 ? ['plugin', 'dashboard', pid, wkey] : ['plugin', 'dashboard', pid];
          const dashResp = await repo.get(dashSegs);
          if (dashResp && dashResp.status >= 200 && dashResp.status < 300) {
            const dashObj = unwrapObject(parseJson(dashResp.body));
            if (!dashObj) { throw new Error('旧版插件仪表盘响应格式无效'); }
            const dashMetrics: Record<string, Object>[] = [
              makePluginMetric('status', '插件状态', '运行中', 'success')
            ];
            const fallbackSnap: Record<string, Object> = {};
            fallbackSnap['pluginId'] = pid;
            fallbackSnap['pluginName'] = pname;
            fallbackSnap['widgetKey'] = wkey;
            fallbackSnap['title'] = strVal(meta, 'name', pname);
            fallbackSnap['subtitle'] = '已连接插件仪表盘 · 点击直达详情';
            fallbackSnap['kind'] = 'metrics';
            fallbackSnap['metrics'] = dashMetrics;
            snapObj = fallbackSnap;
          } else if (dashResp.status !== 404) {
            throw new Error(`旧版插件仪表盘读取失败（HTTP ${dashResp.status}）`);
          }
        }
        if (!snapObj) { return null; }
        snapObj['pluginId'] = pid;
        snapObj['pluginName'] = strVal(snapObj, 'pluginName', strVal(snapObj, 'plugin_name', pname));
        snapObj['widgetKey'] = wkey;
        if (strVal(snapObj, 'title', '').length === 0) {
          snapObj['title'] = strVal(meta, 'name', pname);
        }
        return this.normalizePluginSnapshotEntry(compKey, snapObj, nowTime, scope, generation, syncEnvelope.expiresAt);
      }));
      for (let i = 0; i < batchResults.length; i++) {
        const normalized = batchResults[i];
        if (normalized) {
          entries.push(normalized);
        }
      }
    }

    if (!this.isCurrentWidgetSession(repo, generation, token, server, user)) { throw new Error('小组件会话已切换'); }
    const envelope: Record<string, Object> = {};
    envelope['scope'] = scope;
    envelope['state'] = 'ready';
    envelope['generation'] = syncEnvelope.generation;
    envelope['generatedAt'] = syncEnvelope.generatedAt;
    envelope['expiresAt'] = syncEnvelope.expiresAt;
    envelope['entries'] = entries;
    return envelope;
  }

  /** 统一插件卡片展示字段并保留生产者原有时间和期限，避免刷新时替旧缓存续命。 */
  private normalizePluginSnapshotEntry(
    compositeKey: string,
    raw: Record<string, Object>,
    fallbackTime: string,
    scope: string,
    generation: number,
    fallbackExpiry: number
  ): Record<string, Object> | null {
    const pid = strVal(raw, 'pluginId', strVal(raw, 'plugin_id', ''));
    if (pid.length === 0) { return null; }
    const pname = strVal(raw, 'pluginName', strVal(raw, 'plugin_name', pid));
    const wkey = strVal(raw, 'widgetKey', strVal(raw, 'key', ''));
    const entry: Record<string, Object> = {};
    entry['compositeKey'] = compositeKey;
    entry['pluginId'] = pid;
    entry['pluginName'] = pname;
    entry['widgetKey'] = wkey;
    entry['title'] = strVal(raw, 'title', pname);
    entry['subtitle'] = strVal(raw, 'subtitle', strVal(raw, 'message', ''));
    entry['kind'] = strVal(raw, 'kind', 'metrics');
    entry['accentHex'] = strVal(raw, 'accentHex', strVal(raw, 'accent_hex', '#317AF7'));
    entry['posterUrl'] = strVal(raw, 'posterUrl', strVal(raw, 'poster_url', strVal(raw, 'imageUrl', strVal(raw, 'image_url', ''))));
    const rawUpdatedAt = raw['updatedAt'];
    entry['updatedAt'] = typeof rawUpdatedAt === 'number'
      ? new Date(Number(rawUpdatedAt) * (Number(rawUpdatedAt) < 1000000000000 ? 1000 : 1)).toLocaleTimeString('zh-CN', { hour: '2-digit', minute: '2-digit' })
      : strVal(raw, 'updatedAt', fallbackTime);
    entry['scope'] = strVal(raw, 'scope', scope);
    entry['generation'] = numVal(raw, 'generation', generation);
    entry['state'] = strVal(raw, 'state', 'ready');
    entry['generatedAt'] = numVal(raw, 'generatedAt', Date.now());
    entry['expiresAt'] = numVal(raw, 'expiresAt', fallbackExpiry);
    entry['metricsJson'] = Array.isArray(raw['metrics']) ? JSON.stringify(raw['metrics']) : '[]';
    entry['itemsJson'] = Array.isArray(raw['items']) ? JSON.stringify(raw['items']) : '[]';
    entry['layoutJson'] = raw['layout'] && typeof raw['layout'] === 'object' ? JSON.stringify(raw['layout']) : '';
    entry['layoutsJson'] = raw['layouts'] && typeof raw['layouts'] === 'object' ? JSON.stringify(raw['layouts']) : '';
    return entry;
  }

  /** 按绑定布局投影经过作用域、认证代次和期限校验的三类卡片数据。 */
  private buildPayloadForBinding(
    binding: ActiveFormBinding,
    mainRaw: string,
    npRaw: string,
    pluginRaw: string,
    activeScope: string,
    activeGeneration: number,
    readStatus: NativeWidgetReadStatus
  ): Record<string, Object> {
    let appAccent = '#317AF7';
    try {
      if (typeof AppStorage !== 'undefined' && typeof AppStorage.get === 'function') {
        const storedAccent = AppStorage.get<string>('mp_accent_hex');
        if (storedAccent && storedAccent.length > 0) {
          appAccent = storedAccent;
        }
      }
    } catch {
      // ignore in headless FormExtension or isolated runtime
    }
    if (binding.formName === 'MoviePilotNowPlayingWidget') {
      const out: Record<string, Object> = {
        'formId': binding.formId,
        'dimension': binding.dimension,
        'accentHex': appAccent,
        'active': false,
        'pluginId': '',
        'pluginName': '',
        'title': '',
        'artist': '',
        'album': '',
        'lyrics': '',
        'artworkUrl': '',
        'isPlaying': false,
        'liked': false,
        'hasLike': false,
        'canNext': true,
        'canPrevious': true,
        'durationMs': 0,
        'positionMs': 0
      };
      const read = this.readWidgetSnapshot(npRaw, activeScope, activeGeneration, readStatus);
      out['snapshotState'] = read.state;
      out['statusText'] = this.widgetStatusText(read.state);
      const snap = read.snapshot;
      if (snap) {
        out['active'] = boolVal(snap, 'active', false);
        out['pluginId'] = strVal(snap, 'pluginId', strVal(snap, 'plugin_id', ''));
        out['pluginName'] = strVal(snap, 'pluginName', strVal(snap, 'plugin_name', ''));
        out['title'] = strVal(snap, 'title', '');
        out['artist'] = strVal(snap, 'artist', '');
        out['album'] = strVal(snap, 'album', '');
        out['lyrics'] = strVal(snap, 'lyrics', '');
        out['artworkUrl'] = strVal(snap, 'artworkUrl', strVal(snap, 'artwork_path', ''));
        out['isPlaying'] = boolVal(snap, 'isPlaying', boolVal(snap, 'is_playing', false));
        out['liked'] = boolVal(snap, 'liked', false);
        out['hasLike'] = boolVal(snap, 'hasLike', boolVal(snap, 'has_like', false));
        out['canNext'] = boolVal(snap, 'canNext', boolVal(snap, 'can_next', true));
        out['canPrevious'] = boolVal(snap, 'canPrevious', boolVal(snap, 'can_prev', true));
        out['durationMs'] = Math.max(0, Math.trunc(numVal(snap, 'durationMs', numVal(snap, 'duration_ms', 0))));
        out['positionMs'] = Math.max(0, Math.trunc(numVal(snap, 'positionMs', numVal(snap, 'position_ms', 0))));
      }
      return out;
    }

    if (binding.formName === 'MoviePilotPluginWidget') {
      const out: Record<string, Object> = {
        'formId': binding.formId,
        'dimension': binding.dimension,
        'hasWidget': false,
        'totalWidgets': 0,
        'pluginId': '',
        'pluginName': 'MoviePilot 插件',
        'widgetKey': '',
        'title': 'MoviePilot 插件',
        'subtitle': '打开 MoviePilot 自动同步已启用插件卡片',
        'kind': 'metrics',
        'accentHex': appAccent,
        'posterUrl': '',
        'updatedAt': '',
        'metricsJson': '[]',
        'itemsJson': '[]',
        'layoutJson': ''
      };
      const read = this.readWidgetSnapshot(pluginRaw, activeScope, activeGeneration, readStatus);
      out['snapshotState'] = read.state;
      out['statusText'] = this.widgetStatusText(read.state);
      const snapshotEntries = read.snapshot && Array.isArray(read.snapshot['entries'])
        ? read.snapshot['entries'] as Object[] : [];
      const list = snapshotEntries.filter((raw: Object): boolean => {
        const item = asRec(raw);
        return item !== null && strVal(item, 'scope', '') === activeScope &&
          numVal(item, 'generation', -1) === activeGeneration &&
          numVal(item, 'expiresAt', 0) > Date.now();
      });
      out['totalWidgets'] = list.length;
      if (list.length > 0) {
        const chosen = asRec(list[binding.pluginIndex % list.length]);
        if (chosen) {
          out['hasWidget'] = true;
          out['pluginId'] = strVal(chosen, 'pluginId', '');
          out['pluginName'] = strVal(chosen, 'pluginName', '插件');
          out['widgetKey'] = strVal(chosen, 'widgetKey', '');
          out['title'] = strVal(chosen, 'title', '插件');
          out['subtitle'] = strVal(chosen, 'subtitle', '');
          out['kind'] = strVal(chosen, 'kind', 'metrics');
          out['accentHex'] = strVal(chosen, 'accentHex', appAccent);
          out['posterUrl'] = strVal(chosen, 'posterUrl', strVal(chosen, 'imageUrl', ''));
          out['updatedAt'] = strVal(chosen, 'updatedAt', '');
          out['metricsJson'] = strVal(chosen, 'metricsJson', '[]');
          out['itemsJson'] = strVal(chosen, 'itemsJson', '[]');
          const sizeKey = binding.dimension === '2*2' ? 'small' : (binding.dimension === '4*4' ? 'large' : 'medium');
          let layoutJson = strVal(chosen, 'layoutJson', '');
          const layoutsRec = asRec(parseJson(strVal(chosen, 'layoutsJson', '')));
          if (layoutsRec && layoutsRec[sizeKey] !== undefined && layoutsRec[sizeKey] !== null) {
            layoutJson = JSON.stringify(layoutsRec[sizeKey]);
          }
          out['layoutJson'] = layoutJson;
        }
      }
      return out;
    }

    // 主体卡片
    const read = this.readWidgetSnapshot(mainRaw, activeScope, activeGeneration, readStatus);
    const content = ['overview', 'downloads', 'imports', 'subscriptions'].includes(binding.content) &&
      (binding.content !== 'downloads' || (MoviePilotRepository.isResourceSearchEnabled() && read.snapshot?.['downloads'] !== undefined))
      ? binding.content
      : 'overview';
    const deepLink = content === 'downloads'
      ? 'moviepilot://downloading'
      : (content === 'imports' ? 'moviepilot://history' : (content === 'subscriptions' ? 'moviepilot://subscribe' : 'moviepilot://dashboard'));
    const title = content === 'downloads'
      ? '下载状态'
      : (content === 'imports' ? '近期入库' : (content === 'subscriptions' ? '订阅' : '系统概览'));

    const out: Record<string, Object> = {
      'formId': binding.formId,
      'dimension': binding.dimension,
      'accentHex': appAccent,
      'content': content,
      'title': title,
      'deepLink': deepLink,
      'showMediaNames': binding.showMediaNames,
      'server': 'MoviePilot',
      'movies': 0,
      'tvs': 0,
      'speed': '0 B/s',
      'updatedAt': '',
      'metricsJson': '[]',
      'itemsJson': '[]'
    };
    out['snapshotState'] = read.state;
    out['statusText'] = this.widgetStatusText(read.state);
    const snap = read.snapshot;
    if (snap) {
      out['server'] = strVal(snap, 'server', 'MoviePilot');
      out['movies'] = Math.trunc(numVal(snap, 'movies', 0));
      out['tvs'] = Math.trunc(numVal(snap, 'tvs', 0));
      out['speed'] = strVal(snap, 'speed', '');
      const sampledAt = nativeWidgetSampleTime(numVal(snap, 'generatedAt', 0));
      out['updatedAt'] = sampledAt || strVal(snap, 'updatedAt', '');
      const sec = asRec(snap[content]);
      if (sec) {
        out['title'] = strVal(sec, 'title', title);
        if (!sampledAt) { out['updatedAt'] = strVal(sec, 'updatedAt', strVal(snap, 'updatedAt', '')); }
        out['metricsJson'] = Array.isArray(sec['metrics']) ? JSON.stringify(sec['metrics']) : '[]';
        const rawItems = Array.isArray(sec['items']) ? (sec['items'] as Object[]) : [];
        const items: Record<string, Object>[] = [];
        for (let i = 0; i < rawItems.length; i++) {
          const r = asRec(rawItems[i]);
          if (!r) { continue; }
          const row: Record<string, Object> = {
            'id': strVal(r, 'id', `item-${i}`),
            'title': binding.showMediaNames ? strVal(r, 'title', `项目 ${i + 1}`) : `项目 ${i + 1}`,
            'subtitle': binding.showMediaNames ? strVal(r, 'subtitle', '') : ''
          };
          if (r['progress'] !== undefined && r['progress'] !== null) {
            row['progress'] = numVal(r, 'progress', 0);
          }
          items.push(row);
        }
        out['itemsJson'] = JSON.stringify(items);
      }
    }
    return out;
  }

  /** 把卡片私有数据状态转换为清晰且一致的用户提示。 */
  private widgetStatusText(state: string): string {
    if (state === 'stale') { return '刷新失败，显示上次有效数据'; }
    if (state === 'expired') { return '数据已过期，请打开应用刷新'; }
    if (state === 'logged_out') { return '登录后显示私有数据'; }
    if (state === 'unavailable') { return '暂时无法读取当前账号的小组件数据，请打开应用刷新'; }
    return '';
  }
}
