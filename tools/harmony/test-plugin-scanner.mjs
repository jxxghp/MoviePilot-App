/** 实际生产扫码 handler/coordinator/Kit adapter 的独立输入、生命周期和互斥回归。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import vm from 'node:vm'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const sdk = process.env.DEVECO_SDK_HOME || '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk'
const require = createRequire(import.meta.url)
const ts = require(path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'))
const base = 'harmony/commons/plugin_host/src/main/ets/runtime/'
const fixtures = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/contracts/device.json'), 'utf8'))
const formats = { QR_CODE: 11, EAN_8: 7, EAN_13: 8, CODE_128: 5, CODE_39: 3, PDF_417: 10, AZTEC: 1, DATA_MATRIX: 6 }
const scanTypes = { QR_CODE: 11, EAN8_CODE: 7, EAN13_CODE: 8, CODE128_CODE: 5, CODE39_CODE: 3, PDF417_CODE: 10, AZTEC_CODE: 1, DATAMATRIX_CODE: 6 }

/** 只编译生产文件，系统替身不会复制参数解析或状态机。 */
function load(file, imports = {}) {
  const source = fs.readFileSync(path.join(root, base, file), 'utf8')
  const result = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true })
  assert.equal(result.diagnostics?.length || 0, 0)
  const exports = {}
  vm.runInNewContext(result.outputText, { exports, setTimeout, clearTimeout, setInterval, clearInterval, canIUse: () => true,
    require(name) { if (name in imports) return imports[name]; if (name.startsWith('@kit.')) return {}; throw new Error(name) },
  })
  return exports
}

/** 系统权限/关闭边界可以独立挂起，而生产代码负责所有时序与返回。 */
function deferred() { let resolve; let reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }

/** 仅排空异步方法，不执行设备、真实授权或相机。 */
async function flush() { await new Promise(done => setImmediate(done)) }

/** 创建生产 manager 与多个生产 service，共用真实 gate，替换 Kit 和UI回调。 */
function environment() {
  const gateExports = load('HarmonyPluginDeviceUiGate.ets')
  const kitState = { options: null }
  const imports = { './HarmonyPluginDeviceUiGate': gateExports,
    '@kit.ScanKit': { scanCore: { ScanType: scanTypes }, customScan: { init(options) { kitState.options = options } } } }
  const exports = load('HarmonyPluginScanService.ets', imports)
  const state = { availability: 'supported', permission: true, permissionGate: null, stopGate: null, releaseGate: null,
    initError: null, stopError: null, releaseError: null, current: true, callback: null, background: null, presentation: null,
    token: 0, permissionCalls: 0 }
  const operations = []; const responses = []
  const driver = {
    availability: () => state.availability, permission: () => state.permission ? 'granted' : 'denied',
    init() { operations.push('init'); if (state.initError) throw state.initError },
    start(view, callback) { operations.push('start'); state.view = view; state.callback = callback },
    async stop() { operations.push('stop'); if (state.stopGate) await state.stopGate; if (state.stopError) throw state.stopError },
    async release() { operations.push('release'); if (state.releaseGate) await state.releaseGate; if (state.releaseError) throw state.releaseError },
    observeBackground(_context, callback) { state.background = callback; return () => { operations.push('unobserve') } },
  }
  const gate = gateExports.HarmonyPluginDeviceUiGate.shared()
  const manager = new exports.HarmonyPluginScanManager(driver, gate)
  const context = {}
  manager.attachHost(presentation => {
    state.presentation = presentation
    if (presentation) { state.token = presentation.token }
    else { operations.push('dismissRequested') }
  })
  const createService = () => new exports.HarmonyPluginScanService(() => context, () => state.current, async () => {
    state.permissionCalls++; if (state.permissionGate) await state.permissionGate; return state.permission
  }, (id, ok, raw, code, status) => responses.push({ id, ok, data: JSON.parse(raw), code, status }), manager)
  const service = createService()
  const call = async (params = {}, id = 'scan') => { service.handle(id, params); await flush(); return responses.find(item => item.id === id) }
  const mount = async () => {
    manager.mounted(state.token)
    manager.surfaceReady(state.token, 'surface-A', 360, 640)
    await flush()
  }
  const dismiss = async () => {
    manager.surfaceDestroyed(state.token, state.view?.surfaceId || 'surface-A')
    manager.didDismiss(state.token)
    await flush()
  }
  const frame = (value = 'original 😀', type = 11) => state.callback(null, [{ originalValue: value, scanType: type }])
  return { gate, gateExports, exports, manager, service, createService, state, operations, responses, driver, call, mount, dismiss, frame, kitState }
}

