/** 编译执行实际鸿蒙数据仓库与媒体库页面逻辑，验证分页、图片鉴权和观看状态，不访问真实账号。 */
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
  repo.cachedMediaServers = new Map()
  repo.nativePasskeySessionGeneration = 1
  repo.resolveImageUrl = value => value ?? ''
  return { repo, count: exports.mediaServerUnplayedEpisodeCount, watched: exports.mediaServerShowsWatchedBadge,
    itemType: exports.mediaServerLibraryItemType, complete: exports.mediaSubscriptionIsComplete }
}

const pageSource = fs.readFileSync(path.join(root,
  'harmony/features/discover/src/main/ets/DiscoverPages.ets'), 'utf8')
const componentSource = pageSource.slice(pageSource.indexOf('export struct HarmonyMediaServerLibraryPage {'))
// 右上角菜单的 @Builder 可能先于 build，普通 TypeScript 只编译声明式界面之前的页面逻辑。
const viewStart = componentSource.search(/^  (?:@Builder\b|build\(\) \{)/m)
assert.ok(viewStart > 0, '未找到媒体库页面的声明式界面')
const pageLogic = componentSource.slice(0, viewStart)
  .replace('export struct HarmonyMediaServerLibraryPage', 'export class HarmonyMediaServerLibraryPage')
  .replace(/@(StorageLink|StorageProp|Watch)\([^)]*\)\s*/g, '')
  .replace(/@(Prop|State)\s*/g, '') + '}\n'
const compiledPage = ts.transpileModule(pageLogic, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiledPage.diagnostics?.length ?? 0, 0)

/** 页面仅替换仓库单例；刷新、去重、并发和旧响应隔离均执行真实页面方法。 */
function libraryPage(repo, libraries = [{ id: 'tv', name: '合成剧集库', type: '电视剧', serverName: 'Home' }]) {
  const exports = {}
  const scrolls = []
  repo.accountStorageScope = () => 'synthetic-account'
  const selections = new Map()
  vm.runInNewContext(compiledPage.outputText, {
    exports, MoviePilotRepository: { shared: () => repo, allowsMediaType: type => !["音乐", "music", "audio"].includes(String(type).toLowerCase()) || repo.musicEnabled !== false },
    Scroller: class { scrollToIndex(index) { scrolls.push(index) } },
    ScrollAlign: { START: 0 },
    setTimeout, clearTimeout,
    harmonyText: (_locale, _context, key) => key,
    librarySources: rows => Array.from(new Set(rows.map(row => row.serverName).filter(Boolean))),
    MediaServerLibraryPreferenceStore: {
      restore: () => ({ sort: 'DateCreated', genre: '' }),
      selection: (_ctx, scope, server) => selections.get(`${scope}:${server}`) ?? '',
      saveSelection: (_ctx, scope, server, id) => { selections.set(`${scope}:${server}`, id) },
    },
  })
  const page = new exports.HarmonyMediaServerLibraryPage()
  page.getUIContext = () => ({
    getHostContext: () => undefined,
    postFrameCallback: callback => callback.onFrame(0),
  })
  page.libraries = libraries
  page.scrolls = scrolls
  return page
}

/** 构造带服务端真实总数和原始偏移的合成 API 响应。 */
function libraryResponse(query, total = 300) {
  const start = Number(query.start_index)
  const end = Math.min(start + Number(query.limit), total)
  return { status: 200, body: JSON.stringify({ data: {
    items: Array.from({ length: end - start }, (_, index) => ({
      item_id: `${query.library_id}-${start + index}`, title: `合成 ${start + index}`, item_type: query.item_type,
    })), total_count: total, start_index: start, has_more: end < total,
  } }) }
}

test('各类分库显式隔离合集，所有分页保持搜索、风格、排序和原始偏移', async () => {
  const { repo, itemType } = harness()
  for (const [type, expected] of [
    ['电影', 'Movie'], ['movies', 'Movie'], ['电视剧', 'Series'], ['tvshows', 'Series'],
    ['音乐', 'MusicAlbum'], ['合集', 'BoxSet'], [' Collection ', 'BoxSet'],
    ['', 'Movie,Series,MusicAlbum'], ['mixed', 'Movie,Series,MusicAlbum'],
  ]) assert.equal(itemType(type), expected)
  const requests = []
  repo.get = async (segments, query) => {
    requests.push({ ...query })
    assert.equal(segments.join('/'), 'mediaserver/browse')
    return libraryResponse(query, 5)
  }
  for (const type of ['电影', '合集']) {
    for (const start of [0, 2, 4]) {
      const page = await repo.fetchMediaServerLibraryPage('Home', 'library', type, ' 合成 ', 'SortName', '剧情', start, 2)
      assert.equal(page.totalCount, 5)
      assert.equal(page.nextStartIndex, Math.min(start + 2, 5))
      assert.equal(page.hasMore, start < 4)
      assert.equal(page.items.length, start < 4 ? 2 : 1)
      assert.deepEqual(requests.at(-1), {
        server: 'Home', library_id: 'library', keyword: '合成', sort_by: 'name', sort_order: 'asc',
        item_type: type === '电影' ? 'Movie' : 'BoxSet', genre: '剧情', start_index: String(start), limit: '2',
      })
    }
  }
  await repo.fetchMediaServerLibraryPage('Home', '', '', '', 'name', '', 0, 48, 'box', true)
  assert.equal(requests.at(-1).parent_id, 'box')
  assert.equal(requests.at(-1).library_id, undefined)
  assert.equal(requests.at(-1).played_filter, 'unplayed')
  for (const [sort, expected] of [['DateCreated', 'date_created'], ['PremiereDate', 'premiere_date'], ['CommunityRating', 'rating']]) {
    await repo.fetchMediaServerLibraryPage('Home', 'library', '电影', '', sort)
    assert.equal(requests.at(-1).sort_by, expected)
    assert.equal(requests.at(-1).sort_order, 'desc')
  }
})

