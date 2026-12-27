/** 运行原盘菜单解码、原生会话及真实的遥控器和触控方法。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
    path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
  ]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)
const base = path.join(root, 'harmony/commons/media_player/src/main/ets')
const session = fs.readFileSync(path.join(base, 'DiscMenuSession.ets'), 'utf8')
const view = fs.readFileSync(path.join(base, 'DiscMenuView.ets'), 'utf8')
const player = fs.readFileSync(path.join(base, 'NativeMediaPlayerView.ets'), 'utf8')
const library = fs.readFileSync(path.join(root, 'harmony/features/library/src/main/ets/BluRaySheet.ets'), 'utf8')

/** 只摘取不含声明式构建器的组件方法，按原样执行与状态机关联的代码。 */
function methods(text, start, end) {
  const i = text.indexOf(start)
  const j = text.indexOf(end, i)
  assert.ok(i >= 0 && j > i)
  return text.slice(i, j)
}

const code = session + '\nexport class Menu {\n' + methods(view, '  aboutToAppear()', '  /** 用系统全屏模态') +
  '}\nexport class Player {\n' + methods(player, '  private beginDiscMenu()', '  /** 只有同一张光盘') +
  '}\nexport class Sheet {\n' + methods(library, '  private async loadDiscMenu()', '  /** 与远程 ISO') + '}'
const compiled = ts.transpileModule(code, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)

const tick = () => new Promise(resolve => setImmediate(resolve))
const packed = bytes => Buffer.from(bytes).toString('base64')
const picture = JSON.stringify({ status: 'menu', session: 'm1', width: 2, height: 1,
  pixels: packed([1, 0, 10, 20, 30, 40, 1, 0, 1, 2, 3, 255]) })

/** 模拟系统输入、像素存储和异步原盘内核，保留真实的坐标换算、解压和回收逻辑。 */
function harness() {
  const keys = [], frames = [], exits = [], timers = new Set(), files = []
  const api = {
    discMenuKey: async (...args) => { keys.push(args); return picture },
    openLocalDiscMenu: async (...args) => { files.push(args); return picture },
  }
  const image = {
    PixelMapFormat: { RGBA_8888: 3 }, AlphaType: { UNPREMUL: 3 },
    createPixelMap: async (bytes, options) => {
      const frame = { bytes, options, releases: 0, release: async () => { frame.releases++ } }
      frames.push(frame)
      return frame
    },
  }
  const exports = {}
  const KeyCode = new Proxy({}, { get: (_, prop) => prop })
  vm.runInNewContext(compiled.outputText, {
    exports, KeyCode, KeyType: { Down: 0 },
    setTimeout: cb => { timers.add(cb); return cb }, clearTimeout: cb => timers.delete(cb),
    fileIo: { OpenMode: { READ_ONLY: 1, NONBLOCK: 2 }, open: async () => ({ fd: 10 }),
      stat: async () => ({ isDirectory: () => true }), close: async file => files.push(['close', file.fd]) },
    require: () => ({
      image, RustCoreBridge: api,
      util: { Base64Helper: class {
        /** 模拟标准 Base64 读取。 */
        decodeSync(value) { return Buffer.from(value, 'base64') }
      } },
    }),
  })
  const menu = Object.assign(new exports.Menu(), { loadMenu: async () => picture,
    onExit: (...args) => exits.push(args), viewWidth: 400, viewHeight: 400 })
  return { ...exports, api, menu, keys, frames, exits, timers, files }
}

test('RLE 跨行、透明度、小端计数与完整画面校验', () => {
  const { decodeDiscMenu, discMenuPoint } = harness()
  const bytes = new Uint8Array(decodeDiscMenu(128, 2, packed([0, 1, 1, 2, 3, 4])))
  assert.equal(bytes.length, 1024)
  assert.deepEqual([...bytes.slice(-4)], [1, 2, 3, 4])
  for (const [w, h, raw] of [[1, 1, [0, 0]], [1, 1, [0, 0, 0, 0, 0, 0]], [2, 1, [1, 0, 1, 2, 3, 4]],
    [1, 1, [2, 0, 0, 0, 0, 0]], [1921, 1, []], [1, 1081, []], [0, 2, []], [2.5, 1, []]]) {
    assert.throws(() => decodeDiscMenu(w, h, packed(raw)))
  }
  assert.deepEqual([...discMenuPoint(50, 25, 200, 50, 100, 50)], [0, 25])
  assert.deepEqual([...discMenuPoint(49, 25, 200, 50, 100, 50)], [])
})

test('按键和点击不会穿透菜单，黑边无效，返回时只释放一次', async () => {
  const { menu, frames, exits, keys, timers } = harness()
  menu.aboutToAppear()
  await tick()
  assert.deepEqual([...new Uint8Array(frames[0].bytes)], [10, 20, 30, 40, 1, 2, 3, 255])
  assert.deepEqual(keys, [])
  menu.click(0, 99)
  menu.click(390, 110)
  await tick()
  assert.deepEqual(keys, [['m1', 'click', 1, 0]])
  let blocked = 0
  for (const key of ['DPAD_DOWN', 'DPAD_LEFT', 'DPAD_RIGHT', 'DPAD_UP', 'DPAD_CENTER', 'MENU', 'BACK']) {
    menu.input({ keyCode: 'KEYCODE_' + key, type: 0, stopPropagation: () => blocked++ })
    await tick()
  }
  menu.aboutToDisappear()
  assert.equal(blocked, 7)
  assert.deepEqual(keys.map(k => k[1]), ['click', 'down', 'left', 'right', 'up', 'enter', 'top', 'close'])
  assert.deepEqual(exits, [[-1, '']])
  assert.ok(frames.every(frame => frame.releases === 1))
  assert.equal(timers.size, 0)
})

