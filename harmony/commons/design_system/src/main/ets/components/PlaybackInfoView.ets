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

  /** 空白数据不占位，窄屏可自动换行。 */
  @Builder
  private badges() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
      ForEach(this.sample.visible(this.options(), true), (row: PlaybackInfoRow) => {
        Row({ space: 3 }) {
          if (this.options().value('badge') === 'image') {
            SymbolGlyph($r(row.section === 'audio' ? 'sys.symbol.waveform' :
              (row.section === 'hdr' ? 'sys.symbol.sun_max_fill' : 'sys.symbol.play_fill')))
              .fontSize(12 * this.unit()).fontColor([this.badgeColor()])
          }
          Text(row.value).fontSize(12 * this.unit()).fontColor(this.badgeColor()).fontWeight(FontWeight.Medium)
        }.padding(5 * this.unit()).margin(2).backgroundColor('#22FFFFFF').borderRadius(12)
      }, (row: PlaybackInfoRow) => row.label + row.value + this.settings)
    }
  }

  /** 实播面板可滚动，开播徽章不拦截触摸。 */
  build() {
    Stack({ alignContent: this.splash ? this.placement() : Alignment.Center }) {
      if (this.splash) {
        if (this.options().splashEnabled() && this.sample.visible(this.options(), true).length > 0) {
          Column() { this.badges() }.padding(6 * this.unit()).backgroundColor('#D90D0E11').borderRadius(12)
            .constraintSize({ maxWidth: '96%' }).margin(this.preview ? 6 : 14)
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
