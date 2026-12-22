package com.moviepilot.widget

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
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

/** 通过真实 device.notify handler 核验进程队列语义、系统发布结果和稳定通知身份。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class AndroidPluginNotifyOutcomeTest {
    private val responses = mutableListOf<NotifyResponse>()
    private val events = mutableListOf<Pair<String, JsonObject>>()
    private val notifications = mutableListOf<PublishedNotification>()
    private lateinit var executor: QueuedExecutor
    private lateinit var bridge: AndroidPluginNativeCapabilities

    /** 用真实能力 handler 和可观察的系统发布边界初始化回归环境。 */
    @Before
    fun setUp() {
        executor = QueuedExecutor()
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        bridge = newBridge { tag, id, notification ->
            notifications += PublishedNotification(tag, id, notification)
        }
        bridge.activePluginId = "org.example.plugin"
    }

    /** 清除 handler 资源并丢弃延迟测试任务。 */
    @After
    fun tearDown() {
        bridge.cleanup()
        shadowOf(Looper.getMainLooper()).idle()
        executor.shutdownNow()
    }

    /** 插件调用前即可读到进程生命周期与精度限制，不必先提交通知才发现差异。 */
    @Test
    fun capabilitiesExposeNotificationSchedulingLimitsWithoutPublishing() {
        assertTrue(bridge.handle("device.capabilities", "capabilities", buildJsonObject {}))

        val data = responses.single().data!!
        assertTrue(data.getValue("capabilities").jsonArray.any { it.jsonPrimitive.content == "device.notify" })
        val feature = data.getValue("features").jsonObject.getValue("device.notify").jsonObject
        assertEquals("partial", feature.getValue("support").jsonPrimitive.content)
        assertEquals("scheduled", feature.getValue("resultObservation").jsonPrimitive.content)
        assertEquals("supported", feature.getValue("parameters").jsonObject.getValue("delaySec").jsonPrimitive.content)
        assertTrue(feature.getValue("limitations").jsonArray.any { it.jsonPrimitive.content == "PROCESS_LIFETIME" })
        assertTrue(notifications.isEmpty())
        assertTrue(events.isEmpty())
    }

    /** 有延迟时只承诺进程内排队，不谎报系统持久化能力。 */
    @Test
    fun delayedNotificationReportsProcessQueueAndPublishesWithPluginScopedTag() {
        val sequence = deviceSequence("device-notify-android-process-scheduled")
        val action = sequence.getValue("actions").jsonArray.single().jsonObject
        val request = action.getValue("request").jsonObject
        val params = request.getValue("params").jsonObject
        val expectedDriver = action.getValue("driverOutcome").jsonObject
        val expectedResult = sequence.getValue("expected").jsonObject
            .getValue("results").jsonArray.single().jsonObject.getValue("result").jsonObject

        assertEquals("scheduled", expectedDriver["state"]?.jsonPrimitive?.content)
        assertEquals("process", expectedDriver["mechanism"]?.jsonPrimitive?.content)
        assertFalse(expectedDriver["persistent"]?.jsonPrimitive?.booleanOrNull ?: true)
        assertTrue(bridge.handle(request.getValue("method").jsonPrimitive.content, "notify-1", params))

        val response = responses.single()
        assertTrue(response.ok)
        assertEquals(expectedResult["scheduled"]?.jsonPrimitive?.booleanOrNull, response.data?.get("scheduled")?.jsonPrimitive?.booleanOrNull)
        assertEquals(expectedResult["id"]?.jsonPrimitive?.content, response.data?.get("id")?.jsonPrimitive?.content)
        assertEquals(expectedResult["mechanism"]?.jsonPrimitive?.content, response.data?.get("mechanism")?.jsonPrimitive?.content)
        assertEquals(expectedResult["persistent"]?.jsonPrimitive?.booleanOrNull, response.data?.get("persistent")?.jsonPrimitive?.booleanOrNull)
        assertEquals("process", response.data?.get("mechanism")?.jsonPrimitive?.content)
        assertFalse(response.data?.get("persistent")?.jsonPrimitive?.booleanOrNull ?: true)
        assertTrue(notifications.isEmpty())

        shadowOf(Looper.getMainLooper()).idleFor(12, TimeUnit.SECONDS)

        assertEquals(1, notifications.size)
        assertEquals("mp.plugin.notify:18:org.example.plugin:14:fixture-notice", notifications.single().tag)
        assertEquals(0, notifications.single().id)
        assertEquals(params["title"]?.jsonPrimitive?.content, notifications.single().notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals(params["body"]?.jsonPrimitive?.content, notifications.single().notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString())
    }

    /** 不同插件通知 ID 即使 Java 字符串哈希碰撞也映射到不同系统 tag。 */
    @Test
    fun notificationTagAvoidsStringHashCollision() {
        assertEquals("Aa".hashCode(), "BB".hashCode())
        for ((index, id) in listOf("Aa", "BB").withIndex()) {
            assertTrue(
                bridge.handle(
                    "device.notify",
                    "notify-$index",
                    notificationParams(id = id),
                ),
            )
        }

        assertEquals(2, notifications.size)
        assertEquals(listOf("mp.plugin.notify:18:org.example.plugin:2:Aa", "mp.plugin.notify:18:org.example.plugin:2:BB"), notifications.map { it.tag })
        assertEquals(2, notifications.map { it.tag }.distinct().size)
    }

    /** 插件 ID 与通知 ID 自身包含分隔符时也不能串成另一个插件的通知身份。 */
    @Test
    fun notificationTagsAreIsolatedByActivePlugin() {
        bridge.activePluginId = "a:b"
        assertTrue(bridge.handle("device.notify", "notify-1", notificationParams(id = "c")))
        bridge.activePluginId = "a"
        assertTrue(bridge.handle("device.notify", "notify-2", notificationParams(id = "b:c")))

        assertEquals(listOf("mp.plugin.notify:3:a:b:1:c", "mp.plugin.notify:1:a:3:b:c"), notifications.map { it.tag })
        assertEquals(2, notifications.map { it.tag }.distinct().size)
    }

    /** 实际 SDK wire payload 包含 requestId 元数据，业务字段白名单不能将合法通知整体拒绝。 */
    @Test
    fun wirePayloadAcceptsTransportRequestIdWithoutWeakeningUnknownBusinessParameterCheck() {
        val wirePayload = Json.parseToJsonElement(
            """{"requestId":"wire-notify","title":"SDK通知","id":"wire-notice"}""",
        ).jsonObject

        assertTrue(bridge.handle("device.notify", "wire-notify", wirePayload))

        assertTrue(responses.single().ok)
        assertEquals("wire-notify", responses.single().requestId)
        assertEquals("wire-notice", responses.single().data?.get("id")?.jsonPrimitive?.content)
        assertEquals(1, notifications.size)
        assertEquals("SDK通知", notifications.single().notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
    }

    /** wire 请求身份不一致时必须拒绝，不能让一个信封的结果冒充另一个请求。 */
    @Test
    fun wirePayloadRejectsMismatchedTransportRequestId() {
        assertTrue(
            bridge.handle(
                "device.notify",
                "wire-notify",
                Json.parseToJsonElement("""{"requestId":"other","title":"通知"}""").jsonObject,
            ),
        )

        assertFalse(responses.single().ok)
        assertEquals("INVALID_NOTIFICATION", responses.single().errorCode)
        assertTrue(notifications.isEmpty())
    }

    /** 同插件相同 ID 的新通知替换旧延迟任务，不能稍后被旧标题覆盖。 */
    @Test
    fun immediateReplacementCancelsOlderDelayedNotification() {
        assertTrue(bridge.handle("device.notify", "notify-old", notificationParams(delaySec = 12.0)))
        assertTrue(bridge.handle("device.notify", "notify-new", notificationParams()))
        assertEquals(1, notifications.size)

        shadowOf(Looper.getMainLooper()).idleFor(12, TimeUnit.SECONDS)

        assertEquals(1, notifications.size)
        assertEquals(2, responses.size)
        assertTrue(responses.all { it.ok })
        assertTrue(events.isEmpty())
    }

    /** 旧 WebView 桥卸载后重建的新桥同 ID 延迟请求应替换进程里尚未触发的旧任务。 */
    @Test
    fun replacementAcrossBridgeInstancesCancelsOlderDelayedNotification() {
        assertTrue(bridge.handle("device.notify", "notify-old-instance", notificationParams(delaySec = 12.0)))
        bridge.cleanup()
        shadowOf(Looper.getMainLooper()).idle()
        val newBridge = newBridge { tag, id, notification ->
            notifications += PublishedNotification(tag, id, notification)
        }
        newBridge.activePluginId = "org.example.plugin"
        assertTrue(newBridge.handle("device.notify", "notify-new-instance", notificationParams(delaySec = 1.0)))

        shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS)
        assertEquals(1, notifications.size)
        shadowOf(Looper.getMainLooper()).idleFor(11, TimeUnit.SECONDS)

        assertEquals(1, notifications.size)
        assertEquals(2, responses.size)
        assertTrue(responses.all { it.ok })
        assertTrue(events.isEmpty())
        newBridge.cleanup()
    }

    /** 极短的正延迟仍进入 Handler 队列，不能因毫秒截断立即发送。 */
    @Test
    fun positiveFractionalDelayDoesNotPublishImmediately() {
        assertTrue(bridge.handle("device.notify", "notify-fractional", notificationParams(delaySec = 0.0001)))
        assertTrue(responses.single().ok)
        assertTrue(notifications.isEmpty())

        shadowOf(Looper.getMainLooper()).idle()
        assertTrue(notifications.isEmpty())
        shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.MILLISECONDS)
        assertEquals(1, notifications.size)
    }

    /** Android 运行时通知权限拒绝属于运行时错误，且不能入队或调用系统发布边界。 */
    @Test
    fun notificationPermissionDeniedReturnsErrorWithoutSideEffect() {
        shadowOf(RuntimeEnvironment.getApplication()).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)

        assertTrue(bridge.handle("device.notify", "notify-denied", notificationParams(delaySec = 12.0)))

        assertFalse(responses.single().ok)
        assertEquals("PERMISSION_DENIED", responses.single().errorCode)
        assertEquals(403, responses.single().errorStatus)
        shadowOf(Looper.getMainLooper()).idleFor(12, TimeUnit.SECONDS)
        assertTrue(notifications.isEmpty())
        assertTrue(events.isEmpty())
    }

    /** 用户关闭插件通知渠道时，即便运行时权限已授予也必须明确失败。 */
    @Test
    fun disabledNotificationChannelReturnsPermissionError() {
        val context = RuntimeEnvironment.getApplication()
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel("mp_plugin_local_channel", "插件本地通知", NotificationManager.IMPORTANCE_NONE),
        )

        assertTrue(bridge.handle("device.notify", "notify-channel-disabled", notificationParams()))

        assertFalse(responses.single().ok)
        assertEquals("PERMISSION_DENIED", responses.single().errorCode)
        assertTrue(notifications.isEmpty())
    }

    /** 不符合请求合同的字段类型、范围或未知字段必须拒绝，不能默认为零延迟发送。 */
    @Test
    fun invalidParametersAreRejectedWithoutNotificationSideEffect() {
        val invalidRequests = listOf(
            """{"title":23}""",
            """{"title":"通知","body":false}""",
            """{"title":"通知","id":""}""",
            """{"title":"通知","delaySec":"1"}""",
            """{"title":"通知","delaySec":-1}""",
            """{"title":"通知","delaySec":1e300}""",
            """{"title":"通知","delaySec":null}""",
            """{"title":"通知","unknown":true}""",
        )
        invalidRequests.forEachIndexed { index, request ->
            assertTrue(bridge.handle("device.notify", "notify-invalid-$index", Json.parseToJsonElement(request).jsonObject))
        }

        assertEquals(invalidRequests.size, responses.size)
        assertTrue(responses.all { !it.ok && it.errorStatus == 400 })
        assertTrue(notifications.isEmpty())
        shadowOf(Looper.getMainLooper()).idleFor(12, TimeUnit.SECONDS)
        assertTrue(notifications.isEmpty())
    }

    /** 共享合同要求的 title 缺失必须失败，不能让 body 代替必填标题。 */
    @Test
    fun missingTitleReturnsValidationErrorWithoutNotificationSideEffect() {
        assertTrue(bridge.handle("device.notify", "notify-no-title", buildJsonObject { put("body", "正文") }))

        assertEquals(1, responses.size)
        assertFalse(responses.single().ok)
        assertEquals("INVALID_NOTIFICATION", responses.single().errorCode)
        assertTrue(notifications.isEmpty())
    }

    /** 零延迟提交在原请求返回前失败时必须回传错误，不伪造 scheduled 成功。 */
    @Test
    fun immediateNotificationSubmissionFailureReturnsRequestError() {
        val failedBridge = newBridge { _, _, _ -> error("notification service unavailable") }

        assertTrue(failedBridge.handle("device.notify", "notify-failed", notificationParams()))

        val response = responses.single()
        assertFalse(response.ok)
        assertEquals("NOTIFY_FAILED", response.errorCode)
        assertEquals("notification service unavailable", response.errorMessage)
        assertTrue(events.isEmpty())
        failedBridge.cleanup()
    }

    /** 已确认排队后的投递异常通过独立设备事件返回，不能二次完成请求或被吞掉。 */
    @Test
    fun delayedNotificationSubmissionFailureEmitsErrorEvent() {
        val sequence = deviceSequence("device-notify-android-delayed-failure")
        val action = sequence.getValue("actions").jsonArray.single().jsonObject
        val request = action.getValue("request").jsonObject
        val params = request.getValue("params").jsonObject
        val expected = sequence.getValue("expected").jsonObject
        val expectedResult = expected.getValue("results").jsonArray.single().jsonObject.getValue("result").jsonObject
        val expectedEvent = expected.getValue("events").jsonArray.single().jsonObject
        val requestId = expectedEvent.getValue("data").jsonObject.getValue("requestId").jsonPrimitive.content
        val expectedMessage = expectedEvent.getValue("data").jsonObject.getValue("message").jsonPrimitive.content
        val failedBridge = newBridge { _, _, _ -> error(expectedMessage) }

        assertTrue(
            failedBridge.handle(
                request.getValue("method").jsonPrimitive.content,
                requestId,
                params,
            ),
        )
        assertTrue(responses.single().ok)
        assertEquals(expectedResult["scheduled"]?.jsonPrimitive?.booleanOrNull, responses.single().data?.get("scheduled")?.jsonPrimitive?.booleanOrNull)
        assertEquals(expectedResult["id"]?.jsonPrimitive?.content, responses.single().data?.get("id")?.jsonPrimitive?.content)
        assertEquals(expectedResult["mechanism"]?.jsonPrimitive?.content, responses.single().data?.get("mechanism")?.jsonPrimitive?.content)
        assertEquals(expectedResult["persistent"]?.jsonPrimitive?.booleanOrNull, responses.single().data?.get("persistent")?.jsonPrimitive?.booleanOrNull)

        shadowOf(Looper.getMainLooper()).idleFor(12, TimeUnit.SECONDS)

        assertEquals(1, responses.size)
        val event = events.single()
        assertEquals(expectedEvent["event"]?.jsonPrimitive?.content, event.first)
        assertEquals(expectedEvent.getValue("data").jsonObject, event.second)
        assertTrue(expected.getValue("effects").jsonArray.any { it.jsonPrimitive.content == "notificationDeliveryFailed" })
        failedBridge.cleanup()
    }

    /** 从共享黄金序列读取正式请求和独立预期。 */
    private fun deviceSequence(id: String) = deviceFixture().getValue("sequences").jsonArray.single {
        it.jsonObject["id"]?.jsonPrimitive?.content == id
    }.jsonObject

    /** 解析设备域共享合同资源供生产 handler 回归使用。 */
    private fun deviceFixture() = Json.parseToJsonElement(
        checkNotNull(javaClass.getResourceAsStream("/contracts/device.json")).bufferedReader().use { it.readText() },
    ).jsonObject

    /** 构造类型明确的通知请求，便于复用实际 handle 分发路径。 */
    private fun notificationParams(id: String = "user-notice", delaySec: Double? = null) = buildJsonObject {
        put("title", "合成通知")
        put("body", "通知回归")
        put("id", id)
        delaySec?.let { put("delaySec", it) }
    }

    /** 为每个用例注入发布边界，保留系统权限、参数解析和延迟队列逻辑。 */
    private fun newBridge(publish: (String, Int, Notification) -> Unit) = AndroidPluginNativeCapabilities(
        appContext = RuntimeEnvironment.getApplication(),
        okHttp = OkHttpClient(),
        executor = executor,
        sessionProvider = { null },
        sendResponse = { requestId, ok, data, errorCode, errorStatus, errorMessage ->
            responses += NotifyResponse(requestId, ok, data, errorCode, errorStatus, errorMessage)
        },
        sendDeviceEvent = { event, data -> events += event to data },
        publishPluginNotification = publish,
    )

    /** 保存 native handler 一次请求的实际响应。 */
    private data class NotifyResponse(
        val requestId: String,
        val ok: Boolean,
        val data: JsonObject?,
        val errorCode: String?,
        val errorStatus: Int,
        val errorMessage: String?,
    )

    /** 记录交给系统通知管理器的身份及通知对象。 */
    private data class PublishedNotification(val tag: String, val id: Int, val notification: Notification)

    /** 控制 handler 使用的任务 executor，便于测试时不启动后台线程。 */
    private class QueuedExecutor : AbstractExecutorService() {
        private var closed = false

        /** 测试不提交其它 executor 工作，防止误用时立即失败。 */
        override fun execute(command: Runnable) {
            check(!closed)
            command.run()
        }

        /** 停止接受后续任务。 */
        override fun shutdown() {
            closed = true
        }

        /** 终止 executor 并返回无待运行任务。 */
        override fun shutdownNow(): MutableList<Runnable> = mutableListOf<Runnable>().also { closed = true }

        /** 返回当前是否已停止。 */
        override fun isShutdown(): Boolean = closed

        /** 执行器关闭后即代表终止。 */
        override fun isTerminated(): Boolean = closed

        /** 同步测试不等待后台线程。 */
        override fun awaitTermination(timeout: Long, unit: TimeUnit): Boolean = isTerminated
    }
}
