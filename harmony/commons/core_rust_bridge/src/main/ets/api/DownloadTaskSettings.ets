/** 下载管理使用的公开实例信息，不依赖系统配置权限。 */
export interface DownloadClient {
  name: string;
  type: string;
}

/** 列表刷新、编辑、归类和删除共用的原始任务身份。 */
export interface DownloadTarget {
  owner: number;
  downloader: string;
  hash: string;
}

/** 只有实例和完整哈希都有效时才能执行高级修改。 */
export function editableDownload(target: DownloadTarget): boolean {
  return target.downloader.trim().length > 0 && target.hash.length === 40 && /^[0-9a-fA-F]+$/.test(target.hash);
}

/** 数字字段由同一项 limits 回执共同确认。 */
const limits: string[] = ['download_limit', 'upload_limit', 'ratio_limit', 'seeding_time_limit'];
const fields: string[] = limits.concat(['save_path', 'category', 'tags', 'trackers']);

/** 区分服务端数字与字符串，避免将空值或布尔量当成零。 */
function validNumber(field: string, n: number): boolean {
  if (!Number.isFinite(n)) { return false; }
  if (field === 'seeding_time_limit') { return Number.isInteger(n) && n >= -2147483648 && n <= 2147483647; }
  return field === 'ratio_limit' || n >= 0;
}

/** 只按换行拆分 Tracker，保留查询参数中的逗号。 */
function additions(field: string, value: string): string[] {
  const parts = field === 'tags' ? value.split(/[,，\r\n]/) : value.split(/[\r\n]/);
  const values: string[] = [];
  parts.forEach((part: string): void => {
    const item = part.trim();
    if (item.length && !values.includes(item)) { values.push(item); }
  });
  return values;
}

/** 归类确认绑定预览的请求条件、任务版本和四个路径期望值。 */
export interface DownloadSourcePlan {
  revision: number;
  category: string;
  resolved: string | null;
  rename: boolean;
  current: string;
  target: string;
  content: string | null;
  root: string | null;
  changed: boolean;
}

/** 只接受非数组对象，错误回执不推进任何字段。 */
function checkedObject(raw: Object): Record<string, Object> {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) { throw new Error('任务响应格式无效'); }
  return raw as Record<string, Object>;
}

/** 允许服务端省略未识别的内容路径和根目录。 */
function optionalText(value: Object): string | null {
  if (value === undefined || value === null) { return null; }
  if (typeof value !== 'string') { throw new Error('归类路径无效'); }
  return value;
}

/** 绑定本次请求的字段快照，保留并发编辑的新草稿。 */
export interface DownloadSubmission {
  revision: number;
  body: string;
}

/** 下载任务编辑只从唯一匹配的实时快照初始化，已确认的操作不随失败项重试。 */
export class DownloadTaskSettings {
  readonly target: DownloadTarget;
  readonly client: string;
  private baseline: Record<string, Object> = {};
  private revision: number = 0;
  private pending?: DownloadSubmission;
  private preview?: DownloadSourcePlan;
  draft: Record<string, string> = {};

  /** 同名实例、重复任务及缺少可编辑字段的旧服务均不能生成可写表单。 */
  constructor(target: DownloadTarget, clients: DownloadClient[], tasks: Object[]) {
    const matches = clients.filter((item: DownloadClient): boolean => item.name === target.downloader);
    const rows = tasks.map(checkedObject).filter((item: Record<string, Object>): boolean =>
      item['downloader'] === target.downloader && item['hash'] === target.hash);
    if (!editableDownload(target) || matches.length !== 1 || rows.length !== 1 ||
      !fields.some((key: string): boolean => rows[0][key] !== undefined)) {
      throw new Error('任务或下载器信息不完整');
    }
    this.target = { owner: target.owner, hash: target.hash, downloader: target.downloader };
    this.client = matches[0].type.trim().toLowerCase();
    if (!['qbittorrent', 'transmission', 'rtorrent'].includes(this.client)) { throw new Error('下载器不支持编辑'); }
    for (const key of fields) {
      const value = rows[0][key];
      if (!this.supports(key) || key === 'tags' || key === 'trackers' || value === null || value === undefined) { continue; }
      if (limits.includes(key)) {
        if (typeof value !== 'number' || !validNumber(key, value)) { throw new Error('任务限额格式错误'); }
        this.baseline[key] = value;
      } else {
        if (typeof value !== 'string') { throw new Error('任务设置格式错误'); }
        this.baseline[key] = value.trim();
      }
      this.draft[key] = String(value);
    }
  }

