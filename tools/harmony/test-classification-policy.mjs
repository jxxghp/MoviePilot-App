import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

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

/** 运行实际 ArkTS 领域代码，仅替换平台 JSON 和网络依赖。 */
function loadModule(name, modules) {
  const source = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets', name + '.ets'), 'utf8')
  const compiled = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(compiled.diagnostics?.length, 0)
  const exports = {}
  vm.runInNewContext(compiled.outputText, { exports, require: key => { assert.ok(modules[key], key); return modules[key] } })
  modules['./' + name] = exports
  return exports
}
const modules = {
  '@kit.ArkTS': { JSON: { parse: JSON.parse, stringify: JSON.stringify, BigIntMode: { PARSE_AS_BIGINT: 1 } } },
  '@moviepilot/core_rust_bridge': { MoviePilotRepository: {
    allowsMediaType: type => type !== '音乐', allowsMediaSource: key => key !== 'musicbrainz',
  } },
}
const { ClassificationPolicy, PolicyConflict } = loadModule('ClassificationPolicy', modules)
const { PolicyCatalog, conditionGroup, conditionChildren } = loadModule('ClassificationConditions', modules)
const { ClassificationService } = loadModule('ClassificationService', modules)
const category = { id: 'a', media_type: '电影', name: '院线', path: ['中文', '院线'], enabled: true, labels: [] }
const leaf = { field: 'year', operator: 'equals', value: 2020 }
const rule = { id: 'r1', kind: 'category', enabled: false, name: '电影', priority: 0, media_types: ['电影'], sources: [],
  when: { all: [{ not: leaf }] }, target: { category_id: 'a', labels: [] } }
const policy = { schema_version: 2, revision: 4, mode: 'first_match', enrichment_mode: 'primary_only', categories: [category],
  rules: [rule], fallbacks: { 电影: 'a' }, field_aliases: { genre: { sf: '科幻' } } }
const field = { id: 'year', label: '年份', selectable: true, value_type: 'year', operators: ['equals', 'between', 'exists'],
  media_types: ['电影', '电视剧'], options: [], source_support: {}, allow_custom_values: true }
const catalog = { fields: [field, { ...field, id: 'genre', label: '分类', value_type: 'enum', operators: ['in'],
  allow_custom_values: false, source_options: { src: [{ label: '运动', value: 'sport' }] } }],
  retired_fields: [{ ...field, id: 'old' }], limits: { max_category_depth: 2, max_category_segment_length: 8,
    max_category_path_length: 20, max_condition_depth: 2, max_conditions_per_rule: 2, max_rules: 5, max_total_conditions: 5 } }
const impact = { estimated: true, sample_count: 1, changed_count: 1, skipped_count: 0, unresolved_count: 0,
  degraded_count: 0, changes: [], warnings: [], baseline_revision: 4, candidate_revision: 5 }
const media = { media_source: 'src', type: '电影', media_id: 42, title: '影片', extra: { foo: '原始值' } }

/** 模拟管理员的独立设置读写，同时记录请求次序和原始负载。 */
function fixture() {
  const calls = []
  const state = { owner: 9, policy: structuredClone(policy), directories: [], impact, valid: true, writes: 0 }
  const older = { ...policy, revision: 2, rules: [] }
  const send = async (method, parts, body, pairs) => {
    const key = parts.join('/')
    const request = body && JSON.parse(body)
    calls.push({ method, key, request, pairs })
    if (state.intercept) {
      const result = state.intercept(key, method)
      if (result) return result
    }
    let data
    if (key === 'system/setting/Directories') data = { value: state.directories }
    else if (key === 'media/source') data = [{ media_source: 'src' }, { media_source: 'musicbrainz' }]
    else if (key === 'media/search') data = [media, { ...media, type: '电视剧' }, { ...media, media_id: 0 }]
    else if (key === 'media/classification/fields') data = catalog
    else if (key === 'media/classification/history') data = { active_revision: 4, items: [older] }
    else if (key === 'media/classification/preview') data = { result: { state: 'complete', policy_revision: 4, labels: [] }, warnings: [], trace: [] }
    else if (key === 'media/classification/validate') data = { valid: state.valid, issues: state.valid ? [] : [{ severity: 'error', path: ['rules', 0], message: '未知字段' }] }
    else if (key === 'media/classification/impact') data = state.impact
    else if (key === 'media/classification/policy' && method === 'GET') data = pairs ? { ...policy, revision: 0 } : state.policy
    else if (key === 'media/classification/policy' && method === 'PUT') {
      assert.equal(request.expected_revision, 4)
      state.writes++
      data = { ...request.policy, revision: 5, updated_at: '2026-12-10T00:00:00Z' }
      state.policy = state.badRead ? { ...data, rules: [] } : data
    } else if (key === 'media/classification/rollback/2') {
      assert.deepEqual(request, { expected_revision: 4 })
      state.writes++
      state.policy = { ...older, revision: 5 }
      data = { policy: state.policy, restored_from_revision: 2 }
    } else throw new Error(key)
    return { status: 200, body: JSON.stringify({ success: true, data }) }
  }
  const repo = { canConfigureSystem: owner => owner === state.owner, get: parts => send('GET', parts),
    getMultiQuery: (parts, pairs) => send('GET', parts, null, pairs), postJson: (parts, body) => send('POST', parts, body),
    putJson: (parts, body) => send('PUT', parts, body) }
  const service = new ClassificationService(repo, state.owner)
  const active = new ClassificationPolicy(policy)
  const draft = active.withValue('enrichment_mode', 'enrich_missing')
  const review = () => service.review(active, draft, new PolicyCatalog(catalog))
  return { state, calls, active, draft, review, service }
}

