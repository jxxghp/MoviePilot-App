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
    /** 主角度剪裁范围，单位为 45 kHz 时钟，保留原始精度。 */
    val inTicks: Long = 0L,
    val outTicks: Long = inTicks + (durationSeconds * 45_000).toLong(),
    val connectionCondition: Int = 0,
    val angleCount: Int = 1,
)

/** 解析后的蓝光播放列表。 */
data class BlurayPlaylist(
    val fileName: String,
    val playitems: List<BlurayPlayitem>,
) {
    val totalDurationSeconds: Double
        get() = playitems.sumOf { it.durationSeconds }

    /** 代表片段只用于生成轨道标签和匹配外部字幕，实际播放使用完整标题。 */
    val longestPlayitem: BlurayPlayitem?
        get() = playitems.maxByOrNull { it.durationSeconds }
}

/** 解析主路径的剪裁与轨道元数据。角度表不进入主路径，实际分支与包边界由 libbluray 读取。 */
object BlurayPlaylistParser {
    private const val HEADER_SIZE = 20
    private const val PLAYITEM_TIMES_END = 20
    private const val PLAYITEM_FIXED_SIZE = 32
    private const val TICKS_PER_SECOND = 45_000.0
    private const val STN_HEADER_SIZE = 16

    /** 按列表与各播放项声明的范围解包，损坏的列表不得退化为只播放开头。 */
    fun parse(fileName: String, bytes: ByteArray): BlurayPlaylist? {
        if (bytes.size < HEADER_SIZE || String(bytes, 0, 4, Charsets.US_ASCII) != "MPLS") return null
        val playlistStart = readUInt32(bytes, 8)
        if (playlistStart !in HEADER_SIZE..bytes.size - 10) return null
        val length = readUInt32(bytes, playlistStart)
        if (length !in 6..bytes.size - playlistStart - 4) return null
        val end = playlistStart + 4 + length
        val count = readUInt16(bytes, playlistStart + 6)
        var offset = playlistStart + 10
        if (count !in 1..(end - offset) / (PLAYITEM_TIMES_END + 2)) return null
        val items = ArrayList<BlurayPlayitem>(count)
        repeat(count) {
            if (end - offset < 2) return null
            val itemLength = readUInt16(bytes, offset)
            val start = offset + 2
            if (itemLength !in PLAYITEM_TIMES_END..end - start) return null
            val itemEnd = start + itemLength
            val clipName = clipIdentifier(bytes, start) ?: return null
            val flags = readUInt16(bytes, start + 9)
            val inTime = readUInt32(bytes, start + 12).toLong() and 0xffffffffL
            val outTime = readUInt32(bytes, start + 16).toLong() and 0xffffffffL
            if (outTime <= inTime) return null
            var stnStart = start + PLAYITEM_FIXED_SIZE
            var angleCount = 1
            if (flags and 0x10 != 0) {
                if (stnStart + 2 > itemEnd) return null
                angleCount = bytes[stnStart].toInt() and 0xff
                stnStart += 2
                if (angleCount !in 1..9 || (angleCount - 1) * 10 > itemEnd - stnStart) return null
                repeat(angleCount - 1) {
                    clipIdentifier(bytes, stnStart) ?: return null
                    stnStart += 10
                }
            }
            val stn = findStnTable(bytes, stnStart, itemEnd)
            items += BlurayPlayitem(
                clipName = clipName,
                durationSeconds = (outTime - inTime) / TICKS_PER_SECOND,
                audioTracks = stn?.audio.orEmpty(),
                subtitleTracks = stn?.subtitles.orEmpty(),
                inTicks = inTime,
                outTicks = outTime,
                connectionCondition = flags and 0xf,
                angleCount = angleCount,
            )
            offset = itemEnd
        }
        return BlurayPlaylist(fileName, items)
    }

    /** 只接受五位十进制 M2TS 编号，拒绝路径分隔符与空格。 */
    private fun clipIdentifier(bytes: ByteArray, start: Int): String? {
        val name = String(bytes, start, 5, Charsets.US_ASCII)
        return name.takeIf {
            it.all { digit -> digit in '0'..'9' } &&
                String(bytes, start + 5, 4, Charsets.US_ASCII).equals("M2TS", ignoreCase = true)
        }
    }

