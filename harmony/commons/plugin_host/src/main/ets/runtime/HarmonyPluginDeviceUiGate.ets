/** 系统设备界面一次独占租约；旧请求不能释放后来请求的资源。 */
export interface HarmonyPluginDeviceUiLease {
  token: number;
  owner: number;
  kind: string;
}

/** 跨插件、宠物、SDK 和 HTML 选择器的进程级设备界面仲裁器。 */
export class HarmonyPluginDeviceUiGate {
  private static instance: HarmonyPluginDeviceUiGate | null = null;
  private static identity: number = 0;
  private sequence: number = 0;
  private lease: HarmonyPluginDeviceUiLease | null = null;
  private unavailable: boolean = false;

  /** 返回唯一系统界面仲裁器，避免不同桥同时占用相机或打开选择器。 */
  static shared(): HarmonyPluginDeviceUiGate {
    if (!HarmonyPluginDeviceUiGate.instance) { HarmonyPluginDeviceUiGate.instance = new HarmonyPluginDeviceUiGate(); }
    return HarmonyPluginDeviceUiGate.instance;
  }

  /** 为宿主分配进程内不重复身份，不使用可跨桥重复的 requestId。 */
  static ownerIdentity(): number { return ++HarmonyPluginDeviceUiGate.identity; }

  /** 首次权限或系统调用之前同步预留界面；清理中的租约仍占用。 */
  acquire(owner: number, kind: string): HarmonyPluginDeviceUiLease | null {
    if (this.lease || this.unavailable) { return null; }
    this.lease = { token: ++this.sequence, owner, kind };
    return this.lease;
  }

  /** 仅完全相同的租约能够释放系统界面，不能按 kind 或 owner 模糊解锁。 */
  release(lease: HarmonyPluginDeviceUiLease): void {
    if (!this.owns(lease)) { return; }
    this.lease = null;
    this.unavailable = false;
  }

  /** 资源关闭没有确认时保持占用，并在能力报告里准确显示暂不可用。 */
  markUnavailable(lease: HarmonyPluginDeviceUiLease): void {
    if (this.owns(lease)) { this.unavailable = true; }
  }

  /** 返回这次租约是否仍持有系统界面，供异步结果检查。 */
  owns(lease: HarmonyPluginDeviceUiLease): boolean {
    return this.lease !== null && this.lease.token === lease.token && this.lease.owner === lease.owner;
  }

  /** 只读查询未能确认物理关闭的资源状态。 */
  isUnavailable(): boolean { return this.unavailable; }
}
