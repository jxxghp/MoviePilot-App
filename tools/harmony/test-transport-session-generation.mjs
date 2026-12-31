/** 使用实际 Transport 与受控系统 HTTP 事件回归会话代次；不替代设备 HTTP 栈验收。 */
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
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'ets/build-tools/ets-loader/node_modules/typescript',
].map(relative => path.join(sdk, relative))).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)
const source = fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/network/NativeRcpTransport.ets'), 'utf8')
const parserSource = fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/network/NativeSseParser.ets'), 'utf8')
const compiledParser = ts.transpileModule(parserSource, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(compiledParser.diagnostics?.length ?? 0, 0)
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)
const instance = 'https://instance.example/moviepilot'
const other = 'https://other.example/moviepilot'
const oldToken = 'synthetic-old-session'
const nextToken = 'synthetic-next-session'

/** 为单个请求暴露可释放 Promise，避免依赖时间延迟碰运气。 */
function deferred() {
  let resolve
  let reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

/** 将合成错误或 SSE 文本编码为系统回调的 ArrayBuffer。 */
function bytes(text) { return new TextEncoder().encode(text).buffer }

/** 仅替换系统 HTTP、文件和 Rust 边界 ABI，产品内的请求及副作用逻辑保持原样。 */
function harness() {
  const clients = []
  const writes = []
  const removed = []
  const exports = {}
  const parserExports = {}
  vm.runInNewContext(compiledParser.outputText, { exports: parserExports })
  const rust = {
    serverAddressContains: (base, url) => Boolean(base) && (url === base || url.startsWith(`${base}/`)),
    buildV3EndpointUrl: (base, segments) => `${base}/api/v1/${segments.join('/')}`,
    mergeCfAccessCookie: cookie => cookie,
    classifyAuthStatus: (status, body) => {
      const lower = body.toLowerCase()
      return status === 401 || status === 403 && (lower.includes('could not validate credentials') ||
        lower.includes('token') && lower.includes('expired') || lower.includes('invalid token')) ? 'logout' : 'forbidden'
    },
  }
  const http = {
    RequestMethod: { GET: 'GET', POST: 'POST', PUT: 'PUT', DELETE: 'DELETE' },
    HttpDataType: { STRING: 'string', ARRAY_BUFFER: 'buffer' },
    createHttp: () => {
      const completion = deferred()
      const listeners = new Map()
      const client = {
        completion, listeners, destroyed: false,
        request(url, options) { this.url = url; this.options = options; return completion.promise },
        requestInStream(url, options) { this.url = url; this.options = options; return completion.promise },
        on(event, listener) { listeners.set(event, listener) },
        off(event) { listeners.delete(event) },
        emit(event, payload) { listeners.get(event)?.(payload) },
        destroy() { this.destroyed = true },
      }
      clients.push(client)
      return client
    },
  }
  const util = {
    TextDecoder: { create: () => {
      const decoder = new TextDecoder()
      return { decodeToString: (data, options) => decoder.decode(data, options) }
    } },
    TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value) } },
  }
  const fileIo = {
    OpenMode: { CREATE: 1, TRUNC: 2, READ_WRITE: 4 },
    openSync: dest => ({ fd: dest }), closeSync() {},
    writeSync: (fd, buffer) => { writes.push({ fd, data: Array.from(new Uint8Array(buffer)) }) },
    unlinkSync: dest => removed.push(dest),
  }
  const sessions = []
  vm.runInNewContext(compiled.outputText, {
    exports, Uint8Array, ArrayBuffer,
    require: name => {
      if (name === '@kit.RemoteCommunicationKit') return { rcp: {
        /** 保留系统收到的 RCP 请求参数供断言。 */
        Request: class {
          /** 请求构造后仍可设置超时和重定向策略。 */
          constructor(url, method, headers, content) { Object.assign(this, { url, method, headers, content }) }
        },
        /** 模拟可复用的持久化 RCP 会话，记录每次 fetch 的独立完成时机与会话关闭状态。 */
        createSession(config) {
          const issued = []
          const session = {
            config,
            closed: false,
            fetch(request) {
              const completion = deferred()
              const entry = {
                url: request.url,
                options: {
                  ...request,
                  header: request.headers ?? {},
                  readTimeout: request.configuration?.transfer?.timeout?.transferMs,
                },
                completion,
                destroyed: false,
              }
              issued.push(entry)
              clients.push(entry)
              return completion.promise
            },
            close() {
              this.closed = true
              for (const entry of issued) { entry.destroyed = true }
            },
          }
          sessions.push(session)
          return session
        },
      } }
      if (name === '@kit.NetworkKit') return { http }
      if (name === '@kit.CoreFileKit') return { fileIo }
      if (name === '@kit.ArkTS') return { util }
      if (name === '../bridge/RustCoreBridge') return { RustCoreBridge: rust }
      if (name === './NativeSseParser') return parserExports
      throw new Error(`unexpected import: ${name}`)
    },
  })
  const transport = new exports.NativeRcpTransport()
  transport.setBaseUrl(instance)
  transport.setSessionToken(oldToken)
  let expired = 0
  transport.onAuthExpired = () => { expired++ }
  return { transport, clients, sessions, writes, removed, expired: () => expired }
}

