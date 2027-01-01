/** 编译执行真实鸿蒙 HarmonyAgentPetManager 逻辑并校验三处页面接线，确保后端未启用 Agent 时隐藏悬浮智能助手选项并禁止打开形象开关。 */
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

/** 提取生产管理器，不加载依赖 ArkUI 的视图构建代码。 */
function extractManagerSource() {
  const source = fs.readFileSync(
    path.join(root, 'harmony/commons/plugin_host/src/main/ets/runtime/HarmonyAgentPetOverlayHost.ets'),
    'utf8',
  )
  const start = source.indexOf('export class HarmonyAgentPetManager')
  const end = source.indexOf('@Component', start)
  assert.ok(start >= 0 && end > start, '应能定位 HarmonyAgentPetManager 类源码')
  return source.slice(start, end)
}

const managerCode = ts.transpileModule(extractManagerSource(), {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
}).outputText

/** 使用隔离的 AppStorage 和受控网络运行助手策略。 */
function createManagerHarness(repoMock) {
  const storage = new Map()
  const AppStorage = {
    get: key => storage.get(key),
    setOrCreate: (key, value) => { storage.set(key, value) },
  }
  const exports = {}
  vm.runInNewContext(managerCode, {
    exports,
    AppStorage,
    MoviePilotRepository: { shared: () => repoMock },
  })
  return { HarmonyAgentPetManager: exports.HarmonyAgentPetManager, storage }
}

const samplePet = {
  id: 'AgentPets:cat',
  pluginId: 'AgentPets',
  sourcePluginId: 'AgentPets',
  pluginName: '助手形象',
  key: 'cat',
  name: '放映猫',
  description: '测试形象',
  mode: 'renderer',
  component: 'AgentPet',
  apiVersion: 1,
  previewUrl: '',
  avatarUrl: '',
  remoteUrl: '/api/v1/plugin/file/AgentPets/remoteEntry.js',
  pluginVersion: '1.0.0',
  bubbles: '',
  randomActions: [],
}

test('后端未启用 Agent 时禁用悬浮助手、不拉取形象并拒绝保存形象选择', async () => {
  const calls = []
  const { HarmonyAgentPetManager, storage } = createManagerHarness({
    async fetchGlobalAgentPolicy() {
      calls.push('policy')
      return { enabled: false, hideEntry: false, defaultPetId: 'AgentPets:cat' }
    },
    async fetchAgentPets() {
      calls.push('pets')
      return [samplePet]
    },
    async fetchAgentPetSelection() {
      calls.push('selection')
      return { kind: 'plugin', pluginId: 'AgentPets', key: 'cat' }
    },
    async saveAgentPetSelection() {
      calls.push('save')
      return true
    },
  })

  const mgr = HarmonyAgentPetManager.shared()
  await mgr.ensureLoaded('https://demo.local|admin')

  assert.deepEqual(calls, ['policy'])
  assert.equal(mgr.isAgentEnabled(), false)
  assert.equal(mgr.canShowFloatingAssistant(), false)
  assert.equal(mgr.effectivePet(), null)
  assert.equal(storage.get(HarmonyAgentPetManager.KEY_ENABLED), false)
  assert.equal(storage.get(HarmonyAgentPetManager.KEY_FLOATING_AVAILABLE), false)

  const saved = await mgr.select({ kind: 'plugin', pluginId: 'AgentPets', key: 'cat' })
  assert.equal(saved, false)
  assert.deepEqual(calls, ['policy'])
})