for (const sequence of fixtures.sequences.filter(item => item.id.startsWith('device-scan-') && item.id.endsWith('-harmony'))) {
  test(`共享扫码黄金执行真实生产handler：${sequence.id}`, async () => {
    const h = environment(); const action = sequence.actions[0]; const outcome = action.driverOutcome
    h.state.permission = sequence.environment.permissions.camera === 'granted'
    if (outcome.state === 'unavailable') h.state.availability = 'unsupported'
    if (outcome.failureStage === 'startup') h.state.initError = { code: 1000500001 }
    await h.call(action.request.params)
    if (h.state.presentation) {
      await h.mount()
      if (outcome.state === 'cancelled') h.manager.cancelByUser(h.state.token)
      else if (outcome.failureStage === 'runtime') h.state.callback({ code: 1000500001 }, [])
      else if (outcome.state === 'completed') h.frame(outcome.value, formats[outcome.format] ?? 999)
      await flush(); await h.dismiss()
    }
    await flush()
    assert.equal(h.responses.length, 1)
    if (sequence.expected.errors.length) assert.equal(h.responses[0].code, sequence.expected.errors[0].code)
    else assert.deepEqual(h.responses[0].data, sequence.expected.results[0].result)
    if (sequence.expected.effects.includes('noSideEffect')) assert.equal(h.operations.includes('start'), false)
    else assert.equal(h.operations.includes('start'), true)
  })
}

test('严格输入与固定Unicode空白，200个astral codepoints原文保留，错误不请求权限', async () => {
  for (const params of [{ prompt: null }, { prompt: 3 }, { prompt: '' }, { prompt: '\u0085\uFEFF' }, { prompt: '😀'.repeat(201) },
    { prompt: 'ok', unknown: true }, { requestId: 'wrong' }]) {
    const h = environment(); assert.equal((await h.call(params)).code, 'INVALID_REQUEST'); assert.equal(h.state.permissionCalls, 0)
  }
  for (const id of ['', 'bad id', 'bad\n', '请求', 'a'.repeat(129)]) {
    const h = environment(); assert.equal((await h.call({}, id)).code, 'INVALID_REQUEST'); assert.equal(h.state.permissionCalls, 0)
  }
  const h = environment(); const prompt = '😀'.repeat(200); await h.call({ prompt }); assert.equal(h.state.presentation.prompt, prompt)
  h.service.cleanup(); await flush(); await h.dismiss()
  const text = environment(); await text.call({ prompt: '  原文 😀\n  ' }); assert.equal(text.state.presentation.prompt, '  原文 😀\n  ')
  text.service.cleanup(); await flush(); await text.dismiss()
})

test('八格式真实adapter逐个映射，值保留前导零/Unicode/空格，未知数字不泄露', async () => {
  for (const [format, raw] of Object.entries(formats)) {
    const h = environment(); await h.call(); await h.mount(); h.frame(' 001 😀 https://example.test ', raw)
    await flush(); await h.dismiss(); assert.equal(h.responses[0].data.format, format)
    assert.equal(h.responses[0].data.value, ' 001 😀 https://example.test ')
  }
  for (const raw of [0, 2, 4, 9, 12, 13, 14, 100, 101, 1001, 999]) {
    const h = environment(); await h.call(); await h.mount(); h.frame('valid', raw)
    await flush(); await h.dismiss(); assert.equal(h.responses[0].code, 'SCAN_FAILED')
  }
})

