import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { NativeHuksStore } from '../security/NativeHuksStore';

/** 自有库按原会话接收进度，不缓存媒体地址、登录凭据、设备名或播放清单。 */
export interface LocalPlaybackEvent {
  item: string;
  source: string;
  session: string;
  seq: number;
  position: number;
  duration: number;
  state: string;
  paused: boolean;
  updated: number;
}

/** 串行更新同一份偏好，网络请求不持有存储锁，慢请求期间仍可保存退出时的最终进度。 */
export class LocalPlaybackQueue {
  private tail: Promise<void> = Promise.resolve();
  private volatileQueues: Map<string, string> = new Map<string, string>();

  /** 实例和成员只用于生成偏好键，不将服务器地址写入键名。 */
  private key(scope: string): string {
    if (!canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) { return ''; }
    try {
      const digest = cryptoFramework.createMd('SHA256');
      digest.updateSync({ data: new util.TextEncoder().encodeInto(scope) });
      return 'mp_local_progress_v1_' + digest.digestSync().data.join('.');
    } catch {
      // 不支持摘要的设备只在进程内保存，避免使用原始地址作持久化键。
      return '';
    }
  }

  /** 只允许 V3 自有库的条目、原版或转换版标识和服务端分配的播放会话。 */
  valid(event: LocalPlaybackEvent): boolean {
    return typeof event.item === 'string' && /^[a-f0-9]{32}$/.test(event.item) &&
      typeof event.source === 'string' && /^[a-f0-9]{32}(_[a-z0-9]{1,32})?$/.test(event.source) &&
      typeof event.session === 'string' && /^[a-f0-9]{32}$/.test(event.session) &&
      Number.isSafeInteger(event.seq) && event.seq >= 0 &&
      Number.isSafeInteger(event.position) && event.position >= 0 &&
      Number.isSafeInteger(event.duration) && event.duration >= 0 &&
      typeof event.paused === 'boolean' && Number.isSafeInteger(event.updated) &&
      ['started', 'playing', 'paused', 'stopped'].includes(event.state);
  }

  /** 同一会话只保留最新序号，停止后不再接受迟到的心跳。最多保留七天内的三十个会话。 */
  private normalize(events: LocalPlaybackEvent[]): LocalPlaybackEvent[] {
    const latest = new Map<string, LocalPlaybackEvent>();
    const now = Date.now();
    for (const event of events) {
      if (!event || !this.valid(event) || event.updated > now || now - event.updated > 604800000) { continue; }
      const old = latest.get(event.session);
      if (old && (old.item !== event.item || old.source !== event.source || old.state === 'stopped' ||
        old.seq >= event.seq)) { continue; }
      latest.set(event.session, {
        item: event.item, source: event.source, session: event.session, seq: event.seq,
        position: event.position, duration: event.duration, state: event.state, paused: event.paused,
        updated: event.updated
      });
    }
    return Array.from(latest.values()).sort((a: LocalPlaybackEvent, b: LocalPlaybackEvent) =>
      b.updated - a.updated).slice(0, 30);
  }

  /** 在一次读写中合并、确认或取消待发记录，异步回执只能删除对应的原始快照。 */
  update(scope: string, add?: LocalPlaybackEvent, remove?: LocalPlaybackEvent, clearItem: string = ''): Promise<LocalPlaybackEvent[]> {
    const work = async (): Promise<LocalPlaybackEvent[]> => {
      if (!scope) { return []; }
      const key = this.key(scope);
      const store = NativeHuksStore.shared();
      const raw = key ? await store.loadUsagePreference(key) : this.volatileQueues.get(scope) ?? '';
      let entries: LocalPlaybackEvent[] = [];
      try {
        const parsed = JSON.parse(raw || '[]') as LocalPlaybackEvent[];
        if (Array.isArray(parsed)) { entries = parsed; }
      } catch {
        // 损坏的偏好不参与重放。
      }
      if (add) { entries.push(add); }
      const current = this.normalize(entries).filter((entry: LocalPlaybackEvent) =>
        entry.item !== clearItem && !(remove && entry.session === remove.session && entry.seq === remove.seq));
      const next = current.length > 0 ? JSON.stringify(current) : '';
      if (next !== raw) {
        if (key) { await store.saveUsagePreference(key, next); }
        else if (next) { this.volatileQueues.set(scope, next); }
        else { this.volatileQueues.delete(scope); }
      }
      return current;
    };
    const task = this.tail.then(work);
    this.tail = task.then((): void => {}, (): void => {});
    return task;
  }
}
