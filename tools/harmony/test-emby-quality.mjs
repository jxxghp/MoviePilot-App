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
const remote = fs.readFileSync(path.join(base, 'RemotePlaybackSource.ets'), 'utf8').replace(/^import .*$/gm, '')
const mediaModels = fs.readFileSync(path.join(base, 'MediaPlayerModels.ets'), 'utf8')
const iso = mediaModels.slice(mediaModels.indexOf('export function isIsoTarget'), mediaModels.indexOf('/** 原生播放器释放带租约'))
const view = fs.readFileSync(path.join(base, 'NativeMediaPlayerView.ets'), 'utf8')
const controls = view.slice(view.indexOf('  private invalidateQuality('), view.indexOf('  private tryFallbackVideoRoute('))
const compiled = ts.transpileModule([model, remote, iso, 'export class Player {', controls, '}'].join('\n'), {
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
  const requests = [], switches = [], stops = [], releases = []
  const service = {
    transport: { isSameOriginUrl: () => false, isAllowSelfSigned: () => false },
    fetchVideoStreamInfo: async () => direct('two'),
    fetch: async () => ({ statusCode: 200, body: Uint8Array.of(1, 2, 3, 4).buffer, headers: { 'Set-Cookie': 'synthetic', 'Content-Type': 'video/mp2t' } }),
  }
  vm.runInNewContext(compiled.outputText, {
    exports, ArrayBuffer, url: { URL }, RustCoreBridge: { openRemoteMedia: (...args) => service.open(...args), deviceSmbJson: async raw => { releases.push(JSON.parse(raw).token) }, isSameHttpOrigin: (a, b) => new URL(a).origin === new URL(b).origin },
    rcp: {
      /** 记录实际提交给系统的请求。 */
      Request: class {
        /** 保存地址、方法和媒体头。 */
        constructor(url, method, headers) { Object.assign(this, { url, method, headers }) }
      },
      createSession: () => ({ fetch(request) { requests.push(request); return service.fetch(request) }, close() {} }),
    },
    MoviePilotRepository: { shared: () => service }, buildPlaybackRequestFromStreamInfo: stream => stream,
    HarmonyPlaybackProgressReporter: { shared: () => ({ ensureClientId: async () => 'device+1' }) },
  })
  const host = Object.assign(new exports.Player(), {
    quality: exports.EMBY_LEVELS[0], qualityEpoch: 0, videoLoadGeneration: 1, encodingDevice: '', activeVideoReq: direct(),
    positionMs: 32001, isPlaying: false, request: { isAudio: false },
    resolveLiveVideoPositionMs() { return this.positionMs }, showTransientHud() {},
    dispatchVideoSync(...args) { stops.push(args) },
    async initVideoPlayer(req, ...args) { this.activeVideoReq = req; switches.push(args); this.videoLoadGeneration++ },
  })
  return { ...exports, host, service, requests, switches, stops, releases }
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

test('同源转码分片才携带直连认证，关闭后不接收迟到数据', async () => {
  const { RemotePlaybackSource, EmbyDirectSession, EMBY_LEVELS, service, requests } = setup()
  const session = EmbyDirectSession.from(direct())
  const stream = new RemotePlaybackSource(session.playlist(EMBY_LEVELS[2], 'device'), session.headers)
  const segment = 'https://example.test/sub/segment.ts'
  assert.equal((await stream.read('https://other.test/segment.ts', '')).byteLength, 0)
  assert.equal(requests.length, 0)
  service.fetch = async request => {
    request.destination(Uint8Array.of(2, 3).buffer)
    return { statusCode: 200, headers: {} }
  }
  assert.deepEqual([...new Uint8Array(await stream.read(segment, ''))], [2, 3])
  assert.equal(requests[0].configuration.transfer.timeout.transferMs, 15000)
  assert.equal(requests[0].configuration.transfer.autoRedirect, false)
  assert.deepEqual(Object.keys(requests[0].headers), ['x-emby-token'])
  service.fetch = async request => {
    if (request.url === segment) return { statusCode: 302, headers: { Location: 'https://other.test/file.ts' } }
    request.destination(Uint8Array.of(1).buffer)
    return { statusCode: 200, headers: {} }
  }
  assert.equal((await stream.read(segment, '')).byteLength, 1)
  assert.deepEqual(Object.keys(requests[2].headers), [])
  assert.equal(requests[2].configuration.security.remoteValidation, 'system')
  assert.equal(stream.target, session.playlist(EMBY_LEVELS[2], 'device'))
  let resolve
  service.fetch = () => new Promise(done => { resolve = done })
  const pending = stream.read(segment, '')
  stream.close()
  resolve({ statusCode: 200, headers: {} })
  assert.equal((await pending).byteLength, 0)
  assert.equal((await stream.read(segment, '')).byteLength, 0)
  assert.equal(requests.length, 4)
})

test('STRM 原盘识别保留大文件长度和章节，普通视频不误判', async () => {
  const { RemotePlaybackSource, service, isIsoTarget } = setup()
  assert.equal(isIsoTarget('https://example.test/movie%2EISO?x=1'), true)
  assert.equal(isIsoTarget('https://example.test/movie.mkv?x=.iso'), false)
  const target = 'https://example.test/stream'
  const req = { fileName: 'movie.strm', activeRouteKind: 'strm_direct' }
  const data = new Uint8Array(65536)
  service.fetch = async request => {
    request.destination(data.buffer)
    return { statusCode: 206, headers: { 'Content-Range': 'bytes 0-65535/97123456789' } }
  }
  service.open = async (url, size, disc) => {
    assert.equal(url, target)
    assert.equal(size, 97123456789)
    assert.equal(disc, true)
    return JSON.stringify({ stream: { url: 'local', token: 'sample' }, playlist: { durationMs: 12000, chapterPositionsMs: [0, 6000] } })
  }
  assert.equal(await new RemotePlaybackSource(target, {}).open(req), target)
  const hinted = new RemotePlaybackSource(target, {})
  assert.equal(await hinted.open({ ...req, isoHint: true }), 'local')
  data.set(Buffer.from('NSR03'), 34817)
  const probe = new RemotePlaybackSource(target, {})
  assert.equal(await probe.open(req), 'local')
  const proxy = new RemotePlaybackSource(target, {})
  assert.equal(await proxy.open({ activeRouteKind: 'mp_proxy', probeDisc: true }), 'local')
  assert.equal(probe.durationMs, 12000)
  assert.equal(probe.chapters[1].startMs, 6000)
  service.fetch = async () => ({ statusCode: 206, headers: { 'Content-Range': 'bytes 1-65536/97123456789' } })
  await assert.rejects(new RemotePlaybackSource(target, {}).open({ ...req, isoHint: true }))
})

/** 构造能以真实 Range 语义读取探测头的远程蓝光测试源。 */
function discSetup() {
  const { RemotePlaybackSource, service, releases } = setup()
  const target = 'https://media.test/feature.iso'
  service.fetch = async request => {
    request.destination(new ArrayBuffer(65536))
    return { statusCode: 206, headers: { 'Content-Range': 'bytes 0-65535/97123456789' } }
  }
  const titles = [{ id: 2, durationMs: 24000 }, { id: 0, durationMs: 8000 }]
  service.open = async (url, size, disc, read, hls, requested) => {
    assert.equal(url, target)
    assert.equal(size, 97123456789)
    assert.equal(disc, true)
    assert.equal(hls, false)
    const item = titles.find(value => value.id === (requested ?? 2))
    if (!item) return JSON.stringify({ status: 'failed', code: 'invalid_title' })
    return JSON.stringify({ stream: { url: 'local/' + item.id, token: 'stream-' + item.id },
      playlist: { ...item, chapterPositionsMs: [0, 2500, 2500, 2000, 9000, 24000] },
      mainPlaylistID: 2, playlists: [...titles, { id: 2, durationMs: 1000 }, { id: -1, durationMs: 150 }] })
  }
  return { create: () => new RemotePlaybackSource(target, {}), service, releases }
}

test('远程原盘默认正片，零号标题可独立选播，按本标题截取章节与时长', async () => {
  const { create, releases } = discSetup()
  const movie = create(), extra = create()
  assert.equal(await movie.open({}), 'local/2')
  assert.equal(movie.selectedPlaylistId, 2)
  assert.equal(movie.mainPlaylistId, 2)
  assert.equal(movie.discTitles.length, 2)
  assert.equal(movie.durationMs, 24000)
  assert.equal(movie.chapters.length, 3)
  assert.equal(await extra.open({ remotePlaylistId: 0 }), 'local/0')
  assert.equal(extra.selectedPlaylistId, 0)
  assert.equal(extra.mainPlaylistId, 2)
  assert.equal(extra.durationMs, 8000)
  assert.deepEqual(Array.from(extra.chapters, c => c.startMs), [0, 2500])
  extra.close()
  extra.close()
  assert.deepEqual(releases, ['stream-0'])
  movie.close()
  assert.deepEqual(releases, ['stream-0', 'stream-2'])
})

test('无效或受保护的远程原盘拒绝播放，选择失效时不能静默切回正片', async () => {
  const { create, service, releases } = discSetup()
  await assert.rejects(create().open({ remotePlaylistId: 1 }), /原盘标题不可用/)
  service.open = async () => JSON.stringify({ status: 'failed', code: 'protected' })
  await assert.rejects(create().open({}), /受保护/)
  service.open = async () => JSON.stringify({ stream: { url: 'local/2', token: 'stale' },
    playlist: { id: 2, durationMs: 24000, chapterPositionsMs: [] } })
  await assert.rejects(create().open({ remotePlaylistId: 0 }), /原盘标题不可用/)
  assert.deepEqual(releases, ['stale'])
})

test('停播后晚到的原盘解析结果只释放自己的令牌', async () => {
  const { create, service, releases } = discSetup()
  const wait = Promise.withResolvers(), started = Promise.withResolvers()
  service.open = () => { started.resolve(); return wait.promise }
  const source = create()
  const pending = source.open({ remotePlaylistId: 0 })
  await started.promise
  source.close()
  wait.resolve(JSON.stringify({ stream: { token: 'late', url: 'local/0' } }))
  await assert.rejects(pending, /已停止播放/)
  assert.deepEqual(releases, ['late'])
})

test('暂停时换流保留断点，新清单切换后只结束旧会话，失败仅回退一次', async () => {
  const { host, EMBY_LEVELS, switches, requests, stops } = setup()
  await host.changeQuality(EMBY_LEVELS[2])
  assert.equal(host.routeSummaryLabel(), 'Emby 转码 · HLS')
  assert.deepEqual(switches[0], [32001, false, true])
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

test('重复会话和切集时迟到的清单均不替换当前片源', async () => {
  const { service, host, EMBY_LEVELS, switches, requests } = setup()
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


test('媒体代理兼容分段空白，仅同源显式信任，错位或截断仍拒绝', async () => {
  const { RemotePlaybackSource, service, requests } = setup()
  const target = 'https://example.test/stream'
  const source = new RemotePlaybackSource(target, {})
  service.transport = { isSameOriginUrl: url => url === target, isAllowSelfSigned: () => true }
  let range = 'Bytes  0 - 2 / 3000 '
  service.fetch = async request => {
    request.destination(Uint8Array.of(1, 2, 3).buffer)
    return { statusCode: 206, headers: { 'Content-Range': range } }
  }
  assert.equal((await source.read(target, '0-2')).byteLength, 3)
  assert.equal(requests[0].configuration.security.remoteValidation, 'skip')
  range = 'bytes 1-3/3000'
  assert.equal((await source.read(target, '0-2')).byteLength, 0)
  range = 'bytes 0-3/3000'
  assert.equal((await source.read(target, '0-3')).byteLength, 0)
})

test('本地库无扩展名 HLS 直接打开同源清单与查询参数分片，无需第三方服务', async () => {
  const { RemotePlaybackSource, service, requests } = setup()
  const target = 'https://example.test/mediaserver/stream?itemid=movie'
  const segment = target + '&segment=0.ts'
  const player = new RemotePlaybackSource(target, { 'X-Synthetic': 'session' })
  const req = { server: 'MoviePilot Local', serverType: 'local', fileName: 'stream.m3u8', sourceContainer: 'hls' }
  const local = 'http://127.0.0.1:1234/master.m3u8'
  service.fetch = async request => {
    request.destination(Uint8Array.of(1).buffer)
    return { statusCode: 200, headers: {} }
  }
  service.open = async (url, size, disc, read, localHls) => {
    assert.equal(localHls, true)
    assert.equal(url, target)
    assert.equal(size, 0)
    assert.equal(disc, false)
    assert.equal((await read(target)).byteLength, 1)
    assert.equal((await read(segment)).byteLength, 1)
    assert.equal((await read('https://other.test/stream?segment=0.ts')).byteLength, 0)
    return JSON.stringify({ token: 'fixture', url: local })
  }
  assert.equal(await player.open(req), local)
  assert.deepEqual(requests.map(request => request.url), [target, segment])
  assert.ok(requests.every(request => request.configuration.transfer.timeout.transferMs === 90000))
  assert.ok(requests.every(request => request.headers['X-Synthetic'] === 'session' && !request.headers.Range))
  player.close()
})
