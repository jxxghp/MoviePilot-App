/** 在生产 ArkTS 解析器与归约器执行共享协议及恢复序列，主机测试不替代设备交互。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import test from 'node:test'
import { conversationRuntime, root, plain } from './agent-conversation-test-runtime.mjs'
import { agentRepositoryRuntime } from './agent-repository-test-runtime.mjs'

const text = fs.readFileSync(path.join(root, 'shared/fixtures/contracts/agent-conversation-v2.json'), 'utf8')
const fixture = JSON.parse(text)
const { AgentConversationCodec: codec, AgentHistoryProtocol: protocol, AgentConversationCallbacks: callbacks,
  AgentConversationAdapter: Adapter } = conversationRuntime()
const epoch = '00000000-0000-4000-8000-000000000001'
const client = '00000000-0000-4000-8000-000000000002'
const server = '00000000-0000-4000-8000-000000000003'
const other = '00000000-0000-4000-8000-000000000004'
const header = 'X-MoviePilot-Agent-History'
const version = { [header.toLowerCase()]: '2' }

/** 直接取原始数值词法，不能通过 JSON.stringify 把 2.0 改为 2。 */
function rawInstance(id) {
  const start = text.indexOf('"instance":', text.indexOf('"id": "' + id + '"')) + '"instance":'.length
  return text.slice(start, text.indexOf(',\n      "valid":', start))
}

/** 构造与后端相同的快照元信息。 */
function metadata(revision, receipts = []) {
  return { version: 2, display_epoch: epoch, display_revision: revision, turn_receipts: receipts }
}

const types = ['HistoryQuery', 'Capabilities', 'TurnReceipt', 'HistoryMeta', 'SessionDetail', 'Turn',
  'CommittedTurn', 'Event', 'SSEFrame', 'CallbackResponse']
const cases = fixture.cases.filter(row => types.includes(row.schema.split('/').at(-1)))
test('历史协议覆盖全部接收端样例与恢复序列', () => {
  assert.equal(cases.length, 60)
  assert.equal(fixture.sequences.length, 12)
})
for (const row of cases) test('历史协议 ' + row.id, () => {
  const value = row.instance, key = row.schema.split('/').at(-1), modern = row.schema.startsWith('agent-conversation-v2')
  const raw = rawInstance(row.id)
  assert.deepEqual(JSON.parse(raw), value)
  const decode = () => {
    if (['Capabilities', 'HistoryMeta', 'SessionDetail', 'CallbackResponse'].includes(key)) protocol.checkVersionTokens(raw)
    switch (key) {
      case 'Capabilities': return protocol.supports(value)
      case 'HistoryQuery': return protocol.checkQuery(value.client_turn_id ?? [])
      case 'TurnReceipt': return protocol.metadata(metadata('12', [value]), [value.client_turn_id])
      case 'HistoryMeta': return protocol.metadata(value, value.turn_receipts.map(item => item.client_turn_id))
      case 'SessionDetail': return codec.history(value, modern ? value.history_meta?.turn_receipts.map(item => item.client_turn_id) ?? [] : undefined)
      case 'Turn': case 'CommittedTurn': return codec.validateEvent('start', { type: 'start', session_id: 's', turn: value }, true)
      case 'Event': case 'SSEFrame': return codec.validateEvent(value.data?.type ?? value.type ?? value.event, value.data ?? value, modern)
      case 'CallbackResponse': return callbacks.decodeVersioned(value, client, epoch, '10')
      default: assert.fail(key)
    }
  }
  if (row.valid) assert.doesNotThrow(decode)
  else assert.throws(decode)
})

/** 保留初始 UI 身份，消息内容严格走共享解析。 */
function fromRow(row) { return { ...codec.message(row.message), uiId: row.ui_id } }