/** 构造无真实凭据的服务响应，同时兼容 RCP 与 NetworkKit 响应形态。 */
function response(status = 200, result = '{}', cookie = '') {
  const hdr = cookie ? { 'set-cookie': cookie } : {}
  return {
    responseCode: status,
    statusCode: status,
    result,
    body: result instanceof ArrayBuffer ? result : undefined,
    header: hdr,
    headers: hdr,
    cookies: '',
    toString: () => typeof result === 'string' ? result : '',
  }
}

/** 推进已释放的异步回调链，不使用实际等待。 */
async function flush() { for (let i = 0; i < 5; i++) await Promise.resolve() }

test('Managed OAuth 登录和资源请求仅使用专用头，保留 Cookie 且不向外源发送网关令牌', async () => {
  const h = harness()
  const cfToken = 'oauth:synthetic-access-token'
  h.transport.cfAccessTokenProvider = () => cfToken
  let pending = h.transport.execute(`${instance}/api/v1/login/access-token`, 'POST', '', 'synthetic-body')
  assert.equal(h.clients[0].options.header['cf-access-token'], cfToken)
  assert.equal(h.clients[0].options.header.Cookie, undefined)
  assert.equal(h.clients[0].options.header.Authorization, undefined)
  h.clients[0].completion.resolve(response(200, '{}', 'resource_token=synthetic-resource; Path=/'))
  await pending
  pending = h.transport.execute(`${instance}/api/v1/user/current`, 'GET', oldToken)
  assert.equal(h.clients[1].options.header.Authorization, `Bearer ${oldToken}`)
  assert.equal(h.clients[1].options.header['cf-access-token'], cfToken)
  assert.equal(h.clients[1].options.header.Cookie, 'resource_token=synthetic-resource')
  assert.equal(h.transport.getCookieHeaderForUrl(`${instance}/api/v1/user/current`), 'resource_token=synthetic-resource')
  h.clients[1].completion.resolve(response())
  await pending
  pending = h.transport.execute('https://external.example/image', 'GET', oldToken)
  assert.equal(h.clients[2].options.header['cf-access-token'], undefined)
  assert.equal(h.clients[2].options.header.Cookie, undefined)
  assert.equal(h.transport.getCookieHeaderForUrl('https://external.example/image'), '')
  h.clients[2].completion.resolve(response())
  await pending
})

