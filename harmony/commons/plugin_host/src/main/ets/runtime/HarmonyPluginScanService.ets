import { abilityAccessCtrl, bundleManager, common, ApplicationStateChangeCallback } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { camera } from '@kit.CameraKit';
import { customScan, scanBarcode, scanCore } from '@kit.ScanKit';
import { HarmonyPluginDeviceUiGate, HarmonyPluginDeviceUiLease } from './HarmonyPluginDeviceUiGate';

/** 三端共同公开的扫码格式，不泄露 ScanKit 数字和平台私有标识。 */
export const HARMONY_PLUGIN_SCAN_FORMATS: string[] = [
  'QR_CODE', 'EAN_8', 'EAN_13', 'CODE_128', 'CODE_39', 'PDF_417', 'AZTEC', 'DATA_MATRIX'
];

/** 固定在一次扫码上的原生 UI 描述，既不包含凭据也不存储扫码内容。 */
export interface HarmonyPluginScanPresentation {
  token: number;
  prompt: string;
  phase: string;
}

/** 设备桥稳定错误，只返回可理解的阶段信息，不打印系统输入和扫码内容。 */
export class HarmonyPluginScanFailure extends Error {
  code: string;
  status: number;

  /** 构造跨系统驱动和设备桥都可识别的错误。 */
  constructor(code: string, status: number, message: string) {
    super(message);
    this.code = code;
    this.status = status;
  }
}

/** 生产 ScanKit 边界；测试替代此接口，生产状态机保持不变。 */
export interface HarmonyPluginScanDriver {
  /** 查询必要 syscap 和硬件，不启动相机。 */
  availability(context: common.UIAbilityContext | null): string;
  /** 返回只读的 granted/denied/undetermined 授权状态。 */
  permission(): string;
  /** 初始化固定八格式的进程级 ScanKit 驱动。 */
  init(): void;
  /** 绑定实际 Surface 并订阅识码完成事件。 */
  start(view: customScan.ViewControl, callback: (error: BusinessError | null, data: scanBarcode.ScanResult[]) => void): void;
  /** 请求停止相机预览并等待系统确认。 */
  stop(): Promise<void>;
  /** 释放进程级扫码资源并等待系统确认。 */
  release(): Promise<void>;
  /** 绑定应用后台中断，返回仅解绑自身的闭包。 */
  observeBackground(context: common.UIAbilityContext, callback: () => void): () => void;
}

/** API12 可用的真实 ScanKit 自定义预览驱动。 */
export class HarmonyPluginScanKitDriver implements HarmonyPluginScanDriver {
  /** 仅在持有界面租约后申请相机，系统调用失败与用户拒绝明确分开。 */
  static async requestPermission(context: common.UIAbilityContext | null): Promise<boolean> {
    if (!context) { throw new HarmonyPluginScanFailure('SCAN_FAILED', 500, '相机授权上下文已失效'); }
    try {
      const manager = abilityAccessCtrl.createAtManager();
      const id = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION).appInfo.accessTokenId;
      if (manager.checkAccessTokenSync(id, 'ohos.permission.CAMERA') === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) { return true; }
      const result = await manager.requestPermissionsFromUser(context, ['ohos.permission.CAMERA']);
      if (result.authResults.length !== 1) { throw new HarmonyPluginScanFailure('SCAN_FAILED', 500, '相机授权没有返回有效状态'); }
      return result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (error) {
      if (error instanceof HarmonyPluginScanFailure) { throw error; }
      if ((error as BusinessError)?.code === 201) { throw new HarmonyPluginScanFailure('PERMISSION_DENIED', 403, '相机权限被系统拒绝'); }
      throw new HarmonyPluginScanFailure('SCAN_FAILED', 500, '调用相机授权服务失败');
    }
  }

  /** 能力查询不申请权限、不创建 CameraInput，也不启动预览。 */
  availability(context: common.UIAbilityContext | null): string {
    if (!canIUse('SystemCapability.Multimedia.Scan.ScanBarcode') ||
      !canIUse('SystemCapability.Multimedia.Scan.Core') || !canIUse('SystemCapability.Multimedia.Camera.Core')) {
      return 'unsupported';
    }
    if (!context) { return 'unavailable'; }
    try {
      return camera.getCameraManager(context).getSupportedCameras().length > 0 ? 'supported' : 'unsupported';
    } catch { return 'unavailable'; }
  }

