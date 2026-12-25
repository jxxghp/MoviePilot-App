/** 以真实 Controller/Transport 和受控 REST service seam 验证页面生命周期；不替代 Repository HTTP 或设备验收。 */
import assert from 'node:assert/strict'
import test from 'node:test'
import { conversationRuntime, plain } from './agent-conversation-test-runtime.mjs'

const api = 'harmony/commons/core_rust_bridge/src/main/ets/api/'
const baseURL = 'https://synthetic.invalid/moviepilot'
const initialScope = 'synthetic-instance:synthetic-user:1'

/** 为每次 REST 调用保留独立完成顺序，不使用延迟或时间碰运气。 */
function deferred() {
  let resolve, reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

/** 推进真实 Promise 链，供测试在发出 SSE 前观察已登记的请求。 */
async function flush() { for (let step = 0; step < 12; step++) await Promise.resolve() }

/** 创建独立生产控制器，只替换接口所描述的远端 REST 完成和系统 HTTP 回调。 */
function harness() {
  const runtime = conversationRuntime()
  const { AgentConversationController: Controller } = runtime.load(`${api}AgentConversationController.ets`)
  const transport = new runtime.NativeRcpTransport()
  transport.setBaseUrl(baseURL)
  transport.setSessionToken('synthetic-session')
  const histories = [], callbacks = [], stops = [], streams = []
  let currentScope = initialScope, updates = 0
  const service = {
    supportsAgentHistory: async () => false,
    /** 只向控制器提供非秘密的合成认证代次。 */
    agentConversationScopeID() { return currentScope },
    /** 模拟登录账号，不能用所浏览渠道的身份替代。 */
    agentAccountID() { return '42' },
    /** 历史 seam 保留每个请求独立的返回顺序和完整模型。 */
    fetchAgentSessionDetail(sessionID) {
      const pending = { sessionID, ...deferred() }
      histories.push(pending)
      return pending.promise
    },
    /** 回调 seam 保留完整 HTTP 业务信封，不先投影为布尔值。 */
    triggerAgentCallback(payloadJSON) {
      const pending = { payload: JSON.parse(payloadJSON), ...deferred() }
      callbacks.push(pending)
      return pending.promise
    },
    /** 停止 seam 分别模拟 true、false 与请求异常。 */
    stopAgentSession(sessionID) {
      const pending = { sessionID, ...deferred() }
      stops.push(pending)
      return pending.promise
    },
    /** 仅模拟系统 HTTP，实际流句柄、分帧和取消逻辑仍由生产 Transport 执行。 */
    startAgentChatPayload(payloadJSON, listener) {
      const handle = transport.startSsePost(`${baseURL}/api/v1/message/agent/stream`, 'synthetic-session',
        payloadJSON, { 'X-MoviePilot-Agent-Interaction': '1' }, listener)
      const client = runtime.clients.at(-1)
      streams.push({ handle, client, payload: JSON.parse(payloadJSON) })
      return handle
    },
  }
  const controller = new Controller(service)
  controller.setApplicationForeground(true)
  controller.attach(() => { updates++ })
  return { runtime, transport, controller, histories, callbacks, stops, streams,
    /** 主动改变依赖方代次，验证旧控制器拒绝后续操作。 */
    setScope(value) { currentScope = value }, updates: () => updates }
}

/** 通过大小写混合的实际响应头确认 SSE 和 ACK 类别。 */
function headers(stream, control = '') {
  stream.client.emit('headersReceive', {
    'cOnTeNt-TyPe': 'text/event-stream; charset=utf-8',
    'X-MOVIEPILOT-AGENT-CONTROL': control,
  })
}

/** 将事件写为真实 SSE 字节；省略 event 行以覆盖系统默认 message。 */
function frame(stream, value, eventName) {
  const wire = `${eventName ? `event: ${eventName}\n` : ''}data: ${JSON.stringify(value)}\n\n`
  stream.client.emit('dataReceive', new TextEncoder().encode(wire).buffer)
}

/** 直接送入畸形 JSON，确保测试越过实际 Parser 再触发业务解码失败。 */
function malformed(stream) {
  stream.client.emit('dataReceive', new TextEncoder().encode('data: {broken}\n\n').buffer)
}

/** 在 SDK 的 Promise 层结束请求，与业务 done 事件保持独立。 */
async function complete(stream, code = 200) { stream.client.resolve(code); await flush() }

/** 提供完整的最小合法历史；调用 seam 返回的正是 Repo 已严格解码的数据。 */
function history(h, sessionID, messages = [], processing = false, extra = {}) {
  return h.runtime.AgentConversationCodec.history({ session_id: sessionID, messages, is_processing: processing, ...extra })
}

/** 明确 wire 消息身份与时钟，不由被测控制器生成期待值。 */
function message(id, role = 'assistant', content = '', extra = {}) {
  return { id, role, createdAt: 1000, content, ...extra }
}

/** 打开会话并仅由 service 的对应历史回执完成初始化。 */
async function open(h, sessionID = 'session', messages = [], processing = false, extra = {}) {
  const pending = h.controller.openSession(sessionID)
  await flush()
  const request = h.histories.at(-1)
  assert.equal(request.sessionID, sessionID)
  request.resolve(history(h, sessionID, messages, processing, extra))
  await pending
  return pending
}

/** 完整选择卡片提供按钮行，检验续发与反馈不依赖平铺按钮。 */
function card() {
  return { id: 'choice', title: 'title', prompt: 'prompt', buttons: [],
    button_rows: [[{ label: 'A', callback_data: 'choose-a', description: 'description' }]], status: 'pending' }
}

/** 独立构造合法 HTTP 业务信封，选择的所有反馈字段都能被断言。 */
function callbackEnvelope(extra = {}) {
  const selection = { choice_id: 'choice', title: 'title', prompt: 'prompt',
    buttons: [], button_rows: card().button_rows, selected_label: 'A', selected_value: 'value-a',
    selected_description: 'description' }
  const { choice_id, ...feedback } = selection
  return { success: true, message: '', data: { message: 'value-a', display_message: 'description',
    already_selected: false, traditional: false, session_id: 'session', choice_selection: selection,
    feedback: { request_id: choice_id, ...feedback }, ...extra } }
}

test('默认 message 帧按 data.type 归约，直到真实 start 才创建稳定助手行', async () => {
  const h = harness(), c = h.controller
  await open(h)
  assert.equal(await c.send('  提问  ', []), true)
  assert.equal(h.streams.length, 1)
  assert.deepEqual(plain(c.messages.map(item => item.role)), ['user'])
  assert.equal(c.messages[0].content, '提问')
  const stream = h.streams[0]
  assert.equal(stream.payload.session_id, 'session')
  assert.equal(stream.payload.text, '提问')
  headers(stream)
  frame(stream, { type: 'start', session_id: 'session', assistant_message_id: 'wire' })
  const uiID = c.messages[1].uiId
  assert.notEqual(uiID, 'wire')
  frame(stream, { type: 'delta', content: '前文中文🙂', assistant_message_id: 'wire' })
  frame(stream, { type: 'tool', tool_id: 't', tool_name: 'search', message: '=> 查询', status: 'done' })
  frame(stream, { type: 'delta', content: '后文' })
  frame(stream, { type: 'done' })
  await complete(stream)
  assert.equal(c.messages[1].uiId, uiID)
  assert.equal(c.messages[1].id, 'wire')
  assert.equal(c.messages[1].content, '前文中文🙂后文')
  assert.deepEqual(plain(c.messages[1].segments), [
    { type: 'text', content: '前文中文🙂' }, { type: 'tool', toolIndex: 0 }, { type: 'text', content: '后文' },
  ])
  assert.equal(c.messages[1].tools[0].message, '查询')
  assert.equal(c.messages[1].status, 'done')
  assert.equal(c.busy, false)
  assert.equal(c.notice, '')
  assert.equal(stream.client.destroys, 1)
  assert.equal(stream.client.listeners.size, 0)
})

test('空输入不发请求，历史读取不登记假 SSE，loading 时不追加用户行', async () => {
  const h = harness(), c = h.controller
  assert.equal(await c.send(' \n ', []), false)
  assert.equal(h.streams.length, 0)
  assert.deepEqual(plain(c.messages), [])
  const pending = c.openSession('session')
  await flush()
  assert.equal(c.loading, true)
  assert.equal(c.busy, false)
  assert.equal(await c.send('blocked', []), false)
  assert.deepEqual(plain(c.messages), [])
  assert.equal(h.streams.length, 0)
  h.histories[0].resolve(history(h, 'session', [message('history', 'user', 'saved')]))
  await pending
  assert.equal(c.loading, false)
  assert.equal(c.messages[0].content, 'saved')
  assert.equal(h.streams.length, 0)
})

test('canonical 附件保持原始 ref 分类，文件字段完整且不以绝对展示 URL 替换', async () => {
  const h = harness(), c = h.controller
  const attachments = [
    { kind: 'image', url: 'https://display.invalid/image', ref: 'image-ref', name: 'image', mime_type: 'image/png', size: 12 },
    { kind: 'audio', url: 'https://display.invalid/audio', ref: 'audio-ref', name: 'audio', mime_type: 'audio/wav', size: 24 },
    { kind: 'file', url: '/api/v1/message/agent/file/file-id', ref: 'file-ref', name: 'file.txt',
      mime_type: 'text/plain', size: 36, local_path: 'server-local', status: 'ready', sha256: 'a'.repeat(64) },
  ]
  assert.equal(await c.send('', attachments), true)
  assert.deepEqual(plain(h.streams[0].payload), { session_id: c.sessionID, text: '',
    images: ['image-ref'], audio_refs: ['audio-ref'], files: [{ ref: 'file-ref', name: 'file.txt',
      mime_type: 'text/plain', size: 36, local_path: 'server-local', status: 'ready' }] })
  assert.deepEqual(plain(c.messages[0].attachments), attachments)
  assert.equal(c.messages[0].content, '')
  c.dispose()
  await flush()
  assert.equal(h.streams[0].client.destroys, 1)
})

for (const attachment of [
  { kind: 'file', url: '/file' },
  { kind: 'file', url: '/file', ref: '' },
  { kind: 'unknown', url: '/file', ref: 'ref' },
  { kind: 'file', url: '/file', ref: 'ref', size: -1 },
]) {
  test(`坏附件发送原子失败，不追加消息或启动传输 ${JSON.stringify(attachment)}`, async () => {
    const h = harness(), c = h.controller
    const before = JSON.stringify(c.messages)
    assert.equal(await c.send('text', [attachment]), false)
    assert.equal(JSON.stringify(c.messages), before)
    assert.equal(h.streams.length, 0)
    assert.equal(c.notice, '附件引用无效，请重新上传后发送。')
  })
}

test('忙碌期间补充输入由真实 steering 头分类，ACK 不生成助手或关闭主流', async () => {
  const h = harness(), c = h.controller
  await open(h)
  await c.send('first', [])
  const main = h.streams[0]
  headers(main)
  frame(main, { type: 'start', session_id: 'session', assistant_message_id: 'main-wire' })
  frame(main, { type: 'delta', content: 'before' })
  await c.send('补充', [])
  const ack = h.streams[1]
  headers(ack, 'steering')
  frame(ack, { type: 'start', session_id: 'session' })
  frame(ack, { type: 'steering', status: 'queued', message_id: 'stable', content: '补充' })
  frame(ack, { type: 'done' })
  await complete(ack)
  assert.equal(c.busy, true)
  assert.equal(c.messages.filter(item => item.role === 'assistant').length, 1)
  const pendingUI = c.messages.find(item => item.steering_message_id === 'stable').uiId
  frame(main, { type: 'steering', status: 'applied', message_id: 'stable', assistant_message_id: 'main-wire',
    continuation_message_id: 'after', display_message: message('server-user', 'user', '补充', { steering_message_id: 'stable' }) })
  frame(main, { type: 'delta', content: 'after', assistant_message_id: 'after' })
  frame(main, { type: 'done' })
  await complete(main)
  assert.equal(c.messages.find(item => item.id === 'server-user').uiId, pendingUI)
  assert.deepEqual(plain(c.messages.map(item => item.role)), ['user', 'assistant', 'user', 'assistant'])
  assert.deepEqual(plain(c.messages.filter(item => item.role === 'assistant').map(item => item.content)), ['before', 'after'])
  assert.equal(c.busy, false)
})

// 真实响应头和 SSE 分帧共同决定 ACK；显式终态只能结束补充请求，主流仍消费后续工具和正文。
for (const route of ['start', 'direct']) {
  for (const type of ['done', 'error']) {
    test(`显式ACK真实Transport/${route}/${type}保留历史processing并让主流继续`, async () => {
      const h = harness(), c = h.controller
      await open(h, 'session', [message('historical', 'assistant', '历史保持', { status: 'done' })], true)
      await c.send('当前提问', [])
      const main = h.streams[0]
      headers(main)
      frame(main, { type: 'start', session_id: 'session', assistant_message_id: 'main-wire' })
      frame(main, { type: 'delta', assistant_message_id: 'main-wire', content: '前段' })
      frame(main, { type: 'tool', tool_id: 'tool', tool_name: 'search', status: 'running' })
      await c.send('补充', [])
      const ack = h.streams[1], before = plain(c.messages)
      headers(ack, 'StEeRiNg')
      if (route === 'start') frame(ack, { type: 'start', session_id: 'must-not-switch', assistant_message_id: 'ack-wire' })
      const terminal = { type, assistant_message_id: 'historical' }
      if (type === 'error') terminal.message = '本次补充未被接受'
      else terminal.content = '控制回执正文不得落入历史'
      frame(ack, terminal)
      await flush()
      assert.equal(c.notice, type === 'done' ? '' : '本次补充未被接受')
      assert.deepEqual(plain(c.messages), before)
      assert.equal(c.sessionID, 'session')
      assert.equal(c.adapter.isProcessing, true)
      assert.equal(c.busy, true)
      assert.equal(main.client.destroys, 0)
      assert.equal(main.client.listeners.size, 2)
      await complete(ack)
      assert.equal(c.notice, type === 'done' ? '' : '本次补充未被接受')
      assert.equal(c.adapter.isProcessing, true)
      assert.equal(ack.client.destroys, 1)
      assert.equal(ack.client.listeners.size, 0)
      frame(main, { type: 'tool', assistant_message_id: 'main-wire', tool_id: 'tool', status: 'done' })
      frame(main, { type: 'delta', assistant_message_id: 'main-wire', content: '后段' })
      frame(main, { type: 'done', assistant_message_id: 'main-wire' })
      await complete(main)
      assert.equal(c.messages.find(item => item.id === 'main-wire').content, '前段后段')
      assert.equal(c.messages.find(item => item.id === 'main-wire').status, 'done')
      assert.equal(c.messages.find(item => item.id === 'main-wire').tools[0].status, 'done')
      assert.deepEqual(plain(c.messages[0]), before[0])
      assert.equal(c.messages.filter(item => item.role === 'assistant').length, 2)
      assert.equal(c.busy, true)
      await answerProcessingCheck(h, 1, true) // 已被新请求撤销的旧 quiet 结果必须丢弃。
      await answerProcessingCheck(h, 2, false, h.runtime.AgentConversationCodec.encodeMessages(c.messages))
      assert.equal(c.busy, false)
      assert.equal(main.client.destroys, 1)
      assert.equal(main.client.listeners.size, 0)
      assert.equal(h.streams.length, 2)
      assert.equal(h.stops.length, 0)
    })
  }
}

// 结构校验必须先于 ACK 身份豁免；坏控制帧只取消自身传输，不能误伤仍开放的普通主流。
for (const route of ['start', 'direct']) {
  for (const type of ['done', 'error']) {
    test(`显式ACK真实Transport坏结构/${route}/${type}仅终止控制请求`, async () => {
      const h = harness(), c = h.controller
      await c.send('当前提问', [])
      const main = h.streams[0]
      headers(main)
      frame(main, { type: 'start', session_id: c.sessionID, assistant_message_id: 'main-wire' })
      frame(main, { type: 'delta', assistant_message_id: 'main-wire', content: '前段' })
      await c.send('补充', [])
      const ack = h.streams[1], before = plain(c.messages)
      headers(ack, 'steering')
      if (route === 'start') frame(ack, { type: 'start', session_id: c.sessionID, assistant_message_id: 'ack-wire' })
      const terminal = { type, assistant_message_id: ' \t ' }
      if (type === 'error') terminal.message = 'synthetic failure'
      frame(ack, terminal)
      await flush()
      assert.equal(c.notice, '智能助手响应格式无效，已停止接收本次回复。')
      assert.deepEqual(plain(c.messages), before)
      assert.equal(c.busy, true)
      assert.equal(ack.client.destroys, 1)
      assert.equal(ack.client.listeners.size, 0)
      assert.equal(main.client.destroys, 0)
      ack.client.resolve(200)
      await flush()
      frame(main, { type: 'delta', assistant_message_id: 'main-wire', content: '后段' })
      frame(main, { type: 'done', assistant_message_id: 'main-wire' })
      await complete(main)
      assert.equal(c.messages.find(item => item.id === 'main-wire').content, '前段后段')
      assert.equal(c.messages.find(item => item.id === 'main-wire').status, 'done')
      assert.equal(c.messages.filter(item => item.role === 'assistant').length, 1)
      assert.equal(c.busy, false)
      assert.equal(h.streams.length, 2)
      assert.equal(h.stops.length, 0)
    })
  }
}

test('合法身份恢复反馈不失败或取消当前流，自有后续帧仍正常完成', async () => {
  const h = harness(), c = h.controller
  await open(h, 'session', [message('historical', 'assistant', '历史保持', { status: 'done' })])
  await c.send('当前提问', [])
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'start', session_id: c.sessionID, assistant_message_id: 'current' })
  frame(stream, { type: 'delta', content: '前段' })
  const before = plain(c.messages)
  frame(stream, { type: 'start', session_id: c.sessionID, assistant_message_id: 'historical' })
  await flush()
  assert.deepEqual(plain(c.messages), before)
  assert.equal(c.notice, '会话内容身份发生变化，请重新打开会话记录。')
  assert.equal(c.busy, true)
  assert.equal(stream.client.destroys, 0)
  assert.equal(stream.client.listeners.size, 2)
  frame(stream, { type: 'delta', content: '后段', assistant_message_id: 'current' })
  frame(stream, { type: 'done', assistant_message_id: 'current' })
  await complete(stream)
  assert.equal(c.messages.find(item => item.id === 'current').content, '前段后段')
  assert.equal(c.messages.find(item => item.id === 'current').status, 'done')
  assert.deepEqual(plain(c.messages[0]), before[0])
  assert.equal(c.busy, false)
  assert.equal(stream.client.destroys, 1)
  assert.equal(stream.client.listeners.size, 0)
  assert.equal(h.streams.length, 1)
  assert.equal(h.stops.length, 0)
})

