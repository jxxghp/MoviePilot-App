/**
 * 站点资源流式搜索归约与分批替换校验器（严格对齐 Web `searchStream.ts`、iOS `ResourceSearchStream.swift` 与 Android `ResourceSearchStream.kt`）：
 * - `heartbeat` 忽略；
 * - `progress` 更新阶段进度文本、百分比与候选过滤统计；
 * - `append` 实时去重追加已到达的种子条目；
 * - `replace` / `replace_batch` 按 `batch_index` 严格顺序收集并校验总数后原子替换；
 * - `done` 在未触发 `replace` 时提交最终结果（如 `search/title/stream`），并在过滤后为空且存在候选时生成过滤提示；
 * - `error` 立即终止流并返回业务错误文案（不触发普通接口回退）。
 */

/** 后端在资源搜索流中返回的明确业务错误（例如媒体识别失败），调用方不应回退普通搜索接口。 */
export class ResourceSearchBusinessError extends Error {
  readonly isBusinessError: boolean = true;

  constructor(message: string) {
    super(message);
    this.name = 'ResourceSearchBusinessError';
  }
}

/** 资源搜索流协议或完整性错误，调用方可据此自动回退至普通 REST 搜索接口。 */
export class ResourceSearchStreamError extends Error {
  readonly code: string;

  constructor(code: string, message: string) {
    super(message);
    this.name = 'ResourceSearchStreamError';
    this.code = code;
  }
}

/** 站点资源流式搜索进度与实时结果快照，供 ArkUI 边搜边渲染。 */
export interface ResourceSearchStreamProgress<T> {
  items: T[];
  progressText: string;
  progressValue: number | null;
  stage: string;
  totalItems: number;
  candidateCount: number;
  hasFilterRejections: boolean;
  finalResultApplied: boolean;
  isCompleted: boolean;
  businessError: string;
  filteredEmptyMessage: string;
}

/** 从普通对象读取非空字符串。 */
function readNonEmptyString(record: Record<string, Object>, key: string): string {
  const raw = record[key];
  if (typeof raw !== 'string') { return ''; }
  return raw.trim();
}

/** 读取合法的非负整数（拒绝小数、NaN、Infinity）。 */
function readExactInt(record: Record<string, Object>, key: string): number | null {
  const raw = record[key];
  if (typeof raw !== 'number' || !Number.isFinite(raw) || !Number.isInteger(raw)) {
    return null;
  }
  return raw;
}

/** 读取有限浮点数。 */
function readFiniteNumber(record: Record<string, Object>, key: string): number | null {
  const raw = record[key];
  if (typeof raw !== 'number' || !Number.isFinite(raw)) {
    return null;
  }
  return raw;
}

/** 将未知对象安全收窄为非数组键值对象。 */
function asPlainRecord(value: Object | undefined | null): Record<string, Object> | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return null;
  }
  return value as Record<string, Object>;
}

/** 按 SSE 顺序收集最终替换结果批次，仅在全部批次按序完整到达且条数一致后返回原子结果快照。 */
export class ResourceSearchReplaceBatchCollector<T> {
  private batchCount: number = 0;
  private expectedTotalItems: number = 0;
  private collected: T[] = [];
  private nextBatchIndex: number = 0;

  /** 清空未完成的批次缓存。 */
  reset(): void {
    this.batchCount = 0;
    this.expectedTotalItems = 0;
    this.collected = [];
    this.nextBatchIndex = 0;
  }

  /** 追加单个替换批次；收齐全部批次后返回完整数组，否则返回 null。 */
  append(
    batchIndex: number | null,
    batchCount: number | null,
    totalItems: number | null,
    batchItems: T[] | null
  ): T[] | null {
    if (
      batchIndex === null ||
      batchCount === null ||
      totalItems === null ||
      batchItems === null ||
      batchIndex < 0 ||
      batchCount <= 0 ||
      batchIndex >= batchCount ||
      totalItems < 0
    ) {
      this.reset();
      throw new ResourceSearchStreamError('INVALID_REPLACE_BATCH', '搜索结果批次格式无效');
    }

    if (batchIndex === 0) {
      this.reset();
      this.batchCount = batchCount;
      this.expectedTotalItems = totalItems;
    }

    if (
      batchIndex !== this.nextBatchIndex ||
      batchCount !== this.batchCount ||
      totalItems !== this.expectedTotalItems
    ) {
      this.reset();
      throw new ResourceSearchStreamError('INVALID_REPLACE_BATCH', '搜索结果批次顺序不连续');
    }

    for (let i = 0; i < batchItems.length; i++) {
      this.collected.push(batchItems[i]);
    }
    this.nextBatchIndex += 1;
    if (this.nextBatchIndex < this.batchCount) {
      return null;
    }

    if (this.collected.length !== this.expectedTotalItems) {
      this.reset();
      throw new ResourceSearchStreamError('INVALID_REPLACE_BATCH', '搜索结果批次数量不完整');
    }

    const completed = this.collected.slice();
    this.reset();
    return completed;
  }
}

