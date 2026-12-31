import { RemotePlaybackSource } from '../RemotePlaybackSource';
import { PlaybackInformation } from '@moviepilot/design_system';
import {
  IjkMediaPlayer, DeviceChangeReason, InterruptForceType, InterruptHintType, InterruptEvent,
  OnPreparedListener,
  OnVideoSizeChangedListener,
  OnCompletionListener,
  OnErrorListener,
  OnInfoListener,
  OnTimedTextListener
} from '@ohos/ijkplayer';

/** 仅音频会话使用独立 IJK 句柄，生命周期由各自的调用方管理。 */
export interface AudioCallbacks {
  onPrepared: (durationMs: number) => void;
  onBufferingChanged?: (buffering: boolean) => void;
  onProgress?: (positionMs: number, durationMs: number, playing: boolean) => void;
  onSeekComplete?: () => void;
  onInterrupt?: (resume: boolean) => void;
  onCompletion: () => void;
  onError: (what: number, extra: number) => void;
}

/** 鸿蒙增强内核（`@ohos/ijkplayer` FFmpeg 内核）回调接口。 */
export interface EnhancedPlayerCallbacks extends AudioCallbacks {
  onPrepared: (durationMs: number) => void;
  onVideoSizeChanged: (width: number, height: number) => void;
  onBufferingChanged: (buffering: boolean) => void;
  onProgress: (positionMs: number, durationMs: number, playing: boolean) => void;
  onTimedText: (text: string) => void;
  onCompletion: () => void;
  onError: (what: number, extra: number) => void;
}

/** 增强内核启动配置。 */
export interface EnhancedLoadConfig {
  url: string;
  headers: Record<string, string>;
  autoPlay: boolean;
  speed: number;
  forceSoftwareDecode: boolean;
  audioOnly?: boolean;
  loop?: boolean;
  largeBuffer: boolean;
}

/**
 * 鸿蒙端全能增强内核控制器（基于 `@ohos/ijkplayer`）：
 * - 支持 MKV / FLV / TS / M2TS 封装与 DTS / TrueHD / AC3 / EAC3 / FLAC 音轨支持；
 * - 支持硬解（`mediacodec=1`）与强制软解（`mediacodec=0`）、大缓冲档位（15MiB / 50MiB）、
 *   `soundtouch=1` 0.5x~3.0x 变速不变调与自定义 HTTP Headers；
 * - 严格遵守 ArkTS 静态类型约束与单实例安全生命周期释放。
 */
export class HarmonyEnhancedPlayerController {
  private static audioSequence: number = 0;
  private audioSource?: RemotePlaybackSource;
  private ijk: IjkMediaPlayer | null = null;
  private surfaceContext: object | null = null;
  private xComponentId: string = 'mp_harmony_ijk_surface';
  private pendingConfig: EnhancedLoadConfig | null = null;
  private callbacks: EnhancedPlayerCallbacks | null = null;
  private pollTimer: number = -1;
  private released: boolean = false;
  private prepared: boolean = false;
  private videoRendered: boolean = false;
  private currentSpeed: number = 1.0;
  private pendingSeekMs: number = -1;
  private seekDeadline: number = 0;

  /** 首次挂载消费排队的加载；已打开视频换到新画布时通知宿主恢复原进度。 */
  bindSurfaceContext(xComponentId: string, ctx: object): boolean {
    const replaced = this.surfaceContext !== null && this.surfaceContext !== ctx && this.ijk !== null;
    this.xComponentId = xComponentId;
    this.surfaceContext = ctx;
    if (!this.released && this.pendingConfig && this.callbacks) {
      const cfg = this.pendingConfig;
      const cbs = this.callbacks;
      this.pendingConfig = null;
      this.startInternal(cfg, cbs);
      return false;
    }
    return !this.released && replaced;
  }

