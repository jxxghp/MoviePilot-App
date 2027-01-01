package com.moviepilot.tv

import android.icu.text.Transliterator
import android.os.Build
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * 媒体库客户端拼音/首字母检索器：
 * Emby / Jellyfin / Plex 原生搜索接口不支持中文拼音首字母（如输入 `afd` 搜《阿凡达》），
 * 仅飞牛服务端内置了首字母索引。本索引按当前登录会话懒加载非飞牛视频媒体库并利用系统 ICU
 * `Han-Latin` 生成拼音首字母、分段首字母与全拼，与服务端检索结果并发合并去重，零第三方依赖。
 */
class TvLibraryPinyinIndex(
    private val pinyinProvider: (String) -> String = ::androidHanToLatin,
) {
    private val loadMutex = Mutex()

    @Volatile
    private var entries: List<IndexedMediaEntry> = emptyList()

    @Volatile
    private var loadedAtMs: Long = 0L

    /** 懒加载并缓存当前会话下 Emby/Jellyfin/Plex 等视频媒体库条目；10 分钟内复用内存缓存。 */
    suspend fun ensureLoaded(repository: MoviePilotRepository, forceRefresh: Boolean = false) {
        val now = System.currentTimeMillis()
        if (!forceRefresh && entries.isNotEmpty() && now - loadedAtMs < CACHE_TTL_MS) return
        loadMutex.withLock {
            val checkNow = System.currentTimeMillis()
            if (!forceRefresh && entries.isNotEmpty() && checkNow - loadedAtMs < CACHE_TTL_MS) return
            val fetched = fetchIndexableItems(repository)
            if (fetched.isNotEmpty()) {
                entries = withContext(Dispatchers.Default) {
                    fetched.map { buildIndexedEntry(it, pinyinProvider) }
                }
                loadedAtMs = System.currentTimeMillis()
            }
        }
    }

    /** 直接使用指定卡片列表建立内存索引（便于单元测试或外部预热）。 */
    internal fun seedForTest(items: List<MediaCardItem>, originalTitles: Map<String, String> = emptyMap()) {
        entries = items.map { card ->
            buildIndexedEntry(
                IndexableSource(
                    card = card,
                    originalTitle = originalTitles[card.serverItemId.orEmpty()].orEmpty(),
                ),
                pinyinProvider,
            )
        }
        loadedAtMs = System.currentTimeMillis()
    }

    /** 确保索引就绪后执行本地拼音首字母/全拼/片名匹配，按相关度排序返回。 */
    suspend fun searchWithLoad(
        repository: MoviePilotRepository,
        query: String,
        limit: Int = 40,
    ): List<MediaCardItem> {
        val normalized = normalizeAsciiQuery(query)
        if (normalized.isEmpty()) return emptyList()
        ensureLoaded(repository)
        return searchLoaded(query, limit)
    }

    /** 在已加载的内存索引中执行零延迟检索。 */
    fun searchLoaded(query: String, limit: Int = 40): List<MediaCardItem> {
        val clean = query.trim().lowercase(Locale.ROOT)
        val ascii = normalizeAsciiQuery(query)
        if (clean.isEmpty() || entries.isEmpty()) return emptyList()
        val scored = ArrayList<Pair<Int, IndexedMediaEntry>>()
        for (entry in entries) {
            val rank = entry.matchRank(clean, ascii)
            if (rank != Int.MAX_VALUE) {
                scored.add(rank to entry)
            }
        }
        scored.sortWith(
            compareBy<Pair<Int, IndexedMediaEntry>>(
                { it.first },
                { if (it.second.card.posterPath.isNullOrBlank()) 1 else 0 },
                { -(it.second.card.year.toIntOrNull() ?: 0) },
                { it.second.card.title.length },
            ),
        )
        return scored.take(limit).map { it.second.card }
    }

    private suspend fun fetchIndexableItems(repository: MoviePilotRepository): List<IndexableSource> {
        // 先筛掉飞牛等服务端原生支持拼音的实例，再仅针对 Emby/Jellyfin/Plex 并发拉取媒体库，避免慢实例拖慢整体索引。
        val targetClients = runCatching { repository.fetchMediaServerClients() }.getOrDefault(emptyList())
            .filter { client ->
                val srvType = client.type.lowercase(Locale.ROOT)
                val srvName = client.name.lowercase(Locale.ROOT)
                val isFnos = srvType == "fnos" || srvName.contains("飞牛") || srvName == "fnos"
                client.name.isNotBlank() && !isFnos
            }
        val libraries = if (targetClients.isNotEmpty()) {
            coroutineScope {
                targetClients.map { client ->
                    async {
                        runCatching { repository.fetchMediaServerLibraries(server = client.name) }
                            .getOrDefault(emptyList())
                    }
                }.awaitAll().flatten()
            }
        } else {
            emptyList()
        }.filter { lib ->
            val libType = lib.type.lowercase(Locale.ROOT)
            val isMusic = libType.contains("music") || libType.contains("音乐") || libType.contains("audio")
            !isMusic && lib.id.isNotBlank() && lib.server.isNotBlank()
        }
        if (libraries.isEmpty()) return emptyList()
        val seen = LinkedHashMap<String, IndexableSource>()
        val totalFetched = AtomicInteger(0)
        val concurrencyGate = Semaphore(MAX_CONCURRENT_LIBRARIES)
        val perLibResults = coroutineScope {
            libraries.map { lib ->
                async {
                    concurrencyGate.withPermit {
                        val collected = ArrayList<MediaServerBrowseItemDto>()
                        var start = 0
                        while (collected.size < MAX_ITEMS_PER_LIBRARY) {
                            val remainingGlobal = MAX_TOTAL_ITEMS - totalFetched.get()
                            if (remainingGlobal <= 0) break
                            val pageLimit = minOf(PAGE_SIZE, remainingGlobal, MAX_ITEMS_PER_LIBRARY - collected.size)
                            if (pageLimit <= 0) break
                            val page = runCatching {
                                repository.fetchMediaServerBrowse(
                                    server = lib.server,
                                    libraryId = lib.id,
                                    sortBy = "date_created",
                                    sortOrder = "desc",
                                    startIndex = start,
                                    limit = pageLimit,
                                )
                            }.getOrNull() ?: break
                            if (page.items.isEmpty()) break
                            val allowed = (MAX_TOTAL_ITEMS - totalFetched.get()).coerceAtLeast(0)
                            if (allowed <= 0) break
                            val slice = if (page.items.size > allowed) page.items.take(allowed) else page.items
                            totalFetched.addAndGet(slice.size)
                            collected.addAll(slice)
                            val next = page.nextStartIndex.takeIf { it > start } ?: (start + page.items.size)
                            if (!page.hasMore || next <= start || (page.totalCount > 0 && next >= page.totalCount)) break
                            start = next
                        }
                        collected.map { dto ->
                            val serverName = dto.server.ifBlank { lib.server }
                            val serverType = dto.serverType.ifBlank { lib.serverType }
                            IndexableSource(
                                card = dto.toSearchMediaCard(serverName, serverType, lib.type),
                                originalTitle = dto.originalTitle,
                            )
                        }
                    }
                }
            }.awaitAll()
        }
        for (list in perLibResults) {
            for (src in list) {
                if (seen.size >= MAX_TOTAL_ITEMS) break
                val id = src.card.serverItemId.orEmpty()
                val key = "${src.card.serverName.orEmpty().lowercase(Locale.ROOT)}|$id|${src.card.title}"
                if (key !in seen) seen[key] = src
            }
        }
        return seen.values.toList()
    }

    companion object {
        private const val CACHE_TTL_MS = 10 * 60 * 1000L
        private const val PAGE_SIZE = 100
        private const val MAX_ITEMS_PER_LIBRARY = 1500
        private const val MAX_TOTAL_ITEMS = 3000
        private const val MAX_CONCURRENT_LIBRARIES = 2

        /** 合并服务端检索与客户端拼音检索结果：按 server+itemId 去重，并将含封面的精准匹配排在前面。 */
        fun mergeLibraryResults(
            serverHits: List<MediaCardItem>,
            pinyinHits: List<MediaCardItem>,
            query: String,
        ): List<MediaCardItem> {
            if (pinyinHits.isEmpty()) return serverHits
            if (serverHits.isEmpty()) return pinyinHits
            val seenIds = HashSet<String>()
            val merged = ArrayList<MediaCardItem>(serverHits.size + pinyinHits.size)
            val ascii = normalizeAsciiQuery(query)
            // 纯字母/首字母检索时优先把拼音命中（带 Emby 封面）与服务端命中融合，再按封面与来源顺序稳定呈现。
            val ordered = if (ascii.isNotEmpty() && query.trim().all { it.isLetterOrDigit() || it.isWhitespace() }) {
                pinyinHits + serverHits
            } else {
                serverHits + pinyinHits
            }
            for (item in ordered) {
                val idKey = item.dedupeKey()
                if (seenIds.add(idKey)) {
                    merged.add(item)
                }
            }
            return merged
        }
    }
}