test('真实媒体库页面触底连续加载全部 300 项，数量取本次筛选结果而非入口缓存', async () => {
  const { repo } = harness()
  const offsets = []
  repo.get = async (segments, query) => {
    assert.equal(query.item_type, 'Series')
    offsets.push(Number(query.start_index))
    return libraryResponse(query)
  }
  const page = libraryPage(repo)
  page.libraries[0].itemCount = 999
  await page.loadActiveLibrary()
  while (page.hasMore) await page.loadNextPage()
  assert.deepEqual(offsets, [0, 20, 40, 60, 80, 100, 120, 140, 160, 180, 200, 220, 240, 260, 280])
  assert.equal(page.items.length, 300)
  assert.equal(page.totalCount, 300)
  assert.equal(new Set(Array.from(page.items, item => item.id)).size, 300)
  assert.equal(page.loadingMore, false)
  assert.match(componentSource.slice(0, componentSource.indexOf('export struct HarmonyExplorePage')),
    /\.onReachEnd\(\(\) => \{ this\.loadNextPage\(\); \}\)/)
})

test('触底请求串行，切换分库后旧续页响应不能混入新库或覆盖加载状态', async () => {
  const { repo } = harness()
  const requests = []
  let releaseOld
  repo.get = async (segments, query) => {
    requests.push({ ...query })
    if (query.library_id === 'old' && query.start_index === '20') {
      return new Promise(resolve => { releaseOld = () => resolve(libraryResponse(query)) })
    }
    return libraryResponse(query)
  }
  const page = libraryPage(repo, [
    { id: 'old', name: '旧库', type: '电视剧', serverName: 'Home' },
    { id: 'new', name: '新库', type: '电影', serverName: 'Other' },
  ])
  await page.loadActiveLibrary()
  const loading = page.loadNextPage()
  await page.loadNextPage()
  assert.equal(requests.length, 2)
  page.activeIdx = 1
  await page.loadActiveLibrary()
  releaseOld()
  await loading
  assert.equal(page.items.length, 20)
  assert.ok(Array.from(page.items, item => item.id).every(id => id.startsWith('new-')))
  assert.equal(page.loading, false)
  assert.equal(page.loadingMore, false)
  assert.equal(page.nextStartIndex, 20)
  assert.equal(requests.at(-1).item_type, 'Movie')
  assert.equal(requests.at(-1).server, 'Other')
})

test('续页失败保留海报和偏移，显式重试后继续；未提交搜索词不改变续页条件', async () => {
  const { repo } = harness()
  const offsets = []
  let fail = true
  repo.get = async (segments, query) => {
    offsets.push(Number(query.start_index))
    assert.equal(query.keyword, '合成')
    if (query.start_index === '20' && fail) { fail = false; return { status: 503, body: '{}' } }
    return libraryResponse(query)
  }
  const page = libraryPage(repo)
  page.keyword = '合成'
  await page.loadActiveLibrary()
  page.keyword = '尚未提交的新词'
  await page.loadNextPage()
  assert.equal(page.loadMoreFailed, true)
  assert.equal(page.items.length, 20)
  assert.equal(page.nextStartIndex, 20)
  assert.equal(page.loadingMore, false)
  await page.loadNextPage()
  assert.deepEqual(offsets, [0, 20])
  await page.loadNextPage(true)
  assert.equal(page.items.length, 40)
  assert.equal(page.loadMoreFailed, false)
  assert.deepEqual(offsets, [0, 20, 20])
})

test('旧分库未返回类型或类型为空时，媒体库菜单使用服务器名称', () => {
  const { repo } = harness()
  const local = 'MoviePilot Local'
  const page = libraryPage(repo, [{ id: 'film', serverName: local }])
  page.activeServer = local
  page.allLibraries = page.libraries
  assert.equal(page.resolvedActiveServerType(), local)
  page.libraries = []
  assert.equal(page.resolvedActiveServerType(), local)
  page.allLibraries[0].serverType = ''
  assert.equal(page.resolvedActiveServerType(), local)
})

