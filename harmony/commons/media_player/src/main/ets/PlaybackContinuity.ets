import { audio } from '@kit.AudioKit';
import { display } from '@kit.ArkUI';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { MoviePilotRepository, MpMediaServerEpisode, MpMediaServerSource, MpMediaServerStream, MpPlaybackChapter } from '@moviepilot/core_rust_bridge';
import { PlaybackInfoRow } from '@moviepilot/design_system';
import { HarmonyQueueItem, HarmonyAudioTrackOption, HarmonySubtitleOption } from './MediaPlayerModels';

/** 只跨端同步语言与用途，轨道编号、文件名和媒体地址永不离开本次播放。 */
export interface PlaybackTrackPreference {
  audio_language?: string;
  subtitle_language?: string;
  audio_commentary?: boolean;
  subtitle_forced?: boolean;
}

/** 标准化常见语言别名。没有可识别语言时保留空值，避免误选第一条轨道。 */
export function playbackLanguage(language: string, label: string = ''): string {
  const code = language.toLowerCase().trim().split(/[-_]/)[0];
  const aliases: Record<string, string> = {
    'zho': 'zh', 'chi': 'zh', 'chs': 'zh', 'cht': 'zh', 'cmn': 'zh', 'yue': 'zh', 'eng': 'en', 'jpn': 'ja', 'kor': 'ko',
    'fra': 'fr', 'fre': 'fr', 'deu': 'de', 'ger': 'de', 'spa': 'es', 'ita': 'it', 'rus': 'ru',
    'por': 'pt', 'tha': 'th', 'ara': 'ar', 'hin': 'hi', 'vie': 'vi', 'nld': 'nl'
  };
  if (/^[a-z]{2}$/.test(code)) { return code; }
  if (Object.keys(aliases).includes(code)) { return aliases[code]; }
  const name = language + ' ' + label;
  if (/中文|简体|繁体|简中|繁中|国语|普通话|粤语|chinese|mandarin|cantonese/i.test(name)) { return 'zh'; }
  if (/英文|英语|english/i.test(name)) { return 'en'; }
  if (/日语|日文|japanese/i.test(name)) { return 'ja'; }
  if (/韩语|韩文|korean/i.test(name)) { return 'ko'; }
  return '';
}

/** 区分导演解说和正片音轨。 */
export function commentaryTrack(label: string): boolean {
  return /commentary|评论音轨|导演评论|解说|讲评/i.test(label);
}

/** 强制字幕只用于外语部分，避免与完整字幕互换。 */
export function forcedTrack(label: string): boolean {
  return /forced|强制|仅外语/i.test(label);
}

/** 以同语言同用途匹配目标集音轨，缺失时交给目标集默认值。 */
export function preferredAudio(tracks: HarmonyAudioTrackOption[], pref: PlaybackTrackPreference): HarmonyAudioTrackOption | undefined {
  const lang = pref.audio_language;
  if (!lang) { return undefined; }
  return tracks.find((track: HarmonyAudioTrackOption) =>
    playbackLanguage(track.language, track.label) === lang && commentaryTrack(track.label) === (pref.audio_commentary === true));
}

/** 恢复同语言同类型的字幕，避免把关闭字幕当成自动选择。 */
export function preferredSubtitle(tracks: HarmonySubtitleOption[], pref: PlaybackTrackPreference): HarmonySubtitleOption | undefined {
  if (!pref.subtitle_language || pref.subtitle_language === 'off') { return undefined; }
  return tracks.find((track: HarmonySubtitleOption) =>
    playbackLanguage(track.language, track.label) === pref.subtitle_language &&
      forcedTrack(track.label) === (pref.subtitle_forced === true));
}

/** 现有用户配置接口的严格字段白名单，忽略不认识的语言、旧版字段及损坏值。 */
function validPreference(raw: Record<string, Object>): PlaybackTrackPreference {
  const audio = raw['audio_language'];
  const subtitle = raw['subtitle_language'];
  const result: PlaybackTrackPreference = {};
  if (typeof audio === 'string' && playbackLanguage(audio)) {
    result.audio_language = playbackLanguage(audio);
    result.audio_commentary = raw['audio_commentary'] === true;
  }
  if (typeof subtitle === 'string' && (subtitle === 'off' || playbackLanguage(subtitle))) {
    result.subtitle_language = subtitle === 'off' ? 'off' : playbackLanguage(subtitle);
    result.subtitle_forced = subtitle !== 'off' && raw['subtitle_forced'] === true;
  }
  return result;
}

