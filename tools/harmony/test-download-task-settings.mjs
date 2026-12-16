/** 下载管理主机回归，使用生产仓库、授权判断和页面方法。 */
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
const design = '../../harmony/commons/design_system/src/main/ets/store/'
const page = fs.readFileSync(new URL('../../harmony/features/download/src/main/ets/DownloadPages.ets', import.meta.url), 'utf8')
const downloads = page.slice(page.indexOf('export struct HarmonyDownloadsPage'))
const strings = JSON.parse(fs.readFileSync(new URL('../../harmony/entry/src/main/resources/en_US/element/string.json',
  import.meta.url), 'utf8')).string

/** 从 ArkUI 组件提取非布局逻辑，传输和弹框由测试控制。 */
function load(name, require = () => ({}), bindings = {}) {
  const source = name === 'Page' ? 'exports.Page = class { ' + downloads.slice(downloads.indexOf('  private t('),
    downloads.indexOf('  /** 单行字段使用')) + '}'
    : fs.readFileSync(new URL(name.startsWith('Language/') ? design + name.slice(9) + '.ets' : api + name + '.ets',
      import.meta.url), 'utf8')
  const compiled = ts.transpileModule(source, { reportDiagnostics: true,
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } })
  assert.equal(compiled.diagnostics?.length, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, require, AppStorage: { get: () => true }, ...bindings })
  return exports
}
const model = load('DownloadTaskSettings')
const permissions = load('HarmonyPermissions')
const generated = load('Language/GeneratedStringResources')
const { harmonyText } = load('Language/HarmonyAppLanguage', name => name === './GeneratedStringResources' ? generated : {})
const { MoviePilotRepository } = load('MoviePilotRepository', name => ({
  './DownloadTaskSettings': model, './HarmonyPermissions': permissions,
})[name] ?? {})
const target = { owner: 9, hash: 'b'.repeat(40), downloader: '甲 / 乙' }
const client = { name: target.downloader, type: 'qbittorrent' }
const row = { ...target, title: '任务', state: 'downloading', download_limit: 32, upload_limit: 4,
  tags: ['原标签'], save_path: '/old', trackers: ['https://original.invalid'] }
const report = { ...target, current_save_path: '/old', target_save_path: '/new', changed: true, executed: false }

/** 正常 HTTP 回执可以携带业务失败。 */
function response(value) { return { status: 200, body: JSON.stringify(value) } }
/** 只给当前测试账号管理权限，不需要高级配置权限。 */
function harness(locale = 'zh-CN') {
  const calls = []
  const alerts = []
  const repo = Object.assign(Object.create(MoviePilotRepository.prototype), {
    nativePasskeySessionGeneration: target.owner,
    permissionState: { status: 'resolved', permissions: { manage: true, features: {} } },
    get: async (parts, query, slash) => {
      calls.push(['GET', parts.join('/'), query?.name, slash])
      if (parts[1] === 'clients') return response([client])
      if (parts.length === 1) return response([row, { ...row, downloader: '同哈希' }])
      return response({ success: false })
    },
    deleteReq: async (parts, query) => {
      calls.push(['DELETE', parts.join('/'), query.name])
      return response({ success: false })
    },
    postJson: async (parts, body) => {
      const payload = JSON.parse(body)
      calls.push(['POST', parts.join('/'), payload])
      return response({ success: true, data: { ...report, executed: payload.execute } })
    },
    buildEndpointUrlSafe: segments => segments.join('/'),
  })
  const { Page } = load('Page', undefined, { ...model, harmonyText, MoviePilotRepository: { shared: () => repo } })
  const languageResources = {
    'en_US': strings,
    'zh_CN': JSON.parse(fs.readFileSync(new URL('../../harmony/entry/src/main/resources/zh_CN/element/string.json',
      import.meta.url), 'utf8')).string,
  }
  const resourceManager = {
    getOverrideConfiguration: () => ({}),
    getOverrideResourceManager: ({ locale: configLocale }) => ({
      getStringByNameSync: (key, ...args) => {
        const value = languageResources[configLocale].find(item => item.name === key)?.value
        return value?.replace(/%[sd]/g, () => String(args.shift()))
      },
    }),
  }
  const view = Object.assign(new Page(), { locale, owner: 9, generation: 0, busy: false, failed: false, loading: false,
    showEditor: false, tasks: [row], getUIContext: () => ({
      getHostContext: () => ({ resourceManager }),
      showAlertDialog: dialog => alerts.push(dialog),
    }) })
  return { view, repo, calls, alerts }
}

