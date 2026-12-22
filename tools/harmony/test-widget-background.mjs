/** 在冷表单实例执行生产 ArkTS，替换文件、HUKS、网络和桌面系统边界。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { setImmediate } from 'node:timers/promises'
import test from 'node:test'
import vm from 'node:vm'
import { compileArkts, compileArktsSource, cryptoFramework, historyUtil, plain, root } from './agent-conversation-test-runtime.mjs'

const backgroundPath = 'harmony/commons/core_rust_bridge/src/main/ets/api/NativeWidgetBackground.ets'
const sessionPath = 'harmony/commons/core_rust_bridge/src/main/ets/api/NativeWidgetSession.ets'
const formPath = 'harmony/entry/src/main/ets/widget/MoviePilotFormAbility.ets'
const sheetPath = 'harmony/features/settings/src/main/ets/WidgetBackgroundSheet.ets'
const registrationId = '11111111-1111-1111-1111-111111111111'
const owner = '1'.repeat(32)
const bearer = 'mpw_' + registrationId + '.' + 'a'.repeat(43)
const base = 'https://widget.example.test/moviepilot'
const ttl = 1800_000

/** 使用独立任务目录与虚拟时间，模拟主应用、表单进程和服务端的真实交界。 */
function harness(t) {
  const context = { filesDir: fs.mkdtempSync(path.join(os.tmpdir(), 'mp-widget-')) }
  t.after(() => fs.rmSync(context.filesDir, { recursive: true, force: true }))
  const state = { now: Date.now(), generation: 1, account: 'server|alice', failHuks: false,
    requests: [], registrations: [], reads: 0, updates: [], prefs: new Map(), grants: new Map(), closes: 0 }
  const activeFile = path.join(context.filesDir, 'mp-widget-background-grant')
  const fileIo = {
    OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
    /** 保留 SDK 对文件缺失报告的错误码。 */
    readTextSync: file => localFile(() => fs.readFileSync(file, 'utf8')),
    unlinkSync: file => localFile(() => fs.unlinkSync(file)),
    renameSync: fs.renameSync, closeSync: file => fs.closeSync(file.fd), fsyncSync: fs.fsyncSync,
    openSync: (file, mode) => ({ fd: fs.openSync(file, mode === 0 ? 'r' : 'w') }),
    writeSync: (fd, bytes) => fs.writeSync(fd, Buffer.from(bytes)),
  }
  const nativeStore = {
    /** 模拟同一 App 的 HUKS 具备跨进程解封能力，测试文件只写不透明记录。 */
    async sealWidgetGrant(value) {
      if (state.failHuks) throw new Error('HUKS unavailable')
      const encrypted = 'huks1:opaque:' + state.grants.size
      state.grants.set(encrypted, value)
      return encrypted
    },
    openWidgetGrant: async value => state.grants.get(value) ?? '',
  }
  const client = {
    baseUrl: () => base,
    accountStorageScope: () => state.account,
    settingsSessionGeneration: () => state.generation,
    /** 前台授权查询仍走主仓库契约。 */
    async get(segments) {
      state.reads++
      assert.deepEqual(plain(segments), ['widget', 'context'])
      return wrap({ owner, availableContents: ['overview', 'downloads'] })
    },
    /** 注册请求只携带随机安装标识。 */
    async postJson(segments, payload) {
      assert.deepEqual(plain(segments), ['widget', 'registrations'])
      const parsed = JSON.parse(payload)
      assert.deepEqual(Object.keys(parsed), ['installationId'])
      state.registrations.push(parsed.installationId)
      return wrap({ owner, registrationId, installationId: parsed.installationId,
        secret: bearer, expiresAt: state.now / 1000 + 86400, availableContents: ['overview', 'downloads'] })
    },
  }
  const transport = { rcp: {
    Request: class {
      /** 保留生产请求发送给 SDK 的地址、方法与请求头。 */
      constructor(url, method, headers) { Object.assign(this, { url, method, headers }) }
    },
    /** 发回可以暂停的分块响应，验证生产超限和迟到结果判断。 */
    createSession(configuration) {
      return {
        async fetch(request) {
          state.requests.push(request)
          const transfer = configuration.requestConfiguration.transfer
          assert.equal(transfer.autoRedirect, false)
          assert.ok(transfer.timeout.transferMs < 10000)
          assert.deepEqual(plain(request.headers), {
            authorization: 'Bearer ' + bearer, accept: 'application/json', 'cache-control': 'no-store',
          })
          if (request.method === 'DELETE') {
            assert.equal(request.url, base + '/api/v1/widget/registration')
            return { statusCode: 200 }
          }
          assert.equal(request.url, base + '/api/v1/widget/snapshot')
          const reply = state.network ? await state.network() : { status: 200, payload: snapshot() }
          const handler = configuration.requestConfiguration.tracing.httpEventsHandler
          if (reply.payload) {
            const bytes = new TextEncoder().encode(JSON.stringify(reply.payload))
            for (let offset = 0; offset < bytes.length; offset += 256) {
              const chunk = bytes.slice(offset, offset + 256)
              if (handler.onDataReceive(chunk.buffer) === 0) throw new Error('response was cancelled')
            }
          }
          return { statusCode: reply.status, headers: { 'content-type': 'application/json; charset=utf-8' },
            effectiveUrl: { href: reply.url ?? request.url } }
        },
        close() { state.closes++ },
      }
    },
  } }
  const store = {
    getSync: (key, fallback) => state.prefs.get(key) ?? fallback,
    putSync: (key, value) => state.prefs.set(key, value),
    flush: async () => {},
  }
  const sdk = {
    '@kit.AbilityKit': {}, '@kit.BasicServicesKit': {},
    '@kit.ArkTS': { util: { ...historyUtil, TextDecoder: { create: (_charset, options) => ({
      decodeToString: data => new TextDecoder('utf-8', options).decode(data),
    }) } } },
    '@kit.CoreFileKit': { fileIo },
    '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.RemoteCommunicationKit': transport,
    '@kit.ArkData': { preferences: { getPreferencesSync: () => store } },
    '@kit.FormKit': { FormExtensionAbility: class {},
      formBindingData: { createFormBindingData: value => value },
      formProvider: { updateForm: async (id, payload) => { state.updates.push({ id, payload: plain(payload) }) } } },
    '../bridge/RustCoreBridge': { RustCoreBridge: {
      normalizeServerAddress: url => new URL(url).href.replace(/\/$/, ''),
      buildV3EndpointUrl: (url, segments) => url + '/api/v1/' + segments.join('/'),
      serverAddressContains: (url, candidate) => candidate.startsWith(url + '/'),
    } },
    '../security/NativeHuksStore': { NativeHuksStore: { shared: () => nativeStore } },
    './NativeWidgetSession': { NATIVE_WIDGET_SNAPSHOT_TTL_MS: ttl },
  }
  /** 冷启动从磁盘重读授权，不携带主进程模块或主登录。 */
  function load(file, extra = {}, code = compileArkts(path.join(root, file))) {
    const exports = {}
    class Clock extends Date {
      /** 测试可以推动凭据和采样时间到期。 */
      static now() { return state.now }
    }
    vm.runInNewContext(code, { exports, Date: Clock, JSON, Object, Array, Uint8Array,
      require(name) {
        assert.ok(sdk[name] || extra[name], 'Unexpected system dependency ' + name)
        return sdk[name] ?? extra[name]
      },
    })
    return exports
  }
  /** 构造服务端的有限分区，真实采样早于本次响应。 */
  function snapshot(overrides = {}) {
    const seconds = state.now / 1000
    return { version: 1, owner, generatedAt: seconds, expiresAt: seconds + 3600,
      availableContents: ['overview', 'downloads'], ...overrides,
      sections: ['overview', 'downloads'].map(content => ({
        content, state: 'ready', title: content, updatedAt: seconds - 11,
        metrics: [{ id: 'one', title: 'Count', value: '1' }],
        items: [{ id: 'demo-private', title: 'Private media', subtitle: 'Private path', progress: 0.25 }],
      })),
    }
  }
  const createBackground = () => load(backgroundPath).NativeWidgetBackground
  /** 通过真实 onAddForm 装载绑定记录，使用独立的只读模块。 */
  function createCard(id, type = 'MoviePilotWidget') {
    const api = createBackground()
    const form = new (load(formPath, { '@moviepilot/core_rust_bridge': {
      ...load(sessionPath), NativeWidgetBackground: api, nativeWidgetSampleTime: time => String(time),
    } }).default)()
    form.context = context
    form.onAddForm({ parameters: {
      'ohos.extra.param.key.form_identity': id,
      'ohos.extra.param.key.form_name': type,
      'ohos.extra.param.key.form_dimension': '4*4',
    } })
    return form
  }
  const api = createBackground()
  /** 保留设置面板的生产状态与回调，只略去不能在宿主运行的 ArkUI 渲染。 */
  function createSheet() {
    const source = fs.readFileSync(path.join(root, sheetPath), 'utf8')
    const end = source.indexOf('  /** 右侧开关')
    assert.ok(end > 0)
    const logic = source.slice(0, end)
      .replace('@Component\nexport struct', 'export class')
      .replace(/@StorageLink\([^)]*\) |@State /g, '') + '}'
    const { WidgetBackgroundSheet } = load(sheetPath, {
      '@moviepilot/core_rust_bridge': { NativeWidgetBackground: api, MoviePilotRepository: { shared: () => ({
        baseUrl: base, accountStorageScope: client.accountStorageScope,
        settingsSessionGeneration: client.settingsSessionGeneration, get: client.get, postJson: client.postJson,
      }) } },
    }, compileArktsSource(logic, sheetPath))
    const sheet = new WidgetBackgroundSheet()
    sheet.getUIContext = () => ({ getHostContext: () => context })
    return sheet
  }
  return { api, createBackground, createCard, createSheet, client, activeFile, state, context, snapshot }
}