  /** 单独读取权限，API12 的内部错误只有再次确认为拒绝才归为权限错误。 */
  permission(): string {
    try {
      const id = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION).appInfo.accessTokenId;
      return abilityAccessCtrl.createAtManager().checkAccessTokenSync(id, 'ohos.permission.CAMERA') ===
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED ? 'granted' : 'denied';
    } catch { return 'undetermined'; }
  }

  /** 显式启用冻结八格式；不使用 ALL 扩大公开格式范围。 */
  init(): void {
    try {
      customScan.init({ scanTypes: [scanCore.ScanType.QR_CODE, scanCore.ScanType.EAN8_CODE,
      scanCore.ScanType.EAN13_CODE, scanCore.ScanType.CODE128_CODE, scanCore.ScanType.CODE39_CODE,
      scanCore.ScanType.PDF417_CODE, scanCore.ScanType.AZTEC_CODE, scanCore.ScanType.DATAMATRIX_CODE],
      enableMultiMode: false, enableAlbum: false });
    } catch (error) { throw error as Error; }
  }

  /** 只订阅识码结果；普通无识码帧不产生完成事件，也不采集 YUV 图像。 */
  start(view: customScan.ViewControl, callback: (error: BusinessError | null, data: scanBarcode.ScanResult[]) => void): void {
    customScan.start(view, callback);
  }

  /** 先停止预览流，保持调用顺序与官方 customScan 示例一致。 */
  async stop(): Promise<void> {
    try { await customScan.stop(); } catch (error) { throw error as Error; }
  }

  /** 停止失败也必须由协调器 finally 调用此方法释放相机。 */
  async release(): Promise<void> {
    try { await customScan.release(); } catch (error) { throw error as Error; }
  }

  /** 监听真正的应用后台，精确解绑本监听，不干扰其它模块。 */
  observeBackground(context: common.UIAbilityContext, callback: () => void): () => void {
    const application = context.getApplicationContext();
    const listener: ApplicationStateChangeCallback = {
      onApplicationForeground: (): void => {},
      onApplicationBackground: (): void => { callback(); }
    };
    application.on('applicationStateChange', listener);
    return (): void => { application.off('applicationStateChange', listener); };
  }
}

/** 原桥的不可变响应边界；无 requestId、账号或 token 信息进入 UI。 */
interface PluginScanOwner {
  id: number;
  current: () => boolean;
  respond: (ok: boolean, data: string, failure?: HarmonyPluginScanFailure) => void;
}

/** 唯一扫码会话及其关闭确认，每个回调都必须匹配该对象和预览代次。 */
interface PluginScanPending {
  lease: HarmonyPluginDeviceUiLease;
  owner: PluginScanOwner;
  context: common.UIAbilityContext;
  prompt: string;
  phase: string;
  epoch: number;
  permissionPending: boolean;
  initialized: boolean;
  startAttempted: boolean;
  width: number;
  height: number;
  surface: string;
  uiMounted: boolean;
  uiGone: boolean;
  surfaceGone: boolean;
  resourcesClosed: boolean;
  settled: boolean;
  result: string;
  failure: HarmonyPluginScanFailure | null;
  unobserve: () => void;
  timer: number;
  closeTimer: number;
  ownerTimer: number;
}

/** 自定义扫码的进程级状态机；关闭 ACK 和 UI 消失之前始终保留全局租约。 */
export class HarmonyPluginScanManager {
  private static instance: HarmonyPluginScanManager | null = null;
  private driver: HarmonyPluginScanDriver;
  private gate: HarmonyPluginDeviceUiGate;
  private pending: PluginScanPending | null = null;
  private render: ((state: HarmonyPluginScanPresentation | null) => void) | null = null;
  private operations: Promise<void> = Promise.resolve();

