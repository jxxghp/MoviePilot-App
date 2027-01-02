import { KeyCode } from '@kit.InputKit';
import { MpMediaServerLibrary, MpRemoteImage } from '@moviepilot/core_rust_bridge';
import { HarmonyAppearanceStore, HarmonySurfaceModifier, harmonyText } from '@moviepilot/design_system';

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

/** 按媒体库 type 与名称关键词映射清晰的语义大图标，供智慧屏无封面分库卡片使用。 */
export function tvLibraryFallbackSymbol(lib: MpMediaServerLibrary): Resource {
  const type = (lib.type || '').trim().toLowerCase();
  const name = (lib.name || '').trim().toLowerCase();
  if (type.includes('music') || type.includes('audio') || name.includes('音乐') || name.includes('music') || name.includes('歌曲')) {
    return $r('sys.symbol.music');
  }
  if (type.includes('movie') || name.includes('电影') || name.includes('movie') || name.includes('影片')) {
    return $r('sys.symbol.film');
  }
  if (type.includes('tv') || type.includes('series') || type.includes('show') || name.includes('剧') || name.includes('番') || name.includes('动漫') || name.includes('综艺') || name.includes('纪录')) {
    return $r('sys.symbol.TV_tv');
  }
  if (type.includes('photo') || name.includes('相册') || name.includes('照片') || name.includes('图片')) {
    return $r('sys.symbol.picture');
  }
  if (type.includes('book') || name.includes('书') || name.includes('漫画') || name.includes('有声')) {
    return $r('sys.symbol.bookmark');
  }
  return $r('sys.symbol.play_round_rectangle');
}

/** 判断智慧屏分库是否属于音乐分库（用于切换 1:1 专辑方卡与 2:3 影视海报卡）。 */
export function isTvMusicLibrary(lib: MpMediaServerLibrary): boolean {
  const type = (lib.type || '').trim().toLowerCase();
  const name = (lib.name || '').trim().toLowerCase();
  return type.includes('music') || type.includes('audio') || name.includes('音乐') || name.includes('music');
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
  @Prop leadingSymbol: Resource | null = null;
  @Prop accessibilityLabel: string = '';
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
    Row({ space: 6 }) {
      if (this.leadingSymbol) {
        SymbolGlyph(this.leadingSymbol)
          .fontSize(15)
          .fontColor([this.fgColor()])
      }
      if (this.label.length > 0) {
        Text(this.label)
          .fontSize(14)
          .fontWeight(this.primary || this.focused || this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.fgColor())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .width(this.fullWidth ? '100%' : undefined)
    .padding({
      left: this.label.length === 0 ? 11 : (this.ghost ? 15 : 18),
      right: this.label.length === 0 ? 11 : (this.ghost ? 15 : 18),
      top: this.ghost ? 7 : 9,
      bottom: this.ghost ? 7 : 9
    })
    .borderRadius(999)
    .backgroundColor(this.bgColor())
    .border({
      width: this.focused ? 1.5 : (this.primary || this.ghost ? 0 : 0.8),
      color: this.focused ? '#FFFFFF' : (this.destructive ? '#44FF6B7A' : TvColors.HAIRLINE)
    })
    .scale({ x: this.focused ? 1.05 : 1.0, y: this.focused ? 1.05 : 1.0 })
    .animation({ duration: 180, curve: Curve.EaseOut })
    .accessibilityText(this.accessibilityLabel || this.label)
    .focusable(true)
    .onFocus(() => { this.focused = true; })
    .onBlur(() => { this.focused = false; })
    .onClick(() => { this.onTap(); })
    .onKeyEvent((e: KeyEvent) => {
      if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.onTap(); }
    })
  }
}

/**
 * 智慧屏主播放胶囊：
 * - 洁白影院胶囊底座 + 左向右内嵌半透明进度填充 + 深炭黑图标/标题/HH:MM:SS 时间码；
 * - 遥控器获焦时平滑放大并浮现高光描边与投影。
 */
