/** 转译并执行真实 ArkTS SSE 分帧器；不替代 HAP 静态检查或设备 HTTP 栈验收。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import vm from 'node:vm'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'openharmony/ets/build-tools/ets-loader/node_modules/typescript',
  'ets/build-tools/ets-loader/node_modules/typescript',
].map(relative => path.join(sdk, relative))).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compiler, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compiler)
const source = fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/network/NativeSseParser.ets'), 'utf8')
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
})
assert.equal(compiled.diagnostics?.length ?? 0, 0)
const exports = {}
vm.runInNewContext(compiled.outputText, { exports })
const { NativeSseParser } = exports

/** VM 原型隔离不影响事件 JSON 合同，统一为主 realm 的简单值用于独立比较。 */
function plain(value) { return JSON.parse(JSON.stringify(value)) }

/** 将独立传入的分块逐个交给真实生产分帧器，不在测试重写解析逻辑。 */
function parse(chunks, maximum) {
  const parser = new NativeSseParser(maximum)
  const frames = chunks.flatMap(chunk => plain(parser.push(chunk)))
  frames.push(...plain(parser.finish()))
  assert.deepEqual(plain(parser.finish()), [])
  return frames
}

/** 独立填写帧预期，避免用生产解析结果创建黄金输出。 */
function frame(event, data, id = '', isDone = false) { return { event, data, id, isDone } }

for (const ending of ['\n', '\r\n', '\r']) {
  test(`中文多行 SSE 任意分块含 ${JSON.stringify(ending)} 保留正文与命名字段`, () => {
    const raw = '\uFEFF' + [
      ':heartbeat', '',
      'event:   delta  ', 'id:  synthetic-id  ', 'data:  中文🙂  ', 'data:\t下一行 ', '',
      'data: {"type":"tool","status":"done"}', '',
      'event: done', '',
      'data: [DONE]', '',
      '',
    ].join(ending)
    const expected = [frame('delta', ' 中文🙂  \n\t下一行 ', 'synthetic-id'),
      frame('message', '{"type":"tool","status":"done"}'), frame('done', '', '', true),
      frame('message', '[DONE]', '', true)]
    for (let split = 0; split <= raw.length; split++) {
      assert.deepEqual(parse([raw.slice(0, split), raw.slice(split)]), expected)
    }
    assert.deepEqual(parse(raw.split('')), expected)
  })
}

test('共享 Rust API fixture 的四帧经过真实鸿蒙分帧器，默认 message 与 done 原样保留', () => {
  const fixture = JSON.parse(fs.readFileSync(path.join(root, 'shared/fixtures/api/cases.json'), 'utf8'))
  const frames = fixture.sseFrames.flatMap(raw => [raw.slice(0, 3), raw.slice(3)])
  assert.deepEqual(parse(frames), [
    frame('thinking', '{"text":"正在检索站点资源"}'),
    frame('tool_call', '{"id":"tc_1","name":"search_media","status":"running"}'),
    frame('message', '{"delta":"已找到 3 个 4K 资源"}'),
    frame('done', '[DONE]', '', true),
  ])
})

test('空 data 是实际空正文，未知字段和纯心跳不造消息，命名空帧遵循 Rust 行为', () => {
  assert.deepEqual(parse([': ping\n\nretry: 30\n\nid: ignored\n\nevent: message\n\n',
    'data:\n\nevent: choice\n\nevent: \n\ndata:   \n\n']), [
    frame('message', ''), frame('choice', ''), frame('', ''), frame('message', '  '),
  ])
})

test('冒号后仅去一个空格，连续 data 的空行与前后空白不丢失', () => {
  assert.deepEqual(parse(['data:  first  \ndata:\ndata:\tlast\t\n\n']), [frame('message', ' first  \n\n\tlast\t')])
})

test('仅流首 BOM 被忽略，后续正文中的 BOM 保留；event 与 id 不跨帧继承', () => {
  assert.deepEqual(parse(['', '\uFEFF', 'event: delta\nid: one\ndata: x\n\n', 'data: \uFEFFy\n\n']), [
    frame('delta', 'x', 'one'), frame('message', '\uFEFFy'),
  ])
})

test('EOF 冲刷未封闭尾帧且不造 done，重复 finish 不重放，finish 后拒绝 push', () => {
  for (const raw of ['data: tail', 'data: tail\n', 'data: tail\r', 'data: tail\r\n']) {
    assert.deepEqual(parse([raw]), [frame('message', 'tail')])
  }
  for (const raw of ['', '  ', '\n', ': ping', 'retry: 1', 'id: alone']) assert.deepEqual(parse([raw]), [])
  assert.deepEqual(parse(['event: done']), [frame('done', '', '', true)])
  const parser = new NativeSseParser()
  assert.deepEqual(plain(parser.finish()), [])
  assert.throws(() => parser.push('data: late\n\n'), /已经结束/)
})

test('CRLF 跨块不多造空行，同一流允许混合 CR/LF，尾 CR 已完成数据行', () => {
  assert.deepEqual(parse(['data: first\r', '\n', '\r', '\ndata: second\r\rdata: third\n\n']), [
    frame('message', 'first'), frame('message', 'second'), frame('message', 'third'),
  ])
})

test('默认 1MiB 上限按规范化帧 UTF16 单元计量，恰好等于允许，下一单元拒绝且不可恢复', () => {
  const maximum = 1024 * 1024
  const exact = 'data:' + 'x'.repeat(maximum - 5)
  assert.equal(parse([exact, '\r', '\n\r', '\n'])[0].data.length, maximum - 5)
  const parser = new NativeSseParser()
  assert.deepEqual(plain(parser.push(exact)), [])
  assert.throws(() => parser.push('x'), /字符上限/)
  assert.throws(() => parser.push('\n\ndata: later\n\n'), /超限终止/)
  assert.throws(() => parser.finish(), /超限终止/)
})

test('内部行换行计入上限，CRLF 不重复计数，分隔空行不计入，注释/未知字段也有界', () => {
  assert.deepEqual(parse(['data:a\r\n', 'data:b\r\n\r\n'], 13), [frame('message', 'a\nb')])
  assert.throws(() => parse(['data:a\r\ndata:b\r\n\r\n'], 12), /字符上限/)
  assert.deepEqual(parse(['data:🙂\n\n'], 7), [frame('message', '🙂')])
  assert.throws(() => parse(['data:🙂\n\n'], 6), /字符上限/)
  for (const raw of [':comment-too-long', 'retry:too-long']) assert.throws(() => parse([raw], 5), /字符上限/)
  assert.deepEqual(parse(['data:a\n\ndata:b\n\n'], 6), [frame('message', 'a'), frame('message', 'b')])
})

test('非法帧上限在构造时拒绝，不允许无穷缓存或负数限制', () => {
  for (const maximum of [0, -1, NaN, Infinity, -Infinity, 1.5]) {
    assert.throws(() => new NativeSseParser(maximum), /有限正整数/)
  }
})
