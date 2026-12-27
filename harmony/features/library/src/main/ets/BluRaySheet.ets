import { util } from '@kit.ArkTS';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { MpPlaybackChapter, RustCoreBridge } from '@moviepilot/core_rust_bridge';
import { HarmonyDiscMenuView, decodeSubtitleBytes, formatMediaDurationMs, HarmonyPlaybackRequest, HarmonySubtitleOption } from '@moviepilot/media_player';
import {
  CinematicPanel, HarmonyAppearanceStore, HarmonyFormDivider, HarmonyFormValueRow,
  HarmonySheetHeader, harmonyText, mpSecondaryText
} from '@moviepilot/design_system';

/** 当前半模态里的系统授权和文件名，退出时不持久化 URI。 */
interface BluRaySelection {
  uri: string;
  isDirectory: boolean;
  name: string;
}

/** 由原盘列表提供的一段连续时间轴。 */
interface BluRayPlaylist {
  id: number;
  durationMs: number;
  chapterPositionsMs: number[];
}

/** Rust 从授权目录读取的字幕，保留原始编码供播放器识别。 */
interface BluRaySubtitle {
  name: string;
  format: string;
  base64: string;
}

/** 光盘桥接返回的列表、流租约或错误码。 */
interface BluRayReply {
  playlists?: BluRayPlaylist[];
  mainPlaylistID?: number;
  subtitles?: BluRaySubtitle[];
  url?: string;
  token?: string;
  code?: string;
}

const MAX_SUBTITLES = 12;
const MAX_SUBTITLE_BYTES = 2 * 1024 * 1024;
const MAX_SUBTITLE_TOTAL_BYTES = 8 * 1024 * 1024;

