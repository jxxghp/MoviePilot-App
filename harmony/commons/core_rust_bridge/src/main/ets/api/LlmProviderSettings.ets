/** LLM 提供商授权状态摘要（对齐后端 `LLMAuthStatus`）。 */
export interface LlmAuthStatus {
  connected: boolean;
  type: string;
  label: string;
  expiresAt: number | null;
  updatedAt: number | null;
}

/** LLM 提供商交互授权方式定义。 */
export interface LlmProviderAuthMethod {
  id: string;
  type: string;
  label: string;
  description: string;
}

/** LLM 提供商预设基础地址。 */
export interface LlmProviderUrlPreset {
  id: string;
  label: string;
  value: string;
  runtime: string;
  modelListStrategy: string;
}

/** LLM 提供商目录项（对齐后端 `LLMProviderInfo`）。 */
export interface LlmProviderInfo {
  id: string;
  name: string;
  runtime: string;
  defaultBaseUrl: string;
  baseUrlPresets: LlmProviderUrlPreset[];
  baseUrlEditable: boolean;
  requiresBaseUrl: boolean;
  supportsApiKey: boolean;
  apiKeyLabel: string;
  apiKeyHint: string;
  supportsModelRefresh: boolean;
  oauthMethods: LlmProviderAuthMethod[];
  description: string;
  authStatus: LlmAuthStatus;
}

/** 模型支持的服务端工具能力声明。 */
export interface LlmServerToolCapability {
  id: string;
  requiredApiProtocol: string;
  clientAdapter: string;
}

/** 标准化 LLM 模型目录项。 */
export interface LlmModelInfo {
  id: string;
  name: string;
  family: string;
  contextTokens: number | null;
  contextTokensK: number | null;
  supportsReasoning: boolean;
  supportsTools: boolean;
  supportsImageInput: boolean;
  supportsAudioInput: boolean;
  source: string;
  serverTools: LlmServerToolCapability[];
}

/** `list_models` 返回的数据载荷。 */
export interface LlmModelCatalogData {
  provider: string;
  models: LlmModelInfo[];
  authStatus: LlmAuthStatus | null;
}

/** LLM 提供商交互授权会话状态。 */
export interface LlmProviderAuthSession {
  sessionId: string;
  providerId: string;
  flowType: string;
  status: string;
  message: string;
  authorizeUrl: string;
  verificationUrl: string;
  userCode: string;
  instructions: string;
  intervalSeconds: number;
  expiresAt: number | null;
}

/** LLM 连通性测试结果。 */
export interface LlmTestResult {
  provider: string;
  model: string;
  durationMs: number | null;
  replyPreview: string;
}

/** 冻结一次连通性测试的配置快照。 */
export interface LlmSettingsSnapshot {
  enabled: boolean;
  provider: string;
  model: string;
  thinkingLevel: string;
  apiProtocol: string;
  webSearchMode: string;
  apiKey: string;
  baseUrl: string;
  useProxy: boolean;
  baseUrlPreset: string;
  userAgent: string;
  temperature: number | null;
}

/** 外部 MCP 服务器配置（对齐 `GET/POST /api/v1/message/agent/mcp/servers`）。 */
export interface AgentMcpServerConfig {
  id: string;
  name: string;
  enabled: boolean;
  transport: string;
  description: string;
  command: string;
  args: string[];
  env: Record<string, string>;
  url: string;
  headers: Record<string, string>;
  timeout: number;
  toolPrefix: string;
  requireAdmin: boolean;
}

/** MCP 测试返回的工具摘要。 */
export interface AgentMcpToolInfo {
  name: string;
  agentToolName: string;
  description: string;
}

/** MCP 测试结果载荷。 */
export interface AgentMcpTestResult {
  message: string;
  tools: AgentMcpToolInfo[];
}

function asObj(value: Object | null | undefined): Record<string, Object> | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) { return null; }
  return value as Record<string, Object>;
}

