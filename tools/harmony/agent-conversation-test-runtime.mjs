/** 共享测试运行器只替换系统 ABI；所有消息、校验、回调和 SSE 逻辑来自实际 ArkTS。 */
import assert from 'node:assert/strict'
import { createHash, randomUUID } from 'node:crypto'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'

export const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'ets/build-tools/ets-loader/node_modules/typescript',
].map(relative => path.join(sdk, relative))).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)
const compiled = new Map()

/** 仅适配 SDK 的字节编码、随机 UUID 和 SHA-256 系统接口。 */
export const historyUtil = { generateRandomUUID: randomUUID, TextEncoder: class {
  /** 按 ArkTS 的单参数接口返回完整 UTF-8 数组。 */
  encodeInto(text) { return new TextEncoder().encode(text) }
} }

/** 计算真实 SHA-256，协议摘要输入由生产模块决定。 */
export const cryptoFramework = {
  /** 每次生成独立摘要计算器。 */
  createMd(algorithm) {
    assert.equal(algorithm, 'SHA256')
    const hash = createHash('sha256')
    const update = ({ data }) => hash.update(data)
    const digest = () => ({ data: hash.digest() })
    return { updateSync: update, digestSync: digest,
      update: async input => { update(input) }, digest: async () => digest() }
  },
}

/** 保留真实回调的单次时钟；测试显式放行下一轮，不以零间隔循环或真实睡眠推测请求顺序。 */
export function controlledTimers() {
  const pending = new Map()
  let sequence = 0
  return {
    /** 记录指定延时和原始回调，不启动宿主机计时器。 */
    setTimeout(callback, delay) { const id = ++sequence; pending.set(id, { callback, delay }); return id },
    /** 撤销指定等待，模拟系统 clearTimeout 的单次取消语义。 */
    clearTimeout(id) { pending.delete(id) },
    /** 只统计尚未放行的等待，便于证明没有重复调度或遗留计时器。 */
    get size() { return pending.size },
    /** 先移除一次任务再调用真实生产回调，下一轮必须由控制器自行登记。 */
    runNext() {
      const next = pending.entries().next().value
      assert.ok(next, '没有可放行的后台确认计时器')
      const [id, task] = next
      assert.equal(task.delay, 2000)
      pending.delete(id)
      task.callback()
    },
  }
}

/** 对实际源码做 SDK 转译，不提取或重写生产方法体。 */
export function compileArkts(file) {
  if (!compiled.has(file)) {
    compiled.set(file, compileArktsSource(fs.readFileSync(file, 'utf8'), file))
  }
  return compiled.get(file)
}

/** 使用同一 SDK 转译测试所需的 ArkTS 源码。 */
export function compileArktsSource(source, file) {
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0, file)
  return result.outputText
}

/** 每个测试有独立模块与原生网络状态，避免单例或全局会话污染。 */
export function conversationRuntime({ digestAvailable = true, digestApi = cryptoFramework } = {}) {
  const modules = new Map(), clients = [], timers = controlledTimers()
  const http = { RequestMethod: { POST: 'POST' }, createHttp() {
    let resolve, reject
    const completion = new Promise((yes, no) => { resolve = yes; reject = no })
    const listeners = new Map()
    const client = {
      completion, resolve, reject, listeners, destroys: 0,
      requestInStream(url, options) { this.url = url; this.options = options; return completion },
      on(name, listener) { listeners.set(name, listener) },
      off(name) { listeners.delete(name) },
      emit(name, value) { listeners.get(name)?.(value) },
      destroy() { this.destroys++ },
    }
    clients.push(client)
    return client
  } }
  const util = { ...historyUtil, TextDecoder: { create() {
    const decoder = new TextDecoder()
    return { decodeToString: (bytes, options) => decoder.decode(bytes, options) }
  } } }
  const rust = {
    serverAddressContains: (base, url) => url === base || url.startsWith(`${base}/`),
    mergeCfAccessCookie: (cookie, token) => `${cookie ? `${cookie}; ` : ''}CF_Authorization=${token}`,
    classifyAuthStatus: (code, body) => code === 401 || code === 403 && body.includes('token expired')
      ? 'logout' : 'forbidden',
  }
  /** 导入每一份真实依赖；允许替换的边界明确枚举。 */
  function load(relative) {
    const file = path.resolve(root, relative)
    if (modules.has(file)) return modules.get(file)
    const exports = {}
    modules.set(file, exports)
    vm.runInNewContext(compileArkts(file), { exports, Uint8Array, ArrayBuffer, console,
      canIUse: name => name === 'SystemCapability.Security.CryptoFramework.MessageDigest' && digestAvailable,
      setTimeout: timers.setTimeout, clearTimeout: timers.clearTimeout,
      require(name) {
        // SSE 只走 NetworkKit，误入 PATCH 通道应直接暴露。
        if (name === '@kit.RemoteCommunicationKit') return { rcp: {} }
        if (name === '@kit.NetworkKit') return { http }
        if (name === '@kit.CoreFileKit') return { fileIo: {} }
        if (name === '@kit.CryptoArchitectureKit') return { cryptoFramework: digestApi }
        if (name === '@kit.ArkTS') return { util }
        if (name === '../bridge/RustCoreBridge') return { RustCoreBridge: rust }
        assert.ok(name.startsWith('.'), `未声明的测试替身 ${name}`)
        const target = path.resolve(path.dirname(file), `${name}.ets`)
        assert.ok(target.startsWith(`${root}/harmony/commons/core_rust_bridge/`))
        return load(path.relative(root, target))
      },
    }, { filename: file })
    return exports
  }
  const api = 'harmony/commons/core_rust_bridge/src/main/ets/api/'
  return { load, clients, timers,
    ...load(`${api}AgentHistoryProtocol.ets`),
    ...load(`${api}AgentConversationModel.ets`),
    ...load(`${api}AgentConversationAdapter.ets`),
    ...load(`${api}AgentConversationCallbacks.ets`),
    ...load('harmony/commons/core_rust_bridge/src/main/ets/network/NativeRcpTransport.ets'),
  }
}

/** 消除 VM realm 的对象原型差异，保留所有业务值和空集合。 */
export function plain(value) { return JSON.parse(JSON.stringify(value)) }

/** 黄金夹具与后端 exclude_none 的相同比较规则；合法 null 的保真另有 codec 回归。 */
export function normalized(value) {
  if (Array.isArray(value)) return value.map(normalized)
  if (value && typeof value === 'object') return Object.fromEntries(
    Object.entries(value).filter(([, item]) => item !== null && item !== undefined)
      .map(([key, item]) => [key, normalized(item)]))
  return value
}
