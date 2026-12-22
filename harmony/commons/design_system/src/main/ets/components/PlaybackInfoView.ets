import { PlaybackInfoOptions, PlaybackInformation, PlaybackInfoRow } from '../store/PlaybackInformation';
import { HarmonyAppearanceStore } from '../store/AppearanceStore';
import { PlaybackPreferencesStore } from '../store/PlaybackPreferencesStore';

/** 仅在已展示的数值发生变化时着色，重复刷新不会延长高亮。 */
@Component
struct PlaybackValue {
  @Prop @Watch('valueChanged') sample: PlaybackInformation = new PlaybackInformation();
  @Prop label: string = '';
  @Prop accent: string = '';
  @Prop duration: number = 0;
  @Prop fontScaleFactor: number = 1;
  @State private highlighted: boolean = false;
  private timer: number = -1;
  private previous: string = '';

  /** 使用每轮全新的快照查找本行，稳定行键不会保留旧值。 */
  private current(): string {
    return this.sample.rows.find((row: PlaybackInfoRow) => row.label === this.label)?.value ?? '';
  }

  /** 首次显示时保留基线，不触发高亮。 */
  aboutToAppear(): void { this.previous = this.current(); }

  /** 变化时重设本行的恢复计时。 */
  private valueChanged(): void {
    const next = this.current();
    if (this.previous === next) { return; }
    this.previous = next;
    this.clearTimer();
    if (this.duration <= 0) { return; }
    this.highlighted = true;
    this.timer = setTimeout(() => { this.highlighted = false; this.timer = -1; }, this.duration);
  }

  /** 取消上一条采样的高亮回调。 */
  private clearTimer(): void {
    if (this.timer !== -1) { clearTimeout(this.timer); this.timer = -1; }
    this.highlighted = false;
  }

  /** 不在已经销毁的组件上刷新。 */
  aboutToDisappear(): void { this.clearTimer(); }

  /** 根据密度和可用宽度排版，长文件名可以折行。 */
  build() {
    Row({ space: 6 }) {
      Text(this.label).fontSize(13 * this.fontScaleFactor).fontColor('#BBFFFFFF')
      Text(this.current()).fontSize(13 * this.fontScaleFactor).fontColor(this.highlighted ? this.accent : '#FFFFFF')
        .textAlign(TextAlign.End).layoutWeight(1)
    }.width('100%').padding({ top: 4 * this.fontScaleFactor, bottom: 4 * this.fontScaleFactor })
  }
}

/** 开播和详情共用的视频、动态范围或音频规格分组。 */
interface PlaybackBadgeGroup {
  kind: 'video' | 'hdr' | 'audio';
  primary: string;
  secondary: string;
  emphasized: boolean;
}

/** 预览、开播徽章和播放中面板复用的原生组件。 */
@Component
export struct PlaybackInfoView {
  @StorageLink(PlaybackPreferencesStore.KEY_INFO) settings: string = '';
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accent: string = '#317AF7';
  @Prop sample: PlaybackInformation = new PlaybackInformation();
  @Prop splash: boolean = false;
  @Prop preview: boolean = false;
  onClose: () => void = () => {};

  /** 读取偏好，预览和实播均采用相同的回退值。 */
  private options(): PlaybackInfoOptions { return new PlaybackInfoOptions(this.settings); }

  /** 根据用户设置和预览比例缩放文本。 */
  private unit(): number {
    const density = this.options().value('density');
    return (density === 'small' ? 0.92 : (density === 'large' ? 1.08 : 1)) * (this.preview ? 0.67 : 1);
  }

  /** 计算开播徽章锚点。 */
  private placement(): Alignment {
    const position = this.options().value('position');
    if (position === 'top_start') { return Alignment.TopStart; }
    if (position === 'top_end') { return Alignment.TopEnd; }
    if (position === 'bottom_start') { return Alignment.BottomStart; }
    return Alignment.BottomEnd;
  }

  /** 面板始终跟随主题，开播徽章允许使用独立颜色。 */
  private badgeColor(): string {
    const color = this.options().value('color');
    if (!this.splash || color === 'theme') { return this.accent; }
    if (color === 'white') { return '#FFFFFF'; }
    return color === 'cyan' ? '#4DD0E1' : '#E6C36A';
  }

  /** 三档面板宽度。 */
  private panelWidth(): string {
    const size = this.options().value('size');
    return size === 'compact' ? '60%' : (size === 'wide' ? '90%' : '84%');
  }

  /** 仅改变面板背景的不透明度，文字和徽章保持清晰。 */
  private panelColor(): string {
    const alpha = Math.round(Number(this.options().value('opacity')) * 2.55);
    return '#' + alpha.toString(16).padStart(2, '0') + '15161A';
  }

  /** 将常见标准画幅缩写为影院规格标签，非标准画幅保留原始尺寸。 */
  private compactResolution(raw: string): string {
    switch (raw) {
      case '7680 × 4320': return '8K';
      case '3840 × 2160':
      case '4096 × 2160': return '4K';
      case '2560 × 1440': return '1440p';
      case '1920 × 1080': return '1080p';
      case '1280 × 720': return '720p';
      default: return raw;
    }
  }

  /** 仅对高动态范围标记高光，标准 SDR 保持柔和中性样式。 */
  private isHighDynamicRange(raw: string): boolean {
    const upper = raw.toUpperCase();
    return upper.includes('HDR') || upper.includes('HLG') || upper.includes('DOLBY') ||
      upper.includes('VISION') || upper.includes('VIVID') || upper.includes('PQ');
  }

