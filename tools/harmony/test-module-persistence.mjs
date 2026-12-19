/** 编译执行真实鸿蒙 AppearanceStore、NativeHuksStore 与 EntryAbility 源码，验证发现/我的模块编排跨重启持久化全链路。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'
import { createAuthJournalFileIo } from './fixtures/auth-journal-file-io.mjs'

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

function transpileEts(relPath) {
  const source = fs.readFileSync(path.join(root, relPath), 'utf8')
  const compiled = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0, `${relPath} 编译存在诊断错误`)
  return compiled.outputText
}

const appearanceCode = transpileEts('harmony/commons/design_system/src/main/ets/store/AppearanceStore.ets')
const huksStoreCode = transpileEts('harmony/commons/core_rust_bridge/src/main/ets/security/NativeHuksStore.ets')
const entryAbilityCode = transpileEts('harmony/entry/src/main/ets/entryability/EntryAbility.ets')

const ColorMode = {
  COLOR_MODE_NOT_SET: -1,
  COLOR_MODE_DARK: 0,
  COLOR_MODE_LIGHT: 1,
}

/** 创建可跨“冷重启”共享磁盘存储的鸿蒙运行时沙箱。 */
function createSessionSandbox(diskBackingMap, { putDelayHook } = {}) {
  const { fileIo } = createAuthJournalFileIo()
  const storage = new Map()
  const AppStorage = {
    has: key => storage.has(key),
    get: key => storage.get(key),
    setOrCreate: (key, value) => { storage.set(key, value) },
  }

  const appearanceExports = {}
  vm.runInNewContext(appearanceCode, {
    exports: appearanceExports,
    require(specifier) {
      if (specifier.includes('GeneratedTokens')) {
        return {
          GeneratedDesignTokens: {
            DEFAULT_BACKGROUND_PRESET: 'graphite',
            BACKGROUND_PRESETS: [
              { id: 'graphite', darkStops: ['#000', '#111', '#222', '#333'], lightStops: ['#fff', '#eee', '#ddd', '#ccc'] },
            ],
          },
        }
      }
      throw new Error(`unexpected require in AppearanceStore: ${specifier}`)
    },
    AppStorage,
  })
  const {
    HarmonyAppearanceStore,
    DEFAULT_DISCOVER_MODULES,
    DEFAULT_DASHBOARD_MODULES,
  } = appearanceExports

  const stagedWrites = new Map(diskBackingMap)
  const prefEvents = []
  const fakePref = {
    async put(key, value) {
      prefEvents.push({ op: 'put_start', key, value })
      if (putDelayHook) {
        await putDelayHook(key, value)
      }
      stagedWrites.set(key, value)
      prefEvents.push({ op: 'put_end', key, value })
    },
    async flush() {
      prefEvents.push({ op: 'flush_start' })
      diskBackingMap.clear()
      for (const [k, v] of stagedWrites.entries()) {
        diskBackingMap.set(k, v)
      }
      prefEvents.push({ op: 'flush_end' })
    },
    async get(key, fallback) {
      return diskBackingMap.has(key) ? diskBackingMap.get(key) : fallback
    },
    async delete(key) {
      stagedWrites.delete(key)
    },
  }

  const huksExports = {}
  vm.runInNewContext(huksStoreCode, {
    exports: huksExports,
    require(specifier) {
      if (specifier === '@kit.UniversalKeystoreKit') {
        return {
          huks: {
            HuksKeyPurpose: { HUKS_KEY_PURPOSE_ENCRYPT: 1, HUKS_KEY_PURPOSE_DECRYPT: 2 },
            HuksTag: {
              HUKS_TAG_ALGORITHM: 1, HUKS_TAG_KEY_SIZE: 2, HUKS_TAG_PURPOSE: 3,
              HUKS_TAG_BLOCK_MODE: 4, HUKS_TAG_PADDING: 5, HUKS_TAG_NONCE: 6,
              HUKS_TAG_ASSOCIATED_DATA: 7, HUKS_TAG_AE_TAG: 8,
            },
            HuksKeyAlg: { HUKS_ALG_AES: 1 },
            HuksKeySize: { HUKS_AES_KEY_SIZE_256: 256 },
            HuksCipherMode: { HUKS_MODE_GCM: 32 },
            HuksKeyPadding: { HUKS_PADDING_NONE: 0 },
            hasKeyItem: async () => false,
            generateKeyItem: async () => {},
          },
        }
      }
      if (specifier === '@kit.CryptoArchitectureKit') {
        return { cryptoFramework: { createRandom: () => ({ generateRandomSync: n => ({ data: new Uint8Array(n) }) }) } }
      }
      if (specifier === '@kit.ArkData') {
        return { preferences: { getPreferences: async () => fakePref } }
      }
      if (specifier === '@kit.AbilityKit' || specifier === '@kit.BasicServicesKit') { return {} }
      if (specifier === '@kit.CoreFileKit') { return { fileIo } }
      if (specifier === '@kit.ArkTS') {
        return {
          util: {
            TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s) } },
            TextDecoder: { create: () => ({ decodeToString: b => new TextDecoder().decode(b) }) },
          },
        }
      }
      throw new Error(`unexpected require in NativeHuksStore: ${specifier}`)
    },
    Uint8Array,
  })
  const { NativeHuksStore } = huksExports

  class FakeUIAbility {
    constructor() {
      this.context = {
        filesDir: '/synthetic-private-files',
        config: { colorMode: ColorMode.COLOR_MODE_DARK },
        getApplicationContext: () => ({
          setColorMode() {},
          on: () => 1,
          off: () => Promise.resolve(),
        }),
      }
    }
  }

  const entryExports = {}
  vm.runInNewContext(entryAbilityCode, {
    exports: entryExports,
    canIUse: () => false,
    require(specifier) {
      if (specifier === '@kit.PushKit') return {}
      if (specifier === '@kit.AbilityKit') {
        return {
          UIAbility: FakeUIAbility,
          ConfigurationConstant: { ColorMode },
          AbilityConstant: { MemoryLevel: {} },
        }
      }
      if (specifier === '@kit.ArkUI') {
        return {
          display: { getDefaultDisplaySync: () => ({ densityPixels: 3 }) },
          window: { AvoidAreaType: { TYPE_SYSTEM: 0, TYPE_CUTOUT: 1, TYPE_NAVIGATION_INDICATOR: 5 } },
          KeyboardAvoidMode: { RESIZE: 1 },
        }
      }
      if (specifier === '@moviepilot/design_system') {
        return {
          HarmonyAdaptiveLayout: { resolveBreakpoint: () => 'sm' },
          HarmonyAppearanceStore,
          harmonySystemLanguages: language => [language ?? 'zh-CN'],
          PlaybackPreferencesStore: { ensureAppStorageDefaults() {}, init: () => Promise.resolve() },
        }
      }
      if (specifier === '@moviepilot/core_rust_bridge') {
        return {
          RustCoreBridge: { parseDeepLinkJson: () => '', detectPlayableMediaKind: () => '' },
          HarmonyBusinessNotifications: { intentFromWant: () => null },
          NativeHuksStore,
          CloudflareAccessOAuthManager: { shared: () => ({ handleCallbackUrl() {} }) },
          PasskeyAuthManager: { shared: () => ({ notifyAppForegrounded() {}, handleCallbackUrl() {} }) },
        }
      }
      if (specifier.includes('HarmonyWidgetSyncService')) {
        return { HarmonyWidgetSyncService: { shared: () => ({ syncAll: () => Promise.resolve(), applyNowPlayingCommand: () => Promise.resolve() }) } }
      }
      throw new Error(`unexpected require in EntryAbility: ${specifier}`)
    },
    AppStorage,
  })
  const EntryAbility = entryExports.default
  const ability = new EntryAbility()

  return {
    AppStorage,
    HarmonyAppearanceStore,
    DEFAULT_DISCOVER_MODULES,
    DEFAULT_DASHBOARD_MODULES,
    NativeHuksStore,
    EntryAbility,
    ability,
    prefEvents,
  }
}

