/** 执行真实 ArkTS 排期逻辑、缓存与 Repository 请求，验收三端共用的行为边界。 */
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

/** 使用 SDK 编译实际 ArkTS 源码，避免测试另写一份实现。 */
function compile(relative) {
  const result = ts.transpileModule(fs.readFileSync(path.join(root, relative), 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0)
  return result.outputText
}

const model = {}
vm.runInNewContext(compile('harmony/commons/core_rust_bridge/src/main/ets/api/SubscribeAirSchedule.ets'), { exports: model, Date })
const { SubscribeAirSchedule: schedule, SubscribeAirScheduleCache: Cache } = model
const today = new Date(2026, 11, 5, 8)
const project = (episode, date) => schedule.project(episode, date, today)

/** 由测试显式控制在途请求回执，确定性验证请求交错顺序。 */
function deferred() {
  let resolve
  const promise = new Promise(done => { resolve = done })
  return { promise, resolve }
}

test('四种日期阶段、中文星期、跨年与完整无障碍文案', () => {
  assert.equal(project(null, '2026-12-08').title, '12月8日 周二 上映')
  assert.equal(project(null, '2026-12-08').relativeText, '3天后')
  assert.equal(project(5, '2026-12-08').accessibilityText, '第5集，12月8日 周二播出，3天后')
  assert.equal(project(5, '2026-12-05 20:00:00').title, 'E05 · 今天播出')
  assert.equal(project(null, '2026-12-05').title, '今天上映')
  assert.equal(project(null, '2026-12-01').title, '已上映 · 12月1日 周二')
  assert.equal(project(null, '2026-12-01').relativeText, '4天前')
  assert.equal(project(108, '').title, 'E108 · 播出时间待定')
  assert.equal(project(null, undefined).phase, 'pending')
  assert.equal(project(null, '2027-06-01').title, '2027年6月1日 上映')
})

test('倒计时 99/100 天、已过 30/31 天边界及非法日期', () => {
  assert.equal(project(null, '2026-12-06').relativeText, '明天')
  assert.equal(project(null, '2026-12-04').relativeText, '昨天')
  assert.equal(project(null, '2027-03-14').relativeText, '99天后')
  assert.equal(project(null, '2027-03-15').relativeText, '')
  assert.equal(project(null, '2026-11-05').relativeText, '30天前')
  assert.equal(project(null, '2026-11-04').relativeText, '')
  for (const date of ['2026-02-29', '2026-04-31', '2026-13-01', '2026-12-xx']) {
    assert.equal(project(null, date).phase, 'pending')
  }
})

test('普通模式精确跳集、顺序补足、无效 note 与起订范围', () => {
  assert.equal(schedule.targetEpisode({ totalEpisode: 12, lackEpisode: 2, completedEpisode: 10,
    note: [1, 2, 3, 5, 6, 7, 8, 9, 10, 11] }), 4)
  assert.equal(schedule.targetEpisode({ totalEpisode: 10, lackEpisode: 4, note: [] }), 7)
  assert.equal(schedule.targetEpisode({ totalEpisode: 12, startEpisode: 5, lackEpisode: 8, completedEpisode: 4 }), 5)
  assert.equal(schedule.targetEpisode({ totalEpisode: 10, completedEpisode: 3, note: [0, 7, 7, 99] }), 3)
  assert.equal(schedule.targetEpisode({ totalEpisode: 8, startEpisode: 9, lackEpisode: 8 }), null)
  assert.equal(schedule.targetEpisode({ totalEpisode: 6, lackEpisode: 0 }), null)
  assert.equal(schedule.targetEpisode({ totalEpisode: 0 }), null)
  assert.equal(schedule.targetEpisode({}), null)
})

test('洗版取未获取空槽，已有初版不作为下一缺集', () => {
  assert.equal(schedule.targetEpisode({ totalEpisode: 8, lackEpisode: 3, completedEpisode: 2, bestVersion: true }), 6)
  assert.equal(schedule.targetEpisode({ totalEpisode: 8, lackEpisode: 0, completedEpisode: 2, bestVersion: true }), null)
  assert.equal(schedule.targetEpisode({ totalEpisode: 8, lackEpisode: 4, completedEpisode: 2, note: [6, 7],
    bestVersion: true, episodePriority: { 1: 100, 4: 100, 6: 50 } }), 2)
})

test('同键请求合并及成功缓存复用', async () => {
  const cache = new Cache()
  const entered = deferred()
  const release = deferred()
  let calls = 0
  const first = cache.load('same', async () => { calls++; entered.resolve(); await release.promise; return { releaseDate: '2026-12-08', episodeAirDates: {} } })
  await entered.promise
  const second = cache.load('same', async () => { throw new Error('重复请求') })
  release.resolve()
  assert.equal(await first, await second)
  assert.equal((await cache.load('same', async () => { throw new Error('未缓存') })).releaseDate, '2026-12-08')
  assert.equal(calls, 1)
})

test('刷新后晚到的旧回执不能覆盖新缓存', async () => {
  const cache = new Cache()
  const entered = deferred()
  const release = deferred()
  const old = cache.load('same', async () => { entered.resolve(); await release.promise; return { releaseDate: 'old', episodeAirDates: {} } })
  await entered.promise
  cache.invalidate()
  await cache.load('same', async () => ({ releaseDate: 'new', episodeAirDates: {} }))
  release.resolve()
  assert.equal(await old, null)
  assert.equal(cache.cached('same').releaseDate, 'new')
})

test('最多三路查询且失败释放槽位', async () => {
  const cache = new Cache()
  let active = 0
  let peak = 0
  await Promise.all(Array.from({ length: 8 }, (_, i) => cache.load(String(i), async () => {
    active++; peak = Math.max(peak, active)
    await new Promise(setImmediate)
    active--
    return { episodeAirDates: {} }
  })))
  assert.equal(peak, 3)
  assert.equal(active, 0)
  assert.equal(await cache.load('failed', async () => { throw new Error('unavailable') }), null)
  assert.ok(await cache.load('failed', async () => ({ episodeAirDates: {} })))
})

/** 用真实 Repository 接口组装逻辑，仅替换原生传输和安全存储。 */
function repository(get) {
  /** 排期测试只替换系统传输，认证代次使用独立专项覆盖。 */
  class Transport {
    /** 记录实例的行为不属于排期计算测试。 */
    setBaseUrl() {}
    /** 满足真实仓库的会话同步接口。 */
    setSessionToken() {}
    /** 本夹具不访问证书或真实网络。 */
    setAllowSelfSigned() {}
    /** 本夹具不持有真实 Cookie。 */
    clearCookies() {}
  }
  const exports = {}
  vm.runInNewContext(compile('harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'), {
    exports, Date,
    AppStorage: { setOrCreate() {}, get() { return undefined } },
    require: name => {
      if (name.endsWith('/SubscribeAirSchedule')) return model
      if (name.endsWith('/RustCoreBridge')) return { RustCoreBridge: { normalizeServerAddress: value => value } }
      if (name.endsWith('/NativeRcpTransport')) return { NativeRcpTransport: Transport }
      if (name.endsWith('/NativeHuksStore')) return { NativeHuksStore: { shared: () => ({ invalidateAuthWrites() {} }) } }
      if (name.endsWith('/CloudflareAccessOAuthManager')) return { CloudflareAccessOAuthManager: { shared: () => ({ hydrateOrigin: async () => {} }) } }
      return {}
    },
  })
  const repo = exports.MoviePilotRepository.shared()
  repo.configureServer('https://example.invalid')
  repo.setAuthToken('synthetic-session')
  repo.get = get
  return repo
}

test('真实请求保留来源、季及剧集组，非 TMDB 先换身份；下拉刷新重取', async () => {
  const calls = []
  const repo = repository(async (parts, query) => {
    calls.push([Array.from(parts), JSON.parse(JSON.stringify(query))])
    return { status: 200, body: JSON.stringify(parts[0] === 'media' ? { tmdb_id: '42', release_date: '2026-12-08' } :
      [{ episode_number: 5, air_date: '2026-12-08' }]) }
  })
  const tv = { type: '电视剧', mediaSource: 'douban', mediaId: '123', season: 2, episodeGroup: 'group-1' }
  assert.equal((await repo.fetchSubscribeAirSchedule(tv)).episodeAirDates['5'], '2026-12-08')
  assert.deepEqual(calls, [
    [['media', '123'], { media_source: 'douban', type_name: '电视剧' }],
    [['tmdb', '42', '2'], { episode_group: 'group-1' }],
  ])
  await repo.fetchSubscribeAirSchedule(tv)
  assert.equal(calls.length, 2)
  repo.invalidateSubscribeAirSchedules()
  await repo.fetchSubscribeAirSchedule(tv)
  assert.equal(calls.length, 4)
  assert.equal((await repo.fetchSubscribeAirSchedule({ ...tv, type: '电影' })).releaseDate, '2026-12-08')
  await repo.fetchSubscribeAirSchedule({ ...tv, mediaSource: 'themoviedb', mediaId: '42' })
  assert.equal(calls.at(-1)[0][0], 'tmdb')
})

test('查询失败静默隐藏，切换会话拦截旧结果，订阅解析保留完成数与跳集事实', async () => {
  const entered = deferred()
  const release = deferred()
  const repo = repository(async () => { entered.resolve(); await release.promise; return { status: 200, body: '{"release_date":"old"}' } })
  const movie = { type: '电影', mediaSource: 'themoviedb', mediaId: '42', season: 0 }
  const old = repo.fetchSubscribeAirSchedule(movie)
  await entered.promise
  repo.configureServer('https://another.invalid')
  repo.setAuthToken('synthetic-next-session')
  release.resolve()
  assert.equal(await old, null)
  assert.equal(repo.cachedSubscribeAirSchedule(movie), null)
  repo.get = async () => ({ status: 503, body: '{}' })
  assert.equal(await repo.fetchSubscribeAirSchedule(movie), null)
  const parsed = repo.parseSubscribeRecord({ id: 1, name: '示例', type: '电视剧', season: 2, total_episode: 10, lack_episode: 3,
    note: '[1,3,7]', completed_episode: 7, media_source: 'douban', media_id: '123', episode_group: 'g' })
  assert.equal(parsed.completedEpisode, 7)
  assert.deepEqual(Array.from(parsed.note), [1, 3, 7])
  assert.equal(parsed.mediaSource, 'douban')
  assert.equal(parsed.episodeGroup, 'g')
  assert.equal(parsed.hasSeason, true)
  const noSeason = repo.parseSubscribeRecord({ id: 2, name: '无季号剧集', type: '电视剧', season: null, total_episode: 10, lack_episode: 3,
    media_source: 'themoviedb', media_id: '42' })
  assert.equal(noSeason.hasSeason, false)
  let seasonZeroCalled = false
  repo.get = async () => { seasonZeroCalled = true; return { status: 200, body: '[]' } }
  assert.equal(await repo.fetchSubscribeAirSchedule(noSeason), null)
  assert.equal(seasonZeroCalled, false)
  const specials = repo.parseSubscribeRecord({ id: 3, name: '特别篇', type: '电视剧', season: 0, total_episode: 2, lack_episode: 1,
    media_source: 'themoviedb', media_id: '42' })
  assert.equal(specials.hasSeason, true)
  assert.ok(await repo.fetchSubscribeAirSchedule(specials))
  assert.equal(seasonZeroCalled, true)
})
