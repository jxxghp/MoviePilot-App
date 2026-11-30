/** 编译执行实际鸿蒙插件图标提色与 OKLCH 归一化实现，验证与 Web 端行为一致。 */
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
  path.join(root, 'harmony/commons/design_system/src/main/ets/components/PluginCardAccent.ets'),
  'utf8',
)
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

const modExports = {}
vm.runInNewContext(compiled.outputText, { exports: modExports })
const { PluginCardAccentColor } = modExports

test('selectVibrantSwatch skips near-white, near-black, and neutral gray', () => {
  const palette = [
    PluginCardAccentColor.makeRgb(252, 252, 252),
    PluginCardAccentColor.makeRgb(12, 12, 14),
    PluginCardAccentColor.makeRgb(132, 135, 138),
    PluginCardAccentColor.makeRgb(40, 169, 225),
  ]
  const selected = PluginCardAccentColor.selectVibrantSwatch(palette)
  assert.deepEqual({ ...selected }, { r: 40, g: 169, b: 225, hex: '#28a9e1' })
})

test('normalize clamps extreme lightness and preserves neutrality', () => {
  const darkBlue = PluginCardAccentColor.normalize(PluginCardAccentColor.makeRgb(12, 24, 96))
  assert.ok(darkBlue.b > darkBlue.r && darkBlue.b > 120)

  const brightYellow = PluginCardAccentColor.normalize(PluginCardAccentColor.makeRgb(255, 255, 80))
  assert.ok(brightYellow.g < 220)

  const gray = PluginCardAccentColor.normalize(PluginCardAccentColor.makeRgb(250, 250, 250))
  assert.ok(Math.abs(gray.r - gray.g) <= 1 && Math.abs(gray.g - gray.b) <= 1)
  assert.ok(gray.r >= 160 && gray.r <= 190)
})

test('extractDominantAccentFromPixels supports RGBA_8888 and BGRA_8888 and ignores white background', () => {
  const width = 8
  const height = 8
  const rgba = new Uint8Array(width * height * 4)
  const bgra = new Uint8Array(width * height * 4)

  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const idx = (y * width + x) * 4
      let r = 250
      let g = 250
      let b = 250
      let a = 255
      if (y === 0) {
        r = 0; g = 255; b = 0; a = 0
      } else if (x >= 2 && x <= 5 && y >= 3 && y <= 5) {
        r = 229; g = 57; b = 53; a = 255
      }
      rgba[idx] = r; rgba[idx + 1] = g; rgba[idx + 2] = b; rgba[idx + 3] = a
      bgra[idx] = b; bgra[idx + 1] = g; bgra[idx + 2] = r; bgra[idx + 3] = a
    }
  }

  const fromRgba = PluginCardAccentColor.extractDominantAccentFromPixels(rgba, width, height, 3, width * 4)
  const fromBgra = PluginCardAccentColor.extractDominantAccentFromPixels(bgra, width, height, 4, width * 4)
  assert.ok(fromRgba && fromBgra)
  assert.equal(fromRgba.hex, fromBgra.hex)
  assert.ok(fromRgba.r > fromRgba.g + 50 && fromRgba.r > fromRgba.b + 50)
})

test('hexWithAlpha formats ArkUI #AARRGGBB colors', () => {
  assert.equal(PluginCardAccentColor.hexWithAlpha('#28a9e1', 0.5), '#8028a9e1')
  assert.equal(PluginCardAccentColor.hexWithAlpha('#28a9e1', 0), '#0028a9e1')
  assert.equal(PluginCardAccentColor.hexWithAlpha('invalid', 0.5), '#00000000')
})
