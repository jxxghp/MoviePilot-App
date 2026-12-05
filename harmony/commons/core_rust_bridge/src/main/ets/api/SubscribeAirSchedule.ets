/** 计算缺集所需的订阅字段，三端遵循同一普通/洗版分配语义。 */
export interface SubscribeAirInput {
  totalEpisode?: number;
  startEpisode?: number;
  lackEpisode?: number;
  completedEpisode?: number;
  note?: number[];
  bestVersion?: boolean;
  bestVersionFull?: boolean;
  currentPriority?: number;
  episodePriority?: Record<string, number>;
}

/** 一部电影或一季剧集的日期缓存，不包含随进度变化的目标集。 */
export interface SubscribeAirSnapshot {
  releaseDate?: string;
  episodeAirDates: Record<string, string>;
}

/** 上线日期投影，阶段控制外观，完整文案用于无障碍合并朗读。 */
export interface SubscribeAirProjection {
  phase: string;
  title: string;
  relativeText: string;
  accessibilityText: string;
}

/** 与 UI 无关的首个缺集定位及本地日历日期文案。 */
export class SubscribeAirSchedule {
  /** 从未获取的空槽中选择订阅范围内第一集；全部已有或无集数时不显示。 */
  static targetEpisode(input: SubscribeAirInput): number | null {
    const total = Math.max(0, Math.floor(input.totalEpisode ?? 0));
    if (total === 0) { return null; }
    const start = Math.max(1, Math.min(total + 1, Math.floor(input.startEpisode ?? 1)));
    const acquiredFromLack = Math.max(0, Math.min(total, total - (input.lackEpisode ?? 0)));
    const completed = Math.max(0, Math.min(total, input.completedEpisode ?? (input.bestVersion ? 0 : acquiredFromLack)));
    const known = new Set<number>();
    for (let ep = 1; ep < start; ep++) { known.add(ep); }
    const note = input.note ?? [];
    for (let i = 0; i < note.length; i++) {
      if (note[i] >= 1 && note[i] <= total) { known.add(note[i]); }
    }
    const acquired = new Set<number>();
    if (!input.bestVersion) {
      if (known.size === completed || known.size < completed) {
        known.forEach((ep: number) => { acquired.add(ep); });
        for (let ep = 1; ep <= total && acquired.size < completed; ep++) { acquired.add(ep); }
      } else {
        for (let ep = 1; ep <= completed; ep++) { acquired.add(ep); }
      }
      if (completed === 0) { acquired.clear(); }
      if (completed >= total) { return null; }
    } else {
      const priorities = input.episodePriority ?? {};
      const upgraded = new Set<number>();
      for (let ep = 1; ep < start; ep++) { upgraded.add(ep); }
      const keys = Object.keys(priorities);
      const candidates = new Set<number>(note.filter((ep: number) => ep >= 1 && ep <= total));
      for (let i = 0; i < keys.length; i++) {
        const ep = Number(keys[i]);
        if (!Number.isInteger(ep) || ep < 1 || ep > total) { continue; }
        candidates.add(ep);
        if (priorities[keys[i]] === 100) { upgraded.add(ep); }
      }
      if (input.bestVersionFull && input.currentPriority === 100) {
        for (let ep = 1; ep <= total; ep++) { upgraded.add(ep); }
      }
      if (completed > 0 && upgraded.size === completed) {
        upgraded.forEach((ep: number) => { acquired.add(ep); });
      } else {
        for (let ep = 1; ep <= completed; ep++) { acquired.add(ep); }
      }
      const count = Math.max(acquiredFromLack, completed);
      const ordered: number[] = [];
      candidates.forEach((ep: number) => { ordered.push(ep); });
      ordered.sort((a: number, b: number) => a - b);
      for (let i = 0; i < ordered.length && acquired.size < count; i++) { acquired.add(ordered[i]); }
      for (let ep = 1; ep <= total && acquired.size < count; ep++) { acquired.add(ep); }
    }
    for (let ep = start; ep <= total; ep++) {
      if (!acquired.has(ep)) { return ep; }
    }
    return null;
  }

