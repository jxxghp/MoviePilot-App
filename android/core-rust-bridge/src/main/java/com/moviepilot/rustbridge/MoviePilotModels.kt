package com.moviepilot.rustbridge

import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** 用户登录身份与权限快照。 */
@Serializable
data class UserIdentity(
    val id: Int = 0,
    val name: String = "",
    val email: String = "",
    @SerialName("is_superuser") val isSuperuser: Boolean = false,
    @SerialName("is_active") val isActive: Boolean = true,
    @SerialName("is_otp") val isOtp: Boolean = false,
    val level: Int = 1,
    val avatar: String? = null,
    val permissions: Map<String, JsonElement> = emptyMap(),
)

/** 影视/剧集/音乐通用卡片条目。 */
@Serializable
data class MediaCardItem(
    val title: String = "",
    val year: String = "",
    val type: String = "电影",
    val overview: String = "",
    @SerialName("poster_path") val posterPath: String? = null,
    @SerialName("backdrop_path") val backdropPath: String? = null,
    @SerialName("vote_average") val voteAverage: Double = 0.0,
    val source: String = "themoviedb",
    @SerialName("tmdb_id") val tmdbId: Int? = null,
    @SerialName("douban_id") val doubanId: String? = null,
    @SerialName("bangumi_id") val bangumiId: Int? = null,
    @SerialName("imdb_id") val imdbId: String? = null,
    @SerialName("tvdb_id") val tvdbId: String? = null,
    @SerialName("mediaid_prefix") val mediaIdPrefix: String? = null,
    @SerialName("media_id") val mediaId: String? = null,
    @SerialName("collection_id") val collectionId: String? = null,
    @SerialName("music_type") val musicType: String? = null,
    @SerialName("album_id") val albumId: String? = null,
    val season: Int? = null,
    val serverItemId: String? = null,
    val serverName: String? = null,
    val serverType: String? = null,
    @SerialName("logo_path") val logoPath: String? = null,
    val genres: List<String> = emptyList(),
    val runtime: Int? = null,
    val numberOfSeasons: Int? = null,
    val contentRating: String? = null,
    val releaseDate: String? = null,
    val inLibrary: Boolean = false,
    val serverItemType: String? = null,
    val played: Boolean? = null,
    val unplayedCount: Int? = null,
    val favorite: Boolean? = null,
    val progressPercent: Int? = null,
    val subtitle: String? = null,
    val popularityCount: Int = 0,
    val shareUser: String? = null,
    val shareComment: String? = null,
    val rawJson: String = "",
) {
    /** 稳定业务标识。 */
    val resolvedId: String
        get() = serverItemId?.takeIf { it.isNotBlank() }?.let { "${serverName.orEmpty()}:$it" }
            ?: collectionId?.takeIf { it.isNotBlank() }?.let { "collection:$it" }
            ?: albumId?.takeIf { it.isNotBlank() }
            ?: mediaId ?: tmdbId?.toString() ?: doubanId ?: bangumiId?.toString() ?: title

    /** 仅剧集或季使用已有未看集数；缺失、非法值和电影均不显示数字。 */
    val unplayedEpisodeCount: Int?
        get() = unplayedCount?.takeIf {
            it >= 0 && serverItemType?.lowercase() in setOf("series", "season")
        }

    /** 数字优先于勾选，不从 inLibrary 或播放百分比推断看完。 */
    val showsWatchedBadge: Boolean
        get() = played == true && (unplayedEpisodeCount ?: 0) == 0
}

/** 社区分享的服务端标识与用于原生展示和复用的媒体信息。 */
data class SubscribeCommunityShare(val id: String, val card: MediaCardItem)

/** 热门推荐使用服务端排序枚举，界面标签不参与请求。 */
enum class PopularSubscriptionSort(val value: String, val label: String) {
    COUNT("count", "热度"),
    TIME("time", "最新"),
    RATING("rating", "评分"),
}

/** 同一电影或剧集分区发给服务端的热门推荐筛选。 */
data class PopularSubscriptionFilters(
    val sort: PopularSubscriptionSort = PopularSubscriptionSort.COUNT,
    val genreId: Int? = null,
    val minRating: Int = 0,
)

/** 热门推荐的一页结果，是否继续由服务端原始页决定。 */
data class PopularSubscriptionPage(val items: List<MediaCardItem>, val hasMore: Boolean)

/** 媒体服务器继续观看条目。 */
@Serializable
data class ContinueWatchingItem(
    val id: String = "",
    val title: String = "",
    val subtitle: String = "",
    val image: String? = null,
    val percent: Int = 0,
    val server: String = "",
    val serverType: String = "",
    val type: String = "电视剧",
    val link: String? = null,
    val played: Boolean? = null,
    val favorite: Boolean? = null,
)

/** 完整订阅条目（覆盖 iOS 订阅列表 + 订阅编辑 Sheet 全部字段）。 */
@Serializable
data class SubscribeItemDto(
    val id: Int = 0,
    val name: String = "",
    val year: String = "",
    val type: String = "电影",
    val season: Int? = null,
    val poster: String? = null,
    val backdrop: String? = null,
    val vote: Double = 0.0,
    val state: String = "R",
    @SerialName("total_episode") val totalEpisode: Int = 0,
    @SerialName("lack_episode") val lackEpisode: Int = 0,
    @SerialName("media_source") val mediaSource: String = "themoviedb",
    @SerialName("media_id") val mediaId: String = "",
    val quality: String = "",
    val resolution: String = "",
    val effect: String = "",
    val audioQuality: String = "",
    val audioFormat: String = "",
    val minBitrate: Int = 0,
    val minBitDepth: Int = 0,
    val minSampleRate: Int = 0,
    val bestVersion: Boolean = false,
    val bestVersionFull: Boolean = false,
    val sites: List<Int> = emptyList(),
    val filterGroups: List<String> = emptyList(),
    val searchImdbId: Boolean = false,
    val showEditDialog: Boolean = false,
    val searchInterval: Int? = null,
    val keyword: String = "",
    val savePath: String = "",
    val include: String = "",
    val exclude: String = "",
    val mediaCategory: String = "",
    val customWords: String = "",
    val date: String = "",
    @SerialName("last_update") val lastUpdate: String = "",
    val username: String = "",
    val description: String = "",
    val startEpisode: Int? = null,
    val downloader: String = "",
    val episodeGroup: String = "",
    /** 已完成集数（洗版模式为已达标集数）；后端未返回时为 `null`。 */
    val completedEpisode: Int? = null,
    /** 已下载集号列表（后端 `note`），用于精确定位跳集缺口。 */
    val note: List<Int> = emptyList(),
    /** 洗版当前优先级。 */
    val currentPriority: Int? = null,
    /** 洗版时逐集优先级状态（集号字符串 → 优先级）。 */
    val episodePriority: Map<String, Int> = emptyMap(),
    val rawJson: String = "",
)

/**
 * 订阅卡片上线排期：电影只有上映日期，电视剧为整季「集号 → 播出日期」。
 *
 * @property releaseDate 电影 `release_date`。
 * @property episodeAirDates 电视剧本季有日期的分集。
 */
data class SubscribeAirScheduleDto(
    val releaseDate: String? = null,
    val episodeAirDates: Map<Int, String> = emptyMap(),
)

/** 正在下载任务条目。 */
@Serializable
data class DownloadTaskDto(
    val hash: String = "",
    val downloader: String = "qBittorrent",
    val title: String = "",
    val name: String = "",
    val year: String = "",
    @SerialName("season_episode") val seasonEpisode: String = "",
    @SerialName("site_name") val siteName: String = "",
    val size: Double = 0.0,
    val progress: Double = 0.0,
    val state: String = "downloading",
    val upspeed: String = "0 B/s",
    val dlspeed: String = "0 B/s",
    @SerialName("left_time") val leftTime: String = "",
    val poster: String? = null,
    /** 下载管理卡片的识别元数据；不替换既有 name / poster，避免改变其它页面。 */
    val media: DownloadTaskMediaDto? = null,
    /** 只保留首个可解析 Tracker 的主机名，绝不将完整地址或 passkey 传入展示层。 */
    val trackerHost: String = "",
)

/** 下载任务中后端已识别的媒体信息；poster 已经过仓库的统一图片代理解析。 */
@Serializable
data class DownloadTaskMediaDto(
    val title: String = "",
    val type: String = "",
    val season: String = "",
    val episode: String = "",
    @SerialName("site_name") val siteName: String = "",
    val poster: String? = null,
    /** JS 中空数字数组仍为真；单独保留，避免字符串化后丢失类型推断和 join 空位。 */
    val seasonIsEmptyArray: Boolean = false,
    val episodeIsEmptyArray: Boolean = false,
)

/** 整理历史记录。 */
@Serializable
data class TransferHistoryDto(
    val id: Int = 0,
    val title: String = "",
    val type: String = "电影",
    val year: String = "",
    val seasons: String = "",
    val episodes: String = "",
    val status: Boolean = true,
    val mode: String = "copy",
    val date: String = "",
    val errmsg: String? = null,
    val src: String = "",
    val dest: String = "",
    val srcStorage: String = "local",
    val destStorage: String = "local",
    val sizeBytes: Long = 0L,
    val image: String? = null,
    val rawJson: String = "",
)

/** 多存储文件条目。 */
@Serializable
data class StorageFileDto(
    val storage: String = "local",
    val type: String = "file",
    val path: String = "/",
    val name: String = "",
    val extension: String? = null,
    val size: Long = 0L,
    val modifyTime: String = "",
    @SerialName("fileid") val fileId: String? = null,
    @SerialName("parent_fileid") val parentFileId: String? = null,
    val basename: String? = null,
    val rawJson: String = "",
) {
    /** 保留提供方完整定位字段与扩展数据，仅将请求所属存储固定为已解析的实例。 */
    fun requestPayload(storageReference: String = storage): JsonObject {
        val original = runCatching { Json.parseToJsonElement(rawJson) as? JsonObject }.getOrNull()
        if (original != null) return JsonObject(original + ("storage" to JsonPrimitive(storageReference)))
        val fields = linkedMapOf<String, JsonElement>(
            "storage" to JsonPrimitive(storageReference),
            "type" to JsonPrimitive(type),
            "path" to JsonPrimitive(path),
            "name" to JsonPrimitive(name),
            "size" to JsonPrimitive(size),
        )
        extension?.let { fields["extension"] = JsonPrimitive(it) }
        fileId?.let { fields["fileid"] = JsonPrimitive(it) }
        parentFileId?.let { fields["parent_fileid"] = JsonPrimitive(it) }
        basename?.let { fields["basename"] = JsonPrimitive(it) }
        return JsonObject(fields)
    }
}

/** 存储文件路径识别结果摘要（`GET /api/v1/media/recognize_file`）。 */
data class StorageRecognizeResultDto(
    val title: String = "",
    val originalTitle: String = "",
    val type: String = "",
    val year: String = "",
    val seasonEpisode: String = "",
    val category: String = "",
    val resolution: String = "",
    val resourceType: String = "",
    val resourceTeam: String = "",
    val videoEncode: String = "",
    val audioEncode: String = "",
    val webSource: String = "",
    val mediaSource: String = "",
    val mediaId: String = "",
    val overview: String = "",
    /** 海报相对路径，交由仓库统一解析为可加载地址。 */
    val posterPath: String = "",
    /** 全剧总集数（TMDB 元数据），未知为 0。 */
    val episodeCount: Int = 0,
    /** 全剧季数，未知为 0。 */
    val seasonCount: Int = 0,
    /** 本次命中的具体季集，如 `S01E02`；文件夹或无集号时为空。 */
    val itemEpisode: String = "",
)

