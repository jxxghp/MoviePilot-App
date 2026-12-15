import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { MpPlaybackChapter, RustCoreBridge } from '@moviepilot/core_rust_bridge';
import { formatMediaDurationMs, HarmonyPlaybackRequest } from '@moviepilot/media_player';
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

/** 光盘桥接返回的列表、流租约或错误码。 */
interface BluRayReply {
  playlists?: BluRayPlaylist[];
  mainPlaylistID?: number;
  url?: string;
  token?: string;
  code?: string;
}

/** 本机蓝光选择和列表播放，沿用文件管理的原生半模态和表单行。 */
@Component
export struct HarmonyBluRaySheet {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_PENDING_LOCALE) pendingLocale: string = '';
  @State private source: BluRaySelection | null = null;
  @State private playlists: BluRayPlaylist[] = [];
  @State private mainPlaylistID: number = -1;
  @State private busy: boolean = false;
  @State private message: string = '';
  private generation: number = 0;
  private readonly folderPickerAvailable: boolean =
    canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection');
  onCancel: () => void = () => {};
  onPlay: (request: HarmonyPlaybackRequest) => void = () => {};

  /** 退出后忽略迟到的选取与扫描结果，并在起播回调中回收租约。 */
  aboutToDisappear(): void {
    this.generation++;
  }

  /** 获取当前应用语言的光盘标签或格式化文案。 */
  private label(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.pendingLocale || this.locale, this.getUIContext(), key, ...args);
  }

  /** 交给 Rust 复制只读描述符，原始描述符在任务排队后即可关闭。 */
  private async open(source: BluRaySelection, playlist?: number): Promise<BluRayReply> {
    const file = fileIo.openSync(source.uri, fileIo.OpenMode.READ_ONLY);
    let pending: Promise<string>;
    try {
      if (fileIo.statSync(file.fd).isDirectory() !== source.isDirectory) {
        return { code: 'unreadable' };
      }
      pending = RustCoreBridge.localBluRayJson(file.fd, source.isDirectory, playlist);
    } finally {
      fileIo.closeSync(file);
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
    } catch {
      if (generation === this.generation) { this.message = '无法读取蓝光光盘，请检查文件或文件夹。'; }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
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
      this.onCancel();
      this.onPlay({
        url: reply.url, title: source.name || this.label('蓝光光盘'), subtitle: this.playlistTitle(playlist),
        isAudio: false, isSessionBound: false, localStreamToken: token, bluRayDurationMs: playlist.durationMs,
        chapters
      });
    } catch {
      if (generation === this.generation) { this.message = '无法播放此蓝光列表，请重试或选择其他列表。'; }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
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
  }
}
