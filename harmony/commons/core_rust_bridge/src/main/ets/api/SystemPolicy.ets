import { SystemField } from './SystemField';
import { systemFields } from './SystemForm';

/** 保存受控配置的基线，目录以外的模块原样保留。 */
export class SystemPolicy {
  readonly owner: number;
  readonly initial: Record<string, string> = {};
  readonly fields: SystemField[] = [];
  private modules: Record<string, Object> = {};

  /** 校验管理员环境快照和同一实例的可编辑模块目录。 */
  constructor(owner: number, env: Record<string, Object>, catalog: Object[]) {
    this.owner = owner;
    for (const name of ['VERSION', 'DB_TYPE', 'TZ']) {
      if (typeof env[name] === 'string') { this.initial[name] = String(env[name]); }
    }
    if (!this.initial['VERSION']?.trim()) { throw new Error('缺少后端版本'); }
    for (const field of systemFields) {
      if (env[field.key] === undefined) { continue; }
      this.initial[field.key] = field.decode(env[field.key]);
      this.fields.push(field);
    }
    if (!this.fields.length) { throw new Error('未读取到高级设置'); }
    const raw = env['MODULE_ENABLE'];
    if (raw === undefined) { return; }
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) { throw new Error('模块配置异常'); }
    this.modules = raw as Record<string, Object>;
    for (const row of catalog) {
      const obj = row as Record<string, Object>;
      const id = obj['id'];
      const key = 'module:' + String(id);
      const name = obj['name'];
      const flag = obj['enabled'];
      if (typeof id !== 'string' || !id.trim() || typeof name !== 'string' || typeof flag !== 'boolean' ||
        this.initial[key] !== undefined || (this.modules[id] !== undefined && this.modules[id] !== flag)) {
        throw new Error('模块目录已变化');
      }
      this.fields.push(new SystemField('内置模块', key, name, 'toggle', 0, 1, [], [], [], []));
      this.initial[key] = String(flag);
    }
  }

  /** 新快照中已生效的值不重试，其他端修改同一个字段或联动条件时拒绝覆盖。 */
  patch(draft: Record<string, string>, latest: SystemPolicy, search: boolean): Record<string, Object | null> {
    if (this.owner !== latest.owner || Object.keys(draft).length !== Object.keys(this.initial).length) {
      throw new Error('草稿不匹配');
    }
    const result: Record<string, Object | null> = {};
    const modules: Record<string, Object> = {};
    for (const id of Object.keys(latest.modules)) { modules[id] = latest.modules[id]; }
    for (const field of this.fields) {
      const key = field.key;
      const value = draft[key];
      if (typeof value !== 'string') { throw new Error('缺少配置'); }
      if (value === this.initial[key] || !field.visible(draft, search)) { continue; }
      const encoded = field.encode(value);
      if (latest.initial[key] === field.decode(encoded)) { continue; }
      if (latest.initial[key] !== this.initial[key] || field.parents.some((parent: string) =>
        latest.initial[parent] !== this.initial[parent] && latest.initial[parent] !== draft[parent])) {
        throw new Error('配置已变化，请重新打开');
      }
      if (key.startsWith('module:')) {
        modules[key.slice(7)] = encoded as boolean;
        result['MODULE_ENABLE'] = modules;
      } else { result[key] = encoded; }
    }
    return result;
  }
}
