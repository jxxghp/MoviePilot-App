/** 执行真实仓库、HUKS 队列和认证/根页方法，控制网络、加密和 Preferences 挂起顺序。 */
import { basicServices } from './playback-control-fixture.mjs'
import assert from 'node:assert/strict'
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'
import { createAuthJournalFileIo } from './fixtures/auth-journal-file-io.mjs'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdk = process.env.DEVECO_SDK_HOME || '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk'
const ts = require(path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'))
const source = file => fs.readFileSync(path.join(root, file), 'utf8')
const api = 'harmony/commons/core_rust_bridge/src/main/ets/'
const address = 'https://instance.example/moviepilot'

/** 提供显式释放点，测试不依赖墙钟定时器或碰巧的线程顺序。 */
function deferred() { let resolve; const promise = new Promise(done => { resolve = done }); return { promise, resolve } }

/** 只加载仓库新增的纯会话依赖，其它未声明导入仍然失败。 */
const agentPureImports = new Set(['./ScrapingField', './ScrapingForm', './ScrapingPolicy', './SystemPolicy', './SystemField', './SystemForm', './LlmProviderSettings', './PluginSourceBinding', './SitePolicy', './SiteFormOptions', './SiteEditor', './DownloadTaskSettings', './UserFormOptions', './AgentConversationModel', './AgentConversationAdapter',
  './AgentConversationCallbacks', './AgentConversationController', './AgentHistoryProtocol', './AgentHistoryRecovery', './ResourceSearchStream'])

/** 只替换系统边界；生产方法与白名单内纯依赖由 SDK 编译后递归执行。 */
function compile(code, mocks = {}, globals = {}, pureModules = new Map()) {
  const compiled = ts.transpileModule(code, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
  }, reportDiagnostics: true })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, require: name => {
    if (name in mocks) return mocks[name]
    if (agentPureImports.has(name)) {
      if (!pureModules.has(name)) {
        pureModules.set(name, compile(source(`${api}api/${name.slice(2)}.ets`), mocks, globals, pureModules))
      }
      return pureModules.get(name)
    }
    throw new Error(`unexpected import ${name}`)
  }, Uint8Array, Map, ...globals })
  return exports
}
const harmonyPermissionContract = compile(source(api + 'api/HarmonyPermissions.ets'))

/** 偏好存储保留 staged/flush 区别，可将旧 put 挂起到撤销或新登录之后。 */
async function storageHarness({
  putHook, deleteHook, disk = new Map(), journalDisk = new Map(), syncJournalHook, journalWriteLimit,
  huks, cryptoFramework, deferInitialization = false,
} = {}) {
  const journal = createAuthJournalFileIo(journalDisk, { finalSyncHook: syncJournalHook, writeLimit: journalWriteLimit })
  const staged = new Map(disk)
  const pref = {
    async put(key, value) { await putHook?.(key, value); staged.set(key, value) },
    async delete(key) { await deleteHook?.(key); staged.delete(key) },
    async flush() { disk.clear(); for (const [key, value] of staged) disk.set(key, value) },
    async get(key, fallback) { return disk.get(key) ?? fallback },
  }
  const { NativeHuksStore } = compile(source(api + 'security/NativeHuksStore.ets'), {
    '@kit.UniversalKeystoreKit': { huks: huks ?? {
      HuksKeyPurpose: { HUKS_KEY_PURPOSE_ENCRYPT: 1, HUKS_KEY_PURPOSE_DECRYPT: 2 },
      HuksTag: {}, HuksKeyAlg: {}, HuksKeySize: {}, HuksCipherMode: {}, HuksKeyPadding: {},
      hasKeyItem: async () => { throw new Error('synthetic unavailable HUKS') },
    } },
    '@kit.CryptoArchitectureKit': { cryptoFramework }, '@kit.AbilityKit': {}, '@kit.BasicServicesKit': {},
    '@kit.CoreFileKit': { fileIo: journal.fileIo },
    '@kit.ArkData': { preferences: { getPreferences: async () => pref } },
    '@kit.ArkTS': { util: {
      TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value) } },
      TextDecoder: { create: () => ({ decodeToString: value => new TextDecoder().decode(value) }) },
    } },
  })
  const store = NativeHuksStore.shared()
  const context = { filesDir: '/synthetic-private-files' }
  if (!deferInitialization) await store.init(context)
  return { store, context, disk, pref, journalDisk, journal }
}

