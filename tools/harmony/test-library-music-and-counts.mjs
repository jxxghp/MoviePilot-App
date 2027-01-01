/** 运行真实鸿蒙专辑页和统计方法，核对媒体库匹配、播放队列与月增口径。 */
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
const permissions = {}
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/api/HarmonyPermissions.ets'), 'utf8'), {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
}).outputText, { exports: permissions })

/** 用独立的仓库实例执行生产请求解析，隔离系统模块与账户状态。 */
function harness() {
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, require: id => id.endsWith('/HarmonyPermissions') ? permissions : {} })
  const repo = Object.create(exports.MoviePilotRepository.prototype)
  repo.cachedMediaServers = new Map()
  repo.nativePasskeySessionGeneration = 1
  repo.resolveImageUrl = value => value ?? ''
  exports.MoviePilotRepository.shared = () => repo
  return { repo, Repository: exports.MoviePilotRepository }
}

const page = fs.readFileSync(path.join(root, 'harmony/features/discover/src/main/ets/MusicSheets.ets'), 'utf8')
const logic = page.slice(page.indexOf('export struct MusicAlbumArtistSheetHost'), page.indexOf('  @Builder'))
  .replace('export struct', 'export class')
  .replace(/@(StorageLink|Watch)\([^)]*\)\s*/g, '').replace(/@(State|Link|Prop)\s*/g, '') + '}\n'