/** 将宿主机文件错误映射到 SDK 返回值。 */
function localFile(operation) {
  try { return operation() } catch (error) {
    if (error.code === 'ENOENT') throw { code: 13900002 }
    throw error
  }
}

/** 使用后端实际成功信封协议。 */
function wrap(data) { return { status: 200, body: JSON.stringify({ success: true, data: { version: 1, ...data } }) } }

/** 提供可由测试控制的网络阶段，以确定顺序模拟退出或切换。 */
function deferred() {
  let resolve
  const promise = new Promise(complete => { resolve = complete })
  return { promise, resolve }
}

test('设置开关同步旧状态时不撤销正在登记的授权，完成后可正常停用', async t => {
  const h = harness(t)
  const sheet = h.createSheet()
  const gate = deferred()
  const requested = deferred()
  const get = h.client.get
  h.client.get = async segments => {
    requested.resolve()
    await gate.promise
    return get(segments)
  }
  const persisted = deferred()
  sheet.onChange = persisted.resolve
  sheet.aboutToAppear()
  await setImmediate()

  sheet.changeToggle(true)
  await requested.promise
  // 系统开关在界面禁用或同步状态时回送旧值和重复值。
  sheet.changeToggle(false)
  sheet.changeToggle(true)
  gate.resolve()
  await setImmediate()
  assert.equal(await h.api.status(h.context, base, h.state.account), 'enabled')
  await persisted.promise
  assert.equal(sheet.status, 'enabled')
  assert.equal(h.state.registrations.length, 1)
  assert.deepEqual(h.state.requests.map(({ method }) => method), ['GET'])

  sheet.changeToggle(false)
  await setImmediate()
  assert.equal(sheet.status, 'off')
  assert.equal(await h.api.status(h.context, base, h.state.account), 'off')
  assert.deepEqual(h.state.requests.map(({ method }) => method), ['GET', 'DELETE'])
})

