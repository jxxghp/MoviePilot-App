/** 执行真实页面方法与 Controller；只替换 ArkUI 挂载、文件、录音及系统网络 ABI。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import test from 'node:test'
import { conversationRuntime, plain, root } from './agent-conversation-test-runtime.mjs'
import { agentRepositoryRuntime } from './agent-repository-test-runtime.mjs'

const source = fs.readFileSync(path.join(root, 'harmony/features/agent/src/main/ets/AgentChatPage.ets'), 'utf8')
const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'ets/build-tools/ets-loader/node_modules/typescript',
].map(relative => path.join(sdk, relative))).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)

// 仅移除 ArkUI 装饰器与声明式 Builder；所有页面字段和事件方法保留原始生产源码。
const row = source.slice(source.indexOf('class ObservableAgentMessage'), source.indexOf('/** 文件选择、上传'))
const selection = source.slice(source.indexOf('function agentRenderKey'), source.indexOf('/** 可观察行只保存'))
const begin = source.indexOf('export struct HarmonyAgentChatPage')
const methods = source.indexOf('  private currentQuickSkills()', begin)
const end = source.indexOf('  @Builder\n  historySheetBuilder()', methods)
assert.ok(begin >= 0 && methods > begin && end > methods)
const fields = source.slice(begin, methods).replace('export struct HarmonyAgentChatPage', 'export class HarmonyAgentChatPage')
  .replace(/@Storage(?:Link|Prop)\([^\n]*?\)\s*/g, '').replace(/@Watch\([^)]*\)\s*/g, '').replace(/@(?:State|Prop)\s*/g, '')