function optStr(obj: Record<string, Object>, key: string): string {
  const val = obj[key];
  return typeof val === 'string' ? val : '';
}

function optBool(obj: Record<string, Object>, key: string, fallback: boolean): boolean {
  const val = obj[key];
  return typeof val === 'boolean' ? val : fallback;
}

function optNum(obj: Record<string, Object>, key: string): number | null {
  const val = obj[key];
  if (typeof val === 'number' && Number.isFinite(val)) { return val; }
  if (typeof val === 'string') {
    const trimmed = val.trim();
    if (trimmed.length > 0) {
      const parsed = Number(trimmed);
      if (Number.isFinite(parsed)) { return parsed; }
    }
  }
  return null;
}

function optStrMap(obj: Record<string, Object>, key: string): Record<string, string> {
  const map: Record<string, string> = {};
  const rec = asObj(obj[key]);
  if (!rec) { return map; }
  const keys = Object.keys(rec);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    const v = rec[k];
    map[k] = typeof v === 'string' ? v : '';
  }
  return map;
}

/** 解析授权状态 JSON。 */
export function parseLlmAuthStatus(raw: Object | null | undefined): LlmAuthStatus {
  const obj = asObj(raw);
  if (!obj) {
    return { connected: false, type: '', label: '', expiresAt: null, updatedAt: null };
  }
  return {
    connected: optBool(obj, 'connected', false),
    type: optStr(obj, 'type'),
    label: optStr(obj, 'label'),
    expiresAt: optNum(obj, 'expires_at'),
    updatedAt: optNum(obj, 'updated_at')
  };
}

/** 解析 LLM 提供商列表。 */
export function parseLlmProviders(raw: Object | null | undefined): LlmProviderInfo[] {
  if (!Array.isArray(raw)) { return []; }
  const result: LlmProviderInfo[] = [];
  for (let i = 0; i < (raw as Object[]).length; i++) {
    const obj = asObj((raw as Object[])[i]);
    if (!obj) { continue; }
    const id = optStr(obj, 'id').trim();
    if (!id.length) { continue; }
    const presets: LlmProviderUrlPreset[] = [];
    const rawPresets = obj['base_url_presets'];
    if (Array.isArray(rawPresets)) {
      for (let j = 0; j < (rawPresets as Object[]).length; j++) {
        const p = asObj((rawPresets as Object[])[j]);
        if (!p || typeof p['value'] !== 'string') { continue; }
        const val = p['value'] as string;
        presets.push({
          id: optStr(p, 'id'),
          label: optStr(p, 'label') || val,
          value: val,
          runtime: optStr(p, 'runtime'),
          modelListStrategy: optStr(p, 'model_list_strategy')
        });
      }
    }
    const methods: LlmProviderAuthMethod[] = [];
    const rawMethods = obj['oauth_methods'];
    if (Array.isArray(rawMethods)) {
      for (let j = 0; j < (rawMethods as Object[]).length; j++) {
        const m = asObj((rawMethods as Object[])[j]);
        if (!m) { continue; }
        const mid = optStr(m, 'id').trim();
        if (!mid.length) { continue; }
        methods.push({
          id: mid,
          type: optStr(m, 'type'),
          label: optStr(m, 'label') || mid,
          description: optStr(m, 'description')
        });
      }
    }
    result.push({
      id: id,
      name: optStr(obj, 'name') || id,
      runtime: optStr(obj, 'runtime'),
      defaultBaseUrl: optStr(obj, 'default_base_url'),
      baseUrlPresets: presets,
      baseUrlEditable: optBool(obj, 'base_url_editable', true),
      requiresBaseUrl: optBool(obj, 'requires_base_url', false),
      supportsApiKey: optBool(obj, 'supports_api_key', true),
      apiKeyLabel: optStr(obj, 'api_key_label'),
      apiKeyHint: optStr(obj, 'api_key_hint'),
      supportsModelRefresh: optBool(obj, 'supports_model_refresh', true),
      oauthMethods: methods,
      description: optStr(obj, 'description'),
      authStatus: parseLlmAuthStatus(obj['auth_status'])
    });
  }
  return result;
}

