/** 对实际生产者、独立撤销标记与 Form 消费者执行会话和存储故障回归。 */
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import vm from 'node:vm'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdk = process.env.DEVECO_SDK_HOME || '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk'
const ts = require(path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'))
const sessionPath = 'harmony/commons/core_rust_bridge/src/main/ets/api/NativeWidgetSession.ets'
const syncPath = 'harmony/entry/src/main/ets/widget/HarmonyWidgetSyncService.ets'
const formPath = 'harmony/entry/src/main/ets/widget/MoviePilotFormAbility.ets'
const bridgePath = 'harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNativeCapabilities.ets'
const entryPath = 'harmony/entry/src/main/ets/entryability/EntryAbility.ets'
const rootPath = 'harmony/entry/src/main/ets/pages/Index.ets'
const deviceContractFixture = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/contracts/device.json'), 'utf8'))

/** 从共享黄金用例中取出指定设备桥场景。 */
function shareFixture(id) {
  const sequence = deviceContractFixture.sequences.find(item => item.id === id)
  assert.ok(sequence, `missing device fixture: ${id}`)
  assert.equal(sequence.environment.platform, 'harmony')
  return sequence
}

/** 运行真实生命周期方法，只剥离方法之外的 ArkUI 声明式布局。 */
function methodClass(relative, names, className, globals) {
  const source = fs.readFileSync(path.join(root, relative), 'utf8')
  const methods = names.map(name => {
    const match = new RegExp(`\\n  (?:private )?(?:async )?${name}\\(`).exec(source)
    assert.ok(match, name)
    return source.slice(match.index, source.indexOf('\n  }', match.index) + 4)
  }).join('\n')
  const output = ts.transpileModule(`export class ${className} { ${methods} }`, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
  }, reportDiagnostics: true })
  assert.equal(output.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(output.outputText, { exports, ...globals })
  return exports[className]
}

/** 提供显式挂起点，验证顺序由真实异步方法的 await 决定。 */
function deferred() {
  let resolve
  const promise = new Promise(done => { resolve = done })
  return { promise, resolve }
}

