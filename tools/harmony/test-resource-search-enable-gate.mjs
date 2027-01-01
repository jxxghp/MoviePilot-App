/** 编译执行真实鸿蒙 MoviePilotRepository 策略解析/同步逻辑并校验各页面源码接线，确保后端 APP_RESOURCE_SEARCH_ENABLE 开关门控生效且向后兼容旧后端。 */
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

/** 读取当前仓库中用于验证开关行为的源码。 */
function read(relative) {
  return fs.readFileSync(path.join(root, relative), 'utf8')
}

const repoSource = read('harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets')
const permissionSource = read('harmony/commons/core_rust_bridge/src/main/ets/api/HarmonyPermissions.ets')
const compiledRepo = ts.transpileModule(repoSource, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiledRepo.diagnostics?.length ?? 0, 0, 'MoviePilotRepository.ets 应无 TypeScript 诊断错误')
const compiledPermissions = ts.transpileModule(permissionSource, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiledPermissions.diagnostics?.length ?? 0, 0, 'HarmonyPermissions.ets 应无 TypeScript 诊断错误')
const fieldContract = {}
vm.runInNewContext(ts.transpileModule(read('harmony/commons/core_rust_bridge/src/main/ets/api/SystemField.ets'), {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
}).outputText, { exports: fieldContract })
const permissionContract = {}
vm.runInNewContext(compiledPermissions.outputText, { exports: permissionContract, JSON, Object, Array, String })

/** 在隔离的会话与存储中运行真实仓库。 */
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
    evaluatePermissionsJson: (raw, isSuperuser) => {
      if (isSuperuser) return JSON.stringify({ discovery: true, search: true, subscribe: true, manage: true, library: true, agent: true, admin: true, features: {} })
      const parsed = JSON.parse(raw)
      return JSON.stringify({
        discovery: parsed.discovery ?? true,
        search: parsed.search ?? true,
        subscribe: parsed.subscribe ?? true,
        manage: parsed.manage ?? false,
        library: parsed.library ?? false,
        agent: parsed.agent ?? false,
        admin: false,
        features: parsed.features ?? {},
      })
    },
  }
  const huks = {
    shared: () => ({
      /** 撤销代次由认证专项验证，此处只提供业务方法需要的安全存储接口。 */
      invalidateAuthWrites() {},
      loadString: async () => '',
      saveString: async () => {},
      saveWidgetSnapshot: async () => {},
    }),
  }
  const cfAccess = {
    shared: () => ({
      hydrateOrigin: async () => {},
      getAccessTokenForUrl: () => '',
    }),
  }
  /** 替换系统网络，不替换被测仓库的业务开关与请求规划。 */
  class StubTransport {
    /** 此夹具不发送真实网络请求。 */
    setBaseUrl() {}
    /** 认证代次本身由 Transport 专项验证。 */
    setSessionToken() {}
    /** 本用例不依赖证书配置。 */
    setAllowSelfSigned() {}
    /** 不持有真实 Cookie。 */
    clearCookies() {}
    /** 令预热路径按尚未取得资源 Cookie 处理。 */
    hasCookie() { return false }
    /** 默认响应仅用于未被业务夹具覆盖的请求。 */
    async execute() { return { status: 200, body: '{}' } }
  }
  vm.runInNewContext(compiledRepo.outputText, {
    exports,
    AppStorage,
    Date,
    require: moduleName => {
      if (moduleName.endsWith('/SystemField')) return fieldContract
      if (moduleName.endsWith('/RustCoreBridge')) return { RustCoreBridge: rust }
      if (moduleName.endsWith('/HarmonyPermissions')) return permissionContract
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
  return {
    repo,
    MoviePilotRepository: exports.MoviePilotRepository,
    parseResourceSearchEnable: exports.parseResourceSearchEnable,
    parseMusicEnable: exports.parseMusicEnable,
    storage,
  }
}

test('parseResourceSearchEnable：缺省/null/undefined/空串及真值均默认 true，仅显式禁用值返回 false', () => {
  const { parseResourceSearchEnable } = createRepoHarness(async () => ({ status: 200, body: '{}' }))

  assert.equal(parseResourceSearchEnable(null), true)
  assert.equal(parseResourceSearchEnable({}), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: null }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: undefined }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: '' }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: '   ' }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: true }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 1 }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'true' }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: '1' }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'yes' }), true)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'on' }), true)

  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: false }), false)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 0 }), false)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'false' }), false)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'FALSE' }), false)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: ' 0 ' }), false)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'no' }), false)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'NO' }), false)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'off' }), false)
  assert.equal(parseResourceSearchEnable({ APP_RESOURCE_SEARCH_ENABLE: 'OFF' }), false)
})

