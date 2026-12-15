package com.moviepilot.rustbridge

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Proxy
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

/**
 * 回归管理员存储管理、新版通知渠道设置、全局通知设置及渠道授权升级契约。
 */
class StorageAndChannelSettingsApiTest {

    /** 管理员存储读取、目录兜底、实例保存（严禁含 config）与统一管理动作契约验证。 */
    @Test
    fun adminStorageApisFollowV3ContractAndNeverSendConfigOnInstances() = runBlocking {
        val requests = CopyOnWriteArrayList<Pair<String, String>>()
        var failCatalog = false
        LocalMockApi { req ->
            val path = req.path.orEmpty()
            val body = req.body.readUtf8()
            requests += "${req.method} $path" to body
            when {
                path.endsWith("/system/setting/Storages") && req.method == "GET" ->
                    okJson(
                        """{"success":true,"data":{"value":[
                            {"id":"local","type":"local","name":"本地","config":{}},
                            {"id":"storage-smb-1","type":"smb","name":"家庭 SMB","config":{"host":"192.168.1.10","share":"media","custom_key":1}},
                            {"id":"storage-115-1","type":"u115","name":"115网盘","config":{}}
                        ]}}""",
                    )
                path.endsWith("/storage/catalog") && req.method == "GET" ->
                    if (failCatalog) MockResponse().setResponseCode(404).setBody("{}")
                    else okJson(
                        """[
                            {"type":"local","name":"本地","name_i18n":"本地","icon":"mdi-folder","remote":false},
                            {"type":"alist","name":"OpenList","name_i18n":"OpenList","icon":"mdi-server","remote":true},
                            {"type":"alistgo","name":"AList","name_i18n":"AList","icon":"mdi-server","remote":true}
                        ]""",
                    )
                path.endsWith("/storage/instances") && req.method == "POST" -> {
                    val arr = Json.parseToJsonElement(body).jsonArray
                    arr.forEach { el ->
                        val obj = el.jsonObject
                        assertFalse("POST /storage/instances 不得包含 config 字段", obj.containsKey("config"))
                        assertTrue(obj.containsKey("id") && obj.containsKey("type") && obj.containsKey("name"))
                    }
                    okJson("""{"success":true,"data":[{"id":"local","type":"local","name":"本地"},{"id":"storage-smb-1","type":"smb","name":"重命名 SMB"}]}""")
                }
                path.endsWith("/storage/manage") && req.method == "POST" -> {
                    val payload = Json.parseToJsonElement(body).jsonObject
                    val action = payload["action"]!!.jsonPrimitive.content
                    when (action) {
                        "usage" -> okJson("""{"success":true,"data":{"total":1000000000,"available":250000000}}""")
                        "save_config" -> okJson("""{"success":true,"message":"saved","data":{}}""")
                        "reset_config" -> okJson("""{"success":true,"message":"reset","data":{}}""")
                        "generate_qrcode" -> okJson("""{"success":true,"data":{"codeUrl":"https://qr.example.invalid/ali.png"}}""")
                        "generate_auth_url" -> okJson("""{"success":true,"data":{"authUrl":"https://115.example.invalid/auth","state":"st-1"}}""")
                        "check_login" -> okJson("""{"success":true,"data":{"status":2,"tip":"ok"}}""")
                        else -> MockResponse().setResponseCode(400).setBody("{}")
                    }
                }
                path.endsWith("/storage/options") && req.method == "GET" ->
                    okJson("""[{"id":"local","type":"local","name":"本地"}]""")
                else -> MockResponse().setResponseCode(404).setBody("{}")
            }
        }.use { api ->
            val repo = api.loggedInRepo()

            val adminStorages = repo.fetchAdminStorages().getOrThrow()
            assertEquals(3, adminStorages.size)
            assertTrue(adminStorages[0].isConfigured)
            assertTrue(adminStorages[1].isConfigured)
            assertFalse(adminStorages[2].isConfigured)
            assertEquals("storage-smb-1", adminStorages[1].reference)
            assertEquals("192.168.1.10", adminStorages[1].config["host"]!!.jsonPrimitive.content)

            val catalog = repo.fetchStorageCatalog()
            assertEquals(listOf("local", "alist", "alistgo"), catalog.map { it.type })
            assertEquals("OpenList", catalog[1].displayName)
            assertEquals("AList", catalog[2].displayName)

            failCatalog = true
            val fallbackCatalog = repo.fetchStorageCatalog()
            assertEquals(7, fallbackCatalog.size)
            assertTrue(fallbackCatalog.any { it.type == "alist" && it.displayName == "OpenList" })
            assertTrue(fallbackCatalog.any { it.type == "alistgo" && it.displayName == "AList" })

            val saved = repo.saveStorageInstances(
                listOf(
                    StorageInstancePayload("local", "local", "本地"),
                    StorageInstancePayload("storage-smb-1", "smb", "重命名 SMB"),
                ),
            ).getOrThrow()
            assertEquals(2, saved.size)
            assertEquals("重命名 SMB", saved[1].name)

            val usage = repo.fetchStorageUsage("storage-smb-1")
            assertNotNull(usage)
            assertEquals(1_000_000_000.0, usage!!.total, 0.1)
            assertEquals(750_000_000.0, usage.used, 0.1)

            val saveRes = repo.manageStorage(
                "storage-smb-1",
                "save_config",
                mapOf("conf" to JsonObject(mapOf("host" to JsonPrimitive("192.168.1.10"), "custom_key" to JsonPrimitive(1)))),
            ).getOrThrow()
            assertTrue(saveRes.success)

            val qrRes = repo.manageStorage("storage-ali-1", "generate_qrcode").getOrThrow()
            assertEquals("https://qr.example.invalid/ali.png", qrRes.data!!.jsonObject["codeUrl"]!!.jsonPrimitive.content)

            val authUrlRes = repo.manageStorage("storage-115-1", "generate_auth_url").getOrThrow()
            assertEquals("https://115.example.invalid/auth", authUrlRes.data!!.jsonObject["authUrl"]!!.jsonPrimitive.content)

            // 确认旧的公开 fetchStorages 保持 /storage/options 未被改动
            val opts = repo.fetchStorages()
            assertEquals(listOf("local"), opts.map { it.reference })
        }
    }