/** 仪表盘核心统计。 */
@Serializable
data class DashboardStatsDto(
    @SerialName("movie_count") val movieCount: Int = 0,
    @SerialName("tv_count") val tvCount: Int = 0,
    @SerialName("episode_count") val episodeCount: Int? = null,
    @SerialName("music_count") val musicCount: Int = 0,
    @SerialName("movie_count_month") val movieCountMonth: Int = 0,
    @SerialName("tv_count_month") val tvCountMonth: Int = 0,
    @SerialName("episode_count_month") val episodeCountMonth: Int = 0,
    @SerialName("music_count_month") val musicCountMonth: Int = 0,
    val usedBytes: Double = 0.0,
    val totalBytes: Double = 0.0,
    val downloadSpeed: Double = 0.0,
    val uploadSpeed: Double = 0.0,
    val totalDownloadBytes: Double = 0.0,
    val cpuPercent: Double = 0.0,
    val memoryPercent: Double = 0.0,
    val transfer7Days: List<Int> = emptyList(),
)

/** 站点单日/实时流量统计记录（用于站点列表 + 站点数据详情页 13 天历史面积图）。 */
@Serializable
data class SiteUserDataPointDto(
    val domain: String = "",
    val name: String = "",
    val username: String = "",
    val userLevel: String = "",
    val joinAt: String = "",
    val uploadBytes: Double = 0.0,
    val downloadBytes: Double = 0.0,
    val ratio: Double = 0.0,
    val seedingCount: Int = 0,
    val seedingSizeBytes: Double = 0.0,
    val bonus: Double = 0.0,
    val updatedDay: String = "",
    val updatedTime: String = "",
)

/** 站点管理条目（含关联的实时上下行流量、分享率、做种数、魔力值与真实站点图标）。 */
@Serializable
data class SiteItemDto(
    val id: Int = 0,
    val name: String = "",
    val domain: String = "",
    val url: String = "",
    val pri: Int = 0,
    @SerialName("is_active") val isActive: Boolean = true,
    val uploadBytes: Double = 0.0,
    val downloadBytes: Double = 0.0,
    val ratio: Double = 0.0,
    val seedingCount: Int = 0,
    val seedingSizeBytes: Double = 0.0,
    val bonus: Double = 0.0,
    val userLevel: String = "",
    val username: String = "",
    val joinAt: String = "",
    val updatedDay: String = "",
    val iconUrl: String? = null,
)

/** 系统配置项：下载器 / 媒体服务器 / 目录映射 / 存储 / 通知渠道 / 规则组。 */
@Serializable
data class ServiceConfigDto(
    val name: String = "",
    val type: String = "",
    val enabled: Boolean = true,
    val isDefault: Boolean = false,
    val host: String = "",
    val username: String = "",
    val password: String = "",
    val apikey: String = "",
    val playHost: String = "",
    val switchs: List<String> = emptyList(),
    val config: Map<String, String> = emptyMap(),
    val extraSummary: String = "",
    val rawJson: String = "",
)

/** 整理目录配置；原始 JSON 用于保存时保留未编辑的扩展字段。 */
@Serializable
data class DirectoryConfigDto(
    val name: String = "",
    val priority: Int = 1,
    val storage: String = "local",
    val downloadPath: String = "",
    val libraryStorage: String = "local",
    val libraryPath: String = "",
    val transferType: String = "copy",
    val monitorType: String = "",
    val renaming: Boolean = true,
    val scraping: Boolean = true,
    val notify: Boolean = true,
    val mediaType: String = "",
    val mediaCategoryId: String = "",
    val mediaCategory: String = "",
    val monitorMode: String = "fast",
    val overwriteMode: String = "size",
    val downloadTypeFolder: Boolean = false,
    val downloadCategoryFolder: Boolean = false,
    val libraryTypeFolder: Boolean = false,
    val libraryCategoryFolder: Boolean = false,
    val rawJson: String = "",
)

/** 脱敏存储选项；旧响应缺少 id 时继续以提供方类型作为引用。 */
@Serializable
data class StorageConfigDto(
    val name: String = "",
    val type: String = "local",
    val id: String? = null,
) {
    /** 实例身份不做大小写折叠，显示名称与提供方品牌不参与定位。 */
    val reference: String get() = id?.takeIf { it.isNotBlank() } ?: type
}

/** 管理员视角的完整存储配置（对应 `GET /api/v1/system/setting/Storages`）。 */
@Serializable
data class AdminStorageConfigDto(
    val id: String = "",
    val type: String = "local",
    val name: String = "",
    val config: Map<String, JsonElement> = emptyMap(),
) {
    /** 实例唯一引用标识：优先稳定 ID，旧数据回退类型。 */
    val reference: String get() = id.ifBlank { type }

    /** 本地存储始终视为已配置；远程存储以 config 非空为准。 */
    val isConfigured: Boolean get() = type == "local" || config.isNotEmpty()

    /** 转换为脱敏存储选项供目录选择与身份解析复用。 */
    fun toStorageOption(): StorageConfigDto = StorageConfigDto(
        name = name.ifBlank { type },
        type = type,
        id = id.ifBlank { null },
    )
}

/** 可新增存储类型目录项（对应 `GET /api/v1/storage/catalog`）。 */
@Serializable
data class StorageCatalogOptionDto(
    val type: String = "",
    val name: String = "",
    @SerialName("name_i18n") val nameI18n: String = "",
    val icon: String = "",
    val remote: Boolean = true,
) {
    /** 优先展示后端按语言返回的本地化名称。 */
    val displayName: String get() = nameI18n.ifBlank { name }.ifBlank { type }
}

/**
 * 存储实例元信息保存载荷（对应 `POST /api/v1/storage/instances`）。
 * 严禁包含 `config` 字段，后端严格启用 `extra="forbid"`。
 */
@Serializable
data class StorageInstancePayload(
    val id: String,
    val type: String,
    val name: String,
)

/** 存储空间容量统计快照（对应 `POST /api/v1/storage/manage` `action="usage"`）。 */
@Serializable
data class StorageUsageDto(
    val total: Double = 0.0,
    val available: Double = 0.0,
) {
    /** 已用空间字节数。 */
    val used: Double get() = (total - available).coerceAtLeast(0.0)

    /** 已用比例（0f..1f）。 */
    val usedRatio: Float get() = if (total > 0.0) (used / total).toFloat().coerceIn(0f, 1f) else 0f
}

/** 存储统一管理接口通用回执（对应 `POST /api/v1/storage/manage`）。 */
data class StorageManageResultDto(
    val success: Boolean = false,
    val message: String = "",
    val data: JsonElement? = null,
)

/** 原生消费者共享的实例引用规则：精确 ID 优先，旧类型只匹配配置中的首项。 */
object StorageIdentity {
    /** 查找展示元数据；未知明确引用不回落到本地或其他账号。 */
    fun find(storages: List<StorageConfigDto>, reference: String): StorageConfigDto? =
        storages.firstOrNull { it.reference == reference }
            ?: storages.firstOrNull { it.type == reference }

    /** 在一次操作入口固定旧类型的首实例，未知引用原样保留。 */
    fun resolve(storages: List<StorageConfigDto>, reference: String): String =
        find(storages, reference)?.reference ?: reference

    /** 硬链接、软链接及克隆只允许同一实例，不能仅比较提供方类型。 */
    fun allowsLinks(storages: List<StorageConfigDto>, source: String, target: String): Boolean =
        resolve(storages, source) == resolve(storages, target)

    /** 下载预设携带实例前缀；兼容旧限定前缀并保留 Windows 绝对/相对盘符路径。 */
    fun directoryUri(storages: List<StorageConfigDto>, reference: String, path: String): String {
        val match = Regex("^([A-Za-z0-9][A-Za-z0-9_.-]*):([\\s\\S]*)$").matchEntire(path)
        val qualified = match?.takeIf { it.groupValues[1].length > 1 }
        val identity = resolve(storages, qualified?.groupValues?.get(1) ?: reference)
        val value = qualified?.groupValues?.get(2) ?: path
        return if (identity == "local") value else "$identity:$value"
    }
}

/** 文件浏览请求快照，账号和路径相同的刷新也使用独立代次。 */
data class StorageDirectoryRequest(val storage: String, val path: String, val generation: Long)

/** 管理单个文件页的请求代次与远端目录定位项，避免跨账号同路径回执或 fileid 混用。 */
class StorageDirectorySession {
    private var generation = 0L
    private val directories = mutableMapOf<Pair<String, String>, StorageFileDto>()

    /** 开始一次浏览并使之前的请求失效。 */
    fun begin(storage: String, path: String): StorageDirectoryRequest =
        StorageDirectoryRequest(storage, path, ++generation)

    /** 页面切换、相同目录刷新或销毁后拒绝旧回执。 */
    fun accepts(request: StorageDirectoryRequest, storage: String, path: String): Boolean =
        request.generation == generation && request.storage == storage && request.path == path

    /** 记住当前账号下的目录文件项，返回上级时仍可使用原始远端定位数据。 */
    fun remember(storage: String, directory: StorageFileDto) {
        directories[storage to directory.path.trimEnd('/')] = directory.copy(storage = storage)
    }

    /** 只读取同一账号的目录信息，根目录或旧深链没有文件项时沿用路径请求。 */
    fun directory(storage: String, path: String): StorageFileDto? =
        directories[storage to path.trimEnd('/')]

    /** 只有实际切换位置才使在途请求失效；根目录重复选择当前账号保持已有列表和请求。 */
    fun invalidateForNavigation(storage: String, path: String, targetStorage: String, targetPath: String): Boolean {
        if (storage == targetStorage && path == targetPath) return false
        invalidate()
        return true
    }

    /** 页面离开后禁止任何在途请求回写。 */
    fun invalidate() { generation++ }
}

/** 后端规则组名称与规则表达式。 */
@Serializable
data class FilterRuleGroupDto(
    val name: String = "",
    val ruleString: String = "",
)

/** 仅包含订阅页用到的环境字段，避免把整个系统配置保存在草稿中。 */
@Serializable
data class SubscriptionPolicy(
    val mode: String? = null,
    val refreshMinutes: Int? = null,
    val timedSearch: Boolean? = null,
    val searchHours: Int? = null,
    val checkLibrary: Boolean? = null,
    val multipleNames: Boolean? = null,
    val downloadSubtitle: Boolean? = null,
    val torrentTag: String? = null,
) {
    /** 以原始 JSON 类型比对，缺失或非法字段不参与提交。 */
    fun values(): Map<String, String> = buildMap {
        mode?.let { put("SUBSCRIBE_MODE", JsonPrimitive(it).toString()) }
        refreshMinutes?.let { put("SUBSCRIBE_RSS_INTERVAL", it.toString()) }
        timedSearch?.let { put("SUBSCRIBE_SEARCH", it.toString()) }
        searchHours?.let { put("SUBSCRIBE_SEARCH_INTERVAL", it.toString()) }
        checkLibrary?.let { put("LOCAL_EXISTS_SEARCH", it.toString()) }
        multipleNames?.let { put("SEARCH_MULTIPLE_NAME", it.toString()) }
        downloadSubtitle?.let { put("DOWNLOAD_SUBTITLE", it.toString()) }
        torrentTag?.let { put("TORRENT_TAG", JsonPrimitive(it).toString()) }
    }

    /** 失败字段重读时只填空缺，不替换已编辑值。 */
    fun mergeUnread(other: SubscriptionPolicy) = SubscriptionPolicy(
        mode ?: other.mode, refreshMinutes ?: other.refreshMinutes, timedSearch ?: other.timedSearch,
        searchHours ?: other.searchHours, checkLibrary ?: other.checkLibrary, multipleNames ?: other.multipleNames,
        downloadSubtitle ?: other.downloadSubtitle, torrentTag ?: other.torrentTag,
    )
}

