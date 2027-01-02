import {
  MoviePilotRepository,
  MpSubscribeItem,
  MpSubscribeOption,
  MpSiteItem,
  MpServiceConfig,
  MpFilterRuleGroup,
  MpDirectoryConfig
} from '@moviepilot/core_rust_bridge';
import {
  CinematicPanel,
  NativeAdaptivePill,
  HarmonySheetHeader,
  HarmonyEntityLogoPill,
  HarmonyThemeColors,
  HarmonyAppearanceStore,
  HarmonyFormDivider,
  HarmonyFormSectionHeader,
  HarmonyFormInputRow,
  HarmonyFormMultilineRow,
  HarmonyFormToggleRow,
  mpPrimaryText,
  mpSecondaryText
} from '@moviepilot/design_system';

const EDITOR_QUALITY_OPTIONS: MpSubscribeOption[] = [
  { value: '', label: '全部' },
  { value: 'Blu-?Ray.+VC-?1|Blu-?Ray.+AVC|UHD.+blu-?ray.+HEVC|MiniBD', label: '蓝光原盘' },
  { value: 'Remux', label: 'Remux' },
  { value: 'Blu-?Ray', label: 'BluRay' },
  { value: 'UHD|UltraHD', label: 'UHD' },
  { value: 'WEB-?DL|WEB-?RIP', label: 'WEB-DL' },
  { value: 'HDTV', label: 'HDTV' },
  { value: '[Hx].?265|HEVC', label: 'H265' },
  { value: '[Hx].?264|AVC', label: 'H264' }
];

const EDITOR_RESOLUTION_OPTIONS: MpSubscribeOption[] = [
  { value: '', label: '全部' },
  { value: '4K|2160p|x2160', label: '4K' },
  { value: '1080[pi]|x1080', label: '1080p' },
  { value: '720[pi]|x720', label: '720p' }
];

const EDITOR_EFFECT_OPTIONS: MpSubscribeOption[] = [
  { value: '', label: '全部' },
  { value: 'Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+', label: '杜比视界' },
  { value: 'Dolby[\\s.]*\\+?Atmos|Atmos', label: '杜比全景声' },
  { value: '[\\s.]+HDR[\\s.]+|HDR10|HDR10\\+', label: 'HDR' },
  { value: '[\\s.]+SDR[\\s.]+', label: 'SDR' }
];

const EDITOR_AUDIO_QUALITY_OPTIONS: MpSubscribeOption[] = [
  { value: '', label: '全部' },
  { value: 'hires', label: 'Hi-Res' },
  { value: 'hires|lossless', label: '无损及以上' },
  { value: 'lossy', label: '有损' }
];

const EDITOR_AUDIO_FORMAT_OPTIONS: MpSubscribeOption[] = [
  { value: '', label: '全部' },
  { value: 'DSD|FLAC|ALAC|APE|WAV|AIFF|PCM', label: '无损格式' },
  { value: 'DSD', label: 'DSD' },
  { value: 'FLAC', label: 'FLAC' },
  { value: 'ALAC', label: 'ALAC' },
  { value: 'APE', label: 'APE' },
  { value: 'WAV', label: 'WAV' },
  { value: 'AIFF', label: 'AIFF' },
  { value: 'PCM', label: 'PCM' },
  { value: 'MP3', label: 'MP3' },
  { value: 'AAC', label: 'AAC' },
  { value: 'OGG', label: 'OGG' },
  { value: 'OPUS', label: 'OPUS' },
  { value: 'WMA', label: 'WMA' }
];

const EDITOR_AUDIO_BITRATE_OPTIONS: MpSubscribeOption[] = [
  { value: '0', label: '不限' },
  { value: '128000', label: '128 kbps' },
  { value: '192000', label: '192 kbps' },
  { value: '256000', label: '256 kbps' },
  { value: '320000', label: '320 kbps' }
];

const EDITOR_AUDIO_BIT_DEPTH_OPTIONS: MpSubscribeOption[] = [
  { value: '0', label: '不限' },
  { value: '16', label: '16-bit' },
  { value: '24', label: '24-bit' },
  { value: '32', label: '32-bit' }
];

const EDITOR_AUDIO_SAMPLE_RATE_OPTIONS: MpSubscribeOption[] = [
  { value: '0', label: '不限' },
  { value: '44100', label: '44.1 kHz' },
  { value: '48000', label: '48 kHz' },
  { value: '88200', label: '88.2 kHz' },
  { value: '96000', label: '96 kHz' },
  { value: '176400', label: '176.4 kHz' },
  { value: '192000', label: '192 kHz' }
];

/** 判断是否需要额外显示已有的非预设值。 */
function hasEditorPreset(options: MpSubscribeOption[], current: string): boolean {
  for (let i = 0; i < options.length; i++) {
    if (options[i].value === current) { return true; }
  }
  return false;
}

/**
 * 可复用的鸿蒙原生订阅规则编辑弹层：
 * - 支持「单条订阅规则编辑」（用于新增订阅后自动弹出 `show_edit_dialog` 或详情页编辑）
 * - 支持「全局默认订阅规则维护」（电影 / 电视剧 / 音乐，含「订阅时弹出更多规则编辑框」开关）
 */
