import { common } from '@kit.AbilityKit';
import { drawing, text } from '@kit.ArkGraphics2D';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

/** 字库记录以内容摘要定位，文件名和字体名称只用于展示。 */
export interface HarmonySubtitleFont {
  id: string;
  name: string;
  format: string;
  bytes: number;
}

/** 设备私有字幕字体偏好，数组顺序与播放器字体优先级一致。 */
export interface HarmonySubtitleFontState {
  enabled: boolean;
  fonts: HarmonySubtitleFont[];
}

const SYSTEM_FONT = 'HarmonyOS Sans';
const MAX_FONT_BYTES = 32 * 1024 * 1024;
const MAX_LIBRARY_BYTES = 128 * 1024 * 1024;
const MAX_FONTS = 32;
const CHUNK_BYTES = 256 * 1024;

/** 管理从系统文件选择器导入的字体，并为播放器文本层生成有序字体列表。 */
export class HarmonySubtitleFonts {
  private static changes: Promise<void> = Promise.resolve();
  private static registered: Set<string> = new Set<string>();

  /** TTC 使用系统提供文件校验和字体索引的接口。 */
  static allowsCollection(): boolean {
    return deviceInfo.sdkApiVersion >= 23;
  }

  /** 读取当前已经提交的字库。损坏记录不参与路径拼接或后续写入。 */
  static state(context: common.Context): HarmonySubtitleFontState {
    let raw: string;
    try {
      raw = fileIo.readTextSync(HarmonySubtitleFonts.root(context) + '/library.json');
    } catch (error) {
      if ((error as BusinessError).code === 13900002) { return { enabled: false, fonts: [] }; }
      throw error as Error;
    }
    const snapshot = JSON.parse(raw) as HarmonySubtitleFontState;
    if (!snapshot || typeof snapshot.enabled !== 'boolean' || !Array.isArray(snapshot.fonts) ||
      snapshot.fonts.length > MAX_FONTS) {
      throw new Error('字体设置暂不可用，请重试。');
    }
    const ids: Set<string> = new Set<string>();
    for (const font of snapshot.fonts) {
      if (!font || typeof font.id !== 'string' || !/^[0-9a-f]{64}$/.test(font.id) ||
        typeof font.name !== 'string' || font.name.length === 0 ||
        !['ttf', 'otf', 'ttc'].includes(font.format) || !Number.isSafeInteger(font.bytes) ||
        font.bytes <= 0 || font.bytes > MAX_FONT_BYTES || ids.has(font.id)) {
        throw new Error('字体设置暂不可用，请重试。');
      }
      ids.add(font.id);
    }
    return snapshot;
  }

  /** 追加一个经引擎验证的字体。相同内容重复选择时沿用已有记录与次序。 */
  static importFont(context: common.Context, uri: string): Promise<HarmonySubtitleFontState> {
    return HarmonySubtitleFonts.change(async () => {
      const snapshot = HarmonySubtitleFonts.state(context);
      const root = HarmonySubtitleFonts.root(context);
      const format = HarmonySubtitleFonts.fileFormat(uri);
      await HarmonySubtitleFonts.ensureDirectory(root);
      await HarmonySubtitleFonts.cleanup(context, snapshot);
      const pending = root + '/import-' + util.generateRandomUUID() + '.' + format;
      try {
        const copied = await HarmonySubtitleFonts.copyFont(uri, pending, format);
        const known = snapshot.fonts.find((font: HarmonySubtitleFont): boolean => font.id === copied.id);
        const acceptedBytes = snapshot.fonts.reduce((sum: number, font: HarmonySubtitleFont): number => sum + font.bytes, 0);
        if (!known && (snapshot.fonts.length >= MAX_FONTS || acceptedBytes + copied.bytes > MAX_LIBRARY_BYTES)) {
          throw new Error('字体文件或字库超过容量上限。');
        }
        copied.name = HarmonySubtitleFonts.fontName(pending);
        // 重导同一文件时连同缺失的副本一起恢复，保留原启用规则和排序。
        await fileIo.rename(pending, HarmonySubtitleFonts.path(context, known ?? copied));
        await HarmonySubtitleFonts.syncDirectory(root);
        if (!known) {
          snapshot.fonts.push(copied);
        }
        snapshot.enabled = true;
        await HarmonySubtitleFonts.save(context, snapshot);
        return snapshot;
      } catch (error) {
        await HarmonySubtitleFonts.recoverUncommitted(context);
        throw error as Error;
      } finally {
        await fileIo.unlink(pending).catch(() => {});
      }
    });
  }