const output = ts.transpileModule(`${selection}\n${row}\n${fields}${source.slice(methods, end)}\n}\nexports.Row = ObservableAgentMessage;\nexports.isAgentButtonSelected = isAgentButtonSelected;\nexports.agentRenderKey = agentRenderKey;\nexports.agentSegmentRenderKey = agentSegmentRenderKey;`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(output.diagnostics?.length ?? 0, 0)

/** 提供可控 Promise，以真实完成顺序验证离页和切换后的结果归属。 */
function deferred() {
  let resolve, reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

/** 让 Controller 的原生完成处理链执行，不使用计时器猜测结果。 */
async function flush() { for (let i = 0; i < 8; i++) await Promise.resolve() }

/** 一组独立的真实页面、规范 Controller 与 POST Transport。 */
function harness(t, catalogs = {}) {
  const runtime = conversationRuntime()
  const { AgentConversationController } = runtime.load('harmony/commons/core_rust_bridge/src/main/ets/api/AgentConversationController.ets')
  const transport = new runtime.NativeRcpTransport()
  const base = 'https://synthetic.invalid/moviepilot'
  transport.setBaseUrl(base)
  transport.setSessionToken('synthetic-session')
  const state = {
    scope: 'auth-synthetic-1', payloads: [], uploads: [], downloads: [], deleted: [], historyReads: [], closed: [], removed: [], timers: new Map(),
    bytes: new Uint8Array([1, 2, 3]), fileSize: undefined, shortRead: false, nextFD: 10,
    sessions: catalogs.sessions ?? [], commands: catalogs.commands ?? [], history: undefined, callback: undefined, upload: undefined,
    photo: undefined, document: undefined, recorder: undefined,
  }
  const service = {
    supportsAgentHistory: async () => false,
    agentConversationScopeID: () => state.scope,
    fetchAgentSessionDetail: async id => {
      state.historyReads.push(id)
      return state.history ? await state.history(id) : { session_id: id, messages: [], is_processing: false }
    },
    triggerAgentCallback: async payload => {
      assert.ok(state.callback, '该测试必须明确设置真实回执')
      return await state.callback(JSON.parse(payload))
    },
    stopAgentSession: async () => true,
    startAgentChatPayload(payload, onEvent) {
      state.payloads.push(JSON.parse(payload))
      return transport.startSsePost(`${base}/api/v1/message/agent/stream`, 'synthetic-session', payload,
        { 'X-MoviePilot-Agent-Interaction': '1' }, onEvent)
    },
  }
  const controller = new AgentConversationController(service)
  controller.setApplicationForeground(true)
  const uploaded = { id: 'upload', ref: 'message/agent/file/upload', name: 'upload.txt', kind: 'file',
    mimeType: 'text/plain', url: '/api/v1/message/agent/file/upload', downloadUrl: '/api/v1/message/agent/file/upload',
    sizeBytes: 3, sha256: 'a'.repeat(64) }
  const repository = {
    getAgentConversationController: () => controller,
    fetchAgentSessions: async (page, count) => catalogs.repository ?
      await catalogs.repository.fetchAgentSessions(page, count) : await state.sessions,
    fetchAgentCommands: async () => catalogs.repository ? await catalogs.repository.fetchAgentCommands() : await state.commands,
    uploadAgentAttachment: async (...args) => {
      state.uploads.push(args)
      return state.upload ? await state.upload(...args) : { ...uploaded }
    },
    fetchAgentAttachmentBytes: async attachment => {
      state.downloads.push(attachment)
      return state.download ? await state.download(attachment) : new ArrayBuffer(attachment.sizeBytes)
    },
    deleteAgentSession: async id => { state.deleted.push(id); return true },
  }
  const fileIo = {
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4, TRUNC: 8 },
    openSync: () => ({ fd: state.nextFD++ }),
    statSync: () => ({ size: state.fileSize ?? state.bytes.length }),
    readSync(_fd, buffer, options) {
      const count = state.shortRead ? (options.offset === 0 ? Math.min(2, state.bytes.length) : 0) : options.length
      new Uint8Array(buffer).set(state.bytes.subarray(options.offset, options.offset + count), options.offset)
      return count
    },
    async write(_fd, buffer) { (state.writes ??= []).push(buffer.byteLength); return buffer.byteLength },
    closeSync: fd => state.closed.push(fd),
    unlinkSync: file => state.removed.push(file),
  }
  const mediaSource = fs.readFileSync(path.join(root, 'harmony/features/agent/src/main/ets/AgentReplyMedia.ets'), 'utf8')
  const mediaModule = ts.transpileModule(mediaSource, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText
  const mediaExports = {}, exports = {}
  vm.runInNewContext(mediaModule, { exports: mediaExports, require: () => ({ fileIo }) })
  vm.runInNewContext(output.outputText, {
    exports, Uint8Array, ArrayBuffer, ...mediaExports, console,
    Scroller: class {},
    MoviePilotRepository: { shared: () => repository }, AGENT_ATTACHMENT_MAX_BYTES: 32 * 1024 * 1024,
    fileIo,
    photoAccessHelper: { PhotoViewMIMETypes: { IMAGE_TYPE: 'image' }, PhotoViewPicker: class {
      async select() { return state.photo ? await state.photo : { photoUris: [] } }
    } },
    picker: { DocumentSaveOptions: class {}, DocumentViewPicker: class {
      async select() { return state.document ? await state.document : [] }
      async save(options) { state.saveOptions = options; return state.save ? await state.save : [] }
    } },
    media: { createAVRecorder: async () => await state.recorder, AudioSourceType: { AUDIO_SOURCE_TYPE_MIC: 1 },
      CodecMimeType: { AUDIO_AAC: 'aac' }, ContainerFormatType: { CFT_MPEG_4A: 1 } },
    setInterval(callback) { const id = state.timers.size + 1; state.timers.set(id, callback); return id },
    clearInterval: id => state.timers.delete(id),
  })
  const page = new exports.HarmonyAgentChatPage()
  page.appForeground = true
  page.getUIContext = () => ({ getHostContext: () => ({ cacheDir: '/synthetic-cache' }), showAlertDialog: options => { state.dialog = options } })
  page.aboutToAppear()
  t.after(() => { page.aboutToDisappear(); controller.dispose() })
  const headers = (index = runtime.clients.length - 1, control = '') => runtime.clients[index].emit('headersReceive',
    { 'Content-Type': 'text/event-stream', 'X-MoviePilot-Agent-Control': control })
  const event = (value, index = runtime.clients.length - 1, name = '') => runtime.clients[index].emit('dataReceive',
    new TextEncoder().encode(`${name ? `event: ${name}\n` : ''}data: ${JSON.stringify(value)}\n\n`).buffer)
  return { runtime, state, controller, page, uploaded, headers, event, isAgentButtonSelected: exports.isAgentButtonSelected, renderKey: exports.agentRenderKey, segmentKey: exports.agentSegmentRenderKey }
}

test('实际页面绑定唯一规范消息，替换后稳定行引用切换到新规范对象', async t => {
  const h = harness(t)
  h.page.prompt = '开始'
  await h.page.send()
  h.headers()
  h.event({ type: 'start', session_id: h.controller.sessionID, assistant_message_id: 'assistant' })
  h.event({ type: 'delta', content: '原文' })
  const row = h.page.messages.find(item => item.message.id === 'assistant')
  assert.ok(row)
  assert.equal(row.message, h.controller.messages.find(item => item.id === 'assistant'))
  assert.deepEqual(Object.keys(row).sort(), ['message', 'revision', 'uiId'])
  const before = row.message
  h.event({ type: 'message_update', target_message: { id: 'assistant', content: '', status: 'done',
    tools: [], segments: [], attachments: [], choices: [] } })
  assert.equal(h.page.messages.find(item => item.uiId === row.uiId), row)
  assert.notEqual(row.message, before)
  assert.equal(row.message, h.controller.messages.find(item => item.id === 'assistant'))
  assert.equal(row.message.content, '')
})

test('忙碌时真实页面仍发送独立追问，附件原引用按类型进入精确 payload', async t => {
  const h = harness(t)
  h.page.prompt = '第一轮'
  await h.page.send()
  assert.equal(h.controller.busy, true)
  h.page.prompt = '补充'
  h.page.pendingAttachments = ['image', 'audio', 'file'].map((kind, index) => ({ ...h.uploaded, kind,
    id: String(index), ref: `original-${kind}`, url: `/${kind}`, name: `${kind}.bin` }))
  assert.equal(h.page.canSubmit(), true)
  await h.page.send()
  assert.equal(h.state.payloads.length, 2)
  assert.deepEqual(h.state.payloads[1].images, ['original-image'])
  assert.deepEqual(h.state.payloads[1].audio_refs, ['original-audio'])
  assert.deepEqual(h.state.payloads[1].files, [{ ref: 'original-file', name: 'file.bin', mime_type: 'text/plain', size: 3, status: 'ready' }])
  assert.equal(h.controller.messages.length, 2)
  assert.ok(h.controller.messages.every(item => item.role === 'user'))
  assert.equal(h.page.prompt, '')
  assert.equal(h.page.pendingAttachments.length, 0)
  assert.equal(h.controller.messages[1].attachments[2].sha256, 'a'.repeat(64))
})

test('读取历史时页面方法禁止发消息，失败不清除输入', async t => {
  const h = harness(t), gate = deferred()
  h.state.history = () => gate.promise
  const opening = h.page.switchSession({ sessionId: 'history', title: '历史' })
  h.page.prompt = '保留输入'
  assert.equal(h.page.canSubmit(), false)
  await h.page.send()
  assert.equal(h.state.payloads.length, 0)
  assert.equal(h.page.prompt, '保留输入')
  gate.resolve({ session_id: 'history', messages: [], is_processing: false })
  await opening
})

test('真实页面选择事务成功最多续发一次，重复点击不追加用户回显', async t => {
  const h = harness(t), gate = deferred()
  h.page.prompt = '选择'
  await h.page.send()
  h.headers()
  h.event({ type: 'start', session_id: h.controller.sessionID, assistant_message_id: 'assistant' })
  h.event({ type: 'choice', choice: { id: 'choice', buttons: [{ label: 'A', callback_data: 'choice:a' }] } })
  const row = h.page.messages.find(item => item.message.id === 'assistant')
  h.state.callback = () => gate.promise
  const first = h.page.choose(row.uiId, 'choice', 'choice:a')
  const second = h.page.choose(row.uiId, 'choice', 'choice:a')
  assert.equal(h.controller.isCallbackPending('choice'), true)
  gate.resolve({ success: true, message: '', data: { message: '续发', already_selected: false, display_message: 'A',
    traditional: false, session_id: h.controller.sessionID, original_message_id: 'assistant',
    choice_selection: { choice_id: 'choice', selected_label: 'A', selected_value: 'a' },
    feedback: { request_id: 'choice', selected_label: 'A', selected_value: 'a' } } })
  await Promise.all([first, second])
  assert.equal(h.state.payloads.length, 2)
  assert.equal(h.state.payloads[1].echo_user, false)
  assert.equal(h.state.payloads[1].original_message_id, 'assistant')
  assert.equal(h.controller.messages.filter(item => item.role === 'user').length, 1)
  assert.equal(row.message.choices[0].status, 'selected')
})

test('页面离开清除保护区，普通真实流继续；重新进入不会恢复旧秘密', async t => {
  const h = harness(t)
  h.page.prompt = '开始'
  await h.page.send()
  h.headers()
  h.event({ type: 'delta', content: '普通前文' })
  h.event({ content: '秘密一' }, undefined, 'interaction-protected')
  assert.equal(h.page.protectedDeliveries.length, 1)
  h.page.aboutToDisappear()
  assert.equal(h.page.protectedDeliveries.length, 0)
  h.event({ content: '迟到秘密' }, undefined, 'interaction-protected')
  h.event({ type: 'delta', content: '普通后文' })
  assert.equal(h.controller.messages.at(-1).content, '普通前文普通后文')
  assert.equal(h.controller.protectedDeliveries.length, 0)
  h.page.aboutToAppear()
  assert.equal(h.page.messages.at(-1).message, h.controller.messages.at(-1))
  assert.equal(h.page.protectedDeliveries.length, 0)
})

test('认证 dispose 的最后通知清除旧页面私有行、保护区与待发附件', async t => {
  const h = harness(t)
  h.page.prompt = '旧账号内容'
  await h.page.send()
  h.page.sessions = [{ sessionId: 'old', title: '旧目录' }]
  h.page.commands = [{ command: '/old' }]
  h.page.pendingAttachments = [h.uploaded]
  h.page.notice = '旧附件名称'
  h.state.scope = 'auth-synthetic-2'
  h.controller.dispose()
  assert.equal(h.page.messages.length, 0)
  assert.equal(h.page.protectedDeliveries.length, 0)
  assert.equal(h.page.pendingAttachments.length, 0)
  assert.equal(h.page.sessions.length, 0)
  assert.equal(h.page.commands.length, 0)
  assert.equal(h.page.notice, '')
  assert.equal(h.page.sending, false)
})

test('真实上传方法在分配与网络之前拒绝超过 32 MiB 的文件并关闭描述符', async t => {
  const h = harness(t)
  h.state.fileSize = 32 * 1024 * 1024 + 1
  await h.page.uploadUri('/fixture', 'large.bin', 'application/octet-stream')
  assert.equal(h.state.uploads.length, 0)
  assert.deepEqual(h.state.closed, [10])
  assert.match(h.page.notice, /超过 32 MiB/)
  assert.equal(h.page.uploading, false)
})

test('真实上传方法短读明确失败，不把截断附件提交给 Repository', async t => {
  const h = harness(t)
  h.state.shortRead = true
  await h.page.uploadUri('/fixture', 'short.bin', 'application/octet-stream')
  assert.equal(h.state.uploads.length, 0)
  assert.deepEqual(h.state.closed, [10])
  assert.match(h.page.notice, /读取不完整/)
})

test('上传绑定发起会话且保存完整回执，切会话后的迟到回执被丢弃', async t => {
  const h = harness(t), gate = deferred()
  const initial = h.controller.sessionID
  await h.page.uploadUri('/fixture', 'first.txt', 'text/plain')
  assert.equal(h.state.uploads[0][3], initial)
  assert.equal(h.page.pendingAttachments[0].ref, h.uploaded.ref)
  assert.deepEqual([...h.state.uploads[0][0]], [1, 2, 3])
  h.state.upload = () => gate.promise
  const pending = h.page.uploadUri('/fixture', 'late.txt', 'text/plain')
  h.page.createNewSession()
  gate.resolve({ ...h.uploaded, name: 'late.txt' })
  await pending
  assert.equal(h.page.pendingAttachments.length, 0)
  assert.equal(h.page.uploading, false)
  assert.equal(h.page.notice, '')
})

test('头部规范化会话改变时丢弃旧上传，仍结束该上传拥有的 loading 标志', async t => {
  const h = harness(t), gate = deferred()
  h.state.upload = () => gate.promise
  const pending = h.page.uploadUri('/fixture', 'late.txt', 'text/plain')
  // 不经过页面切换，覆盖 SSE start 规范化 session 的相同归属变化。
  h.controller.newSession()
  gate.resolve({ ...h.uploaded })
  await pending
  assert.equal(h.page.pendingAttachments.length, 0)
  assert.equal(h.page.uploading, false)
})

test('上传等待时离页同步复位，重入可继续发送且新上传不被旧回执干扰', async t => {
  const h = harness(t), old = deferred(), fresh = deferred()
  h.state.upload = () => old.promise
  const first = h.page.uploadUri('/fixture', 'old.txt', 'text/plain')
  assert.equal(h.page.uploading, true)
  h.page.aboutToDisappear()
  assert.equal(h.page.uploading, false)
  h.page.aboutToAppear()
  h.page.prompt = '重入后可继续'
  assert.equal(h.page.canSubmit(), true)
  h.state.upload = () => fresh.promise
  const second = h.page.uploadUri('/fixture', 'fresh.txt', 'text/plain')
  old.resolve({ ...h.uploaded, name: 'old.txt' })
  await first
  assert.equal(h.page.uploading, true)
  assert.equal(h.page.pendingAttachments.length, 0)
  fresh.resolve({ ...h.uploaded, name: 'fresh.txt' })
  await second
  assert.equal(h.page.uploading, false)
  assert.equal(h.page.pendingAttachments.length, 1)
  assert.equal(h.page.pendingAttachments[0].name, 'fresh.txt')
})

test('系统图片选择器离页后返回不发起上传', async t => {
  const h = harness(t), gate = deferred()
  h.state.photo = gate.promise
  const pending = h.page.pickImageAttachment()
  h.page.aboutToDisappear()
  gate.resolve({ photoUris: ['/late.jpg'] })
  await pending
  assert.equal(h.state.uploads.length, 0)
  assert.equal(h.page.pendingAttachments.length, 0)
})

test('录音创建迟到只释放系统对象和文件，不重新激活页面', async t => {
  const h = harness(t), gate = deferred()
  const calls = { prepare: 0, start: 0, release: 0 }
  h.state.recorder = gate.promise
  const pending = h.page.startVoiceRecord()
  h.page.aboutToDisappear()
  gate.resolve({ async prepare() { calls.prepare++ }, async start() { calls.start++ }, async release() { calls.release++ } })
  await pending
  assert.deepEqual(calls, { prepare: 0, start: 0, release: 1 })
  assert.equal(h.page.recording, false)
  assert.deepEqual(h.state.closed, [10])
  assert.equal(h.state.removed.length, 1)
})

test('录音 stop 等待中切会话，释放完成后不上传到新会话', async t => {
  const h = harness(t), gate = deferred(), calls = { release: 0 }
  h.state.recorder = { async prepare() {}, async start() {}, stop: () => gate.promise,
    async release() { calls.release++ } }
  await h.page.startVoiceRecord()
  h.page.recordSeconds = 2
  const pending = h.page.stopVoiceRecordAndUpload()
  h.page.createNewSession()
  gate.resolve()
  await pending
  assert.equal(h.state.uploads.length, 0)
  assert.equal(calls.release, 1)
  assert.deepEqual(h.state.closed, [10])
  assert.equal(h.state.timers.size, 0)
})

test('bootstrap 目录延迟完成不能覆盖用户新建状态或自动选择历史', async t => {
  const h = harness(t), gate = deferred()
  h.state.sessions = gate.promise
  const pending = h.page.bootstrapAgent()
  h.page.createNewSession()
  const current = h.controller.sessionID
  gate.resolve([{ sessionId: 'old', title: '旧记录' }])
  await pending
  assert.equal(h.controller.sessionID, current)
  assert.equal(h.page.sessions.length, 0)
  assert.equal(h.page.loadingSessions, false)
  assert.equal(h.controller.messages.length, 0)
})

test('初次会话目录失败独立呈现错误，命令目录成功仍提交且结束各自 loading', async t => {
  const sessions = deferred(), commands = deferred()
  const h = harness(t, { sessions: sessions.promise, commands: commands.promise })
  commands.resolve([{ command: '/synthetic', description: '测试命令' }])
  await flush()
  assert.deepEqual(plain(h.page.commands), [{ command: '/synthetic', description: '测试命令' }])
  assert.equal(h.page.loadingCommands, false)
  assert.equal(h.page.loadingSessions, true)
  sessions.reject(new Error('HTTP 500'))
  await flush()
  assert.equal(h.page.sessions.length, 0)
  assert.match(h.page.sessionsError, /读取会话目录失败/)
  assert.equal(h.page.commandsError, '')
  assert.equal(h.page.loadingSessions, false)
})

test('命令目录失败不吞掉成功会话，重试只清自有错误并保留其他业务提示', async t => {
  const commands = deferred()
  const h = harness(t, { sessions: [{ sessionId: 'saved', title: '已保存' }], commands: commands.promise })
  await flush()
  assert.equal(h.page.sessions[0].sessionId, 'saved')
  commands.reject(new Error('命令权限拒绝'))
  await flush()
  assert.match(h.page.commandsError, /读取快捷命令失败/)
  assert.equal(h.page.sessionsError, '')
  assert.equal(h.page.loadingCommands, false)
  h.page.notice = '并行上传提示'
  h.page.sessionsError = '保留会话失败'
  h.state.commands = [{ command: '/retry', description: '恢复' }]
  await h.page.refreshCommands()
  assert.equal(h.page.commands[0].command, '/retry')
  assert.equal(h.page.commandsError, '')
  assert.equal(h.page.sessionsError, '保留会话失败')
  assert.equal(h.page.notice, '并行上传提示')
})

test('目录刷新失败保留既有值，成功空列表真实清空并只清本目录错误', async t => {
  const h = harness(t, { sessions: [{ sessionId: 'saved', title: '历史' }], commands: [{ command: '/old' }] })
  await flush()
  const sessions = deferred(), commands = deferred()
  h.state.sessions = sessions.promise
  h.state.commands = commands.promise
  const refreshingSessions = h.page.refreshSessions(), refreshingCommands = h.page.refreshCommands()
  sessions.reject(new Error('读取失败'))
  commands.reject(new Error('读取失败'))
  await Promise.all([refreshingSessions, refreshingCommands])
  assert.equal(h.page.sessions[0].sessionId, 'saved')
  assert.equal(h.page.commands[0].command, '/old')
  assert.ok(h.page.sessionsError.length > 0 && h.page.commandsError.length > 0)
  h.page.notice = '并行流提示'
  h.state.sessions = []
  await h.page.refreshSessions()
  assert.equal(h.page.sessions.length, 0)
  assert.equal(h.page.sessionsError, '')
  assert.ok(h.page.commandsError.length > 0)
  h.state.commands = []
  await h.page.refreshCommands()
  assert.equal(h.page.commands.length, 0)
  assert.equal(h.page.commandsError, '')
  assert.equal(h.page.notice, '并行流提示')
})

test('初始化两个目录均失败不会停留 loading 或伪装为成功空态', async t => {
  const sessions = deferred(), commands = deferred()
  const h = harness(t, { sessions: sessions.promise, commands: commands.promise })
  sessions.reject(new Error('会话失败'))
  commands.reject(new Error('命令失败'))
  await flush()
  assert.equal(h.page.loadingSessions, false)
  assert.equal(h.page.loadingCommands, false)
  assert.ok(h.page.sessionsError.length > 0 && h.page.commandsError.length > 0)
  assert.equal(h.page.notice, '')
})

test('真实 Repository HTTP 失败经页面保留缓存，实际重试和成功空信封清除对应错误与旧值', async t => {
  const network = agentRepositoryRuntime()
  const h = harness(t, { repository: network.repo })
  /** 仅交付系统 HTTP ABI 响应；生产 Transport 和 Repository 解码器完整执行。 */
  const respondCatalog = (kind, data, status = 200, success = true) => {
    const request = network.clients.findLast(item => item.url?.split('?')[0].endsWith(`/message/agent/${kind}`) && !item.answered)
    assert.ok(request, `缺少实际 ${kind} HTTP 请求`)
    assert.equal(request.options.method, 'GET')
    assert.equal(request.options.header.Authorization, `Bearer ${network.token}`)
    request.answered = true
    request.resolve({ responseCode: status, result: JSON.stringify({ success, message: success ? '' : '合成拒绝', data }), header: {} })
    return request
  }
  respondCatalog('sessions', [{ session_id: 'persisted', title: '真实解析目录', message_count: 2 }])
  respondCatalog('commands', [{ command: '/persisted', description: '真实解析命令', category: '其他', type: '', pid: null }])
  await flush()
  assert.equal(h.page.sessions[0].sessionId, 'persisted')
  assert.equal(h.page.commands[0].command, '/persisted')
  const sessionFailure = h.page.refreshSessions(), commandFailure = h.page.refreshCommands()
  const failedSessionRequest = respondCatalog('sessions', null, 500, false)
  const failedCommandRequest = respondCatalog('commands', null, 200, false)
  await Promise.all([sessionFailure, commandFailure])
  assert.equal(failedSessionRequest.destroys, 1)
  assert.equal(failedCommandRequest.destroys, 1)
  assert.equal(h.page.sessions[0].sessionId, 'persisted')
  assert.equal(h.page.commands[0].command, '/persisted')
  assert.ok(h.page.sessionsError.length > 0 && h.page.commandsError.length > 0)
  h.page.notice = '并行业务提示'
  const retrySessions = h.page.refreshSessions()
  respondCatalog('sessions', [])
  await retrySessions
  assert.equal(h.page.sessions.length, 0)
  assert.equal(h.page.sessionsError, '')
  assert.ok(h.page.commandsError.length > 0)
  const retryCommands = h.page.refreshCommands()
  respondCatalog('commands', [])
  await retryCommands
  assert.equal(h.page.commands.length, 0)
  assert.equal(h.page.commandsError, '')
  assert.equal(h.page.notice, '并行业务提示')
})

test('会话目录失败保留原页，整页重叠后仍能读取第三页', async t => {
  const network = agentRepositoryRuntime()
  const h = harness(t, { repository: network.repo })
  /** 断言收到指定服务端页码后投递其响应。 */
  const respondPage = (page, rows, status = 200) => {
    const request = network.clients.findLast(client => !client.answered &&
      client.url?.endsWith(`/sessions?page=${page}&count=30`))
    assert.ok(request, `未请求第 ${page} 页`)
    request.answered = true
    request.resolve({ responseCode: status, result: JSON.stringify({ success: status === 200, message: '', data: rows }), header: {} })
  }
  const first = Array.from({ length: 30 }, (_, index) => ({ session_id: `recent-${index}` }))
  respondPage(1, first)
  network.clients.find(client => client.url?.endsWith('/commands'))
    .resolve({ responseCode: 200, result: '{"success":true,"message":"","data":[]}', header: {} })
  await flush()
  assert.equal(h.page.sessions.length, 30)
  assert.equal(h.page.hasOlderSessions, true)
  const failed = h.page.refreshSessions(true)
  respondPage(2, null, 503)
  await failed
  assert.equal(h.page.failedSessionPage, 2)
  assert.equal(h.page.sessions.length, 30)
  const retry = h.page.refreshSessions(true)
  respondPage(2, first)
  await retry
  assert.equal(h.page.hasOlderSessions, true)
  assert.equal(h.page.sessions.length, 30)
  const last = h.page.refreshSessions(true)
  respondPage(3, [{ session_id: 'older' }])
  await last
  assert.equal(h.page.sessions.at(-1).sessionId, 'older')
  assert.equal(h.page.hasOlderSessions, false)
})

test('目录与快捷命令的 bindSheet 源码直接接线错误、重试和互斥空态', () => {
  // 主机运行器不执行 Builder DSL；此处仅核对正式接线，不冒充真实 ArkUI 显示或点击验收。
  const history = source.slice(source.indexOf('  historySheetBuilder()'), source.indexOf('  attachSheetBuilder()'))
  const attach = source.slice(source.indexOf('  attachSheetBuilder()'), source.indexOf('  build() {', source.indexOf('  attachSheetBuilder()')))
  assert.match(history, /if \(this\.failedSessionPage === 1\)/)
  assert.match(history, /Text\(this\.sessionsError\)/)
  assert.match(history, /onTap: \(\) => this\.refreshSessions\(\)/)
  assert.match(history, /this\.sessions\.length === 0 && this\.sessionsError\.length === 0/)
  assert.match(history, /else if \(this\.sessions\.length > 0\)/)
  assert.match(attach, /if \(this\.commandsError\.length > 0\)/)
  assert.match(attach, /Text\(this\.commandsError\)/)
  assert.match(attach, /onTap: \(\) => this\.refreshCommands\(\)/)
  assert.match(attach, /else if \(this\.commands\.length === 0\)/)
  assert.match(source, /\.onClick\(\(\) => \{\s*this\.refreshCommands\(\);\s*this\.showAttachSheet = true;/)
})

test('会话和命令刷新独立归属，较旧请求不能覆盖新值或清除新 loading', async t => {
  const h = harness(t)
  await flush()
  const old = deferred(), fresh = deferred(), commands = deferred()
  h.state.sessions = old.promise
  const first = h.page.refreshSessions()
  h.state.sessions = fresh.promise
  const second = h.page.refreshSessions()
  h.state.commands = commands.promise
  const third = h.page.refreshCommands()
  old.reject(new Error('旧失败'))
  await first
  assert.equal(h.page.loadingSessions, true)
  assert.equal(h.page.sessionsError, '')
  commands.resolve([{ command: '/independent' }])
  await third
  assert.equal(h.page.loadingCommands, false)
  assert.equal(h.page.loadingSessions, true)
  fresh.resolve([{ sessionId: 'new', title: '新记录' }])
  await second
  assert.equal(h.page.sessions[0].sessionId, 'new')
  assert.equal(h.page.commands[0].command, '/independent')
  assert.equal(h.page.loadingSessions, false)
})

test('实际 Controller 的 start 规范化同一会话身份后，两类账号目录成功结果仍提交', async t => {
  const sessions = deferred(), commands = deferred()
  const h = harness(t, { sessions: sessions.promise, commands: commands.promise })
  const clientSession = h.controller.sessionID, epoch = h.page.pageEpoch
  h.page.prompt = '规范化前提问'
  await h.page.send()
  h.headers()
  h.event({ type: 'start', session_id: 'server-canonical-session', assistant_message_id: 'canonical-assistant' })
  assert.notEqual(clientSession, h.controller.sessionID)
  assert.equal(h.controller.sessionID, 'server-canonical-session')
  assert.equal(h.page.activeSessionId, 'server-canonical-session')
  assert.equal(h.page.pageEpoch, epoch, '同一会话身份规范化不是用户切换页面或会话')
  assert.equal(h.controller.isCurrentScope(), true)
  sessions.resolve([{ sessionId: 'saved', title: '保存的历史' }])
  commands.resolve([{ command: '/saved', description: '保存的命令' }])
  await flush()
  assert.equal(h.page.sessions[0].sessionId, 'saved')
  assert.equal(h.page.commands[0].command, '/saved')
  assert.equal(h.page.sessionsError, '')
  assert.equal(h.page.commandsError, '')
  assert.equal(h.page.loadingSessions, false)
  assert.equal(h.page.loadingCommands, false)
})

test('实际 start 规范化后目录失败仍显示各自错误并保留缓存，不落为无错误空态', async t => {
  const h = harness(t, { sessions: [{ sessionId: 'cached', title: '旧历史' }], commands: [{ command: '/cached' }] })
  await flush()
  const sessions = deferred(), commands = deferred()
  h.state.sessions = sessions.promise
  h.state.commands = commands.promise
  const sessionRead = h.page.refreshSessions(), commandRead = h.page.refreshCommands()
  const epoch = h.page.pageEpoch, clientSession = h.controller.sessionID
  h.page.prompt = '正在运行'
  await h.page.send()
  h.headers()
  h.event({ type: 'start', session_id: 'server-canonical-session', assistant_message_id: 'canonical-assistant' })
  assert.notEqual(clientSession, h.controller.sessionID)
  assert.equal(h.page.pageEpoch, epoch)
  sessions.reject(new Error('会话目录HTTP失败'))
  commands.reject(new Error('命令目录业务失败'))
  await Promise.all([sessionRead, commandRead])
  assert.equal(h.page.sessions[0].sessionId, 'cached')
  assert.equal(h.page.commands[0].command, '/cached')
  assert.match(h.page.sessionsError, /读取会话目录失败/)
  assert.match(h.page.commandsError, /读取快捷命令失败/)
  assert.equal(h.page.loadingSessions, false)
  assert.equal(h.page.loadingCommands, false)
})

for (const invalidation of ['离页', '新会话', '切会话', '认证撤销']) {
  test(`目录等待时${invalidation}，迟到成功与失败均不能恢复列表或错误`, async t => {
    const h = harness(t)
    await flush()
    const sessions = deferred(), commands = deferred()
    h.state.sessions = sessions.promise
    h.state.commands = commands.promise
    const pending = h.page.bootstrapAgent()
    h.page.sessionsError = '旧目录错误'
    h.page.commandsError = '旧命令错误'
    if (invalidation === '离页') h.page.aboutToDisappear()
    else if (invalidation === '新会话') h.page.createNewSession()
    else if (invalidation === '切会话') await h.page.switchSession({ sessionId: 'another-session', title: '另一会话' })
    else { h.state.scope = 'auth-synthetic-2'; h.controller.dispose() }
    sessions.resolve([{ sessionId: 'late', title: '迟到目录' }])
    commands.reject(new Error('迟到失败'))
    await pending
    assert.equal(h.page.sessions.length, 0)
    assert.equal(h.page.commands.length, 0)
    assert.equal(h.page.loadingSessions, false)
    assert.equal(h.page.loadingCommands, false)
    assert.equal(h.page.sessionsError, '')
    assert.equal(h.page.commandsError, '')
  })
}

test('离页后重入的新目录独立完成，旧页两种迟到结果不覆盖新目录与 loading', async t => {
  const h = harness(t)
  await flush()
  const sessions = deferred(), commands = deferred()
  h.state.sessions = sessions.promise
  h.state.commands = commands.promise
  const oldPage = h.page.bootstrapAgent()
  h.page.aboutToDisappear()
  h.state.sessions = [{ sessionId: 'reentered', title: '重入目录' }]
  h.state.commands = [{ command: '/reentered' }]
  h.page.aboutToAppear()
  await flush()
  assert.equal(h.page.sessions[0].sessionId, 'reentered')
  assert.equal(h.page.commands[0].command, '/reentered')
  sessions.reject(new Error('旧页面失败'))
  commands.resolve([{ command: '/old-page' }])
  await oldPage
  assert.equal(h.page.sessions[0].sessionId, 'reentered')
  assert.equal(h.page.commands[0].command, '/reentered')
  assert.equal(h.page.sessionsError, '')
  assert.equal(h.page.commandsError, '')
  assert.equal(h.page.loadingSessions, false)
  assert.equal(h.page.loadingCommands, false)
})

test('下载调用既有安全 Repository 且不改附件，迟到回执不能修改新页面提示', async t => {
  const h = harness(t), gate = deferred()
  h.page.prompt = '附件'
  await h.page.send()
  h.headers()
  h.event({ type: 'attachment', attachment: { kind: 'file', url: '/file', ref: 'original-ref',
    download_url: '/download', size: 3, sha256: 'a'.repeat(64), name: 'file.txt' } })
  const message = h.controller.messages.at(-1), attachment = message.attachments[0]
  const original = plain(attachment)
  h.state.download = () => gate.promise
  const pending = h.page.downloadAttachment(attachment, message.uiId, 'file-action')
  assert.equal(h.state.downloads[0].ref, 'original-ref')
  assert.equal(h.state.downloads[0].sizeBytes, 3)
  h.page.createNewSession()
  gate.resolve(new ArrayBuffer(3))
  await pending
  assert.deepEqual(plain(attachment), original)
  assert.equal(h.page.notice, '')
})

test('会话切换撤销系统保存回调，同会话取消和成功分别结束且仅成功写入一次', async t => {
  const h = harness(t)
  h.page.prompt = '附件'
  await h.page.send()
  h.headers()
  h.event({ type: 'attachment', attachment: { kind: 'file', url: '/file', size: 3, name: 'file.txt' } })
  const original = h.controller.messages.at(-1)
  await h.page.downloadAttachment(original.attachments[0], original.uiId, 'document')
  assert.equal(h.state.saveOptions.newFileNames[0], 'file.txt')
  assert.equal(h.state.writes, undefined)
  h.state.save = Promise.resolve(['file://synthetic-output'])
  await h.page.downloadAttachment(original.attachments[0], original.uiId, 'document')
  assert.deepEqual(h.state.writes, [3])
  assert.equal(h.page.notice, '附件已保存')
  const selection = deferred()
  h.state.save = selection.promise
  const pending = h.page.downloadAttachment(original.attachments[0], original.uiId, 'document')
  await flush()
  h.page.createNewSession()
  selection.resolve(['file://synthetic-late'])
  await pending
  assert.deepEqual(h.state.writes, [3])
  assert.equal(h.page.notice, '')
})

test('拒绝发送的无效附件恢复草稿，消息不被伪造为已发送', async t => {
  const h = harness(t)
  h.page.prompt = '保留草稿'
  h.page.pendingAttachments = [{ ...h.uploaded, ref: '' }]
  await h.page.send()
  assert.equal(h.page.prompt, '保留草稿')
  assert.equal(h.page.pendingAttachments.length, 1)
  assert.equal(h.controller.messages.length, 0)
  assert.equal(h.state.payloads.length, 0)
})

test('同名不同回调按钮不猜业务值映射，只有唯一标签高亮', t => {
  const h = harness(t)
  const one = { label: '继续', callback_data: 'choice:one' }, two = { label: '继续', callback_data: 'choice:two' }
  const card = { id: 'choice', status: 'selected', prompt: '', buttons: [one, two], button_rows: [[one], [two]],
    selected_label: '继续', selected_value: 'business-value' }
  assert.equal(h.isAgentButtonSelected(card, one), false)
  assert.equal(h.isAgentButtonSelected(card, two), false)
  card.selected_value = 'choice:two'
  assert.equal(h.isAgentButtonSelected(card, two), false, '值偶然等于回调编码也不能证明按钮归属')
  card.buttons = [one]
  card.button_rows = [[one]]
  assert.equal(h.isAgentButtonSelected(card, one), true)
  card.selected_value = 'unrelated-business-value'
  assert.equal(h.isAgentButtonSelected(card, one), true)
  delete card.selected_label
  assert.equal(h.isAgentButtonSelected(card, one), false)
})

test('历史删除只执行删除方法，选择绑定在兄弟内容区且没有冒泡切换祖先', async t => {
  const h = harness(t)
  await flush()
  const original = h.controller.sessionID
  const other = { sessionId: 'other', title: '其他会话' }
  h.page.sessions = [{ sessionId: original, title: '当前' }, other]
  h.page.confirmDeleteSession(other)
  h.state.dialog.primaryButton.action()
  assert.deepEqual(h.state.deleted, [])
  h.page.confirmDeleteSession(other)
  h.state.dialog.secondaryButton.action()
  await flush()
  assert.deepEqual(h.state.deleted, ['other'])
  assert.deepEqual(h.state.historyReads, [])
  assert.equal(h.controller.sessionID, original)
  assert.equal(h.page.sessions.length, 1)
  const history = source.slice(source.indexOf('  historySheetBuilder()'), source.indexOf('  attachSheetBuilder()'))
  const choose = history.indexOf('.onClick(() => this.switchSession(s))')
  const button = history.indexOf('Button({ type: ButtonType.Circle })')
  const remove = history.indexOf('.onClick(() => this.confirmDeleteSession(s))')
  assert.ok(choose >= 0 && choose < button && button < remove)
  assert.doesNotMatch(history.slice(remove + '.onClick(() => this.confirmDeleteSession(s))'.length), /\.onClick\(/)
  assert.doesNotMatch(source, /stopPropagation/)
})

test('页面展示接线保留片段次序、稳定身份、按钮行和无复制保护 Text', () => {
  assert.doesNotMatch(source, /JSON\.parse|accText|toolsList|streamAgentChatPayload|triggerAgentCallback/)
  assert.match(source, /ForEach\(this\.currentMessage\(this\.revision\)\.segments/)
  assert.match(source, /this\.toolBuilder\(this\.currentMessage\(this\.revision\)\.tools\[segment\.toolIndex\]\)/)
  assert.match(source, /Text\(this\.currentMessage\(this\.revision\)\.content\)/)
  assert.match(source, /currentMessage\(_revision: number\): AgentConversationMessage \{ return this\.msg\.message; \}/)
  assert.match(source, /\(msg: ObservableAgentMessage\) => msg\.uiId/)
  assert.match(source, /ForEach\(card\.button_rows/)
  assert.match(source, /button\.description/)
  assert.match(source, /card\.selected_description/)
  const protectedBlock = source.slice(source.indexOf('ForEach(this.protectedDeliveries'), source.indexOf("}, (delivery: AgentConversationProtectedDelivery) => delivery.id)"))
  assert.match(protectedBlock, /Text\(delivery\.content\)/)
  assert.match(protectedBlock, /copyOption\(CopyOptions\.None\)/)
  assert.doesNotMatch(protectedBlock, /markdown|Clipboard|onClick|onLongPress/)
  assert.doesNotMatch(source, /msg\.uiId[^\n]*\$\{.*revision|msg\.uiId[^\n]*\+.*revision/)
})

/** 用同键复用的最小展示缓存验证生产键策略；不模拟 ArkUI 挂载或宣称真实屏幕验收。 */
function reconcilePresentation(previous, values, keyOf, render) {
  return new Map(values.map((value, index) => {
    const key = keyOf(value, index)
    return [key, previous.has(key) ? previous.get(key) : render(value)]
  }))
}

test('内层展示缓存按完整正文和表格值更新，等长替换不保留旧闭包', t => {
  const h = harness(t)
  const oldBlock = { kind: 'para', text: '原文' }
  const keyOf = (value, index) => h.renderKey('markdown', index, value)
  let view = reconcilePresentation(new Map(), [oldBlock], keyOf, item => item.text)
  view = reconcilePresentation(view, [{ kind: 'para', text: '新文' }], keyOf, item => item.text)
  assert.deepEqual([...view.values()], ['新文'])
  assert.equal(h.renderKey('markdown', 0, oldBlock), h.renderKey('markdown', 0, { ...oldBlock }))
  assert.notEqual(h.renderKey('markdown', 0, { kind: 'table', text: '', rows: [['甲']] }),
    h.renderKey('markdown', 0, { kind: 'table', text: '', rows: [['乙']] }))
  assert.match(source, /agentRenderKey\('markdown', idx, blk\)/)
  assert.doesNotMatch(source, /blk\.text\.length/)
})

test('工具片段和选择反馈完整值驱动子树，外层消息行身份不变', t => {
  const h = harness(t)
  const segment = { type: 'tool', toolIndex: 0 }
  const message = { uiId: 'stable-ui', tools: [{ id: 'tool', status: 'running', message: '执行' }] }
  const before = h.segmentKey(message, segment, 0)
  message.tools[0] = { id: 'tool', status: 'done', message: '完成' }
  assert.notEqual(h.segmentKey(message, segment, 0), before)
  assert.equal(message.uiId, 'stable-ui')
  const card = { id: 'choice', status: 'pending', button_rows: [[{ label: '同名', callback_data: 'a' }]] }
  const waiting = h.renderKey('choice', 0, card)
  assert.notEqual(h.renderKey('choice', 0, card, true), waiting)
  assert.notEqual(h.renderKey('choice', 0, { ...card, status: 'selected', selected_value: 'a' }), waiting)
  assert.notEqual(h.renderKey('attachment', 0, { url: '/same', name: '旧名' }),
    h.renderKey('attachment', 0, { url: '/same', name: '新名' }))
  assert.match(source, /agentSegmentRenderKey\(this\.currentMessage\(this\.revision\), segment, index\)/)
  assert.match(source, /agentRenderKey\('choice', index, card, this\.isChoicePending\(card\.id\)\)/)
})


test('共享真实形状回执的业务选择值独立于 callback_data，唯一标签仍可高亮', t => {
  const h = harness(t)
  const fixture = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/contracts/agent-conversation.json'), 'utf8'))
    .cases.find(item => item.id === 'agent-callback-first').instance
  const selection = fixture.data.choice_selection
  const card = { ...selection, id: selection.choice_id, status: 'selected' }
  assert.notEqual(card.selected_value, card.buttons[0].callback_data)
  assert.equal(h.isAgentButtonSelected(card, card.buttons[0]), true)
})

test('页面切回未列出的本地对话可重读，只有明确放弃且本次读取成功才移除本地行', async t => {
  const h = harness(t), page = h.page, c = h.controller, session = c.sessionID
  page.prompt = '待确认'
  await page.send()
  h.headers()
  h.event({ type: 'delta', content: '未保存的回复' })
  h.event({ type: 'done' })
  h.runtime.clients[0].resolve(200)
  await flush()
  const rows = c.messages.slice()
  page.createNewSession()
  assert.deepEqual(plain(page.pendingSessionIDs), [session])
  assert.equal(page.messages.length, 0)
  await page.reopenPending(session)
  assert.equal(page.messages[0].message, rows[0])
  assert.equal(page.messages[1].message, rows[1])
  assert.equal(page.unconfirmedStart, rows[0].uiId)
  await page.reloadHistory(false)
  assert.equal(c.messages.length, 2)
  h.state.history = async () => { throw new Error('offline') }
  await page.reloadHistory(true)
  assert.match(page.controllerNotice, /失败/)
  assert.equal(c.messages.length, 2)
  const late = deferred()
  h.state.history = () => late.promise
  const read = page.reloadHistory(true)
  page.aboutToDisappear()
  page.aboutToAppear()
  late.resolve({ session_id: session, messages: [], is_processing: false })
  await read
  assert.equal(c.messages.length, 2)
  h.state.history = undefined
  await page.reloadHistory(true)
  assert.equal(page.messages.length, 0)
  assert.equal(page.unconfirmedStart, '')
  assert.equal(h.state.payloads.length, 1)
  assert.match(source, /onTap: \(\) => this\.reloadHistory\(false\)/)
  assert.match(source, /onTap: \(\) => this\.reloadHistory\(true\)/)
})

test('删除会话和退出账号同步释放未确认行，不能被目录重开复活', async t => {
  const h = harness(t), c = h.controller
  for (const action of ['delete', 'logout']) {
    const session = c.sessionID
    await c.send('普通消息', [])
    h.page.createNewSession()
    assert.deepEqual(plain(c.pendingSessions), [session])
    if (action === 'delete') await h.page.deleteSession({ sessionId: session, title: '待删除' })
    else c.dispose()
    assert.deepEqual(plain(c.pendingSessions), [])
    assert.deepEqual(plain(h.page.pendingSessionIDs), [])
    assert.equal(c.messages.length, 0)
  }
})

test('旧版传统按钮中断后从页面只读取历史，不重新翻译或执行命令', async t => {
  const h = harness(t)
  const row = { id: 'm', role: 'assistant', createdAt: 0, status: 'done', content: '操作',
    choices: [{ id: 'c', buttons: [{ label: '确认', callback_data: 'plugin:ok' }] }] }
  h.state.history = async id => h.runtime.AgentConversationCodec.history({ session_id: id, messages: [row], is_processing: false })
  await h.page.switchSession({ sessionId: 's', title: '会话' })
  let callbacks = 0
  h.state.callback = async () => {
    callbacks++
    return { success: true, message: '', data: { message: 'CALLBACK:plugin:ok', display_message: 'plugin:ok',
      traditional: true, original_message_id: 'm', original_chat_id: null, already_selected: false,
      session_id: null, choice_selection: null, feedback: null } }
  }
  await h.page.choose('m', 'c', 'plugin:ok')
  assert.equal(h.state.payloads.length, 1)
  h.runtime.clients.at(-1).reject(new Error('EOF'))
  await flush()
  await flush()
  assert.equal(h.controller.choiceRecovery('m', 'c'), 'readOnly')
  const before = h.state.historyReads.length
  await h.page.choose('m', 'c', 'plugin:ok')
  await h.page.recoverChoice('m', 'c')
  assert.equal(h.state.historyReads.length, before + 1)
  assert.equal(callbacks, 1)
  assert.equal(h.state.payloads.length, 1)
  assert.match(source, /this[.]onRecoverChoice[(]this[.]msg[.]uiId, card[.]id[)]/)
  assert.match(source, /'readOnly' [?] '查看最新记录' : '核对并继续'/)
})