/** 订阅与搜索系统设置聚合状态。 */
@Serializable
data class SubscribeSearchSettingsDto(
    val rssSiteIds: List<Int> = emptyList(),
    val indexerSiteIds: List<Int> = emptyList(),
    val musicIndexerSiteIds: List<Int> = emptyList(),
    val musicRssSiteIds: List<Int> = emptyList(),
    val policy: SubscriptionPolicy = SubscriptionPolicy(),
    val strategy: String? = null,
    @kotlinx.serialization.Transient internal val sessionOwner: Any? = null,
    val filterRuleGroups: List<FilterRuleGroupDto> = emptyList(),
    val subscribeRuleGroups: List<String> = emptyList(),
    val bestVersionRuleGroups: List<String> = emptyList(),
    val searchRuleGroups: List<String> = emptyList(),
    val ruleGroupsLoaded: Boolean = false,
    val loadedValues: Map<String, String> = emptyMap(),
) {
    /** 当前草稿的字段值；只与成功读取的原值比较，未知字段不可写回。 */
    fun editableValues(): Map<String, String> = mapOf(
        "RssSites" to kotlinx.serialization.json.JsonArray(rssSiteIds.map { kotlinx.serialization.json.JsonPrimitive(it) }).toString(),
        "MusicIndexerSites" to kotlinx.serialization.json.JsonArray(musicIndexerSiteIds.map { kotlinx.serialization.json.JsonPrimitive(it) }).toString(),
        "MusicRssSites" to kotlinx.serialization.json.JsonArray(musicRssSiteIds.map { kotlinx.serialization.json.JsonPrimitive(it) }).toString(),
        "IndexerSites" to kotlinx.serialization.json.JsonArray(indexerSiteIds.map { kotlinx.serialization.json.JsonPrimitive(it) }).toString(),
        "SubscribeSearchStrategy" to JsonPrimitive(strategy).toString(),
        "SubscribeFilterRuleGroups" to kotlinx.serialization.json.JsonArray(subscribeRuleGroups.distinct().map { kotlinx.serialization.json.JsonPrimitive(it) }).toString(),
        "BestVersionFilterRuleGroups" to kotlinx.serialization.json.JsonArray(bestVersionRuleGroups.distinct().map { kotlinx.serialization.json.JsonPrimitive(it) }).toString(),
        "SearchFilterRuleGroups" to kotlinx.serialization.json.JsonArray(searchRuleGroups.distinct().map { kotlinx.serialization.json.JsonPrimitive(it) }).toString(),
    ) + policy.values().filterKeys { it != "SUBSCRIBE_SEARCH_INTERVAL" || policy.timedSearch == true }

    /** 规则、站点和各环境字段均可独立补读。 */
    fun needsReload(music: Boolean): Boolean = !ruleGroupsLoaded || strategy == null ||
        policy.values().size != 8 || "RssSites" !in loadedValues || "IndexerSites" !in loadedValues ||
        (music && ("MusicIndexerSites" !in loadedValues || "MusicRssSites" !in loadedValues))

    /** 仅返回已经成功读取且被用户改变的字段。 */
    fun changedValues(): Map<String, String> = editableValues().filter { (key, value) -> loadedValues[key]?.let { it != value } == true }

    /** 重试只补齐未知字段，保留已加载字段的原值和用户草稿。 */
    fun mergeUnread(reloaded: SubscribeSearchSettingsDto): SubscribeSearchSettingsDto = when {
        sessionOwner !== reloaded.sessionOwner -> reloaded
        else -> copy(
            rssSiteIds = if ("RssSites" in loadedValues) rssSiteIds else reloaded.rssSiteIds,
            musicIndexerSiteIds = if ("MusicIndexerSites" in loadedValues) musicIndexerSiteIds else reloaded.musicIndexerSiteIds,
            musicRssSiteIds = if ("MusicRssSites" in loadedValues) musicRssSiteIds else reloaded.musicRssSiteIds,
            indexerSiteIds = if ("IndexerSites" in loadedValues) indexerSiteIds else reloaded.indexerSiteIds,
            policy = policy.mergeUnread(reloaded.policy),
            strategy = strategy ?: reloaded.strategy,
            subscribeRuleGroups = if ("SubscribeFilterRuleGroups" in loadedValues) subscribeRuleGroups else reloaded.subscribeRuleGroups,
            bestVersionRuleGroups = if ("BestVersionFilterRuleGroups" in loadedValues) bestVersionRuleGroups else reloaded.bestVersionRuleGroups,
            searchRuleGroups = if ("SearchFilterRuleGroups" in loadedValues) searchRuleGroups else reloaded.searchRuleGroups,
            filterRuleGroups = if (ruleGroupsLoaded) filterRuleGroups else reloaded.filterRuleGroups,
            ruleGroupsLoaded = ruleGroupsLoaded || reloaded.ruleGroupsLoaded,
            loadedValues = reloaded.loadedValues + loadedValues,
        )
    }
}

/** 逐字段保存回执，成功字段推进原值，失败字段继续保留待保存草稿。 */
data class SubscribeSearchSettingsSaveResult(
    val settings: SubscribeSearchSettingsDto,
    val failedKeys: Set<String> = emptySet(),
) {
    val success: Boolean get() = failedKeys.isEmpty()
}

/** 插件仪表盘元信息。 */
@Serializable
data class PluginDashboardMetaDto(
    val id: String = "",
    val key: String = "",
    val name: String = "",
)

/** 工作流与节点定义。 */
@Serializable
data class WorkflowActionDto(
    val id: String = "",
    val type: String = "",
    val name: String = "",
    val description: String = "",
    val x: Float = 0f,
    val y: Float = 0f,
    val paramCount: Int = 0,
    val dataJson: String = "{}",
    val timeout: Int? = null,
    val failPolicy: String? = null,
    val rawJson: String = "{}",
)

/** 工作流完整定义中的有向连线。 */
@Serializable
data class WorkflowFlowEdgeDto(
    val id: String = "",
    val source: String = "",
    val target: String = "",
    val animated: Boolean = true,
    val condition: String? = null,
    val rawJson: String = "{}",
)

/** 可添加的工作流动作类型及默认参数。 */
@Serializable
data class WorkflowActionCatalogDto(
    val type: String = "",
    val name: String = "",
    val description: String = "",
    val dataJson: String = "{}",
)

/** 工作流定义；只有详情成功读取后才允许整体写回。 */
@Serializable
data class WorkflowItemDto(
    val id: Int = 0,
    @SerialName("definition_revision") val definitionRevision: Int? = null,
    val name: String = "",
    val description: String = "",
    val timer: String = "",
    @SerialName("trigger_type") val triggerType: String = "timer",
    @SerialName("event_type") val eventType: String = "",
    val state: String = "P",
    val result: String = "",
    @SerialName("run_count") val runCount: Int = 0,
    val actions: List<WorkflowActionDto> = emptyList(),
    val flows: List<WorkflowFlowEdgeDto> = emptyList(),
    val definitionLoaded: Boolean = false,
    val rawJson: String = "{}",
)

/** 定义写入回执；成功时返回可供下一次保存使用的版本，无改动时保留原版本。 */
data class WorkflowUpdateResult(
    val success: Boolean,
    val message: String,
    val definitionRevision: Int? = null,
)

/** 插件列表条目。 */
@Serializable
data class PluginItemDto(
    val id: String = "",
    @SerialName("plugin_name") val name: String = "",
    @SerialName("plugin_desc") val desc: String = "",
    @SerialName("plugin_version") val version: String = "1.0.0",
    @SerialName("plugin_author") val author: String = "",
    @SerialName("plugin_icon") val icon: String? = null,
    @SerialName("plugin_color") val color: String? = null,
    val labels: List<String> = emptyList(),
    val installed: Boolean = false,
    val state: Boolean = false,
    @SerialName("has_page") val hasPage: Boolean = false,
    @SerialName("has_update") val hasUpdate: Boolean = false,
    @SerialName("render_mode") val renderMode: String = "vuetify",
    @SerialName("repo_url") val repoUrl: String = "",
    @SerialName("source_plugin_id") val sourcePluginId: String = "",
    @SerialName("install_count") val installCount: Int = 0,
    @SerialName("add_time") val addTime: Int = 0,
    @SerialName("average_rating") val averageRating: Double = 0.0,
    @SerialName("rating_count") val ratingCount: Int = 0,
    @SerialName("author_url") val authorUrl: String? = null,
    @SerialName("plugin_readme") val readmeUrl: String? = null,
    @SerialName("runtime_status") val runtimeState: String? = null,
    @SerialName("runtime_message") val runtimeMessage: String? = null,
    @SerialName("is_instance") val isInstance: Boolean = false,
    @SerialName("instance_mode") val instanceMode: String? = null,
    @SerialName("is_default_target") val isDefaultTarget: Boolean = false,
    @SerialName("is_enabled") val isEnabled: Boolean = true,
    @SerialName("log_level_effective") val logLevelEffective: String? = null,
    @SerialName("release") val releaseSupported: Boolean = false,
)

/** 消息中心通知条目。 */
@Serializable
data class SystemMessageDto(
    val id: String = "",
    val title: String = "",
    val text: String = "",
    val date: String = "",
    val category: String = "系统",
    val image: String? = null,
)

/** 服务端已发送的系统与插件通知增量同步条目（`GET /api/v1/message/notification`）。 */
@Serializable
data class SentNotificationItemDto(
    val numericId: Long? = null,
    val stableKey: String = "",
    val title: String = "",
    val text: String = "",
    val category: String = "系统",
    val source: String = "",
    val channel: String = "",
    val userid: String = "",
    val regTime: String = "",
    val route: String = "/?shotcut=message",
    val image: String? = null,
)

/** 定时服务条目。 */
@Serializable
data class ScheduledServiceDto(
    val id: String = "",
    val name: String = "",
    val provider: String = "",
    val status: String = "等待",
    val nextRun: String = "",
    val statusI18n: String = "",
    val isRunning: Boolean = false,
    val progressEnabled: Boolean = false,
    val progressStatus: String = "",
    val progressStartedAt: String = "",
    val progressFinishedAt: String = "",
    val progressSuccess: Boolean? = null,
    val progressError: String = "",
)

/** AI 智能助手结构化工具调用条目（支持分组折叠与运行/完成/出错状态）。 */
@Serializable
data class AgentToolEntryDto(
    val id: String = "",
    val toolName: String = "",
    val message: String = "",
    val structured: Boolean = true,
    val status: String = "running", // "running" | "done" | "error"
)

/** AI 智能助手附件（图片 / 文件 / 语音，含上传引用与下载地址）。 */
@Serializable
data class AgentAttachmentDto(
    val kind: String = "file", // "image" | "audio" | "file"
    val ref: String = "",
    val url: String = "",
    val downloadUrl: String = "",
    val name: String = "",
    val mimeType: String = "",
    val size: Long = 0L,
    @SerialName("sha256") val sha256: String = "",
    val localPath: String = "",
)

/** AI 智能助手交互选择按钮与卡片。 */
@Serializable
data class AgentChoiceButtonDto(
    val label: String = "",
    val callbackData: String = "",
)

@Serializable
data class AgentChoiceCardDto(
    val id: String = "",
    val title: String = "",
    val buttons: List<AgentChoiceButtonDto> = emptyList(),
    val selectedLabel: String? = null,
)

/** AI 智能助手历史会话摘要。 */
@Serializable
data class AgentSessionSummaryDto(
    val sessionId: String = "",
    val title: String = "新对话",
    val updatedAt: String = "",
    val messageCount: Int = 0,
    val isProcessing: Boolean = false,
)

/** AI 智能助手斜杠命令项。 */
@Serializable
data class AgentCommandDto(
    val command: String = "",
    val description: String = "",
)

