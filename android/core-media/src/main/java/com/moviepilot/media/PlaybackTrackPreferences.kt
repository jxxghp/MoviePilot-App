package com.moviepilot.media

import com.moviepilot.media.engine.EngineTrackItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject

/** 仅存语义选轨信息，跨端、跨集均不复制流编号、文件路径或标题。 */
data class PlaybackTrackPreference(
    val audioLanguage: String? = null,
    val commentary: Boolean? = null,
    val subtitleLanguage: String? = null,
    val forced: Boolean? = null,
) {
    /** 保留本次未更改的语言偏好。 */
    fun merged(change: PlaybackTrackPreference): PlaybackTrackPreference = PlaybackTrackPreference(
        change.audioLanguage ?: audioLanguage,
        change.commentary ?: commentary,
        change.subtitleLanguage ?: subtitleLanguage,
        change.forced ?: forced,
    )

    /** 使用显式字段白名单写入用户配置。 */
    internal fun encoded(): String {
        val values = mutableMapOf<String, JsonPrimitive>()
        audioLanguage?.let { values["audio_language"] = JsonPrimitive(it) }
        commentary?.let { values["audio_commentary"] = JsonPrimitive(it) }
        subtitleLanguage?.let { values["subtitle_language"] = JsonPrimitive(it) }
        forced?.let { values["subtitle_forced"] = JsonPrimitive(it) }
        return JsonObject(values).toString()
    }

    companion object {
        /** 兼容 ISO 639-1、三字母语言标识与媒体识别标签，未识别的标题不会持久化。 */
        fun language(value: String?): String? {
            val code = value?.trim()?.lowercase()?.substringBefore('-')?.substringBefore('_') ?: return null
            return when (code) {
                "zho", "chi", "cmn", "zh", "zhcn", "chs", "cht", "国语", "普通话", "中文" -> "zh"
                "yue", "粤语" -> "yue"
                "eng", "英语" -> "en"
                "jpn", "日语" -> "ja"
                "kor", "韩语" -> "ko"
                "deu", "ger" -> "de"
                "fra", "fre" -> "fr"
                "spa" -> "es"
                "ita" -> "it"
                "rus" -> "ru"
                "por" -> "pt"
                else -> code.takeIf { it !in setOf("off", "und") && it.matches(Regex("[a-z]{2,3}")) }
            }
        }

        /** 解析用户配置应答，旧版本无记录时返回空偏好。 */
        internal fun decode(response: String): PlaybackTrackPreference? = runCatching {
            val root = Json.parseToJsonElement(response).jsonObject
            if ((root["success"] as? JsonPrimitive)?.booleanOrNull == false) return null
            val data = root["data"] as? JsonObject ?: return null
            if (data["value"] == JsonNull) return PlaybackTrackPreference()
            val value = data["value"] as? JsonObject ?: return null
            val subtitle = (value["subtitle_language"] as? JsonPrimitive)?.contentOrNull
            PlaybackTrackPreference(
                language((value["audio_language"] as? JsonPrimitive)?.contentOrNull),
                (value["audio_commentary"] as? JsonPrimitive)?.booleanOrNull,
                if (subtitle == "off") "off" else language(subtitle),
                (value["subtitle_forced"] as? JsonPrimitive)?.booleanOrNull,
            )
        }.getOrNull()

        /** 按语言和轨道用途匹配，普通音轨不会自动匹配评论轨；裸流缺少语言代码时从标签前缀回退推断。 */
        internal fun match(
            tracks: List<EngineTrackItem>, lang: String?, special: Boolean?, audio: Boolean,
        ): EngineTrackItem? {
            val desired = language(lang) ?: return null
            val matches = tracks.filter { track ->
                val trackLang = language(track.language)
                    ?: language(track.label.substringBefore(" · ").trim())
                trackLang == desired
            }
            val exact = matches.firstOrNull { (if (audio) it.commentary else it.forced) == (special == true) }
            return exact ?: matches.firstOrNull { if (audio) !it.commentary else !it.forced }
        }
    }
}

/** 按登录会话序列化跨端配置的读改写，避免相邻的音轨与字幕选择互相覆盖。 */
internal object PlaybackTrackPreferences {
    private val mutex = Mutex()
    private val path = listOf("user", "config", "PlaybackTrackPreference.v1")

    /** 同一用户的认证请求直接复用现有传输层与会话校验。 */
    private suspend fun read(repository: MoviePilotRepository, auth: SessionState.Authenticated): PlaybackTrackPreference? {
        val response = repository.authedRequest(path, expectedSession = auth, cancellable = true, callTimeoutSeconds = 3)
            .getOrNull() ?: return null
        if (response.status !in 200..299 || repository.session.value !== auth) return null
        return PlaybackTrackPreference.decode(response.body)
    }

