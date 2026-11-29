package com.moviepilot.media

import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.PlaybackPreferencesStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.io.File

/** 原生外部播放确认面板：交给系统选择器，支持跨次记住选择与失败时安全回退。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExternalPlayerPicker(
    request: MediaPlaybackRequest,
    onDismiss: () -> Unit,
    onLaunched: () -> Unit,
    onFallback: (String) -> Unit,
) {
    val context = LocalContext.current
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val prefs = remember(context) { PlaybackPreferencesStore(context) }
    val isLocal = request.url.startsWith("content:", true) || request.url.startsWith("file:", true)
    var rememberSelection by remember { mutableStateOf(false) }
    var isPreparing by remember { mutableStateOf(false) }
    var errorText by remember { mutableStateOf<String?>(null) }

    /** 创建安全流并尝试记住的播放器；失效时清除它，再打开系统选择器。 */
    suspend fun prepareAndLaunch() {
        if (isPreparing) return
        isPreparing = true
        errorText = null
        var session: ExternalPlaybackSession? = null
        var handedOff = false
        try {
            val url = if (isLocal) {
                val uri = Uri.parse(request.url)
                if (uri.scheme.equals("file", true)) {
                    FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", File(requireNotNull(uri.path))).toString()
                } else request.url
            } else {
                ExternalPlaybackSession.open(request).also { session = it }.url
            }
            val storedComponent = prefs.preferredExternalPlayer
            if (storedComponent.isNotBlank()) {
                session?.let { ExternalPlaybackService.start(context, it) }
                val stored = ExternalPlayerTarget(storedComponent, prefs.preferredExternalPlayerLabel)
                if (ExternalPlayerLauncher.launch(context, url, request.title, stored, request.isAudio)) {
                    handedOff = true
                    onLaunched()
                    return
                }
                prefs.clearPreferredExternalPlayer()
                errorText = "已记住的播放器无法打开，请重新选择"
            }

            session?.let { ExternalPlaybackService.start(context, it) } ?: ExternalPlaybackService.stop(context)
            val callback = if (rememberSelection) {
                val callbackIntent = Intent(context, ExternalPlayerSelectionReceiver::class.java)
                    .setAction(ExternalPlayerSelectionReceiver.ACTION_PLAYER_SELECTED)
                PendingIntent.getBroadcast(
                    context,
                    SELECTION_CALLBACK_REQUEST,
                    callbackIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
                )
            } else {
                null
            }
            if (!ExternalPlayerLauncher.launchChooser(context, url, request.title, request.isAudio, callback)) {
                onFallback("未找到可用的外部播放器，已回落 App 内播放")
                return
            }
            handedOff = true
            onLaunched()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            onFallback("该片源暂无法外部播放，已回落 App 内播放")
        } finally {
            if (!handedOff) session?.let { ExternalPlaybackService.stopIfMatching(context, it) }
            isPreparing = false
        }
    }

    LaunchedEffect(request) {
        if (prefs.preferredExternalPlayer.isNotBlank()) prepareAndLaunch()
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("选择外部播放器", color = colors.textPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text("外部播放期间请保留 MoviePilot，观看进度不会自动同步", color = colors.textMuted, fontSize = 12.sp)
            if (isPreparing) {
                CircularProgressIndicator(color = colors.accent)
                Text("正在准备播放…", color = colors.textMuted)
            } else {
                errorText?.let { Text(it, color = colors.textMuted) }
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked = rememberSelection, onCheckedChange = { rememberSelection = it })
                    Text("记住此播放器", color = colors.textPrimary)
                }
                OutlinedButton(
                    modifier = Modifier.fillMaxWidth(),
                    onClick = { scope.launch { prepareAndLaunch() } },
                ) { Text(if (prefs.preferredExternalPlayer.isBlank()) "继续到系统选择器" else "重新选择播放器") }
                TextButton(onClick = { onFallback("已改用 App 内播放") }) { Text("改用 App 内播放") }
            }
        }
    }
}

/** Android 系统选择结果回调的固定请求码，与其它通知及安装动作隔离。 */
private const val SELECTION_CALLBACK_REQUEST = 7403
