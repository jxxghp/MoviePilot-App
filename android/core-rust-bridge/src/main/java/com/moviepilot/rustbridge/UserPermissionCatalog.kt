package com.moviepilot.rustbridge

/** 用户权限分类的语义配色角色，供原生 UI 映射当前主题色板。 */
enum class UserPermissionTintRole {
    INFO,
    CYAN,
    BRAND,
    WARNING,
    SUCCESS,
    PINK,
}

/** 单个用户权限大类的展示元数据。 */
data class UserPermissionCategoryMeta(
    val key: String,
    val title: String,
    val summary: String,
    val tintRole: UserPermissionTintRole,
)

/** 单个细粒度功能权限的展示元数据。 */
data class UserPermissionFeatureMeta(
    val key: String,
    val title: String,
    val summary: String,
)

/** 常用普通成员权限快捷方案，仅在管理员显式点选时应用。 */
enum class UserPermissionPreset(
    val title: String,
    val summary: String,
) {
    LIBRARY_ONLY("仅媒体库", "仅观影与片库浏览"),
    STANDARD("标准成员", "发现、订阅与媒体库"),
    FULL("全部常用", "开放全部非管理模块"),
}

/** 当前可见权限分类与细分功能的实时计数摘要。 */
data class UserPermissionSummary(
    val enabledCategories: Int,
    val totalCategories: Int,
    val enabledFeatures: Int,
    val totalFeatures: Int,
)

/** 用户权限目录：集中维护分类与子功能说明、快捷预设与统计汇总逻辑。 */
object UserPermissionCatalog {
    /** 返回当前实例可见的权限分类列表（遵循共享表单顺序）。 */
    fun visibleCategories(searchEnabled: Boolean): List<UserPermissionCategoryMeta> =
        UserFormOptions.categories.entries
            .filter { (key, _) -> key != "search" || searchEnabled }
            .map { (key, title) -> categoryMeta(key, title) }

    /** 返回指定分类下当前实例允许展示与编辑的细分功能列表。 */
    fun visibleFeatures(
        categoryKey: String,
        musicEnabled: Boolean,
        searchEnabled: Boolean,
    ): List<UserPermissionFeatureMeta> =
        UserFormOptions.features.entries
            .filter { (key, _) ->
                key.startsWith("$categoryKey.") &&
                    (musicEnabled || key != "subscribe.music") &&
                    (searchEnabled || key != "search.resource")
            }
            .map { (key, title) -> featureMeta(key, title) }

    /** 查询单个权限分类的展示说明与语义配色角色。 */
    fun categoryMeta(key: String, fallbackTitle: String? = null): UserPermissionCategoryMeta {
        val title = fallbackTitle ?: UserFormOptions.categories[key] ?: key
        return when (key) {
            "discovery" -> UserPermissionCategoryMeta(key, title, "访问推荐榜单与探索片库", UserPermissionTintRole.INFO)
            "search" -> UserPermissionCategoryMeta(key, title, "检索站点资源并添加下载", UserPermissionTintRole.CYAN)
            "subscribe" -> UserPermissionCategoryMeta(key, title, "管理影视、音乐订阅与日历", UserPermissionTintRole.BRAND)
            "manage" -> UserPermissionCategoryMeta(key, title, "工作流、下载、整理、文件与站点", UserPermissionTintRole.WARNING)
            "library" -> UserPermissionCategoryMeta(key, title, "浏览媒体库、收藏与播放", UserPermissionTintRole.SUCCESS)
            "agent" -> UserPermissionCategoryMeta(key, title, "使用智能助手对话与任务", UserPermissionTintRole.PINK)
            else -> UserPermissionCategoryMeta(key, title, "控制该模块下的访问能力", UserPermissionTintRole.BRAND)
        }
    }

