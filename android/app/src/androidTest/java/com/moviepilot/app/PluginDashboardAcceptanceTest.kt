package com.moviepilot.app

import android.Manifest
import android.graphics.Bitmap
import android.os.Build
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.unit.dp
import androidx.test.espresso.Espresso.closeSoftKeyboard
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.Assert.assertTrue
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** 在独立模拟器上连接回环 API 夹具，覆盖完整 App 的登录、仪表盘和生产 Coil 图片加载入口。 */
class PluginDashboardAcceptanceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    /** 提前授予专用测试实例通知权限，避免登录后的系统弹窗遮挡 Compose 页面。 */
    @Before fun allowFixtureNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val instrumentation = InstrumentationRegistry.getInstrumentation()
            instrumentation.uiAutomation.grantRuntimePermission(
                instrumentation.targetContext.packageName,
                Manifest.permission.POST_NOTIFICATIONS,
            )
        }
    }

    /** 夹具固定为 plugin-images 模式，账号和图片均为合成数据；运行步骤见 API 集成测试文档。 */
    @Test fun loginAndRenderDashboardImages() {
        compose.waitUntil(20_000) { compose.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasSetTextAction()).performTextInput("http://127.0.0.1:5371/a/")
        closeSoftKeyboard()
        compose.onNodeWithText("连接").performClick()
        compose.waitUntil(20_000) { compose.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().size == 2 }
        compose.onAllNodes(hasSetTextAction())[0].performTextInput("native-a")
        compose.onAllNodes(hasSetTextAction())[1].performTextInput("fixture-a123")
        closeSoftKeyboard()
        compose.onNode(hasText("登录") and hasClickAction()).performClick()
        compose.waitUntil(30_000) { compose.onAllNodesWithText("我的").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("我的").performClick()
        val dashboardList = hasScrollToIndexAction() and hasAnyDescendant(hasText("native-a"))
        compose.waitUntil(20_000) { compose.onAllNodes(dashboardList).fetchSemanticsNodes().size == 1 }
        // 用户卡片滚出屏幕后不再参与懒列表语义树，按已确认的列表 ID 继续滚动。
        val dashboardId = compose.onNode(dashboardList).fetchSemanticsNode().id
        compose.onNode(SemanticsMatcher("当前用户仪表盘列表") { it.id == dashboardId })
            .performScrollToNode(hasContentDescription("阿里云"))
        val logo = compose.onNodeWithContentDescription("阿里云", useUnmergedTree = true)
        logo.assertIsDisplayed().assertWidthIsEqualTo(120.dp).assertHeightIsEqualTo(33.dp)
        compose.onNodeWithText("在新标签页打开插件详情").assertDoesNotExist()
        compose.waitUntil(20_000) { hasLogoPixels(logo.fetchSemanticsNode().boundsInWindow) }
        saveScreenshot("app-dashboard-logo")

        compose.onNode(SemanticsMatcher("当前用户仪表盘列表") { it.id == dashboardId })
            .performScrollToNode(hasContentDescription("轮播一"))
        val first = compose.onNodeWithContentDescription("轮播一", useUnmergedTree = true)
        first.assertIsDisplayed().assertHeightIsEqualTo(80.dp)
        first.performTouchInput { swipeLeft() }
        compose.onNodeWithContentDescription("轮播二", useUnmergedTree = true)
            .assertIsDisplayed().assertHeightIsEqualTo(80.dp)
        compose.onNodeWithText("2 / 2").performScrollTo().assertIsDisplayed()
        saveScreenshot("app-dashboard-carousel")
    }

    /** 保留失败时的实际窗口，避免用测试语义树猜测被键盘遮挡的控件。 */
    @After fun recordFinalWindow() {
        saveScreenshot("app-dashboard-final-window")
    }

    /** 从系统截图裁切实际图片区域，解码失败、透明占位和文字替代都不能通过。 */
    private fun hasLogoPixels(bounds: Rect): Boolean {
        val screenshot = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot() ?: return false
        var orange = 0
        var white = 0
        for (y in bounds.top.toInt().coerceAtLeast(0) until bounds.bottom.toInt().coerceAtMost(screenshot.height)) {
            for (x in bounds.left.toInt().coerceAtLeast(0) until bounds.right.toInt().coerceAtMost(screenshot.width)) {
                val pixel = screenshot.getPixel(x, y)
                val red = (pixel shr 16) and 255
                val green = (pixel shr 8) and 255
                val blue = pixel and 255
                if (red > 220 && green in 61..169 && blue < 60) orange++
                if (red > 220 && green > 220 && blue > 220) white++
            }
        }
        screenshot.recycle()
        return orange > 20 && white > 20
    }

    /** 导出真实 App 系统截图，供验收查看布局与轮播结果。 */
    private fun saveScreenshot(name: String) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val screenshot = instrumentation.uiAutomation.takeScreenshot()
        assertTrue("系统截图不可为空", screenshot != null)
        val output = File(instrumentation.targetContext.getExternalFilesDir(null), "$name.png")
        output.outputStream().use { screenshot.compress(Bitmap.CompressFormat.PNG, 100, it) }
        screenshot.recycle()
    }
}
