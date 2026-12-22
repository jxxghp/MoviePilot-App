/** 执行真实 Repository 与 Transport 方法，只替换系统 HTTP、认证持久层及 Controller 构造边界。 */
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import path from 'node:path'
import test from 'node:test'
import { root } from './agent-conversation-test-runtime.mjs'
import { agentRepositoryRuntime as runtime } from './agent-repository-test-runtime.mjs'

const fixtures = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/contracts/agent-conversation.json')))

/** 将 VM 规范对象转为当前 realm 值比较。 */
function plain(value) { return JSON.parse(JSON.stringify(value)) }

/** 以真实 HTTP 传输回调交付正式响应信封。 */
function respond(h, data, { status = 200, success = true, message = '', raw, headers = {} } = {}) {
  const client = h.clients.at(-1)
  client.answered = true
  client.resolve({ responseCode: status, result: raw ?? JSON.stringify({ success, message, data }), header: headers })
  return client
}

/** 推进真实传输及控制器的 Promise 收尾，不借助计时器猜测完成顺序。 */
async function flush() { for (let step = 0; step < 12; step++) await Promise.resolve() }

/** 把完整事件写为系统收到的 SSE 字节，仍由生产 Parser 与 Controller 处理。 */
function streamFrames(client, ...events) {
  const wire = events.map(event => `data: ${JSON.stringify(event)}\n\n`).join('')
  client.emit('dataReceive', new TextEncoder().encode(wire).buffer)
}

/** 显式走一次真实能力查询，既有服务只声明旧协议。 */
async function legacyCapability(h) {
  const probe = h.clients.at(-1)
  assert.ok(probe.url.endsWith('/message/agent/history-capabilities'))
  assert.equal(probe.options.method, 'GET')
  respond(h, { history_versions: [] })
  await flush()
  assert.equal(probe.destroys, 1)
}

test('附件使用本实例资源 Cookie，过期时续签并核对实际大小与摘要', async () => {
  const h = runtime()
  const bytes = new Uint8Array([1, 2, 3])
  const attachment = { url: 'message/agent/file/attachment', sha256: createHash('sha256').update(bytes).digest('hex'),
    ref: '', downloadUrl: '', sizeBytes: bytes.byteLength }
  const pending = h.repo.fetchAgentAttachmentBytes(attachment)
  const first = h.clients.at(-1)
  assert.equal(first.url, h.base + '/api/v1/message/agent/file/attachment')
  assert.equal(first.options.header.Authorization, undefined)
  first.resolve(401)
  await flush()
  const renewal = h.clients.at(-1)
  assert.equal(renewal.url, h.base + '/api/v1/media/source')
  assert.equal(renewal.options.header.Authorization, 'Bearer ' + h.token)
  respond(h, [], { headers: { 'Set-Cookie': 'MoviePilot=synthetic-resource; Path=/; HttpOnly' } })
  await flush()
  const retry = h.clients.at(-1)
  assert.notEqual(retry, renewal)
  assert.equal(retry.options.header.Cookie, 'MoviePilot=synthetic-resource')
  assert.equal(retry.options.header.Authorization, undefined)
  retry.emit('dataReceive', bytes.buffer)
  retry.resolve(200)
  assert.deepEqual([...new Uint8Array(await pending)], [1, 2, 3])

  const wrongHash = h.repo.fetchAgentAttachmentBytes({ ...attachment, sha256: '0'.repeat(64) }, null)
  const corrupted = h.clients.at(-1)
  corrupted.emit('dataReceive', bytes.buffer)
  corrupted.resolve(200)
  assert.equal(await wrongHash, null)
  const wrongSize = h.repo.fetchAgentAttachmentBytes(attachment, 4)
  const truncated = h.clients.at(-1)
  truncated.emit('dataReceive', bytes.buffer)
  truncated.resolve(200)
  assert.equal(await wrongSize, null)
  const requestCount = h.clients.length
  assert.equal(await h.repo.fetchAgentAttachmentBytes({ ...attachment, url: 'https://other.invalid/file' }), null)
  assert.equal(h.clients.length, requestCount)
})

/** 通过正式历史 HTTP 和两条实际 POST 流建立历史、当前与并行三种消息归属。 */
async function activeConversation() {
  const h = runtime({ actualController: true }), controller = h.repo.getAgentConversationController()
  controller.attach(() => {})
  const opening = controller.openSession('synthetic-terminal-session')
  await legacyCapability(h)
  respond(h, { session_id: 'synthetic-terminal-session', is_processing: false,
    messages: [{ id: 'historical-wire', role: 'assistant', createdAt: 1000,
      content: '历史正文保持', status: 'done' }] })
  await opening
  assert.equal(await controller.send('当前提问', []), true)
  const current = h.clients.at(-1)
  current.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
  streamFrames(current,
    { type: 'start', session_id: controller.sessionID, assistant_message_id: 'current-wire' },
    { type: 'delta', content: '当前前段', assistant_message_id: 'current-wire' },
    { type: 'thinking', status: 'running', started_at: 1001, assistant_message_id: 'current-wire' },
    { type: 'tool', tool_id: 'current-tool', tool_name: 'search', message: '当前查询', status: 'running',
      assistant_message_id: 'current-wire' })
  assert.equal(await controller.send('并行提问', []), true)
  const parallel = h.clients.at(-1)
  parallel.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
  streamFrames(parallel,
    { type: 'start', session_id: controller.sessionID, assistant_message_id: 'parallel-wire' },
    { type: 'delta', content: '并行前段', assistant_message_id: 'parallel-wire' },
    { type: 'tool', tool_id: 'parallel-tool', tool_name: 'search', message: '并行查询', status: 'running',
      assistant_message_id: 'parallel-wire' })
  return { ...h, controller, current, parallel }
}

