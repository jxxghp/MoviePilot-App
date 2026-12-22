import { curves, UIContext } from '@kit.ArkUI';
import {
  HarmonyHeroMotion,
  HarmonyMediaZoomRect,
  HarmonyZoomTransformState
} from './MediaDetailMotion';

/**
 * 跨模块共享的海报卡片缩放源协调器：
 * - 点击任意海报卡片前通过组件 ID 采样窗口坐标（vp）与圆角；
 * - 路由入栈时将最近一次有效记录绑定到详情路由键，返回或顶部下滑时精准缩回原卡片；
 * - 同步追踪当前详情页是否处于滚动顶部，保证顶部下滑退场不与正文纵向滚动冲突。
 */
export class HarmonyMediaZoomStore {
  private static pendingRect: HarmonyMediaZoomRect | null = null;
  private static pendingTimestampMs: number = 0;
  private static routeRects: Map<string, HarmonyMediaZoomRect> = new Map();
  private static detailAtTop: boolean = true;
  private static activeDismissHandler: (() => void) | null = null;
  private static anchorSeq: number = 0;

  /** 生成全局唯一组件 ID，避免同页不同模块出现相同影视条目时坐标采样冲突。 */
  static nextAnchorId(prefix: string): string {
    HarmonyMediaZoomStore.anchorSeq += 1;
    return `mp_zoom_${prefix}_${HarmonyMediaZoomStore.anchorSeq}`;
  }

  /** 按组件 ID 捕获海报卡片在窗口中的实时位置与尺寸（经 UIContext 精确采样并将 px 转为 vp）。 */
  static captureById(uiContext: UIContext, componentId: string, cornerRadiusVp: number = 14): void {
    if (!componentId || componentId.length === 0) {
      return;
    }
    try {
      const info = uiContext.getComponentUtils().getRectangleById(componentId);
      if (!info || !info.size || !info.windowOffset) {
        return;
      }
      const widthVp = uiContext.px2vp(info.size.width);
      const heightVp = uiContext.px2vp(info.size.height);
      if (widthVp <= 4 || heightVp <= 4) {
        return;
      }
      HarmonyMediaZoomStore.pendingRect = {
        x: uiContext.px2vp(info.windowOffset.x),
        y: uiContext.px2vp(info.windowOffset.y),
        width: widthVp,
        height: heightVp,
        cornerRadius: Math.max(0, cornerRadiusVp)
      };
      HarmonyMediaZoomStore.pendingTimestampMs = Date.now();
    } catch {
      // 预览器或离屏节点不支持采样时静默退回普通过渡
    }
  }

  /** 将最近一次捕获的源卡片绑定到指定详情路由键（有效期 600ms，避免旧点击串台）。 */
  static bindPendingToRoute(routeKey: string): HarmonyMediaZoomRect | null {
    const candidate = HarmonyMediaZoomStore.pendingRect;
    const ageMs = Date.now() - HarmonyMediaZoomStore.pendingTimestampMs;
    HarmonyMediaZoomStore.pendingRect = null;
    HarmonyMediaZoomStore.pendingTimestampMs = 0;
    if (!candidate || ageMs > 600) {
      return null;
    }
    HarmonyMediaZoomStore.routeRects.set(routeKey, candidate);
    while (HarmonyMediaZoomStore.routeRects.size > 24) {
      const firstKey = HarmonyMediaZoomStore.routeRects.keys().next().value as string | undefined;
      if (!firstKey) {
        break;
      }
      HarmonyMediaZoomStore.routeRects.delete(firstKey);
    }
    return candidate;
  }

  /** 读取已绑定到指定路由键的源卡片矩形。 */
  static rectForRoute(routeKey: string): HarmonyMediaZoomRect | null {
    return HarmonyMediaZoomStore.routeRects.get(routeKey) ?? null;
  }

  /** 释放已关闭路由的缩放源记录。 */
  static releaseRoute(routeKey: string): void {
    HarmonyMediaZoomStore.routeRects.delete(routeKey);
  }