  /** 注入仅在系统边界生效，测试直接运行同一生产协调器。 */
  constructor(driver: HarmonyPluginScanDriver = new HarmonyPluginScanKitDriver(), gate: HarmonyPluginDeviceUiGate = HarmonyPluginDeviceUiGate.shared()) {
    this.driver = driver;
    this.gate = gate;
  }

  /** 所有普通插件、胶囊和宠物桥共享同一相机协调器。 */
  static shared(): HarmonyPluginScanManager {
    if (!HarmonyPluginScanManager.instance) { HarmonyPluginScanManager.instance = new HarmonyPluginScanManager(); }
    return HarmonyPluginScanManager.instance;
  }

  /** Index 独立顶层 host 提供实际 UI 渲染，不能借用可能缩成1×1的插件容器。 */
  attachHost(render: (state: HarmonyPluginScanPresentation | null) => void): void {
    this.render = render;
  }

  /** 根页销毁时立即撤销扫码，不因异步相机关闭重建已经失效的 UI。 */
  detachHost(): void {
    this.interrupt('扫码界面已离开');
    this.render = null;
    const pending = this.pending;
    if (pending) {
      pending.uiGone = true;
      this.finish(pending);
    }
  }

  /** 独立报告硬件、驱动、权限与逐格式状态，不在查询时启动扫描。 */
  feature(context: common.UIAbilityContext | null): Record<string, Object> {
    const availability = this.driver.availability(context);
    const permission = this.driver.permission();
    const ready = availability === 'supported' && this.render !== null && !this.gate.isUnavailable();
    const formats: Record<string, string> = {};
    for (const format of HARMONY_PLUGIN_SCAN_FORMATS) {
      formats[format] = availability === 'unsupported' ? 'unsupported' : ready ? 'conditional' : 'unavailable';
    }
    const parameters: Record<string, string> = { 'prompt': 'supported' };
    const feature: Record<string, Object> = {
      'support': availability === 'unsupported' ? 'unsupported' : ready ? 'partial' : 'unavailable',
      'parameters': parameters, 'formats': formats, 'permission': permission, 'resultObservation': 'direct',
      'limitations': ['SINGLE_CODE', 'CAMERA_ONLY', 'FORMAT_SUPPORT_REQUIRES_DEVICE_SCAN']
    };
    return feature;
  }

  /** 旧能力数组只报告接线存在和确认的设备能力，授权状态单独报告。 */
  available(context: common.UIAbilityContext | null): boolean {
    return this.render !== null && this.driver.availability(context) === 'supported' && !this.gate.isUnavailable();
  }

  /** 在任何权限 await 前同步预留跨 SDK/HTML 的租约并捕获当前宿主。 */
  async begin(owner: PluginScanOwner, context: common.UIAbilityContext | null, prompt: string,
    permission: () => Promise<boolean>): Promise<void> {
    if (!owner.current()) { owner.respond(false, '{}', new HarmonyPluginScanFailure('HOST_DISPOSED', 410, '扫码所属插件已关闭')); return; }
    const lease = this.gate.acquire(owner.id, 'scan');
    if (!lease) {
      owner.respond(false, '{}', new HarmonyPluginScanFailure(this.gate.isUnavailable() ? 'SCAN_FAILED' : 'SCAN_BUSY',
        this.gate.isUnavailable() ? 500 : 409, '设备界面正在使用或相机尚未确认释放')); return;
    }
    const availability = this.driver.availability(context);
    if (!context || !this.render || availability !== 'supported') {
      this.gate.release(lease);
      owner.respond(false, '{}', new HarmonyPluginScanFailure(availability === 'unsupported' ? 'UNSUPPORTED' : 'SCAN_FAILED',
        availability === 'unsupported' ? 501 : 500, '当前设备无法提供扫码预览')); return;
    }
    const pending: PluginScanPending = { lease, owner, context, prompt, phase: 'permission', epoch: 0,
      permissionPending: true, initialized: false, startAttempted: false, width: 0, height: 0, surface: '',
      uiMounted: false, uiGone: true, surfaceGone: true, resourcesClosed: false, settled: false,
      result: '', failure: null, unobserve: (): void => {}, timer: -1, closeTimer: -1, ownerTimer: -1 };
    this.pending = pending;
    try {
      pending.unobserve = this.driver.observeBackground(context, (): void => { this.interrupt('应用已进入后台'); });
      pending.ownerTimer = setInterval((): void => {
        if (this.pending === pending && !this.current(pending)) { this.disposeOwner(pending.owner.id, false); }
      }, 250);
      pending.timer = setTimeout((): void => {
        this.close(pending, '', new HarmonyPluginScanFailure('SCAN_INTERRUPTED', 409, '扫码等待已结束'));
      }, 295000);
      const granted = await permission();
      if (!this.current(pending)) {
        this.close(pending, '', new HarmonyPluginScanFailure('HOST_DISPOSED', 410, '扫码所属插件已关闭'));
      } else if (pending.phase !== 'closing') {
        if (!granted || this.driver.permission() !== 'granted') {
          this.close(pending, '', new HarmonyPluginScanFailure('PERMISSION_DENIED', 403, '未获得相机权限'));
        } else {
          pending.phase = 'surface';
          this.publish(pending);
        }
      }
    } catch (error) {
      this.close(pending, '', this.failure(error));
    } finally {
      pending.permissionPending = false;
      this.finish(pending);
    }
  }

