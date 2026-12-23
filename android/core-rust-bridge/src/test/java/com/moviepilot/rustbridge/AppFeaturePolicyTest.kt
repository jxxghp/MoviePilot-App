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

    /** 隐藏设置的基线值保留在草稿，重新打开开关后恢复可见。 */
    @Test fun resourceSettingsRespectPolicyAndDependencies() {
        val keys = listOf("AUTO_UPDATE_RESOURCE", "DATA_CLEANUP_DOWNLOAD_HISTORY_DAYS",
            "DATA_CLEANUP_SITE_USERDATA_DAYS", "DATA_CLEANUP_DOWNLOAD_FAILURE_DAYS", "MUSIC_SITE_ACCESS_ENABLE")
        for (key in keys) {
            val field = SystemForm.fields.single { it.key == key }
            val draft = mapOf(key to "true", "MUSIC_ENABLE" to "true", "DATA_CLEANUP_ENABLE" to "true")
            assertFalse(field.visible(draft, search = false))
            assertTrue(field.visible(draft, search = true))
        }
        val field = SystemField("内置模块", "module:IndexerModule", "Localized indexer", "toggle", 0, 1,
            emptyList(), emptyList(), emptyList(), emptyList())
        assertFalse(field.visible(mapOf(field.key to "true"), search = false))
        assertTrue(field.visible(mapOf(field.key to "true"), search = true))
    }

    /** 管理员的配置权限不能覆盖 APP 助手总开关。 */
    @Test fun appAgentPolicyAlsoControlsAdministratorSettings() {
        val enabled = AgentGlobalPolicyDto(enabled = true)
        assertTrue(enabled.canShowFloatingAssistant)
        val disabled = enabled.copy(appAgentEnabled = false)
        assertFalse(disabled.canShowFloatingAssistant)
        assertFalse(disabled.canShowAssistantSettings(true))
        assertFalse(disabled.canShowAssistantSettings(false))
        assertTrue(AgentGlobalPolicyDto().canShowAssistantSettings(true))
    }
}
