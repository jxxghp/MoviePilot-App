import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { common, Want } from '@kit.AbilityKit';
import { window, display } from '@kit.ArkUI';
import { thermal } from '@kit.BasicServicesKit';
import { hidebug } from '@kit.PerformanceAnalysisKit';
import { image } from '@kit.ImageKit';
import {
  PlaybackInfoOptions, PlaybackInformation, PlaybackInfoView,
  PlaybackScaleMode,
  PlaybackPreferencesStore, HarmonySubtitleFonts
} from '@moviepilot/design_system';
import {
  RustCoreBridge,
  MoviePilotRepository,
  MpRemoteImage,
  MpPlaybackChapter,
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
  MultipartPlaybackTimeline,
  expandMultipartPlayback,
  buildPlaybackRequestFromStreamInfo,
  HARMONY_SPEED_ENUMS,
  HARMONY_SPEED_VALUES,
  HARMONY_SPEED_LABELS,
  DEFAULT_AUDIO_SPEED_INDEX,
  BOOST_2X_SPEED_INDEX,
  formatMediaDurationMs,
  formatSignedDeltaSec,
  buildPlaybackResumeKey,
  closeLocalPlaybackStream,
  isChineseLanguageTrack,
  mapExternalSubtitlesToOptions
} from './MediaPlayerModels';
import {
  LyricLineCue,
  SubtitleCue,
  parseSubtitleText,
  findActiveSubtitleText
} from './SubtitleAndLyricsParser';
import { EMBY_LEVELS, EmbyQuality, EmbyDirectSession, EmbyStreamLoader } from './EmbyQuality';
import { HarmonyPipController } from './HarmonyPipController';
import {
  HarmonyAudioSession,
  AudioStateListener,
  OpenedLocalMediaFd,
  attachSourceToAvPlayer,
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

type PlayerSheetKind = 'none' | 'subtitles' | 'audioTracks' | 'speed' | 'queue' | 'engine' | 'cast' | 'danmakuSettings' | 'danmakuMatch' | 'more' | 'chapters' | 'quality';
type PanGestureAxisMode = 'undecided' | 'scrub' | 'brightness' | 'volume';

/**
 * 鸿蒙原生全格式影院视频与全屏音乐播放器（`AVPlayer` + `XComponent` + `PiPWindow` + `HarmonyAudioSession`）：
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
  @StorageLink('mp_playback_auto_pip') @Watch('onAutoPipChanged') autoPipEnabled: boolean = true;
  @StorageLink(PlaybackPreferencesStore.KEY_SUBTITLE_SCALE) subtitleScalePref: number = 1.0;

  @Prop request: HarmonyPlaybackRequest = { url: '', title: '', subtitle: '', isAudio: false };
  @Prop isLandscape: boolean = false;

  @State private activeVideoReq: HarmonyPlaybackRequest = { url: '', title: '', subtitle: '', isAudio: false };
  private didFallbackToProxy: boolean = false;
  @State private activeEngineKind: string = 'native';
  private didAutoFallbackEngine: boolean = false;
  private suppressStopForEngineSwitch: boolean = false;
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
  private infoBufferMs: number = 0;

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

  @State private audioTrackOptions: HarmonyAudioTrackOption[] = [];
  @State private selectedAudioTrackIndex: number = -1;

  // 视频选集与下一集浮卡状态
  @State private videoQueue: HarmonyQueueItem[] = [];
  @State private videoQueueIdx: number = 0;
  @State private showUpNextCard: boolean = false;
  @State private upNextCountdownSec: number = 5;
  private upNextDismissedForCurrent: boolean = false;
  private upNextCountdownTimer: number = -1;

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
  private videoPlayer: media.AVPlayer | null = null;
  private openedVideoFd: OpenedLocalMediaFd | null = null;
  private videoLoadGeneration: number = 0;
  @State private quality: EmbyQuality = EMBY_LEVELS[0];
  @State private qualityNotice: string = '';
  @State private qualityBusy: boolean = false;
  private qualityEpoch: number = 0;
  private encodingDevice: string = '';
  private streamLoader: EmbyStreamLoader | null = null;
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

  private applyPlayerScaleType(): void {
    if (!this.videoPlayer) {
      return;
    }
    try {
      if (this.scaleMode === 'fill') {
        this.videoPlayer.videoScaleType = media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP;
      } else {
        this.videoPlayer.videoScaleType = media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
      }
    } catch {
      // ignore on initial/idle state
    }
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

  /** 循环切换自适应 / 铺满裁剪 / 拉伸填充，不请求屏幕旋转。 */
  private handleToggleAspectFill(): void {
    const next: PlaybackScaleMode =
      this.scaleMode === 'fit' ? 'fill' : (this.scaleMode === 'fill' ? 'stretch' : 'fit');
    this.scaleMode = next;
    PlaybackPreferencesStore.setScaleMode(this.scaleMode);
    this.applyPlayerScaleType();
    const hint =
      this.scaleMode === 'fill'
        ? '画面已铺满裁剪'
        : (this.scaleMode === 'stretch' ? '画面已拉伸填充' : '画面已恢复自适应');
    this.showTransientHud('aspect_ratio', hint);
    this.resetControlsAutoHideTimer();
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
      const audioSess = HarmonyAudioSession.shared();
      audioSess.subscribe(this.audioListener);
      const ctx = this.getUIContext().getHostContext() ?? undefined;
      audioSess.startOrAttach(this.request, ctx);
      this.syncFromAudioSession();
      if ((this.request.lyricsLrc ?? '').length > 0 || (this.request.lyricsUrl ?? '').length > 0) {
        this.showLyricsStage = false;
      }
    } else {
      this.loadSubtitleFontFamilies();
      this.entryWindowOrientation = this.effectiveLandscape()
        ? window.Orientation.LANDSCAPE
        : window.Orientation.PORTRAIT;
      // 手机端视频起播默认进入感应横屏（即使开启方向锁定也能直接横屏），退出自动恢复进入前方向。
      const shortSide = Math.min(this.effectiveAreaWidth(), this.effectiveAreaHeight());
      if (shortSide < 600 && !this.effectiveLandscape()) {
        this.orientationOverridden = true;
        this.manualWindowOrientation = window.Orientation.AUTO_ROTATION_LANDSCAPE;
        this.applyWindowOrientation(this.manualWindowOrientation);
      }
      this.applyWindowKeepScreenOn(true);
      this.scaleMode = PlaybackPreferencesStore.getScaleMode();
      this.speedIndex = PlaybackPreferencesStore.speedToIndex(PlaybackPreferencesStore.getDefaultVideoSpeed());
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
    this.subtitleFontLoadGeneration++;
    this.clearPlaybackInfo();
    this.clearControlsAutoHideTimer();
    this.clearResumeBannerTimer();
    this.clearUpNextTimer();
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
        // 画中画小窗运行中：保持底层 AVPlayer 不断流续播，待小窗关闭时再释放
        return;
      }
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

  /** 清理上次播放的内核与画面信息，布局自行使用默认纵横比。 */
  /** 释放旧播放器并移除旧片源的尺寸、缓冲和开播状态。 */
  private releaseVideoPlayerResources(): void {
    this.videoW = 0;
    this.videoH = 0;
    this.infoBufferMs = 0;
    this.infoSplashStarted = false;
    this.stopVideoProgressTimer();
    if (!this.suppressStopForEngineSwitch) {
      this.danmakuController.clearAll();
    }
    this.enhancedPlayer.release();
    const prev = this.videoPlayer;
    this.videoPlayer = null;
    if (prev) {
      try {
        prev.release().catch(() => {});
      } catch {
        // ignore
      }
    }
    const fdHandle = this.openedVideoFd;
    this.openedVideoFd = null;
    closeLocalPlaybackFd(fdHandle);
  }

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
    if (!req) {
      return;
    }
    const pos = posOverrideMs !== undefined ? Math.max(0, Math.round(posOverrideMs)) : this.positionMs;
    if ((trigger === 'pause' || trigger === 'stop') && this.durationMs > 0) {
      const resumeKey = buildPlaybackResumeKey(req);
      if (resumeKey.length > 0) {
        PlaybackPreferencesStore.saveLocalResumeMs(resumeKey, pos, this.durationMs);
      }
    }
    const itemId = (req.itemId ?? '').trim();
    const server = (req.server ?? '').trim();
    if (itemId.length === 0 || server.length === 0 || itemId.startsWith('file.') || itemId.startsWith('file:')) {
      return;
    }
    const audioIdx = this.selectedAudioTrackIndex >= 0 ? this.selectedAudioTrackIndex : null;
    const subIdx = this.resolveCurrentSubtitleStreamIndex();
    const decision = this.videoSyncTracker.step(trigger, pos, this.durationMs, isPaused, audioIdx, subIdx);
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
      this.durationMs,
      audioIdx,
      subIdx,
      this.streamLoader ? 'Transcode' : 'DirectPlay'
    );
  }

  private clearResumeBannerTimer(): void {
    if (this.resumeBannerTimer !== -1) {
      clearTimeout(this.resumeBannerTimer);
      this.resumeBannerTimer = -1;
    }
  }

  private showResumeBanner(resumeMs: number): void {
    this.resumeBannerText = `已从 ${formatMediaDurationMs(resumeMs)} 续播`;
    this.clearResumeBannerTimer();
    this.resumeBannerTimer = setTimeout(() => {
      this.resumeBannerText = '';
    }, 6000);
  }

  private handleRestartFromBeginning(): void {
    this.resumeBannerText = '';
    this.clearResumeBannerTimer();
    const key = buildPlaybackResumeKey(this.activeVideoReq);
    if (key.length > 0) {
      PlaybackPreferencesStore.clearLocalResumeMs(key);
    }
    this.seekVideoMs(0);
  }

  private clearUpNextTimer(): void {
    if (this.upNextCountdownTimer !== -1) {
      clearInterval(this.upNextCountdownTimer);
      this.upNextCountdownTimer = -1;
    }
  }

  private checkUpNextTrigger(): void {
    if (
      this.request.isAudio ||
      this.upNextDismissedForCurrent ||
      this.showUpNextCard ||
      this.videoQueue.length <= 1 ||
      this.videoQueueIdx + 1 >= this.videoQueue.length ||
      this.durationMs < 20000
    ) {
      return;
    }
    const remainingMs = this.durationMs - this.positionMs;
    const ratio = this.positionMs / this.durationMs;
    if (ratio >= 0.93 || remainingMs <= 3500) {
      this.showUpNextCard = true;
      this.upNextCountdownSec = 5;
      this.clearUpNextTimer();
      this.upNextCountdownTimer = setInterval(() => {
        if (!this.showUpNextCard) {
          this.clearUpNextTimer();
          return;
        }
        if (this.upNextCountdownSec <= 1) {
          this.clearUpNextTimer();
          this.showUpNextCard = false;
          this.playNextVideoEpisode();
        } else {
          this.upNextCountdownSec -= 1;
        }
      }, 1000);
    }
  }

  private dismissUpNextCard(): void {
    this.upNextDismissedForCurrent = true;
    this.showUpNextCard = false;
    this.clearUpNextTimer();
  }

  /** 让尚未返回的换流清单失效，防止覆盖切集或退出后的界面。 */
  private invalidateQuality(): void {
    this.qualityEpoch++;
    this.qualityBusy = false;
  }

  /** 结束旧播放器对应的转码，不触碰同一设备上的其他播放会话。 */
  private stopEncoding(): void {
    if (!this.streamLoader) { return; }
    this.streamLoader.close();
    this.streamLoader = null;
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
    if (this.qualityBusy || this.quality.height === level.height || this.viewDisappeared || this.isPipActive) { return; }
    const previous = EmbyDirectSession.from(this.activeVideoReq);
    if (!previous) { return; }
    if (level.height > 0 && !EmbyStreamLoader.supported()) {
      this.qualityNotice = '切换画质需要 HarmonyOS API 18 或更高版本';
      return;
    }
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
        this.streamLoader = new EmbyStreamLoader(session);
      }
      this.quality = level;
      this.suppressStopForEngineSwitch = session === previous;
      await this.initVideoPlayer(session.original, position, 'native', this.isPlaying, true);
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
    if (!this.streamLoader) { return false; }
    const position = this.positionMs;
    this.qualityNotice = this.quality.height.toString() + 'p 加载失败，已切回原画';
    this.invalidateQuality();
    this.stopEncoding();
    this.showTransientHud('xmark', this.qualityNotice);
    this.suppressStopForEngineSwitch = true;
    this.initVideoPlayer(this.activeVideoReq, position, 'native', this.isPlaying, true).catch(() => {});
    return true;
  }

  /** 根据当前实际播放方式显示路由说明。 */
  private routeSummaryLabel(): string {
    if (this.streamLoader) { return 'Emby 转码 · HLS'; }
    if (this.activeRouteKind === 'server_lan') { return '直流播放 · 局域网直连'; }
    if (this.activeRouteKind === 'server_wan') { return '直流播放 · 外网直连'; }
    if (this.activeRouteKind === 'strm_direct') { return '直流播放 · STRM 直链'; }
    if (this.activeRouteKind === 'mp_proxy') { return '非直流播放 · 后台中转'; }
    return '';
  }

  /** 播放器内一键热切换内核：保留当前进度与 `play_session_id`，绝不向媒体服务器发送 `stopped`。 */
  private switchVideoEngine(target: string, notice?: string): void {
    const normalized = target === 'enhanced' ? 'enhanced' : 'native';
    if (this.request.isAudio || normalized === this.activeEngineKind) {
      return;
    }
    this.invalidateQuality();
    if (this.streamLoader) { notice = '切换内核，已恢复原画'; this.stopEncoding(); }
    const carryMs = Math.max(0, this.positionMs);
    this.suppressStopForEngineSwitch = true;
    this.showTransientHud('waveform', notice ?? `已切换至 ${normalized === 'enhanced' ? 'IJK 增强内核' : 'AVPlayer 原生'}`);
    this.initVideoPlayer(this.activeVideoReq, carryMs, normalized, this.isPlaying, true).catch(() => {});
  }

  /** 光盘硬解时钟已推进但未输出首帧时，沿用当前光盘流并在同一位置切至软解。 */
  private retryBluRayUsingSoftwareDecode(req: HarmonyPlaybackRequest, startMs: number, positionMs: number): boolean {
    const duration = req.bluRayDurationMs;
    if (duration === undefined || positionMs - startMs < 1600 || positionMs >= duration - 500 ||
      this.enhancedPlayer.hasRenderedVideo()) {
      return false;
    }
    this.suppressStopForEngineSwitch = true;
    this.initVideoPlayer(req, positionMs, 'enhanced', true, true, true).catch(() => {});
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
      const fallbackReq: HarmonyPlaybackRequest = {
        url: nextRoute.url,
        headers: nextHeaders,
        proxyFallbackUrl: req.proxyFallbackUrl,
        proxyFallbackHeaders: req.proxyFallbackHeaders,
        activeRouteKind: nextRoute.kind,
        fallbackRoutes: fallbacks,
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
        playSessionId: req.playSessionId,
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
        initialPositionMsOverride: req.initialPositionMsOverride
      };
      this.initVideoPlayer(fallbackReq, undefined, this.activeEngineKind).catch(() => {});
      return true;
    }
    return false;
  }

  /** 综合字幕与偏好选择受支持的视频内核。 */
  private resolveVideoEngineForRequest(req: HarmonyPlaybackRequest, engineOverride?: string): string {
    if (engineOverride === 'native' || engineOverride === 'enhanced') {
      return engineOverride;
    }
    if (req.bluRayDurationMs !== undefined) { return 'enhanced'; }
    const hasAssOrPgs = (req.subtitles ?? []).some((s: HarmonySubtitleOption) => {
      const probe = `${s.format ?? ''} ${s.url ?? ''}`.toLowerCase();
      return probe.includes('ass') || probe.includes('ssa') || probe.includes('pgs') || probe.includes('sup');
    });
    const plan = RustCoreBridge.resolvePlaybackEngine({
      platform: 'harmony',
      preferred: PlaybackPreferencesStore.getVideoEngine(),
      is_audio: false,
      decode_force_software: PlaybackPreferencesStore.getDecodeMode() === 'sw_force',
      has_enhanced_engine: true,
      has_legacy_engine: false,
      url_or_filename: (req.fdPath && req.fdPath.length > 0) ? req.fdPath : req.url,
      has_ass_or_pgs_subtitle: hasAssOrPgs,
      ignore_ass_style: PlaybackPreferencesStore.getIgnoreAssStyle()
    });
    return plan.primary === 'enhanced' ? 'enhanced' : 'native';
  }

  /** 初始化选定的视频内核，并在加载或切核期间收起所有播放操作。 */
  private async initVideoPlayer(
    incoming: HarmonyPlaybackRequest,
    startPosOverrideMs?: number,
    engineOverride?: string,
    autoPlay: boolean = true,
    keepSession: boolean = false,
    softwareDecodeRetry: boolean = false
  ): Promise<void> {
    if (!keepSession) {
      this.invalidateQuality();
      this.stopEncoding();
      this.encodingDevice = '';
      this.qualityNotice = '';
    }
    const gen = ++this.videoLoadGeneration;
    this.clearPlaybackInfo();
    const req = keepSession ? incoming : await expandMultipartPlayback(incoming);
    if (gen !== this.videoLoadGeneration) { return; }
    if (!req) { this.isBuffering = false; this.showTransientHud('xmark', '无法读取分段播放信息'); return; }
    this.videoQueue = req.queue ?? [];
    this.videoQueueIdx = req.queueIndex ?? 0;
    startPosOverrideMs = startPosOverrideMs ?? req.initialPositionMsOverride;
    const isHotSwitch = this.suppressStopForEngineSwitch;
    this.videoLoadFailed = false;
    this.videoReadyForControls = false;
    this.controlsVisible = true;
    this.syncImmersiveSystemBars(true);
    this.releaseVideoPlayerResources();
    this.suppressStopForEngineSwitch = false;
    if (!isHotSwitch) {
      this.didAutoFallbackEngine = false;
      this.videoSyncTracker.reset(req.playSessionId ?? '');
      this.videoStartedSent = false;
      this.videoProgressTickCount = 0;
    }

    const resolvedEngine = this.resolveVideoEngineForRequest(req, engineOverride);
    this.activeEngineKind = resolvedEngine;

    this.activeVideoReq = req;
    this.activeRouteKind = req.activeRouteKind ?? '';
    this.activeRouteServer = req.server ?? '';
    this.displayTitle = req.title;
    this.displaySubtitle = req.subtitle;
    this.displayArtworkUrl = req.artworkUrl ?? '';
    const carriedStartMs = startPosOverrideMs !== undefined ? Math.max(0, startPosOverrideMs) : 0;
    this.positionMs = carriedStartMs;
    if (!isHotSwitch) {
      this.durationMs = req.bluRayDurationMs ?? 0;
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
      this.subtitleOptions = req.subtitles ? req.subtitles.slice() : [];
      this.showUpNextCard = false;
      this.upNextDismissedForCurrent = false;
      this.resumeBannerText = '';
      this.clearUpNextTimer();
      this.clearResumeBannerTimer();
      this.loadDanmakuForRequest(req, gen).catch(() => {});
    }
    this.isBuffering = true;
    this.isPlaying = autoPlay;

    if (resolvedEngine === 'enhanced') {
      const localResume = PlaybackPreferencesStore.getLocalResumeMs(buildPlaybackResumeKey(req));
      const initialResumeMs = startPosOverrideMs !== undefined
        ? carriedStartMs
        : Math.max(localResume, req.resumePositionMs ?? 0);
      const effectiveStartMs = initialResumeMs > 30000 || startPosOverrideMs !== undefined ? initialResumeMs : 0;
      const targetUrl = (req.fdPath && req.fdPath.length > 0) ? req.fdPath : req.url;
      const cfg: EnhancedLoadConfig = {
        url: targetUrl,
        headers: req.headers ?? {},
        startPositionMs: effectiveStartMs,
        autoPlay: autoPlay,
        speed: HARMONY_SPEED_VALUES[this.speedIndex] ?? 1.0,
        forceSoftwareDecode: softwareDecodeRetry || PlaybackPreferencesStore.getDecodeMode() === 'sw_force',
        largeBuffer: PlaybackPreferencesStore.getBufferProfile() === 'large'
      };
      this.enhancedPlayer.load(cfg, {
        onPrepared: (durMs: number) => {
          if (gen !== this.videoLoadGeneration) { return; }
          this.videoReadyForControls = true;
          this.isBuffering = false;
          this.isPlaying = autoPlay;
          if (durMs > 0 && req.bluRayDurationMs === undefined) {
            this.durationMs = durMs;
          }
          if (!isHotSwitch && effectiveStartMs > 30000) {
            this.showResumeBanner(effectiveStartMs);
          }
          this.startVideoProgressTimer();
          if (autoPlay) { this.dispatchVideoSync(this.videoStartedSent ? 'resume' : 'start', false); }
          this.resetControlsAutoHideTimer();
          if (!isHotSwitch && this.subtitleOptions.length > 0 && !req.disableSubtitles) {
            this.applyInitialExternalSubtitleForEnhanced(req);
          }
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
          if (gen !== this.videoLoadGeneration) { return; }
          if (playing && !cfg.forceSoftwareDecode && !this.isDraggingSlider &&
            this.panMode !== 'scrub' && this.retryBluRayUsingSoftwareDecode(req, effectiveStartMs, posMs)) {
            return;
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
          if (this.activeSubIsExternal && this.selectedSubId !== 'off') {
            this.activeSubtitleText = findActiveSubtitleText(this.externalSubCues, this.positionMs);
          }
          this.syncDanmakuClock(this.positionMs, playing);
          this.checkUpNextTrigger();
        },
        onTimedText: (text: string) => {
          if (gen !== this.videoLoadGeneration) { return; }
          if (!this.activeSubIsExternal && this.selectedSubId !== 'off') {
            this.activeSubtitleText = text;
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
          if (!this.upNextDismissedForCurrent && this.videoQueueIdx + 1 < this.videoQueue.length) {
            this.clearUpNextTimer();
            this.showUpNextCard = false;
            this.playNextVideoEpisode();
          } else {
            this.controlsVisible = true;
            this.syncImmersiveSystemBars(true);
          }
        },
        onError: () => {
          if (gen !== this.videoLoadGeneration) { return; }
          const isStartupFailure = !this.videoStartedSent || this.positionMs <= 3000;
          if (isStartupFailure && this.tryFallbackVideoRoute(req)) {
            return;
          }
          if (
            PlaybackPreferencesStore.getVideoEngine() === 'auto' &&
            !this.didAutoFallbackEngine &&
            isStartupFailure
          ) {
            this.didAutoFallbackEngine = true;
            this.switchVideoEngine('native', '已自动切换至 AVPlayer 原生内核');
            return;
          }
          this.videoLoadFailed = true;
          this.videoReadyForControls = true;
          this.isBuffering = false;
          this.isPlaying = false;
          this.stopVideoProgressTimer();
          this.showTransientHud('xmark', '无法加载当前媒体流，请在右上角菜单切换内核重试');
        }
      });
      return;
    }

    try {
      const player = await media.createAVPlayer();
      if (gen !== this.videoLoadGeneration) {
        try { await player.release(); } catch { /* ignore */ }
        return;
      }
      this.videoPlayer = player;
      let awaitingInitialSeek: boolean = false;
      let preparedPlaybackStarted: boolean = false;

      /** 初始定位完成后才兑现播放意图，避免准备阶段输出片头。 */
      const startPreparedPlayback = (): void => {
        if (gen !== this.videoLoadGeneration || awaitingInitialSeek || preparedPlaybackStarted || this.videoLoadFailed) {
          return;
        }
        if (!this.isPlaying) { this.videoReadyForControls = true; this.isBuffering = false; return; }
        preparedPlaybackStarted = true;
        this.videoReadyForControls = true;
        player.play().catch(() => {});
        this.isPlaying = true;
        this.pipController.updatePlayState(true);
        this.startVideoProgressTimer();
        this.resetControlsAutoHideTimer();
      };

      player.on('seekDone', (position: number) => {
        if (gen !== this.videoLoadGeneration || !awaitingInitialSeek) { return; }
        awaitingInitialSeek = false;
        this.positionMs = Math.max(0, position);
        this.isBuffering = false;
        startPreparedPlayback();
      });

      player.on('videoSizeChange', (w: number, h: number) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (w > 0 && h > 0) {
          this.videoW = w;
          this.videoH = h;
          this.pipController.updateVideoSize(w, h);
        }
      });

      player.on('durationUpdate', (dur: number) => {
        if (gen !== this.videoLoadGeneration) { return; }
        this.durationMs = req.bluRayDurationMs ?? Math.max(0, dur);
      });

      player.on('bufferingUpdate', (infoType: media.BufferingInfoType, _val: number) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (infoType === media.BufferingInfoType.CACHED_DURATION) {
          this.infoBufferMs = _val;
        } else if (infoType === media.BufferingInfoType.BUFFERING_START) {
          this.isBuffering = true;
        } else if (infoType === media.BufferingInfoType.BUFFERING_END) {
          this.isBuffering = false;
        }
      });

      player.on('subtitleUpdate', (info: media.SubtitleInfo) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (!this.activeSubIsExternal && this.selectedSubId !== 'off') {
          this.activeSubtitleText = (info.text ?? '').trim();
        }
      });

      player.on('audioInterrupt', (ev: audio.InterruptEvent) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (ev.forceType === audio.InterruptForceType.INTERRUPT_FORCE) {
          if (
            ev.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
            ev.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP
          ) {
            this.interruptedVideoWhilePlaying = this.isPlaying;
            this.setVideoPlaying(false);
          }
        } else if (ev.hintType === audio.InterruptHint.INTERRUPT_HINT_RESUME && this.interruptedVideoWhilePlaying) {
          this.interruptedVideoWhilePlaying = false;
          this.setVideoPlaying(true);
        }
      });

      player.on('audioOutputDeviceChangeWithInfo', (info: audio.AudioStreamDeviceChangeInfo) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (info.changeReason === audio.AudioStreamDeviceChangeReason.REASON_OLD_DEVICE_UNAVAILABLE && this.isPlaying) {
          this.setVideoPlaying(false);
        }
      });

      player.on('timeUpdate', (time: number) => {
        if (gen !== this.videoLoadGeneration || awaitingInitialSeek) { return; }
        if (!this.isDraggingSlider && this.panMode !== 'scrub') {
          this.positionMs = Math.max(0, time);
          if (this.durationMs > 0) {
            this.progress = Math.min(100, Math.max(0, (this.positionMs / this.durationMs) * 100));
          }
        }
        if (this.activeSubIsExternal && this.selectedSubId !== 'off') {
          this.activeSubtitleText = findActiveSubtitleText(this.externalSubCues, this.positionMs);
        }
        this.syncDanmakuClock(this.positionMs, this.isPlaying);
        this.checkUpNextTrigger();
      });

      player.on('error', () => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (this.recoverQuality()) { return; }
        const isStartupFailure = !this.videoStartedSent || this.positionMs <= 3000;
        if (isStartupFailure) {
          if (this.tryFallbackVideoRoute(req)) {
            return;
          }
          if (!this.didAutoFallbackEngine) {
            this.didAutoFallbackEngine = true;
            this.switchVideoEngine('enhanced', '当前格式不兼容，已自动切换至 IJK 增强内核');
            return;
          }
        }
        this.videoLoadFailed = true;
        this.videoReadyForControls = true;
        this.isBuffering = false;
        this.isPlaying = false;
        this.stopVideoProgressTimer();
        this.showTransientHud('xmark', '无法加载当前媒体流，请在右上角菜单切换内核重试');
      });

      player.on('stateChange', (state: string) => {
        if (gen !== this.videoLoadGeneration) { return; }
        if (state === 'initialized') {
          try {
            const surfaceId = this.xComponentController.getXComponentSurfaceId();
            if (surfaceId && surfaceId.length > 0) {
              player.surfaceId = surfaceId;
            }
          } catch {
            // ignore in headless preview
          }
          player.prepare().catch(() => {
            if (gen === this.videoLoadGeneration) { this.recoverQuality(); }
          });
        } else if (state === 'prepared') {
          this.isBuffering = false;
          if (this.durationMs <= 0 && player.duration > 0) {
            this.durationMs = player.duration;
          }
          if (player.width > 0 && player.height > 0) {
            this.videoW = player.width;
            this.videoH = player.height;
          }
          this.applyPlayerScaleType();
          try {
            player.setSpeed(HARMONY_SPEED_ENUMS[this.speedIndex]);
          } catch {
            // ignore
          }

          // 读取内封音轨与字幕轨道并应用播前偏好
          this.inspectTracksAndApplyDefaults(player, req, gen).catch(() => {});

          // 检查热切进度或本地 + 服务端断点续播
          const localResume = PlaybackPreferencesStore.getLocalResumeMs(buildPlaybackResumeKey(req));
          const resumeMs = startPosOverrideMs !== undefined ? carriedStartMs : Math.max(localResume, req.resumePositionMs ?? 0);
          // 首次 seek 是异步操作，必须收到 seekDone 才能开始播放。
          const needsInitialSeek = (startPosOverrideMs !== undefined && resumeMs > 0) ||
            (resumeMs > 30000 && (this.durationMs <= 0 || resumeMs < this.durationMs * 0.95));
          this.attachPipIfSupported();
          if (needsInitialSeek) {
            awaitingInitialSeek = true;
            this.isBuffering = true;
            try {
              player.seek(resumeMs);
              this.positionMs = resumeMs;
              if (this.durationMs > 0) {
                this.progress = Math.min(100, (resumeMs / this.durationMs) * 100);
              }
              if (!isHotSwitch && resumeMs > 30000) {
                this.showResumeBanner(resumeMs);
              }
            } catch {
              awaitingInitialSeek = false;
              if (this.recoverQuality()) { return; }
              this.videoLoadFailed = true;
              this.isBuffering = false;
              this.isPlaying = false;
              this.showTransientHud('xmark', '无法恢复播放位置，请重试');
            }
            return;
          }
          startPreparedPlayback();
        } else if (state === 'playing') {
          this.videoReadyForControls = true;
          this.schedulePlaybackSplash();
          this.isBuffering = false;
          this.isPlaying = true;
          this.pipController.updatePlayState(true);
          this.startVideoProgressTimer();
          this.dispatchVideoSync(this.videoStartedSent ? 'resume' : 'start', false);
          this.resetControlsAutoHideTimer();
        } else if (state === 'paused') {
          this.isPlaying = false;
          this.pipController.updatePlayState(false);
          // 保持 1 秒状态机心跳以支持暂停 12 秒保活与 15 分钟自动释放会话
          this.startVideoProgressTimer();
          this.dispatchVideoSync('pause', true);
          this.clearControlsAutoHideTimer();
        } else if (state === 'completed') {
          this.isPlaying = false;
          this.pipController.updatePlayState(false);
          this.stopVideoProgressTimer();
          const resumeKey = buildPlaybackResumeKey(req);
          if (resumeKey.length > 0) {
            PlaybackPreferencesStore.clearLocalResumeMs(resumeKey);
          }
          this.dispatchVideoSync('finish', true, this.durationMs > 0 ? this.durationMs : this.positionMs);
          if (!this.upNextDismissedForCurrent && this.videoQueueIdx + 1 < this.videoQueue.length) {
            this.clearUpNextTimer();
            this.showUpNextCard = false;
            this.playNextVideoEpisode();
          } else {
            this.controlsVisible = true;
            this.syncImmersiveSystemBars(true);
          }
        }
      });

      const isLargeBuffer = PlaybackPreferencesStore.getBufferProfile() === 'large';
      const strategy: media.PlaybackStrategy = {
        preferredBufferDuration: isLargeBuffer ? 60 : 20,
        // 断点尚未定位完成时不展示准备阶段的片头帧。
        showFirstFrameOnPrepare: false
      };
      if (req.preferredAudioLang && req.preferredAudioLang.length > 0) {
        strategy.preferredAudioLanguage = req.preferredAudioLang;
      }
      if (!req.disableSubtitles && req.preferredSubLang && req.preferredSubLang.length > 0) {
        strategy.preferredSubtitleLanguage = req.preferredSubLang;
      }

      if (this.streamLoader) {
        const direct = EmbyDirectSession.from(req);
        if (!direct) { throw new Error('缺少直连信息'); }
        await player.setMediaSource(this.streamLoader.source(direct.playlist(this.quality, this.encodingDevice)), strategy);
        return;
      }
      const opened = await attachSourceToAvPlayer(player, req, strategy);
      if (gen !== this.videoLoadGeneration) {
        closeLocalPlaybackFd(opened);
        return;
      }
      this.openedVideoFd = opened;
    } catch {
      if (gen !== this.videoLoadGeneration || this.recoverQuality()) { return; }
      this.videoLoadFailed = true;
      this.videoReadyForControls = true;
      this.showTransientHud('xmark', '无法加载当前媒体流，请切换内核重试');
      this.isBuffering = false;
      this.isPlaying = false;
    }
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
          this.danmakuConfigVersion += 1;
          if (stoppedWithoutRestore && this.viewDisappeared) {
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

  private async inspectTracksAndApplyDefaults(
    player: media.AVPlayer,
    req: HarmonyPlaybackRequest,
    gen: number
  ): Promise<void> {
    const audioList: HarmonyAudioTrackOption[] = [];
    const embeddedSubs: HarmonySubtitleOption[] = [];
    try {
      const descriptions = await player.getTrackDescription();
      if (gen !== this.videoLoadGeneration) {
        return;
      }
      for (let i = 0; i < descriptions.length; i++) {
        const desc = descriptions[i] as Record<string, Object>;
        const trackIdx = Number(desc['track_index'] ?? i);
        const trackType = Number(desc['track_type'] ?? -1);
        const lang = String(desc['language'] ?? '').trim();
        const rawName = String(desc['track_name'] ?? '').trim();
        const codec = String(desc['codec_mime'] ?? '').trim();

        if (trackType === 0) {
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
        } else if (trackType === 2) {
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
      this.selectedAudioTrackIndex = chosenAudio.trackIndex;
      if (audioList.length > 1 && chosenAudio.trackIndex !== audioList[0].trackIndex) {
        try {
          await player.selectTrack(chosenAudio.trackIndex);
        } catch {
          // ignore
        }
      }
    }

    const externalSubs = req.subtitles ? req.subtitles.slice() : [];
    const mergedSubs: HarmonySubtitleOption[] = [];
    for (let i = 0; i < embeddedSubs.length; i++) {
      mergedSubs.push(embeddedSubs[i]);
    }
    for (let i = 0; i < externalSubs.length; i++) {
      mergedSubs.push(externalSubs[i]);
    }
    this.subtitleOptions = mergedSubs;

    if (req.disableSubtitles === true || mergedSubs.length === 0) {
      await this.selectSubtitleOption(null);
      return;
    }

    // 1. 显式指定外挂字幕 URL
    if (req.preferredExternalSubUrl && req.preferredExternalSubUrl.trim().length > 0) {
      for (let i = 0; i < mergedSubs.length; i++) {
        if (mergedSubs[i].url === req.preferredExternalSubUrl) {
          await this.selectSubtitleOption(mergedSubs[i]);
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
          await this.selectSubtitleOption(mergedSubs[i]);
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

  /** 为增强内核起播阶段匹配首选外挂字幕（遵循显式 URL -> 显式语言 -> 中文偏好优先级）。 */
  private applyInitialExternalSubtitleForEnhanced(req: HarmonyPlaybackRequest): void {
    const extList = this.subtitleOptions.filter((s: HarmonySubtitleOption) =>
      s.isExternal && ((s.url ?? '').trim().length > 0 || s.localText !== undefined));
    if (extList.length === 0) {
      return;
    }
    if (req.preferredExternalSubUrl && req.preferredExternalSubUrl.trim().length > 0) {
      const matchedByUrl = extList.find((s: HarmonySubtitleOption) => s.url === req.preferredExternalSubUrl);
      if (matchedByUrl) {
        this.selectSubtitleOption(matchedByUrl).catch(() => {});
        return;
      }
    }
    if (req.preferredSubLang && req.preferredSubLang.trim().length > 0) {
      const targetLang = req.preferredSubLang.trim().toLowerCase();
      const matchedByLang = extList.find((s: HarmonySubtitleOption) =>
        s.language.toLowerCase() === targetLang || s.label.toLowerCase().includes(targetLang)
      );
      if (matchedByLang) {
        this.selectSubtitleOption(matchedByLang).catch(() => {});
        return;
      }
    }
    if (PlaybackPreferencesStore.getPreferZhSub()) {
      const zhSub = extList.find((s: HarmonySubtitleOption) => isChineseLanguageTrack(s.language, s.label));
      if (zhSub) {
        this.selectSubtitleOption(zhSub).catch(() => {});
      }
    }
  }

  /** 读取当前视频最精确的实时播放毫秒位置，确保慢速外挂字幕下载完瞬间与画面帧零偏差对齐。 */
  private resolveLiveVideoPositionMs(): number {
    if (this.activeEngineKind !== 'enhanced' && this.videoPlayer) {
      try {
        const live = this.videoPlayer.currentTime;
        if (Number.isFinite(live) && live >= 0) {
          return Math.max(0, live);
        }
      } catch {
        // ignore invalid state
      }
    }
    return Math.max(0, this.positionMs);
  }

  /** 选取内封、本机或远程外挂字幕，迟到的读取不得替换已切换的轨道。 */
  private async selectSubtitleOption(opt: HarmonySubtitleOption | null): Promise<void> {
    const subSeq = ++this.subtitleLoadSeq;
    const player = this.videoPlayer;
    if (this.activeEmbeddedSubTrackIndex >= 0 && player) {
      try {
        await player.deselectTrack(this.activeEmbeddedSubTrackIndex);
      } catch {
        // ignore
      }
      this.activeEmbeddedSubTrackIndex = -1;
    }
    if (subSeq !== this.subtitleLoadSeq) { return; }

    this.activeSubtitleText = '';
    this.externalSubCues = [];

    if (!opt) {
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
        const raw = opt.localText ?? await MoviePilotRepository.shared().fetchSubtitleOrLyricsText(cleanSubUrl, false);
        if (gen !== this.videoLoadGeneration || subSeq !== this.subtitleLoadSeq || this.selectedSubId !== targetId) {
          return;
        }
        parsedCues = parseSubtitleText(raw ?? '', opt.format ?? '');
        if (parsedCues.length > 0) { this.externalSubCueCache.set(cacheKey, parsedCues); }
      }
      this.isSubtitleLoading = false;
      if (parsedCues.length === 0) {
        this.failedSubId = targetId;
        this.selectedSubId = 'off';
        this.activeSubIsExternal = false;
        this.activeSubtitleText = '';
        this.showTransientHud('xmark', '外挂字幕加载失败，可在字幕面板点击重试', 2400);
        return;
      }
      this.externalSubCues = parsedCues;
      const livePos = this.resolveLiveVideoPositionMs();
      this.positionMs = livePos;
      this.activeSubtitleText = findActiveSubtitleText(this.externalSubCues, livePos);
    } else if (!opt.isExternal && opt.trackIndex !== undefined && player) {
      this.isSubtitleLoading = false;
      this.activeSubIsExternal = false;
      this.activeEmbeddedSubTrackIndex = opt.trackIndex;
      try {
        await player.selectTrack(opt.trackIndex);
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

  private async selectAudioTrack(opt: HarmonyAudioTrackOption): Promise<void> {
    this.selectedAudioTrackIndex = opt.trackIndex;
    if (this.videoPlayer) {
      try {
        await this.videoPlayer.selectTrack(opt.trackIndex);
        this.showTransientHud('waveform', `已切换：${opt.label}`);
      } catch {
        // ignore
      }
    }
    if (this.videoStartedSent) {
      this.dispatchVideoSync('track_change', !this.isPlaying);
    }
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

    const stream = await MoviePilotRepository.shared().fetchVideoStreamInfo(
      ep.itemId,
      ep.server ?? (this.activeVideoReq.server ?? ''),
      ep.mediaSourceId ?? ''
    );
    if (episode !== this.episodeEpoch || generation !== this.videoLoadGeneration) { return; }
    if (!stream || stream.contentUrl.length === 0) {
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
      playSessionId: stream.playSessionId,
      progressSyncMode: stream.progressSyncMode,
      resumePositionMs: ep.resumePositionMs && ep.resumePositionMs > 0 ? ep.resumePositionMs : stream.resumePositionMs,
      subtitles: mapExternalSubtitlesToOptions(stream.subtitles),
      chapters: stream.chapters ?? [],
      preferredAudioLang: this.activeVideoReq.preferredAudioLang,
      preferredSubLang: this.activeVideoReq.preferredSubLang,
      disableSubtitles: this.selectedSubId === 'off' && this.subtitleOptions.length > 0,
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
      fileName: stream.fileName,
      fileSize: stream.fileSize
    };
    await this.initVideoPlayer(nextReq);
  }

  private setVideoPlaying(nextPlaying: boolean): void {
    this.isPlaying = nextPlaying;
    this.syncDanmakuClock(this.positionMs, nextPlaying);
    this.pipController.updatePlayState(nextPlaying);
    if (this.activeEngineKind === 'enhanced') {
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
      return;
    }
    if (this.videoPlayer) {
      if (nextPlaying) {
        this.videoPlayer.play().catch(() => {});
        this.startVideoProgressTimer();
        this.resetControlsAutoHideTimer();
      } else {
        this.videoPlayer.pause().catch(() => {});
        this.startVideoProgressTimer();
        this.dispatchVideoSync('pause', true);
        this.clearControlsAutoHideTimer();
      }
    }
  }

  private handleTogglePlay(): void {
    if (this.request.isAudio) {
      HarmonyAudioSession.shared().togglePlayPause();
      return;
    }
    if (!this.isPlaying && this.videoLoadFailed) {
      this.initVideoPlayer(this.activeVideoReq, this.positionMs, this.activeEngineKind).catch(() => {});
      return;
    }
    this.setVideoPlaying(!this.isPlaying);
  }

  /** 复用当前解码器跳转并同步字幕、弹幕和播放心跳，保留暂停状态。 */
  private seekVideoMs(targetMs: number): void {
    const clamped = this.durationMs > 0
      ? Math.min(this.durationMs, Math.max(0, Math.round(targetMs)))
      : Math.max(0, Math.round(targetMs));
    this.positionMs = clamped;
    if (this.durationMs > 0) {
      this.progress = Math.min(100, Math.max(0, (clamped / this.durationMs) * 100));
    }
    if (this.activeSubIsExternal && this.selectedSubId !== 'off') {
      this.activeSubtitleText = findActiveSubtitleText(this.externalSubCues, clamped);
    }
    if (this.activeEngineKind === 'enhanced') {
      this.enhancedPlayer.seekTo(clamped);
    } else if (this.videoPlayer) {
      try {
        this.videoPlayer.seek(clamped);
      } catch {
        // ignore
      }
    }
    this.syncDanmakuClock(clamped, this.isPlaying);
    this.dispatchVideoSync('seek', !this.isPlaying, clamped);
  }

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
    if (timeline) {
      if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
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
      this.positionMs = Math.round((val / 100) * this.durationMs);
    }
    if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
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
    const clamped = Math.max(0, Math.min(HARMONY_SPEED_ENUMS.length - 1, idx));
    if (this.request.isAudio) {
      this.speedIndex = HarmonyAudioSession.shared().setSpeedIndex(clamped);
      return;
    }
    this.speedIndex = clamped;
    if (!this.isLongPressBoosting) {
      if (this.activeEngineKind === 'enhanced') {
        this.enhancedPlayer.setSpeed(HARMONY_SPEED_VALUES[clamped] ?? 1.0);
      } else if (this.videoPlayer) {
        try {
          this.videoPlayer.setSpeed(HARMONY_SPEED_ENUMS[clamped]);
        } catch {
          // ignore
        }
      }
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
      const formats = display.getDefaultDisplaySync().hdrFormats;
      if (formats) { sample.add('system', '屏幕 HDR', formats.length > 0 ? '支持' : '标准动态范围'); }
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
    const player = this.videoPlayer;
    if (this.activeEngineKind === 'enhanced') {
      sample.add('video', '解码器', 'IJK');
      this.enhancedPlayer.samplePlaybackInfo(sample);
    } else if (player) {
      sample.add('video', '解码器', 'AVPlayer');
      sample.measure('realtime', '缓冲', this.infoBufferMs / 1000, '秒');
      try {
        const selected = await player.getSelectedTracks();
        if (generation !== this.infoGeneration || player !== this.videoPlayer) { return; }
        const descriptions = await player.getTrackDescription();
        for (let i = 0; i < descriptions.length; i++) {
          const desc = descriptions[i] as Record<string, Object>;
          if (selected.includes(Number(desc['track_index'] ?? i))) { sample.track(desc); }
        }
      } catch { /* 部分流不提供轨道详情，保留尺寸。 */ }
    }
    if (generation !== this.infoGeneration || player !== this.videoPlayer) { return; }
    if (this.infoMode === 'panel') {
      const speed = this.isLongPressBoosting ? 2 : HARMONY_SPEED_VALUES[this.speedIndex];
      if (speed > 0) { sample.add('realtime', '播放速度', speed.toString() + '×'); }
      sample.measure('bluray', '章节', this.videoChapters().length, '个', 0);
      if (this.activeEngineKind === 'native') {
        sample.measure('bluray', '音轨', this.audioTrackOptions.length, '条', 0);
      }
      sample.measure('bluray', '字幕', this.subtitleOptions.length, '条', 0);
      if (!this.streamLoader) { sample.add('file', '文件名', this.activeVideoReq.fileName ?? ''); }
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
    if (this.activeEngineKind !== 'enhanced' && !this.videoPlayer) {
      return;
    }
    this.savedSpeedBeforeBoost = this.speedIndex;
    this.isLongPressBoosting = true;
    if (this.activeEngineKind === 'enhanced') {
      this.enhancedPlayer.setSpeed(2.0);
    } else if (this.videoPlayer) {
      try {
        this.videoPlayer.setSpeed(HARMONY_SPEED_ENUMS[BOOST_2X_SPEED_INDEX]);
      } catch {
        // ignore
      }
    }
  }

  private handleLongPressEnd(): void {
    if (!this.isLongPressBoosting) {
      return;
    }
    this.isLongPressBoosting = false;
    if (this.activeEngineKind === 'enhanced') {
      this.enhancedPlayer.setSpeed(HARMONY_SPEED_VALUES[this.savedSpeedBeforeBoost] ?? 1.0);
    } else if (this.videoPlayer) {
      try {
        this.videoPlayer.setSpeed(HARMONY_SPEED_ENUMS[this.savedSpeedBeforeBoost]);
      } catch {
        // ignore
      }
    }
  }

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
      this.positionMs = this.scrubTargetMs;
      this.progress = Math.min(100, Math.max(0, (this.scrubTargetMs / this.durationMs) * 100));
      const deltaSec = (this.scrubTargetMs - this.scrubStartMs) / 1000;
      this.showTransientHud(
        deltaSec >= 0 ? 'goforward_10' : 'gobackward_10',
        `${formatMediaDurationMs(this.scrubTargetMs)} (${formatSignedDeltaSec(deltaSec)})`,
        0
      );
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
      if (this.activeEngineKind === 'enhanced') {
        this.enhancedPlayer.setVolume(nextV);
      } else if (this.videoPlayer) {
        try {
          this.videoPlayer.setVolume(nextV);
        } catch {
          // ignore
        }
      }
      this.showTransientHud(
        nextV <= 0.01 ? 'speaker_slash_fill' : 'speaker_wave_2_fill',
        `音量 ${Math.round(nextV * 100)}%`,
        0
      );
    }
  }

  private handlePanEnd(): void {
    if (this.panMode === 'scrub' && this.durationMs > 0) {
      this.seekVideoMs(this.scrubTargetMs);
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
    return this.request.isAudio ? null : MultipartPlaybackTimeline.from(this.activeVideoReq, this.durationMs);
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
          .fontColor(['#317AF7'])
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
              .fontSize(idx === this.activeLyricIdx ? 18 : 14.5)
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
              .fontSize(15.5)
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
              .fontColor([Color.White])
          }
          .width(38)
          .height(38)
          .borderRadius(19)
          .backgroundColor('#33FFFFFF')
          .accessibilityText('收起至迷你音乐条')
          .onClick(() => this.onMinimizeToMiniBar())

          Column({ space: 2 }) {
            Text(this.displayTitle)
              .fontSize(15.5)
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
                .fontColor([this.showLyricsStage ? '#317AF7' : Color.White])
            }
            .width(38)
            .height(38)
            .borderRadius(19)
            .backgroundColor(this.showLyricsStage ? '#33317AF7' : '#33FFFFFF')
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
              SymbolGlyph($r('sys.symbol.TV_tv'))
                .fontSize(18)
                .fontColor([Color.White])
            }
            .width(38)
            .height(38)
            .borderRadius(19)
            .backgroundColor('#33FFFFFF')
            .accessibilityText('投屏与音频流转')
            .onClick(() => this.openSheet('cast'))

            Stack() {
              SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
                .fontSize(20)
                .fontColor([Color.White])
            }
            .width(38)
            .height(38)
            .borderRadius(19)
            .backgroundColor('#33FFFFFF')
            .accessibilityText('更多音乐选项')
            .bindMenu(this.musicOptionsMenuBuilder())
          }
        }
        .width('100%')
        .padding({
          left: 16 + this.safeLeftVp,
          right: 16 + this.safeRightVp,
          top: Math.max(12, this.safeTopVp + 6),
          bottom: 8
        })

        // 主舞台：横屏紧凑双栏 / 竖屏封面或歌词舞台
        if (this.isShortLandscape()) {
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
                .fontSize(21)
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
              .selectedColor('#317AF7')
              .trackColor('#38FFFFFF')
              .onChange((val: number, mode: SliderChangeMode) => this.handleSliderChange(val, mode))
            Row() {
              Text(formatMediaDurationMs(this.positionMs))
                .fontSize(11.5)
                .fontColor('#B8FFFFFF')
              Blank()
              Text(this.formatRightDurationLabel())
                .fontSize(11.5)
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
                .fontColor([this.audioRepeatMode === 'sequence' ? '#CCFFFFFF' : '#317AF7'])
            }
            .width(42)
            .height(42)
            .borderRadius(21)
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
                .fontColor([Color.White])
            }
            .width(48)
            .height(48)
            .borderRadius(24)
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
                  .color(Color.White)
              } else {
                SymbolGlyph($r(this.isPlaying ? 'sys.symbol.pause_fill' : 'sys.symbol.play_fill'))
                  .fontSize(32)
                  .fontColor([Color.White])
              }
            }
            .width(66)
            .height(66)
            .borderRadius(33)
            .backgroundColor('#317AF7')
            .shadow({ radius: 18, color: '#66317AF7', offsetX: 0, offsetY: 6 })
            .accessibilityText(this.isPlaying ? '暂停' : '播放')
            .onClick(() => this.handleTogglePlay())

            Blank()

            // 下一首
            Stack() {
              SymbolGlyph($r('sys.symbol.forward_end_fill'))
                .fontSize(25)
                .fontColor([this.audioQueue.length > 1 ? Color.White : '#66FFFFFF'])
            }
            .width(48)
            .height(48)
            .borderRadius(24)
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
                  .fontColor([Color.White])
              }
              .width(42)
              .height(42)
              .borderRadius(21)
              .backgroundColor('#22FFFFFF')
              .accessibilityText('播放列表')
              .onClick(() => this.openSheet('queue'))
            } else {
              Row()
                .width(42)
                .height(42)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding({
          left: 22 + this.safeLeftVp,
          right: 22 + this.safeRightVp,
          bottom: Math.max(18, this.safeBottomVp + (this.isShortLandscape() ? 6 : 14))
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
    .onClick(onTap)
  }

  /** 竖屏和窄窗口将时间轴与工具栏分行，工具栏左右两端分别放锁定与快捷功能。 */
  private usesTwoVideoControlRows(): boolean {
    return !this.effectiveLandscape() || this.effectiveAreaWidth() - this.safeLeftVp - this.safeRightVp < 600;
  }

  /** 返回当前版本的有效章节，未加载时长时先保留面板数据。 */
  private videoChapters(): MpPlaybackChapter[] {
    return (this.activeVideoReq.chapters ?? []).filter((chapter: MpPlaybackChapter) =>
      chapter.startMs >= 0 && (this.durationMs <= 0 || chapter.startMs < this.durationMs));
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
            .onClick(() => this.jumpToChapter(chapter))
          }, (chapter: MpPlaybackChapter) => `chapter_${chapter.startMs}`)
        }
      }
      .layoutWeight(1)
      .height(44)
      .onAreaChange((_old: Area, area: Area) => { this.chapterTimelineWidth = Number(area.width); })
      Text(this.formatRightDurationLabel()).fontSize(12).fontColor(Color.White)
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
        this.videoControlIcon($r('sys.symbol.list_bullet'), this.activeVideoReq.partGroupId ? '选段' : '选集', false, () => this.openSheet('queue'))
      }
      this.videoControlIcon($r('sys.symbol.AI_subtitles'), '字幕', false, () => this.openSheet('subtitles'))
      this.videoControlIcon($r('sys.symbol.waveform'), '音轨', false, () => this.openSheet('audioTracks'))
      this.videoControlIcon($r('sys.symbol.screen_rotation_1'), '切换横竖屏', false, () => this.handleToggleFullscreenOrientation())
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
    .onClick(onTap)
  }

  /** 根据当前面板类型构建系统原生播放设置弹层。 */
  @Builder
  private playerSheetBuilder() {
    Column({ space: 12 }) {
      Row() {
        Text(
          this.activeSheetKind === 'more' ? '更多播放选项' :
          this.activeSheetKind === 'quality' ? 'Emby 画质' :
          this.activeSheetKind === 'chapters' ? '章节' :
          this.activeSheetKind === 'subtitles'
            ? '字幕轨道'
            : (this.activeSheetKind === 'audioTracks'
              ? '音轨选择'
              : (this.activeSheetKind === 'speed'
                ? '播放倍速'
                : (this.activeSheetKind === 'engine'
                  ? '更多播放选项'
                  : (this.activeSheetKind === 'cast'
                    ? '投屏与音频流转'
                    : (this.activeSheetKind === 'danmakuSettings'
                      ? '弹幕设置'
                      : (this.activeSheetKind === 'danmakuMatch'
                        ? '搜索弹幕剧集'
                        : (this.request.isAudio ? '播放队列' : '剧集选集')))))))
        )
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
        Blank()
        Stack() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor(['#CCFFFFFF'])
        }
        .width(30)
        .height(30)
        .borderRadius(15)
        .backgroundColor('#24FFFFFF')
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
            if (!this.effectiveLandscape()) {
              this.videoMoreOption(this.scaleModeSymbol(), `画面比例 · ${this.scaleModeLabel()}`, () => {
                this.showPlayerSheet = false;
                this.handleToggleAspectFill();
              })
              if (this.pipSupported && this.activeEngineKind === 'native') {
                this.videoMoreOption($r('sys.symbol.dual_view_PIP'), '小窗播放', () => {
                  this.showPlayerSheet = false;
                  this.handleStartManualPip();
                })
              }
              this.videoMoreOption($r('sys.symbol.TV_tv'), '投屏', () => this.openSheet('cast'))
            }
            if (EmbyDirectSession.from(this.activeVideoReq)) {
              this.videoMoreOption($r('sys.symbol.TV_tv'), 'Emby 画质 · ' + this.quality.label, () => this.openSheet('quality'))
            }
            if (new PlaybackInfoOptions(this.infoSettings).enabled('menu') && !this.videoLoadFailed) {
              this.videoMoreOption($r('sys.symbol.list_bullet'), '播放信息', () => this.presentPlaybackInfo(false))
            }
            if (this.videoChapters().length > 0) {
              this.videoMoreOption($r('sys.symbol.list_bullet'), '章节', () => this.openSheet('chapters'))
            }
            this.videoMoreOption($r('sys.symbol.timer'), `倍速 · ${HARMONY_SPEED_LABELS[this.speedIndex] ?? '1.0x'}`, () => this.openSheet('speed'))
            if (this.activeVideoReq.danmakuEnabled) {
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
            this.videoMoreOption($r('sys.symbol.dot_grid_2x2'), '切换播放内核', () => this.openSheet('engine'))
          }.width('100%').padding({ left: 16, right: 16, bottom: 20 })
        }.align(Alignment.Top).width('100%').layoutWeight(1)
      } else if (this.activeSheetKind === 'quality') {
        Scroll() {
          Column({ space: 8 }) {
            Text(this.videoW > 0 && this.videoH > 0 ? '实际解码 · ' + this.videoW.toString() + ' × ' + this.videoH.toString() : '等待画面')
              .fontSize(14).fontColor('#B3FFFFFF')
            if (!EmbyStreamLoader.supported()) {
              Text('切换画质需要 HarmonyOS API 18 或更高版本').fontSize(14).fontColor('#B3FFFFFF')
            } else {
              ForEach(EMBY_LEVELS, (level: EmbyQuality) => {
                this.videoMoreOption($r('sys.symbol.TV_tv'), (this.quality.height === level.height ? '✓ ' : '') + level.label, () => {
                  this.changeQuality(level).catch(() => {});
                })
              }, (level: EmbyQuality) => level.label)
            }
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
                .onClick(() => { this.jumpToChapter(chapter); this.showPlayerSheet = false; })
            }
          }, (chapter: MpPlaybackChapter) => `chapter_row_${chapter.startMs}`)
        }.width('100%').layoutWeight(1).padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'subtitles') {
        List({ space: 8 }) {
          ListItem() {
            Row() {
              Text('关闭字幕')
                .fontSize(15)
                .fontWeight(this.selectedSubId === 'off' ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.selectedSubId === 'off' ? '#317AF7' : Color.White)
              Blank()
              if (this.selectedSubId === 'off') {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize(18)
                  .fontColor(['#317AF7'])
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 13, bottom: 13 })
            .borderRadius(14)
            .backgroundColor(this.selectedSubId === 'off' ? '#26317AF7' : '#18FFFFFF')
            .onClick(() => {
              this.selectSubtitleOption(null).catch(() => {});
              this.showPlayerSheet = false;
              this.resetControlsAutoHideTimer();
            })
          }

          ForEach(this.subtitleOptions, (opt: HarmonySubtitleOption) => {
            ListItem() {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(opt.label)
                    .fontSize(14.5)
                    .fontWeight(this.selectedSubId === opt.id ? FontWeight.Bold : FontWeight.Regular)
                    .fontColor(this.selectedSubId === opt.id ? '#317AF7' : Color.White)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.isSubtitleLoading && this.selectedSubId === opt.id) {
                    Text('正在加载字幕…')
                      .fontSize(11.5)
                      .fontColor('#317AF7')
                  } else if (this.failedSubId === opt.id) {
                    Text('加载失败 · 点击重试')
                      .fontSize(11.5)
                      .fontColor('#FF8A80')
                  } else {
                    Text(opt.isExternal ? `外挂字幕${opt.format ? ' · ' + opt.format.toUpperCase() : ''}` : '内封字幕轨')
                      .fontSize(11.5)
                      .fontColor('#99FFFFFF')
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (this.selectedSubId === opt.id) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(18)
                    .fontColor(['#317AF7'])
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 11, bottom: 11 })
              .borderRadius(14)
              .backgroundColor(this.selectedSubId === opt.id ? '#26317AF7' : '#18FFFFFF')
              .onClick(() => {
                this.selectSubtitleOption(opt).catch(() => {});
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
              .fontSize(13.5)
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
                    .fontSize(14.5)
                    .fontWeight(this.selectedAudioTrackIndex === opt.trackIndex ? FontWeight.Bold : FontWeight.Regular)
                    .fontColor(this.selectedAudioTrackIndex === opt.trackIndex ? '#317AF7' : Color.White)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.selectedAudioTrackIndex === opt.trackIndex) {
                    SymbolGlyph($r('sys.symbol.checkmark'))
                      .fontSize(18)
                      .fontColor(['#317AF7'])
                  }
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 13, bottom: 13 })
                .borderRadius(14)
                .backgroundColor(this.selectedAudioTrackIndex === opt.trackIndex ? '#26317AF7' : '#18FFFFFF')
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
                  .fontColor(this.speedIndex === idx ? '#317AF7' : Color.White)
                Blank()
                if (this.speedIndex === idx) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(18)
                    .fontColor(['#317AF7'])
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 13, bottom: 13 })
              .borderRadius(14)
              .backgroundColor(this.speedIndex === idx ? '#26317AF7' : '#18FFFFFF')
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
                        ? '#317AF7'
                        : '#88FFFFFF'
                    )
                    .width(26)

                  Column({ space: 2 }) {
                    Text(item.title)
                      .fontSize(14.5)
                      .fontWeight(
                        (this.request.isAudio ? this.audioQueueIdx : this.videoQueueIdx) === idx
                          ? FontWeight.Bold
                          : FontWeight.Regular
                      )
                      .fontColor(
                        (this.request.isAudio ? this.audioQueueIdx : this.videoQueueIdx) === idx
                          ? '#317AF7'
                          : Color.White
                      )
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if ((item.subtitle ?? '').length > 0 || (item.artist ?? '').length > 0) {
                      Text((item.subtitle && item.subtitle.length > 0) ? item.subtitle : (item.artist ?? ''))
                        .fontSize(11.5)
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
                      .fontColor(['#317AF7'])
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
      } else if (this.activeSheetKind === 'engine') {
        Column({ space: 10 }) {
          if (this.activeRouteServer.length > 0 && this.routeSummaryLabel().length > 0) {
            Row() {
              Text('播放方式')
                .fontSize(13.5)
                .fontColor('#99FFFFFF')
                .layoutWeight(1)
              Text(this.routeSummaryLabel())
                .fontSize(13.5)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 11, bottom: 11 })
            .borderRadius(14)
            .backgroundColor('#18FFFFFF')
          }

          Text('切换内核时自动保留当前进度且不中断媒体服务器正在播放状态')
            .fontSize(12)
            .fontColor('#99FFFFFF')
            .width('100%')

          Row() {
            Column({ space: 3 }) {
              Text('AVPlayer 原生内核')
                .fontSize(15)
                .fontWeight(this.activeEngineKind === 'native' ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.activeEngineKind === 'native' ? '#317AF7' : Color.White)
              Text('系统硬解省电秒开，完整支持画中画小窗')
                .fontSize(12)
                .fontColor('#99FFFFFF')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            if (this.activeEngineKind === 'native') {
              SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor(['#317AF7'])
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 13, bottom: 13 })
          .borderRadius(14)
          .backgroundColor(this.activeEngineKind === 'native' ? '#26317AF7' : '#18FFFFFF')
          .onClick(() => {
            this.showPlayerSheet = false;
            this.switchVideoEngine('native');
          })

          Row() {
            Column({ space: 3 }) {
              Text('IJK 增强内核（FFmpeg）')
                .fontSize(15)
                .fontWeight(this.activeEngineKind === 'enhanced' ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.activeEngineKind === 'enhanced' ? '#317AF7' : Color.White)
              Text('补齐 MKV / TS / FLV 与 DTS / TrueHD / AC3 / EAC3 及软解')
                .fontSize(12)
                .fontColor('#99FFFFFF')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            if (this.activeEngineKind === 'enhanced') {
              SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor(['#317AF7'])
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 13, bottom: 13 })
          .borderRadius(14)
          .backgroundColor(this.activeEngineKind === 'enhanced' ? '#26317AF7' : '#18FFFFFF')
          .onClick(() => {
            this.showPlayerSheet = false;
            this.switchVideoEngine('enhanced');
          })


        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 20 })
      } else if (this.activeSheetKind === 'cast') {
        Column({ space: 10 }) {
          Text('通过鸿蒙无线投屏（Cast+）或播控中心流转，可将音视频输出至智慧屏、电视或无线音箱。')
            .fontSize(12.5)
            .fontColor('#99FFFFFF')
            .width('100%')

          Row() {
            Column({ space: 3 }) {
              Text('无线投屏（Cast+ / 智慧屏镜像）')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
              Text('兼容全部播放内核、外挂字幕与实时弹幕')
                .fontSize(12)
                .fontColor('#99FFFFFF')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.TV_tv')).fontSize(18).fontColor(['#317AF7'])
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
            SymbolGlyph($r('sys.symbol.speaker_wave_2_fill')).fontSize(18).fontColor(['#317AF7'])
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
                  .fontSize(12.5)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Color.White)
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .borderRadius(14)
                  .backgroundColor('#317AF7')
                  .onClick(() => this.openDanmakuManualMatch())
                if (this.danmakuEpisodeId > 0) {
                  Text('强制刷新')
                    .fontSize(12.5)
                    .fontColor('#D9FFFFFF')
                    .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                    .borderRadius(14)
                    .backgroundColor('#24FFFFFF')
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
              Text('显示弹幕').fontSize(14.5).fontColor(Color.White).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.danmakuVisible }).selectedColor('#317AF7')
                .onChange((v: boolean) => {
                  DanmakuPreferencesStore.setEnabled(v);
                  this.danmakuVisible = v;
                  this.danmakuConfigVersion += 1;
                })
            }.width('100%')

            Column({ space: 2 }) {
              Row() {
                Text('不透明度').fontSize(13).fontColor('#CCFFFFFF').layoutWeight(1)
                Text(`${Math.round(this.danmakuOpacity * 100)}%`).fontSize(12.5).fontColor('#99FFFFFF')
              }.width('100%')
              Slider({ value: Math.round(this.danmakuOpacity * 100), min: 20, max: 100 })
                .selectedColor('#317AF7')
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
                Text(`${Math.round(this.danmakuFontScale * 100)}%`).fontSize(12.5).fontColor('#99FFFFFF')
              }.width('100%')
              Slider({ value: Math.round(this.danmakuFontScale * 100), min: 75, max: 150 })
                .selectedColor('#317AF7')
                .onChange((v: number) => {
                  DanmakuPreferencesStore.setFontScale(v / 100);
                  this.danmakuFontScale = DanmakuPreferencesStore.getFontScale();
                  this.danmakuConfigVersion += 1;
                })
            }.width('100%')

            Column({ space: 2 }) {
              Row() {
                Text('弹幕速度').fontSize(13).fontColor('#CCFFFFFF').layoutWeight(1)
                Text(`${this.danmakuSpeed.toFixed(1)}x`).fontSize(12.5).fontColor('#99FFFFFF')
              }.width('100%')
              Slider({ value: Math.round(this.danmakuSpeed * 100), min: 60, max: 160 })
                .selectedColor('#317AF7')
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
                  .fontColor(Math.abs(this.danmakuAreaRatio - ratio) < 0.05 ? Color.White : '#B3FFFFFF')
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(12)
                  .backgroundColor(Math.abs(this.danmakuAreaRatio - ratio) < 0.05 ? '#317AF7' : '#22FFFFFF')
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
                  .fontColor(this.danmakuMaxOnScreen === cap ? Color.White : '#B3FFFFFF')
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(12)
                  .backgroundColor(this.danmakuMaxOnScreen === cap ? '#317AF7' : '#22FFFFFF')
                  .onClick(() => {
                    DanmakuPreferencesStore.setMaxOnScreen(cap);
                    this.danmakuMaxOnScreen = cap;
                    this.danmakuConfigVersion += 1;
                  })
              }, (c: number) => `cap_${c}`)
            }.width('100%')

            // 类型过滤与去重
            Row({ space: 8 }) {
              Text('滚动').fontSize(12).fontColor(this.danmakuAllowScroll ? Color.White : '#88FFFFFF')
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.danmakuAllowScroll ? '#317AF7' : '#22FFFFFF')
                .onClick(() => {
                  this.danmakuAllowScroll = !this.danmakuAllowScroll;
                  DanmakuPreferencesStore.setAllowScroll(this.danmakuAllowScroll);
                  this.rebuildDanmakuTimeline();
                })
              Text('顶部').fontSize(12).fontColor(this.danmakuAllowTop ? Color.White : '#88FFFFFF')
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.danmakuAllowTop ? '#317AF7' : '#22FFFFFF')
                .onClick(() => {
                  this.danmakuAllowTop = !this.danmakuAllowTop;
                  DanmakuPreferencesStore.setAllowTop(this.danmakuAllowTop);
                  this.rebuildDanmakuTimeline();
                })
              Text('底部').fontSize(12).fontColor(this.danmakuAllowBottom ? Color.White : '#88FFFFFF')
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.danmakuAllowBottom ? '#317AF7' : '#22FFFFFF')
                .onClick(() => {
                  this.danmakuAllowBottom = !this.danmakuAllowBottom;
                  DanmakuPreferencesStore.setAllowBottom(this.danmakuAllowBottom);
                  this.rebuildDanmakuTimeline();
                })
              Text('彩色').fontSize(12).fontColor(this.danmakuAllowColor ? Color.White : '#88FFFFFF')
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.danmakuAllowColor ? '#317AF7' : '#22FFFFFF')
                .onClick(() => {
                  this.danmakuAllowColor = !this.danmakuAllowColor;
                  DanmakuPreferencesStore.setAllowColor(this.danmakuAllowColor);
                  this.rebuildDanmakuTimeline();
                })
              Text('去重').fontSize(12).fontColor(this.danmakuMergeDup ? Color.White : '#88FFFFFF')
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(12)
                .backgroundColor(this.danmakuMergeDup ? '#317AF7' : '#22FFFFFF')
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
                  .fontSize(12).fontColor('#317AF7').fontWeight(FontWeight.Bold)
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
                  .fontSize(11.5)
                  .fontColor(Color.White)
                  .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                  .borderRadius(10)
                  .backgroundColor('#24FFFFFF')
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
                .layoutWeight(1)
                .textAlign(TextAlign.End)
                .fontSize(13.5)
                .fontColor(Color.White)
                .placeholderColor('#88FFFFFF')
                .backgroundColor(Color.Transparent)
                .borderRadius(0)
                .padding({ left: 4, right: 0 })
                .onChange((v: string) => { this.danmakuKeywordDraft = v; })
              Text('添加')
                .fontSize(12.5).fontWeight(FontWeight.Bold).fontColor(Color.White)
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(12).backgroundColor('#317AF7')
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
                    Text(kw).fontSize(11.5).fontColor(Color.White)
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
              .layoutWeight(1)
              .fontSize(13.5)
              .fontColor(Color.White)
              .placeholderColor('#88FFFFFF')
              .backgroundColor(Color.Transparent)
              .borderRadius(0)
              .padding({ left: 0, right: 0 })
              .onChange((v: string) => { this.danmakuSearchQuery = v; })
              .onSubmit(() => this.triggerDanmakuSearch())
            Text('搜索')
              .fontSize(12.5).fontWeight(FontWeight.Bold).fontColor(Color.White)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(12).backgroundColor('#317AF7')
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
              LoadingProgress().width(18).height(18).color('#317AF7')
              Text('正在搜索弹幕库…').fontSize(13).fontColor('#99FFFFFF')
            }.width('100%').padding({ top: 12 })
          } else if (this.danmakuSearchError.length > 0) {
            Text(this.danmakuSearchError).fontSize(12.5).fontColor('#FF8A80').width('100%')
          }

          if (this.danmakuActiveBangumi) {
            Row({ space: 8 }) {
              Text('← 返回作品列表')
                .fontSize(12.5).fontColor('#317AF7').fontWeight(FontWeight.Bold)
                .onClick(() => { this.danmakuActiveBangumi = null; })
              Text(this.danmakuActiveBangumi.animeTitle)
                .fontSize(13.5).fontColor(Color.White).fontWeight(FontWeight.Bold)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }.width('100%')

            List({ space: 8 }) {
              ForEach(this.danmakuActiveBangumi.episodes, (ep: MpDanmakuEpisodeCandidate) => {
                ListItem() {
                  Row() {
                    Text(ep.episodeTitle || `第 ${ep.episodeNumber ?? ep.episodeId} 集`)
                      .fontSize(14).fontColor(Color.White).layoutWeight(1)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text('选用').fontSize(12).fontColor('#317AF7').fontWeight(FontWeight.Bold)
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
                      .fontSize(14.5).fontWeight(FontWeight.Medium).fontColor(Color.White)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                    Text(`${anime.animeType ?? '作品'}${anime.episodeCount ? ' · ' + anime.episodeCount + ' 集' : ''}`)
                      .fontSize(11.5).fontColor('#99FFFFFF').width('100%')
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
            Text('自动匹配候选').fontSize(12.5).fontColor('#99FFFFFF').width('100%')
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

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.request.isAudio) {
        this.fullMusicStageBuilder()
      } else {
        // 视频渲染表面层（按活动内核挂载系统 AVPlayer XComponent 或 IJK NAPI XComponent）
        Stack({ alignContent: Alignment.Center }) {
          if (this.activeEngineKind === 'enhanced') {
            XComponent({
              id: this.ijkSurfaceId,
              type: XComponentType.SURFACE,
              libraryname: 'ijkplayer_napi'
            })
              .onLoad((ctx?: object) => {
                if (ctx) {
                  this.enhancedPlayer.bindSurfaceContext(this.ijkSurfaceId, ctx);
                }
              })
              .width(this.videoSurfaceWidth())
              .height(this.videoSurfaceHeight())
              .backgroundColor(Color.Black)
          } else {
            XComponent({
              id: 'mp_harmony_video_surface',
              type: XComponentType.SURFACE,
              controller: this.xComponentController
            })
              .width(this.videoSurfaceWidth())
              .height(this.videoSurfaceHeight())
              .backgroundColor(Color.Black)
          }
        }
        .width('100%')
        .height('100%')
        .onAreaChange((_oldArea: Area, newArea: Area) => {
          this.containerW = Number(newArea.width);
          this.containerH = Number(newArea.height);
        })

        // 原生透明弹幕叠加层（置于视频渲染层之上、手势与控制栏之下，完全穿透触摸）
        if (this.videoReadyForControls && this.activeVideoReq.danmakuEnabled && !this.isPipActive) {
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

        // 全屏手势捕获层（置于画布之上、控制按钮之下）
        Stack()
          .width('100%')
          .height('100%')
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
                  this.handlePanEnd();
                })
            )
          )

        // 实时字幕浮层（控制栏展开时自动上移避让）
        if (this.videoReadyForControls && this.activeSubtitleText.length > 0 && this.selectedSubId !== 'off') {
          Column() {
            Text(this.activeSubtitleText)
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
            bottom: (this.controlsVisible && !this.isLocked)
              ? Math.max(96, this.safeBottomVp + (this.isShortLandscape() ? 78 : 96))
              : Math.max(24, this.safeBottomVp + 16)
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
              .color('#317AF7')
            Text('正在加载字幕…')
              .fontSize(12.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(18)
          .backgroundColor('#CC141824')
          .border({ width: 0.6, color: '#30FFFFFF', radius: 18 })
          .position({ x: '50%', top: Math.max(18, this.safeTopVp + 10) })
          .markAnchor({ x: '50%', y: 0 })
          .hitTestBehavior(HitTestMode.None)
        }

        // 长按 2.0x 倍速悬浮指示条
        if (this.videoReadyForControls && this.isLongPressBoosting) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.fast_forward'))
              .fontSize(15)
              .fontColor(['#317AF7'])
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
              .fontSize(12.5)
              .fontColor('#E6FFFFFF')
            Text('从头开始')
              .fontSize(12.5)
              .fontWeight(FontWeight.Bold)
              .fontColor('#317AF7')
              .onClick(() => this.handleRestartFromBeginning())
          }
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(18)
          .backgroundColor('#D9161A26')
          .border({ width: 0.6, color: '#30FFFFFF', radius: 18 })
          .position({
            left: 18 + this.safeLeftVp,
            top: Math.max(60, this.safeTopVp + 52)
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
              .fontSize(11.5)
              .fontColor('#B3FFFFFF')
            Text(this.videoQueue[this.videoQueueIdx + 1].title)
              .fontSize(13.5)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 10 }) {
              Text('取消')
                .fontSize(12)
                .fontColor('#CCFFFFFF')
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(12)
                .backgroundColor('#26FFFFFF')
                .onClick(() => this.dismissUpNextCard())

              Text('立即播放')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(12)
                .backgroundColor('#317AF7')
                .onClick(() => {
                  this.clearUpNextTimer();
                  this.showUpNextCard = false;
                  this.playNextVideoEpisode();
                })
            }
          }
          .width(236)
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .borderRadius(18)
          .backgroundColor('#E6161B28')
          .border({ width: 0.7, color: '#33FFFFFF', radius: 18 })
          .position({
            right: 18 + this.safeRightVp,
            bottom: Math.max(96, this.safeBottomVp + 88)
          })
        }

        // 锁定键位于底部左侧，隐藏其它控制后仍可单击唤出。
        if (this.videoReadyForControls && this.controlsVisible) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r(this.isLocked ? 'sys.symbol.lock_fill' : 'sys.symbol.lock_open_fill'))
              .fontSize(22).fontColor([Color.White])
          }
          .width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .position({ left: 16 + this.safeLeftVp, bottom: 10 + this.safeBottomVp })
          .accessibilityText(this.isLocked ? '解锁屏幕控制' : '锁定屏幕控制')
          .onClick(() => this.handleToggleScreenLock())
        }

        if (this.videoReadyForControls && this.controlsVisible && !this.isLocked) {
            // 中央左右键统一采用上一项/下一项：优先章节定位，无章节时直接切换上一集/下一集。
            Row({ space: 28 }) {
              Stack() {
                SymbolGlyph($r('sys.symbol.backward_end_fill'))
                  .fontSize(22)
                  .fontColor([Color.White])
              }
              .width(54)
              .height(54)
              .borderRadius(27)
              .backgroundColor('#47000000')
              .border({ width: 0.7, color: '#1AFFFFFF', radius: 27 })
              .enabled(this.targetPreviousVideoChapter() !== undefined || this.videoQueueIdx > 0)
              .opacity(this.targetPreviousVideoChapter() !== undefined || this.videoQueueIdx > 0 ? 1 : 0.42)
              .accessibilityText(this.targetPreviousVideoChapter() !== undefined ? '上一章节' : '上一集')
              .onClick(() => this.handleVideoPrevChapterOrEpisode())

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
                SymbolGlyph($r('sys.symbol.forward_end_fill'))
                  .fontSize(22)
                  .fontColor([Color.White])
              }
              .width(54)
              .height(54)
              .borderRadius(27)
              .backgroundColor('#47000000')
              .border({ width: 0.7, color: '#1AFFFFFF', radius: 27 })
              .enabled(this.targetNextVideoChapter() !== undefined || this.videoQueueIdx + 1 < this.videoQueue.length)
              .opacity(this.targetNextVideoChapter() !== undefined || this.videoQueueIdx + 1 < this.videoQueue.length ? 1 : 0.42)
              .accessibilityText(this.targetNextVideoChapter() !== undefined ? '下一章节' : '下一集')
              .onClick(() => this.handleVideoNextChapterOrEpisode())
            }
            .alignItems(VerticalAlign.Center)

        }

        // 视频主控面板（未锁定时可见）
        if ((this.controlsVisible && !this.isLocked) || !this.videoReadyForControls) {
          Column() {
            // 横屏在右上角外露画面比例、小窗、投屏与更多；竖屏将辅助图标统一折进更多菜单。
            Row({ space: 8 }) {
              this.videoControlIcon($r('sys.symbol.chevron_backward'), '返回', false, () => this.onClose())
              Text(this.displayTitle).fontSize(16).fontWeight(FontWeight.Medium).fontColor(Color.White)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              if (this.videoReadyForControls) {
                if (this.effectiveLandscape()) {
                  this.videoControlIcon(
                    this.scaleModeSymbol(),
                    `画面比例 · ${this.scaleModeLabel()}`,
                    this.scaleMode !== 'fit',
                    () => this.handleToggleAspectFill()
                  )
                  this.videoControlIcon($r('sys.symbol.dual_view_PIP'), '小窗播放', false, () => this.handleStartManualPip(), this.pipSupported && this.activeEngineKind === 'native')
                  this.videoControlIcon($r('sys.symbol.TV_tv'), '投屏', false, () => this.openSheet('cast'))
                }
                this.videoControlIcon($r('sys.symbol.dot_grid_1x2'), '更多播放选项', false, () => this.openSheet('more'))
              }
            }
            .width('100%')
            .padding({ left: 16 + this.safeLeftVp, right: 16 + this.safeRightVp, top: Math.max(10, this.safeTopVp + 4), bottom: 10 })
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
              .padding({ left: 16 + this.safeLeftVp, right: 16 + this.safeRightVp, top: 10, bottom: 10 + this.safeBottomVp })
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
              top: this.safeTopVp + (this.infoMode === 'splash' ? 50 : 0),
              bottom: this.safeBottomVp + (this.infoMode === 'splash' ? 60 : 0) })
        }

        // 视频模式使用右侧小巧滑出抽屉替代半屏底部弹窗，不遮挡主要播放画面。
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
              right: 10 + this.safeRightVp,
              top: 10 + this.safeTopVp,
              bottom: 10 + this.safeBottomVp
            })
            .backgroundColor('#EB141822')
            .borderRadius(18)
            .border({ width: 1, color: '#24FFFFFF', radius: 18 })
            .clip(true)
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
    .bindSheet($$this.showAudioBindSheet, this.playerSheetBuilder(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      preferType: SheetType.BOTTOM,
      showClose: false,
      backgroundColor: '#F2151821',
      onDisappear: () => {
        this.showPlayerSheet = false;
        this.resetControlsAutoHideTimer();
      }
    })
  }
}

