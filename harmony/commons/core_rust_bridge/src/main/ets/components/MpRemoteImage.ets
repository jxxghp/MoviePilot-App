import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { MoviePilotRepository } from '../api/MoviePilotRepository';

/** 按组件尺寸选择统一解码桶，限制单帧像素内存。 */
function resolveBucketMaxPx(maxSidePx: number): number {
  if (maxSidePx <= 240) { return 256; }
  if (maxSidePx <= 680) { return 640; }
  return 1280;
}

/** 缓存持有首帧及压缩动画源；引用计数防止 LRU 淘汰时释放仍在显示的 PixelMap。 */
class MpImageResource {
  readonly firstFrame: image.PixelMap;
  readonly animationSource: string;
  readonly width: number;
  readonly height: number;
  readonly cost: number;
  private references: number = 1;

  /** 新资源的初始引用归缓存所有，组件显示时额外持有。 */
  constructor(firstFrame: image.PixelMap, animationSource: string, width: number, height: number) {
    this.firstFrame = firstFrame;
    this.animationSource = animationSource;
    this.width = width;
    this.height = height;
    this.cost = width * height * 4 + animationSource.length * 2;
  }

  /** 获取显示引用；已经释放的资源不可复活。 */
  retain(): boolean {
    if (this.references <= 0) { return false; }
    this.references += 1;
    return true;
  }

  /** 缓存与全部组件均不再使用时释放原生像素缓冲。 */
  release(): void {
    this.references -= 1;
    if (this.references === 0) {
      try { this.firstFrame.release(); } catch { /* 已失效的原生资源无需重试。 */ }
    }
  }
}

/** 同源鉴权图片加载器：保留压缩动画、首帧降采样、请求合并与有界 LRU 缓存。 */
export class MpImageLoader {
  private static readonly MAX_ENTRIES: number = 240;
  private static readonly MAX_BYTES: number = 64 * 1024 * 1024;
  private static readonly MAX_RESPONSE_BYTES: number = 8 * 1024 * 1024;
  private static readonly MAX_CONCURRENT_LOADS: number = 10;
  private static activeLoads: number = 0;
  private static generation: number = 0;
  private static cacheBytes: number = 0;
  private static waitQueue: Array<() => void> = [];
  private static cache: Map<string, MpImageResource> = new Map<string, MpImageResource>();
  private static inflight: Map<string, Promise<MpImageResource | null>> = new Map<string, Promise<MpImageResource | null>>();

  /** 限制同时进行的网络请求与首帧解码。 */
  private static async acquireSlot(): Promise<void> {
    if (MpImageLoader.activeLoads < MpImageLoader.MAX_CONCURRENT_LOADS) {
      MpImageLoader.activeLoads += 1;
      return;
    }
    await new Promise<void>((resolve: () => void) => { MpImageLoader.waitQueue.push(resolve); });
  }

  /** 将并发槽移交等待者，避免列表图片同时展开。 */
  private static releaseSlot(): void {
    const next = MpImageLoader.waitQueue.shift();
    if (next) { next(); } else { MpImageLoader.activeLoads = Math.max(0, MpImageLoader.activeLoads - 1); }
  }

  /** 缓存键按实例与尺寸隔离，会话切换再通过 generation 作废旧请求。 */
  private static makeKey(url: string, maxSidePx: number): string {
    return `${MoviePilotRepository.shared().baseUrl}|${url.trim()}@${resolveBucketMaxPx(maxSidePx)}`;
  }

  /** 命中后移动到 LRU 队尾，组件取得资源后需单独 retain。 */
  static getCached(url: string, maxSidePx: number = 640): MpImageResource | null {
    const key = MpImageLoader.makeKey(url, maxSidePx);
    const hit = MpImageLoader.cache.get(key);
    if (hit) {
      MpImageLoader.cache.delete(key);
      MpImageLoader.cache.set(key, hit);
      return hit;
    }
    return null;
  }

  /** 清空缓存引用并作废旧会话的在途响应，正在显示的首帧由组件生命周期释放。 */
  static clearCache(): void {
    MpImageLoader.generation += 1;
    MpImageLoader.cache.forEach((resource: MpImageResource) => { resource.release(); });
    MpImageLoader.cache.clear();
    MpImageLoader.cacheBytes = 0;
    MpImageLoader.inflight.clear();
  }

