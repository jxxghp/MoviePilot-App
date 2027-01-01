/** 验证鸿蒙旧版服务端插件市场回退（含筛选/排序/local:// 仓库/会话缓存）与全部已认证 API 附带设备上下文头。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import vm from 'node:vm'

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

function loadModule(relPath, mocks) {
  const file = path.join(root, relPath)
  const source = fs.readFileSync(file, 'utf8')
  const compiled = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, {
    exports,
    require: id => mocks[id] ?? {},
    setTimeout,
    clearTimeout,
    AppStorage: { get: () => undefined, setOrCreate: () => {} },
  })
  return exports
}

function createHarness(clientHeaders = {
  'X-MP-Client-Id': 'harmony-device-1',
  'X-MP-Device-Name': 'HUAWEI Mate 70',
  'X-MP-Platform': 'HarmonyOS',
  'X-MP-App-Version': '2.2.3',
}) {
  const reporterExports = loadModule(
    'harmony/commons/core_rust_bridge/src/main/ets/api/HarmonyPlaybackProgressReporter.ets',
    {
      '@kit.BasicServicesKit': { deviceInfo: { marketName: '华为 Mate 70 Pro', productModel: 'ALN-AL00' } },
      '@kit.AbilityKit': { bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 }, getBundleInfoForSelfSync: () => ({ versionName: '2.2.3' }) } },
      '@kit.CryptoArchitectureKit': { cryptoFramework: {} },
      '../bridge/RustCoreBridge': { RustCoreBridge: {} },
      './LocalPlaybackQueue': { LocalPlaybackQueue: class {} },
      '../security/NativeHuksStore': { NativeHuksStore: { shared: () => ({ loadUsagePreference: async () => '', saveUsagePreference: async () => {} }) } },
    }
  )
  const repoExports = loadModule(
    'harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets',
    {
      '@kit.BasicServicesKit': { systemDateTime: { TimeType: { STARTUP: 0 }, getUptime: () => 0 } },
      '../bridge/RustCoreBridge': {
        RustCoreBridge: {
          normalizeServerAddress: value => String(value).replace(/\/+$/, ''),
          buildV3EndpointUrl: (base, segments, query = {}, trailingSlash = false) => {
            let url = `${String(base).replace(/\/+$/, '')}/api/v1/${segments.map(encodeURIComponent).join('/')}${trailingSlash ? '/' : ''}`
            const keys = Object.keys(query)
            if (keys.length > 0) {
              url += '?' + keys.map(k => `${encodeURIComponent(k)}=${encodeURIComponent(query[k])}`).join('&')
            }
            return url
          },
        },
      },
      './HarmonyPlaybackProgressReporter': {
        HarmonyPlaybackProgressReporter: {
          shared: () => ({
            ensureClientId: async () => clientHeaders['X-MP-Client-Id'],
            getClientHeaders: async () => ({ ...clientHeaders }),
            getClientHeadersSync: () => ({ ...clientHeaders }),
          }),
        },
      },
    }
  )
  const repo = Object.create(repoExports.MoviePilotRepository.prototype)
  repo.baseUrl = 'https://mp.example.test'
  repo.token = 'synthetic.jwt.token'
  repo.nativePasskeySessionGeneration = 1
  repo.legacyMarketPluginsCache = null
  repo.legacyMarketSessionGen = -1
  repo.musicRequestDisabled = () => false
  repo.musicPayloadDisabled = () => false
  repo.resolvePluginIconUrl = icon => icon || ''
  return { repo, repoExports, reporterExports }
}

test('旧版市场纯构建函数正确执行筛选、latest 排序、local:// 置顶与更新候选提取', () => {
  const { repoExports } = createHarness()
  const { buildLegacyPluginMarketPage, normalizeLegacyPluginRepoKey, shouldFallbackLegacyPluginMarket } = repoExports
  assert.equal(shouldFallbackLegacyPluginMarket(404), true)
  assert.equal(shouldFallbackLegacyPluginMarket(405), true)
  assert.equal(shouldFallbackLegacyPluginMarket(401), false)
  assert.equal(normalizeLegacyPluginRepoKey('local://'), 'local://')
  assert.equal(normalizeLegacyPluginRepoKey('local://custom/dir/'), 'local://')
  assert.equal(normalizeLegacyPluginRepoKey('https://github.com/acme/one/'), 'https://github.com/acme/one')

  const all = [
    { id: 'a', pluginName: 'Bravo', pluginDesc: '整理', pluginVersion: '1.0', pluginAuthor: 'Alice，Bob', installed: false, state: false, hasPage: false, iconUrl: '', renderMode: 'vuetify', repoUrl: 'https://github.com/acme/one/', hasUpdate: false, installCount: 20, addTime: 0, averageRating: 4.1, pluginLabel: '电影' },
    { id: 'b', pluginName: 'Alpha', pluginDesc: '剧集订阅', pluginVersion: '1.1', pluginAuthor: 'Bob', installed: true, state: true, hasPage: false, iconUrl: '', renderMode: 'vuetify', repoUrl: 'https://github.com/acme/two', hasUpdate: true, installCount: 100, addTime: 5, averageRating: 4.8, pluginLabel: '剧集' },
    { id: 'c', pluginName: 'Charlie', pluginDesc: '工具', pluginVersion: '2.0', pluginAuthor: 'Alice', installed: false, state: false, hasPage: false, iconUrl: '', renderMode: 'vuetify', repoUrl: 'local://', hasUpdate: false, installCount: 50, addTime: 20, averageRating: 3.9, pluginLabel: '电影 工具' },
    { id: 'd', pluginName: 'Delta', pluginDesc: '本地', pluginVersion: '0.9', pluginAuthor: 'Alice', installed: false, state: false, hasPage: false, iconUrl: '', renderMode: 'vuetify', repoUrl: 'local://custom', hasUpdate: false, installCount: 10, addTime: 0, averageRating: 5.0, pluginLabel: '工具' },
  ]
  const page = buildLegacyPluginMarketPage([
    ['keyword', 'alpha'], ['sort_by', 'plugin_name'], ['author', 'Bob'], ['label', '剧集'], ['repo', 'https://github.com/acme/two/'],
  ], all)
  assertJson(page.items.map(item => item.id), ['b'])
  assert.equal(page.total, 1)
  assertJson(page.updates.map(item => item.id), ['b'])
  assertJson(page.authors, ['Alice', 'Bob'])
  assertJson(page.repos, ['local://', 'https://github.com/acme/one', 'https://github.com/acme/two'])

  const latest = buildLegacyPluginMarketPage([['sort_by', 'latest']], all)
  assertJson(latest.items.map(item => item.id), ['b', 'c', 'a', 'd'])

  const localOnly = buildLegacyPluginMarketPage([['repo', 'local://']], all)
  assertJson(localOnly.items.map(item => item.id), ['c', 'd'])
})

test('分页接口 404 时回退旧版市场清单、合并统计评分并复用缓存免重复 404，刷新/安装后自动失效', async () => {
  const { repo } = createHarness()
  const calls = []
  repo.transport = {
    execute: async (url, method, token, body, contentType, extraHeaders, readTimeoutMs) => {
      calls.push({ url, method, token, extraHeaders, readTimeoutMs })
      if (url.includes('/api/v1/plugin/market/page')) {
        return { status: 404, body: '{"detail":"Not Found"}' }
      }
      if (url.includes('/api/v1/plugin/?')) {
        return {
          status: 200,
          body: JSON.stringify([
            { id: 'Demo', plugin_name: '演示插件', plugin_author: 'Alice', has_update: true, repo_url: 'local://', add_time: 10 },
          ]),
        }
      }
      if (url.includes('/api/v1/plugin/statistic')) {
        return { status: 200, body: JSON.stringify({ Demo: 88 }) }
      }
      if (url.includes('/api/v1/plugin/rating')) {
        return { status: 200, body: JSON.stringify({ Demo: { average_rating: 4.7, rating_count: 12 } }) }
      }
      if (url.includes('/api/v1/plugin/install/Demo')) {
        return { status: 200, body: '{"success":true}' }
      }
      return { status: 404, body: '{}' }
    },
  }

  const first = await repo.fetchPluginMarketPage([['keyword', '演示'], ['sort_by', 'count']], 1, false, true)
  assert.ok(first)
  assertJson(first.items.map(item => item.id), ['Demo'])
  assert.equal(first.items[0].installCount, 88)
  assert.equal(first.items[0].averageRating, 4.7)
  assert.equal(first.items[0].ratingCount, 12)
  assertJson(first.updates.map(item => item.id), ['Demo'])
  assertJson(first.repos, ['local://'])
  const legacyCall = calls.find(c => c.url.includes('/api/v1/plugin/?'))
  assert.ok(legacyCall)
  assert.equal(legacyCall.url.includes('state=market'), true)
  assert.equal(legacyCall.url.includes('force=true'), true)
  assert.equal(legacyCall.readTimeoutMs, 300000)

  // 普通筛选直接命中会话缓存，不再发任何 404 或旧清单请求。
  const countBeforeFilter = calls.length
  const filtered = await repo.fetchPluginMarketPage([['keyword', '不存在'], ['sort_by', 'default']], 1, false, false)
  assert.ok(filtered)
  assert.equal(filtered.total, 0)
  assert.equal(calls.length, countBeforeFilter)

  // 安装插件后清空缓存，下次刷新会重新探测分页并回退拉取最新旧清单。
  assert.equal(await repo.installPlugin('Demo', '', false), true)
  const refreshed = await repo.fetchPluginMarketPage([['sort_by', 'default']], 1, true, false)
  assert.ok(refreshed)
  assert.equal(calls.filter(c => c.url.includes('/api/v1/plugin/market/page')).length, 2)
  const lastLegacy = calls.filter(c => c.url.includes('/api/v1/plugin/?')).at(-1)
  assert.equal(lastLegacy.url.includes('force=true'), false)
})

test('全部已认证 API 请求附带客户端设备上下文头，未认证不附带且显式头优先，非 ASCII 设备名安全清洗', async () => {
  const { repo, reporterExports } = createHarness()
  const { sanitizeHarmonyHttpHeaderValue } = reporterExports
  assert.equal(sanitizeHarmonyHttpHeaderValue('HUAWEI Mate 70', 'HarmonyOS'), 'HUAWEI Mate 70')
  assert.equal(sanitizeHarmonyHttpHeaderValue('华为 Mate\r\n 70', 'HarmonyOS'), 'Mate 70')
  assert.equal(sanitizeHarmonyHttpHeaderValue('华为平板', 'HarmonyOS'), 'HarmonyOS')

  const captured = []
  repo.transport = {
    execute: async (url, method, token, body, contentType, extraHeaders) => {
      captured.push({ url, method, token, extraHeaders })
      return { status: 200, body: '{}' }
    },
  }

  await repo.get(['mediaserver', 'browse'], { server: 'emby' })
  await repo.postJson(['mediaserver', 'favorite'], '{}', false, { 'X-MP-Device-Name': 'CustomOverride', 'X-Test': '1' })
  await repo.putJson(['system', 'env'], '{}')
  await repo.deleteReq(['subscribe', '1'])

  assert.equal(captured[0].extraHeaders['X-MP-Client-Id'], 'harmony-device-1')
  assert.equal(captured[0].extraHeaders['X-MP-Device-Name'], 'HUAWEI Mate 70')
  assert.equal(captured[0].extraHeaders['X-MP-Platform'], 'HarmonyOS')
  assert.equal(captured[0].extraHeaders['X-MP-App-Version'], '2.2.3')
  // 调用方显式传入的同名头优先。
  assert.equal(captured[1].extraHeaders['X-MP-Device-Name'], 'CustomOverride')
  assert.equal(captured[1].extraHeaders['X-MP-Client-Id'], 'harmony-device-1')
  assert.equal(captured[1].extraHeaders['X-Test'], '1')
  assert.equal(captured[2].extraHeaders['X-MP-Platform'], 'HarmonyOS')
  assert.equal(captured[3].extraHeaders['X-MP-Platform'], 'HarmonyOS')

  // 未登录请求不附带客户端设备上下文头。
  repo.token = ''
  await repo.get(['system', 'version'])
  assert.equal(captured[4].extraHeaders, undefined)
})
