/** 编译并执行实际 ArkTS 仓库/页面方法；系统大整数 JSON 与传输边界用合成实现替换。 */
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
const repoSource = read('harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets')
const librarySource = read('harmony/features/library/src/main/ets/LibraryPages.ets')
const settingsSource = read('harmony/features/settings/src/main/ets/SettingsPages.ets')
const entrySource = read('harmony/entry/src/main/ets/pages/Index.ets')
const downloadSource = read('harmony/features/download/src/main/ets/DownloadPages.ets')
const subscribeSource = read('harmony/features/subscribe/src/main/ets/SubscribePages.ets')
const catalog = [
  { id: 'local', type: 'local', name: '本地存储' },
  { id: 'account-SMB-a', type: 'smb', name: '家庭' },
  { id: 'account-SMB-A', type: 'smb', name: '工作' },
  { id: 'plugin-account', type: 'custom-drive', name: '动态账号' },
]
const home = catalog[1].id
const work = catalog[2].id

/** 从工作树读取实际源文件，测试不维护另一份业务实现。 */
function read(relative) { return fs.readFileSync(path.join(root, relative), 'utf8') }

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

const compiledRepo = compile(repoSource)

/** 仅替换系统模块，执行真实 Repository 及其公开身份工具函数。 */
function repository() {
  const exports = {}
  const rust = { detectPlayableMediaKind: () => 'video', buildV3EndpointUrl: (base, parts) => `${base}/${parts.join('/')}` }
  const storage = new Map();
  vm.runInNewContext(compiledRepo, { exports, AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) }, Date: { now: () => 1700000000000 }, require: module => {
    if (module === '@kit.ArkTS') return { JSON: {
      BigIntMode: { PARSE_AS_BIGINT: 1 },
      parse(raw, reviver, options) { assert.equal(reviver, undefined); assert.equal(options.bigIntMode, 1); return parseNative(raw) },
      stringify: stringifyNative,
    } }
    if (module.endsWith('/RustCoreBridge')) return { RustCoreBridge: rust }
    return {}
  } })
  const repo = Object.create(exports.MoviePilotRepository.prototype)
  repo.storagePlaybackSequence = 0
  return { repo, api: exports, storage }
}

/** 提取实际完整方法；声明式 ArkUI Builder 交给 HAP 构建校验。 */
function method(source, name) {
  const start = source.search(new RegExp(`^  (?:(?:private|public)\\s+)?(?:async\\s+)?${name}\\(`, 'm'))
  assert.ok(start >= 0, `未找到实际方法 ${name}`)
  const end = source.indexOf('\n  }', start)
  assert.ok(end > start, `未找到方法边界 ${name}`)
  return source.slice(start, end + 4)
}

/** 从实际组件字段初始化与指定方法生成逻辑类，只剥离 ArkUI 装饰器。 */
function pageHarness(source, className, names, globals, withFields = false) {
  const start = source.indexOf(`export struct ${className} {`)
  const first = source.indexOf('  private async playStorageFileItem(', start)
  const prefix = withFields ? source.slice(start, first).replace(`export struct ${className}`, `export class ${className}`)
    : `export class ${className} {\n`
  const logic = (prefix + names.map(name => method(source, name)).join('\n') + '\n}')
    .replace(/@(StorageLink|StorageProp|Watch)\([^)]*\)\s*/g, '').replace(/@(Prop|State)\s*/g, '')
  const exports = {}
  vm.runInNewContext(compile(logic), { exports, ...globals })
  return new exports[className]()
}

const libraryMethods = ['matchesDirectoryName', 'sortedFiles', 'resolveExtLower', 'selectedFiles', 'fileSelectionKey',
  'onMusicPolicyChanged', 'playStorageFileItem', 'aboutToAppear', 'aboutToDisappear', 'syncBackInterceptFlag',
  'activeDirectoryChain',
  'onExternalNavUpReq', 'navigateUpDirectory', 'applyInitialFileRequest', 'onInitialFileRequestChanged',
  'onInitialModeChanged', 'initAndLoad', 'loadData', 'acceptsFileResponse', 'switchStorage', 'enterDirectory',
  'storageTitle', 'storageProvider', 'buildManualPayload', 'openManualTransfer', 'openManualTransferSession', 'ownsTransfer',
  'closeManualTransfer', 'setTransferTarget', 'availableTransferModes', 'availableTransferDirectories', 'runManualTransfer']

/** 使用真实文件页状态和方法，网络回执与容器回调由用例控制。 */
function library(repo, musicEnabled = true) {
  const { api, storage } = repository()
  storage.set(api.MoviePilotRepository.KEY_MUSIC_ENABLE, musicEnabled)
  const page = pageHarness(librarySource, 'HarmonyLibraryPage', libraryMethods, {
    ...api, MoviePilotRepository: { shared: () => repo, allowsMediaType: api.MoviePilotRepository.allowsMediaType, allowsMediaSource: api.MoviePilotRepository.allowsMediaSource }, HarmonyAppearanceStore: {}, AppStorage: { setOrCreate() {} },
    TRANSFER_MODES: [['', '自动'], ['link', '硬链接'], ['softlink', '软链接'], ['reflink', '写时复制'], ['copy', '复制']],
    RustCoreBridge: { detectPlayableMediaKind: () => 'video', isStrmPath: value => value.endsWith('.strm') },
    formatByteSize: String, buildPlaybackRequestFromStreamInfo: stream => stream,
  }, true)
  page.t = (key, ...args) => key.replace(/%[@d]/g, () => String(args.shift()))
  page.pageActive = true
  page.musicEnabled = musicEnabled
  return page
}

/** 创建可手动完成的回执，用于真正制造账号切换和关闭竞态。 */
function deferred() {
  let resolve
  let reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}

/** 等待当前测试的异步回执链，不使用真实网络或长时间休眠。 */
async function tick() { await new Promise(resolve => setImmediate(resolve)) }

