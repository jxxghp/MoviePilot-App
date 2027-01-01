package com.moviepilot.media.engine

import android.graphics.Bitmap
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.text.Cue
import androidx.media3.common.util.Consumer
import androidx.media3.common.util.ParsableByteArray
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.extractor.text.CuesWithTiming
import androidx.media3.extractor.text.SimpleSubtitleDecoder
import androidx.media3.extractor.text.Subtitle
import androidx.media3.extractor.text.SubtitleParser
import java.io.ByteArrayOutputStream
import java.util.zip.Inflater
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 完整蓝光规范（HDMV PGS）多对象、跨 Display Set 状态保持字幕解析器：
 * - 修复 Media3 内置 `PgsParser` 仅保留最后一个 `ODS (0x15)` 对象并在每个 `END (0x80)` 清空缓存的缺陷
 *   （该缺陷会导致如《阿凡达》开头「二十世纪福克斯影业」等双对象拼接/特效 PGS 字幕被截断只剩半截）；
 * - 完整维护 Epoch 生命周期内的多调色板表（`PDS 0x14`）、多对象及多分片 RLE 缓存（`ODS 0x15`）
 *   与全量组合对象列表（`PCS 0x16`，含坐标与裁剪区域），仅在 `Epoch Start (0x80)` 或 seek 时重置；
 * - 将同一视觉区域内的多对象像素级精准合成至紧凑包围盒 `Bitmap`，无缝拼接宽幅特效与双语字幕，
 *   同时让顶部/底部远距注释保持独立轻量 `Cue`，避免分配整屏透明大图。
 */
@OptIn(UnstableApi::class)
internal class BlurayPgsSubtitleParser : SubtitleParser {

    /** 单个已解码 RLE 的 PGS 调色板索引位图（保留索引以支持 Palette-Update 淡入淡出动画）。 */
    internal class PgsBitmapObject(
        val width: Int,
        val height: Int,
        val indices: ByteArray,
    )

    /** 多分片 `ODS` 拼接缓冲区。 */
    private class PendingOds(
        val width: Int,
        val height: Int,
        val expectedLength: Int,
        val stream: ByteArrayOutputStream,
    )

    /** `PCS (0x16)` 中声明的单个显示组合对象。 */
    internal data class CompositionObject(
        val objectId: Int,
        val windowId: Int,
        val x: Int,
        val y: Int,
        val cropped: Boolean,
        val cropX: Int = 0,
        val cropY: Int = 0,
        val cropW: Int = 0,
        val cropH: Int = 0,
    )

    /** 合成前经过裁剪与边界校验的可绘制图层（纯 JVM 可测）。 */
    internal data class ResolvedLayer(
        val dstX: Int,
        val dstY: Int,
        val srcX: Int,
        val srcY: Int,
        val width: Int,
        val height: Int,
        val obj: PgsBitmapObject,
    )

    private val buffer = ParsableByteArray()
    private val inflatedBuffer = ParsableByteArray()
    private var inflater: Inflater? = null

    private var planeWidth: Int = 1920
    private var planeHeight: Int = 1080
    private var activePaletteId: Int = 0
    private val palettes = HashMap<Int, IntArray>()
    private val objects = HashMap<Int, PgsBitmapObject>()
    private val pendingOds = HashMap<Int, PendingOds>()
    private var activeComposition = emptyList<CompositionObject>()

    override fun getCueReplacementBehavior(): Int = Format.CUE_REPLACEMENT_BEHAVIOR_REPLACE

    override fun reset() {
        palettes.clear()
        objects.clear()
        pendingOds.clear()
        activeComposition = emptyList()
        activePaletteId = 0
    }

