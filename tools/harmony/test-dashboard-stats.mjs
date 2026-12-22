/** 编译执行真实鸿蒙 MoviePilotRepository.fetchDashboardStats 与仪表盘模块解析逻辑，验证仅请求活动端点且过滤未知持久化模块。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compilerPath = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
    path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
  ]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compilerPath)

function read(relative) {
  return fs.readFileSync(path.join(root, relative), 'utf8')
}

function compile(source, label) {
  const compiled = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0, `${label} 应无 TypeScript 诊断错误`)
  return compiled.outputText
}

const compiledRepo = compile(
  read('harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'),
  'MoviePilotRepository.ets',
)
const compiledAppearance = compile(
  read('harmony/commons/design_system/src/main/ets/store/AppearanceStore.ets'),
  'AppearanceStore.ets',
)

function createRepoHarness(getHandler) {
  const storage = new Map()
  const AppStorage = {
    get: key => storage.get(key),
    setOrCreate: (key, value) => { storage.set(key, value) },
  }
  const exports = {}
  const rust = {
    normalizeServerAddress: raw => String(raw ?? '').trim().replace(/\/+$/, ''),
    buildV3EndpointUrl: (base, parts) => `${base}/api/v1/${parts.join('/')}`,
  }
  const huks = {
    shared: () => ({
      loadString: async () => '',
      saveString: async () => {},
      saveWidgetSnapshot: async () => {},
      invalidateAuthWrites: () => {},
    }),
  }
  const cfAccess = {
    shared: () => ({
      hydrateOrigin: async () => {},
      getAccessTokenForUrl: () => '',
    }),
  }
  class StubTransport {
    setBaseUrl() {}
    setSessionToken() {}
    setAllowSelfSigned() {}
    clearCookies() {}
    hasCookie() { return false }
    async execute() { return { status: 200, body: '{}' } }
  }
  vm.runInNewContext(compiledRepo, {
    exports,
    AppStorage,
    Date,
    require: moduleName => {
      if (moduleName.endsWith('/RustCoreBridge')) return { RustCoreBridge: rust }
      if (moduleName.endsWith('/NativeRcpTransport')) return { NativeRcpTransport: StubTransport }
      if (moduleName.endsWith('/NativeHuksStore')) return { NativeHuksStore: huks }
      if (moduleName.endsWith('/CloudflareAccessOAuthManager')) return { CloudflareAccessOAuthManager: cfAccess }
      return {}
    },
  })
  const repo = exports.MoviePilotRepository.shared()
  repo.configureServer('https://demo.local', false)
  repo.setAuthToken('token-1')
  repo.get = getHandler
  return { repo }
}

test('fetchDashboardStats：拉取媒体统计/存储/内存/整理趋势/定时任务并跳过 dashboard/downloader', async () => {
  const requestedPaths = []
  const { repo } = createRepoHarness(async segments => {
    const joined = segments.join('/')
    requestedPaths.push(joined)
    if (joined === 'dashboard/statistic') {
      return { status: 200, body: JSON.stringify({ movie_count: 12, tv_count: 8, episode_count: 120, user_count: 3 }) }
    }
    if (joined === 'dashboard/storage') {
      return { status: 200, body: JSON.stringify({ used_storage: 1024, total_storage: 4096 }) }
    }
    if (joined === 'dashboard/memory') {
      return { status: 200, body: JSON.stringify([536870912, 42.5]) }
    }
    if (joined === 'dashboard/transfer') {
      return { status: 200, body: JSON.stringify([1, 2, 3]) }
    }
    if (joined === 'dashboard/schedule') {
      return { status: 200, body: JSON.stringify([{ id: 's1' }, { id: 's2' }]) }
    }
    return { status: 200, body: '{}' }
  })

  const stats = await repo.fetchDashboardStats()
  assert.deepEqual(requestedPaths, [
    'dashboard/statistic',
    'dashboard/storage',
    'dashboard/memory',
    'dashboard/transfer',
    'dashboard/schedule',
  ])
  assert.ok(!requestedPaths.includes('dashboard/downloader'))
  assert.equal(stats.movieCount, 12)
  assert.equal(stats.tvCount, 8)
  assert.equal(stats.storageUsedBytes, 1024)
  assert.equal(stats.storageTotalBytes, 4096)
  assert.equal(stats.memoryUsedBytes, 536870912)
  assert.equal(stats.memoryPercent, 42.5)
  assert.deepEqual(Array.from(stats.transferCounts), [1, 2, 3])
  assert.equal(stats.scheduleCount, 2)
  assert.equal(stats.downloadSpeed, 0)
  assert.equal(stats.uploadSpeed, 0)
  assert.equal(stats.downloadSize, 0)
  assert.equal(stats.uploadSize, 0)
})

test('DEFAULT_DASHBOARD_MODULES 与 parseModules：不包含且自动过滤已移除的 downloader 模块', () => {
  const exports = {}
  vm.runInNewContext(compiledAppearance, {
    exports,
    require: () => ({ GeneratedDesignTokens: { DEFAULT_BACKGROUND_PRESET: 'aurora', BACKGROUND_PRESETS: [] } }),
  })
  const { DEFAULT_DASHBOARD_MODULES, HarmonyAppearanceStore } = exports
  assert.ok(!DEFAULT_DASHBOARD_MODULES.some(m => m.id === 'downloader'))

  const persisted = JSON.stringify([
    { id: 'storage', title: '存储空间', enabled: true },
    { id: 'downloader', title: '下载器', enabled: true },
    { id: 'memory', title: '内存占用', enabled: false },
  ])
  const parsed = HarmonyAppearanceStore.parseModules(persisted, DEFAULT_DASHBOARD_MODULES)
  assert.ok(!parsed.some(m => m.id === 'downloader'))
  assert.equal(parsed[0].id, 'storage')
  assert.equal(parsed[1].id, 'memory')
  assert.equal(parsed[1].enabled, false)
})
