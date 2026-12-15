/** 回归鸿蒙订阅社区的真实 Repository 请求、分享身份和失败语义。 */
import assert from 'node:assert/strict'
import test from 'node:test'
import { agentRepositoryRuntime } from './agent-repository-test-runtime.mjs'

test('社区分享按页和搜索名称请求，分别报告失败和成功空页', async () => {
  const { repo, clients, base } = agentRepositoryRuntime()
  const loaded = repo.fetchSubscribeShares(2, 30, ' galaxy series ')
  const second = clients.at(-1)
  assert.equal(second.url, `${base}/api/v1/subscribe/shares?page=2&count=30&name=galaxy+series`)
  second.resolve({
    responseCode: 200,
    result: '{"success":true,"data":[{"id":7,"name":"galaxy series","share_title":"原盘规则"}]}',
    header: {},
  })
  const received = await loaded
  assert.equal(received[0].id, 7)
  assert.equal(received[0].shareTitle, '原盘规则')

  const failed = repo.fetchSubscribeShares(3, 30, 'galaxy series')
  clients.at(-1).resolve({ responseCode: 503, result: '{}', header: {} })
  await assert.rejects(failed, /读取订阅分享失败/)

  const empty = repo.fetchSubscribeShares(1, 30, '')
  assert.equal(clients.at(-1).url, `${base}/api/v1/subscribe/shares?page=1&count=30`)
  clients.at(-1).resolve({ responseCode: 200, result: '[]', header: {} })
  assert.equal((await empty).length, 0)
})
