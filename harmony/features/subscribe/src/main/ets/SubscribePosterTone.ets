/**
 * 订阅卡片海报主色调（HSL 色相与限幅饱和度），明度统一由卡片可读性规格固定为 16%。
 */
export interface SubscribePosterTone {
  hue: number;
  saturation: number;
}

/** 渐变色标（归一化位置与不透明度）。 */
export interface SubscribeGradientStop {
  position: number;
  alpha: number;
}

/**
 * 鸿蒙原生订阅行卡横版画窗与海报主色提取规格（与 iOS / Android 三端保持一致）。
 */
export class SubscribeCardBackdropSpec {
  static readonly WINDOW_START: number = 0.18;
  static readonly TONE_LIGHTNESS: number = 0.16;
  static readonly PAUSED_TONE_SATURATION_FACTOR: number = 0.45;
  static readonly FALLBACK_TONE_HEX: string = '#17181c';

  static readonly ROW_IMAGE_BRIGHTNESS: number = 0.86;
  static readonly ROW_IMAGE_SATURATION: number = 0.94;
  static readonly ROW_PAUSED_BRIGHTNESS: number = 0.80;
  static readonly ROW_PAUSED_SATURATION: number = 0.34;
  static readonly ROW_FALLBACK_BLUR: number = 14;
  static readonly ROW_FALLBACK_SCALE: number = 1.08;
  static readonly ROW_FALLBACK_EXTRA_SHADE_ALPHA: number = 0.26;
  static readonly ROW_CORNER_ALPHA: number = 0.56;

  private static readonly FORMAT_ARGB_8888: number = 1;
  private static readonly FORMAT_RGB_565: number = 2;
  private static readonly FORMAT_RGBA_8888: number = 3;
  private static readonly FORMAT_BGRA_8888: number = 4;

  /** 原生行卡增强同色调横向暗影：左侧 100% 与主色底板无缝衔接，最右端保留 24% 压暗保护高密度控件。 */
  static readonly ROW_WINDOW_SHADE_STOPS: SubscribeGradientStop[] = [
    { position: 0.00, alpha: 1.00 },
    { position: 0.12, alpha: 0.94 },
    { position: 0.24, alpha: 0.84 },
    { position: 0.38, alpha: 0.70 },
    { position: 0.52, alpha: 0.54 },
    { position: 0.68, alpha: 0.38 },
    { position: 0.84, alpha: 0.28 },
    { position: 1.00, alpha: 0.24 }
  ];

  /** 原生行卡底部压暗渐变，稳稳托住进度条与上线时间胶囊。 */
  static readonly ROW_WINDOW_BOTTOM_STOPS: SubscribeGradientStop[] = [
    { position: 0.24, alpha: 0.00 },
    { position: 0.58, alpha: 0.38 },
    { position: 1.00, alpha: 0.66 }
  ];

  /** 过滤空白与 `null` / `none` 占位字面量。 */
  static normalizedArtworkUrl(raw?: string): string {
    const trimmed = (raw ?? '').trim();
    if (!trimmed) {
      return '';
    }
    const lower = trimmed.toLowerCase();
    if (lower === 'null' || lower === 'none') {
      return '';
    }
    return trimmed;
  }

  /** 右侧画窗优先取横版 `backdropUrl`，缺失时回退 `posterUrl`。 */
  static preferredBackdropUrl(backdropUrl?: string, posterUrl?: string): string {
    const backdrop = SubscribeCardBackdropSpec.normalizedArtworkUrl(backdropUrl);
    if (backdrop.length > 0) {
      return backdrop;
    }
    return SubscribeCardBackdropSpec.normalizedArtworkUrl(posterUrl);
  }

  /** 底板主色优先采样竖版 `posterUrl`，缺失时回退 `backdropUrl`。 */
  static preferredToneUrl(backdropUrl?: string, posterUrl?: string): string {
    const poster = SubscribeCardBackdropSpec.normalizedArtworkUrl(posterUrl);
    if (poster.length > 0) {
      return poster;
    }
    return SubscribeCardBackdropSpec.normalizedArtworkUrl(backdropUrl);
  }

