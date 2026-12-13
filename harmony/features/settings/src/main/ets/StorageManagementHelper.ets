import {
  MpAdminStorageConfig,
  MpStorageCatalogOption,
  MpStorageInstancePayload,
  adminStorageReference
} from '@moviepilot/core_rust_bridge';

/** 内置 7 类存储目录兜底（对应 `/api/v1/storage/catalog` 默认目录）。 */
export const STORAGE_CATALOG_FALLBACK: MpStorageCatalogOption[] = [
  { type: 'local', name: '本地', nameI18n: '本地存储', icon: 'mdi-folder-multiple-outline', remote: false },
  { type: 'alipan', name: '阿里云盘', nameI18n: '阿里云盘', icon: 'mdi-cloud-outline', remote: true },
  { type: 'u115', name: '115网盘', nameI18n: '115网盘', icon: 'mdi-cloud-outline', remote: true },
  { type: 'rclone', name: 'RClone', nameI18n: 'RClone', icon: 'mdi-server-network-outline', remote: true },
  { type: 'alist', name: 'OpenList', nameI18n: 'OpenList', icon: 'mdi-server-network-outline', remote: true },
  { type: 'alistgo', name: 'AList', nameI18n: 'AList', icon: 'mdi-server-network-outline', remote: true },
  { type: 'smb', name: 'SMB网络共享', nameI18n: 'SMB网络共享', icon: 'mdi-folder-network-outline', remote: true }
];

/** 解析存储提供方类型的中文显示名称。 */
export function storageTypeDisplayName(storageType: string, catalog?: MpStorageCatalogOption[]): string {
  const key = (storageType ?? '').trim();
  if (key === 'local') { return '本地存储'; }
  if (key === 'alipan') { return '阿里云盘'; }
  if (key === 'u115') { return '115网盘'; }
  if (key === 'rclone') { return 'RClone'; }
  if (key === 'alist') { return 'OpenList'; }
  if (key === 'alistgo') { return 'AList'; }
  if (key === 'smb') { return 'SMB网络共享'; }
  if (catalog) {
    for (let i = 0; i < catalog.length; i++) {
      if (catalog[i].type === key) {
        return catalog[i].nameI18n || catalog[i].name || key;
      }
    }
  }
  return key.length > 0 ? key : '自定义存储';
}

/** 过滤可新增的存储类型目录：已有 `local` 实例时隐藏本地存储。 */
export function availableStorageCatalogForAdd(
  catalog: MpStorageCatalogOption[],
  existing: MpAdminStorageConfig[]
): MpStorageCatalogOption[] {
  const source = catalog.length > 0 ? catalog : STORAGE_CATALOG_FALLBACK;
  const hasLocal = existing.some((item: MpAdminStorageConfig) => item.type === 'local' || item.id === 'local');
  return source.filter((opt: MpStorageCatalogOption) => !(hasLocal && opt.type === 'local'));
}

/** 生成不与已有存储重名的默认名称（`<base>`、`<base> 2`、`<base> 3`...）。 */
export function generateUniqueStorageName(baseName: string, existing: MpAdminStorageConfig[]): string {
  const cleanBase = baseName.trim().length > 0 ? baseName.trim() : '存储';
  const used = new Set<string>();
  for (let i = 0; i < existing.length; i++) {
    used.add(existing[i].name.trim().toLowerCase());
  }
  if (!used.has(cleanBase.toLowerCase())) {
    return cleanBase;
  }
  let seq = 2;
  while (used.has(`${cleanBase} ${seq}`.toLowerCase())) {
    seq += 1;
  }
  return `${cleanBase} ${seq}`;
}

/** 生成不重复的自定义存储默认类型标识（`custom1`、`custom2`...）。 */
export function generateNextCustomStorageType(existing: MpAdminStorageConfig[]): string {
  const used = new Set<string>();
  for (let i = 0; i < existing.length; i++) {
    used.add(existing[i].type.trim().toLowerCase());
  }
  let seq = 1;
  while (used.has(`custom${seq}`)) {
    seq += 1;
  }
  return `custom${seq}`;
}