    override fun parse(
        data: ByteArray,
        offset: Int,
        length: Int,
        outputOptions: SubtitleParser.OutputOptions,
        output: Consumer<CuesWithTiming>,
    ) {
        buffer.reset(data, offset + length)
        buffer.position = offset
        val inf = inflater ?: Inflater().also { inflater = it }
        if (Util.maybeInflate(buffer, inflatedBuffer, inf)) {
            buffer.reset(inflatedBuffer.data, inflatedBuffer.limit())
        }

        if (isSupFramed(buffer)) {
            parseSupStream(buffer, output)
            return
        }

        var emittedCues: List<Cue>? = null
        while (buffer.bytesLeft() >= 3) {
            val sectionType = buffer.readUnsignedByte()
            val sectionLength = buffer.readUnsignedShort()
            val nextSectionPos = buffer.position + sectionLength
            if (nextSectionPos > buffer.limit()) {
                buffer.position = buffer.limit()
                break
            }
            when (sectionType) {
                SEGMENT_PCS -> parsePcs(buffer, sectionLength)
                SEGMENT_PDS -> parsePds(buffer, sectionLength)
                SEGMENT_ODS -> parseOds(buffer, sectionLength)
                SEGMENT_END -> emittedCues = buildDisplaySetCues()
            }
            buffer.position = nextSectionPos
        }

        output.accept(
            CuesWithTiming(
                emittedCues ?: emptyList(),
                C.TIME_UNSET,
                C.TIME_UNSET,
            ),
        )
    }

    /** 已按外挂 `.sup` 时间戳解封装的定时 Display Set（供测试与定时分发复用）。 */
    internal data class TimedSupDisplaySet(
        val startTimeUs: Long,
        val durationUs: Long,
        val layers: List<List<ResolvedLayer>>,
        val paletteSnapshot: IntArray,
    )

    /** 检测外挂 `.sup` 文件帧头（`PG` 魔数 `0x50 0x47` + 4 字节 PTS + 4 字节 DTS + 1 字节类型 + 2 字节长度）。 */
    internal fun isSupFramed(data: ParsableByteArray): Boolean {
        val pos = data.position
        if (data.bytesLeft() < SUP_HEADER_BYTES) return false
        val raw = data.data
        return raw[pos] == SUP_MAGIC_P && raw[pos + 1] == SUP_MAGIC_G
    }

    /**
     * 解封装完整外挂 `.sup` 文件，按各 Display Set 的 90kHz PTS 时间戳计算起止时长与合并图层。
     */
    internal fun parseSupTimedDisplaySets(data: ParsableByteArray): List<TimedSupDisplaySet> {
        data class RawSet(val startTimeUs: Long, val layers: List<List<ResolvedLayer>>, val palette: IntArray)
        val rawSets = ArrayList<RawSet>()
        var currentSetPtsUs = C.TIME_UNSET

        while (data.bytesLeft() >= SUP_HEADER_BYTES) {
            val pos = data.position
            val raw = data.data
            if (raw[pos] != SUP_MAGIC_P || raw[pos + 1] != SUP_MAGIC_G) {
                data.skipBytes(1)
                continue
            }
            data.skipBytes(2) // "PG"
            val pts90k = data.readUnsignedInt()
            data.skipBytes(4) // DTS (90kHz)
            val sectionType = data.readUnsignedByte()
            val sectionLength = data.readUnsignedShort()
            val nextSectionPos = data.position + sectionLength
            if (nextSectionPos > data.limit()) {
                data.position = data.limit()
                break
            }
            val ptsUs = (pts90k * 1_000L) / 90L
            if (sectionType == SEGMENT_PCS || currentSetPtsUs == C.TIME_UNSET) {
                currentSetPtsUs = ptsUs
            }
            when (sectionType) {
                SEGMENT_PCS -> parsePcs(data, sectionLength)
                SEGMENT_PDS -> parsePds(data, sectionLength)
                SEGMENT_ODS -> parseOds(data, sectionLength)
                SEGMENT_END -> {
                    val palette = palettes[activePaletteId]?.copyOf() ?: IntArray(256)
                    val clusters = resolveLayerClusters()
                    rawSets += RawSet(currentSetPtsUs, clusters, palette)
                    currentSetPtsUs = C.TIME_UNSET
                }
            }
            data.position = nextSectionPos
        }

        return rawSets.mapIndexed { idx, cur ->
            val nextStartUs = rawSets.getOrNull(idx + 1)?.startTimeUs
            val durationUs = if (nextStartUs != null && nextStartUs > cur.startTimeUs) {
                nextStartUs - cur.startTimeUs
            } else {
                C.TIME_UNSET
            }
            TimedSupDisplaySet(cur.startTimeUs, durationUs, cur.layers, cur.palette)
        }
    }

