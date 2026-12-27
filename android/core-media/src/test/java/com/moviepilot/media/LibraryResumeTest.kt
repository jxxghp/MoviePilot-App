package com.moviepilot.media

import com.moviepilot.rustbridge.MediaPlaybackManifestDto
import org.junit.Assert.assertEquals
import org.junit.Test

/** 验证从分集队列、清单到最终播放器的断点优先级。 */
class LibraryResumeTest {
    private val library = "MoviePilot Local"
    private val request = MediaPlaybackRequest("", "示例", server = library, serverType = "local")
    private val manifest = MediaPlaybackManifestDto(server = library, serverType = "local")

    /** 换账号或在其他端标记已看后，旧队列和本机非零记录均不得重新生效。 */
    @Test fun resetOnAnotherDevice() {
        val newPosition = manifest.resumeFromManifest(75_000L, library)
        assertEquals(0L, newPosition)
        assertEquals(0L, request.copy(resumePositionMs = newPosition).initialPlaybackPositionMs(90_000L))
    }

    /** 倒回到更早的位置时使用当前用户的最新进度，兼容旧入口仅传服务名称。 */
    @Test fun rewindOnAnotherDevice() {
        val newPosition = manifest.copy(resumePositionMs = 15_000L).resumeFromManifest(75_000L, library)
        assertEquals(15_000L, request.copy(resumePositionMs = newPosition).initialPlaybackPositionMs(90_000L))
        assertEquals(0L, request.copy(serverType = "").initialPlaybackPositionMs(90_000L))
        assertEquals(0L, MediaPlaybackManifestDto().resumeFromManifest(75_000L, library))
    }

    /** 用户明确指定从头播放或定位至分卷片段时，优先使用指定时间。 */
    @Test fun explicitPositionFirst() {
        val previous = manifest.copy(resumePositionMs = 15_000L)
        assertEquals(0L, previous.resumeFromManifest(75_000L, library, 0L))
        assertEquals(44_000L, request.copy(initialPositionMsOverride = 44_000L).initialPlaybackPositionMs(90_000L))
    }

    /** 外部媒体库和独立设备文件继续使用原有回退规则。 */
    @Test fun otherSourcesKeepTheirFallbacks() {
        assertEquals(90_000L, request.copy(serverType = "emby").initialPlaybackPositionMs(90_000L))
        assertEquals(90_000L, request.copy(isSessionBound = false).initialPlaybackPositionMs(90_000L))
        assertEquals(75_000L, manifest.copy(serverType = "emby").resumeFromManifest(75_000L, library))
    }
}