test('坏 JSON 由真实 Transport 终止本请求，不公开原文或中断另一独立流', async () => {
  const h = harness(), c = h.controller
  await c.send('one', [])
  const first = h.streams[0]
  headers(first)
  frame(first, { type: 'start', session_id: c.sessionID, assistant_message_id: 'first' })
  frame(first, { type: 'delta', content: 'partial' })
  await c.send('two', [])
  const second = h.streams[1]
  headers(second)
  frame(second, { type: 'start', session_id: c.sessionID, assistant_message_id: 'second' })
  malformed(first)
  await flush()
  assert.equal(first.client.destroys, 1)
  assert.equal(first.client.listeners.size, 0)
  assert.equal(second.client.destroys, 0)
  assert.equal(c.messages.find(item => item.id === 'first').status, 'error')
  assert.equal(c.messages.find(item => item.id === 'first').content, 'partial')
  assert.equal(c.messages.some(item => item.content.includes('{broken}')), false)
  assert.equal(c.notice, '智能助手响应格式无效，已停止接收本次回复。')
  assert.equal(c.busy, true)
  frame(first, { type: 'delta', content: 'late' })
  first.client.resolve(200)
  frame(second, { type: 'delta', content: 'valid other stream' })
  frame(second, { type: 'done' })
  await complete(second)
  assert.equal(c.messages.find(item => item.id === 'second').content, 'valid other stream')
  assert.equal(c.messages.find(item => item.id === 'first').content, 'partial')
  assert.equal(c.busy, true)
  await answerProcessingCheck(h, 0, false, h.runtime.AgentConversationCodec.encodeMessages(c.messages))
  assert.equal(c.busy, false)
})

