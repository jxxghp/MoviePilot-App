/** 插件来源身份、候选解析、安全校验与确认文案（三端语义一致）。 */

/** 服务端保存的在线更新身份与最近载荷来源；缺失或无效 revision（< 1）时禁止换源。 */
export interface PluginSourceIdentity {
  trustedSourceType: string;
  trustedSourceKey: string;
  payloadSourceType: string;
  payloadSourceKey: string;
  revision: number;
}

/** 来源选项只携带仓库标识与版本元数据，不直接请求第三方仓库。 */
export interface PluginSourceCandidate {
  sourceType: string;
  sourceKey: string;
  repoUrl: string;
  packageGeneration: string;
  pluginVersion: string;
}

/** 当前来源状态；候选不完整时仍允许用户明确确认服务端已经返回的可用来源。 */
export interface PluginSourceOptions {
  pluginId: string;
  inventoryComplete: boolean;
  selectionStatus: string;
  selectionReason: string;
  identity: PluginSourceIdentity | null;
  candidates: PluginSourceCandidate[];
}

/** 来源安装结果保留重启要求，避免把依赖尚未生效提示成完全就绪。 */
export interface PluginSourceInstallOutcome {
  ok: boolean;
  restartRequired: boolean;
  message: string;
}

/** 二次确认时冻结目标仓库和来源 revision，不随后台读取悄悄改变用户确认内容。 */
export interface PluginSourceConfirmation {
  target: PluginSourceCandidate;
  currentSource: string;
  /** 为 null 时表示首次在线绑定，否则为换源 CAS revision（>= 1）。 */
  expectedRevision: number | null;
  isChange: boolean;
  isThirdParty: boolean;
  title: string;
  actionLabel: string;
  description: string;
}

