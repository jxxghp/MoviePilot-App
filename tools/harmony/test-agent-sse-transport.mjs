/** 执行生产 POST SSE 传输与解析器，只有系统 HTTP、UTF-8 ABI 和凭据边界使用合成替身。 */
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

/** 转译实际产品源码，不在测试内重写事件分帧或请求生命周期。 */
function compile(relative) {
  const source = fs.readFileSync(path.join(root, relative), 'utf8')
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0)
  return result.outputText
}
const compiledParser = compile('harmony/commons/core_rust_bridge/src/main/ets/network/NativeSseParser.ets')
const compiledTransport = compile('harmony/commons/core_rust_bridge/src/main/ets/network/NativeRcpTransport.ets')
const instance = 'https://synthetic.invalid/moviepilot'
const token = 'synthetic-session'

/** 单个原生请求的真实终态由测试显式释放，避免时间延迟伪造传输顺序。 */
function deferred() {
  let resolve, reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

/** 仅替换设备 ABI；生产传输直接导入实际新解析器。 */
function harness() {
  const clients = []
  const parserExports = {}
  vm.runInNewContext(compiledParser, { exports: parserExports })
  const exports = {}
  const http = {
    RequestMethod: { POST: 'POST' },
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
  const util = { TextDecoder: { create: () => {
    const decoder = new TextDecoder()
    return { decodeToString: (bytes, options) => decoder.decode(bytes, options) }
  } } }
  const rust = {
    serverAddressContains: (base, url) => url === base || url.startsWith(`${base}/`),
    mergeCfAccessCookie: (cookie, value) => `${cookie ? `${cookie}; ` : ''}CF_Authorization=${value}`,
    classifyAuthStatus: (status, body) => status === 401 || status === 403 && body.includes('token expired')
      ? 'logout' : 'forbidden',
  }
  vm.runInNewContext(compiledTransport, {
    exports, Uint8Array, ArrayBuffer,
    require(name) {
      // SSE 只走 NetworkKit，误入 PATCH 通道应直接暴露。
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
  transport.setBaseUrl(instance)
  transport.setSessionToken(token)
  let expired = 0
  transport.onAuthExpired = () => { expired++ }
  const start = callback => transport.startSsePost(`${instance}/api/v1/message/agent/stream`, token,
    '{"text":"合成测试"}', { 'X-MoviePilot-Agent-Interaction': '1' }, callback)
  return { transport, clients, start, expired: () => expired }
}

/** 以设备 ArrayBuffer 回调交付 UTF-8 字节。 */
function bytes(value) { return new TextEncoder().encode(value).buffer }

/** headersReceive 没有可靠状态码，成功/失败 HTTPcode 只在请求完成时释放。 */
function headers(client, control = '') {
  client.emit('headersReceive', { 'CoNtEnT-TyPe': 'text/event-stream; charset=utf-8',
    'X-MOVIEPILOT-AGENT-CONTROL': control })
}

test('实际传输保留任意 UTF-8 字节分块、事件名、id、空白、多行与 DONE 哨兵', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(JSON.parse(JSON.stringify(event))))
  const client = h.clients[0]
  headers(client, 'steering')
  const source = '\uFEFF: heartbeat\r\nevent: interaction-protected\r\nid: protected-fixture\r\ndata:  中文🙂 \r\ndata: next  \r\n\r\ndata: {"type":"done"}\r\n\r\ndata: [DONE]\r\n\r\n'
  for (const byte of new TextEncoder().encode(source)) client.emit('dataReceive', new Uint8Array([byte]).buffer)
  assert.equal(events.length, 3)
  assert.deepEqual(events.map(e => [e.event, e.data, e.id, e.isDone, e.controlHeader]), [
    ['interaction-protected', ' 中文🙂 \nnext  ', 'protected-fixture', false, 'steering'],
    ['message', '{"type":"done"}', '', false, 'steering'],
    ['message', '[DONE]', '', true, 'steering'],
  ])
  assert.equal(client.destroys, 0)
  client.completion.resolve(200)
  assert.equal(await request.completion, 200)
  assert.equal(client.destroys, 1)
  assert.equal(client.listeners.size, 0)
})

test('明确 EOF 尾帧只冲刷一次，不伪造业务 done 或公开原始 JSON fallback', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(event))
  const client = h.clients[0]
  headers(client)
  client.emit('dataReceive', bytes('data: {"type":"delta","content":"尾帧"}'))
  assert.equal(events.length, 0)
  client.completion.resolve(200)
  assert.equal(await request.completion, 200)
  assert.equal(events.length, 1)
  assert.equal(events[0].isDone, false)
  assert.equal(events[0].data, '{"type":"delta","content":"尾帧"}')
})

test('头事件先后顺序未承诺，先到正文待 MIME 确认后只交付一次', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(event))
  const client = h.clients[0]
  client.emit('dataReceive', bytes('data: {"type":"delta","content":"先到正文"}\n\n'))
  assert.equal(events.length, 0)
  headers(client, 'steering')
  assert.equal(events.length, 1)
  assert.equal(events[0].data, '{"type":"delta","content":"先到正文"}')
  assert.equal(events[0].controlHeader, 'steering')
  client.completion.resolve(200)
  assert.equal(await request.completion, 200)
  assert.equal(events.length, 1)
})

