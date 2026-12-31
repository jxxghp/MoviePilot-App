/** 对实际 ArkTS 固定 RP 协议与系统适配器执行单元回归；不冒充真机或生产域名关联验收。 */
import { basicServices } from './playback-control-fixture.mjs'
import assert from 'node:assert/strict'
import crypto from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdkRoots = [
  process.env.DEVECO_SDK_HOME,
  process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk',
].filter(Boolean)
const compilerPath = sdkRoots.flatMap(sdk => [
  path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compilerPath)
const instance = 'https://instance.example/moviepilot'
const b64 = bytes => Buffer.from(bytes).toString('base64url')

/** 新会话依赖保持真实实现，只有列出的同目录纯模块允许递归加载。 */
const agentPureImports = new Set(['./ScrapingField', './ScrapingForm', './ScrapingPolicy', './SystemPolicy', './SystemField', './SystemForm', './LlmProviderSettings', './PluginSourceBinding', './SitePolicy', './SiteFormOptions', './SiteEditor', './DownloadTaskSettings', './UserFormOptions', './AgentConversationModel', './AgentConversationAdapter',
  './AgentConversationCallbacks', './AgentConversationController', './AgentHistoryProtocol', './AgentHistoryRecovery', './ResourceSearchStream'])

/** 只替换操作系统能力，实际协议解析、请求转换和错误映射保持产品源码。 */
function load(name, mocks, pureModules = new Map()) {
  const source = fs.readFileSync(path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api', `${name}.ets`), 'utf8')
  const compiled = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, {
    exports, Uint8Array, canIUse: () => mocks.supported !== false,
    require: name => {
      if (mocks.imports?.[name]) return mocks.imports[name]
      if (agentPureImports.has(name)) {
        if (!pureModules.has(name)) {
          pureModules.set(name, load(name.slice(2), { ...mocks, moduleExports: true }, pureModules))
        }
        return pureModules.get(name)
      }
      // 排期缓存按需初始化，通行密钥用例无需启动订阅专用模块。
      if (name === './SubscribeAirSchedule') return {}
      if (name === '@kit.ArkTS') return { util: {
        TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value) } },
        Base64Helper: class {
          decodeSync(value) { return new Uint8Array(Buffer.from(value, 'base64')) }
          encodeToStringSync(value) { return Buffer.from(value).toString('base64') }
        },
      } }
      if (name === '@kit.CryptoArchitectureKit') return { cryptoFramework: { createMd: () => {
        const hash = crypto.createHash('sha256')
        return { update: async blob => { hash.update(blob.data) }, digest: async () => ({ data: new Uint8Array(hash.digest()) }) }
      } } }
      if (name === '@kit.OnlineAuthenticationKit') return { fido2: mocks.fido2 }
      throw new Error(`unexpected OS import: ${name}`)
    },
  })
  return mocks.moduleExports ? exports : exports[name]
}

/** 为本地实例构造合成服务器挑战，凭据和签名从不接触真实用户。 */
function fixture(address = instance, registration = false) {
  const challenge = Buffer.concat([Buffer.from('MPN1\0'), crypto.createHash('sha256').update(address).digest(), Buffer.alloc(32, 7)])
  const options = {
    challenge: b64(challenge), rpId: 'movie-pilot.org', rp: { id: 'movie-pilot.org', name: 'MoviePilot' },
    allowCredentials: [{ type: 'public-key', id: b64('local-credential') }],
    userVerification: 'required', user: { id: b64(Buffer.alloc(32, 1)), name: 'member', displayName: 'member' },
    pubKeyCredParams: [{ type: 'public-key', alg: -7 }],
  }
  if (registration) delete options.allowCredentials
  return JSON.stringify({ success: true, data: { options, transaction_token: b64(Buffer.alloc(32, 9)) } })
}

test('fixed RP challenges bind full instance address, including reverse proxy path', async () => {
  const protocol = load('NativePasskeyProtocol', {})
  const request = await protocol.parse(fixture(), instance)
  assert.equal(request.transactionToken, b64(Buffer.alloc(32, 9)))
  for (const other of ['https://evil.example', 'https://instance.example/other', 'http://instance.example/moviepilot']) {
    await assert.rejects(protocol.parse(fixture(other), instance))
  }
})