  /** 真实内容出现后等待其消失 ACK，不能以设置布尔值代替物理 UI 生命周期。 */
  mounted(token: number): void {
    const pending = this.forToken(token);
    if (!pending) { return; }
    pending.uiMounted = true;
    pending.uiGone = false;
    if (pending.phase === 'closing' && pending.resourcesClosed) { this.render?.(null); }
  }

  /** Surface 与实际 vp 尺寸均就绪时启动，尺寸变化在同一租约下串行重建预览。 */
  surfaceReady(token: number, surface: string, width: number, height: number): void {
    const pending = this.forToken(token);
    if (!pending) { return; }
    if (pending.phase === 'closing') {
      if (surface && !pending.surface) { pending.surface = surface; pending.surfaceGone = false; }
      return;
    }
    if (!this.current(pending) || !surface || width <= 0 || height <= 0) { return; }
    if (pending.surface === surface && pending.width === width && pending.height === height) { return; }
    pending.surface = surface;
    pending.surfaceGone = false;
    pending.width = width;
    pending.height = height;
    const epoch = ++pending.epoch;
    this.enqueue(async (): Promise<void> => {
      if (this.pending !== pending || pending.phase === 'closing' || epoch !== pending.epoch) { return; }
      try {
        await this.releaseDriver(pending);
        if (!this.current(pending) || pending.phase === 'closing' || epoch !== pending.epoch) { return; }
        pending.resourcesClosed = false;
        pending.initialized = true;
        this.driver.init();
        pending.startAttempted = true;
        pending.phase = 'scanning';
        this.driver.start({ surfaceId: surface, width, height }, (error: BusinessError | null, data: scanBarcode.ScanResult[]): void => {
          if (this.pending !== pending || epoch !== pending.epoch || pending.phase === 'closing') { return; }
          if (!this.current(pending)) { this.disposeOwner(pending.owner.id, false); return; }
          if (error && error.code) { this.close(pending, '', this.failure(error)); return; }
          if (!Array.isArray(data) || data.length < 1) {
            this.close(pending, '', new HarmonyPluginScanFailure('SCAN_FAILED', 500, '扫码未返回有效结果')); return;
          }
          const result = data[0];
          if (!result || typeof result !== 'object') {
            this.close(pending, '', new HarmonyPluginScanFailure('SCAN_FAILED', 500, '扫码结果不完整')); return;
          }
          const format = HarmonyPluginScanManager.format(result.scanType);
          if (typeof result.originalValue !== 'string' || result.originalValue.length === 0 || !format) {
            this.close(pending, '', new HarmonyPluginScanFailure('SCAN_FAILED', 500, '扫码内容或格式无效')); return;
          }
          this.close(pending, JSON.stringify({ cancelled: false, value: result.originalValue, format }), null);
        });
        this.publish(pending);
      } catch (error) { this.close(pending, '', this.failure(error)); }
    });
  }

