/** 执行真实 Harmony 归约器的请求退役与精确终态身份；系统 ABI 替身不代替 Controller 或设备验收。 */
import assert from 'node:assert/strict'
import test from 'node:test'
import { conversationRuntime, plain } from './agent-conversation-test-runtime.mjs'

const { AgentConversationCodec: Codec, AgentConversationAdapter: Adapter,
  AgentConversationCallbacks: Callbacks } = conversationRuntime()

/** 固定时钟与实例会话，普通消息始终只存在于生产适配器数组。 */
function adapter(messages = []) { return new Adapter('scope', 'session', messages, () => 1000) }

/** 经真实 JSON 边界投递对象，不复制生产归约逻辑。 */
function apply(a, context, value, header) {
  return a.apply('message', JSON.stringify(value), header, context)
}

/** 独立定义历史消息，生产 codec 仅负责解码与补合法缺省字段。 */
function message(id, role = 'assistant', extra = {}) {
  return Codec.message({ id, role, content: '', createdAt: 1, ...extra })
}

/** 为请求绑定独立 wire 身份，并建立正文、思考和三种工具状态。 */
function running(a, runID, uiID, wireID = `${uiID}-wire`) {
  const context = a.registerRequest(runID, uiID)
  apply(a, context, { type: 'start', session_id: 'session', assistant_message_id: wireID })
  apply(a, context, { type: 'delta', content: `retained-${uiID}` })
  apply(a, context, { type: 'thinking', status: 'running' })
  for (const status of ['running', 'done', 'error']) {
    apply(a, context, { type: 'tool', tool_id: status, status })
  }
  return context
}

/** 验证本请求的拥有条目已退役，既有正文和工具成功或失败结果不能被覆盖。 */
function assertRetired(a, uiID) {
  const retired = a.messages.find(item => item.uiId === uiID)
  assert.equal(retired.status, 'cancelled')
  assert.equal(retired.thinking, false)
  assert.equal(retired.content, `retained-${uiID}`)
  assert.deepEqual(plain(retired.tools.map(item => item.status)), ['cancelled', 'done', 'error'])
}

test('同runID换新助手先退役旧拥有展示，独立并行和历史工具不受影响', () => {
  const a = adapter([message('history', 'assistant', { tools: [{ id: 'old', message: 'old', status: 'running' }] })])
  const old = running(a, 'same', 'old')
  const parallel = running(a, 'parallel', 'parallel')
  const parallelBefore = plain(a.currentMessage(parallel))
  const fresh = a.registerRequest('same', 'replacement')
  assertRetired(a, 'old')
  assert.equal(a.isCurrent(old), false)
  assert.equal(a.isRequestOpen(fresh), true)
  assert.equal(a.isRequestOpen(parallel), true)
  assert.deepEqual(plain(a.currentMessage(parallel)), parallelBefore)
  assert.equal(a.messages[0].tools[0].status, 'running')
  const before = plain(a.messages)
  assert.equal(apply(a, old, { type: 'delta', content: 'late' }).kind, 'ignored')
  assert.deepEqual(plain(a.messages), before)
})

test('beginRun退役所有旧开放请求，保留历史及已完成工具', () => {
  const a = adapter([message('history', 'assistant', { tools: [{ id: 'old', message: 'old', status: 'running' }] })])
  const one = running(a, 'one', 'one')
  const two = running(a, 'two', 'two')
  const fresh = a.beginRun('fresh', 'fresh')
  assertRetired(a, 'one')
  assertRetired(a, 'two')
  assert.equal(a.isCurrent(one), false)
  assert.equal(a.isCurrent(two), false)
  assert.equal(a.isRequestOpen(fresh), true)
  assert.equal(a.messages[0].tools[0].status, 'running')
})

for (const operation of ['registerRequest', 'beginRun']) {
  for (const identity of ['old', 'parallel', 'continuation']) {
    test(`${operation}拒绝复用开放${identity}助手身份时原子保留旧请求`, () => {
      const a = adapter()
      const old = running(a, 'same', 'old')
      const parallel = running(a, 'parallel', 'parallel')
      apply(a, parallel, {
        type: 'steering', status: 'applied', message_id: 'stable',
        assistant_message_id: 'parallel-wire', continuation_message_id: 'continuation',
        display_message: { id: 'applied-user', role: 'user', createdAt: 2, content: '补充' },
      })
      const before = plain(a.messages), active = plain(a.activeRun), generation = a.getGeneration()
      assert.throws(() => a[operation]('same', identity), /AGENT_ASSISTANT_IDENTITY_IN_USE/)
      assert.deepEqual(plain(a.messages), before)
      assert.deepEqual(plain(a.activeRun), active)
      assert.equal(a.getGeneration(), generation)
      assert.equal(a.isRequestOpen(old), true)
      assert.equal(a.isRequestOpen(parallel), true)
      apply(a, old, { type: 'delta', assistant_message_id: 'old-wire', content: '-continued' })
      assert.equal(a.currentMessage(old).content, 'retained-old-continued')
    })
  }
}

