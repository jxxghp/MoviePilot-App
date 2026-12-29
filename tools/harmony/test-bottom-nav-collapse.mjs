import assert from 'node:assert/strict';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const require = createRequire(import.meta.url);
const sdk =
  process.env.DEVECO_SDK_HOME ||
  process.env.HOS_SDK_HOME ||
  '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk';
const ts = require(
  path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')
);

function loadScrollTrackerExports() {
  const source = fs.readFileSync(
    path.join(root, 'harmony/commons/design_system/src/main/ets/components/CinematicSurfaces.ets'),
    'utf8'
  );
  const start = source.indexOf('export interface HarmonyBottomNavScrollEvent');
  const end = source.indexOf('/**\n * 鸿蒙底部 4+1 分离式圆角悬浮动态光感导航栏');
  assert.ok(start >= 0 && end > start, '应能定位 HarmonyBottomNavScrollTracker 与 Bridge 源码段');
  const snippet = source.slice(start, end);
  const compiled = ts.transpileModule(snippet, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2020,
    },
    reportDiagnostics: true,
  });
  assert.equal(compiled.diagnostics?.length ?? 0, 0);
  const mod = { exports: {} };
  vm.runInNewContext(compiled.outputText, { exports: mod.exports, module: mod, Date, Math });
  return mod.exports;
}

test('HarmonyBottomNavScrollTracker 遵循慢折叠、快展开、惯性放行、边界必展开与手动展开冷却', () => {
  const { HarmonyBottomNavScrollTracker } = loadScrollTrackerExports();
  const tracker = new HarmonyBottomNavScrollTracker(56, 12, 350);

  // 低于慢折叠阈值保持展开
  assert.equal(tracker.onScrollDelta(30, true, false, 120, 1000), false);
  // 惯性下滑不触发折叠并重置拖动累积
  assert.equal(tracker.onScrollDelta(80, false, true, 200, 1010), false);
  // 主动拖动未满阈值仍展开，累计超过 56vp 后折叠
  assert.equal(tracker.onScrollDelta(30, true, false, 230, 1020), false);
  assert.equal(tracker.onScrollDelta(30, true, false, 260, 1030), true);

  // 向上惯性小幅回滚立刻展开
  assert.equal(tracker.onScrollDelta(-6, false, true, 254, 1040), true);
  assert.equal(tracker.onScrollDelta(-7, false, true, 247, 1050), false);

  // 再次折叠后到达底部边界必展开
  assert.equal(tracker.onScrollDelta(60, true, false, 307, 1100), true);
  assert.equal(tracker.onReachBoundary('end'), false);

  // 再次折叠后回到顶部附近必展开
  assert.equal(tracker.onScrollDelta(60, true, false, 367, 1200), true);
  assert.equal(tracker.onScrollDelta(4, true, false, 12, 1210), false);

  // 手动点击展开带冷却期，冷却内主动下滑不立即吸回
  tracker.reset(true, 2000);
  assert.equal(tracker.onScrollDelta(80, true, false, 300, 2100), false);
  assert.equal(tracker.onScrollDelta(60, true, false, 360, 2400), true);
});

test('Harmony Index 仅沉浸/详情/画布/对话页隐藏底栏，主页面永不折叠且仅二级页受开关控制', () => {
  const indexSrc = fs.readFileSync(
    path.join(root, 'harmony/entry/src/main/ets/pages/Index.ets'),
    'utf8'
  );
  assert.match(indexSrc, /shouldHideBottomNavForRoute\(route: string\): boolean/);
  assert.match(
    indexSrc,
    /route === 'detail'.*route === 'season_detail'.*route === 'mediaserver_detail'/s
  );
  assert.match(indexSrc, /route === 'person'.*route === 'agent'/s);
  assert.match(
    indexSrc,
    /canCollapseBottomNav\(\): boolean \{\s*return this\.shouldShowBottomNav\(\) && this\.routeStack\.length > 0 && this\.collapseBottomNavOnSubpageScroll;/s
  );
  assert.match(indexSrc, /private handleMainTabScrollOffset\(_offsetY: number\): void/);
});