    /** 锁等待、读取和提交期间都可能更换会话，任何一次校验失败均放弃当前操作。 */
    internal suspend fun synchronize(
        change: PlaybackTrackPreference,
        isCurrent: () -> Boolean,
        load: suspend () -> PlaybackTrackPreference?,
        save: suspend (PlaybackTrackPreference) -> Unit,
    ): PlaybackTrackPreference? = mutex.withLock {
        if (!isCurrent()) return null
        val stored = load() ?: return null
        if (!isCurrent()) return null
        val next = stored.merged(change)
        if (stored != next) save(next)
        next.takeIf { isCurrent() }
    }

    /** 在原始用户会话范围内合并手选项，避免相邻选择互相覆盖。 */
    suspend fun update(
        repository: MoviePilotRepository,
        owner: SessionState.Authenticated,
        change: PlaybackTrackPreference,
    ): PlaybackTrackPreference? = synchronize(
        change,
        isCurrent = { repository.session.value === owner },
        load = { read(repository, owner) },
        save = { next ->
            repository.authedRequest(
                path, method = "POST", body = next.encoded(), expectedSession = owner,
                cancellable = true, callTimeoutSeconds = 3,
            )
        },
    )
}

/** 在确定媒体身份后应用用户偏好，已指定的分集、盘片和本次手选轨道优先。 */
suspend fun MediaPlaybackRequest.withAccountTracks(
    repository: MoviePilotRepository,
    owner: SessionState.Authenticated?,
): MediaPlaybackRequest {
    if (!isSessionBound || isAudio || isBlurayDisc || server.isEmpty() || inheritedTracks) return this
    if (owner == null || repository.session.value !== owner) return this
    val change = PlaybackTrackPreference(
        audioLanguage = PlaybackTrackPreference.language(preferredAudioLang).takeIf { manualAudio },
        commentary = audioCommentary.takeIf { manualAudio },
        subtitleLanguage = if (manualSubtitle && disableSubtitles) "off" else
            PlaybackTrackPreference.language(preferredSubtitleLang).takeIf { manualSubtitle },
        forced = subtitleForced.takeIf { manualSubtitle },
    )
    val prefs = withTimeoutOrNull(800) {
        PlaybackTrackPreferences.update(repository, owner, change)
    } ?: return this
    val audio = prefs.audioLanguage.takeUnless { manualAudio }
    val sub = prefs.subtitleLanguage.takeUnless { manualSubtitle }
    return copy(
        preferredAudioIndex = preferredAudioIndex.takeIf { audio == null },
        preferredAudioLang = audio ?: preferredAudioLang,
        audioCommentary = if (audio != null) prefs.commentary else audioCommentary,
        preferredSubtitleId = preferredSubtitleId.takeIf { sub == null },
        preferredSubtitleLang = if (sub == "off") null else sub ?: preferredSubtitleLang,
        subtitleForced = if (sub != null) prefs.forced else subtitleForced,
        disableSubtitles = if (sub == null) disableSubtitles else sub == "off",
    )
}

/**
 * 从播放清单挑选起播阶段需要自动预取并挂载的首选外挂字幕（遵循 `preferredSubtitleId` -> `preferredSubtitleLang` -> `preferChineseSub` 优先级）。
 */
internal fun pickInitialExternalSubtitle(
    request: MediaPlaybackRequest,
    preferChineseSub: Boolean,
): SubtitleTrackItem? {
    if (request.isAudio || request.disableSubtitles || request.subtitles.isEmpty()) return null
    val validSubs = request.subtitles.filter { it.url.isNotBlank() }
    if (validSubs.isEmpty()) return null

    if (!request.preferredSubtitleId.isNullOrBlank()) {
        val targetId = request.preferredSubtitleId.trim()
        return validSubs.firstOrNull { it.id == targetId || it.title == targetId }
    }
    if (!request.preferredSubtitleLang.isNullOrBlank()) {
        val targetLang = request.preferredSubtitleLang.trim().lowercase()
        val normalized = PlaybackTrackPreference.language(targetLang)
        val external = validSubs.firstOrNull {
            val forced = it.title.contains("forced", true) || it.title.contains("强制")
            (request.subtitleForced == null || request.subtitleForced == forced) &&
                ((normalized != null && PlaybackTrackPreference.language(it.language) == normalized) ||
                    it.language.trim().lowercase() == targetLang || it.title.equals(targetLang, true))
        }
        // 指定语言时没有匹配的外挂，让内嵌字幕执行语言与用途匹配。
        return external
    }
    // 蓝光导航进入正片：先让导航选择的盘内字幕生效，外挂只作为播放器里的可选项。
    if (request.preferDiscSubtitle) return null
    if (preferChineseSub) {
        return validSubs
            .map { sub ->
                sub to ChineseSubtitleMatcher.scoreChineseSubtitle(
                    language = sub.language,
                    label = sub.title,
                    isExternal = true,
                )
            }
            .filter { it.second > 0 }
            .maxByOrNull { it.second }
            ?.first
    }
    return null
}