test('先到的 JSON 错误正文不会因为延迟头而误交付为 SSE', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(event))
  const rejected = assert.rejects(request.completion, /SSE_HTTP_401/)
  h.clients[0].emit('dataReceive', bytes('token expired'))
  h.clients[0].emit('headersReceive', { 'Content-Type': 'application/json' })
  h.clients[0].completion.resolve(401)
  await rejected
  assert.equal(h.expired(), 1)
  assert.deepEqual(events, [])
})

for (const [status, body, expired] of [[200, '{"success":false}', 0], [401, 'token expired', 1],
  [403, 'permission denied', 0], [403, 'token expired', 1]]) {
  test(`非 SSE HTTP ${status} 不派发错误正文，保留真实鉴权分类 ${expired}`, async () => {
    const h = harness(), events = []
    const request = h.start(event => events.push(event))
    const rejected = assert.rejects(request.completion, status === 200 ? /SSE_CONTENT_TYPE_INVALID/ : new RegExp(`SSE_HTTP_${status}`))
    const client = h.clients[0]
    client.emit('headersReceive', { 'Content-Type': 'application/json' })
    client.emit('dataReceive', bytes(body))
    assert.deepEqual(events, [])
    assert.equal(client.destroys, 0)
    client.completion.resolve(status)
    await rejected
    assert.equal(h.expired(), expired)
    assert.equal(client.destroys, 1)
    assert.equal(client.listeners.size, 0)
  })
}

test('缺少 Content-Type 的 2xx 不接受为流，也不把坏 JSON 当正文', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(event))
  const rejected = assert.rejects(request.completion, /SSE_CONTENT_TYPE_INVALID/)
  h.clients[0].emit('dataReceive', bytes('data: {broken}\n\n'))
  h.clients[0].completion.resolve(200)
  await rejected
  assert.deepEqual(events, [])
})

test('SSE 内的坏 JSON 原样交业务层报错，传输层不降为 delta 或拼进公开正文', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(event))
  headers(h.clients[0])
  h.clients[0].emit('dataReceive', bytes('data: {broken}\n\n'))
  h.clients[0].completion.resolve(200)
  assert.equal(await request.completion, 200)
  assert.equal(events[0].data, '{broken}')
  assert.equal(events[0].event, 'message')
})

test('消费者抛错转换为请求失败，同块第二帧、迟到头和尾帧均失效且仅释放一次', async () => {
  const h = harness(), events = []
  const request = h.start(event => { events.push(event.data); throw new Error('synthetic-consumer-error') })
  const rejected = assert.rejects(request.completion)
  const client = h.clients[0]
  const oldData = client.listeners.get('dataReceive')
  const oldHeaders = client.listeners.get('headersReceive')
  headers(client)
  client.emit('dataReceive', bytes('data: first\n\ndata: second\n\n'))
  await rejected
  oldHeaders({ 'set-cookie': 'MoviePilot=late' })
  oldData(bytes('data: tail\n\n'))
  client.completion.resolve(200)
  await Promise.resolve()
  assert.deepEqual(events, ['first'])
  assert.equal(h.transport.getCookieHeader(), '')
  assert.equal(client.destroys, 1)
})

