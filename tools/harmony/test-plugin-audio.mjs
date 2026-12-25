/** 执行真实插件音频桥，替代系统播控、时钟、媒体解码器与文件选择边界。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import test from 'node:test'
import vm from 'node:vm'

const sdk = process.env.DEVECO_SDK_HOME || '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk'
const ts = createRequire(import.meta.url)(path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'))
const source = new URL('../../harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNativeCapabilities.ets', import.meta.url)
const gateSource = new URL('HarmonyPluginDeviceUiGate.ets', source)
const fixture = JSON.parse(fs.readFileSync(new URL('../../shared/fixtures/contracts/device.json', import.meta.url), 'utf8'))

/** 将生产 ArkTS 在测试替身提供的系统边界内载入。 */
function load(file, globals) {
  const compiled = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, ...globals })
  return exports
}

/** 创建带可控播放位置、注册时序和系统数据记录的真实桥。 */
function audioBridge({ context = {}, sdkVersion = 26, available = true, createGate = null } = {}) {
  let now = 0
  let timerId = 0
  const timers = new Map()
  const responses = new Map()
  const events = []
  const metadata = []
  const playback = []
  const widgets = []
  const sessions = []
  const players = []
  const callbacks = new Map()
  const state = { failMetadata: false, imageMime: 'image/png', choice: [], saveGate: null, shortWrite: false }
  const storage = { requests: [], bytes: [], closes: 0 }
  const repo = { baseUrl: 'https://example.test', token: 'fixture-token', userName: 'fixture', nativePasskeySession: () => 1 }
  const imports = {
    '@kit.ArkTS': { util: { Base64Helper: class {
      decodeSync(data) { return Uint8Array.from(Buffer.from(data, 'base64')) }
    }, TextEncoder } },
    '@kit.AVSessionKit': { avSession: {
      PlaybackState: { PLAYBACK_STATE_PLAY: 'playing', PLAYBACK_STATE_PAUSE: 'paused' },
      async createAVSession() {
        const session = {
          on(command, callback) { callbacks.set(command, callback) },
          async activate() {},
          async deactivate() {},
          async destroy() { session.destroyed = true },
          async setAVMetadata(value) {
            if (state.failMetadata) throw new Error('unavailable')
            metadata.push({ ...value })
          },
          async setAVPlaybackState(value) { playback.push({ ...value }) },
        }
        sessions.push(session)
        await createGate
        return session
      },
    } },
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: sdkVersion } },
    '@kit.CoreFileKit': {
      picker: {
        DocumentSaveOptions: class {},
        DocumentViewPicker: class {
          async save(options) {
            storage.requests.push(options.newFileNames[0])
            return state.saveGate ? await state.saveGate : state.choice
          }
        },
      },
      fileIo: {
        OpenMode: { READ_WRITE: 1, TRUNC: 2 },
        openSync(uri) { return { uri, fd: 1 } },
        writeSync(_fd, data) {
          storage.bytes.push(...new Uint8Array(data))
          return data.byteLength - (state.shortWrite ? 1 : 0)
        },
        closeSync() { storage.closes++ },
      },
    },
    '@kit.ImageKit': { image: { createImageSource: () => ({
      getImageInfo: async () => ({ mimeType: state.imageMime }),
      release: async () => {},
    }) } },
    '@moviepilot/media_player': {
      /** 模拟独立 IJK 音频会话，所有进度和结束回调仍走真实插件桥。 */
      HarmonyEnhancedPlayerController: class {
        currentTime = 0
        duration = 0
        seeks = []
        /** 用合成媒体立即交付准备事件。 */
        async loadAudio(url, headers, callbacks) {
          players.push(this)
          this.source = url
          this.callbacks = callbacks
          callbacks.onPrepared(this.duration)
        }
        /** 将测试事件交给实际 IJK 监听器。 */
        fire(name, value) {
          if (name === 'durationUpdate') this.duration = value
          if (name === 'timeUpdate') this.callbacks.onProgress(value, this.duration, this.isPlaying())
          if (name === 'stateChange' && value === 'completed') this.callbacks.onCompletion()
          if (name === 'seekDone') this.callbacks.onSeekComplete()
          if (name === 'error') this.callbacks.onError(-1, -1)
        }
        /** 进入播放并派发第一帧。 */
        play() { this.state = 'playing'; this.callbacks.onProgress(this.currentTime, this.duration, true) }
        /** 返回播放状态。 */
        isPlaying() { return this.state === 'playing' }
        /** 标记暂停。 */
        pause() { this.state = 'paused' }
        /** 标记资源已释放。 */
        release() { this.released = true }
        /** 记录跳转请求。 */
        seekTo(position) { this.seeks.push(position); this.currentTime = position }
        /** 接收音量。 */
        setVolume() {}
        /** 接收倍速。 */
        setSpeed() {}
      },
    },
    '@kit.MediaKit': { media: {
      async createAVMetadataExtractor() {
      return {
        async fetchMetadata() {
          const data = new ArrayBuffer(this.dataSrc.fileSize)
          assert.equal(this.dataSrc.callback(data, data.byteLength, 0), data.byteLength)
          return { mimeType: 'video/mp4', hasAudio: 'yes', hasVideo: 'no' }
        },
        async release() {},
      }
    } } },
    '@moviepilot/core_rust_bridge': { MoviePilotRepository: { shared: () => repo } },
    '@moviepilot/design_system': { HarmonyAppearanceStore: {} },
    './HarmonyPluginCapsule': { HarmonyPluginCapsuleManager: { shared: () => ({ syncAudioPlaybackState() {} }) } },
    './HarmonyPluginPickerService': { HarmonyPluginPickerService: { features: () => ({}), hasCamera: () => false } },
    './HarmonyPluginNotificationService': { HarmonyPluginNotificationService: { isReminderSupported: () => true } },
    './HarmonyPluginScanService': { HarmonyPluginScanManager: { shared: () => ({ feature: () => ({}), available: () => false }) } },
    './HarmonyPluginDeviceUiGate': load(gateSource, {}),
  }
  const { HarmonyPluginNativeCapabilities } = load(source, {
    Math, Date: { now: () => now },
    require: name => imports[name] ?? {},
    AppStorage: { get: () => undefined },
    canIUse: () => available,
    setInterval: callback => { timers.set(++timerId, callback); return timerId },
    clearInterval: id => timers.delete(id),
  })
  const bridge = new HarmonyPluginNativeCapabilities(
    () => context, () => repo.baseUrl, () => repo.token,
    (id, ok, value, code) => responses.set(id, { ok, value: JSON.parse(value), code }),
    (name, value) => events.push({ name, value: JSON.parse(value) }), () => {},
  )
  bridge.ensureWidgetEventPoller = () => {}
  bridge.ensureVolumeListener = () => {}
  bridge.syncNowPlayingWidgetStore = async (active, playing, position) =>
    widgets.push({ active, playing, position, lyrics: bridge.nowPlayingLyrics })

  /** 发起真实桥消息并等到系统替身链完成。 */
  async function send(type, payload = {}, id = type) {
    assert.equal(bridge.handle(type, id, payload), true)
    await new Promise(resolve => setImmediate(resolve))
    return responses.get(id)?.value
  }

  /** 推进系统计时并触发注册的回调。 */
  function tick(ms) {
    now += ms
    for (const callback of timers.values()) callback()
  }

  return { bridge, send, tick, timers, metadata, playback, widgets, sessions, callbacks, responses, events, state, storage, repo, players }
}

