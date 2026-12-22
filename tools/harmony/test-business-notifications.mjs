/** 执行生产鸿蒙业务通知代码，隔离真实许可、Push Kit 与服务端边界。 */
import assert from 'node:assert/strict'
import { randomBytes } from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import test from 'node:test'
import vm from 'node:vm'
import { cryptoFramework, historyUtil, root } from './agent-conversation-test-runtime.mjs'

const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME, '/Applications/DevEco-Studio.app/Contents/sdk']
  .filter(Boolean).flatMap(sdk => [
    'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript',
    'openharmony/ets/build-tools/ets-loader/node_modules/typescript',
    'ets/build-tools/ets-loader/node_modules/typescript',
  ].map(relative => path.join(sdk, relative))).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
const ts = require(compiler)
const source = fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/api/HarmonyBusinessNotifications.ets'), 'utf8')
const { outputText, diagnostics } = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(diagnostics?.length ?? 0, 0)

/** 每项测试独占 SDK 状态和可变的原生活动会话。 */
function harness({ authorized = true, allowPrompt = true, available = true } = {}) {
  const records = new Map(), calls = [], profiles = new Set(), exports = {}
  const context = { abilityInfo: { bundleName: 'com.moviepilot.client' } }
  const state = { generation: 1, account: 'server:path|1', token: 'signed-token', available, authorized, failUnbind: false,
    pushToken: 'Case_Sensitive_Push_Token-123=' }
  const repository = {
    baseUrl: 'https://example.test/base',
    get token() { return state.token },
    settingsSessionGeneration: () => state.generation,
    accountStorageScope: () => state.account,
    async postJson(path, body) {
      assert.deepEqual(Array.from(path), ['notification', 'app', 'harmony'])
      calls.push(JSON.parse(body))
      return { status: 200, body: JSON.stringify({ success: true, data: {
        transport: 'harmony', accepted: 1, removed: true,
      } }) }
    },
  }
  const platform = {
    '@kit.AbilityKit': {},
    '@kit.ArkData': { preferences: { getPreferencesSync() { return {
      getSync(key, fallback) { return records.get(key) ?? fallback },
      putSync(key, value) { records.set(key, value) },
      flushSync() {},
    } } } },
    '@kit.ArkTS': { util: historyUtil },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { ...cryptoFramework, createRandom: () => ({
      generateRandomSync: length => ({ data: randomBytes(length) }),
    }) } },
    '@kit.NotificationKit': { notificationManager: {
      isNotificationEnabled: async () => state.authorized,
      requestEnableNotification: async () => { state.authorized = allowPrompt },
    } },
    '@kit.PushKit': {
      pushCommon: { AppProfileType: { PROFILE_TYPE_APPLICATION_ACCOUNT: 2 } },
      pushService: {
        getToken: async () => state.pushToken,
        bindAppProfileId: async (type, profile) => { assert.equal(type, 2); profiles.add(profile) },
        unbindAppProfileId: async profile => {
          if (state.failUnbind) throw new Error('unbind failed')
          profiles.delete(profile)
        },
        deleteToken: async () => { profiles.clear() },
      },
    },
    '../bridge/RustCoreBridge': { RustCoreBridge: { parseDeepLinkJson: route => route === '/subscribe'
      ? '{"kind":"subscriptions"}' : '' } },
    './MoviePilotRepository': { MoviePilotRepository: {} },
  }
  vm.runInNewContext(outputText, { exports, require: name => platform[name], canIUse: () => state.available })
  const api = exports.HarmonyBusinessNotifications
  const service = new api(repository)
  service.sessionDidChange(context)
  return { api, service, state, calls, context, records, profiles }
}

test('显式授权后登记原大小写令牌，可试发且系统刷新时替换同一安装', async () => {
  const { service, state, calls, context, records, profiles } = harness({ authorized: false })
  assert.equal(await service.setEnabled(context, true), true)
  const profile = calls[0].installation
  assert.deepEqual(calls[0], { action: 'register', installation: profile, origin: 'https://example.test/base',
    token: 'Case_Sensitive_Push_Token-123=', topic: 'com.moviepilot.client' })
  assert.equal(profiles.has(profile), true)
  assert.equal(records.get('active').includes(state.pushToken), false)
  assert.equal((await service.status(context)).registered, true)
  assert.equal(await service.sendTest(context), true)
  assert.equal(calls[1].action, 'test')
  state.pushToken = 'AnotherTokenNeedsRegistration'
  service.resume(context, state.pushToken)
  assert.equal(await service.sendTest(context), true)
  assert.equal(calls[2].action, 'register')
  assert.equal(calls[2].installation, profile)
  assert.equal(calls[2].token, state.pushToken)
})

test('系统拒绝授权和无 Push Kit 设备均不尝试注册', async () => {
  for (const input of [{ authorized: false, allowPrompt: false }, { available: false }]) {
    const { service, context, calls } = harness(input)
    assert.equal(await service.setEnabled(context, true), false)
    assert.equal((await service.status(context)).registered, false)
    assert.deepEqual(calls, [])
  }
})

test('点击等待活动账号，去重并回退到消息中心，换号让旧点击立即失效', async () => {
  const { api, service, state, calls, context, profiles } = harness()
  await service.setEnabled(context, true)
  const profile = calls[0].installation
  const click = api.intentFromWant({ parameters: { mpNoticeId: '1'.repeat(32), mpNoticeProfile: profile,
    mpNoticeRoute: '/subscribe' } })
  assert.equal(service.routeForCurrentAccount(context, click), '{"kind":"subscriptions"}')
  assert.equal(service.routeForCurrentAccount(context, click), '')
  const fallback = { ...click, id: '2'.repeat(32), route: 'https://external.test' }
  assert.equal(service.routeForCurrentAccount(context, fallback), '{"kind":"messages"}')
  assert.equal(service.routeForCurrentAccount(context, { ...click, id: '3'.repeat(32), receivedAt: Date.now() - 310000 }), '')
  service.sessionWillEnd(context)
  state.account = 'same-server|2'
  state.generation++
  service.sessionDidChange(context)
  assert.equal(service.routeForCurrentAccount(context, { ...click, id: '4'.repeat(32) }), '')
  await service.setEnabled(context, true)
  assert.equal(profiles.has(profile), false)
  assert.equal(profiles.size, 1)
  assert.notEqual(calls.at(-1).installation, profile)
})

test('已绑定后关闭，即使解绑 API 失败也用系统令牌撤销并尝试移除中转登记', async () => {
  const { service, state, context, calls, profiles } = harness()
  await service.setEnabled(context, true)
  state.failUnbind = true
  assert.equal(await service.setEnabled(context, false), true)
  assert.equal(profiles.size, 0)
  assert.equal(calls.at(-1).action, 'unregister')
  assert.equal((await service.status(context)).enabled, false)
})