/** 仅替代 OHOS 边界；所有状态转换运行仓库实际 ArkTS 方法。 */
function environment({ now = null, token = 'A-token' } = {}) {
  const disk = new Map()
  const values = new Map()
  const persisted = new Map()
  const ctx = { filesDir: '/widget-test' }
  const updates = []
  const responses = []
  const clipboardWrites = []
  const failures = { delete: false, flush: false, short: false, rename: false, open: false, unlink: false }
  let failClipboardWrite = false
  const Clock = now ? class extends Date { static now() { return now.value } } : Date
  const repo = { baseUrl: 'https://example.test/mp', token, userName: 'A', generation: 1,
    nativePasskeySession() { return this.token ? this.generation : -1 },
    configureServer(server) { this.baseUrl = server },
    setAuthToken(token) { this.token = token; this.generation++ },
    async get(segments) {
      if (segments.join('/') === 'plugin/widgets/meta') return { status: 200, body: '[]' }
      if (segments.join('/') === 'dashboard/cpu') return { status: 200, body: '3' }
      return { status: 200, body: '{}' }
    },
    async fetchDashboardStats() { return { storageTotalBytes: 0, storageUsedBytes: 0, movieCount: 1, tvCount: 2,
      memoryPercent: 0, downloadSpeed: 0, uploadSpeed: 0 } },
    async fetchDownloads() { return [] }, async fetchTransferHistory() { return [] }, async fetchSubscriptions() { return [] },
  }
  const pref = {
    getSync(k, fallback) { return values.get(k) ?? fallback },
    putSync(k, v) { values.set(k, v) },
    deleteSync(k) { if (failures.delete) throw new Error('delete failed'); values.delete(k) },
    async get(k, fallback) { return values.get(k) ?? fallback },
    async put(k, v) { values.set(k, v) },
    async delete(k) { if (failures.delete) throw new Error('delete failed'); values.delete(k) },
    async flush() { if (failures.flush) throw new Error('flush failed'); persisted.clear(); for (const [k,v] of values) persisted.set(k,v) },
  }
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4, READ_ONLY: 8 },
    openSync(name) { if (failures.open) throw new Error('open failed'); if (name.endsWith('.pending')) disk.set(name, ''); return { fd: name } },
    writeSync(fd, data) { disk.set(fd, Buffer.from(data).toString()); return failures.short ? 1 : data.byteLength },
    fsyncSync() {}, closeSync() {}, renameSync(a,b) { if (failures.rename) throw new Error('rename failed'); disk.set(b,disk.get(a)); disk.delete(a) },
    accessSync(name) { return disk.has(name) },
    unlinkSync(name) { if (failures.unlink) throw new Error('unlink failed'); disk.delete(name) },
    readTextSync(name) { if (!disk.has(name)) throw new Error('missing'); return disk.get(name) },
  }
  const cryptoFramework = { createMd() { let bytes; return {
    async update(blob) { bytes = blob.data }, async digest() { return { data: Uint8Array.from(createHash('sha256').update(bytes).digest()) } },
  } } }
  const preferencesApi = { getPreferencesSync: () => pref, getPreferences: async () => pref }
  const formProvider = { updateForm: async (id, value) => { updates.push({ id, value }) } }
  const commonImports = {
    '@kit.AbilityKit': {}, '@kit.CoreFileKit': { fileIo },
    '@kit.ArkData': { preferences: preferencesApi },
    '@kit.FormKit': { FormExtensionAbility: class {}, formBindingData: { createFormBindingData: v => v },
      formProvider },
    '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s) } },
      Base64Helper: class { decodeSync(value) { return Uint8Array.from(Buffer.from(value, 'base64')) } },
      TextDecoder: { create: () => ({ decodeToString: bytes => new TextDecoder().decode(bytes) }) } } },
    '@moviepilot/design_system': {}, './HarmonyPluginCapsule': { HarmonyPluginCapsuleManager: { shared: () => ({}) } },
  }
  /** 每次加载使用独立 JS 全局，模拟 FormExtensionAbility 新进程。 */
  function load(relative, imports = {}) {
    const output = ts.transpileModule(fs.readFileSync(path.join(root, relative), 'utf8'), { compilerOptions: {
      target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
    }, reportDiagnostics: true })
    assert.equal(output.diagnostics?.length ?? 0, 0)
    const exports = {}
    vm.runInNewContext(output.outputText, { exports, JSON, Date: Clock, Math, Object, Array, String, Number, Set, Map, Uint8Array,
      AppStorage: { get: () => '', setOrCreate() {} },
      setInterval: () => 1, clearInterval() {}, setTimeout, clearTimeout,
      require(name) { if (name in imports) return imports[name]; if (name in commonImports) return commonImports[name];
        if (name.startsWith('@kit.')) return {}; throw new Error('unexpected import '+name) },
    })
    return exports
  }
  const session = load(sessionPath)
  const huks = {
    activeSession: null, loadActiveCalls: 0, clearSnapshotCalls: 0,
    async init() {},
    async loadActiveSession() { this.loadActiveCalls++; return this.activeSession },
    async clearWidgetSnapshot() { this.clearSnapshotCalls++; await pref.delete('mp_widget_snapshot_v1'); await pref.flush() },
  }
  const core = { ...session, MoviePilotRepository: { shared: () => repo }, NativeHuksStore: { shared: () => huks },
    formatByteSize: String, formatSpeed: String }
  const loadForm = () => {
    const freshSession = load(sessionPath)
    const ability = new (load(formPath, { '@moviepilot/core_rust_bridge': freshSession }).default)()
    ability.context = ctx
    return ability
  }
  const service = load(syncPath, { '@moviepilot/core_rust_bridge': core }).HarmonyWidgetSyncService.shared()
  const Bridge = load(bridgePath, { '@moviepilot/core_rust_bridge': core }).HarmonyPluginNativeCapabilities
  const bridge = new Bridge(() => ctx, () => repo.baseUrl, () => repo.token, (...args) => responses.push(args), () => {}, () => {}, (text) => {
    if (failClipboardWrite) { throw new Error('clipboard unavailable') }
    clipboardWrites.push(text)
  })
  bridge.activePluginId = 'plugin'
  bridge.activePluginName = 'Plugin'
  async function activate() {
    const scope = await session.nativeWidgetScopeForIdentity(repo.baseUrl, repo.userName)
    values.set('mp_active_widget_scope_v1', scope)
    values.set('mp_active_widget_generation_v1', repo.generation)
    session.NativeWidgetReadGuard.activate(ctx, scope, repo.generation)
    return scope
  }
  function add(ability, name, id = name) { return ability.onAddForm({ parameters: {
    'ohos.extra.param.key.form_identity': id, 'ohos.extra.param.key.form_name': name,
    'ohos.extra.param.key.form_dimension': '2*4',
  } }) }
  return { disk, values, persisted, ctx, updates, responses, clipboardWrites, failures, repo, pref, load, session, core,
    setClipboardFailure(value) { failClipboardWrite = value },
    loadForm, service, bridge, activate, add, huks, preferencesApi, formProvider }
}

