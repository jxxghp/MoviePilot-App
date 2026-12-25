/** 站点管理主机回归，使用生产仓库、授权判断和页面方法。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import vm from 'node:vm'
import test from 'node:test'

const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME, '/Applications/DevEco-Studio.app/Contents/sdk']
  .filter(Boolean).flatMap(base => ['default/openharmony', 'openharmony', ''].map(part =>
    path.join(base, part, 'ets/build-tools/ets-loader/node_modules/typescript'))).find(dir => fs.existsSync(path.join(dir, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK')
const ts = createRequire(import.meta.url)(compiler)
const api = '../../harmony/commons/core_rust_bridge/src/main/ets/api/'
const page = fs.readFileSync(new URL('../../harmony/features/automation/src/main/ets/AutomationPages.ets', import.meta.url), 'utf8')

/** 从 ArkUI 组件提取非布局逻辑，传输和弹框由测试控制。 */
function load(name, require = () => ({}), bindings = {}) {
  const source = name === 'Page' ? 'exports.Page = class { ' + page.slice(page.indexOf('  aboutToAppear()',
    page.indexOf('export struct HarmonySitesPage')), page.indexOf('  /** 按当前卡片提供查看')) + '}'
    : fs.readFileSync(new URL(api + name + '.ets', import.meta.url), 'utf8')
  const compiled = ts.transpileModule(source, { reportDiagnostics: true,
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } })
  assert.equal(compiled.diagnostics?.length, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, require, AppStorage: { get: key => key !== 'mp_lite_edition' }, ...bindings })
  return exports
}
const storage = { JSON: { parse: JSON.parse, stringify: JSON.stringify, BigIntMode: { PARSE_AS_BIGINT: 1 } } }
const fields = load('SiteFormOptions')
const policy = load('SitePolicy', () => fields)
const editor = load('SiteEditor', () => storage)
const { MoviePilotRepository } = load('MoviePilotRepository', name => ({
  './SitePolicy': policy, './SiteEditor': editor, '@kit.ArkTS': storage,
  './HarmonyPermissions': load('HarmonyPermissions'),
})[name] ?? {})

/** 仅使用合成站点，保存与重置不经过外部网络。 */
function harness() {
  const calls = []
  const alerts = []
  const env = {
    SITE_MESSAGE: true, SITEDATA_REFRESH_INTERVAL: 6, SEARCH_RESOURCE_PAGES: 2, BROWSER_EMULATION: 'legacy',
    FLARESOLVERR_URL: null, SITE_USER_AGENT: null, OCR_HOST: '', COOKIECLOUD_ENABLE_LOCAL: false,
    COOKIECLOUD_HOST: 'old', COOKIECLOUD_KEY: null, COOKIECLOUD_AUTH_HEADER: 'keep',
    COOKIECLOUD_PASSWORD: 'fixture', COOKIECLOUD_INTERVAL: 1440, COOKIECLOUD_BLACKLIST: null, UNKNOWN: 'ignored',
  }
  const row = { id: 8, name: '合成站点', domain: 'test.invalid', url: 'https://test.invalid', note: { id: 123 },
    public: 1, pri: 3, timeout: null, limit_interval: 20, limit_count: 5, limit_seconds: 3,
    ua: null, apikey: 'fixture', cookie: null, token: null, rss: null, filter: '', downloader: '离线',
    is_active: true, proxy: 0, render: 1, extension: 'keep' }
  const state = { ok: true, detail: row, traffic: [{ updated_day: '2' }, { updated_day: '1' }] }
  /** 使用真实响应信封；业务失败仍返回 HTTP 200。 */
  function response(data, success = true) { return { status: 200, body: JSON.stringify({ success, data }) } }
  /** 记录每次写入的路径、参数与方法。 */
  function write(method, parts, body, slash = false) {
    calls.push([method, parts.join('/'), JSON.parse(body), slash])
    return response(null, state.ok)
  }
  const repo = Object.assign(Object.create(MoviePilotRepository.prototype), {
    nativePasskeySessionGeneration: 9, isSuperuser: true, siteIconCache: new Map([[8, 'icon']]),
    permissionState: { status: 'resolved', permissions: { manage: true, features: {} } },
    get: async (parts, query) => {
      const path = parts.join('/')
      calls.push(['GET', path, query])
      if (path === 'site/8') return response(state.detail)
      if (path === 'site') return response([row])
      if (path === 'site/userdata/latest') return response([])
      if (path === 'site/userdata/8') return response(state.traffic, state.traffic.length > 0)
      if (path === 'system/env') return response(env)
      return response(null, false)
    },
    downloadClients: async () => { throw new Error('offline') },
    putJson: async (...args) => write('PUT', ...args), postJson: async (...args) => write('POST', ...args),
  })
  const { Page } = load('Page', undefined, { ...fields, ...policy, ...editor, MoviePilotRepository: { shared: () => repo } })
  const view = Object.assign(new Page(), { owner: 9, policyVersion: 0, editVersion: 0, historyVersion: 0, listVersion: 0,
    saving: false, sites: [], getUIContext: () => ({ showAlertDialog: dialog => alerts.push(dialog) }) })
  return { view, repo, calls, alerts, row, env, state, writes: () => calls.filter(call => call[0] !== 'GET') }
}

