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

    /** Emby 蓝光目录源标记为手动选择，不作为自动推荐版本排在可播放文件前面。 */
    @Test fun blurayFolderSourceIsManualOnly() {
        val folderByContainer = MediaServerSourceDto(id = "bdmv1", name = "Film/Bluray", container = "bluray", size = 0L)
        val folderByName = MediaServerSourceDto(id = "bdmv2", name = "Film.2160p/Bluray", container = "", size = 0L)
        val playable = MediaServerSourceDto(id = "mkv1", name = "Film (1993)", container = "mkv", size = 10_000_000_000L)
        assertTrue(folderByContainer.isBlurayFolder)
        assertTrue(folderByContainer.manualPlaybackOnly)
        assertTrue(folderByName.isBlurayFolder)
        assertFalse(playable.isBlurayFolder)
        assertFalse(playable.manualPlaybackOnly)
        assertEquals(
            playable.id,
            listOf(PlaybackVariant(folderByContainer, null), PlaybackVariant(playable, null)).automaticVariant()?.source?.id,
        )
    }

    /** 仅当 HEVC + MediaCodec 硬解丢失 RPU（全范围且 VUI 未指定）时启用杜比视界 Profile 5 兜底着色器。 */
    @Test fun dolbyVisionProfile5ShaderMatchesOnlyHardwareStrippedStreams() {
        assertTrue(
            com.moviepilot.media.engine.DolbyVisionProfile5Shader.shouldApply(
                codec = "hevc",
                hwdecCurrent = "mediacodec-copy",
                decMatrix = "auto",
                decPrimaries = "auto",
                decGamma = "auto",
                decLevels = "full",
                activeMatrix = "bt.709",
            ),
        )
        // HDR10 / DV Profile 7/8（有限范围 + bt.2020/pq）不应触发
        assertFalse(
            com.moviepilot.media.engine.DolbyVisionProfile5Shader.shouldApply(
                codec = "hevc",
                hwdecCurrent = "mediacodec-copy",
                decMatrix = "bt.2020-ncl",
                decPrimaries = "bt.2020",
                decGamma = "pq",
                decLevels = "limited",
                activeMatrix = "bt.2020-ncl",
            ),
        )
        // 软解或 libplacebo 已原生处理 dolbyvision 时不应触发
        assertFalse(
            com.moviepilot.media.engine.DolbyVisionProfile5Shader.shouldApply(
                codec = "hevc",
                hwdecCurrent = "no",
                decMatrix = "auto",
                decPrimaries = "auto",
                decGamma = "auto",
                decLevels = "full",
                activeMatrix = "dolbyvision",
            ),
        )
        // 普通有限范围 SDR HEVC 不应触发
        assertFalse(
            com.moviepilot.media.engine.DolbyVisionProfile5Shader.shouldApply(
                codec = "hevc",
                hwdecCurrent = "mediacodec-copy",
                decMatrix = "auto",
                decPrimaries = "auto",
                decGamma = "auto",
                decLevels = "limited",
                activeMatrix = "bt.709",
            ),
        )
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

    /** 外挂字幕嗅探必须识别 PGS 二进制魔数、ASS/SSA、VTT、TTML、SAMI 与 VobSub，避免误落盘为 SRT。 */
    @Test fun sniffSubtitleFormatsCoversPgsAndStyledSubtitles() {
        val pgsBytes = byteArrayOf(0x50, 0x47, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00)
        assertEquals(
            DetectedSubtitleFormat.SUP,
            SubtitlePrefetcher.sniffSubtitleFormat(pgsBytes, pgsBytes.size, "application/octet-stream", "1", "http://x/sub"),
        )
        val assBytes = "[Script Info]\nScriptType: v4.00+\n".toByteArray()
        assertEquals(
            DetectedSubtitleFormat.ASS,
            SubtitlePrefetcher.sniffSubtitleFormat(assBytes, assBytes.size, null, "1", "http://x/sub"),
        )
        val ttmlBytes = """<?xml version="1.0"?><tt xmlns="http://www.w3.org/ns/ttml"></tt>""".toByteArray()
        assertEquals(
            DetectedSubtitleFormat.TTML,
            SubtitlePrefetcher.sniffSubtitleFormat(ttmlBytes, ttmlBytes.size, null, "1", "http://x/sub"),
        )
        val emptyBytes = ByteArray(0)
        assertEquals(
            DetectedSubtitleFormat.SUP,
            SubtitlePrefetcher.sniffSubtitleFormat(emptyBytes, 0, "application/pgs", "1", "http://x/sub"),
        )
        assertEquals(
            DetectedSubtitleFormat.SUB,
            SubtitlePrefetcher.sniffSubtitleFormat(emptyBytes, 0, null, "movie.sub", "http://x/movie.sub"),
        )
    }

    /** 默认大陆双语 ASS 应优先于非默认台版字幕；蓝光裸流缺少语言代码时可从 MPLS 标签反推语言。 */
    @Test fun chineseSubtitleScoringAndBlurayLabelLanguageFallback() {
        val defaultMainlandAss = ChineseSubtitleMatcher.scoreChineseSubtitle(
            language = "chi",
            label = "中上英下-ASS_NF大陆版官方字幕",
            isDefault = true,
        )
        val nonDefaultTaiwanAss = ChineseSubtitleMatcher.scoreChineseSubtitle(
            language = "chi",
            label = "简体中文-ASS_NF台版官方字幕",
            isDefault = false,
        )
        assertTrue(defaultMainlandAss > nonDefaultTaiwanAss)

        val blurayTracks = listOf(
            EngineTrackItem("1", "英语 · PGS", null, false, codec = "hdmv_pgs_subtitle"),
            EngineTrackItem("2", "中文 · PGS", null, false, codec = "hdmv_pgs_subtitle"),
        )
        val matched = PlaybackTrackPreference.match(blurayTracks, "zh", special = false, audio = false)
        assertEquals("2", matched?.id)
    }

    /** 进度条章节标记：电影隐藏所有圆点，剧集/动漫仅保留片头与片尾标记。 */
    @Test fun seekBarChaptersHideMoviesAndKeepOnlyIntroOutroForEpisodes() {
        val chapters = listOf(
            PlaybackChapterDto(startMs = 0L, title = "章节 1"),
            PlaybackChapterDto(startMs = 175_000L, title = "片头"),
            PlaybackChapterDto(startMs = 262_000L, title = "片尾"),
            PlaybackChapterDto(startMs = 300_000L, title = "Scene 6"),
            PlaybackChapterDto(startMs = 600_000L, title = "章节 3"),
            PlaybackChapterDto(startMs = 1_500_000L, title = "End Credits"),
        )
        val movie = MediaPlaybackRequest(url = "http://x/m.iso", title = "超人：钢铁之躯", chapters = chapters)
        assertTrue(seekBarChapters(movie, durationMs = 8_500_000L, offsetMs = 0L).isEmpty())

        val episode = MediaPlaybackRequest(
            url = "http://x/ep.mkv",
            title = "暗影蜘蛛侠 S01E01",
            seriesName = "暗影蜘蛛侠",
            seasonNumber = 1,
            episodeNumber = 1,
            chapters = chapters,
        )
        val visible = seekBarChapters(episode, durationMs = 2_400_000L, offsetMs = 0L)
        assertEquals(listOf("片头", "片尾", "End Credits"), visible.map { it.title })
    }

    /** 下一集提示卡在长片仅最后 15 秒触发，短视频按 85% 进度兜底；快捷画面比例只在自适应与铺满裁剪间切换。 */
    @Test fun upNextThresholdAndQuickResizeCycle() {
        val oneHour = 3_600_000L
        assertFalse(shouldShowVideoUpNext(positionMs = (oneHour * 0.94).toLong(), durationMs = oneHour))
        assertFalse(shouldShowVideoUpNext(positionMs = oneHour - 16_000L, durationMs = oneHour))
        assertTrue(shouldShowVideoUpNext(positionMs = oneHour - 15_000L, durationMs = oneHour))
        assertTrue(shouldShowVideoUpNext(positionMs = oneHour - 1_000L, durationMs = oneHour))
        assertFalse(shouldShowVideoUpNext(positionMs = oneHour, durationMs = oneHour))

        // 短视频（20 秒）在 85% 后触发，极短片段（<=10 秒）不触发
        assertFalse(shouldShowVideoUpNext(positionMs = 15_000L, durationMs = 20_000L))
        assertTrue(shouldShowVideoUpNext(positionMs = 17_000L, durationMs = 20_000L))
        assertFalse(shouldShowVideoUpNext(positionMs = 9_000L, durationMs = 10_000L))

        // 画面比例快捷切换只在 0（自适应）与 1（铺满裁剪）间循环，不进入 2（拉伸填充）
        assertEquals(1, nextQuickVideoResizeMode(0))
        assertEquals(0, nextQuickVideoResizeMode(1))
        assertEquals(1, nextQuickVideoResizeMode(2))
    }

    /** 综合片头片尾跳过：支持末章片尾联动下一集、本剧自定义时长优先以及电影不误触发。 */
    @Test fun resolvePlaybackSkipHandlesFinalOutroAndCustomSettings() {
        val chapters = listOf(
            PlaybackChapterDto(startMs = 0L, title = "Opening"),
            PlaybackChapterDto(startMs = 90_000L, title = "正片"),
            PlaybackChapterDto(startMs = 2_280_000L, title = "Ending Credits"),
        )
        val duration = 2_400_000L

        // 章节片头命中
        val introSkip = resolvePlaybackSkip(chapters, positionMs = 15_000L, durationMs = duration, hasNextEpisode = true)
        assertEquals("跳过片头", introSkip?.label)
        assertEquals(90_000L, introSkip?.endMs)
        assertFalse(introSkip?.advanceToNextEpisode ?: true)

        // 末章片尾：有下一集时触发「跳过片尾 · 下一集」，最后一集不误跳结束
        val outroSkip = resolvePlaybackSkip(chapters, positionMs = 2_290_000L, durationMs = duration, hasNextEpisode = true)
        assertEquals("跳过片尾 · 下一集", outroSkip?.label)
        assertTrue(outroSkip?.advanceToNextEpisode == true)
        assertNull(resolvePlaybackSkip(chapters, positionMs = 2_290_000L, durationMs = duration, hasNextEpisode = false))

        // 常规 45 分钟剧集在片尾前 120 秒处于手动跳过窗口，不应被 15 秒下一集卡片提前屏蔽
        val epDuration = 45 * 60_000L
        assertFalse(shouldShowVideoUpNext(positionMs = epDuration - 120_000L, durationMs = epDuration))
        assertTrue(shouldShowVideoUpNext(positionMs = epDuration - 10_000L, durationMs = epDuration))

        // 自定义片头/片尾时长在无章节片源上生效且优先于章节
        val custom = SeriesSkipSettings(introEndSec = 105, outroRemainingSec = 150, autoSkipIntro = true)
        val customIntro = resolvePlaybackSkip(emptyList(), positionMs = 30_000L, durationMs = duration, hasNextEpisode = true, custom = custom)
        assertEquals(105_000L, customIntro?.endMs)
        assertTrue(customIntro?.fromCustomSettings == true)

        val customOutro = resolvePlaybackSkip(emptyList(), positionMs = 2_260_000L, durationMs = duration, hasNextEpisode = true, custom = custom)
        assertTrue(customOutro?.advanceToNextEpisode == true)
        assertTrue(customOutro?.fromCustomSettings == true)

        // 剧集键仅对剧集生效，电影返回 null
        val epReq = MediaPlaybackRequest(url = "http://x/e1.mkv", title = "绝命毒师 S01E01", server = "Emby", seriesName = "绝命毒师", seasonNumber = 1, episodeNumber = 1)
        assertEquals("emby::绝命毒师", seriesSkipStorageKey(epReq))
        val movieReq = MediaPlaybackRequest(url = "http://x/m.mkv", title = "阿凡达", server = "Emby")
        assertNull(seriesSkipStorageKey(movieReq))
    }

    /** 播放器底部选集栏：不足 20 集不分区，超出 20 集按 20 集分段并去重集号前缀。 */
    @Test fun playerEpisodeShelfRangesAndMetaFormatting() {
        val shortQueue = (1..20).map { MediaPlaybackRequest(url = "", title = "第 $it 集 · 标题$it", episodeNumber = it) }
        assertTrue(buildPlayerEpisodeRanges(shortQueue).isEmpty())

        val longQueue = (1..212).map { MediaPlaybackRequest(url = "", title = "海尔兄弟 S01E%03d 第 %d 集".format(it, it), episodeNumber = it) }
        val ranges = buildPlayerEpisodeRanges(longQueue)
        assertEquals(11, ranges.size)
        assertEquals("1-20", ranges.first().label)
        assertEquals("201-212", ranges.last().label)
        assertEquals(0, playerRangeIndexForEpisode(ranges, 0))
        assertEquals(1, playerRangeIndexForEpisode(ranges, 20))
        assertEquals(10, playerRangeIndexForEpisode(ranges, 211))

        val (eyebrow, title) = formatPlayerEpisodeCardMeta(
            MediaPlaybackRequest(url = "", title = "权力的游戏 S02E03 · 燃烧磨坊", seasonNumber = 2, episodeNumber = 3),
            globalIndex = 2,
            isPart = false,
        )
        assertEquals("第 3 集", eyebrow)
        assertEquals("燃烧磨坊", title)

        val (partEyebrow, partTitle) = formatPlayerEpisodeCardMeta(
            MediaPlaybackRequest(url = "", title = "CD2"),
            globalIndex = 1,
            isPart = true,
        )
        assertEquals("第 2 段", partEyebrow)
        assertEquals("CD2", partTitle)
    }

    /** TV 端遥控返回键必须逐级退出「字幕设置」和「更多」子页/子面板，不一步关闭整个面板。 */
    @Test fun tvSheetBackStepsGraduallyThroughSubpagesAndChildSheets() {
        assertEquals(
            TvSheetBackStep.CloseSubtitleSettings,
            resolveTvSheetBackStep(
                anySheetOpen = true,
                showSubtitleSheet = true,
                showSubtitleSettings = true,
                showTopMoreMenu = false,
                moreDrawerPage = TvMoreDrawerPage.Root,
                returnToMoreOnSheetBack = false,
                isMoreChildSheetOpen = false,
            ),
        )
        assertEquals(
            TvSheetBackStep.MoreSecondarySubToOutput,
            resolveTvSheetBackStep(
                anySheetOpen = true,
                showSubtitleSheet = false,
                showSubtitleSettings = false,
                showTopMoreMenu = true,
                moreDrawerPage = TvMoreDrawerPage.SecondarySub,
                returnToMoreOnSheetBack = false,
                isMoreChildSheetOpen = false,
            ),
        )
        assertEquals(
            TvSheetBackStep.MoreSubpageToRoot,
            resolveTvSheetBackStep(
                anySheetOpen = true,
                showSubtitleSheet = false,
                showSubtitleSettings = false,
                showTopMoreMenu = true,
                moreDrawerPage = TvMoreDrawerPage.SkipIntroOutro,
                returnToMoreOnSheetBack = false,
                isMoreChildSheetOpen = false,
            ),
        )
        assertEquals(
            TvSheetBackStep.ReturnChildSheetToMore,
            resolveTvSheetBackStep(
                anySheetOpen = true,
                showSubtitleSheet = false,
                showSubtitleSettings = false,
                showTopMoreMenu = false,
                moreDrawerPage = TvMoreDrawerPage.Root,
                returnToMoreOnSheetBack = true,
                isMoreChildSheetOpen = true,
            ),
        )
        assertEquals(
            TvSheetBackStep.DismissAllSheets,
            resolveTvSheetBackStep(
                anySheetOpen = true,
                showSubtitleSheet = false,
                showSubtitleSettings = false,
                showTopMoreMenu = true,
                moreDrawerPage = TvMoreDrawerPage.Root,
                returnToMoreOnSheetBack = false,
                isMoreChildSheetOpen = false,
            ),
        )
    }
}
