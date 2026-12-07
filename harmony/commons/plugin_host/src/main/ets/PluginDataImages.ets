/** 插件图片的原生尺寸与裁剪规格；展示层不附加文字按钮的留白。 */
export interface PluginDataImage {
  src: string;
  alt: string;
  width?: number;
  height: number;
  radius: number;
  cover: boolean;
  centered: boolean;
}

/** 只读取 JSON 对象，拒绝数组和空值。 */
function imageObject(value: Object | null | undefined): Record<string, Object> | null {
  return value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object> : null;
}

/** 读取图片属性的字符串形式，避免把 null 当成有效地址。 */
function imageString(obj: Record<string, Object> | null, key: string): string {
  const value = obj ? obj[key] : undefined;
  return value === null || value === undefined ? '' : String(value);
}

/** 图片别名与组件名统一，供提取器和回归测试共用。 */
export function pluginDataComponent(node: Record<string, Object>): string {
  return imageString(node, 'component').toLowerCase().replace(/-/g, '');
}

/** 优先读取标准 content，兼容 children 而不重复渲染两份子树。 */
export function pluginDataChildren(node: Record<string, Object>): Object[] {
  const children = Array.isArray(node['content']) ? node['content'] : node['children'];
  return Array.isArray(children) ? children as Object[] : [];
}

/** 聚合文字前判断子树是否含图片，不受服务器地址是否已经加载影响。 */
export function hasPluginDataImages(node: Record<string, Object>): boolean {
  const component = pluginDataComponent(node);
  if (['style', 'script', 'link', 'meta'].includes(component)) { return false; }
  const props = imageObject(node['props']);
  if (['vimg', 'img', 'vcarouselitem'].includes(component)
    && (imageString(props, 'src') || imageString(props, 'lazy-src')).length > 0) { return true; }
  return pluginDataChildren(node).some((element: Object): boolean => {
    const child = imageObject(element);
    return child !== null && hasPluginDataImages(child);
  });
}

/** 读取有限正尺寸，仅接受数值或 px，百分比由原生父容器布局处理。 */
function imageDimension(raw: string): number | undefined {
  if (!/^\s*\d+(?:\.\d+)?(?:px)?\s*$/i.test(raw)) { return undefined; }
  const value = Number(raw.trim().replace(/px$/i, ''));
  return Number.isFinite(value) && value > 0 ? Math.min(value, 4096) : undefined;
}

/** 获取一项内联样式，不对脚本、CSS URL 或表达式求值。 */
function imageStyle(props: Record<string, Object> | null, key: string): string {
  const entries = imageString(props, 'style').split(';');
  for (let i = 0; i < entries.length; i++) {
    const split = entries[i].indexOf(':');
    if (split >= 0 && entries[i].slice(0, split).trim().toLowerCase() === key) {
      return entries[i].slice(split + 1).trim();
    }
  }
  return '';
}

/** 容器的居中意图沿递归展示块下传，避免图片按钮丢失父 div 的布局。 */
export function pluginDataCentersContent(node: Record<string, Object>): boolean {
  const props = imageObject(node['props']);
  const classes = imageString(props, 'class').split(/\s+/);
  return classes.includes('justify-center') || classes.includes('text-center')
    || imageStyle(props, 'text-align') === 'center'
    || (['flex', 'inline-flex'].includes(imageStyle(props, 'display')) && imageStyle(props, 'justify-content') === 'center');
}

/** 保留既有同源相对资源，同时拒绝危险协议、控制字符、URL 凭据及协议相对地址。 */
export function resolvePluginDataImageSource(raw: string, serverUrl: string): string {
  const source = raw.trim();
  if (!source || /[\x00-\x1F\x7F]/.test(source) || source.startsWith('//') || source.includes('\\')) { return ''; }
  if (/^data:image\/[a-z0-9.+-]+;base64,[a-z0-9+/=\s]+$/i.test(source)) { return source; }
  if (/^https?:\/\/[^/?#@]+(?:[/?#]|$)/i.test(source)) { return source; }
  if (/^[a-z][a-z0-9+.-]*:/i.test(source) || source.includes('..')) { return ''; }
  const base = serverUrl.replace(/\/+$/, '');
  return /^https?:\/\/[^/?#@]+(?:\/|$)/i.test(base) ? `${base}/${source.replace(/^\//, '')}` : '';
}

/** 递归提取图片，轮播高度下传到实际图片，保留图片自身尺寸、比例、圆角和居中。 */
export function collectPluginDataImages(
  node: Record<string, Object>, serverUrl: string, inheritedHeight?: number, inheritedCenter: boolean = false
): PluginDataImage[] {
  const component = pluginDataComponent(node);
  if (['style', 'script', 'link', 'meta'].includes(component)) { return []; }
  const props = imageObject(node['props']);
  const dimension = (key: string): number | undefined => imageDimension(imageString(props, key))
    ?? imageDimension(imageStyle(props, key));
  const centered = inheritedCenter || pluginDataCentersContent(node);
  const height = dimension('height');
  const ratioRaw = imageString(props, 'aspect-ratio') || imageString(props, 'aspectRatio') || imageStyle(props, 'aspect-ratio');
  const ratioParts = ratioRaw.split('/').map((part: string) => Number(part.trim()));
  const ratio = ratioParts.length === 2 ? ratioParts[0] / ratioParts[1] : Number(ratioRaw);
  if (['vimg', 'img', 'vcarouselitem'].includes(component)) {
    const src = resolvePluginDataImageSource(imageString(props, 'src') || imageString(props, 'lazy-src'), serverUrl);
    if (src.length > 0) {
      const rawWidth = dimension('width');
      const maxWidth = dimension('max-width');
      const width = rawWidth === undefined ? maxWidth : Math.min(rawWidth, maxWidth ?? rawWidth);
      const ratioHeight = Number.isFinite(ratio) && ratio > 0 ? (width ?? 280) / ratio : undefined;
      const effectiveHeight = height ?? ratioHeight ?? inheritedHeight ?? 170;
      const rounded = imageString(props, 'rounded');
      const radius = rounded === 'false' || rounded === '0' || imageStyle(props, 'border-radius') === '0' || imageStyle(props, 'border-radius') === '0px' ? 0
        : imageDimension(rounded) ?? imageDimension(imageStyle(props, 'border-radius')) ?? 12;
      return [{ src: src, alt: imageString(props, 'alt'), width: width,
        height: Math.min(effectiveHeight, dimension('max-height') ?? effectiveHeight, 4096), radius: radius,
        cover: imageString(props, 'cover') === 'true', centered: centered }];
    }
  }
  const nextHeight = component === 'vcarousel' ? height ?? 170
    : component === 'vcarouselitem' ? height ?? (ratioRaw ? undefined : inheritedHeight) : inheritedHeight;
  const images: PluginDataImage[] = [];
  const children = pluginDataChildren(node);
  for (let i = 0; i < children.length; i++) {
    const child = imageObject(children[i]);
    if (child) { images.push(...collectPluginDataImages(child, serverUrl, nextHeight, centered)); }
  }
  return images;
}