test('真实 device.share handler 消费共享 copied 黄金序列', () => {
  const sequence = shareFixture('device-share-harmony-copied')
  const action = sequence.actions[0]
  const h = environment()
  assert.equal(h.bridge.handle(action.request.method, sequence.id, action.request.params), true)
  const response = h.responses.at(-1)
  const expected = sequence.expected.results[0]
  const actualResult = JSON.parse(response[2])
  assert.equal(response[1], true)
  assert.equal(expected.method, action.request.method)
  assert.deepEqual(actualResult, expected.result)
  assert.equal(action.driverOutcome.state, actualResult.outcome)
  assert.deepEqual(sequence.expected.errors, [])
  assert.deepEqual(sequence.expected.effects, ['clipboardCopied'])
  const parts = [action.request.params.text, action.request.params.url].filter(value => typeof value === 'string' && value.length > 0)
  assert.deepEqual(h.clipboardWrites, [parts.join('\n')])
})

test('真实 device.share handler 消费共享 binary-rejected 黄金序列且无剪贴板副作用', () => {
  const sequence = shareFixture('device-share-harmony-binary-rejected')
  const action = sequence.actions[0]
  const h = environment()
  assert.equal(h.bridge.handle(action.request.method, sequence.id, action.request.params), true)
  const response = h.responses.at(-1)
  const expectedError = sequence.expected.errors[0]
  assert.equal(response[1], false)
  assert.equal(response[3], expectedError.code)
  assert.equal(response[5], expectedError.message)
  assert.equal(action.driverOutcome.state, 'failed')
  assert.equal(action.driverOutcome.errorCode, response[3])
  assert.deepEqual(sequence.expected.results, [])
  assert.deepEqual(sequence.expected.effects, ['noSideEffect'])
  assert.deepEqual(h.clipboardWrites, [])
})

test('真实 device.share handler 消费共享 title-rejected 黄金序列且无剪贴板副作用', () => {
  const sequence = shareFixture('device-share-harmony-title-rejected')
  const action = sequence.actions[0]
  const h = environment()
  assert.equal(h.bridge.handle(action.request.method, sequence.id, action.request.params), true)
  const response = h.responses.at(-1)
  const expectedError = sequence.expected.errors[0]
  assert.equal(response[1], false)
  assert.equal(response[3], expectedError.code)
  assert.equal(response[5], expectedError.message)
  assert.equal(action.driverOutcome.state, 'failed')
  assert.equal(action.driverOutcome.errorCode, response[3])
  assert.deepEqual(sequence.expected.results, [])
  assert.deepEqual(sequence.expected.effects, ['noSideEffect'])
  assert.deepEqual(h.clipboardWrites, [])
})

test('真实 device.share handler 明确拒绝未消费的 title、mimeType 和 fileName', () => {
  for (const params of [
    { text: '内容', mimeType: 'application/pdf' },
    { text: '内容', fileName: 'item.pdf' },
  ]) {
    const h = environment()
    assert.equal(h.bridge.handle('device.share', 'share-rejected', params), true)
    assert.deepEqual(h.clipboardWrites, [])
    assert.deepEqual(h.responses.at(-1).slice(0, 5), [
      'share-rejected', false, '{}', 'UNSUPPORTED_PARAMETER', 400,
    ])
  }
})

