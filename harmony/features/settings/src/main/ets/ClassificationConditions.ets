import { ClassificationPolicy, PolicyRow, ensurePolicy, policyCount, policyRow, policyRows, policyStrings, policyText } from './ClassificationPolicy';

/** 条件控件显示中文，提交时使用后端的操作符标识。 */
export const conditionLabels: Record<string, string> = {
  'field': '条件', 'all': '全部满足', 'any': '任一满足', 'not': '取反', 'equals': '等于', 'not_equals': '不等于',
  'in': '属于', 'not_in': '不属于', 'contains': '包含', 'starts_with': '开头为', 'ends_with': '结尾为',
  'gt': '大于', 'gte': '大于等于', 'lt': '小于', 'lte': '小于等于', 'between': '介于', 'contains_any': '包含任一',
  'contains_all': '包含全部', 'contains_none': '都不包含', 'is_true': '为真', 'is_false': '为假', 'exists': '存在', 'not_exists': '不存在'
};
export const unaryOperators: string[] = ['is_true', 'is_false', 'exists', 'not_exists'];
export const listOperators: string[] = ['between', 'in', 'not_in', 'contains_any', 'contains_all', 'contains_none'];
const groups: string[] = ['all', 'any', 'not'];

/** 仅非空的分组键生效，拒绝混合分组。 */
export function conditionKind(row: PolicyRow): string {
  const kinds = groups.filter((key: string) => row[key] !== null && row[key] !== undefined);
  ensurePolicy(kinds.length <= 1);
  return kinds.length === 0 ? 'field' : kinds[0];
}

/** 读取子节点副本，不直接修改草稿中的原数组。 */
export function conditionChildren(row: PolicyRow): PolicyRow[] {
  const kind = conditionKind(row);
  if (kind === 'field') { return []; }
  return kind === 'not' ? [policyRow(row[kind])] : policyRows(row[kind]);
}

/** 保留服务端的空分组键，取反只接受一个子条件。 */
export function conditionGroup(kind: string, rows: PolicyRow[]): PolicyRow {
  ensurePolicy(groups.includes(kind) && rows.length > 0 && (kind !== 'not' || rows.length === 1), '请检查分组中的条件数量');
  const value: Record<string, Object | null> = { 'all': null, 'any': null, 'not': null };
  value[kind] = kind === 'not' ? rows[0] : rows;
  return value as PolicyRow;
}

/** 检查组深度，统计叶子条件总数。 */
function leafCount(node: PolicyRow, remaining: number): number {
  if (conditionKind(node) === 'field') {
    policyText(node, 'field');
    policyText(node, 'operator');
    return 1;
  }
  ensurePolicy(remaining > 0, '条件嵌套过深');
  const children = conditionChildren(node);
  ensurePolicy(children.length > 0, '请补充条件');
  let count = 0;
  for (const child of children) { count += leafCount(child, remaining - 1); }
  return count;
}

/** 服务器声明的字段类型及各来源的候选值。 */
export class PolicyField {
  readonly id: string;
  readonly title: string;
  readonly operators: string[];
  readonly types: string[];
  readonly selectable: boolean;
  readonly custom: boolean;
  private readonly valueType: string;
  private readonly options: PolicyRow[];
  private readonly scoped: PolicyRow;

  /** 退役字段仅用于已有条件的名称展示。 */
  constructor(row: PolicyRow) {
    this.id = policyText(row, 'id');
    this.title = policyText(row, 'label');
    this.operators = policyStrings(row['operators']);
    this.types = policyStrings(row['media_types']);
    this.selectable = row['selectable'] === undefined || row['selectable'] === true;
    ensurePolicy(typeof row['allow_custom_values'] === 'boolean');
    this.custom = row['allow_custom_values'] === true;
    this.valueType = policyText(row, 'value_type');
    this.options = policyRows(row['options']);
    this.scoped = row['source_options'] === undefined ? {} : policyRow(row['source_options']);
    policyRow(row['source_support']);
  }