const sheet = ts.transpileModule(logic, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(sheet.diagnostics.length, 0)

/** 构造实例的标准 HTTP 响应包裹。 */
function response(data) {
  return { status: 200, body: JSON.stringify({ success: true, data }) }
}

test('本地分库优先使用管理员封面，移除后用作品海报且不覆盖电视背景', async () => {
  const { repo } = harness()
  const cover = '/api/v1/mediaserver/chapter-image?server=MoviePilot+Local&itemid=a&index=-4'
  const row = { id: 'a', name: '电影', server_type: 'local', image_list: ['/poster.jpg'] }
  repo.get = async () => response([{ ...row, image: cover }, { ...row, id: 'b', image: null }])
  const [custom, automatic] = await repo.fetchMediaServerLibraries(['MoviePilot Local'])
  assert.equal(custom.imageUrl, cover)
  assert.equal(custom.hasLocalCover, true)
  assert.equal(automatic.imageUrl, '/poster.jpg')
  assert.equal(automatic.hasLocalCover, false)
})

/** 只替换网络和播放器边界，真实执行曲目筛选、状态更新及点播。 */
function albumPage() {
  const { repo, Repository } = harness()
  const exports = {}
  vm.runInNewContext(sheet.outputText, {
    exports, MoviePilotRepository: Repository, harmonyText: (_locale, _ctx, key) => key,
    buildPlaybackRequestFromStreamInfo: (_stream, _title, _subtitle, extras) => extras,
  })
  const host = new exports.MusicAlbumArtistSheetHost()
  const seed = { title: 'Blue', artist: 'Amber', id: 'a', mediaSource: 'musicbrainz' }
  const tracks = ['One', 'Two', 'Three'].map((title, i) => ({ title, artist: seed.artist, track_number: i + 1 }))
  const library = tracks.map(({ title }, i) => ({
    title, type: '音乐', subtitle: 'Amber · Blue', item_id: String(i + 10), server: 'Library',
  }))
  const streams = []
  const played = []
  host.visible = true
  host.getUIContext = () => ({})
  host.onPlayMedia = request => played.push(request)
  repo.get = async parts => {
    if (parts[0] === 'music') return response({ ...seed, media_id: parts.at(-1), tracks })
    if (parts[1] === 'clients') return response([{ name: 'Library', type: 'emby' }])
    throw new Error('Unexpected GET ' + parts.join('/'))
  }
  repo.postJson = async (parts, raw) => {
    if (parts[0] === 'media') return response([{ subscribed: true }])
    assert.equal(parts.join('/'), 'music/library/status')
    const [item] = JSON.parse(raw).items
    assert.equal(item.music_type, 'album')
    assert.equal(item.total_tracks, undefined)
    return response([{ ...item, exists: true }])
  }
  repo.getMultiQuery = async (parts, query) => {
    assert.equal(parts.join('/'), 'mediaserver/search')
    const params = Object.fromEntries(query)
    assert.equal(params.type, '音乐')
    return response(library.filter(item => params.keyword === item.title))
  }
  repo.fetchVideoStreamInfo = async (id, server) => {
    streams.push([id, server]); return { contentUrl: '/audio', mediaType: 'audio' }
  }
  return { host, repo, library, streams, seed, tracks, played }
}

test('无服务器、未入库、无分轨或拒绝访问时，即使已订阅也不能播放', async () => {
  for (const scenario of ['offline', 'missing', 'empty', 'forbidden']) {
    const { host, repo, seed, tracks, streams } = albumPage()
    if (scenario === 'offline') repo.fetchMediaServerClients = async () => []
    if (scenario === 'empty') tracks.length = 0
    const post = repo.postJson
    repo.postJson = async (parts, raw) => parts[0] === 'media' ? post(parts, raw) : scenario === 'forbidden'
      ? { status: 403, body: '' } : response([{ media_id: 'a', media_source: 'musicbrainz', exists: false }])
    let lookups = 0
    repo.getMultiQuery = async () => { lookups++; return response([]) }
    await host.loadAlbumFromSeed(seed)
    assert.equal(host.albumDetail.title, 'Blue')
    assert.equal(host.isSubscribed, true)
    assert.equal(host.canPlayAlbum(), false)
    assert.equal(host.libraryTracks.size, 0)
    await host.playAlbumTrackAt(0)
    assert.equal(lookups, 0)
    assert.deepEqual(streams, [])
  }
})

test('部分入库：排除同名异专辑，队列只含已匹配歌曲，原曲序转为队列下标', async () => {
  const { host, library, streams, seed, played } = albumPage()
  library[0].subtitle = 'Amber · Green'
  await host.loadAlbumFromSeed(seed)
  assert.equal(host.canPlayAlbum(), false)
  assert.deepEqual([...host.libraryTracks.keys()], [1, 2])
  await host.playAlbumTrackAt(0)
  assert.deepEqual(streams, [])
  await host.playAlbumTrackAt(2)
  assert.deepEqual(streams, [['12', 'Library']])
  assert.equal(played[0].queueIndex, 1)
  assert.deepEqual(Array.from(played[0].queue, x => x.itemId), ['11', '12'])
})

test('完整入库：浏览不创建播放会话，点击后从实际库内首曲开始', async () => {
  const { host, streams, seed, played } = albumPage()
  await host.loadAlbumFromSeed(seed)
  assert.equal(host.canPlayAlbum(), true)
  assert.deepEqual(streams, [])
  await host.playAlbumTrackAt(0)
  assert.deepEqual(streams, [['10', 'Library']])
  assert.equal(played[0].queue.length, 3)
})

test('切换专辑或账号后旧回执不能恢复播放按钮或启动播放器', async () => {
  const { host, repo, seed, played } = albumPage()
  let finish
  const delayed = new Promise(resolve => { finish = resolve })
  const detail = repo.fetchMusicAlbumDetail.bind(repo)
  repo.fetchMusicAlbumDetail = async id => id === 'old' ? delayed : detail(id)
  const old = host.loadAlbumFromSeed({ ...seed, id: 'old' })
  await host.loadAlbumFromSeed(seed)
  finish({ title: 'Stale', tracks: [] })
  await old
  assert.equal(host.albumDetail.title, 'Blue')
  assert.equal(host.canPlayAlbum(), true)
  repo.fetchVideoStreamInfo = async () => {
    repo.nativePasskeySessionGeneration++
    return { contentUrl: '/audio', mediaType: 'audio' }
  }
  await host.playAlbumTrackAt(1)
  assert.deepEqual(played, [])
})

test('我的：媒体库总数和本月新增不混入订阅数或近期整理量，兼容旧字段', async () => {
  const { repo } = harness()
  repo.permissionState = permissions.parseHarmonyPermissions('{"library":true,"manage":true}', false)
  const values = { movie_count: 8, tv_count: 2, episode_count: 12, music_count: 4, subscribe_count: 23,
    movie_count_month: 3, tv_count_month: 1, episode_count_month: 0, music_count_month: 2,
    movie_monthly: 7, tv_add: 2, episode_add: 5, music_monthly: 4 }
  repo.get = async parts => response(parts[1] === 'statistic' ? values : parts[1] === 'transfer' ? [17, 5] : [])
  const stats = await repo.fetchDashboardStats(false)
  assert.deepEqual([stats.movieCount, stats.tvCount, stats.episodeCount, stats.musicCount], [8, 2, 12, 4])
  assert.deepEqual([stats.movieMonthly, stats.tvMonthly, stats.episodeMonthly, stats.musicMonthly], [3, 1, 0, 2])
  assert.deepEqual(Array.from(stats.transferCounts), [17, 5])
  for (const key of Object.keys(values)) if (key.endsWith('_count_month')) delete values[key]
  const legacy = await repo.fetchDashboardStats(false)
  assert.deepEqual([legacy.movieMonthly, legacy.tvMonthly, legacy.episodeMonthly, legacy.musicMonthly], [7, 2, 5, 4])
})

test('本地和 Emby 音乐专辑曲目分页读取 browse 并按碟片曲序稳定排序，Navidrome 走 season-episodes', async () => {
  const { repo } = harness()
  const calls = []
  repo.get = async (parts, query) => {
    calls.push([parts.join('/'), query])
    if (parts.join('/') === 'mediaserver/browse') {
      const start = Number(query.start_index || 0)
      if (start === 0) {
        return response({
          items: [
            { item_id: 'f1', item_type: 'Folder', title: 'Booklet' },
            { item_id: 't3', item_type: 'Audio', title: '一点点', disc_number: 1, track_number: 3, duration_ms: 222000 },
            { item_id: 't1', item_type: 'Audio', title: '床边故事', disc_number: 1, track_number: 1, duration_ms: 225000 },
          ],
          total_count: 4,
          has_more: true,
          next_start_index: 3,
        })
      }
      return response({
        items: [
          { item_id: 't2', item_type: 'Audio', title: '说走就走', disc_number: 1, track_number: 2, duration_ms: 266000 },
        ],
        total_count: 4,
        has_more: false,
        next_start_index: 4,
      })
    }
    if (parts.join('/') === 'mediaserver/season-episodes') {
      return response([
        { item_id: 'nav2', item_type: 'Audio', title: 'Track 2', episode_number: 2 },
        { item_id: 'nav1', item_type: 'Audio', title: 'Track 1', episode_number: 1 },
      ])
    }
    throw new Error('Unexpected GET ' + parts.join('/'))
  }

  const localTracks = await repo.fetchMediaServerAlbumTracks('MoviePilot Local', 'album-1', 'local')
  assert.deepEqual(Array.from(localTracks, t => t.itemId), ['t1', 't2', 't3'])
  assert.equal(calls[0][0], 'mediaserver/browse')
  assert.equal(calls[0][1].parent_id, 'album-1')
  assert.equal(calls[0][1].item_type, 'Audio')
  assert.equal(calls[1][1].start_index, '3')

  calls.length = 0
  const navTracks = await repo.fetchMediaServerAlbumTracks('Navidrome', 'album-2', 'navidrome')
  assert.deepEqual(Array.from(navTracks, t => t.itemId), ['nav1', 'nav2'])
  assert.equal(calls[0][0], 'mediaserver/season-episodes')
})

test('继续观看：排除音乐、音频及 Navidrome 条目，仅保留影视续播记录', async () => {
  const { repo } = harness()
  const RepoClass = repo.constructor
  assert.equal(RepoClass.isMusicContinueWatchingItem('音乐', 'Audio', 'local'), true)
  assert.equal(RepoClass.isMusicContinueWatchingItem('', 'MusicAlbum', 'local'), true)
  assert.equal(RepoClass.isMusicContinueWatchingItem('', '', 'navidrome'), true)
  assert.equal(RepoClass.isMusicContinueWatchingItem('电影', 'Movie', 'local'), false)

  repo.get = async (parts, query) => {
    if (parts.join('/') === 'mediaserver/playing') {
      if (query.server === 'Navidrome') {
        return response([
          { id: 'n1', title: '七里香', type: '音乐', server_type: 'navidrome', percent: 50 },
        ])
      }
      return response([
        { id: 'm1', title: '星际穿越', type: '电影', item_type: 'Movie', percent: 30 },
        { id: 'a1', title: '床边故事', type: '音乐', item_type: 'Audio', percent: 45 },
        { id: 'al1', title: '叶惠美', item_type: 'MusicAlbum', percent: 20 },
        { id: 'e1', title: '三体', type: '电视剧', item_type: 'Episode', percent: 60 },
      ])
    }
    throw new Error('Unexpected GET ' + parts.join('/'))
  }

  const items = await repo.fetchContinueWatching(['MoviePilot Local', 'Navidrome'])
  assert.deepEqual(Array.from(items, item => item.id), ['m1', 'e1'])
})