test('权限前全局租约覆盖多bridge和SDK/HTML picker，旧release不能解锁新owner', async () => {
  const h = environment(); const permission = deferred(); h.state.permissionGate = permission.promise
  await h.call({}, 'A'); const other = h.createService(); await other.handle('B', {}); await flush()
  assert.equal(h.responses.find(item => item.id === 'B').code, 'SCAN_BUSY')
  assert.equal(h.gate.acquire(999, 'htmlPicker'), null)
  h.service.cleanup(); assert.equal(h.responses.find(item => item.id === 'A').code, 'HOST_DISPOSED')
  await flush(); assert.equal(h.gate.acquire(999, 'sdkPicker'), null)
  permission.resolve(); await flush(); assert.equal(h.operations.includes('init'), false)
  const next = h.gate.acquire(999, 'sdkPicker'); assert.ok(next)
  h.gate.release({ token: next.token - 1, owner: 999, kind: 'sdkPicker' })
  assert.equal(h.gate.acquire(1000, 'scan'), null); h.gate.release(next)
})

test('SDK/HTML先占租约时扫码不申请权限，不打开预览', async () => {
  for (const kind of ['sdkPicker', 'htmlPicker']) {
    const h = environment(); const lease = h.gate.acquire(777, kind)
    assert.equal((await h.call()).code, 'SCAN_BUSY'); assert.equal(h.state.permissionCalls, 0); assert.equal(h.state.presentation, null)
    h.gate.release(lease)
  }
})

test('stop和release及dismiss逐个ACK之前全局保持busy，迟到callback不关新driver', async () => {
  const h = environment(); const stop = deferred(); const release = deferred()
  await h.call(); await h.mount(); const callback = h.state.callback
  h.state.stopGate = stop.promise; h.state.releaseGate = release.promise
  h.frame(); await flush(); assert.deepEqual(h.operations.slice(-1), ['stop']); assert.equal(h.responses.length, 0)
  assert.equal(h.gate.acquire(90, 'htmlPicker'), null)
  stop.resolve(); await flush(); assert.equal(h.operations.at(-1), 'release')
  release.resolve(); await flush(); assert.equal(h.operations.at(-1), 'dismissRequested')
  assert.equal(h.responses.length, 0); assert.equal(h.gate.acquire(90, 'scan'), null)
  h.manager.didDismiss(h.state.token); await flush(); assert.equal(h.responses.length, 0)
  await h.dismiss(); assert.equal(h.responses.length, 1)
  const before = h.operations.length; callback(null, [{ scanType: 11, originalValue: 'late' }]); await flush()
  assert.equal(h.operations.length, before); assert.equal(h.responses.length, 1)
})

test('stop失败仍release，release失败保持资源不可用，绝不假称取消', async () => {
  const stopped = environment(); await stopped.call(); await stopped.mount(); stopped.state.stopError = { code: 1000500001 }
  stopped.manager.cancelByUser(stopped.state.token); await flush(); await stopped.dismiss()
  assert.equal(stopped.responses[0].code, 'SCAN_FAILED'); assert.ok(stopped.operations.indexOf('release') > stopped.operations.indexOf('stop'))
  const failed = environment(); await failed.call(); await failed.mount(); failed.state.releaseError = { code: 1000500001 }
  failed.manager.cancelByUser(failed.state.token); await flush()
  assert.equal(failed.responses[0].code, 'SCAN_FAILED'); assert.equal(failed.gate.isUnavailable(), true)
  assert.equal(failed.gate.acquire(9, 'sdkPicker'), null)
  // 明确失败不开放新相机，测试结束只清除其计时器，不伪造资源关闭。
  clearTimeout(failed.manager.pending.closeTimer)
})

