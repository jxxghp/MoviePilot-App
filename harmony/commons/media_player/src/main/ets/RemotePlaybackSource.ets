import { rcp } from '@kit.RemoteCommunicationKit';
import { url } from '@kit.ArkTS';
import { MoviePilotRepository, MpPlaybackChapter, RustCoreBridge } from '@moviepilot/core_rust_bridge';
import { HarmonyPlaybackRequest, RemoteDiscTitle, isIsoTarget } from './MediaPlayerModels';

/** 本机媒体流仅在当前播放会话中有效。 */
interface PlaybackStream {
  url: string;
  token: string;
}

/** 当前标题的完整时间轴，旧版桥仅提供正片时长和章节。 */
interface SelectedPlaylist {
  id?: number;
  durationMs: number;
  chapterPositionsMs: number[];
}

/** 原盘和普通文件共用的原生响应。 */
interface PlaybackReply extends PlaybackStream {
  stream?: PlaybackStream;
  playlist?: SelectedPlaylist;
  playlists?: RemoteDiscTitle[];
  mainPlaylistID?: number;
  code?: string;
}

/** 只检查按扇区对齐的 UDF 卷描述符。 */
export function hasUdfVolume(data: ArrayBuffer): boolean {
  const bytes = new Uint8Array(data);
  for (let pos = 32769; pos + 5 <= bytes.length; pos += 2048) {
    if (bytes[pos] === 78 && bytes[pos + 1] === 83 && bytes[pos + 2] === 82 && bytes[pos + 3] === 48 &&
      (bytes[pos + 4] === 50 || bytes[pos + 4] === 51)) { return true; }
  }
  return false;
}

/** 同一播放线路独占认证、网络和临时回环地址。 */
export class RemotePlaybackSource {
  private target: string;
  private headers: Record<string, string>;
  private token: string = '';
  private total: number = 0;
  private localHls: boolean = false;
  private closed: boolean = false;
  private active: Set<rcp.Session> = new Set<rcp.Session>();
  durationMs?: number;
  discTitles: RemoteDiscTitle[] = [];
  mainPlaylistId?: number;
  selectedPlaylistId?: number;
  chapters: MpPlaybackChapter[] = [];

  /** 保存本次打开的地址，重定向和切线路不继承其他来源的认证。 */
  constructor(target: string, headers: Record<string, string>) {
    this.target = target;
    this.headers = headers;
  }

  /** 校验当前标题与目录的绑定关系，拒绝失效选择和旧桥静默回退的正片。 */
  private loadDisc(reply: PlaybackReply, requested?: number): void {
    const selected = reply.playlist;
    if (!selected || !Number.isSafeInteger(selected.durationMs) || selected.durationMs <= 0) {
      throw new Error('原盘时间轴不可用');
    }
    if (requested !== undefined && selected.id !== requested) {
      throw new Error('原盘标题不可用');
    }
    const seen = new Set<number>();
    const titles = (reply.playlists ?? []).filter((title: RemoteDiscTitle) => {
      if (!Number.isInteger(title.id) || title.id < 0 || title.id > 99999 ||
        !Number.isSafeInteger(title.durationMs) || title.durationMs <= 0 || seen.has(title.id)) { return false; }
      seen.add(title.id);
      return true;
    });
    if (selected.id !== undefined && reply.mainPlaylistID !== undefined &&
      seen.has(selected.id) && seen.has(reply.mainPlaylistID)) {
      this.mainPlaylistId = reply.mainPlaylistID;
      this.selectedPlaylistId = selected.id;
      this.discTitles = titles;
    } else if (requested !== undefined) {
      throw new Error('原盘标题列表已变化');
    }
    this.durationMs = selected.durationMs;
    let previous = -1;
    for (const ms of selected.chapterPositionsMs) {
      if (!Number.isSafeInteger(ms) || ms <= previous || ms >= selected.durationMs) { continue; }
      previous = ms;
      this.chapters.push({ startMs: ms, title: '章节 ' + (this.chapters.length + 1).toString() });
    }
  }