/** 解析 `list_models` 数据载荷。 */
export function parseLlmModelCatalog(raw: Object | null | undefined): LlmModelCatalogData {
  const obj = asObj(raw);
  if (!obj) { return { provider: '', models: [], authStatus: null }; }
  const models: LlmModelInfo[] = [];
  const rawModels = obj['models'];
  if (Array.isArray(rawModels)) {
    for (let i = 0; i < (rawModels as Object[]).length; i++) {
      const m = asObj((rawModels as Object[])[i]);
      if (!m) { continue; }
      const id = optStr(m, 'id').trim();
      if (!id.length) { continue; }
      const tools: LlmServerToolCapability[] = [];
      const rawTools = m['server_tools'];
      if (Array.isArray(rawTools)) {
        for (let j = 0; j < (rawTools as Object[]).length; j++) {
          const t = asObj((rawTools as Object[])[j]);
          if (!t) { continue; }
          const tid = optStr(t, 'id').trim();
          if (!tid.length) { continue; }
          tools.push({
            id: tid,
            requiredApiProtocol: optStr(t, 'required_api_protocol'),
            clientAdapter: optStr(t, 'client_adapter')
          });
        }
      }
      models.push({
        id: id,
        name: optStr(m, 'name') || id,
        family: optStr(m, 'family'),
        contextTokens: optNum(m, 'context_tokens'),
        contextTokensK: optNum(m, 'context_tokens_k'),
        supportsReasoning: optBool(m, 'supports_reasoning', false),
        supportsTools: optBool(m, 'supports_tools', false),
        supportsImageInput: optBool(m, 'supports_image_input', false),
        supportsAudioInput: optBool(m, 'supports_audio_input', false),
        source: optStr(m, 'source'),
        serverTools: tools
      });
    }
  }
  return {
    provider: optStr(obj, 'provider'),
    models: models,
    authStatus: asObj(obj['auth_status']) ? parseLlmAuthStatus(obj['auth_status']) : null
  };
}

/** 解析交互授权会话响应。 */
export function parseLlmAuthSession(raw: Object | null | undefined): LlmProviderAuthSession {
  const obj = asObj(raw);
  if (!obj) {
    return {
      sessionId: '', providerId: '', flowType: '', status: '', message: '',
      authorizeUrl: '', verificationUrl: '', userCode: '', instructions: '',
      intervalSeconds: 5, expiresAt: null
    };
  }
  const interval = optNum(obj, 'interval_seconds');
  return {
    sessionId: optStr(obj, 'session_id'),
    providerId: optStr(obj, 'provider_id'),
    flowType: optStr(obj, 'flow_type'),
    status: optStr(obj, 'status'),
    message: optStr(obj, 'message'),
    authorizeUrl: optStr(obj, 'authorize_url'),
    verificationUrl: optStr(obj, 'verification_url'),
    userCode: optStr(obj, 'user_code'),
    instructions: optStr(obj, 'instructions'),
    intervalSeconds: interval !== null && interval >= 1 ? Math.floor(interval) : 5,
    expiresAt: optNum(obj, 'expires_at')
  };
}

