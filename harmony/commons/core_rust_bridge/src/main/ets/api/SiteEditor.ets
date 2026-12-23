import { JSON as StorageJSON } from '@kit.ArkTS';

const limits: string[] = ['limit_interval', 'limit_count', 'limit_seconds'];
const texts: string[] = ['name', 'url', 'rss', 'cookie', 'ua', 'apikey', 'token', 'filter', 'downloader'];
const flags: string[] = ['is_active', 'proxy', 'render'];

/** 独立站点草稿，输入框空值与数字零分离。 */
export class SiteDraft {
  values: Record<string, string> = {};
  switches: Record<string, boolean> = {};
  limited: boolean = false;

  /** 新增沿用 Web 的默认优先级和服务端超时。 */
  constructor() {
    for (const key of texts.concat(limits)) { this.values[key] = ''; }
    this.values['pri'] = '0';
    this.values['timeout'] = '15';
    for (const key of flags) { this.switches[key] = key === 'is_active'; }
  }

  /** 独立复制以免修改初始快照，并使 ArkUI 感知表单变化。 */
  copy(): SiteDraft {
    const result = new SiteDraft();
    for (const key of Object.keys(this.values)) { result.values[key] = this.values[key]; }
    for (const key of flags) { result.switches[key] = this.switches[key]; }
    result.limited = this.limited;
    return result;
  }

  /** 拒绝负数、小数及越界输入，新增由地址识别名称和主域。 */
  error(creating: boolean): string {
    if (!this.values['url'].trim()) { return '请填写站点地址'; }
    if (!creating && !this.values['name'].trim()) { return '请填写站点名称'; }
    const numbers: string[] = ['pri', 'timeout'];
    for (const key of numbers.concat(this.limited ? limits : [])) {
      const trimmed = this.values[key].trim();
      if (!trimmed && key !== 'pri') { continue; }
      if (!/^[0-9]+$/.test(trimmed) || Number(trimmed) > 2147483647) { return '优先级、超时和限流应为非负整数'; }
    }
    return '';
  }
}

/** 将完整站点详情绑定登录代次，禁止从站点摘要生成整行 PUT。 */
export class SiteEditor {
  readonly owner: number;
  readonly id: number;
  readonly initial: SiteDraft = new SiteDraft();
  private readonly source: Record<string, Object>;

  /** 校验必备字段、站点身份和开关类型，区分显式空值和缺字段。 */
  constructor(owner: number, id: number, row: Record<string, Object>) {
    this.owner = owner;
    this.id = id;
    this.source = row;
    if (id === 0 && Object.keys(row).length === 0) { return; }
    if (!Number.isSafeInteger(id) || id <= 0 || row['id'] !== id || row['domain'] === undefined ||
      row['note'] === undefined || row['public'] === undefined) { throw new Error('站点详情不完整'); }
    for (const key of texts) {
      const value = row[key];
      if (value !== null && typeof value !== 'string') { throw new Error('站点字段异常'); }
      this.initial.values[key] = value === null ? '' : value as string;
    }
    for (const key of ['pri', 'timeout'].concat(limits)) {
      const value = row[key];
      if (value === null) { this.initial.values[key] = key === 'pri' ? '0' : ''; continue; }
      if (typeof value !== 'number' || !Number.isInteger(value) || value < 0 || value > 2147483647) {
        throw new Error('站点数字异常');
      }
      this.initial.values[key] = String(value);
      if (limits.includes(key) && value > 0) { this.initial.limited = true; }
    }
    for (const key of flags) {
      const flag = row[key];
      if (flag === null) { continue; }
      if (typeof flag !== 'boolean' && flag !== 1 && flag !== 0) { throw new Error('站点开关异常'); }
      this.initial.switches[key] = flag === true || flag === 1;
    }
    if (this.initial.error(false)) { throw new Error('站点信息不完整'); }
  }

  /** 逐字段确认原始详情仍然有效，避免覆盖其他端的编辑。 */
  matches(other: SiteEditor): boolean {
    if (this.id !== other.id || this.owner !== other.owner || Object.keys(this.source).length !== Object.keys(other.source).length) {
      return false;
    }
    for (const key of Object.keys(this.source)) {
      if (other.source[key] === undefined || StorageJSON.stringify(this.source[key]) !== StorageJSON.stringify(other.source[key])) { return false; }
    }
    return true;
  }

  /** 保留未知扩展、大整数和空值，仅写入明确变更的凭据及选项。 */
  payload(draft: SiteDraft, isLite: boolean = false): string {
    const creating = this.id === 0;
    if (draft.error(creating)) { throw new Error('站点输入无效'); }
    const result: Record<string, Object | null> = {};
    for (const key of Object.keys(this.source)) {
      if (!isLite || key !== 'render') { result[key] = this.source[key]; }
    }
    for (const key of texts) {
      if (creating && key === 'name') { continue; }
      if (creating || draft.values[key] !== this.initial.values[key]) { result[key] = draft.values[key].trim(); }
    }
    for (const key of ['pri', 'timeout'].concat(limits)) {
      if (limits.includes(key) && !draft.limited) {
        if (creating || this.initial.limited) { result[key] = 0; }
      } else if (creating || draft.values[key] !== this.initial.values[key]) {
        const value = draft.values[key].trim();
        result[key] = value.length ? Number(value) : null;
      }
    }
    for (const key of flags) {
      if (isLite && key === 'render') { continue; }
      if (creating || draft.switches[key] !== this.initial.switches[key]) {
        result[key] = key === 'is_active' ? draft.switches[key] : (draft.switches[key] ? 1 : 0);
      }
    }
    return StorageJSON.stringify(result);
  }
}
