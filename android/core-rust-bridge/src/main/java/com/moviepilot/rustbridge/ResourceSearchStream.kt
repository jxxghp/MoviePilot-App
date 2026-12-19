package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull

/** 后端在资源搜索 SSE 中返回明确业务错误（如媒体识别失败），不应自动回退普通请求。 */
class ResourceSearchBusinessException(message: String) : IllegalStateException(message)

/** 资源搜索流协议或完整性错误，调用方可据此自动回退至普通 REST 搜索接口。 */
sealed class ResourceSearchStreamException(message: String) : IllegalStateException(message) {
    class InvalidEventJson(message: String = "搜索流事件 JSON 格式无效") : ResourceSearchStreamException(message)
    class InvalidReplaceBatch(message: String) : ResourceSearchStreamException(message)
    class IncompleteStream(message: String = "搜索流提前结束，未收到完成事件") : ResourceSearchStreamException(message)
}

/** 站点资源流式搜索对外状态快照，供 Compose 边搜边渲染实时结果与进度条。 */
data class ResourceSearchStreamProgress(
    val items: List<ResourceItemDto> = emptyList(),
    val progressText: String? = null,
    val progressValue: Double? = null,
    val stage: String? = null,
    val totalItems: Int = 0,
    val candidateCount: Int = 0,
    val hasFilterRejections: Boolean = false,
    val finalResultApplied: Boolean = false,
    val isCompleted: Boolean = false,
    val businessError: String? = null,
) {
    /** 搜索正常完成但结果全被服务端过滤规则淘汰时，给出与 Web 一致的友好说明。 */
    val filteredEmptyMessage: String?
        get() = if (isCompleted && businessError == null && items.isEmpty() && candidateCount > 0) {
            "已搜索到 $candidateCount 个候选资源，但均未命中当前过滤规则"
        } else {
            null
        }
}

/**
 * 按 SSE 顺序收集最终替换结果批次（对齐 Web `SearchReplaceBatchCollector`），
 * 仅在全部批次按序完整到达且条数一致后返回可原子提交的结果快照。
 */
internal class ResourceSearchReplaceBatchCollector<T> {
    private var batchCount: Int = 0
    private var expectedTotalItems: Int = 0
    private val items = mutableListOf<T>()
    private var nextBatchIndex: Int = 0

    fun reset() {
        batchCount = 0
        expectedTotalItems = 0
        items.clear()
        nextBatchIndex = 0
    }

    fun append(
        batchIndex: Int?,
        batchCount: Int?,
        totalItems: Int?,
        batchItems: List<T>?,
    ): List<T>? {
        if (batchIndex == null || batchCount == null || totalItems == null || batchItems == null ||
            batchIndex < 0 || batchCount <= 0 || batchIndex >= batchCount || totalItems < 0
        ) {
            reset()
            throw ResourceSearchStreamException.InvalidReplaceBatch("搜索结果批次格式无效")
        }

        if (batchIndex == 0) {
            reset()
            this.batchCount = batchCount
            this.expectedTotalItems = totalItems
        }

        if (batchIndex != nextBatchIndex ||
            batchCount != this.batchCount ||
            totalItems != expectedTotalItems
        ) {
            reset()
            throw ResourceSearchStreamException.InvalidReplaceBatch("搜索结果批次顺序不连续")
        }

        items.addAll(batchItems)
        nextBatchIndex += 1
        if (nextBatchIndex < this.batchCount) return null

        if (items.size != expectedTotalItems) {
            reset()
            throw ResourceSearchStreamException.InvalidReplaceBatch("搜索结果批次数量不完整")
        }

        val completed = items.toList()
        reset()
        return completed
    }
}

/**
 * 站点资源流式搜索归约器：支持 `append` 实时去重追加、`replace`/`replace_batch` 原子替换、
 * `heartbeat` 忽略、`error` 业务终止及 `finish()` 断流完整性校验。
 */