test('后台是中断，只有自有按钮/返回取消；默认UI取消码不能掩盖运行失败', async () => {
  const h = environment(); await h.call(); await h.mount(); h.state.background(); await flush(); await h.dismiss()
  assert.equal(h.responses[0].code, 'SCAN_INTERRUPTED')
  const cancel = environment(); await cancel.call(); await cancel.mount(); assert.equal(cancel.manager.consumeBack(), true)
  await flush(); await cancel.dismiss(); assert.deepEqual(cancel.responses[0].data, { cancelled: true })
  const error = environment(); await error.call(); await error.mount(); error.state.callback({ code: 1000500002 }, [])
  await flush(); await error.dismiss(); assert.equal(error.responses[0].code, 'SCAN_FAILED')
})

test('旋转按epoch串行关闭重启，旧帧不能结算新Surface，cleanup只有一次HOST_DISPOSED', async () => {
  const h = environment(); await h.call(); await h.mount(); const oldCallback = h.state.callback
  h.manager.surfaceReady(h.state.token, 'surface-A', 640, 360); await flush()
  assert.deepEqual(h.operations.filter(item => ['init','start','stop','release'].includes(item)), ['init','start','stop','release','init','start'])
  oldCallback(null, [{ originalValue: 'wrong', scanType: 11 }]); assert.equal(h.responses.length, 0)
  h.service.cleanup(); h.service.cleanup(); await flush(); await h.dismiss()
  assert.equal(h.responses.length, 1); assert.equal(h.responses[0].code, 'HOST_DISPOSED')
})

test('Kit真实配置只有八枚SDK值、单码且不暴露默认UI相册；能力查询不启动相机', () => {
  const h = environment(); const driver = new h.exports.HarmonyPluginScanKitDriver(); driver.init()
  assert.deepEqual(Array.from(h.kitState.options.scanTypes), [11,7,8,5,3,10,1,6])
  assert.equal(h.kitState.options.enableMultiMode, false); assert.equal(h.kitState.options.enableAlbum, false)
  const feature = h.manager.feature({}); assert.equal(Object.keys(feature.formats).length, 8)
  assert.ok(Object.values(feature.formats).every(value => value === 'conditional')); assert.equal(h.operations.length, 0)
})

test('初始化部分失败且release失败时保持不可用，迟到Surface不启动且等真实销毁', async () => {
  const failed = environment(); failed.state.initError = { code: 1000500001 }; failed.state.releaseError = { code: 1000500001 }
  await failed.call(); await failed.mount(); await flush()
  assert.equal(failed.responses[0].code, 'SCAN_FAILED'); assert.equal(failed.gate.isUnavailable(), true)
  assert.equal(failed.operations.includes('start'), false); assert.ok(failed.operations.includes('release'))
  assert.equal(failed.gate.acquire(99, 'htmlPicker'), null); clearTimeout(failed.manager.pending.closeTimer)
  const late = environment(); await late.call(); late.manager.mounted(late.state.token)
  late.service.cleanup(); await flush()
  late.manager.surfaceReady(late.state.token, 'late-surface', 400, 600)
  late.manager.didDismiss(late.state.token); await flush()
  assert.equal(late.gate.acquire(99, 'scan'), null); assert.equal(late.operations.includes('init'), false)
  late.manager.surfaceDestroyed(late.state.token, 'late-surface'); await flush()
  const next = late.gate.acquire(99, 'scan'); assert.ok(next); late.gate.release(next)
  assert.equal(late.responses.length, 1); assert.equal(late.responses[0].code, 'HOST_DISPOSED')
})

test('相机权限拒绝独立于软件格式能力，未知授权状态不伪造denied', () => {
  const h = environment(); h.state.permission = false
  const denied = h.manager.feature({}); assert.equal(denied.permission, 'denied'); assert.equal(denied.support, 'partial')
  assert.ok(Object.values(denied.formats).every(value => value === 'conditional'))
  h.driver.permission = () => 'undetermined'; assert.equal(h.manager.feature({}).permission, 'undetermined')
})