/** 合并后续轮询返回的局部字段，保留发起阶段提供的流程类型与地址。 */
export function mergeLlmAuthSession(
  base: LlmProviderAuthSession,
  update: LlmProviderAuthSession
): LlmProviderAuthSession {
  return {
    sessionId: update.sessionId.length > 0 ? update.sessionId : base.sessionId,
    providerId: update.providerId.length > 0 ? update.providerId : base.providerId,
    flowType: update.flowType.length > 0 ? update.flowType : base.flowType,
    status: update.status.length > 0 ? update.status : base.status,
    message: update.message.length > 0 ? update.message : base.message,
    authorizeUrl: update.authorizeUrl.length > 0 ? update.authorizeUrl : base.authorizeUrl,
    verificationUrl: update.verificationUrl.length > 0 ? update.verificationUrl : base.verificationUrl,
    userCode: update.userCode.length > 0 ? update.userCode : base.userCode,
    instructions: update.instructions.length > 0 ? update.instructions : base.instructions,
    intervalSeconds: update.intervalSeconds >= 1 ? update.intervalSeconds : base.intervalSeconds,
    expiresAt: update.expiresAt !== null ? update.expiresAt : base.expiresAt
  };
}

/** 浏览器 OAuth 回调流程使用只读 `auth_status` 查询，避免后端 `poll_auth` 误标失败。 */
export function llmAuthPollAction(session: LlmProviderAuthSession): string {
  return session.flowType === 'oauth_browser' ? 'auth_status' : 'poll_auth';
}

/** 仅允许 `https://` 外部授权地址，防止异常跳转协议。 */
export function validatedLlmAuthUrl(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed.toLowerCase().startsWith('https://')) { return ''; }
  const hostStart = 'https://'.length;
  const hostEnd = trimmed.indexOf('/', hostStart);
  const host = hostEnd >= 0 ? trimmed.slice(hostStart, hostEnd) : trimmed.slice(hostStart);
  return host.trim().length > 0 ? trimmed : '';
}

/** 获取授权会话需要打开的目标 URL。 */
export function llmAuthTargetUrl(session: LlmProviderAuthSession): string {
  return validatedLlmAuthUrl(session.authorizeUrl) || validatedLlmAuthUrl(session.verificationUrl);
}

/** 解析连通性测试结果。 */
export function parseLlmTestResult(raw: Object | null | undefined): LlmTestResult {
  const obj = asObj(raw);
  if (!obj) { return { provider: '', model: '', durationMs: null, replyPreview: '' }; }
  return {
    provider: optStr(obj, 'provider'),
    model: optStr(obj, 'model'),
    durationMs: optNum(obj, 'duration_ms'),
    replyPreview: optStr(obj, 'reply_preview')
  };
}

/** 判断模型是否支持内置服务端搜索能力。 */
export function modelSupportsBuiltinWebSearch(model: LlmModelInfo | null): boolean {
  if (!model) { return false; }
  return model.serverTools.some((t: LlmServerToolCapability) => t.id === 'web_search');
}

/** 对齐 Web `showApiProtocolField`。 */
export function showsLlmApiProtocolField(
  provider: LlmProviderInfo | null,
  model: LlmModelInfo | null
): boolean {
  if (!provider) { return true; }
  if (provider.runtime === 'openai_compatible') { return true; }
  if (!model) { return false; }
  return model.serverTools.some((t: LlmServerToolCapability) =>
    t.id === 'web_search' && t.requiredApiProtocol === 'responses');
}

/** 对齐 Web `canRefreshModels`。 */
export function canRefreshLlmModels(
  provider: LlmProviderInfo | null,
  draft: Record<string, string>
): boolean {
  if (!provider || !provider.supportsModelRefresh) { return false; }
  const apiKey = (draft['LLM_API_KEY'] ?? '').trim();
  const baseUrl = (draft['LLM_BASE_URL'] ?? '').trim();
  if (!provider.authStatus.connected && !apiKey.length) { return false; }
  if (provider.requiresBaseUrl && !baseUrl.length) { return false; }
  return true;
}

/** 根据 baseUrl 匹配预设标识。 */
export function matchingLlmPresetId(provider: LlmProviderInfo | null, baseUrl: string): string {
  if (!provider) { return ''; }
  const trimmed = baseUrl.trim();
  for (let i = 0; i < provider.baseUrlPresets.length; i++) {
    if (provider.baseUrlPresets[i].value.trim() === trimmed) {
      return provider.baseUrlPresets[i].id;
    }
  }
  return '';
}