test('短流从同一曲目的中断点重读，实际达到末尾后只发送一次完成', async () => {
  const { send, events, players } = audioBridge()
  const src = 'https://example.test/fixture.wav'
  const start = await send('audio.play', { url: src, durationMs: 9000 })
  assert.equal(start.durationMs, 9000)
  const first = players[0]
  first.duration = 3000
  first.fire('durationUpdate', 3000)
  first.fire('timeUpdate', 2900)
  first.fire('stateChange', 'completed')
  await new Promise(resolve => setImmediate(resolve))
  const replacement = players[1]
  assert.equal(first.released, true)
  assert.equal(replacement.source, src)
  assert.deepEqual(replacement.seeks, [2900])
  assert.notEqual(replacement.state, 'playing')
  first.fire('error', new Error('旧流错误'))
  replacement.fire('seekDone', 2900)
  assert.equal(replacement.state, 'playing')
  replacement.duration = 9000
  replacement.currentTime = 9000
  replacement.fire('stateChange', 'completed')
  replacement.fire('stateChange', 'completed')
  assert.deepEqual(events.filter(event => event.name === 'audio.play.ended').map(event => event.value),
    [{ playbackId: start.playbackId, durationMs: 9000 }])
  assert.equal(events.filter(event => event.name === 'audio.play.error').length, 0)
})

