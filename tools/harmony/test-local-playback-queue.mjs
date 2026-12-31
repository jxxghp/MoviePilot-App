/** 运行鸿蒙真实进度上报器、数据仓库与网络恢复监听，隔离系统偏好与 HTTP。 */
import { basicServices } from './playback-control-fixture.mjs'
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import vm from 'node:vm'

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
const modules = new Map()
for (const name of ['LocalPlaybackQueue', 'HarmonyPlaybackProgressReporter', 'HarmonyPlaybackRouteResolver', 'MoviePilotRepository']) {
  const file = path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api', name + '.ets')
  const compiled = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length ?? 0, 0)
  modules.set('./' + name, new vm.Script(compiled.outputText, { filename: file }))
}

const item = 'a'.repeat(32)
const source = 'b'.repeat(32) + '_auto'
const session = 'c'.repeat(32)
const local = 'MoviePilot Local'
const accepted = { status: 200, body: '{"success":true,"data":{"reported":true}}' }
const stale = { status: 200, body: '{"success":true,"data":{"reported":false}}' }

/** 为每次模拟启动建立独立单例，可跨启动保留同一份偏好数据。 */
function harness(disk = new Map()) {
  const entries = new Map()
  const requests = []
  const events = {}
  const state = { response: { status: 503, body: '' }, revision: 0, member: '41' }
  const store = {
    loadUsagePreference: async key => disk.get(key) || '',
    saveUsagePreference: async (key, value) => disk.set(key, value),
  }
  const native = {
    '@kit.BasicServicesKit': basicServices,
    '@kit.ArkTS': { util: { TextEncoder: class {
      /** 模拟设备的 UTF-8 编码。 */
      encodeInto(text) { return Buffer.from(text) }
    } } },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd: () => {
      const hash = createHash('sha256')
      return { updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) }
    } } },
    '../security/NativeHuksStore': { NativeHuksStore: { shared: () => store } },
    '../bridge/RustCoreBridge': { RustCoreBridge: {
      normalizeServerAddress: value => value, normalizePendingPlaybackStops: value => value,
      buildV3EndpointUrl: (base, paths) => base + '/' + paths.join('/'),
    } },
    '@kit.NetworkKit': { connection: { createNetConnection: () => ({
      on: (name, handler) => { events[name] = handler }, register: () => {},
    }) } },
  }
  for (const [name, script] of modules) {
    const exports = {}
    script.runInNewContext({ exports, canIUse: () => !state.noDigest, require: id => native[id] || entries.get(id) || {},
      setTimeout, clearTimeout, AppStorage: {
        get: () => state.revision, setOrCreate: (_, value) => { state.revision = value },
      } })
    entries.set(name, exports)
  }
  const reporter = entries.get('./HarmonyPlaybackProgressReporter').HarmonyPlaybackProgressReporter.shared()
  reporter.ensureClientId = async () => 'fixture-device'
  const repo = Object.create(entries.get('./MoviePilotRepository').MoviePilotRepository.prototype)
  repo.nativePasskeySessionGeneration = 1
  repo.baseUrl = 'https://first.invalid/mp'
  repo.token = 'private-credential'
  repo.agentAccountID = () => state.member
  repo.transport = { execute: async (url, method, token, body) => {
    requests.push({ url, token, ...JSON.parse(body) })
    return typeof state.response === 'function' ? await state.response() : state.response
  } }
  repo.get = async () => { requests.push({ manifest: true }); return { status: 404 } }
  const report = (seq, position = 42, status = 'playing', id = session, server = local, version = source) =>
    reporter.enqueueDecision(repo, item, server, version,
      { should_report: true, state: status, seq, position_ms: position, is_paused: status === 'paused' },
      id, 120000)
  const pending = () => reporter.localQueue.update(repo.accountStorageScope())
  return { repo, report, reporter, disk, events, pending, state, requests }
}

test('失联期间按序合并进度，冷启动在清单创建新会话前上传原会话最终位置', async () => {
  const h = harness()
  h.report(1, 15000)
  h.report(3, 45000, 'paused')
  h.report(2, 30000)
  await h.reporter.localTail
  assert.equal((await h.pending())[0].position, 45000)
  h.report(4, 47000, 'stopped')
  h.report(5, 0)
  await h.reporter.localTail
  assert.equal((await h.pending()).length, 1)
  assert.doesNotMatch(JSON.stringify([...h.disk]), /private-credential|first\.invalid|https?:|fixture-device/)
  const next = harness(h.disk)
  next.state.response = accepted
  await next.repo.fetchVideoStreamInfo(item, local)
  assert.deepEqual(next.requests.map(r => r.manifest ? 'manifest' : r.state), ['stopped', 'manifest'])
  const r = next.requests[0]
  assert.deepEqual([r.play_session_id, r.media_source_id, r.seq, r.position_ms], [session, source, 4, 47000])
  assert.equal((await next.pending()).length, 0)
  assert.equal(next.state.revision, 1)
})