private data class IndexableSource(
    val card: MediaCardItem,
    val originalTitle: String,
)

private data class IndexedMediaEntry(
    val card: MediaCardItem,
    val titleLower: String,
    val originalTitleLower: String,
    val initialsVariants: List<String>,
    val segmentInitials: List<String>,
    val fullPinyin: String,
) {
    fun matchRank(cleanQuery: String, asciiQuery: String): Int {
        if (asciiQuery.isNotEmpty()) {
            if (initialsVariants.any { it == asciiQuery }) return 0
            if (initialsVariants.any { it.startsWith(asciiQuery) }) return 1
        }
        if (titleLower.startsWith(cleanQuery) || originalTitleLower.startsWith(cleanQuery)) return 2
        if (asciiQuery.isNotEmpty()) {
            if (segmentInitials.any { it.startsWith(asciiQuery) }) return 3
            if (fullPinyin.startsWith(asciiQuery)) return 4
            if (asciiQuery.length >= 2 && initialsVariants.any { it.contains(asciiQuery) }) return 5
            if (asciiQuery.length >= 3 && fullPinyin.contains(asciiQuery)) return 6
        }
        if (titleLower.contains(cleanQuery) || originalTitleLower.contains(cleanQuery)) return 7
        return Int.MAX_VALUE
    }
}

