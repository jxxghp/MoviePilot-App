package com.moviepilot.media

import com.moviepilot.media.engine.EngineTrackItem
import com.moviepilot.media.engine.ReloadTrackSelection
import kotlinx.coroutines.runBlocking
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerSourceDto
import com.moviepilot.rustbridge.PlaybackChapterDto
import org.junit.Assert.*
import org.junit.Test

/** 手机和电视共享的设备选择、轨道、章节和诊断规则。 */
class PlaybackExperienceTest {
    private val preferred = PlaybackVideoSpec("hevc", 2160, "HDR10", true, true)

    /** 不支持 HDR 或硬解时兼容版本优先，同类片源按上集特征匹配。 */
    @Test fun compatibleVariantBeforePreferredResolution() {
        val fhd = PlaybackVideoSpec("h264", 1080, "SDR", true, null)
        assertTrue(preferred.compatibility(preferred) > fhd.compatibility(preferred))
        assertTrue(fhd.compatibility(preferred) > preferred.copy(hardware = false).compatibility(preferred))
        assertTrue(fhd.compatibility(preferred) > preferred.copy(displayCompatible = false).compatibility(preferred))
    }

    /** 惰性清单和当前媒体必须指向同一个分集和服务器。 */
    @Test fun sourceBindingRequiresSameEpisode() {
        val item = MediaPlaybackRequest("", "测试", server = "one", itemId = "a",
            lazySpec = QueueTrackSpec.MediaServerItem("a", "one"))
        val source = PlaybackVariant(MediaServerSourceDto("source"), preferred)
        assertEquals("source", item.withVariant(source).mediaSourceId)
        assertEquals("source", (item.withVariant(source).lazySpec as QueueTrackSpec.MediaServerItem).mediaSourceId)
        assertEquals("", item.copy(itemId = "b").withVariant(source).mediaSourceId)
        assertEquals("", item.copy(server = "two").withVariant(source).mediaSourceId)
    }

    /** 同一语言普通音轨和解说音轨不混用，字幕区分强制轨。 */
    @Test fun selectLanguageAndRoleBeforeNumericIndex() {
        val primary = EngineTrackItem("9", "国语", "chi", false)
        val alt = primary.copy(id = "1", commentary = true, forced = true)
        val tracks = listOf(alt, primary)
        assertEquals(primary, PlaybackTrackPreference.match(tracks, "zh-CN", false, true))
        assertEquals(alt, PlaybackTrackPreference.match(tracks, "zho", true, true))
        assertEquals(alt, PlaybackTrackPreference.match(tracks, "zh", true, false))
        assertNull(PlaybackTrackPreference.match(listOf(alt), "zh", false, true))
        assertNull(PlaybackTrackPreference.match(tracks, "en", false, true))
        assertNull(PlaybackTrackPreference.language("und"))
    }

    /** 只读写白名单偏好，正确区分未配置、手动关闭和读取失败。 */
    @Test fun accountPreferenceRoundTrip() {
        val saved = PlaybackTrackPreference.decode("""{"data":{"value":{"audio_language":"jpn","subtitle_language":"off","url":"private"}}}""")!!
        assertEquals("ja", saved.audioLanguage)
        assertEquals("off", saved.subtitleLanguage)
        val merged = saved.merged(PlaybackTrackPreference(subtitleLanguage = "zh", forced = false))
        assertEquals("ja", merged.audioLanguage)
        assertFalse(merged.encoded().contains("private"))
        assertEquals(merged, PlaybackTrackPreference.decode("""{"success":true,"data":{"value":""" + merged.encoded() + "}}"))
        assertEquals(PlaybackTrackPreference(), PlaybackTrackPreference.decode("""{"data":{"value":null}}"""))
        assertNull(PlaybackTrackPreference.decode("""{"data":{"value":"broken"}}"""))
        assertNull(PlaybackTrackPreference.decode("""{"success":false,"data":{"value":null}}"""))
    }

