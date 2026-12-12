/** 转译并运行真实 ArkTS 会话 codec；不替代 Harmony 静态门禁和设备验收。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import vm from 'node:vm'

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
  'harmony/commons/core_rust_bridge/src/main/ets/api/AgentConversationModel.ets'), 'utf8')
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)
const exports = {}
vm.runInNewContext(compiled.outputText, { exports })
const { AgentConversationCodec: Codec } = exports
const fixture = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/contracts/agent-conversation.json'), 'utf8'))

/** VM 值转成当前 realm 的 JSON 值供独立断言使用。 */
function plain(value) { return JSON.parse(JSON.stringify(value)) }

/** 构造最小合法服务端消息，不依赖生产缺省实现创建预期。 */
function minimal(extra = {}) { return { id: 'assistant', role: 'assistant', createdAt: 123.5, ...extra } }

/** 身份校验只判定原串是否有非空白字符，不改写可用身份。 */
function identityInputs(id) {
  return [
    ['消息', () => Codec.message(minimal({ id }))],
    ['补充消息', () => Codec.message(minimal({ steering_message_id: id }))],
    ['会话', () => Codec.history({ session_id: id, messages: [], is_processing: false })],
    ['卡片', () => Codec.choice({ id })],
    ['选择', () => Codec.selection({ choice_id: id })],
    ...['id', 'tool_id', 'tool_call_id'].map(key => [`工具${key}`, () =>
      Codec.message(minimal({ tools: [{ [key]: id, message: '' }] }))]),
    ['事件助手', () => Codec.validateEvent('done', { assistant_message_id: id })],
    ['事件会话', () => Codec.validateEvent('start', { session_id: id })],
    ['事件补充', () => Codec.validateEvent('steering', { status: 'queued', message_id: id })],
    ['事件续答', () => Codec.validateEvent('steering', { status: 'queued', message_id: 'stable', continuation_message_id: id })],
    ...['id', 'tool_id', 'tool_call_id'].map(key => [`事件工具${key}`, () =>
      Codec.validateEvent('tool', { [key]: id, status: 'running' })]),
  ]
}

for (const identity of ['', ' ', '\t\r\n', '\u3000']) {
  test(`所有身份入口拒绝纯空白 ${JSON.stringify(identity)}`, () => {
    for (const [label, decode] of identityInputs(identity)) assert.throws(decode, label)
  })
}

test('有效身份保留原始前后空白，按钮显示字符串仍按非空合同处理', () => {
  const id = ' \t真实身份\n '
  for (const [, decode] of identityInputs(id)) assert.doesNotThrow(decode)
  const message = Codec.message(minimal({ id, steering_message_id: id,
    tools: [{ id, message: '' }], choices: [{ id, buttons: [{ label: ' ', callback_data: '\t' }] }],
    choice_selection: { choice_id: id } }))
  assert.equal(message.id, id)
  assert.equal(message.steering_message_id, id)
  assert.equal(message.tools[0].id, id)
  assert.equal(message.choices[0].id, id)
  assert.equal(message.choice_selection.choice_id, id)
  assert.deepEqual(plain(message.choices[0].buttons), [{ label: ' ', callback_data: '\t' }])
  assert.equal(Codec.history({ session_id: id, messages: [], is_processing: false }).session_id, id)
})

/** 递归检查原有合同字段，允许规范模型补齐可选集合的默认值。 */
function includes(original, encoded, at = '') {
  if (original === null || typeof original !== 'object') return assert.deepEqual(encoded, original, at)
  if (Array.isArray(original)) {
    assert.equal(encoded.length, original.length, at)
    original.forEach((item, index) => includes(item, encoded[index], `${at}[${index}]`))
    return
  }
  for (const [key, value] of Object.entries(original)) includes(value, encoded[key], `${at}.${key}`)
}

test('最小消息有明确规范默认值；显式空片段和正文空白保持原样', () => {
  assert.deepEqual(plain(Codec.message(minimal())), { id: 'assistant', uiId: 'assistant', role: 'assistant',
    createdAt: 123.5, content: '', status: 'done', tools: [], segments: [], attachments: [], choices: [] })
  const message = Codec.message(minimal({ content: '  中文🙂\n', segments: [] }))
  assert.equal(message.content, '  中文🙂\n')
  assert.deepEqual(plain(message.segments), [])
  assert.equal(Codec.encodeMessage(message).uiId, undefined)
})

