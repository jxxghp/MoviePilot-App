import { rcp } from '@kit.RemoteCommunicationKit';
import { http } from '@kit.NetworkKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { RustCoreBridge } from '../bridge/RustCoreBridge';
import { NativeSseParser, NativeSseFrame } from './NativeSseParser';

/** 原生网络响应快照。 */
export interface NativeHttpResponse {
  status: number;
  body: string;
  etag?: string;
  headers?: Record<string, string>;
}

/** SSE 流式事件回调载荷。 */
export interface SseEventChunk {
  event: string;
  data: string;
  id?: string;
  isDone?: boolean;
  controlHeader?: string;
}

/** 单次 POST 流的终态与显式撤销句柄；会话撤销返回 0，用户取消明确拒绝。 */
export interface NativeSsePostRequest {
  completion: Promise<number>;
  cancel: () => void;
}

/** 字节范围响应及源文件长度。 */
export interface ByteRangeFetchResult {
  data: ArrayBuffer;
  totalSize: number;
  isPartial: boolean;
}

/** 请求发送时的实例与账号快照，临时候选令牌不会被误认成已激活会话。 */
interface TransportSessionSnapshot {
  baseUrl: string;
  generation: number;
  sessionToken: string;
  requestToken: string;
  onAuthExpired: (() => void) | null;
}

/** 外部直连图片主机熔断状态。 */
interface DirectHostCircuitState {
  failures: number;
  blockedUntil: number;
}

/**
 * 系统 HTTP 传输层：同源凭据与请求代次共同保护 Cookie、图片、下载及 SSE；
 * 复用持久化 `rcp.Session` 连接池（HTTP/2 + TCP/TLS 复用），并提供资源 Cookie 401 单飞刷新与外站直连熔断；
 * 过期响应不得修改新会话，普通权限不足仍交由 Rust 统一分类。
 */
export class NativeRcpTransport {
  private static readonly DIRECT_IMAGE_FAIL_THRESHOLD: number = 2;
  private static readonly DIRECT_IMAGE_BLOCK_MS: number = 5 * 60 * 1000;
  private static readonly COOKIE_REFRESH_COOLDOWN_MS: number = 2000;
  private baseUrl: string = '';
  private requestLanguage: string = 'zh-CN';
  private sessionGeneration: number = 0;
  private sessionToken: string = '';
  private allowSelfSigned: boolean = false;
  private nextSsePostID: number = 0;
  private activeSsePosts: Map<number, () => void> = new Map<number, () => void>();
  private cookieJar: Map<string, string> = new Map<string, string>();
  private sharedRcpSession: rcp.Session | null = null;
  private sharedRcpAllowSelfSigned: boolean = false;
  private cookieRefreshInflight: Promise<boolean> | null = null;
  private cookieRefreshInflightKey: string = '';
  private lastCookieRefreshKey: string = '';
  private lastCookieRefreshMs: number = 0;
  private blockedDirectImageHosts: Map<string, DirectHostCircuitState> = new Map<string, DirectHostCircuitState>();
  onAuthExpired: (() => void) | null = null;
  cfAccessTokenProvider: ((requestUrl: string) => string) | null = null;

  /** 为当前 MoviePilot 实例的后续原生请求选取固定提示语言。 */
  setRequestLanguage(tag: string): void {
    this.requestLanguage = tag === 'zh-TW' || tag === 'en-US' ? tag : 'zh-CN';
  }

  /** 关闭并释放当前持久化的 RCP 会话，确保会话切换或 TLS 策略变更后重建干净连接池。 */
  private closeSharedRcpSession(): void {
    const current = this.sharedRcpSession;
    this.sharedRcpSession = null;
    if (current) {
      try { current.close(); } catch { /* 已关闭会话无需重复处理 */ }
    }
  }

  /** 重置与当前会话绑定的单飞刷新锁及外站直连熔断表。 */
  private resetSessionAuxiliaryState(): void {
    this.cookieRefreshInflight = null;
    this.cookieRefreshInflightKey = '';
    this.lastCookieRefreshKey = '';
    this.lastCookieRefreshMs = 0;
    this.blockedDirectImageHosts.clear();
  }

  /** 懒创建并复用支持 HTTP/2 与连接池的持久化 `rcp.Session`，环境不支持时安全回退到 `NetworkKit`。 */
  private getOrCreateRcpSession(): rcp.Session | null {
    if (this.sharedRcpSession && this.sharedRcpAllowSelfSigned === this.allowSelfSigned) {
      return this.sharedRcpSession;
    }
    this.closeSharedRcpSession();
    try {
      const cfg: rcp.SessionConfiguration = {
        requestConfiguration: {
          transfer: {
            autoRedirect: true,
            maxAutoRedirects: 10
          },
          security: {
            remoteValidation: this.allowSelfSigned ? 'skip' : 'system'
          }
        },
        connectionConfiguration: {
          maxTotalConnections: 24,
          maxConnectionsPerHost: 8
        }
      };
      const created = rcp.createSession(cfg);
      if (created) {
        this.sharedRcpSession = created;
        this.sharedRcpAllowSelfSigned = this.allowSelfSigned;
        return created;
      }
    } catch {
      // 运行时无 RemoteCommunicationKit 时自动降级到 http.createHttp()
    }
    return null;
  }

  /** 从 URL 提取小写主机名（含端口），供外站直连图片熔断器按主机隔离。 */
  private static extractHost(url: string): string {
    const trimmed = (url ?? '').trim();
    const schemeIdx = trimmed.indexOf('://');
    if (schemeIdx < 0) { return ''; }
    const rest = trimmed.substring(schemeIdx + 3);
    let end = rest.length;
    for (let i = 0; i < rest.length; i++) {
      const ch = rest[i];
      if (ch === '/' || ch === '?' || ch === '#') {
        end = i;
        break;
      }
    }
    return rest.substring(0, end).toLowerCase();
  }

  /** 判断外部图片主机是否处于直连熔断窗口内，命中后应直接改走后端代理避免重复等待超时。 */
  isDirectImageHostBlocked(url: string): boolean {
    if (this.isSameOriginUrl(url)) { return false; }
    const host = NativeRcpTransport.extractHost(url);
    if (!host) { return false; }
    const state = this.blockedDirectImageHosts.get(host);
    if (!state) { return false; }
    if (state.blockedUntil > Date.now()) {
      return true;
    }
    if (state.blockedUntil > 0) {
      this.blockedDirectImageHosts.delete(host);
    }
    return false;
  }

  /** 外部图片直连成功时重置该主机熔断计数。 */
  recordDirectImageSuccess(url: string): void {
    if (this.isSameOriginUrl(url)) { return; }
    const host = NativeRcpTransport.extractHost(url);
    if (host.length > 0) {
      this.blockedDirectImageHosts.delete(host);
    }
  }

  /** 外部图片直连连续网络/超时失败达到阈值后进入 5 分钟熔断窗口。 */
  recordDirectImageFailure(url: string): void {
    if (this.isSameOriginUrl(url)) { return; }
    const host = NativeRcpTransport.extractHost(url);
    if (!host) { return; }
    const existing = this.blockedDirectImageHosts.get(host);
    const failures = (existing ? existing.failures : 0) + 1;
    const blockedUntil = failures >= NativeRcpTransport.DIRECT_IMAGE_FAIL_THRESHOLD
      ? Date.now() + NativeRcpTransport.DIRECT_IMAGE_BLOCK_MS
      : 0;
    this.blockedDirectImageHosts.set(host, { failures: failures, blockedUntil: blockedUntil });
  }

