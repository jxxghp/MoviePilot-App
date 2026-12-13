package com.moviepilot.media.playinfo

import android.graphics.BitmapFactory
import androidx.annotation.DrawableRes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.moviepilot.media.R
import kotlin.math.roundToInt

/**
 * 编解码 / HDR 徽章与声道布局图。
 *
 * 资产来源：`script.tinyppi`（AGPL-3.0）`resources/skins/Default/media` 下的
 * `codecs/` 与 `channels/495x298/`。Dolby、DTS、IMAX、Auro 图形为对应商标，
 * 这里只做格式识别，不改色、不改形；声道示意图允许整体着色。
 */

/** 音频编码名归一：去掉 `-`、`.`、空格等分隔符，便于匹配 mpv / Media3 / Emby 的不同写法。 */
private fun normalizeCodec(codec: String?): String =
    codec.orEmpty().lowercase().filter { it.isLetterOrDigit() }

/** 按编码名与空间音频信息选择音频徽章。 */
@DrawableRes
fun audioBadgeRes(
    codec: String?,
    atmos: Boolean = false,
    dtsx: Boolean = false,
    auro3d: Boolean = false,
    imax: Boolean = false,
): Int? {
    val key = normalizeCodec(codec)
    if (key.isBlank()) return null
    // 带后缀的完整名优先：truehdatmos / eac3ddpatmos / dtshdmax。
    if (key.contains("truehd")) return if (atmos) R.drawable.dolby_truehd_atmos else R.drawable.dolby_truehd
    if (key.contains("eac3") || key.contains("ddp")) {
        return if (atmos) R.drawable.dolby_digital_plus_atmos else R.drawable.dolby_digital_plus
    }
    if (key.contains("ac3") || key.contains("dolbydigital")) return R.drawable.dolby_digital
    if (key.contains("dts")) {
        if (auro3d) return R.drawable.auro3d
        if (imax) return R.drawable.imax
        if (dtsx) return R.drawable.dtsx
        if (key.contains("hra")) return R.drawable.dts_hd_hra
        if (key.contains("ma") || key.contains("dtshd")) return R.drawable.dts_hd_ma
        if (key.contains("9624")) return R.drawable.dts_96_24
        if (key.contains("express")) return R.drawable.dts_express
        if (key.contains("es")) return R.drawable.dts_es
        return R.drawable.dts
    }
    if (key.contains("aac")) return R.drawable.aac
    if (key.contains("flac")) return R.drawable.flac
    if (key.contains("opus")) return R.drawable.opus
    if (key.contains("vorbis")) return R.drawable.vorbis
    if (key.contains("pcm") || key.contains("lpcm")) return R.drawable.pcm
    if (key.startsWith("mp1")) return R.drawable.mp1
    if (key.startsWith("mp2")) return R.drawable.mp2
    if (key.startsWith("mp3")) return R.drawable.mp3
    return null
}

/** 按 HDR 类型选择视频徽章；IMAX 片源换用带 IMAX 的组合标。 */
@DrawableRes
fun hdrBadgeRes(type: PlaybackHdrType, imax: Boolean = false): Int? = when (type) {
    PlaybackHdrType.DOLBY_VISION -> if (imax) R.drawable.dolby_vision_imax else R.drawable.dolby_vision
    PlaybackHdrType.HDR10_PLUS -> if (imax) R.drawable.hdr10plus_imax else R.drawable.hdr10plus
    PlaybackHdrType.HDR10 -> if (imax) R.drawable.hdr10_imax else R.drawable.hdr10
    PlaybackHdrType.HLG -> R.drawable.hlg
    PlaybackHdrType.SDR -> R.drawable.sdr
}

/**
 * 按声道数优先、布局字符串兜底选择声道示意图。
 *
 * 先看数量：6 声道就是 5.1，别再被 “5.1.2” 之类的输出布局带跑；
 * 只有 8 声道这种 7.1 / 5.1.2 都可能的档位，才用布局字符串区分。
 */
