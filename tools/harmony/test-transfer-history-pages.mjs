import assert from 'node:assert/strict'
import test from 'node:test'
import { agentRepositoryRuntime } from './agent-repository-test-runtime.mjs'

test('整理历史向后端传页码和失败筛选，维持总数并拒绝业务错误信封', async () => {
  const { repo, clients } = agentRepositoryRuntime()
  const ids = []
  for (let page = 1; page <= 3; page++) {
    const pending = repo.fetchTransferHistoryPage(page, 30, ' 关键词 ', false)
    const http = clients.at(-1)
    const url = new URL(http.url)
    assert.equal(url.pathname, '/instance/api/v1/history/transfer')
    assert.equal(url.searchParams.get('page'), String(page))
    assert.equal(url.searchParams.get('count'), '30')
    assert.equal(url.searchParams.get('status'), 'false')
    assert.equal(url.searchParams.get('title'), '关键词')
    const first = (page - 1) * 30 + 1
    const list = Array.from({ length: Math.min(30, 62 - first) }, (_, index) =>
      ({ id: first + index, title: '一条整理记录', status: false }))
    http.resolve({ responseCode: 200, result: JSON.stringify({ success: true, data: { list, total: 61 } }), header: {} })
    const result = await pending
    assert.equal(result.total, 61)
    ids.push(...result.list.map(row => row.id))
  }
  assert.deepEqual(ids, Array.from({ length: 61 }, (_, index) => index + 1))
  const failed = repo.fetchTransferHistoryPage(2, 30, '', false)
  clients.at(-1).resolve({ responseCode: 200, result: '{"success":false,"message":"synthetic refused"}', header: {} })
  await assert.rejects(failed, /整理历史/)
})
