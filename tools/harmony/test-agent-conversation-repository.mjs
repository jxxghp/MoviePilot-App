/** 执行真实 Repository 与 Transport 方法，只替换系统 HTTP、认证持久层及 Controller 构造边界。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'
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
const api = 'harmony/commons/core_rust_bridge/src/main/ets/api/'
const network = 'harmony/commons/core_rust_bridge/src/main/ets/network/'
const fixtures = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/contracts/agent-conversation.json')))
const compiled = new Map()

/** 转译完整生产模块，不从源码复制或重写被测方法。 */
function compile(relative) {
  if (!compiled.has(relative)) {
    const result = ts.transpileModule(fs.readFileSync(path.join(root, relative), 'utf8'), {
      compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
    })
    assert.equal(result.diagnostics?.length ?? 0, 0, relative)
    compiled.set(relative, result.outputText)
  }
  return compiled.get(relative)
}

/** 创建真实仓库和传输实例，HTTP 请求与响应顺序由测试控制。 */
function runtime({ actualController = false } = {}) {
  const modules = new Map(), clients = [], controllers = [], storage = new Map()
  const base = 'https://synthetic.invalid/instance', token = 'synthetic-session'
  const rust = {
    normalizeServerAddress: value => value.replace(/\/+$/, ''),
    buildV3EndpointUrl: (origin, parts) => `${origin}/api/v1/${parts.map(encodeURIComponent).join('/')}`,
    serverAddressContains: (origin, url) => url === origin || url.startsWith(`${origin}/`),
    classifyAuthStatus: status => status === 401 ? 'logout' : 'forbidden',
  }
  const http = { RequestMethod: { GET: 'GET', POST: 'POST', PUT: 'PUT', DELETE: 'DELETE' },
    HttpDataType: { STRING: 'STRING' }, createHttp() {
      let resolve, reject
      const result = new Promise((yes, no) => { resolve = yes; reject = no })
      const listeners = new Map()
      const client = { destroys: 0, resolve, reject,
        request(url, options) { this.url = url; this.options = options; return result },
        requestInStream(url, options) { this.url = url; this.options = options; return result },
        on(name, listener) { listeners.set(name, listener) }, off(name) { listeners.delete(name) },
        emit(name, value) { listeners.get(name)?.(value) }, destroy() { this.destroys++ },
      }
      clients.push(client)
      return client
    } }
  const util = { TextDecoder: { create() {
    const decoder = new TextDecoder()
    return { decodeToString: (bytes, options) => decoder.decode(bytes, options) }
  } }, TextEncoder }
  class Controller {
    constructor(service) { this.service = service; this.scopeID = service.agentConversationScopeID(); this.disposals = 0; controllers.push(this) }
    dispose() { this.disposals++ }
  }
  const stubs = {
    '@kit.NetworkKit': { http }, '@kit.ArkTS': { util }, '@kit.ImageKit': {}, '@kit.CoreFileKit': { fileIo: {} },
    '../bridge/RustCoreBridge': { RustCoreBridge: rust },
    '../security/NativeHuksStore': { NativeHuksStore: { shared: () => ({ invalidateAuthWrites() {} }) } },
    './CloudflareAccessOAuthManager': { CloudflareAccessOAuthManager: { shared: () => ({ hydrateOrigin: async () => {} }) } },
  }
  if (!actualController) stubs['./AgentConversationController'] = { AgentConversationController: Controller }
  const actual = new Set(['AgentConversationModel', 'AgentConversationAdapter', 'AgentConversationCallbacks',
    'AgentConversationController', 'NativeRcpTransport', 'NativeSseParser'])
  /** 仅实际模块白名单执行递归导入，其余不参与此边界的系统依赖为空。 */
  function load(relative) {
    if (modules.has(relative)) return modules.get(relative)
    const exports = {}; modules.set(relative, exports)
    vm.runInNewContext(compile(relative), { exports, Uint8Array, ArrayBuffer,
      AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) },
      require(name) {
        if (stubs[name]) return stubs[name]
        const filename = path.basename(name)
        if (actual.has(filename)) return load(path.relative(root, path.resolve(root, path.dirname(relative), `${name}.ets`)))
        return {}
      },
    }, { filename: relative })
    return exports
  }
  const { MoviePilotRepository } = load(`${api}MoviePilotRepository.ets`)
  const repo = new MoviePilotRepository()
  repo.configure(base, token, 'synthetic-user', false)
  return { repo, clients, controllers, base, token, ...load(`${api}AgentConversationModel.ets`) }
}

/** 将 VM 规范对象转为当前 realm 值比较。 */
function plain(value) { return JSON.parse(JSON.stringify(value)) }

