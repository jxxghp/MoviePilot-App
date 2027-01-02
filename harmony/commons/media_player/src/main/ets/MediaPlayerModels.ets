import { PlaybackLease, MpMediaServerEpisode, MpMediaServerSource, MpMediaServerDetail, MoviePilotRepository, multipartDetailItemId, playableMediaParts, MpExternalSubtitle, MpPlaybackChapter, MpVideoStreamInfo, PlaybackRouteCandidate, RustCoreBridge } from '@moviepilot/core_rust_bridge';

/** 字幕轨道选项，包含内封、服务端外挂和用户授权的本地文本字幕。 */
export interface HarmonySubtitleOption {
  id: string;
  label: string;
  language: string;
  format?: string;
  isExternal: boolean;
  url?: string;
  localText?: string;
  trackIndex?: number;
}

/** 音轨选项模型（对应 IJK 流索引）。 */
export interface HarmonyAudioTrackOption {
  trackIndex: number;
  label: string;
  language: string;
  codec?: string;
}

/** 剧集连播队列或音乐播放列表队列项模型。 */
export interface HarmonyQueueItem {
  itemId: string;
  title: string;
  subtitle?: string;
  server?: string;
  artworkUrl?: string;
  artist?: string;
  album?: string;
  /** 仅季末条目携带后续正季，播放到最后一集时按需扩展一季。 */
  seriesItemId?: string;
  remainingSeasons?: MpMediaServerEpisode[];
  mediaSource?: string;
  mediaId?: string;
  mediaSourceId?: string;
  partGroupId?: string;
  trackNumber?: number;
  durationMs?: number;
  resumePositionMs?: number;
  url?: string;
  fdPath?: string;
  headers?: Record<string, string>;
  lyricsUrl?: string;
  lyricsLrc?: string;
}

/** 音频队列循环模式：顺序播放 / 列表循环 / 单曲循环 / 随机播放。 */
export type HarmonyRepeatMode = 'sequence' | 'all' | 'one' | 'shuffle';

/** 远程原盘的可播放列表。不透传光盘路径、网络地址或授权信息。 */
export interface RemoteDiscTitle {
  id: number;
  durationMs: number;
}

/** 鸿蒙原生音视频统一播放请求模型（向后兼容旧版四字段调用，同时覆盖鉴权头、字幕、音轨、断点与队列）。 */
export interface HarmonyPlaybackRequest {
  url: string;
  /** 可释放的设备 SMB 或光盘本机 Range 流租约。 */
  localStreamToken?: string;
  /** STRM 明确指向原盘时，即使当前为无扩展名的中转也保留提示。 */
  isoHint?: boolean;
  /** 即使清单没有给出文件名，中转播放仍需识别无扩展名的 STRM 目标。 */
  probeDisc?: boolean;
  /** 原盘列表时长，增强内核按此使用连续时间轴。 */
  bluRayDurationMs?: number;
  /** 只在本次选择非正片标题时指定。正片始终使用原会话进度与默认播放策略。 */
  remotePlaylistId?: number;
  fdPath?: string;
  cleanupTempOnClose?: boolean;
  headers?: Record<string, string>;
  proxyFallbackUrl?: string;
  proxyFallbackHeaders?: Record<string, string>;
  activeRouteKind?: string;
  fallbackRoutes?: PlaybackRouteCandidate[];
  title: string;
  subtitle: string;
  artist?: string;
  album?: string;
  artworkUrl?: string;
  isAudio: boolean;
  lyricsLrc?: string;
  lyricsUrl?: string;
  itemId?: string;
  server?: string;
  serverType?: string;
  mediaSourceId?: string;
  /** 跨集和分段只继承规格，下一集重新获取版本 ID。 */
  editionProfile?: string;
  editionOptions?: MpMediaServerSource[];
  playbackOwner?: number;
  sourceContainer?: string;
  editionDetail?: MpMediaServerDetail;
  preferredEmbeddedSubIndex?: number;
  editionLabel?: string;
  manualAudio?: boolean;
  manualSubtitle?: boolean;
  playSessionId?: string;
  playbackLease?: PlaybackLease;
  progressSyncMode?: string;
  resumePositionMs?: number;
  subtitles?: HarmonySubtitleOption[];
  chapters?: MpPlaybackChapter[];
  preferredAudioLang?: string;
  preferredAudioIndex?: number;
  preferredSubLang?: string;
  preferredExternalSubUrl?: string;
  disableSubtitles?: boolean;
  isSessionBound?: boolean;
  queue?: HarmonyQueueItem[];
  queueIndex?: number;
  partGroupId?: string;
  requestedPartItemId?: string;
  initialPositionMsOverride?: number;
  danmakuEnabled?: boolean;
  seriesName?: string;
  seasonNumber?: number;
  episodeNumber?: number;
  year?: number;
  tmdbId?: string;
  fileName?: string;
  fileSize?: number;
}