test('坏 known steering 不留下半次结束或插入，错误帧不能拼入正文', async () => {
  const h = harness(), c = h.controller
  await c.send('question', [])
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'start', session_id: c.sessionID, assistant_message_id: 'wire' })
  frame(stream, { type: 'delta', content: 'partial' })
  frame(stream, { type: 'steering', status: 'applied', message_id: 'stable', assistant_message_id: 'wire',
    continuation_message_id: 'after', display_message: { id: 'bad-user', role: 'user', createdAt: 'invalid', content: 'must not insert' } })
  await flush()
  assert.equal(stream.client.destroys, 1)
  assert.deepEqual(plain(c.messages.map(item => item.role)), ['user', 'assistant'])
  assert.equal(c.messages[1].content, 'partial')
  assert.equal(c.messages[1].status, 'error')
  assert.equal(c.messages.some(item => item.id === 'bad-user' || item.id === 'after'), false)
  assert.equal(c.notice, '智能助手响应格式无效，已停止接收本次回复。')
  stream.client.resolve(200)
  await flush()
})

test('heartbeat 与未来未知事件不创建公开助手，done 后 HTTP 完成仍正常收口', async () => {
  const h = harness(), c = h.controller
  await c.send('question', [])
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'heartbeat' })
  frame(stream, { type: 'future-event', assistant_message_id: false, content: { private: 'ignored' } })
  assert.deepEqual(plain(c.messages.map(item => item.role)), ['user'])
  assert.equal(c.notice, '')
  frame(stream, { type: 'done' })
  await complete(stream)
  assert.deepEqual(plain(c.messages.map(item => item.role)), ['user'])
  assert.equal(c.busy, false)
  assert.equal(c.notice, '')
})

test('无业务终态的 EOF 保留部分内容并明确失败', async () => {
  const h = harness(), c = h.controller
  await c.send('question', [])
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'delta', content: 'partial' })
  await complete(stream)
  assert.equal(c.messages[1].content, 'partial')
  assert.equal(c.messages[1].status, 'error')
  assert.equal(c.busy, true)
  assert.equal(c.notice, '智能助手连接中断，请重新打开会话记录。')
  await answerProcessingCheck(h, 0, false, h.runtime.AgentConversationCodec.encodeMessages(c.messages))
  assert.equal(c.messages[1].content, 'partial')
  assert.equal(c.messages[1].status, 'error')
  assert.equal(c.busy, false)
})

test('业务 done 后才获知的 HTTP 失败仍反馈，正文不被错误响应替换', async () => {
  const h = harness(), c = h.controller
  await c.send('question', [])
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'delta', content: 'complete text' })
  frame(stream, { type: 'done' })
  await complete(stream, 500)
  assert.equal(c.messages[1].content, 'complete text')
  assert.equal(c.messages[1].status, 'done')
  assert.equal(c.busy, false)
  assert.equal(c.notice, '智能助手请求中断，请检查网络或服务端状态。')
})

