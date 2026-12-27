/** 校验鸿蒙端文本字号严格遵循 shared/design-tokens/typography.json 统一字号阶梯，防止碎片半字号回归。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const harmonyRoot = path.join(root, 'harmony')
const typographySpec = JSON.parse(
  fs.readFileSync(path.join(root, 'shared/design-tokens/typography.json'), 'utf8'),
)

const ALLOWED_TEXT_SIZES = new Set(
  Object.values(typographySpec.scale).flatMap(entry => [
    entry.size,
    ...(entry.compactSize ? [entry.compactSize] : []),
  ]),
)

const SKIP_FILES = new Set(['PlaybackInfoView.ets'])

/** 递归枚举鸿蒙手机端 ArkTS 源码（跳过构建目录、依赖目录与 TV 端）。 */
function listHarmonyPhoneFiles(dir) {
  const results = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (['build', 'oh_modules', '.hvigor', 'ohosTest', 'test', 'tv_entry'].includes(entry.name)) {
      continue
    }
    const fullPath = path.join(dir, entry.name)
    if (entry.isDirectory()) {
      results.push(...listHarmonyPhoneFiles(fullPath))
    } else if (entry.isFile() && entry.name.endsWith('.ets') && !SKIP_FILES.has(entry.name)) {
      results.push(fullPath)
    }
  }
  return results.sort()
}

test('typography SSOT keeps compact control hierarchy across Android and HarmonyOS', () => {
  const { controls, scale } = typographySpec
  assert.ok(controls.badge.fontSize < controls.filterChip.fontSize)
  assert.ok(controls.filterChip.fontSize < controls.pillTab.fontSize)
  assert.ok(controls.filterChip.fontSize < controls.searchBar.actionFontSize)
  assert.ok(controls.searchBar.actionFontSize < controls.searchBar.inputFontSize)
  assert.ok(controls.filterChip.minHeight <= 34)
  assert.ok(controls.filterChip.minHeight < controls.pillTab.minHeight)
  assert.equal(scale.subpageTitle.size, 20)
  assert.equal(scale.pageTitle.size, 26)
})

test('all HarmonyOS phone text font sizes adhere to the unified integer scale', () => {
  const violations = []
  for (const file of listHarmonyPhoneFiles(harmonyRoot)) {
    const rel = path.relative(root, file)
    const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/)
    let inSymbol = false
    let inMicroRatings = false
    for (let i = 0; i < lines.length; i += 1) {
      const line = lines[i]
      if (line.includes('struct HarmonyMultiRatingsRow')) {
        inMicroRatings = true
      } else if (inMicroRatings && line.startsWith('export ')) {
        inMicroRatings = false
      }
      if (/\b(SymbolGlyph|SymbolSpan)\s*\(/.test(line)) {
        inSymbol = true
      } else if (/\b(Text|Button|TextInput|TextArea|Span|Row|Column|Stack|Flex|List|Grid)\s*\(/.test(line)) {
        inSymbol = false
      }
      if (inMicroRatings || (inSymbol && !/\b(Text|Button|TextInput|TextArea|Span)\s*\(/.test(line))) {
        continue
      }
      for (const match of line.matchAll(/\.fontSize\(\s*([0-9]+(?:\.[0-9]+)?)\s*\)/g)) {
        const size = Number(match[1])
        if (!ALLOWED_TEXT_SIZES.has(size)) {
          violations.push(`${rel}:${i + 1} .fontSize(${match[1]}) 不在统一字号阶梯 ${[...ALLOWED_TEXT_SIZES].sort((a, b) => a - b).join('/')}`)
        }
      }
    }
  }
  assert.deepEqual(violations, [])
})
