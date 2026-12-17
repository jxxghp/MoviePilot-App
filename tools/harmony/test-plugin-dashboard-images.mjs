/** 执行真实鸿蒙图片规划器及展示块提取器，覆盖图片不被文字聚合吞掉的边界。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdk = process.env.DEVECO_SDK_HOME ?? '/Applications/DevEco-Studio.app/Contents/sdk'
const ts = require(process.env.TYPESCRIPT_PATH ?? path.join(sdk,
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'))
const sourceDir = 'harmony/commons/plugin_host/src/main/ets/'

/** 编译生产 ArkTS 纯逻辑；系统 UI 导入不会参与节点规划。 */
function compile(source, imports = {}) {
  const compiled = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, require: id => imports[id] ?? {} })
  return exports
}

const images = compile(fs.readFileSync(path.join(root, sourceDir, 'PluginDataImages.ets'), 'utf8'))
const view = fs.readFileSync(path.join(root, sourceDir, 'NativePluginFormView.ets'), 'utf8')
const extractors = compile(view.slice(0, view.indexOf('@Component'))
  + '\nexports.extractDataBlocks = extractDataBlocks;', { './PluginDataImages': images })
const page = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/plugin-dashboard-images.json'), 'utf8')).page
const base = 'https://server.example.test/moviepilot'

/** 返回与 ArkUI 实际消费相同的块模型。 */
function blocks(nodes) {
  const result = []
  extractors.extractDataBlocks(nodes, result, base)
  return JSON.parse(JSON.stringify(result))
}

test('真实 div→VBtn→VImg 结构保留 120×33、contain、圆角与显式居中，不显示 tooltip', () => {
  const [block] = blocks([page[0]])
  assert.equal(block.kind, 'image')
  assert.equal(block.body, '')
  const [image] = block.images
  assert.equal(image.width, 120)
  assert.equal(image.height, 33)
  assert.equal(image.radius, 6)
  assert.equal(image.cover, false)
  assert.equal(image.centered, true)
  assert.equal(image.alt, '阿里云')
})

test('链接和文字包装保留图片及单份文字，children 别名不重复提取', () => {
  const result = blocks([page[1]])
  assert.equal(result.filter(block => block.body === '富文本说明').length, 1)
  assert.equal(result.flatMap(block => block.images ?? []).length, 1)
  const node = { component: 'div', children: [page[0]], content: [page[0]] }
  assert.equal(images.collectPluginDataImages(node, base).length, 1)
})

test('轮播支持 item 自带 src 与嵌套图片，继承高度并保留图片自身尺寸和 CSS 比例', () => {
  const [carousel] = blocks([page[2]])
  assert.equal(carousel.kind, 'carousel')
  assert.deepEqual(carousel.images.map(image => image.height), [80, 80])
  const node = structuredClone(page[2])
  node.content[1].content[0].props.style = 'width: 120px; aspect-ratio: 4 / 1; border-radius: 0px'
  const own = blocks([node])[0].images[1]
  assert.equal(own.height, 30)
  assert.equal(own.radius, 0)
})

test('表格保留图片，表头和全部行共用列宽；纯文字行不挤动后续列', () => {
  const [table] = blocks([page[3]])
  assert.deepEqual(table.headers, ['标识', '名称'])
  assert.deepEqual(table.rows, [['', '图片行'], ['无标识', '文字行']])
  assert.equal(table.cellImages[0][0][0].width, 120)
  assert.deepEqual(table.columnWidths, [120, 108])
})

test('卡片与告警保留全部图片；含图片的多列容器不能被聚合成无图 KPI', () => {
  const nodes = ['VCard', 'VAlert', 'VRow'].map(component => ({ component, props: { title: '标题' },
    content: [{ component: 'VCol', content: [page[0], { component: 'span', text: '余额' }, { component: 'span', text: '42' }] },
      { component: 'VCol', content: [page[0], { component: 'span', text: '状态' }, { component: 'span', text: '正常' }] }] }))
  for (const node of nodes) {
    const result = blocks([node])
    assert.equal(result.flatMap(block => block.images ?? []).length, 2)
    assert.ok(result.every(block => block.kind !== 'stat_grid'))
  }
})

test('安全图片入口保留同源部署路径且拒绝脚本、本地文件、协议相对地址和 URL 凭据', () => {
  assert.equal(images.resolvePluginDataImageSource('/api/v1/plugin/logo', base), `${base}/api/v1/plugin/logo`)
  for (const bad of ['javascript:alert(1)', 'file:///etc/passwd', '//external.test/a.png',
    'https://user:password@external.test/a.png', 'https://external.test/\u0000a.png', 'data:text/html;base64,AA==']) {
    assert.equal(images.resolvePluginDataImageSource(bad, base), '')
  }
  assert.deepEqual(blocks([{ component: 'script', content: [page[0]] }]), [])
})

test('极端图片尺寸和宽高比仍产生有限的原生布局', () => {
  const [image] = images.collectPluginDataImages({ component: 'VImg',
    props: { src: 'https://images.example.test/a.png', width: 999999, 'aspect-ratio': '1e-309' } }, base)
  assert.equal(image.width, 4096)
  assert.equal(image.height, 4096)
})

test('仪表盘共用渲染器保留原生环图值、带分类序列与暂无数据提示', () => {
  const cards = extractors.pluginDashboardBlocks([
    { component: 'VApexChart', props: { options: { chart: { type: 'donut' }, title: { text: '任务分布' },
      labels: ['整理', '签到'] }, series: [18, 12] } },
    { component: 'VChart', props: { type: 'bar', series: [{ name: '存量', data: [[2025, -5], { x: '当前', y: 12 }] }] } },
    { component: 'VApexChart', props: { options: { noData: { text: '暂无样本' } }, series: [null] } },
  ], base)
  assert.equal(cards[0].title, '任务分布')
  assert.deepEqual(JSON.parse(JSON.stringify(cards[0].chart)), {
    type: 'donut', points: [{ label: '整理', value: 18 }, { label: '签到', value: 12 }],
  })
  assert.deepEqual(JSON.parse(JSON.stringify(cards[1].chart.points)), [
    { label: '存量 · 2025', value: -5 }, { label: '存量 · 当前', value: 12 },
  ])
  assert.equal(cards[2].body, '暂无样本')
  assert.equal(cards[2].chart.points.length, 0)
})

test('深层或超大卡片跳过，同一卡片中的有效节点可正常展示', () => {
  let deep = { component: 'span', text: '太深' }
  for (let level = 0; level < 25; level++) { deep = { component: 'div', children: [deep] } }
  assert.equal(extractors.pluginDashboardBlocks([deep], base).length, 0)
  assert.equal(extractors.pluginDashboardBlocks(Array(1201).fill(deep), base).length, 0)
  assert.equal(extractors.pluginDashboardBlocks([null, false, { component: 'span', text: '有效' }], base)[0].body, '有效')
})
