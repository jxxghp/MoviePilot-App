import { curves } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { RustCoreBridge, MedalPalette, MpCommunityMedal } from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  NativeAdaptiveBadge,
  mpPrimaryText,
  mpSecondaryText,
  HarmonyAppearanceStore,
  HarmonyThemeColors
} from '@moviepilot/design_system';

interface MedalDialRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

interface MedalOutlineSpec {
  outline: number[][];
  dial: MedalDialRect;
}

const medalAssetCache: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
const medalOutlineCache: Map<string, MedalOutlineSpec> = new Map<string, MedalOutlineSpec>();

const DEFAULT_DIAL_RECT: MedalDialRect = {
  x: 0.5,
  y: 0.465,
  width: 0.495,
  height: 0.235
};

/**
 * 金属质感勋章等级铭牌（对齐 iOS `NativeMedalTierNameplate`：青铜 T1 / 白银 T2 / 黄金 T3 / 黑金 T4 / 荣耀）。
 */
@Component
export struct HarmonyMedalTierNameplate {
  @Prop tier: number = 1;
  @Prop isTiered: boolean = true;
  @Prop compact: boolean = false;

  private labelText(): string {
    if (!this.isTiered) {
      return '荣耀';
    }
    switch (Math.max(1, Math.min(4, this.tier))) {
      case 1: return 'Tier 1';
      case 2: return 'Tier 2';
      case 3: return 'Tier 3';
      default: return 'Tier 4';
    }
  }

  private bgColor(): string {
    if (!this.isTiered) { return '#26FFCC6B'; }
    switch (Math.max(1, Math.min(4, this.tier))) {
      case 1: return '#29CD853F';
      case 2: return '#26C0C8D4';
      case 3: return '#2BF5C451';
      default: return '#E81A1D24';
    }
  }

  private fgColor(): string {
    if (!this.isTiered) { return '#E6B450'; }
    switch (Math.max(1, Math.min(4, this.tier))) {
      case 1: return '#D49052';
      case 2: return '#B8C2D1';
      case 3: return '#F2BD42';
      default: return '#F5C451';
    }
  }

  private plateBorderColor(): string {
    if (!this.isTiered) { return '#55FFCC6B'; }
    switch (Math.max(1, Math.min(4, this.tier))) {
      case 1: return '#55CD853F';
      case 2: return '#55C0C8D4';
      case 3: return '#66F5C451';
      default: return '#88F5C451';
    }
  }

  build() {
    Text(this.labelText())
      .fontSize(this.compact ? 10 : 11)
      .fontWeight(FontWeight.Bold)
      .fontColor(this.fgColor())
      .padding({
        left: this.compact ? 6 : 9,
        right: this.compact ? 6 : 9,
        top: this.compact ? 1.5 : 3,
        bottom: this.compact ? 1.5 : 3
      })
      .borderRadius(999)
      .backgroundColor(this.bgColor())
      .border({ width: 0.7, color: this.plateBorderColor(), radius: 999 })
  }
}

/**
 * 从主包 `rawfile/community_medals/` 安全解码雕塑级勋章贴图：
 * 严禁对透明 WebP `Image` 直接附加矩形 `.shadow(...)`（避免在鸿蒙渲染管线下产生方形黑底框伪影），
 * 改为使用后置圆形径向柔光阴影垫片呈现自然悬浮立体感。
 */
@Component
export struct MedalRawfileImage {
  @Prop @Watch('onAssetChanged') assetName: string = '';
  @Prop imgSize: number = 62;
  @Prop imgOpacity: number = 1.0;
  @Prop showSoftDropShadow: boolean = true;
  @State private pm: image.PixelMap | null = null;

  aboutToAppear(): void {
    this.loadRawfile();
  }

  onAssetChanged(): void {
    this.loadRawfile();
  }

