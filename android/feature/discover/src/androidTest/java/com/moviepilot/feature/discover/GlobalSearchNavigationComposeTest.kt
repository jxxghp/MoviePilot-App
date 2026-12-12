package com.moviepilot.feature.discover

import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.clickable
import androidx.compose.material3.Text
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 用生产搜索页与真实导航动画验证离开 Composition 后返回；离线夹具不冒充真实服务验收。 */
@RunWith(AndroidJUnit4::class)
class GlobalSearchNavigationComposeTest {
    @get:Rule val compose = createComposeRule()

    /** 详情动画结束确实卸载搜索页后，再返回仍显示原词和结果，不重新加载网络。 */
    @Test
    fun detailRoundTripRetainsSearchAfterCompositionWasDisposed() {
        val repository = MoviePilotRepository(ApplicationProvider.getApplicationContext())
        val state = GlobalSearchState("银河")
        val request = GlobalSearchRequest("银河", "media", emptySet(), "全部", true)
        var loads = 0
        runBlocking {
            state.loadSources { emptyList() }
            state.search(request) {
                loads++
                listOf(MediaCardItem(title = "银河回归结果", mediaId = "121"))
            }
        }
        var showsDetail by mutableStateOf(false)
        var disposed = false
        compose.setContent {
            val holder = rememberSaveableStateHolder()
            MoviePilotTheme(NativeAppearanceStore(null)) {
                AnimatedContent(showsDetail, label = "search-navigation-test") { detail ->
                    holder.SaveableStateProvider(if (detail) "detail" else "search") {
                        if (detail) {
                            Text("详情返回", Modifier.clickable { showsDetail = false })
                        } else {
                            DisposableEffect(Unit) { onDispose { disposed = true } }
                            GlobalSearchScreen(
                                repository = repository,
                                searchState = state,
                                onBack = {},
                                onOpenMedia = { showsDetail = true },
                                onPlayLibraryItem = {},
                            )
                        }
                    }
                }
            }
        }
        compose.onNodeWithText("银河回归结果").assertIsDisplayed().performClick()
        compose.waitForIdle()
        compose.runOnIdle { assertTrue(disposed) }
        compose.onNodeWithText("详情返回").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("银河").assertTextEquals("银河")
        compose.onNodeWithText("银河回归结果").assertIsDisplayed()
        compose.runOnIdle { assertEquals(1, loads) }
    }
}
