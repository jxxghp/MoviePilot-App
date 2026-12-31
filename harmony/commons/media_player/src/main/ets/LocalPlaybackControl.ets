import { MoviePilotRepository, PlaybackLease, playbackNow } from '@moviepilot/core_rust_bridge';

/** 手机、智慧屏、画中画与后台音频共用的单调截止控制。 */
export class LocalPlaybackControl {
  private lease?: PlaybackLease;
  private sequence: number = 0;
  private paused: boolean = false;
  private renewal: number = -1;
  private timer: number = -1;
  private poll: number = -1;
  private pending?: Promise<void>;
  private position: () => number = () => 0;
  private terminate: (reason: string) => void = () => {};

  /** 同一会话的软解回退不重复计费。 */
  start(lease: PlaybackLease | undefined, position: () => number, terminate: (reason: string) => void): boolean {
    if (lease && this.lease?.session === lease.session) { return this.valid(); }
    this.close();
    if (!lease) { return true; }
    this.lease = lease;
    this.sequence = 0;
    this.paused = false;
    this.position = position;
    this.terminate = terminate;
    if (!this.valid()) { return false; }
    this.schedule();
    this.watch(lease);
    return true;
  }

  /** 等待控制回执期间仍独立检查截止。 */
  valid(): boolean {
    if (!this.lease || this.paused || this.lease.deadline > playbackNow()) { return true; }
    this.deny(this.lease.reason);
    return false;
  }

  /** 定时器与播放器状态分离，卡顿和网络重试不顺延授权。 */
  private schedule(): void {
    if (!this.lease || this.paused || !this.valid()) { return; }
    clearTimeout(this.timer);
    clearTimeout(this.renewal);
    const left = this.lease.deadline - playbackNow();
    this.timer = setTimeout(() => this.deny(this.lease?.reason ?? ''), Math.max(0, left));
    this.renewal = setTimeout(() => { this.update('renew'); }, Math.max(500, Math.min(5000, left / 2)));
  }

  /** 长轮询不能替代续租，重连后仍检查终态。 */
  private async watch(initial: PlaybackLease): Promise<void> {
    const receipt = await MoviePilotRepository.shared().playbackExchange(initial, '', 0, 0).catch(() => null);
    if (this.lease !== initial) { return; }
    if (receipt?.state === 'stopped') { this.deny(receipt.reason); return; }
    this.poll = setTimeout(() => { this.watch(initial); }, 250);
  }

  /** 控制回执必须属于同一次播放和最新指令。 */
  private async update(action: string, play?: () => void): Promise<void> {
    const active = this.lease;
    if (!active || !this.valid()) { return; }
    const seq = ++this.sequence;
    const next = await MoviePilotRepository.shared().playbackExchange(active, action, seq, this.position()).catch(() => null);
    if (this.lease !== active || this.sequence !== seq || !this.valid()) { return; }
    if (action === 'pause' && next?.state === 'paused') { return; }
    if (!next && action === 'renew') {
      this.renewal = setTimeout(() => { this.update('renew'); }, 1000);
      return;
    }
    if (!next || next.state !== 'playing' || action === 'pause') { this.deny(next?.reason ?? ''); return; }
    active.deadline = next.deadline;
    active.reason = next.reason;
    this.paused = false;
    if (!this.valid()) { return; }
    this.schedule();
    if (play) { play(); }
  }

  /** 暂停停止续租，保留管理员终止通知。 */
  pause(): void {
    if (!this.lease || this.paused || !this.valid()) { return; }
    this.paused = true;
    clearTimeout(this.timer);
    clearTimeout(this.renewal);
    this.pending = this.update('pause');
  }

  /** 返回 true 时由控制器接管异步恢复。 */
  resume(play: () => void): boolean {
    if (!this.valid()) { return true; }
    if (!this.paused) { return false; }
    const active = this.lease;
    this.pending?.then(() => {
      if (active === this.lease && this.paused) { this.update('resume', play); }
    });
    return true;
  }

  /** 先使旧回调失效再销毁播放器。 */
  private deny(reason: string): void {
    if (!this.lease) { return; }
    const stop = this.terminate;
    this.close();
    stop(reason);
  }

  /** 释放定时器，旧回执不会影响下一集。 */
  close(): void {
    const active = this.lease;
    this.lease = undefined;
    this.pending = undefined;
    clearTimeout(this.timer);
    clearTimeout(this.renewal);
    clearTimeout(this.poll);
    if (active) {
      MoviePilotRepository.shared().playbackExchange(active, 'stop', ++this.sequence, this.position()).catch(() => null);
    }
    this.position = () => 0;
    this.terminate = () => {};
  }
}
