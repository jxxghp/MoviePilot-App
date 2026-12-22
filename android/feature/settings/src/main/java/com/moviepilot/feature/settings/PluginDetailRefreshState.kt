package com.moviepilot.feature.settings

/** 表单读取票据同时绑定刷新代次与编辑代次，防止迟到响应覆盖新输入。 */
internal data class PluginFormRefreshTicket(val revision: Long, val editRevision: Long)

/** 插件详情刷新水位：数据页立即刷新，配置草稿或保存期间延后读取，失败保留旧文档。 */
internal data class PluginDetailRefreshState(
    val revision: Long = 1,
    val pageAttempted: Long = 0,
    val formAttempted: Long = 0,
    val editRevision: Long = 0,
    val formDirty: Boolean = false,
    val formSaving: Boolean = false,
    val formDocumentVersion: Long = 0,
) {
    val pageTicket: Long? get() = revision.takeIf { it > pageAttempted }
    val formTicket: PluginFormRefreshTicket? get() =
        if (!formDirty && !formSaving && revision > formAttempted) PluginFormRefreshTicket(revision, editRevision) else null

    /** 成功变更或显式刷新推进代次；多个未处理请求合并为最新一次读取。 */
    fun request(): PluginDetailRefreshState = copy(revision = revision + 1)

    /** 明确重置成功已丢弃旧表单：宿主同步释放旧 saving，不能等待已作废 renderer 的回调。 */
    fun resetCompleted(): PluginDetailRefreshState = copy(
        revision = revision + 1,
        editRevision = editRevision + 1,
        formDirty = false,
        formSaving = false,
    )

    /** 每次编辑都推进水位，即使草稿本来已经是 dirty。 */
    fun dirtyChanged(dirty: Boolean): PluginDetailRefreshState =
        copy(formDirty = dirty, editRevision = editRevision + if (dirty) 1 else 0)

    /** 在途保存不得被自动读取的配置文档卸载。 */
    fun savingChanged(saving: Boolean): PluginDetailRefreshState = copy(formSaving = saving)

    /** 仅最新刷新可以发布数据页；过时响应不覆盖较新的页面。 */
    fun acceptsPage(ticket: Long): Boolean = ticket == pageTicket

    /** 未保存编辑、保存或新刷新出现后，旧表单响应即失效。 */
    fun acceptsForm(ticket: PluginFormRefreshTicket): Boolean = ticket == formTicket

    /** 单次失败也消耗本代请求，避免无界重试；调用方仅在成功时替换旧页面。 */
    fun completePage(ticket: Long): PluginDetailRefreshState =
        if (acceptsPage(ticket)) copy(pageAttempted = ticket) else this

    /** 成功读取即更新表单身份，即使服务端复位一次性开关后 JSON 与原文相同。 */
    fun completeForm(ticket: PluginFormRefreshTicket, received: Boolean): PluginDetailRefreshState =
        if (acceptsForm(ticket)) copy(
            formAttempted = ticket.revision,
            formDocumentVersion = formDocumentVersion + if (received) 1 else 0,
        ) else this
}
