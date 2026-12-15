import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { RustCoreBridge } from '../bridge/RustCoreBridge';
import { NativeHttpResponse } from '../network/NativeRcpTransport';
import { NativeHuksStore } from '../security/NativeHuksStore';
import { NATIVE_WIDGET_SNAPSHOT_TTL_MS } from './NativeWidgetSession';

/** 独立于主应用会话的小组件授权，完整内容经过 HUKS 封装。 */
interface WidgetBackgroundGrant {
  base: string;
  account: string;
  owner: string;
  registrationId: string;
  secret: string;
  expiresAt: number;
}

/** 冷启动的表单持有授权和对应文件版本，提交前重新比对。 */
interface WidgetGrantLease {
  grant: WidgetBackgroundGrant;
  sealed: string;
}

/** 桌面卡片设置区分第一次启用、已授权和重新启用。 */
export type WidgetBackgroundStatus = 'off' | 'enabled' | 'expired';

/** 仅在前台启用时传入当前账号的注册、查询和代次接口。 */
export interface WidgetBackgroundRegistration {
  /** 读取当时的规范服务地址，换实例后调用方可立即失效。 */
  baseUrl: () => string;
  /** 读取当前已认证账号的本机作用域。 */
  accountStorageScope: () => string;
  /** 使用主应用既有的认证代次。 */
  settingsSessionGeneration: () => number;
  /** 使用当前账号只读查询服务端的小组件归属。 */
  get: (segments: string[]) => Promise<NativeHttpResponse>;
  /** 使用当前账号登记小组件安装。 */
  postJson: (segments: string[], payload: string) => Promise<NativeHttpResponse>;
}

/** 表单刷新结果带有仍需校验的授权版本，供写入桌面前最后一次核对。 */
export interface WidgetBackgroundResult {
  registrationId: string;
  sealed: string;
  state: string;
  generatedAt: number;
  expiresAt: number;
  section: Record<string, Object> | null;
}

const MAX_RESPONSE_BYTES = 32 * 1024;
const WIDGET_MAX_SECONDS = 24 * 60 * 60;
const CONTENTS = ['overview', 'downloads', 'imports', 'subscriptions'];
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const OWNER = /^[0-9a-f]{32}$/;
const SECRET = /^[A-Za-z0-9_-]{43}$/;
const GRANT_DISABLED = 'disabled';

/** 仅读取对象字段，数组或其他 JSON 值不能作为协议记录。 */
function objectValue(value: Object | null | undefined): Record<string, Object> | null {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object> : null;
}

/** 不存在的本地记录等同未启用，其他读取错误保留给调用方。 */
function readText(path: string): string {
  try { return fileIo.readTextSync(path); } catch (error) {
    if ((error as BusinessError).code === 13900002) { return ''; }
    throw error as Error;
  }
}

/** 在同一目录写入完整文件后替换，跨进程的读取方始终见到完整记录。 */
function writeText(context: common.Context, name: string, value: string): void {
  const destination = context.filesDir + '/' + name;
  const pending = destination + '.' + util.generateRandomUUID();
  try {
    const file = fileIo.openSync(pending, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      const bytes = new util.TextEncoder().encodeInto(value);
      if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.length) { throw new Error('小组件文件写入不完整'); }
      fileIo.fsyncSync(file.fd);
    } finally {
      fileIo.closeSync(file);
    }
    fileIo.renameSync(pending, destination);
    syncDirectory(context);
  } finally {
    try { removeText(pending); } catch {}
  }
}

/** 删除缺失记录成功，存储失败必须和成功停用区分。 */
function removeText(path: string): void {
  try { fileIo.unlinkSync(path); } catch (error) {
    if ((error as BusinessError).code !== 13900002) { throw error as Error; }
  }
}

/** 同步目录中的授权替换或删除。 */
function syncDirectory(context: common.Context): void {
  const directory = fileIo.openSync(context.filesDir, fileIo.OpenMode.READ_ONLY);
  try { fileIo.fsyncSync(directory.fd); } finally { fileIo.closeSync(directory); }
}

/** 检查服务器颁发的令牌只能用于对应的专用注册记录。 */
function validGrant(grant: WidgetBackgroundGrant): boolean {
  if (!grant || typeof grant.base !== 'string' || typeof grant.account !== 'string' || !grant.account ||
    typeof grant.registrationId !== 'string' || !UUID.test(grant.registrationId) ||
    typeof grant.secret !== 'string' || typeof grant.owner !== 'string' || !OWNER.test(grant.owner) ||
    typeof grant.expiresAt !== 'number' || !Number.isFinite(grant.expiresAt) || grant.expiresAt <= 0) {
    return false;
  }
  const prefix = 'mpw_' + grant.registrationId + '.';
  return grant.secret.startsWith(prefix) && SECRET.test(grant.secret.slice(prefix.length)) &&
    RustCoreBridge.normalizeServerAddress(grant.base) === grant.base;
}