/** 构造具有远端目录定位及未知大整数扩展的真实响应。 */
function file(storage = home, type = 'dir', path = '/media') {
  const rawJson = `{"storage":"smb","type":"${type}","path":"${path}","name":"media","fileid":"remote-1","parent_fileid":"root-1","basename":"media","size":1,"extension":"","extra":{"number":9007199254740993}}`
  return { storage, type, path, name: 'media', sizeBytes: 1, extension: '', fileId: 'remote-1', parentFileId: 'root-1', rawJson }
}

test('GitHub 授权读取脱敏状态，拒绝外部验证地址和已轮换认证的回执', async () => {
  const { repo } = repository()
  let generation = 10
  let response = { status: 200, body: JSON.stringify({ success: true, data: { configured: false } }) }
  repo.isSuperuser = true
  repo.settingsSessionGeneration = () => generation
  repo.get = async (segments) => {
    assert.deepEqual(Array.from(segments), ['github', 'auth', 'status'])
    return response
  }
  repo.postJson = async (segments, payload) => {
    assert.deepEqual(Array.from(segments), ['github', 'auth', 'start'])
    assert.equal(payload, '')
    return response
  }
  const status = await repo.gitHubTokenStatus(10)
  assert.equal(status.configured, false)
  const code = { session_id: 'fixture-device', user_code: 'TEST-CODE', expires_in: 60, interval_seconds: 3 }
  response = { status: 200, body: JSON.stringify({ success: true, data: {
    ...code, verification_uri: 'https://example.test/'
  } }) }
  await assert.rejects(repo.startGitHubDeviceAuthorization(10))
  response = { status: 200, body: JSON.stringify({ success: true, data: {
    ...code, verification_uri: 'https://github.com/login/device'
  } }) }
  assert.equal((await repo.startGitHubDeviceAuthorization(10)).userCode, 'TEST-CODE')
  const pending = repo.startGitHubDeviceAuthorization(10)
  generation++
  await assert.rejects(pending)
})

test('公开实例选项保留顺序、大小写、动态类型；旧 type-only/封装响应兼容且不读取凭据', async () => {
  const { repo, api } = repository()
  for (const payload of [catalog, { data: catalog }, [{ name: '旧 SMB', type: 'smb' }]]) {
    repo.get = async segments => { assert.equal(segments.join('/'), 'storage/options'); return { status: 200, body: JSON.stringify(payload) } }
    const result = await repo.fetchStorages()
    assert.equal(result.length, Array.isArray(payload) ? payload.length : catalog.length)
    assert.equal(api.resolveStorage(result, 'missing-account'), 'missing-account')
  }
  assert.equal(api.resolveStorage(catalog, 'smb'), home)
  assert.equal(api.resolveStorage([catalog[2], catalog[1]], 'smb'), work)
  assert.equal(api.resolveStorage(catalog, work), work)
  assert.equal(api.storageAllowsLinks(catalog, home, work), false)
  repo.get = async () => ({ status: 403, body: '{}' })
  assert.equal((await repo.fetchStorages()).length, 0)
})

test('插件仪表板按管理员会话、目录标识和原生内容取得卡片', async () => {
  const { repo } = repository()
  const owner = repo.settingsSessionGeneration()
  let calls = 0
  let reply = []
  repo.get = async segments => {
    calls += 1
    assert.equal(segments.slice(0, 2).join('/'), 'plugin/dashboard')
    return { status: 200, body: JSON.stringify(reply) }
  }
  assert.equal((await repo.fetchPluginDashboardMetadata(owner)).length, 0)
  assert.equal(calls, 0)
  repo.isSuperuser = true
  reply = { success: true, data: [
    { id: 'Example', key: 'A', name: '管理员卡片' }, { id: 'Example', key: 'A' },
    { id: 'Example', key: 1 }, { id: 'Wrong/Path', key: '' }, { id: 'Default', key: null },
  ] }
  const metadata = await repo.fetchPluginDashboardMetadata(owner)
  assert.equal(metadata.length, 2)
  assert.equal(metadata[0].key, 'A')
  assert.equal(metadata[1].key, '')
  reply = { id: 'Example', key: 'A', render_mode: ' Vue ', elements: [{ component: 'VChip' }] }
  assert.equal(await repo.fetchPluginDashboardCard(owner, metadata[0]), null)
  reply = { success: true, data: {
    id: 'Example', key: 'A', render_mode: 'vuetify', attrs: { title: '标题', border: false },
    elements: [{ component: 'VChip', text: '正常' }],
  } }
  const card = await repo.fetchPluginDashboardCard(owner, metadata[0])
  assert.equal(card.name, '管理员卡片')
  assert.equal(card.title, '标题')
  assert.equal(card.showBorder, false)
  assert.equal(card.elements.length, 1)
  reply.data.key = 'B'
  assert.equal(await repo.fetchPluginDashboardCard(owner, metadata[0]), null)
  const started = deferred()
  repo.get = () => started.promise
  const pending = repo.fetchPluginDashboardCard(owner, metadata[0])
  repo.isSuperuser = false
  reply.data.key = 'A'
  started.resolve({ status: 200, body: JSON.stringify(reply) })
  assert.equal(await pending, null)
})

test('完整目录匹配首屏外名称、整名通配符、类型叠加和清空恢复，进入子目录清空条件', async () => {
  const page = library({ fetchStorageFiles: async () => [] })
  const tail = { ...file(home, 'file', '/tail'), name: 'Z[剧]1.MKV' }
  page.files = Array.from({ length: 205 }, (_, i) => ({ ...file(), name: 'part-' + i })).concat([tail])
  page.fileQuery = '[剧]'
  assert.equal(page.sortedFiles()[0], tail)
  page.fileQuery = 'z**[剧]?.mkv'
  assert.equal(page.sortedFiles().length, 1)
  page.fileFilterId = 'dirs'
  assert.equal(page.sortedFiles().length, 0)
  page.fileFilterId = 'all'
  page.fileQuery = '[剧]?.mkv'
  assert.equal(page.sortedFiles().length, 0)
  page.fileQuery = ''
  assert.equal(page.sortedFiles().length, 206)
  page.storageOptionsReady = true
  page.fileQuery = 'part'
  page.enterDirectory(file())
  assert.equal(page.fileQuery, '')
  await tick()
})

