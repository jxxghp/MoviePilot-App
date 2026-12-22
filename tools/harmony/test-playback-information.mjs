/** 验证播放信息渲染所用的真实 ArkTS 选项、轨道过滤、定时器与切源生命周期。 */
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
const model = fs.readFileSync(path.join(root, 'harmony/commons/design_system/src/main/ets/store/PlaybackInformation.ets'), 'utf8')
const player = fs.readFileSync(path.join(root, 'harmony/commons/media_player/src/main/ets/NativeMediaPlayerView.ets'), 'utf8')
const engine = fs.readFileSync(path.join(root, 'harmony/commons/media_player/src/main/ets/engine/HarmonyEnhancedPlayerController.ets'), 'utf8')
const controls = player.slice(player.indexOf('  private clearPlaybackInfo('), player.indexOf('  private openSheet('))
const enhanced = engine.slice(engine.indexOf('  samplePlaybackInfo('), engine.indexOf('  private teardownIjkInstance('))
const retryDisc = player.slice(player.indexOf('  private retryBluRayUsingSoftwareDecode('), player.indexOf('  /** 标记失败直连'))
const rendered = engine.slice(engine.indexOf('  hasRenderedVideo('), engine.indexOf('  private startPollTimer('))
const compiled = ts.transpileModule([model, 'export class Player {', controls, retryDisc, '}', 'export class Enhanced {',
  enhanced, rendered, '}'].join('\n'), {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

/** 驱动虚拟计时器并注入当前播放轨道，保留真实过滤和迟到回执逻辑。 */
function harness() {
  const exports = {}
  const timers = new Map()
  let timer = 0
  vm.runInNewContext(compiled.outputText, {
    exports, HARMONY_SPEED_VALUES: [1],
    setTimeout(callback, delay) { timers.set(++timer, { callback, delay }); return timer },
    clearTimeout(id) { timers.delete(id) },
  })
  const host = Object.assign(new exports.Player(), {
    infoSettings: '{"autoHide":"5","system":"off"}', infoMode: '', infoGeneration: 0, infoTimeout: -1, infoPoll: -1,
    videoW: 0, videoH: 0, activeVideoReq: {}, request: {}, videoChapters: () => [], subtitleOptions: [],
    clearControlsAutoHideTimer() {}, resetControlsAutoHideTimer() {}, speedIndex: 0, audioTrackOptions: [],
    activeEngineKind: 'native', videoPlayer: null,
  })
  /** 运行指定时长的一次性回调，防止永久定时器被漏掉。 */
  function fire(delay) {
    const entry = [...timers.entries()].find(([, job]) => job.delay === delay)
    assert.ok(entry)
    timers.delete(entry[0])
    entry[1].callback()
  }
  return { host, timers, fire, ...exports }
}

test('播放信息所有选项逐个持久化，损坏字段独立回退', () => {
  const { PlaybackInfoOptions, PLAYBACK_INFO_CHOICES } = harness()
  const options = new PlaybackInfoOptions('{"seconds":"18","color":"white","opacity":false}')
  assert.equal(options.value('seconds'), '4')
  assert.equal(options.value('color'), 'white')
  assert.equal(options.value('opacity'), '75')
  assert.equal(PLAYBACK_INFO_CHOICES.length, 19)
  for (const option of PLAYBACK_INFO_CHOICES) {
    for (const value of option.values.length ? option.values : ['on', 'off']) {
      options.update(option.key, value)
      assert.equal(new PlaybackInfoOptions(options.encoded()).value(option.key), value)
    }
  }
  assert.equal(new PlaybackInfoOptions('bad').splashEnabled(), true)
})

test('视频关闭同时隐藏 HDR，关闭样式后彻底撤掉徽章，空轨道没有示例值', () => {
  const { PlaybackInformation, PlaybackInfoOptions } = harness()
  const options = new PlaybackInfoOptions('{"video":"off"}')
  const sample = PlaybackInformation.preview()
  assert.ok(sample.visible(options, true).every(row => row.section === 'audio'))
  options.update('video', 'on')
  assert.ok(sample.visible(options, true).some(row => row.section === 'hdr'))
  options.update('badge', 'off')
  assert.equal(sample.visible(options, true).length, 0)
  assert.equal(options.splashEnabled(), false)
  const live = new PlaybackInformation()
  live.resolution(1920, 0)
  live.resolution(Infinity, 100)
  live.track({ track_type: 0, language: 'und' })
  assert.equal(live.rows.length, 0)
  live.add('file', '文件名', 'dir/sample.mkv?variant=1')
  assert.equal(live.rows[0].value, 'sample.mkv')
})

test('系统只显示选中轨道，低码率不会显示零，空画幅不猜测', async () => {
  const { host } = harness()
  host.videoPlayer = {
    getSelectedTracks: async () => [2, 3],
    getTrackDescription: async () => [
      { track_index: 1, track_type: 0, codec_mime: 'audio/ac3' },
      { track_index: 2, track_type: 0, codec_mime: 'audio/aac', sample_rate: 48000 },
      { track_index: 3, track_type: 1, codec_mime: 'video/hevc', bitrate: 3880, hdr_type: 1 },
    ],
  }
  host.infoMode = 'panel'
  await host.samplePlaybackInfo(0)
  const values = host.infoSample.rows.map(row => row.value)
  assert.ok(values.includes('HEVC') && values.includes('AAC') && values.includes('HDR Vivid'))
  assert.ok(!values.includes('AC3') && !values.includes('1920 × 1080'))
  assert.ok(values.includes('3.88 kbps'))
})

test('等待系统轨道时切源，旧回执不能复活旧面板和采样定时器', async () => {
  const { host, timers } = harness()
  let finish
  host.infoMode = 'panel'
  host.videoPlayer = { getSelectedTracks: async () => [0], getTrackDescription: () => new Promise(resolve => { finish = resolve }) }
  const pending = host.samplePlaybackInfo(0)
  await new Promise(resolve => setImmediate(resolve))
  host.clearPlaybackInfo()
  finish([{ track_index: 0, track_type: 0, codec_mime: 'audio/ac3' }])
  await pending
  assert.equal(host.infoSample.rows.length, 0)
  assert.equal(timers.size, 0)
})

test('同一片源恢复播放不重复提示，打开面板覆盖徽章，自动关闭后没有轮询', () => {
  const { host, timers, fire } = harness()
  host.schedulePlaybackSplash()
  host.schedulePlaybackSplash()
  assert.equal(timers.size, 1)
  fire(1000)
  assert.equal(host.infoMode, 'splash')
  host.presentPlaybackInfo(false)
  assert.equal(host.infoMode, 'panel')
  fire(5000)
  host.schedulePlaybackSplash()
  assert.equal(host.infoMode, '')
  assert.equal(timers.size, 0)
  host.infoSettings = '{"menu":"off","badge":"off"}'
  host.infoSplashStarted = false
  host.schedulePlaybackSplash()
  host.presentPlaybackInfo(false)
  assert.equal(timers.size, 0)
})

test('IJK 释放后停止读取，保留可用轨道并隐藏无效实时值', () => {
  const { Enhanced, PlaybackInformation } = harness()
  const player = Object.assign(new Enhanced(), { prepared: true, ijk: {
    getMediaInfo: () => ({ videoDecoder: 'avcodec,hevc', audioDecoder: 'avcodec,aac' }),
    getVideoOutputFramesPerSecond: () => 24, getVideoDecodeFramesPerSecond: () => 0,
    getVideoCachedDuration: () => 4000, getBitRate: () => 0, getTcpSpeed: () => NaN, getDropFrameRate: () => -1,
  } })
  const info = new PlaybackInformation()
  player.samplePlaybackInfo(info)
  assert.deepEqual(Array.from(info.rows, row => row.value), ['HEVC', 'AAC', '24.00 fps', '4.0 秒'])
  player.released = true
  player.samplePlaybackInfo(info)
  assert.equal(info.rows.length, 4)
})

test('光盘有音频时钟但未输出首帧时从同一断点改用软解', () => {
  const { host, Enhanced } = harness()
  let fps = 0
  host.enhancedPlayer = Object.assign(new Enhanced(), {
    prepared: true, videoRendered: false, ijk: { getVideoOutputFramesPerSecond: () => fps },
  })
  const calls = []
  host.initVideoPlayer = async (...args) => { calls.push(args) }
  const disc = { bluRayDurationMs: 12000, url: 'http://127.0.0.1/disc.m2ts' }
  assert.equal(host.retryBluRayUsingSoftwareDecode({}, 0, 2000), false)
  assert.equal(host.retryBluRayUsingSoftwareDecode(disc, 1000, 2000), false)
  assert.equal(host.retryBluRayUsingSoftwareDecode(disc, 0, 11600), false)
  assert.equal(host.retryBluRayUsingSoftwareDecode(disc, 200, 2000), true)
  assert.equal(host.suppressStopForEngineSwitch, true)
  assert.deepEqual(calls, [[disc, 2000, 'enhanced', true, true, true]])
  fps = 24
  assert.equal(host.retryBluRayUsingSoftwareDecode(disc, 0, 2000), false)
  fps = 0
  assert.equal(host.retryBluRayUsingSoftwareDecode(disc, 0, 4000), false)
  assert.equal(calls.length, 1)
})
