/** 编译执行鸿蒙插件市场三维筛选纯逻辑，覆盖作者、标签、仓库及刷新保留规则。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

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
const source = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/PluginMarketFacets.ets'), 'utf8')
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)
const exports = {}
vm.runInNewContext(compiled.outputText, { exports })
const {
  filterPluginMarketItems, parseHarmonyPluginAuthors, parseHarmonyPluginLabels,
  pluginMarketFacetSnapshot, pluginMarketRepositoryKey,
  prunePluginMarketFacetSelection,
} = exports

const items = [
  { id: 'a', pluginAuthor: 'Alice Smith，Bob', pluginLabel: '视频，电影 工具', repoUrl: 'https://github.com/acme/plugins.git' },
  { id: 'b', pluginAuthor: 'Carol', pluginLabel: '音乐', repoUrl: 'https://github.com/acme/plugins/tree/dev' },
  { id: 'c', pluginAuthor: 'Alice Smith', pluginLabel: '音乐', repoUrl: 'local://plugin/demo/' },
  { id: 'd', pluginAuthor: 'Dana', pluginLabel: '仓库', repoUrl: 'https://raw.githubusercontent.com/acme/plugins/tree/dev' },
  { id: 'e', pluginAuthor: 'Eve', pluginLabel: '仓库', repoUrl: 'https://github.com/acme/plugins/tree/dev?ref=one' },
  { id: 'f', pluginAuthor: 'Frank', pluginLabel: '仓库', repoUrl: 'https://github.com/acme/plugins/tree/dev?ref=two' },
]

test('作者只按逗号拆分并保留人名内部空格，标签兼容多种分隔符', () => {
  assertJson(parseHarmonyPluginAuthors(' Alice Smith， Bob, Alice Smith '), ['Alice Smith', 'Bob'])
  assertJson(parseHarmonyPluginLabels(' 视频，电影 工具\t电影 '), ['视频', '电影', '工具'])
})

test('同维度 OR、跨维度 AND，仓库 key 保留原始来源', () => {
  const result = filterPluginMarketItems(items, {
    authors: ['Alice Smith', 'Carol'], labels: ['音乐', '视频'], repositories: ['https://github.com/acme/plugins/tree/dev'],
  })
  assertJson(result.map(item => item.id), ['b'])
  assert.equal(pluginMarketRepositoryKey(' local://plugin/demo/// '), 'local://plugin/demo')
})

test('选项来自完整快照，仓库展示不丢分支且同名来源和query可辨识', () => {
  const snapshot = pluginMarketFacetSnapshot(items)
  assertJson(snapshot.authors.map(item => item.key), ['Alice Smith', 'Bob', 'Carol', 'Dana', 'Eve', 'Frank'])
  assert.equal(snapshot.repositories.some(item => item.label.includes('tree/dev')), true)
  assert.equal(snapshot.repositories.some(item => item.label.includes('本地插件')), true)
  const samePath = snapshot.repositories.filter(item => item.key.includes('acme/plugins/tree/dev'))
  assert.equal(new Set(samePath.map(item => item.label)).size, 4)
  assert.ok(samePath.every(item => item.label.includes(item.key)))
})

test('刷新成功只剔除失效选择并保留有效值', () => {
  const snapshot = pluginMarketFacetSnapshot(items.slice(0, 2))
  const next = prunePluginMarketFacetSelection({
    authors: ['Alice Smith', 'Gone'], labels: ['音乐', 'Gone'], repositories: ['https://github.com/acme/plugins.git', 'local://gone'],
  }, snapshot)
  assertJson(next, { authors: ['Alice Smith'], labels: ['音乐'], repositories: ['https://github.com/acme/plugins.git'] })
})