/** 固定小组件请求结果，不把响应体或凭据作为错误对外传递。 */
interface WidgetNetworkResponse {
  status: number;
  data: Record<string, Object> | null;
}

/** 只访问当前实例的固定端点，禁止跳转和 Cookie，限制表单进程时间与响应大小。 */
async function request(grant: WidgetBackgroundGrant, method: rcp.HttpMethod,
  endpoint: string[]): Promise<WidgetNetworkResponse> {
  const url = RustCoreBridge.buildV3EndpointUrl(grant.base, endpoint);
  if (!RustCoreBridge.serverAddressContains(grant.base, url)) { return { status: 0, data: null }; }
  let received = 0;
  let overflow = false;
  const bytes = new Uint8Array(MAX_RESPONSE_BYTES);
  let status = 0;
  let session: rcp.Session | undefined;
  try {
    session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: false, timeout: { connectMs: 2500, transferMs: 7000, inactivityMs: 3000 } },
        tracing: {
          httpEventsHandler: {
            onDataReceive: (chunk: ArrayBuffer): number => {
              if (received + chunk.byteLength > bytes.length) {
                overflow = true;
                return 0;
              }
              bytes.set(new Uint8Array(chunk), received);
              received += chunk.byteLength;
              return chunk.byteLength;
            }
          }
        }
      }
    });
    const response = await session.fetch(new rcp.Request(url, method, {
      'authorization': 'Bearer ' + grant.secret, 'accept': 'application/json', 'cache-control': 'no-store'
    }));
    status = response.statusCode;
    if (method === 'DELETE' || status !== 200) {
      return { status: status, data: null };
    }
    const type = String(response.headers['content-type'] ?? '').split(';')[0].toLowerCase().trim();
    const effectiveUrl = response.effectiveUrl?.href;
    if (overflow || type !== 'application/json' || (effectiveUrl && effectiveUrl !== url)) {
      return { status: 200, data: null };
    }
    const body = received > 0 ? bytes.subarray(0, received) : new Uint8Array(response.body ?? new ArrayBuffer(0));
    if (body.byteLength === 0 || body.byteLength > MAX_RESPONSE_BYTES) { return { status: 200, data: null }; }
    const decoded = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(body);
    return { status: 200, data: objectValue(JSON.parse(decoded) as Object) };
  } catch {
    return { status: overflow ? 200 : status, data: null };
  } finally {
    try { session?.close(); } catch {}
  }
}

/** 只把匹配当前所有者和真实采样时间的已授权分区交给表单。 */
function validSnapshot(data: Record<string, Object> | null, grant: WidgetBackgroundGrant): boolean {
  if (!data || data['version'] !== 1 || data['owner'] !== grant.owner ||
    typeof data['generatedAt'] !== 'number' || typeof data['expiresAt'] !== 'number' ||
    !Array.isArray(data['sections']) || !Array.isArray(data['availableContents'])) {
    return false;
  }
  const generated = Number(data['generatedAt']);
  const expires = Number(data['expiresAt']);
  const now = Date.now() / 1000;
  return Number.isFinite(generated) && Number.isFinite(expires) && generated > 0 && generated <= now + 300 &&
    expires > now && expires > generated && expires <= generated + WIDGET_MAX_SECONDS &&
    expires <= grant.expiresAt && data['sections'].length <= 6 && data['availableContents'].length <= 6;
}

/** 校验所选分区没有跨出授权列表，缺失权限时不展示之前的业务数据。 */
function snapshotSection(data: Record<string, Object>, content: string): Record<string, Object> | null {
  const available = data['availableContents'] as string[];
  if (!CONTENTS.includes(content) || !available.includes(content)) { return null; }
  const sections = data['sections'] as Object[];
  const section = objectValue(sections.find((item: Object): boolean => objectValue(item)?.['content'] === content));
  if (!section || (section['state'] !== 'ready' && section['state'] !== 'empty' && section['state'] !== 'unavailable') ||
    typeof section['title'] !== 'string' || !Array.isArray(section['metrics']) || section['metrics'].length > 8 ||
    !Array.isArray(section['items']) || section['items'].length > 6) {
    return null;
  }
  return section;
}