  /** 开关只影响播放使用，不移动或删除本地文件。 */
  static setEnabled(context: common.Context, enabled: boolean): Promise<HarmonySubtitleFontState> {
    return HarmonySubtitleFonts.change(async () => {
      const snapshot = HarmonySubtitleFonts.state(context);
      const next = enabled && snapshot.fonts.length > 0;
      if (snapshot.enabled === next) { return snapshot; }
      snapshot.enabled = next;
      await HarmonySubtitleFonts.save(context, snapshot);
      return snapshot;
    });
  }

  /** 依据稳定字体 ID 调整一个位置，避免异步点击串用已经改变的行号。 */
  static move(context: common.Context, id: string, step: number): Promise<HarmonySubtitleFontState> {
    return HarmonySubtitleFonts.change(async () => {
      const snapshot = HarmonySubtitleFonts.state(context);
      const index = snapshot.fonts.findIndex((font: HarmonySubtitleFont): boolean => font.id === id);
      const next = index + step;
      if (index < 0 || Math.abs(step) !== 1 || next < 0 || next >= snapshot.fonts.length) { return snapshot; }
      const font = snapshot.fonts[index];
      snapshot.fonts[index] = snapshot.fonts[next];
      snapshot.fonts[next] = font;
      await HarmonySubtitleFonts.save(context, snapshot);
      return snapshot;
    });
  }

  /** 先从耐久清单移除，再回收字库文件。已经注册的播放字体可继续到当前播放结束。 */
  static remove(context: common.Context, id: string): Promise<HarmonySubtitleFontState> {
    return HarmonySubtitleFonts.change(async () => {
      const snapshot = HarmonySubtitleFonts.state(context);
      const font = snapshot.fonts.find((item: HarmonySubtitleFont): boolean => item.id === id);
      if (!font) { return snapshot; }
      snapshot.fonts = snapshot.fonts.filter((item: HarmonySubtitleFont): boolean => item.id !== id);
      if (snapshot.fonts.length === 0) { snapshot.enabled = false; }
      await HarmonySubtitleFonts.save(context, snapshot);
      await fileIo.unlink(HarmonySubtitleFonts.path(context, font)).catch(() => {});
      return snapshot;
    });
  }

  /** 文本字幕按字库顺序尝试字体，损坏或丢失时继续向下，最后保留系统缺字回退。 */
  static async playbackFamilies(context: common.Context): Promise<string> {
    // 不和导入、删除的文件事务交错，也避免两个窗口同时注册同一别名。
    const work = HarmonySubtitleFonts.changes.then(() => HarmonySubtitleFonts.loadFamilies(context));
    HarmonySubtitleFonts.changes = work.then((): void => {}, (): void => {});
    return work;
  }

