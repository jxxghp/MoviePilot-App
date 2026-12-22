package com.moviepilot.rustbridge

import java.io.File
import java.io.IOException
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** 使用真实文件和目录同步，覆盖读闸重开、掉电窗口与损坏记录的闭锁行为。 */
class WidgetSessionJournalTest {
    @get:Rule val directory = TemporaryFolder()

    /** JVM 用真实目录描述符同步替代 android.system.Os，保留正式文件替换算法。 */
    private fun syncDirectory(path: File) {
        FileChannel.open(path.toPath(), StandardOpenOption.READ).use { it.force(true) }
    }

    /** 文件介质重新创建后仍能识别激活和撤销，不依赖原对象或内存偏好。 */
    @Test fun reopenPreservesActivationAndDurableRevocation() {
        val folder = directory.newFolder()
        val record = WidgetSessionRecord("owner", "scope", "generation", "signature")
        FileWidgetSessionJournal(folder, ::syncDirectory).write(record)
        assertEquals(record, FileWidgetSessionJournal(folder, ::syncDirectory).read())
        FileWidgetSessionJournal(folder, ::syncDirectory).write(null)
        assertNull(FileWidgetSessionJournal(folder, ::syncDirectory).read())
    }

    /** pending 已同步但替换未完成时，重开的读闸拒绝旁边仍有效的旧激活文件。 */
    @Test fun interruptedRevocationCannotFallBackToOldActiveFile() {
        val folder = directory.newFolder()
        val record = WidgetSessionRecord("owner", "scope", "generation", "signature")
        FileWidgetSessionJournal(folder, ::syncDirectory).write(record)
        val interrupted = FileWidgetSessionJournal(folder) {
            syncDirectory(it)
            throw IOException("synthetic directory sync failure")
        }
        assertThrows(IOException::class.java) { interrupted.write(null) }
        assertTrue(File(folder, "widget-session-read-gate-v1.pending").isFile)
        assertThrows(IOException::class.java) { FileWidgetSessionJournal(folder, ::syncDirectory).read() }
        FileWidgetSessionJournal(folder, ::syncDirectory).write(null)
        assertNull(FileWidgetSessionJournal(folder, ::syncDirectory).read())
    }

    /** 替换之后的目录同步失败不得报告成功；实际保留下来的主文件仍必须为撤销态。 */
    @Test fun finalDirectorySyncFailureLeavesRevokedFileAndReportsFailure() {
        val folder = directory.newFolder()
        FileWidgetSessionJournal(folder, ::syncDirectory).write(WidgetSessionRecord("owner", "scope", "generation", "signature"))
        var synchronizations = 0
        val interrupted = FileWidgetSessionJournal(folder) {
            syncDirectory(it)
            if (++synchronizations == 2) throw IOException("synthetic final sync failure")
        }
        assertThrows(IOException::class.java) { interrupted.write(null) }
        assertNull(FileWidgetSessionJournal(folder, ::syncDirectory).read())
    }

    /** 主记录损坏和无法创建准备文件均显式报错，不能伪装成成功撤销。 */
    @Test fun corruptOrUnwritableJournalNeverReportsSuccessfulState() {
        val folder = directory.newFolder()
        File(folder, "widget-session-read-gate-v1").writeText("truncated")
        assertThrows(IllegalStateException::class.java) { FileWidgetSessionJournal(folder, ::syncDirectory).read() }
        File(folder, "widget-session-read-gate-v1.pending").mkdir()
        assertThrows(IOException::class.java) { FileWidgetSessionJournal(folder, ::syncDirectory).write(null) }
    }
}
