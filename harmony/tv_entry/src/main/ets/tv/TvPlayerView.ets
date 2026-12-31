import { media } from '@kit.MediaKit';
import { KeyCode } from '@kit.InputKit';
import { MpRemoteImage } from '@moviepilot/core_rust_bridge';
import { TvColors, TvPillButton } from './TvComponents';

export interface TvPlaybackSpec {
  url: string;
  title: string;
  subtitle: string;
  artworkUrl: string;
  isAudio: boolean;
  lyricsLrc: string;
  headers: Record<string, string>;
  itemId: string;
  server: string;
  resumePositionMs: number;
}

interface LrcLine {
  timeMs: number;
  text: string;
}

function parseLrcLines(raw: string): LrcLine[] {
  if (!raw || raw.trim().length === 0) { return []; }
  const out: LrcLine[] = [];
  const lines = raw.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const m = /^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)$/.exec(lines[i].trim());
    if (!m) { continue; }
    const min = Number.parseInt(m[1], 10) || 0;
    const sec = Number.parseInt(m[2], 10) || 0;
    const msStr = (m[3] || '0').padEnd(3, '0').substring(0, 3);
    const ms = Number.parseInt(msStr, 10) || 0;
    const txt = (m[4] || '').trim();
    if (txt.length > 0) {
      out.push({ timeMs: (min * 60 + sec) * 1000 + ms, text: txt });
    }
  }
  out.sort((a: LrcLine, b: LrcLine) => a.timeMs - b.timeMs);
  return out;
}