/** 让生产存储按系统 AES-GCM 参数协议读写，密钥与 Preferences 独立保存。 */
function aesGcmKeystore() {
  let key
  let nextHandle = 0
  const calls = { generated: 0 }
  const operations = new Map()
  const tags = {
    HUKS_TAG_ALGORITHM: 'algorithm', HUKS_TAG_KEY_SIZE: 'length', HUKS_TAG_PURPOSE: 'purpose',
    HUKS_TAG_BLOCK_MODE: 'block', HUKS_TAG_PADDING: 'padding', HUKS_TAG_NONCE: 'nonce',
    HUKS_TAG_ASSOCIATED_DATA: 'aad', HUKS_TAG_AE_TAG: 'authTag',
  }
  const huks = {
    HuksTag: tags, HuksKeyAlg: { HUKS_ALG_AES: 1 }, HuksKeySize: { HUKS_AES_KEY_SIZE_256: 256 },
    HuksKeyPurpose: { HUKS_KEY_PURPOSE_ENCRYPT: 1, HUKS_KEY_PURPOSE_DECRYPT: 2 },
    HuksCipherMode: { HUKS_MODE_GCM: 1 }, HuksKeyPadding: { HUKS_PADDING_NONE: 0 },
    async hasKeyItem(_alias, { properties }) {
      assert.equal(properties.length, 0)
      return key !== undefined
    },
    async generateKeyItem() {
      calls.generated++
      assert.equal(key, undefined, '已有密钥不能重新生成')
      key = randomBytes(32)
    },
    async initSession(_alias, { properties }) {
      assert.ok(key)
      const config = new Map(properties.map(({ tag, value }) => [tag, value]))
      const encrypt = config.get('purpose') === 1
      assert.equal(config.has('authTag'), !encrypt)
      assert.equal(config.get('nonce').length, 12)
      const handler = (encrypt ? createCipheriv : createDecipheriv)('aes-256-gcm', key, config.get('nonce'))
      handler.setAAD(config.get('aad'))
      if (!encrypt) handler.setAuthTag(config.get('authTag'))
      const handle = ++nextHandle
      operations.set(handle, { handler, encrypt })
      return { handle }
    },
    async finishSession(handle, { inData }) {
      const { handler, encrypt } = operations.get(handle)
      operations.delete(handle)
      const output = [handler.update(inData), handler.final()]
      if (encrypt) output.push(handler.getAuthTag())
      return { outData: Buffer.concat(output) }
    },
    async abortSession(handle) { operations.delete(handle) },
  }
  const cryptoFramework = { createRandom: () => ({ generateRandomSync: size => ({ data: randomBytes(size) }) }) }
  return { huks, cryptoFramework, calls }
}

test('HUKS 首次初始化合并并发写入，重启后可读取同一密钥保存的 SMB 和卡片授权', async () => {
  const security = aesGcmKeystore()
  const { store, disk, context } = await storageHarness({ ...security, deferInitialization: true })
  const [, grant] = await Promise.all([
    store.init(context),
    store.sealWidgetGrant('synthetic-widget-grant'),
  ])
  const saved = '[{"id":"fixture","password":"合成凭据"}]'
  assert.equal(await store.updateDeviceSmbSources(() => saved), saved)
  const envelope = disk.get('mp_device_smb_v1')
  assert.match(envelope, /^huks1:[\da-f]{24}:[\da-f]+$/)
  assert.equal(envelope.includes(Buffer.from('合成凭据').toString('hex')), false)

  const { store: restarted } = await storageHarness({ ...security, disk })
  assert.equal(await restarted.updateDeviceSmbSources(), saved)
  assert.equal(await restarted.openWidgetGrant(grant), 'synthetic-widget-grant')
  assert.equal(security.calls.generated, 1)
})

