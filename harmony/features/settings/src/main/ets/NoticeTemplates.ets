import { JSON as StorageJSON } from '@kit.ArkTS';

export const NOTICE_SCENES: Record<string, string> = {
  'organizeSuccess': '整理成功', 'downloadAdded': '添加下载', 'subscribeAdded': '添加订阅', 'subscribeComplete': '订阅完成'
};
export const NOTICE_FIELDS: Record<string, string> = { 'title': '标题', 'text': '普通正文', 'rich_message': '富文本 HTML' };
export type NoticeRow = Record<string, Object>;
export type NoticeFields = Record<string, string>;

/** 拒绝不完整的配置及回执，不能从错误响应合成空模板。 */
export function checkNotice(ok: boolean): void {
  if (!ok) { throw new Error('通知数据无效'); }
}

/** 将动态响应限制为对象。 */
export function noticeRow(value: Object): NoticeRow {
  checkNotice(typeof value === 'object' && value !== null && !Array.isArray(value));
  return value as NoticeRow;
}

/** 严格读取文本，保留用户输入的全部空白。 */
function text(row: NoticeRow, key: string, optional: boolean = false): string {
  const value = row[key];
  if (optional && (value === undefined || value === null)) { return ''; }
  checkNotice(typeof value === 'string' && (optional || String(value).trim().length > 0));
  return String(value);
}

/** 按码位计数，补充平面字符只计一次。 */
export function noticeLength(value: string): number {
  let count = 0;
  for (let index = 0; index < value.length; index++) {
    if ((value.codePointAt(index) ?? 0) > 65535) { index++; }
    count++;
  }
  return count;
}

/** 独立复制三个可选字段，未设置和显式清空有不同语义。 */
export function noticeFields(raw: Object, except: string = ''): NoticeFields {
  const fields = noticeRow(raw);
  const result: NoticeFields = {};
  for (const key of Object.keys(fields)) {
    if (key === except) { continue; }
    checkNotice(Object.keys(NOTICE_FIELDS).includes(key) && typeof fields[key] === 'string');
    result[key] = String(fields[key]);
  }
  return result;
}

/** 字段长度在保存和预览前独立校验。 */
export function validNotice(fields: NoticeFields): boolean {
  return Object.keys(fields).every((key: string) => Object.keys(NOTICE_FIELDS).includes(key) &&
    typeof fields[key] === 'string' && noticeLength(fields[key]) <= 32768);
}

/** 比较模板内容时忽略对象键顺序。 */
export function sameFields(a: NoticeFields, b: NoticeFields): boolean {
  return Object.keys(a).length === Object.keys(b).length && Object.keys(a).every((key: string) => a[key] === b[key]);
}

/** 所有场景和所有字段均须与提交值一致。 */
function sameTemplates(a: NoticeRow, b: NoticeRow): boolean {
  return Object.keys(a).length === Object.keys(b).length && Object.keys(a).every((key: string) =>
    b[key] !== undefined && sameFields(noticeFields(a[key]), noticeFields(b[key])));
}

/** 记录选择器只持有公开投影。 */
export class NoticeRecord {
  readonly id: string;
  readonly label: string;
  readonly media: string;

  /** 保留服务端主键原文。 */
  constructor(raw: NoticeRow) {
    this.id = text(raw, 'id');
    this.label = text(raw, 'label');
    this.media = text(raw, 'media_type', true);
  }
}

/** 服务端分页与请求页匹配，拒绝重复主键。 */
export class NoticeOptions {
  readonly items: NoticeRecord[];
  readonly page: number;
  readonly hasNext: boolean;

  /** 不从当前页长度推断是否有下一页。 */
  constructor(raw: NoticeRow, page: number) {
    checkNotice(raw['page'] === page && raw['count'] === 20 && Array.isArray(raw['items']));
    this.page = page;
    this.items = (raw['items'] as Object[]).map((item: Object) => new NoticeRecord(noticeRow(item)));
    const total = raw['total'];
    checkNotice(typeof total === 'number' && Number.isSafeInteger(total) && Number(total) >= this.items.length &&
      this.items.length <= 20 && new Set(this.items.map((item: NoticeRecord) => item.id)).size === this.items.length);
    this.hasNext = page * 20 < Number(total);
  }
}

/** 一次读取绑定场景、默认值、所有覆盖值和修订号。 */
export class NoticeContext {
  readonly scene: string;
  readonly owner: number;
  readonly revision: string;
  readonly source: string;
  readonly variables: string[];
  readonly defaults: NoticeFields;
  readonly current: NoticeFields;
  readonly record: NoticeRecord | null;
  private readonly all: NoticeRow;

  /** 仅显式空配置允许初始化为空对象。 */
  constructor(scene: string, raw: NoticeRow, owner: number) {
    checkNotice(Object.keys(NOTICE_SCENES).includes(scene) && raw['template_type'] === scene);
    this.scene = scene;
    this.owner = owner;
    this.source = text(raw, 'source_label');
    this.defaults = noticeFields(raw['defaults']);
    checkNotice(validNotice(this.defaults) && Array.isArray(raw['variables']) &&
      (raw['variables'] as Object[]).every((value: Object) => typeof value === 'string'));
    this.variables = raw['variables'] as string[];
    const record = raw['default_record'];
    this.record = record === undefined || record === null ? null : new NoticeRecord(noticeRow(record));
    const config = noticeRow(raw['configuration']);
    this.revision = text(config, 'revision');
    this.all = config['value'] === null ? {} : noticeRow(config['value']);
    for (const key of Object.keys(this.all)) {
      checkNotice(Object.keys(NOTICE_SCENES).includes(key) && validNotice(noticeFields(this.all[key])));
    }
    this.current = this.all[scene] === undefined ? {} : noticeFields(this.all[scene]);
  }

