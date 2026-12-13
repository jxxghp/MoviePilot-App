/** 校验鸿蒙端设置「整理和目录」新增与编辑存储的仓储契约、载荷边界与辅助逻辑。 */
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
const helperSource = read('harmony/features/settings/src/main/ets/StorageManagementHelper.ets')
const logoSource = read('harmony/commons/design_system/src/main/ets/components/HarmonyEntityLogo.ets')
const settingsSource = read('harmony/features/settings/src/main/ets/SettingsPages.ets')
const editorSource = read('harmony/features/settings/src/main/ets/StorageEditorSheet.ets')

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

test('管理员存储读取、目录回退、实例保存严禁携带 config 且不污染 fetchStorages', async () => {
  const { repo, api, helper } = createHarness()

  // fetchStorages 保持读取 /storage/options
  let optionsPath = ''
  repo.get = async segments => {
    optionsPath = segments.join('/')
    return { status: 200, body: JSON.stringify([{ id: 'local', type: 'local', name: '本地' }]) }
  }
  const publicList = await repo.fetchStorages()
  assert.equal(optionsPath, 'storage/options')
  assert.equal(publicList.length, 1)

  // fetchAdminStorages 读取 /system/setting/Storages
  repo.get = async segments => {
    assert.equal(segments.join('/'), 'system/setting/Storages')
    return {
      status: 200,
      body: JSON.stringify({
        success: true,
        data: {
          value: [
            { id: 'local', type: 'local', name: '本地', config: {} },
            { id: 'storage-1', type: 'smb', name: 'NAS', config: { host: '10.0.0.2', shares: ['media'] } },
            { id: 'storage-2', type: 'alipan', name: '阿里云盘', config: {} },
          ]
        }
      })
    }
  }
  const adminList = await repo.fetchAdminStorages()
  assert.equal(adminList.length, 3)
  assert.equal(api.isStorageConfigured(adminList[0]), true)
  assert.equal(api.isStorageConfigured(adminList[1]), true)
  assert.equal(api.isStorageConfigured(adminList[2]), false)

  // fetchStorageCatalog 失败时回退内置 7 类目录
  repo.get = async () => ({ status: 503, body: '{}' })
  const fallbackCatalog = await repo.fetchStorageCatalog()
  assert.deepEqual(Array.from(fallbackCatalog, item => item.type), ['local', 'alipan', 'u115', 'rclone', 'alist', 'alistgo', 'smb'])

  // saveStorageInstances 严格仅序列化 id/type/name，严禁发送 config
  let postedPath = ''
  let postedPayload = null
  repo.postJson = async (segments, body) => {
    postedPath = segments.join('/')
    postedPayload = JSON.parse(body)
    return { status: 200, body: JSON.stringify({ success: true, data: postedPayload }) }
  }
  const payloadWithExtra = helper.buildStorageInstancesPayload(adminList)
  payloadWithExtra[1].config = { secret: 'must-not-be-sent' }
  await repo.saveStorageInstances(payloadWithExtra)
  assert.equal(postedPath, 'storage/instances')
  assert.equal(postedPayload.length, 3)
  for (const item of postedPayload) {
    assert.deepEqual(Object.keys(item).sort(), ['id', 'name', 'type'])
    assert.equal('config' in item, false)
  }
})

test('manageStorage 透传 target/action/params 且支持容量、扫码、OAuth 与保存配置', async () => {
  const { repo } = createHarness()
  const calls = []
  repo.postJson = async (segments, body) => {
    const parsed = JSON.parse(body)
    calls.push({ path: segments.join('/'), body: parsed })
    if (parsed.action === 'usage') {
      return { status: 200, body: JSON.stringify({ success: true, data: { total: 1000, available: 400 } }) }
    }
    if (parsed.action === 'generate_qrcode') {
      return { status: 200, body: JSON.stringify({ success: true, data: { codeUrl: 'https://qr.example/1.png' } }) }
    }
    return { status: 200, body: JSON.stringify({ success: true, message: 'ok', data: {} }) }
  }
  const usage = await repo.fetchStorageUsage('storage-1')
  assert.deepEqual({ total: usage.total, available: usage.available }, { total: 1000, available: 400 })
  const qr = await repo.manageStorage('storage-2', 'generate_qrcode', {})
  assert.equal(qr.success, true)
  assert.equal(qr.data.codeUrl, 'https://qr.example/1.png')
  assert.equal(calls[0].path, 'storage/manage')
  assert.equal(calls[0].body.target, 'storage-1')
  assert.equal(calls[0].body.action, 'usage')
})