test('真实 device.share dispatch 拒绝空内容并把剪贴板错误作为失败返回', () => {
  const empty = environment()
  assert.equal(empty.bridge.handle('device.share', 'share-empty', {}), true)
  assert.deepEqual(empty.clipboardWrites, [])
  assert.equal(empty.responses.at(-1)[1], false)
  assert.equal(empty.responses.at(-1)[3], 'EMPTY_SHARE')

  const failed = environment()
  failed.setClipboardFailure(true)
  assert.equal(failed.bridge.handle('device.share', 'share-failed', { text: '内容' }), true)
  assert.deepEqual(failed.clipboardWrites, [])
  assert.equal(failed.responses.at(-1)[1], false)
  assert.equal(failed.responses.at(-1)[3], 'SHARE_FAILED')
})

test('真实播放桥写入 scoped envelope，系统重新投影保持曲目信息和当前会话', async () => {
  const h = environment(); const scope = await h.activate()
  h.bridge.nowPlayingTitle = 'Current track'; h.bridge.nowPlayingActive = true
  h.add(h.loadForm(), 'MoviePilotNowPlayingWidget')
  await h.bridge.syncNowPlayingWidgetStore(true, true, 1200)
  const raw = JSON.parse(h.values.get('mp_now_playing_widget_v1'))
  assert.equal(raw.scope, scope); assert.equal(raw.generation, 1); assert.ok(raw.expiresAt > Date.now())
  assert.equal(h.updates.at(-1).value.title, 'Current track')
  const projected = h.add(h.loadForm(), 'MoviePilotNowPlayingWidget')
  assert.equal(projected.active, true); assert.equal(projected.title, 'Current track'); assert.equal(projected.statusText, '')
})

test('真实 widget.update 不接纳历史 raw，runtime 单项保留自身期限且 list 拒绝旧归属', async () => {
  const h = environment(); await h.activate()
  h.values.set('mp_plugin_runtime_widgets_v1', JSON.stringify({ 'old::x': { pluginId: 'old', title: 'Old private' } }))
  await h.bridge.handleWidgetUpdate('u', { title: 'New', widgetKey: 'one' })
  const runtime = JSON.parse(h.values.get('mp_plugin_runtime_widgets_v1'))
  assert.deepEqual(Object.keys(runtime.entries), ['plugin::one'])
  assert.equal(runtime.entries['plugin::one'].scope, runtime.scope)
  const deadline = runtime.entries['plugin::one'].expiresAt
  await h.service.syncAll(h.ctx, true)
  const snapshot = JSON.parse(h.values.get('mp_plugin_widgets_snapshots_v1'))
  assert.equal(snapshot.entries[0].expiresAt, deadline)
  assert.equal(h.add(h.loadForm(), 'MoviePilotPluginWidget').title, 'New')
  runtime.entries['plugin::one'].expiresAt = Date.now() - 1
  h.values.set('mp_plugin_runtime_widgets_v1', JSON.stringify(runtime))
  await h.service.syncAll(h.ctx, true)
  assert.equal(JSON.parse(h.values.get('mp_plugin_widgets_snapshots_v1')).entries.length, 0)
  h.repo.userName = 'B'; h.repo.generation++
  await h.bridge.handleWidgetList('l')
  assert.equal(h.responses.at(-1)[2], '{"widgets":[]}')
})

test('注销 delete/flush 失败后重开 Preferences 与 Form 新进程仍由耐久标记闭锁', async () => {
  for (const failure of ['delete', 'flush']) {
    const h = environment(); const scope = await h.activate()
    h.values.set('mp_widget_snapshot_v1', JSON.stringify({ ...h.session.nativeWidgetSessionEnvelope(scope, 1), movies: 91 }))
    await h.pref.flush()
    h.failures[failure] = true
    await h.service.clearWidgetPrivateSnapshots(h.ctx)
    h.values.clear(); for (const [k,v] of h.persisted) h.values.set(k,v)
    const projection = h.add(h.loadForm(), 'MoviePilotWidget')
    assert.equal(projection.movies, 0, failure); assert.equal(projection.statusText, '登录后显示私有数据', failure)
  }
})

