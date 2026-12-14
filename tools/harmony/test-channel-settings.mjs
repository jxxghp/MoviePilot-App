/** 校验鸿蒙端新版 V3 通知渠道设置、全局通知设置与渠道授权升级的仓储契约、409 处理与辅助逻辑。 */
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

function read(relative) {
  return fs.readFileSync(path.join(root, relative), 'utf8')
}

function compile(source) {
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
    reportDiagnostics: true,
  })
  assert.equal(result.diagnostics?.length ?? 0, 0)
  return result.outputText
}

const repoSource = read('harmony/commons/core_rust_bridge/src/main/ets/api/MoviePilotRepository.ets')
const helperSource = read('harmony/features/settings/src/main/ets/ChannelSettingsHelper.ets')
const channelSheetSource = read('harmony/features/settings/src/main/ets/ChannelSettingsSheet.ets')
const authSheetSource = read('harmony/features/settings/src/main/ets/ChannelAuthorizationSheet.ets')
const settingsSource = read('harmony/features/settings/src/main/ets/SettingsPages.ets')

const compiledRepo = compile(repoSource)
const compiledHelper = compile(helperSource)

function createHarness() {
  const repoExports = {}
  vm.runInNewContext(compiledRepo, {
    exports: repoExports,
    require: module => module === '@kit.ArkTS' ? { JSON } : {}
  })
  const helperExports = {}
  vm.runInNewContext(compiledHelper, {
    exports: helperExports,
    require: module => module === '@moviepilot/core_rust_bridge' ? repoExports : {}
  })
  const repo = Object.create(repoExports.MoviePilotRepository.prototype)
  return { repo, api: repoExports, helper: helperExports }
}