test('第二次提前结束暂停在原曲，手动继续仍用原播放身份', async () => {
  const { send, events, players } = audioBridge()
  const start = await send('audio.play', { url: 'https://example.test/fixture.wav', durationMs: 9000 })
  players[0].currentTime = 2950
  players[0].fire('stateChange', 'completed')
  await new Promise(resolve => setImmediate(resolve))
  players[1].fire('seekDone', 2950)
  players[1].currentTime = 3000
  players[1].fire('stateChange', 'completed')
  const status = await send('audio.status')
  assert.equal(status.state, 'paused')
  assert.equal(status.positionMs, 3000)
  assert.equal(status.durationMs, 9000)
  assert.equal(status.playbackId, start.playbackId)
  assert.equal(events.filter(event => event.name === 'audio.play.ended').length, 0)
  assert.equal(events.find(event => event.name === 'audio.play.error').value.code, 'AUDIO_INTERRUPTED')
  assert.equal((await send('audio.resume')).playbackId, start.playbackId)
  assert.deepEqual(players[2].seeks, [3000])
  await send('audio.stop')
  players[2].fire('seekDone', 3000)
  assert.equal(events.at(-1).value.state, 'stopped')
})

test('插件自播按位置和速度推进行歌词，暂停、拖动和换曲同步卡片', async () => {
  const { send, tick, metadata, playback, widgets, timers, sessions } = audioBridge()
  const title = '带时间轴的音频'
  const lyricLines = [{ timeMs: 1300, text: '第二行' }, { timeMs: 100, text: '第一行' },
    null, { timeMs: -50, text: '忽略' }, { timeMs: 1300, text: '修正后的第二行' }]
  assert.deepEqual(await send('audio.setNowPlaying', { title, lyrics: '前奏', lyricLines, durationMs: 2000,
    positionMs: 0, rate: 2, isPlaying: true }), { registered: true })
  assert.equal(metadata.at(-1).singleLyricText, '前奏')
  assert.equal(metadata.at(-1).lyric, '[00:00.100]第一行\n[00:01.300]修正后的第二行')
  tick(100)
  assert.equal(metadata.at(-1).singleLyricText, '第一行')
  const count = metadata.length
  tick(200)
  assert.equal(metadata.length, count)
  tick(400)
  assert.equal(widgets.at(-1).lyrics, '修正后的第二行')
  await send('audio.setNowPlaying', { title, durationMs: 2000, positionMs: 600, isPlaying: false })
  tick(5000)
  assert.equal(playback.at(-1).state, 'paused')
  assert.equal(playback.at(-1).position.elapsedTime, 600)
  assert.equal(widgets.at(-1).lyrics, '第一行')
  assert.equal(timers.size, 0)
  await send('audio.setNowPlaying', { title: '不带歌词的下一首' })
  assert.equal(metadata.at(-1).subtitle, '')
  assert.equal(widgets.at(-1).lyrics, '')
  await send('audio.clearNowPlaying')
  assert.equal(sessions[0].destroyed, true)
  assert.equal(widgets.at(-1).active, false)
})

test('内联播放器使用实际位置，旧版系统可读取 LRC 与字幕字段', async () => {
  const { bridge, send, callbacks, metadata, playback, tick, timers } = audioBridge({ sdkVersion: 12 })
  const seeks = []
  bridge.playbackId = 'native'
  bridge.playbackPositionMs = 1800
  bridge.playbackState = 'playing'
  bridge.inlinePlayer = { seekTo: position => seeks.push(position) }
  await send('audio.setNowPlaying', { title: '内联', durationMs: 2000, lyricLines: [
    { timeMs: 0, text: '开头' }, { timeMs: 1500, text: '下一句' },
  ] })
  assert.equal(timers.size, 0)
  assert.equal(metadata.at(-1).subtitle, '下一句')
  assert.equal('singleLyricText' in metadata.at(-1), false)
  callbacks.get('seek')(50)
  assert.deepEqual(seeks, [50])
  assert.equal(playback.at(-1).position.elapsedTime, 50)
  assert.equal(metadata.at(-1).subtitle, '开头')
  tick(3000)
  assert.equal(metadata.at(-1).subtitle, '开头')
})

