package com.moviepilot.feature.media

import com.moviepilot.media.ChineseSubtitleMatcher
import com.moviepilot.media.manualPlaybackOnly
import com.moviepilot.rustbridge.MediaServerSourceDto
import com.moviepilot.rustbridge.MediaServerStreamTrackDto

/**
 * 单条媒体服务器条目的播前版本、音轨与字幕预选快照。
 *
 * `subtitleIndex < 0` 表示用户主动关闭字幕；非负值表示对应媒体源字幕轨列表的序号。
 */
data class PrePlayTrackSelection(
    val mediaSourceId: String,
    val audioOrdinal: Int = 0,
    val subtitleIndex: Int = 0,
)

/**
 * 面向起播请求的已解析版本与轨道参数，严格绑定至对应目标条目。
 */
data class ResolvedPrePlayPlayback(
    val source: MediaServerSourceDto,
    val mediaSourceId: String?,
    val preferredAudioIndex: Int?,
    val preferredAudioLang: String?,
    val preferredSubtitleId: String?,
    val preferredSubtitleLang: String?,
    val disableSubtitles: Boolean,
    val audioCommentary: Boolean? = null,
    val subtitleForced: Boolean? = null,
)

/**
 * 媒体服务器详情页播前多版本与音轨/字幕选择状态：
 * 按 `itemId` 独立缓存媒体源列表与用户已选版本，既支持电影/单集自身 `mediaSources`，
 * 也支持剧集/分季页预加载分集多版本，消除单值 `previewedEpisodeId` 竞态并避免不同分集间串传 `media_source_id`。
 */
