/** 编译并执行 HarmonyOS 权限状态与路由门禁，覆盖共享 Rust 合同的默认值、错误闭锁和深链共用映射。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdk = process.env.DEVECO_SDK_HOME || process.env.HOS_SDK_HOME || '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk'
const ts = require(path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'))
const source = fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/api/HarmonyPermissions.ets'), 'utf8')
const indexSource = fs.readFileSync(path.join(root,
  'harmony/entry/src/main/ets/pages/Index.ets'), 'utf8')
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)
const exports = {}
vm.runInNewContext(compiled.outputText, { exports, JSON, Object, Array, String })

const resolved = (permissions, superuser = false) =>
  exports.parseHarmonyPermissions(JSON.stringify(permissions), superuser, true)

test('普通用户沿用共享默认值，admin 不能由权限 JSON 提权', () => {
  const state = resolved({})
  assert.equal(state.status, 'resolved')
  assert.equal(JSON.stringify(state.permissions), JSON.stringify({
    discovery: true, search: true, subscribe: true, manage: false, library: false, agent: false, admin: false, features: {}
  }))
  assert.equal(exports.harmonyPermissionAllows(state, { category: 'discovery' }), true)
  assert.equal(exports.harmonyPermissionAllows(state, { category: 'manage' }), false)
  assert.equal(exports.harmonyPermissionAllows(state, { category: 'admin' }), false)
  assert.equal(exports.harmonyPermissionAllows(state, { category: 'admin', feature: 'x' }), false)
})

test('显式 false 与 feature false 收窄权限，非布尔值拒绝而非 truthy 放行', () => {
  const state = resolved({ search: false, manage: true, features: { 'search.resource': false, ok: true } })
  assert.equal(state.status, 'resolved')
  assert.equal(exports.harmonyPermissionAllows(state, { category: 'search' }), false)
  assert.equal(exports.harmonyPermissionAllows(state, { category: 'manage' }), true)
  assert.equal(exports.harmonyPermissionAllows(state, { category: 'manage', feature: 'search.resource' }), false)
  assert.equal(exports.harmonyPermissionAllows(state, { category: 'manage', feature: 'ok' }), true)

  const malformed = resolved({ search: 'true' })
  assert.equal(malformed.status, 'error')
  assert.equal(exports.harmonyPermissionAllows(malformed, { category: 'search' }), false)
})

test('缺失响应、无效 JSON 与未完成状态均闭锁路由', () => {
  assert.equal(exports.parseHarmonyPermissions('', false, true).status, 'error')
  assert.equal(exports.parseHarmonyPermissions('{', false, true).status, 'error')
  assert.equal(exports.parseHarmonyPermissions('{}', false, false).status, 'error')
  assert.equal(exports.harmonyPermissionAllows(exports.harmonyPermissionsUnknown(), { category: 'discovery' }), false)
  assert.equal(exports.harmonyPermissionAllows(exports.harmonyPermissionsLoading(), { category: 'discovery' }), false)
  assert.match(exports.harmonyRouteDeniedReason('resources', exports.harmonyPermissionsLoading()), /尚未完成验证/)
})

test('管理员由已验证身份统一放行；系统开关先于用户权限生效', () => {
  const admin = resolved({ discovery: false, search: false, subscribe: false, manage: false }, true)
  for (const route of ['resources', 'downloads', 'files', 'workflows', 'plugins', 'diag_network', 'explore']) {
    assert.equal(exports.harmonyRouteDeniedReason(route, admin), '')
  }
  assert.match(exports.harmonyRouteDeniedReason('resources', admin, false), /关闭 APP 资源搜索/)
  assert.match(exports.harmonyRouteDeniedReason('music', admin, true, false), /关闭音乐/)
})

test('路由分类与 Android/iOS 一致，管理、搜索、订阅和发现入口分别收敛', () => {
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('downloads')), JSON.stringify({ category: 'manage' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('workflows')), JSON.stringify({ category: 'manage' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('resources')), JSON.stringify({ category: 'search' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('calendar')), JSON.stringify({ category: 'subscribe', feature: 'subscribe.calendar' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('explore')), JSON.stringify({ category: 'discovery' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('plugins')), JSON.stringify({ category: 'admin' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('diagnostics')), JSON.stringify({ category: 'admin' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('diag_unregistered')), JSON.stringify({ category: 'admin' }))
  assert.match(exports.harmonyRouteDeniedReason('diag_unregistered', resolved({})), /管理员权限/)
  assert.equal(exports.harmonyRouteRequirement('tab'), undefined)
})

/** 从生产页面提取实际类方法，让深链与路由检查执行真实 Harmony 代码。 */
function extractIndexMethod(name) {
  const start = indexSource.search(new RegExp(`^  private ${name}\\(`, 'm'))
  assert.ok(start >= 0, `未找到实际 Index 方法 ${name}`)
  const end = indexSource.indexOf('\n  }', start)
  assert.ok(end >= 0, `未找到实际 Index 方法结尾 ${name}`)
  return indexSource.slice(start, end + 4)
}