for (const sequence of fixture.sequences) test('恢复序列 ' + sequence.id, () => {
  const { initial, actions } = sequence
  const legacy = actions[0].kind === 'legacy_history'
  const owner = new Map(initial.pending_turns.flatMap(turn => turn.message_ui_ids.map(id => [id, turn.client_turn_id])))
  const saved = initial.messages.filter(row => !owner.has(row.ui_id)).map(fromRow)
  const adapter = new Adapter(initial.scope_id, initial.session_id, saved)
  if (!legacy) assert.ok(adapter.prepareHistory({ session_id: initial.session_id, messages: saved, is_processing: false,
    historyMeta: { epoch: initial.display_epoch, revision: initial.display_revision, receipts: [] } }))
  const pending = initial.messages.filter(row => owner.has(row.ui_id)).map(row => ({ ...fromRow(row), localTurnID: owner.get(row.ui_id) }))
  adapter.resumePending(pending)
  adapter.messages.unshift(...saved)
  for (const turn of initial.pending_turns) {
    const ids = turn.message_ui_ids
    const context = adapter.registerRequest(turn.client_turn_id, ids.at(-1), ids[0])
    if (!legacy) adapter.beginTurn(context, turn.client_turn_id, false)
    adapter.failRequest('断流', context)
  }
  for (const step of actions) {
    const { expected } = step
    const query = legacy ? undefined : step.requested_client_turn_ids
    if (adapter.history?.hasPending) assert.deepEqual(plain(adapter.history.query()), query)
    const history = codec.history(step.value, query)
    const result = adapter.restoreHistory(history, adapter.beginHistoryRead())
    const outstanding = legacy ? [...new Set(adapter.pendingRows().map(row => row.localTurnID))] : plain(adapter.history.query())
    const outcome = result.kind === 'ignored' ? 'ignored_stale' : result.kind === 'recoveryRequired' ? 'conflict' :
      outstanding.length === 0 ? 'applied' : legacy ? 'legacy_unconfirmed' : 'unconfirmed'
    assert.equal(outcome, expected.outcome)
    assert.equal(result.historyFeedback ?? 'none', expected.feedback_code)
    assert.deepEqual(outstanding, expected.pending_client_turn_ids)
    assert.equal(adapter.history?.epoch ?? initial.display_epoch, expected.display_epoch)
    assert.equal(adapter.history?.revision ?? initial.display_revision, expected.display_revision)
    assert.deepEqual(plain(adapter.messages.map(row => row.uiId)), expected.messages.map(row => row.ui_id))
    assert.deepEqual(plain(codec.encodeMessages(adapter.messages)), plain(codec.encodeMessages(expected.messages.map(fromRow))))
  }
})

/** 在真实仓库、传输、控制器间只替换平台 HTTP 客户端，允许指定错误的完成顺序。 */
function session(t) {
  const h = agentRepositoryRuntime({ actualController: true })
  const c = h.repo.getAgentConversationController()
  c.attach(() => {})
  t.after(() => c.dispose())
  return { ...h, c }
}

/** 让 HTTP、控制器和调度器的当前 Promise 链完成，不触碰受控计时器。 */
async function flush() { await new Promise(resolve => setImmediate(resolve)) }

/** 断言最后一次系统请求的端点、方法、版本与登录实例归属。 */
function request(h, method, suffix, modern = true) {
  const last = h.clients.at(-1)
  assert.equal(last.url, h.base + '/api/v1/message/agent/' + suffix)
  assert.equal(last.options.method, method)
  assert.equal(last.options.header.Authorization, 'Bearer ' + h.token)
  assert.equal(last.options.header[header], modern ? '2' : undefined)
  return last
}

/** 从系统 HTTP 层交付原始响应，仓库负责响应头、版本与业务信封检查。 */
async function answer(http, data, headers = version, status = 200) {
  http.resolve({ responseCode: status, header: headers, result: JSON.stringify({ success: true, message: '', data }) })
  await flush()
}

/** 声明版本 2，不允许协商时预先带入版本头。 */
async function enable(h) { await answer(request(h, 'GET', 'history-capabilities', false), { history_versions: [2] }, {}) }

/** 同一展示版本的正文与轮次回执一起交付。 */
function detail(revision, messages = [], receipts = [], alias = 'seed') {
  return { session_id: 's', client_session_id: alias, messages, is_processing: false, history_meta: metadata(revision, receipts) }
}

/** 构造可追溯的用户或助手正文。 */
function message(id, role, content) { return { id, role, content, createdAt: 0, status: 'done' } }

/** 从实际提交负载读取并验证客户端生成的 UUID。 */
function input(http) {
  const body = JSON.parse(http.options.extraData)
  assert.equal(body.session_id, 's')
  assert.equal(body.expected_display_epoch, epoch)
  return protocol.uuid(body.client_turn_id)
}

/** 真实 SSE 字节交给生产解析器。 */
function frames(http, ...events) {
  http.emit('dataReceive', new TextEncoder().encode(events.map(event => 'data: ' + JSON.stringify(event) + '\n\n').join('')).buffer)
}

/** 生成尚未映射到展示记录的普通输入。 */
function accepted(id, serverID = server) {
  return { client_turn_id: id, server_turn_id: serverID, display_state: 'accepted', message_ids: [], commit_revision: null }
}

/** 只有历史提交或明确的选择回执可以使用此形状。 */
function committed(id, ids, revision, serverID = server) {
  return { ...accepted(id, serverID), display_state: 'committed', message_ids: ids, commit_revision: revision }
}

