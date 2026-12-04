/** 校验鸿蒙端所有界面图标满足华为自检最小尺寸要求（推荐 >= 12vp，底线 >= 8vp），防止回归。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const harmonyRoot = path.join(root, 'harmony')

/** 递归枚举鸿蒙源码目录下全部 ArkTS 文件。 */
function listArkTsFiles(dir) {
  const results = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.name === 'build' || entry.name === 'oh_modules' || entry.name === '.hvigor') {
      continue
    }
    const fullPath = path.join(dir, entry.name)
    if (entry.isDirectory()) {
      results.push(...listArkTsFiles(fullPath))
    } else if (entry.isFile() && entry.name.endsWith('.ets')) {
      results.push(fullPath)
    }
  }
  return results.sort()
}

/** 抽取从当前组件行开始的连续属性链（最多向下查看 6 行）。 */
function extractChain(lines, startIndex) {
  const baseIndent = lines[startIndex].length - lines[startIndex].trimStart().length
  const chain = [lines[startIndex]]
  for (let i = startIndex + 1; i < Math.min(lines.length, startIndex + 7); i += 1) {
    const raw = lines[i]
    const trimmed = raw.trim()
    if (!trimmed) {
      break
    }
    const indent = raw.length - raw.trimStart().length
    if (trimmed.startsWith('.') && indent >= baseIndent) {
      chain.push(raw)
    } else if (indent > baseIndent && !/^(Text|Row|Column|Stack|Image|SymbolGlyph|SymbolSpan|Button|ForEach|if\b|\})/.test(trimmed)) {
      chain.push(raw)
    } else {
      break
    }
  }
  return chain.join('\n')
}

const etsFiles = listArkTsFiles(harmonyRoot)

test('all SymbolGlyph/SymbolSpan icons meet >= 12vp recommended minimum size', () => {
  const violations = []
  for (const file of etsFiles) {
    const rel = path.relative(root, file)
    const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/)
    for (let i = 0; i < lines.length; i += 1) {
      if (!/\b(SymbolGlyph|SymbolSpan)\s*\(/.test(lines[i])) {
        continue
      }
      const chain = extractChain(lines, i)
      const fsMatch = chain.match(/\.fontSize\(\s*([^)]+)\)/)
      if (!fsMatch) {
        continue
      }
      const rawExpr = fsMatch[1].trim()
      const literal = rawExpr.match(/^([0-9]+(?:\.[0-9]+)?)$/)
      if (literal) {
        if (Number(literal[1]) < 12) {
          violations.push(`${rel}:${i + 1} fontSize(${rawExpr}) < 12vp`)
        }
        continue
      }
      if (rawExpr.includes('Math.max(')) {
        const floorMatch = rawExpr.match(/Math\.max\(\s*([0-9]+(?:\.[0-9]+)?)\s*,/)
        if (!floorMatch || Number(floorMatch[1]) < 12) {
          violations.push(`${rel}:${i + 1} dynamic fontSize(${rawExpr}) floor < 12vp`)
        }
        continue
      }
      const ternaryMatch = rawExpr.match(/\?\s*([0-9]+(?:\.[0-9]+)?)\s*:\s*([0-9]+(?:\.[0-9]+)?)/)
      if (ternaryMatch) {
        if (Math.min(Number(ternaryMatch[1]), Number(ternaryMatch[2])) < 12) {
          violations.push(`${rel}:${i + 1} ternary fontSize(${rawExpr}) < 12vp`)
        }
      }
    }
  }
  assert.deepEqual(violations, [])
})

test('harmony UI avoids half-width chevron_left/chevron_right glyphs in favor of square chevron_backward/chevron_forward', () => {
  const violations = []
  for (const file of etsFiles) {
    const rel = path.relative(root, file)
    const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/)
    for (let i = 0; i < lines.length; i += 1) {
      if (/sys\.symbol\.chevron_(left|right)\b/.test(lines[i])) {
        violations.push(`${rel}:${i + 1}: ${lines[i].trim()}`)
      }
    }
  }
  assert.deepEqual(violations, [])
})

test('Image, HarmonyEntityLogo, LoadingProgress, and Circle icons respect minimum dimensions', () => {
  const violations = []
  for (const file of etsFiles) {
    const rel = path.relative(root, file)
    const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/)
    for (let i = 0; i < lines.length; i += 1) {
      const line = lines[i]
      if (/\b(Image|LoadingProgress)\s*\(/.test(line)) {
        const chain = extractChain(lines, i)
        for (const match of chain.matchAll(/\.(width|height)\(\s*([0-9]+(?:\.[0-9]+)?)\s*\)/g)) {
          if (Number(match[2]) < 12) {
            violations.push(`${rel}:${i + 1} .${match[1]}(${match[2]}) < 12vp`)
          }
        }
      }
      if (/\bHarmonyEntityLogo(?:Pill)?\s*\(/.test(line)) {
        const block = lines.slice(i, Math.min(lines.length, i + 7)).join(' ')
        for (const match of block.matchAll(/\blogoSize\s*:\s*([0-9]+(?:\.[0-9]+)?)/g)) {
          if (Number(match[1]) < 12) {
            violations.push(`${rel}:${i + 1} logoSize:${match[1]} < 12vp`)
          }
        }
      }
      if (/\bCircle\s*\(/.test(line)) {
        const chain = extractChain(lines, i)
        for (const match of chain.matchAll(/\.(width|height)\(\s*([0-9]+(?:\.[0-9]+)?)\s*\)/g)) {
          if (Number(match[2]) < 8) {
            violations.push(`${rel}:${i + 1} Circle.${match[1]}(${match[2]}) < 8vp`)
          }
        }
      }
    }
  }
  assert.deepEqual(violations, [])
})
