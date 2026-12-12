package com.moviepilot.widget

import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Looper
import com.moviepilot.pluginhost.runtime.AndroidPluginNativeCapabilities
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.Shadows.shadowOf

/** 通过真实 device.share 请求处理验证 Android chooser 的实际结果语义。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class AndroidPluginShareOutcomeTest {
    private val responses = mutableListOf<ShareResponse>()
    private lateinit var executor: QueuedExecutor
    private lateinit var bridge: AndroidPluginNativeCapabilities
    private var chooserIntent: Intent? = null
    private var chooserLaunchCount = 0

    /** 用应用上下文和受控 executor 建立真实 native capabilities handler。 */
    @Before
    fun setUp() {
        executor = QueuedExecutor()
        bridge = AndroidPluginNativeCapabilities(
            appContext = RuntimeEnvironment.getApplication(),
            okHttp = OkHttpClient(),
            executor = executor,
            sessionProvider = { null },
            sendResponse = { requestId, ok, data, errorCode, errorStatus, errorMessage ->
                responses += ShareResponse(requestId, ok, data, errorCode, errorStatus, errorMessage)
            },
            sendDeviceEvent = { _, _ -> },
            startShareActivity = {
                chooserIntent = it
                chooserLaunchCount++
            },
        )
    }

    /** 结束 handler 广播监听并清理测试队列。 */
    @After
    fun tearDown() {
        bridge.cleanup()
        shadowOf(Looper.getMainLooper()).idle()
        executor.shutdownNow()
    }

    /** 用共享黄金序列驱动真实 device.share handler，只观察 chooser 打开结果。 */
    @Test
    fun chooserLaunchReturnsOpenedWithoutClaimingCompletion() {
        val sequence = shareOpenSequence()
        val action = sequence["actions"]!!.jsonArray.single().jsonObject
        val request = action["request"]!!.jsonObject
        val expectedDriverState = action["driverOutcome"]!!.jsonObject["state"]!!.jsonPrimitive.content
        val expectedEnvelope = sequence["expected"]!!.jsonObject
        val expectedResult = expectedEnvelope.getValue("results").jsonArray.single().jsonObject
            .getValue("result").jsonObject
        val requestId = "share-opened"

        assertEquals("opened", expectedDriverState)
        assertTrue(
            bridge.handle(
                request["method"]!!.jsonPrimitive.content,
                requestId,
                request["params"]!!.jsonObject,
            ),
        )

        executor.runNext()
        shadowOf(Looper.getMainLooper()).idle()

        assertEquals(Intent.ACTION_CHOOSER, chooserIntent?.action)
        assertEquals(1, chooserLaunchCount)
        val response = responses.single()
        assertEquals(requestId, response.requestId)
        assertTrue(response.ok)
        assertEquals(expectedResult["outcome"]?.jsonPrimitive?.content, response.data?.get("outcome")?.jsonPrimitive?.content)
        assertEquals(expectedResult["completed"]?.jsonPrimitive?.booleanOrNull, response.data?.get("completed")?.jsonPrimitive?.booleanOrNull)
        assertEquals(expectedResult["cancelled"]?.jsonPrimitive?.booleanOrNull, response.data?.get("cancelled")?.jsonPrimitive?.booleanOrNull)
        assertTrue(expectedEnvelope.getValue("effects").jsonArray.any { it.jsonPrimitive.content == "shareOpened" })
        assertEquals(200, response.errorStatus)
    }

    /** 系统无法接收 chooser 时必须返回错误，不能把失败 launch 映射成 opened。 */
    @Test
    fun chooserLaunchFailureReturnsShareErrorWithoutOutcome() {
        val failedBridge = AndroidPluginNativeCapabilities(
            appContext = RuntimeEnvironment.getApplication(),
            okHttp = OkHttpClient(),
            executor = executor,
            sessionProvider = { null },
            sendResponse = { requestId, ok, data, errorCode, errorStatus, errorMessage ->
                responses += ShareResponse(requestId, ok, data, errorCode, errorStatus, errorMessage)
            },
            sendDeviceEvent = { _, _ -> },
            startShareActivity = { throw ActivityNotFoundException("no share target") },
        )

        assertTrue(failedBridge.handle("device.share", "share-failed", buildJsonObject { put("text", "合成分享") }))

        executor.runNext()
        shadowOf(Looper.getMainLooper()).idle()

        val response = responses.single()
        assertEquals("share-failed", response.requestId)
        assertFalse(response.ok)
        assertEquals("SHARE_FAILED", response.errorCode)
        assertEquals(500, response.errorStatus)
        assertEquals("no share target", response.errorMessage)
        assertEquals(1, responses.size)
        failedBridge.cleanup()
        shadowOf(Looper.getMainLooper()).idle()
    }

    /** 从三端同步资源读取 Android chooser 的 opened 观察序列。 */
    private fun shareOpenSequence() = Json.parseToJsonElement(
        checkNotNull(javaClass.getResourceAsStream("/contracts/device.json")).bufferedReader().use { it.readText() },
    ).jsonObject.getValue("sequences").jsonArray.single {
        it.jsonObject["id"]?.jsonPrimitive?.content == "device-share-open-observation"
    }.jsonObject

    /** 保存 native handler 的一次正式响应。 */
    private data class ShareResponse(
        val requestId: String,
        val ok: Boolean,
        val data: JsonObject?,
        val errorCode: String?,
        val errorStatus: Int,
        val errorMessage: String?,
    )

    /** 控制正式 executor 中 chooser 任务的运行时点，测试不绕过生产 handle。 */
    private class QueuedExecutor : AbstractExecutorService() {
        private val tasks = ArrayDeque<Runnable>()
        private var closed = false

        /** 保存 handler 提交的真实任务，直到测试显式执行。 */
        override fun execute(command: Runnable) {
            check(!closed)
            tasks.addLast(command)
        }

        /** 执行一项生产 handler 任务。 */
        fun runNext() {
            tasks.removeFirst().run()
        }

        /** 停止接受后续任务。 */
        override fun shutdown() {
            closed = true
        }

        /** 终止并清空尚未执行的测试任务。 */
        override fun shutdownNow(): MutableList<Runnable> = tasks.toMutableList().also {
            tasks.clear()
            closed = true
        }

        /** 返回当前是否已停止。 */
        override fun isShutdown(): Boolean = closed

        /** 当队列已清空且 executor 已停止时表示终止。 */
        override fun isTerminated(): Boolean = closed && tasks.isEmpty()

        /** 同步测试没有后台线程需要等待。 */
        override fun awaitTermination(timeout: Long, unit: TimeUnit): Boolean = isTerminated
    }
}
