import { KeyCode } from '@kit.InputKit';
import { MpRemoteImage } from '@moviepilot/core_rust_bridge';
import { HarmonySurfaceModifier } from '@moviepilot/design_system';

/** 对标 Apple TV Liquid Glass 的鸿蒙智慧屏客厅暗夜光学玻璃色板与无边框焦点组件体系。 */
export class TvColors {
  static readonly CANVAS: string = '#07080D';
  static readonly DEEP_SURFACE: string = '#13151F';
  static readonly GLASS_CAPSULE: string = '#781B1D26';
  static readonly GLASS_SURFACE: string = '#B8181A24';
  static readonly GLASS_FILL: string = '#28FFFFFF';
  static readonly GLASS_SUBTLE: string = '#16FFFFFF';
  static readonly HAIRLINE: string = '#1EFFFFFF';
  static readonly SPECULAR_RIM: string = '#2EFFFFFF';
  static readonly FOCUS_RIM: string = '#F2FFFFFF';
  static readonly PRIMARY_FILL: string = '#F2F5F7FA';
  static readonly PRIMARY_INK: string = '#0A0C12';
  static readonly ACCENT: string = '#8B6BFF';
  static readonly GOLD: string = '#F6C358';
  static readonly SUCCESS: string = '#42D689';
  static readonly DANGER: string = '#FF6B7A';
  static readonly DANGER_GLASS: string = '#40A83848';
  static readonly TEXT_PRIMARY: string = '#F5F7FC';
  static readonly TEXT_SECONDARY: string = '#B8E6EAF4';
  static readonly TEXT_MUTED: string = '#78C8D0E4';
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

/**
 * 100% 全出血动态海报氛围背景（对标 Apple TV）：
 * - sharpHero = true（首页 / 详情）：零模糊高清剧照铺满右上主视觉区，左缘与底缘平滑羽化融进暗夜画布。
 * - sharpHero = false（媒体库 / 订阅 / 日历 / 音乐 / 搜索）：极柔和远景暗夜光晕，突出无边框海报墙。
 */
@Component
export struct TvCinematicBackdrop {
  @Prop imageUrl: string = '';
  @Prop sharpHero: boolean = false;

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(TvColors.CANVAS)

      if (this.imageUrl.length > 0) {
        if (this.sharpHero) {
          MpRemoteImage({
            src: this.imageUrl,
            imgWidth: '100%',
            imgHeight: '100%',
            maxDecodePx: 1280,
            fit: ImageFit.Cover,
            placeholderColor: TvColors.CANVAS
          })
            .width('100%')
            .height('100%')
            .opacity(0.92)
            .animation({ duration: 480, curve: Curve.EaseInOut })
        } else {
          MpRemoteImage({
            src: this.imageUrl,
            imgWidth: '100%',
            imgHeight: '100%',
            fit: ImageFit.Cover,
            placeholderColor: TvColors.CANVAS
          })
            .width('100%')
            .height('100%')
            .opacity(0.30)
            .blur(48)
            .animation({ duration: 480, curve: Curve.EaseInOut })
        }
      } else {
        Column()
          .width('100%')
          .height('100%')
          .radialGradient({
            center: ['38%', '24%'],
            radius: '85%',
            colors: [['#1D1B32', 0.0], ['#0C0D16', 0.55], [TvColors.CANVAS, 1.0]]
          })
      }

