package com.moviepilot.feature.settings

import com.moviepilot.rustbridge.PluginSourceCandidateDto
import com.moviepilot.rustbridge.PluginSourceIdentityDto
import com.moviepilot.rustbridge.PluginSourceOptionsDto
import org.junit.Assert.*
import org.junit.Test

/** 插件来源绑定模型、候选排序、不支持类型防护与二次确认文案的纯 JVM 回归。 */
class PluginSourceBindingTest {
    private val official = PluginSourceCandidateDto(
        sourceType = "official",
        sourceKey = "github:jxxghp/MoviePilot-Plugins",
        repoUrl = "https://github.com/jxxghp/MoviePilot-Plugins",
        packageGeneration = "v3",
        pluginVersion = "1.2.0",
    )

    private val thirdParty = PluginSourceCandidateDto(
        sourceType = "third_party",
        sourceKey = "github:alice/plugins",
        repoUrl = "https://github.com/alice/plugins",
        packageGeneration = "v3",
        pluginVersion = "1.3.0",
    )

    private val local = PluginSourceCandidateDto(
        sourceType = "local",
        sourceKey = null,
        repoUrl = "local://demo?path=%2Fdata%2Fplugins%2Fdemo&version=v3",
        packageGeneration = "v3",
        pluginVersion = "2.0.0",
    )

    @Test fun actionCandidatesPinOfficialExcludeCurrentAndLocalAndUnsafeUrls() {
        val unsafe = thirdParty.copy(sourceKey = "github:bad/repo", repoUrl = "https://user:pass@github.com/bad/repo")
        val unbound = PluginSourceOptionsDto(
            pluginId = "Demo",
            inventoryComplete = true,
            selectionStatus = "conflict",
            selectionReason = "",
            identity = PluginSourceIdentityDto("unknown", null, "unknown", null, null),
            candidates = listOf(thirdParty, local, unsafe, official),
        )
        assertEquals(listOf(official.sourceKey, thirdParty.sourceKey), unbound.actionCandidates.map { it.sourceKey })
        assertEquals("…/plugins/demo", local.localDisplayPath)

        val bound = unbound.copy(
            identity = PluginSourceIdentityDto("official", official.sourceKey, "online", official.sourceKey, 2L),
        )
        assertEquals(listOf(thirdParty.sourceKey), bound.actionCandidates.map { it.sourceKey })
    }

    @Test fun confirmationRejectsInvalidRevisionCurrentRepoAndUnsupportedTypes() {
        val zeroRevision = PluginSourceOptionsDto(
            pluginId = "Demo",
            inventoryComplete = true,
            selectionStatus = "selected",
            selectionReason = "",
            identity = PluginSourceIdentityDto("official", official.sourceKey, "online", official.sourceKey, 0L),
            candidates = listOf(official, thirdParty),
        )
        assertFalse(zeroRevision.identity!!.hasValidRevision)
        assertNull(pluginSourceConfirmation(zeroRevision, thirdParty.sourceKey))

        val unsupported = zeroRevision.copy(
            identity = PluginSourceIdentityDto("mirror_v2", "mirror:x", "unknown", null, 3L),
        )
        assertTrue(unsupported.identity!!.hasUnsupportedTrustedType)
        assertFalse(unsupported.identity!!.hasTrustedOnlineSource)
        assertNull(pluginSourceConfirmation(unsupported, official.sourceKey))

        val validBound = zeroRevision.copy(
            identity = PluginSourceIdentityDto("official", official.sourceKey, "online", official.sourceKey, 5L),
        )
        assertNull(pluginSourceConfirmation(validBound, official.sourceKey))
        val change = pluginSourceConfirmation(validBound, thirdParty.sourceKey)!!
        assertTrue(change.isChange)
        assertTrue(change.isThirdParty)
        assertEquals(5L, change.expectedRevision)
        assertNotNull(change.riskNotice)
        assertTrue(change.description("示例").contains("jxxghp/MoviePilot-Plugins"))
        assertTrue(change.description("示例").contains("alice/plugins"))
    }

    @Test fun payloadSourceOnlyShownWhenLocalOrDifferentFromTrustedBinding() {
        assertFalse(shouldShowPluginPayloadSource(PluginSourceIdentityDto("official", official.sourceKey, "online", official.sourceKey, 1L)))
        assertTrue(shouldShowPluginPayloadSource(PluginSourceIdentityDto("official", official.sourceKey, "local", null, 1L)))
        assertTrue(shouldShowPluginPayloadSource(PluginSourceIdentityDto("official", official.sourceKey, "online", thirdParty.sourceKey, 1L)))
        assertTrue(shouldShowPluginPayloadSource(PluginSourceIdentityDto("unknown", null, "online", official.sourceKey, null)))
    }
}
