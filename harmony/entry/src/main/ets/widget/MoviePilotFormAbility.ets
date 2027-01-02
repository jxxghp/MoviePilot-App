import { FormExtensionAbility, formBindingData, formProvider } from '@kit.FormKit';
import { preferences } from '@kit.ArkData';
import { Want, common } from '@kit.AbilityKit';
import { NativeWidgetBackground, NativeWidgetReadGuard, WidgetBackgroundResult, nativeWidgetSampleTime } from '@moviepilot/core_rust_bridge';

/** 单张已放置鸿蒙桌面卡片的持久化绑定记录。 */
interface ActiveFormBindingRecord {
  formId: string;
  formName: string;
  dimension: string;
  content: string;
  showMediaNames: boolean;
  pluginIndex: number;
  pluginKey: string;
}

const SECURE_PREF_NAME: string = 'mp_harmony_secure_store';
const KEY_ACTIVE_BINDINGS: string = 'mp_active_form_bindings_v1';
const KEY_ACTIVE_WIDGET_SCOPE: string = 'mp_active_widget_scope_v1';
const KEY_ACTIVE_WIDGET_GENERATION: string = 'mp_active_widget_generation_v1';
const KEY_WIDGET_READ_BLOCK: string = 'mp_widget_read_block_v1';
const KEY_MAIN_SNAPSHOT: string = 'mp_widget_snapshot_v1';
const KEY_NOW_PLAYING: string = 'mp_now_playing_widget_v1';
const KEY_PLUGIN_SNAPSHOTS: string = 'mp_plugin_widgets_snapshots_v1';
const MAIN_FORM = 'MoviePilotWidget';
const MAIN_CONTENT_ORDER: string[] = ['overview', 'downloads', 'imports', 'subscriptions'];

/** 卡片读取结果，区分可投影快照与登录、过期或不可用状态。 */
interface WidgetSnapshotRead {
  snapshot: Record<string, Object> | null;
  state: string;
}

/** 只接受普通对象，避免数组和空值进入卡片字段投影。 */
function asRecord(val: Object | null | undefined): Record<string, Object> | null {
  if (val !== null && val !== undefined && typeof val === 'object' && !Array.isArray(val)) {
    return val as Record<string, Object>;
  }
  return null;
}

/** 读取字符串字段，缺失时使用卡片安全默认值。 */
function strField(obj: Record<string, Object> | null, key: string, fallback: string = ''): string {
  if (!obj || obj[key] === undefined || obj[key] === null) {
    return fallback;
  }
  return String(obj[key]);
}

/** 读取有限数值字段，拒绝无效数字进入卡片统计。 */
function numField(obj: Record<string, Object> | null, key: string, fallback: number = 0): number {
  if (!obj || obj[key] === undefined || obj[key] === null) {
    return fallback;
  }
  const n = Number(obj[key]);
  return Number.isFinite(n) ? n : fallback;
}

/** 兼容布尔值与字符串值，并保留缺失字段的默认状态。 */
function boolField(obj: Record<string, Object> | null, key: string, fallback: boolean = false): boolean {
  if (!obj || obj[key] === undefined || obj[key] === null) {
    return fallback;
  }
  if (typeof obj[key] === 'boolean') {
    return obj[key] as boolean;
  }
  return String(obj[key]).toLowerCase() === 'true';
}