@Component
export struct TvPlayPillButton {
  @Prop label: string = '播放';
  @Prop timecode: string = '';
  @Prop progressPercent: number = 0;
  @Prop accessibilityLabel: string = '';
  onTap: () => void = () => {};
  @State private focused: boolean = false;

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.progressPercent > 0) {
        Row()
          .width(`${Math.min(95, Math.max(8, Math.round(this.progressPercent)))}%`)
          .height('100%')
          .backgroundColor(this.focused ? '#22000000' : '#18000000')
      }

      Row({ space: 7 }) {
        SymbolGlyph($r('sys.symbol.play_fill'))
          .fontSize(16)
          .fontColor([TvColors.PRIMARY_INK])
        Text(this.label)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(TvColors.PRIMARY_INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.timecode.length > 0) {
          Text(this.timecode)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#C20A0C12')
            .maxLines(1)
        }
      }
      .height(46)
      .padding({ left: 22, right: 22 })
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
    }
    .height(46)
    .borderRadius(23)
    .clip(true)
    .backgroundColor(this.focused ? '#FFFFFFFF' : '#EEFFFFFF')
    .border({
      width: this.focused ? 1.8 : 0.6,
      color: this.focused ? '#FFFFFF' : '#2EFFFFFF',
      radius: 23
    })
    .shadow(this.focused
      ? { radius: 22, color: '#99000000', offsetY: 8 }
      : { radius: 10, color: '#55000000', offsetY: 4 })
    .scale({ x: this.focused ? 1.06 : 1.0, y: this.focused ? 1.06 : 1.0 })
    .animation({ duration: 180, curve: Curve.EaseOut })
    .accessibilityText(this.accessibilityLabel || (this.timecode.length > 0 ? `${this.label} ${this.timecode}` : this.label))
    .focusable(true)
    .onFocus(() => { this.focused = true; })
    .onBlur(() => { this.focused = false; })
    .onClick(() => { this.onTap(); })
    .onKeyEvent((e: KeyEvent) => {
      if (isRemoteConfirmKey(e)) { e.stopPropagation(); this.onTap(); }
    })
  }
}

/**
 * 智慧屏极简圆形图标按钮（用于从头播放 / 已观看 / 收藏）：
 * - 静息态轻透烟熏圆钮，遥控器获焦切换为实体纯白圆钮并放大，清晰呈现语义激活色。
 */
@Component
export struct TvCircleIconButton {
  @Prop symbol: Resource = $r('sys.symbol.heart');
  @Prop active: boolean = false;
  @Prop activeTint: string = '#FFFFFF';
  @Prop accessibilityLabel: string = '';
  onTap: () => void = () => {};
  @State private focused: boolean = false;