/** 负责前台显式启用和撤销，表单侧只获得最小只读凭据与本次快照。 */
export class NativeWidgetBackground {
  private static readonly ACTIVE = 'mp-widget-background-grant';
  private static readonly INSTALLATION = 'mp-widget-background-installation';
  private static readonly CACHE = 'mp-widget-background-snapshot';
  private static readonly REJECTED = 'mp-widget-background-rejected';
  private static change: Promise<void> = Promise.resolve();
  private static requests: Map<string, Promise<WidgetNetworkResponse>> = new Map<string, Promise<WidgetNetworkResponse>>();
  private static generation = 0;

  /** 文档边界仅读加密授权文件，禁止初始化主登录存储。 */
  private static async lease(context: common.Context): Promise<WidgetGrantLease | null> {
    const sealed = readText(context.filesDir + '/' + NativeWidgetBackground.ACTIVE);
    if (!sealed.startsWith('huks1:') || sealed.length > 8192) { return null; }
    const plain = await NativeHuksStore.shared().openWidgetGrant(sealed);
    if (!plain) { return null; }
    const grant = JSON.parse(plain) as WidgetBackgroundGrant;
    const lease: WidgetGrantLease = { grant: grant, sealed: sealed };
    return validGrant(grant) && NativeWidgetBackground.isCurrent(context, lease.sealed) ? lease : null;
  }

  /** 没有开启后台刷新时直接使用既有前台快照。 */
  static hasGrant(context: common.Context): boolean {
    if (!context.filesDir) { return false; }
    try {
      const stored = readText(context.filesDir + '/' + NativeWidgetBackground.ACTIVE);
      return stored.length > 0 && stored !== GRANT_DISABLED;
    } catch { return false; }
  }

  /** 跨进程复核授权，登出、换号、换实例或重新登记后的旧网络结果立即失效。 */
  private static isCurrent(context: common.Context, sealed: string): boolean {
    try {
      return readText(context.filesDir + '/' + NativeWidgetBackground.ACTIVE) === sealed;
    } catch {
      return false;
    }
  }

  /** 写入实际桌面前再查授权，过期的有效数据同样不能被发布。 */
  static mayPublish(context: common.Context, result: WidgetBackgroundResult): boolean {
    return NativeWidgetBackground.isCurrent(context, result.sealed) &&
      (!result.section || (result.expiresAt > Date.now() &&
        !NativeWidgetBackground.wasRejected(context, result.registrationId)));
  }

  /** 首次启用需要有效的主应用账号，状态查询不会触发服务器注册。 */
  static async status(context: common.Context, baseUrl: string, account: string): Promise<WidgetBackgroundStatus> {
    if (!NativeWidgetBackground.hasGrant(context)) { return 'off'; }
    const lease = await NativeWidgetBackground.lease(context);
    if (!lease || lease.grant.account !== account || lease.grant.base !== baseUrl ||
      lease.grant.expiresAt <= Date.now() / 1000 || NativeWidgetBackground.wasRejected(context, lease.grant.registrationId)) {
      return 'expired';
    }
    return 'enabled';
  }

  /** 串行开关变更，含有主凭据的注册只在前台显式操作时调用。 */
  static setEnabled(context: common.Context, enabled: boolean, registration: WidgetBackgroundRegistration): Promise<void> {
    if (!enabled) { return NativeWidgetBackground.disable(context); }
    const generation = NativeWidgetBackground.generation;
    const base = registration.baseUrl();
    const account = registration.accountStorageScope();
    const session = registration.settingsSessionGeneration();
    const current = (): boolean => NativeWidgetBackground.generation === generation &&
      registration.settingsSessionGeneration() === session && registration.accountStorageScope() === account &&
      registration.baseUrl() === base;
    const task = NativeWidgetBackground.change.then(() =>
      NativeWidgetBackground.register(context, registration, base, account, current));
    NativeWidgetBackground.change = task.catch(() => {});
    return task;
  }

