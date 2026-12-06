/** 验收鸿蒙默认订阅规则「订阅时弹出更多规则编辑框（show_edit_dialog）」策略、Repository 接口与页面接线。 */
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

function loadRepoModule() {
  const exportsObj = {}
  const storage = new Map()
  const sandbox = {
    exports: exportsObj,
    module: { exports: exportsObj },
    require: (id) => {
      if (id === './SubscribeAirSchedule') {
        return { SubscribeAirScheduleCache: class {}, SubscribeAirSchedule: {} }
      }
      return new Proxy({}, { get: () => () => ({}) })
    },
    AppStorage: {
      setOrCreate: (k, v) => storage.set(k, v),
      get: (k) => storage.get(k),
    },
    console,
    Date,
    JSON,
    Math,
    Number,
    String,
    Boolean,
    Array,
    Object,
    RegExp,
    Promise,
    Set,
    Map,
    Error,
    encodeURIComponent,
    decodeURIComponent,
  }
  vm.runInNewContext(
    compile('harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'),
    sandbox
  )
  return exportsObj
}

const repoMod = loadRepoModule()

test('三类媒体映射到对应的公开默认订阅设置键', () => {
  assert.equal(repoMod.defaultSubscribeConfigKey('电影'), 'DefaultMovieSubscribeConfig')
  assert.equal(repoMod.defaultSubscribeConfigKey('movie'), 'DefaultMovieSubscribeConfig')
  assert.equal(repoMod.defaultSubscribeConfigKey('电视剧'), 'DefaultTvSubscribeConfig')
  assert.equal(repoMod.defaultSubscribeConfigKey('tv'), 'DefaultTvSubscribeConfig')
  assert.equal(repoMod.defaultSubscribeConfigKey('音乐'), 'DefaultMusicSubscribeConfig')
  assert.equal(repoMod.defaultSubscribeConfigKey('album'), 'DefaultMusicSubscribeConfig')
  assert.equal(repoMod.defaultSubscribeConfigKey('other'), '')
})

test('兼容布尔、数字 1、字符串真值以及标准/直出 JSON 包装，拒绝关闭与失败响应', () => {
  for (const payload of [
    { success: true, data: { value: { show_edit_dialog: true } } },
    { success: true, data: { value: { show_edit_dialog: 1 } } },
    { success: true, data: { value: { show_edit_dialog: '1' } } },
    { success: true, data: { value: { show_edit_dialog: 'true' } } },
    { value: { show_edit_dialog: true } },
    { show_edit_dialog: true },
  ]) {
    assert.equal(repoMod.shouldShowEditDialogFromSettingPayload(payload), true)
  }

  for (const payload of [
    { success: true, data: { value: { show_edit_dialog: false } } },
    { success: true, data: { value: { show_edit_dialog: 0 } } },
    { success: true, data: { value: { show_edit_dialog: 2 } } },
    { success: true, data: { value: { show_edit_dialog: 'false' } } },
    { success: true, data: { value: {} } },
    { success: false, data: { value: { show_edit_dialog: true } } },
    null,
    undefined,
    [],
  ]) {
    assert.equal(repoMod.shouldShowEditDialogFromSettingPayload(payload), false)
  }
})

test('鸿蒙详情页、分季页、音乐弹窗、海报快捷订阅与系统设置均已接入 show_edit_dialog 与默认规则编辑器', () => {
  const mediaDetail = fs.readFileSync(path.join(root, 'harmony/features/media/src/main/ets/MediaDetailPage.ets'), 'utf8')
  const musicSheets = fs.readFileSync(path.join(root, 'harmony/features/discover/src/main/ets/MusicSheets.ets'), 'utf8')
  const discoverPages = fs.readFileSync(path.join(root, 'harmony/features/discover/src/main/ets/DiscoverPages.ets'), 'utf8')
  const settingsPages = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/SettingsPages.ets'), 'utf8')
  const editorSheet = fs.readFileSync(path.join(root, 'harmony/features/subscribe/src/main/ets/HarmonySubscribeEditorSheet.ets'), 'utf8')

  assert.match(mediaDetail, /shouldShowEditDialogOnSubscribe\(mtype\)/)
  assert.match(mediaDetail, /shouldShowEditDialogOnSubscribe\('电视剧'\)/)
  assert.match(musicSheets, /shouldShowEditDialogOnSubscribe\('音乐'\)/)
  assert.match(discoverPages, /shouldShowEditDialogOnSubscribe\(this\.item\.type\)/)
  assert.match(settingsPages, /openDefaultSubscribeRuleEditor\('电影'\)/)
  assert.match(settingsPages, /openDefaultSubscribeRuleEditor\('电视剧'\)/)
  assert.match(settingsPages, /openDefaultSubscribeRuleEditor\('音乐'\)/)
  assert.match(editorSheet, /订阅时弹出更多规则编辑框/)
})
