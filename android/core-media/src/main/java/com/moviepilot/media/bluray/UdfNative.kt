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

    /**
     * 与 `udf_jni.c` 逐块校验逻辑保持一致的纯函数区段汇总器（便于纯 JVM 回归测试验证非单调块搬迁）。
     * 遇到稀疏块（LBA == 0）或碎片区段超过 `maxExtents` 时返回 `null`，调用方回落至标准 UDF 读取路径。
     */
    internal fun collectVerifiedExtents(
        fileSizeBytes: Long,
        blockSize: Int = 2048,
        maxExtents: Int = 64,
        lbaAt: (Int) -> Long,
    ): List<Pair<Long, Long>>? {
        if (fileSizeBytes <= 0L || blockSize <= 0) return null
        val totalBlocks = ((fileSizeBytes + blockSize - 1L) / blockSize).toInt()
        if (totalBlocks <= 0) return null
        val out = ArrayList<Pair<Long, Long>>()
        var remaining = fileSizeBytes
        var runStartLba = lbaAt(0)
        if (runStartLba <= 0L) return null
        var prevLba = runStartLba
        var runBlocks = 1L

        for (block in 1 until totalBlocks) {
            val lba = lbaAt(block)
            if (lba <= 0L) return null
            if (lba == prevLba + 1L) {
                prevLba = lba
                runBlocks++
            } else {
                if (out.size >= maxExtents) return null
                val runBytes = minOf(runBlocks * blockSize.toLong(), remaining)
                out += (runStartLba * blockSize.toLong()) to runBytes
                remaining -= runBytes
                runStartLba = lba
                prevLba = lba
                runBlocks = 1L
            }
        }
        if (out.size >= maxExtents) return null
        val lastBytes = minOf(runBlocks * blockSize.toLong(), remaining)
        out += (runStartLba * blockSize.toLong()) to lastBytes
        remaining -= lastBytes
        return if (remaining == 0L && out.isNotEmpty()) out else null
    }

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