/** 指定临时映射，不能以首帧代替历史确认。 */
function turn(id, wire, revision = '0', serverID = server) {
  return { ...accepted(id, serverID), display_epoch: epoch, display_revision: revision, replayed: false, input_message_id: wire }
}

for (const variant of ['ok', 'old', 'changed', 'owner', 'switch']) {
  test('渠道接续只使用当前账号的新 Web 会话 ' + variant, async t => {
    const h = session(t)
    h.repo.agentAccountID = () => '42'
    const opening = h.c.openSession('telegram')
    await enable(h)
    const rows = [message('m', 'user', '渠道问题')]
    const source = { ...detail('7', rows), session_id: 'telegram', channel: 'Telegram', user_id: '42' }
    const permission = variant === 'old' ? version : { ...version, 'X-MoviePilot-Agent-Continue': '1' }
    await answer(request(h, 'GET', 'sessions/telegram'), source, permission)
    await opening
    assert.equal(h.c.readOnly, true)
    assert.equal(await h.c.send('不能直接发送', []), false)
    assert.equal(h.c.canContinueChannel, variant !== 'old')
    const copying = h.c.continueChannel()
    assert.equal(await h.c.continueChannel(), false)
    if (variant === 'old') {
      assert.equal(await copying, false)
      assert.equal(h.clients.length, 2)
      return
    }
    const prepare = request(h, 'POST', 'sessions/prepare')
    const body = JSON.parse(prepare.options.extraData)
    assert.deepEqual(body.continue_from, { session_id: 'telegram', display_epoch: epoch, display_revision: '7' })
    const copied = { ...detail('1', rows, [], body.session_id), session_id: 'web-agent:42:copy',
      user_id: variant === 'owner' ? '99' : '42', channel: 'WebAgent' }
    copied.history_meta.display_epoch = other
    if (variant === 'switch') h.c.newSession()
    const current = h.c.sessionID
    await answer(prepare, copied, version, variant === 'changed' ? 409 : 200)
    assert.equal(await copying, variant === 'ok')
    assert.equal(h.clients.length, 3)
    if (variant !== 'ok') {
      assert.equal(h.c.sessionID, current)
      assert.equal(h.c.readOnly, variant !== 'switch')
      return
    }
    assert.equal(h.c.canContinueChannel, false)
    assert.equal(h.c.readOnly, false)
    assert.equal(h.c.messages[0].content, '渠道问题')
    assert.equal(await h.c.send('继续', []), true)
    const payload = JSON.parse(request(h, 'POST', 'stream').options.extraData)
    assert.equal(payload.session_id, copied.session_id)
    assert.equal(payload.expected_display_epoch, other)
    assert.equal(payload.original_chat_id, undefined)
  })
}

/** 新会话使用自有种子，服务端返回规范会话身份。 */
async function start(t, text = '问题') {
  const h = session(t), seed = h.c.sessionID
  const sending = h.c.send(text, [])
  await enable(h)
  const prepare = request(h, 'POST', 'sessions/prepare')
  assert.deepEqual(JSON.parse(prepare.options.extraData), { session_id: seed })
  await answer(prepare, detail('0', [], [], seed))
  assert.equal(await sending, true)
  const stream = request(h, 'POST', 'stream')
  const id = input(stream)
  return { ...h, stream, id, seed }
}

/** 由正常系统响应头授权流式分帧，控制通道单独指定。 */
function headers(http, control = '') {
  http.emit('headersReceive', { ...version, 'content-type': 'text/event-stream', 'X-MoviePilot-Agent-Control': control })
}

for (const partial of [false, true]) test('新会话断线保留本地输入，复查别名只 GET，部分回复=' + partial, async t => {
  const h = await start(t), { c, stream, id, seed } = h
  if (partial) {
    headers(stream)
    frames(stream, { type: 'start', session_id: 's', assistant_message_id: 'a', turn: turn(id, 'u') }, { type: 'delta', content: '部分' })
  }
  const local = plain(c.messages.map(row => row.uiId))
  stream.reject(new Error('EOF'))
  await flush()
  const path = 'sessions/s?client_turn_id=' + id
  const receipt = partial ? accepted(id) : { client_turn_id: id, display_state: 'unknown' }
  await answer(request(h, 'GET', path), detail('1', [message('h', 'assistant', '此前历史')], [receipt], seed))
  assert.equal(c.pendingReceipts, true)
  assert.deepEqual(plain(c.messages.map(row => row.content)), partial ? ['此前历史', '问题', '部分'] : ['此前历史', '问题'])
  assert.equal(h.timers.size, partial ? 1 : 0)
  c.newSession()
  assert.deepEqual(plain(c.pendingSessions), ['s'])
  const read = c.openSession(seed)
  await answer(request(h, 'GET', path), detail('2', [message('u', 'user', '问题'), message('a', 'assistant', '完整')],
    [committed(id, ['u', 'a'], '2')], seed))
  await read
  assert.equal(c.sessionID, 's')
  assert.equal(c.pendingReceipts, false)
  assert.deepEqual(plain(c.messages.map(row => row.uiId).slice(0, local.length)), local)
  assert.deepEqual(plain(c.messages.map(row => row.content)), ['问题', '完整'])
  assert.deepEqual(h.clients.map(item => item.options.method), ['GET', 'POST', 'POST', 'GET', 'GET'])
  assert.equal(h.timers.size, 0)
})