test('fetchGlobalAgentPolicy 与 clearSession：正确解析并同步 AppStorage，错误保持默认 true，登出/切服复位为 true 且拦截过期响应', async () => {
  let nextResp = { status: 200, body: JSON.stringify({ success: true, data: { AI_AGENT_ENABLE: true } }) }
  const { repo, MoviePilotRepository, storage } = createRepoHarness(async () => nextResp)
  const key = MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE

  // 初始默认值为 true
  assert.equal(storage.get(key), true)

  // 1. 旧后端缺省字段 -> true
  let policy = await repo.fetchGlobalAgentPolicy()
  assert.equal(policy?.resourceSearchEnable, true)
  assert.equal(storage.get(key), true)

  // 2. null 与空串 -> true
  nextResp = { status: 200, body: JSON.stringify({ success: true, data: { APP_RESOURCE_SEARCH_ENABLE: null } }) }
  policy = await repo.fetchGlobalAgentPolicy()
  assert.equal(policy?.resourceSearchEnable, true)
  assert.equal(storage.get(key), true)

  nextResp = { status: 200, body: JSON.stringify({ success: true, data: { APP_RESOURCE_SEARCH_ENABLE: '' } }) }
  policy = await repo.fetchGlobalAgentPolicy()
  assert.equal(policy?.resourceSearchEnable, true)
  assert.equal(storage.get(key), true)

  // 3. 显式 true -> true
  nextResp = { status: 200, body: JSON.stringify({ success: true, data: { APP_RESOURCE_SEARCH_ENABLE: true } }) }
  policy = await repo.fetchGlobalAgentPolicy()
  assert.equal(policy?.resourceSearchEnable, true)
  assert.equal(storage.get(key), true)

  // 4. 显式 false / 0 / "false" -> false
  for (const val of [false, 0, 'false']) {
    nextResp = { status: 200, body: JSON.stringify({ success: true, data: { APP_RESOURCE_SEARCH_ENABLE: val } }) }
    policy = await repo.fetchGlobalAgentPolicy()
    assert.equal(policy?.resourceSearchEnable, false)
    assert.equal(storage.get(key), false)
  }

  // 5. clearSession 重置为 true
  repo.clearSession()
  assert.equal(storage.get(key), true)

  // 6. 非 2xx / 网络错误时保持默认 true
  repo.setAuthToken('token-2')
  nextResp = { status: 500, body: '' }
  policy = await repo.fetchGlobalAgentPolicy()
  assert.equal(policy, null)
  assert.equal(storage.get(key), true)

  // 7. 切服/登出导致在途旧响应返回 false 时必须被丢弃，不得污染新会话
  let resolveSlow
  repo.get = () => new Promise(resolve => { resolveSlow = resolve })
  const inflight = repo.fetchGlobalAgentPolicy()
  repo.configureServer('https://other.local', false)
  assert.equal(storage.get(key), true)
  resolveSlow({ status: 200, body: JSON.stringify({ success: true, data: { APP_RESOURCE_SEARCH_ENABLE: false } }) })
  const staleResult = await inflight
  assert.equal(staleResult, null)
  assert.equal(storage.get(key), true)
})

test('fetchDashboardStats：资源搜索禁用时跳过 dashboard/downloader 请求，启用时正常拉取下载器速率', async () => {
  const requestedPaths = []
  const { repo, MoviePilotRepository, storage } = createRepoHarness(async segments => {
    const joined = segments.join('/')
    requestedPaths.push(joined)
    if (joined === 'dashboard/downloader') {
      return {
        status: 200,
        body: JSON.stringify({
          download_speed: 2048,
          upload_speed: 1024,
          download_size: 4096,
          upload_size: 512,
        }),
      }
    }
    return { status: 200, body: '{}' }
  })
  const key = MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE

  // 未完成授权时不请求数据，只有下载管理权限时不顺带读取其他统计。
  await repo.fetchDashboardStats()
  assert.deepEqual(requestedPaths, [])
  repo.permissionState = permissionContract.parseHarmonyPermissions('{"manage":true,"features":{"manage.history":false}}', false)
  // 默认启用：拉取 dashboard/downloader
  let stats = await repo.fetchDashboardStats()
  assert.deepEqual(requestedPaths, ['dashboard/downloader'])
  assert.equal(stats.downloadSpeed, 2048)
  assert.equal(stats.uploadSpeed, 1024)

  // AppStorage 关闭时：自动跳过 dashboard/downloader
  requestedPaths.length = 0
  storage.set(key, false)
  stats = await repo.fetchDashboardStats()
  assert.ok(!requestedPaths.includes('dashboard/downloader'))
  assert.equal(stats.downloadSpeed, 0)
  assert.equal(stats.uploadSpeed, 0)
  assert.equal(stats.downloadSize, 0)
  assert.equal(stats.uploadSize, 0)

  // 显式传参 false 同样跳过，传参 true 正常请求
  requestedPaths.length = 0
  storage.set(key, true)
  stats = await repo.fetchDashboardStats(false)
  assert.ok(!requestedPaths.includes('dashboard/downloader'))
  assert.equal(stats.downloadSpeed, 0)

  requestedPaths.length = 0
  stats = await repo.fetchDashboardStats(true)
  assert.ok(requestedPaths.includes('dashboard/downloader'))
  assert.equal(stats.downloadSpeed, 2048)
})

// 严格读取必须区分接口失败和合法空集合；只断言长度以兼容 VM 返回数组。
test('小组件严格读取拒绝失败或格式错误的接口，同时接受真实空数组', async () => {
  let response = { status: 503, body: '{"detail":"unavailable"}' }
  const { repo } = createRepoHarness(async () => response)

  await assert.rejects(repo.fetchDownloads(true), /HTTP 503/)
  await assert.rejects(repo.fetchTransferHistory(1, 20, undefined, true), /HTTP 503/)
  await assert.rejects(repo.fetchSubscriptions(true), /HTTP 503/)

  response = { status: 200, body: '{"detail":"not a list"}' }
  await assert.rejects(repo.fetchDownloads(true), /响应格式无效/)
  await assert.rejects(repo.fetchTransferHistory(1, 20, undefined, true), /响应格式无效/)
  await assert.rejects(repo.fetchSubscriptions(true), /响应格式无效/)

  response = { status: 200, body: '[]' }
  assert.equal(Array.from(await repo.fetchDownloads(true)).length, 0)
  assert.equal(Array.from(await repo.fetchTransferHistory(1, 20, undefined, true)).length, 0)
  assert.equal(Array.from(await repo.fetchSubscriptions(true)).length, 0)
})