  /** 新版系统异步解析字体，旧版使用兼容的 TTF/OTF 注册接口。 */
  private static async loadFamilies(context: common.Context): Promise<string> {
    try {
      const snapshot = HarmonySubtitleFonts.state(context);
      if (!snapshot.enabled || snapshot.fonts.length === 0) { return SYSTEM_FONT; }
      const collection = text.FontCollection.getGlobalInstance();
      const names: string[] = [];
      for (const font of snapshot.fonts) {
        if (font.format === 'ttc' && !HarmonySubtitleFonts.allowsCollection()) { continue; }
        const path = HarmonySubtitleFonts.path(context, font);
        const alias = 'mp_subtitle_' + font.id;
        try {
          if ((await fileIo.stat(path)).size !== font.bytes) { continue; }
          if (!HarmonySubtitleFonts.registered.has(alias)) {
            if (HarmonySubtitleFonts.allowsCollection()) {
              await collection.loadFontWithCheck(alias, 'file://' + path, 0);
            } else if (deviceInfo.sdkApiVersion >= 18) {
              HarmonySubtitleFonts.fontName(path);
              await collection.loadFont(alias, 'file://' + path);
            } else {
              HarmonySubtitleFonts.fontName(path);
              collection.loadFontSync(alias, 'file://' + path);
            }
            HarmonySubtitleFonts.registered.add(alias);
          }
          names.push(alias);
        } catch {
          // 一条异常字体不影响其余可用字体和系统回退。
        }
      }
      names.push(SYSTEM_FONT);
      return names.join(',');
    } catch {
      return SYSTEM_FONT;
    }
  }

  /** 多个面板操作共用一条提交队列，读改写持久清单期间不互相覆盖。 */
  private static change(operation: () => Promise<HarmonySubtitleFontState>): Promise<HarmonySubtitleFontState> {
    const work = HarmonySubtitleFonts.changes.then(operation);
    HarmonySubtitleFonts.changes = work.then((): void => {}, (): void => {});
    return work;
  }

  /** 先同步暂存清单，再原子替换清单。读取方始终能看到一份完整内容。 */
  private static async save(context: common.Context, state: HarmonySubtitleFontState): Promise<void> {
    const root = HarmonySubtitleFonts.root(context);
    const pending = root + '/library.next';
    try {
      const output = await fileIo.open(pending, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        const bytes = new util.TextEncoder().encodeInto(JSON.stringify(state));
        const encoded = new ArrayBuffer(bytes.byteLength);
        new Uint8Array(encoded).set(bytes);
        await HarmonySubtitleFonts.writeAll(output.fd, encoded);
        await fileIo.fsync(output.fd);
      } finally {
        await fileIo.close(output);
      }
      await fileIo.rename(pending, root + '/library.json');
      await HarmonySubtitleFonts.syncDirectory(root);
    } finally {
      await fileIo.unlink(pending).catch(() => {});
    }
  }

  /** 文件区由 App 私有，重复导入时复用已经存在的目录。 */
  private static async ensureDirectory(root: string): Promise<void> {
    try {
      if (await fileIo.access(root)) { return; }
    } catch (error) {
      if ((error as BusinessError).code !== 13900002) { throw error as Error; }
    }
    await fileIo.mkdir(root);
  }

  /** 先让字体文件的目录项落盘，再登记引用它的清单。 */
  private static async syncDirectory(root: string): Promise<void> {
    const folder = await fileIo.open(root, fileIo.OpenMode.READ_ONLY);
    try { await fileIo.fsync(folder.fd); } finally { await fileIo.close(folder); }
  }

  /** 已完成登记的字体和字体路径均位于本机 App 文件区。 */
  private static root(context: common.Context): string {
    return context.filesDir + '/subtitle-fonts';
  }

  /** 磁盘名称由验证过的摘要和格式构成。 */
  private static path(context: common.Context, font: HarmonySubtitleFont): string {
    return HarmonySubtitleFonts.root(context) + '/' + font.id + '.' + font.format;
  }

  /** 回收上一次进程中断留下的暂存文件及清单外的已完成拷贝。 */
  private static async cleanup(context: common.Context, state: HarmonySubtitleFontState): Promise<void> {
    const root = HarmonySubtitleFonts.root(context);
    const retained = new Set<string>(state.fonts.map((font: HarmonySubtitleFont): string => font.id + '.' + font.format));
    for (const entry of await fileIo.listFile(root)) {
      if (!retained.has(entry) && /^(?:[0-9a-f]{64}|import-[0-9a-f-]{36})\.(?:ttf|otf|ttc)$/.test(entry)) {
        await fileIo.unlink(root + '/' + entry).catch(() => {});
      }
    }
  }

