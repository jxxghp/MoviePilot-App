/** 验证鸿蒙站点资源流式搜索归约器、资源 Cookie GET SSE 传输、仓库自动续签/回退与页面接线。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compilerPath = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk',
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
    path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
  ]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compilerPath)

function read(relative) {
  return fs.readFileSync(path.join(root, relative), 'utf8')
}

function compile(relative) {
  const source = read(relative)
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0, `${relative} 应无 TypeScript 诊断错误`)
  return result.outputText
}

const compiledStream = compile('harmony/commons/core_rust_bridge/src/main/ets/api/ResourceSearchStream.ets')
const compiledParser = compile('harmony/commons/core_rust_bridge/src/main/ets/network/NativeSseParser.ets')
const compiledTransport = compile('harmony/commons/core_rust_bridge/src/main/ets/network/NativeRcpTransport.ets')
const compiledRepo = compile('harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets')
const compiledPermissions = compile('harmony/commons/core_rust_bridge/src/main/ets/api/HarmonyPermissions.ets')

function loadStreamModule() {
  const exports = {}
  vm.runInNewContext(compiledStream, { exports, JSON, Object, Array, String, Number, Math, Set, Error })
  return exports
}

function deferred() {
  let resolve, reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

function createTransportHarness(baseUrl = 'https://mp.example.test/sub', token = 'jwt-main-token') {
  const clients = []
  const parserExports = {}
  vm.runInNewContext(compiledParser, { exports: parserExports })
  const exports = {}
  const http = {
    RequestMethod: { GET: 'GET', POST: 'POST' },
    createHttp() {
      const completion = deferred()
      const listeners = new Map()
      const client = {
        completion, listeners, destroys: 0,
        requestInStream(url, options) { this.url = url; this.options = options; return completion.promise },
        on(event, listener) { listeners.set(event, listener) },
        off(event) { listeners.delete(event) },
        emit(event, value) { listeners.get(event)?.(value) },
        destroy() { this.destroys++ },
      }
      clients.push(client)
      return client
    },
  }
  const util = {
    TextDecoder: {
      create: () => {
        const decoder = new TextDecoder()
        return { decodeToString: (bytes, options) => decoder.decode(bytes, options) }
      },
    },
  }
  const rust = {
    serverAddressContains: (base, url) => url === base || url.startsWith(`${base}/`),
    mergeCfAccessCookie: (cookie, value) => `${cookie ? `${cookie}; ` : ''}CF_Authorization=${value}`,
    classifyAuthStatus: (status, body) => status === 401 || (status === 403 && body.includes('token expired'))
      ? 'logout' : 'forbidden',
  }
  vm.runInNewContext(compiledTransport, {
    exports, Uint8Array, ArrayBuffer, Object, Array, String, Number, Math, Map, Set, Error, Promise,
    require(name) {
      if (name === '@kit.RemoteCommunicationKit') return { rcp: {} }
      if (name === '@kit.NetworkKit') return { http }
      if (name === '@kit.CoreFileKit') return { fileIo: {} }
      if (name === '@kit.ArkTS') return { util }
      if (name === '../bridge/RustCoreBridge') return { RustCoreBridge: rust }
      if (name === './NativeSseParser') return parserExports
      throw new Error(`Unexpected import: ${name}`)
    },
  })
  const transport = new exports.NativeRcpTransport()
  transport.setBaseUrl(baseUrl)
  transport.setSessionToken(token)
  return { transport, clients }
}

function createRepoHarness(options = {}) {
  const storage = new Map()
  const AppStorage = {
    get: key => storage.get(key),
    setOrCreate: (key, value) => { storage.set(key, value) },
  }
  const permissionContract = {}
  vm.runInNewContext(compiledPermissions, { exports: permissionContract, JSON, Object, Array, String })
  const streamModule = loadStreamModule()
  const rust = {
    normalizeServerAddress: raw => String(raw ?? '').trim().replace(/\/+$/, ''),
    buildV3EndpointUrl: (base, parts, query) => {
      const qs = query ? Object.entries(query).map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`).join('&') : ''
      return `${base}/api/v1/${parts.join('/')}${qs ? `?${qs}` : ''}`
    },
    evaluatePermissionsJson: () => JSON.stringify({ discovery: true, search: true, subscribe: true, manage: true, admin: true, features: {} }),
  }
  const huks = {
    shared: () => ({
      invalidateAuthWrites() {},
      loadString: async () => '',
      saveString: async () => {},
      saveWidgetSnapshot: async () => {},
    }),
  }
  const cfAccess = {
    shared: () => ({
      hydrateOrigin: async () => {},
      getAccessTokenForUrl: () => '',
    }),
  }

  let cookieValue = options.initialCookie ?? ''
  const sseCalls = []
  const getCalls = []

  class StubTransport {
    setBaseUrl() {}
    setSessionToken() {}
    setAllowSelfSigned() {}
    clearCookies() { cookieValue = '' }
    hasCookie(name) { return name === 'MoviePilot' && cookieValue.length > 0 }
    async execute() { return { status: 200, body: '{}' } }
    startResourceSseGet(url, token, extraHeaders, onEvent) {
      sseCalls.push({ url, token, cookie: cookieValue })
      return options.onStartResourceSseGet(url, token, extraHeaders, onEvent, () => cookieValue)
    }
  }

  const exports = {}
  vm.runInNewContext(compiledRepo, {
    exports, AppStorage, Date, JSON, Object, Array, String, Number, Math, Map, Set, Error, Promise,
    require(moduleName) {
      if (moduleName.endsWith('/RustCoreBridge')) return { RustCoreBridge: rust }
      if (moduleName.endsWith('/HarmonyPermissions')) return permissionContract
      if (moduleName.endsWith('/NativeRcpTransport')) return { NativeRcpTransport: StubTransport }
      if (moduleName.endsWith('/NativeHuksStore')) return { NativeHuksStore: huks }
      if (moduleName.endsWith('/CloudflareAccessOAuthManager')) return { CloudflareAccessOAuthManager: cfAccess }
      if (moduleName.endsWith('/ResourceSearchStream')) return streamModule
      return {}
    },
  })

  const repo = new exports.MoviePilotRepository()
  repo.configure('https://mp.example.test', 'jwt-token', 'tester', true)
  repo.get = async (segments, query = {}) => {
    getCalls.push({ segments, query })
    if (segments.join('/') === 'media/source') {
      cookieValue = options.onRefreshCookie ? options.onRefreshCookie() : 'res-cookie-refreshed'
      return { status: 200, body: '{"success":true,"data":[]}' }
    }
    if (options.onGet) {
      return options.onGet(segments, query)
    }
    return { status: 404, body: '{}' }
  }

  return { repo, streamModule, sseCalls, getCalls, setCookie: v => { cookieValue = v } }
}

test('ResourceSearchStreamReducer：增量去重、replace_batch 原子替换、过滤空结果提示与错误校验', () => {
  const { ResourceSearchStreamReducer, ResourceSearchStreamError } = loadStreamModule()
  const reducer = new ResourceSearchStreamReducer(
    rec => ({ id: String(rec.id ?? ''), title: String(rec.title ?? '') }),
    item => item.id,
  )

  const s1 = reducer.applyFrameJson(JSON.stringify({
    type: 'append', stage: 'searching', value: 30, text_i18n: '正在搜索 站点A (1/3)',
    total_items: 2, items: [{ id: '1', title: 'Movie 4K' }, { id: '2', title: 'Movie 1080p' }],
  }))
  assert.deepEqual(Array.from(s1.items, i => i.id), ['1', '2'])
  assert.equal(s1.progressText, '正在搜索 站点A (1/3)')
  assert.equal(s1.progressValue, 30)
  assert.equal(s1.isCompleted, false)

  const s2 = reducer.applyFrameJson(JSON.stringify({
    type: 'append', stage: 'searching', value: 70, text: '正在搜索 站点B',
    items: [{ id: '2', title: 'Movie 1080p' }, { id: '3', title: 'Movie Remux' }],
  }))
  assert.deepEqual(Array.from(s2.items, i => i.id), ['1', '2', '3'])

  const hb = reducer.applyFrameJson('{"type":"heartbeat"}')
  assert.deepEqual(Array.from(hb.items, i => i.id), ['1', '2', '3'])

  // replace_batch 未收齐前保留预览，收齐后原子替换
  const b0 = reducer.applyFrameJson(JSON.stringify({
    type: 'replace', stage: 'filtered', value: 100, replace_batch: true,
    batch_index: 0, batch_count: 2, total_items: 2, items: [{ id: '3', title: 'Movie Remux' }],
  }))
  assert.deepEqual(Array.from(b0.items, i => i.id), ['1', '2', '3'])
  assert.equal(b0.finalResultApplied, false)

  const b1 = reducer.applyFrameJson(JSON.stringify({
    type: 'append', stage: 'filtered', value: 100, replace_batch: true,
    batch_index: 1, batch_count: 2, total_items: 2, items: [{ id: '1', title: 'Movie 4K' }],
  }))
  assert.deepEqual(Array.from(b1.items, i => i.id), ['3', '1'])
  assert.equal(b1.finalResultApplied, true)

  const done = reducer.applyFrameJson(JSON.stringify({ type: 'done', stage: 'done', total_items: 2 }))
  assert.equal(done.isCompleted, true)
  assert.deepEqual(Array.from(done.items, i => i.id), ['3', '1'])
  assert.equal(reducer.finish().items.length, 2)

  // 候选全部被过滤淘汰时的空结果说明
  const filteredReducer = new ResourceSearchStreamReducer(rec => ({ id: String(rec.id) }), i => i.id)
  filteredReducer.applyFrameJson(JSON.stringify({ type: 'progress', stage: 'filtering', candidate_items: 12 }))
  const emptyDone = filteredReducer.applyFrameJson(JSON.stringify({ type: 'done', items: [], total_items: 0, candidate_items: 12 }))
  assert.equal(emptyDone.filteredEmptyMessage, '已搜索到 12 个候选资源，但均未命中当前过滤规则')

  // 乱序 replace_batch 与未收齐 done 断流必须报错
  const broken = new ResourceSearchStreamReducer(rec => ({ id: String(rec.id) }), i => i.id)
  assert.throws(
    () => broken.applyFrameJson(JSON.stringify({
      type: 'append', replace_batch: true, batch_index: 1, batch_count: 2, total_items: 2, items: [{ id: '1' }],
    })),
    err => err instanceof ResourceSearchStreamError && err.code === 'INVALID_REPLACE_BATCH',
  )
  const incomplete = new ResourceSearchStreamReducer(rec => ({ id: String(rec.id) }), i => i.id)
  incomplete.applyFrameJson(JSON.stringify({ type: 'append', items: [{ id: '1' }] }))
  assert.throws(
    () => incomplete.finish(),
    err => err instanceof ResourceSearchStreamError && err.code === 'INCOMPLETE_STREAM',
  )
})

test('NativeRcpTransport.startResourceSseGet：仅同源带资源 Cookie、不带 Bearer、401 不触发主会话登出', async () => {
  const { transport, clients } = createTransportHarness()
  let authExpiredCalls = 0
  transport.onAuthExpired = () => { authExpiredCalls += 1 }
  // 通过同源响应头写入资源 Cookie（不直接操作私有字段）
  const seedClientReq = transport.startResourceSseGet(
    'https://mp.example.test/sub/api/v1/search/title/stream?keyword=seed',
    'jwt-main-token',
    {},
    () => {},
  )
  const c0 = clients[0]
  assert.equal(c0.options.header['Authorization'], undefined, '资源流端点不得携带主 Bearer Token')
  assert.equal(c0.options.header['Accept'], 'text/event-stream')
  c0.emit('headersReceive', {
    'content-type': 'text/event-stream; charset=utf-8',
    'set-cookie': 'MoviePilot=res-jwt-1; Path=/; HttpOnly',
  })
  c0.completion.resolve(401)
  await assert.rejects(seedClientReq.completion, /SSE_RESOURCE_UNAUTHORIZED/)
  assert.equal(authExpiredCalls, 0, '资源 Cookie 401 绝不能触发主会话登出')

  // 第二次请求应自动携带刚捕获的同源资源 Cookie 并实时交付分块 UTF-8 帧
  const frames = []
  const req2 = transport.startResourceSseGet(
    'https://mp.example.test/sub/api/v1/search/title/stream?keyword=Dune',
    'jwt-main-token',
    {},
    ev => frames.push(ev),
  )
  const c1 = clients[1]
  assert.equal(c1.options.header['Cookie'], 'MoviePilot=res-jwt-1')
  assert.equal(c1.options.header['Authorization'], undefined)
  c1.emit('headersReceive', { 'content-type': 'text/event-stream; charset=utf-8' })
  const encoder = new TextEncoder()
  c1.emit('dataReceive', encoder.encode('data: {"type":"append","text":"正在搜索 中文站点","items":[]}\n\n').buffer)
  assert.equal(frames.length, 1, '首帧应在连接关闭前实时送达')
  c1.emit('dataReceive', encoder.encode('data: {"type":"done","total_items":0}\n\n').buffer)
  c1.completion.resolve(200)
  const code = await req2.completion
  assert.equal(code, 200)
  assert.equal(frames.length, 2)

  // 跨源 URL 不得携带 Cookie 或认证头
  const crossReq = transport.startResourceSseGet('https://evil.example/stream', 'jwt-main-token', {}, () => {})
  const c2 = clients[2]
  assert.equal(c2.options.header['Cookie'], undefined)
  assert.equal(c2.options.header['Authorization'], undefined)
  crossReq.cancel()
  await assert.rejects(crossReq.completion, /SSE_CANCELLED/)
})

test('MoviePilotRepository.streamSearchSiteResources：实时推送进度、401 单次续签重试、不可用自动回退与业务错误终止', async () => {
  // 1) 401 续签重试 + 边搜边推送
  let cookieGen = 0
  let streamAttempt = 0
  const h1 = createRepoHarness({
    initialCookie: '',
    onRefreshCookie: () => `res-cookie-${++cookieGen}`,
    onStartResourceSseGet(_url, _token, _headers, onEvent) {
      streamAttempt += 1
      if (streamAttempt === 1) {
        return { completion: Promise.reject(new Error('SSE_RESOURCE_UNAUTHORIZED')), cancel() {} }
      }
      const completion = (async () => {
        onEvent({ event: 'message', data: JSON.stringify({
          type: 'append', stage: 'searching', value: 45, text: '正在搜索 站点A', total_items: 1,
          items: [{ torrent_info: { id: 'a1', title: 'Dune 4K', site_name: '站点A', site: 1, enclosure: 'magnet:?a1' } }],
        }) })
        onEvent({ event: 'message', data: JSON.stringify({
          type: 'append', stage: 'searching', value: 85, text: '正在搜索 站点B', total_items: 2,
          items: [{ torrent_info: { id: 'a2', title: 'Dune 1080p', site_name: '站点B', site: 2, enclosure: 'magnet:?a2' } }],
        }) })
        onEvent({ event: 'message', data: JSON.stringify({ type: 'done', stage: 'done', total_items: 2 }) })
        return 200
      })()
      return { completion, cancel() {} }
    },
  })

  const snapshots = []
  const items = await h1.repo.streamSearchSiteResources('Dune', [1, 2], snap => snapshots.push(snap))
  assert.deepEqual(Array.from(items, i => i.title), ['Dune 4K', 'Dune 1080p'])
  assert.equal(h1.sseCalls.length, 2)
  assert.equal(h1.sseCalls[0].cookie, 'res-cookie-1')
  assert.equal(h1.sseCalls[1].cookie, 'res-cookie-2')
  assert.ok(snapshots.some(s => !s.isCompleted && s.items.length === 1), '应在 done 之前实时发射增量结果')

  // 2) 流式端点 404 时自动回退普通 GET /api/v1/search/title
  const h2 = createRepoHarness({
    initialCookie: 'res-cookie-ok',
    onStartResourceSseGet() {
      return { completion: Promise.reject(new Error('SSE_HTTP_404')), cancel() {} }
    },
    onGet(segments) {
      assert.equal(segments.join('/'), 'search/title')
      return {
        status: 200,
        body: JSON.stringify({
          success: true,
          data: [{ torrent_info: { id: 'fb1', title: 'Fallback Torrent', site_name: '站点C', enclosure: 'magnet:?fb1' } }],
        }),
      }
    },
  })
  const fallbackItems = await h2.repo.streamSearchSiteResources('Fallback')
  assert.deepEqual(Array.from(fallbackItems, i => i.title), ['Fallback Torrent'])
  assert.equal(h2.getCalls.filter(c => c.segments.join('/') === 'search/title').length, 1)

  // 3) 业务错误事件直接抛出 ResourceSearchBusinessError，不得回退普通接口
  const h3 = createRepoHarness({
    initialCookie: 'res-cookie-ok',
    onStartResourceSseGet(_url, _token, _headers, onEvent) {
      let cancelled = false
      const d = deferred()
      queueMicrotask(() => {
        onEvent({ event: 'message', data: JSON.stringify({ type: 'error', message_i18n: '未找到相关媒体信息' }) })
        if (!cancelled) d.resolve(200)
      })
      return {
        completion: d.promise,
        cancel() {
          cancelled = true
          d.reject(new Error('SSE_CANCELLED'))
        },
      }
    },
    onGet() {
      throw new Error('业务错误绝不应触发普通搜索回退')
    },
  })
  await assert.rejects(
    h3.repo.streamSearchSiteResources('Missing'),
    err => err instanceof h3.streamModule.ResourceSearchBusinessError && err.message === '未找到相关媒体信息',
  )

  // 4) 主动取消流式搜索不触发回退
  let cancelFn = null
  const h4 = createRepoHarness({
    initialCookie: 'res-cookie-ok',
    onStartResourceSseGet() {
      const d = deferred()
      return {
        completion: d.promise,
        cancel() { d.reject(new Error('SSE_CANCELLED')) },
      }
    },
    onGet() {
      throw new Error('用户取消绝不应触发普通搜索回退')
    },
  })
  const pending = h4.repo.streamSearchSiteResources('CancelMe', [], undefined, cancel => { cancelFn = cancel })
  await new Promise(resolve => setImmediate(resolve))
  assert.ok(cancelFn, '应注册取消回调')
  cancelFn()
  await assert.rejects(pending, /SSE_CANCELLED/)
})

test('HarmonyResourceSearchPage 源码接线：接入流式搜索、离页取消与边搜边显列表门控', () => {
  const page = read('harmony/features/download/src/main/ets/DownloadPages.ets')
  assert.ok(page.includes('repo.streamSearchSiteResources('), '资源页应优先调用流式搜索接口')
  assert.ok(page.includes('this.cancelActiveStream()'), '离页与重新搜索前应主动取消旧 SSE 流')
  assert.ok(page.includes('this.loading && this.streamingSearch'), '流式搜索期间应渲染实时进度卡片')
  assert.ok(page.includes('if (this.loading && this.resources.length === 0)'), '到达首批结果后应立即渲染网格而非遮挡全屏骨架')
})
