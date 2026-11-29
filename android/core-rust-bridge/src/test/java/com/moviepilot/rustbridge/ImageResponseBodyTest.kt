package com.moviepilot.rustbridge

import java.io.IOException
import okhttp3.ResponseBody
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import okio.blackholeSink
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/** 验证动图与静态图共用的传输上限，覆盖无长度响应及准确边界。 */
class ImageResponseBodyTest {
    /** 限额内的数据必须逐字节保留。 */
    @Test fun preservesImageBytesAtLimit() {
        val bytes = ByteArray(ImageResponseBody.MAX_BYTES.toInt()) { (it % 251).toByte() }
        ImageResponseBody(bytes.toResponseBody()).use { assertArrayEquals(bytes, it.bytes()) }
    }

    /** 未声明长度的合法响应在准确上限处也必须完整保留。 */
    @Test fun preservesChunkedImageBytesAtLimit() {
        val bytes = ByteArray(ImageResponseBody.MAX_BYTES.toInt()) { (it % 251).toByte() }
        ImageResponseBody(chunkedBody(Buffer().write(bytes))).use { assertArrayEquals(bytes, it.bytes()) }
    }

    /** 已声明超限长度时在读取之前拒绝。 */
    @Test fun rejectsOversizedDeclaredBody() {
        val body = ByteArray(ImageResponseBody.MAX_BYTES.toInt() + 1).toResponseBody()
        ImageResponseBody(body).use { assertThrows(IOException::class.java) { it.source() } }
    }

    /** 分块传输无法利用缺少 Content-Length 绕过限制。 */
    @Test fun rejectsOversizedChunkedBody() {
        val bytes = Buffer().write(ByteArray(ImageResponseBody.MAX_BYTES.toInt() + 1))
        ImageResponseBody(chunkedBody(bytes)).use { assertThrows(IOException::class.java) { it.bytes() } }
    }

    /** 只多读一个字节即可判定超限，不能先耗尽整个未知长度的响应。 */
    @Test fun stopsReadingImmediatelyAfterLimit() {
        val bytes = Buffer().write(ByteArray(ImageResponseBody.MAX_BYTES.toInt() + 4096))
        ImageResponseBody(chunkedBody(bytes)).use {
            assertThrows(IOException::class.java) { it.source().readAll(blackholeSink()) }
            assertEquals(4095L, bytes.size)
        }
    }

    /** 提供不会预先暴露长度的响应，模拟 HTTP 分块传输。 */
    private fun chunkedBody(bytes: Buffer): ResponseBody = object : ResponseBody() {
        /** 保留未知 MIME，传输限额不依赖文件类型声明。 */
        override fun contentType() = null
        /** 分块响应不能依靠声明长度预先拒绝。 */
        override fun contentLength() = -1L
        /** 提供受控网络字节。 */
        override fun source() = bytes
    }
}
