package com.moviepilot.feature.subscribe

import com.moviepilot.rustbridge.PluginItemDto
import com.moviepilot.rustbridge.UserIdentity
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 纯 JVM 回归：认证作用域、目录单次/在途复用、取消及迟到回调不依赖 Android 或网络。 */
@OptIn(ExperimentalCoroutinesApi::class)
class SubscriptionAvatarScopeTest {
    private val admin = UserIdentity(id = 1, name = "admin", isSuperuser = true, avatar = "self")
    private val repositoryOwner = Any()

    private fun newScope(user: UserIdentity? = admin) = SubscriptionAvatarScope(
        repositoryOwner = repositoryOwner,
        serverUrl = "https://server.test",
        token = "synthetic-scope-value",
        currentUser = user,
    )

    @Test fun pluginDirectoryIsFetchedOnceAndResolvedIconsRemainUnchanged() = runTest {
        val scope = newScope()
        var userCalls = 0
        var pluginCalls = 0
        val icon = "https://server.test/plugin_icon/auto%20%2B.png"
        repeat(3) { index ->
            scope.loadDirectoryIfNeeded(
                ownerNames = setOf("自动订阅", "source$index"),
                fetchUsers = { userCalls++; listOf(UserIdentity(name = "no-avatar", avatar = null)) },
                fetchPlugins = {
                    pluginCalls++
                    listOf(PluginItemDto(name = "自动订阅", icon = icon, installed = true))
                },
                resolveImage = { value -> value?.let { "resolved:$it" } },
                isCurrentScope = { true },
            )
        }
        assertEquals(1, userCalls)
        assertEquals(1, pluginCalls)
        assertEquals(mapOf("自动订阅" to icon), scope.directory.value.plugins)
        assertTrue("账号缺失头像也必须保留同名优先级", "no-avatar" in scope.directory.value.users)
        assertEquals(
            SubscriptionAvatarSource(icon, isPlugin = true),
            subscriptionAvatarSources(admin, setOf("自动订阅"), scope.directory.value) { it }["自动订阅"],
        )
    }

    @Test fun pluginDirectoryIsNeverFetchedForOrdinaryUnauthenticatedSelfOnlyOrObsoleteScopes() = runTest {
        var calls = 0
        val cases = listOf(
            newScope(admin.copy(isSuperuser = false)) to setOf("自动订阅"),
            newScope(null) to setOf("自动订阅"),
            SubscriptionAvatarScope(repositoryOwner, null, null, admin) to setOf("自动订阅"),
            newScope() to setOf("admin"),
            newScope() to emptySet(),
        )
        cases.forEach { (scope, owners) ->
            scope.loadDirectoryIfNeeded(
                ownerNames = owners,
                fetchUsers = { calls++; emptyList() },
                fetchPlugins = { calls++; emptyList() },
                resolveImage = { it },
                isCurrentScope = { true },
            )
            assertEquals(SubscriptionAvatarDirectory(), scope.directory.value)
        }
        newScope().loadDirectoryIfNeeded(setOf("自动订阅"), { calls++; emptyList() }, { calls++; emptyList() }, { it }, { false })
        assertEquals(0, calls)
    }

    @Test fun accountDirectoryFailureDoesNotSuppressInstalledPluginIcons() = runTest {
        val scope = newScope()
        scope.loadDirectoryIfNeeded(
            ownerNames = setOf("自动订阅"),
            fetchUsers = { error("controlled user directory failure") },
            fetchPlugins = { listOf(PluginItemDto(name = "自动订阅", icon = "plugin:resolved", installed = true)) },
            resolveImage = { it },
            isCurrentScope = { true },
        )
        assertTrue(scope.directory.value.users.isEmpty())
        assertEquals(mapOf("自动订阅" to "plugin:resolved"), scope.directory.value.plugins)
        val otherScope = newScope()
        otherScope.loadDirectoryIfNeeded(
            ownerNames = setOf("alice"),
            fetchUsers = { listOf(UserIdentity(name = "alice", avatar = "alice:resolved")) },
            fetchPlugins = { error("controlled plugin directory failure") },
            resolveImage = { it },
            isCurrentScope = { true },
        )
        assertEquals(mapOf("alice" to "alice:resolved"), otherScope.directory.value.users)
        assertTrue(otherScope.directory.value.plugins.isEmpty())
    }