function formatClock(ms: number): string {
  const totalSec = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(totalSec / 3600);
  const m = Math.floor((totalSec % 3600) / 60);
  const s = totalSec % 60;
  const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
  return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`;
}

/**
 * 鸿蒙智慧屏全屏音视频播放器（基于系统 @kit.MediaKit AVPlayer + XComponent）：
 * - 视频模式：4K 硬件解码 + 遥控器方向键 ±10s 快进快退 / 确认键播放暂停 / 返回键退出；
 * - 音乐模式：专辑封面动态氛围背景 + LRC 实时同步滚动歌词 + 遥控器播控。
 */
@Component
export struct TvPlayerView {
  @Prop spec: TvPlaybackSpec = {
    url: '', title: '', subtitle: '', artworkUrl: '', isAudio: false,
    lyricsLrc: '', headers: {}, itemId: '', server: '', resumePositionMs: 0
  };
  onClose: () => void = () => {};

  private xController: XComponentController = new XComponentController();
  private avPlayer: media.AVPlayer | null = null;
  private playerGeneration: number = 0;
  private creatingPlayer: boolean = false;
  private surfaceId: string = '';
  @State private isPlaying: boolean = false;
  @State private currentMs: number = 0;
  @State private durationMs: number = 0;
  @State private controlsVisible: boolean = true;
  @State private statusMessage: string = '正在缓冲…';
  @State private lyrics: LrcLine[] = [];

  /** 音乐不依赖视频窗口，视频等首个有效画布再启动。 */
  aboutToAppear(): void {
    this.lyrics = parseLrcLines(this.spec.lyricsLrc);
    if (this.spec.isAudio) {
      this.startAvPlayer().catch(() => {});
    }
  }

  /** 页面退出时让尚未完成的播放器创建请求一并失效。 */
  aboutToDisappear(): void {
    this.releasePlayer();
  }

  /** 清理旧会话，阻止旧回调覆盖新播放器的进度。 */
  private releasePlayer(): void {
    this.playerGeneration++;
    this.creatingPlayer = false;
    const p = this.avPlayer;
    this.avPlayer = null;
    if (p) {
      p.release().catch(() => {});
    }
  }

  /** 画布重建只切换输出窗口，不重复定位到初始断点或启动已暂停的媒体。 */
  private bindVideoSurface(id: string): void {
    if (id.length === 0) { return; }
    this.surfaceId = id;
    const player = this.avPlayer;
    if (!player) {
      if (!this.creatingPlayer) { this.startAvPlayer().catch(() => {}); }
      return;
    }
    if (player.state === 'playing' || player.state === 'paused' ||
      player.state === 'prepared' || player.state === 'completed') {
      player.surfaceId = id;
    }
  }

  /** 等待系统创建播放器时允许切换画布；准备完成后只绑定最后到达的窗口。 */
  private async startAvPlayer(): Promise<void> {
    this.releasePlayer();
    if (!this.spec.url) {
      this.statusMessage = '播放地址无效';
      return;
    }
    const generation = this.playerGeneration;
    this.creatingPlayer = true;
    try {
      const player = await media.createAVPlayer();
      if (generation !== this.playerGeneration) {
        player.release().catch(() => {});
        return;
      }
      this.avPlayer = player;
      player.on('stateChange', (state: string) => {
        if (this.avPlayer !== player) { return; }
        if (state === 'initialized') {
          if (!this.spec.isAudio && this.surfaceId.length > 0) {
            player.surfaceId = this.surfaceId;
          }
          player.prepare().catch(() => {});
        } else if (state === 'prepared') {
          if (!this.spec.isAudio && player.surfaceId !== this.surfaceId) {
            player.surfaceId = this.surfaceId;
          }
          this.durationMs = player.duration > 0 ? player.duration : 0;
          this.statusMessage = '';
          if (this.spec.resumePositionMs > 3000) {
            player.seek(this.spec.resumePositionMs);
          }
          player.play().catch(() => {});
        } else if (state === 'playing') {
          this.isPlaying = true;
          this.statusMessage = '';
        } else if (state === 'paused') {
          this.isPlaying = false;
        } else if (state === 'completed') {
          this.isPlaying = false;
        }
      });
      player.on('timeUpdate', (time: number) => {
        if (this.avPlayer !== player) { return; }
        this.currentMs = time;
      });
      player.on('error', () => {
        if (this.avPlayer !== player) { return; }
        this.statusMessage = '媒体流加载失败，请检查网络连接';
      });
      player.url = this.spec.url;
    } catch {
      if (generation === this.playerGeneration) { this.statusMessage = '初始化播放器失败'; }
    } finally {
      if (generation === this.playerGeneration) { this.creatingPlayer = false; }
    }
  }

  /** 仅遥控器主动操作改变播放状态。 */
  private togglePlayPause(): void {
    const p = this.avPlayer;
    if (!p) { return; }
    if (this.isPlaying) {
      p.pause().catch(() => {});
    } else {
      p.play().catch(() => {});
    }
  }

  /** 将快进快退限制在媒体有效时长内。 */
  private seekBy(deltaMs: number): void {
    const p = this.avPlayer;
    if (!p || this.durationMs <= 0) { return; }
    const next = Math.max(0, Math.min(this.durationMs, this.currentMs + deltaMs));
    p.seek(next);
    this.currentMs = next;
  }

  /** 按当前播放位置查找已开始的最后一行歌词。 */
  private activeLyricIndex(): number {
    let idx = 0;
    for (let i = 0; i < this.lyrics.length; i++) {
      if (this.lyrics[i].timeMs <= this.currentMs) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  build() {
    Stack() {
      if (this.spec.isAudio) {
        // 全屏音乐模式：羽化专辑氛围背景 + 左封面右 LRC 同步歌词
        Stack() {
          Column().width('100%').height('100%').backgroundColor(TvColors.CANVAS)
          if (this.spec.artworkUrl.length > 0) {
            MpRemoteImage({
              src: this.spec.artworkUrl,
              imgWidth: '100%',
              imgHeight: '100%',
              fit: ImageFit.Cover,
              placeholderColor: TvColors.CANVAS
            })
              .width('100%').height('100%').opacity(0.45).blur(44)
          }
          Column().width('100%').height('100%').backgroundColor('#8807090F')

          Column({ space: 22 }) {
            Row({ space: 14 }) {
              TvPillButton({ label: '返回', onTap: () => { this.onClose(); } })
              Text('全屏音乐')
                .fontSize(20).fontWeight(FontWeight.Bold).fontColor(TvColors.TEXT_PRIMARY)
              Blank()
              if (this.statusMessage.length > 0) {
                Text(this.statusMessage).fontSize(13).fontColor(TvColors.GOLD)
              }
            }.width('100%')

            Row({ space: 48 }) {
              Column({ space: 14 }) {
                if (this.spec.artworkUrl.length > 0) {
                  MpRemoteImage({
                    src: this.spec.artworkUrl,
                    imgWidth: 240,
                    imgHeight: 240,
                    imgRadius: 24,
                    fit: ImageFit.Cover,
                    placeholderColor: TvColors.DEEP_SURFACE
                  })
                    .width(240).height(240).borderRadius(24).clip(true)
                    .border({ width: 1.5, color: TvColors.SPECULAR_RIM })
                    .shadow({ radius: 36, color: '#CC000000', offsetY: 18 })
                } else {
                  Image($r('app.media.brandmark'))
                    .width(240).height(240).borderRadius(24).objectFit(ImageFit.Cover)
                    .border({ width: 1.5, color: TvColors.SPECULAR_RIM })
                    .shadow({ radius: 36, color: '#CC000000', offsetY: 18 })
                }
                Text(this.spec.title)
                  .fontSize(24).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(1)
                if (this.spec.subtitle.length > 0) {
                  Text(this.spec.subtitle).fontSize(15).fontColor(TvColors.TEXT_SECONDARY).maxLines(1)
                }
              }
              .width(300)
              .alignItems(HorizontalAlign.Center)

              Column({ space: 14 }) {
                if (this.lyrics.length === 0) {
                  Text('纯音乐 / 暂无同步歌词')
                    .fontSize(18).fontColor(TvColors.TEXT_SECONDARY)
                } else {
                  ForEach(this.lyrics.slice(Math.max(0, this.activeLyricIndex() - 2), this.activeLyricIndex() + 5),
                    (line: LrcLine) => {
                      Text(line.text)
                        .fontSize(line.timeMs === this.lyrics[this.activeLyricIndex()]?.timeMs ? 24 : 17)
                        .fontWeight(line.timeMs === this.lyrics[this.activeLyricIndex()]?.timeMs ? FontWeight.Bold : FontWeight.Normal)
                        .fontColor(line.timeMs === this.lyrics[this.activeLyricIndex()]?.timeMs ? '#FFFFFF' : TvColors.TEXT_MUTED)
                        .maxLines(2)
                    },
                    (line: LrcLine) => `${line.timeMs}_${line.text}`)
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .layoutWeight(1)
            .width('100%')
            .alignItems(VerticalAlign.Center)

            // 底部音乐进度与遥控器播控胶囊
            Column({ space: 12 }) {
              Row({ space: 12 }) {
                Text(formatClock(this.currentMs)).fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY)
                Stack({ alignContent: Alignment.Start }) {
                  Row().width('100%').height(5).borderRadius(3).backgroundColor('#38FFFFFF')
                  Row()
                    .width(`${this.durationMs > 0 ? Math.min(100, Math.round(this.currentMs * 100 / this.durationMs)) : 0}%`)
                    .height(5).borderRadius(3).backgroundColor('#FFFFFF')
                }.layoutWeight(1)
                Text(formatClock(this.durationMs)).fontSize(12.5).fontColor(TvColors.TEXT_SECONDARY)
              }.width('100%')

              Row({ space: 16 }) {
                TvPillButton({ label: '快退 10 秒', onTap: () => { this.seekBy(-10000); } })
                TvPillButton({
                  label: this.isPlaying ? '暂停播放' : '继续播放',
                  primary: true,
                  onTap: () => { this.togglePlayPause(); }
                })
                TvPillButton({ label: '快进 10 秒', onTap: () => { this.seekBy(10000); } })
              }
            }
            .width('100%')
          }
          .width('100%').height('100%')
          .padding({ left: 52, right: 52, top: 28, bottom: 32 })
        }
      } else {
        // 全屏视频播放模式（XComponent 4K 硬件解码）
        Stack() {
          XComponent({
            id: 'tv_avplayer_surface',
            type: XComponentType.SURFACE,
            controller: this.xController
          })
            .width('100%')
            .height('100%')
            .onLoad(() => {
              this.bindVideoSurface(this.xController.getXComponentSurfaceId());
            })

          if (this.controlsVisible || this.statusMessage.length > 0) {
            Column() {
              Row({ space: 14 }) {
                TvPillButton({ label: '退出播放', onTap: () => { this.onClose(); } })
                Column({ space: 2 }) {
                  Text(this.spec.title).fontSize(20).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').maxLines(1)
                  if (this.spec.subtitle.length > 0) {
                    Text(this.spec.subtitle).fontSize(13).fontColor(TvColors.TEXT_SECONDARY).maxLines(1)
                  }
                }.alignItems(HorizontalAlign.Start)
                Blank()
                if (this.statusMessage.length > 0) {
                  Text(this.statusMessage).fontSize(14).fontColor(TvColors.GOLD)
                }
              }
              .width('100%')
              .padding({ left: 40, right: 40, top: 24, bottom: 20 })
              .linearGradient({
                direction: GradientDirection.Bottom,
                colors: [['#CC000000', 0.0], ['#00000000', 1.0]]
              })

              Blank()

              Column({ space: 12 }) {
                Row({ space: 12 }) {
                  Text(formatClock(this.currentMs)).fontSize(13).fontColor('#FFFFFF')
                  Stack({ alignContent: Alignment.Start }) {
                    Row().width('100%').height(5).borderRadius(3).backgroundColor('#45FFFFFF')
                    Row()
                      .width(`${this.durationMs > 0 ? Math.min(100, Math.round(this.currentMs * 100 / this.durationMs)) : 0}%`)
                      .height(5).borderRadius(3).backgroundColor('#FFFFFF')
                  }.layoutWeight(1)
                  Text(formatClock(this.durationMs)).fontSize(13).fontColor('#FFFFFF')
                }.width('100%')

                Row({ space: 14 }) {
                  TvPillButton({ label: '快退 10 秒', onTap: () => { this.seekBy(-10000); } })
                  TvPillButton({
                    label: this.isPlaying ? '暂停' : '播放',
                    primary: true,
                    onTap: () => { this.togglePlayPause(); }
                  })
                  TvPillButton({ label: '快进 10 秒', onTap: () => { this.seekBy(10000); } })
                }
              }
              .width('100%')
              .padding({ left: 40, right: 40, top: 20, bottom: 28 })
              .linearGradient({
                direction: GradientDirection.Top,
                colors: [['#D8000000', 0.0], ['#00000000', 1.0]]
              })
            }
            .width('100%')
            .height('100%')
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#000000')
      }
    }
    .width('100%')
    .height('100%')
    .focusable(true)
    .onKeyEvent((e: KeyEvent) => {
      if (e.type !== KeyType.Up) { return; }
      if (e.keyCode === KeyCode.KEYCODE_DPAD_LEFT) {
        this.controlsVisible = true;
        this.seekBy(-10000);
      } else if (e.keyCode === KeyCode.KEYCODE_DPAD_RIGHT) {
        this.controlsVisible = true;
        this.seekBy(10000);
      } else if (e.keyCode === KeyCode.KEYCODE_MEDIA_PLAY_PAUSE || e.keyCode === KeyCode.KEYCODE_SPACE) {
        this.controlsVisible = true;
        this.togglePlayPause();
      } else if (e.keyCode === KeyCode.KEYCODE_DPAD_UP || e.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
        this.controlsVisible = !this.controlsVisible;
      }
    })
  }
}
