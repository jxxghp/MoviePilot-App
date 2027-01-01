import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../..');
const require = createRequire(import.meta.url);
const compilerPath = [
  process.env.DEVECO_SDK_HOME,
  process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk',
  '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk',
].filter(Boolean).flatMap(sdk => [
  path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')));
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器');
const ts = require(compilerPath);
const dynamicLightPath = path.join(
  repoRoot,
  'harmony/commons/design_system/src/main/ets/components/HarmonyDynamicLight.ets'
);

function loadPureDynamicLightFunctions() {
  const source = fs.readFileSync(dynamicLightPath, 'utf8');
  const start = source.indexOf('export type HarmonyLightTier');
  const end = source.indexOf('function toArkImmersiveStyle');
  assert.ok(start >= 0 && end > start, 'pure immersive light helper block not found');
  const snippet = source.slice(start, end);
  const transpiled = ts.transpileModule(snippet, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
    },
  }).outputText;
  const mod = { exports: {} };
  vm.runInNewContext(transpiled, { exports: mod.exports, module: mod });
  return mod.exports;
}

function alphaByte(hexArgb) {
  assert.match(hexArgb, /^#[0-9A-Fa-f]{8}$/);
  return parseInt(hexArgb.slice(1, 3), 16);
}

test('resolveHarmonyLightTier respects API version, support flag, DISABLE state, and HDS fallback', () => {
  const { resolveHarmonyLightTier } = loadPureDynamicLightFunctions();

  assert.equal(resolveHarmonyLightTier(26, true, false, true), 'harmonyos7_immersive');
  assert.equal(resolveHarmonyLightTier(27, true, false, false), 'harmonyos7_immersive');
  // App-level DISABLE must not claim immersive material is active
  assert.equal(resolveHarmonyLightTier(26, true, true, true), 'harmonyos6_hds_light');
  assert.equal(resolveHarmonyLightTier(26, true, true, false), 'legacy_fallback');
  // Device without immersive material falls back cleanly
  assert.equal(resolveHarmonyLightTier(26, false, false, true), 'harmonyos6_hds_light');
  assert.equal(resolveHarmonyLightTier(20, true, false, true), 'harmonyos6_hds_light');
  assert.equal(resolveHarmonyLightTier(20, false, false, false), 'legacy_fallback');
  assert.equal(resolveHarmonyLightTier(12, true, false, true), 'legacy_fallback');
});

test('resolveImmersiveSpec stratifies thicknesses and keeps translucent refraction tint', () => {
  const { resolveImmersiveSpec } = loadPureDynamicLightFunctions();

  const pillDark = resolveImmersiveSpec('pill', true, true);
  assert.equal(pillDark.styleName, 'ultra_thin');
  assert.equal(pillDark.applyShadow, true);
  assert.equal(pillDark.interactive, true);
  assert.ok(alphaByte(pillDark.materialColor) <= 0x50, `pill tint too opaque: ${pillDark.materialColor}`);

  const barDark = resolveImmersiveSpec('bar', true, true);
  assert.equal(barDark.styleName, 'thin');
  assert.equal(barDark.applyShadow, true);
  assert.ok(alphaByte(barDark.materialColor) <= 0x50, `bar tint too opaque: ${barDark.materialColor}`);

  const overlayLight = resolveImmersiveSpec('overlay', false, false);
  assert.equal(overlayLight.styleName, 'thick');
  assert.equal(overlayLight.applyShadow, true);
  assert.ok(alphaByte(overlayLight.materialColor) <= 0x70, `overlay tint too opaque: ${overlayLight.materialColor}`);

  const cardDark = resolveImmersiveSpec('card', true, false);
  assert.equal(cardDark.styleName, 'regular');
  assert.equal(cardDark.applyShadow, false);
  assert.ok(alphaByte(cardDark.materialColor) <= 0x78, `card tint too opaque: ${cardDark.materialColor}`);
});

test('resolveKeyboardAppearanceCode maps API 15+ dark/light immersive keyboards and disables cleanly', () => {
  const { resolveKeyboardAppearanceCode } = loadPureDynamicLightFunctions();

  assert.equal(resolveKeyboardAppearanceCode(26, true, true), 3);  // DARK_IMMERSIVE
  assert.equal(resolveKeyboardAppearanceCode(26, false, true), 2); // LIGHT_IMMERSIVE
  assert.equal(resolveKeyboardAppearanceCode(15, true, true), 3);
  assert.equal(resolveKeyboardAppearanceCode(14, true, true), 0);  // NONE_IMMERSIVE
  assert.equal(resolveKeyboardAppearanceCode(26, true, false), 0); // disabled by user
});

test('HarmonyOS codebase enforces clean ImmersiveMaterial pipeline across modules and bindSheets', () => {
  const dlSource = fs.readFileSync(dynamicLightPath, 'utf8');
  assert.match(dlSource, /uiMaterial\.getMaterialInfo\(\)/);
  assert.match(dlSource, /uiMaterial\.Material\.empty/);
  assert.match(dlSource, /RenderStrategy\.OFFSCREEN/);

  // Ensure custom container modifier uses hardware optical backgroundEffect + pointLight
  // instead of out-of-scope CommonMethod.systemMaterial (which ACE rejects on generic Stack/Column)
  const applyFn = dlSource.slice(dlSource.indexOf('applyNormalAttribute('), dlSource.indexOf('applyPressedAttribute('));
  assert.equal(applyFn.includes('instance.systemMaterial('), false, 'Generic HarmonySurfaceModifier must not call out-of-scope instance.systemMaterial');
  assert.match(applyFn, /applyOpticalSurface\(instance\)/);
  assert.match(applyFn, /pointLight\(/);
  assert.match(dlSource, /instance\.backgroundEffect\(/);

  // Verify entry and tv_entry module.json5 both declare UIMaterial enable metadata
  for (const modRel of ['harmony/entry/src/main/module.json5', 'harmony/tv_entry/src/main/module.json5']) {
    const json = JSON.parse(fs.readFileSync(path.join(repoRoot, modRel), 'utf8'));
    const metas = json.module?.metadata ?? [];
    assert.ok(
      metas.some((m) => m.name === 'ohos.arkui.UIMaterial.state' && m.value === 'enable'),
      `${modRel} must enable ohos.arkui.UIMaterial.state`
    );
  }

  // Verify every .bindSheet(...) call across harmony/ uses HarmonyDynamicLight.sheetOptions(...)
  const harmonyDir = path.join(repoRoot, 'harmony');
  const walk = (dir) => {
    const out = [];
    for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
      if (ent.name === 'build' || ent.name === 'oh_modules' || ent.name === '.hvigor') { continue; }
      const full = path.join(dir, ent.name);
      if (ent.isDirectory()) { out.push(...walk(full)); }
      else if (ent.name.endsWith('.ets')) { out.push(full); }
    }
    return out;
  };
  let bindSheetCount = 0;
  for (const file of walk(harmonyDir)) {
    const text = fs.readFileSync(file, 'utf8');
    const matches = [...text.matchAll(/\.bindSheet\([^\n]+/g)];
    for (const m of matches) {
      bindSheetCount += 1;
      assert.ok(
        m[0].includes('HarmonyDynamicLight.sheetOptions('),
        `Unadapted bindSheet in ${path.relative(repoRoot, file)}: ${m[0]}`
      );
    }
  }
  assert.ok(bindSheetCount >= 80, `Expected >= 80 adapted bindSheet calls, found ${bindSheetCount}`);

  // SettingsPages exposes immersive light toggle and has no deprecated global AlertDialog.show
  const settingsSrc = fs.readFileSync(
    path.join(repoRoot, 'harmony/features/settings/src/main/ets/SettingsPages.ets'),
    'utf8'
  );
  assert.match(settingsSrc, /沉浸动态光感/);
  assert.equal(/AlertDialog\.show\(/.test(settingsSrc), false, 'SettingsPages should use UIContext.showAlertDialog');
});
