import { http } from '@kit.NetworkKit';

/**
 * Apple TV 局域网免密扫码配对目标。
 * 严格限制目标必须位于私有局域网 IPv4、回环地址或 `.local` 域名且携带一次性配对令牌，
 * 防止公网恶意二维码套取当前会话访问令牌。
 */
export interface TvPairingTarget {
  host: string;
  port: number;
  token: string;
  pairingCode: string;
  displayEndpoint: string;
  displayCode: string;
  submitUrl: string;
}

export interface TvPairingOutcome {
  ok: boolean;
  message: string;
}

/** 仅允许局域网私有 IPv4（RFC 1918 / 链路本地 / 回环）与局域网 `.local` 主机名。 */
export function isLocalTvPairingHost(host: string): boolean {
  const lower = host.trim().toLowerCase();
  if (!lower) { return false; }
  if (lower === 'localhost') { return true; }
  if (/^[a-z0-9.-]+\.local$/.test(lower) && lower.length > 6) { return true; }
  const parts = lower.split('.');
  if (parts.length !== 4) { return false; }
  const nums: number[] = [];
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i];
    if (!/^\d{1,3}$/.test(p)) { return false; }
    const v = Number.parseInt(p, 10);
    if (Number.isNaN(v) || v < 0 || v > 255) { return false; }
    nums.push(v);
  }
  const a = nums[0];
  const b = nums[1];
  return a === 10 ||
    a === 127 ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168);
}

/** 解析并校验 Apple TV 配对二维码链接（如 `http://192.168.1.50:54321/pair?t=<token>&code=483-735`）。 */
export function parseTvPairingTarget(raw: string): TvPairingTarget | null {
  const trimmed = raw.trim();
  if (!trimmed) { return null; }
  const match = /^http:\/\/([^\/?#:@]+):(\d{4,5})\/pair\/?(?:\?([^#]*))?$/i.exec(trimmed);
  if (!match) { return null; }
  const host = match[1].toLowerCase();
  const port = Number.parseInt(match[2], 10);
  if (!isLocalTvPairingHost(host) || Number.isNaN(port) || port < 1024 || port > 65535) {
    return null;
  }

  const queryStr = match[3] || '';
  let token = '';
  let rawCode = '';
  if (queryStr.length > 0) {
    const pairs = queryStr.split('&');
    for (let i = 0; i < pairs.length; i++) {
      const idx = pairs[i].indexOf('=');
      if (idx <= 0) { continue; }
      const key = decodeURIComponent(pairs[i].substring(0, idx));
      const val = decodeURIComponent(pairs[i].substring(idx + 1)).trim();
      if (key === 't') { token = val; }
      if (key === 'code') { rawCode = val; }
    }
  }
  if (!/^[A-Za-z0-9_-]{16,128}$/.test(token)) { return null; }

  const digits = rawCode.replace(/\D/g, '');
  const displayCode = digits.length === 6 ? `${digits.substring(0, 3)} - ${digits.substring(3)}` : rawCode;
  return {
    host: host,
    port: port,
    token: token,
    pairingCode: rawCode,
    displayEndpoint: `${host}:${port}`,
    displayCode: displayCode,
    submitUrl: `http://${host}:${port}/pair/submit`
  };
}

/** 向局域网 Apple TV 配对端点提交当前实例与访问令牌。 */
export async function submitTvPairingAuthorization(
  target: TvPairingTarget,
  serverUrl: string,
  accessToken: string
): Promise<TvPairingOutcome> {
  if (!isLocalTvPairingHost(target.host)) {
    return { ok: false, message: '仅允许向同一局域网内的 Apple TV 发起免密配对' };
  }
  const cleanServer = serverUrl.trim().replace(/\/+$/, '');
  if (!cleanServer || !accessToken.trim()) {
    return { ok: false, message: '当前登录会话无效，请重新登录后重试' };
  }
  const client = http.createHttp();
  try {
    const payload: Record<string, string> = {};
    payload['token'] = target.token;
    payload['server'] = cleanServer;
    payload['access_token'] = accessToken;
    const header: Record<string, string> = {};
    header['Content-Type'] = 'application/json';
    const reqOpts: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: header,
      extraData: JSON.stringify(payload),
      connectTimeout: 10000,
      readTimeout: 10000,
      expectDataType: http.HttpDataType.STRING
    };
    const resp = await client.request(target.submitUrl, reqOpts);
    const text = typeof resp.result === 'string' ? resp.result : '';
    let parsedOk = false;
    let parsedMsg = '';
    try {
      const obj = JSON.parse(text) as Record<string, Object>;
      parsedOk = obj['ok'] === true;
      if (typeof obj['message'] === 'string') { parsedMsg = String(obj['message']).trim(); }
    } catch {
      parsedOk = false;
    }
    if (resp.responseCode >= 200 && resp.responseCode < 300 && parsedOk) {
      return { ok: true, message: '' };
    }
    if (resp.responseCode === 403) {
      return { ok: false, message: '配对二维码已过期，请在 Apple TV 上刷新二维码后重新扫描' };
    }
    return { ok: false, message: parsedMsg || 'Apple TV 验证失败，请刷新电视二维码后重试' };
  } catch {
    return { ok: false, message: '无法连接到 Apple TV，请确认手机与电视位于同一局域网' };
  } finally {
    client.destroy();
  }
}
