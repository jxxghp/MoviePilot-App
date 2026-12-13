package com.moviepilot.media.playinfo

import androidx.annotation.DrawableRes

/** 源片 HDR 类型：决定标题徽章与 HDR 分组取值，播放中实时刷新。 */
enum class PlaybackHdrType(val label: String) {
    SDR("SDR"),
    HDR10("HDR10"),
    HDR10_PLUS("HDR10+"),
    HLG("HLG"),
    DOLBY_VISION("杜比视界"),
}

/**
 * 播放信息单行：标签固定、值可空。
 *
 * 值缺失时渲染为占位符而不是隐藏整行，双栏行位因此保持稳定，开关面板时不会跳行。
 */
data class InfoRow(
    val label: String,
    val value: String?,
) {
    val display: String
        get() = value?.takeIf { it.isNotBlank() } ?: "—"
}

/** 徽章渲染样式：原版图形标 / 文字胶囊 / 关闭。 */
enum class PlaybackBadgeStyle {
    IMAGE,
    TEXT,
    OFF,
}

/** 一次播放会话的信息快照，UI 只认这个结构，不关心来源是 Media3、mpv 还是蓝光解析层。 */
data class PlaybackInfoSnapshot(
    val headerSubtitle: String = "",
    val fileName: String? = null,
    val hdrType: PlaybackHdrType = PlaybackHdrType.SDR,
    val videoRows: List<InfoRow> = emptyList(),
    @DrawableRes val hdrBadges: List<Int> = emptyList(),
    val audioRows: List<InfoRow> = emptyList(),
    @DrawableRes val audioBadges: List<Int> = emptyList(),
    val channelCount: Int? = null,
    val channelLayout: String? = null,
    val realtimeRows: List<InfoRow> = emptyList(),
    val blurayRows: List<InfoRow> = emptyList(),
    val systemRows: List<InfoRow> = emptyList(),
    val showChannelDiagram: Boolean = true,
) {
    /** 设置页里用示例数据预览时，保证每段都有内容。 */
    companion object {
        val Empty = PlaybackInfoSnapshot()
    }
}

/** 按设置里的显示分组裁剪快照；未启用的分组连同徽章与声道图一起隐藏。 */
fun PlaybackInfoSnapshot.applyingSections(enabled: Set<String>): PlaybackInfoSnapshot {
    val showVideo = "video" in enabled
    val showHdr = "hdr" in enabled
    val showAudio = "audio" in enabled
    val hdrLabels = setOf("色彩", "母版亮度", "MaxCLL/FALL")
    return copy(
        videoRows = when {
            !showVideo -> emptyList()
            !showHdr -> videoRows.filterNot { it.label in hdrLabels }
            else -> videoRows
        },
        hdrBadges = if (showVideo && showHdr) hdrBadges else emptyList(),
        audioRows = if (showAudio) audioRows else emptyList(),
        audioBadges = if (showAudio) audioBadges else emptyList(),
        channelCount = if (showAudio) channelCount else null,
        channelLayout = if (showAudio) channelLayout else null,
        showChannelDiagram = showAudio && showChannelDiagram,
        realtimeRows = if ("realtime" in enabled) realtimeRows else emptyList(),
        blurayRows = if ("bluray" in enabled) blurayRows else emptyList(),
        systemRows = if ("system" in enabled) systemRows else emptyList(),
        fileName = if ("file" in enabled) fileName else null,
    )
}
