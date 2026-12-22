/** 以实际日期算法和 Repository 验证鸿蒙追剧日历的周窗口、分页与会话边界。 */
import assert from 'node:assert/strict'
import test from 'node:test'
import { setImmediate } from 'node:timers/promises'
import { agentRepositoryRuntime } from './agent-repository-test-runtime.mjs'
import { conversationRuntime, plain } from './agent-conversation-test-runtime.mjs'

const dates = 'harmony/features/subscribe/src/main/ets/SubscribeCalendarDates.ets'
const { calendarDateAfter, calendarDateKey, subscribeCalendarWeek } = conversationRuntime().load(dates)

/** 交付合成 HTTP 响应，并放行 Repository 发出下一步请求。 */
async function reply(client, status, value) {
  assert.ok(client, '应有待处理的 HTTP 请求')
  client.resolve({ responseCode: status, result: JSON.stringify(value), header: {} })
  await setImmediate()
}

test('以设备本地日期定位自然周，跨夏令时与跨年不偏移一天', () => {
  const previousZone = process.env.TZ
  process.env.TZ = 'America/Los_Angeles'
  try {
    const lateSaturday = new Date('2026-03-08T07:30:00Z')
    assert.equal(calendarDateKey(lateSaturday), '2026-03-07')
    const springWeek = subscribeCalendarWeek(calendarDateAfter(lateSaturday, 1))
    assert.equal(springWeek.start, '2026-03-08')
    assert.equal(springWeek.end, '2026-03-15')
    assert.deepEqual(plain(springWeek.days.map(day => day.key)), [
      '2026-03-08', '2026-03-09', '2026-03-10', '2026-03-11', '2026-03-12', '2026-03-13', '2026-03-14',
    ])
    const newYearWeek = subscribeCalendarWeek(new Date(2027, 0, 1, 10))
    assert.equal(newYearWeek.start, '2026-12-27')
    assert.equal(newYearWeek.end, '2027-01-03')
    assert.equal(subscribeCalendarWeek(calendarDateAfter(newYearWeek.days[0].date, -7)).start, '2026-12-20')
    assert.equal(subscribeCalendarWeek(calendarDateAfter(newYearWeek.days[0].date, 7)).start, '2027-01-03')
  } finally {
    if (previousZone === undefined) delete process.env.TZ
    else process.env.TZ = previousZone
  }
})

test('分页使用同一个开区间，保留无分集电影与来源正确的特别篇', async () => {
  const { repo, clients, base } = agentRepositoryRuntime()
  const loading = repo.fetchSubscribeCalendar('2026-03-08', '2026-03-15')
  assert.equal(clients[0].url, `${base}/api/v1/subscribe/`)
  await reply(clients[0], 200, [
    { id: 12, name: '合成剧集', type: '电视剧', season: 0, media_source: 'bangumi', media_id: '182', description: '合成简介' },
  ])
  const query = `${base}/api/v1/subscribe/calendar?start=2026-03-08&end=2026-03-15`
  assert.equal(clients[1].url, `${query}&page=1&count=200`)
  await reply(clients[1], 200, { total: 3, items: [
    { date: '2026-03-08', subscribe: { id: 12, name: '合成剧集', type: '电视剧', season: 0 },
      episodes: [{ episode_number: 1, name: '特辑一' }, { episode_number: 2, name: '特辑二' }] },
  ] })
  assert.equal(clients[2].url, `${query}&page=2&count=200`)
  await reply(clients[2], 200, { total: 3, items: [
    { date: '2026-03-14', subscribe: { id: 13, name: '合成电影', type: '电影', media_source: 'douban', media_id: '27' }, episodes: [] },
    { date: '2026-03-15', subscribe: { id: 14, name: '窗口外条目' }, episodes: [] },
  ] })
  const result = await loading
  assert.deepEqual(plain(result.map(entry => entry.id)), ['12_2026-03-08_1', '12_2026-03-08_2', '13_2026-03-14_0'])
  assert.equal(result[0].subscription.mediaSource, 'bangumi')
  assert.equal(result[0].subscription.mediaId, '182')
  assert.equal(result[0].subscription.season, 0)
  assert.equal(result[0].subscription.description, '合成简介')
  assert.equal(result[2].subscription.type, '电影')
  assert.equal(result[2].subscription.mediaSource, 'douban')
  assert.equal(result[2].subscription.mediaId, '27')
  assert.equal(clients.length, 3)
})

test('旧账号的日历请求在切换账号后不能继续请求下一页', async () => {
  const { repo, clients } = agentRepositoryRuntime()
  const loading = repo.fetchSubscribeCalendar('2026-03-08', '2026-03-15')
  const rejected = assert.rejects(loading, /会话.*变/)
  await reply(clients[0], 200, [])
  const first = clients[1]
  repo.setAuthToken('synthetic-new-session')
  await reply(first, 200, { total: 2, items: [
    { date: '2026-03-08', subscribe: { id: 1, name: '旧账号排期' }, episodes: [] },
  ] })
  await rejected
  assert.equal(clients.length, 2)
})

test('续页失败或响应缺少分页结构时拒绝不完整的日期窗口', async () => {
  const { repo, clients } = agentRepositoryRuntime()
  const loading = repo.fetchSubscribeCalendar('2026-03-08', '2026-03-15')
  const rejected = assert.rejects(loading, /加载日历失败/)
  await reply(clients[0], 200, [])
  await reply(clients[1], 200, { total: 2, items: [
    { date: '2026-03-08', subscribe: { id: 1, name: '第一页排期' }, episodes: [] },
  ] })
  await reply(clients[2], 503, {})
  await rejected

  const malformed = repo.fetchSubscribeCalendar('2026-03-08', '2026-03-15')
  const malformedRejected = assert.rejects(malformed, /日历响应格式无效/)
  await reply(clients[3], 200, [])
  await reply(clients[4], 200, { total: 0 })
  await malformedRejected
})