/** 两个正式目录入口复用同一失败矩阵，仍分别执行各自真实 HTTP 方法。 */
const agentDirectoryReads = [
  { name: '会话', endpoint: 'sessions?page=1&count=30', read: repo => repo.fetchAgentSessions(),
    valid: { session_id: 'synthetic-session', title: '历史标题', message_count: 2, updated_at: '2026-12-13T10:00:00Z' },
    expected: { sessionId: 'synthetic-session', title: '历史标题', messageCount: 2, updatedAt: '2026-12-13T10:00:00Z' } },
  { name: '命令', endpoint: 'commands', read: repo => repo.fetchAgentCommands(),
    valid: { command: '/synthetic', description: '合成命令' },
    expected: { command: '/synthetic', description: '合成命令' } },
]

for (const directory of agentDirectoryReads) {
  test(`目录/${directory.name}/正式非空成功经过鉴权GET并保留展示值`, async () => {
    const h = runtime(), pending = directory.read(h.repo)
    const client = respond(h, [directory.valid])
    assert.equal(client.options.method, 'GET')
    assert.equal(client.url, `${h.base}/api/v1/message/agent/${directory.endpoint}`)
    assert.equal(client.options.header.Authorization, `Bearer ${h.token}`)
    assert.deepEqual(plain(await pending), [directory.expected])
    assert.equal(client.destroys, 1)
  })

  test(`目录/${directory.name}/合法成功空数组是真实空结果`, async () => {
    const h = runtime(), pending = directory.read(h.repo)
    respond(h, [])
    assert.deepEqual(plain(await pending), [])
    assert.equal(h.clients.at(-1).destroys, 1)
  })

  for (const [name, response] of [
    ['HTTP401', { status: 401 }], ['HTTP403', { status: 403 }], ['HTTP500', { status: 500 }],
    ['坏JSON', { raw: '{broken}' }], ['空正文', { raw: '' }],
    ['裸数组', { raw: '[]' }], ['null正文', { raw: 'null' }], ['基本类型正文', { raw: 'true' }],
    ['缺success', { raw: '{"message":"","data":[]}' }],
    ['缺message', { raw: '{"success":true,"data":[]}' }],
    ['缺data', { raw: '{"success":true,"message":""}' }],
    ['坏success', { raw: '{"success":"true","message":"","data":[]}' }],
    ['坏message', { raw: '{"success":true,"message":null,"data":[]}' }],
    ['额外信封字段', { raw: '{"success":true,"message":"","data":[],"extra":true}' }],
    ['业务拒绝', { success: false, message: '合成拒绝', data: null }],
    ['拒绝却携带数组', { success: false, message: '合成拒绝', data: [] }],
    ['成功data为null', { data: null }], ['成功data为对象', { data: {} }],
    ['旧list包装', { data: { list: [] } }], ['基本类型data', { data: '[]' }],
    ['数组条目为null', { data: [null] }], ['数组条目为数组', { data: [[]] }],
    ['数组条目为字符串', { data: ['bad'] }],
  ]) test(`目录/${directory.name}/${name}必须拒绝而非清空列表`, async () => {
    const h = runtime(), pending = directory.read(h.repo)
    const rejection = assert.rejects(pending)
    respond(h, response.data, response)
    await rejection
    assert.equal(h.clients.at(-1).destroys, 1)
  })

  test(`目录/${directory.name}/业务拒绝保留明确错误文本且下次合法空仍可成功`, async () => {
    const h = runtime(), pending = directory.read(h.repo)
    const rejection = assert.rejects(pending, /合成业务拒绝/)
    respond(h, null, { success: false, message: '合成业务拒绝' })
    await rejection
    const retry = directory.read(h.repo)
    respond(h, [])
    assert.deepEqual(plain(await retry), [])
    assert.equal(h.clients.length, 2)
  })

  test(`目录/${directory.name}/认证换代后迟到GET不能成为新账号成功目录`, async () => {
    const h = runtime(), pending = directory.read(h.repo)
    const rejection = assert.rejects(pending)
    h.repo.configure(h.base, 'synthetic-new-session', 'synthetic-new-user', false)
    respond(h, [directory.valid])
    await rejection
    assert.equal(h.clients.at(-1).destroys, 1)
  })
}

test('目录/会话/完整可空元信息与省略字段合法，未来元信息不改变UI投影', async () => {
  const h = runtime(), pending = h.repo.fetchAgentSessions()
  respond(h, [
    { id: 0, session_id: '  wire-id  ', client_session_id: null, title: null, channel: 'WebAgent',
      source: 'web-agent', user_id: 'synthetic-user', username: null, original_chat_id: null,
      message_count: 0, created_at: null, updated_at: null, future_metadata: { untouched: true } },
    { session_id: 'minimal' },
    { session_id: 'empty-values', title: '', updated_at: '', message_count: 3 },
  ])
  assert.deepEqual(plain(await pending), [
    { sessionId: '  wire-id  ', title: '新对话', messageCount: 0, updatedAt: '' },
    { sessionId: 'minimal', title: '新对话', messageCount: 0, updatedAt: '' },
    { sessionId: 'empty-values', title: '新对话', messageCount: 3, updatedAt: '' },
  ])
})

