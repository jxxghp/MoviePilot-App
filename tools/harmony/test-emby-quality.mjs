/** 以真实换流逻辑验证直连会话、资源加载、画质切换及恢复。 */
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
const base = path.join(root, 'harmony/commons/media_player/src/main/ets')
const model = fs.readFileSync(path.join(base, 'EmbyQuality.ets'), 'utf8').replace(/^import .*$/gm, '')
const view = fs.readFileSync(path.join(base, 'NativeMediaPlayerView.ets'), 'utf8')
const controls = view.slice(view.indexOf('  private invalidateQuality('), view.indexOf('  private tryFallbackVideoRoute('))
const compiled = ts.transpileModule([model, 'export class Player {', controls, '}'].join('\n'), {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

/** 构造保留反向代理前缀和多版本信息的合成直连。 */
function direct(id = 'one') {
  return {
    itemId: 'film', server: 'home', serverType: 'Emby', mediaSourceId: 'source+2', playSessionId: id,
    url: 'https://example.test/sub/Videos/film/stream?Static=true&MediaSourceId=source%2B2&PlaySessionId=' + id,
    headers: { 'X-Emby-Token': 'synthetic-media', Authorization: 'synthetic-instance', Cookie: 'synthetic' },
    isSessionBound: true, activeRouteKind: 'server_lan', isAudio: false, title: '测试', subtitle: '',
  }
}

/** 仅替换系统资源请求、远程清单和解码器，保留真实的异步换流顺序。 */
function setup() {
  const exports = {}
  const requests = [], switches = [], stops = []
  const service = {
    sdkApiVersion: 18, fetchVideoStreamInfo: async () => direct('two'),
    fetch: async () => ({ statusCode: 200, body: Uint8Array.of(1, 2, 3, 4).buffer, headers: { 'Set-Cookie': 'synthetic', 'Content-Type': 'video/mp2t' } }),
  }
  vm.runInNewContext(compiled.outputText, {
    exports, ArrayBuffer, deviceInfo: service, RustCoreBridge: { isSameHttpOrigin: (a, b) => new URL(a).origin === new URL(b).origin },
    rcp: {
      /** 记录实际提交给系统的请求。 */
      Request: class {
        /** 保存地址、方法和媒体头。 */
        constructor(url, method, headers) { Object.assign(this, { url, method, headers }) }
      },
      createSession: () => ({ fetch(request) { requests.push(request); return service.fetch(request) }, close() {} }),
    },
    media: {
      createMediaSourceWithUrl: url => ({ url, setMediaResourceLoaderDelegate(value) { this.loader = value } }),
      LoadingRequestError: { LOADING_ERROR_SUCCESS: 0, LOADING_ERROR_NO_RESOURCE: 2 },
    },
    MoviePilotRepository: { shared: () => service }, buildPlaybackRequestFromStreamInfo: stream => stream,
    HarmonyPlaybackProgressReporter: { shared: () => ({ ensureClientId: async () => 'device+1' }) },
  })
  const host = Object.assign(new exports.Player(), {
    quality: exports.EMBY_LEVELS[0], qualityEpoch: 0, videoLoadGeneration: 1, encodingDevice: '', activeVideoReq: direct(),
    positionMs: 32001, isPlaying: false, activeEngineKind: 'native', request: { isAudio: false },
    resolveLiveVideoPositionMs() { return this.positionMs }, showTransientHud() {},
    dispatchVideoSync(...args) { stops.push(args) },
    async initVideoPlayer(req, ...args) { this.activeVideoReq = req; switches.push(args); this.videoLoadGeneration++ },
  })
  return { ...exports, host, service, requests, switches, stops }
}

test('只对已绑定的同服直连开放画质，重建参数和结束范围，拒绝重复会话与错版', async () => {
  const { EmbyDirectSession, EMBY_LEVELS, requests } = setup()
  const req = direct(), session = EmbyDirectSession.from(req)
  for (const change of [{ serverType: 'other' }, { isAudio: true }, { isSessionBound: false }, { activeRouteKind: 'mp_proxy' },
    { headers: {} }, { playSessionId: 'other' }, { mediaSourceId: 'other' }, { url: req.url + '&playSessionId=one' },
    { url: req.url.replace('/film/', '/..%2fother/') }, { url: req.url.replace('example', 'user@example') }]) {
    assert.equal(EmbyDirectSession.from({ ...req, ...change }), null)
  }
  assert.equal(session.canReplace(session), false)
  assert.equal(EmbyDirectSession.from({ ...direct('two'), server: 'other' }).canReplace(session), false)
  assert.equal(session.playlist(EMBY_LEVELS[0], 'device'), '')
  for (const [i, height, width, mbps] of [[1, 1080, 1920, 8], [2, 720, 1280, 4], [3, 480, 853, 2]]) {
    const url = new URL(session.playlist(EMBY_LEVELS[i], 'device+1'))
    assert.equal(url.pathname, '/sub/Videos/film/master.m3u8')
    for (const [key, value] of Object.entries({ MaxHeight: height, MaxWidth: width, VideoBitrate: mbps * 1e6, DeviceId: 'device+1', MediaSourceId: 'source+2' })) {
      assert.equal(url.searchParams.get(key), String(value))
    }
    assert.equal(url.searchParams.has('Static'), false)
  }
  assert.ok(await session.stop('device+1'))
  assert.equal(requests[0].method, 'DELETE')
  assert.equal(requests[0].url, 'https://example.test/sub/Videos/ActiveEncodings?DeviceId=device%2B1&PlaySessionId=one')
  assert.equal(requests[0].configuration.transfer.autoRedirect, false)
  assert.deepEqual(Object.keys(requests[0].headers), ['x-emby-token'])
})

test('媒体资源回调检查分片来源、拒绝自动跳转、处理范围及关闭后迟到结果', async () => {
  const { EmbyDirectSession, EmbyStreamLoader, EMBY_LEVELS, service, requests } = setup()
  const session = EmbyDirectSession.from(direct()), stream = new EmbyStreamLoader(session)
  const { loader } = stream.source(session.playlist(EMBY_LEVELS[2], 'device'))
  const calls = []
  const segment = {
    url: 'https://example.test/sub/segment.ts',
    respondHeader(_, headers) { calls.push(Object.keys(headers)) },
    respondData(_, offset, buffer) { calls.push([offset, ...new Uint8Array(buffer)]); return buffer.byteLength },
    finishLoading(_, response) { calls.push(response) },
  }
  assert.equal(loader.open({ url: 'https://other.test/segment.ts' }), 0)
  const id = loader.open(segment)
  await stream.read(id, 1, 2)
  assert.deepEqual(calls, [['content-type'], [1, 2, 3], 0])
  assert.equal(requests[0].headers.Range, 'bytes=1-2')
  assert.equal(requests[0].configuration.transfer.autoRedirect, false)
  service.fetch = async () => ({ statusCode: 302 })
  await stream.read(id, 0, -1)
  assert.equal(calls.pop(), 2)
  let resolve
  service.fetch = () => new Promise(done => { resolve = done })
  const pending = stream.read(id, 0, -1)
  stream.close()
  resolve({ statusCode: 200, body: new ArrayBuffer(1), headers: {} })
  await pending
  assert.equal(calls.length, 3)
  assert.equal(loader.open(segment), 0)
})

test('暂停时换流保留断点，新清单切换后只结束旧会话，失败仅回退一次', async () => {
  const { host, EMBY_LEVELS, switches, requests, stops } = setup()
  await host.changeQuality(EMBY_LEVELS[2])
  assert.equal(host.routeSummaryLabel(), 'Emby 转码 · HLS')
  assert.deepEqual(switches[0], [32001, 'native', false, true])
  assert.equal(stops.length, 0)
  await host.changeQuality(EMBY_LEVELS[3])
  assert.equal(host.activeVideoReq.playSessionId, 'two')
  assert.deepEqual(stops, [['stop', true, 32001]])
  assert.ok(host.recoverQuality())
  assert.equal(host.recoverQuality(), false)
  assert.deepEqual(requests.map(req => new URL(req.url).searchParams.get('PlaySessionId')), ['one', 'two'])
  assert.equal(host.quality.height, 0)
  assert.match(host.qualityNotice, /480p/)
})

test('旧系统、重复会话和切集时迟到的清单均不替换当前片源', async () => {
  const { service, host, EMBY_LEVELS, switches, requests } = setup()
  service.sdkApiVersion = 17
  await host.changeQuality(EMBY_LEVELS[2])
  assert.equal(switches.length, 0)
  service.sdkApiVersion = 18
  await host.changeQuality(EMBY_LEVELS[2])
  service.fetchVideoStreamInfo = async () => direct()
  await host.changeQuality(EMBY_LEVELS[1])
  assert.equal(host.quality.height, 720)
  assert.match(host.qualityNotice, /保留当前画质/)
  let resolve
  service.fetchVideoStreamInfo = () => new Promise(done => { resolve = done })
  const pending = host.changeQuality(EMBY_LEVELS[1])
  await new Promise(done => setImmediate(done))
  host.invalidateQuality()
  resolve(direct('late'))
  await pending
  assert.equal(switches.length, 1)
  assert.equal(requests.length, 0)
})
