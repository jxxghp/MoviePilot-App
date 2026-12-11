/** 独立执行 Harmony Agent 规范核心的原子性、身份和生命周期边界；不替代页面或设备验收。 */
import assert from 'node:assert/strict'
import test from 'node:test'
import { conversationRuntime, plain } from './agent-conversation-test-runtime.mjs'

const { AgentConversationCodec: Codec, AgentConversationAdapter: Adapter,
  AgentConversationCallbacks: Callbacks } = conversationRuntime()

/** 用固定时钟创建只有一份规范消息数组的生产适配器。 */
function adapter(messages = []) { return new Adapter('scope', 'session', messages, () => 1000) }

/** 通过真实 JSON 字节边界应用一个服务端对象。 */
function apply(a, context, event, header, name = 'message') {
  return a.apply(name, JSON.stringify(event), header, context)
}

/** 创建独立定义的合法 wire 消息，补缺省仅由生产 codec 负责。 */
function message(id, role = 'assistant', extra = {}) {
  return Codec.message({ id, role, createdAt: 1, content: '', ...extra })
}

/** 为正常流绑定不同的 UI 和服务端助手身份。 */
function start(a, run = 'main', ui = 'a', wire = 'a-wire', user = '') {
  const context = a.registerRequest(run, ui, user)
  apply(a, context, { type: 'start', session_id: 'session', assistant_message_id: wire })
  return context
}

/** 正文相同的输入必须通过稳定 steering ID 关联，不能以内容猜测。 */
function steering(extra = {}) {
  return {
    type: 'steering', status: 'applied', message_id: 'stable', assistant_message_id: 'a-wire',
    continuation_message_id: 'after', display_message: {
      id: 'server-user', role: 'user', createdAt: 500, content: '补充',
      steering_message_id: 'stable', segments: [{ type: 'text', content: '补充' }],
    }, ...extra,
  }
}

/** 完整目标提供独立有效基线，单个坏字段不会被其他错误掩盖。 */
function replacement() {
  return { id: 'a', content: 'new', status: 'done', tools: [], attachments: [], choices: [], segments: [] }
}

const malformed = [
  ['delta-number', { type: 'delta', content: 123 }],
  ['delta-null', { type: 'delta', content: null }],
  ['delta-missing', { type: 'delta' }],
  ['delta-bad-alias', { type: 'delta', content: false, delta: 'valid-fallback' }],
  ['tool-status', { type: 'tool', tool_id: 't', status: 'not-a-state' }],
  ['tool-message', { type: 'tool', message: false }],
  ['tool-empty-id', { type: 'tool', tool_id: '', status: 'running' }],
  ['thinking-negative', { type: 'thinking', status: 'done', elapsed_ms: -1 }],
  ['thinking-boolean', { type: 'thinking', status: 'running', started_at: true }],
  ['thinking-status', { type: 'thinking', status: 'error' }],
  ['thinking-missing-status', { type: 'thinking', elapsed_ms: 1 }],
  ['start-missing-session', { type: 'start', assistant_message_id: 'wire' }],
  ['start-bad-session', { type: 'start', session_id: 5, assistant_message_id: 'wire' }],
  ['attachment-negative', { type: 'attachment', attachment: { kind: 'file', url: 'url', size: -1 } }],
  ['attachment-boolean-size', { type: 'attachment', attachment: { kind: 'file', url: 'url', size: true } }],
  ['attachment-digest', { type: 'attachment', attachment: { kind: 'file', url: 'url', sha256: 'wrong' } }],
  ['attachment-missing', { type: 'attachment' }],
  ['choice-bad-prompt', { type: 'choice', choice: { id: 'c', prompt: 7 } }],
  ['choice-empty-button', { type: 'choice', choice: { id: 'c', buttons: [{ label: '', callback_data: 'data' }] } }],
  ['replacement-bad-content', { type: 'message_update', target_message: { ...replacement(), content: 123 } }],
  ['replacement-bad-tool', { type: 'message_update', target_message: { ...replacement(), tools: [{ id: 't', message: false }] } }],
  ['steering-bad-created-at', steering({ display_message: { id: 'user', role: 'user', createdAt: 'bad', content: 'input' } })],
  ['steering-bad-attachment', steering({ display_message: { id: 'user', role: 'user', createdAt: 500, content: 'input', attachments: [{ kind: 'file', url: '' }] } })],
  ['steering-wrong-role', steering({ display_message: { id: 'user', role: 'assistant', createdAt: 500, content: 'input' } })],
  ['steering-missing-display', { type: 'steering', status: 'applied', message_id: 'stable', continuation_message_id: 'after' }],
  ['steering-missing-continuation', { type: 'steering', status: 'applied', message_id: 'stable', display_message: { id: 'user', role: 'user', createdAt: 500, content: 'input' } }],
  ['protected-bad-content', { type: 'interaction-protected', content: 123 }],
  ['done-bad-content', { type: 'done', content: false }],
  ['error-bad-message', { type: 'error', message: false }],
  ['wrong-type', { type: 123, content: 'text' }],
  ['unknown-known-field', { type: 'delta', content: 'text', unrecognized: true }],
]