test('小组件严格仪表盘读取验证所有关键响应后才返回统计快照', async () => {
  let failingPath = ''
  const { repo } = createRepoHarness(async segments => {
    const joined = segments.join('/')
    if (joined === failingPath) return { status: 503, body: '{}' }
    const bodies = {
      'dashboard/statistic': '{"success":true,"data":{"movie_count":3,"tv_count":4}}',
      'dashboard/storage': '{"success":true,"data":{"used_storage":20,"total_storage":100}}',
      'dashboard/downloader': '{"success":true,"data":{"download_speed":5}}',
      'dashboard/memory': '[10,12.5]',
      'dashboard/transfer': '[]',
      'dashboard/schedule': '[]',
    }
    return { status: 200, body: bodies[joined] ?? '{}' }
  })

  const stats = await repo.fetchDashboardStats(undefined, true)
  assert.equal(stats.movieCount, 3)
  assert.equal(stats.tvCount, 4)
  for (const path of ['dashboard/statistic', 'dashboard/storage', 'dashboard/downloader',
    'dashboard/memory', 'dashboard/transfer', 'dashboard/schedule']) {
    failingPath = path
    await assert.rejects(repo.fetchDashboardStats(undefined, true), /HTTP 503/)
  }
})

test('hydrateSession：只把有效 user/current 权限解析为 resolved，错误响应保持 fail-closed', async () => {
  let body = JSON.stringify({
    id: 7, name: 'member', is_superuser: false,
    permissions: { discovery: true, search: false, subscribe: true, manage: true, features: { 'workflow.run': false } },
  })
  const { repo } = createRepoHarness(async () => ({ status: 200, body }))
  await repo.hydrateSession()
  assert.equal(repo.permissionState.status, 'resolved')
  assert.equal(repo.permissionState.permissions.search, false)
  assert.equal(repo.permissionState.permissions.manage, true)
  body = '{'
  await repo.hydrateSession()
  assert.equal(repo.permissionState.status, 'error')
})

test('切换到音乐订阅时按音乐范围读取站点，返回常规列表后恢复完整目录', async () => {
  const requests = []
  const { repo } = createRepoHarness(async (segments, query, trailingSlash) => {
    if (segments[1] !== 'userdata') requests.push([segments.join('/'), query?.media_type, trailingSlash])
    return { status: 200, body: JSON.stringify({ success: true, data: [] }) }
  })
  await repo.fetchSites(true)
  await repo.fetchSites(false)
  assert.deepEqual(requests, [['site/rss', 'music', false], ['site', undefined, true]])
})

test('关键词资源搜索采用独立读超时，区分有效空回执和失败', async () => {
  const calls = []
  let payload = { status: 200, body: '{"success":false,"message":"未搜索到任何资源"}' }
  const { repo } = createRepoHarness(async (parts, query, _slash, _headers, timeout) => {
    calls.push([parts.join('/'), query.keyword, query.sites, timeout])
    return payload
  })
  assert.equal((await repo.searchSiteResources('长搜索', [3])).length, 0)
  assert.deepEqual(calls, [['search/title', '长搜索', '3', 90000]])
  payload = { status: 503, body: '{}' }
  await assert.rejects(repo.searchSiteResources('长搜索', [3]), /资源搜索失败/)
})