test('详情不完整或身份变化时阻止提交，离线下载器、未知字段和空值保持原样', async () => {
  const { view, state, row, writes } = harness()
  for (const bad of [{ ...row, id: 1 }, { id: 8, name: row.name, is_active: true }, { ...row, cookie: 1 }, { ...row, pri: -1 }, null]) {
    state.detail = bad
    await view.startEditor(8, row.name)
    assert.equal(view.editor, null)
    await view.saveSiteForm()
    assert.equal(writes().length, 0)
  }
  state.detail = row
  await view.startEditor(8, row.name)
  assert.equal(view.clients[0].name, row.downloader)
  view.setField('pri', '0')
  state.detail = { ...row, token: 'changed' }
  await view.saveSiteForm()
  assert.match(view.editorError, /变化/)
  assert.equal(writes().length, 0)
  state.detail = row
  state.ok = false
  await view.saveSiteForm()
  assert.deepEqual(writes().at(-1), ['PUT', 'site', { ...row, pri: 0 }, true])
  assert.equal(view.showEditor, true)
  view.setFlag('limited', false)
  view.setField('apikey', '')
  state.ok = true
  await view.saveSiteForm()
  assert.deepEqual(writes().at(-1)[2], { ...row, pri: 0, limit_count: 0, limit_seconds: 0, limit_interval: 0, apikey: '' })
  assert.equal(view.showEditor, false)
  assert.equal(view.editor, null)
  assert.equal(view.sites.length, 1)
})

test('编辑省略空字段和凭据的站点，仅回写原字段和明确的修改', async () => {
  const { view, row, state, writes } = harness()
  state.detail = { id: 8, name: row.name, url: row.url, domain: row.domain, pri: 2, is_active: false, limit_count: 4, extension: 42 }
  await view.startEditor(8, row.name)
  assert.ok(view.editor)
  const draft = view.editor.initial
  assert.ok(!draft.switches.is_active && !draft.switches.proxy && !draft.switches.render && draft.limited)
  assert.equal(draft.values.cookie, '')
  assert.equal(draft.values.timeout, '')
  assert.equal(draft.values.limit_interval, '')
  view.setField('pri', '3')
  view.setField('downloader', 'Home')
  await view.saveSiteForm()
  assert.deepEqual(writes()[0], ['PUT', 'site', { ...state.detail, pri: 3, downloader: 'Home' }, true])
})

test('Lite 沿用站点信息并去掉浏览器专用字段', async t => {
  t.mock.method(MoviePilotRepository, 'isLiteEdition', () => true)
  const { view, row, writes } = harness()
  view.isLite = true
  assert.ok(!view.policyRows(false).some(([key]) => ['BROWSER_EMULATION', 'FLARESOLVERR_URL'].includes(key)))
  await view.startEditor(8, row.name)
  view.setField('pri', '0')
  await view.saveSiteForm()
  const { render, ...expected } = row
  assert.deepEqual(writes()[0][2], { ...expected, pri: 0 })
})

test('只填写地址创建成功，切换实例和关闭后晚到的详情均不能提交', async () => {
  const { view, repo, writes, row } = harness()
  await view.startEditor(0, '')
  view.setField('url', row.url)
  await view.saveSiteForm()
  const [method, path, payload, slash] = writes()[0]
  assert.deepEqual([method, path, payload.url, payload.pri, slash], ['POST', 'site', row.url, 0, true])
  for (const key of ['id', 'name', 'domain']) assert.ok(!(key in payload))
  const pending = view.startEditor(8, row.name)
  view.dismissEditor()
  await pending
  assert.equal(view.editor, null)
  await view.startEditor(8, row.name)
  repo.nativePasskeySessionGeneration++
  await view.saveSiteForm()
  assert.equal(writes().length, 1)
})