/**
 * 鸿蒙全局常驻流体光感悬浮迷你音乐条：
 * - 实时订阅 `HarmonyAudioSession`，展示封面缩略图、曲名/歌手、底部细进度条、播放/暂停、下一曲（队列 > 1 时）与关闭按钮；
 * - 支持跨二级页面持续悬浮，点击平滑展开全屏音乐舞台。
 */
@Component
export struct FloatingMiniMusicBar {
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
              imgWidth: 38,
              imgHeight: 38,
              imgRadius: 10,
              placeholderColor: '#33317AF7'
            })
          } else if (this.liveCoverPixelMap) {
            Image(this.liveCoverPixelMap)
              .width(38)
              .height(38)
              .objectFit(ImageFit.Cover)
              .borderRadius(10)
              .clip(true)
          } else {
            SymbolGlyph($r('sys.symbol.music'))
              .fontSize(20)
              .fontColor(['#317AF7'])
          }
        }
        .width(38)
        .height(38)
        .borderRadius(10)
        .backgroundColor('#33317AF7')
        .clip(true)
        .onClick(() => this.onExpand())

        Column({ space: 2 }) {
          Text(this.liveTitle.length > 0 ? this.liveTitle : this.request.title)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.liveSubtitle.length > 0 ? this.liveSubtitle : this.request.subtitle)
            .fontSize(11)
            .fontColor('#A8FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .onClick(() => this.onExpand())

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r(this.livePlaying ? 'sys.symbol.pause_fill' : 'sys.symbol.play_fill'))
            .fontSize(17)
            .fontColor([Color.White])
        }
        .width(34)
        .height(34)
        .backgroundColor('#24FFFFFF')
        .accessibilityText(this.livePlaying ? '暂停音乐' : '继续播放音乐')
        .onClick(() => this.onTogglePlay())

        if (this.canSkipNext) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.forward_end_fill'))
              .fontSize(15)
              .fontColor([Color.White])
          }
          .width(32)
          .height(32)
          .backgroundColor('#1EFFFFFF')
          .accessibilityText('下一首')
          .onClick(() => {
            HarmonyAudioSession.shared().playNext(false).catch(() => {});
          })
        }

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor(['#CCFFFFFF'])
        }
        .width(30)
        .height(30)
        .backgroundColor(Color.Transparent)
        .accessibilityText('关闭音乐播放')
        .onClick(() => this.onClose())
      }
      .width('100%')
      .padding({ left: 12, right: 10, top: 8, bottom: 7 })

      // 底部纤细播放进度指示条
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(2.5)
          .backgroundColor('#1FFFFFFF')
        Row()
          .width(`${Math.min(100, Math.max(0, this.liveProgress)).toFixed(1)}%`)
          .height(2.5)
          .backgroundColor('#317AF7')
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
    }
    .width('92%')
    .constraintSize({ maxWidth: 480 })
    .borderRadius(20)
    .clip(true)
    .backgroundColor('#E01A1A22')
    .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
    .border({ width: 0.6, color: '#24FFFFFF', radius: 20 })
  }
}
