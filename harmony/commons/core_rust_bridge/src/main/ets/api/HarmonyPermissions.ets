/** 鸿蒙端权限分类；分类值必须与共享 Rust / iOS / Android 合同保持一致。 */
export type HarmonyPermissionCategory = 'discovery' | 'search' | 'subscribe' | 'manage' | 'library' | 'agent' | 'admin';

/** 权限读取生命周期；未完成解析时不得把页面默认值当成授权。 */
export type HarmonyPermissionStatus = 'unknown' | 'loading' | 'resolved' | 'error';

/** 已由共享内核规整的权限快照，只保存非敏感授权布尔值。 */
export interface HarmonyPermissionsSnapshot {
  discovery: boolean;
  search: boolean;
  subscribe: boolean;
  manage: boolean;
  library: boolean;
  agent: boolean;
  admin: boolean;
  features: Record<string, boolean>;
}

/** 当前用户权限及其来源状态；错误状态不携带可用授权快照。 */
export interface HarmonyPermissionState {
  status: HarmonyPermissionStatus;
  permissions?: HarmonyPermissionsSnapshot;
  message?: string;
}

/** 页面或动作声明的权限要求；功能项在分类允许后再检查明确的 false 收窄。 */
export interface HarmonyPermissionRequirement {
  category?: HarmonyPermissionCategory;
  feature?: string;
}

const HARMONY_PERMISSION_CATEGORIES: HarmonyPermissionCategory[] =
  ['discovery', 'search', 'subscribe', 'manage', 'library', 'agent', 'admin'];

/** 创建尚未从服务端用户响应解析的权限状态。 */
export function harmonyPermissionsUnknown(): HarmonyPermissionState {
  return { status: 'unknown' };
}

/** 创建正在等待当前用户响应的权限状态。 */
export function harmonyPermissionsLoading(): HarmonyPermissionState {
  return { status: 'loading' };
}

/** 严格读取共享 Rust 输出，拒绝损坏 JSON、缺失分类和非布尔值。 */
export function parseHarmonyPermissions(
  normalizedJson: string,
  isSuperuser: boolean,
  responseValid: boolean = true
): HarmonyPermissionState {
  if (!responseValid) {
    return { status: 'error', message: '当前用户权限读取失败，请重试。' };
  }
  const raw = normalizedJson.trim();
  if (raw.length === 0) {
    return { status: 'error', message: '服务器未返回可验证的用户权限。' };
  }
  let parsed: Object;
  try {
    const candidate: Object = JSON.parse(raw) as Object;
    if (candidate === null || typeof candidate !== 'object' || Array.isArray(candidate)) {
      return { status: 'error', message: '服务器返回的用户权限格式无效。' };
    }
    parsed = candidate;
  } catch {
    return { status: 'error', message: '服务器返回的用户权限格式无效。' };
  }

  // 超级管理员只能由已验证的服务端身份授予；权限 JSON 不能反向提权。
  if (isSuperuser) {
    return {
      status: 'resolved',
      permissions: { discovery: true, search: true, subscribe: true, manage: true, library: true, agent: true, admin: true, features: {} }
    };
  }

  const record = parsed as Record<string, Object>;
  const values: Record<string, boolean> = {};
  for (const category of HARMONY_PERMISSION_CATEGORIES) {
    const value: Object = record[category];
    // 共享 Rust 合同允许缺省分类使用历史默认；存在但类型错误时严格拒绝。
    if (value === undefined || value === null) {
      values[category] = record['library'] === undefined &&
        (category === 'discovery' || category === 'search' || category === 'subscribe');
    } else if (typeof value === 'boolean') {
      values[category] = value as boolean;
    } else {
      return { status: 'error', message: '服务器返回的用户权限格式无效。' };
    }
  }
  // 普通用户的管理员权限只由服务端 is_superuser 决定，不能由 permissions.admin 提供。
  values['admin'] = false;
  const featureValues: Record<string, boolean> = {};
  const featureRaw: Object = record['features'];
  if (featureRaw !== undefined && featureRaw !== null) {
    if (typeof featureRaw !== 'object' || Array.isArray(featureRaw)) {
      return { status: 'error', message: '服务器返回的用户功能权限格式无效。' };
    }
    const featureRecord = featureRaw as Record<string, Object>;
    for (const key of Object.keys(featureRecord)) {
      if (typeof featureRecord[key] === 'boolean') {
        featureValues[key] = featureRecord[key] as boolean;
      }
    }
  }
  return {
    status: 'resolved',
    permissions: {
      discovery: values['discovery'],
      search: values['search'],
      subscribe: values['subscribe'],
      manage: values['manage'],
      library: values['library'],
      agent: values['agent'],
      admin: false,
      features: featureValues
    }
  };
}

