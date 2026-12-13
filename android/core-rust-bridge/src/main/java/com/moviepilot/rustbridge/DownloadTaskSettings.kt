package com.moviepilot.rustbridge

import java.math.BigDecimal
import java.net.URI
import java.util.Locale
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.serialization.json.*

/** Only public downloader name/type metadata is used. Unknown implementations are read-only. */
data class DownloadTaskSettingsCapabilities(val type: String) {
    val normalizedType: String get() = type.trim().lowercase(Locale.ROOT)
    val known: Boolean get() = normalizedType in setOf("qbittorrent", "transmission", "rtorrent")
    val trackers: Boolean get() = normalizedType in setOf("qbittorrent", "transmission")
    val category: Boolean get() = normalizedType == "qbittorrent"
    val seedingPolicy: Boolean get() = trackers
}

data class DownloadTaskSettingsIdentity(val hash: String, val downloader: String) {
    fun validate() {
        require(hash.isNotBlank() && hash.length <= 256 && hash !in setOf(".", "..") &&
            hash.none { it.isWhitespace() || it in "/\\?#%" }) { "任务缺少有效 Hash，请刷新列表后重试" }
        require(downloader.isNotBlank()) { "任务缺少下载器名称，请刷新列表后重试" }
    }
}

/** Strings preserve blank/unavailable values and backend negative seeding-policy sentinels. */
data class DownloadTaskSettingsForm(
    val tags: String = "",
    val trackers: String = "",
    val savePath: String = "",
    val category: String = "",
    /** API and web both use KB/s (1024 B/s); do not submit display B/s or multiply twice. */
    val downloadLimit: String = "",
    val uploadLimit: String = "",
    val ratioLimit: String = "",
    val seedingTimeLimit: String = "",
)

data class DownloadTaskSettingsSnapshot(
    val identity: DownloadTaskSettingsIdentity,
    val capabilities: DownloadTaskSettingsCapabilities,
    val initial: DownloadTaskSettingsForm,
)

enum class DownloadTaskSettingsField { TAGS, TRACKERS, SAVE_PATH, CATEGORY, DOWNLOAD_LIMIT, UPLOAD_LIMIT, RATIO_LIMIT, SEEDING_TIME_LIMIT }

data class DownloadTaskSettingsPatch(val body: JsonObject) {
    val hasChanges: Boolean get() = body.keys.any { it != "downloader" }
    val operations: Set<String> get() = buildSet {
        for (key in listOf("tags", "trackers", "save_path", "category")) if (key in body) add(key)
        if (LIMIT_KEYS.any { it in body }) add("limits")
    }
}

data class DownloadTaskSettingsOperation(val operation: String, val success: Boolean, val message: String)
data class DownloadTaskSettingsMutation(
    val success: Boolean,
    val results: List<DownloadTaskSettingsOperation>,
    val message: String,
)
data class DownloadTaskSettingsAccepted(val snapshot: DownloadTaskSettingsSnapshot, val form: DownloadTaskSettingsForm)
data class DownloadTaskSourceClassification(
    val identity: DownloadTaskSettingsIdentity,
    val mediaCategory: String,
    val category: String,
    val currentSavePath: String,
    val targetSavePath: String,
    val currentContentPath: String?,
    val proposedRootName: String?,
    val changed: Boolean,
    val executed: Boolean,
)

private val LIMIT_KEYS = listOf("download_limit", "upload_limit", "ratio_limit", "seeding_time_limit")
private fun number(value: String): BigDecimal? = value.trim().takeIf { it.isNotEmpty() && it.length <= 128 }
    ?.let { runCatching { BigDecimal(it) }.getOrNull() }
    ?.takeIf { it.toDouble().isFinite() && it.scale() in -1024..1024 }
private fun canonical(value: BigDecimal): String = value.stripTrailingZeros().toPlainString()
private fun sameNumber(left: String, right: String): Boolean {
    val l = number(left)
    val r = number(right)
    return if (l != null && r != null) l.compareTo(r) == 0 else left.isBlank() && right.isBlank()
}

/** Incremental, stable-order deduplication. Spaces inside labels are not separators. */
fun downloadTaskNewTags(text: String): List<String> = text.split(',', '，', '\n', '\r').map(String::trim).filter(String::isNotEmpty).distinct()
fun downloadTaskNewTrackers(text: String): List<String> = text.lineSequence().map(String::trim).filter(String::isNotEmpty).distinct().toList()

