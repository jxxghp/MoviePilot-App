/** 下载器和媒体服务器合同回归，执行 HarmonyOS 仓库的真实解析、更新与删除实现。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
    path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
  ]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)
const source = fs.readFileSync(path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'), 'utf8')
/** 以 Node 原始数字源实现系统 JSON 边界；此替身不等同于 Harmony 真机 API 验证。 */
function parseNative(raw) {
  return JSON.parse(raw, (_key, value, context) => typeof value === 'number' && Number.isInteger(value)
    && !Number.isSafeInteger(value) && /^-?\d+$/.test(context.source) ? BigInt(context.source) : value)
}

/** 模拟官方 API 的大整数数字字面量输出，而不是把它改成字符串。 */
function stringifyNative(value) {
  return JSON.stringify(value, (_key, item) => typeof item === 'bigint' ? JSON.rawJSON(item.toString()) : item)
}

/** 仅执行 TypeScript 转译，不绕过最终 HAP 编译中的 ArkTS 类型检查。 */
function compile(source) {
  const compiled = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  return compiled.outputText
}

const compiled = compile(source)
const pageSource = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/SettingsPages.ets'), 'utf8')

/** 载入实际页面逻辑，保留选择器和编辑器之间的状态交互。 */
function settingsPage({ repo, exports }) {
  const names = ['loadDownloaders', 'openServiceCrud', 'loadDownloaderStorages', 'mappingReference', 'mappingChoices',
    'updateMapping', 'removeMapping', 'validDownloaderDraft', 'duplicateDownloader', 'saveCrud', 'executeDeleteItem',
    'confirmDeleteItem', 'onResourceSearchPolicyChanged', 'loadMediaServers', 'changeServerType', 'loadServerLibraries',
    'visibleServers', 'toggleServerLibrary', 'serverLibraryIDs', 'validServerDraft', 'onMusicPolicyChanged']
  const methods = names.map(name => {
    const start = pageSource.split('\n').find(line => line.startsWith('  private ' + name + '(') || line.startsWith('  private async ' + name + '('))
    assert.ok(start, name)
    const at = pageSource.indexOf(start)
    return pageSource.slice(at, pageSource.indexOf('\n  }', at) + 4)
  })
  const result = {}
  vm.runInNewContext(compile('exports.Page = class { ' + methods.join('\n') + ' }'),
    { ...exports, exports: result, MoviePilotRepository: { shared: () => repo } })
  repo.fetchStorageCatalog = async () => [{ type: 'local', name: '本地' }, { type: 'smb', name: 'SMB' }]
  return Object.assign(new result.Page(), { isSuperuser: true, resourceSearchEnable: true, downloadersLoadSequence: 0,
    mediaSequence: 0, librarySequence: 0, musicEnabled: true, downloadersRevision: 0, mappingRevision: 0, storages: [{ id: 'smb-A', type: 'smb', name: '家庭' }],
    loadSettingsSummary: async () => {}, crudSaving: false, showCrudEditor: false })
}

/** 提供成功封套，所有读写走仓库生产实现。 */
function harness(initial) {
  const exports = {}
  const appState = new Map()
  vm.runInNewContext(compiled, { exports, AppStorage: { get: key => appState.get(key) },
    require: name => name === '@kit.ArkTS' ? { JSON: { parse: parseNative, stringify: stringifyNative, BigIntMode: { PARSE_AS_BIGINT: 1 } } } : {} })
  const repo = Object.create(exports.MoviePilotRepository.prototype)
  repo.nativePasskeySessionGeneration = 11
  repo.isSuperuser = true
  let rows = initial
  const writes = []
  repo.get = async segments => response({ value: rows })
  repo.postJson = async (segments, body) => { writes.push(parseNative(body)); return response(null) }
  return { repo, writes, exports, read: () => rows, replace: value => { rows = value }, appState }
}

/** 合成明确的成功响应。 */
function response(data) { return { status: 200, body: stringifyNative({ success: true, data }) } }

/** 构造编辑器预期的完整下载选项。 */
function options(values = {}) {
  return { category: false, sequentail: false, forceResume: false, firstLastPiece: false,
    incompleteFilesExt: true, renamePartialFiles: true, mappings: [], ...values }
}

