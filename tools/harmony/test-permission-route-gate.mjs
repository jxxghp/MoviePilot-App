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
    discovery: true, search: true, subscribe: true, manage: false, admin: false, features: {}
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
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('calendar')), JSON.stringify({ category: 'subscribe' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('explore')), JSON.stringify({ category: 'discovery' }))
  assert.equal(JSON.stringify(exports.harmonyRouteRequirement('plugins')), JSON.stringify({ category: 'admin' }))
  assert.equal(exports.harmonyRouteRequirement('tab'), undefined)
})
