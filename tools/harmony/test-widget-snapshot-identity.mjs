/** 执行真实 FormAbility 卡片投影，回归登出、错账号、过期与刷新失败状态。 */
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdk = process.env.DEVECO_SDK_HOME || '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk'
const ts = require(path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'))
const widgetSession = {
  NativeWidgetBackground: { hasGrant: () => false, async disable() {} },
  NativeWidgetReadGuard: { allows: () => true, status: () => 'allowed', revoke() {}, activate() {} },
  nativeWidgetSampleTime: () => '',
  nativeWidgetSessionEnvelope: (scope, generation) => ({ scope, generation, state: 'ready', generatedAt: Date.now(), expiresAt: Date.now() + 1800000 }),
  nativeWidgetScopeForIdentity: async (url, user) => 'wscope-' + createHash('sha256').update(url.trim().replace(/\/+$/, '') + '|' + user.trim()).digest('hex'),
}
const source = fs.readFileSync(path.join(root, 'harmony/entry/src/main/ets/widget/MoviePilotFormAbility.ets'), 'utf8')

/** 编译并运行生产 FormAbility，仅以内存 Preferences 和系统 Form API 替代平台边界。 */
function harness(initial = {}) {
  const values = new Map(Object.entries(initial))
  const pref = {
    getSync(key, fallback) { return values.get(key) ?? fallback },
    putSync(key, value) { values.set(key, value) },
    async flush() {},
  }
  const forms = []
  const compiled = ts.transpileModule(source, { compilerOptions: {
    target: ts.ScriptTarget.ES2020,
    module: ts.ModuleKind.CommonJS,
    experimentalDecorators: true,
  }, reportDiagnostics: true })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, JSON, Date, Math, Object, Array, String, Number,
    require(name) {
      if (name === '@kit.FormKit') return {
        FormExtensionAbility: class {},
        formBindingData: { createFormBindingData: value => value },
        formProvider: { updateForm: async (id, payload) => { forms.push({ id, payload }) } },
      }
      if (name === '@kit.ArkData') return { preferences: { getPreferencesSync: () => pref } }
      if (name === '@kit.AbilityKit') return {}
      if (name === '@moviepilot/core_rust_bridge') return widgetSession
      throw new Error(`unexpected import ${name}`)
    },
  })
  const ability = new exports.default()
  ability.context = {}
  return { ability, values, forms }
}

/** 使用真实卡片创建回调读取其绑定投影，不直接调用内部 helper。 */
function addForm(ability, formId, formName, extra = {}) {
  return ability.onAddForm({ parameters: {
    'ohos.extra.param.key.form_identity': formId,
    'ohos.extra.param.key.form_name': formName,
    'ohos.extra.param.key.form_dimension': '2*4',
    ...extra,
  } })
}

const now = Date.now()

test('注销后旧版全局快照对主体、播放与插件卡片均不可见，并给出登录提示', () => {
  const legacy = { server: 'Account-A', movies: 91, items: [{ title: 'Private A' }], active: true, title: 'Private Audio' }
  const h = harness({
    mp_widget_snapshot_v1: JSON.stringify(legacy),
    mp_now_playing_widget_v1: JSON.stringify(legacy),
    mp_plugin_widgets_snapshots_v1: JSON.stringify([legacy]),
  })
  const main = addForm(h.ability, '1', 'MoviePilotWidget')
  const playback = addForm(h.ability, '2', 'MoviePilotNowPlayingWidget')
  const plugin = addForm(h.ability, '3', 'MoviePilotPluginWidget')
  assert.equal(main.statusText, '登录后显示私有数据')
  assert.equal(main.movies, 0)
  assert.equal(main.server, 'MoviePilot')
  assert.equal(playback.statusText, '登录后显示私有数据')
  assert.equal(playback.active, false)
  assert.equal(playback.title, '')
  assert.equal(plugin.statusText, '登录后显示私有数据')
  assert.equal(plugin.hasWidget, false)
  assert.equal(plugin.totalWidgets, 0)
})

test('账号作用域不一致或已过期时拒绝私有条目', () => {
  const snap = { scope: 'scope-A', state: 'ready', generatedAt: now, expiresAt: now + 60000, server: 'A', movies: 12 }
  const expired = { ...snap, expiresAt: now - 1 }
  const h = harness({
    mp_active_widget_scope_v1: 'scope-B',
    mp_widget_snapshot_v1: JSON.stringify(snap),
    mp_now_playing_widget_v1: JSON.stringify(snap),
    mp_plugin_widgets_snapshots_v1: JSON.stringify({ ...snap, entries: [{ title: 'Private A' }] }),
  })
  const main = addForm(h.ability, '1', 'MoviePilotWidget')
  assert.equal(main.statusText, '暂时无法读取当前账号的小组件数据，请打开应用刷新')
  assert.equal(main.movies, 0)
  h.values.set('mp_active_widget_scope_v1', 'scope-A')
  h.values.set('mp_widget_snapshot_v1', JSON.stringify(expired))
  const expiredMain = addForm(h.ability, '4', 'MoviePilotWidget')
  assert.equal(expiredMain.statusText, '数据已过期，请打开应用刷新')
  assert.equal(expiredMain.movies, 0)
})