test('存储辅助逻辑：过滤重复本地、唯一名称/自定义类型、RClone/OpenList/SMB 互斥清理与保留未知键', () => {
  const { helper } = createHarness()
  const existing = [
    { id: 'local', type: 'local', name: '本地存储', config: {}, rawConfigJson: '{}' },
    { id: 'storage-a', type: 'smb', name: 'SMB网络共享', config: {}, rawConfigJson: '{}' },
    { id: 'storage-c1', type: 'custom1', name: '自定义1', config: {}, rawConfigJson: '{}' },
  ]
  const addable = helper.availableStorageCatalogForAdd(helper.STORAGE_CATALOG_FALLBACK, existing)
  assert.equal(addable.some(item => item.type === 'local'), false)
  assert.equal(helper.generateUniqueStorageName('SMB网络共享', existing), 'SMB网络共享 2')
  assert.equal(helper.generateNextCustomStorageType(existing), 'custom2')
  assert.equal(helper.generateStorageInstanceId('local', []), 'local')
  assert.match(helper.generateStorageInstanceId('smb', existing), /^storage-[0-9a-f]+$/)

  // RClone 路径默认与未知键保留
  assert.equal(helper.defaultRcloneFilepath('rclone'), '/moviepilot/.config/rclone/rclone.conf')
  assert.equal(helper.defaultRcloneFilepath('storage-1'), '/moviepilot/.config/rclone/storage-1.conf')
  const rclonePayload = helper.buildRcloneConfigPayload({ plugin_ext: 1 }, '/custom.conf', '[MP]')
  assert.equal(rclonePayload.plugin_ext, 1)
  assert.equal(rclonePayload.filepath, '/custom.conf')
  assert.equal(rclonePayload.content, '[MP]')

  // OpenList/AList 互斥凭据清理与未知键保留
  assert.equal(helper.detectAlistLoginMode({ token: 'tk' }), 'token')
  assert.equal(helper.detectAlistLoginMode({ username: 'admin' }), 'username')
  assert.equal(helper.detectAlistLoginMode({}), 'guest')
  const tokenConf = helper.buildAlistConfigPayload({ username: 'old', password: 'old', keep: true }, 'http://alist:5244', 'token', 'u', 'p', 'tok')
  assert.equal(tokenConf.token, 'tok')
  assert.equal(tokenConf.username, undefined)
  assert.equal(tokenConf.password, undefined)
  assert.equal(tokenConf.keep, true)
  const guestConf = helper.buildAlistConfigPayload({ token: 'old', username: 'u', keep: 2 }, 'http://alist:5244', 'guest', 'u', 'p', 'tok')
  assert.equal(guestConf.token, undefined)
  assert.equal(guestConf.username, undefined)
  assert.equal(guestConf.keep, 2)

  // SMB 单共享/多共享校验与互斥字段清理
  assert.notEqual(helper.validateSmbShares(true, '   \n  '), '')
  assert.notEqual(helper.validateSmbShares(true, 'media/sub'), '')
  assert.notEqual(helper.validateSmbShares(true, 'Media\nmedia'), '')
  assert.equal(helper.validateSmbShares(true, 'video\ndownloads'), '')
  const multiSmb = helper.buildSmbConfigPayload({ share: 'old', keep: 'yes' }, '10.0.0.1', '445', true, 'old', 'video\ndownloads', 'user', 'pass', 'WORKGROUP')
  assert.deepEqual(Array.from(multiSmb.shares), ['video', 'downloads'])
  assert.equal(multiSmb.share, undefined)
  assert.equal(multiSmb.port, 445)
  assert.equal(multiSmb.keep, 'yes')
  const singleSmb = helper.buildSmbConfigPayload({ shares: ['old'], keep: 'yes' }, '10.0.0.1', '', false, 'movies', '', 'user', 'pass', '')
  assert.equal(singleSmb.share, 'movies')
  assert.equal(singleSmb.shares, undefined)
  assert.equal(singleSmb.port, undefined)
  assert.equal(singleSmb.domain, undefined)
  assert.equal(singleSmb.keep, 'yes')
})

test('品牌图标与目录设置接线校验（alist/alistgo、wechatclawbot 与空列表新增入口）', () => {
  const fnStart = logoSource.indexOf('export function resolveEntityLogoAsset(')
  const fnEnd = logoSource.indexOf('\n/**\n * 清理已解码', fnStart)
  const logoExports = {}
  vm.runInNewContext(compile(logoSource.slice(fnStart, fnEnd)), { exports: logoExports })
  assert.equal(logoExports.resolveEntityLogoAsset('notification', 'wechatclawbot'), 'logo_clawbot.png')
  assert.equal(logoExports.resolveEntityLogoAsset('notification', 'wechat'), 'logo_wechat.png')
  assert.equal(logoExports.resolveEntityLogoAsset('storage', 'alist'), 'logo_storage.png')
  assert.equal(logoExports.resolveEntityLogoAsset('storage', 'alistgo'), 'logo_storage.png')
  assert.match(logoSource, /brandedStorageMonogram/)
  assert.match(settingsSource, /新增存储/)
  assert.match(settingsSource, /StorageEditorSheet/)
  assert.match(editorSource, /generate_qrcode/)
  assert.match(editorSource, /generate_auth_url/)
})