test('右上角从同编号外部库切回本地时，图标和分页查询都使用本地来源', async () => {
  const { repo } = harness()
  const local = 'MoviePilot Local'
  repo.fetchMediaServerLibraries = async () => [
    { id: 'same', name: '电影', type: '电影', serverName: 'Home', serverType: 'plex' },
    { id: 'same', name: '电影', type: '电影', serverName: local, serverType: 'local' },
  ]
  const requests = []
  repo.get = async (_segments, query) => {
    requests.push(query.server)
    return libraryResponse(query, 2)
  }
  const page = libraryPage(repo)
  page.initialServerName = 'Home'
  await page.initLibraries()
  assert.equal(page.resolvedActiveServerType(), 'plex')
  await page.selectServer(local)
  assert.equal(page.resolvedActiveServerType(), 'local')
  assert.deepEqual(requests, ['Home', local])
  assert.deepEqual(Array.from(page.items, item => item.serverName), [local, local])
})

test('切换页面后忽略未完成首屏，相同库编号按实际服务器定位', async () => {
  const { repo } = harness()
  repo.fetchMediaServerLibraries = async () => [
    { id: 'same', name: 'Home 库', type: '电视剧', serverName: 'Home' },
    { id: 'same', name: 'Other 库', type: '电影', serverName: 'Other' },
  ]
  const requests = []
  let release
  repo.get = async (segments, query) => {
    requests.push({ ...query })
    return new Promise(resolve => { release = () => resolve(libraryResponse(query)) })
  }
  const page = libraryPage(repo)
  page.initialLibraryId = 'same'
  page.initialServerName = 'Other'
  const loading = page.initLibraries()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(requests[0].server, 'Other')
  assert.equal(requests[0].item_type, 'Movie')
  page.aboutToDisappear()
  release()
  await loading
  assert.equal(page.items.length, 0)
})

test('重复条目按原始响应长度推进偏移，重复页后仍可继续读取；裸分页和信封均保留元数据', async () => {
  const { repo } = harness()
  for (const wrapped of [false, true]) {
    const offsets = []
    repo.get = async (segments, query) => {
      const start = Number(query.start_index)
      offsets.push(start)
      const payload = {
        items: start === 0 ? [{ item_id: 'one' }, { item_id: 'one' }] :
          start === 2 ? [{ item_id: 'one' }] : [{ item_id: 'two' }],
        total_count: 4, has_more: start < 3,
      }
      return { status: 200, body: JSON.stringify(wrapped ? { success: true, data: payload } : payload) }
    }
    const page = libraryPage(repo)
    await page.loadActiveLibrary()
    while (page.hasMore) await page.loadNextPage()
    assert.deepEqual(offsets, [0, 2, 3])
    assert.deepEqual(Array.from(page.items, item => item.id), ['one', 'two'])
    assert.equal(page.totalCount, 4)
  }
})

test('名称索引从全库定位到繁体标题所在的后页，前后翻页保留各自偏移', async () => {
  const { repo } = harness()
  const requests = []
  repo.get = async (segments, query) => {
    requests.push([segments.join('/'), { ...query }])
    if (segments.at(-1) === 'index') {
      return { status: 200, body: JSON.stringify({ data: { entries: [{ letter: 'C', offset: 247, item_id: 'tv-247' }] } }) }
    }
    return libraryResponse(query)
  }
  const page = libraryPage(repo, [{ id: 'tv', name: '合成合集', type: '合集', serverName: 'Home' }])
  page.activeSort = 'SortName'
  page.activeGenre = '科幻'
  await page.loadActiveLibrary()
  assert.equal(page.items.some(item => item.id === 'tv-247'), false)
  assert.deepEqual(requests[0], ['mediaserver/browse/index', {
    server: 'Home', library_id: 'tv', item_type: 'BoxSet', genre: '科幻', sort_order: 'asc',
  }])
  await page.jumpToLetter('C', page.jumpRevision)
  assert.equal(page.items[7].id, 'tv-247')
  assert.equal(page.scrolls.at(-1), 9)
  await page.loadPreviousPage()
  await page.loadNextPage()
  assert.deepEqual(requests.slice(1).map(([, query]) => query.start_index), ['0', '240', '220', '260'])
  assert.equal(page.items[0].id, 'tv-220')
  assert.equal(page.items.at(-1).id, 'tv-279')
})