  /** 合并同一个图片尺寸桶的请求，缓存命中和页面返回均不再访问网络。 */
  static async load(url: string, maxSidePx: number = 640): Promise<MpImageResource | null> {
    const clean = url.trim();
    if (!clean) { return null; }
    const bucketPx = resolveBucketMaxPx(maxSidePx);
    const cacheKey = MpImageLoader.makeKey(clean, bucketPx);
    const cached = MpImageLoader.getCached(clean, bucketPx);
    if (cached) { return cached; }
    const pending = MpImageLoader.inflight.get(cacheKey);
    if (pending) { return pending; }
    const task = MpImageLoader.fetchAndDecode(clean, cacheKey, bucketPx, MpImageLoader.generation);
    MpImageLoader.inflight.set(cacheKey, task);
    try {
      return await task;
    } finally {
      if (MpImageLoader.inflight.get(cacheKey) === task) { MpImageLoader.inflight.delete(cacheKey); }
    }
  }

  /** 仅解码首帧，压缩动画交由系统 Image 逐帧播放；不支持的动画保持首帧。 */
  private static async fetchAndDecode(url: string, cacheKey: string, maxSidePx: number,
    generation: number): Promise<MpImageResource | null> {
    await MpImageLoader.acquireSlot();
    let source: image.ImageSource | null = null;
    try {
      if (generation !== MpImageLoader.generation) { return null; }
      let bytes: ArrayBuffer | null = null;
      if (url.startsWith('data:image/')) {
        const comma = url.indexOf(',');
        if (comma < 0 || !url.substring(0, comma).includes(';base64') ||
          url.length > MpImageLoader.MAX_RESPONSE_BYTES * 4 / 3 + 128) { return null; }
        bytes = new util.Base64Helper().decodeSync(url.substring(comma + 1)).buffer as ArrayBuffer;
      } else {
        const repo = MoviePilotRepository.shared();
        await repo.ensureImageContextReady();
        if (generation !== MpImageLoader.generation) { return null; }
        const effectiveUrl = repo.upgradeImageUrlForCurrentConfig(url);
        bytes = await repo.transport.fetchBinary(effectiveUrl, repo.token);
        if ((!bytes || bytes.byteLength === 0) && !repo.transport.isSameOriginUrl(effectiveUrl)) {
          const fallbackUrl = repo.buildBackendProxyFallbackUrl(effectiveUrl);
          if (fallbackUrl.length > 0) { bytes = await repo.transport.fetchBinary(fallbackUrl, repo.token); }
        }
      }
      if (!bytes || bytes.byteLength === 0 || bytes.byteLength > MpImageLoader.MAX_RESPONSE_BYTES ||
        generation !== MpImageLoader.generation) { return null; }
      source = image.createImageSource(bytes);
      const info = await source.getImageInfo();
      const scale = Math.min(1, maxSidePx / Math.max(info.size.width, info.size.height, 1));
      const width = Math.max(1, Math.round(info.size.width * scale));
      const height = Math.max(1, Math.round(info.size.height * scale));
      let animationSource = '';
      try {
        const count = await source.getFrameCount();
        if (count > 1 && count <= 500 &&
          ['image/gif', 'image/png', 'image/webp'].includes(info.mimeType)) {
          animationSource = `data:${info.mimeType};base64,${new util.Base64Helper().encodeToStringSync(new Uint8Array(bytes))}`;
        }
      } catch { /* 旧系统无动画元数据时保留首帧。 */ }
      const pm = await source.createPixelMap({ desiredSize: { width: width, height: height } });
      const resource = new MpImageResource(pm, animationSource, width, height);
      if (generation !== MpImageLoader.generation) { resource.release(); return null; }
      while (MpImageLoader.cache.size > 0 && (MpImageLoader.cache.size >= MpImageLoader.MAX_ENTRIES ||
        MpImageLoader.cacheBytes + resource.cost > MpImageLoader.MAX_BYTES)) {
        const oldestKey = MpImageLoader.cache.keys().next().value as string;
        const evicted = MpImageLoader.cache.get(oldestKey);
        MpImageLoader.cache.delete(oldestKey);
        if (evicted) { MpImageLoader.cacheBytes -= evicted.cost; evicted.release(); }
      }
      MpImageLoader.cache.set(cacheKey, resource);
      MpImageLoader.cacheBytes += resource.cost;
      return resource;
    } catch {
      return null;
    } finally {
      if (source) { try { source.release(); } catch { /* 解码失败也释放帧源。 */ } }
      MpImageLoader.releaseSlot();
    }
  }
}

