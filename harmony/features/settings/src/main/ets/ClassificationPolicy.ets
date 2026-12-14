import { JSON as StorageJSON } from '@kit.ArkTS';

/** 保留服务端扩展字段及未编辑的原始条件。 */
export type PolicyRow = Record<string, Object>;

/** 业务规则校验失败时保留已有的编辑副本。 */
export function ensurePolicy(ok: boolean, message: string = '分类策略数据无效'): void {
  if (!ok) { throw new Error(message); }
}

/** 拒绝将非对象降级为空对象。 */
export function policyRow(value: Object): PolicyRow {
  ensurePolicy(value !== null && typeof value === 'object' && !Array.isArray(value));
  return value as PolicyRow;
}

/** 严格解析集合中的全部记录。 */
export function policyRows(value: Object): PolicyRow[] {
  ensurePolicy(Array.isArray(value));
  return (value as Object[]).map((entry: Object) => policyRow(entry));
}

/** 必填文本不能为空，明确为空的目录引用允许省略。 */
export function policyText(row: PolicyRow, key: string, optional: boolean = false): string {
  const value = row[key];
  if (optional && (value === undefined || value === null)) { return ''; }
  ensurePolicy(typeof value === 'string' && (optional || String(value).trim().length > 0));
  return String(value);
}

/** 解析严格字符串列表。 */
export function policyStrings(value: Object): string[] {
  ensurePolicy(Array.isArray(value) && (value as Object[]).every((item: Object) => typeof item === 'string'));
  return value as string[];
}

/** 计数与修订号不使用隐式转换。 */
export function policyCount(value: Object): number {
  ensurePolicy(typeof value === 'number' && Number.isSafeInteger(value) && Number(value) >= 0);
  return Number(value);
}

/** 复制所编辑的一层，保留其余节点的原始内容。 */
export function copyPolicy(row: PolicyRow, except: string = ''): PolicyRow {
  const result: PolicyRow = {};
  for (const key of Object.keys(row)) { if (key !== except) { result[key] = row[key]; } }
  return result;
}

/** 忽略字典键的传输顺序，严格比较值类型和数组的顺序。 */
export function samePolicy(a: Object, b: Object): boolean {
  if (a === b) { return true; }
  if (a === null || b === null || typeof a !== 'object' || typeof b !== 'object' || Array.isArray(a) !== Array.isArray(b)) { return false; }
  if (Array.isArray(a)) {
    const right = b as Object[];
    return a.length === right.length && (a as Object[]).every((item: Object, i: number) => samePolicy(item, right[i]));
  }
  const keys = Object.keys(a);
  return keys.length === Object.keys(b).length && keys.every((key: string) => samePolicy((a as PolicyRow)[key], (b as PolicyRow)[key]));
}

/** 活动版本已发生变化，必须人工决定是否沿用本地编辑。 */
export class PolicyConflict extends Error {
  /** 对冲突统一提供可读提示。 */
  constructor() { super('版本已变化，请重新核对草稿'); }
}

/** 分类主键与相对路径独立，检查目录、默认分类及规则引用。 */
export class ClassificationPolicy {
  readonly raw: PolicyRow;
  readonly revision: number;
  readonly categories: PolicyRow[];
  readonly rules: PolicyRow[];
  readonly fallbacks: PolicyRow;

  /** 只从完整且可识别的版本二策略进入编辑器。 */
  constructor(raw: PolicyRow, template: boolean = false) {
    this.raw = raw;
    this.revision = policyCount(raw['revision']);
    ensurePolicy(raw['schema_version'] === 2 && (template || this.revision > 0) && raw['mode'] === 'first_match' &&
      ['primary_only', 'enrich_missing'].includes(policyText(raw, 'enrichment_mode')));
    this.categories = policyRows(raw['categories']);
    this.rules = policyRows(raw['rules']);
    this.fallbacks = policyRow(raw['fallbacks']);
    policyRow(raw['field_aliases']);
    for (const list of [this.categories, this.rules]) {
      const seen = new Set<string>();
      for (const row of list) {
        const id = policyText(row, 'id');
        ensurePolicy(!seen.has(id) && typeof row['enabled'] === 'boolean');
        seen.add(id);
        policyText(row, 'name');
      }
    }
    for (const item of this.categories) {
      policyText(item, 'media_type');
      policyStrings(item['labels']);
      ensurePolicy(policyStrings(item['path']).length > 0);
    }
    for (const rule of this.rules) {
      ensurePolicy(rule['kind'] === 'category' || rule['kind'] === 'label');
      ensurePolicy(policyStrings(rule['media_types']).length > 0);
      policyStrings(rule['sources']);
      policyRow(rule['when']);
      policyStrings(policyRow(rule['target'])['labels']);
    }
  }

  /** 保留所有涉及音乐的规则及相对顺序，忽略全局优先级投影。 */
  private musicRules(): PolicyRow[] {
    return this.rules.filter((row: PolicyRow) => policyStrings(row['media_types']).includes('音乐'))
      .map((row: PolicyRow) => copyPolicy(row, 'priority'));
  }

