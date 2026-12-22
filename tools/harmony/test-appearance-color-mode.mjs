/** 编译执行真实鸿蒙 AppearanceStore 与 EntryAbility 源码，验证跟随系统深浅色全链路。 */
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
const entryAbilityCode = transpileEts('harmony/entry/src/main/ets/entryability/EntryAbility.ets')

const ColorMode = {
  COLOR_MODE_NOT_SET: -1,
  COLOR_MODE_DARK: 0,
  COLOR_MODE_LIGHT: 1,
}

/** 创建隔离的 AppStorage + HarmonyOS Ability 沙箱，执行真实编译产物。 */
function createHarmonyHarness({
  initialSystemColorMode = ColorMode.COLOR_MODE_LIGHT,
  persistedAppearanceJson = '',
} = {}) {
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
  const { HarmonyAppearanceStore } = appearanceExports

  let currentSystemColorMode = initialSystemColorMode
  let appOverrideColorMode = ColorMode.COLOR_MODE_NOT_SET
  const setColorModeCalls = []
  const windowBgCalls = []
  const systemBarCalls = []
  const envCallbacks = new Map()
  let nextEnvId = 1

  const fakeWindow = {
    setWindowBackgroundColor(color) { windowBgCalls.push(color) },
    setWindowSystemBarProperties(props) { systemBarCalls.push(props) },
    setWindowLayoutFullScreen() { return Promise.resolve() },
    getWindowProperties() { return { windowRect: { width: 1200, height: 2600 } } },
    getUIContext() {
      return {
        px2vp: px => px / 3,
        setKeyboardAvoidMode() {},
      }
    },
    getWindowAvoidArea() { return { topRect: { height: 90 }, bottomRect: { height: 48 }, leftRect: { width: 0 }, rightRect: { width: 0 } } },
    on() {},
  }

  let abilityInstance = null
  const appContext = {
    setColorMode(mode) {
      setColorModeCalls.push(mode)
      const prevEffective = appOverrideColorMode === ColorMode.COLOR_MODE_NOT_SET
        ? currentSystemColorMode
        : appOverrideColorMode
      appOverrideColorMode = mode
      const nextEffective = appOverrideColorMode === ColorMode.COLOR_MODE_NOT_SET
        ? currentSystemColorMode
        : appOverrideColorMode
      if (abilityInstance) {
        abilityInstance.context.config.colorMode = nextEffective
      }
      if (prevEffective !== nextEffective && abilityInstance) {
        const cfg = { colorMode: nextEffective }
        abilityInstance.onConfigurationUpdate(cfg)
        for (const cb of envCallbacks.values()) {
          cb.onConfigurationUpdated(cfg)
        }
      }
    },
    on(type, callback) {
      assert.equal(type, 'environment')
      const id = nextEnvId++
      envCallbacks.set(id, callback)
      return id
    },
    off(type, id) {
      assert.equal(type, 'environment')
      envCallbacks.delete(id)
      return Promise.resolve()
    },
  }

  class FakeUIAbility {
    constructor() {
      this.context = {
        config: { colorMode: initialSystemColorMode },
        getApplicationContext: () => appContext,
      }
    }
  }

  const huksStore = {
    init: () => Promise.resolve(),
    loadAppearanceJson: () => Promise.resolve(persistedAppearanceJson),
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
          MoviePilotRepository: { shared: () => ({ setAgentApplicationForeground() {} }) },
          HarmonyBusinessNotifications: { intentFromWant: () => null },
          NativeHuksStore: { shared: () => huksStore },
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
  abilityInstance = new EntryAbility()

  /** 模拟系统设置切换深浅色：仅当应用未锁死 colorMode（即 COLOR_MODE_NOT_SET）时才派发系统回调。 */
  function changeSystemColorMode(nextMode) {
    currentSystemColorMode = nextMode
    if (appOverrideColorMode === ColorMode.COLOR_MODE_NOT_SET) {
      abilityInstance.context.config.colorMode = nextMode
      const cfg = { colorMode: nextMode }
      abilityInstance.onConfigurationUpdate(cfg)
      for (const cb of envCallbacks.values()) {
        cb.onConfigurationUpdated(cfg)
      }
    }
  }

  function loadWindowStage() {
    abilityInstance.onWindowStageCreate({
      getMainWindowSync: () => fakeWindow,
      loadContent: (_page, cb) => cb(),
      getMainWindow: cb => cb(null, fakeWindow),
    })
  }

  return {
    AppStorage,
    HarmonyAppearanceStore,
    EntryAbility,
    abilityInstance,
    setColorModeCalls,
    windowBgCalls,
    systemBarCalls,
    changeSystemColorMode,
    loadWindowStage,
    getSystemColorMode: () => currentSystemColorMode,
    setSystemColorModeSilently: nextMode => { currentSystemColorMode = nextMode },
  }
}

/** 验证系统回退、旧版配置迁移及地址预览只绑定一次，并用全新沙箱模拟进程重启。 */
test('界面语言只保存在所属实例，取消连接草稿后按系统首选回退', async () => {
  const first = createHarmonyHarness({ persistedAppearanceJson: '{"locale":"zh-TW"}' })
  first.abilityInstance.onCreate({}, {})
  await first.EntryAbility.storeInitPromise
  const store = first.HarmonyAppearanceStore
  const language = () => first.AppStorage.get(store.KEY_LOCALE)
  assert.equal(language(), 'zh-TW')
  store.activateLanguage('https://example.test/first', false)
  first.abilityInstance.onConfigurationUpdate({ language: 'en-GB' })
  assert.equal(language(), 'zh-TW')
  store.selectLanguage('zh-CN')
  assert.equal(language(), 'zh-TW')
  store.cancelPendingLanguage()
  store.activateLanguage('https://example.test/second', true)
  assert.equal(language(), 'en-US')
  store.selectLanguage('zh-CN')
  store.activateLanguage('https://example.test/second', true)
  assert.equal(language(), 'zh-CN')

  const restored = createHarmonyHarness({ persistedAppearanceJson: store.exportSnapshot() })
  restored.abilityInstance.onCreate({}, {})
  await restored.EntryAbility.storeInitPromise
  const persisted = restored.HarmonyAppearanceStore
  persisted.syncSystemLanguage(['fr', 'zh-HK'])
  persisted.activateLanguage('https://example.test/second', false)
  assert.equal(restored.AppStorage.get(persisted.KEY_LOCALE), 'zh-CN')
  persisted.forgetLanguage('https://example.test/second')
  assert.equal(restored.AppStorage.get(persisted.KEY_LOCALE), 'zh-TW')
  persisted.syncSystemLanguage(['fr', 'en-GB'])
  persisted.activateLanguage('https://example.test/first', false)
  assert.equal(restored.AppStorage.get(persisted.KEY_LOCALE), 'zh-TW')
})

test('冷启动恢复跟随系统快照时，不提前锁死深色并按系统当前浅色生效', async () => {
  const h = createHarmonyHarness({
    initialSystemColorMode: ColorMode.COLOR_MODE_LIGHT,
    // 模拟上次在深色系统下退出时持久化的陈旧快照
    persistedAppearanceJson: JSON.stringify({
      mode: 'system',
      isDark: true,
      paletteId: 'harmony_blue',
    }),
  })

  h.abilityInstance.onCreate({}, {})
  // loadContent 与快照水合完成前，不得提前调用 setColorMode(DARK) 污染系统状态
  assert.deepEqual(h.setColorModeCalls, [])

  h.loadWindowStage()
  await h.EntryAbility.storeInitPromise

  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_MODE), 'system')
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), false)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_ACCENT_HEX), '#0A59F7')
  assert.deepEqual(h.setColorModeCalls, [ColorMode.COLOR_MODE_NOT_SET])
  assert.equal(h.windowBgCalls.at(-1), '#F4F6FA')
  assert.equal(h.systemBarCalls.at(-1).statusBarContentColor, '#182431')
})

