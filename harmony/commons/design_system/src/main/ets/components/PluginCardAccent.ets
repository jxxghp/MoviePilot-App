/**
 * 插件卡片图标提取并归一化后的 sRGB 强调色（与 Web / iOS / Android 共用同一套 OKLCH 归一化规格）。
 */
export interface PluginCardAccentRgb {
  r: number;
  g: number;
  b: number;
  hex: string;
}

interface OklabColor {
  lightness: number;
  a: number;
  b: number;
}

interface OklchColor {
  lightness: number;
  chroma: number;
  hue: number;
}

class ColorBucket {
  count: number = 0;
  sumR: number = 0;
  sumG: number = 0;
  sumB: number = 0;
}

/**
 * 对齐 Web `extractDominantColor`（`selectVibrantSwatch`）与 `normalizePluginAccentColor`（OKLCH 归一化）的纯 ArkTS 算法。
 */
export class PluginCardAccentColor {
  private static readonly PALETTE_SWATCH_COUNT: number = 6;
  private static readonly NEAR_WHITE_CHANNEL_THRESHOLD: number = 238;
  private static readonly NEAR_BLACK_CHANNEL_THRESHOLD: number = 18;
  private static readonly MIN_BRAND_CHROMA: number = 0.08;
  private static readonly MIN_BRAND_SATURATION: number = 0.14;

  private static readonly PLUGIN_ACCENT_MIN_LIGHTNESS: number = 0.48;
  private static readonly PLUGIN_ACCENT_MAX_LIGHTNESS: number = 0.76;
  private static readonly PLUGIN_ACCENT_MAX_CHROMA: number = 0.18;
  private static readonly NEUTRAL_CHROMA_THRESHOLD: number = 0.02;
  private static readonly GAMUT_SEARCH_ITERATIONS: number = 24;
  private static readonly MIN_ALPHA_THRESHOLD: number = 128;

  private static readonly FORMAT_ARGB_8888: number = 1;
  private static readonly FORMAT_RGB_565: number = 2;
  private static readonly FORMAT_RGBA_8888: number = 3;
  private static readonly FORMAT_BGRA_8888: number = 4;

  /** 将 RGB 三通道组装为带 `#rrggbb` 的结构化色值。 */
  static makeRgb(r: number, g: number, b: number): PluginCardAccentRgb {
    const cr = Math.min(255, Math.max(0, Math.round(r)));
    const cg = Math.min(255, Math.max(0, Math.round(g)));
    const cb = Math.min(255, Math.max(0, Math.round(b)));
    return {
      r: cr,
      g: cg,
      b: cb,
      hex: `#${PluginCardAccentColor.byteHex(cr)}${PluginCardAccentColor.byteHex(cg)}${PluginCardAccentColor.byteHex(cb)}`
    };
  }

  /** 解析六位十六进制色值（兼容有无 `#` 前缀）。 */
  static parseHex(color: string): PluginCardAccentRgb | null {
    const trimmed = color.trim();
    const raw = trimmed.startsWith('#') ? trimmed.substring(1) : trimmed;
    if (raw.length !== 6 || !/^[0-9a-fA-F]{6}$/.test(raw)) {
      return null;
    }
    const r = Number.parseInt(raw.substring(0, 2), 16);
    const g = Number.parseInt(raw.substring(2, 4), 16);
    const b = Number.parseInt(raw.substring(4, 6), 16);
    return PluginCardAccentColor.makeRgb(r, g, b);
  }

  /** 解析十六进制色值并执行插件卡 OKLCH 可读性归一化。 */
  static normalizeHex(color: string): PluginCardAccentRgb | null {
    const parsed = PluginCardAccentColor.parseHex(color);
    if (!parsed) {
      return null;
    }
    return PluginCardAccentColor.normalize(parsed);
  }

  /** 为 `#RRGGBB` 附加浮点不透明度，返回 ArkUI 支持的 `#AARRGGBB`。 */
  static hexWithAlpha(hex: string, alphaFraction: number): string {
    const parsed = PluginCardAccentColor.parseHex(hex);
    if (!parsed) {
      return '#00000000';
    }
    const alphaByte = Math.min(255, Math.max(0, Math.round(alphaFraction * 255)));
    return `#${PluginCardAccentColor.byteHex(alphaByte)}${parsed.hex.substring(1)}`;
  }

