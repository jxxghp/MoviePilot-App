/** 验证搜索页在详情子路由压栈期间继续挂载，从而返回同一结果列表实例。 */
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
  '/Applications/DevEco-Studio.app/Contents/sdk', '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk']
  .filter(Boolean).flatMap(sdk => [
    path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
  ]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compilerPath)
const indexSource = fs.readFileSync(path.join(root, 'harmony/entry/src/main/ets/pages/Index.ets'), 'utf8')

/** 从入口组件提取实际路由方法，确保回归执行生产判断逻辑。 */
function extractIndexMethod(name) {
  const start = indexSource.search(new RegExp(`^  private ${name}\\(`, 'm'))
  assert.ok(start >= 0, `未找到实际 Index 方法 ${name}`)
  const end = indexSource.indexOf('\n  }', start)
  assert.ok(end >= 0, `未找到实际 Index 方法结尾 ${name}`)
  return indexSource.slice(start, end + 4)
}

const compiledMethods = ts.transpileModule(
  `export class IndexHarness { ${extractIndexMethod('shouldKeepGlobalSearchMounted')} }`,
  { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true },
)
assert.equal(compiledMethods.diagnostics?.length ?? 0, 0)
const exports = {}
vm.runInNewContext(compiledMethods.outputText, { exports, Array })

test('详情或人物详情压在搜索之上时保留搜索页实例', () => {
  const page = Object.assign(new exports.IndexHarness(), { routeStack: ['search', 'detail'] })
  assert.equal(page.shouldKeepGlobalSearchMounted(), true)

  page.routeStack = ['search', 'detail', 'person']
  assert.equal(page.shouldKeepGlobalSearchMounted(), true)
})

test('搜索退出导航栈后不保留旧搜索页', () => {
  const page = Object.assign(new exports.IndexHarness(), { routeStack: ['search'] })
  assert.equal(page.shouldKeepGlobalSearchMounted(), true)

  page.routeStack = ['explore']
  assert.equal(page.shouldKeepGlobalSearchMounted(), false)
  page.routeStack = []
  assert.equal(page.shouldKeepGlobalSearchMounted(), false)
})

test('真实覆盖构建在详情上方并隐藏搜索，而非卸载搜索分支', () => {
  const start = indexSource.indexOf('\n  subRouteOverlayBuilder() {')
  const end = indexSource.indexOf('\n  /** 绘制当前活动的子页面', start)
  assert.ok(start >= 0 && end > start, '未找到完整子路由覆盖构建')
  const builder = indexSource.slice(start, end)
  const activeBuilderStart = indexSource.indexOf('\n  activeSubRouteBuilder() {', end)
  const activeBuilderEnd = indexSource.indexOf('\n  build()', activeBuilderStart)
  assert.ok(activeBuilderStart >= 0 && activeBuilderEnd > activeBuilderStart, '未找到当前页面构建')
  const activeBuilder = indexSource.slice(activeBuilderStart, activeBuilderEnd)

  assert.match(builder, /Stack\(\)\s*\{[\s\S]*?if \(this\.shouldKeepGlobalSearchMounted\(\)\)\s*\{\s*HarmonyGlobalSearchPage\(/)
  assert.match(builder, /\.visibility\(this\.currentRoute\(\) === 'search' \? Visibility\.Visible : Visibility\.Hidden\)/)
  assert.match(builder, /if \(this\.currentRoute\(\) !== 'search'\)\s*\{\s*this\.activeSubRouteBuilder\(\)/)
  assert.match(activeBuilder, /Column\(\)\s*\{[\s\S]*HarmonyMediaDetailPage/)
  assert.ok(builder.indexOf('HarmonyGlobalSearchPage(') < builder.indexOf("this.currentRoute() !== 'search'"))
})