test('文件列表和子目录/整理请求保留完整远端 FileItem，仅覆盖已固定实例，整数不舍入', async () => {
  const { repo, api } = repository()
  const directory = file()
  const bodies = []
  repo.postJson = async (segments, body) => {
    assert.equal(segments.join('/'), 'storage/list'); bodies.push(parseNative(body))
    return { status: 200, body: `[${directory.rawJson}]` }
  }
  const files = await repo.fetchStorageFiles(work, '/media/', directory)
  assert.equal(bodies[0].storage, work)
  assert.equal(bodies[0].fileid, 'remote-1')
  assert.equal(bodies[0].parent_fileid, 'root-1')
  assert.equal(bodies[0].extra.number, 9007199254740993n)
  assert.equal(files[0].storage, work)
  assert.equal(parseNative(files[0].rawJson).extra.number, 9007199254740993n)
  const copied = parseNative(api.stringifyStorageRequest(api.storageFileRequestItem(files[0], home)))
  assert.equal(copied.storage, home)
  assert.equal(copied.extra.number, 9007199254740993n)
  assert.equal(parseNative(directory.rawJson).storage, 'smb')
  const legacy = api.storageFileRequestItem({ ...directory, rawJson: undefined }, work)
  assert.equal(legacy.fileid, 'remote-1')
  await repo.fetchStorageFiles('smb', '/')
  assert.equal(bodies[1].storage, 'smb')
})

/** 目录列表读取失败应交给页面重试，支持既有正确的空列表格式。 */
test('目录列表区分空目录、HTTP 失败、业务失败和畸形响应', async () => {
  const { repo } = repository()
  for (const body of ['[]', '{"data":{"items":[]}}']) {
    repo.postJson = async () => ({ status: 200, body })
    assert.equal((await repo.fetchStorageFiles()).length, 0)
  }
  for (const [status, body] of [
    [503, '[]'],
    [200, '{"success":false,"data":[]}'],
    [200, '{"unexpected":[]}'],
    [200, '{'],
  ]) {
    repo.postJson = async () => ({ status, body })
    await assert.rejects(() => repo.fetchStorageFiles(), /读取目录失败/)
  }
})

/** 执行真实存储操作方法，验证 ArkTS 显式查询字典和源文件身份没有互相覆盖。 */
test('重命名、新建目录和识别请求使用明确的查询字段并保留原始存储身份', async () => {
  const { repo } = repository()
  const requests = []
  repo.postJsonQuery = async (segments, query, payload) => {
    requests.push({ path: segments.join('/'), query, body: parseNative(payload) })
    return { status: 200, body: '{"success":true}' }
  }
  const directory = file()
  assert.equal((await repo.renameStorageItem(directory, ' renamed ', true, work)).ok, true)
  assert.equal((await repo.createStorageFolder(directory, ' new folder ', work)).ok, true)
  assert.deepEqual(requests.map(request => [request.path, Object.entries(request.query)]), [
    ['storage/rename', [['new_name', 'renamed'], ['recursive', 'true']]],
    ['storage/mkdir', [['name', 'new folder']]],
  ])
  for (const request of requests) {
    assert.equal(request.body.storage, work)
    assert.equal(request.body.fileid, 'remote-1')
    assert.equal(request.body.extra.number, 9007199254740993n)
  }
  assert.equal((await repo.renameStorageItem(directory, '../invalid')).ok, false)
  assert.equal((await repo.createStorageFolder(directory, 'invalid/name')).ok, false)
  assert.equal(requests.length, 2)
  repo.get = async (segments, query) => {
    assert.equal(segments.join('/'), 'media/recognize_file')
    assert.deepEqual(Object.entries(query), [['path', '/media/video.mkv']])
    return { status: 404, body: '{}' }
  }
  assert.equal(await repo.recognizeStoragePath(' /media/video.mkv '), null)
  assert.equal(parseNative(directory.rawJson).storage, 'smb')
})

test('目录编辑合并最新扩展字段，未编辑兄弟目录和大整数原样保留，删除同样无损', async () => {
  const { repo } = repository()
  Object.assign(repo, { isSuperuser: true, nativePasskeySessionGeneration: 7 })
  const raw = '[{"name":"旧目录","storage":"smb","library_storage":"smb","download_path":"/same","library_path":"/same","extra":9007199254740993},{"name":"兄弟","storage":"custom-drive","extra":9007199254740995}]'
  let current = raw
  repo.get = async () => ({ status: 200, body: `{"success":true,"data":{"value":${current}}}` })
  let saved
  repo.postJson = async (segments, body) => { assert.equal(segments.join('/'), 'system/setting/Directories'); saved = parseNative(body); current = body; return { status: 200, body: '{"success":true}' } }
  const directories = await repo.fetchDirectories()
  assert.equal(directories[0].storage, 'smb')
  assert.equal(directories[0].transferType, '')
  assert.equal(directories[0].monitorType, '')
  assert.equal(directories[0].scraping, false)
  assert.equal(parseNative(directories[0].rawJson).extra, 9007199254740993n)
  current = raw.replace('9007199254740993', '9007199254740997').replace('"storage":"smb"', '"new_field":true,"storage":"smb"')
  assert.equal(await repo.saveDirectory({ ...directories[0], storage: home, libraryStorage: work, transferType: 'copy' }, '旧目录', 7), true)
  assert.equal(saved[0].extra, 9007199254740997n)
  assert.equal(saved[0].new_field, true)
  assert.equal(saved[0].storage, home)
  assert.equal(saved[1].extra, 9007199254740995n)
  assert.equal(await repo.deleteDirectory('旧目录', directories[0].rawJson, 7), false)
  assert.equal(await repo.deleteDirectory('旧目录', (await repo.fetchDirectories())[0].rawJson, 7), true)
  assert.equal(saved.length, 1)
  assert.equal(saved[0].extra, 9007199254740995n)
})

