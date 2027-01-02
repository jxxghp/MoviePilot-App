package com.moviepilot.media

import com.moviepilot.media.bluray.BlurayKey

/** 与 Android 无关的遥控器事件；整数取值沿用 KeyEvent，便于纯 JVM 验证。 */
internal data class RemotePlaybackKeyEvent(
    val keyCode: Int,
    val action: Int,
    val repeatCount: Int = 0,
    val downTimeMs: Long = 0L,
    val deviceId: Int = 0,
    val canceled: Boolean = false,
)

/** 当前播放器交互上下文；菜单包括同窗口抽屉和独立窗口弹层。 */
internal data class RemotePlaybackKeyContext(
    val isTelevision: Boolean,
    val controlsVisible: Boolean,
    val menuOpen: Boolean = false,
    val isLocked: Boolean = false,
    val inPictureInPicture: Boolean = false,
    val isPlaying: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val canSeek: Boolean = true,
    val discMenuVisible: Boolean = false,
    val discNavigation: Boolean = false,
    val skipPromptVisible: Boolean = false,
)

/** 仅描述操作，不依赖 Media3、MPV 或 Android 平台类。 */
internal sealed interface RemotePlaybackAction {
    /** 唤出控制层，绝不把同次确认继续发送给新出现的按钮。 */
    data object ShowControls : RemotePlaybackAction
    /** 继续播放。 */
    data object Play : RemotePlaybackAction
    /** 暂停播放。 */
    data object Pause : RemotePlaybackAction
    /** 跳转到已经过时长及溢出边界检查的位置。 */
    data class SeekTo(val positionMs: Long) : RemotePlaybackAction
    /** 盘内交互由真实 HDMV 状态机处理，播放器不推算按钮位置。 */
    data class DiscKey(val key: Int) : RemotePlaybackAction
    /** 全屏浮现片头/片尾跳过胶囊时，按确认键直接执行跳过。 */
    data object SkipSegment : RemotePlaybackAction
}

/** consumed 决定事件归属；interaction 用于延后控制层自动隐藏。 */
internal data class RemotePlaybackKeyResult(
    val consumed: Boolean = false,
    val action: RemotePlaybackAction? = null,
    val interaction: Boolean = false,
)

/**
 * 播放器局部遥控按键映射器。
 *
 * 只在电视视频界面接管隐藏控制层的方向/确认键及播放媒体键；可见控件和菜单的
 * 方向、确认交给 Compose。每个物理按键仅在首次 DOWN 执行动作，重复 DOWN 和
 * 配对 UP 仅消费，避免唤出控制层后立即点击默认按钮；快进快退也采用每次按下十秒。
 */
internal class RemotePlaybackKeys {
    private data class Press(val deviceId: Int, val keyCode: Int)
    private val handledDownTimes = mutableMapOf<Press, Long>()