test('新版渠道聚合读取、排序、连接/通知/交互 CRUD、凭据轮换与 409 冲突识别', async () => {
  const { repo, api, helper } = createHarness()
  const viewPayload = {
    connections: [
      { id: 'c2', name: 'Telegram', provider: 'telegram', mode: 'standard', identity_namespace: 'tg:2', enabled: true, revision: 2, credential_status: 'ready', inbound_token_configured: false, can_rotate_credential: true },
      { id: 'c1', name: '企业微信', provider: 'wechat', mode: 'app', identity_namespace: 'wc:1', enabled: true, revision: 3, credential_status: 'verification_required', inbound_token_configured: true, can_rotate_credential: true },
    ],
    notifications: [
      { connection_id: 'c2', identity_namespace: 'tg:2', enabled: true, message_types: ['资源下载'], rules: [{ name: '默认', send_time: { start: '08:00', end: '22:00' }, message_types: ['智能体'], enabled: true, audience: 'admin', audiences: ['admin'], kind: 'bound', target: null, thread_id: null, fallback_only: false, legacy_usernames: [], owner_identity: null }], revision: 5 },
    ],
    interactions: [
      { connection_id: 'c2', identity_namespace: 'tg:2', enabled: true, platform_options: { command_guild_id: '123' }, admission: 'manual_rules', admission_rules: [{ name: '群组', kind: 'group', target: '-1001', enabled: true, scopes: ['search', 'subscribe'] }], auto_download: 'specified', auto_download_rules: [{ name: '私聊', kind: 'private', target: null, enabled: true }], revision: 4 },
    ],
    notification_target_kinds: { c2: ['bound', 'user', 'conversation'] },
    admission_modes: { c2: ['manual', 'manual_rules', 'rules', 'open'] },
    rule_kinds: { c2: ['user', 'group', 'private'] },
    orders: { notification: ['c1', 'c2'] },
    providers: { telegram: 'Telegram', wechat: '企业微信' },
    capabilities: { c2: { rule_kinds: ['user', 'group', 'private'], target_kinds: ['bound', 'user', 'conversation'], account_targets: false, legacy_usernames: false, thread_id: true, rule_labels: {}, target_labels: {}, interaction_form: 'discord-command', inbound_token: true, login_management: false, credential_label: 'x', credential_action: 'y' } },
    can_edit_provider_config: true,
    can_delete_connections: true,
  }
  repo.get = async segments => {
    const p = segments.join('/')
    if (p === 'notification/channels') {
      return { status: 200, body: JSON.stringify({ success: true, data: viewPayload }) }
    }
    if (p === 'notification/channels/c2/connection') {
      return { status: 200, body: JSON.stringify({ success: true, data: { revision: 2, values: { API_URL: 'https://tg.proxy' }, editable_fields: ['API_URL'] } }) }
    }
    if (p === 'notification/channels/c2/references') {
      return { status: 200, body: JSON.stringify({ success: true, data: { member_count: 3, task_count: 7 } }) }
    }
    if (p === 'notification/channels/notification-accounts') {
      return { status: 200, body: JSON.stringify({ success: true, data: [{ identity: 'uid-1', name: 'admin' }] }) }
    }
    return { status: 404, body: '{}' }
  }

  const settings = await repo.fetchChannelSettings()
  assert.equal(settings.connections.length, 2)
  const ordered = helper.orderedChannelConnections(settings)
  assert.deepEqual(Array.from(ordered, c => c.id), ['c1', 'c2'])
  assert.equal(settings.notifications[0].rules[0].messageTypes[0], '智能体')
  assert.equal(settings.interactions[0].platformOptions.command_guild_id, '123')

  const form = await repo.fetchChannelConnectionForm('c2')
  assert.equal(form.revision, 2)
  assert.deepEqual(Array.from(form.editableFields), ['API_URL'])
  const editableOnly = helper.buildEditableProviderConfig('telegram', { TELEGRAM_TOKEN: 'secret', API_URL: ' https://new.tg ' }, form.editableFields)
  assert.deepEqual(Object.keys(editableOnly), ['API_URL'])
  assert.equal(editableOnly.API_URL, 'https://new.tg')

  const refs = await repo.fetchChannelConnectionReferences('c2')
  assert.deepEqual({ memberCount: refs.memberCount, taskCount: refs.taskCount }, { memberCount: 3, taskCount: 7 })
  const accounts = await repo.fetchNotificationRuleAccounts()
  assert.deepEqual(JSON.parse(JSON.stringify(accounts)), [{ identity: 'uid-1', name: 'admin' }])

  // DELETE 携带三版本号 JSON body
  let deleteCall = null
  repo.deleteReq = async (segments, _q, _slash, body) => {
    deleteCall = { path: segments.join('/'), body: JSON.parse(body) }
    return { status: 200, body: JSON.stringify({ success: true, data: viewPayload.connections[0] }) }
  }
  await repo.deleteChannelConnection('c2', 2, 5, 4)
  assert.equal(deleteCall.path, 'notification/channels/c2/connection')
  assert.deepEqual(deleteCall.body, { expected_revision: 2, notification_revision: 5, interaction_revision: 4 })

  // 凭据轮换返回 verification_required 时保留结果而非吞掉
  repo.putJson = async segments => {
    assert.equal(segments.join('/'), 'notification/channels/c1/credential')
    return { status: 200, body: JSON.stringify({ success: false, message: '平台身份待核验', data: viewPayload.connections[1] }) }
  }
  const rotated = await repo.rotateChannelCredential('c1', 'new-secret', 3)
  assert.equal(rotated.success, false)
  assert.equal(rotated.connection.credentialStatus, 'verification_required')

  // 409 Conflict 检测
  repo.putJson = async () => ({ status: 409, body: JSON.stringify({ detail: '版本已过期' }) })
  await assert.rejects(
    () => repo.updateNotificationRoute('c2', { enabled: true, rules: [], expectedRevision: 5 }),
    err => api.isMpConflictError(err) && err.message.includes('版本已过期')
  )
})