    /** 查询单个细粒度功能的说明文案。 */
    fun featureMeta(key: String, fallbackTitle: String? = null): UserPermissionFeatureMeta {
        val title = fallbackTitle ?: UserFormOptions.features[key] ?: key
        val summary = when (key) {
            "discovery.recommend" -> "推荐页与榜单内容入口"
            "discovery.explore" -> "探索页、媒体发现与详情浏览"
            "search.resource" -> "站点资源搜索与资源结果页"
            "subscribe.movie" -> "电影订阅列表与热门电影"
            "subscribe.tv" -> "电视剧订阅列表与热门剧集"
            "subscribe.music" -> "音乐订阅列表与自动资源搜索"
            "subscribe.calendar" -> "订阅排期与追剧日历视图"
            "subscribe.share" -> "订阅分享列表访问"
            "manage.workflow" -> "工作流列表与分享入口"
            "manage.downloading" -> "当前下载任务查看与控制"
            "manage.history" -> "整理历史与入库记录"
            "manage.filemanager" -> "目录浏览与文件整理管理"
            "manage.site" -> "站点列表、状态与维护"
            else -> "控制该子功能的访问权限"
        }
        return UserPermissionFeatureMeta(key, title, summary)
    }

    /** 生成指定快捷方案对应的可见分类目标值。 */
    fun presetCategories(preset: UserPermissionPreset, searchEnabled: Boolean): Map<String, Boolean> =
        visibleCategories(searchEnabled).associate { category ->
            val enabled = when (preset) {
                UserPermissionPreset.LIBRARY_ONLY -> category.key == "library"
                UserPermissionPreset.STANDARD -> category.key in setOf("discovery", "search", "subscribe", "library")
                UserPermissionPreset.FULL -> true
            }
            category.key to enabled
        }

    /** 生成指定快捷方案需同步开启的可见细分功能集合（仅涵盖启用的分类）。 */
    fun presetFeatureValues(
        preset: UserPermissionPreset,
        musicEnabled: Boolean,
        searchEnabled: Boolean,
    ): Map<String, Boolean> = buildMap {
        for ((categoryKey, enabled) in presetCategories(preset, searchEnabled)) {
            if (!enabled) continue
            for (feature in visibleFeatures(categoryKey, musicEnabled, searchEnabled)) {
                put(feature.key, true)
            }
        }
    }

    /** 判断当前权限开关状态是否精确匹配某个快捷方案。 */
    fun matchingPreset(
        categoryEnabled: (String) -> Boolean,
        featureEnabled: (String) -> Boolean,
        musicEnabled: Boolean,
        searchEnabled: Boolean,
    ): UserPermissionPreset? {
        for (preset in UserPermissionPreset.entries) {
            val expected = presetCategories(preset, searchEnabled)
            if (expected.any { (key, value) -> categoryEnabled(key) != value }) continue
            val allFeaturesMatch = expected.all { (key, enabled) ->
                !enabled || visibleFeatures(key, musicEnabled, searchEnabled).all { featureEnabled(it.key) }
            }
            if (allFeaturesMatch) return preset
        }
        return null
    }

    /** 汇总当前已启用的可见分类和细粒度功能数量。 */
    fun summaryCounts(
        categoryEnabled: (String) -> Boolean,
        featureEnabled: (String) -> Boolean,
        musicEnabled: Boolean,
        searchEnabled: Boolean,
    ): UserPermissionSummary {
        val visible = visibleCategories(searchEnabled)
        var enabledCategories = 0
        var enabledFeatures = 0
        var totalFeatures = 0
        for (category in visible) {
            val on = categoryEnabled(category.key)
            if (on) enabledCategories++
            val features = visibleFeatures(category.key, musicEnabled, searchEnabled)
            totalFeatures += features.size
            if (on) {
                enabledFeatures += features.count { featureEnabled(it.key) }
            }
        }
        return UserPermissionSummary(
            enabledCategories = enabledCategories,
            totalCategories = visible.size,
            enabledFeatures = enabledFeatures,
            totalFeatures = totalFeatures,
        )
    }

    /** 生成渠道标识折叠行的绑定摘要。 */
    fun boundChannelSummary(valueForKey: (String) -> String): String {
        val boundTitles = UserFormOptions.channels.entries
            .filter { (key, _) -> valueForKey(key).isNotBlank() }
            .map { (_, label) -> label }
        if (boundTitles.isEmpty()) return "可选 · 关联消息渠道账号"
        val preview = boundTitles.take(2).joinToString("、")
        return if (boundTitles.size > 2) {
            "已绑定 ${boundTitles.size} 项 · $preview 等"
        } else {
            "已绑定 ${boundTitles.size} 项 · $preview"
        }
    }
}