@DrawableRes
fun channelLayoutRes(channels: Int?, layout: String?): Int? {
    val key = layout.orEmpty().lowercase()
    when (channels) {
        1 -> return R.drawable.ch_1_0
        2 -> return R.drawable.ch_2_0
        3 -> return R.drawable.ch_2_1
        4 -> return R.drawable.ch_3_1
        5 -> return R.drawable.ch_4_1
        6 -> return R.drawable.ch_5_1
        7 -> return R.drawable.ch_6_1
        8 -> return if (key.contains("5.1.2") || key.contains("5.1.4")) {
            R.drawable.ch_5_1_2
        } else {
            R.drawable.ch_7_1
        }
        9, 11 -> return R.drawable.ch_6_1
        10, 12 -> return R.drawable.ch_7_1_2
    }
    when {
        key.contains("7.1.2") || key.contains("7.1.4") -> return R.drawable.ch_7_1_2
        key.contains("5.1.2") || key.contains("5.1.4") -> return R.drawable.ch_5_1_2
        key.contains("6.1") -> return R.drawable.ch_6_1
        key.contains("7.1") -> return R.drawable.ch_7_1
        key.contains("5.1") -> return R.drawable.ch_5_1
        key.contains("4.1") -> return R.drawable.ch_4_1
        key.contains("3.1") -> return R.drawable.ch_3_1
        key.contains("2.1") -> return R.drawable.ch_2_1
        key.contains("2.0") || key.contains("stereo") || key.contains("flfr") -> return R.drawable.ch_2_0
        key.contains("1.0") || key.contains("mono") -> return R.drawable.ch_1_0
    }
    return null
}

/** 单枚徽章：按原始长宽比等比缩放，高度由调用方给定。 */
@Composable
fun CodecBadge(
    @DrawableRes resId: Int,
    modifier: Modifier = Modifier,
) {
    Image(
        painter = painterResource(resId),
        contentDescription = null,
        modifier = modifier,
        contentScale = ContentScale.Fit,
    )
}

/**
 * 声道布局图：官方全套图当暗底，当前布局叠亮色。
 *
 * 暗底固定用 7.1.2 的原图（包含全部音箱位置），亮色只画当前片源实际使用的布局，
 * 这样「没用到的位置」仍然可见但变暗，图形结构保持和原版资产一致。
 */
@Composable
fun ChannelLayoutDiagram(
    channels: Int?,
    layout: String?,
    accent: Color,
    modifier: Modifier = Modifier,
) {
    val brightRes = channelLayoutRes(channels, layout) ?: return
    val resources = LocalContext.current.resources
    val dimImage = remember {
        BitmapFactory.decodeResource(resources, R.drawable.ch_7_1_2).asImageBitmap()
    }
    val brightImage = remember(brightRes) {
        BitmapFactory.decodeResource(resources, brightRes).asImageBitmap()
    }
    Canvas(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(Color.Black.copy(alpha = 0.32f))
            .border(1.dp, accent.copy(alpha = 0.18f), RoundedCornerShape(8.dp))
            .padding(6.dp),
    ) {
        val dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt())
        drawImage(
            image = dimImage,
            srcSize = IntSize(dimImage.width, dimImage.height),
            dstSize = dstSize,
            colorFilter = ColorFilter.tint(Color.White.copy(alpha = 0.26f)),
        )
        drawImage(
            image = brightImage,
            srcSize = IntSize(brightImage.width, brightImage.height),
            dstSize = dstSize,
            colorFilter = ColorFilter.tint(accent),
        )
    }
}