@Component
export struct HarmonySubscribeEditorSheet {
  @StorageProp(MoviePilotRepository.KEY_MUSIC_ENABLE) @Watch('onMusicPolicyChanged') musicEnabled: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#E50914';
  @StorageProp(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE) resourceSearchEnable: boolean = true;

  @Prop item: MpSubscribeItem;
  @Prop isDefaultRule: boolean = false;
  @Prop enableFiles: boolean = false;
  onOpenFiles: (target: MpSubscribeItem) => void = () => {};
  onDismiss: () => void = () => {};
  onDirtyChange: (dirty: boolean) => void = () => {};
  onSaved: (updated: MpSubscribeItem, message: string) => void = () => {};
  onDeleted: (deleted: MpSubscribeItem) => void = () => {};

  @State private edQuality: string = '';
  @State private edResolution: string = '';
  @State private edEffect: string = '';
  @State private customQualityMode: boolean = false;
  @State private customResolutionMode: boolean = false;
  @State private customEffectMode: boolean = false;
  @State private edAudioQuality: string = '';
  @State private edAudioFormat: string = '';
  @State private edMinBitrate: number = 0;
  @State private edMinBitDepth: number = 0;
  @State private edMinSampleRate: number = 0;
  @State private edBestVersion: boolean = false;
  @State private edBestVersionFull: boolean = false;
  @State private edShowEditDialog: boolean = false;
  @State private edKeyword: string = '';
  @State private edTotalEp: string = '';
  @State private edStartEp: string = '';
  @State private edSeason: string = '';
  @State private edEpGroup: string = '';
  @State private edSavePath: string = '';
  @State private edDownloader: string = '';
  @State private edSites: number[] = [];
  @State private edFilterGroups: string[] = [];
  @State private edInclude: string = '';
  @State private edExclude: string = '';
  @State private edMediaCategory: string = '';
  @State private edCustomWords: string = '';
  @State private edSearchImdb: boolean = false;
  @State private edInterval: string | null = null;
  @State private categories: MpSubscribeOption[] = [];
  @State private episodeGroups: MpSubscribeOption[] = [];
  @State private savePathOptions: MpSubscribeOption[] = [];
  @State private allSites: MpSiteItem[] = [];
  @State private allDownloaders: MpServiceConfig[] = [];
  @State private allRuleGroups: MpFilterRuleGroup[] = [];
  @State private showSitePicker: boolean = false;
  @State private showGroupPicker: boolean = false;
  @State private isSaving: boolean = false;
  @State private deletingSubscribe: boolean = false;
  @State private errorTip: string = '';
  private initialDraftSignature: string = '';
  private lastNotifiedDirty: boolean = false;

  /** 首次打开前核对媒体类型，关闭音乐时不发起辅助请求。 */
  aboutToAppear(): void {
    if (!MoviePilotRepository.allowsMediaType(this.item.type)) { this.onDismiss(); return; }
    this.hydrateFromItem();
    if (!this.isDefaultRule) {
      const repo = MoviePilotRepository.shared();
      repo.fetchSubscriptionCategories(this.item.type).then((options: MpSubscribeOption[]) => {
        this.categories = options;
      }).catch(() => { this.categories = []; });
      repo.fetchSubscriptionEpisodeGroups(this.item).then((options: MpSubscribeOption[]) => {
        this.episodeGroups = options;
      }).catch(() => { this.episodeGroups = []; });
    }
    this.loadAuxiliaryOptions().catch(() => {
      this.errorTip = '部分可选项读取失败，保留原有选择';
    });
  }

  /** 撤销已经打开的音乐编辑器，原订阅与草稿不写回服务器。 */
  private onMusicPolicyChanged(): void {
    if (!MoviePilotRepository.allowsMediaType(this.item.type)) { this.onDismiss(); }
  }

