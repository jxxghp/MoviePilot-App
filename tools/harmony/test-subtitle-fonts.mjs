import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import vm from 'node:vm'
import { compileArkts, cryptoFramework, historyUtil, plain, root } from './agent-conversation-test-runtime.mjs'

const source = path.join(root, 'harmony/commons/design_system/src/main/ets/store/HarmonySubtitleFonts.ets')
const builtin = 'HarmonyOS Sans'
const signatures = { ttf: [0, 1, 0, 0], otf: Array.from(Buffer.from('OTTO')), ttc: Array.from(Buffer.from('ttcf')) }

/** 用真实文件操作模拟系统 URI、短读短写与字体引擎边界。 */
function harness(t, apiVersion = 26) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'mp-font-'))
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
  const context = { filesDir: directory }
  const library = path.join(directory, 'subtitle-fonts')
  const fonts = [], failure = { renameManifest: false, accessThrows: false }
  const openMode = { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 }
  const io = {
    OpenMode: openMode,
    /** 旧版 API 可用错误码表示文件不存在。 */
    async access(file) {
      if (failure.accessThrows && !fs.existsSync(file)) throw { code: 13900002 }
      return fs.existsSync(file)
    },
    mkdir: async file => fs.mkdirSync(file),
    listFile: async file => fs.readdirSync(file),
    unlink: async file => fs.unlinkSync(file),
    fsync: async fd => fs.fsyncSync(fd),
    close: async file => fs.closeSync(file.fd),
    /** 模拟选中文档 URI 和应用目录路径使用同一文件接口。 */
    async open(file, mode) {
      return { fd: fs.openSync(file.replace(/^file:\/\//, ''), mode === openMode.READ_ONLY ? 'r' : 'w') }
    },
    stat: async file => typeof file === 'number' ? fs.fstatSync(file) : fs.statSync(file),
    read: async (fd, buffer) => fs.readSync(fd, Buffer.from(buffer), 0, Math.min(3, buffer.byteLength)),
    write: async (fd, buffer) => fs.writeSync(fd, Buffer.from(buffer), 0, Math.min(7, buffer.byteLength)),
    /** 可在清单替换点复现落盘错误。 */
    async rename(from, to) {
      if (failure.renameManifest && to.endsWith('/library.json')) throw new Error('manifest rename failed')
      fs.renameSync(from, to)
    },
    /** 保留生产代码使用的系统错误码。 */
    readTextSync(file) {
      try { return fs.readFileSync(file, 'utf8') } catch (error) {
        if (error.code === 'ENOENT') throw { code: 13900002 }
        throw error
      }
    },
  }
  /** 测试字族名与系统引擎接受情况来自夹具内容，字节校验仍走生产代码。 */
  const family = file => {
    const name = fs.readFileSync(file.replace(/^file:\/\//, '')).subarray(4).toString()
    assert.match(name, /^Fixture [A-Za-z]+$/)
    return name
  }
  /** 记录真实加载顺序和 API 选择，并模拟引擎拒绝损坏内容。 */
  const register = (method, name, file, index) => { family(file); fonts.push({ method, name, index }) }
  const collection = {
    loadFontWithCheck: async (name, file, index) => register('checked', name, file, index),
    loadFont: async (name, file) => register('async', name, file),
    loadFontSync: (name, file) => register('sync', name, file),
  }
  /** 每个测试有独立的模块状态，等效于重启后只从清单恢复。 */
  function load() {
    const exports = {}
    const platform = {
      '@kit.ArkGraphics2D': { drawing: { Typeface: { makeFromFile: file => ({ getFamilyName: () => family(file) }) } },
        text: { FontCollection: { getGlobalInstance: () => collection } } },
      '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: apiVersion } },
      '@kit.CoreFileKit': { fileIo: io, fileUri: { FileUri: class {
        /** 从系统 URI 返回经过解码的原始文件名。 */
        constructor(uri) { this.name = decodeURIComponent(path.basename(uri)) }
      } } },
      '@kit.CryptoArchitectureKit': { cryptoFramework },
      '@kit.ArkTS': { util: historyUtil },
    }
    vm.runInNewContext(compileArkts(source), { exports, require: name => platform[name] }, { filename: source })
    return exports.HarmonySubtitleFonts
  }
  /** 写入足以区分容器头和字体引擎阶段的最小字节夹具。 */
  function fixture(name, extension = 'ttf', sample = `Fixture ${name}`) {
    const file = path.join(directory, `${name}.${extension}`)
    const data = Buffer.concat([Buffer.from(signatures[extension]), Buffer.from(sample)])
    fs.writeFileSync(file, data)
    const id = createHash('sha256').update(data).digest('hex')
    return { uri: `file://${file}`, file, data, id, alias: `mp_subtitle_${id}`, target: path.join(library, `${id}.${extension}`) }
  }
  return { api: load(), load, context, library, fixture, fonts, failure }
}

test('短读短写保留完整字体，串行提交、排序、停用、恢复和去重', async t => {
  const { api, context, fixture, load, fonts, failure } = harness(t)
  const a = fixture('Alpha')
  const b = fixture('Beta', 'otf')
  failure.accessThrows = true
  assert.deepEqual(plain(api.state(context)), { enabled: false, fonts: [] })
  await Promise.all([api.importFont(context, a.uri), api.importFont(context, b.uri)])
  assert.deepEqual(fs.readFileSync(a.target), a.data)
  assert.deepEqual(fs.readFileSync(b.target), b.data)
  assert.deepEqual(Array.from(api.state(context).fonts, item => item.id), [a.id, b.id])
  assert.equal(await api.playbackFamilies(context), [a.alias, b.alias, builtin].join(','))
  await api.move(context, b.id, -1)
  await api.setEnabled(context, false)
  const restarted = load()
  assert.equal(await restarted.playbackFamilies(context), builtin)
  fs.unlinkSync(a.target)
  const restored = await restarted.importFont(context, a.uri)
  assert.deepEqual(fs.readFileSync(a.target), a.data)
  assert.deepEqual(Array.from(restored.fonts, item => item.id), [b.id, a.id])
  assert.equal(restored.enabled, true)
  assert.equal(await restarted.playbackFamilies(context), [b.alias, a.alias, builtin].join(','))
  assert.deepEqual(fonts.map(entry => entry.name), [a.alias, b.alias, b.alias, a.alias])
  await restarted.remove(context, b.id)
  await restarted.remove(context, a.id)
  assert.equal(fs.existsSync(a.target) || fs.existsSync(b.target), false)
  assert.deepEqual(plain(restarted.state(context)), { enabled: false, fonts: [] })
})

test('无效、超限及提交失败均保留旧清单并回收未登记拷贝', async t => {
  const { api, context, fixture, library, failure } = harness(t)
  const a = fixture('Alpha')
  const bad = fixture('Invalid', 'otf', 'broken format')
  const oversized = fixture('Oversized')
  fs.truncateSync(oversized.file, 32 * 1024 * 1024 + 1)
  await api.importFont(context, a.uri)
  await assert.rejects(api.importFont(context, bad.uri))
  await assert.rejects(api.importFont(context, oversized.uri), /容量上限/)
  const b = fixture('Beta')
  failure.renameManifest = true
  await assert.rejects(api.importFont(context, b.uri), /manifest rename failed/)
  assert.deepEqual(fs.readdirSync(library).sort(), [path.basename(a.target), 'library.json'].sort())
  assert.deepEqual(Array.from(api.state(context).fonts, item => item.id), [a.id])
  failure.renameManifest = false
  assert.equal((await api.importFont(context, b.uri)).fonts.length, 2)
})

test('缺失和等长损坏的优先字体让播放器继续尝试可用字体', async t => {
  const { api, context, fixture, load } = harness(t)
  const a = fixture('Alpha')
  const b = fixture('Beta')
  const c = fixture('Gamma')
  await api.importFont(context, a.uri)
  await api.importFont(context, b.uri)
  await api.importFont(context, c.uri)
  fs.unlinkSync(a.target)
  fs.writeFileSync(b.target, Buffer.alloc(b.data.length))
  assert.equal(await load().playbackFamilies(context), [c.alias, builtin].join(','))
})

test('旧系统使用可用的 TTF/OTF 接口，新系统选择 TTC 的第一张字体', async t => {
  for (const [version, method] of [[12, 'sync'], [18, 'async'], [23, 'checked']]) {
    const { api, context, fixture, fonts } = harness(t, version)
    const a = fixture('Alpha', 'otf')
    const b = fixture('Beta', 'ttc')
    await api.importFont(context, a.uri)
    if (version < 23) {
      await assert.rejects(api.importFont(context, b.uri), /无法读取/)
      assert.equal(await api.playbackFamilies(context), [a.alias, builtin].join(','))
      assert.deepEqual(fonts, [{ method, name: a.alias, index: undefined }])
    } else {
      await api.importFont(context, b.uri)
      assert.equal(await api.playbackFamilies(context), [a.alias, b.alias, builtin].join(','))
      assert.deepEqual(fonts, [{ method, name: a.alias, index: 0 }, { method, name: b.alias, index: 0 }])
    }
  }
})