/** 构造连接信息，下载选项在具体用例中填写。 */
function config(row) {
  return { name: row.name, type: row.type, host: 'http://demo.test', username: '', password: '', apikey: '', playHost: '',
    enabled: row.enabled, isDefault: row.default, rawJson: JSON.stringify(row), downloader: options() }
}

test('兼容 Web 的类型专属选项默认值、存储身份与 Windows 路径校验', () => {
  const { exports } = harness([])
  const parsed = exports.downloaderOptions({ type: 'qbittorrent', config: { sequentail: true },
    path_mapping: [['account-SMB-a:/one:two', 'D:\\downloads']] })
  assert.equal(parsed.incompleteFilesExt, true)
  assert.equal(parsed.renamePartialFiles, true)
  assert.equal(parsed.sequentail, true)
  assert.deepEqual(JSON.parse(JSON.stringify(parsed.mappings[0])), { prefix: 'account-SMB-a:', path: '/one:two', destination: 'D:\\downloads' })
  assert.equal(exports.validDownloaderMapping(parsed.mappings[0]), true)
  assert.equal(exports.validDownloaderMapping({ prefix: 'SMB:', path: 'D:\\one', destination: '/downloads' }), false)
  assert.throws(() => exports.downloaderOptions({ type: 'qbittorrent', config: { category: 'false' } }))
  assert.throws(() => exports.downloaderOptions({ type: 'qbittorrent', path_mapping: [['/source']] }))
})

test('编辑保留扩展快照并对齐 qBittorrent 和 Transmission 默认、专属字段与路径回写', async () => {
  const original = { name: 'Old', type: 'qbittorrent', enabled: true, default: true, extension: 29,
    config: { host: 'http://old.test', custom: { retain: true }, category: true, sequentail: false, apikey: 'key' },
    path_mapping: [['account-SMB-a:/one:two', 'D:\\downloads']] }
  const { repo, writes } = harness([original])
  const owner = repo.settingsSessionGeneration()
  const item = { ...config(original), name: 'Renamed', isDefault: true,
    downloader: options({ category: true, sequentail: true, forceResume: true, firstLastPiece: true, incompleteFilesExt: false,
      mappings: [{ prefix: 'account-SMB-a:', path: '/one:two', destination: 'D:\\downloads' }] }) }
  assert.equal(await repo.saveDownloader(item, 'Old', owner), true)
  let saved = writes[0][0]
  assert.equal(saved.name, 'Renamed')
  assert.equal(saved.config.custom.retain, true)
  assert.equal(saved.config.sequentail, true)
  assert.equal(saved.config.force_resume, true)
  assert.equal(saved.config.incomplete_files_ext, false)
  assert.equal(saved.config.apikey, '')
  assert.equal(saved.extension, 29)
  assert.deepEqual(saved.path_mapping, [['account-SMB-a:/one:two', 'D:\\downloads']])

  const originalJson = JSON.stringify(saved)
  const tr = { ...item, name: 'Renamed', type: 'transmission', isDefault: false, rawJson: originalJson,
    downloader: options({ renamePartialFiles: false, mappings: [] }) }
  repo.get = async () => response({ value: [saved] })
  assert.equal(await repo.saveDownloader(tr, 'Renamed', owner), true)
  saved = writes[1][0]
  assert.equal(saved.config.custom.retain, true)
  assert.equal(saved.config.rename_partial_files, false)
  for (const key of ['category', 'sequentail', 'force_resume', 'first_last_piece', 'incomplete_files_ext', 'apikey']) {
    assert.equal(Object.hasOwn(saved.config, key), false)
  }
  assert.deepEqual(saved.path_mapping, [])
})