  private loadRawfile(): void {
    const key = (this.assetName ?? '').trim();
    if (!key) { return; }
    const hit = medalAssetCache.get(key);
    if (hit) {
      this.pm = hit;
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx || !ctx.resourceManager) { return; }
      ctx.resourceManager.getRawFileContent(`community_medals/${key}`).then(async (bytes: Uint8Array) => {
        try {
          const copyBuf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
          const src = image.createImageSource(copyBuf);
          const decoded = await src.createPixelMap();
          try { src.release(); } catch { /* ignore */ }
          if (decoded) {
            medalAssetCache.set(key, decoded);
            if (this.assetName === key) {
              this.pm = decoded;
            }
          }
        } catch {
          // ignore decode error
        }
      }).catch(() => {});
    } catch {
      // ignore host context error
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.showSoftDropShadow) {
        Column()
          .width(Math.round(this.imgSize * 0.84))
          .height(Math.round(this.imgSize * 0.84))
          .borderRadius(Math.round(this.imgSize * 0.42))
          .translate({ y: Math.max(3, Math.round(this.imgSize * 0.045)) })
          .radialGradient({
            center: ['50%', '50%'],
            radius: Math.round(this.imgSize * 0.42),
            colors: [['#54000000', 0.0], ['#22000000', 0.62], ['#00000000', 1.0]]
          })
          .opacity(this.imgOpacity)
      }

      if (this.pm) {
        Image(this.pm)
          .width(this.imgSize)
          .height(this.imgSize)
          .objectFit(ImageFit.Contain)
          .opacity(this.imgOpacity)
          .backgroundColor(Color.Transparent)
      } else {
        Column()
          .width(Math.round(this.imgSize * 0.82))
          .height(Math.round(this.imgSize * 0.82))
          .borderRadius(Math.round(this.imgSize * 0.41))
          .backgroundColor('#16FFFFFF')
          .opacity(this.imgOpacity)
      }
    }
    .width(this.imgSize)
    .height(this.imgSize)
  }
}

/**
 * 鸿蒙原生 3D 社区勋章与真实背面金属三遍凹雕组件（对齐 iOS 物理交互、光晕质感与点击翻转）：
 * - 解析 `community_medals/*.outline.json` 真实多边形轮廓与 `dial` 铭牌矩形；
 * - 8 层金属侧边厚度挤压浮雕 + 双层动态镜面高光与边缘反光 + 大面积柔和金属氛围光晕；
 * - 支持直接点击勋章本体 180° 弹性翻转、双曲软限位阻尼拖拽与松手回正（大角度滑过自动翻面）、切章入场动画及呼吸微摆；
 * - 背面底部叠加 MoviePilot 5 段开口六边形印记 + 自适应排版三遍受光凹雕（亮边/暗槽/主刻）。
 */