  /** 清空全部缩放源状态（切换账号、登出或重置导航栈时调用）。 */
  static clear(): void {
    HarmonyMediaZoomStore.resetActiveInteraction();
    HarmonyMediaZoomStore.routeRects.clear();
  }

  /** 切换主 Tab 时取消当前手势和未绑定的缩放源，保留各路由自己的源位置。 */
  static resetActiveInteraction(): void {
    HarmonyMediaZoomStore.pendingRect = null;
    HarmonyMediaZoomStore.pendingTimestampMs = 0;
    HarmonyMediaZoomStore.detailAtTop = true;
    HarmonyMediaZoomStore.activeDismissHandler = null;
  }

  /** 更新当前详情页正文是否滚动到顶部，用于判断单指下滑退场是否允许接管。 */
  static setDetailAtTop(atTop: boolean): void {
    HarmonyMediaZoomStore.detailAtTop = atTop;
  }

  /** 读取当前详情页是否处于顶部。 */
  static isDetailAtTop(): boolean {
    return HarmonyMediaZoomStore.detailAtTop;
  }

  /** 注册当前激活详情页的带缩回动画关闭处理函数。 */
  static registerDismissHandler(handler: (() => void) | null): void {
    HarmonyMediaZoomStore.activeDismissHandler = handler;
  }

  /** 供宿主页面 `onBackPress` 调用：若当前有带缩放源的详情页则播放缩回动画并返回 true。 */
  static triggerActiveDismiss(): boolean {
    if (!HarmonyMediaZoomStore.activeDismissHandler) {
      return false;
    }
    const handler = HarmonyMediaZoomStore.activeDismissHandler;
    handler();
    return true;
  }
}

/**
 * 鸿蒙详情页卡片缩放转场与顶部快速下滑缩回容器：
 * - 打开时从源海报卡片位置/尺寸/圆角按 `curves.springMotion` 平滑放大至全屏；
 * - 页面在顶部时向下滑动或快速下划实时跟手缩小并透出底层页面，达标后弹簧缩回原卡片；
 * - 系统侧滑返回与页内返回按钮同样触发平滑缩回原卡片动画。
 */
@Component
export struct HarmonyMediaZoomOverlay {
  @Prop @Watch('onRouteKeyChanged') routeKey: string = '';
  @Prop containerBgColor: ResourceColor = Color.Black;
  @BuilderParam content: () => void = this.emptyContent;
  onDismiss: () => void = () => {};

  @State private expandProgress: number = 1;
  @State private dragDownVp: number = 0;
  @State private dragOffsetX: number = 0;
  @State private containerWidthVp: number = 412;
  @State private containerHeightVp: number = 892;
  @State private containerOffsetX: number = 0;
  @State private containerOffsetY: number = 0;
  @State private sourceRect: HarmonyMediaZoomRect | null = null;

  private isDismissing: boolean = false;
  private panStartedAtTop: boolean = false;
  private readonly dismissCallback: () => void = () => {
    this.triggerAnimatedDismiss();
  };

  @Builder
  private emptyContent() {
  }

  aboutToAppear(): void {
    this.prepareForCurrentRoute();
    HarmonyMediaZoomStore.registerDismissHandler(this.dismissCallback);
  }

  aboutToDisappear(): void {
    HarmonyMediaZoomStore.registerDismissHandler(null);
    HarmonyMediaZoomStore.setDetailAtTop(true);
  }

  private onRouteKeyChanged(): void {
    this.prepareForCurrentRoute();
  }

  private prepareForCurrentRoute(): void {
    this.isDismissing = false;
    this.panStartedAtTop = false;
    this.dragDownVp = 0;
    this.dragOffsetX = 0;
    HarmonyMediaZoomStore.setDetailAtTop(true);
    const rect = HarmonyMediaZoomStore.rectForRoute(this.routeKey);
    this.sourceRect = rect;
    if (rect !== null) {
      this.expandProgress = 0;
      setTimeout(() => {
        if (!this.isDismissing) {
          this.getUIContext().animateTo({ curve: curves.springMotion(0.32, 0.86) }, () => {
            this.expandProgress = 1;
          });
        }
      }, 16);
    } else {
      this.expandProgress = 1;
    }
  }

