package com.moviepilot.rustbridge

import kotlinx.serialization.json.*

/** 保存时其他管理员已修改模板。 */
class NoticeConflict : Exception()

/** 单个编辑器独享的管理员会话，未通过回读不能报告写入成功。 */
class NoticeService(private val repo: MoviePilotRepository, private val owner: Any) {
    private val root = listOf("system", "notification", "template")
    private var reviewed: JsonObject? = null

    /** 请求前和收到回执后核对当前实例，区分业务失败与版本冲突。 */
    private suspend fun request(path: List<String>, body: JsonObject? = null,
        query: List<Pair<String, String>> = emptyList()): JsonObject {
        require(repo.canConfigureSystem(owner))
        val reply = repo.authedRequest(path, method = if (body == null) "GET" else "POST", body = body?.toString(),
            query = query, expectedSettingsOwner = owner, cancellable = true).getOrThrow()
        require(repo.canConfigureSystem(owner))
        if (reply.status == 409) throw NoticeConflict()
        require(reply.status in 200..299)
        val envelope = Json.parseToJsonElement(reply.body).jsonObject
        require(envelope.flag("success"))
        return envelope.getValue("data").jsonObject
    }

    /** 每次加载同时撤销之前的试发许可。 */
    suspend fun load(scene: String): NoticeContext {
        reviewed = null
        require(scene in NoticeTemplates.scenes)
        return NoticeContext(scene, request(root + scene + "context"), owner)
    }

    /** 使用固定业务来源和服务端分页。 */
    suspend fun options(scene: String, query: String, media: String, page: Int): NoticeOptions {
        require(scene in NoticeTemplates.scenes && page > 0 && query.codePointCount(0, query.length) <= 100)
        require(media in listOf("", "电影", "电视剧", "音乐") && (media.isEmpty() || repo.allowsMediaType(media)))
        val pairs = mutableListOf("query" to query, "count" to "20", "page" to page.toString())
        if (media.isNotEmpty()) pairs += "media_type" to media
        return NoticeOptions(request(root + scene + "context" + "options", query = pairs), page)
    }

    /** 只写模板，既不要求有预览记录，也不上传预览参数。 */
    suspend fun save(base: NoticeContext, fields: Map<String, String>): NoticeContext {
        reviewed = null
        require(base.owner === owner)
        val sent = base.updating(fields)
        val receipt = request(listOf("system", "setting", "NotificationTemplates"), sent,
            listOf("expected_revision" to base.revision))
        return load(base.scene).also { base.confirm(sent, receipt, it) }
    }

    /** 草稿或预览记录变化时仅可对最新有效预览试发。 */
    suspend fun preview(input: NoticeInput): NoticePreview {
        reviewed = null
        val result = NoticePreview(request(root + "preview", input.payload))
        if (result.valid) reviewed = input.payload
        return result
    }

    /** 一次确认只使用一次，超时不重试。 */
    suspend fun send(input: NoticeInput): Pair<Boolean, NoticePreview> {
        val allowed = reviewed
        reviewed = null
        require(allowed == input.payload)
        val receipt = request(root + "test", JsonObject(input.payload + ("target" to JsonPrimitive("all"))))
        val accepted = receipt.flag("accepted")
        val result = NoticePreview(receipt.getValue("preview").jsonObject)
        require(!accepted || result.valid)
        return accepted to result
    }
}
