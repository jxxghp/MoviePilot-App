import { deviceInfo } from '@kit.BasicServicesKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { media } from '@kit.MediaKit';
import { RustCoreBridge } from '@moviepilot/core_rust_bridge';
import { HarmonyPlaybackRequest } from './MediaPlayerModels';

/** 直连转码的尺寸和视频码率上限，原画不改写请求。 */
export class EmbyQuality {
  height: number;
  mbps: number;
  label: string;

  /** 保持三端菜单标签一致。 */
  constructor(height: number, mbps: number) {
    this.height = height;
    this.mbps = mbps;
    this.label = height > 0 ? height.toString() + 'p · ' + mbps.toString() + ' Mbps' : '原画';
  }
}

export const EMBY_LEVELS: EmbyQuality[] = [new EmbyQuality(0, 0), new EmbyQuality(1080, 8),
  new EmbyQuality(720, 4), new EmbyQuality(480, 2)];

/** 从当前直连取唯一媒体版本和会话，禁止用后台中转、音乐或其他服务器发起转码。 */
export class EmbyDirectSession {
  readonly original: HarmonyPlaybackRequest;
  readonly path: string;
  readonly sourceId: string;
  readonly sessionId: string;
  readonly headers: Record<string, string>;

  /** 只保存已验证的服务器路径与专用媒体头。 */
  private constructor(req: HarmonyPlaybackRequest, path: string, source: string, session: string, headers: Record<string, string>) {
    this.original = req;
    this.path = path;
    this.sourceId = source;
    this.sessionId = session;
    this.headers = headers;
  }