test('密钥查询异常时保留已存储的 SMB 及卡片密文，拒绝用明文替代', async () => {
  const security = aesGcmKeystore()
  const { store, disk } = await storageHarness(security)
  const saved = '[{"id":"original"}]'
  await store.updateDeviceSmbSources(() => saved)
  const grant = await store.sealWidgetGrant('original-grant')
  const before = disk.get('mp_device_smb_v1')
  security.huks.hasKeyItem = async () => { throw Object.assign(new Error('temporary error'), { code: 12000005 }) }

  await assert.rejects(store.updateDeviceSmbSources(() => '[]'), /安全存储不可用/)
  assert.equal(disk.get('mp_device_smb_v1'), before)
  assert.equal(await store.openWidgetGrant(grant), 'original-grant')
  assert.equal(await store.updateDeviceSmbSources(), saved)
  assert.equal(security.calls.generated, 1)
})

/** 仓库网络夹具允许候选身份与活动身份分别受控。 */
function repositoryHarness(store, execute = async url => ({ status: 200, body: url.endsWith('/current')
  ? '{"id":1,"is_active":true,"name":"member","is_superuser":false}' : '{"access_token":"synthetic-token"}' }), { passkeyWait } = {}) {
  class Transport {
    setBaseUrl() {} setSessionToken() {} clearCookies() {} setAllowSelfSigned() {}
    isAllowSelfSigned() { return false }
    async execute(...args) { return execute(...args) }
  }
  const storage = new Map()
  const { MoviePilotRepository } = compile(source(api + 'api/MoviePilotRepository.ets'), {
    '@kit.BasicServicesKit': basicServices,
    '@kit.ImageKit': {}, '@kit.ArkTS': { util: {} }, '@kit.CryptoArchitectureKit': {},
    './NativePasskeyAuthenticator': { NativePasskeyAuthenticator: { errorMessage: () => 'failed' } },
    './NativePasskeyProtocol': { NativePasskeyProtocol: { parse: async () => ({ optionsJson: '{}' }) } },
    '../bridge/RustCoreBridge': { RustCoreBridge: {
      normalizeServerAddress: value => value.replace(/\/+$/, ''),
      buildV3EndpointUrl: (base, parts) => `${base}/api/v1/${parts.join('/')}`,
      detectCloudflareAccessChallenge: () => ({ isChallenge: false }),
      isPasskeySecureOrigin: () => true, supportsPasskeyFrontendMarker: () => true,
      preparePasskeyRequest: () => ({ authorizationUrl: 'https://instance.example/authorize', timeoutSecs: 60 }),
      verifyPasskeyCallback: () => ({ ok: true, finishBodyJson: '{}' }),
    } },
    '../network/NativeRcpTransport': { NativeRcpTransport: Transport },
    '../security/NativeHuksStore': { NativeHuksStore: { shared: () => store } },
    './CloudflareAccessOAuthManager': { CloudflareAccessOAuthManager: { shared: () => ({
      hydrateOrigin: async () => {}, refreshIfNeeded: async () => {},
    }) } },
    './PasskeyAuthManager': { PasskeyAuthManager: { shared: () => ({
      generateStateHex32: () => 'synthetic-state', waitForCallback: async () => passkeyWait ? passkeyWait() : 'synthetic-callback',
    }) } }, './HarmonyPlaybackProgressReporter': {}, './HarmonyPlaybackRouteResolver': {},
    './SubscribeAirSchedule': {}, './HarmonyPermissions': harmonyPermissionContract,
  }, { AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) } })
  const repo = new MoviePilotRepository()
  return { repo, Repository: { shared: () => repo }, storage }
}

/** 限定组件后提取真实 ArkUI 方法，避免同文件的生命周期回调相互覆盖。 */
function pageClass(file, names, globals, component = '') {
  const raw = source(file)
  const start = component ? raw.indexOf(`export struct ${component} {`) : 0
  assert.ok(start >= 0, component)
  const text = component ? raw.slice(start).split('\n}')[0] : raw
  const methods = names.map(name => {
    const match = new RegExp(`\\n  (?:private )?(?:async )?${name}\\(`).exec(text)
    assert.ok(match, name)
    const start = match.index
    return text.slice(start, text.indexOf('\n  }', start) + 4)
  }).join('\n')
  return compile(`export class Page { ${methods} }`, {}, globals).Page
}