    /** 新版通知渠道聚合读取、连接/通知/交互/排序/凭据轮换/删除与 409 冲突检测。 */
    @Test
    fun channelSettingsCrudAndConflictDetectionFollowV3Contract() = runBlocking {
        var simulateConflict = false
        var simulateVerificationRequired = false
        val capturedBodies = ConcurrentHashMap<String, String>()

        LocalMockApi { req ->
            val path = req.path.orEmpty()
            val body = req.body.readUtf8()
            capturedBodies["${req.method} $path"] = body
            if (simulateConflict && req.method in setOf("PUT", "DELETE")) {
                return@LocalMockApi MockResponse().setResponseCode(409).setBody("""{"detail":"版本冲突，请刷新"}""")
            }
            when {
                path.endsWith("/notification/channels") && req.method == "GET" -> okJson(
                    """{"success":true,"data":{
                        "connections":[{"id":"conn-1","name":"TG 主机器人","provider":"telegram","mode":"standard","identity_namespace":"tg:1","enabled":true,"revision":2,"credential_status":"ready","inbound_token_configured":false,"can_rotate_credential":true}],
                        "notifications":[{"connection_id":"conn-1","identity_namespace":"tg:1","enabled":true,"message_types":["资源下载","智能体"],"rules":[{"name":"默认规则","send_time":{"start":"08:00","end":"23:00"},"message_types":["资源下载","智能体"],"enabled":true,"audience":"any","audiences":["admin"],"kind":"conversation","target":"-100123","thread_id":"9","fallback_only":false,"legacy_usernames":[],"owner_identity":null}],"revision":3}],
                        "interactions":[{"connection_id":"conn-1","identity_namespace":"tg:1","enabled":true,"platform_options":{},"admission":"manual_rules","admission_rules":[{"name":"家庭群","kind":"group","target":"-100123","enabled":true,"scopes":["search","subscribe"]}],"auto_download":"specified","auto_download_rules":[{"name":"仅私聊","kind":"private","target":null,"enabled":true}],"revision":4}],
                        "notification_target_kinds":{"conn-1":["bound","user","conversation"]},
                        "admission_modes":{"conn-1":["manual","manual_rules","rules","open"]},
                        "rule_kinds":{"conn-1":["user","group","private"]},
                        "orders":{"notification":["conn-1"]},
                        "providers":{"telegram":"Telegram","wechatclawbot":"微信"},
                        "capabilities":{"conn-1":{"rule_kinds":["user","group","private"],"target_kinds":["bound","user","conversation"],"account_targets":true,"thread_id":true,"inbound_token":true,"login_management":false}},
                        "can_edit_provider_config":true,
                        "can_delete_connections":true
                    }}""",
                )
                path.endsWith("/notification/channels/notification-accounts") && req.method == "GET" ->
                    okJson("""{"success":true,"data":[{"identity":"uid-1","name":"admin"}]}""")
                path.endsWith("/notification/channels/connections") && req.method == "POST" ->
                    okJson("""{"success":true,"data":{"id":"conn-2","name":"微信推送","provider":"wechatclawbot","mode":"standard","identity_namespace":"wx:2","enabled":true,"revision":1}}""")
                path.endsWith("/notification/channels/conn-1/connection") && req.method == "GET" ->
                    okJson("""{"success":true,"data":{"revision":2,"values":{"API_URL":"https://api.telegram.org"},"editable_fields":["API_URL"]}}""")
                path.endsWith("/notification/channels/conn-1/connection") && req.method == "PUT" ->
                    okJson("""{"success":true,"data":{"id":"conn-1","name":"TG 新名","provider":"telegram","mode":"standard","identity_namespace":"tg:1","enabled":true,"revision":3}}""")
                path.endsWith("/notification/channels/conn-1/credential") && req.method == "PUT" ->
                    if (simulateVerificationRequired) {
                        okJson("""{"success":false,"message":"平台身份待核验，连接已暂停。","data":{"id":"conn-1","name":"TG 主机器人","provider":"telegram","mode":"standard","identity_namespace":"tg:1","enabled":false,"revision":3,"credential_status":"verification_required"}}""")
                    } else {
                        okJson("""{"success":true,"data":{"id":"conn-1","name":"TG 主机器人","provider":"telegram","mode":"standard","identity_namespace":"tg:1","enabled":true,"revision":3,"credential_status":"ready"}}""")
                    }
                path.endsWith("/notification/channels/conn-1/references") && req.method == "GET" ->
                    okJson("""{"success":true,"data":{"member_count":5,"task_count":12}}""")
                path.endsWith("/notification/channels/conn-1/connection") && req.method == "DELETE" ->
                    okJson("""{"success":true,"data":{"id":"conn-1","name":"TG 主机器人","provider":"telegram","mode":"standard","identity_namespace":"tg:1","enabled":false,"revision":3}}""")
                path.endsWith("/notification/channels/conn-1/notification") && req.method == "PUT" ->
                    okJson("""{"success":true,"data":{"connection_id":"conn-1","identity_namespace":"tg:1","enabled":true,"message_types":["智能体"],"rules":[],"revision":4}}""")
                path.endsWith("/notification/channels/conn-1/interaction") && req.method == "PUT" ->
                    okJson("""{"success":true,"data":{"connection_id":"conn-1","identity_namespace":"tg:1","enabled":true,"platform_options":{"command_guild_id":"999"},"admission":"rules","admission_rules":[],"auto_download":"off","auto_download_rules":[],"revision":5}}""")
                path.endsWith("/notification/channels/order/notification") && req.method == "PUT" ->
                    okJson("""{"success":true,"data":["conn-2","conn-1"]}""")
                path.endsWith("/notification/manage") && req.method == "POST" ->
                    okJson("""{"success":true,"data":{"connected":false,"qrcode_url":"https://liteapp.weixin.qq.com/q/7GiQu1?qrcode=abc&bot_type=3"}}""")
                path.endsWith("/notification/app/instance") && req.method == "POST" ->
                    okJson("""{"success":true,"message":"已轮换实例凭据","data":{}}""")
                else -> MockResponse().setResponseCode(404).setBody("{}")
            }
        }.use { api ->
            val repo = api.loggedInRepo()

            val settings = repo.fetchChannelSettings().getOrThrow()
            assertEquals(1, settings.connections.size)
            assertEquals("conn-1", settings.orderedConnections().single().id)
            assertTrue(settings.notificationFor("conn-1")!!.rules!!.single().messageTypes.contains("智能体"))
            assertEquals("manual_rules", settings.interactionFor("conn-1")!!.admission)
            assertTrue(settings.capabilities["conn-1"]!!.inboundToken)

            val accounts = repo.fetchNotificationRuleAccounts().getOrThrow()
            assertEquals("uid-1", accounts.single().identity)

            val created = repo.createChannelConnection(
                name = "微信推送",
                provider = "wechatclawbot",
                providerConfig = mapOf("WECHATCLAWBOT_BASE_URL" to JsonPrimitive("https://ilinkai.weixin.qq.com")),
            ).getOrThrow()
            assertEquals("conn-2", created.id)

            val form = repo.fetchChannelConnectionForm("conn-1").getOrThrow()
            assertEquals(2, form.revision)
            assertEquals(listOf("API_URL"), form.editableFields)

            val updatedConn = repo.updateChannelConnection(
                connectionId = "conn-1",
                name = "TG 新名",
                enabled = true,
                expectedRevision = 2,
                providerConfig = mapOf("API_URL" to JsonPrimitive("https://proxy.example.invalid")),
                inboundToken = "a".repeat(32),
            ).getOrThrow()
            assertEquals(3, updatedConn.revision)

            val rotated = repo.rotateChannelCredential("conn-1", "new-secret-token", 3).getOrThrow()
            assertEquals("ready", rotated.credentialStatus)

            simulateVerificationRequired = true
            val verifyFailed = repo.rotateChannelCredential("conn-1", "bad-secret", 3)
            assertTrue(verifyFailed.isFailure)
            assertTrue(verifyFailed.exceptionOrNull()!!.message!!.contains("待核验"))
            simulateVerificationRequired = false

            val refs = repo.fetchChannelConnectionReferences("conn-1").getOrThrow()
            assertEquals(5, refs.memberCount)
            assertEquals(12, refs.taskCount)

            val routeSaved = repo.updateNotificationRoute(
                connectionId = "conn-1",
                enabled = true,
                expectedRevision = 3,
                rules = listOf(
                    NotificationRuleDto(
                        name = "智能体告警",
                        messageTypes = listOf("智能体"),
                        enabled = true,
                        audiences = listOf("admin"),
                        kind = "conversation",
                        target = "-100123",
                        threadId = "9",
                    ),
                ),
            ).getOrThrow()
            assertEquals(4, routeSaved.revision)

            val interSaved = repo.updateInteractionPolicy(
                connectionId = "conn-1",
                enabled = true,
                expectedRevision = 4,
                platformOptions = mapOf("command_guild_id" to JsonPrimitive("999")),
                admission = "rules",
                admissionRules = listOf(AdmissionRuleDto("允许用户", "user", "42", true, listOf("search"))),
                autoDownload = "off",
                autoDownloadRules = emptyList(),
            ).getOrThrow()
            assertEquals(5, interSaved.revision)

            val reordered = repo.reorderChannelCards("notification", listOf("conn-2", "conn-1"), listOf("conn-1")).getOrThrow()
            assertEquals(listOf("conn-2", "conn-1"), reordered)

            val clawStatus = repo.manageNotificationChannel(
                "WechatClawBot",
                "status",
                mapOf("source" to JsonPrimitive("conn-2"), "saved_connection" to JsonPrimitive(true)),
            ).getOrThrow()
            assertTrue(clawStatus.success)

            val appRotated = repo.rotateAppPushInstance("AppPush").getOrThrow()
            assertTrue(appRotated.contains("轮换"))

            val deleted = repo.deleteChannelConnection("conn-1", 3, 4, 5).getOrThrow()
            assertEquals("conn-1", deleted.id)
            val deleteBody = capturedBodies.entries.first { it.key.startsWith("DELETE ") && it.key.endsWith("/conn-1/connection") }.value
            val deleteJson = Json.parseToJsonElement(deleteBody).jsonObject
            assertEquals(3, deleteJson["expected_revision"]!!.jsonPrimitive.int)
            assertEquals(4, deleteJson["notification_revision"]!!.jsonPrimitive.int)
            assertEquals(5, deleteJson["interaction_revision"]!!.jsonPrimitive.int)

            // 409 Conflict 必须抛出 ChannelApiConflictException
            simulateConflict = true
            val conflictResult = repo.updateNotificationRoute("conn-1", true, 1, rules = emptyList())
            assertTrue(conflictResult.exceptionOrNull() is ChannelApiConflictException)
        }
    }

