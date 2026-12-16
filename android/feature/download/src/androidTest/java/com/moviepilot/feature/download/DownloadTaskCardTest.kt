package com.moviepilot.feature.download

import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.moviepilot.designsystem.NativeAppLanguage
import com.moviepilot.rustbridge.DownloadTaskDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** 下载卡片生产 Composable 的离线界面与无障碍回归；继承宿主的本机图片夹具。 */
@RunWith(AndroidJUnit4::class)
class DownloadTaskCardTest : DownloadTaskCardTestHost() {
    /** 海报、识别标题、季集、大小、来源、速率、进度和状态均实际进入生产语义树。 */
    @Test fun rendersRecognizedInformationAndPoster() {
        show()
        awaitPoster()
        compose.onNodeWithTag("download-poster").assertIsDisplayed()
        listOf(
            "离线剧集", "2026 · S01 E02", "Offline.Show.S01E02.1080p", "电视剧",
            "1.50 GB", "演示站点", "2 MiB/s", "0 B/s", "40%", "下载中", "剩余 1小时20分",
        ).forEach { text -> compose.onNodeWithText(text, substring = true).assertIsDisplayed() }
        assertEquals(listOf(posterUrl), attempts.toList())
        assertEquals(listOf(posterUrl), successes.toList())
    }

    /** 英语覆盖卡片状态和操作名称，任务名和后端提供的剩余时间保持原样。 */
    @Test fun selectedLanguageTranslatesCardBeyondDeviceLocale() {
        show(task().copy(leftTime = "1小时20分"), language = NativeAppLanguage.English, width = 360.dp)
        compose.onNodeWithText("离线剧集", substring = true).assertIsDisplayed()
        compose.onNodeWithText("TV show").assertIsDisplayed()
        compose.onNodeWithText("Downloading").assertIsDisplayed()
        compose.onNodeWithText("1小时20分 remaining").assertIsDisplayed()
        compose.onNodeWithContentDescription("Pause download").assertIsDisplayed()
        compose.onNodeWithContentDescription("Task settings").assertIsDisplayed()
    }

    /** 未识别任务显示“未知”一次；同值种子标题不能制造重复标题节点。 */
    @Test fun unknownTaskDoesNotDuplicateUnknownTitle() {
        show(DownloadTaskDto(title = "未知", name = "", state = "paused", progress = 0.0))
        compose.onAllNodesWithText("未知", substring = false).assertCountEquals(1)
        compose.onNodeWithContentDescription("恢复下载").assertIsDisplayed()
    }

    /** 暂停任务不展示旧 ETA，恢复按钮仍连接调用方回调。 */
    @Test fun pausedTaskHidesEtaAndInvokesToggle() {
        var toggles = 0
        show(task().copy(state = "paused", leftTime = "999天23时59分59秒")) { toggles++ }
        compose.onNodeWithText("已暂停", substring = true).assertIsDisplayed()
        compose.onNodeWithText("999天23时59分59秒", substring = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("恢复下载").assertIsDisplayed().performClick()
        compose.runOnIdle { assertEquals(1, toggles) }
    }

    /** 零进度仍有可访问 progressbar，范围值严格为零而不是网页历史的最小填充。 */
    @Test fun zeroProgressExposesZeroRangeSemantics() {
        show(task().copy(progress = 0.0, state = "downloading"))
        compose.onNodeWithTag("download-progress").assertIsDisplayed()
        val range = compose.onNodeWithTag("download-progress").fetchSemanticsNode()
            .config[SemanticsProperties.ProgressBarRangeInfo]
        assertEquals(ProgressBarRangeInfo(0f, 0f..1f), range)
        compose.onNodeWithTag("download-progress-fill", useUnmergedTree = true).assertWidthIsEqualTo(0.dp)
        compose.onNodeWithText("0%", substring = false).assertIsDisplayed()
    }

    /** 超长 ETA 在窄卡片和放大字号下仍可见，且折行区域不侵入右侧暂停按钮。 */
    @Test fun longEtaWrapsWithoutHidingOrOverlappingToggle() {
        show(
            task().copy(leftTime = "999天23时59分59秒", progress = 99.99,
                media = task().media?.copy(poster = null)),
            width = 190.dp,
            fontScale = 1.45f,
        )
        val etaNode = compose.onNodeWithText("剩余 999天23时59分59秒", substring = false).assertIsDisplayed()
        val layouts = mutableListOf<TextLayoutResult>()
        etaNode.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { action -> action(layouts) }
        assertEquals(1, layouts.size)
        val layout = layouts.single()
        assertTrue("窄屏大字号应真实折行而非挤压按钮", layout.lineCount > 1)
        assertFalse("语义中有完整文字还不够，真实布局不能溢出", layout.hasVisualOverflow)
        for (line in 0 until layout.lineCount) assertFalse(layout.isLineEllipsized(line))
        val eta = etaNode.fetchSemanticsNode().boundsInRoot
        val card = compose.onNodeWithTag("download-card").fetchSemanticsNode().boundsInRoot
        assertTrue("ETA 必须完整保留在卡片内", eta.top >= card.top && eta.bottom <= card.bottom + 1f)
        val toggle = compose.onNodeWithContentDescription("暂停下载")
            .assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val disjoint = eta.right <= toggle.left || eta.left >= toggle.right ||
            eta.bottom <= toggle.top || eta.top >= toggle.bottom
        assertTrue("长 ETA 不能与暂停操作区域重叠: eta=$eta toggle=$toggle", disjoint)
        compose.onNodeWithText("99%", substring = false).assertIsDisplayed()
    }

    /** 卡片内设置与删除调用各自入口，不借用暂停回调，也不自动执行删除。 */
    @Test fun inlineSettingsAndDeleteInvokeIndependentCallbacks() {
        var toggles = 0
        var settings = 0
        var deletes = 0
        show(onSettings = { settings++ }, onDelete = { deletes++ }, onToggle = { toggles++ })
        compose.onNodeWithContentDescription("任务设置").assertIsEnabled().performClick()
        compose.onNodeWithContentDescription("删除下载任务").assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(1, settings); assertEquals(1, deletes); assertEquals(0, toggles) }
    }

    /** 下载中的忙碌状态禁止三个入口重入；无 hash 时不能打开任务设置。 */
    @Test fun pendingActionsAndMissingHashDisableInlineSettings() {
        show(task().copy(hash = ""), actionPending = true)
        compose.onNodeWithContentDescription("任务设置").assertIsNotEnabled()
        compose.onNodeWithContentDescription("暂停下载").assertIsNotEnabled()
        compose.onNodeWithContentDescription("删除下载任务").assertIsNotEnabled()
    }

    /** 海报失败后仅移除海报层，标题、进度、状态和操作仍由同一生产卡片完成绘制。 */
    @Test fun failedPosterDoesNotBlockOtherCardContent() {
        val item = task().copy(media = task().media?.copy(poster = missingPosterUrl))
        show(item)
        awaitError(missingPosterUrl)
        compose.onNodeWithText("离线剧集", substring = true).assertIsDisplayed()
        compose.onNodeWithText("40%", substring = false).assertIsDisplayed()
        compose.onNodeWithTag("download-progress").assertIsDisplayed()
        compose.onNodeWithContentDescription("暂停下载").assertIsDisplayed()
        assertEquals(listOf(missingPosterUrl), attempts.toList())
        assertTrue(successes.isEmpty())
    }
}