/** AI 智能助手对话消息（全量对齐 iOS：工具分组 + 附件 + 交互卡片 + 保护模式）。 */
@Serializable
data class AgentChatMessageDto(
    val id: String,
    val role: String, // "user" | "assistant"
    val content: String,
    val thinkingText: String? = null,
    val thinkingSeconds: Int = 0,
    val toolCalls: List<String> = emptyList(),
    val tools: List<AgentToolEntryDto> = emptyList(),
    val attachments: List<AgentAttachmentDto> = emptyList(),
    val choices: List<AgentChoiceCardDto> = emptyList(),
    val quickOptions: List<String> = emptyList(),
    val isProtected: Boolean = false,
    val isStreaming: Boolean = false,
)

/** 后端 `GET /api/v1/plugin/agent_pets` 返回的单个助手形象声明（v1）。 */
@Serializable
/** 描述服务端公布的插件助手形象及其远程入口。 */
data class AgentPetDeclarationDto(
    val pluginId: String,
    val sourcePluginId: String = pluginId,
    val pluginName: String = pluginId,
    val key: String,
    val name: String,
    val description: String = "",
    val mode: String = "renderer", // "stage" | "renderer"
    val component: String = "AgentPet",
    val apiVersion: Int = 1,
    val previewUrl: String? = null,
    val avatarUrl: String? = null,
    val remoteUrl: String? = null,
    val pluginVersion: String? = null,
    val bubbles: String? = null,
    val randomActions: List<String>? = null,
) {
    val id: String get() = "$pluginId:$key"
    val isStageMode: Boolean get() = mode == "stage"
    val normalizedComponent: String get() = component.trim().removePrefix("./").ifBlank { "AgentPet" }
}

/**
 * 后端 `/api/v1/system/global/user` 返回的用户可见全局策略：
 * - `enabled` / `hideEntry` / `defaultPetId`：AI 智能助手开关、入口可见性与默认形象；
 * - `resourceSearchEnabled`：`APP_RESOURCE_SEARCH_ENABLE` 开关，缺失或旧版后端兼容默认 `true`。
 */
data class AgentGlobalPolicyDto(
    val enabled: Boolean = false,
    val hideEntry: Boolean = false,
    val defaultPetId: String = "",
    val resourceSearchEnabled: Boolean = true,
    /** 音乐全局开关，旧后端缺省时保持开启。 */
    val musicEnabled: Boolean = true,
    /** APP 助手总开关，旧后端未返回时保持开启。 */
    val appAgentEnabled: Boolean = true,
) {
    /** 仅当后端启用了 Agent 且未隐藏全局悬浮入口时，才允许展示悬浮智能助手与形象开关。 */
    val canShowFloatingAssistant: Boolean get() = appAgentEnabled && enabled && !hideEntry

    /** 仅当后端允许展示悬浮助手入口时在设置中提供入口形象显示开关。 */
    fun canShowAssistantSettings(isAdmin: Boolean = false): Boolean =
        canShowFloatingAssistant
}

/** 按稳定模块标识和目录类型识别站点及下载器检查，避免依赖本地化名称。 */
fun isResourceHealthModule(moduleId: String, moduleType: String = ""): Boolean =
    moduleId.trim().lowercase() in setOf("indexermodule", "subtitlemodule", "indexer", "subtitle",
        "qbittorrentmodule", "transmissionmodule", "rtorrentmodule") ||
        moduleType.trim().lowercase() in setOf("indexer", "site", "downloader")

/** 用户保存在 `user/config/AgentPet` 中的形象选择。 */
sealed interface AgentPetSelection {
    data object FollowDefault : AgentPetSelection
    data object Builtin : AgentPetSelection
        /** 标识由插件 ID 与形象键唯一确定的插件助手。 */
    data class Plugin(val pluginId: String, val key: String) : AgentPetSelection
}

/** 手动整理预览中的文件、路径和单条结果。 */
@Serializable
data class ManualTransferPreviewItemDto(
    val src: String = "",
    val dest: String = "",
    val title: String = "",
    val seasonEpisode: String = "",
    val success: Boolean? = null,
    val status: String = "",
    val message: String = "",
)

/** 后端计算的目标路径、整理方式和目录策略。 */
@Serializable
data class ManualTransferTargetHintDto(
    val targetStorage: String = "",
    val targetPath: String = "",
    val transferType: String = "",
    val scrape: Boolean? = null,
    val libraryTypeFolder: Boolean? = null,
    val libraryCategoryFolder: Boolean? = null,
)

/** 手动整理的历史匹配数量与重整建议。 */
@Serializable
data class ManualTransferHistoryHintDto(
    val historyCount: Int = 0,
    val reorganize: Boolean = false,
)

/** 资源搜索筛选结果组（经 Rust 9 维筛选与同规格分组）。 */
@Serializable
data class ResourceItemDto(
    val id: String = "",
    val title: String = "",
    @SerialName("site_name") val siteName: String = "",
    val size: Long = 0L,
    val seeders: Int = 0,
    val peers: Int = 0,
    @SerialName("resource_pix") val resourcePix: String = "",
    @SerialName("resource_type") val resourceType: String = "",
    @SerialName("video_encode") val videoEncode: String = "",
    @SerialName("audio_encode") val audioEncode: String = "",
    @SerialName("resource_team") val resourceTeam: String = "",
    val edition: String = "",
    val downloadvolumefactor: Double = 1.0,
    val uploadvolumefactor: Double = 1.0,
    val labels: List<String> = emptyList(),
    val description: String = "",
    val enclosure: String = "",
    val mediaTitle: String = "",
    val mediaYear: String = "",
    val mediaType: String = "",
    val seasonEpisode: String = "",
)

@Serializable
data class ResourceFilterOptionsDto(
    val sites: List<String> = emptyList(),
    val resolutions: List<String> = emptyList(),
    val resourceTypes: List<String> = emptyList(),
    val videoEncodes: List<String> = emptyList(),
    val audioEncodes: List<String> = emptyList(),
    val editions: List<String> = emptyList(),
    val teams: List<String> = emptyList(),
    val promotions: List<String> = emptyList(),
    val labels: List<String> = emptyList(),
)

@Serializable
data class ResourceGroupDto(
    val key: String = "",
    val primary: ResourceItemDto = ResourceItemDto(),
    val items: List<ResourceItemDto> = emptyList(),
    val totalSeeders: Int = 0,
)

@Serializable
data class ResourceFilterResultDto(
    val totalCount: Int = 0,
    val filteredCount: Int = 0,
    val options: ResourceFilterOptionsDto = ResourceFilterOptionsDto(),
    val groups: List<ResourceGroupDto> = emptyList(),
)

/** 影视演职员 / 人物条目。 */
@Serializable
data class MediaPersonDto(
    val id: String = "",
    val name: String = "",
    val character: String = "",
    val department: String = "",
    val profilePath: String? = null,
    val biography: String = "",
    val birthday: String = "",
    val placeOfBirth: String = "",
    val source: String = "themoviedb",
)

/** 后端媒体搜索来源目录项（对应 `GET /api/v1/media/source`）。 */
@Serializable
data class MediaSearchSourceDto(
    val id: String = "",
    val name: String = "",
    val mediaTypes: List<String> = listOf("电影", "电视剧"),
) {
    val displayName: String
        get() {
            val trimmed = name.trim()
            return if (trimmed.equals("tmdb", ignoreCase = true) || trimmed.equals("themoviedb", ignoreCase = true)) {
                "TheMovieDB"
            } else {
                trimmed.ifBlank { id }
            }
        }

    /** 判断该搜索源是否支持指定搜索域（对齐 iOS `NativeMediaSourceOption.supports`）。 */
    fun supports(kind: String): Boolean {
        val lowerId = id.lowercase()
        if (kind == "collection") return lowerId == "themoviedb"
        if (kind == "person") return lowerId in setOf("themoviedb", "douban", "musicbrainz")
        val types = (mediaTypes.ifEmpty { listOf("电影", "电视剧") }).map { it.lowercase() }
        if (kind == "music") return "音乐" in types || "music" in types
        return types.any { it in setOf("电影", "电视剧", "movie", "tv") }
    }
}

/** 电视剧分季信息。 */
@Serializable
data class MediaSeasonDto(
    val seasonNumber: Int = 1,
    val name: String = "",
    val overview: String = "",
    val airDate: String = "",
    val episodeCount: Int = 0,
    val posterPath: String? = null,
    val voteAverage: Double = 0.0,
)

/** 电视剧单集信息。 */
@Serializable
data class MediaEpisodeDto(
    val episodeNumber: Int = 1,
    val name: String = "",
    val overview: String = "",
    val airDate: String = "",
    val runtime: Int? = null,
    val stillPath: String? = null,
    val voteAverage: Double = 0.0,
)

/** 音乐专辑 / 榜单条目；区分服务端专辑身份与缺少 ID 时的展示后备信息。 */
@Serializable
data class MusicAlbumDto(
    val id: String = "",
    val albumId: String = "",
    val releaseId: String? = null,
    val title: String = "",
    val artist: String = "",
    val artistId: String? = null,
    val year: String = "",
    val albumType: String = "",
    val totalTracks: Int = 0,
    val coverUrl: String? = null,
    val source: String = "douban",
    val voteAverage: Double = 0.0,
    val overview: String = "",
    /** 是否具有服务端 ID；解析器以标题兼容旧响应时必须显式设为 false。 */
    val hasServerIdentity: Boolean = id.isNotBlank() || albumId.isNotBlank(),
) {
    /** 用于查询 `/api/v1/music/album/{id}` 的首选专辑标识。 */
    val lookupAlbumId: String
        get() = albumId.ifBlank { id }

    /**
     * 音乐列表和去重共用的稳定身份；真实专辑不依赖可变标题，具体发行版保持独立。
     * 缺少服务端 ID 时按来源、标题、艺人、年份和专辑类型区分，长度前缀避免分隔符碰撞。
     */
    val listIdentity: String
        get() = buildString {
            append(if (hasServerIdentity) "music:server:" else "music:metadata:")
            val components = if (hasServerIdentity) {
                listOf(source, lookupAlbumId, releaseId.orEmpty())
            } else {
                listOf(source, title, artist, year, albumType)
            }
            for (component in components) {
                append(component.length)
                append(':')
                append(component)
            }
        }
}

/** 按列表稳定身份保留首次出现的专辑与原榜单顺序，不合并不同来源或具体发行版本。 */
fun List<MusicAlbumDto>.distinctMusicAlbums(): List<MusicAlbumDto> = distinctBy { it.listIdentity }

/** 音乐专辑单首曲目信息。 */
@Serializable
data class MusicTrackDto(
    val id: String = "",
    val title: String = "",
    val artist: String = "",
    val discNumber: Int = 1,
    val trackNumber: Int = 0,
    val durationSeconds: Int = 0,
)

/** 音乐专辑完整详情（对应 `GET /api/v1/music/album/{id}`）。 */
@Serializable
data class MusicAlbumDetailDto(
    val id: String = "",
    val title: String = "",
    val artist: String = "",
    val artists: List<String> = emptyList(),
    val artistIds: List<String> = emptyList(),
    val albumType: String = "",
    val year: String = "",
    val totalTracks: Int = 0,
    val coverUrl: String? = null,
    val overview: String = "",
    val source: String = "musicbrainz",
    val tracks: List<MusicTrackDto> = emptyList(),
)

/** 音乐艺术家资料与专辑作品（对应 `GET /api/v1/music/artist/{id}` 与 `/albums`）。 */
@Serializable
data class MusicArtistDetailDto(
    val id: String = "",
    val name: String = "",
    val country: String = "",
    val area: String = "",
    val lifeSpan: String = "",
    val imageUrl: String? = null,
    val overview: String = "",
    val source: String = "musicbrainz",
    val albums: List<MusicAlbumDto> = emptyList(),
)