    @Test fun latePluginDirectoryCannotPublishAfterScopeReplacement() = runTest {
        val old = newScope()
        var current = old
        val release = CompletableDeferred<List<PluginItemDto>>()
        val task = async {
            old.loadDirectoryIfNeeded(
                setOf("自动订阅"), { emptyList() }, { release.await() }, { it }, { current === old },
            )
        }
        runCurrent()
        val replacement = newScope(admin.copy(id = 2))
        current = replacement
        replacement.loadDirectoryIfNeeded(
            setOf("自动订阅"), { emptyList() },
            { listOf(PluginItemDto(name = "自动订阅", icon = "fresh:plugin", installed = true)) },
            { it }, { current === replacement },
        )
        release.complete(listOf(PluginItemDto(name = "自动订阅", icon = "stale:plugin", installed = true)))
        task.await()
        assertTrue(old.directory.value.plugins.isEmpty())
        assertEquals(mapOf("自动订阅" to "fresh:plugin"), current.directory.value.plugins)
    }

    @Test fun pluginDirectoryCallbackSwallowingCancellationCannotCommit() = runTest {
        val scope = newScope()
        var returnedNormally = false
        var swallowed = false
        val task = launch {
            scope.loadDirectoryIfNeeded(
                ownerNames = setOf("自动订阅"),
                fetchUsers = { emptyList() },
                fetchPlugins = {
                    currentCoroutineContext().cancel()
                    runCatching { currentCoroutineContext().ensureActive() }.getOrElse { swallowed = true }
                    listOf(PluginItemDto(name = "自动订阅", icon = "stale:plugin", installed = true))
                },
                resolveImage = { it },
                isCurrentScope = { true },
            )
            returnedNormally = true
        }
        task.join()
        assertTrue(swallowed)
        assertFalse(returnedNormally)
        assertTrue(scope.directory.value.plugins.isEmpty())
    }

    @Test fun ordinaryUsersUnauthenticatedAndSelfOnlyListsNeverFetchDirectory() = runTest {
        var fetchCount = 0
        val scope = newScope()
        val cases = listOf(
            newScope(admin.copy(isSuperuser = false)) to setOf("admin", "alice"),
            newScope(null) to setOf("alice"),
            SubscriptionAvatarScope(repositoryOwner, null, null, admin) to setOf("alice"),
            scope to emptySet(),
            scope to setOf("admin"),
        )
        cases.forEach { (avatarScope, owners) ->
            avatarScope.loadDirectoryIfNeeded(
                ownerNames = owners,
                fetchUsers = { fetchCount++; error("directory must not be requested") },
                resolveImage = { it },
                isCurrentScope = { true },
            )
            assertTrue(avatarScope.directoryAvatars.value.isEmpty())
        }
        assertEquals(0, fetchCount)
        // 大小写不同不是自己；普通用户仍不访问目录，管理员则按其他名字处理。
        assertTrue(scope.needsDirectory(setOf("Admin")))
    }

    @Test fun oneDemandReadIsReusedAcrossRefreshHydrationAndNewOwnerSets() = runTest {
        val scope = newScope()
        var fetchCount = 0
        val fetch: suspend () -> List<UserIdentity> = {
            fetchCount++
            listOf(
                admin.copy(avatar = "stale:self"), UserIdentity(name = "alice", avatar = "old:A"),
                UserIdentity(name = "alice", avatar = "A"), UserIdentity(name = "bob", avatar = "B"),
                UserIdentity(name = "Alice", avatar = "case-sensitive"), UserIdentity(name = "", avatar = "invalid"),
                UserIdentity(name = "blank", avatar = " "),
            )
        }
        suspend fun load(owners: Set<String>) = scope.loadDirectoryIfNeeded(owners, fetch, { it }, { true })
        load(emptySet())
        load(setOf("admin"))
        assertEquals(0, fetchCount)
        load(setOf("alice"))
        load(setOf("alice")) // 下拉/后台刷新产生相同 owner，不重读。
        val hydrated = admin.copy(avatar = "hydrated", email = "changed@test.invalid")
        assertTrue(scope.matches(repositoryOwner, "https://server.test", "synthetic-scope-value", hydrated))
        load(setOf("admin", "bob"))
        load(emptySet())
        load(setOf("alice"))
        assertEquals(1, fetchCount)
        assertEquals(mapOf("alice" to "A", "bob" to "B", "Alice" to "case-sensitive"), scope.directoryAvatars.value)
        assertEquals(
            mapOf("admin" to "hydrated", "bob" to "B"),
            subscriptionUserAvatars(hydrated, setOf("admin", "bob"), scope.directoryAvatars.value) { it },
        )
    }

