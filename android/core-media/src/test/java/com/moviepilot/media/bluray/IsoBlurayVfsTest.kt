package com.moviepilot.media.bluray

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 校验 ISO 打开失败时底层读取器的所有权。 */
class IsoBlurayVfsTest {
    /** 不能打开的镜像释放读取器一次，并且不向调用方返回空句柄包装。 */
    @Test
    fun closesReaderWhenImageCannotBeOpened() {
        var closeCalls = 0
        val empty = object : IsoImageReader {
            override val sizeBytes = 0L

            /** 空镜像没有可读字节。 */
            override fun readAt(offset: Long, buffer: ByteArray, size: Int) = -1

            /** 记录实际关闭次数。 */
            override fun close() {
                closeCalls += 1
            }
        }

        assertNull(IsoBlurayVfs.open(empty))
        assertEquals(1, closeCalls)
    }
}