/** 构造真实认证页方法所需的可见状态和回调，不使用伪造登录实现。 */
function loginPage(repo, store) {
  const Page = pageClass('harmony/features/auth/src/main/ets/AuthPages.ets',
    ['submitLogin', 'cancelPasskeyAuthentication', 'hydrateSavedCredentials', 'onServerUrlChanged', 'aboutToDisappear'], {
      MoviePilotRepository: { shared: () => repo }, NativeHuksStore: { shared: () => store },
      CloudflareAccessOAuthManager: { shared: () => ({ hydrateOrigin: async () => {}, hasSession: () => false }) },
      NativePasskeyAuthenticator: { isSupported: () => false },
    }, 'HarmonyLoginPage')
  const page = new Page()
  Object.assign(page, { passkeyAttempt: 0, serverUrl: address, username: 'member', password: 'synthetic-only', otpCode: '',
    loading: false, passkeyLoading: false, keepLogin: true, rememberCreds: true, allowSelfSigned: false,
    notice: '', isError: false, showOtp: false, onLoginSuccess() {} })
  repo.probeNativePasskeyEnabled = async () => false
  return page
}

test('password results are inactive until one strict commit, and root rejects stale proofs', async () => {
  const { store } = await storageHarness(); const { repo } = repositoryHarness(store)
  const result = await repo.login(address, 'member', 'synthetic-only')
  assert.equal(result.success, true); assert.equal(repo.token, '')
  assert.equal(await repo.commitLogin(result, true, false, null, null, () => true), true)
  assert.equal(repo.isCommittedLogin(result), true)
  const Root = pageClass('harmony/entry/src/main/ets/pages/Index.ets', [
    'acceptCommittedLogin', 'normalizeNavigationForPermissions', 'canUsePermissionCategory', 'libraryTab', 'syncRootSessionFromRepository',
  ], {
    MoviePilotRepository: { shared: () => repo }, NativeHuksStore: { shared: () => store },
    HarmonyAgentPetManager: { shared: () => ({ ensureLoaded: async () => {} }) },
    HarmonyMediaZoomStore: { clear() {} },
  })
  repo.hydrateSession = async () => {}
  const rootPage = new Root(); let widgetRefreshes = 0
  Object.assign(rootPage, { authStage: 'login', serverUrl: 'https://other.example', savedServers: [],
    selectedTab: 'dashboard', routeStack: [], routeZoomKeys: [], permissionState: result.permissionState,
    userName: '', userAvatar: '', userLevel: 1, isSuperuser: false, resourceSearchEnable: true, musicEnabled: true,
    tabsController: { changeIndex() {} }, showPermissionToast() {}, triggerUsageReportIfAdmin() {}, consumePendingIntents() {},
    updateBusinessNotificationSession() {}, consumeBusinessNotification() {},
    refreshWidgetSnapshotsForCurrentSession() { widgetRefreshes++ } })
  rootPage.acceptCommittedLogin(result); assert.equal(rootPage.authStage, 'login')
  assert.equal(widgetRefreshes, 0)
  rootPage.serverUrl = address; rootPage.acceptCommittedLogin(result); assert.equal(rootPage.authStage, 'main')
  assert.equal(widgetRefreshes, 1)
  repo.configure(address, 'synthetic-next', 'next', false)
  assert.equal(repo.isCommittedLogin(result), false)
})

test('old success, error and OTP responses cannot replace a newer same-instance login', async () => {
  for (const oldResponse of [{ status: 200, body: '{"access_token":"synthetic-old"}' },
    { status: 401, body: '{"otp":true}' }, { status: 500, body: '{}' }]) {
    const gate = deferred(); const started = deferred(); let requests = 0
    const { store } = await storageHarness(); const { repo } = repositoryHarness(store, async url => {
      if (url.endsWith('/access-token') && ++requests === 1) { started.resolve(); return gate.promise }
      return { status: 200, body: url.endsWith('/current') ? '{"name":"next"}' : '{"access_token":"synthetic-next"}' }
    })
    const old = repo.login(address, 'old', 'synthetic-only'); await started.promise
    const next = await repo.login(address, 'next', 'synthetic-only')
    await repo.commitLogin(next, true, false, null, null, () => true)
    gate.resolve(oldResponse); assert.equal((await old).canceled, true)
    assert.equal(repo.token, 'synthetic-next'); assert.equal(repo.userName, 'next')
  }
})