  /** 合并通用与选中来源选项，按原始值去重。 */
  choices(sources: string[]): PolicyRow[] {
    const rows = this.options.slice();
    for (const key of Object.keys(this.scoped)) {
      if (!sources.length || sources.includes(key)) { rows.push(...policyRows(this.scoped[key])); }
    }
    return rows.filter((row: PolicyRow, index: number) => rows.findIndex((item: PolicyRow) => item['value'] === row['value']) === index);
  }

  /** 选项使用原始值，整数超出安全范围时保留精确大整数。 */
  private scalar(text: string, choices: PolicyRow[]): Object {
    const input = text.trim();
    ensurePolicy(input.length > 0, '条件值不能为空');
    const found = choices.find((row: PolicyRow) => String(row['value']) === input);
    if (found) { return found['value']; }
    ensurePolicy(this.custom || choices.length === 0, '请选择有效的条件值');
    if (this.valueType === 'integer' || this.valueType === 'year') {
      ensurePolicy(/^-?[0-9]+$/.test(input), '请输入整数');
      return Number.isSafeInteger(Number(input)) ? Number(input) : BigInt(input);
    }
    if (this.valueType === 'number') {
      ensurePolicy(/^-?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$/.test(input) && Number.isFinite(Number(input)), '请输入有效数值');
      return Number(input);
    }
    if (this.valueType === 'boolean') {
      ensurePolicy(input === 'true' || input === 'false', '请输入 true 或 false');
      return input === 'true';
    }
    ensurePolicy(this.valueType === 'string' || this.valueType === 'string_list' || (this.valueType === 'enum' && choices.length === 0));
    return input;
  }

  /** 生成有类型的叶子条件，拒绝反向区间和多余输入。 */
  condition(operator: string, entries: string[], sources: string[]): PolicyRow {
    ensurePolicy(this.selectable && this.operators.includes(operator), '请选择有效的操作符');
    const result: Record<string, Object | null> = { 'field': this.id, 'operator': operator, 'value': null };
    if (unaryOperators.includes(operator)) { return result as PolicyRow; }
    const choices = this.choices(sources);
    const values = entries.map((value: string) => this.scalar(value, choices));
    ensurePolicy(values.length > 0 && (listOperators.includes(operator) || values.length === 1));
    if (operator === 'between') {
      const a = values[0];
      const b = values[1];
      ensurePolicy(values.length === 2 && (typeof a === 'number' || typeof a === 'bigint') &&
        (typeof b === 'number' || typeof b === 'bigint') && a <= b, '区间起点不能大于终点');
    }
    result['value'] = listOperators.includes(operator) ? values : values[0];
    return result as PolicyRow;
  }
}

/** 本实例的策略字段目录和结构限制。 */
export class PolicyCatalog {
  readonly fields: PolicyField[];
  readonly retired: PolicyField[];
  readonly depth: number;
  readonly pathDepth: number;
  readonly maxRules: number;
  private readonly segment: number;
  private readonly path: number;
  private readonly perRule: number;
  private readonly total: number;

  /** 任何必需限制缺失均不生成默认可写草稿。 */
  constructor(row: PolicyRow) {
    this.fields = policyRows(row['fields']).map((item: PolicyRow) => new PolicyField(item));
    this.retired = policyRows(row['retired_fields'] ?? []).map((item: PolicyRow) => new PolicyField(item));
    const limits = policyRow(row['limits']);
    this.depth = policyCount(limits['max_condition_depth']);
    this.pathDepth = policyCount(limits['max_category_depth']);
    this.segment = policyCount(limits['max_category_segment_length']);
    this.path = policyCount(limits['max_category_path_length']);
    this.maxRules = policyCount(limits['max_rules']);
    this.perRule = policyCount(limits['max_conditions_per_rule']);
    this.total = policyCount(limits['max_total_conditions']);
    ensurePolicy(this.fields.length > 0 && new Set(this.fields.map((field: PolicyField) => field.id)).size === this.fields.length &&
      Math.min(this.depth, this.pathDepth, this.segment, this.path, this.maxRules, this.perRule, this.total) > 0);
  }

