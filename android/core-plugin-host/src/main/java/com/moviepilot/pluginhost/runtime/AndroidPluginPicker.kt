package com.moviepilot.pluginhost.runtime

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Base64
import android.webkit.MimeTypeMap
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.util.Locale
import kotlinx.serialization.json.*

/** 选择器的可观察失败；系统异常和读失败不能伪装为用户取消。 */
class AndroidPluginPickerException(val code: String, val status: Int, message: String) : Exception(message)

/** 系统驱动返回明确的取消、选择或失败，并让读取方最终释放临时拍摄文件。 */
sealed interface AndroidPluginPickerOutcome {
    /** 已选择资源；release 在读取完成、失败或撤销时均必须执行。 */
    data class Selected(val uris: List<Uri>, val release: () -> Unit = {}) : AndroidPluginPickerOutcome
    /** 系统选择器确认返回取消。 */
    data object Cancelled : AndroidPluginPickerOutcome
    /** 启动或系统处理失败，保留稳定的桥错误语义。 */
    data class Failed(val code: String, val status: Int, val message: String) : AndroidPluginPickerOutcome
}

/** 严格解析后的媒体/文件选项；驱动与实际读取共用同一份约束。 */
data class AndroidPluginPickerOptions(
    val source: String = "library",
    val mediaType: String = "any",
    val multiple: Boolean = false,
    val maxCount: Int? = null,
    val includeBase64: Boolean = true,
    val accept: List<String> = emptyList(),
) {
    /** 在内容读取前截取选择顺序的稳定前缀，文件多选不增加隐藏数量上限。 */
    fun limit(uris: List<Uri>): List<Uri> = uris.take(if (source == "camera" || !multiple) 1 else maxCount ?: Int.MAX_VALUE)

    /** MIME 精确类型和后缀尽可能用于系统预过滤，无法表达的后缀仍在结果处严格校验。 */
    fun intentMimeTypes(): List<String> {
        if (accept.isEmpty()) return when (mediaType) {
            "image" -> listOf("image/*")
            "video" -> listOf("video/*")
            else -> if (maxCount != null) listOf("image/*", "video/*") else listOf("*/*")
        }
        val types = accept.map { value ->
            if (value.startsWith('.')) MimeTypeMap.getSingleton().getMimeTypeFromExtension(value.drop(1)) else value
        }
        return if (types.any { it == null }) listOf("*/*") else types.filterNotNull().distinct()
    }

    /** SDK 参数语法与产品范围的唯一解析入口。 */
    companion object {
        private val token = "[A-Za-z0-9!#\$%&'+.^_`|~-]+"
        private val acceptPattern = Regex("(?:$token/(?:$token|\\*)|\\*/\\*|\\.[A-Za-z0-9][A-Za-z0-9._+-]*)")

        /** 在打开 UI 前拒绝未知业务参数、错误 JSON 类型和非法范围，保留 wire requestId 元数据。 */
        fun parse(payload: JsonObject, requestId: String, media: Boolean): AndroidPluginPickerOptions {
            val fields = if (media) setOf("source", "mediaType", "multiple", "maxCount", "includeBase64") else setOf("accept", "multiple", "includeBase64")
            if (payload.keys.any { it !in fields && it != "requestId" }) invalid("存在未知选择器参数")
            payload["requestId"]?.let {
                if (it !is JsonPrimitive || !it.isString || it.content != requestId || !Regex("[!-~]{1,128}").matches(it.content)) invalid("requestId 元数据不匹配")
            }
            /** 缺省和传错 JSON 类型必须分别处理。 */
            fun string(key: String, default: String): String {
                val value = payload[key] ?: return default
                if (value !is JsonPrimitive || !value.isString) invalid("$key 必须是字符串")
                return value.content
            }
            /** 不将数字或字符串隐式转换为布尔值。 */
            fun bool(key: String, default: Boolean): Boolean {
                val value = payload[key] ?: return default
                if (value !is JsonPrimitive || value.isString || value.booleanOrNull == null) invalid("$key 必须是布尔值")
                return value.booleanOrNull!!
            }
            val multiple = bool("multiple", false)
            val source = if (media) string("source", "library") else "library"
            val mediaType = if (media) string("mediaType", "image") else "any"
            if (source !in setOf("camera", "library") || mediaType !in setOf("image", "video", "any")) invalid("来源或媒体类型无效")
            val count = if (media) {
                val raw = payload["maxCount"]
                if (raw == null) { if (multiple) 9 else 1 } else {
                    val value = (raw as? JsonPrimitive)?.takeUnless { it.isString }?.doubleOrNull
                    if (value == null || !value.isFinite() || value % 1.0 != 0.0 || value !in 1.0..20.0) invalid("maxCount 必须是 1 到 20 的整数")
                    value.toInt()
                }
            } else null
            val accept = payload["accept"]?.let { raw ->
                if (raw !is JsonArray) invalid("accept 必须是字符串数组")
                raw.map {
                    if (it !is JsonPrimitive || !it.isString) invalid("accept 只能包含字符串")
                    it.content.trim().lowercase(Locale.ROOT).also { value ->
                        if (!acceptPattern.matches(value)) invalid("accept 包含无效的 MIME 或扩展名")
                    }
                }.distinct()
            }.orEmpty()
            return AndroidPluginPickerOptions(source, mediaType, multiple, count, bool("includeBase64", true), accept)
        }

        /** HTML 文件控件与 SDK 共用过滤规则，错误时由 HTML 回调返回 null。 */
        fun html(accept: List<String>, multiple: Boolean): AndroidPluginPickerOptions = parse(buildJsonObject {
            put("accept", buildJsonArray { accept.forEach { add(it) } })
            put("multiple", multiple)
        }, "html", false)

        /** 统一非法请求错误，避免 Kotlin 类型强转异常泄漏到桥。 */
        private fun invalid(message: String): Nothing = throw AndroidPluginPickerException("INVALID_REQUEST", 400, message)
    }
}