fun validateDownloadTaskSettings(form: DownloadTaskSettingsForm, capabilities: DownloadTaskSettingsCapabilities): Map<DownloadTaskSettingsField, String> = buildMap {
    if (!capabilities.known) return@buildMap
    fun numeric(field: DownloadTaskSettingsField, text: String, nonnegative: Boolean = false, integer: Boolean = false) {
        if (text.isBlank()) return
        val value = number(text)
        when {
            value == null -> put(field, "请输入有限数字")
            nonnegative && value.signum() < 0 -> put(field, "限速不能为负数；0 表示不限速")
            integer && (value.stripTrailingZeros().scale() > 0 || value < BigDecimal(Int.MIN_VALUE) || value > BigDecimal(Int.MAX_VALUE)) -> put(field, "请输入整数分钟（32 位整数范围）")
        }
    }
    numeric(DownloadTaskSettingsField.DOWNLOAD_LIMIT, form.downloadLimit, nonnegative = true)
    numeric(DownloadTaskSettingsField.UPLOAD_LIMIT, form.uploadLimit, nonnegative = true)
    if (capabilities.seedingPolicy) {
        numeric(DownloadTaskSettingsField.RATIO_LIMIT, form.ratioLimit)
        numeric(DownloadTaskSettingsField.SEEDING_TIME_LIMIT, form.seedingTimeLimit, integer = true)
    }
    if (capabilities.trackers && downloadTaskNewTrackers(form.trackers).any { tracker ->
        val uri = runCatching { URI(tracker) }.getOrNull()
        uri == null || uri.scheme?.lowercase(Locale.ROOT) !in setOf("http", "https", "udp") || uri.rawAuthority.isNullOrBlank() || uri.host.isNullOrBlank()
    }) put(DownloadTaskSettingsField.TRACKERS, "Tracker 必须是有效的 HTTP、HTTPS 或 UDP 地址，每行一个")
}

/** Blank fields mean no change; existing tags/trackers are never resubmitted as replacements. */
fun createDownloadTaskSettingsPatch(snapshot: DownloadTaskSettingsSnapshot, form: DownloadTaskSettingsForm): DownloadTaskSettingsPatch {
    snapshot.identity.validate()
    require(validateDownloadTaskSettings(form, snapshot.capabilities).isEmpty()) { "请修正表单中标出的输入错误" }
    val initial = snapshot.initial
    val caps = snapshot.capabilities
    return DownloadTaskSettingsPatch(buildJsonObject {
        put("downloader", snapshot.identity.downloader)
        if (!caps.known) return@buildJsonObject
        val tags = downloadTaskNewTags(form.tags)
        if (tags.isNotEmpty()) put("tags", JsonArray(tags.map(::JsonPrimitive)))
        val trackers = downloadTaskNewTrackers(form.trackers)
        if (caps.trackers && trackers.isNotEmpty()) put("trackers", JsonArray(trackers.map(::JsonPrimitive)))
        fun changedText(key: String, value: String, baseline: String) {
            if (value.isNotBlank() && value.trim() != baseline.trim()) put(key, value.trim())
        }
        changedText("save_path", form.savePath, initial.savePath)
        if (caps.category) changedText("category", form.category, initial.category)
        fun changedNumber(key: String, value: String, baseline: String) {
            val parsed = number(value) ?: return
            if (!sameNumber(value, baseline)) put(key, JsonPrimitive(BigDecimal(canonical(parsed))))
        }
        changedNumber("download_limit", form.downloadLimit, initial.downloadLimit)
        changedNumber("upload_limit", form.uploadLimit, initial.uploadLimit)
        if (caps.seedingPolicy) {
            changedNumber("ratio_limit", form.ratioLimit, initial.ratioLimit)
            changedNumber("seeding_time_limit", form.seedingTimeLimit, initial.seedingTimeLimit)
        }
    })
}

