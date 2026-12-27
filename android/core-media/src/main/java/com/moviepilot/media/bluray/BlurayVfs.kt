package com.moviepilot.media.bluray

/**
 * App 端蓝光 VFS：libbluray 的所有文件/目录读取都回调到这里。
 *
 * 实现方可以是本机 SMB，也可以是服务端的原始文件 HTTP Range 接口；
 * 解析与菜单逻辑始终在 App 内完成。
 */
interface BlurayVfs {
    /** 打开相对盘根的文件，返回非 0 token；失败返回 0。 */
    fun openFile(path: String): Long

    /** 从当前偏移读取最多 [size] 字节到 [buffer]，返回实际字节数，EOF 返回 0。 */
    fun readFile(handle: Long, buffer: ByteArray, size: Int): Int

    /** origin 与 libc 的 SEEK_SET/SEEK_CUR/SEEK_END 一致，返回新偏移。 */
    fun seekFile(handle: Long, offset: Long, origin: Int): Long

    /** 返回当前偏移。 */
    fun tellFile(handle: Long): Long

    fun closeFile(handle: Long)

    /** 打开相对盘根的目录，返回非 0 token；失败返回 0。 */
    fun openDir(path: String): Long

    /** 返回下一个目录项名称；没有更多返回 null。 */
    fun readDir(handle: Long): String?

    fun closeDir(handle: Long)

    /** 释放 VFS 自身持有的资源。 */
    fun close()

    /**
     * 可选优化：并行预取目录下的小文件（如 BDMV/PLAYLIST 里的 MPLS）。
     * 本机 SMB 使用默认空实现；HTTP 存储用它把串行 Range 请求变成并行下载。
     */
    fun prefetchSmallFiles(path: String, maxBytes: Long = 512 * 1024, concurrency: Int = 16) {}

    /**
     * 可选优化：直接从已预取的 PLAYLIST 原始字节解析标题列表，
     * 跳过 libbluray 逐标题解析（网络存储上这一步可能几十秒）。
     */
    fun rawTitleList(): List<BlurayPlaylist>? = null
}

/** 仅实际存在的 BD-J 对象或 Java 归档可作为结构兜底，空目录也会出现在 HDMV 光盘上。 */
fun hasBdjFiles(vfs: BlurayVfs): Boolean {
    return sequenceOf("BDMV/BDJO" to ".bdjo", "BDMV/JAR" to ".jar").any { (path, suffix) ->
        val directory = vfs.openDir(path)
        if (directory == 0L) return@any false
        try {
            generateSequence { vfs.readDir(directory) }.any match@{ name ->
                if (!name.endsWith(suffix, ignoreCase = true)) return@match false
                val file = vfs.openFile("$path/$name")
                if (file == 0L) return@match false
                vfs.closeFile(file)
                true
            }
        } finally {
            vfs.closeDir(directory)
        }
    }
}

/**
 * libbluray 打开光盘时会探测 AACS 加密信息。
 * 这些文件不存在也不需要读取，直接视为缺失，避免服务端对不存在的文件报 500。
 */
internal fun isAacsProbePath(path: String): Boolean {
    val cleaned = path.trim().trim('/')
    return cleaned.equals("AACS", ignoreCase = true) || cleaned.startsWith("AACS/", ignoreCase = true)
}

/** 原生层回调：叠加层整帧、蓝光事件与错误。 */
class BlurayCallback(
    private val onOverlayFrame: (plane: Int, width: Int, height: Int, pixels: IntArray?) -> Unit,
    private val onEngineEvent: (event: Int, param: Int) -> Unit,
    private val onEngineError: (String) -> Unit,
) {
    fun onOverlay(plane: Int, width: Int, height: Int, pixels: IntArray?) =
        onOverlayFrame(plane, width, height, pixels)

    fun onEvent(event: Int, param: Int) = onEngineEvent(event, param)

    fun onError(message: String) = onEngineError(message)
}

/** libbluray 事件常量（与 bluray.h 对齐，避免 Kotlin 侧散落魔法数字）。 */
object BlurayEvent {    const val ERROR = 1
    const val TITLE = 5
    const val PLAYLIST = 6
    const val PLAYITEM = 7
    const val END_OF_TITLE = 10
    /** 当前音频流序号（1..32，0xff 表示无）。 */
    const val AUDIO_STREAM = 11
    /** 当前 PG/字幕流序号（1..255，0xfff 表示无）。 */
    const val PG_TEXTST_STREAM = 13
    /** PG/字幕开关（0 关闭，1 开启）。 */
    const val PG_TEXTST = 17
    const val PLAYLIST_STOP = 22
    const val MENU = 30
    const val POPUP = 29
}

/** Blu-ray 虚拟键值（与 keys.h 对齐）。 */
object BlurayKey {
    const val ROOT_MENU = 10
    const val POPUP = 11
    const val UP = 12
    const val DOWN = 13
    const val LEFT = 14
    const val RIGHT = 15
    const val ENTER = 16
    const val RED = 403
    const val GREEN = 404
    const val YELLOW = 405
    const val BLUE = 406
}

/** libbluray JNI 入口，支持 arm64-v8a、armeabi-v7a 和 x86_64。 */
object BlurayNative {
    val available: Boolean = runCatching {
        System.loadLibrary("blurayjni")
        nativeAvailable() == 1
    }.getOrDefault(false)