for (const operation of ['registerRequest', 'beginRun']) {
  test(`${operation}替换保留独立按钮事务与保护展示代次`, () => {
    const a = adapter([message('card-message', 'assistant', { choices: [{ id: 'choice',
      buttons: [{ label: 'A', callback_data: 'answer' }], status: 'pending' }] })])
    const callbacks = new Callbacks(a)
    const transaction = callbacks.begin('choice', 'card-message', 'answer')
    assert.ok(transaction)
    a.setProtectedPresentationActive(true)
    const old = running(a, 'same', 'old')
    apply(a, old, { type: 'interaction-protected', content: 'synthetic-secret-before' })
    const callbackBefore = plain(callbacks.requestPayload(transaction)), generation = a.getGeneration()
    const fresh = a[operation]('same', 'fresh')
    assertRetired(a, 'old')
    assert.equal(a.getGeneration(), generation)
    assert.deepEqual(plain(callbacks.requestPayload(transaction)), callbackBefore)
    assert.deepEqual(plain(a.protectedDeliveries.map(item => item.content)), ['synthetic-secret-before'])
    apply(a, fresh, { type: 'interaction-protected', content: 'synthetic-secret-after' })
    assert.deepEqual(plain(a.protectedDeliveries.map(item => item.content)),
      ['synthetic-secret-before', 'synthetic-secret-after'])
  })
}

for (const type of ['done', 'error']) {
  for (const content of [false, true]) {
    for (const target of ['history', 'parallel-wire', 'user', 'missing', 'main-ui']) {
      for (const header of [undefined, 'steering']) {
        test(`外来${type}/${content ? '有正文' : '无正文'}/${target}/${header ?? 'main'}整帧拒绝`, () => {
          const a = adapter([message('history'), message('user', 'user', { content: 'question' })])
          const main = running(a, 'main', 'main-ui', 'main-wire')
          const parallel = running(a, 'parallel', 'parallel', 'parallel-wire')
          const before = plain(a.messages)
          const frame = { type, assistant_message_id: target }
          if (type === 'error') frame.message = content ? 'foreign failure' : ''
          else if (content) frame.content = 'foreign final content'
          assert.equal(apply(a, main, frame, header).kind, 'recoveryRequired')
          assert.deepEqual(plain(a.messages), before)
          assert.equal(a.getSessionID(), 'session')
          assert.equal(a.isRequestOpen(main), true)
          assert.equal(a.isRequestOpen(parallel), true)
          apply(a, main, { type: 'delta', assistant_message_id: 'main-wire', content: '-continued' })
          assert.equal(a.currentMessage(main).content, 'retained-main-ui-continued')
        })
      }
    }
  }
}

for (const type of ['done', 'error']) {
  for (const explicit of [false, true]) {
    test(`${type}合法${explicit ? '精确wire' : '省略'}终态只结束本请求`, () => {
      const a = adapter(), main = running(a, 'main', 'main-ui', 'main-wire')
      const parallel = running(a, 'parallel', 'parallel')
      const before = plain(a.currentMessage(parallel)), frame = { type }
      if (explicit) frame.assistant_message_id = 'main-wire'
      if (type === 'error') frame.message = 'failed'
      const result = apply(a, main, frame)
      assert.equal(result.kind, type === 'done' ? 'applied' : 'feedback')
      assert.equal(a.isRequestOpen(main), false)
      assert.equal(a.isRequestOpen(parallel), true)
      assert.equal(a.currentMessage(main).status, type)
      assert.equal(a.currentMessage(main).thinking, false)
      assert.deepEqual(plain(a.currentMessage(main).tools.map(item => item.status)), ['error', 'done', 'error'])
      assert.equal(a.currentMessage(main).content, 'retained-main-ui')
      assert.deepEqual(plain(a.currentMessage(parallel)), before)
    })
  }
}

