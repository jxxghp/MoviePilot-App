/** 编译执行实际 ArkTS 认证协调器，验证窗口生命周期与一次性事务，避免依赖真实凭据。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdkRoots = [
  process.env.DEVECO_SDK_HOME,
  process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk',
].filter(Boolean)
const compilerPath = sdkRoots.flatMap(sdk => [
  path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compilerPath)
const source = fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/api/PasskeyAuthManager.ets'), 'utf8')
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

/** 为每个用例创建独立协调器与可推进时钟，只替换系统计时和硬件随机数边界。 */
function harness() {
  let now = 0
  let nextId = 0
  const timers = new Map()
  const exports = {}
  vm.runInNewContext(compiled.outputText, {
    exports,
    Date: { now: () => now },
    setTimeout: (callback, delay) => {
      const id = ++nextId
      timers.set(id, { at: now + delay, callback })
      return id
    },
    clearTimeout: id => timers.delete(id),
    require: name => {
      assert.equal(name, '@kit.CryptoArchitectureKit')
      return { cryptoFramework: { createRandom: () => ({
        generateRandomSync: count => ({ data: Uint8Array.from({ length: count }, (_, i) => i) }),
      }) } }
    },
  })
  return {
    manager: exports.PasskeyAuthManager.shared(),
    timers,
    advance(milliseconds) {
      const end = now + milliseconds
      while (true) {
        const next = [...timers].filter(([, timer]) => timer.at <= end)
          .sort((left, right) => left[1].at - right[1].at)[0]
        if (!next) break
        now = next[1].at
        timers.delete(next[0])
        next[1].callback()
      }
      now = end
    },
  }
}

test('安全随机状态固定 32 字节，回调一次性交付并清理计时器', async () => {
  const { manager, timers } = harness()
  assert.match(manager.generateStateHex32(), /^[0-9a-f]{64}$/)
  const waiting = manager.waitForCallback('https://mp.example/auth', 60, () => {})
  assert.equal(manager.handleCallbackUrl('moviepilot://passkey/callback#result=synthetic'), true)
  assert.equal(await waiting, 'moviepilot://passkey/callback#result=synthetic')
  assert.equal(manager.handleCallbackUrl('moviepilot://passkey/callback#result=late'), false)
  assert.equal(timers.size, 0)
})

test('关闭后可以重新认证，启动失败与加载失败均释放等待', async () => {
  const { manager, timers } = harness()
  const canceled = assert.rejects(manager.waitForCallback('https://mp.example/auth', 60, () => {}), /canceled/)
  manager.cancelPending()
  await canceled
  await assert.rejects(manager.waitForCallback('https://mp.example/auth', 60, () => { throw new Error('launch') }), /failed/)
  const failed = assert.rejects(manager.waitForCallback('https://mp.example/auth', 60, () => {}), /failed/)
  manager.failPending()
  await failed
  const next = manager.waitForCallback('https://mp.example/auth', 60, () => {})
  manager.handleCallbackUrl('moviepilot://passkey/callback#result=next')
  assert.equal(await next, 'moviepilot://passkey/callback#result=next')
  assert.equal(timers.size, 0)
})

test('内部认证回到前台时继续等待，显式外部模式保留返回取消', async () => {
  const internal = harness()
  const waiting = internal.manager.waitForCallback('https://mp.example/auth', 60, () => {})
  internal.advance(1300)
  internal.manager.notifyAppForegrounded()
  internal.advance(1000)
  assert.equal(internal.timers.size, 1)
  internal.manager.handleCallbackUrl('moviepilot://passkey/callback#result=internal')
  await waiting

  const external = harness()
  const canceled = assert.rejects(external.manager.waitForCallback('https://mp.example/auth', 60, () => {}, true), /canceled/)
  external.advance(1300)
  external.manager.notifyAppForegrounded()
  external.advance(900)
  await canceled
  assert.equal(external.timers.size, 0)
})

test('过期拒绝迟到回调，替换事务取消旧等待并清理旧计时器', async () => {
  const { manager, advance, timers } = harness()
  const expired = assert.rejects(manager.waitForCallback('https://mp.example/auth', 0, () => {}), /expired/)
  advance(5000)
  await expired
  assert.equal(manager.handleCallbackUrl('moviepilot://passkey/callback#result=late'), false)
  const first = assert.rejects(manager.waitForCallback('https://mp.example/auth', 60, () => {}), /canceled/)
  const second = manager.waitForCallback('https://mp.example/auth', 60, () => {})
  await first
  manager.handleCallbackUrl('moviepilot://passkey/callback#result=current')
  assert.equal(await second, 'moviepilot://passkey/callback#result=current')
  assert.equal(timers.size, 0)
})