  /**
   * 从候选调色板中筛选高饱和度品牌色，排除近白圆底、近黑背景与抗锯齿中性灰边。
   * 若全部色板均为中性灰或极端明度，则返回 `null` 交由主色回退处理。
   */
  static selectVibrantSwatch(palette: PluginCardAccentRgb[]): PluginCardAccentRgb | null {
    let bestSwatch: PluginCardAccentRgb | null = null;
    let bestScore = -1;

    for (let index = 0; index < palette.length; index += 1) {
      const swatch = palette[index];
      const r = swatch.r;
      const g = swatch.g;
      const b = swatch.b;
      if (
        r > PluginCardAccentColor.NEAR_WHITE_CHANNEL_THRESHOLD &&
        g > PluginCardAccentColor.NEAR_WHITE_CHANNEL_THRESHOLD &&
        b > PluginCardAccentColor.NEAR_WHITE_CHANNEL_THRESHOLD
      ) {
        continue;
      }
      if (
        r < PluginCardAccentColor.NEAR_BLACK_CHANNEL_THRESHOLD &&
        g < PluginCardAccentColor.NEAR_BLACK_CHANNEL_THRESHOLD &&
        b < PluginCardAccentColor.NEAR_BLACK_CHANNEL_THRESHOLD
      ) {
        continue;
      }

      const maxChannel = Math.max(r, g, b) / 255;
      const minChannel = Math.min(r, g, b) / 255;
      const chroma = maxChannel - minChannel;
      const saturation = maxChannel === 0 ? 0 : chroma / maxChannel;
      if (
        chroma < PluginCardAccentColor.MIN_BRAND_CHROMA &&
        saturation < PluginCardAccentColor.MIN_BRAND_SATURATION
      ) {
        continue;
      }

      const prominenceWeight = Math.max(0.55, 1 - index * 0.06);
      const score = (chroma * 0.68 + saturation * 0.32) * prominenceWeight;
      if (score > bestScore) {
        bestScore = score;
        bestSwatch = swatch;
      }
    }

    return bestSwatch;
  }

  /** 将插件图标主色在 OKLCH 空间归一化到可读亮度与色度范围内，同时保持品牌色相与中性色属性。 */
  static normalize(color: PluginCardAccentRgb): PluginCardAccentRgb {
    const source = PluginCardAccentColor.oklabToOklch(
      PluginCardAccentColor.srgbToOklab(color.r / 255, color.g / 255, color.b / 255)
    );
    const chroma = source.chroma < PluginCardAccentColor.NEUTRAL_CHROMA_THRESHOLD
      ? source.chroma
      : Math.min(source.chroma, PluginCardAccentColor.PLUGIN_ACCENT_MAX_CHROMA);
    const mapped = PluginCardAccentColor.mapChromaToSrgb({
      lightness: PluginCardAccentColor.clamp(
        source.lightness,
        PluginCardAccentColor.PLUGIN_ACCENT_MIN_LIGHTNESS,
        PluginCardAccentColor.PLUGIN_ACCENT_MAX_LIGHTNESS
      ),
      chroma: chroma,
      hue: source.hue
    });
    const linear = PluginCardAccentColor.oklabToLinearSrgb(PluginCardAccentColor.oklchToOklab(mapped));
    return PluginCardAccentColor.makeRgb(
      PluginCardAccentColor.clamp(PluginCardAccentColor.linearToSrgb(linear[0]), 0, 1) * 255,
      PluginCardAccentColor.clamp(PluginCardAccentColor.linearToSrgb(linear[1]), 0, 1) * 255,
      PluginCardAccentColor.clamp(PluginCardAccentColor.linearToSrgb(linear[2]), 0, 1) * 255
    );
  }

  /**
   * 从 PixelMap 原始像素字节按均匀步长采样（最多约 32×32 点）提取最多 6 个色簇，
   * 兼容 RGBA_8888 / BGRA_8888 / ARGB_8888 / RGB_565，优选高饱和品牌色并执行 OKLCH 归一化。
   */
  static extractDominantAccentFromPixels(
    bytes: Uint8Array,
    width: number,
    height: number,
    pixelFormat: number,
    rowStride: number
  ): PluginCardAccentRgb | null {
    if (width <= 0 || height <= 0 || bytes.byteLength === 0) {
      return null;
    }
    const bytesPerPixel = pixelFormat === PluginCardAccentColor.FORMAT_RGB_565 ? 2 : 4;
    const stride = rowStride >= width * bytesPerPixel ? rowStride : width * bytesPerPixel;
    if (bytes.byteLength < height * stride) {
      return null;
    }

    const stepX = Math.max(1, Math.floor(width / 32));
    const stepY = Math.max(1, Math.floor(height / 32));
    const buckets: Map<number, ColorBucket> = new Map<number, ColorBucket>();

    for (let y = 0; y < height; y += stepY) {
      const rowBase = y * stride;
      for (let x = 0; x < width; x += stepX) {
        const offset = rowBase + x * bytesPerPixel;
        let r = 0;
        let g = 0;
        let b = 0;
        let a = 255;

        if (pixelFormat === PluginCardAccentColor.FORMAT_RGB_565) {
          const v = bytes[offset] | (bytes[offset + 1] << 8);
          r = ((v >> 11) & 0x1F) * 255 / 31;
          g = ((v >> 5) & 0x3F) * 255 / 63;
          b = (v & 0x1F) * 255 / 31;
        } else if (pixelFormat === PluginCardAccentColor.FORMAT_BGRA_8888) {
          b = bytes[offset];
          g = bytes[offset + 1];
          r = bytes[offset + 2];
          a = bytes[offset + 3];
        } else if (pixelFormat === PluginCardAccentColor.FORMAT_ARGB_8888) {
          a = bytes[offset];
          r = bytes[offset + 1];
          g = bytes[offset + 2];
          b = bytes[offset + 3];
        } else {
          // 默认按 RGBA_8888（含 FORMAT_RGBA_8888 = 3）解析
          r = bytes[offset];
          g = bytes[offset + 1];
          b = bytes[offset + 2];
          a = bytes[offset + 3];
        }

        if (a < PluginCardAccentColor.MIN_ALPHA_THRESHOLD) {
          continue;
        }
        const ri = Math.round(r);
        const gi = Math.round(g);
        const bi = Math.round(b);
        const key = ((ri >> 4) << 8) | ((gi >> 4) << 4) | (bi >> 4);
        let bucket = buckets.get(key);
        if (!bucket) {
          bucket = new ColorBucket();
          buckets.set(key, bucket);
        }
        bucket.count += 1;
        bucket.sumR += ri;
        bucket.sumG += gi;
        bucket.sumB += bi;
      }
    }

    if (buckets.size === 0) {
      return null;
    }

    const bucketList: ColorBucket[] = [];
    buckets.forEach((value: ColorBucket) => {
      bucketList.push(value);
    });
    bucketList.sort((lhs: ColorBucket, rhs: ColorBucket) => {
      if (lhs.count !== rhs.count) {
        return rhs.count - lhs.count;
      }
      return (rhs.sumR + rhs.sumG + rhs.sumB) - (lhs.sumR + lhs.sumG + lhs.sumB);
    });

    const limit = Math.min(PluginCardAccentColor.PALETTE_SWATCH_COUNT, bucketList.length);
    const palette: PluginCardAccentRgb[] = [];
    for (let i = 0; i < limit; i += 1) {
      const bucket = bucketList[i];
      palette.push(
        PluginCardAccentColor.makeRgb(
          bucket.sumR / bucket.count,
          bucket.sumG / bucket.count,
          bucket.sumB / bucket.count
        )
      );
    }

    const selected = PluginCardAccentColor.selectVibrantSwatch(palette) ?? palette[0];
    return PluginCardAccentColor.normalize(selected);
  }