for (const populated of [false, true]) {
  for (const [label, frame] of malformed) {
    test(`坏帧原子拒绝 ${populated ? '已有助手' : '空状态'} ${label}`, () => {
      const initial = populated ? [message('a', 'assistant', {
        content: 'old', status: 'streaming', thinking: true,
        tools: [{ id: 't', tool_name: 'search', message: 'tool', status: 'running' }],
        segments: [{ type: 'text', content: 'old' }, { type: 'tool', toolIndex: 0 }],
      })] : []
      const a = adapter(initial)
      a.setProtectedPresentationActive(true)
      const context = a.registerRequest('main', 'a')
      const before = JSON.stringify(a.messages)
      assert.throws(() => apply(a, context, frame))
      assert.equal(JSON.stringify(a.messages), before)
      assert.equal(a.isRequestOpen(context), true)
      assert.deepEqual(plain(a.protectedDeliveries), [])
    })
  }
}

test('未知帧忽略且坏 JSON 不创建助手，明确终态后不再接受正文', () => {
  const a = adapter()
  const c = a.registerRequest('main', 'a')
  for (const frame of [{ type: 'ping' }, { type: 'future-event', assistant_message_id: false, content: [1, 2] }]) {
    assert.equal(apply(a, c, frame).kind, 'ignored')
  }
  assert.throws(() => a.apply('message', '{', undefined, c))
  assert.deepEqual(plain(a.messages), [])
  apply(a, c, { type: 'delta', content: 'partial' })
  a.apply('message', '[DONE]', undefined, c)
  assert.equal(a.messages[0].status, 'done')
  assert.equal(apply(a, c, { type: 'delta', content: 'late' }).kind, 'ignored')
  assert.equal(a.messages[0].content, 'partial')
  assert.equal(a.finishRequest(c).kind, 'ignored')
})

test('同名工具跨历史和双主流保持独立，旧流终态不关闭新流', () => {
  const a = adapter([message('history', 'assistant', { tools: [{ id: 'same', message: 'old', status: 'running' }] })])
  const old = start(a, 'old', 'a', 'a-wire')
  const fresh = start(a, 'new', 'b', 'b-wire')
  apply(a, old, { type: 'tool', tool_id: 'same', status: 'done', assistant_message_id: 'a-wire' })
  apply(a, fresh, { type: 'tool', tool_id: 'same', status: 'running', assistant_message_id: 'b-wire' })
  apply(a, old, { type: 'done' })
  assert.deepEqual(plain(a.messages.map(item => item.tools[0].status)), ['running', 'done', 'running'])
  assert.equal(a.isRequestOpen(fresh), true)
  assert.equal(a.hasOpenRequests, true)
  const before = JSON.stringify(a.messages)
  assert.equal(apply(a, fresh, { type: 'delta', assistant_message_id: 'history', content: 'wrong' }).kind, 'recoveryRequired')
  assert.equal(JSON.stringify(a.messages), before)
})