test('真实页面按下载器与哈希定位，部分失败只重试剩余操作', async () => {
  const { repo, view, calls } = harness()
  await view.loadDownloads()
  assert.equal(view.tasks.length, 2)
  await view.openEditor(view.tasks[0])
  assert.deepEqual(calls.at(-1), ['GET', 'download', target.downloader, true])
  assert.equal(view.showEditor, true)
  const patch = []
  repo.transport = { execute: async (path, method, _, body) => {
    assert.equal(path, 'download/' + row.hash)
    assert.equal(method, 'PATCH')
    patch.push(JSON.parse(body))
    const success = patch.length === 2
    const results = success ? [{ operation: 'category', success }] :
      ['limits', 'tags', 'trackers', 'save_path', 'category'].map(operation => ({ operation, success: operation !== 'category' }))
    return response({ success, data: { ...target, results } })
  } }
  const fields = { download_limit: 0, upload_limit: 1.5, ratio_limit: -2, seeding_time_limit: -1,
    save_path: '/next', category: '电影' }
  for (const [field, value] of Object.entries(fields)) view.editField(field, String(value))
  view.editField('tags', 'A B，C,A B')
  view.editField('trackers', 'udp://tracker.invalid:9020/a?b,c\nhttps://t.invalid')
  await view.saveEditor()
  assert.deepEqual(patch[0], { ...fields, downloader: row.downloader, tags: ['A B', 'C'],
    trackers: ['udp://tracker.invalid:9020/a?b,c', 'https://t.invalid'] })
  assert.match(view.editorNotice, /下载器分类/)
  assert.equal(view.showEditor, true)
  assert.equal(view.draft.tags, '')
  await view.saveEditor()
  assert.deepEqual(patch[1], { downloader: row.downloader, category: '电影' })
  assert.equal(view.showEditor, false)
})

test('无有效快照或任务重复不能编辑，隐藏字段与零限速按类型处理', () => {
  const editor = (type, tasks = [row]) => new model.DownloadTaskSettings(target, [{ ...client, type }], tasks)
  for (const rows of [[row, row], [], [target], [{ ...row, download_limit: false }]]) {
    assert.throws(() => editor('qbittorrent', rows))
  }
  assert.throws(() => editor('unknown'))
  assert.throws(() => new model.DownloadTaskSettings(target, [client, client], [row]))
  assert.equal(model.editableDownload({ ...target, hash: 'id' }), false)
  const r = editor('rtorrent')
  Object.assign(r.draft, { ratio_limit: '3', category: 'a', trackers: 'xxx', download_limit: '32.0' })
  assert.equal(r.submission(), undefined)
  const t = editor('transmission')
  assert.equal(t.supports('category'), false)
  for (const [key, value] of [['download_limit', '-1'], ['upload_limit', 'NaN'], ['ratio_limit', '1e500'],
    ['seeding_time_limit', '0.4'], ['trackers', 'ftp://host.invalid']]) {
    t.draft[key] = value
    assert.throws(() => t.submission())
    t.draft[key] = ''
  }
})

test('错实例、重复、矛盾、过期回执均不能覆盖草稿，缺项可重试', () => {
  const editor = new model.DownloadTaskSettings(target, [client], [row])
  editor.draft.tags = 'A'
  editor.draft.category = 'B'
  const request = editor.submission()
  const tag = { operation: 'tags', success: true }
  for (const data of [{ ...row, downloader: '另一实例', results: [tag] }, { ...row, results: [tag, tag] },
    { ...row, results: [tag, { operation: 'category', success: true }] },
    { ...row, results: [tag, { operation: 'limits', success: false }] }]) {
    assert.throws(() => editor.accept(request, { success: false, data }))
    assert.equal(editor.draft.tags, 'A')
  }
  const receipt = { success: false, data: { ...row, results: [tag] } }
  editor.draft.tags = 'A,C'
  assert.deepEqual([...editor.accept(request, receipt)], ['category'])
  assert.equal(editor.draft.tags, 'C')
  assert.throws(() => editor.accept(request, receipt))
})

