import { abilityAccessCtrl, bundleManager, common, Permissions, wantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { display, window } from '@kit.ArkUI';
import { audio } from '@kit.AudioKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { connection, http } from '@kit.NetworkKit';
import { vibrator } from '@kit.SensorServiceKit';
import { notificationManager } from '@kit.NotificationKit';
import { userAuth } from '@kit.UserAuthenticationKit';
import { RustCoreBridge, MoviePilotRepository, CloudflareAccessOAuthManager } from '@moviepilot/core_rust_bridge';
import { HarmonyAppearanceStore } from '@moviepilot/design_system';
import { HarmonyPluginCapsuleManager } from './HarmonyPluginCapsule';
import { HarmonyPluginNotificationService } from './HarmonyPluginNotificationService';
import { HarmonyPluginPickerService } from './HarmonyPluginPickerService';
import { HarmonyPluginScanService, HarmonyPluginScanManager, HarmonyPluginScanKitDriver } from './HarmonyPluginScanService';
import { HarmonyPluginDeviceUiGate } from './HarmonyPluginDeviceUiGate';
import {
  NativeWidgetSessionEnvelope,
  NativeWidgetReadGuard,
  nativeWidgetScopeForIdentity,
  nativeWidgetSessionEnvelope
} from '@moviepilot/core_rust_bridge';

/** 原生插件桥一次卡片写入捕获的账号、实例和认证代次。 */
interface PluginWidgetSessionCapture extends NativeWidgetSessionEnvelope {
  token: string;
  server: string;
  user: string;
}

/** 插件提交的一条已校验歌词。 */
interface PluginLyricLine {
  timeMs: number;
  text: string;
}

/** 从系统解码器取得的实际媒体格式与默认文件扩展名。 */
interface PluginMediaFormat {
  mimeType: string;
  extension: string;
}

/** 按播放器位置查找歌词，并提供系统播控使用的 LRC 时间轴。 */
class HarmonyPluginLyrics {
  private plain: string = '';
  private timeline: PluginLyricLine[] = [];

  /** 更新显式提交的字段，新曲目从空白歌词开始。 */
  update(payload: Record<string, Object>, newTrack: boolean): void {
    if (newTrack || typeof payload['lyrics'] === 'string') {
      this.plain = typeof payload['lyrics'] === 'string' ? (payload['lyrics'] as string).trim() : '';
    }
    const rawLines = payload['lyricLines'];
    if (!Array.isArray(rawLines)) {
      if (newTrack) { this.timeline = []; }
      return;
    }
    const lines = rawLines as Object[];
    const byTime = new Map<number, string>();
    for (const raw of lines) {
      if (!raw || typeof raw !== 'object') { continue; }
      const line = raw as Record<string, Object>;
      const time = line['timeMs'];
      const text = line['text'];
      if (typeof time === 'number' && Number.isFinite(time) && time >= 0 && typeof text === 'string' && text.trim()) {
        byTime.set(Math.floor(time), text.trim());
      }
    }
    this.timeline = [];
    byTime.forEach((text: string, timeMs: number): void => {
      this.timeline.push({ timeMs, text });
    });
    this.timeline.sort((left, right) => left.timeMs - right.timeMs);
  }

  /** 返回当前位置的歌词，向前拖动后也重新按时间查找。 */
  lineAt(positionMs: number): string {
    let low = 0;
    let high = this.timeline.length;
    while (low < high) {
      const middle = Math.floor((low + high) / 2);
      if (this.timeline[middle].timeMs <= positionMs) { low = middle + 1; }
      else { high = middle; }
    }
    return low > 0 ? this.timeline[low - 1].text : this.plain;
  }

  /** 查询是否需要在曲目播放时推进歌词。 */
  hasTiming(): boolean {
    return this.timeline.length > 0;
  }

  /** 将时间轴交给系统播控，纯文本继续供不解析 LRC 的界面显示。 */
  asLrc(): string {
    if (this.timeline.length === 0) { return this.plain; }
    return this.timeline.map((line: PluginLyricLine): string => {
      const minute = String(Math.floor(line.timeMs / 60000)).padStart(2, '0');
      const second = String(Math.floor(line.timeMs / 1000) % 60).padStart(2, '0');
      const millis = String(line.timeMs % 1000).padStart(3, '0');
      return `[${minute}:${second}.${millis}]${line.text.replace(/[\r\n]+/g, ' ')}`;
    }).join('\n');
  }
}

/**
 * 鸿蒙端 Vue 联邦插件全量原生本地能力服务：
 * - 录音（`media.createAVRecorder()` AAC `.m4a` + 麦克风运行时授权 + 暂停/恢复 + 音量振幅事件 + 15 MiB Base64 导出）
 * - 内联音频播放（`media.createAVPlayer()`：支持 Base64、鉴权 `apiPath`、本地存储流票据边加载边播放及 HTTP(S) 直链）
 * - 全屏原生播放器（经 `moviepilot://play?...` 深度链接唤醒鸿蒙原生全屏多引擎播放器）
 * - 系统能力（设备信息、运行时权限、触感振动、剪贴板读写、屏幕常亮、本地通知、相册/文件选取、保存媒体、扫码、生物认证）
 */
export class HarmonyPluginNativeCapabilities {
  static readonly MAX_BASE64_BYTES = 15 * 1024 * 1024;
  private static readonly SECURE_PREF_NAME = 'mp_harmony_secure_store';
  private static readonly KEY_NOW_PLAYING_WIDGET = 'mp_now_playing_widget_v1';
  private static readonly KEY_PLUGIN_RUNTIME_WIDGETS = 'mp_plugin_runtime_widgets_v1';
  private static readonly KEY_PLUGIN_WIDGET_SNAPSHOTS = 'mp_plugin_widgets_snapshots_v1';
  private static readonly KEY_ACTIVE_FORM_BINDINGS = 'mp_active_form_bindings_v1';
  private static readonly KEY_ACTIVE_WIDGET_SCOPE = 'mp_active_widget_scope_v1';
  private static readonly KEY_ACTIVE_WIDGET_GENERATION = 'mp_active_widget_generation_v1';
  private static readonly KEY_WIDGET_READ_BLOCK = 'mp_widget_read_block_v1';
  private static readonly KEY_PENDING_WIDGET_EVENT = 'mp_pending_widget_plugin_event';
  private static readonly MAX_WIDGET_PAYLOAD_BYTES = 32 * 1024;
  private static readonly MAX_WIDGET_LAYOUT_DEPTH = 5;
  private static readonly MAX_WIDGET_LAYOUT_NODES = 40;

  private getContext: () => common.UIAbilityContext | null;
  private getServerUrl: () => string;
  private getAuthToken: () => string;
  private sendResponse: (requestId: string, ok: boolean, dataJson: string, errCode?: string, errStatus?: number, errMsg?: string) => void;
  private sendDeviceEvent: (event: string, dataJson: string) => void;
  private openDeepLink: (deepLink: string) => void;
  private writeShareClipboard: (text: string) => void;
  private notificationIsEnabled: () => Promise<boolean>;
  private requestNotificationPermission: (ctx: common.UIAbilityContext) => Promise<void>;
  private publishNotification: (request: notificationManager.NotificationRequest) => Promise<void>;
  private pickerService: HarmonyPluginPickerService | null = null;
  private scanService: HarmonyPluginScanService | null = null;

  // Recording state
  private avRecorder: media.AVRecorder | null = null;
  private recordingId: string = '';
  private recordFilePath: string = '';
  private recordFileFd: number = -1;
  private recordStartedAtMs: number = 0;
  private recordPausedAccumMs: number = 0;
  private recordPausedAtMs: number = 0;
  private recordMaxDurationMs: number = 300000;
  private recordMetering: boolean = true;
  private isRecordingPaused: boolean = false;
  private recordTimer: number = -1;

  // Inline audio playback state
  private avPlayer: media.AVPlayer | null = null;
  private playbackId: string = '';
  private playbackTempPath: string = '';
  private playbackFd: number = -1;
  private playbackState: string = 'idle';
  private playbackLoop: boolean = false;
  private playbackRate: number = 1.0;
  private playbackVolume: number = 1.0;
  private playbackDurationMs: number = 0;
  private playbackPositionMs: number = 0;
  private playbackProgressTimer: number = -1;
  private playbackSequence: number = 0;
  private audioStream: ResolvedStreamSource | null = null;
  private audioWantsPlayback: boolean = false;
  private audioPreparing: boolean = false;
  private audioInterrupted: boolean = false;
  private audioRetried: boolean = false;

  // Keep-awake state
  private keepAwakeEnabled: boolean = false;
  private base64Helper: util.Base64Helper = new util.Base64Helper();

  // Status bar / AVSession Now Playing & Widget state (#56 / #77 / #82)
  private activePluginId: string = '';
  private activePluginName: string = '';
  private pluginAvSession: avSession.AVSession | null = null;
  private nowPlayingActive: boolean = false;
  private nowPlayingTitle: string = '';
  private nowPlayingArtist: string = '';
  private nowPlayingAlbum: string = '';
  private nowPlayingDurationMs: number = 0;
  private nowPlayingLyrics: string = '';
  private nowPlayingArtworkUrl: string = '';
  private nowPlayingArtworkRequest: http.HttpRequest | null = null;
  private nowPlayingTimeline: HarmonyPluginLyrics = new HarmonyPluginLyrics();
  private nowPlayingMetadata: avSession.AVMetadata | null = null;
  private nowPlayingRevision: number = 0;
  private nowPlayingWork: Promise<void> = Promise.resolve();
  private nowPlayingWidgetRevision: number = 0;
  private nowPlayingLyricTimer: number = -1;
  private nowPlayingPlaybackId: string = '';
  private nowPlayingAnchorMs: number = 0;
  private nowPlayingAnchorTime: number = 0;
  private nowPlayingRate: number = 0;
  private nowPlayingMoving: boolean = false;
  private nowPlayingCustomActions: Set<string> = new Set<string>();
  private nowPlayingRemoteSeek: boolean = true;
  private nowPlayingLiked: boolean = false;
  private nowPlayingHasLike: boolean = false;
  private nowPlayingCanNext: boolean = false;
  private nowPlayingCanPrevious: boolean = false;
  private nowPlayingArtworkKey: string = '';
  private nowPlayingArtworkPixelMap: image.PixelMap | null = null;
  private nowPlayingWidgetArtworkPath: string = '';
  private volumeListenerRegistered: boolean = false;
  private lastEmittedVolumeSteps: number = -1;
  private widgetEventPollTimer: number = -1;
  private textEncoder: util.TextEncoder = new util.TextEncoder();
  private widgetOwnerGeneration: number = -1;
  private widgetOwnerToken: string = '';
  private widgetOwnerServer: string = '';
  private widgetOwnerUser: string = '';
  private widgetOwnerClosed: boolean = false;

  /** 返回当前插件桥可提交的卡片会话作用域与认证代次。 */
  private async currentWidgetEnvelope(ctx: common.UIAbilityContext): Promise<PluginWidgetSessionCapture | null> {
    const repo = MoviePilotRepository.shared();
    const token = this.getAuthToken();
    const bridgeServer = String(this.getServerUrl()).replace(/\/+$/, '');
    const server = repo.baseUrl;
    const user = repo.userName;
    const generation = repo.nativePasskeySession();
    if (this.widgetOwnerClosed || token.length === 0 || server.length === 0 || user.length === 0 || generation < 0 || bridgeServer !== server ||
      generation !== this.widgetOwnerGeneration || token !== this.widgetOwnerToken || server !== this.widgetOwnerServer || user !== this.widgetOwnerUser) { return null; }
    const pref = preferences.getPreferencesSync(ctx, { name: HarmonyPluginNativeCapabilities.SECURE_PREF_NAME });
    if (String(pref.getSync(HarmonyPluginNativeCapabilities.KEY_WIDGET_READ_BLOCK, '') ?? '') === 'logged_out') { return null; }
    const scope = await nativeWidgetScopeForIdentity(server, user);
    const activeScope = String(pref.getSync(HarmonyPluginNativeCapabilities.KEY_ACTIVE_WIDGET_SCOPE, '') ?? '');
    if (activeScope.length > 0 && activeScope !== scope) { return null; }
    if (repo.nativePasskeySession() !== generation || repo.token !== token || repo.baseUrl !== server || repo.userName !== user) { return null; }
    if (!NativeWidgetReadGuard.allows(ctx, scope, generation)) { return null; }
    const metadata = nativeWidgetSessionEnvelope(scope, generation, Date.now(), token);
    return { scope: metadata.scope, generation: metadata.generation, state: metadata.state,
      generatedAt: metadata.generatedAt, expiresAt: metadata.expiresAt, token: token, server: server, user: user };
  }

  /** 在插件桥执行持久化前同步确认快照仍属于捕获的认证会话。 */
  private widgetEnvelopeStillCurrent(ctx: common.UIAbilityContext, envelope: PluginWidgetSessionCapture): boolean {
    const repo = MoviePilotRepository.shared();
    const token = this.getAuthToken();
    if (this.widgetOwnerClosed || this.widgetOwnerGeneration !== envelope.generation || token.length === 0 || token !== envelope.token || repo.token !== envelope.token ||
      repo.nativePasskeySession() !== envelope.generation || repo.baseUrl !== envelope.server || repo.userName !== envelope.user ||
      String(this.getServerUrl()).replace(/\/+$/, '') !== repo.baseUrl ||
      String(preferences.getPreferencesSync(ctx, { name: HarmonyPluginNativeCapabilities.SECURE_PREF_NAME })
        .getSync(HarmonyPluginNativeCapabilities.KEY_WIDGET_READ_BLOCK, '') ?? '') === 'logged_out') {
      return false;
    }
    const pref = preferences.getPreferencesSync(ctx, { name: HarmonyPluginNativeCapabilities.SECURE_PREF_NAME });
    const activeScope = String(pref.getSync(HarmonyPluginNativeCapabilities.KEY_ACTIVE_WIDGET_SCOPE, '') ?? '');
    const activeGeneration = Number(pref.getSync(HarmonyPluginNativeCapabilities.KEY_ACTIVE_WIDGET_GENERATION, -1));
    if (activeScope !== envelope.scope || activeGeneration !== envelope.generation ||
      !NativeWidgetReadGuard.allows(ctx, envelope.scope, envelope.generation)) { return false; }
    return true;
  }

  /** 绑定当前插件标识并撤销旧扫码和选择器；卡片身份仍固定在桥创建时的认证会话。 */
  setActivePluginId(pluginId: string, pluginName: string = ''): void {
    if (this.activePluginId !== pluginId.trim()) {
      this.scanService?.cleanup();
      this.scanService = null;
      this.pickerService?.cleanup();
      this.pickerService = null;
    }
    this.activePluginId = pluginId.trim();
    if (pluginName.trim().length > 0) {
      this.activePluginName = pluginName.trim();
    }
    this.ensureWidgetEventPoller();
    this.consumePendingWidgetPluginEvent();
  }

  /** 创建绑定当前已验证账号的原生能力桥，系统通知权限和发布边界可在主机回归中注入。 */
  constructor(
    getContext: () => common.UIAbilityContext | null,
    getServerUrl: () => string,
    getAuthToken: () => string,
    sendResponse: (requestId: string, ok: boolean, dataJson: string, errCode?: string, errStatus?: number, errMsg?: string) => void,
    sendDeviceEvent: (event: string, dataJson: string) => void,
    openDeepLink: (deepLink: string) => void,
    writeShareClipboard?: (text: string) => void,
    notificationIsEnabled: () => Promise<boolean> = () => notificationManager.isNotificationEnabled(),
    requestNotificationPermission: (ctx: common.UIAbilityContext) => Promise<void> =
      (ctx: common.UIAbilityContext): Promise<void> => notificationManager.requestEnableNotification(ctx),
    publishNotification: (request: notificationManager.NotificationRequest) => Promise<void> =
      (request: notificationManager.NotificationRequest): Promise<void> => notificationManager.publish(request)
  ) {
    this.getContext = getContext;
    this.getServerUrl = getServerUrl;
    this.getAuthToken = getAuthToken;
    this.sendResponse = sendResponse;
    this.sendDeviceEvent = sendDeviceEvent;
    this.openDeepLink = openDeepLink;
    this.writeShareClipboard = writeShareClipboard ?? ((text: string): void => {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
    });
    this.notificationIsEnabled = notificationIsEnabled;
    this.requestNotificationPermission = requestNotificationPermission;
    this.publishNotification = publishNotification;
    const repo = MoviePilotRepository.shared();
    this.widgetOwnerGeneration = repo.nativePasskeySession();
    this.widgetOwnerToken = repo.token;
    this.widgetOwnerServer = repo.baseUrl;
    this.widgetOwnerUser = repo.userName;
  }

  /** 先撤销扫码、选择器与卡片写入资格，再释放媒体、录音和插件监听。 */
  cleanup(): void {
    this.scanService?.cleanup();
    this.pickerService?.cleanup();
    this.widgetOwnerClosed = true;
    this.cancelActiveRecording(false).catch(() => {});
    this.stopInlinePlayback(false).catch(() => {});
    this.clearNowPlayingSession().catch(() => {});
    this.unregisterVolumeListener();
    this.stopWidgetEventPoller();
    if (this.keepAwakeEnabled) {
      this.keepAwakeEnabled = false;
      this.applyKeepAwake(false).catch(() => {});
    }
  }

  /** 按插件指定样式触发系统触觉反馈。 */
  triggerHaptic(style: string): void {
    try {
      const duration = (style === 'heavy' || style === 'error') ? 35 : (style === 'medium' || style === 'warning' ? 22 : 12);
      vibrator.startVibration(
        { type: 'time', duration: duration },
        { id: 0, usage: 'touch' }
      ).catch(() => {});
    } catch {
      // ignore haptic errors on unsupported hardware
    }
  }

  /** 按桥消息类型分发原生能力，未知方法交由上层处理。 */
  handle(type: string, requestId: string, payload: Record<string, Object>): boolean {
    this.ensureVolumeListener();
    this.ensureWidgetEventPoller();
    this.consumePendingWidgetPluginEvent();
    switch (type) {
      case 'device.capabilities':
        this.handleCapabilities(requestId);
        return true;
      case 'device.info':
        this.handleDeviceInfo(requestId);
        return true;
      case 'device.permission':
        this.handlePermission(requestId, payload).catch(() => {});
        return true;
      case 'device.clipboard.read':
        this.handleClipboardRead(requestId).catch(() => {});
        return true;
      case 'device.share':
        this.handleShare(requestId, payload);
        return true;
      case 'device.keepAwake':
        this.handleKeepAwake(requestId, payload).catch(() => {});
        return true;
      case 'device.notify':
        this.handleNotify(requestId, payload).catch(() => {});
        return true;
      case 'device.pickMedia':
        this.handlePickMedia(requestId, payload).catch(() => {});
        return true;
      case 'device.pickFile':
        this.handlePickFile(requestId, payload).catch(() => {});
        return true;
      case 'device.saveMedia':
        this.handleSaveMedia(requestId, payload).catch(() => {});
        return true;
      case 'device.scanCode':
        this.handleScanCode(requestId, payload).catch(() => {});
        return true;
      case 'device.authenticate':
        this.handleAuthenticate(requestId, payload);
        return true;
      case 'audio.record.start':
        this.handleRecordStart(requestId, payload).catch(() => {});
        return true;
      case 'audio.record.pause':
        this.handleRecordPause(requestId).catch(() => {});
        return true;
      case 'audio.record.resume':
        this.handleRecordResume(requestId).catch(() => {});
        return true;
      case 'audio.record.stop':
        this.handleRecordStop(requestId, payload).catch(() => {});
        return true;
      case 'audio.record.cancel':
        this.cancelActiveRecording(true).then(() => {
          this.sendOk(requestId, '{"cancelled":true}');
        }).catch(() => {
          this.sendOk(requestId, '{"cancelled":true}');
        });
        return true;
      case 'audio.record.status':
        this.sendOk(requestId, JSON.stringify(this.currentRecordStatusObj()));
        return true;
      case 'audio.play':
        this.handleAudioPlay(requestId, payload).catch(() => {});
        return true;
      case 'audio.pause':
        this.handleAudioPause(requestId).catch(() => {});
        return true;
      case 'audio.resume':
        this.handleAudioResume(requestId).catch(() => {});
        return true;
      case 'audio.stop':
        this.stopInlinePlayback(true).then(() => {
          this.sendOk(requestId, '{"stopped":true}');
        }).catch(() => {
          this.sendOk(requestId, '{"stopped":true}');
        });
        return true;
      case 'audio.seek':
        this.performInlineSeek(typeof payload['positionMs'] === 'number' ?
          Math.max(0, Math.floor(payload['positionMs'] as number)) : 0);
        this.sendOk(requestId, JSON.stringify(this.currentPlaybackStatusObj()));
        return true;
      case 'audio.setRate':
        this.handleAudioSetRate(requestId, payload);
        return true;
      case 'audio.setVolume':
        this.handleAudioSetVolume(requestId, payload);
        return true;
      case 'audio.getSystemVolume':
        this.handleGetSystemVolume(requestId).catch(() => {});
        return true;
      case 'audio.setSystemVolume':
        this.handleSetSystemVolume(requestId, payload).catch(() => {});
        return true;
      case 'audio.setSpectrum':
        this.handleAudioSetSpectrum(requestId, payload);
        return true;
      case 'audio.status':
        this.sendOk(requestId, JSON.stringify(this.currentPlaybackStatusObj()));
        return true;
      case 'audio.setNowPlaying':
        this.handleAudioSetNowPlaying(requestId, payload).catch(() => {});
        return true;
      case 'audio.clearNowPlaying':
        this.clearNowPlayingSession().then(() => {
          this.sendOk(requestId, '{"cleared":true}');
        }).catch(() => {
          this.sendOk(requestId, '{"cleared":true}');
        });
        return true;
      case 'media.playNative':
        this.handlePlayNativeMedia(requestId, payload);
        return true;
      case 'widget.update':
        this.handleWidgetUpdate(requestId, payload).catch(() => {});
        return true;
      case 'widget.remove':
        this.handleWidgetRemove(requestId, payload).catch(() => {});
        return true;
      case 'widget.list':
        this.handleWidgetList(requestId);
        return true;
      default:
        return false;
    }
  }

  // MARK: - Device Info & Permissions

  /** 同时提供旧能力列表和真实参数限制，查询能力不会打开系统界面。 */
  private handleCapabilities(requestId: string): void {
    const caps: string[] = [
      'audio.record',
      'audio.play',
      'audio.nowPlaying',
      'native.audio.nowPlaying',
      'native.audio.lyrics',
      'native.audio.customActions',
      'native.audio.systemVolume',
      'native.widget',
      'media.playNative',
      'device.info',
      'device.permission',
      'device.haptic',
      'device.clipboard',
      'device.clipboard.read',
      'device.share',
      'device.keepAwake',
      'device.notify',
      'device.pickMedia',
      'device.pickFile',
      'device.saveMedia',
      'device.authenticate'
    ];
    const isDark = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? true;
    const reminderSupported = HarmonyPluginNotificationService.isReminderSupported();
    const notifyParameters: Record<string, string> = {
      'title': 'supported', 'body': 'supported', 'id': 'supported',
      'delaySec': reminderSupported ? 'supported' : 'unsupported'
    };
    const notifyFeature: Record<string, Object> = {
      'support': 'partial', 'parameters': notifyParameters,
      'resultObservation': 'scheduled',
      'limitations': reminderSupported
        ? ['POSITIVE_DELAY_REQUIRES_SAFE_INTEGER_SECONDS', 'SYSTEM_REMINDER_QUOTA']
        : ['SYSTEM_REMINDER_UNAVAILABLE']
    };
    const features = HarmonyPluginPickerService.features(this.getContext());
    const scanner = HarmonyPluginScanManager.shared();
    features['device.scanCode'] = scanner.feature(this.getContext());
    if (scanner.available(this.getContext())) { caps.push('device.scanCode'); }
    if (HarmonyPluginPickerService.hasCamera(this.getContext())) { caps.push('device.camera'); }
    features['device.notify'] = notifyFeature;
    const hasContext = this.getContext() !== null;
    const nowPlayingSupport = hasContext && canIUse('SystemCapability.Multimedia.AVSession.Core')
      ? 'supported' : 'unavailable';
    const nowPlayingParameters: Record<string, string> = {
      'timedLyrics': hasContext ? 'supported' : 'unavailable',
      'commandForwarding': nowPlayingSupport,
      'customActions': nowPlayingSupport,
      'customButtons': 'unsupported'
    };
    features['audio.setNowPlaying'] = {
      'support': hasContext ? 'partial' : 'unavailable',
      'parameters': nowPlayingParameters,
      'limitations': nowPlayingSupport === 'supported' ? ['SYSTEM_CUSTOM_BUTTONS_UNAVAILABLE'] : ['AVSESSION_UNAVAILABLE']
    } as Record<string, Object>;
    const spectrumParameters: Record<string, string> = { 'enabled': 'unsupported' };
    features['audio.setSpectrum'] = {
      'support': 'unsupported',
      'parameters': spectrumParameters,
      'limitations': ['AVPLAYER_PCM_OUTPUT_UNAVAILABLE']
    } as Record<string, Object>;
    const saveParameters: Record<string, string> = {
      'destination.documents': hasContext ? 'supported' : 'unavailable',
      'destination.photos': 'unsupported',
      'mimeType': 'supported'
    };
    features['device.saveMedia'] = {
      'support': hasContext ? 'partial' : 'unavailable',
      'parameters': saveParameters,
      'limitations': hasContext ? ['DOCUMENT_PICKER', 'REQUIRES_RECOGNIZED_MEDIA'] : ['NO_UI_CONTEXT']
    } as Record<string, Object>;
    const recordParameters: Record<string, string> = { 'format.m4a': 'supported', 'format.wav': 'unsupported' };
    features['audio.record.start'] = {
      'support': 'partial',
      'parameters': recordParameters,
      'limitations': ['AAC_M4A_ONLY', 'MICROPHONE_PERMISSION_REQUIRED']
    } as Record<string, Object>;
    const obj: Record<string, Object> = {
      'platform': 'harmony',
      'osVersion': deviceInfo.osFullName || `API ${deviceInfo.sdkApiVersion}`,
      'appVersion': this.resolveAppVersion(),
      'deviceModel': deviceInfo.marketName || deviceInfo.productModel || 'HarmonyOS',
      'networkType': this.currentNetworkType(),
      'isDark': isDark,
      'capabilities': caps,
      'features': features
    };
    this.sendOk(requestId, JSON.stringify(obj));
  }

  private handleDeviceInfo(requestId: string): void {
    let width = 412;
    let height = 892;
    let density = 3.0;
    try {
      const disp = display.getDefaultDisplaySync();
      density = disp.densityPixels > 0 ? disp.densityPixels : 3.0;
      width = Math.round(disp.width / density);
      height = Math.round(disp.height / density);
    } catch {
      // use fallback viewport
    }
    const isDark = AppStorage.get<boolean>(HarmonyAppearanceStore.KEY_IS_DARK) ?? true;
    const locale = AppStorage.get<string>(HarmonyAppearanceStore.KEY_LOCALE) ?? 'zh-CN';
    const obj: Record<string, Object> = {
      'platform': 'harmony',
      'osVersion': deviceInfo.osFullName || `API ${deviceInfo.sdkApiVersion}`,
      'appVersion': this.resolveAppVersion(),
      'deviceModel': deviceInfo.marketName || deviceInfo.productModel || 'HarmonyOS',
      'networkType': this.currentNetworkType(),
      'locale': locale,
      'isDark': isDark,
      'screenWidth': width,
      'screenHeight': height,
      'pixelRatio': density
    };
    this.sendOk(requestId, JSON.stringify(obj));
  }

  private async handlePermission(requestId: string, payload: Record<string, Object>): Promise<void> {
    const perm = typeof payload['permission'] === 'string' ? (payload['permission'] as string).toLowerCase() : '';
    const shouldRequest = typeof payload['request'] === 'boolean' ? (payload['request'] as boolean) : false;

    if (perm === 'photos') {
      // 鸿蒙 PhotoViewPicker / DocumentViewPicker 安全选择器无需额外存储权限
      this.sendOk(requestId, `{"permission":"photos","status":"granted"}`);
      return;
    }
    if (perm === 'overlay') {
      this.sendOk(requestId, `{"permission":"overlay","status":"unsupported"}`);
      return;
    }
    if (perm === 'notifications') {
      try {
        const enabled = await notificationManager.isNotificationEnabled();
        if (enabled) {
          this.sendOk(requestId, `{"permission":"notifications","status":"granted"}`);
          return;
        }
        if (shouldRequest) {
          const ctx = this.getContext();
          if (ctx) {
            await notificationManager.requestEnableNotification(ctx);
            const after = await notificationManager.isNotificationEnabled();
            this.sendOk(requestId, `{"permission":"notifications","status":${JSON.stringify(after ? 'granted' : 'denied')}}`);
            return;
          }
        }
        this.sendOk(requestId, `{"permission":"notifications","status":"denied"}`);
      } catch {
        this.sendOk(requestId, `{"permission":"notifications","status":"undetermined"}`);
      }
      return;
    }

    let ohosPerm: Permissions | null = null;
    if (perm === 'microphone') {
      ohosPerm = 'ohos.permission.MICROPHONE';
    } else if (perm === 'camera') {
      ohosPerm = 'ohos.permission.CAMERA';
    } else {
      this.sendErr(requestId, 'INVALID_PERMISSION', 400, `Unsupported permission: ${perm}`);
      return;
    }

    const granted = await this.checkOrRequestOhosPermission(ohosPerm, shouldRequest);
    const status = granted ? 'granted' : (shouldRequest ? 'denied' : 'undetermined');
    this.sendOk(requestId, `{"permission":${JSON.stringify(perm)},"status":${JSON.stringify(status)}}`);
  }

  /** 复用系统访问令牌检查和前台权限申请，明确返回拒绝而不代替后续能力错误。 */
  async checkOrRequestOhosPermission(permission: Permissions, shouldRequest: boolean): Promise<boolean> {
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const bundleInfo = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const tokenId = bundleInfo.appInfo.accessTokenId;
      const grantStatus = atManager.checkAccessTokenSync(tokenId, permission);
      if (grantStatus === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        return true;
      }
      if (!shouldRequest) {
        return false;
      }
      const ctx = this.getContext();
      if (!ctx) {
        return false;
      }
      const res = await atManager.requestPermissionsFromUser(ctx, [permission]);
      return res.authResults.length > 0 && res.authResults[0] === 0;
    } catch {
      return false;
    }
  }

  private async handleClipboardRead(requestId: string): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      const text = data.getPrimaryText() ?? '';
      this.sendOk(requestId, `{"text":${JSON.stringify(text)}}`);
    } catch {
      this.sendOk(requestId, '{"text":""}');
    }
  }

  /** 复制文本或 URL 并准确反馈结果；无法消费的分享参数必须明确拒绝。 */
  private handleShare(requestId: string, payload: Record<string, Object>): void {
    if (payload['base64'] !== undefined) {
      this.sendErr(requestId, 'UNSUPPORTED_PARAMETER', 400, '鸿蒙暂不支持二进制分享');
      return;
    }
    for (const key of ['title', 'mimeType', 'fileName']) {
      if (payload[key] !== undefined) {
        this.sendErr(requestId, 'UNSUPPORTED_PARAMETER', 400, `鸿蒙剪贴板分享不支持参数 ${key}`);
        return;
      }
    }
    const text = typeof payload['text'] === 'string' ? (payload['text'] as string) : '';
    const url = typeof payload['url'] === 'string' ? (payload['url'] as string) : '';
    const combined = [text, url].filter((s: string) => s.length > 0).join('\n');
    if (combined.length === 0) {
      this.sendErr(requestId, 'EMPTY_SHARE', 400, '缺少可分享的内容');
      return;
    }
    try {
      this.writeShareClipboard(combined);
      this.sendOk(requestId, '{"outcome":"copied","completed":false,"cancelled":false}');
    } catch {
      this.sendErr(requestId, 'SHARE_FAILED', 500, '复制分享内容失败');
    }
  }

  private async handleKeepAwake(requestId: string, payload: Record<string, Object>): Promise<void> {
    const enabled = typeof payload['enabled'] === 'boolean' ? (payload['enabled'] as boolean) : false;
    this.keepAwakeEnabled = enabled;
    await this.applyKeepAwake(enabled);
    this.sendOk(requestId, `{"enabled":${enabled ? 'true' : 'false'}}`);
  }

  private async applyKeepAwake(enabled: boolean): Promise<void> {
    const ctx = this.getContext();
    if (!ctx) {
      return;
    }
    try {
      const win = await window.getLastWindow(ctx);
      await win.setWindowKeepScreenOn(enabled);
    } catch {
      // ignore window errors
    }
  }

  /** 立即通知及整数秒延迟提醒均交给系统托管，不用进程定时器冒充持久安排。 */
  private async handleNotify(requestId: string, payload: Record<string, Object>): Promise<void> {
    // 正式桥传入的 payload 保留 requestId 元数据；只接纳与已解析请求一致的标识。
    const transportRequestId = payload['requestId'];
    if (transportRequestId !== undefined && (typeof transportRequestId !== 'string' || transportRequestId !== requestId)) {
      this.sendErr(requestId, 'INVALID_REQUEST_ID', 400, '通知请求标识与桥接元数据不一致');
      return;
    }
    const supportedParameters = ['title', 'body', 'id', 'delaySec', 'requestId'];
    const unsupportedParameter = Object.keys(payload).find(key => !supportedParameters.includes(key));
    if (unsupportedParameter !== undefined) {
      this.sendErr(requestId, 'UNSUPPORTED_PARAMETER', 400, `鸿蒙通知不支持参数 ${unsupportedParameter}`);
      return;
    }
    const rawTitle = payload['title'];
    if (typeof rawTitle !== 'string') {
      this.sendErr(requestId, 'INVALID_NOTIFICATION', 400, '通知标题必须是字符串');
      return;
    }
    const title = rawTitle.trim();
    if (title.length === 0) {
      this.sendErr(requestId, 'INVALID_NOTIFICATION', 400, '通知标题不能为空');
      return;
    }
    const rawBody = payload['body'];
    if (rawBody !== undefined && typeof rawBody !== 'string') {
      this.sendErr(requestId, 'INVALID_NOTIFICATION_BODY', 400, '通知内容必须是字符串');
      return;
    }
    const body = typeof rawBody === 'string' ? rawBody.trim() : '';
    const rawId = payload['id'];
    if (rawId !== undefined && (typeof rawId !== 'string' || (rawId as string).length === 0)) {
      this.sendErr(requestId, 'INVALID_NOTIFICATION_ID', 400, '通知标识必须是非空字符串');
      return;
    }
    const delaySec = payload['delaySec'];
    if (delaySec !== undefined && (typeof delaySec !== 'number' || !Number.isFinite(delaySec as number) || (delaySec as number) < 0)) {
      this.sendErr(requestId, 'INVALID_NOTIFICATION_DELAY', 400, '通知延迟必须是非负有限数字');
      return;
    }
    if (typeof delaySec === 'number' && delaySec > 0 && !Number.isSafeInteger(delaySec)) {
      this.sendErr(requestId, 'UNSUPPORTED_PARAMETER', 400, '鸿蒙系统提醒的正延迟只支持安全范围内的整数秒');
      return;
    }
    if (typeof delaySec === 'number' && delaySec > 0 && !HarmonyPluginNotificationService.isReminderSupported()) {
      this.sendErr(requestId, 'UNSUPPORTED_PARAMETER', 400, '当前系统没有提醒代理能力，请使用立即通知');
      return;
    }
    try {
      const idStr = typeof rawId === 'string' ? rawId : `plugin_${util.generateRandomUUID()}`;
      const pluginId = this.activePluginId.trim();
      // 长度前缀无损区分插件和调用方标识；持久注册表分配无碰撞的系统数值 ID。
      const label = `${pluginId.length}:${pluginId}${idStr}`;
      const ctx = this.getContext();
      if (!ctx) {
        this.sendErr(requestId, 'NO_CONTEXT', 500, '当前没有可提交系统通知的应用上下文');
        return;
      }
      let enabled = await this.notificationIsEnabled();
      if (!enabled && ctx) {
        await this.requestNotificationPermission(ctx);
        enabled = await this.notificationIsEnabled();
      }
      if (!enabled) {
        this.sendErr(requestId, 'PERMISSION_DENIED', 403, '未获得系统通知权限');
        return;
      }
      await HarmonyPluginNotificationService.submit(ctx, label, title, body,
        typeof delaySec === 'number' ? delaySec : 0, this.publishNotification);
      this.sendOk(requestId, `{"scheduled":true,"id":${JSON.stringify(idStr)},"mechanism":"system","persistent":true}`);
    } catch (err) {
      const code = err ? (err as BusinessError).code : 0;
      if (code === 201 || code === 1700001 || code === 1600004 || code === 1600005 || code === 1600014 || code === 1600020) {
        this.sendErr(requestId, 'PERMISSION_DENIED', 403, '系统通知或通知渠道权限未开启');
        return;
      }
      if (code === 1700002) {
        this.sendErr(requestId, 'NOTIFY_LIMIT_REACHED', 429, '系统提醒数量已达上限，请清理已有提醒后重试');
        return;
      }
      this.sendErr(requestId, 'NOTIFY_FAILED', 500, err ? String(err) : '发送本地通知失败');
    }
  }

  /** 媒体选择与文件选择共享真实系统驱动、严格参数和一次结算协调器。 */
  private async handlePickMedia(requestId: string, payload: Record<string, Object>): Promise<void> {
    await this.pluginPicker().handle('device.pickMedia', requestId, payload);
  }

  /** 文件过滤必须经过系统预筛及实际结果校验，不把读取错误当作取消。 */
  private async handlePickFile(requestId: string, payload: Record<string, Object>): Promise<void> {
    await this.pluginPicker().handle('device.pickFile', requestId, payload);
  }

  /** 将选择器固定在桥创建时的认证身份，账号切换或释放后禁止交付旧文件。 */
  private pluginPicker(): HarmonyPluginPickerService {
    if (!this.pickerService) {
      this.pickerService = new HarmonyPluginPickerService(this.getContext, (): boolean => {
        const repo = MoviePilotRepository.shared();
        return !this.widgetOwnerClosed && repo.nativePasskeySession() === this.widgetOwnerGeneration &&
          repo.token === this.widgetOwnerToken && this.getAuthToken() === this.widgetOwnerToken &&
          repo.baseUrl === this.widgetOwnerServer && repo.userName === this.widgetOwnerUser &&
          String(this.getServerUrl()).replace(/\/+$/, '') === this.widgetOwnerServer;
      }, (permission: Permissions): Promise<boolean> => this.checkOrRequestOhosPermission(permission, true), this.sendResponse);
    }
    return this.pickerService;
  }

  /** 验证系统识别的媒体格式，等待文档选择器实际完成后报告保存结果。 */
  private async handleSaveMedia(requestId: string, payload: Record<string, Object>): Promise<void> {
    const context = this.getContext();
    if (!context || !this.deviceOwnerCurrent()) {
      this.sendErr(requestId, 'NO_CONTEXT', 409, '原设备会话已失效');
      return;
    }
    const bytes = await this.resolveMediaBytes(payload);
    if (!this.deviceOwnerCurrent()) { return; }
    if (!bytes || bytes.byteLength === 0 || bytes.byteLength > HarmonyPluginNativeCapabilities.MAX_BASE64_BYTES) {
      this.sendErr(requestId, 'INVALID_MEDIA', 400, '无法获取待保存的媒体内容');
      return;
    }
    const data = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
    const format = await this.identifySaveMedia(data);
    if (!this.deviceOwnerCurrent()) { return; }
    if (!format) {
      this.sendErr(requestId, 'INVALID_MEDIA', 400, '无法识别待保存的媒体格式');
      return;
    }
    const fileName = typeof payload['fileName'] === 'string' ? (payload['fileName'] as string).trim() : '';
    const cleanName = fileName.replace(/[<>:"/\\|?*\x00-\x1F]/g, '_').replace(/^\.+/, '');
    const defaultName = `moviepilot_${Date.now()}${format.extension}`;
    const gate = HarmonyPluginDeviceUiGate.shared();
    const lease = gate.acquire(HarmonyPluginDeviceUiGate.ownerIdentity(), 'saveMedia');
    if (!lease) {
      this.sendErr(requestId, 'PICKER_BUSY', 409, '已有设备界面正在使用');
      return;
    }
    try {
      const docPicker = new picker.DocumentViewPicker(context);
      const saveOpt = new picker.DocumentSaveOptions();
      saveOpt.newFileNames = [cleanName || defaultName];
      const uris = await docPicker.save(saveOpt);
      if (!this.deviceOwnerCurrent()) { return; }
      if (uris.length === 0) {
        this.sendOk(requestId, '{"saved":false,"cancelled":true}');
        return;
      }
      const f = fileIo.openSync(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        const written = fileIo.writeSync(f.fd, data);
        if (written !== data.byteLength) { throw new Error('媒体文件未写完整'); }
      } finally {
        fileIo.closeSync(f);
      }
      this.sendOk(requestId, JSON.stringify({ saved: true, mimeType: format.mimeType, destination: 'documents' }));
    } catch (err) {
      if (this.deviceOwnerCurrent()) {
        this.sendErr(requestId, 'SAVE_MEDIA_FAILED', 500, err ? String(err) : '保存媒体失败');
      }
    } finally {
      gate.release(lease);
    }
  }

  /** 先读取图像元数据，再用系统音视频解析器识别实际编码。 */
  private async identifySaveMedia(buffer: ArrayBuffer): Promise<PluginMediaFormat | null> {
    let source: image.ImageSource | null = null;
    try {
      source = image.createImageSource(buffer);
      const mimeType = (await source.getImageInfo()).mimeType.toLowerCase();
      if (mimeType.startsWith('image/')) {
        return { mimeType, extension: mimeType === 'image/jpeg' ? '.jpg' : `.${mimeType.split('/')[1].split('+')[0]}` };
      }
    } catch { /* 继续尝试读取音视频元数据。 */ }
    finally {
      if (source) { await source.release().catch(() => {}); }
    }
    if (!canIUse('SystemCapability.Multimedia.Media.AVMetadataExtractor')) { return null; }
    let extractor: media.AVMetadataExtractor | null = null;
    try {
      extractor = await media.createAVMetadataExtractor();
      const bytes = new Uint8Array(buffer);
      extractor.dataSrc = {
        fileSize: buffer.byteLength,
        callback: (out: ArrayBuffer, requested: number, pos?: number): number => {
          if (pos === undefined || pos < 0) { return -2; }
          const count = Math.min(requested, bytes.byteLength - pos, out.byteLength);
          if (count <= 0) { return -1; }
          new Uint8Array(out).set(bytes.subarray(pos, pos + count));
          return count;
        }
      };
      const meta = await extractor.fetchMetadata();
      let mimeType = (meta.mimeType ?? '').split(';')[0].trim().toLowerCase();
      if (mimeType === 'video/mp4' && meta.hasVideo === 'no' && meta.hasAudio === 'yes') { mimeType = 'audio/mp4'; }
      if (!mimeType.startsWith('audio/') && !mimeType.startsWith('video/')) { return null; }
      const suffixes: Record<string, string> = { 'audio/mp4': '.m4a', 'audio/mpeg': '.mp3', 'video/mp4': '.mp4',
        'video/quicktime': '.mov', 'video/x-matroska': '.mkv', 'audio/x-wav': '.wav' };
      return { mimeType, extension: suffixes[mimeType] ?? '' };
    } catch {
      return null;
    } finally {
      if (extractor) { await extractor.release().catch(() => {}); }
    }
  }

  /** 使用唯一的数据源读取媒体，鉴权请求仅使用校验过的插件 API 路径。 */
  private async resolveMediaBytes(payload: Record<string, Object>): Promise<Uint8Array | null> {
    const rawB64 = typeof payload['base64'] === 'string' ? (payload['base64'] as string) : '';
    if (rawB64.length > 0) {
      try {
        const data = this.stripDataUriPrefix(rawB64);
        if (data.length > Math.ceil(HarmonyPluginNativeCapabilities.MAX_BASE64_BYTES / 3) * 4) { return null; }
        return this.base64Helper.decodeSync(data);
      } catch {
        return null;
      }
    }
    const rawApi = typeof payload['apiPath'] === 'string' ? (payload['apiPath'] as string) : '';
    if (rawApi.length > 0) {
      const normalized = RustCoreBridge.validatePluginApiPath(rawApi);
      const origin = this.getServerUrl();
      const token = this.getAuthToken();
      if (!normalized || origin.length === 0 || token.length === 0) {
        return null;
      }
      return await this.downloadBytes(`${origin}${normalized}`, { 'Authorization': `Bearer ${token}` });
    }
    const rawUrl = typeof payload['url'] === 'string' ? (payload['url'] as string) : '';
    if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      return await this.downloadBytes(rawUrl, {});
    }
    return null;
  }

  private async downloadBytes(url: string, headers: Record<string, string>): Promise<Uint8Array | null> {
    const req = http.createHttp();
    try {
      const resp = await req.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 15000,
        readTimeout: 30000,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
      req.destroy();
      if (resp.responseCode >= 200 && resp.responseCode < 300 && resp.result instanceof ArrayBuffer) {
        return new Uint8Array(resp.result);
      }
      return null;
    } catch {
      try { req.destroy(); } catch { /* ignore */ }
      return null;
    }
  }

  /** 自定义扫码使用进程唯一相机协调器，严格参数和原桥身份均由专用服务管理。 */
  private async handleScanCode(requestId: string, payload: Record<string, Object>): Promise<void> {
    if (!this.scanService) {
      this.scanService = new HarmonyPluginScanService(this.getContext, (): boolean => this.deviceOwnerCurrent(),
        (): Promise<boolean> => HarmonyPluginScanKitDriver.requestPermission(this.getContext()), this.sendResponse);
    }
    await this.scanService.handle(requestId, payload);
  }

  /** 设备界面异步完成必须仍属于创建桥时的认证身份，不能交付给后来账号。 */
  private deviceOwnerCurrent(): boolean {
    const repo = MoviePilotRepository.shared();
    return !this.widgetOwnerClosed && repo.nativePasskeySession() === this.widgetOwnerGeneration &&
      repo.token === this.widgetOwnerToken && this.getAuthToken() === this.widgetOwnerToken &&
      repo.baseUrl === this.widgetOwnerServer && repo.userName === this.widgetOwnerUser &&
      String(this.getServerUrl()).replace(/\/+$/, '') === this.widgetOwnerServer;
  }

  /** HTML 上传交给真实系统选择器，返回 URI 并保留原宿主的文件寿命。 */
  handleHtmlFileSelector(selector: FileSelectorParam, result: FileSelectorResult,
    feedback: (message: string) => void): boolean {
    return this.pluginPicker().handleHtml(selector, result, feedback);
  }

  private handleAuthenticate(requestId: string, payload: Record<string, Object>): void {
    const reason = typeof payload['reason'] === 'string' && (payload['reason'] as string).length > 0
      ? (payload['reason'] as string)
      : '验证身份以继续插件操作';
    try {
      const authParam: userAuth.AuthParam = {
        challenge: new Uint8Array([49, 49, 49, 49, 49, 49]),
        authType: [userAuth.UserAuthType.PIN, userAuth.UserAuthType.FACE, userAuth.UserAuthType.FINGERPRINT],
        authTrustLevel: userAuth.AuthTrustLevel.ATL1
      };
      const widgetParam: userAuth.WidgetParam = { title: reason };
      const instance = userAuth.getUserAuthInstance(authParam, widgetParam);
      instance.on('result', {
        onResult: (res: userAuth.UserAuthResult) => {
          const ok = res.result === userAuth.UserAuthResultCode.SUCCESS;
          this.sendOk(requestId, `{"authenticated":${ok ? 'true' : 'false'},"biometryType":"system"}`);
        }
      });
      instance.start();
    } catch {
      this.sendOk(requestId, '{"authenticated":false,"biometryType":"none"}');
    }
  }

  // MARK: - Audio Recording (`audio.record.*`)

  /** 先检查录音容器；系统录音器的 AAC/M4A 结果保持原始媒体类型。 */
  private async handleRecordStart(requestId: string, payload: Record<string, Object>): Promise<void> {
    if (payload['format'] !== undefined && payload['format'] !== 'm4a') {
      this.sendErr(requestId, 'UNSUPPORTED_PARAMETER', 400, '当前设备桥支持 M4A 录音');
      return;
    }
    const granted = await this.checkOrRequestOhosPermission('ohos.permission.MICROPHONE', true);
    if (!granted) {
      this.sendErr(requestId, 'PERMISSION_DENIED', 403, '未获得麦克风权限，请在系统设置中允许访问麦克风');
      return;
    }
    const ctx = this.getContext();
    if (!ctx) {
      this.sendErr(requestId, 'NO_CONTEXT', 500, '无法获取录音上下文');
      return;
    }
    await this.cancelActiveRecording(false);
    await this.stopInlinePlayback(false);

    const sampleRate = typeof payload['sampleRate'] === 'number'
      ? Math.max(8000, Math.min(48000, Math.floor(payload['sampleRate'] as number)))
      : 44100;
    const channels = typeof payload['channels'] === 'number'
      ? Math.max(1, Math.min(2, Math.floor(payload['channels'] as number)))
      : 1;
    const bitRate = typeof payload['bitRate'] === 'number'
      ? Math.max(16000, Math.min(256000, Math.floor(payload['bitRate'] as number)))
      : 96000;
    const maxSec = typeof payload['maxDurationSec'] === 'number'
      ? Math.max(1, Math.min(1800, payload['maxDurationSec'] as number))
      : 300;
    const metering = typeof payload['metering'] === 'boolean' ? (payload['metering'] as boolean) : true;

    try {
      const recId = `rec_${Date.now()}`;
      const path = `${ctx.cacheDir}/${recId}.m4a`;
      const f = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const recorder = await media.createAVRecorder();
      this.avRecorder = recorder;
      this.recordingId = recId;
      this.recordFilePath = path;
      this.recordFileFd = f.fd;

      await recorder.prepare({
        audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: {
          audioBitrate: bitRate,
          audioChannels: channels,
          audioCodec: media.CodecMimeType.AUDIO_AAC,
          audioSampleRate: sampleRate,
          fileFormat: media.ContainerFormatType.CFT_MPEG_4A
        },
        url: `fd://${f.fd}`
      });
      await recorder.start();

      const now = Date.now();
      this.recordStartedAtMs = now;
      this.recordPausedAccumMs = 0;
      this.recordPausedAtMs = 0;
      this.recordMaxDurationMs = Math.round(maxSec * 1000);
      this.recordMetering = metering;
      this.isRecordingPaused = false;
      this.startRecordingTimer();

      this.sendDeviceEvent('audio.record.state', `{"recordingId":${JSON.stringify(recId)},"state":"recording","durationMs":0}`);
      this.sendOk(requestId, `{"recordingId":${JSON.stringify(recId)},"mimeType":"audio/mp4","format":"m4a","startedAt":${now}}`);
    } catch (err) {
      await this.cancelActiveRecording(false);
      this.sendErr(requestId, 'RECORD_START_FAILED', 500, err ? String(err) : '无法启动鸿蒙原生录音');
    }
  }

  private async handleRecordPause(requestId: string): Promise<void> {
    if (!this.avRecorder || this.recordingId.length === 0) {
      this.sendErr(requestId, 'NOT_RECORDING', 400, '当前未在录音');
      return;
    }
    if (!this.isRecordingPaused) {
      try { await this.avRecorder.pause(); } catch { /* ignore */ }
      this.isRecordingPaused = true;
      this.recordPausedAtMs = Date.now();
    }
    const dur = this.currentRecordingDurationMs();
    this.sendDeviceEvent('audio.record.state', `{"recordingId":${JSON.stringify(this.recordingId)},"state":"paused","durationMs":${dur}}`);
    this.sendOk(requestId, `{"recordingId":${JSON.stringify(this.recordingId)},"state":"paused","durationMs":${dur}}`);
  }

  private async handleRecordResume(requestId: string): Promise<void> {
    if (!this.avRecorder || this.recordingId.length === 0) {
      this.sendErr(requestId, 'NOT_RECORDING', 400, '当前未在录音');
      return;
    }
    if (this.isRecordingPaused) {
      if (this.recordPausedAtMs > 0) {
        this.recordPausedAccumMs += Math.max(0, Date.now() - this.recordPausedAtMs);
      }
      this.recordPausedAtMs = 0;
      this.isRecordingPaused = false;
      try { await this.avRecorder.resume(); } catch { /* ignore */ }
    }
    const dur = this.currentRecordingDurationMs();
    this.sendDeviceEvent('audio.record.state', `{"recordingId":${JSON.stringify(this.recordingId)},"state":"recording","durationMs":${dur}}`);
    this.sendOk(requestId, `{"recordingId":${JSON.stringify(this.recordingId)},"state":"recording","durationMs":${dur}}`);
  }

  private async handleRecordStop(requestId: string, payload: Record<string, Object>): Promise<void> {
    if (!this.avRecorder || this.recordingId.length === 0) {
      this.sendErr(requestId, 'NOT_RECORDING', 400, '当前没有进行中的录音');
      return;
    }
    const includeBase64 = typeof payload['includeBase64'] === 'boolean' ? (payload['includeBase64'] as boolean) : true;
    const recId = this.recordingId;
    const path = this.recordFilePath;
    const dur = this.currentRecordingDurationMs();

    this.stopRecordingTimer();
    try { await this.avRecorder.stop(); } catch { /* ignore */ }
    try { await this.avRecorder.release(); } catch { /* ignore */ }
    this.avRecorder = null;
    if (this.recordFileFd >= 0) {
      try { fileIo.closeSync(this.recordFileFd); } catch { /* ignore */ }
      this.recordFileFd = -1;
    }
    this.recordingId = '';
    this.recordFilePath = '';
    this.recordStartedAtMs = 0;
    this.recordPausedAtMs = 0;
    this.recordPausedAccumMs = 0;
    this.isRecordingPaused = false;

    let sizeBytes = 0;
    let b64 = '';
    let truncated = false;
    try {
      const f = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(f.fd);
      sizeBytes = stat.size;
      if (includeBase64 && sizeBytes > 0 && sizeBytes <= HarmonyPluginNativeCapabilities.MAX_BASE64_BYTES) {
        const buf = new ArrayBuffer(sizeBytes);
        const readLen = fileIo.readSync(f.fd, buf);
        b64 = this.base64Helper.encodeToStringSync(new Uint8Array(buf, 0, readLen));
      } else if (includeBase64 && sizeBytes > HarmonyPluginNativeCapabilities.MAX_BASE64_BYTES) {
        truncated = true;
      }
      fileIo.closeSync(f);
    } catch {
      // ignore read failure
    }
    try { fileIo.unlinkSync(path); } catch { /* ignore */ }

    const out: Record<string, Object> = {
      'recordingId': recId,
      'durationMs': dur,
      'sizeBytes': sizeBytes,
      'mimeType': 'audio/mp4',
      'fileName': `${recId}.m4a`,
      'truncated': truncated
    };
    if (b64.length > 0) {
      out['base64'] = b64;
    }
    this.sendDeviceEvent('audio.record.state', `{"recordingId":${JSON.stringify(recId)},"state":"stopped","durationMs":${dur}}`);
    this.sendOk(requestId, JSON.stringify(out));
  }

  private async cancelActiveRecording(emitEvent: boolean): Promise<void> {
    const recId = this.recordingId;
    const path = this.recordFilePath;
    this.stopRecordingTimer();
    if (this.avRecorder) {
      try { await this.avRecorder.stop(); } catch { /* ignore */ }
      try { await this.avRecorder.release(); } catch { /* ignore */ }
      this.avRecorder = null;
    }
    if (this.recordFileFd >= 0) {
      try { fileIo.closeSync(this.recordFileFd); } catch { /* ignore */ }
      this.recordFileFd = -1;
    }
    if (path.length > 0) {
      try { fileIo.unlinkSync(path); } catch { /* ignore */ }
    }
    this.recordingId = '';
    this.recordFilePath = '';
    this.recordStartedAtMs = 0;
    this.recordPausedAtMs = 0;
    this.recordPausedAccumMs = 0;
    this.isRecordingPaused = false;
    if (emitEvent && recId.length > 0) {
      this.sendDeviceEvent('audio.record.state', `{"recordingId":${JSON.stringify(recId)},"state":"cancelled","durationMs":0}`);
    }
  }

  private startRecordingTimer(): void {
    this.stopRecordingTimer();
    this.recordTimer = setInterval(() => {
      if (!this.avRecorder || this.recordingId.length === 0 || this.isRecordingPaused) {
        return;
      }
      const dur = this.currentRecordingDurationMs();
      if (this.recordMetering) {
        this.avRecorder.getAudioCapturerMaxAmplitude().then((amp: number) => {
          const clamped = Math.max(0, Math.min(32767, amp));
          const normalized = clamped / 32767.0;
          const db = clamped > 0 ? 20.0 * Math.log10(normalized) : -60.0;
          this.sendDeviceEvent(
            'audio.record.level',
            `{"recordingId":${JSON.stringify(this.recordingId)},"durationMs":${dur},"meteringDb":${db.toFixed(2)},"normalizedLevel":${normalized.toFixed(4)}}`
          );
        }).catch(() => {});
      }
      if (dur >= this.recordMaxDurationMs) {
        this.isRecordingPaused = true;
        this.recordPausedAtMs = Date.now();
        this.avRecorder.pause().catch(() => {});
        this.sendDeviceEvent(
          'audio.record.state',
          `{"recordingId":${JSON.stringify(this.recordingId)},"state":"paused","durationMs":${dur},"message":"已达最大录音时长上限"}`
        );
      }
    }, 150);
  }

  private stopRecordingTimer(): void {
    if (this.recordTimer !== -1) {
      clearInterval(this.recordTimer);
      this.recordTimer = -1;
    }
  }

  private currentRecordingDurationMs(): number {
    if (this.recordStartedAtMs <= 0) {
      return 0;
    }
    const endRef = this.recordPausedAtMs > 0 ? this.recordPausedAtMs : Date.now();
    return Math.max(0, endRef - this.recordStartedAtMs - this.recordPausedAccumMs);
  }

  private currentRecordStatusObj(): Record<string, Object> {
    if (!this.avRecorder || this.recordingId.length === 0) {
      return { 'state': 'idle', 'durationMs': 0 };
    }
    return {
      'state': this.isRecordingPaused ? 'paused' : 'recording',
      'recordingId': this.recordingId,
      'durationMs': this.currentRecordingDurationMs()
    };
  }

  // MARK: - Inline Audio Playback (`audio.*`)

  /** 启动插件音频，异步切源时只允许最新请求提交播放器。 */
  private async handleAudioPlay(requestId: string, payload: Record<string, Object>): Promise<void> {
    const stopping = this.stopInlinePlayback(false);
    const generation = this.playbackSequence;
    await stopping;
    if (generation !== this.playbackSequence) {
      this.sendErr(requestId, 'AUDIO_PLAY_FAILED', 409, '播放请求已替换');
      return;
    }

    const loop = typeof payload['loop'] === 'boolean' ? (payload['loop'] as boolean) : false;
    const volume = typeof payload['volume'] === 'number' ? Math.max(0, Math.min(1, payload['volume'] as number)) : 1.0;
    const rate = typeof payload['rate'] === 'number' ? Math.max(0.5, Math.min(2.0, payload['rate'] as number)) : 1.0;
    const startPosMs = typeof payload['startPositionMs'] === 'number' ? Math.max(0, Math.floor(payload['startPositionMs'] as number)) : 0;
    const expectedDuration = typeof payload['durationMs'] === 'number' ? payload['durationMs'] as number : 0;
    const showInStatusBar = typeof payload['showInStatusBar'] === 'boolean' ? (payload['showInStatusBar'] as boolean) : true;
    const playTitle = typeof payload['title'] === 'string' ? (payload['title'] as string).trim() : '';
    const playArtist = typeof payload['artist'] === 'string' ? (payload['artist'] as string).trim() : '';
    const playAlbum = typeof payload['album'] === 'string' ? (payload['album'] as string).trim() : '';
    const playArtworkUrl = typeof payload['artworkUrl'] === 'string' ? (payload['artworkUrl'] as string).trim() : '';

    const rawB64 = typeof payload['base64'] === 'string' ? (payload['base64'] as string) : '';
    const storage = typeof payload['storage'] === 'string' ? (payload['storage'] as string) : '';
    const path = typeof payload['path'] === 'string' ? (payload['path'] as string) : '';
    const rawApi = typeof payload['apiPath'] === 'string' ? (payload['apiPath'] as string) : '';
    const rawUrl = typeof payload['url'] === 'string' ? (payload['url'] as string) : '';

    const playId = `play_${Date.now()}_${generation}`;
    this.playbackId = playId;
    this.playbackLoop = loop;
    this.playbackVolume = volume;
    this.playbackRate = rate;
    this.playbackState = 'buffering';
    this.audioWantsPlayback = true;
    this.audioPreparing = true;
    this.playbackDurationMs = Number.isFinite(expectedDuration) && expectedDuration > 0 ? Math.floor(expectedDuration) : 0;
    this.playbackPositionMs = startPosMs;
    if (showInStatusBar && playTitle.length > 0) {
      this.applyNowPlayingSession(
        playTitle,
        playArtist,
        playAlbum,
        playArtworkUrl,
        this.playbackDurationMs,
        startPosMs,
        true,
        rate
      ).catch(() => {});
    }
    this.emitPlaybackState();

    try {
      if (rawB64.length > 0) {
        const ctx = this.getContext();
        if (!ctx) {
          throw new Error('无法获取播放缓存目录');
        }
        const bytes = this.base64Helper.decodeSync(this.stripDataUriPrefix(rawB64));
        const mime = typeof payload['mimeType'] === 'string' ? (payload['mimeType'] as string).toLowerCase() : '';
        const ext = mime.includes('wav') ? 'wav' : (mime.includes('mpeg') ? 'mp3' : 'm4a');
        const tempPath = `${ctx.cacheDir}/${playId}.${ext}`;
        const wf = fileIo.openSync(tempPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
        fileIo.writeSync(wf.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
        fileIo.closeSync(wf);
        const rf = fileIo.openSync(tempPath, fileIo.OpenMode.READ_ONLY);
        this.playbackTempPath = tempPath;
        this.playbackFd = rf.fd;
      } else if (storage.length > 0 && path.length > 0) {
        const resolved = await this.resolveStorageStreamSource(storage, path);
        if (this.playbackId !== playId) { throw new Error('播放请求已替换'); }
        this.audioStream = resolved;
      } else if (rawApi.length > 0 || rawUrl.startsWith('/')) {
        const candidatePath = rawApi.length > 0 ? rawApi : rawUrl;
        const normalized = RustCoreBridge.validatePluginApiPath(candidatePath);
        const origin = this.getServerUrl();
        const token = this.getAuthToken();
        if (!normalized || origin.length === 0 || token.length === 0) {
          throw new Error('非法或未认证的 API 路径');
        }
        this.audioStream = { url: `${origin}${normalized}`, authHeader: `Bearer ${token}`, locale: 'zh-CN' };
      } else if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
        this.audioStream = { url: rawUrl, authHeader: '' };
      } else {
        throw new Error('请提供 url、base64、apiPath 或 storage+path 音频源');
      }
      await this.openInlineAudio(playId, requestId);
    } catch (err) {
      if (this.playbackId === playId) { await this.stopInlinePlayback(false); }
      this.sendErr(requestId, 'AUDIO_PLAY_FAILED', 500, err ? String(err) : '无法启动原生音频播放');
    }
  }

  /** 从当前授权的地址或文件描述符建连，保留播放身份和系统播控。 */
  private async openInlineAudio(playId: string, requestId: string = ''): Promise<void> {
    const player = await media.createAVPlayer();
    if (this.playbackId !== playId) {
      await player.release();
      throw new Error('播放请求已替换');
    }
    this.avPlayer = player;
    const isCurrent = (): boolean => this.avPlayer === player && this.playbackId === playId && !this.audioInterrupted;
    let responded = requestId.length === 0;
    let seekingToStart = false;
    const failed = (message: string): void => {
      if (!isCurrent()) { return; }
      if (!responded) {
        responded = true;
        this.sendErr(requestId, 'AUDIO_PLAY_FAILED', 500, message);
      }
      this.handleInlineAudioTerminal(playId, player, true);
    };
    const start = (): void => {
      if (this.audioWantsPlayback) { player.play().catch(() => failed('无法继续播放')); }
    };

    player.on('bufferingUpdate', (infoType: media.BufferingInfoType) => {
      if (!isCurrent() || !this.audioWantsPlayback) { return; }
      if (infoType === media.BufferingInfoType.BUFFERING_START && this.playbackState === 'playing') {
        this.playbackState = 'buffering';
        this.emitPlaybackState();
      } else if (infoType === media.BufferingInfoType.BUFFERING_END &&
        this.playbackState === 'buffering' && player.state === 'playing') {
        this.playbackState = 'playing';
        this.emitPlaybackState();
      }
    });
    player.on('timeUpdate', (ms: number) => {
      if (!isCurrent() || this.audioPreparing || !Number.isFinite(ms) || ms < 0) { return; }
      this.playbackPositionMs = Math.floor(ms);
      if (this.nowPlayingPlaybackId === playId) {
        this.nowPlayingAnchorMs = this.playbackPositionMs;
        this.refreshNowPlayingLyric(this.playbackPositionMs, this.playbackState === 'playing');
      }
    });
    player.on('durationUpdate', (ms: number) => {
      if (isCurrent() && Number.isFinite(ms) && ms > 0) {
        this.playbackDurationMs = Math.max(this.playbackDurationMs, Math.floor(ms));
      }
    });
    player.on('seekDone', () => {
      if (!isCurrent() || !seekingToStart) { return; }
      seekingToStart = false;
      this.audioPreparing = false;
      start();
    });
    player.on('error', () => failed('原生音频播放异常'));
    player.on('stateChange', (state: string) => {
      if (!isCurrent()) { return; }
      if (state === 'initialized') {
        player.prepare().catch(() => failed('无法准备音频流'));
      } else if (state === 'prepared') {
        try {
          player.loop = this.playbackLoop && this.audioStream === null;
          player.setVolume(this.playbackVolume);
          if (this.playbackPositionMs > 0) {
            seekingToStart = true;
            player.seek(this.playbackPositionMs);
          } else {
            this.audioPreparing = false;
            start();
          }
        } catch {
          failed('无法设置音频播放位置');
        }
      } else if (state === 'playing') {
        if (!this.audioWantsPlayback) {
          player.pause().catch(() => {});
          return;
        }
        this.playbackState = 'playing';
        this.applyPlaybackRate(player, this.playbackRate);
        this.startPlaybackProgressTimer();
        this.emitPlaybackState();
        if (!responded) {
          responded = true;
          this.sendOk(requestId,
            `{"playbackId":${JSON.stringify(playId)},"state":"playing","durationMs":${this.playbackDurationMs},"spectrumActive":false}`);
        }
      } else if (state === 'paused' && !this.audioWantsPlayback) {
        this.playbackState = 'paused';
        this.emitPlaybackState();
      } else if (state === 'completed') {
        this.handleInlineAudioTerminal(playId, player, false);
      }
    });

    const source = this.audioStream;
    if (this.playbackFd >= 0) {
      player.fdSrc = { fd: this.playbackFd };
    } else if (source && source.authHeader.length > 0) {
      const headers: Record<string, string> = { 'Authorization': source.authHeader };
      if (source.locale) { headers['X-MoviePilot-Locale'] = source.locale; }
      const src = media.createMediaSourceWithUrl(source.url, headers);
      await player.setMediaSource(src, { preferredBufferDuration: 8 });
    } else if (source) {
      player.url = source.url;
    } else {
      throw new Error('缺少音频来源');
    }
  }

  /** 区分真实曲尾和提前断流，重读一次后仍失败则保留断点。 */
  private handleInlineAudioTerminal(playId: string, player: media.AVPlayer, failed: boolean): void {
    if (this.playbackState === 'ended' || this.playbackState === 'error') { return; }
    if (Number.isFinite(player.currentTime) && player.currentTime > this.playbackPositionMs) {
      this.playbackPositionMs = Math.floor(player.currentTime);
    }
    if (Number.isFinite(player.duration) && player.duration > this.playbackDurationMs) {
      this.playbackDurationMs = Math.floor(player.duration);
    }
    const duration = this.playbackDurationMs;
    const tolerance = Math.min(1500, Math.max(100, Math.floor(duration / 20)));
    const early = this.audioStream !== null && duration > 0 && duration - this.playbackPositionMs > tolerance;
    if (failed || early) {
      if (this.audioStream && this.audioWantsPlayback && !this.audioPreparing &&
        !this.audioRetried && this.playbackPositionMs > 0) {
        this.audioRetried = true;
        this.restartInlineAudio(playId).catch(() => {});
      } else {
        this.pauseInterruptedAudio(playId);
      }
      return;
    }
    if (this.playbackLoop) {
      if (this.audioStream && this.audioWantsPlayback) {
        this.playbackPositionMs = 0;
        this.audioRetried = false;
        this.restartInlineAudio(playId).catch(() => {});
      }
      return;
    }
    this.audioWantsPlayback = false;
    this.playbackState = 'ended';
    this.stopPlaybackProgressTimer();
    this.sendDeviceEvent('audio.play.ended', `{"playbackId":${JSON.stringify(playId)},"durationMs":${duration}}`);
    this.emitPlaybackState();
  }

  /** 解除旧解码器的归属后，从同一曲目的断点重新加载。 */
  private async restartInlineAudio(playId: string): Promise<void> {
    if (this.audioPreparing) { return; }
    const old = this.avPlayer;
    this.avPlayer = null;
    this.audioPreparing = true;
    this.audioInterrupted = false;
    this.playbackState = 'buffering';
    this.stopPlaybackProgressTimer();
    this.emitPlaybackState();
    try {
      if (old) { await old.release().catch(() => {}); }
      if (this.playbackId !== playId) { return; }
      await this.openInlineAudio(playId);
    } catch {
      if (this.playbackId === playId) { this.pauseInterruptedAudio(playId); }
    }
  }

  /** 通知插件中断原因，播放中断点仍可手动继续。 */
  private pauseInterruptedAudio(playId: string): void {
    this.audioPreparing = false;
    this.audioInterrupted = true;
    this.audioWantsPlayback = false;
    const started = this.audioStream !== null && this.playbackPositionMs > 0;
    this.playbackState = started ? 'paused' : 'error';
    this.stopPlaybackProgressTimer();
    this.sendDeviceEvent('audio.play.error', JSON.stringify({
      playbackId: playId,
      code: started ? 'AUDIO_INTERRUPTED' : 'AVPLAYER_ERROR',
      message: started ? '音频流读取中断，可继续播放' : '音频播放异常'
    }));
    this.emitPlaybackState();
  }

  /** 暂停当前音频，正在重读的播放器也保留暂停意图。 */
  private async handleAudioPause(requestId: string): Promise<void> {
    const playId = this.playbackId;
    this.audioWantsPlayback = false;
    if (!this.audioPreparing && !this.audioInterrupted && this.avPlayer?.state === 'playing') {
      try { await this.avPlayer.pause(); } catch { /* ignore */ }
    }
    if (playId.length > 0 && playId === this.playbackId && !this.audioWantsPlayback) {
      this.playbackState = 'paused';
    }
    this.emitPlaybackState();
    this.sendOk(requestId, JSON.stringify(this.currentPlaybackStatusObj()));
  }

  /** 原流中断后继续请求同一首曲目。 */
  private async handleAudioResume(requestId: string): Promise<void> {
    const playId = this.playbackId;
    this.audioWantsPlayback = true;
    if (this.audioInterrupted && this.audioStream && playId.length > 0) {
      this.audioRetried = false;
      await this.restartInlineAudio(playId);
    } else if (this.avPlayer && !this.audioPreparing) {
      try { await this.avPlayer.play(); } catch { /* ignore */ }
    }
    this.emitPlaybackState();
    this.sendOk(requestId, JSON.stringify(this.currentPlaybackStatusObj()));
  }

  /** 拖动原生播放器后立即刷新播控位置和当前歌词。 */
  private performInlineSeek(posMs: number): void {
    if (this.playbackId.length > 0) {
      if (this.avPlayer && !this.audioPreparing && !this.audioInterrupted) {
        try { this.avPlayer.seek(posMs); } catch { /* ignore */ }
      }
      this.playbackPositionMs = posMs;
      this.syncPluginAvSessionState();
    }
  }

  /** 将原生播放速度同步到系统进度。 */
  private handleAudioSetRate(requestId: string, payload: Record<string, Object>): void {
    const rate = typeof payload['rate'] === 'number' ? Math.max(0.5, Math.min(2.0, payload['rate'] as number)) : 1.0;
    this.playbackRate = rate;
    if (this.avPlayer) {
      this.applyPlaybackRate(this.avPlayer, rate);
      this.syncPluginAvSessionState();
    }
    this.sendOk(requestId, `{"playbackId":${JSON.stringify(this.playbackId)},"rate":${rate}}`);
  }

  private handleAudioSetVolume(requestId: string, payload: Record<string, Object>): void {
    const vol = typeof payload['volume'] === 'number' ? Math.max(0, Math.min(1, payload['volume'] as number)) : 1.0;
    this.playbackVolume = vol;
    if (this.avPlayer) {
      try { this.avPlayer.setVolume(vol); } catch { /* ignore */ }
    }
    this.sendOk(requestId, `{"playbackId":${JSON.stringify(this.playbackId)},"volume":${vol}}`);
  }

  private applyPlaybackRate(player: media.AVPlayer, rate: number): void {
    try {
      let speed = media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
      if (rate <= 0.8) {
        speed = media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
      } else if (rate >= 1.85) {
        speed = media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
      } else if (rate >= 1.6) {
        speed = media.PlaybackSpeed.SPEED_FORWARD_1_75_X;
      } else if (rate >= 1.35) {
        speed = media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
      }
      player.setSpeed(speed);
    } catch {
      // ignore speed errors
    }
  }

  /** 停止原生播放器并冻结对应系统会话的播放位置。 */
  private async stopInlinePlayback(emitEvent: boolean): Promise<void> {
    const oldId = this.playbackId;
    const oldPlayer = this.avPlayer;
    const oldFd = this.playbackFd;
    const oldPath = this.playbackTempPath;
    this.playbackSequence++;
    this.stopPlaybackProgressTimer();
    this.avPlayer = null;
    this.playbackFd = -1;
    this.playbackTempPath = '';
    this.audioStream = null;
    this.audioWantsPlayback = false;
    this.audioPreparing = false;
    this.audioInterrupted = false;
    this.audioRetried = false;
    this.playbackId = '';
    this.playbackState = 'idle';
    if (oldId.length > 0 && this.nowPlayingPlaybackId === oldId) {
      this.syncPluginAvSessionState();
    }
    this.playbackDurationMs = 0;
    this.playbackPositionMs = 0;
    HarmonyPluginCapsuleManager.shared().syncAudioPlaybackState(this.activePluginId, false);
    if (emitEvent && oldId.length > 0) {
      this.sendDeviceEvent(
        'audio.play.state',
        `{"playbackId":${JSON.stringify(oldId)},"state":"stopped","positionMs":0,"durationMs":0,"rate":${this.playbackRate},"volume":${this.playbackVolume}}`
      );
    }
    if (oldPlayer) {
      try { await oldPlayer.release(); } catch { /* ignore */ }
    }
    if (oldFd >= 0) {
      try { fileIo.closeSync(oldFd); } catch { /* ignore */ }
    }
    if (oldPath.length > 0) {
      try { fileIo.unlinkSync(oldPath); } catch { /* ignore */ }
    }
  }

  /** 兼容协议返回 `spectrumActive: false`，确保三端桥接调用无异常。 */
  private handleAudioSetSpectrum(requestId: string, payload: Record<string, Object>): void {
    const bands = typeof payload['bands'] === 'number'
      ? Math.max(16, Math.min(256, Math.floor(payload['bands'] as number)))
      : 64;
    const intervalMs = typeof payload['intervalMs'] === 'number'
      ? Math.max(30, Math.min(250, Math.floor(payload['intervalMs'] as number)))
      : 50;
    this.sendOk(requestId, `{"spectrumActive":false,"bands":${bands},"intervalMs":${intervalMs}}`);
  }

  // MARK: - System Media Volume (`audio.getSystemVolume` / `audio.setSystemVolume` / `audio.systemVolume`)

  /** 读取鸿蒙系统媒体音量组状态（异常时平缓回退当前播放器音量）。 */
  private async readSystemVolumeSnapshot(): Promise<Record<string, Object>> {
    try {
      const volMgr = audio.getAudioManager().getVolumeManager();
      const groupMgr = await volMgr.getVolumeGroupManager(audio.DEFAULT_VOLUME_GROUP_ID);
      const cur = await groupMgr.getVolume(audio.AudioVolumeType.MEDIA);
      const max = Math.max(1, await groupMgr.getMaxVolume(audio.AudioVolumeType.MEDIA));
      const min = Math.max(0, await groupMgr.getMinVolume(audio.AudioVolumeType.MEDIA));
      const muted = (await groupMgr.isMute(audio.AudioVolumeType.MEDIA)) || cur <= min;
      const span = Math.max(1, max - min);
      const normalized = (muted && cur <= min)
        ? 0.0
        : Math.max(0.0, Math.min(1.0, (cur - min) / span));
      const out: Record<string, Object> = {
        'volume': Number(normalized.toFixed(4)),
        'muted': muted,
        'currentSteps': cur,
        'maxSteps': max
      };
      return out;
    } catch {
      const fallbackVol = Math.max(0.0, Math.min(1.0, this.playbackVolume));
      const out: Record<string, Object> = {
        'volume': Number(fallbackVol.toFixed(4)),
        'muted': fallbackVol <= 0.001,
        'currentSteps': Math.round(fallbackVol * 15),
        'maxSteps': 15
      };
      return out;
    }
  }

  /** 处理读取系统媒体音量请求。 */
  private async handleGetSystemVolume(requestId: string): Promise<void> {
    const snap = await this.readSystemVolumeSnapshot();
    this.sendOk(requestId, JSON.stringify(snap));
  }

  /**
   * 处理设置系统音量请求：鸿蒙第三方应用无系统级全局音量写权限时安全同步当前播放器增益并返回真实音量快照。
   */
  private async handleSetSystemVolume(requestId: string, payload: Record<string, Object>): Promise<void> {
    const target = typeof payload['volume'] === 'number'
      ? Math.max(0.0, Math.min(1.0, payload['volume'] as number))
      : this.playbackVolume;
    this.playbackVolume = target;
    if (this.avPlayer) {
      try {
        this.avPlayer.setVolume(target);
      } catch {
        // ignore volume error
      }
    }
    const snap = await this.readSystemVolumeSnapshot();
    this.sendOk(requestId, JSON.stringify(snap));
  }

  /** 注册鸿蒙物理音量键变化监听并实时推送 `audio.systemVolume`。 */
  private ensureVolumeListener(): void {
    if (this.volumeListenerRegistered) {
      return;
    }
    try {
      const volMgr = audio.getAudioManager().getVolumeManager();
      volMgr.on('volumeChange', (ev: audio.VolumeEvent) => {
        if (ev.volumeType === audio.AudioVolumeType.MEDIA) {
          if (ev.volume === this.lastEmittedVolumeSteps) {
            return;
          }
          this.lastEmittedVolumeSteps = ev.volume;
          this.readSystemVolumeSnapshot().then((snap: Record<string, Object>) => {
            this.sendDeviceEvent('audio.systemVolume', JSON.stringify(snap));
          }).catch(() => {});
        }
      });
      this.volumeListenerRegistered = true;
    } catch {
      // ignore on unsupported previewer
    }
  }

  /** 注销鸿蒙音量变化监听。 */
  private unregisterVolumeListener(): void {
    if (!this.volumeListenerRegistered) {
      return;
    }
    this.volumeListenerRegistered = false;
    this.lastEmittedVolumeSteps = -1;
    try {
      audio.getAudioManager().getVolumeManager().off('volumeChange');
    } catch {
      // ignore
    }
  }

  /** 在播放期间同步进度与卡片状态，并替换已有计时器。 */
  private startPlaybackProgressTimer(): void {
    this.stopPlaybackProgressTimer();
    this.playbackProgressTimer = setInterval(() => {
      if (this.playbackState === 'playing' && this.playbackId.length > 0) {
        this.sendDeviceEvent(
          'audio.play.progress',
          `{"playbackId":${JSON.stringify(this.playbackId)},"positionMs":${this.playbackPositionMs},"durationMs":${this.playbackDurationMs}}`
        );
      }
    }, 250);
  }

  /** 停止播放进度轮询，避免释放后继续写入状态。 */
  private stopPlaybackProgressTimer(): void {
    if (this.playbackProgressTimer !== -1) {
      clearInterval(this.playbackProgressTimer);
      this.playbackProgressTimer = -1;
    }
  }

  /** 生成当前内联播放器状态的桥协议载荷。 */
  private currentPlaybackStatusObj(): Record<string, Object> {
    const out: Record<string, Object> = {
      'state': this.playbackState,
      'positionMs': this.playbackPositionMs,
      'durationMs': this.playbackDurationMs,
      'rate': this.playbackRate,
      'volume': this.playbackVolume
    };
    if (this.playbackId.length > 0) {
      out['playbackId'] = this.playbackId;
    }
    return out;
  }

  /** 将当前播放状态推送给插件消费方。 */
  private emitPlaybackState(): void {
    this.sendDeviceEvent('audio.play.state', JSON.stringify(this.currentPlaybackStatusObj()));
    HarmonyPluginCapsuleManager.shared().syncAudioPlaybackState(
      this.activePluginId,
      this.playbackState === 'playing'
    );
    if (this.nowPlayingActive && this.nowPlayingPlaybackId.length > 0) {
      this.syncPluginAvSessionState();
    }
  }

  // MARK: - Status Bar / AVSession Now Playing (`audio.setNowPlaying` / `audio.clearNowPlaying`)

  /** 校验插件播放元数据并同步系统播控与桌面卡片。 */
  private async handleAudioSetNowPlaying(requestId: string, payload: Record<string, Object>): Promise<void> {
    const title = typeof payload['title'] === 'string' ? (payload['title'] as string).trim() : '';
    if (title.length === 0) {
      this.sendErr(requestId, 'INVALID_PARAMS', 400, 'title 不能为空');
      return;
    }
    const artist = typeof payload['artist'] === 'string' ? (payload['artist'] as string).trim() : '';
    const album = typeof payload['album'] === 'string' ? (payload['album'] as string).trim() : '';
    const capsuleTitle = typeof payload['capsuleTitle'] === 'string' ? (payload['capsuleTitle'] as string).trim() : '';
    const capsuleArtist = typeof payload['capsuleArtist'] === 'string' ? (payload['capsuleArtist'] as string).trim() : '';
    const artworkUrl = typeof payload['artworkUrl'] === 'string' ? (payload['artworkUrl'] as string).trim() : '';
    const durationMs = typeof payload['durationMs'] === 'number' ? Math.max(0, Math.floor(payload['durationMs'] as number)) : this.playbackDurationMs;
    const positionMs = typeof payload['positionMs'] === 'number' ? Math.max(0, Math.floor(payload['positionMs'] as number)) : this.playbackPositionMs;
    const isPlaying = typeof payload['isPlaying'] === 'boolean' ? (payload['isPlaying'] as boolean) : (this.playbackState === 'playing');
    const rate = typeof payload['rate'] === 'number' ? (payload['rate'] as number) : this.playbackRate;
    const registered = await this.applyNowPlayingSession(
      title,
      artist,
      album,
      artworkUrl,
      durationMs,
      positionMs,
      isPlaying,
      rate,
      capsuleTitle,
      capsuleArtist,
      payload
    );
    this.sendOk(requestId, registered ? '{"registered":true}' : '{"registered":false}');
  }

  /** 创建或更新插件系统媒体会话，并同步当前播放元数据。 */
  private async applyNowPlayingSession(
    title: string,
    artist: string,
    album: string,
    artworkUrl: string,
    durationMs: number,
    positionMs: number,
    isPlaying: boolean,
    rate: number,
    capsuleTitle: string = '',
    capsuleArtist: string = '',
    payload: Record<string, Object> = {}
  ): Promise<boolean> {
    const ctx = this.getContext();
    if (!ctx || this.widgetOwnerClosed) {
      return false;
    }
    const newTrack = !this.nowPlayingActive || this.nowPlayingPlaybackId !== this.playbackId ||
      this.nowPlayingTitle !== title || this.nowPlayingArtist !== artist || this.nowPlayingAlbum !== album;
    this.nowPlayingCanNext = payload['canNext'] === true;
    this.nowPlayingCanPrevious = payload['canPrevious'] === true;
    this.nowPlayingRemoteSeek = payload['canSeek'] !== false;
    if (newTrack || typeof payload['liked'] === 'boolean') {
      this.nowPlayingHasLike = typeof payload['liked'] === 'boolean';
      this.nowPlayingLiked = payload['liked'] === true;
    }
    if (newTrack || Array.isArray(payload['customActions'])) {
      this.nowPlayingCustomActions = new Set<string>();
      const actions = payload['customActions'];
      if (Array.isArray(actions)) {
        for (const value of actions as Object[]) {
          if (!value || typeof value !== 'object') { continue; }
          const id = (value as Record<string, Object>)['id'];
          if (typeof id === 'string' && id.trim().length > 0) { this.nowPlayingCustomActions.add(id.trim()); }
        }
      }
    }
    const revision = ++this.nowPlayingRevision;
    this.nowPlayingMetadata = null;
    this.nowPlayingActive = true;
    this.nowPlayingTitle = title;
    this.nowPlayingArtist = artist;
    this.nowPlayingAlbum = album;
    this.nowPlayingDurationMs = durationMs;
    this.nowPlayingPlaybackId = this.playbackId;
    this.nowPlayingTimeline.update(payload, newTrack);
    if (artworkUrl !== this.nowPlayingArtworkUrl) {
      this.nowPlayingArtworkUrl = artworkUrl;
      this.cancelNowPlayingArtwork();
    }
    const buffering = payload['isBuffering'] === true || payload['state'] === 'buffering' ||
      (this.nowPlayingPlaybackId.length > 0 && (this.playbackState === 'buffering' || this.playbackState === 'loading'));
    this.setNowPlayingPosition(positionMs, isPlaying && !buffering, rate);
    this.nowPlayingLyrics = this.nowPlayingTimeline.lineAt(this.currentNowPlayingPosition());
    HarmonyPluginCapsuleManager.shared().syncAudioPlaybackState(
      this.activePluginId, isPlaying, title, artist, artworkUrl, capsuleTitle, capsuleArtist
    );
    this.syncNowPlayingWidgetStore(true, this.nowPlayingMoving, positionMs).catch(() => {});
    const commit = this.nowPlayingWork.then((): Promise<boolean> =>
      this.publishNowPlayingMetadata(ctx, revision, artworkUrl)
    );
    this.nowPlayingWork = commit.then(() => {}, () => {});
    return await commit;
  }

  /** 创建媒体会话并绑定当前系统会话的回调。 */
  private async openNowPlayingSession(ctx: common.UIAbilityContext): Promise<avSession.AVSession> {
    const s = await avSession.createAVSession(ctx, 'MoviePilotPluginAudio', 'audio');
    const active = (): boolean => this.pluginAvSession === s && this.nowPlayingActive && !this.widgetOwnerClosed;
    try {
      s.on('play', () => {
        if (!active()) { return; }
        if (this.playbackId.length > 0) { this.handleAudioResume('').catch(() => {}); }
        this.sendDeviceEvent('audio.remoteCommand', '{"command":"play"}');
      });
      s.on('pause', () => {
        if (!active()) { return; }
        if (this.playbackId.length > 0) { this.handleAudioPause('').catch(() => {}); }
        this.sendDeviceEvent('audio.remoteCommand', '{"command":"pause"}');
      });
      s.on('stop', () => {
        if (!active()) { return; }
        this.stopInlinePlayback(true).catch(() => {});
        this.clearNowPlayingSession().catch(() => {});
        this.sendDeviceEvent('audio.remoteCommand', '{"command":"stop"}');
      });
      s.on('playNext', () => {
        if (active() && this.nowPlayingCanNext) { this.sendDeviceEvent('audio.remoteCommand', '{"command":"next"}'); }
      });
      s.on('playPrevious', () => {
        if (active() && this.nowPlayingCanPrevious) { this.sendDeviceEvent('audio.remoteCommand', '{"command":"previous"}'); }
      });
      s.on('seek', (timeMs: number) => {
        if (!active() || !this.nowPlayingRemoteSeek || !Number.isFinite(timeMs)) { return; }
        const target = Math.max(0, Math.floor(timeMs));
        if (this.playbackId.length > 0 && this.nowPlayingPlaybackId === this.playbackId) {
          this.performInlineSeek(target);
        }
        this.sendDeviceEvent('audio.remoteCommand', `{"command":"seek","positionMs":${target}}`);
      });
      s.on('toggleFavorite', () => {
        if (!active()) { return; }
        this.nowPlayingLiked = !this.nowPlayingLiked;
        this.publishNowPlayingState();
        this.sendDeviceEvent(
          'audio.remoteCommand',
          `{"command":"toggleLike","liked":${this.nowPlayingLiked ? 'true' : 'false'}}`
        );
      });
      s.on('commonCommand', (cmdStr: string) => {
        if (active() && this.nowPlayingCustomActions.has(cmdStr)) {
          this.sendDeviceEvent(
            'audio.remoteCommand',
            `{"command":"custom","actionId":${JSON.stringify(cmdStr)}}`
          );
        }
      });
      await s.activate();
      return s;
    } catch {
      try { await s.destroy(); } catch { /* ignore */ }
      throw new Error('无法激活系统媒体会话');
    }
  }

  /** 发布当前曲目的会话元数据；过期更新不会重建已清除的播控。 */
  private async publishNowPlayingMetadata(ctx: common.UIAbilityContext, revision: number, artworkUrl: string): Promise<boolean> {
    if (!this.nowPlayingActive || revision !== this.nowPlayingRevision ||
      !this.deviceOwnerCurrent() || !canIUse('SystemCapability.Multimedia.AVSession.Core')) { return false; }
    try {
      const session = this.pluginAvSession ?? await this.openNowPlayingSession(ctx);
      this.pluginAvSession = session;
      if (revision !== this.nowPlayingRevision) { return false; }
      try {
        const deepLinkUri = this.activePluginId.length > 0
          ? `moviepilot://plugin/${encodeURIComponent(this.activePluginId)}?surface=data`
          : 'moviepilot://home';
        const agentInfo: wantAgent.WantAgentInfo = {
          wants: [{
            bundleName: 'com.moviepilot.app',
            abilityName: 'EntryAbility',
            uri: deepLinkUri
          }],
          actionType: wantAgent.OperationType.START_ABILITY,
          requestCode: 0,
          actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        };
        const agent = await wantAgent.getWantAgent(agentInfo);
        if (revision !== this.nowPlayingRevision) { return false; }
        await session.setLaunchAbility(agent);
      } catch {
        // 模拟器或受限环境忽略 LaunchAbility 配置异常
      }

      if (revision !== this.nowPlayingRevision) { return false; }
      const resolvedArtwork = await this.resolveArtworkMediaImage(artworkUrl);
      if (revision !== this.nowPlayingRevision) { return false; }
      const position = this.currentNowPlayingPosition();
      this.nowPlayingLyrics = this.nowPlayingTimeline.lineAt(position);
      const meta: avSession.AVMetadata = {
        assetId: this.nowPlayingPlaybackId || 'mp_plugin_audio',
        title: this.nowPlayingTitle,
        artist: this.nowPlayingArtist,
        album: this.nowPlayingAlbum,
        lyric: this.nowPlayingTimeline.asLrc(),
        duration: this.nowPlayingDurationMs > 0 ? this.nowPlayingDurationMs : undefined
      };
      this.applyCurrentLyric(meta);
      if (resolvedArtwork !== null) {
        meta.mediaImage = resolvedArtwork;
      }
      await session.setAVMetadata(meta);
      if (revision !== this.nowPlayingRevision) { return false; }
      this.nowPlayingMetadata = meta;
      await session.setAVPlaybackState(this.nowPlayingState());
      if (revision !== this.nowPlayingRevision) { return false; }
      this.syncNowPlayingWidgetStore(true, this.nowPlayingMoving, this.currentNowPlayingPosition()).catch(() => {});
      return true;
    } catch {
      return false;
    }
  }

  /** 将真实播放器状态同步到系统媒体会话。 */
  private syncPluginAvSessionState(): void {
    if (!this.nowPlayingActive || this.nowPlayingPlaybackId.length === 0) { return; }
    const position = this.playbackId === this.nowPlayingPlaybackId ? this.playbackPositionMs : this.nowPlayingAnchorMs;
    this.setNowPlayingPosition(position, this.playbackState === 'playing', this.playbackRate);
    this.refreshNowPlayingLyric(position, this.nowPlayingMoving);
    this.publishNowPlayingState();
  }

  /** 更新时间锚点；内联播放器使用真实进度，插件自播歌词按最近一次上报推进。 */
  private setNowPlayingPosition(positionMs: number, playing: boolean, rate: number): void {
    this.nowPlayingAnchorMs = Number.isFinite(positionMs) ? Math.max(0, positionMs) : 0;
    this.nowPlayingAnchorTime = Date.now();
    this.nowPlayingRate = Number.isFinite(rate) ? Math.max(0, rate) : 0;
    this.nowPlayingMoving = playing;
    if (this.nowPlayingLyricTimer !== -1) {
      clearInterval(this.nowPlayingLyricTimer);
      this.nowPlayingLyricTimer = -1;
    }
    if (this.nowPlayingMoving && this.nowPlayingRate > 0 && this.nowPlayingPlaybackId.length === 0 &&
      this.nowPlayingTimeline.hasTiming()) {
      this.nowPlayingLyricTimer = setInterval(() => {
        this.refreshNowPlayingLyric(this.currentNowPlayingPosition(), true);
      }, 250);
    }
  }

  /** 返回当前进度，并在已知总时长时限制在媒体范围内。 */
  private currentNowPlayingPosition(): number {
    let position = this.nowPlayingAnchorMs;
    if (this.nowPlayingPlaybackId.length > 0 && this.nowPlayingPlaybackId === this.playbackId) {
      position = this.playbackPositionMs;
    } else if (this.nowPlayingMoving && this.nowPlayingPlaybackId.length === 0) {
      position += Math.max(0, Date.now() - this.nowPlayingAnchorTime) * this.nowPlayingRate;
    }
    return Math.floor(this.nowPlayingDurationMs > 0 ? Math.min(this.nowPlayingDurationMs, position) : position);
  }

  /** 提交完整的时间轴和当前行；单行歌词字段从系统 API 17 起可用。 */
  private applyCurrentLyric(metadata: avSession.AVMetadata): void {
    metadata.subtitle = this.nowPlayingLyrics;
    if (deviceInfo.sdkApiVersion >= 17) { metadata.singleLyricText = this.nowPlayingLyrics; }
  }

  /** 当前行变化时才更新会话元数据与桌面卡片。 */
  private refreshNowPlayingLyric(position: number, playing: boolean): void {
    if (!this.nowPlayingActive) { return; }
    const lyric = this.nowPlayingTimeline.lineAt(position);
    if (lyric === this.nowPlayingLyrics) { return; }
    this.nowPlayingLyrics = lyric;
    const metadata = this.nowPlayingMetadata;
    if (metadata && this.pluginAvSession) {
      this.applyCurrentLyric(metadata);
      this.pluginAvSession.setAVMetadata(metadata).catch(() => {});
    }
    this.syncNowPlayingWidgetStore(true, playing, position).catch(() => {});
  }

  /** 构造与歌词同一时钟的系统播控进度。 */
  private nowPlayingState(): avSession.AVPlaybackState {
    return {
      state: this.nowPlayingMoving ? avSession.PlaybackState.PLAYBACK_STATE_PLAY : avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
      speed: this.nowPlayingMoving ? this.nowPlayingRate : 0,
      isFavorite: this.nowPlayingLiked,
      position: { elapsedTime: this.currentNowPlayingPosition(), updateTime: Date.now() }
    };
  }

  /** 同步暂停、拖动、倍速或收藏等状态变化。 */
  private publishNowPlayingState(): void {
    if (this.pluginAvSession) {
      this.pluginAvSession.setAVPlaybackState(this.nowPlayingState()).catch(() => {});
    }
    if (this.nowPlayingActive) {
      this.syncNowPlayingWidgetStore(true, this.nowPlayingMoving, this.currentNowPlayingPosition()).catch(() => {});
    }
  }

  /** 在同源鉴权边界内加载系统播控封面，失败时安全回退。 */
  private async resolveArtworkMediaImage(rawArtworkUrl: string): Promise<image.PixelMap | string | null> {
    const trimmed = rawArtworkUrl.trim();
    if (trimmed.length === 0) {
      return null;
    }
    const origin = this.getServerUrl();
    let fullUrl = '';
    let attachAuth = false;
    if (trimmed.startsWith('/')) {
      if (origin.length === 0) {
        return null;
      }
      fullUrl = `${origin}${trimmed}`;
      attachAuth = true;
    } else if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      fullUrl = trimmed;
      attachAuth = origin.length > 0 && (trimmed === origin || trimmed.startsWith(`${origin}/`) || trimmed.startsWith(`${origin}?`));
    } else {
      return null;
    }

    if (fullUrl === this.nowPlayingArtworkKey && this.nowPlayingArtworkPixelMap) {
      return this.nowPlayingArtworkPixelMap;
    }

    const token = this.getAuthToken();
    const req = http.createHttp();
    this.nowPlayingArtworkRequest = req;
    try {
      const headers: Record<string, string> = {};
      if (attachAuth) {
        if (token.length > 0) {
          headers['Authorization'] = `Bearer ${token}`;
        }
        const cookieHdr = MoviePilotRepository.shared().transport.getCookieHeaderForUrl(fullUrl);
        if (cookieHdr.length > 0) {
          headers['Cookie'] = cookieHdr;
        }
        const cfToken = CloudflareAccessOAuthManager.shared().getAccessTokenForUrl(fullUrl);
        if (cfToken.length > 0) {
          headers['cf-access-token'] = cfToken;
        }
      }
      const resp = await req.request(fullUrl, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 10000,
        readTimeout: 15000,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
      if (this.nowPlayingArtworkRequest !== req) { return null; }
      if (resp.responseCode >= 200 && resp.responseCode < 300 && resp.result instanceof ArrayBuffer && resp.result.byteLength > 0) {
        const src = image.createImageSource(resp.result);
        let pm: image.PixelMap;
        try {
          pm = await src.createPixelMap({ desiredSize: { width: 512, height: 512 } });
        } finally {
          await src.release().catch(() => {});
        }
        if (this.nowPlayingArtworkRequest !== req) {
          await pm.release().catch(() => {});
          return null;
        }
        const previous = this.nowPlayingArtworkPixelMap;
        this.nowPlayingArtworkKey = fullUrl;
        this.nowPlayingArtworkPixelMap = pm;
        if (previous) { previous.release().catch(() => {}); }
        const artworkPath = await this.packPixelMapToWidgetFile(pm, 'widget_now_playing.jpg');
        if (this.nowPlayingArtworkRequest !== req) { return null; }
        this.nowPlayingWidgetArtworkPath = artworkPath;
        return pm;
      }
    } catch {
      return attachAuth ? null : fullUrl;
    } finally {
      if (this.nowPlayingArtworkRequest === req) {
        this.nowPlayingArtworkRequest = null;
        req.destroy();
      }
    }
    return attachAuth ? null : fullUrl;
  }

  /** 撤销旧封面请求并释放该曲目的图片。 */
  private cancelNowPlayingArtwork(): void {
    const request = this.nowPlayingArtworkRequest;
    this.nowPlayingArtworkRequest = null;
    if (request) {
      try { request.destroy(); } catch { /* ignore */ }
    }
    const pixelMap = this.nowPlayingArtworkPixelMap;
    this.nowPlayingArtworkPixelMap = null;
    this.nowPlayingArtworkKey = '';
    this.nowPlayingWidgetArtworkPath = '';
    if (pixelMap) { pixelMap.release().catch(() => {}); }
  }

  /** 释放系统媒体会话与封面资源，并撤除播放卡片状态。 */
  private async clearNowPlayingSession(): Promise<void> {
    const wasActive = this.nowPlayingActive;
    const revision = ++this.nowPlayingRevision;
    this.nowPlayingActive = false;
    this.nowPlayingTitle = '';
    this.nowPlayingArtist = '';
    this.nowPlayingAlbum = '';
    this.nowPlayingDurationMs = 0;
    this.nowPlayingLyrics = '';
    this.nowPlayingTimeline.update({}, true);
    this.nowPlayingMetadata = null;
    this.nowPlayingPlaybackId = '';
    this.nowPlayingCustomActions.clear();
    this.setNowPlayingPosition(0, false, 0);
    this.nowPlayingLiked = false;
    this.nowPlayingHasLike = false;
    this.nowPlayingCanNext = false;
    this.nowPlayingCanPrevious = false;
    this.nowPlayingArtworkUrl = '';
    this.cancelNowPlayingArtwork();
    const close = this.nowPlayingWork.then(async () => {
      const session = this.pluginAvSession;
      this.pluginAvSession = null;
      if (session) {
        await session.deactivate().catch(() => {});
        await session.destroy().catch(() => {});
      }
    });
    this.nowPlayingWork = close.catch(() => {});
    if (wasActive) {
      HarmonyPluginCapsuleManager.shared().syncAudioPlaybackState(
        this.activePluginId,
        this.playbackState === 'playing'
      );
      if (revision === this.nowPlayingRevision) {
        await this.syncNowPlayingWidgetStore(false, false, 0);
      }
    }
    await close;
  }

  // MARK: - HarmonyOS Desktop Widget Bridge & Form Provider Sync

  /** 解析活跃插件显示名称。 */
  private resolveActivePluginDisplayName(): string {
    if (this.activePluginName.length > 0) {
      return this.activePluginName;
    }
    const cap = HarmonyPluginCapsuleManager.shared().currentState();
    if (cap && cap.pluginId.toLowerCase() === this.activePluginId.toLowerCase() && cap.pluginName.length > 0) {
      return cap.pluginName;
    }
    return this.activePluginId;
  }

  /** 将 `PixelMap` 压缩编码保存至应用 `filesDir` 供桌面服务卡片读取。 */
  private async packPixelMapToWidgetFile(pm: image.PixelMap, fileName: string): Promise<string> {
    const ctx = this.getContext();
    if (!ctx) {
      return '';
    }
    const targetPath = `${ctx.filesDir}/${fileName}`;
    const packer = image.createImagePacker();
    try {
      const buf = await packer.packing(pm, { format: 'image/jpeg', quality: 82 });
      const wf = fileIo.openSync(targetPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(wf.fd, buf);
      fileIo.closeSync(wf);
      try { await packer.release(); } catch { /* ignore */ }
      return targetPath;
    } catch {
      try { await packer.release(); } catch { /* ignore */ }
      return '';
    }
  }

  /** 下载并缓存插件小组件图片至 `filesDir`。 */
  private async cacheWidgetArtworkToFile(rawUrl: string, filePrefix: string): Promise<string> {
    const trimmed = rawUrl.trim();
    const origin = this.getServerUrl();
    if (trimmed.length === 0) {
      return '';
    }
    let fullUrl = '';
    let attachAuth = false;
    if (trimmed.startsWith('/')) {
      if (origin.length === 0) { return ''; }
      fullUrl = `${origin}${trimmed}`;
      attachAuth = true;
    } else if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      fullUrl = trimmed;
      attachAuth = origin.length > 0 && (trimmed === origin || trimmed.startsWith(`${origin}/`) || trimmed.startsWith(`${origin}?`));
    } else {
      return '';
    }
    const headers: Record<string, string> = {};
    if (attachAuth) {
      const token = this.getAuthToken();
      if (token.length > 0) {
        headers['Authorization'] = `Bearer ${token}`;
      }
      const cookieHdr = MoviePilotRepository.shared().transport.getCookieHeaderForUrl(fullUrl);
      if (cookieHdr.length > 0) {
        headers['Cookie'] = cookieHdr;
      }
      const cfToken = CloudflareAccessOAuthManager.shared().getAccessTokenForUrl(fullUrl);
      if (cfToken.length > 0) {
        headers['cf-access-token'] = cfToken;
      }
    }
    const bytes = await this.downloadBytes(fullUrl, headers);
    if (!bytes || bytes.byteLength === 0 || bytes.byteLength > 5 * 1024 * 1024) {
      return '';
    }
    try {
      const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      const src = image.createImageSource(buf);
      const pm = await src.createPixelMap({ desiredSize: { width: 512, height: 512 } });
      try { await src.release(); } catch { /* ignore */ }
      const fileName = `${filePrefix}_${Math.abs(this.hashCode(fullUrl))}.jpg`;
      const savedPath = await this.packPixelMapToWidgetFile(pm, fileName);
      try { await pm.release(); } catch { /* ignore */ }
      return savedPath;
    } catch {
      return '';
    }
  }

  /** 将「正在播放」状态写入 `mp_harmony_secure_store` 并通知活跃鸿蒙桌面卡片实时刷新。 */
  private async syncNowPlayingWidgetStore(
    active: boolean,
    isPlaying: boolean,
    positionMs: number
  ): Promise<void> {
    const revision = ++this.nowPlayingWidgetRevision;
    const ctx = this.getContext();
    if (!ctx) {
      return;
    }
    try {
      const envelope = await this.currentWidgetEnvelope(ctx);
      if (revision !== this.nowPlayingWidgetRevision || !envelope || !this.widgetEnvelopeStillCurrent(ctx, envelope)) { return; }
      const pref = preferences.getPreferencesSync(ctx, {
        name: HarmonyPluginNativeCapabilities.SECURE_PREF_NAME
      });
      const record: Record<string, Object> = {
        'active': active,
        'pluginId': active ? this.activePluginId : '',
        'pluginName': active ? this.resolveActivePluginDisplayName() : '',
        'title': active ? this.nowPlayingTitle : '',
        'artist': active ? this.nowPlayingArtist : '',
        'album': active ? this.nowPlayingAlbum : '',
        'lyrics': active ? this.nowPlayingLyrics : '',
        'artworkPath': active ? this.nowPlayingWidgetArtworkPath : '',
        'artworkUrl': active ? this.nowPlayingWidgetArtworkPath : '',
        'isPlaying': active && isPlaying,
        'liked': active ? this.nowPlayingLiked : false,
        'hasLike': active ? this.nowPlayingHasLike : false,
        'canNext': active ? this.nowPlayingCanNext : false,
        'canPrevious': active ? this.nowPlayingCanPrevious : false,
        'durationMs': active ? Math.max(0, this.nowPlayingDurationMs) : 0,
        'positionMs': active ? Math.max(0, positionMs) : 0,
        'updatedAt': Math.floor(Date.now() / 1000),
        'scope': envelope.scope,
        'generation': envelope.generation,
        'state': envelope.state,
        'generatedAt': envelope.generatedAt,
        'expiresAt': envelope.expiresAt
      };
      if (revision !== this.nowPlayingWidgetRevision || !this.widgetEnvelopeStillCurrent(ctx, envelope)) { return; }
      pref.putSync(HarmonyPluginNativeCapabilities.KEY_NOW_PLAYING_WIDGET, JSON.stringify(record));
      await pref.flush();
      if (revision !== this.nowPlayingWidgetRevision || !this.widgetEnvelopeStillCurrent(ctx, envelope)) { return; }
      this.pushUpdateToActiveForms(pref, 'nowPlaying', record);
    } catch {
      // ignore preferences error
    }
  }

  /** 保存可重新投影的插件卡片，单项保留原期限，移除操作不恢复旧条目。 */
  private saveRuntimePluginProjection(
    pref: preferences.Preferences,
    envelope: PluginWidgetSessionCapture,
    runtimeEntries: Record<string, Object>,
    removedKey: string = ''
  ): void {
    const entries: Record<string, Object>[] = [];
    const runtimeKeys = Object.keys(runtimeEntries);
    const runtimeSet = new Set<string>(runtimeKeys);
    // 保留当前会话未过期的后端卡片；运行态更新仅替换同一插件卡片，不延长其他条目的期限。
    try {
      const previous = JSON.parse(String(pref.getSync(HarmonyPluginNativeCapabilities.KEY_PLUGIN_WIDGET_SNAPSHOTS, '{}'))) as Record<string, Object>;
      const previousEntries = previous['entries'];
      if (String(previous['scope'] ?? '') === envelope.scope && Number(previous['generation']) === envelope.generation &&
        Number(previous['expiresAt']) > Date.now() && Array.isArray(previousEntries)) {
        const list = previousEntries as Object[];
        for (let i = 0; i < list.length; i++) {
          const item = list[i] as Record<string, Object>;
          if (item && String(item['compositeKey'] ?? '').toLowerCase() !== removedKey.toLowerCase() &&
            !runtimeSet.has(String(item['compositeKey'] ?? '')) && Number(item['expiresAt']) > Date.now() &&
            String(item['scope'] ?? '') === envelope.scope && Number(item['generation']) === envelope.generation) { entries.push(item); }
        }
      }
    } catch { /* 无归属旧投影不迁移到当前账号。 */ }
    for (let i = 0; i < runtimeKeys.length; i++) {
      const raw = runtimeEntries[runtimeKeys[i]] as Record<string, Object>;
      if (!raw || String(raw['scope'] ?? '') !== envelope.scope || Number(raw['generation']) !== envelope.generation ||
        Number(raw['expiresAt']) <= Date.now()) { continue; }
      const item: Record<string, Object> = {
        'compositeKey': runtimeKeys[i], 'scope': envelope.scope, 'generation': envelope.generation,
        'state': String(raw['state'] ?? 'ready'), 'generatedAt': Number(raw['generatedAt']), 'expiresAt': Number(raw['expiresAt']),
        'pluginId': String(raw['pluginId'] ?? ''), 'pluginName': String(raw['pluginName'] ?? ''),
        'widgetKey': String(raw['widgetKey'] ?? ''), 'title': String(raw['title'] ?? ''),
        'subtitle': String(raw['subtitle'] ?? ''), 'kind': String(raw['kind'] ?? 'metrics'),
        'accentHex': String(raw['accentHex'] ?? '#317AF7'), 'updatedAt': String(raw['updatedAt'] ?? ''),
        'metricsJson': Array.isArray(raw['metrics']) ? JSON.stringify(raw['metrics']) : '[]',
        'itemsJson': Array.isArray(raw['items']) ? JSON.stringify(raw['items']) : '[]',
        'layoutJson': raw['layout'] && typeof raw['layout'] === 'object' ? JSON.stringify(raw['layout']) : ''
      };
      entries.push(item);
    }
    const snapshot: Record<string, Object> = {
      'scope': envelope.scope, 'generation': envelope.generation, 'state': 'ready',
      'generatedAt': envelope.generatedAt, 'expiresAt': envelope.expiresAt, 'entries': entries
    };
    pref.putSync(HarmonyPluginNativeCapabilities.KEY_PLUGIN_WIDGET_SNAPSHOTS, JSON.stringify(snapshot));
  }

  /** 只向仍属于当前会话的已登记卡片推送经过作用域与期限验证的数据。 */
  private pushUpdateToActiveForms(
    pref: preferences.Preferences,
    sourceKind: string,
    payloadObj: Record<string, Object>
  ): void {
    try {
      const ctx = this.getContext();
      const scope = String(payloadObj['scope'] ?? '');
      const generation = Number(payloadObj['generation'] ?? -1);
      if (!ctx || this.widgetOwnerClosed || generation !== this.widgetOwnerGeneration ||
        MoviePilotRepository.shared().nativePasskeySession() !== generation ||
        Number(payloadObj['expiresAt'] ?? 0) <= Date.now() ||
        String(pref.getSync(HarmonyPluginNativeCapabilities.KEY_ACTIVE_WIDGET_SCOPE, '') ?? '') !== scope ||
        Number(pref.getSync(HarmonyPluginNativeCapabilities.KEY_ACTIVE_WIDGET_GENERATION, -1)) !== generation ||
        String(pref.getSync(HarmonyPluginNativeCapabilities.KEY_WIDGET_READ_BLOCK, '') ?? '') === 'logged_out' ||
        !NativeWidgetReadGuard.allows(ctx, scope, generation)) { return; }
      const rawBindings = String(
        pref.getSync(HarmonyPluginNativeCapabilities.KEY_ACTIVE_FORM_BINDINGS, '') ?? ''
      );
      if (rawBindings.length < 2) {
        return;
      }
      const parsed = JSON.parse(rawBindings) as Object;
      const targetFormName = sourceKind === 'nowPlaying'
        ? 'MoviePilotNowPlayingWidget'
        : 'MoviePilotPluginWidget';
      const targetForms: Record<string, Object>[] = [];
      if (Array.isArray(parsed)) {
        const list = parsed as Object[];
        for (let i = 0; i < list.length; i++) {
          const entry = list[i];
          if (entry && typeof entry === 'object' && !Array.isArray(entry)) {
            const rec = entry as Record<string, Object>;
            const fid = typeof rec['formId'] === 'string' ? (rec['formId'] as string) : '';
            const fname = typeof rec['formName'] === 'string' ? (rec['formName'] as string) : '';
            if (fid.length > 0 && (fname.length === 0 || fname === targetFormName)) {
              targetForms.push(rec);
            }
          }
        }
      } else if (parsed && typeof parsed === 'object') {
        const map = parsed as Record<string, Object>;
        const keys = Object.keys(map);
        for (let i = 0; i < keys.length; i++) {
          const fid = keys[i];
          const val = map[fid];
          if (fid.length > 0 && val && typeof val === 'object' && !Array.isArray(val)) {
            const rec = val as Record<string, Object>;
            const fname = typeof rec['formName'] === 'string' ? (rec['formName'] as string) : '';
            if (fname === targetFormName) {
              const copy: Record<string, Object> = {};
              const rk = Object.keys(rec);
              for (let j = 0; j < rk.length; j++) {
                copy[rk[j]] = rec[rk[j]];
              }
              copy['formId'] = fid;
              targetForms.push(copy);
            }
          }
        }
      }
      if (targetForms.length === 0) {
        return;
      }
      for (let i = 0; i < targetForms.length; i++) {
        const target = targetForms[i];
        const fid = String(target['formId'] ?? '');
        if (fid.length === 0) { continue; }
        const dim = typeof target['dimension'] === 'string' ? (target['dimension'] as string) : '2*4';
        const formData: Record<string, Object> = {
          'formId': fid,
          'dimension': dim,
          'snapshotState': 'ready',
          'statusText': ''
        };
        if (sourceKind === 'nowPlaying') {
          const keys = Object.keys(payloadObj);
          for (let k = 0; k < keys.length; k++) {
            formData[keys[k]] = payloadObj[keys[k]];
          }
        } else {
          const isRemoved = payloadObj['removed'] === true;
          formData['hasWidget'] = !isRemoved;
          formData['pluginId'] = String(payloadObj['pluginId'] ?? '');
          formData['pluginName'] = String(payloadObj['pluginName'] ?? '插件');
          formData['widgetKey'] = String(payloadObj['widgetKey'] ?? '');
          formData['title'] = isRemoved ? 'MoviePilot 插件' : String(payloadObj['title'] ?? '插件');
          formData['subtitle'] = isRemoved ? '已移除当前插件小组件缓存' : String(payloadObj['subtitle'] ?? '');
          formData['kind'] = String(payloadObj['kind'] ?? 'metrics');
          formData['accentHex'] = String(payloadObj['accentHex'] ?? '#317AF7');
          formData['metricsJson'] = Array.isArray(payloadObj['metrics']) ? JSON.stringify(payloadObj['metrics']) : '[]';
          formData['itemsJson'] = Array.isArray(payloadObj['items']) ? JSON.stringify(payloadObj['items']) : '[]';
          formData['layoutJson'] = payloadObj['layout'] && typeof payloadObj['layout'] === 'object'
            ? JSON.stringify(payloadObj['layout'])
            : '';
        }
        const binding = formBindingData.createFormBindingData(formData);
        formProvider.updateForm(fid, binding).catch(() => {});
      }
    } catch {
      // ignore form push errors
    }
  }

  /** 规范化小组件键名。 */
  private normalizeWidgetKey(raw: Object | undefined): string {
    let candidate = '';
    if (typeof raw === 'string') {
      candidate = raw;
    } else if (raw && typeof raw === 'object') {
      const rec = raw as Record<string, Object>;
      if (typeof rec['widgetKey'] === 'string') {
        candidate = rec['widgetKey'] as string;
      }
    }
    const trimmed = candidate.trim();
    if (trimmed.length === 0) {
      return 'default';
    }
    const cleaned = trimmed.replace(/[^a-zA-Z0-9_.\-]/g, '_').substring(0, 64);
    return cleaned.length > 0 ? cleaned : 'default';
  }

  /** 递归校验自定义小组件布局树并预缓存相对路径图片。 */
  private async validateAndTransformWidgetLayout(
    node: Record<string, Object>,
    filePrefix: string,
    depth: number,
    counter: number[]
  ): Promise<Record<string, Object>> {
    if (depth > HarmonyPluginNativeCapabilities.MAX_WIDGET_LAYOUT_DEPTH) {
      throw new Error(`小组件 layout 嵌套深度不能超过 ${HarmonyPluginNativeCapabilities.MAX_WIDGET_LAYOUT_DEPTH} 层`);
    }
    counter[0] = counter[0] + 1;
    if (counter[0] > HarmonyPluginNativeCapabilities.MAX_WIDGET_LAYOUT_NODES) {
      throw new Error(`小组件 layout 节点总数不能超过 ${HarmonyPluginNativeCapabilities.MAX_WIDGET_LAYOUT_NODES} 个`);
    }
    const out: Record<string, Object> = {};
    const keys = Object.keys(node);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const v = node[k];
      if (k === 'children' && Array.isArray(v)) {
        const rawChildren = v as Object[];
        const nextChildren: Object[] = [];
        for (let c = 0; c < rawChildren.length; c++) {
          const child = rawChildren[c];
          if (!child || typeof child !== 'object' || Array.isArray(child)) {
            throw new Error('小组件 layout 子节点必须为对象');
          }
          const processed = await this.validateAndTransformWidgetLayout(
            child as Record<string, Object>,
            filePrefix,
            depth + 1,
            counter
          );
          nextChildren.push(processed);
        }
        out['children'] = nextChildren;
      } else {
        out[k] = v;
      }
    }
    const nodeType = typeof node['type'] === 'string' ? (node['type'] as string).toLowerCase() : '';
    if (nodeType === 'image' && typeof node['url'] === 'string') {
      const imgUrl = (node['url'] as string).trim();
      if (imgUrl.startsWith('/')) {
        const cachedPath = await this.cacheWidgetArtworkToFile(imgUrl, `${filePrefix}_img`);
        if (cachedPath.length > 0) {
          out['artworkPath'] = cachedPath;
          out['localPath'] = cachedPath;
        }
      }
    }
    return out;
  }

  /** 处理插件运行态推送桌面卡片数据（`widget.update`）。 */
  private async handleWidgetUpdate(requestId: string, payload: Record<string, Object>): Promise<void> {
    const pluginId = this.activePluginId.trim();
    if (pluginId.length === 0) {
      this.sendErr(requestId, 'NO_ACTIVE_PLUGIN', 400, '当前无活跃插件上下文');
      return;
    }
    const title = typeof payload['title'] === 'string' ? (payload['title'] as string).trim() : '';
    if (title.length === 0) {
      this.sendErr(requestId, 'INVALID_PARAMS', 400, '小组件 title 不能为空');
      return;
    }
    const ctx = this.getContext();
    if (!ctx) {
      this.sendErr(requestId, 'NO_CONTEXT', 500, '无法访问小组件存储上下文');
      return;
    }

    const widgetKey = this.normalizeWidgetKey(payload['widgetKey']);
    const rawKind = typeof payload['kind'] === 'string' ? (payload['kind'] as string).trim() : '';
    const allowedKinds: string[] = ['metrics', 'list', 'poster', 'nowPlaying', 'custom'];
    const hasLayout = payload['layout'] !== undefined && payload['layout'] !== null && typeof payload['layout'] === 'object';
    const kind = allowedKinds.includes(rawKind) ? rawKind : (hasLayout ? 'custom' : 'metrics');
    const safePrefix = `widget_rt_${pluginId.replace(/[^a-zA-Z0-9_]/g, '_')}_${widgetKey}`;

    let processedLayout: Record<string, Object> | null = null;
    if (hasLayout && !Array.isArray(payload['layout'])) {
      try {
        processedLayout = await this.validateAndTransformWidgetLayout(
          payload['layout'] as Record<string, Object>,
          safePrefix,
          1,
          [0]
        );
      } catch (err) {
        this.sendErr(requestId, 'INVALID_WIDGET_LAYOUT', 400, err ? String(err) : '小组件布局校验失败');
        return;
      }
    }

    const rawArtworkUrl = typeof payload['artworkUrl'] === 'string' ? (payload['artworkUrl'] as string).trim() : '';
    const cachedArtworkPath = rawArtworkUrl.length > 0
      ? await this.cacheWidgetArtworkToFile(rawArtworkUrl, safePrefix)
      : '';

    const metrics = Array.isArray(payload['metrics']) ? (payload['metrics'] as Object[]).slice(0, 8) : [];
    const items = Array.isArray(payload['items']) ? (payload['items'] as Object[]).slice(0, 8) : [];
    const nowSec = Math.floor(Date.now() / 1000);

    const entry: Record<string, Object> = {
      'pluginId': pluginId,
      'pluginName': this.resolveActivePluginDisplayName(),
      'widgetKey': widgetKey,
      'title': title,
      'kind': kind,
      'metrics': metrics,
      'items': items,
      'updatedAt': nowSec
    };
    if (typeof payload['subtitle'] === 'string' && (payload['subtitle'] as string).trim().length > 0) {
      entry['subtitle'] = (payload['subtitle'] as string).trim();
    }
    if (typeof payload['badgeText'] === 'string' && (payload['badgeText'] as string).trim().length > 0) {
      entry['badgeText'] = (payload['badgeText'] as string).trim();
    }
    if (typeof payload['accentHex'] === 'string' && (payload['accentHex'] as string).trim().length > 0) {
      entry['accentHex'] = (payload['accentHex'] as string).trim();
    }
    if (payload['tapAction'] !== undefined && payload['tapAction'] !== null) {
      entry['tapAction'] = payload['tapAction'];
    }
    if (processedLayout !== null) {
      entry['layout'] = processedLayout;
    }
    if (rawArtworkUrl.length > 0) {
      entry['artworkUrl'] = rawArtworkUrl;
    }
    if (cachedArtworkPath.length > 0) {
      entry['artworkPath'] = cachedArtworkPath;
    }

    const encodedEntry = JSON.stringify(entry);
    const byteLen = this.textEncoder.encodeInto(encodedEntry).byteLength;
    if (byteLen > HarmonyPluginNativeCapabilities.MAX_WIDGET_PAYLOAD_BYTES) {
      this.sendErr(requestId, 'PAYLOAD_TOO_LARGE', 400, '小组件序列化数据超过 32 KiB 上限');
      return;
    }

    try {
      const pref = preferences.getPreferencesSync(ctx, {
        name: HarmonyPluginNativeCapabilities.SECURE_PREF_NAME
      });
      const existingRaw = String(
        pref.getSync(HarmonyPluginNativeCapabilities.KEY_PLUGIN_RUNTIME_WIDGETS, '{}') ?? '{}'
      );
      const envelope = await this.currentWidgetEnvelope(ctx);
      if (!envelope || !this.widgetEnvelopeStillCurrent(ctx, envelope)) {
        this.sendErr(requestId, 'STALE_WIDGET_SESSION', 401, '小组件会话已失效');
        return;
      }
      let map: Record<string, Object> = {};
      try {
        const parsed = JSON.parse(existingRaw) as Record<string, Object>;
        const parsedScope = parsed && typeof parsed === 'object' ? String(parsed['scope'] ?? '') : '';
        const parsedGeneration = parsed && typeof parsed === 'object' ? Number(parsed['generation']) : -1;
        const parsedExpiry = parsed && typeof parsed === 'object' ? Number(parsed['expiresAt']) : 0;
        const parsedEntries = parsed && typeof parsed === 'object' ? parsed['entries'] : null;
        if (parsedScope === envelope.scope && parsedGeneration === envelope.generation && parsedExpiry > Date.now() &&
          parsedEntries && typeof parsedEntries === 'object' && !Array.isArray(parsedEntries)) {
          map = parsedEntries as Record<string, Object>;
        }
      } catch {
        map = {};
      }
      entry['scope'] = envelope.scope;
      entry['generation'] = envelope.generation;
      entry['expiresAt'] = envelope.expiresAt;
      entry['generatedAt'] = envelope.generatedAt;
      entry['state'] = envelope.state;
      map[`${pluginId}::${widgetKey}`] = entry;
      const runtimeEnvelope: Record<string, Object> = {
        'scope': envelope.scope,
        'generation': envelope.generation,
        'state': envelope.state,
        'generatedAt': envelope.generatedAt,
        'expiresAt': envelope.expiresAt,
        'entries': map
      };
      if (!this.widgetEnvelopeStillCurrent(ctx, envelope)) { return; }
      pref.putSync(HarmonyPluginNativeCapabilities.KEY_PLUGIN_RUNTIME_WIDGETS, JSON.stringify(runtimeEnvelope));
      this.saveRuntimePluginProjection(pref, envelope, map);
      await pref.flush();
      if (!this.widgetEnvelopeStillCurrent(ctx, envelope)) { return; }
      entry['scope'] = envelope.scope;
      entry['generation'] = envelope.generation;
      entry['expiresAt'] = envelope.expiresAt;
      entry['state'] = envelope.state;
      this.pushUpdateToActiveForms(pref, 'pluginWidget', entry);
      this.sendOk(
        requestId,
        `{"updated":true,"pluginId":${JSON.stringify(pluginId)},"widgetKey":${JSON.stringify(widgetKey)},"updatedAt":${nowSec}}`
      );
    } catch (err) {
      this.sendErr(requestId, 'WIDGET_STORE_FAILED', 500, err ? String(err) : '写入小组件存储失败');
    }
  }

  /** 移除指定运行态桌面小组件缓存（`widget.remove`）。 */
  private async handleWidgetRemove(requestId: string, payload: Record<string, Object>): Promise<void> {
    const pluginId = this.activePluginId.trim();
    if (pluginId.length === 0) {
      this.sendErr(requestId, 'NO_ACTIVE_PLUGIN', 400, '当前无活跃插件上下文');
      return;
    }
    const ctx = this.getContext();
    if (!ctx) {
      this.sendErr(requestId, 'NO_CONTEXT', 500, '无法访问小组件存储上下文');
      return;
    }
    const widgetKey = this.normalizeWidgetKey(payload['widgetKey']);
    const targetCompound = `${pluginId}::${widgetKey}`.toLowerCase();
    try {
      const pref = preferences.getPreferencesSync(ctx, {
        name: HarmonyPluginNativeCapabilities.SECURE_PREF_NAME
      });
      const envelope = await this.currentWidgetEnvelope(ctx);
      if (!envelope || !this.widgetEnvelopeStillCurrent(ctx, envelope)) {
        this.sendErr(requestId, 'STALE_WIDGET_SESSION', 401, '小组件会话已失效');
        return;
      }
      const existingRaw = String(
        pref.getSync(HarmonyPluginNativeCapabilities.KEY_PLUGIN_RUNTIME_WIDGETS, '{}') ?? '{}'
      );
      const nextMap: Record<string, Object> = {};
      try {
        const parsed = JSON.parse(existingRaw) as Record<string, Object>;
        const parsedEntries = parsed && typeof parsed === 'object' ? parsed['entries'] : null;
        const parsedScope = parsed && typeof parsed === 'object' ? String(parsed['scope'] ?? '') : '';
        const parsedGeneration = parsed && typeof parsed === 'object' ? Number(parsed['generation']) : -1;
        const parsedExpiry = parsed && typeof parsed === 'object' ? Number(parsed['expiresAt']) : 0;
        if (parsedScope === envelope.scope && parsedGeneration === envelope.generation && parsedExpiry > Date.now() &&
          parsedEntries && typeof parsedEntries === 'object' && !Array.isArray(parsedEntries)) {
          const keys = Object.keys(parsedEntries as Record<string, Object>);
          for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            if (k.toLowerCase() !== targetCompound) {
              nextMap[k] = (parsedEntries as Record<string, Object>)[k];
            }
          }
        }
      } catch {
        // reset corrupted map
      }
      const runtimeEnvelope: Record<string, Object> = {
        'scope': envelope.scope,
        'generation': envelope.generation,
        'state': envelope.state,
        'generatedAt': envelope.generatedAt,
        'expiresAt': envelope.expiresAt,
        'entries': nextMap
      };
      if (!this.widgetEnvelopeStillCurrent(ctx, envelope)) { return; }
      pref.putSync(HarmonyPluginNativeCapabilities.KEY_PLUGIN_RUNTIME_WIDGETS, JSON.stringify(runtimeEnvelope));
      this.saveRuntimePluginProjection(pref, envelope, nextMap, targetCompound);
      await pref.flush();
      if (!this.widgetEnvelopeStillCurrent(ctx, envelope)) { return; }
      const summary: Record<string, Object> = {
        'pluginId': pluginId,
        'widgetKey': widgetKey,
        'removed': true,
        'scope': envelope.scope,
        'generation': envelope.generation,
        'state': envelope.state,
        'expiresAt': envelope.expiresAt
      };
      this.pushUpdateToActiveForms(pref, 'pluginWidget', summary);
      this.sendOk(
        requestId,
        `{"removed":true,"pluginId":${JSON.stringify(pluginId)},"widgetKey":${JSON.stringify(widgetKey)}}`
      );
    } catch (err) {
      this.sendErr(requestId, 'WIDGET_STORE_FAILED', 500, err ? String(err) : '移除小组件缓存失败');
    }
  }

  /** 列出当前活跃插件注册的所有运行态桌面卡片摘要（`widget.list`）。 */
  private async handleWidgetList(requestId: string): Promise<void> {
    const pluginId = this.activePluginId.trim();
    const ctx = this.getContext();
    if (pluginId.length === 0 || !ctx) {
      this.sendOk(requestId, '{"widgets":[]}');
      return;
    }
    try {
      const envelope = await this.currentWidgetEnvelope(ctx);
      if (!envelope || !this.widgetEnvelopeStillCurrent(ctx, envelope)) { this.sendOk(requestId, '{"widgets":[]}'); return; }
      const pref = preferences.getPreferencesSync(ctx, {
        name: HarmonyPluginNativeCapabilities.SECURE_PREF_NAME
      });
      const raw = String(
        pref.getSync(HarmonyPluginNativeCapabilities.KEY_PLUGIN_RUNTIME_WIDGETS, '{}') ?? '{}'
      );
      const parsed = JSON.parse(raw) as Record<string, Object>;
      const parsedEntries = parsed && typeof parsed === 'object' ? parsed['entries'] : null;
      const prefix = `${pluginId}::`.toLowerCase();
      const out: Object[] = [];
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed) && parsedEntries &&
        typeof parsedEntries === 'object' && !Array.isArray(parsedEntries) && String(parsed['scope'] ?? '') === envelope.scope &&
        Number(parsed['generation']) === envelope.generation && Number(parsed['expiresAt']) > Date.now()) {
        const keys = Object.keys(parsedEntries as Record<string, Object>).sort();
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          if (!k.toLowerCase().startsWith(prefix)) {
            continue;
          }
          const rec = (parsedEntries as Record<string, Object>)[k] as Record<string, Object>;
          if (!rec || typeof rec !== 'object' || String(rec['scope'] ?? '') !== envelope.scope ||
            Number(rec['generation']) !== envelope.generation || Number(rec['expiresAt']) <= Date.now()) {
            continue;
          }
          const item: Record<string, Object> = {
            'widgetKey': typeof rec['widgetKey'] === 'string' ? rec['widgetKey'] : k.substring(prefix.length),
            'title': typeof rec['title'] === 'string' ? rec['title'] : '',
            'kind': typeof rec['kind'] === 'string' ? rec['kind'] : 'metrics'
          };
          if (typeof rec['subtitle'] === 'string' && (rec['subtitle'] as string).length > 0) {
            item['subtitle'] = rec['subtitle'];
          }
          if (typeof rec['badgeText'] === 'string' && (rec['badgeText'] as string).length > 0) {
            item['badgeText'] = rec['badgeText'];
          }
          if (typeof rec['updatedAt'] === 'number') {
            item['updatedAt'] = rec['updatedAt'];
          }
          out.push(item);
        }
      }
      const respObj: Record<string, Object> = { 'widgets': out };
      this.sendOk(requestId, JSON.stringify(respObj));
    } catch {
      this.sendOk(requestId, '{"widgets":[]}');
    }
  }

  /** 启动监听 `AppStorage` 键 `mp_pending_widget_plugin_event` 以消费鸿蒙桌面卡片唤醒事件。 */
  private ensureWidgetEventPoller(): void {
    if (this.widgetEventPollTimer !== -1) {
      return;
    }
    this.widgetEventPollTimer = setInterval(() => {
      this.consumePendingWidgetPluginEvent();
    }, 400);
  }

  /** 停止桌面卡片事件轮询定时器。 */
  private stopWidgetEventPoller(): void {
    if (this.widgetEventPollTimer !== -1) {
      clearInterval(this.widgetEventPollTimer);
      this.widgetEventPollTimer = -1;
    }
  }

  /** 读取并消费 `AppStorage` 中的待处理桌面卡片指令，转发为 `audio.remoteCommand` 或 `widget.action`。 */
  private consumePendingWidgetPluginEvent(): void {
    if (this.activePluginId.length === 0) {
      return;
    }
    const raw = AppStorage.get<string>(HarmonyPluginNativeCapabilities.KEY_PENDING_WIDGET_EVENT) ?? '';
    if (raw.length < 2) {
      return;
    }
    try {
      const cmd = JSON.parse(raw) as Record<string, Object>;
      const targetPlugin = typeof cmd['pluginId'] === 'string' ? (cmd['pluginId'] as string).trim() : '';
      if (targetPlugin.length > 0 && targetPlugin.toLowerCase() !== this.activePluginId.toLowerCase()) {
        return;
      }
      AppStorage.setOrCreate(HarmonyPluginNativeCapabilities.KEY_PENDING_WIDGET_EVENT, '');
      const rawKind = (
        typeof cmd['kind'] === 'string'
          ? (cmd['kind'] as string)
          : (typeof cmd['type'] === 'string' ? (cmd['type'] as string) : '')
      ).trim().toLowerCase();
      if (rawKind === 'audio' || rawKind === 'nowplaying') {
        const command = typeof cmd['command'] === 'string' ? (cmd['command'] as string).trim() : '';
        if (command === 'togglePlayPause') {
          if (this.playbackId.length > 0) {
            if (this.audioWantsPlayback) {
              this.handleAudioPause('').catch(() => {});
            } else {
              this.handleAudioResume('').catch(() => {});
            }
          }
          this.sendDeviceEvent('audio.remoteCommand', '{"command":"togglePlayPause"}');
        } else if (command === 'toggleLike') {
          this.nowPlayingLiked = !this.nowPlayingLiked;
          this.syncPluginAvSessionState();
          this.sendDeviceEvent(
            'audio.remoteCommand',
            `{"command":"toggleLike","liked":${this.nowPlayingLiked ? 'true' : 'false'}}`
          );
        } else if (command.length > 0) {
          this.sendDeviceEvent('audio.remoteCommand', `{"command":${JSON.stringify(command)}}`);
        }
      } else {
        const widgetKey = typeof cmd['widgetKey'] === 'string' && (cmd['widgetKey'] as string).trim().length > 0
          ? (cmd['widgetKey'] as string).trim()
          : 'default';
        const actionId = typeof cmd['actionId'] === 'string'
          ? (cmd['actionId'] as string).trim()
          : (typeof cmd['command'] === 'string' ? (cmd['command'] as string).trim() : '');
        if (actionId.length > 0) {
          this.sendDeviceEvent(
            'widget.action',
            `{"pluginId":${JSON.stringify(this.activePluginId)},"widgetKey":${JSON.stringify(widgetKey)},"actionId":${JSON.stringify(actionId)}}`
          );
        }
      }
    } catch {
      AppStorage.setOrCreate(HarmonyPluginNativeCapabilities.KEY_PENDING_WIDGET_EVENT, '');
    }
  }

  private async resolveStorageStreamSource(storage: string, path: string): Promise<ResolvedStreamSource> {
    const origin = this.getServerUrl();
    const token = this.getAuthToken();
    const slashIdx = path.lastIndexOf('/');
    const fileName = slashIdx >= 0 ? path.substring(slashIdx + 1) : path;
    const dotIdx = fileName.lastIndexOf('.');
    const ext = dotIdx >= 0 ? fileName.substring(dotIdx + 1) : '';

    if (origin.length > 0 && token.length > 0) {
      const req = http.createHttp();
      try {
        const fileObj: Record<string, string> = {};
        fileObj['storage'] = storage;
        fileObj['type'] = 'file';
        fileObj['path'] = path;
        fileObj['name'] = fileName || 'audio';
        fileObj['extension'] = ext;
        const ticketBody: Record<string, Object> = {};
        ticketBody['file'] = fileObj;
        ticketBody['media_type'] = 'audio';
        const reqHeader: Record<string, string> = {};
        reqHeader['Authorization'] = `Bearer ${token}`;
        reqHeader['Content-Type'] = 'application/json; charset=utf-8';
        const ticketUrl = `${origin}/api/v1/mediaserver/stream-ticket`;
        const cookieHdr = MoviePilotRepository.shared().transport.getCookieHeaderForUrl(ticketUrl);
        if (cookieHdr.length > 0) {
          reqHeader['Cookie'] = cookieHdr;
        }
        const cfToken = CloudflareAccessOAuthManager.shared().getAccessTokenForUrl(ticketUrl);
        if (cfToken.length > 0) {
          reqHeader['cf-access-token'] = cfToken;
        }
        const resp = await req.request(ticketUrl, {
          method: http.RequestMethod.POST,
          header: reqHeader,
          extraData: JSON.stringify(ticketBody),
          connectTimeout: 10000,
          readTimeout: 15000,
          expectDataType: http.HttpDataType.STRING
        });
        req.destroy();
        if (resp.responseCode >= 200 && resp.responseCode < 300 && typeof resp.result === 'string') {
          const parsed = JSON.parse(resp.result) as Record<string, Object>;
          const inner = (parsed['data'] && typeof parsed['data'] === 'object')
            ? (parsed['data'] as Record<string, Object>)
            : parsed;
          const ticketId = typeof inner['item_id'] === 'string' ? (inner['item_id'] as string) : '';
          if (ticketId.length > 0) {
            const infoReq = http.createHttp();
            let contentUrl = '';
            try {
              const infoUrl = `${origin}/api/v1/mediaserver/stream-info?itemid=${encodeURIComponent(ticketId)}`;
              const infoHeader: Record<string, string> = {};
              infoHeader['Authorization'] = `Bearer ${token}`;
              const infoCookie = MoviePilotRepository.shared().transport.getCookieHeaderForUrl(infoUrl);
              if (infoCookie.length > 0) {
                infoHeader['Cookie'] = infoCookie;
              }
              const infoCf = CloudflareAccessOAuthManager.shared().getAccessTokenForUrl(infoUrl);
              if (infoCf.length > 0) {
                infoHeader['cf-access-token'] = infoCf;
              }
              const infoResp = await infoReq.request(
                infoUrl,
                {
                  method: http.RequestMethod.GET,
                  header: infoHeader,
                  connectTimeout: 10000,
                  readTimeout: 15000,
                  expectDataType: http.HttpDataType.STRING
                }
              );
              infoReq.destroy();
              if (infoResp.responseCode >= 200 && infoResp.responseCode < 300 && typeof infoResp.result === 'string') {
                const infoObj = JSON.parse(infoResp.result) as Record<string, Object>;
                const infoData = (infoObj['data'] && typeof infoObj['data'] === 'object')
                  ? (infoObj['data'] as Record<string, Object>)
                  : infoObj;
                if (typeof infoData['content_url'] === 'string') {
                  contentUrl = infoData['content_url'] as string;
                }
              }
            } catch {
              try { infoReq.destroy(); } catch { /* ignore */ }
            }
            const resolvedUrl = contentUrl.length > 0
              ? (contentUrl.startsWith('http://') || contentUrl.startsWith('https://')
                ? contentUrl
                : `${origin}${contentUrl.startsWith('/') ? contentUrl : '/' + contentUrl}`)
              : `${origin}/api/v1/mediaserver/stream?itemid=${encodeURIComponent(ticketId)}`;
            return { url: resolvedUrl, authHeader: `Bearer ${token}` };
          }
        }
      } catch {
        try { req.destroy(); } catch { /* ignore */ }
      }
    }
    throw new Error('当前存储暂不支持在线流式播放，请检查存储配置或升级后端');
  }

  // MARK: - Full-Screen Native Media Player (`media.playNative`)

  private handlePlayNativeMedia(requestId: string, payload: Record<string, Object>): void {
    const storage = typeof payload['storage'] === 'string' ? (payload['storage'] as string) : '';
    const path = typeof payload['path'] === 'string' ? (payload['path'] as string) : '';
    const itemId = typeof payload['itemId'] === 'string' ? (payload['itemId'] as string) : '';
    const server = typeof payload['server'] === 'string' ? (payload['server'] as string) : '';
    const rawUrl = typeof payload['url'] === 'string' ? (payload['url'] as string) : '';
    const title = typeof payload['title'] === 'string' ? (payload['title'] as string) : '';
    const mediaType = typeof payload['mediaType'] === 'string' ? (payload['mediaType'] as string).toLowerCase() : '';

    let deepLink = '';
    if (storage.length > 0 && path.length > 0) {
      deepLink = `moviepilot://play?storage=${encodeURIComponent(storage)}&path=${encodeURIComponent(path)}`;
      if (title.length > 0) { deepLink += `&title=${encodeURIComponent(title)}`; }
    } else if (itemId.length > 0) {
      deepLink = `moviepilot://play?itemid=${encodeURIComponent(itemId)}`;
      if (server.length > 0) { deepLink += `&server=${encodeURIComponent(server)}`; }
      if (title.length > 0) { deepLink += `&title=${encodeURIComponent(title)}`; }
    } else if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      deepLink = `moviepilot://play?url=${encodeURIComponent(rawUrl)}`;
      if (title.length > 0) { deepLink += `&title=${encodeURIComponent(title)}`; }
      if (mediaType === 'audio' || mediaType === 'video') { deepLink += `&type=${mediaType}`; }
    } else {
      this.sendErr(requestId, 'INVALID_MEDIA', 400, '请提供 url、storage+path 或 itemId 媒体参数');
      return;
    }

    this.openDeepLink(deepLink);
    this.sendOk(requestId, '{"launched":true}');
  }

  // MARK: - Helpers

  private resolveAppVersion(): string {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      return info.versionName || '2.0.3';
    } catch {
      return '2.0.3';
    }
  }

  private currentNetworkType(): string {
    try {
      const net = connection.getDefaultNetSync();
      const caps = connection.getNetCapabilitiesSync(net);
      if (caps && Array.isArray(caps.bearerTypes)) {
        if (caps.bearerTypes.includes(connection.NetBearType.BEARER_WIFI)) { return 'wifi'; }
        if (caps.bearerTypes.includes(connection.NetBearType.BEARER_CELLULAR)) { return 'cellular'; }
        if (caps.bearerTypes.includes(connection.NetBearType.BEARER_ETHERNET)) { return 'ethernet'; }
      }
    } catch {
      // ignore
    }
    return 'unknown';
  }

  private stripDataUriPrefix(raw: string): string {
    const comma = raw.indexOf(',');
    if (comma > 0 && raw.substring(0, comma).toLowerCase().includes('base64')) {
      return raw.substring(comma + 1);
    }
    return raw;
  }

  private hashCode(input: string): number {
    let h = 0;
    for (let i = 0; i < input.length; i++) {
      h = ((h << 5) - h + input.charCodeAt(i)) | 0;
    }
    return h;
  }

  private sendOk(requestId: string, dataJson: string): void {
    if (requestId.length === 0) { return; }
    this.sendResponse(requestId, true, dataJson);
  }

  private sendErr(requestId: string, code: string, status: number, message: string): void {
    if (requestId.length === 0) { return; }
    this.sendResponse(requestId, false, '{}', code, status, message);
  }
}

/** 设备或后端媒体流的地址及仅限该资源使用的请求头。 */
interface ResolvedStreamSource {
  url: string;
  authHeader: string;
  locale?: string;
}
