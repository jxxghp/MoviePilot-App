package com.moviepilot.feature.media

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 在设备上测量分季页实际使用的占位，覆盖手机单列和大屏多列；不依赖服务端或 Rust 库。 */
@RunWith(AndroidJUnit4::class)
class SeasonEpisodeListSkeletonTest {
    @get:Rule val compose = createComposeRule()

    /** 单列骨架作为 LazyColumn 子项时必须能完成测量，并可由外层列表滚动至其后方。 */
    @Test fun singleColumnLoadingKeepsOuterListScrollable() {
        assertLoadingAndLoadedContent(columns = 1)
    }

    /** 多列骨架同样不能创建嵌套 LazyVerticalGrid，加载完成后仍由原列表承载分集内容。 */
    @Test fun multiColumnLoadingKeepsOuterListScrollable() {
        assertLoadingAndLoadedContent(columns = 2)
    }

    private fun assertLoadingAndLoadedContent(columns: Int) {
        var loading by mutableStateOf(true)
        compose.setContent {
            MoviePilotTheme(NativeAppearanceStore(null)) {
                Box(Modifier.requiredSize(width = 340.dp, height = 240.dp)) {
                    LazyColumn(Modifier.fillMaxSize().testTag("season_list")) {
                        item(key = "episodes_skeleton") {
                            if (loading) {
                                SeasonEpisodeListSkeleton(columns = columns)
                            } else {
                                Text("第 1 集", Modifier.testTag("loaded_episode"))
                            }
                        }
                        item(key = "after_episodes") {
                            Text("列表底部", Modifier.height(48.dp).testTag("after_episodes"))
                        }
                    }
                }
            }
        }
        compose.onNodeWithContentDescription("正在加载内容").assertIsDisplayed()
        compose.onNodeWithTag("season_list").performScrollToNode(hasTestTag("after_episodes"))
        compose.onNodeWithTag("after_episodes").assertIsDisplayed()
        compose.runOnIdle { loading = false }
        compose.onNodeWithTag("season_list").performScrollToNode(hasTestTag("loaded_episode"))
        compose.onNodeWithTag("loaded_episode").assertIsDisplayed()
    }
}