test('login refuses missing allowed credentials and registration cannot substitute login', async () => {
  const protocol = load('NativePasskeyProtocol', {})
  await assert.rejects(protocol.parse(fixture(instance, true), instance))
  await protocol.parse(fixture(instance, true), instance, true)
  const empty = JSON.parse(fixture())
  empty.data.options.allowCredentials = []
  await assert.rejects(protocol.parse(JSON.stringify(empty), instance))
})

test('native adapter converts byte arrays and returns standard WebAuthn JSON without browser APIs', async () => {
  const calls = []
  const fido2 = {
    PublicKeyCredentialType: { PUBLIC_KEY: 'public-key' }, UserVerificationRequirement: { REQUIRED: 'required' },
    CredentialMediationRequirement: { REQUIRED: 'required' }, Algorithm: { ES256: -7 },
    authenticate: async (context, options) => {
      calls.push(options)
      return {
        authenticationResponseJson: {
          type: 'public-key', id: 'local', rawId: 'local',
          response: { clientDataJson: 'e30', authenticatorData: 'YQ', signature: 'Yg', userHandle: 'Yw' },
        },
      }
    },
    register: async (context, options) => {
      calls.push(options)
      return {
        registrationResponseJson: {
          type: 'public-key', id: 'new', rawId: 'new',
          response: { clientDataJson: 'e30', attestationObject: 'oA', transports: ['internal'] },
        },
      }
    },
  }
  const adapter = load('NativePasskeyAuthenticator', { fido2 })
  const options = JSON.parse(fixture()).data.options
  const authResult = JSON.parse(await adapter.authenticate({}, JSON.stringify(options)))
  assert.equal(authResult.id, 'local')
  assert.equal(authResult.response.clientDataJSON, 'e30')
  assert.equal(authResult.response.clientDataJson, undefined)
  assert.ok(calls[0].publicKey.challenge instanceof Uint8Array)
  assert.equal(calls[0].publicKey.userVerification, 'required')
  const regResult = JSON.parse(await adapter.register({}, JSON.stringify(options)))
  assert.equal(regResult.id, 'new')
  assert.equal(regResult.response.clientDataJSON, 'e30')
  assert.equal(regResult.response.clientDataJson, undefined)
  assert.equal(calls[1].publicKey.authenticatorSelection.userVerification, 'required')
  assert.equal(calls[1].publicKey.user.id.length, 32)
})

test('unsupported systems, cancel and expiry fail closed without browser fallback', async () => {
  const options = JSON.stringify(JSON.parse(fixture()).data.options)
  const unsupported = load('NativePasskeyAuthenticator', { supported: false })
  await assert.rejects(unsupported.authenticate({}, options), /unsupported/)
  for (const [code, expected] of [[1021300004, /canceled/], [1021300010, /canceled/], [1021300005, /expired/]]) {
    const fido2 = {
      PublicKeyCredentialType: { PUBLIC_KEY: 'public-key' }, UserVerificationRequirement: { REQUIRED: 'required' },
      CredentialMediationRequirement: { REQUIRED: 'required' }, authenticate: async () => { throw { code } },
    }
    await assert.rejects(load('NativePasskeyAuthenticator', { fido2 }).authenticate({}, options), expected)
  }
})