test('站点设置只提交变化字段，业务失败保留草稿，重试前跳过已成功项和联动隐藏项', async () => {
  const { view, env, writes, state } = harness()
  await view.openPolicy()
  assert.equal(Object.keys(view.policyValues).length, 14)
  assert.equal(view.policy.choices('BROWSER_EMULATION', 'browser').at(-1)[0], 'legacy')
  view.setPolicyValue('COOKIECLOUD_PASSWORD', '')
  view.setPolicyValue('COOKIECLOUD_INTERVAL', '0')
  view.setPolicyValue('FLARESOLVERR_URL', 'hidden')
  for (const bad of ['0', '-1', '', '1.5', '2147483648']) {
    view.setPolicyValue('SEARCH_RESOURCE_PAGES', bad)
    await view.savePolicy()
    assert.equal(writes().length, 0)
  }
  view.setPolicyValue('SEARCH_RESOURCE_PAGES', '4')
  state.ok = false
  await Promise.all([view.savePolicy(), view.savePolicy()])
  assert.equal(writes().length, 1)
  assert.deepEqual(writes()[0][2], { SEARCH_RESOURCE_PAGES: 4, COOKIECLOUD_PASSWORD: '', COOKIECLOUD_INTERVAL: 0 })
  assert.equal(view.showPolicy, true)
  env.COOKIECLOUD_INTERVAL = 0
  env.COOKIECLOUD_PASSWORD = ''
  env.SEARCH_RESOURCE_PAGES = 3
  await view.savePolicy()
  assert.match(view.policyNotice, /变化/)
  assert.equal(writes().length, 1)
  env.SEARCH_RESOURCE_PAGES = 2
  state.ok = true
  await view.savePolicy()
  assert.deepEqual(writes()[1], ['POST', 'system/env', { SEARCH_RESOURCE_PAGES: 4 }, false])
  assert.equal(view.showPolicy, false)
  assert.equal(Object.keys(view.policyValues).length, 0)
})

test('同步、重置仅限管理员，旧确认与重复点击不再触发请求', async () => {
  const { view, repo, writes, alerts, env } = harness()
  repo.isSuperuser = false
  await view.openPolicy()
  assert.equal(await repo.runSiteMaintenance(9, true), false)
  repo.isSuperuser = true
  env.SITE_MESSAGE = 1
  await view.openPolicy()
  assert.equal(view.policy, null)
  env.SITE_MESSAGE = false
  await view.openPolicy()
  await view.maintainSites(false)
  view.confirmSiteReset()
  alerts[0].primaryButton.action()
  await view.openPolicy()
  alerts[0].secondaryButton.action()
  assert.equal(writes().length, 1)
  view.confirmSiteReset()
  alerts[1].secondaryButton.action()
  alerts[1].secondaryButton.action()
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(writes().map(call => call[1]), ['site/cookiecloud', 'site/reset'])
  assert.equal(view.showPolicy, false)
  await view.openPolicy()
  view.setPolicyValue('SITE_MESSAGE', 'true')
  const pending = view.savePolicy()
  repo.nativePasskeySessionGeneration++
  await pending
  assert.equal(writes().length, 2)
  assert.equal(view.policy, null)
})

test('主动刷新先触发更新再读历史，失败时保留最近一次成功的结果', async () => {
  const { view, calls, state, row } = harness()
  await view.openSiteDetail(row)
  assert.equal(view.siteHistory[0].updatedDay, '1')
  assert.deepEqual({ ...calls[0][2] }, { page: '1', count: '90', latest_seeding_only: 'true' })
  state.traffic = []
  await view.refreshSelectedSiteData()
  assert.deepEqual(calls.slice(1).map(call => call[1]), ['site/userdata/8', 'site', 'site/userdata/latest', 'site/userdata/8'])
  assert.equal(calls[1][0], 'POST')
  assert.equal(view.siteHistory.length, 2)
  assert.match(view.detailNotice, /失败/)
})

test('站点列表出错时保留旧值，只有有效空列表才清空卡片', async () => {
  const { view, repo, row } = harness()
  await view.loadSites()
  assert.equal(view.sites[0].id, row.id)
  for (const bad of [[row, row], [{}], [{ ...row, id: '8' }], { success: false, data: [] }]) {
    repo.get = async () => ({ status: 200, body: JSON.stringify(bad) })
    await view.loadSites()
    assert.equal(view.listFailed, true)
    assert.equal(view.sites.length, 1)
  }
  repo.get = async () => ({ status: 200, body: '[]' })
  await view.loadSites()
  assert.equal(view.listFailed, false)
  assert.equal(view.sites.length, 0)
})

test('可展开 90 条历史，新站点恢复折叠，切换显示不篡改原始顺序', async () => {
  const { view, state, row } = harness()
  state.traffic = Array.from({ length: 90 }, (_, i) => ({ updated_day: String(i + 10) }))
  await view.openSiteDetail(row)
  assert.equal(view.recentHistoryRecords().length, 10)
  view.historyExpanded = true
  assert.equal(view.recentHistoryRecords().length, 90)
  assert.equal(view.recentHistoryRecords()[0].updatedDay, '99')
  assert.equal(view.siteHistory[0].updatedDay, '10')
  await view.openSiteDetail(row)
  assert.equal(view.recentHistoryRecords().length, 10)
})