test('补充应用早于 ACK，双轮次重复查询按输入顺序，提交后一次合并', async t => {
  const h = await start(t), { c, stream, id } = h
  headers(stream)
  frames(stream, { type: 'start', session_id: 's', assistant_message_id: 'a', turn: turn(id, 'u') })
  assert.equal(await c.send('补充', []), true)
  const ack = request(h, 'POST', 'stream'), second = input(ack)
  assert.notEqual(id, second)
  const ui = c.messages.at(-1).uiId
  frames(stream, { type: 'steering', status: 'applied', message_id: 'track', assistant_message_id: 'a',
    display_message: message('v', 'user', '补充'), continuation_message_id: 'b', turn: turn(second, 'v', '0', other) })
  assert.deepEqual(plain(c.messages.map(row => row.id)), ['u', 'a', 'v', 'b'])
  headers(ack, 'steering')
  frames(ack, { type: 'start', session_id: 's', turn: turn(second, undefined, '0', other) },
    { type: 'steering', status: 'queued', message_id: 'track', turn: turn(second, undefined, '0', other) }, { type: 'done' })
  ack.resolve(200)
  frames(stream, { type: 'delta', content: '继续' }, { type: 'done' })
  stream.resolve(200)
  await flush()
  assert.equal(c.messages.at(-1).content, '继续')
  assert.equal(c.messages[2].uiId, ui)
  const read = request(h, 'GET', 'sessions/s?client_turn_id=' + id + '&client_turn_id=' + second)
  await answer(read, detail('1', plain(codec.encodeMessages(c.messages)), [committed(id, ['u', 'a'], '1'), committed(second, ['v', 'b'], '1', other)]))
  assert.equal(c.pendingReceipts, false)
  assert.equal(c.busy, false)
  assert.equal(c.messages[2].uiId, ui)
  assert.deepEqual(h.clients.map(http => http.options.method), ['GET', 'POST', 'POST', 'POST', 'GET'])
})

for (const selection of ['selection', 'foreign', undefined]) test('回调续流校验本次选择 ' + selection, async t => {
  const h = session(t), { c } = h
  const opening = c.openSession('s')
  await enable(h)
  const card = { ...message('a', 'assistant', '卡片'), choices: [{ id: 'choice-fixture', buttons: [{ label: '保留', callback_data: 'keep' }] }] }
  await answer(request(h, 'GET', 'sessions/s'), detail('1', [card]))
  await opening
  const choosing = c.choose('a', 'choice-fixture', 'keep')
  const feedback = request(h, 'POST', 'callback'), key = input(feedback)
  const data = plain(fixture.cases.find(row => row.id === 'agent-v2-callback-modern-response').instance.data)
  data.session_id = 's'
  data.selection_message_id = 'selection'
  data.history_meta = metadata('2', [committed(key, ['selection'], '2')])
  await answer(feedback, data)
  await choosing
  const stream = request(h, 'POST', 'stream'), id = input(stream)
  assert.notEqual(key, id)
  assert.equal('selection_message_id' in JSON.parse(stream.options.extraData), false)
  headers(stream)
  frames(stream, { type: 'start', session_id: 's', assistant_message_id: 'reply', turn: turn(id, selection, '2', other) },
    { type: 'delta', content: '续流正文' }, { type: 'done' })
  stream.resolve(200)
  await flush()
  assert.equal(c.messages.some(row => row.id === 'reply' && row.content === '续流正文'), selection !== 'foreign')
  assert.equal(c.messages.some(row => row.role === 'user'), false)
  request(h, 'GET', 'sessions/s?client_turn_id=' + id)
  assert.deepEqual(h.clients.map(item => item.options.method), ['GET', 'GET', 'POST', 'POST', 'GET'])
})