/** 以真实 HTTP 传输回调交付正式响应信封。 */
function respond(h, data, { status = 200, success = true, message = '', raw, headers = {} } = {}) {
  const client = h.clients.at(-1)
  client.resolve({ responseCode: status, result: raw ?? JSON.stringify({ success, message, data }), header: headers })
  return client
}

test('历史 HTTP 正式信封进入完整 canonical DTO，保留 processing、身份、选择与附件', async () => {
  const h = runtime()
  const value = fixtures.sequences.find(item => item.id === 'agent-history-full-roundtrip').actions.find(item => item.kind === 'history').value
  const pending = h.repo.fetchAgentSessionDetail('session-fixture')
  const client = respond(h, value)
  assert.equal(client.url, `${h.base}/api/v1/message/agent/sessions/session-fixture`)
  assert.equal(client.options.method, 'GET')
  assert.equal(client.options.header.Authorization, `Bearer ${h.token}`)
  const result = await pending
  assert.equal(result.is_processing, value.is_processing)
  assert.deepEqual(plain(h.AgentConversationCodec.encodeMessages(result.messages)), value.messages)
  assert.equal(client.destroys, 1)
})

for (const [name, response] of [
  ['HTTP失败', { status: 503, data: null }], ['坏JSON', { raw: '{broken}' }],
  ['裸detail', { raw: JSON.stringify({ session_id: 's', messages: [], is_processing: false }) }],
  ['数组', { raw: '[]' }], ['null', { raw: 'null' }], ['缺success', { raw: '{"message":"","data":{}}' }],
  ['缺message', { raw: '{"success":true,"data":{}}' }], ['缺data', { raw: '{"success":true,"message":""}' }],
  ['坏success', { raw: '{"success":"true","message":"","data":{}}' }],
  ['额外字段', { raw: '{"success":true,"message":"","data":{},"extra":true}' }],
  ['业务拒绝', { success: false, message: '合成拒绝', data: null }],
  ['缺processing', { data: { session_id: 's', messages: [] } }],
  ['坏messages', { data: { session_id: 's', messages: null, is_processing: false } }],
  ['坏嵌套消息', { data: { session_id: 's', messages: [{ id: 'a', role: 'assistant', createdAt: 'bad' }], is_processing: false } }],
]) test(`历史 ${name} 不伪装为空历史`, async () => {
  const h = runtime(), pending = h.repo.fetchAgentSessionDetail('s')
  const rejection = assert.rejects(pending)
  respond(h, response.data, response)
  await rejection
  assert.equal(h.clients.at(-1).destroys, 1)
})

test('合法空 processing 历史与失败不同，正式详情没有自动 PUT', async () => {
  const h = runtime(), pending = h.repo.fetchAgentSessionDetail('empty')
  respond(h, { session_id: 'empty', messages: [], is_processing: true })
  const result = await pending
  assert.deepEqual(plain(result.messages), [])
  assert.equal(result.is_processing, true)
  assert.deepEqual(h.clients.map(item => item.options.method), ['GET'])
})

test('callback HTTP 保留完整信封和来源数字，重复已领取状态不丢失', async () => {
  const h = runtime()
  for (const caseID of ['agent-callback-first', 'agent-callback-repeated']) {
    const envelope = fixtures.cases.find(item => item.id === caseID).instance
    const payload = JSON.stringify({ session_id: 's', callback_data: 'choice:synthetic:0', original_message_id: 42, original_chat_id: 0 })
    const pending = h.repo.triggerAgentCallback(payload)
    const client = respond(h, null, { raw: JSON.stringify(envelope) })
    assert.equal(client.url, `${h.base}/api/v1/message/agent/callback`)
    assert.equal(client.options.extraData, payload)
    assert.equal(client.options.header.Authorization, `Bearer ${h.token}`)
    assert.deepEqual(plain(await pending), envelope)
  }
})

test('callback HTTP200业务失败完整返回，不能因HTTP成功成为已选择或续发', async () => {
  const h = runtime(), envelope = { success: false, message: '合成业务拒绝', data: null }
  const pending = h.repo.triggerAgentCallback('{"callback_data":"choice:synthetic:0"}')
  respond(h, null, { raw: JSON.stringify(envelope) })
  assert.deepEqual(plain(await pending), envelope)
  assert.equal(h.clients.length, 1)
})

for (const [name, response] of [
  ['HTTP失败', { status: 500 }], ['坏JSON', { raw: '{broken}' }],
  ['缺data', { raw: '{"success":false,"message":"拒绝"}' }],
  ['坏已领取字段', { data: { message: 'next', already_selected: 'false', display_message: '', traditional: false } }],
  ['成功无data', { data: null }], ['失败携带成功数据', { success: false, data: {} }],
]) test(`callback ${name} 严格拒绝`, async () => {
  const h = runtime(), pending = h.repo.triggerAgentCallback('{}')
  const rejection = assert.rejects(pending)
  respond(h, response.data, response)
  await rejection
})