  /** 判断是否缺少独立横版剧照而回退到了竖版海报（或两者地址相同）。 */
  static usesPosterFallbackAsBackdrop(backdropUrl?: string, posterUrl?: string): boolean {
    const poster = SubscribeCardBackdropSpec.normalizedArtworkUrl(posterUrl);
    if (poster.length === 0) {
      return false;
    }
    const backdrop = SubscribeCardBackdropSpec.normalizedArtworkUrl(backdropUrl);
    if (backdrop.length === 0) {
      return true;
    }
    return backdrop === poster;
  }

  /** 将海报主色在 16% 固定明度下转为 `#rrggbb`；暂停态适度收低饱和度。 */
  static toneToHex(tone: SubscribePosterTone | null, paused: boolean = false): string {
    if (!tone) {
      return SubscribeCardBackdropSpec.FALLBACK_TONE_HEX;
    }
    const satScale = paused ? SubscribeCardBackdropSpec.PAUSED_TONE_SATURATION_FACTOR : 1.0;
    const s = Math.min(1, Math.max(0, (tone.saturation / 100) * satScale));
    const l = SubscribeCardBackdropSpec.TONE_LIGHTNESS;
    if (s === 0) {
      const gray = Math.round(l * 255);
      const h = SubscribeCardBackdropSpec.byteHex(gray);
      return `#${h}${h}${h}`;
    }
    const chroma = (1 - Math.abs(2 * l - 1)) * s;
    const hPrime = (((tone.hue % 360) + 360) % 360) / 60;
    const x = chroma * (1 - Math.abs((hPrime % 2) - 1));
    const m = l - chroma / 2;
    let r1 = 0;
    let g1 = 0;
    let b1 = 0;
    if (hPrime >= 0 && hPrime < 1) {
      r1 = chroma; g1 = x; b1 = 0;
    } else if (hPrime >= 1 && hPrime < 2) {
      r1 = x; g1 = chroma; b1 = 0;
    } else if (hPrime >= 2 && hPrime < 3) {
      r1 = 0; g1 = chroma; b1 = x;
    } else if (hPrime >= 3 && hPrime < 4) {
      r1 = 0; g1 = x; b1 = chroma;
    } else if (hPrime >= 4 && hPrime < 5) {
      r1 = x; g1 = 0; b1 = chroma;
    } else {
      r1 = chroma; g1 = 0; b1 = x;
    }
    const r = Math.min(255, Math.max(0, Math.round((r1 + m) * 255)));
    const g = Math.min(255, Math.max(0, Math.round((g1 + m) * 255)));
    const b = Math.min(255, Math.max(0, Math.round((b1 + m) * 255)));
    return `#${SubscribeCardBackdropSpec.byteHex(r)}${SubscribeCardBackdropSpec.byteHex(g)}${SubscribeCardBackdropSpec.byteHex(b)}`;
  }