test('detach 继续普通流但清空保护并撤销旧资格，reattach 只允许新请求秘密', async () => {
  const h = harness(), c = h.controller
  await c.send('question', [])
  const old = h.streams[0]
  headers(old)
  frame(old, { type: 'delta', content: 'before' })
  frame(old, { content: 'synthetic-secret-before' }, 'interaction-protected')
  assert.deepEqual(plain(c.protectedDeliveries.map(item => item.content)), ['synthetic-secret-before'])
  c.detach()
  const updates = h.updates()
  frame(old, { type: 'delta', content: 'during detach' })
  frame(old, { content: 'synthetic-secret-detached' }, 'interaction-protected')
  assert.equal(h.updates(), updates)
  assert.equal(old.client.destroys, 0)
  assert.deepEqual(plain(c.protectedDeliveries), [])
  c.attach(() => {})
  frame(old, { content: 'synthetic-secret-late' }, 'interaction-protected')
  assert.deepEqual(plain(c.protectedDeliveries), [])
  assert.equal(c.messages[1].content, 'beforeduring detach')
  await c.send('fresh', [])
  const fresh = h.streams[1]
  headers(fresh)
  frame(fresh, { content: 'synthetic-secret-fresh' }, 'interaction-protected')
  assert.deepEqual(plain(c.protectedDeliveries.map(item => item.content)), ['synthetic-secret-fresh'])
  assert.equal(JSON.stringify(c.messages).includes('synthetic-secret'), false)
  frame(old, { type: 'done' })
  frame(fresh, { type: 'done' })
  await complete(old)
  await complete(fresh)
})

for (const change of ['new', 'switch', 'dispose']) {
  test(`${change} 撤销真实网络且迟到帧与 completion 不污染新状态`, async () => {
    const h = harness(), c = h.controller
    await c.send('old question', [])
    const old = h.streams[0]
    headers(old)
    frame(old, { type: 'delta', content: 'old text' })
    if (change === 'new') c.newSession()
    else if (change === 'dispose') c.dispose()
    else await open(h, 'other', [message('fresh-history', 'user', 'new history')])
    const before = JSON.stringify(c.messages), notice = c.notice
    assert.equal(old.client.destroys, 1)
    assert.equal(old.client.listeners.size, 0)
    frame(old, { type: 'delta', content: 'late' })
    old.client.resolve(500)
    await flush()
    assert.equal(JSON.stringify(c.messages), before)
    assert.equal(c.notice, notice)
    assert.equal(c.busy, false)
    assert.deepEqual(plain(c.protectedDeliveries), [])
    if (change !== 'dispose') {
      await c.send('fresh', [])
      const fresh = h.streams[1]
      headers(fresh)
      frame(fresh, { type: 'delta', content: 'new response' })
      frame(fresh, { type: 'done' })
      await complete(fresh)
      assert.equal(c.messages.some(item => item.content.includes('old text')), false)
      assert.equal(c.messages.at(-1).content, 'new response')
    } else {
      assert.equal(c.isCurrentScope(), false)
      assert.equal(await c.send('blocked', []), false)
      assert.equal(h.streams.length, 1)
    }
  })
}

test('认证作用域变化后旧控制器拒绝发送并清除私有状态与网络', async () => {
  const h = harness(), c = h.controller
  await c.send('private', [])
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'delta', content: 'private answer' })
  h.setScope('synthetic-instance:other-user:2')
  assert.equal(c.isCurrentScope(), false)
  assert.equal(await c.send('must not send', []), false)
  assert.deepEqual(plain(c.messages), [])
  assert.equal(stream.client.destroys, 1)
  assert.equal(h.streams.length, 1)
  stream.client.resolve(200)
  await flush()
  assert.deepEqual(plain(c.messages), [])
})

test('历史回执乱序由独立读取代次筛选，不创建 SSE 或假助手', async () => {
  const h = harness(), c = h.controller
  const old = c.openSession('session')
  await flush() // 先完成能力查询，确保旧 GET 已实际发出。
  const fresh = c.openSession('session')
  await flush()
  assert.equal(h.histories.length, 2)
  h.histories[1].resolve(history(h, 'session', [message('fresh', 'user', 'fresh history')]))
  await fresh
  h.histories[0].resolve(history(h, 'session', [message('old', 'assistant', 'old history')]))
  await old
  assert.equal(c.loading, false)
  assert.deepEqual(plain(c.messages.map(item => item.id)), ['fresh'])
  assert.equal(c.busy, false)
  assert.equal(h.streams.length, 0)
})

test('旧历史失败不覆盖新会话，当前历史失败显示明确可重试反馈', async () => {
  const h = harness(), c = h.controller
  const old = c.openSession('old')
  await flush() // 先完成能力查询，确保旧 GET 已实际发出。
  await open(h, 'fresh', [message('fresh', 'user', 'fresh')])
  h.histories[0].reject(new Error('synthetic old failure'))
  await old
  assert.equal(c.sessionID, 'fresh')
  assert.equal(c.notice, '')
  const retry = c.openSession('fresh')
  h.histories.at(-1).reject(new Error('synthetic current failure'))
  await retry
  assert.equal(c.messages[0].content, 'fresh')
  assert.equal(c.loading, false)
  assert.equal(c.notice, '会话记录加载失败，请重试。')
})

test('活跃请求存在时同会话历史不覆盖本地轮次和忙碌状态', async () => {
  const h = harness(), c = h.controller
  await open(h)
  await c.send('unpersisted question', [])
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'delta', content: 'unpersisted answer' })
  const read = c.openSession('session')
  h.histories.at(-1).resolve(history(h, 'session', [message('stale', 'assistant', 'stale server')], true))
  await read
  assert.equal(c.messages.some(item => item.content === 'unpersisted question'), true)
  assert.equal(c.messages.some(item => item.content === 'unpersisted answer'), true)
  assert.equal(c.messages.some(item => item.id === 'stale'), false)
  assert.equal(c.busy, true)
  assert.equal(c.loading, false)
  assert.equal(c.notice, '会话仍在更新，已保留当前消息。')
  frame(stream, { type: 'done' })
  await complete(stream)
})

test('读取历史后本地流已完成，迟到旧历史仍不得覆盖读取期间的新修订', async () => {
  const h = harness(), c = h.controller
  await open(h)
  await c.send('new question', [])
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'delta', content: 'before history read' })
  const read = c.openSession('session')
  frame(stream, { type: 'delta', content: ' after read' })
  frame(stream, { type: 'done' })
  await complete(stream)
  assert.equal(c.busy, false)
  h.histories.at(-1).resolve(history(h, 'session', [message('stale', 'assistant', 'stale')]))
  await read
  assert.deepEqual(plain(c.messages.map(item => item.content)), ['new question', 'before history read after read'])
  assert.equal(c.notice, '已保留当前会话的新消息。')
  assert.equal(c.loading, false)
})

test('当前详情回执 session 身份不符时保留消息并明确恢复反馈', async () => {
  const h = harness(), c = h.controller
  await open(h, 'session', [message('old', 'user', 'current saved content')])
  const reading = c.openSession('session')
  h.histories.at(-1).resolve(history(h, 'other', [message('wrong', 'assistant', 'wrong session')]))
  await reading
  assert.deepEqual(plain(c.messages.map(item => item.id)), ['old'])
  assert.equal(c.sessionID, 'session')
  assert.equal(c.notice, '会话记录身份不匹配，请重新选择会话。')
  assert.equal(c.loading, false)
})

test('processing 历史保持忙碌，ACK 完成不能伪装后台任务结束', async () => {
  const h = harness(), c = h.controller
  await open(h, 'session', [message('background', 'assistant', 'background')], true)
  assert.equal(c.busy, true)
  await c.send('follow-up', [])
  const ack = h.streams[0]
  headers(ack, 'steering')
  frame(ack, { type: 'start', session_id: 'session' })
  frame(ack, { type: 'steering', status: 'queued', message_id: 'stable' })
  frame(ack, { type: 'done' })
  await complete(ack)
  assert.equal(c.busy, true)
  assert.equal(c.messages.filter(item => item.role === 'assistant').length, 1)
  c.dispose()
})