    /** 全局通知开关（补齐 9 类含「智能体」）与发送时段读写，以及渠道授权指令/创建/删除/批量操作验证。 */
    @Test
    fun globalNotificationSettingsAndUpgradedAuthorizationApisMatchContract() = runBlocking {
        val captured = ConcurrentHashMap<String, String>()
        var conflictDelete = false

        LocalMockApi { req ->
            val path = req.path.orEmpty()
            val body = req.body.readUtf8()
            captured["${req.method} $path"] = body
            when {
                path.endsWith("/system/setting/NotificationSwitchs") && req.method == "GET" ->
                    okJson("""{"success":true,"data":{"value":[{"type":"资源下载","action":"user","missing_user":"skip"}]}}""")
                path.endsWith("/system/setting/NotificationSwitchs") && req.method == "POST" ->
                    okJson("""{"success":true}""")
                path.endsWith("/system/setting/NotificationSendTime") && req.method == "GET" ->
                    okJson("""{"success":true,"data":{"value":{"start":"09:00","end":"22:30"}}}""")
                path.endsWith("/system/setting/NotificationSendTime") && req.method == "POST" ->
                    okJson("""{"success":true}""")
                path.endsWith("/authorization/binding") && req.method == "POST" ->
                    okJson("""{"success":true,"data":{"code":"ABC12345","expires_at":${System.currentTimeMillis() / 1000 + 300}}}""")
                path.endsWith("/authorization/") && req.method == "GET" -> okJson(
                    """{"success":true,"data":{
                        "members":[{"id":"m-1","notification_id":"conn-1","channel":"telegram","source":"TG 主机器人","sender_id":"10086","display_name":"Alice","status":"approved","role":"member","scopes":["search","download"],"linked_username":"alice","origin":"manual","created_at":1700000000,"updated_at":1700000100.5,"channel_enabled":true}],
                        "channels":[{"id":"conn-1","name":"TG 主机器人","channel":"telegram","enabled":true}]
                    }}""",
                )
                path.endsWith("/authorization/") && req.method == "POST" -> okJson(
                    """{"success":true,"data":{"id":"m-2","notification_id":"conn-1","channel":"telegram","source":"TG 主机器人","sender_id":"20001","display_name":"Bob","status":"approved","role":"admin","scopes":["search","subscribe","download","schedule"],"origin":"manual","created_at":1700000200,"updated_at":1700000200.0,"channel_enabled":true}}""",
                )
                path.endsWith("/authorization/m-1") && req.method == "PUT" -> okJson(
                    """{"success":true,"data":{"id":"m-1","notification_id":"conn-1","channel":"telegram","source":"TG 主机器人","sender_id":"10086","display_name":"Alice","status":"approved","role":"admin","scopes":["search","subscribe","download","schedule"],"origin":"manual","created_at":1700000000,"updated_at":1700000300.0,"channel_enabled":true}}""",
                )
                path.endsWith("/authorization/m-1") && req.method == "DELETE" ->
                    if (conflictDelete) MockResponse().setResponseCode(409).setBody("""{"detail":"记录已更新"}""")
                    else okJson("""{"success":true}""")
                path.endsWith("/authorization/batch") && req.method == "POST" ->
                    okJson("""{"success":true,"data":{"members":[],"deleted_ids":["m-1","m-2"]}}""")
                else -> MockResponse().setResponseCode(404).setBody("{}")
            }
        }.use { api ->
            val repo = api.loggedInRepo()

            val switches = repo.fetchNotificationSwitches().getOrThrow()
            assertEquals(9, switches.size)
            assertEquals("skip", switches.first { it.type == "资源下载" }.missingUser)
            assertTrue(switches.any { it.type == "智能体" })
            assertTrue(repo.saveNotificationSwitches(switches).getOrThrow())

            val time = repo.fetchNotificationSchedule(repo.captureGlobalSearchSession()).getOrThrow().single()
            assertEquals("09:00", time.start)
            assertEquals("22:30", time.end)
            assertTrue(repo.saveNotificationSchedule(listOf(NotificationTimeConfigDto("08:00", "23:00")), repo.captureGlobalSearchSession()).getOrThrow())

            // 绑定指令格式必须为 "绑定账号 <code>"
            val binding = repo.generateChannelBindingCode().getOrThrow()
            assertEquals("ABC12345", binding.code)
            assertEquals("绑定账号 ABC12345", binding.commandHint)

            val snap = repo.fetchChannelAuthorizationSnapshot().getOrThrow()
            assertEquals(1, snap.members.size)
            assertEquals(1, snap.channels.size)
            assertEquals(1700000100.5, snap.members.single().updatedAt, 0.001)
            assertEquals("conn-1", snap.members.single().notificationId)

            val created = repo.createChannelAuthorization(
                notificationId = "conn-1",
                senderId = "20001",
                displayName = "Bob",
                role = "admin",
                scopes = listOf("search", "subscribe", "download", "schedule"),
            ).getOrThrow()
            assertEquals("m-2", created.id)
            assertEquals("admin", created.role)

            val updated = repo.updateChannelAuthorization(
                id = "m-1",
                status = "approved",
                role = "admin",
                scopes = listOf("search", "subscribe", "download", "schedule"),
            ).getOrThrow()
            assertEquals("admin", updated.role)

            repo.hardDeleteChannelAuthorization("m-1", 1700000100.5, confirmApproved = true).getOrThrow()
            val delBody = captured.entries.first { it.key.startsWith("DELETE ") && it.key.endsWith("/authorization/m-1") }.value
            val delObj = Json.parseToJsonElement(delBody).jsonObject
            assertTrue(delObj["confirm_approved"]!!.jsonPrimitive.boolean)

            conflictDelete = true
            val delConflict = repo.hardDeleteChannelAuthorization("m-1", 1.0, confirmApproved = true)
            assertTrue(delConflict.exceptionOrNull() is ChannelApiConflictException)

            val batch = repo.batchChannelAuthorizations(
                action = "delete",
                targets = listOf("m-1" to 1700000100.5, "m-2" to 1700000200.0),
                confirmApproved = true,
            ).getOrThrow()
            assertEquals(listOf("m-1", "m-2"), batch.deletedIds)
        }
    }

