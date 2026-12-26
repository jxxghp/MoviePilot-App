import { KeyCode } from '@kit.InputKit';
import { MpRemoteImage } from '@moviepilot/core_rust_bridge';

/** 对标 Apple TV / Android TV 的鸿蒙智慧屏客厅暗夜光感色板与焦点组件体系。 */
export class TvColors {
  static readonly CANVAS: string = '#07090F';
  static readonly DEEP_SURFACE: string = '#0E131F';
  static readonly GLASS_FILL: string = '#CC161C2B';
  static readonly GLASS_CAPSULE: string = '#A6131826';
  static readonly SPECULAR_RIM: string = '#38FFFFFF';
  static readonly FOCUS_RIM: string = '#F2FFFFFF';
  static readonly ACCENT: string = '#5B8CFF';
  static readonly GOLD: string = '#F6C358';
  static readonly DANGER: string = '#FF6B7A';
  static readonly TEXT_PRIMARY: string = '#F5F7FC';
  static readonly TEXT_SECONDARY: string = '#B8E4E9F7';
  static readonly TEXT_MUTED: string = '#78C8D2EA';
}

export interface TvSheetActionItem {
  label: string;
  primary: boolean;
  destructive: boolean;
  onTap: () => void;
}

/** 遥控器确认键（Enter / DPad Center）统一识别。 */
export function isRemoteConfirmKey(event: KeyEvent): boolean {
  return event.type === KeyType.Up &&
    (event.keyCode === KeyCode.KEYCODE_ENTER || event.keyCode === KeyCode.KEYCODE_DPAD_CENTER);
}

/** 100% 全出血实时羽化海报氛围背景（对标 Apple TV TVCinematicBackdrop）。 */
@Component
export struct TvCinematicBackdrop {
  @Prop imageUrl: string = '';

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(TvColors.CANVAS)

      if (this.imageUrl.length > 0) {
        MpRemoteImage({
          src: this.imageUrl,
          imgWidth: '100%',
          imgHeight: '100%',
          fit: ImageFit.Cover,
          placeholderColor: TvColors.CANVAS
        })
          .width('100%')
          .height('100%')
          .opacity(0.60)
          .blur(26)
          .animation({ duration: 480, curve: Curve.EaseInOut })
      } else {
        Column()
          .width('100%')
          .height('100%')
          .radialGradient({
            center: ['35%', '25%'],
            radius: '85%',
            colors: [['#1B2746', 0.0], ['#0B0F1A', 0.55], [TvColors.CANVAS, 1.0]]
          })
      }

      // 纵向柔和羽化暗角（顶栏可读 + 底部海报区无生硬分界）
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#BA07090F', 0.0], ['#3607090F', 0.24], ['#8A07090F', 0.62], ['#FA07090F', 1.0]]
        })

      // 左侧电影感横向暗角
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          direction: GradientDirection.Right,
          colors: [['#D807090F', 0.0], ['#6407090F', 0.44], ['#1807090F', 0.80], ['#4507090F', 1.0]]
        })
    }
    .width('100%')
    .height('100%')
  }
}

/** 智慧屏焦点玻璃胶囊按钮：遥控聚焦弹簧放大并高亮反白。 */
@Component
export struct TvPillButton {
  @Prop label: string = '';
  @Prop primary: boolean = false;
  @Prop destructive: boolean = false;
  @Prop selected: boolean = false;
  @Prop ghost: boolean = false;
  @Prop fullWidth: boolean = false;
  onTap: () => void = () => {};
  @State private focused: boolean = false;

  private bgColor(): string {
    if (this.focused && this.destructive) { return TvColors.DANGER; }
    if (this.focused) { return '#F5FFFFFF'; }
    if (this.primary) { return TvColors.ACCENT; }
    if (this.destructive) { return '#36FF6B7A'; }
    if (this.selected) { return '#38FFFFFF'; }
    if (this.ghost) { return '#00000000'; }
    return TvColors.GLASS_FILL;
  }

  private fgColor(): string {
    if (this.focused && this.destructive) { return '#FFFFFF'; }
    if (this.focused) { return '#0A0D16'; }
    if (this.primary) { return '#FFFFFF'; }
    if (this.destructive) { return '#FFB3BC'; }
    if (this.ghost && !this.selected) { return TvColors.TEXT_SECONDARY; }
    return TvColors.TEXT_PRIMARY;
  }

