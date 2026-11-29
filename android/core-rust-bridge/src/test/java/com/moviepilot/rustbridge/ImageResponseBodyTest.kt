package com.moviepilot.rustbridge

import java.io.IOException
import okhttp3.ResponseBody
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/** 验证动图与静态图共用的传输上限，覆盖无长度响应及准确边界。 */
class ImageResponseBodyTest {
    /** 限额内的数据必须逐字节保留。 */
    @Test fun preservesImageBytesAtLimit() {
        val bytes = ByteArray(ImageResponseBody.MAX_BYTES.toInt()) { (it % 251).toByte() }
        ImageResponseBody(bytes.toResponseBody()).use { assertArrayEquals(bytes, it.bytes()) }
    }

    /** 已声明超限长度时在读取之前拒绝。 */
    @Test fun rejectsOversizedDeclaredBody() {
        val body = ByteArray(ImageResponseBody.MAX_BYTES.toInt() + 1).toResponseBody()
        ImageResponseBody(body).use { assertThrows(IOException::class.java) { it.source() } }
    }

    /** 分块传输无法利用缺少 Content-Length 绕过限制。 */
    @Test fun rejectsOversizedChunkedBody() {
        val bytes = Buffer().write(ByteArray(ImageResponseBody.MAX_BYTES.toInt() + 1))
        val body = object : ResponseBody() {
            /** 模拟合法图片类型。 */
            override fun contentType() = null
            /** 模拟网络分块响应。 */
            override fun contentLength() = -1L
            /** 提供受控网络字节。 */
            override fun source() = bytes
        }
        ImageResponseBody(body).use { assertThrows(IOException::class.java) { it.bytes() } }
    }
}
