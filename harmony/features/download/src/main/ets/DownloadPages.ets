import {
  RustCoreBridge,
  MoviePilotRepository,
  MpResourceItem,
  ResourceSearchBusinessError,
  ResourceSearchStreamProgress,
  MpDownloadTask,
  DownloadTarget,
  DownloadClient,
  DownloadSourcePlan,
  DownloadTaskSettings,
  editableDownload,
  MpSiteItem,
  MpServiceConfig,
  MpDirectoryConfig,
  MpStorageConfig,
  findStorage,
  storageDirectoryUri,
  formatByteSize
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  NativeAdaptiveBadge,
  NativeAdaptivePill,
  NativeBackHeader,
  HarmonySheetHeader,
  HarmonyEntityLogo,
  HarmonyEntityLogoPill,
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyThemeColors,
  HarmonySkeletonHost,
  HarmonySkeletonBlock,
  HarmonyCardGridSkeleton,
  HarmonyFormInputRow,
  HarmonyFormToggleRow,
  HarmonyFormMultilineRow,
  HarmonyFormSectionHeader,
  harmonyText,
  mpOnAccentText,
  mpPrimaryText,
  mpSecondaryText,
  HarmonyDynamicLight,
  HarmonyBottomNavScrollBridge
} from '@moviepilot/design_system';

const SORT_MODES: string[][] = [
  ['seeders', '做种最多'],
  ['size', '体积最大'],
  ['pubdate', '最新发布'],
  ['site', '站点排序']
];

interface ResourceFacetOptionsSnapshot {
  sites: string[];
  promotions: string[];
  resolutions: string[];
  labels: string[];
  editions: string[];
  videoEncodes: string[];
  seasons: string[];
  resourceTypes: string[];
  audioEncodes: string[];
  teams: string[];
}

interface ResourceFacetDimSpec {
  key: string;
  title: string;
  sheetTitle: string;
}

const RESOURCE_FACET_DIMS: ResourceFacetDimSpec[] = [
  { key: 'site', title: '站点', sheetTitle: '结果站点' },
  { key: 'promo', title: '促销', sheetTitle: '促销优惠' },
  { key: 'res', title: '分辨率', sheetTitle: '分辨率' },
  { key: 'label', title: '字幕/标签', sheetTitle: '字幕与标签' },
  { key: 'edition', title: '版本', sheetTitle: '质量版本' },
  { key: 'encode', title: '编码', sheetTitle: '视频编码' },
  { key: 'season', title: '季集', sheetTitle: '季集' },
  { key: 'type', title: '来源', sheetTitle: '资源来源' },
  { key: 'audio', title: '音轨', sheetTitle: '音频编码' },
  { key: 'team', title: '制作组', sheetTitle: '制作组' }
];

/**
 * 鸿蒙「站点资源」页（对齐 iOS 多选站点、Rust 9 维筛选分组与真实下载器/保存目录选择）：
 * - 关键词搜索 + 多选站点弹窗（展示真实 `/api/v1/site/icon/{id}` 图标）；
 * - 委托 `RustCoreBridge.filterAndGroupResources` 执行多维过滤排序；
 * - 推送下载弹窗支持选择已配置的下载器与目标保存目录（`POST /api/v1/download/add`）。
 */
