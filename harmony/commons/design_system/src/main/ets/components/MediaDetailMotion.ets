/**
 * 海报卡片在窗口坐标系（vp）中的原始位置、尺寸与圆角，用于详情页展开与缩回定位。
 */
export interface HarmonyMediaZoomRect {
  x: number;
  y: number;
  width: number;
  height: number;
  cornerRadius: number;
}

/**
 * 详情页缩放转场与顶部跟手下滑退场计算结果（vp 坐标系）。
 */
export interface HarmonyZoomTransformState {
  scaleX: number;
  scaleY: number;
  translateX: number;
  translateY: number;
  borderRadius: number;
  scrimAlpha: number;
  contentAlpha: number;
}

/**
 * 发现页、媒体详情页与媒体库详情页共用的头图缩放及交互式下滑退场纯计算模型（与 iOS / Android 曲线对齐）。
 */
export class HarmonyHeroMotion {
  /** 上滑内容时头图达到的最大跟随放大增量（1.0 -> 1.09，克制顺滑且不过度裁切）。 */
  static readonly MAX_SCROLL_UP_SCALE_DELTA: number = 0.09;

  /** 完成放大过渡所需的上滑距离占头图高度的比例。 */
  static readonly SCROLL_UP_ZOOM_SPAN_RATIO: number = 0.68;

  /**
   * 计算头图在当前向上滚动距离下的跟随缩放倍率：
   * - `scrollOffsetY > 0`（内容向上滚动）时按 ease-out 二次曲线从 `1.0` 平滑放大至 `1.09`；
   * - 静止、下拉或减弱动态效果下固定为 `1.0`。
   */
  static scrollUpScale(
    scrollOffsetY: number,
    heroHeightVp: number,
    reduceMotion: boolean = false
  ): number {
    if (
      reduceMotion
      || !Number.isFinite(scrollOffsetY)
      || !Number.isFinite(heroHeightVp)
      || scrollOffsetY <= 0
      || heroHeightVp <= 1
    ) {
      return 1;
    }
    const span = Math.max(heroHeightVp * HarmonyHeroMotion.SCROLL_UP_ZOOM_SPAN_RATIO, 1);
    const progress = Math.max(0, Math.min(1, scrollOffsetY / span));
    const easedOut = 1 - (1 - progress) * (1 - progress);
    return 1 + HarmonyHeroMotion.MAX_SCROLL_UP_SCALE_DELTA * easedOut;
  }

  /**
   * 判定在详情页顶部向下拖拽或快速下滑后是否触发缩回海报卡片退场：
   * - 顶部快速下滑甩动（`velocityDownVpPerSec >= 380` 且已有向下位移，或极速下划 `>= 620`）；
   * - 持续向下拖拽超过容器高度阈值（16%，限制在 84..156vp 区间）。
   */
  static shouldDismissVerticalSwipe(
    dragDownVp: number,
    velocityDownVpPerSec: number,
    containerHeightVp: number
  ): boolean {
    if (
      !Number.isFinite(dragDownVp)
      || !Number.isFinite(velocityDownVpPerSec)
      || !Number.isFinite(containerHeightVp)
    ) {
      return false;
    }
    if (velocityDownVpPerSec >= 620 && dragDownVp >= 4) {
      return true;
    }
    if (velocityDownVpPerSec >= 380 && dragDownVp >= 16) {
      return true;
    }
    const distanceThreshold = Math.max(84, Math.min(156, containerHeightVp * 0.16));
    return dragDownVp >= distanceThreshold;
  }

  /**
   * 根据当前展开进度、顶部下拉手势位移和源卡片坐标，计算详情页容器的实时缩放、位移、圆角与背景暗幕。
   */
  static computeZoomTransform(
    expandProgress: number,
    dragDownVp: number,
    dragOffsetX: number,
    containerWidthVp: number,
    containerHeightVp: number,
    containerOffsetX: number,
    containerOffsetY: number,
    sourceRect: HarmonyMediaZoomRect | null
  ): HarmonyZoomTransformState {
    if (!sourceRect || containerWidthVp <= 1 || containerHeightVp <= 1) {
      return {
        scaleX: 1,
        scaleY: 1,
        translateX: 0,
        translateY: 0,
        borderRadius: 0,
        scrimAlpha: 0,
        contentAlpha: 1
      };
    }

    const p = Math.max(0, Math.min(1, Number.isFinite(expandProgress) ? expandProgress : 1));
    const safeDragDown = Math.max(0, Number.isFinite(dragDownVp) ? dragDownVp : 0);
    const safeDragX = Number.isFinite(dragOffsetX) ? dragOffsetX : 0;
    // 保留 18vp 死区，避免轻触或轻微抖动触发卡片圆角与缩放跳变。
    const interactiveDrag = Math.max(0, safeDragDown - 18);
    const dragFraction = Math.max(0, Math.min(1, interactiveDrag / (containerHeightVp * 0.35)));

    const minScaleX = Math.max(0.12, Math.min(1, sourceRect.width / containerWidthVp));
    const minScaleY = Math.max(0.12, Math.min(1, sourceRect.height / containerHeightVp));
    const dragScale = 1 - dragFraction * 0.22 * p;
    const scaleX = (minScaleX + (1 - minScaleX) * p) * dragScale;
    const scaleY = (minScaleY + (1 - minScaleY) * p) * dragScale;

    const srcCenterX = sourceRect.x + sourceRect.width * 0.5 - containerOffsetX;
    const srcCenterY = sourceRect.y + sourceRect.height * 0.5 - containerOffsetY;
    const dstCenterX = containerWidthVp * 0.5;
    const dstCenterY = containerHeightVp * 0.5;

    const translateX = (srcCenterX - dstCenterX) * (1 - p) + safeDragX * p;
    const translateY = (srcCenterY - dstCenterY) * (1 - p) + interactiveDrag * 0.78 * p;

    const baseCorner = Math.max(0, sourceRect.cornerRadius) * (1 - p);
    const dragCorner = 28 * dragFraction * p;
    const borderRadius = Math.max(baseCorner, dragCorner);

    const scrimAlpha = Math.max(0, Math.min(0.62, 0.62 * p * (1 - dragFraction * 0.72)));
    const contentAlpha = Math.min(1, p * 4.5 + 0.15);

    return {
      scaleX: scaleX,
      scaleY: scaleY,
      translateX: translateX,
      translateY: translateY,
      borderRadius: borderRadius,
      scrimAlpha: scrimAlpha,
      contentAlpha: contentAlpha
    };
  }
}