@Component
export struct CommunityMedal3DComponent {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @Prop @Watch('onMedalPropsChanged') medalId: string = 'code';
  @Prop @Watch('onMedalPropsChanged') frontAsset: string = 'code-front-t4.webp';
  @Prop @Watch('onMedalPropsChanged') backAsset: string = 'code-back.webp';
  @Prop @Watch('onMedalPropsChanged') title: string = '编剧';
  @Prop @Watch('onMedalPropsChanged') subtitle: string = 'Tier 4';
  @Prop @Watch('onMedalPropsChanged') ownerName: string = 'MoviePilot';
  @Prop @Watch('onMedalPropsChanged') earnedDate: string = '2026-11';
  @Prop @Watch('onMedalPropsChanged') medalSize: number = 240;
  @State @Watch('onPoseChanged') private rotY: number = 0;
  @State @Watch('onPoseChanged') private rotX: number = 0;
  @State private entranceScale: number = 0.88;
  @State private frontSpec: MedalOutlineSpec = { outline: [], dial: DEFAULT_DIAL_RECT };
  @State private backSpec: MedalOutlineSpec = { outline: [], dial: DEFAULT_DIAL_RECT };
  private targetFaceAngle: number = 0;
  private isDragging: boolean = false;
  private lastInteractMs: number = 0;
  private idleTickTimer: number = -1;
  private idlePhase: number = 0;
  private disposed: boolean = false;
  private static readonly IDLE_SLEEP_AFTER_MS: number = 4000;
  private rimCanvasReady: boolean = false;
  private backCanvasReady: boolean = false;
  private specCanvasReady: boolean = false;
  private canvasSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private rimCanvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.canvasSettings);
  private backCanvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.canvasSettings);
  private specCanvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.canvasSettings);

  aboutToAppear(): void {
    this.disposed = false;
    this.loadOutlineSpecs();
    this.playEntranceAnimation();
    this.startIdleSwayLoop();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.stopIdleSwayLoop();
  }

  onMedalPropsChanged(): void {
    this.loadOutlineSpecs();
    this.targetFaceAngle = 0;
    this.wakeInteraction();
    this.playEntranceAnimation();
    this.redrawAllCanvases();
  }

  private playEntranceAnimation(): void {
    this.lastInteractMs = Date.now();
    this.entranceScale = 0.86;
    this.rotY = this.targetFaceAngle - 28;
    this.rotX = 4;
    this.getUIContext().animateTo({ curve: curves.springMotion(0.55, 0.82) }, () => {
      this.entranceScale = 1.0;
      this.rotY = this.targetFaceAngle;
      this.rotX = 0;
    });
  }

  /** 停止微摆定时器，避免静止状态持续重绘 Canvas 与空耗 CPU/GPU。 */
  private stopIdleSwayLoop(): void {
    if (this.idleTickTimer >= 0) {
      clearInterval(this.idleTickTimer);
      this.idleTickTimer = -1;
    }
  }

  /** 用户触控或翻面时立即唤醒 3D 交互与微摆循环。 */
  private wakeInteraction(): void {
    this.lastInteractMs = Date.now();
    if (!this.disposed && this.idleTickTimer < 0) {
      this.startIdleSwayLoop();
    }
  }

  private startIdleSwayLoop(): void {
    this.stopIdleSwayLoop();
    if (this.disposed) { return; }
    this.idleTickTimer = setInterval(() => {
      if (this.disposed) {
        this.stopIdleSwayLoop();
        return;
      }
      if (this.isDragging) { return; }
      const elapsed = Date.now() - this.lastInteractMs;
      if (elapsed >= CommunityMedal3DComponent.IDLE_SLEEP_AFTER_MS) {
        // 无交互满 4 秒后归位并休眠定时器，待下次触控再唤醒。
        this.stopIdleSwayLoop();
        if (Math.abs(this.rotY - this.targetFaceAngle) > 0.2 || Math.abs(this.rotX) > 0.2) {
          this.getUIContext().animateTo({ duration: 240, curve: Curve.EaseOut }, () => {
            this.rotY = this.targetFaceAngle;
            this.rotX = 0;
          });
        }
        return;
      }
      if (elapsed < 1800) { return; }
      this.idlePhase += 0.14;
      const swayY = Math.sin(this.idlePhase * 0.48) * 6.5;
      const swayX = Math.sin(this.idlePhase * 0.32) * 2.4;
      this.getUIContext().animateTo({ duration: 150, curve: Curve.Linear }, () => {
        this.rotY = this.targetFaceAngle + swayY;
        this.rotX = swayX;
      });
    }, 150);
  }

  onPoseChanged(): void {
    this.redrawRimAndSpecular();
    if (this.isShowingBack() && this.backCanvasReady) {
      this.drawEngravedOverlay();
    }
  }

  private palette(): MedalPalette {
    return RustCoreBridge.computeMedalPalette(this.medalId);
  }

  private outlineFileName(webpName: string): string {
    const trimmed = (webpName ?? '').trim();
    if (!trimmed) { return ''; }
    return trimmed.replace(/\.webp$/i, '.outline.json');
  }

  private async readOutlineJson(outlineFile: string): Promise<MedalOutlineSpec> {
    if (!outlineFile) {
      return { outline: [], dial: DEFAULT_DIAL_RECT };
    }
    const cached = medalOutlineCache.get(outlineFile);
    if (cached) {
      return cached;
    }
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx || !ctx.resourceManager) {
        return { outline: [], dial: DEFAULT_DIAL_RECT };
      }
      const bytes: Uint8Array = await ctx.resourceManager.getRawFileContent(`community_medals/${outlineFile}`);
      const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      const jsonText = decoder.decodeToString(bytes);
      const parsed = JSON.parse(jsonText) as Record<string, Object>;
      const pts: number[][] = [];
      if (Array.isArray(parsed['outline'])) {
        const rawPts = parsed['outline'] as Object[];
        for (let i = 0; i < rawPts.length; i++) {
          if (Array.isArray(rawPts[i])) {
            const pair = rawPts[i] as Object[];
            if (pair.length >= 2) {
              const px = Number(pair[0]);
              const py = Number(pair[1]);
              if (Number.isFinite(px) && Number.isFinite(py)) {
                pts.push([px, py]);
              }
            }
          }
        }
      }
      let dial: MedalDialRect = DEFAULT_DIAL_RECT;
      const rawDial = parsed['dial'];
      if (rawDial !== null && rawDial !== undefined && typeof rawDial === 'object' && !Array.isArray(rawDial)) {
        const dRec = rawDial as Record<string, Object>;
        const dx = Number(dRec['x']);
        const dy = Number(dRec['y']);
        const dw = Number(dRec['width']);
        const dh = Number(dRec['height']);
        if (Number.isFinite(dx) && Number.isFinite(dy) && Number.isFinite(dw) && Number.isFinite(dh) && dw > 0.1) {
          dial = { x: dx, y: dy, width: dw, height: dh };
        }
      }
      const spec: MedalOutlineSpec = { outline: pts, dial: dial };
      medalOutlineCache.set(outlineFile, spec);
      return spec;
    } catch {
      return { outline: [], dial: DEFAULT_DIAL_RECT };
    }
  }

  private loadOutlineSpecs(): void {
    const fName = this.outlineFileName(this.frontAsset);
    const bName = this.outlineFileName(this.backAsset);
    Promise.all([
      this.readOutlineJson(fName),
      this.readOutlineJson(bName)
    ]).then((res: MedalOutlineSpec[]) => {
      this.frontSpec = res[0];
      this.backSpec = res[1];
      this.redrawAllCanvases();
    }).catch(() => {});
  }

  private redrawAllCanvases(): void {
    this.redrawRimAndSpecular();
    if (this.backCanvasReady) {
      this.drawEngravedOverlay();
    }
  }

  private redrawRimAndSpecular(): void {
    if (this.rimCanvasReady) {
      this.drawMetallicRimRelief();
    }
    if (this.specCanvasReady) {
      this.drawSpecularSweep();
    }
  }

  private traceOutlinePath(
    ctx: CanvasRenderingContext2D,
    pts: number[][],
    size: number,
    insetPx: number,
    dx: number,
    dy: number
  ): void {
    const drawSize = size - insetPx * 2;
    ctx.beginPath();
    if (pts.length >= 6) {
      for (let i = 0; i < pts.length; i++) {
        const px = insetPx + pts[i][0] * drawSize + dx;
        const py = insetPx + pts[i][1] * drawSize + dy;
        if (i === 0) {
          ctx.moveTo(px, py);
        } else {
          ctx.lineTo(px, py);
        }
      }
      ctx.closePath();
    } else {
      ctx.arc(size / 2 + dx, size / 2 + dy, drawSize * 0.44, 0, Math.PI * 2);
    }
  }

  private resolvedMedalSize(): number {
    return Math.max(120, this.medalSize > 0 ? this.medalSize : 240);
  }

  /** 绘制 8 层金属侧边浮雕厚度（沿真实 `outline.json` 花瓣/齿轮轮廓挤压并附带高光斜角边）。 */
  private drawMetallicRimRelief(): void {
    const ctx = this.rimCanvasCtx;
    const canvasSize = this.resolvedMedalSize();
    const w = 240;
    ctx.clearRect(0, 0, canvasSize, canvasSize);
    ctx.save();
    const s = canvasSize / w;
    ctx.scale(s, s);
    const p = this.palette();
    const activeOutline = this.isShowingBack() ? this.backSpec.outline : this.frontSpec.outline;
    const radY = (this.rotY * Math.PI) / 180;
    const radX = (this.rotX * Math.PI) / 180;
    const sinY = Math.sin(radY);
    const sinX = Math.sin(radX);
    const signX = this.isShowingBack() ? 1 : -1;
    const maxExtrudeX = signX * sinY * 10.0;
    const maxExtrudeY = sinX * 4.8;

    const layers = 8;
    for (let layer = layers; layer >= 1; layer--) {
      const t = layer / layers;
      const dx = maxExtrudeX * t;
      const dy = maxExtrudeY * t;
      ctx.save();
      const grad = ctx.createLinearGradient(16, 12, w - 16, w - 12);
      grad.addColorStop(0.0, p.engrave_dark_hex);
      grad.addColorStop(0.32, p.rim_hex);
      grad.addColorStop(0.55, p.engrave_light_hex);
      grad.addColorStop(0.78, p.base_hex);
      grad.addColorStop(1.0, p.engrave_dark_hex);
      ctx.fillStyle = grad;
      ctx.globalAlpha = 0.58 + (1 - t) * 0.36;
      this.traceOutlinePath(ctx, activeOutline, w, 2, dx, dy);
      ctx.fill();
      ctx.strokeStyle = layer <= 2 ? p.engrave_light_hex : p.engrave_dark_hex;
      ctx.lineWidth = layer === 1 ? 1.2 : 0.7;
      ctx.globalAlpha = layer === 1 ? 0.65 : 0.35;
      ctx.stroke();
      ctx.restore();
    }
    ctx.restore();
  }

  /** 双层动态金属扫光与边缘菲涅尔反光：静止微摆呈现柔光，拖动倾斜时金属高光带随视角流转。 */
  private drawSpecularSweep(): void {
    const ctx = this.specCanvasCtx;
    const canvasSize = this.resolvedMedalSize();
    const w = 240;
    ctx.clearRect(0, 0, canvasSize, canvasSize);

    const normY = ((this.rotY % 180) + 180) % 180;
    const distFromFaceDeg = Math.min(normY, 180 - normY);
    const tiltMag = Math.min(1, (distFromFaceDeg + Math.abs(this.rotX) * 1.25) / 34);
    if (tiltMag < 0.04) {
      return;
    }

    const p = this.palette();
    const activeOutline = this.isShowingBack() ? this.backSpec.outline : this.frontSpec.outline;
    const radY = (this.rotY * Math.PI) / 180;
    const sweepRatio = 0.5 + Math.sin(radY * 1.45) * 0.44 - (this.rotX / 64);
    const clampedCenter = Math.max(0.10, Math.min(0.90, sweepRatio));

    ctx.save();
    const s = canvasSize / w;
    ctx.scale(s, s);
    this.traceOutlinePath(ctx, activeOutline, w, 3, 0, 0);
    ctx.clip();

    // 主金属扫光带
    const grad = ctx.createLinearGradient(0, 0, w, w * 0.85);
    const s0 = Math.max(0, clampedCenter - 0.22);
    const s1 = Math.max(0, clampedCenter - 0.045);
    const s2 = Math.min(1, clampedCenter + 0.045);
    const s3 = Math.min(1, clampedCenter + 0.22);
    grad.addColorStop(0, 'rgba(255,255,255,0)');
    grad.addColorStop(s0, 'rgba(255,255,255,0)');
    grad.addColorStop(s1, p.engrave_light_hex);
    grad.addColorStop(clampedCenter, '#FFFFFF');
    grad.addColorStop(s2, p.engrave_light_hex);
    grad.addColorStop(s3, 'rgba(255,255,255,0)');
    grad.addColorStop(1, 'rgba(255,255,255,0)');

    ctx.globalAlpha = tiltMag * 0.16;
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, w, w);

    // 菲涅尔边缘高光环
    ctx.globalAlpha = tiltMag * 0.34;
    ctx.strokeStyle = p.engrave_light_hex;
    ctx.lineWidth = 2.0;
    this.traceOutlinePath(ctx, activeOutline, w, 4, 0, 0);
    ctx.stroke();
    ctx.restore();
  }

  /** 绘制真实三遍金属凹雕铭牌（自适应字号排版，底部附 MoviePilot 5 段开口六边形印记）。 */
  private drawEngravedOverlay(): void {
    const p = this.palette();
    const ctx = this.backCanvasCtx;
    const canvasSize = this.resolvedMedalSize();
    const w = 240;
    ctx.clearRect(0, 0, canvasSize, canvasSize);
    ctx.save();
    const s = canvasSize / w;
    ctx.scale(s, s);

    const dial = this.backSpec.dial ?? DEFAULT_DIAL_RECT;
    const cx = dial.x * w;
    const dialCenterY = dial.y * w;
    const dialW = Math.max(96, dial.width * w);
    const dialH = Math.max(54, dial.height * w);
    const textMaxW = dialW * 0.90;

    const drawCarved = (text: string, y: number, size: number, maxWidth: number, weight: string = 'bold') => {
      const clean = (text ?? '').trim();
      if (!clean) { return; }
      ctx.save();
      ctx.font = `${weight} ${size}px sans-serif`;
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillStyle = p.engrave_light_hex;
      ctx.globalAlpha = 0.80;
      ctx.fillText(clean, cx + 0.9, y + 1.1, maxWidth);
      ctx.fillStyle = p.engrave_dark_hex;
      ctx.globalAlpha = 0.92;
      ctx.fillText(clean, cx - 0.8, y - 0.9, maxWidth);
      ctx.fillStyle = p.engrave_dark_hex;
      ctx.globalAlpha = 0.84;
      ctx.fillText(clean, cx, y, maxWidth);
      ctx.restore();
    };

    const titleSize = this.title.length > 8 ? 11.5 : 13.0;
    drawCarved(this.title, dialCenterY - dialH * 0.34, titleSize, textMaxW);
    if (this.subtitle.length > 0) {
      drawCarved(this.subtitle.toUpperCase(), dialCenterY - dialH * 0.06, 9.0, textMaxW);
    }
    drawCarved(`@${this.ownerName}`, dialCenterY + dialH * 0.20, 10.5, textMaxW);
    drawCarved(this.earnedDate, dialCenterY + dialH * 0.44, 8.8, textMaxW, '600');

    // 底部 5 段开口六边形 + 内部实心播放三角 MoviePilot 印记（对齐 iOS 底部落款位置）
    const drawMakerMarkPass = (ox: number, oy: number, color: string, alpha: number) => {
      ctx.save();
      ctx.globalAlpha = alpha;
      ctx.strokeStyle = color;
      ctx.fillStyle = color;
      ctx.lineWidth = 1.9;
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';

      const r = 8.5;
      const my = dialCenterY + dialH * 0.78 + oy;
      const mx = cx + ox;

      ctx.beginPath();
      for (let i = 0; i < 6; i++) {
        const a = (Math.PI / 3) * i - Math.PI / 6;
        const px = mx + Math.cos(a) * r;
        const py = my + Math.sin(a) * r;
        if (i === 0) {
          ctx.moveTo(px, py);
        } else {
          ctx.lineTo(px, py);
        }
      }
      ctx.stroke();

      ctx.beginPath();
      ctx.moveTo(mx - r * 0.28, my - r * 0.38);
      ctx.lineTo(mx + r * 0.44, my);
      ctx.lineTo(mx - r * 0.28, my + r * 0.38);
      ctx.closePath();
      ctx.fill();
      ctx.restore();
    };

    drawMakerMarkPass(0.8, 1.0, p.engrave_light_hex, 0.76);
    drawMakerMarkPass(-0.7, -0.8, p.engrave_dark_hex, 0.90);
    drawMakerMarkPass(0, 0, p.engrave_dark_hex, 0.84);
    ctx.restore();
  }

  private isShowingBack(): boolean {
    const norm = ((this.rotY % 360) + 360) % 360;
    return norm >= 90 && norm <= 270;
  }

  private flipSmoothly(): void {
    this.wakeInteraction();
    this.targetFaceAngle = this.targetFaceAngle + 180;
    this.getUIContext().animateTo({ curve: curves.springMotion(0.46, 0.80) }, () => {
      this.rotY = this.targetFaceAngle;
      this.rotX = 0;
    });
  }

  build() {
    Column({ space: this.resolvedMedalSize() < 200 ? 8 : 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        // 大面积柔和氛围光晕（随勋章主色动态过渡）
        Column()
          .width(Math.round(this.resolvedMedalSize() * 1.24))
          .height(Math.round(this.resolvedMedalSize() * 1.24))
          .borderRadius(Math.round(this.resolvedMedalSize() * 0.62))
          .radialGradient({
            center: ['50%', '50%'],
            radius: Math.round(this.resolvedMedalSize() * 0.62),
            colors: [
              [`${this.palette().rim_hex}`, 0.0],
              [`${this.palette().base_hex}`, 0.45],
              ['#00000000', 1.0]
            ]
          })
          .opacity(this.isDark ? 0.24 : 0.16)

        // 3D 透视旋转勋章主体（支持点击直接翻转 + 阻尼拖拽回正）
        Stack({ alignContent: Alignment.Center }) {
          if (!this.isShowingBack()) {
            Stack({ alignContent: Alignment.Center }) {
              Canvas(this.rimCanvasCtx)
                .width(this.resolvedMedalSize())
                .height(this.resolvedMedalSize())
                .hitTestBehavior(HitTestMode.None)
                .onReady(() => {
                  this.rimCanvasReady = true;
                  this.drawMetallicRimRelief();
                })

              MedalRawfileImage({
                assetName: this.frontAsset,
                imgSize: Math.max(116, Math.round(this.resolvedMedalSize() * (236 / 240))),
                imgOpacity: 1.0,
                showSoftDropShadow: true
              })

              Canvas(this.specCanvasCtx)
                .width(this.resolvedMedalSize())
                .height(this.resolvedMedalSize())
                .hitTestBehavior(HitTestMode.None)
                .onReady(() => {
                  this.specCanvasReady = true;
                  this.drawSpecularSweep();
                })
            }
          } else {
            Stack({ alignContent: Alignment.Center }) {
              Canvas(this.rimCanvasCtx)
                .width(this.resolvedMedalSize())
                .height(this.resolvedMedalSize())
                .hitTestBehavior(HitTestMode.None)
                .onReady(() => {
                  this.rimCanvasReady = true;
                  this.drawMetallicRimRelief();
                })

              MedalRawfileImage({
                assetName: this.backAsset,
                imgSize: Math.max(116, Math.round(this.resolvedMedalSize() * (236 / 240))),
                imgOpacity: 1.0,
                showSoftDropShadow: true
              })

              Canvas(this.backCanvasCtx)
                .width(this.resolvedMedalSize())
                .height(this.resolvedMedalSize())
                .hitTestBehavior(HitTestMode.None)
                .onReady(() => {
                  this.backCanvasReady = true;
                  this.drawEngravedOverlay();
                })

              Canvas(this.specCanvasCtx)
                .width(this.resolvedMedalSize())
                .height(this.resolvedMedalSize())
                .hitTestBehavior(HitTestMode.None)
                .onReady(() => {
                  this.specCanvasReady = true;
                  this.drawSpecularSweep();
                })
            }
            .scale({ x: -1, y: 1 })
          }
        }
        .width(this.resolvedMedalSize() + 4)
        .height(this.resolvedMedalSize() + 4)
        .scale({ x: this.entranceScale, y: this.entranceScale })
        .rotate({ x: 0, y: 1, z: 0, angle: this.rotY, perspective: 12 })
        .rotate({ x: 1, y: 0, z: 0, angle: this.rotX, perspective: 12 })
        .gesture(
          GestureGroup(
            GestureMode.Exclusive,
            PanGesture({ distance: 4 })
              .onActionStart(() => {
                this.isDragging = true;
                this.wakeInteraction();
              })
              .onActionUpdate((ev: GestureEvent) => {
                this.wakeInteraction();
                const rawYaw = ev.offsetX * 0.55;
                const yawLimit = 52;
                const clampedYaw = Math.abs(rawYaw) > 95
                  ? rawYaw
                  : yawLimit * Math.tanh(rawYaw / yawLimit);
                const rawPitch = -ev.offsetY * 0.25;
                const pitchLimit = 26;
                this.rotY = this.targetFaceAngle + clampedYaw;
                this.rotX = pitchLimit * Math.tanh(rawPitch / pitchLimit);
              })
              .onActionEnd((ev: GestureEvent) => {
                this.isDragging = false;
                this.wakeInteraction();
                // 滑动幅度较大时顺势翻面，否则阻尼回稳至当前面
                if (ev.offsetX > 110) {
                  this.targetFaceAngle += 180;
                } else if (ev.offsetX < -110) {
                  this.targetFaceAngle -= 180;
                }
                this.getUIContext().animateTo({ curve: curves.springMotion(0.46, 0.80) }, () => {
                  this.rotY = this.targetFaceAngle;
                  this.rotX = 0;
                });
              }),
            TapGesture({ count: 1 })
              .onAction(() => {
                this.flipSmoothly();
              })
          )
        )
      }
      .width(Math.round(this.resolvedMedalSize() * 1.24))
      .height(Math.round(this.resolvedMedalSize() * 1.12))

      Text(this.isShowingBack() ? '点击勋章翻回正面 · 拖动检视金属雕刻' : '点击勋章翻转背面 · 拖动检视金属质感')
        .fontSize(this.resolvedMedalSize() < 200 ? 11 : 12)
        .fontColor(mpSecondaryText(this.isDark))
        .textAlign(TextAlign.Center)
    }
    .alignItems(HorizontalAlign.Center)
  }
}