test('合法 null 在消息、附件、工具、选择和反馈快照中逐字段往返保留', () => {
  const input = minimal({ content: '', status: 'streaming', tools: [{ id: 'tool', message: '', tool_name: null }],
    segments: [{ type: 'text', content: '', toolIndex: null }], attachments: [{ kind: 'file', url: '/file',
      name: null, ref: null, download_url: null, mime_type: null, size: null, sha256: null, local_path: null, status: null }],
    choices: [{ id: 'choice', title: null, selected_label: null, selected_value: null, selected_description: null,
      prompt: '', buttons: [{ label: '继续', callback_data: 'x', description: null }], button_rows: [[]] }],
    choice_selection: { choice_id: 'choice', title: null, selected_label: null, selected_value: null,
      selected_description: null, buttons: [], button_rows: [[]] }, steering_message_id: null,
    thinking: false, thinking_started_at: null, thinking_elapsed_ms: -1 })
  const message = Codec.message(input)
  const encoded = plain(Codec.encodeMessage(message))
  includes(input, encoded)
  assert.equal(encoded.tools[0].structured, undefined)
  assert.equal(Object.hasOwn(encoded.choice_selection, 'prompt'), false)
  assert.equal(Object.hasOwn(encoded.choices[0], 'status'), false)
  assert.equal(plain(Codec.encodeMessage(Codec.message(minimal({ choice_selection: null })))).choice_selection, null)
})

test('历史必须有 session/messages/processing，元数据合法 null 与类型准确保留', () => {
  const input = { session_id: 'session', messages: [minimal()], is_processing: true, id: null,
    client_session_id: null, title: null, preview: '', channel: 'app', source: null, user_id: null,
    username: null, original_chat_id: null, message_count: 0, created_at: null, updated_at: 'synthetic' }
  const decoded = Codec.history(input)
  for (const [key, value] of Object.entries(input)) if (key !== 'messages') assert.deepEqual(decoded[key], value)
  for (const patch of [{ session_id: '' }, { session_id: 3 }, { messages: null }, { is_processing: 'false' },
    { is_processing: null }, { id: true }, { id: 1.5 }, { message_count: -1 }, { user_id: 4 }, { extra: true }]) {
    assert.throws(() => Codec.history({ ...input, ...patch }))
  }
  for (const field of ['session_id', 'messages', 'is_processing']) {
    const missing = { ...input }; delete missing[field]; assert.throws(() => Codec.history(missing))
  }
  assert.equal(Codec.history({ session_id: 's', messages: [], is_processing: true }).is_processing, true)
})

test('旧工具别名可读且编码规范化，本地 structured 可覆盖并在克隆时保持', () => {
  const original = Codec.message(minimal({ content: '尾文', tools: [
    { tool_call_id: 'legacy', text: '', tool_name: null, structured: true },
    { tool_id: 'named', message: '工具', tool_name: 'search', structured: false },
  ] }))
  original.uiId = 'local-stable'
  assert.deepEqual(plain(original.segments), [{ type: 'tool', toolIndex: 0 }, { type: 'tool', toolIndex: 1 },
    { type: 'text', content: '尾文' }])
  const clone = Codec.cloneMessage(original)
  assert.deepEqual(plain(clone), plain(original))
  clone.tools[0].message = '修改'; clone.segments[0].content = '修改'
  assert.equal(original.tools[0].message, '')
  assert.equal(original.segments[0].content, undefined)
  assert.deepEqual(plain(Codec.encodeMessage(original)).tools, [
    { id: 'legacy', tool_name: null, message: '', status: 'done' },
    { id: 'named', tool_name: 'search', message: '工具', status: 'done' },
  ])
})