/** Accept only acknowledged operations, from the submitted payload, not a later edited draft. */
fun acceptDownloadTaskSettingsChanges(snapshot: DownloadTaskSettingsSnapshot, form: DownloadTaskSettingsForm,
    patch: DownloadTaskSettingsPatch, mutation: DownloadTaskSettingsMutation): DownloadTaskSettingsAccepted {
    val succeeded = mutation.results.filter { it.success && it.operation in patch.operations }.map { it.operation }.toSet()
    val body = patch.body
    fun text(key: String, fallback: String): String = (body[key] as? JsonPrimitive)?.content ?: fallback
    var initial = snapshot.initial
    if ("save_path" in succeeded) initial = initial.copy(savePath = text("save_path", initial.savePath))
    if ("category" in succeeded) initial = initial.copy(category = text("category", initial.category))
    if ("limits" in succeeded) initial = initial.copy(
        downloadLimit = text("download_limit", initial.downloadLimit), uploadLimit = text("upload_limit", initial.uploadLimit),
        ratioLimit = text("ratio_limit", initial.ratioLimit), seedingTimeLimit = text("seeding_time_limit", initial.seedingTimeLimit))
    fun remaining(key: String, values: List<String>): String {
        val submitted = (body[key] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content }?.toSet().orEmpty()
        return values.filterNot { it in submitted }.joinToString("\n")
    }
    val accepted = form.copy(
        tags = if ("tags" in succeeded) remaining("tags", downloadTaskNewTags(form.tags)) else form.tags,
        trackers = if ("trackers" in succeeded) remaining("trackers", downloadTaskNewTrackers(form.trackers)) else form.trackers)
    return DownloadTaskSettingsAccepted(snapshot.copy(initial = initial), accepted)
}