/** 构建流式播放请求时的可选附加参数。 */
export interface StreamPlaybackBuildExtras {
  preferredAudioLang?: string;
  preferredAudioIndex?: number;
  preferredSubLang?: string;
  preferredExternalSubUrl?: string;
  disableSubtitles?: boolean;
  queue?: HarmonyQueueItem[];
  queueIndex?: number;
  overrideResumeMs?: number;
  /** 显式要求从 00:00 重新开始播放，忽略服务端与本地断点。 */
  forceRestartFromZero?: boolean;
  overrideArtworkUrl?: string;
}

/** 只匹配目标路径，避免签名参数中的文件名误触发。 */
export function isIsoTarget(raw?: string): boolean {
  const path = (raw ?? '').split(/[?#]/)[0];
  try { return /\.iso$/i.test(decodeURIComponent(path)); } catch { return false; }
}

/** 原生播放器释放带租约的本机播放流。 */
export function closeLocalPlaybackStream(request: HarmonyPlaybackRequest | null): void {
  const token = request?.localStreamToken;
  if (token) {
    RustCoreBridge.deviceSmbJson(JSON.stringify({ operation: 'close', token })).catch(() => {});
  }
}

/** 8 档标准倍速数值数组（含 2.5x 与 3.0x）。 */
export const HARMONY_SPEED_VALUES: number[] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0];

/** 8 档标准倍速展示文案数组。 */
export const HARMONY_SPEED_LABELS: string[] = ['0.5x', '0.75x', '1.0x', '1.25x', '1.5x', '2.0x', '2.5x', '3.0x'];

/** `1.0x` 在 8 档倍速数组中的下标。 */
export const DEFAULT_AUDIO_SPEED_INDEX: number = 2;

/** `2.0x` 在 8 档倍速数组中的下标（用于长按二倍速加速）。 */
export const BOOST_2X_SPEED_INDEX: number = 5;

/** 将毫秒格式化为 `MM:SS` 或 `H:MM:SS`。 */
export function formatMediaDurationMs(ms: number): string {
  if (!Number.isFinite(ms) || ms <= 0) {
    return '00:00';
  }
  const totalSec = Math.floor(ms / 1000);
  const hrs = Math.floor(totalSec / 3600);
  const mins = Math.floor((totalSec % 3600) / 60);
  const secs = totalSec % 60;
  const pad = (n: number): string => String(n).padStart(2, '0');
  if (hrs > 0) {
    return `${hrs}:${pad(mins)}:${pad(secs)}`;
  }
  return `${pad(mins)}:${pad(secs)}`;
}

/** 将秒数偏移格式化为带正负号的提示文案（如 `+15s`、`-10s`）。 */
export function formatSignedDeltaSec(deltaSec: number): string {
  const rounded = Math.round(deltaSec);
  if (rounded >= 0) {
    return `+${rounded}s`;
  }
  return `${rounded}s`;
}

/** 为给定播放请求生成稳定的本地断点持久化键。 */
export function buildPlaybackResumeKey(req: HarmonyPlaybackRequest): string {
  const media = mediaResumeKey(req);
  if (!media || req.remotePlaylistId === undefined) { return media; }
  return JSON.stringify(['disc-title', media, req.remotePlaylistId]);
}

/** 各版本沿用已有正片续播键，未授权的用户切换不再生成本地断点。 */
function mediaResumeKey(req: HarmonyPlaybackRequest): string {
  const itemId = (req.itemId ?? '').trim();
  const srv = (req.server ?? '').trim();
  if (itemId.length > 0 && !itemId.startsWith('file.')) {
    if (req.isSessionBound) {
      const repo = MoviePilotRepository.shared();
      if (req.playbackOwner !== undefined && repo.settingsSessionGeneration() !== req.playbackOwner) { return ''; }
      return JSON.stringify(['server', repo.currentServerUrl().split(/[?#]/)[0], repo.currentUserName(),
        srv, itemId, req.mediaSourceId ?? '']);
    }
    return srv.length > 0 ? `ms:${srv}:${itemId}` : `ms::_:${itemId}`;
  }
  const fd = (req.fdPath ?? '').trim();
  if (fd.length > 0) {
    return `fd:${fd}`;
  }
  const u = req.url.trim();
  if (u.length > 0) {
    const qIdx = u.indexOf('?');
    return `url:${qIdx >= 0 ? u.substring(0, qIdx) : u}`;
  }
  return '';
}

/** 判断语言代码或轨道标题是否属于中文（简/繁/国/粤）。 */
export function isChineseLanguageTrack(language: string, label: string): boolean {
  const lang = language.trim().toLowerCase();
  const lbl = label.trim().toLowerCase();
  if (
    lang === 'zh' ||
    lang === 'chi' ||
    lang === 'zho' ||
    lang === 'cmn' ||
    lang === 'chs' ||
    lang === 'cht' ||
    lang === 'yue' ||
    lang.startsWith('zh-') ||
    lang.startsWith('zh_')
  ) {
    return true;
  }
  return (
    lbl.includes('中文') ||
    lbl.includes('简体') ||
    lbl.includes('繁体') ||
    lbl.includes('简中') ||
    lbl.includes('繁中') ||
    lbl.includes('中字') ||
    lbl.includes('chinese') ||
    lbl.includes('chs') ||
    lbl.includes('cht')
  );
}

/** 判断请求头字典是否包含至少一个非空键值。 */
export function hasNonEmptyHeaders(headers?: Record<string, string>): boolean {
  if (!headers) {
    return false;
  }
  const keys = Object.keys(headers);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    if (k.length > 0 && (headers[k] ?? '').length > 0) {
      return true;
    }
  }
  return false;
}

/** 将服务端返回的 `MpExternalSubtitle[]` 转换为播放器统一 `HarmonySubtitleOption[]`。 */
export function mapExternalSubtitlesToOptions(subtitles: MpExternalSubtitle[]): HarmonySubtitleOption[] {
  const result: HarmonySubtitleOption[] = [];
  for (let i = 0; i < subtitles.length; i++) {
    const sub = subtitles[i];
    if (!sub.url || sub.url.trim().length === 0) {
      continue;
    }
    result.push({
      id: `ext_${sub.subtitleId || String(sub.index)}_${i}`,
      label: sub.label || `外挂字幕 ${i + 1}`,
      language: sub.language || '',
      format: sub.format || '',
      isExternal: true,
      url: sub.url
    });
  }
  return result;
}

/** 由 `MpVideoStreamInfo` 组装完整 `HarmonyPlaybackRequest`，确保鉴权头、字幕、断点与元数据零遗漏。 */
export function buildPlaybackRequestFromStreamInfo(
  stream: MpVideoStreamInfo,
  fallbackTitle: string,
  fallbackSubtitle: string,
  extras?: StreamPlaybackBuildExtras
): HarmonyPlaybackRequest {
  const isAudio = stream.mediaType === 'audio';
  const title = stream.title.trim().length > 0 ? stream.title : fallbackTitle;
  const artist = stream.artist.trim();
  const album = stream.album.trim();
  let subtitle = fallbackSubtitle;
  if (isAudio && (artist.length > 0 || album.length > 0)) {
    subtitle = artist.length > 0 && album.length > 0 ? `${artist} · ${album}` : (artist || album);
  }
  const forceZero = extras?.forceRestartFromZero === true;
  // 自有库取流返回的是该用户最新进度，零表示从头播放，不能被旧页面快照覆盖；显式从头播放时强制归零。
  const resumeMs = forceZero
    ? 0
    : (stream.serverType !== 'local' && extras?.overrideResumeMs !== undefined && extras.overrideResumeMs > 0
      ? extras.overrideResumeMs
      : stream.resumePositionMs);
  const artwork = (extras?.overrideArtworkUrl && extras.overrideArtworkUrl.length > 0)
    ? extras.overrideArtworkUrl
    : stream.artworkUrl;
  return {
    url: stream.contentUrl,
    headers: stream.headers,
    proxyFallbackUrl: stream.proxyFallbackUrl,
    proxyFallbackHeaders: stream.proxyFallbackHeaders,
    activeRouteKind: stream.activeRouteKind,
    fallbackRoutes: stream.fallbackRoutes,
    title: title,
    subtitle: subtitle,
    artist: artist,
    album: album,
    artworkUrl: artwork,
    isAudio: isAudio,
    lyricsUrl: stream.lyricsUrl,
    itemId: stream.itemId,
    server: stream.server,
    serverType: stream.serverType,
    mediaSourceId: stream.mediaSourceId,
    playSessionId: stream.playSessionId,    playbackLease: stream.playbackLease,
    progressSyncMode: stream.progressSyncMode,
    resumePositionMs: resumeMs,
    initialPositionMsOverride: forceZero ? 0 : undefined,
    subtitles: mapExternalSubtitlesToOptions(stream.subtitles),
    chapters: stream.chapters ?? [],
    preferredAudioLang: extras?.preferredAudioLang,
    preferredAudioIndex: extras?.preferredAudioIndex,
    preferredSubLang: extras?.preferredSubLang,
    preferredExternalSubUrl: extras?.preferredExternalSubUrl,
    disableSubtitles: extras?.disableSubtitles,
    isSessionBound: true,
    queue: extras?.queue,
    queueIndex: extras?.queueIndex,
    danmakuEnabled: stream.danmakuEnabled,
    seriesName: stream.seriesName,
    seasonNumber: stream.seasonNumber,
    episodeNumber: stream.episodeNumber,
    year: stream.year,
    tmdbId: stream.tmdbId,
    isoHint: isIsoTarget(stream.strmUrl),
    probeDisc: !!stream.strmUrl,
    fileName: stream.fileName,
    fileSize: stream.fileSize
  };
}

/** 累计位置对应的实际队列下标和段内时间。 */
export interface MultipartSeekTarget {
  queueIndex: number;
  positionMs: number;
}

/** 分卷展示时间轴，独立于解码、服务端上报与本地断点。 */
export class MultipartPlaybackTimeline {
  queueIndices: number[];
  durations: number[];
  index: number;
  offsetMs: number;
  durationMs: number;

  /** 汇总已知段长，并保存当前段之前的累计偏移。 */
  constructor(indices: number[], durations: number[], index: number) {
    this.queueIndices = indices;
    this.durations = durations;
    this.index = index;
    this.offsetMs = durations.slice(0, index).reduce((sum: number, value: number) => sum + value, 0);
    this.durationMs = durations.reduce((sum: number, value: number) => sum + value, 0);
  }

  /** 只有当前作品所有段长已知时才启用累计时间轴。 */
  static from(request: HarmonyPlaybackRequest, currentDurationMs: number): MultipartPlaybackTimeline | null {
    const group = request.partGroupId;
    const queue = request.queue ?? [];
    if (!group) { return null; }
    const indices: number[] = [];
    const durations: number[] = [];
    for (let i = 0; i < queue.length; i++) {
      if (queue[i].partGroupId !== group) { continue; }
      indices.push(i);
      durations.push(i === request.queueIndex && currentDurationMs > 0 ? currentDurationMs : (queue[i].durationMs ?? 0));
    }
    const index = indices.indexOf(request.queueIndex ?? 0);
    if (indices.length < 2 || index < 0 || durations.some((value: number) => value <= 0)) { return null; }
    return new MultipartPlaybackTimeline(indices, durations, index);
  }

  /** 将累计位置映射为目标段，边界归下一段。 */
  target(positionMs: number): MultipartSeekTarget {
    let remaining = Math.min(this.durationMs, Math.max(0, positionMs));
    for (let i = 0; i < this.durations.length; i++) {
      if (remaining < this.durations[i] || i === this.durations.length - 1) {
        return { queueIndex: this.queueIndices[i], positionMs: remaining };
      }
      remaining -= this.durations[i];
    }
    return { queueIndex: this.queueIndices[0], positionMs: 0 };
  }
}

/** 分卷发现失败时保留原有单文件播放，不能让可选详情请求阻断起播。 */
async function loadMultipartDetail(itemId: string, server: string): Promise<MpMediaServerDetail | null> {
  try { return await MoviePilotRepository.shared().fetchMediaServerDetail(itemId, server); }
  catch { return null; }
}

/** 起播前读取所选版本的完整分卷，把当前作品替换为各段并保留相邻剧集。 */
export async function expandMultipartPlayback(request: HarmonyPlaybackRequest): Promise<HarmonyPlaybackRequest | null> {
  const itemId = request.itemId ?? '';
  if (request.isAudio || request.isSessionBound === false || !itemId || request.partGroupId || /^(file[.:]|local:|external:)/.test(itemId)) { return request; }
  const repository = MoviePilotRepository.shared();
  const base = request.editionDetail?.itemId === itemId ? request.editionDetail :
    await loadMultipartDetail(itemId, request.server ?? '');
  if (!base) { return request.requestedPartItemId ? null : request; }
  request.editionOptions = base.mediaSources ?? [];
  const detailId = multipartDetailItemId(itemId, request.mediaSourceId ?? '', base.serverType);
  const detail = detailId === base.itemId ? base : await loadMultipartDetail(detailId, request.server ?? '');
  const parts = playableMediaParts(detail?.parts);
  if (parts.length === 0) { return request.requestedPartItemId ? null : request; }
  const selected = request.requestedPartItemId
    ? parts.findIndex((part) => part.itemId === request.requestedPartItemId) : 0;
  if (selected < 0) { return null; }
  const server = detail?.server || request.server || '';
  const entries: HarmonyQueueItem[] = parts.map((part, index: number): HarmonyQueueItem => ({
    itemId: part.itemId, title: `${request.title} · 第 ${index + 1} 段`, subtitle: part.name,
    server: server, artworkUrl: request.artworkUrl, mediaSourceId: part.mediaSourceId,
    durationMs: part.durationMs, partGroupId: `${server}:${detailId}`
  }));
  const queue = (request.queue ?? []).slice();
  const baseIndex = Math.max(0, Math.min(request.queueIndex ?? 0, Math.max(0, queue.length - 1)));
  const last = entries[entries.length - 1];
  last.seriesItemId = queue[baseIndex]?.seriesItemId;
  last.remainingSeasons = queue[baseIndex]?.remainingSeasons;
  queue.splice(baseIndex, queue.length > 0 ? 1 : 0, ...entries);
  const part = parts[selected];
  const stream = await repository.fetchVideoStreamInfo(part.itemId, server, part.mediaSourceId ?? '');
  if (!stream) { return null; }
  const next = buildPlaybackRequestFromStreamInfo(stream, entries[selected].title, entries[selected].subtitle ?? '', {
    queue: queue, queueIndex: baseIndex + selected, overrideArtworkUrl: request.artworkUrl,
    preferredAudioIndex: selected === 0 ? request.preferredAudioIndex : undefined,
    preferredAudioLang: request.preferredAudioLang, preferredSubLang: request.preferredSubLang,
    preferredExternalSubUrl: selected === 0 ? request.preferredExternalSubUrl : undefined,
    disableSubtitles: request.disableSubtitles
  });
  next.title = entries[selected].title;
  next.playbackOwner = request.playbackOwner;
  next.editionProfile = request.editionProfile;
  next.preferredEmbeddedSubIndex = selected === 0 ? request.preferredEmbeddedSubIndex : undefined;
  next.editionLabel = request.editionLabel;
  next.manualAudio = selected === 0 && request.manualAudio === true;
  next.manualSubtitle = selected === 0 && request.manualSubtitle === true;
  next.partGroupId = entries[selected].partGroupId;
  next.initialPositionMsOverride = request.initialPositionMsOverride;
  return next;
}