  private static byteHex(value: number): string {
    const hex = Math.min(255, Math.max(0, Math.round(value))).toString(16);
    return hex.length === 1 ? `0${hex}` : hex;
  }

  private static clamp(value: number, minVal: number, maxVal: number): number {
    return Math.min(maxVal, Math.max(minVal, value));
  }

  private static srgbToLinear(channel: number): number {
    return channel <= 0.04045 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4);
  }

  private static linearToSrgb(channel: number): number {
    return channel <= 0.0031308 ? 12.92 * channel : 1.055 * Math.pow(channel, 1 / 2.4) - 0.055;
  }

  private static srgbToOklab(r: number, g: number, b: number): OklabColor {
    const lr = PluginCardAccentColor.srgbToLinear(r);
    const lg = PluginCardAccentColor.srgbToLinear(g);
    const lb = PluginCardAccentColor.srgbToLinear(b);
    const l = Math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
    const m = Math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
    const s = Math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
    return {
      lightness: 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
      a: 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
      b: 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
    };
  }

  private static oklabToLinearSrgb(lab: OklabColor): [number, number, number] {
    const lRoot = lab.lightness + 0.3963377774 * lab.a + 0.2158037573 * lab.b;
    const mRoot = lab.lightness - 0.1055613458 * lab.a - 0.0638541728 * lab.b;
    const sRoot = lab.lightness - 0.0894841775 * lab.a - 1.291485548 * lab.b;
    const l = lRoot * lRoot * lRoot;
    const m = mRoot * mRoot * mRoot;
    const s = sRoot * sRoot * sRoot;
    return [
      4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s
    ];
  }

  private static oklabToOklch(lab: OklabColor): OklchColor {
    return {
      lightness: lab.lightness,
      chroma: Math.hypot(lab.a, lab.b),
      hue: Math.atan2(lab.b, lab.a)
    };
  }

  private static oklchToOklab(lch: OklchColor): OklabColor {
    return {
      lightness: lch.lightness,
      a: lch.chroma * Math.cos(lch.hue),
      b: lch.chroma * Math.sin(lch.hue)
    };
  }

  private static isInSrgbGamut(lch: OklchColor): boolean {
    const rgb = PluginCardAccentColor.oklabToLinearSrgb(PluginCardAccentColor.oklchToOklab(lch));
    return rgb[0] >= 0 && rgb[0] <= 1 && rgb[1] >= 0 && rgb[1] <= 1 && rgb[2] >= 0 && rgb[2] <= 1;
  }

  private static mapChromaToSrgb(lch: OklchColor): OklchColor {
    if (PluginCardAccentColor.isInSrgbGamut(lch)) {
      return lch;
    }
    let lower = 0;
    let upper = lch.chroma;
    for (let i = 0; i < PluginCardAccentColor.GAMUT_SEARCH_ITERATIONS; i += 1) {
      const mid = (lower + upper) / 2;
      if (PluginCardAccentColor.isInSrgbGamut({ lightness: lch.lightness, chroma: mid, hue: lch.hue })) {
        lower = mid;
      } else {
        upper = mid;
      }
    }
    return { lightness: lch.lightness, chroma: lower, hue: lch.hue };
  }
}