test('旧桥等待 artwork 后换账号、相同令牌重激活或注销均不能写回或直推', async () => {
  for (const mutation of ['account', 'generation', 'logout']) {
    const h = environment(); await h.activate()
    let release
    h.bridge.cacheWidgetArtworkToFile = () => new Promise(resolve => { release = resolve })
    const work = h.bridge.handleWidgetUpdate('late', { title: 'Private A', artworkUrl: '/cover' })
    if (mutation === 'account') h.repo.userName = 'B'
    if (mutation === 'generation') h.repo.generation++
    if (mutation === 'logout') { h.repo.token = ''; await h.service.clearWidgetPrivateSnapshots(h.ctx) }
    release(''); await work
    assert.equal(h.values.has('mp_plugin_runtime_widgets_v1'), false, mutation)
    assert.equal(h.updates.filter(u => u.value.title === 'Private A').length, 0, mutation)
  }
})

test('独立撤销标记短写或 rename 失败留下 pending，新 Form 进程仍拒绝旧允许标记', async () => {
  for (const failure of ['short', 'rename', 'open']) {
    const h = environment(); const scope = await h.activate()
    h.values.set('mp_widget_snapshot_v1', JSON.stringify({ ...h.session.nativeWidgetSessionEnvelope(scope, 1), movies: 91 }))
    await h.pref.flush(); h.failures[failure] = true; h.failures.flush = true
    await assert.rejects(h.service.clearWidgetPrivateSnapshots(h.ctx), /未能持久化/)
    h.values.clear(); for (const [k,v] of h.persisted) h.values.set(k,v)
    const projected = h.add(h.loadForm(), 'MoviePilotWidget')
    assert.equal(projected.movies, 0); assert.equal(projected.statusText, '登录后显示私有数据')
  }
})

test('删除已有允许标记失败时保持当前进程闭锁并向调用方报告清理失败', async () => {
  const h = environment(); await h.activate(); h.failures.unlink = true
  await assert.rejects(h.service.clearWidgetPrivateSnapshots(h.ctx), /未能持久化/)
  const local = h.add(h.loadForm(), 'MoviePilotWidget')
  assert.equal(local.movies, 0); assert.equal(local.statusText, '登录后显示私有数据')
})

test('无归属 raw runtime 从不包装为当前账号，过期单项不随外层快照续命', async () => {
  const h = environment(); await h.activate()
  h.values.set('mp_plugin_runtime_widgets_v1', JSON.stringify({ 'old::x': { pluginId: 'old', title: 'Old private' } }))
  await h.service.syncAll(h.ctx, true)
  assert.equal(JSON.parse(h.values.get('mp_plugin_widgets_snapshots_v1')).entries.length, 0)
})

test('一次接口失败不部分提交新主体并立即推送 stale 状态', async () => {
  const h = environment(); const scope = await h.activate()
  h.values.set('mp_widget_snapshot_v1', JSON.stringify({ ...h.session.nativeWidgetSessionEnvelope(scope, 1), movies: 77 }))
  h.add(h.loadForm(), 'MoviePilotWidget')
  h.repo.get = async segments => segments.join('/') === 'plugin/widgets/meta' ? { status: 503, body: '' } : { status: 200, body: '3' }
  await h.service.syncAll(h.ctx, true)
  const snapshot = JSON.parse(h.values.get('mp_widget_snapshot_v1'))
  assert.equal(snapshot.movies, 77); assert.equal(snapshot.state, 'stale')
  assert.equal(h.updates.at(-1).value.movies, 77)
  assert.equal(h.updates.at(-1).value.statusText, '刷新失败，显示上次有效数据')
})

test('插件目录接受的数组信封都必须实际投影条目，不能刷新成空列表', async () => {
  const items = [{ plugin_id: 'SyntheticPlugin', key: 'card', name: 'Synthetic' }]
  for (const catalog of [items, { data: items }, { list: items }, { items }, { data: { list: items } }, { data: { items } }]) {
    const h = environment(); await h.activate()
    const originalGet = h.repo.get
    h.repo.get = async segments => segments.join('/') === 'plugin/widgets/meta'
      ? { status: 200, body: JSON.stringify(catalog) }
      : segments.join('/').startsWith('plugin/widgets/')
        ? { status: 200, body: JSON.stringify({ title: 'Synthetic private', metrics: [] }) }
        : originalGet(segments)
    await h.service.syncAll(h.ctx, true)
    const snapshot = JSON.parse(h.values.get('mp_plugin_widgets_snapshots_v1'))
    assert.equal(snapshot.entries.length, 1)
    assert.equal(snapshot.entries[0].title, 'Synthetic private')
  }
})