const compiledIndexMethods = ts.transpileModule(
  `export class IndexHarness { ${[
    'applyDeepLinkJson', 'deepLinkDeniedReason', 'canUsePermissionCategory', 'libraryTab', 'settingsTab', 'permissionRouteName',
    'normalizeNavigationForPermissions', 'pushRoute', 'switchTab', 'popRoute', 'snapshotTabRoutes',
    'restoreTabRoutes', 'deniedSavedRoute', 'clearSessionNavigation', 'rememberFileLocation', 'currentRoute',
    'discardCurrentTabRoutes', 'restoreSavedTabRoutes',
  ].map(extractIndexMethod).join('\n')} }`,
  { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true },
)
assert.equal(compiledIndexMethods.diagnostics?.length ?? 0, 0)

/** 切换 HarmonyOS 宽屏侧栏后，返回键应继续弹出当前 Tab 原有的二级路由。 */
test('切换主 Tab 保持各自的二级路由和返回顺序', () => {
  const indexExports = {}
  const released = []
  vm.runInNewContext(compiledIndexMethods.outputText, {
    exports: indexExports,
    harmonyRouteDeniedReason: exports.harmonyRouteDeniedReason,
    HarmonyMediaZoomStore: {
      resetActiveInteraction: () => {}, bindPendingToRoute: () => {},
      releaseRoute: key => released.push(key), clear: () => released.push('all'),
    },
    MAIN_TAB_ORDER: ['discover', 'subscribe', 'dashboard', 'more'],
  })
  const seenTabs = []
  const page = Object.assign(new indexExports.IndexHarness(), {
    selectedTab: 'discover',
    tabRouteStates: new Map(),
    permissionState: resolved({ discovery: true, subscribe: true }, true),
    resourceSearchEnable: true,
    musicEnabled: true,
    exploreSource: 'tmdb_movies',
    routeStack: ['explore', 'detail'],
    routeZoomKeys: ['explore-key', 'detail-key'],
    mediaZoomSeq: 10,
    tabsController: { changeIndex: index => seenTabs.push(index) },
    showPermissionToast: message => assert.fail(message),
  })
  page.switchTab('subscribe')
  assert.deepEqual(Array.from(page.routeStack), [])
  page.pushRoute('calendar')
  page.switchTab('discover')
  assert.deepEqual(Array.from(page.routeStack), ['explore', 'detail'])
  assert.deepEqual(Array.from(page.routeZoomKeys), ['explore-key', 'detail-key'])
  page.popRoute()
  assert.deepEqual(Array.from(page.routeStack), ['explore'])
  assert.deepEqual(released, ['detail-key'])
  page.switchTab('subscribe')
  assert.deepEqual(Array.from(page.routeStack), ['calendar'])
  assert.deepEqual(seenTabs, [1, 0, 1])
  page.applyDeepLinkJson(JSON.stringify({ kind: 'dashboard' }))
  assert.equal(page.selectedTab, 'dashboard')
  assert.deepEqual(Array.from(page.routeStack), [])
  page.switchTab('subscribe')
  assert.deepEqual(Array.from(page.routeStack), ['calendar'])
  page.clearSessionNavigation()
  page.switchTab('discover')
  assert.deepEqual(Array.from(page.routeStack), [])
  assert.deepEqual(released, ['detail-key', 'all'])
})

/** 文件目录按 Tab 与已提交的入口区分，恢复时保留远端目录标识并重新检查权限。 */
test('恢复文件目录时保留实例和目录标识，权限撤回会丢弃缓存入口', () => {
  const indexExports = {}
  const released = []
  vm.runInNewContext(compiledIndexMethods.outputText, {
    exports: indexExports,
    harmonyRouteDeniedReason: exports.harmonyRouteDeniedReason,
    HarmonyMediaZoomStore: {
      resetActiveInteraction: () => {}, releaseRoute: key => released.push(key),
    },
    MAIN_TAB_ORDER: ['discover', 'subscribe', 'dashboard', 'more'],
  })
  const page = Object.assign(new indexExports.IndexHarness(), {
    selectedTab: 'more',
    tabRouteStates: new Map(),
    permissionState: resolved({ manage: true }),
    resourceSearchEnable: true,
    musicEnabled: true,
    exploreSource: 'tmdb_movies',
    routeStack: [],
    routeZoomKeys: [],
    mediaZoomSeq: 0,
    fileOpenSequence: 0,
    tabsController: { changeIndex: () => {} },
    showPermissionToast: message => assert.fail(message),
  })
  page.pushRoute('files')
  const request = page.fileOpenRequest
  const folders = [{ type: 'dir', storage: '115:account-b', path: '/shows/series/', fileId: 'folder-81' }]
  page.rememberFileLocation(request, '115:account-b', '/shows/series/', folders)
  page.switchTab('discover')
  page.rememberFileLocation(request, 'local', '/stale/', [])
  page.switchTab('more')
  const restored = JSON.parse(page.fileOpenRequest)
  assert.equal(restored.storage, '115:account-b')
  assert.equal(restored.path, '/shows/series/')
  assert.deepEqual(restored.directories, folders)
  page.switchTab('discover')
  page.permissionState = resolved({ manage: false })
  page.switchTab('more')
  assert.deepEqual(Array.from(page.routeStack), [])
  assert.equal(page.fileOpenRequest, '')
  assert.deepEqual(released, ['zoom_1'])
})