@Component
export struct HarmonyResourceSearchPage {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_HEIGHT_VP) windowHeightVp: number = 892;
  @Prop initialKeyword: string = '';
  @State private keyword: string = '';
  @State private sites: MpSiteItem[] = [];
  @State private siteScopeMode: string = 'default'; // default | all | custom
  @State private selectedSiteIds: number[] = [];
  @State private resources: MpResourceItem[] = [];
  @State private loading: boolean = true;
  @State private streamingSearch: boolean = false;
  @State private streamProgressText: string = '';
  @State private streamProgressValue: number = -1;
  @State private streamTotalCount: number = 0;
  @State private streamFilteredEmptyMessage: string = '';
  @State private searchError: string = '';
  private searchRevision: number = 0;
  private activeStreamCancel: (() => void) | null = null;
  @State private notice: string = '';
  @State private noticeIsError: boolean = false;
  @State private visibleLimit: number = 80;

  // 排序与 9 维 + 季集连续多选筛选（对齐 #67）
  @State private sortKey: string = 'seeders';
  @State private filterSites: string[] = [];
  @State private filterResolutions: string[] = [];
  @State private filterPromos: string[] = [];
  @State private filterEditions: string[] = [];
  @State private filterQualities: string[] = [];
  @State private filterEncodes: string[] = [];
  @State private filterAudioEncodes: string[] = [];
  @State private filterTeams: string[] = [];
  @State private filterLabels: string[] = [];
  @State private filterSeasons: string[] = [];
  @State private openFacetKey: string = '';

  // 弹层状态
  @State private showSitePopup: boolean = false;
  @State private showSiteSheet: boolean = false;
  @State private showSortSheet: boolean = false;
  @State private showFilterSheet: boolean = false;
  @State private showDownloadSheet: boolean = false;
  @State private selectedItem: MpResourceItem | null = null;
  @State private sameSpecVariants: MpResourceItem[] = [];
  @State private selectedVariantKeys: string[] = [];
  @State private downloaders: MpServiceConfig[] = [];
  @State private directories: MpDirectoryConfig[] = [];
  @State private storages: MpStorageConfig[] = [];
  @State private selectedDownloader: string = '';
  @State private savePath: string = '';
  @State private pushing: boolean = false;

  onBack: () => void = () => {};

  /** 初始化资源与下载目标选项。 */
  aboutToAppear(): void {
    this.keyword = this.initialKeyword;
    this.initData();
  }

  /** 离页后立刻取消在途 SSE 流，旧请求不能改写再次进入时的搜索结果。 */
  aboutToDisappear(): void {
    this.cancelActiveStream();
    this.searchRevision += 1;
  }

  /** 主动撤销当前仍在进行的流式搜索请求。 */
  private cancelActiveStream(): void {
    if (this.activeStreamCancel) {
      try { this.activeStreamCancel(); } catch { /* 忽略已结束流的重复取消 */ }
      this.activeStreamCancel = null;
    }
  }

  /** 下载目录和资源分别完成，慢搜索不影响下载目标初始化。 */
  private async initData(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const search = this.runSearch(this.keyword.trim().length === 0);
    try {
      const res = await Promise.all([
        repo.fetchSites(false, undefined, false, false),
        repo.fetchDownloaders(),
        repo.fetchDirectories(),
        repo.fetchStorages()
      ]);
      this.sites = res[0].filter((s: MpSiteItem) => s.isActive);
      this.downloaders = res[1].filter((d: MpServiceConfig) => d.enabled);
      this.directories = res[2].filter((dir: MpDirectoryConfig) =>
        dir.downloadPath.trim().length > 0 || dir.libraryPath.trim().length > 0
      );
      this.storages = res[3];
      if (this.storages.length === 0) { this.directories = []; }
      if (this.downloaders.length > 0) {
        const def = this.downloaders.find((d: MpServiceConfig) => d.isDefault);
        this.selectedDownloader = def ? def.name : this.downloaders[0].name;
      }
    } catch {
      // 目标信息读取失败时保留已有状态，搜索请求自行反馈。
    }
    await search;
  }

  private resolvedSearchSiteIds(): number[] {
    if (this.siteScopeMode === 'all') {
      return this.sites.map((s: MpSiteItem) => s.id);
    }
    if (this.siteScopeMode === 'custom') {
      return [...this.selectedSiteIds].sort((a: number, b: number) => a - b);
    }
    return [];
  }

  /** 关键词搜索优先通过 SSE 边搜边渲染，自动回退普通接口；仅提交最新请求的结果，失败且未收到新结果时保留此前资源。 */
  private async runSearch(useCache: boolean = false): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.authLifecycleGeneration();
    this.cancelActiveStream();
    const revision = ++this.searchRevision;
    const useStream = !useCache && this.keyword.trim().length > 0;
    const previousResources = this.resources;
    this.loading = true;
    this.streamingSearch = useStream;
    this.streamProgressText = useStream ? '正在搜索站点资源…' : '';
    this.streamProgressValue = -1;
    this.streamTotalCount = 0;
    this.streamFilteredEmptyMessage = '';
    this.searchError = '';
    this.notice = '';
    if (useStream) {
      this.resources = [];
    }
    let receivedAnyUpdate = false;
    try {
      if (useCache) {
        const result = await repo.fetchCachedResources();
        if (revision === this.searchRevision && owner === repo.authLifecycleGeneration()) {
          this.resources = result;
        }
      } else if (useStream) {
        const finalResult = await repo.streamSearchSiteResources(
          this.keyword,
          this.resolvedSearchSiteIds(),
          (snapshot: ResourceSearchStreamProgress<MpResourceItem>) => {
            if (revision !== this.searchRevision || owner !== repo.authLifecycleGeneration()) { return; }
            if (snapshot.items.length > 0 || snapshot.finalResultApplied) {
              receivedAnyUpdate = true;
            }
            this.resources = snapshot.items;
            if (snapshot.progressText.length > 0) {
              this.streamProgressText = snapshot.progressText;
            }
            if (snapshot.progressValue !== null) {
              this.streamProgressValue = Math.max(0, Math.min(100, Math.round(snapshot.progressValue)));
            }
            this.streamTotalCount = Math.max(snapshot.totalItems, snapshot.items.length);
            this.streamFilteredEmptyMessage = snapshot.filteredEmptyMessage;
          },
          (cancel: () => void) => {
            if (revision === this.searchRevision) {
              this.activeStreamCancel = cancel;
            } else {
              cancel();
            }
          }
        );
        if (revision === this.searchRevision && owner === repo.authLifecycleGeneration()) {
          this.resources = finalResult;
          this.streamTotalCount = Math.max(this.streamTotalCount, finalResult.length);
        }
      } else {
        const result = await repo.searchSiteResources(this.keyword, this.resolvedSearchSiteIds());
        if (revision === this.searchRevision && owner === repo.authLifecycleGeneration()) {
          this.resources = result;
        }
      }
    } catch (err) {
      if (revision !== this.searchRevision || owner !== repo.authLifecycleGeneration()) { return; }
      if (err instanceof Error && err.message === 'SSE_CANCELLED') { return; }
      if (err instanceof ResourceSearchBusinessError) {
        this.searchError = err.message.length > 0 ? err.message : '资源搜索失败';
      } else {
        if (useStream && !receivedAnyUpdate && this.resources.length === 0) {
          this.resources = previousResources;
        }
        this.searchError = '资源搜索未完成，请重试';
      }
    } finally {
      if (revision === this.searchRevision && owner === repo.authLifecycleGeneration()) {
        this.loading = false;
        this.streamingSearch = false;
        this.activeStreamCancel = null;
      }
    }
  }

  private sortLabel(): string {
    const found = SORT_MODES.find((m: string[]) => m[0] === this.sortKey);
    return found ? found[1] : '做种最多';
  }

  private activeFilterCount(): number {
    return this.filterSites.length + this.filterResolutions.length +
      this.filterPromos.length + this.filterEditions.length +
      this.filterQualities.length + this.filterEncodes.length +
      this.filterAudioEncodes.length + this.filterTeams.length +
      this.filterLabels.length + this.filterSeasons.length;
  }

  private siteIconForName(siteName: string): string {
    const found = this.sites.find((s: MpSiteItem) => s.name === siteName);
    return found ? found.iconDataUri : '';
  }

  private toggleInList(list: string[], val: string): string[] {
    if (list.includes(val)) {
      return list.filter((x: string) => x !== val);
    }
    return [...list, val];
  }

  private clearAllFilters(): void {
    this.visibleLimit = 80;
    this.filterSites = [];
    this.filterResolutions = [];
    this.filterPromos = [];
    this.filterEditions = [];
    this.filterQualities = [];
    this.filterEncodes = [];
    this.filterAudioEncodes = [];
    this.filterTeams = [];
    this.filterLabels = [];
    this.filterSeasons = [];
  }

  private promotionLabelOf(r: MpResourceItem): string {
    const factors = this.resolvedVolumeFactors(r);
    const dl = factors[0];
    const ul = factors[1];
    if (dl === 0 && ul >= 2) { return '2X免费'; }
    if (dl === 0) { return '免费'; }
    if (Math.abs(dl - 0.5) < 0.01) { return '50%'; }
    if (dl > 0 && dl < 1) { return `${Math.round(dl * 100)}%`; }
    return '普通';
  }

  private resolvedVolumeFactors(r: MpResourceItem): number[] {
    const dl = r.downloadVolumeFactor ?? -1;
    const ul = r.uploadVolumeFactor ?? -1;
    if (dl >= 0 && ul >= 0) {
      return [dl, ul];
    }
    return this.parsePromotionFactors(r.volumeFactor);
  }

  private computeFacetOptions(): ResourceFacetOptionsSnapshot {
    const siteSet = new Set<string>();
    const promoSet = new Set<string>();
    const resSet = new Set<string>();
    const labelSet = new Set<string>();
    const editionSet = new Set<string>();
    const encodeSet = new Set<string>();
    const seasonSet = new Set<string>();
    const typeSet = new Set<string>();
    const audioSet = new Set<string>();
    const teamSet = new Set<string>();

    for (let i = 0; i < this.resources.length; i++) {
      const r = this.resources[i];
      if (r.siteName.trim().length > 0) { siteSet.add(r.siteName.trim()); }
      promoSet.add(this.promotionLabelOf(r));
      if (r.resolution.trim().length > 0) { resSet.add(r.resolution.trim()); }
      const ed = (r.edition ?? '').trim();
      if (ed.length > 0) { editionSet.add(ed); }
      if (r.videoEncode.trim().length > 0) { encodeSet.add(r.videoEncode.trim()); }
      const se = (r.seasonEpisode ?? '').trim();
      if (se.length > 0) { seasonSet.add(se); }
      if (r.resourceType.trim().length > 0) { typeSet.add(r.resourceType.trim()); }
      const au = (r.audioEncode ?? '').trim();
      if (au.length > 0) { audioSet.add(au); }
      const tm = (r.resourceTeam ?? '').trim();
      if (tm.length > 0) { teamSet.add(tm); }
      const lbls = r.labels ?? [];
      for (let k = 0; k < lbls.length; k++) {
        const l = lbls[k].trim();
        if (l.length > 0) { labelSet.add(l); }
      }
    }
    return {
      sites: Array.from(siteSet).sort(),
      promotions: Array.from(promoSet).sort(),
      resolutions: Array.from(resSet).sort(),
      labels: Array.from(labelSet).sort(),
      editions: Array.from(editionSet).sort(),
      videoEncodes: Array.from(encodeSet).sort(),
      seasons: Array.from(seasonSet).sort(),
      resourceTypes: Array.from(typeSet).sort(),
      audioEncodes: Array.from(audioSet).sort(),
      teams: Array.from(teamSet).sort()
    };
  }

  private facetSelectionFor(dimKey: string): string[] {
    if (dimKey === 'site') { return this.filterSites; }
    if (dimKey === 'promo') { return this.filterPromos; }
    if (dimKey === 'res') { return this.filterResolutions; }
    if (dimKey === 'label') { return this.filterLabels; }
    if (dimKey === 'edition') { return this.filterEditions; }
    if (dimKey === 'encode') { return this.filterEncodes; }
    if (dimKey === 'season') { return this.filterSeasons; }
    if (dimKey === 'type') { return this.filterQualities; }
    if (dimKey === 'audio') { return this.filterAudioEncodes; }
    if (dimKey === 'team') { return this.filterTeams; }
    return [];
  }

  private setFacetSelectionFor(dimKey: string, next: string[]): void {
    if (dimKey === 'site') { this.filterSites = next; }
    else if (dimKey === 'promo') { this.filterPromos = next; }
    else if (dimKey === 'res') { this.filterResolutions = next; }
    else if (dimKey === 'label') { this.filterLabels = next; }
    else if (dimKey === 'edition') { this.filterEditions = next; }
    else if (dimKey === 'encode') { this.filterEncodes = next; }
    else if (dimKey === 'season') { this.filterSeasons = next; }
    else if (dimKey === 'type') { this.filterQualities = next; }
    else if (dimKey === 'audio') { this.filterAudioEncodes = next; }
    else if (dimKey === 'team') { this.filterTeams = next; }
  }

  private facetOptionsFor(snapshot: ResourceFacetOptionsSnapshot, dimKey: string): string[] {
    let base: string[] = [];
    if (dimKey === 'site') { base = snapshot.sites; }
    else if (dimKey === 'promo') { base = snapshot.promotions; }
    else if (dimKey === 'res') { base = snapshot.resolutions; }
    else if (dimKey === 'label') { base = snapshot.labels; }
    else if (dimKey === 'edition') { base = snapshot.editions; }
    else if (dimKey === 'encode') { base = snapshot.videoEncodes; }
    else if (dimKey === 'season') { base = snapshot.seasons; }
    else if (dimKey === 'type') { base = snapshot.resourceTypes; }
    else if (dimKey === 'audio') { base = snapshot.audioEncodes; }
    else if (dimKey === 'team') { base = snapshot.teams; }
    const sel = this.facetSelectionFor(dimKey);
    const merged: string[] = [...base];
    for (let i = 0; i < sel.length; i++) {
      if (!merged.includes(sel[i])) {
        merged.push(sel[i]);
      }
    }
    return merged;
  }

  private matchIgnoreCaseSet(selected: string[], value: string): boolean {
    if (selected.length === 0) { return true; }
    const lowerVal = value.trim().toLowerCase();
    return selected.some((s: string) => s.trim().toLowerCase() === lowerVal);
  }

  private applyLocalFilterAndSort(source: MpResourceItem[]): MpResourceItem[] {
    const out = source.filter((r: MpResourceItem) => {
      if (!this.matchIgnoreCaseSet(this.filterSites, r.siteName)) { return false; }
      if (!this.matchIgnoreCaseSet(this.filterResolutions, r.resolution)) { return false; }
      if (!this.matchIgnoreCaseSet(this.filterPromos, this.promotionLabelOf(r))) { return false; }
      if (!this.matchIgnoreCaseSet(this.filterEditions, r.edition ?? '')) { return false; }
      if (!this.matchIgnoreCaseSet(this.filterQualities, r.resourceType)) { return false; }
      if (!this.matchIgnoreCaseSet(this.filterEncodes, r.videoEncode)) { return false; }
      if (!this.matchIgnoreCaseSet(this.filterAudioEncodes, r.audioEncode ?? '')) { return false; }
      if (!this.matchIgnoreCaseSet(this.filterTeams, r.resourceTeam ?? '')) { return false; }
      if (!this.matchIgnoreCaseSet(this.filterSeasons, r.seasonEpisode ?? '')) { return false; }
      if (this.filterLabels.length > 0) {
        const itemLabels = (r.labels ?? []).map((x: string) => x.trim().toLowerCase());
        const ok = this.filterLabels.every((req: string) => itemLabels.includes(req.trim().toLowerCase()));
        if (!ok) { return false; }
      }
      return true;
    });
    const sorted = [...out];
    if (this.sortKey === 'size') {
      sorted.sort((a: MpResourceItem, b: MpResourceItem) => b.sizeBytes - a.sizeBytes);
    } else if (this.sortKey === 'pubdate') {
      sorted.sort((a: MpResourceItem, b: MpResourceItem) => (b.pubdate ?? '').localeCompare(a.pubdate ?? ''));
    } else if (this.sortKey === 'site') {
      sorted.sort((a: MpResourceItem, b: MpResourceItem) => a.siteName.localeCompare(b.siteName));
    } else {
      sorted.sort((a: MpResourceItem, b: MpResourceItem) => b.seeders - a.seeders);
    }
    return sorted;
  }

  private parsePromotionFactors(label: string): number[] {
    const clean = (label || '').trim().toUpperCase();
    if (clean.includes('2X') && (clean.includes('免费') || clean.includes('FREE'))) { return [0.0, 2.0]; }
    if (clean.includes('免费') || clean.includes('FREE')) { return [0.0, 1.0]; }
    if (clean.includes('2X') && clean.includes('50')) { return [0.5, 2.0]; }
    if (clean.includes('50')) { return [0.5, 1.0]; }
    if (clean.includes('30')) { return [0.3, 1.0]; }
    if (clean.includes('2X')) { return [1.0, 2.0]; }
    return [1.0, 1.0];
  }

  private variantKeyOf(item: MpResourceItem): string {
    return `${item.siteName}|${item.title}|${item.enclosure}|${item.sizeBytes}`;
  }

  private collectSameSpecVariants(primary: MpResourceItem): MpResourceItem[] {
    const keyOf = (r: MpResourceItem): string =>
      `${(r.resolution || '').toLowerCase()}|${(r.resourceType || '').toLowerCase()}|${(r.videoEncode || '').toLowerCase()}|${r.title.trim().toLowerCase().slice(0, 32)}`;
    const primarySpec = keyOf(primary);
    const out: MpResourceItem[] = [primary];
    const seen = new Set<string>([this.variantKeyOf(primary)]);
    const pool = this.filteredResources();
    for (let i = 0; i < pool.length; i++) {
      const cand = pool[i];
      const ck = this.variantKeyOf(cand);
      if (!seen.has(ck) && keyOf(cand) === primarySpec) {
        seen.add(ck);
        out.push(cand);
      }
    }
    return out;
  }

  private filteredResources(): MpResourceItem[] {
    if (this.resources.length === 0) {
      return [];
    }
    const basePool = this.filterSeasons.length === 0
      ? this.resources
      : this.resources.filter((r: MpResourceItem) => this.matchIgnoreCaseSet(this.filterSeasons, r.seasonEpisode ?? ''));
    if (basePool.length === 0) {
      return [];
    }
    if (RustCoreBridge.isNativeLoaded()) {
      try {
        const rustInputs: Record<string, Object>[] = [];
        for (let i = 0; i < basePool.length; i++) {
          const r = basePool[i];
          const factors = this.resolvedVolumeFactors(r);
          const itemObj: Record<string, Object> = {};
          itemObj['id'] = String(i);
          itemObj['title'] = r.title;
          itemObj['site_name'] = r.siteName;
          itemObj['size'] = r.sizeBytes;
          itemObj['seeders'] = r.seeders;
          itemObj['peers'] = r.peers;
          itemObj['resource_pix'] = r.resolution;
          itemObj['resource_type'] = r.resourceType;
          itemObj['edition'] = r.edition ?? '';
          itemObj['video_encode'] = r.videoEncode;
          itemObj['audio_encode'] = r.audioEncode ?? '';
          itemObj['resource_team'] = r.resourceTeam ?? '';
          itemObj['downloadvolumefactor'] = factors[0];
          itemObj['uploadvolumefactor'] = factors[1];
          itemObj['labels'] = r.labels ?? (r.volumeFactor.length > 0 ? [r.volumeFactor] : []);
          itemObj['description'] = r.description;
          itemObj['enclosure'] = r.enclosure;
          rustInputs.push(itemObj);
        }
        const criteriaObj: Record<string, Object> = {};
        if (this.filterSites.length > 0) { criteriaObj['sites'] = this.filterSites; }
        if (this.filterResolutions.length > 0) { criteriaObj['resolutions'] = this.filterResolutions; }
        if (this.filterEditions.length > 0) { criteriaObj['editions'] = this.filterEditions; }
        if (this.filterQualities.length > 0) { criteriaObj['resourceTypes'] = this.filterQualities; }
        if (this.filterEncodes.length > 0) { criteriaObj['videoEncodes'] = this.filterEncodes; }
        if (this.filterAudioEncodes.length > 0) { criteriaObj['audioEncodes'] = this.filterAudioEncodes; }
        if (this.filterTeams.length > 0) { criteriaObj['teams'] = this.filterTeams; }
        if (this.filterPromos.length > 0) { criteriaObj['promotions'] = this.filterPromos; }
        if (this.filterLabels.length > 0) { criteriaObj['labels'] = this.filterLabels; }
        criteriaObj['sortBy'] = this.sortKey === 'size' ? 'sizeDesc' : (this.sortKey === 'site' ? 'site' : 'seeders');

        const outJson = RustCoreBridge.filterAndGroupResources(JSON.stringify(rustInputs), JSON.stringify(criteriaObj));
        const parsed = JSON.parse(outJson) as Record<string, Object>;
        const groupsVal = parsed['groups'];
        if (Array.isArray(groupsVal)) {
          const mapped: MpResourceItem[] = [];
          for (let g = 0; g < groupsVal.length; g++) {
            const grp = groupsVal[g] as Record<string, Object>;
            const grpItems = grp['items'];
            if (Array.isArray(grpItems)) {
              for (let k = 0; k < grpItems.length; k++) {
                const it = grpItems[k] as Record<string, Object>;
                const idx = Number(it['id']);
                if (Number.isFinite(idx) && idx >= 0 && idx < basePool.length) {
                  mapped.push(basePool[idx]);
                }
              }
            }
          }
          if (mapped.length > 0 || Number(parsed['filteredCount']) === 0) {
            // 对发布时间与站点排序补充确定性次级顺序
            if (this.sortKey === 'pubdate' || this.sortKey === 'site') {
              return this.applyLocalFilterAndSort(mapped);
            }
            return mapped;
          }
        }
      } catch {
        // Rust JSON 协议回退至本地等价筛选
      }
    }
    return this.applyLocalFilterAndSort(basePool);
  }

  private hasNonDefaultSiteScope(): boolean {
    return this.siteScopeMode === 'all' || (this.siteScopeMode === 'custom' && this.selectedSiteIds.length > 0);
  }

  private siteScopeLabel(): string {
    if (this.siteScopeMode === 'all') { return '全站 ▾'; }
    if (this.siteScopeMode === 'custom') {
      if (this.selectedSiteIds.length === 0) { return '默认 ▾'; }
      if (this.selectedSiteIds.length === 1) {
        const s = this.sites.find((x: MpSiteItem) => x.id === this.selectedSiteIds[0]);
        return `${s ? s.name : '1站'} ▾`;
      }
      return `${this.selectedSiteIds.length}站 ▾`;
    }
    return '默认 ▾';
  }

  private toggleCustomSearchSite(siteId: number): void {
    let next: number[];
    if (this.siteScopeMode !== 'custom') {
      next = [siteId];
    } else if (this.selectedSiteIds.includes(siteId)) {
      next = this.selectedSiteIds.filter((id: number) => id !== siteId);
    } else {
      next = [...this.selectedSiteIds, siteId];
    }
    this.selectedSiteIds = next;
    this.siteScopeMode = next.length === 0 ? 'default' : 'custom';
  }

  @Builder
  private siteQuickPopupBuilder() {
    Column({ space: 2 }) {
      Row({ space: 8 }) {
        Text('默认（系统设置）')
          .fontSize(14)
          .fontWeight(this.siteScopeMode === 'default' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(mpPrimaryText(this.isDark))
          .layoutWeight(1)
        if (this.siteScopeMode === 'default') {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(14)
            .fontColor([this.accentHex])
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .borderRadius(10)
      .onClick(() => {
        this.siteScopeMode = 'default';
        this.selectedSiteIds = [];
        this.showSitePopup = false;
      })

      Row({ space: 8 }) {
        Text('全部站点')
          .fontSize(14)
          .fontWeight(this.siteScopeMode === 'all' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(mpPrimaryText(this.isDark))
          .layoutWeight(1)
        if (this.siteScopeMode === 'all') {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(14)
            .fontColor([this.accentHex])
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .borderRadius(10)
      .onClick(() => {
        this.siteScopeMode = 'all';
        this.selectedSiteIds = [];
        this.showSitePopup = false;
      })

      if (this.sites.length > 0) {
        Divider().color(HarmonyThemeColors.chipFill(this.isDark)).margin({ top: 2, bottom: 2 })
        Scroll() {
          Column({ space: 2 }) {
            ForEach(this.sites, (s: MpSiteItem) => {
              Row({ space: 8 }) {
                HarmonyEntityLogo({
                  kind: 'site',
                  value: s.name,
                  dataUri: s.iconDataUri,
                  logoSize: 16,
                  cornerRadius: 4
                })
                Text(s.name)
                  .fontSize(14)
                  .fontWeight(this.siteScopeMode === 'custom' && this.selectedSiteIds.includes(s.id)
                    ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1)
                  .layoutWeight(1)
                if (this.siteScopeMode === 'custom' && this.selectedSiteIds.includes(s.id)) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(14)
                    .fontColor([this.accentHex])
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(10)
              .onClick(() => {
                // 勾选具体站点时保持菜单展开支持连续多选（对齐 #67）
                this.toggleCustomSearchSite(s.id);
              })
            }, (s: MpSiteItem) => `site_pop_${s.id}`)
          }
        }
        .constraintSize({ maxHeight: 250 })
        .align(Alignment.Top)
        .scrollBar(BarState.Off)

        Divider().color(HarmonyThemeColors.chipFill(this.isDark)).margin({ top: 2, bottom: 2 })
        Row() {
          Text('展开站点网格面板…')
            .fontSize(12)
            .fontColor(mpSecondaryText(this.isDark))
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .onClick(() => {
          this.showSitePopup = false;
          this.showSiteSheet = true;
        })
      }
    }
    .width(224)
    .padding(6)
  }

  @Builder
  private facetPopupBuilder(dimKey: string, dimTitle: string) {
    Column({ space: 2 }) {
      Scroll() {
        Column({ space: 2 }) {
          ForEach(this.facetOptionsFor(this.computeFacetOptions(), dimKey), (opt: string) => {
            Row({ space: 8 }) {
              if (dimKey === 'site') {
                HarmonyEntityLogo({
                  kind: 'site',
                  value: opt,
                  dataUri: this.siteIconForName(opt),
                  logoSize: 16,
                  cornerRadius: 4
                })
              }
              Text(opt)
                .fontSize(14)
                .fontWeight(this.facetSelectionFor(dimKey).includes(opt) ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(mpPrimaryText(this.isDark))
                .maxLines(1)
                .layoutWeight(1)
              if (this.facetSelectionFor(dimKey).includes(opt)) {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize(14)
                  .fontColor([this.accentHex])
              }
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 9, bottom: 9 })
            .borderRadius(10)
            .onClick(() => {
              // 保持筛选项弹窗展开以支持连续多选（对齐 #67）
              const current = this.facetSelectionFor(dimKey);
              this.setFacetSelectionFor(dimKey, this.toggleInList(current, opt));
            })
          }, (opt: string) => `facet_${dimKey}_${opt}`)
        }
      }
      .constraintSize({ maxHeight: 260 })
      .align(Alignment.Top)
      .scrollBar(BarState.Off)

      if (this.facetSelectionFor(dimKey).length > 0) {
        Divider().color(HarmonyThemeColors.chipFill(this.isDark)).margin({ top: 2, bottom: 2 })
        Row() {
          Text(`清空${dimTitle}`)
            .fontSize(13)
            .fontColor('#E84855')
            .fontWeight(FontWeight.Medium)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .borderRadius(10)
        .onClick(() => {
          this.setFacetSelectionFor(dimKey, []);
          this.openFacetKey = '';
        })
      }
    }
    .width(210)
    .padding(6)
  }

  /** 预设值固定实例，避免相同路径跨账号混选，库目录回退使用对应目标存储。 */
  private directoryTargetPath(dir: MpDirectoryConfig): string {
    const hasDownload = dir.downloadPath.trim().length > 0;
    return storageDirectoryUri(this.storages, hasDownload ? dir.storage : dir.libraryStorage,
      hasDownload ? dir.downloadPath.trim() : dir.libraryPath.trim());
  }

  /** 下载预设图标取实际路径所属的提供方类型。 */
  private directoryProvider(dir: MpDirectoryConfig): string {
    const reference = dir.downloadPath.trim().length > 0 ? dir.storage : dir.libraryStorage;
    return findStorage(this.storages, reference)?.type || reference;
  }

  /** 预设显示账号名和原始目录，内部提交 URI 不作为面向用户的长 ID 标签。 */
  private directoryTitle(dir: MpDirectoryConfig): string {
    const hasDownload = dir.downloadPath.trim().length > 0;
    const reference = hasDownload ? dir.storage : dir.libraryStorage;
    const name = findStorage(this.storages, reference)?.name || reference;
    return `${dir.name || '目录'} · ${name} (${hasDownload ? dir.downloadPath : dir.libraryPath})`;
  }

  @Builder
  sitePickerSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '选择搜索站点',
        cancelText: '关闭',
        actionText: this.siteScopeMode === 'all' ? '默认' : '全站',
        onCancel: () => { this.showSiteSheet = false; },
        onAction: () => {
          if (this.siteScopeMode === 'all') {
            this.siteScopeMode = 'default';
            this.selectedSiteIds = [];
          } else {
            this.siteScopeMode = 'all';
            this.selectedSiteIds = [];
          }
        }
      })

      Row({ space: 8 }) {
        NativeAdaptivePill({
          title: '默认（系统设置）',
          selected: this.siteScopeMode === 'default',
          onTap: () => {
            this.siteScopeMode = 'default';
            this.selectedSiteIds = [];
          }
        })
        NativeAdaptivePill({
          title: '全部站点',
          selected: this.siteScopeMode === 'all',
          onTap: () => {
            this.siteScopeMode = 'all';
            this.selectedSiteIds = [];
          }
        })
      }
      .width('100%')

      Text(this.siteScopeMode === 'all'
        ? '支持多选站点 · 当前：全部站点（覆盖默认搜索范围）'
        : (this.siteScopeMode === 'custom' && this.selectedSiteIds.length > 0
          ? `支持多选站点 · 当前已选 ${this.selectedSiteIds.length} 个站点`
          : '支持多选站点 · 当前：默认（遵循系统设置范围）'))
        .fontSize(12)
        .fontColor(mpSecondaryText(this.isDark))
        .width('100%')

      Scroll() {
        if (this.loading && this.sites.length === 0) {
          HarmonySkeletonHost({ loadingLabel: '正在加载搜索站点列表' }) {
            Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
              ForEach([82, 96, 72, 88, 102, 76, 86, 74], (pillW: number, idx: number) => {
                HarmonySkeletonBlock({
                  blockWidth: pillW,
                  blockHeight: 34,
                  cornerRadius: 17,
                  tone: idx === 0 ? 'block' : 'subtle'
                })
              }, (_pillW: number, idx: number) => `site_pill_sk_${idx}`)
            }
            .padding({ bottom: 16 })
          }
        } else {
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            ForEach(this.sites, (s: MpSiteItem) => {
              HarmonyEntityLogoPill({
                kind: 'site',
                value: s.name,
                dataUri: s.iconDataUri,
                title: s.name,
                selected: this.siteScopeMode === 'custom' && this.selectedSiteIds.includes(s.id),
                onTap: () => {
                  this.toggleCustomSearchSite(s.id);
                }
              })
            }, (s: MpSiteItem) => `res_site_${s.id}`)
          }
          .padding({ bottom: 16 })
        }
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)

      Button(this.keyword.trim().length > 0 ? '应用并搜索' : '应用并浏览')
        .width('100%').height(46).borderRadius(23)
        .backgroundColor(this.accentHex).fontColor(mpOnAccentText(this.accentHex)).fontWeight(FontWeight.Bold)
        .onClick(() => {
          this.showSiteSheet = false;
          this.runSearch();
        })
    }.padding(20).width('100%').height('100%')
  }

  @Builder
  sortSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '排序方式',
        cancelText: '关闭',
        onCancel: () => { this.showSortSheet = false; }
      })
      Scroll() {
        Column({ space: 10 }) {
          ForEach(SORT_MODES, (m: string[]) => {
            Column() {
              CinematicPanel({ panelPadding: 14, cornerRadius: 16, interactive: true }) {
                Row() {
                  Text(m[1]).fontSize(15).fontWeight(this.sortKey === m[0] ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.sortKey === m[0] ? this.accentHex : mpPrimaryText(this.isDark)).layoutWeight(1)
                  if (this.sortKey === m[0]) {
                    SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([this.accentHex])
                  }
                }.width('100%')
              }
            }
            .width('100%')
            .onClick(() => {
              this.sortKey = m[0];
              this.showSortSheet = false;
            })
          }, (m: string[]) => m[0])
        }
        .width('100%')
        .padding({ bottom: 16 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }

  @Builder
  filterSheetBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '全部筛选条件',
        cancelText: '关闭',
        actionText: '清空全部',
        onCancel: () => { this.showFilterSheet = false; },
        onAction: () => { this.clearAllFilters(); }
      })

      Scroll() {
        Column({ space: 14 }) {
          ForEach(RESOURCE_FACET_DIMS, (dim: ResourceFacetDimSpec) => {
            if (this.facetOptionsFor(this.computeFacetOptions(), dim.key).length > 0) {
              Column({ space: 8 }) {
                Row() {
                  Text(`${dim.sheetTitle}（可多选）`)
                    .fontSize(13)
                    .fontColor(mpSecondaryText(this.isDark))
                    .layoutWeight(1)
                  if (this.facetSelectionFor(dim.key).length > 0) {
                    Text(`清空 (${this.facetSelectionFor(dim.key).length})`)
                      .fontSize(12)
                      .fontColor('#E84855')
                      .fontWeight(FontWeight.Medium)
                      .onClick(() => { this.setFacetSelectionFor(dim.key, []); })
                  }
                }
                .width('100%')

                Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
                  ForEach(this.facetOptionsFor(this.computeFacetOptions(), dim.key), (opt: string) => {
                    if (dim.key === 'site') {
                      HarmonyEntityLogoPill({
                        kind: 'site',
                        value: opt,
                        dataUri: this.siteIconForName(opt),
                        title: opt,
                        selected: this.facetSelectionFor(dim.key).includes(opt),
                        onTap: () => {
                          this.setFacetSelectionFor(dim.key, this.toggleInList(this.facetSelectionFor(dim.key), opt));
                        }
                      })
                    } else {
                      NativeAdaptivePill({
                        title: opt,
                        selected: this.facetSelectionFor(dim.key).includes(opt),
                        onTap: () => {
                          this.setFacetSelectionFor(dim.key, this.toggleInList(this.facetSelectionFor(dim.key), opt));
                        }
                      })
                    }
                  }, (opt: string) => `fs_${dim.key}_${opt}`)
                }
                .width('100%')
              }
              .width('100%')
            }
          }, (dim: ResourceFacetDimSpec) => `sheet_dim_${dim.key}`)

          if (this.resources.length === 0 && this.activeFilterCount() === 0) {
            Text('当前暂无可筛选结果，请先输入关键词或选择站点浏览。')
              .fontSize(13)
              .fontColor(mpSecondaryText(this.isDark))
              .width('100%')
          }
        }.padding({ bottom: 16 })
      }.align(Alignment.Top).scrollBar(BarState.Off).layoutWeight(1)

      Button(this.loading ? '查看筛选结果' : `查看 ${this.filteredResources().length} 条结果`)
        .width('100%').height(46).borderRadius(23)
        .backgroundColor(this.accentHex).fontColor(mpOnAccentText(this.accentHex)).fontWeight(FontWeight.Bold)
        .onClick(() => { this.showFilterSheet = false; })
    }.padding(20).width('100%').height('100%')
  }

  @Builder
  downloadConfirmBuilder() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: '添加下载任务',
        cancelText: '取消',
        onCancel: () => { this.showDownloadSheet = false; }
      })

      Scroll() {
        Column({ space: 12 }) {
          if (this.selectedItem) {
            CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
              Column({ space: 4 }) {
                Text(this.selectedItem.title)
                  .fontSize(14).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                  .maxLines(3).width('100%')
                Row({ space: 6 }) {
                  HarmonyEntityLogo({
                    kind: 'site',
                    value: this.selectedItem.siteName,
                    dataUri: this.siteIconForName(this.selectedItem.siteName),
                    logoSize: 15,
                    cornerRadius: 4
                  })
                  Text(`${this.selectedItem.siteName} · ${formatByteSize(this.selectedItem.sizeBytes)} · 做种 ${this.selectedItem.seeders}`)
                    .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }.width('100%')
              }.alignItems(HorizontalAlign.Start)
            }
          }

          if (this.sameSpecVariants.length > 1) {
            Row() {
              Text(`选择同规格站点源（已选 ${this.selectedVariantKeys.length}/${this.sameSpecVariants.length}）`)
                .fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark))
              Blank()
              NativeAdaptivePill({
                title: this.selectedVariantKeys.length === this.sameSpecVariants.length ? '仅选主源' : '全选',
                selected: this.selectedVariantKeys.length === this.sameSpecVariants.length,
                onTap: () => {
                  if (this.selectedVariantKeys.length === this.sameSpecVariants.length) {
                    const first = this.sameSpecVariants[0];
                    this.selectedVariantKeys = first ? [this.variantKeyOf(first)] : [];
                  } else {
                    this.selectedVariantKeys = this.sameSpecVariants.map((v: MpResourceItem) => this.variantKeyOf(v));
                  }
                }
              })
            }.width('100%')

            Column({ space: 6 }) {
              ForEach(this.sameSpecVariants, (variant: MpResourceItem) => {
                Row({ space: 8 }) {
                  HarmonyEntityLogo({
                    kind: 'site',
                    value: variant.siteName,
                    dataUri: this.siteIconForName(variant.siteName),
                    logoSize: 18,
                    cornerRadius: 5
                  })
                  Column({ space: 2 }) {
                    Text(`${variant.siteName}${variant.volumeFactor ? ' · ' + variant.volumeFactor : ''}`)
                      .fontSize(13).fontWeight(FontWeight.Bold).fontColor(mpPrimaryText(this.isDark))
                    Text(`${formatByteSize(variant.sizeBytes)} · 做种 ${variant.seeders}`)
                      .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                  Text(this.selectedVariantKeys.includes(this.variantKeyOf(variant)) ? '✓' : '○')
                    .fontSize(15).fontWeight(FontWeight.Bold)
                    .fontColor(this.selectedVariantKeys.includes(this.variantKeyOf(variant)) ? this.accentHex : mpSecondaryText(this.isDark))
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .borderRadius(12)
                .backgroundColor(this.selectedVariantKeys.includes(this.variantKeyOf(variant))
                  ? HarmonyThemeColors.chipFill(this.isDark)
                  : Color.Transparent)
                .onClick(() => {
                  const key = this.variantKeyOf(variant);
                  if (this.selectedVariantKeys.includes(key)) {
                    if (this.selectedVariantKeys.length > 1) {
                      this.selectedVariantKeys = this.selectedVariantKeys.filter((k: string) => k !== key);
                    }
                  } else {
                    this.selectedVariantKeys = [...this.selectedVariantKeys, key];
                  }
                })
              }, (variant: MpResourceItem) => this.variantKeyOf(variant))
            }.width('100%')
          }

          Text('选择下载器').fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            HarmonyEntityLogoPill({
              kind: 'downloader',
              value: 'downloader',
              title: '默认下载器',
              selected: this.selectedDownloader.length === 0,
              onTap: () => { this.selectedDownloader = ''; }
            })
            ForEach(this.downloaders, (dl: MpServiceConfig) => {
              HarmonyEntityLogoPill({
                kind: 'downloader',
                value: dl.type || dl.name,
                title: dl.name,
                selected: this.selectedDownloader === dl.name,
                onTap: () => { this.selectedDownloader = dl.name; }
              })
            }, (dl: MpServiceConfig) => dl.name)
          }.width('100%')

          Text('选择目标目录').fontSize(12).fontWeight(FontWeight.Medium).fontColor(mpSecondaryText(this.isDark)).width('100%')
          Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 8, unit: 1 }, cross: { value: 8, unit: 1 } } }) {
            NativeAdaptivePill({
              title: '自动匹配目录',
              selected: this.savePath.trim().length === 0,
              onTap: () => { this.savePath = ''; }
            })
            ForEach(this.directories, (dir: MpDirectoryConfig, idx: number) => {
              HarmonyEntityLogoPill({
                kind: 'storage',
                value: this.directoryProvider(dir),
                title: this.directoryTitle(dir),
                selected: this.savePath === this.directoryTargetPath(dir),
                onTap: () => { this.savePath = this.directoryTargetPath(dir); }
              })
            }, (dir: MpDirectoryConfig, idx: number) => `dl_dir_${idx}_${dir.name}`)
          }.width('100%')

          CinematicPanel({ panelPadding: 0, cornerRadius: 16 }) {
            HarmonyFormInputRow({
              label: '保存路径',
              value: this.savePath,
              placeholder: '留空遵循目录配置',
              onChange: (v: string) => { this.savePath = v; }
            })
          }
        }
        .width('100%')
        .padding({ bottom: 8 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)

      Button(this.pushing
        ? '推送中…'
        : (this.selectedVariantKeys.length > 1
          ? `批量推送 ${this.selectedVariantKeys.length} 个源至 ${this.selectedDownloader || '默认下载器'}`
          : `推送至 ${this.selectedDownloader || '默认下载器'}`))
        .width('100%').height(46).borderRadius(23)
        .backgroundColor(this.accentHex).fontColor(mpOnAccentText(this.accentHex)).fontWeight(FontWeight.Bold)
        .enabled(!this.pushing)
        .onClick(async () => {
          if (!this.selectedItem) { return; }
          const targets = this.sameSpecVariants.filter((v: MpResourceItem) =>
            this.selectedVariantKeys.includes(this.variantKeyOf(v))
          );
          const list = targets.length > 0 ? targets : [this.selectedItem];
          this.pushing = true;
          let okCount = 0;
          for (let i = 0; i < list.length; i++) {
            const ok = await MoviePilotRepository.shared().pushDownload(list[i], this.selectedDownloader, this.savePath);
            if (ok) { okCount++; }
          }
          this.pushing = false;
          this.showDownloadSheet = false;
          if (list.length === 1) {
            this.noticeIsError = okCount !== 1;
            this.notice = okCount === 1 ? '已成功推送至下载器' : '推送失败，请检查下载器配置';
          } else if (okCount === list.length) {
            this.noticeIsError = false;
            this.notice = `已批量推送 ${okCount} 个源至下载器`;
          } else if (okCount > 0) {
            this.noticeIsError = true;
            this.notice = `已推送 ${okCount}/${list.length} 个源，部分失败`;
          } else {
            this.noticeIsError = true;
            this.notice = '批量推送失败，请检查下载器配置';
          }
        })
    }.padding(20).width('100%').height('100%')
  }

  build() {
    Column({ space: 10 }) {
      NativeBackHeader({
        title: (this.loading && this.resources.length === 0) ? '站点资源' : `站点资源 (${this.filteredResources().length})`,
        onBack: () => this.onBack()
      })

      Row({ space: 8 }) {
        CinematicPanel({ panelPadding: 6, cornerRadius: 20 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(16).fontColor([mpSecondaryText(this.isDark)]).margin({ left: 6 })
            TextInput({ placeholder: '输入关键词，留空可浏览站点', text: this.keyword })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(this.isDark))
              .layoutWeight(1)
              .fontSize(14)
              .fontColor(mpPrimaryText(this.isDark))
              .placeholderColor(mpSecondaryText(this.isDark))
              .backgroundColor(Color.Transparent)
              .onChange((v: string) => { this.keyword = v; })
              .onSubmit(() => this.runSearch())

            Text(this.siteScopeLabel())
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.hasNonDefaultSiteScope() ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark))
              .padding({ left: 9, right: 9, top: 5, bottom: 5 })
              .borderRadius(15)
              .backgroundColor(this.hasNonDefaultSiteScope() ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
              .onClick(() => { this.showSitePopup = !this.showSitePopup; })
              .bindPopup(this.showSitePopup, {
                builder: () => { this.siteQuickPopupBuilder(); },
                placement: Placement.BottomRight,
                popupColor: HarmonyThemeColors.overlayFallback(this.isDark),
                enableArrow: false,
                autoCancel: true,
                onStateChange: (e) => {
                  if (!e.isVisible) {
                    this.showSitePopup = false;
                  }
                }
              })

            Button(this.keyword.trim().length > 0 ? '搜索' : '浏览')
              .height(32).padding({ left: 12, right: 12 }).borderRadius(16)
              .fontSize(13).fontWeight(FontWeight.Medium)
              .backgroundColor(this.accentHex).fontColor(mpOnAccentText(this.accentHex))
              .onClick(() => {
                this.visibleLimit = 80;
                this.runSearch();
              })
          }.width('100%')
        }
      }
      .padding({ left: 16, right: 16 })

      Scroll() {
        Row({ space: 8 }) {
          NativeAdaptivePill({
            title: `排序 · ${this.sortLabel()}`,
            selected: this.sortKey !== 'seeders',
            leadingSymbol: 'sys.symbol.sort',
            onTap: () => { this.showSortSheet = true; }
          })

          NativeAdaptivePill({
            title: this.activeFilterCount() > 0 ? `全部筛选 (${this.activeFilterCount()})` : '全部筛选',
            selected: this.activeFilterCount() > 0,
            leadingSymbol: 'sys.symbol.slider_horizontal_2',
            onTap: () => { this.showFilterSheet = true; }
          })

          if (this.activeFilterCount() > 0) {
            Text('重置')
              .fontSize(12)
              .lineHeight(16)
              .fontColor('#E84855')
              .fontWeight(FontWeight.Medium)
              .constraintSize({ minHeight: 32 })
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(16)
              .backgroundColor(HarmonyThemeColors.softDangerBg(this.isDark))
              .onClick(() => this.clearAllFilters())
          }

          ForEach(RESOURCE_FACET_DIMS, (dim: ResourceFacetDimSpec) => {
            if (this.facetOptionsFor(this.computeFacetOptions(), dim.key).length > 0) {
              Row({ space: 4 }) {
                Text(this.facetSelectionFor(dim.key).length > 0
                  ? `${dim.title} ${this.facetSelectionFor(dim.key).length}`
                  : dim.title)
                  .fontSize(12)
                  .lineHeight(16)
                  .fontWeight(this.facetSelectionFor(dim.key).length > 0 ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.facetSelectionFor(dim.key).length > 0 ? mpOnAccentText(this.accentHex) : mpPrimaryText(this.isDark))
                Text('▾')
                  .fontSize(10)
                  .fontColor(this.facetSelectionFor(dim.key).length > 0 ? mpOnAccentText(this.accentHex) : mpSecondaryText(this.isDark))
              }
              .constraintSize({ minHeight: 32 })
              .padding({ left: 11, right: 10, top: 5, bottom: 5 })
              .borderRadius(16)
              .backgroundColor(this.facetSelectionFor(dim.key).length > 0 || this.openFacetKey === dim.key
                ? (this.facetSelectionFor(dim.key).length > 0 ? this.accentHex : HarmonyThemeColors.chipFill(this.isDark))
                : HarmonyThemeColors.chipFill(this.isDark))
              .onClick(() => {
                this.openFacetKey = this.openFacetKey === dim.key ? '' : dim.key;
              })
              .bindPopup(this.openFacetKey === dim.key, {
                builder: () => { this.facetPopupBuilder(dim.key, dim.title); },
                placement: Placement.Bottom,
                popupColor: HarmonyThemeColors.overlayFallback(this.isDark),
                enableArrow: false,
                autoCancel: true,
                onStateChange: (e) => {
                  if (!e.isVisible && this.openFacetKey === dim.key) {
                    this.openFacetKey = '';
                  }
                }
              })
            }
          }, (dim: ResourceFacetDimSpec) => `bar_dim_${dim.key}`)
        }
        .padding({ left: 16, right: 16 })
      }
      .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
      .scrollBar(BarState.Off)
      .width('100%')

      if (this.notice.length > 0) {
        Text(this.notice)
          .fontSize(12)
          .fontColor(this.noticeIsError ? '#FF453A' : '#34C759')
          .padding({ left: 16, right: 16 })
          .width('100%')
      }
      if (this.searchError.length > 0) {
        Row({ space: 8 }) {
          Text(this.searchError).fontSize(13).fontColor(mpSecondaryText(this.isDark)).layoutWeight(1)
          NativeAdaptivePill({ title: '重试', onTap: () => { this.runSearch(); } })
        }.padding({ left: 16, right: 16 }).width('100%')
      }

      if (this.loading && this.streamingSearch) {
        Row() {
          CinematicPanel({ panelPadding: 12, cornerRadius: 16 }) {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                LoadingProgress()
                  .width(16)
                  .height(16)
                  .color(this.accentHex)
                Text(this.streamProgressText.length > 0 ? this.streamProgressText : '正在搜索站点资源…')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mpPrimaryText(this.isDark))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                if (Math.max(this.streamTotalCount, this.resources.length) > 0) {
                  NativeAdaptiveBadge({
                    text: `已找到 ${Math.max(this.streamTotalCount, this.resources.length)} 个`,
                    tintHex: this.accentHex
                  })
                }
                if (this.streamProgressValue >= 0) {
                  Text(`${this.streamProgressValue}%`)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(mpSecondaryText(this.isDark))
                }
              }.width('100%')

              Progress({
                value: this.streamProgressValue >= 0 ? this.streamProgressValue : 35,
                total: 100,
                type: ProgressType.Linear
              })
                .width('100%')
                .height(4)
                .color(this.accentHex)
                .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
            }.width('100%')
          }
        }
        .padding({ left: 16, right: 16 })
        .width('100%')
      }

      if (this.loading && this.resources.length === 0) {
        HarmonyCardGridSkeleton({
          variant: 'resource',
          fillViewport: true,
          bottomPadding: 40
        })
      } else if (this.filteredResources().length === 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(36).fontColor([mpSecondaryText(this.isDark)])
          if (this.searchError.length === 0) {
            Text(this.streamFilteredEmptyMessage.length > 0 ? this.streamFilteredEmptyMessage : '暂无符合筛选条件的站点资源')
              .fontSize(14)
              .fontColor(mpSecondaryText(this.isDark))
              .textAlign(TextAlign.Center)
              .padding({ left: 24, right: 24 })
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          ForEach(this.filteredResources().slice(0, this.visibleLimit), (row: MpResourceItem, idx: number) => {
            GridItem() {
              Column() {
                CinematicPanel({ panelPadding: 14, cornerRadius: 18, interactive: true }) {
                  Column({ space: 7 }) {
                    Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                      Row({ space: 4 }) {
                        HarmonyEntityLogo({
                          kind: 'site',
                          value: row.siteName,
                          dataUri: this.siteIconForName(row.siteName),
                          logoSize: 13,
                          cornerRadius: 3
                        })
                        Text(row.siteName)
                          .fontSize(11)
                          .lineHeight(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.isDark ? '#E6EAF2' : '#1C1F26')
                      }
                      .padding({ left: 5, right: 7, top: 2.5, bottom: 2.5 })
                      .borderRadius(8)
                      .backgroundColor(this.isDark ? '#26FFFFFF' : '#14000000')
                      .border({ width: 0.6, color: this.isDark ? '#24FFFFFF' : '#1F000000', radius: 8 })

                      if (row.resolution.length > 0) {
                        NativeAdaptiveBadge({ text: row.resolution, tintHex: '#75C7FF' })
                      }
                      if (row.volumeFactor.length > 0) {
                        NativeAdaptiveBadge({ text: row.volumeFactor, tintHex: '#75E6A3' })
                      }
                      if (row.resourceType.length > 0) {
                        NativeAdaptiveBadge({ text: row.resourceType, tintHex: '#8E7BFF' })
                      }
                      if (this.collectSameSpecVariants(row).length > 1) {
                        NativeAdaptiveBadge({ text: `同规格 ${this.collectSameSpecVariants(row).length} 源`, tintHex: '#F29B38' })
                      }
                    }.width('100%')

                    Text(row.title)
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                      .maxLines(2)
                      .width('100%')

                    if (row.videoEncode.length > 0 || row.description.length > 0) {
                      Text([row.videoEncode, row.description].filter((s: string) => s.length > 0).join(' · '))
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                        .maxLines(2)
                        .width('100%')
                    }

                    Row() {
                      Text(formatByteSize(row.sizeBytes)).fontSize(12).fontColor(mpPrimaryText(this.isDark))
                      Text(`  ↑ ${row.seeders}`).fontSize(12).fontWeight(FontWeight.Bold).fontColor('#34C759')
                      if (row.peers > 0) {
                        Text(`  ↓ ${row.peers}`).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                      }
                      Blank()
                      Text('推送下载 ›').fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accentHex)
                    }.width('100%')
                  }
                }
              }
              .width('100%')
              .onClick(() => {
                this.selectedItem = row;
                this.sameSpecVariants = this.collectSameSpecVariants(row);
                this.selectedVariantKeys = [this.variantKeyOf(row)];
                this.showDownloadSheet = true;
              })
            }
          }, (row: MpResourceItem, idx: number) => `${idx}_${row.siteName}_${row.title}`)
        }
        .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
        .columnsGap(12)
        .rowsGap(10)
        .padding({ left: 16, right: 16, bottom: 112 })
        .scrollBar(BarState.Off)
        .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
          HarmonyBottomNavScrollBridge.reportScrollDelta(
            'resources',
            scrollOffset,
            scrollState === ScrollState.Scroll,
            scrollState === ScrollState.Fling
          );
        })
        .onReachStart(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary('resources', 'start');
        })
        .onReachEnd(() => {
          HarmonyBottomNavScrollBridge.reportReachBoundary('resources', 'end');
          const total = this.filteredResources().length;
          if (this.visibleLimit < total) {
            this.visibleLimit = Math.min(total, this.visibleLimit + 80);
          }
        })
        .layoutWeight(1)
      }

      Blank().width(0).height(0).bindSheet($$this.showSiteSheet, this.sitePickerSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showSortSheet, this.sortSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showFilterSheet, this.filterSheetBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: [SheetSize.LARGE],
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
      Blank().width(0).height(0).bindSheet($$this.showDownloadSheet, this.downloadConfirmBuilder(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        detents: HarmonyAdaptiveLayout.adaptiveSheetDetents(this.windowHeightVp),
        preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR,
        dragBar: true,
        showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }
    .width('100%')
    .height('100%')
  }
}