test('注销清理尚未持久化时后台同步不恢复旧 token，即使仍处在节流窗口', async () => {
  const h = environment(); await h.activate(); await h.service.syncAll(h.ctx, true)
  h.huks.activeSession = { serverUrl: h.repo.baseUrl, token: h.repo.token, userName: h.repo.userName,
    keepLogin: true, allowSelfSigned: false }
  h.repo.token = ''; h.repo.generation++
  await h.service.syncAll(h.ctx)
  assert.equal(h.huks.loadActiveCalls, 0)
  assert.equal(h.repo.token, '')
  assert.equal(h.values.has('mp_widget_snapshot_v1'), false)
  const projection = h.add(h.loadForm(), 'MoviePilotWidget')
  assert.equal(projection.movies, 0); assert.equal(projection.statusText, '登录后显示私有数据')
})

test('旧同步仍等待网络时注销先撤销读取，旧响应返回后不会重新激活卡片', async () => {
  const h = environment(); const scope = await h.activate()
  h.values.set('mp_widget_snapshot_v1', JSON.stringify({ ...h.session.nativeWidgetSessionEnvelope(scope, 1), movies: 77 }))
  const started = deferred(); const gate = deferred(); const fetch = h.repo.fetchDashboardStats
  h.repo.fetchDashboardStats = async () => { started.resolve(); await gate.promise; return fetch() }
  const oldSync = h.service.syncAll(h.ctx, true); await started.promise
  h.repo.token = ''; h.repo.generation++
  await h.service.syncAll(h.ctx, true)
  assert.equal(h.session.NativeWidgetReadGuard.allows(h.ctx, scope, 1), false)
  assert.equal(h.values.has('mp_widget_snapshot_v1'), false)
  gate.resolve(); await oldSync
  assert.equal(h.values.has('mp_widget_snapshot_v1'), false)
  assert.equal(h.add(h.loadForm(), 'MoviePilotWidget').statusText, '登录后显示私有数据')
})

test('新登录采集可以并行但提交等待旧注销 flush，旧清理完成后新快照耐久可读', async () => {
  const h = environment(); await h.activate(); await h.service.syncAll(h.ctx, true)
  const gate = deferred(); const started = deferred(); const fetched = deferred()
  let first = true
  h.pref.flush = async () => {
    const captured = new Map(h.values)
    if (first) { first = false; started.resolve(); await gate.promise }
    h.persisted.clear(); for (const [key, value] of captured) h.persisted.set(key, value)
  }
  h.repo.token = ''; h.repo.generation++
  const clearing = h.service.clearWidgetPrivateSnapshots(h.ctx); await started.promise
  h.repo.token = 'B-token'; h.repo.userName = 'B'; h.repo.generation++
  const fetch = h.repo.fetchDashboardStats
  h.repo.fetchDashboardStats = async () => { fetched.resolve(); return fetch() }
  const newSync = h.service.syncAll(h.ctx, true); await fetched.promise
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(h.values.has('mp_widget_snapshot_v1'), false, '新会话不能抢在旧 flush 前提交')
  gate.resolve(); await clearing; await newSync
  const expected = h.values.get('mp_widget_snapshot_v1')
  const current = JSON.parse(expected)
  assert.equal(current.generation, h.repo.generation)
  assert.equal(h.huks.clearSnapshotCalls, 0)
  assert.equal(h.values.get('mp_widget_snapshot_v1'), expected)
  assert.equal(h.persisted.get('mp_widget_snapshot_v1'), expected)
  assert.equal(h.session.NativeWidgetReadGuard.allows(h.ctx, current.scope, current.generation), true)
  assert.equal(h.add(h.loadForm(), 'MoviePilotWidget').movies, 1)
})

