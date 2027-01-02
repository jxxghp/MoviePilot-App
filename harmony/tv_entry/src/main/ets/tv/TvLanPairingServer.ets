import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';

/** 局域网扫码配对会话信息。 */
export interface TvLanPairingInfo {
  pairingUrl: string;
  displayCode: string;
  compactCode: string;
  endpoint: string;
}

/** 局域网扫码配对授权回调结果。 */
export interface TvLanPairingResult {
  ok: boolean;
  message: string;
}

/**
 * 鸿蒙智慧屏局域网免密扫码配对 HTTP 服务（与 Apple TV / Android TV 协议 100% 一致）：
 * - GET /pair?t=<token>&code=<code6>：手机系统相机直接扫码时的网页兜底入口（支持地址+用户名+密码登录及可选访问令牌）
 * - POST /pair/submit：接收手机端 MoviePilot App 提交的 { token, server, access_token } 或网页端提交的 { token, server, username, password }
 * 一次性令牌授权成功后立即作废，并基于原始 UTF-8 字节长度精确解析 Content-Length。
 */
export class TvLanPairingServer {
  private static readonly MAX_REQUEST_BYTES: number = 65536;
  private server: socket.TCPSocketServer | null = null;
  private activeClients: Set<socket.TCPSocketConnection> = new Set<socket.TCPSocketConnection>();
  private activeToken: string = '';
  private activeCompactCode: string = '';
  private onAuthorized: (serverUrl: string, accessToken: string) => Promise<TvLanPairingResult>;
  private onCredentialsLogin?: (serverUrl: string, username: string, password: string) => Promise<TvLanPairingResult>;

  constructor(
    onAuthorized: (serverUrl: string, accessToken: string) => Promise<TvLanPairingResult>,
    onCredentialsLogin?: (serverUrl: string, username: string, password: string) => Promise<TvLanPairingResult>
  ) {
    this.onAuthorized = onAuthorized;
    this.onCredentialsLogin = onCredentialsLogin;
  }

  private static randomHex(len: number): string {
    const chars = '0123456789abcdef';
    let out = '';
    for (let i = 0; i < len; i++) {
      out += chars.charAt(Math.floor(Math.random() * chars.length));
    }
    return out;
  }

  private static randomSixDigits(): string {
    const n = Math.floor(100000 + Math.random() * 900000);
    return String(n);
  }

  /** 查找 HTTP 头部结束标记 `\r\n\r\n` 在原始字节数组中的起始下标。 */
  private static findHeaderEndIndex(bytes: Uint8Array): number {
    for (let i = 0; i <= bytes.byteLength - 4; i++) {
      if (bytes[i] === 13 && bytes[i + 1] === 10 && bytes[i + 2] === 13 && bytes[i + 3] === 10) {
        return i;
      }
    }
    return -1;
  }