  private triggerAnimatedDismiss(): void {
    if (this.isDismissing) {
      return;
    }
    this.isDismissing = true;
    const activeKey = this.routeKey;
    if (this.sourceRect === null) {
      HarmonyMediaZoomStore.releaseRoute(activeKey);
      this.onDismiss();
      return;
    }
    this.getUIContext().animateTo({
      curve: curves.springMotion(0.28, 0.90),
      onFinish: () => {
        HarmonyMediaZoomStore.releaseRoute(activeKey);
        this.onDismiss();
      }
    }, () => {
      this.expandProgress = 0;
    });
  }

  private currentTransform(): HarmonyZoomTransformState {
    return HarmonyHeroMotion.computeZoomTransform(
      this.expandProgress,
      this.dragDownVp,
      this.dragOffsetX,
      this.containerWidthVp,
      this.containerHeightVp,
      this.containerOffsetX,
      this.containerOffsetY,
      this.sourceRect
    );
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.currentTransform().scrimAlpha > 0.005) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(Color.Black)
          .opacity(this.currentTransform().scrimAlpha)
      }

      Column() {
        this.content()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.containerBgColor)
      .borderRadius(this.currentTransform().borderRadius)
      .clip(true)
      .scale({
        x: this.currentTransform().scaleX,
        y: this.currentTransform().scaleY,
        centerX: '50%',
        centerY: '50%'
      })
      .translate({
        x: this.currentTransform().translateX,
        y: this.currentTransform().translateY
      })
      .opacity(this.currentTransform().contentAlpha)
      .parallelGesture(
        PanGesture({ fingers: 1, direction: PanDirection.Down, distance: 12 })
          .onActionStart(() => {
            this.panStartedAtTop =
              this.sourceRect !== null
              && !this.isDismissing
              && HarmonyMediaZoomStore.isDetailAtTop();
          })
          .onActionUpdate((event: GestureEvent) => {
            if (!this.panStartedAtTop || this.isDismissing) {
              return;
            }
            if (event.offsetY > 0) {
              this.dragDownVp = Math.min(this.containerHeightVp * 0.55, event.offsetY * 0.82);
              this.dragOffsetX = Math.max(-120, Math.min(120, event.offsetX * 0.35));
            } else {
              this.dragDownVp = 0;
              this.dragOffsetX = 0;
            }
          })
          .onActionEnd((event: GestureEvent) => {
            if (!this.panStartedAtTop || this.isDismissing) {
              this.panStartedAtTop = false;
              return;
            }
            this.panStartedAtTop = false;
            if (
              HarmonyHeroMotion.shouldDismissVerticalSwipe(
                this.dragDownVp,
                event.velocityY,
                this.containerHeightVp
              )
            ) {
              this.triggerAnimatedDismiss();
            } else if (this.dragDownVp > 0 || this.dragOffsetX !== 0) {
              this.getUIContext().animateTo({ curve: curves.springMotion(0.30, 0.92) }, () => {
                this.dragDownVp = 0;
                this.dragOffsetX = 0;
              });
            }
          })
          .onActionCancel(() => {
            this.panStartedAtTop = false;
            if (!this.isDismissing && (this.dragDownVp > 0 || this.dragOffsetX !== 0)) {
              this.getUIContext().animateTo({ curve: curves.springMotion(0.30, 0.92) }, () => {
                this.dragDownVp = 0;
                this.dragOffsetX = 0;
              });
            }
          })
      )
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const w = Number(newArea.width);
      const h = Number(newArea.height);
      if (Number.isFinite(w) && w > 1) {
        this.containerWidthVp = w;
      }
      if (Number.isFinite(h) && h > 1) {
        this.containerHeightVp = h;
      }
      const gx = Number(newArea.globalPosition.x);
      const gy = Number(newArea.globalPosition.y);
      if (Number.isFinite(gx)) {
        this.containerOffsetX = gx;
      }
      if (Number.isFinite(gy)) {
        this.containerOffsetY = gy;
      }
    })
  }
}
