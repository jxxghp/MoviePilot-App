package com.moviepilot.media.bluray

/** 蓝光播放列表中的单条内嵌流描述（音轨或字幕），语言来自 MPLS 的 STN 表。 */
data class BlurayStreamTrack(
    val pid: Int,
    val language: String,
    val formatLabel: String,
    val channelLabel: String,
) {
    /** 播放器轨道菜单展示文案，如「日语 · DTS-HD MA · 5.1」。 */
    val displayLabel: String
        get() = listOf(languageLabel(language), formatLabel, channelLabel)
            .filter { it.isNotBlank() }
            .joinToString(" · ")
}

/** 蓝光播放列表中的单个播放项，clipName 对应 `BDMV/STREAM/<clipName>.m2ts`。 */
data class BlurayPlayitem(
    val clipName: String,
    val durationSeconds: Double,
    val audioTracks: List<BlurayStreamTrack> = emptyList(),
    val subtitleTracks: List<BlurayStreamTrack> = emptyList(),
)

/** 解析后的蓝光播放列表。 */
data class BlurayPlaylist(
    val fileName: String,
    val playitems: List<BlurayPlayitem>,
) {
    val totalDurationSeconds: Double
        get() = playitems.sumOf { it.durationSeconds }

    /** 主电影通常取时长最长的播放项，兼容一个播放列表包含多个片段的情况。 */
    val longestPlayitem: BlurayPlayitem?
        get() = playitems.maxByOrNull { it.durationSeconds }
}

/**
 * 极简 MPLS 解析器：
 * - 读取播放项的 clip 名称与 in/out 时间，用于挑选主电影；
 * - 扫描 STN 表拿到音轨/字幕的 PID、语言、格式与声道，补齐 m2ts 内缺失的元数据；
 * - 不处理多角度、无缝分支和子路径，主电影场景足够。
 */
object BlurayPlaylistParser {
    private const val HEADER_SIZE = 20
    private const val PLAYLIST_MAGIC = "MPLS"
    private const val PLAYITEM_FIXED_SIZE = 20
    private const val TICKS_PER_SECOND = 45_000.0
    private const val STN_HEADER_SIZE = 16

    fun parse(fileName: String, bytes: ByteArray): BlurayPlaylist? {
        if (bytes.size < HEADER_SIZE) return null
        if (String(bytes, 0, 4, Charsets.US_ASCII) != PLAYLIST_MAGIC) return null
        val playlistStart = readUInt32(bytes, 8)
        if (playlistStart < HEADER_SIZE || playlistStart + 10 > bytes.size) return null
        val playitemCount = readUInt16(bytes, playlistStart + 6)
        if (playitemCount <= 0) return null

        var offset = playlistStart + 10
        val items = ArrayList<BlurayPlayitem>(playitemCount)
        for (index in 0 until playitemCount) {
            if (offset + 2 > bytes.size) break
            val itemLength = readUInt16(bytes, offset)
            val start = offset + 2
            if (itemLength < PLAYITEM_FIXED_SIZE || start + PLAYITEM_FIXED_SIZE > bytes.size) break
            val itemEnd = (start + itemLength).coerceAtMost(bytes.size)
            val clipName = String(bytes, start, 5, Charsets.US_ASCII).trim()
            val codec = String(bytes, start + 5, 4, Charsets.US_ASCII)
            if (codec.equals("M2TS", ignoreCase = true) && clipName.isNotEmpty() &&
                clipName.all { it.isDigit() }
            ) {
                val inTime = readUInt32(bytes, start + 12)
                val outTime = readUInt32(bytes, start + 16)
                val ticks = (outTime.toLong() - inTime.toLong()).coerceAtLeast(0L)
                val stn = findStnTable(bytes, start + PLAYITEM_FIXED_SIZE, itemEnd)
                items += BlurayPlayitem(
                    clipName = clipName,
                    durationSeconds = ticks / TICKS_PER_SECOND,
                    audioTracks = stn?.audio.orEmpty(),
                    subtitleTracks = stn?.subtitles.orEmpty(),
                )
            }
            offset = start + itemLength
        }
        return if (items.isEmpty()) null else BlurayPlaylist(fileName, items)
    }

    /**
     * 主电影选择：优先按 STREAM 里对应 m2ts 的实际文件大小，再按最长单片段。
     *
     * 只靠时长会被「大量短片段拼成的菜单播放列表」骗到；主电影通常是整张盘最大的 m2ts。
     *
     * @param playlists 已解析的全部播放列表
     * @param clipSizes clipName（不含扩展名）到文件字节数的映射，缺失时退回时长判断
     */
    fun pickMainPlaylist(
        playlists: List<BlurayPlaylist>,
        clipSizes: Map<String, Long> = emptyMap(),
    ): BlurayPlaylist? {
        if (playlists.isEmpty()) return null
        fun clipSize(playlist: BlurayPlaylist): Long =
            playlist.longestPlayitem?.let { clipSizes[it.clipName] ?: 0L } ?: 0L
        if (clipSizes.isNotEmpty()) {
            val bySize = playlists.maxWithOrNull(
                compareBy<BlurayPlaylist> { clipSize(it) }
                    .thenBy { it.longestPlayitem?.durationSeconds ?: 0.0 },
            )
            if (bySize != null && clipSize(bySize) > 0L) return bySize
        }
        return playlists.maxByOrNull { it.longestPlayitem?.durationSeconds ?: 0.0 }
    }

    private data class StnTable(
        val audio: List<BlurayStreamTrack>,
        val subtitles: List<BlurayStreamTrack>,
    )