/** 只接受当前登录作用域且未超过期限的私有快照，错账号和旧格式均返回安全空态。 */
function readWidgetSnapshot(context: common.Context, pref: preferences.Preferences | null, key: string): WidgetSnapshotRead {
  if (!pref) { return { snapshot: null, state: 'logged_out' }; }
  try {
    if (String(pref.getSync(KEY_WIDGET_READ_BLOCK, '') ?? '') === 'logged_out') {
      return { snapshot: null, state: 'logged_out' };
    }
    const scope = String(pref.getSync(KEY_ACTIVE_WIDGET_SCOPE, '') ?? '');
    if (scope.length === 0) { return { snapshot: null, state: 'logged_out' }; }
    const generation = Number(pref.getSync(KEY_ACTIVE_WIDGET_GENERATION, -1));
    const status = NativeWidgetReadGuard.status(context, scope, generation);
    if (status !== 'allowed') { return { snapshot: null, state: status }; }
    const raw = String(pref.getSync(key, '') ?? '');
    const envelope = asRecord(raw.length > 2 ? JSON.parse(raw) as Object : null);
    if (!envelope || strField(envelope, 'scope', '') !== scope || numField(envelope, 'generation', -1) !== generation) {
      return { snapshot: null, state: 'unavailable' };
    }
    const expiresAt = numField(envelope, 'expiresAt', 0);
    if (expiresAt <= Date.now()) { return { snapshot: null, state: 'expired' }; }
    const state = strField(envelope, 'state', 'ready');
    if (state !== 'ready' && state !== 'stale') {
      return { snapshot: null, state: 'expired' };
    }
    return { snapshot: envelope, state: state };
  } catch {
    return { snapshot: null, state: 'expired' };
  }
}

/** 将卡片状态映射为用户可理解的登录、刷新失败或数据过期提示。 */
function widgetStatusText(state: string): string {
  if (state === 'stale') { return '刷新失败，显示上次有效数据'; }
  if (state === 'expired') { return '数据已过期，请打开应用刷新'; }
  if (state === 'authorization_expired') { return '请在 App 中重新启用'; }
  if (state === 'logged_out') { return '登录后显示私有数据'; }
  if (state === 'unavailable') { return '暂时无法读取当前账号的小组件数据，请打开应用刷新'; }
  return '';
}

/** 将系统尺寸编码统一为受支持的卡片布局名称。 */
function mapDimensionCode(rawDim: Object | undefined): string {
  const code = Number(rawDim);
  if (code === 2) {
    return '2*2';
  }
  if (code === 4) {
    return '4*4';
  }
  const rawStr = rawDim !== undefined ? String(rawDim) : '';
  if (rawStr === '2*2' || rawStr === '2*4' || rawStr === '4*4') {
    return rawStr;
  }
  return '2*4';
}

/** 把主体分区键转换为卡片标题。 */
function titleForMainContent(content: string): string {
  if (content === 'downloads') { return '下载状态'; }
  if (content === 'imports') { return '近期入库'; }
  if (content === 'subscriptions') { return '订阅'; }
  return '系统概览';
}

/** 为主体分区生成对应的应用业务深链。 */
function deepLinkForMainContent(content: string): string {
  if (content === 'downloads') { return 'moviepilot://downloading'; }
  if (content === 'imports') { return 'moviepilot://history'; }
  if (content === 'subscriptions') { return 'moviepilot://subscribe'; }
  return 'moviepilot://dashboard';
}

/**
 * 鸿蒙原生桌面服务卡片 FormExtensionAbility：
 * 统一管理 `MoviePilotWidget`（主体 4 类卡片）、`MoviePilotNowPlayingWidget`（正在播放）
 * 与 `MoviePilotPluginWidget`（插件预设与声明式自定义布局）的绑定登记、快照投影及卡片内事件交互。
 */
export default class MoviePilotFormAbility extends FormExtensionAbility {
  private refreshSequence: number = 0;
  private pendingRefresh: Map<string, number> = new Map<string, number>();
  private interactiveRefresh: Set<string> = new Set<string>();

  /** 打开卡片共享偏好，读取失败时交由投影层显示安全空态。 */
  private openStore(): preferences.Preferences | null {
    try {
      return preferences.getPreferencesSync(this.context, { name: SECURE_PREF_NAME });
    } catch {
      return null;
    }
  }

  /** 恢复已放置卡片的布局偏好，损坏条目不产生私有内容。 */
  private readBindingsMap(pref: preferences.Preferences | null): Record<string, ActiveFormBindingRecord> {
    const empty: Record<string, ActiveFormBindingRecord> = {};
    if (!pref) { return empty; }
    try {
      const raw = String(pref.getSync(KEY_ACTIVE_BINDINGS, '') ?? '');
      if (raw.length < 2) { return empty; }
      const parsed = asRecord(JSON.parse(raw) as Object);
      if (!parsed) { return empty; }
      const keys = Object.keys(parsed);
      for (let i = 0; i < keys.length; i++) {
        const fid = keys[i];
        const rec = asRecord(parsed[fid]);
        if (!rec) { continue; }
        empty[fid] = {
          formId: fid,
          formName: strField(rec, 'formName', 'MoviePilotWidget'),
          dimension: strField(rec, 'dimension', '2*4'),
          content: strField(rec, 'content', 'overview'),
          showMediaNames: boolField(rec, 'showMediaNames', true),
          pluginIndex: Math.max(0, Math.trunc(numField(rec, 'pluginIndex', 0))),
          pluginKey: strField(rec, 'pluginKey', '')
        };
      }
    } catch {
      // ignore malformed binding map
    }
    return empty;
  }