test('仅恢复对应实例成员，reported=false 为终态且不伪造成功通知', async () => {
  const h = harness()
  h.report(1, 33000, 'paused')
  await h.reporter.localTail
  const next = harness(h.disk)
  next.state.member = '42'
  next.repo.resumeLocalProgress()
  await next.reporter.localTail
  next.state.member = '41'
  const origin = next.repo.baseUrl
  next.repo.baseUrl = 'https://other.invalid'
  next.events.netAvailable()
  await next.reporter.localTail
  assert.equal(next.requests.length, 0)
  next.repo.baseUrl = origin
  next.state.response = stale
  next.events.netAvailable()
  await next.reporter.localTail
  next.events.netAvailable()
  await next.reporter.localTail
  assert.equal(next.requests.length, 1)
  assert.equal(next.requests[0].state, 'paused')
  assert.equal((await next.pending()).length, 0)
  assert.equal(next.state.revision, 0)
})

test('慢请求期间先保存退出进度，旧回执不能删除更新的 stopped', async () => {
  const h = harness()
  let complete
  let notify
  const started = new Promise(resolve => { notify = resolve })
  h.state.response = () => new Promise(resolve => { complete = resolve; notify() })
  h.report(1, 1000)
  await started
  h.report(2, 2000, 'stopped')
  assert.equal((await h.pending())[0].state, 'stopped')
  h.state.response = { status: 503 }
  complete(accepted)
  await h.reporter.localTail
  assert.equal((await h.pending())[0].seq, 2)
  h.state.response = accepted
  await h.reporter.flushLocalProgress(h.repo)
  assert.equal((await h.pending()).length, 0)
})

test('明确标记已看和清零均取消旧进度，服务端未确认时仍保留', async () => {
  for (const played of [true, false]) {
    const h = harness()
    h.report(1)
    await h.reporter.localTail
    h.repo.postJson = async () => ({ status: 200, body: '{"success":false}' })
    await h.repo.setMediaServerPlayed(local, item, played)
    assert.equal((await h.pending()).length, 1)
    h.repo.postJson = async () => ({ status: 200, body: JSON.stringify({ success: true, data: played }) })
    assert.equal((await h.repo.setMediaServerPlayed(local, item, played)).success, true)
    assert.equal((await h.pending()).length, 0)
  }
})

test('拒绝无会话和路径字段，清理过期及超量记录，保留第三方终态补报', async () => {
  const h = harness()
  h.report(0, 42, 'playing', '')
  h.report(0, 42, 'playing', session, local, 'https://external.invalid/?token=private')
  assert.equal((await h.pending()).length, 0)
  const scope = h.repo.accountStorageScope()
  for (let i = 0; i < 34; i++) {
    await h.reporter.localQueue.update(scope, { item, source, session: i.toString(16).padStart(32, '0'), state: 'paused',
      paused: true, duration: 42000, seq: 1, position: i, updated: Date.now() - 1000 + i })
  }
  const queue = await h.pending()
  assert.equal(queue.length, 30)
  assert.equal(queue[0].position, 33)
  const key = [...h.disk.keys()][0]
  h.disk.set(key, JSON.stringify([{ ...queue[0], updated: Date.now() - 8 * 86400000 }]))
  assert.equal((await h.pending()).length, 0)
  h.report(1, 1234, 'stopped', 'external-session', 'third-party')
  await h.reporter.serialTail
  h.state.response = { status: 204 }
  h.reporter.flushPendingStops(h.repo)
  await h.reporter.serialTail
  assert.equal(h.requests.filter(r => r.server === 'third-party').length, 2)
  assert.equal(h.state.revision, 1)
})


test('缺少摘要能力时仍可在当前进程恢复播放进度，原始地址不落盘', async () => {
  const h = harness()
  h.state.noDigest = true
  h.report(4, 13200)
  await h.reporter.localTail
  assert.equal(h.disk.size, 0)
  assert.equal((await h.pending()).length, 1)
  h.state.response = accepted
  await h.reporter.flushLocalProgress(h.repo)
  assert.equal(h.requests.length, 2)
  assert.equal((await h.pending()).length, 0)
  assert.equal(h.disk.size, 0)
})
