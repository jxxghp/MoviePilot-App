package com.moviepilot.rustbridge

import android.content.SharedPreferences
import java.lang.reflect.Proxy
import java.util.Base64
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 使用生产存储与真实 JVM AES-GCM，验证实例绑定、旧数据迁移和用户密码保留意愿。 */
class NativeSecretStoreTest {
    /** 旧的 Java 哈希相同不能使两个不同反代实例共用令牌、密码、图片配置或列表身份。 */
    @Test
    fun collidingLegacyAddressesHaveIndependentRecords() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        assertEquals(INSTANCE_A.hashCode(), INSTANCE_B.hashCode())
        assertNotEquals(NativeSecretStore.instanceId(INSTANCE_A), NativeSecretStore.instanceId(INSTANCE_B))

        store.upsertServer(SavedServerEntry("legacy-a", "A", INSTANCE_A, lastUsedEpochMs = 1))
        store.upsertServer(SavedServerEntry("legacy-b", "B", INSTANCE_B, lastUsedEpochMs = 2))
        store.saveToken(INSTANCE_A, "synthetic-token-a")
        store.saveToken(INSTANCE_B, "synthetic-token-b")
        store.setRememberCredentials(INSTANCE_A, true)
        store.setRememberCredentials(INSTANCE_B, true)
        store.saveCredentials(INSTANCE_A, "member-a", "synthetic-password-a")
        store.saveCredentials(INSTANCE_B, "member-b", "synthetic-password-b")
        val imageA = GlobalImageConfigSnapshot(tmdbImageDomain = "a.invalid")
        val imageB = GlobalImageConfigSnapshot(tmdbImageDomain = "b.invalid")
        store.saveGlobalImageConfig(INSTANCE_A, imageA)
        store.saveGlobalImageConfig(INSTANCE_B, imageB)