// stopped=false 不是 final history；只有新的 processing=false 详情才能解除恢复忙碌。
for (const stopResult of [true, false, 'reject']) {
  test(`停止先取消本地接收，再准确表达后台结果 ${stopResult}`, async () => {
    const h = harness(), c = h.controller
    await c.send('question', [])
    const stream = h.streams[0]
    headers(stream)
    frame(stream, { type: 'delta', content: 'partial' })
    const stopping = c.stop()
    assert.equal(stream.client.destroys, 1)
    assert.equal(c.busy, true)
    assert.equal(c.messages[1].status, 'cancelled')
    assert.equal(c.notice, '本地接收已取消，正在请求停止后台任务。')
    assert.equal(h.stops[0].sessionID, c.sessionID)
    frame(stream, { type: 'delta', content: 'late' })
    stream.client.resolve(200)
    if (stopResult === 'reject') h.stops[0].reject(new Error('synthetic stop failure'))
    else h.stops[0].resolve(stopResult)
    await stopping
    assert.equal(c.messages[1].content, 'partial')
    if (stopResult === 'reject') {
      assert.equal(c.busy, true)
      await answerProcessingCheck(h, 0, false, h.runtime.AgentConversationCodec.encodeMessages(c.messages))
    } else if (stopResult === false) {
      assert.equal(c.busy, true)
      assert.equal(c.processingNotice, '后台任务状态待确认。')
      assert.equal(c.notice, '当前没有可停止的后台任务，正在确认最新记录。')
      await answerProcessingCheck(h, 0, false, [
        message('final-user', 'user', 'question'),
        message('final-answer', 'assistant', '服务端最终答复', { status: 'done' }),
      ])
      assert.deepEqual(plain(c.messages.map(row => row.content)), ['question', '服务端最终答复', 'question', 'partial'])
      assert.equal(c.messages[1].id, 'final-answer')
      assert.equal(c.unconfirmedStart, c.messages[2].uiId)
      assert.equal(c.notice, '当前没有可停止的后台任务，已同步最新记录。')
    }
    assert.equal(c.busy, false)
    assert.equal(c.notice, stopResult === true ? '已停止后台任务。' : stopResult === false
      ? '当前没有可停止的后台任务，已同步最新记录。' : '停止请求失败，本地接收已取消，后台任务可能仍在运行。')
    assert.equal(h.histories.length, stopResult === false || stopResult === 'reject' ? 1 : 0)
    assert.equal(h.stops.length, 1)
    assert.equal(h.streams.length, 1)
  })
}

test('停止请求迟到结果不能覆盖切换后的新会话通知', async () => {
  const h = harness(), c = h.controller
  await c.send('question', [])
  const stopping = c.stop()
  c.newSession()
  h.stops[0].resolve(true)
  await stopping
  assert.equal(c.notice, '')
  assert.deepEqual(plain(c.messages), [])
  assert.equal(c.busy, false)
})

test('停止在途同会话发送、选择与历史读取被阻止，重复 stop 合并', async () => {
  const h = harness(), c = h.controller
  await open(h, 'session', [message('choice-message', 'assistant', '', { choices: [card()] })])
  await c.send('old question', [])
  const stopping = c.stop()
  const before = JSON.stringify(c.messages)
  const accepted = await c.send('must wait for stop', [])
  const selecting = c.choose('choice-message', 'choice', 'choose-a')
  const reading = c.openSession('session')
  const duplicate = c.stop()
  const observed = { accepted, streams: h.streams.length, callbacks: h.callbacks.length,
    histories: h.histories.length, stops: h.stops.length, messagesUnchanged: JSON.stringify(c.messages) === before }
  // 先释放合成 I/O，确保失败用例也不遗留未结算的 service 事务。
  h.stops.forEach(item => item.resolve(true))
  h.callbacks.forEach(item => item.resolve(callbackEnvelope({ already_selected: true })))
  h.histories.slice(1).forEach(item => item.resolve(history(h, 'session', [])))
  await stopping; await duplicate; await selecting; await reading
  c.dispose()
  await flush()
  assert.deepEqual(observed, { accepted: false, streams: 1, callbacks: 0, histories: 1, stops: 1, messagesUnchanged: true })
})

for (const next of ['new', 'other-session']) {
  test(`停止在途仍可切到 ${next}，旧停止回执不改变新流`, async () => {
    const h = harness(), c = h.controller
    await c.send('old question', [])
    const oldSession = c.sessionID
    const stopping = c.stop()
    if (next === 'new') c.newSession()
    else await open(h, 'other-session')
    assert.notEqual(c.sessionID, oldSession)
    assert.equal(await c.send('new question', []), true)
    const fresh = h.streams[1]
    headers(fresh)
    frame(fresh, { type: 'delta', content: 'fresh answer' })
    h.stops[0].resolve(true)
    await stopping
    assert.equal(c.notice, '')
    assert.equal(c.busy, true)
    assert.equal(fresh.client.destroys, 0)
    frame(fresh, { type: 'done' })
    await complete(fresh)
    assert.equal(c.messages.at(-1).content, 'fresh answer')
  })
}

test('旧停止回执 finally 不能释放新会话仍在途的停止 gate', async () => {
  const h = harness(), c = h.controller
  await c.send('old', [])
  const oldStop = c.stop()
  c.newSession()
  await c.send('fresh', [])
  const freshStop = c.stop()
  h.stops[0].resolve(true)
  await oldStop
  const acceptedWhileStopping = await c.send('must remain blocked', [])
  h.stops[1].resolve(false)
  await freshStop
  assert.equal(await c.send('after stop finished', []), true)
  c.dispose()
  await flush()
  assert.equal(acceptedWhileStopping, false)
})

test('停止 A 在途切到 B 再回 A，仍不能向尚待停止的同一后台会话发新流', async () => {
  const h = harness(), c = h.controller
  await open(h, 'session-A')
  await c.send('old A', [])
  const stopping = c.stop()
  await open(h, 'session-B')
  await open(h, 'session-A')
  const accepted = await c.send('must wait for original stop A', [])
  const streamCount = h.streams.length
  h.stops[0].resolve(true)
  await stopping
  c.dispose()
  await flush()
  assert.equal(accepted, false)
  assert.equal(streamCount, 1)
})

for (const stopped of [true, false]) test(`停止回执 ${stopped} 先完成后迟到旧 processing 历史不能重新复活忙碌状态`, async () => {
  const h = harness(), c = h.controller
  await open(h, 'session-A')
  await c.send('old A', [])
  const stopping = c.stop()
  await open(h, 'session-B')
  const reading = c.openSession('session-A')
  const pendingHistory = h.histories.at(-1)
  h.stops[0].resolve(stopped)
  await stopping
  assert.equal(c.busy, true)
  pendingHistory.resolve(history(h, 'session-A', [message('old', 'assistant', 'old background')], true))
  await reading
  assert.equal(c.messages.some(item => item.id === 'old'), false)
  assert.equal(c.loading, false)
  assert.equal(c.busy, true)
  await answerProcessingCheck(h, h.histories.length - 1, false)
  assert.equal(c.busy, false)
  assert.notEqual(c.notice, stopped ? '已停止后台任务。' : '当前没有可停止的后台任务。')
  c.dispose()
  await flush()
})