test('完整替换仅更新六字段，保留身份和交互元数据；错误替换原子失败', () => {
  const current = Codec.message(minimal({ content: '旧', tools: [{ id: 't', message: '旧' }],
    choice_selection: { choice_id: 'old', selected_value: null }, steering_message_id: 'steer',
    thinking: true, thinking_started_at: 7, thinking_elapsed_ms: 10 }))
  current.uiId = 'stable'
  const before = plain(current)
  const target = { id: 'assistant', role: 'user', createdAt: 999, content: '', status: 'done', tools: [],
    segments: [], attachments: [], choices: [], choice_selection: null, thinking: false }
  const updated = plain(Codec.replacement(target, current))
  for (const field of ['id', 'uiId', 'role', 'createdAt', 'choice_selection', 'steering_message_id',
    'thinking', 'thinking_started_at', 'thinking_elapsed_ms']) assert.deepEqual(updated[field], before[field], field)
  for (const field of ['content', 'status', 'tools', 'segments', 'attachments', 'choices']) assert.deepEqual(updated[field], target[field], field)
  assert.deepEqual(plain(current), before)
  for (const patch of [{ content: 123 }, { attachments: [null] }, { choices: [{ id: 'c', button_rows: [[{}]] }] },
    { role: 'bad' }, { createdAt: NaN }, { choice_selection: { choice_id: '' } },
    { tools: [{ id: 't', message: 2 }] }, { segments: [{ type: 'tool', toolIndex: -1 }] }]) {
    assert.throws(() => Codec.replacement({ ...target, ...patch }, current))
    assert.deepEqual(plain(current), before)
  }
})

test('非数组 segments 仅替换快照可重建，显式 [] 保留且工具片段正文不丢失', () => {
  const current = Codec.message(minimal())
  const target = { id: current.id, content: '新', status: 'done', tools: [{ id: 't', message: '工具' }], attachments: [], choices: [] }
  for (const legacy of [undefined, null, 123, 'legacy', {}]) {
    const value = { ...target }; if (legacy !== undefined) value.segments = legacy
    assert.deepEqual(plain(Codec.replacement(value, current).segments), [{ type: 'tool', toolIndex: 0 }, { type: 'text', content: '新' }])
    if (legacy !== undefined) assert.throws(() => Codec.message(minimal({ segments: legacy })))
  }
  assert.deepEqual(plain(Codec.replacement({ ...target, segments: [] }, current).segments), [])
  const message = Codec.message(minimal({ segments: [{ type: 'tool', toolIndex: 0, content: '工具原文' }] }))
  assert.deepEqual(plain(Codec.encodeMessage(message).segments), [{ type: 'tool', toolIndex: 0, content: '工具原文' }])
})

test('共享 case 的 Event/Frame/Message/History/Attachment 合同由实际 codec 消费', () => {
  let checked = 0
  for (const item of fixture.cases) {
    const kind = item.schema.split('/').at(-1)
    let run
    if (kind === 'Event') {
      if (item.instance.type === 'unknown-event') continue // 业务未知事件由归约器忽略，不是坏已知事件。
      run = () => Codec.validateEvent(item.instance.type, item.instance)
    } else if (kind === 'SSEFrame' && typeof item.instance.data === 'object') {
      const type = item.instance.data.type ?? item.instance.event
      run = () => Codec.validateEvent(type, item.instance.data)
    } else if (kind === 'Message') run = () => Codec.message(item.instance)
    else if (kind === 'SessionDetail') run = () => Codec.history(item.instance)
    else if (kind === 'Attachment') run = () => Codec.validateEvent('attachment', { attachment: item.instance })
    else continue // 上传、发送与回调信封属于其它生产边界。
    if (item.valid) assert.doesNotThrow(run, item.id)
    else assert.throws(run, undefined, item.id)
    checked++
  }
  assert.equal(checked, 24)
})

test('16 条黄金序列的初始消息、历史、事件和反馈选择字段均经过实际 codec', () => {
  assert.equal(fixture.sequences.length, 16)
  const covered = new Set()
  for (const sequence of fixture.sequences) {
    for (const value of sequence.initial) includes(value, plain(Codec.encodeMessage(Codec.message(value))), sequence.id)
    for (const action of sequence.actions) {
      if (action.kind === 'event') Codec.validateEvent(action.value.type, action.value)
      else if (action.kind === 'frame' && typeof action.value.data === 'object') {
        Codec.validateEvent(action.value.data.type ?? action.value.event, action.value.data)
      } else if (action.kind === 'history') {
        const result = Codec.history(action.value)
        action.value.messages.forEach((value, index) => includes(value, plain(Codec.encodeMessage(result.messages[index])), sequence.id))
      } else if (action.kind === 'callback' && action.value.data?.choice_selection) Codec.selection(action.value.data.choice_selection)
    }
    covered.add(sequence.id)
  }
  assert.equal(covered.size, 16)
})

