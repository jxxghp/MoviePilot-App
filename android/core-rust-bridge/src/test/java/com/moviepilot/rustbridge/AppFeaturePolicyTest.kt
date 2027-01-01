package com.moviepilot.rustbridge

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 资源开关统一约束健康检查与设置，未知旧服务仍保持默认可用。 */
class AppFeaturePolicyTest {
    /** 稳定 ID 不受显示语言影响，自定义下载器也按目录类型过滤。 */
    @Test fun resourceHealthModulesUseStableIdentifiers() {
        for (id in listOf("IndexerModule", "SubtitleModule", "QbittorrentModule", "TransmissionModule", "RtorrentModule")) {
            assertTrue(isResourceHealthModule(id))
        }
        assertTrue(isResourceHealthModule("custom", "downloader"))
        for (id in listOf("TheMovieDbModule", "EmbyModule", "PlexModule", "MusicBrainzModule", "RedisModule")) {
            assertFalse(isResourceHealthModule(id))
        }
    }

    /** 仅当后端允许悬浮入口且 APP 助手开关开启时显示入口形象开关。 */
    @Test fun appAgentPolicyAlsoControlsAdministratorSettings() {
        val enabled = AgentGlobalPolicyDto(enabled = true)
        assertTrue(enabled.canShowFloatingAssistant)
        assertTrue(enabled.canShowAssistantSettings(true))
        assertTrue(enabled.canShowAssistantSettings(false))
        val disabled = enabled.copy(appAgentEnabled = false)
        assertFalse(disabled.canShowFloatingAssistant)
        assertFalse(disabled.canShowAssistantSettings(true))
        assertFalse(disabled.canShowAssistantSettings(false))
        assertFalse(AgentGlobalPolicyDto().canShowAssistantSettings(true))
    }
}
