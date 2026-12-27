package com.moviepilot.feature.media

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.rustbridge.MoviePilotRepository
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 在设备上执行媒体库详情入口，覆盖 JVM 单测无法触发的 ART 类校验。 */
@RunWith(AndroidJUnit4::class)
class MediaServerDetailScreenTest {
    @get:Rule val compose = createComposeRule()

    /** 用空条目跳过网络请求，切换服务器后仍应显示当前条目的备用信息。 */
    @Test fun detailLoadsAndChangesServerWithoutVerifierFailure() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val repository = MoviePilotRepository.shared(context)
        var server by mutableStateOf("测试媒体库一")
        compose.setContent {
            MoviePilotTheme(NativeAppearanceStore(null)) {
                MediaServerDetailScreen(
                    itemId = "",
                    server = server,
                    fallbackTitle = "测试影片",
                    repository = repository,
                    onBack = {},
                    onPlayMedia = {},
                    onSearchResource = {},
                    onOpenMedia = {},
                    onOpenServerDetail = { _, _, _, _ -> },
                    onOpenPerson = {},
                )
            }
        }
        compose.onNodeWithText("测试媒体库一").assertIsDisplayed()
        compose.runOnIdle { server = "测试媒体库二" }
        compose.onNodeWithText("测试媒体库二").assertIsDisplayed()
        compose.onNodeWithText("测试影片").assertIsDisplayed()
    }
}
