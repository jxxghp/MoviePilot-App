import assert from 'node:assert/strict'
import test from 'node:test'
import { conversationRuntime, plain } from './agent-conversation-test-runtime.mjs'

const { mergeInstalledPluginOrder, replaceInstalledPluginSlots } = conversationRuntime().load(
  'harmony/features/settings/src/main/ets/InstalledPluginOrder.ets',
)

test('保留暂时缺席和筛选隐藏的插件位置，新 ID 追加且不会重复', () => {
  const order = mergeInstalledPluginOrder(['a', 'hidden', 'b', 'missing', 'c'], ['b', 'new', 'a', 'c'])
  assert.deepEqual(plain(order), ['a', 'hidden', 'b', 'missing', 'c', 'new'])
  assert.deepEqual(plain(replaceInstalledPluginSlots(order, ['a', 'b', 'c'], ['c', 'a', 'b'])),
    ['c', 'hidden', 'a', 'missing', 'b', 'new'])
})

test('拒绝不同的可见集合、重复 ID 或已被更改的原顺序', () => {
  const order = ['a', 'hidden', 'b', 'c']
  assert.deepEqual(plain(replaceInstalledPluginSlots(order, ['a', 'b'], ['b', 'c'])), order)
  assert.deepEqual(plain(replaceInstalledPluginSlots(order, ['a', 'b'], ['a', 'a'])), order)
  assert.deepEqual(plain(replaceInstalledPluginSlots(order, ['b', 'a'], ['a', 'b'])), order)
})