    /** 用共享序列驱动真实订阅设置读取、保存和回执消费。 */
    @Test
    fun subscriptionSettingsFollowSharedOutcomes() = runBlocking {
        val fixtureText = checkNotNull(javaClass.classLoader?.getResourceAsStream("contracts/settings-outcomes.json"))
            .bufferedReader().use { it.readText() }
        val fixture = Json.parseToJsonElement(fixtureText).jsonObject
        assertEquals(1, fixture.getValue("contractVersion").jsonPrimitive.int)
        val explicitNull = fixture.getValue("cases").jsonArray.map { it.jsonObject }
            .first { it.getValue("id").jsonPrimitive.content == "settings-explicit-null" }
        val nullValue = explicitNull.getValue("instance").jsonObject.getValue("value")
        val strategyKey = "SubscribeSearchStrategy"
        val modeKey = "SUBSCRIBE_MODE"
        for (entry in fixture.getValue("sequences").jsonArray) {
            val sequence = entry.jsonObject
            val initial = sequence.getValue("initial").jsonObject
            val baseline = initial["baseline"]?.takeUnless { it == JsonNull }?.jsonObject.orEmpty()
            val expected = sequence.getValue("expected").jsonObject
            val writes = mutableListOf<JsonObject>()
            val batch = ConcurrentHashMap<String, JsonElement>()
            var failRead = false
            var outcomes = emptyMap<String, JsonElement>()
            LocalMockApi { request ->
                val endpoint = request.requestUrl!!.encodedPath
                val field = endpoint.substringAfterLast('/')
                when (request.method) {
                    "GET" -> when {
                        field == strategyKey && failRead -> MockResponse().setResponseCode(503)
                        field == strategyKey -> okJson("""{"success":true,"data":{"value":${baseline[field] ?: nullValue}}}""")
                        field == "env" -> okJson("""{"success":true,"data":{"SUBSCRIBE_MODE":${baseline[modeKey] ?: JsonNull}}}""")
                        endpoint.endsWith("/rule/groups") -> okJson("""{"rule_groups":[]}""")
                        else -> MockResponse().setResponseCode(404)
                    }
                    "POST" -> {
                        val body = Json.parseToJsonElement(request.body.readUtf8())
                        val patch = if (field == "env") body.jsonObject else JsonObject(mapOf(field to body))
                        batch.putAll(patch)
                        val accepted = patch.keys.all { outcomes[it] == JsonPrimitive(true) }
                        okJson("""{"success":$accepted,"data":null}""")
                    }
                    else -> MockResponse().setResponseCode(405)
                }
            }.use { api ->
                val repo = api.loggedInRepo()
                var draft = if (initial.getValue("loaded").jsonPrimitive.boolean) {
                    repo.fetchSubscribeSearchSettings()
                } else {
                    assertEquals("smart", repo.fetchSubscribeSearchSettings().strategy)
                    SubscribeSearchSettingsDto()
                }
                for (step in sequence.getValue("actions").jsonArray) {
                    val action = step.jsonObject
                    when (action.getValue("kind").jsonPrimitive.content) {
                        "readFailure" -> {
                            failRead = true
                            draft = repo.fetchSubscribeSearchSettings()
                            assertFalse(draft.loadedValues.containsKey(strategyKey))
                        }
                        "edit" -> {
                            val key = action.getValue("key").jsonPrimitive.content
                            val value = action.getValue("value").jsonPrimitive.content
                            draft = when (key) {
                                strategyKey -> draft.copy(strategy = value)
                                modeKey -> draft.copy(policy = draft.policy.copy(mode = value))
                                else -> error("Unknown setting ${key}")
                            }
                        }
                        "save" -> {
                            outcomes = action["outcomes"]?.jsonObject.orEmpty()
                            batch.clear()
                            val saved = repo.saveSubscribeSearchSettings(draft)
                            draft = saved.settings
                            assertEquals(outcomes.filterValues { it == JsonPrimitive(false) }.keys, saved.failedKeys)
                            if (batch.isNotEmpty()) writes += JsonObject(batch.toMap())
                        }
                        else -> error("Unknown settings action")
                    }
                }
                assertEquals(expected.getValue("writes").jsonArray, writes)
                expected["loaded"]?.let { assertEquals(it.jsonPrimitive.boolean, strategyKey in draft.loadedValues) }
                expected["baseline"]?.jsonObject?.forEach { (key, value) ->
                    assertEquals(value, Json.parseToJsonElement(draft.loadedValues.getValue(key)))
                }
            }
        }
    }