/** 生成符合后端 `StorageInstanceSettings` 长度与唯一性约束的存储实例 ID。 */
export function generateStorageInstanceId(storageType: string, existing: MpAdminStorageConfig[]): string {
  if (storageType === 'local') {
    return 'local';
  }
  const used = new Set<string>();
  for (let i = 0; i < existing.length; i++) {
    used.add(adminStorageReference(existing[i]));
  }
  const hex = '0123456789abcdef';
  for (let attempt = 0; attempt < 32; attempt++) {
    let raw = '';
    for (let i = 0; i < 16; i++) {
      const idx = Math.floor(Math.random() * 16);
      raw += hex.charAt(idx);
    }
    const candidate = `storage-${raw}`;
    if (!used.has(candidate)) {
      return candidate;
    }
  }
  return `storage-${Date.now().toString(16)}`;
}

/** 将管理员存储列表转换为 `/api/v1/storage/instances` 载荷（严禁包含 `config`）。 */
export function buildStorageInstancesPayload(items: MpAdminStorageConfig[]): MpStorageInstancePayload[] {
  const out: MpStorageInstancePayload[] = [];
  for (let i = 0; i < items.length; i++) {
    out.push({
      id: adminStorageReference(items[i]),
      type: items[i].type,
      name: items[i].name
    });
  }
  return out;
}

/** 按步长调整存储列表顺序并返回新数组。 */
export function reorderStorageItems(
  items: MpAdminStorageConfig[],
  index: number,
  delta: number
): MpAdminStorageConfig[] {
  const target = index + delta;
  if (index < 0 || index >= items.length || target < 0 || target >= items.length || index === target) {
    return items.slice();
  }
  const next = items.slice();
  const moved = next[index];
  next[index] = next[target];
  next[target] = moved;
  return next;
}

/** 复制现有存储配置字典，确保未知键与插件扩展键原样保留。 */
export function cloneStorageConfigMap(source: Record<string, Object>): Record<string, Object> {
  const out: Record<string, Object> = {};
  const keys = Object.keys(source);
  for (let i = 0; i < keys.length; i++) {
    out[keys[i]] = source[keys[i]];
  }
  return out;
}

/** 读取配置字典中的字符串字段值。 */
export function readConfigString(config: Record<string, Object>, key: string, fallback: string = ''): string {
  const value = config[key];
  if (value === undefined || value === null) { return fallback; }
  return String(value);
}

/** 读取配置字典中的字符串数组字段值（如 SMB `shares`）。 */
export function readConfigStringList(config: Record<string, Object>, key: string): string[] | null {
  const value = config[key];
  if (!Array.isArray(value)) { return null; }
  const arr = value as Object[];
  const out: string[] = [];
  for (let i = 0; i < arr.length; i++) {
    if (typeof arr[i] === 'string') { out.push(arr[i] as string); }
  }
  return out;
}

/** 计算 RClone 默认配置文件路径（对标 Web `RcloneConfigDialog.vue`）。 */
export function defaultRcloneFilepath(storageRef: string): string {
  const cleanRef = storageRef.trim().length > 0 ? storageRef.trim() : 'rclone';
  const fileBase = cleanRef === 'rclone' ? 'rclone' : cleanRef;
  return `/moviepilot/.config/rclone/${fileBase}.conf`;
}

/** 构造 RClone 配置保存字典，合并编辑字段并保留未知键。 */
export function buildRcloneConfigPayload(
  baseConfig: Record<string, Object>,
  filepath: string,
  content: string
): Record<string, Object> {
  const next = cloneStorageConfigMap(baseConfig);
  next['filepath'] = filepath.trim();
  next['content'] = content;
  return next;
}

/** 识别 OpenList / AList 当前登录模式（`token` | `username` | `guest`）。 */
export function detectAlistLoginMode(config: Record<string, Object>): string {
  if (readConfigString(config, 'token').trim().length > 0) {
    return 'token';
  }
  if (readConfigString(config, 'username').trim().length > 0) {
    return 'username';
  }
  return 'guest';
}