/** 判断一个分类与可选功能项是否同时得到授权；未知或错误状态一律拒绝。 */
export function harmonyPermissionAllows(
  state: HarmonyPermissionState,
  requirement?: HarmonyPermissionRequirement
): boolean {
  if (!requirement) {
    return state.status === 'resolved';
  }
  if (state.status !== 'resolved' || !state.permissions) {
    return false;
  }
  const permission = state.permissions;
  if (requirement.category) {
    let categoryAllowed = false;
    switch (requirement.category) {
      case 'discovery': categoryAllowed = permission.discovery; break;
      case 'search': categoryAllowed = permission.search; break;
      case 'subscribe': categoryAllowed = permission.subscribe; break;
      case 'agent': categoryAllowed = permission.agent; break;
      case 'library': categoryAllowed = permission.library; break;
      case 'manage': categoryAllowed = permission.manage; break;
      case 'admin': categoryAllowed = permission.admin; break;
    }
    if (!categoryAllowed) { return false; }
  }
  const feature = (requirement.feature ?? '').trim();
  if (feature.length > 0 && permission.admin !== true && permission.features[feature] === false) {
    return false;
  }
  return true;
}

/** 将 Harmony 页面路由映射到与 Android / iOS 相同的最小权限分类。 */
export function harmonyRouteRequirement(route: string): HarmonyPermissionRequirement | undefined {
  switch (route) {
    case 'explore':
    case 'detail':
    case 'season_detail':
    case 'person':
    case 'music':
      return { category: 'discovery' };
    case 'search':
    case 'resources':
      return { category: 'search' };
    case 'media_library':
    case 'mediaserver_detail':
    case 'playbackSettings':
      return { category: 'library' };
    case 'agent':
      return { category: 'agent' };
    case 'calendar':
      return { category: 'subscribe', feature: 'subscribe.calendar' };
    case 'subscribe_square':
      return { category: 'subscribe', feature: 'subscribe.share' };
    case 'subscriptions':
    case 'subscribe_history':
      return { category: 'subscribe' };
    case 'sites':
      return { category: 'manage', feature: 'manage.site' };
    case 'workflows':
    case 'downloads':
    case 'files':
    case 'history':
      return { category: 'manage' };
    case 'authorizations':
    case 'members_auth':
      return {};
    case 'users':
    case 'system_monitor':
    case 'plugins':
    case 'pluginDetail':
    case 'systemSettings':
    case 'diag_check':
    case 'diag_schedulers':
    case 'diag_logs':
    case 'diag_words':
    case 'diag_recognize':
    case 'diag_network':
    case 'diagnostics':
      return { category: 'admin' };
    default:
      if (route.startsWith('diag_')) { return { category: 'admin' }; }
      return undefined;
  }
}

/** 检查路由及实例级功能开关，返回空串表示可以导航。 */
export function harmonyRouteDeniedReason(
  route: string,
  state: HarmonyPermissionState,
  resourceSearchEnabled: boolean = true,
  musicEnabled: boolean = true
): string {
  if (!musicEnabled && (route === 'music' || route === 'explore_music')) {
    return '当前服务器已关闭音乐功能';
  }
  if (!resourceSearchEnabled && (route === 'resources' || route === 'sites' || route === 'downloads')) {
    return '当前服务器已关闭 APP 资源搜索功能';
  }
  if (route === 'search') {
    if (state.status !== 'resolved' || !state.permissions) {
      return '当前用户权限尚未完成验证，请稍后重试';
    }
    const canSearchResources = resourceSearchEnabled &&
      harmonyPermissionAllows(state, { category: 'search', feature: 'search.resource' });
    if (harmonyPermissionAllows(state, { category: 'discovery' }) ||
      harmonyPermissionAllows(state, { category: 'library' }) ||
      canSearchResources) {
      return '';
    }
    return '当前账号无搜索权限';
  }
  const requirement = harmonyRouteRequirement(route);
  if (!requirement) {
    return '';
  }
  if (state.status !== 'resolved' || !state.permissions) {
    return '当前用户权限尚未完成验证，请稍后重试';
  }
  if (harmonyPermissionAllows(state, requirement)) {
    return '';
  }
  if (requirement.category === 'library') { return '当前账号无媒体库权限'; }
  if (requirement.category === 'agent') { return '当前账号无智能助手权限'; }
  if (requirement.category === 'admin') { return '当前账号无管理员权限'; }
  if (requirement.category === 'manage') { return '当前账号无下载与文件整理权限'; }
  if (requirement.category === 'search') { return '当前账号无站点资源搜索权限'; }
  if (requirement.category === 'subscribe') { return '当前账号无订阅管理权限'; }
  return '当前账号无探索与发现权限';
}
