package com.moviepilot.media.bluray

/**
 * 把 ISO 镜像的 UDF 文件系统适配成 [BlurayVfs]。
 *
 * libbluray 仍然按 `BDMV/PLAYLIST/xxxxx.mpls` 这类路径读取；
 * 播放器要播放 m2ts 时通过 [fileExtent] 拿到镜像内的字节区间。
 */
class IsoBlurayVfs private constructor(
    internal val isoReader: IsoImageReader,
) : BlurayVfs {
    private val engine: Long = try {
        UdfNative.open(isoReader)
    } catch (error: Throwable) {
        runCatching { isoReader.close() }
        throw error
    }

    private var cachedPlaylists: List<BlurayPlaylist>? = null
    private var cachedClipSizes: Map<String, Long>? = null

    /** 清理 JNI 所用的盘内相对路径。 */
    private fun normalize(path: String): String = path.trim().trim('/')

    override fun openFile(path: String): Long =
        if (engine == 0L) 0L else UdfNative.openFile(engine, normalize(path))

    override fun readFile(handle: Long, buffer: ByteArray, size: Int): Int =
        if (engine == 0L) -1 else UdfNative.readFile(engine, handle, buffer, size)

    override fun seekFile(handle: Long, offset: Long, origin: Int): Long =
        if (engine == 0L) -1 else UdfNative.seekFile(engine, handle, offset, origin)

    override fun tellFile(handle: Long): Long =
        if (engine == 0L) -1 else UdfNative.tellFile(engine, handle)

    override fun closeFile(handle: Long) {
        if (engine != 0L) UdfNative.closeFile(engine, handle)
    }

    override fun openDir(path: String): Long =
        if (engine == 0L) 0L else UdfNative.openDir(engine, normalize(path))

    override fun readDir(handle: Long): String? {
        if (engine == 0L) return null
        val entry = UdfNative.readDir(engine, handle) ?: return null
        val sep = entry.indexOf('|')
        return if (sep >= 0) entry.substring(sep + 1) else entry
    }

    override fun closeDir(handle: Long) {
        if (engine != 0L) UdfNative.closeDir(engine, handle)
    }

    /** 指定文件在镜像内的起始偏移与长度；路径不存在返回 null。 */
    fun fileExtent(path: String): Pair<Long, Long>? {
        if (engine == 0L) return null
        val token = UdfNative.openFile(engine, normalize(path))
        if (token == 0L) return null
        return try {
            val offset = UdfNative.fileOffset(engine, token)
            val size = UdfNative.fileSize(engine, token)
            if (offset < 0L || size <= 0L) null else offset to size
        } finally {
            UdfNative.closeFile(engine, token)
        }
    }

    /** 指定文件在镜像内的全部连续物理区段 `(isoOffset, byteLength)`；无法确定返回 null。 */
    fun fileExtents(path: String): List<Pair<Long, Long>>? {
        if (engine == 0L) return null
        val token = UdfNative.openFile(engine, normalize(path))
        if (token == 0L) return null
        return try {
            val raw = UdfNative.fileExtents(engine, token) ?: return null
            if (raw.isEmpty() || raw.size % 2 != 0) return null
            val list = ArrayList<Pair<Long, Long>>(raw.size / 2)
            var idx = 0
            while (idx < raw.size) {
                val off = raw[idx]
                val len = raw[idx + 1]
                if (off < 0L || len <= 0L) return null
                list += off to len
                idx += 2
            }
            list
        } finally {
            UdfNative.closeFile(engine, token)
        }
    }

    /** 列出目录下全部条目名称；失败返回空列表。 */
    fun listDir(path: String): List<String> {
        if (engine == 0L) return emptyList()
        val dir = UdfNative.openDir(engine, normalize(path))
        if (dir == 0L) return emptyList()
        return try {
            buildList {
                while (true) {
                    val entry = UdfNative.readDir(engine, dir) ?: break
                    val name = entry.substringAfter('|', entry)
                    if (name.isNotBlank() && name != "." && name != "..") add(name)
                }
            }
        } finally {
            UdfNative.closeDir(engine, dir)
        }
    }

    /** 读取整个文件；失败返回 null。 */
    fun readAll(path: String): ByteArray? {
        val token = openFile(path)
        if (token == 0L) return null
        return try {
            val size = UdfNative.fileSize(engine, token)
            if (size <= 0L || size > 8L * 1024 * 1024) return null
            val buffer = ByteArray(size.toInt())
            var total = 0
            while (total < buffer.size) {
                val read = readFile(token, buffer, buffer.size - total)
                if (read <= 0) break
                total += read
            }
            if (total == buffer.size) buffer else buffer.copyOf(total)
        } finally {
            closeFile(token)
        }
    }

    /** 解析盘内全部 MPLS，供主片判定复用；结果缓存，避免每次选片都重走 UDF。 */
    fun playlists(): List<BlurayPlaylist> {
        cachedPlaylists?.let { return it }
        val parsed = listDir("BDMV/PLAYLIST")
            .filter { it.endsWith(".mpls", ignoreCase = true) }
            .mapNotNull { name ->
                readAll("BDMV/PLAYLIST/$name")?.let { bytes -> BlurayPlaylistParser.parse(name, bytes) }
            }
        cachedPlaylists = parsed
        return parsed
    }

    /** STREAM 下各 m2ts 的真实字节数，用于主片选择；结果缓存。 */
    fun clipSizes(): Map<String, Long> {
        cachedClipSizes?.let { return it }
        if (engine == 0L) return emptyMap()
        val result = HashMap<String, Long>()
        listDir("BDMV/STREAM").forEach { name ->
            val lower = name.lowercase()
            if (!lower.endsWith(".m2ts") && !lower.endsWith(".mts")) return@forEach
            val token = openFile("BDMV/STREAM/$name")
            if (token == 0L) return@forEach
            try {
                val size = UdfNative.fileSize(engine, token)
                if (size > 0L) result[name.substringBeforeLast('.').lowercase()] = size
            } finally {
                closeFile(token)
            }
        }
        cachedClipSizes = result
        return result
    }

    /** 无论原生 UDF 句柄是否打开，都释放镜像读取器。 */
    override fun close() {
        try {
            if (engine != 0L) UdfNative.close(engine)
        } finally {
            runCatching { isoReader.close() }
        }
    }

    companion object {
        /** 只交付可读取的镜像，失败时当场释放底层句柄。 */
        fun open(reader: IsoImageReader): IsoBlurayVfs? {
            if (!UdfNative.available) {
                runCatching { reader.close() }
                return null
            }
            val vfs = IsoBlurayVfs(reader)
            if (vfs.engine != 0L) return vfs
            runCatching { vfs.close() }
            return null
        }
    }
}