  /** 替换当前场景，不携带记录和预览变量。 */
  updating(fields: NoticeFields): NoticeRow {
    checkNotice(validNotice(fields));
    const sent: NoticeRow = {};
    for (const key of Object.keys(this.all)) { sent[key] = this.all[key]; }
    sent[this.scene] = noticeFields(fields);
    return sent;
  }

  /** 同时核对回执与独立读取结果。 */
  confirm(sent: NoticeRow, receipt: NoticeRow, latest: NoticeContext): void {
    checkNotice(latest.owner === this.owner && latest.scene === this.scene && sameTemplates(sent, latest.all) &&
      receipt['previous_revision'] === this.revision && receipt['revision'] === latest.revision &&
      receipt['changed'] === (latest.revision !== this.revision) && (receipt['changed'] === true || sameTemplates(sent, this.all)) &&
      (receipt['values_redacted'] === true || (receipt['values_redacted'] === false && sameTemplates(sent, noticeRow(receipt['saved_value'])))));
  }
}

/** 覆盖值只接受精确范围内的标量和一维标量数组。 */
function scalar(value: Object): boolean {
  return value === null || typeof value === 'boolean' || typeof value === 'string' ||
    (typeof value === 'number' && Math.abs(Number(value)) < 9007199254740992);
}

/** 渲染与试发使用同一份可核对的输入快照。 */
export function noticeInput(scene: string, fields: NoticeFields, record: NoticeRecord | null, rich: boolean, overrides: string): string {
  checkNotice(Object.keys(NOTICE_SCENES).includes(scene) && validNotice(fields));
  const context: NoticeRow = {};
  if (record) { context['record_id'] = record.id; }
  if (overrides.trim().length) {
    const parsed = StorageJSON.parse(overrides);
    if (parsed === null) { throw new Error('变量格式错误'); }
    const values = noticeRow(parsed);
    for (const key of Object.keys(values)) {
      const value = values[key];
      checkNotice(Array.isArray(value) ? (value as Object[]).every((item: Object) => scalar(item)) : scalar(value));
    }
    if (Object.keys(values).length > 0) { context['overrides'] = values; }
  }
  checkNotice(Object.keys(context).length > 0);
  const body: NoticeRow = { 'template_type': scene, 'template': fields, 'channel': 'telegram',
    'format': rich ? 'rich' : 'plain', 'context': context };
  return StorageJSON.stringify(body);
}

/** 渲染结果只交给文本控件，不加载远端图片或执行 HTML。 */
export class NoticePreview {
  readonly valid: boolean;
  readonly errors: string[] = [];
  readonly lines: string[] = [];
  readonly html: string;
  readonly image: string;
  readonly variables: string;
  readonly chunks: string;

  /** 诊断、实际消息与有效标记必须一致。 */
  constructor(raw: NoticeRow) {
    checkNotice(typeof raw['valid'] === 'boolean' && typeof raw['empty'] === 'boolean' && Array.isArray(raw['errors']));
    this.valid = raw['valid'] === true;
    for (const item of raw['errors'] as Object[]) {
      const row = noticeRow(item);
      const field = text(row, 'field');
      checkNotice(Object.keys(NOTICE_FIELDS).includes(field));
      let label = NOTICE_FIELDS[field];
      for (const key of ['line', 'column']) {
        const n = row[key];
        if (n !== null && n !== undefined) {
          checkNotice(typeof n === 'number' && Number.isSafeInteger(n) && Number(n) > 0);
          label += ' ' + String(n) + (key === 'line' ? '行' : '列');
        }
      }
      this.errors.push(label + ' ' + text(row, 'message'));
    }
    const reason = text(raw, 'fallback_reason', true);
    if (reason.length > 0) { this.lines.push(reason); }
    const chunks = raw['encoded_chunks'] ?? [];
    checkNotice(Array.isArray(chunks));
    for (const chunk of chunks as Object[]) { noticeRow(chunk); }
    this.chunks = (chunks as Object[]).length > 0 ? StorageJSON.stringify(chunks) : '';
    const variables: NoticeRow = raw['variable_values'] === undefined ? {} : noticeRow(raw['variable_values']);
    this.variables = Object.keys(variables).length > 0 ? StorageJSON.stringify(variables) : '';
    if (!this.valid) { checkNotice(raw['message'] === undefined || raw['message'] === null); }
    const message: NoticeRow = this.valid ? noticeRow(raw['message']) : {};
    this.html = text(message, 'html', true);
    this.image = text(message, 'image', true);
    if (this.valid) {
      checkNotice(raw['empty'] === false && this.errors.length === 0);
      const plain = ['title', 'text', 'image'].some((key: string) => text(message, key, true).trim().length > 0);
      checkNotice(message['format'] === 'rich' ? this.html.trim().length > 0 :
        message['format'] === 'plain' && this.html.length === 0 && plain);
      for (const key of ['title', 'text', 'fallback_text']) {
        const value = text(message, key, true);
        if (value.trim().length > 0) { this.lines.push(value); }
      }
    }
  }
}