  /** 将 `rcp.Response.cookies` 转换为 `name=value` 多行文本，配合响应头共同捕获资源 Cookie。 */
  private static formatRcpResponseCookies(cookies: rcp.ResponseCookie[] | undefined): string {
    if (!cookies || !Array.isArray(cookies) || cookies.length === 0) {
      return '';
    }
    const lines: string[] = [];
    for (let i = 0; i < cookies.length; i++) {
      const c = cookies[i];
      if (c && typeof c.name === 'string' && c.name.trim().length > 0 && typeof c.value === 'string') {
        lines.push(`${c.name.trim()}=${c.value}`);
      }
    }
    return lines.join('\n');
  }

  /** 绑定当前受信任的 MoviePilot 实例根地址（用于同源凭据守卫）。 */
  setBaseUrl(url: string): void {
    this.sessionGeneration++;
    this.revokeSsePosts();
    this.closeSharedRcpSession();
    this.resetSessionAuxiliaryState();
    if (this.baseUrl !== url.trim()) {
      this.cookieJar.clear();
    }
    this.baseUrl = url.trim();
  }

  /** 同步已激活令牌；相同实例更换账号或重新认证也撤销此前请求。 */
  setSessionToken(token: string): void {
    this.sessionGeneration++;
    this.revokeSsePosts();
    this.closeSharedRcpSession();
    this.resetSessionAuxiliaryState();
    if (this.sessionToken !== token) {
      this.cookieJar.clear();
    }
    this.sessionToken = token;
  }

  /** 在首次异步操作前固定请求归属与失效回调。 */
  private captureSession(token: string): TransportSessionSnapshot {
    return {
      baseUrl: this.baseUrl, generation: this.sessionGeneration, sessionToken: this.sessionToken,
      requestToken: token, onAuthExpired: this.onAuthExpired
    };
  }

  /** 令牌值之外仍核对代次，覆盖同实例、同账号的注销后重新登录。 */
  private isCurrentSession(session: TransportSessionSnapshot): boolean {
    return session.generation === this.sessionGeneration && session.baseUrl === this.baseUrl &&
      session.sessionToken === this.sessionToken;
  }

  /** 阻止业务调用方将旧会话的成功载荷当作新会话数据消费。 */
  private requireCurrentSession(session: TransportSessionSnapshot): void {
    if (!this.isCurrentSession(session)) {
      throw new Error('会话已变化，请重新操作');
    }
  }

  /** 为二进制错误响应提取有限文本，保留 Rust 对普通与过期型 403 的区分。 */
  private authErrorText(result: string | Object): string {
    if (typeof result === 'string') { return result.substring(0, 4096); }
    if (result instanceof ArrayBuffer) {
      try {
        return util.TextDecoder.create('utf-8', { ignoreBOM: true })
          .decodeToString(new Uint8Array(result).subarray(0, 4096));
      } catch {
        return '';
      }
    }
    return '';
  }

  /** 设置是否信任自签名 HTTPS 证书。 */
  setAllowSelfSigned(allow: boolean): void {
    if (this.allowSelfSigned !== allow) {
      this.allowSelfSigned = allow;
      this.closeSharedRcpSession();
    }
  }

  /** 读取当前证书信任策略，供认证前置网关使用。 */
  isAllowSelfSigned(): boolean {
    return this.allowSelfSigned;
  }

  /** 撤销在途响应后清空 Cookie，避免注销后被旧 Set-Cookie 恢复。 */
  clearCookies(): void {
    this.sessionGeneration++;
    this.revokeSsePosts();
    this.closeSharedRcpSession();
    this.resetSessionAuxiliaryState();
    this.cookieJar.clear();
  }

  /** 会话撤销立即结束全部在途 POST；不等待系统网络回调，兼容旧代次的 0 状态。 */
  private revokeSsePosts(): void {
    this.activeSsePosts.forEach((revoke: () => void) => { revoke(); });
    this.activeSsePosts.clear();
  }

  /** HTTP 响应头不区分大小写，避免平台规范化方式改变 ACK 与 MIME 判断。 */
  private static sseHeader(headers: Object, name: string): string {
    const values = headers as Record<string, Object>;
    const keys = Object.keys(values);
    for (let i = 0; i < keys.length; i++) {
      if (keys[i].toLowerCase() === name) {
        const value = values[keys[i]];
        return value === undefined || value === null ? '' : String(value);
      }
    }
    return '';
  }

  /** 查询当前会话是否已取得指定资源 Cookie。 */
  hasCookie(name: string): boolean {
    return this.cookieJar.has(name);
  }

  /** 资源图片端点依赖独立 Cookie，不能将图片 401 直接当作账号失效。 */
  private static isResourceCookieImageEndpoint(url: string): boolean {
    return url.includes('/api/v1/system/img/') || url.includes('/api/v1/system/cache/image') ||
      url.includes('/api/v1/mediaserver/chapter-image');
  }

  /** 仅返回当前实例 Cookie；调用方仍需先检查同源边界。 */
  getCookieHeader(): string {
    const parts: string[] = [];
    this.cookieJar.forEach((value: string, key: string) => {
      parts.push(`${key}=${value}`);
    });
    return parts.join('; ');
  }

  /** 仅当候选 URL 严格同源于当前实例时返回已存储的 Cookie 请求头（含 `resource_token` 与 `CF_Authorization`），严禁跨源泄露。 */
  getCookieHeaderForUrl(url: string): string {
    if (!this.isSameOriginUrl(url)) {
      return '';
    }
    const base = this.getCookieHeader();
    const cfToken = this.cfAccessTokenProvider ? this.cfAccessTokenProvider(url).trim() : '';
    return cfToken.length > 0 ? RustCoreBridge.mergeCfAccessCookie(base, cfToken) : base;
  }

  /** 为同源请求安全附加 `Cookie: CF_Authorization=...`（保留现有同源 Cookie）与 `cf-access-token`，绝不覆盖 `Authorization`。 */
  private applyCloudflareHeaders(header: Record<string, string>, url: string): void {
    if (!this.isSameOriginUrl(url) || !this.cfAccessTokenProvider) {
      return;
    }
    const cfToken = this.cfAccessTokenProvider(url).trim();
    if (cfToken.length === 0) {
      return;
    }
    const existingCookie = header['Cookie'] ?? '';
    const merged = RustCoreBridge.mergeCfAccessCookie(existingCookie, cfToken);
    if (merged.length > 0) {
      header['Cookie'] = merged;
    }
    header['cf-access-token'] = cfToken;
  }

  /** 严格校验候选 URL 是否归属当前实例同源与子路径边界。 */
  isSameOriginUrl(candidateUrl: string): boolean {
    if (!this.baseUrl || !candidateUrl) {
      return false;
    }
    return RustCoreBridge.serverAddressContains(this.baseUrl, candidateUrl);
  }

  /** 只有仍属于已激活账号的请求可调用原失效回调，候选认证令牌不登出旧账号。 */
  private notifyAuthIfExpired(session: TransportSessionSnapshot, url: string, status: number, body: string): void {
    if (!this.isCurrentSession(session) || !session.requestToken || session.requestToken !== session.sessionToken ||
      !RustCoreBridge.serverAddressContains(session.baseUrl, url) || url.includes('/login/access-token')) {
      return;
    }
    if (RustCoreBridge.classifyAuthStatus(status, body) === 'logout') {
      if (session.onAuthExpired && session.onAuthExpired === this.onAuthExpired) {
        session.onAuthExpired();
      }
    }
  }

