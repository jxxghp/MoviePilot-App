package com.moviepilot.media.engine

/** MPV 音轨与字幕信息。 */
data class EngineTrackItem(
    val id: String,
    val label: String,
    val language: String?,
    val isSelected: Boolean,
    /** 原始 codec 标识（如 `ass`、`hdmv_pgs_subtitle`），用于判断字幕是否位图。 */
    val codec: String = "",
)