  /** Surface 真正销毁后才允许关闭流程归还租约，旧 surface 不影响新绑定。 */
  surfaceDestroyed(token: number, surface: string): void {
    const pending = this.forToken(token);
    if (!pending || pending.surface !== surface) { return; }
    pending.surfaceGone = true;
    pending.surface = '';
    if (pending.phase !== 'closing') { this.close(pending, '', new HarmonyPluginScanFailure('SCAN_INTERRUPTED', 409, '扫码预览已中断')); }
    this.finish(pending);
  }

  /** 独立原生内容退出后确认 UI 已移除；不由调用方猜测 dismiss 时长。 */
  didDismiss(token: number): void {
    const pending = this.forToken(token);
    if (!pending) { return; }
    pending.uiGone = true;
    if (pending.phase !== 'closing') { this.close(pending, '', new HarmonyPluginScanFailure('SCAN_INTERRUPTED', 409, '扫码界面已中断')); }
    this.finish(pending);
  }

  /** 只有自有关闭按钮或系统返回可以产生 cancelled:true。 */
  cancelByUser(token: number): boolean {
    const pending = this.forToken(token);
    if (!pending) { return false; }
    this.close(pending, '{"cancelled":true}', null);
    return true;
  }

  /** 关闭期间仍消费返回，避免系统返回继续关闭原插件或业务页。 */
  consumeBack(): boolean {
    return this.pending ? this.cancelByUser(this.pending.lease.token) : false;
  }

  /** 后台、路由或实例切换有明确中断错误，不冒充用户取消。 */
  interrupt(message: string = '扫码操作已中断'): void {
    if (this.pending) { this.close(this.pending, '', new HarmonyPluginScanFailure('SCAN_INTERRUPTED', 409, message)); }
  }

  /** 宿主释放先结算并撤销响应资格，之后权限或识码迟到仅排空原请求。 */
  disposeOwner(owner: number, mayRespond: boolean): void {
    const pending = this.pending;
    if (!pending || pending.owner.id !== owner) { return; }
    if (!pending.settled) {
      pending.settled = true;
      if (mayRespond) { pending.owner.respond(false, '{}', new HarmonyPluginScanFailure('HOST_DISPOSED', 410, '扫码所属插件已关闭')); }
    }
    this.close(pending, '', new HarmonyPluginScanFailure('HOST_DISPOSED', 410, '扫码所属插件已关闭'));
  }

  /** 仅映射冻结八格式，未知值或格式集合不会默认为二维码。 */
  static format(type: scanCore.ScanType): string {
    switch (type) {
      case scanCore.ScanType.QR_CODE: return 'QR_CODE';
      case scanCore.ScanType.EAN8_CODE: return 'EAN_8';
      case scanCore.ScanType.EAN13_CODE: return 'EAN_13';
      case scanCore.ScanType.CODE128_CODE: return 'CODE_128';
      case scanCore.ScanType.CODE39_CODE: return 'CODE_39';
      case scanCore.ScanType.PDF417_CODE: return 'PDF_417';
      case scanCore.ScanType.AZTEC_CODE: return 'AZTEC';
      case scanCore.ScanType.DATAMATRIX_CODE: return 'DATA_MATRIX';
      default: return '';
    }
  }

  /** 只接受自己仍持有租约的会话，避免旧回调操作后来新相机。 */
  private current(pending: PluginScanPending): boolean {
    return this.pending === pending && this.gate.owns(pending.lease) && pending.owner.current();
  }

  /** 按完整 token 查找，requestId 和插件名称都不是全局资源身份。 */
  private forToken(token: number): PluginScanPending | null {
    return this.pending?.lease.token === token ? this.pending : null;
  }

  /** 每个副作用都在单一生命周期队列执行，异步 release 不会与下一次 init 交错。 */
  private enqueue(action: () => Promise<void>): void {
    this.operations = this.operations.then(action).catch((): void => {
      if (this.pending) { this.gate.markUnavailable(this.pending.lease); }
    });
  }

