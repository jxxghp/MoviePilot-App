/** 编译并执行实际 Harmony 工作流仓库与页面方法，验证 CAS、无损定义保存和冲突草稿保护。 */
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
const repositorySource = fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'), 'utf8')
const pageSource = fs.readFileSync(path.join(root,
  'harmony/features/automation/src/main/ets/AutomationPages.ets'), 'utf8')

/** 使用 SDK TypeScript 转译实际 ETS 方法，ArkTS 严格类型由 HAP 门禁检查。 */
function compile(source) {
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0)
  return result.outputText
}

const compiledRepository = compile(repositorySource)

/** 创建隔离的仓库实例，传输边界可控但解析与序列化执行生产代码。 */
function repository() {
  const exports = {}
  vm.runInNewContext(compiledRepository, { exports, require: () => ({}) })
  const instance = Object.create(exports.MoviePilotRepository.prototype)
  instance.resolveImageUrl = value => value ?? ''
  return { instance, WorkflowRepository: exports.MoviePilotRepository }
}

/** 返回包含未编辑扩展字段与运行状态的完整工作流详情夹具。 */
function workflowRecord(revision = 7) {
  return {
    id: 51, name: '定义名称', description: '定义描述', timer: '0 */6 * * *', trigger_type: 'timer', event_type: '',
    definition_revision: revision, state: 'R', result: 'active-run', run_count: 19, current_action: 'node-a',
    execution_state: { cursor: 2 }, execution_config: { retry: 3 }, add_time: '2025-01-01', custom_extension: { keep: true },
    actions: [{
      id: 'node-a', type: 'Action', name: '读取', description: '', position: { x: 20, y: 40, locked: true },
      data: { action: 'fetch', custom_value: 'preserve' }, timeout: 30, fail_policy: 'stop', plugin_extension: { v: 2 },
    }, { id: 'node-b', type: 'Action', name: '完成', position: { x: 260, y: 40 }, data: {} }],
    flows: [{ id: 'edge-a', source: 'node-a', target: 'node-b', animated: true,
      condition: 'when_ready', route_extension: { label: 'keep' } }],
  }
}

/** 将仓库响应封装成后端标准 data 对象。 */
function response(data, status = 200) { return { status, body: JSON.stringify({ success: true, data }) } }

/** 从实际页面源提取单个类方法，避免在测试中复制页面业务实现。 */
function extractPageMethod(name) {
  const start = pageSource.search(new RegExp(`^  (?:(?:private|public)\\s+)?(?:async\\s+)?${name}\\(`, 'm'))
  assert.ok(start >= 0, `未找到实际页面方法 ${name}`)
  const end = pageSource.indexOf('\n  }', start)
  assert.ok(end >= 0, `未找到实际页面方法结尾 ${name}`)
  return pageSource.slice(start, end + 4)
}

const helperStart = pageSource.indexOf('const NODE_CARD_W: number')
const componentStart = pageSource.indexOf('/**\n * 鸿蒙工作流中心与全屏可编辑节点画布')
const pageHelpers = pageSource.slice(helperStart, componentStart)
const pageMethods = ['enterCanvas', 'retryCanvasDetail', 'filteredCatalog', 'appendNodeFromCatalog', 'saveCanvas', 'loadSharePage']
const compiledPage = compile(`${pageHelpers}\nexports.Page = class { ${pageMethods.map(extractPageMethod).join('\n')} }`)

/** 创建带编辑状态的页面实例，实际调用页面读取门禁和保存实现。 */
function page(repo) {
  const exports = {}
  vm.runInNewContext(compiledPage, {
    exports,
    MoviePilotRepository: { shared: () => repo, allowsWorkflowAction: repo.constructor.allowsWorkflowAction },
    HarmonyWorkflowCanvasPage: { SHARE_PAGE_SIZE: 30 },
  })
  return Object.assign(new exports.Page(), {
    workflows: [], canvasWorkflow: null, canvasNodes: [], canvasEdges: [], actionCatalog: [], canvasLoading: false,
    canvasSaving: false, canvasDirty: false, canvasMode: false, canvasDetailLoaded: false,
    canvasDetailError: '', canvasRequestId: 0, canvasReady: false, selectedNodeId: '',
    scaleVal: 0.9, offsetX: 18, offsetY: 24, notice: '', showAddNodeSheet: false,
    drawEdges: () => {},
    shares: [], shareName: '', appliedShareName: '', shareDraft: '', shareOwner: -1,
    shareGeneration: 0, shareNextPage: 1, failedSharePage: 0, sharesHaveMore: false,
    sharesReady: false, loadingShares: false, loadingMoreShares: false,
  })
}

