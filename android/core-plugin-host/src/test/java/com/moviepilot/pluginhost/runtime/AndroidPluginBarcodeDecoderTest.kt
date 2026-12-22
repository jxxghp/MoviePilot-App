package com.moviepilot.pluginhost.runtime

import java.nio.ByteBuffer
import java.util.zip.GZIPInputStream
import org.junit.Assert.*
import org.junit.Test

/** 独立 BWIPP 固定图像进入正式 decoder，覆盖八种实际格式与相机帧布局。 */
class AndroidPluginBarcodeDecoderTest {
    /** 正式 close gate 拒绝初始 CLOSED，scoped unbind 与实际状态到达后只回执一次。 */
    @Test fun cameraCloseGateRequiresRealStateAndUnbindAcknowledgements() {
        var acknowledgements = 0
        val initial = AndroidPluginCameraCloseGate { acknowledgements++ }
        initial.onState(true); initial.requestClose(); initial.onUnbound(); initial.onFramesDrained()
        assertEquals(0, acknowledgements)
        initial.onState(false); initial.onState(true); initial.onState(true)
        assertEquals(1, acknowledgements)
        val open = AndroidPluginCameraCloseGate { acknowledgements++ }
        open.onState(false); open.requestClose(); open.onState(true)
        assertEquals(1, acknowledgements)
        open.onUnbound()
        assertEquals(1, acknowledgements)
        open.onFramesDrained(); open.onUnbound(); open.onState(true)
        assertEquals(2, acknowledgements)
        val neverBound = AndroidPluginCameraCloseGate { acknowledgements++ }
        neverBound.confirmNeverBound()
        assertEquals(2, acknowledgements)
        neverBound.onFramesDrained()
        assertEquals(3, acknowledgements)
    }

    /** 正式帧处理 finally 精确归还资源，异常与 cleanup 不能产生迟到成功。 */
    @Test fun productionFrameProcessorClosesErrorsAndDiscardsLateDecodedFrames() {
        val frame = AndroidPluginLumaFrame(ByteBuffer.allocate(4), 2, 2, 2, 1)
        val outcomes = mutableListOf<AndroidPluginScanOutcome>()
        var closes = 0
        val failure = AndroidPluginScanFrameProcessor { throw IllegalStateException("合成解码异常") }
        failure.process({ frame }, { closes++ }, outcomes::add)
        assertEquals("SCAN_FAILED", (outcomes.single() as AndroidPluginScanOutcome.Failed).code)
        lateinit var delayed: AndroidPluginScanFrameProcessor
        delayed = AndroidPluginScanFrameProcessor { delayed.stop(); AndroidPluginScanOutcome.Decoded("old", "QR_CODE") }
        delayed.process({ frame }, { closes++ }, outcomes::add)
        delayed.process({ throw AssertionError("停止后不能读取新帧") }, { closes++ }, outcomes::add)
        assertEquals(1, outcomes.size)
        assertEquals(3, closes)
    }

    /** 八种固定图像在四种朝向、padding、非零起点和 crop 下保留原始文本。 */
    @Test fun fixedIndependentImagesDecodeAcrossRotationStrideAndCrop() {
        val expected = javaClass.classLoader!!.getResourceAsStream("scanner/expected.tsv")!!.bufferedReader().readLines().filter { it.isNotEmpty() }
        for (line in expected) {
            val (format, value) = line.split('\t')
            val input = GZIPInputStream(javaClass.classLoader!!.getResourceAsStream("scanner/$format.pgm.gz")!!)
            /** PGM 的三行头由独立固定图像提供，测试不调用任何编码器。 */
            fun line(): String = buildString { while (true) { val byte = input.read(); check(byte >= 0); if (byte == 10) break; append(byte.toChar()) } }
            assertEquals("P5", line())
            val (imageWidth, imageHeight) = line().split(' ').map { it.toInt() }
            assertEquals("255", line())
            val upright = input.use { it.readBytes() }
            assertEquals(imageWidth * imageHeight, upright.size)
            for (rotation in listOf(0, 90, 180, 270)) for (pixelStride in listOf(1, 2)) {
                val rawWidth = if (rotation % 180 == 0) imageWidth else imageHeight
                val rawHeight = if (rotation % 180 == 0) imageHeight else imageWidth
                val width = rawWidth + 14
                val height = rawHeight + 12
                val rowStride = width * pixelStride + 11
                val offset = 9
                val buffer = ByteBuffer.allocate(offset + rowStride * height).apply { position(offset) }
                for (y in 0 until rawHeight) for (x in 0 until rawWidth) {
                    val target = when (rotation) {
                        90 -> x * imageWidth + rawHeight - 1 - y
                        180 -> (rawHeight - 1 - y) * imageWidth + rawWidth - 1 - x
                        270 -> (rawWidth - 1 - x) * imageWidth + y
                        else -> y * imageWidth + x
                    }
                    buffer.put(offset + (y + 5) * rowStride + (x + 6) * pixelStride, upright[target])
                }
                val result = AndroidPluginBarcodeDecoder().decode(AndroidPluginLumaFrame(buffer, width, height, rowStride, pixelStride, 6, 5, rawWidth, rawHeight, rotation))
                assertEquals("$format/$rotation/$pixelStride", AndroidPluginScanOutcome.Decoded(value, format), result)
                assertEquals(offset, buffer.position())
            }
        }
    }

    /** 空白帧继续扫描；越界布局和非法旋转不能越过受限 buffer。 */
    @Test fun noBarcodeAndInvalidLayoutsRemainDifferent() {
        val blank = AndroidPluginLumaFrame(ByteBuffer.wrap(ByteArray(160 * 120) { 255.toByte() }), 160, 120, 160, 1)
        assertNull(AndroidPluginBarcodeDecoder().decode(blank))
        for (invalid in listOf(blank.copy(rotation = 45), blank.copy(rowStride = 159), blank.copy(cropWidth = 161), blank.copy(left = -1), blank.copy(buffer = ByteBuffer.allocate(20)))) {
            assertThrows(IllegalArgumentException::class.java) { AndroidPluginBarcodeDecoder().decode(invalid) }
        }
    }

    /** codepoints 而非 UTF16 单元限制提示，空白定义与共享合同一致。 */
    @Test fun strictOptionsPreservePromptAndRejectInvalidValuesBeforeUi() {
        val json = kotlinx.serialization.json.Json
        val prompt = " 😀 原文  "
        assertEquals(prompt, AndroidPluginScanOptions.parse(json.parseToJsonElement("{\"prompt\":\"$prompt\"}") as kotlinx.serialization.json.JsonObject, "r").prompt)
        val emojis = "😀".repeat(200)
        assertEquals(emojis, AndroidPluginScanOptions.parse(json.parseToJsonElement("{\"prompt\":\"$emojis\"}") as kotlinx.serialization.json.JsonObject, "r").prompt)
        for (input in listOf("{\"prompt\":null}", "{\"prompt\":1}", "{\"prompt\":\"\"}", "{\"prompt\":\"\\u0085\\uFEFF\"}", "{\"other\":1}", "{\"requestId\":\"other\"}", "{\"requestId\":null}", "{\"prompt\":\"${emojis}😀\"}")) {
            assertThrows(input, AndroidPluginScanException::class.java) { AndroidPluginScanOptions.parse(json.parseToJsonElement(input) as kotlinx.serialization.json.JsonObject, "r") }
        }
    }
}