private fun MediaCardItem.dedupeKey(): String {
    val srv = serverName.orEmpty().lowercase(Locale.ROOT)
    val sid = serverItemId.orEmpty()
    return if (sid.isNotBlank()) "srv|$srv|$sid" else "card|$srv|$title|$year|$type"
}

private fun MediaServerBrowseItemDto.toSearchMediaCard(
    serverName: String,
    serverType: String,
    fallbackLibType: String,
): MediaCardItem {
    val normalizedType = when (type.lowercase(Locale.ROOT)) {
        "movie" -> "电影"
        "series", "tv", "show" -> "电视剧"
        "boxset", "collection" -> "合集"
        else -> mediaType.ifBlank { type.ifBlank { fallbackLibType } }
    }
    return MediaCardItem(
        title = title,
        year = year,
        type = normalizedType,
        overview = overview,
        posterPath = poster?.takeIf { it.isNotBlank() } ?: imageUrl?.takeIf { it.isNotBlank() },
        backdropPath = backdrop?.takeIf { it.isNotBlank() } ?: thumb?.takeIf { it.isNotBlank() },
        voteAverage = userRating,
        source = serverType.ifBlank { "mediaserver" },
        tmdbId = tmdbId,
        mediaId = mediaId,
        serverItemId = itemId,
        serverName = serverName,
        serverType = serverType,
        inLibrary = true,
    )
}

/** 仅保留字母与数字并转为小写，忽略空格和标点（如 `a f d` -> `afd`）。 */
internal fun normalizeAsciiQuery(raw: String): String {
    val sb = StringBuilder(raw.length)
    for (ch in raw) {
        if (ch in 'a'..'z' || ch in '0'..'9') sb.append(ch)
        else if (ch in 'A'..'Z') sb.append(ch.lowercaseChar())
    }
    return sb.toString()
}

private val COMMON_POLYPHONE_INITIALS: Map<Char, List<Char>> = mapOf(
    '重' to listOf('c', 'z'),
    '长' to listOf('c', 'z'),
    '行' to listOf('x', 'h'),
    '乐' to listOf('l', 'y'),
    '传' to listOf('c', 'z'),
    '藏' to listOf('c', 'z'),
    '还' to listOf('h', 'x'),
    '朝' to listOf('c', 'z'),
    '调' to listOf('d', 't'),
    '觉' to listOf('j', 'x'),
    '血' to listOf('x', 'x'),
    '阿' to listOf('a', 'e'),
)

