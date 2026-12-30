/** 执行真实 ArkTS 订阅排序逻辑，验收与 Web 端一致的时间解析与多条件排序规则。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { createRequire } from 'node:module'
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

function compile(relative) {
  const result = ts.transpileModule(fs.readFileSync(path.join(root, relative), 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0)
  return result.outputText
}

const mod = {}
vm.runInNewContext(compile('harmony/commons/core_rust_bridge/src/main/ets/api/SubscribeSort.ets'), { exports: mod, Date })

test('解析常见日期格式并拒绝非法日期', () => {
  const base = mod.parseSubscribeTimestamp('2026-12-30 15:30:00')
  assert.ok(base > 0)
  assert.equal(mod.parseSubscribeTimestamp('2026-12-30T15:30:00'), base)
  assert.equal(mod.parseSubscribeTimestamp('2026-12-30T15:30:00Z'), base)
  assert.equal(mod.parseSubscribeTimestamp('2026-12-30T23:30:00+08:00'), base)
  assert.equal(mod.parseSubscribeTimestamp('2026/12/30 15:30:00'), base)
  assert.equal(mod.parseSubscribeTimestamp('2026-12-30 15:30:00.250'), base + 250)
  assert.ok(mod.parseSubscribeTimestamp('2026-12-30') < base)
  assert.equal(mod.parseSubscribeTimestamp(''), 0)
  assert.equal(mod.parseSubscribeTimestamp(undefined), 0)
  assert.equal(mod.parseSubscribeTimestamp('invalid'), 0)
  assert.equal(mod.parseSubscribeTimestamp('2026-02-30 00:00:00'), 0)
})

test('默认按添加时间倒序且同时间戳或缺失时按 ID 倒序兜底', () => {
  const items = [
    { id: 1, name: '旧片', type: '电影', season: 0, totalEpisode: 0, lackEpisode: 0, date: '2026-01-01 10:00:00' },
    { id: 2, name: '缺时间旧', type: '电影', season: 0, totalEpisode: 0, lackEpisode: 0, date: '' },
    { id: 3, name: '新片', type: '电影', season: 0, totalEpisode: 0, lackEpisode: 0, date: '2026-12-20 12:00:00' },
    { id: 4, name: '缺时间新', type: '电影', season: 0, totalEpisode: 0, lackEpisode: 0, date: 'invalid' },
    { id: 5, name: '同时间更大ID', type: '电影', season: 0, totalEpisode: 0, lackEpisode: 0, date: '2026-12-20 12:00:00' },
  ]
  assert.deepEqual(mod.sortSubscriptions(items, 'date').map(i => i.id), [5, 3, 1, 4, 2])
})

test('支持最后更新时间、缺失集数、完成进度及名称排序', () => {
  const items = [
    {
      id: 10, name: 'Beta', type: '电视剧', season: 1, totalEpisode: 10, lackEpisode: 2,
      date: '2026-01-01 00:00:00', lastUpdate: '2026-12-28 08:00:00'
    },
    {
      id: 11, name: 'Alpha', type: '电视剧', season: 1, totalEpisode: 10, lackEpisode: 8,
      date: '2026-05-01 00:00:00', lastUpdate: '2026-12-10 08:00:00'
    },
    {
      id: 12, name: 'Gamma', type: '电视剧', season: 1, totalEpisode: 10, lackEpisode: 5,
      date: '2026-06-01 00:00:00', lastUpdate: '2026-12-10 08:00:00'
    },
  ]
  assert.deepEqual(mod.sortSubscriptions(items, 'last_update').map(i => i.id), [10, 12, 11])
  assert.deepEqual(mod.sortSubscriptions(items, 'lack_episode').map(i => i.id), [11, 12, 10])
  assert.deepEqual(mod.sortSubscriptions(items, 'progress').map(i => i.id), [10, 12, 11])
  assert.deepEqual(mod.sortSubscriptions(items, 'title').map(i => i.id), [11, 10, 12])
})

test('仅全部与电视剧分类保留缺失集数排序', () => {
  assert.ok(mod.availableSubscribeSortOptions(true).some(o => o.value === 'lack_episode'))
  assert.ok(!mod.availableSubscribeSortOptions(false).some(o => o.value === 'lack_episode'))
  assert.equal(mod.normalizeSubscribeSortMode('lack_episode', false), 'date')
  assert.equal(mod.normalizeSubscribeSortMode('last_update', false), 'last_update')
  assert.equal(mod.normalizeSubscribeSortMode('custom', false), 'custom')
})

test('支持自定义排序、服务端参数映射与分页排序合并', () => {
  const items = [
    { id: 10, name: 'Beta', type: '电影', season: 0, totalEpisode: 0, lackEpisode: 0, date: '2026-01-01 00:00:00' },
    { id: 11, name: 'Alpha', type: '电影', season: 0, totalEpisode: 0, lackEpisode: 0, date: '2026-05-01 00:00:00' },
    { id: 12, name: 'Gamma', type: '电影', season: 0, totalEpisode: 0, lackEpisode: 0, date: '2026-06-01 00:00:00' },
  ]
  assert.deepEqual(mod.sortSubscriptions(items, 'custom', [12, 10]).map(i => i.id), [12, 10, 11])
  assert.equal(mod.subscribeServerSortBy('custom'), 'custom')
  assert.equal(mod.subscribeServerSortOrder('custom'), 'asc')
  assert.equal(mod.subscribeServerSortBy('title'), 'name')
  assert.equal(mod.subscribeServerSortOrder('title'), 'asc')
  assert.equal(mod.subscribeServerSortBy('date'), 'date')
  assert.equal(mod.subscribeServerSortOrder('date'), 'desc')
  assert.equal(mod.subscribeOrderConfigKey('电影'), 'SubscribeMovieOrder')
  assert.equal(mod.subscribeOrderConfigKey('电视剧'), 'SubscribeTvOrder')
  assert.equal(mod.subscribeOrderConfigKey('音乐'), 'SubscribeMusicOrder')
  assert.equal(mod.subscribeOrderConfigKey('全部'), null)
  assert.deepEqual(Array.from(mod.mergeSubscribeOrderIds([20, 10, 20], [10, 30, 20, 40])), [20, 10, 30, 40])
})