test('后端启用 Agent 但隐藏入口时允许 Agent 状态但不允许悬浮入口和形象切换', async () => {
  const calls = []
  const { HarmonyAgentPetManager, storage } = createManagerHarness({
    async fetchGlobalAgentPolicy() {
      calls.push('policy')
      return { enabled: true, hideEntry: true, defaultPetId: 'AgentPets:cat' }
    },
    async fetchAgentPets() {
      calls.push('pets')
      return [samplePet]
    },
    async fetchAgentPetSelection() {
      calls.push('selection')
      return { kind: 'default', pluginId: '', key: '' }
    },
    async saveAgentPetSelection() {
      calls.push('save')
      return true
    },
  })

  const mgr = HarmonyAgentPetManager.shared()
  await mgr.ensureLoaded('https://demo.local|admin')

  assert.deepEqual(calls, ['policy'])
  assert.equal(mgr.isAgentEnabled(), true)
  assert.equal(mgr.canShowFloatingAssistant(), false)
  assert.equal(mgr.effectivePet(), null)
  assert.equal(storage.get(HarmonyAgentPetManager.KEY_ENABLED), true)
  assert.equal(storage.get(HarmonyAgentPetManager.KEY_FLOATING_AVAILABLE), false)

  const saved = await mgr.select({ kind: 'builtin', pluginId: '', key: '' })
  assert.equal(saved, false)
  assert.deepEqual(calls, ['policy'])
})

test('后端启用 Agent 且未隐藏入口时正常加载与切换助手形象，随后关闭时自动清空', async () => {
  let policy = { enabled: true, hideEntry: false, defaultPetId: 'AgentPets:cat' }
  const calls = []
  const { HarmonyAgentPetManager, storage } = createManagerHarness({
    async fetchGlobalAgentPolicy() {
      calls.push('policy')
      return policy
    },
    async fetchAgentPets() {
      calls.push('pets')
      return [samplePet]
    },
    async fetchAgentPetSelection() {
      calls.push('selection')
      return { kind: 'default', pluginId: '', key: '' }
    },
    async saveAgentPetSelection() {
      calls.push('save')
      return true
    },
  })

  const mgr = HarmonyAgentPetManager.shared()
  await mgr.ensureLoaded('https://demo.local|admin')

  assert.equal(mgr.isAgentEnabled(), true)
  assert.equal(mgr.canShowFloatingAssistant(), true)
  assert.equal(mgr.effectivePet()?.id, 'AgentPets:cat')
  assert.equal(storage.get(HarmonyAgentPetManager.KEY_FLOATING_AVAILABLE), true)

  const saved = await mgr.select({ kind: 'builtin', pluginId: '', key: '' })
  assert.equal(saved, true)
  assert.equal(mgr.effectivePet(), null)

  policy = { enabled: false, hideEntry: false, defaultPetId: 'AgentPets:cat' }
  await mgr.refresh(false)
  assert.equal(mgr.isAgentEnabled(), false)
  assert.equal(mgr.canShowFloatingAssistant(), false)
  assert.equal(mgr.getDeclarations().length, 0)
  assert.equal(storage.get(HarmonyAgentPetManager.KEY_FLOATING_AVAILABLE), false)
})

test('源码接线约束：设置页开关、根壳悬浮宿主与聊天页形象入口均受 agentFloatingAvailable 门控', () => {
  const settingsSrc = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/SettingsPages.ets'), 'utf8')
  const indexSrc = fs.readFileSync(path.join(root, 'harmony/entry/src/main/ets/pages/Index.ets'), 'utf8')
  const chatSrc = fs.readFileSync(path.join(root, 'harmony/features/agent/src/main/ets/AgentChatPage.ets'), 'utf8')

  assert.match(settingsSrc, /if \(this\.canShowFloatingAssistantToggle\(\)\) \{[\s\S]*?悬浮智能助手/)
  assert.match(settingsSrc, /if \(!this\.agentFloatingAvailable\) \{ return; \}/)
  assert.match(indexSrc, /if \(this\.appAgentEnabled && this\.agentFloatingAvailable && this\.showAiMascot\)/)
  assert.match(indexSrc, /if \(this\.authStage === 'main' && this\.appAgentEnabled && this\.agentFloatingAvailable\)[\s\S]*?bindSheet\(\$\$this\.showAgentPetPicker,\s*this\.agentPetPickerSheetBuilder\(\)/)
  assert.match(indexSrc, /canOpenPetPicker:\s*this\.agentFloatingAvailable/)
  assert.match(chatSrc, /if \(this\.canOpenPetPicker\)/)
})