  /** 正常 stop→release，stop 错误仍执行 release，关闭失败不假装已释放。 */
  private async releaseDriver(pending: PluginScanPending): Promise<void> {
    if (!pending.initialized) { return; }
    let stopFailure: HarmonyPluginScanFailure | null = null;
    try {
      if (pending.startAttempted) { await this.driver.stop(); }
    } catch (error) { stopFailure = this.failure(error); }
    finally { await this.driver.release(); }
    pending.initialized = false;
    pending.startAttempted = false;
    if (stopFailure) { throw stopFailure; }
  }

  /** 第一次终态胜出；等待原权限 drain、物理资源与 UI 关闭 ACK 后才解锁。 */
  private close(pending: PluginScanPending, result: string, failure: HarmonyPluginScanFailure | null): void {
    if (this.pending !== pending || pending.phase === 'closing') { return; }
    pending.phase = 'closing';
    ++pending.epoch;
    pending.result = result;
    pending.failure = failure;
    if (pending.timer >= 0) { clearTimeout(pending.timer); pending.timer = -1; }
    if (pending.ownerTimer >= 0) { clearInterval(pending.ownerTimer); pending.ownerTimer = -1; }
    this.publish(pending);
    pending.closeTimer = setTimeout((): void => {
      if (this.pending !== pending) { return; }
      this.gate.markUnavailable(pending.lease);
      this.reply(pending, new HarmonyPluginScanFailure('SCAN_FAILED', 500, '相机或扫码界面尚未确认关闭'));
    }, 10000);
    this.enqueue(async (): Promise<void> => {
      try {
        await this.releaseDriver(pending);
        pending.resourcesClosed = true;
      } catch (error) {
        pending.failure = this.failure(error);
        if (!pending.initialized) { pending.resourcesClosed = true; }
        else { this.gate.markUnavailable(pending.lease); this.reply(pending, pending.failure); }
      }
      if (pending.resourcesClosed) {
        if (pending.uiMounted) { this.render?.(null); }
        else { this.render?.(null); }
      }
      this.finish(pending);
    });
  }

  /** UI 与相机都确认关闭后结算；失败或权限未排空时不会提前开放新界面。 */
  private finish(pending: PluginScanPending): void {
    if (this.pending !== pending || pending.phase !== 'closing' || pending.permissionPending ||
      !pending.resourcesClosed || !pending.uiGone || !pending.surfaceGone) { return; }
    if (pending.closeTimer >= 0) { clearTimeout(pending.closeTimer); }
    try { pending.unobserve(); } catch { /* 只解绑自己的监听，系统销毁可能已移除。 */ }
    this.reply(pending, pending.failure);
    this.pending = null;
    this.gate.release(pending.lease);
  }

  /** 每个请求最多一次响应，归属失效的成功结果绝不能进入新账号。 */
  private reply(pending: PluginScanPending, failure: HarmonyPluginScanFailure | null): void {
    if (pending.settled) { return; }
    pending.settled = true;
    if (pending.owner.current()) { pending.owner.respond(failure === null, failure ? '{}' : pending.result, failure ?? undefined); }
  }

  /** 仅当前会话可更新原生 UI，后台关闭不重新挂载已销毁的 host。 */
  private publish(pending: PluginScanPending): void {
    if (this.pending === pending && this.render && (pending.phase !== 'closing' || pending.uiMounted)) {
      pending.uiGone = false;
      this.render({ token: pending.lease.token, prompt: pending.prompt, phase: pending.phase });
    }
  }

  /** API12 内部错误先重查授权；默认 UI 的取消码不属于自定义扫码取消。 */
  private failure(error: Object): HarmonyPluginScanFailure {
    if (error instanceof HarmonyPluginScanFailure) { return error; }
    const code = (error as BusinessError)?.code;
    if (code === 201 || (code === 1000500001 && this.driver.permission() === 'denied')) {
      return new HarmonyPluginScanFailure('PERMISSION_DENIED', 403, '相机授权已失效');
    }
    return new HarmonyPluginScanFailure('SCAN_FAILED', 500, '扫码相机或识码服务失败');
  }
}