      if (this.sharpHero) {
        // 纵向羽化暗角（顶栏极轻遮罩 + 下方无缝过渡至暗夜画布）
        Column()
          .width('100%')
          .height('100%')
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [
              ['#7007080D', 0.0],
              ['#1007080D', 0.20],
              ['#2A07080D', 0.52],
              ['#CC07080D', 0.74],
              ['#FA07080D', 0.90],
              ['#FF07080D', 1.0]
            ]
          })
        // 左侧电影感平滑羽化（右侧高清画面完整呼吸）
        Column()
          .width('100%')
          .height('100%')
          .linearGradient({
            direction: GradientDirection.Right,
            colors: [
              ['#E807080D', 0.0],
              ['#A407080D', 0.28],
              ['#2407080D', 0.54],
              ['#0007080D', 0.78],
              ['#2207080D', 1.0]
            ]
          })
      } else {
        Column()
          .width('100%')
          .height('100%')
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [['#9907080D', 0.0], ['#B807080D', 0.38], ['#EE07080D', 0.80], ['#FF07080D', 1.0]]
          })
      }
    }
    .width('100%')
    .height('100%')
  }
}

/**
 * 智慧屏光学玻璃胶囊按钮：
 * - 主操作使用淡蓝色，白色仅用于遥控器焦点
 * - secondary：轻透烟熏玻璃胶囊
 * - ghost = true：分段胶囊内透明底选项（选中态反白或微亮）
 */
@Component
export struct TvPillButton {
  @Prop label: string = '';
  @Prop primary: boolean = false;
  @Prop destructive: boolean = false;
  @Prop selected: boolean = false;
  @Prop selectedWhite: boolean = false;
  @Prop ghost: boolean = false;
  @Prop fullWidth: boolean = false;
  onTap: () => void = () => {};
  @State private focused: boolean = false;

  private bgColor(): string {
    if (this.focused && this.destructive) { return TvColors.DANGER; }
    if (this.focused) { return '#FFFFFFFF'; }
    if (this.primary) { return '#B5CBFF'; }
    if (this.selected && this.selectedWhite) { return '#BCD7F7'; }
    if (this.destructive) { return TvColors.DANGER_GLASS; }
    if (this.selected) { return '#34FFFFFF'; }
    if (this.ghost) { return '#00000000'; }
    return TvColors.GLASS_FILL;
  }

  private fgColor(): string {
    if (this.focused && this.destructive) { return '#FFFFFF'; }
    if (this.focused || this.primary || (this.selected && this.selectedWhite)) { return TvColors.PRIMARY_INK; }
    if (this.destructive) { return '#FFB5BE'; }
    if (this.ghost && !this.selected) { return TvColors.TEXT_SECONDARY; }
    return TvColors.TEXT_PRIMARY;
  }

  build() {
    Row() {
      Text(this.label)
        .fontSize(13.5)
        .fontWeight(this.primary || this.focused || this.selected ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.fgColor())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .justifyContent(FlexAlign.Center)
    .width(this.fullWidth ? '100%' : undefined)
    .padding({ left: this.ghost ? 15 : 18, right: this.ghost ? 15 : 18, top: this.ghost ? 7 : 9, bottom: this.ghost ? 7 : 9 })
    .borderRadius(999)
    .backgroundColor(this.bgColor())
    .border({
      width: this.focused ? 1.5 : (this.primary || this.ghost ? 0 : 0.8),
      color: this.focused ? '#FFFFFF' : (this.destructive ? '#44FF6B7A' : TvColors.HAIRLINE)
    })
    .scale({ x: this.focused ? 1.05 : 1.0, y: this.focused ? 1.05 : 1.0 })
    .animation({ duration: 180, curve: Curve.EaseOut })
    .focusable(true)
    .onFocus(() => { this.focused = true; })
    .onBlur(() => { this.focused = false; })
    .onClick(() => { this.onTap(); })
    .onKeyEvent((e: KeyEvent) => {
      if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.onTap(); }
    })
  }
}

/** 2:3 / 1:1 真正无边框客厅海报卡：未聚焦零硬框，聚焦弹簧放大浮现高光环，可选底部订阅进度条。 */
@Component
export struct TvPosterCard {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop imageUrl: string = '';
  @Prop badge: string = '';
  @Prop topStartBadge: string = '';
  @Prop bottomProgress: number = 0; // 0..100
  @Prop cardWidth: number = 148;
  @Prop aspectRatioVal: number = 2 / 3;
  onTap: () => void = () => {};
  onCardFocus: () => void = () => {};
  @State private focused: boolean = false;