for (const headers of [{}, { [header]: '1' }, { [header]: '2', ...version }]) {
  test('拒绝缺失、错误或重复的历史确认头 ' + JSON.stringify(headers), async t => {
    const h = await start(t)
    frames(h.stream, { type: 'start', session_id: 's', assistant_message_id: 'a', turn: turn(h.id, 'u') },
      { type: 'delta', content: '不应交付' })
    h.stream.emit('headersReceive', { ...headers, 'Content-Type': 'text/event-stream' })
    await flush()
    assert.equal(h.stream.destroys, 1)
    assert.deepEqual(plain(h.c.messages.map(row => row.content)), ['问题'])
    const read = request(h, 'GET', 'sessions/s?client_turn_id=' + h.id)
    await answer(read, detail('1', [message('hidden', 'assistant', '不应交付')], [accepted(h.id)]), headers)
    assert.equal(h.c.pendingReceipts, true)
    assert.deepEqual(plain(h.c.messages.map(row => row.content)), ['问题'])
    assert.equal(h.clients.length, 4)
  })
}

for (const change of ['session', 'detach', 'auth']) test('准备期间撤销归属 ' + change, async t => {
  const h = session(t), id = h.c.sessionID
  const sending = h.c.send('第一条', [])
  await enable(h)
  const prepare = request(h, 'POST', 'sessions/prepare')
  assert.equal(await h.c.send('第二条', []), false)
  if (change === 'session') h.c.newSession()
  else if (change === 'detach') h.c.detach()
  else h.repo.setAuthToken(h.token)
  await answer(prepare, detail('0', [], [], id))
  assert.equal(await sending, false)
  assert.equal(h.clients.length, 2)
  assert.equal(h.c.messages.length, 0)
  assert.equal(h.c.loading, false)
})

test('旧会话 GET 失败不能触发有副作用的准备或降级重试', async t => {
  const h = session(t), reading = h.c.openSession('deleted')
  await enable(h)
  await answer(request(h, 'GET', 'sessions/deleted'), null, {}, 404)
  await reading
  const sending = h.c.send('试发', [])
  await answer(request(h, 'GET', 'sessions/deleted'), null, {}, 404)
  assert.equal(await sending, false)
  assert.deepEqual(h.clients.map(item => item.options.method), ['GET', 'GET', 'GET'])
})

test('无气泡回调离页只查询身份，未知反馈允许明确放弃，不启动续流', async t => {
  const h = session(t), { c } = h, opening = c.openSession('s')
  await enable(h)
  const card = { ...message('a', 'assistant', '选择'), choices: [{ id: 'c', buttons: [{ label: '继续', callback_data: 'cb' }] }] }
  await answer(request(h, 'GET', 'sessions/s'), detail('1', [card]))
  await opening
  const choosing = c.choose('a', 'c', 'cb'), feedback = request(h, 'POST', 'callback'), id = input(feedback)
  c.detach()
  c.attach(() => {})
  const path = 'sessions/s?client_turn_id=' + id
  const unknown = { client_turn_id: id, display_state: 'unknown' }
  await answer(request(h, 'GET', path), detail('1', [card], [unknown]))
  await answer(feedback, { traditional: true, message: '继续' })
  await choosing
  assert.equal(c.pendingReceipts, true)
  assert.equal(c.unconfirmedStart, '')
  assert.equal(c.busy, false)
  const reload = c.openSession('s', true)
  await answer(request(h, 'GET', path), detail('2', [], [unknown]))
  await reload
  assert.equal(c.pendingReceipts, false)
  assert.equal(c.messages.length, 0)
  assert.deepEqual(h.clients.map(item => item.options.method), ['GET', 'GET', 'POST', 'GET', 'GET'])
})

test('重开慢任务时有效进度打断连续故障，最终回复替换旧正文且没有重复发送', async t => {
  const h = session(t), { c } = h
  c.newSession()
  const opening = c.openSession('s')
  await enable(h)
  const running = { ...detail('1', [message('a', 'assistant', '部分')]), is_processing: true }
  await answer(request(h, 'GET', 'sessions/s'), running)
  await opening
  for (let i = 0; i < 4; i++) {
    await answer(request(h, 'GET', 'sessions/s'), null, {}, 503)
    assert.match(c.processingNotice, /重试/)
    assert.equal(c.messages[0].content, '部分')
    assert.ok(c.busy)
    h.timers.runNext(); await flush()
    await answer(request(h, 'GET', 'sessions/s'), running)
    assert.doesNotMatch(c.processingNotice, /失败/)
    h.timers.runNext(); await flush()
  }
  await answer(request(h, 'GET', 'sessions/s'), detail('2', [message('a', 'assistant', '完整回复')]))
  assert.equal(c.messages.length, 1)
  assert.equal(c.messages[0].content, '完整回复')
  assert.equal(c.busy, false)
  assert.equal(c.historyRetryAvailable, false)
  assert.equal(h.timers.size, 0)
  assert.ok(h.clients.every(item => item.options.method === 'GET'))
})