test('leaving the page drops late success, network error and OTP without navigation', async () => {
  for (const outcome of ['success', 'error', 'otp']) {
    const gate = deferred(); const started = deferred()
    const { store } = await storageHarness(); const { repo } = repositoryHarness(store, async () => {
      started.resolve(); await gate.promise
      if (outcome === 'error') throw new Error('synthetic network')
      return outcome === 'otp' ? { status: 401, body: '{"otp":true}' } : { status: 200, body: '{"access_token":"synthetic-old"}' }
    })
    const page = loginPage(repo, store); let navigations = 0; page.onLoginSuccess = () => navigations++
    const pending = page.submitLogin(); await started.promise
    page.aboutToDisappear(); gate.resolve(); await pending
    assert.equal(navigations, 0); assert.equal(repo.token, ''); assert.equal(page.showOtp, false)
    assert.equal(page.notice, ''); assert.equal(await store.loadActiveSession(), null)
  }
})

test('credentials restore for A cannot populate B or overwrite typed input', async () => {
  const gate = deferred(); const started = deferred()
  const { store } = await storageHarness(); const { repo } = repositoryHarness(store)
  store.loadCredentials = async () => { started.resolve(); await gate.promise; return { username: 'old', password: 'synthetic-old' } }
  const page = loginPage(repo, store); const pending = page.hydrateSavedCredentials(); await started.promise
  page.serverUrl = 'https://other.example'; page.cancelPasskeyAuthentication(); page.username = 'typed'; page.password = 'synthetic-typed'
  gate.resolve(); await pending
  assert.equal(page.username, 'typed'); assert.equal(page.password, 'synthetic-typed')
})

test('old user, image cache and global settings hydration cannot mutate a new same-instance session', async () => {
  for (const kind of ['user', 'image', 'cache']) {
    const gate = deferred(); const started = deferred()
    const { store } = await storageHarness(); const { repo } = repositoryHarness(store, async () => {
      started.resolve(); await gate.promise; return { status: 200, body: '{"name":"old","GLOBAL_IMAGE_CACHE":true}' }
    })
    repo.configure(address, 'synthetic-old', 'old', false)
    store.loadString = async () => { started.resolve(); await gate.promise; return '{"GLOBAL_IMAGE_CACHE":true}' }
    const pending = kind === 'user' ? repo.hydrateSession() : kind === 'image' ? repo.refreshGlobalImageSettings() : repo.restoreCachedImageConfig(address)
    await started.promise; repo.configure(address, 'synthetic-next', 'next', false); gate.resolve(); await pending
    assert.equal(repo.userName, 'next'); assert.equal(repo.globalImageCache, false)
  }
})

test('logout during encrypted credential preparation cannot revive secrets', async () => {
  const { store } = await storageHarness(); const gate = deferred(); const started = deferred()
  const encrypt = store.encryptSecret.bind(store)
  store.encryptSecret = async value => { started.resolve(); await gate.promise; return encrypt(value) }
  const write = store.saveCredentials(address, 'old', 'synthetic-old'); await started.promise
  const clear = store.clearCredentials(address); gate.resolve(); await Promise.all([write, clear])
  assert.equal(await store.loadCredentials(address), null)
})

test('cancel during actual Preferences put rolls back before new login or queued read can observe it', async () => {
  const gate = deferred(); const started = deferred(); let blocked = false
  const { store, disk } = await storageHarness({ putHook: async key => {
    if (key.startsWith('tok_') && !blocked) { blocked = true; started.resolve(); await gate.promise }
  } })
  const { repo } = repositoryHarness(store)
  const old = await repo.login(address, 'old', 'synthetic-only')
  const pending = repo.commitLogin(old, true, false, { username: 'old', password: 'synthetic-old' }, true, () => true)
  await started.promise; repo.cancelLoginAttempt()
  const queuedRead = store.loadActiveSession(); gate.resolve()
  assert.equal(await pending, false); assert.equal(await queuedRead, null)
  const next = await repo.login(address, 'next', 'synthetic-only')
  await repo.commitLogin(next, true, false, { username: 'next', password: 'synthetic-next' }, true, () => true)
  assert.equal((await store.loadCredentials(address)).username, 'next')
  assert.ok([...disk.values()].every(value => !String(value).includes('synthetic-old')))
})

