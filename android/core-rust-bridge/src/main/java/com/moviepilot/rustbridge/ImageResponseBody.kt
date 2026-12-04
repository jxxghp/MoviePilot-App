package com.moviepilot.rustbridge

import java.io.IOException
import okhttp3.ResponseBody
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.buffer

/** 图片响应同时限制已知长度与分块读取量，避免动画解码前无界加载压缩数据。 */
internal class ImageResponseBody(private val delegate: ResponseBody) : ResponseBody() {
    private val boundedSource: BufferedSource by lazy {
        object : ForwardingSource(delegate.source()) {
            private var received = 0L

            /** 分块响应即使没有 Content-Length，也必须在超过预算时结束读取。 */
            override fun read(sink: Buffer, byteCount: Long): Long {
                val count = super.read(sink, minOf(byteCount, MAX_BYTES - received + 1))
                if (count > 0) received += count
                if (received > MAX_BYTES) throw IOException("Image response exceeds limit")
                return count
            }
        }.buffer()
    }

    /** 透传 MIME，供 Coil 根据真实字节选择静态或动画解码器。 */
    override fun contentType() = delegate.contentType()

    /** 保留服务端声明长度，解码器仍可提前分配受限缓冲。 */
    override fun contentLength() = delegate.contentLength()

    /** 在任何解码或缓存读取之前拦截明确超限的响应。 */
    override fun source(): BufferedSource {
        if (delegate.contentLength() > MAX_BYTES) throw IOException("Image response exceeds limit")
        return boundedSource
    }

    /** 关闭尚未初始化读取器的响应时，也释放原连接。 */
    override fun close() = delegate.close()

    /** 压缩源预算兼容约 10–13MiB 的媒体库动图，仍避免无界读取。 */
    companion object {
        const val MAX_BYTES = 16L * 1024 * 1024
    }
}