  /** 将原订阅完整投影到编辑草稿。 */
  private hydrateFromItem(): void {
    const sub = this.item;
    this.edQuality = MoviePilotRepository.normalizeSubscribeFilterOption('quality', sub.quality ?? '');
    this.edResolution = MoviePilotRepository.normalizeSubscribeFilterOption('resolution', sub.resolution ?? '');
    this.edEffect = MoviePilotRepository.normalizeSubscribeFilterOption('effect', sub.effect ?? '');
    this.edAudioQuality = sub.audioQuality ?? '';
    this.edAudioFormat = sub.audioFormat ?? '';
    this.edMinBitrate = sub.minBitrate ?? 0;
    this.edMinBitDepth = sub.minBitDepth ?? 0;
    this.edMinSampleRate = sub.minSampleRate ?? 0;
    this.edBestVersion = Boolean(sub.bestVersion);
    this.edBestVersionFull = Boolean(sub.bestVersion && sub.bestVersionFull);
    this.edShowEditDialog = Boolean(sub.showEditDialog);
    this.edKeyword = sub.keyword ?? '';
    this.edTotalEp = sub.totalEpisode > 0 ? String(sub.totalEpisode) : '';
    this.edStartEp = (sub.startEpisode ?? 0) > 0 ? String(sub.startEpisode) : '';
    this.edSeason = sub.hasSeason !== false && sub.season >= 0 && sub.type === '电视剧' ? String(sub.season) : '';
    this.edEpGroup = sub.episodeGroup ?? '';
    this.edSavePath = sub.savePath ?? '';
    this.edDownloader = sub.downloader ?? '';
    this.edSites = sub.sites ? [...sub.sites] : [];
    this.edFilterGroups = sub.filterGroups ? [...sub.filterGroups] : [];
    this.edInclude = sub.include ?? '';
    this.edExclude = sub.exclude ?? '';
    this.edMediaCategory = sub.mediaCategory ?? '';
    this.edCustomWords = sub.customWords ?? '';
    this.edSearchImdb = Boolean(sub.searchImdbid);
    this.edInterval = (sub.interval ?? 0) > 0 ? String(sub.interval) : null;
    if (typeof hasEditorPreset === 'function') {
      this.customQualityMode = this.edQuality.length > 0 && !hasEditorPreset(EDITOR_QUALITY_OPTIONS, this.edQuality);
      this.customResolutionMode = this.edResolution.length > 0 && !hasEditorPreset(EDITOR_RESOLUTION_OPTIONS, this.edResolution);
      this.customEffectMode = this.edEffect.length > 0 && !hasEditorPreset(EDITOR_EFFECT_OPTIONS, this.edEffect);
    }
    if (typeof this.draftSignature === 'function') {
      this.initialDraftSignature = this.draftSignature();
    }
    this.lastNotifiedDirty = false;
    if (typeof this.onDirtyChange === 'function') {
      this.onDirtyChange(false);
    }
  }

  /** 生成当前草稿快照，用于判断是否存在未保存变更。 */
  private draftSignature(): string {
    return JSON.stringify([
      this.edQuality,
      this.edResolution,
      this.edEffect,
      this.edAudioQuality,
      this.edAudioFormat,
      this.edMinBitrate,
      this.edMinBitDepth,
      this.edMinSampleRate,
      this.edBestVersion,
      this.edBestVersionFull,
      this.edShowEditDialog,
      this.edKeyword,
      this.edTotalEp,
      this.edStartEp,
      this.edSeason,
      this.edEpGroup,
      this.edSavePath,
      this.edDownloader,
      this.edSites.slice().sort((a: number, b: number) => a - b),
      this.edFilterGroups.slice().sort(),
      this.edInclude,
      this.edExclude,
      this.edMediaCategory,
      this.edCustomWords,
      this.edSearchImdb,
      this.edInterval
    ]);
  }

  /** 判断表单草稿是否相对初始值发生了修改。 */
  private isDirty(): boolean {
    return this.initialDraftSignature.length > 0 && this.draftSignature() !== this.initialDraftSignature;
  }

  /** 将当前未保存状态同步给外层半模态，拦截下拉误关闭。 */
  private syncDirtyState(): void {
    const dirty = this.isDirty();
    if (dirty !== this.lastNotifiedDirty) {
      this.lastNotifiedDirty = dirty;
      this.onDirtyChange(dirty);
    }
  }