for (const stopped of [true, false]) test(`stop stopped=${stopped} 返回真实是否停止活动任务`, async () => {
  const h = runtime(), pending = h.repo.stopAgentSession('s')
  const client = respond(h, { stopped })
  assert.equal(await pending, stopped)
  assert.equal(client.options.method, 'POST')
  assert.equal(client.url, `${h.base}/api/v1/message/agent/sessions/s/stop`)
  assert.equal(client.options.extraData, '{}')
})

for (const [name, response] of [
  ['业务失败', { success: false, message: '合成无权限', data: null }],
  ['缺stopped', { data: {} }], ['stopped坏类型', { data: { stopped: 'false' } }],
  ['额外字段', { data: { stopped: true, extra: true } }], ['HTTP失败', { status: 403, data: null }],
]) test(`stop ${name} 报错，不能当作无活动任务`, async () => {
  const h = runtime(), pending = h.repo.stopAgentSession('s')
  const rejection = assert.rejects(pending)
  respond(h, response.data, response)
  await rejection
})

for (const [name, mutate] of [
  ['configure', h => h.repo.configure(h.base, h.token, 'synthetic-user', false)],
  ['configureServer', h => h.repo.configureServer(h.base)],
  ['setAuthToken', h => h.repo.setAuthToken(h.token)],
  ['clearSession', h => h.repo.clearSession()],
  ['beginLoginAttempt', h => h.repo.beginLoginAttempt(h.base)],
]) test(`${name} 复用既有认证代次且释放旧Controller一次`, () => {
  const h = runtime(), first = h.repo.getAgentConversationController(), scope = h.repo.agentConversationScopeID()
  assert.equal(h.repo.getAgentConversationController(), first)
  assert.equal(h.controllers.length, 1)
  assert.equal(first.service, h.repo)
  assert.match(scope, /^harmony-agent:[0-9]+$/)
  assert.equal(scope.includes(h.token), false)
  assert.equal(scope.includes('synthetic-user'), false)
  mutate(h)
  assert.equal(first.disposals, 1)
  assert.notEqual(h.repo.agentConversationScopeID(), scope)
  const second = h.repo.getAgentConversationController()
  assert.notEqual(second, first)
  assert.equal(second.scopeID, h.repo.agentConversationScopeID())
  assert.equal(h.repo.getAgentConversationController(), second)
  assert.equal(first.disposals, 1)
})

test('认证切换后迟到历史成功不能被新Controller消费，Cookie不污染新会话', async () => {
  const h = runtime(), first = h.repo.getAgentConversationController()
  const pending = h.repo.fetchAgentSessionDetail('s'), rejection = assert.rejects(pending, /会话已变化/)
  h.repo.setAuthToken('synthetic-next-session')
  respond(h, { session_id: 's', messages: [], is_processing: false }, { headers: { 'set-cookie': 'old-cookie=synthetic' } })
  await rejection
  assert.equal(h.repo.transport.getCookieHeader(), '')
  assert.equal(first.disposals, 1)
  assert.notEqual(h.repo.getAgentConversationController(), first)
})

test('Repo真实POST流原样保留refs与callback负载、控制头、独立取消和认证边界', async () => {
  const h = runtime(), received = []
  const payload = { session_id: 's', text: '合成', images: ['message/agent/file/image'],
    audio_refs: ['message/agent/file/audio'], files: [{ ref: 'message/agent/file/file', size: 3 }],
    display_text: '已选择', echo_user: false, original_message_id: 42, original_chat_id: 0 }
  const handle = h.repo.startAgentChatPayload(JSON.stringify(payload), frame => received.push(frame))
  const client = h.clients.at(-1)
  assert.equal(client.url, `${h.base}/api/v1/message/agent/stream`)
  assert.deepEqual(JSON.parse(client.options.extraData), payload)
  assert.equal(client.options.header.Authorization, `Bearer ${h.token}`)
  assert.equal(client.options.header['X-MoviePilot-Agent-Interaction'], '1')
  client.emit('headersReceive', { 'Content-Type': 'text/event-stream', 'X-MoviePilot-Agent-Control': 'steering' })
  client.emit('dataReceive', new TextEncoder().encode('data: {"type":"start","session_id":"s"}\n\n').buffer)
  assert.equal(received[0].controlHeader, 'steering')
  const rejection = assert.rejects(handle.completion, /SSE_CANCELLED/)
  handle.cancel()
  await rejection
  client.emit('dataReceive', new TextEncoder().encode('data: {"type":"delta","content":"迟到"}\n\n').buffer)
  assert.equal(received.length, 1)
  assert.equal(client.destroys, 1)
})

