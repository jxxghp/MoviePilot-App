/** 校验鸿蒙探索页 Bangumi 排序与 TMDB 剧集类型配置，以及仓库 fetchExplore 请求参数契约。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compilerPath = [
  process.env.DEVECO_SDK_HOME,
  process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk',
  '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk',
].filter(Boolean).flatMap(sdk => [
  path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compilerPath)

/** 提取并执行 DiscoverPages 中的探索筛选常量定义。 */
function loadDiscoverFilterConstants() {
  const source = fs.readFileSync(
    path.join(root, 'harmony/features/discover/src/main/ets/DiscoverPages.ets'),
    'utf8',
  )
  const start = source.indexOf('interface ExploreFilterOption')
  const end = source.indexOf('function buildBangumiYears', start)
  assert.ok(start >= 0 && end > start, '应能定位探索筛选常量定义段')
  const snippet = `${source.slice(start, end)}
export { TMDB_MOVIE_GENRES, TMDB_TV_GENRES, BANGUMI_SORTS };`
  const compiled = ts.transpileModule(snippet, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0, '探索筛选常量应能无诊断错误编译')
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports })
  return exports
}

/** 提取并执行 MoviePilotRepository.fetchExplore 生产方法，校验发出的路径与查询参数。 */
function loadFetchExplore() {
  const source = fs.readFileSync(
    path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'),
    'utf8',
  )
  const start = source.indexOf('  async fetchExplore(')
  const end = source.indexOf('  /** 解析 `/api/v1/media/source`', start)
  assert.ok(start >= 0 && end > start, '应能定位 MoviePilotRepository.fetchExplore')
  const snippet = `interface MpExploreFilterOptions {
  genreId?: string;
  language?: string;
  tags?: string;
  doubanSort?: string;
  bangumiSort?: string;
  bangumiCat?: string;
  bangumiYear?: string;
}
interface MpMediaItem { id: string; }
function parseJsonSafe(raw: string): object { return JSON.parse(raw); }
function unwrapArray(obj: object): object[] { return Array.isArray(obj) ? obj : []; }
export class RepoHarness {
  calls: Array<{ segments: string[]; query: Record<string, string> }> = [];
  async get(segments: string[], query: Record<string, string>) {
    this.calls.push({ segments: segments.slice(), query: { ...query } });
    return { status: 200, body: '[]' };
  }
  parseMediaItem(_raw: object, _src: string): MpMediaItem | null { return null; }
${source.slice(start, end)}
}`
  const compiled = ts.transpileModule(snippet, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0, 'fetchExplore 应能无诊断错误编译')
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports })
  return exports.RepoHarness
}

test('Harmony 探索页 Bangumi 排序不含 heat 且 TMDB 剧集使用官方剧集类型 ID', () => {
  const { TMDB_MOVIE_GENRES, TMDB_TV_GENRES, BANGUMI_SORTS } = loadDiscoverFilterConstants()
  assert.deepEqual(Array.from(BANGUMI_SORTS, opt => opt.value), ['rank', 'date'])
  assert.equal(BANGUMI_SORTS.some(opt => opt.value === 'heat' || opt.label === '热门'), false)

  const tvGenreIds = new Set(Array.from(TMDB_TV_GENRES, opt => opt.value))
  assert.ok(tvGenreIds.has('10759'))
  assert.ok(tvGenreIds.has('10765'))
  assert.equal(tvGenreIds.has('28'), false)
  assert.equal(tvGenreIds.has('878'), false)
  assert.equal(tvGenreIds.has('14'), false)

  const movieGenreIds = new Set(Array.from(TMDB_MOVIE_GENRES, opt => opt.value))
  assert.ok(movieGenreIds.has('28'))
  assert.ok(movieGenreIds.has('878'))
  assert.ok(movieGenreIds.has('14'))
})

test('Harmony fetchExplore 兜底 Bangumi 排序并为 TMDB 高分排序附带最低评分人数', async () => {
  const RepoHarness = loadFetchExplore()
  const repo = new RepoHarness()

  await repo.fetchExplore('bangumi', 'popularity.desc', 1, { bangumiSort: 'heat' })
  await repo.fetchExplore('bangumi', 'popularity.desc', 1, { bangumiSort: 'date', bangumiCat: '1', bangumiYear: '2026' })
  await repo.fetchExplore('tmdb_tvs', 'vote_average.desc', 1, { genreId: '10759' })
  await repo.fetchExplore('tmdb_movies', 'vote_average.desc', 1, { genreId: '28' })
  await repo.fetchExplore('tmdb_movies', 'popularity.desc', 1, { genreId: '28' })

  const calls = JSON.parse(JSON.stringify(repo.calls))
  assert.deepEqual(calls[0], {
    segments: ['discover', 'bangumi'],
    query: { page: '1', type: '2', count: '30', sort: 'rank' },
  })
  assert.deepEqual(calls[1], {
    segments: ['discover', 'bangumi'],
    query: { page: '1', type: '2', count: '30', sort: 'date', cat: '1', year: '2026' },
  })
  assert.deepEqual(calls[2], {
    segments: ['discover', 'tmdb_tvs'],
    query: { page: '1', sort_by: 'vote_average.desc', vote_count: '50', with_genres: '10759' },
  })
  assert.deepEqual(calls[3], {
    segments: ['discover', 'tmdb_movies'],
    query: { page: '1', sort_by: 'vote_average.desc', vote_count: '50', with_genres: '28' },
  })
  assert.deepEqual(calls[4], {
    segments: ['discover', 'tmdb_movies'],
    query: { page: '1', sort_by: 'popularity.desc', with_genres: '28' },
  })
})