test('目录/命令/完整可选元信息保留合法pid类型，省略字段不伪造错误', async () => {
  const h = runtime(), pending = h.repo.fetchAgentCommands()
  respond(h, [
    { command: '/null', description: '', category: '其他', type: '', pid: null, future_metadata: { untouched: true } },
    { command: '/numeric', description: '数字插件', category: '', type: '', pid: 0 },
    { command: '/string', description: '字符串插件', category: '插件', type: 'plugin', pid: 'synthetic-plugin' },
    { command: 'minimal' },
  ])
  assert.deepEqual(plain(await pending), [
    { command: '/null', description: '' }, { command: '/numeric', description: '数字插件' },
    { command: '/string', description: '字符串插件' }, { command: '/minimal', description: '' },
  ])
})

for (const [name, bad] of [
  ['缺session_id', { id: 1 }], ['数字session_id', { session_id: 1 }],
  ['空session_id', { session_id: '' }], ['空白session_id', { session_id: ' \t ' }],
  ['数字title', { title: 1 }], ['对象updated_at', { updated_at: {} }],
  ['字符串message_count', { message_count: '2' }], ['小数message_count', { message_count: 1.5 }],
  ['nullmessage_count', { message_count: null }], ['字符串id', { id: '1' }], ['小数id', { id: 1.5 }],
  ...['client_session_id', 'channel', 'source', 'user_id', 'username', 'original_chat_id', 'created_at']
    .map(field => [`${field}错误类型`, { [field]: false }]),
]) test(`目录/会话/${name}原子拒绝全部条目`, async () => {
  const h = runtime(), pending = h.repo.fetchAgentSessions()
  const rejection = assert.rejects(pending)
  const row = name === '缺session_id' ? bad : { session_id: 'bad-row', ...bad }
  respond(h, [agentDirectoryReads[0].valid, row])
  await rejection
  assert.equal(h.clients.at(-1).destroys, 1)
})

for (const [name, bad] of [
  ['缺command', {}], ['旧name别名', { name: '/old' }], ['数字command', { command: 1 }],
  ['空command', { command: '' }], ['空白command', { command: ' \t ' }],
  ['null描述', { description: null }], ['对象描述', { description: {} }],
  ['null分类', { category: null }], ['数字分类', { category: 1 }],
  ['null类型', { type: null }], ['数组类型', { type: [] }],
  ['小数pid', { pid: 1.5 }], ['对象pid', { pid: {} }], ['布尔pid', { pid: true }],
]) test(`目录/命令/${name}原子拒绝全部条目`, async () => {
  const h = runtime(), pending = h.repo.fetchAgentCommands()
  const rejection = assert.rejects(pending)
  const row = name === '缺command' || name === '旧name别名' ? bad : { command: '/bad-row', ...bad }
  respond(h, [agentDirectoryReads[1].valid, row])
  await rejection
  assert.equal(h.clients.at(-1).destroys, 1)
})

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
  await legacyCapability(h)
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
  assert.equal(h.clients.length, 4) // 协商、GET 历史、POST callback、POST 续流，没有 PUT。
  assert.ok(updates > 1)
})