test('同账号网络刷新失败保留未过期内容并明确标记 stale', () => {
  const h = harness({
    mp_active_widget_scope_v1: 'scope-A',
    mp_widget_snapshot_v1: JSON.stringify({ scope: 'scope-A', state: 'stale', generatedAt: now,
      expiresAt: now + 60000, server: 'A', movies: 12, tvs: 5, speed: '2 MB/s' }),
  })
  const payload = addForm(h.ability, '1', 'MoviePilotWidget')
  assert.equal(payload.statusText, '刷新失败，显示上次有效数据')
  assert.equal(payload.movies, 12)
  assert.equal(payload.server, 'A')
})

test('已有布局偏好保留，登出态不影响主体视图和插件卡片选择', () => {
  const bindings = {
    '1': { formName: 'MoviePilotWidget', dimension: '4*4', content: 'subscriptions', showMediaNames: false,
      pluginIndex: 0, pluginKey: '' },
    '2': { formName: 'MoviePilotPluginWidget', dimension: '2*4', content: 'overview', showMediaNames: true,
      pluginIndex: 3, pluginKey: 'selected-widget' },
  }
  const h = harness({ mp_active_form_bindings_v1: JSON.stringify(bindings) })
  const main = addForm(h.ability, '1', 'MoviePilotWidget')
  const plugin = addForm(h.ability, '2', 'MoviePilotPluginWidget')
  assert.equal(main.content, 'subscriptions')
  assert.equal(main.showMediaNames, false)
  assert.equal(plugin.statusText, '登录后显示私有数据')
  const saved = JSON.parse(h.values.get('mp_active_form_bindings_v1'))
  assert.equal(saved['1'].content, 'subscriptions')
  assert.equal(saved['1'].showMediaNames, false)
  assert.equal(saved['2'].pluginIndex, 3)
  assert.equal(saved['2'].pluginKey, 'selected-widget')
})

test('后台刷新 Form 投影再次执行作用域过滤，不会短暂泄露旧账号快照', async () => {
  const values = new Map([
    ['mp_active_widget_scope_v1', 'scope-B'],
    ['mp_active_form_bindings_v1', JSON.stringify({
      '1': { formName: 'MoviePilotWidget', dimension: '2*4', content: 'overview',
        showMediaNames: true, pluginIndex: 0, pluginKey: '' },
    })],
    ['mp_widget_snapshot_v1', JSON.stringify({ scope: 'scope-A', state: 'ready', generatedAt: now,
      expiresAt: now + 60000, server: 'Old account', movies: 45 })],
    ['mp_now_playing_widget_v1', JSON.stringify({ scope: 'scope-A', state: 'ready', generatedAt: now,
      expiresAt: now + 60000, active: true, title: 'Old audio' })],
    ['mp_plugin_widgets_snapshots_v1', JSON.stringify({ scope: 'scope-A', state: 'ready', generatedAt: now,
      expiresAt: now + 60000, entries: [{ pluginId: 'old' }] })],
    ['mp_plugin_runtime_widgets_v1', JSON.stringify({ 'old::widget': { pluginId: 'old' } })],
  ])
  const pref = {
    getSync(key, fallback) { return values.get(key) ?? fallback },
    putSync(key, value) { values.set(key, value) },
    deleteSync(key) { values.delete(key) },
    async get(key, fallback) { return values.get(key) ?? fallback },
    async put(key, value) { values.set(key, value) },
    async delete(key) { values.delete(key) },
    async flush() {},
  }
  const updates = []
  const serviceSource = fs.readFileSync(path.join(root,
    'harmony/entry/src/main/ets/widget/HarmonyWidgetSyncService.ets'), 'utf8')
  const compiled = ts.transpileModule(serviceSource, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
  }, reportDiagnostics: true })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  const cryptoFramework = { createMd: () => {
    let input = new Uint8Array()
    return {
      async update(blob) { input = blob.data },
      async digest() {
        return { data: Uint8Array.from(createHash('sha256').update(input).digest()) }
      },
    }
  } }
  vm.runInNewContext(compiled.outputText, { exports, Uint8Array, Date, Math, Object, Array, String, Number, Set,
    require(name) {
      if (name === '@kit.AbilityKit') return {}
      if (name === '@kit.ArkData') return { preferences: { getPreferences: async () => pref, getPreferencesSync: () => pref } }
      if (name === '@kit.FormKit') return {
        formBindingData: { createFormBindingData: value => value },
        formProvider: { updateForm: async (id, value) => { updates.push({ id, value }) } },
      }
      if (name === '@kit.CryptoArchitectureKit') return { cryptoFramework }
      if (name === '@kit.ArkTS') return { util: { TextEncoder: class {
        encodeInto(text) { return new TextEncoder().encode(text) }
      } } }
      if (name === '@moviepilot/core_rust_bridge') return {
        ...widgetSession,
        NativeHuksStore: { shared: () => ({ clearWidgetSnapshot: async () => {} }) },
        MoviePilotRepository: { shared: () => ({ nativePasskeySession: () => 1 }) },
      }
      throw new Error(`unexpected import ${name}`)
    },
  })
  const service = exports.HarmonyWidgetSyncService.shared()
  await service.refreshAllActiveForms({})
  assert.equal(updates.length, 1)
  assert.equal(updates[0].value.statusText, '暂时无法读取当前账号的小组件数据，请打开应用刷新')
  assert.equal(updates[0].value.movies, 0)
  assert.equal(updates[0].value.server, 'MoviePilot')
  await service.clearWidgetPrivateSnapshots({})
  for (const key of ['mp_active_widget_scope_v1', 'mp_widget_snapshot_v1', 'mp_now_playing_widget_v1',
    'mp_plugin_widgets_snapshots_v1', 'mp_plugin_runtime_widgets_v1']) {
    assert.equal(values.has(key), false, `${key} is removed on logout`)
  }
  assert.equal(values.has('mp_active_form_bindings_v1'), true, 'layout preferences survive logout')
  assert.equal(updates.at(-1).value.statusText, '登录后显示私有数据')
})

