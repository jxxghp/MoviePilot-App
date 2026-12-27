import { image } from '@kit.ImageKit';
import { KeyCode } from '@kit.InputKit';
import { discMenuPoint, DiscMenuSession } from './DiscMenuSession';

/** 原盘自带的 HDMV 图形层，手机可直接点击，智慧屏使用方向键和确认键。 */
@Component
export struct HarmonyDiscMenuView {
  loadMenu: () => Promise<string> = async (): Promise<string> => '{"status":"failed"}';
  onExit: (playlist: number, message: string) => void = () => {};
  @State private frame: image.PixelMap | undefined = undefined;
  private sourceWidth: number = 0;
  private sourceHeight: number = 0;
  private viewWidth: number = 0;
  private viewHeight: number = 0;
  private session: DiscMenuSession | null = null;

  /** 每次打开独占一份图形会话，绘制新帧后释放上一张图。 */
  aboutToAppear(): void {
    this.session = new DiscMenuSession((frame: image.PixelMap, width: number, height: number): void => {
      const old = this.frame;
      this.sourceWidth = width;
      this.sourceHeight = height;
      this.frame = frame;
      old?.release().catch(() => {});
    }, (playlist: number, message: string): void => this.onExit(playlist, message));
    this.session.open(this.loadMenu);
  }

  /** 系统返回和播放器销毁都会执行同一套清理。 */
  aboutToDisappear(): void {
    this.session?.close();
    this.session = null;
    this.frame?.release().catch(() => {});
    this.frame = undefined;
  }

  /** 返回时立即废弃仍在等待 I/O 的操作，避免迟到的标题抢占播放。 */
  private cancel(): void {
    this.session?.close();
    this.onExit(-1, '');
  }

  /** 将焦点留在光盘图形内，不把方向键、确认键或媒体键传给下面的播放器。 */
  private input(event: KeyEvent): void {
    event.stopPropagation();
    if (event.type !== KeyType.Down) { return; }
    switch (event.keyCode) {
      case KeyCode.KEYCODE_DPAD_UP: this.session?.key('up'); break;
      case KeyCode.KEYCODE_DPAD_DOWN: this.session?.key('down'); break;
      case KeyCode.KEYCODE_DPAD_LEFT: this.session?.key('left'); break;
      case KeyCode.KEYCODE_DPAD_RIGHT: this.session?.key('right'); break;
      case KeyCode.KEYCODE_DPAD_CENTER:
      case KeyCode.KEYCODE_ENTER: this.session?.key('enter'); break;
      case KeyCode.KEYCODE_MENU: this.session?.key('top'); break;
      case KeyCode.KEYCODE_ESCAPE:
      case KeyCode.KEYCODE_BACK: this.cancel(); break;
    }
  }

  /** 点击坐标按原始分辨率反算，不将黑边或标题栏点击映射为光盘指令。 */
  private click(x: number, y: number): void {
    const point = discMenuPoint(x, y, this.viewWidth, this.viewHeight, this.sourceWidth, this.sourceHeight);
    if (point.length === 2) { this.session?.key('click', point[0], point[1]); }
  }

  /** 用系统全屏模态展示菜单，工具栏与图形分区，避免遮挡菜单按钮。 */
  build() {
    Column() {
      Row({ space: 12 }) {
        Button('返回').fontColor(Color.White).backgroundColor('#263243').focusable(false)
          .onClick(() => this.cancel())
        Text('原盘菜单').fontSize(18).fontColor(Color.White).fontWeight(FontWeight.Medium)
        Blank()
        Button('主菜单').fontColor(Color.White).backgroundColor('#263243').focusable(false)
          .enabled(this.frame !== undefined).onClick(() => this.session?.key('top'))
      }.width('100%').padding(12)
      if (this.frame !== undefined) {
        Image(this.frame).width('100%').layoutWeight(1).objectFit(ImageFit.Contain).draggable(false)
          .focusable(false)
          .onAreaChange((_old: Area, area: Area) => {
            this.viewWidth = Number(area.width);
            this.viewHeight = Number(area.height);
          })
          .onClick((event: ClickEvent) => this.click(event.x, event.y))
      } else {
        Blank()
        LoadingProgress().width(36).height(36).color(Color.White)
        Text('正在读取原盘菜单').fontSize(14).fontColor('#CCD5E4').margin({ top: 12 })
        Blank()
      }
    }
    .width('100%').height('100%').backgroundColor('#090E16')
    .focusable(true).defaultFocus(true).onKeyEvent((event: KeyEvent) => this.input(event))
  }
}