test('自定义发现模块（关闭继续观看与我的媒体库、调整顺序及插件榜单）在应用重启后完整保留', async () => {
  const disk = new Map()

  // 首次启动
  const firstRun = createSessionSandbox(disk)
  firstRun.ability.onCreate({}, {})
  await firstRun.EntryAbility.storeInitPromise

  const extraSources = [
    { name: '插件精选榜', apiPath: '/api/v1/plugin/pick', type: '电影' },
  ]
  const initialModules = firstRun.HarmonyAppearanceStore.mergeDiscoverModules(
    firstRun.AppStorage.get(firstRun.HarmonyAppearanceStore.KEY_DISCOVER_MODULES),
    extraSources,
  )
  // 关闭「继续观看」「我的媒体库」与插件推荐榜，并把「最新入库」挪到第一位
  const customized = initialModules.map(m => ({
    ...m,
    enabled: (m.id === 'continue' || m.id === 'libraries' || m.id === 'plugin_recommend:/api/v1/plugin/pick')
      ? false
      : m.enabled,
  }))
  const latestIdx = customized.findIndex(m => m.id === 'latest')
  const [latestMod] = customized.splice(latestIdx, 1)
  customized.unshift(latestMod)

  const snapshot = firstRun.HarmonyAppearanceStore.saveDiscoverModules(customized)
  await firstRun.NativeHuksStore.shared().saveAppearanceJson(snapshot)

  // 模拟进程彻底退出后的冷重启（全新 AppStorage + EntryAbility，仅保留磁盘 Preferences）
  const coldRestart = createSessionSandbox(disk)
  coldRestart.ability.onCreate({}, {})
  await coldRestart.EntryAbility.storeInitPromise

  const restoredRaw = coldRestart.AppStorage.get(coldRestart.HarmonyAppearanceStore.KEY_DISCOVER_MODULES)
  const parsedOnAppear = coldRestart.HarmonyAppearanceStore.pinHeroModuleFirst(
    coldRestart.HarmonyAppearanceStore.parseModules(
      restoredRaw,
      coldRestart.DEFAULT_DISCOVER_MODULES,
    )
  )
  const mergedAfterLoad = coldRestart.HarmonyAppearanceStore.mergeDiscoverModules(restoredRaw, extraSources)

  for (const list of [parsedOnAppear, mergedAfterLoad]) {
    assert.equal(list[0].id, 'hero', '「顶部推荐」固定在首位')
    assert.equal(list[1].id, 'latest', '自定义首位顺序在重启后应紧随「顶部推荐」保持')
    assert.equal(list.find(m => m.id === 'continue')?.enabled, false, '已关闭的「继续观看」重启后不得恢复默认开启')
    assert.equal(list.find(m => m.id === 'libraries')?.enabled, false, '已关闭的「我的媒体库」重启后不得恢复默认开启')
    assert.equal(list.find(m => m.id === 'plugin_recommend:/api/v1/plugin/pick')?.enabled, false, '插件推荐榜显隐状态应保留')
  }
})

