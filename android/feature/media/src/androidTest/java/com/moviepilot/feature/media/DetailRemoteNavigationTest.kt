package com.moviepilot.feature.media

import android.content.res.Configuration
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.unit.dp
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.designsystem.remotePageFocus
import org.junit.Rule
import org.junit.Test

/** Exercises the actual detail focus modifiers in a TV-configured Compose hierarchy. */
@OptIn(ExperimentalTestApi::class)
class DetailRemoteNavigationTest {
    @get:Rule val compose = createComposeRule()

    @Test fun overlayToolbarDownEntersLazyActionsAndPrimaryUpReturnsToBack() {
        compose.setContent {
            MoviePilotTheme(NativeAppearanceStore(null)) {
                val tvConfiguration = remember {
                    Configuration().apply { uiMode = Configuration.UI_MODE_TYPE_TELEVISION }
                }
                CompositionLocalProvider(LocalConfiguration provides tvConfiguration) {
                    val listState = rememberLazyListState()
                    val navigation = rememberDetailRemoteNavigation(
                        screenKey = "focus-test",
                        listState = listState,
                        active = true,
                        blocked = false,
                        ready = true,
                    )
                    Box(Modifier.fillMaxSize().remotePageFocus(active = true)) {
                        Box(Modifier.fillMaxSize().then(navigation.pageModifier())) {
                            LazyColumn(state = listState, modifier = Modifier.fillMaxSize()) {
                                item(key = "hero") { Spacer(Modifier.height(900.dp)) }
                                item(key = "actions") {
                                    Column(
                                        modifier = Modifier.then(navigation.actionsModifier()),
                                        verticalArrangement = Arrangement.spacedBy(12.dp),
                                    ) {
                                        Button(
                                            onClick = {},
                                            modifier = Modifier.testTag("focus_primary").then(navigation.primaryModifier()),
                                        ) { Text("播放") }
                                        Button(
                                            onClick = {},
                                            modifier = Modifier.testTag("focus_secondary").then(navigation.actionButtonModifier()),
                                        ) { Text("订阅") }
                                    }
                                }
                            }
                            Text(
                                "返回",
                                modifier = Modifier.align(Alignment.TopStart)
                                    .size(64.dp)
                                    .then(navigation.backModifier())
                                    .clickable {},
                            )
                            Text(
                                "搜索",
                                modifier = Modifier.align(Alignment.TopEnd)
                                    .size(64.dp)
                                    .then(navigation.toolbarModifier())
                                    .clickable {},
                            )
                        }
                    }
                }
            }
        }

        compose.waitUntil(5_000) {
            runCatching { compose.onNodeWithTag("focus_primary").assertIsFocused() }.isSuccess
        }
        compose.onNodeWithTag("focus_primary").performKeyInput { pressKey(Key.DirectionUp) }
        compose.onNodeWithText("返回").assertIsFocused()
        compose.onNodeWithText("返回").performKeyInput { pressKey(Key.DirectionDown) }
        compose.onNodeWithTag("focus_primary").assertIsFocused()
    }
}