    /**
     * 解封装完整外挂 `.sup` 文件并按各 Display Set 的 PTS/持续时长依次分发给 Media3。
     */
    private fun parseSupStream(
        data: ParsableByteArray,
        output: Consumer<CuesWithTiming>,
    ) {
        val timedSets = parseSupTimedDisplaySets(data)
        if (timedSets.isEmpty()) {
            output.accept(CuesWithTiming(emptyList(), C.TIME_UNSET, C.TIME_UNSET))
            return
        }
        for (set in timedSets) {
            val cues = buildCuesFromClusters(set.layers, set.paletteSnapshot)
            output.accept(CuesWithTiming(cues, set.startTimeUs, set.durationUs))
        }
    }

    /** 将给定图层集群与调色板快照渲染为 Media3 位图 `Cue` 列表。 */
    private fun buildCuesFromClusters(
        clusters: List<List<ResolvedLayer>>,
        palette: IntArray,
    ): List<Cue> {
        if (clusters.isEmpty() || planeWidth <= 0 || planeHeight <= 0) return emptyList()
        val cues = ArrayList<Cue>(clusters.size)
        for (cluster in clusters) {
            var minX = Int.MAX_VALUE
            var minY = Int.MAX_VALUE
            var maxX = Int.MIN_VALUE
            var maxY = Int.MIN_VALUE
            for (layer in cluster) {
                minX = minOf(minX, layer.dstX)
                minY = minOf(minY, layer.dstY)
                maxX = maxOf(maxX, layer.dstX + layer.width)
                maxY = maxOf(maxY, layer.dstY + layer.height)
            }
            val cw = (maxX - minX).coerceAtLeast(1)
            val ch = (maxY - minY).coerceAtLeast(1)
            val pixels = compositeClusterPixels(cluster, palette, minX, minY, cw, ch)
            val bitmap = Bitmap.createBitmap(pixels, cw, ch, Bitmap.Config.ARGB_8888)
            cues += Cue.Builder()
                .setBitmap(bitmap)
                .setPosition(minX.toFloat() / planeWidth.toFloat())
                .setPositionAnchor(Cue.ANCHOR_TYPE_START)
                .setLine(minY.toFloat() / planeHeight.toFloat(), Cue.LINE_TYPE_FRACTION)
                .setLineAnchor(Cue.ANCHOR_TYPE_START)
                .setSize(cw.toFloat() / planeWidth.toFloat())
                .setBitmapHeight(ch.toFloat() / planeHeight.toFloat())
                .build()
        }
        return cues
    }

