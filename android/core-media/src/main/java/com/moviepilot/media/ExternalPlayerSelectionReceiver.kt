package com.moviepilot.media

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import com.moviepilot.designsystem.PlaybackPreferencesStore

/** 只接收 Android 系统选择器的组件结果，按用户明确选择保存外部播放器。 */
class ExternalPlayerSelectionReceiver : BroadcastReceiver() {
    /** 系统确认目标应用后保存其完整组件名，之后可以直接打开该播放器。 */
    @Suppress("DEPRECATION")
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_PLAYER_SELECTED) return
        val component = intent.getParcelableExtra<ComponentName>(Intent.EXTRA_CHOSEN_COMPONENT) ?: return
        val label = runCatching {
            context.packageManager.getActivityInfo(component, 0).loadLabel(context.packageManager).toString()
        }.getOrDefault(component.packageName)
        PlaybackPreferencesStore(context).updatePreferredExternalPlayer(component.flattenToString(), label)
    }

    /** 系统播放器选择结果采用独立动作，不将媒体信息放入回调 Intent。 */
    companion object {
        /** 系统 chooser 已确认播放目标应用。 */
        const val ACTION_PLAYER_SELECTED = "com.moviepilot.media.EXTERNAL_PLAYER_SELECTED"
    }
}
