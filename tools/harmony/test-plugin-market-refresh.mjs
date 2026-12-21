/** 编译执行鸿蒙上游插件市场刷新状态机，覆盖空时间戳、首次运行秒完、运行态识别与失败文案透传。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const assertJson = (actual, expected) => assert.deepEqual(JSON.parse(JSON.stringify(actual)), expected)
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdkRoots = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean)
const sdkCompiler = sdkRoots.flatMap(sdk => [
  path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
const compilerCandidates = [process.env.TYPESCRIPT_PATH, sdkCompiler,
  ...require.resolve.paths('typescript').map(searchPath => path.join(searchPath, 'typescript'))]
const compilerPath = compilerCandidates.find(candidate => candidate !== undefined
  && fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要设置 TYPESCRIPT_PATH、Node module path 或 HarmonyOS SDK TypeScript')
const ts = require(compilerPath)
const source = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/PluginMarketRefreshState.ets'), 'utf8')
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)
const exports = {}
vm.runInNewContext(compiled.outputText, { exports })
const {
  PLUGIN_MARKET_REFRESH_DEFAULT_FAILURE,
  PluginMarketRefreshTracker,
  isSchedulerItemRunning,
} = exports

test('启动时 finished_at 被清空为空串不会误判为已完成', () => {
  const tracker = new PluginMarketRefreshTracker({
    isRunning: false,
    startedAt: '2026-12-20 10:00:00',
    finishedAt: '2026-12-20 10:00:12',
    success: true,
  })
  assertJson(tracker.observe({
    isRunning: false,
    startedAt: '2026-12-20 10:00:00',
    finishedAt: '',
    success: undefined,
  }), { kind: 'pending', message: '' })

  assertJson(tracker.observe({
    isRunning: true,
    startedAt: '2026-12-21 08:00:00',
    finishedAt: '',
    success: undefined,
    progressStatus: 'running',
  }), { kind: 'pending', message: '' })

  assertJson(tracker.observe({
    isRunning: false,
    startedAt: '2026-12-21 08:00:00',
    finishedAt: '2026-12-21 08:00:05',
    success: true,
    progressStatus: 'success',
  }), { kind: 'succeeded', message: '' })
})

test('基线缺失时首次快速完成也能正确收敛', () => {
  const tracker = new PluginMarketRefreshTracker(undefined)
  assertJson(tracker.observe({
    isRunning: false,
    finishedAt: '',
    success: undefined,
  }), { kind: 'pending', message: '' })
  assertJson(tracker.observe({
    isRunning: false,
    startedAt: '2026-12-21 08:00:00',
    finishedAt: '2026-12-21 08:00:00',
    success: true,
  }), { kind: 'succeeded', message: '' })
})

test('失败状态透传后端错误信息或默认文案', () => {
  const tracker = new PluginMarketRefreshTracker({
    isRunning: false,
    finishedAt: '2026-12-20 10:00:00',
    success: true,
  })
  assertJson(tracker.observe({
    isRunning: false,
    finishedAt: '2026-12-21 08:00:02',
    success: false,
    progressStatus: 'failed',
    errorMessage: '网络不可达',
  }), { kind: 'failed', message: '网络不可达' })

  const fallbackTracker = new PluginMarketRefreshTracker({
    isRunning: false,
    finishedAt: '2026-12-20 10:00:00',
    success: true,
  })
  assertJson(fallbackTracker.observe({
    isRunning: false,
    finishedAt: '2026-12-21 08:00:03',
    success: undefined,
    progressStatus: 'failed',
    errorMessage: '   ',
  }), { kind: 'failed', message: PLUGIN_MARKET_REFRESH_DEFAULT_FAILURE })
})

test('英文 running 多语言状态和 progress_detail 均识别为运行中', () => {
  assert.equal(isSchedulerItemRunning('Waiting', 'Running', false, false, 'waiting'), true)
  assert.equal(isSchedulerItemRunning('等待', '等待', false, true, 'waiting'), true)
  assert.equal(isSchedulerItemRunning('等待', '等待', false, false, 'running'), true)
  assert.equal(isSchedulerItemRunning('等待', '等待', false, false, 'success'), false)
})