test('资源开关约束工作流动作目录、关键字查询和旧选项点击，不删除既有节点', () => {
  const { instance } = repository()
  const view = page(instance)
  const types = ['AddDownloadAction', 'FetchDownloadsAction', 'FetchRssAction', 'FetchTorrentsAction', 'FilterTorrentsAction', 'ScanFileAction']
  const actionCatalog = types.map(type => ({ type, name: type, description: '' }))
  Object.assign(view, { resourceSearchEnable: false, actionCatalog, nodeSearchQuery: '', canvasDetailLoaded: true,
    canvasNodes: [{ id: 'before', type: 'FetchTorrentsAction' }] })
  assert.deepEqual(view.filteredCatalog().map(x => x.type), ['ScanFileAction'])
  view.nodeSearchQuery = 'torrent'
  assert.equal(view.filteredCatalog().length, 0)
  view.appendNodeFromCatalog(actionCatalog[0])
  assert.equal(view.canvasNodes.length, 1)
  assert.equal(view.canvasNodes[0].id, 'before')
  view.resourceSearchEnable = true
  assert.equal(view.filteredCatalog().length, 2)
})

test('工作流目录用原关键词续页，503 后继续原页，重复批次后读到第三页', async () => {
  const { instance } = repository()
  const received = []
  const first = Array.from({ length: 30 }, (_, index) => ({ id: index + 1, name: `模板 ${index + 1}` }))
  let triedPageTwo = false
  instance.authLifecycleGeneration = () => 7
  instance.get = async (segments, query) => {
    assert.equal(segments.join('/'), 'workflow/shares')
    assert.equal(query.count, '30')
    assert.equal(query.name, '影视归档')
    received.push(query.page)
    if (query.page === '2' && !triedPageTwo) {
      triedPageTwo = true
      return response([], 503)
    }
    return response(query.page === '3' ? [{ id: 61, name: '较早模板' }] : first)
  }
  const target = page(instance)
  target.shareName = '影视归档'
  await target.loadSharePage(true)
  assert.equal(target.shares.length, 30)
  await target.loadSharePage(false)
  assert.equal(target.failedSharePage, 2)
  assert.equal(target.shares.length, 30)
  await target.loadSharePage(false)
  assert.equal(target.sharesHaveMore, true)
  assert.equal(target.shares.length, 30)
  await target.loadSharePage(false)
  assert.equal(target.shares.at(-1).id, 61)
  assert.equal(target.sharesHaveMore, false)
  assert.deepEqual(received, ['1', '2', '2', '3'])
})

test('切换账号后旧工作流分享结果不能覆盖新目录', async () => {
  const { instance } = repository()
  let auth = 5
  let deliver
  instance.authLifecycleGeneration = () => auth
  instance.get = () => new Promise(resolve => { deliver = resolve })
  const target = page(instance)
  target.shareDraft = '旧搜索'
  target.shareName = '旧搜索'
  const old = target.loadSharePage(true)
  auth += 1
  instance.get = async (_segments, query) => {
    assert.equal(query.name, undefined)
    return response([{ id: 12, name: '当前工作流' }])
  }
  await target.loadSharePage(true)
  deliver(response([{ id: 61, name: '旧工作流' }]))
  await old
  assert.equal(target.shares.length, 1)
  assert.equal(target.shares[0].id, 12)
})