test('分类按稳定 ID 解析，旧路径不能被同名替换，停用规则也算引用', () => {
  const { active } = fixture()
  const directory = { name: '电影库', media_category: '中文/院线', media_type: '电影' }
  assert.equal(active.references(category, [directory]).length, 3)
  const changed = active.replace('categories', 'a', { ...category, path: ['院线'] })
  changed.checkReferences(active, [{ ...directory, media_category_id: 'a' }])
  assert.throws(() => changed.replace('categories', 'b', { ...category, id: 'b' }).checkReferences(active, [directory]), /电影库/)
  assert.throws(() => active.checkReferences(active, [{ ...directory, media_category_id: 'missing' }]))
  assert.throws(() => active.replace('categories', 'a', null).checkReferences(active, []))
  assert.throws(() => new ClassificationPolicy({ ...policy, categories: [category, category] }))
  assert.throws(() => active.replace('rules', 'unknown', null))
})

test('移动电影规则时保留其他类型的位置及未编辑的条件和来源', () => {
  const tv = { ...rule, id: 'tv', media_types: ['电视剧'], priority: 1 }
  const second = { ...rule, id: 'r2', priority: 2, sources: ['custom'] }
  const next = new ClassificationPolicy({ ...policy, rules: [rule, tv, second] }).swap(rule, second)
  assert.deepEqual(Array.from(next.rules, item => [item.id, item.priority]), [['r2', 0], ['tv', 1], ['r1', 2]])
  assert.deepEqual(next.rules[0].sources, ['custom'])
  assert.equal(next.rules[2].when, rule.when)
  assert.equal(rule.priority, 0)
})

test('字段选择保留来源枚举和整数精度，拒绝反向区间、空分组、越界路径和超深条件', () => {
  const fields = new PolicyCatalog(catalog)
  const [year, genre] = fields.available(['电影'])
  assert.equal(fields.available(['音乐']).length, 0)
  assert.equal(fields.available(['电影']).length, 2)
  assert.equal(year.condition('equals', ['9007199254740993'], []).value, 9007199254740993n)
  assert.equal(year.condition('exists', [], []).value, null)
  assert.throws(() => year.condition('between', ['2024', '2021'], []))
  assert.throws(() => genre.condition('in', ['unknown'], ['src']))
  assert.equal(genre.condition('in', ['sport'], ['src']).value[0], 'sport')
  assert.throws(() => conditionGroup('not', [leaf, leaf]))
  assert.throws(() => conditionGroup('any', []))
  const { active } = fixture()
  fields.check(active)
  const when = conditionGroup('any', [rule.when])
  assert.equal(conditionChildren(when)[0], rule.when)
  assert.throws(() => fields.check(active.replace('rules', rule.id, { ...rule, when })), /嵌套/)
  assert.throws(() => fields.check(active.replace('categories', 'a', { ...category, path: ['..'] })))
})

test('成功校验才允许分析，单次确认只写一次且回读一致，编辑后旧复核失效', async () => {
  const { service, active, draft, state, calls, review } = fixture()
  assert.equal((await service.load()).sources.length, 1)
  const checked = await review()
  assert.deepEqual(calls.at(-1).request, { policy: calls.at(-2).request.policy, expected_revision: 4 })
  await assert.rejects(service.publish(checked, active, draft.withValue('rules', []), null))
  const [a, b] = await Promise.allSettled([service.publish(checked, active, draft, null), service.publish(checked, active, draft, null)])
  assert.equal(a.value.revision, 5)
  assert.equal(b.status, 'rejected')
  assert.equal(state.writes, 1)
  assert.deepEqual(calls.slice(-3).map(item => item.method), ['GET', 'PUT', 'GET'])
  assert.deepEqual(state.policy.field_aliases, policy.field_aliases)
})

test('未知目录、编辑后出现新引用和会话撤销均阻断写入', async () => {
  for (const mode of ['broken', 'reference', 'owner', 'closed']) {
    const { service, active, draft, state, review } = fixture()
    const checked = await review()
    if (mode === 'broken') state.directories = {}
    if (mode === 'reference') state.directories = [{ name: '新库', media_category_id: 'missing' }]
    if (mode === 'owner') state.intercept = () => { state.owner++ }
    if (mode === 'closed') state.intercept = () => { service.close() }
    await assert.rejects(service.publish(checked, active, draft, null))
    assert.equal(state.writes, 0)
  }
})

