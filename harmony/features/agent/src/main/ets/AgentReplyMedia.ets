import { textToSpeech } from '@kit.CoreSpeechKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { AgentConversationAttachment, AgentConversationMessage } from '@moviepilot/core_rust_bridge';

/** 点击时的消息行和公开内容。更新同一行时核对附件或正文后才能交付。 */
export class AgentReplySource {
  readonly row: string;
  readonly attachment?: AgentConversationAttachment;
  readonly text?: string;

  /** 固定点击时所见的规范消息内容。 */
  constructor(row: string, attachment?: AgentConversationAttachment, text?: string) {
    this.row = row;
    this.attachment = attachment;
    this.text = text;
  }

  /** 重复的消息行无法唯一归属，替换后的同名附件也必须重新点击。 */
  matches(messages: AgentConversationMessage[]): boolean {
    const rows = messages.filter((message: AgentConversationMessage) => message.uiId === this.row);
    if (rows.length !== 1) { return false; }
    const attachment = this.attachment;
    if (attachment) {
      const fingerprint = JSON.stringify(attachment);
      return rows[0].attachments.some((item: AgentConversationAttachment) => JSON.stringify(item) === fingerprint);
    }
    return this.text !== undefined && spokenAgentReply(rows[0]) === this.text;
  }
}

/** 保护通道不生成普通消息行。朗读只接受已完成的助手正文。 */
export function spokenAgentReply(row: AgentConversationMessage): string {
  return row.role === 'assistant' && row.status === 'done' ? row.content.trim() : '';
}

/** 保留普通文件名，剔除目录、控制字符和无法交给系统选择器的名称。 */
export function agentExportName(value: string): string {
  const name = value.trim();
  return name.length > 0 && name.length <= 120 && !name.startsWith('.') && !/[\/\\\x00-\x1F\x7F]/.test(name)
    ? name : '附件';
}

/** 在打开原生预览前降采样，避免较小的压缩文件解码成过大的位图。 */
export async function decodeAgentReplyImage(bytes: ArrayBuffer): Promise<image.PixelMap> {
  const source = image.createImageSource(bytes);
  try {
    const info = await source.getImageInfo();
    const scale = Math.min(1, 1600 / Math.max(info.size.width, info.size.height));
    return await source.createPixelMap({
      desiredSize: {
        width: Math.max(1, Math.round(info.size.width * scale)),
        height: Math.max(1, Math.round(info.size.height * scale))
      }
    });
  } finally {
    await source.release();
  }
}

/** 系统播放器使用的临时文件和描述符，只由创建它的播放器释放。 */
interface AgentAudioFile {
  path: string;
  fd: number;
}

/** 同一页面的语音附件和离线朗读互斥，异步初始化仍需通过原操作校验。 */
export class AgentReplyAudio {
  private player?: media.AVPlayer;
  private file?: AgentAudioFile;
  private speech?: textToSpeech.TextToSpeechEngine;

  /** 将已验证数据写入沙盒后交给原生播放器，过期请求只释放资源。 */
  async play(bytes: ArrayBuffer, filePath: string, current: () => boolean,
    completed: () => void, failed: () => void): Promise<void> {
    let file: AgentAudioFile | undefined;
    let player: media.AVPlayer | undefined;
    let installed = false;
    try {
      const descriptor = fileIo.openSync(filePath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE |
        fileIo.OpenMode.TRUNC);
      file = { path: filePath, fd: descriptor.fd };
      const written = await fileIo.write(file.fd, bytes);
      if (written !== bytes.byteLength) { throw new Error('音频文件写入不完整'); }
      if (!current()) { return; }
      const next = await media.createAVPlayer();
      player = next;
      if (!current()) { return; }
      this.file = file;
      this.player = next;
      installed = true;
      next.on('error', () => { if (current()) { failed(); } });
      next.on('stateChange', (state: media.AVPlayerState) => {
        if (!current() || this.player !== next) { return; }
        try {
          if (state === 'initialized') { next.prepare().catch(() => { if (current()) { failed(); } }); }
          else if (state === 'prepared') { next.play().catch(() => { if (current()) { failed(); } }); }
          else if (state === 'completed') { completed(); }
        } catch { if (current()) { failed(); } }
      });
      next.fdSrc = { fd: file.fd, offset: 0, length: bytes.byteLength };
    } catch {
      if (current()) { failed(); }
    } finally {
      if (!installed && file) { await this.releasePlayer(file, player); }
    }
  }

  /** 仅调用本机离线语音，当前片段播完后再交付下一段。 */
  async speak(text: string, requestID: string, current: () => boolean,
    completed: () => void, failed: () => void): Promise<void> {
    try {
      if (!canIUse('SystemCapability.AI.TextToSpeech')) { failed(); return; }
      const engine = await textToSpeech.createEngine({ language: 'zh-CN', person: 0, online: 1 });
      if (!current()) { engine.shutdown(); return; }
      this.speech = engine;
      const characters = Array.from(text);
      let offset = 0;
      const nextChunk = () => {
        if (!current() || this.speech !== engine) { return; }
        if (offset >= characters.length) { completed(); return; }
        const end = Math.min(offset + 4000, characters.length);
        const fragment = characters.slice(offset, end).join('');
        offset = end;
        try { engine.speak(fragment, { requestId: requestID + String(offset) }); }
        catch { failed(); }
      };
      engine.setListener({
        onStart: () => {},
        onComplete: (id: string, response: textToSpeech.CompleteResponse) => {
          if (response.type === 1 && id === requestID + String(offset)) { nextChunk(); }
        },
        onStop: () => {},
        onError: (id: string) => {
          if (id === requestID + String(offset) && current()) { failed(); }
        }
      });
      nextChunk();
    } catch {
      if (current()) { failed(); }
    }
  }

  /** 先撤销播放对象，再释放系统资源，迟到回调不会复活操作。 */
  stop(): void {
    const file = this.file;
    const player = this.player;
    this.file = undefined;
    this.player = undefined;
    if (file) { this.releasePlayer(file, player); }
    const speech = this.speech;
    this.speech = undefined;
    if (speech) {
      try { speech.stop(); } catch { }
      try { speech.shutdown(); } catch { }
    }
  }

  /** 等播放器释放后关闭描述符并删除本次音频缓存。 */
  private async releasePlayer(file: AgentAudioFile, player?: media.AVPlayer): Promise<void> {
    if (player) { try { await player.release(); } catch { } }
    try { fileIo.closeSync(file.fd); } catch { }
    try { fileIo.unlinkSync(file.path); } catch { }
  }
}