    /** 构造符合后端内容类型的成功 HTTP 响应。 */
    private fun okJson(body: String): MockResponse =
        MockResponse().setResponseCode(200).addHeader("Content-Type", "application/json").setBody(body)

    /** 轻量回环 MockWebServer 夹具，复用真实 MoviePilotRepository 认证与传输层。 */
    private class LocalMockApi(private val handler: (RecordedRequest) -> MockResponse) : AutoCloseable {
        private val server = MockWebServer()

        init {
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val path = request.path.orEmpty()
                    return when {
                        path.endsWith("/login/access-token") -> MockResponse().setResponseCode(200)
                            .setBody("""{"access_token":"synthetic-token","user_name":"admin","super_user":true,"permissions":{}}""")
                        path.endsWith("/user/current") -> MockResponse().setResponseCode(200)
                            .setBody("""{"id":1,"name":"admin","is_superuser":true,"is_active":true,"permissions":{}}""")
                        path.endsWith("/system/global") || path.endsWith("/system/global/user") -> MockResponse().setResponseCode(200).setBody("{}")
                        else -> handler(request)
                    }
                }
            }
            server.start()
        }

        val baseUrl: String get() = server.url("/").toString().trimEnd('/')

        suspend fun loggedInRepo(): MoviePilotRepository {
            val ctx = InMemoryTestContext.create()
            val store = NativeSecretStore(
                ctx.getSharedPreferences("mp_native_secure_store", Context.MODE_PRIVATE),
                object : NativeSecretCipher {
                    override fun encrypt(plain: String): String = plain
                    override fun decrypt(encoded: String): String = encoded
                },
                TestAuthenticationJournal(),
            )
            val repo = MoviePilotRepository(ctx, store)
            val url = repo.connectServer(baseUrl).getOrThrow()
            val outcome = repo.login(url, "admin", "password")
            assertTrue("登录应成功: $outcome", outcome is LoginOutcome.Success)
            return repo
        }

        override fun close() {
            server.shutdown()
        }
    }

    private class InMemoryTestContext : ContextWrapper(null) {
        private lateinit var stores: ConcurrentHashMap<String, SharedPreferences>
        override fun getApplicationContext(): Context = this
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
            stores.getOrPut(name) { createPrefs() }

        companion object {
            fun create(): InMemoryTestContext {
                val unsafeClass = Class.forName("sun.misc.Unsafe")
                val theUnsafe = unsafeClass.getDeclaredField("theUnsafe").apply { isAccessible = true }.get(null)
                return (unsafeClass.getMethod("allocateInstance", Class::class.java)
                    .invoke(theUnsafe, InMemoryTestContext::class.java) as InMemoryTestContext).also { ctx ->
                    ctx.stores = ConcurrentHashMap()
                    NativeWidgetSessionStore.useJournalForTesting(ctx, object : WidgetSessionJournal {
                        private var record: WidgetSessionRecord? = null
                        override fun read(): WidgetSessionRecord? = record
                        override fun write(record: WidgetSessionRecord?) { this.record = record }
                    })
                }
            }

            private fun createPrefs(): SharedPreferences {
                val values = ConcurrentHashMap<String, Any>()
                fun editor(): SharedPreferences.Editor {
                    val pending = linkedMapOf<String, Any?>()
                    var clearAll = false
                    lateinit var ed: SharedPreferences.Editor
                    ed = Proxy.newProxyInstance(
                        SharedPreferences.Editor::class.java.classLoader,
                        arrayOf(SharedPreferences.Editor::class.java),
                    ) { _, method, args ->
                        when (method.name) {
                            "clear" -> { clearAll = true; ed }
                            "remove" -> { pending[args!![0] as String] = null; ed }
                            "apply", "commit" -> {
                                if (clearAll) values.clear()
                                pending.forEach { (k, v) -> if (v == null) values.remove(k) else values[k] = v }
                                if (method.name == "commit") true else null
                            }
                            else -> {
                                if (method.name.startsWith("put")) pending[args!![0] as String] = args[1]
                                ed
                            }
                        }
                    } as SharedPreferences.Editor
                    return ed
                }
                return Proxy.newProxyInstance(
                    SharedPreferences::class.java.classLoader,
                    arrayOf(SharedPreferences::class.java),
                ) { _, method, args ->
                    when (method.name) {
                        "edit" -> editor()
                        "getAll" -> values.toMap()
                        "contains" -> values.containsKey(args!![0])
                        else -> if (method.name.startsWith("get")) values[args!![0]] ?: args[1] else null
                    }
                } as SharedPreferences
            }
        }
    }
}