test('拒绝未通过校验、过时分析和冲突响应，写后内容漂移不报告成功', async () => {
  const { service, active, draft, state, calls, review } = fixture()
  state.valid = false
  const invalid = await review()
  assert.match(invalid.issues[0], /rules.0.*未知字段/)
  assert.equal(calls.at(-1).key, 'media/classification/validate')
  await assert.rejects(service.publish(invalid, active, draft, null))
  state.valid = true
  state.impact = { ...impact, candidate_revision: 7 }
  await assert.rejects(review(), PolicyConflict)
  state.impact = impact
  const checked = await review()
  state.intercept = (key, method) => method === 'PUT' ? { status: 409, body: '{}' } : null
  await assert.rejects(service.publish(checked, active, draft, null), PolicyConflict)
  state.intercept = null
  state.badRead = true
  await assert.rejects(service.publish(await review(), active, draft, null), /回读/)
  assert.equal(state.writes, 1)
})

test('模板和历史只读取，回滚要求已复核的原快照并生成新版本', async () => {
  const { service, active, state, calls } = fixture()
  assert.equal((await service.policy(true)).revision, 0)
  assert.equal(calls.at(-1).pairs[0].join('='), 'template=default')
  const [older] = await service.history(active)
  const draft = older.basedOn(active)
  const checked = await service.review(active, draft, new PolicyCatalog(catalog))
  await assert.rejects(service.publish(checked, active, draft, active))
  assert.equal(state.writes, 0)
  assert.equal((await service.publish(checked, active, draft, older)).revision, 5)
  assert.equal(state.writes, 1)
})

test('预览保留重复来源参数和原始媒体信息，已发布模式省略草稿，两种模式均不写入', async () => {
  const { service, draft, state, calls } = fixture()
  const items = await service.search(' 影片 ', '电影', ['src', 'other', 'src'])
  assert.equal(items.length, 1)
  assert.equal(calls[0].pairs.filter(pair => pair[0] === 'media_source').length, 2)
  await service.preview(items[0], '电影', draft)
  await service.preview(items[0], '电影', null)
  assert.deepEqual(calls[1].request, { input: { kind: 'media', media }, policy: { ...policy, enrichment_mode: 'enrich_missing' } })
  assert.deepEqual(calls[2].request, { input: { kind: 'media', media } })
  await assert.rejects(service.preview(media, '音乐', null))
  assert.equal(state.writes, 0)
})

test('嵌套条件逐层取消保持原始值，确认只合并目标节点并保留兄弟分支', () => {
  const { ConditionDraft } = modules['./ClassificationConditions']
  const fields = new PolicyCatalog(catalog).available(['电影'])
  const source = { all: [{ not: leaf }, { field: 'old', operator: 'equals', value: 1980 }] }
  const root = new ConditionDraft(source, -1, fields)
  const group = new ConditionDraft(root.children[0], 0, fields)
  const child = new ConditionDraft(group.children[0], 0, fields)
  child.select('year', 'between')
  assert.equal(child.entries.length, 2)
  child.entries = ['2021', '2024']
  assert.equal(group.result(fields, []).not.value, 2020)
  group.merge(child.index, child.result(fields, []))
  assert.equal(root.result(fields, []).all[0].not.value, 2020)
  root.merge(group.index, group.result(fields, []))
  const result = root.result(fields, [])
  assert.deepEqual(Array.from(result.all[0].not.value), [2021, 2024])
  assert.equal(result.all[1], source.all[1])
  assert.equal(source.all[0].not.value, 2020)
  assert.throws(() => group.merge(1, leaf))
})

test('音乐关闭时保护混合规则、分类和兜底，复核后再关闭也不得发送写请求', async () => {
  const { state, active, service, calls } = fixture()
  const mixed = { ...rule, kind: 'label', media_types: ['电影', '音乐'], target: { labels: ['新作'] } }
  const candidate = active.replace('rules', rule.id, mixed)
  assert.ok(candidate.replace('rules', rule.id, { ...mixed, priority: 2 }).preservesMusic(candidate))
  assert.ok(!candidate.replace('rules', rule.id, { ...mixed, enabled: true }).preservesMusic(candidate))
  assert.ok(!candidate.withValue('fallbacks', { 音乐: 'album' }).preservesMusic(candidate))
  assert.ok(!candidate.replace('categories', 'album', { ...category, id: 'album', media_type: '音乐' }).preservesMusic(candidate))
  const repo = modules['@moviepilot/core_rust_bridge'].MoviePilotRepository
  const original = repo.allowsMediaType
  const fields = new PolicyCatalog(catalog)
  let checked
  try {
    repo.allowsMediaType = () => true
    checked = await service.review(active, candidate, fields)
  } finally { repo.allowsMediaType = original }
  await assert.rejects(service.publish(checked, active, candidate, null), /音乐/)
  await assert.rejects(service.review(active, candidate, fields), /音乐/)
  assert.equal(state.writes, 0)
  assert.equal(calls.filter(call => call.key.endsWith('/validate')).length, 1)
  const film = candidate.replace('categories', 'a', { ...category, name: '电影库' })
  state.policy = candidate.raw
  const approved = await service.review(candidate, film, fields)
  const result = await service.publish(approved, candidate, film, null)
  assert.equal(state.writes, 1)
  assert.ok(result.preservesMusic(candidate))
})
