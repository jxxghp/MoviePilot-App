/** 控件值与标签固定配对，第一档为默认值。 */
export interface PlaybackInfoChoice {
  key: string;
  title: string;
  values: string[];
  labels: string[];
}

/** 播放信息本地设置，与 Android、iOS 的顺序和档位一致。 */
export const PLAYBACK_INFO_CHOICES: PlaybackInfoChoice[] = [
  { key: 'size', title: '面板尺寸', values: ['standard', 'compact', 'wide'], labels: ['标准 84%', '紧凑 60%', '宽敞 90%'] },
  { key: 'density', title: '字号密度', values: ['standard', 'small', 'large'], labels: ['标准', '小', '大'] },
  { key: 'badge', title: '徽章样式', values: ['image', 'text', 'off'], labels: ['图形标', '文字胶囊', '关闭'] },
  { key: 'opacity', title: '背景不透明度', values: ['75', '0', '25', '50', '100'], labels: ['75%', '0%', '25%', '50%', '100%'] },
  { key: 'autoHide', title: '自动关闭', values: ['0', '5', '10'], labels: ['不自动', '5 秒', '10 秒'] },
  { key: 'video', title: '视频技术详情', values: [], labels: [] },
  { key: 'hdr', title: 'HDR 深度', values: [], labels: [] },
  { key: 'audio', title: '音频与声道', values: [], labels: [] },
  { key: 'realtime', title: '实时状态', values: [], labels: [] },
  { key: 'bluray', title: '蓝光与章节信息', values: [], labels: [] },
  { key: 'system', title: '设备状态', values: [], labels: [] },
  { key: 'file', title: '文件名', values: [], labels: [] },
  { key: 'splash', title: '启用开播徽章', values: [], labels: [] },
  { key: 'position', title: '位置', values: ['bottom_end', 'bottom_start', 'top_end', 'top_start'], labels: ['右下', '左下', '右上', '左上'] },
  { key: 'color', title: '颜色', values: ['theme', 'white', 'cyan', 'gold'], labels: ['跟随主题', '白', '青', '金'] },
  { key: 'seconds', title: '停留时长', values: ['4', '3', '6'], labels: ['4 秒', '3 秒', '6 秒'] },
  { key: 'menu', title: '在播放器更多菜单显示入口', values: [], labels: [] },
  { key: 'highlight', title: '数值变化高亮', values: [], labels: [] },
  { key: 'highlightMs', title: '高亮时长', values: ['1000', '500', '2000'], labels: ['1 秒', '0.5 秒', '2 秒'] }
];

/** 按字段解析持久化值，异常项独立回到第一档。 */
export class PlaybackInfoOptions {
  private values: Record<string, string> = {};

  /** 读取本地偏好，不接受未知键和非字符串字段。 */
  constructor(raw: string = '') {
    if (!raw) { return; }
    try {
      const input = JSON.parse(raw) as Record<string, Object>;
      if (!input || typeof input !== 'object' || Array.isArray(input)) { return; }
      for (const option of PLAYBACK_INFO_CHOICES) {
        const value = input[option.key];
        if (typeof value === 'string') { this.update(option.key, value); }
      }
    } catch { /* 旧版本或损坏的本地值使用默认设置。 */ }
  }

  /** 修改一个选项，保留暂时隐藏的依赖设置。 */
  update(key: string, value: string): void {
    const item = PLAYBACK_INFO_CHOICES.find((entry: PlaybackInfoChoice) => entry.key === key);
    if (!item) { return; }
    const allowed = item.values.length > 0 ? item.values : ['on', 'off'];
    this.values[key] = allowed.includes(value) ? value : allowed[0];
  }

  /** 仅返回经过校验的持久化字段。 */
  encoded(): string { return JSON.stringify(this.values); }

  /** 缺失值遵循当前控件的默认档位。 */
  value(key: string): string {
    const item = PLAYBACK_INFO_CHOICES.find((entry: PlaybackInfoChoice) => entry.key === key);
    return this.values[key] ?? item?.values[0] ?? 'on';
  }

  /** HDR 必须同时开启视频区。 */
  enabled(key: string): boolean {
    return this.value(key) === 'on' && (key !== 'hdr' || this.value('video') === 'on');
  }