/** 设备内按实例和用户隔离快照，迟到的网络响应不能覆盖本次手选。 */
export class PlaybackTrackStore {
  private owner: number = -1;
  private key: string = '';
  private disk?: preferences.Preferences;
  private marks: PlaybackTrackPreference = {};
  private revision: number = 0;
  private writes: Promise<void> = Promise.resolve();
  private pending?: Promise<void>;

  /** 预取用户偏好。媒体起播与网络读取并行。 */
  prepare(context?: common.Context): void {
    const repo = MoviePilotRepository.shared();
    if (this.owner === repo.settingsSessionGeneration() && this.key) { return; }
    this.owner = repo.settingsSessionGeneration();
    this.key = '';
    this.disk = undefined;
    this.revision = 0;
    this.pending = undefined;
    this.marks = {};
    if (!repo.currentServerUrl() || !repo.currentUserName()) { return; }
    this.key = JSON.stringify([repo.currentServerUrl().split(/[?#]/)[0], repo.currentUserName()]);
    try {
      if (!context) { throw new Error('无本机偏好上下文'); }
      this.disk = preferences.getPreferencesSync(context, { name: 'playback_tracks_v1' });
      const json = this.disk.getSync(this.key, '{}');
      if (typeof json === 'string') { this.marks = validPreference(JSON.parse(json) as Record<string, Object>); }
    } catch { /* 本机不可用仍可以从用户配置恢复。 */ }
    this.pending = this.refresh(repo).catch(() => {});
  }

  /** 兼容尚无远端配置的服务器。 */
  private async refresh(repo: MoviePilotRepository): Promise<void> {
    const owner = this.owner;
    const response = await repo.get(['user', 'config', 'PlaybackTrackPreference.v1'], {}, false, undefined, 2500);
    if (response.status !== 200 || owner !== this.owner || this.owner !== repo.settingsSessionGeneration() || this.revision > 0) { return; }
    const root = JSON.parse(response.body) as Record<string, Object>;
    const data = root['data'] as Record<string, Object>;
    if (!data || !data['value'] || typeof data['value'] !== 'object') { return; }
    this.marks = validPreference(data['value'] as Record<string, Object>);
    this.persist();
  }

  /** 仅在轨道列表就绪后短暂等候，慢接口不会阻塞画面。 */
  async current(): Promise<PlaybackTrackPreference> {
    if (this.pending) {
      const timeout = new Promise<void>((resolve) => { setTimeout(() => resolve(), 400); });
      await Promise.race([this.pending, timeout]);
      this.pending = undefined;
    }
    return MoviePilotRepository.shared().settingsSessionGeneration() === this.owner ? this.marks : {};
  }

  /** 仅在用户手动选音轨时调用。 */
  audio(option: HarmonyAudioTrackOption): void {
    const language = playbackLanguage(option.language, option.label);
    if (!language) { return; }
    this.marks.audio_language = language;
    this.marks.audio_commentary = commentaryTrack(option.label);
    this.save();
  }

  /** 明确记录关闭、完整或强制字幕。 */
  subtitle(option: HarmonySubtitleOption | null): void {
    const language = option ? playbackLanguage(option.language, option.label) : 'off';
    if (!language) { return; }
    this.marks.subtitle_language = language;
    this.marks.subtitle_forced = option ? forcedTrack(option.label) : false;
    this.save();
  }

  /** 仅以实例和账号为键保存偏好，不保存播放地址、凭证或字幕本身。 */
  private persist(): void {
    try {
      if (!this.disk || !this.key) { return; }
      this.disk.putSync(this.key, JSON.stringify(this.marks));
      this.disk.flush().catch(() => {});
    } catch { /* 保留会话内选择。 */ }
  }

  /** 按操作次序串行写入用户设置，防止请求乱序及换账号后补发。 */
  private save(): void {
    const repo = MoviePilotRepository.shared();
    if (this.owner !== repo.settingsSessionGeneration() || !this.key) { return; }
    const epoch = ++this.revision;
    const owner = this.owner;
    this.persist();
    this.writes = this.writes.then(async (): Promise<void> => {
      if (epoch !== this.revision || owner !== this.owner || this.owner !== repo.settingsSessionGeneration()) { return; }
      await repo.postJson(['user', 'config', 'PlaybackTrackPreference.v1'], JSON.stringify(this.marks));
    }).catch(() => {});
  }
}

/** 当前显示设备的 HDR 能力，系统未提供时不主动降级。 */
export function supportsHdr(): boolean | undefined {
  try {
    const formats = display.getDefaultDisplaySync().hdrFormats;
    return formats ? formats.some((format: number) => [1, 2, 3, 8].includes(format)) : undefined;
  } catch { return undefined; }
}

/** 只读取系统首选输出类别，不读取设备名称，不据此推断直通。 */
export function audioOutputKind(): string {
  try {
    const devices = audio.getAudioManager().getRoutingManager().getPreferredOutputDeviceForRendererInfoSync({
      usage: audio.StreamUsage.STREAM_USAGE_MOVIE, rendererFlags: 0
    });
    if (devices.length === 0) { return '未知'; }
    const type = devices[0].deviceType;
    if (type === audio.DeviceType.HDMI) { return 'HDMI'; }
    if (type === audio.DeviceType.SPEAKER) { return '扬声器'; }
    if (type === audio.DeviceType.BLUETOOTH_A2DP || type === audio.DeviceType.BLUETOOTH_SCO) { return '蓝牙'; }
    if (type === audio.DeviceType.WIRED_HEADSET || type === audio.DeviceType.WIRED_HEADPHONES) { return '耳机'; }
    return '其他输出';
  } catch { return '未知'; }
}

/** 跨集只复用编解码特征，不沿用上集的条目标识。 */
export function editionSignature(source: MpMediaServerSource): string {
  // 本地转换可能没有轨道列表，只继承已知档位，不保存或拼接前一集的源 ID。
  if (source.container.toLowerCase() === 'hls') {
    const local = /^[a-f0-9]{32}_(remux|aac|720|auto)$/.exec(source.id);
    if (local) { return 'hls|' + local[1]; }
  }
  const video = (source.streams ?? []).find((track: MpMediaServerStream) => track.type.toLowerCase() === 'video');
  if (!video) { return ''; }
  return [video.codec.toLowerCase(), String(video.height), video.videoRange.toLowerCase(), source.container.toLowerCase()].join('|');
}

/** 尽量匹配上一集的画面规格；SDR 屏有明确兼容版本时避开高动态范围原盘。 */
export function recommendedEdition(sources: MpMediaServerSource[], signature: string, hdr?: boolean): number {
  if (signature) {
    const index = sources.findIndex((src: MpMediaServerSource) => editionSignature(src) === signature);
    if (index >= 0) { return index; }
  }
  if (hdr === false && sources.length > 1) {
    const compatible = sources.findIndex((src: MpMediaServerSource) => (src.streams ?? []).some((track: MpMediaServerStream) =>
      track.type.toLowerCase() === 'video' && track.height > 0 && track.height <= 1080 &&
      /^sdr$/i.test(track.videoRange) && /^(h264|avc|avc1|hevc|h265)$/i.test(track.codec)));
    if (compatible >= 0) { return compatible; }
  }
  return 0;
}

/** 仅展示画面规格与封装，复制诊断时不沿用文件名。 */
export function playbackEditionLabel(source: MpMediaServerSource): string {
  const video = (source.streams ?? []).find((track: MpMediaServerStream) => track.type.toLowerCase() === 'video');
  const result: string[] = [];
  if (source.container.toLowerCase() === 'hls') {
    if (/^[a-f0-9]{32}_auto$/.test(source.id)) { result.push('自适应 480p / 720p'); }
    if (/^[a-f0-9]{32}_burn[a-f0-9]{12}$/.test(source.id)) { result.push('已烧录字幕'); }
  }
  if (video && video.height > 0) { result.push(video.height.toString() + 'p'); }
  if (video && video.codec) { result.push(video.codec.toUpperCase()); }
  if (video && video.videoRange) { result.push(video.videoRange); }
  if (source.container) { result.push(source.container.toUpperCase()); }
  if (source.bitrate > 0) { result.push((source.bitrate / 1000000).toFixed(1) + ' Mbps'); }
  return result.join(' · ');
}

/** 已有章节缩略图按当前时间选择，分片边界使用新章节。 */
export function chapterAt(chapters: MpPlaybackChapter[], time: number): MpPlaybackChapter | undefined {
  for (let i = chapters.length - 1; i >= 0; i--) {
    if (chapters[i].startMs <= time) { return chapters[i]; }
  }
  return undefined;
}

/** 只提供带明确结束边界的片头片尾手动跳过，避免猜进度误跳正片或彩蛋。 */
export function skipSegment(chapters: MpPlaybackChapter[], time: number, duration: number): MpPlaybackChapter | undefined {
  const chapter = chapterAt(chapters, time);
  if (!chapter || !/^(片头|片头曲|片尾|片尾曲|前情提要|上集回顾|opening|intro|op|credits|end credits|ending|ed|recap)$/i.test(chapter.title.trim())) {
    return undefined;
  }
  const next = chapters[chapters.indexOf(chapter) + 1];
  if (!next || next.startMs > duration || next.startMs - chapter.startMs > 600000 || next.startMs - time < 1000) {
    return undefined;
  }
  return next;
}

/** 仅导出白名单数值和已知编码，排除标题、地址、用户、文件、轨道名和设备名称。 */
export function safePlaybackMetrics(rows: PlaybackInfoRow[]): string[] {
  const values: string[] = [];
  const labels = ['输出帧率', '解码帧率', '缓冲', '码率', '实时码率', '丢帧率', '分辨率', '屏幕刷新率', '音画差', '章节', '音轨', '字幕'];
  rows.forEach((row: PlaybackInfoRow) => {
    if (labels.includes(row.label) && /^(\d{1,6} × \d{1,6}|\d{1,8}(\.\d{1,3})? ?(fps|Hz|秒|ms|Mbps|kbps|%|个|条)?)$/.test(row.value)) {
      values.push(row.label + ' ' + row.value);
    }
    if (['视频编码', '音频编码'].includes(row.label) &&
      /^(H\.?26[45]|AVC1?|HEVC|HVC1|AV1|MPEG[24]VIDEO|VP[89]|AAC|E?AC3|AC-?3|DTS|TRUEHD|FLAC|OPUS|MP3)$/i.test(row.value)) {
      values.push(row.label + ' ' + row.value);
    }
  });
  return values;
}

/** 只按明确的正季顺序连播，缺少紧邻正季时不自动跳季。 */
export function markSeasonTail(queue: HarmonyQueueItem[], series: string, season: number, seasons: MpMediaServerEpisode[]): void {
  const tail = queue[queue.length - 1];
  if (!tail || !series || season <= 0) { return; }
  const future = seasons.filter((item: MpMediaServerEpisode) => item.seasonNumber > season && !!item.itemId)
    .sort((a: MpMediaServerEpisode, b: MpMediaServerEpisode) => a.seasonNumber - b.seasonNumber);
  if (future.length === 0 || future[0].seasonNumber !== season + 1) { return; }
  tail.seriesItemId = series;
  tail.remainingSeasons = future;
}

/** 只在季末读取下一季，去掉重复条目和其它季，避免失败时错误跳集。 */
export async function continueSeason(queue: HarmonyQueueItem[]): Promise<HarmonyQueueItem[]> {
  const tail = queue[queue.length - 1];
  const seasons = tail?.remainingSeasons ?? [];
  const next = seasons[0];
  if (!tail?.seriesItemId || !tail.server || !next || (next.server && next.server !== tail.server)) { return []; }
  const rows = await MoviePilotRepository.shared().fetchMediaServerSeasonEpisodes(
    tail.seriesItemId, tail.server, next.itemId, next.seasonNumber);
  const ids = new Set<string>(queue.map((item: HarmonyQueueItem) => item.itemId));
  const additions: HarmonyQueueItem[] = [];
  const ordered = rows.slice().sort((a: MpMediaServerEpisode, b: MpMediaServerEpisode) => a.episodeNumber - b.episodeNumber);
  for (let i = 0; i < ordered.length; i++) {
    const row = ordered[i];
    if (!row.itemId || ids.has(row.itemId) || (row.server && row.server !== tail.server) ||
      (row.seasonNumber > 0 && row.seasonNumber !== next.seasonNumber) || row.episodeNumber <= 0) { continue; }
    ids.add(row.itemId);
    additions.push({
      itemId: row.itemId, title: 'S' + next.seasonNumber + ' E' + row.episodeNumber + ' · ' + row.title,
      subtitle: next.title, server: tail.server, artworkUrl: row.thumbUrl || row.posterUrl,
      resumePositionMs: row.resumePositionMs, durationMs: row.durationMs
    });
  }
  markSeasonTail(additions, tail.seriesItemId, next.seasonNumber, seasons);
  return additions;
}