test('跟随系统状态下反复切换系统深浅色，界面、强调色与状态栏持续联动且不被锁死', async () => {
  const h = createHarmonyHarness({
    initialSystemColorMode: ColorMode.COLOR_MODE_LIGHT,
    persistedAppearanceJson: JSON.stringify({ mode: 'system', isDark: false, paletteId: 'yachuan_teal' }),
  })

  h.abilityInstance.onCreate({}, {})
  h.loadWindowStage()
  await h.EntryAbility.storeInitPromise

  // 模拟 Index.ets @Watch('onDarkChanged') 触发同步，不应把 COLOR_MODE_NOT_SET 改回固定值
  h.EntryAbility.syncWindowAppearance(false)
  assert.deepEqual(h.setColorModeCalls, [ColorMode.COLOR_MODE_NOT_SET])

  // 系统切深色
  h.changeSystemColorMode(ColorMode.COLOR_MODE_DARK)
  h.EntryAbility.syncWindowAppearance(true)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), true)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_ACCENT_HEX), '#26B8A8')
  assert.equal(h.windowBgCalls.at(-1), '#000000')
  assert.equal(h.systemBarCalls.at(-1).statusBarContentColor, '#FFFFFF')
  assert.deepEqual(h.setColorModeCalls, [ColorMode.COLOR_MODE_NOT_SET])

  // 系统再切浅色
  h.changeSystemColorMode(ColorMode.COLOR_MODE_LIGHT)
  h.EntryAbility.syncWindowAppearance(false)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), false)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_ACCENT_HEX), '#008A7B')
  assert.equal(h.windowBgCalls.at(-1), '#F4F6FA')
  assert.equal(h.systemBarCalls.at(-1).statusBarContentColor, '#182431')
  assert.deepEqual(h.setColorModeCalls, [ColorMode.COLOR_MODE_NOT_SET])
})