    /** 按完整剪裁时长选择正片，重复循环同一段的菜单只计一次；同长时参考不重复片段的大小。 */
    fun pickMainPlaylist(
        playlists: List<BlurayPlaylist>,
        clipSizes: Map<String, Long> = emptyMap(),
    ): BlurayPlaylist? = playlists.filter { it.playitems.isNotEmpty() }.maxWithOrNull(
        compareBy<BlurayPlaylist> { playlist ->
            playlist.playitems.distinctBy { Triple(it.clipName, it.inTicks, it.outTicks) }
                .sumOf { it.outTicks - it.inTicks }
        }.thenBy { playlist ->
            playlist.playitems.distinctBy { it.clipName }.sumOf { clipSizes[it.clipName] ?: 0L }
        },
    )

    /** 当前主路径的音轨与图形字幕。 */
    private data class StnTable(
        val audio: List<BlurayStreamTrack>,
        val subtitles: List<BlurayStreamTrack>,
    )

    /**
     * 在播放项范围内扫描 STN 表头。不同发行工具在 still_mode 之后可能多出保留字节，
     * 因此按「长度 + 保留位 + 合法计数」定位，而不是依赖固定偏移。
     */
    private fun findStnTable(bytes: ByteArray, from: Int, itemEnd: Int): StnTable? {
        val limit = minOf(itemEnd - STN_HEADER_SIZE, from + 4)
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
            if (numVideo !in 1..2 || numAudio > 32 || numPg > 64 || numIg > 64) continue
            if (numSecondaryAudio > 4 || numSecondaryVideo > 4 || numPipPg > 4) continue
            if (length !in STN_HEADER_SIZE - 2..itemEnd - position - 2) continue
            parseStn(
                body = bytes,
                start = position + STN_HEADER_SIZE,
                itemEnd = position + 2 + length,
                numVideo = numVideo,
                numAudio = numAudio,
                numPg = numPg,
            )?.let { return it }
        }
        return null
    }

    /** 每条流的条目和属性都必须完全位于当前 STN 中。 */
    private fun parseStn(
        body: ByteArray,
        start: Int,
        itemEnd: Int,
        numVideo: Int,
        numAudio: Int,
        numPg: Int,
    ): StnTable? {
        var cursor = start
        /** 截取单个长度前缀字段，读取不会越过 STN 表尾。 */
        fun field(): ByteArray? {
            if (cursor >= itemEnd) return null
            val size = body[cursor++].toInt() and 0xff
            if (size > itemEnd - cursor) return null
            val start = cursor
            cursor += size
            return body.copyOfRange(start, cursor)
        }
        repeat(numVideo) {
            field() ?: return null
            field() ?: return null
        }
        val audio = ArrayList<BlurayStreamTrack>(numAudio)
        val subtitles = ArrayList<BlurayStreamTrack>(numPg)
        repeat(numAudio + numPg) { index ->
            val entry = field() ?: return null
            val attr = field() ?: return null
            if (entry.size < 3 || attr.isEmpty()) return null
            if (entry[0].toInt() != 1) return@repeat
            val pid = readUInt16(entry, 1)
            if (index < numAudio) {
                val flags = attr.getOrNull(1)?.toInt() ?: 0
                audio += BlurayStreamTrack(
                    pid, if (attr.size >= 5) String(attr, 2, 3, Charsets.US_ASCII).trim() else "",
                    audioFormatLabel(attr[0].toInt() and 0xff), channelLabel((flags shr 4) and 0xf),
                )
            } else {
                subtitles += BlurayStreamTrack(
                    pid, if (attr.size >= 4) String(attr, 1, 3, Charsets.US_ASCII).trim() else "", "PGS", "",
                )
            }
        }
        return StnTable(audio, subtitles)
    }

    /** 解析蓝光音频编码编号。 */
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

    /** 将声道布局映射为播放面板文案。 */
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

    /** 按大端字节序读取无符号短整数。 */
    private fun readUInt16(bytes: ByteArray, offset: Int): Int =
        ((bytes[offset].toInt() and 0xFF) shl 8) or
            (bytes[offset + 1].toInt() and 0xFF)

    /** 按大端字节序读取四字节原始位，时钟值由调用方扩为无符号长整数。 */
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