test('目录读取失败或格式不完整时拒绝保存/删除，不用空数组覆盖其他账号数据', async () => {
  const { repo } = repository()
  Object.assign(repo, { isSuperuser: true, nativePasskeySessionGeneration: 7 })
  repo.postJson = async () => { assert.fail('读取失败时不得写回') }
  for (const response of [{ status: 503, body: '{}' }, { status: 200, body: '{}' }, { status: 200, body: '{' }]) {
    repo.get = async () => response
    await assert.rejects(() => repo.saveDirectory({ name: 'new', rawJson: '{}' }, null, 7))
    await assert.rejects(() => repo.deleteDirectory('old', '{}', 7))
  }
})

test('存储整理方式只展示两端交集，关闭未配置项并拒绝失败回执', async () => {
  const { repo } = repository()
  Object.assign(repo, { isSuperuser: true, nativePasskeySessionGeneration: 7 })
  const requests = []
  repo.postJson = async (parts, body) => {
    assert.equal(parts.join('/'), 'storage/manage')
    const { target, action, params } = JSON.parse(body)
    assert.equal(action, 'support_transtype')
    assert.deepEqual(params, {})
    requests.push(target)
    const transtype = target === home ? { copy: '复制', link: '硬链接', move: '移动' } : { copy: '复制', link: '硬链接' }
    return { status: 200, body: JSON.stringify({ success: target !== 'bad', data: { transtype } }) }
  }
  assert.equal(JSON.stringify(await repo.directoryTransfers(7, home, work)), JSON.stringify([['', '不整理'], ['copy', '复制']]))
  assert.equal((await repo.directoryTransfers(7, home, home)).length, 4)
  assert.deepEqual(requests, [home, work, home])
  await assert.rejects(() => repo.directoryTransfers(7, home, 'bad'))
  await assert.rejects(() => repo.directoryTransfers(8, home, work))
  assert.equal(requests.length, 5)
})

test('目录只迁移唯一完整路径，拒绝同名替换、重复分类、未生效回执和失效会话', async () => {
  const { repo } = repository()
  Object.assign(repo, { isSuperuser: true, nativePasskeySessionGeneration: 7 })
  const category = { id: 'Movie.A', name: '院线', media_type: '电影', path: ['华语', '院线'], enabled: true }
  let rows = [category]
  let current = [{ name: '旧目录', media_type: '电影', media_category: '华语/院线', download_path: '/films', priority: 0 }]
  let writes = 0
  let persist = false
  repo.get = async parts => {
    const data = parts.join('/') === 'media/classification/policy' ? { schema_version: 2, categories: rows } : { value: current }
    return { status: 200, body: JSON.stringify({ success: true, data }) }
  }
  repo.postJson = async (parts, body) => {
    assert.equal(parts.join('/'), 'system/setting/Directories')
    writes++
    if (persist) current = JSON.parse(body)
    return { status: 200, body: '{"success":true}' }
  }
  const original = (await repo.fetchDirectories())[0]
  assert.equal(original.owner, 7)
  rows = [category, category]
  await assert.rejects(() => repo.directoryCategories(7))
  rows = [category, { ...category, id: 'Movie.B' }]
  assert.equal(await repo.saveDirectory(original, original.name, 7), false)
  rows = [{ ...category, enabled: false }]
  assert.equal(await repo.saveDirectory(original, original.name, 7), false)
  rows = [category]
  assert.equal(await repo.saveDirectory({ ...original, mediaCategoryId: 'movie.a' }, original.name, 7), false)
  assert.equal(await repo.saveDirectory({ ...original, mediaType: '电视剧' }, original.name, 7), false)
  current[0].priority = 1
  assert.equal(await repo.saveDirectory(original, original.name, 7), false)
  current[0].priority = 0
  assert.equal(writes, 0)
  assert.equal(await repo.saveDirectory(original, original.name, 7), false)
  persist = true
  assert.equal(await repo.saveDirectory(original, original.name, 7), true)
  assert.equal(current[0].media_category_id, 'Movie.A')
  const migrated = (await repo.fetchDirectories())[0]
  assert.equal(await repo.saveDirectory({ ...migrated, mediaType: '电视剧', mediaCategoryId: '', mediaCategory: '',
    monitorMode: 'compatibility', overwriteMode: 'latest', downloadCategoryFolder: true }, migrated.name, 7), true)
  assert.equal(current[0].media_category_id, '')
  assert.equal(current[0].media_category, '')
  assert.equal(current[0].monitor_mode, 'compatibility')
  assert.equal(current[0].priority, 0)
  assert.equal(current[0].download_category_folder, true)
  repo.nativePasskeySessionGeneration++
  assert.equal(await repo.saveDirectory(original, original.name, 7), false)
  await assert.rejects(() => repo.deleteDirectory(original.name, original.rawJson, 7))
  assert.equal(writes, 3)
})

test('播放临时文件即使同一毫秒下载相同路径，也不会跨账号覆盖', async () => {
  const { repo } = repository()
  const requests = []
  Object.assign(repo, { baseUrl: 'http://synthetic.invalid', token: 'synthetic', transport: {
    downloadToFile: async (_url, _method, _token, body, destination) => { requests.push([JSON.parse(body), destination]); return true },
  } })
  const values = await Promise.all([repo.downloadStorageFileToCache(home, '/same.strm', 'same.strm', 'strm', '/synthetic-cache'),
    repo.downloadStorageFileToCache(work, '/same.strm', 'same.strm', 'strm', '/synthetic-cache')])
  assert.notEqual(values[0], values[1])
  assert.deepEqual(requests.map(item => item[0].storage), [home, work])
})

