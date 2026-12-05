package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.PluginInstanceDto
import java.time.OffsetDateTime
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 高级面板的纯逻辑回归：停用快照、默认目标提示和带时区日志失效时间。 */
class PluginAdvancedSheetsTest {
    /** 刚停用的行不能继续携带默认目标或日志覆盖的权威置位。 */
    @Test
    fun retainedDisabledRowsClearPlacementsAndKeepIdentity() {
        val disabled = instance("PluginA_copy", isDefault = true, configuredLevel = "DEBUG")
        val rows = pluginAdvancedMergeInstanceRows(listOf(instance("PluginA", isHost = true)), listOf(disabled))

        assertEquals(listOf("PluginA", "PluginA_copy"), rows.map { it.instanceId })
        val retained = rows.last()
        assertFalse(retained.isEnabled)
        assertFalse(retained.isDefaultTarget)
        assertNull(retained.configuredLevel)
        assertNull(retained.expiresAt)
        assertEquals(disabled.displayName, retained.displayName)
    }

    /** 服务端重新列出的在册行覆盖旧停用快照，大小写不同仍指向同一个实例。 */
    @Test
    fun freshRegisteredRowsSupersedeRetainedRowsCaseInsensitively() {
        val fresh = instance("PLUGINA_COPY", isDefault = true, configuredLevel = "ERROR")
        val disabled = instance("plugina_copy").copy(isEnabled = false)
        val retained = pluginAdvancedReconcileDisabledRows(listOf(disabled), listOf(fresh))
        val rows = pluginAdvancedMergeInstanceRows(listOf(fresh), retained)

        assertEquals(emptyList<PluginInstanceDto>(), retained)
        assertEquals(listOf(fresh), rows)
    }

    /** 写入已停用但刷新尚未返回时，旧清单不能让该行继续作为在册分身。 */
    @Test
    fun justDisabledSnapshotWinsBeforeFreshOverviewArrives() {
        val stale = instance("PluginA_copy", isDefault = true, configuredLevel = "DEBUG")
        val rows = pluginAdvancedMergeInstanceRows(listOf(stale), listOf(stale.copy(isEnabled = false)))

        assertEquals(1, rows.size)
        assertFalse(rows.single().isEnabled)
        assertFalse(rows.single().isDefaultTarget)
        assertNull(rows.single().configuredLevel)
        assertTrue(pluginAdvancedHasRegisteredClones(rows))
    }

    /** 刷新失败或回执不含停用实例时，仍保留本次面板的撤销入口。 */
    @Test
    fun missingFreshRowKeepsDisabledSnapshotForUndo() {
        val disabled = instance("PluginA_copy").copy(isEnabled = false)
        val retained = pluginAdvancedReconcileDisabledRows(listOf(disabled), listOf(instance("PluginA", isHost = true)))

        assertEquals(listOf(disabled), retained)
        assertEquals(listOf(disabled), pluginAdvancedMergeInstanceRows(emptyList(), retained))
    }

    /** 重复 ID 和意外传入的本体停用快照不会产生重复行或可停用本体。 */
    @Test
    fun retainedMergeDeduplicatesIdsAndNeverRetainsDisabledHost() {
        val rows = pluginAdvancedMergeInstanceRows(
            registered = listOf(instance("PluginA", isHost = true)),
            disabled = listOf(instance("PluginA", isHost = true), instance("PluginA_copy"), instance("plugina_COPY")),
        )

        assertEquals(2, rows.size)
        assertTrue(rows.first().isHost)
        assertTrue(rows.first().isEnabled)
        assertFalse(rows.last().isEnabled)
    }

    /** 全部分身已停用仍不等于没有登记分身，不能错误提示未指定调用自动回退本体。 */
    @Test
    fun registeredCloneWarningIncludesDisabledRowsAndExcludesHostOnlyList() {
        val host = instance("PluginA", isHost = true)
        val disabled = instance("PluginA_first").copy(isEnabled = false)

        assertFalse(pluginAdvancedHasRegisteredClones(listOf(host)))
        assertTrue(pluginAdvancedHasRegisteredClones(listOf(host, disabled)))
        assertTrue(pluginAdvancedHasRegisteredClones(listOf(host, disabled.copy(enabledStateKnown = false))))
    }

    /** 留空失效时间才表示不过期，不把非法输入静默变成永久覆盖。 */
    @Test
    fun blankExpiryIsNullAndInvalidDateIsRejected() {
        assertNull(pluginAdvancedExpiryToIso("  ", ZoneId.of("UTC")))
        listOf("not a date", "2026-02-30 12:00", "2026-13-01 10:00", "2026-01-01 24:60").forEach { input ->
            assertTrue(input, runCatching { pluginAdvancedExpiryToIso(input, ZoneId.of("UTC")) }.isFailure)
        }
    }