test('自定义「我的」仪表盘模块在应用重启后完整保留且不破坏发现模块配置', async () => {
  const disk = new Map()

  const firstRun = createSessionSandbox(disk)
  firstRun.ability.onCreate({}, {})
  await firstRun.EntryAbility.storeInitPromise

  // 先保存发现模块，再保存我的模块
  const discoverCustom = firstRun.DEFAULT_DISCOVER_MODULES.map(m => ({
    ...m,
    enabled: m.id === 'continue' ? false : m.enabled,
  }))
  await firstRun.NativeHuksStore.shared().saveAppearanceJson(
    firstRun.HarmonyAppearanceStore.saveDiscoverModules(discoverCustom),
  )

  const dashboardCustom = firstRun.DEFAULT_DASHBOARD_MODULES.map(m => ({
    ...m,
    enabled: m.id === 'memory' || m.id === 'schedules' ? false : m.enabled,
  })).reverse()
  await firstRun.NativeHuksStore.shared().saveAppearanceJson(
    firstRun.HarmonyAppearanceStore.saveDashboardModules(dashboardCustom),
  )

  const coldRestart = createSessionSandbox(disk)
  coldRestart.ability.onCreate({}, {})
  await coldRestart.EntryAbility.storeInitPromise

  const restoredDiscover = coldRestart.HarmonyAppearanceStore.parseModules(
    coldRestart.AppStorage.get(coldRestart.HarmonyAppearanceStore.KEY_DISCOVER_MODULES),
    coldRestart.DEFAULT_DISCOVER_MODULES,
  )
  const restoredDashboard = coldRestart.HarmonyAppearanceStore.parseModules(
    coldRestart.AppStorage.get(coldRestart.HarmonyAppearanceStore.KEY_DASHBOARD_MODULES),
    coldRestart.DEFAULT_DASHBOARD_MODULES,
  )

  assert.equal(restoredDiscover.find(m => m.id === 'continue')?.enabled, false)
  assert.equal(restoredDashboard[0].id, firstRun.DEFAULT_DASHBOARD_MODULES.at(-1).id)
  assert.equal(restoredDashboard.find(m => m.id === 'memory')?.enabled, false)
  assert.equal(restoredDashboard.find(m => m.id === 'schedules')?.enabled, false)
})