  /** 保存卡片布局偏好，存储失败不会产生未处理异常或改变私有快照授权。 */
  private saveBindingsMap(pref: preferences.Preferences | null, map: Record<string, ActiveFormBindingRecord>): void {
    if (!pref) { return; }
    try {
      pref.putSync(KEY_ACTIVE_BINDINGS, JSON.stringify(map));
      pref.flush().catch(() => {});
    } catch {
      // ignore flush error in form sandbox
    }
  }

  /** 只对当前有效快照中明确存在的下载分区开放桌面入口和深链。 */
  private mainContentOrder(pref: preferences.Preferences | null): string[] {
    const snapshot = readWidgetSnapshot(this.context, pref, KEY_MAIN_SNAPSHOT).snapshot;
    return snapshot && snapshot['downloads'] !== undefined ? MAIN_CONTENT_ORDER : ['overview', 'imports', 'subscriptions'];
  }

  /** 主体卡片仅投影当前账号未过期的数据，失败时返回无私有内容的状态。 */
  private buildMainCardPayload(
    pref: preferences.Preferences | null,
    binding: ActiveFormBindingRecord,
    background: WidgetBackgroundResult | null = null,
    backgroundExpected: boolean = false
  ): Record<string, Object> {
    const content = this.mainContentOrder(pref).includes(binding.content) ? binding.content : 'overview';
    const out: Record<string, Object> = {};
    out['formId'] = binding.formId;
    out['dimension'] = binding.dimension;
    out['content'] = content;
    out['title'] = titleForMainContent(content);
    out['deepLink'] = deepLinkForMainContent(content);
    out['showMediaNames'] = binding.showMediaNames;
    out['server'] = 'MoviePilot';
    out['movies'] = 0;
    out['tvs'] = 0;
    out['speed'] = '0 B/s';
    out['updatedAt'] = '';
    out['metricsJson'] = '[]';
    out['itemsJson'] = '[]';
    if (backgroundExpected) {
      const state = background?.state ?? 'unavailable';
      out['snapshotState'] = state;
      out['statusText'] = widgetStatusText(state === 'expired' ? 'authorization_expired' :
        (state === 'stale_expired' ? 'expired' : state));
      if (background && background.section && content === binding.content) {
        out['updatedAt'] = nativeWidgetSampleTime(background.generatedAt);
        this.projectMainSection(out, binding, background.section);
      }
      return out;
    }
    const read = readWidgetSnapshot(this.context, pref, KEY_MAIN_SNAPSHOT);
    out['snapshotState'] = read.state;
    out['statusText'] = widgetStatusText(read.state);

    if (!pref) { return out; }
    try {
      const snap = read.snapshot;
      if (snap) {
          const movies = Math.trunc(numField(snap, 'movies', 0));
          const tvs = Math.trunc(numField(snap, 'tvs', 0));
          const speed = strField(snap, 'speed', '');
          out['server'] = strField(snap, 'server', 'MoviePilot');
          out['movies'] = movies;
          out['tvs'] = tvs;
          out['speed'] = speed;
          const sampledAt = nativeWidgetSampleTime(numField(snap, 'generatedAt', 0));
          out['updatedAt'] = sampledAt || strField(snap, 'updatedAt', '');

          const sec = asRecord(snap[content]);
          if (sec) {
            if (!sampledAt) { out['updatedAt'] = strField(sec, 'updatedAt', strField(snap, 'updatedAt', '')); }
            this.projectMainSection(out, binding, sec);
          } else {
            const fallbackMetrics: Record<string, Object>[] = [
              { 'id': 'movies', 'title': '电影', 'value': `${movies}`, 'tone': 'default' },
              { 'id': 'tvs', 'title': '电视剧', 'value': `${tvs}`, 'tone': 'default' },
            ];
            if (speed) { fallbackMetrics.push({ 'id': 'speed', 'title': '下载速度', 'value': speed, 'tone': 'success' }); }
            out['metricsJson'] = JSON.stringify(fallbackMetrics);
          }
        }
    } catch {
      // keep safe fallback
    }
    return out;
  }