/** 统一远程/内联图片：立即显示首帧，可见后让系统逐帧播放，离屏后释放播放器。 */
@Component
export struct MpRemoteImage {
  @Prop @Watch('onSrcChanged') src: string = '';
  @Prop imgWidth: Length = '100%';
  @Prop imgHeight: Length = '100%';
  @Prop imgAspectRatio: number = 0;
  @Prop imgRadius: number = 0;
  @Prop fit: ImageFit = ImageFit.Cover;
  @Prop placeholderColor: ResourceColor = '#1C2230';
  @BuilderParam placeholder: () => void = this.defaultPlaceholder;
  onPixelMapReady?: (pixelMap: image.PixelMap | null, src: string) => void;
  @State private pixelMap: image.PixelMap | null = null;
  @State private animationSource: string = '';
  @State private visible: boolean = false;
  @State private animationFailed: boolean = false;
  private resource: MpImageResource | null = null;
  private loadGeneration: number = 0;

  /** 默认占位沿用容器背景，插件图标可注入现有品牌回退。 */
  @Builder
  private defaultPlaceholder() { Column() }

  /** 组件进入页面后加载缓存首帧。 */
  aboutToAppear(): void { this.syncLoad(); }

  /** 组件退出后释放显示引用，使 LRU 淘汰能及时回收原生内存。 */
  aboutToDisappear(): void { this.loadGeneration += 1; this.setResource(null); }

  /** 列表复用时作废旧图片响应。 */
  onSrcChanged(): void { this.syncLoad(); }

  /** 根据头像、卡片与海报尺寸选择解码桶。 */
  private desiredMaxPx(): number {
    const maxVp = Math.max(typeof this.imgWidth === 'number' ? this.imgWidth : 0,
      typeof this.imgHeight === 'number' ? this.imgHeight : 0);
    return maxVp > 0 && maxVp <= 96 ? 240 : (maxVp > 0 && maxVp <= 260 ? 640 : 1280);
  }

  /** 先获取新资源引用再释放旧资源，避免同一张图重绑定时提前回收。 */
  private setResource(resource: MpImageResource | null): void {
    const next = resource && resource.retain() ? resource : null;
    if (this.resource) { this.resource.release(); }
    this.resource = next;
    this.pixelMap = next ? next.firstFrame : null;
    this.animationSource = next ? next.animationSource : '';
    this.animationFailed = false;
    if (this.onPixelMapReady) {
      this.onPixelMapReady(this.pixelMap, (this.src ?? '').trim());
    }
  }

  /** 内存命中同步显示，异步完成后校验组件代次，避免离开页面或切图后串图。 */
  private syncLoad(): void {
    const generation = ++this.loadGeneration;
    const target = (this.src ?? '').trim();
    this.setResource(null);
    if (!target) { return; }
    const maxPx = this.desiredMaxPx();
    const hit = MpImageLoader.getCached(target, maxPx);
    if (hit) { this.setResource(hit); return; }
    MpImageLoader.load(target, maxPx).then((resource: MpImageResource | null) => {
      if (this.loadGeneration === generation) { this.setResource(resource); }
    }).catch(() => {});
  }

  /** 使用本地压缩源播放，绝不把带鉴权的网络 URL 交给系统 Image 重发请求。 */
  build() {
    Stack() {
      if (this.pixelMap) {
        Image(this.visible && !this.animationFailed && this.animationSource.length > 0 ?
          this.animationSource : this.pixelMap)
          .alt(this.pixelMap)
          .sourceSize({ width: this.resource ? this.resource.width : 640,
            height: this.resource ? this.resource.height : 640 })
          .width('100%')
          .height('100%')
          .objectFit(this.fit)
          .onError(() => { this.animationFailed = true; })
      } else {
        this.placeholder()
      }
    }
    .width(this.imgWidth)
    .height(this.imgAspectRatio > 0 ? undefined : this.imgHeight)
    .aspectRatio(this.imgAspectRatio > 0 ? this.imgAspectRatio : undefined)
    .borderRadius(this.imgRadius)
    .clip(true)
    .backgroundColor(this.fit === ImageFit.Contain ? Color.Transparent : this.placeholderColor)
    .onVisibleAreaChange([0.0], (visible: boolean, ratio: number) => { this.visible = visible && ratio > 0; })
  }
}