test('实际深链映射复用路由 RBAC，systemSettings 和所有诊断分区都要求管理员', () => {
  const indexExports = {}
  vm.runInNewContext(compiledIndexMethods.outputText, {
    exports: indexExports,
    harmonyRouteDeniedReason: exports.harmonyRouteDeniedReason,
    HarmonyMediaZoomStore: { clear: () => {} },
  })
  const page = Object.assign(new indexExports.IndexHarness(), {
    permissionState: resolved({ discovery: true, search: true, subscribe: false, manage: true }),
    resourceSearchEnable: true,
    musicEnabled: false,
  })
  assert.match(page.deepLinkDeniedReason('subscribeCommunity'), /无订阅管理权限/)
  assert.match(page.deepLinkDeniedReason('systemSettings'), /无管理员权限/)
  assert.match(page.deepLinkDeniedReason('diagnostics'), /无管理员权限/)
  assert.match(page.deepLinkDeniedReason('explore', 'music'), /关闭音乐功能/)
  assert.equal(page.deepLinkDeniedReason('explore', 'tmdb_movies'), '')
})

test('实际 pushRoute 拒绝越权并向用户反馈，功能开关拒绝也保留导航栈', () => {
  const indexExports = {}
  const released = []
  vm.runInNewContext(compiledIndexMethods.outputText, {
    exports: indexExports,
    harmonyRouteDeniedReason: exports.harmonyRouteDeniedReason,
    HarmonyMediaZoomStore: { bindPendingToRoute: () => {}, releaseRoute: key => released.push(key) },
  })
  const notices = []
  const page = Object.assign(new indexExports.IndexHarness(), {
    permissionState: resolved({ discovery: true, search: false, subscribe: true, manage: false }),
    resourceSearchEnable: false,
    musicEnabled: true,
    exploreSource: 'tmdb_movies',
    routeStack: ['dashboard_detail'],
    routeZoomKeys: ['existing'],
    fileOpenSequence: 0,
    mediaZoomSeq: 0,
    showPermissionToast: message => notices.push(message),
  })
  page.pushRoute('plugins')
  assert.deepEqual(Array.from(page.routeStack), ['dashboard_detail'])
  assert.match(notices.at(-1), /无管理员权限/)
  page.pushRoute('resources')
  assert.deepEqual(Array.from(page.routeStack), ['dashboard_detail'])
  assert.match(notices.at(-1), /关闭 APP 资源搜索功能/)
  page.pushRoute('explore')
  assert.deepEqual(Array.from(page.routeStack), ['dashboard_detail', 'explore'])
})

test('被拒绝的实际深链不修改路由、文件打开请求或插件待处理动作', () => {
  const indexExports = {}
  vm.runInNewContext(compiledIndexMethods.outputText, {
    exports: indexExports,
    harmonyRouteDeniedReason: exports.harmonyRouteDeniedReason,
    HarmonyMediaZoomStore: { clear: () => {}, bindPendingToRoute: () => {} },
  })
  const notices = []
  const page = Object.assign(new indexExports.IndexHarness(), {
    permissionState: resolved({ discovery: true, search: true, subscribe: true, manage: false }),
    resourceSearchEnable: true,
    musicEnabled: true,
    exploreSource: 'tmdb_movies',
    routeStack: ['detail'],
    routeZoomKeys: ['detail-zoom'],
    fileOpenRequest: 'existing-file-request',
    fileOpenSequence: 8,
    mediaZoomSeq: 3,
    showPermissionToast: message => notices.push(message),
  })
  page.applyDeepLinkJson(JSON.stringify({ kind: 'files', storage: 'private', path: '/secret' }))
  assert.deepEqual(Array.from(page.routeStack), ['detail'])
  assert.equal(page.fileOpenRequest, 'existing-file-request')
  assert.equal(page.fileOpenSequence, 8)
  assert.match(notices.at(-1), /无下载与文件整理权限/)
  page.applyDeepLinkJson(JSON.stringify({ kind: 'pluginDetail', plugin_id: 'private-plugin' }))
  assert.deepEqual(Array.from(page.routeStack), ['detail'])
  assert.equal(notices.length, 2)
})

