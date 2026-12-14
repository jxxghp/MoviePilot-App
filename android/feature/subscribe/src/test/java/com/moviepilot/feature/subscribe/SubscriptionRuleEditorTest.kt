package com.moviepilot.feature.subscribe

import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证订阅页菜单、单条编辑及迟到响应之间的隔离。 */
class SubscriptionRuleEditorTest {
    private val album = SubscribeItemDto(id = 73, type = "音乐", name = "专辑", audioFormat = "AIFF")
    private val defaults = album.copy(id = 0, name = "音乐")

    /** 第零季和未填分开处理，拒绝会被转换成其它数字的文本。 */
    @Test fun seriesNumbersRejectFractionsAndOutOfRangeSeasons() {
        for (value in listOf("", "0", "1", "100")) assertTrue(validSubscriptionNumber(value, 100))
        for (value in listOf("-1", "1.5", "1e2", "101", "999999999999")) assertFalse(validSubscriptionNumber(value, 100))
        assertTrue(validSubscriptionNumber("1050"))
        assertFalse(validSubscriptionNumber("999999999999"))
    }

    /** 区分切回系统与未输入，粘贴非法值不能变成另一个合法小时数。 */
    @Test fun customIntervalRequiresWholeHoursAndExplicitReset() {
        val system = SubscriptionInterval(null)
        assertTrue(system.valid)
        assertNull(system.hours)
        assertEquals(24, system.custom(true).hours)
        for (hours in listOf(1, 7, 8760)) {
            val custom = SubscriptionInterval(hours.toString())
            assertTrue(custom.valid)
            assertEquals(hours, custom.hours)
            assertEquals(system, custom.custom(false))
        }
        for (raw in listOf("", "0", "-1", "+1", "1.5", "1e2", "8761", "9999999999999")) {
            assertFalse(raw, SubscriptionInterval(raw).valid)
        }
    }

    /** 管理员可见全部启用类型，普通成员只读单条详情。 */
    @Test fun menuFollowsPermissionAndMusicSwitch() = runTest {
        val member = SubscriptionRuleEditor(false, true) { true }
        assertTrue(member.defaultTypes.isEmpty())
        assertFalse(member.open("音乐") { error("普通成员不能读取全局编辑草稿") })
        assertTrue(member.open("音乐", 73) { album })
        val movies = SubscriptionRuleEditor(true, false) { true }
        assertEquals(listOf("电影", "电视剧"), movies.defaultTypes)
        assertFalse(movies.open("音乐") { error("不读取关闭的类型") })
        assertFalse(movies.open("音乐", 73) { error("不读取关闭的单条") })
        val all = SubscriptionRuleEditor(true, true) { true }
        assertEquals(listOf("电影", "电视剧", "音乐"), all.defaultTypes)
        assertTrue(all.open("音乐") { defaults })
        all.dismiss()
        assertNull(all.draft)
    }

    /** 详情必须和所选条目相同，不允许失败后编辑缺少原值的空表单。 */
    @Test fun invalidDetailsNeverOpen() = runTest {
        val editor = SubscriptionRuleEditor(true, true) { true }
        assertFalse(editor.open("音乐", 0) { error("无效 ID") })
        for (bad in listOf(null, album.copy(id = 72), album.copy(type = "电影"), defaults)) {
            assertFalse(editor.open("音乐", 73) { bad })
            assertTrue(editor.error.orEmpty().contains("失败"))
            assertNull(editor.draft)
        }
    }

    /** 旧选择、已关闭的表单以及失效登录实例的回调不可重新展示。 */
    @Test fun staleResponsesCannotReopen() = runTest {
        for (reason in listOf("replaced", "logout", "dismissed")) {
            var valid = true
            val editor = SubscriptionRuleEditor(true, true) { valid }
            val wait = CompletableDeferred<SubscribeItemDto>()
            val old = async(start = CoroutineStart.UNDISPATCHED) { editor.open("音乐") { wait.await() } }
            when (reason) {
                "replaced" -> assertTrue(editor.open("音乐", 73) { album })
                "logout" -> valid = false
                else -> editor.dismiss()
            }
            wait.complete(defaults)
            assertFalse(old.await())
            assertEquals(if (reason == "replaced") album else null, editor.draft)
        }
    }

    /** 保存失败保留原草稿，重试只走匹配的写入通道，进行中忽略二次提交。 */
    @Test fun saveFailureRetainsDraftAndRetryIsExclusive() = runTest {
        val editor = SubscriptionRuleEditor(true, true) { true }
        val changed = defaults.copy(audioFormat = "PCM")
        assertTrue(editor.open("音乐") { defaults })
        assertNull(editor.save(changed, { _, _ -> false to "拒绝" }, { error("单条") }))
        assertEquals("拒绝", editor.error)
        assertEquals(defaults, editor.draft)
        val wait = CompletableDeferred<Pair<Boolean, String>>()
        val pending = async(start = CoroutineStart.UNDISPATCHED) {
            editor.save(changed, { type, item ->
                assertEquals("音乐", type)
                assertEquals(changed, item)
                wait.await()
            }, { error("单条") })
        }
        editor.dismiss()
        assertTrue(editor.saving)
        assertNull(editor.save(changed, { _, _ -> error("重复") }, { error("单条") }))
        wait.complete(true to "完成")
        assertEquals("完成", pending.await())
        assertNull(editor.draft)
        assertTrue(editor.open("音乐", 73) { album })
        assertNull(editor.save(changed, { _, _ -> error("默认") }, { error("错误 ID") }))
        assertEquals("更新", editor.save(album.copy(audioFormat = "PCM"), { _, _ -> error("默认") }, { true to "更新" }))
    }
}