  /** 点击取消时如有未保存修改先弹出原生确认弹窗。 */
  private requestDismiss(): void {
    if (this.isSaving || this.deletingSubscribe) { return; }
    if (!this.isDirty()) {
      this.onDirtyChange(false);
      this.onDismiss();
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '放弃未保存的修改？',
      message: '当前订阅规则有未保存的改动，关闭后将会丢失。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '继续编辑',
        action: () => {}
      },
      secondaryButton: {
        value: '放弃修改',
        fontColor: '#E84855',
        action: () => {
          this.lastNotifiedDirty = false;
          this.onDirtyChange(false);
          this.onDismiss();
        }
      }
    });
  }

  /** 编辑音乐订阅和默认规则时只读取音乐订阅范围，并拉取保存路径快捷目录。 */
  private async loadAuxiliaryOptions(): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const ruleGroups = await repo.fetchFilterRuleGroups();
    this.allRuleGroups = ruleGroups;
    if (this.resourceSearchEnable) {
      const sites = await repo.fetchSites(this.item.type === '音乐');
      this.allSites = sites.filter((s: MpSiteItem) => s.isActive);
      const dls = await repo.fetchDownloaders();
      this.allDownloaders = dls.filter((d: MpServiceConfig) => d.enabled);
      const dirs = await repo.fetchDirectories().catch((): MpDirectoryConfig[] => []);
      const pathOpts: MpSubscribeOption[] = [];
      const seenPaths = new Set<string>();
      for (let i = 0; i < dirs.length; i++) {
        const d = dirs[i];
        const rawPath = (d.downloadPath ?? '').trim();
        if (rawPath.length > 0 && !seenPaths.has(rawPath)) {
          seenPaths.add(rawPath);
          const title = (d.name ?? '').trim().length > 0 ? `${d.name.trim()} · ${rawPath}` : rawPath;
          pathOpts.push({ value: rawPath, label: title });
        }
      }
      this.savePathOptions = pathOpts;
    }
  }

  /** 切换当前草稿的站点，不改动全局站点范围。 */
  private toggleSite(siteId: number): void {
    if (this.edSites.includes(siteId)) {
      this.edSites = this.edSites.filter((id: number) => id !== siteId);
    } else {
      this.edSites = [...this.edSites, siteId];
    }
    this.syncDirtyState();
  }

  /** 增删当前草稿里的优先级规则组。 */
  private toggleGroup(name: string): void {
    if (this.edFilterGroups.includes(name)) {
      this.edFilterGroups = this.edFilterGroups.filter((g: string) => g !== name);
    } else {
      this.edFilterGroups = [...this.edFilterGroups, name];
    }
    this.syncDirtyState();
  }

  /** 仅关闭自定义时跟随系统，空输入和超界值不能触发保存。 */
  private validInterval(): boolean {
    if (!this.resourceSearchEnable || this.edInterval === null) { return true; }
    const hours = Number(this.edInterval);
    return /^[0-9]+$/.test(this.edInterval) && hours >= 1 && hours <= 8760;
  }

  /** 空值保留默认语义，不允许将负号、小数或超长数字改写成其它集数。 */
  private validNumber(value: string, maximum: number = 2147483647): boolean {
    return value === '' || (/^[0-9]+$/.test(value) && Number(value) <= maximum);
  }

  /** 旧订阅超过选项范围时仍允许编辑其它字段，改季时限制在 0–100。 */
  private validSeason(): boolean {
    return this.validNumber(this.edSeason, 100) || (this.item.hasSeason !== false && this.edSeason === String(this.item.season));
  }

  /** 提交方法与顶栏使用相同校验，隐藏的默认规则不校验剧集字段。 */
  private validDraft(): boolean {
    return this.validInterval() && (this.isDefaultRule || this.item.type !== '电视剧' ||
      (this.validSeason() && this.validNumber(this.edTotalEp) && this.validNumber(this.edStartEp)));
  }

  /** 从草稿构造单条订阅与默认规则共用的保存数据。 */
  private buildUpdatedItem(): MpSubscribeItem {
    const series = !this.isDefaultRule && this.item.type === '电视剧';
    const parsedTotal = this.edTotalEp.trim().length > 0 ? Number(this.edTotalEp.trim()) : 0;
    const parsedStart = this.edStartEp.trim().length > 0 ? Number(this.edStartEp.trim()) : 0;
    return {
      id: this.item.id,
      name: this.item.name,
      year: this.item.year,
      type: this.item.type,
      season: series ? Number(this.edSeason) : this.item.season,
      hasSeason: series ? this.edSeason.length > 0 : this.item.hasSeason,
      totalEpisode: Number.isFinite(parsedTotal) && parsedTotal >= 0 ? Math.trunc(parsedTotal) : 0,
      lackEpisode: this.item.lackEpisode,
      state: this.item.state,
      posterUrl: this.item.posterUrl,
      backdropUrl: this.item.backdropUrl,
      vote: this.item.vote,
      description: this.item.description,
      savePath: this.resourceSearchEnable ? this.edSavePath.trim() : this.item.savePath,
      quality: this.edQuality,
      resolution: this.edResolution,
      effect: this.edEffect,
      audioQuality: this.edAudioQuality,
      audioFormat: this.item.type === '音乐' ? this.edAudioFormat : this.item.audioFormat,
      minBitrate: this.item.type === '音乐' ? this.edMinBitrate : this.item.minBitrate,
      minBitDepth: this.item.type === '音乐' ? this.edMinBitDepth : this.item.minBitDepth,
      minSampleRate: this.item.type === '音乐' ? this.edMinSampleRate : this.item.minSampleRate,
      bestVersion: this.resourceSearchEnable ? this.edBestVersion : this.item.bestVersion,
      bestVersionFull: this.resourceSearchEnable ? this.edBestVersion && this.edBestVersionFull : this.item.bestVersionFull,
      keyword: this.resourceSearchEnable ? this.edKeyword.trim() : (this.item.keyword ?? ''),
      mediaCategory: this.edMediaCategory.trim(),
      startEpisode: Number.isFinite(parsedStart) && parsedStart >= 0 ? Math.trunc(parsedStart) : 0,
      episodeGroup: this.edEpGroup.trim(),
      mediaSource: this.item.mediaSource,
      mediaId: this.item.mediaId,
      completedEpisode: this.item.completedEpisode,
      note: this.item.note,
      currentPriority: this.item.currentPriority,
      episodePriority: this.item.episodePriority,
      downloader: this.resourceSearchEnable ? this.edDownloader : (this.item.downloader ?? ''),
      sites: this.resourceSearchEnable ? this.edSites : (this.item.sites ?? []),
      filterGroups: this.edFilterGroups,
      include: this.edInclude.trim(),
      exclude: this.edExclude.trim(),
      customWords: this.edCustomWords.trim(),
      searchImdbid: this.resourceSearchEnable ? this.edSearchImdb : Boolean(this.item.searchImdbid),
      showEditDialog: this.edShowEditDialog,
      interval: this.resourceSearchEnable ? Number(this.edInterval ?? 0) : (this.item.interval ?? 0),
      date: this.item.date,
      rawJson: this.item.rawJson
    };
  }

  /** 仅在服务端确认成功后关闭，失败可继续修改原草稿。 */
  private async handleSave(): Promise<void> {
    if (this.isSaving || this.deletingSubscribe || !this.validDraft()) { return; }
    this.isSaving = true;
    this.errorTip = '';
    const updated = this.buildUpdatedItem();
    const repo = MoviePilotRepository.shared();
    try {
      if (this.isDefaultRule) {
        const res = await repo.saveDefaultSubscribeConfig(this.item.type, updated);
        this.isSaving = false;
        if (res.ok) {
          if (typeof this.draftSignature === 'function') {
            this.initialDraftSignature = this.draftSignature();
          }
          this.lastNotifiedDirty = false;
          if (typeof this.onDirtyChange === 'function') {
            this.onDirtyChange(false);
          }
          this.onSaved(updated, res.message);
          this.onDismiss();
        } else {
          this.errorTip = res.message;
        }
      } else {
        const ok = await repo.saveSubscription(updated);
        this.isSaving = false;
        if (ok) {
          if (typeof this.draftSignature === 'function') {
            this.initialDraftSignature = this.draftSignature();
          }
          this.lastNotifiedDirty = false;
          if (typeof this.onDirtyChange === 'function') {
            this.onDirtyChange(false);
          }
          this.onSaved(updated, '订阅规则已更新');
          this.onDismiss();
        } else {
          this.errorTip = '保存订阅规则失败，请稍后重试';
        }
      }
    } catch {
      this.isSaving = false;
      this.errorTip = '保存订阅规则异常，请稍后重试';
    }
  }

  /** 二次确认后才取消现有订阅。 */
  private confirmDelete(): void {
    if (this.isDefaultRule || this.item.id <= 0 || this.deletingSubscribe || this.isSaving) { return; }
    this.getUIContext().showAlertDialog({
      title: '取消订阅',
      message: `确定要取消订阅「${this.item.name}」吗？`,
      autoCancel: true,
      primaryButton: {
        value: '保留订阅',
        action: () => {}
      },
      secondaryButton: {
        value: '取消订阅',
        fontColor: '#E84855',
        action: async () => {
          this.deletingSubscribe = true;
          this.errorTip = '';
          const ok = await MoviePilotRepository.shared().deleteSubscribe(this.item.id);
          this.deletingSubscribe = false;
          if (ok) {
            this.lastNotifiedDirty = false;
            this.onDirtyChange(false);
            this.onDeleted(this.item);
            this.onDismiss();
          } else {
            this.errorTip = '取消订阅失败，请稍后重试';
          }
        }
      }
    });
  }

  /** 影视质量/分辨率/特效选项，支持切换「自定义」并输入自定义正则。 */
  @Builder
  customFilterOptions(
    title: string,
    options: MpSubscribeOption[],
    selected: string,
    customMode: boolean,
    placeholder: string,
    choose: (value: string, isCustom: boolean) => void,
    onCustomInput: (val: string) => void
  ) {
    Text(title).fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
    Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
      ForEach(options, (option: MpSubscribeOption) => {
        NativeAdaptivePill({
          title: option.label,
          selected: !customMode && selected === option.value,
          onTap: () => { choose(option.value, false); }
        })
      }, (option: MpSubscribeOption) => title + '_' + option.value + '_' + String(!customMode && selected === option.value))
      NativeAdaptivePill({
        title: '自定义',
        selected: customMode || (selected.length > 0 && !hasEditorPreset(options, selected)),
        onTap: () => { choose(selected, true); }
      })
    }
    if (customMode || (selected.length > 0 && !hasEditorPreset(options, selected))) {
      TextInput({ text: selected, placeholder: placeholder })
        .width('100%')
        .height(40)
        .fontSize(13)
        .fontColor(mpPrimaryText(this.isDark))
        .placeholderColor(mpSecondaryText(this.isDark))
        .backgroundColor(HarmonyThemeColors.chipFill(this.isDark))
        .borderRadius(12)
        .cancelButton({ style: CancelButtonStyle.INPUT })
        .onChange((val: string) => { onCustomInput(val); })
    }
  }

  /** 影视与音乐沿用相同的换行选择布局，保留非预设值直至用户主动改选。 */
  @Builder
  filterOptions(title: string, options: MpSubscribeOption[], selected: string, choose: (value: string) => void) {
    Text(title).fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
    Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
      ForEach(options, (option: MpSubscribeOption) => {
        NativeAdaptivePill({
          title: option.label,
          selected: selected === option.value,
          onTap: () => { choose(option.value); }
        })
      }, (option: MpSubscribeOption) => title + '_' + option.value + '_' + String(selected === option.value))
      if (selected.length > 0 && !hasEditorPreset(options, selected)) {
        Text('自定义 (' + selected + ')').fontSize(13).fontColor(this.accentHex)
      }
    }
  }

  /** 使用本端换行选项选择剧集组和分类，输入框仍允许手动填写与清空。 */
  @Builder
  suggestions(options: MpSubscribeOption[], selected: string, choose: (value: string) => void) {
    Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
      ForEach(options, (option: MpSubscribeOption) => {
        NativeAdaptivePill({
          title: option.label,
          selected: selected === option.value,
          onTap: () => { choose(option.value); }
        })
      }, (option: MpSubscribeOption) => option.value + '_' + String(selected === option.value))
    }.padding({ left: 16, right: 16, bottom: 12 })
  }

  /** 默认规则和单条订阅共用编辑器，按媒体类型切换可用字段。 */
  build() {
    Column({ space: 12 }) {
      HarmonySheetHeader({
        title: this.isDefaultRule ? `默认订阅规则 · ${this.item.type}` : `编辑订阅 · ${this.item.name}`,
        cancelText: '取消',
        actionText: this.isSaving ? '保存中' : '保存',
        actionEnabled: !this.isSaving && !this.deletingSubscribe && this.validDraft(),
        onCancel: () => { this.requestDismiss(); },
        onAction: () => { this.handleSave(); }
      })

      if (this.errorTip.length > 0) {
        Text(this.errorTip)
          .fontSize(12)
          .fontColor('#E84855')
          .width('100%')
      }

      Scroll() {
        Column({ space: 14 }) {
          if (this.enableFiles && !this.isDefaultRule && this.item.id > 0) {
            Column() {
              CinematicPanel({ panelPadding: 13, cornerRadius: 16, interactive: true }) {
                Row({ space: 10 }) {
                  SymbolGlyph($r('sys.symbol.folder'))
                    .fontSize(17)
                    .fontColor([this.accentHex])
                  Column({ space: 2 }) {
                    Text('查看订阅文件详情')
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(mpPrimaryText(this.isDark))
                    if (this.resourceSearchEnable) {
                      Text('查看各集已下载种子文件、媒体库入库路径与一键播放')
                        .fontSize(12)
                        .fontColor(mpSecondaryText(this.isDark))
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  SymbolGlyph($r('sys.symbol.chevron_forward'))
                    .fontSize(14)
                    .fontColor([mpSecondaryText(this.isDark)])
                }
                .width('100%')
              }
            }
            .width('100%')
            .enabled(!this.isSaving && !this.deletingSubscribe)
            .onClick(() => { this.onOpenFiles(this.item); })
          }
          if (!this.isDefaultRule && (this.resourceSearchEnable || this.item.type === '电视剧')) {
            HarmonyFormSectionHeader({
              title: this.item.type === '电视剧'
                ? (this.resourceSearchEnable ? '搜索与集数范围' : '集数范围')
                : '搜索关键词'
            })
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                if (this.resourceSearchEnable) {
                  HarmonyFormInputRow({
                    label: '搜索关键词',
                    value: this.edKeyword,
                    placeholder: '默认使用片名',
                    onChange: (v: string) => { this.edKeyword = v; this.syncDirtyState(); }
                  })
                }

                if (this.item.type === '电视剧') {
                  if (this.resourceSearchEnable) {
                    HarmonyFormDivider()
                  }
                  HarmonyFormInputRow({
                    label: '总集数',
                    value: this.edTotalEp,
                    errorText: this.validNumber(this.edTotalEp) ? '' : '请填写非负整数',
                    placeholder: '自动',
                    inputType: InputType.Number,
                    onChange: (v: string) => { this.edTotalEp = v; this.syncDirtyState(); }
                  })
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '开始集数',
                    value: this.edStartEp,
                    errorText: this.validNumber(this.edStartEp) ? '' : '请填写非负整数',
                    placeholder: '1',
                    inputType: InputType.Number,
                    onChange: (v: string) => { this.edStartEp = v; this.syncDirtyState(); }
                  })
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '指定季',
                    value: this.edSeason,
                    errorText: this.validSeason() ? '' : '可填 0–100，0 为特别篇',
                    placeholder: '0~100',
                    inputType: InputType.Number,
                    onChange: (v: string) => { this.edSeason = v; this.syncDirtyState(); }
                  })
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '指定剧集组',
                    value: this.edEpGroup,
                    placeholder: '留空使用默认分组',
                    onChange: (v: string) => { this.edEpGroup = v; this.syncDirtyState(); }
                  })
                  if (this.episodeGroups.length > 0) {
                    this.suggestions(this.episodeGroups, this.edEpGroup, (value: string) => { this.edEpGroup = value; this.syncDirtyState(); })
                  }
                }
              }.width('100%')
            }
          }

          HarmonyFormSectionHeader({ title: this.item.type === '音乐' ? '音质与洗版' : '画质与洗版' })
          CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
            Column({ space: 12 }) {
              if (this.item.type === '音乐') {
                this.filterOptions('音质等级', EDITOR_AUDIO_QUALITY_OPTIONS, this.edAudioQuality,
                  (value: string) => { this.edAudioQuality = value; this.syncDirtyState(); })
                this.filterOptions('音频格式', EDITOR_AUDIO_FORMAT_OPTIONS, this.edAudioFormat,
                  (value: string) => { this.edAudioFormat = value; this.syncDirtyState(); })
                this.filterOptions('最低码率', EDITOR_AUDIO_BITRATE_OPTIONS, String(this.edMinBitrate),
                  (value: string) => { this.edMinBitrate = Number(value); this.syncDirtyState(); })
                this.filterOptions('最低位深', EDITOR_AUDIO_BIT_DEPTH_OPTIONS, String(this.edMinBitDepth),
                  (value: string) => { this.edMinBitDepth = Number(value); this.syncDirtyState(); })
                this.filterOptions('最低采样率', EDITOR_AUDIO_SAMPLE_RATE_OPTIONS, String(this.edMinSampleRate),
                  (value: string) => { this.edMinSampleRate = Number(value); this.syncDirtyState(); })
              } else {
                this.customFilterOptions('质量', EDITOR_QUALITY_OPTIONS, this.edQuality, this.customQualityMode,
                  '输入自定义质量正则，如 Remux|WEB-?DL',
                  (value: string, isCustom: boolean) => {
                    this.customQualityMode = isCustom;
                    if (!isCustom) { this.edQuality = value; }
                    this.syncDirtyState();
                  },
                  (val: string) => { this.edQuality = val; this.syncDirtyState(); })
                this.customFilterOptions('分辨率', EDITOR_RESOLUTION_OPTIONS, this.edResolution, this.customResolutionMode,
                  '输入自定义分辨率正则，如 4K|2160p',
                  (value: string, isCustom: boolean) => {
                    this.customResolutionMode = isCustom;
                    if (!isCustom) { this.edResolution = value; }
                    this.syncDirtyState();
                  },
                  (val: string) => { this.edResolution = val; this.syncDirtyState(); })
                this.customFilterOptions('特效', EDITOR_EFFECT_OPTIONS, this.edEffect, this.customEffectMode,
                  '输入自定义特效正则，如 HDR10\\+|Atmos',
                  (value: string, isCustom: boolean) => {
                    this.customEffectMode = isCustom;
                    if (!isCustom) { this.edEffect = value; }
                    this.syncDirtyState();
                  },
                  (val: string) => { this.edEffect = val; this.syncDirtyState(); })
              }

              if (this.resourceSearchEnable) {
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                Row() {
                  Text('自动洗版').fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.edBestVersion })
                    .selectedColor(this.accentHex)
                    .onChange((v: boolean) => {
                      this.edBestVersion = v;
                      if (!v) { this.edBestVersionFull = false; }
                      this.syncDirtyState();
                    })
                }.width('100%')

                if (this.edBestVersion && this.item.type === '电视剧') {
                  Divider().color(HarmonyThemeColors.divider(this.isDark))
                  Row() {
                    Text('全集洗版（仅整季合集）').fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.edBestVersionFull })
                      .selectedColor(this.accentHex)
                      .onChange((v: boolean) => { this.edBestVersionFull = v; this.syncDirtyState(); })
                  }.width('100%')
                }
              }
              if (this.isDefaultRule) {
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                Row() {
                  Text('订阅时弹出更多规则编辑框').fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.edShowEditDialog })
                    .selectedColor(this.accentHex)
                    .onChange((v: boolean) => { this.edShowEditDialog = v; this.syncDirtyState(); })
                }.width('100%')
              }
            }
          }

          if (this.resourceSearchEnable) {
            HarmonyFormSectionHeader({ title: '下载与保存' })
            CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
              Column() {
                Column({ space: 8 }) {
                  Text('下载器').fontSize(13).fontColor(mpSecondaryText(this.isDark)).width('100%')
                  Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                    HarmonyEntityLogoPill({
                      kind: 'downloader',
                      value: 'downloader',
                      title: '默认',
                      selected: this.edDownloader.length === 0,
                      onTap: () => { this.edDownloader = ''; this.syncDirtyState(); }
                    })
                    ForEach(this.allDownloaders, (dl: MpServiceConfig) => {
                      HarmonyEntityLogoPill({
                        kind: 'downloader',
                        value: dl.type || dl.name,
                        title: dl.name,
                        selected: this.edDownloader === dl.name,
                        onTap: () => { this.edDownloader = dl.name; this.syncDirtyState(); }
                      })
                    }, (dl: MpServiceConfig) => `ed_dl_${dl.name}`)
                  }
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })

                HarmonyFormDivider()

                HarmonyFormInputRow({
                  label: '保存路径',
                  value: this.edSavePath,
                  placeholder: '留空遵循目录配置',
                  onChange: (v: string) => { this.edSavePath = v; this.syncDirtyState(); }
                })
                if (this.savePathOptions.length > 0) {
                  this.suggestions(this.savePathOptions, this.edSavePath, (value: string) => {
                    this.edSavePath = value;
                    this.syncDirtyState();
                  })
                }
              }.width('100%')
            }
          }

          HarmonyFormSectionHeader({ title: this.resourceSearchEnable ? '站点与优先级规则' : '优先级规则' })
          CinematicPanel({ panelPadding: 14, cornerRadius: 18 }) {
            Column({ space: 10 }) {
              if (this.resourceSearchEnable) {
                Row() {
                  Text('订阅站点').fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Text((this.edSites.length === 0 ? '跟随系统设置' : `已选 ${this.edSites.length} 站`) + (this.showSitePicker ? ' ⌄' : ' ›'))
                    .fontSize(13).fontColor(this.accentHex)
                }
                .width('100%')
                .onClick(() => { this.showSitePicker = !this.showSitePicker; })

                if (this.showSitePicker) {
                  Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                    NativeAdaptivePill({
                      title: '跟随系统',
                      selected: this.edSites.length === 0,
                      onTap: () => { this.edSites = []; this.syncDirtyState(); }
                    })
                    ForEach(this.allSites, (s: MpSiteItem) => {
                      HarmonyEntityLogoPill({
                        kind: 'site',
                        value: s.name,
                        dataUri: s.iconDataUri,
                        title: s.name,
                        selected: this.edSites.includes(s.id),
                        onTap: () => this.toggleSite(s.id)
                      })
                    }, (s: MpSiteItem) => `ed_site_${s.id}`)
                  }
                }

                Divider().color(HarmonyThemeColors.divider(this.isDark))
              }

              Row() {
                Text('优先级规则组').fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                Text((this.edFilterGroups.length === 0 ? '跟随系统设置' : `已选 ${this.edFilterGroups.length} 组`) + (this.showGroupPicker ? ' ⌄' : ' ›'))
                  .fontSize(13).fontColor(this.accentHex)
              }
              .width('100%')
              .onClick(() => { this.showGroupPicker = !this.showGroupPicker; })

              if (this.showGroupPicker) {
                Flex({ wrap: FlexWrap.Wrap, space: { main: { value: 6, unit: 1 }, cross: { value: 6, unit: 1 } } }) {
                  NativeAdaptivePill({
                    title: '跟随系统',
                    selected: this.edFilterGroups.length === 0,
                    onTap: () => { this.edFilterGroups = []; this.syncDirtyState(); }
                  })
                  ForEach(this.allRuleGroups, (g: MpFilterRuleGroup) => {
                    NativeAdaptivePill({
                      title: g.name,
                      selected: this.edFilterGroups.includes(g.name),
                      onTap: () => this.toggleGroup(g.name)
                    })
                  }, (g: MpFilterRuleGroup) => `ed_grp_${g.name}`)
                }
              }

              if (this.resourceSearchEnable && this.item.type !== '音乐') {
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                Row() {
                  Text('使用 IMDB ID 精确搜索').fontSize(14).fontColor(mpPrimaryText(this.isDark)).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.edSearchImdb })
                    .selectedColor(this.accentHex)
                    .onChange((v: boolean) => { this.edSearchImdb = v; this.syncDirtyState(); })
                }.width('100%')
              }
              if (this.resourceSearchEnable) {
                Divider().color(HarmonyThemeColors.divider(this.isDark))
                HarmonyFormToggleRow({
                  label: '自定义搜索间隔',
                  subtitle: this.edInterval === null ? '跟随系统' : '',
                  checked: this.edInterval !== null,
                  enabledToggle: !this.isSaving,
                  onChange: (enabled: boolean) => { this.edInterval = enabled ? (this.edInterval ?? '24') : null; this.syncDirtyState(); }
                })
                if (this.edInterval !== null) {
                  HarmonyFormDivider()
                  HarmonyFormInputRow({
                    label: '搜索间隔（小时）',
                    value: this.edInterval ?? '',
                    placeholder: '1–8760',
                    inputType: InputType.Number,
                    enabledInput: !this.isSaving,
                    errorText: this.validInterval() ? '' : '请输入 1–8760 的整数小时',
                    onChange: (v: string) => { this.edInterval = v; this.syncDirtyState(); }
                  })
                }
              }
            }
          }

          HarmonyFormSectionHeader({ title: '进阶过滤与识别规则' })
          CinematicPanel({ panelPadding: 0, cornerRadius: 18 }) {
            Column() {
              HarmonyFormInputRow({
                label: '包含规则',
                value: this.edInclude,
                placeholder: '支持正则，如 中字|HDR',
                onChange: (v: string) => { this.edInclude = v; this.syncDirtyState(); }
              })
              HarmonyFormDivider()
              HarmonyFormInputRow({
                label: '排除规则',
                value: this.edExclude,
                placeholder: '支持正则，如 国语|CAM',
                onChange: (v: string) => { this.edExclude = v; this.syncDirtyState(); }
              })
              if (!this.isDefaultRule) {
                HarmonyFormDivider()
                HarmonyFormInputRow({
                  label: '自定义类别',
                  value: this.edMediaCategory,
                  placeholder: '留空自动识别',
                  onChange: (v: string) => { this.edMediaCategory = v; this.syncDirtyState(); }
                })
                if (this.categories.length > 0) {
                  this.suggestions(this.categories, this.edMediaCategory, (value: string) => { this.edMediaCategory = value; this.syncDirtyState(); })
                }
                if (this.item.type !== '音乐') {
                  HarmonyFormDivider()
                  HarmonyFormMultilineRow({
                    label: '自定义识别词',
                    value: this.edCustomWords,
                    placeholder: '支持 @global 替换规则，可多行输入',
                    minAreaHeight: 84,
                    onChange: (v: string) => { this.edCustomWords = v; this.syncDirtyState(); }
                  })
                }
              }
            }.width('100%')
          }

          if (!this.isDefaultRule && this.item.id > 0) {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(15)
                .fontColor(['#E84855'])
              Text('取消订阅')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#E84855')
            }
            .width('100%')
            .height(48)
            .justifyContent(FlexAlign.Center)
            .borderRadius(18)
            .backgroundColor(this.isDark ? '#2A1F24' : '#FDECEC')
            .border({ width: 1, color: this.isDark ? '#5A3038' : '#F3C7C7' })
            .onClick(() => { this.confirmDelete(); })
          }
        }
        .width('100%')
        .padding({ bottom: 32 })
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
    }
    .padding(20)
    .width('100%')
    .height('100%')
  }
}