test('回调经 service 完整信封消费，双击和重复领取最多产生一次 echo_user=false 续发', async () => {
  const h = harness(), c = h.controller
  await open(h, 'session', [message('choice-message', 'assistant', '', { choices: [card()] })], false,
    { original_chat_id: 'original-chat' })
  const first = c.choose('choice-message', 'choice', 'choose-a')
  const duplicate = c.choose('choice-message', 'choice', 'choose-a')
  assert.equal(c.isCallbackPending('choice'), true)
  assert.equal(h.callbacks.length, 1)
  assert.deepEqual(h.callbacks[0].payload, { session_id: 'session', callback_data: 'choose-a',
    original_message_id: 'choice-message', original_chat_id: 'original-chat' })
  h.callbacks[0].resolve(callbackEnvelope())
  await first
  await duplicate
  assert.equal(c.isCallbackPending('choice'), false)
  assert.equal(h.streams.length, 1)
  assert.deepEqual(plain(h.streams[0].payload), { text: 'value-a', display_text: 'description', session_id: 'session',
    echo_user: false, original_message_id: 'choice-message', original_chat_id: 'original-chat',
    choice_selection: callbackEnvelope().data.choice_selection })
  assert.equal(c.messages.length, 1)
  assert.equal(c.messages[0].choices[0].status, 'selected')
  assert.deepEqual(plain(c.messages[0].choices[0].button_rows), card().button_rows)
  await c.choose('choice-message', 'choice', 'choose-a')
  assert.equal(h.callbacks.length, 1)
  const stream = h.streams[0]
  headers(stream)
  frame(stream, { type: 'delta', content: 'callback answer' })
  frame(stream, { type: 'done' })
  await complete(stream)
  assert.equal(c.messages.filter(item => item.role === 'user').length, 0)
  assert.equal(c.messages.at(-1).content, 'callback answer')
})

test('already_selected 回执只恢复卡片反馈，不启动新续流', async () => {
  const h = harness(), c = h.controller
  await open(h, 'session', [message('choice-message', 'assistant', '', { choices: [card()] })])
  const selecting = c.choose('choice-message', 'choice', 'choose-a')
  h.callbacks[0].resolve(callbackEnvelope({ already_selected: true }))
  await selecting
  assert.equal(h.streams.length, 0)
  assert.equal(c.messages[0].choices[0].status, 'selected')
  assert.equal(c.notice, '该选择已经处理。')
})

for (const failure of ['business', 'malformed', 'network']) {
  test(`回调 ${failure} 失败不选择卡片，释放 pending 后可显式重试`, async () => {
    const h = harness(), c = h.controller
    await open(h, 'session', [message('choice-message', 'assistant', '', { choices: [card()] })])
    const before = JSON.stringify(c.messages)
    const selecting = c.choose('choice-message', 'choice', 'choose-a')
    if (failure === 'network') h.callbacks[0].reject(new Error('synthetic HTTP failure'))
    else h.callbacks[0].resolve(failure === 'business'
      ? { success: false, message: 'not accepted', data: null } : { success: true, message: '', data: {} })
    await selecting
    assert.equal(JSON.stringify(c.messages), before)
    assert.equal(c.isCallbackPending('choice'), false)
    assert.equal(h.streams.length, 0)
    assert.equal(c.notice, failure === 'business' ? 'not accepted' : '选择提交失败，请重试。')
    const retry = c.choose('choice-message', 'choice', 'choose-a')
    assert.equal(h.callbacks.length, 2)
    h.callbacks[1].resolve(callbackEnvelope({ already_selected: true }))
    await retry
    assert.equal(c.messages[0].choices[0].status, 'selected')
  })
}

for (const change of ['detach', 'new', 'scope', 'stop', 'dispose']) {
  test(`回调在 ${change} 后迟到不能选择旧卡片或产生续流`, async () => {
    const h = harness(), c = h.controller
    await open(h, 'session', [message('choice-message', 'assistant', '', { choices: [card()] })])
    const selecting = c.choose('choice-message', 'choice', 'choose-a')
    let stopping
    if (change === 'detach') { c.detach(); c.attach(() => {}) }
    else if (change === 'new') c.newSession()
    else if (change === 'scope') { h.setScope('other-scope'); c.dispose() }
    else if (change === 'stop') stopping = c.stop()
    else c.dispose()
    const before = JSON.stringify(c.messages)
    h.callbacks[0].resolve(callbackEnvelope())
    await selecting
    if (stopping) { h.stops[0].resolve(false); await stopping }
    assert.equal(JSON.stringify(c.messages), before)
    assert.equal(h.streams.length, 0)
    assert.equal(c.isCallbackPending('choice'), false)
  })
}

/** 用已发出的 quiet GET 回答权威状态，不替生产控制器主动调用 openSession。 */
async function answerProcessingCheck(h, index, processing, messages = []) {
  const request = h.histories[index]
  assert.ok(request, `后台确认应自动发出第${index + 1}个详情请求`)
  request.resolve(history(h, request.sessionID, messages, processing))
  await flush()
}

// 旧 false 不能证明断流后的后台已结束；每种实际传输失败都须先确认，再由权威 false 解锁。
for (const initial of [false, true]) for (const failure of ['eof', 'network', 'json', 'known']) {
  test(`后台确认/${initial}/${failure}首轮立即且true后受控轮询false`, async () => {
    const h = harness(), c = h.controller
    try {
      await open(h, 'session', [], initial)
      if (initial) await answerProcessingCheck(h, 1, true)
      const baseline = h.histories.length
      await c.send('question', [])
      const stream = h.streams[0]
      headers(stream)
      frame(stream, { type: 'start', session_id: 'session', assistant_message_id: 'own' })
      frame(stream, { type: 'delta', content: 'partial' })
      frame(stream, { type: 'thinking', status: 'running' })
      frame(stream, { type: 'tool', tool_id: 'running', tool_name: 'search', status: 'running' })
      if (failure === 'network') stream.client.reject(new Error('synthetic network'))
      else if (failure === 'json') malformed(stream)
      else if (failure === 'known') frame(stream, { type: 'done', assistant_message_id: false })
      else stream.client.resolve(200)
      await flush()
      assert.equal(c.messages.at(-1).status, 'error')
      assert.equal(c.messages.at(-1).content, 'partial')
      assert.equal(c.messages.at(-1).thinking, false)
      assert.equal(c.messages.at(-1).tools[0].status, 'error')
      assert.equal(c.busy, true)
      assert.match(c.processingNotice, /待确认/)
      const interrupted = c.notice
      assert.notEqual(interrupted, '')
      assert.equal(h.histories.length, baseline + 1)
      assert.equal(c.loading, false)
      await answerProcessingCheck(h, baseline, true)
      assert.equal(c.busy, true)
      assert.equal(c.notice, interrupted)
      assert.equal(h.runtime.timers.size, 1)
      assert.equal(h.histories.length, baseline + 1)
      h.runtime.timers.runNext()
      await flush()
      await answerProcessingCheck(h, baseline + 1, false, [message('final', 'assistant', '权威完成')])
      assert.equal(c.busy, false)
      assert.equal(c.processingNotice, '')
      assert.equal(c.messages[0].content, '权威完成')
      assert.equal(c.notice, interrupted)
      assert.equal(h.runtime.timers.size, 0)
      assert.equal(h.streams.length, 1)
      assert.equal(h.stops.length, 0)
    } finally { c.dispose() }
  })
}

for (const terminal of ['done', 'error']) test(`后台确认/正常${terminal}不新增无必要GET`, async () => {
  const h = harness(), c = h.controller
  try {
    await c.send('question', [])
    const stream = h.streams[0]
    headers(stream)
    frame(stream, { type: 'delta', content: 'answer' })
    frame(stream, terminal === 'done' ? { type: terminal } : { type: terminal, message: '业务错误' })
    await complete(stream)
    assert.equal(c.busy, false)
    assert.equal(h.histories.length, 0)
    assert.equal(h.runtime.timers.size, 0)
  } finally { c.dispose() }
})

test('后台确认/失败不清旧processing和正文且受控重试', async () => {
  const h = harness(), c = h.controller
  try {
    await open(h, 'session', [message('old', 'assistant', '原文')], true)
    assert.equal(h.histories.length, 2)
    h.histories[1].reject(new Error('synthetic history failure'))
    await flush()
    assert.equal(c.busy, true)
    assert.equal(c.adapter.isProcessing, true)
    assert.equal(c.messages[0].content, '原文')
    assert.match(c.processingNotice, /失败/)
    assert.equal(h.runtime.timers.size, 1)
    h.runtime.timers.runNext()
    await flush()
    await answerProcessingCheck(h, 2, false, [message('final', 'assistant', '完成')])
    assert.equal(c.busy, false)
    assert.equal(c.messages[0].content, '完成')
  } finally { c.dispose() }
})