  /** 关闭音乐时不能覆盖不可见的分类、混合规则和兜底。 */
  preservesMusic(active: ClassificationPolicy): boolean {
    return this.fallbacks['音乐'] === active.fallbacks['音乐'] && samePolicy(this.musicRules(), active.musicRules()) &&
      samePolicy(this.categories.filter((row: PolicyRow) => row['media_type'] === '音乐'),
        active.categories.filter((row: PolicyRow) => row['media_type'] === '音乐'));
  }

  /** 只将版本和发布时间切换到新基线。 */
  basedOn(active: ClassificationPolicy): ClassificationPolicy {
    const next = copyPolicy(this.raw, 'updated_at');
    next['revision'] = active.revision;
    if (active.raw['updated_at'] !== undefined) { next['updated_at'] = active.raw['updated_at']; }
    return new ClassificationPolicy(next);
  }

  /** 只替换指定字段。 */
  withValue(key: string, value: Object): ClassificationPolicy {
    const next = copyPolicy(this.raw);
    next[key] = value;
    return new ClassificationPolicy(next);
  }

  /** 只在顺序变化时重建全局优先级。 */
  private ordered(rows: PolicyRow[]): ClassificationPolicy {
    return this.withValue('rules', rows.map((row: PolicyRow, index: number) => {
      const updated = copyPolicy(row);
      updated['priority'] = index;
      return updated;
    }));
  }

  /** 按稳定 ID 修改一行，无法找到的删除请求不能误删末行。 */
  replace(key: string, id: string, item: PolicyRow | null): ClassificationPolicy {
    ensurePolicy(key === 'rules' || key === 'categories');
    const rows = policyRows(this.raw[key]);
    const index = rows.findIndex((row: PolicyRow) => row['id'] === id);
    if (!item) {
      ensurePolicy(index >= 0);
      rows.splice(index, 1);
    } else {
      ensurePolicy(item['id'] === id);
      if (index < 0) { rows.push(item); } else { rows[index] = item; }
    }
    return key === 'rules' && (!item || index < 0) ? this.ordered(rows) : this.withValue(key, rows);
  }

  /** 交换两个可见位置，不移动中间的其他媒体规则。 */
  swap(a: PolicyRow, b: PolicyRow): ClassificationPolicy {
    const rows = this.rules.slice();
    const first = rows.findIndex((row: PolicyRow) => row['id'] === a['id']);
    const second = rows.findIndex((row: PolicyRow) => row['id'] === b['id']);
    ensurePolicy(first >= 0 && second >= 0);
    const saved = rows[first];
    rows[first] = rows[second];
    rows[second] = saved;
    return this.ordered(rows);
  }

  /** 按媒体类型解析旧路径，稳定 ID 失效时不得回落到同名分类。 */
  private matches(item: PolicyRow, directory: PolicyRow): boolean {
    const id = policyText(directory, 'media_category_id', true);
    const type = policyText(directory, 'media_type', true);
    return (!type || type === item['media_type']) && (id.length > 0 ? item['id'] === id :
      policyStrings(item['path']).join('/') === policyText(directory, 'media_category', true));
  }

  /** 展示阻止删除或停用分类的全部引用，包括已关闭的规则。 */
  references(item: PolicyRow, directories: PolicyRow[]): string[] {
    const result: string[] = [];
    for (const rule of this.rules) {
      if (policyRow(rule['target'])['category_id'] === item['id']) { result.push('规则 · ' + policyText(rule, 'name')); }
    }
    for (const type of Object.keys(this.fallbacks)) {
      if (this.fallbacks[type] === item['id']) { result.push('默认分类 · ' + type); }
    }
    for (const directory of directories) {
      if (this.matches(item, directory)) { result.push('目录 · ' + policyText(directory, 'name')); }
    }
    return result;
  }

  /** 检查新旧路径唯一性及规则媒体类型，防止重名造成目录被静默改绑。 */
  checkReferences(active: ClassificationPolicy, directories: PolicyRow[]): void {
    const enabled = this.categories.filter((row: PolicyRow) => row['enabled'] === true);
    for (const directory of directories) {
      const id = policyText(directory, 'media_category_id', true);
      if (!id && !policyText(directory, 'media_category', true)) { continue; }
      const current = enabled.filter((item: PolicyRow) => this.matches(item, directory));
      const before = active.categories.filter((item: PolicyRow) => item['enabled'] === true && this.matches(item, directory));
      ensurePolicy(current.length === 1 && (!!id || (before.length === 1 && current[0]['id'] === before[0]['id'])),
        '请先调整目录 · ' + policyText(directory, 'name'));
    }
    for (const type of Object.keys(this.fallbacks)) {
      ensurePolicy(enabled.some((row: PolicyRow) => row['id'] === this.fallbacks[type] && row['media_type'] === type), '请调整默认分类 · ' + type);
    }
    for (const rule of this.rules) {
      if (rule['kind'] !== 'category') { continue; }
      const target = policyRow(rule['target']);
      ensurePolicy(enabled.some((row: PolicyRow) => row['id'] === target['category_id'] && samePolicy([row['media_type']], rule['media_types'])),
        '请调整目标分类 · ' + policyText(rule, 'name'));
    }
  }

  /** 发布与影响分析共用同一份条件请求。 */
  publication(): string {
    const body: PolicyRow = { 'policy': this.raw, 'expected_revision': this.revision };
    return StorageJSON.stringify(body);
  }
}