test('详情读取保留 definition_revision，缺版本和结构不完整不允许当作可保存详情', async () => {
  const { instance } = repository()
  instance.get = async () => response(workflowRecord())
  const detail = await instance.fetchWorkflowDetail(51)
  assert.equal(detail.definitionRevision, 7)
  assert.equal(JSON.parse(detail.rawJson).custom_extension.keep, true)

  instance.get = async () => response({ ...workflowRecord(), definition_revision: undefined })
  const oldBackend = await instance.fetchWorkflowDetail(51)
  assert.equal(oldBackend.definitionRevision, -1)
  assert.equal(await instance.fetchWorkflowDetail(51).then(item => item.definitionRevision), -1)

  instance.get = async () => response({ ...workflowRecord(), actions: undefined })
  assert.equal(await instance.fetchWorkflowDetail(51), null)
  instance.get = async () => response({ ...workflowRecord(), actions: [null] })
  assert.equal(await instance.fetchWorkflowDetail(51), null)
  for (const field of ['actions', 'flows']) {
    for (const value of [undefined, {}, 'bad']) {
      instance.get = async () => response({ ...workflowRecord(), [field]: value })
      assert.equal(await instance.fetchWorkflowDetail(51), null)
    }
  }
  for (const nodePatch of [{ data: [] }, { position: 'bad' }, { position: { x: 'bad', y: 1 } }, { timeout: '30' }, { name: {} }]) {
    const record = workflowRecord()
    record.actions[0] = { ...record.actions[0], ...nodePatch }
    instance.get = async () => response(record)
    assert.equal(await instance.fetchWorkflowDetail(51), null)
  }
  for (const success of [undefined, null, false, 'true', 'false', 1]) {
    instance.get = async () => ({ status: 200, body: JSON.stringify({ success, data: workflowRecord() }) })
    assert.equal(await instance.fetchWorkflowDetail(51), null)
  }
})

test('重复节点、连线身份及悬空端点不能作为可保存详情，匿名连线身份也不能碰撞', async () => {
  const { instance } = repository()
  const valid = workflowRecord()
  const malformed = [
    { ...valid, actions: [...valid.actions, { ...valid.actions[0] }] },
    { ...valid, actions: [{ ...valid.actions[0], id: '   ' }, valid.actions[1]] },
    { ...valid, flows: [...valid.flows, { ...valid.flows[0] }] },
    { ...valid, flows: [{ ...valid.flows[0], source: 'missing' }] },
    { ...valid, flows: [{ ...valid.flows[0], target: 'missing' }] },
    { ...valid, flows: [{ ...valid.flows[0], id: '   ' }] },
    { ...valid, flows: [{ ...valid.flows[0], id: null }, { ...valid.flows[0], id: 'e_0' }] },
    { ...valid, actions: null },
  ]
  for (const record of malformed) {
    instance.get = async () => response(record)
    assert.equal(await instance.fetchWorkflowDetail(51), null)
  }
  instance.get = async () => response(valid)
  assert.ok(await instance.fetchWorkflowDetail(51))
})

test('合法空图和 null 数组未修改时原样保留，新增节点或连线后只替换变动数组', async () => {
  const { instance } = repository()
  for (const arrays of [{ actions: null, flows: null }, { actions: [], flows: null }, { actions: null, flows: [] }]) {
    const original = { ...workflowRecord(), ...arrays }
    instance.get = async () => response(original)
    const item = await instance.fetchWorkflowDetail(51)
    assert.ok(item)
    assert.equal(item.actions.length, 0)
    assert.equal(item.flows.length, 0)
    item.description = '仅修改描述'
    instance.putJson = async (_segments, body) => {
      const payload = JSON.parse(body)
      assert.deepEqual(payload.actions, arrays.actions)
      assert.deepEqual(payload.flows, arrays.flows)
      assert.deepEqual(payload.custom_extension, original.custom_extension)
      return response(null)
    }
    assert.equal((await instance.updateWorkflow(item)).ok, true)
    item.actions = [{ id: 'new-node', name: '新节点', type: 'Action', posX: 10, posY: 20, dataJson: '{}' }]
    instance.putJson = async (_segments, body) => {
      const payload = JSON.parse(body)
      assert.equal(payload.actions[0].id, 'new-node')
      assert.deepEqual(payload.flows, arrays.flows)
      return response(null)
    }
    assert.equal((await instance.updateWorkflow(item)).ok, true)
  }
  const original = { ...workflowRecord(), flows: null }
  instance.get = async () => response(original)
  const item = await instance.fetchWorkflowDetail(51)
  item.flows = [{ id: 'new-edge', source: 'node-a', target: 'node-b', animated: false }]
  instance.putJson = async (_segments, body) => {
    const payload = JSON.parse(body)
    assert.deepEqual(payload.actions, original.actions)
    assert.equal(payload.flows[0].id, 'new-edge')
    return response(null)
  }
  assert.equal((await instance.updateWorkflow(item)).ok, true)
})