        val reopened = fixture.open()
        assertEquals("synthetic-token-a", reopened.loadToken(INSTANCE_A))
        assertEquals("synthetic-token-b", reopened.loadToken(INSTANCE_B))
        assertEquals("member-a" to "synthetic-password-a", reopened.loadCredentials(INSTANCE_A))
        assertEquals("member-b" to "synthetic-password-b", reopened.loadCredentials(INSTANCE_B))
        assertEquals(imageA, reopened.loadGlobalImageConfig(INSTANCE_A))
        assertEquals(imageB, reopened.loadGlobalImageConfig(INSTANCE_B))
        val servers = reopened.loadServers().associateBy { it.url }
        assertEquals(2, servers.size)
        assertEquals(NativeSecretStore.instanceId(INSTANCE_A), servers.getValue(INSTANCE_A).id)
        assertEquals(NativeSecretStore.instanceId(INSTANCE_B), servers.getValue(INSTANCE_B).id)
        assertFalse(fixture.prefs.all.values.any { value ->
            value is String && (value.contains("synthetic-token-") || value.contains("synthetic-password-"))
        })
    }

    /** 地址的协议、主机、默认端口及尾斜线别名指向同一身份，反代路径大小写仍区分。 */
    @Test
    fun identityUsesCanonicalFullAddressWithoutFoldingPathCase() {
        val canonical = "https://nas.invalid/Aa"
        val alias = "HTTPS://NAS.INVALID:443/Aa/"
        assertEquals(NativeSecretStore.instanceId(canonical), NativeSecretStore.instanceId(alias))
        assertNotEquals(NativeSecretStore.instanceId(canonical), NativeSecretStore.instanceId("https://nas.invalid/aa"))
        assertNotEquals(NativeSecretStore.instanceId(canonical), NativeSecretStore.instanceId("https://nas.invalid/other"))

        val store = SecretStoreFixture().open()
        store.saveToken(alias, "synthetic-canonical-token")
        store.setRememberCredentials(alias, true)
        store.saveCredentials(alias, "member", "synthetic-canonical-password")
        assertEquals("synthetic-canonical-token", store.loadToken(canonical))
        assertEquals("member" to "synthetic-canonical-password", store.loadCredentials(canonical))
        store.clearToken(alias)
        assertNull(store.loadToken(canonical))
    }

    /** 即使密文被复制到另一实例的新键，完整地址绑定仍必须拒绝读取。 */
    @Test
    fun encryptedRecordsCannotBeReboundByCopyingPreferenceKeys() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        store.saveToken(INSTANCE_A, "synthetic-token-a")
        store.setRememberCredentials(INSTANCE_A, true)
        store.setRememberCredentials(INSTANCE_B, true)
        store.saveCredentials(INSTANCE_A, "member-a", "synthetic-password-a")
        for (prefix in listOf("tok_v2_", "cred_v2_")) {
            val original = fixture.prefs.getString(prefix + NativeSecretStore.instanceId(INSTANCE_A), null)
            assertTrue(original != null)
            fixture.prefs.edit().putString(prefix + NativeSecretStore.instanceId(INSTANCE_B), original).commit()
        }

        assertNull(store.loadToken(INSTANCE_B))
        assertNull(store.loadCredentials(INSTANCE_B))
        assertEquals("synthetic-token-a", store.loadToken(INSTANCE_A))
        assertEquals("member-a" to "synthetic-password-a", store.loadCredentials(INSTANCE_A))
    }

    /** 旧哈希键缺少可核验的实例绑定，升级不得猜测复用，地址与本机私有源仍保留。 */
    @Test
    fun initializationDropsUnboundLegacyDataAndRepairsServerIds() {
        val fixture = SecretStoreFixture()
        val legacyKeys = listOf("tok_-29424267", "usr_-29424267", "pwd_-29424267", "img_cfg_-19", "cf_oauth_42")
        val editor = fixture.prefs.edit()
            .putString("saved_servers_v1", """[{"id":"-29424267","name":"A","url":"$INSTANCE_A","lastUsedEpochMs":1},{"id":"-29424267","name":"B","url":"$INSTANCE_B","lastUsedEpochMs":2}]""")
            .putString("active_server_url_v1", INSTANCE_A)
            .putBoolean("remember_creds_v1", true)
            .putBoolean("keep_login_v1", false)
            .putString("local_smb_sources", "synthetic-encrypted-local-source")
            .putString("tok_not-a-legacy-number", "unrelated-versioned-value")
            .putString("tok_v2_preserve", "existing-new-format-value")
        legacyKeys.forEach { key -> editor.putString(key, "unbound-legacy-value") }
        editor.commit()

        val store = fixture.open()
        legacyKeys.forEach { key -> assertFalse("旧键仍保留：$key", fixture.prefs.contains(key)) }
        assertEquals(INSTANCE_A, store.activeServerUrl())
        assertFalse(store.keepLogin)
        assertTrue(store.remembersCredentials(INSTANCE_A))
        assertNull(store.loadToken(INSTANCE_A))
        assertNull(store.loadCredentials(INSTANCE_A))
        assertNull(store.loadGlobalImageConfig(INSTANCE_A))
        assertEquals("synthetic-encrypted-local-source", fixture.prefs.getString("local_smb_sources", null))
        assertEquals("unrelated-versioned-value", fixture.prefs.getString("tok_not-a-legacy-number", null))
        assertEquals("existing-new-format-value", fixture.prefs.getString("tok_v2_preserve", null))
        val servers = store.loadServers().associateBy { it.url }
        assertEquals(setOf(INSTANCE_A, INSTANCE_B), servers.keys)
        assertEquals(NativeSecretStore.instanceId(INSTANCE_A), servers.getValue(INSTANCE_A).id)
        assertEquals(NativeSecretStore.instanceId(INSTANCE_B), servers.getValue(INSTANCE_B).id)
    }

    /** 取消记忆立即清除本实例凭据，重启和重新打开开关都不能使旧密码复活。 */
    @Test
    fun disablingCredentialMemoryDeletesOnlyCurrentInstanceAndDoesNotRevive() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        store.setRememberCredentials(INSTANCE_A, true)
        store.setRememberCredentials(INSTANCE_B, true)
        store.saveCredentials(INSTANCE_A, "member-a", "synthetic-password-a")
        store.saveCredentials(INSTANCE_B, "member-b", "synthetic-password-b")
        store.saveToken(INSTANCE_A, "synthetic-token-a")

        store.setRememberCredentials(INSTANCE_A, false)
        assertFalse(store.remembersCredentials(INSTANCE_A))
        assertNull(store.loadCredentials(INSTANCE_A))
        assertFalse(fixture.prefs.contains("cred_v2_" + NativeSecretStore.instanceId(INSTANCE_A)))
        assertEquals("member-b" to "synthetic-password-b", store.loadCredentials(INSTANCE_B))
        assertEquals("synthetic-token-a", store.loadToken(INSTANCE_A))

        val reopened = fixture.open()
        assertFalse(reopened.remembersCredentials(INSTANCE_A))
        assertNull(reopened.loadCredentials(INSTANCE_A))
        reopened.setRememberCredentials(INSTANCE_A, true)
        assertNull(reopened.loadCredentials(INSTANCE_A))
        assertEquals("member-b" to "synthetic-password-b", reopened.loadCredentials(INSTANCE_B))
    }

    /** 未授权记忆的实例不能被调用方直接写入密码；明确清除不影响另一个实例。 */
    @Test
    fun savingCredentialsRequiresOptInAndExplicitClearIsScoped() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        assertFalse(store.remembersCredentials(INSTANCE_A))
        store.saveCredentials(INSTANCE_A, "member-a", "synthetic-disabled-password")
        assertNull(store.loadCredentials(INSTANCE_A))
        assertFalse(fixture.prefs.contains("cred_v2_" + NativeSecretStore.instanceId(INSTANCE_A)))

        store.setRememberCredentials(INSTANCE_A, true)
        store.setRememberCredentials(INSTANCE_B, true)
        store.saveCredentials(INSTANCE_A, "member-a", "synthetic-password-a")
        store.saveCredentials(INSTANCE_B, "member-b", "synthetic-password-b")
        store.clearCredentials(INSTANCE_A)
        assertNull(store.loadCredentials(INSTANCE_A))
        assertEquals("member-b" to "synthetic-password-b", store.loadCredentials(INSTANCE_B))
    }

    /** 偏好提交失败必须向调用方返回失败，不能把未完成的密码移除或开关更新报告为成功。 */
    @Test
    fun credentialPreferenceAndRemovalReportCommitFailure() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        assertTrue(store.setRememberCredentials(INSTANCE_A, true))
        store.saveCredentials(INSTANCE_A, "member-a", "synthetic-password-a")
        fixture.rejectCommits = true

        assertFalse(store.setRememberCredentials(INSTANCE_A, false))
        assertFalse(store.clearCredentials(INSTANCE_A))
        assertEquals("member-a" to "synthetic-password-a", store.loadCredentials(INSTANCE_A))

        fixture.rejectCommits = false
        assertTrue(store.setRememberCredentials(INSTANCE_A, false))
        assertNull(store.loadCredentials(INSTANCE_A))
        assertTrue(store.setRememberCredentials(INSTANCE_A, true))
        assertNull(store.loadCredentials(INSTANCE_A))
    }

    /** 旧登录写入与取消密码记忆交错时，取消必须最后生效，重新打开开关不能复活迟到密码。 */
    @Test
    fun concurrentSaveCannotRestorePasswordAfterMemoryIsDisabled() {
        val enteredEncryption = CountDownLatch(1)
        val releaseEncryption = CountDownLatch(1)
        val startedDisable = CountDownLatch(1)
        val completedDisable = CountDownLatch(1)
        val cipher = BlockingSecretCipher {
            enteredEncryption.countDown()
            check(releaseEncryption.await(5, TimeUnit.SECONDS))
        }
        val fixture = SecretStoreFixture(cipher)
        val store = fixture.open()
        assertTrue(store.setRememberCredentials(INSTANCE_A, true))
        val executor = Executors.newFixedThreadPool(2)
        try {
            val save = executor.submit { store.saveCredentials(INSTANCE_A, "member", "synthetic-late-password") }
            assertTrue(enteredEncryption.await(3, TimeUnit.SECONDS))
            val disable = executor.submit<Boolean> {
                startedDisable.countDown()
                try { store.setRememberCredentials(INSTANCE_A, false) }
                finally { completedDisable.countDown() }
            }
            assertTrue(startedDisable.await(3, TimeUnit.SECONDS))
            assertFalse("取消记忆不能越过尚未完成的密码写入", completedDisable.await(150, TimeUnit.MILLISECONDS))
            releaseEncryption.countDown()
            save.get(3, TimeUnit.SECONDS)
            assertTrue(disable.get(3, TimeUnit.SECONDS))
            assertFalse(store.remembersCredentials(INSTANCE_A))
            assertNull(store.loadCredentials(INSTANCE_A))
            assertTrue(store.setRememberCredentials(INSTANCE_A, true))
            assertNull(store.loadCredentials(INSTANCE_A))
            assertNull(fixture.open().loadCredentials(INSTANCE_A))
        } finally {
            releaseEncryption.countDown()
            executor.shutdownNow()
            assertTrue(executor.awaitTermination(3, TimeUnit.SECONDS))
        }
    }

    /** 忘记实例只移除其新键与列表项，旧哈希碰撞的另一个实例仍可继续使用。 */
    @Test
    fun forgettingOneInstanceKeepsCollidingInstanceAndLocalSources() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        for (url in listOf(INSTANCE_A, INSTANCE_B)) {
            store.upsertServer(SavedServerEntry("legacy", "Synthetic", url))
            store.saveToken(url, "token-for-$url")
            store.setRememberCredentials(url, true)
            store.saveCredentials(url, "member-for-$url", "password-for-$url")
            store.saveGlobalImageConfig(url, GlobalImageConfigSnapshot(tmdbImageDomain = url))
        }
        store.setActiveServerUrl(INSTANCE_A)
        fixture.prefs.edit().putString("local_smb_sources", "synthetic-local").commit()

        store.forgetServer(INSTANCE_A)
        assertNull(store.loadToken(INSTANCE_A))
        assertNull(store.loadCredentials(INSTANCE_A))
        assertNull(store.loadGlobalImageConfig(INSTANCE_A))
        assertEquals("token-for-$INSTANCE_B", store.loadToken(INSTANCE_B))
        assertEquals("member-for-$INSTANCE_B" to "password-for-$INSTANCE_B", store.loadCredentials(INSTANCE_B))
        assertEquals(GlobalImageConfigSnapshot(tmdbImageDomain = INSTANCE_B), store.loadGlobalImageConfig(INSTANCE_B))
        assertEquals(listOf(INSTANCE_B), store.loadServers().map { it.url })
        assertEquals(INSTANCE_B, store.activeServerUrl())
        assertEquals("synthetic-local", fixture.prefs.getString("local_smb_sources", null))
    }

    /** 忘记实例必须等待已开始的密码写入，再移除迟到密文，不能在重启或重新授权记忆后复活。 */
    @Test
    fun concurrentSaveCannotRestorePasswordAfterForgettingServer() {
        val enteredEncryption = CountDownLatch(1)
        val releaseEncryption = CountDownLatch(1)
        val startedForget = CountDownLatch(1)
        val completedForget = CountDownLatch(1)
        val cipher = BlockingSecretCipher {
            enteredEncryption.countDown()
            check(releaseEncryption.await(5, TimeUnit.SECONDS))
        }
        val fixture = SecretStoreFixture(cipher)
        val store = fixture.open()
        store.upsertServer(SavedServerEntry("legacy", "Synthetic", INSTANCE_A))
        store.setActiveServerUrl(INSTANCE_A)
        assertTrue(store.setRememberCredentials(INSTANCE_A, true))
        val executor = Executors.newFixedThreadPool(2)
        try {
            val save = executor.submit { store.saveCredentials(INSTANCE_A, "member", "synthetic-late-password") }
            assertTrue(enteredEncryption.await(3, TimeUnit.SECONDS))
            val forget = executor.submit {
                startedForget.countDown()
                try { store.forgetServer(INSTANCE_A) }
                finally { completedForget.countDown() }
            }
            assertTrue(startedForget.await(3, TimeUnit.SECONDS))
            assertFalse("忘记实例不能越过尚未完成的密码写入", completedForget.await(150, TimeUnit.MILLISECONDS))
            releaseEncryption.countDown()
            save.get(3, TimeUnit.SECONDS)
            forget.get(3, TimeUnit.SECONDS)
            assertFalse(store.remembersCredentials(INSTANCE_A))
            assertFalse(fixture.prefs.contains("cred_v2_" + NativeSecretStore.instanceId(INSTANCE_A)))
            assertNull(store.loadCredentials(INSTANCE_A))
            assertTrue(store.loadServers().isEmpty())
            assertNull(store.activeServerUrl())
            assertTrue(store.setRememberCredentials(INSTANCE_A, true))
            assertNull(store.loadCredentials(INSTANCE_A))
            assertNull(fixture.open().loadCredentials(INSTANCE_A))
        } finally {
            releaseEncryption.countDown()
            executor.shutdownNow()
            assertTrue(executor.awaitTermination(3, TimeUnit.SECONDS))
        }
    }

    /** 旧全局记忆偏好不能覆盖用户忘记实例的选择，迟到登录也不能直接保存新的密码。 */
    @Test
    fun forgettingServerDoesNotFallBackToLegacyRememberPreference() {
        val fixture = SecretStoreFixture()
        fixture.prefs.edit().putBoolean("remember_creds_v1", true).commit()
        val store = fixture.open()
        assertTrue(store.remembersCredentials(INSTANCE_A))
        store.saveCredentials(INSTANCE_A, "member", "synthetic-original-password")

        store.forgetServer(INSTANCE_A)
        assertFalse(store.remembersCredentials(INSTANCE_A))
        assertTrue(store.remembersCredentials(INSTANCE_B))
        store.saveCredentials(INSTANCE_A, "late-member", "synthetic-unapproved-password")
        assertNull(store.loadCredentials(INSTANCE_A))
        assertFalse(fixture.prefs.contains("cred_v2_" + NativeSecretStore.instanceId(INSTANCE_A)))
        val reopened = fixture.open()
        assertFalse(reopened.remembersCredentials(INSTANCE_A))
        assertTrue(reopened.setRememberCredentials(INSTANCE_A, true))
        assertNull(reopened.loadCredentials(INSTANCE_A))
    }

    /** 损坏的旧活动地址不能阻断实例删除，其他地址与密码仍保留。 */
    @Test
    fun forgettingServerToleratesMalformedLegacyActiveAddress() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        for (url in listOf(INSTANCE_A, INSTANCE_B)) {
            store.upsertServer(SavedServerEntry("legacy", "Synthetic", url))
            store.setRememberCredentials(url, true)
            store.saveCredentials(url, "member-for-$url", "password-for-$url")
        }
        fixture.prefs.edit().putString("active_server_url_v1", "https://[").commit()
        assertTrue(RustCoreBridge.normalizeAddress("https://[").isFailure)

        store.forgetServer(INSTANCE_A)
        assertFalse(store.remembersCredentials(INSTANCE_A))
        assertNull(store.loadCredentials(INSTANCE_A))
        assertEquals(listOf(INSTANCE_B), store.loadServers().map { it.url })
        assertEquals("member-for-$INSTANCE_B" to "password-for-$INSTANCE_B", store.loadCredentials(INSTANCE_B))
    }

    /** 网关授权按源隔离，旧的源哈希相同或密文误放到另一源键均不能串用。 */
    @Test
    fun cloudflareRecordsUseCollisionResistantKeysAndCheckOriginBinding() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        val originA = "https://an.invalid"
        val originB = "https://c0.invalid"
        assertEquals(originA.hashCode(), originB.hashCode())
        store.saveCloudflareSessionJson(originA, "synthetic-cloudflare-a")
        store.saveCloudflareSessionJson(originB, "synthetic-cloudflare-b")
        assertEquals("synthetic-cloudflare-a", store.loadCloudflareSessionJson(originA))
        assertEquals("synthetic-cloudflare-b", store.loadCloudflareSessionJson(originB))

        val keyA = "cf_oauth_v2_" + NativeSecretStore.instanceId(originA)
        val keyB = "cf_oauth_v2_" + NativeSecretStore.instanceId(originB)
        fixture.prefs.edit().putString(keyB, fixture.prefs.getString(keyA, null)).commit()
        assertNull(store.loadCloudflareSessionJson(originB))
        store.saveCloudflareSessionJson(originB, "synthetic-cloudflare-b")
        store.clearCloudflareSession(originA)
        assertNull(store.loadCloudflareSessionJson(originA))
        assertEquals("synthetic-cloudflare-b", store.loadCloudflareSessionJson(originB))
    }

    /** 存储键绑定正确也不能接纳 DTO 自报的其他源，更不能让网关令牌进入外部源请求。 */
    @Test
    fun cloudflareManagerRejectsPayloadWithDifferentDeclaredOrigin() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        val origin = "https://an.invalid"
        store.saveCloudflareSessionJson(origin,
            """{"serverOrigin":"https://c0.invalid","accessToken":"synthetic-cloudflare-other","clientId":"synthetic-client","tokenEndpoint":"https://gateway.invalid/token"}""")
        val manager = CloudflareAccessOAuthManager(store, NativeHttpTransport())
        assertNull(manager.loadSession(origin))
        assertNull(manager.accessTokenForUrl("$origin/api/v1/system/status"))
        assertNull(manager.accessTokenForUrl("https://external.invalid/public"))

        store.saveCloudflareSessionJson(origin,
            """{"serverOrigin":"$origin","accessToken":"synthetic-cloudflare-current","clientId":"synthetic-client","tokenEndpoint":"https://gateway.invalid/token"}""")
        assertEquals("synthetic-cloudflare-current", manager.accessTokenForUrl("$origin/api/v1/system/status"))
        manager.clearSession(origin)
        assertNull(manager.accessTokenForUrl("$origin/api/v1/system/status"))
    }

    /** 明文的非敏感图片缓存仍核对完整地址，损坏或错绑数据只影响自身且不恢复旧键。 */
    @Test
    fun malformedAndMisboundDataFailClosedWithoutAffectingOtherRecords() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        store.saveToken(INSTANCE_A, "synthetic-token-a")
        store.saveGlobalImageConfig(INSTANCE_A, GlobalImageConfigSnapshot(tmdbImageDomain = "a.invalid"))
        val imageKeyA = "img_cfg_v2_" + NativeSecretStore.instanceId(INSTANCE_A)
        val imageKeyB = "img_cfg_v2_" + NativeSecretStore.instanceId(INSTANCE_B)
        fixture.prefs.edit().putString(imageKeyB, fixture.prefs.getString(imageKeyA, null)).commit()
        assertNull(store.loadGlobalImageConfig(INSTANCE_B))
        assertEquals("a.invalid", store.loadGlobalImageConfig(INSTANCE_A)?.tmdbImageDomain)

        fixture.prefs.edit()
            .putString("tok_v2_" + NativeSecretStore.instanceId(INSTANCE_B), "invalid-ciphertext")
            .putString("cred_v2_" + NativeSecretStore.instanceId(INSTANCE_B), fixture.cipher.encrypt("not-json"))
            .putString(imageKeyB, "not-json")
            .commit()
        store.setRememberCredentials(INSTANCE_B, true)
        assertNull(store.loadToken(INSTANCE_B))
        assertNull(store.loadCredentials(INSTANCE_B))
        assertNull(store.loadGlobalImageConfig(INSTANCE_B))
        assertEquals("synthetic-token-a", store.loadToken(INSTANCE_A))
    }

    /** 同一 Editor 一次提交全部认证字段，读者不能观察到新令牌配旧账号或旧活动地址。 */
    @Test fun authenticationPersistsSecretsDirectoryAndActiveAddressInOneCommit() {
        val fixture = SecretStoreFixture(); val store = fixture.open()
        store.setRememberCredentials(INSTANCE_A, true)
        fixture.committedKeys.clear()
        assertTrue(store.commitAuthentication(
            SavedServerEntry("ignored", "A", INSTANCE_A, "new", 1), "new-token", true,
            "new" to "new-password", true, {},
        ).isSuccess)
        val expectedAuthenticationKeys = setOf("tok_v2_" + NativeSecretStore.instanceId(INSTANCE_A),
            "cred_v2_" + NativeSecretStore.instanceId(INSTANCE_A), "saved_servers_v1", "active_server_url_v1")
        assertEquals(2, fixture.committedKeys.size)
        assertEquals(1, fixture.committedKeys.count { it == expectedAuthenticationKeys })
        assertEquals("new-token", store.loadToken(INSTANCE_A))
        assertEquals("new" to "new-password", store.loadCredentials(INSTANCE_A))
        assertEquals("new", store.loadServers().single().username)
        assertEquals(INSTANCE_A, store.activeServerUrl())
    }

    /** 第二份秘密加密失败时还没有创建可写批次，原有令牌、密码与活动实例完全不变。 */
    @Test fun credentialEncryptionFailureDoesNotPartiallyPersistAuthentication() {
        val delegate = JvmSecretCipher()
        val cipher = object : NativeSecretCipher {
            /** 仅拒绝目标合成密码，复用真实 AES-GCM 执行其他加密。 */
            override fun encrypt(plain: String): String {
                check(!plain.contains("reject-password")) { "synthetic-encryption-failure" }
                return delegate.encrypt(plain)
            }
            /** 原有密文仍通过真实认证解密读取。 */
            override fun decrypt(encoded: String): String? = delegate.decrypt(encoded)
        }
        val fixture = SecretStoreFixture(cipher); val store = fixture.open()
        store.setRememberCredentials(INSTANCE_A, true)
        store.saveToken(INSTANCE_A, "old-token"); store.saveCredentials(INSTANCE_A, "old", "old-password")
        store.upsertServer(SavedServerEntry("ignored", "B", INSTANCE_B)); store.setActiveServerUrl(INSTANCE_B)
        val original = fixture.prefs.all.toMap(); fixture.committedKeys.clear()
        assertTrue(store.commitAuthentication(SavedServerEntry("ignored", "A", INSTANCE_A, "new"),
            "new-token", true, "new" to "reject-password", true, {}).isFailure)
        assertEquals(original, fixture.prefs.all)
        assertTrue(fixture.committedKeys.isEmpty())
        assertEquals("old-token", store.loadToken(INSTANCE_A))
    }

    /** commit 返回 false 也可能已更新内存；两种系统行为均恢复原始密文，不能冒充登录成功。 */
    @Test fun failedAuthenticationCommitRestoresRawRecordsAndReportsFailure() {
        for (applyMemory in listOf(false, true)) {
            val fixture = SecretStoreFixture(); val store = fixture.open()
            store.setRememberCredentials(INSTANCE_A, true)
            store.saveToken(INSTANCE_A, "old-token"); store.saveCredentials(INSTANCE_A, "old", "old-password")
            store.upsertServer(SavedServerEntry("ignored", "B", INSTANCE_B)); store.setActiveServerUrl(INSTANCE_B)
            val original = fixture.prefs.all.toMap()
            fixture.applyRejectedCommit = applyMemory
            fixture.rejectNextCommits = 1
            assertTrue(store.commitAuthentication(SavedServerEntry("ignored", "A", INSTANCE_A, "new"),
                "new-token", true, "new" to "new-password", true, {}).isFailure)
            assertEquals(original, fixture.prefs.all)
            assertEquals("old-token", store.loadToken(INSTANCE_A))
            assertEquals("old" to "old-password", store.loadCredentials(INSTANCE_A))
            assertEquals(INSTANCE_B, store.activeServerUrl())
        }
    }

    /** 真正落盘调用内发生取消，提交返回后先恢复旧批次再向外传播取消。 */
    @Test fun cancellationDuringAuthenticationCommitRestoresOriginalBatch() {
        val fixture = SecretStoreFixture(); val store = fixture.open()
        store.setRememberCredentials(INSTANCE_A, true)
        store.saveToken(INSTANCE_A, "old-token"); store.saveCredentials(INSTANCE_A, "old", "old-password")
        val original = fixture.prefs.all.toMap()
        var active = true
        fixture.beforeCommit = { active = false }
        try {
            store.commitAuthentication(SavedServerEntry("ignored", "A", INSTANCE_A, "new"),
                "new-token", true, "new" to "new-password", true,
                { if (!active) throw java.util.concurrent.CancellationException("synthetic-cancel") })
            throw AssertionError("取消必须传播")
        } catch (expected: java.util.concurrent.CancellationException) {
            assertEquals(original, fixture.prefs.all)
        }
    }

    /** 模拟候选 Editor 已耐久写入后进程立即崩溃，冷启动必须按 PREPARED 原样恢复旧秘密和实例目录。 */
    @Test fun coldRestartAfterPreparedAuthenticationRestoresOriginalDiskSnapshot() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        store.setRememberCredentials(INSTANCE_A, true)
        store.saveToken(INSTANCE_A, "old-token")
        store.saveCredentials(INSTANCE_A, "old", "old-password")
        store.upsertServer(SavedServerEntry("old", "Old A", INSTANCE_A, "old", 1))
        store.upsertServer(SavedServerEntry("other", "B", INSTANCE_B, "member-b", 2))
        store.setActiveServerUrl(INSTANCE_B)
        val originalTokenCiphertext = fixture.preferenceDisk.disk[
            "tok_v2_${NativeSecretStore.instanceId(INSTANCE_A)}",
        ]

        var ensureCalls = 0
        var processDied = false
        try {
            store.commitAuthentication(
                SavedServerEntry("new", "New A", INSTANCE_A, "new", 3),
                "new-token", true, "new" to "new-password", true,
            ) {
                ensureCalls++
                if (ensureCalls == 4) throw ThreadDeath()
            }
        } catch (_: ThreadDeath) {
            processDied = true
        }
        assertTrue("模拟崩溃必须发生在候选提交之后", processDied)
        assertEquals(AuthenticationJournalPhase.PREPARED, fixture.journalDisk.record?.phase)
        val candidateTokenCiphertext = fixture.preferenceDisk.disk[
            "tok_v2_${NativeSecretStore.instanceId(INSTANCE_A)}",
        ] as String
        assertNotEquals(originalTokenCiphertext, candidateTokenCiphertext)
        assertFalse(candidateTokenCiphertext.contains("new-token"))

        val reopenedFixture = fixture.coldReopen()
        val reopened = reopenedFixture.open()
        assertEquals("old-token", reopened.loadToken(INSTANCE_A))
        assertEquals("old" to "old-password", reopened.loadCredentials(INSTANCE_A))
        assertEquals(INSTANCE_B, reopened.activeServerUrl())
        assertEquals("old", reopened.loadServers().single { it.url == INSTANCE_A }.username)
        assertNull(reopenedFixture.journalDisk.record)
    }

    /** 回滚备份未能清除时拒绝退出/遗忘写入，之后恢复并成功清除的秘密不能在下次冷启动复活。 */
    @Test fun failedPreparedBackupCleanupBlocksSecretDeletionUntilRecoveryCompletes() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        store.setRememberCredentials(INSTANCE_A, true)
        store.saveToken(INSTANCE_A, "old-token")
        store.saveCredentials(INSTANCE_A, "old", "old-password")

        var ensureCalls = 0
        try {
            store.commitAuthentication(
                SavedServerEntry("new", "A", INSTANCE_A, "new", 3),
                "new-token", true, "new" to "new-password", true,
            ) {
                ensureCalls++
                if (ensureCalls == 4) throw ThreadDeath()
            }
        } catch (_: ThreadDeath) {
            // 模拟系统直接终止进程，不执行事务 catch 中的即时补救。
        }

        val reopenedFixture = fixture.coldReopen()
        reopenedFixture.rejectCommitAt = 2 // 回滚成功，随后删除备份失败
        val reopened = reopenedFixture.open()
        reopenedFixture.rejectCommits = true
        assertFalse(reopened.clearToken(INSTANCE_A))
        assertTrue(reopened.remembersCredentials(INSTANCE_A))

        reopenedFixture.rejectCommits = false
        assertTrue(reopened.recoverAuthentication())
        assertEquals("old-token", reopened.loadToken(INSTANCE_A))
        assertTrue(reopened.clearToken(INSTANCE_A))
        assertTrue(reopened.clearCredentials(INSTANCE_A))
        val finalRestart = reopenedFixture.coldReopen().open()
        assertNull(finalRestart.loadToken(INSTANCE_A))
        assertNull(finalRestart.loadCredentials(INSTANCE_A))
    }

    /** COMMITTED 仅为清理日志失败时保留新提交；冷启动无论 unlink 前后失败都不能回滚账号。 */
    @Test fun coldRestartAfterCommittedJournalCleanupFailureKeepsCandidateAuthentication() {
        for (deleteBeforeFailure in listOf(false, true)) {
            val fixture = SecretStoreFixture()
            val store = fixture.open()
            store.setRememberCredentials(INSTANCE_A, true)
            store.saveToken(INSTANCE_A, "old-token")
            store.saveCredentials(INSTANCE_A, "old", "old-password")
            fixture.journalDisk.failClear = true
            fixture.journalDisk.failClearAfterDelete = deleteBeforeFailure

            assertTrue(store.commitAuthentication(
                SavedServerEntry("new", "A", INSTANCE_A, "new", 3),
                "new-token", true, "new" to "new-password", true, {},
            ).isSuccess)
            val reopenedFixture = fixture.coldReopen()
            reopenedFixture.journalDisk.failClear = false
            reopenedFixture.journalDisk.failClearAfterDelete = false
            val reopened = reopenedFixture.open()
            assertEquals("new-token", reopened.loadToken(INSTANCE_A))
            assertEquals("new" to "new-password", reopened.loadCredentials(INSTANCE_A))
            assertEquals("new", reopened.loadServers().single { it.url == INSTANCE_A }.username)
            assertEquals(INSTANCE_A, reopened.activeServerUrl())
        }
    }

    /** COMMITTED 清理后第二次日志读取失败必须拒绝新登录，避免覆盖旧日志并遗失其备份引用。 */
    @Test fun journalReadFailureBetweenRecoveryAndNewTransactionBlocksCommit() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        val tokenKey = "tok_v2_${NativeSecretStore.instanceId(INSTANCE_A)}"
        fixture.journalDisk.record = AuthenticationJournalRecord(
            "0123456789abcdef0123456789abcdef",
            AuthenticationJournalPhase.COMMITTED,
            setOf(tokenKey, "saved_servers_v1", "active_server_url_v1"),
        )
        fixture.journalDisk.failClear = true
        fixture.journalDisk.failReadAt = fixture.journalDisk.readCount + 2
        fixture.committedKeys.clear()

        val result = store.commitAuthentication(
            SavedServerEntry("new", "A", INSTANCE_A, "new", 3),
            "candidate-token", true, null, false, {},
        )
        assertTrue(result.isFailure)
        assertFalse(fixture.committedKeys.any { tokenKey in it })
        assertFalse(fixture.prefs.contains(tokenKey))
        assertEquals(AuthenticationJournalPhase.COMMITTED, fixture.journalDisk.record?.phase)
    }

    /** 不完整的 PRESENT 标记/密文快照必须保留候选值和 PREPARED 日志，不能假装恢复成功。 */
    @Test fun malformedAuthenticationBackupFailsClosedWithoutRemovingOriginalValue() {
        val fixture = SecretStoreFixture()
        val store = fixture.open()
        store.saveToken(INSTANCE_A, "original-token")
        val tokenKey = "tok_v2_${NativeSecretStore.instanceId(INSTANCE_A)}"
        val transactionId = "0123456789abcdef0123456789abcdef"
        val candidate = "candidate-encrypted-record"
        fixture.prefs.edit()
            .putBoolean("auth_backup_present_v1_${transactionId}_0", true)
            .putString(tokenKey, candidate)
            .commit()
        fixture.journalDisk.record = AuthenticationJournalRecord(
            transactionId, AuthenticationJournalPhase.PREPARED, setOf(tokenKey),
        )

        assertNull(store.loadToken(INSTANCE_A))
        assertEquals(AuthenticationJournalPhase.PREPARED, fixture.journalDisk.record?.phase)
        assertEquals(candidate, fixture.prefs.getString(tokenKey, null))
        assertTrue(fixture.prefs.contains("auth_backup_present_v1_${transactionId}_0"))
        assertTrue(store.authenticationRecoveryNotice.orEmpty().contains("恢复失败"))
    }

    /** 文件日志以同步内容和原子替换维持阶段；测试临时数据优先放外置盘，CI 使用隔离目录。 */
    @Test fun fileAuthenticationJournalRoundTripsAndClearsDurableRecord() {
        val externalRoot = java.io.File("/Volumes/DISK/TmpBuild")
        val temporaryRoot = if (externalRoot.isDirectory) {
            externalRoot
        } else {
            java.io.File(System.getenv("RUNNER_TEMP") ?: System.getProperty("java.io.tmpdir"))
        }
        val root = java.io.File(temporaryRoot, "moviepilot-remediation-r03/journal-tests")
        assertTrue(root.mkdirs() || root.isDirectory)
        val directory = java.io.File(root, java.util.UUID.randomUUID().toString())
        assertTrue(directory.mkdirs())
        try {
            val journal = FileAuthenticationJournal(directory) { }
            val record = AuthenticationJournalRecord(
                "0123456789abcdef0123456789abcdef",
                AuthenticationJournalPhase.PREPARED,
                setOf("tok_v2_${NativeSecretStore.instanceId(INSTANCE_A)}", "saved_servers_v1", "active_server_url_v1"),
            )
            journal.write(record)
            assertEquals(record, FileAuthenticationJournal(directory) { }.read())
            journal.write(record.copy(phase = AuthenticationJournalPhase.COMMITTED))
            assertEquals(AuthenticationJournalPhase.COMMITTED, FileAuthenticationJournal(directory) { }.read()?.phase)
            journal.clear()
            assertNull(FileAuthenticationJournal(directory) { }.read())
        } finally {
            directory.deleteRecursively()
        }
    }

    companion object {
        private const val INSTANCE_A = "https://nas.invalid/Aa"
        private const val INSTANCE_B = "https://nas.invalid/BB"
    }
}

