package com.moviepilot.media.engine

/** MPV 音轨与字幕信息。 */
data class EngineTrackItem(
    val id: String,
    val label: String,
    val language: String?,
    val isSelected: Boolean,
    /** 原始 codec 标识（如 `ass`、`hdmv_pgs_subtitle`），用于判断字幕是否位图。 */
    val codec: String = "",
    val commentary: Boolean = false,
    val forced: Boolean = false,
    /** 容器或编码层声明的默认轨道标记。 */
    val isDefault: Boolean = false,
)

/** 同一会话换线路或回退解码器时，手选的轨道用途优先于起播参数。 */
internal class ReloadTrackSelection(disabled: Boolean) {
    var subtitlesDisabled = disabled
        private set
    var audio: EngineTrackItem? = null
        private set
    var subtitle: EngineTrackItem? = null
        private set

    /** 保存用户手选的音轨信息。 */
    fun chooseAudio(track: EngineTrackItem) {
        audio = track
    }

    /** 切换内封、外挂或关闭状态后丢弃旧选择。 */
    fun chooseSubtitle(track: EngineTrackItem?, disabled: Boolean) {
        subtitlesDisabled = disabled
        subtitle = if (disabled) null else track
    }

    /** 同一文件优先精确轨道标签，转码重排后再按语言与用途选择。 */
    fun restore(tracks: List<EngineTrackItem>, isAudio: Boolean): EngineTrackItem? {
        val selected = (if (isAudio) audio else subtitle) ?: return null
        val compatible = tracks.filter {
            it.commentary == selected.commentary && it.forced == selected.forced &&
                it.language == selected.language && it.label == selected.label
        }
        return compatible.firstOrNull { it.id == selected.id } ?: compatible.firstOrNull()
            ?: com.moviepilot.media.PlaybackTrackPreference.match(
                tracks, selected.language, if (isAudio) selected.commentary else selected.forced, isAudio,
            )
    }
}