    /** 解析 `PCS (0x16)`：视频平面尺寸、Epoch 状态、激活调色板及全部组合对象列表。 */
    internal fun parsePcs(data: ParsableByteArray, length: Int) {
        if (length < 11) return
        val endPos = data.position + length
        val w = data.readUnsignedShort()
        val h = data.readUnsignedShort()
        if (w > 0 && h > 0) {
            planeWidth = w
            planeHeight = h
        }
        data.skipBytes(3) // frameRate (1) + compositionNumber (2)
        val compositionState = data.readUnsignedByte()
        if (compositionState == COMPOSITION_STATE_EPOCH_START) {
            palettes.clear()
            objects.clear()
            pendingOds.clear()
        }
        data.skipBytes(1) // paletteUpdateFlag
        activePaletteId = data.readUnsignedByte()
        val objectCount = data.readUnsignedByte()
        val list = ArrayList<CompositionObject>(objectCount)
        for (i in 0 until objectCount) {
            if (data.position + 8 > endPos) break
            val objectId = data.readUnsignedShort()
            val windowId = data.readUnsignedByte()
            val flags = data.readUnsignedByte()
            val x = data.readUnsignedShort()
            val y = data.readUnsignedShort()
            val cropped = (flags and 0x80) != 0
            if (cropped && data.position + 8 <= endPos) {
                val cx = data.readUnsignedShort()
                val cy = data.readUnsignedShort()
                val cw = data.readUnsignedShort()
                val ch = data.readUnsignedShort()
                list += CompositionObject(objectId, windowId, x, y, true, cx, cy, cw, ch)
            } else {
                list += CompositionObject(objectId, windowId, x, y, false)
            }
        }
        activeComposition = list
    }

    /** 解析 `PDS (0x14)`：按 `paletteId` 更新 256 色 ARGB 调色板（BT.709 / BT.601）。 */
    internal fun parsePds(data: ParsableByteArray, length: Int) {
        if (length < 2) return
        val paletteId = data.readUnsignedByte()
        data.skipBytes(1) // paletteVersion
        val palette = palettes.getOrPut(paletteId) { IntArray(256) }
        val entryCount = (length - 2) / 5
        val isHd = planeHeight >= 720
        for (i in 0 until entryCount) {
            val id = data.readUnsignedByte()
            val y = data.readUnsignedByte()
            val cr = data.readUnsignedByte()
            val cb = data.readUnsignedByte()
            val a = data.readUnsignedByte()
            palette[id] = ycbcrToArgb(y, cr, cb, a, isHd)
        }
    }

    /** 解析 `ODS (0x15)`：支持单分片与跨段多分片拼接，再执行标准蓝光 RLE 解码。 */
    internal fun parseOds(data: ParsableByteArray, length: Int) {
        if (length < 4) return
        val objectId = data.readUnsignedShort()
        data.skipBytes(1) // version
        val seqFlag = data.readUnsignedByte()
        val isFirst = (seqFlag and 0x80) != 0
        val isLast = (seqFlag and 0x40) != 0
        var remaining = length - 4

        val builder = if (isFirst) {
            if (remaining < 7) return
            val dataLen = data.readUnsignedInt24()
            val width = data.readUnsignedShort()
            val height = data.readUnsignedShort()
            remaining -= 7
            val expectedRle = (dataLen - 4).coerceAtLeast(0)
            PendingOds(width, height, expectedRle, ByteArrayOutputStream(expectedRle.coerceIn(64, 512 * 1024))).also {
                pendingOds[objectId] = it
            }
        } else {
            pendingOds[objectId] ?: return
        }

        if (remaining > 0) {
            val chunk = ByteArray(remaining)
            data.readBytes(chunk, 0, remaining)
            builder.stream.write(chunk)
        }

        if (isLast || (builder.expectedLength > 0 && builder.stream.size() >= builder.expectedLength)) {
            pendingOds.remove(objectId)
            if (builder.width in 1..4096 && builder.height in 1..4096) {
                val decoded = decodeRle(builder.stream.toByteArray(), builder.width, builder.height)
                objects[objectId] = PgsBitmapObject(builder.width, builder.height, decoded)
            }
        }
    }