test('从固定深色切换到跟随系统时立即释放覆盖并收敛到系统真实深浅色', async () => {
  const h = createHarmonyHarness({
    initialSystemColorMode: ColorMode.COLOR_MODE_LIGHT,
    persistedAppearanceJson: JSON.stringify({ mode: 'dark', isDark: true, paletteId: 'harmony_blue' }),
  })

  h.abilityInstance.onCreate({}, {})
  h.loadWindowStage()
  await h.EntryAbility.storeInitPromise

  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), true)
  assert.deepEqual(h.setColorModeCalls, [ColorMode.COLOR_MODE_DARK])

  // 用户在设置页点击「跟随系统」
  h.HarmonyAppearanceStore.applyMode('system')
  h.EntryAbility.syncAppearanceMode('system')

  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_MODE), 'system')
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), false)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_ACCENT_HEX), '#0A59F7')
  assert.deepEqual(h.setColorModeCalls, [ColorMode.COLOR_MODE_DARK, ColorMode.COLOR_MODE_NOT_SET])

  // 之后再切系统深色依然生效
  h.changeSystemColorMode(ColorMode.COLOR_MODE_DARK)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), true)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_ACCENT_HEX), '#317AF7')
})

test('固定深色期间系统在后台改为深色后切回跟随系统，不会错停在过期缓存浅色', async () => {
  const h = createHarmonyHarness({
    initialSystemColorMode: ColorMode.COLOR_MODE_LIGHT,
    persistedAppearanceJson: JSON.stringify({ mode: 'dark', isDark: true, paletteId: 'harmony_blue' }),
  })

  h.abilityInstance.onCreate({}, {})
  h.loadWindowStage()
  await h.EntryAbility.storeInitPromise

  // 锁定深色期间，系统自身从浅色变为深色（应用不会收到系统回调）
  h.setSystemColorModeSilently(ColorMode.COLOR_MODE_DARK)

  // 切回跟随系统：即使启动时缓存的 KEY_SYSTEM_IS_DARK 为 false，也应收敛到当前真实系统深色
  h.HarmonyAppearanceStore.applyMode('system')
  h.EntryAbility.syncAppearanceMode('system')

  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), true)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_ACCENT_HEX), '#317AF7')
})

test('忽略 COLOR_MODE_NOT_SET 与 undefined 回调，避免误将深色重置为浅色', async () => {
  const h = createHarmonyHarness({
    initialSystemColorMode: ColorMode.COLOR_MODE_DARK,
    persistedAppearanceJson: JSON.stringify({ mode: 'system', isDark: true, paletteId: 'harmony_blue' }),
  })

  h.abilityInstance.onCreate({}, {})
  h.loadWindowStage()
  await h.EntryAbility.storeInitPromise

  h.abilityInstance.onConfigurationUpdate({ colorMode: ColorMode.COLOR_MODE_NOT_SET })
  h.abilityInstance.onConfigurationUpdate({ colorMode: undefined })

  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), true)
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_SYSTEM_IS_DARK), true)
})

test('固定浅色模式下不随系统深色切换', async () => {
  const h = createHarmonyHarness({
    initialSystemColorMode: ColorMode.COLOR_MODE_DARK,
    persistedAppearanceJson: JSON.stringify({ mode: 'light', isDark: false, paletteId: 'harmony_blue' }),
  })

  h.abilityInstance.onCreate({}, {})
  h.loadWindowStage()
  await h.EntryAbility.storeInitPromise

  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), false)
  assert.deepEqual(h.setColorModeCalls, [ColorMode.COLOR_MODE_LIGHT])

  h.abilityInstance.onConfigurationUpdate({ colorMode: ColorMode.COLOR_MODE_DARK })
  assert.equal(h.AppStorage.get(h.HarmonyAppearanceStore.KEY_IS_DARK), false)
})

test('源码接线约束：SettingsPages 走 applyMode、Index 监听 KEY_MODE、插件能力读取正确 KEY_IS_DARK', () => {
  const settingsSrc = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/SettingsPages.ets'), 'utf8')
  const indexSrc = fs.readFileSync(path.join(root, 'harmony/entry/src/main/ets/pages/Index.ets'), 'utf8')
  const pluginCapsSrc = fs.readFileSync(
    path.join(root, 'harmony/commons/plugin_host/src/main/ets/runtime/HarmonyPluginNativeCapabilities.ets'),
    'utf8',
  )

  assert.match(settingsSrc, /HarmonyAppearanceStore\.applyMode\(nextMode\)/)
  assert.match(indexSrc, /@StorageLink\(HarmonyAppearanceStore\.KEY_MODE\)\s+@Watch\('onAppearanceModeChanged'\)/)
  assert.match(indexSrc, /EntryAbility\.syncAppearanceMode\(this\.appearanceMode\)/)
  assert.doesNotMatch(pluginCapsSrc, /mp_appearance_is_dark/)
  assert.match(pluginCapsSrc, /HarmonyAppearanceStore\.KEY_IS_DARK/)
})