test('下载预设固定账号前缀，旧类型按首项解析，Windows 盘符和动态类型不受损', () => {
  const { api } = repository()
  assert.equal(api.storageDirectoryUri(catalog, 'smb', '/same'), `${home}:/same`)
  assert.equal(api.storageDirectoryUri(catalog, work, '/same'), `${work}:/same`)
  assert.equal(api.storageDirectoryUri(catalog, 'local', 'C:\\video'), 'C:\\video')
  assert.equal(api.storageDirectoryUri(catalog, 'local', 'Z:relative'), 'Z:relative')
  assert.equal(api.storageDirectoryUri(catalog, work, 'smb:/same'), `${home}:/same`)
  assert.equal(api.storageDirectoryUri(catalog, 'custom-drive', '/same'), 'plugin-account:/same')
})

test('文件入口等待目录选项并保留旧深链路径，未知 ID 不回落本地，元数据失败可重试', async () => {
  const options = deferred()
  const calls = []
  const repo = { fetchStorages: () => options.promise, fetchStorageFiles: async (...args) => { calls.push(args); return [] } }
  const page = library(repo)
  page.initialFileRequest = JSON.stringify({ storage: 'smb', path: '/media/', revision: 1 })
  page.applyInitialFileRequest()
  const loading = page.initAndLoad()
  assert.equal(calls.length, 0)
  options.resolve(catalog)
  await loading
  assert.equal(calls[0][0], home)
  assert.equal(calls[0][1], '/media/')
  page.initialFileRequest = JSON.stringify({ storage: 'deleted-ID', path: '/same', revision: 2 })
  page.applyInitialFileRequest()
  await page.initAndLoad()
  assert.equal(calls.at(-1)[0], 'deleted-ID')
  repo.fetchStorages = async () => []
  page.storageOptionsReady = false
  const before = calls.length
  await page.initAndLoad()
  assert.equal(calls.length, before)
  assert.equal(page.loading, false)
  assert.equal(page.fileReadErrorKey, '无法加载存储选项，请刷新重试')
  repo.fetchStorages = async () => catalog
  await page.loadData()
  assert.equal(calls.length, before + 1)
  assert.equal(page.fileReadErrorKey, '')
  repo.fetchStorageFiles = async () => { throw new Error('storage unavailable') }
  await page.loadData()
  assert.equal(page.fileReadErrorKey, '暂时无法读取目录列表')
  assert.equal(page.loading, false)
})

test('同路径兄弟账号、重复刷新、离页及元数据迟到均不能覆盖当前列表', async () => {
  const old = deferred()
  const newer = deferred()
  let count = 0
  const page = library({ fetchStorageFiles: async () => ++count === 1 ? old.promise : newer.promise })
  Object.assign(page, { storages: catalog, storageOptionsReady: true, activeStorage: home })
  const first = page.loadData()
  page.switchStorage(work)
  old.resolve([file(home)])
  await first
  assert.equal(page.files.length, 0)
  assert.equal(page.loading, true)
  newer.resolve([file(work)])
  await tick()
  assert.equal(page.files[0].storage, work)
  const before = count
  page.switchStorage(work)
  assert.equal(count, before)
  const late = deferred()
  const disposed = library({ fetchStorages: () => late.promise, fetchStorageFiles: async () => { assert.fail('离页后不能浏览') } })
  const pending = disposed.initAndLoad()
  disposed.aboutToDisappear()
  late.resolve(catalog)
  await pending
  assert.equal(disposed.storageOptionsReady, false)
})

test('目录下钻和返回上级携带账号局部的原始定位项', async () => {
  const calls = []
  const page = library({ fetchStorageFiles: async (...args) => { calls.push(args); return [] } })
  Object.assign(page, { storages: catalog, storageOptionsReady: true, activeStorage: home })
  const directory = file()
  page.enterDirectory(directory)
  await tick()
  assert.equal(calls[0][2].fileId, 'remote-1')
  page.enterDirectory({ ...file(), path: '/media/child', fileId: 'child-1' })
  await tick()
  page.navigateUpDirectory()
  await tick()
  assert.equal(calls.at(-1)[2].fileId, 'remote-1')
  page.switchStorage(work)
  await tick()
  assert.equal(calls.at(-1)[2], undefined)
})

test('Windows 目录保留分隔符与父目录身份，不改写成 POSIX 根路径', async () => {
  const calls = []
  const page = library({ fetchStorageFiles: async (...args) => { calls.push(args); return [] } })
  Object.assign(page, { storages: catalog, storageOptionsReady: true, activeStorage: home })
  page.enterDirectory({ ...file(), path: 'C:\\media', fileId: 'windows-parent' })
  await tick()
  assert.equal(page.currentPath, 'C:\\media\\')
  page.enterDirectory({ ...file(), path: 'C:\\media\\child', fileId: 'windows-child' })
  await tick()
  page.navigateUpDirectory()
  await tick()
  assert.equal(page.currentPath, 'C:\\media\\')
  assert.equal(calls.at(-1)[2].fileId, 'windows-parent')
})

/** 返回 Tab 时新建的文件页仍能按原 fileid 浏览当前目录和父目录。 */
test('回到文件目录时恢复同实例父链，隔离存储账号及兄弟目录', async () => {
  const calls = []
  const repo = { fetchStorages: async () => catalog, fetchStorageFiles: async (...args) => {
    calls.push(args)
    return []
  } }
  const original = library(repo)
  Object.assign(original, { storages: catalog, storageOptionsReady: true, activeStorage: home })
  let directorySnapshot = []
  original.onFileLocationChanged = (_request, _storage, _path, directories) => {
    directorySnapshot = Array.from(directories)
  }
  original.enterDirectory(file(home, 'dir', '/media-other'))
  original.enterDirectory(file())
  original.enterDirectory({ ...file(), path: '/media/child', fileId: 'child-1' })
  assert.deepEqual(directorySnapshot.map(item => item.path), ['/media', '/media/child'])

  const restored = library(repo)
  restored.initialFileRequest = JSON.stringify({
    storage: home, path: original.currentPath, revision: 1,
    directories: [...directorySnapshot, { ...file(work), fileId: 'other-account' }],
  })
  restored.applyInitialFileRequest()
  await restored.initAndLoad()
  assert.equal(calls.at(-1)[0], home)
  assert.equal(calls.at(-1)[1], '/media/child/')
  assert.equal(calls.at(-1)[2].fileId, 'child-1')
  restored.navigateUpDirectory()
  await tick()
  assert.equal(calls.at(-1)[2].fileId, 'remote-1')
})