  /** 音乐、语音和插件音频可独立释放，无需创建视频表面。 */
  async loadAudio(url: string, headers: Record<string, string>, callbacks: AudioCallbacks,
    loop: boolean = false): Promise<void> {
    this.release();
    this.released = false;
    const source = new RemotePlaybackSource(url, headers);
    this.audioSource = source;
    try {
      const target = await source.open({ url: url, title: '', subtitle: '', isAudio: true });
      if (this.released || this.audioSource !== source) { return; }
      this.load({ url: target, headers: {}, autoPlay: false, speed: 1,
        forceSoftwareDecode: true, largeBuffer: false, audioOnly: true, loop: loop }, {
        onPrepared: callbacks.onPrepared, onCompletion: callbacks.onCompletion, onError: callbacks.onError,
        onInterrupt: callbacks.onInterrupt, onSeekComplete: callbacks.onSeekComplete,
        onVideoSizeChanged: () => {}, onTimedText: () => {},
        onBufferingChanged: (value: boolean) => { callbacks.onBufferingChanged?.(value); },
        onProgress: (pos: number, dur: number, playing: boolean) => { callbacks.onProgress?.(pos, dur, playing); }
      });
    } catch {
      if (this.audioSource === source && !this.released) { callbacks.onError(-1, -1); }
    }
  }

  /** 请求加载媒体源；若 XComponent 尚未 `onLoad` 则缓存配置待就绪后自动起播。 */
  load(config: EnhancedLoadConfig, callbacks: EnhancedPlayerCallbacks): void {
    this.released = false;
    this.callbacks = callbacks;
    if (!config.audioOnly && !this.surfaceContext) {
      this.pendingConfig = config;
      return;
    }
    this.pendingConfig = null;
    this.startInternal(config, callbacks);
  }

