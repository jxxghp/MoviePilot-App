/** 执行真实 Harmony 回调字段存在性边界；保留 null、缺省、空值与原子预检的不同语义。 */
import assert from 'node:assert/strict'
import test from 'node:test'
import { conversationRuntime, plain } from './agent-conversation-test-runtime.mjs'

const { AgentConversationCodec: Codec, AgentConversationAdapter: Adapter,
  AgentConversationCallbacks: Callbacks } = conversationRuntime()

/** 以独立旧值创建真实规范卡片，点击按钮位于行布局中。 */
function harness(extra = {}) {
  const card = { id: 'choice', title: '旧标题', prompt: '旧提示',
    buttons: [{ label: '平铺按钮', callback_data: 'other' }],
    button_rows: [[{ label: '点选按钮', callback_data: 'clicked', description: null }]],
    selected_label: '旧标签', selected_value: '旧值', selected_description: '旧描述', ...extra }
  const message = Codec.message({ id: 'wire', role: 'assistant', createdAt: 1, choices: [card] })
  const adapter = new Adapter('scope', 'session', [message], () => 1000)
  const callbacks = new Callbacks(adapter)
  const transaction = callbacks.begin('choice', message.uiId, 'clicked', 12, 'old-chat')
  assert.ok(transaction)
  return { adapter, callbacks, transaction }
}

/** 构造传统回执，省略字段保持缺省而不替测试补齐选择快照。 */
function traditional(extra = {}) {
  return { success: true, message: '', data: { message: '继续', display_message: '',
    already_selected: false, traditional: true, ...extra } }
}

/** 构造两个身份一致的现代快照，变体只影响指定字段。 */
function modern(feedback = {}, selection = {}) {
  return traditional({ traditional: false, session_id: 'session',
    feedback: { request_id: 'choice', selected_label: '新标签', selected_value: '新值', ...feedback },
    choice_selection: { choice_id: 'choice', selected_label: '新标签', selected_value: '新值', ...selection } })
}

/** 应用真实事务并返回唯一规范卡片及出站效果。 */
function receive(raw, extra = {}) {
  const state = harness(extra)
  const outcome = state.callbacks.applyEnvelope(raw, state.transaction)
  assert.equal(outcome.kind, 'followUp')
  return { ...state, outcome, card: plain(state.adapter.messages[0].choices[0]) }
}

test('传统selection显式null清除旧字段，标签null回落真实点选按钮', () => {
  const selection = { choice_id: 'choice', title: null, selected_label: null,
    selected_value: null, selected_description: null }
  const { card, outcome } = receive(traditional({ choice_selection: selection,
    original_message_id: null, original_chat_id: null }))
  assert.equal(card.title, null)
  assert.equal(card.selected_label, '点选按钮')
  assert.equal(card.selected_value, null)
  assert.equal(card.selected_description, null)
  assert.deepEqual(plain(outcome.payload.choice_selection), selection)
  assert.equal(outcome.payload.original_message_id, null)
  assert.equal(outcome.payload.original_chat_id, null)
})

test('feedback显式null优先selection和旧卡片，缺省描述不伪造值', () => {
  const { card } = receive(modern({ title: null, selected_description: null }, { title: '选择标题' }))
  assert.equal(card.title, null)
  assert.equal(card.selected_description, null)
})

test('feedback缺省才读selection的null和空串，不能回退旧值', () => {
  const { card } = receive(modern({}, { title: null, selected_description: null, prompt: '' }))
  assert.equal(card.title, null)
  assert.equal(card.selected_description, null)
  assert.equal(card.prompt, '')
})

test('双方都缺省才保留旧展示与旧选择字段', () => {
  const { card } = receive(traditional({ choice_selection: { choice_id: 'choice' } }))
  assert.equal(card.title, '旧标题')
  assert.equal(card.prompt, '旧提示')
  assert.equal(card.selected_label, '旧标签')
  assert.equal(card.selected_value, '旧值')
  assert.equal(card.selected_description, '旧描述')
  assert.deepEqual(card.buttons, [{ label: '平铺按钮', callback_data: 'other' }])
  assert.deepEqual(card.button_rows, [[{ label: '点选按钮', callback_data: 'clicked', description: null }]])
})

for (const label of [undefined, null, '']) {
  test(`传统缺省标签只在最终${label === undefined ? '缺省' : label === null ? 'null' : '空串'}时按规则显示`, () => {
    const { card } = receive(traditional(), { selected_label: label })
    assert.equal(card.selected_label, label === '' ? '' : '点选按钮')
  })
}

test('feedback空串与空布局真实替换selection和旧值，空标签不回落按钮', () => {
  const { card } = receive(modern({ title: '', prompt: '', buttons: [], button_rows: [],
    selected_label: '', selected_value: '', selected_description: '' }, {
    title: '选择标题', prompt: '选择提示', buttons: [{ label: '新按钮', callback_data: 'new' }],
    button_rows: [[{ label: '新行', callback_data: 'row' }]], selected_label: '',
    selected_value: '', selected_description: '' }))
  for (const key of ['title', 'prompt', 'selected_label', 'selected_value', 'selected_description']) {
    assert.equal(card[key], '', key)
  }
  assert.deepEqual(card.buttons, [])
  assert.deepEqual(card.button_rows, [])
})

test('selection空布局保留空行，出站快照不补字段且保留嵌套description存在性', () => {
  const selection = { choice_id: 'choice', prompt: '', buttons: [], button_rows: [[], [
    { label: '无描述', callback_data: 'absent' }, { label: '空描述', callback_data: 'null', description: null }]] }
  const { card, outcome } = receive(traditional({ choice_selection: selection }))
  assert.equal(card.prompt, '')
  assert.deepEqual(card.buttons, [])
  assert.deepEqual(card.button_rows, selection.button_rows)
  assert.deepEqual(plain(outcome.payload.choice_selection), selection)
  assert.equal(Object.hasOwn(outcome.payload.choice_selection, 'title'), false)
})

for (const source of ['choice_selection', 'feedback']) {
  for (const field of ['prompt', 'buttons', 'button_rows']) {
    test(`${source}.${field}显式null原子拒绝且事务仍可接受合法重试`, () => {
      const { adapter, callbacks, transaction } = harness()
      const raw = modern()
      raw.data[source][field] = null
      const before = JSON.stringify(adapter.messages)
      assert.throws(() => callbacks.applyEnvelope(raw, transaction))
      assert.equal(JSON.stringify(adapter.messages), before)
      assert.ok(callbacks.requestPayload(transaction))
      assert.equal(callbacks.applyEnvelope(modern(), transaction).kind, 'followUp')
    })
  }
}

test('feedback的必需selected_value不接受null，不能借selection合法null绕过', () => {
  const { adapter, callbacks, transaction } = harness()
  const before = JSON.stringify(adapter.messages)
  assert.throws(() => callbacks.applyEnvelope(modern({ selected_value: null }, { selected_value: null }), transaction))
  assert.equal(JSON.stringify(adapter.messages), before)
  assert.ok(callbacks.requestPayload(transaction))
})