test('steering分段后仍接纳本请求拥有的旧助手精确wire终态', () => {
  const a = adapter(), main = running(a, 'main', 'main-ui', 'main-wire')
  apply(a, main, { type: 'steering', status: 'applied', message_id: 'stable',
    assistant_message_id: 'main-wire', continuation_message_id: 'after',
    display_message: { id: 'applied-user', role: 'user', createdAt: 2, content: '补充' } })
  apply(a, main, { type: 'delta', assistant_message_id: 'after', content: 'continued' })
  assert.equal(apply(a, main, { type: 'done', assistant_message_id: 'main-wire' }).kind, 'applied')
  assert.equal(a.isRequestOpen(main), false)
  assert.equal(a.messages.find(item => item.id === 'after').status, 'done')
})

test('start绑定历史身份拒绝时不提交session或channel，后续合法start仍可绑定', () => {
  const a = adapter([message('history')]), request = a.registerRequest('main', 'main-ui')
  const before = plain(a.messages)
  assert.equal(a.requests.get('main').channel, 'pending')
  assert.equal(apply(a, request, { type: 'start', session_id: 'rejected', assistant_message_id: 'history' }).kind,
    'recoveryRequired')
  assert.equal(a.getSessionID(), 'session')
  assert.equal(a.requests.get('main').channel, 'pending')
  assert.equal(a.requests.get('main').ownedAssistantIDs.size, 0)
  assert.equal(a.isRequestOpen(request), true)
  assert.deepEqual(plain(a.messages), before)
  assert.equal(apply(a, request, { type: 'start', session_id: 'accepted', assistant_message_id: 'accepted-wire' }).kind,
    'applied')
  assert.equal(a.getSessionID(), 'accepted')
  assert.equal(a.currentMessage(request).id, 'accepted-wire')
})

// 显式 ACK 的身份属于控制协议；四条件同时成立时不得借普通历史或并行助手落盘。
for (const route of ['start', 'direct']) {
  for (const type of ['done', 'error']) {
    for (const body of [false, true]) {
      test(`显式ACK/${route}/${type}/${body ? '有正文' : '无正文'}只收口控制请求`, () => {
        const a = adapter([message('history', 'assistant', { content: '历史保持' })])
        const main = running(a, 'main', 'main-ui', 'main-wire')
        const parallel = running(a, 'parallel', 'parallel')
        a.isProcessing = true
        const ack = a.registerRequest('ack', 'ack-ui')
        const before = plain(a.messages)
        if (route === 'start') {
          assert.equal(apply(a, ack, { type: 'start', session_id: 'must-not-switch',
            assistant_message_id: 'ack-start-wire' }, 'StEeRiNg').kind, 'applied')
        }
        const terminal = { type, assistant_message_id: 'history' }
        if (type === 'error') terminal.message = body ? '补充未被接受' : ''
        else if (body) terminal.content = '控制回执正文不得落入历史'
        const result = apply(a, ack, terminal, 'StEeRiNg')
        assert.equal(result.kind, type === 'done' ? 'applied' : 'feedback')
        if (type === 'error') assert.equal(result.isError, true)
        assert.equal(a.isRequestOpen(ack), false)
        assert.equal(a.requests.get('ack').ownedAssistantIDs.size, 0)
        assert.equal(a.isRequestOpen(main), true)
        assert.equal(a.isRequestOpen(parallel), true)
        assert.equal(a.getSessionID(), 'session')
        assert.equal(a.isProcessing, true)
        assert.deepEqual(plain(a.messages), before)
        assert.equal(a.finishRequest(ack).kind, 'ignored')
        apply(a, main, { type: 'tool', assistant_message_id: 'main-wire', tool_id: 'running', status: 'done' })
        apply(a, main, { type: 'delta', assistant_message_id: 'main-wire', content: '-continued' })
        apply(a, main, { type: 'done', assistant_message_id: 'main-wire' })
        assert.equal(a.isRequestOpen(main), false)
        assert.equal(a.currentMessage(main).content, 'retained-main-ui-continued')
        assert.equal(a.currentMessage(main).status, 'done')
        assert.equal(a.currentMessage(main).tools[0].status, 'done')
        assert.deepEqual(plain(a.currentMessage(parallel)), before.find(item => item.uiId === 'parallel'))
        assert.deepEqual(plain(a.messages[0]), before[0])
      })
    }
  }
}

