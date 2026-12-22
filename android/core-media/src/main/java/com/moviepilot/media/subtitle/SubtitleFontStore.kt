package com.moviepilot.media.subtitle

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File

/**
 * MPV/libass 字幕字体目录管理。
 *
 * 当前 libmpv 0.5.1 不含 fontconfig；系统字体兜底由 [MpvSubtitleFontFallback] 的
 * `subfont.ttf` 提供，用户导入目录交给 libass 匹配 ASS 样式中的字体。
 * `fonts.conf` 为支持 fontconfig 的构建保留，不能单独保证当前版本的系统字体回退。
 * 所有文件位于应用私有目录，播放时通过 `config=yes` + `config-dir` 交给 mpv。
 */
object SubtitleFontStore {
    private const val CONFIG_DIR = "mpv"
    private const val FONTS_DIR = "fonts"
    private const val FONTS_CONF = "fonts.conf"
    private const val ORDER_FILE = "fonts_order.txt"
    private const val MODE_FILE = "fonts_mode.txt"

    /** 支持导入的字体文件后缀。 */
    val SUPPORTED_FONT_EXTENSIONS = setOf("ttf", "otf", "ttc", "otc")

    fun configDir(context: Context): File = File(context.filesDir, CONFIG_DIR)

    fun fontsDir(context: Context): File =
        File(configDir(context), FONTS_DIR).apply { mkdirs() }

    /**
     * 显式指定 libass 的字体目录，不依赖 fonts.conf 的模式过滤。
     * 空字符串会让 mpv 重新扫描默认 config-dir/fonts，故关闭时改用独立空目录。
     * 不删除导入字体，不禁用视频附件或 ASS 内嵌字体。
     */
    fun mpvFontsDir(context: Context): File =
        mpvFontsDir(configDir(context), isSystemMode(context))

    internal fun mpvFontsDir(configDir: File, systemMode: Boolean): File =
        File(configDir, if (systemMode) "system-fonts-only" else FONTS_DIR).apply { mkdirs() }

    private fun orderFile(context: Context): File = File(configDir(context), ORDER_FILE)

    private fun modeFile(context: Context): File = File(configDir(context), MODE_FILE)

    /** 是否处于「只用系统字体」模式（关闭自定义字体）；字体文件仍保留。 */
    fun isSystemMode(context: Context): Boolean = runCatching {
        modeFile(context).takeIf { it.exists() }?.readText()?.trim() == "system"
    }.getOrDefault(false)

    /** 开启/关闭自定义字体；关闭后 MPV 与原生内核都只使用系统字体。 */
    fun setSystemMode(context: Context, enabled: Boolean) {
        configDir(context).mkdirs()
        runCatching {
            if (enabled) modeFile(context).writeText("system") else modeFile(context).delete()
        }
        ensureConfig(context)
    }

    private fun readOrder(context: Context): List<String> =
        runCatching { orderFile(context).takeIf { it.exists() }?.readLines() }
            .getOrNull()
            ?.map { it.trim() }
            ?.filter { it.isNotBlank() }
            .orEmpty()

    private fun writeOrder(context: Context, names: List<String>) {
        runCatching { orderFile(context).writeText(names.joinToString("\n")) }
    }

    /** 已导入的字体文件，按用户自定义顺序（新字体排最后）。 */
    fun list(context: Context): List<File> {
        val all = fontsDir(context).listFiles()
            ?.filter { it.isFile && it.extension.lowercase() in SUPPORTED_FONT_EXTENSIONS }
            ?: return emptyList()
        val byName = all.associateBy { it.name }
        val ordered = readOrder(context).mapNotNull { byName[it] }.toMutableList()
        val orderedNames = ordered.map { it.name }.toSet()
        val rest = all
            .filter { it.name !in orderedNames }
            .sortedBy { it.name.lowercase() }
        return ordered + rest
    }