/** 社区工作流分享条目。 */
@Serializable
data class WorkflowShareDto(
    val id: Int = 0,
    val name: String = "",
    val description: String = "",
    val shareTitle: String = "",
    val shareComment: String = "",
    val shareUser: String = "",
    val count: Int = 0,
    val date: String = "",
    val rawJson: String = "",
) {
    /** 优先以分享记录 ID 去重，旧数据没有 ID 时保留名称对应的记录。 */
    val listKey: String get() = if (id > 0) "id:$id" else "name:$name"
}

/** 社区工作流的一页结果，续页状态按服务端原始条数计算。 */
data class WorkflowSharePageDto(val items: List<WorkflowShareDto>, val hasMore: Boolean)

/** 整理队列任务条目。 */
@Serializable
data class TransferQueueItemDto(
    val title: String = "",
    val src: String = "",
    val dest: String = "",
    val state: String = "",
    val size: Long = 0L,
    val storage: String = "",
    val type: String = "dir",
    val path: String = "",
    val name: String = "",
    val fileItemJson: String = "",
)

/** 媒体服务器客户端摘要（对应 `GET /api/v1/mediaserver/clients`）。 */
@Serializable
data class MediaServerClientDto(
    val name: String = "",
    val type: String = "",
)

/** 媒体服务器媒体库条目（对应 `GET /api/v1/mediaserver/library`）。 */
@Serializable
data class MediaServerLibraryDto(
    val id: String = "",
    val name: String = "",
    val type: String = "",
    val itemCount: Int? = null,
    val server: String = "",
    val serverType: String = "",
    val imageUrl: String? = null,
    val link: String? = null,
    /** 电视端只用管理员设置的分库封面替代首项背景。 */
    val hasLocalCover: Boolean = false,
)

/** 媒体服务器浏览网格、季列表与单集列表通用条目（对应 `/mediaserver/browse`、`/seasons`、`/season-episodes`）。 */
@Serializable
data class MediaServerBrowseItemDto(
    val itemId: String = "",
    val title: String = "",
    val originalTitle: String = "",
    val subtitle: String = "",
    val overview: String = "",
    val type: String = "",
    val mediaType: String = "",
    val year: String = "",
    val premiereDate: String = "",
    val imageUrl: String? = null,
    val poster: String? = null,
    val backdrop: String? = null,
    val thumb: String? = null,
    val server: String = "",
    val serverType: String = "",
    val durationMs: Long? = null,
    val seriesId: String? = null,
    val seriesName: String = "",
    val seasonId: String? = null,
    val seasonNumber: Int? = null,
    val episodeNumber: Int? = null,
    val childCount: Int? = null,
    val played: Boolean = false,
    /** 服务端明确给出布尔观看状态，缺失时不推断未播放。 */
    val playedKnown: Boolean = false,
    val playedPercentage: Double = 0.0,
    val resumePositionMs: Long = 0L,
    val userRating: Double = 0.0,
    val unplayedCount: Int? = null,
    val tmdbId: Int? = null,
    val mediaId: String? = null,
    val favorite: Boolean? = null,
    val artist: String = "",
    val album: String = "",
    val discNumber: Int? = null,
    val trackNumber: Int? = null,
) {
    /** 是否为音乐专辑条目。 */
    val isMusicAlbum: Boolean
        get() = type.equals("MusicAlbum", ignoreCase = true) || mediaType.equals("MusicAlbum", ignoreCase = true)

    /** 是否为音频单曲条目。 */
    val isAudioTrack: Boolean
        get() = type.equals("Audio", ignoreCase = true) || mediaType.equals("Audio", ignoreCase = true)

    /** 是否属于音乐类型条目（专辑、单曲或艺人）。 */
    val isMusicItem: Boolean
        get() = isMusicAlbum || isAudioTrack || type.equals("MusicArtist", ignoreCase = true)

    /** 音乐条目展示用艺人名，缺失时回退服务端下发的副标题。 */
    val resolvedArtist: String
        get() = artist.trim().ifBlank { subtitle.trim() }

    /** 规范化碟片序号（优先 `disc_number`，兼容回退 `season_number`）。 */
    val effectiveDiscNumber: Int?
        get() = (discNumber ?: seasonNumber)?.takeIf { it > 0 }

    /** 规范化曲目序号（优先 `track_number`，兼容回退 `episode_number`）。 */
    val effectiveTrackNumber: Int?
        get() = (trackNumber ?: episodeNumber)?.takeIf { it > 0 }

    /** 仅整剧和单季使用自身的非负未看集数，不从 childCount 或进度推算。 */
    val unplayedEpisodeCount: Int?
        get() = unplayedCount?.takeIf { it >= 0 && type.lowercase() in setOf("series", "season") }

    /** 与最新入库一致：正数未看计数优先，明确看完时才显示勾选。 */
    val showsWatchedBadge: Boolean
        get() = played && (unplayedEpisodeCount ?: 0) == 0
}

/** 媒体服务器筛选候选项（对应 `GET /api/v1/mediaserver/filters`）。 */
@Serializable
data class MediaServerFilterOptionsDto(
    val genres: List<String> = emptyList(),
    val years: List<Int> = emptyList(),
)

/** 媒体服务器分页浏览结果。 */
@Serializable
data class MediaServerBrowsePageDto(
    val items: List<MediaServerBrowseItemDto> = emptyList(),
    val totalCount: Int = 0,
    val hasMore: Boolean = false,
    /** 服务端原始条目推进后的偏移，不以过滤或去重后的可见条目数计算。 */
    val nextStartIndex: Int = items.size,
)

/** 原生播放器外挂字幕项。 */
@Serializable
data class MediaStreamSubtitleDto(
    val subtitleId: String = "",
    val title: String = "",
    val language: String = "",
    val url: String = "",
)

/** 后端协商下发的单条候选播放路由（与 Rust `PlaybackRouteCandidate` 1:1 对齐）。 */
@Serializable
data class PlaybackRouteDto(
    val kind: String = "mp_proxy",
    val url: String = "",
    @SerialName("probe_url") val probeUrl: String? = null,
    val headers: Map<String, String> = emptyMap(),
    val priority: Int = 100,
    @SerialName("requires_same_origin_auth") val requiresSameOriginAuth: Boolean = false,
)

/** 客户端播放路由偏好设置（与 Rust `PlaybackRoutePreference` 1:1 对齐）。 */
@Serializable
data class PlaybackRoutePreferenceDto(
    @SerialName("prefer_strm_direct") val preferStrmDirect: Boolean = true,
    @SerialName("prefer_server_direct") val preferServerDirect: Boolean = true,
    @SerialName("lan_preferred_max_latency_ms") val lanPreferredMaxLatencyMs: Int = 350,
)

/** 单条直连候选的轻量探测结果（与 Rust `RouteProbeOutcome` 1:1 对齐）。 */
@Serializable
data class RouteProbeOutcomeDto(
    val url: String = "",
    val reachable: Boolean = false,
    @SerialName("latency_ms") val latencyMs: Int? = null,
)

/** 路由规划输出：主播放路由与有序降级队列（与 Rust `PlaybackRoutePlan` 1:1 对齐）。 */
@Serializable
data class PlaybackRoutePlanDto(
    val active: PlaybackRouteDto,
    val fallbacks: List<PlaybackRouteDto> = emptyList(),
    @SerialName("route_label_zh") val routeLabelZh: String = "",
)

/** 以毫秒为单位的章节起点，标题缺省时由界面补充序号。 */
@Serializable
data class PlaybackChapterDto(
    @SerialName("start_ms") val startMs: Long = 0L,
    val title: String = "",
    @SerialName("image_url") val imageUrl: String? = null,
    /** 缺失标志时兼容旧版清单，明确为 false 的真实章节绝不按名称过滤。 */
    @SerialName("preview_only") val previewOnly: Boolean? = null,
)

/** 媒体服务器/音乐播放流清单（对应 `GET /api/v1/mediaserver/stream-info` 与 `/stream-info/music`）。 */
@Serializable
data class MediaPlaybackManifestDto(
    @kotlinx.serialization.Transient val playbackLease: LocalPlaybackLease? = null,
    val itemId: String = "",
    val server: String = "",
    @SerialName("server_type") val serverType: String = "",
    @SerialName("media_source_id") val mediaSourceId: String? = null,
    @SerialName("play_session_id") val playSessionId: String? = null,
    @SerialName("progress_sync_mode") val progressSyncMode: String? = null,
    val mediaType: String = "video",
    val title: String = "",
    val contentUrl: String = "",
    val strmUrl: String? = null,
    val proxyFallbackUrl: String? = null,
    val originUrl: String = "",
    val subtitles: List<MediaStreamSubtitleDto> = emptyList(),
    val chapters: List<PlaybackChapterDto> = emptyList(),
    val lyricsUrl: String? = null,
    val durationMs: Long = 0L,
    val resumePositionMs: Long = 0L,
    val headers: Map<String, String> = emptyMap(),
    val sameOriginHeaders: Map<String, String> = emptyMap(),
    val streamHeaders: Map<String, String> = emptyMap(),
    val activeRouteKind: String = "",
    val fallbackRoutes: List<PlaybackRouteDto> = emptyList(),
    @SerialName("playback_routes") val playbackRoutes: List<PlaybackRouteDto> = emptyList(),
    @SerialName("danmaku_enabled") val danmakuEnabled: Boolean = false,
    @SerialName("series_name") val seriesName: String? = null,
    @SerialName("season_number") val seasonNumber: Int? = null,
    @SerialName("episode_number") val episodeNumber: Int? = null,
    val year: Int? = null,
    @SerialName("tmdb_id") val tmdbId: String? = null,
    @SerialName("file_name") val fileName: String? = null,
    @SerialName("file_size") val fileSize: Long? = null,
)

/** 弹幕本地磁盘缓存统计。 */
@Serializable
data class DanmakuCacheStatsDto(
    @SerialName("file_count") val fileCount: Int = 0,
    @SerialName("total_bytes") val totalBytes: Long = 0L,
    @SerialName("max_mb") val maxMb: Int = 512,
)

/** 管理员弹幕服务脱敏配置快照。 */
@Serializable
data class DanmakuConfigDto(
    val enabled: Boolean = false,
    @SerialName("api_base_url") val apiBaseUrl: String = "",
    @SerialName("auth_mode") val authMode: String = "none",
    @SerialName("app_id") val appId: String = "",
    @SerialName("has_app_secret") val hasAppSecret: Boolean = false,
    @SerialName("token_header") val tokenHeader: String = "Authorization",
    @SerialName("token_prefix") val tokenPrefix: String = "Bearer ",
    @SerialName("has_token") val hasToken: Boolean = false,
    @SerialName("with_related") val withRelated: Boolean = true,
    @SerialName("ch_convert") val chConvert: Int = 1,
    @SerialName("cache_ttl_hours") val cacheTtlHours: Int = 24,
    @SerialName("cache_max_mb") val cacheMaxMb: Int = 512,
    @SerialName("timeout_seconds") val timeoutSeconds: Int = 10,
    @SerialName("use_proxy") val useProxy: Boolean = false,
    @SerialName("verify_tls") val verifyTls: Boolean = true,
    @SerialName("cache_stats") val cacheStats: DanmakuCacheStatsDto = DanmakuCacheStatsDto(),
)

/** 弹幕上游连通性测试回执。 */
@Serializable
data class DanmakuConfigTestResultDto(
    val ok: Boolean = false,
    @SerialName("latency_ms") val latencyMs: Int = 0,
    @SerialName("status_code") val statusCode: Int? = null,
    val message: String = "",
)

/** 弹幕缓存清理回执。 */
@Serializable
data class DanmakuCacheClearResultDto(
    @SerialName("removed_files") val removedFiles: Int = 0,
    @SerialName("freed_bytes") val freedBytes: Long = 0L,
)

