/** 执行真实分卷规划与累计时间轴，验证版本隔离、选段和同季队列续接。 */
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

/** 只替换网络边界，运行仓库中的实际协议规则和播放请求构造。 */
function harness(details) {
  const calls = []
  const repository = {
    async fetchMediaServerDetail(id) { calls.push(['detail', id]); return details[id] ?? null },
    async fetchVideoStreamInfo(id, server, source) {
      calls.push(['stream', id, source])
      return { itemId: id, server, mediaSourceId: source, mediaType: 'video',
        title: '合成作品', artist: '', album: '', artworkUrl: '', contentUrl: 'https://synthetic.test/stream',
        resumePositionMs: 0, subtitles: [], chapters: [] }
    },
  }
  const protocol = fs.readFileSync(path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'), 'utf8')
  const start = protocol.indexOf('/** 分卷作品中可独立起播的一段')
  const end = protocol.indexOf('export interface MpMediaServerDetail', start)
  const exports = {}
  const sandbox = { exports, Set, require: id => id === '@kit.MediaKit' ? { media: { PlaybackSpeed: {} } } : ({ MoviePilotRepository: { shared: () => repository }, ...exports }) }
  for (const source of [protocol.slice(start, end), fs.readFileSync(path.join(root,
    'harmony/commons/media_player/src/main/ets/MediaPlayerModels.ets'), 'utf8')]) {
    const compiled = ts.transpileModule(source, {
      compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
    })
    assert.equal(compiled.diagnostics?.length ?? 0, 0)
    vm.runInNewContext(compiled.outputText, sandbox)
  }
  return { ...exports, calls }
}

test('选定版本只展开自己的分卷，第二段使用独立源并保留下一集', async () => {
  const h = harness({
    main: { itemId: 'main', serverType: 'jellyfin', parts: [{ itemId: 'wrong1' }, { itemId: 'wrong2' }] },
    alternate: { itemId: 'alternate', parts: [
      { itemId: 'alt1', index: 1, name: '首段', mediaSourceId: 'source1', durationMs: 60000 },
      { itemId: 'alt2', index: 2, name: '后段', mediaSourceId: 'source2', durationMs: 90000 },
    ] },
  })
  const result = await h.expandMultipartPlayback({ itemId: 'main', mediaSourceId: 'alternate',
    title: '当前集', subtitle: '', isAudio: false, server: 'Home', requestedPartItemId: 'alt2',
    preferredAudioIndex: 7, preferredExternalSubUrl: 'https://synthetic.test/first-sub',
    queue: [{ itemId: 'ep0' }, { itemId: 'main' }, { itemId: 'ep2' }], queueIndex: 1 })
  assert.deepEqual(h.calls, [['detail', 'main'], ['detail', 'alternate'], ['stream', 'alt2', 'source2']])
  assert.equal(Array.from(result.queue, item => item.itemId).join(','), 'ep0,alt1,alt2,ep2')
  assert.equal(result.queueIndex, 2)
  assert.equal(result.preferredAudioIndex, undefined)
  assert.equal(result.preferredExternalSubUrl, undefined)
  const timeline = h.MultipartPlaybackTimeline.from(result, 90000)
  assert.equal(timeline.offsetMs, 60000)
  assert.equal(timeline.durationMs, 150000)
  assert.equal(timeline.target(75000).queueIndex, 2)
  assert.equal(timeline.target(75000).positionMs, 15000)
  assert.equal(timeline.target(60000).positionMs, 0)
})

test('旧后端、未知时长和另一版本查询失败保持原播放，不借用主版本分卷', async () => {
  const h = harness({ main: { itemId: 'main', serverType: 'emby', parts: [{ itemId: 'main' }, { itemId: 'wrong' }] } })
  const request = { itemId: 'main', mediaSourceId: 'missing', title: '合成作品', isAudio: false }
  assert.equal(await h.expandMultipartPlayback(request), request)
  assert.equal(await h.expandMultipartPlayback({ ...request, requestedPartItemId: 'gone' }), null)
  const old = { itemId: 'old', title: '合成作品', isAudio: false }
  assert.equal(await h.expandMultipartPlayback(old), old)
  assert.equal(h.MultipartPlaybackTimeline.from({ partGroupId: 'g', queueIndex: 1,
    queue: [{ partGroupId: 'g' }, { partGroupId: 'g', durationMs: 90000 }] }, 90000), null)
})


test('版本 UI 先同步再发现分卷，旧请求返回不能覆盖新选择', async () => {
  const source = fs.readFileSync(path.join(root, 'harmony/features/media/src/main/ets/MediaServerDetailPage.ets'), 'utf8')
  const start = source.indexOf('  private syncPrePlayUiState()')
  const end = source.indexOf('  /** 保留后端顺序', start)
  const compiled = ts.transpileModule(`class PageHarness { ${source.slice(start, end)} } exports.PageHarness = PageHarness`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const calls = []
  let resolveAlternate
  const alternate = new Promise(resolve => { resolveAlternate = resolve })
  const exports = {}
  vm.runInNewContext(compiled.outputText, {
    exports,
    multipartDetailItemId: (id, source) => source || id,
    MoviePilotRepository: { shared: () => ({ fetchMediaServerDetail: id => { calls.push(id); return alternate } }) },
  })
  let selectedIndex = 1
  const host = Object.assign(new exports.PageHarness(), {
    detail: { itemId: 'main', serverType: 'emby', mediaSources: [{ id: 'main' }, { id: 'alternate' }] },
    selectedSourceIdx: 0, partDetailSeq: 0,
    prePlayState: { activeSources: () => [], activeSourceIndex: () => selectedIndex,
      activeSelection: () => null, activeOwnerItemId: () => 'main' },
    activeSource() { return this.detail.mediaSources[this.selectedSourceIdx] },
    targetServer: () => 'Home',
  })
  host.syncPrePlayUiState()
  assert.deepEqual(calls, ['alternate'])
  selectedIndex = 0
  host.syncPrePlayUiState()
  assert.equal(host.partDetail.itemId, 'main')
  resolveAlternate({ itemId: 'alternate' })
  await alternate
  await Promise.resolve()
  assert.equal(host.partDetail.itemId, 'main')
})

test('取流时自有库的进度优先于旧详情快照，已清零也不恢复旧位置', () => {
  const { buildPlaybackRequestFromStreamInfo } = harness({})
  const stream = { title: '本地影片', artist: '', album: '', mediaType: 'video', subtitles: [],
    serverType: 'local', resumePositionMs: 0 }
  const resolve = () => buildPlaybackRequestFromStreamInfo(stream, '', '', { overrideResumeMs: 98000 }).resumePositionMs
  assert.equal(resolve(), 0)
  stream.resumePositionMs = 54000
  assert.equal(resolve(), 54000)
  stream.serverType = 'other'
  assert.equal(resolve(), 98000)
})
