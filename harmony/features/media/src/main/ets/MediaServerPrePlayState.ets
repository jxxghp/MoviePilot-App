import {
  MpMediaServerSource,
  MpMediaTrackOption
} from '@moviepilot/core_rust_bridge';
import { isChineseLanguageTrack } from '@moviepilot/media_player';

/**
 * 单条媒体服务器条目的播前版本、音轨与字幕预选快照。
 */
export interface HarmonyPrePlaySelection {
  mediaSourceId: string;
  audioOrdinal: number;
  subKey: string;
}

/**
 * 面向起播请求的已解析版本与轨道参数，严格绑定至对应目标条目。
 */
export interface HarmonyResolvedPrePlay {
  source: MpMediaServerSource;
  mediaSourceId: string;
  preferredAudioIndex: number | undefined;
  preferredAudioLang: string | undefined;
  preferredSubLang: string | undefined;
  preferredEmbeddedSubIndex?: number;
  selectedSubIdHint: string;
  disableSubtitles: boolean;
  manualAudio: boolean;
  manualSubtitle: boolean;
}

/**
 * 鸿蒙媒体服务器详情页播前多版本与音轨/字幕选择状态：
 * 按条目 `itemId` 独立缓存媒体源列表与用户已选轨道，确保分集起播携带所选 `media_source_id`
 * 且绝不将条目 A 的媒体源或音轨/字幕串传给条目 B。
 */
export class HarmonyMediaServerPrePlayState {
  private ownItemId: string = '';
  private ownSources: MpMediaServerSource[] = [];
  private previewedEpisodeId: string = '';
  private episodeSourcesById: Map<string, MpMediaServerSource[]> = new Map<string, MpMediaServerSource[]>();
  private selectionsByItemId: Map<string, HarmonyPrePlaySelection> = new Map<string, HarmonyPrePlaySelection>();
  private audioSelections: Set<string> = new Set<string>();
  private subtitleSelections: Set<string> = new Set<string>();
  private userConfirmedVersionItemIds: Set<string> = new Set<string>();

  /** 切换作品详情时重置全部缓存状态。 */
  reset(): void {
    this.ownItemId = '';
    this.ownSources = [];
    this.previewedEpisodeId = '';
    this.episodeSourcesById.clear();
    this.selectionsByItemId.clear();
    this.userConfirmedVersionItemIds.clear();
    this.audioSelections.clear();
    this.subtitleSelections.clear();
  }

  /** 当前播前选择区归属的条目 ID（自带媒体源时为条目自身，否则为当前预览分集）。 */
  activeOwnerItemId(): string {
    if (this.ownSources.length > 0) {
      return this.ownItemId;
    }
    return this.previewedEpisodeId;
  }

  /** 当前播前选择区展示的候选媒体源列表。 */
  activeSources(): MpMediaServerSource[] {
    if (this.ownSources.length > 0) {
      return this.ownSources;
    }
    if (this.previewedEpisodeId.length === 0) {
      return [];
    }
    return this.episodeSourcesById.get(this.previewedEpisodeId) ?? [];
  }

  /** 当前活跃媒体源在候选列表中的索引。 */
  activeSourceIndex(): number {
    const sources = this.activeSources();
    if (sources.length === 0) {
      return 0;
    }
    const ownerId = this.activeOwnerItemId();
    const sel = ownerId.length > 0 ? this.selectionsByItemId.get(ownerId) : undefined;
    if (sel && sel.mediaSourceId.length > 0) {
      const idx = sources.findIndex((s: MpMediaServerSource) => s.id === sel.mediaSourceId);
      if (idx >= 0) {
        return idx;
      }
    }
    return 0;
  }

  /** 当前活跃媒体源对象。 */
  activeSource(): MpMediaServerSource | null {
    const sources = this.activeSources();
    if (sources.length === 0) {
      return null;
    }
    const idx = this.activeSourceIndex();
    return idx >= 0 && idx < sources.length ? sources[idx] : sources[0];
  }

  /** 当前活跃条目的轨道预选快照。 */
  activeSelection(): HarmonyPrePlaySelection | null {
    const ownerId = this.activeOwnerItemId();
    if (ownerId.length === 0) {
      return null;
    }
    return this.selectionsByItemId.get(ownerId) ?? null;
  }

  /** 返回指定条目已缓存的媒体源列表。 */
  cachedSources(itemId: string): MpMediaServerSource[] | undefined {
    if (this.ownSources.length > 0 && itemId === this.ownItemId) {
      return this.ownSources;
    }
    return this.episodeSourcesById.get(itemId);
  }

  /** 应用主详情条目媒体源；保留同条目仍然有效的已选版本。 */
  applyDetail(itemId: string, mediaSources: MpMediaServerSource[], preferZhSub: boolean, recommended: number = 0): void {
    this.ownItemId = itemId;
    this.ownSources = mediaSources;
    if (mediaSources.length > 0) {
      this.reconcileSelection(itemId, mediaSources, preferZhSub, recommended);
    }
  }

