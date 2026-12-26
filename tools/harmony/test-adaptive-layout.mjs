/** 编译执行鸿蒙多形态自适应断点、折叠屏姿态与折痕避让计算逻辑。 */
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

const tokensSource = fs.readFileSync(
  path.join(root, 'harmony/commons/design_system/src/main/ets/tokens/GeneratedTokens.ets'),
  'utf8',
)
const adaptiveSource = fs.readFileSync(
  path.join(root, 'harmony/commons/design_system/src/main/ets/components/AdaptiveBreakpoints.ets'),
  'utf8',
)

const compiledTokens = ts.transpileModule(tokensSource, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiledTokens.diagnostics?.length ?? 0, 0)

const compiledAdaptive = ts.transpileModule(adaptiveSource, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiledAdaptive.diagnostics?.length ?? 0, 0)

const tokensExports = {}
vm.runInNewContext(compiledTokens.outputText, { exports: tokensExports })

const adaptiveExports = {}
const fakeDisplay = { getFoldStatus: () => 0 }
vm.runInNewContext(compiledAdaptive.outputText, {
  exports: adaptiveExports,
  SheetSize: { MEDIUM: 'MEDIUM', LARGE: 'LARGE' },
  SheetType: { BOTTOM: 'BOTTOM', CENTER: 'CENTER' },
  require: (spec) => {
    if (spec === '@kit.ArkUI') {
      return { display: fakeDisplay }
    }
    if (spec === '../tokens/GeneratedTokens') {
      return tokensExports
    }
    throw new Error(`Unexpected import: ${spec}`)
  },
})

const { HarmonyAdaptiveLayout } = adaptiveExports

test('breakpoints and side nav rail adapt cleanly across phone, foldable, triplefold, and tablet', () => {
  // Mate 90 Pro phone (1280x2832 @ 560dpi -> ~366x809vp)
  assert.equal(HarmonyAdaptiveLayout.resolveBreakpoint(366), 'sm')
  assert.equal(HarmonyAdaptiveLayout.shouldUseSideNavRail(366, 809, 'full_screen'), false)
  assert.equal(HarmonyAdaptiveLayout.sideRailWidthVp(366, 0, 809), 0)

  // Pura X outer compact square (980x980 @ 480dpi -> ~327x327vp)
  assert.equal(HarmonyAdaptiveLayout.isCompactSquare(327, 327), true)
  assert.equal(HarmonyAdaptiveLayout.shouldUseSideNavRail(327, 327, 'full_screen'), false)

  // Mate X unfolded inner near-square (~740x800vp)
  assert.equal(HarmonyAdaptiveLayout.resolveBreakpoint(740), 'md')
  assert.equal(HarmonyAdaptiveLayout.isFoldInnerSquare(740, 800), true)
  assert.equal(HarmonyAdaptiveLayout.shouldUseSideNavRail(740, 800, 'full_screen'), true)
  assert.equal(HarmonyAdaptiveLayout.contentWidthVp(740, 0, 0, true), 656)

  // Mate XT triple-screen open (3184x2232 @ 460dpi -> ~1107x776vp)
  assert.equal(HarmonyAdaptiveLayout.resolveBreakpoint(1107), 'lg')
  assert.equal(HarmonyAdaptiveLayout.shouldUseSideNavRail(1107, 776, 'full_screen'), true)
  assert.equal(HarmonyAdaptiveLayout.isWideTwoPane(HarmonyAdaptiveLayout.contentWidthVp(1107, 0, 0, true), 776), true)

  // MatePad Pro 13 (2880x1920 @ 320dpi -> 1440x960vp)
  assert.equal(HarmonyAdaptiveLayout.resolveBreakpoint(1440), 'lg')
  assert.equal(HarmonyAdaptiveLayout.isWideMusicStage(1440, 960), true)
  assert.equal(HarmonyAdaptiveLayout.discoverCategoriesTemplate(HarmonyAdaptiveLayout.contentWidthVp(1440, 0, 0, true)), '1fr 1fr 1fr 1fr 1fr 1fr')

  // Split-screen narrow window collapses back to bottom nav rail
  assert.equal(HarmonyAdaptiveLayout.shouldUseSideNavRail(480, 960, 'split_screen'), false)
  assert.equal(HarmonyAdaptiveLayout.sheetPreferType(480), 'BOTTOM')
  assert.equal(HarmonyAdaptiveLayout.sheetPreferType(740), 'CENTER')
})