test('绑定服务端身份后不接受本地 UI 身份冒充显式助手', () => {
  const a = adapter()
  const c = start(a)
  const before = JSON.stringify(a.messages)
  assert.equal(apply(a, c, { type: 'delta', assistant_message_id: 'a', content: 'wrong' }).kind, 'recoveryRequired')
  assert.equal(JSON.stringify(a.messages), before)
  apply(a, c, { type: 'delta', assistant_message_id: 'a-wire', content: 'right' })
  assert.equal(a.messages[0].uiId, 'a')
  assert.equal(a.messages[0].id, 'a-wire')
  assert.equal(a.messages[0].content, 'right')
})

test('活动请求初始 UI 身份不能被第二条请求重绑或提前收口', () => {
  const a = adapter()
  const old = start(a, 'old', 'shared-local', 'old-wire')
  apply(a, old, { type: 'delta', content: 'old content' })
  const before = JSON.stringify(a.messages)
  assert.throws(() => a.registerRequest('fresh', 'shared-local'))
  assert.equal(JSON.stringify(a.messages), before)
  assert.equal(a.activeRun.runID, 'old')
  assert.equal(a.isRequestOpen(old), true)
  apply(a, old, { type: 'delta', assistant_message_id: 'old-wire', content: ' continues' })
  assert.equal(a.messages[0].content, 'old content continues')
  assert.equal(a.messages[0].id, 'old-wire')
})

test('活动请求 steering 续接 UI 身份也不能被另一条请求抢占', () => {
  const a = adapter()
  const old = start(a)
  apply(a, old, steering())
  const before = JSON.stringify(a.messages)
  assert.throws(() => a.registerRequest('fresh', 'after'))
  assert.equal(JSON.stringify(a.messages), before)
  assert.equal(a.activeRun.runID, 'main')
  assert.equal(a.isRequestOpen(old), true)
  apply(a, old, { type: 'delta', assistant_message_id: 'after', content: 'continuation' })
  assert.equal(a.messages.find(item => item.id === 'after').content, 'continuation')
  assert.equal(a.messages.filter(item => item.uiId === 'after').length, 1)
})

test('相同文本双输入、applied 先到和 ACK 乱序只通过稳定 ID 合并', () => {
  const a = adapter([message('initial', 'user', { content: '补充' })])
  const main = start(a, 'main', 'a', 'a-wire', 'initial')
  a.messages.push(message('pending-one', 'user', { content: '补充' }))
  const one = a.registerRequest('one', 'ack-one', 'pending-one')
  a.messages.push(message('pending-two', 'user', { content: '补充' }))
  const two = a.registerRequest('two', 'ack-two', 'pending-two')
  apply(a, main, steering())
  for (const id of ['initial', 'pending-one', 'pending-two']) assert.ok(a.messages.some(item => item.uiId === id))
  apply(a, two, { type: 'steering', status: 'queued', message_id: 'stable', content: '补充' }, 'steering')
  assert.equal(a.messages.find(item => item.id === 'server-user').uiId, 'pending-two')
  assert.ok(a.messages.some(item => item.uiId === 'pending-one'))
  apply(a, one, { type: 'steering', status: 'queued', message_id: 'stable-one', content: '补充' }, 'steering')
  assert.equal(a.messages.find(item => item.uiId === 'pending-one').steering_message_id, 'stable-one')
  assert.equal(a.messages.find(item => item.uiId === 'initial').steering_message_id ?? null, null)
  apply(a, two, { type: 'done' }, 'steering')
  apply(a, one, { type: 'done' }, 'steering')
  assert.equal(a.isRequestOpen(main), true)
  assert.equal(a.messages.some(item => item.uiId === 'ack-one' || item.uiId === 'ack-two'), false)
})