  /** 更新当前活跃预览分集 ID（如切换季或点击另一集），保留其他分集已缓存的版本选择。 */
  setPreviewedEpisodeId(episodeId: string): void {
    this.previewedEpisodeId = episodeId;
  }

  /** 写入指定分集的完整媒体源列表并按需激活为当前预览分集；保留已有效的用户选择。 */
  applyEpisodeSources(
    episodeId: string,
    sources: MpMediaServerSource[],
    activate: boolean,
    preferZhSub: boolean,
    recommended: number = 0
  ): void {
    this.episodeSourcesById.set(episodeId, sources);
    if (activate) {
      this.previewedEpisodeId = episodeId;
    }
    if (sources.length > 0) {
      this.reconcileSelection(episodeId, sources, preferZhSub, recommended);
    } else {
      this.selectionsByItemId.delete(episodeId);
    }
  }

  /** 为目标条目（默认当前活跃条目）切换版本，并基于新媒体源重算音轨与字幕默认选择。 */
  selectSource(
    sourceId: string,
    preferZhSub: boolean,
    targetItemId?: string
  ): HarmonyPrePlaySelection | null {
    const ownerId = (targetItemId && targetItemId.length > 0) ? targetItemId : this.activeOwnerItemId();
    if (ownerId.length === 0) {
      return null;
    }
    const sources = this.cachedSources(ownerId) ?? [];
    const candidate = sources.find((s: MpMediaServerSource) => s.id === sourceId);
    if (!candidate) {
      return null;
    }
    const updated = HarmonyMediaServerPrePlayState.defaultSelectionFor(candidate, preferZhSub);
    this.selectionsByItemId.set(ownerId, updated);
    this.audioSelections.delete(ownerId);
    this.subtitleSelections.delete(ownerId);
    this.userConfirmedVersionItemIds.add(ownerId);
    return updated;
  }

  /** 为目标条目（默认当前活跃条目）更新音轨预选。 */
  selectAudio(audioOrdinal: number, preferZhSub: boolean, targetItemId?: string): void {
    const ownerId = (targetItemId && targetItemId.length > 0) ? targetItemId : this.activeOwnerItemId();
    if (ownerId.length === 0) {
      return;
    }
    const source = this.resolvedSource(ownerId);
    if (!source) {
      return;
    }
    const current = this.selectionsByItemId.get(ownerId)
      ?? HarmonyMediaServerPrePlayState.defaultSelectionFor(source, preferZhSub);
    this.audioSelections.add(ownerId);
    this.selectionsByItemId.set(ownerId, {
      mediaSourceId: source.id,
      audioOrdinal: audioOrdinal,
      subKey: current.subKey
    });
  }

  /** 为目标条目（默认当前活跃条目）更新字幕预选。 */
  selectSubKey(subKey: string, preferZhSub: boolean, targetItemId?: string): void {
    const ownerId = (targetItemId && targetItemId.length > 0) ? targetItemId : this.activeOwnerItemId();
    if (ownerId.length === 0) {
      return;
    }
    const source = this.resolvedSource(ownerId);
    if (!source) {
      return;
    }
    const current = this.selectionsByItemId.get(ownerId)
      ?? HarmonyMediaServerPrePlayState.defaultSelectionFor(source, preferZhSub);
    this.subtitleSelections.add(ownerId);
    this.selectionsByItemId.set(ownerId, {
      mediaSourceId: source.id,
      audioOrdinal: current.audioOrdinal,
      subKey: subKey
    });
  }

  /** 判断点击某分集起播前是否应弹出多版本选择半模态。 */
  shouldPromptVersionPicker(episodeId: string, wasAlreadyActivePreview: boolean): boolean {
    const sources = this.cachedSources(episodeId) ?? [];
    if (sources.length <= 1) {
      return false;
    }
    return !wasAlreadyActivePreview && !this.userConfirmedVersionItemIds.has(episodeId);
  }