private val SEGMENT_SPLIT_REGEX = Regex("""[\s：:·•\-–—_/|｜（）()\[\]【】《》]+""")

private fun buildIndexedEntry(
    src: IndexableSource,
    pinyinProvider: (String) -> String,
): IndexedMediaEntry {
    val title = src.card.title
    val (initialsVariants, fullPinyin) = extractPinyinForms(title, pinyinProvider)
    val segInitials = title.split(SEGMENT_SPLIT_REGEX)
        .map { it.trim() }
        .filter { it.isNotEmpty() && it != title }
        .flatMap { seg -> extractPinyinForms(seg, pinyinProvider).first }
        .distinct()
    return IndexedMediaEntry(
        card = src.card,
        titleLower = title.lowercase(Locale.ROOT),
        originalTitleLower = src.originalTitle.lowercase(Locale.ROOT),
        initialsVariants = initialsVariants,
        segmentInitials = segInitials,
        fullPinyin = fullPinyin,
    )
}

/** 将标题拆分为声母首字母变体（兼容常见影视多音字）与连续全拼。 */
internal fun extractPinyinForms(
    text: String,
    pinyinProvider: (String) -> String,
): Pair<List<String>, String> {
    if (text.isBlank()) return emptyList<String>() to ""
    val fullBuilder = StringBuilder()
    var variants = listOf(StringBuilder())
    var idx = 0
    while (idx < text.length) {
        val ch = text[idx]
        when {
            ch in 'a'..'z' || ch in 'A'..'Z' || ch in '0'..'9' -> {
                val start = idx
                while (idx < text.length && (text[idx].isLetterOrDigit() && text[idx].code < 128)) {
                    idx++
                }
                val token = text.substring(start, idx).lowercase(Locale.ROOT)
                fullBuilder.append(token)
                // 英文词首字母和数字串均纳入首字母序列，兼容如 `4k` / `s01` / 混合片名。
                val shortToken = if (token.all { it.isDigit() }) token else token.take(1)
                variants.forEach { it.append(shortToken) }
                continue
            }
            Character.UnicodeScript.of(ch.code) == Character.UnicodeScript.HAN -> {
                val syllable = normalizeAsciiQuery(pinyinProvider(ch.toString()))
                if (syllable.isNotEmpty()) {
                    fullBuilder.append(syllable)
                    val primary = syllable[0]
                    val alts = COMMON_POLYPHONE_INITIALS[ch]?.distinct()
                        ?.let { list -> if (primary in list) list else listOf(primary) + list }
                        ?: listOf(primary)
                    if (alts.size == 1 || variants.size >= 4) {
                        variants.forEach { it.append(alts.first()) }
                    } else {
                        val expanded = ArrayList<StringBuilder>(variants.size * alts.size)
                        for (base in variants) {
                            for (alt in alts) {
                                if (expanded.size >= 4) break
                                expanded.add(StringBuilder(base).append(alt))
                            }
                        }
                        variants = expanded
                    }
                }
            }
        }
        idx++
    }
    val initialStrings = variants.map { it.toString() }.filter { it.isNotEmpty() }.distinct()
    return initialStrings to fullBuilder.toString()
}

private val hanToLatinTransliterator: Transliterator? by lazy {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        runCatching {
            Transliterator.getInstance("Han-Latin; NFD; [:Nonspacing Mark:] Remove; NFC")
        }.getOrNull()
    } else {
        null
    }
}

private val charPinyinCache = ConcurrentHashMap<Char, String>()

/** 调用系统 ICU 将汉字转为无声调拉丁拼音（Android 10+ 内置，零外部依赖，按单字缓存避免重复 JNI 转换）。 */
internal fun androidHanToLatin(input: String): String {
    val tr = hanToLatinTransliterator ?: return ""
    if (input.length == 1) {
        val ch = input[0]
        charPinyinCache[ch]?.let { return it }
        val converted = runCatching { tr.transliterate(input) }.getOrDefault("")
        charPinyinCache[ch] = converted
        return converted
    }
    return runCatching { tr.transliterate(input) }.getOrDefault("")
}