test('真实Repo缓存Controller经正式HTTP历史和callback仅产生一次续流并正常完成', async () => {
  const h = runtime({ actualController: true })
  const controller = h.repo.getAgentConversationController()
  assert.equal(h.repo.getAgentConversationController(), controller)
  let updates = 0
  controller.attach(() => { updates++ })
  const history = plain(fixtures.cases.find(item => item.id === 'agent-history-processing').instance)
  history.is_processing = false
  history.original_chat_id = 'synthetic-origin-chat'
  const opening = controller.openSession(history.session_id)
  respond(h, history)
  await opening
  assert.equal(controller.notice, '')
  assert.equal(controller.messages.length, 1)
  const message = controller.messages[0], card = message.choices[0], button = card.buttons[0]
  const choosing = controller.choose(message.uiId, card.id, button.callback_data)
  const callback = h.clients.at(-1)
  assert.equal(callback.options.method, 'POST')
  assert.equal(callback.url, `${h.base}/api/v1/message/agent/callback`)
  const callbackPayload = JSON.parse(callback.options.extraData)
  assert.equal(callbackPayload.original_message_id, message.id)
  assert.equal(callbackPayload.original_chat_id, history.original_chat_id)
  const envelope = fixtures.cases.find(item => item.id === 'agent-callback-first').instance
  respond(h, null, { raw: JSON.stringify(envelope) })
  await choosing
  const stream = h.clients.at(-1)
  assert.notEqual(stream, callback)
  assert.equal(stream.url, `${h.base}/api/v1/message/agent/stream`)
  assert.equal(stream.options.header['X-MoviePilot-Agent-Interaction'], '1')
  const followUp = JSON.parse(stream.options.extraData)
  assert.equal(followUp.echo_user, false)
  assert.equal(followUp.original_message_id, message.id)
  assert.equal(followUp.original_chat_id, history.original_chat_id)
  assert.deepEqual(followUp.choice_selection, envelope.data.choice_selection)
  assert.equal(message.choices[0].status, 'selected')
  await controller.choose(message.uiId, card.id, button.callback_data)
  assert.equal(h.clients.filter(item => item.url.endsWith('/callback')).length, 1)
  assert.equal(h.clients.filter(item => item.url.endsWith('/stream')).length, 1)
  stream.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
  const wire = 'data: {"type":"start","session_id":"session-fixture","assistant_message_id":"server-followup"}\n\n' +
    'data: {"type":"delta","content":"合成续答","assistant_message_id":"server-followup"}\n\n' +
    'data: {"type":"done","assistant_message_id":"server-followup"}\n\n'
  stream.emit('dataReceive', new TextEncoder().encode(wire).buffer)
  stream.emit('dataEnd')
  stream.resolve(200)
  for (let index = 0; index < 8; index++) await Promise.resolve()
  const response = controller.messages.find(item => item.id === 'server-followup')
  assert.equal(response.content, '合成续答')
  assert.equal(response.status, 'done')
  assert.equal(controller.busy, false)
  assert.equal(controller.notice, '')
  assert.equal(h.clients.length, 3) // GET 历史、POST callback、POST 续流，没有 PUT。
  assert.ok(updates > 1)
})

test('真实Repo缓存的Controller在认证变更后清消息并拒绝旧对象发送', async () => {
  const h = runtime({ actualController: true }), first = h.repo.getAgentConversationController()
  const scope = first.scopeID
  first.attach(() => {})
  assert.equal(await first.send('合成提问', []), true)
  const stream = h.clients.at(-1)
  assert.equal(first.messages.length, 1)
  h.repo.setAuthToken(h.token) // 即使令牌文本相同也属于新认证代次。
  assert.deepEqual(plain(first.messages), [])
  assert.equal(first.isCurrentScope(), false)
  assert.equal(await first.send('迟到提问', []), false)
  assert.equal(stream.destroys, 1)
  assert.equal(h.clients.length, 1)
  const second = h.repo.getAgentConversationController()
  assert.notEqual(second, first)
  assert.notEqual(second.scopeID, scope)
  assert.equal(h.repo.getAgentConversationController(), second)
})

for (const success of [true, false]) test(`删除会话读取正式业务结果 ${success}，拒绝不能被当作已删除`, async () => {
  const h = runtime(), pending = h.repo.deleteAgentSession('s')
  const client = respond(h, null, { success, message: success ? '删除成功' : '删除失败' })
  assert.equal(await pending, success)
  assert.equal(client.options.method, 'DELETE')
  assert.equal(client.url, `${h.base}/api/v1/message/agent/sessions/s`)
})

test('删除会话 HTTP 失败明确拒绝，不隐藏目录中的原会话', async () => {
  const h = runtime(), pending = h.repo.deleteAgentSession('s')
  const rejection = assert.rejects(pending, /HTTP 503/)
  respond(h, null, { status: 503 })
  await rejection
})
