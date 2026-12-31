/** 以真实播放器切换、进度和路由状态机验证远程原盘多标题。 */
import { createPlaybackControl } from './playback-control-fixture.mjs'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'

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
const base = path.join(root, 'harmony/commons/media_player/src/main/ets')
const model = fs.readFileSync(path.join(base, 'MediaPlayerModels.ets'), 'utf8').replace(/^import .*$/gm, '')
const view = fs.readFileSync(path.join(base, 'NativeMediaPlayerView.ets'), 'utf8')

/** 提取 ArkTS 组件中的播放方法，不模拟状态机本身。 */
function block(from, to) {
  const begin = view.indexOf('  private ' + from)
  const end = view.indexOf('  private ' + to, begin)
  assert.ok(begin > 0 && end > begin)
  return view.slice(begin, end)
}

const methods = [
  block('releaseVideoPlayerResources(', 'startVideoProgressTimer('),
  block('resolveCurrentSubtitleStreamIndex(', 'clearResumeBannerTimer('),
  block('checkUpNextTrigger(', 'dismissUpNextCard('),
  block('tryFallbackVideoRoute(', 'attachPipIfSupported('),
].join('\n')
const compiled = ts.transpileModule(model + '\nexport class Player {\n' + methods + '\n}', {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

/** 只模拟光盘读取、播放器、系统 UI、账号与偏好存储。 */
async function harness() {
  const exports = {}
  const sources = [], loads = [], reports = [], hud = [], store = new Map()
  const network = { owner: 5, pauses: new Map(), mismatch: false, fail: false, advances: 0 }
  const repo = {
    settingsSessionGeneration: () => network.owner, currentServerUrl: () => 'https://host.test',
    currentUserName: () => 'member' + network.owner,
  }
  const titles = [{ id: 0, durationMs: 94000 }, { id: 4, durationMs: 108000 }, { id: 1, durationMs: 66000 }]
  /** 模拟每个正片或花絮仅占用一个网络来源。 */
  class Source {
    /** 记录每次打开的原始地址与请求头，跟踪租约是否释放。 */
    constructor(url, headers) {
      this.originalURL = url
      this.headers = headers
      this.closed = false
      sources.push(this)
    }
    /** 按标题号解析测试盘，支持人为延迟、失败及退化到普通视频。 */
    async open(request) {
      this.requested = request.remotePlaylistId
      await network.pauses.get(this.requested)
      if (network.fail) { throw new Error('read failed') }
      if (network.plain) { return this.originalURL }
      this.mainPlaylistId = 4
      this.selectedPlaylistId = network.mismatch ? 4 : this.requested ?? 4
      this.discTitles = titles
      this.durationMs = titles.find(entry => entry.id === this.selectedPlaylistId).durationMs
      this.chapters = this.selectedPlaylistId === 4 ? [{ startMs: 0, title: '原盘正片' }] : []
      return 'http://127.0.0.1/playlist-' + this.selectedPlaylistId
    }
    /** 释放当前模拟流。 */
    close() { this.closed = true }
  }
  vm.runInNewContext(compiled.outputText, {
    exports, RemotePlaybackSource: Source, MoviePilotRepository: { shared: () => repo },
    HarmonyPlaybackProgressReporter: { shared: () => ({ enqueueDecision: () => {} }) },
    PlaybackPreferencesStore: {
      getBufferProfile: () => 'standard', getDecodeMode: () => 'hw_auto',
      getLocalResumeMs: key => store.get(key) ?? 0,
      saveLocalResumeMs: (key, value) => store.set(key, value),
      clearLocalResumeMs: key => store.delete(key),
    },
    closeLocalPlaybackFd: () => {},
  })
  const noop = () => {}
  const host = Object.assign(new exports.Player(), {
    control: createPlaybackControl(ts),
    videoLoadGeneration: 0, episodeEpoch: 0, transcodeSession: null, speedIndex: 0, preservePlaybackSession: false,
    externalSubCueCache: new Map(), danmakuController: { clearAll: noop }, subtitleLoadSeq: 0, request: { isAudio: false },
    enhancedPlayer: {
      /** 保存每次内核装载的参数和异步回调。 */
      load: (config, callbacks) => loads.push({ config, callbacks }),
      release: noop, pause: noop, play: noop, hasRenderedVideo: () => true,
      /** 为异步定位回执保留当前目标。 */
      seekTo(position) { loads.at(-1).seek = position; return true },
    },
    videoSyncTracker: {
      reset: () => reports.push(['reset']),
      /** 记录真实触发次序及正片进度。 */
      step(...args) { reports.push(args); return { state: args[0] === 'start' ? 'started' : args[0] } },
      getPlaySessionId: () => 'local',
    },
    clearPlaybackInfo: noop, stopVideoProgressTimer: noop, startVideoProgressTimer: noop,
    syncImmersiveSystemBars: noop, clearResumeBannerTimer: noop, resetControlsAutoHideTimer: noop,
    invalidateQuality: noop, stopEncoding: noop, recoverQuality: () => false, attachPipIfSupported: noop,
    inspectTracksAndApplyDefaults: async () => {}, loadDanmakuForRequest: async () => {},
    showTransientHud: (_symbol, text) => hud.push(text), showResumeBanner: noop,
    /** 计数，检测花絮是否误触发跨集。 */
    playNextVideoEpisode() { network.advances++ },
  })
  const req = {
    url: 'https://host.test/library/film.iso', headers: { authorization: 'test' },
    title: '测试原盘', isAudio: false, itemId: 'episode', mediaSourceId: 'disc', server: 'family',
    activeRouteKind: 'mp_proxy', isSessionBound: true, playbackOwner: network.owner, playSessionId: 'same',
    queue: [{ itemId: 'episode' }, { itemId: 'next' }], queueIndex: 0,
  }
  await host.initVideoPlayer(req, 0, true, true)
  loads.at(-1).callbacks.onPrepared(0)
  host.positionMs = 46000
  return { host, network, sources, reports, store, loads, req, hud, key: exports.buildPlaybackResumeKey }
}

test('正片优先展示，选择零号花絮不保留主标题章节、自动连播或错误进度', async () => {
  const { host, reports, sources, req, loads, network, key, store } = await harness()
  assert.equal(host.remoteDiscTitles[0].id, 4)
  assert.match(host.discTitleLabel(host.remoteDiscTitles[0]), /✓ 正片 · 00004/)
  await host.changeDiscTitle(0)
  const extra = host.activeVideoReq
  assert.equal(extra.remotePlaylistId, 0)
  assert.equal(req.remotePlaylistId, undefined)
  assert.equal(host.durationMs, 94000)
  assert.equal(host.positionMs, 0)
  assert.equal(extra.chapters.length, 0)
  assert.equal(sources.length, 2)
  assert.equal(sources[0].closed, true)
  assert.equal(sources[1].closed, false)
  assert.equal(loads.at(-1).config.url, 'http://127.0.0.1/playlist-0')
  loads.at(-1).callbacks.onPrepared(0)
  host.positionMs = 93000
  host.dispatchVideoSync('pause', true)
  assert.equal(store.get(key(req)), 46000)
  assert.equal(store.get(key(extra)), 93000)
  host.checkUpNextTrigger()
  assert.equal(host.showUpNextCard, false)
  loads.at(-1).callbacks.onCompletion()
  assert.equal(network.advances, 0)
  assert.equal(store.has(key(extra)), false)
  assert.deepEqual(reports.map(r => r[0]), ['reset', 'start', 'pause'])
  host.dispatchVideoSync('stop', true)
  assert.deepEqual(reports.at(-1).slice(0, 3), ['stop', 46000, 108000])
})

test('花絮断点按标题和用户隔离，返回正片恢复本次暂停点和原进度序列', async () => {
  const { host, reports, loads, network, store, key } = await harness()
  await host.changeDiscTitle(0)
  const first = host.activeVideoReq
  host.positionMs = 35000
  await host.changeDiscTitle(1)
  assert.equal(host.positionMs, 0)
  assert.equal(store.get(key(first)), 35000)
  assert.notEqual(key(first), key(host.activeVideoReq))
  await host.changeDiscTitle(0)
  assert.equal(host.positionMs, 35000)
  await host.changeDiscTitle(4)
  const main = host.activeVideoReq
  assert.equal(main.remotePlaylistId, undefined)
  assert.equal(host.durationMs, 108000)
  assert.equal(main.chapters[0].title, '原盘正片')
  loads.at(-1).callbacks.onPrepared(0)
  assert.equal(loads.at(-1).seek, 46000)
  loads.at(-1).callbacks.onSeekComplete()
  assert.deepEqual(reports.map(r => r[0]), ['reset', 'start', 'pause', 'resume'])
  network.owner++
  assert.equal(key(first), '')
  assert.equal(key(main), '')
})

test('无法打开、返回错误标题或手动选择未知编号时保留原播放器及会话', async () => {
  const { host, sources, reports, network, req } = await harness()
  await host.changeDiscTitle(999)
  assert.equal(sources.length, 1)
  network.fail = true
  await host.changeDiscTitle(0)
  network.fail = false
  network.mismatch = true
  await host.changeDiscTitle(1)
  assert.equal(host.activeVideoReq, req)
  assert.equal(host.positionMs, 46000)
  assert.deepEqual(sources.map(source => source.closed), [false, true, true])
  assert.deepEqual(reports.map(r => r[0]), ['reset', 'start'])
})

test('后一次选择胜出，迟到的光盘请求不能覆盖新标题', async () => {
  const { host, sources, network } = await harness()
  const gate = Promise.withResolvers()
  network.pauses.set(0, gate.promise)
  const pending = host.changeDiscTitle(0)
  await host.changeDiscTitle(1)
  assert.deepEqual(sources.map(source => source.closed), [true, true, false])
  gate.resolve()
  await pending
  assert.equal(host.activeVideoReq.remotePlaylistId, 1)
  assert.equal(sources[2].closed, false)
})

test('切集、退出、换账号或进入小窗时丢弃正在读取的标题', async () => {
  for (const reason of ['episode', 'leave', 'account', 'pip']) {
    const { host, sources, network, loads } = await harness()
    const gate = Promise.withResolvers()
    network.pauses.set(0, gate.promise)
    const pending = host.changeDiscTitle(0)
    if (reason === 'episode') { host.episodeEpoch++ }
    if (reason === 'leave') { host.releaseVideoPlayerResources() }
    if (reason === 'account') { network.owner++ }
    if (reason === 'pip') { host.isPipActive = true }
    gate.resolve()
    await pending
    assert.equal(sources[1].closed, true)
    assert.equal(loads.length, 1)
  }
})

test('软解保留同一租约，花絮线路回退不能误播普通视频', async () => {
  const { host, network, sources, loads } = await harness()
  await host.changeDiscTitle(0)
  const req = host.activeVideoReq
  host.preservePlaybackSession = true
  await host.initVideoPlayer(req, 33000, true, true, true)
  assert.equal(loads.at(-1).config.forceSoftwareDecode, true)
  assert.equal(sources.length, 2)
  assert.equal(sources[1].closed, false)
  req.fallbackRoutes = [{ kind: 'mp_proxy', url: 'https://host.test/other', headers: {} }]
  host.positionMs = 33000
  network.plain = true
  assert.equal(host.tryFallbackVideoRoute(req), true)
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(sources.at(-1).requested, 0)
  assert.equal(sources.at(-1).closed, true)
  assert.equal(host.videoLoadFailed, true)
  assert.equal(loads.length, 3)
})

test('正片回退到常规视频清除光盘时间轴，不携带标题编号', async () => {
  const { host, req, network, sources, loads } = await harness()
  req.fallbackRoutes = [{ kind: 'mp_proxy', url: 'https://host.test/episode.mkv', headers: {} }]
  network.plain = true
  assert.equal(host.tryFallbackVideoRoute(req), true)
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(sources.at(-1).requested, undefined)
  assert.equal(host.remoteDiscTitles.length, 0)
  assert.equal(host.activeVideoReq.chapters.length, 0)
  assert.equal(host.activeVideoReq.bluRayDurationMs, undefined)
  assert.equal(loads.at(-1).config.url, 'https://host.test/episode.mkv')
  loads.at(-1).callbacks.onPrepared(102000)
  assert.equal(host.durationMs, 102000)
})
