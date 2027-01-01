package com.moviepilot.widget

import android.app.Application
import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.os.Looper
import com.moviepilot.pluginhost.VuePluginSessionPayload
import com.moviepilot.pluginhost.runtime.AndroidPluginNativeCapabilities
import com.moviepilot.rustbridge.NativeWidgetSessionStore
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.UserIdentity
import com.moviepilot.rustcore.PermissionsFfi
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** 通过真实原生能力 handle 入口验证插件桌面桥在排队和最终响应阶段的会话边界。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [29, 35], manifest = Config.NONE)
class PluginWidgetBridgeSessionTest {
    private lateinit var context: Application
    private lateinit var executor: QueuedExecutor
    private lateinit var bridge: AndroidPluginNativeCapabilities
    private val responses = mutableListOf<BridgeResponse>()
    private var onCatalogRead: (() -> Unit)? = null

    /** 正式文件读闸与真实 Android 偏好不替换，仅使用可控排队和目录同步复现竞争。 */
    @Before fun setUp() {
        context = RuntimeEnvironment.getApplication()
        NativeWidgetSessionStore.useJvmJournalForTesting(context, context.filesDir)
        val auth = SessionState.Authenticated("https://synthetic.invalid", "synthetic-session", UserIdentity(id = 7, name = "Synthetic"),
            PermissionsFfi(true, true, true, true, true, true, true, emptyMap()))
        assertTrue(NativeWidgetSessionStore.activateSession(context, auth))
        executor = QueuedExecutor()
        val observingContext = object : ContextWrapper(context) {
            /** 仍以同一应用上下文定位耐久会话读闸。 */
            override fun getApplicationContext(): Context = context
            /** 在真实目录读取之间插入注销，复现最终提交检查之前的真实会话变化。 */
            override fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
                val preferences = context.getSharedPreferences(name, mode)
                if (name != PluginDesktopWidgetStore.PREF_NAME) return preferences
                return object : SharedPreferences by preferences {
                    /** 先读取旧目录，再执行一次会话撤销；不修改桥接业务或最终提交结果。 */
                    override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? {
                        val values = preferences.getStringSet(key, defValues)
                        if (key == "rt_catalog") onCatalogRead?.also { onCatalogRead = null }?.invoke()
                        return values
                    }
                }
            }
        }
        bridge = AndroidPluginNativeCapabilities(observingContext, OkHttpClient(), executor,
            sessionProvider = { VuePluginSessionPayload(auth.serverUrl, auth.token, userId = 7, userName = "Synthetic") },
            sendResponse = { requestId, ok, data, errorCode, errorStatus, _ ->
                responses += BridgeResponse(requestId, ok, data, errorCode, errorStatus)
            }, sendDeviceEvent = { _, _ -> })
        bridge.activePluginId = "SyntheticPlugin"
    }

    /** 释放正式桥注册的接收器，并清空本测试排队任务。 */
    @After fun tearDown() {
        bridge.cleanup()
        shadowOf(Looper.getMainLooper()).idle()
        executor.shutdownNow()
    }

    /** 空白 widgetKey 经正式 update 规范化为 default，可由桌面和 list 一致读取。 */
    @Test fun blankWidgetKeyNormalizesToDefaultAcrossRealUpdateAndList() {
        publishDefaultWidget()
        val update = responses.single()
        assertTrue(update.ok)
        assertEquals("default", update.data?.get("widgetKey")?.jsonPrimitive?.content)
        assertNotNull(PluginDesktopWidgetStore.loadRuntimeSnapshotJson(context, "SyntheticPlugin", ""))
        responses.clear()

        assertTrue(bridge.handle("widget.list", "list-current", buildJsonObject {}))
        executor.runNext()

        val response = responses.single()
        assertTrue(response.ok)
        val listed = requireNotNull(response.data)["widgets"]!!.jsonArray
        assertEquals(1, listed.size)
        assertEquals("default", listed.single().jsonObject["widgetKey"]?.jsonPrimitive?.content)
    }

    /** 已入队的 list 在执行前注销必须只回复一次会话失效，不能返回上一账号目录。 */
    @Test fun listQueuedBeforeLogoutRepliesSessionExpired() {
        publishDefaultWidget()
        responses.clear()
        assertTrue(bridge.handle("widget.list", "list-queued", buildJsonObject {}))
        assertTrue(NativeWidgetSessionStore.deactivateSession(context))

        executor.runNext()

        assertExpiredResponse("list-queued")
    }

    /** 读取目录后、最终提交前注销也必须回复 SESSION_EXPIRED，避免桥请求一直等待。 */
    @Test fun logoutDuringListReadingRepliesSessionExpiredAtFinalCommit() {
        publishDefaultWidget()
        responses.clear()
        onCatalogRead = { assertTrue(NativeWidgetSessionStore.deactivateSession(context)) }
        assertTrue(bridge.handle("widget.list", "list-racing", buildJsonObject {}))

        executor.runNext()

        assertExpiredResponse("list-racing")
    }

    /** 通过正式 update 入队并写入受会话保护的合成快照，不直接种植测试用私有数据。 */
    private fun publishDefaultWidget() {
        assertTrue(bridge.handle("widget.update", "update-default", buildJsonObject {
            put("widgetKey", "  ")
            put("title", "Synthetic widget")
            put("kind", "metrics")
        }))
        executor.runNext()
        assertTrue(responses.single().ok)
    }

    /** 每个失效请求必须且只能收到一次不含数据的标准认证错误响应。 */
    private fun assertExpiredResponse(requestId: String) {
        val response = responses.single()
        assertEquals(requestId, response.requestId)
        assertFalse(response.ok)
        assertNull(response.data)
        assertEquals("SESSION_EXPIRED", response.errorCode)
        assertEquals(401, response.errorStatus)
    }

    /** 记录真实桥回调所需的非敏感状态，不保留账号、令牌或响应消息。 */
    private data class BridgeResponse(val requestId: String, val ok: Boolean, val data: JsonObject?, val errorCode: String?, val errorStatus: Int)

    /** 控制正式 executor.execute 的执行时点，复现会话切换但不替代任务实现。 */
    private class QueuedExecutor : AbstractExecutorService() {
        private val tasks = ArrayDeque<Runnable>()
        private var closed = false
        /** 队列保留正式桥提交的原任务，测试决定何时推进。 */
        override fun execute(command: Runnable) { check(!closed); tasks.addLast(command) }
        /** 执行一个真实桥任务，空队列视为测试错误。 */
        fun runNext() { tasks.removeFirst().run() }
        /** 停止接受后续任务。 */
        override fun shutdown() { closed = true }
        /** 结束测试并返回尚未执行的任务，避免跨案例泄漏。 */
        override fun shutdownNow(): MutableList<Runnable> = tasks.toMutableList().also { tasks.clear(); closed = true }
        /** 返回停止接受任务的状态。 */
        override fun isShutdown(): Boolean = closed
        /** 仅当队列清空且已关闭时才报告终止。 */
        override fun isTerminated(): Boolean = closed && tasks.isEmpty()
        /** 同步测试没有工作线程可等待，直接返回真实终止状态。 */
        override fun awaitTermination(timeout: Long, unit: TimeUnit): Boolean = isTerminated
    }
}