for (const status of [408, 429, 503, 404, 409]) test('无本地输入的慢任务有界停止并允许手动重读 ' + status, async t => {
  const h = session(t), { c } = h, opening = c.openSession('s')
  await enable(h)
  await answer(request(h, 'GET', 'sessions/s'), { ...detail('1', [message('a', 'assistant', '旧正文')]), is_processing: true })
  await opening
  const attempts = [404, 409].includes(status) ? 1 : 4
  for (let i = 0; i < attempts; i++) {
    if (i) { h.timers.runNext(); await flush() }
    await answer(request(h, 'GET', 'sessions/s'), null, {}, status)
  }
  assert.equal(h.timers.size, 0)
  assert.equal(c.busy, false)
  assert.equal(c.pendingReceipts, false)
  assert.equal(c.historyRetryAvailable, true)
  assert.equal(c.messages[0].content, '旧正文')
  await c.openSession('s', true)
  assert.equal(h.clients.length, 2 + attempts)
  const reread = c.openSession('s')
  await answer(request(h, 'GET', 'sessions/s'), detail('2', [message('a', 'assistant', '已恢复')]))
  await reread
  assert.equal(c.historyRetryAvailable, false)
  assert.equal(c.messages[0].content, '已恢复')
  assert.ok(h.clients.every(item => item.options.method === 'GET'))
})

for (const mode of ['accepted', 'failure', 'stale']) test('有界复查保留输入 ' + mode, async t => {
  const h = await start(t), { c, id, stream } = h
  headers(stream)
  frames(stream, { type: 'start', session_id: 's', turn: turn(id, 'u', '1') }, { type: 'done' })
  stream.resolve(200)
  await flush()
  for (let i = 0; i < 4; i++) {
    if (i) { h.timers.runNext(); await flush() }
    const read = request(h, 'GET', 'sessions/s?client_turn_id=' + id)
    await answer(read, detail(mode === 'stale' ? '0' : '1', [], [accepted(id)]), version, mode === 'failure' ? 503 : 200)
  }
  assert.equal(h.timers.size, 0)
  assert.equal(c.busy, false)
  assert.equal(c.pendingReceipts, true)
  assert.equal(c.messages[0].content, '问题')
  assert.equal(c.unconfirmedStart, c.messages[0].uiId)
  assert.equal(c.historyRetryAvailable, false)
  assert.equal(c.notice, '')
  assert.equal(h.clients.filter(item => item.options.method !== 'GET').length, 2)
})

for (const secret of [false, true]) test('普通确认文本不丢失，只有控制头允许保护请求省略轮次 ' + secret, async t => {
  const h = await start(t, '确认')
  headers(h.stream, secret ? 'secret-confirmation' : '')
  frames(h.stream, { type: 'start', session_id: 's' }, { type: 'done' })
  h.stream.resolve(200)
  await flush()
  assert.equal(h.c.messages.length, secret ? 0 : 1)
  assert.equal(h.c.pendingReceipts, !secret)
  assert.equal(h.clients.length, secret ? 3 : 4)
})

test('协商不接受小数、指数、布尔或未知版本，内容中的版本字符串不误判', async t => {
  const h = session(t)
  for (const value of ['2.0', '2e0', 'true', '3', '2,2']) {
    const pending = h.c.send('草稿', [])
    request(h, 'GET', 'history-capabilities', false).resolve({ responseCode: 200, header: {},
      result: '{"success":true,"message":"","data":{"history_versions":[' + value + ']}}' })
    assert.equal(await pending, false)
  }
  assert.equal(h.clients.length, 5)
  assert.equal(h.c.messages.length, 0)
  protocol.checkVersionTokens(JSON.stringify({ content: '"version": 2.0', version: 2 }))
})

for (const supported of [true, false]) test('摘要不可用时保留本地消息和实例身份，能力=' + supported, () => {
  let attempts = 0
  const runtime = conversationRuntime({ digestAvailable: supported, digestApi: {
    /** 设备声明支持时模拟系统摘要创建失败。 */
    createMd() { attempts++; throw new Error('unavailable') },
  } })
  const local = codec.message(message('local', 'user', '本地内容'))
  const adapter = new runtime.AgentConversationAdapter('scope', 'seed', [local])
  const snapshot = codec.history(detail('1', [message('h', 'assistant', '新记录')]), [])
  assert.throws(() => adapter.prepareHistory(snapshot), /摘要/)
  assert.equal(attempts, Number(supported))
  assert.equal(adapter.getSessionID(), 'seed')
  assert.equal(adapter.history, undefined)
  assert.equal(adapter.messages[0], local)
})