/** 隔离每个测试的偏好文件，只替换 Android 系统存储与密钥托管边界。 */
private class SecretStoreFixture(
    val cipher: NativeSecretCipher = JvmSecretCipher(),
    initialDisk: Map<String, Any> = emptyMap(),
    val journalDisk: TestAuthenticationJournalDisk = TestAuthenticationJournalDisk(),
) {
    val preferenceDisk = TestPreferencesDisk(initialDisk)
    val journal = TestAuthenticationJournal(journalDisk)
    var rejectCommits: Boolean = false
    var throwCommits: Boolean = false
    var rejectNextCommits: Int = 0
    var rejectCommitAt: Int? = null
    private var commitNumber = 0
    var applyRejectedCommit: Boolean = false
    var beforeCommit: (() -> Unit)? = null
    val committedKeys = mutableListOf<Set<String>>()
    val prefs: SharedPreferences = isolatedPreferences(
        state = preferenceDisk,
        canCommit = {
            commitNumber++
            if (rejectNextCommits > 0) { rejectNextCommits--; false }
            else if (rejectCommitAt == commitNumber) false
            else !rejectCommits
        },
        throwCommit = { throwCommits },
        applyRejected = { applyRejectedCommit },
        beforeCommit = { beforeCommit?.invoke() },
        onCommit = { keys -> committedKeys += keys.filterNot { it.startsWith("auth_backup_") }.toSet() },
    )

    /** 在同一偏好文件上重建生产存储，模拟进程重启与初始化迁移。 */
    fun open(): NativeSecretStore = NativeSecretStore(prefs, cipher, journal)

    /** 冷重启只装入已提交的磁盘快照，并复用外置认证日志。 */
    fun coldReopen(rejectCommits: Boolean = false): SecretStoreFixture =
        SecretStoreFixture(cipher, preferenceDisk.diskSnapshot(), journalDisk).also { it.rejectCommits = rejectCommits }
}

