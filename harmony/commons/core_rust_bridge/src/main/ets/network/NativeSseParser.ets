/** 原生 SSE 完整帧；id 缺省为空，done 标志不代替业务事件消费。 */
export interface NativeSseFrame {
  event: string;
  data: string;
  id: string;
  isDone: boolean;
}

/**
 * 增量解析已完成 UTF-8 解码的 SSE 字符串，保留正文空白并处理跨块 CRLF。
 * 帧上限按 String.length 的 UTF-16 单元计量：归一化后的帧正文包含内部换行、
 * 字段名和注释，不含帧分隔空行、末行换行及流首 BOM；默认 1,048,576 单元。
 * 此实现由鸿蒙原生传输层执行，不表示调用了 Rust NAPI。
 */
export class NativeSseParser {
  private readonly maximumFrameCharacters: number;
  private line: string = '';
  private eventName: string = 'message';
  private eventId: string = '';
  private dataLines: string[] = [];
  private frameCharacters: number = 0;
  private hasCompletedLine: boolean = false;
  private firstCharacter: boolean = true;
  private ignoreNextLf: boolean = false;
  private finished: boolean = false;
  private failed: boolean = false;

  /** 使用正整数帧上限，避免零值、非有限值或小数令缓存失去边界。 */
  constructor(maximumFrameCharacters: number = 1024 * 1024) {
    if (!Number.isFinite(maximumFrameCharacters) || maximumFrameCharacters <= 0 ||
      Math.floor(maximumFrameCharacters) !== maximumFrameCharacters) {
      throw new Error('SSE 帧上限必须是有限正整数');
    }
    this.maximumFrameCharacters = maximumFrameCharacters;
  }

  /** 接收任意解码分块，只返回已由空行封闭的完整帧。 */
  push(text: string): NativeSseFrame[] {
    this.requireOpen();
    const frames: NativeSseFrame[] = [];
    let start: number = 0;
    for (let index: number = 0; index < text.length; index++) {
      const character = text.charAt(index);
      if (this.firstCharacter) {
        this.firstCharacter = false;
        if (character === '\uFEFF') {
          start = index + 1;
          continue;
        }
      }
      if (this.ignoreNextLf) {
        this.ignoreNextLf = false;
        if (character === '\n') {
          start = index + 1;
          continue;
        }
      }
      if (character === '\r' || character === '\n') {
        this.appendLine(text.substring(start, index));
        this.completeLine(frames);
        this.ignoreNextLf = character === '\r';
        start = index + 1;
      }
    }
    this.appendLine(text.substring(start));
    return frames;
  }

  /** EOF 仅冲刷已有尾帧，不创造 done；重复调用不重放尾部。 */
  finish(): NativeSseFrame[] {
    if (this.failed) { throw new Error('SSE 解析已因超限终止'); }
    if (this.finished) { return []; }
    const frames: NativeSseFrame[] = [];
    if (this.line.length > 0) {
      this.completeLine(frames);
    }
    this.emitFrame(frames);
    this.finished = true;
    this.ignoreNextLf = false;
    return frames;
  }

  /** 在分配新增文本前计数；内部行间换行只在确有下一行时计入一次。 */
  private appendLine(text: string): void {
    if (text.length === 0) { return; }
    const separator = this.line.length === 0 && this.hasCompletedLine ? 1 : 0;
    const nextCount = this.frameCharacters + separator + text.length;
    if (nextCount > this.maximumFrameCharacters) {
      this.failed = true;
      this.resetFrame();
      throw new Error('SSE 帧超过允许的字符上限');
    }
    this.frameCharacters = nextCount;
    this.line += text;
  }

  /** 消费一条逻辑行；CR、LF 和 CRLF 均只触发一次行结束。 */
  private completeLine(frames: NativeSseFrame[]): void {
    const line = this.line;
    this.line = '';
    if (line.length === 0) {
      this.emitFrame(frames);
      return;
    }
    this.hasCompletedLine = true;
    if (line.startsWith(':')) { return; }
    if (line.startsWith('event:')) {
      this.eventName = line.substring(6).trim();
    } else if (line.startsWith('id:')) {
      this.eventId = line.substring(3).trim();
    } else if (line.startsWith('data:')) {
      const raw = line.substring(5);
      this.dataLines.push(raw.startsWith(' ') ? raw.substring(1) : raw);
    }
  }

  /** 与共享 Rust 帧模型一致：命名空帧可见，默认无 data 的心跳帧不可见。 */
  private emitFrame(frames: NativeSseFrame[]): void {
    if (this.dataLines.length > 0 || this.eventName !== 'message') {
      const data = this.dataLines.join('\n');
      frames.push({
        event: this.eventName,
        data: data,
        id: this.eventId,
        isDone: this.eventName === 'done' || data.trim() === '[DONE]'
      });
    }
    this.resetFrame();
  }

  /** 丢弃一帧的局部状态，id 和 event 不串入下一帧。 */
  private resetFrame(): void {
    this.line = '';
    this.eventName = 'message';
    this.eventId = '';
    this.dataLines = [];
    this.frameCharacters = 0;
    this.hasCompletedLine = false;
  }

  /** finish 后或超限后拒绝复用，避免重复事件和截断后继续误报成功。 */
  private requireOpen(): void {
    if (this.failed) { throw new Error('SSE 解析已因超限终止'); }
    if (this.finished) { throw new Error('SSE 解析已经结束'); }
  }
}
