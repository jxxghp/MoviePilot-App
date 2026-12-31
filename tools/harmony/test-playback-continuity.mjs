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
const mediaPath = path.join(root, 'harmony/commons/media_player/src/main/ets')
const view = fs.readFileSync(path.join(mediaPath, 'NativeMediaPlayerView.ets'), 'utf8')

/** 运行实际播放器规则与界面方法，只替换系统设备、持久化和网络层。 */
function harness({ hdrFormats, config, pending, episodes } = {}) {
  const writes = []
  const disk = new Map()
  const state = { owner: 1 }
  const repo = { fetchMediaServerSeasonEpisodes: async () => episodes,
    settingsSessionGeneration: () => state.owner,
    currentServerUrl: () => 'https://server.invalid',
    currentUserName: () => 'viewer-' + state.owner,
    get: async segments => {
      assert.equal(segments.join('/'), 'user/config/PlaybackTrackPreference.v1')
      if (pending) { await pending }
      return { status: 200, body: JSON.stringify({ data: { value: config } }) }
    },
    postJson: async (segments, data) => writes.push([segments.join('/'), JSON.parse(data)]),
  }
  const preferences = { getPreferencesSync: () => ({
    getSync: key => disk.get(key) ?? '{}',
    putSync: (key, value) => disk.set(key, value),
    flush: async () => {},
  }) }
  const exports = {}
  const body = fs.readFileSync(path.join(mediaPath, 'PlaybackContinuity.ets'), 'utf8')
  const start = view.indexOf('  private checkUpNextTrigger(')
  const end = view.indexOf('  private dismissUpNextCard(', start)
  const select = view.indexOf('  private async changeEdition(')
  const finish = view.indexOf('  private setVideoPlaying(', select)
  assert.ok(select >= 0 && finish > select)
  const chapters = view.slice(view.indexOf('  private videoChapters('), view.indexOf('  private skipTarget('))
  const controls = view.slice(view.indexOf('  private targetPreviousVideoChapter('), view.indexOf('  private jumpToChapter('))
  const methods = view.slice(start, end) + view.slice(select, finish) + chapters + controls
  const compiled = ts.transpileModule(body + '\nexport class Player {\n' + methods + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length, 0)
  vm.runInNewContext(compiled.outputText, {
    exports, setTimeout, isIsoTarget: () => false, mapExternalSubtitlesToOptions: () => [],
    buildPlaybackRequestFromStreamInfo: stream => ({ ...stream }),
    require: () => ({ MoviePilotRepository: { shared: () => repo }, preferences,
      display: { getDefaultDisplaySync: () => ({ hdrFormats }) } }),
  })
  return { ...exports, disk, writes, state, repo }
}

/** 生成异构媒体源，不携带设备、鉴权和播放数据。 */
function edition(id, height, codec, videoRange) {
  return { id, streams: [{ type: 'video', height, codec, videoRange }], container: 'mkv', bitrate: 20000000 }
}

test('跨集按画面规格重新选择版本，明确 SDR 才推荐兼容片源', () => {
  const { editionSignature, recommendedEdition, playbackEditionLabel, supportsHdr } = harness({ hdrFormats: [0, 4] })
  const first = edition('episode-a', 2160, 'hevc', 'HDR')
  const next = [edition('episode-b', 2160, 'hevc', 'HDR'), edition('compatible', 1080, 'h264', 'SDR')]
  assert.equal(supportsHdr(), false)
  assert.equal(harness({ hdrFormats: [2] }).supportsHdr(), true)
  assert.equal(harness().supportsHdr(), undefined)
  assert.equal(recommendedEdition(next, '', false), 1)
  assert.equal(recommendedEdition(next, '', undefined), 0)
  assert.equal(recommendedEdition(next, editionSignature(first), false), 0)
  assert.equal(recommendedEdition(next.reverse(), editionSignature(first), false), 1)
  assert.equal(playbackEditionLabel(first), '2160p · HEVC · HDR · MKV · 20.0 Mbps')
})

