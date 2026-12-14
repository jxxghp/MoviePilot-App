/** 整理配置只保留模板、来源与空目录清理开关，按当前管理员会话隔离。 */
export class DirectoryPolicy {
  static readonly cleanup: string = 'MountedLocalDiskDeleteEmptyDirs';
  static readonly source: string = 'SCRAP_SOURCE';
  static readonly music: string = 'MUSIC_RENAME_FORMAT';
  static readonly templates: string[] = ['MOVIE_RENAME_FORMAT', 'TV_RENAME_FORMAT', 'MUSIC_RENAME_FORMAT'];
  readonly owner: number;
  readonly initial: Record<string, string> = {};
  readonly sources: Record<string, string>;

  /** 严格区分缺项、非法类型和明确使用默认值的清理开关。 */
  constructor(owner: number, env: Record<string, Object>, cleanup: Object | null, sources: Record<string, string>) {
    this.owner = owner;
    this.sources = sources;
    if (cleanup !== null && typeof cleanup !== 'boolean') { throw new Error('清理设置格式错误'); }
    this.initial[DirectoryPolicy.cleanup] = String(cleanup ?? true);
    for (const key of DirectoryPolicy.templates.concat([DirectoryPolicy.source])) {
      if (env[key] === undefined) { continue; }
      if (typeof env[key] !== 'string') { throw new Error('整理配置格式无效'); }
      this.initial[key] = String(env[key]);
    }
    if (Object.keys(this.initial).length === 1) { throw new Error('缺少整理设置'); }
  }

  /** 仅重置用户明确清空且当前可见的模板。 */
  resets(draft: Record<string, string>, music: boolean): string[] {
    return DirectoryPolicy.templates.filter((key: string) => (music || key !== DirectoryPolicy.music) &&
      this.initial[key] !== undefined && draft[key] !== this.initial[key] && draft[key]?.trim() === '');
  }

  /** 提交与回读共用差量算法，同字段并发修改不覆盖，部分成功后不重复写。 */
  changes(draft: Record<string, string>, latest: DirectoryPolicy, defaults: Record<string, string>, music: boolean): Record<string, Object | null> {
    const changes: Record<string, Object | null> = {};
    if (this.owner !== latest.owner || Object.keys(draft).length !== Object.keys(this.initial).length) {
      throw new Error('整理草稿已失效');
    }
    for (const key of Object.keys(this.initial)) {
      if (draft[key] === undefined) { throw new Error('整理草稿缺项'); }
      if (this.initial[key] === draft[key] || (!music && key === DirectoryPolicy.music)) { continue; }
      let value = draft[key].trim();
      let encoded: Object | null = value;
      if (key === DirectoryPolicy.cleanup) {
        if (value !== 'true' && value !== 'false') { throw new Error('无效开关'); }
        encoded = value === 'true';
      } else if (key === DirectoryPolicy.source) {
        if (!Object.keys(latest.sources).includes(value)) { throw new Error('刮削来源不可用'); }
      } else if (!value) {
        value = defaults[key];
        if (!value) { throw new Error('无法取得默认模板'); }
        encoded = null;
      }
      if (value === latest.initial[key]) { continue; }
      if (this.initial[key] !== latest.initial[key]) { throw new Error('同一选项已被修改'); }
      changes[key] = encoded;
    }
    return changes;
  }
}