/** 先完成按钮翻译，再断开实际续流。静默读取只交付未知回执，不能产生新请求。 */
async function interruptedTraditional(t) {
  const h = session(t), { c } = h, opening = c.openSession('s')
  await enable(h)
  const card = { ...message('a', 'assistant', '按钮'), choices: [{ id: 'c', buttons: [{ label: '继续', callback_data: 'cb' }] }] }
  await answer(request(h, 'GET', 'sessions/s'), detail('1', [card]))
  await opening
  const selecting = c.choose('a', 'c', 'cb')
  await answer(request(h, 'POST', 'callback'), { traditional: true, message: '原始命令', original_message_id: 17, original_chat_id: 'old' })
  await selecting
  const stream = request(h, 'POST', 'stream'), id = input(stream)
  const path = 'sessions/s?client_turn_id=' + id, unknown = { client_turn_id: id, display_state: 'unknown' }
  stream.reject(new Error('EOF'))
  await flush()
  await answer(request(h, 'GET', path), detail('1', [card], [unknown]))
  assert.equal(c.choiceRecovery('a', 'c'), 'traditional')
  assert.equal(c.busy, false)
  assert.equal(h.clients.length, 5)
  return { ...h, card, stream, id, path, unknown }
}

for (const mode of ['unknown', 'accepted', 'committed', 'busy', 'changed', 'epoch', 'detach', 'switch', 'auth', 'failed', 'foreign']) {
  test('传统选择显式复查并严格复用原续流 ' + mode, async t => {
    const h = await interruptedTraditional(t), { c, path, id, card, unknown, stream } = h
    await c.choose('a', 'c', 'cb')
    await c.recoverChoice('other', 'c')
    const pending = c.recoverChoice('a', 'c')
    await c.recoverChoice('a', 'c')
    const check = request(h, 'GET', path)
    assert.equal(h.clients.length, 6)
    const snapshot = detail('2', [card], [unknown])
    if (mode === 'accepted') snapshot.history_meta.turn_receipts = [accepted(id)]
    if (mode === 'committed') {
      snapshot.history_meta.turn_receipts = [committed(id, ['reply'], '2')]
      snapshot.messages.push(message('reply', 'assistant', '已执行'))
    }
    if (mode === 'busy') snapshot.is_processing = true
    if (mode === 'changed') card.choices[0].buttons[0].callback_data = 'foreign'
    if (mode === 'epoch') snapshot.history_meta.display_epoch = other
    if (mode === 'foreign') snapshot.history_meta.turn_receipts = [accepted(other)]
    if (mode === 'detach') { c.detach(); c.attach(() => {}) }
    if (mode === 'switch') c.newSession()
    if (mode === 'auth') h.repo.setAuthToken(h.token)
    await answer(check, snapshot, version, mode === 'failed' ? 503 : 200)
    await pending
    assert.equal(h.clients.filter(row => row.options.method === 'POST').length, mode === 'unknown' ? 3 : 2)
    if (mode === 'unknown') {
      const retry = request(h, 'POST', 'stream')
      assert.equal(retry.options.extraData, stream.options.extraData)
      assert.equal(input(retry), id)
      assert.equal(c.choiceRecovery('a', 'c'), '')
      retry.reject(new Error('EOF again'))
      await flush()
      await answer(request(h, 'GET', path), detail('3', [card, message('reply', 'assistant', '正常')], [committed(id, ['reply'], '3')]))
    }
    if (mode === 'unknown' || mode === 'committed') {
      assert.equal(c.pendingReceipts, false)
      assert.equal(c.choiceRecovery('a', 'c'), '')
      assert.equal(c.messages.at(-1).id, 'reply')
    }
    if (['failed', 'epoch', 'foreign', 'accepted'].includes(mode)) assert.equal(c.pendingReceipts, true)
  })
}