    /** 复制报告不接受片名、地址、未知枚举和伪装成数值的文本。 */
    @Test fun diagnosticsContainOnlyKnownValues() {
        val report = PlaybackDiagnostics.report(35, "private", false, mapOf(
            "frame-drop-count" to "11", "avsync" to "NaN", "hwdec-current" to "mediacodec-copy",
            "current-tracks/video/codec" to "private", "mp-spdif" to "ac3,private",
            "video-bitrate" to "9000?key=private", "title" to "private", "path" to "https://private",
        ))
        assertTrue(report.contains("frame-drop-count=11"))
        assertTrue(report.contains("mediacodec-copy"))
        assertFalse(report.contains("private"))
        assertFalse(report.contains("NaN"))
    }

    /** 跳过提示仅限明确的章节边界，未知标题、异常长度和片末不提示。 */
    @Test fun skipOnlyKnownChapterWithNextMarker() {
        val intro = PlaybackChapterDto(5000, "Opening")
        val story = PlaybackChapterDto(100000, "正片")
        assertEquals(100000L, skipAt(listOf(intro, story), 7000, 300000)?.endMs)
        assertNull(skipAt(listOf(intro, story), 0, 300000))
        assertNull(skipAt(listOf(intro.copy(title = "Opening Night"), story), 7000, 300000))
        assertNull(skipAt(listOf(intro), 7000, 300000))
        assertNull(skipAt(listOf(intro, story.copy(startMs = 999000)), 7000, 1000000))
    }

    /** 连播只接收同服务、同剧、下一正季且从第一集开始的条目。 */
    @Test fun nextSeasonMatchesSeriesAndServer() {
        val item = MediaPlaybackRequest("", "测试", server = "one", itemId = "a")
        val first = MediaServerBrowseItemDto("b", "B", server = "one", seriesId = "show", seasonNumber = 2, episodeNumber = 1)
        val second = first.copy(itemId = "c", episodeNumber = 2)
        val alien = first.copy(server = "two", itemId = "other")
        val proposals = listOf(alien, second, first, first, first.copy(seriesId = "foreign"))
        val queue = item.appendEpisodes(proposals, "show", 2)
        assertEquals(listOf("a", "b", "c"), queue.map { it.itemId })
        assertTrue(item.appendEpisodes(listOf(second), "show", 2).isEmpty())
        assertTrue(item.appendEpisodes(proposals, "show", 3).isEmpty())
        assertTrue(queue.all { it.url.isBlank() && it.lazySpec != null })
    }

    /** 保留服务端按需转换入口，但只有显式选择转换版本才跨集继续转换。 */
    @Test fun conversionRequiresUserChoice() {
        val converted = PlaybackVideoSpec("", 0, "", null, null, "720")
        assertTrue(converted.compatibility(null) < preferred.compatibility(null))
        assertTrue(converted.compatibility(converted) > preferred.compatibility(converted))
        assertTrue(MediaPlaybackRequest("", "", videoSpec = converted).isHlsVariant)
        assertTrue(MediaPlaybackRequest("", "", fileName = "index.m3u8").isHlsVariant)
    }

    /** 解析前和读取期间切换账号均不能提交原账号手选的轨道。 */
    @Test fun accountSwitchCancelsStalePreferenceWrites() = runBlocking {
        val original = Any()
        var current = Any()
        var reads = 0
        var writes = 0
        val change = PlaybackTrackPreference(audioLanguage = "en")
        val load = {
            reads++
            current = Any()
            PlaybackTrackPreference()
        }
        val owner = { current === original }
        assertNull(PlaybackTrackPreferences.synchronize(change, owner, load) { writes++ })
        assertEquals(0, reads)
        current = original
        assertNull(PlaybackTrackPreferences.synchronize(change, owner, load) { writes++ })
        assertEquals(1, reads)
        assertEquals(0, writes)
        current = original
        val next = PlaybackTrackPreferences.synchronize(change, owner, { PlaybackTrackPreference(subtitleLanguage = "off") }) {
            writes++
        }
        assertEquals(1, writes)
        assertEquals("off", next?.subtitleLanguage)
        assertEquals("en", next?.audioLanguage)
    }