test('手动整理固定完整源项、两端 ID，兄弟账号过滤链接和同路径目录', async () => {
  const repo = { fetchDirectories: async () => [
    { name: '家庭库', libraryStorage: 'smb', libraryPath: '/same' },
    { name: '工作库', libraryStorage: work, libraryPath: '/same' },
  ], matchManualTransferTargetPath: async () => null, matchManualTransferHistory: async () => null }
  const page = library(repo)
  Object.assign(page, { storages: catalog, storageOptionsReady: true })
  await page.openManualTransfer(file('smb', 'file'), null, 'smb', 'media', '/media')
  assert.equal(page.mtSrcStorage, home)
  page.mtTransferType = 'link'
  page.setTransferTarget(work)
  assert.equal(page.mtTransferType, '')
  assert.equal(page.availableTransferModes().some(mode => ['link', 'softlink', 'reflink'].includes(mode[0])), false)
  assert.deepEqual(Array.from(page.availableTransferDirectories(), directory => directory.name), ['工作库'])
  page.mtTransferType = 'softlink'
  const body = parseNative(page.buildManualPayload(false))
  assert.equal(body.fileitem.storage, home)
  assert.equal(body.fileitem.fileid, 'remote-1')
  assert.equal(body.fileitem.extra.number, 9007199254740993n)
  assert.equal(body.target_storage, work)
  assert.equal(body.transfer_type, undefined)
})

/** 批量入口复用实际会话初始化，完整源项及账号身份必须保留到请求体。 */
test('批量整理会话保留所有原始文件项、账号 ID 与大整数扩展', async () => {
  const page = library({ fetchDirectories: async () => [],
    matchManualTransferTargetPath: async () => null, matchManualTransferHistory: async () => null })
  Object.assign(page, { storages: catalog, storageOptionsReady: true })
  const files = [file(home, 'file', '/media/a.mkv'), file(home, 'file', '/media/b.mkv')]
  await page.openManualTransferSession(null, files, null, home, '已选 2 项', '/media')
  assert.equal(page.mtOptionsReady, true)
  const body = parseNative(page.buildManualPayload(false))
  assert.equal(body.fileitem, undefined)
  assert.equal(body.fileitems.length, 2)
  assert.deepEqual(body.fileitems.map(item => item.path), ['/media/a.mkv', '/media/b.mkv'])
  for (const item of body.fileitems) {
    assert.equal(item.storage, home)
    assert.equal(item.fileid, 'remote-1')
    assert.equal(item.extra.number, 9007199254740993n)
  }
  assert.equal(parseNative(files[0].rawJson).storage, 'smb')
})

test('关闭重开和用户改变目标后迟到匹配/预览不覆盖当前整理会话', async () => {
  const hint = deferred()
  const preview = deferred()
  const page = library({ fetchDirectories: async () => [], matchManualTransferTargetPath: () => hint.promise,
    matchManualTransferHistory: async () => null, executeManualTransfer: () => preview.promise })
  Object.assign(page, { storages: catalog, storageOptionsReady: true })
  const open = page.openManualTransfer(file(), null, home, 'media', '/media')
  await tick()
  page.setTransferTarget(work)
  page.mtTargetPath = '/chosen'
  hint.resolve({ targetStorage: home, targetPath: '/late', transferType: 'link' })
  await open
  assert.equal(page.mtTargetStorage, work)
  assert.equal(page.mtTargetPath, '/chosen')
  const running = page.runManualTransfer(true)
  page.closeManualTransfer()
  await page.openManualTransfer(file(), null, home, 'new', '/new')
  preview.resolve({ success: true, message: 'old', previewItems: [{ dest: '/old' }] })
  await running
  assert.equal(page.mtPreviewItems.length, 0)
  assert.equal(page.mtFeedback, '')
  page.mtOptionsReady = false
  await page.runManualTransfer(false)
  assert.equal(page.mtSubmitting, false)
})

test('手动整理只在音乐专辑请求传递曲目对齐方式，原始媒体类型保持稳定', () => {
  const page = library({})
  Object.assign(page, { storages: catalog, mtFile: file(), mtSrcStorage: home, mtTargetStorage: home,
    mtMediaType: '音乐', mtMusicType: 'album', mtMusicMatch: 'sequential' })
  const album = parseNative(page.buildManualPayload(true))
  assert.equal(album.type_name, '音乐')
  assert.equal(album.music_type, 'album')
  assert.equal(album.music_track_match, 'sequential')
  assert.equal(album.overwrite_mode, undefined)

  page.mtMusicType = 'recording'
  const recording = parseNative(page.buildManualPayload(true))
  assert.equal(recording.music_type, 'recording')
  assert.equal(recording.music_track_match, undefined)
})

test('预览过程中修改目标时不展示旧目标结果，失败与重复点击仍正确释放状态', async () => {
  const result = deferred()
  let requests = 0
  const page = library({ executeManualTransfer: () => { requests += 1; return result.promise } })
  Object.assign(page, { storages: catalog, showTransferSheet: true, mtOptionsReady: true, mtFile: file(), mtSrcStorage: home, mtTargetStorage: home })
  const pending = page.runManualTransfer(true)
  await page.runManualTransfer(true)
  assert.equal(requests, 1)
  page.setTransferTarget(work)
  result.resolve({ success: true, message: '旧目标', previewItems: [{ dest: '/old-target' }] })
  await pending
  assert.equal(page.mtPreviewItems.length, 0)
  assert.equal(page.mtPreviewing, false)
})