/** 仪表盘嵌入式自适应列社区勋章矩阵组件（对齐 iOS 氛围光晕、等级铭牌与佩戴印记）。 */
@Component
export struct NativeCommunityMedalsWidget {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @Prop githubLogin: string = 'MoviePilot';
  @Prop earnedCount: number = 0;
  @Prop totalCount: number = 7;
  @Prop wornMedalId: string = '';
  @Prop medals: MpCommunityMedal[] = [];
  onSelectMedal: (medal: MpCommunityMedal) => void = () => {};

  private columnsTemplate(): string {
    if (this.windowWidthVp >= 760) {
      const cols = this.medals.length >= 7 ? 7 : 6;
      const parts: string[] = [];
      for (let i = 0; i < cols; i++) { parts.push('1fr'); }
      return parts.join(' ');
    }
    if (this.windowWidthVp >= 580) {
      return '1fr 1fr 1fr 1fr 1fr';
    }
    return '1fr 1fr 1fr 1fr';
  }

  private medalAuraHex(medalId: string): string {
    return RustCoreBridge.computeMedalPalette(medalId).rim_hex;
  }

  private isTieredMedal(medalId: string): boolean {
    return medalId === 'code' || medalId === 'plugin';
  }

  build() {
    CinematicPanel({ panelPadding: 16 }) {
      Column({ space: 12 }) {
        Row() {
          Column({ space: 2 }) {
            Text('社区勋章')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(mpPrimaryText(this.isDark))
            Text(`@${this.githubLogin} · 已解锁 ${this.earnedCount}/${this.totalCount}`)
              .fontSize(11)
              .fontColor(mpSecondaryText(this.isDark))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          NativeAdaptiveBadge({ text: `${this.earnedCount}/${this.totalCount}`, tintHex: '#FFCC6B', filled: false })
        }
        .width('100%')

        Grid() {
          ForEach(this.medals, (medal: MpCommunityMedal) => {
            GridItem() {
              Column({ space: 5 }) {
                Stack({ alignContent: Alignment.Center }) {
                  if (medal.earned) {
                    Column()
                      .width(68)
                      .height(68)
                      .borderRadius(34)
                      .radialGradient({
                        center: ['50%', '50%'],
                        radius: 34,
                        colors: [[this.medalAuraHex(medal.id), 0.0], ['#00000000', 1.0]]
                      })
                      .opacity(this.isDark ? 0.26 : 0.18)
                  }
                  MedalRawfileImage({
                    assetName: medal.badgeAsset,
                    imgSize: 60,
                    imgOpacity: medal.earned ? 1.0 : 0.30,
                    showSoftDropShadow: medal.earned
                  })
                  if (medal.worn || (this.wornMedalId.length > 0 && this.wornMedalId === medal.id)) {
                    Stack() {
                      SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                        .fontSize(15)
                        .fontColor([this.accentHex])
                    }
                    .width(18)
                    .height(18)
                    .borderRadius(9)
                    .backgroundColor(this.isDark ? '#E6141922' : '#F2FFFFFF')
                    .position({ x: 46, y: 2 })
                  }
                }
                .width(68)
                .height(68)

                Text(medal.title)
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(medal.earned ? mpPrimaryText(this.isDark) : mpSecondaryText(this.isDark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })

                if (medal.earned) {
                  HarmonyMedalTierNameplate({
                    tier: medal.tier,
                    isTiered: this.isTieredMedal(medal.id),
                    compact: true
                  })
                }
              }
              .width('100%')
              .padding({ top: 4, bottom: 4 })
              .alignItems(HorizontalAlign.Center)
              .onClick(() => this.onSelectMedal(medal))
            }
          }, (medal: MpCommunityMedal) => `${medal.id}_${medal.tier}_${medal.earned}_${medal.worn}`)
        }
        .columnsTemplate(this.columnsTemplate())
        .columnsGap(8)
        .rowsGap(10)
        .width('100%')
      }
    }
  }
}