test('新增、默认交接、精确删除以及冲突、禁用与会话失效均受保护', async () => {
  const first = { name: 'A', type: 'qbittorrent', enabled: true, default: true, config: { host: 'http://a.test' }, path_mapping: [] }
  const second = { name: 'B', type: 'rtorrent', enabled: true, default: false, config: { host: 'http://b.test' }, path_mapping: [] }
  const { repo, writes, replace, exports, appState } = harness([first, second])
  const owner = repo.settingsSessionGeneration()
  const fresh = { ...config({ name: '', type: 'qbittorrent', enabled: true, default: false }), name: 'C', isDefault: true,
    downloader: options({ mappings: [{ prefix: '', path: '/source', destination: '/download' }] }) }
  assert.equal(await repo.saveDownloader(fresh, null, owner), true)
  assert.equal(writes[0].length, 3)
  assert.equal(writes[0][2].config.incomplete_files_ext, true)
  assert.equal(await repo.saveDownloader({ ...fresh, name: 'A' }, null, owner), false)
  assert.equal(await repo.saveDownloader({ ...fresh, host: '' }, null, owner), false)
  assert.equal(await repo.saveDownloader({ ...fresh, downloader: options({ mappings: [{ prefix: 'SMB:', path: 'D:\\a', destination: '/x' }] }) }, null, owner), false)
  assert.equal(await repo.saveDownloader(fresh, null, owner + 1), false)
  assert.deepEqual(writes[0].map(row => row.default), [false, false, true])
  appState.set(exports.MoviePilotRepository.KEY_APP_RESOURCE_SEARCH_ENABLE, false)
  assert.equal(await repo.saveDownloader(fresh, null, owner), false)
  appState.clear()
  repo.isSuperuser = false
  assert.equal(await repo.deleteDownloader('A', JSON.stringify(first), owner), false)
  repo.isSuperuser = true
  const beforeDelete = JSON.stringify(first)
  replace([first, second])
  assert.equal(await repo.deleteDownloader('A', beforeDelete, owner), true)
  assert.equal(writes[1].length, 1)
  assert.equal(writes[1][0].name, 'B')
  assert.equal(writes[1][0].default, true)
  assert.equal(writes.length, 2)
  replace([second])
  assert.equal(await repo.deleteDownloader('A', beforeDelete, owner), false)
})

test('实际编辑器取消不污染列表，移除同前缀首行后校验和失败重试使用正确映射', async () => {
  const context = harness([{ name: 'A', type: 'qbittorrent', enabled: true, extension: 9007199254740993n,
    config: { host: 'demo' }, path_mapping: [['smb:/a', '/a'], ['smb:/b', '/b']] }])
  const page = settingsPage(context)
  await page.loadDownloaders()
  page.openServiceCrud('downloader', page.downloaders[0])
  await page.loadDownloaderStorages(page.crudOwner)
  const first = page.downloaderOptions.mappings[0]
  assert.equal(page.mappingReference(first), 'smb-A')
  assert.deepEqual(Array.from(page.mappingChoices(first), item => item.type), ['smb', 'local'])
  assert.equal(page.mappingChoices({ prefix: 'archive:' }).at(-1).name, 'archive')
  page.removeMapping(0)
  assert.equal(page.downloaderOptions.mappings[0].path, '/b')
  page.updateMapping(0, { prefix: 'smb:', path: 'relative', destination: '/b' })
  assert.equal(page.validDownloaderDraft(), false)
  await page.saveCrud()
  assert.equal(context.writes.length, 0)
  page.showCrudEditor = false
  page.openServiceCrud('downloader', page.downloaders[0])
  assert.equal(page.downloaderOptions.mappings.length, 2)
  page.removeMapping(0)
  page.downloaderOptions.firstLastPiece = true
  const send = context.repo.postJson
  context.repo.postJson = async () => ({ status: 200, body: '{"success":false}' })
  await page.saveCrud()
  assert.equal(page.showCrudEditor, true)
  assert.equal(page.crudSaving, false)
  assert.match(page.downloaderError, /保存失败/)
  context.repo.postJson = send
  await Promise.all([page.saveCrud(), page.saveCrud()])
  assert.equal(page.showCrudEditor, false)
  assert.equal(context.writes.length, 1)
  assert.equal(context.writes[0][0].config.first_last_piece, true)
  assert.equal(context.writes[0][0].extension, 9007199254740993n)
  assert.deepEqual(context.writes[0][0].path_mapping, [['smb:/b', '/b']])
})