test('原生深链不丢账号与路径，相同参数重入有新代次，普通入口恢复默认', () => {
  const page = pageHarness(entrySource, 'EntryHarness', [], {})
  // 容器不是 export struct，直接编译真实两个方法并提供最小路由边界。
  const exports = {}
  vm.runInNewContext(compile(`export class Entry { ${method(entrySource, 'applyDeepLinkJson')}\n${method(entrySource, 'pushRoute')} }`),
    { exports, HarmonyMediaZoomStore: {}, harmonyRouteDeniedReason: () => '' })
  Object.assign(page, new exports.Entry(), { fileOpenSequence: 0, mediaZoomSeq: 0, routeStack: [], routeZoomKeys: [] })
  page.applyDeepLinkJson = exports.Entry.prototype.applyDeepLinkJson
  page.pushRoute = exports.Entry.prototype.pushRoute
  // 该用例验证文件深链的账号与路径保留；权限拒绝路径由 R04 专项行为用例直接覆盖。
  page.deepLinkDeniedReason = () => ''
  page.permissionRouteName = route => route
  page.resourceSearchEnable = true
  page.musicEnabled = true
  page.permissionState = { status: 'resolved', permissions: { discovery: true, search: true, subscribe: true, manage: true, admin: true } }
  page.applyDeepLinkJson(JSON.stringify({ kind: 'files', storage: work, path: '/same' }))
  const first = JSON.parse(page.fileOpenRequest)
  assert.equal(first.storage, work)
  assert.equal(first.path, '/same')
  page.applyDeepLinkJson(JSON.stringify({ kind: 'files', storage: work, path: '/same' }))
  assert.ok(JSON.parse(page.fileOpenRequest).revision > first.revision)
  page.pushRoute('files')
  assert.equal(JSON.parse(page.fileOpenRequest).storage, 'local')
  assert.match(entrySource, /initialFileRequest: this\.fileOpenRequest/)
})

test('目录编辑只在草稿解析旧类型，大小写 ID 独立，保存防御跨账号链接', async () => {
  const { api } = repository()
  let saved
  const page = pageHarness(settingsSource, 'SettingsHarness', [], {})
  const exports = {}
  const names = ['openDirectoryCrud', 'loadDirectoryCategories', 'selectedDirectoryCategory', 'chooseDirectoryType',
    'chooseDirectoryCategory', 'validDirectoryDraft', 'storageTitle', 'storageProvider', 'reconcileDirectoryTransferMode', 'loadDirectoryTransfers', 'saveCrud']
  vm.runInNewContext(compile(`export class Settings { ${names.map(name => method(settingsSource, name)).join('\n')} }`),
    { exports, ...api, MoviePilotRepository: { shared: () => ({ settingsSessionGeneration: () => 7, canConfigureSystem: owner => owner === 7,
      directoryTransfers: async () => [['', '不整理'], ['copy', '复制']],
      directoryCategories: async () => [{ type: '电视剧', id: 'TV.A', path: '国产剧', enabled: true }],
      saveDirectory: async (item, name, owner) => { assert.equal(owner, 7); saved = item; return true } }) } })
  Object.assign(page, { storages: catalog, directories: [], directoryOwner: 7, dirCatalogSequence: 0, dirTransferSequence: 0, crudSaving: false, loadSettingsSummary: async () => {} })
  for (const name of names) page[name] = exports.Settings.prototype[name]
  const original = { name: '旧目录', storage: 'smb', libraryStorage: work, downloadPath: '/same', libraryPath: '/same',
    priority: 1, transferType: 'link', monitorType: 'downloader', renaming: true, scraping: true, notify: true, rawJson: '{"unknown":true}' }
  page.openDirectoryCrud(original)
  await page.loadDirectoryTransfers()
  await page.loadDirectoryCategories()
  page.dirDlTypeFolder = true
  page.dirDlCatFolder = true
  page.chooseDirectoryType('电视剧')
  assert.equal(page.dirDlTypeFolder, false)
  page.chooseDirectoryCategory('TV.A')
  assert.equal(page.dirDlCatFolder, false)
  assert.equal(page.selectedDirectoryCategory().id, 'TV.A')
  assert.equal(page.dirStorage, home)
  assert.equal(page.dirLibStorage, work)
  assert.equal(page.dirTransferType, 'copy')
  assert.equal(original.storage, 'smb')
  assert.equal(page.storageProvider(work), 'smb')
  assert.equal(page.storageTitle(work), '工作')
  page.dirTransferType = 'softlink'
  await page.saveCrud()
  assert.equal(saved.transferType, 'copy')
  assert.equal(saved.storage, home)
  assert.equal(saved.libraryStorage, work)
  assert.equal(saved.rawJson, original.rawJson)
  assert.equal(saved.mediaCategoryId, 'TV.A')
  assert.equal(saved.mediaCategory, '国产剧')
  page.chooseDirectoryType('电影')
  assert.equal(page.dirCategoryId, '')
  assert.equal(page.dirCategoryPath, '')
})

test('下载和订阅实际消费者分离账号值与品牌，预设同路径仍有不同请求值', () => {
  const { api } = repository()
  const exports = {}
  vm.runInNewContext(compile(`export class Consumer { ${method(downloadSource, 'directoryTargetPath')}\n${method(downloadSource, 'directoryProvider')}\n${method(downloadSource, 'directoryTitle')}\n${method(subscribeSource, 'fileStorageTitle')}\n${method(subscribeSource, 'fileStorageProvider')} }`),
    { exports, ...api })
  const consumer = Object.assign(new exports.Consumer(), { storages: catalog, fileStorages: catalog })
  assert.equal(consumer.directoryTargetPath({ storage: home, downloadPath: '/same', libraryPath: '' }), `${home}:/same`)
  assert.equal(consumer.directoryTargetPath({ storage: work, downloadPath: '/same', libraryPath: '' }), `${work}:/same`)
  assert.equal(consumer.directoryProvider({ storage: work, downloadPath: '/same' }), 'smb')
  assert.equal(consumer.directoryTitle({ name: '下载目录', storage: work, downloadPath: '/same' }), '下载目录 · 工作 (/same)')
  assert.equal(consumer.fileStorageTitle('smb'), '家庭')
  assert.equal(consumer.fileStorageProvider(work), 'smb')
  assert.equal(consumer.fileStorageTitle('missing'), 'missing')
})

