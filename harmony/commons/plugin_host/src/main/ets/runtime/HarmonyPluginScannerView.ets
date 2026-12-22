import { HarmonyAppearanceStore } from '@moviepilot/design_system';
import { HarmonyPluginScanManager, HarmonyPluginScanPresentation } from './HarmonyPluginScanService';

/** API12 Surface 回调，不依赖只供 native library 场景使用的 onLoad。 */
class HarmonyPluginScanSurfaceController extends XComponentController {
  created: (surface: string) => void = (): void => {};
  destroyed: (surface: string) => void = (): void => {};

  /** Surface 真正创建后才允许相机驱动绑定。 */
  onSurfaceCreated(surface: string): void { this.created(surface); }

  /** Surface 大小变化时重新核对实际容器尺寸，由协调器串行重建预览。 */
  onSurfaceChanged(surface: string, _rect: SurfaceRect): void { this.created(surface); }

  /** Surface 真正销毁后确认资源退出，旧 token 不能释放新的预览。 */
  onSurfaceDestroyed(surface: string): void { this.destroyed(surface); }
}

/** 一次扫码实际内容，页面消失与 Surface 销毁各自提供关闭确认。 */
@Component
struct HarmonyPluginScannerContent {
  @Prop presentation: HarmonyPluginScanPresentation = { token: 0, prompt: '', phase: '' };
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_TOP_VP) safeTop: number = 38;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_BOTTOM_VP) safeBottom: number = 28;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_LEFT_VP) safeLeft: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_SAFE_RIGHT_VP) safeRight: number = 0;
  private controller: HarmonyPluginScanSurfaceController = new HarmonyPluginScanSurfaceController();
  private surface: string = '';
  private widthVp: number = 0;
  private heightVp: number = 0;

  /** 绑定本次 token，预览 surface 和尺寸二者具备后才启动。 */
  aboutToAppear(): void {
    HarmonyPluginScanManager.shared().mounted(this.presentation.token);
    this.controller.created = (surface: string): void => {
      this.surface = surface;
      this.synchronizeSurface();
    };
    this.controller.destroyed = (surface: string): void => {
      HarmonyPluginScanManager.shared().surfaceDestroyed(this.presentation.token, surface);
      if (this.surface === surface) { this.surface = ''; }
    };
  }

  /** 内容真正退出是 dismiss 完成的确认，不能用动画延时猜测。 */
  aboutToDisappear(): void { HarmonyPluginScanManager.shared().didDismiss(this.presentation.token); }

  /** 使用与 XComponent 实际布局相同的 vp 尺寸，不把 SurfaceRect 的 px 误传为 vp。 */
  private synchronizeSurface(): void {
    HarmonyPluginScanManager.shared().surfaceReady(this.presentation.token, this.surface, this.widthVp, this.heightVp);
  }

  /** 全屏扫码功能页包含始终可见的关闭按钮和完整原文提示。 */
  build() {
    Column() {
      Row() {
        Button('关闭')
          .accessibilityText('关闭扫码')
          .enabled(this.presentation.phase !== 'closing')
          .onClick(() => { HarmonyPluginScanManager.shared().cancelByUser(this.presentation.token); })
        Blank()
        Text(this.presentation.phase === 'closing' ? '正在关闭相机' : '扫码')
          .fontColor(Color.White)
          .fontSize(18)
        Blank()
      }
      .padding({ top: Math.max(8, this.safeTop), left: 16 + this.safeLeft, right: 16 + this.safeRight, bottom: 12 })
      .width('100%')

      Stack() {
        XComponent({ type: XComponentType.SURFACE, controller: this.controller })
          .width('100%')
          .height('100%')
      }
      .layoutWeight(1)
      .width('100%')
      .onAreaChange((_oldArea: Area, area: Area) => {
        this.widthVp = Number(area.width);
        this.heightVp = Number(area.height);
        this.synchronizeSurface();
      })

      Scroll() {
        Text(this.presentation.prompt)
          .fontSize(17)
          .fontColor(Color.White)
          .textAlign(TextAlign.Center)
          .width('100%')
          .padding(16)
      }
      .constraintSize({ maxHeight: '30%' })
      .width('100%')
      .padding({ bottom: Math.max(12, this.safeBottom), left: this.safeLeft, right: this.safeRight })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .hitTestBehavior(HitTestMode.Default)
  }
}

/** Index 最顶层独立扫码 host，不跟随插件胶囊或宠物的缩放和透明度。 */
@Component
export struct HarmonyPluginScannerOverlay {
  @State private presentations: HarmonyPluginScanPresentation[] = [];
  private lastToken: number = 0;
  private dismissToken: number = 0;

  /** 常驻 host 注册真实渲染器；无请求时没有内容也不拦截下层操作。 */
  aboutToAppear(): void {
    HarmonyPluginScanManager.shared().attachHost((state: HarmonyPluginScanPresentation | null): void => {
      if (state) { this.lastToken = state.token; }
      else { this.dismissToken = this.lastToken; }
      this.presentations = state ? [state] : [];
    });
  }

  /** 空内容已完成本轮构建时确认未挂载的请求也已移除，不猜测动画或等待时长。 */
  onDidBuild(): void {
    if (this.presentations.length === 0 && this.dismissToken > 0) {
      const token = this.dismissToken;
      this.dismissToken = 0;
      HarmonyPluginScanManager.shared().didDismiss(token);
    }
  }

  /** 根窗口销毁先撤销本次请求与相机，再撤销渲染器。 */
  aboutToDisappear(): void { HarmonyPluginScanManager.shared().detachHost(); }

  /** token 为稳定 key，普通 phase 更新不会销毁重建 Surface。 */
  build() {
    ForEach(this.presentations, (state: HarmonyPluginScanPresentation) => {
      HarmonyPluginScannerContent({ presentation: state })
    }, (state: HarmonyPluginScanPresentation): string => String(state.token))
  }
}
