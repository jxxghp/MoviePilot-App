package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.PluginItemDto
import org.junit.Assert.*
import org.junit.Test

/** 菜单分组、外链与分身表单的纯 JVM 回归，不依赖 Android 或 Rust 宿主库。 */
class PluginManagementTest {
    @Test fun instanceManagementUsesSourceButOrdinaryPluginUsesOwnId() {
        assertEquals("Source", pluginManagementSourceId(PluginItemDto(id = "Source_Copy", sourcePluginId = "Source")))
        assertEquals("Source", pluginManagementSourceId(PluginItemDto(id = "Source")))
    }

    @Test fun externalLinksOnlyAcceptPublicHttpSchemesWithoutCredentials() {
        assertEquals("https://example.com/docs?q=1", safePluginExternalUrl(" https://example.com/docs?q=1 "))
        assertEquals("http://example.com", safePluginExternalUrl("http://example.com"))
        for (url in listOf("javascript:alert(1)", "file:///etc/passwd", "//example.com", "https://user:secret@example.com", "https:///missing", "local/repo", "")) {
            assertNull(url, safePluginExternalUrl(url))
        }
    }

    @Test fun cloneSuffixCanBeAutomaticOrTwentyAsciiLettersAndDigits() {
        for (suffix in listOf("", "  ", "aB012", "a".repeat(20))) assertNull(suffix, pluginCloneSuffixError(suffix))
        for (suffix in listOf("a".repeat(21), "foo_bar", "中文", "a-b", "a/b", "a b")) assertNotNull(suffix, pluginCloneSuffixError(suffix))
    }

    @Test fun runtimeFailuresDisableUnsafeActionsButOldBackendsRemainCompatible() {
        assertTrue(pluginRuntimeActionsAvailable(PluginItemDto(runtimeState = null)))
        assertTrue(pluginRuntimeActionsAvailable(PluginItemDto(runtimeState = "active")))
        for (state in listOf("source_missing", "dependency_pending", "ready", "load_failed", "sync_failed", "blocked_by_policy", "incompatible_runtime")) {
            assertFalse(state, pluginRuntimeActionsAvailable(PluginItemDto(runtimeState = state)))
        }
    }

    @Test fun versionHistorySortsNumericComponentsRatherThanLexicographically() {
        assertTrue(comparePluginHistoryVersions("2.10", "2.9") > 0)
        assertTrue(comparePluginHistoryVersions("v3.0.0", "2.9.9") > 0)
        assertTrue(comparePluginHistoryVersions("1.0.1", "1.0") > 0)
        assertEquals(listOf("10.0", "2.10", "2.9"), listOf("2.9", "10.0", "2.10").sortedWith { a, b -> comparePluginHistoryVersions(b, a) })
    }
}
