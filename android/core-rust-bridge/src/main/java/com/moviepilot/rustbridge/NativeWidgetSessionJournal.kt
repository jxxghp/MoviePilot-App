package com.moviepilot.rustbridge

import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.BasicFileAttributes

/** 桌面快照读闸只记录不可逆归属指纹和代次，不保存账号或认证秘密。 */
internal data class WidgetSessionRecord(val owner: String, val scope: String, val generation: String, val authentication: String, val expiresAtMs: Long = Long.MAX_VALUE)

/** 独立于异步偏好落盘的桌面会话读闸；任何读取或写入错误均由调用方闭锁。 */
internal interface WidgetSessionJournal {
    /** 缺失或已撤销返回空；损坏、未完成和不可读状态必须抛错。 */
    fun read(): WidgetSessionRecord?
    /** 正常返回才表示激活或撤销已经过文件与目录同步的耐久提交。 */
    fun write(record: WidgetSessionRecord?)
}

/** 原子替换读闸前先耐久保存 pending；掉电后旧主文件不能越过未完成撤销。 */
internal class FileWidgetSessionJournal(
    private val directory: File,
    private val syncDirectory: (File) -> Unit = ::syncWidgetSessionDirectory,
) : WidgetSessionJournal {
    private val file = File(directory, "widget-session-read-gate-v1")
    private val pending = File(directory, "widget-session-read-gate-v1.pending")

    /** 始终先检查 pending，禁止使用其旁边可能仍存在的旧激活记录。 */
    override fun read(): WidgetSessionRecord? {
        if (exists(pending)) throw IOException("桌面会话读闸尚未完成提交")
        if (!exists(file)) return null
        val lines = file.readLines(Charsets.UTF_8)
        check(lines.firstOrNull() == "MoviePilot widget read gate v1") { "桌面会话读闸损坏" }
        if (lines == listOf("MoviePilot widget read gate v1", "revoked")) return null
        check(lines.size == 7 && lines[1] == "active" && lines.subList(2, 6).all { it.matches(Regex("[A-Za-z0-9:_-]{1,128}")) } &&
            lines[6].toLongOrNull()?.let { it >= 0 } == true) {
            "桌面会话读闸记录无效"
        }
        return WidgetSessionRecord(lines[2], lines[3], lines[4], lines[5], lines[6].toLong())
    }

    /** 两次同步目录分别保护 pending 的存在和最终替换，失败绝不声明撤销成功。 */
    override fun write(record: WidgetSessionRecord?) {
        check(directory.isDirectory || directory.mkdirs()) { "无法建立桌面会话目录" }
        val lines = if (record == null) listOf("MoviePilot widget read gate v1", "revoked") else {
            listOf(record.owner, record.scope, record.generation, record.authentication).also { values ->
                check(values.all { it.matches(Regex("[A-Za-z0-9:_-]{1,128}")) })
            }
            listOf("MoviePilot widget read gate v1", "active", record.owner, record.scope, record.generation, record.authentication, record.expiresAtMs.toString())
        }
        FileOutputStream(pending).use { stream ->
            stream.write((lines.joinToString("\n") + "\n").toByteArray(Charsets.UTF_8))
            stream.fd.sync()
        }
        syncDirectory(directory)
        Files.move(pending.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        syncDirectory(directory)
    }

    /** 区分真正不存在与权限、损坏或文件系统错误，不能把后者当作空读闸。 */
    private fun exists(candidate: File): Boolean = try {
        Files.readAttributes(candidate.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        true
    } catch (_: NoSuchFileException) {
        false
    }
}

/** 同步应用私有目录，确认 pending 与主读闸的目录项已经落盘。 */
private fun syncWidgetSessionDirectory(directory: File) {
    val descriptor = Os.open(directory.absolutePath, OsConstants.O_RDONLY, 0)
    try { Os.fsync(descriptor) } finally { Os.close(descriptor) }
}
