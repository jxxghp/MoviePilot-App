/** 执行生产 Ability、Repository、Controller、Adapter 与页面方法；系统 ABI 受控，不冒充设备 Home/选择器验收。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import test from 'node:test'
import { agentRepositoryRuntime } from './agent-repository-test-runtime.mjs'
import { conversationRuntime, plain, root } from './agent-conversation-test-runtime.mjs'

const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'ets/build-tools/ets-loader/node_modules/typescript',
].map(relative => path.join(sdk, relative))).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)
const pageSource = fs.readFileSync(path.join(root, 'harmony/features/agent/src/main/ets/AgentChatPage.ets'), 'utf8')
const row = pageSource.slice(pageSource.indexOf('class ObservableAgentMessage'), pageSource.indexOf('/** 文件选择、上传'))
const selection = pageSource.slice(pageSource.indexOf('function agentRenderKey'), pageSource.indexOf('/** 可观察行只保存'))
const begin = pageSource.indexOf('export struct HarmonyAgentChatPage')
const methods = pageSource.indexOf('  private currentQuickSkills()', begin)
const end = pageSource.indexOf('  @Builder\n  historySheetBuilder()', methods)
assert.ok(begin >= 0 && methods > begin && end > methods)
const fields = pageSource.slice(begin, methods).replace('export struct HarmonyAgentChatPage', 'export class Page')
  .replace(/@Storage(?:Link|Prop)\([^\n]*?\)\s*/g, '').replace(/@Watch\([^)]*\)\s*/g, '').replace(/@(?:State|Prop)\s*/g, '')

/** 只转译完整生产方法；页面仅去除 ArkUI 装饰器及声明式 Builder。 */
function compile(source, filename) {
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0, filename)
  return result.outputText
}
const pageCode = compile(`${selection}\n${row}\n${fields}${pageSource.slice(methods, end)}\n}`, 'AgentChatPage.ets')
const abilityCode = compile(fs.readFileSync(path.join(root,
  'harmony/entry/src/main/ets/entryability/EntryAbility.ets'), 'utf8'), 'EntryAbility.ets')

/** 用可控完成顺序复现系统选择器跨后台返回，不用延时推断完成。 */
function deferred() {
  let resolve, reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

/** 推进真实传输与回调的 Promise 完成链。 */
async function flush() { for (let index = 0; index < 12; index++) await Promise.resolve() }

/** 创建实际 EntryAbility；仅 UIAbility、窗口、外观与卡片等系统边界被替换。 */
function abilityRuntime(repo) {
  const exports = {}, storage = new Map(), events = { foregrounds: 0, widgetSyncs: 0 }
  /** 系统 UIAbility 默认生命周期为空；旧代码无 override 时实际调用其基类空实现。 */
  class UIAbility {
    /** 提供真实生命周期方法所读取的最小非秘密系统上下文。 */
    constructor() { this.context = { config: {}, getApplicationContext: () => ({ off: async () => {} }) } }
    /** 模拟系统基类的空后台通知，不能人为补齐产品缺失的接线。 */
    onBackground() {}
  }
  const stubs = {
    '@kit.AbilityKit': { UIAbility }, '@kit.ArkUI': { display: {}, window: {}, KeyboardAvoidMode: { RESIZE: 1 } },
    '@kit.PushKit': {},
    '@moviepilot/design_system': { HarmonyAppearanceStore: {}, HarmonyAdaptiveLayout: {}, PlaybackPreferencesStore: {} },
    '@moviepilot/core_rust_bridge': { MoviePilotRepository: { shared: () => repo },
      PasskeyAuthManager: { shared: () => ({ notifyAppForegrounded() { events.foregrounds++ } }) },
      HarmonyBusinessNotifications: { shared: () => ({ resume() {} }), intentFromWant: () => null } },
    '../widget/HarmonyWidgetSyncService': { HarmonyWidgetSyncService: { shared: () => ({ async syncAll() { events.widgetSyncs++ } }) } },
  }
  vm.runInNewContext(abilityCode, { exports, require: name => {
    assert.ok(stubs[name], name)
    return stubs[name]
  }, canIUse: () => false, AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) } })
  return { Ability: exports.default, events }
}

/** 将实际 WindowStage 创建通知交给生产方法；不运行本任务无关的页面加载回调。 */
function createWindow(ability) {
  ability.onWindowStageCreate({ getMainWindowSync: () => null, loadContent() {} })
}