/** 单个弹幕分集候选条目。 */
@Serializable
data class DanmakuEpisodeCandidateDto(
    @SerialName("episode_id") val episodeId: Long = 0L,
    @SerialName("anime_id") val animeId: Long? = null,
    @SerialName("anime_title") val animeTitle: String = "",
    @SerialName("episode_title") val episodeTitle: String = "",
    @SerialName("episode_number") val episodeNumber: String? = null,
    @SerialName("anime_type") val animeType: String? = null,
    @SerialName("shift_ms") val shiftMs: Int = 0,
)

/** 弹幕自动匹配或手动绑定查询结果。 */
@Serializable
data class DanmakuMatchResponseDto(
    val matched: Boolean = false,
    @SerialName("from_binding") val fromBinding: Boolean = false,
    @SerialName("shift_ms") val shiftMs: Int = 0,
    val episode: DanmakuEpisodeCandidateDto? = null,
    val candidates: List<DanmakuEpisodeCandidateDto> = emptyList(),
)

/** 手动搜剧返回的作品条目。 */
@Serializable
data class DanmakuAnimeSearchItemDto(
    @SerialName("anime_id") val animeId: Long = 0L,
    @SerialName("anime_title") val animeTitle: String = "",
    @SerialName("anime_type") val animeType: String? = null,
    @SerialName("episode_count") val episodeCount: Int? = null,
    val episodes: List<DanmakuEpisodeCandidateDto> = emptyList(),
)

/** 指定作品的完整分集列表。 */
@Serializable
data class DanmakuBangumiDto(
    @SerialName("anime_id") val animeId: Long = 0L,
    @SerialName("anime_title") val animeTitle: String = "",
    @SerialName("anime_type") val animeType: String? = null,
    val episodes: List<DanmakuEpisodeCandidateDto> = emptyList(),
)

/** 拉取单集弹幕载荷的结果（含 ETag 304 内存复用标记）。 */
data class DanmakuCommentsRawDto(
    val rawJson: String,
    val etag: String? = null,
    val fromCache: Boolean = false,
)

/** 当前用户在单个媒体服务器上的脱敏账号绑定与同步模式状态。 */
@Serializable
data class MediaServerAccountBindingDto(
    val server: String = "",
    @SerialName("server_type") val serverType: String = "",
    @SerialName("sync_mode") val syncMode: String = "none",
    @SerialName("supports_binding") val supportsBinding: Boolean = false,
    val bound: Boolean = false,
    val status: String = "unsupported",
    @SerialName("remote_username") val remoteUsername: String? = null,
    val source: String? = null,
    @SerialName("updated_at") val updatedAt: Long? = null,
)

/** 跨端播放同步状态机持久化快照（对齐 Rust `PlaybackSyncState`）。 */
@Serializable
data class PlaybackSyncStateDto(
    @SerialName("play_session_id") val playSessionId: String = "",
    @SerialName("started_sent") val startedSent: Boolean = false,
    @SerialName("stopped_sent") val stoppedSent: Boolean = false,
    @SerialName("paused_since_ms") val pausedSinceMs: Long? = null,
    @SerialName("last_report_at_ms") val lastReportAtMs: Long? = null,
    @SerialName("last_playing_tick_at_ms") val lastPlayingTickAtMs: Long? = null,
    @SerialName("last_seek_at_ms") val lastSeekAtMs: Long? = null,
    @SerialName("cumulative_playback_time_ms") val cumulativePlaybackTimeMs: Long = 0L,
    val seq: Long = 0L,
    @SerialName("last_position_ms") val lastPositionMs: Long = 0L,
    @SerialName("last_audio_stream_index") val lastAudioStreamIndex: Int? = null,
    @SerialName("last_subtitle_stream_index") val lastSubtitleStreamIndex: Int? = null,
)

/** 播放同步单步规划输入（对齐 Rust `PlaybackSyncInput`）。 */
@Serializable
data class PlaybackSyncInputDto(
    val trigger: String,
    @SerialName("now_ms") val nowMs: Long,
    @SerialName("position_ms") val positionMs: Long,
    @SerialName("duration_ms") val durationMs: Long? = null,
    @SerialName("is_paused") val isPaused: Boolean = false,
    @SerialName("audio_stream_index") val audioStreamIndex: Int? = null,
    @SerialName("subtitle_stream_index") val subtitleStreamIndex: Int? = null,
)

/** 播放同步单步规划输出（对齐 Rust `PlaybackSyncDecision`）。 */
@Serializable
data class PlaybackSyncDecisionDto(
    @SerialName("should_report") val shouldReport: Boolean = false,
    val state: String = "playing",
    @SerialName("event_name") val eventName: String? = null,
    @SerialName("is_paused") val isPaused: Boolean = false,
    @SerialName("position_ms") val positionMs: Long = 0L,
    @SerialName("playback_time_ms") val playbackTimeMs: Long = 0L,
    val seq: Long = 0L,
    @SerialName("next_state") val nextState: PlaybackSyncStateDto = PlaybackSyncStateDto(),
)

/** 离线或网络异常时持久化的终态 `stopped` 补报条目（对齐 Rust `PendingPlaybackStop`）。 */
@Serializable
data class PendingPlaybackStopDto(
    val server: String,
    @SerialName("item_id") val itemId: String,
    @SerialName("media_source_id") val mediaSourceId: String? = null,
    @SerialName("position_ms") val positionMs: Long = 0L,
    @SerialName("duration_ms") val durationMs: Long? = null,
    @SerialName("play_session_id") val playSessionId: String? = null,
    @SerialName("playback_time_ms") val playbackTimeMs: Long? = null,
    val seq: Long? = null,
    @SerialName("updated_at_ms") val updatedAtMs: Long = 0L,
)

/** 存储文件播放解析结果：普通文件返回本地缓存 URI，`.strm` 文件解析后返回客户端 HTTP(S) 直链与可选请求头。 */
data class ResolvedStoragePlaybackDto(
    val url: String,
    val isAudio: Boolean,
    val headers: Map<String, String> = emptyMap(),
    val sameOriginHeaders: Map<String, String> = emptyMap(),
    val streamHeaders: Map<String, String> = emptyMap(),
    val originUrl: String = "",
    val proxyFallbackUrl: String? = null,
    val activeRouteKind: String = "",
    val fallbackRoutes: List<PlaybackRouteDto> = emptyList(),
    val itemId: String = "",
    val lyricsUrl: String? = null,
    val title: String = "",
    val tempFilePath: String? = null,
    val isStrmDirect: Boolean = false,
    val fileName: String? = null,
    val strmUrl: String? = null,
)

/** 订阅播映日历单日条目（对应 `GET /api/v1/subscribe/calendar`）。 */
@Serializable
data class CalendarEntryDto(
    val id: String = "",
    val subscribeId: Int = 0,
    val title: String = "",
    val year: String = "",
    val type: String = "电视剧",
    val season: Int? = null,
    val episode: Int? = null,
    val episodeTitle: String = "",
    val airDate: String = "",
    val poster: String? = null,
    val backdrop: String? = null,
    val voteAverage: Double = 0.0,
    val source: String = "themoviedb",
    val tmdbId: Int? = null,
    val doubanId: String? = null,
    val bangumiId: Int? = null,
    val mediaId: String? = null,
    val overview: String = "",
) {
    /** 转换为媒体详情卡片参数，以便点击日历条目直接进入影视详情页。 */
    fun toMediaCardItem(): MediaCardItem = MediaCardItem(
        title = title,
        year = year,
        type = type.ifBlank { "电视剧" },
        overview = overview.ifBlank { episodeTitle },
        posterPath = poster,
        backdropPath = backdrop ?: poster,
        voteAverage = voteAverage,
        source = source.ifBlank { "themoviedb" },
        tmdbId = tmdbId,
        doubanId = doubanId,
        bangumiId = bangumiId,
        mediaId = mediaId,
        releaseDate = airDate,
    )
}

/** 系统模块健康检测条目（对应 `GET /api/v1/module/modulelist` 与 `/moduletest/{id}`）。 */
@Serializable
data class SystemModuleStatusDto(
    val id: String = "",
    val name: String = "",
    val moduleType: String = "",
    val subType: String = "",
    val ok: Boolean? = null,
    val message: String = "待检测",
)

/** 媒体名称识别结果（对应 `GET /api/v1/media/recognize`）。 */
@Serializable
data class RecognizeResultDto(
    val rawTitle: String = "",
    val cnName: String = "",
    val enName: String = "",
    val recognizedTitle: String = "",
    val year: String = "",
    val type: String = "",
    val category: String = "",
    val tmdbId: Int? = null,
    val seasonEpisode: String = "",
    val resourcePix: String = "",
    val resourceType: String = "",
    val videoEncode: String = "",
    val audioEncode: String = "",
    val resourceTeam: String = "",
    val voteAverage: Double = 0.0,
    val posterPath: String? = null,
    val overview: String = "",
) {
    /** 转换为影视详情卡片条目。 */
    fun toMediaCardItem(): MediaCardItem = MediaCardItem(
        title = recognizedTitle.ifBlank { cnName.ifBlank { enName.ifBlank { rawTitle } } },
        year = year,
        type = type.ifBlank { "电影" },
        overview = overview,
        posterPath = posterPath,
        voteAverage = voteAverage,
        tmdbId = tmdbId,
    )
}

/**
 * 剧集格式识别规则条目（对应系统设置 `EpisodeFormatRuleTable`）。
 * 通过 [rawJson] 保留服务端可能存在的未识别扩展键，保存时原样合并回写。
 */
@Serializable
data class EpisodeFormatRuleDto(
    val name: String = "",
    val enabled: Boolean = true,
    val order: Int = 1,
    val pattern: String = "",
    val minFileSizeMb: Double? = null,
    val rawJson: String = "",
)

/** 过滤规则测试结果（对应 `GET /api/v1/system/ruletest`）。 */
@Serializable
data class RuleTestResultDto(
    val matched: Boolean = false,
    val priority: Int? = null,
    val ruleGroupName: String = "",
    val ruleString: String = "",
    val mediaTitle: String = "",
    val message: String = "",
    val tags: List<String> = emptyList(),
)

/** 网络测试目标节点定义（对应 `GET /api/v1/system/nettest/targets`）。 */
@Serializable
data class NetTestTargetDto(
    val id: String = "",
    val name: String = "",
    val address: String = "",
    val icon: String = "",
)

/** 网络连通性检测结果（对应 `GET /api/v1/system/nettest`）。 */
@Serializable
data class NetTestResultDto(
    val targetId: String = "",
    val name: String = "",
    val url: String = "",
    val proxy: Boolean = false,
    val ok: Boolean = false,
    val latencyMs: Long? = null,
    val message: String = "",
)

/** 渠道授权 5 分钟短效绑定码快照（对应 `/api/v1/authorization`）。 */
@Serializable
data class ChannelBindingCodeDto(
    val code: String = "",
    val expiresInSeconds: Int = 300,
    val commandHint: String = "",
    val createdAtEpochMs: Long = 0L,
)

/** 渠道授权绑定记录条目（对应 `/api/v1/authorization`）。 */
@Serializable
data class ChannelAuthRecordDto(
    val id: String = "",
    val channel: String = "",
    val channelUserId: String = "",
    val channelUsername: String = "",
    val boundUsername: String = "",
    val status: String = "approved", // "pending" | "approved" | "disabled" | "rejected"
    val createdAt: String = "",
    val notificationId: String = "",
    val source: String = "",
    val role: String = "member",
    val scopes: List<String> = emptyList(),
    val origin: String = "",
    val updatedAt: Double = 0.0,
    val channelEnabled: Boolean = true,
)

/** 渠道授权可选通知实例摘要（对应 `/api/v1/authorization/` 中 `channels` 项）。 */
@Serializable
data class AuthorizationChannelDto(
    val id: String = "",
    val name: String = "",
    val channel: String = "",
    val enabled: Boolean = true,
)

/** 渠道授权完整快照（成员列表与可用交互实例目录）。 */
@Serializable
data class ChannelAuthorizationSnapshotDto(
    val members: List<ChannelAuthRecordDto> = emptyList(),
    val channels: List<AuthorizationChannelDto> = emptyList(),
)