  build() {
    Row() {
      Text(this.label)
        .fontSize(14)
        .fontWeight(this.primary || this.focused || this.selected ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.fgColor())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .justifyContent(FlexAlign.Center)
    .width(this.fullWidth ? '100%' : undefined)
    .padding({ left: this.ghost ? 15 : 20, right: this.ghost ? 15 : 20, top: 9, bottom: 9 })
    .borderRadius(999)
    .backgroundColor(this.bgColor())
    .border({
      width: this.focused ? 1.8 : (this.ghost && !this.selected ? 0 : 1),
      color: this.focused ? '#FFFFFF' : (this.selected ? '#66FFFFFF' : (this.ghost ? '#00000000' : TvColors.SPECULAR_RIM))
    })
    .scale({ x: this.focused ? 1.06 : 1.0, y: this.focused ? 1.06 : 1.0 })
    .animation({ duration: 180, curve: Curve.EaseOut })
    .focusable(true)
    .onFocus(() => { this.focused = true; })
    .onBlur(() => { this.focused = false; })
    .onClick(() => { this.onTap(); })
    .onKeyEvent((e: KeyEvent) => {
      if (isRemoteConfirmKey(e)) { this.onTap(); }
    })
  }
}

/** 2:3 无边框客厅海报卡：聚焦放大并浮现细腻高光边框，卡片内零按钮。 */
@Component
export struct TvPosterCard {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop imageUrl: string = '';
  @Prop badge: string = '';
  @Prop cardWidth: number = 148;
  @Prop aspectRatioVal: number = 2 / 3;
  onTap: () => void = () => {};
  onCardFocus: () => void = () => {};
  @State private focused: boolean = false;

