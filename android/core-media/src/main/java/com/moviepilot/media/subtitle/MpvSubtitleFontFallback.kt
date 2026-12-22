package com.moviepilot.media.subtitle

import android.graphics.fonts.FontStyle
import android.graphics.fonts.SystemFonts
import android.util.Log
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID
import kotlin.math.abs

/**
 * libmpv 0.5.1 的 libass 没有编入 fontconfig，单独写 fonts.conf 不能提供系统字体。
 * mpv 会把 config-dir/subfont.ttf 传给 ass_set_fonts 的 default_font；该路径不依赖
 * font provider，且只在 ASS 指定的字体/附件字体匹配失败后兜底，不剥离样式或特效。
 *
 * 仅软链接只读系统字体，不复制字库、不加载全部字体，也不改变用户导入字体或其开关。
 * FreeType 按文件内容识别 TTC/OTF，文件名为 subfont.ttf 不要求源文件是独立 TTF；
 * libass 的 default_font 固定使用第 0 个 face，因此未知字体集合不能按非零 face 选取。
 */
internal object MpvSubtitleFontFallback {
    private const val TAG = "MpvSubtitleFonts"
    private const val FALLBACK_NAME = "subfont.ttf"
    private val systemDirectories = listOf("/system/fonts", "/product/fonts", "/system_ext/fonts", "/vendor/fonts")
    private val cjkNames = listOf(
        "NotoSansCJK-Regular.ttc", "NotoSansCJK-VF.ttc", "NotoSansSC-Regular.otf",
        "NotoSansSC-Regular.ttf", "NotoSansSC-VF.ttf", "DroidSansFallback.ttf",
    )
    private val latinNames = listOf("Roboto-Regular.ttf", "NotoSans-Regular.ttf", "RobotoStatic-Regular.ttf")

    internal data class Candidate(val file: File, val isCjk: Boolean)

    fun ensure(configDir: File) {
        runCatching {
            val known = systemDirectories.flatMap { directory ->
                cjkNames.map { Candidate(File(directory, it), true) } +
                    latinNames.map { Candidate(File(directory, it), false) }
            }
            val font = selectCandidate(known, ::availableSystemFonts)
            if (font == null) {
                Log.w(TAG, "未找到可读的系统字幕字体，保留已有字体配置")
            } else {
                install(configDir, font.file)
                if (!font.isCjk) Log.w(TAG, "系统中文字体不可读，字幕仅降级到 ${font.file.absolutePath}")
            }
        }.onFailure {
            // 字体兜底失败不应让整个 MPV 初始化失败，也不删除上次可用的字体。
            Log.w(TAG, "无法准备 MPV 系统字幕兜底字体", it)
        }
    }

    /** 常见系统中文字体存在时不枚举整个系统字库；OEM 路径只在需要时查询。 */
    internal fun selectFont(known: List<Candidate>, discover: () -> List<Candidate>): File? =
        selectCandidate(known, discover)?.file

    private fun selectCandidate(known: List<Candidate>, discover: () -> List<Candidate>): Candidate? {
        known.firstOrNull { it.isCjk && isReadable(it.file) }?.let { return it }
        val discovered = runCatching(discover).getOrDefault(emptyList())
        discovered.firstOrNull { it.isCjk && isReadable(it.file) }?.let { return it }
        return (known.asSequence() + discovered.asSequence())
            .firstOrNull { !it.isCjk && isReadable(it.file) }
    }

    private fun availableSystemFonts(): List<Candidate> = SystemFonts.getAvailableFonts()
        // libass 使用文件的 face 0，不能误用 Android 为 TTC 中其它 face 标注的语言。
        .filter { it.ttcIndex == 0 }
        .sortedWith(compareBy({ it.style.slant != FontStyle.FONT_SLANT_UPRIGHT }, { abs(it.style.weight - 400) }, { it.file?.absolutePath }))
        .mapNotNull { font ->
            val file = font.file ?: return@mapNotNull null
            val languages = font.localeList
            val chinese = (0 until languages.size()).any { languages[it].language == "zh" }
            // 优先中文或已知 CJK 文件，不能仅凭日语/韩语标签假定未知字体含汉字。
            val name = file.name.lowercase()
            val knownCjk = name.startsWith("notosanscjk") || name.startsWith("notosanssc") || name == "droidsansfallback.ttf"
            val latin = name.startsWith("roboto") || name.startsWith("notosans-")
            if (chinese || knownCjk || latin) Candidate(file, chinese || knownCjk) else null
        }
        .distinctBy { it.file.absolutePath }

    // 有界读取签名以确认 App UID 真能打开文件；不解析 cmap，也不把文件名当字形覆盖证明。
    private fun isReadable(file: File): Boolean = runCatching {
        file.isFile && file.canRead() && file.length() >= 12L &&
            java.io.DataInputStream(file.inputStream()).use {
                it.readInt() in setOf(0x00010000, 0x4F54544F, 0x74746366, 0x74727565)
            }
    }.getOrDefault(false)

    /** 同目录原子替换；失败保留原文件，不写入系统目录，不改变源字体。 */
    internal fun install(configDir: File, font: File): File {
        require(isReadable(font)) { "系统字幕字体不可读" }
        check(configDir.isDirectory || configDir.mkdirs()) { "MPV 字体配置目录不可写" }
        val target = File(configDir, FALLBACK_NAME).toPath()
        val source = font.toPath().toAbsolutePath()
        if (Files.isSymbolicLink(target) && Files.readSymbolicLink(target) == source) {
            return target.toFile()
        }
        val temporary = File(configDir, ".subfont-${UUID.randomUUID()}.tmp").toPath()
        try {
            Files.createSymbolicLink(temporary, source)
            Files.move(temporary, target, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } finally {
            Files.deleteIfExists(temporary)
        }
        return target.toFile()
    }
}