  /** 仅在未指定远程原盘标题时才能沿用普通文件线路。 */
  private directTarget(requested?: number): string {
    if (requested !== undefined) { throw new Error('当前线路不支持选择原盘标题'); }
    return this.target;
  }

  /** 先识别真实格式，按已验证的选择打开标题，默认使用正片。 */
  async open(req: HarmonyPlaybackRequest, transcode: boolean = false): Promise<string> {
    if (!/^https?:\/\//i.test(this.target) || req.localStreamToken) { return this.directTarget(req.remotePlaylistId); }
    // 本地库转换流的同源 URL 不含扩展名，不应按原画文件发送 Range 探测。
    const localHls = req.serverType?.toLowerCase() === 'local' &&
      (req.sourceContainer?.toLowerCase() === 'hls' || /\.m3u8$/i.test(req.fileName ?? ''));
    this.localHls = localHls;
    let hls = localHls || transcode || /\.m3u8?(?:[?#]|$)/i.test(this.target);
    let disc = !hls && !req.isAudio && (req.isoHint === true || isIsoTarget(req.fileName) || isIsoTarget(this.target));
    const strm = !req.isAudio && (req.probeDisc === true || req.activeRouteKind === 'strm_direct' || /\.strm$/i.test(req.fileName ?? ''));
    const opaque = strm && !/\.(mp4|mkv|ts|m2ts|webm)(?:[?#]|$)/i.test(this.target);
    if (!localHls && !disc && !opaque && Object.keys(this.headers).length === 0) { return this.directTarget(req.remotePlaylistId); }
    if (!hls) {
      const data = await this.read(this.target, '0-65535');
      if (this.closed) { throw new Error('已停止播放'); }
      const signature = new Uint8Array(data);
      hls = signature.length >= 7 && [35, 69, 88, 84, 77, 51, 85].every((n: number, i: number) => signature[i] === n);
      disc = !hls && (disc || isIsoTarget(this.target) || (opaque && hasUdfVolume(data)));
      if (!disc && Object.keys(this.headers).length === 0) { return this.directTarget(req.remotePlaylistId); }
      if (!hls && this.total <= 0) { throw new Error('媒体线路不支持分段读取'); }
    }
    const raw = await RustCoreBridge.openRemoteMedia(this.target, hls ? 0 : this.total, disc,
      (key: string): Promise<ArrayBuffer> => hls ? this.read(key, '') : this.read(this.target, key), localHls, req.remotePlaylistId);
    const reply = JSON.parse(raw) as PlaybackReply;
    const stream = reply.stream ?? reply;
    this.token = stream.token ?? '';
    let opened = false;
    try {
      if (this.closed) { throw new Error('已停止播放'); }
      if (reply.code === 'protected') { throw new Error('不支持受保护的原盘'); }
      if (reply.code === 'invalid_title') { throw new Error('原盘标题不可用'); }
      if (!this.token || !stream.url) { throw new Error('无法读取媒体源'); }
      if (disc) { this.loadDisc(reply, req.remotePlaylistId); }
      opened = true;
      return stream.url;
    } finally {
      if (!opened) { this.close(); }
    }
  }

  /** 仅对已解析的同一份镜像开启菜单，沿用原有区间、重定向和鉴权边界。 */
  async openDiscMenu(): Promise<string> {
    if (this.closed || !this.token || this.mainPlaylistId === undefined || this.total <= 0) {
      throw new Error('当前原盘不可用');
    }
    return RustCoreBridge.openRemoteDiscMenu(this.total,
      (range: string): Promise<ArrayBuffer> => this.read(this.target, range));
  }

  /** 逐跳校验地址与请求头，分段请求拒绝错位、截断和长度变化。 */
  private async read(target: string, range: string, redirects: number = 0): Promise<ArrayBuffer> {
    const empty = new ArrayBuffer(0);
    const original = RustCoreBridge.isSameHttpOrigin(this.target, target);
    if (this.closed || redirects > 4 || (!original && redirects === 0)) { return empty; }
    const client = rcp.createSession();
    this.active.add(client);
    try {
      const headers: Record<string, string> = {};
      if (original) {
        Object.keys(this.headers).forEach((name: string) => { headers[name] = this.headers[name]; });
      }
      if (range) { headers['Range'] = 'bytes=' + range; headers['Accept-Encoding'] = 'identity'; }
      const request = new rcp.Request(target, 'GET', headers);
      const transport = MoviePilotRepository.shared().transport;
      const trustInstance = original && transport.isSameOriginUrl(target) && transport.isAllowSelfSigned();
      request.configuration = {
        // 仅同源转换流等待后端索引和渲染，原画、外部流和重定向保留原有上限。
        transfer: { autoRedirect: false, timeout: { connectMs: 6000, transferMs: this.localHls && original && !range ? 90000 : 15000 } },
        security: { remoteValidation: trustInstance ? 'skip' : 'system' }
      };
      const limit = range ? Number(range.split('-')[1]) - Number(range.split('-')[0]) + 1 : 32 * 1024 * 1024;
      const chunks: Uint8Array[] = [];
      let length = 0;
      request.destination = (chunk: ArrayBuffer): void => {
        length += chunk.byteLength;
        if (length > limit || this.closed) { client.cancel(); return; }
        chunks.push(new Uint8Array(chunk));
      };
      const response = await client.fetch(request);
      if (this.closed || length > limit) { return empty; }
      const fields: Record<string, string> = {};
      Object.keys(response.headers).forEach((name: string) => {
        const value = response.headers[name];
        if (typeof value === 'string') { fields[name.toLowerCase()] = value; }
      });
      if (response.statusCode >= 300 && response.statusCode < 400 && fields['location']) {
        const next = new url.URL(fields['location'], target).toString();
        if (!/^https?:\/\//i.test(next)) { return empty; }
        // 仅首次文件探测允许确定最终资源地址，分片的跳转不得覆盖其它 HLS 请求。
        if (range === '0-65535' && !this.total) {
          if (!RustCoreBridge.isSameHttpOrigin(this.target, next)) { this.headers = {}; }
          this.target = next;
        }
        return await this.read(next, range, redirects + 1);
      }
      if (range && response.statusCode === 206) {
        const content = fields['content-range'] ?? '';
        const match = /^bytes\s+(\d+)\s*-\s*(\d+)\s*\/\s*(\d+)$/i.exec(content.trim());
        if (!match) { return empty; }
        const size = Number(match[3]);
        const start = Number(range.split('-')[0]);
        const end = Math.min(size - 1, start + limit - 1);
        if (!Number.isSafeInteger(size) || size <= start || (this.total > 0 && size !== this.total) ||
          Number(match[1]) !== start || Number(match[2]) !== end || length !== end - start + 1) { return empty; }
        this.total = size;
      } else if (response.statusCode !== 200 || (range && range !== '0-65535')) { return empty; }
      const bytes = new Uint8Array(length);
      let offset = 0;
      chunks.forEach((chunk: Uint8Array) => { bytes.set(chunk, offset); offset += chunk.length; });
      return bytes.buffer;
    } catch { return empty; } finally {
      if (this.active.delete(client)) { client.close(); }
    }
  }

  /** 关闭时也回收异步解析晚到的本机流。 */
  close(): void {
    this.closed = true;
    this.active.forEach((client: rcp.Session) => { client.close(); });
    this.active.clear();
    if (this.token) {
      RustCoreBridge.deviceSmbJson(JSON.stringify({ operation: 'close', token: this.token })).catch(() => {});
      this.token = '';
    }
  }
}