test('已声明的系统动作可转发，换曲及关闭会撤销旧动作', async () => {
  const { send, callbacks, events } = audioBridge()
  const capability = await send('device.capabilities')
  assert.equal(capability.features['audio.setNowPlaying'].parameters.timedLyrics, 'supported')
  assert.equal(capability.features['audio.setNowPlaying'].parameters.customButtons, 'unsupported')
  assert.equal(capability.features['audio.setSpectrum'].support, 'unsupported')
  const payload = { title: '曲目', customActions: [{ id: 'repeat', title: '单曲循环' }],
    canNext: true, canPrevious: false, canSeek: false }
  await send('audio.setNowPlaying', payload)
  callbacks.get('commonCommand')('unknown')
  callbacks.get('commonCommand')('repeat')
  callbacks.get('playNext')()
  callbacks.get('playPrevious')()
  callbacks.get('seek')(50)
  assert.deepEqual(events.map(item => item.value), [{ command: 'custom', actionId: 'repeat' }, { command: 'next' }])
  await send('audio.setNowPlaying', { title: '换曲' })
  callbacks.get('commonCommand')('repeat')
  await send('audio.clearNowPlaying')
  callbacks.get('play')()
  assert.equal(events.length, 2)
})

test('系统不可用以及清除期间迟到的注册返回实际结果', async () => {
  const unavailable = audioBridge({ context: null })
  assert.equal((await unavailable.send('device.capabilities')).features['audio.setNowPlaying'].support, 'unavailable')
  assert.deepEqual(await unavailable.send('audio.setNowPlaying', { title: '无系统上下文' }), { registered: false })
  const failed = audioBridge()
  failed.state.failMetadata = true
  assert.deepEqual(await failed.send('audio.setNowPlaying', { title: '系统拒绝元数据' }), { registered: false })
  let release
  const inFlight = audioBridge({ createGate: new Promise(resolve => { release = resolve }) })
  await inFlight.send('audio.setNowPlaying', { title: '迟到' })
  await inFlight.send('audio.clearNowPlaying')
  release()
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(inFlight.responses.get('audio.setNowPlaying').value, { registered: false })
  assert.deepEqual(inFlight.responses.get('audio.clearNowPlaying').value, { cleared: true })
  assert.equal(inFlight.sessions[0].destroyed, true)
  assert.equal(inFlight.metadata.length, 0)
  assert.equal(inFlight.widgets.at(-1).active, false)
})

test('保存结果使用系统识别 MIME，文档选择器取消与短写各有明确结果', async () => {
  const { send, state, storage, responses } = audioBridge()
  const payload = { base64: 'AQID', mimeType: 'image/jpeg' }
  const saved = fixture.cases.find(item => item.id === 'result-device.saveMedia').instance.result
  const cancelled = fixture.cases.find(item => item.id === 'result-cancelled-device.saveMedia').instance.result
  assert.deepEqual(await send('device.saveMedia', payload), cancelled)
  assert.equal(storage.bytes.length, 0)
  state.choice = ['file://fixture']
  assert.deepEqual(await send('device.saveMedia', payload), saved)
  assert.deepEqual(storage.bytes, [1, 2, 3])
  assert.match(storage.requests.at(-1), /\.png$/)
  state.imageMime = ''
  assert.deepEqual(await send('device.saveMedia', payload), { saved: true, mimeType: 'audio/mp4', destination: 'documents' })
  assert.match(storage.requests.at(-1), /\.m4a$/)
  state.shortWrite = true
  await send('device.saveMedia', payload)
  assert.equal(responses.get('device.saveMedia').code, 'SAVE_MEDIA_FAILED')
  assert.equal(storage.closes, 3)
})

test('选择期间更换账号禁止写入，WAV 请求在录音权限前返回', async () => {
  const { send, state, repo, storage, responses } = audioBridge()
  let resolvePicker
  state.saveGate = new Promise(resolve => { resolvePicker = resolve })
  assert.equal(await send('device.saveMedia', { base64: 'AQID' }), undefined)
  assert.equal(storage.requests.length, 1)
  repo.token = 'new-session'
  resolvePicker(['file://fixture'])
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(storage.bytes.length, 0)
  assert.equal(responses.get('device.saveMedia'), undefined)
  await send('audio.record.start', { format: 'wav' })
  assert.equal(responses.get('audio.record.start').code, 'UNSUPPORTED_PARAMETER')
})