/** 实际仓库执行原生 REST 协议，仅替换网络、系统关联与 Rust 地址边界。 */
function repositoryHarness(current = { id: 7, name: 'member', is_active: true }) {
  const paths = []
  const permissionContract = load('HarmonyPermissions', { imports: {}, moduleExports: true })
  const manager = { hydrateOrigin: async () => {}, refreshIfNeeded: async () => {} }
  const transport = class {
    isAllowSelfSigned() { return false }
    setBaseUrl() {}
    setSessionToken() {}
    clearCookies() {}
    async execute(url) {
      paths.push(url)
      let body
      if (url.endsWith('/start')) body = fixture()
      else if (url.endsWith('/finish')) body = JSON.stringify({ access_token: 'synthetic-native' })
      else if (url.endsWith('/current')) body = JSON.stringify(current)
      else throw new Error('unexpected request')
      return { status: 200, body, headers: {} }
    }
  }
  const protocol = load('NativePasskeyProtocol', {})
  const repository = load('MoviePilotRepository', { imports: {
    '@kit.BasicServicesKit': basicServices,
    '@kit.ImageKit': {}, './PasskeyAuthManager': {},
    './HarmonyPlaybackProgressReporter': {}, './HarmonyPlaybackRouteResolver': {},
    '../network/NativeRcpTransport': { NativeRcpTransport: transport },
    '../bridge/RustCoreBridge': { RustCoreBridge: {
      normalizeServerAddress: value => value.replace(/\/+$/, ''),
      buildV3EndpointUrl: (base, path) => `${base}/api/v1/${path.join('/')}`,
      detectCloudflareAccessChallenge: () => ({ isChallenge: false }),
      evaluatePermissionsJson: raw => {
        const parsed = JSON.parse(raw)
        return JSON.stringify({
          discovery: parsed.discovery ?? true, search: parsed.search ?? true,
          subscribe: parsed.subscribe ?? true, manage: parsed.manage ?? false,
          admin: false, features: parsed.features ?? {},
        })
      },
    } },
    './HarmonyPermissions': permissionContract,
    './CloudflareAccessOAuthManager': { CloudflareAccessOAuthManager: { shared: () => manager } },
    './NativePasskeyProtocol': { NativePasskeyProtocol: protocol },
    './NativePasskeyAuthenticator': { NativePasskeyAuthenticator: load('NativePasskeyAuthenticator', {}) },
    '../security/NativeHuksStore': { NativeHuksStore: { shared: () => ({ loadString: async () => '', invalidateAuthWrites() {},
      async commitAuthSession(session, creds, remember, valid, committed) { if (!valid()) return false; committed(); return true } }) } },
  } })
  return { repo: new repository(), paths }
}

test('native repository commits only the current instance verified identity', async () => {
  const { repo, paths } = repositoryHarness()
  const result = await repo.loginWithNativePasskey(instance, '', async () => '{"type":"public-key","id":"local"}', () => true)
  assert.equal(result.success, true)
  assert.equal(result.permissionState.status, 'resolved')
  assert.equal(result.permissionState.permissions.search, true)
  assert.equal(repo.token, '')
  assert.equal(await repo.commitLogin(result, true, false, null, null, () => true), true)
  assert.equal(repo.token, 'synthetic-native')
  assert.equal(repo.baseUrl, instance)
  assert.equal(paths.filter(path => path.endsWith('/finish')).length, 1)
  assert.equal(paths.filter(path => path.endsWith('/current')).length, 1)
})

test('native repository rejects missing active flag or local user identity', async () => {
  for (const identity of [{ id: 7, name: 'member' }, { id: 0, name: 'member', is_active: true }, { id: 7, is_active: true }]) {
    const { repo, paths } = repositoryHarness(identity)
    const result = await repo.loginWithNativePasskey(instance, '', async () => '{"type":"public-key","id":"local"}', () => true)
    assert.equal(result.success, false)
    assert.equal(repo.token, '')
    assert.equal(paths.filter(path => path.endsWith('/finish')).length, 1)
  }
})

test('native repository ignores late system results after account or instance changes', async () => {
  for (const nextInstance of [instance, 'https://other.example']) {
    const { repo, paths } = repositoryHarness()
    const result = await repo.loginWithNativePasskey(instance, '', async () => {
      repo.configure(nextInstance, 'synthetic-new-account', 'next-member', false)
      return '{"type":"public-key","id":"local"}'
    }, () => true)
    assert.equal(result.canceled, true)
    assert.equal(repo.token, 'synthetic-new-account')
    assert.equal(repo.baseUrl, nextInstance)
    assert.equal(paths.filter(path => path.endsWith('/finish')).length, 0)
  }
})

