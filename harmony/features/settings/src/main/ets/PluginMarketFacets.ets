/** 插件市场作者、标签与仓库三维筛选的纯数据逻辑。 */

/** 插件市场筛选逻辑所需的最小插件条目形状。 */
export interface PluginMarketFacetItem {
  pluginAuthor: string;
  pluginLabel?: string;
  repoUrl?: string;
}

/** 单个市场筛选项；key 用于精确匹配，label 仅用于展示。 */
export interface PluginMarketFacetOption {
  key: string;
  label: string;
}

/** 三个市场筛选维度的完整快照。 */
export interface PluginMarketFacetSnapshot {
  authors: PluginMarketFacetOption[];
  labels: PluginMarketFacetOption[];
  repositories: PluginMarketFacetOption[];
}

/** 当前三维筛选选择；同一维度为 OR，维度之间为 AND。 */
export interface PluginMarketFacetSelection {
  authors: string[];
  labels: string[];
  repositories: string[];
}

/** 对字符串数组去空、trim 并保持首次出现顺序。 */
function distinctCleanValues(values: string[]): string[] {
  const result: string[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < values.length; i += 1) {
    const value = values[i].trim();
    if (value.length > 0 && !seen.has(value)) {
      seen.add(value);
      result.push(value);
    }
  }
  return result;
}

/** 按英文逗号或中文逗号解析多人作者，保留人名内部空格。 */
export function parseHarmonyPluginAuthors(rawAuthor?: string): string[] {
  return distinctCleanValues((rawAuthor ?? '').split(/[,，]/));
}

/** 解析插件标签，兼容英文逗号、中文逗号及连续空白分隔。 */
export function parseHarmonyPluginLabels(rawLabel?: string): string[] {
  return distinctCleanValues((rawLabel ?? '').split(/[,，\s]+/));
}

/** 将仓库原始地址规范为筛选 key，去除首尾空白与多余尾斜线。 */
export function pluginMarketRepositoryKey(rawRepository?: string): string {
  return (rawRepository ?? '').trim().replace(/\/+$/, '');
}