// ACK 豁免只处理合法事件，空白身份和字段类型错误仍须先验原子拒绝。
for (const route of ['start', 'direct']) {
  for (const type of ['done', 'error']) {
    for (const invalid of ['blank-id', 'non-string-id', 'body']) {
      test(`显式ACK坏结构/${route}/${type}/${invalid}不提交通道或关闭请求`, () => {
        const a = adapter([message('history')]), ack = a.registerRequest('ack', 'ack-ui')
        if (route === 'start') apply(a, ack, { type: 'start', session_id: 'session', assistant_message_id: 'ack-wire' }, 'steering')
        const before = plain(a.messages), channel = a.requests.get('ack').channel
        const terminal = { type, assistant_message_id: 'ack-wire' }
        if (type === 'error') terminal.message = 'synthetic failure'
        if (invalid === 'blank-id') terminal.assistant_message_id = ' \t '
        else if (invalid === 'non-string-id') terminal.assistant_message_id = false
        else terminal[type === 'done' ? 'content' : 'message'] = { invalid: true }
        assert.throws(() => apply(a, ack, terminal, 'steering'), /Agent 会话合同/)
        assert.equal(a.requests.get('ack').channel, channel)
        assert.equal(a.requests.get('ack').ownedAssistantIDs.size, 0)
        assert.equal(a.isRequestOpen(ack), true)
        assert.deepEqual(plain(a.messages), before)
        assert.equal(apply(a, ack, { type: 'done', assistant_message_id: 'ack-wire' }, 'steering').kind, 'applied')
        assert.equal(a.isRequestOpen(ack), false)
      })
    }
  }
}

// 请求尚未登记 owned 集合时，预存的普通助手也不能被 steering 头伪装成无助手 ACK。
for (const type of ['done', 'error']) {
  for (const body of [false, true]) {
    test(`pending预存助手/${type}/${body ? '有正文' : '无正文'}拒绝外来steering终态并继续主流`, () => {
      const a = adapter([message('history'), message('own-wire', 'assistant', {
        content: '保留前文', status: 'streaming', thinking: true,
        tools: [{ id: 'running', message: '查询中', status: 'running' }],
      })])
      const current = a.messages[1]
      const request = a.registerRequest('main', current.uiId), before = plain(a.messages)
      assert.equal(a.requests.get('main').ownedAssistantIDs.size, 0)
      const terminal = { type, assistant_message_id: 'history' }
      if (type === 'error') terminal.message = body ? '外来错误' : ''
      else if (body) terminal.content = '外来正文'
      assert.equal(apply(a, request, terminal, 'steering').kind, 'recoveryRequired')
      assert.equal(a.requests.get('main').channel, 'pending')
      assert.equal(a.requests.get('main').ownedAssistantIDs.size, 0)
      assert.equal(a.isRequestOpen(request), true)
      assert.deepEqual(plain(a.messages), before)
      apply(a, request, { type: 'tool', assistant_message_id: 'own-wire', tool_id: 'running', status: 'done' })
      apply(a, request, { type: 'delta', assistant_message_id: 'own-wire', content: '后文' })
      apply(a, request, { type: 'done', assistant_message_id: 'own-wire' })
      assert.equal(current.content, '保留前文后文')
      assert.equal(current.status, 'done')
      assert.equal(current.tools[0].status, 'done')
      assert.equal(a.isRequestOpen(request), false)
      assert.deepEqual(plain(a.messages[0]), before[0])
    })
  }
}

// 普通终态必须指向助手角色，匹配当前 UI 身份的用户行也不能获得助手终态资格。
for (const type of ['done', 'error']) {
  test(`普通${type}拒绝同UI身份的非助手角色且不提交main通道`, () => {
    const a = adapter([message('user-wire', 'user', { content: '问题保留' })])
    const request = a.registerRequest('main', a.messages[0].uiId), before = plain(a.messages)
    const terminal = { type, assistant_message_id: 'user-wire' }
    if (type === 'error') terminal.message = '不能写入用户行'
    assert.equal(apply(a, request, terminal).kind, 'recoveryRequired')
    assert.equal(a.requests.get('main').channel, 'pending')
    assert.equal(a.requests.get('main').ownedAssistantIDs.size, 0)
    assert.equal(a.isRequestOpen(request), true)
    assert.deepEqual(plain(a.messages), before)
  })
}