    /** 不同转换档位必须独立匹配目标集，容器相同不足以选中另一版本。 */
    @Test fun matchEveryLocalConversion() {
        val profiles = listOf("720", "aac", "remux")
        for (profile in profiles) {
            val current = MediaServerSourceDto(id = "one_" + profile, container = "hls")
            val original = preferred.copy(conversion = current.conversionProfile())
            val next = profiles.map { MediaServerSourceDto(id = "two_" + it, container = "hls") }
            val chosen = next.maxBy { preferred.copy(conversion = it.conversionProfile()).compatibility(original) }
            assertEquals("two_" + profile, chosen.id)
            assertEquals(profile, current.conversionProfile())
        }
        assertNull(MediaServerSourceDto(id = "two_aac", container = "mkv").conversionProfile())
    }

    /** 解码器重载重排轨道时尊重当前手选语言，关闭字幕状态不会退回初始值。 */
    @Test fun restoreManualTrackAndDisabledSubtitles() {
        val selected = EngineTrackItem("2", "英语", "eng", false)
        val reloaded = selected.copy(id = "4", language = "en")
        val tracks = listOf(selected.copy(language = "zh"), reloaded)
        val state = ReloadTrackSelection(false)
        state.chooseAudio(selected)
        state.chooseSubtitle(selected, disabled = false)
        assertEquals(reloaded, state.restore(tracks, isAudio = true))
        assertEquals(reloaded, state.restore(tracks, isAudio = false))
        state.chooseSubtitle(null, disabled = true)
        assertTrue(state.subtitlesDisabled)
        assertNull(state.restore(tracks, isAudio = false))
    }

    /** 外挂无同语言匹配时应由内嵌字幕选择，不允许中文优先设置抢占。 */
    @Test fun explicitEmbeddedPreferenceWinsOverChineseExternal() {
        val external = SubtitleTrackItem("external", "中文字幕", "zh", "local.srt")
        val request = MediaPlaybackRequest("", "测试", subtitles = listOf(external))
        assertEquals(external, pickInitialExternalSubtitle(request, true))
        assertNull(pickInitialExternalSubtitle(request.copy(preferredSubtitleLang = "eng"), true))
        assertNull(pickInitialExternalSubtitle(request.copy(preferredSubtitleId = "2"), true))
        assertNull(pickInitialExternalSubtitle(request.copy(preferredSubtitleLang = "zh", subtitleForced = true), true))
    }

    /** 自适应模式跨集仅匹配档位，烧录版本只能手选，不能通过通用 HLS 规则误选。 */
    @Test fun adaptiveAndBurnedSubtitleSelection() {
        val first = MediaServerSourceDto(id = "a".repeat(32) + "_auto", container = "hls")
        val second = first.copy(id = "b".repeat(32) + "_auto")
        val burned = first.copy(id = "b".repeat(32) + "_burn012345678abc", name = "简体中文")
        assertEquals("auto", first.conversionProfile())
        assertEquals("burn", burned.conversionProfile())
        assertTrue(first.playbackVersionName().contains("自适应"))
        assertTrue(burned.playbackVersionName().contains("烧录字幕"))
        assertTrue(burned.playbackVersionName().contains("简体中文"))
        assertEquals("hls", first.copy(id = "other_auto").conversionProfile())
        assertEquals("hls", first.copy(id = "b".repeat(32) + "_burn123").conversionProfile())
        val source = preferred.copy(conversion = first.conversionProfile())
        val auto = PlaybackVariant(second, preferred.copy(conversion = second.conversionProfile()))
        val manual = PlaybackVariant(burned, preferred.copy(conversion = burned.conversionProfile()))
        val raw = PlaybackVariant(MediaServerSourceDto(id = "raw"), preferred)
        val choices = listOf(manual, raw, auto)
        assertEquals(auto, choices.sortedByDescending { it.video?.compatibility(source) }.automaticVariant())
        assertEquals(raw, choices.sortedByDescending { it.video?.compatibility(manual.video) }.automaticVariant())
        assertNull(listOf(manual).automaticVariant())
    }
}