test('启动与无认证前台回调等待根页面恢复，不提前清除有效缓存', async () => {
  const h = environment(); await h.activate(); await h.service.syncAll(h.ctx, true)
  const expected = h.values.get('mp_widget_snapshot_v1')
  h.repo.token = ''
  const Entry = methodClass(entryPath, ['onCreate', 'onForeground'], 'EntryAbility', {
    AppStorage: { get() {} }, MoviePilotRepository: h.core.MoviePilotRepository,
    NativeHuksStore: h.core.NativeHuksStore,
    HarmonyWidgetSyncService: { shared: () => h.service },
    HarmonyAppearanceStore: { initDefaults() {}, ensureAppStorageDefaults() {}, normalizeMode: () => 'dark' },
    PlaybackPreferencesStore: { ensureAppStorageDefaults() {}, async init() {} },
    PasskeyAuthManager: { shared: () => ({ notifyAppForegrounded() {} }) },
  })
  Entry.markAppearanceHydratedAndSync = () => {}
  const ability = new Entry()
  Object.assign(ability, { context: { ...h.ctx, config: { colorMode: 0 } }, syncSystemColorMode() {},
    registerEnvironmentColorModeListener() {}, handleIncomingWant() {} })
  ability.onCreate({}, {}); await Entry.storeInitPromise; ability.onForeground()
  assert.equal(h.huks.loadActiveCalls, 0)
  assert.equal(h.values.get('mp_widget_snapshot_v1'), expected)
})

test('根页面确认没有可恢复认证或读取失败后清除旧卡片，迟到旧恢复不清除新登录', async () => {
  for (const outcome of ['absent', 'storage-error', 'superseded']) {
    const h = environment(); await h.activate(); await h.service.syncAll(h.ctx, true)
    const expected = h.values.get('mp_widget_snapshot_v1')
    const gate = deferred(); const started = deferred(); let generation = 1; let cleared
    h.repo.authLifecycleGeneration = () => generation
    h.huks.loadServersList = async () => []
    h.huks.loadActiveSession = async () => {
      started.resolve(); await gate.promise
      if (outcome === 'storage-error') throw new Error('存储读取失败')
      return null
    }
    const Root = methodClass(rootPath, ['bootstrapSessionAndAppearance'], 'Page', {
      MoviePilotRepository: h.core.MoviePilotRepository, NativeHuksStore: h.core.NativeHuksStore,
      EntryAbility: { storeInitPromise: Promise.resolve() },
    })
    const page = new Root()
    Object.assign(page, { consumePendingIntents() {}, showAuthCleanupFailure() {},
      clearWidgetSnapshotsForCurrentSession() { cleared = h.service.clearWidgetPrivateSnapshots(h.ctx) } })
    const boot = page.bootstrapSessionAndAppearance(); await started.promise
    assert.equal(h.values.get('mp_widget_snapshot_v1'), expected)
    if (outcome === 'superseded') generation++
    gate.resolve(); await boot; await cleared
    if (outcome === 'superseded') assert.equal(h.values.get('mp_widget_snapshot_v1'), expected)
    else assert.equal(h.values.has('mp_widget_snapshot_v1'), false)
  }
})

test('表单推送等待 Preferences 句柄期间注销，恢复后只推送登录空态', async () => {
  const h = environment(); await h.activate(); await h.service.syncAll(h.ctx, true)
  h.add(h.loadForm(), 'MoviePilotWidget')
  const started = deferred(); const gate = deferred()
  h.preferencesApi.getPreferences = async () => { started.resolve(); await gate.promise; return h.pref }
  const work = h.service.refreshAllActiveForms(h.ctx); await started.promise
  h.repo.token = ''; h.repo.generation++
  h.session.NativeWidgetReadGuard.revoke(h.ctx)
  gate.resolve(); await work
  assert.equal(h.updates.at(-1).value.movies, 0)
  assert.equal(h.updates.at(-1).value.statusText, '登录后显示私有数据')
})

test('guard 检查后的注销微任务不能插入异步 block 读取并让旧快照在注销后重推', async () => {
  const h = environment(); await h.activate(); await h.service.syncAll(h.ctx, true)
  h.add(h.loadForm(), 'MoviePilotWidget')
  const allows = h.session.NativeWidgetReadGuard.allows.bind(h.session.NativeWidgetReadGuard)
  let queued = false; let revoked = false; let asynchronousBlockReads = 0
  h.session.NativeWidgetReadGuard.allows = (...args) => {
    const allowed = allows(...args)
    if (allowed && !queued) {
      queued = true
      queueMicrotask(() => { h.session.NativeWidgetReadGuard.revoke(h.ctx); revoked = true })
    }
    return allowed
  }
  const get = h.pref.get.bind(h.pref)
  h.pref.get = async (key, fallback) => {
    if (key === 'mp_widget_read_block_v1') asynchronousBlockReads++
    return get(key, fallback)
  }
  const afterLogout = []
  h.formProvider.updateForm = async (id, value) => { if (revoked) afterLogout.push({ id, value }) }
  await h.service.refreshAllActiveForms(h.ctx)
  assert.equal(queued, true); assert.equal(revoked, true)
  assert.equal(asynchronousBlockReads, 0)
  assert.equal(afterLogout.some(update => update.value.movies > 0), false)
})