test('大型本地库按字母跳转后从首项连续向下追加，无需翻页入口', async () => {
  const { repo } = harness()
  const offsets = []
  repo.get = async (segments, query) => {
    if (segments.at(-1) === 'index') {
      return { status: 200, body: JSON.stringify({ data: { entries: [{ letter: 'Z', offset: 91206, item_id: 'tv-91206' }] } }) }
    }
    offsets.push(Number(query.start_index))
    return libraryResponse(query, 100000)
  }
  const page = libraryPage(repo, [{ id: 'tv', name: '本地', type: '电视剧', serverName: 'MoviePilot Local' }])
  page.activeSort = 'SortName'
  await page.loadActiveLibrary()
  assert.equal(page.items.length, 20)
  for (let i = 0; i < 3; i++) await page.loadNextPage()
  assert.equal(page.items.length, 80)
  assert.equal(page.items[0].id, 'tv-0')
  assert.equal(page.items.at(-1).id, 'tv-79')
  await page.jumpToLetter('Z', page.jumpRevision)
  assert.equal(page.items[0].id, 'tv-91206')
  assert.equal(page.showPreviousPage(), false)
  assert.equal(page.scrolls.at(-1), 1)
  await page.loadNextPage()
  await page.loadNextPage()
  assert.deepEqual(offsets.slice(-3), [91206, 91226, 91246])
  assert.equal(page.items.at(-1).id, 'tv-91265')
  assert.equal(page.items.length, 60)
})

test('本地库点按立即请求页尾字母，复用已加载的目标，忽略迟到的旧跳转和旧续页', async () => {
  const { repo } = harness()
  const offsets = []
  let finishOldJump, finishAppend
  repo.get = async (segments, query) => {
    if (segments.at(-1) === 'index') {
      const entries = [['#', 0], ['B', 79], ['M', 239], ['X', 249], ['Z', 299]]
        .map(([letter, offset]) => ({ letter, offset, item_id: 'tv-' + offset }))
      return { status: 200, body: JSON.stringify({ data: { entries } }) }
    }
    const start = Number(query.start_index)
    offsets.push(start)
    if (start === 20) return new Promise(resolve => { finishAppend = () => resolve(libraryResponse(query)) })
    if (start === 79) return new Promise(resolve => { finishOldJump = () => resolve(libraryResponse(query)) })
    return libraryResponse(query)
  }
  const page = libraryPage(repo, [{ id: 'tv', type: '电视剧', serverName: 'MoviePilot Local' }])
  page.activeSort = 'SortName'
  await page.loadActiveLibrary()
  const append = page.loadNextPage()
  page.selectLetter(2)
  page.selectLetter(13)
  assert.deepEqual(offsets, [0, 20, 79, 239])
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(page.items[0].id, 'tv-239')
  page.selectLetter(24)
  assert.equal(page.items[0].id, 'tv-249')
  assert.equal(page.nextStartIndex, 259)
  finishOldJump()
  finishAppend()
  await append
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(page.items[0].id, 'tv-249')
  assert.equal(page.loadingMore, false)
  await page.loadNextPage()
  assert.deepEqual(offsets, [0, 20, 79, 239, 259])
  page.selectLetter(26)
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(Array.from(page.items, item => item.id), ['tv-299'])
  assert.equal(page.hasMore, false)
  page.selectLetter(0)
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(page.items[0].id, 'tv-0')
  assert.equal(page.scrolls.at(-1), 1)
})