test('拒绝重复渠道、错位规则、损坏的内嵌项和虚构的表单版本', async () => {
  const { repo } = createHarness()
  const { helper } = createHarness()
  const selected = helper.toggleVisibleMessages(['站点', '扩展事件'], ['订阅'])
  assert.deepEqual(Array.from(selected), ['站点', '扩展事件', '订阅'])
  assert.deepEqual(Array.from(helper.toggleVisibleMessages(selected, ['订阅'])), ['站点', '扩展事件'])
  const connection = { id: 'c', name: '测试', provider: 'telegram', identity_namespace: 'tg:1', revision: 2, enabled: true }
  const route = { connection_id: 'c', identity_namespace: 'tg:1', revision: 3, enabled: true }
  const base = { connections: [connection], notifications: [route], interactions: [route] }
  let data = base
  repo.get = async () => ({ status: 200, body: JSON.stringify({ success: true, data }) })
  assert.equal((await repo.fetchChannelSettings()).connections.length, 1)
  for (const patch of [
    { connections: [connection, connection] }, { interactions: [route, route] }, { notifications: [route, route] },
    { notifications: [{ ...route, identity_namespace: 'tg:2' }] }, { interactions: [{ ...route, revision: 0 }] },
    { notifications: [{ ...route, rules: [{ kind: 'bound', message_types: [], send_time: {} }] }] },
    { notifications: [{ ...route, rules: [false] }] }, { interactions: [{ ...route, admission_rules: [null] }] },
    { connections: [{ ...connection, revision: undefined }] }, { interactions: undefined },
  ]) {
    data = { ...base, ...patch }
    await assert.rejects(repo.fetchChannelSettings())
  }
  for (const revision of [undefined, 0, null, 1.1, '1']) {
    data = { values: {}, editable_fields: [], revision }
    await assert.rejects(repo.fetchChannelConnectionForm('c'))
  }
})

test('全局通知开关、NotificationSendTime、微信客服管理与 AppPush 轮换契约', async () => {
  const { repo, helper } = createHarness()
  const writes = []
  repo.get = async segments => {
    const k = segments.at(-1)
    if (k === 'NotificationSwitchs') {
      return { status: 200, body: JSON.stringify({ success: true, data: { value: [{ type: '资源下载', action: 'user,admin', missing_user: 'skip' }] } }) }
    }
    if (k === 'NotificationSendTime') {
      return { status: 200, body: JSON.stringify({ success: true, data: { value: { start: '07:30', end: '23:00' } } }) }
    }
    return { status: 404, body: '{}' }
  }
  repo.postJson = async (segments, body) => {
    writes.push({ path: segments.join('/'), body: JSON.parse(body) })
    return { status: 200, body: JSON.stringify({ success: true, data: { connected: false, qrcode: 'qr-abc' } }) }
  }

  const switches = await repo.fetchNotificationSwitches()
  const merged = helper.mergeGlobalNotificationSwitches(switches)
  assert.equal(merged.length, 9)
  assert.equal(merged.some(item => item.type === '智能体'), true)
  assert.equal(merged[0].missingUser, 'skip')
  assert.equal(helper.globalSwitchHasPersonalScope('user,admin'), true)
  assert.equal(helper.globalSwitchHasPersonalScope('admin'), false)

  const [time] = await repo.fetchNotificationSchedule()
  assert.deepEqual({ start: time.start, end: time.end }, { start: '07:30', end: '23:00' })

  assert.equal(await repo.saveNotificationSwitches(merged), true)
  assert.equal(await repo.saveNotificationSchedule([{ start: '08:00', end: '22:30' }]), true)
  assert.equal(writes[0].path, 'system/setting/NotificationSwitchs')
  assert.equal(writes[0].body[0].missing_user, 'skip')
  assert.equal(writes[1].path, 'system/setting/NotificationSendTime')
  assert.deepEqual(writes[1].body, { start: '08:00', end: '22:30' })

  const manageRes = await repo.manageNotificationChannel('WechatClawBot', 'status', { source: 'c9', saved_connection: true })
  assert.equal(writes[2].path, 'notification/manage')
  assert.match(helper.resolveClawBotQrContent(manageRes.data), /qrcode=qr-abc/)

  await repo.rotateAppPushInstance('MyAppPush')
  assert.equal(writes[3].path, 'notification/app/instance')
  assert.deepEqual(writes[3].body, { source: 'MyAppPush' })
})