    @Test fun concurrentDemandWaitsForOneInFlightDirectoryIncludingNewOwners() = runTest {
        val scope = newScope()
        val release = CompletableDeferred<List<UserIdentity>>()
        var fetchCount = 0
        val fetch: suspend () -> List<UserIdentity> = { fetchCount++; release.await() }
        val loads = listOf(setOf("alice"), setOf("bob"), setOf("carol")).map { owners ->
            async { scope.loadDirectoryIfNeeded(owners, fetch, { it }, { true }) }
        }
        runCurrent()
        assertEquals(1, fetchCount)
        assertTrue(loads.all { !it.isCompleted })
        release.complete(listOf(UserIdentity(name = "alice", avatar = "A"), UserIdentity(name = "bob", avatar = "B")))
        loads.awaitAll()
        assertEquals(1, fetchCount)
        assertEquals(mapOf("bob" to "B"), subscriptionUserAvatars(admin, setOf("bob"), scope.directoryAvatars.value) { it })
    }

    @Test fun failureIsAttemptedOnceAndDoesNotAffectSelfAvatar() = runTest {
        val scope = newScope()
        var fetchCount = 0
        repeat(3) {
            scope.loadDirectoryIfNeeded(
                ownerNames = setOf("admin", "member$it"),
                fetchUsers = { fetchCount++; error("403 directory unavailable") },
                resolveImage = { it },
                isCurrentScope = { true },
            )
        }
        assertEquals(1, fetchCount)
        assertTrue(scope.directoryAvatars.value.isEmpty())
        assertEquals(mapOf("admin" to "self"), subscriptionUserAvatars(admin, setOf("admin"), scope.directoryAvatars.value) { it })
    }

    @Test fun everyAuthenticationFieldStartsFreshScopeButAvatarHydrationDoesNot() = runTest {
        val original = newScope()
        val baseServer = "https://server.test"
        // 同尾字符串证明比较完整 token；全部为测试用合成值，非真实凭据。
        val baseToken = "synthetic-prefix-A-shared-tail"
        val scope = SubscriptionAvatarScope(repositoryOwner, baseServer, baseToken, admin)
        scope.loadDirectoryIfNeeded(setOf("alice"), { listOf(UserIdentity(name = "alice", avatar = "old")) }, { it }, { true })
        val variants = listOf(
            Triple(Any(), baseServer, baseToken) to admin,
            Triple(repositoryOwner, "https://other.test", baseToken) to admin,
            Triple(repositoryOwner, baseServer, "synthetic-prefix-B-shared-tail") to admin,
            Triple(repositoryOwner, baseServer, baseToken) to admin.copy(id = 2),
            Triple(repositoryOwner, baseServer, baseToken) to admin.copy(name = "Admin"),
            Triple(repositoryOwner, baseServer, baseToken) to admin.copy(isSuperuser = false),
        )
        variants.forEach { (auth, identity) ->
            val (owner, server, token) = auth
            assertFalse(scope.matches(owner, server, token, identity))
            val replacement = SubscriptionAvatarScope(owner, server, token, identity)
            assertNotSame(scope, replacement)
            assertTrue(replacement.directoryAvatars.value.isEmpty())
            assertTrue(subscriptionUserAvatars(identity, setOf("alice"), replacement.directoryAvatars.value) { it }.isEmpty())
        }
        assertTrue(scope.matches(repositoryOwner, baseServer, baseToken, admin.copy(avatar = "new", email = "new@test.invalid")))
        assertFalse(scope.matches(repositoryOwner, null, null, null))
        assertNotSame(original, scope)
        assertFalse(scope.toString().contains(baseToken))
    }

    @Test fun cancellationThrownByDirectoryIsPropagated() = runTest {
        val scope = newScope()
        var cancelled = false
        try {
            scope.loadDirectoryIfNeeded(
                setOf("member"), { throw CancellationException("cancelled directory") }, { it }, { true },
            )
        } catch (_: CancellationException) {
            cancelled = true
        }
        assertTrue(cancelled)
        assertTrue(scope.directoryAvatars.value.isEmpty())
    }

    @Test fun alreadyCancelledCoroutineNeverCallsDirectory() = runTest {
        val scope = newScope()
        var fetchCount = 0
        var returnedNormally = false
        val task = launch {
            currentCoroutineContext().cancel()
            scope.loadDirectoryIfNeeded(setOf("member"), { fetchCount++; emptyList() }, { it }, { true })
            returnedNormally = true
        }
        task.join()
        assertEquals(0, fetchCount)
        assertFalse(returnedNormally)
    }