test('媒体库、最近入库和继续观看保留 Cookie 图片代理，缓存开关不改变鉴权需求', async () => {
  const { repo } = harness()
  delete repo.resolveImageUrl
  repo.baseUrl = 'https://moviepilot.example.test'
  repo.tmdbImageDomain = 'image.tmdb.org'
  repo.bangumiImageDomain = ''
  repo.bangumiProxyEnable = false
  repo.transport = { isSameOriginUrl: value => value.startsWith(`${repo.baseUrl}/`) }
  repo.isSuperuser = false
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
    const route = segments.join('/')
    if (route === 'mediaserver/clients') {
      return { status: 200, body: JSON.stringify([{ name: 'Home', type: 'trimemedia' }]) }
    }
    assert.equal(query.server, 'Home')
    assert.ok(['mediaserver/library', 'mediaserver/playing', 'mediaserver/latest'].includes(route))
    return { status: 200, body: JSON.stringify(route.endsWith('/library') ? libraries : rows) }
  }
  for (const cache of [false, true]) {
    repo.globalImageCache = cache
    const mediaLibraries = await repo.fetchMediaServerLibraries()
    assert.ok(mediaLibraries.every(item => item.serverType === 'trimemedia'))
    const images = [
      ...mediaLibraries.map(item => [item.id, item.imageUrl]),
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


test('完整性仅根据指定季缺失清单判断，畸形和失败响应不能默认洗版', async () => {
  const { repo, complete } = harness()
  const missing = [{ season: 0, episodes: [1] }, { season: 1, episodes: [2], total_episode: 12 }, { season: 2, episodes: [], total_episode: 10 }]
  assert.equal(complete([], undefined), true)
  assert.equal(complete([{}], undefined), false)
  for (const season of [0, 1, 2]) assert.equal(complete(missing, season), false)
  assert.equal(complete({ data: missing }, 3), true)
  for (const value of [null, {}, [null], { success: false, data: [] }]) assert.equal(complete(value, 1), undefined)
  repo.resolveCanonicalMediaIdentity = () => ({ mediaSource: 'themoviedb', rawMediaId: '101' })
  repo.postJson = async (segments, body) => {
    assert.equal(segments.join('/'), 'mediaserver/notexists')
    assert.deepEqual(JSON.parse(body), { title: '合成剧集', year: '2026', type: '电视剧', media_source: 'themoviedb', media_id: '101', season: 0 })
    return { status: 200, body: JSON.stringify(missing) }
  }
  assert.equal(await repo.fetchMediaLibraryComplete({ title: '合成剧集', year: '2026' }, 0), false)
  repo.postJson = async () => ({ status: 503, body: '[]' })
  assert.equal(await repo.fetchMediaLibraryComplete({ title: '合成剧集', year: '2026' }, 0), undefined)
})

test('订阅模式显式传递普通、自动洗版和全集洗版，电影不得携带全集洗版', async () => {
  const { repo } = harness()
  repo.resolveCanonicalMediaIdentity = () => ({ mediaSource: 'themoviedb', rawMediaId: '101' })
  repo.invalidateSubscriptionsCache = () => {}
  let payload
  repo.postJson = async (segments, body) => {
    assert.equal(segments.join('/'), 'subscribe')
    payload = JSON.parse(body)
    return { status: 200, body: '{"success":true,"data":{"id":701}}' }
  }
  const item = { title: '合成剧集', type: '电视剧', year: '2026' }
  for (const [bestVersion, bestVersionFull] of [[false, false], [true, false], [true, true], [false, true]]) {
    const result = await repo.addSubscribeWithMessage(item, 0, {
      bestVersion, bestVersionFull, quality: 'Remux', resolution: '4K', effect: 'HDR', keyword: ' 合成 '
    })
    assert.equal(result.ok, true)
    assert.equal(payload.best_version, Number(bestVersion))
    assert.equal(payload.best_version_full, Number(bestVersion && bestVersionFull))
    assert.equal(payload.season, 0)
    assert.equal(payload.media_source, 'themoviedb')
    assert.equal(payload.media_id, '101')
    assert.equal(payload.resolution, '4K|2160p|x2160')
    assert.equal(payload.keyword, '合成')
  }
  await repo.addSubscribeWithMessage({ ...item, type: '电影' }, undefined, { bestVersion: true, bestVersionFull: true, quality: '', resolution: '', effect: '', keyword: '' })
  assert.equal(payload.best_version_full, 0)
  assert.equal(payload.season, undefined)
})

const prePlaySource = fs.readFileSync(path.join(root, 'harmony/features/media/src/main/ets/MediaServerPrePlayState.ets'), 'utf8')
const compiledPrePlay = ts.transpileModule(prePlaySource, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true })
assert.equal(compiledPrePlay.diagnostics?.length ?? 0, 0)
const prePlayExports = {}
vm.runInNewContext(compiledPrePlay.outputText, {
  exports: prePlayExports,
  module: { exports: prePlayExports },
  require: () => ({ isChineseLanguageTrack: () => false }),
  Map, Set, Number, String, Boolean, Array, Object, parseInt,
})

const detailSource = fs.readFileSync(path.join(root, 'harmony/features/media/src/main/ets/MediaServerDetailPage.ets'), 'utf8')
const detailLogic = detailSource.slice(detailSource.indexOf('export struct HarmonyMediaServerDetailPage {'), detailSource.indexOf('  @Builder'))
  .replace('export struct HarmonyMediaServerDetailPage', 'export class HarmonyMediaServerDetailPage')
  .replace(/@(StorageLink|StorageProp|Watch)\([^)]*\)\s*/g, '')
  .replace(/@(Prop|State)\s*/g, '') + '}\n'
const compiledDetail = ts.transpileModule(detailLogic, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true })
assert.equal(compiledDetail.diagnostics?.length ?? 0, 0)

/** 只替换系统对象和仓库单例，运行真实详情页的草稿打开、取消与确认代码。 */
function subscriptionDetail(repo) {
  const exports = {}
  vm.runInNewContext(compiledDetail.outputText, { exports, MoviePilotRepository: { shared: () => repo, allowsMediaType: type => !["音乐", "music", "audio"].includes(String(type).toLowerCase()) || repo.musicEnabled !== false },
    HarmonyAppearanceStore: {}, PLAYBACK_SYNC_REVISION_KEY: 'revision', Scroller: class {},
    HarmonyMediaServerPrePlayState: prePlayExports.HarmonyMediaServerPrePlayState,
    PlaybackPreferencesStore: { getPreferZhSub: () => true } })
  const page = new exports.HarmonyMediaServerDetailPage()
  page.item = { title: '合成剧集', type: '电视剧', year: '2026', mediaId: '101' }
  page.showToastSafe = () => {}
  return page
}

