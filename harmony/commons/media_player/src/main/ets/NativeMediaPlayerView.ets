import { LocalPlaybackControl } from './LocalPlaybackControl';
import { HarmonyDiscMenuView } from './DiscMenuView';
import { RemotePlaybackSource } from './RemotePlaybackSource';
import { common, Want } from '@kit.AbilityKit';
import { window, display } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import { chapterAt, continueSeason, skipSegment, PlaybackTrackStore, preferredAudio, preferredSubtitle, supportsHdr,
  audioOutputKind, editionSignature, recommendedEdition, playbackEditionLabel } from './PlaybackContinuity';
import { thermal } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { hidebug } from '@kit.PerformanceAnalysisKit';
import { image } from '@kit.ImageKit';
import {
  HarmonyAdaptiveLayout,
  HarmonyAppearanceStore,
  HarmonyThemeColors,
  HarmonyDynamicLight,
  HarmonySurfaceModifier,
  PlaybackInfoOptions, PlaybackInformation, PlaybackInfoView,
  PlaybackScaleMode,
  PlaybackPreferencesStore, HarmonySubtitleFonts
} from '@moviepilot/design_system';
import {
  RustCoreBridge,
  MoviePilotRepository,
  MpRemoteImage,
  MpPlaybackChapter,
  MpMediaServerSource,
  MpMediaTrackOption,
  PlaybackRouteCandidate,
  HarmonyPlaybackSyncTracker,
  HarmonyPlaybackProgressReporter,
  HarmonyPlaybackRouteResolver,
  MpDanmakuEpisodeCandidate,
  MpDanmakuAnimeSearchItem,
  MpDanmakuBangumi,
  MpDanmakuMatchResponse,
  MpDanmakuCommentsRaw
} from '@moviepilot/core_rust_bridge';
import {
  HarmonySubtitleOption,
  HarmonyAudioTrackOption,
  HarmonyQueueItem,
  HarmonyRepeatMode,
  HarmonyPlaybackRequest,
  RemoteDiscTitle,
  MultipartPlaybackTimeline,
  expandMultipartPlayback,
  buildPlaybackRequestFromStreamInfo,
  HARMONY_SPEED_VALUES,
  HARMONY_SPEED_LABELS,
  DEFAULT_AUDIO_SPEED_INDEX,
  formatMediaDurationMs,
  buildPlaybackResumeKey,
  closeLocalPlaybackStream,
  isIsoTarget,
  isChineseLanguageTrack,
  mapExternalSubtitlesToOptions
} from './MediaPlayerModels';
import {
  LyricLineCue,
  SubtitleCue,
  parseSubtitleText,
  findActiveSubtitleText
} from './SubtitleAndLyricsParser';
import { EMBY_LEVELS, EmbyQuality, EmbyDirectSession } from './EmbyQuality';
import { HarmonyPipController } from './HarmonyPipController';
import {
  HarmonyAudioSession,
  AudioStateListener,
  OpenedLocalMediaFd,
  openLocalPlaybackFd, resolveLocalStrmFile,
  closeLocalPlaybackFd
} from './HarmonyAudioSession';
import {
  HarmonyEnhancedPlayerController,
  EnhancedLoadConfig
} from './engine/HarmonyEnhancedPlayerController';
import { DanmakuPreferencesStore } from './danmaku/DanmakuPreferences';
import { HarmonyDanmakuController } from './danmaku/DanmakuController';
import { HarmonyDanmakuOverlay } from './danmaku/DanmakuOverlay';

export {
  HarmonyPlaybackRequest,
  HarmonySubtitleOption,
  HarmonyAudioTrackOption,
  HarmonyQueueItem,
  HarmonyRepeatMode,
  HarmonyAudioSession,
  AudioStateListener
};

type PlayerSheetKind = 'none' | 'subtitles' | 'audioTracks' | 'speed' | 'queue' | 'cast' | 'danmakuSettings' | 'danmakuMatch' | 'more' | 'chapters' | 'quality' | 'secondary' | 'editions' | 'discTitles';

/** 打开新标题后再交给播放器，失败时不销毁正在播放的标题。 */
interface PreparedDiscTitle {
  source: RemotePlaybackSource;
  url: string;
}

/** 花絮不占用正片的上报时钟，退出整张光盘时用暂停时的正片进度收尾。 */
interface MainTitlePause {
  positionMs: number;
  durationMs: number;
}
type PanGestureAxisMode = 'undecided' | 'scrub' | 'brightness' | 'volume';

/**
 * 鸿蒙原生全格式影院视频与全屏音乐播放器（`IJK` + `XComponent` + `PiPWindow` + `HarmonyAudioSession`）：
 * - 视频影院支持：自适应/铺满裁剪/拉伸三档比例、内封+外挂字幕（SRT/VTT/ASS/SSA）与多音轨切换、6 档倍速、选集连播与 5 秒下一集浮卡、断点续播胶囊与 15s 进度回传、画中画（PiP）、双击快退/暂停/快进、水平滑动预览跳转、左半屏亮度/右半屏音量手势、长按 2.0x 倍速与横竖屏防误触锁；
 * - 音乐舞台支持：高清封面与高斯模糊背景、同步滚动可点击跳转的 LRC 歌词列表、4 种循环模式、6 档倍速与播放队列面板。
 */