const changedCards = ['missingStatus', 'differentLabel', 'differentValue', 'emptyValue', 'differentRow', 'originalWithNewLabel']
for (const mode of ['unknown', 'accepted', 'claimed', 'changed', 'committed', 'cleared', 'clearedClaimed',
  'replacedDuringCheck', ...changedCards]) {
  test('现代选择复查用新回调，只有未领取的未知续流能沿用原请求 ' + mode, async t => {
    const h = session(t), { c } = h, opening = c.openSession('s')
    await enable(h)
    const choice = 'choice-fixture', card = { ...message('a', 'assistant', '选择'),
      choices: [{ id: choice, buttons: [{ label: '保留', callback_data: 'keep' }] }] }
    await answer(request(h, 'GET', 'sessions/s'), detail('1', [card]))
    await opening
    const selecting = c.choose('a', choice, 'keep')
    const first = request(h, 'POST', 'callback'), callbackID = input(first)
    const data = plain(fixture.cases.find(row => row.id === 'agent-v2-callback-modern-response').instance.data)
    const selection = data.selection_message_id
    const echo = { ...message(selection, 'user', ''), choice_selection: data.choice_selection }
    data.session_id = 's'
    data.history_meta = metadata('2', [committed(callbackID, [selection], '2')])
    await answer(first, data)
    await selecting
    const stream = request(h, 'POST', 'stream'), id = input(stream)
    stream.reject(new Error('EOF'))
    await flush()
    const path = 'sessions/s?client_turn_id=' + id
    const pending = mode === 'accepted' ? accepted(id) : { client_turn_id: id, display_state: 'unknown' }
    if (changedCards.includes(mode) || ['cleared', 'clearedClaimed', 'replacedDuringCheck'].includes(mode)) {
      const restored = { id: choice, status: 'selected', selected_label: '保留', selected_value: 'keep',
        buttons: [], button_rows: [] }
      if (mode === 'missingStatus') delete restored.status
      if (mode === 'differentLabel') restored.selected_label = '已更改'
      if (mode === 'differentValue') restored.selected_value = 'different'
      if (mode === 'emptyValue') restored.selected_value = null
      if (mode === 'differentRow') restored.button_rows = [[{ label: '其他', callback_data: 'different' }]]
      if (mode === 'originalWithNewLabel') {
        restored.buttons = card.choices[0].buttons
        restored.selected_label = '已更改'
      }
      card.choices = [restored]
    }
    await answer(request(h, 'GET', path), detail('2', [card, echo], [pending]))
    await c.choose('a', choice, 'keep')
    assert.equal(h.clients.length, 5)
    if (changedCards.includes(mode)) {
      assert.equal(c.choiceRecovery('a', choice), 'readOnly')
      const reading = c.recoverChoice('a', choice)
      await flush()
      await answer(request(h, 'GET', path), detail('2', [card, echo], [pending]))
      await reading
      assert.equal(h.clients.filter(client => client.options.method === 'POST').length, 2)
      return
    }
    if (mode === 'accepted') {
      await c.recoverChoice('a', choice)
      assert.equal(h.clients.length, 5)
      assert.equal(c.pendingReceipts, true)
      return
    }
    const checking = c.recoverChoice('a', choice)
    await c.recoverChoice('a', choice)
    const check = request(h, 'POST', 'callback'), fresh = input(check)
    assert.notEqual(fresh, callbackID)
    assert.notEqual(fresh, id)
    if (mode === 'replacedDuringCheck') c.messages.find(row => row.id === 'a').choices[0].selected_value = 'other'
    data.already_selected = mode === 'claimed' || mode === 'clearedClaimed'
    if (mode === 'changed') data.original_chat_id = 'another'
    data.history_meta = metadata('3', [committed(fresh, [selection], '3', other)])
    await answer(check, data)
    await checking
    if (data.already_selected || mode === 'changed' || mode === 'replacedDuringCheck') {
      assert.equal(h.clients.filter(client => client.url.endsWith('/stream')).length, 1)
      assert.equal(c.choiceRecovery('a', choice), data.already_selected ? '' : mode === 'changed' ? 'modern' : 'readOnly')
      if (data.already_selected) request(h, 'GET', path)
      assert.equal(c.pendingReceipts, true)
      return
    }
    const retry = request(h, 'POST', 'stream')
    assert.equal(h.clients.filter(client => client.url.endsWith('/stream')).length, 2)
    assert.equal(h.clients.filter(client => client.url.endsWith('/callback')).length, 2)
    assert.equal(retry.options.extraData, stream.options.extraData)
    if (mode === 'committed') {
      headers(retry)
      frames(retry, { type: 'start', session_id: 's', assistant_message_id: 'reply', turn: turn(id, selection, '3') },
        { type: 'delta', content: '已执行' }, { type: 'done' })
      retry.resolve(200)
    } else retry.reject(new Error('late EOF'))
    await flush()
    await answer(request(h, 'GET', path), detail('4', [card, echo, message('reply', 'assistant', '已执行')],
      [committed(id, [selection, 'reply'], '4')]))
    assert.equal(c.pendingReceipts, false)
    assert.equal(c.choiceRecovery('a', choice), '')
    assert.deepEqual(plain(c.messages.map(row => row.id)), ['a', selection, 'reply'])
  })
}