/** 独立模拟 SharedPreferences 内存视图与严格 commit 后的磁盘快照。 */
private class TestPreferencesDisk(initial: Map<String, Any> = emptyMap()) {
    val memory = initial.toMutableMap()
    val disk = initial.toMutableMap()
    /** 模拟进程重启，仅保留 commit 成功写入的独立磁盘副本。 */
    fun diskSnapshot(): Map<String, Any> = disk.toMap()
}

/** 在加密边界控制一次真实存储写入的时序，复现登录迟到与关闭密码记忆的交错。 */
private class BlockingSecretCipher(private val beforeEncrypt: () -> Unit) : NativeSecretCipher {
    private val delegate = JvmSecretCipher()

    /** 只阻塞密文准备阶段，不替换生产的偏好写入和完整地址绑定。 */
    override fun encrypt(plain: String): String {
        beforeEncrypt()
        return delegate.encrypt(plain)
    }

    /** 保持真实认证解密，其他线程可以读取已完成的独立载荷。 */
    override fun decrypt(encoded: String): String? = delegate.decrypt(encoded)
}

/** 使用合成密钥和真实 AES-GCM，避免把生产加密边界替换成恒等变换。 */
internal class JvmSecretCipher : NativeSecretCipher {
    private val key = SecretKeySpec(ByteArray(32) { index -> (index + 1).toByte() }, "AES")