test('真实详情页打开与取消不创建，确认保留所选模式；另一季的已有订阅不阻挡当前季', async () => {
  const calls = []
  const repo = { addSubscribeWithMessage: async (item, season, options) => {
    calls.push({ season, options }); return { ok: true, message: 'ok', id: 701 }
  } }
  const page = subscriptionDetail(repo)
  page.subscribed = true
  page.subscribedSeasons = [2]
  page.libraryComplete = true
  await page.handleToggleSubscribe()
  assert.equal(page.showSubscribeOptions, true)
  assert.equal(page.subscribeMode, 2)
  assert.equal(calls.length, 0)
  page.showSubscribeOptions = false
  assert.equal(calls.length, 0)
  await page.handleToggleSubscribe()
  page.subscribeMode = 1
  await page.confirmSubscribe()
  assert.equal(calls.length, 1)
  assert.equal(calls[0].season, 1)
  assert.equal(calls[0].options.bestVersion, true)
  assert.equal(calls[0].options.bestVersionFull, false)
  assert.equal(page.showSubscribeOptions, false)
  assert.equal(page.mutatingSubscribe, false)
})

test('详情页提交异常可恢复并保留草稿；离页后的迟到响应不更新新页面状态', async () => {
  const failed = subscriptionDetail({ addSubscribeWithMessage: async () => { throw new Error('synthetic offline') } })
  await failed.handleToggleSubscribe()
  await failed.confirmSubscribe()
  assert.equal(failed.mutatingSubscribe, false)
  assert.equal(failed.showSubscribeOptions, true)
  assert.equal(failed.statusIsError, true)
  let release
  const page = subscriptionDetail({ addSubscribeWithMessage: async () => new Promise(resolve => { release = resolve }) })
  await page.handleToggleSubscribe()
  const pending = page.confirmSubscribe()
  page.aboutToDisappear()
  release({ ok: true, message: 'ok', id: 701 })
  await pending
  assert.equal(page.subscribed, false)
})


/** 编译设置页的真实草稿方法，界面框架和传输通过显式边界替换。 */
function settingsPage(repo) {
  // 本组聚焦规则草稿；其他可写项仍必须提供完整成功的读取边界，不借缺方法伪造空配置。
  repo.fetchSystemSettingNumberArray ??= async () => []
  repo.fetchSystemSettingString ??= async (_key, fallback) => fallback
  repo.fetchSystemSettingBool ??= async (_key, fallback) => fallback
  repo.settingsSessionGeneration ??= () => 1
  repo.fetchSubscriptionPolicy ??= async () => ({ SUBSCRIBE_MODE: 'spider', SUBSCRIBE_RSS_INTERVAL: 30,
    SUBSCRIBE_SEARCH: false, SUBSCRIBE_SEARCH_INTERVAL: 24, LOCAL_EXISTS_SEARCH: true, TORRENT_TAG: '',
    SEARCH_MULTIPLE_NAME: false, DOWNLOAD_SUBTITLE: true })
  repo.saveSystemSettingNumberArray ??= async () => true
  const source = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/SettingsPages.ets'), 'utf8')
  const logic = source.slice(source.indexOf('  private async openSubscribeSearchSettings()'), source.indexOf('  private async saveCrud()'))
  const compiled = ts.transpileModule(`exports.Page = class { ${logic} }`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, MoviePilotRepository: { shared: () => repo } })
  return Object.assign(new exports.Page(), { resourceSearchEnable: true, subRulesLoadSeq: 0, savingSubSearch: false, loadingSubRules: false, subRulesLoaded: false,
    searchSource: 'themoviedb', subscribeMode: 'rss', subscribeSearchNow: false, searchMultipleName: true })
}

test('订阅、洗版、搜索各自保存规则组，默认空数组可读回，业务失败不假成功', async () => {
  const { repo } = harness()
  const values = { SubscribeFilterRuleGroups: ['4K'], BestVersionFilterRuleGroups: null, SearchFilterRuleGroups: ['HDR'] }
  let rejected = false
  const writes = []
  repo.get = async segments => segments[0] === 'rule'
    ? { status: 200, body: JSON.stringify({ success: true, data: { rule_groups: [{ name: '4K' }, { name: 'HDR' }] } }) }
    : { status: 200, body: JSON.stringify({ success: true, data: { value: values[segments[2]] } }) }
  repo.postJson = async (segments, body) => {
    writes.push(segments[2])
    if (!rejected) values[segments[2]] = JSON.parse(body)
    return { status: 200, body: JSON.stringify({ success: !rejected }) }
  }
  const loaded = await repo.fetchSubscribeRuleSettings()
  assert.deepEqual(JSON.parse(JSON.stringify(loaded)), { options: ['4K', 'HDR'], subscribeGroups: ['4K'], bestVersionGroups: [], searchGroups: ['HDR'] })
  assert.equal(writes.length, 0)
  const draft = { ...loaded, subscribeGroups: ['4K', 'HDR'], bestVersionGroups: ['HDR'], searchGroups: [] }
  assert.equal(await repo.saveSubscribeRuleSettings(draft), true)
  assert.deepEqual(JSON.parse(JSON.stringify(await repo.fetchSubscribeRuleSettings())), JSON.parse(JSON.stringify(draft)))
  rejected = true
  assert.equal(await repo.saveSubscribeRuleSettings(draft), false)
  repo.get = async () => ({ status: 503, body: '{}' })
  assert.equal(await repo.fetchSubscribeRuleSettings(), null)
})

