/** 运行生产 ArkTS 更新查询函数，验证包名、平台版本和错误反馈。 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import vm from 'node:vm'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const sdkCompiler = [process.env.DEVECO_SDK_HOME, process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk'].filter(Boolean).flatMap(sdk => [
    path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
    path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
  ]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(sdkCompiler, '需要 HarmonyOS SDK 附带的 ArkTS 编译工具')
const ts = require(sdkCompiler)
const source = fs.readFileSync(path.join(root, 'harmony/features/settings/src/main/ets/ClientRelease.ets'), 'utf8')
const { outputText } = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
})

/** 只替换平台 API，保留生产查询、比较和发行地址构建。 */
function harness({ packageName = 'com.moviepilot.app', available = 1, status = 200 } = {}) {
  const calls = []
  const exports = {}
  const platform = {
    '@kit.AbilityKit': {
      bundleManager: { BundleFlag: {}, getBundleInfoForSelfSync: () => ({ name: packageName, versionName: '2.1.9' }) },
    },
    '@kit.AppGalleryKit': {
      updateManager: {
        UpdateAvailableCode: { LATER_VERSION_EXIST: 1, LATER_VERSION_NOT_EXIST: 0 },
        async checkAppUpdate(context) { calls.push(context); return { updateAvailable: available } },
      },
    },
    '@kit.NetworkKit': {
      http: {
        RequestMethod: { GET: 'GET' }, HttpDataType: { STRING: 1 },
        createHttp: () => ({
          async request(url, options) {
            calls.push({ url, headers: Object.keys(options.header) })
            return { responseCode: status, result: metadata() }
          },
          destroy() { calls.push('destroyed') },
        }),
      },
    },
  }
  vm.runInNewContext(outputText, { exports, require: name => platform[name], canIUse: () => true })
  return { api: exports, calls }
}

/** 发布标签与鸿蒙安装包版本有意选择不同数字。 */
function metadata(assets = ['MoviePilot-2.1.10-harmony-unsigned.hap'], prerelease = false) {
  return JSON.stringify({ tag_name: 'v2.2.0', draft: false, prerelease, assets: assets.map(name => ({ name })) })
}

test('侧载渠道按鸿蒙 HAP 而非发布标签比较版本，使用无凭据的 GitHub HTTP 客户端', async () => {
  const { api, calls } = harness()
  const installed = api.harmonyClientInstallation()
  assert.equal(installed.appGallery, false)
  const result = await api.checkHarmonyClientRelease({}, installed)
  assert.equal(result.version, '2.1.10')
  assert.equal(result.available, true)
  assert.equal(result.url, 'https://github.com/jxxghp/MoviePilot-App/releases/tag/v2.2.0')
  assert.equal(api.parseHarmonyClientRelease(metadata(), '2.1.10').available, false)
  assert.equal(api.parseHarmonyClientRelease(metadata(), '2.1.11').available, false)
  assert.equal(calls[0].url, 'https://api.github.com/repos/jxxghp/MoviePilot-App/releases/latest')
  assert.equal(calls[0].headers.join(','), 'Accept')
  assert.equal(calls[1], 'destroyed')
})

test('应用市场渠道委托该包名的系统更新检查与详情页', async () => {
  const { api, calls } = harness({ packageName: 'com.moviepilot.client', available: 0 })
  const installed = api.harmonyClientInstallation()
  assert.equal(installed.appGallery, true)
  const context = { synthetic: true }
  assert.equal((await api.checkHarmonyClientRelease(context, installed)).available, false)
  assert.deepEqual(calls, [context])
  assert.equal(api.harmonyClientReleasePage(true), 'store://appgallery.huawei.com/app/detail?id=com.moviepilot.client')
})

test('请求失败、预发行和只有应用市场附件时明确返回失败', async () => {
  const { api, calls } = harness({ status: 403 })
  await assert.rejects(api.checkHarmonyClientRelease({}, api.harmonyClientInstallation()), /无法读取发布信息/)
  assert.equal(calls.at(-1), 'destroyed')
  assert.throws(() => api.parseHarmonyClientRelease(metadata([], true), '2.1.9'), /版本信息无效/)
  assert.throws(() => api.parseHarmonyClientRelease(metadata(['MoviePilot-2.2.0-harmony-appgallery.app']), '2.1.9'),
    /未包含鸿蒙 HAP/)
})
