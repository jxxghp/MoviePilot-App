import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';

export interface TvLanPairingInfo {
  pairingUrl: string;
  displayCode: string;
  compactCode: string;
  endpoint: string;
}

export interface TvLanPairingResult {
  ok: boolean;
  message: string;
}

/**
 * 鸿蒙智慧屏局域网免密扫码配对 HTTP 服务（与 Apple TV / Android TV 协议 100% 一致）：
 * - GET /pair?t=<token>&code=<code6>：手机系统相机直接扫码时的网页兜底入口
 * - POST /pair/submit：接收手机端 MoviePilot App 提交的 { token, server, access_token }
 * 一次性令牌授权成功后立即作废。
 */
export class TvLanPairingServer {
  private server: socket.TCPSocketServer | null = null;
  private activeToken: string = '';
  private activeCompactCode: string = '';
  private onAuthorized: (serverUrl: string, accessToken: string) => Promise<TvLanPairingResult>;

  constructor(onAuthorized: (serverUrl: string, accessToken: string) => Promise<TvLanPairingResult>) {
    this.onAuthorized = onAuthorized;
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
    if (!host || !boundPort) { await this.stop(); throw new Error('配对地址不可用'); }
    const url = `http://${host}:${boundPort}/pair?t=${token}&code=${compactCode}`;
    return {
      pairingUrl: url,
      displayCode: displayCode,
      compactCode: compactCode,
      endpoint: `${host}:${boundPort}`
    };
  }

  async stop(): Promise<void> {
    this.activeToken = '';
    this.activeCompactCode = '';
    if (this.server) {
      try {
        this.server.off('connect');
      } catch {
        // 忽略关闭过程中的监听清理异常
      }
      this.server = null;
    }
  }

  private attachClient(client: socket.TCPSocketConnection): void {
    let buffer = '';
    const decoder = util.TextDecoder.create('utf-8');
    client.on('message', (info: socket.SocketMessageInfo) => {
      try {
        const chunk = decoder.decodeToString(new Uint8Array(info.message));
        buffer += chunk;
        const splitIdx = buffer.indexOf('\r\n\r\n');
        if (splitIdx < 0) { return; }
        const headerPart = buffer.substring(0, splitIdx);
        const bodyPart = buffer.substring(splitIdx + 4);
        const lines = headerPart.split('\r\n');
        let contentLen = 0;
        for (let i = 1; i < lines.length; i++) {
          const lower = lines[i].toLowerCase();
          if (lower.startsWith('content-length:')) {
            contentLen = Number.parseInt(lines[i].substring(15).trim(), 10) || 0;
          }
        }
        if (bodyPart.length < contentLen) { return; }
        this.handleRequest(client, lines[0] || '', bodyPart).catch(() => {});
      } catch {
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
      try {
        const obj = JSON.parse(body) as Record<string, Object>;
        submittedToken = typeof obj['token'] === 'string' ? String(obj['token']).trim() : '';
        serverUrl = typeof obj['server'] === 'string' ? String(obj['server']).trim() : '';
        accessToken = typeof obj['access_token'] === 'string' ? String(obj['access_token']).trim() : '';
      } catch {
        await this.sendResponse(client, 400, 'application/json; charset=utf-8', '{"ok":false,"message":"请求体格式错误"}');
        return;
      }
      if (!this.activeToken || submittedToken !== this.activeToken) {
        await this.sendResponse(client, 403, 'application/json; charset=utf-8', '{"ok":false,"message":"配对二维码已过期，请在智慧屏上刷新后重试"}');
        return;
      }
      const res = await this.onAuthorized(serverUrl, accessToken);
      if (res.ok) {
        this.activeToken = '';
        await this.sendResponse(client, 200, 'application/json; charset=utf-8', '{"ok":true,"message":"已授权智慧屏登录"}');
      } else {
        const msg = (res.message || '授权失败').replace(/"/g, '\\"');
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
      client.close().catch(() => {});
    }
  }

  private buildFallbackHtml(token: string, code: string): string {
    return `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>配对 MoviePilot 智慧屏</title>` +
      `<style>body{margin:0;background:#07090f;color:#f5f7fc;font-family:sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:20px;box-sizing:border-box}` +
      `.card{width:100%;max-width:400px;background:rgba(255,255,255,.08);border:1px solid rgba(255,255,255,.15);border-radius:22px;padding:24px}` +
      `input{width:100%;box-sizing:border-box;padding:12px;border-radius:12px;border:1px solid rgba(255,255,255,.18);background:rgba(0,0,0,.3);color:#fff;margin-top:6px}` +
      `button{width:100%;margin-top:18px;padding:13px;border:0;border-radius:999px;background:#5b8cff;color:#fff;font-size:15px;font-weight:600}</style></head>` +
      `<body><div class="card"><h2>连接 MoviePilot 智慧屏</h2><p>配对码：<strong>${code}</strong>。推荐使用手机端「更多 → 账号安全 → 连接电视端」扫一扫免密授权。</p>` +
      `<input id="s" placeholder="http://192.168.1.10:3000"/><input id="a" placeholder="访问令牌"/>` +
      `<button onclick="go()">授权登录</button><div id="m" style="margin-top:12px"></div></div>` +
      `<script>async function go(){const m=document.getElementById('m');m.textContent='提交中...';const r=await fetch('/pair/submit',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({token:'${token}',server:document.getElementById('s').value,access_token:document.getElementById('a').value})});const d=await r.json();m.textContent=d.ok?'授权成功！':(d.message||'失败');}</script></body></html>`;
  }
}