/** 选中资源的元数据与字节入口，可在真实 handler 回归中注入故障和短读。 */
interface AndroidPluginPickedFileAccess {
    /** 仅查询元数据，不读取完整内容；未知大小保留 null。 */
    fun metadata(uri: Uri): AndroidPluginPickedFileMetadata
    /** 只在要求返回 Base64 时打开内容流。 */
    fun open(uri: Uri): InputStream?
}

/** 系统提供的资源名称、实际 MIME 与可用长度。 */
data class AndroidPluginPickedFileMetadata(val name: String, val mimeType: String?, val size: Long?)

/** ContentResolver 的正式资源访问实现，所有 Cursor 和描述符都在局部关闭。 */
class AndroidPluginResolverFileAccess(private val resolver: ContentResolver) : AndroidPluginPickedFileAccess {
    /** 优先提供者长度，其次描述符元数据，不为未知大小捏造零字节。 */
    override fun metadata(uri: Uri): AndroidPluginPickedFileMetadata {
        var name: String? = null
        var size: Long? = null
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameIndex >= 0 && !cursor.isNull(nameIndex)) name = cursor.getString(nameIndex)
                if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) size = cursor.getLong(sizeIndex).takeIf { it >= 0 }
            }
        }
        if (size == null) resolver.openAssetFileDescriptor(uri, "r")?.use { descriptor ->
            size = descriptor.length.takeIf { it >= 0 } ?: descriptor.parcelFileDescriptor.statSize.takeIf { it >= 0 }
        }
        return AndroidPluginPickedFileMetadata(name?.takeIf { it.isNotBlank() } ?: uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "file", resolver.getType(uri), size)
    }

    /** 返回提供者流，关闭责任由有界读取器承担。 */
    override fun open(uri: Uri): InputStream? = resolver.openInputStream(uri)
}

