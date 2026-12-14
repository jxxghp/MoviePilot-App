import { MoviePilotRepository, MpNotificationSendTime, MpNotificationSwitchItem } from '@moviepilot/core_rust_bridge';
import { mergeGlobalNotificationSwitches } from './ChannelSettingsHelper';

/** 消息范围和发送时间只有在完整读取后才可编辑，两个键独立确认。 */
export class NoticeSettings {
  private readonly repo: MoviePilotRepository;
  private readonly owner: number;
  private active: boolean = true;
  private baseline: MpNotificationSwitchItem[] | null = null;
  private clock: MpNotificationSendTime[] | null = null;
  private writing: boolean = false;

  /** 绑定打开渠道时的实例。 */
  constructor(repo: MoviePilotRepository, owner: number) {
    this.repo = repo;
    this.owner = owner;
  }

  /** 页面离开时停止后续请求。 */
  close(): void { this.active = false; }

  /** 每次等待后重新检查授权。 */
  private check(): void {
    if (!this.active || !this.repo.canConfigureSystem(this.owner)) { throw new Error('会话已切换'); }
  }

  /** 读取失败不保留半份快照。 */
  async load(): Promise<void> {
    this.check();
    this.baseline = null;
    this.clock = null;
    const items = await this.repo.fetchNotificationSwitches();
    this.check();
    const clock = await this.repo.fetchNotificationSchedule();
    this.check();
    this.baseline = mergeGlobalNotificationSwitches(items);
    this.clock = clock;
  }

  /** 返回独立的可编辑副本。 */
  switches(): MpNotificationSwitchItem[] {
    if (!this.baseline) { throw new Error('未读取通知范围'); }
    return mergeGlobalNotificationSwitches(this.baseline);
  }

  /** 时间字段独立复制。 */
  time(): MpNotificationSendTime[] {
    if (!this.clock) { throw new Error('未读取发送时间'); }
    return this.clock.map((item: MpNotificationSendTime): MpNotificationSendTime => {
      return { start: item.start, end: item.end };
    });
  }

  /** 比较已确认值，避免部分失败后再次写入成功项。 */
  changed(items: MpNotificationSwitchItem[], times: MpNotificationSendTime[]): boolean {
    return this.baseline !== null && this.clock !== null && (JSON.stringify(this.baseline) !== JSON.stringify(items) ||
      JSON.stringify(times) !== JSON.stringify(this.clock));
  }

  /** 保存前重读对应配置，检测并发变化，写入后独立回读。 */
  async save(items: MpNotificationSwitchItem[], times: MpNotificationSendTime[]): Promise<void> {
    this.check();
    const clock = this.time();
    const baseline = JSON.stringify(this.switches());
    const next = JSON.stringify(items);
    const nextTime = times.map((item: MpNotificationSendTime): MpNotificationSendTime => {
      return { start: item.start.trim(), end: item.end.trim() };
    });
    const target = JSON.stringify(nextTime);
    const regex = /^(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?$/;
    if (this.writing || nextTime.length === 0 || nextTime.some((item: MpNotificationSendTime) =>
      !regex.test(item.start) || !regex.test(item.end))) { throw new Error('请检查时间或稍后重试'); }
    this.writing = true;
    let saved = false;
    try {
      if (next !== baseline) {
        const current = JSON.stringify(mergeGlobalNotificationSwitches(await this.repo.fetchNotificationSwitches()));
        this.check();
        if (current !== next) {
          if (current !== baseline) { throw new Error('通知范围已变更，请重新打开核对'); }
          if (!await this.repo.saveNotificationSwitches(items)) { throw new Error('保存通知范围失败'); }
          this.check();
          if (JSON.stringify(mergeGlobalNotificationSwitches(await this.repo.fetchNotificationSwitches())) !== next) {
            throw new Error('通知范围回读不一致');
          }
          this.check();
        }
        this.baseline = mergeGlobalNotificationSwitches(items);
        saved = true;
      }
      if (JSON.stringify(clock) !== target) {
        const current = await this.repo.fetchNotificationSchedule();
        this.check();
        if (JSON.stringify(current) !== target) {
          if (JSON.stringify(current) !== JSON.stringify(clock)) { throw new Error('发送时间已变更，请重新打开核对'); }
          if (!await this.repo.saveNotificationSchedule(nextTime)) { throw new Error('保存发送时间失败'); }
          this.check();
          const readback = await this.repo.fetchNotificationSchedule();
          this.check();
          if (JSON.stringify(readback) !== target) { throw new Error('发送时间回读不一致'); }
        }
        this.clock = nextTime;
      }
    } catch (error) {
      if (saved) { throw new Error('通知范围已保存，发送时间未确认，请核对后重试'); }
      throw error as Error;
    } finally { this.writing = false; }
  }
}
