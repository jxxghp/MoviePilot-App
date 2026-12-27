package com.moviepilot.media

import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.MediaServerMultipart
import com.moviepilot.rustbridge.MoviePilotRepository

/** 将当前作品的分卷插入原有分集队列；每段保留自己的条目、媒体源和续播点。 */
suspend fun expandMultipartPlayback(repository: MoviePilotRepository, request: MediaPlaybackRequest): MediaPlaybackRequest? =
    expandMultipartPlayback(request) { id, server -> repository.fetchMediaServerItemDetail(id, server, enrichMetadata = false) }

/** 使用按条目读取的详情展开分卷，便于对版本、排序和旧接口进行完整合同验证。 */
suspend fun expandMultipartPlayback(request: MediaPlaybackRequest, loadDetail: suspend (String, String) -> MediaServerItemDetailDto?): MediaPlaybackRequest? {
    if (request.discPlaylist != null || request.isBlurayDisc || request.isAudio || !request.isSessionBound || request.itemId.isBlank() || request.partGroupId != null || listOf("file.", "file:", "local:", "external:").any { request.itemId.startsWith(it) }) return request
    val base = loadDetail(request.itemId, request.server) ?: return request.takeIf { it.requestedPartItemId == null }
    val detailId = MediaServerMultipart.detailItemId(base.itemId, request.mediaSourceId, base.serverType)
    // 另一版本查询失败时绝不借用主版本分卷。
    val detail = if (detailId == base.itemId) base else loadDetail(detailId, request.server)
    val parts = MediaServerMultipart.playableParts(detail?.parts.orEmpty())
    if (parts.isEmpty()) return request.takeIf { it.requestedPartItemId == null }
    val selected = request.requestedPartItemId?.let { id -> parts.indexOfFirst { it.itemId == id }.takeIf { it >= 0 } ?: return null } ?: 0
    val server = detail?.server?.ifBlank { request.server } ?: request.server
    val entries = parts.mapIndexed { index, part ->
        request.copy(
            url = "", itemId = part.itemId, server = server, mediaSourceId = part.mediaSourceId.orEmpty(),
            title = "${request.title} · 第 ${index + 1} 段", subtitle = part.name,
            partGroupId = "$server:$detailId", partDurationMs = part.durationMs,
            queue = emptyList(), queueIndex = 0, requestedPartItemId = null,
            resumePositionMs = 0, initialPositionMsOverride = 0,
            preferredAudioIndex = null, preferredSubtitleId = null,
            lazySpec = QueueTrackSpec.MediaServerItem(part.itemId, server, part.mediaSourceId),
        )
    }
    val queue = request.queue.toMutableList()
    val baseIndex = request.queueIndex.coerceIn(0, (queue.size - 1).coerceAtLeast(0))
    if (queue.isEmpty()) queue.addAll(entries) else { queue.removeAt(baseIndex); queue.addAll(baseIndex, entries) }
    return entries[selected].copy(
        queue = queue, queueIndex = baseIndex + selected,
        initialPositionMsOverride = request.initialPositionMsOverride,
        preferredAudioIndex = request.preferredAudioIndex.takeIf { selected == 0 },
        preferredSubtitleId = request.preferredSubtitleId.takeIf { selected == 0 },
    )
}

/** 同一分卷作品的累计展示时间轴；服务端上报仍然使用各段内部时间。 */
data class MultipartPlaybackTimeline(val queueIndices: List<Int>, val durations: List<Long>, val index: Int) {
    val offsetMs: Long get() = durations.take(index).sum()
    val durationMs: Long get() = durations.sum()

    /** 累计位置映射为目标队列项及段内时间，边界归下一段。 */
    fun target(positionMs: Long): Pair<Int, Long> {
        var remaining = positionMs.coerceIn(0, durationMs)
        durations.forEachIndexed { index, duration ->
            if (remaining < duration || index == durations.lastIndex) return queueIndices[index] to remaining
            remaining -= duration
        }
        return queueIndices.first() to 0L
    }

    companion object {
        /** 各段时长均已知时启用累计展示，未知时长继续使用当前段时间轴。 */
        fun from(request: MediaPlaybackRequest, currentDurationMs: Long): MultipartPlaybackTimeline? {
            if (request.isSupplementalDiscTitle) return null
            val group = request.partGroupId ?: return null
            val indices = request.queue.indices.filter { request.queue[it].partGroupId == group }
            val index = indices.indexOf(request.queueIndex)
            if (indices.size < 2 || index < 0) return null
            val durations = indices.map { if (it == request.queueIndex && currentDurationMs > 0) currentDurationMs else request.queue[it].partDurationMs ?: 0 }
            if (durations.any { it <= 0 }) return null
            return MultipartPlaybackTimeline(indices, durations, index)
        }
    }
}
