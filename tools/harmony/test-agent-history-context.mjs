/** 历史读取使用生产归约器独立上下文，不创建假流或改变回调撤销代次。 */
import assert from 'node:assert/strict'
import test from 'node:test'
import { conversationRuntime, plain } from './agent-conversation-test-runtime.mjs'

const { AgentConversationAdapter: Adapter, AgentConversationCodec: Codec,
  AgentConversationCallbacks: Callbacks } = conversationRuntime()

/** 生成只有真实服务端消息的严格详情。 */
function history(session = 'session', text = '历史', processing = false) {
  return Codec.history({ session_id: session, is_processing: processing, messages: [
    { id: 'wire', role: 'assistant', createdAt: 1, content: text },
  ] })
}

test('独立详情读取不登记 SSE、不制造 busy、不撤销 callback 代次', () => {
  const a = new Adapter('scope', 'session')
  const generation = a.getGeneration()
  const read = a.beginHistoryRead()
  assert.equal(a.hasOpenRequests, false)
  assert.equal(a.activeRun, undefined)
  assert.equal(a.getGeneration(), generation)
  assert.equal(a.restoreHistory(history(), read).kind, 'applied')
  assert.equal(a.messages[0].content, '历史')
  assert.equal(a.hasOpenRequests, false)
})

test('乱序详情只能采用最后一次读取，过期结果不修改 processing 或消息', () => {
  const a = new Adapter('scope', 'session')
  const old = a.beginHistoryRead(), current = a.beginHistoryRead()
  assert.equal(a.restoreHistory(history('session', '新'), current).kind, 'applied')
  assert.equal(a.restoreHistory(history('session', '旧', true), old).kind, 'ignored')
  assert.equal(a.messages[0].content, '新')
  assert.equal(a.isProcessing, false)
})

for (const action of ['cancel', 'invalidate', 'session']) {
  test(`历史读取在 ${action} 撤销后不能覆盖新状态`, () => {
    const a = new Adapter('scope', 'session', history().messages)
    const read = a.beginHistoryRead(), before = plain(a.messages)
    if (action === 'cancel') a.cancelRequests()
    else a.invalidate(action === 'session' ? 'other' : undefined)
    assert.equal(a.restoreHistory(history('session', '过期'), read).kind, 'ignored')
    assert.deepEqual(plain(a.messages), before)
  })
}

test('同会话历史刷新保留行 uiId 和尚在途选择事务资格', () => {
  const choice = { id: 'c', prompt: '选项', buttons: [{ label: '确认', callback_data: 'data' }], button_rows: [] }
  const row = Codec.message({ id: 'wire', role: 'assistant', createdAt: 1, content: '历史', choices: [choice] })
  row.uiId = 'stable-local'
  const a = new Adapter('scope', 'session', [row]), callbacks = new Callbacks(a)
  const transaction = callbacks.begin('c', row.uiId, 'data')
  assert.ok(transaction)
  const next = Codec.history({ session_id: 'session', is_processing: false, messages: [
    { ...Codec.encodeMessage(row), content: '刷新' },
  ] })
  a.restoreHistory(next, a.beginHistoryRead())
  assert.equal(a.messages[0].uiId, 'stable-local')
  assert.equal(callbacks.requestPayload(transaction).callback_data, 'data')
  assert.equal(a.hasOpenRequests, false)
})

test('详情目标身份错误明确要求恢复，空 processing 历史保留当前消息', () => {
  const a = new Adapter('scope', 'session', history().messages)
  assert.equal(a.restoreHistory(history('other'), a.beginHistoryRead()).kind, 'recoveryRequired')
  const before = plain(a.messages)
  const empty = Codec.history({ session_id: 'session', messages: [], is_processing: true })
  assert.equal(a.restoreHistory(empty, a.beginHistoryRead()).kind, 'applied')
  assert.deepEqual(plain(a.messages), before)
  assert.equal(a.isProcessing, true)
  assert.equal(a.hasOpenRequests, false)
})