  /** 将草稿拷贝到 ArkUI 可观察状态，避免共享引用跳过界面刷新。 */
  snapshot(): Record<string, string> {
    const copy: Record<string, string> = {};
    for (const key of Object.keys(this.draft)) { copy[key] = this.draft[key]; }
    return copy;
  }

  /** 只显示和提交下载器支持的字段。 */
  supports(key: string): boolean {
    if (key === 'category') { return this.client === 'qbittorrent'; }
    if (['ratio_limit', 'seeding_time_limit', 'trackers'].includes(key)) { return this.client !== 'rtorrent'; }
    return fields.includes(key);
  }

  /** 空白不修改，零限速和负值做种策略均有独立含义。 */
  problem(key: string): string {
    const text = (this.draft[key] ?? '').trim();
    if (!text || !this.supports(key)) { return ''; }
    if (limits.includes(key)) {
      if (text.length > 128 || !/^[0-9eE.+-]+$/.test(text) || !Number.isFinite(Number(text))) { return '请输入有效数字'; }
      if (!validNumber(key, Number(text))) { return key === 'seeding_time_limit' ? '请输入整数分钟' : '限速不能为负数'; }
    }
    if (key === 'trackers' && additions(key, text).some((address: string): boolean =>
      !/^(https?|udp):[/][/][^/?:#\s]+(:[0-9]+)?([/?#]\S*)?$/i.test(address))) { return '每行填写一个 HTTP、HTTPS 或 UDP 地址'; }
    return '';
  }

  /** 保存前按类型与基线比较，追加字段只发送本次输入。 */
  submission(): DownloadSubmission | undefined {
    const values: Record<string, Object> = {};
    for (const key of fields) {
      const text = (this.draft[key] ?? '').trim();
      if (!this.supports(key) || !text) { continue; }
      const problem = this.problem(key);
      if (problem) { throw new Error(problem); }
      if (key === 'tags' || key === 'trackers') {
        const entries = additions(key, text);
        if (entries.length > 0) { values[key] = entries; }
      } else {
        const value: Object = limits.includes(key) ? Number(text) : text;
        if (this.baseline[key] !== value) { values[key] = value; }
      }
    }
    if (!Object.keys(values).length) { return undefined; }
    values['downloader'] = this.target.downloader;
    const result: DownloadSubmission = { revision: this.revision, body: JSON.stringify(values) };
    this.pending = result;
    this.preview = undefined;
    return result;
  }

  /** 核对服务端实际操作的实例和任务，拒绝串单。 */
  private result(envelope: Record<string, Object>): Record<string, Object> {
    const row = checkedObject(envelope['data']);
    if (typeof envelope['success'] !== 'boolean' || row['downloader'] !== this.target.downloader ||
      row['hash'] !== this.target.hash) { throw new Error('任务回执不匹配'); }
    return row;
  }

  /** 先完整验证操作集合，确认成功后再更新基线或移除已追加值。 */
  accept(submission: DownloadSubmission, envelope: Record<string, Object>): string[] {
    const data = this.result(envelope);
    if (this.pending !== submission || submission.revision !== this.revision || !Array.isArray(data['results'])) {
      throw new Error('任务回执已过期或无效');
    }
    const changes = JSON.parse(submission.body) as Record<string, Object>;
    const keys = Object.keys(changes).filter((key: string): boolean => key !== 'downloader');
    const expected = new Set<string>(keys.map((key: string): string => limits.includes(key) ? 'limits' : key));
    const confirmed = new Set<string>();
    const returned = new Set<string>();
    for (const raw of data['results'] as Object[]) {
      const result = checkedObject(raw);
      const op = result['operation'];
      if (typeof op !== 'string' || !expected.has(op) || returned.has(op) || typeof result['success'] !== 'boolean') {
        throw new Error('任务操作回执无效');
      }
      returned.add(op);
      if (result['success'] === true) { confirmed.add(op); }
    }
    if (!envelope['success'] && confirmed.size === expected.size) { throw new Error('任务回执冲突'); }
    for (const key of keys) {
      if (!confirmed.has(limits.includes(key) ? 'limits' : key)) { continue; }
      const value = changes[key];
      if (Array.isArray(value)) {
        this.draft[key] = additions(key, this.draft[key] ?? '').filter((item: string): boolean =>
          !(value as string[]).includes(item)).join('\n');
      } else { this.baseline[key] = value; }
    }
    this.pending = undefined;
    this.revision++;
    return Array.from(expected).filter((op: string): boolean => !confirmed.has(op));
  }

  /** 手动编辑了路径时禁止用归类结果覆盖尚未保存的内容。 */
  pathEdited(): boolean {
    const path = (this.draft['save_path'] ?? '').trim();
    return path.length > 0 && path !== this.baseline['save_path'];
  }

  /** 归类条件变化或弹窗取消后立即废弃旧预览。 */
  invalidatePreview(): void {
    this.preview = undefined;
    this.revision++;
  }

  /** 无预览只查询。确认时消费唯一预览，并原样携带全部路径期望值。 */
  sourceRequest(category: string, rename: boolean, plan?: DownloadSourcePlan): DownloadSubmission {
    const text = category.trim();
    if (this.pathEdited() || (plan && (this.preview !== plan || plan.revision !== this.revision ||
      !plan.changed || plan.category !== text || plan.rename !== rename))) {
      throw new Error('请先保存路径或重新预览');
    }
    const payload: Record<string, Object | null> = {};
    payload['downloader'] = this.target.downloader;
    payload['smart_rename'] = rename;
    payload['execute'] = plan !== undefined;
    if (text) { payload['media_category'] = text; }
    if (plan) {
      payload['expected_current_path'] = plan.current;
      payload['expected_target_path'] = plan.target;
      payload['expected_content_path'] = plan.content;
      payload['expected_root_name'] = plan.root;
    }
    this.invalidatePreview();
    this.pending = undefined;
    return { revision: this.revision, body: JSON.stringify(payload) };
  }

  /** 预览必须尚未执行。确认后只接受相同的移动结果，或确认已到达目标。 */
  acceptSource(request: DownloadSubmission, envelope: Record<string, Object>, plan?: DownloadSourcePlan): DownloadSourcePlan {
    const row = this.result(envelope);
    const payload = JSON.parse(request.body) as Record<string, Object>;
    const current = row['current_save_path'];
    const target = row['target_save_path'];
    const changed = row['changed'];
    const executed = row['executed'];
    const content = optionalText(row['current_content_path']);
    const root = optionalText(row['proposed_root_name']);
    if (!envelope['success'] || request.revision !== this.revision || this.pathEdited() ||
      typeof current !== 'string' || !current.trim() || typeof target !== 'string' || !target.trim() ||
      typeof changed !== 'boolean' || typeof executed !== 'boolean' || (!changed && current !== target) ||
      payload['execute'] !== (plan !== undefined) || (!plan && executed)) {
      throw new Error('归类结果不完整或已失效');
    }
    const result: DownloadSourcePlan = {
      resolved: optionalText(row['category']),
      revision: this.revision, category: optionalText(payload['media_category']) ?? '',
      rename: payload['smart_rename'] === true, current: current, target: target,
      content: content, root: root, changed: changed
    };
    if (plan) {
      if (target !== plan.target || changed !== executed || (executed &&
        (current !== plan.current || content !== plan.content || root !== plan.root))) {
        throw new Error('归类结果与预览不一致');
      }
      this.baseline['save_path'] = target;
      this.draft['save_path'] = target;
      this.revision++;
    } else { this.preview = result; }
    return result;
  }
}