  /** 两个刷新入口使用同一隐私开关，逐行只传递卡片允许展示的字段。 */
  private projectMainSection(out: Record<string, Object>, binding: ActiveFormBindingRecord,
    section: Record<string, Object>): void {
    out['title'] = strField(section, 'title', String(out['title']));
    const metrics = Array.isArray(section['metrics']) ? section['metrics'] as Object[] : [];
    const items = Array.isArray(section['items']) ? section['items'] as Object[] : [];
    const projected: Record<string, Object>[] = [];
    for (let i = 0; i < items.length; i++) {
      const item = asRecord(items[i]);
      if (!item) { continue; }
      const hidden = `项目 ${i + 1}`;
      const row: Record<string, Object> = {
        'id': binding.showMediaNames ? strField(item, 'id', `item-${i}`) : `item-${i}`,
        'title': binding.showMediaNames ? strField(item, 'title', hidden) : hidden,
        'subtitle': binding.showMediaNames ? strField(item, 'subtitle', '') : ''
      };
      if (item['progress'] !== undefined && item['progress'] !== null) { row['progress'] = numField(item, 'progress', 0); }
      projected.push(row);
    }
    out['metricsJson'] = JSON.stringify(metrics);
    out['itemsJson'] = JSON.stringify(projected);
  }

  /** 正在播放卡片同时验证作用域、认证代次和独立撤销标记。 */
  private buildNowPlayingPayload(
    pref: preferences.Preferences | null,
    binding: ActiveFormBindingRecord
  ): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['formId'] = binding.formId;
    out['dimension'] = binding.dimension;
    out['active'] = false;
    out['pluginId'] = '';
    out['pluginName'] = '';
    out['title'] = '';
    out['artist'] = '';
    out['album'] = '';
    out['lyrics'] = '';
    out['artworkUrl'] = '';
    out['isPlaying'] = false;
    out['liked'] = false;
    out['hasLike'] = false;
    out['canNext'] = true;
    out['canPrevious'] = true;
    out['durationMs'] = 0;
    out['positionMs'] = 0;
    const read = readWidgetSnapshot(this.context, pref, KEY_NOW_PLAYING);
    out['snapshotState'] = read.state;
    out['statusText'] = widgetStatusText(read.state);

