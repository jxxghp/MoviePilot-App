package com.moviepilot.rustbridge

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.RecordedRequest
import okhttp3.mockwebserver.Dispatcher
import java.net.URI
import java.io.ByteArrayInputStream
import java.lang.reflect.Proxy
import java.time.LocalDate
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.async
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.flow.first
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test

/** 在真实 Repository、OkHttp 和 Rust 内核边界回归实例隔离与当前后端合同。 */
class NativeApiRegressionTest {
    /** 手机和电视用同一入库状态定位本地剧集，再用返回的服务名和条目标识获取已授权季集。 */
    @Test fun discoveryUsesLocalEpisodeSource() = runBlocking {
        ApiFixture().use { api ->
            var visible = true
            var episodeQuery = ""
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/media/status") -> exchange.reply(200,
                        if (visible) """{"success":true,"data":[{"item_id":"tv-1","server":"MoviePilot Local","subscribed":true}]}"""
                        else """{"success":true,"data":[{"subscribed":true}]}""")
                    exchange.requestURI.path.endsWith("/mediaserver/episodes") -> {
                        episodeQuery = exchange.requestURI.query
                        exchange.reply(200, """{"success":true,"data":{"1":{"1":"first","3":"last"}}}""")
                    }
                    else -> exchange.reply(200, """{"success":true,"data":[]}""")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val item = MediaCardItem(title = "测试剧集", type = "电视剧", tmdbId = 92)
            val status = repo.checkMediaInLibraryStatus(item)
            assertTrue(status.inLibrary)
            assertEquals("MoviePilot Local", status.server)
            assertEquals("tv-1", status.itemId)
            val episodes = repo.fetchPlayableSeriesEpisodes(status.itemId, status.server)
            assertEquals(mapOf(1 to "first", 3 to "last"), episodes[1])
            assertTrue(episodeQuery.contains("itemid=tv-1"))
            assertTrue(episodeQuery.replace('+', ' ').contains("server=MoviePilot Local"))
            visible = false
            assertFalse(repo.checkMediaInLibraryStatus(item).inLibrary)
        }
    }

    /** APP 策略与 AI 服务开关独立解析，管理员同样不可绕过，重新启用和切服可恢复。 */
    @Test fun appAgentPolicyAndResourceHealthModulesFollowInstance() = runBlocking {
        ApiFixture().use { api ->
            var enabled = false
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/system/global/user") -> exchange.reply(200,
                        """{"success":true,"data":{"AI_AGENT_ENABLE":true,"APP_AGENT_ENABLE":$enabled,"APP_RESOURCE_SEARCH_ENABLE":$enabled}}""")
                    exchange.requestURI.path.endsWith("/system/modulelist") -> exchange.reply(200,
                        """{"success":true,"data":{"modules":[{"id":"IndexerModule","name":"站点"},{"id":"SubtitleModule","name":"字幕"},{"id":"QbittorrentModule","name":"下载器"},{"id":"TheMovieDbModule","name":"资料"},{"id":"custom-downloader","name":"自定义下载器"}]}}""")
                    exchange.requestURI.path.endsWith("/system/module-catalog") -> exchange.reply(200,
                        """{"success":true,"data":{"modules":[{"id":"custom-downloader","type":"downloader"}]}}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val disabled = repo.fetchGlobalAgentPolicy()!!
            assertTrue(disabled.enabled)
            assertFalse(disabled.appAgentEnabled)
            assertFalse(disabled.canShowFloatingAssistant)
            assertFalse(disabled.canShowAssistantSettings(true))
            assertFalse(repo.appAgentEnabled.value)
            assertEquals(listOf("TheMovieDbModule"), repo.fetchSystemModules().map { it.id })
            enabled = true
            assertTrue(repo.fetchGlobalAgentPolicy()!!.appAgentEnabled)
            assertEquals(5, repo.fetchSystemModules().size)
            enabled = false
            repo.fetchGlobalAgentPolicy()
            api.login(repo, "b")
            // 新会话尚未取得实例策略时不得短暂显示助手。
            assertFalse(repo.appAgentEnabled.value)
            assertTrue(repo.resourceSearchEnabled.value)
        }
    }

    /** 真实 HTTP 等待超过常规读取超时，资源未命中与服务器错误仍有不同语义。 */
    @Test fun resourceSearchWaitsForMultipleNameResults() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange ->
                require(exchange.requestURI.path.endsWith("/api/v1/search/title"))
                when (exchange.requestURI.query) {
                    "keyword=slow&sites=3" -> {
                        Thread.sleep(31_000)
                        exchange.reply(200, """{"success":true,"data":[{"torrent_info":{"id":"one","title":"Result"}}]}""")
                    }
                    "keyword=empty" -> exchange.reply(200, """{"success":false,"message":"未搜索到任何资源"}""")
                    "keyword=failed" -> exchange.reply(503, "{}")
                    else -> error("意外的资源搜索请求")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            assertEquals("one", repo.searchResources("slow", listOf(3)).single().id)
            assertTrue(repo.searchResources("empty").isEmpty())
            assertTrue(runCatching { repo.searchResources("failed") }.isFailure)
        }
    }

    /** 分享目录保留服务端搜索和独立分享身份，同媒体的多条规则可以同时出现。 */
    @Test fun subscribeCommunityQueryContract() = runBlocking {
        ApiFixture().use { api ->
            val calls = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                require(exchange.requestURI.path.endsWith("/api/v1/subscribe/shares"))
                val query = java.net.URLDecoder.decode(exchange.requestURI.rawQuery, Charsets.UTF_8.name())
                calls += query
                when (query) {
                    "page=2&count=30&name=galaxy series" -> exchange.reply(
                        200,
                        """{"success":true,"data":[{"id":41,"name":"galaxy series","share_title":"原盘规则","media_id":"71","share_user":"同一位作者"},{"id":42,"name":"galaxy series","share_title":"高码率规则","media_id":"71","share_user":"同一位作者"}]}""",
                    )
                    "page=3&count=30&name=galaxy series" -> exchange.reply(503, "{}")
                    "page=1&count=30" -> exchange.reply(200, "[]")
                    else -> error("意外的分享目录查询")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = requireNotNull(repo.session.value as? SessionState.Authenticated)
            val result = repo.fetchSubscribeShares(2, 30, " galaxy series ", owner).getOrThrow()
            assertEquals(listOf("41", "42"), result.map { it.id })
            assertEquals(listOf("原盘规则", "高码率规则"), result.map { it.card.title })
            assertTrue(repo.fetchSubscribeShares(3, 30, "galaxy series", owner).isFailure)
            assertTrue(repo.fetchSubscribeShares(1, 30, "", owner).getOrThrow().isEmpty())
            assertEquals(3, calls.size)
        }
    }

    /** 工作流分享按当前账号和名称请求，使用原始条数判断续页。 */
    @Test fun workflowSharePageUsesQueryAndOriginalSize() = runBlocking {
        ApiFixture().use { api ->
            val queries = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                require(exchange.requestURI.path.endsWith("/api/v1/workflow/shares"))
                val query = java.net.URLDecoder.decode(exchange.requestURI.rawQuery, Charsets.UTF_8.name())
                queries += query
                when (query) {
                    "page=1&count=2&name=movie schedule" -> exchange.reply(
                        200, """{"success":true,"data":[{"id":41,"name":"movie schedule"},{}]}""",
                    )
                    "page=2&count=2&name=movie schedule" -> exchange.reply(503, "{}")
                    "page=1&count=2" -> exchange.reply(200, """{"success":true,"data":[]}""")
                    else -> error("意外的工作流分享查询")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = requireNotNull(repo.session.value as? SessionState.Authenticated)
            val first = repo.fetchWorkflowSharePage(1, 2, " movie schedule ", owner).getOrThrow()
            assertEquals(41, first.items.single().id)
            assertTrue(first.hasMore)
            assertTrue(repo.fetchWorkflowSharePage(2, 2, "movie schedule", owner).isFailure)
            assertFalse(repo.fetchWorkflowSharePage(1, 2, "", owner).getOrThrow().hasMore)
            api.login(repo, "b")
            assertTrue(repo.fetchWorkflowSharePage(1, 2, "movie schedule", owner).isFailure)
            assertEquals(3, queries.size)
        }
    }

    /** 热门推荐提交真实筛选，保留季和热度，区分短页、末页及失败并拒绝使用旧会话。 */
    @Test fun popularSubscriptionQueryContract() = runBlocking {
        ApiFixture().use { api ->
            val calls = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                require(exchange.requestURI.path.endsWith("/api/v1/subscribe/popular"))
                val query = exchange.requestURI.query
                calls += query
                when (query) {
                    "stype=电视剧&page=1&count=30&sort_type=rating&genre_id=10765&min_rating=8" -> exchange.reply(
                        200,
                        """[{"title":"剧集第一季","type":"电视剧","media_source":"themoviedb","media_id":"71","season":1,"popularity":120.0},{"title":"剧集第二季","type":"电视剧","media_source":"themoviedb","media_id":"71","season":2,"popularity":121.0}]""",
                    )
                    "stype=电视剧&page=2&count=30&sort_type=rating&genre_id=10765&min_rating=8" ->
                        exchange.reply(503, "{}")
                    "stype=电视剧&page=3&count=30&sort_type=rating&genre_id=10765&min_rating=8" ->
                        exchange.reply(200, """{"success":false,"data":[]}""")
                    "stype=电影&page=1&count=30&sort_type=count" -> exchange.reply(200, "[]")
                    else -> error("意外的热门推荐查询")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = requireNotNull(repo.session.value as? SessionState.Authenticated)
            val filters = PopularSubscriptionFilters(PopularSubscriptionSort.RATING, genreId = 10765, minRating = 8)
            val short = repo.fetchSubscribePopular("电视剧", 1, filters, owner).getOrThrow()
            assertTrue(short.hasMore)
            assertEquals(listOf(1, 2), short.items.map { it.season })
            assertEquals(listOf(120, 121), short.items.map { it.popularityCount })
            assertTrue(repo.fetchSubscribePopular("电视剧", 2, filters, owner).isFailure)
            assertTrue(repo.fetchSubscribePopular("电视剧", 3, filters, owner).isFailure)
            val defaults = PopularSubscriptionFilters()
            val last = repo.fetchSubscribePopular("电影", 1, defaults, owner).getOrThrow()
            assertFalse(last.hasMore)
            assertTrue(last.items.isEmpty())
            api.login(repo, "b")
            assertTrue(repo.fetchSubscribePopular("电影", 1, defaults, owner).isFailure)
            assertEquals(4, calls.size)
            assertEquals(19, MoviePilotRepository.popularSubscriptionGenres(false).size)
            assertEquals(16, MoviePilotRepository.popularSubscriptionGenres(true).size)
        }
    }

    /** 分页使用后端 count，区分带类型消息、已读完、网关失败与切换认证。 */
    @Test fun messageCenterPageContract() = runBlocking {
        ApiFixture().use { api ->
            val queries = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                require(exchange.requestURI.path.endsWith("/api/v1/message/web"))
                val query = exchange.requestURI.query
                queries += query
                when (query) {
                    "page=1&count=20" -> exchange.reply(200, """[{"id":7,"title":"记录","mtype":"订阅","reg_time":"2026-12-15 08:00:00"}]""")
                    "page=2&count=20" -> exchange.reply(503, "{}")
                    "page=3&count=20" -> exchange.reply(200, """{"success":true,"data":[]}""")
                    "page=4&count=20" -> exchange.reply(200, "{}")
                    else -> error("意外的分页参数")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = requireNotNull(repo.notificationSyncSession.value)
            val row = requireNotNull(repo.fetchMessages(1, 20, owner)).single()
            assertEquals("7", row.id)
            assertEquals("订阅", row.category)
            assertNull(repo.fetchMessages(2, 20, owner))
            assertEquals(emptyList<SystemMessageDto>(), repo.fetchMessages(3, 20, owner))
            assertNull(repo.fetchMessages(4, 20, owner))
            api.login(repo, "b")
            assertNull(repo.fetchMessages(1, 20, owner))
            assertEquals(4, queries.size)
        }
    }

    /** 渠道编辑前拒绝重复身份、错误引用和缺少版本的表单，写入后拒绝错位回执。 */
    @Test fun noticeChannelSnapshotOwnership() = runBlocking {
        ApiFixture().use { api ->
            val conn = """{"id":"c","name":"群","provider":"telegram","identity_namespace":"tg:1","revision":3,"enabled":true}"""
            val route = """{"connection_id":"c","identity_namespace":"tg:1","enabled":true,"revision":4}"""
            val snapshot = """{"connections":[$conn],"notifications":[$route],"interactions":[]}"""
            var response = snapshot
            val calls = CopyOnWriteArrayList<String>()
            api.route = { ex ->
                calls += ex.requestMethod
                ex.reply(200, """{"success":true,"data":$response}""")
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            assertTrue(repo.fetchChannelSettings().isSuccess)
            for (bad in listOf(snapshot.replace(conn, "$conn,$conn"), snapshot.replace(route, "$route,$route"),
                snapshot.replace(route, route.replace("tg:1", "tg:2")),
                snapshot.replace(route, route.dropLast(1) + ""","rules":[{"kind":"bound","message_types":[],"send_time":{}}]}"""),
                snapshot.replace("revision", "missing"))) {
                response = bad
                assertTrue(repo.fetchChannelSettings().isFailure)
            }
            response = """{"values":{},"editable_fields":[]}"""
            assertTrue(repo.fetchChannelConnectionForm("c").isFailure)
            response = route
            assertTrue(repo.updateNotificationRoute("c", true, 3, identity = "tg:2").isFailure)
            api.login(repo, "b")
            val before = calls.size
            assertTrue(repo.updateNotificationRoute("c", true, 3, owner = owner, identity = "tg:1").isFailure)
            assertEquals(before, calls.size)
        }
    }

    /** 失败读取不生成快照，跨午夜时段单独保存，重试时禁止重发已确认的开关。 */
    @Test fun noticeSettingsPartialSaveAndRecovery() = runBlocking {
        ApiFixture().use { api ->
            var switches = "null"
            var clock = """{"start":"22:00"}"""
            var failTime = false
            val writes = CopyOnWriteArrayList<String>()
            api.route = route@{ ex ->
                val name = ex.requestURI.path.substringAfterLast('/')
                require(name in listOf("NotificationSwitchs", "NotificationSendTime"))
                if (ex.requestMethod == "POST") {
                    writes += name
                    val body = ex.requestBody.readBytes().toString(Charsets.UTF_8)
                    if (name == "NotificationSwitchs") switches = body else if (failTime) {
                        ex.reply(200, """{"success":false}""")
                        return@route
                    } else clock = body
                    ex.reply(200, """{"success":true}""")
                } else {
                    val value = if (name == "NotificationSwitchs") switches else clock
                    ex.reply(200, """{"success":true,"data":{"value":$value}}""")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            assertTrue(runCatching { NoticeSettings.load(repo, owner) }.isFailure)
            clock = """[{"start":"22:00","end":"07:00"},{"start":"12:00:00","end":"13:00:60"}]"""
            assertTrue(runCatching { NoticeSettings.load(repo, owner) }.isFailure)
            clock = "[]"
            val base = NoticeSettings.load(repo, owner)
            val night = base.saveTime(listOf(NotificationTimeConfigDto("22:00", "07:00"), NotificationTimeConfigDto("12:00:30", "13:00")))
            assertEquals("12:00:30", night.time.last().start)
            assertTrue(runCatching { night.saveTime(night.time + NotificationTimeConfigDto("07:00:60", "18:00")) }.isFailure)
            assertEquals(listOf("NotificationSendTime"), writes.toList())
            val draft = night.switches.toMutableList().apply { this[0] = first().copy(action = "user,admin", missingUser = "skip") }
            val saved = night.saveSwitches(draft)
            val next = listOf(NotificationTimeConfigDto("21:00", "07:00"), night.time.last())
            failTime = true
            assertTrue(runCatching { saved.saveTime(next) }.isFailure)
            failTime = false
            val confirmed = saved.saveTime(next)
            assertEquals(confirmed.switches, draft)
            assertEquals(next, confirmed.time)
            assertEquals(listOf("NotificationSendTime", "NotificationSwitchs", "NotificationSendTime", "NotificationSendTime"), writes.toList())
            clock = """{"start":"20:00","end":"09:00"}"""
            assertTrue(runCatching { confirmed.saveTime(night.time) }.isFailure)
            switches = """[{"type":"重复"},{"type":"重复"}]"""
            assertTrue(runCatching { NoticeSettings.load(repo, owner) }.isFailure)
            api.login(repo, "b")
            assertTrue(runCatching { confirmed.saveTime(base.time) }.isFailure)
            assertEquals(4, writes.size)
        }
    }

    /** 刮削按原始映射增量合并，验证默认、旧值、同字段冲突、写后不一致和会话切换。 */
    @Test fun scrapingPolicyPreservesLegacyValuesAndRequiresReadback() = runBlocking {
        ApiFixture().use { api ->
            val writes = CopyOnWriteArrayList<String>()
            var current = """{"movie_nfo":true,"movie_disc":"always","tv_nfo":false}"""
            api.route = { ex ->
                require(ex.requestURI.path == "/a/api/v1/system/setting/ScrapingSwitchs")
                if (ex.requestMethod == "GET") {
                    ex.reply(200, """{"success":true,"data":{"value":$current}}""")
                } else {
                    writes.add(ex.requestBody.readBytes().toString(Charsets.UTF_8))
                    if (writes.size == 2) current = writes.last()
                    ex.reply(200, """{"success":true}""")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val policy = repo.readScrapingPolicy(owner).getOrThrow()
            assertEquals(28, policy.initial.size)
            assertEquals("upgrade", policy.initial["music_lyrics"])
            assertEquals("overwrite", policy.initial["movie_disc"])
            assertEquals("skip", policy.initial["tv_nfo"])
            assertEquals("missingOnly", policy.initial["movie_nfo"])
            assertEquals(listOf("music_lyrics"), ScrapingForm.fields.filter { "upgrade" in it.options }.map { it.key })
            val draft = policy.initial + ("movie_nfo" to "skip")
            assertNull(policy.update(policy.initial + ("music_lyrics" to "skip"), policy, false))
            assertTrue(repo.saveScrapingPolicy(policy, draft + ("movie_disc" to "upgrade")).isFailure)
            current = """{"movie_nfo":"overwrite"}"""
            assertTrue(repo.saveScrapingPolicy(policy, draft).isFailure)
            assertTrue(writes.isEmpty())
            current = """{"movie_disc":"always","extension":true,"tv_poster":"overwrite"}"""
            assertTrue(repo.saveScrapingPolicy(policy, draft).isFailure)
            assertEquals("""{"movie_disc":"always","extension":true,"tv_poster":"overwrite","movie_nfo":"skip"}""", writes.single())
            assertEquals("skip", repo.saveScrapingPolicy(policy, draft).getOrThrow().initial["movie_nfo"])
            assertTrue(repo.saveScrapingPolicy(policy, draft).isSuccess)
            current = """{"movie_nfo":1}"""
            assertTrue(repo.readScrapingPolicy(owner).isFailure)
            current = "null"
            assertEquals("upgrade", repo.readScrapingPolicy(owner).getOrThrow().initial["music_lyrics"])
            api.superuser = false
            api.login(repo, "b")
            assertTrue(repo.saveScrapingPolicy(policy, draft).isFailure)
            assertEquals(2, writes.size)
        }
    }

    /** 混合模块、旧服务和部分成功重试只写入有效差量，切换账号后禁止提交。 */
    @Test fun systemPolicyVerifiesReadbackAndKeepsUnknownModules() = runBlocking {
        ApiFixture().use { api ->
            val writes = CopyOnWriteArrayList<String>()
            var cache = true
            var module = true
            var mode = "release"
            var bad = false
            api.route = { ex ->
                when {
                    ex.requestURI.path == "/a/api/v1/system/module-settings" -> ex.reply(200,
                        """{"success":true,"data":{"modules":[{"id":"test","name":"测试","enabled":$module}]}}""")
                    ex.requestURI.path != "/a/api/v1/system/env" -> error("unexpected route")
                    ex.requestMethod == "GET" -> ex.reply(200,
                        """{"success":true,"data":{"VERSION":"3","MOVIEPILOT_AUTO_UPDATE":"$mode","GLOBAL_IMAGE_CACHE":$cache,"MODULE_ENABLE":{"test":$module,"legacy":false},"GITHUB_TOKEN":null,"WALLPAPER":"custom","DB_TYPE":"postgresql","DB_WAL_ENABLE":false,"LOG_BACKUP_COUNT":2,"LLM_TEMPERATURE":null,"SECURITY_IMAGE_DOMAINS":[]}}""")
                    else -> {
                        writes.add(ex.requestBody.readBytes().toString(Charsets.UTF_8))
                        cache = false
                        if (writes.size == 2) module = false
                        ex.reply(200, if (bad) """{"success":false}""" else """{"success":true}""")
                    }
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val policy = repo.readSystemPolicy(owner).getOrThrow()
            assertEquals("true", policy.initial["MOVIEPILOT_AUTO_UPDATE"])
            assertFalse("GITHUB_TOKEN" in policy.initial)
            assertEquals("custom", policy.initial["WALLPAPER"])
            val draft = policy.initial + mapOf("GLOBAL_IMAGE_CACHE" to "false", "module:test" to "false", "DB_WAL_ENABLE" to "true")
            for ((key, value) in mapOf("WALLPAPER" to "bad", "LOG_BACKUP_COUNT" to "0", "NEW_FLAG" to "true")) {
                assertTrue(repo.saveSystemPolicy(policy, draft + (key to value)).isFailure)
            }
            assertTrue(writes.isEmpty())
            assertTrue(repo.saveSystemPolicy(policy, draft).isFailure)
            assertEquals("""{"GLOBAL_IMAGE_CACHE":false,"MODULE_ENABLE":{"test":false,"legacy":false}}""", writes.single())
            val saved = repo.saveSystemPolicy(policy, draft).getOrThrow()
            assertEquals("""{"MODULE_ENABLE":{"test":false,"legacy":false}}""", writes.last())
            assertEquals("false", saved.initial["module:test"])
            cache = true
            assertTrue(repo.saveSystemPolicy(saved, saved.initial + ("GLOBAL_IMAGE_CACHE" to "true")).isSuccess)
            assertEquals(2, writes.size)
            bad = true
            assertTrue(repo.saveSystemPolicy(saved, saved.initial + ("LOG_BACKUP_COUNT" to "4")).isFailure)
            mode = "invalid"
            assertTrue(repo.readSystemPolicy(owner).isFailure)
            api.superuser = false
            api.login(repo, "b")
            assertTrue(repo.saveSystemPolicy(policy, draft).isFailure)
            assertTrue(repo.readSystemPolicy(repo.captureGlobalSearchSession()).isFailure)
            assertEquals(3, writes.size)
        }
    }

    /** 错误信封和重复 ID 不得被当作空站点；流量查询失败时仍可管理站点。 */
    @Test fun siteDirectoryPreservesReadErrorsAndRequiresUniqueIds() = runBlocking {
        ApiFixture().use { api ->
            val site = """{"id":3,"name":"合成站点"}"""
            var body = "[]"
            api.route = { exchange ->
                when (exchange.requestURI.path) {
                    "/a/api/v1/site/" -> exchange.reply(200, body)
                    "/a/api/v1/site/userdata/latest" -> exchange.reply(503, "{}")
                    else -> error("unexpected request")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            assertTrue(repo.fetchManagedSites(owner).getOrThrow().isEmpty())
            for (invalid in listOf("{}", "[{}]", "[$site,$site]", """{"success":false,"data":[]}""")) {
                body = invalid
                assertTrue(repo.fetchManagedSites(owner).isFailure)
            }
            body = "[$site]"
            assertEquals(3, repo.fetchManagedSites(owner).getOrThrow().single().id)
            api.login(repo, "b")
            assertTrue(repo.fetchManagedSites(owner).isFailure)
        }
    }

    /** 管理员站点设置仅提交差量，重试跳过成功字段，跨实例撤销同步和重置。 */
    @Test fun sitePolicyRetriesOnlyUnwrittenFieldsAndRequiresAdministrator() = runBlocking {
        ApiFixture().use { api ->
            val writes = CopyOnWriteArrayList<String>()
            var env = """{"COOKIECLOUD_ENABLE_LOCAL":false,"COOKIECLOUD_HOST":"local","COOKIECLOUD_KEY":null,"COOKIECLOUD_PASSWORD":"original","COOKIECLOUD_AUTH_HEADER":"keep","COOKIECLOUD_INTERVAL":1440,"COOKIECLOUD_BLACKLIST":null,"SITE_MESSAGE":true,"SITEDATA_REFRESH_INTERVAL":6,"SEARCH_RESOURCE_PAGES":2,"BROWSER_EMULATION":"legacy","OCR_HOST":"","SITE_USER_AGENT":null,"FLARESOLVERR_URL":"old","UNRELATED":"unread"}"""
            api.route = { ex ->
                val path = ex.requestURI.path
                when (ex.requestMethod) {
                    "GET" -> {
                        assertEquals("/a/api/v1/system/env", path)
                        ex.reply(200, """{"success":true,"data":$env}""")
                    }
                    "POST" -> {
                        writes.add(path + " " + ex.requestBody.readBytes().toString(Charsets.UTF_8))
                        ex.reply(200, """{"success":${writes.size > 1}}""")
                    }
                    else -> error("unexpected method")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val policy = repo.readSitePolicy(owner).getOrThrow()
            assertEquals(14, policy.initial.size)
            assertEquals("legacy", policy.initial["BROWSER_EMULATION"])
            val draft = policy.initial + mapOf("SEARCH_RESOURCE_PAGES" to "4", "COOKIECLOUD_PASSWORD" to "",
                "COOKIECLOUD_INTERVAL" to "0", "FLARESOLVERR_URL" to "ignore")
            for (invalid in listOf("0", "-1", "1.1", "2147483648", "")) {
                assertFalse(repo.saveSitePolicy(policy, draft + ("SEARCH_RESOURCE_PAGES" to invalid)).first)
            }
            assertTrue(writes.isEmpty())
            assertFalse(repo.saveSitePolicy(policy, draft).first)
            assertEquals("""/a/api/v1/system/env {"SEARCH_RESOURCE_PAGES":4,"COOKIECLOUD_PASSWORD":"","COOKIECLOUD_INTERVAL":0}""", writes.single())
            env = env.replace("1440", "0").replace("original", "")
            assertTrue(repo.saveSitePolicy(policy, draft).first)
            assertEquals("""/a/api/v1/system/env {"SEARCH_RESOURCE_PAGES":4}""", writes.last())
            env = env.replace("""PAGES":2""", """PAGES":6""")
            assertFalse(repo.saveSitePolicy(policy, draft).first)
            assertTrue(repo.runSiteMaintenance(owner, false))
            assertTrue(repo.runSiteMaintenance(owner, true))
            assertEquals(listOf("/a/api/v1/site/cookiecloud {}", "/a/api/v1/site/reset {}"), writes.takeLast(2))
            env = "{}"
            assertTrue(repo.readSitePolicy(owner).isFailure)
            api.superuser = false
            api.login(repo, "b")
            assertTrue(repo.readSitePolicy(repo.captureGlobalSearchSession()).isFailure)
            assertFalse(repo.runSiteMaintenance(owner, true))
            assertFalse(repo.saveSitePolicy(policy, draft).first)
            assertEquals(4, writes.size)
        }
    }

    /** 进入详情仅读历史，显式刷新按 POST 与 GET 顺序执行，失败不误报。 */
    @Test fun siteTrafficRefreshRequiresReceiptAndSortsHistory() = runBlocking {
        ApiFixture().use { api ->
            val methods = CopyOnWriteArrayList<String>()
            var accepted = false
            api.route = { exchange ->
                assertEquals("/a/api/v1/site/userdata/8", exchange.requestURI.path)
                methods.add(exchange.requestMethod)
                if (exchange.requestMethod == "POST") exchange.reply(200, """{"success":$accepted}""")
                else exchange.reply(200, """{"success":true,"data":[{"updated_day":"2026-01-02","upload":5},{"updated_day":"2026-01-01","upload":2}]}""")
            }
            val repo = repository(); api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            assertEquals(2, repo.fetchSiteUserDataHistory(8, owner, false).getOrThrow().size)
            assertTrue(repo.fetchSiteUserDataHistory(8, owner, true).isFailure)
            accepted = true
            assertEquals(5.0, repo.fetchSiteUserDataHistory(8, owner, true).getOrThrow().last().uploadBytes, 0.0)
            api.login(repo, "b")
            assertTrue(repo.fetchSiteUserDataHistory(8, owner, true).isFailure)
            assertEquals(listOf("GET", "POST", "POST", "GET"), methods)
        }
    }

    /** 详情而非列表构造完整表单，单项编辑与明确清空均不改动其余数据。 */
    @Test fun siteEditorRoundTripsFullDetailsAndChecksReceipt() = runBlocking {
        ApiFixture().use { api ->
            val detail = """{"id":8,"name":"合成站","url":"https://site.example.test","pri":0,"domain":"example.test","timeout":0,"rss":null,"cookie":"synthetic","ua":"fixture","apikey":"demo","token":"sample","downloader":"Offline","filter":"custom","proxy":1,"render":0,"is_active":true,"public":1,"note":{"id":9007199254740993},"limit_interval":30,"limit_count":2,"limit_seconds":null,"extension":42}"""
            var current = detail
            var result = """{"success":true}"""
            var status = 200
            val writes = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when (exchange.requestMethod) {
                    "GET" -> when (exchange.requestURI.path) {
                        "/a/api/v1/site/8" -> exchange.reply(200, current)
                        "/a/api/v1/download/clients" -> exchange.reply(200, """[{"type":"qbittorrent","name":"Home"}]""")
                        else -> exchange.reply(404, "{}")
                    }
                    "PUT" -> {
                        assertEquals("/a/api/v1/site/", exchange.requestURI.path)
                        writes.add(exchange.requestBody.readBytes().toString(Charsets.UTF_8))
                        exchange.reply(status, result)
                    }
                    "DELETE" -> exchange.reply(status, result)
                    else -> error("不应新增站点")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val editor = repo.openSiteEditor(owner, 8).getOrThrow()
            val draft = editor.initial
            assertTrue(draft.limited && draft.proxy && !draft.render)
            assertEquals("0", draft.timeout)
            assertEquals("Offline", draft.downloader)
            assertEquals(mapOf("Home" to "qbittorrent"), repo.siteDownloaderOptions(owner).getOrThrow())
            assertTrue(repo.saveSite(editor, draft.copy(priority = "4")).first)
            val original = Json.parseToJsonElement(detail).jsonObject
            assertEquals(original + ("pri" to kotlinx.serialization.json.JsonPrimitive(4)), Json.parseToJsonElement(writes.single()).jsonObject)
            val cleared = draft.copy(apiKey = "", token = "", downloader = "", limited = false, timeout = "")
            result = """{"success":false}"""
            assertFalse(repo.deleteSite(8, owner))
            assertFalse(repo.saveSite(editor, cleared).first)
            result = "{}"
            assertFalse(repo.saveSite(editor, cleared).first)
            status = 500; result = """{"success":true}"""
            assertFalse(repo.saveSite(editor, cleared).first)
            status = 200
            assertTrue(repo.saveSite(editor, cleared).first)
            val payload = Json.parseToJsonElement(writes.last()).jsonObject
            for (key in listOf("apikey", "token", "downloader")) assertEquals("", payload[key]?.jsonPrimitive?.content)
            for (key in listOf("limit_interval", "limit_count", "limit_seconds")) assertEquals("0", payload[key]?.jsonPrimitive?.content)
            assertEquals(kotlinx.serialization.json.JsonNull, payload["timeout"])
            assertEquals(original["cookie"], payload["cookie"])
            val count = writes.size
            for (bad in listOf("-1", "1.2", "99999999999999")) assertFalse(repo.saveSite(editor, draft.copy(interval = bad)).first)
            for (row in listOf("{}", """{"id":8,"name":"合成站"}""", detail.replace(":8,", ":7,"), detail.replace("\"proxy\":1", "\"proxy\":2"))) {
                current = row
                assertTrue(repo.openSiteEditor(owner, 8).isFailure)
                assertFalse(repo.saveSite(editor, draft).first)
            }
            current = detail.replace("Offline", "Updated")
            assertFalse(repo.saveSite(editor, draft).first)
            assertEquals(count, writes.size)
            api.login(repo, "b")
            assertFalse(repo.saveSite(editor, draft).first)
            assertFalse(repo.deleteSite(8, owner))
        }
    }

    /** 空值、受托管理员不可见的凭据和 Lite 渲染字段允许省略。未编辑字段不写入请求。 */
    @Test fun siteEditorPreservesOmittedFields() = runBlocking {
        ApiFixture().use { api ->
            val detail = """{"id":8,"name":"合成站","url":"https://site.example.test","domain":"example.test","pri":2,"is_active":false,"limit_count":4,"extension":42}"""
            val writes = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when (exchange.requestMethod) {
                    "GET" -> exchange.reply(200, detail)
                    "PUT" -> {
                        writes.add(exchange.requestBody.readBytes().toString(Charsets.UTF_8))
                        exchange.reply(200, """{"success":true}""")
                    }
                    else -> error("不应新增站点")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val editor = repo.openSiteEditor(repo.captureGlobalSearchSession(), 8).getOrThrow()
            val draft = editor.initial
            assertTrue(!draft.active && !draft.proxy && !draft.render && draft.limited)
            assertTrue(draft.cookie.isEmpty() && draft.timeout.isEmpty() && draft.interval.isEmpty())
            assertTrue(repo.saveSite(editor, draft.copy(priority = "3", downloader = "Home")).first)
            val changes = Json.parseToJsonElement("""{"pri":3,"downloader":"Home"}""").jsonObject
            assertEquals(Json.parseToJsonElement(detail).jsonObject + changes, Json.parseToJsonElement(writes.single()).jsonObject)
        }
    }

    /** 具备管理权限的普通成员可按地址新增，明确关闭站点权限后不再发起请求。 */
    @Test fun siteCreateRespectsFeatureAndDoesNotRequireInferredFields() = runBlocking {
        ApiFixture().use { api ->
            api.superuser = false
            var allowed = true
            api.currentUser = { it.reply(200, """{"id":7,"name":"member-7","is_superuser":false,"permissions":{"manage":true,"features":{"manage.site":$allowed}}}""") }
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                assertEquals("POST", exchange.requestMethod)
                assertEquals("/a/api/v1/site/", exchange.requestURI.path)
                requests.add(exchange.requestBody.readBytes().toString(Charsets.UTF_8))
                exchange.reply(200, """{"success":true}""")
            }
            val repo = repository(); api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val editor = repo.openSiteEditor(owner, 0).getOrThrow()
            assertFalse(repo.saveSite(editor, editor.initial).first)
            val draft = editor.initial.copy(url = "https://example.test", priority = "0", limited = true, count = "2", seconds = "0")
            assertTrue(repo.saveSite(editor, draft).first)
            val body = Json.parseToJsonElement(requests.single()).jsonObject
            assertTrue(listOf("name", "id", "domain").none { it in body })
            assertEquals("0", body["pri"]?.jsonPrimitive?.content)
            assertEquals("2", body["limit_count"]?.jsonPrimitive?.content)
            allowed = false
            api.login(repo, "b")
            val next = repo.captureGlobalSearchSession()
            assertFalse(repo.canManageSites(next))
            assertTrue(repo.openSiteEditor(next, 0).isFailure)
            assertTrue(repo.openSiteEditor(next, 8).isFailure)
            assertFalse(repo.deleteSite(8, next))
            assertEquals(1, requests.size)
        }
    }

    /** 同步开放全部库并使用库 id，保留浏览接口按项目身份过滤的行为。 */
    @Test fun mediaServerSyncOptionsUseLibraryIdentityAndCurrentAdmin() = runBlocking {
        ApiFixture().use { api ->
            val queries = mutableListOf<String>()
            api.route = { exchange ->
                queries += exchange.requestURI.query.orEmpty()
                exchange.reply(200, """{"success":true,"data":[{"id":42,"item_id":"not-sync","name":"电影"},{"id":"tv","name":"电视剧"}]}""")
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            assertEquals(mapOf("42" to "电影", "tv" to "电视剧"), repo.mediaServerLibraryOptions("Home", owner))
            assertEquals(listOf("server=Home"), queries)
            api.superuser = false
            api.login(repo, "b")
            assertTrue(repo.mediaServerLibraryOptions("Home", owner).isEmpty())
            assertTrue(repo.mediaServerLibraryOptions("Home", repo.captureGlobalSearchSession()).isEmpty())
            assertEquals(1, queries.size)
        }
    }

    /** 修改绿联扫描方式会移除优先级更高的旧数字覆盖，未改动时保留原值。 */
    @Test fun ugreenExplicitScanPrioritySurvivesUntilEdited() {
        val rows = MediaServerDraft.parse(Json.parseToJsonElement(
            """[{"name":"U","type":"ugreen","config":{"host":"demo","scan_type":3,"scan_mode":1}}]"""))
        val draft = rows.first()
        assertEquals("full_override", draft.scan)
        assertTrue(MediaServerDraft.replace(rows, draft, draft).toString().contains("scan_type"))
        val edited = MediaServerDraft.replace(rows, draft, draft.copy(scan = "new_and_modified"))
        assertFalse(edited.toString().contains("scan_type"))
        assertEquals("new_and_modified", MediaServerDraft.parse(edited).first().scan)
    }

    /** 媒体服务器按类型写入，保留未知字段与其他实例更新，拒绝过期账号和冲突。 */
    @Test fun mediaServersRespectTypesAndProtectSettingsSnapshots() = runBlocking {
        ApiFixture().use { api ->
            val emby = """{"name":"A","type":"emby","enabled":true,"future":17000000000000001,"sync_interval":0,"sync_libraries":["one"],"config":{"host":"http://example.invalid","play_host":"old","apikey":"demo","username":"tester","custom":true}}"""
            val other = """{"name":"B","type":"future","config":{"unused":true}}"""
            var rows = "[$emby,$other]"
            val writes = mutableListOf<String>()
            var ok = true
            api.route = { exchange ->
                if (!exchange.requestURI.path.endsWith("/setting/MediaServers")) exchange.reply(404, "{}")
                else if (exchange.requestMethod == "GET") exchange.reply(200, """{"success":true,"data":{"value":$rows}}""")
                else {
                    writes += exchange.requestBody.reader().readText()
                    exchange.reply(200, """{"success":$ok}""")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val original = repo.mediaServerSettings(owner).getOrThrow().first()
            assertEquals("0", original.interval)
            val edited = original.copy(service = original.service.copy(playHost = "", username = "new"), interval = "").toggleLibrary("two")
            assertTrue(repo.updateMediaServer(owner, original, edited))
            val saved = MediaServerDraft.parse(Json.parseToJsonElement(writes.single())).first()
            assertEquals(listOf("one", "two"), saved.libraries)
            assertEquals("", saved.interval)
            assertEquals("", saved.service.playHost)
            assertEquals("new", saved.service.username)
            assertTrue(writes.single().contains("17000000000000001"))
            assertTrue(writes.single().contains(other))
            assertEquals(listOf("all"), saved.toggleLibrary("all").libraries)
            for (type in MediaServerDraft.types.keys - "emby") {
                val fresh = original.switchType(type)
                assertEquals("", fresh.service.apikey)
                val draft = fresh.copy(service = fresh.service.copy(apikey = "sample", username = "member", password = "test-only"),
                    accessCode = "example", mode = "internal", scan = "new_and_modified", verifySsl = false)
                assertTrue(repo.updateMediaServer(owner, original, draft))
                val raw = writes.last()
                assertEquals(type == "plex", raw.contains("\"token\""))
                assertEquals(type == "plex", raw.contains("\"timeout\":30"))
                assertEquals(type in setOf("jellyfin", "mediavault"), raw.contains("\"apikey\""))
                assertEquals(type in setOf("navidrome", "trimemedia", "ugreen", "zspace"), raw.contains("\"password\""))
                assertEquals(type == "trimemedia", raw.contains("\"access_code\""))
                assertEquals(type == "ugreen", raw.contains("\"verify_ssl\":false"))
                assertTrue(raw.contains("\"custom\":true"))
            }
            assertFalse(original.switchType("plex").copy(timeout = "0").valid)
            assertFalse(original.copy(interval = "1.5").valid)
            val count = writes.size
            assertFalse(repo.updateMediaServer(owner, original, original.copy(service = original.service.copy(name = "B"))))
            for (bad in listOf("null", "[$emby,$emby]", "[$other]", "[$emby,5]", "{}")) {
                rows = bad
                assertFalse(repo.updateMediaServer(owner, original, edited))
                assertFalse(repo.updateMediaServer(owner, original, null))
            }
            assertEquals(count, writes.size)
            rows = "[$emby]"
            ok = false
            assertFalse(repo.updateMediaServer(owner, original, null))
            assertEquals("[]", writes.last())
            api.login(repo, "b")
            assertFalse(repo.updateMediaServer(owner, original, edited))
            assertEquals(count + 1, writes.size)
        }
    }

    /** 通过真实仓库验证下载选项、切换类型、默认交接及失败时不整表覆盖。 */
    @Test fun downloaderOptionsPreserveMappingsAndRejectStaleLists() = runBlocking {
        ApiFixture().use { api ->
            val qb = """{"name":"A","type":"qbittorrent","enabled":true,"custom":17,"config":{"host":"http://demo.test","apikey":"synthetic","sequentail":true,"custom":"keep"},"path_mapping":[["cloud-2:/a:b","D:/media"]]}"""
            val tr = """{"name":"B","type":"transmission","default":true,"enabled":true,"config":{"host":"http://tr.test","rename_partial_files":false}}"""
            var rows = "[$qb,$tr]"
            var reply = """{"success":true}"""
            val writes = mutableListOf<String>()
            api.route = { exchange ->
                if (!exchange.requestURI.path.endsWith("/setting/Downloaders")) exchange.reply(404, "{}")
                else if (exchange.requestMethod == "GET") exchange.reply(200, """{"success":true,"data":{"value":$rows}}""")
                else {
                    writes += exchange.requestBody.reader().readText()
                    exchange.reply(200, reply)
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val list = repo.fetchDownloaderSettings(owner).getOrThrow()
            val first = list.first()
            val mapping = first.mappings.single()
            assertEquals("cloud-2", mapping.storage)
            assertEquals("/a:b", mapping.path)
            assertTrue(DownloaderMapping("C:\\a", "/b").valid)
            assertFalse(DownloaderMapping("remote:C:/a", "/b").valid)
            assertEquals("/a:b", mapping.select("local").source)
            assertTrue(first.switches.getValue("incomplete_files_ext"))
            assertFalse(list.last().switches.getValue("rename_partial_files"))
            val draft = first.service.copy(name = "renamed", isDefault = true, apikey = "")
            val changes = first.switches + mapOf("incomplete_files_ext" to false, "category" to true, "force_resume" to true, "first_last_piece" to true)
            assertTrue(repo.updateDownloader(owner, first, draft, changes))
            val saved = DownloaderSettings.parse(Json.parseToJsonElement(writes.single()))
            assertTrue(saved.first().service.isDefault)
            assertFalse(saved.last().service.isDefault)
            assertEquals("", saved.first().service.apikey)
            assertEquals(first.mappings, saved.first().mappings)
            assertEquals(changes, saved.first().switches)
            assertEquals("17", saved.first().source["custom"].toString())
            assertEquals("keep", saved.first().source.getValue("config").jsonObject.getValue("custom").jsonPrimitive.content)
            assertTrue(repo.updateDownloader(owner, first, draft.copy(type = "transmission"), mappings = emptyList()))
            val switched = DownloaderSettings.parse(Json.parseToJsonElement(writes.last())).first()
            val config = switched.source.getValue("config").jsonObject
            assertEquals(setOf("username", "password", "host", "custom", "rename_partial_files"), config.keys)
            assertTrue(switched.mappings.isEmpty())
            assertTrue(repo.updateDownloader(owner, list.last(), null))
            assertTrue(DownloaderSettings.parse(Json.parseToJsonElement(writes.last())).single().service.isDefault)
            assertFalse(repo.updateDownloader(owner, first, draft.copy(name = "B")))
            assertFalse(repo.updateDownloader(owner, first, draft, mappings = listOf(DownloaderMapping("relative", "/dl"))))
            for (invalid in listOf("[$qb,$qb]", "[$qb,null]", "[$tr]", "{}", "broken", "[$qb]".replace("true", "42"))) {
                rows = invalid
                assertFalse(repo.updateDownloader(owner, first, draft))
                assertFalse(repo.updateDownloader(owner, first, null))
            }
            assertEquals(3, writes.size)
            rows = "null"
            val new = DownloaderSettings.create(true)
            reply = """{"success":"true"}"""
            assertFalse(repo.updateDownloader(owner, new, draft))
            reply = """{"success":true}"""
            assertTrue(repo.updateDownloader(owner, new, draft))
            val created = DownloaderSettings.parse(Json.parseToJsonElement(writes.last())).single()
            assertTrue(created.switches.getValue("incomplete_files_ext"))
            assertFalse(created.switches.getValue("sequentail"))
            api.login(repo, "b")
            assertFalse(repo.updateDownloader(owner, new, draft))
            assertEquals(5, writes.size)
        }
    }

    /** 用户邮箱编辑不能改写头像、二次验证、数字渠道标识和隐藏权限，切换实例后不得再提交。 */
    @Test fun managedUserPreservesProfileAndNestedPermissionsAcrossEdits() = runBlocking {
        ApiFixture().use { api ->
            val raw = """{"id":20,"name":"member","email":"before@example.test","is_active":true,"is_otp":true,"is_superuser":false,"avatar":"relative.png","settings":{"theme":"dark","telegram_userid":123,"nickname":"old"},"permissions":{"manage":false,"search":false,"features":{"subscribe.music":false,"plugin.demo.main":false}},"unrelated":"omit"}"""
            val writes = mutableListOf<String>()
            var response = """{"success":true}"""
            var status = 200
            var users = "[$raw]"
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/user/") && exchange.requestMethod == "GET") {
                    exchange.reply(200, users)
                } else if (exchange.requestMethod in setOf("PUT", "POST", "DELETE")) {
                    writes += exchange.requestMethod + " " + exchange.requestURI.path + " " + exchange.requestBody.reader().readText()
                    exchange.reply(status, response)
                } else exchange.reply(404, "{}")
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val member = repo.fetchManagedUsers(owner).getOrThrow().single()
            assertEquals("123", member.profile("telegram_userid"))
            assertTrue(member.permission("subscribe.tv"))
            assertTrue(member.permission("manage.site"))
            assertFalse(member.permission("manage"))
            assertFalse(member.permission("subscribe.music"))
            assertTrue(member.isCurrent(20, "renamed"))
            val draft = UserForm(member, "member", "edited@example.test", true, false)
            assertTrue(repo.saveManagedUser(owner, draft, "").first)
            assertTrue(writes.single().startsWith("PUT /a/api/v1/user/ "))
            val saved = Json.parseToJsonElement(writes.single().substringAfter("/user/ ")).jsonObject
            val source = Json.parseToJsonElement(raw).jsonObject
            assertEquals(source.keys - "unrelated", saved.keys)
            for (key in saved.keys - "email") assertEquals(key, source[key], saved[key])
            assertEquals("edited@example.test", saved["email"]?.jsonPrimitive?.content)
            val edits = UserForm(member, "renamed", "", true, false,
                mapOf("nickname" to "new", "telegram_userid" to "", "theme" to "ignored"),
                mapOf("subscribe.tv" to false, "subscribe.music" to true, "search" to true, "manage" to true))
            val payload = edits.payload("", music = false, search = false)
            assertEquals("null", payload["email"].toString())
            assertEquals("null", payload.getValue("settings").jsonObject["telegram_userid"].toString())
            assertEquals("new", payload.getValue("settings").jsonObject.getValue("nickname").jsonPrimitive.content)
            assertEquals("dark", payload.getValue("settings").jsonObject.getValue("theme").jsonPrimitive.content)
            val roles = payload.getValue("permissions").jsonObject
            assertEquals("true", roles["manage"].toString())
            assertEquals("false", roles["search"].toString())
            for (key in listOf("subscribe.tv", "subscribe.music", "plugin.demo.main")) {
                assertEquals("false", roles.getValue("features").jsonObject[key].toString())
            }
            for (invalid in listOf("{}", "<html>", """{"success":"true"}""", """{"success":false}""")) {
                response = invalid
                assertFalse(repo.saveManagedUser(owner, draft, "").first)
            }
            response = """{"success":true}"""
            status = 500
            assertFalse(repo.saveManagedUser(owner, draft, "").first)
            status = 200
            val creating = UserForm(null, "another", "", true, false, mapOf("nickname" to "new"))
            assertFalse(repo.saveManagedUser(owner, creating, "").first)
            assertTrue(repo.saveManagedUser(owner, creating, "synthetic-123").first)
            assertTrue(writes.last().startsWith("POST /a/api/v1/user/ "))
            assertFalse(Json.parseToJsonElement(writes.last().substringAfter("/user/ ")).jsonObject.containsKey("id"))
            val newPermissions = UserForm(null, "new", "", true, false,
                permissions = mapOf("subscribe.tv" to false)).payload("synthetic", music = false, search = false)
                .getValue("permissions").jsonObject
            assertEquals("false", newPermissions.getValue("features").jsonObject["subscribe.tv"].toString())
            assertNull(newPermissions["search"])
            assertNull(newPermissions.getValue("features").jsonObject["subscribe.music"])
            users = "[$raw,$raw]"
            assertTrue(repo.fetchManagedUsers(owner).isFailure)
            users = "[$raw]".replace("is_superuser\":false", "is_superuser\":true")
            val admin = repo.fetchManagedUsers(owner).getOrThrow().single()
            assertTrue(admin.identity.isSuperuser)
            val before = writes.size
            assertFalse(repo.deleteManagedUser(admin).first)
            users = users.replace("20", "7")
            val self = repo.fetchManagedUsers(owner).getOrThrow().single()
            assertFalse(repo.saveManagedUser(owner, UserForm(self, "renamed", "", false, false), "").first)
            assertFalse(repo.deleteManagedUser(self).first)
            api.login(repo, "b")
            assertFalse(repo.saveManagedUser(owner, edits, "").first)
            assertFalse(repo.saveManagedUser(repo.captureGlobalSearchSession(), edits, "").first)
            assertFalse(repo.deleteManagedUser(member).first)
            assertEquals(before, writes.size)
        }
    }

    /** 四个真实榜单接口保留首次排名，同一专辑重复或更换标题不得重复进入 Compose 列表。 */
    @Test fun musicFeedsDeduplicateAlbumsWithoutChangingFirstRankedMetadata() = runBlocking {
        ApiFixture().use { api ->
            val first = """{"media_id":"21159e3f-172e-43f6-aa7d-8e06a81fea49","title":"ARIRANG","artist":"synthetic artist","media_source":"musicbrainz"}"""
            val renamed = first.replace("ARIRANG", "ARIRANG updated")
            api.route = { exchange -> exchange.reply(200, """{"success":true,"data":[$first,$first,$renamed,{"media_id":"second","title":"Second","media_source":"musicbrainz"}]}""") }
            val repo = repository(); api.login(repo, "a")
            for (feed in listOf("douban", "weekly", "popular", "latest")) {
                val albums = repo.fetchMusicFeed(feed)
                assertEquals(feed, listOf("ARIRANG", "Second"), albums.map { it.title })
            }
        }
    }

    /** 去重按真实详情身份区分来源和发行，别名 ID 指向同一专辑时仍归为同一条。 */
    @Test fun musicFeedIdentityPreservesSourcesAndReleaseVariants() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange -> exchange.reply(200, """{"success":true,"data":[
                {"media_id":"alias-one","album_id":"album","title":"first","media_source":"musicbrainz"},
                {"media_id":"alias-two","album_id":"album","title":"same album","media_source":"musicbrainz"},
                {"media_id":"alias-one","album_id":"album","title":"other source","media_source":"douban"},
                {"media_id":"alias-one","album_id":"album","musicbrainz_release_id":"release-one","title":"edition one","media_source":"musicbrainz"},
                {"media_id":"alias-two","album_id":"album","musicbrainz_release_id":"release-one","title":"edition one renamed","media_source":"musicbrainz"},
                {"media_id":"alias-one","album_id":"album","musicbrainz_release_id":"release-two","title":"edition two","media_source":"musicbrainz"}
            ]}""") }
            val repo = repository(); api.login(repo, "a")
            val albums = repo.fetchMusicFeed("popular")
            assertEquals(listOf("first", "other source", "edition one", "edition two"), albums.map { it.title })
            assertEquals(listOf(null, null, "release-one", "release-two"), albums.map { it.releaseId })
        }
    }

    /** 缺 ID 的旧响应按完整后备信息去重，不能误合并同名不同艺人或年份。 */
    @Test fun musicFeedWithoutServerIdentityPreservesDistinctNamesakes() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange -> exchange.reply(200, """{"success":true,"data":[
                {"title":"same title","artist":"artist A","year":"2024"},
                {"title":"same title","artist":"artist A","year":"2024"},
                {"title":"same title","artist":"artist B","year":"2024"},
                {"title":"same title","artist":"artist A","year":"2025"}
            ]}""") }
            val repo = repository(); api.login(repo, "a")
            val albums = repo.fetchMusicFeed("douban")
            assertEquals(listOf("artist A|2024", "artist B|2024", "artist A|2025"), albums.map { "${it.artist}|${it.year}" })
        }
    }

    /** 艺人作品接口与榜单遵循相同保序规则，不随重复条目的展示标题变更产生第二张卡片。 */
    @Test fun musicArtistAlbumsUseTheSameStableDeduplication() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/albums")) exchange.reply(200, """{"success":true,"data":[
                    {"media_id":"album","title":"first"},{"media_id":"album","title":"renamed"},
                    {"media_id":"album","title":"release","musicbrainz_release_id":"edition"}
                ]}""") else exchange.reply(200, """{"success":true,"data":{"name":"artist"}}""")
            }
            val repo = repository(); api.login(repo, "a")
            val artist = repo.fetchMusicArtistDetail("artist", "musicbrainz")!!
            assertEquals(listOf("first", "release"), artist.albums.map { it.title })
        }
    }

    /** 注销撤销介质失败不得删除认证或报告成功，且当前进程立即拒绝读取旧卡片。 */
    @Test fun logoutFailsClosedWhenWidgetRevocationCannotPersist() = runBlocking {
        ApiFixture().use { api ->
            val context = MemoryContext.create()
            val repo = testRepository(context, JvmSecretCipher())
            api.login(repo, "a")
            val auth = repo.session.value as SessionState.Authenticated
            val prefs = context.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
            NativeWidgetSessionStore.stampCurrentScope(prefs.edit(), context).putString("private", "synthetic").commit()
            context.rejectWidgetJournalWrites = true

            assertFalse(repo.logout())
            assertSame(auth, repo.session.value)
            assertEquals(auth.token, repo.secretStore.loadToken(auth.serverUrl))
            assertNull(NativeWidgetSessionStore.currentGeneration(context))
            assertEquals(NativeWidgetSessionStore.Freshness.LOGGED_OUT, NativeWidgetSessionStore.freshness(context, prefs))
            context.rejectWidgetJournalWrites = false
            assertTrue(repo.logout())
            assertNull(repo.secretStore.loadToken(auth.serverUrl))
        }
    }

    /** 搜索匿名资格仅随认证换代，资料水合保留；同身份 true→true 重登也不能复用旧资格。 */
    @Test fun globalSearchSessionChangesForEveryAuthenticationGeneration() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "a")
            val first = repo.captureGlobalSearchSession()
            assertSame(first, repo.globalSearchSession.value)
            assertTrue(repo.isGlobalSearchSessionCurrent(first))
            val auth = repo.session.value as SessionState.Authenticated
            api.currentUser = { it.reply(200, """{"id":7,"name":"member-7","is_superuser":true,"avatar":"hydrated","permissions":{}}""") }
            repo.hydrateAuthenticatedSession()
            assertEquals("hydrated", (repo.session.value as SessionState.Authenticated).identity.avatar)
            assertSame(first, repo.captureGlobalSearchSession())
            // 不经过 connect/logout，生产密码登录直接把已认证态替换为同一身份的新认证。
            assertTrue(repo.login(auth.serverUrl, "member-7", "synthetic") is LoginOutcome.Success)
            val second = repo.captureGlobalSearchSession()
            assertNotSame(first, second)
            assertSame(second, repo.globalSearchSession.value)
            assertFalse(repo.isGlobalSearchSessionCurrent(first))
            assertTrue(repo.isGlobalSearchSessionCurrent(second))
            repo.logout()
            assertFalse(repo.isGlobalSearchSessionCurrent(second))
            api.login(repo, "b", 8)
            assertNotSame(second, repo.captureGlobalSearchSession())
        }
    }

    /** 密码挑战后首次提交验证码即可登录；复制分组空白不能改变六位口令或丢失前导零。 */
    @Test fun passwordLoginAcceptsFirstOtpSubmissionIncludingGroupedCopies() = runBlocking {
        for (input in listOf("012345", "012 345", "\t012\u00a0345\n", "012\u202f345")) {
            ApiFixture().use { api ->
                val forms = CopyOnWriteArrayList<okhttp3.HttpUrl>()
                api.passwordLogin = { exchange ->
                    assertEquals("POST", exchange.requestMethod)
                    assertNull(exchange.requestHeaders["Authorization"])
                    val form = okhttp3.HttpUrl.Builder().scheme("http").host("127.0.0.1")
                        .encodedQuery(exchange.requestBody.bufferedReader().readText()).build()
                    forms += form
                    assertEquals("member+7", form.queryParameter("username"))
                    assertEquals(" synthetic&password+ ", form.queryParameter("password"))
                    when (form.queryParameter("otp_password")) {
                        "" -> exchange.reply(401,
                            """{"success":false,"message":"需要二次验证","data":{"mfa_methods":["otp"]}}""")
                        "012345" -> exchange.reply(200,
                            """{"access_token":"synthetic-otp","user_name":"member+7","super_user":true,"permissions":{}}""")
                        else -> exchange.reply(401, """{"detail":"用户名或密码错误"}""")
                    }
                }
                val repo = repository()
                val url = repo.connectServer("${api.base}/a").getOrThrow()
                assertTrue(repo.login(url, " member+7 ", " synthetic&password+ ") is LoginOutcome.OtpRequired)
                assertTrue(repo.session.value is SessionState.NeedsLogin)
                assertTrue(repo.login(url, " member+7 ", " synthetic&password+ ", input) is LoginOutcome.Success)
                assertEquals(listOf("", "012345"), forms.map { it.queryParameter("otp_password") })
                assertEquals("synthetic-otp", (repo.session.value as SessionState.Authenticated).token)
            }
        }
    }

    /** 不完整、超长或混入非数字的验证码须在本机拒绝，不能消耗后端登录失败次数。 */
    @Test fun malformedOtpDoesNotSendPasswordRequests() = runBlocking {
        ApiFixture().use { api ->
            var attempts = 0
            api.passwordLogin = { exchange ->
                attempts++
                exchange.reply(401, """{"detail":"用户名或密码错误"}""")
            }
            val repo = repository()
            val url = repo.connectServer("${api.base}/a").getOrThrow()
            for (input in listOf("01234", "0123456", "012x45", "012-345")) {
                val result = repo.login(url, "member-7", "synthetic", input)
                assertTrue(result is LoginOutcome.Failure)
                assertTrue((result as LoginOutcome.Failure).message.contains("6 位数字"))
            }
            assertEquals(0, attempts)
            assertTrue(repo.session.value is SessionState.NeedsLogin)
        }
    }

    /** 后端合并了密码与 OTP 失败原因；提示须包含验证码且不能自动重放已提交的口令。 */
    @Test fun rejectedOtpHasAccurateHintWithoutAutomaticRetry() = runBlocking {
        ApiFixture().use { api ->
            var attempts = 0
            var detail = "用户名或密码错误"
            api.passwordLogin = { exchange ->
                attempts++
                exchange.reply(401, """{"detail":"$detail"}""")
            }
            val repo = repository()
            val url = repo.connectServer("${api.base}/a").getOrThrow()
            val result = repo.login(url, "member-7", "synthetic", "012345") as LoginOutcome.Failure
            assertTrue(result.message.contains("验证码"))
            assertTrue(result.message.contains("最新"))
            assertEquals(1, attempts)
            assertTrue(repo.session.value is SessionState.NeedsLogin)

            val passwordOnly = repo.login(url, "member-7", "synthetic") as LoginOutcome.Failure
            assertEquals(detail, passwordOnly.message)
            detail = "账号已被停用"
            val disabled = repo.login(url, "member-7", "synthetic", "012345") as LoginOutcome.Failure
            assertEquals(detail, disabled.message)
            assertEquals(3, attempts)
        }
    }

    /** 同实例换账号或换实例后，旧成功、失败与 OTP 均成为静默撤销，不触碰新账号。 */
    @Test fun latePasswordResponsesCannotReplaceNewLoginOrDisplayOtp() = runBlocking {
        for ((status, response) in listOf(
            200 to """{"access_token":"synthetic-old","user_name":"old"}""",
            401 to """{"detail":"synthetic-old-error"}""",
            401 to """{"data":{"mfa_methods":["otp"]}}""",
        )) for (sameInstance in listOf(false, true)) ApiFixture().use { api ->
            val started = CountDownLatch(1); val release = CountDownLatch(1)
            val requests = java.util.concurrent.atomic.AtomicInteger()
            api.passwordLogin = { exchange ->
                if (requests.incrementAndGet() == 1) {
                    started.countDown(); check(release.await(10, TimeUnit.SECONDS))
                    exchange.reply(status, response)
                } else exchange.reply(200, """{"access_token":"synthetic-new","user_name":"new"}""")
            }
            api.currentUser = { exchange ->
                assertFalse(exchange.requestHeaders["Authorization"].orEmpty().contains("Bearer synthetic-old"))
                exchange.reply(200, """{"id":9,"name":"new","is_active":true,"permissions":{}}""")
            }
            val repo = repository(); val url = repo.connectServer("${api.base}/a").getOrThrow()
            val old = async(kotlinx.coroutines.Dispatchers.Default) { repo.login(url, "old", "synthetic-old-password") }
            try {
                check(started.await(5, TimeUnit.SECONDS))
                val target = if (sameInstance) url else repo.connectServer("${api.base}/b").getOrThrow()
                assertTrue(repo.login(target, "new", "synthetic-new-password") is LoginOutcome.Success)
                val auth = repo.session.value
                release.countDown()
                assertTrue((old.await() as LoginOutcome.Failure).canceled)
                assertSame(auth, repo.session.value)
                assertEquals("synthetic-new", (auth as SessionState.Authenticated).token)
            } finally { release.countDown(); old.cancel() }
        }
    }

    /** 页面离开、注销和遗忘同步作废旧 ticket，迟到成功不能持久化或激活会话。 */
    @Test fun leavingOrRevokingPasswordAttemptDiscardsLateSuccess() = runBlocking {
        for (action in listOf("page", "connection", "logout", "forget")) ApiFixture().use { api ->
            val started = CountDownLatch(1); val release = CountDownLatch(1)
            api.passwordLogin = { exchange ->
                started.countDown(); check(release.await(10, TimeUnit.SECONDS))
                exchange.reply(200, """{"access_token":"synthetic-old"}""")
            }
            val repo = repository(); val url = repo.connectServer("${api.base}/a").getOrThrow()
            val ticket = repo.beginLoginAttempt(url)
            val old = async(kotlinx.coroutines.Dispatchers.Default) { repo.login(url, "old", "synthetic", attempt = ticket) }
            try {
                check(started.await(5, TimeUnit.SECONDS))
                when (action) {
                    "page" -> repo.cancelLoginAttempt(ticket)
                    "connection" -> repo.openServerConnection()
                    "logout" -> repo.logout()
                    else -> repo.forgetServer(url)
                }
                val expected = repo.session.value
                release.countDown()
                assertTrue((old.await() as LoginOutcome.Failure).canceled)
                assertSame(expected, repo.session.value)
                assertNull(repo.secretStore.loadToken(url))
            } finally { release.countDown(); old.cancel() }
        }
    }

    /** 本地令牌删除失败时显式登出与遗忘必须保留活跃会话，修复存储后才能完成操作。 */
    @Test fun logoutAndForgetStorageFailurePreservesAuthenticatedSession() = runBlocking {
        ApiFixture().use { api ->
            val context = MemoryContext.create()
            val repo = testRepository(context, JvmSecretCipher())
            val url = repo.connectServer("${api.base}/a").getOrThrow()
            assertTrue(repo.login(url, "member", "synthetic") is LoginOutcome.Success)
            val authenticated = repo.session.value

            context.rejectCommits = true
            assertFalse(repo.logout())
            assertSame(authenticated, repo.session.value)
            assertEquals("synthetic-a-7", repo.secretStore.loadToken(url))
            assertTrue(repo.secretStore.loadServers().any { it.url == url })
            assertFalse(repo.forgetServer(url))
            assertSame(authenticated, repo.session.value)
            assertEquals("synthetic-a-7", repo.secretStore.loadToken(url))
            assertTrue(repo.secretStore.loadServers().any { it.url == url })

            context.rejectCommits = false
            assertTrue(repo.logout())
            assertTrue(repo.session.value is SessionState.NeedsLogin)
            assertNull(repo.secretStore.loadToken(url))
        }
    }

    /** 连接新实例的目录和活动地址共用一次提交；提交失败不遗留半完成地址或替换当前会话。 */
    @Test fun failedServerActivationPreservesDirectoryActiveAddressAndSession() {
        ApiFixture().use { api ->
            val context = MemoryContext.create()
            val repo = testRepository(context, JvmSecretCipher())
            val originalUrl = repo.connectServer("${api.base}/a").getOrThrow()
            val originalSession = repo.session.value
            assertEquals(originalUrl, repo.secretStore.activeServerUrl())
            assertEquals(listOf(originalUrl), repo.secretStore.loadServers().map { it.url })

            context.rejectCommits = true
            val result = repo.connectServer("${api.base}/b")

            assertTrue(result.isFailure)
            assertSame(originalSession, repo.session.value)
            assertEquals(originalUrl, repo.secretStore.activeServerUrl())
            assertEquals(listOf(originalUrl), repo.secretStore.loadServers().map { it.url })
        }
    }

    /** 身份补读挂起时新登录已生效，旧资料不得提交，也不能再请求旧实例的图片配置。 */
    @Test fun latePasswordIdentityCannotPersistOrHydrateNewSession() = runBlocking {
        ApiFixture().use { api ->
            val started = CountDownLatch(1); val release = CountDownLatch(1)
            val identities = java.util.concurrent.atomic.AtomicInteger()
            val settings = CopyOnWriteArrayList<String>()
            api.currentUser = { exchange ->
                if (identities.incrementAndGet() == 1) {
                    started.countDown(); check(release.await(10, TimeUnit.SECONDS))
                    exchange.reply(200, """{"id":7,"name":"old"}""")
                } else exchange.reply(200, """{"id":9,"name":"new"}""")
            }
            api.systemGlobal = { exchange -> settings += exchange.requestURI.path; exchange.reply(200, "{}") }
            val repo = repository(); val url = repo.connectServer("${api.base}/a").getOrThrow()
            val old = async(kotlinx.coroutines.Dispatchers.Default) { repo.login(url, "old", "synthetic") }
            try {
                check(started.await(5, TimeUnit.SECONDS))
                api.login(repo, "b", 9)
                val expected = repo.session.value
                release.countDown()
                assertTrue((old.await() as LoginOutcome.Failure).canceled)
                assertSame(expected, repo.session.value)
                assertTrue(settings.none { it.startsWith("/a/") })
                assertEquals("new", (expected as SessionState.Authenticated).identity.name)
            } finally { release.countDown(); old.cancel() }
        }
    }

    /** 网络协程取消须保持取消语义，不能被转换成网络失败或登录成功。 */
    @Test fun canceledPasswordNetworkJobNeverCommits() = runBlocking {
        ApiFixture().use { api ->
            val started = CountDownLatch(1); val release = CountDownLatch(1)
            api.passwordLogin = { exchange ->
                started.countDown(); check(release.await(10, TimeUnit.SECONDS))
                exchange.reply(200, """{"access_token":"synthetic-canceled"}""")
            }
            val repo = repository(); val url = repo.connectServer("${api.base}/a").getOrThrow()
            val ticket = repo.beginLoginAttempt(url)
            val old = async(kotlinx.coroutines.Dispatchers.Default) { repo.login(url, "old", "synthetic", attempt = ticket) }
            try {
                check(started.await(5, TimeUnit.SECONDS))
                old.cancel(); release.countDown(); old.join()
                assertTrue(old.isCancelled)
                assertFalse("取消后候选回执必须立即失去写入资格", ticket.cookies.permits(url))
                assertTrue(repo.session.value is SessionState.NeedsLogin)
                assertNull(repo.secretStore.loadToken(url))
            } finally { release.countDown(); old.cancel() }
        }
    }

    /** 图片策略补读只能写原代次；旧 hydration 不得为新会话预热 Cookie 或补读用户。 */
    @Test fun oldHydrationStopsAfterLateImageSettings() = runBlocking {
        ApiFixture().use { api ->
            val started = CountDownLatch(1); val release = CountDownLatch(1)
            val hold = java.util.concurrent.atomic.AtomicBoolean(false)
            val identities = java.util.concurrent.atomic.AtomicInteger()
            api.currentUser = { exchange ->
                identities.incrementAndGet()
                exchange.reply(200, """{"id":9,"name":"new"}""")
            }
            api.systemGlobal = { exchange ->
                if (exchange.requestURI.path.startsWith("/a/") && hold.get()) {
                    started.countDown(); check(release.await(10, TimeUnit.SECONDS))
                    exchange.reply(200, """{"TMDB_IMAGE_DOMAIN":"stale.invalid"}""")
                } else exchange.reply(200, """{"TMDB_IMAGE_DOMAIN":"current.invalid"}""")
            }
            val repo = repository(); api.login(repo, "a"); hold.set(true)
            val pending = async(kotlinx.coroutines.Dispatchers.Default) { repo.hydrateAuthenticatedSession() }
            try {
                check(started.await(5, TimeUnit.SECONDS))
                api.login(repo, "b", 9)
                val expected = repo.session.value; val count = identities.get()
                release.countDown(); pending.await()
                assertSame(expected, repo.session.value)
                assertEquals(count, identities.get())
                assertEquals("current.invalid", repo.globalImageConfig.tmdbImageDomain)
                assertNull(repo.secretStore.loadGlobalImageConfig("${api.base}/a")?.takeIf { it.tmdbImageDomain == "stale.invalid" })
            } finally { release.countDown(); pending.cancel() }
        }
    }

    /** ticket 绑定仓库与规范化实例，不能由另一个仓库或另一地址复用。 */
    @Test fun loginAttemptTicketCannotBeReboundAndOldCancelCannotRevokeNewAttempt() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); val url = repo.connectServer("${api.base}/a").getOrThrow()
            val old = repo.beginLoginAttempt(url); val current = repo.beginLoginAttempt(url)
            repo.cancelLoginAttempt(old)
            assertTrue(repo.isLoginAttemptCurrent(current))
            assertFalse(repo.isLoginAttemptCurrent(old))
            assertTrue((repo.login("${api.base}/b", "member", "synthetic", attempt = current) as LoginOutcome.Failure).canceled)
            assertTrue("错误实例不得撤销原认证 Cookie", current.cookies.permits(url))
            assertTrue((repository().login(url, "member", "synthetic", attempt = current) as LoginOutcome.Failure).canceled)
            assertTrue("其他仓库不得撤销原认证 Cookie", current.cookies.permits(url))
            assertTrue(repo.login(url, "member", "synthetic", attempt = current) is LoginOutcome.Success)
            assertTrue(repo.isLoginAttemptCurrent(current))
        }
    }

    /** Keystore 加密进行中取消必须回滚已写秘密，不能激活会话或复活记住的密码。 */
    @Test fun cancelDuringSecretEncryptionRollsBackTokenAndCredentials() = runBlocking {
        for (blockCredential in listOf(false, true)) ApiFixture().use { api ->
            val started = CountDownLatch(1); val release = CountDownLatch(1)
            val context = MemoryContext.create()
            val repo = testRepository(context)
            val url = repo.connectServer("${api.base}/a").getOrThrow()
            val cipher = object : NativeSecretCipher {
                /** 测试仅替换系统密钥服务，生产存储与会话提交逻辑保持不变。 */
                override fun encrypt(plain: String): String {
                    if (plain.contains(if (blockCredential) "synthetic-password-cancel" else "synthetic-a-7")) {
                        started.countDown(); check(release.await(10, TimeUnit.SECONDS))
                    }
                    return java.util.Base64.getEncoder().encodeToString(plain.toByteArray())
                }
                /** 读取测试进程内的合成密文以验证存储回滚，不涉及真实用户秘密。 */
                override fun decrypt(encoded: String): String? = String(java.util.Base64.getDecoder().decode(encoded))
            }
            NativeSecretStore::class.java.getDeclaredField("cipher").apply { isAccessible = true }.set(repo.secretStore, cipher)
            repo.secretStore.keepLogin = true
            repo.secretStore.setRememberCredentials(url, true)
            val pending = async(kotlinx.coroutines.Dispatchers.Default) { repo.login(url, "old", "synthetic-password-cancel") }
            try {
                check(started.await(5, TimeUnit.SECONDS))
                pending.cancel(); release.countDown(); pending.join()
                assertTrue(pending.isCancelled)
                assertTrue(repo.session.value is SessionState.NeedsLogin)
                assertNull(repo.secretStore.loadToken(url))
                assertNull(repo.secretStore.loadCredentials(url))
                assertEquals("", repo.savedServers.value.single().username)
            } finally { release.countDown(); pending.cancel() }
        }
    }

    /** 兼容通行密钥的入口探测挂起时密码重试开始，旧响应不得继续 start 或影响新尝试。 */
    @Test fun compatiblePasskeyLateMarkerCannotContinueAfterPasswordRetry() = runBlocking {
        ApiFixture().use { api ->
            val started = CountDownLatch(1); val release = CountDownLatch(1)
            val starts = java.util.concurrent.atomic.AtomicInteger()
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/native-passkey.json")) {
                    started.countDown(); check(release.await(10, TimeUnit.SECONDS))
                    exchange.reply(200, """{"protocol":"moviepilot.passkey","version":1}""")
                } else { starts.incrementAndGet(); exchange.reply(404, "{}") }
            }
            val repo = repository(); val url = repo.connectServer("${api.base}/a").getOrThrow()
            val old = async(kotlinx.coroutines.Dispatchers.Default) {
                repo.loginWithPasskey(url) { error("旧尝试不可拉起浏览器") }
            }
            try {
                check(started.await(5, TimeUnit.SECONDS))
                val retry = repo.beginLoginAttempt(url)
                release.countDown()
                assertTrue((old.await() as LoginOutcome.Failure).canceled)
                assertTrue(repo.isLoginAttemptCurrent(retry))
                assertEquals(0, starts.get())
                assertTrue(repo.login(url, "member", "synthetic", attempt = retry) is LoginOutcome.Success)
            } finally { release.countDown(); old.cancel() }
        }
    }

    /** 原生通行密钥系统面板成功或失败都受统一 ticket 约束，密码重试无需等会话激活即可撤销它。 */
    @Test fun nativePasskeyPanelResultCannotOutlivePasswordAttempt() = runBlocking {
        for (fail in listOf(false, true)) ApiFixture().use { api ->
            val finishes = java.util.concurrent.atomic.AtomicInteger()
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/native/authenticate/start")) {
                    exchange.reply(200, nativePasskeyOptions("${api.base}/a"))
                } else { finishes.incrementAndGet(); exchange.reply(404, "{}") }
            }
            val repo = repository(); val url = repo.connectServer("${api.base}/a").getOrThrow()
            var retry: LoginAttemptSnapshot? = null
            val result = repo.loginWithNativePasskey(url) {
                retry = repo.beginLoginAttempt(url)
                if (fail) throw NativePasskeyException("synthetic-late-failure")
                """{"type":"public-key","id":"local"}"""
            }
            assertTrue((result as LoginOutcome.Failure).canceled)
            assertEquals(0, finishes.get())
            assertTrue(repo.isLoginAttemptCurrent(checkNotNull(retry)))
            assertTrue(repo.login(url, "member", "synthetic", attempt = checkNotNull(retry)) is LoginOutcome.Success)
        }
    }

    /** 原生 finish 或身份确认返回过晚，不得覆盖已完成的新密码会话。 */
    @Test fun nativePasskeyLateFinishAndIdentityCannotReplaceNewPasswordSession() = runBlocking {
        for (phase in listOf("finish", "identity")) ApiFixture().use { api ->
            val started = CountDownLatch(1); val release = CountDownLatch(1)
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/native/authenticate/start")) {
                    exchange.reply(200, nativePasskeyOptions("${api.base}/a"))
                } else if (exchange.requestURI.path.endsWith("/native/authenticate/finish")) {
                    if (phase == "finish") { started.countDown(); check(release.await(10, TimeUnit.SECONDS)) }
                    exchange.reply(200, """{"access_token":"synthetic-native-old","user_name":"old"}""")
                } else exchange.reply(404, "{}")
            }
            api.currentUser = { exchange ->
                if (exchange.requestHeaders["Authorization"].orEmpty().contains("Bearer synthetic-native-old")) {
                    if (phase == "identity") { started.countDown(); check(release.await(10, TimeUnit.SECONDS)) }
                    exchange.reply(200, """{"id":7,"name":"old","is_active":true}""")
                } else exchange.reply(200, """{"id":9,"name":"new","is_active":true}""")
            }
            val repo = repository(); val url = repo.connectServer("${api.base}/a").getOrThrow()
            val old = async(kotlinx.coroutines.Dispatchers.Default) {
                repo.loginWithNativePasskey(url) { """{"type":"public-key","id":"local"}""" }
            }
            try {
                check(started.await(5, TimeUnit.SECONDS))
                assertTrue(repo.login(url, "new", "synthetic") is LoginOutcome.Success)
                val expected = repo.session.value
                release.countDown()
                assertTrue((old.await() as LoginOutcome.Failure).canceled)
                assertSame(expected, repo.session.value)
                assertEquals("new", (expected as SessionState.Authenticated).identity.name)
            } finally { release.countDown(); old.cancel() }
        }
    }

    /** 候选登录身份确认不能在传输层按相同令牌重新绑定当前会话的失效回调。 */
    @Test fun candidateIdentityUnauthorizedCannotExpireExistingSession() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val original = repo.session.value
            val recaptures = java.util.concurrent.atomic.AtomicInteger()
            repo.transport.authFailureHandlerProvider = { _, _ -> recaptures.incrementAndGet(); error("candidate identity is not an active session") }
            api.currentUser = { it.reply(401, "{}") }
            val result = repo.login("${api.base}/a", "member", "synthetic")
            assertTrue(result is LoginOutcome.Failure)
            assertSame(original, repo.session.value)
            assertEquals(0, recaptures.get())
        }
    }

    /** 普通鉴权请求也固定仓库已捕获回调；当前 401 登出，普通无权限 403 保留会话。 */
    @Test fun regularRequestsPinAuthHandlerAndKeepOrdinaryForbiddenSession() = runBlocking {
        for (status in listOf(401, 403)) ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val original = repo.session.value
            val recaptures = java.util.concurrent.atomic.AtomicInteger()
            repo.transport.authFailureHandlerProvider = { _, _ -> recaptures.incrementAndGet(); error("must not recapture in IO") }
            api.route = { it.reply(status, """{"detail":"没有权限访问此资源"}""") }
            val response = repo.authedRequest(listOf("ownership"))
            assertEquals(0, recaptures.get())
            if (status == 401) {
                assertTrue(response.isFailure)
                assertTrue(repo.session.value is SessionState.NeedsLogin)
            } else {
                assertEquals(403, response.getOrThrow().status)
                assertSame(original, repo.session.value)
            }
        }
    }

    /** 排期使用真实 HTTP 鉴权通道，保留来源/季/剧集组，刷新后重新拉取且切会话不复用旧结果。 */
    @Test fun subscribeAirScheduleUsesMediaIdentityAndSessionCache() = runBlocking {
        ApiFixture().use { api ->
            val paths = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                val path = exchange.requestURI.path
                paths += path
                when {
                    path.endsWith("/subscribe/") -> exchange.reply(200,
                        """{"success":true,"data":[{"id":1,"name":"合成追剧","type":"电视剧","media_source":"douban","media_id":"123","season":2,"episode_group":"group-1","total_episode":12,"lack_episode":3,"completed_episode":9,"note":"[1,3,7]"}]}""")
                    path.endsWith("/media/123") -> {
                        assertEquals("media_source=douban&type_name=%E7%94%B5%E8%A7%86%E5%89%A7", exchange.requestURI.rawQuery)
                        exchange.reply(200, """{"success":true,"data":{"tmdb_id":"42"}}""")
                    }
                    path.endsWith("/tmdb/42/2") -> {
                        assertEquals("episode_group=group-1", exchange.requestURI.rawQuery)
                        exchange.reply(200, """{"success":true,"data":[{"episode_number":10,"air_date":"2026-12-08"}]}""")
                    }
                    path.endsWith("/media/42") -> exchange.reply(200,
                        """{"success":true,"data":{"release_date":"2026-12-08"}}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val sub = repo.fetchSubscriptions().single()
            assertEquals(listOf(1, 3, 7), sub.note)
            assertEquals(9, sub.completedEpisode)
            assertEquals("2026-12-08", repo.fetchSubscribeAirSchedule(sub)?.episodeAirDates?.get(10))
            repo.fetchSubscribeAirSchedule(sub)
            assertEquals(1, paths.count { it.endsWith("/tmdb/42/2") })
            repo.invalidateSubscribeAirSchedules()
            repo.fetchSubscribeAirSchedule(sub)
            assertEquals(2, paths.count { it.endsWith("/tmdb/42/2") })
            val movie = sub.copy(type = "电影", mediaSource = "themoviedb", mediaId = "42")
            assertEquals("2026-12-08", repo.fetchSubscribeAirSchedule(movie)?.releaseDate)
            val direct = sub.copy(mediaSource = "themoviedb", mediaId = "42")
            repo.fetchSubscribeAirSchedule(direct)
            assertEquals(3, paths.count { it.endsWith("/tmdb/42/2") })
            api.login(repo, "b")
            assertNull(repo.cachedSubscribeAirSchedule(sub))
            repo.fetchSubscribeAirSchedule(sub)
            assertTrue(paths.contains("/b/api/v1/tmdb/42/2"))
        }
    }

    /** 标准 JSON 补丁通过真实 Rust 合并，保留多行规则、未知键与有符号/无符号 64 位整数。 */
    @Test fun pluginFormRustPatchPreservesMultilineAndLargeIntegers() {
        val original = kotlinx.serialization.json.Json.parseToJsonElement(
            """{"enabled":false,"spec_text":"rules:\n  - DOMAIN,example.invalid,DIRECT\n","future":{"id":9007199254740993},"min":-9223372036854775808,"max":18446744073709551615}""",
        ).jsonObject
        val merged = kotlinx.serialization.json.Json.parseToJsonElement(
            RustCoreBridge.applyPluginPatch(original.toString(), """{"enabled":true}"""),
        ).jsonObject
        assertEquals(original - "enabled", merged - "enabled")
        assertEquals("true", merged["enabled"]!!.jsonPrimitive.content)
    }

    /** 仅一次 PUT 完整模型到原端点，HTTP 与业务双成功才返回 true，失败不探测/重试。 */
    @Test fun pluginFormSaveUsesFullModelAndExplicitReceipt() = runBlocking {
        ApiFixture().use { api ->
            val requests = CopyOnWriteArrayList<String>()
            val bodies = CopyOnWriteArrayList<String>()
            var status = 200
            var receipt = """{"success":true,"data":null}"""
            api.route = { exchange ->
                requests += "${exchange.requestMethod} ${exchange.requestURI.path}"
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                bodies += exchange.requestBody.bufferedReader().readText()
                exchange.reply(status, receipt)
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            val model = """{"enabled":true,"spec_text":"rules:\n  - DOMAIN,example.invalid,DIRECT\n","future":{"id":9007199254740993}}"""
            val cases = listOf(
                Triple(200, """{"success":true,"data":null}""", true),
                Triple(200, """{"success":false}""", false),
                Triple(200, "{}", false), Triple(200, "[]", false),
                Triple(200, """{"success":"true"}""", false),
                Triple(200, """{"success":null}""", false),
                Triple(200, "{broken}", false), Triple(204, "", false),
                Triple(422, """{"success":true}""", false),
                Triple(500, """{"success":true}""", false),
            )
            for ((code, body, expected) in cases) {
                status = code; receipt = body
                val before = requests.size
                assertEquals(expected, repo.savePluginFormModel("SyntheticPlugin", model, session))
                assertEquals(before + 1, requests.size)
                assertEquals("PUT /a/api/v1/plugin/SyntheticPlugin", requests.last())
                assertEquals(model, bodies.last())
            }
        }
    }

    /** 成功保存/动作即使不显式强刷也绕缓存；列表失败保留旧快照和待同步水位。 */
    @Test fun installedPluginListRefreshesAfterFormSaveAndActionOnlyOnSuccess() = runBlocking {
        ApiFixture().use { api ->
            val state = java.util.concurrent.atomic.AtomicBoolean(false)
            val listFailure = java.util.concurrent.atomic.AtomicReference<Pair<Int, String>?>(null)
            val writeFailures = java.util.concurrent.atomic.AtomicBoolean(false)
            val listRequests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                val path = exchange.requestURI.path
                when {
                    path.endsWith("/plugin/") -> {
                        assertEquals("GET", exchange.requestMethod)
                        assertEquals("state=installed", exchange.requestURI.rawQuery)
                        listRequests += path
                        val failure = listFailure.get()
                        if (failure != null) exchange.reply(failure.first, failure.second) else
                            exchange.reply(200, """[{"id":"StatePlugin","plugin_name":"State","installed":true,"state":${state.get()}}]""")
                    }
                    path.endsWith("/plugin/remotes") -> exchange.reply(200, "[]")
                    path.endsWith("/plugin/statistic") || path.endsWith("/plugin/rating") -> exchange.reply(200, "{}")
                    path.endsWith("/plugin/StatePlugin/run") -> {
                        state.set(false)
                        exchange.reply(200, """{"success":true}""")
                    }
                    path.endsWith("/plugin/StatePlugin") && exchange.requestMethod == "PUT" -> {
                        if (writeFailures.get()) exchange.reply(500, """{"success":false}""") else {
                            state.set(true)
                            exchange.reply(200, """{"success":true}""")
                        }
                    }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            val initial = repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = false)!!
            assertFalse(initial.single().state)
            val initialSync = repo.pluginInstalledListSync.value!!
            assertEquals(session, initialSync.session)
            assertEquals(initialSync.revision, initialSync.syncedRevision)
            assertSame(initial, repo.installedPluginSnapshot(session))
            assertSame(initial, repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = false))
            assertEquals(1, listRequests.size)

            assertTrue(repo.savePluginFormModel("StatePlugin", """{"enabled":true}""", session))
            assertEquals(initialSync.copy(revision = initialSync.revision + 1), repo.pluginInstalledListSync.value)
            assertTrue(repo.pluginInstalledListSync.value!!.isPending)
            assertSame(initial, repo.installedPluginSnapshot(session))
            assertTrue(repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = false)!!.single().state)
            assertEquals(2, listRequests.size)
            val savedSync = repo.pluginInstalledListSync.value!!
            assertEquals(savedSync.revision, savedSync.syncedRevision)
            assertEquals(initialSync.requestSequence + 1, savedSync.requestSequence)
            assertFalse(savedSync.isPending)

            assertTrue(repo.triggerPluginAction("plugin/StatePlugin/run", "POST", "{}", session).first)
            assertEquals(savedSync.copy(revision = savedSync.revision + 1), repo.pluginInstalledListSync.value)
            assertTrue(repo.pluginInstalledListSync.value!!.isPending)
            val lastGood = repo.installedPluginSnapshot(session)!!
            for (failure in listOf(
                503 to "{}", 200 to """{"success":false,"data":[]}""",
                200 to """{"success":true,"data":null}""", 200 to "{broken}",
            )) {
                listFailure.set(failure)
                val before = repo.pluginInstalledListSync.value!!
                val requestsBefore = listRequests.size
                assertNull(repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = false))
                assertEquals(requestsBefore + 1, listRequests.size)
                assertEquals(before.copy(requestSequence = before.requestSequence + 1), repo.pluginInstalledListSync.value)
                assertSame(lastGood, repo.cachedInstalledPlugins)
                assertSame(lastGood, repo.installedPluginSnapshot(session))
                assertTrue(repo.pluginInstalledListSync.value!!.isPending)
            }
            listFailure.set(null)
            val readsBeforeRetry = listRequests.size
            assertFalse(repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = false)!!.single().state)
            assertEquals(readsBeforeRetry + 1, listRequests.size)
            val synced = repo.pluginInstalledListSync.value!!
            assertEquals(synced.revision, synced.syncedRevision)
            assertFalse(synced.isPending)

            writeFailures.set(true)
            assertFalse(repo.savePluginFormModel("StatePlugin", "{}", session))
            assertSame(synced, repo.pluginInstalledListSync.value)
            assertSame(synced.snapshot, repo.installedPluginSnapshot(session))
            assertFalse(repo.pluginInstalledListSync.value!!.isPending)
        }
    }

    /** 变更前在途的同会话列表响应不能覆盖写入后的状态，下一次权威强刷才能提交。 */
    @Test fun installedPluginListRejectsResponseThatArrivesAfterSuccessfulWrite() = runBlocking {
        ApiFixture().use { api ->
            val state = java.util.concurrent.atomic.AtomicBoolean(false)
            val listEntered = CountDownLatch(1)
            val releaseList = CountDownLatch(1)
            val delayNextList = java.util.concurrent.atomic.AtomicBoolean(false)
            api.route = { exchange ->
                val path = exchange.requestURI.path
                when {
                    path.endsWith("/plugin/") -> {
                        val capturedState = state.get()
                        if (delayNextList.compareAndSet(true, false)) {
                            listEntered.countDown()
                            check(releaseList.await(8, TimeUnit.SECONDS))
                        }
                        exchange.reply(200, """[{"id":"StatePlugin","plugin_name":"State","installed":true,"state":$capturedState}]""")
                    }
                    path.endsWith("/plugin/remotes") -> exchange.reply(200, "[]")
                    path.endsWith("/plugin/statistic") || path.endsWith("/plugin/rating") -> exchange.reply(200, "{}")
                    path.endsWith("/plugin/StatePlugin") && exchange.requestMethod == "PUT" -> {
                        state.set(true)
                        exchange.reply(200, """{"success":true}""")
                    }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            assertFalse(repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = true)!!.single().state)
            val oldRead = async(kotlinx.coroutines.Dispatchers.IO) {
                delayNextList.set(true)
                repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = true)
            }
            try {
                assertTrue(listEntered.await(5, TimeUnit.SECONDS))
                assertTrue(repo.savePluginFormModel("StatePlugin", "{}", session))
            } finally { releaseList.countDown() }
            assertNull(oldRead.await())
            assertFalse(repo.cachedInstalledPlugins!!.single().state)
            assertTrue(repo.pluginInstalledListSync.value!!.isPending)
            assertTrue(repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = true)!!.single().state)
            assertFalse(repo.pluginInstalledListSync.value!!.isPending)
        }
    }

    /** 重置、卸载严格确认成功后才推进水位，成功空数组是权威快照而非失败。 */
    @Test fun installedListResetAndUninstallRetainSnapshotUntilEmptyAuthoritativeSuccess() = runBlocking {
        ApiFixture().use { api ->
            var status = 200
            var receipt = """{"success":true}"""
            var empty = false
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                val path = exchange.requestURI.path
                requests += "${exchange.requestMethod} $path"
                when {
                    path.endsWith("/plugin/") -> exchange.reply(200, if (empty) "[]" else
                        """[{"id":"StatePlugin","installed":true,"state":true}]""")
                    path.endsWith("/plugin/remotes") -> exchange.reply(200, "[]")
                    path.endsWith("/plugin/statistic") || path.endsWith("/plugin/rating") -> exchange.reply(200, "{}")
                    else -> exchange.reply(status, receipt)
                }
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            val initial = repo.fetchPluginsOrNull(installedOnly = true)!!
            for (reset in listOf(true, false)) {
                for ((code, body, expected) in listOf(
                    Triple(200, """{"success":false}""", false),
                    Triple(500, """{"success":true}""", false),
                    Triple(200, "{}", false),
                    Triple(200, """{"success":true}""", true),
                )) {
                    status = code; receipt = body
                    val before = repo.pluginInstalledListSync.value!!
                    val ok = if (reset) repo.resetPlugin("StatePlugin").first else repo.uninstallPlugin("StatePlugin").first
                    assertEquals(expected, ok)
                    assertEquals(before.revision + if (expected) 1L else 0L, repo.pluginInstalledListSync.value!!.revision)
                    assertSame(initial, repo.cachedInstalledPlugins)
                    assertSame(initial, repo.installedPluginSnapshot(session))
                }
            }
            assertTrue(requests.any { it.endsWith("/plugin/reset/StatePlugin") && it.startsWith("GET ") })
            assertTrue(requests.any { it.endsWith("/plugin/StatePlugin") && it.startsWith("DELETE ") })
            empty = true
            assertTrue(repo.fetchPluginsOrNull(installedOnly = true)!!.isEmpty())
            assertTrue(repo.installedPluginSnapshot(session)!!.isEmpty())
            assertFalse(repo.pluginInstalledListSync.value!!.isPending)
            val listCalls = requests.count { it.endsWith("/plugin/") }
            assertTrue(repo.fetchPluginsOrNull(installedOnly = true)!!.isEmpty())
            assertEquals(listCalls, requests.count { it.endsWith("/plugin/") })
        }
    }

    /** 同一变更水位下新读取先完成；更早请求迟到不能覆盖新状态或清除新快照。 */
    @Test fun installedListNewerReadWinsAndOldGenerationNeverRebinds() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val delayNext = java.util.concurrent.atomic.AtomicBoolean(false)
            val enabled = java.util.concurrent.atomic.AtomicBoolean(false)
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/plugin/") -> {
                        val captured = enabled.get()
                        if (delayNext.compareAndSet(true, false)) {
                            entered.countDown(); check(release.await(10, TimeUnit.SECONDS))
                        }
                        exchange.reply(200, """[{"id":"StatePlugin","installed":true,"state":$captured}]""")
                    }
                    exchange.requestURI.path.endsWith("/plugin/remotes") -> exchange.reply(200, "[]")
                    else -> exchange.reply(200, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = true)
            delayNext.set(true)
            val old = async(kotlinx.coroutines.Dispatchers.IO) { repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = true) }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                enabled.set(true)
                assertTrue(repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = true)!!.single().state)
            } finally { release.countDown() }
            val accepted = repo.installedPluginSnapshot(session)
            assertNull(old.await())
            assertSame(accepted, repo.installedPluginSnapshot(session))
            repo.logout(); api.login(repo, "b")
            assertNull(repo.installedPluginSnapshot(session))
            assertNull(repo.pluginInstalledListSync.value)
        }
    }

    /** 加载时的表单会话不能在切服、换账号或同实例重新登录后重新绑定。 */
    @Test fun pluginFormStaleSessionCannotWriteAfterSessionChange() = runBlocking {
        for ((instance, account) in listOf("a" to 7, "a" to 8, "b" to 7)) {
            ApiFixture().use { api ->
                val requests = CopyOnWriteArrayList<String>()
                api.route = { exchange -> requests += exchange.requestURI.path; exchange.reply(200, """{"success":true}""") }
                val repo = repository(); api.login(repo, "a")
                val formSession = repo.capturePluginFormSession()!!
                repo.logout(); api.login(repo, instance, account)
                assertFalse(repo.savePluginFormModel("SyntheticPlugin", "{}", formSession))
                assertNull(repo.fetchPluginFormJson("SyntheticPlugin", formSession))
                assertTrue(requests.isEmpty())
            }
        }
    }

    /** 旧实例已收到的写入不可撤回，但切服后的迟到成功不能把新页面草稿标成已保存。 */
    @Test fun pluginFormLateSuccessIsNotAcceptedAfterSwitch() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += exchange.requestURI.path
                entered.countDown()
                check(release.await(10, TimeUnit.SECONDS))
                exchange.reply(200, """{"success":true}""")
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            val pending = async(kotlinx.coroutines.Dispatchers.Default) { repo.savePluginFormModel("SyntheticPlugin", "{}", session) }
            try {
                assertTrue(entered.await(10, TimeUnit.SECONDS))
                repo.logout(); api.login(repo, "b")
            } finally { release.countDown() }
            assertFalse(pending.await())
            assertNull(repo.pluginInstalledListSync.value)
            assertNull(repo.installedPluginSnapshot(session))
            assertEquals(listOf("/a/api/v1/plugin/SyntheticPlugin"), requests.toList())
        }
    }

    /** 同一会话的用户资料水合不应废弃已加载表单，保存仍使用原实例且可以被确认。 */
    @Test fun pluginFormSessionSurvivesIdentityHydration() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange -> exchange.reply(200, """{"success":true}""") }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            api.currentUser = { it.reply(200, """{"id":7,"name":"member-7","email":"synthetic@example.invalid","is_superuser":true,"permissions":{}}""") }
            repo.hydrateAuthenticatedSession()
            assertTrue(repo.isPluginFormSessionCurrent(session))
            assertTrue(repo.savePluginFormModel("SyntheticPlugin", "{}", session))
        }
    }

    /** 成功保存/动作后重取两个真实端点，一次性开关可以返回与初始完全相同的文档。 */
    @Test fun pluginMutationReloadsAuthoritativePageAndFormWithoutRepeatingWrites() = runBlocking {
        ApiFixture().use { api ->
            val requests = CopyOnWriteArrayList<String>()
            var version = 0
            val form = """{"conf":[{"component":"VSwitch","props":{"model":"run_once"}}],"model":{"run_once":false}}"""
            api.route = { exchange ->
                val path = exchange.requestURI.path
                requests += "${exchange.requestMethod} $path"
                when {
                    path.endsWith("/plugin/form/SyntheticPlugin") -> exchange.reply(200, form)
                    path.endsWith("/plugin/page/SyntheticPlugin") -> exchange.reply(200, """{"page":[{"component":"VAlert","text":"version-$version"}]}""")
                    path.endsWith("/plugin/SyntheticPlugin/run") -> { version += 1; exchange.reply(200, """{"success":true,"message":"已执行","data":{}}""") }
                    path.endsWith("/plugin/SyntheticPlugin") -> {
                        assertEquals("PUT", exchange.requestMethod)
                        assertEquals("""{"run_once":true}""", exchange.requestBody.bufferedReader().readText())
                        version += 1
                        exchange.reply(200, """{"success":true}""")
                    }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            val initial = repo.fetchPluginFormJson("SyntheticPlugin", session)
            assertTrue(repo.fetchPluginPageJson("SyntheticPlugin", session)!!.contains("version-0"))
            assertTrue(repo.savePluginFormModel("SyntheticPlugin", """{"run_once":true}""", session))
            assertEquals(initial, repo.fetchPluginFormJson("SyntheticPlugin", session))
            assertTrue(repo.fetchPluginPageJson("SyntheticPlugin", session)!!.contains("version-1"))
            assertTrue(repo.triggerPluginAction("plugin/SyntheticPlugin/run", "POST", "{}", session).first)
            assertEquals(initial, repo.fetchPluginFormJson("SyntheticPlugin", session))
            assertTrue(repo.fetchPluginPageJson("SyntheticPlugin", session)!!.contains("version-2"))
            assertEquals(1, requests.count { it == "PUT /a/api/v1/plugin/SyntheticPlugin" })
            assertEquals(1, requests.count { it == "POST /a/api/v1/plugin/SyntheticPlugin/run" })
            assertEquals(3, requests.count { it == "GET /a/api/v1/plugin/form/SyntheticPlugin" })
            assertEquals(3, requests.count { it == "GET /a/api/v1/plugin/page/SyntheticPlugin" })
        }
    }

    /** 动作只有 HTTP/业务双成功才触发刷新；根错误含 data 时也不能被解包掩盖。 */
    @Test fun pluginActionChecksBusinessReceiptWithoutRetryingTheOperation() = runBlocking {
        ApiFixture().use { api ->
            val requests = CopyOnWriteArrayList<String>()
            var status = 200
            var body = "{}"
            api.route = { exchange ->
                requests += "${exchange.requestMethod} ${exchange.requestURI.path}"
                assertEquals("""{"value":1}""", exchange.requestBody.bufferedReader().readText())
                exchange.reply(status, body)
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            for ((code, receipt, expected) in listOf(
                Triple(200, """{"success":true,"message":"完成","data":{}}""", true),
                Triple(200, """{"success":false,"message":"拒绝","data":{"success":true}}""", false),
                Triple(200, """{"success":"true"}""", false),
                Triple(500, """{"success":true}""", false),
                Triple(200, """{"custom":"ok"}""", true),
            )) {
                status = code; body = receipt
                val before = requests.size
                val beforeRevision = repo.pluginInstalledListSync.value?.revision ?: 0L
                assertEquals(expected, repo.triggerPluginAction("plugin/SyntheticPlugin/run", "POST", """{"value":1}""", session).first)
                assertEquals(beforeRevision + if (expected) 1L else 0L, repo.pluginInstalledListSync.value?.revision ?: 0L)
                assertEquals(before + 1, requests.size)
                assertEquals("POST /a/api/v1/plugin/SyntheticPlugin/run", requests.last())
            }
        }
    }

    /** 同实例重登/换账号/切服后的旧页面操作均不能重新绑定新凭据发送。 */
    @Test fun pluginActionRejectsStaleGenerationBeforeSending() = runBlocking {
        for ((instance, account) in listOf("a" to 7, "a" to 8, "b" to 7)) {
            ApiFixture().use { api ->
                val requests = CopyOnWriteArrayList<String>()
                api.route = { exchange -> requests += exchange.requestURI.path; exchange.reply(200, """{"success":true}""") }
                val repo = repository(); api.login(repo, "a")
                val old = repo.capturePluginFormSession()!!
                repo.logout(); api.login(repo, instance, account)
                assertFalse(repo.triggerPluginAction("plugin/SyntheticPlugin/run", "POST", "{}", old).first)
                assertTrue(requests.isEmpty())
            }
        }
    }

    /** 已送达旧实例的动作不能撤回，但其迟到成功不可刷新新页面。 */
    @Test fun pluginActionRejectsLateSuccessAfterSwitch() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += exchange.requestURI.path
                entered.countDown()
                check(release.await(10, TimeUnit.SECONDS))
                exchange.reply(200, """{"success":true}""")
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            val pending = async(kotlinx.coroutines.Dispatchers.Default) { repo.triggerPluginAction("plugin/SyntheticPlugin/run", "POST", "{}", session) }
            try {
                assertTrue(entered.await(10, TimeUnit.SECONDS))
                repo.logout(); api.login(repo, "b")
            } finally { release.countDown() }
            assertFalse(pending.await().first)
            assertNull(repo.pluginInstalledListSync.value)
            assertNull(repo.installedPluginSnapshot(session))
            assertEquals(listOf("/a/api/v1/plugin/SyntheticPlugin/run"), requests.toList())
        }
    }

    /** 动作取消必须向上传播，不作失败提示或成功刷新，也不得自动重发。 */
    @Test fun pluginActionPropagatesCancellationWithoutRetry() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += exchange.requestURI.path
                entered.countDown()
                check(release.await(10, TimeUnit.SECONDS))
                exchange.reply(200, """{"success":true}""")
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            val pending = async(kotlinx.coroutines.Dispatchers.Default) { repo.triggerPluginAction("plugin/SyntheticPlugin/run", "POST", "{}", session) }
            try {
                assertTrue(entered.await(10, TimeUnit.SECONDS))
                pending.cancel()
            } finally { release.countDown() }
            var cancelled = false
            try { pending.await() } catch (_: kotlinx.coroutines.CancellationException) { cancelled = true }
            assertTrue(cancelled)
            assertEquals(listOf("/a/api/v1/plugin/SyntheticPlugin/run"), requests.toList())
        }
    }

    /** 重新读取拒绝失败文档；动作与 GET 仍容许同一认证代次的用户资料水合。 */
    @Test fun pluginRefreshRejectsInvalidDocumentAndKeepsHydratedSession() = runBlocking {
        ApiFixture().use { api ->
            var body = "{}"
            api.route = { exchange -> exchange.reply(200, body) }
            val repo = repository(); api.login(repo, "a")
            val session = repo.capturePluginFormSession()!!
            api.currentUser = { it.reply(200, """{"id":7,"name":"hydrated","is_superuser":true,"permissions":{}}""") }
            repo.hydrateAuthenticatedSession()
            assertTrue(repo.isPluginFormSessionCurrent(session))
            for (invalid in listOf("<html>gateway</html>", "{broken}", "null", """{"success":false,"data":{"conf":[]}}""", """{"success":true,"data":null}""")) {
                body = invalid
                assertNull(repo.fetchPluginFormJson("SyntheticPlugin", session))
                assertNull(repo.fetchPluginPageJson("SyntheticPlugin", session))
            }
            body = """{"success":true,"data":{"conf":[],"model":{}}}"""
            assertEquals(body, repo.fetchPluginFormJson("SyntheticPlugin", session))
            body = """{"success":true,"data":[]}"""
            assertEquals(body, repo.fetchPluginPageJson("SyntheticPlugin", session))
            body = """{"success":true}"""
            assertTrue(repo.triggerPluginAction("plugin/SyntheticPlugin/run", "GET", expectedSession = session).first)
        }
    }

    /** 构造只绑定当前回环实例的公开选项；系统私钥和真实账号均不参与。 */
    private fun nativePasskeyOptions(instance: String): String {
        val encoder = java.util.Base64.getUrlEncoder().withoutPadding()
        val challenge = "MPN1\u0000".toByteArray() + java.security.MessageDigest.getInstance("SHA-256")
            .digest(instance.trimEnd('/').toByteArray()) + ByteArray(32) { 7 }
        return """{"success":true,"data":{"transaction_token":"${encoder.encodeToString(ByteArray(32) { 9 })}","options":{"rpId":"movie-pilot.org","userVerification":"required","challenge":"${encoder.encodeToString(challenge)}","allowCredentials":[{"type":"public-key","id":"bG9jYWw"}]}}}"""
    }

    /** 旧管理弹窗在同实例重登、换账号或切换实例后均不得发送任何凭据请求。 */
    @Test fun nativePasskeyManagementCannotRebindToAnotherSession() = runBlocking {
        for ((nextInstance, nextAccount) in listOf("a" to 7, "a" to 8, "b" to 7)) {
            ApiFixture().use { api ->
                val passkeyRequests = CopyOnWriteArrayList<String>()
                api.route = { exchange ->
                    if (exchange.requestURI.path.contains("/mfa/passkey/")) passkeyRequests += exchange.requestURI.path
                    exchange.reply(404, "{}")
                }
                val repo = repository(); api.login(repo, "a")
                val management = NativePasskeyManagement(repo)
                assertTrue(management.isCurrent)
                repo.logout(); api.login(repo, nextInstance, nextAccount)
                var systemCalls = 0
                assertFalse(management.isCurrent)
                assertFalse(management.available())
                assertTrue(runCatching { management.list() }.isFailure)
                assertTrue(runCatching { management.confirmInstance() }.isFailure)
                assertTrue(runCatching { management.delete(1, "synthetic-only") }.isFailure)
                assertTrue(runCatching {
                    management.register("synthetic") { systemCalls += 1; "{}" }
                }.isFailure)
                assertEquals(0, systemCalls)
                assertTrue(passkeyRequests.isEmpty())
            }
        }
    }

    /** 管理员启用当前入口只提交打开管理器时的已认证实例地址。 */
    @Test fun nativePasskeyInstanceConfirmationUsesAuthenticatedInstance() = runBlocking {
        ApiFixture().use { api ->
            val bodies = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/native/instance")) {
                    assertEquals("POST", exchange.requestMethod)
                    bodies += exchange.requestBody.bufferedReader().readText()
                    exchange.reply(200, """{"success":true,"data":{"available":true}}""")
                } else exchange.reply(404, "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val management = NativePasskeyManagement(repo)
            assertTrue(management.canConfigureInstance)
            management.confirmInstance()
            val body = kotlinx.serialization.json.Json.parseToJsonElement(bodies.single()).jsonObject
            assertEquals("android", body["platform"]?.jsonPrimitive?.content)
            assertEquals("${api.base}/a", body["instance_url"]?.jsonPrimitive?.content)
        }
    }

    /** 原生通行密钥探测携带当前实例地址，并准确映射缺域名、地址不匹配与旧后端 404 原因。 */
    @Test fun nativePasskeyAvailabilityMapsDiagnosticReasons() = runBlocking {
        ApiFixture().use { api ->
            var statusCode = 200
            var payload = """{"success":true,"data":{"available":false,"enabled":false,"reason":"instance_url_not_configured"}}"""
            var capturedQuery: String? = null
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/native/status")) {
                    capturedQuery = exchange.requestURI.query
                    exchange.reply(statusCode, payload)
                } else {
                    exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val management = NativePasskeyManagement(repo)

            val missing = management.availability()
            assertEquals(NativePasskeyAvailability(false, NativePasskeyUnavailableReason.INSTANCE_URL_NOT_CONFIGURED), missing)
            assertTrue(capturedQuery.orEmpty().contains("platform=android"))
            assertTrue(capturedQuery.orEmpty().contains("instance_url="))

            payload = """{"success":true,"data":{"available":false,"enabled":false,"reason":"instance_url_mismatch"}}"""
            assertEquals(NativePasskeyAvailability(false, NativePasskeyUnavailableReason.INSTANCE_URL_MISMATCH), management.availability())

            statusCode = 404
            payload = "{}"
            assertEquals(NativePasskeyAvailability(false, NativePasskeyUnavailableReason.BACKEND_OUTDATED), management.availability())
        }
    }

    /** 原生登录直接提交当前实例，current 验证成功后才激活会话。 */
    @Test fun nativePasskeyLoginActivatesOnlyVerifiedIdentity() = runBlocking {
        ApiFixture().use { api ->
            val paths = CopyOnWriteArrayList<String>()
            api.currentUser = { it.reply(200, """{"id":7,"name":"member-7","is_active":true,"is_superuser":false,"permissions":{}}""") }
            api.route = { exchange ->
                paths += exchange.requestURI.path
                when {
                    exchange.requestURI.path.endsWith("/native/authenticate/start") -> {
                        val body = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                        assertTrue(body.contains("${api.base}/a"))
                        exchange.reply(200, nativePasskeyOptions("${api.base}/a"))
                    }
                    exchange.requestURI.path.endsWith("/native/authenticate/finish") -> exchange.reply(200,
                        """{"access_token":"synthetic-native","user_id":7,"user_name":"member-7","super_user":true,"permissions":{}}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a"); repo.logout()
            var systemCalls = 0
            val result = repo.loginWithNativePasskey("${api.base}/a") { options ->
                systemCalls += 1
                assertTrue(options.contains("movie-pilot.org"))
                """{"type":"public-key","id":"local"}"""
            }
            assertTrue(result is LoginOutcome.Success)
            assertEquals(1, systemCalls)
            val auth = repo.session.value as SessionState.Authenticated
            assertEquals("synthetic-native", auth.token)
            assertFalse(auth.identity.isSuperuser)
            assertEquals(1, paths.count { it.endsWith("/native/authenticate/finish") })
            assertTrue(paths.none { it.contains("/passkey/authenticate/") })
        }
    }

    /** 缺少活跃用户确认时保持未登录，也不重发一次性完成请求。 */
    @Test fun nativePasskeyCannotActivateMissingCurrentIdentity() = runBlocking {
        ApiFixture().use { api ->
            var finished = 0
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/native/authenticate/start")) {
                    exchange.reply(200, nativePasskeyOptions("${api.base}/a"))
                } else if (exchange.requestURI.path.endsWith("/native/authenticate/finish")) {
                    finished += 1
                    exchange.reply(200, """{"access_token":"synthetic-native","user_id":7,"user_name":"member-7"}""")
                } else exchange.reply(404, "{}")
            }
            val repo = repository(); api.login(repo, "a"); repo.logout()
            val result = repo.loginWithNativePasskey("${api.base}/a") { """{"type":"public-key","id":"local"}""" }
            assertTrue(result is LoginOutcome.Failure)
            assertTrue(repo.session.value is SessionState.NeedsLogin)
            assertEquals(1, finished)
        }
    }

    /** 系统面板挂起时切换实例，旧回调不能提交 finish 或覆盖新会话。 */
    @Test fun nativePasskeyLateSystemResultCannotCrossInstances() = runBlocking {
        ApiFixture().use { api ->
            var finished = 0
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/native/authenticate/start")) {
                    exchange.reply(200, nativePasskeyOptions("${api.base}/a"))
                } else {
                    if (exchange.requestURI.path.endsWith("/native/authenticate/finish")) finished += 1
                    exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a"); repo.logout()
            val result = repo.loginWithNativePasskey("${api.base}/a") {
                api.login(repo, "b")
                """{"type":"public-key","id":"local"}"""
            }
            assertTrue(result is LoginOutcome.Failure)
            assertEquals(0, finished)
            assertEquals("${api.base}/b", (repo.session.value as SessionState.Authenticated).serverUrl.trimEnd('/'))
        }
    }

    /** 跨源重定向不能携带任何实例凭据，包括自定义 Cloudflare 头和 Cookie。 */
    @Test fun redirectedImagesStripAllCredentials() {
        ApiFixture().use { target ->
            ApiFixture().use { origin ->
                val received = CopyOnWriteArrayList<Map<String, List<String>>>()
                target.route = { exchange -> received += exchange.requestHeaders.toMap(); exchange.reply(200, "image") }
                origin.route = { exchange ->
                    assertTrue(exchange.requestHeaders.keys.any { it.equals("cf-access-token", true) })
                    assertTrue(exchange.requestHeaders.keys.any { it.equals("Authorization", true) })
                    exchange.responseHeaders.add("Location", "${target.base}/foreign")
                    exchange.reply(302, "")
                }
                val transport = NativeHttpTransport(cfAccessTokenProvider = { "synthetic-cf" })
                val client = transport.buildImageClient({ origin.base }, { "synthetic-bearer" })
                client.newCall(okhttp3.Request.Builder().url("${origin.base}/image")
                    .header("Cookie", "resource_token=synthetic-resource; CF_Authorization=synthetic-cf")
                    .header("CF-Access-Client-Id", "synthetic-id")
                    .header("CF-Access-Client-Secret", "synthetic-secret")
                    .build()).execute().use { assertEquals(200, it.code) }
                assertEquals(1, received.size)
                for (header in listOf("Authorization", "Cookie", "cf-access-token", "CF-Access-Client-Id", "CF-Access-Client-Secret")) {
                    assertTrue("Foreign origin received $header", received.single().keys.none { it.equals(header, true) })
                }
            }
        }
    }

    /** A 的取消请求稍后返回 401，不得注销 B；当前 B 的真实 401 仍应使 B 失效。 */
    @Test fun lateUnauthorizedOnlyExpiresOwningSession() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/delayed")) {
                    entered.countDown()
                    check(release.await(5, TimeUnit.SECONDS))
                    exchange.reply(401, "{}")
                } else exchange.reply(401, "{}")
            }
            val repo = repository()
            api.login(repo, "a")
            val old = async(kotlinx.coroutines.Dispatchers.IO) { repo.authedRequest(listOf("delayed")) }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            old.cancel()
            api.login(repo, "b")
            release.countDown()
            old.join()
            assertEquals("${api.base}/b", (repo.session.value as SessionState.Authenticated).serverUrl.trimEnd('/'))
            assertTrue(repo.authedRequest(listOf("unauthorized")).isFailure)
            assertTrue(repo.session.value is SessionState.NeedsLogin)
        }
    }

    /** A 的资料刷新晚于 B 的登录返回时，不能重新装回 A 的身份。 */
    @Test fun lateHydrationCannotRestoreOldInstance() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            api.currentUser = { exchange ->
                if (exchange.requestURI.path.startsWith("/a/")) {
                    entered.countDown()
                    check(release.await(5, TimeUnit.SECONDS))
                }
                exchange.reply(200, """{"id":7,"name":"member-7","is_superuser":true,"permissions":{}}""")
            }
            val hydration = async(kotlinx.coroutines.Dispatchers.IO) { repo.hydrateAuthenticatedSession() }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            api.login(repo, "b")
            release.countDown()
            hydration.await()
            assertEquals("${api.base}/b", (repo.session.value as SessionState.Authenticated).serverUrl.trimEnd('/'))
        }
    }

    /** 同实例相同令牌的重新登录也属于新会话，不能仅比较 token 来处理旧失效事件。 */
    @Test fun reloginInvalidatesOldExpiryHandler() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val auth = repo.session.value as SessionState.Authenticated
            val old = repo.transport.authFailureHandlerProvider?.invoke("${api.base}/a/api/v1/user/current", auth.token)
            assertNotNull(old)
            api.login(repo, "a")
            old?.invoke()
            assertTrue(repo.session.value is SessionState.Authenticated)
        }
    }

    /** 心跳、暂停和终态只补发最新一条，必须在新清单替换旧会话之前提交。 */
    @Test fun localPlaybackFlushesLatestBeforeNewManifest() = runBlocking {
        ApiFixture().use { api ->
            val events = CopyOnWriteArrayList<String>()
            var online = false
            api.route = { ex ->
                when {
                    ex.requestURI.path.endsWith("/mediaserver/progress") -> {
                        events += ex.requestBody.reader().readText()
                        if (online) ex.reply(200, """{"success":true,"data":{"reported":true}}""")
                        else ex.reply(503, "{}")
                    }
                    ex.requestURI.path.endsWith("/mediaserver/stream-info") -> {
                        events += "manifest"
                        ex.reply(200, """{"success":true,"data":{"server":"MoviePilot Local","content_url":"/movie","play_session_id":"next","resume_position_ms":42000}}""")
                    }
                    else -> ex.reply(404, "{}")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            repo.playbackProgressReporter.flushLibrary(repo)?.join()
            val reporter = repo.playbackProgressReporter
            for ((index, state) in listOf("playing", "paused", "stopped").withIndex()) {
                val decision = PlaybackSyncDecisionDto(true, state, positionMs = 40000L + index * 1000L, seq = index + 1L)
                reporter.enqueueDecision(repo, "film", LOCAL_LIBRARY, "cut", decision, "previous", 120000L)?.join()
            }
            events.clear()
            online = true
            val manifest = repo.fetchVideoStreamInfo("film", LOCAL_LIBRARY)
            assertEquals(42000L, manifest?.resumePositionMs)
            assertEquals(2, events.size)
            val body = events.first()
            assertTrue(body.contains(""""play_session_id":"previous""""))
            assertTrue(body.contains(""""media_source_id":"cut""""))
            assertTrue(body.contains(""""state":"stopped""""))
            assertTrue(body.contains(""""seq":3"""))
            assertEquals("manifest", events.last())
            assertNull(reporter.enqueueDecision(repo, "film", LOCAL_LIBRARY, "cut",
                PlaybackSyncDecisionDto(true, "playing", seq = 4L), "previous", 120000L))
            reporter.flushLibrary(repo)?.join()
            assertEquals(2, events.size)
        }
    }

    /** 视频和音乐清单均从发起请求时计算期限，网络等待不能延长播放授权。 */
    @Test fun localPlaybackDeadlineIncludesManifestLatency() = runBlocking {
        ApiFixture().use { api ->
            val clock = AtomicLong(10_000L)
            val repo = testRepository(MemoryContext.create(), playbackElapsedMs = clock::get)
            repo.secretStore.keepLogin = false
            api.route = { ex ->
                if (ex.requestURI.path.endsWith("/mediaserver/stream-info") ||
                    ex.requestURI.path.endsWith("/mediaserver/stream-info/music")
                ) {
                    assertTrue("playback_control=1" in ex.requestURI.query.orEmpty().split("&"))
                    clock.addAndGet(1_500L)
                    ex.reply(200, """{"success":true,"data":{"server":"MoviePilot Local","item_id":"item",
                        "content_url":"/stream","play_session_id":"session","playback_lease":{"remaining_ms":5000}}}""")
                } else ex.reply(404, "{}")
            }
            api.login(repo, "a")
            assertEquals(15_000L, repo.fetchVideoStreamInfo("item", LOCAL_LIBRARY)?.playbackLease?.deadlineMs)
            assertEquals(16_500L, repo.fetchMusicStreamInfo("track")?.playbackLease?.deadlineMs)
        }
    }

    /** 旧会话回执不是临时错误，手工清零后已排队及延迟抵达的报告都不得重放。 */
    @Test fun localPlaybackRejectsStaleAndClearedProgress() = runBlocking {
        ApiFixture().use { api ->
            val reports = CopyOnWriteArrayList<String>()
            var offline = true
            api.route = { ex ->
                when {
                    ex.requestURI.path.endsWith("/mediaserver/progress") -> {
                        reports += ex.requestBody.reader().readText()
                        if (offline) ex.reply(503, "{}")
                        else ex.reply(200, """{"success":true,"data":{"reported":false}}""")
                    }
                    ex.requestURI.path.endsWith("/mediaserver/played") ->
                        ex.reply(200, """{"success":true,"data":false}""")
                    else -> ex.reply(404, "{}")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val reporter = repo.playbackProgressReporter
            reporter.flushLibrary(repo)?.join()
            val decision = PlaybackSyncDecisionDto(true, "paused", positionMs = 51000L, seq = 2)
            reporter.enqueueDecision(repo, "film", LOCAL_LIBRARY, "version", decision, "old-session", 120000)?.join()
            api.login(repo, "a", account = 8)
            offline = false
            reporter.flushLibrary(repo)?.join()
            assertEquals(1, reports.size)
            api.login(repo, "a")
            reporter.flushLibrary(repo)?.join()
            reporter.flushLibrary(repo)?.join()
            assertEquals(2, reports.size)
            offline = true
            reporter.enqueueDecision(repo, "other", LOCAL_LIBRARY, "version", decision, "session-2", 120000)?.join()
            assertTrue(repo.setMediaServerPlayed(LOCAL_LIBRARY, "other", false).isSuccess)
            assertNull(reporter.enqueueDecision(repo, "other", LOCAL_LIBRARY, "version", decision.copy(seq = 3), "session-2", 120000))
            reporter.flushLibrary(repo)?.join()
            assertEquals(3, reports.size)
        }
    }

    /** 新进程恢复同一成员后主动补发，跨实例不投递，成功回执移除持久化记录。 */
    @Test fun localPlaybackRestartsAndFlushesOnlyTheOriginalMember() = runBlocking {
        ApiFixture().use { api ->
            val context = MemoryContext.create()
            val entered = java.util.concurrent.CountDownLatch(1)
            val reports = CopyOnWriteArrayList<String>()
            var offline = true
            api.route = { ex ->
                if (ex.requestURI.path.endsWith("/mediaserver/progress")) {
                    reports += ex.requestURI.path
                    if (offline) ex.reply(503, "{}") else {
                        entered.countDown()
                        ex.reply(200, """{"success":true,"data":{"reported":true}}""")
                    }
                } else ex.reply(404, "{}")
            }
            val first = testRepository(context, JvmSecretCipher())
            api.login(first, "a")
            first.playbackProgressReporter.flushLibrary(first)?.join()
            val progress = PlaybackSyncDecisionDto(true, "playing", positionMs = 24000L, seq = 1)
            first.playbackProgressReporter.enqueueDecision(first, "episode", LOCAL_LIBRARY, "v", progress, "s", 100000L)?.join()
            val restarted = testRepository(context, JvmSecretCipher())
            api.login(restarted, "b")
            restarted.playbackProgressReporter.flushLibrary(restarted)?.join()
            offline = false
            assertTrue(reports.none { it.startsWith("/b/") })
            api.login(restarted, "a")
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            restarted.playbackProgressReporter.flushLibrary(restarted)?.join()
            val count = reports.size
            restarted.playbackProgressReporter.flushLibrary(restarted)?.join()
            assertEquals(count, reports.size)
            assertTrue(reports.all { it.startsWith("/a/") })
        }
    }

    /** A 的离线终态不能发送给 B，回到原账号后可正常补报且不会丢失。 */
    @Test fun playbackQueueStaysWithInstanceAndUser() = runBlocking {
        ApiFixture().use { api ->
            val progressPaths = CopyOnWriteArrayList<String>()
            var online = false
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/mediaserver/progress")) {
                    progressPaths += exchange.requestURI.path
                    exchange.reply(if (online) 200 else 503, "{\"success\":$online}")
                } else exchange.reply(404, "{}")
            }
            val repo = repository()
            api.login(repo, "a")
            val tracker = PlaybackSyncSessionTracker("synthetic-session")
            tracker.step("start", 0, 100_000, false, nowMs = 1_000)
            val stop = tracker.step("stop", 30_000, 100_000, true, nowMs = 2_000)
            repo.playbackProgressReporter.enqueueDecision(repo, "old-item", "Emby", null, stop, "synthetic-session", 100_000)?.join()
            assertEquals(1, progressPaths.size)
            api.login(repo, "b")
            online = true
            repo.playbackProgressReporter.flushPendingStops(repo)?.join()
            assertEquals(1, progressPaths.size)
            api.login(repo, "a", account = 8)
            repo.playbackProgressReporter.flushPendingStops(repo)?.join()
            assertEquals(1, progressPaths.size)
            api.login(repo, "a")
            repo.playbackProgressReporter.flushPendingStops(repo)?.join()
            assertEquals(listOf("/a/api/v1/mediaserver/progress", "/a/api/v1/mediaserver/progress"), progressPaths.toList())
        }
    }

    /** 分页日历必须传日期窗口，解析嵌套订阅、分集与无分集电影，不截断为 16 条订阅。 */
    @Test fun calendarUsesWindowAndAllPages() = runBlocking {
        ApiFixture().use { api ->
            val pages = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                val path = exchange.requestURI.path
                if (path.endsWith("/subscribe/")) exchange.reply(200, "[]")
                else if (path.endsWith("/subscribe/calendar")) {
                    val query = exchange.requestURI.rawQuery
                    pages += query
                    assertTrue(query.contains("start=2026-11-01") && query.contains("end=2026-11-08"))
                    val second = query.contains("page=2")
                    val episodes = if (second) "[]" else "[{\"episode_number\":17,\"name\":\"Episode\"}]"
                    exchange.reply(200, """{"success":true,"data":{"items":[{"date":"2026-11-02","subscribe":{"id":17,"name":"Synthetic","type":"${if (second) "电影" else "电视剧"}"},"episodes":$episodes}],"total":2}}""")
                } else exchange.reply(404, "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val events = repo.fetchSubscribeCalendar(LocalDate.parse("2026-11-01"), LocalDate.parse("2026-11-08"))
            assertEquals(2, pages.size)
            assertEquals(2, events.size)
            assertEquals(17, events.first().episode)
            assertEquals("电影", events.last().type)
        }
    }

    /** 渠道授权使用真实成员 envelope、关联码路径和 PUT 停用，角色能力不会被重置。 */
    @Test fun authorizationsPreserveRoleAndScopes() = runBlocking {
        ApiFixture().use { api ->
            val updates = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when (exchange.requestURI.path.substringAfter("/api/v1/")) {
                    "authorization/" -> exchange.reply(200, """{"success":true,"data":{"members":[{"id":"member-1","sender_id":"external-1","display_name":"Synthetic","linked_username":"member","channel":"telegram","status":"pending","role":"admin","scopes":["schedule"]}],"channels":[]}}""")
                    "authorization/binding" -> exchange.reply(200, """{"success":true,"data":{"code":"synthetic-code","expires_at":${System.currentTimeMillis() / 1000 + 120}}}""")
                    "authorization/member-1" -> {
                        assertEquals("PUT", exchange.requestMethod)
                        updates += exchange.requestBody.bufferedReader().readText()
                        exchange.reply(200, "{\"success\":true}")
                    }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val member = repo.fetchChannelAuthorizations().single()
            assertEquals("external-1", member.channelUserId)
            assertEquals("pending", member.status)
            assertEquals("synthetic-code", repo.generateChannelBindingCode().getOrThrow().code)
            assertTrue(repo.approveChannelAuthorization(member.id).first)
            assertTrue(repo.deleteChannelAuthorization(member.id).first)
            assertEquals(2, updates.size)
            assertTrue(updates.all { it.contains("\"role\":\"admin\"") && it.contains("\"scopes\":[\"schedule\"]") })
            assertTrue(updates.last().contains("\"status\":\"disabled\""))
        }
    }

    /** 模块诊断保留目录元数据，读取失败时不能伪装成空列表。 */
    @Test fun modulesUseSystemNamespace() = runBlocking {
        ApiFixture().use { api ->
            var failed = false
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/system/modulelist")) {
                    exchange.reply(if (failed) 500 else 200, """{"success":true,"data":{"modules":[{"id":"synthetic","name":"Synthetic","name_i18n":"合成模块"}]}}""")
                } else if (exchange.requestURI.path.endsWith("/system/module-catalog")) {
                    exchange.reply(200, """{"success":true,"data":{"modules":[{"id":"synthetic","type":"media","subtype":"synthetic"}]}}""")
                } else if (exchange.requestURI.path.endsWith("/system/moduletest/synthetic")) {
                    exchange.reply(200, """{"success":true,"message":"合成检查通过"}""")
                } else exchange.reply(404, "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val module = repo.fetchSystemModules().single()
            assertEquals("synthetic", module.id)
            assertEquals("合成模块", module.name)
            assertEquals("media", module.moduleType)
            assertEquals("synthetic", module.subType)
            assertTrue(repo.testSystemModule(module.id).first)
            failed = true
            assertTrue(runCatching { repo.fetchSystemModules() }.isFailure)
        }
    }

    /** 插件快照使用有限文本接口，保留最新行、分身文件名和原有行数上下界。 */
    @Test fun pluginLogsReadFiniteSnapshotsAndKeepNewestLines() = runBlocking {
        ApiFixture().use { api ->
            val paths = CopyOnWriteArrayList<String>()
            var status = 200
            var body = "\r\n" + (600 downTo 1).joinToString("\r\n \r\n") { "INFO 合成插件日志 $it" }
            api.route = { exchange ->
                assertEquals("/a/api/v1/system/logging", exchange.requestURI.path)
                val query = okhttp3.HttpUrl.Builder().scheme("http").host("127.0.0.1")
                    .encodedQuery(exchange.requestURI.rawQuery).build()
                assertEquals("-1", query.queryParameter("length"))
                assertEquals("plugins/autosignin_copy.log", query.queryParameter("logfile"))
                assertEquals(listOf("MoviePilot=synthetic-resource"), exchange.requestHeaders["Cookie"])
                paths += exchange.requestURI.toString()
                exchange.responseHeaders.add("Content-Type", "text/plain; charset=utf-8")
                exchange.reply(status, body)
            }
            api.currentUser = { exchange ->
                exchange.responseHeaders.add("Set-Cookie", "MoviePilot=synthetic-resource; Path=/a/; HttpOnly")
                exchange.reply(200, """{"id":7,"name":"member-7","is_superuser":true,"permissions":{}}""")
            }
            val repo = repository(); api.login(repo, "a")
            val lines = repo.fetchPluginLogs(" AutoSignIn_copy ")
            assertEquals(200, lines.size)
            assertEquals("INFO 合成插件日志 600", lines.first())
            assertEquals("INFO 合成插件日志 401", lines.last())
            assertEquals(20, repo.fetchPluginLogs("AutoSignIn_copy", 1).size)
            assertEquals(500, repo.fetchPluginLogs("AutoSignIn_copy", 1_000).size)
            assertTrue(repo.fetchPluginLogs("../other").isEmpty())
            assertEquals(3, paths.size)

            body = "\r\n \r\n"
            assertTrue(repo.fetchPluginLogs("AutoSignIn_copy").isEmpty())
            status = 404
            body = "{\"detail\":\"Not Found\"}"
            assertTrue(repo.fetchPluginLogs("AutoSignIn_copy").isEmpty())
            status = 200
            body = "INFO 显式刷新后恢复"
            assertEquals(listOf(body), repo.fetchPluginLogs("AutoSignIn_copy"))
        }
    }

    /** 系统日志也必须用快照；后端已倒序，不能截取末尾而展示最旧记录。 */
    @Test fun systemLogsReadFiniteSnapshotsAndKeepNewestLines() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange ->
                assertEquals("/a/api/v1/system/logging", exchange.requestURI.path)
                assertEquals("length=-1", exchange.requestURI.rawQuery)
                exchange.responseHeaders.add("Content-Type", "text/plain; charset=utf-8")
                exchange.reply(200, "\n" + (100 downTo 1).joinToString("\n\n") { "INFO 合成系统日志 $it" })
            }
            val repo = repository(); api.login(repo, "a")
            val lines = repo.fetchSystemLogs(17)
            assertEquals(17, lines.size)
            assertEquals("INFO 合成系统日志 100", lines.first())
            assertEquals("INFO 合成系统日志 84", lines.last())
        }
    }

    /** 全局图片缓存开启时对齐 Web 走 `/system/cache/image`；关闭时分流豆瓣/Bangumi 并在外部直连失败时回退后端代理。 */
    @Test fun globalImageCacheAndProxyRoutingAlignWithWeb() = runBlocking {
        ApiFixture().use { api ->
            var cacheEnabled = true
            api.systemGlobal = { exchange ->
                assertTrue(exchange.requestHeaders.keys.none { it.equals("Authorization", true) })
                assertEquals("token=moviepilot", exchange.requestURI.rawQuery)
                exchange.reply(
                    200,
                    """{"success":true,"data":{"GLOBAL_IMAGE_CACHE":$cacheEnabled,"TMDB_IMAGE_DOMAIN":"tmdb-mirror.example.test","BANGUMI_PROXY_ENABLE":true,"BANGUMI_IMAGE_DOMAIN":""}}""",
                )
            }
            val repo = repository()
            api.login(repo, "a")
            repo.refreshGlobalImageSettings("${api.base}/a")

            val cachedTmdb = repo.resolveImageUrl("/abc.jpg")
            assertEquals(
                "${api.base}/a/api/v1/system/cache/image?url=https%3A%2F%2Ftmdb-mirror.example.test%2Ft%2Fp%2Fw500%2Fabc.jpg",
                cachedTmdb,
            )

            cacheEnabled = false
            repo.refreshGlobalImageSettings("${api.base}/a")
            assertEquals("https://tmdb-mirror.example.test/t/p/w500/abc.jpg", repo.resolveImageUrl("/abc.jpg"))
            assertTrue(repo.resolveImageUrl("https://img9.doubanio.com/view/photo/s/p1.jpg")!!.contains("/api/v1/system/img/0?"))
            assertTrue(repo.resolveImageUrl("https://lain.bgm.tv/pic/cover/l/01.jpg")!!.contains("/api/v1/system/img/1?"))
            assertTrue(repo.resolveImageUrl("https://site.example.test/cover.jpg", useCookies = true)!!.contains("use_cookies=true"))
        }
    }

    /** 分库封面走当前实例带子路径的资源接口，未配置时沿用作品海报。 */
    @Test fun localLibraryCoverPriority() = runBlocking {
        ApiFixture().use { api ->
            val cover = "/api/v1/mediaserver/chapter-image?server=MoviePilot+Local&itemid=a&index=-4"
            val poster = "/api/v1/mediaserver/chapter-image?server=MoviePilot+Local&itemid=b&index=-1"
            api.route = { exchange ->
                exchange.reply(200, """[{"id":"a","server_type":"local","image":"$cover","image_list":["$poster"]},
                    {"id":"b","server_type":"local","image":null,"image_list":["$poster"]}]""")
            }
            val repo = repository()
            api.login(repo, "a")
            val (custom, automatic) = repo.fetchMediaServerLibraries(LOCAL_LIBRARY)
            assertEquals("${api.base}/a$cover", custom.imageUrl)
            assertTrue(custom.hasLocalCover)
            assertEquals("${api.base}/a$poster", automatic.imageUrl)
            assertFalse(automatic.hasLocalCover)
        }
    }

    /** 媒体库、最近入库和继续观看均保留 Cookie 代理标记，缓存开关不改变鉴权需求。 */
    @Test fun mediaServerArtworkPreservesCookieProxyRequirement() = runBlocking {
        ApiFixture().use { api ->
            var cacheEnabled = false
            api.systemGlobal = { exchange ->
                exchange.reply(200, """{"data":{"GLOBAL_IMAGE_CACHE":$cacheEnabled}}""")
            }
            val source = "https://trimemedia.example.test:5666/v/api/v1/sys/img"
            val rows = listOf("true", "false", "missing").joinToString(",") { flag ->
                val cookies = if (flag == "missing") "" else ",\"use_cookies\":$flag"
                """{"id":"$flag","title":"$flag","image":"$source/$flag.png"$cookies}"""
            }
            val libraries = listOf("true", "false", "missing").flatMap { flag ->
                val cookies = if (flag == "missing") "" else ",\"use_cookies\":$flag"
                listOf(
                    """{"id":"$flag-image","name":"$flag","image":"$source/$flag.png"$cookies}""",
                    """{"id":"$flag-list","name":"$flag","image_list":["$source/$flag.png"]$cookies}""",
                )
            }.joinToString(",")
            var imageRequests = 0
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/system/setting/MediaServers") -> exchange.reply(
                        200, """{"data":{"value":[{"name":"Home","type":"trimemedia","enabled":true}]}}""",
                    )
                    exchange.requestURI.path.endsWith("/mediaserver/playing") ||
                        exchange.requestURI.path.endsWith("/mediaserver/latest") -> exchange.reply(200, "[$rows]")
                    exchange.requestURI.path.endsWith("/mediaserver/library") -> exchange.reply(200, "[$libraries]")
                    exchange.requestURI.path.endsWith("/system/img/0") -> {
                        val query = okhttp3.HttpUrl.Builder().scheme("http").host("127.0.0.1")
                            .encodedQuery(exchange.requestURI.rawQuery).build()
                        assertEquals("true", query.queryParameter("use_cookies"))
                        assertEquals("$source/true.png", query.queryParameter("imgurl"))
                        imageRequests++
                        exchange.responseHeaders.add("Content-Type", "image/png")
                        exchange.reply(200, "synthetic-png")
                    }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val auth = repo.session.value as SessionState.Authenticated
            val client = repo.transport.buildImageClient({ auth.serverUrl }, { auth.token })
            for (cache in listOf(false, true)) {
                cacheEnabled = cache
                repo.refreshGlobalImageSettings(auth.serverUrl)
                val images = buildList {
                    addAll(repo.fetchContinueWatching().map { it.id to it.image })
                    addAll(repo.fetchMediaServerLatest().map { it.serverItemId.orEmpty() to it.posterPath })
                    addAll(repo.fetchMediaServerLibraries("Home").map { it.id to it.imageUrl })
                }
                assertEquals(12, images.size)
                for ((id, image) in images) {
                    assertNotNull(image)
                    assertEquals(id.startsWith("true"), image!!.contains("use_cookies=true"))
                    if (id.startsWith("true")) {
                        assertTrue(image.startsWith("${api.base}/a/api/v1/system/img/0?"))
                        assertTrue(image.contains("cache=$cache"))
                        client.newCall(okhttp3.Request.Builder().url(image).build()).execute().use {
                            assertEquals(200, it.code)
                            assertEquals("synthetic-png", it.body?.string())
                        }
                    }
                }
            }
            assertEquals(8, imageRequests)
        }
    }

    /** 媒体库列表只请求服务端配置的同步范围，避免展示未勾选的媒体库。 */
    @Test fun mediaServerLibrariesRequestOnlySynchronizedLibraries() = runBlocking {
        ApiFixture().use { api ->
            var libraryQuery: String? = null
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/mediaserver/library")) {
                    libraryQuery = exchange.requestURI.rawQuery
                    exchange.reply(200, "[]")
                } else exchange.reply(404, "{}")
            }
            val repo = repository()
            api.login(repo, "a")

            assertTrue(repo.fetchMediaServerLibraries("Home").isEmpty())
            val query = okhttp3.HttpUrl.Builder().scheme("http").host("127.0.0.1")
                .encodedQuery(libraryQuery).build()
            assertEquals("Home", query.queryParameter("server"))
            assertEquals("true", query.queryParameter("hidden"))
        }
    }

    /** 订阅新增与更新须将短标签展开为与 Web 一致的等价正则，同时保留用户自定义正则。 */
    @Test fun subscribeCreateAndUpdateExpandShortFilterLabelsAndPreserveCustomRegex() = runBlocking {
        ApiFixture().use { api ->
            val payloads = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/subscribe/")) {
                    payloads += exchange.requestBody.bufferedReader().readText()
                    exchange.reply(200, """{"success":true,"data":{"id":42}}""")
                } else exchange.reply(404, "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val created = repo.createOrUpdateSubscriptionFull(
                SubscribeItemDto(
                    id = 0,
                    name = "折月亮",
                    year = "2026",
                    type = "电视剧",
                    season = 1,
                    mediaSource = "tmdb",
                    mediaId = "279431",
                    quality = "蓝光原盘",
                    resolution = "4K",
                    effect = "杜比视界",
                ),
                isUpdate = false,
            )
            assertTrue(created.first)
            assertEquals(42, created.third)
            val createdJson = kotlinx.serialization.json.Json.parseToJsonElement(payloads.single()).let {
                it as kotlinx.serialization.json.JsonObject
            }
            assertEquals(
                "Blu-?Ray.+VC-?1|Blu-?Ray.+AVC|UHD.+blu-?ray.+HEVC|MiniBD",
                createdJson["quality"]?.let { (it as kotlinx.serialization.json.JsonPrimitive).content },
            )
            assertEquals(
                "4K|2160p|x2160",
                createdJson["resolution"]?.let { (it as kotlinx.serialization.json.JsonPrimitive).content },
            )
            assertEquals(
                "Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+",
                createdJson["effect"]?.let { (it as kotlinx.serialization.json.JsonPrimitive).content },
            )

            assertEquals("2160p.*HDR10\\+", MoviePilotRepository.normalizeSubscribeFilterOption("resolution", "2160p.*HDR10\\+"))
            assertEquals("1080[pi]|x1080", MoviePilotRepository.normalizeSubscribeFilterOption("resolution", "1080P"))
            assertEquals("WEB-?DL|WEB-?RIP", MoviePilotRepository.normalizeSubscribeFilterOption("quality", "WEB-DL"))
            assertEquals("[Hx].?265|HEVC", MoviePilotRepository.normalizeSubscribeFilterOption("quality", "H265"))
            assertEquals("", MoviePilotRepository.normalizeSubscribeFilterOption("resolution", "全部"))
        }
    }

    /** 服务端缺少分页市场接口时回退旧清单，保留当前筛选并仅强制刷新透传 force，普通筛选免重复探测 404。 */
    @Test fun pluginMarketFallsBackToLegacyListOnMissingEndpoint() = runBlocking {
        ApiFixture().use { api ->
            val pageCalls = java.util.concurrent.atomic.AtomicInteger(0)
            val legacyQueries = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/plugin/market/page") -> {
                        pageCalls.incrementAndGet()
                        exchange.reply(404, "{}")
                    }
                    exchange.requestURI.path.endsWith("/plugin/") -> {
                        legacyQueries += exchange.requestURI.query.orEmpty()
                        exchange.reply(200, """[{"id":"Demo","plugin_name":"演示","has_update":true,"plugin_author":"Alice","repo_url":"local://"}]""")
                    }
                    exchange.requestURI.path.endsWith("/plugin/statistic") -> exchange.reply(200, "{}")
                    exchange.requestURI.path.endsWith("/plugin/rating") -> exchange.reply(200, "{}")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val query = PluginMarketQuery("演示", "name", setOf("Alice"), emptySet(), setOf("local://"))
            val page = repo.fetchPluginMarketPage(query, 1, PluginMarketRefresh.UPSTREAM)
                ?: error("旧版市场清单应可回退加载")
            assertEquals(listOf("Demo"), page.items.map { it.id })
            assertEquals(listOf("Demo"), page.updates.map { it.id })
            assertEquals(listOf("local://"), page.repos)
            assertEquals(1, page.total)
            assertEquals(1, pageCalls.get())
            assertTrue(legacyQueries.single().contains("state=market"))
            assertTrue(legacyQueries.single().contains("force=true"))
            // 普通筛选读取直接复用已缓存的旧清单，不再重复请求分页接口触发 404。
            val filtered = repo.fetchPluginMarketPage(query, 1, PluginMarketRefresh.NONE)
                ?: error("旧版市场缓存应可筛选")
            assertEquals(listOf("Demo"), filtered.items.map { it.id })
            assertEquals(1, pageCalls.get())
            assertEquals(1, legacyQueries.size)
            // 显式刷新重新探测分页接口，旧服务端继续回退并不透传 force=true。
            val refreshed = repo.fetchPluginMarketPage(query, 1, PluginMarketRefresh.SNAPSHOT)
                ?: error("显式刷新应可继续回退旧清单")
            assertEquals(listOf("Demo"), refreshed.items.map { it.id })
            assertEquals(2, pageCalls.get())
            assertEquals(2, legacyQueries.size)
            assertFalse(legacyQueries.last().contains("force=true"))
        }
    }

    /** 全部已认证 API 请求附带客户端设备上下文头，且非 ASCII/控制字符设备名会被安全清洗以免被 OkHttp 拒绝。 */
    @Test fun authenticatedRequestsAttachSanitizedClientDeviceHeaders() = runBlocking {
        assertEquals("Pixel 9 Pro", PlaybackProgressReporter.sanitizeHeaderValue("Pixel 9 Pro", "Android"))
        assertEquals("XiaoMi TV", PlaybackProgressReporter.sanitizeHeaderValue("小米电视 XiaoMi\r\n TV", "Android"))
        assertEquals("Android", PlaybackProgressReporter.sanitizeHeaderValue("小米盒子", "Android"))
        ApiFixture().use { api ->
            val seenHeaders = CopyOnWriteArrayList<Map<String, String>>()
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/mediaserver/clients")) {
                    seenHeaders += mapOf(
                        "id" to exchange.requestHeaders["X-MP-Client-Id"]?.firstOrNull().orEmpty(),
                        "device" to exchange.requestHeaders["X-MP-Device-Name"]?.firstOrNull().orEmpty(),
                        "platform" to exchange.requestHeaders["X-MP-Platform"]?.firstOrNull().orEmpty(),
                        "version" to exchange.requestHeaders["X-MP-App-Version"]?.firstOrNull().orEmpty(),
                    )
                    exchange.reply(200, "[]")
                } else {
                    exchange.reply(404, "{}")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            repo.fetchMediaServerClients()
            val captured = seenHeaders.single()
            assertTrue(captured["id"].orEmpty().isNotBlank())
            assertTrue(captured["device"].orEmpty().isNotBlank())
            assertEquals("Android", captured["platform"])
            assertTrue(captured["version"].orEmpty().isNotBlank())
        }
    }

    /** 插件图标解析须对齐 Web `/plugin_icon/` 静态约定，兼容绝对地址与 `/api/` 并拒绝路径穿越，且已安装与市场列表规则一致。 */
    @Test fun pluginIconResolutionAlignsWithWebStaticDirAndRejectsUnsafePaths() = runBlocking {
        ApiFixture().use { api ->
            var cacheEnabled = false
            api.systemGlobal = { exchange ->
                exchange.reply(
                    200,
                    """{"success":true,"data":{"GLOBAL_IMAGE_CACHE":$cacheEnabled,"TMDB_IMAGE_DOMAIN":"image.tmdb.org","BANGUMI_PROXY_ENABLE":false,"BANGUMI_IMAGE_DOMAIN":""}}""",
                )
            }
            val pluginPayload = """
                [
                  {"id":"MediaDownloadFolder","plugin_name":"目录下载","plugin_icon":"Moviepilot_A.png","installed":true,"state":true},
                  {"id":"TrackerEditor","plugin_name":"Tracker 编辑","plugin_icon":"./plugin_icon/trackereditor_A.png","installed":true,"state":true},
                  {"id":"RemoteIcon","plugin_name":"远程图标","plugin_icon":"https://raw.githubusercontent.com/example/repo/main/icons/demo.png","installed":true,"state":true},
                  {"id":"ApiIcon","plugin_name":"接口图标","plugin_icon":"/api/v1/plugin/file/demo/icon.png","installed":true,"state":true},
                  {"id":"BadIcon","plugin_name":"非法路径","plugin_icon":"../secret.png","installed":true,"state":false}
                ]
            """.trimIndent()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/plugin/") -> exchange.reply(200, pluginPayload)
                    exchange.requestURI.path.endsWith("/plugin/remotes") -> exchange.reply(200, "[]")
                    exchange.requestURI.path.endsWith("/plugin/statistic") -> exchange.reply(200, "{}")
                    exchange.requestURI.path.endsWith("/plugin/rating") -> exchange.reply(200, "{}")
                    else -> exchange.reply(404, "{}")
                }
            }

            val repo = repository()
            // 未登录时裸文件名无法确定同源基址，应安全返回 null。
            assertNull(repo.resolvePluginIconUrl("Moviepilot_A.png"))

            api.login(repo, "a")
            repo.refreshGlobalImageSettings("${api.base}/a")

            // 裸文件名与常见相对前缀解析为同源 /plugin_icon/<encoded>（避免被通用媒体解析器误判为 TMDB 路径或丢弃）。
            assertEquals("${api.base}/a/plugin_icon/clean.png", repo.resolvePluginIconUrl("clean.png"))
            assertEquals("${api.base}/a/plugin_icon/Moviepilot_A.png", repo.resolvePluginIconUrl("  Moviepilot_A.png  "))
            assertEquals("${api.base}/a/plugin_icon/Paramount%2B_A.png", repo.resolvePluginIconUrl("Paramount+_A.png"))
            assertEquals("${api.base}/a/plugin_icon/agentresourceofficer.svg", repo.resolvePluginIconUrl("agentresourceofficer.svg"))
            assertEquals("${api.base}/a/plugin_icon/Moviepilot_A.png", repo.resolvePluginIconUrl("./plugin_icon/Moviepilot_A.png"))
            assertEquals("${api.base}/a/plugin_icon/Moviepilot_A.png", repo.resolvePluginIconUrl("/plugin_icon/Moviepilot_A.png"))
            assertEquals("${api.base}/a/plugin_icon/Moviepilot_A.png", repo.resolvePluginIconUrl("plugin_icon/Moviepilot_A.png"))

            // 绝对 URL、/api/... 与 data:image/ 保持原有 resolveImageUrl 行为。
            val remoteUrl = "https://raw.githubusercontent.com/example/repo/main/icons/demo.png"
            assertEquals(remoteUrl, repo.resolvePluginIconUrl(remoteUrl))
            assertEquals("${api.base}/a/api/v1/plugin/file/demo/icon.png", repo.resolvePluginIconUrl("/api/v1/plugin/file/demo/icon.png"))
            val dataUri = "data:image/png;base64,iVBORw0KGgo="
            assertEquals(dataUri, repo.resolvePluginIconUrl(dataUri))

            cacheEnabled = true
            repo.refreshGlobalImageSettings("${api.base}/a")
            assertEquals(
                "${api.base}/a/api/v1/system/cache/image?url=https%3A%2F%2Fraw.githubusercontent.com%2Fexample%2Frepo%2Fmain%2Ficons%2Fdemo.png",
                repo.resolvePluginIconUrl(remoteUrl),
            )
            // 同源静态图标不走外部缓存代理。
            assertEquals("${api.base}/a/plugin_icon/Moviepilot_A.png", repo.resolvePluginIconUrl("Moviepilot_A.png"))

            // 空值、无扩展名、非法扩展名、路径分隔符与 .. 均被拒绝。
            for (invalid in listOf(
                null,
                "",
                "   ",
                "null",
                "none",
                "clean",
                "clean.txt",
                ".png",
                ".hidden.png",
                "../secret.png",
                "plugin_icon/../secret.png",
                "sub/clean.png",
                "sub\\clean.png",
                "/other/clean.png",
                "./clean.png",
                "clean.png?foo=1",
                "clean.png#frag",
            )) {
                assertNull("Expected null for invalid plugin_icon: $invalid", repo.resolvePluginIconUrl(invalid))
            }

            // 已安装与市场插件列表使用完全一致的解析规则。
            cacheEnabled = false
            repo.refreshGlobalImageSettings("${api.base}/a")
            val installedById = repo.fetchPlugins(installedOnly = true, forceRefresh = true).associateBy { it.id }
            val marketById = repo.fetchPlugins(installedOnly = false, forceRefresh = true).associateBy { it.id }
            for (listById in listOf(installedById, marketById)) {
                assertEquals("${api.base}/a/plugin_icon/Moviepilot_A.png", listById["MediaDownloadFolder"]?.icon)
                assertEquals("${api.base}/a/plugin_icon/trackereditor_A.png", listById["TrackerEditor"]?.icon)
                assertEquals(remoteUrl, listById["RemoteIcon"]?.icon)
                assertEquals("${api.base}/a/api/v1/plugin/file/demo/icon.png", listById["ApiIcon"]?.icon)
                assertNull(listById["BadIcon"]?.icon)
            }
        }
    }

    /** 已安装与市场插件均须合并 `/plugin/statistic` 与 `/plugin/rating` 快照，并忽略后端 `source_plugin_id: "None"` 占位符。 */
    @Test fun installedAndMarketPluginsMergeStatsAndRatingsWithNoneSourceId() = runBlocking {
        ApiFixture().use { api ->
            val pluginPayload = """
                [
                  {"id":"MediaServerRefresh","source_plugin_id":"None","plugin_name":"媒体库刷新","installed":true,"state":true,"install_count":0,"average_rating":0.0},
                  {"id":"AutoSignIn_Copy","source_plugin_id":"AutoSignIn","plugin_name":"站点签到分身","installed":true,"state":true,"install_count":0}
                ]
            """.trimIndent()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/plugin/") -> exchange.reply(200, pluginPayload)
                    exchange.requestURI.path.endsWith("/plugin/remotes") -> exchange.reply(200, "[]")
                    exchange.requestURI.path.endsWith("/plugin/statistic") -> exchange.reply(
                        200,
                        """{"success":true,"message":"","data":{"MediaServerRefresh":676253,"AutoSignIn":2382608}}""",
                    )
                    exchange.requestURI.path.endsWith("/plugin/rating") -> exchange.reply(
                        200,
                        """{"success":true,"message":"","data":{"mediaserverrefresh":{"plugin_id":"mediaserverrefresh","average_rating":4.7,"rating_count":3},"autosignin":{"plugin_id":"autosignin","average_rating":4.8,"rating_count":53}}}""",
                    )
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            for (installedOnly in listOf(true, false)) {
                val items = repo.fetchPlugins(installedOnly = installedOnly, forceRefresh = true).associateBy { it.id }
                val refresh = items["MediaServerRefresh"]!!
                assertEquals("", refresh.sourcePluginId)
                assertEquals(676253, refresh.installCount)
                assertEquals(4.7, refresh.averageRating, 0.001)
                assertEquals(3, refresh.ratingCount)
                val clone = items["AutoSignIn_Copy"]!!
                assertEquals("AutoSignIn", clone.sourcePluginId)
                assertEquals(2382608, clone.installCount)
                assertEquals(4.8, clone.averageRating, 0.001)
                assertEquals(53, clone.ratingCount)
            }
        }
    }

    /** 网络测试须拉取服务端预置目标清单并按 `target_id` 调用 `GET /api/v1/system/nettest`（对齐 Web/iOS）。 */
    @Test fun networkTestLoadsServerTargetsAndProbesByTargetId() = runBlocking {
        ApiFixture().use { api ->
            val probedIds = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/system/nettest/targets") -> exchange.reply(
                        200,
                        """{"success":true,"message":"","data":[{"id":"pip_proxy","name":"PyPI 软件源","address":"https://pypi.org","icon":"python"},{"id":"tmdb_api","name":"TMDB API","address":"https://api.themoviedb.org","icon":"tmdb"}]}""",
                    )
                    exchange.requestURI.path.endsWith("/system/nettest") -> {
                        val query = exchange.requestURI.query.orEmpty()
                        val tid = query.split("&").firstOrNull { it.startsWith("target_id=") }?.substringAfter("=") ?: ""
                        probedIds += tid
                        if (tid == "pip_proxy") {
                            exchange.reply(200, """{"success":true,"message":"","data":{"time":1538}}""")
                        } else {
                            exchange.reply(200, """{"success":false,"message":"连接超时","data":null}""")
                        }
                    }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val targets = repo.fetchNetworkTestTargets()
            assertEquals(2, targets.size)
            assertEquals("pip_proxy", targets[0].id)
            assertEquals("PyPI 软件源", targets[0].name)
            assertEquals("https://pypi.org", targets[0].address)

            val okRes = repo.runNetworkTestTarget(targets[0])
            assertTrue(okRes.ok)
            assertEquals(1538L, okRes.latencyMs)
            assertEquals("连通正常 · 1538 ms", okRes.message)

            val failRes = repo.runNetworkTestTarget(targets[1])
            assertFalse(failRes.ok)
            assertEquals("连接超时", failRes.message)
            assertEquals(listOf("pip_proxy", "tmdb_api"), probedIds.toList())
        }
    }

    /** 同源 `/plugin_icon/` 命中时直接返回；404 或 SPA HTML 回退时再回退官方图标仓库且剥离凭据，直连受限时走后端代理。 */
    @Test fun pluginIconImageClientFallsBackToOfficialRepoOnlyWhenSameOriginMissing() {
        ApiFixture().use { official ->
            ApiFixture().use { origin ->
                val officialHits = CopyOnWriteArrayList<Pair<String, Map<String, List<String>>>>()
                val proxyHits = CopyOnWriteArrayList<String>()
                var officialMode = "ok"

                official.route = { exchange ->
                    officialHits += exchange.requestURI.path to exchange.requestHeaders.toMap()
                    when (officialMode) {
                        "ok" -> {
                            exchange.responseHeaders.add("Content-Type", "image/png")
                            exchange.reply(200, "official-png")
                        }
                        "not_found" -> exchange.reply(404, "missing")
                        else -> exchange.reply(502, "blocked")
                    }
                }
                origin.route = { exchange ->
                    val path = exchange.requestURI.path
                    when {
                        path == "/a/plugin_icon/local.png" -> {
                            exchange.responseHeaders.add("Content-Type", "image/png")
                            exchange.reply(200, "local-png")
                        }
                        path == "/a/plugin_icon/spa.webp" -> {
                            exchange.responseHeaders.add("Content-Type", "text/html; charset=utf-8")
                            exchange.reply(200, "<!doctype html><html></html>")
                        }
                        path == "/a/plugin_icon/auth.png" -> exchange.reply(401, "unauthorized")
                        path.endsWith("/api/v1/system/img/1") -> {
                            proxyHits += exchange.requestURI.rawQuery.orEmpty()
                            exchange.responseHeaders.add("Content-Type", "image/png")
                            exchange.reply(200, "proxied-official-png")
                        }
                        else -> exchange.reply(404, "not-found")
                    }
                }

                val transport = NativeHttpTransport(cfAccessTokenProvider = { "synthetic-cf" })
                val client = transport.buildImageClient(
                    serverUrlProvider = { "${origin.base}/a" },
                    tokenProvider = { "synthetic-bearer" },
                    externalFallbackUrlProvider = { externalUrl ->
                        "${origin.base}/a/api/v1/system/img/1?imgurl=${java.net.URLEncoder.encode(externalUrl, "UTF-8")}&cache=false"
                    },
                    pluginIconFallbackUrlProvider = { encodedName -> "${official.base}/icons/$encodedName" },
                )

                // 1. 同源命中时不触发任何外部回退请求。
                client.newCall(okhttp3.Request.Builder().url("${origin.base}/a/plugin_icon/local.png").build())
                    .execute().use {
                        assertEquals(200, it.code)
                        assertEquals("local-png", it.body?.string())
                    }
                assertTrue(officialHits.isEmpty())

                // 2. 同源 404（直连后端端口）时回退官方仓库并剥离所有实例凭据。
                client.newCall(
                    okhttp3.Request.Builder()
                        .url("${origin.base}/a/plugin_icon/Moviepilot_A.png")
                        .header("Cookie", "resource_token=synthetic; CF_Authorization=synthetic-cf")
                        .header("CF-Access-Client-Id", "synthetic-id")
                        .header("CF-Access-Client-Secret", "synthetic-secret")
                        .build(),
                ).execute().use {
                    assertEquals(200, it.code)
                    assertEquals("official-png", it.body?.string())
                }
                assertEquals(1, officialHits.size)
                assertEquals("/icons/Moviepilot_A.png", officialHits.last().first)
                for (header in listOf("Authorization", "Cookie", "cf-access-token", "CF-Access-Client-Id", "CF-Access-Client-Secret")) {
                    assertTrue("Official fallback received $header", officialHits.last().second.keys.none { it.equals(header, true) })
                }

                // 3. 同源返回 SPA HTML（非图片）时同样回退官方仓库。
                client.newCall(okhttp3.Request.Builder().url("${origin.base}/a/plugin_icon/spa.webp").build())
                    .execute().use {
                        assertEquals(200, it.code)
                        assertEquals("official-png", it.body?.string())
                    }
                assertEquals("/icons/spa.webp", officialHits.last().first)

                // 4. 官方仓库直连非 404 异常时继续通过后端代理回退。
                officialMode = "blocked"
                client.newCall(okhttp3.Request.Builder().url("${origin.base}/a/plugin_icon/trackereditor_A.png").build())
                    .execute().use {
                        assertEquals(200, it.code)
                        assertEquals("proxied-official-png", it.body?.string())
                    }
                assertEquals(1, proxyHits.size)
                assertTrue(proxyHits.single().contains("trackereditor_A.png"))

                // 5. 官方仓库明确返回 404（第三方缺失图标）时立即结束，不再额外消耗后端代理。
                officialMode = "not_found"
                client.newCall(okhttp3.Request.Builder().url("${origin.base}/a/plugin_icon/mediadirwatcher.png").build())
                    .execute().use {
                        assertEquals(404, it.code)
                    }
                assertEquals(1, proxyHits.size)

                // 6. 同源 401 不触发外部回退。
                val hitsBeforeAuth = officialHits.size
                client.newCall(okhttp3.Request.Builder().url("${origin.base}/a/plugin_icon/auth.png").build())
                    .execute().use {
                        assertEquals(401, it.code)
                    }
                assertEquals(hitsBeforeAuth, officialHits.size)
            }
        }
    }

    /** 真实 Repository 保留不同服务器/用户的未看集数，刷新时不从库存或进度推算。 */
    @Test fun latestWatchCountsRemainScopedAndRefreshable() = runBlocking {
        ApiFixture().use { api ->
            var remaining = 8
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.contains("/system/setting/") -> exchange.reply(200,
                        """{"success":true,"data":{"value":[{"name":"Home","type":"emby","enabled":true},{"name":"Other","type":"plex","enabled":true}]}}""")
                    exchange.requestURI.path.endsWith("/mediaserver/latest") -> {
                        val other = exchange.requestURI.rawQuery.orEmpty().contains("server=Other")
                        val count = if (other) 3 else if (api.account == 9) 2 else remaining
                        exchange.reply(200, """[
                            {"id":"same-id","title":"Series","type":"电视剧","item_type":"Series","played":false,"unplayed_count":$count},
                            {"id":"done","title":"Done","type":"电视剧","item_type":"Season","played":true,"unplayed_count":0},
                            {"id":"unknown","title":"Unknown","type":"电视剧","item_type":"Series"},
                            {"id":"empty","title":"Empty","type":"电视剧","item_type":"Series","unplayed_count":0}
                        ]""")
                    }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val first = repo.fetchMediaServerLatest()
            assertEquals(8, first.size)
            assertEquals(8, first.first { it.serverName == "Home" && it.serverItemId == "same-id" }.unplayedEpisodeCount)
            assertEquals(3, first.first { it.serverName == "Other" && it.serverItemId == "same-id" }.unplayedEpisodeCount)
            assertTrue(first.first { it.serverItemId == "done" }.showsWatchedBadge)
            assertNull(first.first { it.serverItemId == "unknown" }.unplayedEpisodeCount)
            assertFalse(first.first { it.serverItemId == "empty" }.showsWatchedBadge)
            remaining = 7
            assertEquals(7, repo.fetchMediaServerLatest().first().unplayedEpisodeCount)
            api.login(repo, "a", account = 9)
            assertEquals(2, repo.fetchMediaServerLatest().first().unplayedEpisodeCount)
            assertNull(MediaCardItem(serverItemType = "Movie", unplayedCount = 8).unplayedEpisodeCount)
            assertFalse(MediaCardItem(inLibrary = true).showsWatchedBadge)
        }
    }

    /** 环境参数按单个字段写入，规则、站点和枚举互不覆盖，失败只重试未确认部分。 */
    @Test fun subscriptionPolicyUsesTypedEnvironmentAndRetriesOnlyRejectedChanges() = runBlocking {
        ApiFixture().use { api ->
            val writes = mutableListOf<String>()
            val values = mutableMapOf(
                "SUBSCRIBE_MODE" to "\"spider\"", "SUBSCRIBE_RSS_INTERVAL" to "15",
                "SUBSCRIBE_SEARCH" to "false", "SUBSCRIBE_SEARCH_INTERVAL" to "24", "LOCAL_EXISTS_SEARCH" to "true",
                "SEARCH_MULTIPLE_NAME" to "false", "DOWNLOAD_SUBTITLE" to "false", "TORRENT_TAG" to "\"TAG\"",
            )
            var strategy = "null"
            var reject = true
            api.route = { exchange ->
                val path = exchange.requestURI.path.removePrefix("/a/api/v1/")
                when {
                    path == "rule/groups" -> exchange.reply(200, """{"success":true,"data":{"rule_groups":[]}}""")
                    path == "system/env" && exchange.requestMethod == "POST" -> {
                        val patch = Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                        val (key, value) = patch.entries.single()
                        assertTrue(key in values)
                        writes += key
                        if (reject && key == "SUBSCRIBE_SEARCH_INTERVAL") exchange.reply(200, """{"success":false}""")
                        else {
                            values[key] = value.toString()
                            exchange.reply(200, """{"success":true}""")
                        }
                    }
                    path == "system/env" -> {
                        val env = buildJsonObject { values.forEach { (key, value) -> put(key, Json.parseToJsonElement(value)) } }
                        exchange.reply(200, """{"success":true,"data":$env}""")
                    }
                    path == "system/setting/SubscribeSearchStrategy" -> {
                        if (exchange.requestMethod == "POST") {
                            writes += "strategy"
                            strategy = exchange.requestBody.bufferedReader().readText()
                        }
                        exchange.reply(200, """{"success":true,"data":{"value":$strategy}}""")
                    }
                    else -> {
                        assertEquals("GET", exchange.requestMethod)
                        assertFalse(path.removePrefix("system/setting/") in values)
                        exchange.reply(200, """{"success":true,"data":{"value":[]}}""")
                    }
                }
            }
            val repo = repository(); api.login(repo, "a")
            val loaded = repo.fetchSubscribeSearchSettings()
            assertFalse(loaded.needsReload(true))
            assertEquals("smart", loaded.strategy)
            assertTrue(loaded.changedValues().isEmpty())
            assertTrue(loaded.copy(policy = loaded.policy.copy(searchHours = 72)).changedValues().isEmpty())
            val draft = loaded.copy(strategy = "single_page", policy = SubscriptionPolicy("rss", 720, true, 72, false, true, true, ""))
            val failed = repo.saveSubscribeSearchSettings(draft)
            assertEquals(setOf("SUBSCRIBE_SEARCH_INTERVAL"), failed.failedKeys)
            assertEquals(failed.failedKeys, failed.settings.changedValues().keys)
            assertEquals(9, writes.size)
            assertEquals(9, writes.distinct().size)
            reject = false
            val saved = repo.saveSubscribeSearchSettings(failed.settings)
            assertTrue(saved.success)
            assertEquals(10, writes.size)
            assertEquals("SUBSCRIBE_SEARCH_INTERVAL", writes.last())
            assertEquals("\"single_page\"", strategy)
            assertEquals("\"\"", values["TORRENT_TAG"])
            assertEquals(saved.settings, repo.fetchSubscribeSearchSettings())
            val full = repo.saveSubscribeSearchSettings(saved.settings.copy(strategy = "full"))
            assertTrue(full.success)
            assertEquals("\"full\"", strategy)
            values["SUBSCRIBE_SEARCH"] = "\"true\""
            values["SUBSCRIBE_RSS_INTERVAL"] = "-1"
            val partial = repo.fetchSubscribeSearchSettings()
            assertTrue(partial.needsReload(true))
            assertNull(partial.policy.timedSearch)
            assertNull(partial.policy.refreshMinutes)
            assertTrue(partial.copy(policy = partial.policy.copy(timedSearch = false, refreshMinutes = 30)).changedValues().isEmpty())
            val stale = partial.copy(strategy = "smart")
            api.login(repo, "a")
            assertFalse(repo.saveSubscribeSearchSettings(stale).success)
            assertEquals(11, writes.size)
        }
    }

    /** 三类优先级分别读取和写回；默认可清空，重新读取保留选择，失败不能假成功或清空。 */
    @Test fun subscribeSearchRuleGroupsRoundTripIndependently() = runBlocking {
        ApiFixture().use { api ->
            val values = mutableMapOf(
                "RssSites" to "[3]", "MusicRssSites" to "[11]", "MusicIndexerSites" to "[7]", "IndexerSites" to "[3,9]", "SubscribeSearchStrategy" to "null",
                "SubscribeFilterRuleGroups" to "[\"已有规则\"]", "BestVersionFilterRuleGroups" to "null",
                "SearchFilterRuleGroups" to "[\"搜索规则\"]",
            )
            var reject = false
            var readFails = false
            var writes = 0
            api.route = { exchange ->
                val path = exchange.requestURI.path.removePrefix("/a/api/v1/")
                if (path == "system/env") {
                    exchange.reply(200, """{"success":true,"data":{"SUBSCRIBE_MODE":"rss"}}""")
                } else if (path == "rule/groups") {
                    assertEquals("include_usage=false", exchange.requestURI.rawQuery)
                    exchange.reply(200, """{"success":true,"data":{"rule_groups":[{"name":"已有规则"},{"name":"洗版规则"},{"name":"搜索规则"}]}}""")
                } else {
                    val key = path.removePrefix("system/setting/")
                    assertTrue(values.containsKey(key))
                    if (exchange.requestMethod == "POST") {
                        writes++
                        val body = exchange.requestBody.bufferedReader().readText()
                        if (!reject) values[key] = body
                        exchange.reply(200, if (reject) """{"success":false}""" else """{"success":true}""")
                    } else if (readFails && key == "SearchFilterRuleGroups") exchange.reply(503, "{}")
                    else exchange.reply(200, """{"success":true,"data":{"value":${values[key]}}}""")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val loaded = repo.fetchSubscribeSearchSettings()
            assertTrue(loaded.ruleGroupsLoaded)
            assertEquals(listOf("已有规则", "洗版规则", "搜索规则"), loaded.filterRuleGroups.map { it.name })
            assertEquals(listOf("已有规则"), loaded.subscribeRuleGroups)
            assertTrue(loaded.bestVersionRuleGroups.isEmpty())
            assertEquals(listOf("搜索规则"), loaded.searchRuleGroups)
            assertEquals(0, writes)
            val draft = loaded.copy(subscribeRuleGroups = listOf("已有规则", "搜索规则"), bestVersionRuleGroups = listOf("洗版规则"), searchRuleGroups = emptyList())
            val receipt = repo.saveSubscribeSearchSettings(draft)
            assertTrue(receipt.success)
            val reloaded = repo.fetchSubscribeSearchSettings()
            assertEquals(receipt.settings, reloaded)
            assertEquals("[]", values["SearchFilterRuleGroups"])
            reject = true
            assertFalse(repo.saveSubscribeSearchSettings(draft).success)
            readFails = true
            val failed = repo.fetchSubscribeSearchSettings()
            assertFalse(failed.ruleGroupsLoaded)
            val before = writes
            assertTrue(repo.saveSubscribeSearchSettings(failed).success)
            assertEquals(before, writes)
        }
    }

    /** 每个失败字段保持未知，重试保留其他草稿，只写成功加载且真实修改的字段。 */
    @Test fun subscribeSearchSettingsKeepUnknownFieldsAndPartialSaveDrafts() = runBlocking {
        ApiFixture().use { api ->
            val values = mutableMapOf(
                "RssSites" to "[3]", "MusicRssSites" to "[11]", "MusicIndexerSites" to "[7]", "IndexerSites" to "[9]", "SubscribeSearchStrategy" to "null",
                "SubscribeFilterRuleGroups" to "[]", "BestVersionFilterRuleGroups" to "[]", "SearchFilterRuleGroups" to "[]",
            )
            val writes = mutableListOf<String>()
            var failedKey: String? = null
            var malformed = false
            var rejectKey: String? = null
            api.route = { exchange ->
                val path = exchange.requestURI.path.removePrefix("/a/api/v1/")
                val key = path.removePrefix("system/setting/")
                when {
                    path == "rule/groups" -> exchange.reply(200, """{"success":true,"data":{"rule_groups":[]}}""")
                    exchange.requestMethod == "POST" -> {
                        writes += key
                        val body = exchange.requestBody.bufferedReader().readText()
                        if (key != rejectKey) values[key] = body
                        exchange.reply(200, if (key == rejectKey) """{"success":false}""" else """{"success":true}""")
                    }
                    key == failedKey -> exchange.reply(if (malformed) 200 else 503, if (malformed) """{"success":true,"data":{}}""" else "{}")
                    else -> exchange.reply(200, """{"success":true,"data":{"value":${values[key]}}}""")
                }
            }
            val repo = repository(); api.login(repo, "a")
            for (key in values.keys) {
                for (invalidBody in listOf(false, true)) {
                    failedKey = key; malformed = invalidBody
                    val unknown = repo.fetchSubscribeSearchSettings()
                    assertFalse(unknown.loadedValues.containsKey(key))
                    val forgedDraft = unknown.copy(musicRssSiteIds = listOf(12), musicIndexerSiteIds = listOf(42), rssSiteIds = listOf(77), indexerSiteIds = listOf(88), strategy = "full",
                        subscribeRuleGroups = listOf("new"), bestVersionRuleGroups = listOf("new"), searchRuleGroups = listOf("new"))
                    assertFalse(forgedDraft.changedValues().containsKey(key))
                }
            }
            failedKey = "RssSites"; malformed = false
            val partial = repo.fetchSubscribeSearchSettings().copy(indexerSiteIds = listOf(19))
            failedKey = null
            val merged = partial.mergeUnread(repo.fetchSubscribeSearchSettings())
            assertEquals(listOf(11), merged.musicRssSiteIds)
            val musicSubscription = merged.copy(indexerSiteIds = listOf(9), musicRssSiteIds = emptyList())
            assertEquals(mapOf("MusicRssSites" to "[]"), musicSubscription.changedValues())
            assertEquals(listOf(7), merged.musicIndexerSiteIds)
            val musicDraft = merged.copy(indexerSiteIds = listOf(9), musicIndexerSiteIds = emptyList())
            assertEquals(mapOf("MusicIndexerSites" to "[]"), musicDraft.changedValues())
            assertEquals(listOf(19), merged.indexerSiteIds)
            assertEquals(listOf(3), merged.rssSiteIds)
            assertEquals(setOf("IndexerSites"), merged.changedValues().keys)
            rejectKey = "IndexerSites"
            val failed = repo.saveSubscribeSearchSettings(merged.copy(rssSiteIds = listOf(33)))
            assertFalse(failed.success)
            assertEquals(listOf(19), failed.settings.indexerSiteIds)
            assertEquals(setOf("IndexerSites"), failed.settings.changedValues().keys)
            assertEquals(listOf("RssSites", "IndexerSites"), writes)
            assertEquals("[33]", values["RssSites"])
            rejectKey = null
            val saved = repo.saveSubscribeSearchSettings(failed.settings)
            assertTrue(saved.success)
            assertTrue(saved.settings.changedValues().isEmpty())
            val before = writes.size
            assertTrue(repo.saveSubscribeSearchSettings(saved.settings).success)
            assertEquals(before, writes.size)
        }
    }

    /** 媒体来源和默认规则读取失败不得返回可保存默认值；空配置与明确失败回执分别处理。 */
    @Test fun editableSettingsRequireValidReadsAndExplicitSaveReceipts() = runBlocking {
        ApiFixture().use { api ->
            var readStatus = 503
            var body = "{}"
            var saveStatus = 200
            var saveBody = """{"success":false}"""
            api.route = { exchange ->
                if (exchange.requestMethod == "POST") exchange.reply(saveStatus, saveBody)
                else exchange.reply(readStatus, body)
            }
            val repo = repository(); api.login(repo, "a")
            assertTrue(repo.fetchSearchSources().isFailure)
            assertTrue(repo.fetchDefaultSubscribeConfig("电影").isFailure)
            readStatus = 200
            for (invalid in listOf("{}", "broken", """{"success":false,"data":{"value":[]}}""", """{"success":"true","data":{"value":null}}""", """{"value":42}""")) {
                body = invalid
                assertTrue(repo.fetchSearchSources().isFailure)
                assertTrue(repo.fetchDefaultSubscribeConfig("电影").isFailure)
            }
            body = """{"success":true,"data":{"value":null}}"""
            assertEquals(setOf("themoviedb"), repo.fetchSearchSources().getOrThrow())
            val default = repo.fetchDefaultSubscribeConfig("电影").getOrThrow()
            assertEquals("电影", default.type)
            body = """{"value":"themoviedb,bangumi"}"""
            assertEquals(setOf("themoviedb", "bangumi"), repo.fetchSearchSources().getOrThrow())
            body = """{"value":{"sites":[3,"bad"]}}"""
            assertTrue(repo.fetchDefaultSubscribeConfig("电影").isFailure)
            for ((status, receipt) in listOf(200 to "{}", 200 to "broken", 200 to """{"success":false}""", 200 to """{"success":"true"}""", 200 to """{"success":1}""", 503 to """{"success":true}""")) {
                saveStatus = status; saveBody = receipt
                assertFalse(repo.saveSettingValue("SEARCH_SOURCE", "\"bangumi\""))
                assertFalse(repo.saveDefaultSubscribeConfig("电影", default.copy(showEditDialog = true)).first)
            }
            saveStatus = 200; saveBody = """{"success":true}"""
            assertTrue(repo.saveSettingValue("SEARCH_SOURCE", "\"bangumi\""))
            assertTrue(repo.saveDefaultSubscribeConfig("电影", default.copy(showEditDialog = true)).first)
            assertFalse(repo.saveDefaultSubscribeConfig("电影", SubscribeItemDto()).first)
        }
    }

    /** 设置选站必须区分合法空目录、读取失败和损坏条目，不能从残缺目录生成可编辑选择。 */
    @Test fun settingSiteOptionsRejectFailuresAndMalformedOrDuplicateIds() = runBlocking {
        ApiFixture().use { api ->
            var status = 200
            var body = "[]"
            var expectedPath = "/site/"
            api.route = { exchange ->
                assertTrue(exchange.requestURI.path.endsWith(expectedPath))
                exchange.reply(status, body)
            }
            val repo = repository(); api.login(repo, "a")
            for ((http, invalid) in listOf(
                503 to "[]", 200 to "{}", 200 to "broken", 200 to """{"success":false,"data":[]}""",
                200 to """[{"id":1,"name":"valid"},42]""", 200 to """[{"id":"1","name":"invalid"}]""",
                200 to """[{"id":1,"name":false}]""", 200 to """[{"id":1,"name":"a"},{"id":1,"name":"b"}]""",
            )) {
                status = http; body = invalid
                assertTrue(repo.fetchSettingSiteOptions().isFailure)
            }
            status = 200; body = """{"success":true,"data":[]}"""
            assertTrue(repo.fetchSettingSiteOptions().getOrThrow().isEmpty())
            body = """[{"id":2,"name":"second","pri":2},{"id":1,"name":"first","pri":1}]"""
            assertEquals(listOf(1, 2), repo.fetchSettingSiteOptions().getOrThrow().map { it.id })
            expectedPath = "/site/media/music"
            body = """[{"id":7,"name":"music"}]"""
            assertEquals(listOf(7), repo.fetchSettingSiteOptions(music = true).getOrThrow().map { it.id })
        }
    }

    /** 工作流失败读取不能伪装空数据；整体保存必须使用完整详情并检测已发生的并发改动。 */
    @Test fun workflowsRequireCompleteDefinitionsAndRetainUneditedFields() = runBlocking {
        ApiFixture().use { api ->
            var status = 200
            var detail = """{"id":7,"definition_revision":0,"name":"original","description":"old","timer":"","trigger_type":"manual","state":"P","run_count":0,
                "current_action":"n1","context":{"private":"runtime"},"execution_state":{"nodes":{"n1":{"state":"running"}}},
                "event_conditions":{"kind":"keep"},"execution_config":{"max_concurrency":2},
                "actions":[{"id":"n1","type":"Action","name":"node","position":{"x":10,"y":20,"zoom":1.5,"anchor":{"id":"keep"}},"data":{"value":"keep"},"inputs":["context"],"retry":{"max_attempts":3}}],
                "flows":[]}"""
            var resourceBody = "[]"
            var saveStatus = 200
            var saveBody = """{"success":true}"""
            val writes = mutableListOf<kotlinx.serialization.json.JsonObject>()
            api.route = { exchange ->
                when {
                    exchange.requestMethod == "PUT" -> {
                        val payload = kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                        writes += payload
                        if (saveStatus == 200 && saveBody == """{"success":true}""") {
                            val savedRevision = payload["expected_definition_revision"]!!.jsonPrimitive.content.toInt() + 1
                            detail = kotlinx.serialization.json.JsonObject(
                                payload + ("definition_revision" to kotlinx.serialization.json.JsonPrimitive(savedRevision)),
                            ).toString()
                        }
                        exchange.reply(saveStatus, saveBody)
                    }
                    exchange.requestURI.path.endsWith("/workflow/7") -> exchange.reply(status, detail)
                    else -> exchange.reply(status, resourceBody)
                }
            }
            val repo = repository(); api.login(repo, "a")
            for ((failureStatus, invalid) in listOf(503 to "[]", 200 to "{}", 200 to "broken", 200 to """{"success":false,"data":[]}""")) {
                status = failureStatus; resourceBody = invalid
                assertTrue(repo.fetchWorkflows().isFailure)
                assertTrue(repo.fetchWorkflowActionCatalog().isFailure)
                assertTrue(repo.fetchWorkflowShares().isFailure)
            }
            status = 200; resourceBody = "[]"
            assertTrue(repo.fetchWorkflows().getOrThrow().isEmpty())
            assertTrue(repo.fetchWorkflowActionCatalog().getOrThrow().isEmpty())
            val originalDetail = detail
            for (invalid in listOf(
                "{}",
                """{"id":7,"name":"missing graph"}""",
                """{"id":7,"name":"missing actions","flows":[]}""",
                """{"id":7,"name":"missing flows","actions":[]}""",
                """{"id":8,"name":"wrong id","actions":[],"flows":[]}""",
                """{"id":7,"name":"broken node","actions":[42],"flows":[]}""",
                """{"id":7,"name":true,"actions":[],"flows":[]}""",
                """{"id":"7","name":"invalid id","actions":[],"flows":[]}""",
                """{"id":7,"name":"invalid revision","definition_revision":"0","actions":[],"flows":[]}""",
                """{"id":7,"name":"duplicate nodes","actions":[{"id":"n1","type":"Action"},{"id":"n1","type":"Action"}],"flows":[]}""",
                """{"id":7,"name":"broken endpoint","actions":[{"id":"n1","type":"Action"}],"flows":[{"source":"n1","target":"missing"}]}""",
                """{"id":7,"name":"duplicate edges","actions":[{"id":"n1","type":"Action"}],"flows":[{"id":"e1","source":"n1","target":"n1"},{"id":"e1","source":"n1","target":"n1"}]}""",
                """{"id":7,"name":"invalid node name","actions":[{"id":"n1","type":"Action","name":42}],"flows":[]}""",
                """{"id":7,"name":"invalid coordinate","actions":[{"id":"n1","type":"Action","position":{"x":"10"}}],"flows":[]}""",
                """{"id":7,"name":"nonfinite canvas","actions":[{"id":"n1","type":"Action","position":{"x":1e100}}],"flows":[]}""",
                """{"id":7,"name":"invalid timeout","actions":[{"id":"n1","type":"Action","timeout":true}],"flows":[]}""",
                """{"id":7,"name":"invalid inputs","actions":[{"id":"n1","type":"Action","inputs":[42]}],"flows":[]}""",
                """{"id":7,"name":"invalid retry","actions":[{"id":"n1","type":"Action","retry":{"interval":"2"}}],"flows":[]}""",
                """{"id":7,"name":"invalid animation","actions":[{"id":"n1","type":"Action"}],"flows":[{"source":"n1","target":"n1","animated":"true"}]}""",
            )) {
                detail = invalid
                assertTrue(repo.fetchWorkflowDetail(7).isFailure)
            }
            detail = """{"id":7,"definition_revision":0,"name":"empty graph","actions":null,"flows":null}"""
            assertTrue(repo.fetchWorkflowDetail(7).getOrThrow().actions.isEmpty())
            detail = originalDetail
            val baseline = repo.fetchWorkflowDetail(7).getOrThrow()
            val draft = baseline.copy(name = "edited")
            assertFalse(repo.updateWorkflow(draft, WorkflowItemDto(id = 7)).success)
            assertTrue(writes.isEmpty())
            detail = originalDetail.replace("\"state\":\"P\"", "\"state\":\"R\"").replace("\"run_count\":0", "\"run_count\":3")
            val initialSave = repo.updateWorkflow(draft, baseline)
            assertTrue(initialSave.success)
            assertEquals(1, initialSave.definitionRevision)
            assertEquals("edited", writes.last()["name"]?.jsonPrimitive?.content)
            for (runtimeField in listOf("state", "result", "run_count", "current_action", "context", "execution_state", "add_time", "last_time", "definition_revision")) {
                assertNull("PUT must exclude runtime/response field $runtimeField", writes.last()[runtimeField])
            }
            assertEquals("keep", writes.last()["event_conditions"]?.jsonObject?.get("kind")?.jsonPrimitive?.content)
            assertEquals("2", writes.last()["execution_config"]?.jsonObject?.get("max_concurrency").toString())
            val savedNode = (writes.last()["actions"] as kotlinx.serialization.json.JsonArray).first().jsonObject
            assertEquals("[\"context\"]", savedNode["inputs"].toString())
            assertEquals("3", savedNode["retry"]?.jsonObject?.get("max_attempts").toString())
            assertEquals("10", savedNode["position"]?.jsonObject?.get("x")?.jsonPrimitive?.content)
            assertEquals("1.5", savedNode["position"]?.jsonObject?.get("zoom")?.jsonPrimitive?.content)
            assertEquals("keep", savedNode["position"]?.jsonObject?.get("anchor")?.jsonObject?.get("id")?.jsonPrimitive?.content)
            assertEquals("0", writes.last()["expected_definition_revision"]?.jsonPrimitive?.content)
            val firstSaved = draft.copy(definitionRevision = initialSave.definitionRevision)
            val beforeUnchanged = writes.size
            val unchanged = repo.updateWorkflow(firstSaved, firstSaved)
            assertTrue(unchanged.success)
            assertEquals(1, unchanged.definitionRevision)
            assertEquals(beforeUnchanged, writes.size)
            val secondSave = repo.updateWorkflow(firstSaved.copy(description = "second saved draft"), firstSaved)
            assertTrue(secondSave.success)
            assertEquals(2, secondSave.definitionRevision)
            assertEquals("1", writes.last()["expected_definition_revision"]?.jsonPrimitive?.content)
            val savedBaseline = repo.fetchWorkflowDetail(7).getOrThrow()
            detail = detail.replace("\"description\":\"second saved draft\"", "\"description\":\"other editor\"")
            val beforeConflict = writes.size
            val conflict = repo.updateWorkflow(savedBaseline.copy(name = "draft kept"), savedBaseline)
            assertFalse(conflict.success)
            assertTrue(conflict.message.contains("草稿已保留"))
            assertEquals(beforeConflict, writes.size)
            detail = originalDetail
            val revisionBaseline = repo.fetchWorkflowDetail(7).getOrThrow()
            detail = originalDetail.replace("\"definition_revision\":0,", "")
            val beforeMissingRevision = writes.size
            val missingRevisionResult = repo.updateWorkflow(revisionBaseline.copy(name = "draft without version"), revisionBaseline)
            assertFalse(missingRevisionResult.success)
            assertTrue(missingRevisionResult.message.contains("暂不支持工作流版本保护"))
            assertEquals(beforeMissingRevision, writes.size)
            detail = originalDetail

            // 模拟最后一次详情读取后、PUT 落库前被另一会话抢先修改；服务端 409 时本地草稿不变。
            val raceBaseline = repo.fetchWorkflowDetail(7).getOrThrow()
            val raceDraft = raceBaseline.copy(name = "race draft kept")
            val beforeRace = writes.size
            saveStatus = 409
            saveBody = """{"detail":"工作流已被其他操作修改"}"""
            val raced = repo.updateWorkflow(raceDraft, raceBaseline)
            assertFalse(raced.success)
            assertTrue(raced.message.contains("草稿已保留"))
            assertEquals("race draft kept", raceDraft.name)
            assertEquals(beforeRace + 1, writes.size)
            assertEquals("0", writes.last()["expected_definition_revision"]?.jsonPrimitive?.content)
            saveStatus = 200
            saveBody = """{"success":true}"""

            detail = originalDetail
            status = 503
            val beforeReadFailure = writes.size
            assertFalse(repo.updateWorkflow(draft, baseline).success)
            assertEquals(beforeReadFailure, writes.size)
            status = 200
            for ((http, receipt) in listOf(200 to "{}", 200 to "broken", 200 to """{"success":false}""", 200 to """{"success":"true"}""", 200 to """{"success":1}""", 503 to """{"success":true}""")) {
                saveStatus = http; saveBody = receipt
                assertFalse(repo.updateWorkflow(draft, baseline).success)
                assertEquals("edited", draft.name)
            }
        }
    }

    /** 只编辑基本信息或一个节点时，其余可空字段、缺省字段及未来扩展必须逐值保留。 */
    @Test fun workflowEditsPreserveNullAndUntouchedDefinitionValues() = runBlocking {
        ApiFixture().use { api ->
            var detail = """{"id":7,"definition_revision":0,"name":"original","description":null,"timer":null,"trigger_type":"manual","event_type":null,
                "event_conditions":null,"execution_config":{"max_workers":null,"future":null},
                "actions":[{"id":"n1","type":"Action","name":null,"description":null,"data":null,"position":null,"timeout":null,"fail_policy":null,"future":{"keep":null}},
                    {"id":"n2","type":"Action","name":"second","position":{"x":null,"y":null,"anchor":{"keep":true}},"data":{},"retry":{"future":null}}],
                "flows":[{"id":null,"source":"n1","target":"n2","animated":null,"condition":null,"data":{"future":null},"future":[]}]}"""
            val writes = mutableListOf<kotlinx.serialization.json.JsonObject>()
            api.route = { exchange ->
                if (exchange.requestMethod == "PUT") {
                    val payload = kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                    writes += payload
                    val revision = payload["expected_definition_revision"]!!.jsonPrimitive.content.toInt() + 1
                    detail = kotlinx.serialization.json.JsonObject(payload + ("definition_revision" to kotlinx.serialization.json.JsonPrimitive(revision))).toString()
                    exchange.reply(200, """{"success":true}""")
                } else exchange.reply(200, detail)
            }
            val repo = repository(); api.login(repo, "a")
            val initial = kotlinx.serialization.json.Json.parseToJsonElement(detail).jsonObject
            val baseline = repo.fetchWorkflowDetail(7).getOrThrow()
            assertTrue(repo.updateWorkflow(baseline.copy(name = "renamed"), baseline).success)
            for (field in listOf("description", "timer", "event_type", "event_conditions", "execution_config", "actions", "flows")) {
                assertEquals("Untouched $field", initial[field], writes.last()[field])
            }

            val afterRename = repo.fetchWorkflowDetail(7).getOrThrow()
            val editedActions = afterRename.actions.map { if (it.id == "n1") it.copy(name = "edited node") else it }
            assertTrue(repo.updateWorkflow(afterRename.copy(actions = editedActions), afterRename).success)
            val originalNodes = initial["actions"] as kotlinx.serialization.json.JsonArray
            val actualNodes = writes.last()["actions"] as kotlinx.serialization.json.JsonArray
            assertEquals(kotlinx.serialization.json.JsonObject(originalNodes[0].jsonObject + ("name" to kotlinx.serialization.json.JsonPrimitive("edited node"))), actualNodes[0])
            assertEquals(originalNodes[1], actualNodes[1])
            assertEquals(initial["flows"], writes.last()["flows"])

            val afterNodeEdit = repo.fetchWorkflowDetail(7).getOrThrow()
            val movedActions = afterNodeEdit.actions.map { if (it.id == "n2") it.copy(x = 123f) else it }
            assertTrue(repo.updateWorkflow(afterNodeEdit.copy(actions = movedActions), afterNodeEdit).success)
            val movedNodes = writes.last()["actions"] as kotlinx.serialization.json.JsonArray
            val originalPosition = originalNodes[1].jsonObject["position"]!!.jsonObject
            assertEquals(kotlinx.serialization.json.JsonObject(originalPosition + ("x" to kotlinx.serialization.json.JsonPrimitive(123.0))), movedNodes[1].jsonObject["position"])
            assertEquals(actualNodes[0], movedNodes[0])

            detail = """{"id":7,"definition_revision":3,"name":"null graph","actions":null,"flows":null}"""
            val nullGraph = repo.fetchWorkflowDetail(7).getOrThrow()
            assertTrue(repo.updateWorkflow(nullGraph.copy(description = "edited description"), nullGraph).success)
            assertEquals(kotlinx.serialization.json.JsonNull, writes.last()["actions"])
            assertEquals(kotlinx.serialization.json.JsonNull, writes.last()["flows"])
        }
    }

    /** 媒体库入口先读当前缺失信息和默认规则，草稿打开/取消不产生订阅，确认才提交洗版字段。 */
    @Test fun mediaLibrarySubscriptionDraftDoesNotCreateUntilConfirmed() = runBlocking {
        ApiFixture().use { api ->
            var created = 0
            val posts = mutableListOf<kotlinx.serialization.json.JsonObject>()
            api.route = { exchange ->
                when (exchange.requestURI.path.removePrefix("/a")) {
                    "/api/v1/mediaserver/notexists" -> {
                        val payload = kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                        assertEquals("0", payload["season"].toString())
                        assertEquals("101", payload["media_id"]?.jsonPrimitive?.content)
                        exchange.reply(200, "[]")
                    }
                    "/api/v1/system/setting/public/DefaultTvSubscribeConfig" ->
                        exchange.reply(200, """{"value":{"quality":"Remux","resolution":"4K","sites":[3],"filter_groups":["priority"],"keyword":"default"}}""")
                    "/api/v1/subscribe/" -> {
                        created++
                        posts += kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                        exchange.reply(200, """{"success":true,"data":{"id":701}}""")
                    }
                    else -> error("Unexpected synthetic endpoint: ${exchange.requestURI.path}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val item = MediaCardItem(title = "合成剧集", type = "电视剧", source = "themoviedb", mediaId = "101", year = "2026")
            val complete = repo.fetchMediaLibraryComplete(item, 0)
            assertEquals(true, complete)
            val draft = repo.prepareMediaLibrarySubscription(item, 0, complete)!!
            assertEquals(0, created)
            assertTrue(draft.bestVersion)
            assertTrue(draft.bestVersionFull)
            assertEquals("Remux", draft.quality)
            assertEquals(listOf(3), draft.sites)
            assertEquals(listOf("priority"), draft.filterGroups)
            for ((best, full) in listOf(false to false, true to false, true to true, false to true)) {
                assertTrue(repo.createOrUpdateSubscriptionFull(draft.copy(bestVersion = best, bestVersionFull = full)).first)
                val payload = posts.last()
                assertEquals(if (best) "1" else "0", payload["best_version"].toString())
                assertEquals(if (best && full) "1" else "0", payload["best_version_full"].toString())
                assertEquals("0", payload["season"].toString())
                assertEquals("101", payload["media_id"]?.jsonPrimitive?.content)
                assertEquals("4K|2160p|x2160", payload["resolution"]?.jsonPrimitive?.content)
            }
            assertFalse(repo.prepareMediaLibrarySubscription(item, 0, null)!!.bestVersion)
        }
    }

    /** 快捷入口不显式清空周期或关闭洗版，媒体库表单则明确发送选择或跟随系统。 */
    @Test fun quickSubscriptionInheritsDefaultsAndFullEditorWritesExplicitInterval() = runBlocking {
        ApiFixture().use { api ->
            val posts = CopyOnWriteArrayList<kotlinx.serialization.json.JsonObject>()
            var settings = """{"success":true,"data":{"value":{"search_interval":7}}}"""
            api.route = { exchange ->
                when (exchange.requestURI.path.removePrefix("/a")) {
                    "/api/v1/system/setting/public/DefaultTvSubscribeConfig" -> exchange.reply(200, settings)
                    "/api/v1/subscribe/" -> {
                        posts += Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                        exchange.reply(200, """{"success":true,"data":{"id":701}}""")
                    }
                    else -> error("Unexpected subscription endpoint")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val series = MediaCardItem(title = "合成剧集", type = "电视剧", source = "themoviedb", mediaId = "101", season = 0)
            assertTrue(repo.quickSubscribeMediaCardFull(series).first)
            assertEquals("0", posts.single()["season"].toString())
            assertTrue(repo.subscribeMusicAlbumFull("合成专辑", "musicbrainz", "alb", totalTracks = 8).first)
            assertEquals("album", posts.last()["music_type"]?.jsonPrimitive?.content)
            assertEquals("8", posts.last()["total_tracks"].toString())
            for (post in posts) {
                assertFalse(post.containsKey("search_interval"))
                assertFalse(post.containsKey("best_version"))
                assertFalse(post.containsKey("best_version_full"))
            }
            val draft = requireNotNull(repo.prepareMediaLibrarySubscription(series, 0, false))
            assertEquals(7, draft.searchInterval)
            for (hours in listOf(null, 1, 7, 8760)) {
                assertTrue(repo.createOrUpdateSubscriptionFull(draft.copy(searchInterval = hours)).first)
                assertTrue(posts.last().containsKey("search_interval"))
                assertEquals(hours.toString(), posts.last()["search_interval"].toString())
            }
            settings = """{"success":false,"data":{"value":{}}}"""
            assertNull(repo.prepareMediaLibrarySubscription(series, 0, false))
            assertEquals(6, posts.size)
        }
    }

    /** 仅 TMDB 剧集加载分组；同名分组按 ID 区分，类别改选不应被旧稳定 ID 抵消。 */
    @Test fun subscriptionSuggestionsAndCategoryPatchRespectIdentityAndClearing() = runBlocking {
        ApiFixture().use { api ->
            val writes = CopyOnWriteArrayList<kotlinx.serialization.json.JsonObject>()
            val groups = CopyOnWriteArrayList<String>()
            var categories = """{"电视剧":["国产剧","欧美剧","国产剧",null,1],"电影":["动画电影"]}"""
            api.route = { exchange ->
                val path = exchange.requestURI.path
                when {
                    path.endsWith("/media/category") -> exchange.reply(200, categories)
                    path.contains("/media/groups/") -> {
                        groups += path.substringAfterLast('/')
                        exchange.reply(200, """{"success":true,"data":[{"id":"eg-1","name":"正篇","group_count":2,"episode_count":24},{"id":"eg-1"},{"name":"无标识"},{"id":3,"name":"正篇"}]}""")
                    }
                    path.endsWith("/subscribe/") -> {
                        writes += Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                        exchange.reply(200, """{"success":true}""")
                    }
                    else -> error("未预期的选项请求")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val show = SubscribeItemDto(id = 12, name = "合成剧", type = "电视剧", mediaId = "123", mediaSource = "tmdb",
                mediaCategory = "国产剧", rawJson = """{"media_category":"国产剧","media_category_id":"old"}""")
            assertEquals(listOf("国产剧", "欧美剧"), repo.fetchSubscriptionCategories(show.type))
            categories = """{"data":{"电视剧":{"动画":{}}}}"""
            assertEquals(listOf("动画"), repo.fetchSubscriptionCategories(show.type))
            categories = """{"success":false,"data":{"电视剧":["无效"]}}"""
            assertTrue(repo.fetchSubscriptionCategories(show.type).isEmpty())
            val options = repo.fetchSubscriptionEpisodeGroups(show)
            assertEquals(listOf("eg-1", "3"), options.map { it.first })
            assertEquals("正篇（2 季 · 24 集）", options.first().second)
            for (other in listOf(show.copy(type = "电影"), show.copy(mediaSource = "douban"), show.copy(mediaId = "abc"))) {
                assertTrue(repo.fetchSubscriptionEpisodeGroups(other).isEmpty())
            }
            assertEquals(listOf("123"), groups)
            for (value in listOf("国产剧", "欧美剧", "")) {
                assertTrue(repo.createOrUpdateSubscription(show.copy(mediaCategory = value, season = 0,
                    episodeGroup = options.first().first), isUpdate = true))
                assertFalse(writes.last().containsKey("media_category_id"))
                assertEquals("eg-1", writes.last()["episode_group"]?.jsonPrimitive?.content)
                assertEquals("0", writes.last()["season"].toString())
            }
            assertFalse(writes.first().containsKey("media_category"))
            assertEquals("欧美剧", writes[1]["media_category"]?.jsonPrimitive?.content)
            assertEquals(kotlinx.serialization.json.JsonNull, writes.last()["media_category"])
        }
    }

    /** 拒绝错误写入回执与错位详情，避免新增成功后打开空白编辑器误写。 */
    @Test fun invalidSubscriptionReceiptsAndMismatchedDetailsCannotOpenAnEditor() = runBlocking {
        ApiFixture().use { api ->
            var receipt = "{}"
            api.route = { exchange -> exchange.reply(200, receipt) }
            val repo = repository()
            api.login(repo, "a")
            for (invalid in listOf("bad", "{}", """{"success":"true"}""", """{"success":false,"data":{"id":42}}""")) {
                receipt = invalid
                val result = repo.subscribeMusicAlbumFull("合成专辑", "musicbrainz", "alb")
                assertFalse(result.first)
                assertNull(result.third)
            }
            val detail = """{"id":42,"type":"音乐","name":"合成专辑","search_interval":7}"""
            receipt = """{"success":false,"data":$detail}"""
            assertNull(repo.fetchSubscriptionDetail(42))
            receipt = """{"success":true,"data":$detail}"""
            assertNull(repo.fetchSubscriptionDetail(43))
            assertEquals(7, repo.fetchSubscriptionDetail(42)?.searchInterval)
        }
    }

    /** 音乐默认规则与单条订阅使用不同端点，验证五个音频字段的单位、重开与显式清空。 */
    @Test fun musicRulesRoundTripAndClearWithoutOverwritingOtherSettings() = runBlocking {
        ApiFixture().use { api ->
            var defaults = """{"audio_format":"CUSTOM","sites":[17],"extension":"keep","show_edit_dialog":1}"""
            var album = """{"id":48,"name":"合成专辑","type":"音乐","audio_format":"PCM","min_sample_rate":88200}"""
            api.route = { exchange ->
                when (exchange.requestURI.path.removePrefix("/a")) {
                    "/api/v1/system/setting/public/DefaultMusicSubscribeConfig" ->
                        exchange.reply(200, """{"success":true,"data":{"value":$defaults}}""")
                    "/api/v1/system/setting/DefaultMusicSubscribeConfig" -> {
                        assertEquals("POST", exchange.requestMethod)
                        defaults = exchange.requestBody.bufferedReader().readText()
                        exchange.reply(200, """{"success":true}""")
                    }
                    "/api/v1/subscribe/48" -> exchange.reply(200, album)
                    "/api/v1/subscribe/" -> {
                        assertEquals("PUT", exchange.requestMethod)
                        album = exchange.requestBody.bufferedReader().readText()
                        exchange.reply(200, """{"success":true}""")
                    }
                    else -> error("Unexpected music endpoint")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val draft = repo.fetchDefaultSubscribeConfig("音乐").getOrThrow()
            assertEquals("CUSTOM", draft.audioFormat)
            assertTrue(draft.showEditDialog)
            val edited = draft.copy(audioQuality = "hires|lossless", audioFormat = "AIFF", minBitrate = 320000,
                minBitDepth = 24, minSampleRate = 176400)
            assertTrue(repo.saveDefaultSubscribeConfig("音乐", edited).first)
            val reopened = repo.fetchDefaultSubscribeConfig("音乐").getOrThrow()
            assertEquals(edited, reopened.copy(rawJson = draft.rawJson))
            assertEquals(listOf(17), reopened.sites)
            val single = requireNotNull(repo.fetchSubscriptionDetail(48))
            assertEquals("PCM", single.audioFormat)
            assertEquals(88200, single.minSampleRate)
            assertTrue(repo.createOrUpdateSubscription(single.copy(audioFormat = "WMA", minSampleRate = 176400,
                audioQuality = "hires", minBitrate = 256000, minBitDepth = 32), isUpdate = true))
            val saved = requireNotNull(repo.fetchSubscriptionDetail(48))
            assertEquals("WMA", saved.audioFormat)
            assertEquals(176400, saved.minSampleRate)
            assertTrue(repo.createOrUpdateSubscription(saved.copy(audioQuality = "", audioFormat = "", minBitrate = 0,
                minBitDepth = 0, minSampleRate = 0), isUpdate = true))
            assertEquals(reopened, repo.fetchDefaultSubscribeConfig("音乐").getOrThrow())
            assertTrue(repo.saveDefaultSubscribeConfig("音乐", reopened.copy(audioQuality = "", audioFormat = "",
                minBitrate = 0, minBitDepth = 0, minSampleRate = 0)).first)
            val original = kotlinx.serialization.json.Json.parseToJsonElement(defaults).jsonObject
            assertEquals(kotlinx.serialization.json.JsonPrimitive("keep"), original["extension"])
            for (wire in listOf(defaults, album)) {
                val payload = kotlinx.serialization.json.Json.parseToJsonElement(wire).jsonObject
                for (key in listOf("audio_quality", "audio_format", "min_bitrate", "min_bit_depth", "min_sample_rate")) {
                    assertEquals(key, kotlinx.serialization.json.JsonNull, payload[key])
                }
            }
        }
    }

    /** 默认订阅规则「订阅时弹出更多规则编辑框」须覆盖电影/电视剧/音乐三类配置读写、布尔/数字/字符串开关及新增返回订阅 ID。 */
    @Test fun defaultSubscribeShowEditDialogContractRoundTrip() = runBlocking {
        ApiFixture().use { api ->
            var savedTvPayload: kotlinx.serialization.json.JsonObject? = null
            api.route = { exchange ->
                when (exchange.requestURI.path.removePrefix("/a")) {
                    "/api/v1/system/setting/public/DefaultMovieSubscribeConfig" ->
                        exchange.reply(200, """{"success":true,"data":{"value":{"show_edit_dialog":true,"quality":"Remux"}}}""")
                    "/api/v1/system/setting/public/DefaultTvSubscribeConfig" ->
                        exchange.reply(200, """{"success":true,"data":{"value":{"show_edit_dialog":1,"best_version":true,"best_version_full":true}}}""")
                    "/api/v1/system/setting/public/DefaultMusicSubscribeConfig" ->
                        exchange.reply(200, """{"success":true,"data":{"value":{"show_edit_dialog":"true"}}}""")
                    "/api/v1/system/setting/DefaultTvSubscribeConfig" -> {
                        savedTvPayload = kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                        exchange.reply(200, """{"success":true,"message":"saved"}""")
                    }
                    "/api/v1/subscribe/" ->
                        exchange.reply(200, """{"success":true,"message":"ok","data":{"id":908}}""")
                    "/api/v1/subscribe/908" ->
                        exchange.reply(200, """{"id":908,"name":"星际穿越","type":"电影","year":"2014","media_source":"themoviedb","media_id":"157336","quality":"Remux"}""")
                    else -> error("Unexpected synthetic endpoint: ${exchange.requestURI.path}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            assertTrue(repo.shouldShowEditDialogOnSubscribe("电影"))
            assertTrue(repo.shouldShowEditDialogOnSubscribe("电视剧"))
            assertTrue(repo.shouldShowEditDialogOnSubscribe("音乐"))
            assertFalse(repo.shouldShowEditDialogOnSubscribe("unknown"))

            val tvDefault = repo.fetchDefaultSubscribeConfig("电视剧").getOrThrow()
            assertTrue(tvDefault.showEditDialog)
            assertTrue(tvDefault.bestVersion)
            assertTrue(tvDefault.bestVersionFull)

            val (savedOk, _) = repo.saveDefaultSubscribeConfig("电视剧", tvDefault.copy(showEditDialog = false))
            assertTrue(savedOk)
            assertEquals("false", savedTvPayload?.get("show_edit_dialog")?.toString())

            val (quickOk, _, quickId) = repo.quickSubscribeMediaCardFull(
                MediaCardItem(title = "星际穿越", type = "电影", source = "themoviedb", mediaId = "157336", year = "2014"),
            )
            assertTrue(quickOk)
            assertEquals(908, quickId)

            val loaded = repo.fetchSubscriptionDetail(908)
            assertEquals("星际穿越", loaded?.name)
            assertEquals("Remux", loaded?.quality)

            val (musicOk, _, musicId) = repo.subscribeMusicAlbumFull(
                title = "范特西", mediaSource = "musicbrainz", mediaId = "alb-908", year = "2001", totalTracks = 10,
            )
            assertTrue(musicOk)
            assertEquals(908, musicId)
        }
    }

    /** 电影与合集分库的首屏、续页使用同一类型和筛选条件，33 项全部可达。 */
    @Test fun mediaLibraryQueriesKeepTheirScopeOnEveryPage() = runBlocking {
        ApiFixture().use { api ->
            val offsets = CopyOnWriteArrayList<Pair<String, Int>>()
            api.route = { exchange ->
                val query = okhttp3.HttpUrl.Builder().scheme("http").host("127.0.0.1")
                    .encodedQuery(exchange.requestURI.rawQuery).build()
                val library = query.queryParameter("library_id")!!
                val start = query.queryParameter("start_index")!!.toInt()
                assertEquals(if (library == "movies") "Movie" else "BoxSet", query.queryParameter("item_type"))
                assertEquals("Home", query.queryParameter("server"))
                assertEquals("name", query.queryParameter("sort_by"))
                assertEquals("asc", query.queryParameter("sort_order"))
                assertEquals("剧情", query.queryParameter("genre"))
                assertEquals("2026", query.queryParameter("year"))
                assertEquals("unplayed", query.queryParameter("played_filter"))
                assertEquals("合成", query.queryParameter("keyword"))
                assertEquals("20", query.queryParameter("limit"))
                offsets += library to start
                val end = minOf(start + 20, 33)
                val rows = (start until end).joinToString(",") { """{"item_id":"$library-$it","title":"合成 $it"}""" }
                exchange.reply(200, """{"data":{"items":[$rows],"total_count":33,"has_more":${end < 33}}}""")
            }
            val repo = repository(); api.login(repo, "a")
            for ((library, type) in listOf("movies" to "电影", "collections" to "合集")) {
                val query = MediaServerLibraryQuery("Home", library, type, "name", "剧情", 2026, "unplayed", "合成")
                val pager = MediaServerBrowsePager { query.fetchPage(repo, it) }
                pager.reload()
                pager.loadMore()
                assertEquals(33, pager.state.value.items.size)
                assertEquals(33, pager.state.value.totalCount)
                assertFalse(pager.state.value.hasMore)
                assertEquals(listOf(0, 20), offsets.filter { it.first == library }.map { it.second })
            }
        }
    }

    /** 无效条目和重复海报不改变服务端偏移，避免 300 项等大库被可见数量截断。 */
    @Test fun mediaLibraryOffsetsUseRawResponseRows() = runBlocking {
        ApiFixture().use { api ->
            val offsets = CopyOnWriteArrayList<Int>()
            api.route = { exchange ->
                val query = okhttp3.HttpUrl.Builder().scheme("http").host("127.0.0.1")
                    .encodedQuery(exchange.requestURI.rawQuery).build()
                val start = query.queryParameter("start_index")!!.toInt()
                offsets += start
                val rows = if (start == 0) """{"title":"无编号条目"},{"item_id":"one"},{"item_id":"one"}"""
                    else """{"item_id":"two"}"""
                exchange.reply(200, """{"items":[$rows],"total_count":4,"has_more":${start == 0}}""")
            }
            val repo = repository(); api.login(repo, "a")
            val query = MediaServerLibraryQuery("Home", "movies", "电影")
            val pager = MediaServerBrowsePager { query.fetchPage(repo, it) }
            pager.reload()
            assertEquals(3, pager.state.value.nextStartIndex)
            pager.loadMore()
            assertEquals(listOf(0, 3), offsets.toList())
            assertEquals(listOf("one", "two"), pager.state.value.items.map { it.itemId })
            assertFalse(pager.state.value.hasMore)
        }
    }

    /** 浏览海报保留整剧和单季的真实计数，矛盾标记数字优先；刷新不借用其他服务器或用户的数据。 */
    @Test fun browseWatchCountsRemainScopedAndRefreshable() = runBlocking {
        ApiFixture().use { api ->
            var remaining = 8
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/mediaserver/browse")) {
                    val other = exchange.requestURI.rawQuery.orEmpty().contains("server=Other")
                    val count = if (other) 3 else if (api.account == 9) 2 else remaining
                    exchange.reply(200, """{"data":{"items":[
                        {"item_id":"series","title":"Series","item_type":"Series","played":true,"unplayed_count":$count,"child_count":99},
                        {"item_id":"season","title":"Season","item_type":"Season","played":false,"unplayed_count":3},
                        {"item_id":"done","title":"Done","item_type":"Season","played":true,"unplayed_count":0},
                        {"item_id":"unknown","title":"Unknown","item_type":"Series","child_count":20},
                        {"item_id":"zero","title":"Zero","item_type":"Series","unplayed_count":0},
                        {"item_id":"invalid","title":"Invalid","item_type":"Series","unplayed_count":-1},
                        {"item_id":"movie","title":"Movie","item_type":"Movie","played":true,"unplayed_count":8},
                        {"item_id":"text-count","title":"Invalid count","item_type":"Series","unplayed_count":"8"},
                        {"item_id":"text-played","title":"Invalid played","item_type":"Series","played":"true"}
                    ],"total_count":9,"has_more":false}}""")
                } else exchange.reply(404, "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val first = repo.fetchMediaServerBrowse("Home", libraryId = "tv").items
            assertEquals(9, first.size)
            assertEquals(8, first[0].unplayedEpisodeCount)
            assertFalse(first[0].showsWatchedBadge)
            assertEquals(3, first[1].unplayedEpisodeCount)
            assertTrue(first[2].showsWatchedBadge)
            for (item in first.slice(3..5)) {
                assertFalse(item.showsWatchedBadge)
            }
            assertNull(first[3].unplayedEpisodeCount)
            assertNull(first[5].unplayedCount)
            assertNull(first[6].unplayedEpisodeCount)
            assertTrue(first[6].showsWatchedBadge)
            assertNull(first[7].unplayedCount)
            assertFalse(first[8].playedKnown)
            assertFalse(first[8].showsWatchedBadge)
            remaining = 7
            assertEquals(7, repo.fetchMediaServerBrowse("Home").items.first().unplayedEpisodeCount)
            assertEquals(3, repo.fetchMediaServerBrowse("Other").items.first().unplayedEpisodeCount)
            api.login(repo, "a", account = 9)
            assertEquals(2, repo.fetchMediaServerBrowse("Home").items.first().unplayedEpisodeCount)
            api.route = { it.reply(503, "{}") }
            assertTrue(repo.fetchMediaServerBrowse("Home").items.isEmpty())
        }
    }

    /** 取消已播放的 data=false 必须视为确认成功，错误回执和权限错误不能假成功。 */
    @Test fun explicitPlayedStateRequiresMatchingReceipt() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "watched")
            var played = true
            var body = ""
            api.route = { exchange ->
                assertTrue(exchange.requestURI.path.endsWith("/mediaserver/played"))
                body = exchange.requestBody.reader().readText()
                exchange.reply(200, """{"success":true,"data":$played}""")
            }
            assertTrue(repo.setMediaServerPlayed("Home", "ep-1", true).isSuccess)
            assertTrue(body.contains("\"played\":true"))
            played = false
            assertTrue(repo.setMediaServerPlayed("Home", "ep-1", false).isSuccess)
            assertTrue(body.contains("\"played\":false"))
            assertTrue(body.contains("\"item_id\":\"ep-1\""))
            api.route = { it.reply(200, """{"success":false,"data":false}""") }
            assertTrue(repo.setMediaServerPlayed("Home", "ep-1", false).isFailure)
            api.route = { it.reply(200, """{"success":true,"data":true}""") }
            assertTrue(repo.setMediaServerPlayed("Home", "ep-1", false).isFailure)
            for (receipt in listOf("""{"success":true,"data":"false"}""", """{"success":"true","data":false}""")) {
                api.route = { it.reply(200, receipt) }
                assertTrue(repo.setMediaServerPlayed("Home", "ep-1", false).isFailure)
            }
            api.route = { it.reply(403, """{"detail":"请先绑定有效的媒体服务器账号"}""") }
            assertTrue(repo.setMediaServerPlayed("Home", "ep-1", true).isFailure)
        }
    }

    /** 删除媒体服务器条目必须校验 `POST /mediaserver/delete` 确认回执，并透传服务端拒绝原因。 */
    @Test fun deleteMediaServerItemRequiresConfirmedReceipt() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "deleter")
            var body = ""
            api.route = { exchange ->
                assertTrue(exchange.requestURI.path.endsWith("/mediaserver/delete"))
                body = exchange.requestBody.reader().readText()
                exchange.reply(200, """{"success":true,"data":true}""")
            }
            assertTrue(repo.deleteMediaServerItem("Home", "item-42").isSuccess)
            assertTrue(body.contains("\"server\":\"Home\""))
            assertTrue(body.contains("\"item_id\":\"item-42\""))

            api.route = { it.reply(200, """{"success":true,"data":false}""") }
            assertTrue(repo.deleteMediaServerItem("Home", "item-42").isFailure)

            api.route = { it.reply(403, """{"detail":"媒体服务器拒绝删除，请检查账号删除权限或服务器设置"}""") }
            val denied = repo.deleteMediaServerItem("Home", "item-42")
            assertTrue(denied.isFailure)
            assertEquals("媒体服务器拒绝删除，请检查账号删除权限或服务器设置", denied.exceptionOrNull()?.message)
        }
    }

    /** 真实详情 HTTP 响应解析各段独立 ID、媒体源、时长；字段缺失时兼容旧后端。 */
    @Test fun mediaServerDetailDecodesMultipartAndLegacyResponses() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "parts")
            api.route = { exchange ->
                exchange.reply(200, """{"success":true,"data":{"item_id":"movie","part_count":2,"parts":[
                    {"item_id":"cd1","index":1,"name":"首段","duration_ms":60000,"media_source_id":"source1"},
                    {"item_id":"cd2","index":2,"name":"后段","duration_ms":90000,"media_source_id":"source2"}]}}""")
            }
            val detail = repo.fetchMediaServerItemDetail("movie", "Home", enrichMetadata = false)!!
            assertEquals(2, detail.partCount)
            assertEquals(listOf("cd1", "cd2"), detail.parts.map { it.itemId })
            assertEquals(listOf("source1", "source2"), detail.parts.map { it.mediaSourceId })
            assertEquals(listOf(60_000L, 90_000L), detail.parts.map { it.durationMs })
            api.route = { it.reply(200, """{"item_id":"movie"}""") }
            val old = repo.fetchMediaServerItemDetail("movie", "Home", enrichMetadata = false)!!
            assertNull(old.partCount)
            assertTrue(old.parts.isEmpty())
        }
    }

    /** 分集可先显示媒体库数据，随后从父剧集继承编号再补全外部资料，全程只查一次原条目。 */
    @Test fun mediaServerEpisodeEnrichesAnAlreadyLoadedDetail() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "progressive-detail")
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                val endpoint = exchange.requestURI.path.substringAfter("/api/v1/")
                val query = exchange.requestURI.query.orEmpty()
                when {
                    endpoint == "mediaserver/detail" && "itemid=episode" in query -> {
                        requests += "episode"
                        exchange.reply(200, """{"item_id":"episode","server":"Jellyfin","server_type":"jellyfin",
                            "item_type":"Episode","media_type":"电视剧","series_id":"series","title":"第一集",
                            "favorite":true,"resume_position_ms":5000}""")
                    }
                    endpoint == "mediaserver/detail" && "itemid=series" in query -> {
                        requests += "series"
                        exchange.reply(200, """{"item_id":"series","server":"Jellyfin","server_type":"jellyfin",
                            "item_type":"Series","media_type":"电视剧","tmdb_id":4242,"genres":["剧情"]}""")
                    }
                    endpoint == "media/4242" -> {
                        requests += "metadata"
                        assertTrue("type_name=电视剧" in query)
                        exchange.reply(200, """{"imdb_id":"tt1234567","douban_id":"7654321",
                            "logo_path":"https://example.com/logo.png"}""")
                    }
                    else -> exchange.reply(404, "{}")
                }
            }

            val owner = repo.captureGlobalSearchSession()
            val base = repo.fetchMediaServerItemDetail("episode", "Jellyfin", enrichMetadata = false)!!
            assertEquals(listOf("episode"), requests.toList())
            assertNull(base.tmdbId)
            val enriched = repo.enrichMediaServerItemDetail(base, "Jellyfin", owner)
            assertEquals(listOf("episode", "series", "metadata"), requests.toList())
            assertEquals("4242", enriched.tmdbId)
            assertEquals("tt1234567", enriched.imdbId)
            assertEquals("7654321", enriched.doubanId)
            assertTrue(!enriched.logoUrl.isNullOrBlank())
            assertEquals(listOf("剧情"), enriched.genres)
            assertEquals(base.title, enriched.title)
            assertEquals(base.favorite, enriched.favorite)
            assertEquals(base.resumePositionMs, enriched.resumePositionMs)

            repo.logout()
            api.login(repo, "next-session")
            requests.clear()
            assertEquals(base, repo.enrichMediaServerItemDetail(base, "Jellyfin", owner))
            assertTrue(requests.isEmpty())
        }
    }

    /** 继续观看单集入口补全同季分集队列并命中当前集索引；电影与单集季不返回队列。 */
    @Test fun continueWatchingSiblingEpisodesResolveSeasonQueueForEpisodesOnly() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "continue-queue")
            var seasonRequests = 0
            api.route = { exchange ->
                val path = exchange.requestURI.path
                val query = exchange.requestURI.rawQuery.orEmpty()
                when {
                    path.endsWith("/mediaserver/detail") && query.contains("itemid=ep-2") -> exchange.reply(
                        200,
                        """{"item_id":"ep-2","server":"Home","server_type":"emby","item_type":"Episode","media_type":"电视剧","title":"第二集","series_id":"series-9","series_name":"测试剧","season_id":"season-1","season_number":1,"episode_number":2}""",
                    )
                    path.endsWith("/mediaserver/detail") && query.contains("itemid=movie-1") -> exchange.reply(
                        200,
                        """{"item_id":"movie-1","server":"Home","server_type":"emby","item_type":"Movie","media_type":"电影","title":"测试电影"}""",
                    )
                    path.endsWith("/mediaserver/detail") && query.contains("itemid=solo-ep") -> exchange.reply(
                        200,
                        """{"item_id":"solo-ep","server":"Home","server_type":"emby","item_type":"Episode","media_type":"电视剧","title":"仅一集","series_id":"series-solo","season_id":"season-solo","season_number":1,"episode_number":1}""",
                    )
                    path.endsWith("/mediaserver/season-episodes") && query.contains("itemid=series-9") -> {
                        seasonRequests++
                        exchange.reply(
                            200,
                            """[
                                {"item_id":"ep-1","server":"Home","item_type":"Episode","title":"第一集","season_number":1,"episode_number":1},
                                {"item_id":"ep-2","server":"Home","item_type":"Episode","title":"第二集","season_number":1,"episode_number":2},
                                {"item_id":"ep-3","server":"Home","item_type":"Episode","title":"第三集","season_number":1,"episode_number":3}
                            ]""",
                        )
                    }
                    path.endsWith("/mediaserver/season-episodes") && query.contains("itemid=series-solo") -> {
                        seasonRequests++
                        exchange.reply(
                            200,
                            """[{"item_id":"solo-ep","server":"Home","item_type":"Episode","title":"仅一集","season_number":1,"episode_number":1}]""",
                        )
                    }
                    else -> exchange.reply(404, "{}")
                }
            }

            val resolved = repo.fetchSiblingEpisodesForPlayback("ep-2", "Home")
            assertNotNull(resolved)
            assertEquals("series-9", resolved!!.first.seriesId)
            assertEquals(3, resolved.second.size)
            assertEquals(1, resolved.third)
            assertEquals(1, seasonRequests)

            assertEquals(null, repo.fetchSiblingEpisodesForPlayback("movie-1", "Home"))
            assertEquals(1, seasonRequests)

            assertEquals(null, repo.fetchSiblingEpisodesForPlayback("solo-ep", "Home"))
            assertEquals(2, seasonRequests)
        }
    }

    /** 触发单条订阅搜索须调用 `POST /api/v1/subscribe/search/{id}` 并区分新排程、进行中与业务失败提示。 */
    @Test fun searchSubscriptionTriggersSingleSubscribeSearchAndReportsStatus() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "sub-search")
            var mode = "scheduled"
            api.route = { exchange ->
                assertEquals("POST", exchange.requestMethod)
                assertTrue(exchange.requestURI.path.endsWith("/subscribe/search/88"))
                when (mode) {
                    "scheduled" -> exchange.reply(
                        200,
                        """{"success":true,"message":"已安排搜索，很快开始","data":{"queued_count":1,"ongoing_count":0,"single":true}}""",
                    )
                    "running" -> exchange.reply(
                        200,
                        """{"success":true,"message":"这个订阅已经在搜索中，请稍候","data":{"queued_count":0,"ongoing_count":1,"single":true}}""",
                    )
                    else -> exchange.reply(
                        200,
                        """{"success":false,"message":"订阅不存在"}""",
                    )
                }
            }

            val (ok1, msg1) = repo.searchSubscription(88, "三体")
            assertTrue(ok1)
            assertEquals("三体 已安排搜索，很快开始", msg1)

            mode = "running"
            val (ok2, msg2) = repo.searchSubscription(88, "三体")
            assertTrue(ok2)
            assertEquals("三体 已经在搜索中，请稍候", msg2)

            mode = "missing"
            val (ok3, msg3) = repo.searchSubscription(88, "三体")
            assertEquals(false, ok3)
            assertEquals("订阅不存在", msg3)
        }
    }

    /** 授权接口按实例限定管理员，校验浏览器地址并验证撤销回执。 */
    @Test fun gitHubAuthorizationUsesAdminInstanceAndOfficialVerificationPage() = runBlocking {
        ApiFixture().use { api ->
            var verificationPage = GitHubDeviceCode.VERIFICATION_PAGE
            var fetchCount = 0
            api.route = { exchange ->
                if (!exchange.requestURI.path.startsWith("/a/api/v1/github/auth/")) {
                    exchange.reply(404, "{}")
                } else {
                    fetchCount++
                    when (exchange.requestURI.path.substringAfterLast('/')) {
                        "status" -> exchange.reply(200, """{"success":true,"data":{"configured":false}}""")
                        "start" -> exchange.reply(200, """{"success":true,"data":{"session_id":"case-device","verification_uri":"$verificationPage","user_code":"TEST-CODE","expires_in":900,"interval_seconds":5}}""")
                        "poll" -> {
                            assertEquals("""{"session_id":"case-device"}""", exchange.requestBody.bufferedReader().readText())
                            exchange.reply(200, """{"success":true,"data":{"state":"slow_down","retry_after":17}}""")
                        }
                        "manual" -> {
                            assertEquals("""{"token":"synthetic-input"}""", exchange.requestBody.bufferedReader().readText())
                            exchange.reply(200, """{"success":true,"data":{"configured":true,"login":"fixture"}}""")
                        }
                        "token" -> {
                            assertEquals("DELETE", exchange.requestMethod)
                            exchange.reply(200, """{"success":true,"data":null}""")
                        }
                    }
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            assertFalse(repo.gitHubTokenStatus(owner).configured)
            val code = repo.startGitHubDeviceAuthorization(owner)
            assertEquals("TEST-CODE", code.userCode)
            assertEquals(17, repo.pollGitHubDeviceAuthorization(owner, code.sessionId).retryAfter)
            assertEquals("fixture", repo.saveGitHubToken(owner, " synthetic-input ").login)
            repo.disconnectGitHubAuthorization(owner)
            verificationPage = "https://example.test/"
            assertTrue(runCatching { repo.startGitHubDeviceAuthorization(owner) }.isFailure)

            api.superuser = false
            api.login(repo, "b", account = 8)
            assertTrue(runCatching { repo.gitHubTokenStatus(owner) }.isFailure)
            assertTrue(runCatching { repo.gitHubTokenStatus(repo.captureGlobalSearchSession()) }.isFailure)
            assertEquals(6, fetchCount)
        }
    }

    /** 新旧存储目录都走公开脱敏选项，保留顺序、大小写身份和动态提供方。 */
    @Test fun storageOptionsUsePublicCatalogAndPreserveLegacyFirstMatch() = runBlocking {
        ApiFixture().use { api ->
            var payload = """[{"id":"account-SMB-a","type":"smb","name":"家庭"},{"id":"account-SMB-A","type":"smb","name":"工作"},{"id":"plugin-a","type":"dynamic","name":"插件"}]"""
            val paths = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                paths += exchange.requestURI.path
                if (exchange.requestURI.path.endsWith("/storage/options")) {
                    assertEquals("GET", exchange.requestMethod)
                    assertNotNull(exchange.requestHeaders.keys.firstOrNull { it.equals("Authorization", true) })
                    exchange.reply(200, payload)
                } else exchange.reply(403, "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val current = repo.fetchStorages()
            assertEquals(listOf("account-SMB-a", "account-SMB-A", "plugin-a"), current.map { it.reference })
            assertEquals("account-SMB-a", StorageIdentity.resolve(current, "smb"))
            assertEquals("工作", StorageIdentity.find(current, "account-SMB-A")?.name)
            payload = """{"success":true,"data":[{"type":"smb","name":"旧 SMB"},{"type":"local","name":"本地"}]}"""
            val old = repo.fetchStorages()
            assertEquals(listOf("smb", "local"), old.map { it.reference })
            assertEquals("smb", StorageIdentity.resolve(old, "smb"))
            assertEquals(2, paths.size)
            assertTrue(paths.all { it.endsWith("/storage/options") })
        }
    }

    /** 真实 HTTP 浏览与手动整理完整转发同路径账号的原始 fileid、扩展数据和大整数。 */
    @Test fun storageFilesKeepRemoteIdentityThroughBrowseAndTransfer() = runBlocking {
        ApiFixture().use { api ->
            val bodies = CopyOnWriteArrayList<kotlinx.serialization.json.JsonObject>()
            api.route = { exchange ->
                val body = kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                bodies += body
                when {
                    exchange.requestURI.path.endsWith("/storage/list") -> {
                        assertEquals("POST", exchange.requestMethod)
                        val storage = body["storage"]!!.jsonPrimitive.content
                        exchange.reply(200, """[{"storage":"$storage","type":"dir","path":"/media/","name":"media","fileid":"same-folder","parent_fileid":"root","size":9007199254740993,"drive_id":"$storage-drive","extra":{"keep":true}}]""")
                    }
                    exchange.requestURI.path.endsWith("/transfer/manual") -> exchange.reply(200, """{"success":true,"message":"accepted"}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val a = repo.fetchFiles("account-SMB-a").single()
            val b = repo.fetchFiles("account-SMB-A").single()
            assertEquals(9007199254740993L, a.size)
            assertEquals("same-folder", a.fileId)
            assertEquals("root", b.parentFileId)
            repo.fetchFiles("account-SMB-A", b.path, b)
            assertEquals(b.requestPayload(), bodies[2])
            assertEquals("account-SMB-A-drive", bodies[2]["drive_id"]?.jsonPrimitive?.content)
            val transfer = kotlinx.serialization.json.JsonObject(mapOf("fileitem" to a.requestPayload(), "target_storage" to kotlinx.serialization.json.JsonPrimitive("account-SMB-A")))
            assertTrue(repo.executeManualTransfer(transfer.toString(), preview = true, background = false).first)
            assertEquals(a.requestPayload(), bodies[3]["fileitem"])
            assertEquals("account-SMB-a-drive", bodies[3]["fileitem"]?.jsonObject?.get("drive_id")?.jsonPrimitive?.content)
            assertEquals("9007199254740993", bodies[3]["fileitem"]?.jsonObject?.get("size")?.jsonPrimitive?.content)
        }
    }

    /** 整理预览保留逐项失败，HTTP 失败或畸形回执不能当成已提交。 */
    @Test fun manualTransferReportsMixedPreviewAndRejectsFailedResponse() = runBlocking {
        ApiFixture().use { api ->
            var status = 200
            var payload = """{"success":true,"data":{"items":[{"source":"/ok","target":"/target","success":true},{"source":"/failed","success":false,"message":"source unavailable"}]}}"""
            api.route = { exchange ->
                assertTrue(exchange.requestURI.path.endsWith("/transfer/manual"))
                assertEquals("background=false", exchange.requestURI.query)
                exchange.reply(status, payload)
            }
            val repo = repository()
            api.login(repo, "a")
            val (ok, message, rows) = repo.executeManualTransfer("{}", preview = true, background = true)
            assertTrue(ok)
            assertEquals("", message)
            assertEquals(listOf(true, false), rows.map { it.success })
            assertEquals("source unavailable", rows.last().message)
            status = 500
            assertFalse(repo.executeManualTransfer("{}", preview = true, background = true).first)
            status = 200
            payload = "invalid json"
            assertFalse(repo.executeManualTransfer("{}", preview = true, background = true).first)
        }
    }

    /** 实例能力取交集，同品牌大小写不同的账号也不允许跨账号链接。 */
    @Test fun directoryTransferModesRequireBothInstancesAndCurrentOwner() = runBlocking {
        ApiFixture().use { api ->
            val requests = mutableListOf<String>()
            api.route = { ex ->
                assertTrue(ex.requestURI.path.endsWith("/storage/manage"))
                val body = kotlinx.serialization.json.Json.parseToJsonElement(ex.requestBody.bufferedReader().readText()).jsonObject
                assertEquals("support_transtype", body["action"]?.jsonPrimitive?.content)
                val target = body.getValue("target").jsonPrimitive.content
                requests += target
                val modes = when (target) {
                    "SMB.A" -> """{"copy":"复制","link":"硬链接","move":"移动"}"""
                    "SMB.a" -> """{"copy":"复制","link":"硬链接"}"""
                    "empty" -> "{}"
                    else -> """{"link":false}"""
                }
                ex.reply(200, """{"success":true,"data":{"transtype":$modes}}""")
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            assertEquals(setOf("", "copy", "link", "move"), repo.directoryTransfers(owner, "SMB.A", "SMB.A").getOrThrow().keys)
            assertEquals(listOf("SMB.A"), requests)
            assertEquals(setOf("", "copy"), repo.directoryTransfers(owner, "SMB.A", "SMB.a").getOrThrow().keys)
            assertEquals(setOf(""), repo.directoryTransfers(owner, "SMB.A", "empty").getOrThrow().keys)
            assertTrue(repo.directoryTransfers(owner, "bad", "bad").isFailure)
            api.login(repo, "b")
            assertTrue(repo.directoryTransfers(owner, "SMB.A", "SMB.a").isFailure)
            assertEquals(6, requests.size)
        }
    }

    /** 分类按稳定 ID 与完整路径迁移，失效目录、损坏读取、跨实例和未确认写入不能被判成成功。 */
    @Test fun directoryCategoryMigratesOnlyUniquePathsAndChecksReadback() = runBlocking {
        ApiFixture().use { api ->
            val category = """{"id":"Movie.A","name":"院线","media_type":"电影","enabled":true,"path":["华语","院线"]}"""
            var catalog = category
            val original = """[{"name":"电影","media_type":"电影","media_category":"华语/院线","extension":42}]"""
            var current = original
            var accept = false
            var writes = 0
            api.route = { ex ->
                when {
                    ex.requestURI.path.endsWith("/media/classification/policy") ->
                        ex.reply(200, """{"success":true,"data":{"schema_version":2,"categories":[$catalog]}}""")
                    ex.requestMethod == "POST" -> {
                        writes++
                        val body = ex.requestBody.bufferedReader().readText()
                        if (accept) current = body
                        ex.reply(200, """{"success":true}""")
                    }
                    else -> ex.reply(200, """{"success":true,"data":{"value":$current}}""")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.captureGlobalSearchSession()
            val old = repo.readAdminDirectories(owner).getOrThrow().single()
            catalog = category + "," + category.replace("Movie.A", "Movie.B")
            assertFalse(repo.saveDirectory(old, old.name, owner))
            catalog = category + "," + category
            assertTrue(repo.directoryCategories(owner).isFailure)
            catalog = category
            assertFalse(repo.saveDirectory(old.copy(mediaCategoryId = "missing"), old.name, owner))
            assertFalse(repo.saveDirectory(old.copy(mediaType = "电视剧"), old.name, owner))
            current = original.replace("42", "43")
            assertFalse(repo.deleteDirectory(old, owner))
            assertFalse(repo.saveDirectory(old, old.name, owner))
            current = "[{}]"
            assertFalse(repo.saveDirectory(DirectoryConfigDto(name = "新增"), null, owner))
            assertEquals(0, writes)
            current = original
            assertFalse(repo.saveDirectory(old, old.name, owner))
            accept = true
            assertTrue(repo.saveDirectory(old, old.name, owner))
            val migrated = repo.readAdminDirectories(owner).getOrThrow().single()
            assertEquals("Movie.A", migrated.mediaCategoryId)
            val cleared = migrated.copy(mediaType = "电视剧", mediaCategoryId = "", mediaCategory = "",
                monitorMode = "compatibility", overwriteMode = "latest", downloadCategoryFolder = true)
            assertTrue(repo.saveDirectory(cleared, old.name, owner))
            val read = repo.readAdminDirectories(owner).getOrThrow().single()
            assertEquals("", read.mediaCategoryId)
            assertEquals("", read.mediaCategory)
            assertEquals("compatibility", read.monitorMode)
            assertTrue(read.downloadCategoryFolder)
            assertEquals("latest", read.overwriteMode)
            api.login(repo, "b")
            assertFalse(repo.deleteDirectory(read, owner))
            assertEquals(3, writes)
        }
    }

    /** 编辑旧目录仅写入选定 ID，保留其扩展项和其他目录的原始内容。 */
    @Test fun storageDirectoryEditsPreserveUnknownFieldsAndSiblingRecords() = runBlocking {
        ApiFixture().use { api ->
            val original = """[{"name":"旧目录","storage":"smb","library_storage":"smb","download_path":"/same","library_path":"/media","transfer_type":"copy","unknown":{"keep":true}},{"name":"其他目录","storage":"unknown-provider","extra":9007199254740993}]"""
            var saved = ""
            api.route = { exchange ->
                assertTrue(exchange.requestURI.path.endsWith("/system/setting/Directories"))
                if (exchange.requestMethod == "POST") {
                    saved = exchange.requestBody.bufferedReader().readText()
                    exchange.reply(200, """{"success":true}""")
                } else exchange.reply(200, """{"success":true,"data":{"value":${saved.ifEmpty { original }}}}""")
            }
            val repo = repository(); api.login(repo, "a")
            val old = repo.fetchDirectories().first()
            assertTrue(repo.saveDirectory(old.copy(storage = "account-SMB-A", libraryStorage = "account-SMB-a"), originalName = old.name, owner = repo.captureGlobalSearchSession()))
            val before = kotlinx.serialization.json.Json.parseToJsonElement(original) as kotlinx.serialization.json.JsonArray
            val after = kotlinx.serialization.json.Json.parseToJsonElement(saved) as kotlinx.serialization.json.JsonArray
            assertEquals(before[1], after[1])
            assertEquals(before[0].jsonObject["unknown"], after[0].jsonObject["unknown"])
            assertEquals("account-SMB-A", after[0].jsonObject["storage"]?.jsonPrimitive?.content)
            assertEquals("account-SMB-a", after[0].jsonObject["library_storage"]?.jsonPrimitive?.content)
        }
    }

    /** 原生各播放入口共用的实际方法先固定旧类型首项，明确 ID 大小写及未知引用不回落。 */
    @Test fun storagePlaybackFreezesTheCatalogBeforeTicketOrStrmDownload() = runBlocking {
        ApiFixture().use { api ->
            val bodies = CopyOnWriteArrayList<Pair<String, kotlinx.serialization.json.JsonObject>>()
            var options = """[{"id":"account-SMB-a","type":"smb","name":"家庭"},{"id":"account-SMB-A","type":"smb","name":"工作"}]"""
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/storage/options") -> exchange.reply(200, options)
                    exchange.requestURI.path.endsWith("/storage/download") || exchange.requestURI.path.endsWith("/mediaserver/stream-ticket") -> {
                        val body = kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                        bodies += exchange.requestURI.path to body
                        options = """[{"id":"account-SMB-A","type":"smb","name":"工作"},{"id":"account-SMB-a","type":"smb","name":"家庭"}]"""
                        val identity = (body["file"]?.jsonObject ?: body)["storage"]?.jsonPrimitive?.content
                        if (identity == "deleted-ID") exchange.reply(422, "{}")
                        else if (exchange.requestURI.path.endsWith("/storage/download")) exchange.reply(200, "https://synthetic.invalid/video.mp4")
                        else exchange.reply(404, "{}")
                    }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val directory = java.nio.file.Files.createTempDirectory("storage-playback-").toFile()
            try {
                for ((reference, expected) in listOf("smb" to "account-SMB-a", "account-SMB-A" to "account-SMB-A", "deleted-ID" to "deleted-ID")) {
                    options = """[{"id":"account-SMB-a","type":"smb","name":"家庭"},{"id":"account-SMB-A","type":"smb","name":"工作"}]"""
                    val destination = java.io.File(directory, "${java.util.UUID.randomUUID()}.strm")
                    val resolved = repo.resolveStoragePlayback(reference, "/same.strm", destination)
                    assertEquals(expected, bodies.last().second["storage"]?.jsonPrimitive?.content)
                    if (reference == "deleted-ID") assertNull(resolved) else assertEquals("https://synthetic.invalid/video.mp4", resolved?.url)
                    assertFalse(destination.exists())
                }
                options = """[{"id":"account-SMB-a","type":"smb","name":"家庭"}]"""
                assertNull(repo.resolveStoragePlayback("smb", "/same.mkv", java.io.File(directory, "never-media.mkv")))
                assertTrue(bodies.last().first.endsWith("/stream-ticket"))
                assertEquals("account-SMB-a", bodies.last().second["file"]?.jsonObject?.get("storage")?.jsonPrimitive?.content)
                options = "[]"
                val before = bodies.size
                assertNull(repo.resolveStoragePlayback("smb", "/same.strm", java.io.File(directory, "never.strm")))
                assertEquals(before, bodies.size)
            } finally {
                directory.deleteRecursively()
            }
        }
    }

    /** 实例选项迟到时若 MoviePilot 服务会话已切换，不在新服务继续发送原存储请求。 */
    @Test fun storagePlaybackRejectsCatalogFromAReplacedSession() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val sideEffects = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/storage/options")) {
                    entered.countDown()
                    check(release.await(5, TimeUnit.SECONDS))
                    exchange.reply(200, """[{"id":"account-SMB-a","type":"smb","name":"家庭"}]""")
                } else {
                    sideEffects += exchange.requestURI.path
                    exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val pending = async(kotlinx.coroutines.Dispatchers.Default) {
                repo.resolveStoragePlayback("smb", "/same.strm", java.io.File(System.getProperty("java.io.tmpdir"), "unused-${java.util.UUID.randomUUID()}.strm"))
            }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                repo.logout(); api.login(repo, "b")
            } finally {
                release.countDown()
            }
            assertNull(pending.await())
            assertTrue(sideEffects.isEmpty())
        }
    }

    /** 实际下载接口完整提交两个账号的同路径预设，不能退化为相同裸路径。 */
    @Test fun downloadPresetsSubmitTheExactInstanceUri() = runBlocking {
        ApiFixture().use { api ->
            val bodies = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                assertTrue(exchange.requestURI.path.endsWith("/download/add"))
                bodies += kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject["save_path"]!!.jsonPrimitive.content
                exchange.reply(200, """{"success":true}""")
            }
            val repo = repository(); api.login(repo, "a")
            val catalog = listOf(StorageConfigDto("家庭", "smb", "account-SMB-a"), StorageConfigDto("工作", "smb", "account-SMB-A"))
            for (storage in catalog) {
                assertTrue(repo.addDownload(ResourceItemDto(), savePath = StorageIdentity.directoryUri(catalog, storage.reference, "/same")).first)
            }
            assertEquals(listOf("account-SMB-a:/same", "account-SMB-A:/same"), bodies.toList())
        }
    }

    /** 播放清单必须保留后端下发的章节缩略图地址，并按开始时间排序后交给播放器。 */
    @Test fun videoStreamInfoKeepsChapterThumbnailUrls() = runBlocking {
        ApiFixture().use { api ->
            val imageBase = "${api.base}/a/api/v1/mediaserver/chapter-image?itemid=10830"
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/mediaserver/stream-info")) {
                    exchange.reply(200, """{"success":true,"data":{
                        "item_id":"10830","server":"服务器1","server_type":"emby",
                        "content_url":"${api.base}/a/api/v1/mediaserver/stream/10830",
                        "duration_ms":1500000,
                        "chapters":[
                            {"start_ms":300000,"title":"章节 2","image_url":"$imageBase&index=1"},
                            {"start_ms":0,"title":"章节 1","image_url":"$imageBase&index=0"},
                            {"start_ms":600000,"title":"章节 3"}
                        ]}}""")
                } else exchange.reply(404, "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val manifest = repo.fetchVideoStreamInfo("10830")
            assertNotNull(manifest)
            assertEquals(listOf(0L, 300000L, 600000L), manifest!!.chapters.map { it.startMs })
            assertEquals(
                listOf("$imageBase&index=0", "$imageBase&index=1", null),
                manifest.chapters.map { it.imageUrl },
            )
        }
    }

    /** `/system/global/user` 的 `APP_RESOURCE_SEARCH_ENABLE` 严格向后兼容默认开启，并在登出/清缓存或切换服务器时重置为 true。 */
    @Test fun globalUserResourceSearchPolicyParsesCompatiblyAndResetsOnClear() = runBlocking {
        ApiFixture().use { api ->
            var payload = """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":true}}"""
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/system/global/user")) {
                    exchange.reply(200, payload)
                } else {
                    exchange.reply(404, "{}")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            assertTrue(repo.resourceSearchEnabled.value)

            val cases = listOf(
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":true}}""" to true,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":false}}""" to false,
                """{"success":true,"data":{}}""" to true,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":null}}""" to true,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":"false"}}""" to false,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":"FALSE"}}""" to false,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":"0"}}""" to false,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":"no"}}""" to false,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":"OFF"}}""" to false,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":0}}""" to false,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":1}}""" to true,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":""}}""" to true,
                """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":"unexpected"}}""" to true,
            )
            for ((body, expected) in cases) {
                payload = body
                val policy = repo.fetchGlobalAgentPolicy()
                assertNotNull(policy)
                assertEquals("解析失败: $body", expected, policy!!.resourceSearchEnabled)
                assertEquals("状态流未同步: $body", expected, repo.resourceSearchEnabled.value)
            }

            // hydrateAuthenticatedSession 也会同步读取 APP_RESOURCE_SEARCH_ENABLE
            payload = """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":false}}"""
            repo.hydrateAuthenticatedSession()
            assertFalse(repo.resourceSearchEnabled.value)

            // clearSessionCaches 必须重置为 true，避免旧实例的 false 泄漏
            repo.clearSessionCaches()
            assertTrue(repo.resourceSearchEnabled.value)
        }
    }

    /** 插件新菜单以运行实例读能力/摘要，以源 ID 读实例清单/恢复项；仅请求摘要而非存储原值。 */
    @Test fun pluginMenuReadsRealBackendContractsAndMetadata() = runBlocking {
        ApiFixture().use { api ->
            val paths = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                val path = exchange.requestURI.path
                paths += path
                when {
                    path.endsWith("/plugin/") -> exchange.reply(200, """[
                      {"id":"Demo","plugin_name":"源插件","installed":true,"author_url":"https://example.invalid/author",
                       "runtime_status":"active","is_enabled":true,"release":true},
                      {"id":"Demo_Copy","source_plugin_id":"Demo","is_instance":true,"instance_mode":"virtual",
                       "plugin_name":"我的分身","is_default_target":true,"is_enabled":false,"runtime_status":"ready",
                       "runtime_message":"等待加载","log_level_effective":"DEBUG"}]""")
                    path.endsWith("/runtime/capabilities") -> {
                        val query = okhttp3.HttpUrl.Builder().scheme("http").host("127.0.0.1")
                            .encodedQuery(exchange.requestURI.rawQuery).build()
                        assertEquals("Demo_Copy", query.queryParameter("plugin_id"))
                        exchange.reply(200, """{"success":true,"data":{"commands":[{"cmd":"/check","plugin_id":"Demo_Copy"}],"actions":[],"services":[]}}""")
                    }
                    path.endsWith("/runtime/Demo_Copy/data/summary") -> exchange.reply(200,
                        """{"success":true,"data":{"plugin_id":"Demo_Copy","count":1,"total_chars":8,"keys":[],"keys_truncated":false}}""")
                    path.endsWith("/loglevel/Demo") -> exchange.reply(200, """{"success":true,"data":{"plugin_id":"Demo","instances":[
                      {"instance_id":"Demo","effective_level":"INFO"},{"instance_id":"demo_copy","configured_level":"DEBUG","effective_level":"DEBUG"}]}}""")
                    path.endsWith("/clone/Demo/restorable") -> exchange.reply(200,
                        """[{"instance_id":"Demo_Old","suffix":"Old","plugin_name":"旧分身","has_config":true}]""")
                    path.endsWith("/history/Demo") -> exchange.reply(200,
                        """{"id":"Demo","plugin_name":"源插件","plugin_version":"2.0","history":{"2.0":"改进实例"}}""")
                    path.endsWith("/readme/Demo") -> exchange.reply(200, """{"url":"https://example.invalid/readme"}""")
                    path.endsWith("/releases/Demo") -> exchange.reply(200,
                        """{"release_supported":true,"latest_version":"2.0","current_version":"1.0","items":[]}""")
                    path.endsWith("/plugin/remotes") -> exchange.reply(200, "[]")
                    path.endsWith("/plugin/statistic") || path.endsWith("/plugin/rating") -> exchange.reply(200, "{}")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val plugins = repo.fetchPluginsOrNull(installedOnly = true, forceRefresh = true)!!
            assertEquals("https://example.invalid/author", plugins.first().authorUrl)
            assertTrue(plugins.first().releaseSupported)
            assertEquals("ready", plugins.last().runtimeState)
            assertEquals("等待加载", plugins.last().runtimeMessage)
            assertTrue(plugins.last().isInstance)
            assertEquals("Demo", plugins.last().sourcePluginId)
            assertFalse(plugins.last().isEnabled)
            assertEquals("virtual", plugins.last().instanceMode)
            assertEquals("DEBUG", plugins.last().logLevelEffective)
            assertEquals("/check", repo.fetchPluginRuntimeCapabilities("Demo_Copy").getOrThrow().commands.single().cmd)
            assertEquals("Demo_Copy", repo.fetchPluginDataSummary("Demo_Copy").getOrThrow().pluginId)
            assertFalse(paths.any { it.endsWith("/runtime/Demo_Copy/data") })
            val overview = repo.fetchPluginInstanceOverview("Demo").getOrThrow()
            assertEquals("我的分身", overview.instances.last().displayName)
            assertFalse(overview.instances.last().isDefaultTarget)
            assertFalse(overview.instances.last().isEnabled)
            assertTrue(overview.instances.last().enabledStateKnown)
            assertEquals("Old", repo.fetchPluginRestorableInstances("Demo").getOrThrow().single().suffix)
            val about = repo.fetchPluginAbout("Demo", "https://example.invalid/repo").getOrThrow()
            assertEquals("改进实例", about.history["2.0"])
            assertEquals("https://example.invalid/readme", about.readmeUrl)
            assertEquals("1.0", repo.fetchPluginReleases("Demo").getOrThrow().currentVersion)
            val before = paths.size
            assertTrue(repo.fetchPluginInstanceOverview("Demo_Copy").isFailure)
            assertTrue(repo.clonePlugin("Demo_Copy", PluginCloneRequestDto()).isFailure)
            assertEquals(before, paths.size)
        }
    }

    /** 默认目标、启停与日志覆盖走精确方法与请求体；HTTP错误或缺失success不得清缓存。 */
    @Test fun pluginMenuWritesRequireBothHttpAndBusinessSuccessAndInvalidateCaches() = runBlocking {
        ApiFixture().use { api ->
            var status = 200
            var payload = """{"success":true}"""
            val requests = CopyOnWriteArrayList<Triple<String, String, String>>()
            api.route = { exchange ->
                requests += Triple(exchange.requestMethod, exchange.requestURI.path, exchange.requestBody.bufferedReader().readText())
                exchange.reply(status, payload)
            }
            val repo = repository(); api.login(repo, "a")
            requests.clear()
            /** 重建两个插件列表缓存，逐项隔离变更操作的失效范围。 */
            fun seed() {
                repo.cachedInstalledPlugins = listOf(PluginItemDto(id = "Demo"))
                repo.cachedMarketPlugins = listOf(PluginItemDto(id = "Demo"))
            }
            seed()
            repo.setPluginDefaultInstance("Demo", "Demo_Copy").getOrThrow()
            assertEquals("PUT", requests.last().first)
            assertTrue(requests.last().second.endsWith("/plugin/instances/Demo/Demo_Copy/default_target"))
            assertNotNull(repo.cachedInstalledPlugins); assertTrue(repo.pluginInstalledListSync.value!!.isPending); assertNull(repo.cachedMarketPlugins)
            repo.setPluginDefaultInstance("Demo", "Demo_Copy", false).getOrThrow()
            assertEquals("DELETE", requests.last().first)
            seed()
            repo.setPluginInstanceEnabled("Demo_Copy", false).getOrThrow()
            assertEquals("POST", requests.last().first)
            assertTrue(requests.last().second.endsWith("/plugin/instance/Demo_Copy/enabled"))
            assertEquals("false", kotlinx.serialization.json.Json.parseToJsonElement(requests.last().third).jsonObject["enabled"]?.jsonPrimitive?.content)
            assertNotNull(repo.cachedInstalledPlugins); assertTrue(repo.pluginInstalledListSync.value!!.isPending)
            repo.setPluginInstanceLogLevel("Demo", "Demo_Copy", "debug", "2026-12-05T00:00:00+08:00").getOrThrow()
            assertEquals("PUT", requests.last().first)
            val body = kotlinx.serialization.json.Json.parseToJsonElement(requests.last().third).jsonObject
            assertEquals("DEBUG", body["level"]?.jsonPrimitive?.content)
            assertEquals("2026-12-05T00:00:00+08:00", body["expires_at"]?.jsonPrimitive?.content)
            repo.setPluginInstanceLogLevel("Demo", "Demo_Copy", null).getOrThrow()
            assertEquals("DELETE", requests.last().first)
            val before = requests.size
            assertTrue(repo.setPluginInstanceLogLevel("Demo", "Demo_Copy", "DEBUG", "2026-12-05T00:00:00").isFailure)
            assertEquals(before, requests.size)
            for ((code, result) in listOf(500 to """{"success":true,"message":"拒绝变更"}""",
                200 to """{"message":"缺少success"}""", 200 to """{"success":false,"message":"运行时正忙"}""")) {
                status = code; payload = result; seed()
                assertTrue(repo.setPluginDefaultInstance("Demo", "Demo_Copy").isFailure)
                assertNotNull(repo.cachedInstalledPlugins)
                assertFalse(repo.installPlugin("Demo", force = true).first)
                assertEquals("GET", requests.last().first)
                assertNotNull(repo.cachedInstalledPlugins)
            }
            payload = """{"success":true}"""; status = 500
            assertFalse(repo.reloadPlugin("Demo").first)
            assertEquals("POST", requests.last().first)
            assertNotNull(repo.cachedInstalledPlugins)
            status = 200
            assertTrue(repo.reloadPlugin("Demo").first)
            assertNotNull(repo.cachedInstalledPlugins); assertTrue(repo.pluginInstalledListSync.value!!.isPending); assertNull(repo.cachedMarketPlugins)
        }
    }

    /** 克隆自动分配/恢复、部分注册失败和422字段错误分别处理，旧后端404不崩溃。 */
    @Test fun pluginCloneHandlesRestorePartial422AndOldBackend() = runBlocking {
        ApiFixture().use { api ->
            var status = 200
            var payload = """{"success":true,"data":{"instance_id":"Demo_21"}}"""
            val bodies = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/plugin/clone/Demo")) {
                    assertEquals("POST", exchange.requestMethod)
                    bodies += exchange.requestBody.bufferedReader().readText()
                    exchange.reply(status, payload)
                } else exchange.reply(404, """{"detail":"功能端点不存在"}""")
            }
            val repo = repository(); api.login(repo, "a")
            repo.cachedInstalledPlugins = listOf(PluginItemDto(id = "Demo"))
            val created = repo.clonePlugin("Demo", PluginCloneRequestDto()).getOrThrow()
            assertEquals("Demo_21", created.instanceId)
            assertFalse(created.partialSuccess)
            val automatic = kotlinx.serialization.json.Json.parseToJsonElement(bodies.last()).jsonObject
            assertEquals(kotlinx.serialization.json.JsonNull, automatic["suffix"])
            assertEquals("true", automatic["restore_previous"]?.jsonPrimitive?.content)
            assertFalse(automatic.containsKey("version"))
            assertNotNull(repo.cachedInstalledPlugins); assertTrue(repo.pluginInstalledListSync.value!!.isPending)
            payload = """{"success":false,"message":"实例已创建但注册失败","data":{"instance_id":"Demo_Old"}}"""
            repo.cachedInstalledPlugins = listOf(PluginItemDto(id = "Demo"))
            val partial = repo.clonePlugin("Demo", PluginCloneRequestDto(suffix = " Old ", restorePrevious = false)).getOrThrow()
            assertTrue(partial.partialSuccess)
            assertEquals("Demo_Old", partial.instanceId)
            assertEquals("实例已创建但注册失败", partial.message)
            val restore = kotlinx.serialization.json.Json.parseToJsonElement(bodies.last()).jsonObject
            assertEquals("Old", restore["suffix"]?.jsonPrimitive?.content)
            assertEquals("false", restore["restore_previous"]?.jsonPrimitive?.content)
            assertNotNull(repo.cachedInstalledPlugins); assertTrue(repo.pluginInstalledListSync.value!!.isPending)
            status = 422
            payload = """{"detail":[{"loc":["body","name"],"msg":"名称被拒绝"}]}"""
            val error = repo.clonePlugin("Demo", PluginCloneRequestDto()).exceptionOrNull() as PluginApiException
            assertEquals(listOf("名称被拒绝"), error.fieldErrors["name"])
            assertTrue(error.message!!.contains("名称被拒绝"))
            payload = """{"success":false,"message":"请求参数验证失败","data":[
              {"location":["body","suffix"],"message":"后缀格式错误","error_type":"string_pattern_mismatch"}]}"""
            val wrapped = repo.clonePlugin("Demo", PluginCloneRequestDto()).exceptionOrNull() as PluginApiException
            assertEquals(listOf("后缀格式错误"), wrapped.fieldErrors["suffix"])
            assertEquals("请求参数验证失败", wrapped.message)
            val old = repo.fetchPluginRestorableInstances("Demo").exceptionOrNull() as PluginApiException
            assertEquals(404, old.status)
            assertEquals("功能端点不存在", old.message)
        }
    }

    /** 说明入口网络或业务失败不丢失历史详情，其失败说明单列保留供原生UI提示。 */
    @Test fun pluginAboutKeepsHistoryWhenDocumentationFails() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/history/Demo") -> exchange.reply(200,
                        """{"id":"Demo","plugin_name":"演示","history":{"1.0":"初始版本"}}""")
                    exchange.requestURI.path.endsWith("/readme/Demo") -> exchange.reply(503, """{"detail":"文档入口暂时不可用"}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val about = repo.fetchPluginAbout("Demo").getOrThrow()
            assertEquals("初始版本", about.history["1.0"])
            assertTrue(about.documentationUnavailable)
            assertEquals("文档入口暂时不可用", about.documentationError)
        }
    }

    /** 分身历史保留实例寻址，但 README 探测必须使用明确的源插件 ID。 */
    @Test fun pluginCloneAboutReadsDocumentationBySourceIdentity() = runBlocking {
        ApiFixture().use { api ->
            val paths = java.util.Collections.synchronizedList(mutableListOf<String>())
            api.route = { exchange ->
                paths += exchange.requestURI.path
                when {
                    exchange.requestURI.path.endsWith("/history/Demo_Copy") -> exchange.reply(200,
                        """{"id":"Demo","plugin_name":"演示","history":{"1.0":"初始版本"}}""")
                    exchange.requestURI.path.endsWith("/readme/Demo") -> exchange.reply(200,
                        """{"url":"https://example.invalid/source-readme"}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val about = repo.fetchPluginAbout("Demo_Copy", sourcePluginId = "Demo").getOrThrow()
            assertEquals("https://example.invalid/source-readme", about.readmeUrl)
            assertTrue(paths.any { it.endsWith("/history/Demo_Copy") })
            assertTrue(paths.any { it.endsWith("/readme/Demo") })
            assertFalse(paths.any { it.endsWith("/readme/Demo_Copy") })
        }
    }

    /** 旧会话在途成功不能清除新实例缓存；取消仍向上传播而不是包成Result失败供UI误报。 */
    @Test fun pluginMenuRejectsLateSessionResultsAndPropagatesCancellation() = runBlocking {
        ApiFixture().use { api ->
            var entered = CountDownLatch(1)
            var release = CountDownLatch(1)
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/plugin/instance/Demo_Copy/enabled")) {
                    entered.countDown()
                    check(release.await(8, TimeUnit.SECONDS))
                    exchange.reply(200, """{"success":true}""")
                } else exchange.reply(404, "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val pending = async(kotlinx.coroutines.Dispatchers.IO) { repo.setPluginInstanceEnabled("Demo_Copy", false) }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                repo.logout(); api.login(repo, "b")
                repo.cachedInstalledPlugins = listOf(PluginItemDto(id = "NewServer"))
            } finally { release.countDown() }
            val late = pending.await()
            assertTrue(late.isFailure)
            assertTrue(late.exceptionOrNull()!!.message!!.contains("会话"))
            assertEquals("NewServer", repo.cachedInstalledPlugins!!.single().id)

            entered = CountDownLatch(1); release = CountDownLatch(1)
            val cancelled = async(kotlinx.coroutines.Dispatchers.IO) { repo.setPluginInstanceEnabled("Demo_Copy", true) }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                cancelled.cancel()
            } finally { release.countDown() }
            var cancellationThrown = false
            try { cancelled.await() } catch (_: kotlinx.coroutines.CancellationException) { cancellationThrown = true }
            assertTrue(cancellationThrown)
            assertEquals("NewServer", repo.cachedInstalledPlugins!!.single().id)
        }
    }

    /** 切服发生在实例清单两阶段读取之间时，旧操作不向新实例发送安装列表请求。 */
    @Test fun pluginMenuCompositeRequestNeverRebindsOverlayAfterServerSwitch() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val overlays = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/plugin/loglevel/Demo") -> {
                        entered.countDown(); check(release.await(8, TimeUnit.SECONDS))
                        exchange.reply(200, """{"success":true,"data":{"plugin_id":"Demo","instances":[]}}""")
                    }
                    exchange.requestURI.path.endsWith("/plugin/") -> { overlays += exchange.requestURI.path; exchange.reply(200, "[]") }
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val pending = async(kotlinx.coroutines.Dispatchers.IO) { repo.fetchPluginInstanceOverview("Demo") }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                repo.logout(); api.login(repo, "b")
            } finally { release.countDown() }
            assertTrue(pending.await().isFailure)
            assertTrue(overlays.isEmpty())
        }
    }

    /** 关闭 `APP_RESOURCE_SEARCH_ENABLE` 时 `fetchDashboardStats` 跳过 `/dashboard/downloader`，开启时正常请求。 */
    @Test fun fetchDashboardStatsSkipsDownloaderEndpointWhenResourceSearchDisabled() = runBlocking {
        ApiFixture().use { api ->
            var policyEnabled = false
            val requestedPaths = mutableListOf<String>()
            api.route = { exchange ->
                val path = exchange.requestURI.path
                requestedPaths += path
                when {
                    path.endsWith("/system/global/user") ->
                        exchange.reply(200, """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":$policyEnabled}}""")
                    path.endsWith("/dashboard/statistic") ->
                        exchange.reply(200, """{"movie_count":12,"tv_count":4}""")
                    path.endsWith("/dashboard/storage") ->
                        exchange.reply(200, """{"used_storage":1024,"total_storage":4096}""")
                    path.endsWith("/dashboard/downloader") ->
                        exchange.reply(200, """{"download_speed":2048,"upload_speed":512,"download_size":8192}""")
                    path.endsWith("/dashboard/transfer") ->
                        exchange.reply(200, """[1,2,3,4,5,6,7]""")
                    path.endsWith("/dashboard/cpu") ->
                        exchange.reply(200, """15.5""")
                    path.endsWith("/dashboard/memory") ->
                        exchange.reply(200, """{"usage":42.0}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository()
            api.login(repo, "a")

            repo.fetchGlobalAgentPolicy()
            assertFalse(repo.resourceSearchEnabled.value)
            requestedPaths.clear()

            val gatedStats = repo.fetchDashboardStats()
            assertEquals(12, gatedStats.movieCount)
            assertEquals(0.0, gatedStats.downloadSpeed, 0.0)
            assertEquals(0.0, gatedStats.uploadSpeed, 0.0)
            assertFalse(requestedPaths.any { it.endsWith("/dashboard/downloader") })

            policyEnabled = true
            repo.fetchGlobalAgentPolicy()
            assertTrue(repo.resourceSearchEnabled.value)
            requestedPaths.clear()

            val fullStats = repo.fetchDashboardStats()
            assertEquals(2048.0, fullStats.downloadSpeed, 0.0)
            assertEquals(512.0, fullStats.uploadSpeed, 0.0)
            assertEquals(8192.0, fullStats.totalDownloadBytes, 0.0)
            assertTrue(requestedPaths.any { it.endsWith("/dashboard/downloader") })
        }
    }

    /** 普通仪表盘任一关键接口 503 不得用降级零值覆盖已有卡片，也不能延长原到期时间。 */
    @Test fun nonStrictDashboardFailuresKeepScopedWidgetValuesStaleWithoutRenewal() = runBlocking {
        for (failedMetric in listOf("statistic", "storage", "downloader", "transfer", "cpu", "memory")) {
            ApiFixture().use { api ->
                api.route = { exchange ->
                    val metric = exchange.requestURI.path.substringAfterLast('/')
                    if (metric == failedMetric) exchange.reply(503, """{"detail":"synthetic unavailable"}""") else when (metric) {
                        "statistic" -> exchange.reply(200, """{"movie_count":12,"tv_count":4}""")
                        "storage" -> exchange.reply(200, """{"used_storage":1024,"total_storage":4096}""")
                        "downloader" -> exchange.reply(200, """{"download_speed":2048}""")
                        "transfer" -> exchange.reply(200, "[1,2,3]")
                        "cpu" -> exchange.reply(200, "15.5")
                        "memory" -> exchange.reply(200, """{"usage":42.0}""")
                        else -> exchange.reply(404, "{}")
                    }
                }
                val context = MemoryContext.create()
                val repo = testRepository(context).also { it.secretStore.keepLogin = false }
                api.login(repo, "a")
                val prefs = context.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
                val created = System.currentTimeMillis() - 60_000
                NativeWidgetSessionStore.stampCurrentScope(prefs.edit(), context, nowMs = created, prefix = "overview_")
                    .putInt("movies", 88).putInt("tvs", 77).putString("overview", "synthetic cached overview").commit()
                val expires = prefs.getLong("overview_${NativeWidgetSessionStore.EXPIRES_AT_KEY}", 0)
                val generation = prefs.getString("overview_${NativeWidgetSessionStore.GENERATION_KEY}", null)

                repo.fetchDashboardStats(includeDownloader = true)

                assertEquals(88, prefs.getInt("movies", 0))
                assertEquals(77, prefs.getInt("tvs", 0))
                assertEquals("synthetic cached overview", prefs.getString("overview", null))
                assertEquals(created, prefs.getLong("overview_${NativeWidgetSessionStore.GENERATED_AT_KEY}", 0))
                assertEquals(expires, prefs.getLong("overview_${NativeWidgetSessionStore.EXPIRES_AT_KEY}", 0))
                assertEquals(generation, prefs.getString("overview_${NativeWidgetSessionStore.GENERATION_KEY}", null))
                assertEquals(NativeWidgetSessionStore.Freshness.STALE, NativeWidgetSessionStore.freshness(context, prefs, prefix = "overview_"))
            }
        }
    }

    /** 仪表盘概览局部刷新只续期概览分区，不应将下载等未更新分区的旧快照误标为新鲜。 */
    @Test fun partialDashboardStatsRefreshDoesNotRenewOtherWidgetSections() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/dashboard/statistic") ->
                        exchange.reply(200, """{"movie_count":12,"tv_count":4}""")
                    exchange.requestURI.path.endsWith("/dashboard/storage") ->
                        exchange.reply(200, """{"used_storage":1024,"total_storage":4096}""")
                    exchange.requestURI.path.endsWith("/dashboard/downloader") ->
                        exchange.reply(200, """{"download_speed":2048,"upload_speed":512,"download_size":8192}""")
                    exchange.requestURI.path.endsWith("/dashboard/transfer") ->
                        exchange.reply(200, """[1,2,3,4,5,6,7]""")
                    exchange.requestURI.path.endsWith("/dashboard/cpu") -> exchange.reply(200, "15.5")
                    exchange.requestURI.path.endsWith("/dashboard/memory") ->
                        exchange.reply(200, """{"usage":42.0}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val context = MemoryContext.create()
            val repo = testRepository(context).also { it.secretStore.keepLogin = false }
            api.login(repo, "a")
            val prefs = context.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
            val oldGenerated = System.currentTimeMillis() - NativeWidgetSessionStore.STALE_AFTER_MS - 1_000L
            var editor = prefs.edit()
            editor = NativeWidgetSessionStore.stampCurrentScope(editor, context, nowMs = oldGenerated)
            listOf("overview", "downloads", "imports", "subscriptions").forEach { section ->
                editor = NativeWidgetSessionStore.stampCurrentScope(
                    editor,
                    context,
                    nowMs = oldGenerated,
                    prefix = "${section}_",
                )
                editor.putString(section, "{\"content\":\"$section\",\"metrics\":[],\"items\":[]}")
            }
            editor.putLong(NativeWidgetSessionStore.EXPIRES_AT_KEY, oldGenerated + NativeWidgetSessionStore.SNAPSHOT_TTL_MS)
                .commit()
            val oldDownloadsGenerated = prefs.getLong("downloads_${NativeWidgetSessionStore.GENERATED_AT_KEY}", 0L)
            val oldDownloadsExpiry = prefs.getLong("downloads_${NativeWidgetSessionStore.EXPIRES_AT_KEY}", 0L)
            val oldGlobalGenerated = prefs.getLong(NativeWidgetSessionStore.GENERATED_AT_KEY, 0L)

            repo.fetchDashboardStats()

            assertTrue(prefs.getLong("overview_${NativeWidgetSessionStore.GENERATED_AT_KEY}", 0L) > oldGenerated)
            assertEquals(oldDownloadsGenerated, prefs.getLong("downloads_${NativeWidgetSessionStore.GENERATED_AT_KEY}", 0L))
            assertEquals(oldDownloadsExpiry, prefs.getLong("downloads_${NativeWidgetSessionStore.EXPIRES_AT_KEY}", 0L))
            assertEquals(oldGlobalGenerated, prefs.getLong(NativeWidgetSessionStore.GENERATED_AT_KEY, 0L))
            assertEquals(
                NativeWidgetSessionStore.Freshness.STALE,
                NativeWidgetSessionStore.freshness(context, prefs, prefix = "downloads_"),
            )
        }
    }

    /** 音乐默认开启，关闭后阻止网络分支，影视请求保持可用并在切换会话时复原。 */
    @Test fun musicPolicyPreservesCompatibilityAndStopsRequests() = runBlocking {
        ApiFixture().use { api ->
            var payload = """{"success":true,"data":{}}"""
            var musicRequests = 0
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/system/global/user")) {
                    exchange.reply(200, payload)
                } else {
                    if (exchange.requestURI.path.contains("/music/")) musicRequests++
                    exchange.reply(200, "[]")
                }
            }
            val repo = repository()
            api.login(repo, "a")
            assertTrue(repo.fetchGlobalAgentPolicy()!!.musicEnabled)
            for (value in listOf("false", "0", "\"OFF\"", "\"no\"")) {
                payload = """{"success":true,"data":{"MUSIC_ENABLE":$value}}"""
                assertFalse(repo.fetchGlobalAgentPolicy()!!.musicEnabled)
                assertFalse(repo.musicEnabled.value)
            }
            assertFalse(repo.allowsMediaType("音乐"))
            assertTrue(repo.allowsMediaType("电影"))
            assertFalse(repo.allowsMediaSource("musicbrainz"))
            assertTrue(repo.allowsMediaSource("douban"))
            assertTrue(repo.authedRequest(listOf("music", "album", "fixture")).isFailure)
            assertTrue(repo.authedRequest(listOf("mediaserver", "stream-info", "music"), method = "POST").isFailure)
            assertTrue(repo.authedRequest(listOf("media", "search"), query = listOf("type" to "media", "type" to "music")).isFailure)
            assertTrue(repo.authedRequest(listOf("mediaserver", "items"), query = listOf("item_type" to "MusicAlbum")).isFailure)
            assertTrue(repo.authedRequest(listOf("subscribe"), method = "POST", body = """{"type":"音乐"}""").isFailure)
            assertTrue(repo.authedRequest(listOf("transfer", "manual"), method = "POST", body = """{"media_source":"musicbrainz"}""").isFailure)
            assertEquals(0, musicRequests)
            assertTrue(repo.authedRequest(listOf("system", "setting"), method = "POST", body = """{"type":"音乐","media_source":"musicbrainz"}""").isSuccess)
            assertTrue(repo.authedRequest(listOf("discover", "tmdb_movies")).isSuccess)
            repo.clearSessionCaches()
            assertTrue(repo.musicEnabled.value)
        }
    }


    /** 仅两个精确 GET 资源端点；选择开关生效，轮询不写整页、设置或小组件缓存。 */
    @Test fun dashboardResourcesUseOnlySelectedEndpointsWithoutCacheWrites() = runBlocking {
        ApiFixture().use { api ->
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += "${exchange.requestMethod} ${exchange.requestURI.path}"
                assertNull(exchange.requestURI.rawQuery)
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                when (exchange.requestURI.path) {
                    "/a/api/v1/dashboard/cpu" -> exchange.reply(200, """{"success":true,"data":12.5}""")
                    "/a/api/v1/dashboard/memory" -> exchange.reply(200, """{"data":{"used":1,"total":4}}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val context = MemoryContext.create()
            val repo = testRepository(context).also {
                it.secretStore.keepLogin = false
            }
            api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val auth = repo.session.value
            val dashboard = DashboardSessionSnapshot(stats = DashboardStatsDto(cpuPercent = 88.0))
            val settings = SettingsSummarySnapshot(DashboardStatsDto(memoryPercent = 77.0))
            repo.cachedDashboard = dashboard
            repo.cachedSettingsSummary = settings
            val widgetPrefs = context.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
            widgetPrefs.edit().putString("overview", "synthetic-widget-sentinel").putInt("movies", 91).apply()
            val widgetBefore = widgetPrefs.all.toMap()

            assertEquals(DashboardResourceUsageResult(12.5, 25.0), repo.fetchDashboardResourceUsage(session))
            assertEquals(setOf("GET /a/api/v1/dashboard/cpu", "GET /a/api/v1/dashboard/memory"), requests.toSet())
            assertEquals(2, requests.size)
            requests.clear()
            assertEquals(DashboardResourceUsageResult(12.5, null),
                repo.fetchDashboardResourceUsage(session, includeMemory = false))
            assertEquals(listOf("GET /a/api/v1/dashboard/cpu"), requests.toList())
            requests.clear()
            assertEquals(DashboardResourceUsageResult(null, 25.0),
                repo.fetchDashboardResourceUsage(session, includeCpu = false))
            assertEquals(listOf("GET /a/api/v1/dashboard/memory"), requests.toList())
            requests.clear()
            assertEquals(DashboardResourceUsageResult(),
                repo.fetchDashboardResourceUsage(session, includeCpu = false, includeMemory = false))
            assertTrue(requests.isEmpty())
            assertSame(auth, repo.session.value)
            assertSame(session, repo.dashboardResourceSession.value)
            assertSame(dashboard, repo.cachedDashboard)
            assertSame(settings, repo.cachedSettingsSummary)
            assertEquals(widgetBefore, widgetPrefs.all)
        }
    }

    /** HTTP、业务和解析失败逐指标置空；有效零值保留，普通错误不改变认证会话。 */
    @Test fun dashboardResourceFailuresAreNullableAndIndependent() = runBlocking {
        ApiFixture().use { api ->
            var cpuStatus = 500
            var cpuBody = "25"
            var memoryStatus = 200
            var memoryBody = """{"usage":0}"""
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += exchange.requestURI.path
                if (exchange.requestURI.path.endsWith("/cpu")) exchange.reply(cpuStatus, cpuBody)
                else exchange.reply(memoryStatus, memoryBody)
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val auth = repo.session.value
            assertEquals(DashboardResourceUsageResult(null, 0.0), repo.fetchDashboardResourceUsage(session))
            cpuStatus = 200; cpuBody = "0"; memoryStatus = 503
            assertEquals(DashboardResourceUsageResult(0.0, null), repo.fetchDashboardResourceUsage(session))
            memoryStatus = 200
            for ((cpu, memory) in listOf(
                """{"success":false,"data":25}""" to """{"success":false,"data":{"usage":25}}""",
                "{broken}" to """{"used":0}""",
                "101" to """{"usage":1e309}""",
            )) {
                cpuBody = cpu; memoryBody = memory
                assertEquals(DashboardResourceUsageResult(), repo.fetchDashboardResourceUsage(session))
            }
            assertEquals(10, requests.size)
            assertTrue(requests.all { it in setOf("/a/api/v1/dashboard/cpu", "/a/api/v1/dashboard/memory") })
            assertSame(auth, repo.session.value)
            assertSame(session, repo.dashboardResourceSession.value)
        }
    }

    /** 水合还会访问全局策略，故仅统计指标端点；保持同代快照但拒绝跨代资源请求。 */
    @Test fun dashboardResourceSessionIsStableOnlyWithinAuthenticatedGeneration() = runBlocking {
        ApiFixture().use { api ->
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                if (exchange.requestURI.path.contains("/dashboard/")) requests += exchange.requestURI.path
                exchange.reply(200, "0")
            }
            val repo = repository()
            assertNull(repo.dashboardResourceSession.value)
            api.login(repo, "a")
            val original = repo.dashboardResourceSession.value!!
            api.currentUser = { it.reply(200, """{"id":7,"name":"hydrated-member","is_superuser":true,"permissions":{}}""") }
            repo.hydrateAuthenticatedSession()
            assertSame(original, repo.dashboardResourceSession.value)
            assertTrue(repo.isDashboardResourceSessionCurrent(original))
            api.login(repo, "a")
            val relogged = repo.dashboardResourceSession.value!!
            assertNotEquals(original, relogged)
            assertFalse(repo.isDashboardResourceSessionCurrent(original))
            assertEquals(DashboardResourceUsageResult(), repo.fetchDashboardResourceUsage(original))
            val otherRepo = repository(); api.login(otherRepo, "a")
            assertFalse(otherRepo.isDashboardResourceSessionCurrent(relogged))
            assertEquals(DashboardResourceUsageResult(), otherRepo.fetchDashboardResourceUsage(relogged))
            api.login(repo, "b")
            val switched = repo.dashboardResourceSession.value!!
            assertNotEquals(relogged, switched)
            assertEquals(DashboardResourceUsageResult(), repo.fetchDashboardResourceUsage(relogged))
            repo.logout()
            assertNull(repo.dashboardResourceSession.value)
            assertFalse(repo.isDashboardResourceSessionCurrent(switched))
            assertEquals(DashboardResourceUsageResult(), repo.fetchDashboardResourceUsage(switched))
            assertTrue(requests.isEmpty())
        }
    }

    /** 两个慢指标确实并行；切服后的迟到成功整轮丢弃，不向新实例补发旧轮请求。 */
    @Test fun dashboardResourcesDiscardLateResultsAfterSessionSwitch() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(2)
            val release = CountDownLatch(1)
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += exchange.requestURI.path
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                entered.countDown()
                check(release.await(8, TimeUnit.SECONDS))
                exchange.reply(200, if (exchange.requestURI.path.endsWith("/cpu")) "25" else """{"usage":50}""")
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val pending = async(kotlinx.coroutines.Dispatchers.IO) { repo.fetchDashboardResourceUsage(session) }
            try {
                assertTrue("CPU 和内存应同时进入网络层", entered.await(4, TimeUnit.SECONDS))
                api.login(repo, "b")
            } finally { release.countDown() }
            assertEquals(DashboardResourceUsageResult(), pending.await())
            assertEquals(setOf("/a/api/v1/dashboard/cpu", "/a/api/v1/dashboard/memory"), requests.toSet())
            assertEquals(2, requests.size)
            assertEquals("${api.base}/b", (repo.session.value as SessionState.Authenticated).serverUrl)
        }
    }

    /** 同服同令牌重新登录也有新代次；旧指标 401 不可注销新会话。 */
    @Test fun dashboardResourceLateUnauthorizedCannotLogoutReloggedSession() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            api.route = { exchange ->
                assertEquals("/a/api/v1/dashboard/cpu", exchange.requestURI.path)
                entered.countDown()
                check(release.await(8, TimeUnit.SECONDS))
                exchange.reply(401, """{"detail":"synthetic expired token"}""")
            }
            val repo = repository(); api.login(repo, "a")
            val original = repo.dashboardResourceSession.value!!
            val pending = async(kotlinx.coroutines.Dispatchers.IO) {
                repo.fetchDashboardResourceUsage(original, includeMemory = false)
            }
            try {
                assertTrue(entered.await(4, TimeUnit.SECONDS))
                api.login(repo, "a")
                assertNotEquals(original, repo.dashboardResourceSession.value)
            } finally { release.countDown() }
            assertEquals(DashboardResourceUsageResult(), pending.await())
            assertTrue(repo.session.value is SessionState.Authenticated)
            assertTrue(repo.isDashboardResourceSessionCurrent(repo.dashboardResourceSession.value!!))
        }
    }

    /** 页面取消必须立即结束两个在途调用，不等待服务器返回，也不能折叠为双 null 成功。 */
    @Test fun dashboardResourceCancellationStopsBothInflightCallsPromptly() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(2)
            val release = CountDownLatch(1)
            api.route = { exchange ->
                entered.countDown()
                check(release.await(8, TimeUnit.SECONDS))
                exchange.reply(200, if (exchange.requestURI.path.endsWith("/cpu")) "25" else """{"usage":50}""")
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val pending = async(kotlinx.coroutines.Dispatchers.IO) { repo.fetchDashboardResourceUsage(session) }
            try {
                assertTrue(entered.await(4, TimeUnit.SECONDS))
                pending.cancel()
                kotlinx.coroutines.withTimeout(1_500L) { pending.join() }
                assertTrue(pending.isCancelled)
                try {
                    pending.await()
                    fail("已取消读取不能作为失败成功值返回")
                } catch (_: kotlinx.coroutines.CancellationException) { }
                assertSame(session, repo.dashboardResourceSession.value)
            } finally {
                release.countDown()
                pending.cancel()
            }
        }
    }

    /** 资源入口必须传入已固定的代次回调，不能在 IO 调度后重新向 provider 捕获新会话。 */
    @Test fun dashboardResourcesNeverRecaptureAuthHandlerInTransport() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange -> exchange.reply(401, """{"detail":"synthetic expired token"}""") }
            val repo = repository(); api.login(repo, "a")
            val original = repo.dashboardResourceSession.value!!
            val recaptures = java.util.concurrent.atomic.AtomicInteger()
            repo.transport.authFailureHandlerProvider = { _, _ ->
                recaptures.incrementAndGet()
                error("resource handler must be pinned before IO dispatch")
            }
            assertEquals(DashboardResourceUsageResult(), repo.fetchDashboardResourceUsage(original, includeMemory = false))
            assertEquals(0, recaptures.get())
            assertTrue(repo.session.value is SessionState.NeedsLogin)
            assertNull(repo.dashboardResourceSession.value)
        }
    }

    /** 非 2xx 的指标响应即便含合法数字也不能作为读数，失效认证仍遵循统一安全退出。 */
    @Test fun dashboardResourceAuthFailuresInvalidateSessionWithoutPublishingZeros() = runBlocking {
        ApiFixture().use { api ->
            api.route = { exchange -> exchange.reply(401, """{"detail":"synthetic expired token"}""") }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            assertEquals(DashboardResourceUsageResult(), repo.fetchDashboardResourceUsage(session, includeMemory = false))
            assertNull(repo.dashboardResourceSession.value)
            assertFalse(repo.isDashboardResourceSessionCurrent(session))
            assertTrue(repo.session.value is SessionState.NeedsLogin)
        }
    }

    /** 下载器默认不参与轮询；所有 UI 旗标组合只访问所选 GET 端点，且不回写整页、设置或小组件。 */
    @Test fun dashboardDownloaderSelectionFlagsUseOnlyChosenEndpointsWithoutCacheWrites() = runBlocking {
        ApiFixture().use { api ->
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += "${exchange.requestMethod} ${exchange.requestURI.path}"
                assertNull(exchange.requestURI.rawQuery)
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                when (exchange.requestURI.path) {
                    "/a/api/v1/dashboard/cpu" -> exchange.reply(200, "12.5")
                    "/a/api/v1/dashboard/memory" -> exchange.reply(200, """{"usage":25}""")
                    "/a/api/v1/dashboard/downloader" -> exchange.reply(200,
                        """{"download_speed":2048.5,"upload_speed":512.25,"download_size":8192}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val context = MemoryContext.create()
            val repo = testRepository(context).also {
                it.secretStore.keepLogin = false
            }
            api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val auth = repo.session.value
            val dashboard = DashboardSessionSnapshot(stats = DashboardStatsDto(
                movieCount = 91, downloadSpeed = 101.0, uploadSpeed = 102.0, totalDownloadBytes = 103.0,
            ))
            val settings = SettingsSummarySnapshot(DashboardStatsDto(downloadSpeed = 201.0))
            repo.cachedDashboard = dashboard
            repo.cachedSettingsSummary = settings
            val widgetPrefs = context.getSharedPreferences("mp_widget_snapshot_v1", Context.MODE_PRIVATE)
            widgetPrefs.edit().putString("overview", "synthetic-overview-sentinel")
                .putString("downloads", "synthetic-downloads-sentinel").putInt("movies", 91).apply()
            val widgetBefore = widgetPrefs.all.toMap()
            val downloader = DashboardDownloaderUsageResult(2048.5, 512.25, 8192.0)

            assertEquals(DashboardResourceUsageResult(12.5, 25.0), repo.fetchDashboardResourceUsage(session))
            assertEquals(setOf("GET /a/api/v1/dashboard/cpu", "GET /a/api/v1/dashboard/memory"), requests.toSet())
            assertEquals(2, requests.size)
            for (includeCpu in listOf(false, true)) {
                for (includeMemory in listOf(false, true)) {
                    for (includeDownloader in listOf(false, true)) {
                        requests.clear()
                        val expectedRequests = mutableSetOf<String>()
                        if (includeCpu) expectedRequests += "GET /a/api/v1/dashboard/cpu"
                        if (includeMemory) expectedRequests += "GET /a/api/v1/dashboard/memory"
                        if (includeDownloader) expectedRequests += "GET /a/api/v1/dashboard/downloader"
                        assertEquals(
                            DashboardResourceUsageResult(
                                if (includeCpu) 12.5 else null,
                                if (includeMemory) 25.0 else null,
                                if (includeDownloader) downloader else null,
                            ),
                            repo.fetchDashboardResourceUsage(session, includeCpu = includeCpu,
                                includeMemory = includeMemory, includeDownloader = includeDownloader),
                        )
                        assertEquals(expectedRequests, requests.toSet())
                        assertEquals(expectedRequests.size, requests.size)
                        assertSame(auth, repo.session.value)
                        assertSame(session, repo.dashboardResourceSession.value)
                        assertSame(dashboard, repo.cachedDashboard)
                        assertSame(settings, repo.cachedSettingsSummary)
                        assertEquals(widgetBefore, widgetPrefs.all)
                    }
                }
            }
        }
    }

    /** 通过正式策略读取关闭资源搜索；即使 UI 请求下载器也不发包，CPU/内存不受影响且不会隐式重读策略。 */
    @Test fun dashboardDownloaderHonorsRepositoryResourceSearchPolicyBeforeSendingRequests() = runBlocking {
        ApiFixture().use { api ->
            var policyEnabled = true
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += "${exchange.requestMethod} ${exchange.requestURI.path}"
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                when (exchange.requestURI.path) {
                    "/a/api/v1/system/global/user" -> exchange.reply(200,
                        """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":$policyEnabled}}""")
                    "/a/api/v1/dashboard/cpu" -> exchange.reply(200, "12.5")
                    "/a/api/v1/dashboard/memory" -> exchange.reply(200, """{"usage":25}""")
                    "/a/api/v1/dashboard/downloader" -> exchange.reply(200,
                        """{"download_speed":64,"upload_speed":32,"download_size":1024}""")
                    else -> exchange.reply(404, "{}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val auth = repo.session.value
            assertEquals(DashboardResourceUsageResult(downloader = DashboardDownloaderUsageResult(64.0, 32.0, 1024.0)),
                repo.fetchDashboardResourceUsage(session, includeCpu = false, includeMemory = false, includeDownloader = true))
            assertEquals(listOf("GET /a/api/v1/dashboard/downloader"), requests.toList())

            policyEnabled = false
            assertFalse(repo.fetchGlobalAgentPolicy()!!.resourceSearchEnabled)
            assertFalse(repo.resourceSearchEnabled.value)
            assertSame(session, repo.dashboardResourceSession.value)
            requests.clear()
            assertEquals(DashboardResourceUsageResult(),
                repo.fetchDashboardResourceUsage(session, includeCpu = false, includeMemory = false, includeDownloader = true))
            assertTrue("策略关闭时下载器独立轮询必须完全无请求", requests.isEmpty())
            assertEquals(DashboardResourceUsageResult(12.5, 25.0),
                repo.fetchDashboardResourceUsage(session, includeDownloader = true))
            assertEquals(setOf("GET /a/api/v1/dashboard/cpu", "GET /a/api/v1/dashboard/memory"), requests.toSet())
            assertEquals(2, requests.size)

            policyEnabled = true
            assertTrue(repo.fetchGlobalAgentPolicy()!!.resourceSearchEnabled)
            assertTrue(repo.resourceSearchEnabled.value)
            requests.clear()
            assertEquals(DashboardResourceUsageResult(),
                repo.fetchDashboardResourceUsage(session, includeCpu = false, includeMemory = false, includeDownloader = false))
            assertTrue("策略开启仍必须尊重 UI 下载器开关", requests.isEmpty())
            assertEquals(DashboardResourceUsageResult(downloader = DashboardDownloaderUsageResult(64.0, 32.0, 1024.0)),
                repo.fetchDashboardResourceUsage(session, includeCpu = false, includeMemory = false, includeDownloader = true))
            assertEquals(listOf("GET /a/api/v1/dashboard/downloader"), requests.toList())
            assertSame(auth, repo.session.value)
            assertSame(session, repo.dashboardResourceSession.value)
        }
    }

    /** 三项合法零值、有限大数与部分缺失独立返回；只认后端下划线字段，缺失不沿用前一轮或补零。 */
    @Test fun dashboardDownloaderAcceptsZeroAndPartialValuesWithoutInventingMissingMetrics() = runBlocking {
        ApiFixture().use { api ->
            var body = "{}"
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += "${exchange.requestMethod} ${exchange.requestURI.path}"
                assertEquals("/a/api/v1/dashboard/downloader", exchange.requestURI.path)
                assertNull(exchange.requestURI.rawQuery)
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                exchange.reply(200, body)
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val cases = listOf(
                """{"download_speed":0,"upload_speed":0,"download_size":0}""" to
                    DashboardDownloaderUsageResult(0.0, 0.0, 0.0),
                """{"success":true,"data":{"download_speed":1.25e1,"upload_speed":512.5,"download_size":1e308}}""" to
                    DashboardDownloaderUsageResult(12.5, 512.5, 1e308),
                """{"data":{"data":{"download_speed":4096.5}}}""" to
                    DashboardDownloaderUsageResult(downloadSpeed = 4096.5),
                """{"upload_speed":0}""" to DashboardDownloaderUsageResult(uploadSpeed = 0.0),
                """{"download_size":8192}""" to DashboardDownloaderUsageResult(totalDownloadBytes = 8192.0),
                """{"download_speed":null,"upload_speed":128,"download_size":1024}""" to
                    DashboardDownloaderUsageResult(null, 128.0, 1024.0),
                """{"downloadSpeed":20,"uploadSpeed":10,"totalDownloadBytes":99}""" to DashboardDownloaderUsageResult(),
                "{}" to DashboardDownloaderUsageResult(),
            )
            for ((payload, expected) in cases) {
                body = payload
                assertEquals(payload, DashboardResourceUsageResult(downloader = expected),
                    repo.fetchDashboardResourceUsage(session, includeCpu = false, includeMemory = false, includeDownloader = true))
            }
            assertEquals(cases.size, requests.size)
            assertEquals(setOf("GET /a/api/v1/dashboard/downloader"), requests.toSet())
            assertSame(session, repo.dashboardResourceSession.value)
        }
    }

    /** 下载器当前认证错误仍安全退出；业务拒绝、畸形包及服务失败不能清掉成功的 CPU/内存。 */
    @Test fun dashboardDownloaderErrorsDoNotInventZerosOrDiscardOtherMetrics() = runBlocking {
        ApiFixture().use { api ->
            var status = 500
            var body = """{"download_speed":0,"upload_speed":0,"download_size":0}"""
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/cpu") -> exchange.reply(200, "12")
                    exchange.requestURI.path.endsWith("/memory") -> exchange.reply(200, """{"usage":34}""")
                    else -> exchange.reply(status, body)
                }
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            for ((code, payload) in listOf(500 to body, 403 to """{"detail":"没有权限访问此资源"}""", 200 to "{broken}")) {
                status = code; body = payload
                assertEquals(DashboardResourceUsageResult(12.0, 34.0),
                    repo.fetchDashboardResourceUsage(session, includeDownloader = true))
                assertSame(session, repo.dashboardResourceSession.value)
            }
            status = 401; body = """{"detail":"synthetic expired token"}"""
            assertEquals(DashboardResourceUsageResult(), repo.fetchDashboardResourceUsage(session,
                includeCpu = false, includeMemory = false, includeDownloader = true))
            assertNull(repo.dashboardResourceSession.value)
            assertTrue(repo.session.value is SessionState.NeedsLogin)
        }
    }

    /** 即使 UI 误选下载器，普通账号也不轮询管理员端点；CPU/内存选择仍有效。 */
    @Test fun dashboardDownloaderNonAdminCannotStartRequests() = runBlocking {
        ApiFixture().use { api ->
            api.superuser = false
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += exchange.requestURI.path
                exchange.reply(200, if (exchange.requestURI.path.endsWith("/cpu")) "12" else """{"usage":34}""")
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            assertFalse((repo.session.value as SessionState.Authenticated).permissions.admin)
            assertEquals(DashboardResourceUsageResult(), repo.fetchDashboardResourceUsage(session,
                includeCpu = false, includeMemory = false, includeDownloader = true))
            assertTrue(requests.isEmpty())
            assertEquals(DashboardResourceUsageResult(),
                repo.fetchDashboardResourceUsage(session, includeDownloader = true))
            assertTrue(requests.isEmpty())
        }
    }

    /** 切实例后的下载器成功和同服同令牌重登后的旧 401，都不能污染新认证代次。 */
    @Test fun dashboardDownloaderLateSuccessAndUnauthorizedCannotAffectNewSession() = runBlocking {
        for (status in listOf(200, 401)) ApiFixture().use { api ->
            val entered = CountDownLatch(1); val release = CountDownLatch(1)
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += exchange.requestURI.path
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                entered.countDown(); check(release.await(8, TimeUnit.SECONDS))
                exchange.reply(status, if (status == 200) """{"download_speed":20,"upload_speed":10,"download_size":99}"""
                    else """{"detail":"synthetic expired token"}""")
            }
            val repo = repository(); api.login(repo, "a")
            val old = repo.dashboardResourceSession.value!!
            val pending = async(kotlinx.coroutines.Dispatchers.IO) {
                repo.fetchDashboardResourceUsage(old, includeCpu = false, includeMemory = false, includeDownloader = true)
            }
            try {
                assertTrue(entered.await(4, TimeUnit.SECONDS))
                api.login(repo, if (status == 200) "b" else "a")
                assertNotEquals(old, repo.dashboardResourceSession.value)
            } finally { release.countDown() }
            assertEquals(DashboardResourceUsageResult(), pending.await())
            assertTrue(repo.session.value is SessionState.Authenticated)
            assertTrue(repo.isDashboardResourceSessionCurrent(repo.dashboardResourceSession.value!!))
            assertEquals(listOf("/a/api/v1/dashboard/downloader"), requests.toList())
        }
    }

    /** 同一代次降权或关闭资源搜索后，在途成功不得再发布；不误杀 CPU/内存会话。 */
    @Test fun dashboardDownloaderInflightPolicyOrPermissionRevocationRejectsResults() = runBlocking {
        for (revokePermission in listOf(false, true)) ApiFixture().use { api ->
            val entered = CountDownLatch(1); val release = CountDownLatch(1)
            var searchEnabled = true
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/system/global/user")) {
                    exchange.reply(200, """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":$searchEnabled}}""")
                } else {
                    assertEquals("/a/api/v1/dashboard/downloader", exchange.requestURI.path)
                    entered.countDown(); check(release.await(8, TimeUnit.SECONDS))
                    exchange.reply(200, """{"download_speed":20,"upload_speed":10,"download_size":99}""")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val pending = async(kotlinx.coroutines.Dispatchers.IO) {
                repo.fetchDashboardResourceUsage(session, includeCpu = false, includeMemory = false, includeDownloader = true)
            }
            try {
                assertTrue(entered.await(4, TimeUnit.SECONDS))
                if (revokePermission) {
                    api.superuser = false
                    repo.hydrateAuthenticatedSession()
                    assertFalse((repo.session.value as SessionState.Authenticated).permissions.admin)
                } else {
                    searchEnabled = false
                    assertFalse(repo.fetchGlobalAgentPolicy()!!.resourceSearchEnabled)
                }
                assertSame(session, repo.dashboardResourceSession.value)
            } finally { release.countDown() }
            assertEquals(DashboardResourceUsageResult(), pending.await())
            assertTrue(repo.isDashboardResourceSessionCurrent(session))
        }
    }

    /** 下载器在途取消应迅速传播，不等待服务端且不能折叠为未知成功。 */
    @Test fun dashboardDownloaderCancellationStopsInflightRequestPromptly() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1); val release = CountDownLatch(1)
            api.route = { exchange ->
                assertEquals("/a/api/v1/dashboard/downloader", exchange.requestURI.path)
                entered.countDown(); check(release.await(8, TimeUnit.SECONDS))
                exchange.reply(200, """{"download_speed":0}""")
            }
            val repo = repository(); api.login(repo, "a")
            val session = repo.dashboardResourceSession.value!!
            val pending = async(kotlinx.coroutines.Dispatchers.IO) {
                repo.fetchDashboardResourceUsage(session, includeCpu = false, includeMemory = false, includeDownloader = true)
            }
            try {
                assertTrue(entered.await(4, TimeUnit.SECONDS))
                pending.cancel()
                kotlinx.coroutines.withTimeout(1_500L) { pending.join() }
                assertTrue(pending.isCancelled)
                try { pending.await(); fail("取消不得变为成功读数") }
                catch (_: kotlinx.coroutines.CancellationException) { }
                assertSame(session, repo.dashboardResourceSession.value)
            } finally { release.countDown(); pending.cancel() }
        }
    }

    /** 当前非持久登录也可同步通知；水合不换代，登出/重登/跨仓库不得复用原快照。 */
    @Test fun notificationSyncSharesActiveNonPersistentSessionAndRejectsOldGenerations() = runBlocking {
        ApiFixture().use { api ->
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                when (exchange.requestURI.path) {
                    "/a/api/v1/system/global/user" -> {
                        assertNull(exchange.requestURI.rawQuery)
                        exchange.reply(200, """{"success":true,"data":{"APP_RESOURCE_SEARCH_ENABLE":true}}""")
                    }
                    "/a/api/v1/message/notification" -> {
                        requests += exchange.requestURI.path
                        assertEquals("page=1&count=20", exchange.requestURI.rawQuery)
                        exchange.reply(200, """{"success":true,"data":[{"id":1,"title":"synthetic notice","mtype":"系统"}]}""")
                    }
                    else -> fail("非预期请求：${exchange.requestURI.path}")
                }
            }
            val repo = repository(); api.login(repo, "a")
            assertFalse(repo.secretStore.keepLogin)
            val original = repo.notificationSyncSession.value!!
            assertEquals(1, repo.fetchSentNotifications(expectedSession = original)?.size)
            assertTrue((repo.session.value as SessionState.Authenticated).identity.avatar.isNullOrEmpty())
            api.currentUser = { exchange ->
                exchange.reply(200, """{"id":7,"name":"member-7","is_superuser":true,"avatar":"synthetic-avatar","permissions":{}}""")
            }
            repo.hydrateAuthenticatedSession()
            assertEquals("synthetic-avatar", (repo.session.value as SessionState.Authenticated).identity.avatar)
            assertSame(original, repo.notificationSyncSession.value)
            api.login(repo, "a")
            assertFalse(repo.isNotificationSyncSessionCurrent(original))
            assertNull(repo.fetchSentNotifications(expectedSession = original))
            var committed = false
            assertEquals(0, repo.commitNotificationSyncIfCurrent(original) { committed = true; 1 })
            assertFalse(committed)
            val current = repo.notificationSyncSession.value!!
            val other = repository(); api.login(other, "a")
            assertFalse(other.isNotificationSyncSessionCurrent(current))
            repo.logout()
            assertNull(repo.notificationSyncSession.value)
            assertEquals(listOf("/a/api/v1/message/notification"), requests)
        }
    }

    /** 旧后端 404 仅在同一认证代次内回退，保留原通知过滤合同。 */
    @Test fun notificationsFallbackUsesPinnedAuthenticationAndOnlySentMessages() = runBlocking {
        ApiFixture().use { api ->
            val paths = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                paths += exchange.requestURI.path
                assertEquals(listOf("Bearer synthetic-a-7"), exchange.requestHeaders["Authorization"])
                when {
                    exchange.requestURI.path.endsWith("/notification") -> exchange.reply(404, "{}")
                    else -> exchange.reply(200,
                        """{"success":true,"data":[{"id":2,"title":"sent","action":1},{"id":1,"title":"not sent","action":0}]}""")
                }
            }
            val repo = repository(); api.login(repo, "a")
            val notices = repo.fetchSentNotifications()
            assertEquals(listOf("sent"), notices?.map { it.title })
            assertEquals(listOf("/a/api/v1/message/notification", "/a/api/v1/message/web"), paths)
        }
    }

    /** 同服同令牌重登后的迟到成功/401/404 都丢弃，旧 404 不可向新代次补发回退。 */
    @Test fun notificationsDiscardLateResponseAndCannotLogoutReloggedSession() = runBlocking {
        for (status in listOf(200, 401, 404)) ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val requests = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                requests += exchange.requestURI.path
                entered.countDown()
                check(release.await(8, TimeUnit.SECONDS))
                exchange.reply(status, if (status == 200) """{"success":true,"data":[{"title":"late"}]}""" else "{}")
            }
            val repo = repository(); api.login(repo, "a")
            val original = repo.notificationSyncSession.value!!
            val pending = async(kotlinx.coroutines.Dispatchers.IO) { repo.fetchSentNotifications(expectedSession = original) }
            try {
                assertTrue(entered.await(4, TimeUnit.SECONDS))
                api.login(repo, "a")
                assertFalse(repo.isNotificationSyncSessionCurrent(original))
            } finally { release.countDown() }
            assertNull(pending.await())
            assertTrue(repo.session.value is SessionState.Authenticated)
            assertEquals(listOf("/a/api/v1/message/notification"), requests)
        }
    }

    /** 取消通知同步会实际取消 TCP 请求，不等后端答复，也不能降级成 null 成功。 */
    @Test fun notificationCancellationTerminatesInflightRequestPromptly() = runBlocking {
        ApiFixture().use { api ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            api.route = { exchange ->
                entered.countDown()
                check(release.await(8, TimeUnit.SECONDS))
                exchange.reply(200, """{"success":true,"data":[]}""")
            }
            val repo = repository(); api.login(repo, "a")
            val pending = async(kotlinx.coroutines.Dispatchers.IO) { repo.fetchSentNotifications() }
            try {
                assertTrue(entered.await(4, TimeUnit.SECONDS))
                pending.cancel()
                kotlinx.coroutines.withTimeout(1_500L) { pending.join() }
                assertTrue(pending.isCancelled)
                try { pending.await(); fail("通知取消不得折叠成正常返回") }
                catch (_: kotlinx.coroutines.CancellationException) { }
            } finally { release.countDown(); pending.cancel() }
        }
    }

    /** 通知鉴权回调在仓库锁内固定，不能延后到 IO 线程把旧请求重新绑定到新会话。 */
    @Test fun notificationsNeverRecaptureAuthHandlerInTransport() = runBlocking {
        ApiFixture().use { api ->
            api.route = { it.reply(401, """{"detail":"synthetic expired token"}""") }
            val repo = repository(); api.login(repo, "a")
            val recaptures = java.util.concurrent.atomic.AtomicInteger()
            repo.transport.authFailureHandlerProvider = { _, _ ->
                recaptures.incrementAndGet()
                error("notification auth handler must be pinned")
            }
            assertNull(repo.fetchSentNotifications())
            assertEquals(0, recaptures.get())
            assertTrue(repo.session.value is SessionState.NeedsLogin)
            assertNull(repo.notificationSyncSession.value)
        }
    }

    /** 完整历史保留小数时间、空消息、显式空片段与二维选择描述，不再过滤成第二份 DTO。 */
    @Test fun agentHistoryUsesCanonicalCodecWithoutDroppingFields() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            api.route = { it.reply(200, agentHistoryEnvelope()) }
            val service = repo.agentConversationService(repo.agentConversationSession.value!!)
            val history = service.history("session")
            assertEquals("session", history.sessionId)
            assertEquals(2, history.messages.size)
            assertEquals(1000.125, history.messages[0].createdAt, 0.0)
            assertTrue(history.messages[0].segments.isEmpty())
            assertEquals("", history.messages[1].content)
            val choice = history.messages[0].choices.single()
            assertEquals("detail", choice.buttonRows.single().single().description)
            assertEquals("title", choice.title)
            assertFalse(history.isProcessing)
        }
    }

    /** 单条坏消息不能被 mapNotNull 静默丢弃，也不能把业务失败当成空历史。 */
    @Test fun agentHistoryRejectsMalformedMessagesAndBusinessFailure() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val service = repo.agentConversationService(repo.agentConversationSession.value!!)
            for (body in listOf(
                agentHistoryEnvelope().replace("1000.125", "\"bad\""),
                """{"success":false,"message":"synthetic denied","data":null}""",
                """{"success":true,"data":{"session_id":"session","is_processing":false,"messages":[null]}}""",
            )) {
                api.route = { it.reply(200, body) }
                try { service.history("session"); fail("坏历史必须明确失败") }
                catch (_: IllegalStateException) { }
                catch (_: IllegalArgumentException) { }
            }
        }
    }

    /** 完整 callback 信封保留业务失败、整数和显式 null，不折叠为两个字符串。 */
    @Test fun agentCallbackReturnsCompleteBusinessReceiptAndTypedOrigins() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val service = repo.agentConversationService(repo.agentConversationSession.value!!)
            val payload = kotlinx.serialization.json.Json.parseToJsonElement(
                """{"session_id":"session","callback_data":"encoded","original_message_id":7,"original_chat_id":null}""",
            ).jsonObject
            for (body in listOf(agentCallbackEnvelope(), """{"success":false,"message":"synthetic denied","data":null}""")) {
                api.route = { exchange ->
                    assertEquals(payload, kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()))
                    exchange.reply(200, body)
                }
                assertEquals(kotlinx.serialization.json.Json.parseToJsonElement(body), service.callback(payload))
            }
        }
    }

    /** 停止必须同时检查业务成功与严格布尔，合法 stopped=false 不能当作停止失败。 */
    @Test fun agentStopDistinguishesNoTaskFromBusinessOrProtocolFailure() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val service = repo.agentConversationService(repo.agentConversationSession.value!!)
            for (stopped in listOf(true, false)) {
                api.route = { it.reply(200, """{"success":true,"data":{"stopped":$stopped}}""") }
                assertEquals(stopped, service.stop("session"))
            }
            for (body in listOf(
                """{"success":false,"message":"denied","data":{"stopped":true}}""",
                """{"success":true,"data":{"stopped":"true"}}""",
                """{"success":true,"data":{}}""",
            )) {
                api.route = { it.reply(200, body) }
                try { service.stop("session"); fail("不能将 HTTP 200 当作已停止") }
                catch (_: IllegalStateException) { }
            }
        }
    }

    /** 同身份同令牌重登撤销旧历史回执；旧 401 不能注销新登录。 */
    @Test fun agentLateHistoryAndUnauthorizedResponseCannotCrossIdenticalRelogin() = runBlocking {
        for (status in listOf(200, 401)) ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val old = repo.agentConversationSession.value!!
            val service = repo.agentConversationService(old)
            val entered = CountDownLatch(1); val release = CountDownLatch(1)
            api.route = { exchange ->
                if (exchange.requestURI.path.endsWith("/sessions/session")) {
                    entered.countDown(); check(release.await(15, TimeUnit.SECONDS))
                    exchange.reply(status, if (status == 200) agentHistoryEnvelope() else """{"detail":"expired synthetic token"}""")
                } else exchange.reply(200, "{}")
            }
            val pending = async(kotlinx.coroutines.Dispatchers.IO) { service.history("session") }
            try {
                assertTrue(entered.await(8, TimeUnit.SECONDS))
                api.login(repo, "a")
                val current = repo.agentConversationSession.value!!
                assertNotSame(old, current)
                assertFalse(repo.isAgentConversationSessionCurrent(old))
                release.countDown()
                try { pending.await(); fail("旧历史不能交给新登录") }
                catch (_: kotlinx.coroutines.CancellationException) { }
                assertTrue(repo.session.value is SessionState.Authenticated)
                assertSame(current, repo.agentConversationSession.value)
            } finally { release.countDown(); pending.cancel() }
        }
    }

    /** 水合保持资格与唯一 Controller；同身份重登会清理旧私有状态并创建新 Controller。 */
    @Test fun agentControllerCacheFollowsAuthGenerationRatherThanIdentityStrings() = runBlocking {
        java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            ApiFixture().use { api ->
                val repo = repository(); api.login(repo, "a")
                val first = repo.agentConversationSession.value!!
                val controller = repo.agentConversationController(first, "session", dispatcher)!!
                repo.hydrateAuthenticatedSession()
                assertSame(first, repo.agentConversationSession.value)
                assertSame(controller, repo.agentConversationController(first, "different-initial", dispatcher))
                api.login(repo, "a")
                val second = repo.agentConversationSession.value!!
                assertNotSame(first, second)
                assertNull(repo.agentConversationController(first, "session", dispatcher))
                kotlinx.coroutines.withTimeout(5_000) { while (!controller.state.value.disposed) kotlinx.coroutines.delay(10) }
                assertTrue(controller.messages.isEmpty())
                val fresh = repo.agentConversationController(second, "session", dispatcher)!!
                assertNotSame(controller, fresh)
                kotlinx.coroutines.withContext(dispatcher) { fresh.dispose() }
            }
        }
    }

    /** Agent 的固定认证回调不能在 IO 重新捕获，当前 401 仍准确撤销本代次。 */
    @Test fun agentRequestsPinAuthFailureHandlerBeforeIoDispatch() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val snapshot = repo.agentConversationSession.value!!
            val recaptures = java.util.concurrent.atomic.AtomicInteger()
            repo.transport.authFailureHandlerProvider = { _, _ -> recaptures.incrementAndGet(); error("must stay pinned") }
            api.route = { it.reply(401, """{"detail":"expired synthetic token"}""") }
            try { repo.agentConversationService(snapshot).history("session"); fail("旧认证必须失败") }
            catch (_: kotlinx.coroutines.CancellationException) { }
            assertEquals(0, recaptures.get())
            assertTrue(repo.session.value is SessionState.NeedsLogin)
            assertNull(repo.agentConversationSession.value)
        }
    }

    /** 目录成功空集合与失败明确不同，删除也不能只检查 HTTP 状态。 */
    @Test fun agentDirectoriesAndDeleteRequireBusinessSuccess() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val snapshot = repo.agentConversationSession.value!!
            api.route = { it.reply(200, """{"success":true,"data":[]}""") }
            assertTrue(repo.fetchAgentCommands(snapshot).isEmpty())
            assertTrue(repo.fetchAgentSessions(snapshot = snapshot).isEmpty())
            api.route = { it.reply(200, """{"success":false,"message":"denied","data":null}""") }
            try { repo.fetchAgentCommands(snapshot); fail("目录失败不能显示无指令") }
            catch (_: IllegalStateException) { }
            try { repo.fetchAgentSessions(snapshot = snapshot); fail("目录失败不能显示无会话") }
            catch (_: IllegalStateException) { }
            assertFalse(repo.deleteAgentSession("session", snapshot))
            api.route = { it.reply(200, """{"success":true,"message":"done","data":null}""") }
            assertTrue(repo.deleteAgentSession("session", snapshot))
        }
    }

    /** 上传结果完整校验摘要、大小和 ready 状态，再提供可发送的真实引用。 */
    @Test fun agentUploadRequiresCanonicalReceiptMatchingCompleteBytes() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val snapshot = repo.agentConversationSession.value!!
            val bytes = "synthetic attachment".toByteArray()
            val digest = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it.toInt() and 0xff) }
            val item = """{"kind":"file","url":"/api/v1/message/agent/file/synthetic","ref":"/api/v1/message/agent/file/synthetic","name":"synthetic.txt","mime_type":"text/plain","size":${bytes.size},"sha256":"$digest","status":"ready"}"""
            api.route = { it.reply(200, """{"success":true,"data":$item}""") }
            val uploaded = repo.uploadAgentAttachment("session", "synthetic.txt", "text/plain", bytes, snapshot)!!
            assertEquals(digest, uploaded.sha256)
            assertEquals(bytes.size.toLong(), uploaded.size)
            assertEquals("${api.base}/a/api/v1/message/agent/file/synthetic", uploaded.url)
            for (bad in listOf(item.replace(digest, "0".repeat(64)), item.replace("ready", "pending"), item.replace("\"sha256\":\"$digest\",", ""))) {
                api.route = { it.reply(200, """{"success":true,"data":$bad}""") }
                assertNull(repo.uploadAgentAttachment("session", "synthetic.txt", "text/plain", bytes, snapshot))
            }
        }
    }

    /** 真实 Repository / HTTP / Controller 回调只续发一次且没有展示快照 PUT。 */
    @Test fun agentCanonicalControllerConsumesRealHistoryCallbackAndUniqueStream() = runBlocking {
        java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            ApiFixture().use { api ->
                val repo = repository(); api.login(repo, "a")
                val requests = CopyOnWriteArrayList<Pair<String, String>>()
                val followUps = CopyOnWriteArrayList<kotlinx.serialization.json.JsonObject>()
                val callbacks = java.util.concurrent.atomic.AtomicInteger()
                api.route = { exchange ->
                    val path = exchange.requestURI.path
                    requests += exchange.requestMethod to path
                    when {
                        path.endsWith("/sessions/session") -> exchange.reply(200, agentHistoryEnvelope())
                        path.endsWith("/callback") -> {
                            callbacks.incrementAndGet()
                            val request = kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                            assertEquals(kotlinx.serialization.json.JsonPrimitive(7), request["original_message_id"])
                            assertEquals(kotlinx.serialization.json.JsonNull, request["original_chat_id"])
                            exchange.reply(200, agentCallbackEnvelope())
                        }
                        path.endsWith("/stream") -> {
                            followUps += kotlinx.serialization.json.Json.parseToJsonElement(exchange.requestBody.bufferedReader().readText()).jsonObject
                            exchange.responseHeaders.add("Content-Type", "text/event-stream; charset=utf-8")
                            exchange.reply(200, "data: {\"type\":\"start\",\"session_id\":\"session\",\"assistant_message_id\":\"follow-up\"}\n\ndata: {\"type\":\"delta\",\"assistant_message_id\":\"follow-up\",\"content\":\"completed\"}\n\ndata: {\"type\":\"done\",\"assistant_message_id\":\"follow-up\"}\n\n")
                        }
                        else -> exchange.reply(404, "{}")
                    }
                }
                val controller = repo.agentConversationController(repo.agentConversationSession.value!!, "session", dispatcher)!!
                try {
                    kotlinx.coroutines.withContext(dispatcher) { controller.attachPresentation(); controller.openSession("session") }
                    kotlinx.coroutines.withTimeout(5_000) { while (controller.state.value.loading) kotlinx.coroutines.delay(10) }
                    kotlinx.coroutines.withContext(dispatcher) {
                        assertEquals(2, controller.messages.size)
                        val message = controller.messages.first()
                        assertTrue(controller.choose("choice", message.uiId, "encoded", kotlinx.serialization.json.JsonPrimitive(7), kotlinx.serialization.json.JsonNull))
                        assertFalse(controller.choose("choice", message.uiId, "encoded"))
                    }
                    kotlinx.coroutines.withTimeout(5_000) { while (controller.state.value.pendingChoiceIds.isNotEmpty() || controller.state.value.busy) kotlinx.coroutines.delay(10) }
                    kotlinx.coroutines.withContext(dispatcher) {
                        assertEquals(1, callbacks.get())
                        assertEquals(1, followUps.size)
                        val payload = followUps.single()
                        assertEquals(kotlinx.serialization.json.JsonPrimitive(false), payload["echo_user"])
                        assertEquals(kotlinx.serialization.json.JsonPrimitive(7), payload["original_message_id"])
                        assertEquals(kotlinx.serialization.json.JsonNull, payload["original_chat_id"])
                        assertEquals("selected", controller.messages.first().choices.single().status)
                        assertEquals("completed", controller.messages.last().content)
                        assertEquals("done", controller.messages.last().status)
                        assertEquals(0, controller.messages.count { it.role == "user" })
                    }
                    assertFalse(requests.any { it.first == "PUT" || it.second.endsWith("/display") })
                } finally { kotlinx.coroutines.withContext(dispatcher) { controller.dispose() } }
            }
        }
    }

    /** 外来无正文 done 不能关闭真实 POST 流，历史和并行目标都只产生恢复提示。 */
    @Test fun agentControllerForeignDoneWithoutBodyKeepsRealStreamsOpen() = runBlocking {
        for (target in listOf("history-wire", "parallel-wire")) {
            assertAgentControllerSseBoundary("""{"type":"done","assistant_message_id":"$target"}""")
        }
    }

    /** 外来 done 的正文既不能写入旧消息，也不能使当前请求丢掉自有后续工具和正文。 */
    @Test fun agentControllerForeignDoneWithBodyKeepsRealStreamsOpen() = runBlocking {
        for (target in listOf("history-wire", "parallel-wire")) {
            assertAgentControllerSseBoundary("""{"type":"done","assistant_message_id":"$target","message":"不得写入的外来正文"}""")
        }
    }

    /** 外来 error 不冒充所属请求失败，当前与并行真实 Call 在自有终态前保持开放。 */
    @Test fun agentControllerForeignErrorKeepsRealStreamsOpen() = runBlocking {
        for (target in listOf("history-wire", "parallel-wire")) {
            assertAgentControllerSseBoundary("""{"type":"error","assistant_message_id":"$target","message":"不得展示的外来失败"}""")
        }
    }

    /** 恢复提示不能吞掉稍后真正属于当前请求的 error，其他真实流仍继续完成。 */
    @Test fun agentControllerOwnedErrorAfterForeignTerminalStillFailsRealStream() = runBlocking {
        assertAgentControllerSseBoundary(
            """{"type":"error","assistant_message_id":"history-wire","message":"外来失败"}""", ending = "error",
        )
    }

    /** 忽略外来 done 后的真实 EOF 仍是未完成回复，不能把工具或部分正文伪装为成功。 */
    @Test fun agentControllerEofAfterForeignTerminalStillFailsRealStream() = runBlocking {
        assertAgentControllerSseBoundary("""{"type":"done","assistant_message_id":"history-wire"}""", ending = "EOF")
    }

    /** 外来身份不豁免整帧结构校验，坏身份、坏正文和缺失错误正文仍只取消所属真实 Call。 */
    @Test fun agentControllerMalformedTerminalStillCancelsOnlyItsRealStream() = runBlocking {
        for (frame in listOf(
            """{"type":"done","assistant_message_id":false}""",
            """{"type":"error","assistant_message_id":"history-wire","message":{"unsafe":"不得展示的坏帧"}}""",
            """{"type":"error","assistant_message_id":"history-wire"}""",
        )) assertAgentControllerSseBoundary(frame, malformed = true)
    }

    /**
     * 通过真实登录、历史 HTTP、分阶段 SSE、Rust 分帧与缓存 Controller 验证终态边界。
     * 每批字节先 flush，再等待生产呈现状态确认；自有尾帧只在断言开放状态后由测试放行。
     */
    private suspend fun assertAgentControllerSseBoundary(
        foreignFrame: String,
        ending: String = "done",
        malformed: Boolean = false,
    ) {
        java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            AgentControllerSseFixture().use { api ->
                val repo = repository()
                api.observeTransport(repo.transport)
                val url = repo.connectServer("${api.base}/a").getOrThrow()
                check(repo.login(url, "synthetic-member", "synthetic-password") is LoginOutcome.Success)
                val controller = repo.agentConversationController(repo.agentConversationSession.value!!, "session", dispatcher)!!
                try {
                    withContext(dispatcher) { controller.attachPresentation(); controller.openSession("session") }
                    awaitAgentControllerState(controller, dispatcher) { !controller.state.value.loading }
                    val historyBefore = withContext(dispatcher) {
                        assertEquals(listOf("history-wire"), controller.messages.map { it.id })
                        AgentConversationCodec.encodeMessage(controller.messages.single())
                    }
                    withContext(dispatcher) { assertTrue(controller.send(buildJsonObject { put("text", "main") })) }
                    val main = api.stream("main")
                    main.write(
                        """{"type":"start","session_id":"session","assistant_message_id":"current-wire"}""",
                        """{"type":"delta","assistant_message_id":"current-wire","content":"当前前段"}""",
                        """{"type":"thinking","assistant_message_id":"current-wire","status":"running","started_at":1001}""",
                        """{"type":"tool","assistant_message_id":"current-wire","tool_id":"current-tool","tool_name":"search","message":"当前查询","status":"running"}""",
                    )
                    awaitAgentControllerState(controller, dispatcher) {
                        controller.messages.any { it.id == "current-wire" && it.tools.singleOrNull()?.status == "running" }
                    }
                    withContext(dispatcher) { assertTrue(controller.send(buildJsonObject { put("text", "parallel") })) }
                    val parallel = api.stream("parallel")
                    parallel.write(
                        """{"type":"start","session_id":"session","assistant_message_id":"parallel-wire"}""",
                        """{"type":"delta","assistant_message_id":"parallel-wire","content":"并行前段"}""",
                        """{"type":"tool","assistant_message_id":"parallel-wire","tool_id":"parallel-tool","tool_name":"search","message":"并行查询","status":"running"}""",
                    )
                    awaitAgentControllerState(controller, dispatcher) {
                        controller.messages.any { it.id == "parallel-wire" && it.tools.singleOrNull()?.status == "running" }
                    }
                    val before = withContext(dispatcher) { AgentConversationCodec.encodeMessages(controller.messages) }
                    val parallelBefore = withContext(dispatcher) {
                        AgentConversationCodec.encodeMessage(controller.messages.single { it.id == "parallel-wire" })
                    }
                    main.write(foreignFrame)
                    awaitAgentControllerState(controller, dispatcher) { controller.state.value.notice.isNotEmpty() }
                    val currentCall = api.call("main")
                    val parallelCall = api.call("parallel")
                    withContext(dispatcher) {
                        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(controller.messages.first()))
                        assertEquals(parallelBefore,
                            AgentConversationCodec.encodeMessage(controller.messages.single { it.id == "parallel-wire" }))
                        assertTrue(controller.state.value.busy)
                        if (malformed) {
                            assertEquals("智能助手响应格式无效，已停止接收本次回复。", controller.state.value.notice)
                            assertTrue(controller.state.value.noticeIsError)
                            assertEquals("error", controller.messages.single { it.id == "current-wire" }.status)
                            assertEquals("当前前段", controller.messages.single { it.id == "current-wire" }.content)
                        } else {
                            assertEquals("会话内容身份发生变化，请重新打开会话记录。", controller.state.value.notice)
                            assertTrue(controller.state.value.noticeIsError)
                            assertEquals("外来终态不能修改任何消息、工具或思考状态", before,
                                AgentConversationCodec.encodeMessages(controller.messages))
                        }
                    }
                    if (malformed) {
                        currentCall.awaitFinished()
                        assertTrue(currentCall.call.isCanceled())
                    } else {
                        assertFalse("外来终态不能取消实际 Call", currentCall.call.isCanceled())
                        assertEquals(0, currentCall.terminations.get())
                        if (ending == "done") main.write(
                            """{"type":"tool","assistant_message_id":"current-wire","tool_id":"current-tool","tool_name":"search","message":"完成","status":"done"}""",
                            """{"type":"delta","assistant_message_id":"current-wire","content":"自有后段"}""",
                            """{"type":"done","assistant_message_id":"current-wire"}""",
                        ) else if (ending == "error") main.write(
                            """{"type":"error","assistant_message_id":"current-wire","message":"所属请求执行失败"}""",
                        )
                        main.finish()
                        awaitAgentControllerState(controller, dispatcher) {
                            controller.messages.single { it.id == "current-wire" }.status == if (ending == "done") "done" else "error"
                        }
                        currentCall.awaitFinished()
                        assertEquals(0, currentCall.failures.get())
                        withContext(dispatcher) {
                            val own = controller.messages.single { it.id == "current-wire" }
                            assertEquals(if (ending == "done") "当前前段自有后段" else "当前前段", own.content)
                            assertEquals(if (ending == "done") "done" else "error", own.tools.single().status)
                            assertEquals(false, own.thinking)
                            assertEquals(when (ending) {
                                "error" -> "所属请求执行失败"
                                "EOF" -> "智能助手连接中断，请重新打开会话记录。"
                                else -> "会话内容身份发生变化，请重新打开会话记录。"
                            }, controller.state.value.notice)
                            assertTrue(controller.state.value.noticeIsError)
                            assertTrue("当前终态不能结束另一真实请求", controller.state.value.busy)
                        }
                    }
                    assertFalse("并行 Call 不受当前拒绝或失败影响", parallelCall.call.isCanceled())
                    assertEquals(0, parallelCall.terminations.get())
                    withContext(dispatcher) {
                        assertEquals(parallelBefore,
                            AgentConversationCodec.encodeMessage(controller.messages.single { it.id == "parallel-wire" }))
                    }
                    parallel.write(
                        """{"type":"tool","assistant_message_id":"parallel-wire","tool_id":"parallel-tool","tool_name":"search","message":"完成","status":"done"}""",
                        """{"type":"delta","assistant_message_id":"parallel-wire","content":"并行后段"}""",
                        """{"type":"done","assistant_message_id":"parallel-wire"}""",
                    )
                    parallel.finish()
                    val recovery = if (malformed || ending == "EOF") api.history() else null
                    if (recovery == null) awaitAgentControllerState(controller, dispatcher) { !controller.state.value.busy }
                    else withContext(dispatcher) { assertTrue(controller.state.value.busy) }
                    parallelCall.awaitFinished()
                    assertEquals(1, currentCall.terminations.get())
                    assertEquals(1, parallelCall.terminations.get())
                    assertEquals(0, parallelCall.failures.get())
                    withContext(dispatcher) {
                        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(controller.messages.first()))
                        val other = controller.messages.single { it.id == "parallel-wire" }
                        assertEquals("并行前段并行后段", other.content)
                        assertEquals("done", other.status)
                        assertEquals("done", other.tools.single().status)
                    }
                    val expectedRequests = listOf(
                        "GET" to "/a/api/v1/message/agent/history-capabilities",
                        "GET" to "/a/api/v1/message/agent/sessions/session",
                        "POST" to "/a/api/v1/message/agent/stream",
                        "POST" to "/a/api/v1/message/agent/stream",
                    ) + if (recovery == null) emptyList() else listOf("GET" to "/a/api/v1/message/agent/sessions/session")
                    assertEquals(expectedRequests, api.requests.filter { it.second.contains("/message/agent/") })
                    if (recovery != null) {
                        recovery.reply(false, "后台最终确认")
                        awaitAgentControllerState(controller, dispatcher) { !controller.state.value.busy }
                    }
                } finally { withContext(dispatcher) { controller.dispose() } }
            }
        }
    }

    /** 发完马上退出，后台 SSE 改名后重进仍复用原对话，主动新建才清除编号。 */
    @Test fun agentReentryKeepsBackgroundReplyAndScopedSessionId() = runBlocking {
        java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            AgentControllerSseFixture().use { api ->
                val repo = repository()
                val url = repo.connectServer("${api.base}/a").getOrThrow()
                check(repo.login(url, "synthetic-member", "synthetic-password") is LoginOutcome.Success)
                val snapshot = repo.agentConversationSession.value!!
                val controller = repo.agentConversationController(snapshot, "session", dispatcher)!!
                try {
                    withContext(dispatcher) {
                        val owner = controller.attachPresentation()
                        assertNull(repo.lastAgentSessionId(snapshot))
                        assertTrue(controller.send(buildJsonObject { put("text", "main") }))
                        controller.detachPresentation(owner)
                        assertEquals("session", repo.lastAgentSessionId(snapshot))
                    }
                    val stream = api.stream("main")
                    stream.write("""{"type":"start","session_id":"canonical","assistant_message_id":"wire"}""",
                        """{"type":"delta","content":"前段"}""")
                    awaitAgentControllerState(controller, dispatcher) { controller.messages.last().content == "前段" }
                    withContext(dispatcher) {
                        val saved = requireNotNull(repo.lastAgentSessionId(snapshot))
                        assertEquals("canonical", saved)
                        val reopened = repo.agentConversationController(snapshot, saved, dispatcher)!!
                        assertSame(controller, reopened)
                        reopened.attachPresentation()
                        assertEquals(listOf("main", "前段"), reopened.messages.map { it.content })
                    }
                    stream.write("""{"type":"delta","content":"后段"}""", """{"type":"done"}""")
                    stream.finish()
                    awaitAgentControllerState(controller, dispatcher) { !controller.state.value.busy }
                    withContext(dispatcher) {
                        assertEquals(listOf("main", "前段后段"), controller.messages.map { it.content })
                        assertEquals(listOf(
                            "GET" to "/a/api/v1/message/agent/history-capabilities",
                            "POST" to "/a/api/v1/message/agent/stream",
                        ), api.requests.filter { it.second.contains("/message/agent/") })
                        controller.newSession("fresh")
                        assertNull(repo.lastAgentSessionId(snapshot))
                    }
                } finally { withContext(dispatcher) { controller.dispose() } }
            }
        }
    }

    /** 真实 Repository 与 HTTP 断流后必须自动 GET，true 继续等待，false 恢复落盘结果。 */
    @Test fun agentProcessingRecoveryUsesRealHistoryAfterEof() = runBlocking {
        assertAgentProcessingRecoveryOverHttp(initial = false, malformed = false)
    }

    /** 真实 stop=false 只代表没有 worker；Controller 必须 GET 最终详情并合并后台完整答复。 */
    @Test fun agentStopFalseReconcilesFinalHistoryOverRealHttp() = runBlocking {
        java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            AgentControllerSseFixture(stagedHistory = true).use { api ->
                val repo = repository(); api.observeTransport(repo.transport)
                val url = repo.connectServer("${api.base}/a").getOrThrow()
                check(repo.login(url, "synthetic-member", "synthetic-password") is LoginOutcome.Success)
                val controller = repo.agentConversationController(
                    repo.agentConversationSession.value!!, "session", dispatcher,
                )!!
                try {
                    withContext(dispatcher) { controller.attachPresentation(); controller.openSession("session") }
                    api.history().reply(false, "之前历史")
                    awaitAgentControllerState(controller, dispatcher) { !controller.state.value.loading }
                    withContext(dispatcher) {
                        assertTrue(controller.send(buildJsonObject { put("text", "main") }))
                    }
                    val main = api.stream("main")
                    main.write("""{"type":"delta","content":"断流前正文"}""")
                    awaitAgentControllerState(controller, dispatcher) {
                        controller.messages.any { it.content == "断流前正文" }
                    }
                    withContext(dispatcher) { controller.stop() }
                    val pendingStop = api.stop()
                    withContext(dispatcher) { assertTrue(controller.state.value.busy) }
                    pendingStop.reply("false")
                    val reconciliation = api.history()
                    withContext(dispatcher) {
                        assertTrue(controller.state.value.busy)
                        assertTrue(controller.state.value.backgroundStatusPending)
                        assertEquals(
                            "当前没有可停止的后台任务，正在同步会话记录。",
                            controller.state.value.notice,
                        )
                        assertTrue(controller.messages.any { it.content == "断流前正文" })
                    }
                    reconciliation.reply(false, "后台已完成的最终答复")
                    awaitAgentControllerState(controller, dispatcher) { !controller.state.value.busy }
                    withContext(dispatcher) {
                        assertEquals(listOf("后台已完成的最终答复", "main", "断流前正文"), controller.messages.map { it.content })
                        assertEquals(controller.messages[1].uiId, controller.state.value.unconfirmedStart)
                        assertEquals("会话记录已同步，当前没有后台任务。", controller.state.value.notice)
                    }
                    val agentRequests = api.requests.filter { it.second.contains("/message/agent/") }
                    assertEquals(listOf(
                        "GET" to "/a/api/v1/message/agent/history-capabilities",
                        "GET" to "/a/api/v1/message/agent/sessions/session",
                        "POST" to "/a/api/v1/message/agent/stream",
                        "POST" to "/a/api/v1/message/agent/sessions/session/stop",
                        "GET" to "/a/api/v1/message/agent/sessions/session",
                    ), agentRequests)
                    assertEquals(1, api.maxHistoryInFlight.get())
                } finally { withContext(dispatcher) { controller.dispose() } }
            }
        }
    }

    /** 初始 busy 加真实坏帧后，HTTP、业务、JSON 与 processing 类型错误都不能伪装为 false。 */
    @Test fun agentProcessingRecoveryRejectsFailedHistoryOverRealHttp() = runBlocking {
        assertAgentProcessingRecoveryOverHttp(initial = true, malformed = true, failures = listOf(
            500 to """{"success":false,"message":"synthetic HTTP failure"}""",
            200 to "{broken}",
            200 to """{"success":true,"data":{"session_id":"session","messages":[],"is_processing":"false"}}""",
        ))
    }

    /** 独立真实服务只安排响应，恢复 GET、严格 codec、真实 SSE 取消与唯一 Controller 均执行生产代码。 */
    private suspend fun assertAgentProcessingRecoveryOverHttp(
        initial: Boolean, malformed: Boolean, failures: List<Pair<Int, String>> = emptyList(),
    ) {
        java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            AgentControllerSseFixture(stagedHistory = true).use { api ->
                val repo = repository()
                api.observeTransport(repo.transport)
                val url = repo.connectServer("${api.base}/a").getOrThrow()
                check(repo.login(url, "synthetic-member", "synthetic-password") is LoginOutcome.Success)
                val controller = repo.agentConversationController(repo.agentConversationSession.value!!, "session", dispatcher)!!
                try {
                    withContext(dispatcher) { controller.attachPresentation(); controller.openSession("session") }
                    api.history().reply(initial, "历史保持")
                    awaitAgentControllerState(controller, dispatcher) { !controller.state.value.loading }
                    val initialCheck = if (initial) api.history() else null
                    withContext(dispatcher) { assertTrue(controller.send(buildJsonObject { put("text", "main") })) }
                    initialCheck?.reply(true)
                    val main = api.stream("main")
                    main.write("""{"type":"delta","content":"断线前正文"}""")
                    awaitAgentControllerState(controller, dispatcher) { controller.messages.any { it.content == "断线前正文" } }
                    if (malformed) main.write("""{"type":"delta","content":false}""") else main.finish()
                    var checking = api.history()
                    withContext(dispatcher) {
                        assertTrue(controller.state.value.busy)
                        assertFalse(controller.state.value.loading)
                        assertEquals("error", controller.messages.last().status)
                        assertTrue(controller.state.value.backgroundStatusPending)
                    }
                    for ((status, body) in failures) {
                        checking.replyRaw(body, status)
                        checking = api.history()
                        withContext(dispatcher) {
                            assertTrue(controller.state.value.busy)
                            assertTrue(controller.state.value.backgroundStatusPending)
                            assertEquals("断线前正文", controller.messages.last().content)
                        }
                    }
                    checking.reply(true)
                    api.history().reply(false, "后台完成结果")
                    awaitAgentControllerState(controller, dispatcher) { !controller.state.value.busy }
                    withContext(dispatcher) {
                        assertEquals(listOf("后台完成结果", "main", "断线前正文"), controller.messages.map { it.content })
                        assertEquals(controller.messages[1].uiId, controller.state.value.unconfirmedStart)
                        assertTrue(controller.state.value.noticeIsError)
                    }
                    val agentRequests = api.requests.filter { it.second.contains("/message/agent/") }
                    assertEquals(1, agentRequests.count { it.first == "POST" })
                    assertEquals(1, agentRequests.count { it.second.endsWith("/history-capabilities") })
                    assertEquals(4 + (if (initial) 1 else 0) + failures.size, agentRequests.count { it.first == "GET" })
                    assertTrue(agentRequests.all { it.second.endsWith("/history-capabilities") || it.second.endsWith("/stream") || it.second.endsWith("/sessions/session") })
                } finally { withContext(dispatcher) { controller.dispose() } }
            }
        }
    }

    /** 实际旧 GET 的 socket 尚未应答时不能发第二个 quiet GET，新主流仍正常接收。 */
    @Test fun agentProcessingRecoveryKeepsRealGetFlightAcrossDetachAndNewSend(): Unit = runBlocking {
        java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            AgentControllerSseFixture(stagedHistory = true).use { api ->
                val repo = repository(); api.observeTransport(repo.transport)
                val url = repo.connectServer("${api.base}/a").getOrThrow()
                check(repo.login(url, "synthetic-member", "synthetic-password") is LoginOutcome.Success)
                val c = repo.agentConversationController(repo.agentConversationSession.value!!, "session", dispatcher)!!
                try {
                    withContext(dispatcher) { c.attachPresentation(); c.openSession("session") }
                    api.history().reply(false, "历史")
                    awaitAgentControllerState(c, dispatcher) { !c.state.value.loading }
                    withContext(dispatcher) { c.send(buildJsonObject { put("text", "main") }) }
                    api.stream("main").finish()
                    val old = api.history()
                    withContext(dispatcher) {
                        c.detachPresentation(c.state.value.presentationEpoch); c.attachPresentation()
                        assertTrue(c.send(buildJsonObject { put("text", "parallel") }))
                    }
                    val fresh = api.stream("parallel")
                    fresh.write("""{"type":"delta","content":"新正文"}""", """{"type":"done"}""")
                    awaitAgentControllerState(c, dispatcher) { c.messages.any { it.content == "新正文" && it.status == "done" } }
                    val doneRevision = withContext(dispatcher) { c.state.value.revision }
                    fresh.finish(); api.call("parallel").awaitFinished()
                    awaitAgentControllerState(c, dispatcher) { c.state.value.revision >= doneRevision + 2 }
                    assertEquals(2, api.requests.count { it.first == "GET" && it.second.endsWith("/sessions/session") })
                    assertEquals(2, api.historyCalls.size)
                    assertFalse(api.historyCalls.last().isCanceled())
                    old.reply(false, "旧false历史")
                    val checking = api.history()
                    withContext(dispatcher) {
                        assertTrue(c.state.value.busy)
                        assertTrue(c.messages.any { it.content == "新正文" })
                        assertFalse(c.messages.any { it.content == "旧false历史" })
                    }
                    checking.reply(false, "新落盘")
                    awaitAgentControllerState(c, dispatcher) { !c.state.value.busy }
                    assertEquals(1, api.maxHistoryInFlight.get())
                } finally { withContext(dispatcher) { c.dispose() } }
            }
        }
    }

    /** 真实停止 HTTP 的旧 A 回执不能写入返回后的新 A，迟到历史也须等待全新 GET。 */
    @Test fun agentProcessingRecoveryRejectsOldStopReceiptAfterSessionRoundTrip(): Unit = runBlocking {
        for (outcome in listOf("true", "false", "failure")) for (oldProcessing in listOf(true, false)) {
            java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
                AgentControllerSseFixture(stagedHistory = true).use { api ->
                    val repo = repository(); api.observeTransport(repo.transport)
                    val url = repo.connectServer("${api.base}/a").getOrThrow()
                    check(repo.login(url, "synthetic-member", "synthetic-password") is LoginOutcome.Success)
                    val c = repo.agentConversationController(repo.agentConversationSession.value!!, "session", dispatcher)!!
                    try {
                        withContext(dispatcher) { c.attachPresentation(); c.stop() }
                        val pending = api.stop()
                        withContext(dispatcher) { c.newSession("other"); c.openSession("session") }
                        val oldHistory = api.history()
                        val beforeReceipt = withContext(dispatcher) {
                            assertFalse(c.send(buildJsonObject { put("text", "旧停止仍在途") }))
                            c.state.value.revision to c.state.value.notice
                        }
                        pending.reply(outcome)
                        awaitAgentControllerState(c, dispatcher) { c.state.value.revision > beforeReceipt.first }
                        withContext(dispatcher) {
                            assertTrue(c.state.value.busy)
                            assertEquals(beforeReceipt.second, c.state.value.notice)
                            assertTrue(c.messages.isEmpty())
                        }
                        oldHistory.reply(oldProcessing, "旧详情不可复活")
                        val checking = api.history()
                        withContext(dispatcher) {
                            assertTrue(c.state.value.busy); assertTrue(c.state.value.backgroundStatusPending)
                            assertFalse(c.state.value.loading)
                            assertTrue(c.messages.isEmpty())
                            // 没有新内容时，等待停止归属复核不得声称收到新消息。
                            assertEquals("", c.state.value.notice)
                        }
                        checking.reply(false, "新A权威结果")
                        awaitAgentControllerState(c, dispatcher) { !c.state.value.busy }
                        withContext(dispatcher) { assertEquals("新A权威结果", c.messages.single().content) }
                        val requests = api.requests.filter { it.second.contains("/message/agent/") }
                        assertEquals(listOf(
                            "POST" to "/a/api/v1/message/agent/sessions/session/stop",
                            "GET" to "/a/api/v1/message/agent/history-capabilities",
                            "GET" to "/a/api/v1/message/agent/sessions/session",
                            "GET" to "/a/api/v1/message/agent/sessions/session",
                        ), requests)
                        assertEquals(1, api.maxHistoryInFlight.get())
                    } finally { withContext(dispatcher) { c.dispose() } }
                }
            }
        }
    }

    /** 真实回环网络覆盖首次 prepare、独立反馈与续流、回执确认、别名重入和无写入恢复。 */
    @Test fun agentVersionedRecoveryOverHttp() = runBlocking {
        java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            ApiFixture().use { api ->
                val repo = repository(); api.login(repo, "a")
                val snapshot = repo.agentConversationSession.value!!
                val controller = repo.agentConversationController(snapshot, "seed", dispatcher)!!
                val header = "X-MoviePilot-Agent-History"
                val epoch = "00000000-0000-4000-8000-000000000001"
                val ids = CopyOnWriteArrayList<String>()
                val calls = CopyOnWriteArrayList<String>()
                val server = "00000000-0000-4000-8000-000000000003"
                val second = "00000000-0000-4000-8000-000000000004"
                val card = agentHistoryEnvelope().substringAfter("\"messages\":[").substringBeforeLast("]}}")
                /** 将指定客户端的提交与同一快照版本绑定。 */
                fun committed(id: String, revision: Int, messageIds: String) =
                    """{"client_turn_id":"$id","server_turn_id":"$server","display_state":"committed","message_ids":[$messageIds],"commit_revision":"$revision"}"""
                /** 将一次快照中的展示数组与查询回执一起发送。 */
                fun detail(revision: Int, receipts: String, messages: String) =
                    """{"success":true,"message":"","data":{"session_id":"session","client_session_id":"seed","is_processing":false,"messages":[$messages],"history_meta":{"version":2,"display_epoch":"$epoch","display_revision":"$revision","turn_receipts":[$receipts]}}}"""
                api.route = { exchange ->
                    val endpoint = exchange.requestURI.path.substringAfter("/message/agent/")
                    calls.add(exchange.requestMethod + " " + endpoint)
                    val version = exchange.requestHeaders.entries.singleOrNull { it.key.equals(header, true) }?.value
                    val content = exchange.requestBody.bufferedReader().readText()
                    if (endpoint != "history-capabilities") {
                        assertEquals(listOf("2"), version)
                        exchange.responseHeaders.add(header, "2")
                    }
                    when (endpoint) {
                        "history-capabilities" -> {
                            assertNull(version)
                            exchange.reply(200, """{"success":true,"message":"","data":{"history_versions":[2]}}""")
                        }
                        "sessions/prepare" -> {
                            assertEquals("""{"session_id":"seed"}""", content)
                            exchange.reply(200, detail(0, "", ""))
                        }
                        "stream", "callback" -> {
                            val body = Json.parseToJsonElement(content).jsonObject
                            assertEquals(epoch, body.getValue("expected_display_epoch").jsonPrimitive.content)
                            assertEquals("session", body.getValue("session_id").jsonPrimitive.content)
                            val id = body.getValue("client_turn_id").jsonPrimitive.content
                            assertTrue(AgentConversationCodec.isHistoryUuid(id)); assertTrue(ids.addIfAbsent(id))
                            if (endpoint == "callback") {
                                val meta = """{"version":2,"display_epoch":"$epoch","display_revision":"2","turn_receipts":[${committed(id, 2, "\"selection\"")}]}"""
                                exchange.reply(200, agentCallbackEnvelope().dropLast(2) +
                                    ""","selection_message_id":"selection","history_meta":$meta}}""")
                            } else {
                                val first = ids.size == 1
                                assertEquals(first.toString(), body.getValue("echo_user").jsonPrimitive.content)
                                val input = if (first) ""","input_message_id":"u"""" else ""","input_message_id":"selection""""
                                val turn = """{"client_turn_id":"$id","server_turn_id":"$server","display_state":"accepted","message_ids":[],"commit_revision":null,"display_epoch":"$epoch","display_revision":"${ids.size - 1}","replayed":false$input}"""
                                exchange.responseHeaders.add("Content-Type", "text/event-stream")
                                exchange.reply(200, """data: {"type":"start","session_id":"session","assistant_message_id":"wire${ids.size}","turn":$turn}""" +
                                    "\n\ndata: {\"type\":\"delta\",\"content\":\"本地\"}\n\ndata: {\"type\":\"done\"}\n\n")
                            }
                        }
                        "sessions/session" -> {
                            if (ids.size == 1) {
                                assertEquals("client_turn_id=" + ids[0], exchange.requestURI.query)
                                exchange.reply(200, detail(1, committed(ids[0], 1, "\"u\",\"assistant\""),
                                    """{"id":"u","role":"user","createdAt":0,"content":"已保存"},$card"""))
                            } else if (exchange.requestURI.query == "client_turn_id=" + ids.last()) {
                                exchange.reply(200, detail(3, committed(ids.last(), 3, "\"wire3\""),
                                    """{"id":"wire3","role":"assistant","createdAt":1,"content":"最终答复"}"""))
                            } else {
                                assertEquals("client_turn_id=" + ids.first() + "&client_turn_id=$second", exchange.requestURI.query)
                                exchange.reply(200, detail(4, listOf(ids.first(), second).joinToString(",") {
                                    """{"client_turn_id":"$it","display_state":"unknown"}"""
                                }, ""))
                            }
                        }
                        else -> error("不应发送 $endpoint")
                    }
                }
                try {
                    withContext(dispatcher) {
                        controller.attachPresentation()
                        assertTrue(controller.send(buildJsonObject { put("text", "输入") }))
                    }
                    awaitAgentControllerState(controller, dispatcher) { controller.messages.firstOrNull()?.content == "已保存" }
                    withContext(dispatcher) {
                        assertEquals("session", repo.lastAgentSessionId(snapshot))
                        assertNull(controller.state.value.unconfirmedStart)
                        assertTrue(controller.choose("choice", controller.messages[1].uiId, "encoded"))
                    }
                    awaitAgentControllerState(controller, dispatcher) { controller.messages.singleOrNull()?.content == "最终答复" }
                    assertEquals(3, ids.size)
                    val read = repo.agentConversationService(snapshot).version2History("session", listOf(ids.first(), second))
                    assertEquals(2, read.historyMetadata!!.turnReceipts.size)
                    assertEquals(listOf("GET history-capabilities", "POST sessions/prepare", "POST stream", "GET sessions/session",
                        "POST callback", "POST stream", "GET sessions/session", "GET sessions/session"), calls.toList())
                } finally { withContext(dispatcher) { controller.dispose() } }
            }
        }
    }

    /** 在 Controller 的串行 owner 上等待实际呈现更新，不使用固定 sleep 代替网络阶段握手。 */
    private suspend fun awaitAgentControllerState(
        controller: AgentConversationController,
        dispatcher: CoroutineDispatcher,
        ready: () -> Boolean,
    ) = withTimeout(5_000) { withContext(dispatcher) { controller.state.first { ready() } } }

    /** 后端 status 和 title 在分页前生效，且业务失败不会变成空历史。 */
    @Test fun transferHistoryUsesServerPageTotalAndFilters() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.session.value as SessionState.Authenticated
            var refuse = false
            api.route = { exchange ->
                assertTrue(exchange.requestURI.path.endsWith("/history/transfer"))
                val query = exchange.requestURI.query.split('&').associate { it.substringBefore('=') to it.substringAfter('=') }
                assertEquals("false", query["status"])
                assertEquals("关键词", query["title"])
                assertEquals("30", query["count"])
                val page = requireNotNull(query["page"]).toInt()
                if (refuse) {
                    exchange.reply(200, """{"success":false,"message":"synthetic refused"}""")
                } else {
                    val first = (page - 1) * 30 + 1
                    val rows = (first..minOf(first + 29, 61)).joinToString(",") {
                        """{"id":$it,"title":"记录 $it","status":false}"""
                    }
                    exchange.reply(200, """{"success":true,"data":{"total":61,"list":[$rows]}}""")
                }
            }
            val records = (1..3).flatMap { page ->
                val (total, rows) = repo.fetchTransferHistory(" 关键词 ", page = page, count = 30,
                    status = false, expectedSession = owner)
                assertEquals(61, total)
                rows
            }
            assertEquals((1..61).toList(), records.map { it.id })
            assertTrue(records.none { it.status })
            refuse = true
            assertTrue(runCatching {
                repo.fetchTransferHistory("关键词", page = 2, count = 30, status = false, expectedSession = owner)
            }.isFailure)
        }
    }

    /** 分组队列按文件展示状态，兼容单条旧任务，并区分服务失败与合法空队列。 */
    @Test fun transferQueueDecodesGroupedTasksAndRejectsFailedRead() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository()
            api.login(repo, "a")
            val owner = repo.session.value as SessionState.Authenticated
            var body = """{"success":true,"data":[
                {"media":{"title_year":"示例剧集 (2026)"},"tasks":[
                    {"fileitem":{"path":"/downloads/一.mkv","name":"一.mkv","size":512},"state":"running"},
                    {"fileitem":{"path":"/downloads/二.mkv","name":"二.mkv"}}
                ]},
                {"title":"Legacy","src":"/old/file.mkv","state":"unknown-code"}
            ]}"""
            api.route = { exchange ->
                assertEquals("GET", exchange.requestMethod)
                assertTrue(exchange.requestURI.path.endsWith("/transfer/queue"))
                exchange.reply(200, body)
            }
            val rows = repo.fetchTransferQueue(owner)
            assertEquals(listOf("示例剧集 (2026)", "示例剧集 (2026)", "Legacy"), rows.map { it.title })
            assertEquals(listOf("/downloads/一.mkv", "/downloads/二.mkv", "/old/file.mkv"), rows.map { it.src })
            assertEquals(listOf("running", "waiting", "unknown-code"), rows.map { it.state })
            assertEquals(512L, rows.first().size)
            body = """{"success":false,"data":[],"message":"synthetic refused"}"""
            assertTrue(runCatching { repo.fetchTransferQueue(owner) }.isFailure)
            body = "[]"
            assertTrue(repo.fetchTransferQueue(owner).isEmpty())
        }
    }

    /** 同源附件保留资源 Cookie；即使同主机不同端口，跨源公开附件也不得携带实例凭据。 */
    @Test fun agentDownloadKeepsCanonicalBytesAndSameOriginCredentials() = runBlocking {
        ApiFixture().use { api ->
            MockWebServer().use { external ->
                external.start(java.net.InetAddress.getByName("127.0.0.1"), 0)
                val repo = repository(); api.login(repo, "a")
                val snapshot = repo.agentConversationSession.value!!
                val bytes = "complete synthetic bytes".toByteArray()
                val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it.toInt() and 0xff) }
                var refreshes = 0
                api.mediaSources = { exchange ->
                    assertEquals("Bearer synthetic-a-7", exchange.requestHeaders.entries
                        .firstOrNull { it.key.equals("Authorization", true) }?.value?.firstOrNull())
                    refreshes++
                    exchange.responseHeaders.add("Set-Cookie", "MoviePilot=synthetic-resource; Path=/; HttpOnly")
                    exchange.reply(200, "[]")
                }
                api.route = { exchange ->
                    val authorization = exchange.requestHeaders.entries.firstOrNull { it.key.equals("Authorization", true) }
                    assertNull(authorization)
                    val cookie = exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.firstOrNull()
                    if (cookie?.contains("MoviePilot=synthetic-resource") == true) exchange.reply(200, String(bytes))
                    else exchange.reply(401, """{"detail":"Resource token expired"}""")
                }
                val item = AgentAttachmentDto(url = "/api/v1/message/agent/file/synthetic", size = bytes.size.toLong(), sha256 = hash)
                assertArrayEquals(bytes, repo.fetchAgentAttachmentBytes(item, snapshot))
                assertNull(repo.fetchAgentAttachmentBytes(item.copy(sha256 = "0".repeat(64)), snapshot))
                val historical = item.copy(url = "message/agent/file/synthetic", size = 0)
                assertArrayEquals(bytes, repo.fetchAgentAttachmentBytes(historical, snapshot, declaredSize = null))
                assertNull(repo.fetchAgentAttachmentBytes(historical, snapshot))
                assertNull(repo.fetchAgentAttachmentBytes(item.copy(size = item.size + 1), snapshot))
                external.enqueue(MockResponse().setBody(okio.Buffer().write(bytes))
                    .setHeader("Set-Cookie", "MoviePilot=synthetic-external; Path=/; HttpOnly"))
                // MockWebServer.url 默认用 localhost；显式统一 IP 才真正覆盖 Cookie 忽略端口的边界。
                val externalUrl = external.url("/public").newBuilder().host("127.0.0.1").build()
                assertEquals(URI(api.base).host, externalUrl.host)
                assertFalse(URI(api.base).port == externalUrl.port)
                assertArrayEquals(bytes, repo.fetchAgentAttachmentBytes(item.copy(url = externalUrl.toString()), snapshot))
                val externalRequest = external.takeRequest(3, TimeUnit.SECONDS)!!
                assertNull(externalRequest.getHeader("Authorization"))
                assertNull(externalRequest.getHeader("Cookie"))
                // 跨源响应即使同主机，也不得污染后续实例请求所用的资源 Cookie。
                assertArrayEquals(bytes, repo.fetchAgentAttachmentBytes(item, snapshot))
                assertEquals(1, refreshes)
                assertTrue(repo.isAgentConversationSessionCurrent(snapshot))
            }
        }
    }

    /** 下载和上传返回时重新核对原代次，迟到 200 / 401 都不能写到同身份重登后的页面。 */
    @Test fun agentLateAttachmentResponsesCannotCrossIdenticalRelogin() = runBlocking {
        for (upload in listOf(false, true)) for (status in listOf(200, 401)) ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val snapshot = repo.agentConversationSession.value!!
            val bytes = "synthetic bytes".toByteArray()
            val digest = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it.toInt() and 0xff) }
            val entered = CountDownLatch(1); val release = CountDownLatch(1)
            api.route = { exchange ->
                if (exchange.requestURI.path.contains("/message/agent/")) {
                    entered.countDown(); check(release.await(15, TimeUnit.SECONDS))
                    val body = if (!upload) String(bytes) else """{"success":true,"data":{"kind":"file","url":"/file","ref":"/file","size":${bytes.size},"sha256":"$digest","status":"ready"}}"""
                    exchange.reply(status, if (status == 200) body else """{"detail":"expired synthetic token"}""")
                } else exchange.reply(200, "{}")
            }
            val pending = async(kotlinx.coroutines.Dispatchers.IO) {
                if (upload) repo.uploadAgentAttachment("session", "synthetic.txt", "text/plain", bytes, snapshot)
                else repo.fetchAgentAttachmentBytes(AgentAttachmentDto(url = "/api/v1/message/agent/file/synthetic", size = bytes.size.toLong()), snapshot)
            }
            try {
                assertTrue(entered.await(8, TimeUnit.SECONDS))
                api.login(repo, "a")
                val current = repo.agentConversationSession.value!!
                release.countDown()
                try { pending.await(); fail("迟到附件不能交付新登录") }
                catch (_: kotlinx.coroutines.CancellationException) { }
                assertSame(current, repo.agentConversationSession.value)
                assertTrue(repo.session.value is SessionState.Authenticated)
            } finally { release.countDown(); pending.cancel() }
        }
    }

    /** 同身份重登后，旧 HTTP 响应的 Cookie 不能覆盖新认证代次已经续签的资源资格。 */
    @Test fun lateResponseCookieCannotOverwriteIdenticalReloginCookie() = runBlocking {
        verifyLateResponseCookieIsolation(deleteCookie = false)
    }

    /** 注销再登录后，旧响应的 Cookie 删除指令不能清掉新认证代次资源资格。 */
    @Test fun lateResponseCookieDeletionCannotClearNewLoginCookie() = runBlocking {
        verifyLateResponseCookieIsolation(deleteCookie = true)
    }

    /** 不经过连接页的同身份重登也必须退役旧资源 Cookie，不能只靠切实例时清理。 */
    @Test fun identicalReloginWithoutReconnectRetiresExistingResourceCookie() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val observedCookies = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/seed-cookie") ->
                        exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-original; Path=/; HttpOnly")
                    exchange.requestURI.path.endsWith("/probe-cookie") -> observedCookies +=
                        exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                }
                exchange.reply(200, "{}")
            }
            assertTrue(repo.authedRequest(listOf("seed-cookie")).isSuccess)
            assertEquals(listOf("resource_token=synthetic-original"), repo.exportOriginCookieEntries().map { it.substringBefore(';') })
            val before = repo.agentConversationSession.value!!
            val auth = repo.session.value as SessionState.Authenticated

            // 必须直接调用生产 login；ApiFixture.login 内含 connectServer，会掩盖提交认证时漏清理的问题。
            assertTrue(repo.login(auth.serverUrl, auth.identity.name, "synthetic") is LoginOutcome.Success)
            val current = repo.agentConversationSession.value!!
            assertNotSame(before, current)
            assertEquals(auth.token, (repo.session.value as SessionState.Authenticated).token)
            assertTrue(repo.authedRequest(listOf("probe-cookie")).isSuccess)
            assertEquals(listOf(""), observedCookies.toList())
            assertTrue(repo.exportOriginCookieEntries().isEmpty())
            assertNull(repo.buildPlaybackHeaders("${api.base}/a/api/v1/probe-cookie")["Cookie"])
        }
    }

    /** 成功重登只移交本次登录响应及身份补读的候选 Cookie，并按真实先后顺序处理删除回执。 */
    @Test fun successfulReloginPromotesOnlyCandidateResponseCookies() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val passwordCookies = CopyOnWriteArrayList<String>()
            val identityCookies = CopyOnWriteArrayList<String>()
            val probeCookies = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/seed-cookie") -> {
                        exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-old-active; Path=/; HttpOnly")
                        exchange.responseHeaders.add("Set-Cookie", "active_only=synthetic-old-only; Path=/; HttpOnly")
                    }
                    exchange.requestURI.path.endsWith("/probe-cookie") -> probeCookies +=
                        exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                }
                exchange.reply(200, "{}")
            }
            assertTrue(repo.authedRequest(listOf("seed-cookie")).isSuccess)
            val beforeAuth = repo.session.value as SessionState.Authenticated
            val beforeAgent = repo.agentConversationSession.value!!
            assertEquals(listOf("active_only=synthetic-old-only", "resource_token=synthetic-old-active"),
                repo.exportOriginCookieEntries().map { it.substringBefore(';') }.sorted())
            api.passwordLogin = { exchange ->
                passwordCookies += exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-login-stage; Path=/; HttpOnly")
                exchange.responseHeaders.add("Set-Cookie", "candidate_keep=synthetic-login-only; Path=/a/api/; HttpOnly")
                exchange.responseHeaders.add("Set-Cookie", "candidate_delete=synthetic-login-delete; Path=/a/; HttpOnly")
                exchange.reply(200, """{"access_token":"synthetic-a-7","user_name":"member-7","super_user":true,"permissions":{}}""")
            }
            api.currentUser = { exchange ->
                identityCookies += exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-identity; Path=/; HttpOnly")
                exchange.responseHeaders.add("Set-Cookie", "candidate_delete=; Max-Age=0; Path=/a/; HttpOnly")
                exchange.responseHeaders.add("Set-Cookie", "identity_only=synthetic-identity-only; Path=/a/api/; HttpOnly")
                exchange.reply(200, """{"id":7,"name":"member-7","is_superuser":true,"permissions":{}}""")
            }

            assertTrue(repo.login(beforeAuth.serverUrl, "member-7", "synthetic") is LoginOutcome.Success)
            val currentAuth = repo.session.value as SessionState.Authenticated
            assertNotSame(beforeAgent, repo.agentConversationSession.value)
            assertEquals(beforeAuth.token, currentAuth.token)
            assertEquals(listOf(""), passwordCookies.toList())
            assertEquals(listOf("candidate_delete=synthetic-login-delete", "candidate_keep=synthetic-login-only",
                "resource_token=synthetic-login-stage"), identityCookies.single().split(';').map(String::trim).sorted())
            val expected = listOf("candidate_keep=synthetic-login-only", "identity_only=synthetic-identity-only",
                "resource_token=synthetic-identity")
            val probeUrl = "${api.base}/a/api/v1/probe-cookie"
            assertEquals(expected, repo.exportOriginCookieEntries().map { it.substringBefore(';') }.sorted())
            assertEquals(expected, repo.buildPlaybackHeaders(probeUrl).getValue("Cookie").split(';').map(String::trim).sorted())
            assertEquals(200, repo.authedRequest(listOf("probe-cookie")).getOrThrow().status)
            assertEquals(expected, probeCookies.single().split(';').map(String::trim).sorted())
        }
    }

    /** 失败重登的候选响应即使带覆盖 Cookie，也不能替换既有认证代次的资源 Cookie。 */
    @Test fun failedReloginDoesNotReplaceActiveResourceCookie() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val passwordCookies = CopyOnWriteArrayList<String>()
            val probeCookies = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/seed-cookie") ->
                        exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-active; Path=/; HttpOnly")
                    exchange.requestURI.path.endsWith("/probe-cookie") -> probeCookies +=
                        exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                }
                exchange.reply(200, "{}")
            }
            assertTrue(repo.authedRequest(listOf("seed-cookie")).isSuccess)
            val beforeAuth = repo.session.value as SessionState.Authenticated
            val beforeAgent = repo.agentConversationSession.value!!
            api.passwordLogin = { exchange ->
                passwordCookies += exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-rejected; Path=/; HttpOnly")
                exchange.responseHeaders.add("Set-Cookie", "failed_only=synthetic-rejected-only; Path=/a/; HttpOnly")
                exchange.reply(401, """{"detail":"synthetic rejected credentials"}""")
            }
            api.currentUser = { fail("失败登录不应补读身份") }
            val attempt = repo.beginLoginAttempt(beforeAuth.serverUrl)
            assertTrue(repo.login(beforeAuth.serverUrl, "member-7", "synthetic-rejected", attempt = attempt) is LoginOutcome.Failure)
            assertTrue("失败结果仍需允许当前页面显示", repo.isLoginAttemptCurrent(attempt))
            assertFalse("失败事务的 Cookie 不能再接收回执", attempt.cookies.permits(beforeAuth.serverUrl))

            assertSame(beforeAuth, repo.session.value)
            assertSame(beforeAgent, repo.agentConversationSession.value)
            assertEquals(listOf(""), passwordCookies.toList())
            assertEquals(listOf("resource_token=synthetic-active"), repo.exportOriginCookieEntries().map { it.substringBefore(';') })
            assertEquals("resource_token=synthetic-active", repo.buildPlaybackHeaders("${api.base}/a/api/v1/probe-cookie")["Cookie"])
            assertEquals(200, repo.authedRequest(listOf("probe-cookie")).getOrThrow().status)
            assertEquals(listOf("resource_token=synthetic-active"), probeCookies.toList())
        }
    }

    /** 资料水合只替换用户 DTO，不退役同代 Cookie、Agent 身份或旧等值 expectedSession 的请求资格。 */
    @Test fun hydrationKeepsCookieGenerationAndCompatibleExpectedSession() = runBlocking {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val observedCookies = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/seed-cookie") ->
                        exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-hydration; Path=/; HttpOnly")
                    exchange.requestURI.path.endsWith("/probe-cookie") -> observedCookies +=
                        exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                }
                exchange.reply(200, "{}")
            }
            assertTrue(repo.authedRequest(listOf("seed-cookie")).isSuccess)
            val beforeAuth = repo.session.value as SessionState.Authenticated
            val beforeAgent = repo.agentConversationSession.value!!
            val probeUrl = "${api.base}/a/api/v1/probe-cookie"
            val beforeCookies = repo.transport.captureCookieRequest(probeUrl, beforeAuth.token)
            api.currentUser = { exchange -> exchange.reply(200,
                """{"id":7,"name":"member-7","avatar":"synthetic-hydrated-avatar","is_superuser":true,"permissions":{}}""") }

            repo.hydrateAuthenticatedSession()

            val hydrated = repo.session.value as SessionState.Authenticated
            assertNotSame(beforeAuth, hydrated)
            assertEquals("synthetic-hydrated-avatar", hydrated.identity.avatar)
            assertSame(beforeAgent, repo.agentConversationSession.value)
            assertTrue(beforeCookies.permits(probeUrl))
            assertEquals("resource_token=synthetic-hydration", repo.buildPlaybackHeaders(probeUrl)["Cookie"])
            assertEquals(listOf("resource_token=synthetic-hydration"), repo.exportOriginCookieEntries().map { it.substringBefore(';') })
            val response = repo.authedRequest(listOf("probe-cookie"), expectedSession = beforeAuth).getOrThrow()
            assertEquals(200, response.status)
            assertEquals(listOf("resource_token=synthetic-hydration"), observedCookies.toList())
            assertEquals("resource_token=synthetic-hydration", repo.transport.exportCookieHeader(probeUrl, beforeCookies))
        }
    }

    /** 同主机不同挂载路径是不同实例，根路径 Cookie 不得随连接切换或迟到回执进入新实例。 */
    @Test fun rootCookieCannotCrossInstancePathSwitchOrLateResponse() = runBlocking {
        verifyInstanceSwitchCookieIsolation(differentPort = false)
    }

    /** 同主机不同端口是不同实例，Cookie 自身忽略端口的规则不能扩大原生认证资格。 */
    @Test fun rootCookieCannotCrossInstancePortSwitchOrLateResponse() = runBlocking {
        verifyInstanceSwitchCookieIsolation(differentPort = true)
    }

    /** 在真实连接和登录流程间切换实例，分别记录首个请求、当前导出及旧响应后的新 Cookie。 */
    private suspend fun verifyInstanceSwitchCookieIsolation(differentPort: Boolean) = kotlinx.coroutines.coroutineScope {
        ApiFixture().use { source ->
            val other = if (differentPort) ApiFixture() else null
            try {
                val target = other ?: source
                val repo = repository(); source.login(repo, "a")
                val entered = CountDownLatch(1)
                val release = CountDownLatch(1)
                val firstTargetCookies = CopyOnWriteArrayList<String>()
                val probeCookies = CopyOnWriteArrayList<String>()
                val cookieRoute: (TestExchange) -> Unit = { exchange ->
                    when {
                        exchange.requestURI.path == "/a/api/v1/seed-cookie" ->
                            exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-source; Path=/; HttpOnly")
                        exchange.requestURI.path == "/a/api/v1/late-cookie" -> {
                            entered.countDown()
                            check(release.await(15, TimeUnit.SECONDS))
                            exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-late-source; Path=/; HttpOnly")
                        }
                        exchange.requestURI.path == "/b/api/v1/seed-cookie" ->
                            exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-target; Path=/; HttpOnly")
                        exchange.requestURI.path == "/b/api/v1/probe-cookie" -> probeCookies +=
                            exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                    }
                    exchange.reply(200, "{}")
                }
                source.route = cookieRoute
                target.route = cookieRoute
                target.passwordLogin = { exchange ->
                    firstTargetCookies += exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                    exchange.reply(200, """{"access_token":"synthetic-b-7","user_name":"member-7","user_id":7,"super_user":true,"permissions":{}}""")
                }
                assertTrue(repo.authedRequest(listOf("seed-cookie")).isSuccess)
                assertEquals(listOf("resource_token=synthetic-source"), repo.exportOriginCookieEntries().map { it.substringBefore(';') })
                val late = async(kotlinx.coroutines.Dispatchers.IO) { repo.authedRequest(listOf("late-cookie")) }
                try {
                    assertTrue(entered.await(8, TimeUnit.SECONDS))
                    val url = repo.connectServer("${target.base}/b").getOrThrow()
                    assertTrue(repo.exportOriginCookieEntries().isEmpty())
                    assertTrue(repo.login(url, "member-7", "synthetic") is LoginOutcome.Success)
                    val current = repo.agentConversationSession.value!!
                    val beforeSeed = repo.exportOriginCookieEntries().map { it.substringBefore(';') }
                    assertTrue(repo.authedRequest(listOf("probe-cookie")).isSuccess)
                    assertTrue(repo.authedRequest(listOf("seed-cookie")).isSuccess)
                    assertEquals(listOf("resource_token=synthetic-target"), repo.exportOriginCookieEntries().map { it.substringBefore(';') })
                    release.countDown()
                    late.await()
                    assertSame(current, repo.agentConversationSession.value)
                    assertTrue(repo.authedRequest(listOf("probe-cookie")).isSuccess)
                    val afterLate = repo.exportOriginCookieEntries().map { it.substringBefore(';') }
                    val playbackCookie = repo.buildPlaybackHeaders("${target.base}/b/api/v1/probe-cookie")["Cookie"]

                    // 先执行完整迟到时序再断言，避免首请求已泄漏时让后半段从未真正经过网络。
                    assertEquals(listOf(""), firstTargetCookies.toList())
                    assertTrue(beforeSeed.isEmpty())
                    assertEquals(listOf("", "resource_token=synthetic-target"), probeCookies.toList())
                    assertEquals(listOf("resource_token=synthetic-target"), afterLate)
                    assertEquals("resource_token=synthetic-target", playbackCookie)
                } finally { release.countDown(); late.cancel() }
            } finally { other?.close() }
        }
    }

    /** 真实 HTTP 延迟响应跨越认证替换，观察实际下一次请求及原生导出而非只检查返回值。 */
    private suspend fun verifyLateResponseCookieIsolation(deleteCookie: Boolean) = kotlinx.coroutines.coroutineScope {
        ApiFixture().use { api ->
            val repo = repository(); api.login(repo, "a")
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val observedCookies = CopyOnWriteArrayList<String>()
            api.route = { exchange ->
                when {
                    exchange.requestURI.path.endsWith("/late-cookie") -> {
                        entered.countDown()
                        check(release.await(15, TimeUnit.SECONDS))
                        val cookie = if (deleteCookie) "resource_token=; Max-Age=0; Path=/"
                            else "resource_token=synthetic-old; Path=/; HttpOnly"
                        exchange.responseHeaders.add("Set-Cookie", cookie)
                    }
                    exchange.requestURI.path.endsWith("/seed-cookie") ->
                        exchange.responseHeaders.add("Set-Cookie", "resource_token=synthetic-current; Path=/; HttpOnly")
                    exchange.requestURI.path.endsWith("/probe-cookie") -> observedCookies +=
                        exchange.requestHeaders.entries.firstOrNull { it.key.equals("Cookie", true) }?.value?.single().orEmpty()
                }
                exchange.reply(200, "{}")
            }
            val late = async(kotlinx.coroutines.Dispatchers.IO) { repo.authedRequest(listOf("late-cookie")) }
            try {
                assertTrue(entered.await(8, TimeUnit.SECONDS))
                if (deleteCookie) assertTrue(repo.logout())
                // 保持同一服务地址直接重登，不能让 connectServer 的清理替代认证提交边界。
                assertTrue(repo.login("${api.base}/a", "member-7", "synthetic") is LoginOutcome.Success)
                val current = repo.agentConversationSession.value
                assertTrue(repo.authedRequest(listOf("seed-cookie")).isSuccess)
                assertEquals("resource_token=synthetic-current", repo.buildPlaybackHeaders("${api.base}/a/api/v1/probe-cookie")["Cookie"])
                assertEquals(listOf("resource_token=synthetic-current"), repo.exportOriginCookieEntries().map { it.substringBefore(';') })
                release.countDown()
                late.await()
                assertSame(current, repo.agentConversationSession.value)
                assertTrue(repo.authedRequest(listOf("probe-cookie")).isSuccess)
                assertEquals(listOf("resource_token=synthetic-current"), observedCookies.toList())
                assertEquals("resource_token=synthetic-current", repo.buildPlaybackHeaders("${api.base}/a/api/v1/probe-cookie")["Cookie"])
                assertEquals(listOf("resource_token=synthetic-current"), repo.exportOriginCookieEntries().map { it.substringBefore(';') })
            } finally { release.countDown(); late.cancel() }
        }
    }

    /** 合成历史保留空行、显式空片段与完整选择布局，用于真实 HTTP 解码和组合回归。 */
    private fun agentHistoryEnvelope(): String = """{"success":true,"message":"ok","data":{"session_id":"session","is_processing":false,"messages":[{"id":"assistant","role":"assistant","content":"before","createdAt":1000.125,"status":"done","segments":[],"choices":[{"id":"choice","title":"title","prompt":"prompt","buttons":[],"button_rows":[[{"label":"label","callback_data":"encoded","description":"detail"}]]}]},{"id":"empty","role":"assistant","content":"","createdAt":1001.5,"status":"done"}]}}"""

    /** 标准现代 callback 回执，整数和显式 null 来源在后续请求中保持 JSON 类型。 */
    private fun agentCallbackEnvelope(): String = """{"success":true,"message":"ok","data":{"message":"selected prompt","already_selected":false,"display_message":"label","traditional":false,"session_id":"session","original_message_id":7,"original_chat_id":null,"choice_selection":{"choice_id":"choice","selected_label":"label","selected_value":"value","selected_description":"detail"},"feedback":{"request_id":"choice","selected_label":"label","selected_value":"value","selected_description":"detail"}}}"""

    /** 独立内存存储，关闭凭据持久化以避免调用宿主机不存在的 Android Keystore。 */
    private fun repository(): MoviePilotRepository = testRepository(MemoryContext.create()).also {
        it.secretStore.keepLogin = false
    }
}

/** 只监听本机随机端口的合同夹具，默认提供真实登录和当前用户协议。 */
private class ApiFixture : AutoCloseable {
    private val server = MockWebServer()
    val base: String get() = "http://127.0.0.1:${server.port}"
    private val handlerErrors = CopyOnWriteArrayList<Throwable>()
    var mediaSources: ((TestExchange) -> Unit)? = null
    var currentUser: ((TestExchange) -> Unit)? = null
    var systemGlobal: ((TestExchange) -> Unit)? = null
    var passwordLogin: ((TestExchange) -> Unit)? = null
    var account = 7
    var superuser = true
    var route: (TestExchange) -> Unit = { it.reply(404, "{}") }

    init {
        server.dispatcher = object : Dispatcher() {
          /** 每个真实 HTTP 请求交由当前案例的合成合同处理。 */
          override fun dispatch(request: RecordedRequest): MockResponse {
            try {
            val exchange = TestExchange(request)
            val instance = exchange.requestURI.path.split('/').getOrNull(1).orEmpty()
            when {
                exchange.requestURI.path.endsWith("/login/access-token") -> {
                    val handler = passwordLogin
                    if (handler != null) handler(exchange) else exchange.reply(200,
                        """{"access_token":"synthetic-$instance-$account","user_name":"member-$account","user_id":$account,"super_user":$superuser,"permissions":{}}""")
                }
                exchange.requestURI.path.endsWith("/user/current") -> {
                    val handler = currentUser
                    if (handler != null) handler(exchange) else exchange.reply(200,
                        """{"id":$account,"name":"member-$account","is_superuser":$superuser,"permissions":{}}""")
                }
                exchange.requestURI.path.endsWith("/media/source") -> mediaSources?.invoke(exchange) ?: exchange.reply(200, "{}")
                exchange.requestURI.path.endsWith("/system/global") -> {
                    val handler = systemGlobal
                    if (handler != null) handler(exchange) else exchange.reply(200,
                        """{"success":true,"data":{"GLOBAL_IMAGE_CACHE":false,"TMDB_IMAGE_DOMAIN":"image.tmdb.org","BANGUMI_PROXY_ENABLE":false,"BANGUMI_IMAGE_DOMAIN":""}}""")
                }
                else -> route(exchange)
            }
            return exchange.response
            } catch (error: Throwable) {
                handlerErrors += error
                return MockResponse().setResponseCode(500).setBody("synthetic-handler-failed")
            }
          }
        }
        server.start(java.net.InetAddress.getByName("127.0.0.1"), 0)
    }

    /** 使用生产登录流程切换实例和用户，不直接改写 Repository 会话。 */
    suspend fun login(repo: MoviePilotRepository, instance: String, account: Int = 7) {
        this.account = account
        val url = repo.connectServer("$base/$instance").getOrThrow()
        check(repo.login(url, "member-$account", "synthetic") is LoginOutcome.Success)
        // 模拟根页面成功后的图片与 Cookie bootstrap；登录本身在激活时同步返回。
        repo.refreshGlobalImageSettings(url)
        repo.primeResourceCookie()
    }

    /** 停止本案例全部 HTTP 工作线程。 */
    override fun close() {
        server.shutdown()
        if (handlerErrors.isNotEmpty()) throw AssertionError("回环合同处理失败", handlerErrors.first())
    }
}

/** 真实登录、历史和可逐批放行的回环 SSE 服务，不替换 Repository、OkHttp 或 Rust 分帧。 */
private class AgentControllerSseFixture(private val stagedHistory: Boolean = false) : AutoCloseable {
    private val historyRequests = java.util.concurrent.LinkedBlockingQueue<AgentControllerHistoryRequest>()
    private val stopRequests = java.util.concurrent.LinkedBlockingQueue<AgentControllerStopRequest>()
    private val historyCount = java.util.concurrent.atomic.AtomicInteger()
    val historyCalls = CopyOnWriteArrayList<okhttp3.Call>()
    val maxHistoryInFlight = java.util.concurrent.atomic.AtomicInteger()
    private val activeHistoryCalls = java.util.concurrent.ConcurrentHashMap.newKeySet<okhttp3.Call>()
    private val executor = java.util.concurrent.Executors.newCachedThreadPool()
    private val server = java.net.ServerSocket(0, 50, java.net.InetAddress.getByName("127.0.0.1"))
    private val sockets = java.util.concurrent.ConcurrentHashMap.newKeySet<java.net.Socket>()
    private val streams = java.util.concurrent.ConcurrentHashMap<String, AgentControllerLiveSse>()
    private val ready = mapOf(
        "main" to kotlinx.coroutines.CompletableDeferred<AgentControllerLiveSse>(),
        "parallel" to kotlinx.coroutines.CompletableDeferred<AgentControllerLiveSse>(),
    )
    private val calls = java.util.concurrent.ConcurrentHashMap<String, AgentControllerObservedCall>()
    private val callsByInstance = java.util.concurrent.ConcurrentHashMap<okhttp3.Call, AgentControllerObservedCall>()
    private val handlerErrors = CopyOnWriteArrayList<Throwable>()
    private var observedClient: okhttp3.OkHttpClient? = null
    @Volatile private var closing = false
    val requests = CopyOnWriteArrayList<Pair<String, String>>()
    /** 使用系统分配的回环端口，凭据和流均限定同一合成实例。 */
    val base: String get() = "http://127.0.0.1:${server.localPort}"
    private val acceptor = Thread({ acceptConnections() }, "synthetic-agent-sse-acceptor")

    init {
        acceptor.isDaemon = true
        acceptor.start()
    }

    /** 只接受本案例回环连接，每个 HTTP 请求独占线程，两个 SSE 的阶段等待互不阻塞。 */
    private fun acceptConnections() {
        while (!closing) {
            val socket = try { server.accept() } catch (failure: java.net.SocketException) {
                if (!closing) handlerErrors += failure
                return
            }
            if (closing) { socket.close(); return }
            sockets += socket
            executor.execute {
                try {
                    socket.soTimeout = 5_000
                    handle(AgentControllerHttpExchange.read(socket))
                } catch (failure: Throwable) {
                    if (!closing) handlerErrors += failure
                } finally {
                    sockets.remove(socket)
                    socket.close()
                }
            }
        }
    }

    /** 仅附加生产客户端的事件观察器，保留原认证、Cookie、请求和响应处理。 */
    fun observeTransport(transport: NativeHttpTransport) {
        val field = NativeHttpTransport::class.java.getDeclaredField("defaultClient").apply { isAccessible = true }
        val original = field.get(transport) as okhttp3.OkHttpClient
        val client = original.newBuilder().eventListener(object : okhttp3.EventListener() {
            /** 通过实际 POST 正文区分同 URL 的两个 Call，而不是以最近一次请求推断归属。 */
            override fun callStart(call: okhttp3.Call) {
                if (call.request().url.encodedPath.endsWith("/message/agent/sessions/session")) {
                    historyCalls.add(call); activeHistoryCalls.add(call)
                    maxHistoryInFlight.accumulateAndGet(activeHistoryCalls.size, ::maxOf)
                    return
                }
                if (!call.request().url.encodedPath.endsWith("/message/agent/stream")) return
                val body = okio.Buffer()
                requireNotNull(call.request().body).writeTo(body)
                val name = Json.parseToJsonElement(body.readUtf8()).jsonObject.getValue("text").jsonPrimitive.content
                val observed = AgentControllerObservedCall(call)
                check(calls.putIfAbsent(name, observed) == null) { "合成流不得被自动重试或重复请求" }
                callsByInstance[call] = observed
            }

            /** 记录真实响应体读完，不能用业务 done 或 Job 完成代替 HTTP 终态。 */
            override fun callEnd(call: okhttp3.Call) {
                activeHistoryCalls.remove(call)
                callsByInstance[call]?.finish(false)
            }

            /** 记录取消或网络错误对应的实际 Call 结束。 */
            override fun callFailed(call: okhttp3.Call, ioe: java.io.IOException) {
                activeHistoryCalls.remove(call)
                callsByInstance[call]?.finish(true)
            }
        }).build()
        observedClient = client
        field.set(transport, client)
    }

    /** 等待真实 HTTP 请求建立，再向该响应体安排下一批 SSE 字节。 */
    suspend fun stream(name: String): AgentControllerLiveSse = withTimeout(5_000) {
        ready.getValue(name).await()
    }

    /** 已到达服务端的流必然先经过客户端 callStart，返回原 Call 供中途隔离断言。 */
    fun call(name: String): AgentControllerObservedCall = requireNotNull(calls[name])

    /** 等待服务器确实收到下一次 GET，响应由案例明确放行，不替代生产恢复触发。 */
    suspend fun history(): AgentControllerHistoryRequest = withContext(kotlinx.coroutines.Dispatchers.IO) {
        requireNotNull(historyRequests.poll(5, TimeUnit.SECONDS)) { "未收到后台状态确认 GET" }
    }

    /** 等待真实停止 POST 到达服务端，之后由案例放行原会话的回执。 */
    suspend fun stop(): AgentControllerStopRequest = withContext(kotlinx.coroutines.Dispatchers.IO) {
        requireNotNull(stopRequests.poll(5, TimeUnit.SECONDS)) { "未收到后台停止 POST" }
    }

    /** 正式协议回执只包含合成身份，所有 Agent 请求由同一个真实服务端处理。 */
    private fun handle(exchange: AgentControllerHttpExchange) {
        try {
            val path = exchange.path
            requests += exchange.requestMethod to path
            val body = exchange.body
            if (path.contains("/message/agent/")) {
                check(exchange.header("Authorization") == "Bearer synthetic-controller-session")
            }
            when {
                path.endsWith("/login/access-token") -> reply(exchange,
                    """{"access_token":"synthetic-controller-session","user_name":"synthetic-member","user_id":7,"super_user":true,"permissions":{}}""")
                path.endsWith("/user/current") -> reply(exchange,
                    """{"id":7,"name":"synthetic-member","is_superuser":true,"permissions":{}}""")
                path.endsWith("/media/source") -> reply(exchange, "{}")
                path.endsWith("/system/global") -> reply(exchange,
                    """{"success":true,"data":{"GLOBAL_IMAGE_CACHE":false,"TMDB_IMAGE_DOMAIN":"image.tmdb.org","BANGUMI_PROXY_ENABLE":false,"BANGUMI_IMAGE_DOMAIN":""}}""")
                path.endsWith("/message/agent/sessions/session/stop") -> {
                    check(exchange.requestMethod == "POST")
                    val pending = AgentControllerStopRequest()
                    stopRequests.put(pending)
                    val response = pending.awaitResponse()
                    reply(exchange, response.second, response.first)
                }
                path.endsWith("/message/agent/sessions/session") -> {
                    if (stagedHistory || historyCount.getAndIncrement() > 0) {
                        val pending = AgentControllerHistoryRequest()
                        historyRequests.put(pending)
                        val response = pending.awaitResponse()
                        reply(exchange, response.second, response.first)
                    } else reply(exchange,
                        """{"success":true,"message":"","data":{"session_id":"session","is_processing":false,"messages":[{"id":"history-wire","role":"assistant","createdAt":1000,"content":"历史保持","status":"done"}]}}""")
                }
                path.endsWith("/message/agent/stream") -> {
                    check(exchange.requestMethod == "POST")
                    check(exchange.header("X-MoviePilot-Agent-Interaction") == "1")
                    val payload = Json.parseToJsonElement(body).jsonObject
                    check(payload.getValue("session_id").jsonPrimitive.content == "session")
                    val name = payload.getValue("text").jsonPrimitive.content
                    val stream = AgentControllerLiveSse()
                    check(streams.putIfAbsent(name, stream) == null)
                    ready.getValue(name).complete(stream)
                    stream.serve(exchange)
                }
                else -> reply(exchange, "{}", 404)
            }
        } catch (error: Throwable) {
            if (!closing) handlerErrors += error
            exchange.close()
        }
    }

    /** 完整 REST 信封经真实 HTTP 返回，历史和登录不通过 Controller 的直接替身注入。 */
    private fun reply(exchange: AgentControllerHttpExchange, body: String, status: Int = 200) =
        exchange.replyJson(body, status)

    /** 撤销本案例所有阶段等待和网络资源，既不触及用户服务，也不遗留挂起线程。 */
    override fun close() {
        closing = true
        streams.values.forEach { it.finish() }
        observedClient?.dispatcher?.cancelAll()
        observedClient?.connectionPool?.evictAll()
        server.close()
        sockets.forEach { it.close() }
        acceptor.join(5_000)
        check(!acceptor.isAlive) { "合成 SSE 接收线程未退出" }
        executor.shutdownNow()
        check(executor.awaitTermination(5, TimeUnit.SECONDS)) { "合成 SSE 服务未退出" }
        observedClient?.dispatcher?.executorService?.shutdownNow()
        if (handlerErrors.isNotEmpty()) throw AssertionError("分阶段 SSE 服务合同失败", handlerErrors.first())
    }
}

/** 原停止请求的有限应答闸门，不注入 Controller 的归属、门禁或恢复状态。 */
private class AgentControllerStopRequest {
    private val response = java.util.concurrent.ArrayBlockingQueue<Pair<Int, String>>(1)
    /** 三种真实 HTTP 回执均由严格生产停止解码器解释。 */
    fun reply(outcome: String) {
        val receipt = if (outcome == "failure") 500 to """{"success":false,"message":"synthetic old stop"}"""
            else 200 to """{"success":true,"data":{"stopped":${outcome == "true"}}}"""
        check(response.offer(receipt))
    }
    /** 本地服务线程的等待有界，关闭夹具将中断未放行响应。 */
    fun awaitResponse(): Pair<Int, String> = requireNotNull(response.poll(10, TimeUnit.SECONDS)) { "停止 POST 未放行" }
}

/** 一次真正 GET 的应答资格；只控制远端正式信封和完成顺序，不执行客户端恢复逻辑。 */
private class AgentControllerHistoryRequest {
    private val response = java.util.concurrent.ArrayBlockingQueue<Pair<Int, String>>(1)
    /** 交付严格详情，空 true 模拟仍在后台执行，非空 false 模拟最终落盘。 */
    fun reply(processing: Boolean, content: String? = null) {
        val messages = if (content == null) "[]" else """[{"id":"history-wire","role":"assistant","createdAt":1000,"content":${kotlinx.serialization.json.JsonPrimitive(content)},"status":"done"}]"""
        replyRaw("""{"success":true,"message":"","data":{"session_id":"session","is_processing":$processing,"messages":$messages}}""")
    }
    /** 提供真实 HTTP/业务失败，验证生产严格解码不能降级为 false。 */
    fun replyRaw(body: String, status: Int = 200) { check(response.offer(status to body)) }
    /** 服务器线程仅等待当前请求，所有等待都有上限并随夹具关闭退出。 */
    fun awaitResponse(): Pair<Int, String> = requireNotNull(response.poll(10, TimeUnit.SECONDS)) { "状态 GET 未放行" }
}

/** 有限 HTTP/1.1 夹具只支持本测试需要的定长请求、JSON 响应和 chunked SSE。 */
private class AgentControllerHttpExchange private constructor(
    private val socket: java.net.Socket,
    val requestMethod: String,
    val path: String,
    private val headers: Map<String, String>,
    val body: String,
) {
    private val output = socket.getOutputStream().buffered()

    /** 请求头名称不区分大小写，重复头已在解析阶段拒绝。 */
    fun header(name: String): String? = headers[name.lowercase(java.util.Locale.ROOT)]

    /** 返回完整定长 JSON 并声明关闭连接，服务端不需要推断下一请求的边界。 */
    fun replyJson(body: String, status: Int) {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val reason = if (status == 200) "OK" else "Not Found"
        output.write(("HTTP/1.1 $status $reason\r\nContent-Type: application/json; charset=utf-8\r\n" +
            "Content-Length: ${bytes.size}\r\nConnection: close\r\n\r\n").toByteArray(Charsets.US_ASCII))
        output.write(bytes)
        output.flush()
    }

    /** 立即发送真实 SSE 响应头，但只有测试显式放行后才发送正文批次。 */
    fun beginSse() {
        output.write(("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\n" +
            "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n").toByteArray(Charsets.US_ASCII))
        output.flush()
    }

    /** 每批使用真实 HTTP chunk 封装，字节长度按 UTF-8 计算而不是按 Kotlin 字符数。 */
    fun writeSse(events: List<String>) {
        val bytes = events.joinToString("") { "data: $it\n\n" }.toByteArray(Charsets.UTF_8)
        check(bytes.isNotEmpty()) { "空批次不能冒充 HTTP EOF" }
        output.write("${bytes.size.toString(16)}\r\n".toByteArray(Charsets.US_ASCII))
        output.write(bytes)
        output.write("\r\n".toByteArray(Charsets.US_ASCII))
        output.flush()
    }

    /** 正常 EOF 必须发送 chunked 结束标记，不能以截断 socket 冒充成功传输。 */
    fun finishSse() {
        output.write("0\r\n\r\n".toByteArray(Charsets.US_ASCII))
        output.flush()
    }

    /** 只关闭本请求对应的回环连接，失败和清理路径可以重复调用。 */
    fun close() { socket.close() }

    companion object {
        /** 严格消费完整请求头及 Content-Length 正文后才调度业务，坏长度或分块请求明确失败。 */
        fun read(socket: java.net.Socket): AgentControllerHttpExchange {
            val input = socket.getInputStream().buffered()
            var headerBytes = 0
            /** 按 CRLF 读取 ASCII 头行，限制累计大小并拒绝提前 EOF 或裸 LF。 */
            fun line(): String {
                val bytes = java.io.ByteArrayOutputStream()
                while (true) {
                    val byte = input.read()
                    check(byte >= 0) { "HTTP 请求头提前结束" }
                    check(++headerBytes <= 65_536) { "HTTP 请求头超限" }
                    if (byte == 13) {
                        check(input.read() == 10) { "HTTP 头行必须以 CRLF 结束" }
                        check(++headerBytes <= 65_536)
                        return bytes.toString(Charsets.US_ASCII.name())
                    }
                    check(byte in 32..126 || byte == 9) { "HTTP 请求头包含非法字节" }
                    bytes.write(byte)
                }
            }
            val request = line().split(' ')
            check(request.size == 3 && request[2] == "HTTP/1.1" && request[1].startsWith('/')) {
                "只接受 origin-form HTTP/1.1 请求"
            }
            val headers = mutableMapOf<String, String>()
            while (true) {
                val row = line()
                if (row.isEmpty()) break
                val colon = row.indexOf(':')
                check(colon > 0 && !row.first().isWhitespace()) { "HTTP 头字段格式错误" }
                val name = row.substring(0, colon).lowercase(java.util.Locale.ROOT)
                check(name.matches(Regex("[a-z0-9!#$%&'*+.^_`|~-]+"))) { "HTTP 头名称无效" }
                check(headers.put(name, row.substring(colon + 1).trim()) == null) { "夹具不接受重复 HTTP 头" }
            }
            check("transfer-encoding" !in headers) { "夹具请求必须使用明确 Content-Length" }
            val rawLength = headers["content-length"]
            check(request[0] != "POST" || rawLength != null) { "POST 请求必须声明完整正文长度" }
            check(rawLength == null || rawLength.matches(Regex("[0-9]+"))) { "HTTP 请求长度格式错误" }
            val length = rawLength?.toIntOrNull() ?: if (rawLength == null) 0 else error("HTTP 请求长度溢出")
            check(length in 0..1_048_576) { "HTTP 请求正文超限" }
            val bytes = ByteArray(length)
            var offset = 0
            while (offset < length) {
                val count = input.read(bytes, offset, length - offset)
                check(count > 0) { "HTTP 请求正文提前结束" }
                offset += count
            }
            return AgentControllerHttpExchange(socket, request[0], URI(request[1]).path, headers,
                bytes.toString(Charsets.UTF_8))
        }
    }
}

/** 服务端待发送的一批字节或 EOF，flush 回执与客户端归约确认是两个不同阶段。 */
private class AgentControllerSseBatch(val events: List<String>, val eof: Boolean = false) {
    val flushed = CountDownLatch(1)
    val failure = java.util.concurrent.atomic.AtomicReference<Throwable?>()
}

/** 同一 HTTP 响应体由测试显式放行，未安排尾帧时绝不自动发送自有 done 或 EOF。 */
private class AgentControllerLiveSse {
    private val pending = java.util.concurrent.LinkedBlockingQueue<AgentControllerSseBatch>()
    private val finishing = java.util.concurrent.atomic.AtomicBoolean()
    private val ended = java.util.concurrent.atomic.AtomicBoolean()

    /** 同步确认字节已写入真实 socket，随后测试仍须等待 Controller 的实际呈现更新。 */
    fun write(vararg events: String) {
        check(!ended.get()) { "真实 SSE 响应体已结束" }
        val batch = AgentControllerSseBatch(events.toList())
        pending.put(batch)
        check(batch.flushed.await(5, TimeUnit.SECONDS)) { "SSE 字节未按阶段发出" }
        batch.failure.get()?.let { throw AssertionError("SSE 阶段写入失败", it) }
    }

    /** 明确允许真实 chunked EOF；重复清理不会再次创建业务事件或测试请求。 */
    fun finish() {
        if (finishing.compareAndSet(false, true)) pending.offer(AgentControllerSseBatch(emptyList(), true))
    }

    /** 仅服务端线程写 HTTP 正文，队列等待把外来帧和自有后续帧分成可断言的阶段。 */
    fun serve(exchange: AgentControllerHttpExchange) {
        exchange.beginSse()
        try {
            while (true) {
                val batch = pending.take()
                try {
                    if (batch.eof) {
                        exchange.finishSse()
                        break
                    }
                    exchange.writeSse(batch.events)
                } catch (failure: Throwable) {
                    batch.failure.set(failure)
                    throw failure
                } finally { batch.flushed.countDown() }
            }
        } catch (_: java.io.IOException) {
            // 坏帧或场景退出会由生产 awaitClose 关闭客户端 socket，服务端断连本身不是夹具合同失败。
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        } finally {
            ended.set(true)
            exchange.close()
            val remaining = mutableListOf<AgentControllerSseBatch>()
            pending.drainTo(remaining)
            remaining.forEach {
                it.failure.set(IllegalStateException("SSE 响应体已关闭"))
                it.flushed.countDown()
            }
        }
    }
}

/** 不以消息状态猜测网络结束，独立观察同一个 OkHttp Call 的终止与失败次数。 */
private class AgentControllerObservedCall(val call: okhttp3.Call) {
    private val finished = CountDownLatch(1)
    val terminations = java.util.concurrent.atomic.AtomicInteger()
    val failures = java.util.concurrent.atomic.AtomicInteger()

    /** 每次真实网络终态分别计数，重复终止会使回归明确失败。 */
    fun finish(failed: Boolean) {
        if (failed) failures.incrementAndGet()
        terminations.incrementAndGet()
        finished.countDown()
    }

    /** 有界等待实际 socket 生命周期结束，不用 Job 状态或固定延迟替代。 */
    suspend fun awaitFinished() = withContext(kotlinx.coroutines.Dispatchers.IO) {
        check(finished.await(5, TimeUnit.SECONDS)) { "真实 Call 未结束" }
    }
}

/** 将回环请求投影为简单的合成处理上下文，不替换客户端协议逻辑。 */
private class TestExchange(request: RecordedRequest) {
    val requestURI: URI = URI(request.path.orEmpty())
    val requestMethod: String = request.method.orEmpty()
    val requestHeaders: Map<String, List<String>> = request.headers.toMultimap()
    val requestBody = ByteArrayInputStream(request.body.readByteArray())
    val responseHeaders = okhttp3.Headers.Builder()
    var response = MockResponse()

    /** 设置本次合成响应，头和响应体由 MockWebServer 经真实 HTTP 发送。 */
    fun reply(status: Int, body: String) {
        response = MockResponse().setResponseCode(status).setHeaders(responseHeaders.build()).setBody(body)
    }
}

/** JVM 平台替身只替换 Context/偏好接口，网络、会话和 Rust 算法仍使用生产实现。 */
internal class MemoryContext : ContextWrapper(null) {
    private lateinit var stores: MutableMap<String, SharedPreferences>
    var rejectCommits: Boolean = false
    var rejectWidgetJournalWrites: Boolean = false
    /** 返回本案例自身，避免委托到无 Android Runtime 的父上下文。 */
    override fun getApplicationContext(): Context = this
    /** 按偏好文件隔离内存值，与 Android SharedPreferences 的立即可见语义一致。 */
    override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
        stores.getOrPut(name) { memoryPreferences { !rejectCommits } }

    companion object {
        /** 绕过 android.jar 的占位构造器；实际测试不执行任何 Android 系统服务。 */
        fun create(): MemoryContext {
            val type = Class.forName("sun.misc.Unsafe")
            val field = type.getDeclaredField("theUnsafe").apply { isAccessible = true }
            return (type.getMethod("allocateInstance", Class::class.java)
                .invoke(field.get(null), MemoryContext::class.java) as MemoryContext).also {
                it.stores = java.util.concurrent.ConcurrentHashMap()
                val owner = it
                NativeWidgetSessionStore.useJournalForTesting(it, object : WidgetSessionJournal {
                    private var record: WidgetSessionRecord? = null
                    /** 内存介质仅用于既有 JVM 网络测试，耐久语义另由真实文件专项测试覆盖。 */
                    override fun read(): WidgetSessionRecord? = record
                    /** 故障注入必须保留旧介质内容，模拟未能开始耐久写入。 */
                    override fun write(record: WidgetSessionRecord?) {
                        check(!owner.rejectWidgetJournalWrites) { "synthetic widget storage failure" }
                        this.record = record
                    }
                })
            }
        }
    }
}

/** 用动态接口替身实现偏好读写，不模拟生产认证或传输逻辑。 */
private fun memoryPreferences(canCommit: () -> Boolean): SharedPreferences {
    val values = java.util.concurrent.ConcurrentHashMap<String, Any>()
    /** 新建待提交编辑器；commit 失败仍先变更当前内存视图，模拟 Android SharedPreferences 行为。 */
    fun editor(): SharedPreferences.Editor {
        val pending = linkedMapOf<String, Any?>()
        var clearsAll = false
        lateinit var current: SharedPreferences.Editor
        current = Proxy.newProxyInstance(SharedPreferences.Editor::class.java.classLoader,
            arrayOf(SharedPreferences.Editor::class.java)) { _, method, args ->
            when (method.name) {
                "clear" -> { clearsAll = true; current }
                "remove" -> { pending[args!![0] as String] = null; current }
                "apply", "commit" -> {
                    if (clearsAll) values.clear()
                    pending.forEach { (key, value) ->
                        if (value == null) values.remove(key) else values[key] = value
                    }
                    if (method.name == "commit") canCommit() else null
                }
                else -> {
                    if (method.name.startsWith("put")) pending[args!![0] as String] = args[1]
                    current
                }
            }
        } as SharedPreferences.Editor
        return current
    }
    return Proxy.newProxyInstance(SharedPreferences::class.java.classLoader,
        arrayOf(SharedPreferences::class.java)) { _, method, args ->
        when (method.name) {
            "edit" -> editor()
            "getAll" -> values.toMap()
            "contains" -> values.containsKey(args!![0])
            else -> if (method.name.startsWith("get")) values[args!![0]] ?: args[1] else null
        }
    } as SharedPreferences

}

/** JVM 测试注入独立日志和单调时钟，网络、存储提交和生产秘密读取均保持真实实现。 */
internal fun testRepository(
    context: Context,
    cipher: NativeSecretCipher = AndroidKeystoreSecretCipher(),
    playbackElapsedMs: () -> Long = { TimeUnit.NANOSECONDS.toMillis(System.nanoTime()) },
): MoviePilotRepository = MoviePilotRepository(
    context,
    NativeSecretStore(context.getSharedPreferences("mp_native_secure_store", Context.MODE_PRIVATE),
        cipher, TestAuthenticationJournal()),
    playbackElapsedMs,
)