    /** 解析当前 Display Set 的有效图层并按垂直邻近度聚类，返回用于渲染的包围盒集群（纯 JVM 可测）。 */
    internal fun resolveLayerClusters(): List<List<ResolvedLayer>> {
        if (activeComposition.isEmpty() || planeWidth <= 0 || planeHeight <= 0) return emptyList()
        val resolved = ArrayList<ResolvedLayer>(activeComposition.size)
        for (comp in activeComposition) {
            val obj = objects[comp.objectId] ?: continue
            val srcX = if (comp.cropped) comp.cropX.coerceIn(0, obj.width) else 0
            val srcY = if (comp.cropped) comp.cropY.coerceIn(0, obj.height) else 0
            val rawW = if (comp.cropped) comp.cropW else obj.width
            val rawH = if (comp.cropped) comp.cropH else obj.height
            val w = minOf(rawW, obj.width - srcX).coerceAtMost(planeWidth - comp.x)
            val h = minOf(rawH, obj.height - srcY).coerceAtMost(planeHeight - comp.y)
            if (w <= 0 || h <= 0 || comp.x < 0 || comp.y < 0) continue
            resolved += ResolvedLayer(comp.x, comp.y, srcX, srcY, w, h, obj)
        }
        if (resolved.isEmpty()) return emptyList()

        // 垂直距离小于画面 1/3 的对象归入同一包围盒（如水平拼接的片头大字或双语两行字幕），
        // 顶部注释与底部对白则拆成两个独立轻量 Cue，不浪费整屏显存。
        val threshold = planeHeight / 3
        val clusters = mutableListOf<MutableList<ResolvedLayer>>()
        for (layer in resolved) {
            val target = clusters.firstOrNull { cluster ->
                cluster.any { other -> abs(other.dstY - layer.dstY) <= threshold }
            }
            if (target != null) {
                target += layer
            } else {
                clusters += mutableListOf(layer)
            }
        }
        return clusters
    }

    /** 将全部图层集群合成 ARGB 位图并输出精确坐标的 Media3 `Cue` 列表。 */
    private fun buildDisplaySetCues(): List<Cue> {
        val palette = palettes[activePaletteId] ?: return emptyList()
        val clusters = resolveLayerClusters()
        if (clusters.isEmpty()) return emptyList()

        val cues = ArrayList<Cue>(clusters.size)
        for (cluster in clusters) {
            val minX = cluster.minOf { it.dstX }.coerceIn(0, planeWidth - 1)
            val minY = cluster.minOf { it.dstY }.coerceIn(0, planeHeight - 1)
            val maxX = cluster.maxOf { it.dstX + it.width }.coerceIn(minX + 1, planeWidth)
            val maxY = cluster.maxOf { it.dstY + it.height }.coerceIn(minY + 1, planeHeight)
            val boxW = maxX - minX
            val boxH = maxY - minY
            if (boxW <= 0 || boxH <= 0) continue

            val argb = compositeClusterPixels(cluster, palette, minX, minY, boxW, boxH)
            val bitmap = Bitmap.createBitmap(argb, boxW, boxH, Bitmap.Config.ARGB_8888)
            cues += Cue.Builder()
                .setBitmap(bitmap)
                .setPosition(minX.toFloat() / planeWidth)
                .setPositionAnchor(Cue.ANCHOR_TYPE_START)
                .setLine(minY.toFloat() / planeHeight, Cue.LINE_TYPE_FRACTION)
                .setLineAnchor(Cue.ANCHOR_TYPE_START)
                .setSize(boxW.toFloat() / planeWidth)
                .setBitmapHeight(boxH.toFloat() / planeHeight)
                .build()
        }
        return cues
    }