test('successful commit navigates before microtasks, and normal disappear does not roll back committed identity', async () => {
  const { store } = await storageHarness(); const { repo } = repositoryHarness(store)
  const page = loginPage(repo, store); let navigations = 0
  page.onLoginSuccess = result => {
    assert.equal(repo.isCommittedLogin(result), true)
    navigations++; page.aboutToDisappear()
    queueMicrotask(() => { page.serverUrl = 'https://other.example' })
  }
  await page.submitLogin()
  assert.equal(navigations, 1); assert.equal(repo.token, 'synthetic-token')
  assert.equal((await store.loadActiveSession()).token, 'synthetic-token')
})

test('strict storage failure keeps form and never activates or navigates', async () => {
  const { store } = await storageHarness({ putHook: async () => { throw new Error('synthetic disk failure') } })
  const { repo } = repositoryHarness(store); const page = loginPage(repo, store); let navigations = 0
  page.onLoginSuccess = () => navigations++
  await page.submitLogin()
  assert.equal(navigations, 0); assert.equal(repo.token, ''); assert.equal(page.password, 'synthetic-only')
  assert.equal(page.isError, true); assert.match(page.notice, /存储|保存/)
})

test('native and compatibility passkey share password attempt revocation before finish or activation', async () => {
  for (const method of ['native', 'compatibility']) {
    const gate = deferred(); const started = deferred(); const paths = []
    const { store } = await storageHarness()
    const { repo } = repositoryHarness(store, async url => {
      paths.push(url)
      if (url.endsWith('/start')) return { status: 200, body: '{"success":true,"data":{"options":{"rpId":"movie-pilot.org"},"transaction_token":"synthetic"}}' }
      if (url.endsWith('/current')) return { status: 200, body: '{"id":1,"name":"next","is_active":true}' }
      return { status: 200, body: '{"access_token":"synthetic-next"}' }
    }, { passkeyWait: async () => { started.resolve(); await gate.promise; return 'synthetic-callback' } })
    const old = method === 'native' ? repo.loginWithNativePasskey(address, 'old', async () => {
      started.resolve(); await gate.promise; return '{"type":"public-key","id":"synthetic"}'
    }, () => true) : repo.loginWithPasskey(address, 'old', () => {}, false, () => true)
    await started.promise
    const next = await repo.login(address, 'next', 'synthetic-only')
    await repo.commitLogin(next, true, false, null, null, () => true)
    gate.resolve(); assert.equal((await old).canceled, true)
    assert.equal(paths.filter(url => url.endsWith('/finish')).length, 0)
    assert.equal(repo.token, 'synthetic-next')
  }
})

test('actual pending secret write is rolled back before logout or disabled memory completes', async () => {
  for (const action of ['logout', 'forget-password']) {
    const gate = deferred(); const started = deferred(); let block = false
    const { store } = await storageHarness({ putHook: async key => {
      if (block && key.startsWith('cred_')) { block = false; started.resolve(); await gate.promise }
    } })
    await store.saveActiveSession({ serverUrl: address, token: 'synthetic-active', userName: 'member',
      isSuperuser: false, userAvatar: '', keepLogin: true, allowSelfSigned: false })
    block = true
    const old = store.saveCredentials(address, 'old', 'synthetic-old'); await started.promise
    const revoke = action === 'logout' ? store.clearActiveSession() : store.clearCredentials(address)
    gate.resolve(); await Promise.all([old, revoke])
    assert.equal(await store.loadCredentials(address), null)
    if (action === 'logout') assert.equal((await store.loadActiveSession()).token, '')
  }
})