  private iconColor(): string {
    if (this.active) { return this.activeTint; }
    return this.focused ? TvColors.PRIMARY_INK : TvColors.TEXT_PRIMARY;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(this.symbol)
        .fontSize(20)
        .fontColor([this.iconColor()])
    }
    .width(46)
    .height(46)
    .borderRadius(23)
    .backgroundColor(this.focused ? '#FFFFFFFF' : TvColors.GLASS_FILL)
    .border({
      width: this.focused ? 1.8 : 0.8,
      color: this.focused ? '#FFFFFF' : TvColors.HAIRLINE,
      radius: 23
    })
    .shadow(this.focused
      ? { radius: 18, color: '#88000000', offsetY: 6 }
      : { radius: 6, color: '#33000000', offsetY: 2 })
    .scale({ x: this.focused ? 1.08 : 1.0, y: this.focused ? 1.08 : 1.0 })
    .animation({ duration: 180, curve: Curve.EaseOut })
    .accessibilityText(this.accessibilityLabel)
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
  @Prop isMusicPlaceholder: boolean = false;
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
            if (this.isMusicPlaceholder) {
              SymbolGlyph($r('sys.symbol.music'))
                .fontSize(36)
                .fontColor(['#52FFFFFF'])
            } else {
              Text(this.title.substring(0, 2))
                .fontSize(20)
                .fontWeight(FontWeight.Medium)
                .fontColor(TvColors.TEXT_MUTED)
            }
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .linearGradient({
            direction: GradientDirection.RightBottom,
            colors: [['#1A2234', 0.0], ['#0E121D', 1.0]]
          })
        }

        if (this.topStartBadge.length > 0 || this.badge.length > 0) {
          Row() {
            if (this.topStartBadge.length > 0) {
              Text(this.topStartBadge)
                .fontSize(12.5)
                .fontWeight(FontWeight.Medium)
                .fontColor('#EBFFFFFF')
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(6)
                .backgroundColor('#B8080A10')
            }
            Blank()
            if (this.badge.length > 0) {
              Text(this.badge)
                .fontSize(12.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.badge.startsWith('★') ? TvColors.GOLD : '#F0FFFFFF')
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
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
          .fontSize(13.5)
          .fontWeight(this.focused ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.focused ? '#FFFFFF' : TvColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(12.5)
            .fontColor(TvColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width(this.cardWidth > 0 ? this.cardWidth : '100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth > 0 ? this.cardWidth : '100%')
    .accessibilityText(this.subtitle.length > 0 ? `${this.title}，${this.subtitle}` : this.title)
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
              .fontSize(12.5)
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
          .fontSize(14)
          .fontWeight(this.focused ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.focused ? '#FFFFFF' : TvColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(12.5)
            .fontColor(TvColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width(this.cardWidth > 0 ? this.cardWidth : '100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth > 0 ? this.cardWidth : '100%')
    .accessibilityText(this.subtitle.length > 0 ? `${this.title}，${this.subtitle}` : this.title)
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

/**
 * 16:9 智慧屏媒体库封面卡片：
 * 有分库封面图时平铺展示并叠底缘暗幕；无封面时呈现暗夜对角渐变 + 大号柔和单色分库类型图标。
 */
@Component
export struct TvLibraryTileCard {
  @Prop library: MpMediaServerLibrary = { id: '', name: '', type: '', serverName: '', imageUrl: '' };
  @Prop cardWidth: number = 204;
  onTap: () => void = () => {};
  onCardFocus: () => void = () => {};
  @State private focused: boolean = false;

  private serverDisplayLabel(): string {
    return this.library.serverName === 'MoviePilot Local' ? '本地' : this.library.serverName;
  }

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      if (this.library.imageUrl && this.library.imageUrl.length > 0) {
        MpRemoteImage({
          src: this.library.imageUrl,
          imgWidth: '100%',
          imgHeight: '100%',
          fit: ImageFit.Cover,
          placeholderColor: TvColors.DEEP_SURFACE
        })
          .width('100%')
          .height('100%')
      } else {
        Column() {
          SymbolGlyph(tvLibraryFallbackSymbol(this.library))
            .fontSize(42)
            .fontColor([this.focused ? '#6BFFFFFF' : '#42FFFFFF'])
            .margin({ bottom: 12 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .linearGradient({
          direction: GradientDirection.RightBottom,
          colors: [['#1A2234', 0.0], ['#0E121D', 1.0]]
        })
      }

      Column()
        .width('100%')
        .height('52%')
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#0007080D', 0.0], ['#D807080D', 1.0]]
        })

      if (this.library.itemCount !== undefined && this.library.itemCount !== null) {
        Row() {
          Blank()
          Text(`${this.library.itemCount}`)
            .fontSize(12.5)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(999)
            .backgroundColor('#A6080A10')
        }
        .width('100%')
        .padding({ right: 9, top: 9 })
        .position({ x: 0, y: 0 })
      }

      Column({ space: 2 }) {
        Text(this.library.name || '媒体库')
          .fontSize(14.5)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.serverDisplayLabel().length > 0) {
          Text(this.serverDisplayLabel())
            .fontSize(12.5)
            .fontColor('#B8FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 10 })
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth)
    .aspectRatio(16 / 9)
    .borderRadius(13)
    .clip(true)
    .backgroundColor(TvColors.DEEP_SURFACE)
    .border({
      width: this.focused ? 2.2 : 0.8,
      color: this.focused ? TvColors.FOCUS_RIM : TvColors.HAIRLINE
    })
    .shadow(this.focused
      ? { radius: 24, color: '#CC000000', offsetY: 10 }
      : { radius: 10, color: '#80000000', offsetY: 5 })
    .scale({ x: this.focused ? 1.06 : 1.0, y: this.focused ? 1.06 : 1.0 })
    .animation({ duration: 200, curve: Curve.EaseOut })
    .accessibilityText(this.serverDisplayLabel().length > 0 ? `${this.library.name || '媒体库'}，${this.serverDisplayLabel()}` : (this.library.name || '媒体库'))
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

/** 货架末尾的遥控器友好「查看全部 / 进入分库」玻璃卡片。 */
@Component
export struct TvMoreActionCard {
  @Prop title: string = '查看全部';
  @Prop subtitle: string = '';
  @Prop cardWidth: number = 140;
  @Prop cardHeight: number = 112;
  onTap: () => void = () => {};
  @State private focused: boolean = false;

  build() {
    Column({ space: 6 }) {
      Text('›')
        .fontSize(26)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.focused ? TvColors.PRIMARY_INK : TvColors.TEXT_PRIMARY)
      Text(this.title)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.focused ? TvColors.PRIMARY_INK : TvColors.TEXT_PRIMARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.subtitle.length > 0) {
        Text(this.subtitle)
          .fontSize(12.5)
          .fontColor(this.focused ? '#B80A0C12' : TvColors.TEXT_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width(this.cardWidth)
    .height(this.cardHeight)
    .padding({ left: 10, right: 10 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .borderRadius(13)
    .backgroundColor(this.focused ? TvColors.PRIMARY_FILL : TvColors.GLASS_CAPSULE)
    .border({
      width: this.focused ? 2 : 0.8,
      color: this.focused ? '#FFFFFF' : TvColors.HAIRLINE
    })
    .scale({ x: this.focused ? 1.05 : 1.0, y: this.focused ? 1.05 : 1.0 })
    .animation({ duration: 180, curve: Curve.EaseOut })
    .accessibilityText(this.subtitle.length > 0 ? `${this.title}，${this.subtitle}` : this.title)
    .focusable(true)
    .onFocus(() => { this.focused = true; })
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
      .fontSize(12.5)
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
            Text(harmonyText(AppStorage.get<string>(HarmonyAppearanceStore.KEY_LOCALE) ?? 'zh-CN', this.getUIContext(), '关闭'))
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