test('真实设置页三个展开选择互不污染，未保存不写入，失败保留草稿并可重试', async () => {
  let writes = 0
  let fail = false
  const repo = {
    fetchSubscribeRuleSettings: async () => ({ options: ['4K', 'HDR'], subscribeGroups: ['4K'], bestVersionGroups: [], searchGroups: ['HDR'] }),
    saveSystemSettingScalar: async (key, raw) => {
      writes++
      if (fail) throw new Error('synthetic failure')
      return key === 'BestVersionFilterRuleGroups' ? JSON.parse(raw)[0] === 'HDR' : key === 'SearchFilterRuleGroups' && raw === '[]'
    },
  }
  const page = settingsPage(repo)
  await page.openSubscribeSearchSettings()
  page.toggleRuleGroup('best', 'HDR')
  page.toggleRuleGroup('search', '')
  assert.deepEqual(Array.from(page.subscribeRuleGroups), ['4K'])
  assert.deepEqual(Array.from(page.bestVersionRuleGroups), ['HDR'])
  assert.deepEqual(Array.from(page.searchRuleGroups), [])
  assert.equal(writes, 0)
  fail = true
  await page.saveSubscribeSearchSettings()
  assert.equal(page.savingSubSearch, false)
  assert.equal(page.showSubscribeSearchSheet, true)
  assert.match(page.subRulesNotice, /失败/)
  fail = false
  await page.saveSubscribeSearchSettings()
  assert.equal(page.showSubscribeSearchSheet, false)
  repo.fetchSubscribeRuleSettings = async () => null
  await page.openSubscribeSearchSettings()
  const before = writes
  await page.saveSubscribeSearchSettings()
  assert.equal(writes, before)
  assert.equal(page.subRulesLoaded, false)
})


test('设置页重开后旧规则响应不覆盖新草稿', async () => {
  let release
  let calls = 0
  const repo = { fetchSubscribeRuleSettings: () => ++calls === 1 ? new Promise(resolve => { release = resolve })
    : Promise.resolve({ options: ['HDR'], subscribeGroups: ['HDR'], bestVersionGroups: [], searchGroups: [] }) }
  const page = settingsPage(repo)
  const old = page.openSubscribeSearchSettings()
  await page.openSubscribeSearchSettings()
  page.toggleRuleGroup('best', 'HDR')
  release({ options: ['old'], subscribeGroups: ['old'], bestVersionGroups: [], searchGroups: [] })
  await old
  assert.deepEqual(Array.from(page.subscribeRuleGroups), ['HDR'])
  assert.deepEqual(Array.from(page.bestVersionRuleGroups), ['HDR'])
})

/** 把真实发现页和全部收藏页的非 UI 逻辑放到同一个模拟仓库中运行。 */
function discoveryPages(repo) {
  const start = pageSource.indexOf('function discoverMediaKey(')
  const keys = pageSource.slice(start, pageSource.indexOf('\n@Component', start))
  const components = ['HarmonyDiscoverPage', 'HarmonyExplorePage'].map(name => {
    const index = pageSource.indexOf('export struct ' + name + ' {')
    return pageSource.slice(index, pageSource.indexOf('  @Builder', index))
      .replace('export struct', 'export class')
      .replace(/@(StorageLink|StorageProp|Watch)\([^)]*\)\s*/g, '')
      .replace(/@(Prop|State)\s*/g, '') + '}\n'
  })
  const compiled = ts.transpileModule(keys + '\nexport {discoverMediaKey, discoverPosterKey};\n' + components.join('\n'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, {
    exports, DEFAULT_DISCOVER_MODULES: [], buildBangumiYears: () => [],
    /** 模拟无界面的滚动容器。 */
    Scroller: class {},
    MoviePilotRepository: { shared: () => repo, allowsMediaType: type => type !== 'music' },
  })
  const grid = new exports.HarmonyExplorePage()
  grid.activeSource = 'favorites'
  const home = new exports.HarmonyDiscoverPage()
  home.canBrowse = true
  return { home, grid, key: exports.discoverMediaKey, poster: exports.discoverPosterKey }
}

test('发现页切换菜单对旧分库回退到来源名称，仍优先显示已知类型', () => {
  const { repo } = harness()
  const { home } = discoveryPages(repo)
  const local = 'MoviePilot Local'
  home.libraries = [{ serverName: local }, { serverName: 'Home', serverType: 'plex' }]
  assert.equal(home.librarySourceType(local), local)
  assert.equal(home.librarySourceType('Home'), 'plex')
  assert.equal(home.librarySourceType('Other'), 'Other')
})