test('归类必须在预览后确认，路径期望值完整且只能执行一次', async () => {
  const { repo, calls, alerts, view } = harness()
  await view.openEditor(row)
  view.editField('tags', '待保存')
  view.mediaCategory = '影视'
  view.rename = true
  await view.classify(view.editor)
  assert.equal(calls.at(-1)[2].execute, false)
  assert.match(alerts[0].message, /\/old.*\n.*\/new/)
  alerts[0].secondaryButton.action()
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(calls.at(-1), ['POST', 'download/' + row.hash + '/classify-source', {
    downloader: row.downloader, media_category: '影视', smart_rename: true, execute: true,
    expected_current_path: '/old', expected_target_path: '/new', expected_content_path: null, expected_root_name: null,
  }])
  assert.equal(view.draft.save_path, '/new')
  assert.equal(view.draft.tags, '待保存')
  alerts[0].secondaryButton.action()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(view.busy, false)
  assert.equal(calls.filter(call => call[2]?.execute).length, 1)
  view.editField('save_path', '/custom')
  assert.equal(view.editor.pathEdited(), true)
  await assert.rejects(repo.classifyDownload(view.editor, '', false))
})

test('拒绝条件变化、路径漂移、重复确认以及未实际执行的归类结果', async () => {
  const { repo } = harness()
  const editor = await repo.downloadSettings(target)
  const plan = await repo.classifyDownload(editor, '', true)
  await assert.rejects(repo.classifyDownload(editor, '修改', true, plan))
  repo.postJson = async () => response({ success: true, data: { ...report, target_save_path: '/drift', executed: true } })
  await assert.rejects(repo.classifyDownload(editor, '', true, plan))
  await assert.rejects(repo.classifyDownload(editor, '', true, plan))
  assert.equal(editor.draft.save_path, '/old')
})

test('跨账号回执及功能权限变更均拦截，删除必须确认且不能误报业务成功', async () => {
  const { repo, view, calls, alerts } = harness()
  view.confirmDelete(row)
  assert.equal(calls.length, 0)
  assert.match(alerts[0].message, /源文件/)
  alerts[0].secondaryButton.action()
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(calls[0], ['DELETE', 'download/' + target.hash, target.downloader])
  assert.match(view.notice, /失败/)
  await view.changeTask(row, false)
  assert.equal(calls[1][1], 'download/stop/' + target.hash)
  assert.match(view.notice, /失败/)
  const editor = await repo.downloadSettings(target)
  editor.draft.tags = 'A'
  repo.permissionState.permissions.features['manage.downloading'] = false
  await assert.rejects(repo.changeDownload(target, 'start'))
  assert.equal(view.actionable(row), false)
  repo.permissionState.permissions.features['manage.downloading'] = true
  repo.transport = { execute: async () => {
    repo.nativePasskeySessionGeneration++
    return response({ success: true, data: { ...target, results: [{ operation: 'tags', success: true }] } })
  } }
  await assert.rejects(repo.saveDownloadSettings(editor))
  assert.equal(editor.draft.tags, 'A')
  await assert.rejects(repo.downloadSettings(target))
})

test('品牌加载失败仍能查看，列表错误与空列表分离', async () => {
  const { repo, view } = harness()
  repo.downloadClients = async () => { throw new Error('offline') }
  await view.loadDownloads()
  assert.equal(view.tasks.length, 2)
  assert.equal(view.failed, false)
  repo.get = async () => response({ success: false, data: [] })
  await view.loadDownloads()
  assert.equal(view.failed, true)
})

/** 系统确认框读取应用选择的语言，实例名和任务名仍由任务提供。 */
test('下载删除提示使用英语并保留实例和任务名称', () => {
  const { view, alerts, calls } = harness('en-US')
  view.confirmDelete(row)
  assert.equal(alerts[0].title, 'Delete download task and files?')
  assert.equal(alerts[0].message, '甲 / 乙 · 任务\nDownloaded files will also be deleted. This cannot be undone.')
  assert.equal(alerts[0].primaryButton.value, 'Cancel')
  assert.equal(alerts[0].secondaryButton.value, 'Delete')
  assert.deepEqual(calls, [])
})