    /** 菜单需要 libbluray，ISO 镜像还需要能够读取 UDF。 */
    fun supportsMenu(isIso: Boolean): Boolean = available && (!isIso || UdfNative.available)

    fun create(vfs: BlurayVfs, callback: BlurayCallback): Long = nativeCreate(vfs, callback)

    fun open(handle: Long): Boolean = nativeOpen(handle) == 1

    /** 碟片菜单类型摘要（HDMV/BD-J、标题数量），用于 App 内诊断展示。 */
    fun discSummary(handle: Long): String? = nativeDiscSummary(handle)

    /** BD-J 判定位掩码：bit0 bdj_detected、bit1 有 BD-J 标题、bit2 First Play、bit3 Top Menu、bit4 无菜单支持。 */
    fun discBdjMask(handle: Long): Int = nativeDiscBdjMask(handle)

    fun titleCount(handle: Long): Int = nativeTitleCount(handle)

    /** 按需解析全部标题（网络存储上可能很慢，只在原生标题列表兜底时调用）。 */
    fun ensureTitles(handle: Long): Int = nativeEnsureTitles(handle)

    fun titleClip(handle: Long, index: Int): String? = nativeTitleClip(handle, index)

    fun titleDurationMs(handle: Long, index: Int): Long = nativeTitleDurationMs(handle, index)

    fun titlePlaylist(handle: Long, index: Int): Int = nativeTitlePlaylist(handle, index)

    fun playlistClip(handle: Long, playlist: Int): String? = nativePlaylistClip(handle, playlist)

    fun playlistDurationMs(handle: Long, playlist: Int): Long =
        nativePlaylistDurationMs(handle, playlist)

    /** 选择正片并返回列表编号、毫秒时长、总字节数、主播放列表号和章节位置。 */
    internal fun selectMainPlaylist(handle: Long, playlist: Int?): LongArray? =
        nativeSelectMainPlaylist(handle, playlist ?: -1)

    /** 相邻单轨 AC-3 的候选拼接点，每三个值依次为字节偏移、90 kHz PTS 和音轨 PID。 */
    fun audioJoins(handle: Long, playlist: Int): LongArray =
        if (available) nativeAudioJoins(handle, playlist) ?: longArrayOf() else longArrayOf()

    /** 从所选正片列表的连续字节位置读取，保留各片段的播放顺序。 */
    internal fun readPlaylistAt(handle: Long, offset: Long, buffer: ByteArray, length: Int): Int =
        nativeReadPlaylistAt(handle, offset, buffer, length)

    /** 读取指定片段在播放列表里的章节；返回 (片段内起始毫秒, 章节名)，无章节或失败返回空。 */
    fun playlistChapters(handle: Long, playlist: Int, clipName: String): List<Pair<Long, String>> {
        val raw = nativePlaylistChapters(handle, playlist) ?: return emptyList()
        return raw.mapNotNull { entry ->
            val first = entry.indexOf('|')
            val second = entry.indexOf('|', first + 1)
            if (first <= 0 || second <= first) return@mapNotNull null
            if (!entry.substring(0, first).equals(clipName, ignoreCase = true)) return@mapNotNull null
            val start = entry.substring(first + 1, second).toLongOrNull() ?: return@mapNotNull null
            if (start < 0L) return@mapNotNull null
            start to entry.substring(second + 1)
        }.sortedBy { it.first }
    }

    fun startMenu(handle: Long): Boolean = nativeStartMenu(handle) == 1

    fun pump(handle: Long): Int = nativePump(handle)

    /** 让 libbluray 的读位置跟播放器对齐（90kHz），正片呼出 POPUP 菜单前使用。 */
    fun seek(handle: Long, pts90k: Long): Long = nativeSeek(handle, pts90k)

    fun sendKey(handle: Long, key: Int) = nativeSendKey(handle, key)

    fun close(handle: Long) = nativeClose(handle)

    private external fun nativeAvailable(): Int
    private external fun nativeCreate(vfs: BlurayVfs, callback: BlurayCallback): Long
    private external fun nativeOpen(handle: Long): Int
    private external fun nativeDiscSummary(handle: Long): String?
    private external fun nativeDiscBdjMask(handle: Long): Int
    private external fun nativeTitleCount(handle: Long): Int
    private external fun nativeEnsureTitles(handle: Long): Int
    private external fun nativeTitleClip(handle: Long, index: Int): String?
    private external fun nativeTitleDurationMs(handle: Long, index: Int): Long
    private external fun nativeTitlePlaylist(handle: Long, index: Int): Int
    private external fun nativePlaylistClip(handle: Long, playlist: Int): String?
    private external fun nativePlaylistDurationMs(handle: Long, playlist: Int): Long
    /** 按指定的列表编号选择标题，传入 -1 时选取正片。 */
    private external fun nativeSelectMainPlaylist(handle: Long, playlist: Int): LongArray?
    /** 读取主角度的音频衔接信息，无有效列表时返回空。 */
    private external fun nativeAudioJoins(handle: Long, playlist: Int): LongArray?
    private external fun nativeReadPlaylistAt(handle: Long, offset: Long, output: ByteArray, length: Int): Int
    private external fun nativePlaylistChapters(handle: Long, playlist: Int): Array<String>?
    private external fun nativeStartMenu(handle: Long): Int
    private external fun nativePump(handle: Long): Int
    private external fun nativeSeek(handle: Long, pts90k: Long): Long
    private external fun nativeSendKey(handle: Long, key: Int)
    private external fun nativeClose(handle: Long)
}