/** 从草稿构造冻结测试快照，保留显式 `0` 温度。 */
export function buildLlmSnapshot(draft: Record<string, string>): LlmSettingsSnapshot {
  const rawTemp = (draft['LLM_TEMPERATURE'] ?? '').trim();
  let temperature: number | null = null;
  if (rawTemp.length > 0) {
    const parsed = Number(rawTemp);
    if (Number.isFinite(parsed)) { temperature = parsed; }
  }
  return {
    enabled: draft['AI_AGENT_ENABLE'] === 'true',
    provider: (draft['LLM_PROVIDER'] ?? '').trim(),
    model: (draft['LLM_MODEL'] ?? '').trim(),
    thinkingLevel: (draft['LLM_THINKING_LEVEL'] ?? '').trim() || 'off',
    apiProtocol: (draft['LLM_API_PROTOCOL'] ?? '').trim() || 'auto',
    webSearchMode: (draft['LLM_WEB_SEARCH_MODE'] ?? '').trim() || 'local',
    apiKey: (draft['LLM_API_KEY'] ?? '').trim(),
    baseUrl: (draft['LLM_BASE_URL'] ?? '').trim(),
    useProxy: draft['LLM_USE_PROXY'] === 'true',
    baseUrlPreset: (draft['LLM_BASE_URL_PRESET'] ?? '').trim(),
    userAgent: (draft['LLM_USER_AGENT'] ?? '').trim(),
    temperature: temperature
  };
}

/** 对齐 Web `canTestLlm`。 */
export function canTestLlmSnapshot(snapshot: LlmSettingsSnapshot, connected: boolean): boolean {
  return snapshot.enabled && snapshot.provider.length > 0 && snapshot.model.length > 0 &&
    (snapshot.apiKey.length > 0 || connected);
}

/** 生成用于对比草稿变化的快照标识。 */
export function llmSnapshotKey(snapshot: LlmSettingsSnapshot): string {
  return JSON.stringify(snapshot);
}

/** 生成 `test` 请求参数映射。 */
export function llmTestParams(snapshot: LlmSettingsSnapshot): Record<string, Object | null> {
  const params: Record<string, Object | null> = {};
  params['enabled'] = snapshot.enabled;
  params['model'] = snapshot.model;
  params['thinking_level'] = snapshot.thinkingLevel;
  params['api_protocol'] = snapshot.apiProtocol;
  params['web_search_mode'] = snapshot.webSearchMode;
  params['api_key'] = snapshot.apiKey;
  params['base_url'] = snapshot.baseUrl;
  params['use_proxy'] = snapshot.useProxy;
  params['base_url_preset'] = snapshot.baseUrlPreset;
  params['user_agent'] = snapshot.userAgent;
  params['temperature'] = snapshot.temperature;
  return params;
}

/** 生成新的 MCP 服务器标识。 */
export function createAgentMcpServerId(): string {
  return `mcp-${Date.now().toString(36)}-${Math.floor(Math.random() * 900000 + 100000).toString(36)}`;
}

/** 创建默认 MCP 服务器配置。 */
export function createDefaultAgentMcpServer(): AgentMcpServerConfig {
  return {
    id: createAgentMcpServerId(),
    name: '新的 MCP 服务器',
    enabled: true,
    transport: 'stdio',
    description: '',
    command: '',
    args: [],
    env: {},
    url: '',
    headers: {},
    timeout: 30,
    toolPrefix: '',
    requireAdmin: true
  };
}