  /** 将服务 Cookie 提交到发起请求时的同源会话，忽略已撤销请求。 */
  private captureSetCookies(session: TransportSessionSnapshot, url: string, headerObj: Object | undefined, rawCookies: string = ''): void {
    if (!this.isCurrentSession(session) || !RustCoreBridge.serverAddressContains(session.baseUrl, url)) {
      return;
    }
    if (headerObj) {
      const headers = headerObj as Record<string, Object>;
      const raw = headers['set-cookie'] ?? headers['Set-Cookie'];
      if (raw) {
        const entries: string[] = Array.isArray(raw) ? (raw as string[]) : [String(raw)];
        for (let i = 0; i < entries.length; i++) {
          const lines = entries[i].split(/\r?\n/);
          for (let j = 0; j < lines.length; j++) {
            const firstPart = lines[j].split(';')[0].trim();
            const eqIdx = firstPart.indexOf('=');
            if (eqIdx > 0) {
              const name = firstPart.substring(0, eqIdx).trim();
              const val = firstPart.substring(eqIdx + 1).trim();
              if (name.length > 0) {
                this.cookieJar.set(name, val);
              }
            }
          }
        }
      }
    }
    if (rawCookies && rawCookies.trim().length > 0) {
      const lines = rawCookies.split(/\r?\n/);
      for (let i = 0; i < lines.length; i++) {
        const line = lines[i].trim();
        if (!line || line.startsWith('#')) { continue; }
        if (line.includes('\t')) {
          const cols = line.split('\t');
          if (cols.length >= 7 && cols[5].trim().length > 0) {
            this.cookieJar.set(cols[5].trim(), cols[6].trim());
            continue;
          }
        }
        const firstPart = line.split(';')[0].trim();
        const eqIdx = firstPart.indexOf('=');
        if (eqIdx > 0) {
          const name = firstPart.substring(0, eqIdx).trim();
          const val = firstPart.substring(eqIdx + 1).trim();
          if (name.length > 0) {
            this.cookieJar.set(name, val);
          }
        }
      }
    }
  }

  /** API 12 起通过 RCP 发送 PATCH，禁止自动重定向，旧版 HTTP 接口不支持此方法。 */
  private async executePatch(session: TransportSessionSnapshot, url: string,
    header: Record<string, string>, body: string): Promise<NativeHttpResponse> {
    const request = new rcp.Request(url, 'PATCH', header, body);
    request.configuration = {
      transfer: { autoRedirect: false, timeout: { connectMs: 15000, transferMs: 35000 } },
      security: { remoteValidation: this.allowSelfSigned ? 'skip' : 'system' }
    };
    const client = rcp.createSession();
    try {
      const response = await client.fetch(request);
      this.requireCurrentSession(session);
      this.captureSetCookies(session, url, response.headers);
      const text = response.toString() ?? '';
      this.notifyAuthIfExpired(session, url, response.statusCode, text);
      return { status: response.statusCode, body: text };
    } finally {
      client.close();
    }
  }

  /** 规范化响应头并提取 ETag，统一供 RCP 与 NetworkKit 路径复用。 */
  private static extractResponseHeaders(rawHeader: Object | undefined): [Record<string, string>, string | undefined] {
    let respEtag: string | undefined = undefined;
    const respHeaders: Record<string, string> = {};
    if (rawHeader) {
      const hRec = rawHeader as Record<string, Object>;
      const hKeys = Object.keys(hRec);
      for (let i = 0; i < hKeys.length; i++) {
        const v = hRec[hKeys[i]];
        if (v !== undefined && v !== null) {
          respHeaders[hKeys[i]] = String(v);
        }
      }
      const rawEtag = hRec['etag'] ?? hRec['ETag'];
      if (rawEtag !== undefined && rawEtag !== null) {
        const etagStr = String(rawEtag).trim();
        if (etagStr.length > 0) {
          respEtag = etagStr;
        }
      }
    }
    return [respHeaders, respEtag];
  }

  /** 通过共享持久化 `rcp.Session` 发送 REST 请求，复用 HTTP/2 与 TCP/TLS 连接池。 */
  private async executeWithRcp(
    rcpSession: rcp.Session,
    session: TransportSessionSnapshot,
    url: string,
    upper: string,
    header: Record<string, string>,
    body: string,
    readTimeoutMs: number
  ): Promise<NativeHttpResponse> {
    const reqContent: rcp.RequestContent | undefined = body.length > 0 ? body : undefined;
    const request = new rcp.Request(url, upper as rcp.HttpMethod, header as rcp.RequestHeaders, reqContent);
    request.configuration = {
      transfer: {
        autoRedirect: true,
        maxAutoRedirects: 10,
        timeout: { connectMs: 15000, transferMs: readTimeoutMs }
      },
      security: {
        remoteValidation: this.allowSelfSigned ? 'skip' : 'system'
      }
    };
    const response = await rcpSession.fetch(request);
    this.requireCurrentSession(session);
    this.captureSetCookies(
      session,
      url,
      response.headers as Object,
      NativeRcpTransport.formatRcpResponseCookies(response.cookies)
    );
    const text = response.toString() ?? '';
    this.notifyAuthIfExpired(session, url, response.statusCode, text);
    const extracted = NativeRcpTransport.extractResponseHeaders(response.headers as Object);
    return {
      status: response.statusCode,
      body: text,
      etag: extracted[1],
      headers: extracted[0]
    };
  }