  /** 解析指定起播条目的有效版本与轨道参数；未缓存目标媒体源时返回 null，避免串用其他条目的 `media_source_id`。 */
  resolvePlayback(targetItemId: string, preferZhSub: boolean): HarmonyResolvedPrePlay | null {
    if (targetItemId.length === 0) {
      return null;
    }
    const sources = this.cachedSources(targetItemId) ?? [];
    if (sources.length === 0) {
      return null;
    }
    const existing = this.selectionsByItemId.get(targetItemId);
    const matched = (existing && existing.mediaSourceId.length > 0)
      ? sources.find((s: MpMediaServerSource) => s.id === existing.mediaSourceId)
      : undefined;
    const source = matched ?? sources[0];
    const sel = (matched && existing)
      ? existing
      : HarmonyMediaServerPrePlayState.defaultSelectionFor(source, preferZhSub);

    let preferredAudioIndex: number | undefined = undefined;
    let preferredAudioLang: string | undefined = undefined;
    let preferredSubLang: string | undefined = undefined;
    let preferredEmbeddedSubIndex: number | undefined = undefined;
    let selectedSubIdHint: string = '';
    const disableSubtitles = sel.subKey === 'off';

    if (sel.audioOrdinal >= 0 && sel.audioOrdinal < source.audioTracks.length) {
      preferredAudioIndex = sel.audioOrdinal;
      preferredAudioLang = source.audioTracks[sel.audioOrdinal].language;
    }
    if (!disableSubtitles && sel.subKey.startsWith('sub_')) {
      const subOrd = parseInt(sel.subKey.substring(4), 10);
      if (Number.isFinite(subOrd)) {
        const st = source.subtitleTracks.find((t: MpMediaTrackOption) => t.ordinal === subOrd)
          ?? (subOrd >= 0 && subOrd < source.subtitleTracks.length ? source.subtitleTracks[subOrd] : undefined);
        if (st) {
          preferredSubLang = st.language || st.label;
          selectedSubIdHint = st.subtitleId;
          if (!st.isExternal) { preferredEmbeddedSubIndex = st.index; }
        }
      }
    }

    return {
      source: source,
      mediaSourceId: source.id,
      preferredAudioIndex: preferredAudioIndex,
      preferredAudioLang: preferredAudioLang,
      preferredSubLang: preferredSubLang,
      preferredEmbeddedSubIndex: preferredEmbeddedSubIndex,
      selectedSubIdHint: selectedSubIdHint,
      manualAudio: this.audioSelections.has(targetItemId),
      manualSubtitle: this.subtitleSelections.has(targetItemId),
      disableSubtitles: disableSubtitles
    };
  }

  /** 基于目标媒体源与中文优先偏好计算默认音轨和字幕选择。 */
  static defaultSelectionFor(source: MpMediaServerSource, preferZhSub: boolean): HarmonyPrePlaySelection {
    const defAudio = source.audioTracks.findIndex((t: MpMediaTrackOption) => t.isDefault);
    const audioOrdinal = defAudio >= 0 ? defAudio : 0;

    let subKey: string = 'auto';
    if (source.subtitleTracks.length > 0) {
      if (preferZhSub) {
        const zhHit = source.subtitleTracks.find(
          (t: MpMediaTrackOption) => isChineseLanguageTrack(t.language, t.label)
        );
        if (zhHit) {
          subKey = `sub_${zhHit.ordinal}`;
        } else {
          const defSub = source.subtitleTracks.find((t: MpMediaTrackOption) => t.isDefault);
          subKey = defSub ? `sub_${defSub.ordinal}` : `sub_${source.subtitleTracks[0].ordinal}`;
        }
      } else {
        const defSub = source.subtitleTracks.find((t: MpMediaTrackOption) => t.isDefault);
        subKey = defSub ? `sub_${defSub.ordinal}` : `sub_${source.subtitleTracks[0].ordinal}`;
      }
    }
    return {
      mediaSourceId: source.id,
      audioOrdinal: audioOrdinal,
      subKey: subKey
    };
  }

  /** 按当前条目恢复仍有效的媒体源。 */
  private resolvedSource(itemId: string): MpMediaServerSource | null {
    const sources = this.cachedSources(itemId) ?? [];
    if (sources.length === 0) {
      return null;
    }
    const sel = this.selectionsByItemId.get(itemId);
    if (sel && sel.mediaSourceId.length > 0) {
      const matched = sources.find((s: MpMediaServerSource) => s.id === sel.mediaSourceId);
      if (matched) {
        return matched;
      }
    }
    return sources[0];
  }

  /** 旧版本消失时移除其手选标记，禁止把轨道号带到新版本。 */
  private reconcileSelection(
    itemId: string,
    sources: MpMediaServerSource[],
    preferZhSub: boolean,
    recommended: number
  ): void {
    const first = sources[recommended] ?? sources[0];
    if (!first) {
      this.selectionsByItemId.delete(itemId);
      return;
    }
    const existing = this.selectionsByItemId.get(itemId);
    if (existing && existing.mediaSourceId.length > 0 &&
      sources.some((s: MpMediaServerSource) => s.id === existing.mediaSourceId)) {
      return;
    }
    this.audioSelections.delete(itemId);
    this.subtitleSelections.delete(itemId);
    this.userConfirmedVersionItemIds.delete(itemId);
    this.selectionsByItemId.set(itemId, HarmonyMediaServerPrePlayState.defaultSelectionFor(first, preferZhSub));
  }
}