test('迟到响应、确认后同名记录变化、关闭开关及切换会话均不能替换目标', async () => {
  const first = { name: 'A', type: 'transmission', enabled: true, config: { host: 'original' } }
  const context = harness([first])
  const { repo, writes, replace } = context
  const page = settingsPage(context)
  const get = repo.get
  let finish
  repo.get = () => new Promise(resolve => { finish = resolve })
  const slow = page.loadDownloaders()
  repo.get = get
  await page.loadDownloaders()
  finish(response({ value: [] }))
  await slow
  assert.equal(page.downloaders[0].name, 'A')
  page.openServiceCrud('downloader', page.downloaders[0])
  let confirm
  page.getUIContext = () => ({ showAlertDialog: dialog => { confirm = dialog.secondaryButton.action } })
  page.confirmDeleteItem('downloader', 'A')
  replace([{ ...first, config: { host: 'new' } }])
  await page.loadDownloaders()
  confirm()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(page.showCrudEditor, true)
  assert.match(page.downloaderError, /删除失败/)
  page.resourceSearchEnable = false
  page.onResourceSearchPolicyChanged()
  assert.equal(page.showCrudEditor, false)
  assert.equal(page.downloaders.length, 0)
  repo.get = async () => assert.fail('开关关闭或切换登录后不应读取')
  await page.loadDownloaders()
  page.resourceSearchEnable = true
  repo.nativePasskeySessionGeneration++
  await page.saveCrud()
  await page.executeDeleteItem('downloader', 'A', page.crudRawJson, page.crudOwner)
  assert.equal(writes.length, 0)
})

/** 模拟带隐藏实例和未知扩展的媒体服务器快照。 */
function servers() {
  return [{ name: '家庭', type: 'emby', enabled: true, extension: 17403890334038453n, sync_interval: 0,
    config: { host: 'http://demo.test', username: 'viewer', apikey: 'demo', play_host: 'http://play.test', custom: true },
    sync_libraries: ['offline'] }, { name: '音乐', type: 'navidrome', config: { host: 'http://music.test' } }]
}

test('媒体库使用库记录 ID、保留离线库、清空地址和周期，失败重试仅写当前实例', async () => {
  const state = harness(servers())
  const page = settingsPage(state)
  const { repo, writes } = state
  const get = repo.get
  repo.get = async (segments, query) => {
    if (segments[0] !== 'mediaserver') return get(segments)
    assert.equal(query.server, '家庭')
    assert.equal(query.hidden, undefined)
    return response([{ id: 101, item_id: 123, name: '电影' }, { id: 'tv', name: '电视剧' }])
  }
  await page.loadMediaServers()
  page.musicEnabled = false
  assert.equal(page.visibleServers().length, 1)
  page.openServiceCrud('mediaserver', page.mediaServers[0])
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(page.mediaOptions.interval, '0')
  assert.deepEqual([...page.serverLibraryIDs()], ['all', '101', 'tv', 'offline'])
  assert.equal(page.libraryOptions.get('101'), '电影')
  page.toggleServerLibrary('all')
  page.toggleServerLibrary('101')
  page.toggleServerLibrary('tv')
  page.crudPlayHost = ''
  page.crudUser = 'new'
  page.mediaOptions.interval = ''
  const post = repo.postJson
  repo.postJson = async () => ({ status: 200, body: '{"success":false}' })
  await page.saveCrud()
  assert.match(page.mediaError, /失败/)
  assert.equal(page.showCrudEditor, true)
  repo.postJson = post
  state.read()[1].extra = 'new'
  await page.saveCrud()
  assert.equal(page.showCrudEditor, false)
  assert.equal(writes.length, 1)
  const [a, b] = writes[0]
  assert.equal(a.config.play_host, '')
  assert.equal(a.config.username, 'new')
  assert.equal(a.config.custom, true)
  assert.equal(a.extension, 17403890334038453n)
  assert.deepEqual(a.sync_libraries, ['101', 'tv'])
  assert.equal(a.sync_interval, undefined)
  assert.deepEqual(b, state.read()[1])
})