test('后台确认/detach撤销结果且attach重新确认并保持单个在途owner', async () => {
  const h = harness(), c = h.controller
  try {
    await open(h, 'session', [], true)
    assert.equal(h.histories.length, 2)
    c.detach()
    c.attach(() => {})
    assert.equal(h.histories.length, 2)
    await answerProcessingCheck(h, 1, false, [message('stale', 'assistant', '旧结果')])
    assert.equal(c.busy, true)
    assert.equal(c.messages.some(item => item.id === 'stale'), false)
    assert.equal(h.histories.length, 3)
    await answerProcessingCheck(h, 2, true)
    assert.equal(h.runtime.timers.size, 1)
    c.detach()
    assert.equal(h.runtime.timers.size, 0)
    c.attach(() => {})
    await flush()
    assert.equal(h.histories.length, 4)
    await answerProcessingCheck(h, 3, false)
    assert.equal(c.busy, false)
  } finally { c.dispose(); assert.equal(h.runtime.timers.size, 0) }
})

for (const change of ['send', 'callback', 'manual', 'session', 'scope']) {
  test(`后台确认/${change}撤销旧GET且旧finally不抢新资格`, async () => {
    const h = harness(), c = h.controller
    try {
      await open(h, 'session', [message('choice-message', 'assistant', '原文', { choices: [card()] })], true)
      assert.equal(h.histories.length, 2)
      let pending
      if (change === 'send') {
        await c.send('new', [])
        const stream = h.streams[0]
        headers(stream)
        frame(stream, { type: 'delta', content: 'new answer' })
        frame(stream, { type: 'done' })
        await complete(stream)
      } else if (change === 'callback') {
        pending = c.choose('choice-message', 'choice', 'choose-a')
      } else if (change === 'manual') pending = c.openSession('session')
      else if (change === 'session') pending = c.openSession('other')
      else h.setScope('new-scope')
      const before = plain(c.messages)
      await answerProcessingCheck(h, 1, false, [message('stale', 'assistant', '旧结果')])
      if (change === 'scope') {
        assert.deepEqual(plain(c.messages), [])
        assert.equal(h.runtime.timers.size, 0)
        return
      }
      assert.deepEqual(plain(c.messages), before)
      if (change === 'callback') {
        assert.equal(h.histories.length, 2)
        h.callbacks[0].resolve(callbackEnvelope({ already_selected: true }))
        await pending
        await flush()
        await answerProcessingCheck(h, 2, false)
      } else if (change === 'manual' || change === 'session') {
        await answerProcessingCheck(h, 2, false, [message('fresh', 'assistant', '新权威')])
        await pending
      } else await answerProcessingCheck(h, 2, false)
      assert.equal(c.busy, false)
      assert.equal(c.messages.some(item => item.id === 'stale'), false)
    } finally { c.dispose() }
  })
}

for (const stopped of [true, false, 'reject']) test(`后台确认/stop${stopped}撤销旧poll并保留失败状态`, async () => {
  const h = harness(), c = h.controller
  try {
    await open(h, 'session', [message('old', 'assistant', '原文')], true)
    const stopping = c.stop()
    assert.equal(c.adapter.isProcessing, true)
    assert.equal(c.busy, true)
    if (stopped === 'reject') h.stops[0].reject(new Error('synthetic stop failure'))
    else h.stops[0].resolve(stopped)
    await stopping
    await answerProcessingCheck(h, 1, true, [message('stale', 'assistant', '旧轮询')])
    assert.equal(c.messages[0].content, '原文')
    if (stopped === false) {
      assert.equal(c.adapter.isProcessing, true)
      assert.equal(c.busy, true)
      assert.equal(c.processingNotice, '后台任务状态待确认。')
      assert.equal(c.notice, '当前没有可停止的后台任务，正在确认最新记录。')
      await answerProcessingCheck(h, 2, false, [message('complete', 'assistant', '服务端最终答复')])
      assert.equal(c.messages.at(-1).content, '服务端最终答复')
      assert.equal(c.notice, '当前没有可停止的后台任务，已同步最新记录。')
    } else if (stopped === 'reject') {
      assert.equal(c.adapter.isProcessing, true)
      assert.equal(c.busy, true)
      assert.match(c.notice, /停止请求失败/)
      await answerProcessingCheck(h, 2, false, [message('complete', 'assistant', '完成')])
    }
    assert.equal(c.busy, false)
    assert.equal(h.runtime.timers.size, 0)
  } finally { c.dispose() }
})

for (const route of ['start', 'direct']) for (const terminal of ['done', 'error', 'eof']) {
  test(`后台确认/恢复期间ACK${route}/${terminal}不能清需求`, async () => {
    const h = harness(), c = h.controller
    try {
      await open(h, 'session', [], true)
      await answerProcessingCheck(h, 1, true)
      await c.send('补充', [])
      const ack = h.streams[0]
      headers(ack, 'steering')
      if (route === 'start') frame(ack, { type: 'start', session_id: 'session', assistant_message_id: 'ack' })
      if (terminal !== 'eof') frame(ack, terminal === 'done' ? { type: terminal, assistant_message_id: 'ack' }
        : { type: terminal, assistant_message_id: 'ack', message: '补充失败' })
      await complete(ack)
      assert.equal(c.adapter.isProcessing, true)
      assert.equal(c.busy, true)
      await answerProcessingCheck(h, 2, false)
      assert.equal(c.busy, false)
    } finally { c.dispose() }
  })
}

// 一个断流和另一个正常终态不能互相取消后台确认；仅最后一条 HTTP 退出后发起权威 GET。
test('后台确认/并行流和HTTP尾都退出才确认且不覆盖新正文', async () => {
  const h = harness(), c = h.controller
  try {
    await c.send('first', [])
    const first = h.streams[0]
    headers(first)
    frame(first, { type: 'delta', content: 'first partial' })
    await c.send('second', [])
    const second = h.streams[1]
    headers(second)
    frame(second, { type: 'delta', content: 'second before' })
    await complete(first)
    assert.equal(h.histories.length, 0)
    frame(second, { type: 'delta', content: ' second after' })
    frame(second, { type: 'done' })
    assert.equal(h.histories.length, 0)
    assert.equal(c.messages.at(-1).content, 'second before second after')
    await complete(second)
    assert.equal(c.busy, true)
    assert.equal(h.histories.length, 1)
    await answerProcessingCheck(h, 0, false, h.runtime.AgentConversationCodec.encodeMessages(c.messages))
    assert.equal(c.busy, false)
    assert.equal(c.messages.at(-1).content, 'second before second after')
  } finally { c.dispose() }
})

// A→B→A 不复用旧 GET；停止成功或失败都形成迟到读取门禁，并始终由当前 owner 收尾。
for (const late of ['true', 'false', 'failure']) test(`后台确认/A-B-A旧${late}不能覆盖新会话`, async () => {
  const h = harness(), c = h.controller
  try {
    await open(h, 'A', [message('old', 'assistant', 'A old')], true)
    await open(h, 'B', [message('B', 'assistant', 'B')])
    await open(h, 'A', [message('fresh', 'assistant', 'A fresh')], true)
    assert.equal(h.histories.length, 4)
    if (late === 'failure') { h.histories[1].reject(new Error('old error')); await flush() }
    else await answerProcessingCheck(h, 1, late === 'true', [message('stale', 'assistant', 'stale')])
    assert.equal(c.messages[0].id, 'fresh')
    assert.equal(c.busy, true)
    assert.equal(h.histories.length, 5)
    await answerProcessingCheck(h, 4, false, [message('final', 'assistant', 'final')])
    assert.equal(c.busy, false)
    assert.equal(c.messages[0].id, 'final')
  } finally { c.dispose() }
})