/** 每个原生桥持有的扫码入口，负责严格输入、账号归属和释放撤销。 */
export class HarmonyPluginScanService {
  private owner: number = HarmonyPluginDeviceUiGate.ownerIdentity();
  private closed: boolean = false;
  private getContext: () => common.UIAbilityContext | null;
  private isOwnerCurrent: () => boolean;
  private permission: () => Promise<boolean>;
  private respond: (id: string, ok: boolean, data: string, code?: string, status?: number, message?: string) => void;
  private manager: HarmonyPluginScanManager;

  /** 仅注入宿主和系统权限边界，生产 handler 本身参与回归测试。 */
  constructor(getContext: () => common.UIAbilityContext | null, isOwnerCurrent: () => boolean,
    permission: () => Promise<boolean>,
    respond: (id: string, ok: boolean, data: string, code?: string, status?: number, message?: string) => void,
    manager: HarmonyPluginScanManager = HarmonyPluginScanManager.shared()) {
    this.getContext = getContext;
    this.isOwnerCurrent = isOwnerCurrent;
    this.permission = permission;
    this.respond = respond;
    this.manager = manager;
  }

  /** 所有参数先严格验证，通过后才申请全局界面与权限。 */
  async handle(requestId: string, payload: Record<string, Object>): Promise<void> {
    try {
      const prompt = this.parse(requestId, payload);
      const context = this.getContext();
      await this.manager.begin({ id: this.owner, current: (): boolean => !this.closed && this.isOwnerCurrent() && this.getContext() === context,
        respond: (ok: boolean, data: string, failure?: HarmonyPluginScanFailure): void => {
          this.respond(requestId, ok, data, failure?.code, failure?.status, failure?.message);
        } }, context, prompt, this.permission);
    } catch (error) {
      const failure = error as HarmonyPluginScanFailure;
      if (!this.closed && this.isOwnerCurrent()) { this.respond(requestId, false, '{}', failure.code, failure.status, failure.message); }
    }
  }

  /** cleanup 首先撤销可交付状态，只为仍属于原账号的请求发送一次 HOST_DISPOSED。 */
  cleanup(): void {
    if (this.closed) { return; }
    const mayRespond = this.isOwnerCurrent();
    this.closed = true;
    this.manager.disposeOwner(this.owner, mayRespond);
  }

  /** 计算 Unicode codepoints 并按冻结 White_Space 检查，不改变显示原文。 */
  private parse(requestId: string, payload: Record<string, Object>): string {
    if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
      throw new HarmonyPluginScanFailure('INVALID_REQUEST', 400, '扫码参数必须为对象');
    }
    if (typeof requestId !== 'string' || requestId.length < 1 || requestId.length > 128 || /[^!-~]/.test(requestId)) {
      throw new HarmonyPluginScanFailure('INVALID_REQUEST', 400, '扫码请求标识无效');
    }
    for (const key of Object.keys(payload)) {
      if (key !== 'prompt' && key !== 'requestId') { throw new HarmonyPluginScanFailure('INVALID_REQUEST', 400, '包含未知扫码参数'); }
    }
    if (payload['requestId'] !== undefined && payload['requestId'] !== requestId) {
      throw new HarmonyPluginScanFailure('INVALID_REQUEST', 400, '扫码请求标识不匹配');
    }
    if (payload['prompt'] === undefined) { return '将二维码或条形码放入取景框'; }
    if (typeof payload['prompt'] !== 'string') { throw new HarmonyPluginScanFailure('INVALID_REQUEST', 400, '扫码提示必须为字符串'); }
    const prompt = payload['prompt'] as string;
    let count = 0;
    for (let i = 0; i < prompt.length; i++) {
      const value = prompt.charCodeAt(i);
      if (value >= 0xD800 && value <= 0xDBFF && i + 1 < prompt.length &&
        prompt.charCodeAt(i + 1) >= 0xDC00 && prompt.charCodeAt(i + 1) <= 0xDFFF) { i++; }
      count++;
    }
    if (count < 1 || count > 200 || /^[\u0009-\u000D\u0020\u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]*$/.test(prompt)) {
      throw new HarmonyPluginScanFailure('INVALID_REQUEST', 400, '扫码提示须为1至200个字符且不能全为空白');
    }
    return prompt;
  }
}
