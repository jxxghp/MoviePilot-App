/** 回归鸿蒙订阅广场的真实 Repository 请求、媒体身份和失败语义。 */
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

test('热门推荐提交排序、类型和评分，短页继续并保留同一剧集的不同季', async () => {
  const { repo, clients, base } = agentRepositoryRuntime()
  const filters = { sort: 'rating', genreId: 10765, minRating: 8 }
  const first = repo.fetchSubscribePopular('电视剧', 1, filters)
  assert.equal(decodeURI(clients.at(-1).url), `${base}/api/v1/subscribe/popular?stype=电视剧&page=1&count=30&sort_type=rating&genre_id=10765&min_rating=8`)
  clients.at(-1).resolve({ responseCode: 200, header: {}, result: JSON.stringify([
    { title: '剧集第一季', type: '电视剧', media_source: 'themoviedb', media_id: '71', season: 1, popularity: 120 },
    { title: '剧集第二季', type: '电视剧', media_source: 'themoviedb', media_id: '71', season: 2, popularity: 121 },
  ]) })
  const page = await first
  assert.equal(page.hasMore, true)
  assert.notEqual(page.items[0].key, page.items[1].key)
  assert.equal(page.items[0].media.mediaId, page.items[1].media.mediaId)
  assert.deepEqual(Array.from(page.items, row => row.popularity), [120, 121])

  const failed = repo.fetchSubscribePopular('电视剧', 2, filters)
  clients.at(-1).resolve({ responseCode: 503, result: '{}', header: {} })
  await assert.rejects(failed, /读取热门订阅失败/)
  const refused = repo.fetchSubscribePopular('电视剧', 2, filters)
  clients.at(-1).resolve({ responseCode: 200, result: '{"success":false,"data":[]}', header: {} })
  await assert.rejects(refused, /读取热门订阅失败/)

  const empty = repo.fetchSubscribePopular('电影', 1, { sort: 'count', genreId: 0, minRating: 0 })
  assert.equal(decodeURI(clients.at(-1).url), `${base}/api/v1/subscribe/popular?stype=电影&page=1&count=30&sort_type=count`)
  clients.at(-1).resolve({ responseCode: 200, result: '[]', header: {} })
  const end = await empty
  assert.equal(end.hasMore, false)
  assert.equal(end.items.length, 0)
})