test('语言别名、解说和强制标记跨集匹配，不依赖轨道位置', () => {
  const { preferredAudio, preferredSubtitle } = harness()
  const tracks = [{ label: '导演评论', language: 'chi' }, { label: '国语', language: 'zh-Hans' }]
  assert.equal(preferredAudio(tracks, { audio_language: 'zh' }), tracks[1])
  assert.equal(preferredAudio(tracks, { audio_language: 'zh', audio_commentary: true }), tracks[0])
  const subs = [{ label: 'English forced', language: 'eng' }, { label: 'English', language: 'en' }]
  assert.equal(preferredSubtitle(subs, { subtitle_language: 'en', subtitle_forced: true }), subs[0])
  assert.equal(preferredSubtitle(subs, { subtitle_language: 'en' }), subs[1])
  assert.equal(preferredSubtitle(subs, { subtitle_language: 'off' }), undefined)
})

test('读取云端按白名单合并并保存手选，不同步媒体标识与地址', async () => {
  const { PlaybackTrackStore, writes } = harness({ config: {
    audio_language: 'eng', subtitle_language: 'off', item_id: 'ignored',
  } })
  const store = new PlaybackTrackStore()
  store.prepare({})
  assert.equal((await store.current()).audio_language, 'en')
  store.subtitle({ language: 'chi', label: '简体强制', url: 'https://media.invalid/s' })
  await store.writes
  assert.deepEqual(writes, [['user/config/PlaybackTrackPreference.v1', {
    audio_language: 'en', audio_commentary: false, subtitle_language: 'zh', subtitle_forced: true,
  }]])
})

test('晚到云端偏好不能覆盖手选，换账号后禁止旧会话补发', async () => {
  let finish
  const pending = new Promise(resolve => { finish = resolve })
  const { PlaybackTrackStore, writes, state } = harness({ pending, config: { audio_language: 'ja' } })
  const store = new PlaybackTrackStore()
  store.prepare({})
  store.audio({ language: 'eng', label: '主音轨' })
  finish()
  assert.equal((await store.current()).audio_language, 'en')
  await store.writes
  store.subtitle(null)
  state.owner++
  await store.writes
  assert.equal(writes.length, 1)
  assert.equal((await store.current()).audio_language, undefined)
})

test('章节预览遵循切点，跳过须有可验证的下一章节，保留彩蛋', () => {
  const { skipSegment, chapterAt } = harness()
  const chapters = [{ title: '片头', startMs: 100 }, { title: '正片', startMs: 30100 },
    { title: '片尾曲', startMs: 600000 }, { title: '彩蛋', startMs: 690000 }]
  assert.equal(chapterAt(chapters, 99), undefined)
  assert.equal(chapterAt(chapters, 30100), chapters[1])
  assert.equal(skipSegment(chapters, 5000, 720000), chapters[1])
  assert.equal(skipSegment(chapters, 31000, 720000), undefined)
  assert.equal(skipSegment(chapters, 602000, 720000), chapters[3])
  assert.equal(skipSegment(chapters.slice(0, 3), 602000, 720000), undefined)
})

test('长片 93% 处不触发连播，最后五秒仅展示倒计时，回拖后复原', () => {
  const { Player } = harness()
  const player = Object.assign(new Player(), { request: {}, videoQueue: [{}, {}], videoQueueIdx: 0,
    durationMs: 1000000, positionMs: 930000 })
  player.checkUpNextTrigger()
  assert.equal(player.showUpNextCard, false)
  player.positionMs = 997500
  player.checkUpNextTrigger()
  assert.equal(player.upNextCountdownSec, 3)
  player.positionMs = 520000
  player.checkUpNextTrigger()
  assert.equal(player.showUpNextCard, false)
})

test('复制诊断仅保留可信技术参数，剔除文件、地址与任意编码内容', () => {
  const { safePlaybackMetrics } = harness()
  const metrics = safePlaybackMetrics([
    { label: '分辨率', value: '1920 × 1080' }, { label: '音频编码', value: 'TRUEHD' },
    { label: '输出帧率', value: '23.98 fps' }, { label: '文件名', value: 'example.mkv' },
    { label: '视频编码', value: 'https://example.invalid/file' }, { label: '实时码率', value: '12 Mbps ?x=1' },
  ])
  assert.deepEqual(Array.from(metrics), ['分辨率 1920 × 1080', '音频编码 TRUEHD', '输出帧率 23.98 fps'])
})