    if (!pref) { return out; }
    try {
      const snap = read.snapshot;
      if (snap) {
          out['active'] = boolField(snap, 'active', false);
          out['pluginId'] = strField(snap, 'pluginId', strField(snap, 'plugin_id', ''));
          out['pluginName'] = strField(snap, 'pluginName', strField(snap, 'plugin_name', ''));
          out['title'] = strField(snap, 'title', '');
          out['artist'] = strField(snap, 'artist', '');
          out['album'] = strField(snap, 'album', '');
          out['lyrics'] = strField(snap, 'lyrics', '');
          out['artworkUrl'] = strField(snap, 'artworkUrl', strField(snap, 'artwork_path', ''));
          out['isPlaying'] = boolField(snap, 'isPlaying', boolField(snap, 'is_playing', false));
          out['liked'] = boolField(snap, 'liked', false);
          out['hasLike'] = boolField(snap, 'hasLike', boolField(snap, 'has_like', false));
          out['canNext'] = boolField(snap, 'canNext', boolField(snap, 'can_next', true));
          out['canPrevious'] = boolField(snap, 'canPrevious', boolField(snap, 'can_prev', true));
          out['durationMs'] = Math.max(0, Math.trunc(numField(snap, 'durationMs', numField(snap, 'duration_ms', 0))));
          out['positionMs'] = Math.max(0, Math.trunc(numField(snap, 'positionMs', numField(snap, 'position_ms', 0))));
        }
    } catch {
      // keep idle state
    }
    return out;
  }

  /** 插件卡片校验外层快照和单项期限，无归属缓存不参与投影。 */
  private buildPluginCardPayload(
    pref: preferences.Preferences | null,
    binding: ActiveFormBindingRecord
  ): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['formId'] = binding.formId;
    out['dimension'] = binding.dimension;
    out['hasWidget'] = false;
    out['totalWidgets'] = 0;
    out['pluginId'] = '';
    out['pluginName'] = 'MoviePilot 插件';
    out['widgetKey'] = '';
    out['title'] = 'MoviePilot 插件';
    out['subtitle'] = '打开 MoviePilot 自动同步已启用插件卡片';
    out['kind'] = 'metrics';
    out['accentHex'] = '#317AF7';
    out['posterUrl'] = '';
    out['updatedAt'] = '';
    out['metricsJson'] = '[]';
    out['itemsJson'] = '[]';
    out['layoutJson'] = '';
    const read = readWidgetSnapshot(this.context, pref, KEY_PLUGIN_SNAPSHOTS);
    out['snapshotState'] = read.state;
    out['statusText'] = widgetStatusText(read.state);

    if (!pref) { return out; }
    try {
      const envelope = read.snapshot;
      if (envelope) {
        const parsed = envelope['entries'];
        const list = (Array.isArray(parsed) ? (parsed as Object[]) : []).filter((raw: Object): boolean => {
          const item = asRecord(raw);
          return item !== null && strField(item, 'scope', '') === strField(envelope, 'scope', '') &&
            numField(item, 'generation', -1) === numField(envelope, 'generation', -2) && numField(item, 'expiresAt', 0) > Date.now();
        });
        if (read.state === 'stale') { out['statusText'] = widgetStatusText('stale'); }
        out['totalWidgets'] = list.length;
        if (list.length > 0) {
          let targetIdx = binding.pluginIndex % list.length;
          if (binding.pluginKey.length > 0) {
            for (let i = 0; i < list.length; i++) {
              const candidate = asRecord(list[i]);
              if (candidate && strField(candidate, 'compositeKey', '') === binding.pluginKey) {
                targetIdx = i;
                break;
              }
            }
          }
          const chosen = asRecord(list[targetIdx]);
          if (chosen) {
            out['hasWidget'] = true;
            out['pluginId'] = strField(chosen, 'pluginId', '');
            out['pluginName'] = strField(chosen, 'pluginName', '插件');
            out['widgetKey'] = strField(chosen, 'widgetKey', '');
            out['title'] = strField(chosen, 'title', strField(chosen, 'pluginName', '插件'));
            out['subtitle'] = strField(chosen, 'subtitle', '');
            out['kind'] = strField(chosen, 'kind', 'metrics');
            out['accentHex'] = strField(chosen, 'accentHex', '#317AF7');
            out['posterUrl'] = strField(chosen, 'posterUrl', strField(chosen, 'imageUrl', ''));
            out['updatedAt'] = strField(chosen, 'updatedAt', '');
            out['metricsJson'] = strField(chosen, 'metricsJson', '[]');
            out['itemsJson'] = strField(chosen, 'itemsJson', '[]');

            const sizeKey = binding.dimension === '2*2' ? 'small' : (binding.dimension === '4*4' ? 'large' : 'medium');
            let resolvedLayout = strField(chosen, 'layoutJson', '');
            const layoutsRaw = strField(chosen, 'layoutsJson', '');
            if (layoutsRaw.length > 2) {
              const layoutsRec = asRecord(JSON.parse(layoutsRaw) as Object);
              if (layoutsRec && layoutsRec[sizeKey] !== undefined && layoutsRec[sizeKey] !== null) {
                resolvedLayout = JSON.stringify(layoutsRec[sizeKey]);
              }
            }
            out['layoutJson'] = resolvedLayout;
          }
        }
      }
    } catch {
      // keep default guidance state
    }
    return out;
  }

  /** 按登记的卡片类型分派到各自的作用域校验与投影。 */
  private createBindingPayload(
    pref: preferences.Preferences | null,
    binding: ActiveFormBindingRecord
  ): Record<string, Object> {
    if (binding.formName === 'MoviePilotNowPlayingWidget') {
      return this.buildNowPlayingPayload(pref, binding);
    }
    if (binding.formName === 'MoviePilotPluginWidget') {
      return this.buildPluginCardPayload(pref, binding);
    }
    return this.buildMainCardPayload(pref, binding);
  }

  /** 添加桌面卡片时登记活跃 `formId` 并按卡片种类与尺寸生成初始绑定数据。 */
  onAddForm(want: Want): formBindingData.FormBindingData {
    const params = want.parameters ?? {};
    const formId = String(params['ohos.extra.param.key.form_identity'] ?? '');
    const formName = String(params['ohos.extra.param.key.form_name'] ?? 'MoviePilotWidget');
    const dimension = mapDimensionCode(params['ohos.extra.param.key.form_dimension']);

    const pref = this.openStore();
    const map = this.readBindingsMap(pref);
    const existing = formId.length > 0 ? map[formId] : undefined;
    const record: ActiveFormBindingRecord = {
      formId: formId,
      formName: formName,
      dimension: dimension,
      content: existing ? existing.content : 'overview',
      showMediaNames: existing ? existing.showMediaNames : true,
      pluginIndex: existing ? existing.pluginIndex : 0,
      pluginKey: existing ? existing.pluginKey : ''
    };
    if (formId.length > 0) {
      map[formId] = record;
      this.saveBindingsMap(pref, map);
    }
    return formBindingData.createFormBindingData(this.createBindingPayload(pref, record));
  }

  /** 定时或系统请求更新指定桌面卡片。 */
  onUpdateForm(formId: string): void {
    const pref = this.openStore();
    const map = this.readBindingsMap(pref);
    const record: ActiveFormBindingRecord = map[formId] ?? {
      formId: formId,
      formName: MAIN_FORM,
      dimension: '2*4',
      content: 'overview',
      showMediaNames: true,
      pluginIndex: 0,
      pluginKey: ''
    };
    if (map[formId] && record.formName === MAIN_FORM && !this.mainContentOrder(pref).includes(record.content)) {
      record.content = 'overview';
      this.saveBindingsMap(pref, map);
    }
    if (map[formId] && record.formName === MAIN_FORM && NativeWidgetBackground.hasGrant(this.context)) {
      const revision = ++this.refreshSequence;
      this.pendingRefresh.set(formId, revision);
      // 切换分区或隐藏名称时立即收起之前的内容，等待新分区投影。
      if (this.interactiveRefresh.delete(formId)) { this.publishAwaitingRefresh(pref, record); }
      this.refreshMainForm(record, revision).catch(() => {});
      return;
    }
    this.pendingRefresh.delete(formId);
    try {
      const payload = this.createBindingPayload(pref, record);
      formProvider.updateForm(formId, formBindingData.createFormBindingData(payload)).catch(() => {});
    } catch {
      // ignore form update error
    }
  }

  /** 立即替换旧内容，网络返回后会再次通过授权与绑定检查。 */
  private publishAwaitingRefresh(pref: preferences.Preferences | null, record: ActiveFormBindingRecord): void {
    const payload = this.buildMainCardPayload(pref, record, null, true);
    payload['statusText'] = '正在读取…';
    payload['snapshotState'] = 'loading';
    formProvider.updateForm(record.formId, formBindingData.createFormBindingData(payload)).catch(() => {});
  }

  /** 定时拉取使用受限授权。网络完成后重新读取卡片绑定和隐私开关。 */
  private async refreshMainForm(binding: ActiveFormBindingRecord, revision: number): Promise<void> {
    let result: WidgetBackgroundResult | null = null;
    try {
      result = await NativeWidgetBackground.refresh(this.context, binding.content);
    } catch {}
    if (this.pendingRefresh.get(binding.formId) !== revision) { return; }
    this.pendingRefresh.delete(binding.formId);
    const pref = this.openStore();
    const current = this.readBindingsMap(pref)[binding.formId];
    if (!current || current.formName !== MAIN_FORM || current.content !== binding.content) { return; }
    const active = NativeWidgetBackground.hasGrant(this.context);
    if (result && !NativeWidgetBackground.mayPublish(this.context, result)) { return; }
    const payload = active
      ? this.buildMainCardPayload(pref, current, result, true)
      : this.createBindingPayload(pref, current);
    if (result && !NativeWidgetBackground.mayPublish(this.context, result)) { return; }
    await formProvider.updateForm(binding.formId, formBindingData.createFormBindingData(payload));
  }

  /** 卡片从桌面移除时清理持久化活跃登记。 */
  onRemoveForm(formId: string): void {
    this.pendingRefresh.delete(formId);
    this.interactiveRefresh.delete(formId);
    const pref = this.openStore();
    const map = this.readBindingsMap(pref);
    if (map[formId] !== undefined) {
      const next: Record<string, ActiveFormBindingRecord> = {};
      const keys = Object.keys(map);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (k !== formId) {
          next[k] = map[k];
        }
      }
      this.saveBindingsMap(pref, next);
    }
  }

  /** 处理桌面卡片内直接点击事件（主体四视图循环切换、隐私脱敏开关、插件卡片轮换与乐观播控）。 */
  onFormEvent(formId: string, message: string): void {
    const pref = this.openStore();
    const map = this.readBindingsMap(pref);
    const current = map[formId];
    let actionType = '';
    try {
      const msgObj = asRecord(JSON.parse(message) as Object);
      actionType = strField(msgObj, 'action', message);
    } catch {
      actionType = message.trim();
    }

    if (current && actionType === 'cycleContent') {
      const order = this.mainContentOrder(pref);
      const curIdx = order.indexOf(current.content);
      const nextContent = order[(curIdx + 1) % order.length];
      current.content = nextContent;
      map[formId] = current;
      this.saveBindingsMap(pref, map);
      if (current.formName === MAIN_FORM && NativeWidgetBackground.hasGrant(this.context)) {
        this.interactiveRefresh.add(formId);
        this.onUpdateForm(formId);
        return;
      }
      const payload = this.createBindingPayload(pref, current);
      formProvider.updateForm(formId, formBindingData.createFormBindingData(payload)).catch(() => {});
      return;
    }

    if (current && actionType === 'togglePrivacy') {
      current.showMediaNames = !current.showMediaNames;
      map[formId] = current;
      this.saveBindingsMap(pref, map);
      if (current.formName === MAIN_FORM && NativeWidgetBackground.hasGrant(this.context)) {
        this.interactiveRefresh.add(formId);
        this.onUpdateForm(formId);
        return;
      }
      const payload = this.createBindingPayload(pref, current);
      formProvider.updateForm(formId, formBindingData.createFormBindingData(payload)).catch(() => {});
      return;
    }

    if (current && actionType === 'cyclePlugin') {
      current.pluginIndex = current.pluginIndex + 1;
      current.pluginKey = '';
      map[formId] = current;
      this.saveBindingsMap(pref, map);
      const payload = this.createBindingPayload(pref, current);
      formProvider.updateForm(formId, formBindingData.createFormBindingData(payload)).catch(() => {});
      return;
    }

    if (pref && (actionType === 'togglePlayPause' || actionType === 'toggleLike')) {
      try {
        const read = readWidgetSnapshot(this.context, pref, KEY_NOW_PLAYING);
        const npObj = read.snapshot;
        if (npObj && boolField(npObj, 'active', false)) {
          if (actionType === 'togglePlayPause') {
            const curPlay = boolField(npObj, 'isPlaying', boolField(npObj, 'is_playing', false));
            npObj['isPlaying'] = !curPlay;
          } else if (boolField(npObj, 'hasLike', boolField(npObj, 'has_like', false))) {
            npObj['liked'] = !boolField(npObj, 'liked', false);
          }
          // 保留作用域和原期限；点击播控只改内容，不得延长旧快照寿命。
          npObj['updatedAt'] = Date.now();
          pref.putSync(KEY_NOW_PLAYING, JSON.stringify(npObj));
          pref.flush().catch(() => {});
        }
      } catch {
        // ignore optimistic write failure
      }
      this.onUpdateForm(formId);
      return;
    }

    this.onUpdateForm(formId);
  }
}
