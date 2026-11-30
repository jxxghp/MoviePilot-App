/** 编译执行实际鸿蒙数据仓库，验证媒体图片鉴权、观看状态及刷新隔离，不访问真实账号。 */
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
const source = fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'), 'utf8')
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

/** 仅替换系统模块和传输边界，实际执行仓库的浏览解析与 UI 共用的观看状态函数。 */
function harness() {
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, require: () => ({}) })
  const repo = Object.create(exports.MoviePilotRepository.prototype)
  repo.resolveImageUrl = value => value ?? ''
  return { repo, count: exports.mediaServerUnplayedEpisodeCount, watched: exports.mediaServerShowsWatchedBadge }
}

test('媒体库、最近入库和继续观看保留 Cookie 图片代理，缓存开关不改变鉴权需求', async () => {
  const { repo } = harness()
  delete repo.resolveImageUrl
  repo.baseUrl = 'https://moviepilot.example.test'
  repo.tmdbImageDomain = 'image.tmdb.org'
  repo.bangumiImageDomain = ''
  repo.bangumiProxyEnable = false
  repo.transport = { isSameOriginUrl: value => value.startsWith(`${repo.baseUrl}/`) }
  repo.fetchMediaServerClients = async () => ['Home']
  repo.fetchMediaServers = async () => [{ name: 'Home', type: 'trimemedia', enabled: true }]
  const source = 'https://trimemedia.example.test:5666/v/api/v1/sys/img'
  const rows = [true, false, undefined].map(flag => ({
    id: String(flag), title: '合成条目', image: `${source}/${String(flag)}.png`,
    use_cookies: flag,
  }))
  const libraries = rows.flatMap(row => [
    { ...row, id: `${row.id}-image`, name: '合成媒体库' },
    { ...row, id: `${row.id}-list`, image: undefined, image_list: [row.image], name: '合成媒体库' },
  ])
  repo.get = async (segments, query) => {
    assert.equal(query.server, 'Home')
    const route = segments.join('/')
    assert.ok(['mediaserver/library', 'mediaserver/playing', 'mediaserver/latest'].includes(route))
    return { status: 200, body: JSON.stringify(route.endsWith('/library') ? libraries : rows) }
  }
  for (const cache of [false, true]) {
    repo.globalImageCache = cache
    const images = [
      ...(await repo.fetchMediaServerLibraries()).map(item => [item.id, item.imageUrl]),
      ...(await repo.fetchContinueWatching()).map(item => [item.id, item.posterUrl]),
      ...(await repo.fetchMediaServerLatest()).map(item => [item.id, item.posterUrl]),
    ]
    assert.equal(images.length, 12)
    for (const [id, image] of images) {
      assert.equal(image.includes('use_cookies=true'), id.startsWith('true'))
      if (id.startsWith('true')) {
        const url = new URL(image)
        assert.equal(url.origin, repo.baseUrl)
        assert.equal(url.pathname, '/api/v1/system/img/1')
        assert.equal(url.searchParams.get('imgurl'), `${source}/true.png`)
        assert.equal(url.searchParams.get('cache'), String(cache))
        assert.equal(repo.upgradeImageUrlForCurrentConfig(image), image)
      }
    }
  }
})

test('浏览条目只使用当前剧或季的真实未看集数，未知与零值不推断看完', async () => {
  const { repo, count, watched } = harness()
  const cases = [
    [{ item_type: 'Series', played: true, unplayed_count: 8 }, 8, false],
    [{ item_type: 'Season', played: false, unplayed_count: 3 }, 3, false],
    [{ item_type: 'Season', played: true, unplayed_count: 0 }, 0, true],
    [{ item_type: 'Series', child_count: 99 }, undefined, false],
    [{ item_type: 'Series', unplayed_count: 0 }, 0, false],
    [{ item_type: 'Series', played: 'false', unplayed_count: -1 }, undefined, false],
    [{ item_type: 'Series', unplayed_count: 1.5 }, undefined, false],
    [{ item_type: 'Series', unplayed_count: true }, undefined, false],
    [{ item_type: 'Series', unplayed_count: '8' }, undefined, false],
    [{ item_type: 'Movie', played: true, unplayed_count: 8 }, undefined, true],
  ]
  repo.get = async () => ({ status: 200, body: JSON.stringify({ success: true, data: {
    items: cases.map(([row], index) => ({ item_id: String(index), title: '合成条目', ...row })),
  } }) })
  const items = await repo.fetchMediaServerBrowseFiltered('Home', 'tv')
  assert.equal(items.length, cases.length)
  items.forEach((item, index) => {
    assert.equal(count(item), cases[index][1])
    assert.equal(watched(item), cases[index][2])
    assert.equal(item.serverName, 'Home')
  })
})