data class MediaServerPrePlayState(
    val ownItemId: String? = null,
    val ownSources: List<MediaServerSourceDto> = emptyList(),
    val previewedEpisodeId: String? = null,
    val episodeSourcesById: Map<String, List<MediaServerSourceDto>> = emptyMap(),
    val selectionsByItemId: Map<String, PrePlayTrackSelection> = emptyMap(),
    val userConfirmedVersionItemIds: Set<String> = emptySet(),
    val manualAudioItems: Set<String> = emptySet(),
    val manualSubtitleItems: Set<String> = emptySet(),
) {
    /** 当前播前选择卡归属条目 ID（自带媒体源时为条目自身，否则为当前预览分集）。 */
    val activeOwnerItemId: String?
        get() = if (ownSources.isNotEmpty()) ownItemId else previewedEpisodeId

    /** 当前播前选择卡展示的候选版本列表。 */
    val activeSources: List<MediaServerSourceDto>
        get() = if (ownSources.isNotEmpty()) {
            ownSources
        } else {
            previewedEpisodeId?.let { episodeSourcesById[it] }.orEmpty()
        }

    /** 当前活跃媒体源在 `activeSources` 中的索引。 */
    val activeSourceIndex: Int
        get() {
            val sources = activeSources
            if (sources.isEmpty()) return 0
            val ownerId = activeOwnerItemId ?: return 0
            val selectedId = selectionsByItemId[ownerId]?.mediaSourceId
            return if (!selectedId.isNullOrBlank()) {
                sources.indexOfFirst { it.id == selectedId }.takeIf { it >= 0 } ?: 0
            } else {
                0
            }
        }

    /** 当前活跃媒体源对象。 */
    val activeSource: MediaServerSourceDto?
        get() = activeSources.getOrNull(activeSourceIndex)

    /** 当前活跃条目的轨道选择快照。 */
    val activeSelection: PrePlayTrackSelection?
        get() = activeOwnerItemId?.let { selectionsByItemId[it] }

    /** 返回指定条目已缓存的媒体源列表；未缓存时返回 null。 */
    fun cachedSources(itemId: String): List<MediaServerSourceDto>? {
        if (ownSources.isNotEmpty() && itemId == ownItemId) return ownSources
        return episodeSourcesById[itemId]
    }

    /** 写入主详情条目的媒体源；若同条目已有有效版本选择则保留，否则按播放偏好初始化默认轨。 */
    fun withDetail(
        itemId: String,
        mediaSources: List<MediaServerSourceDto>,
        preferChineseSub: Boolean,
    ): MediaServerPrePlayState {
        val nextSelections = if (mediaSources.isNotEmpty()) {
            reconcileSelections(selectionsByItemId, itemId, mediaSources, preferChineseSub)
        } else {
            selectionsByItemId
        }
        return copy(
            ownItemId = itemId,
            ownSources = mediaSources,
            selectionsByItemId = nextSelections,
        )
    }

    /** 切换当前预览分集 ID（如切换季或选中另一集），保留其他分集缓存的版本选择。 */
    fun withPreviewedEpisodeId(episodeId: String?): MediaServerPrePlayState =
        copy(previewedEpisodeId = episodeId)

    /** 写入指定分集的完整媒体源列表并按需激活为当前预览分集；保留已有效的用户选择，不无故回落首版。 */
    fun withEpisodeSources(
        episodeId: String,
        sources: List<MediaServerSourceDto>,
        activate: Boolean,
        preferChineseSub: Boolean,
    ): MediaServerPrePlayState {
        val nextMap = episodeSourcesById + (episodeId to sources)
        val nextSelections = if (sources.isNotEmpty()) {
            reconcileSelections(selectionsByItemId, episodeId, sources, preferChineseSub)
        } else {
            selectionsByItemId - episodeId
        }
        return copy(
            previewedEpisodeId = if (activate) episodeId else previewedEpisodeId,
            episodeSourcesById = nextMap,
            selectionsByItemId = nextSelections,
        )
    }

    /** 切换目标条目的版本，并同步按新媒体源重算音轨与字幕默认选择。 */
    fun selectingSource(
        sourceId: String,
        targetItemId: String? = null,
        preferChineseSub: Boolean,
    ): MediaServerPrePlayState {
        val ownerId = targetItemId ?: activeOwnerItemId ?: return this
        val sources = cachedSources(ownerId).orEmpty()
        val candidate = sources.firstOrNull { it.id == sourceId } ?: return this
        val recalculated = defaultTrackSelection(candidate, preferChineseSub)
        return copy(
            selectionsByItemId = selectionsByItemId + (ownerId to recalculated),
            userConfirmedVersionItemIds = userConfirmedVersionItemIds + ownerId,
            manualAudioItems = manualAudioItems - ownerId,
            manualSubtitleItems = manualSubtitleItems - ownerId,
        )
    }

    /** 为目标条目（默认当前活跃条目）更新音轨预选。 */
    fun selectingAudio(
        audioOrdinal: Int,
        targetItemId: String? = null,
        preferChineseSub: Boolean,
    ): MediaServerPrePlayState {
        val ownerId = targetItemId ?: activeOwnerItemId ?: return this
        val source = resolvedSource(ownerId) ?: return this
        val current = selectionsByItemId[ownerId] ?: defaultTrackSelection(source, preferChineseSub)
        return copy(
            manualAudioItems = manualAudioItems + ownerId,
            selectionsByItemId = selectionsByItemId + (ownerId to current.copy(mediaSourceId = source.id, audioOrdinal = audioOrdinal)),
        )
    }

    /** 为目标条目（默认当前活跃条目）更新字幕预选（负数表示关闭字幕）。 */
    fun selectingSubtitle(
        subtitleIndex: Int,
        targetItemId: String? = null,
        preferChineseSub: Boolean,
    ): MediaServerPrePlayState {
        val ownerId = targetItemId ?: activeOwnerItemId ?: return this
        val source = resolvedSource(ownerId) ?: return this
        val current = selectionsByItemId[ownerId] ?: defaultTrackSelection(source, preferChineseSub)
        return copy(
            manualSubtitleItems = manualSubtitleItems + ownerId,
            selectionsByItemId = selectionsByItemId + (ownerId to current.copy(mediaSourceId = source.id, subtitleIndex = subtitleIndex)),
        )
    }

    /**
     * 当偏好项（例如「优先中文字幕」）变更时，对尚未手动调整或切源后的默认字幕进行同步重算。
     */
    fun reapplySubtitlePreference(preferChineseSub: Boolean): MediaServerPrePlayState {
        val ownerId = activeOwnerItemId ?: return this
        if (ownerId in manualSubtitleItems) return this
        val source = resolvedSource(ownerId) ?: return this
        val current = selectionsByItemId[ownerId] ?: defaultTrackSelection(source, preferChineseSub)
        val recomputed = defaultTrackSelection(source, preferChineseSub)
        return copy(
            selectionsByItemId = selectionsByItemId + (ownerId to current.copy(subtitleIndex = recomputed.subtitleIndex)),
        )
    }

    /** 判断从分集列表点击起播前是否需要弹出多版本选择器。 */
    fun shouldPromptVersionPicker(
        episodeId: String,
        wasAlreadyActivePreview: Boolean,
    ): Boolean {
        val sources = cachedSources(episodeId).orEmpty()
        if (sources.size <= 1) return false
        return !wasAlreadyActivePreview && episodeId !in userConfirmedVersionItemIds
    }

    /** 解析目标起播条目的有效版本与轨道参数；目标无已缓存媒体源时返回 null，绝不借用其他条目。 */
    fun resolvePlayback(
        targetItemId: String,
        preferChineseSub: Boolean,
    ): ResolvedPrePlayPlayback? {
        val sources = cachedSources(targetItemId).orEmpty()
        if (sources.isEmpty()) return null
        val existing = selectionsByItemId[targetItemId]
        val matchedSource = existing?.mediaSourceId?.takeIf { it.isNotBlank() }?.let { sid ->
            sources.firstOrNull { it.id == sid }
        }
        val source = matchedSource ?: sources.firstOrNull { !it.manualPlaybackOnly } ?: return null
        val selection = if (matchedSource != null) {
            existing!!
        } else {
            defaultTrackSelection(source, preferChineseSub)
        }
        val audioStreams = source.audioTracks()
        val subtitleStreams = source.subtitleTracks()
        val preAudio = audioStreams.getOrNull(selection.audioOrdinal)
        val disableSubs = subtitleStreams.isNotEmpty() && selection.subtitleIndex < 0
        val preSub = if (!disableSubs) subtitleStreams.getOrNull(selection.subtitleIndex) else null
        return ResolvedPrePlayPlayback(
            source = source,
            mediaSourceId = source.id.ifBlank { null },
            preferredAudioIndex = selection.audioOrdinal.takeIf { audioStreams.isNotEmpty() },
            preferredAudioLang = preAudio?.language ?: preAudio?.displayTitle,
            preferredSubtitleId = preSub?.subtitleId?.takeIf { it.isNotBlank() },
            preferredSubtitleLang = preSub?.language ?: preSub?.displayTitle ?: preSub?.title,
            disableSubtitles = disableSubs,
            audioCommentary = preAudio?.let { track ->
                val label = track.title.orEmpty() + track.displayTitle.orEmpty()
                label.contains("commentary", true) || label.contains("评论") || label.contains("解说")
            },
            subtitleForced = preSub?.isForced,
        )
    }

    /** 播前轨道设置优先使用当前选择，失效后不得自动采用烧录版本。 */
    private fun resolvedSource(itemId: String): MediaServerSourceDto? {
        val sources = cachedSources(itemId).orEmpty()
        if (sources.isEmpty()) return null
        val selectedId = selectionsByItemId[itemId]?.mediaSourceId
        return sources.firstOrNull { !selectedId.isNullOrBlank() && it.id == selectedId }
            ?: sources.firstOrNull { !it.manualPlaybackOnly }
    }

    companion object {
        /** 基于目标媒体源与「优先中文字幕」设置计算默认音轨和字幕预选项。 */
        fun defaultTrackSelection(
            source: MediaServerSourceDto,
            preferChineseSub: Boolean,
        ): PrePlayTrackSelection {
            val audioStreams = source.audioTracks()
            val subtitleStreams = source.subtitleTracks()
            val defaultAudio = audioStreams.indexOfFirst { it.isDefault }.takeIf { it >= 0 } ?: 0
            val defaultSub = when {
                subtitleStreams.isEmpty() -> 0
                preferChineseSub -> {
                    val bestZh = subtitleStreams.mapIndexed { idx, s ->
                        idx to ChineseSubtitleMatcher.scoreChineseSubtitle(
                            language = s.language,
                            label = s.displayTitle ?: s.title,
                            isDefault = s.isDefault,
                            isExternal = s.isExternal,
                        )
                    }.filter { it.second > 0 }.maxByOrNull { it.second }?.first
                    bestZh ?: subtitleStreams.indexOfFirst { it.isDefault }.takeIf { it >= 0 } ?: 0
                }
                else -> subtitleStreams.indexOfFirst { it.isDefault }.takeIf { it >= 0 } ?: 0
            }
            return PrePlayTrackSelection(
                mediaSourceId = source.id,
                audioOrdinal = defaultAudio,
                subtitleIndex = defaultSub,
            )
        }

        private fun reconcileSelections(
            existing: Map<String, PrePlayTrackSelection>,
            itemId: String,
            sources: List<MediaServerSourceDto>,
            preferChineseSub: Boolean,
        ): Map<String, PrePlayTrackSelection> {
            val current = existing[itemId]
            if (current != null && current.mediaSourceId.isNotBlank() && sources.any { it.id == current.mediaSourceId }) {
                return existing
            }
            val first = sources.firstOrNull { !it.manualPlaybackOnly } ?: return existing - itemId
            return existing + (itemId to defaultTrackSelection(first, preferChineseSub))
        }
    }
}

private fun MediaServerSourceDto.audioTracks(): List<MediaServerStreamTrackDto> =
    streams.filter { it.type.equals("audio", ignoreCase = true) }

private fun MediaServerSourceDto.subtitleTracks(): List<MediaServerStreamTrackDto> =
    streams.filter { it.type.equals("subtitle", ignoreCase = true) }