/** 本机蓝光选择和列表播放，沿用文件管理的原生半模态和表单行。 */
@Component
export struct HarmonyBluRaySheet {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_PENDING_LOCALE) pendingLocale: string = '';
  @State private source: BluRaySelection | null = null;
  @State private playlists: BluRayPlaylist[] = [];
  @State private discoveredSubtitles: HarmonySubtitleOption[] = [];
  @State private selectedSubtitles: HarmonySubtitleOption[] = [];
  @State private mainPlaylistID: number = -1;
  @State private busy: boolean = false;
  @State private showDiscMenu: boolean = false;
  @State private message: string = '';
  private generation: number = 0;
  private readonly folderPickerAvailable: boolean =
    canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection');
  onCancel: () => void = () => {};
  onPlay: (request: HarmonyPlaybackRequest) => void = () => {};

  /** 退出后忽略迟到的选取与扫描结果，并在起播回调中回收租约。 */
  aboutToDisappear(): void {
    this.showDiscMenu = false;
    this.generation++;
  }

  /** 获取当前应用语言的光盘标签或格式化文案。 */
  private label(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.pendingLocale || this.locale, this.getUIContext(), key, ...args);
  }

  /** 交给 Rust 复制只读描述符，原始描述符在任务排队后即可关闭。 */
  private async open(source: BluRaySelection, playlist?: number): Promise<BluRayReply> {
    const file = await fileIo.open(source.uri, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NONBLOCK);
    let pending: Promise<string>;
    try {
      const stat = await fileIo.stat(file.fd);
      if (source.isDirectory ? !stat.isDirectory() : !stat.isFile()) {
        return { code: 'unreadable' };
      }
      pending = RustCoreBridge.localBluRayJson(file.fd, source.isDirectory, playlist);
    } finally {
      await fileIo.close(file);
    }
    return JSON.parse(await pending) as BluRayReply;
  }

  /** 打开适用的系统选择器，选取成功后才替换此前的光盘列表。 */
  private async select(isDirectory: boolean): Promise<void> {
    if (this.busy) { return; }
    const generation = ++this.generation;
    this.busy = true;
    this.message = '';
    try {
      const options: picker.DocumentSelectOptions = { maxSelectNumber: 1 };
      if (isDirectory) {
        options.selectMode = picker.DocumentSelectMode.FOLDER;
      } else {
        options.fileSuffixFilters = ['ISO|.iso'];
      }
      const uris = await new picker.DocumentViewPicker().select(options);
      if (generation !== this.generation || uris.length === 0) { return; }
      this.source = null;
      this.playlists = [];
      this.discoveredSubtitles = [];
      this.selectedSubtitles = [];
      const source: BluRaySelection = { uri: uris[0], isDirectory, name: new fileUri.FileUri(uris[0]).name };
      const reply = await this.open(source);
      if (generation !== this.generation) { return; }
      if (!reply.playlists?.length) {
        switch (reply.code) {
          case 'protected': this.message = '此光盘受保护，无法播放。'; break;
          case 'no_titles': this.message = '此光盘没有可播放的列表。'; break;
          default: this.message = '无法读取蓝光光盘，请检查文件或文件夹。';
        }
        return;
      }
      this.source = source;
      this.mainPlaylistID = reply.mainPlaylistID ?? -1;
      this.playlists = reply.playlists;
      this.discoveredSubtitles = this.decodeSidecarSubtitles(reply.subtitles ?? []);
    } catch {
      if (generation === this.generation) { this.message = '无法读取蓝光光盘，请检查文件或文件夹。'; }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
  }

  /** 将已授权目录返回的字幕转换为播放器可读取的本地轨道。 */
  private decodeSidecarSubtitles(subtitles: BluRaySubtitle[]): HarmonySubtitleOption[] {
    const decoder = new util.Base64Helper();
    const result: HarmonySubtitleOption[] = [];
    for (const item of subtitles) {
      try {
        const text = decodeSubtitleBytes(decoder.decodeSync(item.base64));
        if (text.trim().length > 0) {
          result.push(this.subtitleTrack(item.name, item.format, text, `disc-folder-${result.length}`));
        }
      } catch { /* 单条无效字幕不影响读取光盘。 */ }
    }
    return result;
  }

  /** 系统授权范围内分段读取普通字幕文件，达到已知长度后检查文件是否变化。 */
  private async readPickedSubtitle(uri: string, remaining: number): Promise<Uint8Array> {
    const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NONBLOCK);
    try {
      const stat = await fileIo.stat(file.fd);
      if (!stat.isFile() || stat.size <= 0 || stat.size > Math.min(MAX_SUBTITLE_BYTES, remaining)) {
        throw new Error('无法读取字幕文件');
      }
      const bytes = new Uint8Array(stat.size);
      let offset = 0;
      while (offset < bytes.length) {
        const buffer = new ArrayBuffer(Math.min(65536, bytes.length - offset));
        const count = await fileIo.read(file.fd, buffer);
        if (count <= 0 || count > buffer.byteLength) { throw new Error('无法读取字幕文件'); }
        bytes.set(new Uint8Array(buffer, 0, count), offset);
        offset += count;
      }
      if (await fileIo.read(file.fd, new ArrayBuffer(1)) !== 0) { throw new Error('字幕文件已变化'); }
      return bytes;
    } finally {
      await fileIo.close(file);
    }
  }

  /** 给 ISO 或文件夹显式关联字幕，取消选择时保留已选择的内容。 */
  private async selectSubtitles(): Promise<void> {
    if (this.busy || !this.source) { return; }
    const generation = ++this.generation;
    this.busy = true;
    this.message = '';
    try {
      const options: picker.DocumentSelectOptions = {
        maxSelectNumber: MAX_SUBTITLES,
        fileSuffixFilters: ['SRT · ASS · SSA · VTT|.srt,.ass,.ssa,.vtt']
      };
      const uris = await new picker.DocumentViewPicker().select(options);
      if (generation !== this.generation || uris.length === 0) { return; }
      const accepted: HarmonySubtitleOption[] = [];
      let remaining = MAX_SUBTITLE_TOTAL_BYTES;
      for (const uri of uris) {
        try {
          const name = new fileUri.FileUri(uri).name;
          const format = name.split('.').pop()?.toLowerCase() ?? '';
          if (!name.includes('.') || !['srt', 'ass', 'ssa', 'vtt'].includes(format)) { continue; }
          const bytes = await this.readPickedSubtitle(uri, remaining);
          if (generation !== this.generation) { return; }
          const text = decodeSubtitleBytes(bytes);
          if (text.trim().length === 0) { continue; }
          remaining -= bytes.length;
          accepted.push(this.subtitleTrack(name, format, text, `disc-picked-${accepted.length}`));
        } catch { /* 保留本次成功选中的其它文件。 */ }
      }
      if (generation !== this.generation) { return; }
      if (accepted.length > 0) { this.selectedSubtitles = accepted; }
      if (accepted.length !== uris.length) { this.showSubtitleReadError(); }
    } catch {
      if (generation === this.generation) { this.showSubtitleReadError(); }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
  }

  /** 复用播放器的外部轨道字段，字幕内容不需要生成服务器 URL。 */
  private subtitleTrack(name: string, format: string, text: string, id: string): HarmonySubtitleOption {
    return { id, label: name, language: '', format, isExternal: true, localText: text };
  }

  /** 将选取和读取失败显示在原有表单错误行。 */
  private showSubtitleReadError(): void {
    this.message = '无法读取部分字幕，请选择 SRT、ASS、SSA 或 VTT 文件。';
  }

  /** 同一内容已被明确选取时只显示一次，优先保留手选文件。 */
  private playbackSubtitles(): HarmonySubtitleOption[] {
    const result = this.selectedSubtitles.slice();
    for (const subtitle of this.discoveredSubtitles) {
      if (result.length >= MAX_SUBTITLES) { break; }
      if (!this.selectedSubtitles.some((item: HarmonySubtitleOption) =>
        item.label === subtitle.label && item.localText === subtitle.localText)) {
        result.push(subtitle);
      }
    }
    return result;
  }

  /** 选择项右侧显示已授权字幕的文件名或数量。 */
  private subtitleSummary(): string {
    const subtitles = this.playbackSubtitles();
    if (subtitles.length === 1) { return subtitles[0].label; }
    return subtitles.length > 1 ? this.label('%d 项内容', subtitles.length) : '';
  }

  /** 播放完整列表，传递原盘章节并交由播放器管理本机流。 */
  private async play(playlist: BluRayPlaylist): Promise<void> {
    const source = this.source;
    if (this.busy || !source) { return; }
    const generation = ++this.generation;
    this.busy = true;
    this.message = '';
    try {
      const reply = await this.open(source, playlist.id);
      const token = reply.token;
      if (generation !== this.generation || !reply.url || !token) {
        if (token) { await RustCoreBridge.deviceSmbJson(JSON.stringify({ operation: 'close', token })); }
        if (generation === this.generation) { this.message = '无法播放此蓝光列表，请重试或选择其他列表。'; }
        return;
      }
      const chapters: MpPlaybackChapter[] = playlist.chapterPositionsMs.map(
        (startMs: number): MpPlaybackChapter => ({ startMs, title: '' }));
      const subtitles = this.playbackSubtitles();
      const preferredSubLang = this.selectedSubtitles.length === 1 ? this.selectedSubtitles[0].label : undefined;
      this.onCancel();
      this.onPlay({
        url: reply.url, title: source.name || this.label('蓝光光盘'), subtitle: this.playlistTitle(playlist),
        isAudio: false, isSessionBound: false, localStreamToken: token, bluRayDurationMs: playlist.durationMs,
        chapters, subtitles, preferredSubLang
      });
    } catch {
      if (generation === this.generation) { this.message = '无法播放此蓝光列表，请重试或选择其他列表。'; }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
  }

  /** 本机菜单沿用系统授权的只读描述符。内核复制后立即归还原始句柄。 */
  private async loadDiscMenu(): Promise<string> {
    const source = this.source;
    const generation = this.generation;
    if (!source || !this.showDiscMenu) { throw new Error('光盘已退出'); }
    const file = await fileIo.open(source.uri, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NONBLOCK);
    try {
      const stat = await fileIo.stat(file.fd);
      if (generation !== this.generation || !this.showDiscMenu ||
        (source.isDirectory ? !stat.isDirectory() : !stat.isFile())) { throw new Error('原盘不可用'); }
      return RustCoreBridge.openLocalDiscMenu(file.fd, source.isDirectory);
    } finally {
      await fileIo.close(file).catch(() => {});
    }
  }

  /** 只允许选择先前已从本机光盘识别出的标题，失败时仍可手动选择。 */
  private finishDiscMenu(id: number, message: string): void {
    if (!this.showDiscMenu) { return; }
    this.showDiscMenu = false;
    this.generation++;
    const title = this.playlists.find((entry: BluRayPlaylist) => entry.id === id);
    if (title) {
      this.play(title).catch(() => {});
    } else {
      this.message = message || (id >= 0 ? '原盘标题不可用' : '');
    }
  }

  /** 与远程 ISO 共用同一套菜单图形和遥控器事件处理。 */
  @Builder
  private discMenuBuilder() {
    HarmonyDiscMenuView({
      loadMenu: (): Promise<string> => this.loadDiscMenu(),
      onExit: (id: number, message: string): void => this.finishDiscMenu(id, message)
    })
  }

  /** 正片按光盘元数据标识，其它列表使用光盘编号。 */
  private playlistTitle(playlist: BluRayPlaylist): string {
    return playlist.id === this.mainPlaylistID
      ? this.label('播放正片') : this.label('播放列表 %@', String(playlist.id).padStart(5, '0'));
  }

  /** 显示可用来源及列表，时长沿用右侧字段样式。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.label('蓝光光盘'), cancelText: this.label('关闭'), onCancel: () => this.onCancel()
      })
      Scroll() {
        Column({ space: 12 }) {
          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            Column() {
              HarmonyFormValueRow({
                label: this.label('选择 ISO 镜像'), placeholder: '',
                value: this.source?.isDirectory === false ? this.source?.name ?? '' : '',
                onTap: () => { this.select(false).catch(() => {}); }
              })
              if (this.folderPickerAvailable) {
                HarmonyFormDivider()
                HarmonyFormValueRow({
                  label: this.label('选择蓝光文件夹'), placeholder: '',
                  value: this.source?.isDirectory === true ? this.source?.name ?? '' : '',
                  onTap: () => { this.select(true).catch(() => {}); }
                })
              }
              if (this.source) {
                HarmonyFormDivider()
                HarmonyFormValueRow({
                  label: this.label('原盘菜单'), value: '', placeholder: '',
                  onTap: () => { this.message = ''; this.showDiscMenu = true; }
                })
                HarmonyFormDivider()
                HarmonyFormValueRow({
                  label: this.label('选择字幕'), placeholder: '', value: this.subtitleSummary(),
                  onTap: () => { this.selectSubtitles().catch(() => {}); }
                })
              }
            }.enabled(!this.busy)
          }
          if (this.busy) {
            LoadingProgress().width(24).height(24).color(this.accentHex)
          }
          if (this.message.length > 0) {
            Text(this.label(this.message)).fontSize(13).fontColor(mpSecondaryText(this.isDark))
          }
          ForEach(this.playlists, (playlist: BluRayPlaylist) => {
            Column() {
              CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
                HarmonyFormValueRow({
                  label: this.playlistTitle(playlist), value: formatMediaDurationMs(playlist.durationMs),
                  onTap: () => { this.play(playlist).catch(() => {}); }
                })
              }
            }.enabled(!this.busy)
          }, (playlist: BluRayPlaylist) => String(playlist.id))
        }.width('100%')
      }.layoutWeight(1).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding({ left: 16, right: 16, bottom: 16 })
    .bindContentCover(this.showDiscMenu, this.discMenuBuilder(), {
      modalTransition: ModalTransition.NONE,
      onWillDismiss: (action: DismissContentCoverAction) => {
        this.finishDiscMenu(-1, '');
        action.dismiss();
      }
    })
  }
}