    /** 每条记录生成独立 IV，保留与设备密文一致的 IV 与认证标签语义。 */
    override fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        return Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(plain.toByteArray(Charsets.UTF_8)))
    }

    /** 格式错误、短密文或认证失败返回空值，不把损坏内容交给生产解码。 */
    override fun decrypt(encoded: String): String? = runCatching {
        val bytes = Base64.getDecoder().decode(encoded)
        require(bytes.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        String(cipher.doFinal(bytes.copyOfRange(12, bytes.size)), Charsets.UTF_8)
    }.getOrNull()
}

/** 内存偏好遵守编辑器在 apply / commit 时整批可见的语义，不模拟实例绑定或迁移逻辑。 */
private fun isolatedPreferences(
    state: TestPreferencesDisk,
    canCommit: () -> Boolean,
    throwCommit: () -> Boolean = { false },
    applyRejected: () -> Boolean = { false },
    beforeCommit: () -> Unit = {},
    onCommit: (Set<String>) -> Unit = {},
): SharedPreferences {
    val values = state.memory

    /** 每次 edit 使用独立草稿，移除与清空只在提交时影响读者。 */
    fun editor(): SharedPreferences.Editor {
        val pending = linkedMapOf<String, Any?>()
        var clearsAll = false
        lateinit var proxy: SharedPreferences.Editor
        proxy = Proxy.newProxyInstance(
            SharedPreferences.Editor::class.java.classLoader,
            arrayOf(SharedPreferences.Editor::class.java),
        ) { _, method, args ->
            when (method.name) {
                "clear" -> { clearsAll = true; proxy }
                "remove" -> { pending[args!![0] as String] = null; proxy }
                "apply", "commit" -> {
                    if (method.name == "commit") { beforeCommit(); onCommit(pending.keys.toSet()) }
                    if (method.name == "commit" && throwCommit()) throw java.io.IOException("synthetic commit interruption")
                    val accepted = method.name != "commit" || canCommit()
                    if (accepted || applyRejected()) {
                        if (clearsAll) values.clear()
                        pending.forEach { (key, value) ->
                            if (value == null) values.remove(key) else values[key] = value
                        }
                    }
                    if (method.name == "commit" && accepted) {
                        if (clearsAll) state.disk.clear()
                        pending.forEach { (key, value) ->
                            if (value == null) state.disk.remove(key) else state.disk[key] = value
                        }
                    }
                    if (method.name == "commit") accepted else null
                }
                else -> {
                    if (method.name.startsWith("put")) {
                        pending[args!![0] as String] = args[1]
                    }
                    proxy
                }
            }
        } as SharedPreferences.Editor
        return proxy
    }

    return Proxy.newProxyInstance(
        SharedPreferences::class.java.classLoader,
        arrayOf(SharedPreferences::class.java),
    ) { _, method, args ->
        when (method.name) {
            "edit" -> editor()
            "getAll" -> values.toMap()
            "contains" -> values.containsKey(args!![0])
            "registerOnSharedPreferenceChangeListener", "unregisterOnSharedPreferenceChangeListener" -> null
            else -> if (method.name.startsWith("get")) values[args!![0]] ?: args[1] else null
        }
    } as SharedPreferences
}