  build() {
    Column({ space: 7 }) {
      Stack({ alignContent: Alignment.Bottom }) {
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
              .fontSize(20)
              .fontWeight(FontWeight.Medium)
              .fontColor(TvColors.TEXT_MUTED)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor(TvColors.DEEP_SURFACE)
        }

        if (this.topStartBadge.length > 0 || this.badge.length > 0) {
          Row() {
            if (this.topStartBadge.length > 0) {
              Text(this.topStartBadge)
                .fontSize(9.5)
                .fontWeight(FontWeight.Medium)
                .fontColor('#EBFFFFFF')
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6)
                .backgroundColor('#B8080A10')
            }
            Blank()
            if (this.badge.length > 0) {
              Text(this.badge)
                .fontSize(9.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.badge.startsWith('★') ? TvColors.GOLD : '#F0FFFFFF')
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6)
                .backgroundColor('#B8080A10')
            }
          }
          .width('100%')
          .padding({ left: 7, right: 7, top: 7 })
          .position({ x: 0, y: 0 })
        }

        if (this.bottomProgress > 0) {
          Stack({ alignContent: Alignment.Start }) {
            Row().width('100%').height(3).backgroundColor('#38FFFFFF')
            Row().width(`${Math.min(100, Math.max(0, this.bottomProgress))}%`).height(3).backgroundColor(TvColors.ACCENT)
          }
          .width('100%')
        }
      }
      .width(this.cardWidth > 0 ? this.cardWidth : '100%')
      .aspectRatio(this.aspectRatioVal)
      .borderRadius(13)
      .clip(true)
      .backgroundColor(TvColors.DEEP_SURFACE)
      .border({
        width: this.focused ? 2.2 : 0,
        color: this.focused ? TvColors.FOCUS_RIM : '#00000000'
      })
      .shadow(this.focused
        ? { radius: 28, color: '#CC000000', offsetY: 12 }
        : { radius: 10, color: '#80000000', offsetY: 5 })
      .scale({ x: this.focused ? 1.065 : 1.0, y: this.focused ? 1.065 : 1.0 })
      .animation({ duration: 200, curve: Curve.EaseOut })

      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(12.5)
          .fontWeight(this.focused ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.focused ? '#FFFFFF' : TvColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(10.5)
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
      if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.onTap(); }
    })
  }
}

/** 16:9 无边框横版剧照卡（用于继续观看与单季分集网格），带底部观看进度条。 */
@Component
export struct TvLandscapeCard {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop imageUrl: string = '';
  @Prop badge: string = '';
  @Prop progress: number = 0; // 0..100
  @Prop cardWidth: number = 224;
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
          .height('42%')
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [['#0007080D', 0.0], ['#BA07080D', 1.0]]
          })

        if (this.badge.length > 0) {
          Row() {
            Blank()
            Text(this.badge)
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor('#F0FFFFFF')
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(999)
              .backgroundColor('#B8080A10')
          }
          .width('100%')
          .padding({ right: 8, top: 8 })
          .position({ x: 0, y: 0 })
        }

        if (this.progress > 0) {
          Stack({ alignContent: Alignment.Start }) {
            Row().width('100%').height(3).backgroundColor('#40FFFFFF')
            Row().width(`${Math.min(100, Math.max(0, this.progress))}%`).height(3).backgroundColor('#FFFFFF')
          }
          .width('100%')
        }
      }
      .width(this.cardWidth > 0 ? this.cardWidth : '100%')
      .aspectRatio(16 / 9)
      .borderRadius(13)
      .clip(true)
      .backgroundColor(TvColors.DEEP_SURFACE)
      .border({
        width: this.focused ? 2.2 : 0,
        color: this.focused ? TvColors.FOCUS_RIM : '#00000000'
      })
      .shadow(this.focused
        ? { radius: 24, color: '#CC000000', offsetY: 10 }
        : { radius: 10, color: '#80000000', offsetY: 5 })
      .scale({ x: this.focused ? 1.055 : 1.0, y: this.focused ? 1.055 : 1.0 })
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
      if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.onTap(); }
    })
  }
}