test('CAS PUT 携带期望版本，保留顶层/节点/边扩展字段并完全排除运行态字段', async () => {
  const { instance } = repository()
  const original = workflowRecord()
  instance.putJson = async (segments, body) => {
    assert.deepEqual(Array.from(segments), ['workflow', '51'])
    const payload = JSON.parse(body)
    assert.equal(payload.expected_definition_revision, 7)
    assert.equal('definition_revision' in payload, false)
    for (const key of ['state', 'result', 'run_count', 'current_action', 'execution_state']) {
      assert.equal(key in payload, false, `禁止回写 ${key}`)
    }
    assert.equal(payload.add_time, '2025-01-01')
    assert.deepEqual(payload.custom_extension, { keep: true })
    assert.equal(payload.execution_config.retry, 3)
    assert.deepEqual(payload.actions[0].position, { x: 20, y: 40, locked: true })
    assert.deepEqual(payload.actions[0].data, { action: 'fetch', custom_value: 'preserve' })
    assert.deepEqual(payload.actions[0].plugin_extension, { v: 2 })
    assert.deepEqual(payload.flows[0].route_extension, { label: 'keep' })
    assert.equal(payload.flows[0].condition, 'when_ready')
    return response(null)
  }
  instance.get = async () => response(original)
  const item = await instance.fetchWorkflowDetail(51)
  item.description = '修改后的描述'
  assert.equal((await instance.updateWorkflow(item)).ok, true)
})

test('缺版本、428 和 409 都有明确结果，冲突不执行第二次写入', async () => {
  const { instance } = repository()
  const item = { id: 51, name: '工作流', description: '', timer: '', state: 'W', runCount: 0,
    actionCount: 0, actions: [], flows: [], rawJson: JSON.stringify(workflowRecord()), definitionRevision: -1 }
  assert.match((await instance.updateWorkflow(item)).message, /升级 MoviePilot 后端/)
  item.definitionRevision = 7
  let status = 428
  let writes = 0
  instance.putJson = async () => { writes++; return response(null, status) }
  assert.match((await instance.updateWorkflow(item)).message, /升级 MoviePilot 后端/)
  status = 409
  const conflict = await instance.updateWorkflow(item)
  assert.equal(conflict.ok, false)
  assert.match(conflict.message, /重新加载详情/)
  assert.equal(writes, 2)
})

test('200 空对象或缺少布尔 success 的工作流更新回执不推进版本', async () => {
  const { instance } = repository()
  const item = { id: 51, name: '工作流', description: '', timer: '', state: 'W', runCount: 0,
    actionCount: 0, actions: [], flows: [], rawJson: JSON.stringify(workflowRecord()), definitionRevision: 7 }
  for (const body of ['', 'broken', '{}', '{"success":"true"}', '{"success":1}', '{"success":false}']) {
    instance.putJson = async () => ({ status: 200, body })
    assert.equal((await instance.updateWorkflow(item)).ok, false)
    instance.postJson = async () => ({ status: 200, body })
    assert.equal((await instance.createWorkflow('new', '', 'manual', '', '')).ok, false)
  }
})

test('未编辑的空值与缺省坐标保持原始定义，匿名边扩展不丢失', async () => {
  const { instance } = repository()
  const original = workflowRecord()
  Object.assign(original, { description: null, timer: null, trigger_type: null, event_type: null })
  original.actions[0] = { id: 'node-a', type: null, name: null, position: null, data: null,
    timeout: null, fail_policy: null, plugin_extension: { preserved: true } }
  original.flows[0] = { source: 'node-a', target: 'node-b', animated: null, condition: null, extra: { keep: true } }
  instance.get = async () => response(original)
  const item = await instance.fetchWorkflowDetail(51)
  assert.ok(item)
  instance.putJson = async (_segments, body) => {
    const saved = JSON.parse(body)
    for (const key of ['description', 'timer', 'trigger_type', 'event_type']) assert.equal(saved[key], null)
    assert.equal(saved.actions[0].position, null)
    assert.equal(saved.actions[0].data, null)
    assert.equal(saved.actions[0].name, null)
    assert.equal(saved.actions[0].type, null)
    assert.equal(saved.flows[0].animated, null)
    assert.equal('id' in saved.flows[0], false)
    assert.deepEqual(saved.flows[0].extra, { keep: true })
    return response(null)
  }
  assert.equal((await instance.updateWorkflow(item)).ok, true)
  // 修改另一节点及匿名连线条件时，原节点的空值与连线的缺省身份仍须保留。
  item.actions[1].name = '完成草稿'
  item.flows[0].condition = 'ready'
  assert.equal((await instance.updateWorkflow(item)).ok, true)
})