test('每张卡片发送前复核耐久标记，跨进程撤销后不再发送捕获的私有投影', async () => {
  const h = environment(); await h.activate(); await h.service.syncAll(h.ctx, true)
  h.add(h.loadForm(), 'MoviePilotWidget', 'one'); h.add(h.loadForm(), 'MoviePilotWidget', 'two')
  const build = h.service.buildPayloadForBinding.bind(h.service)
  let revoked = false
  h.service.buildPayloadForBinding = (...args) => {
    const payload = build(...args)
    if (!revoked && payload.movies > 0) { h.session.NativeWidgetReadGuard.revoke(h.ctx); revoked = true }
    return payload
  }
  await h.service.refreshAllActiveForms(h.ctx)
  assert.equal(revoked, true)
  assert.equal(h.updates.slice(-2).some(update => update.value.movies > 0), false)
})

test('主体、播放、插件与独立 guard 期限受 JWT exp 约束，冷 Form 进程在认证到期后拒绝私有数据', async () => {
  const now = { value: Math.floor(Date.now() / 1000) * 1000 }
  const deadline = now.value + 120000
  const token = 'synthetic.' + Buffer.from(JSON.stringify({ exp: deadline / 1000 })).toString('base64url') + '.test'
  const h = environment({ now, token }); await h.activate()
  h.bridge.nowPlayingTitle = 'Private audio'; h.bridge.nowPlayingActive = true
  await h.bridge.syncNowPlayingWidgetStore(true, true, 1200)
  await h.bridge.handleWidgetUpdate('bounded', { title: 'Private plugin', widgetKey: 'one' })
  await h.service.syncAll(h.ctx, true)
  for (const key of ['mp_widget_snapshot_v1', 'mp_now_playing_widget_v1', 'mp_plugin_widgets_snapshots_v1', 'mp_plugin_runtime_widgets_v1']) {
    const snapshot = JSON.parse(h.values.get(key)); assert.equal(snapshot.expiresAt, deadline, key)
  }
  const guard = JSON.parse(h.disk.get(h.ctx.filesDir + '/moviepilot_widget_session_v1.json'))
  assert.equal(guard.expiresAt, deadline)
  assert.equal(h.add(h.loadForm(), 'MoviePilotWidget').movies, 1)
  now.value = deadline
  assert.equal(h.session.NativeWidgetReadGuard.allows(h.ctx, guard.scope, guard.generation), false)
  assert.equal(h.add(h.loadForm(), 'MoviePilotWidget').movies, 0)
  assert.equal(h.add(h.loadForm(), 'MoviePilotNowPlayingWidget').title, '')
  assert.equal(h.add(h.loadForm(), 'MoviePilotPluginWidget').hasWidget, false)
})

test('JWT 已过期不能重开读标记，未知令牌继续采用 30 分钟 TTL 且旧无期限 guard 拒绝', async () => {
  const h = environment(); const now = Date.now()
  assert.equal(h.session.nativeWidgetSessionEnvelope('scope', 1, now, 'opaque-token').expiresAt, now + 1800000)
  const token = 'synthetic.' + Buffer.from(JSON.stringify({ exp: 0 })).toString('base64url') + '.test'
  const expired = h.session.nativeWidgetSessionEnvelope('scope', 1, now, token)
  assert.equal(expired.expiresAt, 0)
  assert.throws(() => h.session.NativeWidgetReadGuard.activate(h.ctx, 'scope', 1, expired.expiresAt), /已过期/)
  h.disk.set(h.ctx.filesDir + '/moviepilot_widget_session_v1.json', JSON.stringify({ scope: 'scope', generation: 1 }))
  assert.equal(h.session.NativeWidgetReadGuard.allows(h.ctx, 'scope', 1), false)
})