    /**
     * 在播放项范围内扫描 STN 表头。不同发行工具在 still_mode 之后可能多出保留字节，
     * 因此按「长度 + 保留位 + 合法计数」定位，而不是依赖固定偏移。
     */
    private fun findStnTable(bytes: ByteArray, from: Int, itemEnd: Int): StnTable? {
        val limit = (itemEnd - STN_HEADER_SIZE).coerceAtMost(bytes.size - STN_HEADER_SIZE)
        for (position in from..limit) {
            val length = readUInt16(bytes, position)
            if (bytes[position + 2].toInt() != 0 || bytes[position + 3].toInt() != 0) continue
            val numVideo = bytes[position + 4].toInt() and 0xFF
            val numAudio = bytes[position + 5].toInt() and 0xFF
            val numPg = bytes[position + 6].toInt() and 0xFF
            val numIg = bytes[position + 7].toInt() and 0xFF
            val numSecondaryAudio = bytes[position + 8].toInt() and 0xFF
            val numSecondaryVideo = bytes[position + 9].toInt() and 0xFF
            val numPipPg = bytes[position + 10].toInt() and 0xFF
            if (numVideo !in 1..2 || numAudio !in 1..32 || numPg > 64 || numIg > 64) continue
            if (numSecondaryAudio > 4 || numSecondaryVideo > 4 || numPipPg > 4) continue
            if (position + 2 + length > bytes.size + 2) continue
            parseStn(
                body = bytes,
                start = position + STN_HEADER_SIZE,
                itemEnd = itemEnd,
                numVideo = numVideo,
                numAudio = numAudio,
                numPg = numPg,
            )?.let { return it }
        }
        return null
    }

    private fun parseStn(
        body: ByteArray,
        start: Int,
        itemEnd: Int,
        numVideo: Int,
        numAudio: Int,
        numPg: Int,
    ): StnTable? {
        var cursor = start
        return runCatching {
            repeat(numVideo) {
                val entryLength = body[cursor].toInt() and 0xFF
                cursor += 1 + entryLength
                val attrLength = body[cursor].toInt() and 0xFF
                cursor += 1 + attrLength
            }
            val audio = ArrayList<BlurayStreamTrack>(numAudio)
            repeat(numAudio) {
                val entryLength = body[cursor].toInt() and 0xFF
                val pid = readUInt16(body, cursor + 2)
                cursor += 1 + entryLength
                val attrLength = body[cursor].toInt() and 0xFF
                val attr = cursor + 1
                val format = body[attr].toInt() and 0xFF
                val flags = if (attrLength >= 2) body[attr + 1].toInt() and 0xFF else 0
                val language = if (attrLength >= 5) {
                    String(body, attr + 2, 3, Charsets.US_ASCII)
                } else {
                    ""
                }
                audio += BlurayStreamTrack(
                    pid = pid,
                    language = language.trim(),
                    formatLabel = audioFormatLabel(format),
                    channelLabel = channelLabel((flags shr 4) and 0x0F),
                )
                cursor += 1 + attrLength
            }
            val subtitles = ArrayList<BlurayStreamTrack>(numPg)
            repeat(numPg) {
                val entryLength = body[cursor].toInt() and 0xFF
                val pid = readUInt16(body, cursor + 2)
                cursor += 1 + entryLength
                val attrLength = body[cursor].toInt() and 0xFF
                val attr = cursor + 1
                val language = if (attrLength >= 4) {
                    String(body, attr + 1, 3, Charsets.US_ASCII)
                } else {
                    ""
                }
                subtitles += BlurayStreamTrack(
                    pid = pid,
                    language = language.trim(),
                    formatLabel = "PGS",
                    channelLabel = "",
                )
                cursor += 1 + attrLength
            }
            if (cursor > itemEnd) null else StnTable(audio, subtitles)
        }.getOrNull()
    }

    private fun audioFormatLabel(format: Int): String = when (format) {
        0x80 -> "LPCM"
        0x81 -> "AC3"
        0x82 -> "DTS"
        0x83 -> "TrueHD"
        0x84 -> "EAC3"
        0x85 -> "DTS-HD"
        0x86 -> "DTS-HD MA"
        else -> ""
    }

    private fun channelLabel(layout: Int): String = when (layout) {
        1 -> "单声道"
        2, 3 -> "2.0"
        4 -> "3.0"
        5 -> "4.0"
        6 -> "5.1"
        7 -> "6.1"
        8 -> "7.1"
        else -> ""
    }

    private fun readUInt16(bytes: ByteArray, offset: Int): Int =
        ((bytes[offset].toInt() and 0xFF) shl 8) or
            (bytes[offset + 1].toInt() and 0xFF)

    private fun readUInt32(bytes: ByteArray, offset: Int): Int =
        ((bytes[offset].toInt() and 0xFF) shl 24) or
            ((bytes[offset + 1].toInt() and 0xFF) shl 16) or
            ((bytes[offset + 2].toInt() and 0xFF) shl 8) or
            (bytes[offset + 3].toInt() and 0xFF)
}

/** ISO-639 语言代码转中文，未知代码原样显示。 */
private fun languageLabel(code: String): String = when (code.trim().lowercase()) {
    "jpn", "ja" -> "日语"
    "zho", "chi", "zh", "cmn", "chs", "cht" -> "中文"
    "eng", "en" -> "英语"
    "kor", "ko" -> "韩语"
    "yue" -> "粤语"
    "fra", "fre", "fr" -> "法语"
    "deu", "ger", "de" -> "德语"
    "spa", "es" -> "西班牙语"
    "ita", "it" -> "意大利语"
    "rus", "ru" -> "俄语"
    "por", "pt" -> "葡萄牙语"
    "tha", "th" -> "泰语"
    "und", "" -> ""
    else -> code.trim().uppercase()
}
