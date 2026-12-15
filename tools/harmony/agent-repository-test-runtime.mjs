/** 复用既有真实 Repository/Transport 运行器，供目录解析和页面组合测试共享系统 HTTP ABI。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import { controlledTimers, root, historyUtil, cryptoFramework } from './agent-conversation-test-runtime.mjs'

const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'ets/build-tools/ets-loader/node_modules/typescript',
].map(relative => path.join(sdk, relative))).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)
const api = 'harmony/commons/core_rust_bridge/src/main/ets/api/'
const compiled = new Map()

/** 转译完整生产模块，不从源码复制或重写被测方法。 */
function compile(relative) {
  if (!compiled.has(relative)) {
    const result = ts.transpileModule(fs.readFileSync(path.join(root, relative), 'utf8'), {
      compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
    })
    assert.equal(result.diagnostics?.length ?? 0, 0, relative)
    compiled.set(relative, result.outputText)
  }
  return compiled.get(relative)
}

/** 创建真实仓库和传输实例，HTTP 请求与响应顺序由测试控制。 */
export function agentRepositoryRuntime({ actualController = false, applicationForeground = true } = {}) {
  const modules = new Map(), clients = [], controllers = [], storage = new Map(), timers = controlledTimers()
  const base = 'https://synthetic.invalid/instance', token = 'synthetic-session'
  const rust = {
    normalizeServerAddress: value => value.replace(/\/+$/, ''),
    buildV3EndpointUrl(origin, parts, query = {}, trailingSlash = false) {
      const search = new URLSearchParams(query).toString()
      const route = origin + '/api/v1/' + parts.map(encodeURIComponent).join('/')
      return route + (trailingSlash ? '/' : '') + (search ? '?' + search : '')
    },
    serverAddressContains: (origin, url) => url === origin || url.startsWith(`${origin}/`),
    classifyAuthStatus: status => status === 401 ? 'logout' : 'forbidden',
  }
  const http = { RequestMethod: { GET: 'GET', POST: 'POST', PUT: 'PUT', DELETE: 'DELETE' },
    HttpDataType: { STRING: 'STRING' }, createHttp() {
      let resolve, reject
      const result = new Promise((yes, no) => { resolve = yes; reject = no })
      const listeners = new Map()
      const client = { destroys: 0, resolve, reject, listeners,
        request(url, options) { this.url = url; this.options = options; return result },
        requestInStream(url, options) { this.url = url; this.options = options; return result },
        on(name, listener) { listeners.set(name, listener) }, off(name) { listeners.delete(name) },
        emit(name, value) { listeners.get(name)?.(value) }, destroy() { this.destroys++ },
      }
      clients.push(client)
      return client
    } }
  const util = { TextDecoder: { create() {
    const decoder = new TextDecoder()
    return { decodeToString: (bytes, options) => decoder.decode(bytes, options) }
  } }, ...historyUtil }
  /** 仅记录构造和撤销次数；需要组合行为时改为加载真实 Controller。 */
  class Controller {
    /** 保存真实仓库边界及构造时的认证归属。 */
    constructor(service) { this.service = service; this.scopeID = service.agentConversationScopeID(); this.disposals = 0; controllers.push(this) }
    /** 记录撤销，供认证变更回归核对缓存回收。 */
    dispose() { this.disposals++ }
    /** 保留正式仓库创建控制器时的前台资格注入边界。 */
    setApplicationForeground(active) { this.applicationForeground = active }
  }
  const stubs = {
    '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.NetworkKit': { http }, '@kit.ArkTS': { util }, '@kit.ImageKit': {}, '@kit.CoreFileKit': { fileIo: {} },
    '../bridge/RustCoreBridge': { RustCoreBridge: rust },
    '../security/NativeHuksStore': { NativeHuksStore: { shared: () => ({ invalidateAuthWrites() {} }) } },
    './CloudflareAccessOAuthManager': { CloudflareAccessOAuthManager: { shared: () => ({ hydrateOrigin: async () => {} }) } },
  }
  if (!actualController) stubs['./AgentConversationController'] = { AgentConversationController: Controller }
  const actual = new Set(['AgentHistoryProtocol', 'AgentHistoryRecovery', 'AgentConversationModel', 'AgentConversationAdapter', 'AgentConversationCallbacks',
    'AgentConversationController', 'NativeRcpTransport', 'NativeSseParser'])
  /** 仅实际模块白名单执行递归导入，其余不参与此边界的系统依赖为空。 */
  function load(relative) {
    if (modules.has(relative)) return modules.get(relative)
    const exports = {}; modules.set(relative, exports)
    vm.runInNewContext(compile(relative), { exports, Uint8Array, ArrayBuffer,
      canIUse: name => name === 'SystemCapability.Security.CryptoFramework.MessageDigest',
      setTimeout: timers.setTimeout, clearTimeout: timers.clearTimeout,
      AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) },
      require(name) {
        if (stubs[name]) return stubs[name]
        const filename = path.basename(name)
        if (actual.has(filename)) return load(path.relative(root, path.resolve(root, path.dirname(relative), `${name}.ets`)))
        return {}
      },
    }, { filename: relative })
    return exports
  }
  const { MoviePilotRepository } = load(`${api}MoviePilotRepository.ets`)
  const repo = new MoviePilotRepository()
  repo.configure(base, token, 'synthetic-user', false)
  if (applicationForeground) repo.setAgentApplicationForeground({}, true)
  return { repo, clients, controllers, base, token, timers, ...load(`${api}AgentConversationModel.ets`) }
}