/** 复制现有存储配置字典并排除指定互斥键（符合 ArkTS 无 `delete` 约束，且保留未知扩展键）。 */
export function cloneStorageConfigMapExcluding(
  source: Record<string, Object>,
  excludedKeys: string[]
): Record<string, Object> {
  const out: Record<string, Object> = {};
  const keys = Object.keys(source);
  for (let i = 0; i < keys.length; i++) {
    if (!excludedKeys.includes(keys[i])) {
      out[keys[i]] = source[keys[i]];
    }
  }
  return out;
}

/** 构造 OpenList / AList 配置保存字典，按登录模式清理互斥凭据并保留未知键。 */
export function buildAlistConfigPayload(
  baseConfig: Record<string, Object>,
  url: string,
  loginMode: string,
  username: string,
  password: string,
  token: string
): Record<string, Object> {
  if (loginMode === 'token') {
    const next = cloneStorageConfigMapExcluding(baseConfig, ['username', 'password']);
    next['url'] = url.trim();
    next['token'] = token.trim();
    return next;
  }
  if (loginMode === 'username') {
    const next = cloneStorageConfigMapExcluding(baseConfig, ['token']);
    next['url'] = url.trim();
    next['username'] = username.trim();
    next['password'] = password;
    return next;
  }
  const next = cloneStorageConfigMapExcluding(baseConfig, ['token', 'username', 'password']);
  next['url'] = url.trim();
  return next;
}

/** 解析多行 SMB 共享目录名列表（去除首尾空白并过滤空行）。 */
export function parseSmbShareNames(sharesText: string): string[] {
  const lines = sharesText.split(/\r?\n/);
  const out: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (trimmed.length > 0) {
      out.push(trimmed);
    }
  }
  return out;
}

/** 校验 SMB 多共享目录列表（非空、非法字符与大小写不敏感去重校验）。 */
export function validateSmbShares(multiShare: boolean, sharesText: string): string {
  if (!multiShare) {
    return '';
  }
  const names = parseSmbShareNames(sharesText);
  if (names.length === 0) {
    return '请至少填写一个共享名称（每行一个）';
  }
  const seen = new Set<string>();
  for (let i = 0; i < names.length; i++) {
    const name = names[i];
    if (name === '.' || name === '..' || /[/\\:]/.test(name) || name.includes('\u0000')) {
      return `共享名称「${name}」包含非法路径字符`;
    }
    const lower = name.toLowerCase();
    if (seen.has(lower)) {
      return `共享名称「${name}」重复，请去重后保存`;
    }
    seen.add(lower);
  }
  return '';
}

/** 构造 SMB 配置保存字典，按单/多共享模式清理互斥字段并保留未知键。 */
export function buildSmbConfigPayload(
  baseConfig: Record<string, Object>,
  host: string,
  port: string,
  multiShare: boolean,
  share: string,
  sharesText: string,
  username: string,
  password: string,
  domain: string
): Record<string, Object> {
  const excluded: string[] = [];
  const trimmedPort = port.trim();
  if (trimmedPort.length === 0) { excluded.push('port'); }
  excluded.push(multiShare ? 'share' : 'shares');
  const trimmedDomain = domain.trim();
  if (trimmedDomain.length === 0) { excluded.push('domain'); }
  const next = cloneStorageConfigMapExcluding(baseConfig, excluded);
  next['host'] = host.trim();
  if (trimmedPort.length > 0) {
    const portNum = Number(trimmedPort);
    next['port'] = Number.isFinite(portNum) && portNum > 0 ? Math.round(portNum) : trimmedPort;
  }
  if (multiShare) {
    next['shares'] = parseSmbShareNames(sharesText);
  } else {
    next['share'] = share.trim();
  }
  next['username'] = username.trim();
  next['password'] = password;
  if (trimmedDomain.length > 0) {
    next['domain'] = trimmedDomain;
  }
  return next;
}