test('steering 后无显式 owner 的迟到工具仍归原段且不会复活终态', () => {
  const a = adapter()
  const c = start(a)
  apply(a, c, { type: 'tool', tool_id: 't', tool_name: 'search', status: 'running' })
  apply(a, c, steering())
  apply(a, c, { type: 'tool', tool_id: 't', status: 'done' })
  apply(a, c, { type: 'tool', tool_id: 't', status: 'running' })
  apply(a, c, { type: 'delta', assistant_message_id: 'after', content: '后文' })
  assert.equal(a.messages.find(item => item.id === 'a-wire').tools[0].status, 'done')
  assert.deepEqual(plain(a.messages.find(item => item.id === 'after').tools), [])
  assert.equal(a.messages.find(item => item.id === 'after').content, '后文')
})

test('保护展示关闭后旧请求不能在重新打开时写秘密，快照始终剔除秘密', () => {
  const a = adapter()
  a.setProtectedPresentationActive(true)
  const c = a.registerRequest('main', 'a')
  apply(a, c, { type: 'delta', content: 'before' })
  apply(a, c, { content: 'synthetic-secret-one' }, undefined, 'interaction-protected')
  apply(a, c, { type: 'delta', content: 'after' })
  assert.deepEqual(plain(a.protectedDeliveries.map(item => item.content)), ['synthetic-secret-one'])
  assert.equal(a.messages[0].content, 'beforeafter')
  assert.equal(a.snapshot(c).includes('synthetic-secret'), false)
  a.setProtectedPresentationActive(false)
  a.setProtectedPresentationActive(true)
  apply(a, c, { type: 'interaction-protected', content: 'synthetic-secret-late' })
  assert.deepEqual(plain(a.protectedDeliveries), [])
  apply(a, c, { type: 'delta', content: 'normal' })
  assert.equal(a.messages[0].content, 'beforeafternormal')
  const fresh = a.registerRequest('fresh', 'b')
  apply(a, fresh, { type: 'interaction-protected', content: 'synthetic-secret-fresh' })
  assert.deepEqual(plain(a.protectedDeliveries.map(item => item.content)), ['synthetic-secret-fresh'])
  assert.equal(a.snapshot(fresh).includes('synthetic-secret'), false)
})

test('停止只取消开放的当前工具，迟到事件与换代前历史不能恢复旧会话', () => {
  const a = adapter([message('history', 'assistant', { tools: [{ id: 'old', message: 'old', status: 'running' }] })])
  const c = a.registerRequest('main', 'a')
  apply(a, c, { type: 'thinking', status: 'running' })
  apply(a, c, { type: 'delta', content: 'partial' })
  for (const [tool_id, status] of [['running', 'running'], ['finished', 'done'], ['failed', 'error']]) {
    apply(a, c, { type: 'tool', tool_id, status })
  }
  a.cancelRequests()
  assert.equal(a.hasOpenRequests, false)
  assert.equal(a.messages[0].tools[0].status, 'running')
  assert.equal(a.messages[1].status, 'cancelled')
  assert.equal(a.messages[1].content, 'partial')
  assert.equal(a.messages[1].thinking, false)
  assert.deepEqual(plain(a.messages[1].tools.map(item => item.status)), ['cancelled', 'done', 'error'])
  const stopped = JSON.stringify(a.messages)
  assert.equal(apply(a, c, { type: 'delta', content: 'late' }).kind, 'ignored')
  assert.equal(a.finishRequest(c).kind, 'ignored')
  assert.equal(JSON.stringify(a.messages), stopped)
  const lateHistory = Codec.history({ session_id: 'session', is_processing: false, messages: [
    { id: 'resurrected', role: 'assistant', createdAt: 3, content: 'old' },
  ] })
  assert.equal(a.isCurrent(c), false)
  assert.equal(a.snapshot(c), undefined)
  a.replaceHistory(lateHistory, c)
  assert.equal(JSON.stringify(a.messages), stopped)
  a.invalidate('new-session')
  const after = JSON.stringify(a.messages)
  a.replaceHistory(lateHistory, c)
  assert.equal(JSON.stringify(a.messages), after)
  assert.equal(a.snapshot(c), undefined)
})

