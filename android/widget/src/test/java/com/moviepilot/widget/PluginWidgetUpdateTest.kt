package com.moviepilot.widget

import android.app.Application
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProviderInfo
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.ContextWrapper
import android.content.SharedPreferences
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.UserIdentity
import com.moviepilot.rustcore.PermissionsFfi
import android.os.Looper
import androidx.glance.action.actionParametersOf
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.state.getAppWidgetState
import androidx.glance.state.PreferencesGlanceStateDefinition
import androidx.work.Configuration
import androidx.work.ListenableWorker
import androidx.work.WorkManager
import androidx.work.WorkerFactory
import androidx.work.WorkerParameters
import androidx.work.testing.SynchronousExecutor
import androidx.work.testing.TestListenableWorkerBuilder
import androidx.work.testing.WorkManagerTestInitHelper
import androidx.work.workDataOf
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import com.moviepilot.rustbridge.NativeWidgetSessionStore
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements

/** 回归真实 Glance 广播的 PendingResult 所有权，以及插件小组件的后台同步边界。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [29, 35], manifest = Config.NONE)
class PluginWidgetUpdateTest {
    private lateinit var context: Application
    private lateinit var receiver: MoviePilotPluginWidgetReceiver
    private lateinit var factory: RecordingWorkerFactory

    /** 使用内存 WorkManager，保留真实接收器与同步代码，隔离长驻 Glance 渲染任务。 */
    @Before
    fun setUp() {
        context = RuntimeEnvironment.getApplication()
        NativeWidgetSessionStore.useJvmJournalForTesting(context, context.filesDir)
        NativeWidgetSessionStore.setActiveScope(context, "test-owner", "test-scope")
        factory = RecordingWorkerFactory()
        val configuration = Configuration.Builder()
            .setExecutor(SynchronousExecutor())
            .setWorkerFactory(factory)
            .build()
        WorkManagerTestInitHelper.initializeTestWorkManager(context, configuration)
        receiver = MoviePilotPluginWidgetReceiver()
        context.registerReceiver(receiver, IntentFilter(AppWidgetManager.ACTION_APPWIDGET_UPDATE))
    }

    /** 结束测试暂挂任务并关闭内存数据库，避免向后续用例泄漏广播或工作。 */
    @After
    fun tearDown() {
        context.unregisterReceiver(receiver)
        factory.completeHeldWork()
        WorkManager.getInstance(context).cancelAllWork().result.get(5, TimeUnit.SECONDS)
        WorkManagerTestInitHelper.closeWorkDatabase()
    }

    /** 真正重新打开 Android XML 偏好，模拟异步清理未落盘后的旧镜像，不复用内存缓存。 */
    @Test fun reopenedRealPreferencesCannotBypassDurableLogoutGate() {
        val pluginPrefs = context.getSharedPreferences(PluginDesktopWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        PluginDesktopWidgetStore.saveConfig(context, PluginDesktopWidgetConfig(141, "plugin_dashboard",
            pluginId = "SyntheticPlugin", dashboardName = "private", lines = listOf("synthetic private")))
        assertTrue(pluginPrefs.edit().commit())
        val originalXml = preferenceFile(PluginDesktopWidgetStore.PREF_NAME).readBytes()
        val oldSession = context.getSharedPreferences(NativeWidgetSessionStore.SESSION_PREF_NAME, Context.MODE_PRIVATE)
        assertTrue(oldSession.edit().commit())
        val sessionXml = preferenceFile(NativeWidgetSessionStore.SESSION_PREF_NAME).readBytes()

        assertTrue(NativeWidgetSessionStore.clearPrivateData(context))
        assertTrue(pluginPrefs.edit().commit())
        assertTrue(oldSession.edit().commit())
        preferenceFile(PluginDesktopWidgetStore.PREF_NAME).writeBytes(originalXml)
        preferenceFile(NativeWidgetSessionStore.SESSION_PREF_NAME).writeBytes(sessionXml)
        val reopened = reopenedContext()
        val diskPrefs = reopened.getSharedPreferences(PluginDesktopWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        assertTrue(diskPrefs !== pluginPrefs)
        assertNotNull(diskPrefs.getString("w_141_lines", null))
        assertEquals(NativeWidgetSessionStore.Freshness.LOGGED_OUT, NativeWidgetSessionStore.freshness(reopened, diskPrefs, prefix = "w_141_"))
        val card = requireNotNull(PluginDesktopWidgetStore.loadConfig(reopened, 141))
        assertEquals("plugin_dashboard", card.kind)
        assertEquals("SyntheticPlugin", card.pluginId)
        assertTrue(card.lines.isEmpty())
        assertEquals("", card.dashboardName)
    }

    /** 已知 JWT exp 是冷读上界，即使进程没有创建 Repository 也拒绝过期认证快照。 */
    @Test fun credentialExpiryBoundsEnvelopeAndColdWidgetReads() {
        val expirySeconds = System.currentTimeMillis() / 1000 + 3600
        val payload = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString("{\"sub\":\"7\",\"exp\":$expirySeconds}".toByteArray())
        val auth = syntheticAuth("header.$payload.signature", 0, "Member")
        assertTrue(NativeWidgetSessionStore.activateSession(context, auth))
        val prefs = context.getSharedPreferences(NowPlayingWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        NativeWidgetSessionStore.stampCurrentScope(prefs.edit(), context).putBoolean("active", true).putString("title", "synthetic private").commit()
        assertEquals(expirySeconds * 1000, prefs.getLong(NativeWidgetSessionStore.EXPIRES_AT_KEY, 0))
        val gate = File(context.filesDir, "widget-session-read-gate-v1")
        val lines = gate.readLines().toMutableList()
        lines[6] = (System.currentTimeMillis() - 1).toString()
        gate.writeText(lines.joinToString("\n") + "\n")
        val reopened = reopenedContext()
        assertFalse(NativeWidgetSessionStore.hasActiveScope(reopened))
        assertEquals("", NowPlayingWidgetStore.load(reopened).title)
        assertFalse(NowPlayingWidgetStore.load(reopened).active)
    }

    /** 名称 fallback 保留大小写与类型，JWT sub 及同令牌补读不会切换已有快照代次。 */
    @Test fun identityRemainsStableAcrossRestoreAndHydrationWithoutCaseCollision() {
        assertTrue(NativeWidgetSessionStore.sessionIdentity(syntheticAuth("opaque", 0, "Member")) !=
            NativeWidgetSessionStore.sessionIdentity(syntheticAuth("opaque", 0, "member")))
        assertTrue(NativeWidgetSessionStore.sessionIdentity(syntheticAuth("opaque", 0, "7")) !=
            NativeWidgetSessionStore.sessionIdentity(syntheticAuth("opaque", 7, "7")))
        val payload = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString("{\"sub\":\"7\"}".toByteArray())
        val restored = syntheticAuth("header.$payload.signature", 0, "Member")
        val hydrated = restored.copy(identity = restored.identity.copy(id = 7, name = "Renamed"))
        assertEquals(NativeWidgetSessionStore.sessionIdentity(restored), NativeWidgetSessionStore.sessionIdentity(hydrated))
        for (auth in listOf(restored, syntheticAuth("opaque", 0, "Member"))) {
            assertTrue(NativeWidgetSessionStore.activateSession(context, auth))
            val generation = NativeWidgetSessionStore.currentGeneration(context)
            val prefs = context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE)
            NativeWidgetSessionStore.stampCurrentScope(prefs.edit(), context).putString("private", "retained").commit()
            assertTrue(NativeWidgetSessionStore.activateSession(context, auth.copy(identity = auth.identity.copy(id = 7, name = "Renamed"))))
            assertEquals(generation, NativeWidgetSessionStore.currentGeneration(context))
            assertEquals("retained", prefs.getString("private", null))
            assertEquals(NativeWidgetSessionStore.Freshness.FRESH, NativeWidgetSessionStore.freshness(context, prefs))
            assertEquals(generation, NativeWidgetSessionStore.generationForAuthentication(context, auth.serverUrl, auth.token))
            assertNull(NativeWidgetSessionStore.generationForAuthentication(context, auth.serverUrl, "old-token"))
        }
    }

    /** 乐观操作只改变当前账号未过期状态，不续期、不消除 stale，也不重绑错账号缓存。 */
    @Test fun optimisticPlaybackCannotRenewOrRebindCachedSnapshot() {
        val prefs = context.getSharedPreferences(NowPlayingWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        NativeWidgetSessionStore.stampCurrentScope(prefs.edit(), context, stale = true).putBoolean("active", true).putBoolean("is_playing", false).commit()
        val expires = prefs.getLong(NativeWidgetSessionStore.EXPIRES_AT_KEY, 0)
        val generated = prefs.getLong(NativeWidgetSessionStore.GENERATED_AT_KEY, 0)
        val originalGeneration = prefs.getString(NativeWidgetSessionStore.GENERATION_KEY, null)
        assertTrue(NowPlayingWidgetStore.applyOptimisticBroadcastAction(context, "com.moviepilot.plugin.MEDIA_TOGGLE").isPlaying)
        assertEquals(expires, prefs.getLong(NativeWidgetSessionStore.EXPIRES_AT_KEY, 0))
        assertEquals(generated, prefs.getLong(NativeWidgetSessionStore.GENERATED_AT_KEY, 0))
        assertTrue(prefs.getBoolean(NativeWidgetSessionStore.STALE_KEY, false))
        NativeWidgetSessionStore.setActiveScope(context, "other-owner", "other-scope")
        assertFalse(NowPlayingWidgetStore.applyOptimisticBroadcastAction(context, "com.moviepilot.plugin.MEDIA_TOGGLE").active)
        assertEquals(originalGeneration, prefs.getString(NativeWidgetSessionStore.GENERATION_KEY, null))
        assertTrue(prefs.getBoolean("is_playing", false))
    }

    /** 运行态缓存投影沿用原期限；重复失败刷新不能为同一份 payload 延长寿命。 */
    @Test fun runtimeProjectionPreservesHardExpiryAndStaleState() {
        val prefs = context.getSharedPreferences(PluginDesktopWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        val raw = """{"kind":"metrics","title":"synthetic","metrics":[]}"""
        val prefix = "rt_SyntheticPlugin_card_"
        val originalTime = System.currentTimeMillis() - 60_000
        NativeWidgetSessionStore.stampCurrentScope(prefs.edit(), context, nowMs = originalTime, prefix = prefix)
            .putString("rt_SyntheticPlugin_card", raw).commit()
        val config = PluginDesktopWidgetConfig(142, "plugin_widget", pluginId = "SyntheticPlugin", widgetKey = "card", payloadJson = raw)
        val generation = requireNotNull(NativeWidgetSessionStore.currentGeneration(context))
        repeat(2) {
            assertTrue(PluginDesktopWidgetStore.saveRuntimeSnapshotIfCurrent(context, 142, "SyntheticPlugin", "card", raw, generation, config, stale = true))
            assertEquals(originalTime, prefs.getLong("w_142_${NativeWidgetSessionStore.GENERATED_AT_KEY}", 0))
            assertEquals(originalTime + NativeWidgetSessionStore.SNAPSHOT_TTL_MS, prefs.getLong("w_142_${NativeWidgetSessionStore.EXPIRES_AT_KEY}", 0))
            assertEquals("stale", requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 142)).freshness)
        }
        prefs.edit().putLong("${prefix}${NativeWidgetSessionStore.EXPIRES_AT_KEY}", System.currentTimeMillis() - 1).commit()
        assertFalse(PluginDesktopWidgetStore.saveRuntimeSnapshotIfCurrent(context, 142, "SyntheticPlugin", "card", raw, generation, config))
    }

    /** 构造无真实账号或秘密的认证合同输入，不触发网络或 Rust 认证替代。 */
    private fun syntheticAuth(token: String, id: Int, name: String) = SessionState.Authenticated(
        "https://synthetic.invalid/MoviePilot", token, UserIdentity(id = id, name = name), PermissionsFfi(true, true, true, true, true, true, true, emptyMap()))

    /** 定位真实 Android 偏好 XML，供独立 SharedPreferencesImpl 重开验证。 */
    private fun preferenceFile(name: String) = File(context.applicationInfo.dataDir, "shared_prefs/$name.xml")

    /** 使用新 Context 与真实 SharedPreferencesImpl，排除同一内存实例掩盖重启问题。 */
    private fun reopenedContext(): Context = object : ContextWrapper(context) {
        private val preferences = mutableMapOf<String, SharedPreferences>()
        /** 新上下文拥有独立读闸实例。 */
        override fun getApplicationContext(): Context = this
        /** 通过生产框架构造器重新加载磁盘文件，不访问旧 Context 的偏好缓存。 */
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences = preferences.getOrPut(name) {
            Class.forName("android.app.SharedPreferencesImpl").getDeclaredConstructor(File::class.java, Int::class.javaPrimitiveType)
                .apply { isAccessible = true }.newInstance(preferenceFile(name), mode) as SharedPreferences
        }
    }

    /** 实例概览主机名属于私有快照，注销和换账号时遮罩，插件真实身份名及布局保留。 */
    @Test fun overviewHostnameIsPrivateWhilePluginIdentityLayoutSurvivesLogoutAndAccountSwitch() {
        val prefs = context.getSharedPreferences(PluginDesktopWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        PluginDesktopWidgetStore.saveConfig(context, PluginDesktopWidgetConfig(161, "overview", pluginName = "private.synthetic.host", lines = listOf("private metrics")))
        PluginDesktopWidgetStore.saveConfig(context, PluginDesktopWidgetConfig(162, "plugin_widget", pluginId = "SyntheticPlugin", pluginName = "Synthetic plugin", widgetKey = "card"))
        assertEquals("private.synthetic.host", requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 161)).pluginName)

        NativeWidgetSessionStore.setActiveScope(context, "other-owner", "other-scope")
        assertEquals("MoviePilot", requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 161)).pluginName)
        assertEquals("Synthetic plugin", requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 162)).pluginName)
        assertTrue(NativeWidgetSessionStore.clearPrivateData(context))

        assertNull(prefs.getString("w_161_plugin_name", null))
        assertEquals("MoviePilot", requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 161)).pluginName)
        val plugin = requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 162))
        assertEquals("SyntheticPlugin", plugin.pluginId)
        assertEquals("Synthetic plugin", plugin.pluginName)
        assertEquals("card", plugin.widgetKey)
        assertEquals("plugin_widget", plugin.kind)
        assertEquals(listOf(161, 162), PluginDesktopWidgetStore.listConfiguredIds(context).sorted())
    }

    /** 父类必须是 PendingResult 的唯一持有者，各桌面实例独立进入后台同步。 */
    @Test
    fun updateBroadcastKeepsGlancePendingResultAndSchedulesEachWidget() {
        receiveUpdate(intArrayOf(71, 72))

        assertEquals(listOf(71, 72), factory.widgetIds.toList())
    }

    /** 注销的正式显式广播携带三类已放置 ID，并真正进入各接收器的 onUpdate。 */
    @Test
    @Config(shadows = [LogoutWidgetProviderShadow::class])
    fun logoutBroadcastReachesEveryPlacedWidgetUpdate() {
        val providers = listOf(
            MoviePilotWidgetReceiver::class.java to intArrayOf(151, 152),
            MoviePilotNowPlayingWidgetReceiver::class.java to intArrayOf(153),
            MoviePilotPluginWidgetReceiver::class.java to intArrayOf(154, 155),
        )
        val manager = AppWidgetManager.getInstance(context)
        providers.forEach { (receiverType, ids) ->
            val info = AppWidgetProviderInfo().apply { provider = ComponentName(context, receiverType) }
            shadowOf(manager).addInstalledProvider(info)
            ids.forEach { shadowOf(manager).addBoundWidget(it, info) }
        }
        val foreign = AppWidgetProviderInfo().apply { provider = ComponentName("synthetic.foreign", "synthetic.foreign.Widget") }
        shadowOf(manager).addInstalledProvider(foreign)
        shadowOf(manager).addBoundWidget(156, foreign)
        val before = shadowOf(context).broadcastIntents.size
        LogoutWidgetProviderShadow.updates.clear()

        assertTrue(NativeWidgetSessionStore.clearPrivateData(context))
        shadowOf(Looper.getMainLooper()).idle()

        val broadcasts = shadowOf(context).broadcastIntents.drop(before)
            .filter { it.action == AppWidgetManager.ACTION_APPWIDGET_UPDATE }
        assertEquals(3, broadcasts.size)
        providers.forEach { (receiverType, ids) ->
            val component = ComponentName(context, receiverType)
            val broadcast = broadcasts.single { it.component == component }
            assertArrayEquals(ids, broadcast.getIntArrayExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS)?.sortedArray())
            val actualReceiver = receiverType.getDeclaredConstructor().newInstance()
            // Robolectric 的 manifest=NONE 不会实例化显式目标；重放同一正式广播到真实接收器分派方法。
            actualReceiver.onReceive(context, broadcast)
            assertEquals(ids.toList(), LogoutWidgetProviderShadow.updates[receiverType.name])
        }
    }

    /** 已安装但尚未放置时不发送空 ID 广播，也不误触发任何无目标组件更新。 */
    @Test
    @Config(shadows = [LogoutWidgetProviderShadow::class])
    fun logoutWithNoPlacedWidgetsSendsNoEmptyUpdate() {
        val manager = AppWidgetManager.getInstance(context)
        listOf(MoviePilotWidgetReceiver::class.java, MoviePilotNowPlayingWidgetReceiver::class.java, MoviePilotPluginWidgetReceiver::class.java)
            .forEach { receiverType ->
                shadowOf(manager).addInstalledProvider(AppWidgetProviderInfo().apply { provider = ComponentName(context, receiverType) })
            }
        val before = shadowOf(context).broadcastIntents.size
        LogoutWidgetProviderShadow.updates.clear()

        assertTrue(NativeWidgetSessionStore.clearPrivateData(context))
        shadowOf(Looper.getMainLooper()).idle()

        assertTrue(shadowOf(context).broadcastIntents.drop(before).none { it.action == AppWidgetManager.ACTION_APPWIDGET_UPDATE })
        assertTrue(LogoutWidgetProviderShadow.updates.isEmpty())
    }

    /** 连续广播分别结束一次，不能复用已完成的广播结果。 */
    @Test
    fun repeatedUpdateBroadcastsFinishIndependently() {
        val first = receiveUpdate(intArrayOf(81))
        val second = receiveUpdate(intArrayOf(82))

        assertTrue(first !== second)
        assertEquals(listOf(81, 82), factory.widgetIds.toList())
    }

    /** 无实例的系统广播仍交给 Glance 正常结束，但不创建业务同步任务。 */
    @Test
    fun emptyUpdateBroadcastDoesNotSchedulePluginSync() {
        receiveUpdate(intArrayOf())

        assertTrue(factory.widgetIds.isEmpty())
    }

    /** 同一实例尚在同步时合并重复请求，其他实例仍可独立执行。 */
    @Test
    fun duplicateUpdatesKeepOnlyOneRunningSyncPerWidget() {
        factory.holdPluginSync = true
        receiveUpdate(intArrayOf(83, 83))
        receiveUpdate(intArrayOf(83, 84))

        assertEquals(listOf(83, 84), factory.widgetIds.toList())
    }

    /** 暂时无法访问后端时保留仪表盘指标，完成同步后仍通知 Glance 重读快照。 */
    @Test
    fun workerSynchronizesSnapshotAndAdvancesGlanceState() = runBlocking {
        bindWidget(91)
        val original = PluginDesktopWidgetConfig(
            91,
            "plugin_dashboard",
            pluginId = "SyntheticPlugin",
            pluginName = "Synthetic dashboard",
            lines = listOf("已下载：42", "剩余：8"),
            updatedAt = "old",
        )
        PluginDesktopWidgetStore.saveConfig(context, original)

        assertEquals(ListenableWorker.Result.success(), worker(91).doWork())

        val config = requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 91))
        assertEquals(original.lines, config.lines)
        assertEquals(original.pluginName, config.pluginName)
        assertTrue(config.updatedAt.isNotBlank() && (config.updatedAt != original.updatedAt || config.freshness == "stale"))
        assertEquals(1L, revision(91))
        assertTrue(factory.workerNames.any { it.endsWith(".SessionWorker") })
    }

    /** 配置保存和手动刷新复用同一重绘入口，连续刷新也必须产生新的可观察状态。 */
    @Test
    fun consecutiveRedrawsAdvanceTheActiveGlanceSession() = runBlocking {
        bindWidget(92)
        val glanceId = GlanceAppWidgetManager(context).getGlanceIdBy(92)

        updatePluginWidget(context, glanceId)
        updatePluginWidget(context, glanceId)

        assertEquals(2L, revision(92))
    }

    /** 手动刷新直接走 Glance ActionCallback，不依赖或再次结束系统广播。 */
    @Test
    fun manualRefreshSynchronizesTheConfiguredWidget() = runBlocking {
        bindWidget(95)
        val original = PluginDesktopWidgetConfig(
            95,
            "plugin_dashboard",
            pluginId = "SyntheticPlugin",
            lines = listOf("指标：42"),
            updatedAt = "old",
        )
        PluginDesktopWidgetStore.saveConfig(context, original)

        RefreshPluginWidgetAction().onAction(
            context,
            GlanceAppWidgetManager(context).getGlanceIdBy(95),
            actionParametersOf(),
        )

        val config = requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 95))
        assertEquals(original.lines, config.lines)
        assertTrue(config.updatedAt != original.updatedAt || config.freshness == "stale")
        assertEquals(1L, revision(95))
        assertTrue(factory.widgetIds.isEmpty())
    }

    /** 未完成配置的小组件由 Glance 展示配置入口，后台同步不能创建虚假快照。 */
    @Test
    fun unconfiguredWidgetIsSkipped() = runBlocking {
        bindWidget(93)

        assertEquals(ListenableWorker.Result.success(), worker(93).doWork())
        assertEquals(null, PluginDesktopWidgetStore.loadConfig(context, 93))
        assertTrue(factory.workerNames.isEmpty())
    }

    /** 小组件排队后被移除时安全结束，不再同步或重建已失效实例的数据。 */
    @Test
    fun removedWidgetDoesNotRefreshItsSnapshot() = runBlocking {
        val original = PluginDesktopWidgetConfig(94, "overview", lines = listOf("cached"))
        PluginDesktopWidgetStore.saveConfig(context, original)

        assertEquals(ListenableWorker.Result.success(), worker(94).doWork())
        val retained = requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 94))
        assertEquals(original.lines, retained.lines)
        assertEquals(original.kind, retained.kind)
        assertTrue(factory.workerNames.isEmpty())
    }

    /** 缺失或无效的 ID 不能被误当作真实桌面实例执行。 */
    @Test
    fun invalidWidgetIdsAreRejected() = runBlocking {
        for (id in listOf(0, -1)) {
            assertEquals(ListenableWorker.Result.failure(), worker(id).doWork())
        }
        PluginWidgetUpdateWorker.enqueue(context, intArrayOf(0, -1))
        assertTrue(factory.widgetIds.isEmpty())
    }

    /** 区分登出、账号无快照、过期和刷新失败状态，并拒绝上一会话的迟到写入。 */
    @Test
    fun sessionEnvelopeSeparatesOwnerExpiryAndLateRefresh() {
        val prefs = context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE)
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")
        val generationA = requireNotNull(NativeWidgetSessionStore.currentGeneration(context))
        val editor = prefs.edit()
        NativeWidgetSessionStore.stampCurrentScope(editor, context)
        editor.putString("private", "account-a").commit()

        assertEquals(NativeWidgetSessionStore.Freshness.FRESH, NativeWidgetSessionStore.freshness(context, prefs))
        NativeWidgetSessionStore.markRefreshFailed(prefs)
        assertEquals(NativeWidgetSessionStore.Freshness.STALE, NativeWidgetSessionStore.freshness(context, prefs))
        prefs.edit().putLong(NativeWidgetSessionStore.EXPIRES_AT_KEY, System.currentTimeMillis() - 1).commit()
        assertEquals(NativeWidgetSessionStore.Freshness.EXPIRED, NativeWidgetSessionStore.freshness(context, prefs))
        prefs.edit().remove(NativeWidgetSessionStore.STALE_KEY).commit()

        NativeWidgetSessionStore.setActiveScope(context, "owner-b", "scope-b")
        assertEquals(NativeWidgetSessionStore.Freshness.UNAVAILABLE, NativeWidgetSessionStore.freshness(context, prefs))
        assertFalse(NativeWidgetSessionStore.commitIfCurrent(context, generationA) {
            prefs.edit().putString("private", "late-account-a").commit()
        })
        assertFalse(
            NativeWidgetSessionStore.markRefreshFailedIfCurrent(
                context,
                generationA,
                prefs,
            ),
        )
        assertFalse(prefs.getBoolean(NativeWidgetSessionStore.STALE_KEY, false))
        assertEquals("account-a", prefs.getString("private", null))

        NativeWidgetSessionStore.clearPrivateData(context)
        assertEquals(NativeWidgetSessionStore.Freshness.LOGGED_OUT, NativeWidgetSessionStore.freshness(context, prefs))
        NativeWidgetSessionStore.markRefreshFailed(prefs)
        NativeWidgetSessionStore.setActiveScope(context, "owner-b", "scope-b")
        assertEquals(NativeWidgetSessionStore.Freshness.STALE, NativeWidgetSessionStore.freshness(context, prefs))
    }

    /** 注销会清主体、播放及插件私有内容，同时保留用户选定的插件卡片布局。 */
    @Test
    fun logoutClearsPrivateSnapshotsButRetainsPluginWidgetLayout() {
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")
        val pluginPrefs = context.getSharedPreferences(PluginDesktopWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        val pluginEditor = pluginPrefs.edit()
        NativeWidgetSessionStore.stampCurrentScope(pluginEditor, context, prefix = "w_117_")
        pluginEditor
            .putStringSet("configured_ids", setOf("117"))
            .putString("w_117_kind", "plugin_dashboard")
            .putString("w_117_plugin_id", "SyntheticPlugin")
            .putString("w_117_dash_name", "Private dashboard A")
            .putString("w_117_surface", "config")
            .putString("w_117_lines", "[\"私有统计\"]")
            .putString("w_117_payload_json", "{\"private\":true}")
            .putString("rt_SyntheticPlugin_card", "{\"private\":true}")
            .commit()
        context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE)
            .edit().putString("downloads", "private snapshot").commit()
        context.getSharedPreferences(NowPlayingWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
            .edit().putString("title", "private song").commit()

        NativeWidgetSessionStore.clearPrivateData(context)

        assertEquals("plugin_dashboard", pluginPrefs.getString("w_117_kind", null))
        assertEquals("SyntheticPlugin", pluginPrefs.getString("w_117_plugin_id", null))
        assertEquals("config", pluginPrefs.getString("w_117_surface", null))
        assertNull(pluginPrefs.getString("w_117_lines", null))
        assertNull(pluginPrefs.getString("w_117_dash_name", null))
        assertNull(pluginPrefs.getString("w_117_payload_json", null))
        assertNull(pluginPrefs.getString("rt_SyntheticPlugin_card", null))
        assertTrue(context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE).all.isEmpty())
        assertTrue(context.getSharedPreferences(NowPlayingWidgetStore.PREF_NAME, Context.MODE_PRIVATE).all.isEmpty())
        assertEquals(listOf(117), PluginDesktopWidgetStore.listConfiguredIds(context))
    }

    /** 主体、插件和播放卡片都在过期或错作用域时隐藏私有字段并保留插件布局配置。 */
    @Test
    fun cardReadersHideExpiredOrUnscopedPrivateValues() {
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")
        val main = context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE)
        val mainEditor = main.edit()
        NativeWidgetSessionStore.stampCurrentScope(mainEditor, context)
        NativeWidgetSessionStore.stampCurrentScope(mainEditor, context, prefix = "downloads_")
        mainEditor.putString("server", "HomeNAS")
            .putString("downloads", """{"title":"下载状态","metrics":[{"id":"count","title":"任务","value":"5"}],"items":[{"title":"private title"}]}""")
            .putLong("downloads_${NativeWidgetSessionStore.EXPIRES_AT_KEY}", System.currentTimeMillis() - 1).commit()
        val mainCard = AppDesktopWidgetStore.loadSectionSnapshot(context, "downloads", true)
        assertEquals("expired", mainCard.freshness)
        assertEquals("MoviePilot", mainCard.server)
        assertTrue(mainCard.metrics.isEmpty())
        assertTrue(mainCard.items.isEmpty())

        NativeWidgetSessionStore.setActiveScope(context, "owner-b", "scope-b")
        val wrongScopeCard = AppDesktopWidgetStore.loadSectionSnapshot(context, "downloads", true)
        assertFalse(wrongScopeCard.hasScopedSnapshot)
        assertEquals("MoviePilot", wrongScopeCard.server)
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")

        val plugin = context.getSharedPreferences(PluginDesktopWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        val pluginEditor = plugin.edit()
        NativeWidgetSessionStore.stampCurrentScope(pluginEditor, context, prefix = "w_118_")
        pluginEditor.putString("w_118_kind", "plugin_dashboard")
            .putString("w_118_plugin_id", "SyntheticPlugin")
            .putString("w_118_dash_name", "Private dashboard A")
            .putString("w_118_lines", "[\"private line\"]")
            .putString("w_118_payload_json", "{\"private\":true}")
            .putLong("w_118_${NativeWidgetSessionStore.EXPIRES_AT_KEY}", System.currentTimeMillis() - 1).commit()
        val pluginCard = requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 118))
        assertEquals("plugin_dashboard", pluginCard.kind)
        assertEquals(emptyList<String>(), pluginCard.lines)
        assertEquals("", pluginCard.dashboardName)
        assertEquals("", pluginCard.payloadJson)
        assertEquals("expired", pluginCard.freshness)

        val stalePluginEditor = plugin.edit()
        NativeWidgetSessionStore.stampCurrentScope(
            stalePluginEditor,
            context,
            nowMs = System.currentTimeMillis() - NativeWidgetSessionStore.STALE_AFTER_MS - 1L,
            prefix = "w_120_",
        )
        stalePluginEditor.putString("w_120_kind", "plugin_dashboard")
            .putString("w_120_plugin_id", "SyntheticPlugin")
            .putString("w_120_dash_name", "Private stale dashboard")
            .putString("w_120_lines", "[\"stale line\"]")
            .commit()
        val stalePluginCard = requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 120))
        assertEquals("stale", stalePluginCard.freshness)
        assertEquals("", stalePluginCard.dashboardName)
        assertEquals(listOf("stale line"), stalePluginCard.lines)

        val nowPlaying = context.getSharedPreferences(NowPlayingWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        val nowPlayingEditor = nowPlaying.edit()
        NativeWidgetSessionStore.stampCurrentScope(nowPlayingEditor, context)
        nowPlayingEditor.putBoolean("active", true).putString("title", "private song")
            .putLong(NativeWidgetSessionStore.EXPIRES_AT_KEY, System.currentTimeMillis() - 1).commit()
        val playbackCard = NowPlayingWidgetStore.load(context)
        assertFalse(playbackCard.active)
        assertEquals("expired", playbackCard.freshness)
        assertEquals("", playbackCard.title)
    }

    /** 全局快照仍属当前会话但下载分区归属另一会话时，主卡片不得投影服务端名称。 */
    @Test
    fun mainWidgetHidesServerNameWhenSectionScopeIsWrong() {
        val prefs = context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE)
        prefs.edit().clear().commit()
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")
        var editor = prefs.edit()
        NativeWidgetSessionStore.stampCurrentScope(editor, context)
        editor.putString("server", "HomeNAS")
            .putString("overview", "{\"content\":\"overview\",\"metrics\":[]}")
            .commit()

        NativeWidgetSessionStore.setActiveScope(context, "owner-b", "scope-b")
        editor = prefs.edit()
        NativeWidgetSessionStore.stampCurrentScope(editor, context, prefix = "downloads_")
        editor.putString("downloads", "{\"content\":\"downloads\",\"metrics\":[{\"id\":\"count\",\"title\":\"任务\",\"value\":\"2\"}]}")
            .commit()
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")

        val card = AppDesktopWidgetStore.loadSectionSnapshot(context, "downloads", showMediaNames = true)
        assertFalse(card.hasScopedSnapshot)
        assertEquals("MoviePilot", card.server)
        assertTrue(card.metrics.isEmpty())
    }

    /** 下载分区仍属当前会话但全局快照归属另一会话时，主卡片不得投影旧会话服务端名称。 */
    @Test
    fun mainWidgetHidesServerNameWhenGlobalScopeIsWrong() {
        val prefs = context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE)
        prefs.edit().clear().commit()
        NativeWidgetSessionStore.setActiveScope(context, "owner-b", "scope-b")
        var editor = prefs.edit()
        NativeWidgetSessionStore.stampCurrentScope(editor, context)
        editor.putString("server", "OldNAS")
            .putString("overview", "{\"content\":\"overview\",\"metrics\":[]}")
            .commit()

        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")
        editor = prefs.edit()
        NativeWidgetSessionStore.stampCurrentScope(editor, context, prefix = "downloads_")
        editor.putString("downloads", "{\"content\":\"downloads\",\"metrics\":[{\"id\":\"count\",\"title\":\"任务\",\"value\":\"2\"}]}")
            .commit()

        val card = AppDesktopWidgetStore.loadSectionSnapshot(context, "downloads", showMediaNames = true)
        assertTrue(card.hasScopedSnapshot)
        assertEquals("MoviePilot", card.server)
        assertEquals("2", card.metrics.single().value)
    }

    /** 运行态 A 快照被读取后若注销或切账号，接收器不能将旧载荷盖上新会话作用域。 */
    @Test
    fun lateRuntimeReceiverCannotSavePreviousSessionPayload() {
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")
        val pluginId = "SyntheticPlugin"
        val widgetKey = "card_main"
        val runtimeJson = """{"kind":"metrics","title":"Private dashboard A","metrics":[]}"""
        val runtimePrefs = context.getSharedPreferences(PluginDesktopWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        NativeWidgetSessionStore.stampCurrentScope(
            runtimePrefs.edit(),
            context,
            prefix = "rt_${pluginId}_${widgetKey}_",
        ).putString("rt_${pluginId}_$widgetKey", runtimeJson).commit()
        val config = PluginDesktopWidgetConfig(
            appWidgetId = 119,
            kind = "plugin_dashboard",
            pluginId = pluginId,
            widgetKey = widgetKey,
            dashboardName = "Private dashboard A",
            payloadJson = runtimeJson,
        )
        PluginDesktopWidgetStore.saveConfig(context, config)
        val generationA = requireNotNull(NativeWidgetSessionStore.currentGeneration(context))

        NativeWidgetSessionStore.clearPrivateData(context)
        NativeWidgetSessionStore.setActiveScope(context, "owner-b", "scope-b")

        assertFalse(
            PluginDesktopWidgetStore.saveRuntimeSnapshotIfCurrent(
                context = context,
                appWidgetId = 119,
                pluginId = pluginId,
                widgetKey = widgetKey,
                expectedRuntimeJson = runtimeJson,
                expectedGeneration = generationA,
                config = config,
            ),
        )
        assertNull(runtimePrefs.getString("rt_${pluginId}_$widgetKey", null))
        assertNull(runtimePrefs.getString("w_119_payload_json", null))
        assertEquals("", requireNotNull(PluginDesktopWidgetStore.loadConfig(context, 119)).dashboardName)
    }

    /** 主卡片按分区读取新鲜度；概览刷新不能续期旧的下载分区。 */
    @Test
    fun mainWidgetKeepsFreshnessIndependentPerSection() {
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")
        val prefs = context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        var editor = prefs.edit()
        NativeWidgetSessionStore.stampCurrentScope(editor, context, nowMs = now, prefix = "overview_")
        editor = NativeWidgetSessionStore.stampCurrentScope(
            editor,
            context,
            nowMs = now - 60 * 60 * 1000L,
            prefix = "downloads_",
        )
        editor.putString("overview", "{\"title\":\"系统概览\",\"metrics\":[]}")
            .putString("downloads", "{\"title\":\"下载状态\",\"items\":[]}")
            .commit()

        val overview = AppDesktopWidgetStore.loadSectionSnapshot(context, "overview", showMediaNames = true)
        val downloads = AppDesktopWidgetStore.loadSectionSnapshot(context, "downloads", showMediaNames = true)

        assertEquals("fresh", overview.freshness)
        assertEquals("stale", downloads.freshness)
    }

    /** 验证声明式自定义布局树 `PluginWidgetNode` 兼容字符串型 `metric.value`、浮点型 `progress.value` 及 5 层深度裁剪。 */
    @Test
    fun customLayoutDslParsesNodesAndEnforcesDepthAndNodeBounds() {
        val rawSnapshot = """
            {
              "kind": "custom",
              "title": "站点保种工作台",
              "subtitle": "实时速率监控",
              "accentHex": "#10B981",
              "updatedAt": 1730000120.0,
              "layout": {
                "type": "column",
                "gap": 8,
                "padding": 10,
                "children": [
                  {
                    "type": "row",
                    "align": "spaceBetween",
                    "children": [
                      { "type": "metric", "label": "今日上传", "value": "64.2 GB", "subValue": "+12%", "tone": "success" },
                      { "type": "badge", "text": "正常", "tone": "accent" }
                    ]
                  },
                  { "type": "progress", "label": "考核目标", "value": 0.78, "valueText": "78%", "tone": "accent" },
                  {
                    "type": "button",
                    "label": "立即签到",
                    "filled": true,
                    "action": { "type": "pluginAction", "actionId": "sign_now" }
                  }
                ]
              }
            }
        """.trimIndent()

        val parsed = requireNotNull(PluginWidgetPayloadParser.parseSnapshot(rawSnapshot))
        assertEquals("custom", parsed.kind)
        assertEquals("站点保种工作台", parsed.title)
        assertEquals("#10B981", parsed.accentHex)
        val root = requireNotNull(parsed.resolveLayout("medium"))
        assertEquals("column", root.type)
        assertEquals(3, root.children.size)
        val metricNode = root.children[0].children[0]
        assertEquals("metric", metricNode.type)
        assertEquals("64.2 GB", metricNode.valueText)
        val progressNode = root.children[1]
        assertEquals("progress", progressNode.type)
        assertEquals(0.78f, requireNotNull(progressNode.progressValue), 0.001f)
        assertEquals("78%", progressNode.valueText)
        val btnNode = root.children[2]
        assertEquals("pluginAction", btnNode.action?.type)
        assertEquals("sign_now", btnNode.action?.actionId)

        // 构造 7 层嵌套节点树，验证超过第 5 层（depth > 5）的后代被严格截断
        val overDeepJson = """
            {"type":"column","children":[{"type":"column","children":[{"type":"column","children":[
            {"type":"column","children":[{"type":"column","children":[{"type":"column","children":[
            {"type":"text","text":"too-deep"}]}]}]}]}]}]}
        """.trimIndent()
        val bounded = requireNotNull(PluginWidgetPayloadParser.parseNodeTreeFromJson(overDeepJson))
        var cursor = bounded
        var depthReached = 0
        while (cursor.children.isNotEmpty()) {
            cursor = cursor.children.first()
            depthReached++
        }
        assertEquals(5, depthReached)
    }

    /** 验证运行态推送快照（`"rt_${pluginId}_${key}"`）优先融合进小组件缓存与摘要。 */
    @Test
    fun syncWidgetDataFusesFreshRuntimeSnapshot() = runBlocking {
        bindWidget(96)
        val runtimePrefs = context.getSharedPreferences(PluginDesktopWidgetStore.PREF_NAME, Context.MODE_PRIVATE)
        val runtimeEditor = runtimePrefs.edit()
        NativeWidgetSessionStore.stampCurrentScope(runtimeEditor, context, prefix = "rt_MusicBox_card_main_")
        runtimeEditor
            .putString(
                "rt_MusicBox_card_main",
                """{"kind":"metrics","title":"云音实时榜","updatedAt":1890000000,"metrics":[{"id":"m1","label":"在听曲目","value":"18 首","tone":"accent"}]}""",
            )
            .commit()

        PluginDesktopWidgetStore.saveConfig(
            context,
            PluginDesktopWidgetConfig(
                appWidgetId = 96,
                kind = "plugin_dashboard",
                pluginId = "MusicBox",
                pluginName = "MusicBox",
                widgetKey = "card_main",
            ),
        )

        val synced = requireNotNull(PluginDesktopWidgetStore.syncWidgetData(context, 96))
        assertEquals("云音实时榜", synced.dashboardName)
        assertEquals(listOf("在听曲目：18 首"), synced.lines)
        assertTrue(synced.payloadJson.contains("云音实时榜"))
    }

    /** 验证主体小组件的隐私投影与正在播放小组件的乐观状态翻转。 */
    @Test
    fun mainWidgetPrivacyMaskAndNowPlayingOptimisticToggleWork() {
        NativeWidgetSessionStore.setActiveScope(context, "owner-a", "scope-a")
        val mainEditor = context.getSharedPreferences(AppDesktopWidgetStore.SNAPSHOT_PREF_NAME, Context.MODE_PRIVATE).edit()
        NativeWidgetSessionStore.stampCurrentScope(mainEditor, context)
        NativeWidgetSessionStore.stampCurrentScope(mainEditor, context, prefix = "downloads_")
        mainEditor
            .putString("server", "HomeNAS")
            .putString(
                "downloads",
                """{"content":"downloads","title":"下载状态","updatedAt":"12:30","metrics":[{"id":"downloadSpeed","title":"下载速度","value":"12.4 MB/s"}],"items":[{"id":"d1","title":"星际穿越 2160p","subtitle":"剩余 5 分钟","progress":0.6}]}""",
            )
            .commit()

        val visible = AppDesktopWidgetStore.loadSectionSnapshot(context, "downloads", showMediaNames = true)
        assertEquals("HomeNAS", visible.server)
        assertEquals("星际穿越 2160p", visible.items.single().title)

        val masked = AppDesktopWidgetStore.loadSectionSnapshot(context, "downloads", showMediaNames = false)
        assertEquals("项目 1", masked.items.single().title)
        assertEquals("", masked.items.single().subtitle)
        assertEquals(0.6f, requireNotNull(masked.items.single().progress), 0.001f)

        val playingEditor = context.getSharedPreferences(NowPlayingWidgetStore.PREF_NAME, Context.MODE_PRIVATE).edit()
        NativeWidgetSessionStore.stampCurrentScope(playingEditor, context)
        playingEditor
            .putBoolean("active", true)
            .putString("plugin_id", "MusicBox")
            .putString("title", "夜航星")
            .putBoolean("is_playing", true)
            .putBoolean("has_like", true)
            .putBoolean("liked", false)
            .commit()

        val afterToggle = NowPlayingWidgetStore.applyOptimisticBroadcastAction(
            context,
            NowPlayingWidgetStore.ACTION_MEDIA_TOGGLE,
        )
        assertEquals(false, afterToggle.isPlaying)
        val afterLike = NowPlayingWidgetStore.applyOptimisticBroadcastAction(
            context,
            NowPlayingWidgetStore.ACTION_MEDIA_LIKE,
        )
        assertEquals(true, afterLike.liked)
    }

    /** 经系统广播分发设置真实 PendingResult，并等待 Glance 成功结束该广播。 */
    private fun receiveUpdate(ids: IntArray): BroadcastReceiver.PendingResult {
        context.sendBroadcast(
            Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                .setPackage(context.packageName)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids),
        )
        shadowOf(Looper.getMainLooper()).idle()
        val pending = shadowOf(receiver).originalPendingResult
        assertNotNull("Glance must retain the broadcast's only PendingResult", pending)
        val result = requireNotNull(pending)
        shadowOf(result).future.get(5, TimeUnit.SECONDS)
        return result
    }

    /** 注册桌面宿主绑定信息，仅隔离远端界面渲染而保留真实 ID 校验。 */
    private fun bindWidget(id: Int) {
        val info = AppWidgetProviderInfo().apply {
            provider = ComponentName(context, MoviePilotPluginWidgetReceiver::class.java)
            minWidth = 110
            minHeight = 110
        }
        shadowOf(AppWidgetManager.getInstance(context)).addBoundWidget(id, info)
    }

    /** 构造真实业务 Worker，直接验证同步和刷新状态写入。 */
    private fun worker(id: Int): PluginWidgetUpdateWorker =
        TestListenableWorkerBuilder<PluginWidgetUpdateWorker>(context)
            .setInputData(workDataOf(AppWidgetManager.EXTRA_APPWIDGET_ID to id))
            .build()

    /** 读取 Glance 持久化的刷新版本，验证当前渲染会话能观察到数据变化。 */
    private suspend fun revision(id: Int): Long? = getAppWidgetState(
        context,
        PreferencesGlanceStateDefinition,
        GlanceAppWidgetManager(context).getGlanceIdBy(id),
    )[PluginWidgetRevisionKey]

    /** 记录调度边界并替代长驻渲染任务；业务 Worker 由用例单独直接执行。 */
    private class RecordingWorkerFactory : WorkerFactory() {
        val widgetIds = CopyOnWriteArrayList<Int>()
        val workerNames = CopyOnWriteArrayList<String>()
        var holdPluginSync = false
        private val heldWork = CopyOnWriteArrayList<SettableFuture<ListenableWorker.Result>>()

        /** 保留实际 WorkManager 调度过程，按需暂挂业务任务以验证重复请求合并。 */
        override fun createWorker(
            appContext: Context,
            workerClassName: String,
            workerParameters: WorkerParameters,
        ): ListenableWorker {
            workerNames += workerClassName
            val pluginSync = workerClassName == PluginWidgetUpdateWorker::class.java.name
            if (pluginSync) {
                widgetIds += workerParameters.inputData.getInt(AppWidgetManager.EXTRA_APPWIDGET_ID, 0)
            }
            return object : ListenableWorker(appContext, workerParameters) {
                /** 立即结束渲染任务，仅暂挂用例指定的业务同步。 */
                override fun startWork(): ListenableFuture<Result> = SettableFuture.create<Result>().also {
                    if (pluginSync && holdPluginSync) heldWork += it else it.set(Result.success())
                }
            }
        }

        /** 释放用例暂挂的工作，保证数据库关闭前所有回调均已完成。 */
        fun completeHeldWork() {
            heldWork.forEach { it.set(ListenableWorker.Result.success()) }
            heldWork.clear()
        }
    }
}

/** 保留正式接收器和 AppWidgetProvider.onReceive 的分派，仅在 Glance.onUpdate 入口隔离长驻渲染。 */
@Implements(androidx.glance.appwidget.GlanceAppWidgetReceiver::class)
class LogoutWidgetProviderShadow {
    companion object {
        val updates = ConcurrentHashMap<String, List<Int>>()
    }

    @org.robolectric.annotation.RealObject
    private lateinit var provider: androidx.glance.appwidget.GlanceAppWidgetReceiver

    /** 记录基类更新入口并结束测试渲染，不替代正式广播分派路径。 */
    @Implementation
    protected fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        updates[provider.javaClass.name] = appWidgetIds.sorted()
    }
}