test('Rust 桥缺失或异常时仍保留原 Cookie，不合成 OAuth Cookie', () => {
  const bridgeSource = fs.readFileSync(path.join(root,
    'harmony/commons/core_rust_bridge/src/main/ets/bridge/RustCoreBridge.ets'), 'utf8')
  const bridgeCompiled = ts.transpileModule(bridgeSource, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(bridgeCompiled.diagnostics?.length ?? 0, 0)
  const bridgeExports = {}
  vm.runInNewContext(bridgeCompiled.outputText, {
    exports: bridgeExports, require: () => ({ default: null }),
  })
  const bridge = bridgeExports.RustCoreBridge
  for (const native of [null, {}, { mergeCfAccessCookie: () => { throw new Error('unavailable') } }]) {
    bridge.bindNativeModule(native)
    for (const cookie of ['', 'resource_token=synthetic; CF_Authorization=server-issued-jwt']) {
      assert.equal(bridge.mergeCfAccessCookie(cookie, 'oauth:synthetic-access-token'), cookie)
    }
  }
})

for (const [name, invalidate] of [
  ['换实例', transport => transport.setBaseUrl(other)],
  ['同实例换账号', transport => transport.setSessionToken(nextToken)],
  ['同实例同令牌重新配置', transport => transport.setBaseUrl(instance)],
  ['同令牌重新激活', transport => transport.setSessionToken(oldToken)],
  ['注销清 Cookie', transport => transport.clearCookies()],
]) {
  test(`REST ${name}后旧 401 与 Cookie 失去所有权`, async () => {
    const h = harness()
    const pending = h.transport.execute(`${instance}/api/v1/user/current`, 'GET', oldToken)
    const rejected = assert.rejects(pending, /会话已变化/)
    invalidate(h.transport)
    h.clients[0].completion.resolve(response(401, 'expired', 'MoviePilot=old; Path=/'))
    await rejected
    assert.equal(h.expired(), 0)
    assert.equal(h.transport.getCookieHeader(), '')
    assert.equal(h.clients[0].destroyed, true)
  })
}

test('仅指定的 REST 请求延长读超时', async () => {
  const h = harness()
  const regular = h.transport.execute(`${instance}/api/v1/user/current`, 'GET', oldToken)
  const slow = h.transport.execute(`${instance}/api/v1/search/title?keyword=movie`, 'GET', oldToken, '', 'application/json', undefined, 90000)
  assert.equal(h.clients[0].options.readTimeout, 35000)
  assert.equal(h.clients[1].options.readTimeout, 90000)
  h.clients[0].completion.resolve(response(200, '{}'))
  h.clients[1].completion.resolve(response(200, '[]'))
  await Promise.all([regular, slow])
})

test('当前 401 / 过期型 403 触发失效，普通 403 与候选令牌不注销会话', async () => {
  for (const [status, body, token, expected] of [
    [401, '', oldToken, 1], [403, 'token expired', oldToken, 1],
    [403, 'permission denied', oldToken, 0], [401, '', 'synthetic-candidate', 0],
  ]) {
    const h = harness()
    const pending = h.transport.execute(`${instance}/api/v1/user/current`, 'GET', token)
    h.clients[0].completion.resolve(response(status, body))
    assert.equal((await pending).status, status)
    assert.equal(h.expired(), expected)
  }
})

test('替换失效回调不会把在途 401 转交给新页面的回调', async () => {
  const h = harness()
  let newer = 0
  const pending = h.transport.execute(`${instance}/api/v1/user/current`, 'GET', oldToken)
  h.transport.onAuthExpired = () => { newer++ }
  h.clients[0].completion.resolve(response(401))
  await pending
  assert.equal(h.expired(), 0)
  assert.equal(newer, 0)
})

test('当前同源 Cookie 正常保存，换账号清除，跨源不附加会话头或接受 Cookie', async () => {
  const h = harness()
  let pending = h.transport.execute(`${instance}/api/v1/media/source`, 'GET', oldToken)
  assert.equal(h.clients[0].options.header.Authorization, `Bearer ${oldToken}`)
  h.clients[0].completion.resolve(response(200, '{}', 'MoviePilot=current; Path=/'))
  await pending
  assert.equal(h.transport.getCookieHeader(), 'MoviePilot=current')
  pending = h.transport.execute('https://external.example/image', 'GET', oldToken)
  assert.equal(h.clients[1].options.header.Authorization, undefined)
  assert.equal(h.clients[1].options.header.Cookie, undefined)
  h.clients[1].completion.resolve(response(401, '', 'MoviePilot=external'))
  await pending
  assert.equal(h.expired(), 0)
  assert.equal(h.transport.getCookieHeader(), 'MoviePilot=current')
  h.transport.setSessionToken(nextToken)
  assert.equal(h.transport.getCookieHeader(), '')
})

test('图片旧 401 不向新实例刷新 Cookie，旧成功也不返回图片', async () => {
  for (const status of [401, 200]) {
    const h = harness()
    const pending = h.transport.fetchBinary(`${instance}/api/v1/system/img/1`, oldToken)
    h.transport.setBaseUrl(other)
    h.transport.setSessionToken(nextToken)
    h.clients[0].completion.resolve(response(status, bytes('image'), 'MoviePilot=old'))
    assert.equal(await pending, null)
    assert.equal(h.clients.length, 1)
    assert.equal(h.expired(), 0)
    assert.equal(h.transport.getCookieHeader(), '')
  }
})

test('图片刷新始终使用原实例；刷新挂起后切换账号不会重试原图片', async () => {
  const h = harness()
  const pending = h.transport.fetchBinary(`${instance}/api/v1/system/cache/image`, oldToken)
  h.clients[0].completion.resolve(response(401))
  await flush()
  assert.equal(h.clients.length, 2)
  assert.equal(h.clients[1].url, `${instance}/api/v1/media/source`)
  h.transport.setBaseUrl(other)
  h.transport.setSessionToken(nextToken)
  h.clients[1].completion.resolve(response(200, '{}', 'MoviePilot=old'))
  assert.equal(await pending, null)
  assert.equal(h.clients.length, 2)
  assert.equal(h.transport.getCookieHeader(), '')
})

test('当前图片 Cookie 刷新仍能完成一次重试', async () => {
  const h = harness()
  const pending = h.transport.fetchBinary(`${instance}/api/v1/system/img/1`, oldToken)
  h.clients[0].completion.resolve(response(401))
  await flush()
  h.clients[1].completion.resolve(response(200, '{}', 'MoviePilot=current'))
  await flush()
  assert.equal(h.clients.length, 3)
  assert.equal(h.clients[2].options.header.Cookie, 'MoviePilot=current')
  assert.equal(h.clients[2].options.header.Authorization, undefined)
  h.clients[2].completion.resolve(response(200, bytes('image')))
  assert.equal(new TextDecoder().decode(await pending), 'image')
})

test('有界下载丢弃换账号后的头和块，不返回此前已收到的旧数据', async () => {
  const h = harness()
  const pending = h.transport.fetchBytesBounded(`${instance}/api/v1/file`, oldToken, 1024)
  h.clients[0].emit('dataReceive', bytes('before'))
  h.transport.setSessionToken(nextToken)
  h.clients[0].emit('headersReceive', { 'set-cookie': 'MoviePilot=old' })
  h.clients[0].emit('dataReceive', bytes('after'))
  h.clients[0].completion.resolve(401)
  assert.equal(await pending, null)
  assert.equal(h.transport.getCookieHeader(), '')
  assert.equal(h.expired(), 0)
})

test('有界下载当前数据保持完整，并区分普通与过期型 403', async () => {
  for (const [code, text, expires] of [[200, 'valid', 0], [403, 'permission denied', 0], [403, 'token expired', 1]]) {
    const h = harness()
    const pending = h.transport.fetchBytesBounded(`${instance}/api/v1/file`, oldToken, 1024)
    h.clients[0].emit('dataReceive', bytes(text))
    h.clients[0].completion.resolve(code)
    const result = await pending
    assert.equal(result === null ? null : new TextDecoder().decode(result), code === 200 ? text : null)
    assert.equal(h.expired(), expires)
  }
})

test('Range 旧响应不返回字节或 Cookie，当前范围与权限分类保持可用', async () => {
  const h = harness()
  const pending = h.transport.fetchByteRange(`${instance}/api/v1/file`, 0, 8, oldToken)
  h.transport.clearCookies()
  h.clients[0].completion.resolve(response(206, bytes('old-range'), 'MoviePilot=old'))
  assert.equal(await pending, null)
  assert.equal(h.transport.getCookieHeader(), '')
  const current = h.transport.fetchByteRange(`${instance}/api/v1/file`, 0, 8, oldToken)
  h.clients[1].completion.resolve({ ...response(206, bytes('new-range')), header: { 'content-range': 'bytes 0-8/100' } })
  const result = await current
  assert.equal(new TextDecoder().decode(result.data), 'new-range')
  assert.equal(result.totalSize, 100)
  assert.equal(result.isPartial, true)
  const forbidden = h.transport.fetchByteRange(`${instance}/api/v1/file`, 0, 8, oldToken)
  h.clients[2].completion.resolve(response(403, bytes('token expired')))
  assert.equal(await forbidden, null)
  assert.equal(h.expired(), 1)
})

test('文件下载在换账号后停止写块，旧部分文件被删除且不报告成功', async () => {
  const h = harness()
  const destination = '/synthetic-sandbox/old-download'
  const pending = h.transport.downloadToFile(`${instance}/api/v1/storage/download`, 'POST', oldToken, '{}', destination)
  h.clients[0].emit('dataReceive', bytes('before'))
  h.transport.setSessionToken(nextToken)
  h.clients[0].emit('dataReceive', bytes('after'))
  h.clients[0].emit('headersReceive', { 'set-cookie': 'MoviePilot=old' })
  h.clients[0].completion.resolve(200)
  assert.equal(await pending, false)
  assert.equal(h.writes.length, 1)
  assert.deepEqual(h.removed, [destination])
  assert.equal(h.transport.getCookieHeader(), '')
})

test('当前文件下载和 Multipart 正常确认成功并保留当前 Cookie', async () => {
  const h = harness()
  const pending = h.transport.downloadToFile(`${instance}/api/v1/storage/download`, 'POST', oldToken, '{}', '/synthetic-sandbox/current')
  h.clients[0].emit('headersReceive', { 'set-cookie': 'MoviePilot=current' })
  h.clients[0].emit('dataReceive', bytes('complete'))
  h.clients[0].completion.resolve(200)
  assert.equal(await pending, true)
  assert.equal(h.writes.length, 1)
  assert.deepEqual(h.removed, [])
  const upload = h.transport.uploadMultipart(`${instance}/api/v1/upload`, oldToken, 'file', 'sample.txt', 'text/plain', new Uint8Array([1]))
  h.clients[1].completion.resolve(response(200, '{"success":true}', 'MoviePilot=after-upload'))
  assert.equal((await upload).status, 200)
  assert.equal(h.transport.getCookieHeader(), 'MoviePilot=after-upload')
})

test('Multipart 旧成功不能提交 Cookie 或成功回执', async () => {
  const h = harness()
  const pending = h.transport.uploadMultipart(`${instance}/api/v1/upload`, oldToken, 'file', 'sample.txt', 'text/plain', new Uint8Array([1]))
  const rejected = assert.rejects(pending, /会话已变化/)
  h.transport.setSessionToken(nextToken)
  h.clients[0].completion.resolve(response(200, '{"success":true}', 'MoviePilot=old'))
  await rejected
  assert.equal(h.transport.getCookieHeader(), '')
  assert.equal(h.clients[0].destroyed, true)
})

test('SSE POST 同一数据块切换账号后不再发送事件，迟到头和终态不影响新会话', async () => {
  const h = harness()
  const events = []
  const pending = h.transport.streamSsePost(`${instance}/api/v1/message/agent/stream`, oldToken, '{}', {}, event => {
    events.push(event.data)
    h.transport.setSessionToken(nextToken)
  })
  h.clients[0].emit('headersReceive', { 'Content-Type': 'text/event-stream' })
  h.clients[0].emit('dataReceive', bytes('data: first\n\ndata: second\n\n'))
  h.clients[0].emit('headersReceive', { 'set-cookie': 'MoviePilot=old' })
  h.clients[0].completion.resolve(401)
  assert.equal(await pending, 0)
  assert.deepEqual(events, ['first'])
  assert.equal(h.transport.getCookieHeader(), '')
  assert.equal(h.expired(), 0)
})

test('SSE POST 旧 pending 行和非 SSE fallback 都不会在请求结束后泄漏', async () => {
  for (const payload of ['data: old-pending', '{"old":"fallback"}']) {
    const h = harness()
    const events = []
    const pending = h.transport.streamSsePost(`${instance}/api/v1/message/agent/stream`, oldToken, '{}', {}, event => events.push(event.data))
    h.clients[0].emit('dataReceive', bytes(payload))
    h.transport.clearCookies()
    h.clients[0].completion.resolve(200)
    assert.equal(await pending, 0)
    assert.deepEqual(events, [])
  }
})

test('SSE GET 旧事件和结束 401 不影响新账号，取消后已排队的监听也无副作用', async () => {
  for (const cancelFirst of [false, true]) {
    const h = harness()
    const events = []
    const cancel = h.transport.startSseGet(`${instance}/api/v1/system/progress/task`, oldToken, {}, event => events.push(event.data))
    const oldHeader = h.clients[0].listeners.get('headersReceive')
    const oldData = h.clients[0].listeners.get('dataReceive')
    if (cancelFirst) cancel()
    else h.transport.setSessionToken(nextToken)
    oldHeader({ 'set-cookie': 'MoviePilot=old' })
    oldData(bytes('data: old\n\n'))
    h.clients[0].completion.resolve(401)
    await flush()
    assert.deepEqual(events, [])
    assert.equal(h.expired(), 0)
    assert.equal(h.transport.getCookieHeader(), '')
    cancel()
    assert.equal(h.clients[0].destroyed, true)
  }
})

test('SSE GET 当前事件可见，当前普通 403 不登出、过期型 403 会登出', async () => {
  for (const [body, expected] of [['permission denied', 0], ['{"detail":"Could not validate credentials"}', 1]]) {
    const h = harness()
    const events = []
    const cancel = h.transport.startSseGet(`${instance}/api/v1/system/progress/task`, oldToken, {}, event => events.push(event.data))
    h.clients[0].emit('dataReceive', bytes('data: current\n\n'))
    assert.deepEqual(events, ['current'])
    h.clients[0].emit('dataReceive', bytes(body))
    h.clients[0].completion.resolve(403)
    await flush()
    assert.equal(h.expired(), expected)
    cancel()
  }
})

test('图片二进制错误保留普通与过期型 403 的分类', async () => {
  for (const [body, expected] of [['permission denied', 0], ['{"detail":"invalid token"}', 1]]) {
    const h = harness()
    const pending = h.transport.fetchBinary(`${instance}/api/v1/user/avatar`, oldToken)
    h.clients[0].completion.resolve(response(403, bytes(body)))
    assert.equal(await pending, null)
    assert.equal(h.expired(), expected)
  }
})

test('PATCH 使用 RCP 传递原始正文、禁止重定向并关闭请求', async () => {
  const { transport, clients } = harness()
  const url = instance + '/api/v1/download/' + 'a'.repeat(40)
  const payload = JSON.stringify({ downloader: '主机', download_limit: 0 })
  await assert.rejects(transport.execute(other, 'PATCH', oldToken, payload))
  await assert.rejects(transport.execute(url, 'PATCH', oldToken, ''))
  assert.equal(clients.length, 0)
  const pending = transport.execute(url, 'PATCH', oldToken, payload)
  const client = clients[0]
  const request = client.options
  assert.equal(request.method, 'PATCH')
  assert.equal(request.content, payload)
  assert.equal(request.headers.Authorization, 'Bearer ' + oldToken)
  assert.equal(request.headers['Content-Type'], 'application/json')
  assert.equal(request.configuration.transfer.autoRedirect, false)
  assert.equal(request.configuration.security.remoteValidation, 'system')
  const body = JSON.stringify({ success: false })
  client.completion.resolve({ statusCode: 200, headers: {}, toString: () => body })
  assert.equal((await pending).body, body)
  assert.equal(client.destroyed, true)
})

test('切换账号后忽略旧 PATCH 的失效响应，网络错误也释放会话', async () => {
  const { transport, clients, expired } = harness()
  const pending = transport.execute(instance, 'PATCH', oldToken, '{}')
  transport.setSessionToken(nextToken)
  clients[0].completion.resolve({ statusCode: 401, headers: {}, toString: () => '' })
  await assert.rejects(pending, /会话已变化/)
  assert.equal(expired(), 0)
  assert.equal(clients[0].destroyed, true)
  const failed = transport.execute(instance, 'PATCH', nextToken, '{}')
  clients[1].completion.reject(new Error('offline'))
  await assert.rejects(failed, /offline/)
  assert.equal(clients[1].destroyed, true)
})