test('渠道授权升级：绑定账号 <code> 提示、直建、编辑、物理删除与批量操作', async () => {
  const { repo, api, helper } = createHarness()
  const calls = []
  repo.postJson = async (segments, body, trailingSlash) => {
    const parsed = JSON.parse(body)
    calls.push({ method: 'POST', path: segments.join('/'), trailingSlash, body: parsed })
    if (segments.join('/') === 'authorization/binding') {
      return { status: 200, body: JSON.stringify({ success: true, data: { code: 'MP9988', expires_at: Math.floor(Date.now() / 1000) + 300 } }) }
    }
    if (segments.join('/') === 'authorization') {
      return { status: 200, body: JSON.stringify({ success: true, data: { id: 'm1', notification_id: 'c1', channel: 'telegram', source: 'TG', sender_id: '1001', display_name: 'Alice', status: 'approved', role: 'member', scopes: ['search'], created_at: 100, updated_at: 101, channel_enabled: true } }) }
    }
    return { status: 200, body: JSON.stringify({ success: true, data: { members: [], deleted_ids: ['m1'] } }) }
  }
  repo.putJson = async (segments, body) => {
    const parsed = JSON.parse(body)
    calls.push({ method: 'PUT', path: segments.join('/'), body: parsed })
    return { status: 200, body: JSON.stringify({ success: true, data: { id: 'm1', channel: 'telegram', sender_id: '1001', display_name: 'Alice', status: 'approved', role: 'admin', scopes: ['search', 'schedule'], created_at: 100, updated_at: 102 } }) }
  }
  repo.deleteReq = async (segments, _q, _s, body) => {
    calls.push({ method: 'DELETE', path: segments.join('/'), body: JSON.parse(body) })
    return { status: 200, body: JSON.stringify({ success: true }) }
  }

  const code = await repo.generateAuthorizationCode()
  assert.equal(code.message, '请在本人渠道私聊中发送：绑定账号 MP9988')
  assert.equal(helper.formatBindingCommand(code.code), '绑定账号 MP9988')

  const created = await repo.createAuthorization('c1', '1001', 'Alice', 'approved', 'member', ['search'])
  assert.equal(created.id, 'm1')
  assert.equal(calls[1].path, 'authorization')
  assert.equal(calls[1].trailingSlash, true)

  const updated = await repo.updateAuthorization('m1', 'approved', 'admin', ['search', 'schedule'])
  assert.equal(updated.role, 'admin')
  assert.equal(calls[2].path, 'authorization/m1')

  assert.equal(await repo.hardDeleteAuthorization('m1', 102, true), true)
  assert.equal(calls[3].path, 'authorization/m1')
  assert.deepEqual(calls[3].body, { expected_updated_at: 102, confirm_approved: true })

  const batch = await repo.batchAuthorizations('delete', [{ id: 'm1', expectedUpdatedAt: 102 }], undefined, true)
  assert.deepEqual(Array.from(batch.deletedIds), ['m1'])
  assert.equal(calls[4].path, 'authorization/batch')
  assert.deepEqual(calls[4].body, { action: 'delete', members: [{ id: 'm1', expected_updated_at: 102 }], confirm_approved: true })

  // 409 on hardDeleteAuthorization
  repo.deleteReq = async () => ({ status: 409, body: JSON.stringify({ detail: '授权状态已变动' }) })
  await assert.rejects(() => repo.hardDeleteAuthorization('m1', 100, false), err => api.isMpConflictError(err))
})

test('渠道辅助规则校验与页面接线检查（12 渠道字段、丢弃规则统计、设置页替换旧 Notifications 读取）', () => {
  const { helper } = createHarness()
  assert.equal(helper.providerConnectionFields('wechat', 'app').some(f => f.key === 'WECHAT_CORPID'), true)
  assert.equal(helper.providerConnectionFields('wechat', 'bot').some(f => f.key === 'WECHAT_BOT_ID'), true)
  assert.equal(helper.providerConnectionFields('synologychat').find(f => f.key === 'SYNOLOGYCHAT_DETAIL_LINK')?.isBoolean, true)
  assert.equal(helper.countDiscardedInteractionRules('manual', [{ name: 'a', kind: 'user', target: '1', enabled: true, scopes: ['search'] }], 'off', [{ name: 'b', kind: 'private', target: null, enabled: true }]), 2)
  assert.equal(helper.countDiscardedInteractionRules('manual_rules', [{ name: 'a', kind: 'user', target: '1', enabled: true, scopes: ['search'] }], 'specified', [{ name: 'b', kind: 'private', target: null, enabled: true }]), 0)

  // SettingsPages 概览改用 fetchChannelSettings()，不再在 loadSettingsSummary 中拉取旧 Notifications
  assert.match(settingsSource, /repo\.fetchChannelSettings\(\)/)
  assert.match(settingsSource, /ChannelSettingsSheet/)
  assert.match(settingsSource, /ChannelAuthorizationSheet/)
  assert.match(channelSheetSource, /全局通知设置/)
  assert.doesNotMatch(channelSheetSource, /onOpenAuthorization|Button\('渠道授权'\)/)
  assert.match(authSheetSource, /formatBindingCommand/)
})

