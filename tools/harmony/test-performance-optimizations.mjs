/** 验证鸿蒙端 P0 + P1 性能优化：持久化 RCP 连接复用、401 单飞刷新、外站熔断、图片磁盘缓存与 640px 降采样、无卡片跳过同步、仓库缓存/并发及 TV 懒加载。 */
import { basicServices } from './playback-control-fixture.mjs'
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compilerPath = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk', '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk']
  .filter(Boolean).flatMap(sdk => [
    path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
  ]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compilerPath)

/** 编译任意 ArkTS 文件为 CommonJS，确保零诊断错误。 */
function compileFile(relative) {
  const source = fs.readFileSync(path.join(root, relative), 'utf8')
  const out = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true },
    reportDiagnostics: true,
  })
  assert.equal(out.diagnostics?.length ?? 0, 0, `${relative} 编译应无诊断错误`)
  return out.outputText
}

/** 从带 ArkUI 组件的文件中提取纯逻辑前缀（到 `@Component` 之前）并编译。 */
function compileBeforeComponent(relative) {
  const source = fs.readFileSync(path.join(root, relative), 'utf8')
  const cut = source.indexOf('@Component')
  assert.ok(cut > 0, `未在 ${relative} 中找到 @Component`)
  const out = ts.transpileModule(source.slice(0, cut), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(out.diagnostics?.length ?? 0, 0, `${relative} 逻辑部分编译应无诊断错误`)
  return out.outputText
}

/** 构造可控释放的 Promise。 */
function deferred() {
  let resolve
  let reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

/** 构造受控的 NativeRcpTransport 夹具，验证持久化 RCP 会话、401 单飞刷新与外站熔断。 */
function transportHarness() {
  const sessions = []
  const requests = []
  const parserExports = {}
  vm.runInNewContext(compileFile('harmony/commons/core_rust_bridge/src/main/ets/network/NativeSseParser.ets'), {
    exports: parserExports,
  })
  const rust = {
    serverAddressContains: (base, url) => Boolean(base) && (url === base || url.startsWith(`${base}/`)),
    buildV3EndpointUrl: (base, segments) => `${base}/api/v1/${segments.join('/')}`,
    mergeCfAccessCookie: (cookie, token) => `${cookie ? `${cookie}; ` : ''}CF_Authorization=${token}`,
    classifyAuthStatus: (status) => status === 401 ? 'logout' : 'forbidden',
  }
  const rcp = {
    Request: class {
      constructor(url, method, headers, content) { Object.assign(this, { url, method, headers, content }) }
    },
    createSession(config) {
      const session = {
        config,
        closed: false,
        fetches: 0,
        fetch(request) {
          this.fetches += 1
          const d = deferred()
          const entry = { request, session, completion: d }
          requests.push(entry)
          return d.promise
        },
        close() { this.closed = true },
      }
      sessions.push(session)
      return session
    },
  }
  const exports = {}
  vm.runInNewContext(compileFile('harmony/commons/core_rust_bridge/src/main/ets/network/NativeRcpTransport.ets'), {
    exports, Uint8Array, ArrayBuffer, Date, Map, Set, Object, Array, String, Number, Math,
    require(name) {
      if (name === '@kit.RemoteCommunicationKit') return { rcp }
      if (name === '@kit.NetworkKit') return { http: { createHttp() { throw new Error('应复用 RCP 会话而非回退 http') } } }
      if (name === '@kit.CoreFileKit') return { fileIo: {} }
      if (name === '@kit.ArkTS') return { util: { TextDecoder: { create: () => ({ decodeToString: d => new TextDecoder().decode(d) }) } } }
      if (name === '../bridge/RustCoreBridge') return { RustCoreBridge: rust }
      if (name === './NativeSseParser') return parserExports
      throw new Error(`unexpected import: ${name}`)
    },
  })
  const transport = new exports.NativeRcpTransport()
  transport.setBaseUrl('https://mp.example.test')
  transport.setSessionToken('tok-1')
  return { transport, sessions, requests }
}

/** 构造 RCP 响应对象。 */
function rcpResp(statusCode, bodyOrText = '{}', headers = {}) {
  const isBuf = bodyOrText instanceof ArrayBuffer
  return {
    statusCode,
    headers,
    body: isBuf ? bodyOrText : undefined,
    toString: () => isBuf ? '' : String(bodyOrText),
  }
}

/** 推进微任务队列。 */
async function flushTicks(n = 8) {
  for (let i = 0; i < n; i++) await Promise.resolve()
}

test('NativeRcpTransport：跨请求复用单个持久化 rcp.Session，切换自签名证书策略时关闭重建', async () => {
  const h = transportHarness()
  const p1 = h.transport.execute('https://mp.example.test/api/v1/a', 'GET', 'tok-1')
  const p2 = h.transport.execute('https://mp.example.test/api/v1/b', 'GET', 'tok-1')
  const p3 = h.transport.fetchBinary('https://mp.example.test/api/v1/system/img/1', 'tok-1')
  assert.equal(h.sessions.length, 1)
  assert.equal(h.sessions[0].fetches, 3)
  assert.equal(h.sessions[0].closed, false)

  h.requests[0].completion.resolve(rcpResp(200, '{"ok":1}'))
  h.requests[1].completion.resolve(rcpResp(200, '{"ok":2}'))
  h.requests[2].completion.resolve(rcpResp(200, new Uint8Array([1, 2, 3]).buffer))
  await Promise.all([p1, p2, p3])
  assert.equal(h.sessions[0].closed, false)

  h.transport.setAllowSelfSigned(true)
  assert.equal(h.sessions[0].closed, true)
  const p4 = h.transport.execute('https://mp.example.test/api/v1/c', 'GET', 'tok-1')
  assert.equal(h.sessions.length, 2)
  assert.equal(h.sessions[1].config.requestConfiguration.security.remoteValidation, 'skip')
  h.requests[3].completion.resolve(rcpResp(200, '{"ok":4}'))
  await p4
})

test('NativeRcpTransport：10 路并发 401 图片合并为单次 /api/v1/media/source 资源 Cookie 刷新', async () => {
  const h = transportHarness()
  const imgPromises = []
  for (let i = 0; i < 10; i++) {
    imgPromises.push(h.transport.fetchBinary(`https://mp.example.test/api/v1/system/img/1?id=${i}`, 'tok-1'))
  }
  assert.equal(h.requests.length, 10)
  for (let i = 0; i < 10; i++) {
    h.requests[i].completion.resolve(rcpResp(401, 'unauthorized'))
  }
  await flushTicks(12)

  // 10 路并发 401 必须严格合并为 1 次 /api/v1/media/source 请求
  const refreshReqs = h.requests.slice(10)
  assert.equal(refreshReqs.length, 1)
  assert.equal(refreshReqs[0].request.url, 'https://mp.example.test/api/v1/media/source')

  refreshReqs[0].completion.resolve(rcpResp(200, '[]', { 'set-cookie': 'MoviePilot=fresh-cookie; Path=/' }))
  await flushTicks(12)

  const retryReqs = h.requests.slice(11)
  assert.equal(retryReqs.length, 10)
  for (let i = 0; i < 10; i++) {
    assert.equal(retryReqs[i].request.headers.Cookie, 'MoviePilot=fresh-cookie')
    retryReqs[i].completion.resolve(rcpResp(200, new TextEncoder().encode(`img-${i}`).buffer))
  }
  const results = await Promise.all(imgPromises)
  assert.equal(results.filter(Boolean).length, 10)
})

test('NativeRcpTransport：外部图片主机连续 2 次网络失败触发 5 分钟直连熔断，短超时生效且切会话复位', async () => {
  const h = transportHarness()
  const url1 = 'https://image.tmdb.org/t/p/w500/a.jpg'
  const url2 = 'https://image.tmdb.org/t/p/w500/b.jpg'
  const url3 = 'https://image.tmdb.org/t/p/w500/c.jpg'

  const f1 = h.transport.fetchBinary(url1, 'tok-1', true)
  assert.equal(h.requests[0].request.configuration.transfer.timeout.connectMs, 5000)
  h.requests[0].completion.reject(new Error('ETIMEDOUT'))
  assert.equal(await f1, null)
  assert.equal(h.transport.isDirectImageHostBlocked(url3), false)

  const f2 = h.transport.fetchBinary(url2, 'tok-1', true)
  h.requests[1].completion.reject(new Error('ETIMEDOUT'))
  assert.equal(await f2, null)
  assert.equal(h.transport.isDirectImageHostBlocked(url3), true)
  // 同源主机绝不进入外部直连熔断
  assert.equal(h.transport.isDirectImageHostBlocked('https://mp.example.test/api/v1/system/img/1'), false)

  // 登出或切换令牌清空熔断表
  h.transport.setSessionToken('tok-2')
  assert.equal(h.transport.isDirectImageHostBlocked(url3), false)
})

test('MpRemoteImage：百分比尺寸卡片默认 640px 解码桶，启用持久化磁盘缓存且跳过 JPEG 帧数探测', async t => {
  const cacheBase = fs.mkdtempSync(path.join(os.tmpdir(), 'mp-img-cache-'))
  t.after(() => fs.rmSync(cacheBase, { recursive: true, force: true }))

  let networkCalls = []
  let frameCountCalls = 0
  let decodedSizes = []
  let blockedHost = false

  const repoMock = {
    baseUrl: 'https://mp.example.test',
    token: 'tok-1',
    ensureImageContextReady: async () => {},
    upgradeImageUrlForCurrentConfig: url => url,
    buildBackendProxyFallbackUrl: url => `https://mp.example.test/api/v1/system/img/1?imgurl=${encodeURIComponent(url)}`,
    transport: {
      isSameOriginUrl: url => url.startsWith('https://mp.example.test/'),
      isDirectImageHostBlocked: () => blockedHost,
      fetchBinary: async (url) => {
        networkCalls.push(url)
        return new Uint8Array([0xff, 0xd8, 0xff, 0xd9, 1, 2, 3, 4]).buffer
      },
    },
  }

  const fileIo = {
    OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
    accessSync: p => fs.existsSync(p),
    mkdirSync: (p, rec) => fs.mkdirSync(p, { recursive: Boolean(rec) }),
    statSync: p => { const s = fs.statSync(p); return { size: s.size, mtime: Math.floor(s.mtimeMs) } },
    openSync: (p, mode) => ({ fd: fs.openSync(p, mode === 0 ? 'r' : 'w') }),
    readSync: (fd, buf) => fs.readSync(fd, Buffer.from(buf), 0, buf.byteLength, 0),
    writeSync: (fd, buf) => fs.writeSync(fd, Buffer.from(buf)),
    closeSync: fd => fs.closeSync(fd),
    renameSync: (a, b) => fs.renameSync(a, b),
    unlinkSync: p => fs.unlinkSync(p),
    listFileSync: p => fs.readdirSync(p),
  }

  const image = {
    createImageSource: () => ({
      getImageInfo: async () => ({ size: { width: 2000, height: 3000 }, mimeType: 'image/jpeg' }),
      getFrameCount: async () => { frameCountCalls += 1; return 1 },
      createPixelMap: async ({ desiredSize }) => {
        decodedSizes.push(desiredSize)
        return { release() {} }
      },
      release() {},
    }),
  }

  const loadImageModule = () => {
    const exports = {}
    vm.runInNewContext(compileBeforeComponent('harmony/commons/core_rust_bridge/src/main/ets/components/MpRemoteImage.ets'), {
      exports, Uint8Array, ArrayBuffer, Map, Set, Math, Number, String, Object, Array, Promise,
      require(name) {
        if (name === '@kit.ImageKit') return { image }
        if (name === '@kit.CoreFileKit') return { fileIo }
        if (name === '@kit.ArkTS') return { util: { Base64Helper: class { decodeSync() { return new Uint8Array() } encodeToStringSync() { return '' } } } }
        if (name === '../api/MoviePilotRepository') return { MoviePilotRepository: { shared: () => repoMock } }
        throw new Error(`unexpected import: ${name}`)
      },
    })
    return exports
  }

  const mod1 = loadImageModule()
  // 1. 百分比卡片（'100%'）必须落入 640px 桶而非 1280px；小头像 240px；显式横幅 1280px
  assert.equal(mod1.resolveDesiredImageMaxPx('100%', '100%', 0), 640)
  assert.equal(mod1.resolveDesiredImageMaxPx('100%', 0, 0), 640)
  assert.equal(mod1.resolveDesiredImageMaxPx(64, 64, 0), 240)
  assert.equal(mod1.resolveDesiredImageMaxPx('100%', '100%', 1280), 1280)

  // 2. 首次加载落盘，JPEG 跳过 getFrameCount
  mod1.MpImageLoader.configureDiskCache(cacheBase)
  const posterUrl = 'https://image.tmdb.org/t/p/w780/poster.jpg'
  const res1 = await mod1.MpImageLoader.load(posterUrl, 640)
  assert.ok(res1)
  assert.equal(networkCalls.length, 1)
  assert.equal(frameCountCalls, 0, 'JPEG 图片不应调用 getFrameCount()')
  assert.ok(Math.max(decodedSizes[0].width, decodedSizes[0].height) <= 640)

  // 3. 模拟冷重启（全新 MpImageLoader 内存空，共享同一磁盘缓存目录）零网络命中磁盘缓存
  const mod2 = loadImageModule()
  mod2.MpImageLoader.configureDiskCache(cacheBase)
  const res2 = await mod2.MpImageLoader.load(posterUrl, 640)
  assert.ok(res2)
  assert.equal(networkCalls.length, 1, '冷重启后应直接命中磁盘缓存而非重复下载')

  // 4. clearCache 同时清空磁盘缓存文件
  mod2.MpImageLoader.clearCache()
  assert.equal(fs.readdirSync(path.join(cacheBase, 'mp_image_cache')).length, 0)

  // 5. 外部主机熔断时跳过直连，直接走后端代理
  blockedHost = true
  const blockedUrl = 'https://image.tmdb.org/t/p/w780/blocked.jpg'
  await mod2.MpImageLoader.load(blockedUrl, 640)
  assert.equal(networkCalls.at(-1), repoMock.buildBackendProxyFallbackUrl(blockedUrl))
})

test('HarmonyWidgetSyncService：零桌面卡片绑定时按需同步直接跳过全部网络请求，仅主体卡片时跳过插件同步', async () => {
  const values = new Map()
  const requests = []
  const pref = {
    getSync: (k, f) => values.get(k) ?? f,
    putSync: (k, v) => values.set(k, v),
    deleteSync: k => values.delete(k),
    get: async (k, f) => values.get(k) ?? f,
    flush: async () => {},
  }
  const repo = {
    baseUrl: 'https://mp.example.test',
    token: 'tok-1',
    userName: 'admin',
    nativePasskeySession: () => 1,
    get: async (segs) => {
      requests.push(segs.join('/'))
      if (segs.join('/') === 'dashboard/cpu') return { status: 200, body: '12' }
      return { status: 200, body: '[]' }
    },
    fetchDashboardStats: async () => {
      requests.push('fetchDashboardStats')
      return { storageTotalBytes: 100, storageUsedBytes: 20, movieCount: 5, tvCount: 3, musicCount: 0, memoryPercent: 30, downloadSpeed: 0, uploadSpeed: 0 }
    },
    fetchDownloads: async () => { requests.push('fetchDownloads'); return [] },
    fetchTransferHistory: async () => { requests.push('fetchTransferHistory'); return [] },
    fetchSubscriptions: async () => { requests.push('fetchSubscriptions'); return [] },
  }
  const exports = {}
  vm.runInNewContext(compileFile('harmony/entry/src/main/ets/widget/HarmonyWidgetSyncService.ets'), {
    exports, Date, Math, Object, Array, String, Number, Set, Map, JSON, Promise,
    require(name) {
      if (name === '@kit.AbilityKit') return {}
      if (name === '@kit.ArkData') return { preferences: { getPreferences: async () => pref, getPreferencesSync: () => pref } }
      if (name === '@kit.FormKit') return { formBindingData: { createFormBindingData: v => v }, formProvider: { updateForm: async () => {} } }
      if (name === '@moviepilot/core_rust_bridge') return {
        MoviePilotRepository: { shared: () => repo, isResourceSearchEnabled: () => true },
        NativeWidgetBackground: { disable: async () => {} },
        NativeWidgetReadGuard: { revoke() {}, activate() {}, allows: () => true, status: () => 'allowed' },
        formatByteSize: String, formatSpeed: String,
        nativeWidgetSampleTime: () => '12:00',
        nativeWidgetScopeForIdentity: async (u, n) => 'wscope-' + createHash('sha256').update(`${u}|${n}`).digest('hex'),
        nativeWidgetSessionEnvelope: (s, g) => ({ scope: s, generation: g, state: 'ready', generatedAt: Date.now(), expiresAt: Date.now() + 60000 }),
      }
      throw new Error(`unexpected import: ${name}`)
    },
  })
  const service = exports.HarmonyWidgetSyncService.shared()

  // 1. 无任何桌面卡片时，前台/启动触发（onlyIfActiveBindings=true）发出 0 个网络请求
  await service.syncAll({}, false)
  await service.syncAll({}, true, true)
  assert.deepEqual(requests, [])

  // 2. 仅放置主体卡片时，跳过 plugin/widgets/meta 及插件卡片拉取
  values.set('mp_active_form_bindings_v1', JSON.stringify({
    'main-1': { formName: 'MoviePilotWidget', dimension: '2*4', content: 'overview', showMediaNames: true, pluginIndex: 0, pluginKey: '' },
  }))
  await service.syncAll({}, true, true)
  assert.ok(requests.includes('fetchDashboardStats'))
  assert.equal(requests.includes('plugin/widgets/meta'), false)
})

test('MoviePilotRepository：并发水合、策略合并、媒体服务器缓存与并行循环、订阅 TTL 缓存、站点跳过图标风暴、定时任务去重', async () => {
  const calls = []
  const gates = new Map()
  const pureImports = new Set([
    './PluginSourceBinding', './SitePolicy', './SiteFormOptions', './SiteEditor',
    './DownloadTaskSettings', './UserFormOptions', './AgentConversationModel', './AgentConversationAdapter',
    './AgentConversationCallbacks', './AgentConversationController', './AgentHistoryProtocol',
    './AgentHistoryRecovery', './ResourceSearchStream', './HarmonyPermissions',
  ])
  const pureCache = new Map()
  const storage = new Map()
  const mocks = {
    '@kit.BasicServicesKit': basicServices,
    '@kit.ImageKit': {}, '@kit.CryptoArchitectureKit': {},
    '@kit.ArkTS': { util: {
      Base64Helper: class { decodeSync(v) { return Uint8Array.from(Buffer.from(v, 'base64')) } },
      TextDecoder: { create: () => ({ decodeToString: b => new TextDecoder().decode(b) }) },
    } },
    './NativePasskeyAuthenticator': { NativePasskeyAuthenticator: { errorMessage: () => 'failed' } },
    './NativePasskeyProtocol': { NativePasskeyProtocol: {} },
    '../bridge/RustCoreBridge': { RustCoreBridge: {
      normalizeServerAddress: v => v.replace(/\/+$/, ''),
      buildV3EndpointUrl: (base, segs, q) => {
        const qs = new URLSearchParams(q ?? {}).toString()
        return `${base}/api/v1/${segs.join('/')}${qs ? '?' + qs : ''}`
      },
      serverAddressContains: (base, url) => url.startsWith(base),
      detectCloudflareAccessChallenge: () => ({ isChallenge: false }),
      parsePermissionsJson: () => JSON.stringify({ discovery: true, search: true, subscribe: true, manage: true, admin: true, features: {} }),
    } },
    '../network/NativeRcpTransport': { NativeRcpTransport: class {
      setBaseUrl() {} setSessionToken() {} clearCookies() {} setAllowSelfSigned() {}
      isAllowSelfSigned() { return false } hasCookie() { return true } isSameOriginUrl() { return true }
      async execute(url) {
        calls.push(url)
        if (gates.has(url)) { return await gates.get(url).promise }
        if (url.includes('/user/current')) return { status: 200, body: '{"id":1,"name":"admin","is_superuser":true,"is_active":true}' }
        if (url.includes('/media/source')) return { status: 200, body: JSON.stringify([{ media_source: 'themoviedb', name: 'TMDB', media_types: ['电影', '电视剧'] }]) }
        if (url.includes('/system/global/user')) return { status: 200, body: JSON.stringify({ success: true, data: { AI_AGENT_ENABLE: true, APP_RESOURCE_SEARCH_ENABLE: true } }) }
        if (url.includes('/system/global')) return { status: 200, body: JSON.stringify({ success: true, data: { GLOBAL_IMAGE_CACHE: true } }) }
        if (url.includes('/mediaserver/clients')) return { status: 200, body: JSON.stringify([{ name: 'EmbyA', type: 'emby' }, { name: 'JellyfinB', type: 'jellyfin' }]) }
        if (url.includes('/mediaserver/account-bindings')) return { status: 200, body: JSON.stringify([{ server: 'JellyfinB', bound: true }]) }
        if (url.includes('/mediaserver/playing')) return { status: 200, body: JSON.stringify([{ id: url.includes('JellyfinB') ? 'jf-1' : 'em-1', title: 'Item' }]) }
        if (url.includes('/subscribe/calendar')) return { status: 200, body: JSON.stringify({ total: 1, items: [{ date: '2026-03-08', subscribe: { id: 7, name: 'Demo', type: '电视剧' }, episodes: [{ episode_number: 1, name: 'EP1' }] }] }) }
        if (url.includes('/subscribe')) return { status: 200, body: JSON.stringify([{ id: 7, name: 'Demo', type: '电视剧', media_source: 'themoviedb', media_id: '100' }]) }
        if (url.includes('/site/icon/')) return { status: 200, body: JSON.stringify({ icon: 'data:image/png;base64,AA==' }) }
        if (url.includes('/site/userdata/latest')) return { status: 200, body: '[]' }
        if (url.includes('/site')) return { status: 200, body: JSON.stringify([{ id: 1, name: 'Site1', domain: 's1.test', is_active: true }, { id: 2, name: 'Site2', domain: 's2.test', is_active: true }]) }
        if (url.includes('/dashboard/schedule')) return { status: 200, body: JSON.stringify({ success: true, data: [{ id: 'sync', name: 'Sync', provider: '[系统]', status: '等待', next_run: '9秒' }] }) }
        if (url.includes('/dashboard/transfer')) return { status: 200, body: '[]' }
        if (url.includes('/dashboard/memory')) return { status: 200, body: '[100, 20]' }
        return { status: 200, body: '{}' }
      }
    } },
    '../security/NativeHuksStore': { NativeHuksStore: { shared: () => ({ loadString: async () => '', saveString: async () => {}, invalidateAuthWrites() {} }) } },
    './CloudflareAccessOAuthManager': { CloudflareAccessOAuthManager: { shared: () => ({ hydrateOrigin: async () => {}, refreshIfNeeded: async () => {} }) } },
    './PasskeyAuthManager': { PasskeyAuthManager: { shared: () => ({}) } },
    './HarmonyPlaybackProgressReporter': { HarmonyPlaybackProgressReporter: { shared: () => ({ flushLocalProgress: async () => {} }) } },
    './HarmonyPlaybackRouteResolver': { HarmonyPlaybackRouteResolver: { shared: () => ({}) } },
    './SubscribeAirSchedule': {},
  }
  const loadApi = (rel) => {
    const exp = {}
    vm.runInNewContext(compileFile(`harmony/commons/core_rust_bridge/src/main/ets/api/${rel}`), {
      exports: exp, Uint8Array, Map, Set, Date, Math, Object, Array, String, Number, JSON, Promise,
      AppStorage: { get: k => storage.get(k), setOrCreate: (k, v) => storage.set(k, v) },
      require(name) {
        if (name in mocks) return mocks[name]
        if (pureImports.has(name)) {
          if (!pureCache.has(name)) pureCache.set(name, loadApi(`${name.slice(2)}.ets`))
          return pureCache.get(name)
        }
        throw new Error(`unexpected import: ${name}`)
      },
    })
    return exp
  }
  const { MoviePilotRepository } = loadApi('MoviePilotRepository.ets')
  const repo = new MoviePilotRepository()
  repo.configure('https://mp.example.test', 'tok-1', 'admin', true)

  // 1. hydrateSession 并行发起 4 路请求，并缓存 /media/source 供 fetchMediaSearchSources 复用
  calls.length = 0
  await repo.hydrateSession()
  assert.equal(calls.filter(u => u.includes('/user/current')).length, 1)
  assert.equal(calls.filter(u => u.includes('/media/source')).length, 1)
  assert.equal(calls.filter(u => u.includes('/system/global/user')).length, 1)
  const sources = await repo.fetchMediaSearchSources()
  assert.equal(sources.length, 1)
  assert.equal(calls.filter(u => u.includes('/media/source')).length, 1, '应直接复用 hydrateSession 缓存的数据源')

  // 2. fetchGlobalAgentPolicy(30_000) 命中 30s TTL，零重复请求
  await Promise.all([repo.fetchGlobalAgentPolicy(30_000), repo.fetchGlobalAgentPolicy(30_000)])
  assert.equal(calls.filter(u => u.includes('/system/global/user')).length, 1)

  // 3. orderedMediaServers 并发查询 clients + bindings、30s 缓存、且并行循环保留绑定服务器优先顺序
  calls.length = 0
  const [o1, o2] = await Promise.all([repo.orderedMediaServers(), repo.orderedMediaServers()])
  assert.deepEqual(Array.from(o1), ['JellyfinB', 'EmbyA'])
  assert.deepEqual(Array.from(o2), ['JellyfinB', 'EmbyA'])
  assert.equal(calls.filter(u => u.includes('/mediaserver/clients')).length, 1)
  assert.equal(calls.filter(u => u.includes('/mediaserver/account-bindings')).length, 1)
  const cw = await repo.fetchContinueWatching()
  assert.deepEqual(Array.from(cw, x => x.id), ['jf-1', 'em-1'])
  assert.equal(calls.filter(u => u.includes('/mediaserver/clients')).length, 1, 'orderedMediaServers 应复用 30s 缓存')

  // 4. cachedSubscriptions TTL 生效：fetchSubscribeCalendar 复用缓存不再重复请求 /subscribe/
  calls.length = 0
  const subs = await repo.fetchSubscriptions()
  assert.equal(subs.length, 1)
  assert.equal(calls.filter(u => u.endsWith('/subscribe')).length, 1)
  await repo.fetchSubscribeCalendar('2026-03-08', '2026-03-15')
  assert.equal(calls.filter(u => u.endsWith('/subscribe')).length, 1, '日历应复用 30s 内的订阅列表缓存')
  repo.invalidateSubscriptionsCache()
  await repo.fetchSubscriptions()
  assert.equal(calls.filter(u => u.endsWith('/subscribe')).length, 2, '失效后应重新拉取订阅列表')

  // 5. fetchSites 计数模式仅 1 路请求，默认跳过 24 路图标爆发；fetchSiteIcon 并发去重
  calls.length = 0
  const slimSites = await repo.fetchSites(false, undefined, false, false)
  assert.equal(slimSites.length, 2)
  assert.equal(calls.length, 1)
  assert.equal(calls.some(u => u.includes('/site/userdata/latest')), false)
  assert.equal(calls.some(u => u.includes('/site/icon/')), false)
  calls.length = 0
  const [i1, i2] = await Promise.all([repo.fetchSiteIcon(1), repo.fetchSiteIcon(1)])
  assert.equal(i1, 'data:image/png;base64,AA==')
  assert.equal(i2, 'data:image/png;base64,AA==')
  assert.equal(calls.filter(u => u.includes('/site/icon/1')).length, 1)

  // 6. fetchDashboardStats + fetchSchedulers 并发合并为单次 /dashboard/schedule，并正确解包 { success, data }
  calls.length = 0
  const [, dashSchedulers] = await Promise.all([repo.fetchDashboardStats(false), repo.fetchSchedulers()])
  assert.equal(calls.filter(u => u.includes('/dashboard/schedule')).length, 1)
  assert.equal(dashSchedulers.length, 1)
  assert.equal(dashSchedulers[0].id, 'sync')
})

test('TvIndex 懒加载非默认标签页、独立片库/发现拆分 & Index 高频列表子页保活接线校验', () => {
  const tvSrc = fs.readFileSync(path.join(root, 'harmony/tv_entry/src/main/ets/pages/TvIndex.ets'), 'utf8')
  const loadStart = tvSrc.indexOf('private async loadAllContent()')
  const loadEnd = tvSrc.indexOf('private async ensureLibrariesCatalogLoaded()', loadStart)
  assert.ok(loadStart > 0 && loadEnd > loadStart, '应找到 TV loadAllContent 与懒加载拆分方法')
  const homeLoader = tvSrc.slice(loadStart, loadEnd)
  assert.match(tvSrc, /navTabs:\s*string\[\]\s*=\s*\['library',\s*'discover',\s*'subscribe',\s*'calendar',\s*'music'\]/)
  assert.match(tvSrc, /activeTab:\s*string\s*=\s*'library'/)
  assert.match(homeLoader, /repo\.orderedMediaServers\(\)/)
  assert.match(homeLoader, /fetchContinueWatching\(ordered\)/)
  assert.match(homeLoader, /fetchMediaServerLatest\(ordered\)/)
  assert.equal(homeLoader.includes('fetchSubscribeCalendar'), false, '片库首屏加载不应阻塞在隐藏的日历页')
  assert.match(tvSrc, /private async ensureDiscoverTabLoaded\(\)/)
  assert.match(tvSrc, /private switchTab\(tab: string\): void/)
  assert.match(tvSrc, /MpImageLoader\.clearCache\(\)/)

  const indexSrc = fs.readFileSync(path.join(root, 'harmony/entry/src/main/ets/pages/Index.ets'), 'utf8')
  for (const route of ['media_library', 'explore', 'calendar', 'plugins']) {
    assert.match(indexSrc, new RegExp(`shouldKeepRetainedRouteMounted\\('${route}'\\)`))
  }
})
