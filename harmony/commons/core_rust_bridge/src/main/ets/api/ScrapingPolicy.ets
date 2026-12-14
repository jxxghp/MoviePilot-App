import { scrapingFields } from './ScrapingForm';

/** 刮削策略的原始映射与表单基线，限定在首次读取的会话内使用。 */
export class ScrapingPolicy {
  readonly owner: number;
  readonly initial: Record<string, string> = {};
  private readonly raw: Record<string, Object>;

  /** 已确认未设置时使用空对象，损坏的映射不能生成可保存的表单。 */
  constructor(owner: number, value: Object | null) {
    if (typeof value !== 'object' || Array.isArray(value)) { throw new Error('刮削配置格式无效'); }
    this.owner = owner;
    this.raw = value === null ? {} : value as Record<string, Object>;
    for (const field of scrapingFields) { this.initial[field.key] = field.decode(this.raw[field.key]); }
  }

  /** 按行合并最新数据，保留扩展与隐藏字段，遇同字段变化先让用户核对。 */
  update(draft: Record<string, string>, latest: ScrapingPolicy, music: boolean): Record<string, Object> | null {
    if (this.owner !== latest.owner || Object.keys(draft).length !== scrapingFields.length) {
      throw new Error('刮削草稿已失效');
    }
    const result: Record<string, Object> = {};
    for (const key of Object.keys(latest.raw)) { result[key] = latest.raw[key]; }
    let changed = false;
    for (const field of scrapingFields) {
      const key = field.key;
      const value = draft[key];
      if (!field.options.includes(value)) { throw new Error('无效策略'); }
      if (!field.visible(music) || value === this.initial[key] || value === latest.initial[key]) { continue; }
      if (latest.initial[key] !== this.initial[key]) { throw new Error('同一策略已被修改'); }
      result[key] = value;
      changed = true;
    }
    return changed ? result : null;
  }
}
