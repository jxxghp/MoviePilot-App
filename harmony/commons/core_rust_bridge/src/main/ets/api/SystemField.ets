/** 原生高级设置控件，只描述类型、范围、选项和依赖关系。 */
export class SystemField {
  readonly group: string;
  readonly key: string;
  readonly title: string;
  readonly kind: string;
  readonly minimum: number;
  readonly maximum: number;
  readonly options: string[];
  readonly labels: string[];
  readonly parents: string[];
  readonly expected: string[];

  /** 从共享表单或服务端模块目录初始化。 */
  constructor(group: string, key: string, title: string, kind: string, minimum: number, maximum: number,
    options: string[], labels: string[], parents: string[], expected: string[]) {
    this.group = group;
    this.key = key;
    this.title = title;
    this.kind = kind;
    this.minimum = minimum;
    this.maximum = maximum;
    this.options = options;
    this.labels = labels;
    this.parents = parents;
    this.expected = expected;
  }

  /** 系统检查和高级设置使用同一批后端模块 ID，与显示语言无关。 */
  static isResourceModule(id: string): boolean {
    return ['indexermodule', 'subtitlemodule', 'filtermodule', 'qbittorrentmodule', 'rtorrentmodule',
      'transmissionmodule'].includes(id.trim().toLowerCase());
  }

  /** 控件与提交共用依赖条件，隐藏值留在草稿中。 */
  visible(draft: Record<string, string>, search: boolean): boolean {
    if (!search && (['AUTO_UPDATE_RESOURCE', 'DATA_CLEANUP_DOWNLOAD_HISTORY_DAYS', 'DATA_CLEANUP_SITE_USERDATA_DAYS',
      'DATA_CLEANUP_DOWNLOAD_FAILURE_DAYS', 'MUSIC_SITE_ACCESS_ENABLE'].includes(this.key) ||
      (this.key.startsWith('module:') && SystemField.isResourceModule(this.key.slice(7))))) { return false; }
    return draft[this.key] !== undefined &&
      this.parents.every((key: string, index: number) => draft[key] === this.expected[index]);
  }

  /** 不以默认值替代错误类型，兼容旧更新模式、旧布尔字符串与思考强度别名。 */
  decode(value: Object | null): string {
    if (value === null && ['secret', 'optional', 'decimal'].includes(this.kind)) {
      return this.key === 'LLM_THINKING_LEVEL' ? 'off' : '';
    }
    if (this.kind === 'toggle') {
      if (typeof value === 'boolean' || value === 'true' || value === 'false') { return String(value); }
      if (value === '1' || value === '0') { return String(value === '1'); }
      if (this.key === 'MOVIEPILOT_AUTO_UPDATE' && (value === 'dev' || value === 'release')) { return 'true'; }
    } else if (this.kind === 'integer') {
      if ((typeof value === 'number' || (typeof value === 'string' && /^-?[0-9]+$/.test(value))) &&
        Number.isInteger(Number(value)) && Number(value) <= 2147483647 && Number(value) >= -2147483648) {
        return String(Number(value));
      }
    } else if (this.kind === 'decimal') {
      if (typeof value === 'number' && Number.isFinite(value)) { return String(value); }
    } else if (this.kind === 'list') {
      if (Array.isArray(value) && (value as Object[]).every((item: Object) => typeof item === 'string')) {
        return (value as string[]).join(',');
      }
    } else if (typeof value === 'string') {
      if (this.key === 'LLM_THINKING_LEVEL') { return SystemField.normalizeThinkingLevel(value); }
      return value;
    }
    throw new Error('配置类型不正确');
  }

  /** 将历史思考等级别名统一为当前配置值（对齐 Web `normalizeThinkingLevelValue`）。 */
  private static normalizeThinkingLevel(raw: string): string {
    const normalized = raw.trim().toLowerCase();
    if (normalized === '' || normalized === 'none' || normalized === 'disabled' || normalized === 'disable') {
      return 'off';
    }
    if (normalized === 'enabled' || normalized === 'enable' || normalized === 'default' || normalized === 'dynamic') {
      return 'auto';
    }
    return normalized;
  }

  /** 显式区分空值、空列表与零，保留合法的选项值。 */
  encode(value: string): Object | null {
    if (this.options.length > 0 && !this.options.includes(value)) { throw new Error('无效选项'); }
    if (this.kind === 'toggle') {
      if (value !== 'true' && value !== 'false') { throw new Error('无效开关'); }
      return value === 'true';
    }
    if (this.kind === 'integer') {
      if (!/^[0-9]+$/.test(value) || Number(value) < this.minimum || Number(value) > this.maximum) {
        throw new Error('无效整数');
      }
      return Number(value);
    }
    if ((this.kind === 'decimal' || this.kind === 'optional') && !value.length &&
      !['CUSTOMIZE_WALLPAPER_API_URL', 'WALLPAPER_IMAGE_URL'].includes(this.key)) { return null; }
    if (this.kind === 'decimal') {
      if (!/^[0-9]+(\.[0-9]+)?$/.test(value) || Number(value) > 2) { throw new Error('温度超出范围'); }
      return Number(value);
    }
    if (this.kind === 'list') {
      const items: string[] = !value.length ? [] : value.split(',').map((part: string) => part.trim());
      if (items.includes('') || new Set<string>(items).size !== items.length) { throw new Error('无效列表'); }
      return items;
    }
    if ((this.key === 'API_TOKEN' && value.trim().length < 16) ||
      (['TMDB_API_DOMAIN', 'TMDB_IMAGE_DOMAIN', 'TMDB_API_KEY', 'ACOUSTID_API_KEY', 'CUSTOMIZE_WALLPAPER_API_URL',
        'WALLPAPER_IMAGE_URL', 'LOG_FILE_FORMAT'].includes(this.key) && !value.trim())) { throw new Error('请检查必填项'); }
    return value;
  }
}
