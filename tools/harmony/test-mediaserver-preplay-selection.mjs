/** 验收鸿蒙媒体服务器播前多版本缓存、切版本重算音轨字幕、分集隔离与页面接线。 */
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

function loadPrePlayModule() {
  const exportsObj = {}
  const sandbox = {
    exports: exportsObj,
    module: { exports: exportsObj },
    require: (id) => {
      if (id === '@moviepilot/media_player') {
        return {
          isChineseLanguageTrack: (lang, label) => {
            const merged = `${lang || ''} ${label || ''}`.toLowerCase()
            return merged.includes('chi') || merged.includes('zh') || merged.includes('中')
          },
        }
      }
      return {}
    },
    Map,
    Set,
    Number,
    String,
    Boolean,
    Array,
    Object,
    parseInt,
  }
  vm.runInNewContext(
    compile('harmony/features/media/src/main/ets/MediaServerPrePlayState.ets'),
    sandbox
  )
  return exportsObj
}

const { HarmonyMediaServerPrePlayState } = loadPrePlayModule()

const ep1Source = {
  id: 'src-ep1',
  name: '防风少年 S01E01 1080p',
  container: 'mkv',
  sizeBytes: 310000000,
  bitrate: 0,
  durationMs: 1440000,
  streams: [],
  audioTracks: [
    { index: 1, ordinal: 0, type: 'audio', label: '日语', language: 'jpn', codec: 'opus', isDefault: true, isForced: false, isExternal: false, subtitleId: '' },
  ],
  subtitleTracks: [],
}

const ep13Main = {
  id: 'src-ep13-main',
  name: '防风少年 S01E13 1080p.BDRIP',
  container: 'mkv',
  sizeBytes: 344680628,
  bitrate: 0,
  durationMs: 1440000,
  streams: [],
  audioTracks: [
    { index: 1, ordinal: 0, type: 'audio', label: '日语主线', language: 'jpn', codec: 'opus', isDefault: true, isForced: false, isExternal: false, subtitleId: '' },
  ],
  subtitleTracks: [
    { index: 2, ordinal: 0, type: 'subtitle', label: '简中主线', language: 'chi', codec: 'ass', isDefault: true, isForced: false, isExternal: false, subtitleId: '' },
  ],
}

const ep13Nc = {
  id: 'src-ep13-nc',
  name: 'NC.ver',
  container: 'mkv',
  sizeBytes: 339294420,
  bitrate: 0,
  durationMs: 1440000,
  streams: [],
  audioTracks: [
    { index: 1, ordinal: 0, type: 'audio', label: '英语', language: 'eng', codec: 'flac', isDefault: false, isForced: false, isExternal: false, subtitleId: '' },
    { index: 2, ordinal: 1, type: 'audio', label: '日语 NC', language: 'jpn', codec: 'opus', isDefault: true, isForced: false, isExternal: false, subtitleId: '' },
  ],
  subtitleTracks: [
    { index: 3, ordinal: 0, type: 'subtitle', label: 'English', language: 'eng', codec: 'srt', isDefault: true, isForced: false, isExternal: false, subtitleId: '' },
    { index: 4, ordinal: 1, type: 'subtitle', label: '简体中文 NC', language: 'chi', codec: 'srt', isDefault: false, isForced: false, isExternal: true, subtitleId: 'sub-nc-zh' },
  ],
}

test('按分集隔离 media_source_id，切换版本重算默认音轨与中文字幕并在刷新后保留已选版本', () => {
  const state = new HarmonyMediaServerPrePlayState()
  state.applyDetail('series-1', [], true)
  state.applyEpisodeSources('ep-1', [ep1Source], true, true)

  assert.equal(state.activeOwnerItemId(), 'ep-1')
  assert.equal(state.resolvePlayback('ep-1', true)?.mediaSourceId, 'src-ep1')
  // 未加载的 ep-13 不能借用 ep-1 的 mediaSourceId
  assert.equal(state.resolvePlayback('ep-13', true), null)

  // 加载 ep-13 多版本
  state.applyEpisodeSources('ep-13', [ep13Main, ep13Nc], true, true)
  assert.equal(state.shouldPromptVersionPicker('ep-13', false), true)
  assert.equal(state.shouldPromptVersionPicker('ep-13', true), false)

  // 选择 NC.ver 后重算默认音轨与外挂中文字幕
  const picked = state.selectSource('src-ep13-nc', true, 'ep-13')
  assert.equal(picked?.mediaSourceId, 'src-ep13-nc')
  assert.equal(picked?.audioOrdinal, 1)
  assert.equal(picked?.subKey, 'sub_1')
  assert.equal(state.shouldPromptVersionPicker('ep-13', false), false)

  const resolved = state.resolvePlayback('ep-13', true)
  assert.equal(resolved?.mediaSourceId, 'src-ep13-nc')
  assert.equal(resolved?.preferredAudioIndex, 1)
  assert.equal(resolved?.preferredAudioLang, 'jpn')
  assert.equal(resolved?.selectedSubIdHint, 'sub-nc-zh')
  assert.equal(resolved?.disableSubtitles, false)

  // 刷新同集媒体源列表时保留用户已选的 NC.ver
  state.applyEpisodeSources('ep-13', [ep13Main, ep13Nc], true, true)
  assert.equal(state.activeSource()?.id, 'src-ep13-nc')

  // 若服务端移除 NC.ver，回落到现存首个版本
  state.applyEpisodeSources('ep-13', [ep13Main], true, true)
  assert.equal(state.activeSource()?.id, 'src-ep13-main')
})

test('鸿蒙详情页已移除 overrideItemId 置空逻辑并接入播前版本半模态与状态机', () => {
  const detailPage = fs.readFileSync(
    path.join(root, 'harmony/features/media/src/main/ets/MediaServerDetailPage.ets'),
    'utf8'
  )
  assert.doesNotMatch(detailPage, /\(!overrideItemId && src\)\s*\?\s*src\.id\s*:\s*''/)
  assert.match(detailPage, /prePlayState\.resolvePlayback\(playId/)
  assert.match(detailPage, /handleEpisodeCardTap\(ep\)/)
  assert.match(detailPage, /bindSheet\(\$\$this\.showVersionPickerSheet/)
})

test('播前手选优先于云端默认，切换版本后不继承旧字幕索引或手选标记', () => {
  const state = new HarmonyMediaServerPrePlayState()
  state.applyDetail('movie', [ep13Main, ep13Nc], true, 1)
  assert.equal(state.resolvePlayback('movie', true).mediaSourceId, ep13Nc.id)
  assert.equal(state.resolvePlayback('movie', true).manualAudio, false)
  state.selectAudio(0, true, 'movie')
  state.selectSubKey('sub_0', true, 'movie')
  const selected = state.resolvePlayback('movie', true)
  assert.equal(selected.preferredEmbeddedSubIndex, 3)
  assert.equal(selected.manualAudio, true)
  assert.equal(selected.manualSubtitle, true)
  state.selectSource(ep13Main.id, true, 'movie')
  const switched = state.resolvePlayback('movie', true)
  assert.equal(switched.preferredEmbeddedSubIndex, 2)
  assert.equal(switched.manualAudio, false)
  assert.equal(switched.manualSubtitle, false)
})