/** 创建同一真实仓库控制器的实际页面，系统文件与选择器 ABI 保留独立完成顺序。 */
function pageRuntime(controller) {
  const state = { uploads: [], photo: undefined, document: undefined, closed: [], timers: new Map() }
  const uploaded = { id: 'upload', ref: 'message/agent/file/upload', name: 'selected.bin', kind: 'file',
    mimeType: 'application/octet-stream', url: '/api/v1/message/agent/file/upload',
    downloadUrl: '/api/v1/message/agent/file/upload', sizeBytes: 3, sha256: 'a'.repeat(64) }
  const repository = { getAgentConversationController: () => controller,
    fetchAgentSessions: async () => [], fetchAgentCommands: async () => [],
    uploadAgentAttachment: async (...args) => { state.uploads.push(args); return { ...uploaded } } }
  const exports = {}
  vm.runInNewContext(pageCode, { exports, Uint8Array, ArrayBuffer, AgentReplyAudio: class { stop() {} }, Scroller: class {},
    MoviePilotRepository: { shared: () => repository }, AGENT_ATTACHMENT_MAX_BYTES: 32 * 1024 * 1024,
    fileIo: { OpenMode: { READ_ONLY: 1 }, openSync: () => ({ fd: 10 }), statSync: () => ({ size: 3 }),
      readSync(_fd, buffer, options) { new Uint8Array(buffer).set([1, 2, 3]); return options.length },
      closeSync: fd => state.closed.push(fd) },
    photoAccessHelper: { PhotoViewMIMETypes: { IMAGE_TYPE: 'image' }, PhotoViewPicker: class {
      /** 保留系统选择器原始异步完成时序。 */
      async select() { return state.photo ? await state.photo : { photoUris: [] } }
    } },
    picker: { DocumentViewPicker: class {
      /** 保留系统文档选择器原始异步完成时序。 */
      async select() { return state.document ? await state.document : [] }
    } },
    media: {}, setInterval(callback) { const id = state.timers.size + 1; state.timers.set(id, callback); return id },
    clearInterval: id => state.timers.delete(id),
  })
  const page = new exports.Page()
  page.getUIContext = () => ({ getHostContext: () => ({ cacheDir: '/synthetic-cache' }) })
  page.aboutToAppear()
  return { page, state, uploaded }
}

/** 组合真实仓库、Controller、SSE Parser、Ability 与页面，初始化前台必须经过生产生命周期。 */
function harness(t, { foreground = true, mounted = true } = {}) {
  const network = agentRepositoryRuntime({ actualController: true, applicationForeground: false })
  const { Ability, events } = abilityRuntime(network.repo), ability = new Ability()
  if (foreground) { createWindow(ability); ability.onForeground() }
  const controller = network.repo.getAgentConversationController()
  const pageState = mounted ? pageRuntime(controller) : undefined
  t.after(() => { pageState?.page.aboutToDisappear(); ability.onDestroy(); controller.dispose() })
  return { ...network, controller, ability, Ability, events, ...pageState }
}

/** 启动真实 Repository POST SSE，并通过实际 HTTP ABI确认响应类型。 */
async function start(h, text = 'synthetic ordinary request') {
  const sending = h.controller.send(text, [])
  const request = h.clients.at(-1)
  if (request.url.endsWith('/history-capabilities')) {
    request.resolve({ responseCode: 404, result: '', header: {} })
  }
  assert.equal(await sending, true)
  const client = h.clients.at(-1)
  assert.equal(client.options.method, 'POST')
  assert.ok(client.url.endsWith('/message/agent/stream'))
  client.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
  return client
}

/** 发送真实 SSE 字节，保护投递走正式事件解码与请求归属路径。 */
function event(client, data, eventName = '') {
  client.emit('dataReceive', new TextEncoder().encode(
    `${eventName ? `event: ${eventName}\n` : ''}data: ${JSON.stringify(data)}\n\n`).buffer)
}

/** 只使用合成秘密，确认 Controller 与实际 Page 各自的独立保护区同步。 */
function protectedContents(h) {
  return [plain(h.controller.protectedDeliveries.map(item => item.content)),
    plain(h.page.protectedDeliveries.map(item => item.content))]
}