test('fold status, display mode, window status, and dual-axis triplefold states normalize accurately', () => {
  assert.equal(HarmonyAdaptiveLayout.resolveFoldStatusName(1), 'expanded')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldStatusName(2), 'folded')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldStatusName(3), 'half_folded')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldStatusName(11), 'expanded_second_expanded')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldStatusName(21), 'expanded_second_half_folded')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldStatusName(22), 'folded_second_half_folded')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldStatusName(23), 'half_folded_second_half_folded')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldStatusName(12), 'folded_second_expanded')
  assert.equal(HarmonyAdaptiveLayout.isFoldExpandedStatus('expanded_second_expanded'), true)
  assert.equal(HarmonyAdaptiveLayout.isFoldExpandedStatus('folded'), false)
  assert.equal(HarmonyAdaptiveLayout.isFoldHalfFoldedStatus('half_folded'), true)
  assert.equal(HarmonyAdaptiveLayout.isFoldHalfFoldedStatus('expanded_second_half_folded'), true)
  assert.equal(HarmonyAdaptiveLayout.isFoldHalfFoldedStatus('expanded'), false)

  assert.equal(HarmonyAdaptiveLayout.resolveFoldDisplayModeName(1), 'full')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldDisplayModeName(2), 'main')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldDisplayModeName(3), 'sub')
  assert.equal(HarmonyAdaptiveLayout.resolveFoldDisplayModeName(4), 'coordination')

  assert.equal(HarmonyAdaptiveLayout.resolveWindowStatusName(1), 'full_screen')
  assert.equal(HarmonyAdaptiveLayout.resolveWindowStatusName(4), 'floating')
  assert.equal(HarmonyAdaptiveLayout.resolveWindowStatusName(5), 'split_screen')
})

test('crease parsing converts px to vp with window offset and activates hover split only on horizontal half-fold', () => {
  const pxToVp = (px) => px / 3
  const horiz = HarmonyAdaptiveLayout.parseCreaseRect(
    [{ left: 0, top: 1110, width: 2400, height: 90 }],
    pxToVp,
    800,
    780,
  )
  assert.deepEqual({ ...horiz }, {
    orientation: 'horizontal',
    topVp: 370,
    bottomVp: 400,
    leftVp: 0,
    rightVp: 800,
  })
  assert.equal(HarmonyAdaptiveLayout.shouldUseHoverSplit('half_folded', horiz.orientation, horiz.topVp, horiz.bottomVp, 780), true)
  assert.equal(HarmonyAdaptiveLayout.shouldUseHoverSplit('expanded', horiz.orientation, horiz.topVp, horiz.bottomVp, 780), false)

  const vert = HarmonyAdaptiveLayout.parseCreaseRect(
    [{ left: 1110, top: 0, width: 90, height: 2400 }],
    pxToVp,
    780,
    800,
  )
  assert.equal(vert.orientation, 'vertical')
  assert.equal(HarmonyAdaptiveLayout.shouldUseHoverSplit('half_folded', vert.orientation, vert.topVp, vert.bottomVp, 800), false)

  // Window outside crease area (e.g. left split-screen pane) yields no crease
  const outsideLeft = HarmonyAdaptiveLayout.parseCreaseRect(
    [{ left: 1110, top: 0, width: 90, height: 2400 }],
    pxToVp,
    340,
    800,
    0,
    0,
  )
  assert.equal(outsideLeft.orientation, 'none')

  // Right split-screen pane with clamping unsigned pxToVp (matching EntryAbility.pxToVp) must NOT report false crease
  const unsignedPxToVp = (px) => (px <= 0 ? 0 : Math.round(px / 3))
  const outsideRight = HarmonyAdaptiveLayout.parseCreaseRect(
    [{ left: 1034, top: 0, width: 172, height: 2440 }],
    unsignedPxToVp,
    360,
    813,
    1260,
    0,
  )
  assert.equal(outsideRight.orientation, 'none')

  // Window partially overlapping crease from the right computes exact window-relative right bound
  const partialRight = HarmonyAdaptiveLayout.parseCreaseRect(
    [{ left: 1034, top: 0, width: 172, height: 2440 }],
    unsignedPxToVp,
    380,
    813,
    1120,
    0,
  )
  assert.equal(partialRight.orientation, 'vertical')
  assert.equal(partialRight.leftVp, 0)
  assert.ok(partialRight.rightVp > 0 && partialRight.rightVp <= 32)
})

test('effectiveContentWidth accounts for side nav rail and safe insets', () => {
  assert.equal(HarmonyAdaptiveLayout.effectiveContentWidth(366, 809, 0, 0), 366)
  assert.equal(HarmonyAdaptiveLayout.effectiveContentWidth(717, 781, 0, 0), 633)
  assert.equal(HarmonyAdaptiveLayout.effectiveContentWidth(1440, 960, 0, 0), 1356)
})

test('adaptive hero heights stay balanced on compact square, foldable inner, and tablet landscape', () => {
  assert.ok(HarmonyAdaptiveLayout.discoverHeroHeightVp(327, 327) <= 248)
  assert.ok(HarmonyAdaptiveLayout.discoverHeroHeightVp(740, 800) >= 340 && HarmonyAdaptiveLayout.discoverHeroHeightVp(740, 800) <= 400)
  assert.ok(HarmonyAdaptiveLayout.discoverHeroHeightVp(1440, 960) >= 400 && HarmonyAdaptiveLayout.discoverHeroHeightVp(1440, 960) <= 472)
  assert.ok(HarmonyAdaptiveLayout.detailHeroHeightVp(327, 327) <= 220)
  assert.ok(HarmonyAdaptiveLayout.detailHeroHeightVp(1440, 960) >= 360 && HarmonyAdaptiveLayout.detailHeroHeightVp(1440, 960) <= 430)
})
