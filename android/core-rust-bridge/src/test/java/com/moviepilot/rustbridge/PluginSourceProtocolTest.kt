package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

/** 插件来源候选响应解析的纯 JVM 回归，确保异常格式不会伪装为未绑定。 */
class PluginSourceProtocolTest {
    @Test fun parsesValidOptionsAndRejectsZeroRevision() {
        val raw = """
            {
              "plugin_id": "DemoPlugin",
              "inventory_complete": true,
              "selection_status": "selected",
              "selection_reason": "",
              "identity": {
                "trusted_source_type": "official",
                "trusted_source_key": "github:jxxghp/MoviePilot-Plugins",
                "payload_source_type": "local",
                "payload_source_key": null,
                "revision": 0
              },
              "candidates": [
                {
                  "source_type": "official",
                  "source_key": "github:jxxghp/MoviePilot-Plugins",
                  "repo_url": "https://github.com/jxxghp/MoviePilot-Plugins",
                  "package_generation": "v3",
                  "plugin_version": "1.2.3"
                }
              ]
            }
        """.trimIndent()
        val parsed = PluginMenuProtocol.sourceOptions(Json.parseToJsonElement(raw), "DemoPlugin")
        assertTrue(parsed.identity!!.hasTrustedOnlineSource)
        assertNull(parsed.identity!!.revision)
        assertFalse(parsed.identity!!.hasValidRevision)
    }

    @Test(expected = PluginApiException::class)
    fun rejectsNonObjectCandidateEntry() {
        val raw = """
            {
              "plugin_id": "DemoPlugin",
              "selection_status": "selected",
              "selection_reason": "",
              "identity": null,
              "candidates": ["invalid"]
            }
        """.trimIndent()
        PluginMenuProtocol.sourceOptions(Json.parseToJsonElement(raw), "DemoPlugin")
    }

    @Test(expected = PluginApiException::class)
    fun rejectsCandidateMissingSourceType() {
        val raw = """
            {
              "plugin_id": "DemoPlugin",
              "selection_status": "selected",
              "selection_reason": "",
              "identity": null,
              "candidates": [{"repo_url": "https://github.com/a/b"}]
            }
        """.trimIndent()
        PluginMenuProtocol.sourceOptions(Json.parseToJsonElement(raw), "DemoPlugin")
    }
}