/** 旧管理弹窗持有原代次，重登同实例或切换实例均不触发网络和系统认证器。 */
test('passkey management rejects a stale modal session before every operation', async () => {
  for (const nextInstance of [instance, 'https://other.example']) {
    const { repo, paths } = repositoryHarness()
    repo.configure(instance, 'synthetic-old-account', 'member', false)
    const generation = repo.nativePasskeySession()
    repo.configure(nextInstance, 'synthetic-new-account', 'member', false)
    paths.length = 0
    let systemCalls = 0
    await assert.rejects(repo.nativePasskeyRegistrationAvailable(generation), /session_changed/)
    await assert.rejects(repo.confirmNativePasskeyInstance(generation), /session_changed/)
    await assert.rejects(repo.fetchPasskeys(generation), /session_changed/)
    await assert.rejects(repo.registerNativePasskey('synthetic', async () => {
      systemCalls += 1
      return '{}'
    }, () => true, generation), /session_changed/)
    await assert.rejects(repo.deletePasskey(1, 'synthetic-only', generation), /session_changed/)
    assert.equal(systemCalls, 0)
    assert.equal(paths.length, 0)
  }
})

test('system diagnostics provide fixed instructions without exposing raw provider messages', () => {
  const adapter = load('NativePasskeyAuthenticator', {})
  assert.match(adapter.errorMessage('unsupported'), /HarmonyOS 6.0/)
  assert.match(adapter.errorMessage('expired'), /过期/)
  assert.match(adapter.errorMessage('invalid'), /实例/)
  assert.match(adapter.errorMessage('private-provider-response'), /域名关联/)
  assert.ok(!adapter.errorMessage('private-provider-response').includes('private-provider-response'))
})

/** 原生通行密钥探测携带当前实例地址，并区分缺域名、地址不匹配与旧后端 404 原因。 */
test('nativePasskeyRegistrationStatus maps backend reasons and 404 outdated status', async () => {
  const { repo, paths } = repositoryHarness()
  repo.configure(instance, 'synthetic-account', 'member', false)
  const generation = repo.nativePasskeySession()

  let reply = { status: 200, body: '{"success":true,"data":{"available":false,"enabled":false,"reason":"instance_url_not_configured"}}' }
  let lastQuery = null
  repo.get = async (segments, query) => {
    paths.push('/' + segments.join('/'))
    lastQuery = query
    return reply
  }

  const missing = await repo.nativePasskeyRegistrationStatus(generation)
  assert.equal(missing.available, false)
  assert.equal(missing.reason, 'instance_url_not_configured')
  assert.equal(lastQuery.platform, 'harmony')
  assert.equal(lastQuery.instance_url, instance)

  reply = { status: 200, body: '{"success":true,"data":{"available":false,"enabled":false,"reason":"instance_url_mismatch"}}' }
  const mismatch = await repo.nativePasskeyRegistrationStatus(generation)
  assert.equal(mismatch.available, false)
  assert.equal(mismatch.reason, 'instance_url_mismatch')

  reply = { status: 404, body: '{}' }
  const outdated = await repo.nativePasskeyRegistrationStatus(generation)
  assert.equal(outdated.available, false)
  assert.equal(outdated.reason, 'backend_outdated')
})

/** 管理入口只能提交当前会话原地址，普通用户和迟到响应均不得跨会话生效。 */
test('instance confirmation requires current administrator and serializes the original address', async () => {
  const { repo } = repositoryHarness()
  repo.configure(instance, 'synthetic-account', 'member', false)
  let calls = 0
  repo.postJson = async (segments, payload) => {
    calls += 1
    assert.equal(segments.join('/'), 'mfa/passkey/native/instance')
    assert.deepEqual(JSON.parse(payload), { platform: 'harmony', instance_url: instance })
    return { status: 200, body: '{"success":true,"data":{"available":true}}' }
  }
  await assert.rejects(repo.confirmNativePasskeyInstance(repo.nativePasskeySession()), /forbidden/)
  assert.equal(calls, 0)
  repo.configure(instance, 'synthetic-admin', 'admin', true)
  await repo.confirmNativePasskeyInstance(repo.nativePasskeySession())
  assert.equal(calls, 1)
  repo.postJson = async () => {
    repo.configure('https://other.example', 'synthetic-next', 'admin', true)
    return { status: 200, body: '{"success":true,"data":{"available":true}}' }
  }
  await assert.rejects(repo.confirmNativePasskeyInstance(repo.nativePasskeySession()), /session_changed/)
})