  /** 按视频、动态范围和音频归组，避免同类图标重复并保持单层轻透胶囊。 */
  private badgeSegments(): PlaybackBadgeGroup[] {
    const rows = this.sample.visible(this.options(), true);
    let resolution = '';
    let videoCodec = '';
    let hdr = '';
    let audioCodec = '';
    let channels = '';
    for (const row of rows) {
      if (row.label === '分辨率') { resolution = this.compactResolution(row.value); }
      else if (row.label === '视频编码') { videoCodec = row.value; }
      else if (row.section === 'hdr') { hdr = row.value; }
      else if (row.label === '音频编码') { audioCodec = row.value; }
      else if (row.label === '声道') { channels = row.value; }
    }
    const groups: PlaybackBadgeGroup[] = [];
    if (resolution.length > 0 || videoCodec.length > 0) {
      groups.push({ kind: 'video', primary: resolution || videoCodec, secondary: resolution ? videoCodec : '',
        emphasized: false });
    }
    if (hdr.length > 0) {
      groups.push({ kind: 'hdr', primary: hdr, secondary: '', emphasized: this.isHighDynamicRange(hdr) });
    }
    if (audioCodec.length > 0 || channels.length > 0) {
      groups.push({ kind: 'audio', primary: audioCodec || channels, secondary: audioCodec ? channels : '',
        emphasized: false });
    }
    return groups;
  }

  /** 单层轻透规格条，图形模式每组仅展示一枚克制图标。 */
  @Builder
  private badges() {
    Row({ space: 8 * this.unit() }) {
      ForEach(this.badgeSegments(), (group: PlaybackBadgeGroup, index: number) => {
        if (index > 0) {
          Column().width(0.75).height(10 * this.unit()).backgroundColor('#2EFFFFFF')
        }
        Row({ space: 4 * this.unit() }) {
          if (this.options().value('badge') === 'image') {
            SymbolGlyph(group.kind === 'audio' ? $r('sys.symbol.waveform') :
              (group.kind === 'hdr'
                ? (group.emphasized ? $r('sys.symbol.sun_max_fill') : $r('sys.symbol.circle_lefthalf_inset_filled'))
                : $r('sys.symbol.play_fill')))
              .fontSize(10 * this.unit())
              .fontColor([group.emphasized ? this.badgeColor() : '#99FFFFFF'])
          }
          Text(group.primary)
            .fontSize(11 * this.unit())
            .fontColor(group.emphasized || (this.splash && this.options().value('color') !== 'theme' && this.options().value('color') !== 'white')
              ? this.badgeColor() : '#EBFFFFFF')
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
          if (group.secondary.length > 0) {
            Text('·').fontSize(10 * this.unit()).fontColor('#59FFFFFF')
            Text(group.secondary).fontSize(10.5 * this.unit()).fontColor('#A3FFFFFF').fontWeight(FontWeight.Regular)
              .maxLines(1)
          }
        }
      }, (group: PlaybackBadgeGroup) => `${group.kind}|${group.primary}|${group.secondary}|${this.settings}`)
    }
    .padding({ left: 12 * this.unit(), right: 12 * this.unit(), top: 6 * this.unit(), bottom: 6 * this.unit() })
    .backgroundColor(this.splash ? '#78101218' : '#14FFFFFF')
    .border({ width: 0.5, color: '#24FFFFFF', radius: 999 })
    .borderRadius(999)
  }

  /** 实播面板可滚动，开播徽章不拦截触摸。 */
  build() {
    Stack({ alignContent: this.splash ? this.placement() : Alignment.Center }) {
      if (this.splash) {
        if (this.options().splashEnabled() && this.badgeSegments().length > 0) {
          Column() { this.badges() }
            .constraintSize({ maxWidth: '94%' })
            .margin(this.preview ? 8 : 18)
        }
      } else {
        if (!this.preview) {
          Column().width('100%').height('100%').backgroundColor('#47000000').onClick(() => this.onClose())
        }
        Column({ space: 4 }) {
          Row() {
            Text('播放信息').fontSize(16 * this.unit()).fontWeight(FontWeight.Bold).fontColor(Color.White).layoutWeight(1)
            if (!this.preview) {
              Button('关闭').fontSize(14).height(40).backgroundColor('#22FFFFFF').fontColor(Color.White)
                .onClick(() => this.onClose())
            }
          }.width('100%')
          if (this.sample.visible(this.options(), true).length > 0) { this.badges() }
          if (this.sample.visible(this.options()).length === 0) {
            Text('暂无可显示的信息').fontSize(13 * this.unit()).fontColor('#BBFFFFFF')
          }
          Scroll() {
            Column() {
              ForEach(this.sample.visible(this.options()), (row: PlaybackInfoRow, index: number) => {
                if (index === 0 || this.sample.visible(this.options())[index - 1]?.section !== row.section) {
                  Divider().color('#24FFFFFF')
                }
                PlaybackValue({ label: row.label, sample: this.sample, accent: this.accent, fontScaleFactor: this.unit(),
                  duration: this.options().enabled('highlight') ? Number(this.options().value('highlightMs')) : 0 })
              }, (row: PlaybackInfoRow) => row.section + row.label + this.settings + (this.preview ? row.value : ''))
            }.width('100%')
          }.width('100%').layoutWeight(1)
        }.width(this.panelWidth()).height('86%').backgroundColor(this.panelColor()).padding(12 * this.unit())
          .borderRadius(16).clip(true).onClick(() => {})
      }
    }.width('100%').height('100%').hitTestBehavior(this.splash ? HitTestMode.None : HitTestMode.Default)
  }
}