test('源码接线约束：根壳路由/深链、更多页、仪表盘、媒体详情、订阅管理、系统设置与智能助手均受 resourceSearchEnable 门控', () => {
  const indexSrc = read('harmony/entry/src/main/ets/pages/Index.ets')
  const navSrc = read('harmony/commons/design_system/src/main/ets/components/CinematicSurfaces.ets')
  const moreSrc = read('harmony/features/dashboard/src/main/ets/MoreHubPage.ets')
  const dashboardSrc = read('harmony/features/dashboard/src/main/ets/DashboardPages.ets')
  const mediaDetailSrc = read('harmony/features/media/src/main/ets/MediaDetailPage.ets')
  const mediaServerDetailSrc = read('harmony/features/media/src/main/ets/MediaServerDetailPage.ets')
  const editorSrc = read('harmony/features/subscribe/src/main/ets/HarmonySubscribeEditorSheet.ets')
  const subscribeSrc = read('harmony/features/subscribe/src/main/ets/SubscribePages.ets')
  const settingsSrc = read('harmony/features/settings/src/main/ets/SettingsPages.ets')
  const agentSrc = read('harmony/features/agent/src/main/ets/AgentChatPage.ets')

  // 1. Index.ets 路由、深链、响应式退栈与复位
  assert.match(indexSrc, /@StorageProp\(MoviePilotRepository\.KEY_APP_RESOURCE_SEARCH_ENABLE\)\s+@Watch\('onResourceSearchPolicyChanged'\)\s+resourceSearchEnable:\s*boolean\s*=\s*true/)
  assert.match(indexSrc, /isResourceSearchRoute\(route:\s*string\)[\s\S]*?'resources'[\s\S]*?'sites'[\s\S]*?'downloads'/)
  assert.match(indexSrc, /private pushRoute\(route:\s*string\):\s*void\s*\{[\s\S]*?harmonyRouteDeniedReason\(policyRoute, this\.permissionState, this\.resourceSearchEnable, this\.musicEnabled\)[\s\S]*?this\.showPermissionToast\(denied\)/)
  assert.match(indexSrc, /else if \(kind === 'resources'\)\s*\{\s*if \(this\.resourceSearchEnable\)/)
  assert.match(indexSrc, /else if \(kind === 'downloads'\)\s*\{\s*if \(this\.resourceSearchEnable\)/)
  assert.match(indexSrc, /else if \(kind === 'sites'\)\s*\{\s*if \(this\.resourceSearchEnable\)/)
  assert.match(indexSrc, /else if \(this\.currentRoute\(\) === 'resources'\)\s*\{\s*if \(this\.resourceSearchEnable\)\s*\{\s*HarmonyResourceSearchPage/)
  assert.match(indexSrc, /else if \(this\.currentRoute\(\) === 'downloads'\)\s*\{\s*if \(this\.resourceSearchEnable\)\s*\{\s*HarmonyDownloadsPage/)
  assert.match(indexSrc, /else if \(this\.currentRoute\(\) === 'sites'\)\s*\{\s*if \(this\.resourceSearchEnable\)\s*\{\s*HarmonySitesPage/)

  // 1a. 权限未授予时不挂载会发起请求的 Discover/Subscribe 页；登录 hydrate 回写根状态。
  assert.match(indexSrc, /if \(this\.canUsePermissionCategory\('discovery'\)\)\s*\{\s*HarmonyDiscoverPage/)
  assert.match(indexSrc, /if \(this\.canUsePermissionCategory\('subscribe'\)\)\s*\{\s*HarmonySubscriptionsPage/)
  assert.match(indexSrc, /repo\.hydrateSession\(\)\.then\(\(\) =>\s*\{\s*this\.syncRootSessionFromRepository\(result\);/)
  assert.match(indexSrc, /private syncRootSessionFromRepository\(result: MpLoginResult\): void/)
  assert.match(indexSrc, /normalizedDiagnosticSection\(String\(obj\['section'\] \?\? 'check'\)\)/)
  assert.match(indexSrc, /DIAGNOSTIC_SECTIONS: string\[\] = \['check', 'schedulers', 'logs', 'words', 'recognize', 'network'\]/)
  assert.match(indexSrc, /onFallbackToLegacy:[\s\S]*?this\.pushRoute\('plugins'\)/)
  assert.match(indexSrc, /source\.trim\(\)\.toLowerCase\(\) === 'music' && !this\.musicEnabled/)

  // 1b. 导航只展示当前权限允许的发现、订阅和搜索入口。
  assert.match(navSrc, /@Prop canDiscover: boolean = true/)
  assert.match(navSrc, /@Prop canSubscribe: boolean = true/)
  assert.match(navSrc, /@Prop canSearch: boolean = true/)
  assert.match(navSrc, /private visibleTabs\(\): HarmonyMainTab\[\]/)
  assert.match(navSrc, /if \(this\.canSearch\) \{\s*Stack\(\{ alignContent: Alignment\.Center \}\)/)

  // 2. MoreHubPage.ets 合并为资源与整理 / 系统与扩展两组，隐藏站点资源、下载管理与站点管理，保留文件管理与整理历史
  assert.match(moreSrc, /@StorageProp\(MoviePilotRepository\.KEY_APP_RESOURCE_SEARCH_ENABLE\)\s+resourceSearchEnable:\s*boolean\s*=\s*true/)
  assert.match(moreSrc, /private mediaEntries\(\):[\s\S]*?if \(this\.resourceSearchEnable && this\.canSearch\)[\s\S]*?routeId:\s*'resources'[\s\S]*?if \(this\.resourceSearchEnable\)[\s\S]*?routeId:\s*'downloads'[\s\S]*?routeId:\s*'history'[\s\S]*?routeId:\s*'files'/)
  assert.match(moreSrc, /private systemExtensionEntries\(\):[\s\S]*?const canSites = this\.resourceSearchEnable &&[\s\S]*?routeId:\s*'sites'/)

  // 3. MediaDetailPage.ets 隐藏搜索资源、搜索本季、搜本集
  assert.match(mediaDetailSrc, /if \(this\.canSearch && this\.resourceSearchEnable\)\s*\{[\s\S]*?Text\('搜索资源'\)/)
  assert.match(mediaDetailSrc, /if \(this\.canSearch && this\.resourceSearchEnable\)\s*\{[\s\S]*?Text\('搜索本季'\)/)
  assert.match(mediaDetailSrc, /else if \(this\.canSearch && this\.resourceSearchEnable\)\s*\{[\s\S]*?Text\('搜本集'\)/)

  // 4. MediaServerDetailPage.ets 隐藏搜索资源按钮与搜索关键词输入框
  assert.match(mediaServerDetailSrc, /@StorageProp\(MoviePilotRepository\.KEY_APP_RESOURCE_SEARCH_ENABLE\)\s+resourceSearchEnable:\s*boolean\s*=\s*true/)
  assert.match(mediaServerDetailSrc, /if \(this\.canSearch && this\.resourceSearchEnable\)\s*\{\s*HarmonyFormInputRow\(\{\s*label:\s*'搜索关键词'/)
  assert.match(mediaServerDetailSrc, /if \(this\.canSearch && this\.resourceSearchEnable\)\s*\{[\s\S]*?Text\('搜索资源'\)/)

  // 5. SubscribePages.ets 隐藏立即搜索、跳过站点与下载器请求、隐藏搜索/站点/下载与保存表单项并保留原字段值
  assert.match(subscribeSrc, /@StorageProp\(MoviePilotRepository\.KEY_APP_RESOURCE_SEARCH_ENABLE\)\s+resourceSearchEnable:\s*boolean\s*=\s*true/)
  assert.match(subscribeSrc, /if \(!this\.resourceSearchEnable \|\| this\.searchingSubId !== -1\)/)
  assert.match(subscribeSrc, /if \(this\.resourceSearchEnable\)\s*\{\s*MenuItem\(\{\s*content:\s*'立即搜索'\s*\}\)/)
  assert.match(subscribeSrc, /HarmonySubscribeEditorSheet\(\{\s*item: this\.editingSub/)
  assert.match(editorSrc, /@StorageProp\(MoviePilotRepository\.KEY_APP_RESOURCE_SEARCH_ENABLE\)\s+resourceSearchEnable:/)
  assert.match(editorSrc, /if \(this\.resourceSearchEnable\)\s*\{\s*const sites = await repo\.fetchSites\(this\.item\.type === '音乐'\);[^}]*repo\.fetchDownloaders\(\)/)
  assert.match(editorSrc, /this\.resourceSearchEnable \? '搜索与集数范围' : '集数范围'/)
  assert.match(editorSrc, /if \(this\.resourceSearchEnable\)\s*\{\s*HarmonyFormSectionHeader\(\{\s*title:\s*'下载与保存'\s*\}\)[\s\S]*?Text\('下载器'\)[\s\S]*?kind:\s*'downloader'[\s\S]*?HarmonyFormInputRow\(\{[\s\S]*?label:\s*'保存路径'/)
  assert.match(editorSrc, /title: this\.resourceSearchEnable \? '站点与优先级规则' : '优先级规则'/)
  assert.match(editorSrc, /if \(this\.resourceSearchEnable\)\s*\{\s*Row\(\)\s*\{\s*Text\('订阅站点'\)/)
  assert.match(editorSrc, /if \(this\.resourceSearchEnable && this\.item\.type !== '音乐'\)\s*\{[\s\S]*?Text\('使用 IMDB ID 精确搜索'\)[\s\S]*?if \(this\.resourceSearchEnable\)[\s\S]*?HarmonyFormToggleRow\(\{\s*label: '自定义搜索间隔'[\s\S]*?label: '搜索间隔（小时）'/)
  assert.match(editorSrc, /interval: this\.resourceSearchEnable \? Number\(this\.edInterval \?\? 0\) : \(this\.item\.interval \?\? 0\)/)
  for (const field of ['keyword', 'savePath', 'downloader', 'sites', 'searchImdbid']) {
    assert.match(editorSrc, new RegExp(field + ': this\\.resourceSearchEnable \\? this\\.ed[^:]+: .*this\\.item\\.' + field))
  }

  // 6. SettingsPages.ets 跳过站点与下载器请求、隐藏站点管理/订阅与搜索/下载器/权限项/站点资源更新卡，并拦截弹窗与 CRUD 入口
  assert.match(settingsSrc, /@StorageProp\(MoviePilotRepository\.KEY_APP_RESOURCE_SEARCH_ENABLE\)/)
  assert.match(settingsSrc, /repo\.fetchDashboardStats\(this\.resourceSearchEnable\)/)
  assert.match(settingsSrc, /this\.resourceSearchEnable \? repo\.fetchSites\(\) : Promise\.resolve<MpSiteItem\[\]>\(\[\]\)/)
  assert.match(settingsSrc, /this\.loadDownloaders\(\),/)
  assert.match(settingsSrc, /private async loadDownloaders\(\)[^]*?if \(!this\.resourceSearchEnable \|\| !this\.isSuperuser\) \{ return; \}[^]*?await repo\.fetchDownloaders\(\)/)
  assert.match(settingsSrc, /this\.showDownloadersSheet = false;[\s\S]*?if \(this\.showCrudEditor && this\.crudKind === 'downloader'\)\s*\{\s*this\.showCrudEditor = false;/)
  assert.match(settingsSrc, /private openDownloadersSheet\(\):\s*void\s*\{\s*if \(this\.resourceSearchEnable === false\)\s*\{\s*return;\s*\}\s*this\.downloaderError = '';\s*this\.showDownloadersSheet = true;\s*\}/)
  assert.match(settingsSrc, /private openServiceCrud\(kind:\s*string,\s*item:\s*MpServiceConfig \| null\):\s*void\s*\{\s*if \(kind === 'downloader' && this\.resourceSearchEnable === false\)\s*\{\s*return;\s*\}/)
  assert.match(settingsSrc, /if \(this\.resourceSearchEnable && u\.permSearch !== false\)\s*\{\s*labels\.push\('搜索'\);\s*\}/)
  assert.match(settingsSrc, /private async openSubscribeSearchSettings\(\):\s*Promise<void>\s*\{\s*if \(this\.resourceSearchEnable === false\)\s*\{\s*return;\s*\}/)
  assert.match(settingsSrc, /ForEach\(userCategories\.filter\(\(item: string\[\]\) => item\[0\] !== 'search' \|\| this\.resourceSearchEnable\)/)
  assert.match(settingsSrc, /feature\[0\] !== 'search\.resource' \|\| this\.resourceSearchEnable/)
  assert.match(settingsSrc, /if \(this\.resourceSearchEnable\)\s*\{\s*this\.serverUpdateVersionRow\(\s*'认证资源'/)
  assert.match(settingsSrc, /if \(this\.resourceSearchEnable\)\s*\{\s*HarmonySettingsRow\(\{\s*title:\s*this\.settingsText\('订阅与搜索'\)/)
  assert.match(settingsSrc, /if \(this\.resourceSearchEnable\)\s*\{\s*HarmonySettingsRow\(\{\s*title:\s*this\.settingsText\('下载器'\)[\s\S]*?onTap:\s*\(\)\s*=>\s*\{\s*this\.openDownloadersSheet\(\);\s*\}[\s\S]*?Divider\(\)/)

  // 7. DashboardPages.ets 隐藏下载器统计卡、跳过下载器速率请求并在模块定制弹窗隐藏下载器条目同时保留持久化配置
  assert.match(dashboardSrc, /@StorageProp\(MoviePilotRepository\.KEY_APP_RESOURCE_SEARCH_ENABLE\)\s+@Watch\('onResourceSearchPolicyChanged'\)\s+resourceSearchEnable:\s*boolean\s*=\s*true/)
  assert.match(dashboardSrc, /repo\.fetchDashboardStats\(false\)/)
  assert.match(dashboardSrc, /this\.rateMonitor\.update\(this\.dashboardVisible && this\.appForeground, this\.resourceSearchEnable && this\.canDownload && enabled/)
  assert.match(dashboardSrc, /private isDashboardModuleVisible\(modId:\s*string\):\s*boolean\s*\{[\s\S]*?if \(modId === 'media_stats'\) \{ return this\.canLibrary; \}[\s\S]*?return this\.canHistory;[\s\S]*?if \(modId === 'downloader'\) \{ return this\.resourceSearchEnable && this\.canDownload; \}/)
  assert.match(dashboardSrc, /\} else if \(modId === 'downloader' && this\.resourceSearchEnable && this\.canDownload\)\s*\{/)
  assert.match(dashboardSrc, /modulesSheetBuilder\(\)[\s\S]*?ForEach\(this\.visibleDashboardModules\(\)/)
  assert.match(dashboardSrc, /private moveVisibleModule\(modId:\s*string,\s*delta:\s*number\):\s*void/)
  assert.match(dashboardSrc, /private toggleModuleById\(modId:\s*string,\s*enabled:\s*boolean\):\s*void/)

  // 8. AgentChatPage.ets 切换快捷指令与空态副标题文案
  assert.match(agentSrc, /@StorageProp\(MoviePilotRepository\.KEY_APP_RESOURCE_SEARCH_ENABLE\)\s+resourceSearchEnable:\s*boolean\s*=\s*true/)
  assert.match(agentSrc, /currentQuickSkills\(\):\s*string\[\][\s\S]*?if \(this\.resourceSearchEnable\)/)
  assert.match(agentSrc, /this\.resourceSearchEnable[\s\S]*?'检索资源、创建订阅、管理站点、识别文件与排查下载任务'[\s\S]*?'创建订阅、识别文件、查询媒体库与排查整理任务'/)
})

/** 共享策略解析默认开启；关闭后音乐请求不进入 transport，登出后复原。 */
test('MUSIC_ENABLE 默认开启，显式关闭后隔离音乐请求并保持影视可用', async () => {
  let payload = { success: true, data: {} };
  const { repo, MoviePilotRepository, parseMusicEnable, storage } = createRepoHarness(async () => ({ status: 200, body: JSON.stringify(payload) }));
  for (const value of [undefined, null, '', 'unknown', true, 1]) assert.equal(parseMusicEnable({ MUSIC_ENABLE: value }), true);
  for (const value of [false, 0, 'false', 'OFF', 'no']) assert.equal(parseMusicEnable({ MUSIC_ENABLE: value }), false);
  assert.equal(MoviePilotRepository.isMusicEnabled(), true);
  payload = { success: true, data: { MUSIC_ENABLE: false } };
  await repo.fetchGlobalAgentPolicy();
  assert.equal(storage.get(MoviePilotRepository.KEY_MUSIC_ENABLE), false);
  assert.equal(MoviePilotRepository.allowsMediaType('音乐'), false);
  assert.equal(MoviePilotRepository.allowsMediaType('电影'), true);
  assert.equal(MoviePilotRepository.allowsMediaSource('musicbrainz'), false);
  assert.equal(MoviePilotRepository.allowsMediaSource('douban'), true);
  let requests = 0;
  repo.transport.execute = async () => { requests++; return { status: 200, body: '{}' }; };
  delete repo.get;
  assert.equal((await repo.get(['music', 'album', 'fixture'])).status, 403);
  assert.equal((await repo.postJson(['mediaserver', 'stream-info', 'music'], '{}')).status, 403);
  assert.equal((await repo.getMultiQuery(['media', 'search'], [['type', 'media'], ['type', 'music']])).status, 403);
  assert.equal((await repo.get(['mediaserver', 'items'], { item_type: 'MusicAlbum' })).status, 403);
  assert.equal((await repo.postJson(['subscribe'], '{"type":"音乐"}')).status, 403);
  assert.equal((await repo.postJsonQuery(['transfer', 'manual'], {}, '{"media_source":"musicbrainz"}')).status, 403);
  assert.equal((await repo.putJson(['subscribe', '1'], '{"type":"音乐"}')).status, 403);
  assert.equal(requests, 0);
  assert.equal((await repo.get(['discover', 'tmdb_movies'])).status, 200);
  assert.equal(requests, 1);
  assert.equal((await repo.postJson(['system', 'setting'], '{"type":"音乐","media_source":"musicbrainz"}')).status, 200);
  assert.equal(requests, 2);
  repo.clearSession();
  assert.equal(MoviePilotRepository.isMusicEnabled(), true);
});

test('实时速率仅允许拥有下载管理权限且开启策略的用户，独立拒绝错型、失败和负数', async () => {
  let count = 0
  let reply = { status: 200, body: '{"success":true,"data":{"download_speed":0,"upload_speed":42,"download_size":12}}' }
  const { repo, storage, MoviePilotRepository } = createRepoHarness(async path => {
    assert.equal(path.join('/'), 'dashboard/downloader')
    ++count
    return reply
  })
  assert.equal(await repo.fetchDownloaderSample(), null)
  repo.permissionState = permissionContract.parseHarmonyPermissions('{"manage":true,"features":{"manage.downloading":false}}', false)
  assert.equal(await repo.fetchDownloaderSample(), null)
  repo.permissionState.permissions.features['manage.downloading'] = true
  storage.set(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, false)
  assert.equal(await repo.fetchDownloaderSample(), null)
  assert.equal(count, 0)
  storage.set(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, true)
  assert.deepEqual({ ...await repo.fetchDownloaderSample() }, { down: 0, up: 42, downloaded: 12, uploaded: undefined })
  for (const value of [-1, null, false, '', '23', {}, []]) {
    reply.body = JSON.stringify({ download_speed: value, upload_speed: 8 })
    const sample = await repo.fetchDownloaderSample()
    assert.equal(sample.down, undefined)
    assert.equal(sample.up, 8)
  }
  reply.body = '{"success":false,"data":{"download_speed":1}}'
  assert.equal(await repo.fetchDownloaderSample(), null)
  reply = { status: 503, body: '{"download_speed":1}' }
  assert.equal(await repo.fetchDownloaderSample(), null)
})

test('速率轮询前后台与多窗口切换、失败恢复、迟到回写及权限撤销', async () => {
  const first = {}, second = {}, timers = new Map(), pending = []
  const { repo, storage, MoviePilotRepository } = createRepoHarness(() => new Promise(resolve => pending.push(resolve)))
  repo.isSuperuser = true
  repo.permissionState = permissionContract.parseHarmonyPermissions('{}', true)
  repo.setAgentApplicationForeground(first, true)
  repo.setAgentApplicationForeground(second, true)
  repo.setAgentApplicationForeground(first, false)
  assert.equal(storage.get(MoviePilotRepository.KEY_DASHBOARD_FOREGROUND), true)
  repo.setAgentApplicationForeground(second, false)
  assert.equal(storage.get(MoviePilotRepository.KEY_DASHBOARD_FOREGROUND), false)
  const exports = {}
  const monitor = ts.transpileModule(read('harmony/features/dashboard/src/main/ets/DownloaderMonitor.ets'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(monitor.diagnostics?.length, 0)
  vm.runInNewContext(monitor.outputText, {
    exports, require: () => ({ MoviePilotRepository }),
    setTimeout(callback, delay) { assert.equal(delay, 5000); timers.set(1, callback); return 1 },
    clearTimeout(id) { timers.delete(id) },
  })
  const controller = new exports.DownloaderMonitor()
  let current
  const publish = reading => { current = reading }
  /** 不用真实时间，手动推进一次到期的采样。 */
  function tick() { const callback = timers.get(1); timers.delete(1); callback() }
  /** 完成当前指定的服务器读数，等待异步回写。 */
  async function reply(data) {
    pending.shift()({ status: 200, body: JSON.stringify(data) })
    await new Promise(complete => setImmediate(complete))
  }
  controller.update(true, true, publish)
  controller.update(true, true, publish)
  assert.equal(pending.length, 1)
  assert.equal(timers.size, 0)
  await reply({ download_speed: 33, upload_speed: 44 })
  assert.equal(current.downStatus, '')
  tick()
  await reply({ upload_speed: 0 })
  assert.equal(current.down, 33)
  assert.equal(current.downStatus, '更新失败')
  assert.equal(current.up, 0)
  assert.equal(current.upStatus, '')
  controller.update(false, true, publish)
  assert.equal(current.downStatus, '数据待更新')
  assert.equal(timers.size, 0)
  controller.update(true, true, publish)
  await reply({ download_speed: 50, upload_speed: 20 })
  assert.equal(current.downStatus, '')
  tick()
  repo.setAuthToken('next-test')
  repo.permissionState = permissionContract.parseHarmonyPermissions('{}', true)
  controller.update(true, true, publish)
  await reply({ download_speed: 99 })
  assert.equal(current.down, undefined)
  assert.equal(timers.size, 0)
  controller.update(true, false, publish)
  await reply({ download_speed: 100 })
  assert.equal(current.down, undefined)
  assert.equal(timers.size, 0)
})

test('已有点击回调在实例禁用后不能获取站点、搜索资源、查询下载或触发任务', async () => {
  const { repo, MoviePilotRepository, storage } = createRepoHarness(async () => assert.fail('不应发出请求'))
  storage.set(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, false)
  repo.postJson = async () => assert.fail('不应提交任务')
  assert.equal((await repo.fetchSites()).length, 0)
  assert.equal((await repo.fetchDownloads(true)).length, 0)
  assert.equal((await repo.fetchCachedResources()).length, 0)
  assert.equal((await repo.searchSiteResources('x')).length, 0)
  assert.equal((await repo.streamSearchSiteResources('x')).length, 0)
  assert.equal(await repo.pushDownload({}), false)
  assert.equal((await repo.searchSubscription(3, 'example')).ok, false)
  assert.equal((await repo.runSchedulerResult('subscribe_search')).ok, false)
  repo.get = async () => ({ status: 200, body: JSON.stringify(['cookiecloud', 'transfer', 'sitedata_refresh',
    'agent_heartbeat', 'subscribe_search', 'subscribe_calendar_cache', 'mediaserver_sync'].map(id => ({ id }))) })
  assert.deepEqual(Array.from(await repo.fetchSchedulers(), row => row.id), ['subscribe_calendar_cache', 'mediaserver_sync'])
})

test('APP_AGENT_ENABLE 独立于模型开关，旧服务保留设置，失败或过期响应不重开入口', async () => {
  let data = { AI_AGENT_ENABLE: false }
  const { repo, MoviePilotRepository, storage } = createRepoHarness(async () => ({
    status: 200, body: JSON.stringify({ success: true, data }),
  }))
  const key = MoviePilotRepository.KEY_APP_AGENT_ENABLE
  assert.equal(storage.get(key), false)
  repo.permissionState = permissionContract.parseHarmonyPermissions('{"agent":false}', false)
  data = { APP_AGENT_ENABLE: true, AI_AGENT_ENABLE: true }
  assert.equal((await repo.fetchGlobalAgentPolicy()).enabled, false)
  assert.equal(storage.get(key), false)
  repo.permissionState.permissions.agent = true
  data = { AI_AGENT_ENABLE: false }
  assert.equal((await repo.fetchGlobalAgentPolicy()).enabled, false)
  assert.equal(storage.get(key), true)
  data = { APP_EDITION: 'lite', APP_AGENT_ENABLE: true, AI_AGENT_ENABLE: true }
  assert.equal((await repo.fetchGlobalAgentPolicy()).enabled, false)
  assert.equal(storage.get(key), false)
  assert.equal(storage.get(MoviePilotRepository.KEY_LITE_EDITION), true)
  data = { APP_AGENT_ENABLE: true, AI_AGENT_ENABLE: true, AI_AGENT_HIDE_ENTRY: true }
  assert.equal((await repo.fetchGlobalAgentPolicy()).enabled, true)
  assert.equal(storage.get(MoviePilotRepository.KEY_LITE_EDITION), false)
  assert.equal(storage.get(key), true)
  const fresh = repo.get
  let release
  repo.get = () => new Promise(resolve => { release = resolve })
  const stale = repo.fetchGlobalAgentPolicy()
  repo.get = fresh
  for (const off of [false, 'false', ' OFF ', 0]) {
    data = { APP_AGENT_ENABLE: off, AI_AGENT_ENABLE: true }
    assert.equal((await repo.fetchGlobalAgentPolicy()).enabled, false)
    assert.equal(storage.get(key), false)
  }
  release({ status: 200, body: JSON.stringify({ success: true, data: { APP_AGENT_ENABLE: true } }) })
  assert.equal((await stale).enabled, false)
  assert.equal(storage.get(key), false)
  for (const body of ['invalid', '{"success":false,"data":{}}', '{"success":true,"data":null}']) {
    repo.get = async () => ({ status: 200, body })
    assert.equal(await repo.fetchGlobalAgentPolicy(), null)
    assert.equal(storage.get(key), false)
  }
  repo.get = fresh
  data = { APP_AGENT_ENABLE: true, AI_AGENT_ENABLE: false }
  assert.equal((await repo.fetchGlobalAgentPolicy()).enabled, false)
  assert.equal(storage.get(key), true)
  repo.clearSession()
  assert.equal(storage.get(key), false)
})

test('关闭对应能力时仅过滤站点认证及相关消息，保留其他手动提醒、订阅和更新消息', () => {
  const source = read('harmony/features/dashboard/src/main/ets/DashboardPages.ets')
  const start = source.indexOf('  private messageTabs()')
  const end = source.indexOf('  private async loadMessages(', start)
  assert.ok(start > 0 && end > start)
  const output = ts.transpileModule('export class Inbox { ' + source.slice(start, end) + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  const exports = {}
  vm.runInNewContext(output.outputText, { exports })
  const messages = [
    { category: '手动处理', title: 'MoviePilot用户认证', text: '用户认证失败，站点相关功能将无法使用！' },
    { category: '系统', title: 'MoviePilot用户认证成功', text: '使用站点：示例' },
    { category: '站点' }, { category: '资源下载' }, { category: '智能体' },
    { category: '手动处理', title: '用户认证', text: '请重新登录' },
    { category: '系统', title: '应用更新', text: '已下载更新' }, { category: '订阅' },
  ]
  const inbox = Object.assign(new exports.Inbox(), { messageTabIndex: 0, messages, resourceSearchEnable: false, appAgentEnabled: false })
  assert.deepEqual(inbox.filteredMessages(), messages.slice(5))
  inbox.appAgentEnabled = true
  assert.deepEqual(inbox.filteredMessages(), messages.slice(4))
  inbox.resourceSearchEnable = true
  assert.deepEqual(inbox.filteredMessages(), messages)
})

/** 隔离执行系统检查的真实排队、进度、状态筛选与单项复测代码。 */
function diagnosticsPage(MoviePilotRepository) {
  const source = read('harmony/features/dashboard/src/main/ets/DashboardPages.ets')
  const start = source.indexOf('  private onHealthPolicyChanged()')
  const end = source.indexOf('  private async fetchStructuredLogs(', start)
  assert.ok(start > 0 && end > start)
  const code = ts.transpileModule('export class Diagnostics { ' + source.slice(start, end) + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  const exports = {}
  vm.runInNewContext(code.outputText, { exports, MoviePilotRepository })
  return Object.assign(new exports.Diagnostics(), {
    initialSection: 'check', healthGeneration: 0, isCheckingHealth: false, healthModules: [], disposed: false,
    resourceSearchEnable: MoviePilotRepository.isResourceSearchEnabled(),
  })
}

const resourceModuleIds = ['IndexerModule', 'SubtitleModule', 'FilterModule', 'QbittorrentModule', 'RtorrentModule', 'TransmissionModule']

test('关闭资源功能后不列举、不检测站点模块，保留媒体信息及自定义模块，开启后可重新检查', async () => {
  const ids = [...resourceModuleIds, 'FileManagerModule', 'TheMovieDbModule', 'UnknownModule']
  const calls = []
  const { repo, MoviePilotRepository, storage } = createRepoHarness(async path => {
    if (path[1] === 'modulelist') return { status: 200, body: JSON.stringify({ success: true, data: {
      modules: ids.map(id => ({ id, name_i18n: 'Localized name' })),
    } }) }
    calls.push(path[2])
    return { status: 200, body: '{"success":true}' }
  })
  storage.set(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, false)
  const view = diagnosticsPage(MoviePilotRepository)
  await view.runHealthCheck()
  assert.deepEqual(calls, ids.slice(-3))
  assert.equal(view.healthCountByState('ok'), 3)
  assert.equal(view.healthProgress, 1)
  for (const id of resourceModuleIds) {
    await view.retestSingleModule(id)
    assert.equal((await repo.testSystemModule(id)).state, 'disabled')
  }
  assert.equal(calls.length, 3)
  storage.set(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, true)
  await view.runHealthCheck()
  assert.deepEqual(calls.slice(3), ids)
  assert.equal(view.healthCountByState('ok'), ids.length)
})

test('检测途中关闭站点资源，剔除旧结果和在途模块后继续检查下一项且进度正确', async () => {
  let release, started
  const pending = new Promise(resolve => { started = resolve })
  const calls = []
  const { MoviePilotRepository, storage } = createRepoHarness(async path => {
    if (path[1] === 'modulelist') return { status: 200, body: JSON.stringify({ modules:
      ['FilterModule', 'RedisModule', 'IndexerModule', 'SubtitleModule', 'TheTvDbModule'].map(id => ({ id })) }) }
    calls.push(path[2])
    if (path[2] === 'IndexerModule') {
      started()
      return new Promise(resolve => { release = resolve })
    }
    return { status: 200, body: '{"success":true}' }
  })
  const view = diagnosticsPage(MoviePilotRepository)
  const run = view.runHealthCheck()
  await pending
  storage.set(MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, false)
  view.resourceSearchEnable = false
  view.onHealthPolicyChanged()
  assert.equal(view.healthProgress, 0.5)
  release({ status: 200, body: '{"success":false,"message":"late"}' })
  await run
  assert.deepEqual(calls, ['FilterModule', 'RedisModule', 'IndexerModule', 'TheTvDbModule'])
  assert.deepEqual(Array.from(view.filteredHealthModules(), row => row.id), ['RedisModule', 'TheTvDbModule'])
  assert.equal(view.healthCountByState('failed'), 0)
  assert.equal(view.healthProgress, 1)
  assert.equal(view.isCheckingHealth, false)
})
