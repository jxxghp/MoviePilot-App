/** 执行实际鸿蒙仓库及设置草稿方法，验证未知读取不能转成可保存的默认配置。 */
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
const repoSource = fs.readFileSync(path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets'), 'utf8')
const pageSource = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/SettingsPages.ets'), 'utf8')

/** 仅转译实际逻辑；ArkUI 声明及 ArkTS 严格类型仍由最终 HAP 门禁验收。 */
function compile(source) {
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }, reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0)
  return result.outputText
}
const compiledRepo = compile(repoSource)
const userOptions = {}
vm.runInNewContext(compile(fs.readFileSync(path.join(root,
  'harmony/commons/core_rust_bridge/src/main/ets/api/UserFormOptions.ets'), 'utf8')), { exports: userOptions })

const systemTypes = {}
for (const name of ['SystemField', 'SystemForm', 'SystemPolicy', 'ScrapingField', 'ScrapingForm', 'ScrapingPolicy', 'LlmProviderSettings', 'PluginSourceBinding']) {
  const source = fs.readFileSync(path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api', name + '.ets'), 'utf8')
  vm.runInNewContext(compile(source), { exports: systemTypes, require: () => systemTypes })
}

/** 提供合成传输回执，读取/解析/写入保护执行真实仓库实现。 */
function repository() {
  const exports = {}
  vm.runInNewContext(compiledRepo, { exports, require: module => module === '@kit.ArkTS' ? { JSON: { parse: JSON.parse, stringify: JSON.stringify, BigIntMode: { PARSE_AS_BIGINT: 1 } } } : module === './UserFormOptions' ? userOptions : ['./SystemPolicy', './ScrapingPolicy', './LlmProviderSettings', './PluginSourceBinding'].includes(module) ? systemTypes : {} })
  const repo = Object.create(exports.MoviePilotRepository.prototype)
  repo.resolveImageUrl = value => value ?? ''
  const values = {
    RECOGNIZE_SOURCE: 'douban', SCRAP_SOURCE: 'bangumi', SEARCH_SOURCE: 'douban,bangumi',
    MEDIASERVER_SYNC: false, SubscribeSearchStrategy: null,
    RssSites: [7], IndexerSites: [9], SubscribeFilterRuleGroups: ['4K'], BestVersionFilterRuleGroups: [], SearchFilterRuleGroups: ['HDR'],
    ScrapingSwitchs: { movie_nfo: true, unknown_extension: true },
    DefaultMovieSubscribeConfig: { quality: 'WEB-DL', sites: [7], filter_groups: ['4K'], custom_extension: 'preserved' },
  }
  const env = { VERSION: '3.2.6', PROXY_HOST: null, DEBUG: false, SUBSCRIBE_MODE: 'rss', SUBSCRIBE_SEARCH: true,
    SEARCH_MULTIPLE_NAME: false, SUBSCRIBE_RSS_INTERVAL: 17, SUBSCRIBE_SEARCH_INTERVAL: 72, TORRENT_TAG: 'TAG',
    LOCAL_EXISTS_SEARCH: true, DOWNLOAD_SUBTITLE: true }
  repo.nativePasskeySessionGeneration = 3
  repo.isSuperuser = true
  const writes = []
  repo.get = async segments => segments[0] === 'rule'
    ? response({ rule_groups: [{ name: '4K' }, { name: 'HDR' }] })
    : segments[1] === 'env' ? response(env)
      : response({ value: values[segments.at(-1)] ?? null })
  repo.postJson = async (segments, body) => { writes.push({ key: segments.at(-1), value: JSON.parse(body) }); return response(null) }
  return { repo, writes, values, env }
}

/** 构造与后端相同的明确成功封套。 */
function response(data) { return { status: 200, body: JSON.stringify({ success: true, data }) } }

/** 提取完整实际方法，避免在测试中复制页面保存实现。 */
function method(name) {
  const start = pageSource.search(new RegExp(`^  (?:(?:private|public)\\s+)?(?:async\\s+)?${name}\\(`, 'm'))
  assert.ok(start >= 0, `未找到实际方法 ${name}`)
  const end = pageSource.indexOf('\n  }', start)
  return pageSource.slice(start, end + 4)
}
const pageMethods = ['userEditorOriginal', 'userEditorOriginalSettings', 'userEditorOriginalFeature', 'userEditorProfileFields',
  'openUserEditor', 'canSubmitUserForm', 'saveUserForm', 'setUserFeatures', 'visibleUserFeatures', 'selectUserCategory',
  'userCategoryEnabled', 'setUserCategory', 'openSubscribeSearchSettings', 'selectedRuleGroups', 'toggleRuleGroup', 'subscriptionEnvironment', 'subscriptionValues', 'pendingSubscriptionKeys', 'saveSubscribeSearchSettings',
  'openMediaSourcesSettings', 'saveMediaSourcesSettings', 'loadScrapingSettings', 'closeScrapingSheet', 'scrapingRows', 'scrapingGroups',
  'setScrapingValue', 'scrapingChanged', 'saveScrapingSettings',
  'canOpenAssistantSettings', 'onAppAgentPolicyChanged', 'openSystemEnvSheet', 'openAssistantSettingsSheet', 'openScopedSystemEnvSheet', 'isSystemGroupInScope',
  'setSystemValue', 'systemRows', 'systemGroups', 'systemChanged', 'closeSystemEnvSheet', 'saveSystemEnvSettings', 'openDefaultSubscribeRuleEditor',
  'openDanmakuAdminSheet', 'applyDanmakuConfigToForm', 'buildDanmakuConfigPayload', 'clearDanmakuCacheNow', 'saveNotifChannel', 'executeDeleteItem']
const compiledPage = compile(`exports.Page = class { ${pageMethods.map(method).join('\n')} }`)

/** 初始化各分区状态；网络、表单和错误处理均执行生产方法。 */
function page(repo) {
  const exports = {}
  vm.runInNewContext(compiledPage, {
    exports, ...userOptions, ...systemTypes,
    MoviePilotRepository: { shared: () => repo, allowsMediaSource: () => true },
    HarmonyAgentPetManager: { shared: () => ({ refresh: async () => {} }) },
  })
  return Object.assign(new exports.Page(), {
    userEditorRevision: 0, userName: "admin", musicEnabled: true, resourceSearchEnable: true, subRulesLoadSeq: 0, savingSubSearch: false, loadingSubRules: false, subRulesLoaded: false,
    mediaSourcesLoadSeq: 0, savingMediaSources: false, loadingMediaSources: false, mediaSourcesLoaded: false,
    scrapingLoadSeq: 0, scrapingLoading: false, scrapingPolicy: null, scrapingSaving: false, showDirectoriesSheet: true,
    appAgentEnabled: true, isSuperuser: repo.isSuperuser, sysEnvLoadSeq: 0, sysEnvLoading: false, sysEnvLoaded: false, sysEnvSaving: false,
    dmLoadSeq: 0, dmLoaded: false, dmLoading: false, dmBusy: false, defaultRuleLoadSeq: 0,
    notice: '', searchSource: 'old-draft', subscribeMode: 'old-mode', searchSourcesList: ['old-draft'],
    loadSettingsSummary: async () => {},
  })
}

/** 500、403、非法 JSON、缺值与业务失败均保持未知。 */
const failures = [{ status: 500, body: '{}' }, { status: 403, body: '{}' }, { status: 200, body: 'broken' },
  response({}), { status: 200, body: '{"success":false,"data":{"value":[]}}' }]

test('严格标量/站点/映射读取区分未知与明确未设置值，错误类型不能降格为空值', async () => {
  const { repo } = repository()
  const readers = [() => repo.fetchSystemSettingString('SEARCH_SOURCE', 'themoviedb'),
    () => repo.fetchSystemSettingBool('MEDIASERVER_SYNC', true), () => repo.fetchSystemSettingNumberArray('RssSites'),
    () => repo.readScrapingPolicy(repo.settingsSessionGeneration())]
  for (const failed of failures) {
    repo.get = async () => failed
    for (const read of readers) await assert.rejects(read)
  }
  for (const wrong of [{ value: 42 }, { value: [1, 'bad'] }]) {
    repo.get = async () => response(wrong)
    for (const read of readers) await assert.rejects(read)
  }
  for (const success of [undefined, null, false, 'true', 'false', 1, 0]) {
    repo.get = async () => ({ status: 200, body: JSON.stringify({ success, data: { value: null } }) })
    for (const read of readers) await assert.rejects(read)
  }
  repo.get = async () => response({ value: null })
  assert.equal(await readers[0](), 'themoviedb')
  assert.equal(await readers[1](), true)
  assert.equal((await readers[2]()).length, 0)
  assert.equal((await readers[3]()).initial.music_lyrics, 'upgrade')
})

test('订阅规则只接受明确成功封套，成功读取才允许保持已有选择保存', async () => {
  const { repo } = repository()
  const rules = await repo.fetchSubscribeRuleSettings()
  assert.deepEqual(Array.from(rules.subscribeGroups), ['4K'])
  for (const success of [undefined, null, false, 'true', 1]) {
    repo.get = async segments => ({ status: 200, body: JSON.stringify({ success, data:
      segments[0] === 'rule' ? { rule_groups: [{ name: '4K' }] } : { value: [] } }) })
    assert.equal(await repo.fetchSubscribeRuleSettings(), null)
  }
})

/** 用共享序列驱动当前设置面板与仓库，记录服务端实际收到的字段。 */
test('共享设置合同覆盖未知读取与部分保存后只重试失败字段', async () => {
  const file = path.join(root, 'shared/fixtures/contracts/settings-outcomes.json')
  const fixture = JSON.parse(fs.readFileSync(file, 'utf8'))
  assert.equal(fixture.contractVersion, 1)
  const explicitNull = fixture.cases.find(item => item.id === 'settings-explicit-null')
  assert.equal(explicitNull.valid, true)
  const unconfigured = repository().repo
  unconfigured.get = async () => response(explicitNull.instance)
  assert.equal(await unconfigured.fetchSystemSettingString('SubscribeSearchStrategy', 'smart'), 'smart')
  for (const sequence of fixture.sequences) {
    const { repo, values, env } = repository()
    const view = page(repo)
    const writes = []
    let batch = {}
    let outcomes = {}
    const get = repo.get
    values.SubscribeSearchStrategy = sequence.initial.baseline?.SubscribeSearchStrategy ?? explicitNull.instance.value
    if (sequence.initial.baseline) env.SUBSCRIBE_MODE = sequence.initial.baseline.SUBSCRIBE_MODE
    repo.postJson = async (segments, body) => {
      const payload = JSON.parse(body)
      const [key, value] = segments[1] === 'env' ? Object.entries(payload)[0] : [segments[2], payload]
      assert.equal(typeof outcomes[key], 'boolean')
      batch[key] = value
      if (outcomes[key]) {
        if (segments[1] === 'env') env[key] = value
        else values[key] = value
      }
      return outcomes[key] ? response(null) : { status: 200, body: '{"success":false}' }
    }
    if (sequence.initial.loaded) await view.openSubscribeSearchSettings()
    for (const action of sequence.actions) {
      if (action.kind === 'readFailure') {
        repo.get = async segments => {
          if (segments.at(-1) === 'SubscribeSearchStrategy') throw new Error(action.value.message)
          return get(segments)
        }
        await view.openSubscribeSearchSettings()
        assert.equal(view.subRulesLoaded, false)
      } else if (action.kind === 'edit') {
        if (action.key === 'SubscribeSearchStrategy') view.searchStrategy = action.value
        else {
          assert.equal(action.key, 'SUBSCRIBE_MODE')
          view.subscribeMode = action.value
        }
      } else {
        assert.equal(action.kind, 'save')
        batch = {}
        outcomes = action.outcomes ?? {}
        await view.saveSubscribeSearchSettings()
        if (Object.keys(batch).length) writes.push(batch)
      }
    }
    assert.deepEqual(writes, sequence.expected.writes, sequence.id)
    if ('loaded' in sequence.expected) assert.equal(view.subRulesLoaded, sequence.expected.loaded)
    for (const [key, value] of Object.entries(sequence.expected.baseline ?? {})) {
      assert.equal(JSON.parse(view.subscribeBaseline[key]), value)
    }
  }
})

test('订阅搜索任一可写字段读取失败均零写入，规则成功不能掩盖站点/标量错误', async () => {
  for (const key of ['RssSites', 'IndexerSites', 'SEARCH_SOURCE', 'SubscribeSearchStrategy', 'env', 'SubscribeFilterRuleGroups']) {
    for (const failure of [...failures, 'timeout']) {
      const { repo, writes } = repository()
      const original = repo.get
      repo.get = async segments => {
        if (segments.at(-1) !== key) return original(segments)
        if (failure === 'timeout') throw new Error('synthetic timeout')
        return failure
      }
      const view = page(repo)
      await view.openSubscribeSearchSettings()
      assert.equal(view.subRulesLoaded, false, `${key}: ${JSON.stringify(failure)}`)
      await view.saveSubscribeSearchSettings()
      assert.equal(writes.length, 0)
      assert.match(view.subRulesNotice, /失败/)
    }
  }
})

test('订阅设置拒绝错误环境值，关闭搜索不发送隐藏周期，单字段按接口分别确认', async () => {
  for (const [key, value] of Object.entries({ SUBSCRIBE_MODE: null, SUBSCRIBE_SEARCH: 'true', LOCAL_EXISTS_SEARCH: 1,
    SEARCH_MULTIPLE_NAME: 0, SUBSCRIBE_RSS_INTERVAL: 1.2, SUBSCRIBE_SEARCH_INTERVAL: 0, TORRENT_TAG: [], DOWNLOAD_SUBTITLE: undefined })) {
    const { repo, writes, env } = repository()
    env[key] = value
    const view = page(repo)
    await view.openSubscribeSearchSettings()
    assert.equal(view.subRulesLoaded, false, key)
    await view.saveSubscribeSearchSettings()
    assert.deepEqual(writes, [])
  }
  const { repo, writes, values, env } = repository()
  const view = page(repo)
  const requests = []
  const send = repo.postJson
  let reject = true
  repo.postJson = async (segments, body) => {
    const patch = JSON.parse(body)
    requests.push(segments.join('/'))
    if (segments[1] === 'env') {
      assert.equal(Object.keys(patch).length, 1)
      if ('LOCAL_EXISTS_SEARCH' in patch && reject) return { status: 200, body: '{"success":false}' }
      Object.assign(env, patch)
    } else values[segments[2]] = patch
    return send(segments, body)
  }
  await view.openSubscribeSearchSettings()
  assert.equal(view.searchStrategy, 'smart')
  assert.equal(view.rssMinutes, 17)
  await view.saveSubscribeSearchSettings()
  assert.equal(writes.length, 0)
  Object.assign(view, { searchStrategy: 'full', timedSearch: false, searchHours: 24, localExistsSearch: false,
    searchMultipleName: true, downloadSubtitle: false, torrentTag: '', rssMinutes: 1440, subscribeMode: 'spider' })
  await view.saveSubscribeSearchSettings()
  assert.equal(view.showSubscribeSearchSheet, true)
  assert.match(view.subRulesNotice, /失败/)
  assert.equal(writes.length, 4)
  reject = false
  await view.saveSubscribeSearchSettings()
  assert.equal(view.showSubscribeSearchSheet, false)
  assert.deepEqual(requests, ['system/setting/SubscribeSearchStrategy', ...Array(8).fill('system/env')])
  assert.deepEqual(writes, [{ key: 'SubscribeSearchStrategy', value: 'full' },
    ...[{ SUBSCRIBE_MODE: 'spider' }, { SUBSCRIBE_RSS_INTERVAL: 1440 }, { SUBSCRIBE_SEARCH: false },
      { LOCAL_EXISTS_SEARCH: false }, { SEARCH_MULTIPLE_NAME: true }, { DOWNLOAD_SUBTITLE: false }, { TORRENT_TAG: '' }]
      .map(value => ({ key: 'env', value }))])
  await view.openSubscribeSearchSettings()
  assert.equal(view.timedSearch, false)
  assert.equal(view.searchHours, 72)
  assert.equal(view.torrentTag, '')
  assert.equal(view.searchSource, 'douban,bangumi')
  assert.equal(view.searchStrategy, 'full')
  Object.assign(view, { searchStrategy: 'single_page', timedSearch: true, searchHours: 168 })
  await view.saveSubscribeSearchSettings()
  assert.deepEqual(writes.slice(-3), [{ key: 'SubscribeSearchStrategy', value: 'single_page' },
    { key: 'env', value: { SUBSCRIBE_SEARCH: true } }, { key: 'env', value: { SUBSCRIBE_SEARCH_INTERVAL: 168 } }])
})

test('保存期间切换实例或重开时丢弃旧结果，防止连写到新实例和重复点击', async () => {
  for (const reason of ['switch', 'reopen']) {
    const { repo } = repository()
    const view = page(repo)
    await view.openSubscribeSearchSettings()
    let release
    let count = 0
    repo.postJson = async () => {
      count++
      return new Promise(resolve => { release = resolve })
    }
    Object.assign(view, { searchStrategy: 'single_page', rssMinutes: 720 })
    const first = view.saveSubscribeSearchSettings()
    await view.saveSubscribeSearchSettings()
    if (reason === 'switch') repo.nativePasskeySessionGeneration++
    else await view.openSubscribeSearchSettings()
    release(response(null))
    await first
    assert.equal(count, 1)
    assert.equal(view.showSubscribeSearchSheet, reason === 'reopen')
    assert.equal(view.notice, '')
    assert.equal(view.savingSubSearch, false)
  }
})

test('音乐范围只显示可用站点，清空单独写回，读取失败或关闭时不写音乐配置', async () => {
  for (const mode of ['enabled', 'failed', 'disabled', 'legacy']) {
    const { repo, writes, values } = repository()
    values.MusicIndexerSites = [11]
    values.MusicRssSites = [11]
    const original = repo.get
    repo.get = async segments => {
      if (mode === 'legacy' && segments.at(-1) === 'MusicRssSites') return { status: 404, body: '{}' }
      if (segments.join('/') === 'site/media/music') {
        return mode === 'failed' ? { status: 503, body: '[]' } : response([{ id: 11 }, { id: 12, is_active: false }])
      }
      return original(segments)
    }
    const view = page(repo)
    view.musicEnabled = mode !== 'disabled'
    view.allSitesList = [9, 11, 12].map(id => ({ id, isActive: true }))
    await view.openSubscribeSearchSettings()
    assert.equal(view.subRulesLoaded, true)
    assert.equal(view.musicScopeLoaded, mode === 'enabled' || mode === 'legacy')
    assert.equal(view.musicRssLoaded, mode === 'enabled')
    if (mode === 'enabled') {
      assert.deepEqual(view.musicSiteOptions.map(item => item.id), [11])
      assert.deepEqual(Array.from(view.musicIndexerSiteIds), [11])
      assert.deepEqual(Array.from(view.musicRssSiteIds), [11])
    }
    if (mode === 'legacy') view.musicIndexerSiteIds = []
    view.musicRssSiteIds = []
    await view.saveSubscribeSearchSettings()
    assert.deepEqual(writes.filter(item => item.key === 'MusicIndexerSites'),
      mode === 'legacy' ? [{ key: 'MusicIndexerSites', value: [] }] : [])
    assert.deepEqual(writes.filter(item => item.key === 'MusicRssSites'),
      mode === 'enabled' ? [{ key: 'MusicRssSites', value: [] }] : [])
    assert.deepEqual(writes.filter(item => ['RssSites', 'IndexerSites'].includes(item.key)), [])
  }
})

test('媒体源全部成功才完成，读取失败与保存异常均保留草稿并恢复按钮', async () => {
  for (const key of ['RECOGNIZE_SOURCE', 'SCRAP_SOURCE', 'SEARCH_SOURCE', 'MEDIASERVER_SYNC']) {
    const { repo, writes } = repository()
    const get = repo.get
    repo.get = async segments => segments.at(-1) === key ? { status: 500, body: '{}' } : get(segments)
    const view = page(repo)
    await view.openMediaSourcesSettings()
    await view.saveMediaSourcesSettings()
    assert.equal(view.mediaSourcesLoaded, false)
    assert.equal(writes.length, 0)
  }
  const { repo } = repository()
  const view = page(repo)
  await view.openMediaSourcesSettings()
  repo.postJson = async segments => segments.at(-1) === 'MEDIASERVER_SYNC'
    ? { status: 200, body: '{"success":false}' } : response(null)
  await view.saveMediaSourcesSettings()
  assert.equal(view.showMediaSourcesSheet, true)
  assert.match(view.mediaSourcesNotice, /失败/)
  assert.deepEqual(Array.from(view.searchSourcesList), ['douban', 'bangumi'])
  repo.postJson = async () => { throw new Error('synthetic timeout') }
  await view.saveMediaSourcesSettings()
  assert.equal(view.savingMediaSources, false)
  assert.equal(view.showMediaSourcesSheet, true)
  repo.postJson = async () => response(null)
  await view.saveMediaSourcesSettings()
  assert.equal(view.showMediaSourcesSheet, false)
})

test('刮削读取失败不写，旧布尔值和覆盖别名正确展示，失败保留草稿，回读确认后禁止重复保存', async () => {
  const { repo, writes, values } = repository()
  const view = page(repo)
  const get = repo.get
  repo.get = async () => ({ status: 503, body: '{}' })
  await view.loadScrapingSettings()
  await view.saveScrapingSettings()
  assert.equal(writes.length, 0)
  repo.get = get
  Object.assign(values.ScrapingSwitchs, { movie_disc: 'always', tv_nfo: false })
  await view.loadScrapingSettings()
  assert.equal(view.showDirectoriesSheet, false)
  assert.equal(view.showScrapingSheet, true)
  assert.equal(view.scrapingChanged(), false)
  assert.equal(view.scrapingDraft.movie_disc, 'overwrite')
  assert.equal(view.scrapingDraft.tv_nfo, 'skip')
  assert.equal(view.scrapingDraft.movie_nfo, 'missingOnly')
  assert.equal(view.scrapingDraft.music_lyrics, 'upgrade')
  const rows = view.scrapingGroups().flatMap(name => view.scrapingRows(name))
  assert.equal(rows.length, 28)
  assert.deepEqual(Array.from(rows.filter(row => row.options.includes('upgrade')), row => row.key), ['music_lyrics'])
  view.setScrapingValue(rows[0], 'upgrade')
  assert.equal(view.scrapingChanged(), false)
  view.setScrapingValue(rows[0], 'skip')
  values.ScrapingSwitchs = { ...values.ScrapingSwitchs, tv_poster: 'overwrite' }
  await view.saveScrapingSettings()
  assert.deepEqual(writes[0].value, { ...values.ScrapingSwitchs, movie_nfo: 'skip' })
  assert.match(view.scrapingNotice, /失败/)
  assert.equal(view.scrapingDraft.movie_nfo, 'skip')
  repo.postJson = async () => ({ status: 200, body: '{"success":false}' })
  await view.saveScrapingSettings()
  assert.match(view.scrapingNotice, /失败/)
  repo.postJson = async (parts, body) => {
    assert.deepEqual(Array.from(parts), ['system', 'setting', 'ScrapingSwitchs'])
    values.ScrapingSwitchs = JSON.parse(body)
    writes.push(values.ScrapingSwitchs)
    return response(null)
  }
  await view.saveScrapingSettings()
  assert.equal(view.scrapingChanged(), false)
  assert.match(view.scrapingNotice, /已保存/)
  await view.saveScrapingSettings()
  assert.equal(writes.length, 2)
})

test('刮削拒绝非法策略、并发冲突与换号，隐藏音乐后排除草稿，下滑关闭后忽略迟到结果', async () => {
  const { repo, values, writes } = repository()
  const view = page(repo)
  for (const wrong of [null, 1, 'true', 'upgrade', 'unknown']) {
    values.ScrapingSwitchs = { movie_nfo: wrong }
    await view.loadScrapingSettings()
    assert.equal(view.scrapingPolicy, null)
  }
  values.ScrapingSwitchs = { movie_nfo: true }
  await view.loadScrapingSettings()
  const policy = view.scrapingPolicy
  view.setScrapingValue(view.scrapingRows('音乐').at(-1), 'skip')
  view.musicEnabled = false
  assert.equal(view.scrapingRows('音乐').length, 0)
  assert.equal(view.scrapingGroups().length, 4)
  assert.equal(view.scrapingChanged(), false)
  assert.equal(policy.update(view.scrapingDraft, policy, false), null)
  view.setScrapingValue(view.scrapingRows('电影')[0], 'skip')
  values.ScrapingSwitchs = { movie_nfo: 'overwrite' }
  await view.saveScrapingSettings()
  assert.match(view.scrapingNotice, /失败/)
  values.ScrapingSwitchs = { movie_nfo: true }
  repo.nativePasskeySessionGeneration++
  await view.saveScrapingSettings()
  assert.equal(writes.length, 0)
  const loading = view.loadScrapingSettings()
  view.closeScrapingSheet()
  await loading
  assert.equal(view.scrapingPolicy, null)
  assert.equal(view.showScrapingSheet, false)
  repo.isSuperuser = false
  await view.loadScrapingSettings()
  assert.equal(view.showScrapingSheet, false)
})

test('高级设置未知不可写，成功快照仅保存修改字段，不把缺项或null展示默认写回', async () => {
  const { repo, writes } = repository()
  const view = page(repo)
  const get = repo.get
  repo.get = async () => ({ status: 500, body: '{}' })
  await view.openSystemEnvSheet()
  await view.saveSystemEnvSettings()
  assert.equal(view.sysEnvLoaded, false)
  assert.equal(writes.length, 0)
  repo.get = get
  await view.openSystemEnvSheet()
  await view.saveSystemEnvSettings()
  assert.equal(writes.length, 0)
  await view.openSystemEnvSheet()
  view.setSystemValue('DEBUG', 'true')
  view.setSystemValue('GITHUB_PROXY', 'not-provided-by-server')
  await view.saveSystemEnvSettings()
  assert.deepEqual(writes[0], { key: 'env', value: { DEBUG: true } })
  for (const data of [{}, { VERSION: '3', DEBUG: {} }, { VERSION: '3', TRANSFER_THREADS: [] }]) {
    repo.get = async () => response(data)
    await assert.rejects(() => repo.fetchSystemEnv())
  }
})

test('智能助手设置独立读写模型组，非管理员仅在允许悬浮入口时打开', async () => {
  const { repo, writes, env } = repository()
  Object.assign(env, { AI_AGENT_ENABLE: true, LLM_MODEL: 'synthetic' })
  const send = repo.postJson
  repo.postJson = async (segments, body) => {
    Object.assign(env, JSON.parse(body))
    return send(segments, body)
  }
  const view = page(repo)
  await view.openSystemEnvSheet()
  assert.equal(view.systemRows('智能助手').length, 0)
  assert.equal(view.systemRows('模型与音频').length, 0)
  view.setSystemValue('LLM_MODEL', 'outside-scope')
  assert.equal(view.sysDraft.LLM_MODEL, 'synthetic')
  view.closeSystemEnvSheet()

  await view.openAssistantSettingsSheet()
  assert.deepEqual(Array.from(view.systemGroups()), ['智能助手', '模型与音频'])
  view.setSystemValue('LLM_MODEL', 'updated-model')
  view.setSystemValue('DEBUG', 'true')
  await view.saveSystemEnvSettings()
  assert.deepEqual(writes, [{ key: 'env', value: { LLM_MODEL: 'updated-model' } }])

  repo.isSuperuser = false
  view.isSuperuser = false
  let reads = 0
  const get = repo.get
  repo.get = async segments => {
    reads++
    return get(segments)
  }
  await view.openAssistantSettingsSheet()
  assert.equal(view.showSystemEnvSheet, false)
  view.agentFloatingAvailable = true
  await view.openAssistantSettingsSheet()
  assert.equal(view.showSystemEnvSheet, true)
  assert.equal(view.sysEnvLoaded, false)
  assert.equal(view.sysPolicy, null)
  assert.equal(reads, 0)
})

test('APP_AGENT_ENABLE 关闭后管理与普通账号均不可打开助手，关闭在途配置不影响高级设置', async () => {
  const { repo, writes } = repository()
  const view = page(repo)
  const original = repo.readSystemPolicy.bind(repo)
  let reads = 0
  repo.readSystemPolicy = async owner => { reads++; return original(owner) }
  view.appAgentEnabled = false
  view.agentFloatingAvailable = true
  for (const admin of [false, true]) {
    view.isSuperuser = repo.isSuperuser = admin
    assert.equal(view.canOpenAssistantSettings(), false)
    await view.openAssistantSettingsSheet()
    await view.openScopedSystemEnvSheet('assistant')
    assert.ok(!view.showSystemEnvSheet)
  }
  assert.equal(reads, 0)
  await view.openSystemEnvSheet()
  view.onAppAgentPolicyChanged()
  assert.equal(view.showSystemEnvSheet, true)
  assert.equal(view.sysEnvLoaded, true)
  view.closeSystemEnvSheet()
  view.appAgentEnabled = true
  view.agentFloatingAvailable = false
  assert.equal(view.canOpenAssistantSettings(), true)
  const result = await original(repo.settingsSessionGeneration())
  let resolvePolicy
  repo.readSystemPolicy = () => new Promise(resolve => { resolvePolicy = resolve })
  const pending = view.openAssistantSettingsSheet()
  view.showLlmAuthSheet = view.showAgentMcpSheet = view.showLlmModelPicker = true
  view.appAgentEnabled = false
  view.onAppAgentPolicyChanged()
  resolvePolicy(result)
  await pending
  await view.saveSystemEnvSettings()
  assert.equal(view.showSystemEnvSheet || view.showLlmAuthSheet || view.showAgentMcpSheet || view.showLlmModelPicker, false)
  assert.equal(view.sysPolicy, null)
  assert.equal(view.sysEnvLoaded, false)
  assert.deepEqual(Object.keys(view.sysDraft), [])
  assert.equal(writes.length, 0)
})

test('默认规则读取失败不创建编辑器；成功规则的未知字段保存时保留', async () => {
  const { repo, writes } = repository()
  const view = page(repo)
  view.showSubscribeSearchSheet = true
  const get = repo.get
  for (const failure of failures) {
    repo.get = async () => failure
    await view.openDefaultSubscribeRuleEditor('电影')
    assert.equal(view.showDefaultSubscribeRuleSheet, undefined)
    assert.match(view.subRulesNotice, /失败/)
  }
  repo.get = get
  await view.openDefaultSubscribeRuleEditor('电影')
  assert.equal(view.showDefaultSubscribeRuleSheet, true)
  await repo.saveDefaultSubscribeConfig('电影', view.defaultSubscribeRuleDraft)
  assert.equal(writes[0].value.custom_extension, 'preserved')
})

test('数组配置写前读取失败或结构损坏时，新增、编辑、删除都不能发送覆盖请求', async () => {
  const { repo, writes } = repository()
  const item = { name: 'synthetic', type: 'qbittorrent', host: 'http://synthetic', username: '', password: '', apikey: '', playHost: '', enabled: true, isDefault: false, rawJson: '{}', downloader: { category: false, sequentail: false, forceResume: false, firstLastPiece: false, incompleteFilesExt: true, renamePartialFiles: true, mappings: [] } }
  const actions = [() => repo.saveDownloader(item, null, repo.settingsSessionGeneration()), () => repo.saveDownloader(item, 'old', repo.settingsSessionGeneration()), () => repo.deleteDownloader('old', '{"name":"old"}', repo.settingsSessionGeneration()),
    () => repo.saveMediaServer(item, null, repo.settingsSessionGeneration()), () => repo.saveMediaServer(item, 'old', repo.settingsSessionGeneration()), () => repo.deleteMediaServer('old', item.rawJson, repo.settingsSessionGeneration()),
    () => repo.saveNotificationChannel('new', 'telegram', true, null), () => repo.deleteNotificationChannel('old')]
  for (const failure of [...failures, response({ value: [null] }), response({ value: {} })]) {
    repo.get = async () => failure
    for (const action of actions) await assert.rejects(action)
    assert.equal(writes.length, 0)
  }
  repo.get = async () => response({ value: [{ name: 'existing', type: 'qbittorrent', enabled: true, default: true, extra: { preserved: true }, config: { host: 'http://old' }, path_mapping: [] }] })
  await repo.saveDownloader(item, null, repo.settingsSessionGeneration())
  assert.equal(writes[0].value.length, 2)
  assert.deepEqual(writes[0].value[0].extra, { preserved: true })
})

test('服务数组嵌套配置或已知字段类型损坏时，编辑与删除都不降格为空配置', async () => {
  const { repo, writes } = repository()
  const item = { name: 'synthetic', type: 'qbittorrent', host: 'http://synthetic', username: '', password: '', apikey: '', playHost: '', enabled: true, isDefault: false, rawJson: '{}', downloader: { category: false, sequentail: false, forceResume: false, firstLastPiece: false, incompleteFilesExt: true, renamePartialFiles: true, mappings: [] } }
  for (const entry of [{ name: 'old', config: [] }, { name: 'old', config: 42 }, { name: 'old', enabled: 'false' },
    { name: 'old', default: 0 }, { name: 'old', config: { host: ['bad'] } }]) {
    repo.get = async () => response({ value: [entry] })
    await assert.rejects(() => repo.saveDownloader(item, 'old', repo.settingsSessionGeneration()))
    await assert.rejects(() => repo.deleteDownloader('old', '{"name":"old"}', repo.settingsSessionGeneration()))
    await assert.rejects(() => repo.saveMediaServer(item, 'old', repo.settingsSessionGeneration()))
    assert.equal(writes.length, 0)
  }
  repo.get = async () => response({ value: [{ name: 'old', type: 'telegram', enabled: true,
    config: { extension: { keep: true }, retry: 3, enabled: false, token: 'synthetic' }, switchs: [] }] })
  const notification = (await repo.fetchSystemSettingList('Notifications'))[0]
  assert.equal(notification.config.extension, undefined)
  await repo.saveNotificationChannel('old', 'telegram', true, 'old', notification.config, [])
  assert.deepEqual(writes[0].value[0].config, { extension: { keep: true }, retry: 3, enabled: false, token: 'synthetic' })
})

test('写入业务失败及非法成功页不报告成功，通知保存失败保持编辑器与草稿', async () => {
  const { repo } = repository()
  for (const failure of [{ status: 200, body: '{"success":false}' }, { status: 200, body: 'broken' }, { status: 500, body: '{}' }]) {
    repo.postJson = async () => failure
    assert.equal(await repo.saveSystemSettingScalar('SEARCH_SOURCE', '"douban"'), false)
    assert.equal(await repo.saveSystemSettingNumberArray('RssSites', []), false)
    const original = await repo.readScrapingPolicy(repo.settingsSessionGeneration())
    await assert.rejects(() => repo.saveScrapingPolicy(original, { ...original.initial, movie_nfo: 'skip' }))
    assert.equal(await repo.saveSystemEnv({}), false)
  }
  for (const malformed of [{}, { success: false }, { success: 'true' }, { success: 1 }, { success: null }]) {
    const { repo, writes } = repository()
    repo.postJson = async () => ({ status: 200, body: JSON.stringify(malformed) })
    assert.equal(await repo.saveSystemSettingScalar('SEARCH_SOURCE', '"douban"'), false)
    assert.equal(await repo.saveSystemSettingNumberArray('RssSites', []), false)
    const original = await repo.readScrapingPolicy(repo.settingsSessionGeneration())
    await assert.rejects(() => repo.saveScrapingPolicy(original, { ...original.initial, movie_nfo: 'skip' }))
    assert.equal(await repo.saveSystemEnv({}), false)
    assert.equal(writes.length, 0)
  }
  const view = page(repo)
  Object.assign(view, { notifSaving: false, notifName: 'synthetic', notifType: 'telegram', notifCreate: true, notifConfigMap: { token: 'synthetic' }, showNotifEditorSheet: true })
  repo.get = async () => { throw new Error('synthetic timeout') }
  await view.saveNotifChannel()
  assert.equal(view.notifSaving, false)
  assert.equal(view.showNotifEditorSheet, true)
  assert.equal(view.notifConfigMap.token, 'synthetic')
})

test('通知列表读取不把损坏嵌套配置当成可编辑空参数', async () => {
  const { repo } = repository()
  repo.get = async segments => segments.at(-1) === 'Notifications'
    ? response({ value: [{ name: 'invalid', config: [] }] })
    : response({ value: [] })
  await assert.rejects(() => repo.fetchSystemSettingList('Notifications'))
})

test('弹幕清缓存必须有严格回执，统计回读保留全部草稿且离页迟到响应无效', async () => {
  const { repo } = repository()
  repo.danmakuCommentsCache = new Map([['preserved', {}]])
  for (const reply of [{ status: 200, body: '{}' }, { status: 200, body: '{"success":"true","data":{"removed_files":1,"freed_bytes":2}}' },
    response({}), response({ removed_files: '1', freed_bytes: 2 }), response({ removed_files: -1, freed_bytes: 2 })]) {
    repo.deleteReq = async () => reply
    await assert.rejects(() => repo.clearDanmakuCache())
    assert.equal(repo.danmakuCommentsCache.size, 1)
  }
  repo.deleteReq = async () => response({ removed_files: 2, freed_bytes: 15 })
  assert.equal((await repo.clearDanmakuCache()).removedFiles, 2)
  const view = page(repo)
  Object.assign(view, { dmLoaded: true, showDanmakuAdminSheet: true, dmBaseUrl: 'unsaved-url', dmTokenValue: 'synthetic-draft',
    dmAppSecret: 'synthetic-secret', dmCacheTtl: '36', dmCacheFiles: 4, dmCacheBytes: 99, dmCacheMaxStat: 512 })
  repo.fetchDanmakuConfig = async () => ({ enabled: false, apiBaseUrl: 'server-url', cacheStats: { fileCount: 1, totalBytes: 7, maxMb: 128 } })
  await view.clearDanmakuCacheNow()
  assert.equal(view.dmBaseUrl, 'unsaved-url')
  assert.equal(view.dmTokenValue, 'synthetic-draft')
  assert.equal(view.dmAppSecret, 'synthetic-secret')
  assert.equal(view.dmCacheTtl, '36')
  assert.equal(view.dmCacheFiles, 1)
  assert.equal(view.dmBusy, false)
  let release
  repo.fetchDanmakuConfig = async () => new Promise(resolve => { release = resolve })
  const pending = view.clearDanmakuCacheNow()
  await new Promise(resolve => setImmediate(resolve))
  view.dmLoadSeq++
  view.showDanmakuAdminSheet = false
  view.dmCacheFiles = 88
  release({ cacheStats: { fileCount: 1, totalBytes: 7, maxMb: 128 } })
  await pending
  assert.equal(view.dmCacheFiles, 88)
})

test('弹幕配置读取失败/不完整时不开放保存资格，重试读取成功后才应用表单', async () => {
  const { repo } = repository()
  const view = page(repo)
  repo.get = async () => response({})
  await assert.rejects(() => repo.fetchDanmakuConfig())
  view.openDanmakuAdminSheet()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(view.dmLoading, false)
  assert.equal(view.dmLoaded, false)
  const data = { enabled: false, api_base_url: '', auth_mode: 'none', app_id: '', has_app_secret: false, token_header: 'Authorization',
    token_prefix: 'Bearer ', has_token: false, with_related: true, ch_convert: 1, cache_ttl_hours: 24, cache_max_mb: 512,
    timeout_seconds: 10, use_proxy: false, verify_tls: true }
  repo.get = async () => response(data)
  view.openDanmakuAdminSheet()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(view.dmLoaded, true)
  assert.equal(view.dmBaseUrl, '')
  assert.match(pageSource, /\.enabled\(!this\.dmBusy && this\.dmLoaded\)/)
  assert.match(pageSource, /if \(this\.dmBusy \|\| !this\.dmLoaded\) \{ return; \}/)
})

/** 执行编辑器生产草稿与保存方法，传输使用测试仓库。 */
function musicEditor(repo, item, isDefaultRule) {
  const source = fs.readFileSync(path.join(root, 'harmony/features/subscribe/src/main/ets/HarmonySubscribeEditorSheet.ets'), 'utf8')
  const methods = ['hydrateFromItem', 'validInterval', 'validNumber', 'validSeason', 'validDraft', 'buildUpdatedItem', 'handleSave'].map(name => {
    const start = source.search(new RegExp('^  private (?:async )?' + name + '\\(', 'm'))
    assert.ok(start >= 0)
    return source.slice(start, source.indexOf('\n  }', start) + 4)
  })
  const exports = {}
  vm.runInNewContext(compile('exports.Editor = class { ' + methods.join('\n') + ' }'), {
    exports, MoviePilotRepository: { shared: () => repo, normalizeSubscribeFilterOption: repo.constructor.normalizeSubscribeFilterOption },
  })
  const editor = Object.assign(new exports.Editor(), { item, resourceSearchEnable: true, isDefaultRule, dismissed: false,
    onSaved: updated => { editor.saved = updated }, onDismiss: () => { editor.dismissed = true } })
  editor.hydrateFromItem()
  return editor
}

test('音乐默认规则保存五项后重新读取，保留旧扩展字段和站点，兼容旧开关', async () => {
  const { repo, values, writes } = repository()
  values.DefaultMusicSubscribeConfig = { audio_format: 'CUSTOM', sites: [17], extension: 'keep', show_edit_dialog: '1', best_version: 1 }
  const editor = musicEditor(repo, await repo.fetchDefaultSubscribeConfig('音乐'), true)
  assert.equal(editor.edAudioFormat, 'CUSTOM')
  assert.equal(editor.edShowEditDialog, true)
  assert.equal(editor.edBestVersion, true)
  Object.assign(editor, { edAudioQuality: 'hires|lossless', edAudioFormat: 'AIFF', edMinBitrate: 320000, edMinBitDepth: 24, edMinSampleRate: 176400 })
  await editor.handleSave()
  assert.equal(editor.dismissed, true)
  assert.equal(writes[0].key, 'DefaultMusicSubscribeConfig')
  values.DefaultMusicSubscribeConfig = writes[0].value
  assert.equal(writes[0].value.extension, 'keep')
  assert.deepEqual(writes[0].value.sites, [17])
  const reopened = musicEditor(repo, await repo.fetchDefaultSubscribeConfig('音乐'), true)
  assert.deepEqual([reopened.edAudioQuality, reopened.edAudioFormat, reopened.edMinBitrate, reopened.edMinBitDepth, reopened.edMinSampleRate],
    ['hires|lossless', 'AIFF', 320000, 24, 176400])
  Object.assign(reopened, { edAudioQuality: '', edAudioFormat: '', edMinBitrate: 0, edMinBitDepth: 0, edMinSampleRate: 0 })
  await reopened.handleSave()
  for (const key of ['audio_quality', 'audio_format', 'min_bitrate', 'min_bit_depth', 'min_sample_rate']) assert.equal(writes[1].value[key], null)
})

test('剧集组和分类按当前来源与媒体类型查询，过滤缺失、重复和失败回执', async () => {
  const { repo } = repository()
  const requests = []
  const show = repo.parseSubscribeRecord({ id: 12, name: '合成剧集', type: '电视剧', media_source: 'tmdb', media_id: '123' })
  repo.get = async segments => {
    requests.push(segments.join('/'))
    return segments[1] === 'groups' ? response([{ id: 'eg-1', name: '正篇', group_count: 2, episode_count: 24 },
      { id: 'eg-1' }, { name: '无标识' }, { id: 3, name: '正篇' }]) : response({ 电视剧: ['动画', '合成剧', '动画', 3], 电影: ['外语片'] })
  }
  assert.deepEqual(Array.from(await repo.fetchSubscriptionCategories('电视剧'), item => item.value), ['动画', '合成剧'])
  const groups = await repo.fetchSubscriptionEpisodeGroups(show)
  assert.deepEqual(Array.from(groups, item => item.value), ['eg-1', '3'])
  assert.equal(groups[0].label, '正篇（2 季 · 24 集）')
  for (const other of [{ type: '电影' }, { mediaSource: 'douban' }, { mediaId: 'abc' }]) {
    assert.equal((await repo.fetchSubscriptionEpisodeGroups({ ...show, ...other })).length, 0)
  }
  assert.deepEqual(requests, ['media/category', 'media/groups/123'])
  repo.get = async () => ({ status: 200, body: JSON.stringify({ success: false, data: [{ id: '无效' }] }) })
  assert.equal((await repo.fetchSubscriptionEpisodeGroups(show)).length, 0)
  repo.get = async () => response({ 电视剧: { 动画: {} } })
  assert.equal((await repo.fetchSubscriptionCategories('电视剧'))[0].value, '动画')
})

test('季号未填和特别篇分别写回，分类改选或清空不得带旧 ID，非法输入保留在草稿', async () => {
  const { repo, writes } = repository()
  repo.putJson = async (segments, body) => { writes.push(JSON.parse(body)); return response(null) }
  const show = repo.parseSubscribeRecord({ id: 12, name: '合成剧集', type: '电视剧', season: null,
    media_category_id: 'old', media_category: '旧分类', episode_group: 'legacy' })
  const editor = musicEditor(repo, show, false)
  assert.equal(editor.edSeason, '')
  for (const patch of [{ edSeason: '-1' }, { edSeason: '101' }, { edTotalEp: '1.5' }, { edStartEp: '1e2' }]) {
    const invalid = Object.assign(musicEditor(repo, show, false), patch)
    await invalid.handleSave()
    assert.equal(invalid.dismissed, false)
    assert.equal(writes.length, 0)
  }
  await editor.handleSave()
  assert.equal(writes[0].season, null)
  assert.equal(writes[0].episode_group, 'legacy')
  assert.equal('media_category' in writes[0], false)
  const selected = Object.assign(musicEditor(repo, show, false), { edSeason: '0', edMediaCategory: '新分类', edEpGroup: 'eg-1' })
  await selected.handleSave()
  assert.equal(writes[1].season, 0)
  assert.equal(writes[1].media_category, '新分类')
  assert.equal(writes[1].episode_group, 'eg-1')
  const reopened = musicEditor(repo, repo.parseSubscribeRecord(writes[1]), false)
  assert.equal(reopened.edSeason, '0')
  Object.assign(reopened, { edSeason: '', edMediaCategory: '' })
  await reopened.handleSave()
  assert.equal(writes[2].season, null)
  assert.equal(writes[2].media_category, null)
  for (const body of writes) assert.equal('media_category_id' in body, false)
})

test('默认规则和单条编辑只接受整数小时，明确切回系统传 null，隐藏时保留原值', async () => {
  const { repo, values, writes } = repository()
  values.DefaultMovieSubscribeConfig = { search_interval: 12, sites: [7] }
  const single = repo.parseSubscribeRecord({ id: 48, name: '合成剧集', type: '电视剧', season: 0, search_interval: 12 })
  repo.putJson = async (segments, body) => { writes.push({ value: JSON.parse(body) }); return response(null) }
  for (const defaults of [true, false]) {
    const item = defaults ? await repo.fetchDefaultSubscribeConfig('电影') : single
    for (const raw of ['', '0', '-1', '1.5', '1e2', '8761', '999999999999']) {
      const editor = musicEditor(repo, item, defaults)
      assert.equal(editor.edInterval, '12')
      editor.edInterval = raw
      const count = writes.length
      await editor.handleSave()
      assert.equal(writes.length, count)
      assert.equal(editor.dismissed, false)
    }
    for (const raw of ['1', '7', '8760', null]) {
      const editor = musicEditor(repo, item, defaults)
      editor.edInterval = raw
      await editor.handleSave()
      assert.equal(editor.dismissed, true)
      assert.equal(writes.at(-1).value.search_interval, raw === null ? null : Number(raw))
    }
    const hidden = musicEditor(repo, item, defaults)
    Object.assign(hidden, { resourceSearchEnable: false, edInterval: '', edInclude: '测试' })
    await hidden.handleSave()
    assert.equal(hidden.dismissed, true)
    assert.equal(writes.at(-1).value.search_interval, 12)
  }
})

test('音乐单条规则拒绝业务失败和非 JSON 回执，重试成功才关闭和清缓存，清空传 null', async () => {
  const { repo, writes } = repository()
  const item = repo.parseSubscribeRecord({ id: 48, name: '合成专辑', type: '音乐', audio_format: 'WMA', min_sample_rate: 88200, min_bit_depth: 16 })
  const editor = musicEditor(repo, item, false)
  repo.cachedSubscriptions = [item]
  editor.edAudioFormat = 'PCM'
  for (const body of ['{"success":false}', 'bad', '{}']) {
    repo.putJson = async () => ({ status: 200, body })
    await editor.handleSave()
    assert.equal(editor.dismissed, false)
    assert.equal(editor.edAudioFormat, 'PCM')
    assert.ok(editor.errorTip)
    assert.equal(repo.cachedSubscriptions.length, 1)
  }
  repo.putJson = async (segments, body) => { writes.push(JSON.parse(body)); return response(null) }
  await editor.handleSave()
  assert.equal(editor.dismissed, true)
  assert.equal(repo.cachedSubscriptions, null)
  assert.equal(writes[0].id, 48)
  assert.equal(writes[0].audio_format, 'PCM')
  assert.equal(writes[0].min_sample_rate, 88200)
  const reopened = musicEditor(repo, repo.parseSubscribeRecord(writes[0]), false)
  Object.assign(reopened, { edAudioFormat: '', edMinSampleRate: 0, edMinBitDepth: 0 })
  await reopened.handleSave()
  for (const key of ['audio_quality', 'audio_format', 'min_bitrate', 'min_bit_depth', 'min_sample_rate']) assert.equal(writes[1][key], null)
})

/** 运行专辑弹窗的实际订阅流程，详情读取失败时保留已经创建的订阅。 */
function musicSubscriptionSheet(repo) {
  const source = fs.readFileSync(path.join(root, 'harmony/features/discover/src/main/ets/MusicSheets.ets'), 'utf8')
  const start = source.indexOf('  private async handleToggleSubscribe(')
  assert.ok(start >= 0)
  const exports = {}
  vm.runInNewContext(compile('exports.Sheet = class { ' + source.slice(start, source.indexOf('\n  }', start) + 4) + ' }'), {
    exports, MoviePilotRepository: { shared: () => repo, allowsMediaSource: () => true },
  })
  return Object.assign(new exports.Sheet(), { albumDetail: { title: '合成专辑', mediaId: 'alb', mediaSource: 'musicbrainz',
    year: '2026', totalTracks: 9 }, isSubscribed: false, showSubscribeEditorSheet: false })
}

test('快捷订阅由服务端继承默认规则，仅打开对应 ID 的有效详情，读取失败不重发创建', async () => {
  const { repo } = repository()
  const detail = { id: 57, name: '合成专辑', type: '音乐', min_sample_rate: 176400, search_interval: 7 }
  const posts = []
  repo.postJson = async (segments, body) => { posts.push(JSON.parse(body)); return response({ id: 57 }) }
  for (const read of [async () => { throw new Error('offline') }, async () => response({ ...detail, id: 58 }),
    async () => ({ status: 200, body: JSON.stringify({ success: false, data: detail }) }), async () => response({ id: 57 })]) {
    repo.get = async segments => segments[0] === 'system' ? response({ value: { show_edit_dialog: 1 } }) : read()
    const sheet = musicSubscriptionSheet(repo)
    await sheet.handleToggleSubscribe()
    assert.equal(sheet.isSubscribed, true)
    assert.match(sheet.statusTip, /规则读取失败/)
    assert.equal(sheet.showSubscribeEditorSheet, false)
    assert.equal(sheet.mutatingSubscribe, false)
  }
  repo.get = async segments => segments[0] === 'system' ? response({ value: { show_edit_dialog: true } }) : response(detail)
  const sheet = musicSubscriptionSheet(repo)
  await sheet.handleToggleSubscribe()
  assert.equal(sheet.showSubscribeEditorSheet, true)
  assert.equal(sheet.activeSubscribeEditor.interval, 7)
  assert.equal(sheet.activeSubscribeEditor.minSampleRate, 176400)
  assert.equal(posts.length, 5)
  for (const post of posts) {
    assert.equal(post.music_type, 'album')
    assert.equal(post.total_tracks, 9)
    assert.equal('best_version' in post, false)
    assert.equal('search_interval' in post, false)
  }
  for (const body of ['bad', '{}', '{"success":"true"}', '{"success":false}']) {
    repo.postJson = async () => ({ status: 200, body })
    const refused = musicSubscriptionSheet(repo)
    await refused.handleToggleSubscribe()
    assert.equal(refused.isSubscribed, false)
    assert.equal(refused.showSubscribeEditorSheet, false)
  }
})

/** 执行订阅页真实选择、详情读取与退出方法，菜单和网络使用可控制的替身。 */
function subscriptionPage(repo) {
  const source = fs.readFileSync(path.join(root, 'harmony/features/subscribe/src/main/ets/SubscribePages.ets'), 'utf8')
  const methods = ['chooseDefaultRule', 'onRulePermissionChanged', 'openEditor', 'finishEditing', 'aboutToDisappear', 'invalidatePopularPage'].map(name => {
    const start = source.search(new RegExp('^  (?:private )?(?:async )?' + name + '\\(', 'm'))
    assert.ok(start >= 0)
    return source.slice(start, source.indexOf('\n  }', start) + 4)
  })
  const exports = {}
  vm.runInNewContext(compile('exports.Page = class { ' + methods.join('\n') + ' }'), {
    exports, MoviePilotRepository: { shared: () => repo, allowsMediaType: () => true },
  })
  const page = Object.assign(new exports.Page(), { editorRequest: 0, popularGeneration: 0, canAdmin: true, musicEnabled: true, showEditor: false,
    getUIContext: () => ({ getPromptAction: () => ({ showActionMenu: async options => {
      page.choices = Array.from(options.buttons, button => button.text)
      return { index: 2 }
    } }) }), openFilesSheet: item => { page.files = item } })
  return page
}

test('订阅页默认规则仅管理员可用，关闭音乐不提供音乐入口，单条从详情进入并可转到文件', async () => {
  const { repo, values } = repository()
  values.DefaultMusicSubscribeConfig = { min_sample_rate: 176400 }
  const page = subscriptionPage(repo)
  page.canAdmin = false
  await page.chooseDefaultRule()
  assert.equal(page.choices, undefined)
  page.canAdmin = true
  page.musicEnabled = false
  await page.chooseDefaultRule()
  assert.deepEqual(page.choices, ['电影默认订阅规则', '电视剧默认订阅规则'])
  assert.equal(page.showEditor, false)
  page.musicEnabled = true
  await page.chooseDefaultRule()
  assert.equal(page.choices[2], '音乐默认订阅规则')
  assert.equal(page.showEditor && page.editingDefault, true)
  assert.equal(page.editingSub.minSampleRate, 176400)
  page.canAdmin = false
  page.onRulePermissionChanged()
  assert.equal(page.showEditor, false)
  page.finishEditing()
  repo.get = async segments => response({ id: 32, type: '音乐', name: '专辑', audio_format: 'PCM' })
  for (const [type, id] of [['音乐', 33], ['电影', 32]]) {
    await page.openEditor(type, id)
    assert.equal(page.showEditor, false)
    assert.match(page.feedbackMsg, /失败/)
  }
  await page.openEditor('音乐', 32)
  assert.equal(page.showEditor, true)
  assert.equal(page.editingDefault, false)
  assert.equal(page.editingSub.audioFormat, 'PCM')
  page.pendingFiles = page.editingSub
  page.finishEditing()
  assert.equal(page.files.id, 32)
  assert.equal(page.pendingFiles, null)
})

test('订阅页拒绝过期响应，权限变化或读取失败时不进入可保存表单', async () => {
  for (const reason of ['denied', 'logout', 'disabled', 'disappeared', 'failed', 'replaced']) {
    const { repo } = repository()
    let epoch = 2
    repo.authLifecycleGeneration = () => epoch
    const page = subscriptionPage(repo)
    let resolve
    repo.fetchDefaultSubscribeConfig = () => new Promise(done => { resolve = done })
    const pending = page.openEditor('音乐')
    if (reason === 'denied') { page.canAdmin = false; page.onRulePermissionChanged() }
    if (reason === 'logout') epoch++
    if (reason === 'disabled') page.musicEnabled = false
    if (reason === 'disappeared') page.aboutToDisappear()
    if (reason === 'replaced') {
      repo.fetchDefaultSubscribeConfig = async () => ({ type: '电影', id: 0 })
      await page.openEditor('电影')
    }
    resolve(reason === 'failed' ? null : { type: '音乐', id: 0 })
    await pending
    assert.equal(page.showEditor, reason === 'replaced', reason)
    if (reason === 'replaced') assert.equal(page.editingSub.type, '电影')
  }
})

/** 构造完整用户快照，在真实保存方法的请求边界回读最终 JSON。 */
function userFixture() {
  const { repo } = repository()
  repo.userName = 'admin'
  repo.isSuperuser = true
  const user = { id: 20, name: 'member', email: 'before@example.test', is_active: true, is_superuser: false,
    is_otp: true, avatar: 'avatar.png', settings: { theme: 'dark', telegram_userid: 123 },
    permissions: { search: false, features: { 'plugin.demo.main': false, 'subscribe.music': false } } }
  const writes = []
  repo.get = async () => response([{ ...user, unrelated: 'ignored' }])
  repo.putJson = repo.postJson = async (path, body, slash) => {
    assert.equal(path.join('/'), 'user')
    assert.equal(slash, true)
    writes.push(JSON.parse(body))
    return response(null)
  }
  return { repo, user, writes, editor: page(repo) }
}

test('资源功能关闭时管理权限批量选择不更改站点与下载，内置模块编辑保留隐藏值', async () => {
  const { repo, editor } = userFixture()
  const [member] = await repo.fetchUsers()
  editor.openUserEditor(member)
  editor.resourceSearchEnable = false
  editor.selectUserCategory('manage', false)
  assert.equal(editor.userEditorFeatures['manage.downloading'], true)
  assert.equal(editor.userEditorFeatures['manage.site'], true)
  assert.equal(editor.userEditorFeatures['manage.workflow'], false)
  assert.deepEqual(Array.from(editor.visibleUserFeatures('search')), [])
  const env = { VERSION: '3', DEBUG: false, MUSIC_ENABLE: true, MUSIC_SITE_ACCESS_ENABLE: true,
    MODULE_ENABLE: { IndexerModule: true, RedisModule: true, SubtitleModule: true } }
  const modules = Object.keys(env.MODULE_ENABLE).map(id => ({ id, name: id, enabled: true }))
  const policy = new systemTypes.SystemPolicy(1, env, modules)
  const draft = { ...policy.initial, 'module:IndexerModule': 'false', 'module:RedisModule': 'false', MUSIC_SITE_ACCESS_ENABLE: 'false' }
  const changed = JSON.parse(JSON.stringify(policy.patch(draft, policy, false)))
  assert.deepEqual(changed, { MODULE_ENABLE: { IndexerModule: true, RedisModule: false, SubtitleModule: true } })
})

test('用户编辑只改邮箱不物化缺省权限，明确清空渠道和批量选择保留隐藏项及插件权限', async () => {
  const { repo, user, writes, editor } = userFixture()
  const [member] = await repo.fetchUsers()
  editor.openUserEditor(member)
  assert.equal(editor.userEditorProfile.telegram_userid, '123')
  assert.equal(editor.userEditorFeatures['manage.site'], true)
  editor.userEditorEmail = 'after@example.test'
  await editor.saveUserForm()
  assert.deepEqual(writes[0], { ...user, email: 'after@example.test' })
  editor.openUserEditor(member)
  editor.musicEnabled = false
  editor.userEditorProfile.telegram_userid = ''
  editor.userEditorProfile.nickname = 'Nickname'
  editor.setUserCategory('manage', true)
  editor.selectUserCategory('subscribe', false)
  editor.setUserFeatures(['subscribe.movie'], true)
  editor.setUserCategory('subscribe', false)
  editor.setUserCategory('subscribe', true)
  await editor.saveUserForm()
  assert.deepEqual(writes[1].settings, { ...user.settings, nickname: 'Nickname', telegram_userid: null })
  assert.deepEqual(writes[1].permissions, { search: false, manage: true, features: { ...user.permissions.features,
    'subscribe.tv': false, 'subscribe.share': false, 'subscribe.calendar': false } })
})

test('用户新增校验两次输入，失效回执保留草稿并清除密码，拒绝跨登录写入和管理员删除', async () => {
  const { repo, editor, writes } = userFixture()
  const [member] = await repo.fetchUsers()
  editor.openUserEditor(null)
  editor.userEditorName = 'new'
  editor.userEditorPassword = 'synthetic'
  assert.equal(editor.canSubmitUserForm(), false)
  editor.userEditorConfirmation = 'synthetic'
  editor.setUserFeatures(['subscribe.tv'], false)
  await editor.saveUserForm()
  assert.equal(writes.length, 1)
  assert.equal(writes[0].id, undefined)
  assert.equal(writes[0].permissions.features['subscribe.tv'], false)
  editor.openUserEditor(member)
  const originalPut = repo.putJson
  for (const reply of [{ status: 500, body: '{"success":true}' }, { status: 200, body: 'broken' },
    { status: 200, body: '{"success":false}' }, { status: 200, body: '{}' }, { status: 200, body: '{"success":"true"}' }]) {
    repo.putJson = async () => reply
    editor.userEditorPassword = editor.userEditorConfirmation = 'synthetic'
    await editor.saveUserForm()
    assert.equal(editor.showUserEditorSheet, true)
    assert.equal(editor.userEditorPassword, '')
    assert.equal(editor.userEditorConfirmation, '')
    assert.ok(editor.userEditorError)
  }
  repo.putJson = originalPut
  repo.deleteReq = async () => { writes.push('DELETE'); return response(null) }
  assert.equal((await repo.deleteUser({ ...member, isSuperuser: true })).ok, false)
  assert.equal((await repo.deleteUser({ ...member, name: 'admin' })).ok, false)
  repo.nativePasskeySessionGeneration++
  await editor.saveUserForm()
  assert.equal((await repo.deleteUser(member)).ok, false)
  assert.equal(writes.length, 1)
})

test('用户列表拒绝重复或不完整身份，迟到的保存失败不能覆盖新表单', async () => {
  const { repo, editor, user } = userFixture()
  const [member] = await repo.fetchUsers()
  for (const rows of [[user, user], [{ ...user, settings: [] }], [{ ...user, id: 0 }], [{ ...user, permissions: { features: [] } }]]) {
    repo.get = async () => response(rows)
    await assert.rejects(repo.fetchUsers())
  }
  editor.openUserEditor(member)
  let finish
  repo.putJson = () => new Promise(resolve => { finish = resolve })
  const saving = editor.saveUserForm()
  editor.openUserEditor(null)
  editor.userEditorName = 'new draft'
  finish({ status: 500, body: '{}' })
  await saving
  assert.equal(editor.userEditorName, 'new draft')
  assert.equal(editor.userEditorError, '')
  assert.equal(editor.showUserEditorSheet, true)
})

test('高级设置保留未知模块，兼容旧更新开关并在部分成功后只重试失败项', async () => {
  const { repo, env, writes } = repository()
  const view = page(repo)
  Object.assign(env, { MODULE_ENABLE: { legacy: false }, DB_TYPE: 'postgresql', DB_WAL_ENABLE: false,
    MOVIEPILOT_AUTO_UPDATE: true, GITHUB_TOKEN: null, SECURITY_IMAGE_DOMAINS: [], LOG_BACKUP_COUNT: 3 })
  const modules = [{ id: 'demo', name: '演示', enabled: true }]
  repo.get = async path => response(path.at(-1) === 'env' ? env : { modules })
  repo.postJson = async (path, body) => {
    writes.push(JSON.parse(body))
    env.DEBUG = true
    if (writes.length > 1) {
      env.MODULE_ENABLE = writes.at(-1).MODULE_ENABLE
      modules[0].enabled = false
    }
    return response(null)
  }
  await view.openSystemEnvSheet()
  assert.equal(view.sysDraft.MOVIEPILOT_AUTO_UPDATE, 'true')
  assert.equal(view.sysDraft.GITHUB_TOKEN, undefined)
  const group = view.sysPolicy.fields.find(row => row.key === 'DB_WAL_ENABLE').group
  assert.equal(view.systemRows(group).some(row => row.key === 'DB_WAL_ENABLE'), false)
  assert.ok(view.systemGroups().includes('内置模块'))
  view.setSystemValue('DEBUG', 'true')
  view.setSystemValue('module:demo', 'false')
  view.setSystemValue('SECURITY_IMAGE_DOMAINS', 'a,,b')
  await view.saveSystemEnvSettings()
  assert.equal(writes.length, 0)
  view.setSystemValue('SECURITY_IMAGE_DOMAINS', '')
  await view.saveSystemEnvSettings()
  assert.equal(view.showSystemEnvSheet, true)
  assert.deepEqual(writes[0], { DEBUG: true, MODULE_ENABLE: { demo: false, legacy: false } })
  await view.saveSystemEnvSettings()
  assert.deepEqual(writes[1], { MODULE_ENABLE: { demo: false, legacy: false } })
  assert.equal(view.showSystemEnvSheet, false)
  assert.equal(view.sysPolicy, null)
  env.MOVIEPILOT_AUTO_UPDATE = 'release'
  await view.openSystemEnvSheet()
  assert.equal(view.sysDraft.MOVIEPILOT_AUTO_UPDATE, 'true')
  view.setSystemValue('LOG_BACKUP_COUNT', '5')
  env.LOG_BACKUP_COUNT = 4
  await view.saveSystemEnvSettings()
  assert.equal(writes.length, 2)
  env.LOG_BACKUP_COUNT = 3
  repo.nativePasskeySessionGeneration++
  await view.saveSystemEnvSettings()
  assert.equal(writes.length, 2)
  modules.push(modules[0])
  await view.openSystemEnvSheet()
  assert.equal(view.sysEnvLoaded, false)
  repo.isSuperuser = false
  await assert.rejects(() => repo.readSystemPolicy(repo.settingsSessionGeneration()))
})

test('设置首页按方案 B 聚焦五组（媒体链路 / 消息通知 / 通用偏好 / 系统维护 / 账号安全），且枚举与非长文本字段统一右对齐布局', () => {
  assert.match(pageSource, /媒体链路[\s\S]*?title:\s*this\.settingsText\('整理与目录'\)[\s\S]*?消息通知[\s\S]*?通用偏好[\s\S]*?title:\s*this\.settingsText\('播放偏好'\)[\s\S]*?title:\s*this\.settingsText\('智能助手'\)[\s\S]*?系统维护[\s\S]*?title:\s*this\.settingsText\('高级设置'\)[\s\S]*?账号安全/)
  assert.match(pageSource, /isSystemMultilineField\(row\)/)
  assert.match(pageSource, /HarmonyFormValueRow\(\{[\s\S]*?value:\s*this\.systemOptionLabel\(row\),[\s\S]*?isPicker:\s*true[\s\S]*?bindMenu\(this\.systemOptionMenuBuilder\(row\)\)/)
  assert.match(pageSource, /HarmonyFormMultilineRow\(\{[\s\S]*?label:\s*row\.title/)
})