test('浏览刷新重新查询，服务器和登录用户改变后不复用旧计数，失败时清空', async () => {
  const { repo, count } = harness()
  let remaining = 8
  let account = 1
  const requests = []
  repo.get = async (segments, query) => {
    requests.push([segments.join('/'), query.server, query.library_id])
    return { status: 200, body: JSON.stringify({ data: { items: [{
      item_id: 'same', title: '合成剧集', item_type: 'Series',
      unplayed_count: query.server === 'Other' ? 3 : account === 2 ? 2 : remaining,
    }] } }) }
  }
  assert.equal(count((await repo.fetchMediaServerBrowseFiltered('Home', 'tv'))[0]), 8)
  remaining = 7
  assert.equal(count((await repo.fetchMediaServerBrowseFiltered('Home', 'tv'))[0]), 7)
  assert.equal(count((await repo.fetchMediaServerBrowseFiltered('Other', 'tv'))[0]), 3)
  account = 2
  assert.equal(count((await repo.fetchMediaServerBrowseFiltered('Home', 'tv'))[0]), 2)
  assert.deepEqual(requests, [
    ['mediaserver/browse', 'Home', 'tv'], ['mediaserver/browse', 'Home', 'tv'],
    ['mediaserver/browse', 'Other', 'tv'], ['mediaserver/browse', 'Home', 'tv'],
  ])
  repo.get = async () => ({ status: 503, body: '{}' })
  assert.equal((await repo.fetchMediaServerBrowseFiltered('Home', 'tv')).length, 0)
})


test('手动标记和取消只接受匹配目标状态的成功回执，错误时不假成功', async () => {
  const { repo } = harness()
  const requests = []
  let played = true
  repo.postJson = async (segments, body) => {
    requests.push([segments.join('/'), JSON.parse(body)])
    return { status: 200, body: JSON.stringify({ success: true, data: played }) }
  }
  assert.equal((await repo.setMediaServerPlayed('Home', 'ep-1', true)).success, true)
  played = false
  assert.equal((await repo.setMediaServerPlayed('Home', 'ep-1', false)).success, true)
  assert.deepEqual(JSON.parse(JSON.stringify(requests)), [
    ['mediaserver/played', { server: 'Home', item_id: 'ep-1', played: true }],
    ['mediaserver/played', { server: 'Home', item_id: 'ep-1', played: false }],
  ])
  for (const receipt of [{ success: false, data: false }, { success: true, data: true }, {}, { success: true, data: 'false' }]) {
    repo.postJson = async () => ({ status: 200, body: JSON.stringify(receipt) })
    assert.equal((await repo.setMediaServerPlayed('Home', 'ep-1', false)).success, false)
  }
  repo.postJson = async () => ({ status: 403, body: '{"detail":"请先绑定账号"}' })
  assert.equal((await repo.setMediaServerPlayed('Home', 'ep-1', true)).success, false)
  repo.postJson = async () => { throw new Error('synthetic offline') }
  assert.equal((await repo.setMediaServerPlayed('Home', 'ep-1', true)).success, false)
})

test('旧账号的标记响应不能影响切换后的实例账号', async () => {
  const { repo } = harness()
  repo.baseUrl = 'https://first.invalid'
  repo.token = 'first'
  repo.postJson = async () => {
    repo.baseUrl = 'https://second.invalid'
    repo.token = 'second'
    return { status: 200, body: '{"success":true,"data":true}' }
  }
  assert.equal((await repo.setMediaServerPlayed('Home', 'ep-1', true)).success, false)
})