internal class ResourceSearchStreamReducer(
    private val json: Json,
    private val parseItems: (List<JsonElement>) -> List<ResourceItemDto>,
) {
    private val liveItems = mutableListOf<ResourceItemDto>()
    private val seenKeys = linkedSetOf<String>()
    private val replaceBatchCollector = ResourceSearchReplaceBatchCollector<ResourceItemDto>()
    private var state = ResourceSearchStreamProgress()

    /** 当前最新状态快照。 */
    val currentState: ResourceSearchStreamProgress
        get() = state

    /** 解析并应用单条 SSE 帧 JSON 数据，返回更新后的不可变状态快照。 */
    fun applyFrameJson(rawJson: String): ResourceSearchStreamProgress {
        val obj = runCatching { json.parseToJsonElement(rawJson) as? JsonObject }.getOrNull()
            ?: throw ResourceSearchStreamException.InvalidEventJson()
        return applyEvent(obj)
    }

    /** 应用单条搜索流事件对象。 */
    fun applyEvent(event: JsonObject): ResourceSearchStreamProgress {
        val type = event.optStr("type").orEmpty()
        if (type == "heartbeat") return state

        updateCandidateTracking(event)

        if (type == "error") {
            replaceBatchCollector.reset()
            updateProgress(event)
            val errMsg = event.optNonBlank("message_i18n")
                ?: event.optNonBlank("message")
                ?: "搜索失败，请稍后重试"
            state = state.copy(
                businessError = errMsg,
                isCompleted = true,
            )
            return state
        }

        if (event.optBool("replace_batch") == true) {
            val rawBatchItems = event["items"] as? JsonArray
            val parsedBatch = rawBatchItems?.let { parseItems(it) }
            val completed = replaceBatchCollector.append(
                batchIndex = event.optExactInt("batch_index"),
                batchCount = event.optExactInt("batch_count"),
                totalItems = event.optExactInt("total_items"),
                batchItems = parsedBatch,
            )
            updateProgress(event)
            if (completed != null) {
                applyFinalResults(completed)
            }
            return state
        }

        when (type) {
            "append" -> {
                updateProgress(event)
                if (!state.finalResultApplied) {
                    val incoming = (event["items"] as? JsonArray)?.let { parseItems(it) }.orEmpty()
                    if (incoming.isNotEmpty()) {
                        for (item in incoming) {
                            if (seenKeys.add(stableKey(item))) {
                                liveItems.add(item)
                            }
                        }
                        state = state.copy(
                            items = liveItems.toList(),
                            totalItems = maxOf(state.totalItems, liveItems.size),
                        )
                    }
                }
            }

            "replace" -> {
                replaceBatchCollector.reset()
                updateProgress(event)
                val replacement = (event["items"] as? JsonArray)?.let { parseItems(it) }.orEmpty()
                applyFinalResults(replacement)
            }

            "progress" -> updateProgress(event)

            "done" -> {
                updateProgress(event)
                val finalProgress = state.progressValue?.coerceAtLeast(100.0) ?: 100.0
                state = state.copy(progressValue = finalProgress)
                if (!state.finalResultApplied) {
                    val finalArray = event["items"] as? JsonArray
                    if (finalArray != null) {
                        applyFinalResults(parseItems(finalArray))
                    } else {
                        state = state.copy(
                            items = liveItems.toList(),
                            totalItems = liveItems.size,
                            finalResultApplied = true,
                        )
                    }
                }
                state = state.copy(isCompleted = true)
            }

            else -> updateProgress(event)
        }

        return state
    }

    /** 流结束后校验是否已收到终态事件，提前断流时抛错触发普通请求回退。 */
    fun finish(): ResourceSearchStreamProgress {
        if (!state.isCompleted) {
            replaceBatchCollector.reset()
            throw ResourceSearchStreamException.IncompleteStream()
        }
        return state
    }

    private fun updateProgress(event: JsonObject) {
        val nextText = event.optNonBlank("text_i18n") ?: event.optNonBlank("text") ?: state.progressText
        val rawValue = event.optDouble("value")?.takeIf { it.isFinite() }?.coerceIn(0.0, 100.0)
        val nextStage = event.optNonBlank("stage") ?: state.stage
        val nextTotal = event.optExactInt("total_items")?.takeIf { it >= 0 } ?: state.totalItems
        state = state.copy(
            progressText = nextText,
            progressValue = rawValue ?: state.progressValue,
            stage = nextStage,
            totalItems = nextTotal,
        )
    }

    private fun updateCandidateTracking(event: JsonObject) {
        val matchCounts = event["match_counts"] as? JsonObject
        val rejected = (matchCounts?.optExactInt("filter_rules") ?: 0) +
            (matchCounts?.optExactInt("filter_params") ?: 0) > 0
        val explicitCandidates = event.optExactInt("candidate_items")?.takeIf { it >= 0 }
        val searchingCandidates = if (event.optStr("stage") == "searching") {
            event.optExactInt("total_items")?.takeIf { it >= 0 }
        } else {
            null
        }
        val nextCandidates = maxOf(
            state.candidateCount,
            explicitCandidates ?: 0,
            searchingCandidates ?: 0,
        )
        state = state.copy(
            candidateCount = nextCandidates,
            hasFilterRejections = state.hasFilterRejections || rejected,
        )
    }

    private fun applyFinalResults(finalItems: List<ResourceItemDto>) {
        liveItems.clear()
        liveItems.addAll(finalItems)
        seenKeys.clear()
        finalItems.forEach { seenKeys.add(stableKey(it)) }
        state = state.copy(
            items = finalItems.toList(),
            totalItems = finalItems.size,
            finalResultApplied = true,
        )
    }

    private fun stableKey(item: ResourceItemDto): String =
        if (item.id.isNotBlank()) item.id else "${item.siteName}|${item.enclosure}|${item.title}|${item.size}"

    private fun JsonObject.optStr(key: String): String? =
        (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

    private fun JsonObject.optNonBlank(key: String): String? =
        optStr(key)?.trim()?.takeIf { it.isNotEmpty() }

    private fun JsonObject.optBool(key: String): Boolean? =
        (this[key] as? JsonPrimitive)?.booleanOrNull

    private fun JsonObject.optDouble(key: String): Double? =
        (this[key] as? JsonPrimitive)?.doubleOrNull

    private fun JsonObject.optExactInt(key: String): Int? {
        val prim = this[key] as? JsonPrimitive ?: return null
        if (prim.isString) return null
        return prim.intOrNull
    }
}
