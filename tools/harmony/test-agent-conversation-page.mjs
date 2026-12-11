/** 执行真实页面方法与 Controller；只替换 ArkUI 挂载、文件、录音及系统网络 ABI。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import test from 'node:test'
import { conversationRuntime, plain, root } from './agent-conversation-test-runtime.mjs'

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
const fields = source.slice(begin, methods).replace('export struct HarmonyAgentChatPage', 'export class Page')
  .replace(/@Storage(?:Link|Prop)\([^\n]*?\)\s*/g, '').replace(/@(?:State|Prop)\s*/g, '')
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
function harness(t) {
  const runtime = conversationRuntime()
  const { AgentConversationController } = runtime.load('harmony/commons/core_rust_bridge/src/main/ets/api/AgentConversationController.ets')
  const transport = new runtime.NativeRcpTransport()
  const base = 'https://synthetic.invalid/moviepilot'
  transport.setBaseUrl(base)
  transport.setSessionToken('synthetic-session')
  const state = {
    scope: 'auth-synthetic-1', payloads: [], uploads: [], downloads: [], deleted: [], historyReads: [], closed: [], removed: [], timers: new Map(),
    bytes: new Uint8Array([1, 2, 3]), fileSize: undefined, shortRead: false, nextFD: 10,
    sessions: [], commands: [], history: undefined, callback: undefined, upload: undefined,
    photo: undefined, document: undefined, recorder: undefined,
  }
  const service = {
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
  const uploaded = { id: 'upload', ref: 'message/agent/file/upload', name: 'upload.txt', kind: 'file',
    mimeType: 'text/plain', url: '/api/v1/message/agent/file/upload', downloadUrl: '/api/v1/message/agent/file/upload',
    sizeBytes: 3, sha256: 'a'.repeat(64) }
  const repository = {
    getAgentConversationController: () => controller,
    fetchAgentSessions: async () => await state.sessions,
    fetchAgentCommands: async () => await state.commands,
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
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4 },
    openSync: () => ({ fd: state.nextFD++ }),
    statSync: () => ({ size: state.fileSize ?? state.bytes.length }),
    readSync(_fd, buffer, options) {
      const count = state.shortRead ? (options.offset === 0 ? Math.min(2, state.bytes.length) : 0) : options.length
      new Uint8Array(buffer).set(state.bytes.subarray(options.offset, options.offset + count), options.offset)
      return count
    },
    closeSync: fd => state.closed.push(fd),
    unlinkSync: file => state.removed.push(file),
  }
  const exports = {}
  vm.runInNewContext(output.outputText, {
    exports, Uint8Array, ArrayBuffer, console,
    Scroller: class {},
    MoviePilotRepository: { shared: () => repository }, AGENT_ATTACHMENT_MAX_BYTES: 32 * 1024 * 1024,
    fileIo,
    photoAccessHelper: { PhotoViewMIMETypes: { IMAGE_TYPE: 'image' }, PhotoViewPicker: class {
      async select() { return state.photo ? await state.photo : { photoUris: [] } }
    } },
    picker: { DocumentViewPicker: class { async select() { return state.document ? await state.document : [] } } },
    media: { createAVRecorder: async () => await state.recorder, AudioSourceType: { AUDIO_SOURCE_TYPE_MIC: 1 },
      CodecMimeType: { AUDIO_AAC: 'aac' }, ContainerFormatType: { CFT_MPEG_4A: 1 } },
    setInterval(callback) { const id = state.timers.size + 1; state.timers.set(id, callback); return id },
    clearInterval: id => state.timers.delete(id),
  })
  const page = new exports.Page()
  page.getUIContext = () => ({ getHostContext: () => ({ cacheDir: '/synthetic-cache' }) })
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
  const pending = h.page.downloadAttachment(attachment, message.uiId)
  assert.equal(h.state.downloads[0].ref, 'original-ref')
  assert.equal(h.state.downloads[0].sizeBytes, 3)
  h.page.createNewSession()
  gate.resolve(new ArrayBuffer(3))
  await pending
  assert.deepEqual(plain(attachment), original)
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
  await h.page.deleteSession(other)
  assert.deepEqual(h.state.deleted, ['other'])
  assert.deepEqual(h.state.historyReads, [])
  assert.equal(h.controller.sessionID, original)
  assert.equal(h.page.sessions.length, 1)
  const history = source.slice(source.indexOf('  historySheetBuilder()'), source.indexOf('  attachSheetBuilder()'))
  const choose = history.indexOf('.onClick(() => this.switchSession(s))')
  const button = history.indexOf('Button({ type: ButtonType.Circle })')
  const remove = history.indexOf('.onClick(() => this.deleteSession(s))')
  assert.ok(choose >= 0 && choose < button && button < remove)
  assert.doesNotMatch(history.slice(remove + '.onClick(() => this.deleteSession(s))'.length), /\.onClick\(/)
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
