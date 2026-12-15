/** 使用真实仓库回归消息页长、分类、已读完和旧认证回包。 */
import assert from 'node:assert/strict'
import test from 'node:test'
import { agentRepositoryRuntime } from './agent-repository-test-runtime.mjs'

test('消息分页区分有效空页、无效响应和旧登录回包', async () => {
  const { repo, base } = agentRepositoryRuntime()
  const requests = []
  let response = { status: 200, body: '[{"id":7,"mtype":"订阅","title":"更早的订阅"}]' }
  repo.get = async (parts, query) => {
    requests.push([parts.join('/'), query.page, query.count])
    return response
  }

  const first = await repo.fetchMessages(1, 20)
  assert.equal(first.length, 1)
  assert.equal(first[0].id, '7')
  assert.equal(first[0].category, '订阅')
  response = { status: 503, body: '{}' }
  assert.equal(await repo.fetchMessages(2, 20), null)
  response = { status: 200, body: '{"success":true,"data":[]}' }
  assert.equal((await repo.fetchMessages(2, 20)).length, 0)
  response = { status: 200, body: '{"success":false,"data":[]}' }
  assert.equal(await repo.fetchMessages(3, 20), null)
  assert.deepEqual(requests, [
    ['message/web', '1', '20'], ['message/web', '2', '20'],
    ['message/web', '2', '20'], ['message/web', '3', '20'],
  ])

  let release
  repo.get = () => new Promise(resolve => { release = resolve })
  const stale = repo.fetchMessages(3, 20)
  repo.configure(base, 'synthetic-new-session', 'synthetic-user', false)
  release({ status: 200, body: '[]' })
  assert.equal(await stale, null)
})