test('连续快速切换多个模块开关时，saveAppearanceJson 严格串行落盘且最后状态不被旧写入覆盖', async () => {
  const disk = new Map()
  let callIndex = 0
  let releaseFirstPut = null
  const firstPutStarted = new Promise(resolve => {
    releaseFirstPut = resolve
  })
  let resumeFirstPut = null
  const firstPutGate = new Promise(resolve => {
    resumeFirstPut = resolve
  })

  const sandbox = createSessionSandbox(disk, {
    async putDelayHook(_key, _value) {
      callIndex += 1
      if (callIndex === 1) {
        releaseFirstPut()
        await firstPutGate
      }
    },
  })
  sandbox.ability.onCreate({}, {})
  await sandbox.EntryAbility.storeInitPromise

  const modsAfterFirstToggle = sandbox.DEFAULT_DISCOVER_MODULES.map(m => ({
    ...m,
    enabled: m.id === 'continue' ? false : m.enabled,
  }))
  const modsAfterSecondToggle = modsAfterFirstToggle.map(m => ({
    ...m,
    enabled: m.id === 'libraries' ? false : m.enabled,
  }))

  const snap1 = sandbox.HarmonyAppearanceStore.saveDiscoverModules(modsAfterFirstToggle)
  const snap2 = sandbox.HarmonyAppearanceStore.saveDiscoverModules(modsAfterSecondToggle)

  const p1 = sandbox.NativeHuksStore.shared().saveAppearanceJson(snap1)
  await firstPutStarted
  const p2 = sandbox.NativeHuksStore.shared().saveAppearanceJson(snap2)

  // 在第一次 put 未完成前，第二次 put 不应并发抢跑
  assert.equal(
    sandbox.prefEvents.filter(e => e.op === 'put_start').length,
    1,
    '第二次落盘必须等待第一次 put+flush 完成后再开始',
  )

  resumeFirstPut()
  await Promise.all([p1, p2])

  assert.equal(
    disk.get('mp_appearance_snapshot_v2'),
    snap2,
    '磁盘最终快照必须是第二次切换后的最新状态',
  )
})

