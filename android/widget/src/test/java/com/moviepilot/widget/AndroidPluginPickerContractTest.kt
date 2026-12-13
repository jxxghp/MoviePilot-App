package com.moviepilot.widget

import android.Manifest
import android.content.Context
import android.net.Uri
import android.os.Looper
import android.util.Base64
import com.moviepilot.pluginhost.runtime.*
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import org.junit.Before
import android.webkit.MimeTypeMap
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** 通过正式 handler、同一系统驱动选项和生产读取器消费独立黄金，覆盖失败与迟到结果。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class AndroidPluginPickerContractTest {
    private val bridges = mutableListOf<AndroidPluginNativeCapabilities>()

    /** Robolectric 的 MIME 表默认为空，补入系统内置常见格式以执行真实映射分支。 */
    @Before fun installSystemMimeTypes() {
        val mime = shadowOf(MimeTypeMap.getSingleton())
        mapOf("pdf" to "application/pdf", "png" to "image/png", "jpg" to "image/jpeg", "mp4" to "video/mp4", "mov" to "video/quicktime").forEach { (extension, type) -> mime.addExtensionMimeTypeMapping(extension, type) }
    }

    /** 测试后释放正式广播和媒体资源，不保留真实宿主。 */
    @After fun cleanup() { bridges.forEach { it.cleanup() }; idle() }

    /** 统一黄金预期由共享文件读取，不能由实现输出生成答案。 */
    @Test fun sharedPickerSequencesExerciseProductionHandlerAndReader() {
        val fixture = Json.parseToJsonElement(javaClass.classLoader!!.getResourceAsStream("contracts/device.json")!!.bufferedReader().use { it.readText() }).jsonObject
        val ids = listOf("cancelled", "metadata-large", "count-prefix", "exact-mime", "extension", "zero-byte", "oversize", "short-read", "partial-read", "startup-failure").map { "device-picker-$it-android" } + "device-picker-failure-not-cancel"
        for (id in ids) {
            val sequence = fixture["sequences"]!!.jsonArray.single { it.jsonObject["id"]!!.jsonPrimitive.content == id }.jsonObject
            val action = sequence["actions"]!!.jsonArray.single().jsonObject
            val request = action["request"]!!.jsonObject
            val driver = action["driverOutcome"]!!.jsonObject
            val files = driver["files"]?.jsonArray.orEmpty().map { it.jsonObject }
            val access = FakeAccess()
            files.forEachIndexed { index, file ->
                val uri = uri(index)
                access.metadata[uri] = AndroidPluginPickedFileMetadata(file["name"]!!.jsonPrimitive.content, file["mimeType"]!!.jsonPrimitive.content, file["sizeBytes"]!!.jsonPrimitive.long)
                access.bytes[uri] = Base64.decode(file["base64"]?.jsonPrimitive?.content.orEmpty(), Base64.DEFAULT)
            }
            driver["readFailureIndex"]?.jsonPrimitive?.intOrNull?.let { access.failIndex = it }
            val harness = harness(access)
            harness.bridge.handle(request["method"]!!.jsonPrimitive.content, id, request["params"]!!.jsonObject)
            idle()
            assertEquals(id, 1, harness.host.opened)
            when (driver["state"]!!.jsonPrimitive.content) {
                "cancelled" -> harness.host.callback!!(AndroidPluginPickerOutcome.Cancelled)
                "failed" -> harness.host.callback!!(AndroidPluginPickerOutcome.Failed(driver["errorCode"]!!.jsonPrimitive.content, 500, "系统驱动失败"))
                else -> harness.host.callback!!(AndroidPluginPickerOutcome.Selected(files.indices.map { uri(it) }))
            }
            idle(); harness.executor.runAll(); idle()
            val expected = sequence["expected"]!!.jsonObject
            val errors = expected["errors"]!!.jsonArray
            val response = harness.responses.single()
            if (errors.isNotEmpty()) {
                assertFalse(id, response.ok)
                assertEquals(id, errors.single().jsonObject["code"]!!.jsonPrimitive.content, response.code)
            } else {
                assertTrue(id, response.ok)
                assertEquals(id, expected["results"]!!.jsonArray.single().jsonObject["result"], response.data)
            }
            assertEquals(id, access.opens, access.closes)
            if (id.contains("metadata-large")) assertEquals(0, access.opens)
            if (id.contains("count-prefix")) assertEquals(listOf(uri(0), uri(1)), access.lookups)
        }
    }

    /** 非法类型、未知参数、非整数和越界均在真实驱动启动前被拒绝。 */
    @Test fun invalidOptionsNeverOpenSystemUi() {
        val media = listOf("""{"source":"other"}""", """{"mediaType":"audio"}""", """{"multiple":1}""", """{"includeBase64":"false"}""", """{"maxCount":true}""", """{"maxCount":1.5}""", """{"maxCount":0}""", """{"maxCount":21}""", """{"maxCount":"2"}""", """{"unknown":1}""", """{"requestId":"other"}""")
        val file = listOf("""{"accept":"image/png"}""", """{"accept":[1]}""", """{"accept":["image/*+xml"]}""", """{"accept":["text/plain;charset=utf-8"]}""", """{"accept":[""]}""", """{"maxCount":2}""")
        for ((method, cases) in listOf("device.pickMedia" to media, "device.pickFile" to file)) for (input in cases) {
            val h = harness()
            h.bridge.handle(method, "request", Json.parseToJsonElement(input).jsonObject); idle()
            assertEquals(input, "INVALID_REQUEST", h.responses.single().code)
            assertEquals(input, 0, h.host.opened)
        }
    }

    /** source 与类型保留到真实驱动，any 的媒体库 MIME 不放宽到所有文件。 */
    @Test fun sourceModesCountAndAcceptArePreserved() {
        val app = RuntimeEnvironment.getApplication() as Context
        shadowOf(app.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(app as android.app.Application).grantPermissions(Manifest.permission.CAMERA)
        for (source in listOf("camera", "library")) for (type in listOf("image", "video", "any")) {
            val h = harness()
            h.bridge.handle("device.pickMedia", "mode", json("""{"source":"$source","mediaType":"$type","multiple":true,"maxCount":2}""")); idle()
            assertEquals(source, h.host.options!!.source); assertEquals(type, h.host.options!!.mediaType)
            assertEquals(if (source == "camera") 1 else 2, h.host.options!!.limit(listOf(uri(0), uri(1), uri(2))).size)
            if (type == "any") assertEquals(listOf("image/*", "video/*"), h.host.options!!.intentMimeTypes())
            // 每种模式是独立系统交互；释放上一用例，不能借多份假宿主绕过进程级相机租约。
            h.bridge.cleanup(); idle()
        }
        for (value in listOf("1.0", "1e0", "2.0", "20.0")) assertEquals(value.toDouble().toInt(), AndroidPluginPickerOptions.parse(json("{\"maxCount\":$value}"), "r", true).maxCount)
        val options = AndroidPluginPickerOptions.parse(json("""{"accept":[" .PDF ","IMAGE/PNG"],"multiple":true}"""), "r", false)
        assertEquals(listOf(".pdf", "image/png"), options.accept)
        assertEquals(listOf("application/pdf", "image/png"), options.intentMimeTypes())
        assertEquals(25, options.limit((0..24).map { uri(it) }).size)
    }

    /** 摄像头缺失与权限拒绝分别返回可观察结果，不打开系统 UI。 */
    @Test fun cameraUnavailableAndPermissionDeniedRemainDistinct() {
        val app = RuntimeEnvironment.getApplication() as android.app.Application
        shadowOf(app.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, false)
        val unavailable = harness()
        unavailable.bridge.handle("device.pickMedia", "no-camera", json("""{"source":"camera"}""")); idle()
        assertEquals("UNSUPPORTED", unavailable.responses.single().code)
        shadowOf(app.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(app).denyPermissions(Manifest.permission.CAMERA)
        val denied = harness()
        denied.bridge.handle("device.pickMedia", "denied", json("""{"source":"camera"}""")); idle()
        assertEquals("PERMISSION_DENIED", denied.responses.single().code)
        assertEquals(0, denied.host.opened)
    }

    /** cleanup 不能关闭系统权限窗口；旧权限回执前持锁，回执后不得打开被撤销的拍摄 UI。 */
    @Test fun cameraPermissionCleanupKeepsLeaseUntilActualResultAndNeverLaunchesLatePicker() {
        val app = RuntimeEnvironment.getApplication() as android.app.Application
        shadowOf(app.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY, true)
        shadowOf(app).denyPermissions(Manifest.permission.CAMERA)
        val h = harness()
        h.host.deferPermission = true
        h.bridge.handle("device.pickMedia", "await-camera", json("""{"source":"camera"}""")); idle()
        val permission = h.host.permissionCallback!!
        h.bridge.cleanup(); idle()
        assertEquals("HOST_DISPOSED", h.responses.single().code)
        h.bridge.activityHost = h.host
        h.bridge.handle("device.scanCode", "permission-busy", json("{}")); idle()
        assertEquals("SCAN_BUSY", h.responses.last().code)
        permission(true); idle()
        assertEquals(0, h.host.opened)
        h.bridge.handle("device.pickFile", "after-permission", json("{}")); idle()
        assertEquals(1, h.host.opened)
        permission(false); idle()
        assertFalse(AndroidPluginInteractionLease.reserve(Any()))
        h.host.callback!!(AndroidPluginPickerOutcome.Cancelled); idle()
        assertEquals("after-permission", h.responses.last().id)
        assertEquals(3, h.responses.size)
        assertTrue(h.responses.last().ok)
    }

    /** 先前请求的重复、撤销和后台迟到结果都不能结算下一请求。 */
    @Test fun busyCleanupDuplicateAndLateReadCannotCrossRequestOwnership() {
        val access = FakeAccess().apply { metadata[uri(0)] = AndroidPluginPickedFileMetadata("a.pdf", "application/pdf", 3); bytes[uri(0)] = "abc".toByteArray() }
        val h = harness(access)
        h.bridge.handle("device.pickFile", "a", json("{}")); idle()
        val old = h.host.callback!!
        h.bridge.handle("device.pickMedia", "busy", json("{}")); idle()
        assertEquals("PICKER_BUSY", h.responses.single().code)
        var releases = 0
        val outcome = AndroidPluginPickerOutcome.Selected(listOf(uri(0))) { releases++ }
        old(outcome); old(outcome); idle()
        assertEquals(1, h.executor.size)
        h.bridge.cleanup(); idle()
        assertEquals("HOST_DISPOSED", h.responses.last().code)
        h.bridge.activityHost = h.host
        h.bridge.handle("device.pickFile", "b", json("{}")); idle()
        old(AndroidPluginPickerOutcome.Cancelled); idle()
        h.executor.runAll(); idle()
        assertEquals(2, h.responses.size)
        assertEquals(1, releases)
        h.host.callback!!(AndroidPluginPickerOutcome.Cancelled); idle()
        assertEquals("b", h.responses.last().id)
        assertTrue(h.responses.last().ok)
    }

    /** 元数据大小未知时不捏造零；读取异常和短读总会关闭流。 */
    @Test fun readerChecksMetadataShortReadsAndUnknownSizeWithBoundedStream() {
        val access = FakeAccess().apply { metadata[uri(0)] = AndroidPluginPickedFileMetadata("a.pdf", "application/pdf", null); bytes[uri(0)] = "abc".toByteArray() }
        val reader = AndroidPluginPickedFileReader(access)
        try { reader.read(listOf(uri(0)), AndroidPluginPickerOptions(includeBase64 = false)) { true }; fail() } catch (error: AndroidPluginPickerException) { assertEquals("READ_FAILED", error.code) }
        assertEquals(0, access.opens)
        assertEquals(3, reader.read(listOf(uri(0)), AndroidPluginPickerOptions()) { true }.single().jsonObject["sizeBytes"]!!.jsonPrimitive.int)
        assertEquals(1, access.closes)
        access.metadata[uri(0)] = AndroidPluginPickedFileMetadata("a.png", "image/jpeg", 3)
        try { reader.read(listOf(uri(0)), AndroidPluginPickerOptions()) { true }; fail() } catch (error: AndroidPluginPickerException) { assertEquals("TYPE_MISMATCH", error.code) }
    }

    /** 未知长度也只能读取上限加一个探测字节，失败与异常均关闭资源。 */
    @Test fun boundedReaderStopsUnknownSizeAndClosesOnReadFailure() {
        var read = 0
        var closes = 0
        val access = object : AndroidPluginPickedFileAccess {
            /** 模拟元数据无法获得总长度的合法提供者。 */
            override fun metadata(uri: Uri) = AndroidPluginPickedFileMetadata("unknown.bin", "application/octet-stream", null)
            /** 不分配大夹具，持续供给数据以观察生产读取的实际停止点。 */
            override fun open(uri: Uri): InputStream = object : InputStream() {
                /** 生产读取始终走分段 API，单字节入口仅用于完整实现流。 */
                override fun read(): Int { read++; return 0 }
                /** 跟踪每次被消费的字节总数。 */
                override fun read(buffer: ByteArray, offset: Int, length: Int): Int { read += length; return length }
                /** 超限拒绝也必须关闭流。 */
                override fun close() { closes++ }
            }
        }
        try { AndroidPluginPickedFileReader(access).read(listOf(uri(0)), AndroidPluginPickerOptions()) { true }; fail() }
        catch (error: AndroidPluginPickerException) { assertEquals("FILE_TOO_LARGE", error.code) }
        assertEquals(AndroidPluginNativeCapabilities.MAX_BASE64_BYTES + 1, read)
        assertEquals(1, closes)
    }

    /** HTML 上传与 SDK 共用归属，池清理使 HTML 回 null 并隔离后来的回调。 */
    @Test fun htmlChooserIsRevokedByCleanupAndCannotOverwriteSdkPicker() {
        val h = harness()
        val html = mutableListOf<List<Uri>?>()
        h.bridge.openHtmlFileChooser(listOf(".pdf"), true, html::add)
        val old = h.host.callback!!
        h.bridge.handle("device.pickFile", "busy-html", json("{}")); idle()
        assertEquals("PICKER_BUSY", h.responses.single().code)
        h.bridge.cleanup(); idle()
        assertEquals(listOf<List<Uri>?>(null), html)
        h.bridge.activityHost = h.host
        h.bridge.handle("device.pickFile", "new-sdk", json("{}")); idle()
        old(AndroidPluginPickerOutcome.Selected(listOf(uri(0)))); idle()
        assertEquals(1, html.size)
        assertEquals(1, h.responses.size)
        h.host.callback!!(AndroidPluginPickerOutcome.Cancelled); idle()
        assertEquals("new-sdk", h.responses.last().id)
    }

    /** 可发现的能力明确单次拍摄与 UI 过滤限制，保留旧能力数组。 */
    @Test fun capabilitiesExposePickerLimits() {
        val h = harness()
        h.bridge.handle("device.capabilities", "caps", json("{}"))
        val data = h.responses.single().data!!
        for (method in listOf("device.pickMedia", "device.pickFile")) {
            assertTrue(data["capabilities"]!!.jsonArray.any { it.jsonPrimitive.content == method })
            val report = data["features"]!!.jsonObject[method]!!.jsonObject
            assertEquals("direct", report["resultObservation"]!!.jsonPrimitive.content)
            assertTrue(report["limitations"]!!.jsonArray.isNotEmpty())
        }
    }

    /** 构造正式能力服务，仅替换系统交互和文件提供者故障边界。 */
    private fun harness(access: FakeAccess = FakeAccess()): Harness {
        val responses = mutableListOf<Response>()
        val executor = QueueExecutor()
        val host = Host()
        val bridge = AndroidPluginNativeCapabilities(RuntimeEnvironment.getApplication(), OkHttpClient(), executor, { null },
            { id, ok, data, code, _, _ -> responses += Response(id, ok, data, code) }, { _, _ -> }, pickedFileAccess = access)
        bridges += bridge; bridge.activityHost = host
        return Harness(bridge, host, access, executor, responses)
    }
    /** 读取严格 JSON 测试输入。 */
    private fun json(text: String) = Json.parseToJsonElement(text).jsonObject
    /** 生成顺序固定的提供者资源地址。 */
    private fun uri(index: Int) = Uri.parse("content://picker/$index")
    /** 推进正式主线程的权限和完成回调。 */
    private fun idle() = shadowOf(Looper.getMainLooper()).idle()
    /** 每次真实响应只保留必要字段以检查一次结算。 */
    private data class Response(val id: String, val ok: Boolean, val data: JsonObject?, val code: String?)
    /** 一组互不共享业务状态的真实处理环境。 */
    private data class Harness(val bridge: AndroidPluginNativeCapabilities, val host: Host, val access: FakeAccess, val executor: QueueExecutor, val responses: MutableList<Response>)
    /** 提供者故障可控，但所有过滤与字节策略均由生产读取器执行。 */
    private class FakeAccess : AndroidPluginPickedFileAccess {
        val metadata = mutableMapOf<Uri, AndroidPluginPickedFileMetadata>()
        val bytes = mutableMapOf<Uri, ByteArray>()
        val lookups = mutableListOf<Uri>()
        var failIndex: Int? = null
        var opens = 0; var closes = 0
        /** 查询时记录顺序，证明超出数量的资源完全不访问。 */
        override fun metadata(uri: Uri): AndroidPluginPickedFileMetadata { lookups += uri; return metadata.getValue(uri) }
        /** 模拟一个有 finally 关闭证据的流，包括读取故障。 */
        override fun open(uri: Uri): InputStream {
            opens++
            return object : ByteArrayInputStream(bytes.getValue(uri)) {
                /** 在生产读取循环中制造短分段与中途异常。 */
                override fun read(b: ByteArray, off: Int, len: Int): Int {
                    if (uri.lastPathSegment!!.toInt() == failIndex) throw java.io.IOException("模拟读取失败")
                    return super.read(b, off, minOf(len, 2))
                }
                /** 每个打开的流必须准确关闭一次。 */
                override fun close() { closes++; super.close() }
            }
        }
    }
    /** 系统宿主只产生独立 driver outcome，不替生产端计算结果。 */
    private class Host : AndroidPluginActivityHost {
        var callback: ((AndroidPluginPickerOutcome) -> Unit)? = null
        var options: AndroidPluginPickerOptions? = null
        var opened = 0
        var deferPermission = false
        var permissionCallback: ((Boolean) -> Unit)? = null
        /** 独立模拟未获授权，不启动真实权限弹窗。 */
        override fun requestPermission(permission: String, onResult: (Boolean) -> Unit) {
            permissionCallback = onResult
            if (!deferPermission) onResult(false)
        }
        /** 保留正式媒体选项并等待测试注入系统结果。 */
        override fun pickMedia(owner: Any, options: AndroidPluginPickerOptions, onResult: (AndroidPluginPickerOutcome) -> Unit) { this.options = options; callback = onResult; opened++ }
        /** 与媒体共用可观察的驱动交互计数。 */
        override fun pickFile(owner: Any, options: AndroidPluginPickerOptions, onResult: (AndroidPluginPickerOutcome) -> Unit) { this.options = options; callback = onResult; opened++ }
        /** 撤销结果由真实 handler 归属校验负责。 */
        override fun cancelPicker(owner: Any) {}
        /** 本回归不触发屏幕常亮。 */
        override fun setKeepAwake(enabled: Boolean) {}
        /** 本回归不打开其他路由。 */
        override fun openDeepLink(deepLink: String) {}
        /** 本回归不启动系统认证。 */
        override fun authenticate(reason: String, onResult: (Boolean, String) -> Unit) {}
    }
    /** 手动释放后台读取队列，以确定性制造 cleanup 与重入顺序。 */
    private class QueueExecutor : AbstractExecutorService() {
        private val tasks = ArrayDeque<Runnable>()
        val size get() = tasks.size
        /** 保存真实后台任务以控制执行顺序。 */
        override fun execute(command: Runnable) { tasks += command }
        /** 执行当前排队的真实读取任务。 */
        fun runAll() { while (tasks.isNotEmpty()) tasks.removeFirst().run() }
        /** 测试队列不创建线程。 */
        override fun shutdown() {}
        /** 测试队列无运行中的线程。 */
        override fun shutdownNow(): MutableList<Runnable> = mutableListOf()
        /** 测试队列在回归期间始终可用。 */
        override fun isShutdown() = false
        /** 确定性队列不涉及线程终止。 */
        override fun isTerminated() = false
        /** 无需等待线程退出。 */
        override fun awaitTermination(timeout: Long, unit: TimeUnit) = true
    }
}