for (const terminal of [
  { name: '无正文done', value: { type: 'done' } },
  { name: '带正文done', value: { type: 'done', message: '不得写入的外来正文' } },
  { name: 'error', value: { type: 'error', message: '不得展示的外来失败' } },
]) for (const target of ['historical-wire', 'parallel-wire']) {
  test(`真实Repo组合的外来${terminal.name}指向${target}只提示恢复，继续消费自有工具正文和终态`, async () => {
    const h = await activeConversation(), c = h.controller
    const before = plain(c.messages)
    streamFrames(h.current, { ...terminal.value, assistant_message_id: target })
    await flush()
    assert.deepEqual(plain(c.messages), before, '外来终态不能结束当前消息或修改历史、并行消息')
    assert.equal(c.notice, '会话内容身份发生变化，请重新打开会话记录。')
    assert.equal(c.busy, true)
    assert.equal(h.current.destroys, 0, '恢复提示不能取消真实系统流')
    assert.equal(h.current.listeners.size, 2)
    assert.equal(h.parallel.destroys, 0)
    streamFrames(h.current,
      { type: 'tool', tool_id: 'current-tool', tool_name: 'search', message: '当前查询完成', status: 'done',
        assistant_message_id: 'current-wire' },
      { type: 'delta', content: '自有后段', assistant_message_id: 'current-wire' },
      { type: 'done', assistant_message_id: 'current-wire' })
    h.current.resolve(200)
    await flush()
    const own = c.messages.find(item => item.id === 'current-wire')
    assert.equal(own.content, '当前前段自有后段')
    assert.equal(own.status, 'done')
    assert.equal(own.thinking, false)
    assert.equal(own.tools[0].status, 'done')
    assert.equal(own.tools[0].message, '当前查询', '既有工具说明按合同保留，后续done只结束其状态')
    assert.deepEqual(plain(c.messages.find(item => item.id === 'historical-wire')), before[0])
    assert.deepEqual(plain(c.messages.find(item => item.id === 'parallel-wire')),
      before.find(item => item.id === 'parallel-wire'))
    assert.equal(c.busy, true, '当前done不能关闭另一并行流')
    assert.equal(h.current.destroys, 1)
    assert.equal(h.current.listeners.size, 0)
    assert.equal(h.parallel.destroys, 0)
    streamFrames(h.parallel,
      { type: 'tool', tool_id: 'parallel-tool', tool_name: 'search', message: '并行查询完成', status: 'done',
        assistant_message_id: 'parallel-wire' },
      { type: 'delta', content: '并行后段', assistant_message_id: 'parallel-wire' },
      { type: 'done', assistant_message_id: 'parallel-wire' })
    h.parallel.resolve(200)
    await flush()
    assert.equal(c.messages.find(item => item.id === 'parallel-wire').content, '并行前段并行后段')
    assert.equal(c.messages.find(item => item.id === 'parallel-wire').status, 'done')
    assert.equal(c.busy, false)
    assert.equal(c.notice, '会话内容身份发生变化，请重新打开会话记录。')
    assert.equal(h.parallel.destroys, 1)
    assert.equal(h.parallel.listeners.size, 0)
    assert.deepEqual(h.clients.map(item => [item.options.method, item.url]), [
      ['GET', `${h.base}/api/v1/message/agent/history-capabilities`],
      ['GET', `${h.base}/api/v1/message/agent/sessions/synthetic-terminal-session`],
      ['POST', `${h.base}/api/v1/message/agent/stream`],
      ['POST', `${h.base}/api/v1/message/agent/stream`],
    ], '无重试、补偿请求、自动停止或展示历史PUT')
    c.dispose()
    assert.equal(h.current.destroys, 1, '已完成句柄不能重复取消')
    assert.equal(h.parallel.destroys, 1)
  })
}

for (const ending of ['error', 'EOF']) {
  test(`真实Repo组合拒绝外来终态后仍保留所属${ending}失败语义`, async () => {
    const h = await activeConversation(), c = h.controller
    const before = plain(c.messages)
    streamFrames(h.current, { type: 'done', assistant_message_id: 'historical-wire' })
    assert.equal(c.messages.find(item => item.id === 'current-wire').status, 'streaming')
    if (ending === 'error') streamFrames(h.current,
      { type: 'error', assistant_message_id: 'current-wire', message: '所属请求执行失败' })
    h.current.resolve(200)
    await flush()
    assert.equal(c.messages.find(item => item.id === 'current-wire').status, 'error')
    assert.equal(c.messages.find(item => item.id === 'current-wire').content, '当前前段')
    assert.equal(c.messages.find(item => item.id === 'current-wire').tools[0].status, 'error')
    assert.equal(c.notice, ending === 'error' ? '所属请求执行失败' : '智能助手连接中断，请重新打开会话记录。')
    assert.equal(h.current.destroys, 1)
    assert.deepEqual(plain(c.messages.find(item => item.id === 'historical-wire')), before[0])
    assert.deepEqual(plain(c.messages.find(item => item.id === 'parallel-wire')),
      before.find(item => item.id === 'parallel-wire'))
    assert.equal(c.busy, true)
    c.dispose()
    await flush()
    assert.equal(h.current.destroys, 1)
    assert.equal(h.parallel.destroys, 1)
    assert.equal(h.clients.length, 4)
  })
}

for (const invalid of [
  { type: 'done', assistant_message_id: false },
  { type: 'error', assistant_message_id: 'historical-wire', message: { unsafe: '不得展示的坏帧' } },
  { type: 'error', assistant_message_id: 'historical-wire' },
]) test(`真实Repo组合仍拒绝结构错误${JSON.stringify(invalid)}并只终止所属流`, async () => {
  const h = await activeConversation(), c = h.controller, before = plain(c.messages)
  streamFrames(h.current, invalid)
  await flush()
  assert.equal(h.current.destroys, 1)
  assert.equal(h.current.listeners.size, 0)
  assert.equal(h.parallel.destroys, 0)
  assert.equal(c.messages.find(item => item.id === 'current-wire').status, 'error')
  assert.equal(c.messages.find(item => item.id === 'current-wire').content, '当前前段')
  assert.equal(c.notice, '智能助手响应格式无效，已停止接收本次回复。')
  assert.deepEqual(plain(c.messages.find(item => item.id === 'historical-wire')), before[0])
  assert.deepEqual(plain(c.messages.find(item => item.id === 'parallel-wire')),
    before.find(item => item.id === 'parallel-wire'))
  h.current.resolve(200)
  streamFrames(h.parallel,
    { type: 'tool', tool_id: 'parallel-tool', tool_name: 'search', message: '并行查询完成', status: 'done' },
    { type: 'delta', content: '有效后段' }, { type: 'done' })
  h.parallel.resolve(200)
  await flush()
  assert.equal(c.messages.find(item => item.id === 'parallel-wire').content, '并行前段有效后段')
  assert.equal(c.messages.find(item => item.id === 'parallel-wire').status, 'done')
  assert.equal(h.current.destroys, 1)
  assert.equal(h.parallel.destroys, 1)
  assert.equal(c.busy, true)
  const confirmation = ownedProcessingClient(h, c)
  answerOwnedProcessing(h, confirmation, { session_id: c.sessionID, is_processing: false,
    messages: h.AgentConversationCodec.encodeMessages(c.messages) })
  await flush()
  assert.equal(c.busy, false)
  assert.equal(h.clients.length, 5)
})