// 显式空终态仍须登记预存助手；正文与片段保持原值，收尾只影响本请求的展示和工具。
for (const [bodyName, body] of [
  ['无正文', {}], ['message空串', { message: '' }], ['message空白', { message: ' \t ' }],
  ['content空串', { content: '' }], ['content空白', { content: ' \n ' }],
]) {
  for (const content of ['', '保留正文']) {
    test(`pending显式空done/${bodyName}/${content ? '已有正文' : '空正文'}收口预存助手和工具`, () => {
      const own = message('own-wire', 'assistant', { content, status: 'streaming', thinking: true,
        thinking_started_at: 1, thinking_elapsed_ms: 25,
        tools: [
          { id: 'structured-running', tool_name: 'search', message: '结构化执行中', status: 'running' },
          { id: 'legacy-running', message: '旧工具执行中', status: 'running' },
          { id: 'completed', tool_name: 'search', message: '已完成', status: 'done' },
          { id: 'failed', tool_name: 'search', message: '既有失败', status: 'error' },
        ] })
      const a = adapter([message('history', 'assistant', { content: '历史保持',
        tools: [{ id: 'history-tool', tool_name: 'search', message: '历史工具', status: 'running' }] }), own])
      const parallel = running(a, 'parallel', 'parallel-ui', 'parallel-wire')
      const request = a.registerRequest('pending', own.uiId), before = plain(a.messages)
      const ownBefore = before.find(item => item.id === 'own-wire')
      assert.equal(a.requests.get('pending').channel, 'pending')
      assert.equal(a.requests.get('pending').ownedAssistantIDs.size, 0)
      assert.equal(own.tools[0].structured, true)
      assert.equal(own.tools[1].structured, false)
      assert.equal(apply(a, request, { type: 'done', assistant_message_id: 'own-wire', ...body }).kind, 'applied')
      assert.equal(a.isRequestOpen(request), false)
      assert.equal(own.status, 'done')
      assert.equal(own.thinking, false)
      assert.equal(own.content, content)
      assert.equal(own.thinking_started_at, ownBefore.thinking_started_at)
      assert.equal(own.thinking_elapsed_ms, ownBefore.thinking_elapsed_ms)
      assert.deepEqual(plain(own.segments), ownBefore.segments)
      assert.deepEqual(plain(own.tools), ownBefore.tools.map((tool, index) => ({ ...tool,
        status: index === 0 ? 'error' : index === 1 ? 'done' : tool.status })))
      assert.deepEqual(plain(a.messages[0]), before[0])
      assert.deepEqual(plain(a.currentMessage(parallel)), before.find(item => item.id === 'parallel-wire'))
      assert.equal(a.isRequestOpen(parallel), true)
      assert.equal(a.messages.length, before.length)
      const completed = plain(a.messages)
      assert.equal(a.finishRequest(request).kind, 'ignored')
      assert.deepEqual(plain(a.messages), completed)
    })
  }
}

// 旧协议省略助手身份且没有非空正文时，空 done 不应为了登记归属而生成占位助手。
for (const [bodyName, body] of [
  ['无正文', {}], ['message空串', { message: '' }], ['message空白', { message: ' \t ' }],
  ['content空串', { content: '' }], ['content空白', { content: ' \n ' }],
]) {
  test(`省略身份空done/${bodyName}不创建助手或改变历史`, () => {
    const a = adapter([message('history', 'assistant', { content: '历史保持',
      tools: [{ id: 'history-tool', tool_name: 'search', message: '历史工具', status: 'running' }] })])
    const request = a.registerRequest('pending', 'uncreated-ui'), before = plain(a.messages)
    assert.equal(apply(a, request, { type: 'done', ...body }).kind, 'applied')
    assert.equal(a.isRequestOpen(request), false)
    assert.equal(a.requests.get('pending').ownedAssistantIDs.size, 0)
    assert.deepEqual(plain(a.messages), before)
    assert.equal(a.finishRequest(request).kind, 'ignored')
    assert.deepEqual(plain(a.messages), before)
  })
}

// 非空正文仍走原 currentIndex 路径，仅在预存助手正文为空时追加，不改变 done 的兼容行为。
for (const field of ['message', 'content']) {
  for (const content of ['', '既有正文']) {
    test(`非空done正文/${field}/${content ? '已有正文' : '空正文'}仍登记并收口预存助手`, () => {
      const own = message('own-wire', 'assistant', { content, status: 'streaming', thinking: true })
      const a = adapter([own]), request = a.registerRequest('pending', own.uiId)
      assert.equal(apply(a, request, { type: 'done', [field]: '最终正文' }).kind, 'applied')
      assert.equal(a.isRequestOpen(request), false)
      assert.equal(own.status, 'done')
      assert.equal(own.thinking, false)
      assert.equal(own.content, content || '最终正文')
      assert.equal(a.messages.length, 1)
      assert.equal(a.finishRequest(request).kind, 'ignored')
    })
  }
}
