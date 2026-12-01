/** 编译执行实际鸿蒙头图上滑缩放与卡片缩放退场纯计算逻辑，校验与 iOS / Android 曲线一致。 */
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

const source = fs.readFileSync(
  path.join(root, 'harmony/commons/design_system/src/main/ets/components/MediaDetailMotion.ets'),
  'utf8',
)
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

const modExports = {}
vm.runInNewContext(compiled.outputText, { exports: modExports })
const { HarmonyHeroMotion } = modExports

test('scrollUpScale returns 1.0 at rest, pull-down, or reduceMotion', () => {
  assert.equal(HarmonyHeroMotion.scrollUpScale(0, 420), 1)
  assert.equal(HarmonyHeroMotion.scrollUpScale(-60, 420), 1)
  assert.equal(HarmonyHeroMotion.scrollUpScale(180, 420, true), 1)
  assert.equal(HarmonyHeroMotion.scrollUpScale(Number.NaN, 420), 1)
})

test('scrollUpScale eases monotonically up to 1.09', () => {
  const s1 = HarmonyHeroMotion.scrollUpScale(40, 400)
  const s2 = HarmonyHeroMotion.scrollUpScale(140, 400)
  const s3 = HarmonyHeroMotion.scrollUpScale(300, 400)
  const s4 = HarmonyHeroMotion.scrollUpScale(900, 400)

  assert.ok(s1 > 1.0 && s1 < s2)
  assert.ok(s2 < s3)
  assert.ok(Math.abs(s3 - 1.09) < 1e-6)
  assert.ok(Math.abs(s4 - 1.09) < 1e-6)
})

test('shouldDismissVerticalSwipe recognizes fast downward flick and deep pull', () => {
  assert.equal(HarmonyHeroMotion.shouldDismissVerticalSwipe(6, 700, 880), true)
  assert.equal(HarmonyHeroMotion.shouldDismissVerticalSwipe(22, 420, 880), true)
  assert.equal(HarmonyHeroMotion.shouldDismissVerticalSwipe(145, 0, 880), true)
  assert.equal(HarmonyHeroMotion.shouldDismissVerticalSwipe(30, 80, 880), false)
  assert.equal(HarmonyHeroMotion.shouldDismissVerticalSwipe(12, 300, 880), false)
})

test('computeZoomTransform maps source card at progress=0 and fullscreen at progress=1', () => {
  const src = { x: 20, y: 120, width: 120, height: 180, cornerRadius: 14 }
  const start = HarmonyHeroMotion.computeZoomTransform(0, 0, 0, 400, 800, 0, 0, src)
  assert.ok(Math.abs(start.scaleX - 0.3) < 1e-5)
  assert.ok(Math.abs(start.scaleY - 0.225) < 1e-5)
  assert.ok(Math.abs(start.translateX - (80 - 200)) < 1e-5)
  assert.ok(Math.abs(start.translateY - (210 - 400)) < 1e-5)
  assert.equal(start.borderRadius, 14)

  const end = HarmonyHeroMotion.computeZoomTransform(1, 0, 0, 400, 800, 0, 0, src)
  assert.equal(end.scaleX, 1)
  assert.equal(end.scaleY, 1)
  assert.equal(end.translateX, 0)
  assert.equal(end.translateY, 0)
  assert.equal(end.borderRadius, 0)
  assert.equal(end.contentAlpha, 1)
})