test('真实Kit授权adapter区分拒绝/系统异常/空状态，不把授权服务失败伪称取消或拒绝', async () => {
  const gates = load('HarmonyPluginDeviceUiGate.ets')
  for (const [response, expected] of [[{ authResults: [-1] }, false], [{ authResults: [0] }, true], [{ authResults: [] }, 'SCAN_FAILED'],
    [{ error: { code: 999 } }, 'SCAN_FAILED'], [{ error: { code: 201 } }, 'PERMISSION_DENIED']]) {
    const exported = load('HarmonyPluginScanService.ets', { './HarmonyPluginDeviceUiGate': gates,
      '@kit.AbilityKit': { bundleManager: { BundleFlag: { GET_BUNDLE_INFO_WITH_APPLICATION: 1 },
        getBundleInfoForSelfSync: () => ({ appInfo: { accessTokenId: 1 } }) }, abilityAccessCtrl: {
        GrantStatus: { PERMISSION_GRANTED: 0 }, createAtManager: () => ({ checkAccessTokenSync: () => -1,
          async requestPermissionsFromUser() { if (response.error) throw response.error; return response } }),
      } } })
    if (typeof expected === 'boolean') assert.equal(await exported.HarmonyPluginScanKitDriver.requestPermission({}), expected)
    else await assert.rejects(exported.HarmonyPluginScanKitDriver.requestPermission({}), error => error.code === expected)
  }
})

test('真实Kit授权adapter经生产manager在cleanup后等待原授权resolve或reject才释放租约', async () => {
  for (const outcome of ['grant', 'reject']) {
    const gates = load('HarmonyPluginDeviceUiGate.ets')
    const permission = deferred(); const operations = []; const responses = []; const presentations = []
    const application = { on() {}, off() {} }
    const context = { getApplicationContext: () => application }
    const exported = load('HarmonyPluginScanService.ets', { './HarmonyPluginDeviceUiGate': gates,
      '@kit.ScanKit': { scanCore: { ScanType: scanTypes }, customScan: {
        init() { operations.push('init') }, start() { operations.push('start') },
        async stop() { operations.push('stop') }, async release() { operations.push('release') },
      } },
      '@kit.CameraKit': { camera: { getCameraManager: () => ({ getSupportedCameras: () => [{}] }) } },
      '@kit.AbilityKit': { bundleManager: { BundleFlag: { GET_BUNDLE_INFO_WITH_APPLICATION: 1 },
        getBundleInfoForSelfSync: () => ({ appInfo: { accessTokenId: 1 } }) }, abilityAccessCtrl: {
        GrantStatus: { PERMISSION_GRANTED: 0 }, createAtManager: () => ({ checkAccessTokenSync: () => -1,
          requestPermissionsFromUser() { operations.push('requestPermission'); return permission.promise } }),
      } },
    })
    const gate = gates.HarmonyPluginDeviceUiGate.shared()
    const manager = new exported.HarmonyPluginScanManager(new exported.HarmonyPluginScanKitDriver(), gate)
    manager.attachHost(presentation => presentations.push(presentation))
    const service = new exported.HarmonyPluginScanService(() => context, () => true,
      () => exported.HarmonyPluginScanKitDriver.requestPermission(context),
      (id, ok, raw, code, status) => responses.push({ id, ok, raw, code, status }), manager)
    const pending = service.handle(`permission-${outcome}`, {})
    await flush(); assert.deepEqual(operations, ['requestPermission'])
    service.cleanup(); service.cleanup(); await flush()
    assert.equal(responses.length, 1); assert.equal(responses[0].code, 'HOST_DISPOSED'); assert.equal(responses[0].status, 410)
    for (const kind of ['scan', 'sdkPicker', 'htmlPicker']) assert.equal(gate.acquire(999, kind), null)
    assert.equal(presentations.some(item => item !== null), false)
    if (outcome === 'grant') permission.resolve({ authResults: [0] })
    else permission.reject({ code: 999 })
    await pending; await flush()
    assert.equal(responses.length, 1); assert.deepEqual(operations, ['requestPermission'])
    assert.equal(presentations.some(item => item !== null), false)
    const lease = gate.acquire(1000, 'htmlPicker'); assert.ok(lease); gate.release(lease)
  }
})