test('播控事件只修改同作用域未过期 envelope，保持原期限不续命', () => {
  const valid = { scope: 'scope-A', state: 'stale', generatedAt: now - 1000,
    expiresAt: now + 60000, active: true, title: 'Current', isPlaying: false }
  const h = harness({ mp_active_widget_scope_v1: 'scope-A', mp_now_playing_widget_v1: JSON.stringify(valid) })
  addForm(h.ability, 'np', 'MoviePilotNowPlayingWidget')
  h.ability.onFormEvent('np', JSON.stringify({ action: 'togglePlayPause' }))
  const changed = JSON.parse(h.values.get('mp_now_playing_widget_v1'))
  assert.equal(changed.isPlaying, true)
  assert.equal(changed.scope, 'scope-A')
  assert.equal(changed.state, 'stale')
  assert.equal(changed.expiresAt, valid.expiresAt)

  const old = { ...valid, expiresAt: now - 1 }
  const denied = harness({ mp_active_widget_scope_v1: 'scope-A', mp_now_playing_widget_v1: JSON.stringify(old) })
  addForm(denied.ability, 'np', 'MoviePilotNowPlayingWidget')
  denied.ability.onFormEvent('np', JSON.stringify({ action: 'togglePlayPause' }))
  assert.deepEqual(JSON.parse(denied.values.get('mp_now_playing_widget_v1')), old)
})

test('卡片作用域使用 SHA-256，并按规范地址与账号身份隔离', async () => {
  const source = fs.readFileSync(path.join(root,
    'harmony/commons/core_rust_bridge/src/main/ets/api/NativeWidgetSession.ets'), 'utf8')
  const compiled = ts.transpileModule(source, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
  }, reportDiagnostics: true })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  const cryptoFramework = { createMd: () => {
    let input = new Uint8Array()
    return {
      async update(blob) { input = blob.data },
      async digest() { return { data: Uint8Array.from(createHash('sha256').update(input).digest()) } },
    }
  } }
  vm.runInNewContext(compiled.outputText, { exports, Uint8Array, Date, Math, Object, Array, String, Number, Set,
    require(name) {
      if (name === '@kit.AbilityKit') return {}
      if (name === '@kit.ArkData') return { preferences: {} }
      if (name === '@kit.CoreFileKit') return { fileIo: {} }
      if (name === '@kit.FormKit') return {}
      if (name === '@kit.CryptoArchitectureKit') return { cryptoFramework }
      if (name === '@kit.ArkTS') return { util: { TextEncoder: class {
        encodeInto(text) { return new TextEncoder().encode(text) }
      } } }
      if (name === '@moviepilot/core_rust_bridge') return {}
      throw new Error(`unexpected import ${name}`)
    },
  })
  const scopeA = await exports.nativeWidgetScopeForIdentity('https://example.test/mp/', 'member')
  const normalizedA = await exports.nativeWidgetScopeForIdentity('https://example.test/mp', 'member')
  const otherAccount = await exports.nativeWidgetScopeForIdentity('https://example.test/mp', 'Member')
  assert.match(scopeA, /^wscope-[a-f0-9]{64}$/)
  assert.equal(scopeA, normalizedA)
  assert.notEqual(scopeA, otherAccount)
})