/** 使用生产模板和全局设置代码，只替换请求与平台 JSON。 */
function noticeHarness() {
  const { repo, api, helper } = createHarness()
  const modules = { '@kit.ArkTS': { JSON }, '@moviepilot/core_rust_bridge': api, './ChannelSettingsHelper': helper }
  for (const name of ['NoticeTemplates', 'NoticeService', 'NoticeSettings']) {
    const exports = {}
    vm.runInNewContext(compile(read('harmony/features/settings/src/main/ets/' + name + '.ets')), {
      exports, require: key => { assert.ok(modules[key], key); return modules[key] },
    })
    modules['./' + name] = exports
  }
  const scene = 'organizeSuccess'
  const state = { owner: 3, writes: [], revision: 'a', value: null, NotificationSwitchs: null, NotificationSendTime: null }
  const reply = data => ({ status: 200, body: JSON.stringify({ success: true, data }) })
  repo.canConfigureSystem = owner => owner === state.owner
  api.MoviePilotRepository.allowsMediaType = type => type !== '音乐'
  repo.get = async (path, query) => {
    if (path.at(-1) === 'context') return reply({ template_type: scene, defaults: { title: '系统' },
      source_label: '整理历史', variables: ['title'], configuration: { value: state.value, revision: state.revision } })
    if (path.at(-1) === 'options') {
      assert.deepEqual({ ...query }, { page: '2', count: '20', media_type: '电影', query: '电影名' })
      return reply({ page: 2, total: 21, count: 20, items: [{ id: '017', label: '影片' }] })
    }
    return reply({ value: state[path.at(-1)] })
  }
  repo.postJsonQuery = async (path, query, body) => {
    assert.equal(path.join('/'), 'system/setting/NotificationTemplates')
    assert.equal(query.expected_revision, state.revision)
    const previous = state.revision
    state.writes.push(JSON.parse(body))
    if (previous === 'a') {
      state.revision = 'b'
      state.value = { downloadAdded: { text: '并发修改' } }
      return { status: 409, body: '{}' }
    }
    state.revision = previous === 'b' ? 'c' : 'd'
    if (!state.drift) state.value = JSON.parse(body)
    return reply({ previous_revision: previous, revision: state.revision, changed: true, saved_value: JSON.parse(body), values_redacted: false })
  }
  const preview = { valid: true, empty: false, message: { format: 'plain', title: '合成标题' }, errors: [] }
  repo.postJson = async (path, body) => {
    const key = path.at(-1)
    state.writes.push({ key, body: JSON.parse(body) })
    if (key === 'preview') return reply(preview)
    if (key === 'test') return reply({ accepted: true, preview })
    if (key === state.fail) return { status: 200, body: '{"success":false}' }
    state[key] = JSON.parse(body)
    return reply(null)
  }
  const service = new modules['./NoticeService'].NoticeService(repo, state.owner)
  const settings = new modules['./NoticeSettings'].NoticeSettings(repo, state.owner)
  return { ...modules['./NoticeTemplates'], ...modules['./NoticeService'], service, settings, state, scene, repo }
}

test('无记录可保存，冲突保留并发场景，显式清空及回读漂移均按完整快照校验', async () => {
  const { service, state, scene, NoticeConflict, NoticeService, repo } = noticeHarness()
  const base = await service.load(scene)
  assert.equal(base.record, null)
  await assert.rejects(service.save(base, { title: '' }), NoticeConflict)
  const latest = await service.save(await service.load(scene), { title: '' })
  assert.equal(latest.revision, 'c')
  assert.deepEqual(state.writes.at(-1), { organizeSuccess: { title: '' }, downloadAdded: { text: '并发修改' } })
  state.drift = true
  await assert.rejects(service.save(latest, {}))
  assert.deepEqual(state.writes.at(-1).organizeSuccess, {})
  state.owner++
  await assert.rejects(service.load(scene))
  await assert.rejects(new NoticeService(repo, state.owner).save(latest, {}))
  assert.equal(state.writes.length, 3)
})

