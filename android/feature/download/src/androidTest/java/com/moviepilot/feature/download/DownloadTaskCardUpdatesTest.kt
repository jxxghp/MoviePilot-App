package com.moviepilot.feature.download

import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.moviepilot.rustbridge.DownloadTaskDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** 下载卡片轮询、海报失败恢复及真实图片像素回归；复用全离线生产宿主。 */
@RunWith(AndroidJUnit4::class)
class DownloadTaskCardUpdatesTest : DownloadTaskCardTestHost() {
    /** 海报列遵循网页 <=336dp 的88dp响应式宽度，纵向覆盖整卡且进度区始终在右。 */
    @Test fun successfulPosterSpansCardHeightAndProgressStaysToItsRight() {
        show()
        awaitPoster()
        val poster = compose.onNodeWithTag("download-poster")
            .assertIsDisplayed().assertWidthIsEqualTo(88.dp)
        val posterBounds = poster.fetchSemanticsNode().boundsInRoot
        val cardBounds = compose.onNodeWithTag("download-card").fetchSemanticsNode().boundsInRoot
        assertEquals(cardBounds.top, posterBounds.top, 1f)
        assertEquals(cardBounds.bottom, posterBounds.bottom, 1f)
        for (tag in listOf("download-meta", "download-progress", "download-footer")) {
            val bounds = compose.onNodeWithTag(tag).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            assertTrue("$tag 不能延伸到通栏海报下方", bounds.left >= posterBounds.right)
        }
        val pixels = poster.captureToImage().toPixelMap()
        val center = pixels[pixels.width / 2, pixels.height / 2]
        assertTrue("绿色本机海报必须真实绘制，而非只存在图片语义节点",
            center.green > 0.9f && center.red < 0.1f && center.blue < 0.1f)
        assertEquals(listOf(posterUrl), attempts.toList())
    }

    /** 非窄卡片采用96dp海报列；不是把整个卡片内容再次按屏宽等比例拉伸。 */
    @Test fun wideCardUsesWebNinetySixDpPoster() {
        show(width = 360.dp)
        awaitPoster()
        compose.onNodeWithTag("download-poster").assertWidthIsEqualTo(96.dp)
    }

    /** 失败图片只尝试一次，切换为新海报 URL 后错误状态清零并重新加载。 */
    @Test fun changedPosterRecoversAfterFailureWithoutRetryLoop() {
        val initial = task().copy(media = task().media?.copy(poster = missingPosterUrl))
        val current = show(initial)
        awaitError(missingPosterUrl)
        compose.onNodeWithTag("download-poster").assertDoesNotExist()
        compose.runOnIdle { current.value = current.value.copy(media = current.value.media?.copy(poster = posterUrl)) }
        awaitPoster()
        compose.onNodeWithTag("download-poster").assertIsDisplayed()
        compose.onNodeWithText("离线剧集", substring = false).assertIsDisplayed()
        assertEquals(listOf(missingPosterUrl, posterUrl), attempts.toList())
        assertEquals(listOf(missingPosterUrl), errors.toList())
        assertEquals(listOf(posterUrl), successes.toList())
    }

    /** 轮询更新 ETA、暂停状态和百分比后，界面和按钮语义必须同步变化且仍可操作。 */
    @Test fun pollingUpdatesEtaStateProgressAndToggleAction() {
        var toggles = 0
        val current = show(task().copy(media = null, leftTime = "1分26秒")) { toggles++ }
        compose.onNodeWithText("剩余 1分26秒", substring = false).assertIsDisplayed()
        compose.runOnIdle { current.value = current.value.copy(leftTime = "58秒", progress = 99.99) }
        compose.onNodeWithText("剩余 1分26秒", substring = false).assertDoesNotExist()
        compose.onNodeWithText("剩余 58秒", substring = false).assertIsDisplayed()
        compose.onNodeWithText("99%", substring = false).assertIsDisplayed()
        compose.runOnIdle { current.value = current.value.copy(state = "paused") }
        compose.onNodeWithText("剩余 58秒", substring = false).assertDoesNotExist()
        compose.onNodeWithText("已暂停", substring = false).assertIsDisplayed()
        compose.onNodeWithContentDescription("恢复下载").assertIsDisplayed().performClick()
        compose.runOnIdle { assertEquals(1, toggles); current.value = current.value.copy(state = "downloading", leftTime = "--") }
        compose.onNodeWithText("剩余", substring = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("暂停下载").assertIsDisplayed().performClick()
        compose.runOnIdle { assertEquals(2, toggles) }
    }

    /** 旧 DTO 无识别信息时不请求扁平海报，并且种子标题只出现一次。 */
    @Test fun legacyDtoDoesNotFetchPosterOrRepeatTorrentTitle() {
        val current = show(DownloadTaskDto(title = "未识别种子", poster = posterUrl))
        compose.onAllNodesWithText("未识别种子", substring = false).assertCountEquals(1)
        compose.onNodeWithTag("download-poster").assertDoesNotExist()
        compose.runOnIdle { assertTrue(attempts.isEmpty()); current.value = DownloadTaskDto() }
        compose.onAllNodesWithText("未知", substring = false).assertCountEquals(1)
        compose.runOnIdle { assertTrue(attempts.isEmpty()) }
    }
}