test('复用相同 run ID 的旧上下文不能修改新请求', () => {
  const a = adapter()
  const old = a.registerRequest('same', 'a')
  a.invalidate()
  const fresh = a.registerRequest('same', 'a')
  assert.equal(a.isCurrent(old), false)
  assert.equal(a.isCurrent(fresh), true)
  assert.equal(apply(a, old, { type: 'delta', content: 'late' }).kind, 'ignored')
  assert.deepEqual(plain(a.messages), [])
  apply(a, fresh, { type: 'delta', content: 'fresh' })
  assert.equal(a.messages[0].content, 'fresh')
})

for (const terminal of ['done', 'error']) {
  test(`显式停止也撤销已 ${terminal} 上下文的快照与迟到历史资格`, () => {
    const a = adapter()
    const c = a.registerRequest('main', 'a')
    apply(a, c, { type: 'delta', content: 'finished content' })
    apply(a, c, { type: terminal, ...(terminal === 'error' ? { message: 'synthetic failure' } : {}) })
    assert.equal(a.isCurrent(c), true)
    assert.equal(a.isRequestOpen(c), false)
    assert.ok(a.snapshot(c))
    const before = JSON.stringify(a.messages)
    a.cancelRequests()
    assert.equal(a.isCurrent(c), false)
    assert.equal(a.snapshot(c), undefined)
    a.replaceHistory(Codec.history({ session_id: 'session', is_processing: false, messages: [] }), c)
    assert.equal(JSON.stringify(a.messages), before)
  })
}

/** 原始选择字段独立给定，防止实现和断言共同丢字段。 */
function selection() {
  return { choice_id: 'c', title: 'title', prompt: 'prompt', selected_label: 'A',
    selected_value: 'value-a', selected_description: 'description',
    buttons: [{ label: 'A', callback_data: 'select-a', description: 'description' }],
    button_rows: [[{ label: 'B', callback_data: 'select-b' }]] }
}

/** 创建完整合法回执，变体仅修改需要验证的合同字段。 */
function envelope(data = {}) {
  const selected = selection()
  const { choice_id, ...feedback } = selected
  return { success: true, message: '', data: {
    message: 'value-a', already_selected: false, display_message: 'description',
    session_id: 'session', traditional: false, choice_selection: selected,
    feedback: { request_id: choice_id, ...feedback }, ...data,
  } }
}

/** 卡片仅存在于 adapter.messages，回调对象不持有第二份消息副本。 */
function callbackHarness() {
  const a = adapter([message('wire', 'assistant', { choices: [{ id: 'c', title: 'title', prompt: 'prompt',
    buttons: [{ label: 'A', callback_data: 'select-a', description: 'description' }],
    button_rows: [[{ label: 'B', callback_data: 'select-b' }]], status: 'pending' }] })])
  const callbacks = new Callbacks(a)
  const begin = (...original) => callbacks.begin('c', a.messages[0].uiId, 'select-a', ...original)
  return { a, callbacks, begin }
}

test('选择成功只领取一次完整续发效果，保留行布局和 echo_user=false', () => {
  const { a, callbacks, begin } = callbackHarness()
  const tx = begin()
  assert.ok(tx)
  assert.equal(begin(), undefined)
  assert.deepEqual(plain(callbacks.requestPayload(tx)), {
    session_id: 'session', callback_data: 'select-a', original_message_id: 'wire',
  })
  const outcome = callbacks.applyEnvelope(envelope(), tx)
  assert.equal(outcome.kind, 'followUp')
  assert.equal(outcome.effectID, tx.id)
  assert.deepEqual(plain(outcome.payload), { text: 'value-a', display_text: 'description', session_id: 'session',
    echo_user: false, original_message_id: 'wire', choice_selection: selection() })
  assert.deepEqual(plain(a.messages[0].choices[0]), { id: 'c', status: 'selected', ...selectionWithoutID() })
  assert.equal(callbacks.applyEnvelope(envelope(), tx).kind, 'rejected')
  assert.equal(begin(), undefined)
})

/** 卡片使用 id，反馈 selection 使用 choice_id；所有其余字段都应保留。 */
function selectionWithoutID() { const { choice_id, ...rest } = selection(); return rest }

