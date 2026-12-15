import { MoviePilotRepository, MpDownloaderSample } from '@moviepilot/core_rust_bridge';

/** 速率独立标记失败，暂停时保留最后一次同账号的有效读数。 */
export class DownloaderReadings {
  down?: number;
  up?: number;
  downloaded?: number;
  uploaded?: number;
  downStatus: string = '';
  upStatus: string = '';

  /** 只有真实读到的字段可以替换旧值，零表示空闲。 */
  constructor(old?: DownloaderReadings, sample?: MpDownloaderSample | null) {
    this.down = sample?.down ?? old?.down;
    this.up = sample?.up ?? old?.up;
    this.downloaded = sample?.downloaded ?? old?.downloaded;
    this.uploaded = sample?.uploaded ?? old?.uploaded;
    if (sample === undefined) {
      this.downStatus = this.down === undefined ? '' : '数据待更新';
      this.upStatus = this.up === undefined ? '' : '数据待更新';
    } else {
      this.downStatus = sample?.down === undefined ? '更新失败' : '';
      this.upStatus = sample?.up === undefined ? '更新失败' : '';
    }
  }
}

/** 仅在前台仪表盘可见时串行采样。离页、切账号和关闭策略立即撤销旧任务。 */
export class DownloaderMonitor {
  private epoch: number = 0;
  private generation: number = -1;
  private active: boolean = false;
  private timer: number = -1;
  private readings: DownloaderReadings = new DownloaderReadings();

  /** 同一页面重复收到可见事件不创建额外轮询。 */
  update(visible: boolean, allowed: boolean, publish: (sample: DownloaderReadings) => void): void {
    const current = MoviePilotRepository.shared().settingsSessionGeneration();
    const shouldRun = visible && allowed;
    const changed = this.generation !== current;
    if (!changed && allowed && this.active === shouldRun) { return; }
    const epoch = ++this.epoch;
    if (this.timer !== -1) { clearTimeout(this.timer); this.timer = -1; }
    this.active = shouldRun;
    this.generation = current;
    this.readings = changed || !allowed ? new DownloaderReadings() : new DownloaderReadings(this.readings);
    publish(this.readings);
    if (shouldRun) { this.sample(epoch, publish); }
  }

  /** 返回时重新校验页面及登录代次，慢请求结束后才计时下一轮。 */
  private async sample(epoch: number, publish: (sample: DownloaderReadings) => void): Promise<void> {
    const repo = MoviePilotRepository.shared();
    if (epoch !== this.epoch || this.generation !== repo.settingsSessionGeneration()) { return; }
    const result = await repo.fetchDownloaderSample();
    if (epoch !== this.epoch || this.generation !== repo.settingsSessionGeneration()) { return; }
    this.readings = new DownloaderReadings(this.readings, result);
    publish(this.readings);
    this.timer = setTimeout(() => { this.sample(epoch, publish); }, 5000);
  }
}