  /** 按会话配置启动新的解码器，并重新观测该解码器的首帧。 */
  private startInternal(config: EnhancedLoadConfig, callbacks: EnhancedPlayerCallbacks): void {
    this.stopPollTimer();
    this.teardownIjkInstance();
    this.prepared = false;
    this.currentSpeed = config.speed > 0 ? config.speed : 1.0;
    this.videoRendered = false;
    this.pendingSeekMs = -1;

    try {
      const id = config.audioOnly ? 'mp_audio_' + (++HarmonyEnhancedPlayerController.audioSequence).toString() : this.xComponentId;
      const player = new IjkMediaPlayer(id);
      this.ijk = player;
      if (config.audioOnly) {
        player.setAudioId(id);
      } else if (this.surfaceContext) {
        player.setContext(this.surfaceContext, this.xComponentId);
      }
      player.setDebug(false);
      player.native_setup();
      if (config.audioOnly) {
        player.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'vn', '1');
        player.setLoopCount(config.loop === true);
      }
      player.on('audioInterrupt', (event: InterruptEvent) => {
        if (this.ijk !== player || this.released) { return; }
        if (event.hintType === InterruptHintType.INTERRUPT_HINT_RESUME) { callbacks.onInterrupt?.(true); }
        else if (event.forceType === InterruptForceType.INTERRUPT_FORCE &&
          (event.hintType === InterruptHintType.INTERRUPT_HINT_PAUSE || event.hintType === InterruptHintType.INTERRUPT_HINT_STOP)) {
          callbacks.onInterrupt?.(false);
        }
      });
      player.on('deviceChange', (event: InterruptEvent) => {
        if (this.ijk === player && event.reason === DeviceChangeReason.REASON_OLD_DEVICE_UNAVAILABLE) {
          callbacks.onInterrupt?.(false);
        }
      });
      player.setOnSeekCompleteListener({ onSeekComplete: () => {
        if (this.ijk === player && !this.released && this.pendingSeekMs >= 0) {
          this.pendingSeekMs = -1;
          callbacks.onSeekComplete?.();
        }
      }});

      // FFmpeg 解码与缓冲调优（选项类别：1=FORMAT, 2=CODEC, 3=SWS, 4=PLAYER）
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'mediacodec', config.forceSoftwareDecode ? '0' : '1');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'mediacodec-auto-rotate', '1');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'mediacodec-handle-resolution-change', '1');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'framedrop', '1');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'soundtouch', '1');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'packet-buffering', '1');
      player.setOption(
        IjkMediaPlayer.OPT_CATEGORY_PLAYER,
        'max-buffer-size',
        config.largeBuffer ? String(50 * 1024 * 1024) : String(15 * 1024 * 1024)
      );
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'start-on-prepared', config.autoPlay ? '1' : '0');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, 'reconnect', '1');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, 'dns_cache_clear', '1');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, 'analyzeduration', config.audioOnly ? '2000000' : '5000000');
      player.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, 'probesize', config.audioOnly ? '1048576' : '8388608');

      const headerKeys = Object.keys(config.headers);
      if (headerKeys.length > 0) {
        const headerMap = new Map<string, string>();
        for (let i = 0; i < headerKeys.length; i++) {
          const k = headerKeys[i];
          const v = config.headers[k];
          if (k && v && v.length > 0) {
            headerMap.set(k, v);
          }
        }
        if (headerMap.size > 0) {
          player.setDataSourceHeader(headerMap);
        }
      }
      player.setDataSource(config.url);

      const preparedListener: OnPreparedListener = {
        onPrepared: () => {
          if (this.released || this.ijk !== player) { return; }
          this.prepared = true;
          const dur = Math.max(0, player.getDuration());
          if (Math.abs(this.currentSpeed - 1.0) >= 0.01) {
            try {
              player.setSpeed(this.currentSpeed.toFixed(2));
            } catch {
              // ignore
            }
          }
          callbacks.onBufferingChanged(false);
          callbacks.onPrepared(dur);
          if (this.ijk === player && !this.released) { this.startPollTimer(player, callbacks); }
        }
      };
      player.setOnPreparedListener(preparedListener);

      const sizeListener: OnVideoSizeChangedListener = {
        onVideoSizeChanged: (width: number, height: number, _sarNum: number, _sarDen: number) => {
          if (this.released || this.ijk !== player) { return; }
          if (width > 0 && height > 0) {
            callbacks.onVideoSizeChanged(width, height);
          }
        }
      };
      player.setOnVideoSizeChangedListener(sizeListener);

      const infoListener: OnInfoListener = {
        onInfo: (what: number, _extra: number) => {
          if (this.released || this.ijk !== player) { return; }
          if (what === 701) {
            callbacks.onBufferingChanged(true);
          } else if (what === 702 || what === 3) {
            if (what === 3) { this.videoRendered = true; }
            callbacks.onBufferingChanged(false);
          }
        }
      };
      player.setOnInfoListener(infoListener);

      const timedTextListener: OnTimedTextListener = {
        onTimedText: (text: string) => {
          if (this.released || this.ijk !== player) { return; }
          callbacks.onTimedText((text ?? '').trim());
        }
      };
      player.setOnTimedTextListener(timedTextListener);

      const completionListener: OnCompletionListener = {
        onCompletion: () => {
          if (this.released || this.ijk !== player) { return; }
          this.stopPollTimer();
          callbacks.onCompletion();
        }
      };
      player.setOnCompletionListener(completionListener);

      const errorListener: OnErrorListener = {
        onError: (what: number, extra: number) => {
          if (this.released || this.ijk !== player) { return; }
          this.stopPollTimer();
          callbacks.onError(what, extra);
        }
      };
      player.setOnErrorListener(errorListener);

      player.setMessageListener();
      player.prepareAsync();
    } catch {
      callbacks.onError(-1, -1);
    }
  }

  /** 同时接受原生首帧事件与实际输出采样，避免遗漏先于界面到达的渲染事件。 */
  hasRenderedVideo(): boolean {
    if (this.videoRendered) { return true; }
    if (!this.ijk || !this.prepared) { return false; }
    try {
      this.videoRendered = this.ijk.getVideoOutputFramesPerSecond() > 0;
    } catch { /* 等待下一次原生报告。 */ }
    return this.videoRendered;
  }

  /** 在会话有效期间采样进度。 */
  private startPollTimer(player: IjkMediaPlayer, callbacks: EnhancedPlayerCallbacks): void {
    this.stopPollTimer();
    this.pollTimer = setInterval(() => {
      if (this.released || this.ijk !== player) {
        this.stopPollTimer();
        return;
      }
      try {
        const pos = Math.max(0, player.getCurrentPosition());
        const dur = Math.max(0, player.getDuration());
        const playing = player.isPlaying();
        // 有的 IJK 构建在暂停状态定位时只更新时钟，不派发 seekComplete。
        if (this.pendingSeekMs >= 0 && Math.abs(pos - this.pendingSeekMs) <= 500) {
          this.pendingSeekMs = -1;
          callbacks.onSeekComplete?.();
          return;
        } else if (this.pendingSeekMs >= 0 && Date.now() >= this.seekDeadline) {
          this.pendingSeekMs = -1;
          if (!playing) { callbacks.onError(-1, -1); return; }
        }
        callbacks.onProgress(pos, dur, playing);
      } catch {
        // ignore transient poll errors
      }
    }, 400);
  }

  /** 停止回调已结束的媒体。 */
  private stopPollTimer(): void {
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  /** 继续播放。 */
  play(): void {
    if (this.released || !this.ijk || !this.prepared) { return; }
    try {
      this.ijk.start();
    } catch {
      // ignore
    }
  }

  /** 暂停当前媒体。 */
  pause(): void {
    if (this.released || !this.ijk || !this.prepared) { return; }
    try {
      this.ijk.pause();
    } catch {
      // ignore
    }
  }

  /** 按毫秒跳转。 */
  seekTo(targetMs: number): boolean {
    if (this.released || !this.ijk || !this.prepared) { return false; }
    try {
      this.pendingSeekMs = Math.max(0, Math.round(targetMs));
      this.seekDeadline = Date.now() + 12000;
      this.ijk.seekTo(String(this.pendingSeekMs));
      return true;
    } catch { return false; }
  }

  /** 设置播放倍速。 */
  setSpeed(speed: number): void {
    this.currentSpeed = Math.min(3.0, Math.max(0.25, speed));
    if (this.released || !this.ijk || !this.prepared) { return; }
    try {
      this.ijk.setSpeed(this.currentSpeed.toFixed(2));
    } catch {
      // ignore
    }
  }

  /** 同时调整左右声道。 */
  setVolume(vol: number): void {
    if (this.released || !this.ijk || !this.prepared) { return; }
    const clamped = Math.min(1.0, Math.max(0.0, vol));
    try {
      this.ijk.setVolume(clamped.toFixed(2), clamped.toFixed(2));
    } catch {
      // ignore
    }
  }

  /** 已完成准备时读取增强内核的实时播放状态。 */
  isPlaying(): boolean {
    if (this.released || !this.ijk || !this.prepared) { return false; }
    try {
      return this.ijk.isPlaying();
    } catch {
      return false;
    }
  }

  /** 只在显示面板或徽章时采集，缺失的解码器与无效计数不参与展示。 */
  samplePlaybackInfo(info: PlaybackInformation): void {
    const player = this.ijk;
    if (this.released || !player || !this.prepared) { return; }
    try {
      const codecs = player.getMediaInfo() as Record<string, Object>;
      const video = String(codecs['videoDecoder'] ?? '').split(',').pop() ?? '';
      const audio = String(codecs['audioDecoder'] ?? '').split(',').pop() ?? '';
      info.add('video', '视频编码', video.toUpperCase(), true);
      info.add('audio', '音频编码', audio.toUpperCase(), true);
    } catch { /* 部分流没有编码信息。 */ }
    try {
      info.measure('realtime', '输出帧率', player.getVideoOutputFramesPerSecond(), 'fps', 2);
      info.measure('realtime', '解码帧率', player.getVideoDecodeFramesPerSecond(), 'fps', 2);
      info.measure('realtime', '缓冲', player.getVideoCachedDuration() / 1000, '秒');
      info.measure('realtime', '码率', player.getBitRate() / 1000000, 'Mbps');
      info.measure('realtime', '实时码率', player.getTcpSpeed() * 8 / 1000000, 'Mbps');
      info.measure('realtime', '丢帧率', player.getDropFrameRate() * 100, '%', 2);
    } catch { /* 内核正在释放，不复用旧数值。 */ }
  }

  /** 停止并释放当前增强内核实例。 */
  private teardownIjkInstance(): void {
    const inst = this.ijk;
    const wasPrepared = this.prepared;
    this.ijk = null;
    this.prepared = false;
    this.videoRendered = false;
    if (inst) {
      if (wasPrepared) {
        try { inst.stop(); } catch { /* ignore */ }
      }
      try { inst.reset(); } catch { /* ignore */ }
      try { inst.release(); } catch { /* ignore */ }
    }
  }

  /** 同步采样插件结束时的最后位置。 */
  get currentTime(): number { return this.ijk?.getCurrentPosition() ?? 0; }

  /** 同步采样当前媒体长度。 */
  get duration(): number { return this.ijk?.getDuration() ?? 0; }

  /** 按流索引切换内封字幕或音轨。 */
  selectTrack(index: number): void { this.ijk?.selectTrack(index.toString()); }

  /** 禁用当前内封字幕。 */
  deselectTrack(index: number): void { this.ijk?.deselectTrack(index.toString()); }

  /** 停止音视频读取并撤销本机流。 */
  release(): void {
    this.released = true;
    this.audioSource?.close();
    this.audioSource = undefined;
    this.pendingConfig = null;
    this.callbacks = null;
    this.stopPollTimer();
    this.teardownIjkInstance();
  }
}