test('rollback failure blocks subsequent authentication reads instead of exposing uncertain state', async () => {
  const gate = deferred(); const started = deferred()
  const { store } = await storageHarness({
    putHook: async () => { started.resolve(); await gate.promise },
    deleteHook: async () => { throw new Error('synthetic rollback failure') },
  })
  const pending = store.saveCredentials(address, 'old', 'synthetic-old'); await started.promise
  store.invalidateAuthWrites(); gate.resolve()
  await assert.rejects(pending, /存储恢复失败/)
  await assert.rejects(store.loadCredentials(address), /存储恢复失败/)
  await assert.rejects(store.loadActiveSession(), /存储恢复失败/)
})

test('root cold restore abandons late stored identity after an interactive authentication change', async () => {
  const gate = deferred(); const started = deferred(); let generation = 0
  const repo = { authLifecycleGeneration: () => generation }
  const Root = pageClass('harmony/entry/src/main/ets/pages/Index.ets', ['bootstrapSessionAndAppearance'], {
    MoviePilotRepository: { shared: () => repo },
    NativeHuksStore: { shared: () => ({ loadServersList: async () => [], loadActiveSession: async () => {
      started.resolve(); await gate.promise
      return { serverUrl: address, token: 'synthetic-old', keepLogin: true }
    } }) },
    EntryAbility: { storeInitPromise: Promise.resolve() },
  })
  const rootPage = new Root()
  Object.assign(rootPage, { serverUrl: 'https://other.example', authStage: 'login', consumePendingIntents() {} })
  const pending = rootPage.bootstrapSessionAndAppearance(); await started.promise
  generation++; gate.resolve(); await pending
  assert.equal(rootPage.serverUrl, 'https://other.example'); assert.equal(rootPage.authStage, 'login')
})

test('fresh store detects interrupted authentication journal and never restores the candidate session', async () => {
  const gate = deferred(); const started = deferred(); let blocked = false
  const { store, disk, journalDisk } = await storageHarness({ putHook: async key => {
    if (key === 'mp_active_session_v2' && !blocked) { blocked = true; started.resolve(); await gate.promise }
  } })
  const { repo } = repositoryHarness(store)
  const result = await repo.login(address, 'member', 'synthetic-only')
  const pending = repo.commitLogin(result, true, false, null, null, () => true)
  await started.promise
  // 模拟进程在令牌已落盘但元数据未确认时退出，复制已持久化磁盘供新进程使用。
  const interruptedDisk = new Map(disk)
  assert.ok([...journalDisk.keys()].some(key => key.endsWith('/moviepilot_auth_pending_v1.json')))
  const restarted = await storageHarness({ disk: interruptedDisk, journalDisk: new Map(journalDisk) })
  assert.equal(await restarted.store.loadActiveSession(), null)
  assert.equal(await restarted.store.loadToken(address), '')
  assert.equal(restarted.journalDisk.has('/synthetic-private-files/moviepilot_auth_pending_v1.json'), false)
  repo.cancelLoginAttempt(); gate.resolve(); assert.equal(await pending, false)
})

test('journal removal failure never activates, and recovery can be retried explicitly', async () => {
  let failing = true
  const { store } = await storageHarness({ syncJournalHook: () => { if (failing) throw new Error('synthetic final flush failure') } })
  const { repo } = repositoryHarness(store)
  const result = await repo.login(address, 'member', 'synthetic-only')
  let committed = 0
  await assert.rejects(repo.commitLogin(result, true, false, null, null, () => true, () => committed++), /存储恢复失败/)
  assert.equal(repo.token, ''); assert.equal(committed, 0)
  await assert.rejects(store.loadActiveSession(), /存储恢复失败/)
  failing = false; await store.retryAuthCleanup()
  assert.equal(await store.loadActiveSession(), null)
  assert.equal(await store.loadToken(address), '')
})

test('navigation callback errors are visible while the already committed identity stays consistent', async () => {
  const { store } = await storageHarness(); const { repo } = repositoryHarness(store)
  const result = await repo.login(address, 'member', 'synthetic-only')
  await assert.rejects(repo.commitLogin(result, true, false, null, null, () => true, () => { throw new Error('synthetic navigation') }), /登录已保存.*界面/)
  assert.equal(repo.isCommittedLogin(result), true)
  assert.equal((await store.loadActiveSession()).token, repo.token)
})