test('详情失败或无版本时画布锁定，重试读取完整详情后才开启编辑与保存', async () => {
  const { instance } = repository()
  let detail = null
  instance.fetchWorkflowDetail = async () => detail
  instance.fetchWorkflowActionCatalog = async () => []
  instance.updateWorkflow = async () => ({ ok: true, message: 'saved' })
  const view = page(instance)
  await view.enterCanvas({ id: 51, name: '工作流', actions: [], flows: [] })
  assert.equal(view.canvasDetailLoaded, false)
  assert.match(view.canvasDetailError, /读取失败/)
  view.canvasDirty = true
  await view.saveCanvas()
  assert.equal(view.canvasDirty, true)
  assert.equal(view.notice, view.canvasDetailError)

  detail = { id: 51, name: '工作流', description: '', timer: '', state: 'R', runCount: 3,
    actionCount: 1, actions: [{ id: 'node-a', type: 'Action', name: '节点', posX: 0, posY: 0 }],
    flows: [], rawJson: JSON.stringify(workflowRecord()), definitionRevision: -1 }
  await view.retryCanvasDetail()
  assert.equal(view.canvasDetailLoaded, false)
  assert.match(view.canvasDetailError, /升级 MoviePilot 后端/)

  detail = { ...detail, definitionRevision: 7 }
  await view.retryCanvasDetail()
  assert.equal(view.canvasDetailLoaded, true)
  assert.equal(view.canvasNodes.length, 1)
})

test('409 保存保留画布草稿与版本，成功保存将本地版本递增避免误冲突', async () => {
  const { instance } = repository()
  let outcome = { ok: false, message: '工作流已被其他操作修改，请重新加载详情后再保存' }
  const writes = []
  instance.updateWorkflow = async item => { writes.push({ definitionRevision: item.definitionRevision }); return outcome }
  const view = page(instance)
  view.canvasMode = true
  view.canvasDetailLoaded = true
  view.canvasWorkflow = { id: 51, name: '工作流', description: '', timer: '', state: 'R', runCount: 4,
    actionCount: 1, actions: [], flows: [], rawJson: JSON.stringify(workflowRecord()), definitionRevision: 7 }
  view.canvasNodes = [{ id: 'draft-node', name: '草稿', type: 'Action', posX: 1, posY: 2 }]
  view.canvasEdges = [{ id: 'draft-edge', source: 'draft-node', target: 'other', animated: true }]
  view.canvasDirty = true
  await view.saveCanvas()
  assert.equal(view.canvasDirty, true)
  assert.equal(view.canvasWorkflow.definitionRevision, 7)
  assert.equal(view.canvasNodes[0].id, 'draft-node')
  assert.match(view.notice, /重新加载详情/)

  outcome = { ok: true, message: '已保存' }
  await view.saveCanvas()
  assert.equal(view.canvasDirty, false)
  assert.equal(view.canvasWorkflow.definitionRevision, 8)
  assert.equal(writes.at(-1).definitionRevision, 7)
})

test('严格业务回执失败不清草稿，保存进行时禁止编辑，离开后旧回执不覆盖新页面', async () => {
  const { instance } = repository()
  instance.get = async () => response(workflowRecord())
  const detail = await instance.fetchWorkflowDetail(51)
  const view = page(instance)
  Object.assign(view, { canvasMode: true, canvasDetailLoaded: true, canvasWorkflow: detail,
    canvasNodes: detail.actions.slice(), canvasEdges: detail.flows.slice(), canvasDirty: true })
  instance.putJson = async () => ({ status: 200, body: '{}' })
  await view.saveCanvas()
  assert.equal(view.canvasDirty, true)
  assert.equal(view.canvasWorkflow.definitionRevision, 7)
  let release
  instance.putJson = async () => new Promise(resolve => { release = resolve })
  const pending = view.saveCanvas()
  assert.equal(view.canvasSaving, true)
  const count = view.canvasNodes.length
  view.appendNodeFromCatalog({ type: 'Action', name: 'must-not-add' })
  assert.equal(view.canvasNodes.length, count)
  view.canvasRequestId++
  view.canvasWorkflow = { ...detail, id: 52, definitionRevision: 10 }
  view.canvasDirty = true
  release(response(null))
  await pending
  assert.equal(view.canvasWorkflow.id, 52)
  assert.equal(view.canvasWorkflow.definitionRevision, 10)
  assert.equal(view.canvasDirty, true)
})