    @Test fun nonCooperativeDirectoryThatSwallowsCancellationCannotCommitOrReturnNormally() = runTest {
        val scope = newScope()
        var fetchCount = 0
        var swallowed = false
        var returnedNormally = false
        val task = launch {
            scope.loadDirectoryIfNeeded(
                ownerNames = setOf("member"),
                fetchUsers = {
                    fetchCount++
                    // 模拟仓库 runCatching/getOrDefault 吞掉取消并继续返回旧账号数据。
                    currentCoroutineContext().cancel()
                    runCatching { currentCoroutineContext().ensureActive() }.getOrElse { swallowed = true }
                    listOf(UserIdentity(name = "member", avatar = "stale"))
                },
                resolveImage = { it },
                isCurrentScope = { true },
            )
            returnedNormally = true
        }
        task.join()
        assertEquals(1, fetchCount)
        assertTrue(swallowed)
        assertFalse(returnedNormally)
        assertTrue(scope.directoryAvatars.value.isEmpty())
        // 同代仍最多一次；页面 owner 变动不重启 scope task，只有真正换代才允许新请求。
        scope.loadDirectoryIfNeeded(setOf("another"), { fetchCount++; emptyList() }, { it }, { true })
        assertEquals(1, fetchCount)
        val replacement = newScope()
        replacement.loadDirectoryIfNeeded(setOf("member"), { fetchCount++; listOf(UserIdentity(name = "member", avatar = "fresh")) }, { it }, { true })
        assertEquals(2, fetchCount)
        assertEquals(mapOf("member" to "fresh"), replacement.directoryAvatars.value)
    }

    @Test fun lateDirectoryCannotPublishIntoReplacedScopeEvenWithoutCancellation() = runTest {
        val old = newScope()
        var current = old
        val release = CompletableDeferred<List<UserIdentity>>()
        val obsoleteTask = async {
            old.loadDirectoryIfNeeded(setOf("member"), { release.await() }, { it }, { current === old })
        }
        runCurrent()
        val replacement = newScope(admin.copy(id = 2))
        current = replacement
        replacement.loadDirectoryIfNeeded(setOf("member"), { listOf(UserIdentity(name = "member", avatar = "fresh")) }, { it }, { current === replacement })
        release.complete(listOf(UserIdentity(name = "member", avatar = "stale")))
        obsoleteTask.await()
        assertTrue(old.directoryAvatars.value.isEmpty())
        assertEquals(mapOf("member" to "fresh"), current.directoryAvatars.value)
    }

    @Test fun scopeRecheckAfterImageResolutionRejectsAResultWhoseScopeJustChanged() = runTest {
        val old = newScope()
        var current = old
        val replacement = newScope()
        old.loadDirectoryIfNeeded(
            ownerNames = setOf("member"),
            fetchUsers = { listOf(UserIdentity(name = "member", avatar = "stale")) },
            resolveImage = { current = replacement; it },
            isCurrentScope = { current === old },
        )
        assertTrue(old.directoryAvatars.value.isEmpty())
        assertTrue(current.directoryAvatars.value.isEmpty())
    }

    @Test fun cancellationIsCheckedBeforeCommitAndBeforeReturningWithoutADirectoryRead() = runTest {
        val scope = newScope()
        var returnedNormally = false
        val task = launch {
            val context = currentCoroutineContext()
            scope.loadDirectoryIfNeeded(
                setOf("member"), { listOf(UserIdentity(name = "member", avatar = "stale")) },
                { context.cancel(); it }, { true },
            )
            returnedNormally = true
        }
        task.join()
        assertFalse(returnedNormally)
        assertTrue(scope.directoryAvatars.value.isEmpty())
        var current = true
        var noDemandReturned = false
        val noDemand = launch {
            val context = currentCoroutineContext()
            scope.loadDirectoryIfNeeded(emptySet(), { error("unexpected fetch") }, { it }, { current })
            context.cancel()
            // 即使无需访问目录，return 前也不可把取消协程当成功返回。
            scope.loadDirectoryIfNeeded(emptySet(), { error("unexpected fetch") }, { it }, { current })
            noDemandReturned = true
        }
        noDemand.join()
        assertFalse(noDemandReturned)
    }

    @Test fun obsoleteScopeDoesNotStartDirectoryAndSameCredentialsAfterLogoutStillNeedNewObject() = runTest {
        val old = newScope()
        var calls = 0
        old.loadDirectoryIfNeeded(setOf("alice"), { calls++; emptyList() }, { it }, { false })
        assertEquals(0, calls)
        // 登出再登录即使凭据恰好相同，也由页面 remember 中间的空身份创建新对象，不能复活旧对象。
        val loggedOut = SubscriptionAvatarScope(repositoryOwner, null, null, null)
        val relogged = newScope()
        assertNotSame(old, loggedOut)
        assertNotSame(old, relogged)
        assertFalse(old.matches(repositoryOwner, null, null, null))
        relogged.loadDirectoryIfNeeded(setOf("alice"), { calls++; listOf(UserIdentity(name = "alice", avatar = "fresh")) }, { it }, { true })
        assertEquals(1, calls)
        assertTrue(old.directoryAvatars.value.isEmpty())
        assertEquals(mapOf("alice" to "fresh"), relogged.directoryAvatars.value)
    }
}