    /** 输入一次按键事件并返回可选播放动作；不会自行操作播放器。 */
    fun handle(event: RemotePlaybackKeyEvent, context: RemotePlaybackKeyContext): RemotePlaybackKeyResult {
        if (!context.isTelevision || context.inPictureInPicture) {
            handledDownTimes.clear()
            return RemotePlaybackKeyResult()
        }
        val press = Press(event.deviceId, event.keyCode)
        if (event.action == ACTION_UP) {
            val downTime = handledDownTimes.remove(press)
            return RemotePlaybackKeyResult(consumed = downTime == event.downTimeMs)
        }
        if (event.action != ACTION_DOWN) return RemotePlaybackKeyResult()

        val navigation = event.keyCode in NAVIGATION_KEYS
        val media = event.keyCode in MEDIA_KEYS
        val interaction = navigation || media
        if (handledDownTimes[press] == event.downTimeMs) {
            return RemotePlaybackKeyResult(consumed = true, interaction = interaction)
        }
        // 不接管进入当前焦点范围前已经开始的长按，也不将重发的 DOWN 当成新的按下。
        if (event.repeatCount > 0 || event.canceled) return RemotePlaybackKeyResult(interaction = interaction)
        handledDownTimes.remove(press)

        // 真实菜单优先于普通播放器按键，应用抽屉打开时仍由抽屉接收焦点。
        if (!context.menuOpen && !context.isLocked) {
            if (context.discMenuVisible) {
                val key = when (event.keyCode) {
                    KEY_UP -> BlurayKey.UP
                    KEY_DOWN -> BlurayKey.DOWN
                    KEY_LEFT -> BlurayKey.LEFT
                    KEY_RIGHT -> BlurayKey.RIGHT
                    in CONFIRM_KEYS -> BlurayKey.ENTER
                    else -> null
                }
                if (key != null) return consume(press, event, RemotePlaybackAction.DiscKey(key))
                if (media || event.keyCode == KEY_MENU) return consume(press, event, null)
            } else if (context.discNavigation && event.keyCode == KEY_MENU) {
                return consume(press, event, RemotePlaybackAction.DiscKey(BlurayKey.ROOT_MENU))
            }
        }
        val action = when (event.keyCode) {
            KEY_MEDIA_PLAY -> RemotePlaybackAction.Play
            KEY_MEDIA_PAUSE -> RemotePlaybackAction.Pause
            KEY_MEDIA_PLAY_PAUSE, KEY_HEADSETHOOK ->
                if (context.isPlaying) RemotePlaybackAction.Pause else RemotePlaybackAction.Play
            else -> null
        }
        if (action != null) return consume(press, event, action)

        // 弹层中的方向和确认必须完整下发，包括 DOWN、重复及 UP。
        if (context.menuOpen) return RemotePlaybackKeyResult(interaction = interaction)
        if (!context.controlsVisible && !context.isLocked && context.skipPromptVisible && event.keyCode in CONFIRM_KEYS) {
            return consume(press, event, RemotePlaybackAction.SkipSegment)
        }
        if (event.keyCode in CONFIRM_KEYS || event.keyCode == KEY_UP || event.keyCode == KEY_DOWN) {
            if (!context.controlsVisible) return consume(press, event, RemotePlaybackAction.ShowControls)
            return RemotePlaybackKeyResult(interaction = interaction)
        }
        val seekBack = event.keyCode == KEY_MEDIA_REWIND ||
            (event.keyCode == KEY_LEFT && !context.controlsVisible)
        val seekForward = event.keyCode == KEY_MEDIA_FAST_FORWARD ||
            (event.keyCode == KEY_RIGHT && !context.controlsVisible)
        if (!context.isLocked && (seekBack || seekForward)) {
            // 未知时长/直播不盲跳；仍消费隐藏画面的方向键，防止焦点逃逸。
            val target = if (context.canSeek && context.durationMs > 0L) {
                val position = context.positionMs.coerceIn(0L, context.durationMs)
                if (seekBack) (position - SEEK_STEP_MS).coerceAtLeast(0L)
                else position + minOf(SEEK_STEP_MS, context.durationMs - position)
            } else null
            return consume(press, event, target?.let(RemotePlaybackAction::SeekTo))
        }
        // 音量、返回及未知按键从不在此接管。
        return RemotePlaybackKeyResult(interaction = interaction)
    }

    /** 消费首次按下及配对的释放，防止同一按键触发新的焦点。 */
    private fun consume(press: Press, event: RemotePlaybackKeyEvent, action: RemotePlaybackAction?): RemotePlaybackKeyResult {
        handledDownTimes[press] = event.downTimeMs
        return RemotePlaybackKeyResult(consumed = true, action = action, interaction = true)
    }

    private companion object {
        const val ACTION_DOWN = 0
        const val ACTION_UP = 1
        const val KEY_UP = 19
        const val KEY_DOWN = 20
        const val KEY_LEFT = 21
        const val KEY_RIGHT = 22
        const val KEY_CENTER = 23
        const val KEY_ENTER = 66
        const val KEY_NUMPAD_ENTER = 160
        const val KEY_HEADSETHOOK = 79
        const val KEY_MEDIA_PLAY_PAUSE = 85
        const val KEY_MEDIA_REWIND = 89
        const val KEY_MEDIA_FAST_FORWARD = 90
        const val KEY_MENU = 82
        const val KEY_MEDIA_PLAY = 126
        const val KEY_MEDIA_PAUSE = 127
        const val SEEK_STEP_MS = 10_000L
        val CONFIRM_KEYS = setOf(KEY_CENTER, KEY_ENTER, KEY_NUMPAD_ENTER)
        val NAVIGATION_KEYS = CONFIRM_KEYS + setOf(KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT)
        val MEDIA_KEYS = setOf(KEY_HEADSETHOOK, KEY_MEDIA_PLAY_PAUSE, KEY_MEDIA_PLAY, KEY_MEDIA_PAUSE,
            KEY_MEDIA_REWIND, KEY_MEDIA_FAST_FORWARD)
    }
}