test('显式取消立即拒绝，原生请求未终结也不再派发或写 Cookie', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(event))
  const rejected = assert.rejects(request.completion, /SSE_CANCELLED/)
  const client = h.clients[0]
  const oldData = client.listeners.get('dataReceive')
  const oldHeaders = client.listeners.get('headersReceive')
  request.cancel()
  request.cancel()
  await rejected
  oldHeaders({ 'Content-Type': 'text/event-stream', 'set-cookie': 'MoviePilot=late' })
  oldData(bytes('data: late\n\n'))
  client.completion.reject(new Error('native-destroy-error'))
  await Promise.resolve()
  assert.deepEqual(events, [])
  assert.equal(h.transport.getCookieHeader(), '')
  assert.equal(client.destroys, 1)
})

for (const [name, invalidate] of [
  ['换实例', transport => transport.setBaseUrl('https://other.invalid/')],
  ['换账号', transport => transport.setSessionToken('synthetic-next')],
  ['同令牌重激活', transport => transport.setSessionToken(token)],
  ['清理 Cookie', transport => transport.clearCookies()],
]) {
  test(`${name}主动撤销挂起 POST，兼容返回 0 且旧回调不能写新会话`, async () => {
    const h = harness(), events = []
    const request = h.start(event => events.push(event))
    const client = h.clients[0]
    const oldData = client.listeners.get('dataReceive')
    const oldHeaders = client.listeners.get('headersReceive')
    invalidate(h.transport)
    assert.equal(await request.completion, 0)
    oldHeaders({ 'set-cookie': 'MoviePilot=old' })
    oldData(bytes('data: old\n\n'))
    client.completion.resolve(401)
    await Promise.resolve()
    assert.equal(h.expired(), 0)
    assert.equal(h.transport.getCookieHeader(), '')
    assert.deepEqual(events, [])
    assert.equal(client.destroys, 1)
  })
}

test('独立请求句柄只取消自己，另一条流仍消费真实控制头和正文', async () => {
  const h = harness(), events = []
  const first = h.start(() => assert.fail('cancelled request emitted'))
  const second = h.start(event => events.push(event))
  const rejected = assert.rejects(first.completion, /SSE_CANCELLED/)
  first.cancel()
  await rejected
  headers(h.clients[1], 'steering')
  h.clients[1].emit('dataReceive', bytes('data: [DONE]\n\n'))
  h.clients[1].completion.resolve(200)
  assert.equal(await second.completion, 200)
  assert.equal(events.length, 1)
  assert.equal(events[0].controlHeader, 'steering')
  assert.equal(events[0].isDone, true)
})

test('单帧字符上限错误从 native listener 安全收敛，不继续派发数据', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(event))
  const rejected = assert.rejects(request.completion)
  headers(h.clients[0])
  h.clients[0].emit('dataReceive', bytes('data: ' + 'x'.repeat(1024 * 1024 + 1)))
  await rejected
  assert.equal(events.length, 0)
  assert.equal(h.clients[0].destroys, 1)
})

test('累计 8 MiB 字节上限包括心跳，不因没有消息而无限增长', async () => {
  const h = harness(), events = []
  const request = h.start(event => events.push(event))
  const rejected = assert.rejects(request.completion)
  headers(h.clients[0])
  const heartbeat = bytes(': ' + 'x'.repeat(1024 * 512) + '\n\n')
  for (let i = 0; i < 17; i++) h.clients[0].emit('dataReceive', heartbeat)
  await rejected
  assert.equal(events.length, 0)
  assert.equal(h.clients[0].destroys, 1)
})

test('原生网络拒绝正常传播且卸载所有监听', async () => {
  const h = harness()
  const request = h.start(() => assert.fail('network error emitted'))
  const rejected = assert.rejects(request.completion)
  h.clients[0].completion.reject(new Error('synthetic-native-network-error'))
  await rejected
  assert.equal(h.clients[0].destroys, 1)
  assert.equal(h.clients[0].listeners.size, 0)
})