/** 渠道授权批量操作回执（对应 `POST /api/v1/authorization/batch`）。 */
@Serializable
data class ChannelMemberBatchResultDto(
    val members: List<ChannelAuthRecordDto> = emptyList(),
    val deletedIds: List<String> = emptyList(),
)

/** 渠道或授权资源乐观锁冲突异常（HTTP 409 Conflict）。 */
class ChannelApiConflictException(message: String) : IllegalStateException(message)

/** 共享渠道连接摘要（对应 `/api/v1/notification/channels` 中 `connections` 项）。 */
@Serializable
data class ChannelConnectionInfoDto(
    val id: String = "",
    val name: String = "",
    val provider: String = "",
    val mode: String = "standard",
    @SerialName("identity_namespace") val identityNamespace: String = "",
    val enabled: Boolean = true,
    val revision: Int = 1,
    @SerialName("credential_status") val credentialStatus: String = "ready",
    @SerialName("inbound_token_configured") val inboundTokenConfigured: Boolean = false,
    @SerialName("can_rotate_credential") val canRotateCredential: Boolean = false,
) {
    /** 当前连接凭据是否处于待核验暂停状态。 */
    val requiresVerification: Boolean get() = credentialStatus == "verification_required"
}

/** 渠道连接可编辑表单（对应 `GET /api/v1/notification/channels/{id}/connection`）。 */
@Serializable
data class ChannelConnectionFormDto(
    val revision: Int = 1,
    val values: Map<String, JsonElement> = emptyMap(),
    @SerialName("editable_fields") val editableFields: List<String> = emptyList(),
)

/** 删除渠道连接前的关联引用计数（对应 `GET /api/v1/notification/channels/{id}/references`）。 */
@Serializable
data class ChannelConnectionReferencesDto(
    @SerialName("member_count") val memberCount: Int = 0,
    @SerialName("task_count") val taskCount: Int = 0,
)

/** 平台模块公开的表单能力描述（对应 `ChannelSettingsView.capabilities` 项）。 */
@Serializable
data class ChannelPlatformCapabilitiesDto(
    @SerialName("rule_kinds") val ruleKinds: List<String> = emptyList(),
    @SerialName("target_kinds") val targetKinds: List<String> = emptyList(),
    @SerialName("account_targets") val accountTargets: Boolean = false,
    @SerialName("legacy_usernames") val legacyUsernames: Boolean = false,
    @SerialName("thread_id") val threadId: Boolean = false,
    @SerialName("rule_labels") val ruleLabels: Map<String, String> = emptyMap(),
    @SerialName("target_labels") val targetLabels: Map<String, String> = emptyMap(),
    @SerialName("interaction_form") val interactionForm: String? = null,
    @SerialName("inbound_token") val inboundToken: Boolean = false,
    @SerialName("login_management") val loginManagement: Boolean = false,
    @SerialName("credential_label") val credentialLabel: String = "",
    @SerialName("credential_action") val credentialAction: String = "",
)

/** 通知投递规则或全局通知的发送时间窗口（24 小时制 `HH:MM`，支持跨午夜）。 */
@Serializable
data class NotificationSendTimeDto(
    val start: String = "00:00",
    val end: String = "23:59",
)

/** 单条通知事件投递规则（对应 `NotificationRule`）。 */
@Serializable
data class NotificationRuleDto(
    val name: String = "",
    @SerialName("send_time") val sendTime: NotificationSendTimeDto? = null,
    @SerialName("message_types") val messageTypes: List<String> = emptyList(),
    val enabled: Boolean = true,
    val audience: String = "any",
    val audiences: List<String>? = null,
    val kind: String = "bound",
    val target: String? = null,
    @SerialName("thread_id") val threadId: String? = null,
    @SerialName("fallback_only") val fallbackOnly: Boolean = false,
    @SerialName("legacy_usernames") val legacyUsernames: List<String> = emptyList(),
    @SerialName("owner_identity") val ownerIdentity: String? = null,
) {
    /** 解析生效的多选通知范围；空列表表示沿用全局设置。 */
    val effectiveAudiences: List<String>
        get() = audiences ?: if (audience == "any" || audience.isBlank()) emptyList() else listOf(audience)
}

/** 渠道通知投递路由配置（对应 `NotificationRoute`）。 */
@Serializable
data class NotificationRouteDto(
    @SerialName("connection_id") val connectionId: String = "",
    @SerialName("identity_namespace") val identityNamespace: String = "",
    val enabled: Boolean = true,
    @SerialName("message_types") val messageTypes: List<String> = emptyList(),
    val rules: List<NotificationRuleDto>? = null,
    val revision: Int = 1,
)

/** 投递规则可选本地账号（对应 `GET /api/v1/notification/channels/notification-accounts`）。 */
@Serializable
data class NotificationRuleAccountDto(
    val identity: String = "",
    val name: String = "",
)

/** 交互匹配条件（用于自动下载规则，对应 `InteractionMatch`）。 */
@Serializable
data class InteractionMatchDto(
    val name: String = "",
    val kind: String = "user",
    val target: String? = null,
    val enabled: Boolean = true,
)

/** 交互准入规则（对应 `AdmissionRule`）。 */
@Serializable
data class AdmissionRuleDto(
    val name: String = "",
    val kind: String = "user",
    val target: String? = null,
    val enabled: Boolean = true,
    val scopes: List<String> = listOf("search"),
)

/** 渠道机器人交互策略（对应 `InteractionPolicy`）。 */
@Serializable
data class InteractionPolicyDto(
    @SerialName("connection_id") val connectionId: String = "",
    @SerialName("identity_namespace") val identityNamespace: String = "",
    val enabled: Boolean = false,
    @SerialName("platform_options") val platformOptions: Map<String, JsonElement> = emptyMap(),
    val admission: String = "manual",
    @SerialName("admission_rules") val admissionRules: List<AdmissionRuleDto> = emptyList(),
    @SerialName("auto_download") val autoDownload: String = "off",
    @SerialName("auto_download_rules") val autoDownloadRules: List<InteractionMatchDto> = emptyList(),
    val revision: Int = 1,
)

/** 通知与机器人交互聚合设置快照（对应 `GET /api/v1/notification/channels`）。 */
@Serializable
data class ChannelSettingsDto(
    val connections: List<ChannelConnectionInfoDto> = emptyList(),
    val notifications: List<NotificationRouteDto> = emptyList(),
    val interactions: List<InteractionPolicyDto> = emptyList(),
    @SerialName("notification_target_kinds") val notificationTargetKinds: Map<String, List<String>> = emptyMap(),
    @SerialName("admission_modes") val admissionModes: Map<String, List<String>> = emptyMap(),
    @SerialName("rule_kinds") val ruleKinds: Map<String, List<String>> = emptyMap(),
    val orders: Map<String, List<String>> = emptyMap(),
    val providers: Map<String, String> = emptyMap(),
    val capabilities: Map<String, ChannelPlatformCapabilitiesDto> = emptyMap(),
    @SerialName("can_edit_provider_config") val canEditProviderConfig: Boolean = true,
    @SerialName("can_delete_connections") val canDeleteConnections: Boolean = true,
) {
    /** 按指定功能视图顺序排列共享连接，未出现在顺序表中的连接追加在末尾。 */
    fun orderedConnections(feature: String = "notification"): List<ChannelConnectionInfoDto> {
        val order = orders[feature].orEmpty()
        if (order.isEmpty()) return connections
        val byId = connections.associateBy { it.id }
        val ordered = order.mapNotNull { byId[it] }
        val seen = ordered.map { it.id }.toSet()
        return ordered + connections.filter { it.id !in seen }
    }

    /** 查找指定连接的通知路由。 */
    fun notificationFor(connectionId: String): NotificationRouteDto? =
        notifications.firstOrNull { it.connectionId == connectionId }

    /** 查找指定连接的机器人交互策略（不支持交互的平台返回 null）。 */
    fun interactionFor(connectionId: String): InteractionPolicyDto? =
        interactions.firstOrNull { it.connectionId == connectionId }
}

/** 全局通知消息类型开关配置（对应 `system/setting/NotificationSwitchs` 项）。 */
@Serializable
data class NotificationSwitchConfigDto(
    val type: String = "",
    val action: String = "admin",
    @SerialName("missing_user") val missingUser: String = "admin",
)

/** 全局通知发送时段配置（对应 `system/setting/NotificationSendTime`）。 */
@Serializable
data class NotificationTimeConfigDto(
    val start: String = "00:00",
    val end: String = "23:59",
)

/** 通知渠道统一管理接口回执（对应 `POST /api/v1/notification/manage`）。 */
data class ChannelManageResultDto(
    val success: Boolean = false,
    val message: String = "",
    val data: JsonElement? = null,
)

/** 媒体库入库、订阅与可直放状态快照（对应 `POST /api/v1/media/status` 及媒体服务器匹配）。 */
@Serializable
data class MediaLibraryStatusDto(
    val inLibrary: Boolean = false,
    val server: String = "",
    val serverType: String = "",
    val itemId: String = "",
    val subscribed: Boolean = false,
    val subscribedSeasons: Map<Int, String> = emptyMap(),
    val subscribeId: Int? = null,
    val seasonSubscribeIds: Map<Int, Int> = emptyMap(),
    val existingEpisodesBySeason: Map<Int, List<Int>> = emptyMap(),
)

/** 订阅关联的下载任务文件信息（对应 `GET /api/v1/subscribe/files/{subscribe_id}` 中的 `download` 项）。 */
@Serializable
data class SubscribeDownloadFileDto(
    val torrentTitle: String = "",
    val siteName: String = "",
    val downloader: String = "",
    val hash: String = "",
    val filePath: String = "",
)

/** 订阅关联的媒体库/存储文件信息（对应 `GET /api/v1/subscribe/files/{subscribe_id}` 中的 `library` 项）。 */
@Serializable
data class SubscribeLibraryFileDto(
    val storage: String = "local",
    val filePath: String = "",
    val server: String? = null,
    val serverType: String? = null,
    val itemid: String? = null,
)

/** 订阅单集（或电影正片 key=0）关联的下载与入库文件分组。 */
@Serializable
data class SubscribeEpisodeFileGroupDto(
    val episodeKey: Int = 0,
    val title: String = "",
    val description: String = "",
    val backdrop: String? = null,
    val download: List<SubscribeDownloadFileDto> = emptyList(),
    val library: List<SubscribeLibraryFileDto> = emptyList(),
)

/** 订阅完整文件详情聚合快照（对应 `GET /api/v1/subscribe/files/{subscribe_id}`）。 */
@Serializable
data class SubscribeFilesInfoDto(
    val subscribe: SubscribeItemDto? = null,
    val episodes: List<SubscribeEpisodeFileGroupDto> = emptyList(),
)

