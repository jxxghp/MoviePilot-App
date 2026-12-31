package com.moviepilot.media.bluray

/** libudfread 的 JNI 入口，支持 arm64-v8a、armeabi-v7a 和 x86_64。 */
object UdfNative {
    val available: Boolean = runCatching {
        System.loadLibrary("blurayjni")
        nativeAvailable() == 1
    }.getOrDefault(false)

    fun open(reader: IsoImageReader): Long = nativeOpen(reader, reader.sizeBytes)

    fun close(handle: Long) = nativeClose(handle)

    fun openDir(handle: Long, path: String): Long = nativeOpenDir(handle, path)

    /** 返回 "类型|名称"，类型 1 为目录、0 为文件；null 表示枚举结束。 */
    fun readDir(handle: Long, dirToken: Long): String? = nativeReadDir(handle, dirToken)

    fun closeDir(handle: Long, dirToken: Long) = nativeCloseDir(handle, dirToken)

    fun openFile(handle: Long, path: String): Long = nativeOpenFile(handle, path)

    fun readFile(handle: Long, fileToken: Long, buffer: ByteArray, size: Int): Int =
        nativeReadFile(handle, fileToken, buffer, size)

    fun seekFile(handle: Long, fileToken: Long, offset: Long, origin: Int): Long =
        nativeSeekFile(handle, fileToken, offset, origin)

    fun tellFile(handle: Long, fileToken: Long): Long = nativeTellFile(handle, fileToken)

    fun fileSize(handle: Long, fileToken: Long): Long = nativeFileSize(handle, fileToken)

    /** 文件在镜像内的首个起始字节偏移；无法确定时返回 -1。 */
    fun fileOffset(handle: Long, fileToken: Long): Long = nativeFileOffset(handle, fileToken)

    /** 文件在镜像内的连续物理区段表 `[offset0, length0, ...]`；无法连续映射时返回 null。 */
    fun fileExtents(handle: Long, fileToken: Long): LongArray? = nativeFileExtents(handle, fileToken)

    fun closeFile(handle: Long, fileToken: Long) = nativeCloseFile(handle, fileToken)

    private external fun nativeAvailable(): Int
    private external fun nativeOpen(reader: IsoImageReader, sizeBytes: Long): Long
    private external fun nativeClose(handle: Long)
    private external fun nativeOpenDir(handle: Long, path: String): Long
    private external fun nativeReadDir(handle: Long, dirToken: Long): String?
    private external fun nativeCloseDir(handle: Long, dirToken: Long)
    private external fun nativeOpenFile(handle: Long, path: String): Long
    private external fun nativeReadFile(handle: Long, fileToken: Long, buffer: ByteArray, size: Int): Int
    private external fun nativeSeekFile(handle: Long, fileToken: Long, offset: Long, origin: Int): Long
    private external fun nativeTellFile(handle: Long, fileToken: Long): Long
    private external fun nativeFileSize(handle: Long, fileToken: Long): Long
    private external fun nativeFileOffset(handle: Long, fileToken: Long): Long
    private external fun nativeFileExtents(handle: Long, fileToken: Long): LongArray?
    private external fun nativeCloseFile(handle: Long, fileToken: Long)
}