test('媒体服务器八类字段互斥，切换类型清空旧凭据并拒绝非法数字', async () => {
  const state = harness(servers())
  const view = settingsPage(state)
  await view.loadMediaServers()
  for (const type of ['ugreen', 'trimemedia', 'plex', 'zspace', 'navidrome', 'mediavault', 'jellyfin', 'emby']) {
    view.openServiceCrud('mediaserver', view.mediaServers[0])
    view.changeServerType(type)
    if (type !== 'emby') assert.equal(view.crudApiKey, '')
    view.crudApiKey = 'sample'
    view.crudUser = 'member'
    view.crudPass = 'synthetic'
    view.mediaOptions.accessCode = 'test'
    view.mediaOptions.interval = '-1'
    assert.equal(view.validServerDraft(), false)
    view.mediaOptions.interval = '0'
    view.mediaOptions.timeout = '0'
    assert.equal(view.validServerDraft(), type !== 'plex')
    view.mediaOptions.timeout = '42'
    await view.saveCrud()
    assert.equal(view.showCrudEditor, false)
    const row = state.writes.at(-1)[0]
    assert.equal(row.sync_interval, 0)
    assert.equal(row.type, type)
    assert.equal('token' in row.config, type === 'plex')
    assert.equal('timeout' in row.config, type === 'plex')
    assert.equal('access_code' in row.config, type === 'trimemedia')
    assert.equal('verify_ssl' in row.config, type === 'ugreen')
    assert.equal('apikey' in row.config, ['emby', 'mediavault', 'jellyfin'].includes(type))
    assert.equal('password' in row.config, ['navidrome', 'ugreen', 'zspace', 'trimemedia'].includes(type))
    assert.equal(row.config.custom, true)
  }
})

test('绿联旧 scan_type 不得覆盖主动更改，管理员撤权、重名、错误结构和同名替换拒写', async () => {
  const a = servers()[0]
  a.type = 'ugreen'
  a.config = { host: 'http://test.invalid', scan_type: 3, scan_mode: 1, verify_ssl: false }
  const state = harness([a])
  const { repo, writes } = state
  const owner = repo.settingsSessionGeneration()
  const [item] = await repo.fetchMediaServers()
  assert.equal(item.media.scan, 'full_override')
  assert.equal(item.media.mode, 'auto')
  assert.equal(item.media.verifySSL, false)
  item.media.scan = 'new_and_modified'
  assert.equal(await repo.saveMediaServer(item, item.name, owner), true)
  assert.equal(writes[0][0].config.scan_type, undefined)
  assert.equal(writes[0][0].config.scan_mode, 'new_and_modified')
  assert.equal(await repo.saveMediaServer(item, null, owner), false)
  state.replace([{ ...a, sync_interval: 6 }])
  assert.equal(await repo.deleteMediaServer(item.name, item.rawJson, owner), false)
  assert.equal(await repo.saveMediaServer(item, item.name, owner), false)
  for (const invalid of [[a, a], [{ ...a, sync_libraries: [{}] }], [{}]]) {
    state.replace(invalid)
    await assert.rejects(repo.fetchMediaServers())
  }
  state.replace([a])
  repo.isSuperuser = false
  assert.equal(await repo.saveMediaServer(item, item.name, owner), false)
  repo.isSuperuser = true
  repo.nativePasskeySessionGeneration++
  assert.equal(await repo.deleteMediaServer(item.name, item.rawJson, owner), false)
  assert.equal(writes.length, 1)
})

test('未完成库查询在切换类型后丢弃，关闭音乐或账号切换禁止新旧配置串写', async () => {
  const state = harness(servers())
  const { repo, writes } = state
  const page = settingsPage(state)
  await page.loadMediaServers()
  let resolve
  repo.mediaServerLibraryOptions = () => new Promise(done => { resolve = done })
  page.openServiceCrud('mediaserver', page.mediaServers[0])
  page.changeServerType('navidrome')
  resolve(new Map([['stale', '不应显示']]))
  await new Promise(done => setImmediate(done))
  assert.equal(page.libraryOptions.size, 0)
  page.musicEnabled = false
  page.onMusicPolicyChanged()
  assert.equal(page.showCrudEditor, false)
  const before = page.mediaServers[0]
  const owner = repo.settingsSessionGeneration()
  assert.equal(await repo.deleteMediaServer(before.name, before.rawJson, owner), true)
  assert.equal(writes[0].length, 1)
  repo.postJson = async () => { repo.nativePasskeySessionGeneration++; return response(null) }
  assert.equal(await repo.saveMediaServer(before, before.name, owner), false)
})
