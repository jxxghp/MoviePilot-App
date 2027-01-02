package com.moviepilot.media

import org.junit.Assert.*
import com.moviepilot.media.bluray.BlurayKey
import org.junit.Test

/** 无 Android 类加载的遥控按键契约回归。 */
class RemotePlaybackKeysTest {
    private val hidden = RemotePlaybackKeyContext(isTelevision = true, controlsVisible = false, durationMs = 60_000L)
    /** 合成遥控器按下事件。 */
    private fun down(key: Int, time: Long = 1L, repeat: Int = 0) = RemotePlaybackKeyEvent(key, 0, repeat, time)
    /** 合成配对的按键释放事件。 */
    private fun up(key: Int, time: Long = 1L) = RemotePlaybackKeyEvent(key, 1, downTimeMs = time)

    /** 唤出控制层的确认按键只执行一次，其重复和抬起不得触发播放按钮。 */
    @Test fun confirmOnlyRevealsOnce() {
        val keys = RemotePlaybackKeys()
        assertEquals(RemotePlaybackAction.ShowControls, keys.handle(down(23), hidden).action)
        val visible = hidden.copy(controlsVisible = true)
        assertNull(keys.handle(down(23, repeat = 1), visible).action)
        assertTrue(keys.handle(up(23), visible).consumed)
        assertFalse(keys.handle(down(23, 2), visible).consumed)
    }

    /** 抽屉和弹窗中的方向、确认、重复和抬起全部交给默认导航。 */
    @Test fun menusAndVisibleControlsKeepNavigation() {
        for (context in listOf(hidden.copy(menuOpen = true), hidden.copy(controlsVisible = true))) {
            for (key in listOf(19, 20, 21, 22, 23, 66, 160)) {
                val keys = RemotePlaybackKeys()
                assertFalse(keys.handle(down(key), context).consumed)
                assertFalse(keys.handle(down(key, repeat = 1), context).consumed)
                assertFalse(keys.handle(up(key), context).consumed)
            }
        }
    }

    /** 播放暂停及独立播放/暂停媒体键在首次 DOWN 操作、UP 仅消费。 */
    @Test fun mediaKeysMapToEngineIndependentActions() {
        for ((key, playing, expected) in listOf(
            Triple(85, false, RemotePlaybackAction.Play), Triple(85, true, RemotePlaybackAction.Pause),
            Triple(126, true, RemotePlaybackAction.Play), Triple(127, false, RemotePlaybackAction.Pause),
            Triple(79, true, RemotePlaybackAction.Pause),
        )) {
            val keys = RemotePlaybackKeys()
            val context = hidden.copy(isPlaying = playing, menuOpen = true)
            assertEquals(expected, keys.handle(down(key), context).action)
            assertNull(keys.handle(down(key, repeat = 1), context).action)
            assertTrue(keys.handle(up(key), context).consumed)
        }
    }

    /** 十秒跳转在起点、终点和 Long 极值处不越界。 */
    @Test fun seekClampsWithoutOverflow() {
        fun seek(key: Int, position: Long, duration: Long) = RemotePlaybackKeys()
            .handle(down(key), hidden.copy(positionMs = position, durationMs = duration)).action
        assertEquals(RemotePlaybackAction.SeekTo(0), seek(21, 3_000, 60_000))
        assertEquals(RemotePlaybackAction.SeekTo(60_000), seek(22, 58_000, 60_000))
        assertEquals(RemotePlaybackAction.SeekTo(30_000), seek(22, 20_000, 60_000))
        assertEquals(RemotePlaybackAction.SeekTo(Long.MAX_VALUE), seek(22, Long.MAX_VALUE - 1, Long.MAX_VALUE))
        assertNull(seek(22, 1, 0))
        assertNull(RemotePlaybackKeys().handle(down(22), hidden.copy(canSeek = false)).action)
    }

    /** 音量、返回、非电视和画中画不被本地按键映射器截获。 */
    @Test fun systemAndTouchContextsPassThrough() {
        for (key in listOf(4, 24, 25, 164, 999)) {
            assertFalse(RemotePlaybackKeys().handle(down(key), hidden).consumed)
        }
        for (context in listOf(hidden.copy(isTelevision = false), hidden.copy(inPictureInPicture = true))) {
            for (key in listOf(23, 21, 22, 85)) assertFalse(RemotePlaybackKeys().handle(down(key), context).consumed)
        }
    }

    /** 未配对抬起和进入界面之前已开始的长按不产生动作。 */
    @Test fun orphanEventsAndNewPhysicalPressesAreSafe() {
        val keys = RemotePlaybackKeys()
        assertFalse(keys.handle(up(23), hidden).consumed)
        assertNull(keys.handle(down(85, repeat = 3), hidden).action)
        assertEquals(RemotePlaybackAction.Play, keys.handle(down(85), hidden).action)
        assertEquals(RemotePlaybackAction.Play, keys.handle(down(85, 2), hidden).action)
    }

    /** 盘内菜单独占方向键和确认键，不能快进或将按键释放传给随后打开的标题。 */
    @Test fun discMenuConsumesKeysAndMatchingRelease() {
        val keys = RemotePlaybackKeys()
        val menu = hidden.copy(discNavigation = true, discMenuVisible = true)
        for ((code, key) in mapOf(19 to BlurayKey.UP, 20 to BlurayKey.DOWN, 21 to BlurayKey.LEFT,
            22 to BlurayKey.RIGHT, 23 to BlurayKey.ENTER, 66 to BlurayKey.ENTER, 160 to BlurayKey.ENTER)) {
            assertEquals(RemotePlaybackAction.DiscKey(key), keys.handle(down(code), menu).action)
            assertNull(keys.handle(down(code, repeat = 1), menu).action)
            assertTrue(keys.handle(up(code), hidden).consumed)
            assertFalse(keys.handle(down(code), menu.copy(menuOpen = true)).consumed)
        }
        assertFalse(keys.handle(down(4), menu).consumed)
        assertNull(keys.handle(down(90), menu).action)
    }

    /** 盘内正片支持独立菜单键，普通正片和独立抽屉不抢占。 */
    @Test fun discTitleSupportsMenuButton() {
        val keys = RemotePlaybackKeys()
        assertFalse(keys.handle(down(82), hidden).consumed)
        val movie = hidden.copy(discNavigation = true)
        assertEquals(RemotePlaybackAction.DiscKey(BlurayKey.ROOT_MENU), keys.handle(down(82), movie).action)
        assertTrue(keys.handle(up(82), movie).consumed)
        assertFalse(keys.handle(down(82), movie.copy(menuOpen = true)).consumed)
    }

    /** 控制栏隐藏且浮现片头/片尾跳过胶囊时，按确认键直接执行跳过，方向上下键仍唤出控制栏。 */
    @Test fun skipPromptConfirmTriggersSkipSegment() {
        val keys = RemotePlaybackKeys()
        val withSkip = hidden.copy(skipPromptVisible = true)
        assertEquals(RemotePlaybackAction.SkipSegment, keys.handle(down(23), withSkip).action)
        assertTrue(keys.handle(up(23), withSkip).consumed)
        assertEquals(RemotePlaybackAction.ShowControls, keys.handle(down(20, 2), withSkip).action)
        assertFalse(keys.handle(down(23, 3), withSkip.copy(controlsVisible = true)).consumed)
    }
}