    /** 上移/下移一个字体；顺序决定原生内核使用哪一款（取第一个）。 */
    fun move(context: Context, file: File, delta: Int): Boolean {
        val current = list(context).toMutableList()
        val index = current.indexOfFirst { it.absolutePath == file.absolutePath }
        val target = index + delta
        if (index < 0 || target !in current.indices) return false
        val item = current.removeAt(index)
        current.add(target, item)
        writeOrder(context, current.map { it.name })
        return true
    }

    /**
     * 从系统文件选择器导入单个字体并返回落盘后的文件；失败返回 null。
     * 同名文件会被覆盖，避免重复占用空间。
     */
    fun import(context: Context, uri: Uri): File? {
        val displayName = runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
        }.getOrNull()?.takeIf { it.isNotBlank() } ?: return null
        val extension = displayName.substringAfterLast('.', "").lowercase()
        if (extension !in SUPPORTED_FONT_EXTENSIONS) return null
        val safeName = displayName.replace(Regex("[^a-zA-Z0-9._\\-\\u4e00-\\u9fa5]"), "_")
        val target = File(fontsDir(context), safeName)
        val copied = runCatching {
            context.contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            } != null && target.length() > 0L
        }.getOrDefault(false)
        if (!copied) {
            target.delete()
            return null
        }
        // 新字体排到末尾，保证已有顺序不被打乱；导入即视为启用自定义字体。
        writeOrder(context, list(context).map { it.name })
        runCatching { modeFile(context).delete() }
        ensureConfig(context)
        return target
    }

    fun delete(context: Context, file: File) {
        runCatching { file.delete() }
        writeOrder(context, list(context).map { it.name })
        ensureConfig(context)
    }

    /** 清空所有用户字体，恢复为系统字体回退。 */
    fun clear(context: Context) {
        list(context).forEach { runCatching { it.delete() } }
        runCatching { orderFile(context).delete() }
        ensureConfig(context)
    }

    /**
     * 生成/更新 `fonts.conf`：用户导入字体目录在前，系统字体目录在后。
     * 关闭自定义字体时只保留系统字体目录。
     * 此配置仅在原生库编入 fontconfig 时生效；当前 0.5.1 另用 subfont.ttf 兜底。
     * 内容变化才写入，避免无谓重建字体缓存。
     */
    fun ensureConfig(context: Context): File {
        val dir = configDir(context).apply { mkdirs() }
        val userFonts = fontsDir(context)
        val cacheDir = File(context.cacheDir, "mpv-fontconfig").apply { mkdirs() }
        val conf = File(dir, FONTS_CONF)
        val content = buildString {
            appendLine("""<?xml version="1.0"?>""")
            appendLine("""<!DOCTYPE fontconfig SYSTEM "fonts.dtd">""")
            appendLine("<fontconfig>")
            if (!isSystemMode(context)) {
                appendLine("  <dir>${userFonts.absolutePath}</dir>")
            }
            appendLine("  <dir>/system/fonts</dir>")
            appendLine("  <dir>/product/fonts</dir>")
            appendLine("  <dir>/vendor/fonts</dir>")
            appendLine("  <cachedir>${cacheDir.absolutePath}</cachedir>")
            appendLine("</fontconfig>")
        }
        val existing = runCatching { conf.takeIf { it.exists() }?.readText() }.getOrNull()
        if (existing != content) {
            runCatching { conf.writeText(content) }
        }
        return dir
    }

    private var cachedTypefacePath: String? = null
    private var cachedTypeface: android.graphics.Typeface? = null

    /** 原生（Media3）内核使用的字幕字体：取第一个导入字体；关闭自定义字体时返回 null 走系统字体。 */
    fun primaryTypeface(context: Context): android.graphics.Typeface? {
        if (isSystemMode(context)) return null
        val font = list(context).firstOrNull() ?: return null
        val path = font.absolutePath
        synchronized(this) {
            if (cachedTypefacePath == path && cachedTypeface != null) return cachedTypeface
            val typeface = runCatching { android.graphics.Typeface.createFromFile(font) }.getOrNull()
            cachedTypefacePath = path
            cachedTypeface = typeface
            return typeface
        }
    }
}