  build() {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        if (this.imageUrl.length > 0) {
          MpRemoteImage({
            src: this.imageUrl,
            imgWidth: '100%',
            imgHeight: '100%',
            fit: ImageFit.Cover,
            placeholderColor: TvColors.DEEP_SURFACE
          })
            .width('100%')
            .height('100%')
        } else {
          Column() {
            Text(this.title.substring(0, 2))
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(TvColors.TEXT_SECONDARY)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor(TvColors.DEEP_SURFACE)
        }

        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(10.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(TvColors.TEXT_PRIMARY)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(999)
            .backgroundColor('#BA0A0E18')
            .margin({ top: 7, right: 7 })
        }
      }
      .width(this.cardWidth > 0 ? this.cardWidth : '100%')
      .aspectRatio(this.aspectRatioVal)
      .borderRadius(15)
      .clip(true)
      .backgroundColor(TvColors.DEEP_SURFACE)
      .border({
        width: this.focused ? 2.2 : 0.8,
        color: this.focused ? TvColors.FOCUS_RIM : '#20FFFFFF'
      })
      .shadow(this.focused
        ? { radius: 28, color: '#CC000000', offsetY: 12 }
        : { radius: 8, color: '#66000000', offsetY: 4 })
      .scale({ x: this.focused ? 1.07 : 1.0, y: this.focused ? 1.07 : 1.0 })
      .animation({ duration: 200, curve: Curve.EaseOut })

      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(13)
          .fontWeight(this.focused ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.focused ? '#FFFFFF' : TvColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(11)
            .fontColor(TvColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width(this.cardWidth > 0 ? this.cardWidth : '100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth > 0 ? this.cardWidth : '100%')
    .focusable(true)
    .onFocus(() => {
      this.focused = true;
      this.onCardFocus();
    })
    .onBlur(() => { this.focused = false; })
    .onClick(() => { this.onTap(); })
    .onKeyEvent((e: KeyEvent) => {
      if (isRemoteConfirmKey(e)) { this.onTap(); }
    })
  }
}

/** 16:9 横版剧照卡（用于继续观看与单季分集网格），带底部观看进度条。 */
@Component
export struct TvLandscapeCard {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop imageUrl: string = '';
  @Prop badge: string = '';
  @Prop progress: number = 0; // 0..100
  @Prop cardWidth: number = 264;
  onTap: () => void = () => {};
  onCardFocus: () => void = () => {};
  @State private focused: boolean = false;

  build() {
    Column({ space: 7 }) {
      Stack({ alignContent: Alignment.BottomStart }) {
        if (this.imageUrl.length > 0) {
          MpRemoteImage({
            src: this.imageUrl,
            imgWidth: '100%',
            imgHeight: '100%',
            fit: ImageFit.Cover,
            placeholderColor: TvColors.DEEP_SURFACE
          })
            .width('100%')
            .height('100%')
        } else {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(TvColors.DEEP_SURFACE)
        }

        Column()
          .width('100%')
          .height('45%')
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [['#0007090F', 0.0], ['#CC07090F', 1.0]]
          })

        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(10.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(TvColors.TEXT_PRIMARY)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(999)
            .backgroundColor('#BA0A0E18')
            .position({ x: this.cardWidth - 62, y: 8 })
        }

        if (this.progress > 0) {
          Stack({ alignContent: Alignment.Start }) {
            Row()
              .width('100%')
              .height(4)
              .borderRadius(2)
              .backgroundColor('#45FFFFFF')
            Row()
              .width(`${Math.min(100, Math.max(0, this.progress))}%`)
              .height(4)
              .borderRadius(2)
              .backgroundColor('#FFFFFF')
          }
          .width('100%')
          .padding({ left: 10, right: 10, bottom: 9 })
        }
      }
      .width(this.cardWidth > 0 ? this.cardWidth : '100%')
      .aspectRatio(16 / 9)
      .borderRadius(15)
      .clip(true)
      .backgroundColor(TvColors.DEEP_SURFACE)
      .border({
        width: this.focused ? 2.2 : 0.8,
        color: this.focused ? TvColors.FOCUS_RIM : '#20FFFFFF'
      })
      .shadow(this.focused
        ? { radius: 24, color: '#CC000000', offsetY: 10 }
        : { radius: 8, color: '#66000000', offsetY: 4 })
      .scale({ x: this.focused ? 1.055 : 1.0, y: this.focused ? 1.055 : 1.0 })
      .animation({ duration: 200, curve: Curve.EaseOut })

      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(13.5)
          .fontWeight(this.focused ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.focused ? '#FFFFFF' : TvColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(11.5)
            .fontColor(TvColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width(this.cardWidth > 0 ? this.cardWidth : '100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth > 0 ? this.cardWidth : '100%')
    .focusable(true)
    .onFocus(() => {
      this.focused = true;
      this.onCardFocus();
    })
    .onBlur(() => { this.focused = false; })
    .onClick(() => { this.onTap(); })
    .onKeyEvent((e: KeyEvent) => {
      if (isRemoteConfirmKey(e)) { this.onTap(); }
    })
  }
}

/** 元数据小胶囊（年份 / 评分 / 类型）。 */
@Component
export struct TvMetaChip {
  @Prop text: string = '';
  @Prop highlight: boolean = false;

  build() {
    Text(this.text)
      .fontSize(11.5)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.highlight ? TvColors.GOLD : TvColors.TEXT_PRIMARY)
      .padding({ left: 10, right: 10, top: 4, bottom: 4 })
      .borderRadius(999)
      .backgroundColor(this.highlight ? '#33F6C358' : '#28FFFFFF')
      .border({ width: 0.8, color: this.highlight ? '#66F6C358' : '#30FFFFFF' })
  }
}

/** 居中遥控器玻璃操作弹窗（用于订阅卡片查看详情/取消订阅，保持卡片零按钮）。 */
@Component
export struct TvActionSheetOverlay {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  actions: TvSheetActionItem[] = [];
  onDismiss: () => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#AA04060B')
        .onClick(() => { this.onDismiss(); })

      Column({ space: 12 }) {
        Text(this.title)
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(TvColors.TEXT_PRIMARY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(13)
            .fontColor(TvColors.TEXT_SECONDARY)
        }
        Blank().height(6)
        ForEach(this.actions, (act: TvSheetActionItem, idx: number) => {
          TvPillButton({
            label: act.label,
            primary: act.primary,
            destructive: act.destructive,
            fullWidth: true,
            onTap: () => {
              this.onDismiss();
              act.onTap();
            }
          })
        }, (act: TvSheetActionItem, idx: number) => `${idx}_${act.label}`)

        TvPillButton({
          label: '取消',
          fullWidth: true,
          onTap: () => { this.onDismiss(); }
        })
      }
      .width(400)
      .padding(26)
      .borderRadius(26)
      .backgroundColor('#EE151B29')
      .border({ width: 1, color: TvColors.SPECULAR_RIM })
      .shadow({ radius: 36, color: '#D0000000', offsetY: 16 })
    }
    .width('100%')
    .height('100%')
  }
}