  /** 执行 REST JSON / Form 请求，优先复用共享持久化 RCP 会话，慢业务可单独指定读超时。 */
  async execute(
    url: string,
    method: string = 'GET',
    token: string = '',
    body: string = '',
    contentType: string = 'application/json',
    extraHeaders?: Record<string, string>,
    readTimeoutMs: number = 35000
  ): Promise<NativeHttpResponse> {
    const session = this.captureSession(token);
    const header: Record<string, string> = {};
    header['Accept'] = 'application/json, text/plain, */*';
    const upper = method.toUpperCase();
    if (body.length > 0 || upper === 'POST' || upper === 'PUT') {
      header['Content-Type'] = contentType;
    }
    const sameOrigin = this.isSameOriginUrl(url);
    if (sameOrigin && token.length > 0) {
      header['Authorization'] = `Bearer ${token}`;
    }
    if (sameOrigin) {
      header['X-MoviePilot-Locale'] = this.requestLanguage;
      const cookieStr = this.getCookieHeader();
      if (cookieStr.length > 0) {
        header['Cookie'] = cookieStr;
      }
    }
    if (extraHeaders) {
      const keys = Object.keys(extraHeaders);
      for (let i = 0; i < keys.length; i++) {
        header[keys[i]] = extraHeaders[keys[i]];
      }
    }
    this.applyCloudflareHeaders(header, url);

    if (upper === 'PATCH') {
      if (!sameOrigin || !body.length) { throw new Error('任务更新地址或内容无效'); }
      return this.executePatch(session, url, header, body);
    }

    const rcpSession = this.getOrCreateRcpSession();
    if (rcpSession) {
      return this.executeWithRcp(rcpSession, session, url, upper, header, body, readTimeoutMs);
    }

    const client = http.createHttp();
    let httpMethod: http.RequestMethod = http.RequestMethod.GET;
    if (upper === 'POST') {
      httpMethod = http.RequestMethod.POST;
    } else if (upper === 'PUT') {
      httpMethod = http.RequestMethod.PUT;
    } else if (upper === 'DELETE') {
      httpMethod = http.RequestMethod.DELETE;
    }

    const reqOpts: http.HttpRequestOptions = {
      method: httpMethod,
      header: header,
      extraData: body.length > 0 ? body : undefined,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 15000,
      readTimeout: readTimeoutMs,
      usingCache: false
    };
    if (this.allowSelfSigned) {
      reqOpts.remoteValidation = 'skip';
    }

    try {
      const resp = await client.request(url, reqOpts);
      this.requireCurrentSession(session);
      this.captureSetCookies(session, url, resp.header, resp.cookies ?? '');
      const text = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result ?? '');
      this.notifyAuthIfExpired(session, url, resp.responseCode, text);
      const extracted = NativeRcpTransport.extractResponseHeaders(resp.header);
      return {
        status: resp.responseCode,
        body: text,
        etag: extracted[1],
        headers: extracted[0]
      };
    } finally {
      client.destroy();
    }
  }

  /** 对同会话并发 401 图片请求合并为单次 `/api/v1/media/source` 资源 Cookie 刷新，并带 2 秒冷却窗口。 */
  private refreshResourceCookieSingleFlight(
    session: TransportSessionSnapshot,
    token: string
  ): Promise<boolean> {
    if (!this.isCurrentSession(session) || session.baseUrl.length === 0) {
      return Promise.resolve(false);
    }
    const key = `${session.generation}|${session.baseUrl}|${token}`;
    if (
      this.lastCookieRefreshKey === key &&
      this.cookieJar.has('MoviePilot') &&
      (Date.now() - this.lastCookieRefreshMs) < NativeRcpTransport.COOKIE_REFRESH_COOLDOWN_MS
    ) {
      return Promise.resolve(true);
    }
    if (this.cookieRefreshInflight && this.cookieRefreshInflightKey === key) {
      return this.cookieRefreshInflight;
    }
    const refreshUrl = RustCoreBridge.buildV3EndpointUrl(session.baseUrl, ['media', 'source'], {});
    const task = this.runResourceCookieRefresh(session, refreshUrl, token, key);
    this.cookieRefreshInflight = task;
    this.cookieRefreshInflightKey = key;
    return task;
  }

  /** 执行单次资源 Cookie 刷新并在结束时释放单飞占位，避免多余微任务延迟。 */
  private async runResourceCookieRefresh(
    session: TransportSessionSnapshot,
    refreshUrl: string,
    token: string,
    key: string
  ): Promise<boolean> {
    try {
      const refreshResp = await this.execute(refreshUrl, 'GET', token);
      const ok = this.isCurrentSession(session) &&
        refreshResp.status >= 200 &&
        refreshResp.status < 300 &&
        this.cookieJar.has('MoviePilot');
      if (ok) {
        this.lastCookieRefreshKey = key;
        this.lastCookieRefreshMs = Date.now();
      }
      return ok;
    } catch {
      return false;
    } finally {
      if (this.cookieRefreshInflightKey === key) {
        this.cookieRefreshInflight = null;
        this.cookieRefreshInflightKey = '';
      }
    }
  }

  /** 拉取二进制图片资源（仅在同源时携带凭据，支持 `MoviePilot` 资源 Cookie 过期单飞自动刷新重试与外站短超时熔断）。 */
  async fetchBinary(url: string, token: string = '', fastExternalTimeout: boolean = false): Promise<ArrayBuffer | null> {
    return this.fetchBinaryInternal(url, token, true, fastExternalTimeout);
  }

  /** 图片响应限制为 8MB，复用共享持久化 RCP 连接池，Cookie 刷新重试仍保持同源边界。 */
  private async fetchBinaryInternal(
    url: string,
    token: string,
    allowCookieRefresh: boolean,
    fastExternalTimeout: boolean
  ): Promise<ArrayBuffer | null> {
    const session = this.captureSession(token);
    const header: Record<string, string> = {};
    header['Accept'] = 'image/avif, image/webp, image/apng, image/jpeg, image/png, image/*;q=0.8';
    const sameOrigin = this.isSameOriginUrl(url);
    const isResourceCookieImg = sameOrigin && NativeRcpTransport.isResourceCookieImageEndpoint(url);
    if (sameOrigin && token.length > 0 && !isResourceCookieImg) {
      header['Authorization'] = `Bearer ${token}`;
    }
    if (sameOrigin) {
      header['X-MoviePilot-Locale'] = this.requestLanguage;
      const cookieStr = this.getCookieHeader();
      if (cookieStr.length > 0) {
        header['Cookie'] = cookieStr;
      }
      this.applyCloudflareHeaders(header, url);
    }
    const connectMs = !sameOrigin && fastExternalTimeout ? 5000 : 12000;
    const readMs = !sameOrigin && fastExternalTimeout ? 15000 : 25000;
    let needCookieRefresh = false;

    const rcpSession = this.getOrCreateRcpSession();
    if (rcpSession) {
      try {
        const request = new rcp.Request(url, 'GET', header as rcp.RequestHeaders);
        request.configuration = {
          transfer: {
            autoRedirect: true,
            maxAutoRedirects: 10,
            timeout: { connectMs: connectMs, transferMs: readMs }
          },
          security: {
            remoteValidation: this.allowSelfSigned ? 'skip' : 'system'
          }
        };
        const resp = await rcpSession.fetch(request);
        if (!this.isCurrentSession(session)) { return null; }
        this.captureSetCookies(
          session,
          url,
          resp.headers as Object,
          NativeRcpTransport.formatRcpResponseCookies(resp.cookies)
        );
        if (resp.statusCode === 401 && sameOrigin && token.length > 0) {
          if (isResourceCookieImg && allowCookieRefresh && session.baseUrl.length > 0) {
            needCookieRefresh = true;
          } else if (!isResourceCookieImg) {
            this.notifyAuthIfExpired(session, url, 401, '');
          }
        } else if (resp.statusCode === 403) {
          const errText = resp.body instanceof ArrayBuffer
            ? this.authErrorText(resp.body)
            : (resp.toString() ?? '');
          this.notifyAuthIfExpired(session, url, 403, errText);
        } else if (resp.statusCode >= 200 && resp.statusCode < 300 && resp.body instanceof ArrayBuffer &&
          resp.body.byteLength > 0 && resp.body.byteLength <= 8 * 1024 * 1024) {
          if (!sameOrigin) { this.recordDirectImageSuccess(url); }
          return resp.body as ArrayBuffer;
        }
      } catch {
        if (!sameOrigin) { this.recordDirectImageFailure(url); }
        return null;
      }
    } else {
      const client = http.createHttp();
      const reqOpts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: header,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        maxLimit: 8 * 1024 * 1024,
        connectTimeout: connectMs,
        readTimeout: readMs,
        usingCache: !sameOrigin
      };
      if (this.allowSelfSigned) {
        reqOpts.remoteValidation = 'skip';
      }
      try {
        const resp = await client.request(url, reqOpts);
        if (!this.isCurrentSession(session)) { return null; }
        this.captureSetCookies(session, url, resp.header, resp.cookies ?? '');
        if (resp.responseCode === 401 && sameOrigin && token.length > 0) {
          if (isResourceCookieImg && allowCookieRefresh && session.baseUrl.length > 0) {
            needCookieRefresh = true;
          } else if (!isResourceCookieImg) {
            this.notifyAuthIfExpired(session, url, 401, '');
          }
        } else if (resp.responseCode === 403) {
          this.notifyAuthIfExpired(session, url, 403, this.authErrorText(resp.result));
        } else if (resp.responseCode >= 200 && resp.responseCode < 300 && resp.result instanceof ArrayBuffer &&
          resp.result.byteLength > 0 && resp.result.byteLength <= 8 * 1024 * 1024) {
          if (!sameOrigin) { this.recordDirectImageSuccess(url); }
          return resp.result as ArrayBuffer;
        }
      } catch {
        if (!sameOrigin) { this.recordDirectImageFailure(url); }
        return null;
      } finally {
        client.destroy();
      }
    }

    if (needCookieRefresh && this.isCurrentSession(session)) {
      const refreshed = await this.refreshResourceCookieSingleFlight(session, token);
      if (refreshed && this.isCurrentSession(session)) {
        return await this.fetchBinaryInternal(url, token, false, fastExternalTimeout);
      }
    }
    return null;
  }

  /**
   * 流式拉取受体积上限保护的同源二进制载荷（外挂字幕 <= 64MB / 90s、LRC 歌词 <= 2MB 与封面解码）：
   * - 强制不附带 `Range` / `If-Range` 头并声明 `Accept-Encoding: identity`，避免实时字体子集化上游返回 `200` 触发 `501`；
   * - 使用 `requestInStream` 分块校验字节数，突破系统 `request()` 默认 5MB 缓冲限制且在超限时即时截断防内存溢出。
   */
  async fetchBytesBounded(
    url: string,
    token: string = '',
    maxBytes: number = 67108864,
    readTimeoutMs: number = 45000
  ): Promise<ArrayBuffer | null> {
    if (!this.isSameOriginUrl(url) || maxBytes <= 0) {
      return null;
    }
    const session = this.captureSession(token);
    const client = http.createHttp();
    const header: Record<string, string> = {};
    header['Accept'] = '*/*';
    header['Accept-Encoding'] = 'identity';
    if (token.length > 0) {
      header['Authorization'] = `Bearer ${token}`;
    }
    const cookieStr = this.getCookieHeaderForUrl(url);
    if (cookieStr.length > 0) {
      header['Cookie'] = cookieStr;
    }
    this.applyCloudflareHeaders(header, url);

    let chunks: Uint8Array[] = [];
    let receivedBytes = 0;
    let exceededLimit = false;
    let authErrorSample = '';
    const errorDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });

    client.on('headersReceive', (hdr: Object) => {
      if (!this.isCurrentSession(session)) { return; }
      this.captureSetCookies(session, url, hdr);
      const rec = hdr as Record<string, Object>;
      const rawLen = rec['content-length'] ?? rec['Content-Length'];
      if (rawLen !== undefined && rawLen !== null) {
        const parsedLen = parseInt(String(rawLen).trim(), 10);
        if (Number.isFinite(parsedLen) && parsedLen > maxBytes) {
          exceededLimit = true;
          chunks = [];
        }
      }
    });

    client.on('dataReceive', (buf: ArrayBuffer) => {
      if (!this.isCurrentSession(session)) { return; }
      if (exceededLimit || !buf || buf.byteLength === 0) {
        return;
      }
      if (authErrorSample.length < 4096) {
        try {
          authErrorSample += errorDecoder.decodeToString(new Uint8Array(buf).subarray(0, 4096), { stream: true });
        } catch {
          // 二进制数据无需文本解码成功，完整字节仍照常接收。
        }
      }
      if (receivedBytes + buf.byteLength > maxBytes) {
        exceededLimit = true;
        chunks = [];
        return;
      }
      const copy = new Uint8Array(buf.byteLength);
      copy.set(new Uint8Array(buf));
      chunks.push(copy);
      receivedBytes += copy.byteLength;
    });

    const reqOpts: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 15000,
      readTimeout: Math.max(10000, Math.floor(readTimeoutMs)),
      maxLimit: Math.min(100 * 1024 * 1024, Math.max(5 * 1024 * 1024, maxBytes)),
      usingCache: false
    };
    if (this.allowSelfSigned) {
      reqOpts.remoteValidation = 'skip';
    }
    try {
      const code = await client.requestInStream(url, reqOpts);
      if (code === 401 || code === 403) {
        this.notifyAuthIfExpired(session, url, code, authErrorSample);
      }
      if (this.isCurrentSession(session) && !exceededLimit && code >= 200 && code < 300 && receivedBytes > 0 && receivedBytes <= maxBytes) {
        if (chunks.length === 1) {
          return chunks[0].buffer as ArrayBuffer;
        }
        const merged = new Uint8Array(receivedBytes);
        let offset = 0;
        for (let i = 0; i < chunks.length; i++) {
          merged.set(chunks[i], offset);
          offset += chunks[i].byteLength;
        }
        chunks = [];
        return merged.buffer as ArrayBuffer;
      }
      return null;
    } catch {
      return null;
    } finally {
      try {
        client.off('headersReceive');
        client.off('dataReceive');
      } catch {
        // ignore listener cleanup
      }
      client.destroy();
    }
  }

  /**
   * 按字节区间（`Range: bytes=start-end`）拉取音频头/尾元数据窗口：
   * 同源请求附加当前实例鉴权/Cookie/CF Access 头；跨源请求仅附加调用方显式提供的安全流头，绝不泄露主实例凭据。
   */
  async fetchByteRange(
    url: string,
    startByte: number,
    endInclusive: number,
    token: string = '',
    customHeaders?: Record<string, string>
  ): Promise<ByteRangeFetchResult | null> {
    const cleanUrl = (url ?? '').trim();
    if (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) {
      return null;
    }
    const maxAccept = Math.max(0, endInclusive - startByte + 1) + 4096;
    const session = this.captureSession(token);
    const client = http.createHttp();
    const header: Record<string, string> = {};
    header['Range'] = `bytes=${Math.max(0, Math.floor(startByte))}-${Math.max(0, Math.floor(endInclusive))}`;
    header['Accept'] = '*/*';
    header['Accept-Encoding'] = 'identity';

    if (this.isSameOriginUrl(cleanUrl)) {
      if (token.length > 0) {
        header['Authorization'] = `Bearer ${token}`;
      }
      const cookieStr = this.getCookieHeaderForUrl(cleanUrl);
      if (cookieStr.length > 0) {
        header['Cookie'] = cookieStr;
      }
      this.applyCloudflareHeaders(header, cleanUrl);
    } else if (customHeaders) {
      const keys = Object.keys(customHeaders);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const lower = k.trim().toLowerCase();
        const v = customHeaders[k];
        if (lower.length > 0 && v && v.length > 0 && lower !== 'range' && lower !== 'accept-encoding') {
          header[k] = v;
        }
      }
    }

    const reqOpts: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 12000,
      readTimeout: 25000,
      usingCache: false
    };
    if (this.allowSelfSigned) {
      reqOpts.remoteValidation = 'skip';
    }
    try {
      const resp = await client.request(cleanUrl, reqOpts);
      if (!this.isCurrentSession(session)) { return null; }
      this.notifyAuthIfExpired(session, cleanUrl, resp.responseCode, this.authErrorText(resp.result));
      if (this.isSameOriginUrl(cleanUrl)) {
        this.captureSetCookies(session, cleanUrl, resp.header, resp.cookies ?? '');
      }
      if ((resp.responseCode !== 206 && resp.responseCode !== 200) || !(resp.result instanceof ArrayBuffer)) {
        return null;
      }
      const rawBuf = resp.result as ArrayBuffer;
      if (rawBuf.byteLength === 0) {
        return null;
      }
      const outBuf = rawBuf.byteLength > maxAccept ? rawBuf.slice(0, maxAccept) : rawBuf;
      let totalSize = -1;
      const respHdr = resp.header as Record<string, string> | undefined;
      if (respHdr) {
        const hdrKeys = Object.keys(respHdr);
        for (let i = 0; i < hdrKeys.length; i++) {
          const hk = hdrKeys[i];
          const hl = hk.toLowerCase();
          if (hl === 'content-range') {
            const cr = String(respHdr[hk] ?? '');
            const slash = cr.lastIndexOf('/');
            if (slash >= 0) {
              const parsed = parseInt(cr.substring(slash + 1).trim(), 10);
              if (Number.isFinite(parsed) && parsed > 0) {
                totalSize = parsed;
              }
            }
          } else if (hl === 'content-length' && resp.responseCode === 200 && totalSize < 0) {
            const parsed = parseInt(String(respHdr[hk] ?? '').trim(), 10);
            if (Number.isFinite(parsed) && parsed > 0) {
              totalSize = parsed;
            }
          }
        }
      }
      return {
        data: outBuf,
        totalSize: totalSize,
        isPartial: resp.responseCode === 206
      };
    } catch {
      return null;
    } finally {
      client.destroy();
    }
  }

  /**
   * 流式下载同源二进制响应并直接落盘至沙盒临时文件（支持 `POST /api/v1/storage/download` 大体积音视频零内存膨胀缓存）。
   */
  async downloadToFile(
    url: string,
    method: string,
    token: string,
    body: string,
    destPath: string
  ): Promise<boolean> {
    if (!this.isSameOriginUrl(url) || !destPath) {
      return false;
    }
    let fileHandle: fileIo.File | null = null;
    try {
      fileHandle = fileIo.openSync(
        destPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.READ_WRITE
      );
    } catch {
      return false;
    }

    const session = this.captureSession(token);
    const client = http.createHttp();
    const header: Record<string, string> = {};
    header['Accept'] = '*/*';
    const upper = method.toUpperCase();
    if (body.length > 0 || upper === 'POST' || upper === 'PUT') {
      header['Content-Type'] = 'application/json; charset=utf-8';
    }
    if (token.length > 0) {
      header['Authorization'] = `Bearer ${token}`;
    }
    const cookieStr = this.getCookieHeaderForUrl(url);
    if (cookieStr.length > 0) {
      header['Cookie'] = cookieStr;
    }
    this.applyCloudflareHeaders(header, url);

    let writtenBytes = 0;
    let writeFailed = false;
    let errTextSample = '';
    const errDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });

    client.on('headersReceive', (hdr: Object) => {
      if (!this.isCurrentSession(session)) { return; }
      this.captureSetCookies(session, url, hdr);
    });
    client.on('dataReceive', (buf: ArrayBuffer) => {
      if (!this.isCurrentSession(session)) { return; }
      if (writeFailed || !fileHandle) {
        return;
      }
      if (writtenBytes < 2048 && buf.byteLength <= 4096) {
        try {
          errTextSample += errDecoder.decodeToString(new Uint8Array(buf), { stream: true });
        } catch {
          // ignore binary decode
        }
      }
      try {
        fileIo.writeSync(fileHandle.fd, buf);
        writtenBytes += buf.byteLength;
      } catch {
        writeFailed = true;
      }
    });

    const streamOpts: http.HttpRequestOptions = {
      method: upper === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: header,
      extraData: body.length > 0 ? body : undefined,
      connectTimeout: 20000,
      readTimeout: 300000,
      usingCache: false
    };
    if (this.allowSelfSigned) {
      streamOpts.remoteValidation = 'skip';
    }

    let ok = false;
    try {
      const code = await client.requestInStream(url, streamOpts);
      if (code === 401 || code === 403) {
        this.notifyAuthIfExpired(session, url, code, errTextSample);
      }
      ok = this.isCurrentSession(session) && !writeFailed && code >= 200 && code < 300 && writtenBytes > 0;
    } catch {
      ok = false;
    } finally {
      try {
        client.off('headersReceive');
        client.off('dataReceive');
      } catch {
        // ignore listener cleanup
      }
      client.destroy();
      if (fileHandle) {
        try {
          fileIo.closeSync(fileHandle.fd);
        } catch {
          // ignore close error
        }
      }
      if (!ok) {
        try {
          fileIo.unlinkSync(destPath);
        } catch {
          // ignore unlink error
        }
      }
    }
    return ok;
  }

  /** 上传 Multipart 二进制文件（同源凭据守卫）。 */
  async uploadMultipart(
    url: string,
    token: string,
    fieldName: string,
    fileName: string,
    mimeType: string,
    bytes: Uint8Array,
    formFields: Record<string, string> = {}
  ): Promise<NativeHttpResponse> {
    const boundary = `----MPHarmonyBoundary${Date.now()}`;
    const encoder = new util.TextEncoder();
    const safeName = fileName.replace(/"/g, '_');
    let formPrefix = '';
    const fieldNames = Object.keys(formFields);
    for (let i = 0; i < fieldNames.length; i++) {
      const key = fieldNames[i];
      const value = formFields[key] ?? '';
      formPrefix += `--${boundary}\r\nContent-Disposition: form-data; name="${key}"\r\n\r\n${value}\r\n`;
    }
    const headStr = `${formPrefix}--${boundary}\r\nContent-Disposition: form-data; name="${fieldName}"; filename="${safeName}"\r\nContent-Type: ${mimeType}\r\n\r\n`;
    const tailStr = `\r\n--${boundary}--\r\n`;
    const headBytes = encoder.encodeInto(headStr);
    const tailBytes = encoder.encodeInto(tailStr);
    const combined = new Uint8Array(headBytes.length + bytes.length + tailBytes.length);
    combined.set(headBytes, 0);
    combined.set(bytes, headBytes.length);
    combined.set(tailBytes, headBytes.length + bytes.length);

    const session = this.captureSession(token);
    const client = http.createHttp();
    const header: Record<string, string> = {};
    header['Accept'] = 'application/json, */*';
    header['Content-Type'] = `multipart/form-data; boundary=${boundary}`;
    const sameOrigin = this.isSameOriginUrl(url);
    if (sameOrigin && token.length > 0) {
      header['Authorization'] = `Bearer ${token}`;
    }
    if (sameOrigin) {
      header['X-MoviePilot-Locale'] = this.requestLanguage;
      const cookieStr = this.getCookieHeader();
      if (cookieStr.length > 0) {
        header['Cookie'] = cookieStr;
      }
      this.applyCloudflareHeaders(header, url);
    }

    const reqOpts: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: header,
      extraData: combined.buffer,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 20000,
      readTimeout: 60000,
      usingCache: false
    };
    if (this.allowSelfSigned) {
      reqOpts.remoteValidation = 'skip';
    }

    try {
      const resp = await client.request(url, reqOpts);
      this.requireCurrentSession(session);
      this.captureSetCookies(session, url, resp.header);
      const text = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result ?? '');
      this.notifyAuthIfExpired(session, url, resp.responseCode, text);
      return { status: resp.responseCode, body: text };
    } finally {
      client.destroy();
    }
  }

  /** 兼容既有异步签名，完整终态与显式取消能力由 startSsePost 提供。 */
  async streamSsePost(
    url: string,
    token: string,
    payloadJson: string,
    extraHeaders: Record<string, string>,
    onEvent: (ev: SseEventChunk) => void
  ): Promise<number> {
    return this.startSsePost(url, token, payloadJson, extraHeaders, onEvent).completion;
  }

  /**
   * 登记可撤销 POST SSE：UTF-8 与分帧分别保真，回调异常归入 Promise，终态仅清理一次。
   * 系统 requestInStream 在 dataEnd 后才返回 HTTP 状态；实时帧仅能先按 Content-Type 门禁。
   */
  startSsePost(
    url: string,
    token: string,
    payloadJson: string,
    extraHeaders: Record<string, string>,
    onEvent: (ev: SseEventChunk) => void
  ): NativeSsePostRequest {
    const session = this.captureSession(token);
    const client = http.createHttp();
    const requestID = this.nextSsePostID++;
    const header: Record<string, string> = {};
    header['Accept'] = 'text/event-stream';
    header['Content-Type'] = 'application/json';
    const sameOrigin = this.isSameOriginUrl(url);
    if (sameOrigin && token.length > 0) {
      header['Authorization'] = `Bearer ${token}`;
    }
    if (sameOrigin) {
      header['X-MoviePilot-Locale'] = this.requestLanguage;
      const cookieStr = this.getCookieHeader();
      if (cookieStr.length > 0) { header['Cookie'] = cookieStr; }
      this.applyCloudflareHeaders(header, url);
    }
    const keys = Object.keys(extraHeaders);
    for (let i = 0; i < keys.length; i++) { header[keys[i]] = extraHeaders[keys[i]]; }
    const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    const parser = new NativeSseParser(1024 * 1024);
    let disposed = false;
    let headerSeen = false;
    let isSse = false;
    let controlHeader = '';
    let receivedBytes = 0;
    let authErrorSample = '';
    let preheaderDecoded = '';
    let resolveCompletion: (code: number) => void = (_code: number) => {};
    let rejectCompletion: (error: Error) => void = (_error: Error) => {};
    const completion = new Promise<number>((resolve, reject) => {
      resolveCompletion = resolve;
      rejectCompletion = reject;
    });
    // 句柄可先保存后等待；标记拒绝已观察，但不改变调用方 await 原 Promise 的失败语义。
    completion.catch(() => {});

    const settle = (code: number, error: Error | null, authStatus: number = 0): void => {
      if (disposed) { return; }
      disposed = true;
      preheaderDecoded = '';
      this.activeSsePosts.delete(requestID);
      try { client.off('headersReceive'); } catch { /* 其他监听仍须分别释放。 */ }
      try { client.off('dataReceive'); } catch { /* 网络栈可已自动结束。 */ }
      try { client.destroy(); } catch { /* 终态仍须完成，不能再次销毁。 */ }
      if (authStatus > 0) {
        // 先撤销自身登记，认证回调更换会话时不会把本次 HTTP 错误改为状态 0。
        try { this.notifyAuthIfExpired(session, url, authStatus, authErrorSample); } catch { /* 回调异常不逃逸到系统线程。 */ }
      }
      if (error) { rejectCompletion(error); } else { resolveCompletion(code); }
    };
    const revoke = (): void => { settle(0, null); };
    const cancel = (): void => { settle(0, new Error('SSE_CANCELLED')); };
    this.activeSsePosts.set(requestID, revoke);

    const deliver = (frames: NativeSseFrame[]): void => {
      for (let i = 0; i < frames.length; i++) {
        if (disposed || !this.isCurrentSession(session)) { return; }
        const frame = frames[i];
        onEvent({ event: frame.event, data: frame.data, id: frame.id,
          isDone: frame.isDone, controlHeader: controlHeader.length > 0 ? controlHeader : undefined });
      }
    };
    const consume = (text: string): void => {
      if (authErrorSample.length < 4096) {
        authErrorSample += text.substring(0, 4096 - authErrorSample.length);
      }
      // 接口未承诺响应头与正文回调的先后；头前正文仍受累计 8 MiB 字节上限约束。
      if (!headerSeen) {
        preheaderDecoded += text;
        return;
      }
      if (isSse) { deliver(parser.push(text)); }
    };
    client.on('headersReceive', (headers: Object) => {
      if (disposed || !this.isCurrentSession(session)) { return; }
      try {
        this.captureSetCookies(session, url, headers);
        const mime = NativeRcpTransport.sseHeader(headers, 'content-type').split(';')[0].trim().toLowerCase();
        isSse = mime === 'text/event-stream';
        // 在释放任何缓冲首帧前验证响应，不允许缺少确认头的旧服务冒充版本 2。
        if (isSse && extraHeaders['X-MoviePilot-Agent-History'] === '2' &&
          (Object.keys(headers).filter((key: string): boolean => key.toLowerCase() === 'x-moviepilot-agent-history').length !== 1 ||
          NativeRcpTransport.sseHeader(headers, 'x-moviepilot-agent-history') !== '2')) throw new Error('SSE_HISTORY_INVALID');
        controlHeader = NativeRcpTransport.sseHeader(headers, 'x-moviepilot-agent-control');
        headerSeen = true;
      } catch {
        settle(0, new Error('SSE_HEADERS_INVALID'));
        return;
      }
      const pending = preheaderDecoded;
      preheaderDecoded = '';
      if (isSse && pending.length > 0) {
        try {
          deliver(parser.push(pending));
        } catch {
          settle(0, new Error('SSE_EVENT_INVALID'));
        }
      }
    });
    client.on('dataReceive', (buffer: ArrayBuffer) => {
      if (disposed || !this.isCurrentSession(session)) { return; }
      try {
        receivedBytes += buffer.byteLength;
        if (receivedBytes > 8 * 1024 * 1024) {
          settle(0, new Error('SSE_RESPONSE_TOO_LARGE'));
          return;
        }
        consume(decoder.decodeToString(new Uint8Array(buffer), { stream: true }));
      } catch {
        settle(0, new Error('SSE_EVENT_INVALID'));
      }
    });
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST, header: header, extraData: payloadJson,
      connectTimeout: 20000, readTimeout: 180000, usingCache: false
    };
    if (this.allowSelfSigned) { options.remoteValidation = 'skip'; }
    try {
      client.requestInStream(url, options).then((code: number) => {
        if (disposed) { return; }
        if (!this.isCurrentSession(session)) { revoke(); return; }
        try {
          const tail = decoder.decodeToString(new Uint8Array(0), { stream: false });
          if (authErrorSample.length < 4096) {
            authErrorSample += tail.substring(0, 4096 - authErrorSample.length);
          }
          if (code < 200 || code >= 300) {
            settle(0, new Error(`SSE_HTTP_${code}`), code);
            return;
          }
          if (!isSse) {
            settle(0, new Error('SSE_CONTENT_TYPE_INVALID'));
            return;
          }
          deliver(parser.push(tail));
          if (disposed) { return; }
          deliver(parser.finish());
          if (!disposed) { settle(code, null); }
        } catch {
          settle(0, new Error('SSE_EVENT_INVALID'));
        }
      }).catch(() => {
        if (disposed) { return; }
        if (!this.isCurrentSession(session)) { revoke(); return; }
        settle(0, new Error('SSE_NETWORK_ERROR'));
      });
    } catch {
      settle(0, new Error('SSE_NETWORK_ERROR'));
    }
    return { completion: completion, cancel: cancel };
  }

  /**
   * 发起受 `verify_resource_token` 保护的同源资源 Cookie GET SSE 流（如 `/api/v1/search/title/stream`）：
   * - 仅对同源目标附带资源 Cookie、`X-MoviePilot-Locale` 与 Cloudflare 头，不外泄主 Bearer Token；
   * - 实时解析 UTF-8 分块与 `text/event-stream` MIME 校验；
   * - 遇到 HTTP 401 时抛出 `SSE_RESOURCE_UNAUTHORIZED` 交由上层单次续签资源 Cookie 重试，不强制登出主会话。
   */
  startResourceSseGet(
    url: string,
    token: string,
    extraHeaders: Record<string, string>,
    onEvent: (ev: SseEventChunk) => void
  ): NativeSsePostRequest {
    const session = this.captureSession(token);
    const client = http.createHttp();
    const requestID = this.nextSsePostID++;
    const header: Record<string, string> = {};
    header['Accept'] = 'text/event-stream';
    header['Cache-Control'] = 'no-store';
    const sameOrigin = this.isSameOriginUrl(url);
    if (sameOrigin) {
      header['X-MoviePilot-Locale'] = this.requestLanguage;
      const cookieStr = this.getCookieHeader();
      if (cookieStr.length > 0) { header['Cookie'] = cookieStr; }
      this.applyCloudflareHeaders(header, url);
    }
    const keys = Object.keys(extraHeaders);
    for (let i = 0; i < keys.length; i++) { header[keys[i]] = extraHeaders[keys[i]]; }
    const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    const parser = new NativeSseParser(4 * 1024 * 1024);
    let disposed = false;
    let headerSeen = false;
    let isSse = false;
    let receivedBytes = 0;
    let preheaderDecoded = '';
    let resolveCompletion: (code: number) => void = (_code: number) => {};
    let rejectCompletion: (error: Error) => void = (_error: Error) => {};
    const completion = new Promise<number>((resolve, reject) => {
      resolveCompletion = resolve;
      rejectCompletion = reject;
    });
    completion.catch(() => {});

    const settle = (code: number, error: Error | null): void => {
      if (disposed) { return; }
      disposed = true;
      preheaderDecoded = '';
      this.activeSsePosts.delete(requestID);
      try { client.off('headersReceive'); } catch { /* 其他监听仍须分别释放。 */ }
      try { client.off('dataReceive'); } catch { /* 网络栈可已自动结束。 */ }
      try { client.destroy(); } catch { /* 终态仍须完成，不能再次销毁。 */ }
      if (error) { rejectCompletion(error); } else { resolveCompletion(code); }
    };
    const revoke = (): void => { settle(0, null); };
    const cancel = (): void => { settle(0, new Error('SSE_CANCELLED')); };
    this.activeSsePosts.set(requestID, revoke);

    const deliver = (frames: NativeSseFrame[]): void => {
      for (let i = 0; i < frames.length; i++) {
        if (disposed || !this.isCurrentSession(session)) { return; }
        const frame = frames[i];
        onEvent({
          event: frame.event,
          data: frame.data,
          id: frame.id,
          isDone: frame.isDone
        });
      }
    };
    const consume = (text: string): void => {
      if (!headerSeen) {
        preheaderDecoded += text;
        return;
      }
      if (isSse) { deliver(parser.push(text)); }
    };

    client.on('headersReceive', (headers: Object) => {
      if (disposed || !this.isCurrentSession(session)) { return; }
      try {
        this.captureSetCookies(session, url, headers);
        const mime = NativeRcpTransport.sseHeader(headers, 'content-type').split(';')[0].trim().toLowerCase();
        isSse = mime === 'text/event-stream';
        headerSeen = true;
      } catch {
        settle(0, new Error('SSE_HEADERS_INVALID'));
        return;
      }
      const pending = preheaderDecoded;
      preheaderDecoded = '';
      if (isSse && pending.length > 0) {
        try {
          deliver(parser.push(pending));
        } catch {
          settle(0, new Error('SSE_EVENT_INVALID'));
        }
      }
    });
    client.on('dataReceive', (buffer: ArrayBuffer) => {
      if (disposed || !this.isCurrentSession(session)) { return; }
      try {
        receivedBytes += buffer.byteLength;
        if (receivedBytes > 24 * 1024 * 1024) {
          settle(0, new Error('SSE_RESPONSE_TOO_LARGE'));
          return;
        }
        consume(decoder.decodeToString(new Uint8Array(buffer), { stream: true }));
      } catch {
        settle(0, new Error('SSE_EVENT_INVALID'));
      }
    });

    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 20000,
      readTimeout: 180000,
      usingCache: false
    };
    if (this.allowSelfSigned) { options.remoteValidation = 'skip'; }
    try {
      client.requestInStream(url, options).then((code: number) => {
        if (disposed) { return; }
        if (!this.isCurrentSession(session)) { revoke(); return; }
        try {
          const tail = decoder.decodeToString(new Uint8Array(0), { stream: false });
          if (code === 401) {
            settle(0, new Error('SSE_RESOURCE_UNAUTHORIZED'));
            return;
          }
          if (code < 200 || code >= 300) {
            settle(0, new Error(`SSE_HTTP_${code}`));
            return;
          }
          if (!isSse) {
            settle(0, new Error('SSE_CONTENT_TYPE_INVALID'));
            return;
          }
          deliver(parser.push(tail));
          if (disposed) { return; }
          deliver(parser.finish());
          if (!disposed) { settle(code, null); }
        } catch {
          settle(0, new Error('SSE_EVENT_INVALID'));
        }
      }).catch(() => {
        if (disposed) { return; }
        if (!this.isCurrentSession(session)) { revoke(); return; }
        settle(0, new Error('SSE_NETWORK_ERROR'));
      });
    } catch {
      settle(0, new Error('SSE_NETWORK_ERROR'));
    }
    return { completion: completion, cancel: cancel };
  }

  /**
   * 发起真实 SSE 流式 GET 请求并返回取消函数，用于 `/system/progress/{type}` 进度订阅。
   */
  startSseGet(
    url: string,
    token: string,
    extraHeaders: Record<string, string>,
    onEvent: (ev: SseEventChunk) => void
  ): () => void {
    const session = this.captureSession(token);
    const client = http.createHttp();
    const header: Record<string, string> = {};
    header['Accept'] = 'text/event-stream, application/json, */*';
    const sameOrigin = this.isSameOriginUrl(url);
    if (sameOrigin && token.length > 0) {
      header['Authorization'] = `Bearer ${token}`;
    }
    if (sameOrigin) {
      header['X-MoviePilot-Locale'] = this.requestLanguage;
      const cookieStr = this.getCookieHeader();
      if (cookieStr.length > 0) {
        header['Cookie'] = cookieStr;
      }
      this.applyCloudflareHeaders(header, url);
    }
    const keys = Object.keys(extraHeaders);
    for (let i = 0; i < keys.length; i++) {
      header[keys[i]] = extraHeaders[keys[i]];
    }

    const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    let pending = '';
    let dataLines: string[] = [];
    let disposed = false;
    let authErrorSample = '';

    const flushEvent = () => {
      if (dataLines.length === 0) { return; }
      const joined = dataLines.join('\n').trim();
      dataLines = [];
      if (!disposed && this.isCurrentSession(session) && joined.length > 0 && joined !== '[DONE]') {
        onEvent({ event: 'message', data: joined });
      }
    };

    const consumeLines = (text: string) => {
      pending += text;
      const lines = pending.split('\n');
      pending = lines.pop() ?? '';
      for (let i = 0; i < lines.length; i++) {
        const line = lines[i].replace(/\r$/, '');
        if (line.length === 0) {
          flushEvent();
        } else if (line.startsWith('data:')) {
          dataLines.push(line.substring(5).trim());
        }
      }
    };

    client.on('headersReceive', (hdr: Object) => {
      if (disposed || !this.isCurrentSession(session)) { return; }
      this.captureSetCookies(session, url, hdr);
    });
    client.on('dataReceive', (buf: ArrayBuffer) => {
      if (disposed || !this.isCurrentSession(session)) { return; }
      const chunkStr = decoder.decodeToString(new Uint8Array(buf), { stream: true });
      if (authErrorSample.length < 4096) {
        authErrorSample += chunkStr.substring(0, 4096 - authErrorSample.length);
      }
      consumeLines(chunkStr);
    });

    const streamOpts: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 20000,
      readTimeout: 300000,
      usingCache: false
    };
    if (this.allowSelfSigned) {
      streamOpts.remoteValidation = 'skip';
    }

    client.requestInStream(url, streamOpts).then((code: number) => {
      if (disposed || !this.isCurrentSession(session)) { return; }
      if (pending.length > 0) {
        consumeLines('\n');
      }
      flushEvent();
      this.notifyAuthIfExpired(session, url, code, authErrorSample);
    }).catch(() => {
      // 取消或网络中断均静默结束
    });

    return () => {
      disposed = true;
      try {
        client.off('headersReceive');
        client.off('dataReceive');
      } catch {
        // ignore listener cleanup
      }
      try {
        client.destroy();
      } catch {
        // ignore client cleanup
      }
    };
  }

  /** 兼容旧签名：指向真实 V3 `/api/v1/message/agent/stream`。 */
  async streamAgentSse(
    baseUrl: string,
    token: string,
    prompt: string,
    onChunk: (delta: string) => void
  ): Promise<void> {
    this.setBaseUrl(baseUrl);
    this.setSessionToken(token);
    const url = RustCoreBridge.buildV3EndpointUrl(baseUrl, ['message', 'agent', 'stream']);
    const payload = JSON.stringify({
      text: prompt,
      session_id: 'harmony-default',
      files: [],
      images: []
    });
    await this.streamSsePost(
      url,
      token,
      payload,
      { 'X-MoviePilot-Agent-Interaction': '1' },
      (ev: SseEventChunk) => onChunk(ev.data)
    );
  }
}
