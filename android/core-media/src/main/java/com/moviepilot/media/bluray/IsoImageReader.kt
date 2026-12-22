package com.moviepilot.media.bluray

/**
 * ISO 镜像的随机读取抽象。
 *
 * 蓝光 ISO 只需按偏移读取字节，来源可以是本机文件、NAS 上的 SMB 文件，
 * 或经过 HTTP Range 读取的服务端文件；UDF 解析与播放链路都不关心具体来源。
 */
interface IsoImageReader {
    /** 镜像总字节数。 */
    val sizeBytes: Long

    /** 从 [offset] 读取最多 [size] 字节到 [buffer]，返回实际读取字节数，失败返回 -1。 */
    fun readAt(offset: Long, buffer: ByteArray, size: Int): Int

    /** 释放底层句柄。 */
    fun close()
}
