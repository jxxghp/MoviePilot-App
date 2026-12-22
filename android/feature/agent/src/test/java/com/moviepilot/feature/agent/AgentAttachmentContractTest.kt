package com.moviepilot.feature.agent

import java.io.ByteArrayInputStream
import java.io.InputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证 Android AI 附件读取遵循 32 MiB 上限且不会因短读而上传前缀。 */
class AgentAttachmentContractTest {

    @Test
    fun repositorySizeContractAcceptsNonEmptyFilesUpTo32MiBOnly() {
        assertTrue(com.moviepilot.rustbridge.MoviePilotRepository.isAgentAttachmentSizeAllowed(1L))
        assertTrue(com.moviepilot.rustbridge.MoviePilotRepository.isAgentAttachmentSizeAllowed(32L * 1024 * 1024))
        assertFalse(com.moviepilot.rustbridge.MoviePilotRepository.isAgentAttachmentSizeAllowed(0L))
        assertFalse(com.moviepilot.rustbridge.MoviePilotRepository.isAgentAttachmentSizeAllowed(32L * 1024 * 1024 + 1))
    }

    @Test
    fun shortReadsAreRepeatedUntilTheWholeFileIsReturned() {
        val source = ByteArray(256) { it.toByte() }
        val result = readAgentAttachmentStream(source.size.toLong()) {
            object : ByteArrayInputStream(source) {
                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    return super.read(buffer, offset, minOf(length, 3))
                }
            }
        }
        assertTrue(result.isSuccess)
        assertArrayEquals(source, result.getOrThrow())
    }

    @Test
    fun unknownLengthStreamStillRejectsWhenItCrossesTheLimit() {
        val input = object : InputStream() {
            private var remaining = 32 * 1024 * 1024 + 1

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                if (remaining == 0) return -1
                val count = minOf(length, remaining)
                java.util.Arrays.fill(buffer, offset, offset + count, 7)
                remaining -= count
                return count
            }

            override fun read(): Int = if (remaining-- > 0) 7 else -1
        }
        val result = readAgentAttachmentStream(null) { input }
        assertTrue(result.isFailure)
        assertEquals("附件超过 32 MiB，无法发送给智能助手", result.exceptionOrNull()?.message)
    }
}