test('源码接线约束：DiscoverPages 与 DashboardPages 均持久化模块快照并监听外部水合', () => {
  const discoverSrc = fs.readFileSync(
    path.join(root, 'harmony/features/discover/src/main/ets/DiscoverPages.ets'),
    'utf8',
  )
  const dashboardSrc = fs.readFileSync(
    path.join(root, 'harmony/features/dashboard/src/main/ets/DashboardPages.ets'),
    'utf8',
  )

  assert.match(discoverSrc, /@StorageLink\(HarmonyAppearanceStore\.KEY_DISCOVER_MODULES\)\s+@Watch\('onModulesRawChanged'\)/)
  assert.match(discoverSrc, /HarmonyAppearanceStore\.saveDiscoverModules\(this\.modules\)/)
  assert.match(discoverSrc, /NativeHuksStore\.shared\(\)\.saveAppearanceJson\(snapshot\)/)
  assert.match(discoverSrc, /onCancel:\s*\(\)\s*=>\s*\{\s*this\.flushModulesToDisk\(\);/)

  assert.match(dashboardSrc, /@StorageProp\(HarmonyAppearanceStore\.KEY_DASHBOARD_SCOPES\)\s+@Watch\('onModulesRawChanged'\)/)
  assert.match(dashboardSrc, /HarmonyAppearanceStore\.saveDashboardModules\(this\.modules, scope\)/)
  assert.match(dashboardSrc, /NativeHuksStore\.shared\(\)\.saveAppearanceJson\(snapshot\)/)
})

test('仪表盘模块偏好按实例和账号隔离，保留旧内置设置和暂时缺席插件的插槽', () => {
  const { HarmonyAppearanceStore } = createSessionSandbox(new Map())
  const legacy = JSON.stringify([{ id: 'medals', title: '社区勋章', enabled: false }])
  const libraryCard = { id: 'plugin_dashboard:["Library",""]', title: '旧名称', enabled: true }
  const secondCard = { id: 'plugin_dashboard:["Library","extra"]', title: '另一张卡片', enabled: true }
  const scope = 'nas-a-account-10'
  const initial = HarmonyAppearanceStore.dashboardModules(scope, '{}', legacy, [libraryCard])
  assert.equal(initial[0].enabled, false)
  const snapshot = JSON.parse(HarmonyAppearanceStore.saveDashboardModules([
    { ...libraryCard, enabled: false }, ...initial.filter(item => item.id !== libraryCard.id),
  ], scope))
  const saved = snapshot.dashboardModuleScopes
  assert.equal(saved.includes('旧名称'), false)
  const missing = HarmonyAppearanceStore.dashboardModules(scope, saved, legacy, [secondCard])
  assert.equal(missing[0].id, libraryCard.id)
  assert.equal(missing[0].enabled, false)
  assert.equal(missing[0].title, '')
  const returned = HarmonyAppearanceStore.dashboardModules(scope, saved, legacy,
    [{ ...libraryCard, title: '恢复后的名称' }, secondCard])
  assert.equal(returned[0].title, '恢复后的名称')
  assert.equal(returned[0].enabled, false)
  for (const other of ['nas-a-account-20', 'nas-b-account-10']) {
    const isolated = HarmonyAppearanceStore.dashboardModules(other, saved, legacy, [libraryCard])
    assert.equal(isolated.find(item => item.id === libraryCard.id).enabled, true)
    assert.equal(isolated[0].id, 'medals')
  }
})

/** 音乐关闭时服务端不下发音乐插件源，保存其他模块后仍能恢复其原始偏好。 */
test('关闭音乐期间编排模块保留隐藏插件榜单的顺序和开关', () => {
  const { HarmonyAppearanceStore } = createSessionSandbox(new Map());
  const raw = JSON.stringify([
    { id: 'plugin_recommend:/music-picks', title: '音乐推荐', subtitle: '音乐', enabled: false, apiPath: '/music-picks' },
    { id: 'latest', title: '最新入库', enabled: true },
    { id: 'plugin_recommend:/deleted-video', title: '已移除榜单', subtitle: '电影', enabled: true }
  ]);
  const hidden = HarmonyAppearanceStore.mergeDiscoverModules(raw, [], false, false);
  assert.equal(hidden[0].id, 'hero');
  assert.equal(hidden[1].id, 'plugin_recommend:/music-picks');
  assert.equal(hidden[1].enabled, false);
  assert.equal(hidden.some(item => item.id === 'plugin_recommend:/deleted-video'), false);
  const saved = HarmonyAppearanceStore.saveDiscoverModules(hidden);
  const restored = HarmonyAppearanceStore.mergeDiscoverModules(
    JSON.parse(saved).discoverModules,
    [{ name: '音乐推荐', apiPath: '/music-picks', type: '音乐' }], false, true);
  assert.equal(restored[0].id, 'hero');
  assert.equal(restored[1].id, 'plugin_recommend:/music-picks');
  assert.equal(restored[1].enabled, false);
});

/** 旧版本保存的发现模块配置没有顶部推荐项时，自动补到首位并默认开启。 */
test('旧配置缺少顶部推荐模块时自动补到首位且默认开启', () => {
  const { HarmonyAppearanceStore } = createSessionSandbox(new Map());
  const raw = JSON.stringify([
    { id: 'continue', title: '继续观看', enabled: false },
    { id: 'latest', title: '最新入库', enabled: true },
  ]);
  const merged = HarmonyAppearanceStore.mergeDiscoverModules(raw, [], false, true);
  assert.equal(merged[0].id, 'hero');
  assert.equal(merged[0].enabled, true);
  assert.equal(merged[1].id, 'continue');
  assert.equal(merged[1].enabled, false);
});