/** 元数据小胶囊（状态提示 / 徽章）。 */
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
      .backgroundColor(this.highlight ? '#30F6C358' : '#20FFFFFF')
  }
}

/** 宽幅遥控器光学玻璃操作浮层（对标 Apple TV 05-subscribe-sheet：左 2:3 海报，右标题与带箭头列表项）。 */
@Component
export struct TvActionSheetOverlay {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop posterUrl: string = '';
  actions: TvSheetActionItem[] = [];
  @State private focusedAction: number = -1;

  /** 操作需要读取父视图的当前订阅，执行后再释放弹窗状态。 */
  private performAction(action: TvSheetActionItem): void {
    action.onTap();
    this.onDismiss();
  }
  onDismiss: () => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#A605060A')
        .onClick(() => { this.onDismiss(); })

      Row({ space: 22 }) {
        if (this.posterUrl.length > 0) {
          MpRemoteImage({
            src: this.posterUrl,
            imgWidth: 132,
            imgHeight: 198,
            imgRadius: 13,
            fit: ImageFit.Cover,
            placeholderColor: TvColors.DEEP_SURFACE
          })
            .width(132).height(198).borderRadius(13).clip(true)
        }

        Column({ space: 9 }) {
          Text(this.title)
            .fontSize(21)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(12.5)
              .fontColor(TvColors.TEXT_SECONDARY)
          }
          Blank().height(4)
          ForEach(this.actions, (act: TvSheetActionItem, idx: number) => {
            Row() {
              Text(act.label)
                .fontSize(13.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(act.destructive ? '#FFA5B0' : TvColors.TEXT_PRIMARY)
              Blank()
              Text('›')
                .fontSize(17)
                .fontColor(act.destructive ? '#99FFA5B0' : TvColors.TEXT_MUTED)
            }
            .width('100%')
            .padding({ left: 15, right: 15, top: 11, bottom: 11 })
            .borderRadius(13)
            .backgroundColor('#18FFFFFF')
            .border({ width: 2, color: this.focusedAction === idx ? '#FFFFFF' : TvColors.HAIRLINE })
            .defaultFocus(idx === 0)
            .onFocus(() => { this.focusedAction = idx; })
            .focusable(true)
            .onClick(() => {
              this.performAction(act);
            })
            .onKeyEvent((e: KeyEvent) => {
              if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.performAction(act); }
            })
          }, (act: TvSheetActionItem, idx: number) => `${idx}_${act.label}`)

          Row() {
            Text('关闭')
              .fontSize(13.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(TvColors.TEXT_PRIMARY)
            Blank()
            Text('›')
              .fontSize(17)
              .fontColor(TvColors.TEXT_MUTED)
          }
          .width('100%')
          .padding({ left: 15, right: 15, top: 11, bottom: 11 })
          .borderRadius(13)
          .backgroundColor('#18FFFFFF')
          .border({ width: 2, color: this.focusedAction === -2 ? '#FFFFFF' : TvColors.HAIRLINE })
          .onFocus(() => { this.focusedAction = -2; })
          .focusable(true)
          .onClick(() => { this.onDismiss(); })
          .onKeyEvent((e: KeyEvent) => {
            if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.onDismiss(); }
          })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width(this.posterUrl.length > 0 ? 520 : 390)
      .padding(24)
      .borderRadius(26)
      .clip(true)
      .attributeModifier(new HarmonySurfaceModifier(true, 'overlay', 26, TvColors.ACCENT, false, true))
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }
}