test('管理员系统设置与用户深链保留受 admin 门禁的路由身份供后续权限重验', () => {
  const indexExports = {}
  const settingsRequests = []
  vm.runInNewContext(compiledIndexMethods.outputText, {
    exports: indexExports,
    harmonyRouteDeniedReason: exports.harmonyRouteDeniedReason,
    HarmonyMediaZoomStore: { resetActiveInteraction: () => {}, releaseRoute: () => {}, bindPendingToRoute: () => {} },
    AppStorage: { setOrCreate: (key, value) => settingsRequests.push([key, value]) },
  })
  const page = Object.assign(new indexExports.IndexHarness(), {
    permissionState: resolved({}, true),
    isSuperuser: true,
    resourceSearchEnable: true,
    musicEnabled: true,
    exploreSource: 'tmdb_movies',
    routeStack: ['detail'],
    routeZoomKeys: ['old-zoom'],
    mediaZoomSeq: 0,
    showPermissionToast: () => {},
  })
  page.applyDeepLinkJson(JSON.stringify({ kind: 'systemSettings' }))
  assert.deepEqual(Array.from(page.routeStack), ['systemSettings'])
  assert.equal(page.routeZoomKeys.length, page.routeStack.length)
  page.applyDeepLinkJson(JSON.stringify({ kind: 'users' }))
  assert.deepEqual(Array.from(page.routeStack), ['users'])
  const expected = [['mp_open_settings_sheet', 'system'], ['mp_open_settings_sheet', 'users']]
  assert.deepEqual(settingsRequests, expected)
  page.permissionState = resolved({ manage: true })
  page.isSuperuser = false
  page.applyDeepLinkJson(JSON.stringify({ kind: 'systemSettings' }))
  page.applyDeepLinkJson(JSON.stringify({ kind: 'settings', sub: 'system' }))
  assert.deepEqual(settingsRequests, expected)
  assert.deepEqual(Array.from(page.routeStack), ['users'])
})

test('权限刷新检查整个导航返回栈，不能从允许的子页返回已失权父页', () => {
  const indexExports = {}
  const released = []
  vm.runInNewContext(compiledIndexMethods.outputText, {
    exports: indexExports,
    harmonyRouteDeniedReason: exports.harmonyRouteDeniedReason,
    HarmonyMediaZoomStore: { resetActiveInteraction: () => {}, releaseRoute: key => released.push(key) },
  })
  const notices = []
  const page = Object.assign(new indexExports.IndexHarness(), {
    permissionState: resolved({ discovery: true, search: true, subscribe: true, manage: false }),
    resourceSearchEnable: true,
    musicEnabled: true,
    exploreSource: 'tmdb_movies',
    selectedTab: 'dashboard',
    routeStack: ['files', 'detail'],
    routeZoomKeys: ['file-zoom', 'detail-zoom'],
    showPermissionToast: message => notices.push(message),
  })
  page.normalizeNavigationForPermissions()
  assert.deepEqual(Array.from(page.routeStack), [])
  assert.deepEqual(Array.from(page.routeZoomKeys), [])
  assert.deepEqual(released, ['file-zoom', 'detail-zoom'])
  assert.match(notices[0], /无下载与文件整理权限/)
})

/** 分类关闭优先于功能项，订阅子项关闭不影响库与助手。 */
test('媒体库、助手、广场与日历分别检查', () => {
  const viewer = resolved({ library: true })
  assert.equal(exports.harmonyPermissionAllows(viewer, { category: 'subscribe' }), false)
  assert.equal(exports.harmonyPermissionAllows(viewer, { category: 'search' }), false)
  const member = resolved({ library: true, agent: false, discovery: false, subscribe: true,
    features: { 'subscribe.calendar': false, 'subscribe.share': false } })
  for (const route of ['media_library', 'mediaserver_detail']) {
    assert.equal(exports.harmonyRouteDeniedReason(route, member), '')
    assert.notEqual(exports.harmonyRouteDeniedReason(route, resolved({ discovery: true })), '')
  }
  for (const route of ['calendar', 'subscribe_square', 'agent']) {
    assert.notEqual(exports.harmonyRouteDeniedReason(route, member), '')
    assert.equal(exports.harmonyRouteDeniedReason(route, resolved({ subscribe: true, agent: true })), '')
  }
})
