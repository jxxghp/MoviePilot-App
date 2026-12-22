/** 十六条共享黄金动作执行真实 SSE 传输、严格 codec、规范归约和单次选择效果。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import test from 'node:test'
import { conversationRuntime, root, plain, normalized } from './agent-conversation-test-runtime.mjs'

const fixtures = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/contracts/agent-conversation.json')))
const ids = ['agent-order-and-replacement', 'agent-callback-replay', 'agent-protected-output',
  'agent-transport-heartbeat-and-malformed', 'agent-steering-ack-keeps-main-open',
  'agent-steering-applied-timeline-boundary', 'agent-identity-target-replacement',
  'agent-replacement-legacy-segments', 'agent-history-full-roundtrip',
  'agent-replacement-target-missing', 'agent-identity-stale-context', 'agent-processing-empty-history',
  'agent-order-without-replacement', 'agent-protected-mixed-content',
  'agent-callback-double-unclaimed', 'agent-callback-business-rejection']

test('每条共享 Agent 黄金序列都执行生产代码，新序列不能悄悄漏跑', () => {
  assert.deepEqual(fixtures.sequences.map(item => item.id).sort(), [...ids].sort())
})

for (const id of ids) test(`实际 Harmony Agent 消费共享序列：${id}`, async () => {
  const h = conversationRuntime(), sequence = fixtures.sequences.find(item => item.id === id)
  const env = sequence.environment, codec = h.AgentConversationCodec
  const adapter = new h.AgentConversationAdapter('fixture-scope', env.sessionId,
    sequence.initial.map(item => codec.message(item)), () => env.clockMs)
  adapter.setProtectedPresentationActive(true)
  const main = adapter.registerRequest(env.mainRunId, env.localAssistantId)
  const contexts = new Map([[main.runID, main]])
  const callbacks = new h.AgentConversationCallbacks(adapter)
  const transport = new h.NativeRcpTransport()
  const base = 'https://synthetic.invalid/moviepilot', token = 'synthetic-session'
  transport.setBaseUrl(base)
  transport.setSessionToken(token)
  const streams = new Map(), followUps = []
  let transaction, malformed = 0, recoveryRequired = false, businessFailures = 0

  /** 普通历史动作保留夹具提供的过期身份，不能替它登记一个新请求使其有效。 */
  function contextFor(action) {
    let context = contexts.get(action.context.runId)
    if (!context && sequence.phase !== 'identity-history') {
      context = adapter.registerRequest(action.context.runId, `local-${action.context.runId}`)
      contexts.set(context.runID, context)
    }
    if (!context) context = { ...main, runID: action.context.runId }
    return { ...context, sessionID: action.context.sessionId,
      channel: action.context.channel === 'steeringAck' ? 'main' : action.context.channel }
  }

  for (const action of sequence.actions) {
    const context = contextFor(action)
    if (action.kind === 'history') {
      const result = adapter.replaceHistory(codec.history(action.value), context)
      recoveryRequired ||= result.kind === 'recoveryRequired'
      continue
    }
    if (action.kind === 'callback') {
      const source = adapter.messages.find(item => item.choices.length > 0), card = source.choices[0]
      const button = card.buttons[0] ?? card.button_rows[0][0]
      transaction ??= callbacks.begin(card.id, source.uiId, button.callback_data)
      assert.ok(transaction)
      const result = callbacks.applyEnvelope(action.value, transaction)
      if (result.kind === 'followUp') {
        const payload = plain(result.payload)
        followUps.push(payload)
        assert.equal(payload.echo_user, false)
        assert.equal(payload.session_id, env.sessionId)
        assert.equal(payload.original_message_id, source.id)
        assert.equal(source.choices[0].status, 'selected')
        assert.equal(source.choices[0].selected_description,
          action.value.data.choice_selection.selected_description)
      } else if (result.kind === 'businessFailure') { businessFailures++ }
      continue
    }
    let stream = streams.get(action.context.runId)
    if (!stream) {
      const handle = transport.startSsePost(`${base}/api/v1/message/agent/stream`, token,
        JSON.stringify({ text: '合成提问', session_id: env.sessionId }),
        { 'X-MoviePilot-Agent-Interaction': '1' }, frame => {
          try {
            const result = adapter.apply(frame.event, frame.data, frame.controlHeader, context)
            recoveryRequired ||= result.kind === 'recoveryRequired'
          } catch (error) {
            // 本序列故意继续送 done 独立验证分帧；真实页面遇坏帧必须终止，接线另行覆盖。
            assert.equal(frame.data, '{broken}', `非预期坏帧 ${error.message}`)
            malformed++
          }
        })
      const client = h.clients.at(-1)
      client.emit('headersReceive', { 'CoNtEnT-TyPe': 'text/event-stream; charset=utf-8',
        'X-MOVIEPILOT-AGENT-CONTROL': action.controlHeader ?? '' })
      stream = { handle, client }
      streams.set(action.context.runId, stream)
    }
    const wire = action.kind === 'transport' ? action.raw : action.kind === 'frame'
      ? `event: ${action.value.event}\ndata: ${JSON.stringify(action.value.data)}\n\n`
      : `data: ${JSON.stringify(action.value)}\n\n`
    const bytes = new TextEncoder().encode(wire)
    // 逐字节送入实际 TextDecoder/NativeSseParser，中文字符不依赖分块边界。
    for (const byte of bytes) stream.client.emit('dataReceive', new Uint8Array([byte]).buffer)
  }
  const encoded = plain(codec.encodeMessages(adapter.messages))
  const snapshot = adapter.snapshot(main)
  assert.ok(snapshot)
  const persisted = JSON.parse(snapshot).messages
  const current = adapter.currentMessage(main)
  const currentWire = current ? plain(codec.encodeMessage(current)) : undefined
  for (const [key, expected] of Object.entries(sequence.expected)) {
    let actual
    switch (key) {
      case 'timeline': actual = encoded; break
      case 'history': actual = persisted; break
      case 'roundTripMessages': actual = persisted; break
      case 'uiMessageIds': actual = adapter.messages.map(item => item.uiId); break
      case 'content': case 'tools': case 'segments': case 'choices': case 'attachments': actual = currentWire[key]; break
      case 'followUpCount': actual = followUps.length; break
      case 'choiceSelection': actual = followUps.at(-1)?.choice_selection; break
      case 'protectedOutput': actual = adapter.protectedDeliveries.map(item => item.content).join('\n'); break
      case 'copyText': actual = adapter.messages.map(item => item.content).join('\n'); break
      case 'exportText': actual = persisted.map(item => item.content).join('\n'); break
      case 'mainStreamOpen': actual = adapter.isRequestOpen(main); break
      case 'activeAssistantId': actual = current?.id; break
      case 'malformedEventCount': actual = malformed; break
      case 'recoveryRequired': actual = recoveryRequired; break
      case 'isProcessing': actual = adapter.isProcessing; break
      default: assert.fail(`尚未执行的黄金预期 ${key}`)
    }
    assert.deepEqual(normalized(actual), normalized(expected), `${id}: ${key}`)
  }
  assert.equal(malformed, id === 'agent-transport-heartbeat-and-malformed' ? 1 : 0)
  assert.equal(businessFailures, id === 'agent-callback-business-rejection' ? 1 : 0)
  for (const secret of adapter.protectedDeliveries) {
    assert.equal(snapshot.includes(secret.content), false)
    assert.equal(adapter.messages.some(item => item.content.includes(secret.content)), false)
  }
  // HTTP 结束仅释放原生资源；缺少业务终态的 EOF 由专门生命周期回归验证。
  for (const { handle, client } of streams.values()) {
    client.resolve(200)
    assert.equal(await handle.completion, 200)
    assert.equal(client.destroys, 1)
    assert.equal(client.listeners.size, 0)
    assert.equal(client.options.header.Authorization, `Bearer ${token}`)
    assert.equal(client.options.header['X-MoviePilot-Agent-Interaction'], '1')
  }
})
