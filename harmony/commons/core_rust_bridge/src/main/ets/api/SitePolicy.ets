import { siteFields, siteHours, siteMinutes, siteBrowser } from './SiteFormOptions';

/** 只提取站点设置需要的字段，保留未知选项并隔离原始快照。 */
export class SitePolicy {
  readonly owner: number;
  readonly initial: Record<string, string> = {};

  /** 只有可空项允许显式空值，缺字段时禁止保存。 */
  constructor(owner: number, env: Record<string, Object>) {
    this.owner = owner;
    for (const field of siteFields) {
      const key = field[0];
      const kind = field[2];
      const value = env[key];
      if (kind === 'toggle') {
        if (key === 'COOKIECLOUD_ENABLE_LOCAL' && value === null) { this.initial[key] = 'false'; continue; }
        if (typeof value !== 'boolean') { throw new Error('站点开关异常'); }
      } else if (kind === 'hours' || kind === 'minutes' || kind === 'pages') {
        if (kind === 'minutes' && value === null) { this.initial[key] = '0'; continue; }
        if (typeof value !== 'number' || !Number.isInteger(value) || value > 2147483647 || value < (kind === 'pages' ? 1 : 0)) {
          throw new Error('站点数字异常');
        }
      } else if (value !== null && typeof value !== 'string') { throw new Error('站点配置缺失'); }
      this.initial[key] = value === null ? '' : String(value);
    }
  }

  /** 查询可选间隔和浏览器类型，保留自定义原值供恢复。 */
  choices(key: string, kind: string): string[][] {
    const choices = SitePolicy.options(kind).slice();
    const original = this.initial[key];
    if (choices.length && !choices.some((row: string[]) => row[0] === original)) {
      choices.push([original, original || '默认']);
    }
    return choices;
  }

  /** 间隔单位与 Web 保持一致。 */
  private static options(kind: string): string[][] {
    if (kind === 'hours') { return siteHours; }
    if (kind === 'minutes') { return siteMinutes; }
    if (kind === 'browser') { return siteBrowser; }
    return [];
  }

  /** 未满足服务联动条件的字段保留旧值。 */
  static visible(key: string, draft: Record<string, string>): boolean {
    if (key === 'COOKIECLOUD_HOST') { return draft['COOKIECLOUD_ENABLE_LOCAL'] !== 'true'; }
    if (key === 'FLARESOLVERR_URL') { return draft['BROWSER_EMULATION'] === 'flaresolverr'; }
    return true;
  }

  /** 仅接受正整数页数。 */
  static validPages(value: string): boolean {
    return /^[0-9]+$/.test(value) && Number(value) > 0 && Number(value) <= 2147483647;
  }

  /** 用最新状态跳过已成功项，发现其他端修改同一项时中止整次提交。 */
  patch(draft: Record<string, string>, latest: SitePolicy): Record<string, Object> {
    if (latest.owner !== this.owner || Object.keys(draft).length !== siteFields.length) { throw new Error('无效设置'); }
    const result: Record<string, Object> = {};
    for (const field of siteFields) {
      const key = field[0];
      const kind = field[2];
      const value = draft[key];
      if (typeof value !== 'string') { throw new Error('站点设置缺失'); }
      if (value === this.initial[key] || value === latest.initial[key] || !SitePolicy.visible(key, draft)) { continue; }
      if (this.initial[key] !== latest.initial[key]) { throw new Error('站点设置已变化，请重新打开'); }
      const options = SitePolicy.options(kind);
      if (options.length && !options.some((row: string[]) => row[0] === value)) { throw new Error('无效选项'); }
      if (kind === 'toggle') {
        if (value !== 'true' && value !== 'false') { throw new Error('无效开关'); }
        result[key] = value === 'true';
      } else if (kind === 'hours' || kind === 'minutes' || kind === 'pages') {
        if (kind === 'pages' && !SitePolicy.validPages(value)) { throw new Error('无效页数'); }
        result[key] = Number(value);
      } else { result[key] = value; }
    }
    return result;
  }
}