  /** 开播提示没有可见内容时禁止计时和采样。 */
  splashEnabled(): boolean {
    return this.enabled('splash') && this.value('badge') !== 'off' && (this.enabled('video') || this.enabled('audio'));
  }
}

/** 同一技术字段在预览、播放器和徽章之间共享。 */
export interface PlaybackInfoRow {
  section: string;
  label: string;
  value: string;
  badge: boolean;
}

/** 只保留当前内核能提供的字段，禁止附带播放地址或请求参数。 */
export class PlaybackInformation {
  rows: PlaybackInfoRow[] = [];

  /** 添加一行技术数据，文件名先去掉目录、查询与片段。 */
  add(section: string, label: string, raw: string, badge: boolean = false): void {
    let value = raw.trim();
    if (section === 'file') {
      const parts = value.split(/[?#]/)[0].split(/[\\/]/);
      value = parts[parts.length - 1];
    }
    if (!value || /[:][\/][\/]|[?=@\x00-\x1f]/.test(value) || value.toLowerCase() === 'und') { return; }
    this.rows.push({ section: section, label: label, value: value.slice(0, 180), badge: badge });
  }

  /** 数值缺失、占位或无穷时忽略；低码率按千比特显示。 */
  measure(section: string, label: string, value: number, unit: string, digits: number = 1): void {
    if (!Number.isFinite(value) || value <= 0) { return; }
    if (unit === 'Mbps' && value < 1) {
      this.add(section, label, Number((value * 1000).toPrecision(3)).toString() + ' kbps');
      return;
    }
    this.add(section, label, value.toFixed(digits) + ' ' + unit);
  }

  /** 像素尺寸只接受真正回调的画幅。 */
  resolution(w: number, h: number): void {
    if (w >= 1 && w <= 65536 && h >= 1 && h <= 65536) {
      this.add('video', '分辨率', Math.floor(w).toString() + ' × ' + Math.floor(h).toString(), true);
    }
  }

  /** 只合并已经选中的轨道，不从其它音轨补位。 */
  track(desc: Record<string, Object>): void {
    const type = Number(desc['track_type']);
    const codec = String(desc['codec_mime'] ?? '').replace(/^(audio|video)\//, '').toUpperCase();
    if (type === 1) {
      this.add('video', '视频编码', codec, true);
      this.measure('video', '帧率', Number(desc['frame_rate']), 'fps', 2);
      this.measure('video', '视频码率', Number(desc['bitrate']) / 1000000, 'Mbps');
      if (Number(desc['hdr_type']) === 1) { this.add('hdr', '动态范围', 'HDR Vivid', true); }
    } else if (type === 0) {
      this.add('audio', '音频编码', codec, true);
      const channels = Number(desc['channel_count']);
      if (channels > 0 && channels <= 64) { this.add('audio', '声道', channels.toString() + ' 声道', true); }
      this.add('audio', '语言', String(desc['language'] ?? ''));
      this.measure('audio', '采样率', Number(desc['sample_rate']) / 1000, 'kHz');
      this.measure('audio', '音频码率', Number(desc['bitrate']) / 1000, 'kbps', 0);
    }
  }

  /** 预览使用单独构造的示例，运行时不会读取这些值。 */
  static preview(): PlaybackInformation {
    const sample = new PlaybackInformation();
    sample.resolution(3840, 2160);
    sample.add('video', '视频编码', 'HEVC', true);
    sample.add('video', '帧率', '23.98 fps');
    sample.add('hdr', '动态范围', 'HDR Vivid', true);
    sample.add('audio', '音频编码', 'AAC', true);
    sample.add('audio', '声道', '6 声道', true);
    sample.add('audio', '采样率', '48 kHz');
    sample.add('realtime', '缓冲', '12 秒');
    sample.add('bluray', '章节', '12');
    sample.add('system', '热状态', '正常');
    sample.add('file', '文件名', '示例影片.mkv');
    return sample;
  }

  /** 分区和徽章先过滤，避免关闭的音视频参数从其它入口泄露。 */
  visible(options: PlaybackInfoOptions, badges: boolean = false): PlaybackInfoRow[] {
    if (badges && options.value('badge') === 'off') { return []; }
    return this.rows.filter((row: PlaybackInfoRow) => options.enabled(row.section) && (!badges || row.badge));
  }
}