  /** 先让本设备失去后台读权限，再异步撤销当前专用凭据。 */
  static async disable(context: common.Context): Promise<void> {
    NativeWidgetBackground.generation++;
    if (!context.filesDir) { throw new Error('小组件安全存储不可用'); }
    const path = context.filesDir + '/' + NativeWidgetBackground.ACTIVE;
    let revoked = '';
    try {
      revoked = readText(path);
      if (revoked && revoked !== GRANT_DISABLED) {
        writeText(context, NativeWidgetBackground.ACTIVE, GRANT_DISABLED);
      }
    } catch (error) {
      removeText(path);
      syncDirectory(context);
      throw error as Error;
    }
    removeText(context.filesDir + '/' + NativeWidgetBackground.CACHE);
    removeText(context.filesDir + '/' + NativeWidgetBackground.REJECTED);
    if (!revoked.startsWith('huks1:')) { return; }
    const plain = await NativeHuksStore.shared().openWidgetGrant(revoked);
    if (!plain) { return; }
    const grant = JSON.parse(plain) as WidgetBackgroundGrant;
    if (validGrant(grant) && grant.expiresAt > Date.now() / 1000) {
      await request(grant, 'DELETE', ['widget', 'registration']);
    }
  }

  /** 使用当前已验证账号查询所有者，再登记本机并原子提交专用授权。 */
  private static async register(context: common.Context, repo: WidgetBackgroundRegistration,
    base: string, account: string, current: () => boolean): Promise<void> {
    if (!context.filesDir || !account || !base || !current()) { throw new Error('请在 App 中重新启用'); }
    const file = context.filesDir + '/' + NativeWidgetBackground.INSTALLATION;
    let installation = readText(file);
    if (!UUID.test(installation)) {
      installation = util.generateRandomUUID();
      writeText(context, NativeWidgetBackground.INSTALLATION, installation);
    }
    const response = await repo.get(['widget', 'context']);
    const identity = NativeWidgetBackground.registrationData(response.status, response.body);
    const owner = identity['owner'];
    if (!current() || typeof owner !== 'string' || !OWNER.test(owner) ||
      !Array.isArray(identity['availableContents']) || !identity['availableContents'].length) {
      throw new Error('请在 App 中重新启用');
    }
    const input: Record<string, string> = { 'installationId': installation };
    const payload = JSON.stringify(input);
    const created = await repo.postJson(['widget', 'registrations'], payload);
    const info = NativeWidgetBackground.registrationData(created.status, created.body);
    const grant: WidgetBackgroundGrant = {
      base: base, account: account, owner: String(info['owner'] ?? ''),
      registrationId: String(info['registrationId'] ?? ''), secret: String(info['secret'] ?? ''),
      expiresAt: typeof info['expiresAt'] === 'number' ? Number(info['expiresAt']) : 0
    };
    if (!validGrant(grant)) { throw new Error('小组件后台刷新暂不可用'); }
    let sealed = '';
    try {
      if (grant.owner !== owner || info['installationId'] !== installation || !Array.isArray(info['availableContents']) ||
        !info['availableContents'].length ||
        grant.expiresAt <= Date.now() / 1000 || !current()) { throw new Error('请在 App 中重新启用'); }
      sealed = await NativeHuksStore.shared().sealWidgetGrant(JSON.stringify(grant));
      if (!current()) { throw new Error('请在 App 中重新启用'); }
      // 启用前验证小组件自己的网络路径能使用专用凭据。
      const snapshot = await request(grant, 'GET', ['widget', 'snapshot']);
      if (!current() || !snapshot.data || !validSnapshot(snapshot.data, grant)) {
        throw new Error('小组件后台刷新暂不可用');
      }
      NativeWidgetBackground.cacheSnapshot(context, grant.registrationId, snapshot.data);
      removeText(context.filesDir + '/' + NativeWidgetBackground.REJECTED);
      writeText(context, NativeWidgetBackground.ACTIVE, sealed);
    } catch (error) {
      if (sealed && NativeWidgetBackground.isCurrent(context, sealed)) {
        removeText(context.filesDir + '/' + NativeWidgetBackground.ACTIVE);
      }
      await request(grant, 'DELETE', ['widget', 'registration']);
      throw error as Error;
    }
  }

  /** 仅接受对应版本的成功信封，不展示网络响应内部文字。 */
  private static registrationData(status: number, body: string): Record<string, Object> {
    if (status >= 200 && status < 300 && body.length <= MAX_RESPONSE_BYTES) {
      const envelope = objectValue(JSON.parse(body) as Object);
      const data = objectValue(envelope?.['data']);
      if (envelope?.['success'] === true && data?.['version'] === 1) { return data; }
    }
    throw new Error('小组件后台刷新暂不可用');
  }

  /** 服务器撤销或拒权后，当前登记不再读或显示私有内容。 */
  private static wasRejected(context: common.Context, registrationId: string): boolean {
    return readText(context.filesDir + '/' + NativeWidgetBackground.REJECTED) === registrationId;
  }

