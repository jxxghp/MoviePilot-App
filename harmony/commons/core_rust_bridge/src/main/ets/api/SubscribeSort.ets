/** 订阅排序条件选项，对齐 Web `SubscribeListView` 并保留移动端常用维度。 */
export interface SubscribeSortOption {
  value: string;
  label: string;
}

/** 参与排序所需的最小订阅字段集合，供手机端、TV 端及单测共用。 */
export interface SubscribeSortableItem {
  id: number;
  name: string;
  type: string;
  season: number;
  hasSeason?: boolean;
  totalEpisode: number;
  lackEpisode: number;
  date?: string;
  lastUpdate?: string;
}

/** 订阅列表可选排序项。 */
export const SUBSCRIBE_SORT_OPTIONS: SubscribeSortOption[] = [
  { value: 'custom', label: '自定义排序' },
  { value: 'date', label: '添加时间' },
  { value: 'last_update', label: '最后更新时间' },
  { value: 'lack_episode', label: '缺失集数' },
  { value: 'progress', label: '完成进度' },
  { value: 'title', label: '名称排序' }
];

/** 映射客户端排序键至服务端 `sort_by` 参数。 */
export function subscribeServerSortBy(mode: string): string {
  if (mode === 'custom') { return 'custom'; }
  if (mode === 'last_update') { return 'last_update'; }
  if (mode === 'lack_episode') { return 'lack_episode'; }
  if (mode === 'progress') { return 'progress'; }
  if (mode === 'title') { return 'name'; }
  return 'date';
}

/** 映射客户端排序键至服务端 `sort_order` 参数。 */
export function subscribeServerSortOrder(mode: string): string {
  if (mode === 'custom' || mode === 'title') { return 'asc'; }
  return 'desc';
}

/** 返回指定媒体类型对应的自定义排序配置键（全部类型下不适用）。 */
export function subscribeOrderConfigKey(mediaType: string): string | null {
  if (mediaType === '电影') { return 'SubscribeMovieOrder'; }
  if (mediaType === '电视剧') { return 'SubscribeTvOrder'; }
  if (mediaType === '音乐') { return 'SubscribeMusicOrder'; }
  return null;
}

/** 合并已加载页调整后的顺序与尚未加载页的历史顺序，避免分页排序覆盖未加载条目。 */
export function mergeSubscribeOrderIds(loadedIds: number[], existingOrderIds: number[]): number[] {
  const seen = new Set<number>();
  const result: number[] = [];
  for (let i = 0; i < loadedIds.length; i++) {
    const id = loadedIds[i];
    if (!seen.has(id)) {
      seen.add(id);
      result.push(id);
    }
  }
  for (let i = 0; i < existingOrderIds.length; i++) {
    const id = existingOrderIds[i];
    if (!seen.has(id)) {
      seen.add(id);
      result.push(id);
    }
  }
  return result;
}

const NAIVE_DATE_PATTERN = /^(\d{4})[-/](\d{2})[-/](\d{2})(?:[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?)?$/;

/** 根据当前分类筛选返回可选排序项：电影、音乐下隐藏「缺失集数」。 */
export function availableSubscribeSortOptions(allowsLackEpisode: boolean): SubscribeSortOption[] {
  if (allowsLackEpisode) { return SUBSCRIBE_SORT_OPTIONS; }
  return SUBSCRIBE_SORT_OPTIONS.filter((opt: SubscribeSortOption): boolean => opt.value !== 'lack_episode');
}

/** 归一化当前排序方式：电影或音乐分类下若选中「缺失集数」则回退为「添加时间」。 */
export function normalizeSubscribeSortMode(mode: string, allowsLackEpisode: boolean): string {
  if (!allowsLackEpisode && mode === 'lack_episode') { return 'date'; }
  const known = SUBSCRIBE_SORT_OPTIONS.some((opt: SubscribeSortOption): boolean => opt.value === mode);
  return known ? mode : 'date';
}

/**
 * 将订阅时间字符串解析为可比较的毫秒时间戳；空值或非法日期返回 `0`。
 *
 * 支持带时区的 ISO-8601、无时区 ISO-8601、后端空格分隔日期时间、斜杠日期及纯日期 `yyyy-MM-dd`。
 * 无时区格式统一按 UTC 计算，避免设备时区或夏令时导致跨端顺序差异。
 */
export function parseSubscribeTimestamp(raw?: string): number {
  const text = (raw ?? '').trim();
  if (!text) { return 0; }

  const match = NAIVE_DATE_PATTERN.exec(text);
  if (match) {
    const year = Number(match[1]);
    const month = Number(match[2]);
    const day = Number(match[3]);
    const hour = match[4] ? Number(match[4]) : 0;
    const minute = match[5] ? Number(match[5]) : 0;
    const second = match[6] ? Number(match[6]) : 0;
    const millis = match[7] ? Number(match[7].slice(0, 3).padEnd(3, '0')) : 0;
    if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59 || second > 59) {
      return 0;
    }
    const ms = Date.UTC(year, month - 1, day, hour, minute, second, millis);
    const check = new Date(ms);
    if (check.getUTCFullYear() !== year || check.getUTCMonth() !== month - 1 || check.getUTCDate() !== day) {
      return 0;
    }
    return ms;
  }

  const parsed = Date.parse(text.replace(' ', 'T'));
  return Number.isNaN(parsed) ? 0 : parsed;
}