test('打开超时及组件销毁后才到达的原生会话会回收，不跳转标题', async () => {
  for (const timeout of [false, true]) {
    const { menu, exits, keys, timers, frames } = harness()
    let complete
    menu.loadMenu = () => new Promise(resolve => { complete = resolve })
    menu.aboutToAppear()
    if (timeout) [...timers][0]()
    menu.aboutToDisappear()
    complete(picture)
    await tick()
    assert.deepEqual(keys, [['m1', 'close', 0, 0]])
    assert.equal(frames.length, 0)
    assert.equal(exits.length, Number(timeout))
    assert.equal(timers.size, 0)
  }
})

test('输入串行化，选择标题后原生端已关闭，不再发送多余命令', async () => {
  const { menu, api, exits } = harness()
  let clicks = 0
  let complete
  api.discMenuKey = () => { clicks++; return new Promise(resolve => { complete = resolve }) }
  menu.aboutToAppear()
  await tick()
  menu.click(0, 100)
  menu.click(0, 100)
  complete('{"status":"title","playlist":0}')
  await tick()
  menu.aboutToDisappear()
  assert.equal(clicks, 1)
  assert.deepEqual(exits, [[0, '']])
})

test('损坏菜单会回收会话，无法执行的菜单可返回手动选片', async () => {
  for (const bad of [true, false]) {
    const { menu, exits, keys } = harness()
    menu.loadMenu = async () => bad ? JSON.stringify({ ...JSON.parse(picture), pixels: '' }) :
      '{"status":"failed","code":"bdj"}'
    menu.aboutToAppear()
    await tick()
    assert.equal(keys.length, Number(bad))
    assert.equal(exits[0][0], -1)
    assert.match(exits[0][1], /选择标题/)
  }
})

test('退出菜单保留原来的暂停状态，换片或销毁后不恢复旧播放器', async () => {
  const { Player } = harness()
  for (const playing of [true, false]) {
    const transitions = []
    const player = Object.assign(new Player(), { videoLoadGeneration: 1, remoteSource: {}, discMainId: 1,
      isPlaying: playing, remoteDiscTitles: [{ id: 4 }], clearControlsAutoHideTimer() {}, resetControlsAutoHideTimer() {},
      setVideoPlaying(next) { transitions.push(next); this.isPlaying = next },
      async changeDiscTitle(id, resume) { transitions.push([id, resume]); this.videoLoadGeneration++ } })
    player.beginDiscMenu()
    player.finishDiscMenu(-1, '')
    assert.deepEqual(transitions, playing ? [false, true] : [])
    player.beginDiscMenu()
    player.finishDiscMenu(4, '')
    await tick()
    assert.deepEqual(transitions.at(-1), [4, playing])
  }
})

test('本地光盘只传输授权文件描述符，标题必须来自原有列表', async () => {
  const { Sheet, files } = harness()
  const sheet = Object.assign(new Sheet(), { generation: 1, source: { isDirectory: true, uri: 'fixture' },
    playlists: [{ id: 4 }], showDiscMenu: true, play: async title => files.push(title.id) })
  assert.equal(await sheet.loadDiscMenu(), picture)
  assert.deepEqual(files, [[10, true], ['close', 10]])
  sheet.finishDiscMenu(9, '')
  assert.equal(files.length, 2)
  sheet.showDiscMenu = true
  sheet.finishDiscMenu(4, '')
  assert.equal(files.at(-1), 4)
})

test('远程菜单仅重用已识别 ISO 的原始 Range 读取器，不向原生菜单传地址或请求头', async () => {
  const file = path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/bridge/RustCoreBridge.ets')
  const bridge = fs.readFileSync(file, 'utf8')
  const source = fs.readFileSync(path.join(base, 'RemotePlaybackSource.ets'), 'utf8').replace(/^import .*$/gm, '')
  const script = ts.transpileModule(bridge + '\n' + source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(script.diagnostics?.length ?? 0, 0)
  const exports = {}
  vm.runInNewContext(script.outputText, { exports, require: () => ({ default: {} }) })
  const { RustCoreBridge, RemotePlaybackSource } = exports
  const reads = []
  const disc = new RemotePlaybackSource('https://example.invalid/movie.iso', { 'X-Test': 'synthetic' })
  disc.read = async (...args) => { reads.push(args); return new ArrayBuffer(0) }
  await assert.rejects(disc.openDiscMenu())
  Object.assign(disc, { mainPlaylistId: 0, total: 64000, token: 'fixture' })
  await assert.rejects(disc.openDiscMenu())
  RustCoreBridge.bindNativeModule({
    openRemoteDiscMenu: async (...args) => {
      assert.equal(args.length, 2)
      assert.equal(args[0], 64000)
      await args[1]('0-4095')
      return picture
    },
    discMenuKey: async () => '{"status":"closed"}',
  })
  assert.equal(await disc.openDiscMenu(), picture)
  assert.deepEqual(reads, [['https://example.invalid/movie.iso', '0-4095']])
  disc.closed = true
  await assert.rejects(disc.openDiscMenu())
})