test('季末只接紧邻正季并过滤重复、跨服和不同季，单集季也能续播', async () => {
  const { markSeasonTail, continueSeason } = harness({ episodes: [
    { itemId: 'B', episodeNumber: 2, seasonNumber: 2 },
    { itemId: 'A', episodeNumber: 1, seasonNumber: 2 },
    { itemId: 'A', episodeNumber: 1, seasonNumber: 2 },
    { itemId: 'other', episodeNumber: 3, seasonNumber: 2, server: 'other' },
    { itemId: 'wrong', episodeNumber: 4, seasonNumber: 3 },
  ] })
  const queue = [{ itemId: 'previous', server: 'local' }]
  const future = [{ itemId: 'three', seasonNumber: 3 }, { itemId: 'two', seasonNumber: 2 }]
  markSeasonTail(queue, 'series', 1, future)
  const rows = await continueSeason(queue)
  assert.deepEqual(Array.from(rows, row => row.itemId), ['A', 'B'])
  assert.equal(rows[1].remainingSeasons[0].itemId, 'three')
  const gap = [{ itemId: 'previous' }]
  markSeasonTail(gap, 'series', 1, future.slice(0, 1))
  assert.equal(gap[0].remainingSeasons, undefined)
  markSeasonTail(gap, 'series', 0, future)
  assert.equal(gap[0].remainingSeasons, undefined)
})

/** 生成与后端本地转换协议对应、没有探测轨道的 HLS 候选。 */
function localProfile(prefix, profile) {
  return { id: prefix.repeat(32) + '_' + profile, container: 'hls' }
}

test('本地 HLS 无轨道时按转换档位重新选源，排除貌似同名的其它容器或非法版本', () => {
  const { editionSignature, recommendedEdition } = harness()
  const candidates = ['aac', '720', 'remux', 'auto'].map(mode => localProfile('b', mode))
  for (const mode of ['remux', 'aac', '720', 'auto']) {
    const profile = editionSignature({ ...localProfile('a', mode), streams: [] })
    assert.equal(profile, 'hls|' + mode)
    assert.equal(candidates[recommendedEdition(candidates, profile, false)].id, localProfile('b', mode).id)
  }
  for (const invalid of [{ ...localProfile('a', 'aac'), container: 'mp4' }, localProfile('G', 'aac'),
    localProfile('A', 'aac'), localProfile('a', 'burn0123456789ab'), localProfile('b', '1080'), { id: 'a_aac', container: 'hls' }]) {
    assert.equal(editionSignature(invalid), '')
  }
})

test('跨季接播使用目标集 720p 源，暂缺时恢复原画，下次手选 AAC 立即覆盖旧档位', async () => {
  const rows = [1, 2, 3].map(n => ({ itemId: 'e' + n, episodeNumber: n, seasonNumber: 2, server: 'local' }))
  const { markSeasonTail, continueSeason, editionSignature, Player, repo } = harness({ episodes: rows })
  const first = [{ itemId: 'last', server: 'local' }]
  markSeasonTail(first, 'series', 1, [{ itemId: 's2', seasonNumber: 2 }])
  const queue = first.concat(await continueSeason(first))
  const calls = []
  repo.fetchMediaServerDetail = async id => ({
    mediaSources: id === 'e1' ? [edition('original', 1080, 'h264', 'SDR')] :
      [localProfile(id === 'e2' ? 'b' : 'c', 'remux'), localProfile(id === 'e2' ? 'b' : 'c', 'aac'),
        localProfile(id === 'e2' ? 'b' : 'c', '720')],
  })
  repo.fetchVideoStreamInfo = async (itemId, server, mediaSourceId) => {
    calls.push([itemId, mediaSourceId])
    return { itemId, server, mediaSourceId, title: itemId, artworkUrl: '', contentUrl: 'https://media.invalid/play' }
  }
  const host = Object.assign(new Player(), {
    videoLoadGeneration: 1, episodeEpoch: 0, videoQueue: queue,
    activeVideoReq: { editionProfile: editionSignature(localProfile('a', '720')) },
    invalidateQuality() {}, dispatchVideoSync() {}, resetControlsAutoHideTimer() {}, showTransientHud() {},
    /** 保留实际切集、选源和跨季逻辑，跳过设备解码。 */
    async initVideoPlayer(request) { this.activeVideoReq = request; this.videoLoadGeneration++ },
  })
  await host.playVideoEpisodeAtIndex(1)
  await host.playVideoEpisodeAtIndex(2)
  await host.changeEdition(localProfile('b', 'aac'))
  await host.playVideoEpisodeAtIndex(3)
  assert.deepEqual(calls, [['e1', 'original'], ['e2', localProfile('b', '720').id],
    ['e2', localProfile('b', 'aac').id], ['e3', localProfile('c', 'aac').id]])
})

