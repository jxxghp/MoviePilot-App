/** 执行真实 ArkTS 初始化方法，验证异步 seek 回执前没有起播及旧页面回调隔离。 */
import { createPlaybackControl } from './playback-control-fixture.mjs'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
    path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
  ]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)
const source = fs.readFileSync(path.join(root,
  'harmony/commons/media_player/src/main/ets/NativeMediaPlayerView.ets'), 'utf8')
const start = source.indexOf('  private tryFallbackVideoRoute(')
const end = source.indexOf('  private attachPipIfSupported()', start)
assert.ok(start > 0 && end > start)
const compiled = ts.transpileModule(`class PlayerHarness { ${source.slice(start, end)} } exports.PlayerHarness = PlayerHarness`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

/** 仅替换IJK、持久化和界面边界，实际执行起播方法与回调。 */
async function harness({ resumeMs = 120000, seekFails = false, cachedMs = 0, serverType = '' } = {}) {
  const events = new Map()
  const calls = []
  const player = {
    /** IJK 准备时禁止自动出声，等续播位置确认后再播放。 */
    load(config, callbacks) {
      assert.equal(config.autoPlay, false)
      events.set('error', () => callbacks.onError(1, -1))
      events.set('mode', () => config.forceSoftwareDecode)
      events.set('stateChange', () => callbacks.onPrepared(600000))
      events.set('seekDone', callbacks.onSeekComplete)
      events.set('timeUpdate', pos => callbacks.onProgress(pos, 600000, false))
    },
    /** 失败后关闭音频，不得在后台继续播放。 */
    pause() {},
    /** 模拟首帧前失败。 */
    hasRenderedVideo() { return false },
    /** 模拟 IJK 接收或拒绝定位。 */
    seekTo(position) { calls.push(['seek', position]); return !seekFails },
    /** 记录真实起播顺序。 */
    play() { calls.push(['play']) },
  }
  const exports = {}
  vm.runInNewContext(compiled.outputText, {
    exports,
    isIsoTarget: () => false,
    expandMultipartPlayback: async request => request,
    /** 起播测试的网络边界。 */
    RemotePlaybackSource: class {
      /** 不访问真实媒体。 */
      async open(req) { return req.url }
    },
    PlaybackPreferencesStore: { getLocalResumeMs: () => cachedMs, getBufferProfile: () => 'standard', getDecodeMode: () => 'hw_auto' },
    HARMONY_SPEED_VALUES: [1],
    buildPlaybackResumeKey: () => 'synthetic-episode',
    closeLocalPlaybackFd() {},
  })
  const host = Object.assign(new exports.PlayerHarness(), {
    control: createPlaybackControl(ts),
    videoLoadGeneration: 0, preservePlaybackSession: false, enhancedPlayer: player, transcodeSession: null,
    videoSyncTracker: { reset() {} }, externalSubCueCache: new Map(), subtitleLoadSeq: 0,
    /** 本组只测试起播顺序，面板回归单独执行实际采样。 */
    clearPlaybackInfo() {},
    /** 普通起播没有待取消的转码请求。 */
    invalidateQuality() {}, stopEncoding() {}, recoverQuality() { return false },
    releaseVideoPlayerResources() {}, dispatchVideoSync() {}, stopVideoProgressTimer() {},
    /** 测试中不操作真实窗口系统栏。 */
    syncImmersiveSystemBars() {},
    clearUpNextTimer() {}, clearResumeBannerTimer() {}, loadDanmakuForRequest: async () => {},
    inspectTracksAndApplyDefaults: async () => {}, attachPipIfSupported() {},
    showResumeBanner() {}, pipController: { updatePlayState() {}, isRestoring: () => false },
    startVideoProgressTimer() {}, resetControlsAutoHideTimer() {}, showTransientHud() {},
    speedIndex: 0,
  })
  await host.initVideoPlayer({ url: 'https://synthetic.test/episode', title: '合成剧集',
    subtitle: '', serverType, resumePositionMs: resumeMs, subtitles: [] })
  return { host, calls, emit: (type, value) => events.get(type)(value) }
}

test('画中画交接期间不重启，换画布后复用原线路并按最后的播放意图恢复', async () => {
  for (const playing of [true, false]) {
    const { host, calls, emit } = await harness({ resumeMs: 0 })
    emit('stateChange')
    const source = host.remoteSource
    const generation = host.videoLoadGeneration
    host.positionMs = 12456
    host.isPlaying = playing
    host.pendingSurfaceGeneration = generation
    host.isPipActive = true
    host.restoreVideoSurface()
    assert.equal(host.videoLoadGeneration, generation)
    host.isPipActive = false
    host.restoreVideoSurface()
    host.restoreVideoSurface()
    assert.equal(host.videoLoadGeneration, generation + 1)
    assert.equal(host.remoteSource, source)
    emit('stateChange')
    assert.deepEqual(calls, [['play'], ['seek', 12456]])
    emit('seekDone')
    assert.equal(calls.length, playing ? 3 : 2)
    assert.equal(host.isPlaying, playing)
  }
})

test('智慧屏更换画布不重复创建播放器，退出后迟到的创建结果立即释放', async () => {
  const tv = fs.readFileSync(path.join(root, 'harmony/tv_entry/src/main/ets/tv/TvPlayerView.ets'), 'utf8')
  const methods = tv.slice(tv.indexOf('  private releasePlayer('), tv.indexOf('  private togglePlayPause('))
  const code = ts.transpileModule(`class TV { ${methods} } exports.TV = TV`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  let resolvePlayer
  let creates = 0
  const media = {
    /** 控制系统创建请求完成的时点。 */
    createAVPlayer() {
      creates++
      return new Promise(resolve => { resolvePlayer = resolve })
    },
  }
  const exports = {}
  vm.runInNewContext(code.outputText, { exports, media })
  const tvPlayer = Object.assign(new exports.TV(), { playerGeneration: 0, spec: { url: 'fixture' } })
  const video = { state: 'paused', surfaceId: 'first', release: async () => {} }
  tvPlayer.avPlayer = video
  tvPlayer.bindVideoSurface('second')
  assert.equal(video.surfaceId, 'second')
  assert.equal(creates, 0)
  tvPlayer.releasePlayer()
  tvPlayer.bindVideoSurface('third')
  tvPlayer.bindVideoSurface('fourth')
  assert.equal(creates, 1)
  tvPlayer.releasePlayer()
  let released = false
  resolvePlayer({ release: async () => { released = true } })
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(released, true)
  assert.equal(tvPlayer.avPlayer, null)
})

test('有续播点时先定位，seekDone 确认前不能播放或被零进度覆盖', async () => {
  const { host, calls, emit } = await harness()
  emit('stateChange', 'prepared')
  assert.deepEqual(calls, [['seek', 120000]])
  emit('timeUpdate', 0)
  assert.equal(host.positionMs, 120000)
  emit('seekDone', 120000)
  assert.deepEqual(calls, [['seek', 120000], ['play']])
  emit('seekDone', 120000)
  assert.equal(calls.length, 2)
})

test('没有续播点时正常起播，无需等待不会发生的 seekDone', async () => {
  const { calls, emit } = await harness({ resumeMs: 0 })
  emit('stateChange', 'prepared')
  assert.deepEqual(calls, [['play']])
})

test('定位失败保留错误，不允许退回片头自动播放', async () => {
  const { host, calls, emit } = await harness({ seekFails: true })
  emit('stateChange', 'prepared')
  assert.deepEqual(calls, [['seek', 120000]])
  assert.equal(host.videoLoadFailed, true)
})

test('切换媒体后旧 seekDone 回调不能启动播放器', async () => {
  const { host, calls, emit } = await harness()
  emit('stateChange', 'prepared')
  host.videoLoadGeneration++
  emit('seekDone', 120000)
  assert.deepEqual(calls, [['seek', 120000]])
})

test('等待定位时撤回播放意图，完成后不能自行恢复播放', async () => {
  const { host, calls, emit } = await harness()
  emit('stateChange', 'prepared')
  host.isPlaying = false
  emit('seekDone', 120000)
  assert.deepEqual(calls, [['seek', 120000]])
})

test('直连失败退到代理时保留弹幕开关、剧集身份、分段位置及文件匹配信息', async () => {
  const { host } = await harness()
  const identity = { danmakuEnabled: true, seriesName: '本地合成剧集', seasonNumber: 3, episodeNumber: 9,
    year: 2026, tmdbId: '7788', fileName: 'synthetic.mkv', fileSize: 98654,
    initialPositionMsOverride: 37000, requestedPartItemId: 'partB' }
  const request = { ...identity, activeRouteKind: 'strm_direct', url: 'https://direct.test/item',
    proxyFallbackUrl: 'https://proxy.test/item', proxyFallbackHeaders: { Range: 'bytes=0-' } }
  let result
  host.initVideoPlayer = async next => { result = next }
  assert.equal(host.tryFallbackVideoRoute(request), true)
  assert.equal(result.url, request.proxyFallbackUrl)
  assert.equal(result.headers, request.proxyFallbackHeaders)
  for (const [key, value] of Object.entries(identity)) assert.equal(result[key], value, key)
})


test('电视和手机共用的 IJK 首帧前报错只重试一次，软解仍从断点开始', async () => {
  const { host, calls, emit } = await harness()
  assert.equal(emit('mode'), false)
  emit('error')
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(emit('mode'), true)
  emit('stateChange')
  assert.deepEqual(calls, [['seek', 120000]])
  emit('error')
  assert.equal(host.videoLoadFailed, true)
})

test('跨设备播完或清零后自有库从头播放，外部服务器仍可回退设备进度', async () => {
  for (const serverType of ['local', 'other']) {
    const { calls, emit } = await harness({ resumeMs: 0, cachedMs: 78000, serverType })
    emit('stateChange', 'prepared')
    assert.deepEqual(calls, serverType === 'local' ? [['play']] : [['seek', 78000]])
  }
})