    /** 东八区本地时间提交时显式附带偏移，服务端不会误读为 UTC。 */
    @Test
    fun localExpiryCarriesOffsetAndPreservesInstant() {
        val result = pluginAdvancedExpiryToIso("2026-12-31 23:59", ZoneId.of("Asia/Shanghai"))

        assertEquals("2026-12-31T23:59:00+08:00", result)
        assertEquals("2026-12-31T15:59:00Z", OffsetDateTime.parse(result).toInstant().toString())
        assertEquals("2026-12-31 23:59", pluginAdvancedExpiryToLocal(result, ZoneId.of("Asia/Shanghai")))
    }

    /** 设备时区包含夏令时时，冬夏偏移按目标日期而不是当前日期计算。 */
    @Test
    fun expiryOffsetFollowsTargetDateNotCurrentOffset() {
        val zone = ZoneId.of("America/New_York")

        assertTrue(pluginAdvancedExpiryToIso("2026-01-15 09:30", zone)!!.endsWith("-05:00"))
        assertTrue(pluginAdvancedExpiryToIso("2026-07-15 09:30", zone)!!.endsWith("-04:00"))
    }

    /** 夏令时跳时的不存在时间、回拨的重复时间都不静默猜测偏移。 */
    @Test
    fun daylightSavingGapAndOverlapAreRejected() {
        val zone = ZoneId.of("America/New_York")

        assertTrue(runCatching { pluginAdvancedExpiryToIso("2026-03-08 02:30", zone) }.isFailure)
        assertTrue(runCatching { pluginAdvancedExpiryToIso("2026-11-01 01:30", zone) }.isFailure)
    }

    /** 未知后端类型安全降级，失效时间解析失败不回显原始文本。 */
    @Test
    fun metadataFallbacksNeverExposeUnparsedInput() {
        assertEquals("未知类型", pluginAdvancedValueTypeLabel("unexpected"))
        assertEquals("布尔值", pluginAdvancedValueTypeLabel("boolean"))
        assertEquals("", pluginAdvancedExpiryToLocal("not-a-date"))
        assertEquals("", pluginAdvancedExpiryToLocal(null))
    }

    /** 未知状态既不能恢复，也不能推翻本次已成功停用的快照。 */
    @Test
    fun unknownEnabledStateNeverAuthorizesWritesOrDiscardsUndo() {
        val saved = instance("PluginA_copy").copy(isEnabled = false)
        val unknown = saved.copy(isEnabled = true, enabledStateKnown = false)

        assertEquals("启用状态未知", pluginAdvancedEnabledStateLabel(unknown))
        assertFalse(pluginAdvancedCanEnableInstance(unknown, listOf(unknown), listOf(saved)))
        assertEquals(listOf(saved), pluginAdvancedReconcileDisabledRows(listOf(saved), listOf(unknown)))
        assertTrue(pluginAdvancedHasRegisteredClones(listOf(unknown)))
    }

    /** 首次打开或重新打开面板时，已确认停用的历史分身都能恢复，无须本地撤销记录。 */
    @Test
    fun confirmedHistoricalDisabledCloneCanBeEnabledAfterReopen() {
        val saved = instance("PluginA_copy").copy(isEnabled = false)
        repeat(2) {
            assertTrue(pluginAdvancedCanEnableInstance(saved, listOf(saved), emptyList()))
        }
        assertEquals("已停用", pluginAdvancedEnabledStateLabel(saved))
        assertFalse(pluginAdvancedCanEnableInstance(saved, emptyList(), emptyList()))
        assertFalse(pluginAdvancedCanEnableInstance(saved.copy(isHost = true), listOf(saved), emptyList()))
        assertFalse(pluginAdvancedCanEnableInstance(saved.copy(isEnabled = true), listOf(saved), emptyList()))
    }

    /** overlay 失败不影响已成功停用回执的撤销；仅匹配 ID 的未知行不能充当证据。 */
    @Test
    fun localDisableReceiptAllowsUndoButUnknownFreshRowDoesNot() {
        val saved = instance("PluginA_copy").copy(isEnabled = false)
        assertTrue(pluginAdvancedCanEnableInstance(saved, emptyList(), listOf(saved)))
        assertFalse(pluginAdvancedCanEnableInstance(saved, listOf(saved.copy(enabledStateKnown = false)), emptyList()))
        assertEquals("已启用", pluginAdvancedEnabledStateLabel(instance("PluginA")))
    }

    /** 构造不含配置和实际数据值的实例测试记录。 */
    private fun instance(
        id: String,
        isHost: Boolean = false,
        isDefault: Boolean = false,
        configuredLevel: String? = null,
    ) = PluginInstanceDto(
        instanceId = id,
        displayName = "测试实例 $id",
        isHost = isHost,
        isDefaultTarget = isDefault,
        isEnabled = true,
        configuredLevel = configuredLevel,
        expiresAt = if (configuredLevel != null) "2026-12-31T23:59:00+08:00" else null,
        effectiveLevel = configuredLevel ?: "INFO",
    )
}