test('本地库预览点仅参与拖动，中央按钮可直接切换上下集，真实章节仍优先', () => {
  const { Player } = harness()
  const clicks = []
  const chapters = [{ startMs: 0, title: '预览 0 分钟' }, { startMs: 60000, title: '预览 1 分钟' }]
  const host = Object.assign(new Player(), {
    videoQueue: [{}, {}, {}], videoQueueIdx: 1, positionMs: 35000, durationMs: 90000, previewPositionMs: 61000,
    activeVideoReq: { serverType: 'local', chapters },
    playNextVideoEpisode: () => clicks.push('next'), playPreviousVideoEpisode: () => clicks.push('previous'),
    jumpToChapter: chapter => clicks.push(chapter.title),
  })
  assert.equal(host.previewChapter(), chapters[1])
  assert.equal(host.videoChapters().length, 0)
  host.handleVideoPrevChapterOrEpisode()
  host.handleVideoNextChapterOrEpisode()
  host.activeVideoReq.server = 'MoviePilot Local'
  host.activeVideoReq.serverType = ''
  assert.equal(host.videoChapters().length, 0)
  host.activeVideoReq.serverType = 'other'
  assert.equal(host.videoChapters().length, 2)
  host.activeVideoReq.serverType = 'local'
  chapters[0].previewOnly = false
  chapters[1].previewOnly = true
  chapters[1].title = '采样图'
  assert.deepEqual(host.videoChapters(), [chapters[0]])
  assert.equal(host.previewChapter(), chapters[1])
  delete chapters[0].previewOnly
  delete chapters[1].previewOnly
  chapters[1].title = '预览 3 分钟'
  assert.deepEqual(host.videoChapters(), [chapters[1]])
  chapters[1].title = '下一幕'
  host.handleVideoNextChapterOrEpisode()
  assert.deepEqual(clicks, ['previous', 'next', '下一幕'])
})

test('换集时自有库已清零的进度优先于旧队列，其他服务器仍可用队列兜底', async () => {
  const { Player, repo } = harness()
  const starts = []
  repo.fetchMediaServerDetail = async () => null
  repo.fetchVideoStreamInfo = async (itemId, server) => ({
    itemId, server, title: itemId, artworkUrl: '', contentUrl: 'https://media.invalid/play',
    serverType: server, resumePositionMs: 0,
  })
  const host = Object.assign(new Player(), {
    videoLoadGeneration: 1, episodeEpoch: 0, activeVideoReq: {},
    videoQueue: ['local', 'other'].map(server => ({ itemId: 'target', server, resumePositionMs: 64000 })),
    invalidateQuality() {}, dispatchVideoSync() {},
    initVideoPlayer: async request => starts.push(request.resumePositionMs),
  })
  await host.playVideoEpisodeAtIndex(0)
  await host.playVideoEpisodeAtIndex(1)
  assert.deepEqual(starts, [0, 64000])
})

/** 使用生产 ArkTS 控制器并替换宿主时钟和会话网络，不依赖设备登录。 */
function leaseFixture(exchange, duration = 15000) {
  const source = fs.readFileSync(path.join(mediaPath, 'LocalPlaybackControl.ets'), 'utf8')
  const code = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 },
  }).outputText
  const exports = {}
  const replies = []
  const clock = { now: 0 }
  const bridge = { playbackNow: () => clock.now, MoviePilotRepository: { shared: () => ({ playbackExchange: exchange }) } }
  vm.runInNewContext(code, { exports, require: () => bridge, setTimeout, clearTimeout })
  const control = new exports.LocalPlaybackControl()
  const grant = { deadline: duration, session: 'video', reason: '截止', owner: 1, state: 'ready' }
  assert.equal(control.start(grant, () => 100, message => replies.push(message)), true)
  return { control, replies, clock }
}

test('电视和手机的播放器在已缓冲时仍按截止停播，迟到回执不能复活', async () => {
  let finish
  const { control, replies, clock } = leaseFixture((_, action) => action === '' ?
    new Promise(resolve => { finish = resolve }) : Promise.resolve(null))
  clock.now = 15000
  assert.equal(control.valid(), false)
  finish({ state: 'stopped', reason: '旧指令' })
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(replies, ['截止'])
})

test('远程停播不等续期，暂停期间同样清除播放器', async () => {
  const { control, replies } = leaseFixture(async (_, action) =>
    action === 'pause' ? { state: 'paused' } : { state: 'stopped', reason: '撤销' })
  control.pause()
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(replies, ['撤销'])
})
