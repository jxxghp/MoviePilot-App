package com.moviepilot.rustbridge

import kotlinx.serialization.json.*

/** 当前实例的分类编辑上下文，所有请求与回执均绑定首次进入时的管理员会话。 */
class ClassificationService(private val repo: MoviePilotRepository, private val owner: Any) {
    /** 一次完整读取后才允许编辑。 */
    class Snapshot(val active: ClassificationPolicy, val catalog: PolicyCatalog, val directories: List<JsonObject>,
        val sources: List<JsonObject>)

    /** 严格区分空值、失败信封和格式错误，写请求不自动重试。 */
    private suspend fun request(path: List<String>, method: String = "GET", body: JsonObject? = null,
        query: List<Pair<String, String>> = emptyList()): JsonElement {
        require(repo.canConfigureSystem(owner))
        val reply = repo.authedRequest(path, method = method, body = body?.toString(), query = query,
            expectedSettingsOwner = owner, callTimeoutSeconds = 120, readTimeoutSeconds = 120, cancellable = true).getOrThrow()
        require(repo.canConfigureSystem(owner))
        if (reply.status == 409) throw PolicyConflict()
        require(reply.status in 200..299)
        val envelope = Json.parseToJsonElement(reply.body).jsonObject
        require(envelope.flag("success"))
        return envelope.getValue("data")
    }

    /** 统一分类 API 前缀。 */
    private fun endpoint(vararg path: String) = listOf("media", "classification", *path)

    /** 活动版本和默认模板的版本范围不同。 */
    suspend fun policy(template: Boolean = false) = ClassificationPolicy(request(endpoint("policy"),
        query = if (template) listOf("template" to "default") else emptyList()).jsonObject, template)

    /** 只留下用于识别分类引用的字段。 */
    private suspend fun directories(): List<JsonObject> {
        val data = request(listOf("system", "setting", "Directories")).jsonObject.getValue("value")
        if (data == JsonNull) return emptyList()
        return data.jsonArray.map { row -> JsonObject(row.jsonObject.filterKeys {
            it in setOf("name", "media_type", "media_category_id", "media_category")
        }) }
    }

    /** 保留插件来源，并按实例的音乐开关过滤。 */
    suspend fun load(): Snapshot {
        val active = policy()
        val catalog = PolicyCatalog(request(endpoint("fields")).jsonObject)
        val refs = directories()
        val sources = request(listOf("media", "source")).jsonArray.map { it.jsonObject }.filter {
            repo.allowsMediaSource(it.text("media_source")) && (it["media_types"] == null || it.strings("media_types").any(repo::allowsMediaType))
        }
        return Snapshot(active, catalog, refs, sources)
    }

    /** 历史记录必须与当前活动版本相符并按版本倒序返回。 */
    suspend fun history(active: ClassificationPolicy): List<ClassificationPolicy> {
        val result = request(endpoint("history")).jsonObject
        if (result.integer("active_revision") != active.revision) throw PolicyConflict()
        var previous = active.revision
        return result.rows("items").also { require(it.size <= 10) }.map {
            val snapshot = ClassificationPolicy(it)
            require(snapshot.revision < previous)
            previous = snapshot.revision
            snapshot
        }
    }

    /** 只有同一份已通过本地检查和远程校验的候选版本才能分析影响。 */
    suspend fun review(active: ClassificationPolicy, draft: ClassificationPolicy, catalog: PolicyCatalog): PolicyReview {
        require(active.revision == draft.revision && active.raw != draft.raw)
        require(repo.allowsMediaType("音乐") || draft.preservesMusic(active))
        catalog.checkLimits(draft)
        draft.checkReferences(active, directories())
        val result = request(endpoint("validate"), "POST", buildJsonObject { put("policy", draft.raw) }).jsonObject
        val rows = result.rows("issues")
        val messages = rows.map { row ->
            val path = row.getValue("path").jsonArray.joinToString(".") { it.jsonPrimitive.content }
            listOf(path, row.text("message")).filter(String::isNotEmpty).joinToString(" · ")
        }
        val passed = result.flag("valid") && rows.all { it.text("severity") == "warning" }
        val impact = if (passed) request(endpoint("impact"), "POST", draft.publication()).jsonObject else null
        return PolicyReview(owner, draft, messages, impact)
    }

    /** 用户确认后重新检查目录引用，回滚和正常发布都需要校验写后版本与完整内容。 */
    suspend fun publish(review: PolicyReview, active: ClassificationPolicy, current: ClassificationPolicy,
        restore: ClassificationPolicy? = null): ClassificationPolicy {
        require(review.owner === owner)
        review.check(current, active, restore)
        current.checkReferences(active, directories())
        require(repo.allowsMediaType("音乐") || current.preservesMusic(active))
        val receipt = if (restore == null) {
            request(endpoint("policy"), "PUT", current.publication()).jsonObject
        } else {
            val response = request(endpoint("rollback", restore.revision.toString()), "POST",
                buildJsonObject { put("expected_revision", active.revision) }).jsonObject
            require(response.integer("restored_from_revision") == restore.revision)
            response.getValue("policy").jsonObject
        }
        val latest = policy()
        review.confirm(ClassificationPolicy(receipt), latest)
        return latest
    }

    /** 只允许完整媒体身份参与预览，保留数字和文本两种来源编号。 */
    private fun accepts(item: JsonObject, type: String): Boolean {
        if (type !in listOf("电影", "电视剧", "音乐") || item.optionalText("type") != type || !repo.allowsMediaType(type)) return false
        val source = item.optionalText("media_source")
        if (source.isBlank() || !repo.allowsMediaSource(source)) return false
        val id = item["media_id"] as? JsonPrimitive ?: return false
        return if (id.isString) id.content.isNotBlank() else (id.longOrNull ?: 0) > 0
    }

    /** 搜索保留响应的媒体事实与重复来源参数。 */
    suspend fun search(title: String, type: String, sources: List<String>): List<JsonObject> {
        require(title.isNotBlank() && repo.allowsMediaType(type) && sources.all(repo::allowsMediaSource))
        val query = listOf("title" to title.trim(), "type" to if (type == "音乐") "music" else "media",
            "page" to "1", "count" to "20") + sources.distinct().map { "media_source" to it }
        return request(listOf("media", "search"), query = query).jsonArray.map { it.jsonObject }.filter { accepts(it, type) }
    }

    /** 没有草稿时直接预览已发布版本，不执行校验或持久化。 */
    suspend fun preview(item: JsonObject, type: String, draft: ClassificationPolicy?): JsonObject {
        require(accepts(item, type))
        return request(endpoint("preview"), "POST", buildJsonObject {
            putJsonObject("input") { put("kind", "media"); put("media", item) }
            if (draft != null) put("policy", draft.raw)
        }).jsonObject.also { reply ->
            val result = reply.getValue("result").jsonObject
            result.text("state"); result.integer("policy_revision"); result.strings("labels")
            reply.rows("warnings"); reply.rows("trace").forEach { it.text("rule_id"); it.flag("matched"); it.rows("conditions") }
        }
    }
}
