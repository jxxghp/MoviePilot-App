import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { RustCoreBridge } from '@moviepilot/core_rust_bridge';

/** 原生交互图形层的一次响应，不向 ArkUI 传递菜单脚本。 */
interface DiscMenuResult {
  status: string;
  session?: string;
  width?: number;
  height?: number;
  pixels?: string;
  playlist?: number;
  code?: string;
}

/** 只在图形显示区域内接受点击，排除等比缩放后两侧或上下的黑边。 */
export function discMenuPoint(x: number, y: number, viewW: number, viewH: number,
  width: number, height: number): number[] {
  if (viewW <= 0 || viewH <= 0 || width <= 0 || height <= 0) { return []; }
  const scale = Math.min(viewW / width, viewH / height);
  const px = Math.floor((x - (viewW - width * scale) / 2) / scale);
  const py = Math.floor((y - (viewH - height * scale) / 2) / scale);
  return px >= 0 && py >= 0 && px < width && py < height ? [px, py] : [];
}

/** 按无符号小端计数解开 RLE 像素，禁止零长度、跨界和不足一帧的图形。 */
export function decodeDiscMenu(width: number, height: number, pixels: string): ArrayBuffer {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || width > 1920 ||
    height < 1 || height > 1080 || typeof pixels !== 'string' || pixels.length > width * height * 8) {
    throw new Error('菜单尺寸无效');
  }
  const packed = new util.Base64Helper().decodeSync(pixels);
  if (!packed.length || packed.length % 6 !== 0) { throw new Error('菜单数据不完整'); }
  const bytes = new ArrayBuffer(width * height * 4);
  const rgba = new Uint32Array(bytes);
  let offset = 0;
  for (let i = 0; i < packed.length; i += 6) {
    const count = packed[i] | (packed[i + 1] << 8);
    if (!count || offset + count > rgba.length) { throw new Error('菜单像素越界'); }
    const color = packed[i + 2] | (packed[i + 3] << 8) | (packed[i + 4] << 16) | (packed[i + 5] << 24);
    rgba.fill(color, offset, offset + count);
    offset += count;
  }
  if (offset !== rgba.length) { throw new Error('菜单像素不足'); }
  return bytes;
}

/** 单次 HDMV 菜单请求和输入的拥有者，关闭后拒绝迟到的图形、标题或继续导航。 */
export class DiscMenuSession {
  private session: string = '';
  private released: string = '';
  private closed: boolean = false;
  private busy: boolean = false;
  private timeout: number = -1;
  private render: (frame: image.PixelMap, width: number, height: number) => void;
  private finish: (playlist: number, message: string) => void;

  /** 在组件存活期间回传已校验的图形或最终标题。 */
  constructor(render: (frame: image.PixelMap, width: number, height: number) => void,
    finish: (playlist: number, message: string) => void) {
    this.render = render;
    this.finish = finish;
  }

  /** 仅显式打开原生图形菜单，不自动发送确认或播放命令。 */
  open(loader: () => Promise<string>): void {
    if (this.closed || this.busy || this.session) { return; }
    this.run(loader);
  }

  /** 在上一条输入完成之前不并发修改原生导航状态。 */
  key(key: string, x: number = 0, y: number = 0): void {
    if (this.closed || this.busy || !this.session) { return; }
    this.run((): Promise<string> => RustCoreBridge.discMenuKey(this.session, key, x, y));
  }

  /** 释放活动会话或超时后才返回的会话，不重复提交关闭命令。 */
  private release(session: string): void {
    if (!session || session === this.released) { return; }
    this.released = session;
    RustCoreBridge.discMenuKey(session, 'close', 0, 0).catch(() => {});
  }

  /** 页面销毁时静默结束，不回调已经失效的播放器。 */
  close(): void {
    this.closed = true;
    clearTimeout(this.timeout);
    this.release(this.session);
    this.session = '';
  }

  /** 完成菜单交互并交还焦点，失败时原片和标题列表仍然可用。 */
  private exit(playlist: number, message: string): void {
    if (this.closed) { return; }
    this.close();
    this.finish(playlist, message);
  }

  /** 打开和每次按键均设定独立期限，迟到的菜单或像素图仍必须回收。 */
  private run(request: () => Promise<string>): void {
    this.busy = true;
    this.timeout = setTimeout((): void => this.exit(-1, '原盘菜单读取超时'), 15000);
    this.execute(request).catch((): void => this.exit(-1, '无法读取原盘菜单，请直接选择标题'));
  }

  /** 只有原生返回有效菜单时继续持有会话，终态结果已由内核释放。 */
  private async execute(request: () => Promise<string>): Promise<void> {
    const reply = JSON.parse(await request()) as DiscMenuResult;
    if (this.closed) {
      if (reply.status === 'menu') { this.release(reply.session ?? ''); }
      return;
    }
    if (reply.status !== 'menu') {
      if (['title', 'closed', 'failed'].includes(reply.status)) { this.session = ''; }
      const id = reply.playlist ?? -1;
      if (reply.status === 'title' && Number.isInteger(id) && id >= 0 && id <= 99999) {
        this.exit(id, '');
      } else {
        this.exit(-1, reply.status === 'closed' ? '' : '此光盘的菜单不可用，请直接选择标题');
      }
      return;
    }
    if (typeof reply.session !== 'string' || !reply.session) { throw new Error('原盘会话无效'); }
    if (this.session && this.session !== reply.session) {
      this.release(reply.session);
      throw new Error('原盘会话已变化');
    }
    this.session = reply.session;
    const width = reply.width ?? 0;
    const height = reply.height ?? 0;
    const bytes = decodeDiscMenu(width, height, reply.pixels ?? '');
    const frame = await image.createPixelMap(bytes, {
      size: { width, height }, srcPixelFormat: image.PixelMapFormat.RGBA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888, alphaType: image.AlphaType.UNPREMUL
    });
    if (this.closed) { frame.release().catch(() => {}); return; }
    clearTimeout(this.timeout);
    this.busy = false;
    this.render(frame, width, height);
  }
}
