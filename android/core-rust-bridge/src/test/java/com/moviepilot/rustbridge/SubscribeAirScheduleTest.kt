package com.moviepilot.rustbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate

/** 订阅卡片上线时间条：与 iOS `SubscribeAirScheduleModelTests` 同一组用例，保证三端文案与目标集一致。 */
class SubscribeAirScheduleTest {
    /** 2026-12-05（周六）。 */
    private val today = LocalDate.of(2026, 12, 5)

    /** 所有用例固定同一天，独立于测试机时区和实际运行时间。 */
    private fun project(episode: Int?, date: String?) = SubscribeAirSchedule.project(episode, date, today)

    /** 电影即将上映显示星期与倒计时。 */
    @Test fun movieUpcoming() {
        val p = project(null, "2026-12-08")
        assertEquals(SubscribeAirPhase.UPCOMING, p.phase)
        assertEquals("12月8日 周二 上映", p.title)
        assertEquals("3天后", p.relativeText)
    }

    /** 明天与超过倒计时阈值的远期日期。 */
    @Test fun upcomingThresholds() {
        assertEquals("明天", project(null, "2026-12-06").relativeText)
        val far = project(null, "2027-06-01")
        assertEquals("2027年6月1日 上映", far.title)
        assertNull(far.relativeText)
    }

    /** 今天上线且兼容带时间的日期字符串。 */
    @Test fun today() {
        val p = project(5, "2026-12-05 20:00:00")
        assertEquals(SubscribeAirPhase.TODAY, p.phase)
        assertEquals("E05 · 今天播出", p.title)
        assertEquals("今天上映", project(null, "2026-12-05").title)
    }

    /** 已过日期弱化并在 30 天内显示相对时间。 */
    @Test fun passed() {
        val movie = project(null, "2026-12-01")
        assertEquals(SubscribeAirPhase.PASSED, movie.phase)
        assertEquals("已上映 · 12月1日 周二", movie.title)
        assertEquals("4天前", movie.relativeText)
        assertEquals("昨天", project(4, "2026-12-04").relativeText)
        val old = project(4, "2025-03-02")
        assertEquals("E04 · 2025年3月2日 已播出", old.title)
        assertNull(old.relativeText)
    }

    /** 缺少日期时进入待定阶段。 */
    @Test fun pending() {
        assertEquals("上映时间待定", project(null, null).title)
        val p = project(108, "")
        assertEquals(SubscribeAirPhase.PENDING, p.phase)
        assertEquals("E108 · 播出时间待定", p.title)
    }

    /** 普通模式精确 note 定位第一处跳集缺口。 */
    @Test fun ordinaryGap() {
        assertEquals(
            4,
            SubscribeAirSchedule.targetEpisode(12, lackEpisode = 2, completedEpisode = 10, note = listOf(1, 2, 3, 5, 6, 7, 8, 9, 10, 11)),
        )
    }

    /** note 不精确时按顺序假设已有前 N 集；起始集之前不作为目标。 */
    @Test fun sequentialAndStart() {
        assertEquals(7, SubscribeAirSchedule.targetEpisode(10, lackEpisode = 4, completedEpisode = 6, note = emptyList()))
        assertEquals(5, SubscribeAirSchedule.targetEpisode(12, startEpisode = 5, lackEpisode = 8, completedEpisode = 4, note = emptyList()))
    }

    /** 洗版模式取首个尚未获取的集，全部已获取时不显示。 */
    @Test fun bestVersion() {
        assertEquals(6, SubscribeAirSchedule.targetEpisode(8, lackEpisode = 3, completedEpisode = 2, bestVersion = true))
        assertNull(SubscribeAirSchedule.targetEpisode(8, lackEpisode = 0, completedEpisode = 2, bestVersion = true))
    }

    /** 全部已有或缺少总集数时不显示。 */
    @Test fun noTarget() {
        assertNull(SubscribeAirSchedule.targetEpisode(6, lackEpisode = 0, completedEpisode = 6))
        assertNull(SubscribeAirSchedule.targetEpisode(0))
        assertNull(SubscribeAirSchedule.targetEpisode(null))
    }

    /** 倒计时与已过日期在阈值当天显示，次日隐藏；非法日期不能滚动到下个月。 */
    @Test fun dateBoundaries() {
        assertEquals("99天后", project(null, today.plusDays(99).toString()).relativeText)
        assertNull(project(null, today.plusDays(100).toString()).relativeText)
        assertEquals("30天前", project(null, today.minusDays(30).toString()).relativeText)
        assertNull(project(null, today.minusDays(31).toString()).relativeText)
        assertEquals(SubscribeAirPhase.PENDING, project(null, "2026-02-29").phase)
        assertEquals(SubscribeAirPhase.PENDING, project(null, "2026-04-31").phase)
        assertEquals("E05 · 12月8日 周二 播出", project(5, "2026-12-08T00:00:00Z").title)
    }

    /** 普通及洗版模式保留 note 的非连续位置，起订范围之外不误报缺集。 */
    @Test fun sparseAndOutOfRangeFacts() {
        assertEquals(3, SubscribeAirSchedule.targetEpisode(10, completedEpisode = 3, note = listOf(7)))
        assertEquals(3, SubscribeAirSchedule.targetEpisode(10, completedEpisode = 3, note = listOf(0, 7, 7, 99)))
        assertEquals(2, SubscribeAirSchedule.targetEpisode(8, lackEpisode = 4, completedEpisode = 2, note = listOf(6, 7),
            bestVersion = true, episodePriority = mapOf("1" to 100, "4" to 100, "6" to 50)))
        assertNull(SubscribeAirSchedule.targetEpisode(8, startEpisode = 9, lackEpisode = 8))
    }
}