/** Strict decoding: malformed/failed snapshots are errors, never an empty editable form. */
internal object DownloadTaskSettingsProtocol {
    private fun root(response: NativeHttpResponse): JsonElement {
        val raw = runCatching { Json.parseToJsonElement(response.body) }.getOrNull()
        check(raw != null) { "下载设置响应不是有效 JSON（HTTP ${response.status}）" }
        return raw
    }
    private fun text(obj: JsonObject, key: String): String? = (obj[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
    private fun bool(obj: JsonObject, key: String): Boolean? = (obj[key] as? JsonPrimitive)?.takeUnless { it.isString }?.booleanOrNull
    private fun error(response: NativeHttpResponse, obj: JsonObject? = null): Nothing = throw IllegalStateException(
        text(obj ?: JsonObject(emptyMap()), "message")?.takeIf { it.isNotBlank() }
            ?: "下载设置请求失败（HTTP ${response.status}），请重试")
    private fun checked(response: NativeHttpResponse): JsonElement {
        val raw = root(response)
        val obj = raw as? JsonObject
        if (response.status !in 200..299 || (obj?.containsKey("success") == true && bool(obj, "success") != true)) error(response, obj)
        return if (obj?.containsKey("success") == true) obj["data"] ?: error(response, obj) else raw
    }
    private fun array(response: NativeHttpResponse): JsonArray = checked(response) as? JsonArray
        ?: throw IllegalStateException("下载设置响应缺少任务或下载器数组，请重试")
    private fun sameIdentity(obj: JsonObject, identity: DownloadTaskSettingsIdentity): Boolean =
        text(obj, "hash") == identity.hash && text(obj, "downloader") == identity.downloader
    private fun identity(obj: JsonObject, expected: DownloadTaskSettingsIdentity) {
        check(sameIdentity(obj, expected)) { "响应不属于当前任务与下载器，已拒绝应用" }
    }
    fun capabilities(response: NativeHttpResponse, expected: DownloadTaskSettingsIdentity): DownloadTaskSettingsCapabilities {
        val entries = array(response).mapNotNull { it as? JsonObject }.filter { text(it, "name") == expected.downloader }
        check(entries.size == 1) { "无法确认此任务的下载器类型，请检查下载器配置后重试" }
        val type = text(entries.single(), "type")?.takeIf { it.isNotBlank() }
            ?: throw IllegalStateException("下载器未返回类型，无法安全编辑设置")
        return DownloadTaskSettingsCapabilities(type)
    }
    fun snapshot(response: NativeHttpResponse, expected: DownloadTaskSettingsIdentity, capabilities: DownloadTaskSettingsCapabilities): DownloadTaskSettingsSnapshot {
        expected.validate()
        val tasks = array(response).mapNotNull { it as? JsonObject }.filter { sameIdentity(it, expected) }
        check(tasks.size == 1) { "未找到唯一匹配的下载任务（Hash 与下载器必须同时匹配），请刷新列表后重试" }
        val task = tasks.single()
        check((LIMIT_KEYS + listOf("save_path", "category", "tags")).any { it in task }) { "服务器未返回任务设置快照，当前版本不能安全编辑；请升级服务器后重试" }
        fun optionalText(key: String): String {
            if (task[key] == null || task[key] == JsonNull) return ""
            return text(task, key) ?: throw IllegalStateException("任务设置字段 $key 格式无效，请重试")
        }
        fun optionalNumber(key: String): String {
            val value = task[key]
            if (value == null || value == JsonNull) return ""
            val primitive = value as? JsonPrimitive
            val parsed = primitive?.takeUnless { it.isString }?.content?.let(::number)
            check(parsed != null) { "任务设置字段 $key 不是有限数字，请重试" }
            return canonical(parsed)
        }
        return DownloadTaskSettingsSnapshot(expected, capabilities, DownloadTaskSettingsForm(
            savePath = optionalText("save_path"), category = optionalText("category"),
            downloadLimit = optionalNumber("download_limit"), uploadLimit = optionalNumber("upload_limit"),
            ratioLimit = optionalNumber("ratio_limit"), seedingTimeLimit = optionalNumber("seeding_time_limit")))
    }
    /** Keep acknowledged operations even in a business-failure envelope (including non-2xx). */
    fun mutation(response: NativeHttpResponse, expected: DownloadTaskSettingsIdentity, patch: DownloadTaskSettingsPatch): DownloadTaskSettingsMutation {
        val envelope = root(response) as? JsonObject ?: throw IllegalStateException("下载设置保存响应格式无效")
        val data = envelope["data"] as? JsonObject ?: error(response, envelope)
        identity(data, expected)
        val rows = data["results"] as? JsonArray ?: throw IllegalStateException("保存响应缺少逐项结果，请重新读取设置确认状态")
        val results = rows.map { row ->
            val obj = row as? JsonObject ?: throw IllegalStateException("保存响应的逐项结果无效")
            DownloadTaskSettingsOperation(
                text(obj, "operation") ?: throw IllegalStateException("保存结果缺少操作名称"),
                bool(obj, "success") ?: throw IllegalStateException("保存结果缺少成功状态"),
                text(obj, "message").orEmpty())
        }.toMutableList()
        check(results.map { it.operation }.distinct().size == results.size) { "保存结果包含重复操作，请重新读取设置确认状态" }
        for (operation in patch.operations - results.map { it.operation }.toSet()) {
            results += DownloadTaskSettingsOperation(operation, false, "服务器未确认此项结果；未更新本地基线，请重试或重新打开确认")
        }
        check(results.isNotEmpty()) { "服务器未返回修改结果，请重新读取设置确认状态" }
        val success = response.status in 200..299 && bool(envelope, "success") == true && results.all { it.success }
        return DownloadTaskSettingsMutation(success, results,
            text(envelope, "message")?.takeIf { it.isNotBlank() } ?: if (success) "设置已保存" else "部分设置未保存；成功项已保留，仅重试未成功的修改")
    }
    fun classification(response: NativeHttpResponse, expected: DownloadTaskSettingsIdentity, mediaCategory: String, execute: Boolean): DownloadTaskSourceClassification {
        val data = checked(response) as? JsonObject ?: throw IllegalStateException("资源目录分类响应格式无效")
        identity(data, expected)
        val changed = bool(data, "changed") ?: throw IllegalStateException("目录分类缺少变更状态")
        val executed = bool(data, "executed") ?: throw IllegalStateException("目录分类缺少执行状态")
        check(execute || !executed) { "预览响应意外报告已执行，请刷新任务确认状态" }
        check(!execute || !changed || executed) { "目录分类尚未执行，已保留预览，请重试" }
        return DownloadTaskSourceClassification(expected, mediaCategory.trim(), text(data, "category").orEmpty(),
            text(data, "current_save_path") ?: throw IllegalStateException("目录分类缺少当前保存路径"),
            text(data, "target_save_path") ?: throw IllegalStateException("目录分类缺少目标保存路径"),
            text(data, "current_content_path"), text(data, "proposed_root_name"), changed, executed)
    }
}

internal data class DownloadTaskSettingsRequest(
    val segments: List<String>, val method: String = "GET", val query: List<Pair<String, String>> = emptyList(),
    val body: String? = null, val trailingSlash: Boolean = false,
)

/** All requests are user-triggered and bound to the account captured when the dialog opens. */
class DownloadTaskSettingsApi internal constructor(
    private val identity: DownloadTaskSettingsIdentity,
    private val request: suspend (DownloadTaskSettingsRequest) -> NativeHttpResponse,
) {
    suspend fun load(): DownloadTaskSettingsSnapshot {
        currentCoroutineContext().ensureActive()
        identity.validate()
        val clients = request(DownloadTaskSettingsRequest(listOf("download", "clients")))
        currentCoroutineContext().ensureActive()
        val capabilities = DownloadTaskSettingsProtocol.capabilities(clients, identity)
        val tasks = request(DownloadTaskSettingsRequest(listOf("download"), query = listOf("name" to identity.downloader), trailingSlash = true))
        currentCoroutineContext().ensureActive()
        return DownloadTaskSettingsProtocol.snapshot(tasks, identity, capabilities)
    }
    suspend fun save(snapshot: DownloadTaskSettingsSnapshot, form: DownloadTaskSettingsForm): DownloadTaskSettingsMutation {
        currentCoroutineContext().ensureActive()
        require(snapshot.identity == identity) { "设置快照不属于当前任务" }
        val patch = createDownloadTaskSettingsPatch(snapshot, form)
        require(patch.hasChanges) { "没有需要保存的修改" }
        val response = request(DownloadTaskSettingsRequest(listOf("download", identity.hash), method = "PATCH", body = patch.body.toString()))
        currentCoroutineContext().ensureActive()
        return DownloadTaskSettingsProtocol.mutation(response, identity, patch)
    }
    suspend fun preview(mediaCategory: String): DownloadTaskSourceClassification = classify(mediaCategory, false)
    suspend fun execute(preview: DownloadTaskSourceClassification): DownloadTaskSourceClassification {
        require(preview.identity == identity && preview.changed && !preview.executed) { "请先预览并确认需要调整的目标路径" }
        return classify(preview.mediaCategory, true, preview)
    }
    private suspend fun classify(
        mediaCategory: String,
        execute: Boolean,
        preview: DownloadTaskSourceClassification? = null,
    ): DownloadTaskSourceClassification {
        currentCoroutineContext().ensureActive()
        identity.validate()
        val body = buildJsonObject {
            put("downloader", identity.downloader)
            put("execute", execute)
            if (mediaCategory.isNotBlank()) put("media_category", mediaCategory.trim())
            if (execute && preview != null) {
                put("expected_current_path", preview.currentSavePath)
                put("expected_target_path", preview.targetSavePath)
                put("expected_content_path", preview.currentContentPath?.let(::JsonPrimitive) ?: JsonNull)
                put("expected_root_name", preview.proposedRootName?.let(::JsonPrimitive) ?: JsonNull)
            }
        }
        val response = request(DownloadTaskSettingsRequest(listOf("download", identity.hash, "classify-source"), method = "POST", body = body.toString()))
        currentCoroutineContext().ensureActive()
        return DownloadTaskSettingsProtocol.classification(response, identity, mediaCategory, execute)
    }
}

/** Standard Rust URL/auth + NativeHttpTransport; no extra HTTP client, credential reads or writes. */
fun MoviePilotRepository.downloadTaskSettingsApi(identity: DownloadTaskSettingsIdentity): DownloadTaskSettingsApi {
    val repository = this
    val auth = session.value as? SessionState.Authenticated
    suspend fun verify() {
        currentCoroutineContext().ensureActive()
        check(auth != null && repository.session.value === auth) { "登录或服务器已切换，请重新打开下载任务设置" }
    }
    return DownloadTaskSettingsApi(identity) { request ->
        verify()
        val response = repository.authedRequest(
            segments = request.segments, method = request.method, query = request.query, body = request.body,
            trailingSlash = request.trailingSlash, expectedSession = auth, cancellable = true,
        ).getOrThrow()
        verify()
        response
    }
}