/** 站点资源流式搜索归约器，负责把后端 SSE JSON 帧归约为可供页面即时渲染的状态快照。 */
export class ResourceSearchStreamReducer<T> {
  private readonly parseItem: (record: Record<string, Object>) => T | null;
  private readonly keyOf: (item: T) => string;
  private readonly batchCollector: ResourceSearchReplaceBatchCollector<T> =
    new ResourceSearchReplaceBatchCollector<T>();
  private liveItems: T[] = [];
  private seenKeys: Set<string> = new Set<string>();
  private state: ResourceSearchStreamProgress<T> = {
    items: [],
    progressText: '',
    progressValue: null,
    stage: '',
    totalItems: 0,
    candidateCount: 0,
    hasFilterRejections: false,
    finalResultApplied: false,
    isCompleted: false,
    businessError: '',
    filteredEmptyMessage: ''
  };

  constructor(
    parseItem: (record: Record<string, Object>) => T | null,
    keyOf: (item: T) => string
  ) {
    this.parseItem = parseItem;
    this.keyOf = keyOf;
  }

  /** 返回当前状态浅拷贝快照。 */
  currentState(): ResourceSearchStreamProgress<T> {
    return this.snapshot();
  }

  /** 解析并应用单条 SSE JSON 帧，返回更新后的不可变状态快照。 */
  applyFrameJson(rawJson: string): ResourceSearchStreamProgress<T> {
    let parsed: Object | null = null;
    try {
      parsed = JSON.parse(rawJson) as Object;
    } catch {
      throw new ResourceSearchStreamError('INVALID_EVENT_JSON', '搜索流事件 JSON 格式无效');
    }
    const record = asPlainRecord(parsed);
    if (!record) {
      throw new ResourceSearchStreamError('INVALID_EVENT_JSON', '搜索流事件 JSON 格式无效');
    }
    return this.applyEvent(record);
  }

  /** 应用已解析的搜索流事件对象。 */
  applyEvent(event: Record<string, Object>): ResourceSearchStreamProgress<T> {
    const type = readNonEmptyString(event, 'type');
    if (type === 'heartbeat') {
      return this.snapshot();
    }

    this.updateCandidateTracking(event);

    if (type === 'error') {
      this.batchCollector.reset();
      this.updateProgress(event);
      const messageI18n = readNonEmptyString(event, 'message_i18n');
      const messageRaw = readNonEmptyString(event, 'message');
      this.state.businessError = messageI18n.length > 0
        ? messageI18n
        : (messageRaw.length > 0 ? messageRaw : '搜索失败，请稍后重试');
      this.state.isCompleted = true;
      this.refreshFilteredEmptyMessage();
      return this.snapshot();
    }

    if (event['replace_batch'] === true) {
      const parsedBatch = this.parseItemsArray(event['items']);
      const completed = this.batchCollector.append(
        readExactInt(event, 'batch_index'),
        readExactInt(event, 'batch_count'),
        readExactInt(event, 'total_items'),
        parsedBatch
      );
      this.updateProgress(event);
      if (completed !== null) {
        this.applyFinalResults(completed);
      }
      return this.snapshot();
    }

    if (type === 'append') {
      this.updateProgress(event);
      if (!this.state.finalResultApplied) {
        const incoming = this.parseItemsArray(event['items']) ?? [];
        if (incoming.length > 0) {
          for (let i = 0; i < incoming.length; i++) {
            const item = incoming[i];
            const key = this.keyOf(item);
            if (!this.seenKeys.has(key)) {
              this.seenKeys.add(key);
              this.liveItems.push(item);
            }
          }
          this.state.items = this.liveItems.slice();
          if (this.liveItems.length > this.state.totalItems) {
            this.state.totalItems = this.liveItems.length;
          }
        }
      }
      return this.snapshot();
    }

    if (type === 'replace') {
      this.batchCollector.reset();
      this.updateProgress(event);
      const replaced = this.parseItemsArray(event['items']);
      if (replaced !== null) {
        this.applyFinalResults(replaced);
      }
      return this.snapshot();
    }

    if (type === 'done') {
      this.batchCollector.reset();
      this.updateProgress(event);
      const doneItems = this.parseItemsArray(event['items']);
      if (!this.state.finalResultApplied && doneItems !== null) {
        this.applyFinalResults(doneItems);
      }
      this.state.isCompleted = true;
      this.refreshFilteredEmptyMessage();
      return this.snapshot();
    }

    // progress 及其他附带阶段进度的事件
    this.updateProgress(event);
    return this.snapshot();
  }