test('前台显式登记后冷表单定时请求新快照，实际采样时刻及隐私开关生效', async t => {
  const h = harness(t)
  const form = h.createCard('main')
  const plugin = h.createCard('plugin', 'MoviePilotPluginWidget')
  form.onUpdateForm('main')
  assert.equal(h.state.requests.length, 0)
  await h.api.setEnabled(h.context, true, h.client)
  assert.equal(await h.api.status(h.context, base, h.state.account), 'enabled')
  assert.match(fs.readFileSync(h.activeFile, 'utf8'), /^huks1:opaque:/)
  assert.equal(fs.readFileSync(h.activeFile, 'utf8').includes(bearer), false)
  assert.equal(h.state.requests.length, 1)
  plugin.onUpdateForm('plugin')
  assert.equal(h.state.requests.length, 1)
  form.onUpdateForm('main')
  await setImmediate()
  let payload = h.state.updates.at(-1).payload
  assert.equal(payload.snapshotState, 'ready')
  assert.equal(payload.updatedAt, String((h.state.now / 1000 - 11) * 1000))
  assert.equal(JSON.parse(payload.itemsJson)[0].title, 'Private media')
  assert.equal(h.state.reads, 1)
  assert.equal(h.state.registrations.length, 1)

  form.onFormEvent('main', '{"action":"togglePrivacy"}')
  assert.equal(h.state.updates.at(-1).payload.itemsJson, '[]')
  await setImmediate()
  payload = h.state.updates.at(-1).payload
  assert.deepEqual(JSON.parse(payload.itemsJson), [{ id: 'item-0', title: '项目 1', subtitle: '', progress: 0.25 }])
  assert.equal(h.state.requests.length, 3)
  assert.equal(h.state.closes, 3)
})

