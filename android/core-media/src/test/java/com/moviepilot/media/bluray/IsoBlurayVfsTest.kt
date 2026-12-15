package com.moviepilot.media.bluray

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 校验 ISO 读取器的所有权和完整列表的流请求。 */
class IsoBlurayVfsTest {
    /** 单段 Range 应裁剪到光盘尾部，拒绝播放器无法正确消费的区间。 */
    @Test
    fun readsOnlyValidSingleByteRanges() {
        assertEquals(7L..9L, discByteRange("bytes=7-", 10))
        assertEquals(7L..9L, discByteRange("bytes=7-80", 10))
        assertEquals(7L..9L, discByteRange("bytes=-3", 10))
        assertEquals(0L..9L, discByteRange("bytes=-30", 10))
        assertNull(discByteRange("bytes=0-4,5-9", 10))
        assertNull(discByteRange("bytes=10-", 10))
        assertNull(discByteRange("bytes=+1-", 10))
        assertNull(discByteRange("bytes=7-4", 10))
    }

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