  /** 流结束后校验是否正常收到终态事件，防止网络中途截断被静默当成完整结果。 */
  finish(): ResourceSearchStreamProgress<T> {
    if (!this.state.isCompleted) {
      throw new ResourceSearchStreamError('INCOMPLETE_STREAM', '搜索流提前结束，未收到完成事件');
    }
    this.refreshFilteredEmptyMessage();
    return this.snapshot();
  }

  private parseItemsArray(raw: Object | undefined): T[] | null {
    if (!Array.isArray(raw)) {
      return null;
    }
    const items: T[] = [];
    for (let i = 0; i < raw.length; i++) {
      const rec = asPlainRecord(raw[i] as Object);
      if (!rec) { continue; }
      const item = this.parseItem(rec);
      if (item !== null) {
        items.push(item);
      }
    }
    return items;
  }

  private applyFinalResults(finalItems: T[]): void {
    this.liveItems = [];
    this.seenKeys.clear();
    for (let i = 0; i < finalItems.length; i++) {
      const item = finalItems[i];
      this.seenKeys.add(this.keyOf(item));
      this.liveItems.push(item);
    }
    this.state.items = this.liveItems.slice();
    this.state.totalItems = this.liveItems.length;
    this.state.finalResultApplied = true;
  }

  private updateProgress(event: Record<string, Object>): void {
    const textI18n = readNonEmptyString(event, 'text_i18n');
    const textRaw = readNonEmptyString(event, 'text');
    if (textI18n.length > 0) {
      this.state.progressText = textI18n;
    } else if (textRaw.length > 0) {
      this.state.progressText = textRaw;
    }

    const value = readFiniteNumber(event, 'value');
    if (value !== null) {
      this.state.progressValue = Math.max(0, Math.min(100, value));
    }

    const stage = readNonEmptyString(event, 'stage');
    if (stage.length > 0) {
      this.state.stage = stage;
    }

    const total = readExactInt(event, 'total_items');
    if (total !== null && total >= 0) {
      this.state.totalItems = total;
    }
  }

  private updateCandidateTracking(event: Record<string, Object>): void {
    const candidates = readExactInt(event, 'candidate_items');
    if (candidates !== null && candidates > this.state.candidateCount) {
      this.state.candidateCount = candidates;
    }
    const matchCounts = asPlainRecord(event['match_counts']);
    if (matchCounts) {
      const keys = Object.keys(matchCounts);
      for (let i = 0; i < keys.length; i++) {
        const count = readExactInt(matchCounts, keys[i]);
        if (count !== null && count > 0) {
          this.state.hasFilterRejections = true;
        }
      }
    }
    if (this.state.candidateCount > 0 && readNonEmptyString(event, 'stage') === 'filtered') {
      this.state.hasFilterRejections = true;
    }
  }

  private refreshFilteredEmptyMessage(): void {
    if (
      this.state.isCompleted &&
      this.state.businessError.length === 0 &&
      this.state.items.length === 0 &&
      this.state.candidateCount > 0
    ) {
      this.state.filteredEmptyMessage = `已搜索到 ${this.state.candidateCount} 个候选资源，但均未命中当前过滤规则`;
    } else {
      this.state.filteredEmptyMessage = '';
    }
  }

  private snapshot(): ResourceSearchStreamProgress<T> {
    return {
      items: this.state.items.slice(),
      progressText: this.state.progressText,
      progressValue: this.state.progressValue,
      stage: this.state.stage,
      totalItems: this.state.totalItems,
      candidateCount: this.state.candidateCount,
      hasFilterRejections: this.state.hasFilterRejections,
      finalResultApplied: this.state.finalResultApplied,
      isCompleted: this.state.isCompleted,
      businessError: this.state.businessError,
      filteredEmptyMessage: this.state.filteredEmptyMessage
    };
  }
}