test('两张卡片并发共享采样，停用先撤销本机读取资格并丢弃迟到结果', async t => {
  const h = harness(t)
  const form = h.createCard('a')
  form.onAddForm({ parameters: { 'ohos.extra.param.key.form_identity': 'b' } })
  await h.api.setEnabled(h.context, true, h.client)
  const wait = deferred()
  h.state.network = () => wait.promise
  form.onUpdateForm('a')
  form.onUpdateForm('b')
  await setImmediate()
  assert.equal(h.state.requests.length, 2)
  await h.api.disable(h.context)
  assert.equal(h.api.hasGrant(h.context), false)
  assert.equal(h.state.requests.at(-1).method, 'DELETE')
  wait.resolve({ status: 200, payload: h.snapshot() })
  await setImmediate()
  assert.ok(h.state.updates.every(update => !update.payload.itemsJson.includes('Private media')))
  assert.equal(await h.createBackground().refresh(h.context, 'overview'), null)
})

test('后端拒权、响应错账号、重定向和超限均不给小组件私有内容', async t => {
  const h = harness(t)
  const cold = h.createBackground()
  await h.api.setEnabled(h.context, true, h.client)
  const original = await cold.refresh(h.context, 'overview')
  assert.equal(original.state, 'ready')
  for (const reply of [
    { status: 302, url: 'https://outside.example.test/' },
    { status: 200, payload: h.snapshot({ owner: '2'.repeat(32) }) },
    { status: 200, payload: h.snapshot({ padding: 'a'.repeat(33 * 1024) }) },
    { status: 200, payload: h.snapshot({ availableContents: ['downloads'] }) },
  ]) {
    h.state.network = async () => reply
    const update = await cold.refresh(h.context, 'overview')
    assert.equal(update.section, null)
    assert.equal(update.generatedAt, 0)
  }
  h.state.network = async () => ({ status: 403 })
  const rejected = await cold.refresh(h.context, 'overview')
  assert.equal(rejected.state, 'expired')
  assert.equal(rejected.section, null)
  assert.equal(cold.mayPublish(h.context, original), false)
  assert.equal(await h.api.status(h.context, base, h.state.account), 'expired')
  const count = h.state.requests.length
  assert.equal((await h.createBackground().refresh(h.context, 'overview')).state, 'expired')
  assert.equal(h.state.requests.length, count)
})

test('网络失败保留已有采样时刻，只显示尚在有效期内的快照', async t => {
  const h = harness(t)
  await h.api.setEnabled(h.context, true, h.client)
  const previous = await h.createBackground().refresh(h.context, 'overview')
  h.state.now += 30_000
  h.state.network = async () => ({ status: 503 })
  const cold = h.createBackground()
  const stale = await cold.refresh(h.context, 'overview')
  assert.equal(stale.state, 'stale')
  assert.equal(stale.generatedAt, previous.generatedAt)
  h.state.now += ttl
  const expired = await cold.refresh(h.context, 'overview')
  assert.equal(expired.state, 'stale_expired')
  assert.equal(expired.section, null)
  assert.equal(cold.mayPublish(h.context, previous), false)
})

test('切换实例后的迟到登记会撤销，HUKS 不可用时也不会保存明文', async t => {
  const h = harness(t)
  const original = h.client.postJson
  h.client.postJson = async (...args) => {
    const result = await original(...args)
    h.state.generation++
    h.state.account = 'server|bob'
    return result
  }
  await assert.rejects(h.api.setEnabled(h.context, true, h.client), /重新启用/)
  assert.equal(h.api.hasGrant(h.context), false)
  assert.equal(h.state.requests.at(-1).method, 'DELETE')
  h.client.postJson = original
  h.state.failHuks = true
  await assert.rejects(h.api.setEnabled(h.context, true, h.client), /HUKS unavailable/)
  assert.equal(fs.existsSync(h.activeFile), false)
  assert.equal(h.state.requests.at(-1).method, 'DELETE')
})

test('专用凭据无法通过网关时不开启后台刷新', async t => {
  const h = harness(t)
  h.state.network = async () => ({ status: 302, url: 'https://gateway.example.test/login' })
  await assert.rejects(h.api.setEnabled(h.context, true, h.client), /后台刷新暂不可用/)
  assert.equal(h.api.hasGrant(h.context), false)
  assert.deepEqual(h.state.requests.map(request => request.method), ['GET', 'DELETE'])
  assert.equal(await h.api.status(h.context, base, h.state.account), 'off')
})
