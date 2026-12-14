/** 刮削表单的一项元数据，策略代码与中文选项按同一顺序排列。 */
export class ScrapingField {
  readonly group: string;
  readonly key: string;
  readonly title: string;
  readonly initial: string;
  readonly options: string[];
  readonly labels: string[];

  /** 从共享目录创建各媒体类型的可选操作。 */
  constructor(group: string, key: string, title: string, initial: string, options: string[], labels: string[]) {
    this.group = group;
    this.key = key;
    this.title = title;
    this.initial = initial;
    this.options = options;
    this.labels = labels;
  }

  /** 音乐关闭后隐藏相关字段，同时排除其写入。 */
  visible(music: boolean): boolean {
    return music || !this.key.startsWith('music_');
  }

  /** 兼容原布尔值和旧覆盖名称，仅省略的键使用默认策略。 */
  decode(raw: Object | undefined): string {
    if (raw === undefined) { return this.initial; }
    if (typeof raw === 'boolean') { return raw ? 'missingOnly' : 'skip'; }
    if (raw === 'always') { return 'overwrite'; }
    if (typeof raw === 'string' && this.options.includes(raw)) { return raw; }
    throw new Error('刮削策略值无效');
  }
}