  /** 解析原始直连地址，身份参数重复、冲突或不是视频流时不展示画质选择。 */
  static from(req: HarmonyPlaybackRequest): EmbyDirectSession | null {
    if (req.isAudio || req.fdPath || req.isSessionBound === false || !req.itemId || !req.server ||
      req.serverType?.toLowerCase() !== 'emby' || !req.headers ||
      (req.activeRouteKind !== 'server_lan' && req.activeRouteKind !== 'server_wan')) { return null; }
    const mark = req.url.indexOf('?');
    const path = req.url.substring(0, mark);
    if (mark < 0 || !RustCoreBridge.isSameHttpOrigin(path, req.url) || /[\s\\#|]/.test(req.url) || !/^https?:\/\/[^/@]+(?:\/[^/?]*)*\/videos\/[^/?]+\/stream$/i.test(path)) { return null; }
    const headers: Record<string, string> = {};
    const names = Object.keys(req.headers);
    for (let i = 0; i < names.length; i++) {
      const key = names[i].toLowerCase();
      if (key === 'x-emby-token' || key === 'x-emby-authorization' || key === 'user-agent') {
        if (headers[key] !== undefined) { return null; }
        headers[key] = req.headers[names[i]];
      }
    }
    if (!headers['x-emby-token']?.trim()) { return null; }
    let source: string | undefined = undefined;
    let session: string | undefined = undefined;
    try {
      const parts = path.split('/');
      for (let i = 3; i < parts.length; i++) {
        const part = decodeURIComponent(parts[i]);
        if (part === '.' || part === '..' || /[\\/]/.test(part)) { return null; }
      }
      const fields = req.url.substring(mark + 1).split('&');
      for (let i = 0; i < fields.length; i++) {
        const split = fields[i].indexOf('=');
        const key = decodeURIComponent(split < 0 ? fields[i] : fields[i].substring(0, split)).toLowerCase();
        if (key !== 'mediasourceid' && key !== 'playsessionid') { continue; }
        if (split < 0) { return null; }
        const value = decodeURIComponent(fields[i].substring(split + 1).replace(/\+/g, ' '));
        if (!value.trim()) { return null; }
        if (key === 'mediasourceid' && source === undefined) { source = value; }
        else if (key === 'playsessionid' && session === undefined) { session = value; }
        else { return null; }
      }
    } catch { return null; }
    if (!source || !session || (req.mediaSourceId && req.mediaSourceId !== source) || req.playSessionId !== session) { return null; }
    return new EmbyDirectSession(req, path, source, session, headers);
  }

  /** 只有同一路由、同一版本的新会话能替换已有的转码。 */
  canReplace(previous: EmbyDirectSession): boolean {
    return this.path === previous.path && this.sourceId === previous.sourceId && this.sessionId !== previous.sessionId &&
      this.original.server === previous.original.server && this.original.itemId === previous.original.itemId &&
      this.original.activeRouteKind === previous.original.activeRouteKind;
  }

  /** 从原始视频路径重建 HLS 参数，丢弃静态播放及其他无关查询。 */
  playlist(level: EmbyQuality, device: string): string {
    if (!device.trim() || !level.height) { return ''; }
    return this.path.slice(0, -6) + 'master.m3u8?MediaSourceId=' + encodeURIComponent(this.sourceId) +
      '&DeviceId=' + encodeURIComponent(device) + '&PlaySessionId=' + encodeURIComponent(this.sessionId) +
      '&VideoCodec=h264&AudioCodec=aac&VideoBitrate=' + (level.mbps * 1000000).toString() + '&AudioBitrate=128000' +
      '&MaxWidth=' + Math.floor(level.height * 16 / 9).toString() + '&MaxHeight=' + level.height.toString() +
      '&EnableAutoStreamCopy=false&AllowVideoStreamCopy=false&SegmentContainer=ts&TranscodeReasons=ContainerBitrateExceedsLimit';
  }

  /** 只结束指定设备和会话的转码，保留反向代理前缀。 */
  async stop(device: string): Promise<boolean> {
    if (!device.trim()) { return false; }
    const url = this.path.split('/').slice(0, -2).join('/') + '/ActiveEncodings?DeviceId=' + encodeURIComponent(device) +
      '&PlaySessionId=' + encodeURIComponent(this.sessionId);
    if (!RustCoreBridge.isSameHttpOrigin(this.path, url)) { return false; }
    const client = rcp.createSession();
    try {
      const request = new rcp.Request(url, 'DELETE', this.headers);
      request.configuration = { transfer: { autoRedirect: false, timeout: { connectMs: 5000, transferMs: 5000 } } };
      const response = await client.fetch(request);
      return (response.statusCode >= 200 && response.statusCode < 300) || response.statusCode === 404;
    } catch { return false; } finally { client.close(); }
  }
}

/** 通过 AVPlayer 资源回调逐条检查清单和分片，登录头仅用于当前媒体服务器。 */
export class EmbyStreamLoader {
  private session: EmbyDirectSession;
  private sequence: number = 0;
  private requests: Map<number, media.MediaSourceLoadingRequest> = new Map<number, media.MediaSourceLoadingRequest>();
  private active: Map<number, rcp.Session> = new Map<number, rcp.Session>();
  private closed: boolean = false;

  /** 绑定当前直连，切集后不能复用。 */
  constructor(session: EmbyDirectSession) { this.session = session; }

  /** API 18 起支持逐请求加载，旧系统沿用原画。 */
  static supported(): boolean {
    return deviceInfo.sdkApiVersion >= 18 && typeof media.createMediaSourceWithUrl === 'function';
  }

  /** 不向 AVPlayer 设置全局鉴权头，仅由同源请求使用专用媒体头。 */
  source(url: string): media.MediaSource {
    const src = media.createMediaSourceWithUrl(url);
    src.setMediaResourceLoaderDelegate({
      open: (request: media.MediaSourceLoadingRequest): number => {
        if (this.closed || /[\s\\#|]/.test(request.url) || !/^https?:\/\/[^/@]+\//i.test(request.url) ||
          !RustCoreBridge.isSameHttpOrigin(this.session.path, request.url)) { return 0; }
        const id = ++this.sequence;
        this.requests.set(id, request);
        return id;
      },
      read: (id: number, offset: number, length: number): void => {
        this.read(id, offset, length).catch(() => {});
      },
      close: (id: number): void => { this.cancel(id); }
    });
    return src;
  }

  /** 按播放器请求的字节区间读回一条资源，取消和迟到的请求均不回写。 */
  private async read(id: number, offset: number, length: number): Promise<void> {
    const request = this.requests.get(id);
    if (!request || this.closed) { return; }
    if (!Number.isSafeInteger(offset) || offset < 0 || !Number.isSafeInteger(length) || length < -1) {
      request.finishLoading(id, media.LoadingRequestError.LOADING_ERROR_NO_RESOURCE);
      return;
    }
    this.active.get(id)?.close();
    const client = rcp.createSession();
    this.active.set(id, client);
    try {
      const headers: Record<string, string> = {};
      const names = Object.keys(this.session.headers);
      for (let i = 0; i < names.length; i++) { headers[names[i]] = this.session.headers[names[i]]; }
      if (offset > 0 || length > 0) { headers['Range'] = 'bytes=' + offset.toString() + '-' + (length > 0 ? (offset + length - 1).toString() : ''); }
      const upstream = new rcp.Request(request.url, 'GET', headers);
      upstream.configuration = { transfer: { autoRedirect: false, timeout: { connectMs: 6000, transferMs: 15000 } } };
      const result = await client.fetch(upstream);
      if (this.active.get(id) !== client) { return; }
      const bytes = result.body;
      if ((result.statusCode !== 200 && result.statusCode !== 206) || !bytes || bytes.byteLength > 32 * 1024 * 1024) {
        request.finishLoading(id, media.LoadingRequestError.LOADING_ERROR_NO_RESOURCE);
        return;
      }
      const response: Record<string, string> = {};
      const keys = Object.keys(result.headers);
      for (let i = 0; i < keys.length; i++) {
        const field = keys[i].toLowerCase();
        const value = result.headers[keys[i]];
        if (typeof value === 'string' && ['content-type', 'content-range', 'accept-ranges', 'content-length'].includes(field)) {
          response[field] = value;
        }
      }
      if (result.statusCode === 206 && !(response['content-range'] ?? '').startsWith('bytes ' + offset.toString() + '-')) {
        throw new Error('媒体分片范围不匹配');
      }
      const start = result.statusCode === 206 ? 0 : offset;
      const end = length > 0 ? Math.min(start + length, bytes.byteLength) : bytes.byteLength;
      request.respondHeader(id, response);
      let cursor = start;
      while (cursor < end && this.active.get(id) === client) {
        const written = request.respondData(id, offset + cursor - start, bytes.slice(cursor, Math.min(end, cursor + 256 * 1024)));
        if (written === -2 || written === -3) { return; }
        if (written <= 0) { throw new Error('播放器未接收分片'); }
        cursor += written;
      }
      if (this.active.get(id) === client) { request.finishLoading(id, media.LoadingRequestError.LOADING_ERROR_SUCCESS); }
    } catch {
      if (this.active.get(id) === client) { request.finishLoading(id, media.LoadingRequestError.LOADING_ERROR_NO_RESOURCE); }
    } finally {
      if (this.active.get(id) === client) { this.active.delete(id); client.close(); }
    }
  }

  /** 关闭指定资源和正在进行的传输。 */
  private cancel(id: number): void {
    this.requests.delete(id);
    const client = this.active.get(id);
    this.active.delete(id);
    client?.close();
  }

  /** 换流后立即撤销旧分片，后续打开请求直接失败。 */
  close(): void {
    this.closed = true;
    this.requests.forEach((_request: media.MediaSourceLoadingRequest, id: number) => { this.cancel(id); });
  }
}