/** 从仓库地址拆出不丢分支的可读路径。 */
function repositoryPathLabel(key: string): string {
  const withoutScheme = key.replace(/^[a-z][a-z0-9+.-]*:\/\//i, '');
  const slash = withoutScheme.indexOf('/');
  if (slash < 0) {
    return withoutScheme;
  }
  const host = withoutScheme.slice(0, slash).toLowerCase();
  const rawPath = withoutScheme.slice(slash + 1).split(/[?#]/)[0];
  const segments = rawPath.split('/').filter((segment: string) => segment.length > 0);
  if (segments.length === 0) {
    return host;
  }
  const last = segments.length - 1;
  segments[last] = segments[last].replace(/\.git$/i, '');
  const path = segments.join('/');
  if (host === 'github.com' || host === 'www.github.com' || host === 'raw.githubusercontent.com') {
    return path;
  }
  return `${host}/${path}`;
}

/** 为仓库筛选项生成可读标签，保留 owner/repo 后面的分支或路径。 */
export function pluginMarketRepositoryLabel(rawRepository: string): string {
  const key = pluginMarketRepositoryKey(rawRepository);
  if (key.length === 0) {
    return '';
  }
  if (key.toLowerCase().startsWith('local://')) {
    const localPath = key.slice('local://'.length).replace(/^\/+/, '');
    return localPath.length > 0 ? `本地插件 · ${localPath}` : '本地插件';
  }
  return repositoryPathLabel(key);
}

/** 按标签稳定排序，避免刷新时筛选菜单顺序跳动。 */
function sortFacetOptions(options: PluginMarketFacetOption[]): PluginMarketFacetOption[] {
  return options.sort((left: PluginMarketFacetOption, right: PluginMarketFacetOption) =>
    left.label.localeCompare(right.label));
}

/** 从完整市场快照生成作者筛选项；多人作者会分别成为可选作者。 */
export function pluginMarketAuthorOptions(items: PluginMarketFacetItem[]): PluginMarketFacetOption[] {
  const values: string[] = [];
  for (let i = 0; i < items.length; i += 1) {
    const authors = parseHarmonyPluginAuthors(items[i].pluginAuthor);
    for (let j = 0; j < authors.length; j += 1) {
      values.push(authors[j]);
    }
  }
  const unique = distinctCleanValues(values);
  return sortFacetOptions(unique.map((value: string): PluginMarketFacetOption => ({ key: value, label: value })));
}

/** 从完整市场快照生成标签筛选项。 */
export function pluginMarketLabelOptions(items: PluginMarketFacetItem[]): PluginMarketFacetOption[] {
  const values: string[] = [];
  for (let i = 0; i < items.length; i += 1) {
    const labels = parseHarmonyPluginLabels(items[i].pluginLabel);
    for (let j = 0; j < labels.length; j += 1) {
      values.push(labels[j]);
    }
  }
  const unique = distinctCleanValues(values);
  return sortFacetOptions(unique.map((value: string): PluginMarketFacetOption => ({ key: value, label: value })));
}

/** 从完整市场快照生成仓库筛选项，保留每个原始仓库 key。 */
export function pluginMarketRepositoryOptions(items: PluginMarketFacetItem[]): PluginMarketFacetOption[] {
  const keys: string[] = [];
  for (let i = 0; i < items.length; i += 1) {
    const key = pluginMarketRepositoryKey(items[i].repoUrl);
    if (key.length > 0 && keys.indexOf(key) < 0) {
      keys.push(key);
    }
  }
  const options = keys.map((key: string): PluginMarketFacetOption => ({
    key: key,
    label: pluginMarketRepositoryLabel(key)
  }));
  const labels = new Map<string, number>();
  for (let i = 0; i < options.length; i += 1) {
    labels.set(options[i].label, (labels.get(options[i].label) ?? 0) + 1);
  }
  for (let i = 0; i < options.length; i += 1) {
    if ((labels.get(options[i].label) ?? 0) > 1) {
      const source = options[i].key;
      options[i] = { key: options[i].key, label: `${options[i].label} · ${source}` };
    }
  }
  return sortFacetOptions(options);
}

/** 从完整市场快照一次生成作者、标签、仓库三维选项。 */
export function pluginMarketFacetSnapshot(items: PluginMarketFacetItem[]): PluginMarketFacetSnapshot {
  return {
    authors: pluginMarketAuthorOptions(items),
    labels: pluginMarketLabelOptions(items),
    repositories: pluginMarketRepositoryOptions(items)
  };
}

/** 按三维筛选执行作者/标签 OR、维度 AND；返回原数组元素和原顺序。 */
export function filterPluginMarketItems<T extends PluginMarketFacetItem>(
  items: T[],
  selection: PluginMarketFacetSelection
): T[] {
  const authors = new Set<string>(selection.authors);
  const labels = new Set<string>(selection.labels);
  const repositories = new Set<string>(selection.repositories.map((value: string) => pluginMarketRepositoryKey(value)));
  return items.filter((item: T): boolean => {
    const authorMatch = authors.size === 0 || parseHarmonyPluginAuthors(item.pluginAuthor)
      .some((value: string) => authors.has(value));
    const labelMatch = labels.size === 0 || parseHarmonyPluginLabels(item.pluginLabel)
      .some((value: string) => labels.has(value));
    const repositoryMatch = repositories.size === 0 || repositories.has(pluginMarketRepositoryKey(item.repoUrl));
    return authorMatch && labelMatch && repositoryMatch;
  });
}

/** 刷新市场后只保留仍存在于完整快照中的选择值。 */
export function prunePluginMarketFacetSelection(
  selection: PluginMarketFacetSelection,
  snapshot: PluginMarketFacetSnapshot
): PluginMarketFacetSelection {
  const authors = new Set<string>(snapshot.authors.map((option: PluginMarketFacetOption) => option.key));
  const labels = new Set<string>(snapshot.labels.map((option: PluginMarketFacetOption) => option.key));
  const repositories = new Set<string>(snapshot.repositories.map((option: PluginMarketFacetOption) => option.key));
  return {
    authors: selection.authors.filter((value: string) => authors.has(value)),
    labels: selection.labels.filter((value: string) => labels.has(value)),
    repositories: selection.repositories.map((value: string) => pluginMarketRepositoryKey(value))
      .filter((value: string) => repositories.has(value))
  };
}

/** 统计当前已选择的筛选值数量。 */
export function pluginMarketFacetSelectionCount(selection: PluginMarketFacetSelection): number {
  return selection.authors.length + selection.labels.length + selection.repositories.length;
}