test('文件页播放切换账号后忽略旧票据；原生公共播放入口固定首项后再发请求', async () => {
  const ticket = deferred()
  const repo = { createStorageStreamTicket: () => ticket.promise, fetchVideoStreamInfo: async () => ({ contentUrl: '/stream' }),
    fetchStorageFiles: async () => [] }
  const page = library(repo)
  Object.assign(page, { storages: catalog, storageOptionsReady: true, activeStorage: home })
  let played = false
  page.onPlayMedia = () => { played = true }
  const pending = page.playStorageFileItem(home, '/media.mp4', 'media.mp4', 1)
  page.switchStorage(work)
  ticket.resolve('old-ticket')
  await pending
  assert.equal(played, false)
  const { api } = repository()
  const exports = {}
  const requests = []
  const playbackRepo = { fetchStorages: async () => catalog, createStorageStreamTicket: async id => { requests.push(id); return 'ticket' },
    fetchVideoStreamInfo: async () => ({ contentUrl: '/stream' }) }
  vm.runInNewContext(compile(`export class Entry { ${method(entrySource, 'canUsePermissionCategory')}\n${method(entrySource, 'playStorageFileByPath')} }`), {
    exports, ...api, MoviePilotRepository: { shared: () => playbackRepo },
    RustCoreBridge: { detectPlayableMediaKind: () => 'video', isStrmPath: () => false },
    buildPlaybackRequestFromStreamInfo: stream => stream,
  })
  const entry = new exports.Entry()
  entry.playMedia = () => {}
  entry.permissionState = { status: 'resolved', permissions: { library: false } }
  await entry.playStorageFileByPath('smb', '/media.mp4', '')
  assert.deepEqual(requests, [])
  entry.permissionState.permissions.library = true
  await entry.playStorageFileByPath('smb', '/media.mp4', '')
  assert.deepEqual(requests, [home])
})

/** 真实文件页丢弃已关闭音乐类型的选中身份，并在构造请求时再次校验。 */
test('关闭音乐时手动整理清理遗留音乐身份，保留所选文件', () => {
  const page = library({}, false);
  page.mtMediaType = '音乐';
  page.mtMediaSource = 'musicbrainz';
  page.mtMediaId = 'synthetic-album';
  page.mtMusicType = 'album';
  page.mtSearchResults = [{ type: '音乐' }];
  const blocked = JSON.parse(page.buildManualPayload(false));
  assert.equal(blocked.media_id, undefined);
  assert.equal(blocked.type_name, undefined);
  assert.equal(blocked.music_type, undefined);
  const file = { storage: 'local', path: '/fixture.flac' };
  page.mtFile = file;
  page.onMusicPolicyChanged();
  assert.equal(page.mtMediaType, '');
  assert.equal(page.mtMediaSource, '');
  assert.equal(page.mtMediaId, '');
  assert.equal(page.mtSearchResults.length, 0);
  assert.equal(page.mtFile, file);
});


test('本地库按精确存储编号切换，清空旧目录并保留授权，旧服务可编辑本机目录', async () => {
  const calls = []
  const snapshot = { revision: 'rev', members: { 7: 'user' }, storages: { [home]: '家庭', [work]: '工作' } }
  const page = pageHarness(settingsSource, 'LocalDirectoryHarness', [
    'editLocal', 'patchLocalDraft', 'localStorageKeys', 'localStorageName', 'selectLocalStorage', 'localPathDraft',
    'requestLocal',
  ], { MoviePilotRepository: { shared: () => ({
    localLibraries: async (_owner, body) => { calls.push(body); return snapshot },
  }) } })
  page.localSettings = snapshot
  page.localOwner = 1
  page.editLocal({ id: 'film', name: '电影', root: '/Movies', users: [7], allowed_ratings: { 7: ['G'] },
    storage: home, merge_group: 'shared', convert: false })
  assert.deepEqual(Array.from(page.localStorageKeys()), ['local', home, work])
  assert.equal(page.localStorageName(work), '工作')
  page.selectLocalStorage(work)
  assert.equal(page.localDraft.root, '')
  assert.equal(page.localPathDraft(), false)
  page.patchLocalDraft({ root: '/Movies' })
  await page.requestLocal('save')
  assert.equal(calls[0].storage, work)
  assert.deepEqual(Array.from(calls[0].allowed_ratings[7]), ['G'])
  page.localSettings = { revision: 'old', members: {} }
  page.editLocal()
  assert.deepEqual(Array.from(page.localStorageKeys()), ['local'])
  assert.ok(page.localPathDraft())
  assert.equal(page.localStorageName(home), '存储不可用')
})


test('单独切换本地媒体库，保留关闭状态和最新修订号，未提供开关时兼容旧服务', async () => {
  const calls = []
  const page = pageHarness(settingsSource, 'LibraryToggleHarness', ['requestLocal'], {
    MoviePilotRepository: { shared: () => ({
      localLibraries: async (_owner, body) => {
        calls.push(JSON.parse(JSON.stringify(body)))
        return { revision: 'r2', enabled: body.enabled, members: {}, folders: [] }
      },
    }) },
  })
  page.localSettings = { revision: 'r1', members: {}, folders: [], enabled: true }
  page.localOwner = 1
  await page.requestLocal('set_enabled', false, false)
  assert.equal(calls[0].action, 'set_enabled')
  assert.equal(calls[0].revision, 'r1')
  assert.equal(calls[0].enabled, false)
  assert.equal(page.localSettings.enabled, false)
  await page.requestLocal('set_enabled', false, true)
  assert.equal(calls[1].revision, 'r2')
  assert.equal(calls[1].enabled, true)
  await page.requestLocal('refresh')
  assert.ok(!('enabled' in calls[2]))
})