/** 媒体服务器音视频/字幕单轨道信息（覆盖标准字段与可选高阶编码元数据）。 */
@Serializable
data class MediaServerStreamTrackDto(
    val index: Int? = null,
    val type: String = "unknown",
    val codec: String? = null,
    val language: String? = null,
    val title: String? = null,
    val displayTitle: String? = null,
    val isDefault: Boolean = false,
    val isForced: Boolean = false,
    val isExternal: Boolean = false,
    val subtitleId: String? = null,
    val channels: Int? = null,
    val channelLayout: String? = null,
    val bitrate: Long? = null,
    val width: Int? = null,
    val height: Int? = null,
    val videoRange: String? = null,
    val frameRate: String? = null,
    val profile: String? = null,
    val level: String? = null,
    val aspectRatio: String? = null,
    val isInterlaced: Boolean? = null,
    val colorPrimaries: String? = null,
    val colorSpace: String? = null,
    val bitDepth: Int? = null,
    val sampleRate: Int? = null,
) {
    /** 优先采用服务端显式长宽比，缺失时通过宽高最大公约数推导（如 `1920x1080` -> `16:9`）。 */
    val inferredAspectRatio: String?
        get() {
            aspectRatio?.trim()?.takeIf { it.isNotBlank() }?.let { return it }
            val w = width ?: return null
            val h = height ?: return null
            if (w <= 0 || h <= 0) return null
            val g = gcd(w, h)
            val rw = w / g
            val rh = h / g
            return if (rw <= 64 && rh <= 64) {
                "$rw:$rh"
            } else {
                String.format(Locale.US, "%.2f:1", w.toDouble() / h.toDouble())
            }
        }

    /** 格式化轨道码率：视频轨道百万级采用 `14.3mbps`，音频或千位码率采用 `1000kbps`。 */
    val formattedBitrate: String?
        get() {
            val bps = bitrate ?: return null
            if (bps <= 0L) return null
            return if (type.equals("video", ignoreCase = true) && bps >= 1_000_000L) {
                String.format(Locale.US, "%.1fmbps", bps / 1_000_000.0)
            } else if (!type.equals("audio", ignoreCase = true) && bps >= 10_000_000L) {
                String.format(Locale.US, "%.1fmbps", bps / 1_000_000.0)
            } else {
                "${(bps / 1000.0).roundToInt().coerceAtLeast(1)}kbps"
            }
        }

    /** 格式化像素分辨率（如 `1920x1080`）。 */
    val formattedResolution: String?
        get() {
            val w = width ?: return null
            val h = height ?: return null
            return if (w > 0 && h > 0) "${w}x${h}" else null
        }

    companion object {
        private tailrec fun gcd(a: Int, b: Int): Int = if (b == 0) kotlin.math.abs(a) else gcd(b, a % b)
    }
}

/** 媒体服务器单个可播放媒体源版本（对应 `MediaServerMediaSource`）。 */
@Serializable
data class MediaServerSourceDto(
    val id: String = "",
    val name: String = "",
    val container: String = "",
    val size: Long? = null,
    val bitrate: Long? = null,
    val durationMs: Long? = null,
    val streams: List<MediaServerStreamTrackDto> = emptyList(),
)

/** 媒体服务器条目演职员信息（对应 `MediaServerPerson`）。 */
@Serializable
data class MediaServerPersonDto(
    val id: String = "",
    val name: String = "",
    val role: String = "",
    val type: String = "",
    val image: String? = null,
)

/** 单来源评分展示项（如 IMDb / TMDB / 烂番茄影评新鲜度 / 豆瓣 / Bangumi）。 */
@Serializable
data class MediaRatingBadgeDto(
    val source: String = "tmdb",
    val label: String = "",
)

/** 分卷作品的一段，按后端返回顺序使用各自条目与媒体源播放。 */
@Serializable
data class MediaServerPartDto(
    val itemId: String,
    val index: Int,
    val name: String = "",
    val durationMs: Long? = null,
    val path: String? = null,
    val mediaSourceId: String? = null,
)

/** 分卷版本发现规则，媒体源不是独立条目的服务器保持原有语义。 */
object MediaServerMultipart {
    /** 对独立版本条目重新查询详情，禁止串接主版本分卷。 */
    fun detailItemId(itemId: String, sourceId: String?, serverType: String): String =
        if (serverType.lowercase() in setOf("emby", "jellyfin") && !sourceId.isNullOrBlank()) sourceId.trim() else itemId

    /** 旧接口、空队列和不完整队列不展示选段，服务端排序保持原样。 */
    fun playableParts(parts: List<MediaServerPartDto>): List<MediaServerPartDto> =
        parts.takeIf { it.size > 1 && it.all { part -> part.itemId.isNotBlank() } && it.map { part -> part.itemId }.distinct().size == it.size }.orEmpty()
}

/** 媒体服务器条目完整详情（对应 `GET /api/v1/mediaserver/detail`）。 */
@Serializable
data class MediaServerItemDetailDto(
    val itemId: String = "",
    val server: String = "",
    val serverType: String = "",
    val itemType: String = "Movie",
    val mediaType: String = "",
    val title: String = "",
    val originalTitle: String = "",
    val subtitle: String = "",
    val tagline: String = "",
    val overview: String = "",
    val year: String = "",
    val premiereDate: String = "",
    val officialRating: String = "",
    val rating: Double = 0.0,
    val criticRating: Double = 0.0,
    val ratings: List<MediaRatingBadgeDto> = emptyList(),
    val durationMs: Long? = null,
    val poster: String? = null,
    val backdrop: String? = null,
    val thumb: String? = null,
    val logoUrl: String? = null,
    val genres: List<String> = emptyList(),
    val studios: List<String> = emptyList(),
    val people: List<MediaServerPersonDto> = emptyList(),
    val mediaSource: String? = null,
    val mediaId: String? = null,
    val imdbId: String? = null,
    val tmdbId: String? = null,
    val tvdbId: String? = null,
    val doubanId: String? = null,
    val parentId: String? = null,
    val seriesId: String? = null,
    val seriesName: String = "",
    val seasonId: String? = null,
    val seasonName: String = "",
    val seasonNumber: Int? = null,
    val episodeNumber: Int? = null,
    val seasonCount: Int? = null,
    val episodeCount: Int? = null,
    val childCount: Int? = null,
    val played: Boolean = false,
    /** 服务端明确给出布尔观看状态，缺失时不推断未播放。 */
    val playedKnown: Boolean = false,
    val playedPercentage: Double = 0.0,
    val resumePositionMs: Long = 0L,
    val mediaSources: List<MediaServerSourceDto> = emptyList(),
    val partCount: Int? = null,
    val parts: List<MediaServerPartDto> = emptyList(),
    val playUrl: String? = null,
    val canPlay: Boolean = false,
    val favorite: Boolean? = null,
    val artist: String = "",
    val album: String = "",
    val discNumber: Int? = null,
    val trackNumber: Int? = null,
) {
    /** 是否为音乐专辑详情。 */
    val isMusicAlbum: Boolean
        get() = itemType.equals("MusicAlbum", ignoreCase = true) || mediaType.equals("MusicAlbum", ignoreCase = true)

    /** 是否为音频单曲详情。 */
    val isAudioTrack: Boolean
        get() = itemType.equals("Audio", ignoreCase = true) || mediaType.equals("Audio", ignoreCase = true)

    /** 是否属于音乐类型详情（专辑、单曲或艺人）。 */
    val isMusicItem: Boolean
        get() = isMusicAlbum || isAudioTrack || itemType.equals("MusicArtist", ignoreCase = true)

    /** 音乐详情展示用艺人名，缺失时回退副标题。 */
    val resolvedArtist: String
        get() = artist.trim().ifBlank { subtitle.trim() }
}

/** 插件动态注册的推荐榜单数据源（对应 `GET /api/v1/recommend/source`）。 */
@Serializable
data class RecommendSourceDto(
    val name: String = "",
    @SerialName("api_path") val apiPath: String = "",
    val type: String = "",
)

/** 发现页内存会话快照（用于切 Tab 与详情返回时零闪烁保留滚动位置与已加载内容）。 */
data class DiscoverSessionSnapshot(
    val trending: List<MediaCardItem> = emptyList(),
    val movies: List<MediaCardItem> = emptyList(),
    val tvs: List<MediaCardItem> = emptyList(),
    val musicAlbums: List<MusicAlbumDto> = emptyList(),
    val showing: List<MediaCardItem> = emptyList(),
    val top250: List<MediaCardItem> = emptyList(),
    val continueWatching: List<ContinueWatchingItem> = emptyList(),
    val latestItems: List<MediaCardItem> = emptyList(),
    val favoriteItems: List<MediaCardItem> = emptyList(),
    val libraries: List<MediaServerLibraryDto> = emptyList(),
    val heroLogos: Map<String, String> = emptyMap(),
    val heroRatings: Map<String, List<MediaRatingBadgeDto>> = emptyList<Pair<String, List<MediaRatingBadgeDto>>>().toMap(),
    val extraSources: List<RecommendSourceDto> = emptyList(),
    val extraRails: Map<String, List<MediaCardItem>> = emptyMap(),
    /** 最近一次成功读取媒体服务器内容（最新入库 / 我的媒体库 / 继续观看）的时刻，毫秒。 */
    val mediaSyncedAtMs: Long = 0L,
)

/** 探索页筛选维度内存快照。 */
data class ExploreSessionSnapshot(
    val items: List<MediaCardItem> = emptyList(),
    val musicAlbums: List<MusicAlbumDto> = emptyList(),
    val page: Int = 1,
    val hasMore: Boolean = true,
)

/** 仪表盘内存会话快照。 */
data class DashboardSessionSnapshot(
    val stats: DashboardStatsDto = DashboardStatsDto(),
    val communityProfileJson: String? = null,
    val latestMedia: List<MediaCardItem> = emptyList(),
    val schedules: List<ScheduledServiceDto> = emptyList(),
    val pluginMetas: List<PluginDashboardMetaDto> = emptyList(),
    val pluginWidgets: Map<String, String> = emptyMap(),
    val includesDownloaderStats: Boolean = true,
)

/** 工作台内存会话快照。 */
data class WorkspaceSessionSnapshot(
    val stats: DashboardStatsDto = DashboardStatsDto(),
    val activeDownloads: List<DownloadTaskDto> = emptyList(),
    val sites: List<SiteItemDto> = emptyList(),
    val pluginsCount: Int = 0,
    val workflows: List<WorkflowItemDto> = emptyList(),
    val libraries: List<MediaServerLibraryDto> = emptyList(),
    val recentTransfers: List<TransferHistoryDto> = emptyList(),
)


/** 单类服务器更新状态（主程序或站点资源），由服务端后台检查维护。 */
@Serializable
data class SystemUpdateItemDto(
    val type: String = "",
    val state: String = "idle",
    val currentVersion: String? = null,
    val version: String? = null,
    val frontendVersion: String? = null,
    val currentAuthVersion: String? = null,
    val authVersion: String? = null,
    val currentIndexerVersion: String? = null,
    val indexerVersion: String? = null,
    val releaseName: String? = null,
    val releaseNotes: String? = null,
    val publishedAt: String? = null,
    val checkedAt: String? = null,
    val downloadedBytes: Long = 0L,
    val totalBytes: Long = 0L,
    val progress: Int = 0,
    val error: String? = null,
    val canUpdate: Boolean = false,
    val canInstall: Boolean = false,
)

/** 服务器后台更新聚合状态，App 只读取服务端状态，不自行判断版本。 */
@Serializable
data class SystemUpdateStatusDto(
    val supportsBatchUpdate: Boolean = false,
    val autoUpdate: Boolean = false,
    val autoUpdateResource: Boolean = true,
    val state: String = "idle",
    val currentVersion: String = "",
    val version: String? = null,
    val frontendVersion: String? = null,
    val releaseName: String? = null,
    val releaseNotes: String? = null,
    val publishedAt: String? = null,
    val checkedAt: String? = null,
    val downloadedBytes: Long = 0L,
    val totalBytes: Long = 0L,
    val progress: Int = 0,
    val error: String? = null,
    val canUpdate: Boolean = false,
    val canInstall: Boolean = false,
    val updates: List<SystemUpdateItemDto> = emptyList(),
) {
    /** 服务端确认存在可下载或待安装的更新。 */
    val hasPendingUpdate: Boolean
        get() = state == "available" || state == "downloading" || state == "ready" || state == "installing"

    /** 主程序更新项，缺失时回退到聚合状态。 */
    val applicationUpdate: SystemUpdateItemDto?
        get() = updates.firstOrNull { it.type == "application" }

    /** 站点资源更新项。 */
    val resourcesUpdate: SystemUpdateItemDto?
        get() = updates.firstOrNull { it.type == "resources" }
}
