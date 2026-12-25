package com.moviepilot.feature.discover

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.moviepilot.rustbridge.ExploreSessionSnapshot
import com.moviepilot.rustbridge.MediaCardItem

/** 收藏分页只依赖服务器与条目编号，同名影片和同号条目可以共存。 */
internal class FavoritePager {
    var cards by mutableStateOf<List<MediaCardItem>>(emptyList())
        private set
    var nextPage by mutableIntStateOf(1)
        private set
    var hasMore by mutableStateOf(true)
        private set
    var failed by mutableStateOf(false)
        private set
    var loading by mutableStateOf(false)
        private set
    private var generation = 0

    /** 刷新优先于翻页。保留旧内容直到成功，失败时重试原页，重复整页时停止。 */
    suspend fun load(refresh: Boolean, fetch: suspend (Int) -> ExploreSessionSnapshot?) {
        if (!refresh && (loading || !hasMore)) return
        val request = ++generation
        if (refresh) {
            nextPage = 1
            hasMore = true
        }
        val page = nextPage
        loading = true
        failed = false
        try {
            val result = fetch(page)
            if (request != generation) return
            if (result == null) {
                failed = true
                return
            }
            val before = if (page == 1) emptyList() else cards
            val merged = (before + result.items).distinctBy { (it.serverName ?: it.source) to (it.serverItemId ?: it.resolvedId) }
            cards = merged
            hasMore = result.hasMore && merged.size > before.size
            nextPage = page + 1
        } finally {
            if (request == generation) loading = false
        }
    }
}