for (const lifecycle of ['onBackground', 'onWindowStageDestroy', 'onDestroy']) {
  test(`实际 ${lifecycle} 同步清除已投递秘密，页面保持挂载且普通 SSE 继续`, async t => {
    const h = harness(t), client = await start(h), epoch = h.page.pageEpoch
    event(client, { content: 'synthetic-secret-before' }, 'interaction-protected')
    assert.deepEqual(protectedContents(h), [['synthetic-secret-before'], ['synthetic-secret-before']])
    h.ability[lifecycle]()
    assert.deepEqual(protectedContents(h), [[], []])
    event(client, { type: 'delta', content: 'ordinary after hidden' })
    event(client, { content: 'synthetic-secret-hidden' }, 'interaction-protected')
    assert.equal(h.controller.messages.at(-1).content, 'ordinary after hidden')
    assert.deepEqual(protectedContents(h), [[], []])
    assert.equal(h.page.pageVisible, true)
    assert.equal(h.page.pageEpoch, epoch)
    assert.equal(client.destroys, 0)
  })
}

test('后台返回不恢复旧秘密或旧请求资格，只有新前台请求可领取秘密', async t => {
  const h = harness(t), old = await start(h)
  event(old, { content: 'synthetic-secret-before' }, 'interaction-protected')
  h.ability.onBackground(); h.ability.onForeground()
  assert.deepEqual(protectedContents(h), [[], []])
  event(old, { content: 'synthetic-secret-late' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [[], []])
  const fresh = await start(h, 'fresh foreground request')
  event(fresh, { content: 'synthetic-secret-fresh' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [['synthetic-secret-fresh'], ['synthetic-secret-fresh']])
})

test('实际 Adapter 后台登记请求不能借恢复前台取得秘密资格，正文仍归约', () => {
  const { AgentConversationAdapter: Adapter } = conversationRuntime()
  const adapter = new Adapter('scope', 'session')
  adapter.setProtectedPresentationActive(false)
  const context = adapter.registerRequest('hidden-run', 'hidden-assistant')
  adapter.setProtectedPresentationActive(true)
  assert.equal(adapter.apply('interaction-protected', JSON.stringify({ content: 'synthetic-hidden-created' }), undefined, context).kind, 'ignored')
  assert.deepEqual(plain(adapter.protectedDeliveries), [])
  adapter.apply('delta', JSON.stringify({ content: 'ordinary hidden-created' }), undefined, context)
  assert.equal(adapter.messages[0].content, 'ordinary hidden-created')
})

test('实际后台发起请求在回前台后仍不能接收保护投递', async t => {
  const h = harness(t)
  h.ability.onBackground()
  const hidden = await start(h)
  h.ability.onForeground()
  event(hidden, { content: 'synthetic-hidden-created' }, 'interaction-protected')
  event(hidden, { type: 'delta', content: 'ordinary hidden-created' })
  assert.deepEqual(protectedContents(h), [[], []])
  assert.equal(h.controller.messages.at(-1).content, 'ordinary hidden-created')
})

test('冷启动默认拒绝保护投递，真实前台与窗口资格都就绪后新请求才可接收', async t => {
  const h = harness(t, { foreground: false }), cold = await start(h)
  event(cold, { content: 'synthetic-cold-secret' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [[], []])
  h.ability.onForeground()
  const noWindow = await start(h, 'no-window')
  event(noWindow, { content: 'synthetic-no-window' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [[], []])
  createWindow(h.ability)
  const fresh = await start(h, 'window-present')
  event(fresh, { content: 'synthetic-window-present' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [['synthetic-window-present'], ['synthetic-window-present']])
})

test('窗口销毁后仅 foreground 不能重开秘密，重建窗口也不能复活旧请求', async t => {
  const h = harness(t), old = await start(h)
  h.ability.onWindowStageDestroy(); h.ability.onForeground()
  const noWindow = await start(h, 'no-window')
  event(noWindow, { content: 'synthetic-no-window' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [[], []])
  createWindow(h.ability)
  event(old, { content: 'synthetic-old-window' }, 'interaction-protected')
  event(noWindow, { content: 'synthetic-no-window-late' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [[], []])
  const fresh = await start(h, 'new-window')
  event(fresh, { content: 'synthetic-new-window' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [['synthetic-new-window'], ['synthetic-new-window']])
})

test('另一 Ability 仍前台时旧 owner 后台与销毁不撤销有效资格，最后 owner 隐藏才清除', async t => {
  const h = harness(t), existing = await start(h), second = new h.Ability()
  createWindow(second); second.onForeground()
  h.ability.onBackground(); h.ability.onWindowStageDestroy(); h.ability.onDestroy()
  event(existing, { content: 'synthetic-other-owner' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [['synthetic-other-owner'], ['synthetic-other-owner']])
  second.onBackground()
  assert.deepEqual(protectedContents(h), [[], []])
  second.onDestroy()
})

test('重复前台与窗口通知不重发资格，现有前台请求仍能接收首次秘密', async t => {
  const h = harness(t), existing = await start(h)
  h.ability.onForeground(); createWindow(h.ability); h.ability.onForeground()
  event(existing, { content: 'synthetic-repeated-foreground' }, 'interaction-protected')
  assert.deepEqual(protectedContents(h), [['synthetic-repeated-foreground'], ['synthetic-repeated-foreground']])
})

test('Ability 清理不惰性创建 Controller，已有前台通知仍保留 Passkey 与卡片行为', () => {
  const network = agentRepositoryRuntime({ actualController: true, applicationForeground: false })
  network.repo.getAgentConversationController = () => assert.fail('生命周期不得请求或创建 Controller')
  const { Ability, events } = abilityRuntime(network.repo), ability = new Ability()
  createWindow(ability); ability.onForeground(); ability.onBackground(); ability.onWindowStageDestroy(); ability.onDestroy()
  assert.equal(network.repo.cachedAgentConversation, null, '完整生产生命周期没有构造缓存控制器')
  assert.equal(events.foregrounds, 1)
  assert.equal(events.widgetSyncs, 1)
})

for (const kind of ['image', 'file']) {
  test(`实际页面 ${kind} 选择器跨后台返回保留 epoch、附件原引用与读取字节`, async t => {
    const h = harness(t), gate = deferred(), epoch = h.page.pageEpoch, session = h.controller.sessionID
    h.state[kind === 'image' ? 'photo' : 'document'] = gate.promise
    const pending = kind === 'image' ? h.page.pickImageAttachment() : h.page.pickFileAttachment()
    h.ability.onBackground(); h.ability.onForeground()
    gate.resolve(kind === 'image' ? { photoUris: ['/synthetic/image.jpg'] } : ['/synthetic/selected.bin'])
    await pending
    assert.equal(h.page.pageEpoch, epoch)
    assert.equal(h.controller.sessionID, session)
    assert.equal(h.state.uploads.length, 1)
    assert.deepEqual(Array.from(new Uint8Array(h.state.uploads[0][0])), [1, 2, 3])
    assert.equal(h.page.pendingAttachments[0].ref, h.uploaded.ref)
    assert.deepEqual(h.state.closed, [10])
  })
}

test('后台不撤销在途 choice 回调，实际 HTTP 回执可续发普通 SSE 而不借用旧秘密资格', async t => {
  const h = harness(t), stream = await start(h)
  event(stream, { type: 'start', session_id: 'session', assistant_message_id: 'assistant' })
  const card = { id: 'choice', title: 'title', prompt: 'prompt', buttons: [],
    button_rows: [[{ label: 'A', callback_data: 'choose-a', description: 'description' }]], status: 'pending' }
  event(stream, { type: 'choice', choice: card })
  const message = h.controller.messages.find(item => item.id === 'assistant')
  const selecting = h.controller.choose(message.uiId, 'choice', 'choose-a')
  const callback = h.clients.at(-1)
  assert.ok(callback.url.endsWith('/message/agent/callback'))
  h.ability.onBackground()
  assert.equal(h.controller.isCallbackPending('choice'), true)
  const selection = { choice_id: 'choice', title: card.title, prompt: card.prompt, buttons: [],
    button_rows: card.button_rows, selected_label: 'A', selected_value: 'value-a', selected_description: 'description' }
  const { choice_id, ...feedback } = selection
  callback.resolve({ responseCode: 200, result: JSON.stringify({ success: true, message: '', data: { message: 'value-a',
    display_message: 'description', already_selected: false, traditional: false, session_id: 'session',
    choice_selection: selection, feedback: { request_id: choice_id, ...feedback } } }), header: {} })
  await selecting; await flush()
  const followUp = h.clients.at(-1)
  assert.notEqual(followUp, callback)
  assert.ok(followUp.url.endsWith('/message/agent/stream'))
  assert.equal(message.choices[0].status, 'selected')
  followUp.emit('headersReceive', { 'Content-Type': 'text/event-stream' })
  h.ability.onForeground()
  event(followUp, { content: 'synthetic-hidden-followup' }, 'interaction-protected')
  event(followUp, { type: 'delta', content: 'ordinary callback answer' })
  assert.deepEqual(protectedContents(h), [[], []])
  assert.equal(h.controller.messages.at(-1).content, 'ordinary callback answer')
  assert.equal(stream.destroys, 0)
})