  /** 为 `#RRGGBB`（或 `#AARRGGBB`）拼接浮点不透明度，输出 ArkUI `#AARRGGBB`。 */
  static hexWithAlpha(hex: string, alphaFraction: number): string {
    const raw = hex.trim().replace(/^#/, '');
    const clean = raw.length === 8 ? raw.substring(2) : raw;
    if (clean.length !== 6) {
      return '#00000000';
    }
    const alphaByte = Math.min(255, Math.max(0, Math.round(alphaFraction * 255)));
    return `#${SubscribeCardBackdropSpec.byteHex(alphaByte)}${clean}`;
  }

  /** 将用户强调色向白混合 36%，保证深蓝/深紫主题色在暗卡剧照上同样清晰醒目。 */
  static luminousAccentHex(accentHex: string): string {
    const clean = accentHex.trim().replace(/^#/, '');
    if (clean.length !== 6 || !/^[0-9a-fA-F]{6}$/.test(clean)) {
      return '#8EC5FF';
    }
    const r = Number.parseInt(clean.substring(0, 2), 16);
    const g = Number.parseInt(clean.substring(2, 4), 16);
    const b = Number.parseInt(clean.substring(4, 6), 16);
    const blend = 0.36;
    const nr = Math.min(255, Math.max(0, Math.round(r + (255 - r) * blend)));
    const ng = Math.min(255, Math.max(0, Math.round(g + (255 - g) * blend)));
    const nb = Math.min(255, Math.max(0, Math.round(b + (255 - b) * blend)));
    return `#${SubscribeCardBackdropSpec.byteHex(nr)}${SubscribeCardBackdropSpec.byteHex(ng)}${SubscribeCardBackdropSpec.byteHex(nb)}`;
  }

  /**
   * 从像素缓冲提取订阅海报主色调（与 Web `getPosterToneFromPixels`、Android/iOS 算法一致）。
   * 对大图自动按步长抽样到约 24×36 网格，兼顾精度与列表滚动性能。
   */
  static extractPosterToneFromPixels(
    pixels: Uint8Array,
    width: number,
    height: number,
    pixelFormat: number,
    stride: number
  ): SubscribePosterTone | null {
    if (width <= 0 || height <= 0) {
      return null;
    }
    const bytesPerPixel = pixelFormat === SubscribeCardBackdropSpec.FORMAT_RGB_565 ? 2 : 4;
    const rowStride = stride >= width * bytesPerPixel ? stride : width * bytesPerPixel;
    if (pixels.byteLength < height * rowStride) {
      return null;
    }
    const stepX = Math.max(1, Math.floor(width / 24));
    const stepY = Math.max(1, Math.floor(height / 36));
    let red = 0;
    let green = 0;
    let blue = 0;
    let total = 0;

    for (let y = 0; y < height; y += stepY) {
      const rowBase = y * rowStride;
      for (let x = 0; x < width; x += stepX) {
        const offset = rowBase + x * bytesPerPixel;
        let r = 0;
        let g = 0;
        let b = 0;
        let a = 255;
        if (pixelFormat === SubscribeCardBackdropSpec.FORMAT_RGB_565) {
          const raw = pixels[offset] | (pixels[offset + 1] << 8);
          r = ((raw >> 11) & 0x1f) * 255 / 31;
          g = ((raw >> 5) & 0x3f) * 255 / 63;
          b = (raw & 0x1f) * 255 / 31;
        } else if (pixelFormat === SubscribeCardBackdropSpec.FORMAT_BGRA_8888) {
          b = pixels[offset];
          g = pixels[offset + 1];
          r = pixels[offset + 2];
          a = pixels[offset + 3];
        } else if (pixelFormat === SubscribeCardBackdropSpec.FORMAT_ARGB_8888) {
          a = pixels[offset];
          r = pixels[offset + 1];
          g = pixels[offset + 2];
          b = pixels[offset + 3];
        } else {
          // 默认按 RGBA_8888 处理（FORMAT_RGBA_8888 = 3）
          r = pixels[offset];
          g = pixels[offset + 1];
          b = pixels[offset + 2];
          a = pixels[offset + 3];
        }
        if (a < 128) {
          continue;
        }
        const maxC = Math.max(r, g, b);
        const minC = Math.min(r, g, b);
        const saturation = maxC !== 0 ? (maxC - minC) / maxC : 0;
        const lightness = (maxC + minC) / 510;
        const weight = 0.15 + saturation * Math.max(0, 1 - Math.abs(lightness - 0.5) * 1.6);
        red += r * weight;
        green += g * weight;
        blue += b * weight;
        total += weight;
      }
    }

    if (total === 0) {
      return null;
    }
    return SubscribeCardBackdropSpec.rgbToTone(red / total, green / total, blue / total);
  }

  private static rgbToTone(red: number, green: number, blue: number): SubscribePosterTone {
    const r = red / 255;
    const g = green / 255;
    const b = blue / 255;
    const maxC = Math.max(r, g, b);
    const minC = Math.min(r, g, b);
    const lightness = (maxC + minC) / 2;
    let hue = 0;
    let saturation = 0;

    if (maxC !== minC) {
      const delta = maxC - minC;
      saturation = lightness > 0.5 ? delta / (2 - maxC - minC) : delta / (maxC + minC);
      if (maxC === r) {
        hue = (g - b) / delta + (g < b ? 6 : 0);
      } else if (maxC === g) {
        hue = (b - r) / delta + 2;
      } else {
        hue = (r - g) / delta + 4;
      }
      hue *= 60;
    }

    return {
      hue: Math.round(hue) % 360,
      saturation: Math.round(Math.min(saturation, 0.55) * 100)
    };
  }

  private static byteHex(value: number): string {
    return value.toString(16).padStart(2, '0');
  }
}