    companion object {
        private const val SEGMENT_PDS = 0x14
        private const val SEGMENT_ODS = 0x15
        private const val SEGMENT_PCS = 0x16
        private const val SEGMENT_END = 0x80
        private const val COMPOSITION_STATE_EPOCH_START = 0x80

        /** 合成单个集群内所有对象至紧凑 ARGB 缓冲（跳过全透明像素，防止多对象互相擦除）。 */
        internal fun compositeClusterPixels(
            cluster: List<ResolvedLayer>,
            palette: IntArray,
            minX: Int,
            minY: Int,
            boxW: Int,
            boxH: Int,
        ): IntArray {
            val argb = IntArray(boxW * boxH)
            for (layer in cluster) {
                val idxData = layer.obj.indices
                val objW = layer.obj.width
                val baseDstX = layer.dstX - minX
                val baseDstY = layer.dstY - minY
                for (row in 0 until layer.height) {
                    val srcRowOff = (layer.srcY + row) * objW + layer.srcX
                    val dstRowOff = (baseDstY + row) * boxW + baseDstX
                    for (col in 0 until layer.width) {
                        val color = palette[idxData[srcRowOff + col].toInt() and 0xFF]
                        if ((color ushr 24) != 0) {
                            argb[dstRowOff + col] = color
                        }
                    }
                }
            }
            return argb
        }

        /** 标准蓝光 PGS RLE 解码器，输出 `width * height` 调色板索引数组。 */
        internal fun decodeRle(rle: ByteArray, width: Int, height: Int): ByteArray {
            val total = width * height
            val out = ByteArray(total)
            var src = 0
            var x = 0
            var y = 0
            while (src < rle.size && y < height) {
                val b = rle[src++].toInt() and 0xFF
                if (b != 0) {
                    if (x < width) {
                        out[y * width + x] = b.toByte()
                        x++
                    }
                } else {
                    if (src >= rle.size) break
                    val flag = rle[src++].toInt() and 0xFF
                    if (flag == 0) {
                        // 行结束（EOL）
                        x = 0
                        y++
                    } else {
                        val isLong = (flag and 0x40) != 0
                        val isColored = (flag and 0x80) != 0
                        val runLen = if (isLong) {
                            if (src >= rle.size) break
                            ((flag and 0x3F) shl 8) or (rle[src++].toInt() and 0xFF)
                        } else {
                            flag and 0x3F
                        }
                        val color = if (isColored) {
                            if (src >= rle.size) break
                            rle[src++]
                        } else {
                            0
                        }
                        val endX = minOf(x + runLen, width)
                        if (color.toInt() != 0 && endX > x) {
                            out.fill(color, y * width + x, y * width + endX)
                        }
                        x = endX
                    }
                }
            }
            return out
        }

        private const val SUP_HEADER_BYTES = 13
        private const val SUP_MAGIC_P: Byte = 0x50
        private const val SUP_MAGIC_G: Byte = 0x47

        /** YCbCr (BT.709 / BT.601 有限范围) 转 ARGB 颜色值。 */
        internal fun ycbcrToArgb(y: Int, cr: Int, cb: Int, a: Int, isHd: Boolean): Int {
            if (a == 0) return 0
            val yVal = 1.16438356 * (y - 16)
            val crOff = cr - 128
            val cbOff = cb - 128
            val r: Int
            val g: Int
            val b: Int
            if (isHd) {
                r = (yVal + 1.79274107 * crOff).roundToInt().coerceIn(0, 255)
                g = (yVal - 0.21324861 * cbOff - 0.53290933 * crOff).roundToInt().coerceIn(0, 255)
                b = (yVal + 2.11240179 * cbOff).roundToInt().coerceIn(0, 255)
            } else {
                r = (yVal + 1.59602678 * crOff).roundToInt().coerceIn(0, 255)
                g = (yVal - 0.39176229 * cbOff - 0.81296765 * crOff).roundToInt().coerceIn(0, 255)
                b = (yVal + 2.01723214 * cbOff).roundToInt().coerceIn(0, 255)
            }
            return (a shl 24) or (r shl 16) or (g shl 8) or b
        }
    }
}

/** 供 Media3 `TextRenderer` 直接消费的多对象 PGS 字幕解码器。 */
@OptIn(UnstableApi::class)
internal class BlurayPgsSubtitleDecoder : SimpleSubtitleDecoder("BlurayPgsSubtitleDecoder") {
    private val parser = BlurayPgsSubtitleParser()

    override fun decode(data: ByteArray, length: Int, reset: Boolean): Subtitle {
        if (reset) parser.reset()
        return parser.parseToLegacySubtitle(data, 0, length)
    }
}