test('已领取业务仅更新反馈卡片，不产生第二次续发', () => {
  const { a, callbacks, begin } = callbackHarness()
  const tx = begin()
  const outcome = callbacks.applyEnvelope(envelope({ already_selected: true }), tx)
  assert.equal(outcome.kind, 'feedbackOnly')
  assert.equal(outcome.payload, undefined)
  assert.equal(a.messages[0].choices[0].status, 'selected')
})

const badCallbacks = [
  ['success-type', { success: 'true', message: '', data: null }],
  ['message-missing', { success: true, data: envelope().data }],
  ['already-selected-type', envelope({ already_selected: 'true' })],
  ['data-missing-fields', { success: true, message: '', data: {} }],
  ['bad-origin', envelope({ original_chat_id: [] })],
  ['selection-bad-type', envelope({ choice_selection: { ...selection(), selected_label: 3 } })],
  ['wrong-session', envelope({ session_id: 'other' })],
  ['wrong-choice', envelope({ choice_selection: { ...selection(), choice_id: 'other' } })],
  ['missing-feedback', envelope({ feedback: null })],
  ['empty-command', envelope({ message: ' ' })],
  ['feedback-selection-mismatch', envelope({ feedback: { request_id: 'c', ...selectionWithoutID(), selected_value: 'different' } })],
]

for (const [label, raw] of badCallbacks) {
  test(`坏回执原子拒绝且显式取消后可重试 ${label}`, () => {
    const { a, callbacks, begin } = callbackHarness()
    const tx = begin()
    const before = JSON.stringify(a.messages)
    assert.throws(() => callbacks.applyEnvelope(raw, tx))
    assert.equal(JSON.stringify(a.messages), before)
    callbacks.cancel(tx)
    assert.ok(begin())
  })
}

test('业务失败不选择卡片且释放事务，网络取消和伪造对象不能领取', () => {
  const { a, callbacks, begin } = callbackHarness()
  const tx = begin()
  const before = JSON.stringify(a.messages)
  assert.equal(callbacks.applyEnvelope(envelope(), { ...tx }).kind, 'rejected')
  assert.deepEqual(plain(callbacks.applyEnvelope({ success: false, message: 'not accepted', data: null }, tx)),
    { kind: 'businessFailure', message: 'not accepted' })
  assert.equal(JSON.stringify(a.messages), before)
  const retry = begin()
  assert.ok(retry)
  callbacks.cancel(retry)
  assert.equal(callbacks.applyEnvelope(envelope(), retry).kind, 'rejected')
  assert.ok(begin())
})

for (const cancel of [false, true]) {
  test(`回调在${cancel ? '停止' : '换会话'}后失去请求和卡片写入资格`, () => {
    const { a, callbacks, begin } = callbackHarness()
    const tx = begin()
    if (cancel) a.cancelRequests()
    else a.invalidate('other')
    const before = JSON.stringify(a.messages)
    assert.equal(callbacks.requestPayload(tx), undefined)
    assert.equal(callbacks.applyEnvelope(envelope(), tx).kind, 'rejected')
    assert.equal(JSON.stringify(a.messages), before)
  })
}

for (const origin of ['original', 123, null]) {
  test(`传统回调请求和续发保留来源 ID 原始类型 ${origin === null ? 'null' : typeof origin}`, () => {
    const { callbacks, begin } = callbackHarness()
    const tx = begin(origin, origin)
    const request = callbacks.requestPayload(tx)
    assert.equal(request.original_message_id, origin)
    assert.equal(request.original_chat_id, origin)
    const outcome = callbacks.applyEnvelope({ success: true, message: '', data: {
      message: 'CALLBACK:select-a', already_selected: false, traditional: true, display_message: 'select-a',
      original_message_id: origin, original_chat_id: origin,
    } }, tx)
    assert.equal(outcome.kind, 'followUp')
    assert.equal(outcome.payload.original_message_id, origin)
    assert.equal(outcome.payload.original_chat_id, origin)
    assert.equal(outcome.payload.echo_user, false)
  })
}