/** 解析 MCP 服务器列表。 */
export function parseAgentMcpServers(raw: Object | null | undefined): AgentMcpServerConfig[] {
  if (!Array.isArray(raw)) { return []; }
  const result: AgentMcpServerConfig[] = [];
  for (let i = 0; i < (raw as Object[]).length; i++) {
    const obj = asObj((raw as Object[])[i]);
    if (!obj) { continue; }
    const args: string[] = [];
    const rawArgs = obj['args'];
    if (Array.isArray(rawArgs)) {
      for (let j = 0; j < (rawArgs as Object[]).length; j++) {
        const item = (rawArgs as Object[])[j];
        if (typeof item === 'string') { args.push(item); }
      }
    }
    const timeoutVal = optNum(obj, 'timeout');
    result.push({
      id: optStr(obj, 'id') || createAgentMcpServerId(),
      name: optStr(obj, 'name') || '未命名服务器',
      enabled: optBool(obj, 'enabled', true),
      transport: optStr(obj, 'transport') || 'stdio',
      description: optStr(obj, 'description'),
      command: optStr(obj, 'command'),
      args: args,
      env: optStrMap(obj, 'env'),
      url: optStr(obj, 'url'),
      headers: optStrMap(obj, 'headers'),
      timeout: timeoutVal !== null && timeoutVal >= 1 ? Math.floor(timeoutVal) : 30,
      toolPrefix: optStr(obj, 'tool_prefix'),
      requireAdmin: optBool(obj, 'require_admin', true)
    });
  }
  return result;
}

/** 将 MCP 配置序列化为请求载荷。 */
export function serializeAgentMcpServer(server: AgentMcpServerConfig): Record<string, Object | null> {
  const payload: Record<string, Object | null> = {};
  payload['id'] = server.id || createAgentMcpServerId();
  payload['name'] = server.name.trim() || '未命名服务器';
  payload['enabled'] = server.enabled;
  payload['transport'] = server.transport || 'stdio';
  payload['description'] = server.description.trim() || null;
  payload['command'] = server.command.trim() || null;
  payload['args'] = server.args;
  payload['env'] = server.env;
  payload['url'] = server.url.trim() || null;
  payload['headers'] = server.headers;
  payload['timeout'] = Math.max(1, server.timeout);
  payload['tool_prefix'] = server.toolPrefix.trim() || null;
  payload['require_admin'] = server.requireAdmin;
  return payload;
}

/** 解析 MCP 测试结果。 */
export function parseAgentMcpTestResult(raw: Object | null | undefined): AgentMcpTestResult {
  const obj = asObj(raw);
  if (!obj) { return { message: '', tools: [] }; }
  const tools: AgentMcpToolInfo[] = [];
  const rawTools = obj['tools'];
  if (Array.isArray(rawTools)) {
    for (let i = 0; i < (rawTools as Object[]).length; i++) {
      const t = asObj((rawTools as Object[])[i]);
      if (!t) { continue; }
      tools.push({
        name: optStr(t, 'name'),
        agentToolName: optStr(t, 'agent_tool_name'),
        description: optStr(t, 'description')
      });
    }
  }
  return { message: optStr(obj, 'message'), tools: tools };
}

/** 将字典序列化为多行 `KEY=VALUE` 文本。 */
export function mcpDictToLines(dict: Record<string, string>): string {
  const keys = Object.keys(dict).sort();
  const lines: string[] = [];
  for (let i = 0; i < keys.length; i++) {
    lines.push(`${keys[i]}=${dict[keys[i]] ?? ''}`);
  }
  return lines.join('\n');
}

/** 将多行 `KEY=VALUE` 文本解析为字典。 */
export function mcpLinesToDict(text: string): Record<string, string> {
  const result: Record<string, string> = {};
  const lines = text.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim();
    if (!line.length) { continue; }
    const sep = line.indexOf('=');
    if (sep >= 0) {
      const key = line.slice(0, sep).trim();
      if (!key.length) { continue; }
      result[key] = line.slice(sep + 1).trim();
    } else {
      result[line] = '';
    }
  }
  return result;
}