@Component
export struct NativeMediaPlayerView {
  @StorageLink('mp_window_width_vp') windowWidthVp: number = 412;
  @StorageLink('mp_window_height_vp') windowHeightVp: number = 892;
  @StorageLink('mp_safe_top_vp') safeTopVp: number = 38;
  @StorageLink('mp_safe_bottom_vp') safeBottomVp: number = 16;
  @StorageLink('mp_safe_left_vp') safeLeftVp: number = 0;
  @StorageLink('mp_safe_right_vp') safeRightVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_FOLD_STATUS) foldStatus: string = 'unknown';
  @StorageLink(HarmonyAppearanceStore.KEY_CREASE_ORIENTATION) creaseOrientation: string = 'none';
  @StorageLink(HarmonyAppearanceStore.KEY_CREASE_TOP_VP) creaseTopVp: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_CREASE_BOTTOM_VP) creaseBottomVp: number = 0;
  @StorageLink('mp_playback_auto_pip') @Watch('onAutoPipChanged') autoPipEnabled: boolean = true;
  @StorageLink(PlaybackPreferencesStore.KEY_SUBTITLE_SCALE) subtitleScalePref: number = 1.0;

  @Prop request: HarmonyPlaybackRequest = { url: '', title: '', subtitle: '', isAudio: false };
  @Prop isLandscape: boolean = false;
  @Prop television: boolean = false;
  registerBack: (handler: () => boolean) => void = () => {};
  private trackStore: PlaybackTrackStore = new PlaybackTrackStore();
  private decodeStrategy: string = '自动';
  private recoveryStage: string = '首次加载';
  @State private previewPositionMs: number = -1;
  @State private previewTimeMs: number = 0;
  @State private subtitleOffsetMs: number = 0;
  @State private secondSubId: string = '';
  @State private secondSubText: string = '';
  private secondSubCues: SubtitleCue[] = [];
  private secondSubSeq: number = 0;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;

  @State private activeVideoReq: HarmonyPlaybackRequest = { url: '', title: '', subtitle: '', isAudio: false };
  private didFallbackToProxy: boolean = false;
  private preservePlaybackSession: boolean = false;
  private enhancedPlayer: HarmonyEnhancedPlayerController = new HarmonyEnhancedPlayerController();
  private ijkSurfaceId: string = 'mp_harmony_ijk_surface';
  @State private activeRouteKind: string = '';
  @State private activeRouteServer: string = '';
  @State private displayTitle: string = '';
  @State private displaySubtitle: string = '';
  @State private displayArtworkUrl: string = '';
  @State private localCoverPixelMap: image.PixelMap | null = null;

  @State @Watch('onPlayingStateChanged') private isPlaying: boolean = true;
  @State private isBuffering: boolean = false;
  /// 首次加载完成前隐藏播放操作，只保留返回、标题与居中加载圈。
  @State private videoReadyForControls: boolean = false;
  @State private controlsVisible: boolean = true;
  @State private isLocked: boolean = false;
  @State private showRemainingTime: boolean = false;

  @State private progress: number = 0;
  @State private positionMs: number = 0;
  @State private durationMs: number = 0;
  @State private isDraggingSlider: boolean = false;

  @State private speedIndex: number = DEFAULT_AUDIO_SPEED_INDEX;
  @State private isLongPressBoosting: boolean = false;
  private savedSpeedBeforeBoost: number = DEFAULT_AUDIO_SPEED_INDEX;

  // 视频比例与画布尺寸
  @State private scaleMode: PlaybackScaleMode = 'fit';
  @State private containerW: number = 0;
  @State private containerH: number = 0;
  @State private videoW: number = 0;
  @State private videoH: number = 0;
  @StorageLink(PlaybackPreferencesStore.KEY_INFO) infoSettings: string = '';
  @State private infoSample: PlaybackInformation = new PlaybackInformation();
  @State private infoMode: string = '';
  private infoGeneration: number = 0;
  private infoPoll: number = -1;
  private infoTimeout: number = -1;
  private infoSplashStarted: boolean = false;

  // 字幕与音轨状态
  @State private subtitleOptions: HarmonySubtitleOption[] = [];
  @State private selectedSubId: string = 'off';
  @State private activeSubIsExternal: boolean = false;
  private activeEmbeddedSubTrackIndex: number = -1;
  private externalSubCues: SubtitleCue[] = [];
  private externalSubCueCache: Map<string, SubtitleCue[]> = new Map<string, SubtitleCue[]>();
  private subtitleLoadSeq: number = 0;
  @State private isSubtitleLoading: boolean = false;
  @State private failedSubId: string = '';
  @State private activeSubtitleText: string = '';
  @State private subtitleFontFamilies: string = 'HarmonyOS Sans';
  private subtitleFontLoadGeneration: number = 0;
  private embeddedSubDelayTimer: number = -1;
  @State private tvFocusedControl: string = '';

  @State private audioTrackOptions: HarmonyAudioTrackOption[] = [];
  @State private selectedAudioTrackIndex: number = -1;

  // 视频选集与下一集浮卡状态
  @State private videoQueue: HarmonyQueueItem[] = [];
  @State private videoQueueIdx: number = 0;
  @State private showUpNextCard: boolean = false;
  @State private upNextCountdownSec: number = 5;
  private upNextDismissedForCurrent: boolean = false;

  // 断点续播提示胶囊
  @State private resumeBannerText: string = '';
  private resumeBannerTimer: number = -1;

  // 手势 HUD 状态
  @State private hudVisible: boolean = false;
  @State private hudSymbolName: string = 'play_fill';
  @State private hudText: string = '';
  private hudHideTimer: number = -1;

  private panMode: PanGestureAxisMode = 'undecided';
  private scrubStartMs: number = 0;
  private scrubTargetMs: number = 0;
  private gestureBrightness: number = 0.55;
  private brightnessStart: number = 0.55;
  private gestureVolume: number = 1.0;
  private volumeStart: number = 1.0;
  private lastTapLocalX: number = -1;

  // 画中画状态
  @State private pipSupported: boolean = false;
  @State private isPipActive: boolean = false;
  private pipController: HarmonyPipController = new HarmonyPipController();
  private viewDisappeared: boolean = false;

  // 弹幕引擎与交互状态
  private danmakuController: HarmonyDanmakuController = new HarmonyDanmakuController();
  @State private danmakuVisible: boolean = DanmakuPreferencesStore.getEnabled();
  @State private danmakuConfigVersion: number = 0;
  private danmakuRawJson: string = '';
  @State private danmakuEpisodeId: number = 0;
  private danmakuAnimeId: number | undefined = undefined;
  @State private danmakuAnimeTitle: string = '';
  @State private danmakuEpisodeTitle: string = '';
  @State private danmakuCandidates: MpDanmakuEpisodeCandidate[] = [];
  @State private danmakuFromBinding: boolean = false;
  @State private danmakuShiftMs: number = 0;
  @State private danmakuTotalCount: number = 0;
  @State private danmakuOpacity: number = DanmakuPreferencesStore.getOpacity();
  @State private danmakuFontScale: number = DanmakuPreferencesStore.getFontScale();
  @State private danmakuSpeed: number = DanmakuPreferencesStore.getSpeed();
  @State private danmakuAreaRatio: number = DanmakuPreferencesStore.getAreaRatio();
  @State private danmakuMaxOnScreen: number = DanmakuPreferencesStore.getMaxOnScreen();
  @State private danmakuAllowScroll: boolean = DanmakuPreferencesStore.getAllowScroll();
  @State private danmakuAllowTop: boolean = DanmakuPreferencesStore.getAllowTop();
  @State private danmakuAllowBottom: boolean = DanmakuPreferencesStore.getAllowBottom();
  @State private danmakuAllowColor: boolean = DanmakuPreferencesStore.getAllowColor();
  @State private danmakuMergeDup: boolean = DanmakuPreferencesStore.getMergeDuplicates();
  @State private danmakuBlockKeywords: string[] = DanmakuPreferencesStore.getBlockKeywords();
  @State private danmakuKeywordDraft: string = '';
  @State private danmakuSheetBusy: boolean = false;
  @State private danmakuSheetFeedback: string = '';
  @State private danmakuSearchQuery: string = '';
  @State private danmakuSearchLoading: boolean = false;
  @State private danmakuSearchError: string = '';
  @State private danmakuSearchResults: MpDanmakuAnimeSearchItem[] = [];
  @State private danmakuActiveBangumi: MpDanmakuBangumi | null = null;

  // 音乐舞台状态
  @State private showLyricsStage: boolean = false;
  @State private lyricCues: LyricLineCue[] = [];
  @State private plainLyricsLines: string[] = [];
  @State private activeLyricIdx: number = -1;
  @State private audioRepeatMode: HarmonyRepeatMode = 'sequence';
  @State private audioQueue: HarmonyQueueItem[] = [];
  @State private audioQueueIdx: number = 0;
  private lyricsScroller: Scroller = new Scroller();
  private lastScrolledLyricIdx: number = -1;

  // 统一半模态面板状态
  @State @Watch('onPlayerSheetVisibilityChanged') private showPlayerSheet: boolean = false;
  @State private showAudioBindSheet: boolean = false;
  private lastWindowKeepScreenOn: boolean = false;
  @State private activeSheetKind: PlayerSheetKind = 'none';

  private orientationOverridden: boolean = false;
  private manualWindowOrientation: window.Orientation = window.Orientation.AUTO_ROTATION_RESTRICTED;
  /// 记录进入播放器前的窗口方向，退出时恢复主界面布局方向。
  private entryWindowOrientation: window.Orientation = window.Orientation.PORTRAIT;
  @State private chapterTimelineWidth: number = 0;
  private xComponentController: XComponentController = new XComponentController();
  private preparedUrl: string = '';
  private preparedWithSoftware: boolean = false;
  private pendingSurfaceGeneration: number = -1;
  private remoteSource: RemotePlaybackSource | null = null;
  @State private remoteDiscTitles: RemoteDiscTitle[] = [];
  @State private showDiscMenu: boolean = false;
  private discMenuWasPlaying: boolean = false;
  private discMenuGeneration: number = -1;
  @State private discMainId: number = -1;
  private pendingDiscSource: RemotePlaybackSource | null = null;
  private pausedMain: MainTitlePause | null = null;
  private openedVideoFd: OpenedLocalMediaFd | null = null;
  private videoLoadGeneration: number = 0;
  private readonly control: LocalPlaybackControl = new LocalPlaybackControl();
  @State private quality: EmbyQuality = EMBY_LEVELS[0];
  @State private qualityNotice: string = '';
  @State private qualityBusy: boolean = false;
  private qualityEpoch: number = 0;
  private encodingDevice: string = '';
  private transcodeSession: EmbyDirectSession | null = null;
  private episodeEpoch: number = 0;
  private videoLoadFailed: boolean = false;
  private controlsHideTimer: number = -1;
  private videoProgressTimer: number = -1;
  private interruptedVideoWhilePlaying: boolean = false;

  private videoSyncTracker: HarmonyPlaybackSyncTracker = new HarmonyPlaybackSyncTracker();
  private videoStartedSent: boolean = false;
  private videoProgressTickCount: number = 0;

  private audioListener: AudioStateListener = () => {
    this.syncFromAudioSession();
  };

  onClose: () => void = () => {};
  onMinimizeToMiniBar: () => void = () => {};

  private onAutoPipChanged(): void {
    if (!this.request.isAudio) {
      this.pipController.setAutoStart(this.autoPipEnabled);
    }
  }

  private effectiveLandscape(): boolean {
    if (this.windowWidthVp > 0 && this.windowHeightVp > 0) {
      return this.windowWidthVp > this.windowHeightVp;
    }
    return this.isLandscape;
  }

  private isShortLandscape(): boolean {
    return this.effectiveLandscape() && this.windowHeightVp > 0 && this.windowHeightVp < 480;
  }

  /** 判断当前是否处于折叠屏半折叠横向折痕悬停模式（始终以全窗口高度计算，避免收缩视频容器触发面积回调震荡）。 */
  private isHoverSplit(): boolean {
    return HarmonyAdaptiveLayout.shouldUseHoverSplit(
      this.foldStatus,
      this.creaseOrientation,
      this.creaseTopVp,
      this.creaseBottomVp,
      this.windowHeightVp
    );
  }

  /** 判断音乐舞台是否应使用平板/展开横屏双栏布局（封面左 + 同步歌词右）。 */
  private isWideMusicStage(): boolean {
    return HarmonyAdaptiveLayout.isWideMusicStage(this.windowWidthVp, this.windowHeightVp);
  }

  /** 计算悬停模式下折痕上方的可用高度（vp，基于全窗口高度而非视频子容器高度）。 */
  private hoverUpperHeightVp(): number {
    return Math.max(120, Math.min(this.windowHeightVp - 120, this.creaseTopVp));
  }

  /** 计算悬停模式下需要跳过的折痕间隙高度（vp）。 */
  private hoverCreaseGapVp(): number {
    return Math.max(0, this.creaseBottomVp - this.creaseTopVp);
  }

  /** 计算平板/展开双栏音乐舞台的自适应专辑封面边长（vp）。 */
  private wideMusicArtworkSizeVp(): number {
    const byHeight = Math.round(this.windowHeightVp * 0.42);
    const byWidth = Math.round(this.windowWidthVp * 0.30);
    return Math.max(180, Math.min(340, Math.min(byHeight, byWidth)));
  }

  private effectiveAreaWidth(): number {
    return this.containerW > 10 ? this.containerW : Math.max(1, this.windowWidthVp);
  }

  private effectiveAreaHeight(): number {
    return this.containerH > 10 ? this.containerH : Math.max(1, this.windowHeightVp);
  }

  private applyWindowOrientation(target: window.Orientation): void {
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx) { return; }
      window.getLastWindow(ctx).then((win: window.Window) => {
        win.setPreferredOrientation(target).catch(() => {});
      }).catch(() => {});
    } catch {
      // ignore orientation error
    }
  }

  private syncImmersiveSystemBars(showBars: boolean): void {
    if (this.request.isAudio) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx) { return; }
      window.getLastWindow(ctx).then((win: window.Window) => {
        if (showBars) {
          win.setWindowSystemBarEnable(['status', 'navigation']).catch(() => {});
        } else {
          win.setWindowSystemBarEnable([]).catch(() => {});
        }
      }).catch(() => {});
    } catch {
      // ignore system bar error
    }
  }

  private onPlayingStateChanged(): void {
    this.applyWindowKeepScreenOn(!this.request.isAudio && this.isPlaying);
  }

  private onPlayerSheetVisibilityChanged(): void {
    if (this.request.isAudio) {
      this.showAudioBindSheet = this.showPlayerSheet;
    } else if (!this.showPlayerSheet) {
      this.showAudioBindSheet = false;
    }
  }

  private applyWindowKeepScreenOn(keepOn: boolean): void {
    if (keepOn === this.lastWindowKeepScreenOn) {
      return;
    }
    this.lastWindowKeepScreenOn = keepOn;
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx) { return; }
      window.getLastWindow(ctx).then((win: window.Window) => {
        win.setWindowKeepScreenOn(keepOn).catch(() => {});
      }).catch(() => {});
    } catch {
      // ignore keep-screen-on error
    }
  }

  private restoreWindowBarsAndBrightness(): void {
    this.applyWindowKeepScreenOn(false);
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx) { return; }
      window.getLastWindow(ctx).then((win: window.Window) => {
        win.setWindowSystemBarEnable(['status', 'navigation']).catch(() => {});
        win.setWindowBrightness(-1).catch(() => {});
      }).catch(() => {});
    } catch {
      // ignore
    }
  }

  private applyWindowBrightness(val: number): void {
    try {
      const ctx = this.getUIContext().getHostContext();
      if (!ctx) { return; }
      window.getLastWindow(ctx).then((win: window.Window) => {
        win.setWindowBrightness(val).catch(() => {});
      }).catch(() => {});
    } catch {
      // ignore
    }
  }

  private resetControlsAutoHideTimer(): void {
    this.clearControlsAutoHideTimer();
    if (this.request.isAudio || !this.controlsVisible || !this.isPlaying || this.showPlayerSheet) {
      return;
    }
    this.controlsHideTimer = setTimeout(() => {
      if (!this.isDraggingSlider && !this.showPlayerSheet && this.isPlaying) {
        this.controlsVisible = false;
        this.syncImmersiveSystemBars(false);
      }
    }, 5000);
  }

  private clearControlsAutoHideTimer(): void {
    if (this.controlsHideTimer !== -1) {
      clearTimeout(this.controlsHideTimer);
      this.controlsHideTimer = -1;
    }
  }

  private toggleControlsVisibility(): void {
    if (!this.videoReadyForControls) {
      this.controlsVisible = true;
      return;
    }
    const next = !this.controlsVisible;
    this.controlsVisible = next;
    this.syncImmersiveSystemBars(next);
    if (next) {
      this.resetControlsAutoHideTimer();
    } else {
      this.clearControlsAutoHideTimer();
    }
  }

  private showTransientHud(symbolName: string, text: string, durationMs: number = 1100): void {
    this.hudSymbolName = symbolName;
    this.hudText = text;
    this.hudVisible = true;
    if (this.hudHideTimer !== -1) {
      clearTimeout(this.hudHideTimer);
      this.hudHideTimer = -1;
    }
    if (durationMs > 0) {
      this.hudHideTimer = setTimeout(() => {
        this.hudVisible = false;
      }, durationMs);
    }
  }

  private hideHudSoon(delayMs: number = 500): void {
    if (this.hudHideTimer !== -1) {
      clearTimeout(this.hudHideTimer);
    }
    this.hudHideTimer = setTimeout(() => {
      this.hudVisible = false;
    }, delayMs);
  }

  /** 显式切换横竖屏（横屏采用感应横屏，即使开启方向锁也能双侧横屏），不依赖系统方向开关。 */
  private handleToggleFullscreenOrientation(): void {
    if (this.isLocked) { return; }
    this.orientationOverridden = true;
    this.manualWindowOrientation = this.effectiveLandscape()
      ? window.Orientation.PORTRAIT
      : window.Orientation.AUTO_ROTATION_LANDSCAPE;
    this.applyWindowOrientation(this.manualWindowOrientation);
    this.resetControlsAutoHideTimer();
  }

  /** 锁定当前屏幕，解锁后恢复用户在播放器内选择的方向。 */
  private handleToggleScreenLock(): void {
    this.isLocked = !this.isLocked;
    this.controlsVisible = true;
    if (this.isLocked) {
      this.orientationOverridden = true;
      this.applyWindowOrientation(this.effectiveLandscape() ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT);
      this.showTransientHud('lock_fill', '屏幕已锁定');
    } else {
      this.orientationOverridden = this.manualWindowOrientation !== window.Orientation.AUTO_ROTATION_RESTRICTED;
      this.applyWindowOrientation(this.manualWindowOrientation);
      this.showTransientHud('lock_open_fill', '屏幕已解锁');
    }
    this.resetControlsAutoHideTimer();
  }

  private videoSurfaceWidth(): Length {
    if (this.scaleMode === 'fill' || this.scaleMode === 'stretch') {
      return '100%';
    }
    const cw = this.effectiveAreaWidth();
    const ch = this.effectiveAreaHeight();
    const aspect = (this.videoW > 0 && this.videoH > 0) ? (this.videoW / this.videoH) : (16 / 9);
    if (cw <= 0 || ch <= 0) {
      return '100%';
    }
    if ((cw / ch) > aspect) {
      return Math.max(1, Math.round(ch * aspect));
    }
    return Math.round(cw);
  }

  private videoSurfaceHeight(): Length {
    if (this.scaleMode === 'fill' || this.scaleMode === 'stretch') {
      return '100%';
    }
    const cw = this.effectiveAreaWidth();
    const ch = this.effectiveAreaHeight();
    const aspect = (this.videoW > 0 && this.videoH > 0) ? (this.videoW / this.videoH) : (16 / 9);
    if (cw <= 0 || ch <= 0) {
      return '100%';
    }
    if ((cw / ch) > aspect) {
      return Math.round(ch);
    }
    return Math.max(1, Math.round(cw / aspect));
  }

  /** 根据当前画面比例模式返回对应直观图标。 */
  private scaleModeSymbol(): Resource {
    if (this.scaleMode === 'fill') {
      return $r('sys.symbol.full_screen_tv');
    }
    if (this.scaleMode === 'stretch') {
      return $r('sys.symbol.arrow_left_arrow_right');
    }
    return $r('sys.symbol.aspect_ratio');
  }

  /** 当前画面比例中文说明。 */
  private scaleModeLabel(): string {
    if (this.scaleMode === 'fill') {
      return '铺满裁剪';
    }
    if (this.scaleMode === 'stretch') {
      return '拉伸填充';
    }
    return '自适应';
  }

  /** 仅在自适应与铺满裁剪间切换，避免默认快速切换进入变形拉伸。 */
  private handleToggleAspectFill(): void {
    const next: PlaybackScaleMode = this.scaleMode === 'fit' ? 'fill' : 'fit';
    this.scaleMode = next;
    PlaybackPreferencesStore.setScaleMode(this.scaleMode);
    const hint = this.scaleMode === 'fill' ? '画面已铺满裁剪' : '画面已恢复自适应';
    this.showTransientHud('aspect_ratio', hint);
    this.resetControlsAutoHideTimer();
  }

  /** 按当前倍速数组查找最接近的下标，兼容新增的 2.5x 与 3.0x 档位。 */
  private resolveSpeedIndex(speed: number): number {
    if (!Number.isFinite(speed) || speed <= 0) {
      return DEFAULT_AUDIO_SPEED_INDEX;
    }
    let bestIdx: number = DEFAULT_AUDIO_SPEED_INDEX;
    let minDiff: number = 999;
    for (let i = 0; i < HARMONY_SPEED_VALUES.length; i++) {
      const diff = Math.abs(HARMONY_SPEED_VALUES[i] - speed);
      if (diff < minDiff) {
        minDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  /** 判断是否为电视遥控器确认键抬起事件，避免按下与抬起重复触发。 */
  private isTvConfirmKey(event: KeyEvent): boolean {
    return event.type === KeyType.Up &&
      (event.keyCode === KeyCode.KEYCODE_ENTER || event.keyCode === KeyCode.KEYCODE_DPAD_CENTER);
  }

  /** 手机端长按倍速触发轻微触觉反馈，电视端与不支持设备静默跳过。 */
  private triggerSubtleHaptic(): void {
    if (this.television) {
      return;
    }
    try {
      vibrator.startVibration({ type: 'time', duration: 12 }, { id: 0, usage: 'touch' }).catch(() => {});
    } catch {
      // 忽略不支持触觉反馈的设备
    }
  }

  /** 手动进入系统画中画；不可用时给出提示并保持当前播放会话。 */
  private handleStartManualPip(): void {
    this.pipController.startManualPip().then((started: boolean) => {
      if (!started) { this.showTransientHud('aspect_ratio', '当前窗口无法开启小窗播放'); }
    }).catch(() => { this.showTransientHud('aspect_ratio', '当前窗口无法开启小窗播放'); });
    this.resetControlsAutoHideTimer();
  }

  /** 进入播放页时按设备字库准备文本字幕的字体，沿用独立的音频会话。 */
  aboutToAppear(): void {
    this.viewDisappeared = false;
    this.displayTitle = this.request.title;
    this.displaySubtitle = this.request.subtitle;
    this.displayArtworkUrl = this.request.artworkUrl ?? '';

    if (this.request.isAudio) {
      if (this.television) { this.registerBack((): boolean => this.handleRemoteBack()); }
      const audioSess = HarmonyAudioSession.shared();
      audioSess.subscribe(this.audioListener);
      const ctx = this.getUIContext().getHostContext() ?? undefined;
      audioSess.startOrAttach(this.request, ctx);
      this.syncFromAudioSession();
      if ((this.request.lyricsLrc ?? '').length > 0 || (this.request.lyricsUrl ?? '').length > 0) {
        this.showLyricsStage = false;
      }
    } else {
      this.trackStore.prepare(this.getUIContext().getHostContext());
      if (this.television) { this.registerBack((): boolean => this.handleRemoteBack()); }
      this.loadSubtitleFontFamilies();
      this.entryWindowOrientation = this.effectiveLandscape()
        ? window.Orientation.LANDSCAPE
        : window.Orientation.PORTRAIT;
      // 手机端视频起播默认进入感应横屏（即使开启方向锁定也能直接横屏），退出自动恢复进入前方向。
      const shortSide = Math.min(this.effectiveAreaWidth(), this.effectiveAreaHeight());
      if (!this.television && shortSide < 600 && !this.effectiveLandscape()) {
        this.orientationOverridden = true;
        this.manualWindowOrientation = window.Orientation.AUTO_ROTATION_LANDSCAPE;
        this.applyWindowOrientation(this.manualWindowOrientation);
      }
      this.applyWindowKeepScreenOn(true);
      this.scaleMode = PlaybackPreferencesStore.getScaleMode();
      this.speedIndex = this.resolveSpeedIndex(PlaybackPreferencesStore.getDefaultVideoSpeed());
      this.pipSupported = HarmonyPipController.isSupported();
      this.activeVideoReq = this.request;
      if (this.request.queue && this.request.queue.length > 0) {
        this.videoQueue = this.request.queue;
        this.videoQueueIdx = (this.request.queueIndex !== undefined &&
          this.request.queueIndex >= 0 &&
          this.request.queueIndex < this.request.queue.length)
          ? this.request.queueIndex
          : 0;
      } else {
        this.videoQueue = [];
        this.videoQueueIdx = 0;
      }
      this.initVideoPlayer(this.activeVideoReq);
      this.resetControlsAutoHideTimer();
    }
  }

  /** 仅当前仍可见的播放页接收字体准备结果。 */
  private loadSubtitleFontFamilies(): void {
    const generation = ++this.subtitleFontLoadGeneration;
    this.subtitleFontFamilies = 'HarmonyOS Sans';
    const context = this.getUIContext().getHostContext();
    if (!context) { return; }
    HarmonySubtitleFonts.playbackFamilies(context).then((families: string) => {
      if (generation === this.subtitleFontLoadGeneration) { this.subtitleFontFamilies = families; }
    }).catch(() => {});
  }

  /** 页面退出后取消展示和采样，画中画仍可持有播放器。 */
  aboutToDisappear(): void {
    this.viewDisappeared = true;
    this.showDiscMenu = false;
    this.cancelPendingDiscTitle();
    this.subtitleFontLoadGeneration++;
    this.clearPlaybackInfo();
    this.clearControlsAutoHideTimer();
    this.clearResumeBannerTimer();
    this.clearEmbeddedSubDelayTimer();
    if (this.hudHideTimer !== -1) {
      clearTimeout(this.hudHideTimer);
      this.hudHideTimer = -1;
    }
    this.restoreWindowBarsAndBrightness();
    if (this.orientationOverridden || this.isLocked) {
      this.applyWindowOrientation(this.entryWindowOrientation);
      this.orientationOverridden = false;
    }

    if (this.request.isAudio) {
      HarmonyAudioSession.shared().unsubscribe(this.audioListener);
    } else {
      if (this.pipController.isActive()) {
        // 画中画小窗运行中：保持底层 IJK 不断流续播，待小窗关闭时再释放
        return;
      }
      this.control.close();
      this.dispatchVideoSync('stop', true);
      this.videoLoadGeneration++;
      this.episodeEpoch++;
      this.invalidateQuality();
      this.stopEncoding();
      this.pipController.destroy().catch(() => {});
      this.releaseVideoPlayerResources();
      closeLocalPlaybackStream(this.request);
    }
  }

  private syncFromAudioSession(): void {
    const sess = HarmonyAudioSession.shared();
    const curReq = sess.currentRequest();
    if (curReq) {
      this.displayTitle = curReq.title;
      this.displaySubtitle = curReq.subtitle;
      this.displayArtworkUrl = curReq.artworkUrl ?? '';
      this.activeRouteKind = curReq.activeRouteKind ?? '';
      this.activeRouteServer = curReq.server ?? '';
    }
    this.localCoverPixelMap = sess.coverPixelMap();
    this.isPlaying = sess.isPlaying();
    this.isBuffering = sess.isBuffering();
    this.durationMs = sess.durationMs();
    this.speedIndex = sess.speedIndex();
    this.audioRepeatMode = sess.getRepeatMode();
    this.audioQueue = sess.queueItems();
    this.audioQueueIdx = sess.currentQueueIndex();
    this.lyricCues = sess.lyricsCues();
    this.plainLyricsLines = sess.plainLyrics();
    const nextLyricIdx = sess.activeLyricIndex();
    this.activeLyricIdx = nextLyricIdx;
    if (this.showLyricsStage && nextLyricIdx >= 0 && nextLyricIdx !== this.lastScrolledLyricIdx) {
      this.lastScrolledLyricIdx = nextLyricIdx;
      try {
        this.lyricsScroller.scrollToIndex(Math.max(0, nextLyricIdx - 2), true);
      } catch {
        // ignore scroller before mount
      }
    }
    if (!this.isDraggingSlider) {
      this.positionMs = sess.positionMs();
      this.progress = sess.progressPercent();
    }
  }

  /** 释放旧播放器并移除旧片源的尺寸、缓冲和开播状态。 */
  private releaseVideoPlayerResources(keepSource: boolean = false): void {
    this.showDiscMenu = false;
    this.cancelPendingDiscTitle();
    this.videoW = 0;
    this.videoH = 0;
    this.infoSplashStarted = false;
    this.stopVideoProgressTimer();
    if (!this.preservePlaybackSession) {
      this.danmakuController.clearAll();
    }
    this.enhancedPlayer.release();
    if (keepSource) { return; }
    this.preparedUrl = '';
    this.remoteSource?.close();
    this.remoteSource = null;
    const fdHandle = this.openedVideoFd;
    this.openedVideoFd = null;
    closeLocalPlaybackFd(fdHandle);
  }

  /** 正在播放时定期保存本机断点并同步服务器。 */
  private startVideoProgressTimer(): void {
    if (this.videoProgressTimer !== -1) {
      return;
    }
    this.videoProgressTimer = setInterval(() => {
      if (this.request.isAudio || !this.activeVideoReq) {
        this.stopVideoProgressTimer();
        return;
      }
      this.videoProgressTickCount += 1;
      if (this.videoProgressTickCount % 10 === 0 && this.durationMs > 0) {
        const resumeKey = buildPlaybackResumeKey(this.activeVideoReq);
        if (resumeKey.length > 0) {
          PlaybackPreferencesStore.saveLocalResumeMs(resumeKey, this.positionMs, this.durationMs);
        }
      }
      this.dispatchVideoSync('tick', !this.isPlaying);
    }, 1000);
  }

  /** 完播和释放时停止进度上报与面板采样。 */
  private stopVideoProgressTimer(): void {
    this.clearPlaybackInfo();
    if (this.videoProgressTimer !== -1) {
      clearInterval(this.videoProgressTimer);
      this.videoProgressTimer = -1;
    }
  }

  /** 外挂、内封和关闭字幕分别映射为上报轨道号。 */
  private resolveCurrentSubtitleStreamIndex(): number | null {
    if (this.selectedSubId === 'off') {
      return -1;
    }
    if (this.activeEmbeddedSubTrackIndex >= 0) {
      return this.activeEmbeddedSubTrackIndex;
    }
    const idx = this.subtitleOptions.findIndex((o: HarmonySubtitleOption) => o.id === this.selectedSubId);
    return idx >= 0 ? idx : null;
  }

  /** 将当前会话的实际播放方式连同断点交给进度上报器。 */
  private dispatchVideoSync(
    trigger: 'start' | 'tick' | 'pause' | 'resume' | 'seek' | 'track_change' | 'background' | 'stop' | 'finish',
    isPaused: boolean,
    posOverrideMs?: number
  ): void {
    const req = this.activeVideoReq;
    if (!req || (req.playbackOwner !== undefined &&
      req.playbackOwner !== MoviePilotRepository.shared().settingsSessionGeneration())) { return; }
    const pos = posOverrideMs !== undefined ? Math.max(0, Math.round(posOverrideMs)) : this.positionMs;
    if ((trigger === 'pause' || trigger === 'stop') && this.durationMs > 0) {
      const resumeKey = buildPlaybackResumeKey(req);
      if (resumeKey.length > 0) {
        PlaybackPreferencesStore.saveLocalResumeMs(resumeKey, pos, this.durationMs);
      }
    }
    const extra = req.remotePlaylistId !== undefined;
    const main = extra ? this.pausedMain : null;
    if (extra && (trigger !== 'stop' || !main)) { return; }
    const reportPosition = main?.positionMs ?? pos;
    const reportDuration = main?.durationMs ?? this.durationMs;
    const itemId = (req.itemId ?? '').trim();
    const server = (req.server ?? '').trim();
    if (itemId.length === 0 || server.length === 0 || itemId.startsWith('file.') || itemId.startsWith('file:')) {
      return;
    }
    const audioIdx = !extra && this.selectedAudioTrackIndex >= 0 ? this.selectedAudioTrackIndex : null;
    const subIdx = extra ? null : this.resolveCurrentSubtitleStreamIndex();
    const decision = this.videoSyncTracker.step(trigger, reportPosition, reportDuration, isPaused, audioIdx, subIdx);
    if (main) { this.pausedMain = null; }
    if (decision.state === 'started') {
      this.videoStartedSent = true;
    }
    HarmonyPlaybackProgressReporter.shared().enqueueDecision(
      MoviePilotRepository.shared(),
      itemId,
      server,
      req.mediaSourceId ?? '',
      decision,
      req.playSessionId ?? this.videoSyncTracker.getPlaySessionId(),
      reportDuration,
      audioIdx,
      subIdx,
      this.transcodeSession ? 'Transcode' : 'DirectPlay'
    );
  }

  /** 清除上个媒体的提示定时器。 */
  private clearResumeBannerTimer(): void {
    if (this.resumeBannerTimer !== -1) {
      clearTimeout(this.resumeBannerTimer);
      this.resumeBannerTimer = -1;
    }
  }

  /** 续播提示允许用户在短时间内返回片头。 */
  private showResumeBanner(resumeMs: number): void {
    this.resumeBannerText = `已从 ${formatMediaDurationMs(resumeMs)} 续播`;
    this.clearResumeBannerTimer();
    this.resumeBannerTimer = setTimeout(() => {
      this.resumeBannerText = '';
    }, 6000);
  }

  /** 清除当前版本断点并重新开始播放。 */
  private handleRestartFromBeginning(): void {
    this.resumeBannerText = '';
    this.clearResumeBannerTimer();
    const key = buildPlaybackResumeKey(this.activeVideoReq);
    if (key.length > 0) {
      PlaybackPreferencesStore.clearLocalResumeMs(key);
    }
    this.seekVideoMs(0);
  }

  /** 倒计时跟随真实播放时钟，暂停、缓冲或拖动不会提前截断正片。 */
  private checkUpNextTrigger(): void {
    const wasShowing = this.showUpNextCard;
    const remaining = this.durationMs - this.positionMs;
    this.showUpNextCard = !this.request.isAudio && this.activeVideoReq?.remotePlaylistId === undefined &&
      !this.upNextDismissedForCurrent && this.durationMs >= 20000 &&
      this.videoQueueIdx + 1 < this.videoQueue.length && remaining > 0 && remaining <= 5000;
    if (this.showUpNextCard) {
      this.upNextCountdownSec = Math.ceil(remaining / 1000);
      if (this.television && !wasShowing) {
        setTimeout(() => {
          try {
            this.getUIContext().getFocusController().requestFocus('mp_tv_upnext_play');
          } catch {
            // 忽略焦点请求失败
          }
        }, 60);
      }
    }
  }

  /** 取消本集的自动连播。 */
  private dismissUpNextCard(): void {
    this.upNextDismissedForCurrent = true;
    this.showUpNextCard = false;
  }

  /** 让尚未返回的换流清单失效，防止覆盖切集或退出后的界面。 */
  private invalidateQuality(): void {
    this.qualityEpoch++;
    this.qualityBusy = false;
  }

  /** 结束旧播放器对应的转码，不触碰同一设备上的其他播放会话。 */
  private stopEncoding(): void {
    if (!this.transcodeSession) { return; }
    this.transcodeSession = null;
    this.quality = EMBY_LEVELS[0];
    const old = EmbyDirectSession.from(this.activeVideoReq);
    const epoch = this.qualityEpoch;
    if (!old) { return; }
    old.stop(this.encodingDevice).then((ok: boolean) => {
      if (!ok && epoch === this.qualityEpoch && !this.viewDisappeared) { this.qualityNotice = '旧转码清理未确认'; }
    }).catch(() => {});
  }

  /** 在原画和各档转码间切换，保留播放意图，重复使用过的会话必须重新协商。 */
  private async changeQuality(level: EmbyQuality): Promise<void> {
    if (this.activeVideoReq.remotePlaylistId !== undefined || this.qualityBusy || this.quality.height === level.height || this.viewDisappeared || this.isPipActive) { return; }
    const previous = EmbyDirectSession.from(this.activeVideoReq);
    if (!previous) { return; }
    const epoch = ++this.qualityEpoch;
    const generation = this.videoLoadGeneration;
    this.qualityBusy = true;
    this.qualityNotice = '';
    this.showPlayerSheet = false;
    this.showTransientHud('waveform', '正在切换至 ' + level.label);
    try {
      let session: EmbyDirectSession = previous;
      const device = await HarmonyPlaybackProgressReporter.shared().ensureClientId();
      if (epoch !== this.qualityEpoch || generation !== this.videoLoadGeneration || this.viewDisappeared) { return; }
      if (!device.trim()) { throw new Error('未获取到设备标识'); }
      if (level.height > 0 && this.encodingDevice.length > 0) {
        const old = previous.original;
        const stream = await MoviePilotRepository.shared().fetchVideoStreamInfo(old.itemId ?? '', old.server ?? '', previous.sourceId);
        if (epoch !== this.qualityEpoch || generation !== this.videoLoadGeneration || this.viewDisappeared) { return; }
        if (!stream) { throw new Error('清单不可用'); }
        const next = buildPlaybackRequestFromStreamInfo(stream, old.title, old.subtitle, {
          queue: old.queue, queueIndex: old.queueIndex, overrideArtworkUrl: old.artworkUrl,
          preferredAudioLang: old.preferredAudioLang, preferredAudioIndex: old.preferredAudioIndex,
          preferredSubLang: old.preferredSubLang, preferredExternalSubUrl: old.preferredExternalSubUrl,
          disableSubtitles: old.disableSubtitles
        });
        next.partGroupId = old.partGroupId;
        const fresh = EmbyDirectSession.from(next);
        if (!fresh || !fresh.canReplace(previous)) { throw new Error('会话不匹配'); }
        session = fresh;
      }
      const position = this.resolveLiveVideoPositionMs();
      if (session !== previous) { this.dispatchVideoSync('stop', true, position); }
      this.stopEncoding();
      if (level.height > 0) {
        this.encodingDevice = device;
        this.transcodeSession = session;
      }
      this.quality = level;
      this.preservePlaybackSession = session === previous;
      await this.initVideoPlayer(session.original, position, this.isPlaying, true);
      if (epoch === this.qualityEpoch && !this.videoLoadFailed) { this.showTransientHud('waveform', '画质 · ' + level.label); }
    } catch {
      if (epoch !== this.qualityEpoch) { return; }
      this.qualityNotice = '未获取到新的 Emby 播放会话，保留当前画质';
      this.showTransientHud('xmark', this.qualityNotice);
    } finally {
      if (epoch === this.qualityEpoch) { this.qualityBusy = false; }
    }
  }

  /** 转码失败先恢复当前会话的直连原画，原画本身出错才进入常规路由降级。 */
  private recoverQuality(): boolean {
    if (!this.transcodeSession) { return false; }
    const position = this.positionMs;
    this.qualityNotice = this.quality.height.toString() + 'p 加载失败，已切回原画';
    this.invalidateQuality();
    this.stopEncoding();
    this.showTransientHud('xmark', this.qualityNotice);
    this.preservePlaybackSession = true;
    this.initVideoPlayer(this.activeVideoReq, position, this.isPlaying, true).catch(() => {});
    return true;
  }

  /** 智慧屏返回键依次退出选项、信息及连播提示。 */
  private handleRemoteBack(): boolean {
    if (this.showDiscMenu) { this.finishDiscMenu(-1, ''); return true; }
    if (this.showPlayerSheet) { this.showPlayerSheet = false; this.resetControlsAutoHideTimer(); return true; }
    if (this.infoMode === 'panel') { this.clearPlaybackInfo(); this.resetControlsAutoHideTimer(); return true; }
    if (this.showUpNextCard) { this.dismissUpNextCard(); return true; }
    return false;
  }

  /** 方向键在可见面板内用于焦点移动，隐藏控制栏时直接快进快退；智慧屏全屏音乐支持遥控播控与焦点导航。 */
  private handleRemoteKey(event: KeyEvent): void {
    if (this.showDiscMenu) { return; }
    if (!this.television || event.type !== KeyType.Down) { return; }
    const code = event.keyCode;
    if (this.request.isAudio) {
      if (code === KeyCode.KEYCODE_MENU) {
        if (!this.handleRemoteBack()) { this.openSheet('queue'); }
      } else if (code === KeyCode.KEYCODE_MEDIA_PLAY_PAUSE || code === KeyCode.KEYCODE_SPACE) {
        this.handleTogglePlay();
      } else if (code === KeyCode.KEYCODE_MEDIA_PLAY || code === KeyCode.KEYCODE_MEDIA_PAUSE) {
        if (this.isPlaying !== (code === KeyCode.KEYCODE_MEDIA_PLAY)) { this.handleTogglePlay(); }
      } else if (code === KeyCode.KEYCODE_MEDIA_PREVIOUS) {
        HarmonyAudioSession.shared().playPrevious().catch(() => {});
      } else if (code === KeyCode.KEYCODE_MEDIA_NEXT) {
        HarmonyAudioSession.shared().playNext(false).catch(() => {});
      } else if (code === KeyCode.KEYCODE_MEDIA_REWIND) {
        HarmonyAudioSession.shared().seekMs(Math.max(0, this.positionMs - 10000));
      } else if (code === KeyCode.KEYCODE_MEDIA_FAST_FORWARD) {
        HarmonyAudioSession.shared().seekMs(this.positionMs + 10000);
      } else if (this.showPlayerSheet) {
        return;
      } else if (this.tvFocusedControl.length > 0) {
        return;
      } else if (code === KeyCode.KEYCODE_DPAD_LEFT) {
        if (this.audioQueue.length > 1) {
          HarmonyAudioSession.shared().playPrevious().catch(() => {});
        } else {
          HarmonyAudioSession.shared().seekMs(Math.max(0, this.positionMs - 10000));
        }
      } else if (code === KeyCode.KEYCODE_DPAD_RIGHT) {
        if (this.audioQueue.length > 1) {
          HarmonyAudioSession.shared().playNext(false).catch(() => {});
        } else {
          HarmonyAudioSession.shared().seekMs(this.positionMs + 10000);
        }
      } else if (code === KeyCode.KEYCODE_DPAD_CENTER || code === KeyCode.KEYCODE_ENTER) {
        this.handleTogglePlay();
      } else {
        return;
      }
      event.stopPropagation();
      return;
    }
    if (!this.videoReadyForControls) { return; }
    if (code === KeyCode.KEYCODE_MENU) {
      if (!this.handleRemoteBack()) { this.openSheet('more'); }
    } else if (code === KeyCode.KEYCODE_MEDIA_PLAY_PAUSE || code === KeyCode.KEYCODE_SPACE) {
      this.handleTogglePlay();
    } else if (code === KeyCode.KEYCODE_MEDIA_PLAY || code === KeyCode.KEYCODE_MEDIA_PAUSE) {
      if (this.isPlaying !== (code === KeyCode.KEYCODE_MEDIA_PLAY)) { this.handleTogglePlay(); }
    } else if (code === KeyCode.KEYCODE_MEDIA_PREVIOUS) { this.playPreviousVideoEpisode(); }
    else if (code === KeyCode.KEYCODE_MEDIA_NEXT) { this.playNextVideoEpisode(); }
    else if (code === KeyCode.KEYCODE_MEDIA_REWIND) { this.seekVideoRelativeMs(-10000); }
    else if (code === KeyCode.KEYCODE_MEDIA_FAST_FORWARD) { this.seekVideoRelativeMs(10000); }
    else if (this.showPlayerSheet || this.infoMode === 'panel' || this.controlsVisible || this.showUpNextCard || this.resumeBannerText.length > 0) {
      this.resetControlsAutoHideTimer();
      return;
    } else if (code === KeyCode.KEYCODE_DPAD_LEFT || code === KeyCode.KEYCODE_DPAD_RIGHT) {
      this.seekVideoRelativeMs(code === KeyCode.KEYCODE_DPAD_LEFT ? -10000 : 10000);
    } else if (code === KeyCode.KEYCODE_DPAD_UP || code === KeyCode.KEYCODE_DPAD_DOWN) {
      this.toggleControlsVisibility();
    } else if (code === KeyCode.KEYCODE_DPAD_CENTER || code === KeyCode.KEYCODE_ENTER) {
      this.handleTogglePlay();
    } else { return; }
    event.stopPropagation();
  }

  /** 根据当前实际播放方式显示路由说明。 */
  private routeSummaryLabel(): string {
    if (this.transcodeSession) { return 'Emby 转码 · HLS'; }
    if (this.activeRouteKind === 'server_lan') { return '直流播放 · 局域网直连'; }
    if (this.activeRouteKind === 'server_wan') { return '直流播放 · 外网直连'; }
    if (this.activeRouteKind === 'strm_direct') { return '直流播放 · STRM 直链'; }
    if (this.activeRouteKind === 'mp_proxy') { return '非直流播放 · 后台中转'; }
    return '';
  }

  /** 硬解时钟已推进但未输出首帧时，在同一会话内从当前位置重试软解。 */
  private retryUsingSoftwareDecode(req: HarmonyPlaybackRequest, startMs: number, positionMs: number): boolean {
    const duration = req.bluRayDurationMs ?? this.durationMs;
    if (!req.url || positionMs - startMs < 1600 || (duration > 0 && positionMs >= duration - 500) ||
      this.enhancedPlayer.hasRenderedVideo()) {
      return false;
    }
    this.preservePlaybackSession = true;
    this.initVideoPlayer(req, positionMs, true, true, true).catch(() => {});
    return true;
  }

  /** 标记失败直连并按清单顺序选择后续路线。 */
  private tryFallbackVideoRoute(req: HarmonyPlaybackRequest): boolean {
    const curKind = (req.activeRouteKind ?? '').trim();
    const serverName = (req.server ?? '').trim();
    if ((curKind === 'server_lan' || curKind === 'server_wan') && req.url.length > 0) {
      HarmonyPlaybackRouteResolver.shared().markRouteFailed(serverName, req.url);
    }
    const fallbacks: PlaybackRouteCandidate[] = req.fallbackRoutes ? req.fallbackRoutes.slice() : [];
    const legacyUrl = (req.proxyFallbackUrl ?? '').trim();
    if (legacyUrl.length > 0 && legacyUrl !== req.url && !fallbacks.some((f: PlaybackRouteCandidate) => f.url === legacyUrl)) {
      fallbacks.push({
        kind: 'mp_proxy',
        url: legacyUrl,
        probe_url: null,
        headers: req.proxyFallbackHeaders ?? {},
        priority: 100,
        requires_same_origin_auth: true
      });
    }
    while (fallbacks.length > 0) {
      const nextRoute = fallbacks.shift();
      if (!nextRoute || !nextRoute.url || nextRoute.url === req.url) { continue; }
      const nextHeaders = nextRoute.kind === 'mp_proxy'
        ? (req.proxyFallbackHeaders ?? nextRoute.headers)
        : nextRoute.headers;
      this.didFallbackToProxy = nextRoute.kind === 'mp_proxy';
      this.recoveryStage = '线路回退';
      const fallbackReq = this.copyRouteRequest(req);
      fallbackReq.url = nextRoute.url;
      fallbackReq.headers = nextHeaders;
      fallbackReq.activeRouteKind = nextRoute.kind;
      fallbackReq.fallbackRoutes = fallbacks;
      // 沿用本次会话的断点和进度序列，避免从片头重新上报 start。
      this.preservePlaybackSession = true;
      this.initVideoPlayer(fallbackReq, this.positionMs || req.resumePositionMs, true, true).catch(() => {});
      return true;
    }
    return false;
  }

  /** 线路回退与原盘选题都只产生新请求，不改变旧播放器回调捕获的状态。 */
  private copyRouteRequest(req: HarmonyPlaybackRequest): HarmonyPlaybackRequest {
    return {
      url: req.url,
      headers: req.headers,
      isoHint: req.isoHint || isIsoTarget(req.url),
      probeDisc: req.probeDisc || req.activeRouteKind === 'strm_direct',
      remotePlaylistId: req.remotePlaylistId,
      bluRayDurationMs: req.bluRayDurationMs,
      danmakuEnabled: req.danmakuEnabled,
      seriesName: req.seriesName,
      seasonNumber: req.seasonNumber,
      episodeNumber: req.episodeNumber,
      year: req.year,
      tmdbId: req.tmdbId,
      fileName: req.fileName,
      fileSize: req.fileSize,
      chapters: req.chapters,
      playbackOwner: req.playbackOwner,
      editionProfile: req.editionProfile,
      sourceContainer: req.sourceContainer,
      editionOptions: req.editionOptions,
      editionDetail: req.editionDetail,
      preferredEmbeddedSubIndex: req.preferredEmbeddedSubIndex,
      editionLabel: req.editionLabel,
      manualAudio: req.manualAudio,
      manualSubtitle: req.manualSubtitle,
      proxyFallbackUrl: req.proxyFallbackUrl,
      proxyFallbackHeaders: req.proxyFallbackHeaders,
      activeRouteKind: req.activeRouteKind,
      fallbackRoutes: req.fallbackRoutes,
      title: req.title,
      subtitle: req.subtitle,
      artist: req.artist,
      album: req.album,
      artworkUrl: req.artworkUrl,
      isAudio: req.isAudio,
      lyricsLrc: req.lyricsLrc,
      lyricsUrl: req.lyricsUrl,
      itemId: req.itemId,
      server: req.server,
      serverType: req.serverType,
      mediaSourceId: req.mediaSourceId,
      playSessionId: req.playSessionId,      playbackLease: req.playbackLease,
      progressSyncMode: req.progressSyncMode,
      resumePositionMs: req.resumePositionMs,
      subtitles: req.subtitles,
      preferredAudioLang: req.preferredAudioLang,
      preferredAudioIndex: req.preferredAudioIndex,
      preferredSubLang: req.preferredSubLang,
      preferredExternalSubUrl: req.preferredExternalSubUrl,
      disableSubtitles: req.disableSubtitles,
      isSessionBound: req.isSessionBound,
      queue: req.queue,
      queueIndex: req.queueIndex,
      partGroupId: req.partGroupId,
      requestedPartItemId: req.requestedPartItemId,
      initialPositionMsOverride: req.initialPositionMsOverride
    };
  }

  /** 释放候选标题占用的网络请求和本地流租约，不影响正在播放的标题。 */
  private cancelPendingDiscTitle(): void {
    this.pendingDiscSource?.close();
    this.pendingDiscSource = null;
  }

  /** 打开光盘图形时只暂停当前播放器，保留会话、断点和源读取器。 */
  private beginDiscMenu(): void {
    if (this.showDiscMenu || !this.remoteSource || this.discMainId < 0 || this.qualityBusy ||
      this.pendingDiscSource || this.viewDisappeared || this.transcodeSession || this.isPipActive) { return; }
    this.showPlayerSheet = false;
    this.discMenuWasPlaying = this.isPlaying;
    this.discMenuGeneration = this.videoLoadGeneration;
    this.showDiscMenu = true;
    if (this.isPlaying) { this.setVideoPlaying(false); }
    this.clearControlsAutoHideTimer();
  }

  /** 菜单只能访问仍然属于本次播放的镜像。 */
  private async loadDiscMenu(): Promise<string> {
    if (!this.showDiscMenu || this.videoLoadGeneration !== this.discMenuGeneration || !this.remoteSource) {
      throw new Error('原盘已退出');
    }
    return this.remoteSource.openDiscMenu();
  }

  /** 返回、失败或选择当前标题均留在原播放位置。切换失败也恢复之前的播放状态。 */
  private finishDiscMenu(id: number, message: string): void {
    if (!this.showDiscMenu) { return; }
    this.showDiscMenu = false;
    const generation = this.discMenuGeneration;
    if (this.viewDisappeared || generation !== this.videoLoadGeneration) { return; }
    const resume = this.discMenuWasPlaying;
    this.controlsVisible = true;
    const restore = (): void => {
      if (!this.viewDisappeared && generation === this.videoLoadGeneration && !this.showDiscMenu && !this.isPipActive) {
        if (resume && !this.isPlaying) { this.setVideoPlaying(true); }
        this.resetControlsAutoHideTimer();
      }
    };
    if (id >= 0 && this.remoteDiscTitles.some((title: RemoteDiscTitle) => title.id === id)) {
      this.changeDiscTitle(id, resume).then(restore, restore);
      return;
    }
    if (message || id >= 0) { this.showTransientHud('xmark', message || '原盘标题不可用'); }
    restore();
  }

  /** 只有同一张光盘内的用户选择才能复用鉴权，不能将标题编号带进另一集。 */
  private async changeDiscTitle(id: number, resumePlayback?: boolean): Promise<void> {
    const current = this.activeVideoReq;
    if (this.isPipActive || this.viewDisappeared || this.qualityBusy || this.transcodeSession ||
      !this.remoteDiscTitles.some((title: RemoteDiscTitle) => title.id === id)) { return; }
    this.showPlayerSheet = false;
    this.resetControlsAutoHideTimer();
    this.cancelPendingDiscTitle();
    if ((current.remotePlaylistId ?? this.discMainId) === id && !this.videoLoadFailed) { return; }
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    if (current.playbackOwner !== undefined && current.playbackOwner !== owner) { return; }
    const generation = this.videoLoadGeneration;
    const epoch = ++this.episodeEpoch;
    const req = this.copyRouteRequest(current);
    req.remotePlaylistId = id;
    req.isoHint = true;
    const source = new RemotePlaybackSource(req.url, req.headers ?? {});
    this.pendingDiscSource = source;
    this.showTransientHud('waveform', '正在读取原盘标题');
    try {
      const url = await source.open(req);
      if (generation !== this.videoLoadGeneration || epoch !== this.episodeEpoch || this.viewDisappeared ||
        this.pendingDiscSource !== source || owner !== repo.settingsSessionGeneration() || this.isPipActive) { return; }
      if (source.selectedPlaylistId !== id || source.mainPlaylistId !== this.discMainId) {
        throw new Error('原盘标题不匹配');
      }
      const main = id === this.discMainId;
      if (current.remotePlaylistId === undefined) {
        this.pausedMain = { positionMs: this.positionMs, durationMs: this.durationMs };
      }
      this.dispatchVideoSync('pause', true);
      req.remotePlaylistId = main ? undefined : id;
      const resume = main ? this.pausedMain?.positionMs ?? 0 :
        PlaybackPreferencesStore.getLocalResumeMs(buildPlaybackResumeKey(req));
      req.resumePositionMs = resume;
      req.initialPositionMsOverride = undefined;
      req.preferredAudioIndex = undefined;
      req.preferredEmbeddedSubIndex = undefined;
      req.manualAudio = false;
      req.manualSubtitle = false;
      if (main) { this.pausedMain = null; }
      this.pendingDiscSource = null;
      this.invalidateQuality();
      await this.initVideoPlayer(req, resume, resumePlayback ?? (this.isPlaying || this.videoLoadFailed), true, false, { source, url });
    } catch {
      if (this.pendingDiscSource === source && generation === this.videoLoadGeneration &&
        epoch === this.episodeEpoch && !this.viewDisappeared && owner === repo.settingsSessionGeneration()) {
        this.showTransientHud('xmark', '所选原盘标题不可用，已保留当前标题');
      }
    } finally {
      if (this.pendingDiscSource === source) { this.cancelPendingDiscTitle(); }
    }
  }

  /** 先展示正片，其余标题按光盘解析器的时长顺序排列。 */
  private discTitleLabel(title: RemoteDiscTitle): string {
    const selected = (this.activeVideoReq.remotePlaylistId ?? this.discMainId) === title.id;
    const label = title.id === this.discMainId ? '正片' : '其他标题';
    return (selected ? '✓ ' : '') + label + ' · ' + title.id.toString().padStart(5, '0') +
      ' · ' + formatMediaDurationMs(title.durationMs);
  }

  /** 小窗交接时保留原解码器，只有画布上下文实际被替换才在当前线路恢复。 */
  private bindVideoSurface(ctx: object): void {
    if (!this.enhancedPlayer.bindSurfaceContext(this.ijkSurfaceId, ctx)) { return; }
    this.pendingSurfaceGeneration = this.videoLoadGeneration;
    this.restoreVideoSurface();
  }

  /** 复用当前文件、授权和解码选择，避免回前台或转屏时读到过期断点。 */
  private restoreVideoSurface(): void {
    if (this.pendingSurfaceGeneration !== this.videoLoadGeneration ||
      this.isPipActive || this.pipController.isRestoring()) { return; }
    this.pendingSurfaceGeneration = -1;
    if (this.viewDisappeared || this.videoLoadFailed || !this.preparedUrl || !this.control.valid()) { return; }
    this.preservePlaybackSession = true;
    const restoredGeneration = this.videoLoadGeneration + 1;
    this.initVideoPlayer(this.activeVideoReq, this.positionMs, this.isPlaying, true,
      this.preparedWithSoftware, undefined, true).catch(() => {
      if (this.videoLoadGeneration === restoredGeneration) { this.markVideoFailed(); }
    });
  }

  /** 初始化当前播放线路，换画质或软解重试时沿用播放进度。 */
  private async initVideoPlayer(
    incoming: HarmonyPlaybackRequest,
    startPosOverrideMs?: number,
    autoPlay: boolean = true,
    keepSession: boolean = false,
    softwareDecodeRetry: boolean = false,
    preparedDisc?: PreparedDiscTitle,
    restoringSurface: boolean = false
  ): Promise<void> {
    if (!keepSession) {
      this.invalidateQuality();
      this.stopEncoding();
      this.encodingDevice = '';
      this.qualityNotice = '';
    }
    if (incoming.isSessionBound && incoming.playbackOwner === undefined) {
      incoming.playbackOwner = MoviePilotRepository.shared().settingsSessionGeneration();
    }
    const gen = ++this.videoLoadGeneration;
    this.clearPlaybackInfo();
    const req = keepSession ? incoming : await expandMultipartPlayback(incoming);
    if (gen !== this.videoLoadGeneration) { return; }
    if (incoming.playbackOwner !== undefined &&
      incoming.playbackOwner !== MoviePilotRepository.shared().settingsSessionGeneration()) { return; }
    if (!req) { this.isBuffering = false; this.showTransientHud('xmark', '无法读取分段播放信息'); return; }
    this.videoQueue = req.queue ?? [];
    this.videoQueueIdx = req.queueIndex ?? 0;
    startPosOverrideMs = startPosOverrideMs ?? req.initialPositionMsOverride;
    const isHotSwitch = this.preservePlaybackSession;
    this.videoLoadFailed = false;
    this.videoReadyForControls = false;
    this.controlsVisible = true;
    this.syncImmersiveSystemBars(true);
    // 画布重建和软解重试都必须保留已打开的文件、光盘与本地代理。
    const keepSource = (softwareDecodeRetry || restoringSurface) &&
      this.preparedUrl.length > 0 && this.activeVideoReq === req;
    this.releaseVideoPlayerResources(keepSource);
    if (!keepSession && !this.control.start(req.playbackLease, () => this.positionMs, (reason: string) => {
      this.videoLoadGeneration++;
      this.episodeEpoch++;
      this.invalidateQuality();
      this.stopEncoding();
      this.dispatchVideoSync('stop', true);
      this.isPlaying = false;
      this.pipController.destroy().catch(() => {});
      this.releaseVideoPlayerResources();
      this.onClose();
      this.getUIContext().getPromptAction().showToast({ message: reason || '播放授权已结束' });
    })) { return; }
    this.preservePlaybackSession = false;
    if (!isHotSwitch && !preparedDisc) {
      this.pausedMain = null;
      this.remoteDiscTitles = [];
      this.discMainId = -1;
      this.recoveryStage = '首次加载';
      this.videoSyncTracker.reset(req.playSessionId ?? '');
      this.videoStartedSent = false;
      this.videoProgressTickCount = 0;
    }

    this.activeVideoReq = req;
    this.activeRouteKind = req.activeRouteKind ?? '';
    this.activeRouteServer = req.server ?? '';
    this.displayTitle = req.title;
    this.displaySubtitle = req.remotePlaylistId === undefined ? req.subtitle :
      '原盘标题 ' + req.remotePlaylistId.toString().padStart(5, '0');
    this.displayArtworkUrl = req.artworkUrl ?? '';
    const carriedStartMs = startPosOverrideMs !== undefined ? Math.max(0, startPosOverrideMs) : 0;
    this.previewPositionMs = -1;
    this.isDraggingSlider = false;
    this.panMode = 'undecided';
    this.positionMs = carriedStartMs;
    if (!isHotSwitch) {
      this.durationMs = req.bluRayDurationMs ?? 0;
      this.subtitleOffsetMs = 0;
      this.secondSubSeq += 1;
      this.secondSubCues = [];
      this.secondSubId = '';
      this.secondSubText = '';
      this.videoW = 0;
      this.videoH = 0;
      this.progress = 0;
      this.activeSubtitleText = '';
      this.externalSubCues = [];
      this.externalSubCueCache.clear();
      this.subtitleLoadSeq += 1;
      this.isSubtitleLoading = false;
      this.failedSubId = '';
      this.activeEmbeddedSubTrackIndex = -1;
      this.activeSubIsExternal = false;
      this.selectedSubId = 'off';
      this.audioTrackOptions = [];
      this.selectedAudioTrackIndex = -1;
      this.subtitleOptions = req.remotePlaylistId === undefined && req.subtitles ? req.subtitles.slice() : [];
      this.showUpNextCard = false;
      this.upNextDismissedForCurrent = false;
      this.resumeBannerText = '';
      this.clearResumeBannerTimer();
      if (req.remotePlaylistId === undefined) { this.loadDanmakuForRequest(req, gen).catch(() => {}); }
    }
    this.isBuffering = true;
    this.isPlaying = autoPlay;

    // 本地库已看、重置和跨设备播完均会返回 0，只有其它来源使用设备缓存兜底。
    const localResume = req.serverType === 'local' ? 0 : PlaybackPreferencesStore.getLocalResumeMs(buildPlaybackResumeKey(req));
    const initialResumeMs = startPosOverrideMs !== undefined
      ? carriedStartMs
      : ((req.resumePositionMs ?? 0) > 0 ? req.resumePositionMs ?? 0 : localResume);
    const effectiveStartMs = initialResumeMs > 30000 || startPosOverrideMs !== undefined ? initialResumeMs : 0;
    let targetUrl = req.fdPath?.trim() || req.url;
    let headers = req.headers ?? {};
    try {
      if (keepSource) {
        targetUrl = this.preparedUrl;
      } else {
        if (this.transcodeSession) {
          targetUrl = this.transcodeSession.playlist(this.quality, this.encodingDevice);
          headers = this.transcodeSession.headers;
        } else if (targetUrl.startsWith('file://') || targetUrl.startsWith('/')) {
          if (RustCoreBridge.isStrmPath(targetUrl)) {
            const parsed = resolveLocalStrmFile(targetUrl, req.cleanupTempOnClose === true);
            if (!parsed) { throw new Error('STRM 无效'); }
            targetUrl = parsed.url;
            headers = parsed.headers;
            req.activeRouteKind = 'strm_direct';
            req.url = targetUrl;
            req.headers = headers;
            req.fdPath = undefined;
          } else {
            this.openedVideoFd = openLocalPlaybackFd(targetUrl, req.cleanupTempOnClose === true);
            if (!this.openedVideoFd) { throw new Error('无法读取本地视频'); }
            targetUrl = '/proc/self/fd/' + this.openedVideoFd.fd.toString();
          }
        }
        const source = preparedDisc?.source ?? new RemotePlaybackSource(targetUrl, headers);
        this.remoteSource = source;
        targetUrl = preparedDisc?.url ?? await source.open(req, this.transcodeSession !== null);
        if (gen !== this.videoLoadGeneration || source !== this.remoteSource) { source.close(); return; }
        if (req.remotePlaylistId !== undefined && source.selectedPlaylistId !== req.remotePlaylistId) {
          source.close();
          throw new Error('所选原盘标题无法在当前线路播放');
        }
        this.discMainId = source.mainPlaylistId ?? -1;
        this.remoteDiscTitles = (source.discTitles ?? []).slice().sort((a: RemoteDiscTitle, b: RemoteDiscTitle) =>
          Number(b.id === this.discMainId) - Number(a.id === this.discMainId));
        if (source.durationMs !== undefined) {
          req.bluRayDurationMs = source.durationMs;
          this.durationMs = source.durationMs;
          req.chapters = source.chapters;
        } else if (req.bluRayDurationMs !== undefined && !req.localStreamToken) {
          req.bluRayDurationMs = undefined;
          req.chapters = [];
          this.durationMs = 0;
        }
        this.preparedUrl = targetUrl;
      }
    } catch {
      if (gen !== this.videoLoadGeneration || this.recoverQuality() || this.tryFallbackVideoRoute(req)) { return; }
      this.markVideoFailed();
      return;
    }
    const cfg: EnhancedLoadConfig = {
      url: targetUrl,
      headers: {},
      autoPlay: false,
      speed: HARMONY_SPEED_VALUES[this.speedIndex] ?? 1.0,
      forceSoftwareDecode: softwareDecodeRetry || PlaybackPreferencesStore.getDecodeMode() === 'sw_force',
      largeBuffer: PlaybackPreferencesStore.getBufferProfile() === 'large'
    };
    this.preparedWithSoftware = cfg.forceSoftwareDecode;
    this.decodeStrategy = cfg.forceSoftwareDecode ? '软件解码' : '自动';
    if (softwareDecodeRetry && !restoringSurface) { this.recoveryStage = '首帧前切换软件解码'; }
    let pendingResume = effectiveStartMs > 0;
    let lastClock = effectiveStartMs;
    let clockStart = effectiveStartMs;
    const finishPreparation = (): void => {
      if (gen !== this.videoLoadGeneration || this.videoLoadFailed) { return; }
      this.videoReadyForControls = true;
      this.isBuffering = false;
      if (this.isPlaying && this.control.valid()) {
        this.enhancedPlayer.play();
        this.dispatchVideoSync(this.videoStartedSent ? 'resume' : 'start', false);
      }
      if (!isHotSwitch && effectiveStartMs > 30000) { this.showResumeBanner(effectiveStartMs); }
      this.startVideoProgressTimer();
      this.resetControlsAutoHideTimer();
      if (!restoringSurface) { this.attachPipIfSupported(); }
      this.inspectTracksAndApplyDefaults(targetUrl, req, gen).catch(() => {});
    };
    this.enhancedPlayer.load(cfg, {
      onPrepared: (durMs: number) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (durMs > 0 && req.bluRayDurationMs === undefined) { this.durationMs = durMs; }
        if (!pendingResume) { finishPreparation(); return; }
        this.positionMs = effectiveStartMs;
        if (!this.enhancedPlayer.seekTo(effectiveStartMs)) { this.markVideoFailed(); }
      },
      onSeekComplete: () => {
        if (!pendingResume || gen !== this.videoLoadGeneration) { return; }
        pendingResume = false;
        finishPreparation();
      },
      onInterrupt: (resume: boolean) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (!resume && this.isPlaying) { this.interruptedVideoWhilePlaying = true; this.setVideoPlaying(false); }
        if (resume && this.interruptedVideoWhilePlaying) { this.interruptedVideoWhilePlaying = false; this.setVideoPlaying(true); }
      },
      onVideoSizeChanged: (w: number, h: number) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (w > 0 && h > 0) {
          this.videoW = w;
          this.videoH = h;
        }
      },
      onBufferingChanged: (buffering: boolean) => {
        if (gen !== this.videoLoadGeneration) { return; }
        this.isBuffering = buffering;
      },
      onProgress: (posMs: number, durMs: number, playing: boolean) => {
        if (gen !== this.videoLoadGeneration || pendingResume || this.videoLoadFailed) { return; }
        // 按连续播放的媒体时间判断首帧，排除断点跳转、拖动与网络缓冲。
        if (!playing || this.isDraggingSlider || this.panMode === 'scrub' || this.isBuffering ||
          posMs < lastClock || posMs - lastClock > 1500) {
          clockStart = posMs;
        }
        lastClock = posMs;
        if (playing && !this.enhancedPlayer.hasRenderedVideo()) {
          if (!cfg.forceSoftwareDecode && this.retryUsingSoftwareDecode(req, clockStart, posMs)) { return; }
          if (cfg.forceSoftwareDecode && posMs - clockStart >= 3500) {
            if (!this.recoverQuality() && !this.tryFallbackVideoRoute(req)) { this.markVideoFailed(); }
            return;
          }
        }
        this.isPlaying = playing;
        if (playing) { this.schedulePlaybackSplash(); }
        if (durMs > 0 && req.bluRayDurationMs === undefined) {
          this.durationMs = durMs;
        }
        if (!this.isDraggingSlider && this.panMode !== 'scrub') {
          this.positionMs = posMs;
          if (this.durationMs > 0) {
            this.progress = Math.min(100, Math.max(0, (posMs / this.durationMs) * 100));
          }
        }
        this.refreshTextTracks(posMs);
        this.syncDanmakuClock(this.positionMs, playing);
        this.checkUpNextTrigger();
      },
      onTimedText: (text: string) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (!this.activeSubIsExternal && this.selectedSubId !== 'off') {
          this.handleEmbeddedTimedText(text, gen);
        }
      },
      onCompletion: () => {
        if (gen !== this.videoLoadGeneration) { return; }
        this.isPlaying = false;
        this.stopVideoProgressTimer();
        const resumeKey = buildPlaybackResumeKey(req);
        if (resumeKey.length > 0) {
          PlaybackPreferencesStore.clearLocalResumeMs(resumeKey);
        }
        this.dispatchVideoSync('finish', true, this.durationMs > 0 ? this.durationMs : this.positionMs);
        if (req.remotePlaylistId === undefined && !this.upNextDismissedForCurrent &&
          this.videoQueueIdx + 1 < this.videoQueue.length) {
          this.showUpNextCard = false;
          this.playNextVideoEpisode();
        } else {
          this.controlsVisible = true;
          this.syncImmersiveSystemBars(true);
        }
      },
      onError: () => {
        if (gen !== this.videoLoadGeneration || this.recoverQuality()) { return; }
        const noFrame = !this.enhancedPlayer.hasRenderedVideo();
        if (!cfg.forceSoftwareDecode && noFrame) {
          this.preservePlaybackSession = true;
          this.initVideoPlayer(req, effectiveStartMs, this.isPlaying, true, true).catch(() => {});
          return;
        }
        const isStartupFailure = noFrame || !this.videoStartedSent || this.positionMs <= effectiveStartMs + 3000;
        if (isStartupFailure && this.tryFallbackVideoRoute(req)) {
          return;
        }
        this.markVideoFailed();
      }
    });
  }

  /** 线路全部失败时显式结束等待，允许在原位重试。 */
  private markVideoFailed(): void {
    this.recoveryStage = this.recoveryStage + ' · 播放失败';
    this.videoLoadFailed = true;
    this.videoReadyForControls = true;
    this.isBuffering = false;
    this.isPlaying = false;
    this.stopVideoProgressTimer();
    this.enhancedPlayer.pause();
    this.showTransientHud('xmark', '无法加载当前媒体流，请检查播放线路或切换解码模式');
  }

  /** 将系统小窗绑定到当前内核并在退出时释放对应会话。 */
  private attachPipIfSupported(): void {
    if (!this.pipSupported) {
      return;
    }
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    this.pipController.attach(
      ctx,
      this.xComponentController,
      this.videoQueue.length > 1,
      this.autoPipEnabled,
      this.videoW,
      this.videoH,
      {
        onTogglePlayPause: (shouldPlay?: boolean) => {
          if (shouldPlay !== undefined) {
            this.setVideoPlaying(shouldPlay);
          } else {
            this.setVideoPlaying(!this.isPlaying);
          }
        },
        onNext: () => {
          this.playNextVideoEpisode();
        },
        onPrevious: () => {
          this.playPreviousVideoEpisode();
        },
        onFastForward: () => {
          this.seekVideoRelativeMs(10000);
        },
        onFastBackward: () => {
          this.seekVideoRelativeMs(-10000);
        },
        onPipStateChanged: (active: boolean, stoppedWithoutRestore: boolean) => {
          this.isPipActive = active;
          if (active) { this.clearPlaybackInfo(); }
          if (!active) { this.restoreVideoSurface(); }
          this.danmakuConfigVersion += 1;
          if (stoppedWithoutRestore && this.viewDisappeared) {
            this.control.close();
            this.dispatchVideoSync('stop', true);
            this.videoLoadGeneration++;
            this.episodeEpoch++;
            this.invalidateQuality();
            this.stopEncoding();
            this.pipController.destroy().catch(() => {});
            this.releaseVideoPlayerResources();
            closeLocalPlaybackStream(this.request);
          }
        }
      }
    ).catch(() => {});
  }

  /** 按 IJK 原始流索引恢复音轨与字幕选择。 */
  private async inspectTracksAndApplyDefaults(
    targetUrl: string,
    req: HarmonyPlaybackRequest,
    gen: number
  ): Promise<void> {
    if (this.videoQueueIdx === this.videoQueue.length - 1 && this.videoQueue[this.videoQueueIdx]?.remainingSeasons) {
      this.appendNextSeason(gen).catch(() => {});
    }
    const version = req.remotePlaylistId === undefined ? req.editionOptions?.find((source: MpMediaServerSource) => source.id === req.mediaSourceId) : undefined;
    if (!req.partGroupId && req.itemId && req.server && (req.editionOptions?.length ?? 0) === 0) {
      const repo = MoviePilotRepository.shared();
      const owner = repo.settingsSessionGeneration();
      const targetItem = req.itemId;
      repo.fetchMediaServerDetail(targetItem, req.server).then((detail) => {
        if (!detail || owner !== repo.settingsSessionGeneration() || gen !== this.videoLoadGeneration ||
          this.viewDisappeared || this.activeVideoReq.itemId !== targetItem) { return; }
        const sources = (detail.mediaSources ?? []).filter((s: MpMediaServerSource) => s.id.length > 0);
        if (sources.length > 0) {
          this.activeVideoReq.editionOptions = sources;
          this.activeVideoReq.editionDetail = detail;
        }
      }).catch(() => {});
    }
    const player = this.enhancedPlayer;
    const audioList: HarmonyAudioTrackOption[] = [];
    const embeddedSubs: HarmonySubtitleOption[] = [];
    try {
      const descriptions = await RustCoreBridge.playbackTracks(targetUrl);
      if (gen !== this.videoLoadGeneration) {
        return;
      }
      for (let i = 0; i < descriptions.length; i++) {
        const desc = descriptions[i] as Record<string, Object>;
        const trackIdx = Number(desc['index'] ?? i);
        const type = String(desc['type'] ?? '');
        const hints = type === 'audio' ? version?.audioTracks : version?.subtitleTracks;
        const hint = hints?.find((track: MpMediaTrackOption) => !track.isExternal && track.index === trackIdx);
        const originalLanguage = String(desc['language'] ?? '').trim();
        const lang = originalLanguage && originalLanguage !== 'und' ? originalLanguage : hint?.language ?? '';
        let rawName = String(desc['track_name'] ?? '').trim() || hint?.label || '';
        if (hint?.isForced && !/forced|强制/i.test(rawName)) { rawName += ' · 强制'; }
        const codec = String(desc['codec_name'] ?? '').trim();

        if (type === 'audio') {
          const parts: string[] = [];
          if (rawName.length > 0) { parts.push(rawName); }
          if (lang.length > 0 && lang !== 'und') { parts.push(lang.toUpperCase()); }
          if (codec.length > 0) { parts.push(codec.replace('audio/', '').toUpperCase()); }
          audioList.push({
            trackIndex: trackIdx,
            label: parts.length > 0 ? parts.join(' · ') : `音轨 ${audioList.length + 1}`,
            language: lang,
            codec: codec
          });
        } else if (type === 'timedtext' || type === 'subtitle') {
          const parts: string[] = [];
          if (rawName.length > 0) { parts.push(rawName); }
          if (lang.length > 0 && lang !== 'und') { parts.push(lang); }
          embeddedSubs.push({
            id: `emb_${trackIdx}`,
            label: parts.length > 0 ? `${parts.join(' · ')} · 内封` : `内封字幕 ${embeddedSubs.length + 1}`,
            language: lang,
            format: codec,
            isExternal: false,
            trackIndex: trackIdx
          });
        }
      }
    } catch {
      // 部分直链流无多轨道描述，保持外挂字幕可用
    }

    if (gen !== this.videoLoadGeneration) {
      return;
    }

    const preference = await this.trackStore.current();
    if (gen !== this.videoLoadGeneration || this.viewDisappeared) { return; }
    this.audioTrackOptions = audioList;
    if (audioList.length > 0) {
      let chosenAudio = audioList[0];
      if (req.preferredAudioIndex !== undefined && req.preferredAudioIndex >= 0 && req.preferredAudioIndex < audioList.length) {
        chosenAudio = audioList[req.preferredAudioIndex];
      } else if (req.preferredAudioLang && req.preferredAudioLang.trim().length > 0) {
        const targetLang = req.preferredAudioLang.trim().toLowerCase();
        for (let i = 0; i < audioList.length; i++) {
          if (audioList[i].language.toLowerCase() === targetLang || audioList[i].label.toLowerCase().includes(targetLang)) {
            chosenAudio = audioList[i];
            break;
          }
        }
      }
      if (!req.manualAudio) { chosenAudio = preferredAudio(audioList, preference) ?? chosenAudio; }
      this.selectedAudioTrackIndex = chosenAudio.trackIndex;
      if (req.manualAudio && audioList.length === 1) { this.trackStore.audio(chosenAudio); }
      if (audioList.length > 1 && (req.manualAudio || preference.audio_language || chosenAudio.trackIndex !== audioList[0].trackIndex)) {
        try {
          player.selectTrack(chosenAudio.trackIndex);
          if (req.manualAudio) { this.trackStore.audio(chosenAudio); }
        } catch {
          // ignore
        }
      }
    }

    const externalSubs = req.remotePlaylistId === undefined && req.subtitles ? req.subtitles.slice() : [];
    externalSubs.forEach((sub: HarmonySubtitleOption) => {
      const hint = version?.subtitleTracks.find((track: MpMediaTrackOption) =>
        track.isExternal && !!track.subtitleId && sub.id.startsWith('ext_' + track.subtitleId + '_'));
      if (hint?.isForced && !/forced|强制/i.test(sub.label)) { sub.label += ' · 强制'; }
    });
    const mergedSubs: HarmonySubtitleOption[] = [];
    for (let i = 0; i < embeddedSubs.length; i++) {
      mergedSubs.push(embeddedSubs[i]);
    }
    for (let i = 0; i < externalSubs.length; i++) {
      mergedSubs.push(externalSubs[i]);
    }
    this.subtitleOptions = mergedSubs;

    if (!req.manualSubtitle && preference.subtitle_language) {
      const restored = preferredSubtitle(mergedSubs, preference);
      if (preference.subtitle_language === 'off' || restored || preference.subtitle_forced) {
        await this.selectSubtitleOption(restored ?? null);
        return;
      }
    }
    if (req.disableSubtitles === true || mergedSubs.length === 0) {
      if (req.manualSubtitle && req.disableSubtitles) { this.trackStore.subtitle(null); }
      await this.selectSubtitleOption(null);
      return;
    }

    // 播前选定的内封流优先于语言，避免同语言的强制字幕和全字幕被混淆。
    if (req.preferredEmbeddedSubIndex !== undefined) {
      const selected = embeddedSubs.find((opt: HarmonySubtitleOption) => opt.trackIndex === req.preferredEmbeddedSubIndex);
      if (selected) {
        await this.selectSubtitleOption(selected, req.manualSubtitle === true);
        return;
      }
    }
    // 1. 显式指定外挂字幕 URL
    if (req.preferredExternalSubUrl && req.preferredExternalSubUrl.trim().length > 0) {
      for (let i = 0; i < mergedSubs.length; i++) {
        if (mergedSubs[i].url === req.preferredExternalSubUrl) {
          await this.selectSubtitleOption(mergedSubs[i], req.manualSubtitle === true);
          return;
        }
      }
    }

    // 2. 显式指定字幕语言/名称
    if (req.preferredSubLang && req.preferredSubLang.trim().length > 0) {
      const targetSub = req.preferredSubLang.trim().toLowerCase();
      for (let i = 0; i < mergedSubs.length; i++) {
        if (
          mergedSubs[i].language.toLowerCase() === targetSub ||
          mergedSubs[i].label.toLowerCase().includes(targetSub)
        ) {
          await this.selectSubtitleOption(mergedSubs[i], req.manualSubtitle === true);
          return;
        }
      }
    }

    // 3. 偏好中文字幕时优先匹配中文轨道（优先外挂 SRT/ASS 文本轨道以确保 100% 渲染保真，其次内封轨道）
    if (PlaybackPreferencesStore.getPreferZhSub()) {
      for (let i = 0; i < mergedSubs.length; i++) {
        if (mergedSubs[i].isExternal && isChineseLanguageTrack(mergedSubs[i].language, mergedSubs[i].label)) {
          await this.selectSubtitleOption(mergedSubs[i]);
          return;
        }
      }
      for (let i = 0; i < mergedSubs.length; i++) {
        if (isChineseLanguageTrack(mergedSubs[i].language, mergedSubs[i].label)) {
          await this.selectSubtitleOption(mergedSubs[i]);
          return;
        }
      }
    }
  }

  /** 读取当前视频最精确的实时播放毫秒位置，确保慢速外挂字幕下载完瞬间与画面帧零偏差对齐。 */
  private resolveLiveVideoPositionMs(): number {
    return Math.max(0, this.positionMs);
  }

  /** 选取内封、本机或远程外挂字幕，迟到的读取不得替换已切换的轨道。 */
  private async selectSubtitleOption(opt: HarmonySubtitleOption | null, manual: boolean = false): Promise<void> {
    const subSeq = ++this.subtitleLoadSeq;
    if (manual) { this.activeVideoReq.manualSubtitle = false; }
    if (!opt || opt.id === this.secondSubId) { this.clearSecondSubtitle(); }
    const player = this.enhancedPlayer;
    if (this.activeEmbeddedSubTrackIndex >= 0) {
      try {
        player.deselectTrack(this.activeEmbeddedSubTrackIndex);
      } catch {
        // ignore
      }
      this.activeEmbeddedSubTrackIndex = -1;
    }
    if (subSeq !== this.subtitleLoadSeq) { return; }

    this.clearEmbeddedSubDelayTimer();
    this.activeSubtitleText = '';
    this.externalSubCues = [];

    if (!opt) {
      if (manual) { this.trackStore.subtitle(null); }
      this.isSubtitleLoading = false;
      this.selectedSubId = 'off';
      this.activeSubIsExternal = false;
      if (this.videoStartedSent) {
        this.dispatchVideoSync('track_change', !this.isPlaying);
      }
      return;
    }

    this.selectedSubId = opt.id;
    if (opt.isExternal && (opt.localText !== undefined || (opt.url ?? '').trim().length > 0)) {
      this.activeSubIsExternal = true;
      this.failedSubId = '';
      const cleanSubUrl = opt.url?.trim() ?? '';
      const cacheKey = opt.localText === undefined ? cleanSubUrl : opt.id;
      let parsedCues = this.externalSubCueCache.get(cacheKey);
      const targetId = opt.id;
      if (!parsedCues) {
        this.isSubtitleLoading = opt.localText === undefined;
        const gen = this.videoLoadGeneration;
        const raw = opt.localText ?? await MoviePilotRepository.shared().fetchSubtitleOrLyricsText(cleanSubUrl, false).catch(() => '');
        if (gen !== this.videoLoadGeneration || subSeq !== this.subtitleLoadSeq || this.selectedSubId !== targetId) {
          return;
        }
        parsedCues = parseSubtitleText(raw ?? '', opt.format ?? '');
        if (parsedCues.length > 0) { this.externalSubCueCache.set(cacheKey, parsedCues); }
      }
      this.isSubtitleLoading = false;
      if (parsedCues.length === 0) {
        this.clearSecondSubtitle();
        this.failedSubId = targetId;
        this.selectedSubId = 'off';
        this.activeSubIsExternal = false;
        this.activeSubtitleText = '';
        this.showTransientHud('xmark', '外挂字幕加载失败，可在字幕面板点击重试', 2400);
        return;
      }
      this.externalSubCues = parsedCues;
      if (manual) { this.trackStore.subtitle(opt); }
      const livePos = this.resolveLiveVideoPositionMs();
      this.positionMs = livePos;
      this.activeSubtitleText = findActiveSubtitleText(this.externalSubCues, livePos - this.subtitleOffsetMs);
    } else if (!opt.isExternal && opt.trackIndex !== undefined) {
      this.isSubtitleLoading = false;
      this.activeSubIsExternal = false;
      this.activeEmbeddedSubTrackIndex = opt.trackIndex;
      try {
        player.selectTrack(opt.trackIndex);
        if (manual) { this.trackStore.subtitle(opt); }
      } catch {
        // ignore
      }
    } else {
      this.isSubtitleLoading = false;
    }
    if (this.videoStartedSent) {
      this.dispatchVideoSync('track_change', !this.isPlaying);
    }
  }

  /** 第二字幕要求主字幕已启用，且有一条额外文本轨。 */
  private hasSecondSubtitles(): boolean {
    return this.selectedSubId !== 'off' && this.subtitleOptions.some((opt: HarmonySubtitleOption) =>
      opt.isExternal && opt.id !== this.selectedSubId);
  }

  /** 取消待加载的副字幕，防止回调覆盖新选择。 */
  private clearSecondSubtitle(): void {
    this.secondSubSeq++;
    this.secondSubId = '';
    this.secondSubText = '';
    this.secondSubCues = [];
  }

  /** 仅将独立的本地或远程文本轨叠加为第二字幕，内封轨仍由解码器独占。 */
  private async selectSecondSubtitle(option: HarmonySubtitleOption): Promise<void> {
    if (!option.isExternal || option.id === this.selectedSubId) { return; }
    this.clearSecondSubtitle();
    const generation = this.videoLoadGeneration;
    const sequence = this.secondSubSeq;
    this.secondSubId = option.id;
    const url = option.url?.trim() ?? '';
    const key = option.localText === undefined ? url : option.id;
    let cues = this.externalSubCueCache.get(key);
    if (!cues) {
      const payload = option.localText ?? (url ? await MoviePilotRepository.shared()
        .fetchSubtitleOrLyricsText(url, false).catch(() => '') : '');
      if (this.viewDisappeared || generation !== this.videoLoadGeneration || sequence !== this.secondSubSeq) { return; }
      cues = parseSubtitleText(payload ?? '', option.format ?? '');
      if (cues.length === 0) {
        this.clearSecondSubtitle();
        this.showTransientHud('xmark', '副字幕加载失败');
        return;
      }
      this.externalSubCueCache.set(key, cues);
    }
    this.secondSubCues = cues;
    this.secondSubText = findActiveSubtitleText(cues, this.positionMs - this.subtitleOffsetMs);
  }

  /** 清理内封字幕延时展示定时器。 */
  private clearEmbeddedSubDelayTimer(): void {
    if (this.embeddedSubDelayTimer !== -1) {
      clearTimeout(this.embeddedSubDelayTimer);
      this.embeddedSubDelayTimer = -1;
    }
  }

  /** 应用内封字幕文本并响应正值字幕延迟设置。 */
  private handleEmbeddedTimedText(text: string, gen: number): void {
    this.clearEmbeddedSubDelayTimer();
    const delayMs = this.subtitleOffsetMs > 0 ? Math.min(30000, Math.round(this.subtitleOffsetMs)) : 0;
    if (delayMs <= 0) {
      this.activeSubtitleText = text;
      return;
    }
    this.embeddedSubDelayTimer = setTimeout(() => {
      this.embeddedSubDelayTimer = -1;
      if (gen !== this.videoLoadGeneration || this.activeSubIsExternal || this.selectedSubId === 'off') {
        return;
      }
      this.activeSubtitleText = text;
    }, delayMs);
  }

  /** 正偏移延后字幕，支持外挂与内封字幕并即时刷新显示与提示。 */
  private adjustSubtitleOffset(delta: number): void {
    this.subtitleOffsetMs = delta === 0 ? 0 : Math.min(30000, Math.max(-30000, this.subtitleOffsetMs + delta));
    this.refreshTextTracks(this.positionMs);
    const secLabel = `${this.subtitleOffsetMs > 0 ? '+' : ''}${(this.subtitleOffsetMs / 1000).toFixed(1)}s`;
    this.showTransientHud('AI_subtitles', delta === 0 ? '字幕延迟已重置' : `字幕延迟 ${secLabel}`, 1400);
  }

  /** 用已确认的进度同步两条文本字幕。 */
  private refreshTextTracks(position: number): void {
    const time = position - this.subtitleOffsetMs;
    if (this.activeSubIsExternal && this.selectedSubId !== 'off') {
      this.activeSubtitleText = findActiveSubtitleText(this.externalSubCues, time);
    }
    if (this.secondSubId) { this.secondSubText = findActiveSubtitleText(this.secondSubCues, time); }
  }

  /** 手动选择音轨后记录语言和用途，切集不继承流索引。 */
  private async selectAudioTrack(opt: HarmonyAudioTrackOption): Promise<void> {
    this.selectedAudioTrackIndex = opt.trackIndex;
    this.enhancedPlayer.selectTrack(opt.trackIndex);
    this.activeVideoReq.manualAudio = false;
    this.trackStore.audio(opt);
    this.showTransientHud('waveform', '已切换音轨 · ' + opt.label);
    if (this.videoStartedSent) {
      this.dispatchVideoSync('track_change', !this.isPlaying);
    }
  }

  /** 同一条目切换版本，重新取流并检查用户与播放代际，失败时保留原播放。 */
  private async changeEdition(source: MpMediaServerSource): Promise<void> {
    const original = this.activeVideoReq;
    if (!original.itemId || original.partGroupId || !source.id || this.qualityBusy || this.isPipActive) { return; }
    this.showPlayerSheet = false;
    this.resetControlsAutoHideTimer();
    if (original.mediaSourceId === source.id && !this.videoLoadFailed) { return; }
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const generation = this.videoLoadGeneration;
    const epoch = ++this.episodeEpoch;
    this.showTransientHud('waveform', '正在获取所选版本');
    const stream = await repo.fetchVideoStreamInfo(original.itemId, original.server ?? '', source.id).catch(() => null);
    if (owner !== repo.settingsSessionGeneration() || epoch !== this.episodeEpoch ||
      generation !== this.videoLoadGeneration || this.viewDisappeared) { return; }
    if (!stream || !stream.contentUrl || (stream.mediaSourceId && source.id !== stream.mediaSourceId)) {
      this.showTransientHud('xmark', '所选版本不可用');
      return;
    }
    const request = buildPlaybackRequestFromStreamInfo(stream, original.title, original.subtitle, {
      queue: this.videoQueue, queueIndex: this.videoQueueIdx, overrideArtworkUrl: original.artworkUrl
    });
    request.editionProfile = editionSignature(source);
    request.sourceContainer = source.container;
    request.editionLabel = playbackEditionLabel(source);
    request.editionOptions = original.editionOptions;
    request.editionDetail = original.editionDetail;
    const sameCut = original.remotePlaylistId === undefined && this.durationMs > 0 && source.durationMs > 0 && Math.abs(source.durationMs - this.durationMs) <= 30000;
    const target = sameCut ? this.positionMs : undefined;
    const play = this.isPlaying || this.videoLoadFailed;
    this.dispatchVideoSync('stop', true);
    this.didFallbackToProxy = false;
    await this.initVideoPlayer(request, target, play);
  }

  /** 异步预加载下一季清单，切集、退出或切换账号时丢弃迟到结果。 */
  private async appendNextSeason(generation: number): Promise<void> {
    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const queue = this.videoQueue.slice();
    const additions = await continueSeason(queue);
    if (additions.length === 0 || generation !== this.videoLoadGeneration || this.viewDisappeared ||
      owner !== repo.settingsSessionGeneration() || queue.length !== this.videoQueue.length) { return; }
    this.videoQueue = queue.concat(additions);
    this.activeVideoReq.queue = this.videoQueue;
  }

  /** 切换到下一段或下一集，队列末尾不重复起播。 */
  private playNextVideoEpisode(): void {
    if (this.videoQueueIdx + 1 >= this.videoQueue.length) {
      return;
    }
    this.playVideoEpisodeAtIndex(this.videoQueueIdx + 1).catch(() => {});
  }

  /** 上一项始终切换队列条目，不根据当前进度改成重播本段。 */
  private playPreviousVideoEpisode(): void {
    if (this.videoQueueIdx <= 0) {
      return;
    }
    this.playVideoEpisodeAtIndex(this.videoQueueIdx - 1).catch(() => {});
  }

  /** 按队列读取目标段自己的清单，累计拖动可明确指定段内起点。 */
  private async playVideoEpisodeAtIndex(index: number, positionMs?: number): Promise<void> {
    if (index < 0 || index >= this.videoQueue.length) {
      return;
    }
    this.invalidateQuality();
    const episode = ++this.episodeEpoch;
    const generation = this.videoLoadGeneration;
    const ep = this.videoQueue[index];
    this.isBuffering = true;

    if ((ep.fdPath ?? '').trim().length > 0 || (ep.url ?? '').trim().length > 0) {
      const directReq: HarmonyPlaybackRequest = {
        url: ep.url ?? '',
        fdPath: ep.fdPath,
        headers: ep.headers,
        title: ep.title,
        subtitle: ep.subtitle ?? this.displaySubtitle,
        artworkUrl: ep.artworkUrl,
        isAudio: false,
        itemId: ep.itemId,
        server: ep.server,
        mediaSourceId: ep.mediaSourceId,
        resumePositionMs: ep.resumePositionMs,
        isSessionBound: this.activeVideoReq.isSessionBound,
        queue: this.videoQueue,
        queueIndex: index
      };
      this.dispatchVideoSync('stop', true);
      this.didFallbackToProxy = false;
      await this.initVideoPlayer(directReq);
      return;
    }

    const repo = MoviePilotRepository.shared();
    const owner = repo.settingsSessionGeneration();
    const current = (): boolean => episode === this.episodeEpoch && generation === this.videoLoadGeneration &&
      owner === repo.settingsSessionGeneration() && !this.viewDisappeared;
    const server = ep.server ?? this.activeVideoReq.server ?? '';
    const detail = ep.partGroupId || ep.mediaSourceId ? null :
      await repo.fetchMediaServerDetail(ep.itemId, server).catch(() => null);
    if (!current()) { return; }
    const sources = detail?.mediaSources ?? [];
    const profile = this.activeVideoReq.editionProfile ?? '';
    const version = sources[recommendedEdition(sources, profile, supportsHdr())];
    const sourceId = ep.mediaSourceId || version?.id || '';
    const stream = await repo.fetchVideoStreamInfo(ep.itemId, server, sourceId).catch(() => null);
    if (!current()) { return; }
    if (!stream || stream.contentUrl.length === 0 || (sourceId && stream.mediaSourceId && sourceId !== stream.mediaSourceId)) {
      this.isBuffering = false;
      this.showTransientHud('xmark', '无法获取该集播放流');
      return;
    }
    this.dispatchVideoSync('stop', true);
    this.didFallbackToProxy = false;
    const nextReq: HarmonyPlaybackRequest = {
      url: stream.contentUrl,
      activeRouteKind: stream.activeRouteKind,
      fallbackRoutes: stream.fallbackRoutes,
      proxyFallbackUrl: stream.proxyFallbackUrl,
      proxyFallbackHeaders: stream.proxyFallbackHeaders,
      headers: stream.headers,
      title: stream.title.length > 0 ? stream.title : ep.title,
      subtitle: ep.subtitle ?? this.activeVideoReq.subtitle,
      artworkUrl: stream.artworkUrl.length > 0 ? stream.artworkUrl : (ep.artworkUrl ?? ''),
      isAudio: false,
      itemId: stream.itemId,
      server: stream.server,
      serverType: stream.serverType,
      mediaSourceId: stream.mediaSourceId,
      playSessionId: stream.playSessionId,      playbackLease: stream.playbackLease,
      progressSyncMode: stream.progressSyncMode,
      resumePositionMs: stream.serverType === 'local' || stream.resumePositionMs > 0 ? stream.resumePositionMs : ep.resumePositionMs,
      sourceContainer: version?.container,
      // 某集暂缺该转换档位时仍可在下一集恢复，明确选版后以新选择为准。
      editionProfile: !ep.mediaSourceId && profile.startsWith('hls|') ? profile :
        (version ? editionSignature(version) : undefined),
      editionDetail: detail ?? undefined,
      editionLabel: version ? playbackEditionLabel(version) : undefined,
      probeDisc: !!stream.strmUrl,
      subtitles: mapExternalSubtitlesToOptions(stream.subtitles),
      chapters: stream.chapters ?? [],
      isSessionBound: true,
      queue: this.videoQueue,
      queueIndex: index,
      partGroupId: ep.partGroupId,
      initialPositionMsOverride: positionMs ?? (ep.partGroupId ? 0 : undefined),
      danmakuEnabled: stream.danmakuEnabled,
      seriesName: stream.seriesName,
      seasonNumber: stream.seasonNumber,
      episodeNumber: stream.episodeNumber,
      year: stream.year,
      tmdbId: stream.tmdbId,
      isoHint: isIsoTarget(stream.strmUrl),
      fileName: stream.fileName,
      fileSize: stream.fileSize
    };
    await this.initVideoPlayer(nextReq);
  }

  /** 同步播放器、画中画和播放进度的暂停状态。 */
  private setVideoPlaying(nextPlaying: boolean): void {
    if (nextPlaying && this.control.resume(() => this.setVideoPlaying(true))) { return; }
    if (!nextPlaying) { this.control.pause(); }
    this.isPlaying = nextPlaying;
    this.syncDanmakuClock(this.positionMs, nextPlaying);
    this.pipController.updatePlayState(nextPlaying);
    if (nextPlaying) {
      this.enhancedPlayer.play();
      this.startVideoProgressTimer();
      this.resetControlsAutoHideTimer();
    } else {
      this.enhancedPlayer.pause();
      this.startVideoProgressTimer();
      this.dispatchVideoSync('pause', true);
      this.clearControlsAutoHideTimer();
    }
  }

  /** 播放、暂停或从失败位置重试。 */
  private handleTogglePlay(): void {
    if (this.request.isAudio) {
      HarmonyAudioSession.shared().togglePlayPause();
      return;
    }
    if (!this.isPlaying && this.videoLoadFailed) {
      this.initVideoPlayer(this.activeVideoReq, this.positionMs).catch(() => {});
      return;
    }
    this.setVideoPlaying(!this.isPlaying);
  }

  /** 复用当前解码器跳转并同步字幕、弹幕和播放心跳，保留暂停状态。 */
  private seekVideoMs(targetMs: number): void {
    const clamped = this.durationMs > 0
      ? Math.min(this.durationMs, Math.max(0, Math.round(targetMs)))
      : Math.max(0, Math.round(targetMs));
    if (!this.enhancedPlayer.seekTo(clamped)) {
      this.showTransientHud('xmark', '当前媒体定位失败');
      return;
    }
    this.positionMs = clamped;
    if (this.durationMs > 0) {
      this.progress = Math.min(100, Math.max(0, (clamped / this.durationMs) * 100));
    }
    this.refreshTextTracks(clamped);
    this.checkUpNextTrigger();
    this.syncDanmakuClock(clamped, this.isPlaying);
    this.dispatchVideoSync('seek', !this.isPlaying, clamped);
  }

  /** 遥控器和双击共用相对跳转入口。 */
  private seekVideoRelativeMs(deltaMs: number): void {
    const target = this.positionMs + deltaMs;
    this.seekVideoMs(target);
    const sec = Math.round(Math.abs(deltaMs) / 1000);
    this.showTransientHud(
      deltaMs >= 0 ? 'goforward_10' : 'gobackward_10',
      deltaMs >= 0 ? `快进 ${sec} 秒` : `快退 ${sec} 秒`
    );
    this.resetControlsAutoHideTimer();
  }

  /** 将累计滑块映射回段内时间，跨段时重新取目标段播放流。 */
  private handleSliderChange(val: number, mode: SliderChangeMode): void {
    const timeline = this.multipartTimeline();
    this.previewPositionMs = -1;
    if (timeline) {
      if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
        this.previewTimeMs = Math.round(val / 100 * timeline.durationMs);
        const segment = timeline.target(this.previewTimeMs);
        this.previewPositionMs = segment.queueIndex === this.videoQueueIdx ? segment.positionMs : -2;
        this.isDraggingSlider = true;
        this.clearControlsAutoHideTimer();
        this.progress = val;
        return;
      }
      this.isDraggingSlider = false;
      const target = timeline.target(Math.round(val / 100 * timeline.durationMs));
      if (target.queueIndex === this.videoQueueIdx) { this.seekVideoMs(target.positionMs); }
      else { this.playVideoEpisodeAtIndex(target.queueIndex, target.positionMs).catch(() => {}); }
      this.resetControlsAutoHideTimer();
      return;
    }
    this.progress = val;
    if (this.durationMs > 0) {
      if (this.request.isAudio) { this.positionMs = Math.round((val / 100) * this.durationMs); }
    }
    if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
      if (!this.request.isAudio) {
        this.previewTimeMs = Math.round((val / 100) * this.durationMs);
        this.previewPositionMs = this.previewTimeMs;
      }
      this.isDraggingSlider = true;
      this.clearControlsAutoHideTimer();
      return;
    }
    this.isDraggingSlider = false;
    if (this.request.isAudio) {
      HarmonyAudioSession.shared().seekPercent(val);
    } else if (this.durationMs > 0) {
      const targetMs = Math.round((val / 100) * this.durationMs);
      this.seekVideoMs(targetMs);
      this.resetControlsAutoHideTimer();
    }
  }

  private applySpeedIndex(idx: number): void {
    const clamped = Math.max(0, Math.min(HARMONY_SPEED_VALUES.length - 1, idx));
    if (this.request.isAudio) {
      this.speedIndex = HarmonyAudioSession.shared().setSpeedIndex(clamped);
      return;
    }
    this.speedIndex = clamped;
    if (!this.isLongPressBoosting) {
      this.enhancedPlayer.setSpeed(HARMONY_SPEED_VALUES[clamped] ?? 1.0);
    }
    this.syncDanmakuClock(this.positionMs, this.isPlaying);
    this.showTransientHud('timer', `倍速：${HARMONY_SPEED_LABELS[clamped]}`);
    this.resetControlsAutoHideTimer();
  }

  private syncDanmakuClock(posMs?: number, playing?: boolean): void {
    if (this.request.isAudio || !this.activeVideoReq.danmakuEnabled) {
      return;
    }
    const rate = this.isLongPressBoosting ? 2.0 : (HARMONY_SPEED_VALUES[this.speedIndex] ?? 1.0);
    this.danmakuController.syncPlayerClock(
      posMs !== undefined ? posMs : this.positionMs,
      playing !== undefined ? playing : this.isPlaying,
      rate
    );
  }

  private rebuildDanmakuTimeline(): void {
    if (this.danmakuRawJson.length === 0) {
      this.danmakuTotalCount = 0;
      this.danmakuController.clearAll();
      this.danmakuConfigVersion += 1;
      return;
    }
    const prepared = RustCoreBridge.prepareDanmakuTimeline(
      this.danmakuRawJson,
      DanmakuPreferencesStore.toFilterOptions(this.danmakuShiftMs)
    );
    this.danmakuTotalCount = prepared.items.length;
    this.danmakuController.load(prepared.items, this.positionMs);
    this.syncDanmakuClock(this.positionMs, this.isPlaying);
    this.danmakuConfigVersion += 1;
  }

  private async loadDanmakuCommentsByEpisode(episodeId: number, gen: number, forceRefresh: boolean = false): Promise<void> {
    if (episodeId <= 0) {
      return;
    }
    try {
      const payload: MpDanmakuCommentsRaw = await MoviePilotRepository.shared().fetchDanmakuComments(episodeId, forceRefresh);
      if (gen !== this.videoLoadGeneration) {
        return;
      }
      this.danmakuRawJson = payload.rawJson;
      this.rebuildDanmakuTimeline();
    } catch {
      // 弹幕加载失败绝不阻断视频播放
    }
  }

  private async loadDanmakuForRequest(req: HarmonyPlaybackRequest, gen: number): Promise<void> {
    this.danmakuRawJson = '';
    this.danmakuEpisodeId = 0;
    this.danmakuAnimeId = undefined;
    this.danmakuAnimeTitle = '';
    this.danmakuEpisodeTitle = '';
    this.danmakuCandidates = [];
    this.danmakuFromBinding = false;
    this.danmakuShiftMs = 0;
    this.danmakuTotalCount = 0;
    this.danmakuController.clearAll();
    this.danmakuConfigVersion += 1;
    if (req.isAudio || !req.danmakuEnabled) {
      return;
    }
    try {
      const resp: MpDanmakuMatchResponse = await MoviePilotRepository.shared().matchDanmaku({
        itemId: req.itemId,
        server: req.server,
        title: req.title,
        seriesName: req.seriesName,
        seasonNumber: req.seasonNumber,
        episodeNumber: req.episodeNumber,
        year: req.year,
        tmdbId: req.tmdbId,
        fileName: req.fileName,
        fileSize: req.fileSize,
        durationMs: this.durationMs > 1000 ? this.durationMs : undefined
      });
      if (gen !== this.videoLoadGeneration) {
        return;
      }
      this.danmakuFromBinding = resp.fromBinding;
      this.danmakuCandidates = resp.candidates;
      this.danmakuShiftMs = resp.shiftMs;
      if (resp.matched && resp.episode && resp.episode.episodeId > 0) {
        this.danmakuEpisodeId = resp.episode.episodeId;
        this.danmakuAnimeId = resp.episode.animeId;
        this.danmakuAnimeTitle = resp.episode.animeTitle;
        this.danmakuEpisodeTitle = resp.episode.episodeTitle;
        await this.loadDanmakuCommentsByEpisode(resp.episode.episodeId, gen, false);
      }
    } catch {
      // ignore danmaku network error
    }
  }

  private openDanmakuManualMatch(): void {
    const rawHint = (this.activeVideoReq.seriesName ?? '').trim() ||
      (this.activeVideoReq.title ?? '').trim() ||
      (this.activeVideoReq.fileName ?? '').trim();
    this.danmakuSearchQuery = RustCoreBridge.normalizeDanmakuTitle(rawHint);
    this.danmakuSearchError = '';
    this.danmakuActiveBangumi = null;
    this.danmakuSearchResults = [];
    this.openSheet('danmakuMatch');
    if (this.danmakuCandidates.length === 0 && this.danmakuSearchQuery.length > 0) {
      this.triggerDanmakuSearch();
    }
  }

  private triggerDanmakuSearch(): void {
    const kw = this.danmakuSearchQuery.trim();
    if (!kw || this.danmakuSearchLoading) {
      return;
    }
    this.danmakuSearchLoading = true;
    this.danmakuSearchError = '';
    this.danmakuActiveBangumi = null;
    MoviePilotRepository.shared().searchDanmaku(kw).then((items: MpDanmakuAnimeSearchItem[]) => {
      this.danmakuSearchResults = items;
      if (items.length === 0) {
        this.danmakuSearchError = '未搜索到匹配作品，请尝试简化关键词';
      }
      this.danmakuSearchLoading = false;
    }).catch((err: Error) => {
      this.danmakuSearchError = err.message || '搜索弹幕失败';
      this.danmakuSearchLoading = false;
    });
  }

  private selectDanmakuCandidate(cand: MpDanmakuEpisodeCandidate): void {
    const gen = this.videoLoadGeneration;
    this.danmakuEpisodeId = cand.episodeId;
    this.danmakuAnimeId = cand.animeId;
    this.danmakuAnimeTitle = cand.animeTitle;
    this.danmakuEpisodeTitle = cand.episodeTitle;
    this.danmakuShiftMs = cand.shiftMs;
    this.showPlayerSheet = false;
    this.showTransientHud('checkmark', `已切换弹幕：${cand.animeTitle}`);
    MoviePilotRepository.shared().saveDanmakuBinding({
      server: this.activeVideoReq.server,
      itemId: this.activeVideoReq.itemId,
      tmdbId: this.activeVideoReq.tmdbId,
      seasonNumber: this.activeVideoReq.seasonNumber,
      episodeNumber: this.activeVideoReq.episodeNumber,
      episodeId: cand.episodeId,
      animeId: cand.animeId,
      animeTitle: cand.animeTitle,
      episodeTitle: cand.episodeTitle,
      shiftMs: cand.shiftMs
    }).then(() => {
      this.danmakuFromBinding = true;
    }).catch(() => {});
    this.loadDanmakuCommentsByEpisode(cand.episodeId, gen, false).catch(() => {});
  }

  private danmakuMatchedSummaryText(): string {
    if (this.danmakuAnimeTitle.length > 0 && this.danmakuEpisodeTitle.length > 0) {
      return `${this.danmakuAnimeTitle} · ${this.danmakuEpisodeTitle}`;
    }
    if (this.danmakuAnimeTitle.length > 0) {
      return this.danmakuAnimeTitle;
    }
    return '暂未自动匹配到弹幕分集';
  }

  /** 每次关闭都失效旧的定时任务和仍在等待系统回执的采样。 */
  private clearPlaybackInfo(): void {
    this.infoGeneration += 1;
    if (this.infoTimeout !== -1) { clearTimeout(this.infoTimeout); this.infoTimeout = -1; }
    if (this.infoPoll !== -1) { clearTimeout(this.infoPoll); this.infoPoll = -1; }
    this.infoMode = '';
    this.infoSample = new PlaybackInformation();
  }

  /** 收到实际播放回调后才启动一次，暂停与恢复不会重新弹出。 */
  private schedulePlaybackSplash(): void {
    if (this.infoSplashStarted || this.viewDisappeared || this.request.isAudio) { return; }
    this.infoSplashStarted = true;
    if (!new PlaybackInfoOptions(this.infoSettings).splashEnabled() || this.infoMode !== '') { return; }
    const generation = this.infoGeneration;
    this.infoTimeout = setTimeout(() => {
      if (generation !== this.infoGeneration || this.showPlayerSheet) { return; }
      this.presentPlaybackInfo(true);
    }, 1000);
  }

  /** 主动打开后收起抽屉，超时关闭和手动关闭共用清理路径。 */
  private presentPlaybackInfo(splash: boolean): void {
    const options = new PlaybackInfoOptions(this.infoSettings);
    if (this.viewDisappeared || this.isPipActive || this.videoLoadFailed || this.isLocked ||
      (splash ? !options.splashEnabled() : !options.enabled('menu'))) { return; }
    this.clearPlaybackInfo();
    if (!splash) { this.showPlayerSheet = false; this.clearControlsAutoHideTimer(); }
    this.infoMode = splash ? 'splash' : 'panel';
    const generation = this.infoGeneration;
    this.samplePlaybackInfo(generation);
    const seconds = Number(options.value(splash ? 'seconds' : 'autoHide'));
    if (seconds > 0) {
      this.infoTimeout = setTimeout(() => {
        if (generation !== this.infoGeneration) { return; }
        this.clearPlaybackInfo();
        if (!splash) { this.resetControlsAutoHideTimer(); }
      }, seconds * 1000);
    }
  }

  /** 非阻塞读取热状态、屏幕能力与本地堆占用，按设备能力独立回退。 */
  private appendDeviceInfo(sample: PlaybackInformation): void {
    try {
      const names: string[] = ['凉爽', '正常', '温热', '较热', '过热', '警告', '紧急', '危险'];
      sample.add('system', '热状态', names[thermal.getLevel()] ?? '');
    } catch { /* 无热状态。 */ }
    try {
      const hdr = supportsHdr();
      if (hdr !== undefined) { sample.add('system', '屏幕 HDR', hdr ? '支持' : '标准动态范围'); }
      sample.measure('system', '屏幕刷新率', display.getDefaultDisplaySync().refreshRate, 'Hz');
      sample.add('system', '首选音频输出', audioOutputKind());
    } catch { /* 无显示能力信息。 */ }
    try {
      sample.measure('system', '原生堆占用', Number(hidebug.getNativeHeapAllocatedSize()) / 1048576, 'MiB');
    } catch { /* 无进程统计。 */ }
  }

  /** 等上一轮结束再安排下一轮，切源、退出或关闭后丢弃迟到的轨道信息。 */
  private async samplePlaybackInfo(generation: number): Promise<void> {
    if (generation !== this.infoGeneration || !this.infoMode) { return; }
    const sample = new PlaybackInformation();
    sample.resolution(this.videoW, this.videoH);
    sample.add('video', '解码器', 'IJK');
    if (this.decodeStrategy) { sample.add('video', '解码策略', this.decodeStrategy); }
    if (this.recoveryStage) { sample.add('realtime', '起播', this.recoveryStage); }
    this.enhancedPlayer.samplePlaybackInfo(sample);
    if (this.infoMode === 'panel') {
      const speed = this.isLongPressBoosting ? 2 : HARMONY_SPEED_VALUES[this.speedIndex];
      if (speed > 0) { sample.add('realtime', '播放速度', speed.toString() + '×'); }
      sample.measure('bluray', '章节', this.videoChapters().length, '个', 0);
      sample.measure('bluray', '音轨', this.audioTrackOptions.length, '条', 0);
      sample.measure('bluray', '字幕', this.subtitleOptions.length, '条', 0);
      if (!this.transcodeSession) { sample.add('video', '当前版本', this.activeVideoReq.editionLabel ?? ''); }
      if (!this.transcodeSession) { sample.add('file', '文件名', this.activeVideoReq.fileName ?? ''); }
      if (new PlaybackInfoOptions(this.infoSettings).enabled('system')) { this.appendDeviceInfo(sample); }
    }
    this.infoSample = sample;
    this.infoPoll = setTimeout(() => { this.samplePlaybackInfo(generation); }, 1000);
  }

  /** 打开播放器选项抽屉，撤掉尚未结束的开播提示。 */
  private openSheet(kind: PlayerSheetKind): void {
    this.clearPlaybackInfo();
    this.activeSheetKind = kind;
    this.showPlayerSheet = true;
    this.clearControlsAutoHideTimer();
  }

  private openSystemCastOrBluetoothSettings(targetUri: string, fallbackHint: string): void {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      this.showTransientHud('waveform', fallbackHint, 2400);
      return;
    }
    const abilityCtx = ctx as common.UIAbilityContext;
    const want: Want = {
      bundleName: 'com.huawei.hmos.settings',
      abilityName: 'com.huawei.hmos.settings.MainAbility',
      uri: targetUri
    };
    abilityCtx.startAbility(want).catch(() => {
      this.showTransientHud('waveform', fallbackHint, 2600);
    });
  }

  private handleVideoDoubleTap(ev: GestureEvent): void {
    if (this.request.isAudio || this.isLocked) {
      return;
    }
    const areaW = this.effectiveAreaWidth();
    let tapX = this.lastTapLocalX >= 0 ? this.lastTapLocalX : (areaW * 0.5);
    if (ev.fingerList && ev.fingerList.length > 0 && ev.fingerList[0]) {
      tapX = ev.fingerList[0].localX;
    }
    if (tapX < areaW * 0.35) {
      this.seekVideoRelativeMs(-10000);
    } else if (tapX > areaW * 0.65) {
      this.seekVideoRelativeMs(10000);
    } else {
      const next = !this.isPlaying;
      this.setVideoPlaying(next);
      this.showTransientHud(next ? 'play_fill' : 'pause_fill', next ? '继续播放' : '已暂停');
    }
  }

  private handleLongPressStart(): void {
    if (this.request.isAudio || this.isLocked || !this.isPlaying) {
      return;
    }
    this.savedSpeedBeforeBoost = this.speedIndex;
    this.isLongPressBoosting = true;
    this.enhancedPlayer.setSpeed(2.0);
    this.syncDanmakuClock(this.positionMs, this.isPlaying);
    this.triggerSubtleHaptic();
  }

  private handleLongPressEnd(): void {
    if (!this.isLongPressBoosting) {
      return;
    }
    this.isLongPressBoosting = false;
    this.enhancedPlayer.setSpeed(HARMONY_SPEED_VALUES[this.savedSpeedBeforeBoost] ?? 1.0);
    this.syncDanmakuClock(this.positionMs, this.isPlaying);
    this.triggerSubtleHaptic();
  }

  /** 记录手势初始位置，等待判定拖动方向。 */
  private handlePanStart(ev: GestureEvent): void {
    if (this.request.isAudio || this.isLocked) {
      return;
    }
    this.panMode = 'undecided';
    this.scrubStartMs = this.positionMs;
    this.scrubTargetMs = this.positionMs;
    this.brightnessStart = this.gestureBrightness;
    this.volumeStart = this.gestureVolume;
    if (ev.fingerList && ev.fingerList.length > 0 && ev.fingerList[0]) {
      this.lastTapLocalX = ev.fingerList[0].localX;
    }
  }

  /** 拖动仅改变预览目标，亮度和音量手势继续实时生效。 */
  private handlePanUpdate(ev: GestureEvent): void {
    if (this.request.isAudio || this.isLocked) {
      return;
    }
    const areaW = this.effectiveAreaWidth();
    const areaH = this.effectiveAreaHeight();

    if (this.panMode === 'undecided') {
      if (Math.abs(ev.offsetX) < 6 && Math.abs(ev.offsetY) < 6) {
        return;
      }
      if (Math.abs(ev.offsetX) >= Math.abs(ev.offsetY)) {
        this.panMode = 'scrub';
      } else {
        const startX = (ev.fingerList && ev.fingerList.length > 0 && ev.fingerList[0])
          ? ev.fingerList[0].localX - ev.offsetX
          : this.lastTapLocalX;
        this.panMode = startX < areaW * 0.5 ? 'brightness' : 'volume';
      }
    }

    if (this.panMode === 'scrub') {
      if (this.durationMs <= 0) {
        return;
      }
      const maxSpanMs = Math.min(this.durationMs, 180000);
      const deltaMs = (ev.offsetX / Math.max(180, areaW)) * maxSpanMs;
      this.scrubTargetMs = Math.min(this.durationMs, Math.max(0, Math.round(this.scrubStartMs + deltaMs)));
      this.previewPositionMs = this.scrubTargetMs;
      this.previewTimeMs = this.scrubTargetMs;
      this.progress = Math.min(100, Math.max(0, (this.scrubTargetMs / this.durationMs) * 100));
    } else if (this.panMode === 'brightness') {
      const delta = -ev.offsetY / Math.max(160, areaH * 0.72);
      const nextB = Math.min(1.0, Math.max(0.05, this.brightnessStart + delta));
      this.gestureBrightness = nextB;
      this.applyWindowBrightness(nextB);
      this.showTransientHud('sun_max_fill', `亮度 ${Math.round(nextB * 100)}%`, 0);
    } else if (this.panMode === 'volume') {
      const delta = -ev.offsetY / Math.max(160, areaH * 0.72);
      const nextV = Math.min(1.0, Math.max(0.0, this.volumeStart + delta));
      this.gestureVolume = nextV;
      this.enhancedPlayer.setVolume(nextV);
      this.showTransientHud(
        nextV <= 0.01 ? 'speaker_slash_fill' : 'speaker_wave_2_fill',
        `音量 ${Math.round(nextV * 100)}%`,
        0
      );
    }
  }

  /** 中途取消拖动时还原进度展示，只有松手才向内核提交跳转。 */
  private handlePanEnd(cancelled: boolean = false): void {
    this.previewPositionMs = -1;
    if (this.panMode === 'scrub' && this.durationMs > 0) {
      if (!cancelled) { this.seekVideoMs(this.scrubTargetMs); }
      else { this.progress = 100 * this.positionMs / this.durationMs; }
    }
    this.panMode = 'undecided';
    this.hideHudSoon(550);
    this.resetControlsAutoHideTimer();
  }

  private hudSymbolResource(): Resource {
    if (this.hudSymbolName === 'goforward_10') { return $r('sys.symbol.goforward_10'); }
    if (this.hudSymbolName === 'gobackward_10') { return $r('sys.symbol.gobackward_10'); }
    if (this.hudSymbolName === 'pause_fill') { return $r('sys.symbol.pause_fill'); }
    if (this.hudSymbolName === 'sun_max_fill') { return $r('sys.symbol.sun_max_fill'); }
    if (this.hudSymbolName === 'speaker_wave_2_fill') { return $r('sys.symbol.speaker_wave_2_fill'); }
    if (this.hudSymbolName === 'speaker_slash_fill') { return $r('sys.symbol.speaker_slash_fill'); }
    if (this.hudSymbolName === 'lock_fill') { return $r('sys.symbol.lock_fill'); }
    if (this.hudSymbolName === 'lock_open_fill') { return $r('sys.symbol.lock_open_fill'); }
    if (this.hudSymbolName === 'aspect_ratio') { return $r('sys.symbol.aspect_ratio'); }
    if (this.hudSymbolName === 'timer') { return $r('sys.symbol.timer'); }
    if (this.hudSymbolName === 'waveform') { return $r('sys.symbol.waveform'); }
    if (this.hudSymbolName === 'xmark') { return $r('sys.symbol.xmark'); }
    return $r('sys.symbol.play_fill');
  }

  private repeatModeSymbol(): Resource {
    if (this.audioRepeatMode === 'one') {
      return $r('sys.symbol.repeat_1');
    }
    if (this.audioRepeatMode === 'shuffle') {
      return $r('sys.symbol.shuffle');
    }
    return $r('sys.symbol.repeat');
  }

  private repeatModeLabel(): string {
    if (this.audioRepeatMode === 'one') {
      return '单曲循环';
    }
    if (this.audioRepeatMode === 'all') {
      return '列表循环';
    }
    if (this.audioRepeatMode === 'shuffle') {
      return '随机播放';
    }
    return '顺序播放';
  }

  /** 当前段对应的累计展示时间轴，未知时长保持段内显示。 */
  private multipartTimeline(): MultipartPlaybackTimeline | null {
    return this.request.isAudio || this.activeVideoReq.remotePlaylistId !== undefined ? null : MultipartPlaybackTimeline.from(this.activeVideoReq, this.durationMs);
  }

  /** 播放控件使用累计已播时间，播放心跳继续使用 positionMs。 */
  private displayPositionMs(): number {
    return this.positionMs + (this.multipartTimeline()?.offsetMs ?? 0);
  }

  /** 累计总时长或剩余时长，不影响段内续播点。 */
  private formatRightDurationLabel(): string {
    const duration = this.multipartTimeline()?.durationMs ?? this.durationMs;
    if (duration <= 0) {
      return '00:00';
    }
    if (this.showRemainingTime) {
      const rem = Math.max(0, duration - this.displayPositionMs());
      return `-${formatMediaDurationMs(rem)}`;
    }
    return formatMediaDurationMs(duration);
  }

  @Builder
  private musicArtworkCard(sizeVp: number, radiusVp: number) {
    Stack({ alignContent: Alignment.Center }) {
      if (this.displayArtworkUrl.length > 0) {
        MpRemoteImage({
          src: this.displayArtworkUrl,
          imgWidth: sizeVp,
          imgHeight: sizeVp,
          imgRadius: radiusVp,
          placeholderColor: '#22FFFFFF'
        })
      } else if (this.localCoverPixelMap) {
        Image(this.localCoverPixelMap)
          .width(sizeVp)
          .height(sizeVp)
          .objectFit(ImageFit.Cover)
          .borderRadius(radiusVp)
          .clip(true)
      } else {
        SymbolGlyph($r('sys.symbol.music'))
          .fontSize(Math.max(12, Math.round(sizeVp * 0.34)))
          .fontColor([this.accentHex])
      }
    }
    .width(sizeVp)
    .height(sizeVp)
    .borderRadius(radiusVp)
    .backgroundColor('#22FFFFFF')
    .clip(true)
    .shadow({ radius: 28, color: '#55000000', offsetX: 0, offsetY: 12 })
  }

  @Builder
  private musicLyricsList(listHeight: Length) {
    if (this.lyricCues.length === 0 && this.plainLyricsLines.length === 0) {
      Column({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.lyrics_square'))
          .fontSize(34)
          .fontColor(['#66FFFFFF'])
        Text('当前曲目暂未附带歌词')
          .fontSize(14)
          .fontColor('#99FFFFFF')
      }
      .width('100%')
      .height(listHeight)
      .justifyContent(FlexAlign.Center)
    } else if (this.lyricCues.length > 0) {
      List({ space: 14, scroller: this.lyricsScroller }) {
        ForEach(this.lyricCues, (cue: LyricLineCue, idx: number) => {
          ListItem() {
            Text(cue.text)
              .width('100%')
              .fontSize(idx === this.activeLyricIdx ? 18 : 15)
              .fontWeight(idx === this.activeLyricIdx ? FontWeight.Bold : FontWeight.Regular)
              .fontColor(idx === this.activeLyricIdx ? Color.White : '#80FFFFFF')
              .textAlign(TextAlign.Center)
              .lineHeight(idx === this.activeLyricIdx ? 25 : 21)
              .padding({ left: 20, right: 20, top: 4, bottom: 4 })
              .onClick(() => {
                HarmonyAudioSession.shared().seekMs(cue.timeMs);
              })
          }
        }, (cue: LyricLineCue, idx: number) => `lyric_${idx}_${cue.timeMs}`)
      }
      .width('100%')
      .height(listHeight)
      .scrollBar(BarState.Off)
    } else {
      List({ space: 12 }) {
        ListItem() {
          Text('内嵌歌词（纯文本，无时间轴）')
            .width('100%')
            .fontSize(12)
            .fontColor('#80FFFFFF')
            .textAlign(TextAlign.Center)
            .padding({ top: 4, bottom: 6 })
        }
        ForEach(this.plainLyricsLines, (line: string, idx: number) => {
          ListItem() {
            Text(line)
              .width('100%')
              .fontSize(16)
              .fontColor('#E0FFFFFF')
              .textAlign(TextAlign.Center)
              .lineHeight(23)
              .padding({ left: 20, right: 20, top: 2, bottom: 2 })
          }
        }, (line: string, idx: number) => `plain_lyric_${idx}_${line.length}`)
      }
      .width('100%')
      .height(listHeight)
      .scrollBar(BarState.Off)
    }
  }

  @Builder
  private fullMusicStageBuilder() {
    Stack({ alignContent: Alignment.Center }) {
      // 高斯模糊封面沉浸底图
      if (this.displayArtworkUrl.length > 0) {
        Stack() {
          MpRemoteImage({
            src: this.displayArtworkUrl,
            imgWidth: '100%',
            imgHeight: '100%',
            imgRadius: 0,
            placeholderColor: '#101829'
          })
        }
        .width('100%')
        .height('100%')
        .blur(54)
        .opacity(0.45)
        .expandSafeArea(
          [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
          [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END]
        )
      } else if (this.localCoverPixelMap) {
        Image(this.localCoverPixelMap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .blur(54)
          .opacity(0.45)
          .expandSafeArea(
            [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
            [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END]
          )
      }
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 165,
          colors: [['#CC0F172A', 0], ['#D9172542', 0.52], ['#F2080B12', 1]]
        })
        .expandSafeArea(
          [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
          [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END]
        )

      Column() {
        // 顶栏：收起、曲名与歌手、歌词切换、队列面板
        Row({ space: 10 }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(22)
              .fontColor([this.television && this.tvFocusedControl === 'music_back' ? '#0A0C12' : Color.White])
          }
          .width(44)
          .height(44)
          .borderRadius(22)
          .backgroundColor(this.television && this.tvFocusedControl === 'music_back' ? Color.White : '#33FFFFFF')
          .border({
            width: this.television && this.tvFocusedControl === 'music_back' ? 2.5 : 0,
            color: Color.White
          })
          .scale({
            x: this.television && this.tvFocusedControl === 'music_back' ? 1.06 : 1.0,
            y: this.television && this.tvFocusedControl === 'music_back' ? 1.06 : 1.0
          })
          .animation({ duration: 150, curve: Curve.EaseOut })
          .focusable(this.television)
          .onFocus(() => { this.tvFocusedControl = 'music_back'; })
          .onBlur(() => { if (this.tvFocusedControl === 'music_back') { this.tvFocusedControl = ''; } })
          .onKeyEvent((e: KeyEvent) => {
            if (this.television && this.isTvConfirmKey(e)) { e.stopPropagation(); this.onMinimizeToMiniBar(); }
          })
          .accessibilityText('收起至迷你音乐条')
          .onClick(() => this.onMinimizeToMiniBar())

          Column({ space: 2 }) {
            Text(this.displayTitle)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.displaySubtitle.length > 0) {
              Text(this.displaySubtitle)
                .fontSize(12)
                .fontColor('#B3FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)

          Row({ space: 8 }) {
            Stack() {
              SymbolGlyph($r('sys.symbol.lyrics_square'))
                .fontSize(20)
                .fontColor([
                  this.television && this.tvFocusedControl === 'music_lyrics'
                    ? '#0A0C12'
                    : (this.showLyricsStage ? this.accentHex : Color.White)
                ])
            }
            .width(44)
            .height(44)
            .borderRadius(22)
            .backgroundColor(
              this.television && this.tvFocusedControl === 'music_lyrics'
                ? Color.White
                : (this.showLyricsStage ? '#33317AF7' : '#33FFFFFF')
            )
            .border({
              width: this.television && this.tvFocusedControl === 'music_lyrics' ? 2.5 : 0,
              color: Color.White
            })
            .scale({
              x: this.television && this.tvFocusedControl === 'music_lyrics' ? 1.06 : 1.0,
              y: this.television && this.tvFocusedControl === 'music_lyrics' ? 1.06 : 1.0
            })
            .animation({ duration: 150, curve: Curve.EaseOut })
            .focusable(this.television)
            .onFocus(() => { this.tvFocusedControl = 'music_lyrics'; })
            .onBlur(() => { if (this.tvFocusedControl === 'music_lyrics') { this.tvFocusedControl = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) {
                e.stopPropagation();
                this.showLyricsStage = !this.showLyricsStage;
                if (this.showLyricsStage && this.activeLyricIdx >= 0) {
                  setTimeout(() => {
                    try { this.lyricsScroller.scrollToIndex(Math.max(0, this.activeLyricIdx - 2), false); } catch { /* ignore */ }
                  }, 60);
                }
              }
            })
            .accessibilityText(this.showLyricsStage ? '切换至专辑封面视图' : '切换至同步歌词视图')
            .onClick(() => {
              this.showLyricsStage = !this.showLyricsStage;
              if (this.showLyricsStage && this.activeLyricIdx >= 0) {
                setTimeout(() => {
                  try {
                    this.lyricsScroller.scrollToIndex(Math.max(0, this.activeLyricIdx - 2), false);
                  } catch {
                    // ignore
                  }
                }, 60);
              }
            })

            Stack() {
              Stack() {
                SymbolGlyph($r('sys.symbol.TV_tv'))
                  .fontSize(18)
                  .fontColor([this.television && this.tvFocusedControl === 'music_cast' ? '#0A0C12' : Color.White])
              }
              .width('100%')
              .height('100%')
              .backgroundColor(this.television && this.tvFocusedControl === 'music_cast' ? Color.White : Color.Transparent)
            }
            .width(44)
            .height(44)
            .borderRadius(22)
            .clip(true)
            .border({
              width: this.television && this.tvFocusedControl === 'music_cast' ? 2.5 : 0,
              color: Color.White
            })
            .scale({
              x: this.television && this.tvFocusedControl === 'music_cast' ? 1.06 : 1.0,
              y: this.television && this.tvFocusedControl === 'music_cast' ? 1.06 : 1.0
            })
            .animation({ duration: 150, curve: Curve.EaseOut })
            .attributeModifier(new HarmonySurfaceModifier(true, 'pill', 22, this.accentHex, true, this.dynamicLight))
            .focusable(this.television)
            .onFocus(() => { this.tvFocusedControl = 'music_cast'; })
            .onBlur(() => { if (this.tvFocusedControl === 'music_cast') { this.tvFocusedControl = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) { e.stopPropagation(); this.openSheet('cast'); }
            })
            .accessibilityText('投屏与音频流转')
            .onClick(() => this.openSheet('cast'))

            Stack() {
              Stack() {
                SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
                  .fontSize(20)
                  .fontColor([this.television && this.tvFocusedControl === 'music_more' ? '#0A0C12' : Color.White])
              }
              .width('100%')
              .height('100%')
              .backgroundColor(this.television && this.tvFocusedControl === 'music_more' ? Color.White : Color.Transparent)
            }
            .width(44)
            .height(44)
            .borderRadius(22)
            .clip(true)
            .border({
              width: this.television && this.tvFocusedControl === 'music_more' ? 2.5 : 0,
              color: Color.White
            })
            .scale({
              x: this.television && this.tvFocusedControl === 'music_more' ? 1.06 : 1.0,
              y: this.television && this.tvFocusedControl === 'music_more' ? 1.06 : 1.0
            })
            .animation({ duration: 150, curve: Curve.EaseOut })
            .attributeModifier(new HarmonySurfaceModifier(true, 'pill', 22, this.accentHex, true, this.dynamicLight))
            .focusable(this.television)
            .onFocus(() => { this.tvFocusedControl = 'music_more'; })
            .onBlur(() => { if (this.tvFocusedControl === 'music_more') { this.tvFocusedControl = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) { e.stopPropagation(); this.openSheet('speed'); }
            })
            .accessibilityText('更多音乐选项')
            .bindMenu(this.musicOptionsMenuBuilder())
          }
        }
        .width('100%')
        .padding({
          left: (this.television ? 48 : 16) + this.safeLeftVp,
          right: (this.television ? 48 : 16) + this.safeRightVp,
          top: this.television ? Math.max(28, this.safeTopVp + 20) : Math.max(12, this.safeTopVp + 6),
          bottom: 8
        })

        // 主舞台：折叠屏悬停上下分屏 / 平板与展开横屏双栏 / 矮横屏紧凑双栏 / 竖屏封面或歌词舞台
        if (this.isHoverSplit()) {
          Column({ space: 0 }) {
            Column({ space: 10 }) {
              Text('悬停模式')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#CCFFFFFF')
                .padding({ left: 10, right: 10, top: 3, bottom: 3 })
                .borderRadius(10)
                .backgroundColor('#33317AF7')
              this.musicArtworkCard(Math.max(108, Math.min(188, Math.round(this.hoverUpperHeightVp() * 0.56))), 20)
              Text(this.displayTitle)
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ left: 24, right: 24 })
              if (this.displaySubtitle.length > 0) {
                Text(this.displaySubtitle)
                  .fontSize(12)
                  .fontColor('#B8FFFFFF')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .padding({ left: 24, right: 24 })
              }
            }
            .width('100%')
            .height(Math.max(120, this.hoverUpperHeightVp() - Math.max(54, this.safeTopVp + 46)))
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)

            // 物理折痕安全留白区
            Blank().height(this.hoverCreaseGapVp())

            Column() {
              this.musicLyricsList('100%')
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ left: 16 + this.safeLeftVp, right: 16 + this.safeRightVp, top: 6, bottom: 6 })
          }
          .width('100%')
          .layoutWeight(1)
        } else if (this.isWideMusicStage()) {
          Row({ space: 28 }) {
            Column({ space: 14 }) {
              this.musicArtworkCard(this.wideMusicArtworkSizeVp(), 28)
              Text(this.displayTitle)
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
                .maxLines(2)
                .textAlign(TextAlign.Center)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ left: 16, right: 16 })
              if (this.displaySubtitle.length > 0) {
                Text(this.displaySubtitle)
                  .fontSize(14)
                  .fontColor('#B8FFFFFF')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .padding({ left: 16, right: 16 })
              }
            }
            .width('44%')
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)

            Column() {
              this.musicLyricsList('100%')
            }
            .layoutWeight(1)
            .height('100%')
            .padding({ top: 12, bottom: 12 })
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 28 + this.safeLeftVp, right: 28 + this.safeRightVp })
        } else if (this.isShortLandscape()) {
          Row({ space: 20 }) {
            Column({ space: 10 }) {
              this.musicArtworkCard(112, 22)
              Text(this.displayTitle)
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.displaySubtitle)
                .fontSize(12)
                .fontColor('#B3FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('42%')
            .justifyContent(FlexAlign.Center)

            Column() {
              this.musicLyricsList('100%')
            }
            .layoutWeight(1)
            .height('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 20 + this.safeLeftVp, right: 20 + this.safeRightVp })
        } else if (this.showLyricsStage) {
          Column() {
            this.musicLyricsList('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ top: 8, bottom: 8 })
        } else {
          Column({ space: 18 }) {
            this.musicArtworkCard(Math.min(268, Math.max(180, Math.round(this.windowWidthVp * 0.66))), 28)

            Column({ space: 6 }) {
              Text(this.displayTitle)
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
                .maxLines(2)
                .textAlign(TextAlign.Center)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ left: 24, right: 24 })
              if (this.displaySubtitle.length > 0) {
                Text(this.displaySubtitle)
                  .fontSize(14)
                  .fontColor('#B8FFFFFF')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .padding({ left: 28, right: 28 })
              }
            }

            if (this.activeLyricIdx >= 0 && this.activeLyricIdx < this.lyricCues.length) {
              Text(this.lyricCues[this.activeLyricIdx].text)
                .fontSize(14)
                .fontColor('#E6FFFFFF')
                .maxLines(2)
                .textAlign(TextAlign.Center)
                .padding({ left: 28, right: 28, top: 6, bottom: 6 })
                .borderRadius(14)
                .backgroundColor('#22FFFFFF')
                .onClick(() => {
                  this.showLyricsStage = true;
                })
            }
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        }

        // 底部音乐传输面板
        Column({ space: this.isShortLandscape() ? 4 : 10 }) {
          Column({ space: 2 }) {
            Slider({ value: this.progress, min: 0, max: 100 })
              .selectedColor(this.accentHex)
              .trackColor('#38FFFFFF')
              .onChange((val: number, mode: SliderChangeMode) => this.handleSliderChange(val, mode))
            Row() {
              Text(formatMediaDurationMs(this.positionMs))
                .fontSize(12)
                .fontColor('#B8FFFFFF')
              Blank()
              Text(this.formatRightDurationLabel())
                .fontSize(12)
                .fontColor('#B8FFFFFF')
                .onClick(() => {
                  this.showRemainingTime = !this.showRemainingTime;
                })
            }
            .width('100%')
          }

          Row() {
            // 循环/随机切换
            Stack() {
              SymbolGlyph(this.repeatModeSymbol())
                .fontSize(21)
                .fontColor([
                  this.television && this.tvFocusedControl === 'music_repeat'
                    ? '#0A0C12'
                    : (this.audioRepeatMode === 'sequence' ? '#CCFFFFFF' : this.accentHex)
                ])
            }
            .width(44)
            .height(44)
            .borderRadius(22)
            .backgroundColor(this.television && this.tvFocusedControl === 'music_repeat' ? Color.White : '#18FFFFFF')
            .border({
              width: this.television && this.tvFocusedControl === 'music_repeat' ? 2.5 : 0,
              color: Color.White
            })
            .scale({
              x: this.television && this.tvFocusedControl === 'music_repeat' ? 1.06 : 1.0,
              y: this.television && this.tvFocusedControl === 'music_repeat' ? 1.06 : 1.0
            })
            .animation({ duration: 150, curve: Curve.EaseOut })
            .focusable(this.television)
            .onFocus(() => { this.tvFocusedControl = 'music_repeat'; })
            .onBlur(() => { if (this.tvFocusedControl === 'music_repeat') { this.tvFocusedControl = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) {
                e.stopPropagation();
                this.audioRepeatMode = HarmonyAudioSession.shared().cycleRepeatMode();
              }
            })
            .accessibilityText(`切换循环模式，当前${this.repeatModeLabel()}`)
            .onClick(() => {
              const nextMode = HarmonyAudioSession.shared().cycleRepeatMode();
              this.audioRepeatMode = nextMode;
            })

            Blank()

            // 上一首
            Stack() {
              SymbolGlyph($r('sys.symbol.backward_end_fill'))
                .fontSize(25)
                .fontColor([this.television && this.tvFocusedControl === 'music_prev' ? '#0A0C12' : Color.White])
            }
            .width(48)
            .height(48)
            .borderRadius(24)
            .backgroundColor(this.television && this.tvFocusedControl === 'music_prev' ? Color.White : Color.Transparent)
            .border({
              width: this.television && this.tvFocusedControl === 'music_prev' ? 2.5 : 0,
              color: Color.White
            })
            .scale({
              x: this.television && this.tvFocusedControl === 'music_prev' ? 1.06 : 1.0,
              y: this.television && this.tvFocusedControl === 'music_prev' ? 1.06 : 1.0
            })
            .animation({ duration: 150, curve: Curve.EaseOut })
            .focusable(this.television)
            .onFocus(() => { this.tvFocusedControl = 'music_prev'; })
            .onBlur(() => { if (this.tvFocusedControl === 'music_prev') { this.tvFocusedControl = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) {
                e.stopPropagation();
                HarmonyAudioSession.shared().playPrevious().catch(() => {});
              }
            })
            .accessibilityText('上一曲')
            .onClick(() => {
              HarmonyAudioSession.shared().playPrevious().catch(() => {});
            })

            Blank()

            // 播放 / 暂停 / 缓冲
            Stack() {
              if (this.isBuffering) {
                LoadingProgress()
                  .width(30)
                  .height(30)
                  .color(this.television && this.tvFocusedControl === 'music_play' ? '#0A0C12' : Color.White)
              } else {
                SymbolGlyph($r(this.isPlaying ? 'sys.symbol.pause_fill' : 'sys.symbol.play_fill'))
                  .fontSize(32)
                  .fontColor([this.television && this.tvFocusedControl === 'music_play' ? '#0A0C12' : Color.White])
              }
            }
            .width(66)
            .height(66)
            .borderRadius(33)
            .backgroundColor(this.television && this.tvFocusedControl === 'music_play' ? Color.White : this.accentHex)
            .border({
              width: this.television && this.tvFocusedControl === 'music_play' ? 2.5 : 0,
              color: Color.White
            })
            .scale({
              x: this.television && this.tvFocusedControl === 'music_play' ? 1.08 : 1.0,
              y: this.television && this.tvFocusedControl === 'music_play' ? 1.08 : 1.0
            })
            .animation({ duration: 150, curve: Curve.EaseOut })
            .shadow({ radius: 18, color: '#66317AF7', offsetX: 0, offsetY: 6 })
            .focusable(this.television)
            .defaultFocus(this.television)
            .onFocus(() => { this.tvFocusedControl = 'music_play'; })
            .onBlur(() => { if (this.tvFocusedControl === 'music_play') { this.tvFocusedControl = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) {
                e.stopPropagation();
                this.handleTogglePlay();
              }
            })
            .accessibilityText(this.isPlaying ? '暂停' : '播放')
            .onClick(() => this.handleTogglePlay())

            Blank()

            // 下一首
            Stack() {
              SymbolGlyph($r('sys.symbol.forward_end_fill'))
                .fontSize(25)
                .fontColor([
                  this.television && this.tvFocusedControl === 'music_next'
                    ? '#0A0C12'
                    : (this.audioQueue.length > 1 ? Color.White : '#66FFFFFF')
                ])
            }
            .width(48)
            .height(48)
            .borderRadius(24)
            .backgroundColor(this.television && this.tvFocusedControl === 'music_next' ? Color.White : Color.Transparent)
            .border({
              width: this.television && this.tvFocusedControl === 'music_next' ? 2.5 : 0,
              color: Color.White
            })
            .scale({
              x: this.television && this.tvFocusedControl === 'music_next' ? 1.06 : 1.0,
              y: this.television && this.tvFocusedControl === 'music_next' ? 1.06 : 1.0
            })
            .animation({ duration: 150, curve: Curve.EaseOut })
            .focusable(this.television)
            .onFocus(() => { this.tvFocusedControl = 'music_next'; })
            .onBlur(() => { if (this.tvFocusedControl === 'music_next') { this.tvFocusedControl = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) {
                e.stopPropagation();
                HarmonyAudioSession.shared().playNext(false).catch(() => {});
              }
            })
            .accessibilityText('下一曲')
            .onClick(() => {
              HarmonyAudioSession.shared().playNext(false).catch(() => {});
            })

            Blank()

            // 播放队列入口（播放速度统一收口至右上角菜单）
            if (this.audioQueue.length > 0) {
              Stack() {
                SymbolGlyph($r('sys.symbol.music_note_list'))
                  .fontSize(20)
                  .fontColor([this.television && this.tvFocusedControl === 'music_queue' ? '#0A0C12' : Color.White])
              }
              .width(44)
              .height(44)
              .borderRadius(22)
              .backgroundColor(this.television && this.tvFocusedControl === 'music_queue' ? Color.White : '#22FFFFFF')
              .border({
                width: this.television && this.tvFocusedControl === 'music_queue' ? 2.5 : 0,
                color: Color.White
              })
              .scale({
                x: this.television && this.tvFocusedControl === 'music_queue' ? 1.06 : 1.0,
                y: this.television && this.tvFocusedControl === 'music_queue' ? 1.06 : 1.0
              })
              .animation({ duration: 150, curve: Curve.EaseOut })
              .focusable(this.television)
              .onFocus(() => { this.tvFocusedControl = 'music_queue'; })
              .onBlur(() => { if (this.tvFocusedControl === 'music_queue') { this.tvFocusedControl = ''; } })
              .onKeyEvent((e: KeyEvent) => {
                if (this.television && this.isTvConfirmKey(e)) {
                  e.stopPropagation();
                  this.openSheet('queue');
                }
              })
              .accessibilityText('播放列表')
              .onClick(() => this.openSheet('queue'))
            } else {
              Row()
                .width(44)
                .height(44)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding({
          left: (this.television ? 48 : 22) + this.safeLeftVp,
          right: (this.television ? 48 : 22) + this.safeRightVp,
          bottom: this.television ? Math.max(28, this.safeBottomVp + 20) : Math.max(18, this.safeBottomVp + (this.isShortLandscape() ? 6 : 14))
        })
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private musicOptionsMenuBuilder() {
    Menu() {
      MenuItem({ content: `播放速度 (${HARMONY_SPEED_LABELS[this.speedIndex]})` })
        .onClick(() => { this.openSheet('speed'); })
      MenuItem({ content: this.showLyricsStage ? '返回专辑封面' : '同步歌词视图' })
        .onClick(() => {
          this.showLyricsStage = !this.showLyricsStage;
          if (this.showLyricsStage && this.activeLyricIdx >= 0) {
            setTimeout(() => {
              try {
                this.lyricsScroller.scrollToIndex(Math.max(0, this.activeLyricIdx - 2), false);
              } catch {
                // ignore
              }
            }, 60);
          }
        })
      if (this.audioQueue.length > 0) {
        MenuItem({ content: `播放列表 (${this.audioQueue.length})` })
          .onClick(() => { this.openSheet('queue'); })
      }
      MenuItem({ content: '停止并关闭' })
        .onClick(() => {
          HarmonyAudioSession.shared().stopAndRelease();
          this.onClose();
        })
    }
  }

  /** 视频底栏与顶栏图标按钮，保留原生点击反馈、选中高亮和完整的无障碍说明。 */
  @Builder
  private videoControlIcon(symbol: Resource, label: string, active: boolean, onTap: () => void, enabled: boolean = true) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(symbol)
        .fontSize(18)
        .fontColor([active ? '#4DD0E1' : Color.White])
    }
    .width(44)
    .height(44)
    .padding(0)
    .backgroundColor(Color.Transparent)
    .enabled(enabled)
    .opacity(enabled ? 1 : 0.4)
    .accessibilityText(label)
    .focusable(this.television)
    .stateStyles({ focused: { .border({ width: 2, color: Color.White }) }, normal: { .border({ width: 0 }) } })
    .onClick(onTap)
  }

  /** 竖屏和窄窗口将时间轴与工具栏分行，工具栏左右两端分别放锁定与快捷功能。 */
  private usesTwoVideoControlRows(): boolean {
    return !this.effectiveLandscape() || this.effectiveAreaWidth() - this.safeLeftVp - this.safeRightVp < 600;
  }

  /** 自有库无章节时会生成定时预览图，只在拖动时使用，避免上下集按钮跳到采样点。 */
  private videoChapters(includePreviews: boolean = false): MpPlaybackChapter[] {
    const type = (this.activeVideoReq.serverType ?? '').trim().toLowerCase();
    const local = type === 'local' || (type.length === 0 && this.activeVideoReq.server === 'MoviePilot Local');
    return (this.activeVideoReq.chapters ?? []).filter((chapter: MpPlaybackChapter) =>
      chapter.startMs >= 0 && (this.durationMs <= 0 || chapter.startMs < this.durationMs) &&
      (includePreviews || !local ||
        !(chapter.previewOnly ?? (chapter.title === `预览 ${Math.floor(chapter.startMs / 60000)} 分钟`))));
  }

  /** 拖动时仅使用当前段已有的章节图，跨段时只显示时间。 */
  private previewChapter(): MpPlaybackChapter | undefined {
    return this.previewPositionMs >= 0 ? chapterAt(this.videoChapters(true), this.previewPositionMs) : undefined;
  }

  /** 明确标注的短片头、回顾或片尾可跳到下一章。 */
  private skipTarget(): MpPlaybackChapter | undefined {
    return skipSegment(this.videoChapters(), this.positionMs, this.durationMs);
  }

  /** 拖动预览和手动跳过均不触发额外取流。 */
  @Builder
  private seekPreview() {
    if (this.previewPositionMs !== -1) {
      Column({ space: 5 }) {
        if (this.previewChapter()?.imageUrl) {
          MpRemoteImage({
            src: this.previewChapter()?.imageUrl ?? '', imgWidth: 144, imgHeight: 81, imgRadius: 6,
            fit: ImageFit.Cover, placeholderColor: '#22FFFFFF'
          })
        }
        Text(formatMediaDurationMs(this.previewTimeMs)).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Color.White)
        if (this.previewChapter()?.title) {
          Text(this.previewChapter()?.title ?? '').maxLines(1).fontSize(13).fontColor('#D9FFFFFF')
        }
      }.padding(10).constraintSize({ maxWidth: '60%' }).borderRadius(14).backgroundColor('#D911151C')
      .hitTestBehavior(HitTestMode.None)
    } else if (this.skipTarget() && !this.showUpNextCard && !this.isLocked && !this.showPlayerSheet && !this.isPipActive) {
      Button('跳过' + (chapterAt(this.videoChapters(), this.positionMs)?.title ?? '当前片段'))
        .fontColor(Color.White).fontSize(15).backgroundColor('#CB151923')
        .position({ right: (this.television ? 48 : 20) + this.safeRightVp, bottom: this.controlsVisible ? (this.television ? 132 : 118) : (this.television ? 68 : 56) })
        .focusable(this.television)
        .stateStyles({ focused: { .border({ width: 2.5, color: Color.White }) }, normal: { .border({ width: 0 }) } })
        .onKeyEvent((e: KeyEvent) => {
          if (this.television && this.isTvConfirmKey(e)) {
            e.stopPropagation();
            const target = this.skipTarget();
            if (target) { this.jumpToChapter(target); }
          }
        })
        .onClick(() => {
          const target = this.skipTarget();
          if (target) { this.jumpToChapter(target); }
        })
    }
  }

  /** 计算中央左侧按钮的目标上一章节。 */
  private targetPreviousVideoChapter(): MpPlaybackChapter | undefined {
    const chapters = this.videoChapters();
    if (chapters.length === 0) { return undefined; }
    let currentIdx = -1;
    for (let i = 0; i < chapters.length; i++) {
      if (chapters[i].startMs <= this.positionMs) {
        currentIdx = i;
      }
    }
    if (currentIdx < 0) { return undefined; }
    if (this.positionMs - chapters[currentIdx].startMs > 3000) {
      return chapters[currentIdx];
    }
    if (currentIdx > 0) {
      return chapters[currentIdx - 1];
    }
    return undefined;
  }

  /** 计算中央右侧按钮的目标下一章节。 */
  private targetNextVideoChapter(): MpPlaybackChapter | undefined {
    const chapters = this.videoChapters();
    for (let i = 0; i < chapters.length; i++) {
      if (chapters[i].startMs > this.positionMs + 1000) {
        return chapters[i];
      }
    }
    return undefined;
  }

  /** 中央左侧按钮：优先定位上一章节，无章节时直接切至上一集。 */
  private handleVideoPrevChapterOrEpisode(): void {
    const prevChapter = this.targetPreviousVideoChapter();
    if (prevChapter) {
      this.jumpToChapter(prevChapter, '上一章节');
    } else if (this.videoQueueIdx > 0) {
      this.playPreviousVideoEpisode();
    }
  }

  /** 中央右侧按钮：优先定位下一章节，无章节时直接切至下一集。 */
  private handleVideoNextChapterOrEpisode(): void {
    const nextChapter = this.targetNextVideoChapter();
    if (nextChapter) {
      this.jumpToChapter(nextChapter, '下一章节');
    } else if (this.videoQueueIdx + 1 < this.videoQueue.length) {
      this.playNextVideoEpisode();
    }
  }

  /** 章节点击沿用当前播放会话，不重新加载影片。 */
  private jumpToChapter(chapter: MpPlaybackChapter, hudPrefix?: string): void {
    if (this.durationMs <= 0 || chapter.startMs >= this.durationMs) { return; }
    this.seekVideoMs(chapter.startMs);
    const title = chapter.title || formatMediaDurationMs(chapter.startMs);
    this.showTransientHud('checkmark', hudPrefix ? `${hudPrefix} · ${title}` : title);
    this.resetControlsAutoHideTimer();
  }

  /** 将原生滑块与可独立点击的章节标记对齐。 */
  @Builder
  private videoTimelineBuilder() {
    Row({ space: 8 }) {
      Text(formatMediaDurationMs(this.displayPositionMs())).fontSize(12).fontColor(Color.White)
      Stack({ alignContent: Alignment.Center }) {
        Slider({ value: this.isDraggingSlider ? this.progress : (this.multipartTimeline() ? this.displayPositionMs() / this.multipartTimeline()!.durationMs * 100 : this.progress), min: 0, max: 100 })
          .width('100%')
          .blockSize({ width: 12, height: 12 })
          .blockColor(Color.White)
          .trackThickness(4)
          .selectedColor(Color.White)
          .trackColor('#48FFFFFF')
          .onChange((val: number, mode: SliderChangeMode) => this.handleSliderChange(val, mode))
        if (this.durationMs > 0) {
          ForEach(this.videoChapters(), (chapter: MpPlaybackChapter, index: number) => {
            Button({ type: ButtonType.Circle }) {
              Circle().width(8).height(8)
                .fill(this.positionMs >= chapter.startMs &&
                  (index + 1 >= this.videoChapters().length || this.positionMs < this.videoChapters()[index + 1].startMs)
                  ? '#00FFFF' : Color.White)
            }
            .width(24).height(24).padding(0).backgroundColor(Color.Transparent)
            .position({ x: 6 + Math.max(0, this.chapterTimelineWidth - 12) * (chapter.startMs + (this.multipartTimeline()?.offsetMs ?? 0)) / (this.multipartTimeline()?.durationMs ?? this.durationMs) - 12, y: 10 })
            .accessibilityText(`${chapter.title || `章节 ${index + 1}`} ${formatMediaDurationMs(chapter.startMs)}`)
            .focusable(this.television)
            .stateStyles({ focused: { .border({ width: 2, color: Color.White }) }, normal: { .border({ width: 0 }) } })
            .onClick(() => this.jumpToChapter(chapter))
          }, (chapter: MpPlaybackChapter) => `chapter_${chapter.startMs}`)
        }
      }
      .layoutWeight(1)
      .height(44)
      .onAreaChange((_old: Area, area: Area) => { this.chapterTimelineWidth = Number(area.width); })
      Text(this.formatRightDurationLabel()).fontSize(12).fontColor(Color.White)
        .focusable(this.television)
        .stateStyles({ focused: { .border({ width: 2, color: Color.White }) }, normal: { .border({ width: 0 }) } })
        .onClick(() => { this.showRemainingTime = !this.showRemainingTime; this.resetControlsAutoHideTimer(); })
    }
    .height(44)
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  /** 右下角保留最高频三项：字幕、音轨、转向（多集含选集）；倍速移入更多，画面拉伸移至右上角。 */
  @Builder
  private videoUtilityBuilder() {
    Row({ space: 6 }) {
      if (this.videoQueue.length > 1) {
        this.videoControlIcon(
          $r('sys.symbol.backward_end_fill'),
          '上一集',
          false,
          () => this.playPreviousVideoEpisode(),
          this.videoQueueIdx > 0
        )
        this.videoControlIcon(
          $r('sys.symbol.forward_end_fill'),
          '下一集',
          false,
          () => this.playNextVideoEpisode(),
          this.videoQueueIdx + 1 < this.videoQueue.length
        )
        this.videoControlIcon($r('sys.symbol.list_bullet'), this.activeVideoReq.partGroupId ? '选段' : '选集', false, () => this.openSheet('queue'))
      }
      if (!this.television) {
        this.videoControlIcon($r('sys.symbol.screen_rotation_1'), '切换横竖屏', false, () => this.handleToggleFullscreenOrientation())
      }
    }
    .height(44)
  }

  /** 更多面板中的原生触控行，独立于主画面的透明图标样式。 */
  @Builder
  private videoMoreOption(symbol: Resource, title: string, onTap: () => void) {
    Row({ space: 12 }) {
      SymbolGlyph(symbol).fontSize(20).fontColor([Color.White])
      Text(title).fontSize(15).fontColor(Color.White).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(13).fontColor(['#99FFFFFF'])
    }
    .width('100%').padding(14).borderRadius(14).backgroundColor('#18FFFFFF')
    .focusable(this.television)
    .stateStyles({ focused: { .border({ width: 2, color: Color.White }) }, normal: { .border({ width: 0 }) } })
    .onClick(onTap)
  }

  /** 根据当前面板类型构建系统原生播放设置弹层。 */
  @Builder
  private playerSheetBuilder() {
    Column({ space: 12 }) {
      Row() {
        Text(
          this.activeSheetKind === 'more' ? '更多播放选项' :
          this.activeSheetKind === 'discTitles' ? '原盘标题' :
          this.activeSheetKind === 'editions' ? '切换播放版本' :
          this.activeSheetKind === 'secondary' ? '第二字幕' :
          this.activeSheetKind === 'quality' ? 'Emby 画质' :
          this.activeSheetKind === 'chapters' ? '章节' :
          this.activeSheetKind === 'subtitles'
            ? '字幕轨道'
            : (this.activeSheetKind === 'audioTracks'
              ? '音轨选择'
              : (this.activeSheetKind === 'speed'
                ? '播放倍速'
                  : (this.activeSheetKind === 'cast'
                    ? '投屏与音频流转'
                    : (this.activeSheetKind === 'danmakuSettings'
                      ? '弹幕设置'
                      : (this.activeSheetKind === 'danmakuMatch'
                        ? '搜索弹幕剧集'
                        : (this.request.isAudio ? '播放队列' : '剧集选集'))))))
        )
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
        Blank()
        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([this.television && this.tvFocusedControl === 'sheet_close' ? '#0A0C12' : '#CCFFFFFF'])
        }
        .width(44)
        .height(44)
        .borderRadius(22)
        .backgroundColor(this.television && this.tvFocusedControl === 'sheet_close' ? Color.White : '#24FFFFFF')
        .border({ width: this.television && this.tvFocusedControl === 'sheet_close' ? 2.5 : 0, color: Color.White })
        .accessibilityText('关闭面板')
        .focusable(this.television)
        .onFocus(() => { this.tvFocusedControl = 'sheet_close'; })
        .onBlur(() => { if (this.tvFocusedControl === 'sheet_close') { this.tvFocusedControl = ''; } })
        .onKeyEvent((e: KeyEvent) => {
          if (this.television && this.isTvConfirmKey(e)) {
            e.stopPropagation();
            this.showPlayerSheet = false;
            this.resetControlsAutoHideTimer();
          }
        })
        .onClick(() => {
          this.showPlayerSheet = false;
          this.resetControlsAutoHideTimer();
        })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 4 })

      if (this.activeSheetKind === 'more') {
        Scroll() {
          Column({ space: 8 }) {
            this.videoMoreOption(this.scaleModeSymbol(), `画面比例 · ${this.scaleModeLabel()}`, () => {
              this.showPlayerSheet = false;
              this.handleToggleAspectFill();
            })
            if (!this.effectiveLandscape() && this.pipSupported) {
              this.videoMoreOption($r('sys.symbol.dual_view_PIP'), '小窗播放', () => {
                this.showPlayerSheet = false;
                this.handleStartManualPip();
              })
            }
            this.videoMoreOption($r('sys.symbol.TV_tv'), '投屏', () => this.openSheet('cast'))
            if (this.discMainId >= 0 && this.remoteDiscTitles.length > 0) {
              this.videoMoreOption($r('sys.symbol.list_bullet'), '原盘菜单', () => this.beginDiscMenu())
            }
            if (this.remoteDiscTitles.length > 1) {
              this.videoMoreOption($r('sys.symbol.list_bullet'), '原盘标题 · ' + this.remoteDiscTitles.length.toString(),
                () => this.openSheet('discTitles'))
            }
            if (this.activeVideoReq.remotePlaylistId === undefined && EmbyDirectSession.from(this.activeVideoReq)) {
              this.videoMoreOption($r('sys.symbol.TV_tv'), 'Emby 画质 · ' + this.quality.label, () => this.openSheet('quality'))
            }
            if (new PlaybackInfoOptions(this.infoSettings).enabled('menu') && !this.videoLoadFailed) {
              this.videoMoreOption($r('sys.symbol.info_circle'), '播放信息', () => this.presentPlaybackInfo(false))
            }
            if ((this.activeVideoReq.editionOptions?.length ?? 0) > 1 && !this.activeVideoReq.partGroupId) {
              this.videoMoreOption($r('sys.symbol.list_bullet'), '切换播放版本', () => this.openSheet('editions'))
            }
            if (this.television || !this.effectiveLandscape()) {
              this.videoMoreOption($r('sys.symbol.AI_subtitles'), '字幕', () => this.openSheet('subtitles'))
              this.videoMoreOption($r('sys.symbol.waveform'), '音轨', () => this.openSheet('audioTracks'))
            }
            if (this.television && this.videoQueue.length > 1) {
              this.videoMoreOption($r('sys.symbol.list_bullet'), '播放队列', () => this.openSheet('queue'))
            }
            if (this.videoChapters().length > 0) {
              this.videoMoreOption($r('sys.symbol.list_bullet'), '章节', () => this.openSheet('chapters'))
            }
            this.videoMoreOption($r('sys.symbol.timer'), `倍速 · ${HARMONY_SPEED_LABELS[this.speedIndex] ?? '1.0x'}`, () => this.openSheet('speed'))
            if (this.activeVideoReq.remotePlaylistId === undefined && this.activeVideoReq.danmakuEnabled) {
              this.videoMoreOption($r('sys.symbol.message_on_message'), this.danmakuVisible ? '关闭弹幕' : '开启弹幕', () => {
                this.danmakuVisible = !this.danmakuVisible;
                DanmakuPreferencesStore.setEnabled(this.danmakuVisible);
                this.danmakuConfigVersion += 1;
                this.showPlayerSheet = false;
                this.resetControlsAutoHideTimer();
              })
              this.videoMoreOption($r('sys.symbol.slider_horizontal_2'), '弹幕设置', () => this.openSheet('danmakuSettings'))
              this.videoMoreOption($r('sys.symbol.magnifyingglass'), '更换弹幕匹配', () => this.openSheet('danmakuMatch'))
            }
            if (this.videoQueueIdx > 0) {
              this.videoMoreOption($r('sys.symbol.backward_end_fill'), '上一集', () => {
                this.showPlayerSheet = false; this.playPreviousVideoEpisode();
              })
            }
            if (this.videoQueueIdx + 1 < this.videoQueue.length) {
              this.videoMoreOption($r('sys.symbol.forward_end_fill'), '下一集', () => {
                this.showPlayerSheet = false; this.playNextVideoEpisode();
              })
            }
            if (this.activeRouteServer.length > 0 && this.routeSummaryLabel().length > 0) {
              Text(this.routeSummaryLabel()).fontSize(13).fontColor('#99FFFFFF').width('100%')
            }
          }.width('100%').padding({ left: 16, right: 16, bottom: 20 })
        }.align(Alignment.Top).width('100%').layoutWeight(1)
      } else if (this.activeSheetKind === 'quality') {
        Scroll() {
          Column({ space: 8 }) {
            Text(this.videoW > 0 && this.videoH > 0 ? '实际解码 · ' + this.videoW.toString() + ' × ' + this.videoH.toString() : '等待画面')
              .fontSize(14).fontColor('#B3FFFFFF')
            ForEach(EMBY_LEVELS, (level: EmbyQuality) => {
              this.videoMoreOption($r('sys.symbol.TV_tv'), (this.quality.height === level.height ? '✓ ' : '') + level.label, () => {
                this.changeQuality(level).catch(() => {});
              })
            }, (level: EmbyQuality) => level.label)
            if (this.qualityNotice.length > 0) { Text(this.qualityNotice).fontSize(14).fontColor('#FFB84D') }
          }.width('100%').padding({ left: 16, right: 16, bottom: 20 })
        }.align(Alignment.Top).width('100%').layoutWeight(1)
      } else if (this.activeSheetKind === 'chapters') {
        List({ space: 8 }) {
          ForEach(this.videoChapters(), (chapter: MpPlaybackChapter, index: number) => {
            ListItem() {
              Row({ space: 12 }) {
                if (chapter.imageUrl && chapter.imageUrl.length > 0) {
                  MpRemoteImage({
                    src: chapter.imageUrl,
                    imgWidth: 58,
                    imgHeight: 33,
                    imgRadius: 4,
                    fit: ImageFit.Cover,
                    placeholderColor: '#22FFFFFF'
                  })
                }
                Column({ space: 2 }) {
                  Text(chapter.title || `章节 ${index + 1}`).fontSize(15).fontColor(Color.White)
                  Text(formatMediaDurationMs(chapter.startMs)).fontSize(12).fontColor('#B3FFFFFF')
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              }.width('100%').padding(14).borderRadius(14).backgroundColor('#18FFFFFF')
                .focusable(this.television)
                .stateStyles({ focused: { .border({ width: 2, color: Color.White }) }, normal: { .border({ width: 0 }) } })
                .onClick(() => { this.jumpToChapter(chapter); this.showPlayerSheet = false; })
            }
          }, (chapter: MpPlaybackChapter) => `chapter_row_${chapter.startMs}`)
        }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'discTitles') {
        List({ space: 8 }) {
          ForEach(this.remoteDiscTitles, (title: RemoteDiscTitle) => {
            ListItem() {
              this.videoMoreOption($r('sys.symbol.list_bullet'), this.discTitleLabel(title), () => {
                this.changeDiscTitle(title.id).catch(() => {});
              })
            }
          }, (title: RemoteDiscTitle) => 'playlist_' + title.id.toString())
        }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'editions') {
        List({ space: 8 }) {
          ForEach(this.activeVideoReq.editionOptions ?? [], (source: MpMediaServerSource, index: number) => {
            ListItem() {
              this.videoMoreOption($r('sys.symbol.TV_tv'), (source.id === this.activeVideoReq.mediaSourceId ? '✓ ' : '') +
                (source.name || ('版本 ' + (index + 1).toString())) + '  ' + playbackEditionLabel(source), () => {
                this.changeEdition(source).catch(() => this.showTransientHud('xmark', '版本切换失败'));
              })
            }
          }, (source: MpMediaServerSource) => source.id)
        }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'secondary') {
        List({ space: 8 }) {
          ListItem() {
            this.videoMoreOption($r('sys.symbol.AI_subtitles'), '关闭第二字幕', () => {
              this.clearSecondSubtitle();
              this.openSheet('subtitles');
            })
          }
          ForEach(this.subtitleOptions, (opt: HarmonySubtitleOption) => {
            if (opt.isExternal && opt.id !== this.selectedSubId) {
              ListItem() {
                this.videoMoreOption($r('sys.symbol.AI_subtitles'), (opt.id === this.secondSubId ? '✓ ' : '') + opt.label, () => {
                  this.selectSecondSubtitle(opt).catch(() => {});
                  this.showPlayerSheet = false;
                  this.resetControlsAutoHideTimer();
                })
              }
            }
          }, (opt: HarmonySubtitleOption) => opt.id)
        }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'subtitles') {
        List({ space: 8 }) {
          if (this.selectedSubId !== 'off' || this.secondSubId) {
            ListItem() {
              Column({ space: 8 }) {
                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.AI_subtitles')).fontSize(16).fontColor([Color.White])
                  Text(`字幕延迟 · ${this.subtitleOffsetMs > 0 ? '+' : ''}${(this.subtitleOffsetMs / 1000).toFixed(1)}s`)
                    .fontSize(13).fontWeight(FontWeight.Medium).fontColor(Color.White).layoutWeight(1)
                }.width('100%').alignItems(VerticalAlign.Center)

                Row({ space: 6 }) {
                  ForEach([-500, -100, 0, 100, 500], (delta: number) => {
                    Text(delta === 0 ? '重置' : (delta > 0 ? `+${(delta / 1000).toFixed(1)}s` : `${(delta / 1000).toFixed(1)}s`))
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.television && this.tvFocusedControl === `sub_off_${delta}` ? '#0A0C12' : Color.White)
                      .textAlign(TextAlign.Center)
                      .layoutWeight(1)
                      .height(36)
                      .borderRadius(18)
                      .backgroundColor(
                        this.television && this.tvFocusedControl === `sub_off_${delta}`
                          ? Color.White
                          : (delta === 0 && this.subtitleOffsetMs !== 0 ? this.accentHex : '#24FFFFFF')
                      )
                      .border({
                        width: this.television && this.tvFocusedControl === `sub_off_${delta}` ? 2.5 : 0,
                        color: Color.White
                      })
                      .scale({
                        x: this.television && this.tvFocusedControl === `sub_off_${delta}` ? 1.05 : 1.0,
                        y: this.television && this.tvFocusedControl === `sub_off_${delta}` ? 1.05 : 1.0
                      })
                      .accessibilityText(delta === 0 ? '重置字幕延迟' : `字幕延迟调整 ${delta > 0 ? '+' : ''}${(delta / 1000).toFixed(1)} 秒`)
                      .focusable(this.television)
                      .onFocus(() => { this.tvFocusedControl = `sub_off_${delta}`; })
                      .onBlur(() => { if (this.tvFocusedControl === `sub_off_${delta}`) { this.tvFocusedControl = ''; } })
                      .onKeyEvent((e: KeyEvent) => {
                        if (this.television && this.isTvConfirmKey(e)) { e.stopPropagation(); this.adjustSubtitleOffset(delta); }
                      })
                      .onClick(() => this.adjustSubtitleOffset(delta))
                  }, (delta: number) => `sub_delay_${delta}`)
                }.width('100%')
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .borderRadius(14)
              .backgroundColor('#18FFFFFF')
            }
          }
          if (this.hasSecondSubtitles()) {
            ListItem() {
              this.videoMoreOption($r('sys.symbol.AI_subtitles'), this.secondSubId ? '第二字幕 · 已开启' : '第二字幕', () => this.openSheet('secondary'))
            }
          }
          ListItem() {
            Row() {
              Text('关闭字幕')
                .fontSize(15)
                .fontWeight(this.selectedSubId === 'off' ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.selectedSubId === 'off' ? this.accentHex : Color.White)
              Blank()
              if (this.selectedSubId === 'off') {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize(18)
                  .fontColor([this.accentHex])
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 13, bottom: 13 })
            .borderRadius(14)
            .backgroundColor(this.selectedSubId === 'off' ? '#26317AF7' : '#18FFFFFF')
            .accessibilityText('关闭字幕')
            .focusable(this.television)
            .stateStyles({ focused: { .border({ width: 2.5, color: Color.White }) }, normal: { .border({ width: 0 }) } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) {
                e.stopPropagation();
                this.selectSubtitleOption(null, true).catch(() => {});
                this.showPlayerSheet = false;
                this.resetControlsAutoHideTimer();
              }
            })
            .onClick(() => {
              this.selectSubtitleOption(null, true).catch(() => {});
              this.showPlayerSheet = false;
              this.resetControlsAutoHideTimer();
            })
          }

          ForEach(this.subtitleOptions, (opt: HarmonySubtitleOption) => {
            ListItem() {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(opt.label)
                    .fontSize(15)
                    .fontWeight(this.selectedSubId === opt.id ? FontWeight.Bold : FontWeight.Regular)
                    .fontColor(this.selectedSubId === opt.id ? this.accentHex : Color.White)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.isSubtitleLoading && this.selectedSubId === opt.id) {
                    Text('正在加载字幕…')
                      .fontSize(12)
                      .fontColor(this.accentHex)
                  } else if (this.failedSubId === opt.id) {
                    Text('加载失败 · 点击重试')
                      .fontSize(12)
                      .fontColor('#FF8A80')
                  } else {
                    Text(opt.isExternal ? `外挂字幕${opt.format ? ' · ' + opt.format.toUpperCase() : ''}` : '内封字幕轨')
                      .fontSize(12)
                      .fontColor('#99FFFFFF')
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (this.selectedSubId === opt.id) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(18)
                    .fontColor([this.accentHex])
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 11, bottom: 11 })
              .borderRadius(14)
              .backgroundColor(this.selectedSubId === opt.id ? '#26317AF7' : '#18FFFFFF')
              .accessibilityText(opt.label)
              .focusable(this.television)
              .stateStyles({ focused: { .border({ width: 2.5, color: Color.White }) }, normal: { .border({ width: 0 }) } })
              .onKeyEvent((e: KeyEvent) => {
                if (this.television && this.isTvConfirmKey(e)) {
                  e.stopPropagation();
                  this.selectSubtitleOption(opt, true).catch(() => {});
                  this.showPlayerSheet = false;
                  this.resetControlsAutoHideTimer();
                }
              })
              .onClick(() => {
                this.selectSubtitleOption(opt, true).catch(() => {});
                this.showPlayerSheet = false;
                this.resetControlsAutoHideTimer();
              })
            }
          }, (opt: HarmonySubtitleOption) => opt.id)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'audioTracks') {
        if (this.audioTrackOptions.length === 0) {
          Column({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.waveform'))
              .fontSize(32)
              .fontColor(['#66FFFFFF'])
            Text('当前媒体包含默认主音轨，暂无其他可切换音轨')
              .fontSize(14)
              .fontColor('#99FFFFFF')
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 8 }) {
            ForEach(this.audioTrackOptions, (opt: HarmonyAudioTrackOption) => {
              ListItem() {
                Row() {
                  Text(opt.label)
                    .fontSize(15)
                    .fontWeight(this.selectedAudioTrackIndex === opt.trackIndex ? FontWeight.Bold : FontWeight.Regular)
                    .fontColor(this.selectedAudioTrackIndex === opt.trackIndex ? this.accentHex : Color.White)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.selectedAudioTrackIndex === opt.trackIndex) {
                    SymbolGlyph($r('sys.symbol.checkmark'))
                      .fontSize(18)
                      .fontColor([this.accentHex])
                  }
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 13, bottom: 13 })
                .borderRadius(14)
                .backgroundColor(this.selectedAudioTrackIndex === opt.trackIndex ? '#26317AF7' : '#18FFFFFF')
                .accessibilityText(opt.label)
                .focusable(this.television)
                .stateStyles({ focused: { .border({ width: 2.5, color: Color.White }) }, normal: { .border({ width: 0 }) } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) {
                    e.stopPropagation();
                    this.selectAudioTrack(opt).catch(() => {});
                    this.showPlayerSheet = false;
                    this.resetControlsAutoHideTimer();
                  }
                })
                .onClick(() => {
                  this.selectAudioTrack(opt).catch(() => {});
                  this.showPlayerSheet = false;
                  this.resetControlsAutoHideTimer();
                })
              }
            }, (opt: HarmonyAudioTrackOption) => `aud_${opt.trackIndex}`)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16, bottom: 20 })
        }
      } else if (this.activeSheetKind === 'speed') {
        List({ space: 8 }) {
          ForEach(HARMONY_SPEED_LABELS, (lbl: string, idx: number) => {
            ListItem() {
              Row() {
                Text(lbl === '1.0x' ? '1.0x（标准倍速）' : lbl)
                  .fontSize(15)
                  .fontWeight(this.speedIndex === idx ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor(this.speedIndex === idx ? this.accentHex : Color.White)
                Blank()
                if (this.speedIndex === idx) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(18)
                    .fontColor([this.accentHex])
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 13, bottom: 13 })
              .borderRadius(14)
              .backgroundColor(this.speedIndex === idx ? '#26317AF7' : '#18FFFFFF')
              .accessibilityText(lbl === '1.0x' ? '1.0x 标准倍速' : `播放倍速 ${lbl}`)
              .focusable(this.television)
              .stateStyles({ focused: { .border({ width: 2.5, color: Color.White }) }, normal: { .border({ width: 0 }) } })
              .onKeyEvent((e: KeyEvent) => {
                if (this.television && this.isTvConfirmKey(e)) {
                  e.stopPropagation();
                  this.applySpeedIndex(idx);
                  this.showPlayerSheet = false;
                }
              })
              .onClick(() => {
                this.applySpeedIndex(idx);
                this.showPlayerSheet = false;
              })
            }
          }, (lbl: string) => `spd_${lbl}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'queue') {
        List({ space: 8 }) {
          ForEach(
            this.request.isAudio ? this.audioQueue : this.videoQueue,
            (item: HarmonyQueueItem, idx: number) => {
              ListItem() {
                Row({ space: 10 }) {
                  Text(String(idx + 1).padStart(2, '0'))
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(
                      (this.request.isAudio ? this.audioQueueIdx : this.videoQueueIdx) === idx
                        ? this.accentHex
                        : '#88FFFFFF'
                    )
                    .width(26)

                  Column({ space: 2 }) {
                    Text(item.title)
                      .fontSize(15)
                      .fontWeight(
                        (this.request.isAudio ? this.audioQueueIdx : this.videoQueueIdx) === idx
                          ? FontWeight.Bold
                          : FontWeight.Regular
                      )
                      .fontColor(
                        (this.request.isAudio ? this.audioQueueIdx : this.videoQueueIdx) === idx
                          ? this.accentHex
                          : Color.White
                      )
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if ((item.subtitle ?? '').length > 0 || (item.artist ?? '').length > 0) {
                      Text((item.subtitle && item.subtitle.length > 0) ? item.subtitle : (item.artist ?? ''))
                        .fontSize(12)
                        .fontColor('#99FFFFFF')
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  if ((this.request.isAudio ? this.audioQueueIdx : this.videoQueueIdx) === idx) {
                    SymbolGlyph($r('sys.symbol.waveform'))
                      .fontSize(18)
                      .fontColor([this.accentHex])
                  }
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                .borderRadius(14)
                .backgroundColor(
                  (this.request.isAudio ? this.audioQueueIdx : this.videoQueueIdx) === idx
                    ? '#26317AF7'
                    : '#18FFFFFF'
                )
                .accessibilityText(item.title)
                .focusable(this.television)
                .stateStyles({ focused: { .border({ width: 2.5, color: Color.White }) }, normal: { .border({ width: 0 }) } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) {
                    e.stopPropagation();
                    this.showPlayerSheet = false;
                    if (this.request.isAudio) {
                      HarmonyAudioSession.shared().playQueueIndex(idx).catch(() => {});
                    } else {
                      this.playVideoEpisodeAtIndex(idx).catch(() => {});
                    }
                  }
                })
                .onClick(() => {
                  this.showPlayerSheet = false;
                  if (this.request.isAudio) {
                    HarmonyAudioSession.shared().playQueueIndex(idx).catch(() => {});
                  } else {
                    this.playVideoEpisodeAtIndex(idx).catch(() => {});
                  }
                })
              }
            },
            (item: HarmonyQueueItem, idx: number) => `q_${idx}_${item.itemId}_${item.title}`
          )
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'cast') {
        Column({ space: 10 }) {
          Text('通过鸿蒙无线投屏（Cast+）或播控中心流转，可将音视频输出至智慧屏、电视或无线音箱。')
            .fontSize(12)
            .fontColor('#99FFFFFF')
            .width('100%')

          Row() {
            Column({ space: 3 }) {
              Text('无线投屏（Cast+ / 智慧屏镜像）')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
              Text('支持外挂字幕与实时弹幕')
                .fontSize(12)
                .fontColor('#99FFFFFF')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.TV_tv')).fontSize(18).fontColor([this.accentHex])
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 13, bottom: 13 })
          .borderRadius(14)
          .backgroundColor('#18FFFFFF')
          .onClick(() => {
            this.showPlayerSheet = false;
            this.openSystemCastOrBluetoothSettings(
              'multi_device_collaboration_settings',
              '请从右上角下拉控制中心开启「无线投屏」'
            );
          })

          Row() {
            Column({ space: 3 }) {
              Text('蓝牙与无线音频输出')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
              Text('切换至蓝牙耳机、华为音箱或播控中心音频设备')
                .fontSize(12)
                .fontColor('#99FFFFFF')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.speaker_wave_2_fill')).fontSize(18).fontColor([this.accentHex])
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 13, bottom: 13 })
          .borderRadius(14)
          .backgroundColor('#18FFFFFF')
          .onClick(() => {
            this.showPlayerSheet = false;
            this.openSystemCastOrBluetoothSettings(
              'bluetooth_entry',
              '请从右上角下拉播控中心切换音频输出设备'
            );
          })


        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'danmakuSettings') {
        Scroll() {
          Column({ space: 12 }) {
            // 匹配信息与纠偏操作栏
            Column({ space: 8 }) {
              Text(this.danmakuMatchedSummaryText())
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(`当前已加载 ${this.danmakuTotalCount} 条弹幕${this.danmakuFromBinding ? ' · 已手动绑定' : ''}`)
                .fontSize(12)
                .fontColor('#99FFFFFF')
                .width('100%')
              Row({ space: 8 }) {
                Text('搜索 / 换集')
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.television && this.tvFocusedControl === 'dm_match' ? '#0A0C12' : Color.White)
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .borderRadius(14)
                  .backgroundColor(this.television && this.tvFocusedControl === 'dm_match' ? Color.White : this.accentHex)
                  .border({ width: this.television && this.tvFocusedControl === 'dm_match' ? 2.5 : 0, color: Color.White })
                  .accessibilityText('搜索或切换弹幕剧集')
                  .focusable(this.television)
                  .onFocus(() => { this.tvFocusedControl = 'dm_match'; })
                  .onBlur(() => { if (this.tvFocusedControl === 'dm_match') { this.tvFocusedControl = ''; } })
                  .onKeyEvent((e: KeyEvent) => {
                    if (this.television && this.isTvConfirmKey(e)) { e.stopPropagation(); this.openDanmakuManualMatch(); }
                  })
                  .onClick(() => this.openDanmakuManualMatch())
                if (this.danmakuEpisodeId > 0) {
                  Text('强制刷新')
                    .fontSize(12)
                    .fontColor(this.television && this.tvFocusedControl === 'dm_refresh' ? '#0A0C12' : '#D9FFFFFF')
                    .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                    .borderRadius(14)
                    .backgroundColor(this.television && this.tvFocusedControl === 'dm_refresh' ? Color.White : '#24FFFFFF')
                    .border({ width: this.television && this.tvFocusedControl === 'dm_refresh' ? 2.5 : 0, color: Color.White })
                    .accessibilityText('强制刷新弹幕')
                    .focusable(this.television)
                    .onFocus(() => { this.tvFocusedControl = 'dm_refresh'; })
                    .onBlur(() => { if (this.tvFocusedControl === 'dm_refresh') { this.tvFocusedControl = ''; } })
                    .onKeyEvent((e: KeyEvent) => {
                      if (this.television && this.isTvConfirmKey(e)) {
                        e.stopPropagation();
                        if (this.danmakuSheetBusy) { return; }
                        this.danmakuSheetBusy = true;
                        this.loadDanmakuCommentsByEpisode(this.danmakuEpisodeId, this.videoLoadGeneration, true).then(() => {
                          this.danmakuSheetBusy = false;
                          this.danmakuSheetFeedback = '已重新拉取最新弹幕';
                        }).catch(() => {
                          this.danmakuSheetBusy = false;
                        });
                      }
                    })
                    .onClick(() => {
                      if (this.danmakuSheetBusy) { return; }
                      this.danmakuSheetBusy = true;
                      this.loadDanmakuCommentsByEpisode(this.danmakuEpisodeId, this.videoLoadGeneration, true).then(() => {
                        this.danmakuSheetBusy = false;
                        this.danmakuSheetFeedback = '已重新拉取最新弹幕';
                      }).catch(() => {
                        this.danmakuSheetBusy = false;
                      });
                    })
                }
              }.width('100%')
            }
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor('#18FFFFFF')

            // 开关与透明度/字号/速度滑块
            Row() {
              Text('显示弹幕').fontSize(15).fontColor(Color.White).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.danmakuVisible }).selectedColor(this.accentHex)
                .focusable(this.television)
                .onChange((v: boolean) => {
                  DanmakuPreferencesStore.setEnabled(v);
                  this.danmakuVisible = v;
                  this.danmakuConfigVersion += 1;
                })
            }
            .width('100%')
            .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            .borderRadius(12)
            .border({ width: this.television && this.tvFocusedControl === 'dm_toggle' ? 2.5 : 0, color: Color.White })
            .focusable(this.television)
            .onFocus(() => { this.tvFocusedControl = 'dm_toggle'; })
            .onBlur(() => { if (this.tvFocusedControl === 'dm_toggle') { this.tvFocusedControl = ''; } })
            .onKeyEvent((e: KeyEvent) => {
              if (this.television && this.isTvConfirmKey(e)) {
                e.stopPropagation();
                const nextVal = !this.danmakuVisible;
                DanmakuPreferencesStore.setEnabled(nextVal);
                this.danmakuVisible = nextVal;
                this.danmakuConfigVersion += 1;
              }
            })

            Column({ space: 2 }) {
              Row() {
                Text('不透明度').fontSize(13).fontColor('#CCFFFFFF').layoutWeight(1)
                Text(`${Math.round(this.danmakuOpacity * 100)}%`).fontSize(12).fontColor('#99FFFFFF')
              }.width('100%')
              Slider({ value: Math.round(this.danmakuOpacity * 100), min: 20, max: 100 })
                .selectedColor(this.accentHex)
                .onChange((v: number) => {
                  const next = v / 100;
                  DanmakuPreferencesStore.setOpacity(next);
                  this.danmakuOpacity = DanmakuPreferencesStore.getOpacity();
                  this.danmakuConfigVersion += 1;
                })
            }.width('100%')

            Column({ space: 2 }) {
              Row() {
                Text('字号缩放').fontSize(13).fontColor('#CCFFFFFF').layoutWeight(1)
                Text(`${Math.round(this.danmakuFontScale * 100)}%`).fontSize(12).fontColor('#99FFFFFF')
              }.width('100%')
              Slider({ value: Math.round(this.danmakuFontScale * 100), min: 75, max: 150 })
                .selectedColor(this.accentHex)
                .onChange((v: number) => {
                  DanmakuPreferencesStore.setFontScale(v / 100);
                  this.danmakuFontScale = DanmakuPreferencesStore.getFontScale();
                  this.danmakuConfigVersion += 1;
                })
            }.width('100%')

            Column({ space: 2 }) {
              Row() {
                Text('弹幕速度').fontSize(13).fontColor('#CCFFFFFF').layoutWeight(1)
                Text(`${this.danmakuSpeed.toFixed(1)}x`).fontSize(12).fontColor('#99FFFFFF')
              }.width('100%')
              Slider({ value: Math.round(this.danmakuSpeed * 100), min: 60, max: 160 })
                .selectedColor(this.accentHex)
                .onChange((v: number) => {
                  DanmakuPreferencesStore.setSpeed(v / 100);
                  this.danmakuSpeed = DanmakuPreferencesStore.getSpeed();
                  this.danmakuConfigVersion += 1;
                })
            }.width('100%')

            // 显示区域与同屏上限
            Text('显示区域').fontSize(13).fontColor('#CCFFFFFF').width('100%')
            Row({ space: 8 }) {
              ForEach([0.25, 0.5, 0.75, 1.0], (ratio: number) => {
                Text(ratio === 0.25 ? '1/4屏' : (ratio === 0.5 ? '半屏' : (ratio === 0.75 ? '3/4屏' : '全屏')))
                  .fontSize(12)
                  .fontColor(
                    this.television && this.tvFocusedControl === `dm_area_${ratio}`
                      ? '#0A0C12'
                      : (Math.abs(this.danmakuAreaRatio - ratio) < 0.05 ? Color.White : '#B3FFFFFF')
                  )
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(12)
                  .backgroundColor(
                    this.television && this.tvFocusedControl === `dm_area_${ratio}`
                      ? Color.White
                      : (Math.abs(this.danmakuAreaRatio - ratio) < 0.05 ? this.accentHex : '#22FFFFFF')
                  )
                  .border({ width: this.television && this.tvFocusedControl === `dm_area_${ratio}` ? 2.5 : 0, color: Color.White })
                  .accessibilityText(`弹幕显示区域 ${ratio === 0.25 ? '四分之一屏' : (ratio === 0.5 ? '半屏' : (ratio === 0.75 ? '四分之三屏' : '全屏'))}`)
                  .focusable(this.television)
                  .onFocus(() => { this.tvFocusedControl = `dm_area_${ratio}`; })
                  .onBlur(() => { if (this.tvFocusedControl === `dm_area_${ratio}`) { this.tvFocusedControl = ''; } })
                  .onKeyEvent((e: KeyEvent) => {
                    if (this.television && this.isTvConfirmKey(e)) {
                      e.stopPropagation();
                      DanmakuPreferencesStore.setAreaRatio(ratio);
                      this.danmakuAreaRatio = ratio;
                      this.danmakuConfigVersion += 1;
                    }
                  })
                  .onClick(() => {
                    DanmakuPreferencesStore.setAreaRatio(ratio);
                    this.danmakuAreaRatio = ratio;
                    this.danmakuConfigVersion += 1;
                  })
              }, (r: number) => `area_${r}`)
            }.width('100%')

            Text('同屏弹幕上限').fontSize(13).fontColor('#CCFFFFFF').width('100%')
            Row({ space: 8 }) {
              ForEach([20, 40, 60, 100], (cap: number) => {
                Text(`${cap} 条`)
                  .fontSize(12)
                  .fontColor(
                    this.television && this.tvFocusedControl === `dm_cap_${cap}`
                      ? '#0A0C12'
                      : (this.danmakuMaxOnScreen === cap ? Color.White : '#B3FFFFFF')
                  )
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(12)
                  .backgroundColor(
                    this.television && this.tvFocusedControl === `dm_cap_${cap}`
                      ? Color.White
                      : (this.danmakuMaxOnScreen === cap ? this.accentHex : '#22FFFFFF')
                  )
                  .border({ width: this.television && this.tvFocusedControl === `dm_cap_${cap}` ? 2.5 : 0, color: Color.White })
                  .accessibilityText(`同屏弹幕上限 ${cap} 条`)
                  .focusable(this.television)
                  .onFocus(() => { this.tvFocusedControl = `dm_cap_${cap}`; })
                  .onBlur(() => { if (this.tvFocusedControl === `dm_cap_${cap}`) { this.tvFocusedControl = ''; } })
                  .onKeyEvent((e: KeyEvent) => {
                    if (this.television && this.isTvConfirmKey(e)) {
                      e.stopPropagation();
                      DanmakuPreferencesStore.setMaxOnScreen(cap);
                      this.danmakuMaxOnScreen = cap;
                      this.danmakuConfigVersion += 1;
                    }
                  })
                  .onClick(() => {
                    DanmakuPreferencesStore.setMaxOnScreen(cap);
                    this.danmakuMaxOnScreen = cap;
                    this.danmakuConfigVersion += 1;
                  })
              }, (c: number) => `cap_${c}`)
            }.width('100%')

            // 类型过滤与去重
            Row({ space: 8 }) {
              Text('滚动')
                .fontSize(12)
                .fontColor(this.television && this.tvFocusedControl === 'dm_scroll' ? '#0A0C12' : (this.danmakuAllowScroll ? Color.White : '#88FFFFFF'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.television && this.tvFocusedControl === 'dm_scroll' ? Color.White : (this.danmakuAllowScroll ? this.accentHex : '#22FFFFFF'))
                .border({ width: this.television && this.tvFocusedControl === 'dm_scroll' ? 2.5 : 0, color: Color.White })
                .accessibilityText('切换滚动弹幕')
                .focusable(this.television)
                .onFocus(() => { this.tvFocusedControl = 'dm_scroll'; })
                .onBlur(() => { if (this.tvFocusedControl === 'dm_scroll') { this.tvFocusedControl = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) {
                    e.stopPropagation();
                    this.danmakuAllowScroll = !this.danmakuAllowScroll;
                    DanmakuPreferencesStore.setAllowScroll(this.danmakuAllowScroll);
                    this.rebuildDanmakuTimeline();
                  }
                })
                .onClick(() => {
                  this.danmakuAllowScroll = !this.danmakuAllowScroll;
                  DanmakuPreferencesStore.setAllowScroll(this.danmakuAllowScroll);
                  this.rebuildDanmakuTimeline();
                })
              Text('顶部')
                .fontSize(12)
                .fontColor(this.television && this.tvFocusedControl === 'dm_top' ? '#0A0C12' : (this.danmakuAllowTop ? Color.White : '#88FFFFFF'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.television && this.tvFocusedControl === 'dm_top' ? Color.White : (this.danmakuAllowTop ? this.accentHex : '#22FFFFFF'))
                .border({ width: this.television && this.tvFocusedControl === 'dm_top' ? 2.5 : 0, color: Color.White })
                .accessibilityText('切换顶部弹幕')
                .focusable(this.television)
                .onFocus(() => { this.tvFocusedControl = 'dm_top'; })
                .onBlur(() => { if (this.tvFocusedControl === 'dm_top') { this.tvFocusedControl = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) {
                    e.stopPropagation();
                    this.danmakuAllowTop = !this.danmakuAllowTop;
                    DanmakuPreferencesStore.setAllowTop(this.danmakuAllowTop);
                    this.rebuildDanmakuTimeline();
                  }
                })
                .onClick(() => {
                  this.danmakuAllowTop = !this.danmakuAllowTop;
                  DanmakuPreferencesStore.setAllowTop(this.danmakuAllowTop);
                  this.rebuildDanmakuTimeline();
                })
              Text('底部')
                .fontSize(12)
                .fontColor(this.television && this.tvFocusedControl === 'dm_bottom' ? '#0A0C12' : (this.danmakuAllowBottom ? Color.White : '#88FFFFFF'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.television && this.tvFocusedControl === 'dm_bottom' ? Color.White : (this.danmakuAllowBottom ? this.accentHex : '#22FFFFFF'))
                .border({ width: this.television && this.tvFocusedControl === 'dm_bottom' ? 2.5 : 0, color: Color.White })
                .accessibilityText('切换底部弹幕')
                .focusable(this.television)
                .onFocus(() => { this.tvFocusedControl = 'dm_bottom'; })
                .onBlur(() => { if (this.tvFocusedControl === 'dm_bottom') { this.tvFocusedControl = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) {
                    e.stopPropagation();
                    this.danmakuAllowBottom = !this.danmakuAllowBottom;
                    DanmakuPreferencesStore.setAllowBottom(this.danmakuAllowBottom);
                    this.rebuildDanmakuTimeline();
                  }
                })
                .onClick(() => {
                  this.danmakuAllowBottom = !this.danmakuAllowBottom;
                  DanmakuPreferencesStore.setAllowBottom(this.danmakuAllowBottom);
                  this.rebuildDanmakuTimeline();
                })
              Text('彩色')
                .fontSize(12)
                .fontColor(this.television && this.tvFocusedControl === 'dm_color' ? '#0A0C12' : (this.danmakuAllowColor ? Color.White : '#88FFFFFF'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.television && this.tvFocusedControl === 'dm_color' ? Color.White : (this.danmakuAllowColor ? this.accentHex : '#22FFFFFF'))
                .border({ width: this.television && this.tvFocusedControl === 'dm_color' ? 2.5 : 0, color: Color.White })
                .accessibilityText('切换彩色弹幕')
                .focusable(this.television)
                .onFocus(() => { this.tvFocusedControl = 'dm_color'; })
                .onBlur(() => { if (this.tvFocusedControl === 'dm_color') { this.tvFocusedControl = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) {
                    e.stopPropagation();
                    this.danmakuAllowColor = !this.danmakuAllowColor;
                    DanmakuPreferencesStore.setAllowColor(this.danmakuAllowColor);
                    this.rebuildDanmakuTimeline();
                  }
                })
                .onClick(() => {
                  this.danmakuAllowColor = !this.danmakuAllowColor;
                  DanmakuPreferencesStore.setAllowColor(this.danmakuAllowColor);
                  this.rebuildDanmakuTimeline();
                })
              Text('去重')
                .fontSize(12)
                .fontColor(this.television && this.tvFocusedControl === 'dm_dup' ? '#0A0C12' : (this.danmakuMergeDup ? Color.White : '#88FFFFFF'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.television && this.tvFocusedControl === 'dm_dup' ? Color.White : (this.danmakuMergeDup ? this.accentHex : '#22FFFFFF'))
                .border({ width: this.television && this.tvFocusedControl === 'dm_dup' ? 2.5 : 0, color: Color.White })
                .accessibilityText('切换弹幕去重')
                .focusable(this.television)
                .onFocus(() => { this.tvFocusedControl = 'dm_dup'; })
                .onBlur(() => { if (this.tvFocusedControl === 'dm_dup') { this.tvFocusedControl = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) {
                    e.stopPropagation();
                    this.danmakuMergeDup = !this.danmakuMergeDup;
                    DanmakuPreferencesStore.setMergeDuplicates(this.danmakuMergeDup);
                    this.rebuildDanmakuTimeline();
                  }
                })
                .onClick(() => {
                  this.danmakuMergeDup = !this.danmakuMergeDup;
                  DanmakuPreferencesStore.setMergeDuplicates(this.danmakuMergeDup);
                  this.rebuildDanmakuTimeline();
                })
            }.width('100%')

            // 时间轴偏移微调
            Row() {
              Text(`时间偏移：${this.danmakuShiftMs >= 0 ? '+' : ''}${(this.danmakuShiftMs / 1000).toFixed(1)}s`)
                .fontSize(13).fontColor('#CCFFFFFF').layoutWeight(1)
              if (this.danmakuEpisodeId > 0) {
                Text('保存偏移到服务端')
                  .fontSize(12)
                  .fontColor(this.television && this.tvFocusedControl === 'dm_save_shift' ? '#0A0C12' : this.accentHex)
                  .fontWeight(FontWeight.Bold)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(10)
                  .backgroundColor(this.television && this.tvFocusedControl === 'dm_save_shift' ? Color.White : Color.Transparent)
                  .accessibilityText('保存弹幕时间偏移到服务端')
                  .focusable(this.television)
                  .onFocus(() => { this.tvFocusedControl = 'dm_save_shift'; })
                  .onBlur(() => { if (this.tvFocusedControl === 'dm_save_shift') { this.tvFocusedControl = ''; } })
                  .onKeyEvent((e: KeyEvent) => {
                    if (this.television && this.isTvConfirmKey(e)) {
                      e.stopPropagation();
                      MoviePilotRepository.shared().saveDanmakuBinding({
                        server: this.activeVideoReq.server,
                        itemId: this.activeVideoReq.itemId,
                        tmdbId: this.activeVideoReq.tmdbId,
                        seasonNumber: this.activeVideoReq.seasonNumber,
                        episodeNumber: this.activeVideoReq.episodeNumber,
                        episodeId: this.danmakuEpisodeId,
                        animeId: this.danmakuAnimeId,
                        animeTitle: this.danmakuAnimeTitle,
                        episodeTitle: this.danmakuEpisodeTitle,
                        shiftMs: this.danmakuShiftMs
                      }).then(() => {
                        this.danmakuFromBinding = true;
                        this.danmakuSheetFeedback = '已将时间偏移保存到服务端';
                      }).catch(() => {});
                    }
                  })
                  .onClick(() => {
                    MoviePilotRepository.shared().saveDanmakuBinding({
                      server: this.activeVideoReq.server,
                      itemId: this.activeVideoReq.itemId,
                      tmdbId: this.activeVideoReq.tmdbId,
                      seasonNumber: this.activeVideoReq.seasonNumber,
                      episodeNumber: this.activeVideoReq.episodeNumber,
                      episodeId: this.danmakuEpisodeId,
                      animeId: this.danmakuAnimeId,
                      animeTitle: this.danmakuAnimeTitle,
                      episodeTitle: this.danmakuEpisodeTitle,
                      shiftMs: this.danmakuShiftMs
                    }).then(() => {
                      this.danmakuFromBinding = true;
                      this.danmakuSheetFeedback = '已将时间偏移保存到服务端';
                    }).catch(() => {});
                  })
              }
            }.width('100%')

            Row({ space: 6 }) {
              ForEach([-5000, -1000, -500, 500, 1000, 5000], (delta: number) => {
                Text(`${delta > 0 ? '+' : ''}${delta / 1000}s`)
                  .fontSize(12)
                  .fontColor(this.television && this.tvFocusedControl === `dm_sh_${delta}` ? '#0A0C12' : Color.White)
                  .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                  .borderRadius(10)
                  .backgroundColor(this.television && this.tvFocusedControl === `dm_sh_${delta}` ? Color.White : '#24FFFFFF')
                  .border({ width: this.television && this.tvFocusedControl === `dm_sh_${delta}` ? 2.5 : 0, color: Color.White })
                  .accessibilityText(`弹幕时间偏移 ${delta > 0 ? '+' : ''}${delta / 1000} 秒`)
                  .focusable(this.television)
                  .onFocus(() => { this.tvFocusedControl = `dm_sh_${delta}`; })
                  .onBlur(() => { if (this.tvFocusedControl === `dm_sh_${delta}`) { this.tvFocusedControl = ''; } })
                  .onKeyEvent((e: KeyEvent) => {
                    if (this.television && this.isTvConfirmKey(e)) {
                      e.stopPropagation();
                      this.danmakuShiftMs += delta;
                      this.rebuildDanmakuTimeline();
                    }
                  })
                  .onClick(() => {
                    this.danmakuShiftMs += delta;
                    this.rebuildDanmakuTimeline();
                  })
              }, (d: number) => `sh_${d}`)
            }.width('100%')

            // 关键词屏蔽（左 Label + 右无边框录入行）
            Row({ space: 10 }) {
              Text('屏蔽词')
                .fontSize(14)
                .fontColor(Color.White)
                .flexShrink(0)
              TextInput({ text: this.danmakuKeywordDraft, placeholder: '支持 /正则/' })
                .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(true))
                .layoutWeight(1)
                .textAlign(TextAlign.End)
                .fontSize(14)
                .fontColor(Color.White)
                .placeholderColor('#88FFFFFF')
                .backgroundColor(Color.Transparent)
                .borderRadius(0)
                .padding({ left: 4, right: 0 })
                .onChange((v: string) => { this.danmakuKeywordDraft = v; })
              Text('添加')
                .fontSize(12).fontWeight(FontWeight.Bold).fontColor(Color.White)
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(12).backgroundColor(this.accentHex)
                .onClick(() => {
                  const next = DanmakuPreferencesStore.addBlockKeyword(this.danmakuKeywordDraft);
                  this.danmakuBlockKeywords = next;
                  this.danmakuKeywordDraft = '';
                  this.rebuildDanmakuTimeline();
                })
            }
            .width('100%')
            .constraintSize({ minHeight: 48 })
            .padding({ left: 14, right: 10, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor('#1EFFFFFF')

            if (this.danmakuBlockKeywords.length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.danmakuBlockKeywords, (kw: string) => {
                  Row({ space: 4 }) {
                    Text(kw).fontSize(12).fontColor(Color.White)
                    Text('×').fontSize(12).fontColor('#B3FFFFFF')
                  }
                  .padding({ left: 10, right: 8, top: 5, bottom: 5 })
                  .margin({ right: 6, bottom: 6 })
                  .borderRadius(12)
                  .backgroundColor('#26FFFFFF')
                  .onClick(() => {
                    this.danmakuBlockKeywords = DanmakuPreferencesStore.removeBlockKeyword(kw);
                    this.rebuildDanmakuTimeline();
                  })
                }, (kw: string) => `kw_${kw}`)
              }.width('100%')
            }

            if (this.danmakuSheetFeedback.length > 0) {
              Text(this.danmakuSheetFeedback).fontSize(12).fontColor('#34C759').width('100%')
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 24 })
        }
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')
      } else if (this.activeSheetKind === 'danmakuMatch') {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(15)
              .fontColor(['#99FFFFFF'])
            TextInput({ text: this.danmakuSearchQuery, placeholder: '输入作品名搜索弹幕' })
              .keyboardAppearance(HarmonyDynamicLight.keyboardAppearance(true))
              .layoutWeight(1)
              .fontSize(14)
              .fontColor(Color.White)
              .placeholderColor('#88FFFFFF')
              .backgroundColor(Color.Transparent)
              .borderRadius(0)
              .padding({ left: 0, right: 0 })
              .onChange((v: string) => { this.danmakuSearchQuery = v; })
              .onSubmit(() => this.triggerDanmakuSearch())
            Text('搜索')
              .fontSize(12).fontWeight(FontWeight.Bold).fontColor(Color.White)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(12).backgroundColor(this.accentHex)
              .onClick(() => this.triggerDanmakuSearch())
          }
          .width('100%')
          .constraintSize({ minHeight: 46 })
          .padding({ left: 14, right: 8, top: 5, bottom: 5 })
          .borderRadius(14)
          .backgroundColor('#1EFFFFFF')

          if (this.danmakuFromBinding) {
            Row() {
              Text('当前为手动绑定状态').fontSize(12).fontColor('#99FFFFFF').layoutWeight(1)
              Text('解绑并恢复自动匹配')
                .fontSize(12).fontColor('#FF6B6B').fontWeight(FontWeight.Bold)
                .onClick(() => {
                  MoviePilotRepository.shared().deleteDanmakuBinding({
                    server: this.activeVideoReq.server,
                    itemId: this.activeVideoReq.itemId,
                    tmdbId: this.activeVideoReq.tmdbId,
                    seasonNumber: this.activeVideoReq.seasonNumber,
                    episodeNumber: this.activeVideoReq.episodeNumber
                  }).then(() => {
                    this.showPlayerSheet = false;
                    this.showTransientHud('checkmark', '已解除手动绑定');
                    this.loadDanmakuForRequest(this.activeVideoReq, this.videoLoadGeneration).catch(() => {});
                  }).catch(() => {});
                })
            }.width('100%')
          }

          if (this.danmakuSearchLoading) {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color(this.accentHex)
              Text('正在搜索弹幕库…').fontSize(13).fontColor('#99FFFFFF')
            }.width('100%').padding({ top: 12 })
          } else if (this.danmakuSearchError.length > 0) {
            Text(this.danmakuSearchError).fontSize(12).fontColor('#FF8A80').width('100%')
          }

          if (this.danmakuActiveBangumi) {
            Row({ space: 8 }) {
              Text('← 返回作品列表')
                .fontSize(12).fontColor(this.accentHex).fontWeight(FontWeight.Bold)
                .onClick(() => { this.danmakuActiveBangumi = null; })
              Text(this.danmakuActiveBangumi.animeTitle)
                .fontSize(14).fontColor(Color.White).fontWeight(FontWeight.Bold)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }.width('100%')

            List({ space: 8 }) {
              ForEach(this.danmakuActiveBangumi.episodes, (ep: MpDanmakuEpisodeCandidate) => {
                ListItem() {
                  Row() {
                    Text(ep.episodeTitle || `第 ${ep.episodeNumber ?? ep.episodeId} 集`)
                      .fontSize(14).fontColor(Color.White).layoutWeight(1)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text('选用').fontSize(12).fontColor(this.accentHex).fontWeight(FontWeight.Bold)
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                  .borderRadius(12)
                  .backgroundColor('#18FFFFFF')
                  .onClick(() => this.selectDanmakuCandidate(ep))
                }
              }, (ep: MpDanmakuEpisodeCandidate) => `bg_ep_${ep.episodeId}`)
            }.width('100%').layoutWeight(1)
          } else if (this.danmakuSearchResults.length > 0) {
            List({ space: 8 }) {
              ForEach(this.danmakuSearchResults, (anime: MpDanmakuAnimeSearchItem) => {
                ListItem() {
                  Column({ space: 3 }) {
                    Text(anime.animeTitle)
                      .fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                    Text(`${anime.animeType ?? '作品'}${anime.episodeCount ? ' · ' + anime.episodeCount + ' 集' : ''}`)
                      .fontSize(12).fontColor('#99FFFFFF').width('100%')
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                  .borderRadius(12)
                  .backgroundColor('#18FFFFFF')
                  .onClick(() => {
                    if (anime.episodes.length > 0) {
                      this.danmakuActiveBangumi = {
                        animeId: anime.animeId,
                        animeTitle: anime.animeTitle,
                        animeType: anime.animeType,
                        episodes: anime.episodes
                      };
                    } else {
                      this.danmakuSearchLoading = true;
                      MoviePilotRepository.shared().fetchDanmakuBangumi(anime.animeId).then((bg: MpDanmakuBangumi) => {
                        this.danmakuActiveBangumi = bg;
                        this.danmakuSearchLoading = false;
                      }).catch((err: Error) => {
                        this.danmakuSearchError = err.message || '加载分集列表失败';
                        this.danmakuSearchLoading = false;
                      });
                    }
                  })
                }
              }, (a: MpDanmakuAnimeSearchItem) => `an_${a.animeId}`)
            }.width('100%').layoutWeight(1)
          } else if (this.danmakuCandidates.length > 0) {
            Text('自动匹配候选').fontSize(12).fontColor('#99FFFFFF').width('100%')
            List({ space: 8 }) {
              ForEach(this.danmakuCandidates, (cand: MpDanmakuEpisodeCandidate) => {
                ListItem() {
                  Column({ space: 2 }) {
                    Text(cand.animeTitle).fontSize(14).fontColor(Color.White).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                    Text(cand.episodeTitle).fontSize(12).fontColor('#99FFFFFF').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                  .borderRadius(12)
                  .backgroundColor('#18FFFFFF')
                  .onClick(() => this.selectDanmakuCandidate(cand))
                }
              }, (c: MpDanmakuEpisodeCandidate) => `cd_${c.episodeId}`)
            }.width('100%').layoutWeight(1)
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 20 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F2151821')
  }

  /** 使用系统全屏模态隔离播放器的触控手势与遥控器焦点。 */
  @Builder
  private discMenuBuilder() {
    HarmonyDiscMenuView({
      loadMenu: (): Promise<string> => this.loadDiscMenu(),
      onExit: (id: number, message: string): void => this.finishDiscMenu(id, message)
    })
  }

  /** 视频、音频和原盘菜单的统一入口。 */
  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.request.isAudio) {
        this.fullMusicStageBuilder()
      } else {
        // 播放和系统小窗共用 IJK 的画面表面。
        Stack({ alignContent: Alignment.Center }) {
          XComponent({
            id: this.ijkSurfaceId,
            type: XComponentType.SURFACE,
            controller: this.xComponentController,
              libraryname: 'ijkplayer_napi'
          })
            .onLoad((ctx?: object) => {
              if (ctx) {
                this.bindVideoSurface(ctx);
              }
            })
            .width(this.videoSurfaceWidth())
            .height(this.videoSurfaceHeight())
            .backgroundColor(Color.Black)
        }
        .width('100%')
        .height(this.isHoverSplit() ? this.hoverUpperHeightVp() : '100%')
        .position({ x: 0, y: 0 })
        .onAreaChange((_oldArea: Area, newArea: Area) => {
          this.containerW = Number(newArea.width);
          this.containerH = Number(newArea.height);
        })

        // 原生透明弹幕叠加层（置于视频渲染层之上、手势与控制栏之下，完全穿透触摸）
        if (this.videoReadyForControls && this.activeVideoReq.remotePlaylistId === undefined &&
          this.activeVideoReq.danmakuEnabled && !this.isPipActive) {
          HarmonyDanmakuOverlay({
            controller: this.danmakuController,
            danmakuActive: this.danmakuVisible,
            isPlaying: this.isPlaying,
            pipActive: this.isPipActive,
            safeTopVp: Math.max(12, this.safeTopVp),
            configVersion: this.danmakuConfigVersion
          })
            .width('100%')
            .height('100%')
            .hitTestBehavior(HitTestMode.None)
        }

        // 全屏手势捕获层（悬停模式仅覆盖上半屏观影区，避免拦截下半屏控台点击）
        Stack()
          .width('100%')
          .height(this.isHoverSplit() ? this.hoverUpperHeightVp() : '100%')
          .position({ x: 0, y: 0 })
          .backgroundColor('#01000000')
          .onTouch((ev: TouchEvent) => {
            if (ev.touches && ev.touches.length > 0 && ev.touches[0]) {
              this.lastTapLocalX = ev.touches[0].x;
            }
          })
          .gesture(
            GestureGroup(
              GestureMode.Parallel,
              GestureGroup(
                GestureMode.Exclusive,
                TapGesture({ count: 2 })
                  .onAction((ev: GestureEvent) => {
                    this.handleVideoDoubleTap(ev);
                  }),
                TapGesture({ count: 1 })
                  .onAction(() => {
                    this.toggleControlsVisibility();
                  })
              ),
              LongPressGesture({ repeat: false, duration: 450 })
                .onAction(() => {
                  this.handleLongPressStart();
                })
                .onActionEnd(() => {
                  this.handleLongPressEnd();
                })
                .onActionCancel(() => {
                  this.handleLongPressEnd();
                }),
              PanGesture({ fingers: 1, distance: 8 })
                .onActionStart((ev: GestureEvent) => {
                  this.handlePanStart(ev);
                })
                .onActionUpdate((ev: GestureEvent) => {
                  this.handlePanUpdate(ev);
                })
                .onActionEnd(() => {
                  this.handlePanEnd();
                })
                .onActionCancel(() => {
                  this.handlePanEnd(true);
                })
            )
          )

        // 实时字幕浮层（控制栏展开时自动上移避让）
        if (this.videoReadyForControls && (this.activeSubtitleText.length > 0 || this.secondSubText.length > 0) && this.selectedSubId !== 'off') {
          Column() {
            Text(this.activeSubtitleText + (this.activeSubtitleText && this.secondSubText ? '\n' : '') + this.secondSubText)
              .fontSize(Math.round((this.effectiveLandscape() ? 18 : 15) * this.subtitleScalePref))
              .fontFamily(this.subtitleFontFamilies)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .textAlign(TextAlign.Center)
              .lineHeight(Math.round((this.effectiveLandscape() ? 25 : 21) * this.subtitleScalePref))
              .textShadow({ radius: 4, color: '#E6000000', offsetX: 0, offsetY: 1 })
              .padding({ left: 14, right: 14, top: 6, bottom: 6 })
              .borderRadius(10)
              .backgroundColor('#AD000000')
          }
          .constraintSize({ maxWidth: '86%' })
          .position({
            left: '7%',
            bottom: this.isHoverSplit()
              ? Math.max(12, this.windowHeightVp - this.hoverUpperHeightVp() + 12)
              : ((this.controlsVisible && !this.isLocked)
                ? Math.max(96, this.safeBottomVp + (this.isShortLandscape() ? 78 : 96))
                : Math.max(24, this.safeBottomVp + 16))
          })
          .width('86%')
          .alignItems(HorizontalAlign.Center)
          .hitTestBehavior(HitTestMode.None)
        }

        // 外挂字幕慢速加载（如实时字体子集化）非阻塞状态提示
        if (this.videoReadyForControls && this.isSubtitleLoading && !this.isPipActive && !this.isLongPressBoosting) {
          Row({ space: 8 }) {
            LoadingProgress()
              .width(15)
              .height(15)
              .color(this.accentHex)
            Text('正在加载字幕…')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(18)
          .clip(true)
          .attributeModifier(new HarmonySurfaceModifier(true, 'pill', 18, this.accentHex, false, this.dynamicLight))
          .position({ x: '50%', top: Math.max(18, this.safeTopVp + 10) })
          .markAnchor({ x: '50%', y: 0 })
          .hitTestBehavior(HitTestMode.None)
        }

        // 长按 2.0x 倍速悬浮指示条
        if (this.videoReadyForControls && this.isLongPressBoosting) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.fast_forward'))
              .fontSize(15)
              .fontColor([this.accentHex])
            Text('2.0x 倍速播放中')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
          }
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(18)
          .backgroundColor('#CC141824')
          .border({ width: 0.6, color: '#33FFFFFF', radius: 18 })
          .position({ x: '50%', top: Math.max(18, this.safeTopVp + 10) })
          .markAnchor({ x: '50%', y: 0 })
          .hitTestBehavior(HitTestMode.None)
        }

        // 断点续播提示胶囊（6 秒自动消隐，支持一键从头开始）
        if (this.videoReadyForControls && this.resumeBannerText.length > 0 && !this.isLocked) {
          Row({ space: 10 }) {
            Text(this.resumeBannerText)
              .fontSize(12)
              .fontColor('#E6FFFFFF')
            Text('从头开始')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.television && this.tvFocusedControl === 'resume_restart' ? '#0A0C12' : this.accentHex)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(12)
              .backgroundColor(this.television && this.tvFocusedControl === 'resume_restart' ? Color.White : '#1FFFFFFF')
              .border({
                width: this.television && this.tvFocusedControl === 'resume_restart' ? 2.5 : 0,
                color: Color.White
              })
              .scale({
                x: this.television && this.tvFocusedControl === 'resume_restart' ? 1.05 : 1.0,
                y: this.television && this.tvFocusedControl === 'resume_restart' ? 1.05 : 1.0
              })
              .accessibilityText('从头开始播放')
              .focusable(this.television)
              .onFocus(() => { this.tvFocusedControl = 'resume_restart'; })
              .onBlur(() => { if (this.tvFocusedControl === 'resume_restart') { this.tvFocusedControl = ''; } })
              .onKeyEvent((e: KeyEvent) => {
                if (this.television && this.isTvConfirmKey(e)) {
                  e.stopPropagation();
                  this.handleRestartFromBeginning();
                }
              })
              .onClick(() => this.handleRestartFromBeginning())
          }
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(18)
          .backgroundColor('#D9161A26')
          .border({ width: 0.6, color: '#30FFFFFF', radius: 18 })
          .position({
            left: (this.television ? 48 : 18) + this.safeLeftVp,
            top: this.television ? Math.max(82, this.safeTopVp + 74) : Math.max(60, this.safeTopVp + 52)
          })
        }

        // 手势中央 HUD 浮窗（亮度 / 音量 / 进度预览 / 快进退）
        if (this.videoReadyForControls && this.hudVisible) {
          Row({ space: 8 }) {
            SymbolGlyph(this.hudSymbolResource())
              .fontSize(20)
              .fontColor([Color.White])
            Text(this.hudText)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
          }
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .borderRadius(20)
          .backgroundColor('#CC111520')
          .border({ width: 0.6, color: '#2EFFFFFF', radius: 20 })
          .hitTestBehavior(HitTestMode.None)
        }

        // 5 秒「即将播放下一集」悬浮玻璃卡
        if (this.videoReadyForControls && this.showUpNextCard && this.videoQueueIdx + 1 < this.videoQueue.length && !this.isLocked) {
          Column({ space: 8 }) {
            Text(`即将播放下一集（${this.upNextCountdownSec}s）`)
              .fontSize(12)
              .fontColor('#B3FFFFFF')
            Text(this.videoQueue[this.videoQueueIdx + 1].title)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 10 }) {
              Text('取消')
                .fontSize(12)
                .fontWeight(this.television && this.tvFocusedControl === 'upnext_cancel' ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(this.television && this.tvFocusedControl === 'upnext_cancel' ? '#0A0C12' : '#CCFFFFFF')
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .borderRadius(12)
                .backgroundColor(this.television && this.tvFocusedControl === 'upnext_cancel' ? Color.White : '#26FFFFFF')
                .border({
                  width: this.television && this.tvFocusedControl === 'upnext_cancel' ? 2.5 : 0,
                  color: Color.White
                })
                .scale({
                  x: this.television && this.tvFocusedControl === 'upnext_cancel' ? 1.05 : 1.0,
                  y: this.television && this.tvFocusedControl === 'upnext_cancel' ? 1.05 : 1.0
                })
                .accessibilityText('取消连播下一集')
                .focusable(this.television)
                .onFocus(() => { this.tvFocusedControl = 'upnext_cancel'; })
                .onBlur(() => { if (this.tvFocusedControl === 'upnext_cancel') { this.tvFocusedControl = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) { e.stopPropagation(); this.dismissUpNextCard(); }
                })
                .onClick(() => this.dismissUpNextCard())

              Text('立即播放')
                .id('mp_tv_upnext_play')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.television && this.tvFocusedControl === 'upnext_play' ? '#0A0C12' : Color.White)
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .borderRadius(12)
                .backgroundColor(this.television && this.tvFocusedControl === 'upnext_play' ? Color.White : this.accentHex)
                .border({
                  width: this.television && this.tvFocusedControl === 'upnext_play' ? 2.5 : 0,
                  color: Color.White
                })
                .scale({
                  x: this.television && this.tvFocusedControl === 'upnext_play' ? 1.05 : 1.0,
                  y: this.television && this.tvFocusedControl === 'upnext_play' ? 1.05 : 1.0
                })
                .accessibilityText('立即播放下一集')
                .focusable(this.television)
                .defaultFocus(this.television)
                .onFocus(() => { this.tvFocusedControl = 'upnext_play'; })
                .onBlur(() => { if (this.tvFocusedControl === 'upnext_play') { this.tvFocusedControl = ''; } })
                .onKeyEvent((e: KeyEvent) => {
                  if (this.television && this.isTvConfirmKey(e)) {
                    e.stopPropagation();
                    this.showUpNextCard = false;
                    this.playNextVideoEpisode();
                  }
                })
                .onClick(() => {
                  this.showUpNextCard = false;
                  this.playNextVideoEpisode();
                })
            }
          }
          .width(248)
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .borderRadius(18)
          .backgroundColor('#E6161B28')
          .border({ width: 0.7, color: '#33FFFFFF', radius: 18 })
          .position({
            right: (this.television ? 48 : 18) + this.safeRightVp,
            bottom: this.television ? Math.max(114, this.safeBottomVp + 104) : Math.max(96, this.safeBottomVp + 88)
          })
        }

        // 锁定键位于底部左侧，隐藏其它控制后仍可单击唤出；悬停模式下若已锁定也始终保留解锁入口。
        if (!this.isHoverSplit() && this.videoReadyForControls && this.controlsVisible) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r(this.isLocked ? 'sys.symbol.lock_fill' : 'sys.symbol.lock_open_fill'))
              .fontSize(22).fontColor([Color.White])
          }
          .width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .position({
            left: (this.television ? 48 : 16) + this.safeLeftVp,
            bottom: (this.television ? 28 : 10) + this.safeBottomVp
          })
          .accessibilityText(this.isLocked ? '解锁屏幕控制' : '锁定屏幕控制')
          .onClick(() => this.handleToggleScreenLock())
        }

        if (!this.isHoverSplit() && this.videoReadyForControls && this.controlsVisible && !this.isLocked) {
            // 中央固定三键：快退 10 秒 / 播放暂停 / 快进 10 秒。
            Row({ space: 28 }) {
              Stack() {
                SymbolGlyph($r('sys.symbol.gobackward_10'))
                  .fontSize(22)
                  .fontColor([Color.White])
              }
              .width(54)
              .height(54)
              .borderRadius(27)
              .backgroundColor('#47000000')
              .border({ width: 0.7, color: '#1AFFFFFF', radius: 27 })
              .accessibilityText('快退 10 秒')
              .onClick(() => this.seekVideoRelativeMs(-10000))

              Stack() {
                if (this.isBuffering) {
                  LoadingProgress()
                    .width(34)
                    .height(34)
                    .color(Color.White)
                } else {
                  SymbolGlyph($r(this.isPlaying ? 'sys.symbol.pause_fill' : 'sys.symbol.play_fill'))
                    .fontSize(26)
                    .fontColor([Color.White])
                }
              }
              .width(68)
              .height(68)
              .borderRadius(34)
              .backgroundColor('#47000000')
              .border({ width: 0.7, color: '#1AFFFFFF', radius: 34 })
              .accessibilityText(this.isPlaying ? '暂停' : '播放')
              .onClick(() => this.handleTogglePlay())

              Stack() {
                SymbolGlyph($r('sys.symbol.goforward_10'))
                  .fontSize(22)
                  .fontColor([Color.White])
              }
              .width(54)
              .height(54)
              .borderRadius(27)
              .backgroundColor('#47000000')
              .border({ width: 0.7, color: '#1AFFFFFF', radius: 27 })
              .accessibilityText('快进 10 秒')
              .onClick(() => this.seekVideoRelativeMs(10000))
            }
            .alignItems(VerticalAlign.Center)

        }

        // 视频主控面板（折叠屏悬停模式自动落于折痕下半屏控制台，避免压在物理折痕上）
        if (this.isHoverSplit()) {
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              if (!this.isLocked) {
                this.videoControlIcon($r('sys.symbol.chevron_backward'), '返回', false, () => this.onClose())
              }
              Text(this.displayTitle).fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              Text('悬停观影')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#CCFFFFFF')
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(9)
                .backgroundColor('#33317AF7')
              if (this.videoReadyForControls) {
                this.videoControlIcon(
                  $r(this.isLocked ? 'sys.symbol.lock_fill' : 'sys.symbol.lock_open_fill'),
                  this.isLocked ? '解锁屏幕控制' : '锁定屏幕控制',
                  this.isLocked,
                  () => this.handleToggleScreenLock()
                )
              }
              if (this.videoReadyForControls && !this.isLocked) {
                this.videoControlIcon($r('sys.symbol.dual_view_PIP'), '小窗播放', false, () => this.handleStartManualPip(), this.pipSupported)
                this.videoControlIcon($r('sys.symbol.AI_subtitles'), '字幕', false, () => this.openSheet('subtitles'))
                this.videoControlIcon($r('sys.symbol.waveform'), '音轨', false, () => this.openSheet('audioTracks'))
                this.videoControlIcon($r('sys.symbol.dot_grid_1x2'), '更多播放选项', false, () => this.openSheet('more'))
              }
            }
            .width('100%')

            if (this.videoReadyForControls && this.isLocked) {
              Column({ space: 12 }) {
                Button() {
                  Row({ space: 8 }) {
                    SymbolGlyph($r('sys.symbol.lock_fill')).fontSize(18).fontColor([Color.White])
                    Text('屏幕控制已锁定 · 点按解锁').fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White)
                  }
                }
                .height(44)
                .padding({ left: 20, right: 20 })
                .borderRadius(22)
                .backgroundColor(this.accentHex)
                .accessibilityText('解锁屏幕控制')
                .onClick(() => this.handleToggleScreenLock())
              }
              .width('100%')
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
            } else if (this.videoReadyForControls) {
              this.videoTimelineBuilder()

              Row({ space: 28 }) {
                Stack() {
                  SymbolGlyph($r('sys.symbol.gobackward_10')).fontSize(22).fontColor([Color.White])
                }
                .width(50).height(50).borderRadius(25)
                .backgroundColor('#24FFFFFF')
                .accessibilityText('快退 10 秒')
                .onClick(() => this.seekVideoRelativeMs(-10000))

                Stack() {
                  if (this.isBuffering) {
                    LoadingProgress().width(30).height(30).color(Color.White)
                  } else {
                    SymbolGlyph($r(this.isPlaying ? 'sys.symbol.pause_fill' : 'sys.symbol.play_fill'))
                      .fontSize(26).fontColor([Color.White])
                  }
                }
                .width(64).height(64).borderRadius(32)
                .backgroundColor('#33317AF7')
                .border({ width: 0.8, color: '#55317AF7', radius: 32 })
                .accessibilityText(this.isPlaying ? '暂停' : '播放')
                .onClick(() => this.handleTogglePlay())

                Stack() {
                  SymbolGlyph($r('sys.symbol.goforward_10')).fontSize(22).fontColor([Color.White])
                }
                .width(50).height(50).borderRadius(25)
                .backgroundColor('#24FFFFFF')
                .accessibilityText('快进 10 秒')
                .onClick(() => this.seekVideoRelativeMs(10000))
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .layoutWeight(1)

              Row() {
                this.videoUtilityBuilder()
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
            }
          }
          .width('100%')
          .height(Math.max(120, this.windowHeightVp - this.creaseBottomVp))
          .position({ x: 0, y: this.creaseBottomVp })
          .padding({ left: 18 + this.safeLeftVp, right: 18 + this.safeRightVp, top: 12, bottom: Math.max(14, this.safeBottomVp + 8) })
          .backgroundColor('#F2090B10')
          .border({ width: { top: 0.6 }, color: '#1FFFFFFF' })
        } else if ((this.controlsVisible && !this.isLocked) || !this.videoReadyForControls) {
          Column() {
            // 横屏在右上角外露画面比例、小窗、投屏与更多；竖屏将辅助图标统一折进更多菜单。
            Row({ space: 8 }) {
              this.videoControlIcon($r('sys.symbol.chevron_backward'), '返回', false, () => this.onClose())
              Text(this.displayTitle).fontSize(16).fontWeight(FontWeight.Medium).fontColor(Color.White)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              if (this.videoReadyForControls) {
                if (this.effectiveLandscape()) {
                  this.videoControlIcon($r('sys.symbol.dual_view_PIP'), '小窗播放', false, () => this.handleStartManualPip(), this.pipSupported)
                  this.videoControlIcon($r('sys.symbol.AI_subtitles'), '字幕', false, () => this.openSheet('subtitles'))
                  this.videoControlIcon($r('sys.symbol.waveform'), '音轨', false, () => this.openSheet('audioTracks'))
                }
                this.videoControlIcon($r('sys.symbol.dot_grid_1x2'), '更多播放选项', false, () => this.openSheet('more'))
              }
            }
            .width('100%')
            .padding({
              left: (this.television ? 48 : 16) + this.safeLeftVp,
              right: (this.television ? 48 : 16) + this.safeRightVp,
              top: this.television ? Math.max(28, this.safeTopVp + 20) : Math.max(10, this.safeTopVp + 4),
              bottom: 10
            })
            .linearGradient({ angle: 180, colors: [['#99000000', 0], ['#00000000', 1]] })

            if (this.videoReadyForControls) {
              Blank()

              // 竖屏时间轴独占首行，工具栏次行的左侧由独立锁定按钮占位。
              Column({ space: 4 }) {
                if (this.usesTwoVideoControlRows()) {
                  this.videoTimelineBuilder()
                  Row() {
                    Blank()
                    this.videoUtilityBuilder()
                  }.width('100%').height(44)
                } else {
                  Row({ space: 8 }) {
                    Blank().width(44)
                    Row() { this.videoTimelineBuilder() }.layoutWeight(1)
                    this.videoUtilityBuilder()
                  }.width('100%').height(44).alignItems(VerticalAlign.Center)
                }
              }
              .width('100%')
              .padding({
                left: (this.television ? 48 : 16) + this.safeLeftVp,
                right: (this.television ? 48 : 16) + this.safeRightVp,
                top: 10,
                bottom: (this.television ? 28 : 10) + this.safeBottomVp
              })
              .linearGradient({ angle: 0, colors: [['#A6000000', 0], ['#00000000', 1]] })
            }
          }
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.Transparent)
        }

        if (!this.videoReadyForControls) {
          LoadingProgress()
            .width(40)
            .height(40)
            .color(Color.White)
            .hitTestBehavior(HitTestMode.None)
        }

        if (this.infoMode !== '' && !this.isPipActive && !this.isLocked) {
          PlaybackInfoView({ sample: this.infoSample, splash: this.infoMode === 'splash',
            onClose: () => { this.clearPlaybackInfo(); this.resetControlsAutoHideTimer(); } })
            .padding({ left: this.safeLeftVp, right: this.safeRightVp,
              // 顶部留出顶栏按钮安全高度，配合 PlaybackInfoView 自身 margin 避免遮挡右上角按钮。
              top: this.safeTopVp + (this.infoMode === 'splash' ? 56 : 0),
              bottom: this.safeBottomVp + (this.infoMode === 'splash' ? 60 : 0) })
        }

        // 视频模式使用右侧小巧滑出抽屉替代半屏底部弹窗，不遮挡主要播放画面。
        if (this.videoReadyForControls && !this.isPipActive) {
          this.seekPreview()
        }
        if (this.showPlayerSheet) {
          Stack({ alignContent: Alignment.End }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#47000000')
              .onClick(() => {
                this.showPlayerSheet = false;
                this.resetControlsAutoHideTimer();
              })

            Column() {
              this.playerSheetBuilder()
            }
            .width(
              this.effectiveLandscape()
                ? Math.min(296, Math.max(236, Math.round(this.effectiveAreaWidth() * 0.36)))
                : Math.min(296, Math.max(232, Math.round(this.effectiveAreaWidth() * 0.74)))
            )
            .height(
              this.effectiveLandscape()
                ? Math.max(200, this.effectiveAreaHeight() - this.safeTopVp - this.safeBottomVp - 24)
                : Math.min(440, Math.max(260, Math.round(this.effectiveAreaHeight() * 0.56)))
            )
            .margin({
              right: (this.television ? 48 : 10) + this.safeRightVp,
              top: (this.television ? 28 : 10) + this.safeTopVp,
              bottom: (this.television ? 28 : 10) + this.safeBottomVp
            })
            .borderRadius(18)
            .clip(true)
            .attributeModifier(new HarmonySurfaceModifier(true, 'overlay', 18, this.accentHex, false, this.dynamicLight))
            .transition(TransitionEffect.move(TransitionEdge.END).animation({ duration: 220, curve: Curve.EaseOut }))
            .onClick(() => {})
          }
          .width('100%')
          .height('100%')
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .clip(true)
    .expandSafeArea(
      [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
      [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END]
    )
    .focusable(this.television)
    .defaultFocus(this.television)
    .onKeyEvent((event: KeyEvent) => this.handleRemoteKey(event))
    .bindContentCover(this.showDiscMenu, this.discMenuBuilder(), {
      modalTransition: ModalTransition.NONE,
      onWillDismiss: (action: DismissContentCoverAction) => {
        this.finishDiscMenu(-1, '');
        action.dismiss();
      }
    })
    .bindSheet($$this.showAudioBindSheet, this.playerSheetBuilder(), HarmonyDynamicLight.sheetOptions(true, {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      preferType: HarmonyAdaptiveLayout.sheetPreferType(this.windowWidthVp),
      showClose: false,
      backgroundColor: '#F2151821',
      onDisappear: () => {
        this.showPlayerSheet = false;
        this.resetControlsAutoHideTimer();
      }
    }, this.dynamicLight))
  }
}

/**
 * 鸿蒙全局常驻流体光感悬浮迷你音乐条：
 * - 实时订阅 `HarmonyAudioSession`，展示封面缩略图、曲名/歌手、底部细进度条、播放/暂停、下一曲（队列 > 1 时）与关闭按钮；
 * - 支持跨二级页面持续悬浮，点击平滑展开全屏音乐舞台。
 */
@Component
export struct FloatingMiniMusicBar {
  @StorageLink(HarmonyAppearanceStore.KEY_IS_DARK) isDark: boolean = true;
  @StorageLink(HarmonyAppearanceStore.KEY_ACCENT_HEX) accentHex: string = '#317AF7';
  @StorageLink(HarmonyAppearanceStore.KEY_DYNAMIC_LIGHT) dynamicLight: boolean = true;
  @Prop request: HarmonyPlaybackRequest = { url: '', title: '', subtitle: '', isAudio: true };
  @Prop isPlaying: boolean = true;
  @State private liveTitle: string = '';
  @State private liveSubtitle: string = '';
  @State private liveArtworkUrl: string = '';
  @State private liveCoverPixelMap: image.PixelMap | null = null;
  @State private liveProgress: number = 0;
  @State private livePlaying: boolean = true;
  @State private canSkipNext: boolean = false;

  private audioListener: AudioStateListener = () => {
    this.syncSessionState();
  };

  onTogglePlay: () => void = () => {};
  onExpand: () => void = () => {};
  onClose: () => void = () => {};

  aboutToAppear(): void {
    HarmonyAudioSession.shared().subscribe(this.audioListener);
    this.syncSessionState();
  }

  aboutToDisappear(): void {
    HarmonyAudioSession.shared().unsubscribe(this.audioListener);
  }

  private syncSessionState(): void {
    const sess = HarmonyAudioSession.shared();
    const cur = sess.currentRequest();
    this.liveTitle = (cur && cur.title.length > 0) ? cur.title : this.request.title;
    this.liveSubtitle = (cur && cur.subtitle.length > 0) ? cur.subtitle : this.request.subtitle;
    this.liveArtworkUrl = (cur && cur.artworkUrl) ? cur.artworkUrl : (this.request.artworkUrl ?? '');
    this.liveCoverPixelMap = sess.coverPixelMap();
    this.liveProgress = sess.progressPercent();
    this.livePlaying = sess.hasActiveSession() ? sess.isPlaying() : this.isPlaying;
    this.canSkipNext = sess.canSkipQueue();
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.liveArtworkUrl.length > 0) {
            MpRemoteImage({
              src: this.liveArtworkUrl,
              imgWidth: 40,
              imgHeight: 40,
              imgRadius: 10,
              placeholderColor: HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '33' : '22')
            })
          } else if (this.liveCoverPixelMap) {
            Image(this.liveCoverPixelMap)
              .width(40)
              .height(40)
              .objectFit(ImageFit.Cover)
              .borderRadius(10)
              .clip(true)
          } else {
            SymbolGlyph($r('sys.symbol.music'))
              .fontSize(20)
              .fontColor([this.accentHex])
          }
        }
        .width(40)
        .height(40)
        .borderRadius(10)
        .backgroundColor(HarmonyAppearanceStore.withAlpha(this.accentHex, this.isDark ? '33' : '22'))
        .clip(true)
        .onClick(() => this.onExpand())

        Column({ space: 2 }) {
          Text(this.liveTitle.length > 0 ? this.liveTitle : this.request.title)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(HarmonyThemeColors.primaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.liveSubtitle.length > 0 ? this.liveSubtitle : this.request.subtitle)
            .fontSize(11)
            .fontColor(HarmonyThemeColors.secondaryText(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .onClick(() => this.onExpand())

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r(this.livePlaying ? 'sys.symbol.pause_fill' : 'sys.symbol.play_fill'))
            .fontSize(17)
            .fontColor([HarmonyThemeColors.primaryText(this.isDark)])
        }
        .width(38)
        .height(38)
        .backgroundColor(this.isDark ? '#24FFFFFF' : '#14111827')
        .accessibilityText(this.livePlaying ? '暂停音乐' : '继续播放音乐')
        .onClick(() => this.onTogglePlay())

        if (this.canSkipNext) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.forward_end_fill'))
              .fontSize(15)
              .fontColor([HarmonyThemeColors.primaryText(this.isDark)])
          }
          .width(38)
          .height(38)
          .backgroundColor(this.isDark ? '#1EFFFFFF' : '#0F111827')
          .accessibilityText('下一首')
          .onClick(() => {
            HarmonyAudioSession.shared().playNext(false).catch(() => {});
          })
        }

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([HarmonyThemeColors.secondaryText(this.isDark)])
        }
        .width(38)
        .height(38)
        .backgroundColor(Color.Transparent)
        .accessibilityText('关闭音乐播放')
        .onClick(() => this.onClose())
      }
      .width('100%')
      .padding({ left: 12, right: 8, top: 8, bottom: 7 })

      // 底部纤细播放进度指示条（跟随当前用户强调色与深浅色主题）
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(2.5)
          .backgroundColor(this.isDark ? '#1FFFFFFF' : '#1A111827')
        Row()
          .width(`${Math.min(100, Math.max(0, this.liveProgress)).toFixed(1)}%`)
          .height(2.5)
          .backgroundColor(this.accentHex)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
    }
    .width('92%')
    .constraintSize({ maxWidth: 480 })
    .borderRadius(20)
    .clip(true)
    .attributeModifier(new HarmonySurfaceModifier(this.isDark, 'bar', 20, this.accentHex, true, this.dynamicLight))
  }
}
