import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { MoviePilotRepository } from '../api/MoviePilotRepository';

/** 按组件尺寸选择统一解码桶，限制单帧像素内存。 */
export function resolveBucketMaxPx(maxSidePx: number): number {
  if (maxSidePx <= 240) { return 256; }
  if (maxSidePx <= 680) { return 640; }
  return 1280;
}

/** 磁盘缓存条目的大小与修改时间，用于异步裁剪最久未使用的图片文件。 */
interface DiskCacheEntryStat {
  path: string;
  size: number;
  mtime: number;
}

/** 计算稳定 64 位 FNV-1a 十六进制摘要（双 32 位独立种子），用于磁盘缓存文件名。 */
function hashImageCacheKey(input: string): string {
  let h1: number = 0x811c9dc5;
  let h2: number = 0x01000193;
  for (let i = 0; i < input.length; i++) {
    const c = input.charCodeAt(i);
    h1 ^= c;
    h1 = Math.imul(h1, 0x01000193) >>> 0;
    h2 ^= (c + i) & 0xffff;
    h2 = Math.imul(h2, 0x85ebca6b) >>> 0;
  }
  return `${h1.toString(16).padStart(8, '0')}${h2.toString(16).padStart(8, '0')}_${input.length.toString(16)}`;
}

/** 根据组件尺寸与可选显式解码上限计算目标解码桶；百分比尺寸卡片默认使用 640px 避免 1280px 过解码。 */
export function resolveDesiredImageMaxPx(
  imgWidth: Length,
  imgHeight: Length,
  explicitMaxDecodePx: number = 0
): number {
  if (explicitMaxDecodePx > 0) {
    return resolveBucketMaxPx(explicitMaxDecodePx);
  }
  const widthNum = typeof imgWidth === 'number' ? imgWidth : 0;
  const heightNum = typeof imgHeight === 'number' ? imgHeight : 0;
  const maxVp = Math.max(widthNum, heightNum);
  if (maxVp <= 0) {
    return 640;
  }
  return maxVp <= 96 ? 240 : (maxVp <= 260 ? 640 : 1280);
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

/** 同源鉴权图片加载器：保留压缩动画、首帧降采样、请求合并、有界内存 LRU 与有界磁盘持久化缓存。 */
export class MpImageLoader {
  private static readonly MAX_ENTRIES: number = 280;
  private static readonly MAX_BYTES: number = 96 * 1024 * 1024;
  private static readonly MAX_RESPONSE_BYTES: number = 8 * 1024 * 1024;
  private static readonly MAX_CONCURRENT_LOADS: number = 10;
  private static readonly MAX_DISK_BYTES: number = 128 * 1024 * 1024;
  private static readonly MAX_DISK_FILES: number = 500;
  private static readonly DISK_PRUNE_INTERVAL: number = 24;
  private static activeLoads: number = 0;
  private static generation: number = 0;
  private static cacheBytes: number = 0;
  private static diskCacheDir: string = '';
  private static diskWriteCount: number = 0;
  private static diskPruneScheduled: boolean = false;
  private static waitQueue: Array<() => void> = [];
  private static cache: Map<string, MpImageResource> = new Map<string, MpImageResource>();
  private static inflight: Map<string, Promise<MpImageResource | null>> = new Map<string, Promise<MpImageResource | null>>();

  /** 在 Ability 启动阶段注册应用缓存目录，启用有界持久化图片磁盘缓存（未初始化时安全降级为纯内存）。 */
  static configureDiskCache(baseCacheDir: string): void {
    const clean = (baseCacheDir ?? '').trim().replace(/\/+$/, '');
    if (clean.length === 0) {
      MpImageLoader.diskCacheDir = '';
      return;
    }
    const target = `${clean}/mp_image_cache`;
    try {
      if (!fileIo.accessSync(target)) {
        fileIo.mkdirSync(target, true);
      }
      MpImageLoader.diskCacheDir = target;
    } catch {
      MpImageLoader.diskCacheDir = '';
    }
  }

  /** 读取当前已配置的磁盘缓存目录，供诊断与测试校验。 */
  static getDiskCacheDir(): string {
    return MpImageLoader.diskCacheDir;
  }

  /** 从沙盒磁盘缓存读取原始图片字节；缺失、损坏或超限时安全返回空。 */
  private static readFromDisk(diskKey: string): ArrayBuffer | null {
    const dir = MpImageLoader.diskCacheDir;
    if (dir.length === 0) { return null; }
    const filePath = `${dir}/${hashImageCacheKey(diskKey)}.img`;
    let file: fileIo.File | null = null;
    try {
      const st = fileIo.statSync(filePath);
      if (!st || st.size <= 0 || st.size > MpImageLoader.MAX_RESPONSE_BYTES) {
        return null;
      }
      file = fileIo.openSync(filePath, fileIo.OpenMode.READ_ONLY);
      const buf = new ArrayBuffer(st.size);
      const readLen = fileIo.readSync(file.fd, buf);
      if (readLen === st.size) {
        return buf;
      }
      return null;
    } catch {
      return null;
    } finally {
      if (file) {
        try { fileIo.closeSync(file.fd); } catch { /* ignore */ }
      }
    }
  }

  /** 将下载成功的图片字节原子写入磁盘缓存，并按周期异步裁剪超限文件。 */
  private static writeToDisk(diskKey: string, bytes: ArrayBuffer): void {
    const dir = MpImageLoader.diskCacheDir;
    if (dir.length === 0 || bytes.byteLength <= 0 || bytes.byteLength > MpImageLoader.MAX_RESPONSE_BYTES) {
      return;
    }
    const hash = hashImageCacheKey(diskKey);
    const finalPath = `${dir}/${hash}.img`;
    const tmpPath = `${dir}/${hash}.tmp`;
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(tmpPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
      fileIo.writeSync(file.fd, bytes);
      fileIo.closeSync(file.fd);
      file = null;
      fileIo.renameSync(tmpPath, finalPath);
      MpImageLoader.diskWriteCount += 1;
      if (MpImageLoader.diskWriteCount % MpImageLoader.DISK_PRUNE_INTERVAL === 0) {
        MpImageLoader.scheduleDiskPrune();
      }
    } catch {
      if (file) {
        try { fileIo.closeSync(file.fd); } catch { /* ignore */ }
      }
      try { fileIo.unlinkSync(tmpPath); } catch { /* ignore */ }
    }
  }

  /** 轻量异步裁剪磁盘缓存，保持文件数与总字节数在上限以内。 */
  private static scheduleDiskPrune(): void {
    if (MpImageLoader.diskPruneScheduled || MpImageLoader.diskCacheDir.length === 0) {
      return;
    }
    MpImageLoader.diskPruneScheduled = true;
    Promise.resolve().then(() => {
      try {
        MpImageLoader.pruneDiskCacheNow();
      } finally {
        MpImageLoader.diskPruneScheduled = false;
      }
    }).catch(() => {
      MpImageLoader.diskPruneScheduled = false;
    });
  }

  /** 按最久修改时间优先淘汰磁盘缓存，将容量收敛至上限的 80%。 */
  static pruneDiskCacheNow(): void {
    const dir = MpImageLoader.diskCacheDir;
    if (dir.length === 0) { return; }
    try {
      const names = fileIo.listFileSync(dir);
      const stats: DiskCacheEntryStat[] = [];
      let totalBytes = 0;
      for (let i = 0; i < names.length; i++) {
        const name = names[i];
        const fullPath = `${dir}/${name}`;
        if (name.endsWith('.tmp')) {
          try { fileIo.unlinkSync(fullPath); } catch { /* ignore */ }
          continue;
        }
        try {
          const st = fileIo.statSync(fullPath);
          const sz = Number(st.size) || 0;
          const mt = Number(st.mtime) || 0;
          totalBytes += sz;
          stats.push({ path: fullPath, size: sz, mtime: mt });
        } catch {
          // ignore racing entry
        }
      }
      if (stats.length <= MpImageLoader.MAX_DISK_FILES && totalBytes <= MpImageLoader.MAX_DISK_BYTES) {
        return;
      }
      stats.sort((a: DiskCacheEntryStat, b: DiskCacheEntryStat) => a.mtime - b.mtime);
      const targetFiles = Math.floor(MpImageLoader.MAX_DISK_FILES * 0.8);
      const targetBytes = Math.floor(MpImageLoader.MAX_DISK_BYTES * 0.8);
      let remainingFiles = stats.length;
      for (let i = 0; i < stats.length; i++) {
        if (remainingFiles <= targetFiles && totalBytes <= targetBytes) {
          break;
        }
        try { fileIo.unlinkSync(stats[i].path); } catch { /* ignore */ }
        totalBytes = Math.max(0, totalBytes - stats[i].size);
        remainingFiles -= 1;
      }
    } catch {
      // ignore disk prune error
    }
  }

  /** 清空磁盘缓存目录中全部已缓存图片文件，供注销与手动清缓存调用。 */
  private static clearDiskCacheFiles(): void {
    const dir = MpImageLoader.diskCacheDir;
    if (dir.length === 0) { return; }
    try {
      const names = fileIo.listFileSync(dir);
      for (let i = 0; i < names.length; i++) {
        try { fileIo.unlinkSync(`${dir}/${names[i]}`); } catch { /* ignore */ }
      }
    } catch {
      // ignore disk clear error
    }
  }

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

  /** 清空内存与磁盘缓存引用并作废旧会话的在途响应，正在显示的首帧由组件生命周期释放。 */
  static clearCache(): void {
    MpImageLoader.generation += 1;
    MpImageLoader.cache.forEach((resource: MpImageResource) => { resource.release(); });
    MpImageLoader.cache.clear();
    MpImageLoader.cacheBytes = 0;
    MpImageLoader.inflight.clear();
    MpImageLoader.clearDiskCacheFiles();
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

  /** 先等待图片上下文再占用并发槽，优先命中本地磁盘缓存；仅解码首帧并跳过 JPEG 动画帧数探测。 */
  private static async fetchAndDecode(url: string, cacheKey: string, maxSidePx: number,
    generation: number): Promise<MpImageResource | null> {
    const isDataUri = url.startsWith('data:image/');
    let repo: MoviePilotRepository | null = null;
    if (!isDataUri) {
      repo = MoviePilotRepository.shared();
      await repo.ensureImageContextReady();
      if (generation !== MpImageLoader.generation) { return null; }
    }
    await MpImageLoader.acquireSlot();
    let source: image.ImageSource | null = null;
    try {
      if (generation !== MpImageLoader.generation) { return null; }
      let bytes: ArrayBuffer | null = null;
      if (isDataUri) {
        const comma = url.indexOf(',');
        if (comma < 0 || !url.substring(0, comma).includes(';base64') ||
          url.length > MpImageLoader.MAX_RESPONSE_BYTES * 4 / 3 + 128) { return null; }
        bytes = new util.Base64Helper().decodeSync(url.substring(comma + 1)).buffer as ArrayBuffer;
      } else if (repo) {
        const effectiveUrl = repo.upgradeImageUrlForCurrentConfig(url);
        const diskKey = `${repo.baseUrl}|${effectiveUrl}`;
        bytes = MpImageLoader.readFromDisk(diskKey);
        if (!bytes || bytes.byteLength === 0) {
          const sameOrigin = repo.transport.isSameOriginUrl(effectiveUrl);
          const fallbackUrl = !sameOrigin ? repo.buildBackendProxyFallbackUrl(effectiveUrl) : '';
          const hasProxyFallback = fallbackUrl.length > 0;
          if (!sameOrigin && hasProxyFallback && repo.transport.isDirectImageHostBlocked(effectiveUrl)) {
            bytes = await repo.transport.fetchBinary(fallbackUrl, repo.token);
          } else {
            bytes = await repo.transport.fetchBinary(effectiveUrl, repo.token, hasProxyFallback);
            if ((!bytes || bytes.byteLength === 0) && hasProxyFallback) {
              bytes = await repo.transport.fetchBinary(fallbackUrl, repo.token);
            }
          }
          if (bytes && bytes.byteLength > 0 && bytes.byteLength <= MpImageLoader.MAX_RESPONSE_BYTES &&
            generation === MpImageLoader.generation) {
            MpImageLoader.writeToDisk(diskKey, bytes);
          }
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
      const mime = (info.mimeType ?? '').toLowerCase();
      if (mime !== 'image/jpeg' && mime !== 'image/jpg' &&
        (mime === '' || mime === 'image/gif' || mime === 'image/png' || mime === 'image/webp')) {
        try {
          const count = await source.getFrameCount();
          if (count > 1 && count <= 500 &&
            ['image/gif', 'image/png', 'image/webp'].includes(mime)) {
            animationSource = `data:${info.mimeType};base64,${new util.Base64Helper().encodeToStringSync(new Uint8Array(bytes))}`;
          }
        } catch { /* 旧系统无动画元数据时保留首帧。 */ }
      }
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
  @Prop maxDecodePx: number = 0;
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

  /** 根据头像、卡片与海报尺寸选择解码桶；百分比尺寸卡片默认 640px，全屏横幅显式传入 `maxDecodePx: 1280`。 */
  private desiredMaxPx(): number {
    return resolveDesiredImageMaxPx(this.imgWidth, this.imgHeight, this.maxDecodePx);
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