test('记录分页、媒体过滤和预览绑定，修改输入和重复试发都不发送请求', async () => {
  const { service, noticeInput, state, scene } = noticeHarness()
  const page = await service.options(scene, '电影名', '电影', 2)
  assert.equal(page.hasNext, false)
  await assert.rejects(service.options(scene, '电影名', '音乐', 2))
  const input = noticeInput(scene, {}, page.items[0], true, '{"title":"临时"}')
  const other = noticeInput(scene, {}, null, true, '{"title":"临时"}')
  await assert.rejects(service.send(input))
  await service.preview(input)
  await assert.rejects(service.send(other))
  await assert.rejects(service.send(input))
  await service.preview(input)
  assert.equal((await service.send(input)).accepted, true)
  await assert.rejects(service.send(input))
  assert.deepEqual(state.writes.map(w => w.key), ['preview', 'preview', 'test'])
  assert.deepEqual(state.writes.at(-1).body, { template_type: scene, template: {}, format: 'rich', channel: 'telegram',
    context: { record_id: '017', overrides: { title: '临时' } }, target: 'all' })
  service.close()
  await assert.rejects(service.preview(input))
})

test('拒绝矛盾预览、嵌套变量、未知模板字段和超长源码', () => {
  const { scene, noticeInput, NoticePreview, validNotice } = noticeHarness()
  for (const overrides of ['{}', '{"title":{}}', '{"title":[[1]]}', '{"title":9007199254740992}']) {
    assert.throws(() => noticeInput(scene, {}, null, false, overrides))
  }
  assert.equal(validNotice({ title: '🎬'.repeat(32768) }), true)
  assert.equal(validNotice({ title: '🎬'.repeat(32768) + 'x' }), false)
  assert.equal(validNotice({ other: '' }), false)
  assert.throws(() => new NoticePreview({ valid: true, empty: false, errors: [], message: { format: 'plain', html: 'x' } }))
  assert.equal(new NoticePreview({ valid: false, empty: true, errors: [{ field: 'text', message: '格式错误', line: 2 }] }).errors[0], '普通正文 2行 格式错误')
})

test('全局设置读取不全时禁止保存，单改时段不写范围，部分失败只重试未确认项', async () => {
  const { settings, state } = noticeHarness()
  const noon = { start: '12:00:30', end: '13:00' }
  const windows = start => [{ start, end: '07:00' }, noon]
  state.NotificationSendTime = [{ start: '22:00', end: '07:00' }, { start: '08:00:60', end: '13:00' }]
  await assert.rejects(settings.load())
  state.NotificationSendTime = { start: '22:00' }
  await assert.rejects(settings.load())
  await assert.rejects(settings.save([], windows('00:00')))
  assert.equal(state.writes.length, 0)
  state.NotificationSendTime = []
  await settings.load()
  assert.equal(settings.time()[0].end, '23:59')
  const items = settings.switches()
  await settings.save(items, windows('22:00'))
  assert.equal(settings.time()[1].start, '12:00:30')
  const copy = settings.time()
  copy[0].start = '09:00'
  assert.equal(settings.time()[0].start, '22:00')
  await assert.rejects(settings.save(items, windows('10:00:60')))
  await assert.rejects(settings.save(items, []))
  assert.deepEqual(state.writes.map(w => w.key), ['NotificationSendTime'])
  items[0].action = 'user,admin'
  items[0].missingUser = 'skip'
  state.fail = 'NotificationSendTime'
  await assert.rejects(settings.save(items, windows('21:00')), /通知范围已保存/)
  state.fail = ''
  await settings.save(items, windows('21:00'))
  assert.deepEqual(state.writes.map(w => w.key), ['NotificationSendTime', 'NotificationSwitchs', 'NotificationSendTime', 'NotificationSendTime'])
  assert.equal(state.NotificationSwitchs[0].missing_user, 'skip')
  assert.equal(settings.changed(items, windows('21:00')), false)
  state.NotificationSendTime[0].start = '20:00'
  await assert.rejects(settings.save(items, windows('12:00')))
  state.owner++
  await assert.rejects(settings.save(items, windows('12:00')))
  assert.equal(state.writes.length, 4)
})