/** 仅允许无空白、无内嵌凭据的绝对 HTTP(S) 地址。 */
export function safePluginSourceUrl(raw?: string): string | null {
  const clean = (raw ?? '').trim();
  if (clean.length === 0 || clean.length > 2048 || /\s/.test(clean)) {
    return null;
  }
  const lower = clean.toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    return null;
  }
  const schemeEnd = clean.indexOf('://');
  if (schemeEnd < 0) {
    return null;
  }
  const rest = clean.slice(schemeEnd + 3);
  const slashPos = rest.search(/[/?#]/);
  const authority = slashPos >= 0 ? rest.slice(0, slashPos) : rest;
  if (authority.length === 0 || authority.includes('@') || authority.startsWith(':')) {
    return null;
  }
  return clean;
}

/** 校验插件 ID 格式（仅允许字母、数字和下划线，首字符为字母）。 */
export function isValidPluginSourceId(pluginId: string): boolean {
  return /^[A-Za-z][A-Za-z0-9_]{0,127}$/.test(pluginId.trim());
}

/** 返回实例对应的物理源插件 ID；普通插件返回自身 ID。 */
export function resolvePluginManagementSourceId(pluginId: string, sourcePluginId?: string): string {
  const cleanSource = (sourcePluginId ?? '').trim();
  if (cleanSource.length > 0 && cleanSource.toLowerCase() !== 'none' && cleanSource.toLowerCase() !== 'null') {
    return cleanSource;
  }
  return pluginId.trim();
}

/** 仓库标识仅用于显示，绝不根据标签反推可提交的 URL。 */
export function pluginSourceKeyLabel(key?: string): string {
  const raw = (key ?? '').trim();
  if (raw.length === 0) {
    return '未知';
  }
  const stripped = raw.startsWith('github:') ? raw.slice('github:'.length) : raw;
  return stripped.length > 0 ? stripped : '未知';
}

/** 来源类型面向用户的简短标签。 */
export function pluginSourceTypeLabel(sourceType?: string): string {
  if (sourceType === 'official') { return '官方'; }
  if (sourceType === 'third_party') { return '第三方'; }
  if (sourceType === 'local') { return '本地'; }
  return '未知';
}

/** 本地载荷或遗留身份不代表已经绑定在线仓库。 */
export function hasTrustedOnlinePluginSource(identity: PluginSourceIdentity | null): boolean {
  if (!identity) { return false; }
  return (identity.trustedSourceType === 'official' || identity.trustedSourceType === 'third_party')
    && identity.trustedSourceKey.trim().length > 0;
}

/** 服务端返回当前客户端尚未识别的可信来源类型时，不得误判为未绑定。 */
export function hasUnsupportedPluginSourceType(identity: PluginSourceIdentity | null): boolean {
  if (!identity) { return false; }
  return identity.trustedSourceType !== 'unknown'
    && identity.trustedSourceType !== 'official'
    && identity.trustedSourceType !== 'third_party';
}

/** 服务端换源接口要求 CAS revision >= 1。 */
export function hasValidPluginSourceRevision(identity: PluginSourceIdentity | null): boolean {
  return identity !== null && Number.isInteger(identity.revision) && identity.revision >= 1;
}

/** 仅在载荷为本地或与可信绑定来源不一致时单独展示运行来源，避免重复信息。 */
export function shouldShowPluginPayloadSource(identity: PluginSourceIdentity | null): boolean {
  if (!identity) { return false; }
  if (identity.payloadSourceType === 'local') { return true; }
  const payloadKey = identity.payloadSourceKey.trim();
  if (payloadKey.length === 0) { return false; }
  return !hasTrustedOnlinePluginSource(identity) || payloadKey !== identity.trustedSourceKey;
}

/** 判断候选是否为可用于在线绑定或换源的目标。 */
export function isOnlinePluginSourceCandidate(candidate: PluginSourceCandidate): boolean {
  return (candidate.sourceType === 'official' || candidate.sourceType === 'third_party')
    && candidate.sourceKey.trim().length > 0
    && safePluginSourceUrl(candidate.repoUrl) !== null;
}

/** 提取本地候选的可读短路径；非本地候选返回空字符串。 */
export function localPluginSourceDisplayPath(candidate: PluginSourceCandidate): string {
  if (candidate.sourceType !== 'local') { return ''; }
  let raw = candidate.repoUrl.trim();
  if (raw.length === 0) { return ''; }
  raw = raw.replace(/^local:\/\/[^?]+\?path=/, '');
  const ampIdx = raw.indexOf('&');
  if (ampIdx >= 0) { raw = raw.slice(0, ampIdx); }
  let decoded = raw;
  try {
    decoded = decodeURIComponent(raw);
  } catch {
    decoded = raw;
  }
  const parts = decoded.split('/').filter((seg: string) => seg.trim().length > 0);
  if (parts.length > 2) {
    return `…/${parts[parts.length - 2]}/${parts[parts.length - 1]}`;
  }
  return parts.length > 0 ? decoded : '';
}

/** 官方来源置顶，其次按来源键稳定排序；已绑定仓库不出现在换源目标中，本地候选永远只读。 */
export function pluginSourceActionCandidates(options: PluginSourceOptions | null): PluginSourceCandidate[] {
  if (!options) { return []; }
  const boundKey = hasTrustedOnlinePluginSource(options.identity) && options.identity
    ? options.identity.trustedSourceKey
    : '';
  const seen = new Set<string>();
  const filtered: PluginSourceCandidate[] = [];
  for (let i = 0; i < options.candidates.length; i += 1) {
    const candidate = options.candidates[i];
    if (!isOnlinePluginSourceCandidate(candidate)) { continue; }
    if (boundKey.length > 0 && candidate.sourceKey === boundKey) { continue; }
    if (seen.has(candidate.sourceKey)) { continue; }
    seen.add(candidate.sourceKey);
    filtered.push(candidate);
  }
  filtered.sort((lhs: PluginSourceCandidate, rhs: PluginSourceCandidate): number => {
    const lhsRank = lhs.sourceType === 'official' ? 0 : 1;
    const rhsRank = rhs.sourceType === 'official' ? 0 : 1;
    if (lhsRank !== rhsRank) { return lhsRank - rhsRank; }
    const l = lhs.sourceKey.toLowerCase();
    const r = rhs.sourceKey.toLowerCase();
    if (l < r) { return -1; }
    if (l > r) { return 1; }
    return 0;
  });
  return filtered;
}

/** 返回首个本地候选（仅只读展示）。 */
export function pluginSourceLocalCandidate(options: PluginSourceOptions | null): PluginSourceCandidate | null {
  if (!options) { return null; }
  for (let i = 0; i < options.candidates.length; i += 1) {
    if (options.candidates[i].sourceType === 'local') {
      return options.candidates[i];
    }
  }
  return null;
}

/** 仅从当前权威候选中建立确认；未知身份、不支持的新类型、当前仓库和缺失/无效 revision 均不可提交。 */
export function buildPluginSourceConfirmation(
  options: PluginSourceOptions | null,
  selectedKey: string,
  pluginName: string
): PluginSourceConfirmation | null {
  if (!options || selectedKey.length === 0) { return null; }
  if (hasUnsupportedPluginSourceType(options.identity)) { return null; }
  const actionCandidates = pluginSourceActionCandidates(options);
  let target: PluginSourceCandidate | null = null;
  for (let i = 0; i < actionCandidates.length; i += 1) {
    if (actionCandidates[i].sourceKey === selectedKey) {
      target = actionCandidates[i];
      break;
    }
  }
  if (!target) { return null; }
  const bound = hasTrustedOnlinePluginSource(options.identity);
  if (bound && !hasValidPluginSourceRevision(options.identity)) {
    return null;
  }
  const expectedRevision = bound && options.identity ? options.identity.revision : null;
  const currentSource = bound && options.identity
    ? pluginSourceKeyLabel(options.identity.trustedSourceKey)
    : '未绑定';
  const targetLabel = pluginSourceKeyLabel(target.sourceKey);
  const isChange = expectedRevision !== null;
  const isThirdParty = target.sourceType === 'third_party';
  let description = isChange
    ? `将插件「${pluginName}」的仓库从 ${currentSource} 更换为 ${targetLabel}。确认后会立即安装该仓库的当前版本。`
    : `将插件「${pluginName}」绑定到 ${targetLabel}。确认后会立即安装该仓库的当前版本。`;
  if (isThirdParty) {
    description += '\n\n这是第三方仓库，后续更新将来自该仓库，请确认来源可信后继续。';
  }
  return {
    target: target,
    currentSource: currentSource,
    expectedRevision: expectedRevision,
    isChange: isChange,
    isThirdParty: isThirdParty,
    title: isChange ? '确认更换仓库' : '确认绑定仓库',
    actionLabel: isChange ? '确认更换' : '确认绑定',
    description: description
  };
}

/** 安全读取字符串字段（剔除空串及字面量 null/None）。 */
function cleanText(rec: Record<string, Object>, key: string): string {
  const val = rec[key];
  if (typeof val !== 'string') { return ''; }
  const trimmed = val.trim();
  if (trimmed.length === 0 || trimmed === 'null' || trimmed === 'None') { return ''; }
  return trimmed;
}

/** 解析来源候选接口响应，兼容标准 `{success, data}` 信封与裸对象；格式损坏时抛出错误。 */
export function parsePluginSourceOptionsResponse(
  status: number,
  body: string,
  expectedPluginId: string
): PluginSourceOptions {
  if (status < 200 || status >= 300) {
    let message = `来源信息读取失败（HTTP ${status}）`;
    try {
      const errObj = JSON.parse(body) as Record<string, Object>;
      if (errObj && typeof errObj === 'object') {
        const msg = cleanText(errObj, 'message') || cleanText(errObj, 'detail');
        if (msg.length > 0) { message = msg; }
      }
    } catch {
      // 保留 HTTP 错误文案
    }
    throw new Error(message);
  }
  let parsed: Object | null = null;
  try {
    parsed = JSON.parse(body) as Object;
  } catch {
    throw new Error('插件来源响应格式异常');
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new Error('插件来源响应格式异常');
  }
  const root = parsed as Record<string, Object>;
  let payload: Record<string, Object> = root;
  if (Object.keys(root).includes('success')) {
    if (root['success'] !== true) {
      throw new Error(cleanText(root, 'message') || '来源信息暂时无法读取，请稍后重试');
    }
    const inner = root['data'];
    if (!inner || typeof inner !== 'object' || Array.isArray(inner)) {
      throw new Error('插件来源响应格式异常');
    }
    payload = inner as Record<string, Object>;
  }
  const pluginId = cleanText(payload, 'plugin_id');
  if (pluginId !== expectedPluginId) {
    throw new Error('插件来源响应 ID 不匹配，请重新读取');
  }
  const rawCandidates = payload['candidates'];
  if (!Array.isArray(rawCandidates)) {
    throw new Error('插件来源候选响应格式异常');
  }
  let identity: PluginSourceIdentity | null = null;
  const rawIdentity = payload['identity'];
  if (rawIdentity !== undefined && rawIdentity !== null) {
    if (typeof rawIdentity !== 'object' || Array.isArray(rawIdentity)) {
      throw new Error('插件来源身份响应格式异常');
    }
    const idRec = rawIdentity as Record<string, Object>;
    const rawRev = idRec['revision'];
    const revision = (typeof rawRev === 'number' && Number.isInteger(rawRev) && rawRev >= 1) ? rawRev : 0;
    identity = {
      trustedSourceType: cleanText(idRec, 'trusted_source_type') || 'unknown',
      trustedSourceKey: cleanText(idRec, 'trusted_source_key'),
      payloadSourceType: cleanText(idRec, 'payload_source_type') || 'unknown',
      payloadSourceKey: cleanText(idRec, 'payload_source_key'),
      revision: revision
    };
  }
  const candidates: PluginSourceCandidate[] = [];
  for (let i = 0; i < rawCandidates.length; i += 1) {
    const entry = rawCandidates[i] as Object;
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
      throw new Error('插件来源候选条目格式异常');
    }
    const rec = entry as Record<string, Object>;
    const sourceType = cleanText(rec, 'source_type');
    if (sourceType.length === 0) {
      throw new Error('插件来源候选缺少类型');
    }
    candidates.push({
      sourceType: sourceType,
      sourceKey: cleanText(rec, 'source_key'),
      repoUrl: cleanText(rec, 'repo_url'),
      packageGeneration: cleanText(rec, 'package_generation'),
      pluginVersion: cleanText(rec, 'plugin_version')
    });
  }
  return {
    pluginId: pluginId,
    inventoryComplete: payload['inventory_complete'] === true,
    selectionStatus: cleanText(payload, 'selection_status') || 'incomplete',
    selectionReason: cleanText(payload, 'selection_reason'),
    identity: identity,
    candidates: candidates
  };
}

/** 解析显式绑定或换源请求结果，保留 `restart_required` 提示。 */
export function parsePluginSourceInstallResponse(status: number, body: string): PluginSourceInstallOutcome {
  let root: Record<string, Object> | null = null;
  try {
    const parsed = JSON.parse(body) as Object;
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      root = parsed as Record<string, Object>;
    }
  } catch {
    root = null;
  }
  const message = root ? (cleanText(root, 'message') || cleanText(root, 'detail')) : '';
  const ok = status >= 200 && status < 300 && root !== null && root['success'] === true;
  if (!ok) {
    return {
      ok: false,
      restartRequired: false,
      message: message || `仓库操作未能确认（HTTP ${status}）`
    };
  }
  let restartRequired = false;
  const data = root ? root['data'] : null;
  if (data && typeof data === 'object' && !Array.isArray(data)) {
    const dataRec = data as Record<string, Object>;
    restartRequired = dataRec['restart_required'] === true;
  }
  return {
    ok: true,
    restartRequired: restartRequired,
    message: message
  };
}
