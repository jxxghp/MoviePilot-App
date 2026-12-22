package com.moviepilot.designsystem

import android.content.res.Configuration
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assert(hasFocus)
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 必须在 Android 设备/TV 模拟器执行的真实 Compose 焦点回归，不以 JVM 测试冒充遥控验收。 */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class RemoteNavigationTest {
    @get:Rule val compose = createComposeRule()

    /** 移动焦点不等于点击；高亮修饰符不创建第二个停靠点。 */
    @Test fun arrowsMoveOnceAndCenterActivatesOnlyFocusedItem() {
        var clicks = 0
        compose.setContent {
            val television = Configuration(LocalConfiguration.current).apply {
                uiMode = (uiMode and Configuration.UI_MODE_TYPE_MASK.inv()) or Configuration.UI_MODE_TYPE_TELEVISION
            }
            CompositionLocalProvider(LocalConfiguration provides television) {
                MoviePilotTheme(NativeAppearanceStore(null)) {
                    Row(Modifier.remoteInitialFocus()) {
                        Text("First", Modifier.size(100.dp).testTag("first").remoteFocusHighlight().clickable { clicks++ })
                        Text("Second", Modifier.size(100.dp).testTag("second").remoteFocusHighlight().clickable { clicks++ })
                    }
                }
            }
        }
        compose.onNodeWithTag("first").assertIsFocused().performKeyInput {
            keyDown(Key.DirectionRight)
            keyUp(Key.DirectionRight)
        }
        compose.onNodeWithTag("second").assertIsFocused()
        compose.runOnIdle { assertEquals(0, clicks) }
        compose.onNodeWithTag("second").performKeyInput {
            keyDown(Key.DirectionCenter)
            keyUp(Key.DirectionCenter)
        }
        compose.runOnIdle { assertEquals(1, clicks) }
    }

    /** 页面失活后再激活恢复原子项，而不是每次回到第一个按钮。 */
    @Test fun reactivatingPageRestoresItsLastFocusedChild() {
        val active = mutableStateOf(true)
        lateinit var second: FocusRequester
        lateinit var outside: FocusRequester
        compose.setContent {
            val television = Configuration(LocalConfiguration.current).apply { uiMode = Configuration.UI_MODE_TYPE_TELEVISION }
            CompositionLocalProvider(LocalConfiguration provides television) {
                Column {
                    Row(Modifier.remotePageFocus(active.value)) {
                        Text("First", Modifier.size(100.dp).testTag("first").clickable { })
                        second = remember { FocusRequester() }
                        Text("Second", Modifier.size(100.dp).testTag("second").focusRequester(second).clickable { })
                    }
                    outside = remember { FocusRequester() }
                    Text("Outside", Modifier.size(100.dp).testTag("outside").focusRequester(outside).clickable { })
                }
            }
        }
        compose.onNodeWithTag("first").assertIsFocused()
        compose.runOnIdle { second.requestFocus() }
        compose.onNodeWithTag("second").assertIsFocused()
        compose.runOnIdle { active.value = false; outside.requestFocus() }
        compose.onNodeWithTag("outside").assertIsFocused()
        compose.runOnIdle { active.value = true }
        compose.onNodeWithTag("second").assertIsFocused()
    }

    /** 输入框获得焦点时，完整输入容器而非文字行会收到高亮；附属按钮仍是独立焦点停靠点。 */
    @Test fun inputFocusHighlightCoversCompleteInputContainer() {
        compose.setContent {
            val television = Configuration(LocalConfiguration.current).apply {
                uiMode = (uiMode and Configuration.UI_MODE_TYPE_MASK.inv()) or Configuration.UI_MODE_TYPE_TELEVISION
            }
            CompositionLocalProvider(LocalConfiguration provides television) {
                MoviePilotTheme(NativeAppearanceStore(null)) {
                    val inputFocused = rememberRemoteInputFocusState()
                    Row(Modifier.remoteInitialFocus()) {
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxWidth()
                                .remoteInputFocusHighlight(inputFocused)
                                .testTag("input-container")
                                .size(width = 240.dp, height = 44.dp),
                        ) {
                            BasicTextField(
                                value = "",
                                onValueChange = {},
                                modifier = Modifier.fillMaxWidth().testTag("input-field").remoteInputFocusTracker(inputFocused),
                            )
                        }
                        Text(
                            "Clear",
                            modifier = Modifier.size(44.dp).testTag("clear").clickable { },
                        )
                    }
                }
            }
        }
        compose.onNodeWithTag("input-field").assertIsFocused()
        compose.onNodeWithTag("input-container").assert(hasFocus())
    }
}