/** 文字胶囊模式下使用的徽章文案；未知资源返回空串由调用方忽略。 */
fun badgeLabel(@DrawableRes resId: Int): String = when (resId) {
    R.drawable.dolby_vision -> "杜比视界"
    R.drawable.dolby_vision_imax -> "杜比视界 IMAX"
    R.drawable.hdr10 -> "HDR10"
    R.drawable.hdr10_imax -> "HDR10 IMAX"
    R.drawable.hdr10plus -> "HDR10+"
    R.drawable.hdr10plus_imax -> "HDR10+ IMAX"
    R.drawable.hlg -> "HLG"
    R.drawable.sdr -> "SDR"
    R.drawable.dolby_truehd_atmos -> "TrueHD Atmos"
    R.drawable.dolby_truehd -> "TrueHD"
    R.drawable.dolby_digital_plus_atmos -> "DD+ Atmos"
    R.drawable.dolby_digital_plus -> "DD+"
    R.drawable.dolby_digital -> "DD"
    R.drawable.dtsx -> "DTS:X"
    R.drawable.dts_hd_ma -> "DTS-HD MA"
    R.drawable.dts_hd_hra -> "DTS-HD HRA"
    R.drawable.dts_96_24 -> "DTS 96/24"
    R.drawable.dts_es -> "DTS-ES"
    R.drawable.dts_express -> "DTS Express"
    R.drawable.dts -> "DTS"
    R.drawable.auro3d -> "Auro-3D"
    R.drawable.imax -> "IMAX"
    R.drawable.aac -> "AAC"
    R.drawable.flac -> "FLAC"
    R.drawable.opus -> "Opus"
    R.drawable.vorbis -> "Vorbis"
    R.drawable.pcm -> "PCM"
    R.drawable.mp1 -> "MP1"
    R.drawable.mp2 -> "MP2"
    R.drawable.mp3 -> "MP3"
    else -> ""
}

/** 设置页预览用的示例快照：杜比视界 + TrueHD Atmos 7.1.2 + 蓝光。 */
fun demoPlaybackInfoSnapshot(): PlaybackInfoSnapshot = PlaybackInfoSnapshot(
    headerSubtitle = "MoviePilot · 蓝光原盘 · MPV 内核",
    fileName = "Dune.Part.Two.2024.2160p.UHD.BluRay.REMUX.DV.HDR.TrueHD.7.1.Atmos.mkv",
    hdrType = PlaybackHdrType.DOLBY_VISION,
    videoRows = listOf(
        InfoRow("显示模式", "MATROSKA"),
        InfoRow("分辨率", "3840×2160"),
        InfoRow("编码", "HEVC"),
        InfoRow("像素格式", "yuv420p10"),
        InfoRow("位深度", "10 bit"),
        InfoRow("帧率", "23.976 fps"),
        InfoRow("码率", "68.42 Mbps"),
        InfoRow("宽高比", "16:9"),
        InfoRow("色彩", "BT.2020 / PQ"),
        InfoRow("母版亮度", "1000 / 0.005"),
        InfoRow("MaxCLL/FALL", "1000 / 400"),
        InfoRow("解码器", "mediacodec"),
        InfoRow("播放时间", "00:42:13 / 02:46:02"),
    ),
    hdrBadges = listOfNotNull(hdrBadgeRes(PlaybackHdrType.DOLBY_VISION)),
    audioRows = listOf(
        InfoRow("编码", "truehd"),
        InfoRow("声道", "5.1 (6 ch)"),
        InfoRow("对象", "Atmos"),
        InfoRow("采样率", "48 kHz"),
        InfoRow("位深", "24 bit"),
        InfoRow("码率", "3.28 Mbps"),
        InfoRow("语言", "中文"),
        InfoRow("标题", "TrueHD Atmos 5.1"),
        InfoRow("字幕", "2 条"),
    ),
    audioBadges = listOfNotNull(audioBadgeRes("truehd", atmos = true)),
    channelCount = 6,
    channelLayout = "5.1",
    realtimeRows = listOf(
        InfoRow("丢帧", "0"),
        InfoRow("缓冲", "12.4 s"),
        InfoRow("实时码率", "71.05 Mbps"),
    ),
    blurayRows = listOf(
        InfoRow("主标题", "00800.mpls"),
        InfoRow("章节", "16 个"),
        InfoRow("音轨", "3 条"),
    ),
    systemRows = listOf(
        InfoRow("热状态", "正常"),
        InfoRow("内存", "412 MB"),
        InfoRow("设备 HDR", "HDR10 / HLG / DV"),
    ),
)