  /** 严格解析前十位公历日期，拒绝日期自动进位造成的错误上线状态。 */
  static parseDay(raw: string | undefined): Date | null {
    const text = (raw ?? '').trim().slice(0, 10);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(text)) { return null; }
    const year = Number(text.slice(0, 4));
    const month = Number(text.slice(5, 7));
    const day = Number(text.slice(8, 10));
    const date = new Date(year, month - 1, day, 12);
    return year > 1800 && date.getFullYear() === year && date.getMonth() === month - 1 && date.getDate() === day ? date : null;
  }

  /** 以本地日历的年月日计算天数，避免夏令时切换使一天变成 23/25 小时。 */
  static dayNumber(date: Date): number {
    return Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()) / 86400000;
  }

  /** 同年显示月日和星期，跨年显示完整年份。 */
  static formatDay(date: Date, today: Date): string {
    const monthDay = `${date.getMonth() + 1}月${date.getDate()}日`;
    return date.getFullYear() !== today.getFullYear() ? `${date.getFullYear()}年${monthDay}` :
      `${monthDay} ${['周日', '周一', '周二', '周三', '周四', '周五', '周六'][date.getDay()]}`;
  }

  /** 生成电影或目标集的即将上线、今天、已过或待定文案。 */
  static project(episode: number | null, raw: string | undefined, today: Date = new Date()): SubscribeAirProjection {
    const movie = episode === null;
    const prefix = movie ? '' : `E${String(episode).padStart(2, '0')} · `;
    const spoken = movie ? '' : `第${episode}集，`;
    const date = SubscribeAirSchedule.parseDay(raw);
    if (date === null) {
      const text = movie ? '上映时间待定' : '播出时间待定';
      return { phase: 'pending', title: prefix + text, relativeText: '', accessibilityText: spoken + text };
    }
    const delta = SubscribeAirSchedule.dayNumber(date) - SubscribeAirSchedule.dayNumber(today);
    const dateText = SubscribeAirSchedule.formatDay(date, today);
    if (delta === 0) {
      const text = movie ? '今天上映' : '今天播出';
      return { phase: 'today', title: prefix + text, relativeText: '', accessibilityText: spoken + text };
    }
    if (delta > 0) {
      const verb = movie ? '上映' : '播出';
      const relative = delta === 1 ? '明天' : (delta <= 99 ? `${delta}天后` : '');
      return { phase: 'upcoming', title: `${prefix}${dateText} ${verb}`, relativeText: relative,
        accessibilityText: `${spoken}${dateText}${verb}${relative ? '，' + relative : ''}` };
    }
    const elapsed = -delta;
    const relative = elapsed === 1 ? '昨天' : (elapsed <= 30 ? `${elapsed}天前` : '');
    return { phase: 'passed', title: movie ? `已上映 · ${dateText}` : `${prefix}${dateText} 已播出`,
      relativeText: relative, accessibilityText: (movie ? `已上映，${dateText}` : `${spoken}${dateText}已播出`) +
        (relative ? '，' + relative : '') };
  }
}

/** 合并同键排期请求并限制三路并发；刷新前的在途请求不能回填新缓存。 */
export class SubscribeAirScheduleCache {
  private cache: Map<string, SubscribeAirSnapshot> = new Map();
  private inFlight: Map<string, Promise<SubscribeAirSnapshot | null>> = new Map();
  private generation: number = 0;
  private running: number = 0;
  private waiters: Array<() => void> = [];

  /** 下拉刷新或切换会话时使已有结果与旧回执失效。 */
  invalidate(): void {
    this.generation++;
    this.cache.clear();
    this.inFlight.clear();
  }

  /** 无请求读取成功缓存，供卡片首帧复用。 */
  cached(key: string): SubscribeAirSnapshot | null { return this.cache.get(key) ?? null; }

  /** 同身份只执行一次查询，失败静默返回空值。 */
  async load(key: string, fetch: () => Promise<SubscribeAirSnapshot | null>): Promise<SubscribeAirSnapshot | null> {
    const hit = this.cached(key);
    if (hit) { return hit; }
    const existing = this.inFlight.get(key);
    if (existing) { return existing; }
    const generation = this.generation;
    const task = this.fetchWithinGate(generation, fetch);
    this.inFlight.set(key, task);
    const value = await task;
    if (generation !== this.generation) { return null; }
    if (this.inFlight.get(key) === task) { this.inFlight.delete(key); }
    if (value) { this.cache.set(key, value); }
    return value;
  }

  /** 排队请求仍占用同一闸门代次，保证刷新不会突破三路并发。 */
  private async fetchWithinGate(generation: number, fetch: () => Promise<SubscribeAirSnapshot | null>): Promise<SubscribeAirSnapshot | null> {
    await this.acquire();
    try {
      if (generation !== this.generation) { return null; }
      const value = await fetch();
      return generation === this.generation ? value : null;
    } catch {
      return null;
    } finally {
      this.release();
    }
  }

  /** 获取一个查询槽，超出三路时排队。 */
  private async acquire(): Promise<void> {
    if (this.running < 3) { this.running++; return; }
    await new Promise<void>((resolve: () => void) => { this.waiters.push(resolve); });
  }

  /** 直接将槽位交给下一位等待者。 */
  private release(): void {
    const next = this.waiters.shift();
    if (next) { next(); } else { this.running--; }
  }
}
