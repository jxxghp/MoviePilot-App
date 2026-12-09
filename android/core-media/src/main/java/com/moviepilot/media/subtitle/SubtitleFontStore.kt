package com.moviepilot.media.subtitle

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File

/**
 * MPV/libass 字幕字体目录管理。
 *
 * libass 在 Android 上依赖 fontconfig 查找字体：
 * - 系统字体目录（`/system/fonts`、`/product/fonts`、`/vendor/fonts`）保证中文有回退；
 * - 用户导入的字体目录用于匹配 ASS 样式里指定的商业字体。
 *
 * `fonts.conf` 与字体文件都放在应用私有目录，播放时通过 `config=yes` + `config-dir` 交给 mpv。
 */
object SubtitleFontStore {
    private const val CONFIG_DIR = "mpv"
    private const val FONTS_DIR = "fonts"
    private const val FONTS_CONF = "fonts.conf"

    /** 支持导入的字体文件后缀。 */
    val SUPPORTED_FONT_EXTENSIONS = setOf("ttf", "otf", "ttc", "otc")

    fun configDir(context: Context): File = File(context.filesDir, CONFIG_DIR)

    fun fontsDir(context: Context): File =
        File(configDir(context), FONTS_DIR).apply { mkdirs() }

    /** 已导入的字体文件，按文件名排序。 */
    fun list(context: Context): List<File> =
        fontsDir(context).listFiles()
            ?.filter { it.isFile && it.extension.lowercase() in SUPPORTED_FONT_EXTENSIONS }
            ?.sortedBy { it.name.lowercase() }
            .orEmpty()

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
        ensureConfig(context)
        return target
    }

    fun delete(context: Context, file: File) {
        runCatching { file.delete() }
        ensureConfig(context)
    }

    /** 清空所有用户字体，恢复为系统字体回退。 */
    fun clear(context: Context) {
        list(context).forEach { runCatching { it.delete() } }
        ensureConfig(context)
    }

    /**
     * 生成/更新 `fonts.conf`：用户导入字体目录在前，系统字体目录在后。
     * 不内置也不推荐任何回退字体：缺字时由 fontconfig 在系统字体里找，找不到就留空。
     * 内容变化才写入，避免每次播放都触发 fontconfig 重建缓存。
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
            appendLine("  <dir>${userFonts.absolutePath}</dir>")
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

    /** 原生（Media3）内核使用的字幕字体：取第一个导入字体，没有则返回 null 走系统字体。 */
    fun primaryTypeface(context: Context): android.graphics.Typeface? {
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
