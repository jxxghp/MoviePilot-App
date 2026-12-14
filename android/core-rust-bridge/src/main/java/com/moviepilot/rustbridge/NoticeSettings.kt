package com.moviepilot.rustbridge

/** 时段端点使用 24 小时制，跨午夜无需排序。 */
fun NotificationTimeConfigDto.validNoticeTime(): Boolean {
    val clock = Regex("(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?")
    return clock.matches(start.trim()) && clock.matches(end.trim())
}

/** 只有两项都成功读取才创建可写快照，每次保存只处理变更项。 */
class NoticeSettings private constructor(
    private val repo: MoviePilotRepository,
    private val owner: Any,
    val switches: List<NotificationSwitchConfigDto>,
    val time: List<NotificationTimeConfigDto>,
) {
    /** 加载失败时禁止用默认值覆盖服务端。 */
    companion object {
        /** 始终使用进入弹层时的实例。 */
        suspend fun load(repo: MoviePilotRepository, owner: Any) = NoticeSettings(repo, owner,
            repo.fetchNotificationSwitches(owner).getOrThrow(), repo.fetchNotificationSchedule(owner).getOrThrow())
    }

    /** 避免并发覆盖，若上次响应丢失但已写入则仅确认结果。 */
    suspend fun saveSwitches(next: List<NotificationSwitchConfigDto>): NoticeSettings {
        require(next.map { it.type } == switches.map { it.type })
        val current = repo.fetchNotificationSwitches(owner).getOrThrow()
        if (current != next) {
            require(current == switches)
            require(repo.saveNotificationSwitches(next, owner).getOrThrow())
            require(repo.fetchNotificationSwitches(owner).getOrThrow() == next)
        }
        return NoticeSettings(repo, owner, next, time)
    }

    /** 时段单独比较和回读，保存期间不改变范围草稿。 */
    suspend fun saveTime(next: List<NotificationTimeConfigDto>): NoticeSettings {
        require(next.isNotEmpty() && next.all { it.validNoticeTime() })
        val current = repo.fetchNotificationSchedule(owner).getOrThrow()
        val value = next.map { NotificationTimeConfigDto(it.start.trim(), it.end.trim()) }
        if (current != value) {
            require(current == time)
            require(repo.saveNotificationSchedule(value, owner).getOrThrow())
            require(repo.fetchNotificationSchedule(owner).getOrThrow() == value)
        }
        return NoticeSettings(repo, owner, switches, value)
    }
}
