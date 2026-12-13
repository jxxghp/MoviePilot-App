/** 编译执行鸿蒙订阅卡片海报主色提取与横版画窗规格，验证与 Web / iOS / Android 一致。 */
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

const source = fs.readFileSync(
  path.join(root, 'harmony/features/subscribe/src/main/ets/SubscribePosterTone.ets'),
  'utf8',
)
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

const modExports = {}
vm.runInNewContext(compiled.outputText, { exports: modExports })
const { SubscribeCardBackdropSpec } = modExports

test('extractPosterToneFromPixels matches Web/Android/iOS for pure blue in RGBA and BGRA', () => {
  const rgba = new Uint8Array([0, 0, 255, 255, 0, 0, 255, 255])
  const bgra = new Uint8Array([255, 0, 0, 255, 255, 0, 0, 255])
  const toneRgba = SubscribeCardBackdropSpec.extractPosterToneFromPixels(rgba, 2, 1, 3, 8)
  const toneBgra = SubscribeCardBackdropSpec.extractPosterToneFromPixels(bgra, 2, 1, 4, 8)
  assert.deepEqual({ ...toneRgba }, { hue: 240, saturation: 55 })
  assert.deepEqual({ ...toneBgra }, { hue: 240, saturation: 55 })
  assert.equal(SubscribeCardBackdropSpec.toneToHex(toneRgba, false), '#12123f')
})

test('extractPosterToneFromPixels ignores transparent pixels and returns null when empty', () => {
  const empty = new Uint8Array([255, 0, 0, 0, 0, 255, 0, 100])
  assert.equal(SubscribeCardBackdropSpec.extractPosterToneFromPixels(empty, 2, 1, 3, 8), null)
  const pausedHex = SubscribeCardBackdropSpec.toneToHex({ hue: 240, saturation: 55 }, true)
  assert.notEqual(pausedHex, '#12123f')
})

test('usesPosterFallbackAsBackdrop flags missing or duplicate backdrop only', () => {
  assert.equal(
    SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(
      'https://image.test/backdrop.jpg',
      'https://image.test/poster.jpg',
    ),
    false,
  )
  assert.equal(
    SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop('', 'https://image.test/poster.jpg'),
    true,
  )
  assert.equal(
    SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(' null ', 'https://image.test/poster.jpg'),
    true,
  )
  assert.equal(
    SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(
      'https://image.test/poster.jpg',
      ' https://image.test/poster.jpg ',
    ),
    true,
  )
})

test('row shade stops are monotonic and retain right-edge readability scrim', () => {
  const stops = SubscribeCardBackdropSpec.ROW_WINDOW_SHADE_STOPS
  assert.ok(stops.length >= 6)
  for (let i = 1; i < stops.length; i += 1) {
    assert.ok(stops[i - 1].alpha >= stops[i].alpha)
    assert.ok(stops[i - 1].position <= stops[i].position)
  }
  assert.equal(stops[stops.length - 1].position, 1)
  assert.ok(stops[stops.length - 1].alpha >= 0.2)
  assert.equal(SubscribeCardBackdropSpec.hexWithAlpha('#12123f', 0.5), '#8012123f')
})
