package com.moviepilot.designsystem

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 在同一个进度条节点上切换曲目，确保两种手势都使用新回调。 */
@RunWith(AndroidJUnit4::class)
class ExpressiveWavySliderTest {
    @get:Rule val compose = createComposeRule()

    /** 先启动点按和拖动监听，再更换时长，防止旧回调把新曲目的进度提交到上一曲。 */
    @Test fun tapsAndDragsUseCurrentTrack() {
        var duration by mutableIntStateOf(100)
        val progress = mutableMapOf<Int, Float>()
        val seeks = mutableListOf<Float>()
        compose.setContent {
            val track = duration
            ExpressiveWavySlider(
                value = 0f,
                onValueChange = { progress[track] = it },
                onValueChangeFinished = { seeks += progress.getValue(track) * track },
                isPlaying = false,
                activeColor = Color.White,
                inactiveColor = Color.Gray,
                modifier = Modifier.testTag("progress"),
            )
        }
        val slider = compose.onNodeWithTag("progress")
        slider.performTouchInput { click(center) }
        compose.runOnIdle {
            assertEquals(50f, seeks.single(), 1f)
            duration = 200
        }
        slider.performTouchInput { click(center) }
        slider.performTouchInput { swipe(percentOffset(0.2f, 0.5f), percentOffset(0.8f, 0.5f)) }
        compose.runOnIdle {
            assertEquals(3, seeks.size)
            assertEquals(100f, seeks[1], 1f)
            assertEquals(160f, seeks[2], 2f)
            assertEquals(0.5f, progress.getValue(100), 0.01f)
        }
    }
}