  /** 导入失败后尽力回收临时数据，同时保留原失败原因。 */
  private static async recoverUncommitted(context: common.Context): Promise<void> {
    try { await HarmonySubtitleFonts.cleanup(context, HarmonySubtitleFonts.state(context)); } catch {}
  }

  /** 文件选择器类型提示和实际导入统一判断平台支持的格式。 */
  private static fileFormat(uri: string): string {
    const name = new fileUri.FileUri(uri).name.toLowerCase();
    const format = name.slice(name.lastIndexOf('.') + 1);
    if (!name.includes('.') || (!['ttf', 'otf'].includes(format) &&
      !(format === 'ttc' && HarmonySubtitleFonts.allowsCollection()))) {
      throw new Error('无法读取所选字体。');
    }
    return format;
  }

  /** 从文件 URI 分块读取，核对实际大小和格式并计算完整内容摘要。 */
  private static async copyFont(uri: string, path: string, format: string): Promise<HarmonySubtitleFont> {
    const input = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat = await fileIo.stat(input.fd);
      if (!stat.isFile() || stat.size < 12) { throw new Error('无法读取所选字体。'); }
      if (stat.size > MAX_FONT_BYTES) { throw new Error('字体文件或字库超过容量上限。'); }
      const output = await fileIo.open(path, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        const digest = cryptoFramework.createMd('SHA256');
        const headerBuffer = new ArrayBuffer(4);
        const header = new Uint8Array(headerBuffer);
        let total = 0;
        while (total < stat.size) {
          const buffer = new ArrayBuffer(Math.min(CHUNK_BYTES, stat.size - total));
          const count = await fileIo.read(input.fd, buffer);
          if (count <= 0 || count > buffer.byteLength) { throw new Error('无法读取所选字体。'); }
          const chunk = count === buffer.byteLength ? buffer : buffer.slice(0, count);
          if (total < header.byteLength) {
            header.set(new Uint8Array(chunk, 0, Math.min(count, header.byteLength - total)), total);
            if (total + count >= header.byteLength && !HarmonySubtitleFonts.validHeader(headerBuffer, format)) {
              throw new Error('无法读取所选字体。');
            }
          }
          await digest.update({ data: new Uint8Array(chunk) });
          await HarmonySubtitleFonts.writeAll(output.fd, chunk);
          total += count;
        }
        if (await fileIo.read(input.fd, new ArrayBuffer(1)) !== 0) { throw new Error('无法读取所选字体。'); }
        await fileIo.fsync(output.fd);
        const result = await digest.digest();
        const id = Array.from(result.data).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
        return { id, name: '', format, bytes: total };
      } finally {
        await fileIo.close(output);
      }
    } finally {
      await fileIo.close(input);
    }
  }

  /** 文件提供方和沙盒均可能短写，持续写到整段提交。 */
  private static async writeAll(fd: number, chunk: ArrayBuffer): Promise<void> {
    let written = 0;
    while (written < chunk.byteLength) {
      const progress = await fileIo.write(fd, written === 0 ? chunk : chunk.slice(written));
      if (progress <= 0 || progress > chunk.byteLength - written) { throw new Error('字体设置暂不可用，请重试。'); }
      written += progress;
    }
  }

  /** 对照容器标记拒绝扩展名与内容不符的字体。 */
  private static validHeader(buffer: ArrayBuffer, format: string): boolean {
    if (buffer.byteLength < 4) { return false; }
    const signature = new DataView(buffer).getUint32(0);
    return (format === 'ttf' && (signature === 0x00010000 || signature === 0x74727565)) ||
      (format === 'otf' && signature === 0x4F54544F) || (format === 'ttc' && signature === 0x74746366);
  }

  /** 使用系统字体解析器验证数据并取得显示名。 */
  private static fontName(path: string): string {
    const face = drawing.Typeface.makeFromFile(path);
    const family = face?.getFamilyName().trim().slice(0, 120) ?? '';
    if (!family) { throw new Error('无法读取所选字体。'); }
    return family;
  }
}
