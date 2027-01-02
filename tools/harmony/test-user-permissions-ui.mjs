/**
 * 校验鸿蒙端用户权限重构辅助逻辑、成员管理页细分权限可见性修复及片库最新入库观看态刷新键。
 */
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const require = createRequire(import.meta.url)
const compilerPath = [
  process.env.DEVECO_SDK_HOME,
  process.env.HOS_SDK_HOME,
  '/Applications/DevEco-Studio.app/Contents/sdk',
  '/Volumes/DevVMs/Harmony/SDK/command-line-tools/sdk',
].filter(Boolean).flatMap(sdk => [
  path.join(sdk, 'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'openharmony/ets/build-tools/ets-loader/node_modules/typescript'),
  path.join(sdk, 'ets/build-tools/ets-loader/node_modules/typescript'),
]).find(candidate => fs.existsSync(path.join(candidate, 'package.json')))
assert.ok(compilerPath, '需要 HarmonyOS SDK 附带的 TypeScript 编译器')
const ts = require(compilerPath)

function compile(source) {
  return ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2020,
    },
  }).outputText
}

function loadUserPermissionHelpers() {
  const optionsSource = fs.readFileSync(
    path.join(root, 'harmony/commons/core_rust_bridge/src/main/ets/api/UserFormOptions.ets'),
    'utf8',
  )
  const optionsExports = {}
  vm.runInNewContext(compile(optionsSource), { exports: optionsExports })

  const helperSource = fs.readFileSync(
    path.join(root, 'harmony/features/settings/src/main/ets/UserPermissionHelpers.ets'),
    'utf8',
  )
  const helperExports = {}
  vm.runInNewContext(compile(helperSource), {
    exports: helperExports,
    require: id => {
      if (id === '@moviepilot/core_rust_bridge') return optionsExports
      throw new Error(`unexpected require: ${id}`)
    },
  })
  return { ...optionsExports, ...helperExports }
}

test('用户权限预设、细粒度过滤与计数摘要符合实例策略', () => {
  const mod = loadUserPermissionHelpers()

  const libraryOnly = mod.presetUserCategories('libraryOnly', true)
  assert.deepEqual(JSON.parse(JSON.stringify(libraryOnly)), {
    discovery: false,
    search: false,
    subscribe: false,
    manage: false,
    library: true,
    agent: false,
  })
  assert.equal(
    mod.matchingUserPermissionPreset(
      k => libraryOnly[k] === true,
      () => true,
      true,
      true,
    ),
    'libraryOnly',
  )

  // 资源搜索关闭且音乐关闭时，过滤 search.resource / manage.site / manage.downloading / subscribe.music
  assert.deepEqual(
    JSON.parse(JSON.stringify(mod.visibleUserPermissionFeatures('subscribe', false, false).map(x => x[0]))),
    ['subscribe.movie', 'subscribe.tv', 'subscribe.calendar', 'subscribe.share'],
  )
  assert.deepEqual(
    JSON.parse(JSON.stringify(mod.visibleUserPermissionFeatures('manage', false, false).map(x => x[0]))),
    ['manage.workflow', 'manage.history', 'manage.filemanager'],
  )

  const counts = JSON.parse(
    JSON.stringify(
      mod.computeUserPermissionCounts(
        k => k === 'discovery' || k === 'subscribe' || k === 'library',
        k => k !== 'subscribe.share',
        false,
        true,
      ),
    ),
  )
  assert.deepEqual(counts, {
    enabledCategories: 3,
    totalCategories: 6,
    enabledFeatures: 5,
    totalFeatures: 12,
  })

  assert.equal(mod.formatBoundChannelSummary({}), '可选 · 关联消息渠道账号')
  assert.equal(mod.formatBoundChannelSummary({ telegram_userid: '123' }), '已绑定 1 项 · Telegram')
  assert.equal(
    mod.formatBoundChannelSummary({ wechat_userid: 'a', telegram_userid: 'b', douban_userid: 'c' }),
    '已绑定 3 项 · 企业微信、Telegram 等',
  )
  assert.equal(mod.tintHexWithAlpha('#317AF7', '24'), '#24317AF7')
})

test('MembersAndAuthPage 修复细分权限按前缀匹配而非错误的 feature[2]，并接入音乐与快捷预设', () => {
  const src = fs.readFileSync(
    path.join(root, 'harmony/features/settings/src/main/ets/MembersAndAuthPage.ets'),
    'utf8',
  )
  assert.doesNotMatch(src, /feature\[2\]\s*===\s*categoryKey/)
  assert.match(src, /visibleUserPermissionFeatures\(categoryKey,\s*this\.musicEnabled,\s*this\.resourceSearchEnable\)/)
  assert.match(src, /applyUserPermissionPreset/)
  assert.match(src, /showUserChannelsSection/)
})

test('HarmonyLibraryHomePage 最新入库与收藏渲染键包含观看与未看集数状态，并等待分库刷新完成后再收起刷新指示器', () => {
  const discoverSrc = fs.readFileSync(
    path.join(root, 'harmony/features/discover/src/main/ets/DiscoverPages.ets'),
    'utf8',
  )
  assert.match(discoverSrc, /private libraryShelfRenderKey\(shelf: HarmonyLibraryLatestShelf\): string/)
  assert.match(discoverSrc, /discoverPosterKey\(it\)\)\.join\('\|'\)/)
  assert.match(discoverSrc, /\(shelf: HarmonyLibraryLatestShelf\) => this\.libraryShelfRenderKey\(shelf\)/)
  assert.match(discoverSrc, /`lhfav_\$\{discoverPosterKey\(it\)\}`/)
  assert.match(discoverSrc, /await this\.loadPerLibraryLatest\(this\.visibleLibraries\(\)\);\s*if \(seq === this\.loadSeq\) \{\s*this\.refreshing = false;\s*\}/)
})