/** 按添加时间倒序比较两条订阅（时间戳相同或缺失时按 `id` 倒序兜底）。 */
export function compareSubscribeByDateDesc(a: SubscribeSortableItem, b: SubscribeSortableItem): number {
  const timeDiff = parseSubscribeTimestamp(b.date) - parseSubscribeTimestamp(a.date);
  if (timeDiff !== 0) { return timeDiff; }
  return b.id - a.id;
}

/** 计算完成度比例（0.0..1.0）。 */
function progressFraction(item: SubscribeSortableItem): number {
  const total = Math.max(0, item.totalEpisode);
  if (total <= 0) { return 0; }
  const lack = Math.max(0, Math.min(total, item.lackEpisode));
  return Math.max(0, Math.min(1, (total - lack) / total));
}

/** 生成用于名称排序的展示标题（剧集附加季号）。 */
function sortableDisplayTitle(item: SubscribeSortableItem): string {
  if (item.type === '电视剧' && (item.hasSeason === true || item.season > 0)) {
    const seasonStr = String(item.season).padStart(2, '0');
    return `${item.name} S${seasonStr}`;
  }
  return item.name;
}

/** 按指定排序条件返回新的有序订阅列表，不修改原数组。 */
export function sortSubscriptions<T extends SubscribeSortableItem>(
  items: T[],
  mode: string = 'date',
  customOrderIds?: number[]
): T[] {
  const next = items.slice();
  if (next.length < 2) { return next; }
  const customRank = new Map<number, number>();
  if (mode === 'custom' && customOrderIds && customOrderIds.length > 0) {
    for (let i = 0; i < customOrderIds.length; i++) {
      if (!customRank.has(customOrderIds[i])) {
        customRank.set(customOrderIds[i], i);
      }
    }
  }
  next.sort((a: T, b: T): number => {
    if (mode === 'custom') {
      const rankA = customRank.has(a.id) ? customRank.get(a.id)! : Number.MAX_SAFE_INTEGER;
      const rankB = customRank.has(b.id) ? customRank.get(b.id)! : Number.MAX_SAFE_INTEGER;
      if (rankA !== rankB) { return rankA - rankB; }
      return compareSubscribeByDateDesc(a, b);
    }
    if (mode === 'last_update') {
      const diff = parseSubscribeTimestamp(b.lastUpdate) - parseSubscribeTimestamp(a.lastUpdate);
      return diff !== 0 ? diff : compareSubscribeByDateDesc(a, b);
    }
    if (mode === 'lack_episode') {
      const diff = Math.max(0, b.lackEpisode) - Math.max(0, a.lackEpisode);
      return diff !== 0 ? diff : compareSubscribeByDateDesc(a, b);
    }
    if (mode === 'progress') {
      const diff = progressFraction(b) - progressFraction(a);
      return diff !== 0 ? diff : compareSubscribeByDateDesc(a, b);
    }
    if (mode === 'title') {
      const cmp = sortableDisplayTitle(a).localeCompare(sortableDisplayTitle(b), 'zh-CN');
      return cmp !== 0 ? cmp : b.id - a.id;
    }
    return compareSubscribeByDateDesc(a, b);
  });
  return next;
}