/** 鸿蒙「正在下载」管理页（搭载真实下载器品牌图标，支持暂停/恢复与删除任务）。 */
@Component
export struct HarmonyDownloadsPage {
  @StorageLink(HarmonyAppearanceStore.KEY_LOCALE) locale: string = 'zh-CN';
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_WINDOW_WIDTH_VP) windowWidthVp: number = 412;
  @State private tasks: MpDownloadTask[] = [];
  @State private downloaders: DownloadClient[] = [];
  @State private selectedDownloaderFilter: string = 'all';
  @State private selectedStatusFilter: string = 'all'; // 'all' | 'active' | 'paused'
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private failed: boolean = false;
  @State private notice: string = '';
  @State private busy: boolean = false;
  @State private showEditor: boolean = false;
  @State private editorNotice: string = '';
  @State private mediaCategory: string = '';
  @State private rename: boolean = false;
  @State private draft: Record<string, string> = {};
  private editor?: DownloadTaskSettings;
  private owner: number = -1;
  private generation: number = 0;
  private editingTitle: string = '';
  private pollTimer: number = -1;
  onBack: () => void = () => {};

  /** 通过当前窗口的语言覆盖读取固定文案。 */
  private t(key: string, ...args: (string | number)[]): string {
    return harmonyText(this.locale, this.getUIContext(), key, ...args);
  }

  /** 任务身份在页面出现时绑定账号，旧页面不能主动接管新会话。 */
  aboutToAppear(): void {
    this.owner = MoviePilotRepository.shared().settingsSessionGeneration();
    this.loadDownloads();
    this.startLivePolling();
  }

  /** 让在途回调与系统弹框失去对已退出页面的操作权。 */
  aboutToDisappear(): void {
    this.stopLivePolling();
    this.owner = -1;
    this.generation++;
    this.showEditor = false;
    this.editor = undefined;
    this.draft = {};
    this.tasks = [];
    this.busy = false;
  }

  /** 启动 3.5 秒实时下载进度轮询，离页时立即清理。 */
  private startLivePolling(): void {
    this.stopLivePolling();
    try {
      this.pollTimer = setInterval(() => {
        if (this.owner < 0 || this.busy || this.showEditor) { return; }
        this.loadDownloads(true);
      }, 3500);
    } catch {
      this.pollTimer = -1;
    }
  }

  private stopLivePolling(): void {
    if (this.pollTimer >= 0) {
      try { clearInterval(this.pollTimer); } catch { /* ignore */ }
      this.pollTimer = -1;
    }
  }

  private availableDownloaderNames(): string[] {
    const names: string[] = [];
    for (let i = 0; i < this.tasks.length; i++) {
      const name = (this.tasks[i].downloader ?? '').trim();
      if (name.length > 0 && !names.includes(name)) {
        names.push(name);
      }
    }
    return names;
  }

  private filteredTasks(): MpDownloadTask[] {
    return this.tasks.filter((task: MpDownloadTask) => {
      if (this.selectedDownloaderFilter !== 'all' && task.downloader !== this.selectedDownloaderFilter) {
        return false;
      }
      if (this.selectedStatusFilter === 'active' && this.isPaused(task.state)) {
        return false;
      }
      if (this.selectedStatusFilter === 'paused' && !this.isPaused(task.state)) {
        return false;
      }
      return true;
    });
  }

  /** 保留任务主体，公开品牌信息获取失败不阻塞列表。 */
  private async loadDownloads(silent: boolean = false): Promise<void> {
    if (this.busy || this.showEditor) { return; }
    const repo = MoviePilotRepository.shared();
    const id = ++this.generation;
    if (!silent) {
      this.loading = true;
    }
    try {
      if (this.owner !== repo.settingsSessionGeneration()) { throw new Error('登录已变化'); }
      const result = await Promise.all([repo.fetchDownloads(true), repo.downloadClients().catch((): DownloadClient[] => [])]);
      if (id !== this.generation || this.owner !== repo.settingsSessionGeneration()) { return; }
      this.tasks = result[0];
      this.downloaders = result[1];
      this.failed = false;
    } catch {
      if (id === this.generation && !silent) { this.failed = true; }
    } finally {
      if (id === this.generation) {
        this.loading = false;
        this.refreshing = false;
      }
    }
  }

  /** 没有品牌信息时仍展示实例名。 */
  private resolveDownloaderType(name: string): string {
    const found = this.downloaders.find((item: DownloadClient) => item.name === name);
    return found ? (found.type || found.name) : name;
  }

  /** 兼容两类暂停状态。 */
  private isPaused(state: string): boolean {
    const s = state.toLowerCase();
    return s.includes('pause') || s.includes('stop');
  }

  /** 只用任务原始值构造写入身份。 */
  private target(task: MpDownloadTask): DownloadTarget {
    return { owner: this.owner, downloader: task.downloader, hash: task.hash };
  }

  /** 禁止过期列表、同实例重复行与不具备管理权限的账号写入。 */
  private actionable(task: MpDownloadTask): boolean {
    return !this.loading && !this.failed && !this.busy && !this.showEditor &&
      task.downloader.trim().length > 0 && task.hash.trim().length > 0 &&
      MoviePilotRepository.shared().canManageDownload(this.owner) &&
      this.tasks.filter((row: MpDownloadTask) => row.downloader === task.downloader && row.hash === task.hash).length === 1;
  }

  /** 启停与已确认删除串行执行，成功后按新列表更新卡片。 */
  private async changeTask(task: MpDownloadTask, remove: boolean): Promise<void> {
    if (!this.actionable(task)) { return; }
    const id = ++this.generation;
    this.busy = true;
    const paused = this.isPaused(task.state);
    const repo = MoviePilotRepository.shared();
    let ok = false;
    try {
      ok = await repo.changeDownload(this.target(task), remove ? 'delete' : (paused ? 'start' : 'stop'));
    } catch { ok = false; }
    if (id !== this.generation) { return; }
    this.busy = false;
    if (!repo.canManageDownload(this.owner)) { return; }
    this.notice = ok ? (remove ? '已删除任务和源文件' : (paused ? '已恢复任务' : '已暂停任务')) : '操作失败，请刷新后重试';
    if (ok) { await this.loadDownloads(); }
  }

  /** 删除接口同时移除源文件，需在原列表和账号仍有效时显式确认。 */
  private confirmDelete(task: MpDownloadTask): void {
    if (!this.actionable(task)) { return; }
    const id = this.generation;
    this.getUIContext().showAlertDialog({
      title: this.t('删除下载任务和源文件？'),
      message: this.t('%@ · %@\n源文件将一并删除，此操作无法撤销。', task.downloader, task.title),
      primaryButton: { value: this.t('取消'), action: () => {} },
      secondaryButton: { value: this.t('确认删除'), fontColor: '#E84855', action: () => {
        if (id === this.generation) { this.changeTask(task, true); }
      } }
    });
  }

  /** 展示实时设置，需要公开下载器类型与任务快照同时可用。 */
  private async openEditor(task: MpDownloadTask): Promise<void> {
    if (!this.actionable(task) || !editableDownload(this.target(task))) { return; }
    const id = ++this.generation;
    const repo = MoviePilotRepository.shared();
    this.busy = true;
    this.notice = '';
    try {
      const editor = await repo.downloadSettings(this.target(task));
      if (id !== this.generation || !repo.canManageDownload(this.owner)) { return; }
      this.editor = editor;
      this.editingTitle = task.title;
      this.draft = editor.snapshot();
      this.mediaCategory = '';
      this.rename = false;
      this.editorNotice = '';
      this.showEditor = true;
    } catch {
      if (id === this.generation) { this.notice = '无法读取任务设置，请确认下载器支持并刷新后重试'; }
    } finally {
      if (id === this.generation) { this.busy = false; }
    }
  }

  /** 关闭编辑器时清除输入与待确认的路径，重新读取任务列表。 */
  private closeEditor(): void {
    if (this.busy) { return; }
    this.editor = undefined;
    this.draft = {};
    this.showEditor = false;
    this.loadDownloads();
  }

  /** 记录草稿并同步输入错误，路径变化作废原归类预览。 */
  private editField(key: string, value: string): void {
    if (!this.editor || this.busy) { return; }
    if (key === 'save_path') { this.editor.invalidatePreview(); }
    this.editor.draft[key] = value;
    this.draft = this.editor.snapshot();
  }

  /** 将回执中的操作标识转换为当前表单组名。 */
  private operationTitle(op: string): string {
    switch (op) {
      case 'limits': return this.t('速度与做种');
      case 'category': return this.t('下载器分类');
      case 'save_path': return this.t('保存位置');
      case 'trackers': return 'Tracker';
      default: return this.t('标签');
    }
  }

  /** 只重试未确认项，保留错误输入；成功后刷新任务。 */
  private async saveEditor(): Promise<void> {
    const editor = this.editor;
    if (!editor || this.busy || !this.showEditor) { return; }
    this.busy = true;
    let complete = false;
    try {
      const failures = await MoviePilotRepository.shared().saveDownloadSettings(editor);
      if (this.editor !== editor) { return; }
      this.draft = editor.snapshot();
      if (!failures) { this.editorNotice = '没有需要保存的修改'; }
      else if (failures.length > 0) {
        this.editorNotice = this.t('未确认：%@。请检查后重试',
          failures.map((op: string) => this.operationTitle(op)).join(this.locale === 'en-US' ? ', ' : '、'));
      } else { complete = true; }
    } catch {
      if (this.editor === editor) { this.editorNotice = '未确认保存结果，请检查输入或重新读取任务'; }
    } finally {
      if (this.editor === editor) { this.busy = false; }
    }
    if (complete) { this.notice = '任务设置已保存'; this.closeEditor(); }
  }

  /** 只有用户在系统确认框中核对路径后才执行来源归类。 */
  private async classify(editor: DownloadTaskSettings, plan?: DownloadSourcePlan): Promise<void> {
    if (this.busy || !this.showEditor || this.editor !== editor || editor.pathEdited()) { return; }
    this.busy = true;
    try {
      const result = await MoviePilotRepository.shared().classifyDownload(editor, this.mediaCategory, this.rename, plan);
      if (this.editor !== editor) { return; }
      if (plan) {
        this.draft = editor.snapshot();
        this.editorNotice = '已确认保存位置';
      } else if (!result.changed) { this.editorNotice = '目录无需调整'; }
      else {
        this.getUIContext().showAlertDialog({
          title: this.t('确认执行来源归类？'),
          message: [
            result.resolved ? this.t('分类：%@', result.resolved) : '',
            this.t('当前：%@', result.current),
            this.t('目标：%@', result.target),
            this.rename && result.root ? this.t('根目录：%@', result.root) : ''
          ].filter((line: string) => line.length > 0).join('\n'),
          primaryButton: { value: this.t('取消'), action: () => { editor.invalidatePreview(); } },
          secondaryButton: { value: this.t('确认执行'), action: () => { this.classify(editor, result); } }
        });
      }
    } catch {
      if (this.editor === editor) { this.editorNotice = '归类未确认，请重新预览'; }
    } finally {
      if (this.editor === editor) { this.busy = false; }
    }
  }

  /** 单行字段使用与系统设置页相同的输入行和就近校验。 */
  @Builder
  private input(key: string, title: string, hint: string) {
    HarmonyFormInputRow({ label: title, value: this.draft[key] ?? '', placeholder: hint,
      enabledInput: !this.busy, errorText: this.t(this.editor?.problem(key) ?? ''),
      onChange: (value: string) => this.editField(key, value) })
  }

  /** 多行追加不回填已有的标签和 Tracker。 */
  @Builder
  private appendInput(key: string, title: string, hint: string) {
    HarmonyFormMultilineRow({ label: title, value: this.draft[key] ?? '', placeholder: hint,
      enabledInput: !this.busy, onChange: (value: string) => this.editField(key, value) })
    if (this.editor?.problem(key)) {
      Text(this.t(this.editor?.problem(key) ?? '')).fontColor('#E84855').fontSize(12)
    }
  }

  /** 在原生模态中分组展示下载器支持的字段及来源分类预览。 */
  @Builder
  private editorSheet() {
    Column({ space: 10 }) {
      HarmonySheetHeader({ title: this.t('任务设置'), cancelText: this.t('取消'),
        actionText: this.t('保存'), actionEnabled: !this.busy,
        onCancel: () => this.closeEditor(), onAction: () => { this.saveEditor(); } })
      if (this.editorNotice.length > 0) {
        Text(this.t(this.editorNotice)).fontColor(mpPrimaryText(this.isDark)).fontSize(13)
      }
      Scroll() {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            HarmonyEntityLogo({ kind: 'downloader', value: this.editor?.client ?? '', logoSize: 24, cornerRadius: 6 })
            Text(this.editingTitle).fontSize(14).fontColor(mpPrimaryText(this.isDark)).maxLines(2).layoutWeight(1)
            Text(this.editor?.target.downloader ?? '').fontSize(12).fontColor(mpSecondaryText(this.isDark)).maxLines(1)
          }.width('100%')
          HarmonyFormSectionHeader({ title: this.t('速度与做种') })
          CinematicPanel({ panelPadding: 8 }) {
            Column() {
              this.input('download_limit', this.t('下载限速 (KB/s)'), this.t('0 不限速'))
              this.input('upload_limit', this.t('上传限速 (KB/s)'), this.t('0 不限速'))
              if (this.editor?.supports('ratio_limit')) {
                this.input('ratio_limit', this.t('分享率上限'), this.t('留空不修改'))
                this.input('seeding_time_limit', this.t('做种时长 (分钟)'), this.t('留空不修改'))
              }
            }
          }
          HarmonyFormSectionHeader({ title: this.t('保存位置与分类') })
          CinematicPanel({ panelPadding: 8 }) {
            Column() {
              this.input('save_path', this.t('保存路径'), this.t('下载器路径'))
              if (this.editor?.supports('category')) { this.input('category', this.t('下载器分类'), this.t('留空不修改')) }
              HarmonyFormInputRow({ label: this.t('媒体分类'), value: this.mediaCategory, placeholder: this.t('自动识别'),
                enabledInput: !this.busy, onChange: (value: string) => {
                  this.mediaCategory = value;
                  this.editor?.invalidatePreview();
                } })
              if (this.editor?.client === 'qbittorrent') {
                HarmonyFormToggleRow({ label: this.t('智能重命名根目录'), checked: this.rename, enabledToggle: !this.busy,
                  onChange: (on: boolean) => { this.rename = on; this.editor?.invalidatePreview(); } })
              }
              if (this.draft['save_path'] && this.editor?.pathEdited()) {
                Text(this.t('请先保存或撤销手动修改的路径')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
              } else {
                Button(this.t('预览来源归类')).fontSize(14).backgroundColor(this.accentHex).fontColor(mpOnAccentText(this.accentHex)).enabled(!this.busy)
                  .onClick(() => { if (this.editor) { this.classify(this.editor); } })
              }
            }
          }
          HarmonyFormSectionHeader({ title: this.t('追加内容') })
          CinematicPanel({ panelPadding: 8 }) {
            Column() {
              this.appendInput('tags', this.t('新增标签'), this.t('逗号或换行分隔'))
              if (this.editor?.supports('trackers')) { this.appendInput('trackers', this.t('新增 Tracker'), this.t('每行一个地址')) }
            }
          }
        }.width('100%').padding({ bottom: 32 })
      }.layoutWeight(1)
    }.height('100%').width('100%').padding({ left: 16, right: 16, top: 8 })
  }

  /** 长按动作与卡片复用相同权限、确认与写入流程。 */
  @Builder
  private downloadTaskMenuBuilder(task: MpDownloadTask) {
    Menu() {
      if (this.actionable(task)) {
        if (editableDownload(this.target(task))) {
          MenuItem({ content: this.t('任务设置') }).onClick(() => { this.openEditor(task); })
        }
        MenuItem({ content: this.t('删除下载任务') }).contentFontColor('#E84855').onClick(() => this.confirmDelete(task))
      }
    }
  }

  /** 以实例、哈希和刷新代次区分同名任务及其新状态。 */
  build() {
    Column({ space: 12 }) {
      NativeBackHeader({
        title: (this.loading && this.tasks.length === 0) ? this.t('下载管理') : this.t('下载管理 (%d)', this.tasks.length),
        backAccessibility: this.t('返回上一级'),
        onBack: () => this.onBack()
      })

      if (this.notice.length > 0) {
        Text(this.t(this.notice)).fontSize(12).fontColor(mpPrimaryText(this.isDark)).padding({ left: 16, right: 16 }).width('100%')
      }

      if (this.tasks.length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            NativeAdaptivePill({ title: this.t('全部'), selected: this.selectedStatusFilter === 'all', onTap: () => { this.selectedStatusFilter = 'all'; } })
            NativeAdaptivePill({ title: this.t('下载中'), selected: this.selectedStatusFilter === 'active', onTap: () => { this.selectedStatusFilter = 'active'; } })
            NativeAdaptivePill({ title: this.t('已暂停'), selected: this.selectedStatusFilter === 'paused', onTap: () => { this.selectedStatusFilter = 'paused'; } })
            if (this.availableDownloaderNames().length > 1) {
              NativeAdaptivePill({
                title: this.t('全部下载器'),
                selected: this.selectedDownloaderFilter === 'all',
                onTap: () => { this.selectedDownloaderFilter = 'all'; }
              })
              ForEach(this.availableDownloaderNames(), (dlName: string) => {
                NativeAdaptivePill({
                  title: dlName,
                  selected: this.selectedDownloaderFilter === dlName,
                  onTap: () => { this.selectedDownloaderFilter = dlName; }
                })
              }, (dlName: string) => `dlf_${dlName}`)
            }
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal).align(Alignment.Start)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      if (this.loading && this.tasks.length === 0) {
        HarmonyCardGridSkeleton({
          variant: 'download',
          fillViewport: true,
          bottomPadding: 40
        })
      } else if (this.failed) {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column() {
              Button(this.t('读取失败，点击重试')).onClick(() => { this.loadDownloads(); })
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        }
        .onRefreshing(() => { this.loadDownloads(); })
        .layoutWeight(1)
      } else if (this.tasks.length === 0) {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Column() {
              CinematicPanel({ panelPadding: 28, cornerRadius: 20 }) {
                Column({ space: 10 }) {
                  SymbolGlyph($r('sys.symbol.arrow_down_circle')).fontSize(42).fontColor([mpSecondaryText(this.isDark)])
                  Text(this.t('当前没有正在进行的下载任务')).fontSize(15).fontWeight(FontWeight.Medium).fontColor(mpPrimaryText(this.isDark))
                  Text(this.t('从站点资源或订阅命中推送后将在此实时显示进度。')).fontSize(12).fontColor(mpSecondaryText(this.isDark))
                }
                .width('100%')
                .alignItems(HorizontalAlign.Center)
              }
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .padding({ left: 16, right: 16, top: 20, bottom: 40 })
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        }
        .onRefreshing(() => { this.loadDownloads(); })
        .layoutWeight(1)
      } else {
        Refresh({ refreshing: $$this.refreshing }) {
          Grid() {
          ForEach(this.filteredTasks(), (task: MpDownloadTask) => {
            GridItem() {
              Column() {
              CinematicPanel({ panelPadding: 15, cornerRadius: 18, interactive: true }) {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    HarmonyEntityLogo({
                      kind: 'downloader',
                      value: this.resolveDownloaderType(task.downloader),
                      logoSize: 22,
                      cornerRadius: 6
                    })
                    Text(task.title).fontSize(15).fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark)).maxLines(2).layoutWeight(1)
                    if (task.downloader.length > 0) {
                      NativeAdaptiveBadge({ text: task.downloader, tintHex: this.accentHex })
                    }
                  }.width('100%')

                  Progress({ value: task.progress, total: 100, type: ProgressType.Linear })
                    .color(this.accentHex).backgroundColor(HarmonyThemeColors.chipFill(this.isDark))

                  Row() {
                    Text(`↓ ${task.dlspeed}  ↑ ${task.upspeed}`).fontSize(12).fontColor('#34C759')
                    Blank()
                    Text(`${task.progress.toFixed(1)}% · ${formatByteSize(task.sizeBytes)}`)
                      .fontSize(12).fontColor(mpSecondaryText(this.isDark))
                  }.width('100%')

                  if (this.actionable(task)) {
                    Row({ space: 10 }) {
                      Blank()
                      Button(this.t(this.isPaused(task.state) ? '恢复' : '暂停'))
                        .height(34).padding({ left: 14, right: 14 }).borderRadius(17).fontSize(12)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark)).fontColor(mpPrimaryText(this.isDark))
                        .onClick(() => { this.changeTask(task, false); })
                      Button() {
                        SymbolGlyph($r('sys.symbol.dot_grid_2x2'))
                          .fontSize(15)
                          .fontColor([mpPrimaryText(this.isDark)])
                      }
                        .width(40)
                        .height(34)
                        .borderRadius(17)
                        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
                        .accessibilityText(this.t('更多任务操作'))
                        .bindMenu(this.downloadTaskMenuBuilder(task))
                    }.width('100%')
                  }
                }
              }
              }
              .width('100%')
              .bindContextMenu(this.downloadTaskMenuBuilder(task), ResponseType.LongPress)
            }
          }, (task: MpDownloadTask, index: number) => JSON.stringify([String(this.generation), task.downloader, task.hash, String(index)]))
        }
            .columnsTemplate(HarmonyAdaptiveLayout.cardGridTemplate(HarmonyAdaptiveLayout.effectiveContentWidth(this.windowWidthVp)))
            .columnsGap(12)
            .rowsGap(12)
            .padding({ left: 16, right: 16, bottom: 112 })
            .scrollBar(BarState.Off)
            .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
              HarmonyBottomNavScrollBridge.reportScrollDelta(
                'downloads',
                scrollOffset,
                scrollState === ScrollState.Scroll,
                scrollState === ScrollState.Fling
              );
            })
            .onReachStart(() => {
              HarmonyBottomNavScrollBridge.reportReachBoundary('downloads', 'start');
            })
            .onReachEnd(() => {
              HarmonyBottomNavScrollBridge.reportReachBoundary('downloads', 'end');
            })
            .width('100%')
            .height('100%')
        }
        .onRefreshing(() => {
          this.loadDownloads();
        })
        .layoutWeight(1)
      }
      Blank().width(0).height(0).bindSheet($$this.showEditor, this.editorSheet(), HarmonyDynamicLight.sheetOptions(this.isDark, {
        onWillDismiss: (action: DismissSheetAction) => {
          if (!this.busy) { action.dismiss(); this.closeEditor(); }
        },
        detents: [SheetSize.LARGE], preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
        blurStyle: BlurStyle.COMPONENT_REGULAR, dragBar: true, showClose: false,
        backgroundColor: HarmonyThemeColors.overlayFallback(this.isDark)
      }))
    }.width('100%').height('100%')
  }
}