test('cleanup failures expose retry, and an old retry button never deletes a later session', async () => {
  let retryCount = 0; let dialogs = 0; let dialog
  const repo = { token: '', cancelLoginAttempt() {} }
  const Root = pageClass('harmony/entry/src/main/ets/pages/Index.ets',
    ['clearPersistedLogin', 'showAuthCleanupFailure'], {
      MoviePilotRepository: { shared: () => repo }, NativeHuksStore: { shared: () => ({
        clearActiveSession: async () => { throw new Error('synthetic cleanup failure') },
        retryAuthCleanup: async () => { retryCount++ },
      }) },
    })
  const rootPage = new Root()
  Object.assign(rootPage, { authStage: 'login', getUIContext: () => ({ showAlertDialog(value) { dialogs++; dialog = value } }) })
  rootPage.clearPersistedLogin(); await new Promise(resolve => setImmediate(resolve))
  assert.equal(dialogs, 1); assert.match(dialog.message, /尚未确认清除/)
  dialog.secondaryButton.action(); await new Promise(resolve => setImmediate(resolve))
  assert.equal(retryCount, 1)
  repo.token = 'synthetic-next'; rootPage.authStage = 'main'; dialog.secondaryButton.action()
  assert.equal(retryCount, 1)
})

test('late disabled-memory failure does not update another instance form', async () => {
  const gate = deferred()
  const Page = pageClass('harmony/features/auth/src/main/ets/AuthPages.ets',
    ['updateRememberCredentials', 'cancelPasskeyAuthentication'], {
      MoviePilotRepository: { shared: () => ({ cancelLoginAttempt() {} }) },
      NativeHuksStore: { shared: () => ({ clearCredentials: async () => { await gate.promise; throw new Error('synthetic failure') } }) },
    })
  const page = new Page()
  Object.assign(page, { serverUrl: address, passkeyAttempt: 0, notice: '', isError: false })
  page.updateRememberCredentials(false); page.serverUrl = 'https://other.example'
  gate.resolve(); await new Promise(resolve => setImmediate(resolve))
  assert.equal(page.notice, ''); assert.equal(page.isError, false)
})

test('API 12 Preferences without flushSync commits only after the nonsecret file marker is durable', async () => {
  let journal
  let candidateWrites = 0
  const harness = await storageHarness({ putHook: async key => {
    if (key.startsWith('tok_')) {
      candidateWrites++
      assert.ok(journal.journalDisk.has('/synthetic-private-files/moviepilot_auth_pending_v1.json'))
      assert.ok(journal.events.some(event => event.op === 'fsync' && event.path === '/synthetic-private-files'))
    }
  } })
  journal = harness.journal
  assert.equal('flushSync' in harness.pref, false)
  assert.equal('deleteSync' in harness.pref, false)
  const { repo } = repositoryHarness(harness.store)
  const result = await repo.login(address, 'member', 'synthetic-only')
  assert.equal(await repo.commitLogin(result, true, false, null, null, () => true), true)
  assert.equal(candidateWrites, 1)
  assert.equal(journal.journalDisk.has('/synthetic-private-files/moviepilot_auth_pending_v1.json'), false)
  assert.equal(repo.token, 'synthetic-token')
  assert.ok([...journal.journalDisk.values()].every(value => !value.includes('synthetic-token')))
})

test('incomplete file marker write is rejected before touching token or credential storage', async () => {
  const { store, disk, journalDisk } = await storageHarness({ journalWriteLimit: length => length - 1 })
  const { repo } = repositoryHarness(store)
  const result = await repo.login(address, 'member', 'synthetic-only')
  await assert.rejects(repo.commitLogin(result, true, false, { username: 'member', password: 'synthetic-only' }, true, () => true), /保存登录状态/)
  assert.equal(repo.token, '')
  assert.equal(disk.size, 0)
  assert.equal(journalDisk.has('/synthetic-private-files/moviepilot_auth_pending_v1.json'), false)
})
