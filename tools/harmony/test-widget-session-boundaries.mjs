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
const notificationPath = 'harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNotificationService.ets'
const pickerPath = 'harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginPickerService.ets'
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

/** 从共享黄金序列中读取 Harmony 通知场景。 */
function notifyFixture(id) {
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
function environment({ now = null, token = 'A-token', notificationEnabled = true,
  permissionGranted = true, notificationPublishFails = false, reminderSupported = true } = {}) {
  const disk = new Map()
  const values = new Map()
  const persisted = new Map()
  const ctx = { filesDir: '/widget-test', abilityInfo: { bundleName: 'org.moviepilot.app', name: 'EntryAbility' } }
  const updates = []
  const responses = []
  const clipboardWrites = []
  const notificationState = { enabled: notificationEnabled, permissionGranted, publishFails: notificationPublishFails,
    permissionChecks: 0, permissionRequests: 0, requests: [], permissionErrorCode: 0, publishErrorCode: 0,
    reminders: [], reminderRequests: [], reminderAttempts: [], immediateAttempts: [], cancelledReminders: [],
    cancelAttempts: [], reminderErrorCode: 0, cancelErrorCode: 0, listErrorCode: 0, nextReminderId: 1,
    reminderPublishGate: null, operations: [], displayedNotifications: new Map() }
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
    /** 区分写入内存和真正落盘，记录系统副作用之前的耐久提交顺序。 */
    async flush() {
      notificationState.operations.push('flush')
      if (failures.flush) throw new Error('flush failed')
      persisted.clear()
      for (const [k,v] of values) persisted.set(k,v)
    },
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
    '@kit.AbilityKit': { bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 },
      getBundleInfoForSelfSync: () => ({ versionName: 'test-version' }) } }, '@kit.CoreFileKit': { fileIo },
    '@kit.ArkData': { preferences: preferencesApi },
    '@kit.FormKit': { FormExtensionAbility: class {}, formBindingData: { createFormBindingData: v => v },
      formProvider },
    '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.BasicServicesKit': { deviceInfo: { osFullName: 'HarmonyOS test', sdkApiVersion: 12, marketName: 'Test device' } },
    '@kit.NetworkKit': { connection: { NetBearType: { BEARER_WIFI: 1 },
      getDefaultNetSync: () => ({ netId: 1 }), getNetCapabilitiesSync: () => ({ bearerTypes: [1] }) } },
    '@kit.NotificationKit': { notificationManager: { ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 0 } } },
    '@kit.BackgroundTasksKit': { reminderAgentManager: {
      ReminderType: { REMINDER_TYPE_TIMER: 0 },
      /** 返回系统托管的有效提醒，支持权限撤销故障。 */
      async getAllValidReminders() {
        notificationState.operations.push('list')
        if (notificationState.listErrorCode) {
          throw Object.assign(new Error('reminder enumeration failed'), { code: notificationState.listErrorCode })
        }
        return notificationState.reminders.slice()
      },
      /** 模拟枚举后刚好到期的提醒和其它取消失败，保留实际尝试记录。 */
      async cancelReminder(reminderId) {
        notificationState.operations.push(`cancel:${reminderId}`)
        notificationState.cancelAttempts.push(reminderId)
        if (notificationState.cancelErrorCode) {
          if (notificationState.cancelErrorCode === 1700003) {
            notificationState.reminders = notificationState.reminders.filter(item => item.reminderId !== reminderId)
          }
          throw Object.assign(new Error('reminder cancellation failed'), { code: notificationState.cancelErrorCode })
        }
        notificationState.cancelledReminders.push(reminderId)
        notificationState.reminders = notificationState.reminders.filter(item => item.reminderId !== reminderId)
      },
      /** 只替代系统提交边界，可挂起接纳过程，服务和桥接 handler 仍运行真实实现。 */
      async publishReminder(reminderReq) {
        notificationState.operations.push(`reminder:${reminderReq.notificationId}`)
        notificationState.reminderAttempts.push(reminderReq)
        if (notificationState.reminderPublishGate) { await notificationState.reminderPublishGate }
        if (notificationState.reminderErrorCode) {
          throw Object.assign(new Error('reminder submission failed'), { code: notificationState.reminderErrorCode })
        }
        const reminderId = notificationState.nextReminderId++
        notificationState.reminderRequests.push(reminderReq)
        // SDK 以 notificationId 替换旧提醒，只有成功接纳才移除旧安排。
        notificationState.reminders = notificationState.reminders.filter(item =>
          item.reminderReq.notificationId !== reminderReq.notificationId)
        notificationState.reminders.push({ reminderId, reminderReq })
        return reminderId
      },
    } },
    '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s) } },
      generateRandomUUID: () => 'test-notification-uuid',
      Base64Helper: class { decodeSync(value) { return Uint8Array.from(Buffer.from(value, 'base64')) } },
      TextDecoder: { create: () => ({ decodeToString: bytes => new TextDecoder().decode(bytes) }) } } },
    '@moviepilot/media_player': {},
    '@moviepilot/design_system': { HarmonyAppearanceStore: { KEY_IS_DARK: 'isDark' } },
    './HarmonyPluginCapsule': { HarmonyPluginCapsuleManager: { shared: () => ({}) } },
  }
  /** 每次加载使用独立 JS 全局，模拟 FormExtensionAbility 新进程。 */
  function load(relative, imports = {}) {
    const output = ts.transpileModule(fs.readFileSync(path.join(root, relative), 'utf8'), { compilerOptions: {
      target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
    }, reportDiagnostics: true })
    assert.equal(output.diagnostics?.length ?? 0, 0)
    const exports = {}
    vm.runInNewContext(output.outputText, { exports, JSON, Date: Clock, Math, Object, Array, String, Number, Set, Map, Uint8Array,
      canIUse: capability => capability === 'SystemCapability.Notification.ReminderAgent' ? reminderSupported : true,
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
  const background = { hasGrant: () => false, async disable() {} }
  const core = { ...session, MoviePilotRepository: { shared: () => repo, isResourceSearchEnabled: () => true }, NativeHuksStore: { shared: () => huks },
    NativeWidgetBackground: background,
    formatByteSize: String, formatSpeed: String }
  const loadForm = () => {
    const freshSession = load(sessionPath)
    const bridge = { ...freshSession, NativeWidgetBackground: background }
    const ability = new (load(formPath, { '@moviepilot/core_rust_bridge': bridge }).default)()
    ability.context = ctx
    return ability
  }
  const service = load(syncPath, { '@moviepilot/core_rust_bridge': core }).HarmonyWidgetSyncService.shared()
  commonImports['./HarmonyPluginDeviceUiGate'] = load('harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginDeviceUiGate.ets')
  commonImports['./HarmonyPluginScanService'] = load('harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginScanService.ets')
  const notifications = load(notificationPath)
  const Bridge = load(bridgePath, { '@moviepilot/core_rust_bridge': core,
    './HarmonyPluginPickerService': load(pickerPath),
    './HarmonyPluginNotificationService': notifications }).HarmonyPluginNativeCapabilities
  /** 创建真实桥；重载时使用全新服务类和静态队列，系统提醒及已落盘身份保持不变。 */
  function createNotificationBridge({ reloadService = false } = {}) {
    const NotificationBridge = reloadService ? load(bridgePath, { '@moviepilot/core_rust_bridge': core,
      './HarmonyPluginPickerService': load(pickerPath),
      './HarmonyPluginNotificationService': load(notificationPath) }).HarmonyPluginNativeCapabilities : Bridge
    const result = new NotificationBridge(() => ctx, () => repo.baseUrl, () => repo.token, (...args) => responses.push(args), () => {}, () => {}, (text) => {
      if (failClipboardWrite) { throw new Error('clipboard unavailable') }
      clipboardWrites.push(text)
    }, async () => {
      notificationState.permissionChecks++
      return notificationState.enabled
    },
    async () => {
      notificationState.permissionRequests++
      if (notificationState.permissionErrorCode) { throw Object.assign(new Error('permission request failed'), { code: notificationState.permissionErrorCode }) }
      notificationState.enabled = notificationState.permissionGranted
    }, async (request) => {
      notificationState.operations.push(`immediate:${request.id}`)
      notificationState.immediateAttempts.push(request)
      if (notificationState.publishErrorCode) { throw Object.assign(new Error('notification publish denied'), { code: notificationState.publishErrorCode }) }
      if (notificationState.publishFails) { throw new Error('publish failed') }
      notificationState.requests.push(request)
      notificationState.displayedNotifications.set(request.id, request)
    })
    result.activePluginId = 'plugin'
    result.activePluginName = 'Plugin'
    return result
  }
  const bridge = createNotificationBridge()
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
  return { disk, values, persisted, ctx, updates, responses, clipboardWrites, notificationState, failures, repo, pref, load, session, core,
    setClipboardFailure(value) { failClipboardWrite = value },
    loadForm, service, bridge, createNotificationBridge, activate, add, huks, preferencesApi, formProvider }
}

/** 经真实桥分发并等待一次异步队列清空，按请求标识提取回执，避免读取其它请求结果。 */
async function submitNotification(h, requestId, params, bridge = h.bridge) {
  assert.equal(bridge.handle('device.notify', requestId, params), true)
  await new Promise(resolve => setImmediate(resolve))
  const response = h.responses.find(item => item[0] === requestId)
  assert.ok(response, `missing notification response: ${requestId}`)
  return response
}

test('缺少提醒代理时正延迟明确拒绝且无权限存储和系统代理副作用', async () => {
  const h = environment({ reminderSupported: false, notificationEnabled: false })
  const response = await submitNotification(h, 'syscap-delayed-unavailable', { title: '系统无代理', id: 'same-id', delaySec: 12 })

  assert.equal(response[1], false)
  assert.equal(response[3], 'UNSUPPORTED_PARAMETER')
  assert.equal(response[4], 400)
  assert.equal(h.notificationState.permissionChecks, 0)
  assert.equal(h.notificationState.permissionRequests, 0)
  assert.deepEqual(h.notificationState.operations, [])
  assert.equal(h.persisted.has('identities'), false)
  assert.deepEqual(h.notificationState.reminderAttempts, [])
  assert.deepEqual(h.notificationState.immediateAttempts, [])
})

test('缺少提醒代理时重复立即通知仍成功且不枚举或取消系统提醒', async () => {
  const h = environment({ reminderSupported: false })
  // 若实现误触碰系统提醒代理，实际 unavailable 错误必须暴露，不能由空列表掩盖。
  h.notificationState.listErrorCode = 801
  const first = await submitNotification(h, 'syscap-immediate-first', { title: '首次立即通知', id: 'same-id', delaySec: 0 })
  const repeated = await submitNotification(h, 'syscap-immediate-repeat', { title: '重复立即通知', id: 'same-id' })

  assert.equal(first[1], true)
  assert.equal(repeated[1], true)
  assert.deepEqual(h.notificationState.operations, ['flush', 'immediate:1000000', 'flush', 'immediate:1000000'])
  assert.deepEqual(h.notificationState.requests.map(request => request.id), [1000000, 1000000])
  assert.equal(h.notificationState.displayedNotifications.get(1000000).content.normal.title, '重复立即通知')
  assert.deepEqual(h.notificationState.reminderAttempts, [])
  assert.deepEqual(h.notificationState.cancelAttempts, [])
})

test('实际能力报告按提醒代理 syscap 准确声明延迟且保留立即通知能力', () => {
  for (const supported of [false, true]) {
    const h = environment({ reminderSupported: supported })
    assert.equal(h.bridge.handle('device.capabilities', `syscap-capabilities-${supported}`, {}), true)
    const response = h.responses.at(-1)
    assert.equal(response[1], true)
    const report = JSON.parse(response[2])
    assert.equal(report.platform, 'harmony')
    assert.equal(report.appVersion, 'test-version')
    assert.equal(report.networkType, 'wifi')
    assert.ok(report.capabilities.includes('device.notify'))
    const feature = report.features['device.notify']
    assert.equal(feature.support, 'partial')
    assert.deepEqual(feature.parameters, { title: 'supported', body: 'supported', id: 'supported', delaySec: supported ? 'supported' : 'unsupported' })
    if (supported) {
      assert.ok(feature.limitations.includes('POSITIVE_DELAY_REQUIRES_SAFE_INTEGER_SECONDS'))
      assert.ok(feature.limitations.includes('SYSTEM_REMINDER_QUOTA'))
      assert.equal(feature.limitations.includes('SYSTEM_REMINDER_UNAVAILABLE'), false)
    } else {
      assert.ok(feature.limitations.includes('SYSTEM_REMINDER_UNAVAILABLE'))
    }
    assert.equal(h.notificationState.permissionChecks, 0)
    assert.equal(h.notificationState.permissionRequests, 0)
    assert.deepEqual(h.notificationState.operations, [])
  }
})

for (const legacyId of [1, 999999]) {
  test(`升级通知服务不覆盖旧哈希区间系统通知 ${legacyId}`, async () => {
    const h = environment()
    const legacyRequest = { id: legacyId, content: { normal: { title: '升级前仍可见通知' } } }
    h.notificationState.displayedNotifications.set(legacyId, legacyRequest)
    const response = await submitNotification(h, `upgrade-legacy-${legacyId}`, { title: '新插件通知', id: 'new-public-id' })

    assert.equal(response[1], true)
    assert.deepEqual(h.notificationState.displayedNotifications.get(legacyId), legacyRequest)
    assert.ok(h.notificationState.requests[0].id >= 1000000, '新身份必须避开已发布旧版的 0..999999 哈希区间')
    assert.equal(h.notificationState.displayedNotifications.size, 2)
  })
}

test('升级通知服务拒绝低区间 registry 身份且无系统副作用', async () => {
  for (const notificationId of [1, 999999]) {
    for (const delaySec of [0, 12]) {
      const h = environment()
      const registry = JSON.stringify([{ key: '6:pluginsame-id', notificationId }])
      h.values.set('identities', registry)
      h.persisted.set('identities', registry)
      const response = await submitNotification(h, `upgrade-invalid-${notificationId}-${delaySec}`, {
        title: '低区间损坏身份', id: 'same-id', delaySec,
      })

      assert.equal(response[1], false)
      assert.equal(response[3], 'NOTIFY_FAILED')
      assert.equal(response[4], 500)
      assert.deepEqual(h.notificationState.operations, [])
      assert.equal(h.notificationState.requests.length, 0)
      assert.equal(h.notificationState.reminderRequests.length, 0)
      assert.equal(h.persisted.get('identities'), registry)
    }
  }
})

test('定时替换提交失败仍保留旧提醒且不提前取消', async () => {
  const h = environment()
  await submitNotification(h, 'timer-replace-failure-old', { title: '原有效提醒', id: 'same-id', delaySec: 12 })
  h.notificationState.reminderErrorCode = 1700002
  h.notificationState.operations.length = 0
  const response = await submitNotification(h, 'timer-replace-failure-new', { title: '系统拒绝替换', id: 'same-id', delaySec: 2 })

  assert.equal(response[1], false)
  assert.equal(response[3], 'NOTIFY_LIMIT_REACHED')
  assert.equal(h.notificationState.reminders.length, 1)
  assert.equal(h.notificationState.reminders[0].reminderReq.title, '原有效提醒')
  assert.deepEqual(h.notificationState.cancelAttempts, [])
})

test('真实 device.notify handler 拒绝非整数秒延迟且无系统副作用', () => {
  const sequence = notifyFixture('device-notify-harmony-fractional-delay-rejected')
  const action = sequence.actions[0]
  const h = environment()
  assert.equal(h.bridge.handle(action.request.method, sequence.id, action.request.params), true)
  const response = h.responses.at(-1)
  assert.equal(response[1], false)
  assert.equal(response[3], sequence.expected.errors[0].code)
  assert.equal(action.driverOutcome.errorCode, response[3])
  assert.deepEqual(sequence.expected.results, [])
  assert.deepEqual(sequence.expected.effects, ['noSideEffect'])
  assert.deepEqual(h.notificationState.requests, [])
  assert.equal(h.notificationState.permissionRequests, 0)
})

test('真实 device.notify handler 要求合同规定的非空标题', () => {
  const h = environment()
  assert.equal(h.bridge.handle('device.notify', 'notify-missing-title', { body: '内容' }), true)
  assert.equal(h.responses.at(-1)[1], false)
  assert.equal(h.responses.at(-1)[3], 'INVALID_NOTIFICATION')
  assert.deepEqual(h.notificationState.requests, [])
  assert.equal(h.notificationState.permissionRequests, 0)
})

test('真实 device.notify handler 拒绝合同外参数且不触碰权限或系统通知', () => {
  const h = environment()
  assert.equal(h.bridge.handle('device.notify', 'notify-unknown', {
    requestId: 'notify-unknown', title: '合成通知', sound: true,
  }), true)
  assert.equal(h.responses.at(-1)[1], false)
  assert.equal(h.responses.at(-1)[3], 'UNSUPPORTED_PARAMETER')
  assert.equal(h.responses.at(-1)[5], '鸿蒙通知不支持参数 sound')
  assert.deepEqual(h.notificationState.requests, [])
  assert.equal(h.notificationState.permissionRequests, 0)
})

test('真实 device.notify handler 消费共享 Harmony 系统发布成功黄金序列', async () => {
  const sequence = notifyFixture('device-notify-harmony-system-scheduled')
  const action = sequence.actions[0]
  const h = environment()
  assert.equal(h.bridge.handle(action.request.method, sequence.id, action.request.params), true)
  await new Promise(resolve => setTimeout(resolve, 0))

  const response = h.responses.at(-1)
  const expected = sequence.expected.results[0]
  const driverOutcome = action.driverOutcome
  assert.equal(response[1], true)
  assert.equal(expected.method, action.request.method)
  assert.deepEqual(JSON.parse(response[2]), expected.result)
  assert.equal(driverOutcome.state, 'scheduled')
  assert.equal(driverOutcome.mechanism, expected.result.mechanism)
  assert.equal(driverOutcome.persistent, expected.result.persistent)
  assert.deepEqual(sequence.expected.errors, [])
  assert.deepEqual(sequence.expected.effects, ['notificationPublished'])
  assert.equal(h.notificationState.requests.length, 1)
  assert.equal(h.notificationState.requests[0].id, 1000000)
  assert.equal(h.persisted.get('identities'), '[{"key":"6:pluginfixture-notice","notificationId":1000000}]')
})

test('真实定时通知服务消费正整数秒黄金序列且系统接纳前不回成功', async () => {
  const sequence = notifyFixture('device-notify-harmony-timer-scheduled')
  const action = sequence.actions[0]
  const h = environment()
  const gate = deferred()
  h.notificationState.reminderPublishGate = gate.promise
  assert.equal(h.bridge.handle(action.request.method, sequence.id, action.request.params), true)
  await new Promise(resolve => setImmediate(resolve))

  assert.equal(h.responses.length, 0)
  assert.equal(h.notificationState.reminders.length, 0)
  assert.equal(h.notificationState.reminderAttempts.length, 1)
  assert.deepEqual(h.notificationState.operations, ['flush', 'reminder:1000000'])
  assert.equal(JSON.parse(h.persisted.get('identities'))[0].notificationId, 1000000)
  gate.resolve()
  await new Promise(resolve => setImmediate(resolve))

  assert.equal(h.responses.length, 1)
  assert.equal(h.responses[0][1], true)
  assert.deepEqual(JSON.parse(h.responses[0][2]), sequence.expected.results[0].result)
  assert.deepEqual(sequence.expected.effects, ['notificationScheduled'])
  assert.equal(action.driverOutcome.mechanism, 'system')
  assert.equal(action.driverOutcome.persistent, true)
  assert.equal(h.notificationState.requests.length, 0)
  assert.equal(h.notificationState.reminders.length, 1)
  assert.deepEqual(JSON.parse(JSON.stringify(h.notificationState.reminderRequests[0])), {
    reminderType: 0,
    triggerTimeInSeconds: action.request.params.delaySec,
    title: action.request.params.title,
    content: action.request.params.body,
    notificationId: 1000000,
    ringDuration: 0,
    wantAgent: { pkgName: 'org.moviepilot.app', abilityName: 'EntryAbility' },
  })
})

test('真实定时通知服务串行处理跨桥同插件同标识请求并由系统接纳后替换旧提醒', async () => {
  const h = environment()
  const secondBridge = h.createNotificationBridge()
  assert.equal(h.bridge.handle('device.notify', 'timer-first', {
    title: '首次提醒', id: 'same-id', delaySec: 12,
  }), true)
  assert.equal(secondBridge.handle('device.notify', 'timer-replacement', {
    title: '替换提醒', id: 'same-id', delaySec: 2,
  }), true)
  await new Promise(resolve => setImmediate(resolve))

  assert.equal(h.responses.length, 2)
  assert.ok(h.responses.every(response => response[1] === true), JSON.stringify(h.responses))
  assert.deepEqual(h.notificationState.reminderRequests.map(request => request.notificationId), [1000000, 1000000])
  assert.deepEqual(h.notificationState.cancelledReminders, [])
  assert.deepEqual(h.notificationState.operations, [
    'flush', 'reminder:1000000', 'flush', 'reminder:1000000',
  ])
  assert.equal(h.notificationState.reminders.length, 1)
  assert.equal(h.notificationState.reminders[0].reminderId, 2)
  assert.equal(h.notificationState.reminders[0].reminderReq.title, '替换提醒')
  assert.equal(h.notificationState.reminders[0].reminderReq.triggerTimeInSeconds, 2)
  assert.equal(JSON.parse(h.persisted.get('identities')).length, 1)
})

test('真实定时通知服务用立即通知替换同标识提醒后不保留旧定时任务', async () => {
  const h = environment()
  await submitNotification(h, 'timer-before-immediate', { title: '稍后提醒', id: 'same-id', delaySec: 12 })
  h.notificationState.operations.length = 0
  const response = await submitNotification(h, 'immediate-replacement', { title: '立即提醒', id: 'same-id', delaySec: 0 })

  assert.equal(response[1], true)
  assert.deepEqual(h.notificationState.operations, ['flush', 'list', 'immediate:1000000', 'cancel:1'])
  assert.deepEqual(h.notificationState.cancelledReminders, [1])
  assert.equal(h.notificationState.reminders.length, 0)
  assert.equal(h.notificationState.requests.length, 1)
  assert.equal(h.notificationState.requests[0].id, 1000000)
  assert.equal(h.notificationState.requests[0].content.normal.title, '立即提醒')
})

test('立即替换发布失败时保留旧系统提醒并且不提前取消', async (t) => {
  for (const systemCode of [0, 1600020]) {
    await t.test(systemCode === 0 ? '普通系统提交失败' : '发布时通知权限撤销', async () => {
      const h = environment()
      await submitNotification(h, 'timer-before-failed-immediate', { title: '原系统提醒', id: 'same-id', delaySec: 12 })
      const originalReminder = JSON.stringify(h.notificationState.reminders[0])
      h.notificationState.publishFails = systemCode === 0
      h.notificationState.publishErrorCode = systemCode
      h.notificationState.operations.length = 0
      const response = await submitNotification(h, 'failed-immediate-replacement', { title: '失败的立即通知', id: 'same-id', delaySec: 0 })

      assert.equal(response[1], false)
      assert.equal(response[3], systemCode === 0 ? 'NOTIFY_FAILED' : 'PERMISSION_DENIED')
      assert.equal(h.notificationState.immediateAttempts.length, 1)
      assert.equal(h.notificationState.requests.length, 0)
      assert.equal(h.notificationState.reminders.length, 1)
      assert.equal(JSON.stringify(h.notificationState.reminders[0]), originalReminder)
      assert.deepEqual(h.notificationState.cancelAttempts, [])
      assert.deepEqual(h.notificationState.operations, ['flush', 'list', 'immediate:1000000'])
    })
  }
})

test('真实定时通知服务替换同名标识时保留其它插件的系统提醒', async () => {
  const h = environment()
  h.bridge.activePluginId = 'plugin-A'
  await submitNotification(h, 'plugin-a-timer', { title: '甲提醒', id: 'same-id', delaySec: 12 })
  h.bridge.activePluginId = 'plugin-B'
  await submitNotification(h, 'plugin-b-timer', { title: '乙提醒', id: 'same-id', delaySec: 12 })
  h.bridge.activePluginId = 'plugin-A'
  const response = await submitNotification(h, 'plugin-a-replacement', { title: '甲替换提醒', id: 'same-id', delaySec: 3 })

  assert.equal(response[1], true)
  assert.deepEqual(h.notificationState.reminderRequests.map(request => request.notificationId), [1000000, 1000001, 1000000])
  assert.deepEqual(h.notificationState.cancelledReminders, [])
  assert.deepEqual(h.notificationState.reminders.map(reminder => reminder.reminderId), [2, 3])
  assert.equal(h.notificationState.reminders[0].reminderReq.title, '乙提醒')
  assert.equal(JSON.parse(h.persisted.get('identities')).length, 2)
})

test('真实定时通知服务重载后只从耐久身份复用数值标识并替换对应旧提醒', async () => {
  const h = environment()
  h.bridge.activePluginId = 'plugin-A'
  await submitNotification(h, 'reload-a', { title: '甲提醒', id: 'Aa', delaySec: 12 })
  h.bridge.activePluginId = 'plugin-B'
  await submitNotification(h, 'reload-b', { title: '乙提醒', id: 'BB', delaySec: 12 })

  // 清空进程内 Preferences 视图，再以已 flush 的值和全新模块恢复服务。
  h.values.clear()
  for (const [key, value] of h.persisted) h.values.set(key, value)
  const reloaded = h.createNotificationBridge({ reloadService: true })
  reloaded.activePluginId = 'plugin-B'
  const replacement = await submitNotification(h, 'reload-b-replacement', {
    title: '乙重载提醒', id: 'BB', delaySec: 3,
  }, reloaded)
  const next = await submitNotification(h, 'reload-new-id', { title: '新标识提醒', id: 'CC', delaySec: 4 }, reloaded)

  assert.equal(replacement[1], true)
  assert.equal(next[1], true)
  assert.deepEqual(h.notificationState.reminderRequests.map(request => request.notificationId), [1000000, 1000001, 1000001, 1000002])
  assert.deepEqual(h.notificationState.cancelledReminders, [])
  assert.deepEqual(h.notificationState.reminders.map(reminder => reminder.reminderId), [1, 3, 4])
  assert.equal(h.notificationState.reminders[0].reminderReq.title, '甲提醒')
  assert.deepEqual(JSON.parse(h.persisted.get('identities')), [
    { key: '8:plugin-AAa', notificationId: 1000000 },
    { key: '8:plugin-BBB', notificationId: 1000001 },
    { key: '8:plugin-BCC', notificationId: 1000002 },
  ])
})

test('真实通知服务身份 flush 反复失败时立即和定时请求都无系统副作用', async () => {
  for (const delaySec of [0, 12]) {
    const h = environment()
    h.failures.flush = true
    for (const suffix of ['first', 'retry']) {
      const response = await submitNotification(h, `flush-${delaySec}-${suffix}`, { title: '持久化失败', id: 'same-id', delaySec })
      assert.equal(response[1], false)
      assert.equal(response[3], 'NOTIFY_FAILED')
      assert.equal(response[4], 500)
    }
    assert.deepEqual(h.notificationState.operations, ['flush', 'flush'])
    assert.deepEqual(h.notificationState.reminderAttempts, [])
    assert.deepEqual(h.notificationState.immediateAttempts, [])
    assert.deepEqual(h.notificationState.cancelAttempts, [])
    assert.equal(h.persisted.has('identities'), false)

    h.failures.flush = false
    const recovered = await submitNotification(h, `flush-${delaySec}-recovered`, { title: '落盘恢复', id: 'same-id', delaySec })
    assert.equal(recovered[1], true)
    assert.equal(JSON.parse(h.persisted.get('identities'))[0].notificationId, 1000000)
    assert.equal(h.notificationState.reminderRequests.length + h.notificationState.requests.length, 1)
  }
})

test('真实通知服务替换前 flush 失败会保留旧系统提醒且不发布新请求', async () => {
  for (const delaySec of [0, 3]) {
    const h = environment()
    await submitNotification(h, `old-before-flush-${delaySec}`, { title: '原提醒', id: 'same-id', delaySec: 12 })
    h.failures.flush = true
    h.notificationState.operations.length = 0
    const response = await submitNotification(h, `replacement-flush-${delaySec}`, { title: '不应发布', id: 'same-id', delaySec })

    assert.equal(response[1], false)
    assert.equal(response[3], 'NOTIFY_FAILED')
    assert.deepEqual(h.notificationState.operations, ['flush'])
    assert.deepEqual(h.notificationState.cancelAttempts, [])
    assert.equal(h.notificationState.reminderAttempts.length, 1)
    assert.equal(h.notificationState.immediateAttempts.length, 0)
    assert.equal(h.notificationState.reminders.length, 1)
    assert.equal(h.notificationState.reminders[0].reminderReq.title, '原提醒')
  }
})

test('真实定时通知 handler 将系统权限及额度错误映射回调用方且失败不阻断队列', async () => {
  // 错误码来自当前 SDK reminderAgentManager.publishReminder 的公开契约。
  for (const [systemCode, bridgeCode, status] of [
    [201, 'PERMISSION_DENIED', 403],
    [1700001, 'PERMISSION_DENIED', 403],
    [1700002, 'NOTIFY_LIMIT_REACHED', 429],
  ]) {
    const h = environment()
    h.notificationState.reminderErrorCode = systemCode
    const response = await submitNotification(h, `timer-error-${systemCode}`, { title: '系统拒绝', id: 'same-id', delaySec: 12 })
    assert.equal(response[1], false)
    assert.equal(response[3], bridgeCode)
    assert.equal(response[4], status)
    assert.equal(h.notificationState.reminderAttempts.length, 1)
    assert.equal(h.notificationState.reminders.length, 0)
    assert.equal(h.notificationState.requests.length, 0)

    h.notificationState.reminderErrorCode = 0
    const recovered = await submitNotification(h, `timer-recovered-${systemCode}`, { title: '恢复提醒', id: 'same-id', delaySec: 1 })
    assert.equal(recovered[1], true)
    assert.equal(h.notificationState.reminders.length, 1)
    assert.equal(h.notificationState.reminders[0].reminderReq.notificationId, 1000000)
  }
})

test('真实定时通知 handler 未获授权时不分配身份或调用提醒代理', async () => {
  const h = environment({ notificationEnabled: false, permissionGranted: false })
  const response = await submitNotification(h, 'timer-permission-denied', { title: '需要授权', id: 'same-id', delaySec: 12 })
  assert.equal(response[1], false)
  assert.equal(response[3], 'PERMISSION_DENIED')
  assert.equal(response[4], 403)
  assert.equal(h.notificationState.permissionRequests, 1)
  assert.deepEqual(h.notificationState.operations, [])
  assert.deepEqual(h.notificationState.reminderAttempts, [])
  assert.equal(h.persisted.has('identities'), false)
})

test('真实定时通知服务取消遇到已过期 1700003 仍继续提交立即通知', async () => {
  const h = environment()
  await submitNotification(h, 'expires-before-cancel', { title: '刚好到期', id: 'same-id', delaySec: 12 })
  h.notificationState.cancelErrorCode = 1700003
  const response = await submitNotification(h, 'replace-expired', { title: '新通知', id: 'same-id', delaySec: 0 })

  assert.equal(response[1], true)
  assert.deepEqual(h.notificationState.cancelAttempts, [1])
  assert.deepEqual(h.notificationState.cancelledReminders, [])
  assert.deepEqual(h.notificationState.reminders, [])
  assert.equal(h.notificationState.requests.length, 1)
  assert.equal(h.notificationState.requests[0].content.normal.title, '新通知')
  assert.equal(h.notificationState.requests[0].id, 1000000)
})

test('立即通知已提交后取消旧提醒失败会如实返回错误并保留部分系统结果', async () => {
  const h = environment()
  await submitNotification(h, 'cancel-failure-original', { title: '仍然有效', id: 'same-id', delaySec: 12 })
  h.notificationState.cancelErrorCode = 1700004
  const response = await submitNotification(h, 'cancel-failure-new', { title: '已提交的立即通知', id: 'same-id', delaySec: 0 })

  assert.equal(response[1], false)
  assert.equal(response[3], 'NOTIFY_FAILED')
  assert.deepEqual(h.notificationState.cancelAttempts, [1])
  assert.equal(h.notificationState.reminderAttempts.length, 1)
  assert.equal(h.notificationState.reminders.length, 1)
  assert.equal(h.notificationState.reminders[0].reminderReq.title, '仍然有效')
  assert.equal(h.notificationState.requests.length, 1)
  assert.equal(h.notificationState.requests[0].content.normal.title, '已提交的立即通知')
  assert.deepEqual(h.notificationState.operations.slice(-4), ['flush', 'list', 'immediate:1000000', 'cancel:1'])
})

test('真实定时通知服务枚举旧提醒遇到权限撤销时保留旧提醒并返回权限错误', async () => {
  const h = environment()
  await submitNotification(h, 'list-denied-original', { title: '原提醒', id: 'same-id', delaySec: 12 })
  h.notificationState.listErrorCode = 201
  const response = await submitNotification(h, 'list-denied-replacement', { title: '权限已撤销', id: 'same-id', delaySec: 0 })

  assert.equal(response[1], false)
  assert.equal(response[3], 'PERMISSION_DENIED')
  assert.equal(response[4], 403)
  assert.deepEqual(h.notificationState.cancelAttempts, [])
  assert.equal(h.notificationState.reminderAttempts.length, 1)
  assert.equal(h.notificationState.reminders.length, 1)
  assert.equal(h.notificationState.requests.length, 0)
})

test('真实 device.notify handler 接纳 SDK wire payload 的 requestId 元数据', async () => {
  const sequence = notifyFixture('device-notify-harmony-system-scheduled')
  const action = sequence.actions[0]
  const h = environment()
  const requestId = 'wire-notify-request'
  assert.equal(h.bridge.handle(action.request.method, requestId, {
    requestId, ...action.request.params,
  }), true)
  await new Promise(resolve => setTimeout(resolve, 0))
  assert.equal(h.responses.length, 1)
  assert.equal(h.responses[0][0], requestId)
  assert.equal(h.responses[0][1], true, JSON.stringify(h.responses[0]))
  assert.deepEqual(JSON.parse(h.responses[0][2]), sequence.expected.results[0].result)
  assert.equal(h.notificationState.requests.length, 1)
})

test('真实 device.notify handler 拒绝不匹配或非字符串的 transport requestId', () => {
  for (const requestId of ['other-request', 7]) {
    const h = environment()
    assert.equal(h.bridge.handle('device.notify', 'notify-bound', {
      requestId, title: '合成通知',
    }), true)
    assert.equal(h.responses.length, 1)
    assert.equal(h.responses[0][1], false)
    assert.equal(h.responses[0][3], 'INVALID_REQUEST_ID')
    assert.equal(h.notificationState.requests.length, 0)
    assert.equal(h.notificationState.permissionRequests, 0)
  }
})

test('真实 device.notify handler 用持久数值映射区分哈希碰撞 ID 与不同插件', async () => {
  const h = environment()
  h.bridge.activePluginId = 'plugin-A'
  const invoke = (requestId, id) => h.bridge.handle('device.notify', requestId, { title: '合成通知', body: '测试', id })
  assert.equal(invoke('notify-aa', 'Aa'), true)
  assert.equal(invoke('notify-bb', 'BB'), true)
  assert.equal(invoke('notify-aa-update', 'Aa'), true)
  h.bridge.activePluginId = 'plugin-B'
  assert.equal(invoke('notify-plugin-b', 'Aa'), true)
  await new Promise(resolve => setTimeout(resolve, 0))

  assert.equal(h.notificationState.requests.length, 4, JSON.stringify(h.responses))
  const [aa, bb, aaUpdate, pluginB] = h.notificationState.requests
  assert.equal(aa.id, 1000000)
  assert.equal(bb.id, 1000001)
  assert.equal(aaUpdate.id, aa.id)
  assert.equal(pluginB.id, 1000002)
  for (const response of h.responses) {
    assert.equal(response[1], true)
    const expectedId = response[0] === 'notify-bb' ? 'BB' : 'Aa'
    assert.deepEqual(JSON.parse(response[2]), {
      scheduled: true,
      id: expectedId,
      mechanism: 'system',
      persistent: true,
    })
  }
})

test('真实 device.notify handler 的长 Unicode 标识不受旧 label 字节限制也不截断', async () => {
  const h = environment()
  const id = '通知'.repeat(100)
  assert.equal(h.bridge.handle('device.notify', 'notify-long-id', { title: '合成通知', id }), true)
  await new Promise(resolve => setTimeout(resolve, 0))
  assert.equal(h.responses.at(-1)[1], true)
  assert.equal(JSON.parse(h.responses.at(-1)[2]).id, id)
  assert.equal(JSON.parse(h.persisted.get('identities'))[0].key, `6:plugin${id}`)
})

test('真实 device.notify handler 获得系统授权后才发布通知', async () => {
  const h = environment({ notificationEnabled: false, permissionGranted: true })
  assert.equal(h.bridge.handle('device.notify', 'notify-granted', { title: '合成通知' }), true)
  await new Promise(resolve => setTimeout(resolve, 0))
  assert.equal(h.notificationState.permissionRequests, 1)
  assert.equal(h.notificationState.requests.length, 1)
  assert.equal(h.responses.at(-1)[1], true)
  assert.deepEqual(JSON.parse(h.responses.at(-1)[2]), {
    scheduled: true,
    id: 'plugin_test-notification-uuid',
    mechanism: 'system',
    persistent: true,
  })
})

test('真实 device.notify handler 请求权限后复核授权，拒绝时不发布通知', async () => {
  const h = environment({ notificationEnabled: false, permissionGranted: false })
  assert.equal(h.bridge.handle('device.notify', 'notify-denied', { title: '合成通知' }), true)
  await new Promise(resolve => setTimeout(resolve, 0))
  assert.equal(h.notificationState.permissionRequests, 1)
  assert.equal(h.notificationState.requests.length, 0)
  assert.equal(h.responses.at(-1)[1], false)
  assert.equal(h.responses.at(-1)[3], 'PERMISSION_DENIED')
})

test('真实 device.notify handler 将系统授权拒绝错误映射为权限失败', async () => {
  const h = environment({ notificationEnabled: false })
  h.notificationState.permissionErrorCode = 1600004
  assert.equal(h.bridge.handle('device.notify', 'notify-permission-error', { title: '合成通知' }), true)
  await new Promise(resolve => setTimeout(resolve, 0))
  assert.equal(h.notificationState.requests.length, 0)
  assert.equal(h.responses.at(-1)[1], false)
  assert.equal(h.responses.at(-1)[3], 'PERMISSION_DENIED')
})

test('真实 device.notify handler 将系统发布时权限撤销映射为权限失败', async () => {
  const h = environment()
  h.notificationState.publishErrorCode = 1600020
  assert.equal(h.bridge.handle('device.notify', 'notify-publish-denied', { title: '合成通知' }), true)
  await new Promise(resolve => setTimeout(resolve, 0))
  assert.equal(h.notificationState.requests.length, 0)
  assert.equal(h.responses.at(-1)[1], false)
  assert.equal(h.responses.at(-1)[3], 'PERMISSION_DENIED')
})

test('真实 device.notify handler 将系统发布失败反馈为错误', async () => {
  const h = environment({ notificationPublishFails: true })
  assert.equal(h.bridge.handle('device.notify', 'notify-failed', { title: '合成通知' }), true)
  await new Promise(resolve => setTimeout(resolve, 0))
  assert.equal(h.notificationState.requests.length, 0)
  assert.equal(h.responses.at(-1)[1], false)
  assert.equal(h.responses.at(-1)[3], 'NOTIFY_FAILED')
})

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

test('资源开关关闭后不获取下载任务，卡片跳过下载状态并停止展示速度', async () => {
  const h = environment(); await h.activate()
  const form = h.loadForm()
  h.add(form, 'MoviePilotWidget', 'gated')
  let downloads = 0
  h.repo.fetchDownloads = async () => { downloads++; return [] }
  await h.service.syncAll(h.ctx, true)
  assert.equal(downloads, 1)
  form.onFormEvent('gated', 'cycleContent')
  assert.equal(h.updates.at(-1).value.content, 'downloads')
  h.core.MoviePilotRepository.isResourceSearchEnabled = () => false
  await h.service.syncAll(h.ctx, true)
  const hidden = JSON.parse(h.values.get('mp_widget_snapshot_v1'))
  assert.equal(downloads, 1)
  assert.equal(hidden.downloads, undefined)
  assert.equal(hidden.speed, undefined)
  assert.equal(hidden.overview.metrics.some(m => ['dl', 'ul'].includes(m.id)), false)
  form.onUpdateForm('gated')
  assert.equal(h.updates.at(-1).value.content, 'overview')
  form.onFormEvent('gated', 'cycleContent')
  assert.equal(h.updates.at(-1).value.content, 'imports')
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
  const Entry = methodClass(entryPath, ['onCreate', 'onForeground', 'syncAgentPresentation'], 'EntryAbility', {
    AppStorage: { get() {} }, MoviePilotRepository: h.core.MoviePilotRepository,
    NativeHuksStore: h.core.NativeHuksStore,
    HarmonyWidgetSyncService: { shared: () => h.service },
    HarmonyAppearanceStore: { initDefaults() {}, ensureAppStorageDefaults() {}, syncSystemLanguage() {},
      normalizeMode: () => 'dark' },
    harmonySystemLanguages: () => ['zh-CN'],
    PlaybackPreferencesStore: { ensureAppStorageDefaults() {}, async init() {} },
    PasskeyAuthManager: { shared: () => ({ notifyAppForegrounded() {} }) },
  })
  Entry.markAppearanceHydratedAndSync = () => {}
  const ability = new Entry()
  h.repo.setAgentApplicationForeground = () => {}
  Object.assign(ability, { context: { ...h.ctx, config: { colorMode: 0 } }, syncSystemColorMode() {},
    registerEnvironmentColorModeListener() {}, listenForPushToken() {}, handleIncomingWant() {} })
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
    Object.assign(page, { consumePendingIntents() {}, showAuthCleanupFailure() {}, updateBusinessNotificationSession() {},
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
  const readStatus = h.session.NativeWidgetReadGuard.status.bind(h.session.NativeWidgetReadGuard)
  let queued = false; let revoked = false; let asynchronousBlockReads = 0
  h.session.NativeWidgetReadGuard.status = (...args) => {
    const status = readStatus(...args)
    if (status === 'allowed' && !queued) {
      queued = true
      queueMicrotask(() => { h.session.NativeWidgetReadGuard.revoke(h.ctx); revoked = true })
    }
    return status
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

/** 过期恰好发生在投影后时，提交给系统的是过期空态。 */
test('卡片在提交系统前过期时收起已捕获的私有投影', async () => {
  const now = { value: Date.now() }
  const h = environment({ now })
  await h.activate()
  await h.service.syncAll(h.ctx, true)
  h.add(h.loadForm(), 'MoviePilotWidget', 'expiring')
  const build = h.service.buildPayloadForBinding.bind(h.service)
  h.service.buildPayloadForBinding = (...args) => {
    const payload = build(...args)
    if (payload.movies > 0) { now.value += 30 * 60 * 1000 }
    return payload
  }
  await h.service.refreshAllActiveForms(h.ctx)
  assert.equal(h.updates.at(-1).value.movies, 0)
  assert.equal(h.updates.at(-1).value.snapshotState, 'expired')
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
  for (const [formName, field, empty] of [
    ['MoviePilotWidget', 'movies', 0],
    ['MoviePilotNowPlayingWidget', 'title', ''],
    ['MoviePilotPluginWidget', 'hasWidget', false],
  ]) {
    const coldForm = h.loadForm()
    const payload = h.add(coldForm, formName)
    assert.equal(payload[field], empty)
    assert.equal(payload.snapshotState, 'expired')
    coldForm.onUpdateForm(formName)
    assert.equal(h.updates.at(-1).value.snapshotState, 'expired')
  }
  await h.service.refreshAllActiveForms(h.ctx)
  assert.ok(h.updates.slice(-3).every(update => update.value.snapshotState === 'expired'))
  h.session.NativeWidgetReadGuard.revoke(h.ctx)
  await h.service.refreshAllActiveForms(h.ctx)
  assert.ok(h.updates.slice(-3).every(update => update.value.snapshotState === 'logged_out'))
})

/** 卡片按采样时刻回显上一日数据，系统刷新回调不能把时间改为现在。 */
test('主应用投影和冷卡片回调都显示同一个有效采样时刻', async () => {
  const sampledAt = new Date(2026, 11, 15, 23, 55).getTime()
  const now = { value: sampledAt }
  const h = environment({ now })
  await h.activate()
  await h.service.syncAll(h.ctx, true)
  const form = h.loadForm()
  assert.equal(h.add(form, 'MoviePilotWidget', 'last-night').updatedAt, '23:55')
  now.value += 10 * 60 * 1000
  form.onUpdateForm('last-night')
  assert.equal(h.updates.at(-1).value.updatedAt, '12/15 23:55')
  await h.service.refreshAllActiveForms(h.ctx)
  assert.equal(h.updates.at(-1).value.updatedAt, '12/15 23:55')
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