  /** 缓存只由成功的采样更新，登记失效后同一份文件会按注册身份拒绝。 */
  private static cacheSnapshot(context: common.Context, registrationId: string, data: Record<string, Object>): void {
    const record: Record<string, Object> = { 'registration': registrationId, 'snapshot': data };
    writeText(context, NativeWidgetBackground.CACHE, JSON.stringify(record));
  }

  /** 多张主体卡片同时触发时复用同一次只读采样。 */
  private static loadSnapshot(lease: WidgetGrantLease): Promise<WidgetNetworkResponse> {
    const id = lease.grant.registrationId;
    let active = NativeWidgetBackground.requests.get(id);
    if (!active) {
      active = request(lease.grant, 'GET', ['widget', 'snapshot']);
      NativeWidgetBackground.requests.set(id, active);
      active.finally(() => NativeWidgetBackground.requests.delete(id)).catch(() => {});
    }
    return active;
  }

  /** 定时回调全程可在冷表单进程运行，只将本次授权允许的数据返回给调用方。 */
  static async refresh(context: common.Context, content: string): Promise<WidgetBackgroundResult | null> {
    const lease = await NativeWidgetBackground.lease(context);
    if (!lease) { return null; }
    const id = lease.grant.registrationId;
    if (lease.grant.expiresAt <= Date.now() / 1000 || NativeWidgetBackground.wasRejected(context, id)) {
      return NativeWidgetBackground.emptyResult(lease, 'expired');
    }
    const response = await NativeWidgetBackground.loadSnapshot(lease);
    if (!NativeWidgetBackground.isCurrent(context, lease.sealed)) { return null; }
    if (lease.grant.expiresAt <= Date.now() / 1000) { return NativeWidgetBackground.emptyResult(lease, 'expired'); }
    if (response.status === 401 || response.status === 403) {
      writeText(context, NativeWidgetBackground.REJECTED, id);
      removeText(context.filesDir + '/' + NativeWidgetBackground.CACHE);
      return NativeWidgetBackground.emptyResult(lease, 'expired');
    }
    if (response.status === 200) {
      const data = response.data;
      if (data && validSnapshot(data, lease.grant)) {
        NativeWidgetBackground.cacheSnapshot(context, id, data);
        return NativeWidgetBackground.project(lease, content, data, false);
      }
      removeText(context.filesDir + '/' + NativeWidgetBackground.CACHE);
      return NativeWidgetBackground.emptyResult(lease, 'unavailable');
    }
    if (response.status !== 0 && response.status < 500 && response.status !== 429) {
      return NativeWidgetBackground.emptyResult(lease, 'unavailable');
    }
    const raw = readText(context.filesDir + '/' + NativeWidgetBackground.CACHE);
    const cache = objectValue(raw ? JSON.parse(raw) as Object : null);
    const snapshot = objectValue(cache?.['snapshot']);
    if (cache?.['registration'] === id && snapshot && validSnapshot(snapshot, lease.grant)) {
      return NativeWidgetBackground.project(lease, content, snapshot, true);
    }
    return NativeWidgetBackground.emptyResult(lease, 'unavailable');
  }

  /** 无可读分区时只携带授权版本与公开状态。 */
  private static emptyResult(lease: WidgetGrantLease, state: string): WidgetBackgroundResult {
    return { registrationId: lease.grant.registrationId, sealed: lease.sealed, state: state,
      generatedAt: 0, expiresAt: 0, section: null };
  }

  /** 使用分区的实际采样时刻，失败或无权限的分区不显示虚假的更新时间。 */
  private static project(lease: WidgetGrantLease, content: string, data: Record<string, Object>,
    stale: boolean): WidgetBackgroundResult {
    const section = snapshotSection(data, content);
    const updated = section?.['updatedAt'];
    const valid = section && (section['state'] === 'ready' || section['state'] === 'empty') &&
      typeof updated === 'number' && Number.isFinite(updated) && updated > 0 && updated <= Number(data['generatedAt']);
    if (!valid) { return NativeWidgetBackground.emptyResult(lease, 'unavailable'); }
    const expiresAt = Math.min(Number(data['expiresAt']) * 1000,
      Number(updated) * 1000 + NATIVE_WIDGET_SNAPSHOT_TTL_MS);
    if (expiresAt <= Date.now()) { return NativeWidgetBackground.emptyResult(lease, 'stale_expired'); }
    return { registrationId: lease.grant.registrationId, sealed: lease.sealed,
      state: stale ? 'stale' : 'ready', generatedAt: Number(updated) * 1000,
      expiresAt: expiresAt, section: section };
  }
}