test('坏已知事件类型、枚举、有限数字及嵌套字段在任何消息改变前拒绝', () => {
  const current = Codec.message(minimal({ content: '仍在生成', status: 'streaming' }))
  const before = plain(current)
  const validDisplay = { id: 'u', role: 'user', createdAt: 123 }
  const cases = [
    ['start', {}], ['start', { session_id: '' }], ['start', { session_id: 's', type: 3 }],
    ['delta', { content: 123 }], ['delta', { content: '', text: null }], ['delta', { text: true }],
    ['delta', { content: 'x', type: 'done' }], ['delta', { content: 'x', extra: true }],
    ['tool', { status: 'not-a-state' }], ['tool', { tool_id: '' }], ['tool', { message: false }],
    ['tool', { tool_name: [] }], ['thinking', { status: 'running', elapsed_ms: -1 }],
    ['thinking', { status: 'running', elapsed_ms: true }], ['thinking', { status: 'running', started_at: Infinity }],
    ['thinking', { status: 'bad' }], ['attachment', { attachment: null }],
    ['attachment', { attachment: { kind: 'file', url: '/x', size: 1.5 } }],
    ['choice', { choice: { id: 'c', buttons: [{ label: '', callback_data: 'x' }] } }],
    ['choice', { choice: { id: 'c', button_rows: [null] } }],
    ['message_update', { target_message: { id: 'assistant', content: '', status: 'done', tools: [], attachments: [] } }],
    ['steering', { status: 'applied', message_id: 's', display_message: { ...validDisplay, createdAt: 'bad' }, continuation_message_id: 'next' }],
    ['steering', { status: 'applied', message_id: 's', display_message: validDisplay }],
    ['steering', { status: 'applied', message_id: 's', display_message: { ...validDisplay, role: 'assistant' }, continuation_message_id: 'next' }],
    ['done', { content: null }], ['error', {}], ['error', { message: null }],
    ['interaction-protected', {}], ['interaction-protected', { content: {} }],
  ]
  for (const [type, object] of cases) {
    const jsonBefore = plain(object)
    assert.throws(() => Codec.validateEvent(type, object), undefined, `${type}:${JSON.stringify(object)}`)
    assert.deepEqual(plain(current), before)
    assert.deepEqual(plain(object), jsonBefore)
  }
})

test('未知事件不解读正文，已知旧别名和预解码输出保持明确', () => {
  assert.deepEqual(plain(Codec.validateEvent('future', { type: 123, content: { arbitrary: true } })), { type: 'future' })
  for (const [type, event] of [['delta', { delta: '' }], ['delta', { text: '旧' }], ['done', { message: '最终' }],
    ['error', { error: '失败' }], ['interaction-protected', { message: '保护' }]]) assert.doesNotThrow(() => Codec.validateEvent(type, event))
  const attachment = Codec.validateEvent('attachment', { kind: 'file', url: '/x', size: 33554433 }).attachment
  assert.equal(attachment.size, 33554433)
  assert.equal(Codec.validateEvent('choice', { id: 'c' }).choice.id, 'c')
  const event = { status: 'applied', message_id: 's', display_message: { id: 'u', role: 'user', createdAt: 3 }, continuation_message_id: 'next' }
  assert.equal(Codec.validateEvent('steering', event).steeringMessage.id, 'u')
})

test('消息元数据、按钮和对象坏类型严格拒绝，不默认为空或转换类型', () => {
  for (const patch of [{ id: '' }, { role: 'tool' }, { createdAt: true }, { createdAt: NaN }, { createdAt: Infinity },
    { content: null }, { status: 1 }, { tools: null }, { choices: {} }, { attachments: false },
    { thinking: 'true' }, { thinking_started_at: false }, { thinking_elapsed_ms: null },
    { steering_message_id: '' }, { choice_selection: { id: 'wrong' } }, { unknown: 1 },
    { tools: [{ id: 't', message: '', structured: 1 }] }, { segments: [{ type: 'text', content: '', toolIndex: 0 }] },
    { segments: [{ type: 'tool', toolIndex: true }] }, { attachments: [{ kind: 'file', url: '/x', sha256: 'bad' }] }]) {
    assert.throws(() => Codec.message(minimal(patch)), undefined, JSON.stringify(patch))
  }
  for (const value of [null, [], 'x', 3, false, undefined]) assert.throws(() => Codec.object(value))
  for (const value of [{ id: 'x', status: null }, { id: 'x', buttons: null }, { id: 'x', button_rows: {} },
    { id: 'x', buttons: [{ label: 'x', callback_data: '' }] }, { id: 'x', selected_value: 2 }]) assert.throws(() => Codec.choice(value))
})