/** 完整读取选中的稳定前缀；任何一项失败都会拒绝整批，禁止截断或部分成功。 */
class AndroidPluginPickedFileReader(private val access: AndroidPluginPickedFileAccess) {
    /** 执行与系统 UI 相同的过滤语义，元数据模式不会打开内容流。 */
    fun read(uris: List<Uri>, options: AndroidPluginPickerOptions, isCurrent: () -> Boolean): JsonArray {
        val selected = options.limit(uris)
        if (selected.isEmpty()) throw AndroidPluginPickerException("READ_FAILED", 500, "选择器未返回已选择的文件")
        return buildJsonArray {
            for (uri in selected) {
                if (!isCurrent()) throw AndroidPluginPickerException("HOST_DISPOSED", 409, "插件宿主已释放")
                val metadata = access.metadata(uri)
                val mime = actualMime(metadata)
                if (!matches(metadata.name, mime, options)) throw AndroidPluginPickerException("TYPE_MISMATCH", 400, "所选文件类型与请求不符")
                val bytes = if (options.includeBase64) readBytes(uri, metadata.size, isCurrent) else null
                val size = bytes?.size?.toLong() ?: metadata.size ?: throw AndroidPluginPickerException("READ_FAILED", 500, "无法获取所选文件大小")
                if (size < 0) throw AndroidPluginPickerException("READ_FAILED", 500, "文件长度无效")
                if (!isCurrent()) throw AndroidPluginPickerException("HOST_DISPOSED", 409, "插件宿主已释放")
                add(buildJsonObject {
                    put("name", metadata.name)
                    put("mimeType", mime)
                    put("sizeBytes", size)
                    put("truncated", false)
                    if (bytes != null) put("base64", Base64.encodeToString(bytes, Base64.NO_WRAP))
                })
            }
        }
    }

    /** 实际提供者 MIME 优先；已知名称类型冲突拒绝，缺省通用类型可由扩展名补全。 */
    private fun actualMime(metadata: AndroidPluginPickedFileMetadata): String {
        val extension = metadata.name.substringAfterLast('.', "").lowercase(Locale.ROOT)
        val extensionMime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
        val provided = metadata.mimeType?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotBlank() && it != "application/octet-stream" }
        if (provided != null && extensionMime != null && provided != extensionMime) throw AndroidPluginPickerException("TYPE_MISMATCH", 400, "文件名称与提供者媒体类型冲突")
        return provided ?: extensionMime ?: "application/octet-stream"
    }

    /** 扩展名与 MIME 过滤按 OR 匹配；媒体入口同时约束实际图片/视频类型。 */
    private fun matches(name: String, mime: String, options: AndroidPluginPickerOptions): Boolean {
        if (options.mediaType != "any" && !mime.startsWith("${options.mediaType}/")) return false
        // 文件入口无 media maxCount；媒体 any 仍仅接纳图片或视频。
        if (options.maxCount != null && options.mediaType == "any" && !mime.startsWith("image/") && !mime.startsWith("video/")) return false
        return options.accept.isEmpty() || options.accept.any { filter ->
            when {
                filter == "*/*" -> true
                filter.startsWith('.') -> name.lowercase(Locale.ROOT).endsWith(filter)
                filter.endsWith("/*") -> mime.startsWith(filter.dropLast(1))
                else -> mime == filter
            }
        }
    }

    /** 最多读取 15 MiB 加一个探测字节；提前 EOF、增长和零进展均不得返回虚假成功。 */
    private fun readBytes(uri: Uri, expected: Long?, isCurrent: () -> Boolean): ByteArray {
        val limit = AndroidPluginNativeCapabilities.MAX_BASE64_BYTES
        if (expected != null && expected > limit) throw AndroidPluginPickerException("FILE_TOO_LARGE", 413, "所选文件超过 15 MiB")
        val output = ByteArrayOutputStream()
        (access.open(uri) ?: throw AndroidPluginPickerException("READ_FAILED", 500, "无法打开所选文件")).use { input ->
            val buffer = ByteArray(8192)
            while (true) {
                if (!isCurrent()) throw AndroidPluginPickerException("HOST_DISPOSED", 409, "插件宿主已释放")
                val count = input.read(buffer, 0, minOf(buffer.size, limit + 1 - output.size()))
                if (count == -1) break
                if (count <= 0) throw AndroidPluginPickerException("READ_FAILED", 500, "文件读取没有进展")
                output.write(buffer, 0, count)
                if (output.size() > limit) throw AndroidPluginPickerException("FILE_TOO_LARGE", 413, "所选文件超过 15 MiB")
            }
        }
        if (expected != null && expected != output.size().toLong()) throw AndroidPluginPickerException("READ_FAILED", 500, "文件长度在读取时发生变化")
        return output.toByteArray()
    }
}