test('发现页并行刷新只读取一次媒体服务器和绑定，跨服务器同号条目保留正确的身份', async () => {
  const { repo } = harness()
  let clients = 0
  let bindings = 0
  repo.fetchMediaServerAccountBindings = async () => { bindings++; return [{ bound: true, server: 'B' }] }
  repo.get = async (segments, query) => {
    const route = segments.join('/')
    if (route === 'mediaserver/clients') {
      clients++
      return { status: 200, body: JSON.stringify([{ name: 'A' }, { name: 'B' }]) }
    }
    return { status: 200, body: JSON.stringify([{ item_id: '7', title: query.server, type: '电影' }]) }
  }
  const { home, key, poster } = discoveryPages(repo)
  home.canBrowse = false
  await home.refreshMediaRows(0)
  assert.deepEqual([clients, bindings], [0, 0])
  home.canBrowse = true
  await home.refreshMediaRows(0)
  assert.equal(clients, 1)
  assert.equal(bindings, 1)
  assert.equal(home.libraries.length, 2)
  for (const items of [home.continueItems, home.recentItems]) {
    assert.deepEqual(Array.from(items, it => it.serverName), ['B', 'A'])
    assert.equal(new Set(items.map(key)).size, 2)
    assert.equal(new Set(items.map(poster)).size, 2)
  }
})

test('收藏变更先于旧读取返回时不得复活条目，网络错误保留上一次成功列表', async () => {
  const { repo } = harness()
  const { home } = discoveryPages(repo)
  let complete
  repo.fetchMediaServerFavorites = () => new Promise(resolve => { complete = resolve })
  const stale = home.refreshFavorites()
  repo.fetchMediaServerFavorites = async () => [{ id: 'new' }]
  await home.refreshFavorites()
  complete([{ id: 'removed' }])
  await stale
  repo.fetchMediaServerFavorites = async () => { throw Error('offline') }
  await home.refreshFavorites()
  assert.deepEqual(Array.from(home.favoriteItems, it => it.id), ['new'])
})

test('收藏全部按页加载、跨服务器去重、失败重试，刷新后旧分页无效', async () => {
  const { repo } = harness()
  const { grid } = discoveryPages(repo)
  const pages = []
  const first = Array.from({ length: 20 }, (_, i) => ({ item_id: String(i), server: 'A', title: 'movie ' + i }))
  let fail = true
  repo.get = async (path, query) => {
    pages.push(query.page)
    assert.equal(path.join('/'), 'mediaserver/favorites')
    if (query.page === '2' && fail) { fail = false; return { status: 500, body: '' } }
    return { status: 200, body: JSON.stringify(query.page === '1' ? first : [first[0], { ...first[0], server: 'B' }]) }
  }
  await grid.fetchCurrent()
  await grid.loadNextPage()
  assert.equal(grid.retryFavoritePage, 2)
  await grid.loadFavorites(grid.retryFavoritePage)
  assert.deepEqual(pages, ['1', '2', '2'])
  assert.equal(grid.items.length, 21)
  assert.equal(grid.hasMore, false)
  await grid.fetchCurrent()
  let finish
  repo.fetchMediaServerFavorites = () => new Promise(resolve => { finish = resolve })
  const stale = grid.loadNextPage()
  repo.fetchMediaServerFavorites = async () => []
  await grid.fetchCurrent()
  finish([{ id: 'stale' }])
  await stale
  assert.equal(grid.items.length, 0)
  assert.equal(grid.loadingMore, false)
})

test('智慧屏发现详情使用当前成员的条目和来源，撤权后仍保留订阅', async () => {
  const source = fs.readFileSync(path.join(root, 'harmony/tv_entry/src/main/ets/tv/TvMediaDetailView.ets'), 'utf8')
  const logic = source.slice(source.indexOf('export struct TvMediaDetailView'), source.indexOf('  build() {'))
    .replace('export struct TvMediaDetailView', 'export class TvMediaDetailView')
    .replace(/@(Prop|Link|State)\s*/g, '') + '}\n'
  const compiled = ts.transpileModule(logic, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const { repo } = harness()
  repo.resolveCanonicalMediaIdentity = () => ({ mediaSource: 'themoviedb', rawMediaId: '92' })
  let visible = true
  repo.postJson = async (parts, payload) => {
    assert.equal(parts.join('/'), 'media/status')
    assert.equal(JSON.parse(payload)[0].media_id, '92')
    const data = [visible ? { item_id: 'tv-1', server: 'MoviePilot Local', subscribed: true } : { subscribed: true }]
    return { status: 200, body: JSON.stringify({ success: true, data }) }
  }
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, MoviePilotRepository: { shared: () => repo } })
  const screen = new exports.TvMediaDetailView()
  screen.fallbackMedia = { title: '测试剧集', type: '电视剧', year: '2026' }
  await screen.loadDetail()
  assert.equal(screen.libraryItemId, 'tv-1')
  assert.equal(screen.libraryServer, 'MoviePilot Local')
  visible = false
  await screen.loadDetail()
  assert.equal(screen.libraryItemId, '')
  assert.equal(screen.libraryServer, '')
  assert.equal(screen.isSubscribed, true)
})