// 停止失败先于进入原会话时发出的详情返回：旧 false 也不能伪造后台已结束。
test('后台确认/stop失败形成内容门禁拒绝切回会话的迟到false', async () => {
  const h = harness(), c = h.controller
  try {
    await open(h, 'A')
    const stopping = c.stop()
    await open(h, 'B')
    const reading = c.openSession('A')
    h.stops[0].reject(new Error('synthetic stop failure'))
    await stopping
    h.histories[2].resolve(history(h, 'A', [message('stale', 'assistant', '旧false')], false))
    await reading
    assert.equal(c.loading, false)
    assert.equal(c.busy, true)
    assert.equal(c.messages.some(item => item.id === 'stale'), false)
    assert.equal(c.notice.includes('停止请求失败'), false)
    await answerProcessingCheck(h, 3, false)
    assert.equal(c.busy, false)
  } finally { c.dispose() }
})

// 服务端会话同名不等于同一页面效果代次：旧 stop 成功和失败均不能写回重新打开的 A。
for (const outcome of [true, false, 'failure']) test(`后台确认/旧stop${outcome}不能写回A-B-A新代次`, async () => {
  const h = harness(), c = h.controller
  try {
    await open(h, 'A', [message('old', 'assistant', '旧A')])
    const stopping = c.stop()
    await open(h, 'B')
    await open(h, 'A', [message('fresh', 'assistant', '新A')])
    const before = plain(c.messages)
    if (outcome === 'failure') h.stops[0].reject(new Error('old stop failure'))
    else h.stops[0].resolve(outcome)
    await stopping
    assert.equal(c.notice, '')
    assert.deepEqual(plain(c.messages), before)
    assert.equal(c.busy, true)
    assert.equal(c.loading, false)
    assert.match(c.processingNotice, /待确认/)
    assert.equal(h.histories.length, 4)
    await answerProcessingCheck(h, 3, true)
    assert.equal(c.busy, true)
    h.runtime.timers.runNext()
    await flush()
    await answerProcessingCheck(h, 4, false, [message('final', 'assistant', '新A权威完成')])
    assert.equal(c.busy, false)
    assert.equal(c.notice, '')
    assert.equal(c.messages[0].content, '新A权威完成')
  } finally { c.dispose() }
})

/** 反馈已经保存，续流在收到业务终态前中断。历史回读故意返回旧卡片。 */
async function interruptedChoice(startThrows = false) {
  const h = harness(), c = h.controller
  const row = message('choice-message', 'assistant', '', { choices: [card()] })
  await open(h, 'session', [row], false, { original_chat_id: 'origin' })
  const start = c.service.startAgentChatPayload
  if (startThrows) c.service.startAgentChatPayload = () => { throw new Error('start failed') }
  const selecting = c.choose('choice-message', 'choice', 'choose-a')
  h.callbacks[0].resolve(callbackEnvelope())
  await selecting
  c.service.startAgentChatPayload = start
  if (!startThrows) await complete(h.streams[0], 503)
  h.histories.at(-1).resolve(history(h, 'session', [row]))
  await flush()
  return h
}

for (const claimed of [true, false]) test('用户明确恢复时复查首次选择，领取状态 ' + claimed, async () => {
  const h = await interruptedChoice(!claimed), c = h.controller
  assert.equal(c.choiceRecovery('choice-message', 'choice'), 'modern')
  assert.equal(h.callbacks.length, 1)
  await c.choose('choice-message', 'choice', 'choose-a')
  assert.equal(h.callbacks.length, 1)
  const check = c.recoverChoice('choice-message', 'choice')
  await c.recoverChoice('choice-message', 'choice')
  assert.equal(h.callbacks.length, 2)
  assert.deepEqual(h.callbacks[1].payload, h.callbacks[0].payload)
  h.callbacks[1].resolve(callbackEnvelope({ already_selected: claimed }))
  await check
  assert.equal(h.streams.length, 1)
  assert.equal(c.choiceRecovery('choice-message', 'choice'), '')
  assert.equal(c.messages[0].choices[0].status, 'selected')
  if (claimed) assert.equal(h.histories.length, 3)
  else {
    assert.equal(h.streams[0].payload.original_chat_id, 'origin')
    assert.equal(h.streams[0].payload.echo_user, false)
    headers(h.streams[0])
    frame(h.streams[0], { type: 'done' })
    await complete(h.streams[0])
    assert.equal(c.choiceRecovery('choice-message', 'choice'), '')
  }
  c.dispose()
})

for (const change of ['detach', 'stop', 'switch', 'auth', 'invalid', 'network', 'refused']) {
  test('复查失败或归属撤销后不再派发 ' + change, async () => {
    const h = await interruptedChoice(), c = h.controller
    const check = c.recoverChoice('choice-message', 'choice')
    if (change === 'detach') { c.detach(); c.attach(() => {}) }
    if (change === 'stop') { void c.stop(); h.stops[0].resolve(true) }
    if (change === 'switch') c.newSession()
    if (change === 'auth') h.setScope('different')
    if (change === 'network') h.callbacks[1].reject(new Error('network'))
    else if (change === 'refused') h.callbacks[1].resolve({ success: false, message: '拒收', data: null })
    else h.callbacks[1].resolve(callbackEnvelope(change === 'invalid' ? { message: 'another' } : {}))
    await check
    assert.equal(h.streams.length, 1)
    if (['detach', 'invalid', 'network', 'refused'].includes(change)) {
      assert.equal(c.choiceRecovery('choice-message', 'choice'), 'modern')
    }
    c.dispose()
  })
}

for (const action of ['switch', 'delete', 'logout', 'stop', 'done']) {
  test('续流仍在途时只为未完成且保留的会话记录恢复入口 ' + action, async () => {
    const h = harness(), c = h.controller
    const row = message('choice-message', 'assistant', '', { choices: [card()] })
    await open(h, 'session', [row])
    const selecting = c.choose('choice-message', 'choice', 'choose-a')
    h.callbacks[0].resolve(callbackEnvelope())
    await selecting
    if (action === 'done') {
      headers(h.streams[0])
      frame(h.streams[0], { type: 'done' })
    }
    if (action === 'stop') {
      const stopped = c.stop()
      h.stops[0].resolve(false)
      await stopped
      h.histories.at(-1).resolve(history(h, 'session', [row]))
      await flush()
    } else {
      if (action === 'delete') c.forgetDeletedSession('session')
      else if (action === 'logout') c.dispose()
      else c.newSession()
      assert.deepEqual(plain(c.pendingSessions), action === 'switch' ? ['session'] : [])
      assert.equal(c.choiceRecovery('choice-message', 'choice'), '')
      if (action !== 'logout') await open(h, 'session', [row])
    }
    assert.equal(c.choiceRecovery('choice-message', 'choice'), ['switch', 'stop'].includes(action) ? 'modern' : '')
    assert.equal(h.callbacks.length, 1)
    assert.equal(h.streams.length, 1)
    c.dispose()
    assert.deepEqual(plain(c.pendingSessions), [])
  })
}

/** 显式无主和其他账号的历史只读，切回自己会话可以正常发送。 */
test('只读历史不会发起请求、清空草稿或停止他人的任务', async () => {
  const h = harness()
  for (const owner of [null, 'other']) {
    await open(h, 'session', [], true, { user_id: owner })
    assert.equal(h.controller.readOnly, true)
    assert.equal(h.controller.busy, false)
    assert.equal(await h.controller.send('保留草稿', []), false)
    await h.controller.stop()
    assert.equal(h.streams.length + h.stops.length + h.controller.messages.length, 0)
  }
  await open(h, 'mine', [], false, { user_id: '42' })
  assert.equal(h.controller.readOnly, false)
  assert.equal(await h.controller.send('本人', []), true)
  h.controller.dispose()
})