test('真实Repo缓存的Controller在认证变更后清消息并拒绝旧对象发送', async () => {
  const h = runtime({ actualController: true }), first = h.repo.getAgentConversationController()
  const scope = first.scopeID
  first.attach(() => {})
  const sending = first.send('合成提问', [])
  await legacyCapability(h)
  assert.equal(await sending, true)
  const stream = h.clients.at(-1)
  assert.equal(first.messages.length, 1)
  h.repo.setAuthToken(h.token) // 即使令牌文本相同也属于新认证代次。
  assert.deepEqual(plain(first.messages), [])
  assert.equal(first.isCurrentScope(), false)
  assert.equal(await first.send('迟到提问', []), false)
  assert.equal(stream.destroys, 1)
  assert.equal(h.clients.length, 2)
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

/** 按捕获的认证 owner、会话 URL 和调用游标定位 GET，不把并发 SSE 或旧认证请求误当详情。 */
function ownedProcessingClient(h, controller, afterIndex = 0) {
  const owner = { scopeID: controller.scopeID, sessionID: controller.sessionID, afterIndex }
  const url = `${h.base}/api/v1/message/agent/sessions/${encodeURIComponent(owner.sessionID)}`
  const matches = h.clients.filter((client, index) => index >= afterIndex && client.url === url &&
    client.options.method === 'GET' && !client.answered)
  assert.equal(matches.length, 1, `owner ${owner.scopeID} 的会话 GET 应唯一`)
  return { ...owner, url, client: matches[0] }
}

/** 只向原请求交付正式 HTTP 信封，迟到响应也保持它原来的 owner 和 URL。 */
function answerOwnedProcessing(h, owner, data, { status = 200, success = true, raw, headers = {} } = {}) {
  assert.equal(owner.client.url, owner.url)
  assert.equal(owner.client.options.method, 'GET')
  assert.equal(owner.client.answered, undefined)
  owner.client.answered = true
  owner.client.resolve({ responseCode: status, result: raw ?? JSON.stringify({ success, message: '', data }), header: headers })
}

/** 通过正式历史创建真实缓存 Controller，返回已经完成的初始化 GET 游标。 */
async function recoveryRepository(initial = false) {
  const h = runtime({ actualController: true }), c = h.repo.getAgentConversationController()
  c.attach(() => {})
  const opening = c.openSession('recovery-session')
  await legacyCapability(h)
  answerOwnedProcessing(h, ownedProcessingClient(h, c), {
    session_id: c.sessionID, is_processing: initial, messages: [],
  })
  await opening
  if (initial) {
    answerOwnedProcessing(h, ownedProcessingClient(h, c), { session_id: c.sessionID, is_processing: true, messages: [] })
    await flush()
  }
  return { ...h, controller: c }
}

// 实际 Repository→鉴权Transport→严格信封与codec→Controller→SSE，断流不重发POST或伪造false。
for (const initial of [false, true]) for (const failure of ['eof', 'network', 'json', 'known']) {
  test(`后台确认真实Repo/${initial}/${failure}先true再false恢复最终历史`, async () => {
    const h = await recoveryRepository(initial), c = h.controller
    try {
      const cursor = h.clients.length
      await c.send('synthetic question', [])
      const streams = h.clients.filter((client, index) => index >= cursor && client.options.method === 'POST' &&
        client.url === `${h.base}/api/v1/message/agent/stream`)
      assert.equal(streams.length, 1)
      const stream = streams[0]
      stream.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
      streamFrames(stream, { type: 'start', session_id: c.sessionID, assistant_message_id: 'own' },
        { type: 'delta', content: 'partial' }, { type: 'thinking', status: 'running' },
        { type: 'tool', tool_id: 'running', tool_name: 'search', status: 'running' })
      if (failure === 'network') stream.reject(new Error('synthetic network'))
      else if (failure === 'json') stream.emit('dataReceive', new TextEncoder().encode('data: {broken}\n\n').buffer)
      else if (failure === 'known') streamFrames(stream, { type: 'done', assistant_message_id: false })
      else stream.resolve(200)
      await flush()
      const interrupted = c.notice
      assert.notEqual(interrupted, '')
      assert.equal(c.messages.at(-1).status, 'error')
      assert.equal(c.messages.at(-1).thinking, false)
      assert.equal(c.messages.at(-1).tools[0].status, 'error')
      assert.equal(c.busy, true)
      const check = ownedProcessingClient(h, c, cursor)
      assert.equal(check.client.options.header.Authorization, `Bearer ${h.token}`)
      answerOwnedProcessing(h, check, { session_id: c.sessionID, is_processing: true, messages: [] })
      await flush()
      assert.equal(c.messages.at(-1).content, 'partial')
      assert.equal(c.busy, true)
      assert.equal(h.timers.size, 1)
      h.timers.runNext()
      await flush()
      answerOwnedProcessing(h, ownedProcessingClient(h, c, cursor), {
        session_id: c.sessionID, is_processing: false,
        messages: [{ id: 'final', role: 'assistant', createdAt: 2000, content: '权威完成', status: 'done' }],
      })
      await flush()
      assert.equal(c.busy, false)
      assert.equal(c.notice, interrupted)
      assert.equal(c.messages[0].content, '权威完成')
      assert.equal(h.timers.size, 0)
      assert.equal(h.clients.filter(client => client.options.method === 'POST').length, 1)
      assert.equal(h.clients.filter(client => client.url.endsWith('/history-capabilities')).length, 1)
      assert.equal(h.clients.filter(client => client.options.method === 'GET').length, initial ? 5 : 4)
      assert.equal(h.clients.every(client => client.url.endsWith('/history-capabilities') || client.url === `${h.base}/api/v1/message/agent/stream` ||
        client.url === `${h.base}/api/v1/message/agent/sessions/${c.sessionID}`), true)
      assert.equal(h.clients.some(client => client.url.endsWith('/stop') || client.url.endsWith('/display')), false)
    } finally { c.dispose(); assert.equal(h.timers.size, 0) }
  })
}

for (const bad of [
  { name: 'HTTP500', status: 500 }, { name: '业务拒绝', success: false }, { name: '坏JSON', raw: '{broken' },
  { name: '缺processing', data: { session_id: 'recovery-session', messages: [] } },
  { name: '错processing', data: { session_id: 'recovery-session', messages: [], is_processing: 'false' } },
  { name: '错会话', data: { session_id: 'other', messages: [], is_processing: false } },
]) test(`后台确认真实Repo/${bad.name}保留未知状态后重试`, async () => {
  const h = await recoveryRepository(false), c = h.controller
  try {
    const cursor = h.clients.length
    await c.send('synthetic question', [])
    const stream = h.clients.find((client, index) => index >= cursor && client.options.method === 'POST')
    stream.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
    streamFrames(stream, { type: 'delta', content: '部分正文' })
    stream.resolve(200)
    await flush()
    const check = ownedProcessingClient(h, c, cursor), before = plain(c.messages), notice = c.notice
    answerOwnedProcessing(h, check, bad.data ?? null, bad)
    await flush()
    assert.deepEqual(plain(c.messages), before)
    assert.equal(c.notice, notice)
    assert.equal(c.busy, true)
    assert.match(c.processingNotice, /失败/)
    assert.equal(h.timers.size, 1)
    h.timers.runNext()
    await flush()
    answerOwnedProcessing(h, ownedProcessingClient(h, c, cursor), {
      session_id: c.sessionID, is_processing: false, messages: h.AgentConversationCodec.encodeMessages(c.messages),
    })
    await flush()
    assert.equal(c.busy, false)
    assert.deepEqual(plain(c.messages), before)
    assert.equal(c.notice, notice)
  } finally { c.dispose() }
})

// 同值令牌重新认证仍更换 owner，旧GET及Set-Cookie不能越过生产Transport代次。
test('后台确认真实Repo/认证变更后旧GET与Cookie不能污染新Controller', async () => {
  const h = await recoveryRepository(false), first = h.controller
  try {
    const cursor = h.clients.length
    await first.send('old question', [])
    const stream = h.clients.find((client, index) => index >= cursor && client.options.method === 'POST')
    stream.resolve(200)
    await flush()
    const old = ownedProcessingClient(h, first, cursor)
    h.repo.setAuthToken(h.token)
    const fresh = h.repo.getAgentConversationController()
    fresh.attach(() => {})
    const freshCursor = h.clients.length
    const reading = fresh.openSession(old.sessionID)
    await legacyCapability(h)
    answerOwnedProcessing(h, old, { session_id: old.sessionID, is_processing: true,
      messages: [{ id: 'stale', role: 'assistant', createdAt: 1, content: '旧认证' }] },
      { headers: { 'Set-Cookie': 'CF_Authorization=synthetic-old; Path=/' } })
    await flush()
    const current = ownedProcessingClient(h, fresh, freshCursor)
    assert.notEqual(current.scopeID, old.scopeID)
    assert.equal(current.client.options.header.Cookie, undefined)
    answerOwnedProcessing(h, current, { session_id: fresh.sessionID, is_processing: false,
      messages: [{ id: 'fresh', role: 'assistant', createdAt: 2, content: '新认证' }] })
    await reading
    assert.equal(fresh.busy, false)
    assert.equal(fresh.messages[0].id, 'fresh')
    assert.deepEqual(plain(first.messages), [])
    assert.equal(h.timers.size, 0)
    fresh.dispose()
  } finally { first.dispose() }
})

// 服务端真实 steering 响应头不能清除已需要确认的后台状态；控制回执只关闭自身HTTP。
for (const terminal of ['done', 'error', 'eof']) test(`后台确认真实Repo/ACK${terminal}保持恢复需求`, async () => {
  const h = await recoveryRepository(true), c = h.controller
  try {
    const cursor = h.clients.length
    await c.send('补充输入', [])
    const stream = h.clients.find((client, index) => index >= cursor && client.options.method === 'POST')
    stream.emit('headersReceive', { 'Content-Type': 'text/event-stream', 'X-MoviePilot-Agent-Control': 'steering' })
    streamFrames(stream, { type: 'start', session_id: c.sessionID, assistant_message_id: 'ack-wire' })
    if (terminal !== 'eof') streamFrames(stream, terminal === 'done' ? { type: terminal, assistant_message_id: 'ack-wire' }
      : { type: terminal, assistant_message_id: 'ack-wire', message: '补充失败' })
    stream.resolve(200)
    await flush()
    assert.equal(c.busy, true)
    assert.equal(c.messages.filter(item => item.role === 'assistant').length, 0)
    const owner = ownedProcessingClient(h, c, cursor)
    answerOwnedProcessing(h, owner, { session_id: c.sessionID, is_processing: false, messages: [] })
    await flush()
    assert.equal(c.busy, false)
    assert.equal(h.clients.filter(client => client.options.method === 'POST').length, 1)
    assert.equal(h.clients.some(client => client.url.endsWith('/stop') || client.url.endsWith('/display')), false)
  } finally { c.dispose() }
})

// 在途 quiet GET 必须被新发送撤销，旧 false 不能盖过新正文，也不能让新普通流的完成跳过恢复。
test('后台确认真实Repo/新流期间旧GET不提交且HTTP尾后才重查', async () => {
  const h = await recoveryRepository(false), c = h.controller
  try {
    const firstCursor = h.clients.length
    await c.send('first', [])
    const first = h.clients.find((client, index) => index >= firstCursor && client.options.method === 'POST')
    first.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
    streamFrames(first, { type: 'delta', content: 'first partial' })
    first.resolve(200)
    await flush()
    const old = ownedProcessingClient(h, c, firstCursor)
    const nextCursor = h.clients.length
    await c.send('second', [])
    const second = h.clients.find((client, index) => index >= nextCursor && client.options.method === 'POST')
    second.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
    streamFrames(second, { type: 'delta', content: 'second before' })
    const before = plain(c.messages)
    answerOwnedProcessing(h, old, { session_id: c.sessionID, is_processing: false,
      messages: [{ id: 'stale', role: 'assistant', createdAt: 1, content: '旧快照' }] })
    await flush()
    assert.deepEqual(plain(c.messages), before)
    assert.equal(c.busy, true)
    assert.equal(h.clients.length, nextCursor + 1)
    streamFrames(second, { type: 'delta', content: ' second after' }, { type: 'done' })
    assert.equal(h.clients.length, nextCursor + 1)
    second.resolve(200)
    await flush()
    assert.equal(c.messages.at(-1).content, 'second before second after')
    const next = ownedProcessingClient(h, c, nextCursor)
    answerOwnedProcessing(h, next, { session_id: c.sessionID, is_processing: false,
      messages: h.AgentConversationCodec.encodeMessages(c.messages) })
    await flush()
    assert.equal(c.busy, false)
    assert.equal(c.messages.at(-1).content, 'second before second after')
    assert.equal(h.clients.filter(client => client.options.method === 'POST').length, 2)
    assert.equal(h.clients.some(client => client.url.endsWith('/stop') || client.url.endsWith('/display')), false)
  } finally { c.dispose() }
})

// 真实 Repository 验证 stop=false 后要等新的权威详情，并同步刚完成的最终消息。
for (const stopped of [true, false, 'failure']) test(`后台确认真实Repo/stop${stopped}拒绝旧GET并准确表达结果`, async () => {
  const h = await recoveryRepository(false), c = h.controller
  try {
    const cursor = h.clients.length
    await c.send('question', [])
    const stream = h.clients.find((client, index) => index >= cursor && client.options.method === 'POST')
    stream.resolve(200)
    await flush()
    const old = ownedProcessingClient(h, c, cursor), before = plain(c.messages)
    const stopping = c.stop()
    const stops = h.clients.filter(client => client.options.method === 'POST' && client.url.endsWith('/stop'))
    assert.equal(stops.length, 1)
    assert.equal(c.busy, true)
    stops[0].resolve({ responseCode: stopped === 'failure' ? 503 : 200,
      result: JSON.stringify({ success: true, message: '', data: { stopped: stopped === true } }), header: {} })
    await stopping
    answerOwnedProcessing(h, old, { session_id: c.sessionID, is_processing: true,
      messages: [{ id: 'stale', role: 'assistant', createdAt: 1, content: '旧快照' }] })
    await flush()
    assert.deepEqual(plain(c.messages), before)
    if (stopped === false) {
      assert.equal(c.busy, true)
      assert.equal(c.processingNotice, '后台任务状态待确认。')
      assert.equal(c.notice, '当前没有可停止的后台任务，正在确认最新记录。')
      const current = ownedProcessingClient(h, c, cursor)
      assert.notEqual(current.client, old.client)
      answerOwnedProcessing(h, current, {
        session_id: c.sessionID,
        is_processing: false,
        messages: [{ id: 'final', role: 'assistant', createdAt: 2, content: '服务端已完成的最终答复', status: 'done' }],
      })
      await flush()
      assert.equal(c.messages[0].id, 'final')
      assert.equal(c.messages[0].content, '服务端已完成的最终答复')
      assert.deepEqual(plain(c.messages.slice(1)), before)
      assert.equal(c.unconfirmedStart, before[0].uiId)
      assert.equal(c.notice, '当前没有可停止的后台任务，已同步最新记录。')
    } else if (stopped === 'failure') {
      assert.equal(c.busy, true)
      assert.match(c.notice, /停止请求失败/)
      answerOwnedProcessing(h, ownedProcessingClient(h, c, cursor), {
        session_id: c.sessionID, is_processing: false, messages: h.AgentConversationCodec.encodeMessages(c.messages),
      })
      await flush()
    } else assert.equal(c.notice, '已停止后台任务。')
    assert.equal(c.busy, false)
    assert.equal(h.timers.size, 0)
    assert.equal(h.clients.filter(client => client.url.endsWith('/stop')).length, 1)
    assert.equal(h.clients.filter(client => client.options.method === 'POST').length, 2)
    assert.equal(h.clients.some(client => client.url.endsWith('/display')), false)
  } finally { c.dispose() }
})

// stop HTTP 必须绑定发起时Controller代次，A→B→A后只有新详情可确认后台结果。
for (const outcome of [true, false, 'failure']) test(`后台确认真实Repo/迟到stop${outcome}不写回新A代次`, async () => {
  const h = await recoveryRepository(false), c = h.controller
  try {
    const originalSession = c.sessionID
    const stopping = c.stop()
    const stopClient = h.clients.find(client => client.url.endsWith('/stop'))
    const openingB = c.openSession('B')
    answerOwnedProcessing(h, ownedProcessingClient(h, c), { session_id: 'B', is_processing: false, messages: [] })
    await openingB
    const openingA = c.openSession(originalSession)
    answerOwnedProcessing(h, ownedProcessingClient(h, c), { session_id: originalSession, is_processing: false,
      messages: [{ id: 'fresh-A', role: 'assistant', createdAt: 2, content: '新A消息' }] })
    await openingA
    const before = plain(c.messages), cursor = h.clients.length
    stopClient.resolve({ responseCode: outcome === 'failure' ? 503 : 200,
      result: JSON.stringify({ success: true, message: '', data: { stopped: outcome === true } }), header: {} })
    await stopping
    await flush()
    assert.equal(c.notice, '')
    assert.deepEqual(plain(c.messages), before)
    assert.equal(c.busy, true)
    assert.match(c.processingNotice, /待确认/)
    const current = ownedProcessingClient(h, c, cursor)
    answerOwnedProcessing(h, current, { session_id: c.sessionID, is_processing: false,
      messages: h.AgentConversationCodec.encodeMessages(c.messages) })
    await flush()
    assert.equal(c.busy, false)
    assert.equal(c.notice, '')
    assert.deepEqual(plain(c.messages), before)
    assert.equal(h.clients.filter(client => client.url.endsWith('/stop')).length, 1)
  } finally { c.dispose() }
})

for (const interrupted of [true, false]) test(`旧服务非空历史保留本地轮次，断流=${interrupted}`, async t => {
  const h = runtime({ actualController: true }), c = h.repo.getAgentConversationController()
  c.attach(() => {})
  t.after(() => c.dispose())
  const saved = { id: 'saved', role: 'assistant', content: '已保存', createdAt: 1, status: 'done' }
  const opening = c.openSession('retained')
  await legacyCapability(h)
  respond(h, { session_id: 'retained', is_processing: false, messages: [saved] })
  await opening
  await c.send('重复正文', [])
  const stream = h.clients.at(-1)
  stream.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
  streamFrames(stream, { type: 'start', session_id: c.sessionID, assistant_message_id: 'answer' },
    { type: 'delta', content: '流式内容' })
  const local = c.messages.slice(1)
  if (interrupted) stream.reject(new Error('synthetic disconnect'))
  else { streamFrames(stream, { type: 'done' }); stream.resolve(200) }
  await flush()
  const read = interrupted ? undefined : c.openSession(c.sessionID)
  assert.equal(h.clients.at(-1).options.method, 'GET')
  respond(h, { session_id: c.sessionID, is_processing: interrupted, messages: [saved] })
  await read
  await flush()
  assert.equal(c.messages.length, 3)
  assert.equal(c.messages[1], local[0])
  assert.equal(c.messages[2], local[1])
  assert.equal(c.unconfirmedStart, local[0].uiId)
  assert.equal(c.busy, interrupted)
  const refresh = c.openSession(c.sessionID)
  const persisted = [saved, { id: 'different', role: 'user', content: '重复正文', createdAt: 2 },
    { ...saved, id: 'answer', content: '完整答复' }]
  respond(h, { session_id: c.sessionID, is_processing: false, messages: persisted })
  await refresh
  assert.deepEqual(plain(c.messages.map(row => row.content)), ['已保存', '重复正文', '完整答复', '重复正文'])
  assert.equal(c.messages[2].uiId, local[1].uiId)
  assert.equal(c.messages[3], local[0])
  const before = plain(c.messages)
  for (const messages of [[saved, saved], [{ ...saved, id: local[0].id }]]) {
    const invalid = c.openSession(c.sessionID, true)
    respond(h, { session_id: c.sessionID, is_processing: false, messages })
    await invalid
    assert.deepEqual(plain(c.messages), before)
    assert.match(c.notice, /身份/)
  }
  const only = c.openSession(c.sessionID, true)
  respond(h, { session_id: c.sessionID, is_processing: false, messages: persisted })
  await only
  assert.deepEqual(plain(c.messages.map(row => row.id)), ['saved', 'different', 'answer'])
  assert.equal(c.unconfirmedStart, '')
  assert.equal(h.clients.filter(client => client.options.method !== 'GET').length, 1)
})