/** 测试 journal 磁盘快照，可分别注入同步、删除及读取失败。 */
internal class TestAuthenticationJournalDisk(var record: AuthenticationJournalRecord? = null) {
    var failReads = false
    var failReadAt: Int? = null
    var readCount: Int = 0
    var failWritePhase: AuthenticationJournalPhase? = null
    var failClear = false
    var failClearAfterDelete = false
}

/** 测试专用独立日志介质；记录与 Preferences 磁盘快照分离。 */
internal class TestAuthenticationJournal(private val disk: TestAuthenticationJournalDisk = TestAuthenticationJournalDisk()) : AuthenticationJournal {
    /** 冷启动只从日志磁盘状态读取，不依赖上次对象内存。 */
    override fun read(): AuthenticationJournalRecord? {
        disk.readCount++
        check(!disk.failReads && disk.failReadAt != disk.readCount) { "synthetic journal read failure" }
        return disk.record?.copy(keys = disk.record!!.keys.toSet())
    }
    /** 写入阶段状态可控，模拟完成 fsync 前失败或落盘后回执丢失。 */
    override fun write(record: AuthenticationJournalRecord) {
        if (disk.failWritePhase == record.phase) throw java.io.IOException("synthetic journal write failure")
        disk.record = record.copy(keys = record.keys.toSet())
    }
    /** 删除可以在元数据确认前或删除后抛错，供 COMMITTED GC 恢复回归。 */
    override fun clear() {
        if (disk.failClear && !disk.failClearAfterDelete) throw java.io.IOException("synthetic journal unlink failure")
        disk.record = null
        if (disk.failClear && disk.failClearAfterDelete) throw java.io.IOException("synthetic journal directory sync failure")
    }
}
