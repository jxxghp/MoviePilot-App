import { common, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { notificationManager } from '@kit.NotificationKit';
import { pushCommon, pushService } from '@kit.PushKit';
import { RustCoreBridge } from '../bridge/RustCoreBridge';
import { MoviePilotRepository } from './MoviePilotRepository';

/** 唯一的本机 Push Kit 账号绑定，撤销事务可在下一次启动时继续。 */
interface BusinessPushBinding {
  scope: string;
  installation: string;
  retired: boolean;
}

/** 只在同一认证代次内复用会话授权。 */
interface BusinessPushSession {
  scope: string;
  generation: number;
  origin: string;
}

/** 设置页查询本机推送开关、连接状态及系统权限。 */
export interface HarmonyBusinessNotificationStatus {
  available: boolean;
  authorized: boolean;
  enabled: boolean;
  registered: boolean;
}

/** 系统通知点击携带当前安装 ID；路由在完成认证后才交给主页面。 */
export interface HarmonyBusinessNotificationIntent {
  id: string;
  profile: string;
  route: string;
  receivedAt: number;
}

/** 鸿蒙设备管理动作，只将证实的当前会话提交给后端。 */
type BusinessPushAction = 'register' | 'unregister' | 'test';

/** 后端 AppPush 结果信封。 */
interface BusinessPushResponse {
  success?: boolean;
  message?: string;
  data?: Record<string, Object>;
}

const SETTINGS = 'mp_business_push_v1';
const BINDING = 'active';
const MESSAGE_CENTER = '/?shotcut=message';
const CLICK_TTL_MS = 5 * 60 * 1000;

/** 鸿蒙主 App 通过 AppPush 和系统账号绑定接收前后台业务通知。 */
export class HarmonyBusinessNotifications {
  static readonly PENDING_INTENT = 'mp_pending_business_notification';
  private static instance: HarmonyBusinessNotifications | null = null;
  private sessionGeneration: number = -1;
  private registeredProfile: string = '';
  private registeredToken: string = '';
  private queue: Promise<void> = Promise.resolve();
  private handled: string[] = [];
  private retiringProfile: string = '';
  private readonly repository: MoviePilotRepository;

  /** 生产环境使用原生仓库，测试可注入会话和响应。 */
  constructor(repository: MoviePilotRepository) {
    this.repository = repository;
  }

  /** 主 Ability、根页及设置共用一份注册状态。 */
  static shared(): HarmonyBusinessNotifications {
    if (HarmonyBusinessNotifications.instance === null) {
      HarmonyBusinessNotifications.instance = new HarmonyBusinessNotifications(MoviePilotRepository.shared());
    }
    return HarmonyBusinessNotifications.instance;
  }

  /** 恢复登录或主动登录完成后才能同步设备归属。 */
  sessionDidChange(context: common.UIAbilityContext): void {
    this.sessionGeneration = this.repository.settingsSessionGeneration();
    this.registeredProfile = '';
    this.registeredToken = '';
    this.resume(context);
  }

  /** 回前台时核验授权，令牌刷新通知触发同一互斥更新入口。 */
  resume(context: common.UIAbilityContext, refreshedToken: string = ''): void {
    if (!HarmonyBusinessNotifications.isAvailable()) { return; }
    this.enqueue(async () => {
      const binding = HarmonyBusinessNotifications.read(context);
      if (!binding) { return; }
      const session = this.currentSession();
      if (binding.retired || !session || session.scope !== binding.scope) {
        if (this.sessionGeneration >= 0) {
          await this.revokeLocal(context, binding);
        }
        return;
      }
      if (!await HarmonyBusinessNotifications.isAuthorized()) {
        if (this.isCurrent(session)) { await this.unregister(context, session, binding); }
        return;
      }
      await this.register(context, session, binding, refreshedToken);
    }).catch(() => {});
  }

  /** 在清除主会话前立即撤销本机点击权限，并以原会话尽力解除中转绑定。 */
  sessionWillEnd(context: common.UIAbilityContext): void {
    const session = this.currentSession();
    this.sessionGeneration = -1;
    this.registeredProfile = '';
    this.registeredToken = '';
    try {
      const binding = HarmonyBusinessNotifications.read(context);
      if (!binding) { return; }
      this.retiringProfile = binding.installation;
      binding.retired = true;
      try { HarmonyBusinessNotifications.save(context, binding); } catch {}
      if (session?.scope === binding.scope) {
        this.request(session, binding, 'unregister').catch(() => {});
      }
      this.enqueue(() => this.revokeLocal(context, binding)).catch(() => {});
    } catch {
      // 保留注册文件的恢复入口。下一次激活不同账号时会再次撤销。
    }
  }

  /** 查询当前登录和系统授权，旧会话的异步返回不会更新设置页状态。 */
  async status(context: common.UIAbilityContext): Promise<HarmonyBusinessNotificationStatus> {
    const session = this.currentSession();
    const authorized = await HarmonyBusinessNotifications.isAuthorized();
    const binding = HarmonyBusinessNotifications.read(context);
    const enabled = Boolean(session && this.isCurrent(session) && binding && !binding.retired && binding.scope === session.scope);
    return {
      available: Boolean(session && this.isCurrent(session) && HarmonyBusinessNotifications.isAvailable()),
      authorized,
      enabled,
      registered: authorized && enabled && binding?.installation === this.registeredProfile
    };
  }

  /** 只在用户主动开启时申请通知权限，并确认中转已接受当前绑定。 */
  setEnabled(context: common.UIAbilityContext, enabled: boolean): Promise<boolean> {
    const session = this.currentSession();
    return this.enqueue(async () => {
      if (!session || !this.isCurrent(session) || !HarmonyBusinessNotifications.isAvailable()) { return false; }
      let binding = HarmonyBusinessNotifications.read(context);
      if (!enabled) {
        if (binding?.scope === session.scope) {
          // 系统本地撤销优先执行，中转失败时也停止旧绑定的显示和点击。
          await this.unregister(context, session, binding);
        }
        return true;
      }
      if (!await HarmonyBusinessNotifications.requestAuthorization(context) || !this.isCurrent(session)) { return false; }
      if (binding && (binding.retired || binding.scope !== session.scope)) {
        await this.revokeLocal(context, binding);
        binding = null;
      }
      if (!this.isCurrent(session)) { return false; }
      if (!binding) {
        const bytes = cryptoFramework.createRandom().generateRandomSync(16).data;
        const installation = HarmonyBusinessNotifications.hex(bytes);
        binding = { installation, scope: session.scope, retired: false };
        HarmonyBusinessNotifications.save(context, binding);
      }
      // 连接失败时保留当前账号配置，由回前台或重连继续注册。
      this.registeredProfile = '';
      return this.register(context, session, binding);
    });
  }

  /** 系统授权只能由明确的设置操作触发。 */
  static async requestAuthorization(context: common.UIAbilityContext): Promise<boolean> {
    if (!HarmonyBusinessNotifications.isAvailable()) { return false; }
    if (await HarmonyBusinessNotifications.isAuthorized()) { return true; }
    try { await notificationManager.requestEnableNotification(context); } catch {}
    return HarmonyBusinessNotifications.isAuthorized();
  }

  /** 试发经后端和 Push Kit 发到当前安装，收到云端受理后才向设置页返回成功。 */
  sendTest(context: common.UIAbilityContext): Promise<boolean> {
    const session = this.currentSession();
    return this.enqueue(async () => {
      const binding = HarmonyBusinessNotifications.read(context);
      if (!session || !binding || !await HarmonyBusinessNotifications.isAuthorized() ||
        !this.canBind(context, session, binding) || this.registeredProfile !== binding.installation) { return false; }
      const result = await this.request(session, binding, 'test').catch((error: Error): never => {
        this.registeredProfile = '';
        throw error;
      });
      return result['accepted'] === 1 && this.canBind(context, session, binding);
    });
  }

  /** 冷启动与已运行窗口均只接收完整的 Push Kit 点击数据。 */
  static intentFromWant(want: Want): HarmonyBusinessNotificationIntent | null {
    const id = want.parameters?.['mpNoticeId'];
    const profile = want.parameters?.['mpNoticeProfile'];
    const route = want.parameters?.['mpNoticeRoute'];
    if (typeof id !== 'string' || !/^[a-f0-9]{32}$/.test(id) ||
      typeof profile !== 'string' || !/^[a-f0-9]{32}$/.test(profile)) { return null; }
    return { id, profile, route: typeof route === 'string' ? route : '', receivedAt: Date.now() };
  }

  /** 点击只接受当前实例账号的本机绑定，过滤外部地址、过期点击和重复系统回调。 */
  routeForCurrentAccount(context: common.UIAbilityContext, intent: HarmonyBusinessNotificationIntent): string {
    const session = this.currentSession();
    const binding = HarmonyBusinessNotifications.read(context);
    const age = Date.now() - intent.receivedAt;
    if (!session || !binding || !this.canBind(context, session, binding) ||
      binding.installation !== intent.profile || !Number.isFinite(age) || age < 0 || age >= CLICK_TTL_MS ||
      this.handled.includes(intent.id)) { return ''; }
    this.handled = [...this.handled.slice(-63), intent.id];
    const route = intent.route;
    if (route !== MESSAGE_CENTER && route.length <= 2048 && route.startsWith('/') &&
      !route.startsWith('//') && !route.includes('\\')) {
      const target = RustCoreBridge.parseDeepLinkJson(route);
      if (target && target !== '{"kind":"discover"}') { return target; }
    }
    return '{"kind":"messages"}';
  }

  /** 推送令牌归属包含后端完整实例入口和不可变账号 ID，持久化仅保存摘要。 */
  private currentSession(): BusinessPushSession | null {
    const generation = this.repository.settingsSessionGeneration();
    if (generation !== this.sessionGeneration || !this.repository.token) { return null; }
    const account = this.repository.accountStorageScope();
    if (!account) { return null; }
    const digest = cryptoFramework.createMd('SHA256');
    digest.updateSync({ data: new util.TextEncoder().encodeInto(account) });
    return { scope: HarmonyBusinessNotifications.hex(digest.digestSync().data), generation,
      origin: this.repository.baseUrl };
  }

  /** 异步按钮、令牌和点击回调均复核身份和认证代次。 */
  private isCurrent(session: BusinessPushSession): boolean {
    const current = this.currentSession();
    return current?.scope === session.scope && current?.generation === session.generation;
  }

  /** 限定系统调用必须对应当前持久化的绑定版本。 */
  private canBind(context: common.UIAbilityContext, session: BusinessPushSession, binding: BusinessPushBinding): boolean {
    const current = HarmonyBusinessNotifications.read(context);
    return current !== null && this.isCurrent(session) && session.scope === binding.scope &&
      current.installation === binding.installation && !current.retired && current.installation !== this.retiringProfile;
  }

  /** 平台缺少能力时，侧载和模拟器设置不会调用不存在的 Push Kit 接口。 */
  private static isAvailable(): boolean {
    return canIUse('SystemCapability.Push.PushService');
  }

  /** 以系统通知服务返回的实际开关为准。 */
  private static async isAuthorized(): Promise<boolean> {
    try { return await notificationManager.isNotificationEnabled(); } catch { return false; }
  }

  /** 编码随机安装 ID 和账号摘要，复用后端允许的小写十六进制形状。 */
  private static hex(bytes: Uint8Array): string {
    return Array.from(bytes).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
  }

  /** 注册事务只保存账号摘要和随机安装 ID，系统令牌留在 Push Kit 与提交内存。 */
  private static read(context: common.UIAbilityContext): BusinessPushBinding | null {
    const pref = preferences.getPreferencesSync(context, { name: SETTINGS });
    const raw = String(pref.getSync(BINDING, ''));
    if (!raw) { return null; }
    const binding = JSON.parse(raw) as BusinessPushBinding;
    if (!binding || !/^[a-f0-9]{64}$/.test(binding.scope) || !/^[a-f0-9]{32}$/.test(binding.installation) ||
      typeof binding.retired !== 'boolean') {
      throw new Error('鸿蒙通知绑定记录损坏');
    }
    return binding;
  }

  /** 落盘绑定或撤销标记，存储失败时保持原记录以便重试。 */
  private static save(context: common.UIAbilityContext, binding: BusinessPushBinding | null): void {
    const pref = preferences.getPreferencesSync(context, { name: SETTINGS });
    const previous = pref.getSync(BINDING, '');
    pref.putSync(BINDING, binding ? JSON.stringify(binding) : '');
    try { pref.flushSync(); } catch (error) {
      pref.putSync(BINDING, previous);
      throw error as Error;
    }
  }

  /** 串行化系统绑定、撤销和试发。一个失败不会阻断后续用户操作。 */
  private enqueue<T>(operation: () => Promise<T>): Promise<T> {
    const work = this.queue.then(operation);
    this.queue = work.then((): void => {}, (): void => {});
    return work;
  }

  /** 立即使本机绑定失效。系统卸载失败时保留撤销标记供下次重试。 */
  private async revokeLocal(context: common.UIAbilityContext, binding: BusinessPushBinding): Promise<void> {
    const current = HarmonyBusinessNotifications.read(context);
    if (!current || current.installation !== binding.installation) { return; }
    this.retiringProfile = current.installation;
    current.retired = true;
    // 存储故障仍尝试系统撤销。内存中已撤销的安装不会继续处理点击。
    try { HarmonyBusinessNotifications.save(context, current); } catch {}
    this.registeredProfile = '';
    this.registeredToken = '';
    try {
      await pushService.unbindAppProfileId(binding.installation);
    } catch {
      // 删除全安装令牌同样撤销该安装的旧账号关系。
      await pushService.deleteToken();
    }
    HarmonyBusinessNotifications.save(context, null);
  }

  /** 关闭时在仍有效的认证内撤销中转绑定。系统失败也不会跳过服务端撤销。 */
  private async unregister(context: common.UIAbilityContext, session: BusinessPushSession,
    binding: BusinessPushBinding): Promise<void> {
    try {
      await this.revokeLocal(context, binding);
    } finally {
      if (this.isCurrent(session)) { await this.request(session, binding, 'unregister'); }
    }
  }

  /** 先绑定系统账号，再使用同一账号的后端会话登记；系统令牌变化时更新同一安装。 */
  private async register(context: common.UIAbilityContext, session: BusinessPushSession, binding: BusinessPushBinding,
    refreshedToken: string = ''): Promise<boolean> {
    if (!this.canBind(context, session, binding)) { return false; }
    const token = refreshedToken || await pushService.getToken();
    if (!token || !this.canBind(context, session, binding)) { return false; }
    if (token === this.registeredToken && binding.installation === this.registeredProfile) { return true; }
    await pushService.bindAppProfileId(pushCommon.AppProfileType.PROFILE_TYPE_APPLICATION_ACCOUNT, binding.installation);
    if (!this.canBind(context, session, binding)) { return false; }
    const data = await this.request(session, binding, 'register', token, context.abilityInfo.bundleName);
    if (!this.canBind(context, session, binding)) { return false; }
    if (data['transport'] !== 'harmony') { throw new Error('鸿蒙通知服务暂不可用'); }
    this.registeredProfile = binding.installation;
    this.registeredToken = token;
    return true;
  }

  /** 通过原生仓库向同源后端发送绑定动作，通知身份由服务端注入。 */
  private async request(session: BusinessPushSession, binding: BusinessPushBinding, action: BusinessPushAction,
    token: string = '', topic: string = ''): Promise<Record<string, Object>> {
    const fields: Record<string, string> = {};
    fields['action'] = action;
    fields['installation'] = binding.installation;
    fields['origin'] = session.origin;
    if (action === 'register') { fields['token'] = token; fields['topic'] = topic; }
    const result = await this.repository.postJson(['notification', 'app', 'harmony'], JSON.stringify(fields));
    if (result.status !== 200) { throw new Error('请更新 MoviePilot 服务并启用 AppPush 渠道'); }
    const body = JSON.parse(result.body) as BusinessPushResponse;
    if (body.success !== true || !body.data) { throw new Error(body.message || '鸿蒙通知服务暂不可用'); }
    return body.data;
  }
}