  /** 合并两段原始字节缓冲区。 */
  private static concatBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
    if (a.byteLength === 0) {
      return b;
    }
    if (b.byteLength === 0) {
      return a;
    }
    const merged = new Uint8Array(a.byteLength + b.byteLength);
    merged.set(a, 0);
    merged.set(b, a.byteLength);
    return merged;
  }

  /** 只公布实际绑定成功的局域网端口。 */
  async start(preferredHost: string): Promise<TvLanPairingInfo> {
    await this.stop();
    const token = TvLanPairingServer.randomHex(32);
    const digits = TvLanPairingServer.randomSixDigits();
    const compactCode = `${digits.substring(0, 3)}-${digits.substring(3)}`;
    const displayCode = `${digits.substring(0, 3)} - ${digits.substring(3)}`;
    this.activeToken = token;
    this.activeCompactCode = compactCode;

    let boundPort = 0;
    try {
      const srv = socket.constructTCPSocketServerInstance();
      await srv.listen({ address: '0.0.0.0', port: 0, family: 1 });
      const localAddr = await srv.getLocalAddress();
      if (localAddr && localAddr.port !== undefined && localAddr.port > 0) {
        boundPort = localAddr.port;
      }
      srv.on('connect', (client: socket.TCPSocketConnection) => {
        this.attachClient(client);
      });
      this.server = srv;
    } catch {
      await this.stop();
      throw new Error('配对服务启动失败');
    }

    const host = preferredHost.trim();
    if (!host || !boundPort) {
      await this.stop();
      throw new Error('配对地址不可用');
    }
    const url = `http://${host}:${boundPort}/pair?t=${token}&code=${compactCode}`;
    return {
      pairingUrl: url,
      displayCode: displayCode,
      compactCode: compactCode,
      endpoint: `${host}:${boundPort}`
    };
  }

  /** 停止监听并彻底关闭所有活跃客户端与服务端 Socket，防止端口泄漏。 */
  async stop(): Promise<void> {
    this.activeToken = '';
    this.activeCompactCode = '';
    const clients = Array.from(this.activeClients);
    this.activeClients.clear();
    for (let i = 0; i < clients.length; i++) {
      const c = clients[i];
      try { c.off('message'); } catch { /* ignore */ }
      try { c.off('close'); } catch { /* ignore */ }
      try { c.off('error'); } catch { /* ignore */ }
      try { await c.close(); } catch { /* ignore */ }
    }
    const srv = this.server;
    this.server = null;
    if (srv) {
      try { srv.off('connect'); } catch { /* ignore */ }
      try { srv.off('error'); } catch { /* ignore */ }
      try {
        await srv.close();
      } catch {
        // 兼容低版本 API 或已关闭监听句柄
      }
    }
  }

  private cleanupClient(client: socket.TCPSocketConnection): void {
    this.activeClients.delete(client);
    try { client.off('message'); } catch { /* ignore */ }
    try { client.off('close'); } catch { /* ignore */ }
    try { client.off('error'); } catch { /* ignore */ }
  }

  private attachClient(client: socket.TCPSocketConnection): void {
    this.activeClients.add(client);
    let rawBytes: Uint8Array = new Uint8Array(0);
    let handled = false;
    const headerDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });

    client.on('close', () => {
      this.cleanupClient(client);
    });
    client.on('error', () => {
      this.cleanupClient(client);
      client.close().catch(() => {});
    });

    client.on('message', (info: socket.SocketMessageInfo) => {
      if (handled) { return; }
      try {
        const chunk = new Uint8Array(info.message);
        rawBytes = TvLanPairingServer.concatBytes(rawBytes, chunk);
        if (rawBytes.byteLength > TvLanPairingServer.MAX_REQUEST_BYTES) {
          handled = true;
          this.sendResponse(client, 400, 'application/json; charset=utf-8', '{"ok":false,"message":"请求体过大"}').catch(() => {});
          return;
        }
        const splitIdx = TvLanPairingServer.findHeaderEndIndex(rawBytes);
        if (splitIdx < 0) { return; }
        const headerBytes = rawBytes.slice(0, splitIdx);
        const headerPart = headerDecoder.decodeToString(headerBytes);
        const lines = headerPart.split('\r\n');
        let contentLen = 0;
        for (let i = 1; i < lines.length; i++) {
          const lower = lines[i].toLowerCase();
          if (lower.startsWith('content-length:')) {
            contentLen = Number.parseInt(lines[i].substring(15).trim(), 10) || 0;
          }
        }
        const bodyStart = splitIdx + 4;
        const availableBodyBytes = rawBytes.byteLength - bodyStart;
        if (availableBodyBytes < contentLen) { return; }
        handled = true;
        const bodySlice = contentLen > 0
          ? rawBytes.slice(bodyStart, bodyStart + contentLen)
          : rawBytes.slice(bodyStart);
        const bodyDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
        const bodyText = bodySlice.byteLength > 0 ? bodyDecoder.decodeToString(bodySlice, { stream: false }) : '';
        this.handleRequest(client, lines[0] || '', bodyText).catch(() => {
          this.cleanupClient(client);
          client.close().catch(() => {});
        });
      } catch {
        handled = true;
        this.cleanupClient(client);
        client.close().catch(() => {});
      }
    });
  }

  private async handleRequest(client: socket.TCPSocketConnection, requestLine: string, body: string): Promise<void> {
    const parts = requestLine.split(' ');
    const method = (parts[0] || '').toUpperCase();
    const rawPath = (parts[1] || '').split('?')[0];

    if (method === 'GET' && (rawPath === '/pair' || rawPath === '/pair/')) {
      if (!this.activeToken) {
        await this.sendResponse(client, 403, 'text/plain; charset=utf-8', 'Pairing session expired');
        return;
      }
      const html = this.buildFallbackHtml(this.activeToken, this.activeCompactCode);
      await this.sendResponse(client, 200, 'text/html; charset=utf-8', html);
      return;
    }

    if (method === 'POST' && (rawPath === '/pair/submit' || rawPath === '/pair/submit/')) {
      let submittedToken = '';
      let serverUrl = '';
      let accessToken = '';
      let username = '';
      let password = '';
      try {
        const obj = JSON.parse(body) as Record<string, Object>;
        submittedToken = typeof obj['token'] === 'string' ? String(obj['token']).trim() : '';
        serverUrl = typeof obj['server'] === 'string' ? String(obj['server']).trim() : '';
        accessToken = typeof obj['access_token'] === 'string' ? String(obj['access_token']).trim() : '';
        username = typeof obj['username'] === 'string' ? String(obj['username']).trim() : '';
        password = typeof obj['password'] === 'string' ? String(obj['password']) : '';
      } catch {
        await this.sendResponse(client, 400, 'application/json; charset=utf-8', '{"ok":false,"message":"请求体格式错误"}');
        return;
      }
      if (!this.activeToken || submittedToken !== this.activeToken) {
        await this.sendResponse(client, 403, 'application/json; charset=utf-8', '{"ok":false,"message":"配对二维码已过期，请在智慧屏上刷新后重试"}');
        return;
      }
      if (!serverUrl) {
        await this.sendResponse(client, 400, 'application/json; charset=utf-8', '{"ok":false,"message":"请输入有效的 MoviePilot 服务器地址"}');
        return;
      }
      let res: TvLanPairingResult;
      if (accessToken.length > 0) {
        res = await this.onAuthorized(serverUrl, accessToken);
      } else if (username.length > 0 && password.length > 0 && this.onCredentialsLogin) {
        res = await this.onCredentialsLogin(serverUrl, username, password);
      } else {
        await this.sendResponse(
          client,
          400,
          'application/json; charset=utf-8',
          '{"ok":false,"message":"请输入用户名和密码，或展开高级选项填写访问令牌"}'
        );
        return;
      }
      if (res.ok) {
        this.activeToken = '';
        await this.sendResponse(client, 200, 'application/json; charset=utf-8', '{"ok":true,"message":"已授权智慧屏登录"}');
      } else {
        const msg = (res.message || '授权失败').replace(/\\/g, '\\\\').replace(/"/g, '\\"');
        await this.sendResponse(client, 400, 'application/json; charset=utf-8', `{"ok":false,"message":"${msg}"}`);
      }
      return;
    }

    await this.sendResponse(client, 404, 'text/plain; charset=utf-8', 'Not Found');
  }

  private async sendResponse(client: socket.TCPSocketConnection, status: number, contentType: string, body: string): Promise<void> {
    const statusText = status === 200 ? 'OK' : status === 403 ? 'Forbidden' : status === 400 ? 'Bad Request' : 'Not Found';
    const encoder = new util.TextEncoder();
    const bodyBytes = encoder.encodeInto(body);
    const header = `HTTP/1.1 ${status} ${statusText}\r\nContent-Type: ${contentType}\r\nContent-Length: ${bodyBytes.byteLength}\r\nConnection: close\r\n\r\n`;
    try {
      await client.send({ data: header + body });
    } catch {
      // 忽略对端提前断开
    } finally {
      this.cleanupClient(client);
      client.close().catch(() => {});
    }
  }

  private buildFallbackHtml(token: string, code: string): string {
    return `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>配对 MoviePilot 智慧屏</title>` +
      `<style>body{margin:0;background:#07090f;color:#f5f7fc;font-family:-apple-system,BlinkMacSystemFont,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:20px;box-sizing:border-box}` +
      `.card{width:100%;max-width:420px;background:rgba(255,255,255,.08);border:1px solid rgba(255,255,255,.15);border-radius:22px;padding:24px}` +
      `label{display:block;font-size:13px;color:#b8c4dc;margin-top:12px}` +
      `input{width:100%;box-sizing:border-box;padding:12px;border-radius:12px;border:1px solid rgba(255,255,255,.18);background:rgba(0,0,0,.35);color:#fff;margin-top:6px;font-size:15px}` +
      `details{margin-top:14px;font-size:13px;color:#96a8cc}summary{cursor:pointer}` +
      `button{width:100%;margin-top:18px;padding:13px;border:0;border-radius:999px;background:#5b8cff;color:#fff;font-size:15px;font-weight:600;cursor:pointer}` +
      `#m{margin-top:12px;font-size:14px;min-height:20px}</style></head>` +
      `<body><div class="card"><h2 style="margin:0 0 8px">连接 MoviePilot 智慧屏</h2>` +
      `<p style="font-size:13px;color:#b8c4dc;line-height:1.5;margin:0 0 8px">配对码：<strong style="color:#fff">${code}</strong>。推荐使用手机端 MoviePilot「更多 → 账号安全 → 连接电视端」扫一扫免密授权，也可在此输入账号登录。</p>` +
      `<label>服务器地址</label><input id="s" placeholder="http://192.168.x.x:3000" autocomplete="url"/>` +
      `<label>用户名</label><input id="u" placeholder="admin" autocomplete="username"/>` +
      `<label>密码</label><input id="p" type="password" placeholder="请输入登录密码" autocomplete="current-password"/>` +
      `<details><summary>高级选项：使用访问令牌（可选）</summary><input id="a" placeholder="粘贴 Access Token（留空则使用账号密码登录）"/></details>` +
      `<button id="btn" onclick="go()">授权智慧屏登录</button><div id="m"></div></div>` +
      `<script>async function go(){const m=document.getElementById('m');const b=document.getElementById('btn');b.disabled=true;m.style.color='#b8c4dc';m.textContent='正在提交并验证…';` +
      `try{const r=await fetch('/pair/submit',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({token:'${token}',server:document.getElementById('s').value.trim(),username:document.getElementById('u').value.trim(),password:document.getElementById('p').value,access_token:document.getElementById('a').value.trim()})});` +
      `const d=await r.json();m.style.color=d.ok?'#42d689':'#ff6b7a';m.textContent=d.ok?'授权成功！智慧屏即将进入首页':(d.message||'授权失败');if(!d.ok){b.disabled=false;}}` +
      `catch(e){m.style.color='#ff6b7a';m.textContent='连接智慧屏失败，请确认与电视处于同一局域网';b.disabled=false;}}</script></body></html>`;
  }
}