  /** 只提供所有已选媒体类型都支持的可用字段。 */
  available(types: string[]): PolicyField[] {
    return this.fields.filter((field: PolicyField) => field.selectable && field.operators.length > 0 && types.every((type: string) => field.types.includes(type)));
  }

  /** 读取节点概要，未展开的退役字段保留原值。 */
  summary(node: PolicyRow): string {
    const kind = conditionKind(node);
    if (kind !== 'field') { return conditionLabels[kind] + ' · ' + conditionChildren(node).length; }
    if (!node['field']) { return '设置条件'; }
    const field = this.fields.concat(this.retired).find((item: PolicyField) => item.id === node['field']);
    const operator = String(node['operator']);
    return (field?.title ?? String(node['field'])) + ' · ' + (conditionLabels[operator] ?? operator) + ' ' + String(node['value'] ?? '');
  }

  /** 相对目录按 Unicode 码点计数，条件同时检查单条和总限制。 */
  check(policy: ClassificationPolicy): void {
    ensurePolicy(policy.rules.length <= this.maxRules, '规则数量超限');
    for (const item of policy.categories) {
      const parts = policyStrings(item['path']);
      ensurePolicy(parts.length <= this.pathDepth && Array.from(parts.join('/')).length <= this.path && parts.every((part: string) =>
        part.trim().length > 0 && part !== '.' && part !== '..' && !part.includes('/') && !part.includes('\\') && Array.from(part).length <= this.segment),
        '请检查相对路径及目录层级');
    }
    let total = 0;
    for (const rule of policy.rules) {
      const count = leafCount(policyRow(rule['when']), this.depth);
      ensurePolicy(count <= this.perRule, '规则条件过多');
      total += count;
    }
    ensurePolicy(total <= this.total, '条件总数超限');
  }
}

/** 一层条件的独立编辑副本，未应用的改动不会污染上层节点。 */
export class ConditionDraft {
  readonly index: number;
  kind: string;
  children: PolicyRow[];
  field: string;
  operator: string;
  entries: string[];

  /** 未选字段时按当前字段目录设置默认值，已有字段保留原值。 */
  constructor(node: PolicyRow, index: number, fields: PolicyField[]) {
    this.index = index;
    this.kind = conditionKind(node);
    this.children = conditionChildren(node);
    this.field = String(node['field'] ?? fields[0]?.id ?? '');
    const field = fields.find((item: PolicyField) => item.id === this.field);
    this.operator = String(node['operator'] ?? field?.operators[0] ?? '');
    const raw = node['value'];
    this.entries = Array.isArray(raw) ? (raw as Object[]).map((value: Object) => String(value)) : [String(raw ?? '')];
    if (this.operator === 'between' && this.entries.length < 2) { this.entries.push(''); }
  }

  /** 切换字段或操作符时同步调整值控件数量。 */
  select(field: string, op: string): void {
    if (this.field === field && this.operator === op) { return; }
    this.field = field;
    this.operator = op;
    this.entries = op === 'between' ? ['', ''] : [''];
  }

  /** 只合并管理员确认的子项。 */
  merge(index: number, value: PolicyRow): void {
    ensurePolicy(index >= 0 && index <= this.children.length && (this.kind !== 'not' || index === 0));
    const rows = this.children.slice();
    rows[index] = value;
    this.children = rows;
  }

  /** 校验当前层，未修改的兄弟分支按原始内容提交。 */
  result(fields: PolicyField[], sources: string[]): PolicyRow {
    if (this.kind !== 'field') { return conditionGroup(this.kind, this.children); }
    const field = fields.find((item: PolicyField) => item.id === this.field);
    if (!field) { throw new Error('请选择可用的字段'); }
    return field.condition(this.operator, this.entries, sources);
  }
}
